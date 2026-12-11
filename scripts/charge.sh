#!/system/bin/sh
# 濹瑶调度 · 充电管理（基于本机实测能力）
#
# 本机实测结论（MIX 4 / SM8350-AC）：
#   constant_charge_current   可写  ← 唯一可靠的抓手
#   voltage_max               写不进去（Permission denied，内核/SELinux 锁）
#   usb/input_current_limit   写入即被覆盖
#   charge_control_limit      可写但不改变电压（是电流档位）
#
# 因此"充电上限"通过"SOC 到线后把电流压到最低"实现，而非切断充电。
#
#   charge.sh status                当前状态
#   charge.sh limit <mA>            限制充电电流（500000~4000000）
#   charge.sh max <pct>             充电上限（50~100）
#   charge.sh night on|off          夜间慢充（22:00-07:00 自动降流）
#   charge.sh temp <celsius>        温度保护阈值（默认 42）
#   charge.sh apply                 立即套用当前策略（守护周期调用）
#   charge.sh restore               恢复出厂值
MODDIR=${0%/*}
. "$MODDIR/common.sh"
ensure_dirs

CONF=$MY_DATA/charge.conf
ORIG=$MY_DATA/charge_orig.conf
LOG=$MY_DATA/charge.log

B=/sys/class/power_supply/battery
CCC=$B/constant_charge_current

[ -f "$CONF" ] || printf 'enabled=0\nlimit_ma=0\nmax_pct=100\nnight=0\ntemp_c=42\noff_soc=0\n' > "$CONF"

cg() { sed -n "s/^$1=//p" "$CONF" 2>/dev/null | tail -n1; }
cs() {
    grep -v "^$1=" "$CONF" > "$CONF.tmp" 2>/dev/null
    printf '%s=%s\n' "$1" "$2" >> "$CONF.tmp"
    mv -f "$CONF.tmp" "$CONF" 2>/dev/null
}

# 首次运行备份原始值
save_orig() {
    [ -f "$ORIG" ] && return 0
    _o=$(cat "$CCC" 2>/dev/null)
    [ -z "$_o" ] && return 1
    printf 'constant_charge_current=%s\n' "$_o" > "$ORIG" 2>/dev/null
    printf 'ts=%s\n' "$(now_ts)" >> "$ORIG" 2>/dev/null
}

cur_ccc() { numz "$(cat "$CCC" 2>/dev/null)"; }
cur_soc() { numz "$(cat "$B/capacity" 2>/dev/null)"; }
cur_temp_c() {
    _t=$(numz "$(cat "$B/temp" 2>/dev/null)")
    # 本机 battery/temp = 350 表示 35.0℃（0.1℃）；部分内核给毫度 35000
    if [ "$_t" -gt 1000 ]; then echo $((_t / 1000)); else echo $((_t / 10)); fi
}
is_charging() {
    _s=$(cat "$B/status" 2>/dev/null)
    case "$_s" in *Charging*|*Full*) return 0 ;; *) return 1 ;; esac
}

cmd_status() {
    save_orig
    _en=$(cg enabled); _lim=$(cg limit_ma); _max=$(cg max_pct)
    _night=$(cg night); _tmax=$(cg temp_c)
    _orig=$(sed -n 's/^constant_charge_current=//p' "$ORIG" 2>/dev/null | tail -1)
    printf '{"ok":true,"enabled":%s,"limit_ma":%s,"max_pct":%s,"night":%s,"temp_c":%s,\n' \
        "${_en:-0}" "${_lim:-0}" "${_max:-100}" "${_night:-0}" "${_tmax:-42}"
    printf '"current_ma":%s,"orig_ma":%s,"soc":%s,"temp_c_now":%s,"charging":%s,"writable":%s}\n' \
        "$(( $(cur_ccc) / 1000 ))" "${_orig:+$((_orig / 1000))}" "$(cur_soc)" "$(cur_temp_c)" \
        "$(is_charging && echo true || echo false)" "$([ -w "$CCC" ] && echo true || echo false)"
}

# 计算目标电流（mA）
target_ma() {
    _lim=$(cg limit_ma); _max=$(cg max_pct); _tmax=$(cg temp_c); _night=$(cg night)
    _soc=$(cur_soc); _tc=$(cur_temp_c)
    _orig=$(sed -n 's/^constant_charge_current=//p' "$ORIG" 2>/dev/null | tail -1)
    [ -z "$_orig" ] && _orig=4000000
    _om=$((_orig / 1000))
    _target=$_om

    # 1) SOC 达上限 → 压到最低（等效停止）
    if [ "${_max:-100}" -lt 100 ] && [ "$_soc" -ge "${_max:-100}" ]; then
        echo 100
        return
    fi
    # 2) 温度保护 → 减半
    if [ "$_tc" -ge "${_tmax:-42}" ]; then
        _half=$((_om / 2))
        [ "$_half" -lt 500 ] && _half=500
        _target=$_half
    fi
    # 3) 用户限流
    if [ "${_lim:-0}" -gt 0 ] && [ "$_lim" -lt "$_target" ]; then
        _target=$_lim
    fi
    # 4) 夜间慢充
    if [ "${_night:-0}" = "1" ]; then
        _h=$(date +%H | sed 's/^0//'); [ -z "$_h" ] && _h=0
        if [ "$_h" -ge 22 ] || [ "$_h" -lt 7 ]; then
            [ "$_target" -gt 1000 ] && _target=1000
        fi
    fi
    [ "$_target" -lt 300 ] && _target=300
    echo "$_target"
}

cmd_apply() {
    [ "$(cg enabled)" = "1" ] || { echo '{"ok":true,"applied":false,"why":"disabled"}'; return 0; }
    is_charging || { echo '{"ok":true,"applied":false,"why":"not_charging"}'; return 0; }
    save_orig
    [ -w "$CCC" ] || { echo '{"ok":false,"err":"not_writable"}'; return 1; }

    _t=$(target_ma)
    _cur=$(( $(cur_ccc) / 1000 ))
    if [ "$_t" != "$_cur" ]; then
        chmod 0644 "$CCC" 2>/dev/null
        printf '%s' "$((_t * 1000))" > "$CCC" 2>/dev/null
        sleep 0.4
        _now=$(( $(cur_ccc) / 1000 ))
        printf '%s apply %s→%s mA soc=%s%% temp=%s\n' "$(date '+%F %T')" "$_cur" "$_now" \
            "$(cur_soc)" "$(cur_temp_c)" >> "$LOG" 2>/dev/null
        printf '{"ok":true,"applied":true,"from_ma":%s,"to_ma":%s,"soc":%s,"temp_c":%s}\n' \
            "$_cur" "$_now" "$(cur_soc)" "$(cur_temp_c)"
    else
        echo '{"ok":true,"applied":false,"why":"unchanged","ma":'"$_cur"'}'
    fi
}

cmd_limit() {
    _v=$(numz "${1:-0}")
    [ "$_v" -gt 0 ] && [ "$_v" -lt 300 ] && _v=300
    [ "$_v" -gt 4000 ] && _v=4000
    cs limit_ma "$_v"
    cs enabled 1
    cmd_apply
}

cmd_max() {
    _v=$(numz "${1:-100}")
    [ "$_v" -lt 50 ] && _v=50
    [ "$_v" -gt 100 ] && _v=100
    cs max_pct "$_v"
    cs enabled 1
    cmd_apply
}

cmd_night() {
    case "$1" in
        on)  cs night 1; cs enabled 1 ;;
        off) cs night 0 ;;
        *)   echo "{\"ok\":true,\"night\":$(cg night)}"; return ;;
    esac
    cmd_apply
}

cmd_temp() {
    _v=$(numz "${1:-42}")
    [ "$_v" -lt 35 ] && _v=35
    [ "$_v" -gt 55 ] && _v=55
    cs temp_c "$_v"
    cs enabled 1
    echo "{\"ok\":true,\"temp_c\":$_v}"
}

cmd_restore() {
    _o=$(sed -n 's/^constant_charge_current=//p' "$ORIG" 2>/dev/null | tail -1)
    if [ -n "$_o" ] && [ -w "$CCC" ]; then
        chmod 0644 "$CCC" 2>/dev/null
        printf '%s' "$_o" > "$CCC" 2>/dev/null
    fi
    printf 'enabled=0\nlimit_ma=0\nmax_pct=100\nnight=0\ntemp_c=42\noff_soc=0\n' > "$CONF"
    printf '%s restore orig=%s\n' "$(date '+%F %T')" "${_o:-none}" >> "$LOG" 2>/dev/null
    sh "$MODDIR/evidence.sh" append charge_restore "orig=${_o:-none}" >/dev/null 2>&1
    echo '{"ok":true,"restored":true,"orig_ma":'"$(( ${_o:-0} / 1000 ))"'}'
}

case "$1" in
    status)  cmd_status ;;
    limit)   shift; cmd_limit "$1" ;;
    max)     shift; cmd_max "$1" ;;
    night)   shift; cmd_night "$1" ;;
    temp)    shift; cmd_temp "$1" ;;
    apply)   cmd_apply ;;
    restore) cmd_restore ;;
    *)       cmd_status ;;
esac
