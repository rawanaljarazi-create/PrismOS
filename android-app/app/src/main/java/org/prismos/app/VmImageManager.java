package org.prismos.app;

import android.content.Context;

import java.io.BufferedInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;

public class VmImageManager {
    public static final String VM_IMAGE_URL =
            "https://github.com/rawanaljarazi-create/PrismOS/releases/download/prismos-v0.4.0/prismos-0.4.0-arm64-vm.zip";
    public static final String VM_IMAGE_SHA256 =
            "09726dbc9e7984dbe1db413d483f774a6448e422d3ce0bd848f2443046908bed";

    public interface ProgressListener {
        void onProgress(String stage, long bytesDone, long totalBytes);
    }

    public static File getVmDir(Context ctx) {
        return new File(ctx.getFilesDir(), "prismos-vm");
    }

    public static boolean isImageReady(Context ctx) {
        File dir = getVmDir(ctx);
        File marker = new File(dir, ".verified_sha256");
        File vmlinuz = new File(dir, "vmlinuz");
        File initrd = new File(dir, "initrd.img");
        File iso = new File(dir, "prismos-arm64.iso");
        if (!marker.isFile() || !vmlinuz.isFile() || !initrd.isFile() || !iso.isFile()) {
            return false;
        }
        try (FileInputStream fis = new FileInputStream(marker)) {
            byte[] b = new byte[128];
            int n = fis.read(b);
            if (n <= 0) return false;
            String saved = new String(b, 0, n, StandardCharsets.UTF_8).trim();
            return VM_IMAGE_SHA256.equalsIgnoreCase(saved);
        } catch (Exception e) {
            return false;
        }
    }

    public static void deleteImage(Context ctx) {
        deleteRecursive(getVmDir(ctx));
    }

    public static void downloadAndInstall(Context ctx, ProgressListener listener) throws Exception {
        File dir = getVmDir(ctx);
        if (!dir.exists() && !dir.mkdirs()) {
            throw new IllegalStateException("Cannot create VM directory: " + dir);
        }
        File zipFile = new File(dir, "prismos-arm64-vm.zip.part");
        if (zipFile.exists()) zipFile.delete();

        // Follow redirects manually across http/https if needed
        HttpURLConnection conn = openWithRedirects(VM_IMAGE_URL, 6);
        long total = conn.getContentLengthLong();
        MessageDigest sha256 = MessageDigest.getInstance("SHA-256");
        long downloaded = 0;
        byte[] buf = new byte[65536];

        try (InputStream is = new BufferedInputStream(conn.getInputStream());
             FileOutputStream fos = new FileOutputStream(zipFile)) {
            int n;
            long lastNotify = 0;
            while ((n = is.read(buf)) > 0) {
                fos.write(buf, 0, n);
                sha256.update(buf, 0, n);
                downloaded += n;
                long now = System.currentTimeMillis();
                if (listener != null && (now - lastNotify > 250 || downloaded == total)) {
                    listener.onProgress("Downloading ARM64 guest image...", downloaded, total);
                    lastNotify = now;
                }
            }
        } finally {
            conn.disconnect();
        }

        String actualHash = toHex(sha256.digest());
        if (!VM_IMAGE_SHA256.equalsIgnoreCase(actualHash)) {
            zipFile.delete();
            throw new SecurityException("SHA-256 mismatch! Expected " + VM_IMAGE_SHA256 + " got " + actualHash);
        }

        if (listener != null) {
            listener.onProgress("SHA-256 verified! Extracting kernel & rootfs...", 0, 100);
        }

        try (ZipInputStream zis = new ZipInputStream(new BufferedInputStream(new FileInputStream(zipFile)))) {
            ZipEntry entry;
            while ((entry = zis.getNextEntry()) != null) {
                String name = new File(entry.getName()).getName();
                if (!name.equals("vmlinuz") && !name.equals("initrd.img") && !name.equals("prismos-arm64.iso")) {
                    continue;
                }
                File outFile = new File(dir, name);
                long extracted = 0;
                long entrySize = entry.getSize();
                try (FileOutputStream fos = new FileOutputStream(outFile)) {
                    int n;
                    long lastNotify = 0;
                    while ((n = zis.read(buf)) > 0) {
                        fos.write(buf, 0, n);
                        extracted += n;
                        long now = System.currentTimeMillis();
                        if (listener != null && (now - lastNotify > 250)) {
                            listener.onProgress("Extracting " + name + "...", extracted, entrySize);
                            lastNotify = now;
                        }
                    }
                }
                zis.closeEntry();
            }
        } finally {
            zipFile.delete();
        }

        File marker = new File(dir, ".verified_sha256");
        try (FileOutputStream fos = new FileOutputStream(marker)) {
            fos.write(VM_IMAGE_SHA256.getBytes(StandardCharsets.UTF_8));
        }
        if (listener != null) {
            listener.onProgress("ARM64 guest image ready!", 100, 100);
        }
    }

    private static HttpURLConnection openWithRedirects(String urlStr, int maxRedirects) throws Exception {
        String current = urlStr;
        for (int i = 0; i < maxRedirects; i++) {
            HttpURLConnection conn = (HttpURLConnection) new URL(current).openConnection();
            conn.setInstanceFollowRedirects(false);
            conn.setConnectTimeout(20000);
            conn.setReadTimeout(60000);
            conn.setRequestProperty("User-Agent", "PrismOS-Android/0.4.0");
            int code = conn.getResponseCode();
            if (code == 301 || code == 302 || code == 303 || code == 307 || code == 308) {
                String loc = conn.getHeaderField("Location");
                conn.disconnect();
                if (loc == null) throw new IllegalStateException("Redirect with no Location");
                current = loc;
                continue;
            }
            if (code != 200) {
                conn.disconnect();
                throw new IllegalStateException("HTTP " + code + " downloading " + current);
            }
            return conn;
        }
        throw new IllegalStateException("Too many redirects");
    }

    private static String toHex(byte[] bytes) {
        StringBuilder sb = new StringBuilder(bytes.length * 2);
        for (byte b : bytes) sb.append(String.format("%02x", b));
        return sb.toString();
    }

    private static void deleteRecursive(File f) {
        if (f == null || !f.exists()) return;
        if (f.isDirectory()) {
            File[] children = f.listFiles();
            if (children != null) {
                for (File c : children) deleteRecursive(c);
            }
        }
        f.delete();
    }
}
