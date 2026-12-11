package com.moyao.scheduler;

import android.content.Context;
import android.util.Log;
import android.webkit.JavascriptInterface;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.util.concurrent.TimeUnit;

/**
 * 模块核心的 JS 桥。
 *
 * 设计原则：APK 是"哑终端"——所有业务逻辑都在模块的 shell 脚本里，
 * 这里只负责把命令透传给 ctl.sh 并把输出回传。这样改业务不需要重发 APK。
 */
public class CoreBridge {

    private android.webkit.WebView webView;

    private static final String TAG = "MoyaoCore";
    private static final String MOD_DIR = "/data/adb/modules/moyao_scheduler";
    private static final String CTL = MOD_DIR + "/scripts/ctl.sh";

    private final Context ctx;

    public CoreBridge(Context c) {
        this.ctx = c;
    }

    public CoreBridge(Context c, android.webkit.WebView wv) {
        this.ctx = c;
        this.webView = wv;
    }

    /**
     * 异步执行：su 调用放到后台线程，完成后通过 evaluateJavascript 回调。
     * 同步版 exec() 会阻塞 WebView 的 JS 线程（几百毫秒），这是切换卡顿的根因之一。
     */
    @JavascriptInterface
    public void execAsync(final String cmd, final String callbackId) {
        if (cmd == null || callbackId == null) return;
        new Thread(new Runnable() {
            @Override
            public void run() {
                final String safe = cmd.replace(";", "").replace("|", "")
                        .replace("&", "").replace("$", "")
                        .replace("`", "").replace("\n", "");
                final String r = shell("sh " + CTL + " " + safe);
                if (webView == null) return;
                webView.post(new Runnable() {
                    @Override
                    public void run() {
                        String js = "window.__moyaoCb&&window.__moyaoCb("
                                  + jsStr(callbackId) + "," + jsStr(r) + ")";
                        webView.evaluateJavascript(js, null);
                    }
                });
            }
        }).start();
    }

    /** 一次性导出首屏快照（status / power / devinfo），供 onPageFinished 注入 */
    @JavascriptInterface
    public String snapshot() {
        StringBuilder sb = new StringBuilder("{");
        sb.append("\"status\":").append(jsonOf("status")).append(',');
        sb.append("\"power\":").append(jsonOf("power")).append(',');
        sb.append("\"devinfo\":").append(jsonOf("devinfo"));
        sb.append('}');
        return sb.toString();
    }

    private String jsonOf(String cmd) {
        String r = shell("sh " + CTL + " " + cmd);
        if (r == null) r = "";
        r = r.trim();
        if (r.isEmpty()) return "null";
        if (r.charAt(0) != '{' && r.charAt(0) != '[') return "null";
        return r;
    }

    private static String jsStr(String s) {
        if (s == null) return "null";
        StringBuilder b = new StringBuilder("\"");
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            switch (c) {
                case '"':  b.append("\\\""); break;
                case '\\': b.append("\\\\"); break;
                case '\n': b.append("\\n"); break;
                case '\r': b.append("\\r"); break;
                case '\t': b.append("\\t"); break;
                default:
                    if (c < 0x20) b.append(String.format("\\u%04x", (int) c));
                    else b.append(c);
            }
        }
        return b.append('"').toString();
    }

    /** 模块是否已安装且可执行 */
    @JavascriptInterface
    public boolean ready() {
        String r = shellOk("test -x " + CTL + " && echo 1");
        if (r != null && r.contains("1")) return true;
        // su 尚未授权时，退一步看模块目录是否可读
        try {
            return new java.io.File(MOD_DIR + "/module.prop").exists();
        } catch (Exception e) {
            return false;
        }
    }

    /** 模块版本（读 module.prop） */
    @JavascriptInterface
    public String version() {
        String v = shell("grep '^version=' " + MOD_DIR + "/module.prop 2>/dev/null | cut -d= -f2");
        return v == null ? "" : v.trim();
    }

    /** 是否已 root（su 可用） */
    @JavascriptInterface
    public boolean hasRoot() {
        return shellOk("id -u").trim().equals("0");
    }

    /**
     * 执行 ctl.sh 子命令，返回 stdout。
     * 例：exec("status")、exec("sched mode daily")、exec("charge status")
     */
    @JavascriptInterface
    public String exec(String cmd) {
        if (cmd == null || cmd.isEmpty()) return "{\"err\":\"empty\"}";
        // 只允许走 ctl.sh，不接受任意 shell
        String safe = cmd.replace(";", "").replace("|", "").replace("&", "")
                         .replace("$", "").replace("`", "").replace("\n", "");
        return shell("sh " + CTL + " " + safe);
    }

    /** 直接执行模块内某个脚本（受限白名单） */
    @JavascriptInterface
    public String runScript(String name, String args) {
        String[] allow = {"charge.sh", "rules.sh", "thermal.sh", "jank.sh",
                          "battery.sh", "sched.sh", "apps.sh", "stress.sh", "autotune.sh"};
        boolean ok = false;
        for (String a : allow) {
            if (a.equals(name)) { ok = true; break; }
        }
        if (!ok) return "{\"err\":\"script_not_allowed\"}";
        String safeArgs = args == null ? "" : args.replace(";", "").replace("|", "")
                                       .replace("&", "").replace("`", "");
        return shell("sh " + MOD_DIR + "/scripts/" + name + " " + safeArgs);
    }

    /** 一句话摘要，供通知栏使用 */
    @JavascriptInterface
    public String summary() {
        return shell("sh " + CTL + " status");
    }

    // ---------------- 内部 ----------------

    private String shell(String cmd) {
        return shellOk(cmd);
    }

    private String shellOk(String cmd) {
        Process p = null;
        try {
            p = Runtime.getRuntime().exec(new String[]{"su", "-c", cmd});
            StringBuilder sb = new StringBuilder();
            try (BufferedReader br = new BufferedReader(new InputStreamReader(p.getInputStream()))) {
                String line;
                while ((line = br.readLine()) != null) sb.append(line).append('\n');
            }
            p.waitFor(8, TimeUnit.SECONDS);
            // ctl.sh 的 JSON 是多行 printf 拼出来的，前端要 JSON.parse 必须并成一行
            return sb.toString().replace("\n", "").replace("\r", "").trim();
        } catch (Exception e) {
            Log.w(TAG, "shell fail: " + e.getMessage());
            return "";
        } finally {
            if (p != null) try { p.destroy(); } catch (Exception ignored) {}
        }
    }
}
