#!/system/bin/sh
# 濹瑶调度 · 卸载
MODDIR=${0%/*}
DATA=/data/adb/moyao_scheduler

pkill -f "moyao_scheduler/scripts/collect.sh" 2>/dev/null
pkill -f moyao-collect 2>/dev/null
sleep 1

# 若调优动作留有快照，先按快照回滚
if [ -f "$DATA/tune/last_apply.json" ] && [ -f "$MODDIR/scripts/tune.sh" ]; then
    sh "$MODDIR/scripts/tune.sh" revert >/dev/null 2>&1
fi

# 保留导出目录（用户数据），删除运行时与采样原始数据
if [ -d "$DATA/export" ]; then
    mkdir -p /sdcard/Android/moyao_export 2>/dev/null
    cp -rf "$DATA/export/." /sdcard/Android/moyao_export/ 2>/dev/null
fi

rm -rf "$DATA/data" "$DATA/tune" 2>/dev/null
rm -f "$DATA/ai.key" 2>/dev/null
rmdir "$DATA" 2>/dev/null

echo "濹瑶调度已卸载（导出数据保留在 /sdcard/Android/moyao_export）"
