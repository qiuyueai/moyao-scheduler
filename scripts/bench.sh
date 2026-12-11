#!/system/bin/sh
# 濹瑶调度 · 基准测试（标定 SoC 的频率-功耗特性，作为首次调参参考）
#   bench.sh run [单核秒数] [全核秒数]
#   bench.sh status
#   bench.sh history
MODDIR=${0%/*}
. "$MODDIR/common.sh"
ensure_dirs

OUT=$MY_DATA/bench.json
LOG=$MY_DATA/bench.log

sample() {  # 输出 "pwr_uw freq_max_khz volt_uv temp_dc"
    _pwr=0; _volt=0; _temp=0; _fmax=0
    _dirs=$(batt_dirs)
    set -- $_dirs
    _d=$1
    _s=$(detect_unit_scale "$_d")
    _v=$(read_unit "$_d" voltage_now volt "$_s") && _volt=$_v
    _i=$(read_unit "$_d" current_now curr "$_s") && {
        _sign=$(detect_current_sign "$_d")
        _i=$((_i * _sign))
        _pwr=$(( (_volt / 1000) * (_i / 1000) ))
        [ "$_pwr" -lt 0 ] && _pwr=$((-_pwr))
    }
    _t=$(read_unit "$_d" temp temp "$_s") && _temp=$_t
    for cp in /sys/devices/system/cpu/cpufreq/policy*/scaling_cur_freq; do
        [ -r "$cp" ] || continue
        read -r _f < "$cp" 2>/dev/null
        _f=$(numz "$_f")
        [ "$_f" -gt "$_fmax" ] && _fmax=$_f
    done
    printf '%s %s %s %s' "$_pwr" "$_fmax" "$_volt" "$_temp"
}

# 采集一段时间的均值/峰值
measure() {  # $1 秒数 $2 标签
    _n=$1; _tag=$2
    _sp=0; _sf=0; _st=0; _mp=0; _mf=0; _i=0
    while [ "$_i" -lt "$_n" ]; do
        set -- $(sample)
        _p=$1; _f=$2; _t=$4
        _sp=$((_sp + _p)); _sf=$((_sf + _f)); _st=$((_st + _t))
        [ "$_p" -gt "$_mp" ] && _mp=$_p
        [ "$_f" -gt "$_mf" ] && _mf=$_f
        sleep 1
        _i=$((_i + 1))
    done
    [ "$_i" -eq 0 ] && _i=1
    printf '{"tag":"%s","secs":%s,"pwr_avg_uw":%s,"pwr_max_uw":%s,"freq_avg_khz":%s,"freq_max_khz":%s,"temp_avg_dc":%s}' \
        "$_tag" "$_n" "$((_sp / _i))" "$_mp" "$((_sf / _i))" "$_mf" "$((_st / _i))"
}

# 产生负载：$1 = 并发数
spin() {
    _k=$1
    _i=0
    while [ "$_i" -lt "$_k" ]; do
        ( while :; do :; done ) &
        _i=$((_i + 1))
    done
}

kill_spin() { pkill -f 'while :; do :; done' 2>/dev/null; kill $(jobs -p) 2>/dev/null; }

cmd_run() {
    _s1=${1:-8}; _s2=${2:-10}
    [ "$_s1" -lt 3 ] && _s1=3
    [ "$_s2" -lt 3 ] && _s2=3

    # 记录当前档位，测试后恢复
    _prev=$(sed -n 's/^mode=//p' "$MY_DATA/sched.conf" 2>/dev/null | tail -1)
    [ -z "$_prev" ] && _prev=daily

    # 测试期间放开频率限制（否则测的不是硬件上限）
    sh "$MODDIR/sched.sh" reset >/dev/null 2>&1

    echo '{"ok":true,"running":true}' > "$OUT"
    {
        echo "=== bench $(date '+%F %T') soc=$(soc_family) ==="
        # 1. 空载基线
        printf '  [baseline] '
        _b=$(measure 3 baseline)
        printf '%s\n' "$_b"
        # 2. 单核
        spin 1
        sleep 2
        printf '  [single] '
        _s=$(measure "$_s1" single)
        printf '%s\n' "$_s"
        kill_spin
        sleep 2
        # 3. 全核
        _cores=$(grep -c '^processor' /proc/cpuinfo 2>/dev/null)
        [ -z "$_cores" ] && _cores=8
        spin "$_cores"
        sleep 2
        printf '  [multi] '
        _m=$(measure "$_s2" multi)
        printf '%s\n' "$_m"
        kill_spin
        sleep 2
        # 4. 恢复
        printf '  [cooldown] '
        _c=$(measure 2 cooldown)
        printf '%s\n' "$_c"

        # 计算特性
        _bp=$(printf '%s' "$_b" | sed -n 's/.*"pwr_avg_uw":\([0-9]*\).*/\1/p')
        _sp=$(printf '%s' "$_s" | sed -n 's/.*"pwr_avg_uw":\([0-9]*\).*/\1/p')
        _mp=$(printf '%s' "$_m" | sed -n 's/.*"pwr_avg_uw":\([0-9]*\).*/\1/p')
        _bf=$(printf '%s' "$_b" | sed -n 's/.*"freq_avg_khz":\([0-9]*\).*/\1/p')
        _sf=$(printf '%s' "$_s" | sed -n 's/.*"freq_max_khz":\([0-9]*\).*/\1/p')
        _mf=$(printf '%s' "$_m" | sed -n 's/.*"freq_max_khz":\([0-9]*\).*/\1/p')
        _bt=$(printf '%s' "$_b" | sed -n 's/.*"temp_avg_dc":\([0-9]*\).*/\1/p')
        _mt=$(printf '%s' "$_m" | sed -n 's/.*"temp_avg_dc":\([0-9]*\).*/\1/p')
        # 单核净功耗 = 单核 - 基线
        _snet=$((_sp - _bp)); [ "$_snet" -lt 0 ] && _snet=0
        _mnet=$((_mp - _bp)); [ "$_mnet" -lt 0 ] && _mnet=0
        # 每 GHz 功耗（单核）
        _eff=0
        [ "$_sf" -gt 0 ] && _eff=$(( _snet * 1000000 / _sf ))

        printf '{"ok":true,"ts":%s,"soc":"%s","cores":%s,\n' "$(now_ts)" "$(soc_family)" "$_cores" > "$OUT"
        printf '"baseline":%s,\n"single":%s,\n"multi":%s,\n"cooldown":%s,\n' "$_b" "$_s" "$_m" "$_c" >> "$OUT"
        printf '"derived":{"idle_pwr_uw":%s,"single_net_uw":%s,"multi_net_uw":%s,"single_max_khz":%s,"multi_max_khz":%s,"temp_rise_dc":%s,"uw_per_ghz":%s}}\n' \
            "$_bp" "$_snet" "$_mnet" "$_sf" "$_mf" "$((_mt - _bt))" "$_eff" >> "$OUT"
    } >> "$LOG" 2>&1

    chmod 0644 "$OUT" 2>/dev/null
    # 恢复原档位
    case "$_prev" in daily|game|turbo) sh "$MODDIR/sched.sh" mode "$_prev" >/dev/null 2>&1 ;; esac
    sh "$MODDIR/evidence.sh" append bench "soc=$(soc_family)" >/dev/null 2>&1
    cat "$OUT"
}

cmd_status() {
    if [ -f "$OUT" ]; then
        grep -q '"derived"' "$OUT" 2>/dev/null && cat "$OUT" || echo '{"ok":false,"state":"never_run"}'
    else
        echo '{"ok":false,"state":"never_run"}'
    fi
}

cmd_history() {
    [ -f "$LOG" ] && tail -40 "$LOG" || echo "no history"
}

case "$1" in
    run)     shift; cmd_run "$@" ;;
    status)  cmd_status ;;
    history) cmd_history ;;
    *)       cmd_status ;;
esac
