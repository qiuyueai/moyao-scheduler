package com.moyao.scheduler;

import android.content.Context;
import android.view.Gravity;
import android.view.View;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import org.json.JSONArray;
import org.json.JSONObject;

/** 概览页：电量环 + 设备参数 + 四项统计 + 关键指标 */
public class HomePage extends ScrollView {

    private final LinearLayout box;
    private final SocRingView ring;
    private final TextView tvVolt, tvPower, tvTemp, tvHealth, tvFullInfo;
    private final LinearLayout devBox, statsBox;
    private final TextView kCharge, kSoh, kChip, kAvail;

    private JSONObject status, power, devinfo, profile;
    private JSONArray series;

    public HomePage(Context c) {
        super(c);
        setBackgroundColor(Ui.BG);
        setFillViewport(true);
        setVerticalScrollBarEnabled(false);

        box = new LinearLayout(c);
        box.setOrientation(LinearLayout.VERTICAL);
        int p = Ui.dp(c, 12);
        box.setPadding(p, Ui.dp(c, 8), p, Ui.dp(c, 90));
        addView(box, new ScrollView.LayoutParams(-1, -2));

        // ---------- 电量环卡片 ----------
        LinearLayout hero = Ui.card(c, null);
        LinearLayout row = new LinearLayout(c);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);

        ring = new SocRingView(c);
        LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(Ui.dp(c, 108), Ui.dp(c, 108));
        rlp.rightMargin = Ui.dp(c, 14);
        row.addView(ring, rlp);

        LinearLayout right = new LinearLayout(c);
        right.setOrientation(LinearLayout.VERTICAL);
        tvVolt = Ui.text(c, "-- V", 26, Ui.TXT, true);
        tvPower = Ui.text(c, "功率 --", 13, Ui.DIM, false);
        tvTemp = Ui.text(c, "温度 --", 13, Ui.DIM, false);
        tvHealth = Ui.text(c, "健康 --", 13, Ui.DIM, false);
        tvFullInfo = Ui.dim(c, "");
        right.addView(tvVolt);
        right.addView(tvPower);
        right.addView(tvTemp);
        right.addView(tvHealth);
        right.addView(tvFullInfo);
        row.addView(right, new LinearLayout.LayoutParams(0, -2, 1));

        hero.addView(row);
        box.addView(hero);

        // ---------- 设备参数 ----------
        devBox = Ui.card(c, "设备参数");
        box.addView(devBox);

        // ---------- 四项统计 ----------
        statsBox = Ui.card(c, null);
        LinearLayout krow = new LinearLayout(c);
        krow.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout k1 = Ui.kpi(c, "充电功率", "--", "", Ui.BLUE);
        LinearLayout k2 = Ui.kpi(c, "SOH", "--", "", Ui.TXT);
        LinearLayout k3 = Ui.kpi(c, "芯片估算", "--", "", Ui.TXT);
        LinearLayout k4 = Ui.kpi(c, "可用时长", "--", "", Ui.TXT);
        addWeight(krow, k1); addWeight(krow, k2);
        addWeight(krow, k3); addWeight(krow, k4);
        statsBox.addView(krow);

        kCharge = (TextView) k1.getChildAt(1);
        kSoh    = (TextView) k2.getChildAt(1);
        kChip   = (TextView) k3.getChildAt(1);
        kAvail  = (TextView) k4.getChildAt(1);
        box.addView(statsBox);

        // 先渲染骨架
        render();
    }

    private void addWeight(LinearLayout parent, View v) {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, -2, 1);
        lp.rightMargin = Ui.dp(getContext(), 6);
        parent.addView(v, lp);
    }

    /** 框架层把取到的数据推进来（都在主线程） */
    public void setData(JSONObject status, JSONObject power,
                        JSONObject devinfo, JSONObject profile, JSONArray series) {
        if (status != null) this.status = status;
        if (power != null) this.power = power;
        if (devinfo != null) this.devinfo = devinfo;
        if (profile != null) this.profile = profile;
        if (series != null) this.series = series;
        render();
    }

    private void render() {
        Context c = getContext();
        JSONObject b = Ui.obj(status, "batt");
        JSONObject sy = Ui.obj(status, "sys");
        JSONObject pw = power;

        // ---- 电量环 ----
        int soc = Ui.i(b, "soc", 0);
        int temp = Ui.tempC(Ui.i(b, "temp_dc", 0));
        long voltUv = Ui.l(b, "volt_uv", 0);
        int cells = Ui.i(pw, "cells", 1);
        if (cells <= 0) cells = 1;
        String st = Ui.s(b, "status", "");
        boolean charging = pw != null ? pw.optBoolean("charging", false)
                : (st.contains("Charging") || st.contains("Full"));

        ring.set(soc, charging ? "Charging" : (soc > 0 ? "Discharging" : ""));

        StringBuilder vb = new StringBuilder();
        vb.append(String.format(java.util.Locale.US, "%.3f", voltUv / 1e6)).append("V");
        if (cells > 1) {
            long cv = voltUv / cells;
            vb.append("  ").append(cells).append("S · 单芯 ")
              .append(String.format(java.util.Locale.US, "%.2f", cv / 1e6)).append("V");
        }
        tvVolt.setText(vb.toString());

        double w = Math.abs(charging
                ? (long) (pw != null ? pw.optDouble("pwr_in_uw", 0) : 0)
                : (long) (pw != null ? pw.optDouble("pwr_out_uw", 0) : 0)) / 1e6;
        if (w == 0 && b != null) w = Math.abs(Ui.l(b, "pwr_uw", 0)) / 1e6;
        tvPower.setText((charging ? "充电功率 " : "功耗 ")
                + String.format(java.util.Locale.US, "%.2f", w) + " W");
        tvTemp.setText("温度 " + temp + " ℃");
        tvHealth.setText("健康 " + Ui.s(b, "health", "--"));

        long full = Ui.l(b, "full_uah", 0), design = Ui.l(b, "design_uah", 0);
        tvFullInfo.setText("满充 " + (full / 1000) + "mAh · 设计 " + (design / 1000)
                + "mAh · " + Ui.i(b, "cycle", 0) + " 循环"
                + (cells > 1 ? " · 双电芯" : ""));

        // ---- 设备参数 ----
        devBox.removeViews(1, Math.max(0, devBox.getChildCount() - 1));
        JSONObject d = devinfo;
        JSONObject hw = Ui.obj(profile, "hw");
        String name = Ui.s(d, "device", Ui.s(hw, "model", "--"));
        String socName = Ui.s(d, "soc_hint", Ui.s(hw, "soc", "--"));
        String android = Ui.s(d, "android", Ui.s(hw, "android", "--"));
        String sdk = Ui.s(d, "sdk", Ui.s(hw, "sdk", ""));
        String mem = "--";
        long memKb = Ui.l(d, "mem_kb", Ui.l(hw, "mem_kb", 0));
        if (memKb > 0) mem = String.format(java.util.Locale.US, "%.1f GB", memKb / 1048576.0);
        String gpu = Ui.s(hw, "gpu", "--");
        int gl = Ui.i(hw, "gpu_levels", 0);
        if (gl > 0) gpu += " · " + gl + " 档";
        String batt = "--";
        double nwh = pw != null ? pw.optDouble("nominal_wh", 0) : 0;
        if (nwh > 0) batt = String.format(java.util.Locale.US, "%.1f Wh · ", nwh) + cells + " 电芯";

        devBox.addView(Ui.grid2(c,
                col(c, "机型", name), col(c, "SoC", socName)));
        devBox.addView(Ui.grid2(c,
                col(c, "Android", "Android " + android + (sdk.isEmpty() ? "" : " (SDK " + sdk + ")")),
                col(c, "内存", mem)));
        devBox.addView(Ui.grid2(c,
                col(c, "GPU", gpu), col(c, "电池", batt)));

        // CPU 拓扑
        try {
            JSONArray cpu = profile != null ? profile.optJSONArray("cpu") : null;
            if (cpu != null && cpu.length() > 0) {
                StringBuilder sb = new StringBuilder("CPU 拓扑：");
                for (int i = 0; i < cpu.length(); i++) {
                    JSONObject pol = cpu.getJSONObject(i);
                    String cpus = pol.optString("cpus", "");
                    int n = cpus.isEmpty() ? 1 : cpus.split(",").length;
                    sb.append(pol.optString("policy")).append("(").append(n).append("核@")
                      .append(pol.optLong("hw_khz") / 1000).append("MHz) ");
                }
                TextView tv = Ui.dim(c, sb.toString().trim());
                tv.setPadding(0, Ui.dp(c, 8), 0, 0);
                devBox.addView(tv);
            }
        } catch (Exception ignored) {}

        // ---- 四项指标 ----
        if (charging) {
            double in = pw != null ? pw.optDouble("pwr_in_uw", 0) / 1e6 : 0;
            kCharge.setText(String.format(java.util.Locale.US, "%.2f", in));
        } else {
            double out = pw != null ? pw.optDouble("pwr_out_uw", 0) / 1e6 : 0;
            kCharge.setText(String.format(java.util.Locale.US, "%.2f", out));
        }
        double soh = design > 0 ? full * 100.0 / design : 0;
        kSoh.setText(soh > 0 ? String.format(java.util.Locale.US, "%.1f", soh) : "--");
        boolean chipOk = pw != null && pw.optBoolean("chip_valid", false);
        kChip.setText(chipOk ? String.valueOf(pw.optLong("chip_est_uw") / 1000) : "--");
        double avail = pw != null ? pw.optDouble("avail_h", 0) : 0;
        kAvail.setText(avail > 0 ? String.format(java.util.Locale.US, "%.1f", avail) : "--");
    }

    private LinearLayout col(Context c, String k, String v) {
        LinearLayout l = new LinearLayout(c);
        l.setOrientation(LinearLayout.VERTICAL);
        l.setPadding(0, Ui.dp(c, 4), 0, Ui.dp(c, 4));
        l.addView(Ui.dim(c, k));
        l.addView(Ui.text(c, v == null ? "--" : v, 14, Ui.TXT, false));
        return l;
    }
}
