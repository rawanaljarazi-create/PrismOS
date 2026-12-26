package org.prismos.app;

import android.app.Activity;
import android.os.Bundle;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;

public class MainActivity extends Activity {
    private TextView logView;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(40, 64, 40, 40);
        root.setBackgroundColor(0xFF0A0E14);

        TextView title = new TextView(this);
        title.setText("PrismOS v0.1.0 (Non-Root Android Host)");
        title.setTextColor(0xFFE6EDF3);
        title.setTextSize(20f);
        root.addView(title);

        TextView sub = new TextView(this);
        sub.setText("Bundled: prism-init-arm64, prism-adblockd-arm64, 30-rule DNS blocklist, org.prismos.sysmonitor.hap");
        sub.setTextColor(0xFF8B9BB4);
        sub.setPadding(0, 12, 0, 24);
        root.addView(sub);

        Button extractBtn = new Button(this);
        extractBtn.setText("Stage PrismOS Payload to App Storage");
        extractBtn.setOnClickListener(v -> stageAssets());
        root.addView(extractBtn);

        logView = new TextView(this);
        logView.setTextColor(0xFF22C55E);
        logView.setPadding(0, 24, 0, 0);
        logView.setText("Ready. Tap above to extract arm64 binaries & OpenHarmony .hap bundle.");
        ScrollView sv = new ScrollView(this);
        sv.addView(logView);
        root.addView(sv);

        setContentView(root);
    }

    private void stageAssets() {
        String[] files = {
            "bin/prism-init-arm64",
            "bin/prism-adblockd-arm64",
            "etc/adblock/blocklist.txt",
            "apps/ohos/org.prismos.sysmonitor.hap"
        };
        StringBuilder sb = new StringBuilder();
        for (String rel : files) {
            try (InputStream in = getAssets().open(rel)) {
                File out = new File(getFilesDir(), rel);
                out.getParentFile().mkdirs();
                try (FileOutputStream fos = new FileOutputStream(out)) {
                    byte[] buf = new byte[8192];
                    int n;
                    while ((n = in.read(buf)) > 0) fos.write(buf, 0, n);
                }
                if (rel.startsWith("bin/")) out.setExecutable(true);
                sb.append("[OK] ").append(out.getAbsolutePath()).append("\n");
            } catch (Exception e) {
                sb.append("[ERR] ").append(rel).append(": ").append(e.getMessage()).append("\n");
            }
        }
        logView.setText(sb.toString());
    }
}
