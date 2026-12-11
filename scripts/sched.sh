#!/system/bin/sh
# 濹瑶调度 · CPU 调度控制（频率上限 / 调速器 / 模式）
# 用法：
#   sched.sh status                  当前各簇状态（JSON）
#   sched.sh mode <powersave|balance|performance|fast>
#   sched.sh set <policyN> <kHz>
#   sched.sh gov <policyN> <governor>
#   sched.sh reset                   恢复硬件默认上限
#   sched.sh presets                 预设表（JSON）
MODDIR=${0%/*}
. "$MODDIR/common.sh"
ensure_dirs

SCHED_STATE=$MY_DATA/sched.conf

soc_name() { soc_family; }

# 取某簇的硬件上限与当前值
read_cluster() {  # $1 policy dir
    _d=$1
    _name=$(basename "$_d")
    _max=0; _cur=0; _gov=""
    [ -r "$_d/cpuinfo_max_freq" ] && read -r _max < "$_d/cpuinfo_max_freq"
    [ -r "$_d/scaling_cur_freq" ] && read -r _cur < "$_d/scaling_cur_freq"
    [ -r "$_d/scaling_governor" ] && read -r _gov < "$_d/scaling_governor"
    _max=$(numz "$_max"); _cur=$(numz "$_cur")
    _avail=""
    [ -r "$_d/scaling_available_frequencies" ] && read -r _avail < "$_d/scaling_available_frequencies"
    _cpus=""
    [ -r "$_d/affected_cpus" ] && read -r _cpus < "$_d/affected_cpus"
    _cpus=${_cpus:-$(cat "$_d/related_cpus" 2>/dev/null)}
    _lim=0
    [ -r "$_d/scaling_max_freq" ] && read -r _lim < "$_d/scaling_max_freq"
    _lim=$(numz "$_lim")
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s' "$_name" "$_max" "$_cur" "$_gov" "$(printf '%s' "$_cpus" | tr ' ' ',')" "$_avail" "$_lim"
}

clusters_json() {
    _first=1
    for d in /sys/devices/system/cpu/cpufreq/policy*; do
        [ -d "$d" ] || continue
        read_cluster "$d" | {
            IFS='	' read -r name max cur gov cpus avail lim
            [ "$_first" = "1" ] || printf ','
            printf '{"policy":"%s","hw_khz":%s,"limit_khz":%s,"cur_khz":%s,"gov":"%s","cpus":"%s","avail":"%s"}' \
                "$name" "$(numz "$max")" "$(numz "$lim")" "$(numz "$cur")" "$(json_esc "$gov")" "$(json_esc "$cpus")" "$(json_esc "$avail")"
        }
        _first=0
    done
}

current_mode() {
    if [ -f "$SCHED_STATE" ]; then
        sed -n 's/^mode=//p' "$SCHED_STATE" | tail -n1
    fi
}

# 百分比预设：powersave / balance / performance / fast
mode_pct() {
    case "$1" in
        powersave)   echo "65 70 70" ;;
        balance)     echo "80 85 85" ;;
        performance) echo "92 95 95" ;;
        fast)        echo "100 100 100" ;;
        *)           echo "80 85 85" ;;
    esac
}

clamp_to_avail() {  # $1 policy dir  $2 target
    _d=$1; _t=$2
    _av=""
    [ -r "$_d/scaling_available_frequencies" ] && read -r _av < "$_d/scaling_available_frequencies"
    [ -z "$_av" ] && { printf '%s' "$_t"; return; }
    _best=""
    for _f in $_av; do
        [ "$_f" -le "$_t" ] 2>/dev/null || continue
        if [ -z "$_best" ] || [ "$_f" -gt "$_best" ]; then _best=$_f; fi
    done
    [ -z "$_best" ] && _best=$(printf '%s\n' $_av | sort -n | head -n1)
    printf '%s' "$_best"
}

write_max() {  # $1 policy dir  $2 khz  → 输出 ok/fail
    _d=$1; _v=$2
    _f=$_d/scaling_max_freq
    [ -e "$_f" ] || { echo fail; return; }
    chmod 0644 "$_f" 2>/dev/null
    if printf '%s' "$_v" > "$_f" 2>/dev/null; then
        echo ok
    else
        echo fail
    fi
}

cmd_status() {
    _snap=$(cat "$SCHED_STATE" 2>/dev/null | tr '\n' ' ')
    _mode=$(current_mode)
    # 冲突检测：default 模式下任一簇的 scaling_max_freq 低于 cpuinfo_max_freq，
    # 说明有别的模块/系统在改写上限（如 hypercool 的 cpu_watch）
    _conflict=false
    if [ "$_mode" = "default" ] || [ -z "$_mode" ]; then
        for d in /sys/devices/system/cpu/cpufreq/policy*; do
            [ -d "$d" ] || continue
            _hw=0; _mx=0
            [ -r "$d/cpuinfo_max_freq" ] && read -r _hw < "$d/cpuinfo_max_freq"
            [ -r "$d/scaling_max_freq" ] && read -r _mx < "$d/scaling_max_freq"
            _hw=$(numz "$_hw"); _mx=$(numz "$_mx")
            if [ "$_hw" -gt 0 ] && [ "$_mx" -gt 0 ] && [ "$_mx" -lt "$_hw" ]; then
                _conflict=true; break
            fi
        done
    fi
    printf '{"soc":"%s","mode":"%s","conflict":%s,"clusters":[' "$(soc_name)" "$_mode" "$_conflict"
    clusters_json
    printf '],"state":"%s"}\n' "$(json_esc "$_snap")"
}

cmd_presets() {
    _soc=$(soc_name)
    printf '{"soc":"%s","modes":[' "$_soc"
    _first=1
    for m in powersave balance performance fast; do
        set -- $(mode_pct "$m")
        [ "$_first" = "1" ] || printf ','
        printf '{"mode":"%s","pct":[%s,%s,%s]}' "$m" "$1" "$2" "$3"
        _first=0
    done
    printf ']}\n'
}

cmd_mode() {
    _m=$1
    case "$_m" in powersave|balance|performance|fast) ;; *) echo '{"ok":false,"err":"bad_mode"}'; return 1 ;; esac
    set -- $(mode_pct "$_m")
    _p1=$1; _p2=$2; _p3=$3
    _ok=0; _fail=0; _n=0
    _actions=""
    for d in /sys/devices/system/cpu/cpufreq/policy*; do
        [ -d "$d" ] || continue
        _n=$((_n+1))
        case "$_n" in
            1) _p=$_p1 ;;
            2) _p=$_p2 ;;
            *) _p=$_p3 ;;
        esac
        _max=0
        [ -r "$d/cpuinfo_max_freq" ] && read -r _max < "$d/cpuinfo_max_freq"
        _max=$(numz "$_max")
        [ "$_max" -le 0 ] && continue
        _target=$(( _max * _p / 100 ))
        _target=$(clamp_to_avail "$d" "$_target")
        _name=$(basename "$d")
        if [ "$(write_max "$d" "$_target")" = "ok" ]; then
            _ok=$((_ok+1))
            _actions="$_actions${_actions:+,}\"$_name=$_target\""
        else
            _fail=$((_fail+1))
        fi
    done
    mkdir -p "$MY_DATA" 2>/dev/null
    cat > "$SCHED_STATE" << EOF
mode=$_m
applied_ts=$(now_ts)
ok=$_ok
fail=$_fail
EOF
    chmod 0644 "$SCHED_STATE" 2>/dev/null
    sh "$MODDIR/evidence.sh" append sched_mode "mode=$_m ok=$_ok fail=$_fail" >/dev/null 2>&1
    printf '{"ok":true,"mode":"%s","applied":%s,"failed":%s,"targets":[%s]}\n' "$_m" "$_ok" "$_fail" "$_actions"
}

cmd_set() {
    _pol=$1; _khz=$2
    [ -z "$_pol" ] || [ -z "$_khz" ] && { echo '{"ok":false,"err":"usage"}'; return 1; }
    _d=/sys/devices/system/cpu/cpufreq/$_pol
    [ -d "$_d" ] || _d=$_pol
    [ -d "$_d" ] || { echo '{"ok":false,"err":"no_policy"}'; return 1; }
    _v=$(clamp_to_avail "$_d" "$_khz")
    _r=$(write_max "$_d" "$_v")
    if [ "$_r" = "ok" ]; then
        echo "{\"ok\":true,\"policy\":\"$_pol\",\"set_khz\":$_v}"
        sh "$MODDIR/evidence.sh" append sched_set "$_pol=$_v" >/dev/null 2>&1
    else
        echo "{\"ok\":false,\"policy\":\"$_pol\",\"err\":\"write_failed\"}"
    fi
}

cmd_gov() {
    _pol=$1; _gov=$2
    _d=/sys/devices/system/cpu/cpufreq/$_pol
    [ -d "$_d" ] || _d=$_pol
    _f=$_d/scaling_governor
    [ -e "$_f" ] || { echo '{"ok":false,"err":"no_governor"}'; return 1; }
    chmod 0644 "$_f" 2>/dev/null
    if printf '%s' "$_gov" > "$_f" 2>/dev/null; then
        echo "{\"ok\":true,\"policy\":\"$_pol\",\"gov\":\"$_gov\"}"
    else
        echo "{\"ok\":false,\"err\":\"write_failed\"}"
    fi
}

cmd_reset() {
    _n=0
    for d in /sys/devices/system/cpu/cpufreq/policy*; do
        [ -d "$d" ] || continue
        _max=0
        [ -r "$d/cpuinfo_max_freq" ] && read -r _max < "$d/cpuinfo_max_freq"
        _max=$(numz "$_max")
        [ "$_max" -le 0 ] && continue
        # hardware max 可能不在 scaling_available_frequencies 里，写之前先 clamp
        _v=$(clamp_to_avail "$d" "$_max")
        [ "$(write_max "$d" "$_v")" = "ok" ] && _n=$((_n+1))
    done
    cat > "$SCHED_STATE" << EOF
mode=default
applied_ts=$(now_ts)
ok=$_n
fail=0
EOF
    sh "$MODDIR/evidence.sh" append sched_reset "restored=$_n" >/dev/null 2>&1
    printf '{"ok":true,"restored":%s}\n' "$_n"
}

case "$1" in
    status)  cmd_status ;;
    presets) cmd_presets ;;
    mode)    shift; cmd_mode "$1" ;;
    set)     shift; cmd_set "$1" "$2" ;;
    gov)     shift; cmd_gov "$1" "$2" ;;
    reset)   cmd_reset ;;
    *)       cmd_status ;;
esac
