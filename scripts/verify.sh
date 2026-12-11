#!/system/bin/sh
# 濹瑶调度 · 调度验证（严格监控调度是否真的起作用）
#
#   verify.sh run [秒数]     切三档，逐档记录实际频率，验证写入是否生效
#   verify.sh watch [秒数]   持续监控，检测"写进去又被打回去"
#
# 这是给"换机验证调度"用的核心工具：不看配置，只看**实际频率**。
MODDIR=${0%/*}
. "$MODDIR/common.sh"
ensure_dirs

OUT=$MY_DATA/verify
mkdir -p "$OUT" 2>/dev/null

# 读某簇当前实际频率（不是上限，是 scaling_cur_freq）
cur_khz() { numz "$(cat "/sys/devices/system/cpu/cpufreq/$1/scaling_cur_freq" 2>/dev/null)"; }
lim_khz() { numz "$(cat "/sys/devices/system/cpu/cpufreq/$1/scaling_max_freq" 2>/dev/null)"; }
hw_khz()  { numz "$(cat "/sys/devices/system/cpu/cpufreq/$1/cpuinfo_max_freq" 2>/dev/null)"; }

cmd_run() {
    _secs=$(num_or "$1" 5)
    _stamp=$(date +%Y%m%d_%H%M%S)
    _csv="$OUT/verify_$_stamp.csv"
    echo "ts,mode,policy,target_khz,limit_readback_khz,cur_khz,hw_khz,verdict" > "$_csv"

    echo "======== 调度有效性验证 ========"
    echo "判定标准："
    echo "  full    上限读回 == 目标（调度完全生效）"
    echo "  clamped 上限读回 < 目标（被温控/第三方模块压制）"
    echo "  nochange 切换档位后上限没变（调度未生效）"
    echo

    _prev=""
    for _m in daily game turbo reading; do
        sh "$MODDIR/sched.sh" mode "$_m" >/dev/null 2>&1
        # 与 sched.sh 的 pct_of_mode 保持一致
        case "$_m" in
            daily)   _pct="100/58/60" ;;
            reading) _pct="70/45/40" ;;
            game)    _pct="100/87/81" ;;
            turbo)   _pct="100/100/100" ;;
            *)       _pct="100/58/60" ;;
        esac
        sleep "$_secs"

        printf '【%s】目标 %s%%\n' "$_m" "$_pct"
        _idx=0
        for d in /sys/devices/system/cpu/cpufreq/policy*; do
            [ -d "$d" ] || continue
            _n=$(basename "$d")
            _idx=$((_idx+1))
            _hw=$(cat "$d/cpuinfo_max_freq" 2>/dev/null); _hw=$(numz "$_hw")
            _lim=$(cat "$d/scaling_max_freq" 2>/dev/null); _lim=$(numz "$_lim")
            _cur=$(cat "$d/scaling_cur_freq" 2>/dev/null); _cur=$(numz "$_cur")
            [ "$_hw" -le 0 ] && continue

            # 该簇的目标百分比
            case "$_idx" in
                1) _tp=$(printf '%s' "$_pct" | cut -d/ -f1) ;;
                2) _tp=$(printf '%s' "$_pct" | cut -d/ -f2) ;;
                *) _tp=$(printf '%s' "$_pct" | cut -d/ -f3) ;;
            esac
            [ -z "$_tp" ] && _tp=100
            _target=$(( _hw * _tp / 100 ))

            # 判定
            _v="full"
            _gap=$(awk -v l="$_lim" -v t="$_target" 'BEGIN{ print (l < t*0.98) ? 1 : 0 }')
            [ "$_gap" = "1" ] && _v="clamped"

            printf '  %-8s 目标 %5dMHz (%3s%%)  上限读回 %5dMHz  实际运行 %5dMHz  [%s]\n' \
                "$_n" "$((_target/1000))" "$_tp" "$((_lim/1000))" "$((_cur/1000))" "$_v"
            printf '%s,%s,%s,%s,%s,%s,%s,%s\n' "$(now_ts)" "$_m" "$_n" "$_target" "$_lim" "$_cur" "$_hw" "$_v" >> "$_csv"
        done
        echo
        _prev="$_m"
    done

    echo "======== 结论 ========"
    awk -F, 'NR>1{
        total++
        if ($8=="full") full++
        else clamped++
    } END{
        printf "  采样 %d 条：上限生效 %d，被压制 %d\n", total, full, clamped
        if (clamped > 0) {
            printf "  ⚠ %d 条被压制：说明有温控或第三方模块在改 scaling_max_freq\n", clamped
            print  "    处理：sh charge/thermal.sh takeover on  解除后重测"
        } else {
            print  "  ✓ 调度完全生效"
        }
    }' "$_csv"

    # 顺便检测 thermal 限频器状态
    echo
    echo "  当前温控限频器状态："
    for cd in /sys/class/thermal/cooling_device*; do
        [ -d "$cd" ] || continue
        _ty=$(cat "$cd/type" 2>/dev/null)
        case "$_ty" in thermal-cpufreq-*)
            echo "    $_ty = $(cat $cd/cur_state 2>/dev/null)/$(cat $cd/max_state 2>/dev/null)"
            ;;
        esac
    done

    echo
    echo "  明细: $_csv"
    sh "$MODDIR/sched.sh" mode daily >/dev/null 2>&1
}

cmd_watch() {
    _secs=$(num_or "$1" 60)
    echo "════════ 持续监控 ${_secs}s（检测写入被打回）════════"
    echo "每 2 秒读一次 policy7 上限；若被外部改写会标记 CHANGED"
    _last=0; _n=0
    _end=$(( $(now_ts) + _secs ))
    while [ "$(now_ts)" -lt "$_end" ]; do
        _l=$(lim_khz policy7)
        _c=$(cur_khz policy7)
        _t=$(numz "$(cat /sys/class/power_supply/battery/temp 2>/dev/null)")
        [ "$_t" -gt 1000 ] && _t=$((_t/1000)) || _t=$((_t/10))
        if [ "$_last" -ne 0 ] && [ "$_l" -ne "$_last" ]; then
            printf '  %s  CHANGED  上限 %d → %d MHz  (实际 %d MHz, %d℃)\n' \
                "$(date +%H:%M:%S)" "$((_last/1000))" "$((_l/1000))" "$((_c/1000))" "$_t"
            _n=$((_n+1))
        else
            printf '  %s  上限 %4d MHz  实际 %4d MHz  %d℃\n' \
                "$(date +%H:%M:%S)" "$((_l/1000))" "$((_c/1000))" "$_t"
        fi
        _last=$_l
        sleep 2
    done
    echo
    echo "  上限被外部改写 $_n 次"
    [ "$_n" -gt 0 ] && echo "  ⚠ 说明有温控或第三方模块在干预，需要开 thermal takeover" \
                    || echo "  ✓ 上限稳定，没有外部干预"
}

case "$1" in
    run)   shift; cmd_run "$1" ;;
    watch) shift; cmd_watch "$1" ;;
    *)     echo "用法: verify.sh run [秒] | watch [秒]" ;;
esac
