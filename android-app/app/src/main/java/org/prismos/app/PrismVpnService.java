package org.prismos.app;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Intent;
import android.net.VpnService;
import android.os.Build;
import android.os.ParcelFileDescriptor;
import android.util.Log;

import java.io.BufferedReader;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStreamReader;
import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.InetAddress;
import java.nio.ByteBuffer;
import java.util.HashSet;
import java.util.Locale;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;

public class PrismVpnService extends VpnService {
    private static final String TAG = "PrismVpnService";
    private static final String CHANNEL_ID = "prismos_adblock_vpn";
    private static final int NOTIFICATION_ID = 2026;

    public static final String ACTION_START = "org.prismos.app.START_VPN";
    public static final String ACTION_STOP = "org.prismos.app.STOP_VPN";

    private static final String VPN_ADDRESS = "10.215.173.1";
    private static final String VPN_DNS = "10.215.173.2";
    private static final String[] UPSTREAMS = new String[]{"1.1.1.1", "9.9.9.9"};

    public static final AtomicBoolean running = new AtomicBoolean(false);
    public static final AtomicInteger rulesLoaded = new AtomicInteger(0);
    public static final AtomicLong totalQueries = new AtomicLong(0);
    public static final AtomicLong blockedQueries = new AtomicLong(0);
    public static final AtomicLong allowedQueries = new AtomicLong(0);
    public static volatile String lastBlockedDomain = "";

    private ParcelFileDescriptor vpnInterface;
    private Thread vpnThread;
    private ExecutorService workers;
    private final Set<String> blocklist = new HashSet<>(131072);
    private final Object writeLock = new Object();

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent != null && ACTION_STOP.equals(intent.getAction())) {
            stopVpn();
            return START_NOT_STICKY;
        }
        if (running.compareAndSet(false, true)) {
            startForegroundNotification();
            workers = Executors.newFixedThreadPool(8);
            vpnThread = new Thread(this::runVpnLoop, "PrismOS-VPN");
            vpnThread.start();
        }
        return START_STICKY;
    }

    private void startForegroundNotification() {
        NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && nm != null) {
            NotificationChannel ch = new NotificationChannel(
                    CHANNEL_ID,
                    "PrismOS Non-Root AdBlock",
                    NotificationManager.IMPORTANCE_LOW
            );
            nm.createNotificationChannel(ch);
        }
        Intent openIntent = new Intent(this, MainActivity.class);
        int piFlags = Build.VERSION.SDK_INT >= Build.VERSION_CODES.M
                ? PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT
                : PendingIntent.FLAG_UPDATE_CURRENT;
        PendingIntent pi = PendingIntent.getActivity(this, 0, openIntent, piFlags);

        Notification.Builder nb = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                ? new Notification.Builder(this, CHANNEL_ID)
                : new Notification.Builder(this);
        Notification n = nb
                .setContentTitle("PrismOS AdBlock Active")
                .setContentText("Local non-root DNS sinkhole filtering ads & trackers")
                .setSmallIcon(android.R.drawable.ic_lock_lock)
                .setContentIntent(pi)
                .setOngoing(true)
                .build();
        startForeground(NOTIFICATION_ID, n);
    }

    private void loadBlocklist() {
        if (!blocklist.isEmpty()) {
            rulesLoaded.set(blocklist.size());
            return;
        }
        try (BufferedReader br = new BufferedReader(
                new InputStreamReader(getAssets().open("blocklist.txt")))) {
            String line;
            while ((line = br.readLine()) != null) {
                line = line.trim();
                if (line.isEmpty() || line.startsWith("#")) continue;
                int hash = line.indexOf('#');
                if (hash >= 0) line = line.substring(0, hash).trim();
                String[] parts = line.split("\\s+");
                String domain = parts.length == 1 ? parts[0] : (parts.length >= 2 ? parts[1] : "");
                domain = domain.toLowerCase(Locale.US);
                if (domain.endsWith(".")) domain = domain.substring(0, domain.length() - 1);
                if (!domain.isEmpty() && domain.contains(".") && !domain.equals("localhost")) {
                    blocklist.add(domain);
                }
            }
            rulesLoaded.set(blocklist.size());
            Log.i(TAG, "Loaded " + blocklist.size() + " blocklist domains");
        } catch (Exception e) {
            Log.e(TAG, "Failed to load blocklist", e);
        }
    }

    private boolean isBlocked(String domain) {
        if (domain == null || domain.isEmpty()) return false;
        String d = domain.toLowerCase(Locale.US);
        if (d.endsWith(".")) d = d.substring(0, d.length() - 1);
        if (blocklist.contains(d)) return true;
        int dot = d.indexOf('.');
        while (dot >= 0) {
            d = d.substring(dot + 1);
            if (!d.contains(".")) break;
            if (blocklist.contains(d)) return true;
            dot = d.indexOf('.');
        }
        return false;
    }

    private void runVpnLoop() {
        loadBlocklist();
        try {
            Builder builder = new Builder();
            builder.setSession("PrismOS AdBlock");
            builder.addAddress(VPN_ADDRESS, 32);
            builder.addDnsServer(VPN_DNS);
            builder.addRoute(VPN_DNS, 32);
            builder.setMtu(1500);
            try {
                builder.addDisallowedApplication(getPackageName());
            } catch (Exception ignored) {
            }
            vpnInterface = builder.establish();
            if (vpnInterface == null) {
                Log.e(TAG, "VpnService.Builder.establish() returned null");
                stopVpn();
                return;
            }

            FileInputStream in = new FileInputStream(vpnInterface.getFileDescriptor());
            FileOutputStream out = new FileOutputStream(vpnInterface.getFileDescriptor());
            byte[] buf = new byte[32767];

            while (running.get()) {
                int len = in.read(buf);
                if (len <= 0) {
                    continue;
                }
                final byte[] packet = new byte[len];
                System.arraycopy(buf, 0, packet, 0, len);
                workers.execute(() -> handlePacket(packet, out));
            }
        } catch (Exception e) {
            if (running.get()) {
                Log.e(TAG, "VPN loop error", e);
            }
        } finally {
            stopVpn();
        }
    }

    private void handlePacket(byte[] pkt, FileOutputStream out) {
        if (pkt.length < 28) return;
        int version = (pkt[0] >> 4) & 0x0F;
        if (version != 4) return;
        int ihl = (pkt[0] & 0x0F) * 4;
        if (ihl < 20 || pkt.length < ihl + 8) return;
        int proto = pkt[9] & 0xFF;
        if (proto != 17) return; // UDP only

        int srcPort = ((pkt[ihl] & 0xFF) << 8) | (pkt[ihl + 1] & 0xFF);
        int dstPort = ((pkt[ihl + 2] & 0xFF) << 8) | (pkt[ihl + 3] & 0xFF);
        if (dstPort != 53) return;

        int udpLen = ((pkt[ihl + 4] & 0xFF) << 8) | (pkt[ihl + 5] & 0xFF);
        int dnsOffset = ihl + 8;
        int dnsLen = Math.min(udpLen - 8, pkt.length - dnsOffset);
        if (dnsLen < 12) return;

        byte[] dnsReq = new byte[dnsLen];
        System.arraycopy(pkt, dnsOffset, dnsReq, 0, dnsLen);

        DnsQuestion q = parseQuestion(dnsReq);
        if (q == null) return;

        totalQueries.incrementAndGet();
        byte[] dnsResp;
        if (isBlocked(q.qname)) {
            blockedQueries.incrementAndGet();
            lastBlockedDomain = q.qname;
            dnsResp = buildBlockedDnsResponse(dnsReq, q.qtype, q.qend);
        } else {
            allowedQueries.incrementAndGet();
            dnsResp = forwardDnsUpstream(dnsReq);
        }
        if (dnsResp == null || dnsResp.length == 0) return;

        byte[] replyPkt = buildIpv4UdpReply(pkt, ihl, srcPort, dstPort, dnsResp);
        synchronized (writeLock) {
            try {
                out.write(replyPkt);
            } catch (Exception ignored) {
            }
        }
    }

    private static class DnsQuestion {
        String qname;
        int qtype;
        int qend;
    }

    private static DnsQuestion parseQuestion(byte[] msg) {
        if (msg.length < 12) return null;
        int qdcount = ((msg[4] & 0xFF) << 8) | (msg[5] & 0xFF);
        if (qdcount == 0) return null;
        StringBuilder sb = new StringBuilder();
        int i = 12;
        while (i < msg.length) {
            int l = msg[i] & 0xFF;
            if (l == 0) {
                i++;
                if (i + 4 > msg.length) return null;
                DnsQuestion q = new DnsQuestion();
                q.qname = sb.toString();
                q.qtype = ((msg[i] & 0xFF) << 8) | (msg[i + 1] & 0xFF);
                q.qend = i + 4;
                return q;
            }
            if ((l & 0xC0) != 0 || i + 1 + l > msg.length) return null;
            if (sb.length() > 0) sb.append('.');
            sb.append(new String(msg, i + 1, l));
            i += 1 + l;
        }
        return null;
    }

    private static byte[] buildBlockedDnsResponse(byte[] req, int qtype, int qend) {
        int rdFlag = req[2] & 0x01;
        if (qtype == 1) { // A -> 0.0.0.0
            byte[] resp = new byte[qend + 16];
            System.arraycopy(req, 0, resp, 0, qend);
            resp[2] = (byte) (0x81 | rdFlag);
            resp[3] = (byte) 0x80;
            resp[4] = 0; resp[5] = 1;
            resp[6] = 0; resp[7] = 1;
            resp[8] = 0; resp[9] = 0;
            resp[10] = 0; resp[11] = 0;
            resp[qend] = (byte) 0xC0;
            resp[qend + 1] = 0x0C;
            resp[qend + 2] = 0; resp[qend + 3] = 1;
            resp[qend + 4] = 0; resp[qend + 5] = 1;
            resp[qend + 6] = 0; resp[qend + 7] = 0; resp[qend + 8] = 0; resp[qend + 9] = 60;
            resp[qend + 10] = 0; resp[qend + 11] = 4;
            return resp;
        } else if (qtype == 28) { // AAAA -> ::
            byte[] resp = new byte[qend + 28];
            System.arraycopy(req, 0, resp, 0, qend);
            resp[2] = (byte) (0x81 | rdFlag);
            resp[3] = (byte) 0x80;
            resp[4] = 0; resp[5] = 1;
            resp[6] = 0; resp[7] = 1;
            resp[8] = 0; resp[9] = 0;
            resp[10] = 0; resp[11] = 0;
            resp[qend] = (byte) 0xC0;
            resp[qend + 1] = 0x0C;
            resp[qend + 2] = 0; resp[qend + 3] = 28;
            resp[qend + 4] = 0; resp[qend + 5] = 1;
            resp[qend + 6] = 0; resp[qend + 7] = 0; resp[qend + 8] = 0; resp[qend + 9] = 60;
            resp[qend + 10] = 0; resp[qend + 11] = 16;
            return resp;
        } else { // NXDOMAIN
            byte[] resp = new byte[qend];
            System.arraycopy(req, 0, resp, 0, qend);
            resp[2] = (byte) (0x81 | rdFlag);
            resp[3] = (byte) 0x83;
            resp[4] = 0; resp[5] = 1;
            resp[6] = 0; resp[7] = 0;
            resp[8] = 0; resp[9] = 0;
            resp[10] = 0; resp[11] = 0;
            return resp;
        }
    }

    private byte[] forwardDnsUpstream(byte[] dnsReq) {
        for (String up : UPSTREAMS) {
            DatagramSocket sock = null;
            try {
                sock = new DatagramSocket();
                if (!protect(sock)) {
                    sock.close();
                    continue;
                }
                sock.setSoTimeout(3000);
                InetAddress addr = InetAddress.getByName(up);
                DatagramPacket outPkt = new DatagramPacket(dnsReq, dnsReq.length, addr, 53);
                sock.send(outPkt);
                byte[] respBuf = new byte[4096];
                DatagramPacket inPkt = new DatagramPacket(respBuf, respBuf.length);
                sock.receive(inPkt);
                byte[] result = new byte[inPkt.getLength()];
                System.arraycopy(respBuf, 0, result, 0, inPkt.getLength());
                return result;
            } catch (Exception ignored) {
            } finally {
                if (sock != null) sock.close();
            }
        }
        return null;
    }

    private static byte[] buildIpv4UdpReply(byte[] reqPkt, int reqIhl, int clientPort, int dnsPort, byte[] dnsPayload) {
        int ipHeaderLen = 20;
        int udpLen = 8 + dnsPayload.length;
        int totalLen = ipHeaderLen + udpLen;
        byte[] out = new byte[totalLen];

        out[0] = 0x45; // IPv4, IHL=5
        out[1] = 0;
        out[2] = (byte) ((totalLen >> 8) & 0xFF);
        out[3] = (byte) (totalLen & 0xFF);
        out[4] = reqPkt[4];
        out[5] = reqPkt[5];
        out[6] = 0x40; // DF
        out[7] = 0;
        out[8] = 64;   // TTL
        out[9] = 17;   // UDP
        out[10] = 0;
        out[11] = 0;
        // Swap src and dst IP
        System.arraycopy(reqPkt, 16, out, 12, 4);
        System.arraycopy(reqPkt, 12, out, 16, 4);

        // IPv4 header checksum
        int sum = 0;
        for (int i = 0; i < ipHeaderLen; i += 2) {
            sum += ((out[i] & 0xFF) << 8) | (out[i + 1] & 0xFF);
        }
        while ((sum >> 16) != 0) {
            sum = (sum & 0xFFFF) + (sum >> 16);
        }
        int csum = (~sum) & 0xFFFF;
        out[10] = (byte) ((csum >> 8) & 0xFF);
        out[11] = (byte) (csum & 0xFF);

        // UDP header (src=53, dst=clientPort, checksum=0 valid for IPv4)
        out[20] = (byte) ((dnsPort >> 8) & 0xFF);
        out[21] = (byte) (dnsPort & 0xFF);
        out[22] = (byte) ((clientPort >> 8) & 0xFF);
        out[23] = (byte) (clientPort & 0xFF);
        out[24] = (byte) ((udpLen >> 8) & 0xFF);
        out[25] = (byte) (udpLen & 0xFF);
        out[26] = 0;
        out[27] = 0;

        System.arraycopy(dnsPayload, 0, out, 28, dnsPayload.length);
        return out;
    }

    private void stopVpn() {
        running.set(false);
        if (vpnInterface != null) {
            try {
                vpnInterface.close();
            } catch (Exception ignored) {
            }
            vpnInterface = null;
        }
        if (workers != null) {
            workers.shutdownNow();
            workers = null;
        }
        stopForeground(true);
        stopSelf();
    }

    @Override
    public void onDestroy() {
        stopVpn();
        super.onDestroy();
    }
}
