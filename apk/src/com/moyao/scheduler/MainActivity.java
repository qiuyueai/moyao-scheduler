package com.moyao.scheduler;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

import org.json.JSONArray;
import org.json.JSONObject;

/**
 * 原生主框架：底部导航 + 页面容器 + 数据轮询。
 *
 * 与 WebView 版的区别：
 *  - 页面切换只做 View 的 VISIBLE 切换，不重建任何东西
 *  - 数据在后台线程取，主线程只做 setText
 *  - 轮询按当前页面只更新该页
 */
public class MainActivity extends Activity {

    private static final long POLL_MS = 2000;

    private FrameLayout content;
    private LinearLayout nav;
    private final TextView[] navLabels = new TextView[4];
    private final View[] navDots = new View[4];

    private HomePage home;
    private View curPage;
    private int curTab = 0;

    private final Handler poll = new Handler(Looper.getMainLooper());
    private volatile boolean polling = true;
    private long heavyAt = 0;

    private static final String[] TABS = {"概览", "曲线", "调度", "更多"};

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        setupWindow();

        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(Ui.BG);
        setContentView(root);

        // 内容区
        content = new FrameLayout(this);
        root.addView(content, new FrameLayout.LayoutParams(-1, -1));

        // 底部导航
        nav = buildNav();
        FrameLayout.LayoutParams nlp = new FrameLayout.LayoutParams(-1, -2);
        nlp.gravity = Gravity.BOTTOM;
        root.addView(nav, nlp);

        // 模块就绪检查（后台线程）
        new Thread(new Runnable() {
            @Override public void run() {
                final boolean ok = Api.ready();
                runOnUiThread(new Runnable() {
                    @Override public void run() {
                        if (!ok) { showOnboard(); return; }
                        buildPages();
                        switchTab(0);
                        startPolling();
                    }
                });
            }
        }).start();
    }

    private void setupWindow() {
        Window w = getWindow();
        w.addFlags(WindowManager.LayoutParams.FLAG_DRAWS_SYSTEM_BAR_BACKGROUNDS);
        w.setStatusBarColor(Color.TRANSPARENT);
        w.setNavigationBarColor(Color.TRANSPARENT);
        try {
            if (Build.VERSION.SDK_INT >= 30) {
                w.setDecorFitsSystemWindows(false);
                WindowInsetsController c = w.getInsetsController();
                if (c != null) {
                    c.setSystemBarsBehavior(
                        WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
                }
            } else {
                w.getDecorView().setSystemUiVisibility(
                    View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                  | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
                  | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN);
            }
        } catch (Exception ignored) {}
    }

    // ---------------- 底部导航 ----------------

    private LinearLayout buildNav() {
        LinearLayout bar = new LinearLayout(this);
        bar.setOrientation(LinearLayout.HORIZONTAL);
        bar.setGravity(Gravity.CENTER);

        GradientDrawable bg = new GradientDrawable();
        bg.setColor(0xE6141C26);
        bg.setCornerRadius(Ui.dp(this, 26));
        bg.setStroke(1, Ui.LINE);
        bar.setBackground(bg);

        int ph = Ui.dp(this, 6), pv = Ui.dp(this, 8);
        int top = Ui.dp(this, 6), bottom = Ui.dp(this, 10);
        bar.setPadding(ph, pv, ph, pv);

        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, -2);
        lp.setMargins(Ui.dp(this, 16), 0, Ui.dp(this, 16), bottom + top);
        // 底部安全区（手势条）
        lp.bottomMargin = Ui.dp(this, 12);
        bar.setLayoutParams(lp);

        for (int i = 0; i < TABS.length; i++) {
            final int idx = i;
            LinearLayout item = new LinearLayout(this);
            item.setOrientation(LinearLayout.VERTICAL);
            item.setGravity(Gravity.CENTER);
            item.setPadding(0, Ui.dp(this, 6), 0, Ui.dp(this, 6));

            View dot = new View(this);
            GradientDrawable dd = new GradientDrawable();
            dd.setColor(Ui.DIM2);
            dd.setCornerRadius(Ui.dp(this, 2));
            dot.setBackground(dd);
            LinearLayout.LayoutParams dlp =
                new LinearLayout.LayoutParams(Ui.dp(this, 4), Ui.dp(this, 4));
            dlp.bottomMargin = Ui.dp(this, 3);
            item.addView(dot, dlp);
            navDots[i] = dot;

            TextView lb = Ui.text(this, TABS[i], 11, Ui.DIM2, false);
            item.addView(lb);
            navLabels[i] = lb;

            item.setOnClickListener(new View.OnClickListener() {
                @Override public void onClick(View v) { switchTab(idx); }
            });

            LinearLayout.LayoutParams ilp = new LinearLayout.LayoutParams(0, -2, 1);
            bar.addView(item, ilp);
        }
        return bar;
    }

    private void switchTab(int idx) {
        curTab = idx;
        for (int i = 0; i < TABS.length; i++) {
            boolean on = i == idx;
            navLabels[i].setTextColor(on ? Ui.BLUE : Ui.DIM2);
            ((GradientDrawable) navDots[i].getBackground()).setColor(on ? Ui.BLUE : Ui.DIM2);
        }
        if (idx == 0 && home != null) {
            curPage = home;
            content.removeAllViews();
            content.addView(home, new FrameLayout.LayoutParams(-1, -1));
            return;
        }
        // 其他页面先给占位（逐步补齐）
        content.removeAllViews();
        content.addView(placeholder(TABS[idx]), new FrameLayout.LayoutParams(-1, -1));
    }

    private View placeholder(String name) {
        android.widget.ScrollView s = new android.widget.ScrollView(this);
        s.setBackgroundColor(Ui.BG);
        LinearLayout l = new LinearLayout(this);
        l.setOrientation(LinearLayout.VERTICAL);
        int p = Ui.dp(this, 16);
        l.setPadding(p, Ui.dp(this, 40), p, Ui.dp(this, 90));
        TextView t = Ui.text(this, name, 18, Ui.TXT, true);
        l.addView(t);
        l.addView(Ui.dim(this, "该页面正在迁移到原生实现"));
        s.addView(l);
        return s;
    }

    // ---------------- 数据 ----------------

    private void buildPages() {
        home = new HomePage(this);
    }

    private void startPolling() {
        poll.post(new Runnable() {
            @Override public void run() {
                if (!polling) return;
                fetchCurrent();
                poll.postDelayed(this, POLL_MS);
            }
        });
    }

    private void fetchCurrent() {
        // 概览页：status + power 每次刷；devinfo/profile 低频刷
        Api.json("status", new Api.Cb() {
            @Override public void onResult(JSONObject status, String err) {
                Api.json("power", new Api.Cb() {
                    @Override public void onResult(JSONObject power, String err2) {
                        long now = System.currentTimeMillis();
                        boolean needHeavy = now - heavyAt > 30000;
                        if (needHeavy) heavyAt = now;
                        if (needHeavy) {
                            Api.json("devinfo", new Api.Cb() {
                                @Override public void onResult(JSONObject dev, String e3) {
                                    Api.json("profile show", new Api.Cb() {
                                        @Override public void onResult(JSONObject prof, String e4) {
                                            if (home != null) home.setData(status, power, dev, prof, null);
                                        }
                                    });
                                }
                            });
                        } else if (home != null) {
                            home.setData(status, power, null, null, null);
                        }
                    }
                });
            }
        });
    }

    private void showOnboard() {
        content.removeAllViews();
        LinearLayout l = new LinearLayout(this);
        l.setOrientation(LinearLayout.VERTICAL);
        int p = Ui.dp(this, 28);
        l.setPadding(p, Ui.dp(this, 90), p, p);
        l.setBackgroundColor(Ui.BG);

        l.addView(Ui.text(this, "需要模块与 root", 24, Ui.TXT, true));
        TextView d = Ui.text(this,
                "1. 在 KernelSU / APatch / Magisk 中刷入「濹瑶调度」模块并重启\n"
              + "2. 在 root 管理器里给「濹瑶调度」授权\n"
              + "3. 回到本应用重新进入\n\n"
              + "如果已刷入但仍看到此页，请检查 root 授权是否给了本应用。",
                14, Ui.DIM, false);
        d.setPadding(0, Ui.dp(this, 20), 0, 0);
        d.setLineSpacing(Ui.dp(this, 6), 1f);
        l.addView(d);
        content.addView(l, new FrameLayout.LayoutParams(-1, -1));
    }

    @Override
    protected void onResume() {
        super.onResume();
        polling = true;
        poll.removeCallbacksAndMessages(null);
        startPolling();
    }

    @Override
    protected void onPause() {
        super.onPause();
        polling = false;
        poll.removeCallbacksAndMessages(null);
    }

    @Override
    protected void onDestroy() {
        polling = false;
        poll.removeCallbacksAndMessages(null);
        super.onDestroy();
    }
}
