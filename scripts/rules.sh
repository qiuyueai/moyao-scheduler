#!/system/bin/sh
# 濹瑶调度 · 规则引擎
# 把已有的切档/冻结/限充/温控能力串成"条件 → 动作"规则。
#
#   rules.sh list                     列出所有规则
#   rules.sh add <name> <cond> <action>
#   rules.sh del <name>
#   rules.sh enable|disable <name>
#   rules.sh test <name>              只评估不执行
#   rules.sh tick                     守护周期调用：评估所有启用的规则
#
# 条件语法（可组合 & 表示与，多个条件用 "," 分隔表示与）：
#   soc<20        电量低于 20%
#   soc>80        电量高于 80%
#   temp>42       电池温度高于 42℃
#   charging=1    正在充电
#   screen=0      熄屏
#   time>=22      小时数
#   fg=com.tencent.mm   前台应用
#   any           恒真
#
# 动作：
#   mode=daily|game|turbo|reading   切档
#   freeze=<pkg>                    冻结应用
#   charge_max=<pct>                充电上限
#   charge_limit=<mA>               充电限流
#   thermal=off|on                  温控开关
#   log=<msg>                       只记录
MODDIR=${0%/*}
. "$MODDIR/common.sh"
ensure_dirs

FILE=$MY_DATA/rules.conf
LOG=$MY_DATA/rules.log
[ -f "$FILE" ] || : > "$FILE"

jn() { json_esc "$1"; }

# ---------- 条件评估 ----------
get_soc() { _d=$(batt_dirs); set -- $_d; numz "$(cat "$1/capacity" 2>/dev/null)"; }
get_temp() { _d=$(batt_dirs); set -- $_d; _t=$(numz "$(cat "$1/temp" 2>/dev/null)"); [ "$_t" -gt 1000 ] && echo $((_t/10)) || echo "$_t"; }
get_charging() { _d=$(batt_dirs); set -- $_d; case "$(cat "$1/status" 2>/dev/null)" in *Charging*|*Full*) echo 1 ;; *) echo 0 ;; esac; }
get_screen() { _b=$(cat /sys/class/backlight/*/brightness 2>/dev/null | head -1); [ "$(numz "${_b:-0}")" -gt 0 ] && echo 1 || echo 0; }
get_fg() { dumpsys activity activities 2>/dev/null | grep -m1 'ResumedActivity' | sed 's/.*u0 //;s/ .*//' | cut -d/ -f1; }

eval_cond() {  # $1=条件串，全部满足返回 0
    [ -z "$1" ] && return 0
    ev_rest=$1
    while [ -n "$ev_rest" ]; do
        ev_c=${ev_rest%%,*}
        case "$ev_rest" in
            *,*) ev_rest=${ev_rest#*,} ;;
            *)   ev_rest="" ;;
        esac
        [ -z "$ev_c" ] && continue
        case "$ev_c" in
            any) ;;
            soc\>*|soc\<*)
                ev_op=${ev_c#soc}
                ev_thr=$(numz "${ev_op#?}")
                ev_isgt=${ev_op%"${ev_op#?}"}
                ev_v=$(get_soc)
                if [ "$ev_isgt" = ">" ]; then
                    [ "$ev_v" -gt "$ev_thr" ] || return 1
                else
                    [ "$ev_v" -lt "$ev_thr" ] || return 1
                fi ;;
            temp\>*|temp\<*)
                ev_op=${ev_c#temp}
                ev_thr=$(numz "${ev_op#?}")
                ev_isgt=${ev_op%"${ev_op#?}"}
                ev_v=$(get_temp)
                if [ "$ev_isgt" = ">" ]; then
                    [ "$ev_v" -gt "$ev_thr" ] || return 1
                else
                    [ "$ev_v" -lt "$ev_thr" ] || return 1
                fi ;;
            charging=*) [ "$(get_charging)" = "${ev_c#charging=}" ] || return 1 ;;
            screen=*)   [ "$(get_screen)" = "${ev_c#screen=}" ] || return 1 ;;
            time\>=*|time\<*)
                ev_h=$(date +%H | sed 's/^0//'); [ -z "$ev_h" ] && ev_h=0
                case "$ev_c" in
                    time\>=*) [ "$ev_h" -ge "$(numz "${ev_c#time>=}")" ] || return 1 ;;
                    time\<*)  [ "$ev_h" -lt "$(numz "${ev_c#time<}")" ] || return 1 ;;
                esac ;;
            fg=*)
                ev_fgw=${ev_c#fg=}
                ev_fgn=$(get_fg)
                case "$ev_fgn" in
                    $ev_fgw*) ;;
                    *) return 1 ;;
                esac ;;
            *) ;;
        esac
    done
    return 0
}

# ---------- 动作执行 ----------
eval_action() {  # $1=动作串
    _rest=$1; _done=""
    while [ -n "$_rest" ]; do
        _a=${_rest%%,*}
        case "$_rest" in
            *,*) _rest=${_rest#*,} ;;
            *)   _rest="" ;;
        esac
        [ -z "$_a" ] && continue
        case "$_a" in
            mode=*)
                _m=${_a#mode=}
                sh "$MODDIR/sched.sh" mode "$_m" >/dev/null 2>&1 && _done="$_done mode=$_m" ;;
            freeze=*)
                _p=${_a#freeze=}
                sh "$MODDIR/apps.sh" freeze "$_p" >/dev/null 2>&1 && _done="$_done freeze=$_p" ;;
            charge_max=*)
                sh "$MODDIR/charge.sh" max "${_a#charge_max=}" >/dev/null 2>&1 && _done="$_done charge_max=${_a#charge_max=}" ;;
            charge_limit=*)
                sh "$MODDIR/charge.sh" limit "${_a#charge_limit=}" >/dev/null 2>&1 && _done="$_done charge_limit=${_a#charge_limit=}" ;;
            thermal=*)
                sh "$MODDIR/thermal.sh" "${_a#thermal=}" >/dev/null 2>&1 && _done="$_done thermal=${_a#thermal=}" ;;
            log=*)
                _done="$_done log=${_a#log=}" ;;
            *) ;;
        esac
    done
    printf '%s' "$_done"
}

# ---------- 命令 ----------
cmd_list() {
    printf '{"ok":true,"rules":['
    _first=1
    while IFS='|' read -r _n _en _cond _act; do
        [ -z "$_n" ] && continue
        [ "$_first" = "1" ] || printf ','
        _first=0
        printf '{"name":"%s","enabled":%s,"cond":"%s","action":"%s"}' \
            "$(jn "$_n")" "${_en:-1}" "$(jn "$_cond")" "$(jn "$_act")"
    done < "$FILE"
    printf ']}\n'
}

cmd_add() {
    _n=$1; _c=$2; _a=$3
    [ -z "$_n" ] || [ -z "$_a" ] && { echo '{"ok":false,"err":"usage"}'; return 1; }
    grep -v "^$_n|" "$FILE" > "$FILE.tmp" 2>/dev/null
    printf '%s|1|%s|%s\n' "$_n" "${_c:-any}" "$_a" >> "$FILE.tmp"
    mv -f "$FILE.tmp" "$FILE" 2>/dev/null
    printf '{"ok":true,"name":"%s","cond":"%s","action":"%s"}\n' "$(jn "$_n")" "$(jn "${_c:-any}")" "$(jn "$_a")"
}

cmd_del() {
    grep -v "^$1|" "$FILE" > "$FILE.tmp" 2>/dev/null
    mv -f "$FILE.tmp" "$FILE" 2>/dev/null
    printf '{"ok":true,"deleted":"%s"}\n' "$(jn "$1")"
}

cmd_toggle() {  # $1=name $2=0|1
    awk -F'|' -v n="$1" -v e="$2" 'BEGIN{OFS="|"} { if ($1==n) $2=e; print }' "$FILE" > "$FILE.tmp" 2>/dev/null
    mv -f "$FILE.tmp" "$FILE" 2>/dev/null
    printf '{"ok":true,"name":"%s","enabled":%s}\n' "$(jn "$1")" "$2"
}

cmd_test() {
    _want=$1
    while IFS='|' read -r _n _en _cond _act; do
        [ "$_n" = "$_want" ] || continue
        if eval_cond "$_cond"; then
            printf '{"ok":true,"name":"%s","matched":true,"cond":"%s","action":"%s"}\n' \
                "$(jn "$_n")" "$(jn "$_cond")" "$(jn "$_act")"
        else
            printf '{"ok":true,"name":"%s","matched":false,"cond":"%s"}\n' "$(jn "$_n")" "$(jn "$_cond")"
        fi
        return 0
    done < "$FILE"
    echo '{"ok":false,"err":"not_found"}'
}

cmd_tick() {
    _hit=0
    while IFS='|' read -r _n _en _cond _act; do
        [ -z "$_n" ] && continue
        [ "${_en:-1}" = "1" ] || continue
        if eval_cond "$_cond"; then
            _r=$(eval_action "$_act")
            _hit=$((_hit + 1))
            printf '%s HIT %s [%s] ->%s\n' "$(date '+%F %T')" "$_n" "$_cond" "$_r" >> "$LOG" 2>/dev/null
        fi
    done < "$FILE"
    printf '{"ok":true,"matched":%s}\n' "$_hit"
}

case "$1" in
    list)    cmd_list ;;
    add)     shift; cmd_add "$1" "$2" "$3" ;;
    del)     shift; cmd_del "$1" ;;
    enable)  shift; cmd_toggle "$1" 1 ;;
    disable) shift; cmd_toggle "$1" 0 ;;
    test)    shift; cmd_test "$1" ;;
    tick)    cmd_tick ;;
    *)       cmd_list ;;
esac
