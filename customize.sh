#!/system/bin/sh
# 濹瑶调度 · 安装脚本（KernelSU / Magisk / APatch 通用）
SKIPUNZIP=0

MODID=moyao_scheduler
MODVER=$(sed -n 's/^version=//p' "$MODPATH/module.prop" 2>/dev/null | head -n1)
[ -z "$MODVER" ] && MODVER=v1.1.0
DATA=/data/adb/$MODID

ui_print " "
ui_print "  濹瑶调度 · 骁龙能耗与容量实验室"
ui_print "  Moyao Scheduler  $MODVER"
ui_print " "

# ---------- 环境探测 ----------
ROOTKIND=unknown
# APatch 会注入 MAGISK_* 兼容变量，因此优先按 APatch 特征识别
if [ -e /data/adb/apd ] || [ -d /data/adb/ap ]; then
    ROOTKIND=APatch
elif [ -n "$KSU" ]; then
    ROOTKIND=KernelSU
elif [ -n "$APATCH" ]; then
    ROOTKIND=APatch
elif [ -n "$MAGISK_VER" ]; then
    ROOTKIND=Magisk
fi
ui_print "  -> Root 管理器: $ROOTKIND"

SOC_MODEL=$(getprop ro.soc.model 2>/dev/null | tr 'A-Z' 'a-z')
SOC_PLAT=$(getprop ro.board.platform 2>/dev/null | tr 'A-Z' 'a-z')
SOC_HINT=""
if [ -f "$MODPATH/scripts/common.sh" ]; then
    . "$MODPATH/scripts/common.sh" 2>/dev/null
    SOC_HINT=$(soc_family)
fi
[ -z "$SOC_HINT" ] && SOC_HINT=unknown
ui_print "  -> 芯片: ${SOC_MODEL:-?}/${SOC_PLAT:-?} ${SOC_HINT:+(识别: $SOC_HINT)}"
case "$SOC_HINT" in
    8E|8E5) ui_print "  -> 芯片族: $SOC_HINT（已按双簇调优预设）" ;;
    888|8G2|8G3|8+Gen1|8Gen1|865|855|snapdragon-generic)
        ui_print "  -> 芯片族: $SOC_HINT（通用模型，采样/标定/衰减全功能可用）" ;;
    *)  ui_print "  ! 芯片族未知；采样与统计仍可用，芯片能耗按通用基线运行" ;;
esac

# 关键节点自检
NODE_OK=0
for n in /sys/class/power_supply/battery/voltage_now \
         /sys/class/power_supply/battery/current_now \
         /sys/class/power_supply/battery/capacity; do
    [ -r "$n" ] && NODE_OK=$((NODE_OK+1))
done
ui_print "  -> 电池节点: $NODE_OK/3 可读"
[ "$NODE_OK" -eq 0 ] && ui_print "  ! 未读到标准 power_supply 节点，模块会尝试 bms/battery.0 等别名"

# 工具自检
for t in awk sed grep date sleep sha256sum md5sum cksum wc sort head tail tr cut; do
    command -v "$t" >/dev/null 2>&1 || ui_print "  ! 缺少工具: $t"
done
if command -v busybox >/dev/null 2>&1; then
    ui_print "  -> busybox: $(busybox 2>/dev/null | head -n1 | cut -c1-40)"
fi

# ---------- 权限 ----------
set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/action.sh"          0 0 0755
set_perm "$MODPATH/service.sh"         0 0 0755
set_perm "$MODPATH/uninstall.sh"       0 0 0755
for f in "$MODPATH"/scripts/*.sh; do
    [ -f "$f" ] && set_perm "$f" 0 0 0755
done
[ -f "$MODPATH/scripts/collect.sh" ] && set_perm "$MODPATH/scripts/collect.sh" 0 0 0755

# ---------- 数据目录 ----------
mkdir -p "$DATA" "$DATA/data" "$DATA/data/hourly" "$DATA/data/daily" \
         "$DATA/data/events" "$DATA/data/calib" "$DATA/data/logs" \
         "$DATA/data/evidence" "$DATA/tune" "$DATA/export" 2>/dev/null
chmod 0755 "$DATA" 2>/dev/null
chmod 0700 "$DATA/data/evidence" 2>/dev/null

# 配置文件：存在则不覆盖（升级保留用户设置）
if [ ! -f "$DATA/lab.conf" ]; then
    cp -f "$MODPATH/config/lab.conf" "$DATA/lab.conf" 2>/dev/null
    chmod 0644 "$DATA/lab.conf" 2>/dev/null
    ui_print "  -> 已生成默认配置 lab.conf"
else
    ui_print "  -> 检测到已有配置，保留不覆盖"
fi

# 机型档案
cat > "$DATA/device.prop" << EOF
soc_model=$SOC_MODEL
soc_platform=$SOC_PLAT
soc_hint=$SOC_HINT
root_manager=$ROOTKIND
install_ts=$(date +%s)
install_ver=1.0.0
build=$(getprop ro.build.display.id 2>/dev/null)
android=$(getprop ro.build.version.release 2>/dev/null)
sdk=$(getprop ro.build.version.sdk 2>/dev/null)
product=$(getprop ro.product.model 2>/dev/null)
EOF
chmod 0644 "$DATA/device.prop" 2>/dev/null

# ---------- 证据链创世 ----------
if [ ! -f "$DATA/data/evidence/chain.log" ]; then
    sh "$MODPATH/scripts/evidence.sh" init >/dev/null 2>&1
fi

# ---------- 尝试零重启拉起守护 ----------
if [ -f "$MODPATH/scripts/collect.sh" ]; then
    if ! pidof moyao-collect >/dev/null 2>&1; then
        setsid sh "$MODPATH/scripts/collect.sh" daemon >/dev/null 2>&1 < /dev/null &
        sleep 1
    fi
fi

ui_print " "
ui_print "  v 安装完成"
ui_print "  · 数据目录: $DATA"
ui_print "  · WebUI: 管理器内点「打开」；或执行键查看状态"
ui_print "  · 首次开机后自动采样，充电时自动进入快采"
ui_print "  · 本次为模块更新，重启后由 service.sh 接管采集"
ui_print " "

# 安装后立刻生成一份静态快照（APatch/KSU 内置 WebUI 同源读取）
[ -f /scripts/ctl.sh ] && sh /scripts/ctl.sh snapshot >/dev/null 2>&1
