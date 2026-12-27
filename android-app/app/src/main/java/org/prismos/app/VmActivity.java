package org.prismos.app;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.Typeface;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.view.inputmethod.InputMethodManager;
import android.widget.Button;
import android.widget.HorizontalScrollView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

public class VmActivity extends Activity implements RfbClient.Listener, PrismVmService.LogListener {
    private VncCanvasView canvasView;
    private TextView statusBadge;
    private TextView logText;
    private ScrollView logScroll;
    private RfbClient rfbClient;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private boolean active = false;

    private final Runnable connectRetry = new Runnable() {
        @Override
        public void run() {
            if (!active) return;
            if (!PrismVmService.running.get()) {
                statusBadge.setText("VM: " + PrismVmService.statusText);
                return;
            }
            statusBadge.setText("Connecting to QEMU display...");
            rfbClient = new RfbClient("127.0.0.1", PrismVmService.VNC_PORT, VmActivity.this);
            rfbClient.start();
            canvasView.setRfbClient(rfbClient);
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(Color.BLACK);

        // Top toolbar
        LinearLayout topBar = new LinearLayout(this);
        topBar.setOrientation(LinearLayout.HORIZONTAL);
        topBar.setBackgroundColor(Color.parseColor("#161B22"));
        topBar.setPadding(16, 12, 16, 12);

        statusBadge = new TextView(this);
        statusBadge.setText("Booting PrismOS ARM64...");
        statusBadge.setTextColor(Color.parseColor("#58A6FF"));
        statusBadge.setTextSize(13);
        statusBadge.setTypeface(Typeface.DEFAULT_BOLD);
        LinearLayout.LayoutParams statusLp = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        topBar.addView(statusBadge, statusLp);

        Button kbdBtn = makeSmallBtn("KBD");
        kbdBtn.setOnClickListener(v -> toggleSoftKeyboard());
        topBar.addView(kbdBtn);

        Button logBtn = makeSmallBtn("LOG");
        logBtn.setOnClickListener(v -> {
            boolean show = logScroll.getVisibility() != View.VISIBLE;
            logScroll.setVisibility(show ? View.VISIBLE : View.GONE);
            if (show) {
                logText.setText(PrismVmService.getLogSnapshot());
                logScroll.post(() -> logScroll.fullScroll(View.FOCUS_DOWN));
            }
        });
        topBar.addView(logBtn);

        Button stopBtn = makeSmallBtn("STOP");
        stopBtn.setTextColor(Color.parseColor("#F85149"));
        stopBtn.setOnClickListener(v -> {
            Intent stop = new Intent(this, PrismVmService.class);
            stop.setAction(PrismVmService.ACTION_STOP);
            startService(stop);
            finish();
        });
        topBar.addView(stopBtn);

        root.addView(topBar);

        // Special keys bar
        HorizontalScrollView keyScroll = new HorizontalScrollView(this);
        keyScroll.setBackgroundColor(Color.parseColor("#0D1117"));
        LinearLayout keyRow = new LinearLayout(this);
        keyRow.setOrientation(LinearLayout.HORIZONTAL);
        keyRow.setPadding(8, 4, 8, 4);

        addKeyBtn(keyRow, "Esc", 0xFF1B);
        addKeyBtn(keyRow, "Tab", 0xFF09);
        Button ctrlBtn = makeSmallBtn("Ctrl");
        ctrlBtn.setOnClickListener(v -> {
            boolean next = !canvasView.isCtrlPending();
            canvasView.setCtrlPending(next);
            ctrlBtn.setTextColor(next ? Color.parseColor("#3FB950") : Color.WHITE);
        });
        keyRow.addView(ctrlBtn);
        addKeyBtn(keyRow, "Super", 0xFFEB);
        addKeyBtn(keyRow, "Enter", 0xFF0D);
        addKeyBtn(keyRow, "Bksp", 0xFF08);
        addKeyBtn(keyRow, "↑", 0xFF52);
        addKeyBtn(keyRow, "↓", 0xFF54);
        addKeyBtn(keyRow, "←", 0xFF51);
        addKeyBtn(keyRow, "→", 0xFF53);

        keyScroll.addView(keyRow);
        root.addView(keyScroll);

        // Main VM display canvas
        canvasView = new VncCanvasView(this);
        LinearLayout.LayoutParams canvasLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f);
        root.addView(canvasView, canvasLp);

        // Collapsible serial/QEMU log pane
        logScroll = new ScrollView(this);
        logScroll.setBackgroundColor(Color.parseColor("#0D1117"));
        logScroll.setVisibility(View.GONE);
        logText = new TextView(this);
        logText.setTextColor(Color.parseColor("#8B949E"));
        logText.setTextSize(11);
        logText.setTypeface(Typeface.MONOSPACE);
        logText.setPadding(16, 12, 16, 12);
        logScroll.addView(logText);
        root.addView(logScroll, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 420));

        setContentView(root);
    }

    private Button makeSmallBtn(String label) {
        Button b = new Button(this);
        b.setText(label);
        b.setTextSize(12);
        b.setTextColor(Color.WHITE);
        b.setBackgroundColor(Color.parseColor("#21262D"));
        b.setPadding(18, 6, 18, 6);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.setMargins(6, 0, 6, 0);
        b.setLayoutParams(lp);
        return b;
    }

    private void addKeyBtn(LinearLayout row, String label, int keysym) {
        Button b = makeSmallBtn(label);
        b.setOnClickListener(v -> {
            if (rfbClient != null) rfbClient.sendKeyTap(keysym);
        });
        row.addView(b);
    }

    private void toggleSoftKeyboard() {
        canvasView.requestFocus();
        InputMethodManager imm = (InputMethodManager) getSystemService(Context.INPUT_METHOD_SERVICE);
        if (imm != null) {
            imm.toggleSoftInput(InputMethodManager.SHOW_FORCED, 0);
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        active = true;
        PrismVmService.addLogListener(this);
        ui.postDelayed(connectRetry, 800);
    }

    @Override
    protected void onPause() {
        active = false;
        ui.removeCallbacks(connectRetry);
        PrismVmService.removeLogListener(this);
        if (rfbClient != null) {
            rfbClient.stop();
            rfbClient = null;
        }
        super.onPause();
    }

    @Override
    public void onConnected(int width, int height) {
        ui.post(() -> {
            statusBadge.setText("PrismOS ARM64 (" + width + "x" + height + ")");
            statusBadge.setTextColor(Color.parseColor("#3FB950"));
        });
    }

    @Override
    public void onFrameUpdated(Bitmap framebuffer) {
        canvasView.updateBitmap(framebuffer);
    }

    @Override
    public void onDisconnected(String reason) {
        ui.post(() -> {
            if (!active) return;
            statusBadge.setText("Waiting for QEMU VNC...");
            statusBadge.setTextColor(Color.parseColor("#D29922"));
            ui.postDelayed(connectRetry, 1500);
        });
    }

    @Override
    public void onLogLine(String line) {
        ui.post(() -> {
            if (logScroll.getVisibility() == View.VISIBLE) {
                logText.append(line + "\n");
                logScroll.post(() -> logScroll.fullScroll(View.FOCUS_DOWN));
            }
        });
    }
}
