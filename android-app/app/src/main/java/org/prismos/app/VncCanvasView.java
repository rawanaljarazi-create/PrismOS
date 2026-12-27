package org.prismos.app;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.RectF;
import android.text.InputType;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.inputmethod.BaseInputConnection;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputConnection;

public class VncCanvasView extends View {
    private Bitmap currentBitmap;
    private RfbClient rfbClient;
    private final Paint paint = new Paint(Paint.FILTER_BITMAP_FLAG);
    private final Rect srcRect = new Rect();
    private final RectF dstRect = new RectF();
    private boolean ctrlPending = false;

    public VncCanvasView(Context context) {
        super(context);
        setFocusable(true);
        setFocusableInTouchMode(true);
        setBackgroundColor(Color.BLACK);
    }

    public void setRfbClient(RfbClient client) {
        this.rfbClient = client;
    }

    public void setCtrlPending(boolean pending) {
        this.ctrlPending = pending;
    }

    public boolean isCtrlPending() {
        return ctrlPending;
    }

    public void updateBitmap(Bitmap bmp) {
        this.currentBitmap = bmp;
        postInvalidate();
    }

    @Override
    protected void onDraw(Canvas canvas) {
        super.onDraw(canvas);
        canvas.drawColor(Color.BLACK);
        Bitmap bmp = currentBitmap;
        if (bmp == null || bmp.isRecycled()) return;

        int vw = getWidth();
        int vh = getHeight();
        int bw = bmp.getWidth();
        int bh = bmp.getHeight();
        if (vw <= 0 || vh <= 0 || bw <= 0 || bh <= 0) return;

        float scale = Math.min((float) vw / bw, (float) vh / bh);
        float dw = bw * scale;
        float dh = bh * scale;
        float left = (vw - dw) / 2f;
        float top = (vh - dh) / 2f;

        srcRect.set(0, 0, bw, bh);
        dstRect.set(left, top, left + dw, top + dh);
        canvas.drawBitmap(bmp, srcRect, dstRect, paint);
    }

    @Override
    public boolean onTouchEvent(MotionEvent event) {
        RfbClient client = rfbClient;
        if (client == null || dstRect.width() <= 0 || dstRect.height() <= 0) return true;

        float nx = (event.getX() - dstRect.left) / dstRect.width();
        float ny = (event.getY() - dstRect.top) / dstRect.height();
        int gx = Math.round(nx * client.getWidth());
        int gy = Math.round(ny * client.getHeight());

        switch (event.getActionMasked()) {
            case MotionEvent.ACTION_DOWN:
                requestFocus();
                client.sendPointerEvent(1, gx, gy);
                return true;
            case MotionEvent.ACTION_MOVE:
                client.sendPointerEvent(1, gx, gy);
                return true;
            case MotionEvent.ACTION_UP:
            case MotionEvent.ACTION_CANCEL:
                client.sendPointerEvent(0, gx, gy);
                return true;
        }
        return super.onTouchEvent(event);
    }

    @Override
    public boolean onCheckIsTextEditor() {
        return true;
    }

    @Override
    public InputConnection onCreateInputConnection(EditorInfo outAttrs) {
        outAttrs.inputType = InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS;
        outAttrs.imeOptions = EditorInfo.IME_FLAG_NO_FULLSCREEN | EditorInfo.IME_ACTION_NONE;
        return new BaseInputConnection(this, false) {
            @Override
            public boolean commitText(CharSequence text, int newCursorPosition) {
                if (rfbClient != null && text != null) {
                    for (int i = 0; i < text.length(); i++) {
                        sendUnicodeChar(text.charAt(i));
                    }
                }
                return true;
            }

            @Override
            public boolean deleteSurroundingText(int beforeLength, int afterLength) {
                if (rfbClient != null) {
                    for (int i = 0; i < beforeLength; i++) {
                        rfbClient.sendKeyTap(0xFF08); // BackSpace
                    }
                }
                return true;
            }

            @Override
            public boolean sendKeyEvent(KeyEvent event) {
                return handleKeyEvent(event);
            }
        };
    }

    @Override
    public boolean onKeyDown(int keyCode, KeyEvent event) {
        if (handleKeyEvent(event)) return true;
        return super.onKeyDown(keyCode, event);
    }

    private boolean handleKeyEvent(KeyEvent event) {
        if (rfbClient == null || event.getAction() != KeyEvent.ACTION_DOWN) return false;
        int code = event.getKeyCode();
        int keysym = mapAndroidKeyCode(code);
        if (keysym != 0) {
            sendWithOptionalCtrl(keysym);
            return true;
        }
        int unicode = event.getUnicodeChar();
        if (unicode > 0) {
            sendUnicodeChar((char) unicode);
            return true;
        }
        return false;
    }

    private void sendUnicodeChar(char ch) {
        if (rfbClient == null) return;
        if (ch == '\n') {
            rfbClient.sendKeyTap(0xFF0D); // Return
            return;
        }
        int keysym = (ch >= 0x20 && ch <= 0x7E) ? (int) ch : (0x01000000 | (int) ch);
        sendWithOptionalCtrl(keysym);
    }

    private void sendWithOptionalCtrl(int keysym) {
        if (ctrlPending) {
            ctrlPending = false;
            rfbClient.sendKeyEvent(true, 0xFFE3); // Control_L
            rfbClient.sendKeyTap(keysym);
            rfbClient.sendKeyEvent(false, 0xFFE3);
        } else {
            rfbClient.sendKeyTap(keysym);
        }
    }

    private static int mapAndroidKeyCode(int keyCode) {
        switch (keyCode) {
            case KeyEvent.KEYCODE_ENTER: return 0xFF0D;
            case KeyEvent.KEYCODE_DEL: return 0xFF08;
            case KeyEvent.KEYCODE_FORWARD_DEL: return 0xFFFF;
            case KeyEvent.KEYCODE_TAB: return 0xFF09;
            case KeyEvent.KEYCODE_ESCAPE: return 0xFF1B;
            case KeyEvent.KEYCODE_DPAD_UP: return 0xFF52;
            case KeyEvent.KEYCODE_DPAD_DOWN: return 0xFF54;
            case KeyEvent.KEYCODE_DPAD_LEFT: return 0xFF51;
            case KeyEvent.KEYCODE_DPAD_RIGHT: return 0xFF53;
            case KeyEvent.KEYCODE_MOVE_HOME: return 0xFF50;
            case KeyEvent.KEYCODE_MOVE_END: return 0xFF57;
            default: return 0;
        }
    }
}
