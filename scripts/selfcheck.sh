#!/system/bin/sh
# 濹瑶调度 · 换机自检（在新设备上跑一遍，验证所有能力是否可用）
#
#   selfcheck.sh            全部检查
#   selfcheck.sh quick      只查关键项
#
# 输出 每项 PASS / WARN / FAIL，最后汇总。
MODDIR=${0%/*}
. "$MODDIR/common.sh"

P=0; W=0; F=0
ok()   { printf '  [PASS] %s\n' "$1"; P=$((P+1)); }
warn() { printf '  [WARN] %s — %s\n' "$1" "$2"; W=$((W+1)); }
bad()  { printf '  [FAIL] %s — %s\n' "$1" "$2"; F=$((F+1)); }
chk()  { [ "$1" = "$2" ] && ok "$3" || bad "$3" "期望 $1 实际 $2"; }

echo "======== 濹瑶调度 换机自检 ========"
echo

echo "[1] 设备与 SoC"
echo "  机型   : $(device_name)"
echo "  SoC    : $(soc_family)"
echo "  Android: $(getprop ro.build.version.release) (SDK $(getprop ro.build.version.sdk))"
echo "  内核   : $(uname -r)"
echo "  核心数 : $(grep -c ^processor /proc/cpuinfo)"
echo "  内存   : $(( $(awk '/MemTotal/{print $2}' /proc/meminfo) / 1024 )) MB"
[ -n "$(soc_family)" ] && ok "SoC 识别" || bad "SoC 识别" "返回空"
[ "$(soc_family)" != "snapdragon-generic" ] && ok "SoC 具体型号" || warn "SoC 只识别到 generic" "可能需要补 soc_family 映射"

echo
echo "[2] 电池节点"
_dirs=$(batt_dirs)
if [ -z "$_dirs" ]; then
    bad "电池节点" "找不到 /sys/class/power_supply/battery"
else
    set -- $_dirs; _d=$1
    _s=$(detect_unit_scale "$_d")
    ok "电池目录 $_d (scale=$_s)"
    for node in capacity status temp voltage_now current_now charge_full charge_full_design; do
        if [ -r "$_d/$node" ]; then
            ok "  $node = $(cat "$_d/$node" 2>/dev/null | head -c 20)"
        else
            warn "  $node" "不可读"
        fi
    done
    _cells=$(detect_cells)
    [ -z "$_cells" ] && _cells=1
    [ "$_cells" -gt 0 ] 2>/dev/null || _cells=1
    _v=$(read_unit "$_d" voltage_now volt "$_s"); [ -z "$_v" ] && _v=0
    _cv=$(( _v / _cells ))
    echo "  电芯数 : $_cells 串，单芯 $(( _cv / 1000 )) mV"
    cells_volt_ok "$_v" "$_cells" && ok "电压合理性" || bad "电压合理性" "单芯 $(( _cv / 1000 ))mV 超出 3.0-4.5V"
fi

echo
echo "[3] CPU 频率控制"
_nfreq=0
for d in /sys/devices/system/cpu/cpufreq/policy*; do
    [ -d "$d" ] || continue
    _n=$(basename "$d")
    _hw=$(cat "$d/cpuinfo_max_freq" 2>/dev/null); _hw=$(numz "$_hw")
    _cur=$(cat "$d/scaling_max_freq" 2>/dev/null); _cur=$(numz "$_cur")
    _gov=$(cat "$d/scaling_governor" 2>/dev/null)
    echo "  $_n  hw=$((_hw/1000))MHz  当前上限=$((_cur/1000))MHz  governor=$_gov"
    [ "$_hw" -gt 0 ] && _nfreq=$((_nfreq+1))
    [ -w "$d/scaling_max_freq" ] && ok "  $_n 可写" || bad "  $_n 不可写" "无法调度"
done
[ "$_nfreq" -ge 2 ] && ok "多簇频率表（$_nfreq 簇）" || warn "频率簇数" "只有 $_nfreq 簇"

echo
echo "[4] GPU"
_gpu=/sys/class/kgsl/kgsl-3d0
if [ -d "$_gpu" ]; then
    ok "kgsl 目录存在"
    echo "  当前频率: $(( $(numz "$(cat $_gpu/gpuclk 2>/dev/null)") / 1000000 )) MHz"
    echo "  可用档位: $(cat $_gpu/devfreq/available_frequencies 2>/dev/null | wc -w) 个"
    [ -w "$_gpu/devfreq/min_freq" ] && ok "GPU 下限可写" || warn "GPU 下限" "不可写"
    [ -w "$_gpu/devfreq/max_freq" ] && ok "GPU 上限可写" || warn "GPU 上限" "不可写"
else
    warn "GPU" "找不到 kgsl（可能不是高通或路径不同）"
fi

echo
echo "[5] 温控"
_nt=0
for cd in /sys/class/thermal/cooling_device*; do
    [ -d "$cd" ] || continue
    _t=$(cat "$cd/type" 2>/dev/null)
    case "$_t" in thermal-cpufreq-*) _nt=$((_nt+1)); echo "  $_t = $(cat $cd/cur_state)/$(cat $cd/max_state)" ;; esac
done
[ "$_nt" -gt 0 ] && ok "温控限频器（$_nt 个）" || warn "温控" "未发现 thermal-cpufreq 节点"
for p in mi_thermald thermal-engine thermal-service.qti; do
    pidof "$p" >/dev/null 2>&1 && echo "  守护进程: $p 运行中"
done

echo
echo "[6] 充电控制"
B=/sys/class/power_supply/battery
if [ -w "$B/constant_charge_current" ]; then
    ok "充电电流可写（当前 $(( $(cat $B/constant_charge_current) / 1000 ))mA）"
else
    warn "充电电流" "不可写，charge 模块的限流功能失效"
fi
[ -w "$B/voltage_max" ] && ok "截止电压可写（可做真实充电上限）" || warn "截止电压" "不可写，充电上限只能靠降流实现"

echo
echo "[7] root 与模块"
[ "$(id -u)" = "0" ] && ok "root 权限" || bad "root" "非 root"
[ -d "/data/adb/modules/moyao_scheduler" ] && ok "模块目录" || bad "模块目录" "不存在"
[ -x "$MODDIR/ctl.sh" ] && ok "ctl.sh 可执行" || bad "ctl.sh" "不可执行"

echo
echo "[8] 关键命令可用性"
for c in dumpsys pm getprop awk sed grep tr sort; do
    command -v "$c" >/dev/null 2>&1 && ok "  $c" || warn "  $c" "缺失"
done

echo
echo "[9] 数据目录"
ensure_dirs
for d in "$MY_DATA" "$MY_DATA/data" "$MY_DATA/evidence" "$MY_DATA/learn"; do
    [ -d "$d" ] && ok "$(basename $d)/" || warn "$(basename $d)/" "不存在"
done

echo
echo "======== 汇总 ========"
echo "  PASS $P  /  WARN $W  /  FAIL $F"
if [ "$F" -gt 0 ]; then
    echo "  有 FAIL 项：该设备可能无法完整使用，请把上面输出发给开发者"
else
    echo "  核心能力可用"
fi
