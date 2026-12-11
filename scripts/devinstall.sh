#!/system/bin/sh
# 濹瑶调度 · 开发部署（不依赖 Magisk/APatch 的 set_perm 等函数）
# 用法（root）：
#   sh devinstall.sh [源目录]
# 源目录默认 /data/local/tmp/moyao；目标固定 /data/adb/modules/moyao_scheduler
MODID=moyao_scheduler
DST=/data/adb/modules/$MODID
DATA=/data/adb/$MODID
SRC=${1:-/data/local/tmp/moyao}
CLEAN=${2:-keep}

echo "== devinstall =="
echo "src=$SRC"
echo "dst=$DST"

if [ ! -f "$SRC/module.prop" ]; then
    echo "!! 源目录缺少 module.prop"
    exit 1
fi

if [ "$SRC" != "$DST" ]; then
    rm -rf "$DST"
    mkdir -p "$DST"
    cp -rf "$SRC/." "$DST/" 2>/dev/null
fi

# 权限
find "$DST" -type d -exec chmod 0755 {} + 2>/dev/null
find "$DST" -type f -name '*.sh' -exec chmod 0755 {} + 2>/dev/null
[ -f "$DST/META-INF/com/google/android/update-binary" ] && chmod 0755 "$DST/META-INF/com/google/android/update-binary"
find "$DST" -type f ! -name '*.sh' -exec chmod 0644 {} + 2>/dev/null

# 数据目录（CLEAN=clean 时清空旧采样）
[ "$CLEAN" = "clean" ] && rm -rf "$DATA/data" 2>/dev/null

mkdir -p "$DATA" "$DATA/data" "$DATA/data/hourly" "$DATA/data/daily" \
         "$DATA/data/events" "$DATA/data/calib" "$DATA/data/logs" \
         "$DATA/data/evidence" "$DATA/tune" "$DATA/export" 2>/dev/null
chmod 0755 "$DATA"
chmod 0700 "$DATA/data/evidence" 2>/dev/null

[ -f "$DATA/lab.conf" ] || cp -f "$DST/config/lab.conf" "$DATA/lab.conf"
chmod 0644 "$DATA/lab.conf"

# 机型档案
SOC_MODEL=$(getprop ro.soc.model | tr 'A-Z' 'a-z')
SOC_PLAT=$(getprop ro.board.platform | tr 'A-Z' 'a-z')
FAM=$(. "$DST/scripts/common.sh" >/dev/null 2>&1; soc_family)
cat > "$DATA/device.prop" << EOF
soc_model=$SOC_MODEL
soc_platform=$SOC_PLAT
soc_hint=$FAM
root_manager=APatch
install_ts=$(date +%s)
install_ver=1.1.0
build=$(getprop ro.build.display.id)
android=$(getprop ro.build.version.release)
sdk=$(getprop ro.build.version.sdk)
product=$(getprop ro.product.model)
EOF
chmod 0644 "$DATA/device.prop"

# 证据链
[ -f "$DATA/data/evidence/chain.log" ] || sh "$DST/scripts/evidence.sh" init >/dev/null 2>&1

echo "== 部署完成 =="
echo "soc=$SOC_MODEL/$SOC_PLAT ($FAM)"
ls -l "$DATA" | head -12
