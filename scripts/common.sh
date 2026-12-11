#!/system/bin/sh
# 濹瑶调度 · 公共库（POSIX sh；兼容 mksh / busybox ash）
# v1.1：按真机（小米 11 / SM8350 / APatch）修正
#   - 补齐 APatch/KSU/Magisk 的 bin 路径
#   - 单位制按 voltage_now 量级统一判定（不再逐项猜）
#   - 电流符号自动校准（小米等机型充电为负）
#   - 功率以 V×I 为主口径（power_now 在某些平台是充电器能力，不可用于积分）
#   - 双电芯按串联电压识别

MY_ID=moyao_scheduler
MY_DATA=/data/adb/$MY_ID
MY_CONF=$MY_DATA/lab.conf
MY_DATA_DIR=$MY_DATA/data
MY_EVENTS=$MY_DATA_DIR/events
MY_EVID=$MY_DATA_DIR/evidence
MY_CALIB=$MY_DATA_DIR/calib
MY_LOGS=$MY_DATA_DIR/logs
MY_HOURLY=$MY_DATA_DIR/hourly
MY_DAILY=$MY_DATA_DIR/daily
MY_TUNE=$MY_DATA/tune
MY_EXPORT=$MY_DATA/export

# ---------- PATH（真机上 busybox 在 ap/ksu/magisk 目录，不在默认 PATH） ----------
for _d in /data/adb/ap/bin /data/adb/ksu/bin /data/adb/magisk /data/adb/modules/busybox-ndk/system/bin /data/adb/modules/busybox/system/bin; do
    [ -d "$_d" ] && case ":$PATH:" in *":$_d:"*) ;; *) PATH="$_d:$PATH" ;; esac
done
export PATH

MY_BUSYBOX=""
for _b in /data/adb/ap/bin/busybox /data/adb/ksu/bin/busybox /data/adb/magisk/busybox busybox; do
    if command -v "$_b" >/dev/null 2>&1; then MY_BUSYBOX=$_b; break; fi
done

bb() {
    _c=$1; shift
    if [ -n "$MY_BUSYBOX" ]; then "$MY_BUSYBOX" "$_c" "$@"; else "$_c" "$@"; fi
}

# ---------------- 配置 ----------------
cfg_get() {
    _k=$1; _d=$2
    if [ -f "$MY_CONF" ]; then
        _v=$(grep -m1 "^[[:space:]]*$_k[[:space:]]*=" "$MY_CONF" 2>/dev/null | sed 's/^[^=]*=//' | sed 's/[[:space:]]*#.*$//' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
        [ -n "$_v" ] && { printf '%s' "$_v"; return 0; }
    fi
    printf '%s' "$_d"
}

cfg_set() {
    _k=$1; _v=$2
    [ -f "$MY_CONF" ] || return 1
    _esc=$(printf '%s' "$_v" | sed -e 's/[&\\]/\\&/g')
    if grep -q "^[[:space:]]*$_k[[:space:]]*=" "$MY_CONF" 2>/dev/null; then
        _tmp=$MY_CONF.tmp.$$
        sed "s|^[[:space:]]*$_k[[:space:]]*=.*|$_k=$_esc|" "$MY_CONF" > "$_tmp" 2>/dev/null && mv -f "$_tmp" "$MY_CONF"
    else
        printf '\n%s=%s\n' "$_k" "$_v" >> "$MY_CONF"
    fi
    return 0
}

ensure_dirs() {
    mkdir -p "$MY_DATA" "$MY_DATA_DIR" "$MY_HOURLY" "$MY_DAILY" \
             "$MY_EVENTS" "$MY_CALIB" "$MY_LOGS" "$MY_EVID" "$MY_TUNE" "$MY_EXPORT" 2>/dev/null
    chmod 0755 "$MY_DATA" 2>/dev/null
    chmod 0700 "$MY_EVID" 2>/dev/null
}

# ---------------- 锁 ----------------
lock_acquire() {
    _name=$1; _tries=${2:-0}
    _lockdir=$MY_DATA/.lock_$_name
    _n=0
    while ! mkdir "$_lockdir" 2>/dev/null; do
        _n=$((_n+1))
        [ "$_tries" -gt 0 ] && [ "$_n" -ge "$_tries" ] && return 1
        if [ -d "$_lockdir" ]; then
            _age=$(( $(date +%s) - $(stat -c %Y "$_lockdir" 2>/dev/null || echo 0) ))
            [ "$_age" -gt 60 ] && rm -rf "$_lockdir" 2>/dev/null
        fi
        sleep 0.2
    done
    echo $$ > "$_lockdir/pid" 2>/dev/null
    return 0
}
lock_release() { rm -rf "$MY_DATA/.lock_$1" 2>/dev/null; }

# ---------------- 通用 ----------------
now_ts() { date +%s; }
today()  { date +%Y%m%d; }
hour_tag() { date +%Y%m%d_%H; }
json_esc() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/\t/\\t/g' | tr -d '\r\n'; }
have() { command -v "$1" >/dev/null 2>&1; }
num_or() { case "$1" in ''|*[!0-9-]*) printf '%s' "$2" ;; *) printf '%s' "$1" ;; esac; }
numz() { case "$1" in ''|*[!0-9-]*) printf '0' ;; *) printf '%s' "$1" ;; esac; }

# ---------------- 电池节点 ----------------
batt_dirs() {
    _base=/sys/class/power_supply
    [ -d "$_base" ] || return 0
    for _d in "$_base"/*; do
        [ -d "$_d" ] || continue
        _t=$(cat "$_d/type" 2>/dev/null)
        case "$_t" in Battery|battery) echo "$_d" ;; esac
    done | sort
}

# 单位制判定：返回 1(µ 制) 或 1000(m 制)
# 依据：voltage_now 的典型量级（µV: 3e6~9e6；mV: 3e3~9e3）
detect_unit_scale() {
    _v=$(cat "$1/voltage_now" 2>/dev/null | tr -d ' \r\n')
    _v=$(numz "$_v")
    [ "$_v" -lt 0 ] && _v=$((-_v))
    if [ "$_v" -ge 1000000 ]; then
        printf '1'
    elif [ "$_v" -ge 1000 ] && [ "$_v" -lt 100000 ]; then
        printf '1000'
    else
        # 兜底：用 charge_full 判断（µAh 典型 3e6~8e6）
        _q=$(cat "$1/charge_full" 2>/dev/null | tr -d ' \r\n'); _q=$(numz "$_q")
        if [ "$_q" -ge 1000000 ]; then printf '1'; else printf '1000'; fi
    fi
}

# 读节点并按单位制归一到 µ 制
# $1 dir  $2 node  $3 kind(volt|curr|cap|pow|temp)  $4 scale
# 读节点到全局 RV（零 fork：不用 $(...) 捕获）
RV=0
read_unit_v() {
    _n=$1; _k=$2; _s=$3
    RV=""
    [ -r "$_n" ] || return 1
    read -r _v < "$_n" 2>/dev/null || return 1
    _v=${_v#"${_v%%[![:space:]]*}"}
    _v=${_v%%[[:space:]]*}
    case "$_v" in ''|*[!0-9-]*) return 1 ;; esac
    [ "$_v" -eq -1 ] 2>/dev/null && return 1
    [ "$_v" -eq 65535 ] 2>/dev/null && return 1
    case "$_k" in
        temp)
            if [ "$_v" -gt 0 ] && [ "$_v" -lt 100 ]; then _v=$((_v * 10)); fi ;;
        *)
            [ "$_s" = "1000" ] && _v=$((_v * 1000)) ;;
    esac
    RV=$_v
    return 0
}

# 兼容旧接口（返回字符串，会有子 shell 开销，仅非热点路径使用）
read_unit() {
    read_unit_v "$1/$2" "$3" "$4" && printf '%s' "$RV"
}

# 电流符号校准：统一为「正=充电入电池，负=放电」
# 返回 -1 表示原始值与标准相反（需要乘 -1）
detect_current_sign() {
    _d=$1
    _st=$(cat "$_d/status" 2>/dev/null | tr -d ' \r\n')
    _i=$(cat "$_d/current_now" 2>/dev/null | tr -d ' \r\n')
    _i=$(numz "$_i")
    case "$_st" in
        Charging*|Full*)
            # 充电中：标准约定应 >0；若 <0 说明反相
            [ "$_i" -lt 0 ] && { printf '-1'; return; } ;;
        Discharging*)
            [ "$_i" -gt 0 ] && { printf '-1'; return; } ;;
    esac
    printf '1'
}

# 生成电池快照（全部 µ 制）
batt_snapshot() {
    _dirs=$(batt_dirs)
    [ -z "$_dirs" ] && return 1
    set -- $_dirs
    _first=$1
    _n=0
    for _d in $_dirs; do _n=$((_n+1)); done

    _scale=$(detect_unit_scale "$_first")
    _sign=$(detect_current_sign "$_first")

    _volt=0; _curr_raw=0; _pwr_ref=0; _full=0; _des=0
    _cycle=0; _temp=0; _cc=0; _status=""; _health=""; _tech=""; _model=""

    for _d in $_dirs; do
        read_unit_v "$_d/voltage_now" volt "$_scale" && _volt=$RV
        read_unit_v "$_d/current_now" curr "$_scale" && _curr_raw=$((_curr_raw + RV))
        read_unit_v "$_d/power_now" pow "$_scale" && _pwr_ref=$((_pwr_ref + RV))
        read_unit_v "$_d/charge_full" cap "$_scale" && _full=$((_full + RV))
        read_unit_v "$_d/charge_full_design" cap "$_scale" && _des=$((_des + RV))
        read_unit_v "$_d/charge_counter" cap "$_scale" && _cc=$((_cc + RV))
        if [ -r "$_d/cycle_count" ]; then
            read -r _cy < "$_d/cycle_count" 2>/dev/null
            _cy=$(numz "$_cy")
            [ "$_cy" -gt "$_cycle" ] && _cycle=$_cy
        fi
        read_unit_v "$_d/temp" temp "$_scale" && _temp=$RV
        if [ -z "$_status" ] && [ -r "$_d/status" ]; then read -r _status < "$_d/status" 2>/dev/null; fi
        if [ -z "$_health" ] && [ -r "$_d/health" ]; then read -r _health < "$_d/health" 2>/dev/null; fi
        if [ -z "$_tech" ] && [ -r "$_d/technology" ]; then read -r _tech < "$_d/technology" 2>/dev/null; fi
        if [ -z "$_model" ] && [ -r "$_d/model_name" ]; then read -r _model < "$_d/model_name" 2>/dev/null; fi
    done

    _soc=0
    [ -r "$_first/capacity" ] && { read -r _soc < "$_first/capacity" 2>/dev/null; }
    _soc=$(numz "$_soc")
    _curr=$((_curr_raw * _sign))

    _cells=1
    [ "$_volt" -gt 6000000 ] && _cells=2

    _pwr=$(( (_volt / 1000) * (_curr / 1000) ))

    printf 'volt_uv=%s\n' "$(numz "$_volt")"
    printf 'curr_ua=%s\n' "$_curr"
    printf 'curr_raw_ua=%s\n' "$_curr_raw"
    printf 'curr_sign=%s\n' "$_sign"
    printf 'pwr_uw=%s\n' "$_pwr"
    printf 'pwr_ref_uw=%s\n' "$_pwr_ref"
    printf 'soc=%s\n' "$_soc"
    printf 'charge_uah=%s\n' "$_cc"
    printf 'full_uah=%s\n' "$_full"
    printf 'design_uah=%s\n' "$_des"
    printf 'cycle=%s\n' "$_cycle"
    printf 'temp_dc=%s\n' "$_temp"
    printf 'status=%s\n' "$(printf '%s' "${_status:-Unknown}" | tr -d ' \r\n')"
    printf 'health=%s\n' "$(printf '%s' "${_health:-Unknown}" | tr -d ' \r\n')"
    printf 'tech=%s\n' "$(printf '%s' "${_tech:-Unknown}" | tr -d ' \r\n')"
    printf 'model=%s\n' "$(printf '%s' "$_model" | tr -d ' \r\n')"
    printf 'cells=%s\n' "$_cells"
    printf 'unit_scale=%s\n' "$_scale"
    printf 'path=%s\n' "$_first"
}

# 运行状态快照
sys_snapshot() {
    _cpu_freq_sum=0; _cpu_n=0; _cpu_max=0
    for _p in /sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq; do
        [ -r "$_p" ] || continue
        read -r _f < "$_p" 2>/dev/null || continue
        _f=$(numz "$_f")
        [ "$_f" -eq 0 ] && continue
        _cpu_freq_sum=$((_cpu_freq_sum + _f))
        _cpu_n=$((_cpu_n + 1))
        [ "$_f" -gt "$_cpu_max" ] && _cpu_max=$_f
    done
    _cpu_avg=0
    [ "$_cpu_n" -gt 0 ] && _cpu_avg=$((_cpu_freq_sum / _cpu_n))

    # loadavg：纯内建解析（避免 awk fork）
    _load1_x100=0
    if [ -r /proc/loadavg ]; then
        read -r _l1 _l234 < /proc/loadavg 2>/dev/null
        _li=${_l1%.*}; _lf=${_l1#*.}
        case "$_li" in ''|*[!0-9]*) _li=0 ;; esac
        _lf="${_lf}00"
        _lf=${_lf:0:2}
        case "$_lf" in ''|*[!0-9]*) _lf=0 ;; esac
        _load1_x100=$((_li * 100 + _lf))
    fi

    _gpu=0; _gpu_load=0
    for _g in /sys/class/kgsl/kgsl-3d0/gpuclk /sys/class/kgsl/kgsl-3d0/devfreq/cur_freq \
              /sys/class/devfreq/*.gpu/cur_freq; do
        [ -r "$_g" ] || continue
        read -r _gpu < "$_g" 2>/dev/null
        _gpu=$(numz "$_gpu")
        [ "$_gpu" -gt 1000000 ] && _gpu=$((_gpu / 1000))
        break
    done
    if [ -r /sys/class/kgsl/kgsl-3d0/gpu_busy_percentage ]; then
        read -r _gl < /sys/class/kgsl/kgsl-3d0/gpu_busy_percentage 2>/dev/null
        _gpu_load=$(printf '%s' "$_gl" | tr -dc '0-9')
        _gpu_load=$(numz "$_gpu_load")
    fi

    # 屏幕状态：优先背光节点（毫秒级）；仅当背光为 0/缺失时才用 dumpsys 复核（带超时）
    _bri=""
    for _b in /sys/class/backlight/*/brightness /sys/class/leds/lcd-backlight/brightness; do
        [ -r "$_b" ] || continue
        read -r _bri < "$_b" 2>/dev/null; break
    done
    _bri=$(numz "$_bri")

    _screen=0
    if [ "$_bri" -gt 0 ] 2>/dev/null; then
        _screen=1
    else
        _wake=""
        if have dumpsys; then
            _wake=$(timeout 2 dumpsys power 2>/dev/null | grep -m1 'mWakefulness=')
        fi
        case "$_wake" in
            *Awake*) _screen=1 ;;
            *Asleep*|*Dozing*) _screen=0 ;;
            *) _screen=0 ;;
        esac
    fi

    # meminfo：内建 while read（零 fork）
    _mem=0
    if [ -r /proc/meminfo ]; then
        while IFS=': ' read -r _k _v _rest; do
            if [ "$_k" = "MemAvailable" ]; then _mem=$_v; break; fi
        done < /proc/meminfo
        _mem=$(numz "$_mem")
    fi

    # 进程数：glob 展开（内建），比 ls|grep 快
    set -- /proc/[0-9]*
    _procs=$#
    [ "$_procs" -gt 0 ] && [ ! -e "$1" ] && _procs=0

    printf 'cpu_avg_khz=%s\n' "$_cpu_avg"
    printf 'cpu_max_khz=%s\n' "$_cpu_max"
    printf 'cpu_cores=%s\n' "$_cpu_n"
    printf 'load1_x100=%s\n' "$_load1_x100"
    printf 'gpu_khz=%s\n' "$_gpu"
    printf 'gpu_load=%s\n' "$_gpu_load"
    printf 'screen=%s\n' "$_screen"
    printf 'bright=%s\n' "$_bri"
    printf 'mem_avail_kb=%s\n' "$_mem"
    printf 'procs=%s\n' "$_procs"
}

# 能量积分（µ 制）：优先 V×I
calc_energy() {
    _v=$1; _i=$2; _p=$3; _dt=$4
    if [ "$_p" -gt 0 ] 2>/dev/null; then
        _w=$_p
    else
        _w=$(( (_v / 1000) * (_i / 1000) ))
    fi
    _de=$(( _w * _dt / 3600 ))
    _dq=$(( _i * _dt / 3600 ))
    printf '%s %s' "$_de" "$_dq"
}

fmt_mah() { awk -v v="$1" 'BEGIN{printf "%.1f", v/1000}'; }
fmt_wh()  { awk -v v="$1" 'BEGIN{printf "%.2f", v/1000000}'; }
fmt_mv()  { awk -v v="$1" 'BEGIN{printf "%.3f", v/1000000}'; }
fmt_ma()  { awk -v v="$1" 'BEGIN{printf "%.1f", v/1000}'; }

# 芯片型号映射（用于能力提示与调优预设）
soc_family() {
    _m=$(getprop ro.soc.model 2>/dev/null | tr 'A-Z' 'a-z')
    _p=$(getprop ro.board.platform 2>/dev/null | tr 'A-Z' 'a-z')
    case "$_m-$_p" in
        sm8750-sun|sm8750p-sun)   echo "8E";;
        sm8850-canoe|sm8850p-canoe) echo "8E5";;
        sm8650-*|sm8650p-*)       echo "8G3";;
        sm8550-*|sm8550p-*)       echo "8G2";;
        sm8475-*)                 echo "8+Gen1";;
        sm8450-*)                 echo "8Gen1";;
        sm8350-*|lahaina)
            # SM8350 = 888（X1 2.84GHz），SM8350-AC = 888+（X1 2.995GHz）
            _top=0
            for _d in /sys/devices/system/cpu/cpufreq/policy*; do
                [ -r "$_d/cpuinfo_max_freq" ] || continue
                read -r _f < "$_d/cpuinfo_max_freq" 2>/dev/null
                _f=$(numz "$_f")
                [ "$_f" -gt "$_top" ] && _top=$_f
            done
            if [ "$_top" -ge 2900000 ]; then echo "888+"; else echo "888"; fi
            ;;
        sm8250-*|kona)            echo "865";;
        sm8150-*)                 echo "855";;
        *)                        echo "snapdragon-generic";;
    esac
}

# ---------------- 机型识别库 ----------------
device_name() {
    _m=$(getprop ro.product.model 2>/dev/null)
    _b=$(getprop ro.product.brand 2>/dev/null)
    case "$_m" in
        # 小米 / 红米
        2106118C) echo "小米 MIX 4" ;;
        M2011K2C|M2012K11I|2107119DC) echo "小米 11" ;;
        M2012K11AC) echo "Redmi K40" ;;
        M2102J20SG) echo "Redmi K40 游戏增强版" ;;
        2201123C|2201122C) echo "小米 12" ;;
        2211133C) echo "小米 13" ;;
        23127PN0CC) echo "小米 14" ;;
        24129PN74C) echo "小米 15" ;;
        M2101K9C) echo "小米 11 青春版" ;;
        M2010J19CG|M2010J19SC) echo "Redmi Note 9" ;;
        M2101K7AG|M2101K7BI) echo "Redmi Note 10" ;;
        22081212C) echo "Redmi K50 Ultra" ;;
        23013RK75C) echo "Redmi K60" ;;
        23117RK66C) echo "Redmi K70" ;;
        # 一加 / OPPO / realme
        NE2210|NE2211|NE2213) echo "一加 10 Pro" ;;
        PHB110|PJD110|PJZ110) echo "一加 11/12" ;;
        CPH2423|PGBM10) echo "OPPO Find X5" ;;
        RMX3310*|RMX3311*) echo "realme GT2" ;;
        # vivo / iQOO
        V2134A|V2135A) echo "vivo X70" ;;
        V2185A|V2202A) echo "vivo X80" ;;
        V2302A|V2309A) echo "vivo X90" ;;
        # 华为 / 荣耀
        ELS-AN00|ELS-NX9) echo "华为 P40 Pro" ;;
        NOH-AN00|NOH-NX9) echo "华为 Mate 40 Pro" ;;
        # 其它
        *) echo "$_b $_m" ;;
    esac
}

# 机型常用参数（充电功率/屏幕/电池标称能量），未知机型给通用值
device_spec() {
    case "$(getprop ro.product.model 2>/dev/null)" in
        2106118C)
            echo '{"screen":"2400x1080","refresh":"120","batt_mah":4500,"energy_wh":17.4,"charge_w":"120","release":"2021-08","soc":"888+"}' ;;
        M2012K11AC|M2102J20SG)
            echo '{"screen":"2400x1080","refresh":"120","batt_mah":4520,"energy_wh":17.4,"charge_w":"33","release":"2021-03"}' ;;
        2211133C)
            echo '{"screen":"2400x1080","refresh":"120","batt_mah":4500,"energy_wh":17.4,"charge_w":"67","release":"2022-12"}' ;;
        23127PN0CC)
            echo '{"screen":"2670x1200","refresh":"120","batt_mah":4610,"energy_wh":17.8,"charge_w":"90","release":"2023-10"}' ;;
        *)  echo '{"screen":"--","refresh":"--","batt_mah":0,"energy_wh":0,"charge_w":"--","release":"--"}' ;;
    esac
}

