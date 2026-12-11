package com.moyao.scheduler;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Intent;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.util.Log;

import org.json.JSONObject;

/**
 * 前台服务：通知栏常驻显示实时状态。
 *
 * 这是 APK 相对 WebUI 的核心增量能力——WebUI 关了页面就看不到数据了，
 * 而通知栏能一直显示电量/功率/温度/档位。
 */
public class MonitorService extends Service {

    private static final String TAG = "MoyaoMonitor";
    private static final String CH_ID = "moyao_status";
    private static final int NID = 2001;

    private Handler handler;
    private CoreBridge bridge;
    private Runnable ticker;

    @Override
    public void onCreate() {
        super.onCreate();
        handler = new Handler(Looper.getMainLooper());
        bridge = new CoreBridge(this);
        createChannel();

        ticker = new Runnable() {
            @Override
            public void run() {
                update();
                // 前台（用户正在看）5 秒刷新；后台 30 秒省电
                boolean fg = false;
                try {
                    android.app.ActivityManager am =
                        (android.app.ActivityManager) getSystemService(ACTIVITY_SERVICE);
                    if (am != null) {
                        java.util.List<android.app.ActivityManager.RunningAppProcessInfo> ps =
                            am.getRunningAppProcesses();
                        if (ps != null) {
                            for (android.app.ActivityManager.RunningAppProcessInfo pi : ps) {
                                if (pi.processName != null && pi.processName.startsWith(getPackageName())
                                    && pi.importance <= android.app.ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND) {
                                    fg = true;
                                    break;
                                }
                            }
                        }
                    }
                } catch (Exception ignored) {}
                handler.postDelayed(this, fg ? 5_000 : 30_000);
            }
        };
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        startForeground(NID, buildNotification("濹瑶调度", "正在读取…", ""));
        handler.removeCallbacks(ticker);
        handler.post(ticker);
        return START_STICKY;
    }

    private void createChannel() {
        if (Build.VERSION.SDK_INT < 26) return;
        NotificationManager nm = getSystemService(NotificationManager.class);
        if (nm == null) return;
        NotificationChannel ch = new NotificationChannel(
            CH_ID, "运行状态", NotificationManager.IMPORTANCE_LOW);
        ch.setDescription("电量、功率、温度与当前性能档位");
        ch.setShowBadge(false);
        ch.enableLights(false);
        ch.enableVibration(false);
        nm.createNotificationChannel(ch);
    }

    private void update() {
        try {
            String raw = bridge.summary();
            if (raw == null || raw.trim().isEmpty()) {
                notify("濹瑶调度", "模块无响应", "请检查模块是否正常");
                return;
            }
            // ctl status 输出是多行 JSON 片段拼接，取第一段能解析的
            JSONObject j = null;
            for (String line : raw.split("\n")) {
                String s = line.trim();
                if (s.startsWith("{") && s.endsWith("}")) {
                    try { j = new JSONObject(s); break; } catch (Exception ignored) {}
                }
            }
            if (j == null) {
                notify("濹瑶调度", "数据解析失败", "");
                return;
            }

            int soc = j.optInt("soc", -1);
            int temp = j.optInt("temp_dc", 0) / 10;
            long pwrUw = Math.abs(j.optLong("pwr_uw", 0));
            String status = j.optString("status", "");
            double watt = pwrUw / 1e6;

            String title = (soc >= 0 ? soc + "%" : "--") + "  " + temp + "℃  "
                         + String.format(java.util.Locale.US, "%.2f", watt) + "W";
            String body = status.isEmpty() ? "濹瑶调度运行中" : status;

            notify(title, body, "");
        } catch (Exception e) {
            Log.w(TAG, "update fail", e);
        }
    }

    private void notify(String title, String body, String sub) {
        Notification n = buildNotification(title, body, sub);
        NotificationManager nm = getSystemService(NotificationManager.class);
        if (nm != null) nm.notify(NID, n);
    }

    private Notification buildNotification(String title, String body, String sub) {
        Intent i = new Intent(this, MainActivity.class);
        i.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        int fl = Build.VERSION.SDK_INT >= 23
            ? PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE
            : PendingIntent.FLAG_UPDATE_CURRENT;
        PendingIntent pi = PendingIntent.getActivity(this, 0, i, fl);

        Notification.Builder b = Build.VERSION.SDK_INT >= 26
            ? new Notification.Builder(this, CH_ID)
            : new Notification.Builder(this);

        b.setContentTitle(title)
         .setContentText(body)
         .setSmallIcon(android.R.drawable.ic_menu_info_details)
         .setContentIntent(pi)
         .setOngoing(true)
         .setOnlyAlertOnce(true)
         .setShowWhen(false);
        if (Build.VERSION.SDK_INT >= 21) b.setPriority(Notification.PRIORITY_LOW);
        return b.build();
    }

    @Override
    public void onDestroy() {
        if (handler != null && ticker != null) handler.removeCallbacks(ticker);
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}
