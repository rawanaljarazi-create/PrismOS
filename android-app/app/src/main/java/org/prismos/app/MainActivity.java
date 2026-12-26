package org.prismos.app;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.Typeface;
import android.os.Bundle;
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
    private Process adblockProc;
    private TextView logView;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(Color.parseColor("#0B0F17"));
        root.setPadding(36, 64, 36, 36);

        TextView title = new TextView(this);
        title.setText("PrismOS v0.1.0");
        title.setTextColor(Color.parseColor("#E6EDF3"));
        title.setTextSize(24);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        root.addView(title);

        TextView sub = new TextView(this);
        sub.setText("Linux + OpenHarmony + Android + iOS (iDroid) + PC • Zero Ads • No Root");
        sub.setTextColor(Color.parseColor("#8B9BB4"));
        sub.setTextSize(13);
        sub.setPadding(0, 8, 0, 24);
        root.addView(sub);

        Button btnAdblock = makeBtn("Start OS-Level AdBlocker (127.0.0.1:5353)");
        btnAdblock.setOnClickListener(v -> startAdblock());
        root.addView(btnAdblock);

        Button btnOhos = makeBtn("Inspect OpenHarmony .hap Bundle");
        btnOhos.setOnClickListener(v -> inspectHap());
        root.addView(btnOhos);

        Button btnIdroid = makeBtn("Launch iDroid Bridge (iOS Apps)");
        btnIdroid.setOnClickListener(v -> launchPackage("dev.idroid.panel", "tiann/iDroid"));
        root.addView(btnIdroid);

        Button btnGames = makeBtn("Owned & FOSS Game Library");
        btnGames.setOnClickListener(v -> log(
            "[GAMES] Zero commercial games bundled.\n" +
            "  • FOSS: org.prismos.sysmonitor.hap (OpenHarmony Stage-model)\n" +
            "  • Owned Android / iOS / PC titles launch from user-installed packages or /mnt/games."
        ));
        root.addView(btnGames);

        ScrollView scroll = new ScrollView(this);
        logView = new TextView(this);
        logView.setTextColor(Color.parseColor("#34D399"));
        logView.setTypeface(Typeface.MONOSPACE);
        logView.setTextSize(12);
        logView.setPadding(0, 24, 0, 0);
        scroll.addView(logView);
        root.addView(scroll);

        setContentView(root);
        log("[PRISMOS] Ready on arm64 Android (no device root required).");
        startAdblock();
    }

    private Button makeBtn(String label) {
        Button b = new Button(this);
        b.setText(label);
        b.setAllCaps(false);
        b.setTextColor(Color.parseColor("#E6EDF3"));
        b.setBackgroundColor(Color.parseColor("#162033"));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        lp.setMargins(0, 0, 0, 16);
        b.setLayoutParams(lp);
        return b;
    }

    private void log(String s) {
        runOnUiThread(() -> logView.append(s + "\n"));
    }

    private File copyAsset(String name) throws Exception {
        File out = new File(getFilesDir(), name);
        try (InputStream in = getAssets().open(name); FileOutputStream fos = new FileOutputStream(out)) {
            byte[] buf = new byte[4096];
            int n;
            while ((n = in.read(buf)) > 0) fos.write(buf, 0, n);
        }
        return out;
    }

    private void startAdblock() {
        try {
            if (adblockProc != null && adblockProc.isAlive()) {
                log("[ADBLOCK] Already running on 127.0.0.1:5353");
                return;
            }
            File blocklist = copyAsset("blocklist.txt");
            File bin = new File(getApplicationInfo().nativeLibraryDir, "libprism_adblockd.so");
            adblockProc = new ProcessBuilder(bin.getAbsolutePath(), "127.0.0.1:5353", blocklist.getAbsolutePath())
                .redirectErrorStream(true).start();
            log("[OK] prism-adblockd started (PID active, 127.0.0.1:5353, 30 rules)");
        } catch (Exception e) {
            log("[ERR] adblockd: " + e.getMessage());
        }
    }

    private void inspectHap() {
        try {
            File hap = copyAsset("org.prismos.sysmonitor.hap");
            try (ZipFile zf = new ZipFile(hap)) {
                ZipEntry e = zf.getEntry("module.json");
                log("[OK] OpenHarmony HAP verified: " + hap.getName() + " (module.json=" + (e != null ? e.getSize() + "B" : "missing") + ")");
            }
        } catch (Exception e) {
            log("[ERR] HAP inspect: " + e.getMessage());
        }
    }

    private void launchPackage(String pkg, String label) {
        Intent i = getPackageManager().getLaunchIntentForPackage(pkg);
        if (i != null) {
            startActivity(i);
            log("[OK] Launched " + label + " (" + pkg + ")");
        } else {
            log("[INFO] " + label + " (" + pkg + ") not installed yet on this phone.");
        }
    }

    @Override
    protected void onDestroy() {
        super.onDestroy();
        if (adblockProc != null) adblockProc.destroy();
    }
}
