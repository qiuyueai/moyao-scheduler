#!/system/bin/sh
# 濹瑶调度 · 温控与云控总开关（root 权限下的系统级调控）
#   thermal.sh status          温控当前状态
#   thermal.sh off             关闭温控降频（写 cooling_device=0 + 挂起 mi_thermald）
#   thermal.sh on              恢复温控
#   cloud.sh 相关见 apps.sh cloud / cloud-apply
MODDIR=${0%/*}
. "$MODDIR/common.sh"
ensure_dirs

TSAVE=$MY_DATA/thermal_saved.conf
TCONF=$MY_DATA/thermal.conf

# 记录状态
th_state() {
    _off=0
    [ -f "$TSAVE" ] && _off=1
    _pids=""
    [ -f "$MY_DATA/.thermal_pids" ] && _pids=$(tr '\n' ' ' < "$MY_DATA/.thermal_pids" 2>/dev/null)
    printf '{"ok":true,"disabled":%s,"pids":"%s"}\n' "$_off" "$(json_esc "$_pids")"
}

th_detail() {
    _first=1
    printf '{"ok":true,"devices":['
    for cd in /sys/class/thermal/cooling_device*; do
        [ -d "$cd" ] || continue
        _t=$(cat "$cd/type" 2>/dev/null)
        case "$_t" in thermal-cpufreq-*|*gpu*|*cpuss*) ;; *) continue ;; esac
        [ "$_first" = "1" ] || printf ','
        _first=0
        printf '{"type":"%s","cur":%s,"max":%s}' "$(json_esc "$_t")" \
            "$(numz "$(cat "$cd/cur_state" 2>/dev/null)")" "$(numz "$(cat "$cd/max_state" 2>/dev/null)")"
    done
    printf ']}\n'
}

cmd_off() {
    : > "$TSAVE" 2>/dev/null
    : > "$MY_DATA/.thermal_pids" 2>/dev/null
    for cd in /sys/class/thermal/cooling_device*; do
        [ -d "$cd" ] || continue
        _t=$(cat "$cd/type" 2>/dev/null)
        case "$_t" in
            thermal-cpufreq-*|*gpu*|*cpuss*)
                _s=$(cat "$cd/cur_state" 2>/dev/null)
                printf '%s|%s|%s\n' "$(basename "$cd")" "$_t" "$_s" >> "$TSAVE"
                chmod 0644 "$cd/cur_state" 2>/dev/null
                printf '0' > "$cd/cur_state" 2>/dev/null
                ;;
        esac
    done
    # 挂起温控守护（否则会立刻改回）
    for p in mi_thermald thermal-service.qti thermal-engine; do
        for pid in $(pidof "$p" 2>/dev/null); do
            kill -STOP "$pid" 2>/dev/null && printf '%s\n' "$pid" >> "$MY_DATA/.thermal_pids"
        done
    done
    printf 'enabled=0\nts=%s\n' "$(now_ts)" > "$TCONF" 2>/dev/null
    sh "$MODDIR/evidence.sh" append thermal_off "devices=$(wc -l < "$TSAVE" 2>/dev/null)" >/dev/null 2>&1
    printf '{"ok":true,"disabled":true,"devices":%s}\n' "$(wc -l < "$TSAVE" 2>/dev/null | tr -d ' ')"
}

cmd_on() {
    # 恢复被挂起的守护
    if [ -f "$MY_DATA/.thermal_pids" ]; then
        while read -r pid; do
            [ -n "$pid" ] && kill -CONT "$pid" 2>/dev/null
        done < "$MY_DATA/.thermal_pids"
        rm -f "$MY_DATA/.thermal_pids" 2>/dev/null
    fi
    _n=0
    if [ -f "$TSAVE" ]; then
        while IFS='|' read -r dev typ st; do
            [ -z "$dev" ] && continue
            f=/sys/class/thermal/$dev/cur_state
            [ -e "$f" ] || continue
            chmod 0644 "$f" 2>/dev/null
            printf '%s' "${st:-0}" > "$f" 2>/dev/null && _n=$((_n + 1))
        done < "$TSAVE"
        rm -f "$TSAVE" 2>/dev/null
    fi
    printf 'enabled=1\nts=%s\n' "$(now_ts)" > "$TCONF" 2>/dev/null
    sh "$MODDIR/evidence.sh" append thermal_on "restored=$_n" >/dev/null 2>&1
    printf '{"ok":true,"disabled":false,"restored":%s}\n' "$_n"
}

# 接管模式：持续保持限频解除（由守护周期调用 maintain）
cmd_takeover() {
    _v=$1
    case "$_v" in
        on)
            printf 'takeover=1\nts=%s\n' "$(now_ts)" >> "$TCONF" 2>/dev/null
            cmd_off >/dev/null 2>&1
            printf '{"ok":true,"takeover":true,"note":"已接管温控，由模块维持频率上限；重启后失效"}\n' ;;
        off)
            printf 'takeover=0\nts=%s\n' "$(now_ts)" >> "$TCONF" 2>/dev/null
            cmd_on >/dev/null 2>&1
            printf '{"ok":true,"takeover":false}\n' ;;
        maintain)
            _on=$(sed -n 's/^takeover=//p' "$TCONF" 2>/dev/null | tail -1)
            if [ "$_on" = "1" ]; then
                _n=0
                for cd in /sys/class/thermal/cooling_device*; do
                    [ -d "$cd" ] || continue
                    _ty=$(cat "$cd/type" 2>/dev/null)
                    case "$_ty" in thermal-cpufreq-*)
                        _cur=$(cat "$cd/cur_state" 2>/dev/null)
                        if [ "${_cur:-0}" != "0" ]; then
                            chmod 0644 "$cd/cur_state" 2>/dev/null
                            printf '0' > "$cd/cur_state" 2>/dev/null
                            _n=$((_n + 1))
                        fi
                        ;;
                    esac
                done
                [ "$_n" -gt 0 ] && printf '{"ok":true,"maintain":true,"fixed":%s}\n' "$_n" || echo '{"ok":true,"maintain":true,"fixed":0}'
            else
                echo '{"ok":true,"maintain":false,"takeover":"off"}'
            fi
            ;;
        *)
            _on=$(sed -n 's/^takeover=//p' "$TCONF" 2>/dev/null | tail -1)
            printf '{"ok":true,"takeover":%s}\n' "$([ "$_on" = "1" ] && echo true || echo false)" ;;
    esac
}

case "$1" in
    status) th_detail ;;
    state)  th_state ;;
    off)    cmd_off ;;
    on)     cmd_on ;;
    takeover) shift; cmd_takeover "$1" ;;
    *)      th_detail ;;
esac
