package com.moyao.scheduler;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.RectF;
import android.view.View;

/** 电量环：纯 Canvas 绘制，比 WebView 里的 SVG 环快得多 */
public class SocRingView extends View {

    private final Paint pBg = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint pFg = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint pTx = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint pSub = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final RectF oval = new RectF();

    private int soc = 0;
    private String sub = "";

    public SocRingView(Context c) {
        super(c);
        float w = Ui.dp(c, 9);
        pBg.setStyle(Paint.Style.STROKE);
        pBg.setStrokeWidth(w);
        pBg.setColor(0x14FFFFFF);

        pFg.setStyle(Paint.Style.STROKE);
        pFg.setStrokeWidth(w);
        pFg.setStrokeCap(Paint.Cap.ROUND);
        pFg.setColor(Ui.GREEN);

        pTx.setTextAlign(Paint.Align.CENTER);
        pTx.setColor(Ui.TXT);
        pTx.setFakeBoldText(true);

        pSub.setTextAlign(Paint.Align.CENTER);
        pSub.setColor(Ui.DIM);
    }

    public void set(int soc, String sub) {
        this.soc = Math.max(0, Math.min(100, soc));
        this.sub = sub == null ? "" : sub;
        // 颜色随电量变化
        int c = Ui.GREEN;
        if (soc <= 15) c = Ui.RED;
        else if (soc <= 30) c = Ui.ORANGE;
        pFg.setColor(c);
        invalidate();
    }

    @Override
    protected void onDraw(Canvas cv) {
        super.onDraw(cv);
        int w = getWidth(), h = getHeight();
        int size = Math.min(w, h);
        float stroke = pBg.getStrokeWidth();
        float inset = stroke / 2f + 2;
        oval.set((w - size) / 2f + inset, (h - size) / 2f + inset,
                 (w + size) / 2f - inset, (h + size) / 2f - inset);

        cv.drawArc(oval, 0, 360, false, pBg);

        float start = -90;
        float sweep = 360f * soc / 100f;
        if (sweep > 0) cv.drawArc(oval, start, sweep, false, pFg);

        pTx.setTextSize(size * 0.26f);
        pSub.setTextSize(size * 0.11f);

        float cy = h / 2f;
        cv.drawText(soc + "%", w / 2f, cy + size * 0.06f, pTx);
        if (!sub.isEmpty()) cv.drawText(sub, w / 2f, cy + size * 0.22f, pSub);
    }

    @Override
    protected void onMeasure(int ws, int hs) {
        int size = Ui.dp(getContext(), 110);
        int w = resolveSize(size, ws);
        int h = resolveSize(size, hs);
        setMeasuredDimension(w, h);
    }
}
