#!/system/bin/sh
# 濹瑶调度 · 压力测试（峰值性能 / 温度墙 / 降频点 / 降频曲线）
#   stress.sh run [秒数] [并发数]    默认 180s / 全核
#   stress.sh status                 最近一次结果
#   stress.sh curve [N]              最近 N 个采样点（时间序列）
#   stress.sh stop                   停止负载
MODDIR=${0%/*}
. "$MODDIR/common.sh"
ensure_dirs

DIR=$MY_DATA/stress
mkdir -p "$DIR" 2>/dev/null
LATEST=$DIR/latest.json
RUNCFG=$DIR/.running

# 温度区名（本机实测存在）
ZONES="cpu-0-0-usr cpuss-0-usr gpuss-0-usr battery"

rd() {  # 读数值到 stdout，失败输出 -1
    [ -r "$1" ] || { printf -- '-1'; return; }
    read -r _v < "$1" 2>/dev/null
    case "$_v" in ''|*[!0-9-]*) printf -- '-1' ;; *) printf '%s' "$_v" ;; esac
}

zone_temp() {  # $1 zone name（返回毫摄氏度）
    for z in /sys/class/thermal/thermal_zone*/type; do
        _n=$(cat "$z" 2>/dev/null)
        [ "$_n" = "$1" ] || continue
        printf '%s' "$(rd "$(dirname "$z")/temp")"
        return
    done
    printf -- '-1'
}

cpu_freqs() {  # 输出 "p0 p4 p7"
    _out=""
    for d in /sys/devices/system/cpu/cpufreq/policy0 /sys/devices/system/cpu/cpufreq/policy4 /sys/devices/system/cpu/cpufreq/policy7; do
        _out="$_out $(rd "$d/scaling_cur_freq")"
    done
    printf '%s' "$_out"
}

gpu_freq() { printf '%s' "$(rd /sys/class/kgsl/kgsl-3d0/devfreq/cur_freq)"; }

batt_now() {  # 输出 "volt_uv curr_ua pwr_uw temp_dc status"
    _dirs=$(batt_dirs)
    set -- $_dirs
    _d=$1
    _s=$(detect_unit_scale "$_d")
    _v=$(read_unit "$_d" voltage_now volt "$_s"); [ -z "$_v" ] && _v=0
    _i=$(read_unit "$_d" current_now curr "$_s"); [ -z "$_i" ] && _i=0
    _sign=$(detect_current_sign "$_d")
    _i=$((_i * _sign))
    _p=$(( (_v / 1000) * (_i / 1000) ))
    [ "$_p" -lt 0 ] && _p=$((-_p))
    _t=$(read_unit "$_d" temp temp "$_s"); [ -z "$_t" ] && _t=0
    read -r _st < "$_d/status" 2>/dev/null
    printf '%s %s %s %s %s' "$_v" "$_i" "$_p" "$_t" "$_st"
}

# 暂停会改写频率上限的模块（hypercool），测试后恢复
hc_found() { pgrep -f 'hypercool/common/cpu_watch.sh' >/dev/null 2>&1; }
hc_pause() {
    _had=0
    if hc_found; then
        _had=1
        echo '{"paused":true}' > "$DIR/.hc_paused"
        pkill -9 -f 'hypercool/common/cpu_watch.sh' 2>/dev/null
        sleep 2
        # hypercool 的 service 可能会重拉，再补一刀
        pkill -9 -f 'hypercool/common/cpu_watch.sh' 2>/dev/null
        sleep 1
    fi
    if hc_found; then
        HC_BLOCKED=1
    else
        HC_BLOCKED=0
        [ "$_had" = "1" ] && HC_WAS_RUNNING=1
    fi
}
hc_resume() {
    if [ -f "$DIR/.hc_paused" ]; then
        rm -f "$DIR/.hc_paused" 2>/dev/null
        # 让 hypercool 的 service 自己重拉；不主动干预
    fi
}

# ---------------- thermal 限频控制 ----------------
# 本机实测：thermal-cpufreq-7 state=16/20 把大核压在 1.3GHz；
# hypercool 不是元凶。cur_state 可写，测试时临时归零，结束后恢复。
TSAVE=$DIR/.thermal_saved
thermal_free() {
    : > "$TSAVE" 2>/dev/null
    for cd in /sys/class/thermal/cooling_device*; do
        [ -d "$cd" ] || continue
        _t=$(cat "$cd/type" 2>/dev/null)
        case "$_t" in
            thermal-cpufreq-*)
                _s=$(cat "$cd/cur_state" 2>/dev/null)
                printf '%s|%s|%s\n' "$(basename "$cd")" "$_t" "$_s" >> "$TSAVE"
                chmod 0644 "$cd/cur_state" 2>/dev/null
                printf '0' > "$cd/cur_state" 2>/dev/null
                ;;
        esac
    done
    # 温控守护会立刻把我们放宽的限频改回去，测试期间挂起它（SIGSTOP，可恢复）
    THERMAL_STOPPED=""
    for _p in mi_thermald thermal-service.qti; do
        for _pid in $(pidof "$_p" 2>/dev/null); do
            kill -STOP "$_pid" 2>/dev/null && THERMAL_STOPPED="$THERMAL_STOPPED $_pid"
            printf '%s\n' "$_pid" >> "$DIR/.thermal_pids" 2>/dev/null
        done
    done
    sleep 1
    # 再写一遍（此刻没人纠正了）
    for cd in /sys/class/thermal/cooling_device*; do
        [ -d "$cd" ] || continue
        _t=$(cat "$cd/type" 2>/dev/null)
        case "$_t" in thermal-cpufreq-*) printf '0' > "$cd/cur_state" 2>/dev/null ;; esac
    done
    THERMAL_FREED=1
    [ -s "$TSAVE" ] || THERMAL_FREED=0
}

thermal_restore() {
    if [ -f "$DIR/.thermal_pids" ]; then
        while read -r _pid; do
            [ -n "$_pid" ] && kill -CONT "$_pid" 2>/dev/null
        done < "$DIR/.thermal_pids"
        rm -f "$DIR/.thermal_pids" 2>/dev/null
    fi
    [ -f "$TSAVE" ] || return
    while IFS='|' read -r _dev _type _st; do
        [ -z "$_dev" ] && continue
        _f=/sys/class/thermal/$_dev/cur_state
        [ -e "$_f" ] || continue
        chmod 0644 "$_f" 2>/dev/null
        printf '%s' "${_st:-0}" > "$_f" 2>/dev/null
    done < "$TSAVE"
    rm -f "$TSAVE" 2>/dev/null
}

# 支持 "180" / "3m" / "3min" / "0.5h"
parse_secs() {
    case "$1" in
        *h|*H) _n=$(printf '%s' "$1" | tr -d 'hH'); echo $(( ${_n%.*} * 3600 )) ;;
        *m|*M) _n=$(printf '%s' "$1" | tr -d 'mMiInN'); echo $(( ${_n%.*} * 60 )) ;;
        *s|*S) printf '%s' "$1" | tr -d 'sS' ;;
        '') echo 180 ;;
        *) printf '%s' "$1" ;;
    esac
}

cmd_run() {
    _secs=$(parse_secs "${1:-180}")
    _conc=${2:-0}
    case "$_secs" in ''|*[!0-9]*) _secs=180 ;; esac
    [ "$_secs" -lt 20 ] && _secs=20
    [ "$_secs" -gt 900 ] && _secs=900
    if [ "$_conc" -le 0 ]; then
        _conc=$(grep -c '^processor' /proc/cpuinfo 2>/dev/null)
        [ -z "$_conc" ] && _conc=8
    fi

    _hwcap=0
    for d in /sys/devices/system/cpu/cpufreq/policy*; do
        [ -r "$d/cpuinfo_max_freq" ] || continue
        read -r _x < "$d/cpuinfo_max_freq" 2>/dev/null
        _x=$(numz "$_x"); [ "$_x" -gt "$_hwcap" ] && _hwcap=$_x
    done
    _prev=$(sed -n 's/^mode=//p' "$MY_DATA/sched.conf" 2>/dev/null | tail -1)
    [ -z "$_prev" ] && _prev=daily

    # 记下自动切换状态，测试期间必须关掉——否则 sched tick 会每 20s 把档位切回 daily
    AUTO_PREV=$(sed -n 's/^auto=//p' "$MY_DATA/sched.conf" 2>/dev/null | tail -1)
    [ -z "$AUTO_PREV" ] && AUTO_PREV=off
    sh "$MODDIR/sched.sh" auto off >/dev/null 2>&1

    # 顺序：① 停 hypercool ② 解除 thermal 限频 ③ reset 到硬件上限
    hc_pause
    thermal_free
    sleep 1
    sh "$MODDIR/sched.sh" reset >/dev/null 2>&1
    sleep 1
    # 校验：每个簇的 scaling_max_freq 是否等于 cpuinfo_max_freq
    _cap_ok=0; _cap_bad=""
    for d in /sys/devices/system/cpu/cpufreq/policy*; do
        [ -d "$d" ] || continue
        _a=$(numz "$(cat "$d/scaling_max_freq" 2>/dev/null)")
        _b=$(numz "$(cat "$d/cpuinfo_max_freq" 2>/dev/null)")
        if [ "$_a" -ge "$_b" ] 2>/dev/null; then
            _cap_ok=$((_cap_ok + 1))
        else
            _cap_bad="$_cap_bad $(basename "$d"):${_a}/${_b}"
            # 再试一次（可能是别的守护在写）
            chmod 0644 "$d/scaling_max_freq" 2>/dev/null
            printf '%s' "$_b" > "$d/scaling_max_freq" 2>/dev/null
        fi
    done
    CAP_FREED=$_cap_ok
    CAP_BLOCKED=$(echo $_cap_bad | wc -w)
    : > "$RUNCFG"

    _csv=$DIR/$(date +%Y%m%d_%H%M%S).csv
    echo "sec,cpu0,cpu4,cpu7,gpu_khz,cpu_k10,soc_k10,gpu_k10,batt_k10,volt_uv,curr_ua,pwr_uw,status,cap7" > "$_csv"

    # 起负载：yes 是纯 C 循环，比 shell 的 while : 高得多
    _i=0
    while [ "$_i" -lt "$_conc" ]; do
        ( yes > /dev/null 2>&1 ) &
        _i=$((_i + 1))
    done
    _t0=$(date +%s)
    _sec=0
    while [ "$_sec" -lt "$_secs" ]; do
        [ -f "$RUNCFG" ] || break
        set -- $(cpu_freqs)
        _f0=$1; _f4=$2; _f7=$3
        _g=$(gpu_freq)
        _tc=$(zone_temp cpu-0-0-usr)
        _ts=$(zone_temp cpuss-0-usr)
        _tg=$(zone_temp gpuss-0-usr)
        _tb=$(zone_temp battery)
        set -- $(batt_now)
        _v=$1; _i2=$2; _p=$3; _bt=$4; _st=$5
        # 兜底：每轮再放宽一次 thermal 限频
        for _cd in /sys/class/thermal/cooling_device*; do
            [ -d "$_cd" ] || continue
            _ty=$(cat "$_cd/type" 2>/dev/null)
            case "$_ty" in thermal-cpufreq-*) printf '0' > "$_cd/cur_state" 2>/dev/null ;; esac
        done
        _cap7=$(numz "$(cat /sys/devices/system/cpu/cpufreq/policy7/scaling_max_freq 2>/dev/null)")
        printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n' \
            "$_sec" "$_f0" "$_f4" "$_f7" "$_g" "$_tc" "$_ts" "$_tg" "$_tb" "$_v" "$_i2" "$_p" "$_st" "$_cap7" >> "$_csv"
        sleep 2
        _sec=$((_sec + 2))
    done
    # 停负载
    pkill -f 'yes' 2>/dev/null
    kill $(jobs -p) 2>/dev/null
    rm -f "$RUNCFG" 2>/dev/null
    thermal_restore
    hc_resume
    case "$_prev" in daily|game|turbo) sh "$MODDIR/sched.sh" mode "$_prev" >/dev/null 2>&1 ;; esac
    [ "$AUTO_PREV" = "on" ] && sh "$MODDIR/sched.sh" auto on >/dev/null 2>&1

    # ---- 分析 ----
    awk -F, -v csv="$_csv" -v secs="$_secs" -v conc="$_conc" -v HW_CAP="$_hwcap" -v HCB="${HC_BLOCKED:-0}" -v CF="${CAP_FREED:-0}" -v CB="${CAP_BLOCKED:-0}" -v TF="${THERMAL_FREED:-0}" '
        NR == 1 { next }
        {
            n = $1
            f7 = $4 + 0; g = $5 + 0; tc = $6 + 0; ts = $7 + 0; tg = $8 + 0; p = $12 + 0
            if (f7 > peak_f) { peak_f = f7; peak_f_at = n }
            if (p > peak_p) { peak_p = p; peak_p_at = n }
            if (tc > max_tc) max_tc = tc
            if (ts > max_ts) max_ts = ts
            # 前 10 秒均值（冷态性能）
            if (n < 10) { early_f += f7; early_n++; early_p += p }
            # 最后 30 秒均值（稳态）
            if (n >= secs - 30) { late_f += f7; late_n++; late_p += p; late_t += tc }
            # 温度平台：逐 10 秒温差
            T[n] = tc; F7[n] = f7; P[n] = p; G[n] = g
            last = n
        }
        END {
            if (last == 0) { print "{\"ok\":false,\"err\":\"no_data\"}"; exit }
            ef = early_n ? early_f / early_n : 0
            lf = late_n ? late_f / late_n : 0
            lp = late_n ? late_p / late_n : 0
            lt = late_n ? late_t / late_n : 0
            # 找温度平台起点：连续 20 秒温差 < 5 (0.5℃)
            plateau = -1
            for (i = 10; i <= last - 10; i++) {
                d = T[i+10] - T[i]
                if (d < 0 || d >= -5) { }
                if (T[i+10] - T[i] < 800 && T[i+10] - T[i] > -800) { plateau = i; break }
            }
            # 降频点：f7 首次低于峰值 90%
            thresh = peak_f * 0.9
            drop_at = -1; drop_t = 0; drop_f = 0
            for (i = 1; i <= last; i++) if (F7[i] > 0 && F7[i] < thresh) { drop_at = i; drop_t = T[i]; drop_f = F7[i]; break }
            drop_pct = (ef > 0) ? (ef - lf) * 100.0 / ef : 0
            printf "{\"ok\":true,\"csv\":\"%s\",\"secs\":%d,\"conc\":%d,\"samples\":%d,\"hc_blocked\":%d,\"cap_freed\":%d,\"cap_blocked\":%d,\"thermal_freed\":%d,\n", csv, secs, conc, last, HCB, CF, CB, TF
            printf "\"peak\":{\"freq_khz\":%d,\"at_sec\":%d,\"pwr_uw\":%d,\"pwr_at_sec\":%d,\"hw_cap_khz\":%d},\n", peak_f, peak_f_at, peak_p, peak_p_at, HW_CAP
            printf "\"temp_c\":{\"cpu_max\":%.1f,\"soc_max\":%.1f,\"plateau_sec\":%d,\"plateau_c\":%.1f,\"steady_c\":%.1f},\n", max_tc/1000, max_ts/1000, plateau, (plateau > 0 ? T[plateau]/1000 : 0), lt/1000
            printf "\"drop\":{\"at_sec\":%d,\"temp_c\":%.1f,\"freq_khz\":%d,\"from_khz\":%.0f,\"pct\":%.1f},\n", drop_at, drop_t/1000, drop_f, ef, drop_pct
            printf "\"early\":{\"freq_khz\":%.0f,\"pwr_uw\":%.0f},\n", ef, (early_n ? early_p / early_n : 0)
            printf "\"steady\":{\"freq_khz\":%.0f,\"pwr_uw\":%.0f},\n", lf, lp
            printf "\"curve\":["
            step = (last > 60) ? int(last / 60) : 1
            c = 0
            for (i = 1; i <= last; i += step) {
                if (c++) printf ","
                printf "[%d,%.1f,%d,%d]", i, T[i]/1000, F7[i], P[i]
            }
            printf "]}\n"
        }
    ' "$_csv" > "$LATEST" 2>/dev/null

    chmod 0644 "$LATEST" "$_csv" 2>/dev/null
    sh "$MODDIR/evidence.sh" append stress "secs=$_secs conc=$_conc csv=$(basename "$_csv")" >/dev/null 2>&1
    cat "$LATEST"
}

cmd_stop() {
    rm -f "$RUNCFG" 2>/dev/null
    pkill -f 'yes' 2>/dev/null
    thermal_restore
    hc_resume
    sh "$MODDIR/sched.sh" auto on >/dev/null 2>&1
    echo '{"ok":true,"stopped":true}'
}

cmd_status() {
    if [ -f "$LATEST" ]; then cat "$LATEST"; else echo '{"ok":false,"state":"never_run"}'; fi
}

cmd_curve() {
    _n=${1:-60}
    _csv=$(ls -1t "$DIR"/*.csv 2>/dev/null | head -1)
    [ -z "$_csv" ] && { echo '{"ok":false,"err":"no_csv"}'; return 1; }
    _total=$(wc -l < "$_csv")
    _total=$((_total - 1))
    _from=$((_total - _n))
    [ "$_from" -lt 0 ] && _from=0
    echo "{\"ok\":true,\"csv\":\"$_csv\",\"total\":$_total,\"from\":$_from,\"rows\":["
    awk -F, -v from="$_from" 'NR > 1 && ($1 + 0) >= from { printf "%s{\"sec\":%s,\"cpu0\":%s,\"cpu4\":%s,\"cpu7\":%s,\"gpu\":%s,\"t_cpu\":%s,\"t_soc\":%s,\"t_gpu\":%s,\"t_batt\":%s,\"pwr\":%s}", (c++ ? "," : ""), $1, $2, $3, $4, $5, $6, $7, $8, $9, $12 }' "$_csv"
    echo "]}"
}

case "$1" in
    run)    shift; cmd_run "$@" ;;
    detach) shift; setsid sh "$MODDIR/stress.sh" run "$@" >/dev/null 2>&1 < /dev/null & printf '{"ok":true,"detached":true,"secs":%s}\n' "$(parse_secs "${1:-180}")" ;;
    progress)
        _c=$(ls -1t "$MY_DATA/stress"/*.csv 2>/dev/null | head -1)
        if [ -z "$_c" ]; then echo '{"ok":false,"err":"no_csv"}'; else
            _n=$(wc -l < "$_c"); printf '{"ok":true,"samples":%s,"csv":"%s"}\n' "$((_n - 1))" "$(basename "$_c")"
        fi ;;
    stop)   cmd_stop ;;
    status) cmd_status ;;
    curve)  shift; cmd_curve "$@" ;;
    *)      cmd_status ;;
esac
