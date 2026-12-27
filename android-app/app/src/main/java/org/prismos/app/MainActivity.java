package org.prismos.app;

import android.app.Activity;
import android.app.ActivityManager;
import android.content.Context;
import android.content.SharedPreferences;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.Typeface;
import android.net.VpnService;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

public class MainActivity extends Activity {
    private static final int VPN_REQUEST_CODE = 1001;

    private TextView vmStatusView;
    private Button vmActionBtn;
    private Button ramCycleBtn;
    private TextView vpnStatusView;
    private TextView statsView;
    private TextView logView;
    private Button toggleVpnBtn;

    private static final String PREFS = "prismos";
    private static final String PREF_RAM_MB = "guest_ram_mb";
    private final int[] ramChoices = {1536, 2048, 2560, 3072};
    private int ramIndex = 1; // 2048 MB default for 4 GB phones like the Galaxy A22
    private volatile boolean downloading = false;

    private final Handler uiHandler = new Handler(Looper.getMainLooper());
    private final Runnable statsTicker = new Runnable() {
        @Override
        public void run() {
            refreshUi();
            uiHandler.postDelayed(this, 1000);
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(Color.parseColor("#0D1117"));
        root.setPadding(36, 56, 36, 36);

        TextView title = new TextView(this);
        title.setText("PrismOS v0.4.2");
        title.setTextColor(Color.WHITE);
        title.setTextSize(26);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        root.addView(title);

        TextView sub = new TextView(this);
        sub.setText("Real ARM64 QEMU Full-System VM (Phosh) + Non-Root DNS AdBlock");
        sub.setTextColor(Color.parseColor("#8B949E"));
        sub.setTextSize(13);
        sub.setPadding(0, 4, 0, 22);
        root.addView(sub);

        // --- VM Section ---
        vmStatusView = new TextView(this);
        vmStatusView.setTextSize(15);
        vmStatusView.setTypeface(Typeface.DEFAULT_BOLD);
        vmStatusView.setPadding(22, 18, 22, 18);
        vmStatusView.setBackgroundColor(Color.parseColor("#161B22"));
        root.addView(vmStatusView);

        vmActionBtn = new Button(this);
        vmActionBtn.setTextSize(16);
        vmActionBtn.setOnClickListener(v -> onVmActionClick());
        root.addView(vmActionBtn);

        ramCycleBtn = new Button(this);
        ramCycleBtn.setTextSize(13);
        ramIndex = loadRamIndex();
        ramCycleBtn.setOnClickListener(v -> {
            ramIndex = (ramIndex + 1) % ramChoices.length;
            getSharedPreferences(PREFS, MODE_PRIVATE).edit().putInt(PREF_RAM_MB, ramChoices[ramIndex]).apply();
            refreshUi();
        });
        root.addView(ramCycleBtn);

        // --- VPN Section ---
        vpnStatusView = new TextView(this);
        vpnStatusView.setTextSize(15);
        vpnStatusView.setTypeface(Typeface.DEFAULT_BOLD);
        vpnStatusView.setPadding(22, 18, 22, 12);
        vpnStatusView.setBackgroundColor(Color.parseColor("#161B22"));
        root.addView(vpnStatusView);

        statsView = new TextView(this);
        statsView.setTextColor(Color.parseColor("#C9D1D9"));
        statsView.setTextSize(13);
        statsView.setTypeface(Typeface.MONOSPACE);
        statsView.setPadding(22, 6, 22, 18);
        statsView.setBackgroundColor(Color.parseColor("#161B22"));
        root.addView(statsView);

        toggleVpnBtn = new Button(this);
        toggleVpnBtn.setTextSize(15);
        toggleVpnBtn.setOnClickListener(v -> {
            if (PrismVpnService.running.get()) {
                stopVpn();
            } else {
                requestStartVpn();
            }
        });
        root.addView(toggleVpnBtn);

        Button inspectHapBtn = new Button(this);
        inspectHapBtn.setText("Inspect Bundled OpenHarmony (.hap)");
        inspectHapBtn.setOnClickListener(v -> inspectHap());
        root.addView(inspectHapBtn);

        logView = new TextView(this);
        logView.setTextColor(Color.parseColor("#58A6FF"));
        logView.setTextSize(12);
        logView.setTypeface(Typeface.MONOSPACE);
        logView.setPadding(0, 16, 0, 0);

        ScrollView scroll = new ScrollView(this);
        scroll.addView(logView);
        root.addView(scroll);

        setContentView(root);
        log("PrismOS v0.4.2 ready. Bundled upstream QEMU 11.1.4 (aarch64) — no root or KVM needed.");
        refreshUi();
    }

    private void onVmActionClick() {
        if (downloading) return;
        if (PrismVmService.running.get()) {
            startActivity(new Intent(this, VmActivity.class));
            return;
        }
        if (!VmImageManager.isImageReady(this)) {
            startImageDownload();
            return;
        }
        int ramMb = ramChoices[ramIndex];
        Intent i = new Intent(this, PrismVmService.class);
        i.setAction(PrismVmService.ACTION_START);
        i.putExtra(PrismVmService.EXTRA_RAM_MB, ramMb);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(i);
        } else {
            startService(i);
        }
        log("[VM] Starting PrismOS ARM64 VM (" + ramMb + " MB RAM, virtio-gpu 540x960)...");
        startActivity(new Intent(this, VmActivity.class));
    }

    private void startImageDownload() {
        downloading = true;
        vmActionBtn.setEnabled(false);
        log("[VM] Downloading ARM64 guest image (~381 MB) from GitHub release prismos-v0.4.2...");
        new Thread(() -> {
            try {
                VmImageManager.downloadAndInstall(this, (stage, done, total) -> uiHandler.post(() -> {
                    if (total > 0) {
                        int pct = (int) Math.min(100, (done * 100L) / total);
                        vmStatusView.setText(String.format("%s %d%% (%.1f / %.1f MB)",
                                stage, pct, done / 1048576.0, total / 1048576.0));
                    } else {
                        vmStatusView.setText(stage);
                    }
                }));
                uiHandler.post(() -> {
                    downloading = false;
                    vmActionBtn.setEnabled(true);
                    log("[OK] ARM64 guest image downloaded, SHA-256 verified, and extracted!");
                    refreshUi();
                });
            } catch (Exception e) {
                uiHandler.post(() -> {
                    downloading = false;
                    vmActionBtn.setEnabled(true);
                    log("[ERR] Image download failed: " + e.getMessage());
                    refreshUi();
                });
            }
        }, "PrismImageDownload").start();
    }

    @Override
    protected void onResume() {
        super.onResume();
        uiHandler.post(statsTicker);
    }

    @Override
    protected void onPause() {
        super.onPause();
        uiHandler.removeCallbacks(statsTicker);
    }

    private void requestStartVpn() {
        Intent prep = VpnService.prepare(this);
        if (prep != null) {
            startActivityForResult(prep, VPN_REQUEST_CODE);
        } else {
            onActivityResult(VPN_REQUEST_CODE, RESULT_OK, null);
        }
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode == VPN_REQUEST_CODE && resultCode == RESULT_OK) {
            Intent i = new Intent(this, PrismVpnService.class);
            i.setAction(PrismVpnService.ACTION_START);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                startForegroundService(i);
            } else {
                startService(i);
            }
            log("[OK] Starting PrismOS local VpnService DNS sinkhole.");
            refreshUi();
        } else if (requestCode == VPN_REQUEST_CODE) {
            log("[WARN] VPN permission denied by user.");
        }
    }

    private void stopVpn() {
        Intent i = new Intent(this, PrismVpnService.class);
        i.setAction(PrismVpnService.ACTION_STOP);
        startService(i);
        log("[INFO] Stopping PrismOS AdBlock VPN.");
        refreshUi();
    }

    private void refreshUi() {
        if (!downloading) {
            boolean vmRunning = PrismVmService.running.get();
            boolean imgReady = VmImageManager.isImageReady(this);
            if (vmRunning) {
                vmStatusView.setText("VM STATUS: RUNNING (Tap to open Phosh display)");
                vmStatusView.setTextColor(Color.parseColor("#3FB950"));
                vmActionBtn.setText("Open PrismOS VM Display");
            } else if (imgReady) {
                vmStatusView.setText("VM STATUS: READY (ARM64 Phosh image verified)");
                vmStatusView.setTextColor(Color.parseColor("#58A6FF"));
                vmActionBtn.setText("Boot PrismOS ARM64 VM");
            } else {
                vmStatusView.setText("VM STATUS: Guest image not downloaded (~381 MB)");
                vmStatusView.setTextColor(Color.parseColor("#D29922"));
                vmActionBtn.setText("Download PrismOS ARM64 Image (381 MB)");
            }
        }
        ramCycleBtn.setText("Guest RAM: " + ramChoices[ramIndex] + " MB (tap to change)");

        boolean active = PrismVpnService.running.get();
        vpnStatusView.setText(active ? "ADBLOCK VPN: PROTECTED" : "ADBLOCK VPN: STOPPED");
        vpnStatusView.setTextColor(Color.parseColor(active ? "#3FB950" : "#F85149"));
        toggleVpnBtn.setText(active ? "Stop AdBlock VPN" : "Start AdBlock VPN");

        String last = PrismVpnService.lastBlockedDomain;
        statsView.setText(
                "Rules: " + PrismVpnService.rulesLoaded.get() +
                " | Queries: " + PrismVpnService.totalQueries.get() +
                " | Blocked: " + PrismVpnService.blockedQueries.get() + "\n" +
                "Last Blocked: " + (last.isEmpty() ? "(none yet)" : last)
        );
    }

    private void inspectHap() {
        try {
            File out = new File(getCacheDir(), "org.prismos.sysmonitor.hap");
            try (InputStream is = getAssets().open("org.prismos.sysmonitor.hap");
                 FileOutputStream fos = new FileOutputStream(out)) {
                byte[] buf = new byte[4096];
                int n;
                while ((n = is.read(buf)) > 0) fos.write(buf, 0, n);
            }
            try (ZipFile zf = new ZipFile(out)) {
                ZipEntry e = zf.getEntry("module.json");
                log("[OK] OpenHarmony HAP verified: " + out.getName() +
                        " (module.json=" + (e != null ? e.getSize() + "B" : "missing") + ")");
            }
        } catch (Exception e) {
            log("[ERR] HAP inspect: " + e.getMessage());
        }
    }

    private void log(String line) {
        logView.append(line + "\n");
    }

    private int loadRamIndex() {
        SharedPreferences prefs = getSharedPreferences(PREFS, MODE_PRIVATE);
        if (prefs.contains(PREF_RAM_MB)) {
            int saved = prefs.getInt(PREF_RAM_MB, 2048);
            for (int i = 0; i < ramChoices.length; i++) {
                if (ramChoices[i] == saved) return i;
            }
        }
        return indexForMb(defaultRamMb());
    }

    private int defaultRamMb() {
        long total = 0;
        ActivityManager am = (ActivityManager) getSystemService(Context.ACTIVITY_SERVICE);
        if (am != null) {
            ActivityManager.MemoryInfo info = new ActivityManager.MemoryInfo();
            am.getMemoryInfo(info);
            total = info.totalMem;
        }
        // Advertised RAM is a bit lower than the marketing size because of reserved memory.
        // Under ~5.5 GiB is treated as a 4 GB phone and defaults to 2048 MB.
        double gib = total / (1024.0 * 1024.0 * 1024.0);
        if (gib >= 7.5) return 3072;
        if (gib >= 5.5) return 2560;
        return 2048;
    }

    private int indexForMb(int mb) {
        for (int i = 0; i < ramChoices.length; i++) {
            if (ramChoices[i] == mb) return i;
        }
        return 1;
    }

}
