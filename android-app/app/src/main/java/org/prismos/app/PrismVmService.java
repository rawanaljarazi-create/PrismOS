package org.prismos.app;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.res.AssetManager;
import android.os.Build;
import android.os.IBinder;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.atomic.AtomicBoolean;

public class PrismVmService extends Service {
    public static final String ACTION_START = "org.prismos.app.VM_START";
    public static final String ACTION_STOP  = "org.prismos.app.VM_STOP";
    public static final String EXTRA_RAM_MB = "ram_mb";

    public static final int VNC_PORT = 5900;
    public static final AtomicBoolean running = new AtomicBoolean(false);
    public static volatile String statusText = "Stopped";

    private static final int MAX_LOG_LINES = 250;
    private static final List<String> logBuffer = new CopyOnWriteArrayList<>();
    private static final List<LogListener> listeners = new CopyOnWriteArrayList<>();

    public interface LogListener {
        void onLogLine(String line);
    }

    private static final String CHANNEL_ID = "prismos_vm";
    private Process qemuProc;
    private Thread waitThread;

    public static void addLogListener(LogListener l) {
        listeners.add(l);
    }

    public static void removeLogListener(LogListener l) {
        listeners.remove(l);
    }

    public static String getLogSnapshot() {
        StringBuilder sb = new StringBuilder();
        for (String s : logBuffer) sb.append(s).append('\n');
        return sb.toString();
    }

    private static void appendLog(String line) {
        logBuffer.add(line);
        while (logBuffer.size() > MAX_LOG_LINES) {
            logBuffer.remove(0);
        }
        for (LogListener l : listeners) {
            try { l.onLogLine(line); } catch (Exception ignored) {}
        }
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        String action = intent != null ? intent.getAction() : ACTION_START;
        if (ACTION_STOP.equals(action)) {
            stopVm();
            stopSelf();
            return START_NOT_STICKY;
        }
        int ramMb = intent != null ? intent.getIntExtra(EXTRA_RAM_MB, 2048) : 2048;
        if (ramMb < 768) ramMb = 768;
        if (ramMb > 3072) ramMb = 3072;

        startForeground(2, buildNotification("PrismOS ARM64 VM running (" + ramMb + " MB RAM)"));
        if (!running.get()) {
            startVm(ramMb);
        }
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        stopVm();
        super.onDestroy();
    }

    private void startVm(int ramMb) {
        logBuffer.clear();
        running.set(true);
        statusText = "Starting QEMU...";

        waitThread = new Thread(() -> {
            try {
                File vmDir = VmImageManager.getVmDir(this);
                File vmlinuz = new File(vmDir, "vmlinuz");
                File initrd = new File(vmDir, "initrd.img");
                File iso = new File(vmDir, "prismos-arm64.iso");
                if (!vmlinuz.isFile() || !initrd.isFile() || !iso.isFile()) {
                    appendLog("[ERR] ARM64 VM image files missing in " + vmDir);
                    statusText = "Image missing";
                    running.set(false);
                    return;
                }

                File qemuDataDir = new File(getFilesDir(), "qemu-data");
                if (!new File(qemuDataDir, "keymaps/en-us").isFile()) {
                    appendLog("[VM] Extracting QEMU data assets...");
                    copyAssetDir(this, "qemu-data", qemuDataDir);
                }

                String nativeDir = getApplicationInfo().nativeLibraryDir;
                File qemuBin = new File(nativeDir, "libqemu_system_aarch64.so");
                if (!qemuBin.isFile()) {
                    appendLog("[ERR] Bundled QEMU binary not found: " + qemuBin);
                    statusText = "QEMU binary missing";
                    running.set(false);
                    return;
                }

                List<String> cmd = new ArrayList<>();
                cmd.add(qemuBin.getAbsolutePath());
                cmd.add("-L"); cmd.add(qemuDataDir.getAbsolutePath());
                cmd.add("-machine"); cmd.add("virt");
                cmd.add("-cpu"); cmd.add("cortex-a53");
                cmd.add("-accel"); cmd.add("tcg,thread=multi,tb-size=128");
                cmd.add("-smp"); cmd.add("4");
                cmd.add("-m"); cmd.add(String.valueOf(ramMb));
                cmd.add("-kernel"); cmd.add(vmlinuz.getAbsolutePath());
                cmd.add("-initrd"); cmd.add(initrd.getAbsolutePath());
                cmd.add("-append"); cmd.add("boot=live components quiet console=tty0 console=ttyAMA0,115200");
                cmd.add("-drive"); cmd.add("file=" + iso.getAbsolutePath() + ",if=virtio,media=cdrom,readonly=on");
                cmd.add("-device"); cmd.add("virtio-gpu-pci,xres=540,yres=960");
                cmd.add("-device"); cmd.add("qemu-xhci");
                cmd.add("-device"); cmd.add("virtio-tablet-pci");
                cmd.add("-device"); cmd.add("usb-kbd");
                cmd.add("-netdev"); cmd.add("user,id=net0");
                cmd.add("-device"); cmd.add("virtio-net-pci,netdev=net0");
                cmd.add("-vnc"); cmd.add("127.0.0.1:0");
                cmd.add("-serial"); cmd.add("stdio");
                cmd.add("-monitor"); cmd.add("none");

                ProcessBuilder pb = new ProcessBuilder(cmd);
                pb.directory(vmDir);
                pb.redirectErrorStream(true);
                pb.environment().put("LD_LIBRARY_PATH", nativeDir);
                pb.environment().put("HOME", vmDir.getAbsolutePath());
                pb.environment().put("TMPDIR", getCacheDir().getAbsolutePath());

                appendLog("[VM] Launching real upstream QEMU (aarch64, " + ramMb + " MB RAM)...");
                statusText = "Booting PrismOS ARM64...";
                qemuProc = pb.start();

                try (BufferedReader br = new BufferedReader(new InputStreamReader(qemuProc.getInputStream()))) {
                    String line;
                    while ((line = br.readLine()) != null) {
                        appendLog(line);
                    }
                }
                int code = qemuProc.waitFor();
                appendLog("[VM] QEMU exited with code " + code);
                statusText = "Exited (" + code + ")";
            } catch (Exception e) {
                appendLog("[ERR] VM failed: " + e.getMessage());
                statusText = "Error: " + e.getMessage();
            } finally {
                running.set(false);
                qemuProc = null;
                stopForeground(true);
                stopSelf();
            }
        }, "PrismQemuThread");
        waitThread.start();
    }

    private void stopVm() {
        running.set(false);
        statusText = "Stopped";
        Process p = qemuProc;
        if (p != null) {
            try { p.destroy(); } catch (Exception ignored) {}
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    p.destroyForcibly();
                }
            } catch (Exception ignored) {}
            qemuProc = null;
        }
    }

    private static void copyAssetDir(Context ctx, String assetPath, File dstDir) throws Exception {
        AssetManager am = ctx.getAssets();
        String[] entries = am.list(assetPath);
        if (entries == null || entries.length == 0) {
            dstDir.getParentFile().mkdirs();
            try (InputStream is = am.open(assetPath);
                 FileOutputStream fos = new FileOutputStream(dstDir)) {
                byte[] buf = new byte[16384];
                int n;
                while ((n = is.read(buf)) > 0) fos.write(buf, 0, n);
            }
        } else {
            dstDir.mkdirs();
            for (String e : entries) {
                copyAssetDir(ctx, assetPath + "/" + e, new File(dstDir, e));
            }
        }
    }

    private Notification buildNotification(String text) {
        NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            NotificationChannel ch = new NotificationChannel(CHANNEL_ID, "PrismOS VM", NotificationManager.IMPORTANCE_LOW);
            nm.createNotificationChannel(ch);
        }
        Intent open = new Intent(this, VmActivity.class);
        PendingIntent pi = PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE);
        Notification.Builder nb = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                ? new Notification.Builder(this, CHANNEL_ID)
                : new Notification.Builder(this);
        return nb.setContentTitle("PrismOS ARM64 VM")
                .setContentText(text)
                .setSmallIcon(android.R.drawable.ic_media_play)
                .setContentIntent(pi)
                .setOngoing(true)
                .build();
    }
}
