#!/system/bin/sh
# 濹瑶调度 · 开机启动
MODDIR=${0%/*}
DATA=/data/adb/moyao_scheduler

# 等系统就绪（最多 3 分钟）
i=0
while [ "$(getprop sys.boot_completed)" != "1" ] && [ $i -lt 90 ]; do
    sleep 2
    i=$((i+1))
done
# 等 /data 与 sdcard 可用
i=0
while [ ! -d /storage/emulated/0/Android ] && [ $i -lt 60 ]; do
    sleep 2
    i=$((i+1))
done

[ -f "$DATA/lab.conf" ] || {
    mkdir -p "$DATA"
    cp -f "$MODDIR/config/lab.conf" "$DATA/lab.conf" 2>/dev/null
}

# 记录一次开机
sh "$MODDIR/scripts/evidence.sh" append boot "boot_id=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)" >/dev/null 2>&1
sh "$MODDIR/scripts/collect.sh" event boot >/dev/null 2>&1

# 启动采集守护（单实例）
if ! pidof moyao-collect >/dev/null 2>&1; then
    setsid sh "$MODDIR/scripts/collect.sh" daemon >/dev/null 2>&1 < /dev/null &
fi

# 启动本地 HTTP 通道（APatch/KsuWebUI 的 exec 桥不可用时，WebUI 用 http://127.0.0.1:8899）
if [ -f "$MODDIR/scripts/httpd.sh" ]; then
    sh "$MODDIR/scripts/httpd.sh" start >/dev/null 2>&1
fi
