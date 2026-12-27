package org.prismos.app;

import android.graphics.Bitmap;

import java.io.BufferedInputStream;
import java.io.BufferedOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Minimal, rock-solid RFB 3.8 (VNC) client for loopback QEMU display (127.0.0.1:5900).
 * Supports Raw, CopyRect, and DesktopSize encodings with 32-bit ARGB_8888 pixels.
 */
public class RfbClient {
    public interface Listener {
        void onConnected(int width, int height);
        void onFrameUpdated(Bitmap framebuffer);
        void onDisconnected(String reason);
    }

    private final String host;
    private final int port;
    private final Listener listener;
    private volatile boolean running = false;
    private Socket socket;
    private DataInputStream in;
    private DataOutputStream out;
    private final Object writeLock = new Object();
    private final ExecutorService sendExec = Executors.newSingleThreadExecutor();

    private Bitmap framebuffer;
    private int fbWidth = 0;
    private int fbHeight = 0;

    public RfbClient(String host, int port, Listener listener) {
        this.host = host;
        this.port = port;
        this.listener = listener;
    }

    public int getWidth() { return fbWidth; }
    public int getHeight() { return fbHeight; }

    public void start() {
        running = true;
        new Thread(this::runLoop, "PrismRfbClient").start();
    }

    public void stop() {
        running = false;
        sendExec.shutdownNow();
        try { if (socket != null) socket.close(); } catch (Exception ignored) {}
    }

    private void runLoop() {
        try {
            socket = new Socket();
            socket.connect(new InetSocketAddress(host, port), 5000);
            socket.setTcpNoDelay(true);
            in = new DataInputStream(new BufferedInputStream(socket.getInputStream(), 131072));
            out = new DataOutputStream(new BufferedOutputStream(socket.getOutputStream(), 16384));

            // 1. ProtocolVersion handshake
            byte[] ver = new byte[12];
            in.readFully(ver);
            synchronized (writeLock) {
                out.write("RFB 003.008\n".getBytes(StandardCharsets.US_ASCII));
                out.flush();
            }

            // 2. Security handshake (expect Security Type 1 = None on loopback)
            int numSec = in.readUnsignedByte();
            if (numSec == 0) {
                int len = in.readInt();
                byte[] msg = new byte[Math.min(len, 1024)];
                in.readFully(msg);
                throw new IOException("VNC refused: " + new String(msg, StandardCharsets.UTF_8));
            }
            byte[] secTypes = new byte[numSec];
            in.readFully(secTypes);
            boolean hasNone = false;
            for (byte t : secTypes) if (t == 1) hasNone = true;
            if (!hasNone) throw new IOException("VNC server does not offer SecurityType=None");
            synchronized (writeLock) {
                out.writeByte(1);
                out.flush();
            }
            int secResult = in.readInt();
            if (secResult != 0) throw new IOException("VNC security handshake failed: " + secResult);

            // 3. ClientInit (shared = 1)
            synchronized (writeLock) {
                out.writeByte(1);
                out.flush();
            }

            // 4. ServerInit
            int w = in.readUnsignedShort();
            int h = in.readUnsignedShort();
            byte[] pf = new byte[16];
            in.readFully(pf);
            int nameLen = in.readInt();
            if (nameLen > 0) {
                byte[] nameBytes = new byte[Math.min(nameLen, 4096)];
                in.readFully(nameBytes);
            }

            allocateFramebuffer(w, h);

            // 5. SetPixelFormat: 32bpp, depth 24, little-endian, true-color, R@16 G@8 B@0
            synchronized (writeLock) {
                out.writeByte(0); // SetPixelFormat
                out.writeByte(0); out.writeByte(0); out.writeByte(0);
                out.writeByte(32); // bits-per-pixel
                out.writeByte(24); // depth
                out.writeByte(0);  // big-endian = 0 (little-endian)
                out.writeByte(1);  // true-color = 1
                out.writeShort(255); // red-max
                out.writeShort(255); // green-max
                out.writeShort(255); // blue-max
                out.writeByte(16); // red-shift
                out.writeByte(8);  // green-shift
                out.writeByte(0);  // blue-shift
                out.writeByte(0); out.writeByte(0); out.writeByte(0);
                out.flush();

                // 6. SetEncodings: Raw (0), CopyRect (1), DesktopSize (-223)
                out.writeByte(2);
                out.writeByte(0);
                out.writeShort(3);
                out.writeInt(0);
                out.writeInt(1);
                out.writeInt(-223);
                out.flush();
            }

            listener.onConnected(fbWidth, fbHeight);
            requestUpdate(false);

            byte[] rowBuf = new byte[4096 * 4];
            int[] intRow = new int[4096];

            while (running) {
                int msgType = in.readUnsignedByte();
                if (msgType == 0) { // FramebufferUpdate
                    in.readUnsignedByte(); // padding
                    int numRects = in.readUnsignedShort();
                    for (int r = 0; r < numRects; r++) {
                        int rx = in.readUnsignedShort();
                        int ry = in.readUnsignedShort();
                        int rw = in.readUnsignedShort();
                        int rh = in.readUnsignedShort();
                        int enc = in.readInt();
                        if (enc == -223) { // DesktopSize
                            allocateFramebuffer(rw, rh);
                            listener.onConnected(fbWidth, fbHeight);
                        } else if (enc == 0) { // Raw
                            if (rw * 4 > rowBuf.length) {
                                rowBuf = new byte[rw * 4];
                                intRow = new int[rw];
                            }
                            synchronized (this) {
                                for (int y = 0; y < rh; y++) {
                                    in.readFully(rowBuf, 0, rw * 4);
                                    for (int x = 0; x < rw; x++) {
                                        int off = x * 4;
                                        int b = rowBuf[off] & 0xFF;
                                        int g = rowBuf[off + 1] & 0xFF;
                                        int red = rowBuf[off + 2] & 0xFF;
                                        intRow[x] = 0xFF000000 | (red << 16) | (g << 8) | b;
                                    }
                                    if (framebuffer != null && ry + y < fbHeight && rx + rw <= fbWidth) {
                                        framebuffer.setPixels(intRow, 0, rw, rx, ry + y, rw, 1);
                                    }
                                }
                            }
                        } else if (enc == 1) { // CopyRect
                            int sx = in.readUnsignedShort();
                            int sy = in.readUnsignedShort();
                            synchronized (this) {
                                if (framebuffer != null && sx + rw <= fbWidth && sy + rh <= fbHeight
                                        && rx + rw <= fbWidth && ry + rh <= fbHeight) {
                                    int[] tmp = new int[rw * rh];
                                    framebuffer.getPixels(tmp, 0, rw, sx, sy, rw, rh);
                                    framebuffer.setPixels(tmp, 0, rw, rx, ry, rw, rh);
                                }
                            }
                        } else {
                            throw new IOException("Unsupported RFB encoding: " + enc);
                        }
                    }
                    if (numRects > 0) {
                        listener.onFrameUpdated(framebuffer);
                    }
                    requestUpdate(true);
                } else if (msgType == 1) { // SetColourMapEntries
                    in.readUnsignedByte();
                    in.readUnsignedShort();
                    int nColors = in.readUnsignedShort();
                    in.skipBytes(nColors * 6);
                } else if (msgType == 2) { // Bell
                    // ignore
                } else if (msgType == 3) { // ServerCutText
                    in.readUnsignedByte(); in.readUnsignedByte(); in.readUnsignedByte();
                    int len = in.readInt();
                    if (len > 0) in.skipBytes(len);
                }
            }
        } catch (Exception e) {
            if (running) {
                listener.onDisconnected(e.getMessage() != null ? e.getMessage() : e.toString());
            }
        } finally {
            running = false;
            try { if (socket != null) socket.close(); } catch (Exception ignored) {}
        }
    }

    private synchronized void allocateFramebuffer(int w, int h) {
        if (w <= 0) w = 540;
        if (h <= 0) h = 960;
        fbWidth = w;
        fbHeight = h;
        framebuffer = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
    }

    private void requestUpdate(boolean incremental) throws IOException {
        synchronized (writeLock) {
            if (out == null) return;
            out.writeByte(3); // FramebufferUpdateRequest
            out.writeByte(incremental ? 1 : 0);
            out.writeShort(0);
            out.writeShort(0);
            out.writeShort(fbWidth);
            out.writeShort(fbHeight);
            out.flush();
        }
    }

    public void sendPointerEvent(int buttonMask, int x, int y) {
        if (!running) return;
        final int cx = Math.max(0, Math.min(fbWidth - 1, x));
        final int cy = Math.max(0, Math.min(fbHeight - 1, y));
        sendExec.execute(() -> {
            try {
                synchronized (writeLock) {
                    if (out == null) return;
                    out.writeByte(5); // PointerEvent
                    out.writeByte(buttonMask);
                    out.writeShort(cx);
                    out.writeShort(cy);
                    out.flush();
                }
            } catch (Exception ignored) {}
        });
    }

    public void sendKeyEvent(boolean down, int keysym) {
        if (!running) return;
        sendExec.execute(() -> {
            try {
                synchronized (writeLock) {
                    if (out == null) return;
                    out.writeByte(4); // KeyEvent
                    out.writeByte(down ? 1 : 0);
                    out.writeShort(0);
                    out.writeInt(keysym);
                    out.flush();
                }
            } catch (Exception ignored) {}
        });
    }

    public void sendKeyTap(int keysym) {
        if (!running) return;
        sendExec.execute(() -> {
            try {
                synchronized (writeLock) {
                    if (out == null) return;
                    out.writeByte(4); out.writeByte(1); out.writeShort(0); out.writeInt(keysym);
                    out.writeByte(4); out.writeByte(0); out.writeShort(0); out.writeInt(keysym);
                    out.flush();
                }
            } catch (Exception ignored) {}
        });
    }
}
