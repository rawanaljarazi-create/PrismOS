package org.prismos.app;

import android.app.Activity;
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

    private TextView statusView;
    private TextView statsView;
    private TextView logView;
    private Button toggleVpnBtn;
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
        root.setPadding(40, 64, 40, 40);

        TextView title = new TextView(this);
        title.setText("PrismOS v0.2.0");
        title.setTextColor(Color.WHITE);
        title.setTextSize(26);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        root.addView(title);

        TextView sub = new TextView(this);
        sub.setText("Real Non-Root Android VpnService DNS AdBlocker");
        sub.setTextColor(Color.parseColor("#8B949E"));
        sub.setTextSize(14);
        sub.setPadding(0, 6, 0, 28);
        root.addView(sub);

        statusView = new TextView(this);
        statusView.setTextSize(16);
        statusView.setTypeface(Typeface.DEFAULT_BOLD);
        statusView.setPadding(24, 20, 24, 20);
        statusView.setBackgroundColor(Color.parseColor("#161B22"));
        root.addView(statusView);

        statsView = new TextView(this);
        statsView.setTextColor(Color.parseColor("#C9D1D9"));
        statsView.setTextSize(14);
        statsView.setTypeface(Typeface.MONOSPACE);
        statsView.setPadding(24, 20, 24, 24);
        statsView.setBackgroundColor(Color.parseColor("#161B22"));
        root.addView(statsView);

        toggleVpnBtn = new Button(this);
        toggleVpnBtn.setTextSize(16);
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
        logView.setPadding(0, 20, 0, 0);

        ScrollView scroll = new ScrollView(this);
        scroll.addView(logView);
        root.addView(scroll);

        setContentView(root);
        log("PrismOS v0.2.0 ready. Tap Start AdBlock VPN to filter DNS system-wide without root.");
        refreshUi();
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
            log("[OK] Starting PrismOS local VpnService DNS sinkhole (upstream: 1.1.1.1 / 9.9.9.9)");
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
        boolean active = PrismVpnService.running.get();
        statusView.setText(active ? "STATUS: PROTECTED (VPN Active)" : "STATUS: STOPPED");
        statusView.setTextColor(Color.parseColor(active ? "#3FB950" : "#F85149"));
        toggleVpnBtn.setText(active ? "Stop AdBlock VPN" : "Start AdBlock VPN");

        String last = PrismVpnService.lastBlockedDomain;
        statsView.setText(
                "Blocklist Rules : " + PrismVpnService.rulesLoaded.get() + "\n" +
                "Total Queries   : " + PrismVpnService.totalQueries.get() + "\n" +
                "Blocked Ads     : " + PrismVpnService.blockedQueries.get() + "\n" +
                "Allowed Queries : " + PrismVpnService.allowedQueries.get() + "\n" +
                "Last Blocked    : " + (last.isEmpty() ? "(none yet)" : last)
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
}
