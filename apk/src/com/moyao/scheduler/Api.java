package com.moyao.scheduler;

import android.os.Handler;
import android.os.Looper;
import android.util.Log;

import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

/**
 * 模块核心的数据层。
 *
 * 设计要点：
 *  - 所有 su 调用都在**后台线程池**执行，UI 线程零阻塞（这是原生版比 WebView 快的根本）
 *  - 结果回调切回主线程
 *  - 常用数据做短 TTL 缓存，切换页面不重复请求
 */
public final class Api {

    private static final String TAG = "MoyaoApi";
    private static final String MOD_DIR = "/data/adb/modules/moyao_scheduler";
    private static final String CTL = MOD_DIR + "/scripts/ctl.sh";

    /** 后台线程池：2 个线程足够（ctl.sh 单次 50-300ms） */
    private static final ExecutorService POOL = Executors.newFixedThreadPool(2);
    private static final Handler MAIN = new Handler(Looper.getMainLooper());

    public interface Cb {
        /** data 为解析后的 JSON；失败时为 null，err 给原因 */
        void onResult(JSONObject data, String err);
    }

    public interface RawCb {
        void onResult(String raw);
    }

    // ---------------- 缓存 ----------------
    private static final java.util.Map<String, Cache> CACHE = new java.util.HashMap<>();

    private static final class Cache {
        String raw;
        long at;
        long ttl;
        Cache(String r, long t) { raw = r; at = System.currentTimeMillis(); ttl = t; }
        boolean alive() { return System.currentTimeMillis() - at < ttl; }
    }

    private static final java.util.Map<String, Long> TTL = new java.util.HashMap<>();
    static {
        TTL.put("status", 1500L);
        TTL.put("power", 2000L);
        TTL.put("devinfo", 60000L);
        TTL.put("battery health", 30000L);
        TTL.put("sched status", 2000L);
        TTL.put("charge status", 5000L);
        TTL.put("series", 8000L);
        TTL.put("profile show", 30000L);
    }

    private Api() {}

    // ---------------- 执行 ----------------

    /** 同步执行（**只能在后台线程调用**） */
    public static String run(String args) {
        Process p = null;
        try {
            p = Runtime.getRuntime().exec(new String[]{"su", "-c",
                    "sh " + CTL + " " + sanitize(args)});
            StringBuilder sb = new StringBuilder();
            try (BufferedReader br = new BufferedReader(
                    new InputStreamReader(p.getInputStream()))) {
                char[] buf = new char[4096];
                int n;
                while ((n = br.read(buf)) > 0) sb.append(buf, 0, n);
            }
            p.waitFor(10, TimeUnit.SECONDS);
            return sb.toString().replace("\n", "").replace("\r", "").trim();
        } catch (Exception e) {
            Log.w(TAG, "run fail: " + e.getMessage());
            return "";
        } finally {
            if (p != null) try { p.destroy(); } catch (Exception ignored) {}
        }
    }

    /** 异步执行，返回原始字符串 */
    public static void runAsync(final String args, final RawCb cb) {
        POOL.execute(new Runnable() {
            @Override public void run() {
                final String r = Api.run(args);
                if (cb != null) MAIN.post(new Runnable() {
                    @Override public void run() { cb.onResult(r); }
                });
            }
        });
    }

    /** 异步执行，返回解析后的 JSON，带 TTL 缓存 */
    public static void json(final String args, final Cb cb) {
        final String key = args.trim();
        Cache c = CACHE.get(key);
        if (c != null && c.alive()) {
            final JSONObject j = parse(c.raw);
            if (cb != null) cb.onResult(j, j == null ? "parse" : null);
            return;
        }
        POOL.execute(new Runnable() {
            @Override public void run() {
                final String r = Api.run(key);
                final JSONObject j = parse(r);
                if (j != null) {
                    long ttl = TTL.containsKey(key) ? TTL.get(key) : 3000L;
                    synchronized (CACHE) { CACHE.put(key, new Cache(r, ttl)); }
                }
                if (cb != null) MAIN.post(new Runnable() {
                    @Override public void run() { cb.onResult(j, j == null ? ("bad:" + shortOf(r)) : null); }
                });
            }
        });
    }

    /** 强制不用缓存 */
    public static void jsonFresh(final String args, final Cb cb) {
        CACHE.remove(args.trim());
        json(args, cb);
    }

    /** 清空所有缓存（用户手动刷新时用） */
    public static void invalidate() {
        synchronized (CACHE) { CACHE.clear(); }
    }

    // ---------------- 首屏聚合 ----------------

    /** 首屏需要的三份数据，并行取，全部到齐后回调 */
    public static void snapshot(final SnapshotCb cb) {
        final JSONObject out = new JSONObject();
        final int[] done = {0};
        final Object lock = new Object();

        Cb one = new Cb() {
            @Override public void onResult(JSONObject d, String err) {
                synchronized (lock) {
                    done[0]++;
                    if (done[0] == 3) {
                        MAIN.post(new Runnable() {
                            @Override public void run() { cb.onReady(out); }
                        });
                    }
                }
            }
        };

        json("status", new Cb() {
            @Override public void onResult(JSONObject d, String err) {
                put(out, "status", d); one.onResult(d, err);
            }
        });
        json("power", new Cb() {
            @Override public void onResult(JSONObject d, String err) {
                put(out, "power", d); one.onResult(d, err);
            }
        });
        json("devinfo", new Cb() {
            @Override public void onResult(JSONObject d, String err) {
                put(out, "devinfo", d); one.onResult(d, err);
            }
        });
    }

    public interface SnapshotCb { void onReady(JSONObject snap); }

    // ---------------- 工具 ----------------

    private static void put(JSONObject o, String k, JSONObject v) {
        try { if (v != null) o.put(k, v); } catch (Exception ignored) {}
    }

    static JSONObject parse(String s) {
        if (s == null || s.isEmpty()) return null;
        String t = s.trim();
        if (t.charAt(0) != '{' && t.charAt(0) != '[') {
            // ctl.sh 有些命令输出多段 JSON 拼接，尝试截取第一段
            int a = t.indexOf('{');
            int b = t.lastIndexOf('}');
            if (a < 0 || b <= a) return null;
            t = t.substring(a, b + 1);
        }
        try { return new JSONObject(t); } catch (Exception e) { return null; }
    }

    private static String shortOf(String s) {
        if (s == null) return "";
        s = s.trim();
        return s.length() > 60 ? s.substring(0, 60) : s;
    }

    private static String sanitize(String a) {
        if (a == null) return "";
        return a.replace(";", "").replace("|", "").replace("&", "")
                .replace("$", "").replace("`", "").replace("\n", "");
    }

    /** 模块是否就绪 */
    public static boolean ready() {
        try {
            String r = run("devinfo");
            return r != null && r.contains("{");
        } catch (Exception e) {
            return false;
        }
    }
}
