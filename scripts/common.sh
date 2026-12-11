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
json_esc() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/\t/\\t/g' -e 's/\r/\\r/g' | awk 'BEGIN{ORS=""} { if (NR>1) printf "\\n"; printf "%s", $0 }'; }
have() { command -v "$1" >/dev/null 2>&1; }
num_or() { case "$1" in ''|*[!0-9-]*) printf '%s' "$2" ;; *) printf '%s' "$1" ;; esac; }
numz() {
    case "$1" in
        '')       printf '0' ;;
        -[0-9]*)  case "${1#-}" in *[!0-9]*) printf '0' ;; *) printf '%s' "$1" ;; esac ;;
        *[!0-9]*) printf '0' ;;
        *)        printf '%s' "$1" ;;
    esac
}

# ---------------- 电池节点 ----------------
# ---------------- 电芯数识别（串并联，影响能量与电压归一）----------------
# 依据优先级：手动配置 > voltage_max_design > 当前电压量级 > 默认 1
# 本机实测：MIX4 为 2S 串联，满电 8.7~8.8V，单芯 4.35~4.4V
detect_cells() {
    # 全部使用 dcv_ 前缀的局部变量，避免覆盖调用方的 _f（日志路径）等全局名
    # 1) 手动配置（用户纠正）优先
    dcv_m=$(cfg_get BATT_CELLS "auto")
    case "$dcv_m" in
        1|2|3) printf '%s' "$dcv_m"; return 0 ;;
    esac

    dcv_dirs=$(batt_dirs)
    [ -z "$dcv_dirs" ] && { printf '1'; return 1; }
    set -- $dcv_dirs
    dcv_d=$1
    dcv_s=$(detect_unit_scale "$dcv_d")

    # 2) voltage_max_design（满电设计电压），最可靠
    dcv_vmax=0
    for dcv_vf in voltage_max_design voltage_max; do
        [ -r "$dcv_d/$dcv_vf" ] || continue
        dcv_x=$(read_unit "$dcv_d" "$dcv_vf" volt "$dcv_s")
        [ -n "$dcv_x" ] && dcv_vmax=$dcv_x && break
    done
    if [ "$dcv_vmax" -gt 0 ] 2>/dev/null; then
        if   [ "$dcv_vmax" -le 5000000 ]; then printf '1'; return 0
        elif [ "$dcv_vmax" -le 9500000 ]; then printf '2'; return 0
        else printf '3'; return 0
        fi
    fi

    # 3) 当前电压量级兜底
    dcv_v=$(read_unit "$dcv_d" voltage_now volt "$dcv_s")
    [ -z "$dcv_v" ] && { printf '1'; return 1; }
    if   [ "$dcv_v" -le 5000000 ]; then printf '1'
    elif [ "$dcv_v" -le 9500000 ]; then printf '2'
    else printf '3'
    fi
}

# 电压合理性：单芯归一后应在 3.0~4.5V
cells_volt_ok() {  # $1=voltage_uv $2=cells
    _cv=0
    [ "${2:-0}" -gt 0 ] 2>/dev/null && _cv=$(( $1 / $2 ))
    [ "$_cv" -ge 3000000 ] && [ "$_cv" -le 4500000 ]
}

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
    # 不用 read：EOF 且无换行时 read 返回非 0 但值已赋好，会被误判成读失败
    _v=$(cat "$_n" 2>/dev/null)
    _v=$(printf '%s' "$_v" | tr -d ' \t\r\n')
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

    _cells=$(detect_cells)
    [ -z "$_cells" ] && _cells=1
    # 电压与本电芯数不匹配时，回退到按电压量级判断
    if ! cells_volt_ok "$_volt" "$_cells"; then
        if   [ "$_volt" -le 5000000 ]; then _cells=1
        elif [ "$_volt" -le 9500000 ]; then _cells=2
        else _cells=3
        fi
    fi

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
    # 多源读取：不同 ROM 给出的 prop 差异很大，逐级兜底
    _m=$(getprop ro.soc.model 2>/dev/null | tr 'A-Z' 'a-z')
    _p=$(getprop ro.board.platform 2>/dev/null | tr 'A-Z' 'a-z')
    _h=$(getprop ro.hardware 2>/dev/null | tr 'A-Z' 'a-z')
    _b=$(getprop ro.product.board 2>/dev/null | tr 'A-Z' 'a-z')
    _c=$(getprop ro.chipname 2>/dev/null | tr 'A-Z' 'a-z')
    _ci=$(grep -m1 -i '^Hardware' /proc/cpuinfo 2>/dev/null | cut -d: -f2 | tr -d ' ' | tr 'A-Z' 'a-z')

    # 先用 ro.soc.model 精确匹配（最可靠，不受其他 prop 残留干扰）
    case "$_m" in
        sm8750*) echo "8E"; return ;;
        sm8850*) echo "8E5"; return ;;
        sm8650*) echo "8G3"; return ;;
        sm8550*) echo "8G2"; return ;;
        sm8475*) echo "8+Gen1"; return ;;
        sm8450*) echo "8Gen1"; return ;;
        sm8250*) echo "865"; return ;;
        sm8150*) echo "855"; return ;;
        sdm845*) echo "845"; return ;;
        msm8998*) echo "835"; return ;;
        sm7750*|sm7550*) echo "7Gen3"; return ;;
        sm7475*) echo "7+Gen2"; return ;;
        sm7450*) echo "7Gen1"; return ;;
        sm7350*|sm7325*) echo "778G"; return ;;
        sm6375*) echo "695"; return ;;
    esac

    # 把几个来源拼成一个串，用通配匹配（避免漏判）
    _all="$_m-$_p-$_h-$_b-$_c-$_ci"

    case "$_all" in
        # ---- 8 系（新到旧）----
        *sm8750*|*sun*)                 echo "8E";  return ;;
        *sm8850*|*canoe*)               echo "8E5"; return ;;
        *sm8650*|*pineapple*)           echo "8G3"; return ;;
        *sm8550*|*kalama*)              echo "8G2"; return ;;
        *sm8475*|*cape*)                echo "8+Gen1"; return ;;
        *sm8450*|*taro*)                echo "8Gen1"; return ;;
        *sm8350*|*lahaina*)
            # SM8350 = 888（X1 2.84GHz）；SM8350-AC = 888+（X1 2.995GHz）
            _top=0
            for _sd in /sys/devices/system/cpu/cpufreq/policy*; do
                [ -r "$_sd/cpuinfo_max_freq" ] || continue
                _sf=$(numz "$(cat "$_sd/cpuinfo_max_freq" 2>/dev/null)")
                [ "$_sf" -gt "$_top" ] && _top=$_sf
            done
            if [ "$_top" -ge 2900000 ]; then echo "888+"; else echo "888"; fi
            return ;;
        # ---- 7 系 ----
        *sm7750*|*parrot*)              echo "7Gen3"; return ;;
        *sm7550*|*crow*)                echo "7Gen3"; return ;;
        *sm7475*|*kalama7*)             echo "7+Gen2"; return ;;
        *sm7450*|*dipper*)              echo "7Gen1"; return ;;
        *sm7350*|*yupik*)               echo "778G"; return ;;
        *sm7325*|*sc7280*|*yupik*)      echo "778G"; return ;;
        # ---- 8 系（更早）----
        *sm8250*|*kona*)                echo "865"; return ;;
        *sm8150*|*sm8150*)              echo "855"; return ;;
        *sdm845*|*sdm845*)              echo "845"; return ;;
        *sdm835*|*msm8998*)             echo "835"; return ;;
        # ---- 6/4 系 ----
        *sm7150*|*sm6150*)              echo "6/7系"; return ;;
        *sm6375*|*holi*)                echo "695"; return ;;
        *msm8953*|*sdm660*)             echo "660/625"; return ;;
    esac

    # 兜底：用核心数 + 顶频做粗略判断
    _top=0
    for _sd in /sys/devices/system/cpu/cpufreq/policy*; do
        [ -r "$_sd/cpuinfo_max_freq" ] || continue
        _sf=$(numz "$(cat "$_sd/cpuinfo_max_freq" 2>/dev/null)")
        [ "$_sf" -gt "$_top" ] && _top=$_sf
    done
    _nc=$(grep -c ^processor /proc/cpuinfo 2>/dev/null); _nc=${_nc:-0}
    if [ "$_top" -ge 2600000 ] 2>/dev/null; then echo "骁龙 8 系（推测）"
    elif [ "$_top" -ge 2000000 ] 2>/dev/null; then echo "骁龙 7 系（推测）"
    elif [ "$_top" -gt 0 ] 2>/dev/null; then echo "骁龙（${_nc}核 ${_top}kHz）"
    else echo "snapdragon-generic"
    fi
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

