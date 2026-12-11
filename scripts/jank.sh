#!/system/bin/sh
# 濹瑶调度 · 掉帧率采集（给 autotune 提供"卡不卡"的负反馈）
#   jank.sh sample [pkg]     采集当前前台（或指定）应用的掉帧率
#   jank.sh status           最近一次结果
#   jank.sh history          历史
MODDIR=${0%/*}
. "$MODDIR/common.sh"
ensure_dirs

OUT=$MY_DATA/jank.json
LOG=$MY_DATA/jank.log

foreground() {
    _fg=$(dumpsys activity activities 2>/dev/null | grep -m1 'ResumedActivity' | sed 's/.*u0 //;s/ .*//')
    printf '%s' "${_fg%%/*}"
}

cmd_sample() {
    _pkg=$1
    [ -z "$_pkg" ] && _pkg=$(foreground)
    [ -z "$_pkg" ] && { echo '{"ok":false,"err":"no_fg"}'; return 1; }

    _raw=$(dumpsys gfxinfo "$_pkg" 2>/dev/null)
    if [ -z "$_raw" ]; then
        echo '{"ok":false,"err":"no_gfxinfo","pkg":"'"$_pkg"'"}'
        return 1
    fi

    # 解析：Total frames rendered: N / Janky frames: N (x.xx%)
    _tot=$(printf '%s\n' "$_raw" | sed -n 's/.*Total frames rendered:[[:space:]]*\([0-9]*\).*/\1/p' | head -1)
    _jank_line=$(printf '%s\n' "$_raw" | grep -m1 'Janky frames')
    _jank=$(printf '%s' "$_jank_line" | sed -n 's/.*Janky frames:[[:space:]]*\([0-9]*\).*/\1/p')
    _pct=$(printf '%s' "$_jank_line" | sed -n 's/.*(\([0-9.]*\)%).*/\1/p')
    _p50=$(printf '%s\n' "$_raw" | sed -n 's/.*50th percentile:[[:space:]]*\([0-9]*\)ms.*/\1/p' | head -1)
    _p90=$(printf '%s\n' "$_raw" | sed -n 's/.*90th percentile:[[:space:]]*\([0-9]*\)ms.*/\1/p' | head -1)
    _p95=$(printf '%s\n' "$_raw" | sed -n 's/.*95th percentile:[[:space:]]*\([0-9]*\)ms.*/\1/p' | head -1)
    _p99=$(printf '%s\n' "$_raw" | sed -n 's/.*99th percentile:[[:space:]]*\([0-9]*\)ms.*/\1/p' | head -1)

    _tot=$(numz "$_tot"); _jank=$(numz "$_jank")
    [ -z "$_pct" ] && _pct=0

    printf '{"ok":true,"ts":%s,"pkg":"%s","frames":%s,"janky":%s,"jank_pct":%s,"p50_ms":%s,"p90_ms":%s,"p95_ms":%s,"p99_ms":%s,"mode":"%s","step":%s}\n' \
        "$(now_ts)" "$(json_esc "$_pkg")" "$_tot" "$_jank" "${_pct:-0}" "${_p50:-0}" "${_p90:-0}" "${_p95:-0}" "${_p99:-0}" \
        "$(sed -n 's/^mode=//p' "$MY_DATA/sched.conf" 2>/dev/null | tail -1)" \
        "$(sed -n 's/^max_step=//p' "$MY_DATA/autotune.conf" 2>/dev/null | tail -1)" > "$OUT" 2>/dev/null
    chmod 0644 "$OUT" 2>/dev/null
    printf '%s %s jank=%s%% frames=%s\n' "$(date '+%F %T')" "$_pkg" "${_pct:-0}" "$_tot" >> "$LOG" 2>/dev/null
    cat "$OUT"
}

cmd_status() {
    [ -f "$OUT" ] && cat "$OUT" || echo '{"ok":false,"state":"never_sampled"}'
}

cmd_history() {
    [ -f "$LOG" ] && tail -20 "$LOG" || echo "no history"
}

case "$1" in
    sample)  shift; cmd_sample "$1" ;;
    status)  cmd_status ;;
    history) cmd_history ;;
    *)       cmd_status ;;
esac
