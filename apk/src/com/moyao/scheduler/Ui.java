package com.moyao.scheduler;

import android.content.Context;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import org.json.JSONObject;

/** 原生 UI 的构建工具：颜色、卡片、行、标签，统一视觉风格（对齐 WebUI 的深色玻璃感） */
public final class Ui {

    public static final int BG        = 0xFF0B1017;
    public static final int CARD      = 0xFF141C26;
    public static final int CARD2     = 0xFF1B2531;
    public static final int LINE      = 0x14FFFFFF;
    public static final int TXT       = 0xFFEAF1FB;
    public static final int DIM       = 0xFF93A4BA;
    public static final int DIM2      = 0xFF6F8299;
    public static final int BLUE      = 0xFF4EA1FF;
    public static final int GREEN     = 0xFF3DDC84;
    public static final int PURPLE    = 0xFF8B6CFF;
    public static final int ORANGE    = 0xFFFF9F43;
    public static final int RED       = 0xFFFF5D5D;

    private Ui() {}

    public static int dp(Context c, float v) {
        return (int) TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v,
                c.getResources().getDisplayMetrics());
    }

    public static TextView text(Context c, String s, float size, int color, boolean bold) {
        TextView t = new TextView(c);
        t.setText(s);
        t.setTextSize(size);
        t.setTextColor(color);
        if (bold) t.setTypeface(null, android.graphics.Typeface.BOLD);
        return t;
    }

    public static TextView title(Context c, String s) {
        TextView t = text(c, s, 15, TXT, true);
        t.setPadding(0, 0, 0, 0);
        return t;
    }

    public static TextView dim(Context c, String s) {
        return text(c, s, 11, DIM2, false);
    }

    /** 圆角卡片容器 */
    public static LinearLayout card(Context c, String header) {
        LinearLayout box = new LinearLayout(c);
        box.setOrientation(LinearLayout.VERTICAL);
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(CARD);
        bg.setCornerRadius(dp(c, 14));
        bg.setStroke(1, LINE);
        box.setBackground(bg);
        int p = dp(c, 14);
        box.setPadding(p, p, p, p);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, -2);
        lp.bottomMargin = dp(c, 10);
        box.setLayoutParams(lp);

        if (header != null) {
            LinearLayout h = new LinearLayout(c);
            h.setOrientation(LinearLayout.HORIZONTAL);
            h.setGravity(Gravity.CENTER_VERTICAL);
            View bar = new View(c);
            GradientDrawable bd = new GradientDrawable();
            bd.setColor(BLUE);
            bd.setCornerRadius(dp(c, 2));
            bar.setBackground(bd);
            LinearLayout.LayoutParams blp = new LinearLayout.LayoutParams(dp(c, 3), dp(c, 14));
            blp.rightMargin = dp(c, 8);
            h.addView(bar, blp);
            h.addView(text(c, header, 14, TXT, true));
            LinearLayout.LayoutParams hlp = new LinearLayout.LayoutParams(-1, -2);
            hlp.bottomMargin = dp(c, 10);
            box.addView(h, hlp);
        }
        return box;
    }

    /** 一行 "标签 ... 值" */
    public static LinearLayout kv(Context c, String k, String v) {
        LinearLayout r = new LinearLayout(c);
        r.setOrientation(LinearLayout.HORIZONTAL);
        r.setPadding(0, dp(c, 5), 0, dp(c, 5));
        TextView kk = text(c, k, 12, DIM, false);
        TextView vv = text(c, v == null ? "--" : v, 13, TXT, false);
        vv.setGravity(Gravity.END);
        r.addView(kk, new LinearLayout.LayoutParams(0, -2, 1));
        r.addView(vv, new LinearLayout.LayoutParams(-2, -2));
        return r;
    }

    /** 两列网格 */
    public static LinearLayout grid2(Context c, View left, View right) {
        LinearLayout g = new LinearLayout(c);
        g.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, -2, 1);
        lp.rightMargin = dp(c, 10);
        g.addView(left, lp);
        g.addView(right, new LinearLayout.LayoutParams(0, -2, 1));
        return g;
    }

    /** 小卡片（指标块） */
    public static LinearLayout kpi(Context c, String label, String value, String sub, int color) {
        LinearLayout b = new LinearLayout(c);
        b.setOrientation(LinearLayout.VERTICAL);
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(CARD);
        bg.setCornerRadius(dp(c, 12));
        bg.setStroke(1, LINE);
        b.setBackground(bg);
        int p = dp(c, 12);
        b.setPadding(p, p, p, p);

        b.addView(dim(c, label));
        TextView v = text(c, value == null ? "--" : value, 19, color, true);
        v.setPadding(0, dp(c, 4), 0, 0);
        b.addView(v);
        if (sub != null && !sub.isEmpty()) b.addView(dim(c, sub));
        return b;
    }

    /** 可滚动页面容器 */
    public static ScrollView page(Context c) {
        ScrollView s = new ScrollView(c);
        s.setFillViewport(true);
        s.setVerticalScrollBarEnabled(false);
        s.setClipToPadding(false);
        s.setPadding(0, 0, 0, dp(c, 8));
        return s;
    }

    // ---------------- JSON 取值（容错）----------------

    public static int i(JSONObject o, String k, int def) {
        return o == null ? def : o.optInt(k, def);
    }

    public static long l(JSONObject o, String k, long def) {
        return o == null ? def : o.optLong(k, def);
    }

    public static String s(JSONObject o, String k, String def) {
        if (o == null) return def;
        String v = o.optString(k, def);
        return (v == null || v.isEmpty() || "null".equals(v)) ? def : v;
    }

    public static JSONObject obj(JSONObject o, String k) {
        return o == null ? null : o.optJSONObject(k);
    }

    /** 时长：小时 → 4h33m */
    public static String dur(double h) {
        if (!(h > 0) || Double.isInfinite(h) || Double.isNaN(h)) return "--";
        int H = (int) Math.floor(h);
        int M = (int) Math.round((h - H) * 60);
        if (M == 60) { H++; M = 0; }
        return H > 0 ? (H + "h" + (M > 0 ? M + "m" : "")) : (M + "m");
    }

    /** 温度：0.1℃ 或 毫℃ → ℃ */
    public static int tempC(int raw) {
        if (raw > 1000) return raw / 1000;
        return raw / 10;
    }
}
