#!/system/bin/sh
# 濹瑶调度 · 调度引擎（三档 + 自动场景）
#   sched.sh status                         当前档位/各簇/前台应用
#   sched.sh mode <daily|game|turbo>         切换档位
#   sched.sh auto <on|off>                   前台自动切换
#   sched.sh map <pkg> <daily|game|turbo>    为单个 App 指定档位
#   sched.sh map-list                        查看映射
#   sched.sh map-del <pkg>                   删除映射
#   sched.sh tick                            供守护调用：检测前台并按映射切档
#   sched.sh set <policyN> <kHz>             手动设单簇上限
#   sched.sh gov <policyN> <governor>        调速器
#   sched.sh reset                           恢复硬件默认
#   sched.sh presets                         档位参数表
MODDIR=${0%/*}
. "$MODDIR/common.sh"
ensure_dirs

SCHED_STATE=$MY_DATA/sched.conf
MAP_FILE=$MY_DATA/sched_map.conf
SCENE_LOG=$MY_DATA/scene.log
[ -f "$MAP_FILE" ] || : > "$MAP_FILE"

soc_name() { soc_family; }

# ---------------- 档位参数 ----------------
# 输出三簇的目标百分比（policy0 policy4 policy7）
pct_of_mode() {
    case "$1" in
        daily) echo "100 58 60" ;;
        reading) echo "70 45 40" ;;
        game)  echo "100 87 81" ;;
        turbo) echo "100 100 100" ;;
        *)     echo "100 58 60" ;;
    esac
}

mode_cn() {
    case "$1" in
        daily) echo "日常省电" ;;
        reading) echo "阅读省电" ;;
        game)  echo "游戏性能" ;;
        turbo) echo "火力全开" ;;
        default) echo "系统默认" ;;
        *) echo "$1" ;;
    esac
}

# ---------------- 簇操作 ----------------
read_cluster() {
    _d=$1
    R_NAME=$(basename "$_d")
    R_HW=0; R_LIM=0; R_CUR=0; R_GOV=""; R_AVAIL=""; R_CPUS=""
    [ -r "$_d/cpuinfo_max_freq" ] && read -r R_HW < "$_d/cpuinfo_max_freq" 2>/dev/null
    [ -r "$_d/scaling_max_freq" ] && read -r R_LIM < "$_d/scaling_max_freq" 2>/dev/null
    [ -r "$_d/scaling_cur_freq" ] && read -r R_CUR < "$_d/scaling_cur_freq" 2>/dev/null
    [ -r "$_d/scaling_governor" ] && read -r R_GOV < "$_d/scaling_governor" 2>/dev/null
    [ -r "$_d/scaling_available_frequencies" ] && read -r R_AVAIL < "$_d/scaling_available_frequencies" 2>/dev/null
    [ -r "$_d/affected_cpus" ] && read -r R_CPUS < "$_d/affected_cpus" 2>/dev/null
    R_HW=$(numz "$R_HW"); R_LIM=$(numz "$R_LIM"); R_CUR=$(numz "$R_CUR")
    R_CPUS=$(printf '%s' "$R_CPUS" | tr ' ' ',')
    return 0
}

clamp_to_avail() {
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

write_max() {
    _d=$1; _v=$2
    _f=$_d/scaling_max_freq
    [ -e "$_f" ] || { echo fail; return; }
    chmod 0644 "$_f" 2>/dev/null
    if printf '%s' "$_v" > "$_f" 2>/dev/null; then echo ok; else echo fail; fi
}

# ---------------- 状态 ----------------
current_mode() { [ -f "$SCHED_STATE" ] && sed -n 's/^mode=//p' "$SCHED_STATE" | tail -n1; }
current_auto() { [ -f "$SCHED_STATE" ] && sed -n 's/^auto=//p' "$SCHED_STATE" | tail -n1; }

foreground_pkg() {
    _fg=$(dumpsys activity activities 2>/dev/null | grep -m1 'ResumedActivity' | sed 's/.*u0 //;s/ .*//')
    printf '%s' "${_fg%%/*}"
}

map_of() {
    [ -z "$1" ] && return
    sed -n "s/^$1=//p" "$MAP_FILE" 2>/dev/null | tail -n1
}

cmd_status() {
    _mode=$(current_mode); [ -z "$_mode" ] && _mode=default
    _auto=$(current_auto); [ -z "$_auto" ] && _auto=off
    _fg=$(foreground_pkg)
    _conflict=false
    for d in /sys/devices/system/cpu/cpufreq/policy*; do
        [ -d "$d" ] || continue
        _hw=0; _mx=0
        [ -r "$d/cpuinfo_max_freq" ] && read -r _hw < "$d/cpuinfo_max_freq"
        [ -r "$d/scaling_max_freq" ] && read -r _mx < "$d/scaling_max_freq"
        _hw=$(numz "$_hw"); _mx=$(numz "$_mx")
        if [ "$_mode" = "default" ] && [ "$_hw" -gt 0 ] && [ "$_mx" -gt 0 ] && [ "$_mx" -lt "$_hw" ]; then
            _conflict=true; break
        fi
    done
    printf '{"soc":"%s","mode":"%s","mode_cn":"%s","auto":"%s","foreground":"%s","conflict":%s,"clusters":[' \
        "$(soc_name)" "$_mode" "$(mode_cn "$_mode")" "$_auto" "$(json_esc "$_fg")" "$_conflict"
    _first=1
    for d in /sys/devices/system/cpu/cpufreq/policy*; do
        [ -d "$d" ] || continue
        read_cluster "$d"
        [ "$_first" = "1" ] || printf ','
        _first=0
        printf '{"policy":"%s","hw_khz":%s,"limit_khz":%s,"cur_khz":%s,"gov":"%s","cpus":"%s","avail":"%s"}' \
            "$R_NAME" "$R_HW" "$R_LIM" "$R_CUR" "$(json_esc "$R_GOV")" "$(json_esc "$R_CPUS")" "$(json_esc "$R_AVAIL")"
    done
    printf '],"map":'
    cmd_map_list
    printf '}\n'
}

cmd_presets() {
    printf '{"soc":"%s","modes":[' "$(soc_name)"
    _first=1
    for m in daily game turbo; do
        set -- $(pct_of_mode "$m")
        [ "$_first" = "1" ] || printf ','
        printf '{"mode":"%s","name":"%s","pct":[%s,%s,%s]}' "$m" "$(mode_cn "$m")" "$1" "$2" "$3"
        _first=0
    done
    printf ']}\n'
}

# ---------------- 应用档位 ----------------
apply_mode() {
    _m=$1
    case "$_m" in daily|game|turbo|reading|default) ;; *) echo '{"ok":false,"err":"bad_mode"}'; return 1 ;; esac
    if [ "$_m" = "default" ]; then
        _n=0
        for d in /sys/devices/system/cpu/cpufreq/policy*; do
            [ -d "$d" ] || continue
            _hw=0
            [ -r "$d/cpuinfo_max_freq" ] && read -r _hw < "$d/cpuinfo_max_freq"
            _hw=$(numz "$_hw")
            [ "$_hw" -le 0 ] && continue
            _v=$(clamp_to_avail "$d" "$_hw")
            [ "$(write_max "$d" "$_v")" = "ok" ] && _n=$((_n+1))
        done
        _a=$(current_auto); [ -z "$_a" ] && _a=off
        printf 'mode=default\nauto=%s\napplied_ts=%s\nok=%s\nfail=0\n' "$_a" "$(now_ts)" "$_n" > "$SCHED_STATE"
        chmod 0644 "$SCHED_STATE" 2>/dev/null
        sh "$MODDIR/evidence.sh" append sched_mode "mode=default ok=$_n" >/dev/null 2>&1
    takeover_sync "$_m"
        printf '{"ok":true,"mode":"default","mode_cn":"系统默认","applied":%s,"failed":0,"targets":{}}\n' "$_n"
        return 0
    fi
    set -- $(pct_of_mode "$_m")
    _p1=$1; _p2=$2; _p3=$3
    _ok=0; _fail=0; _blocked=0; _n=0; _targets=""
    for d in /sys/devices/system/cpu/cpufreq/policy*; do
        [ -d "$d" ] || continue
        _n=$((_n+1))
        case "$_n" in 1) _p=$_p1 ;; 2) _p=$_p2 ;; *) _p=$_p3 ;; esac
        _hw=0
        [ -r "$d/cpuinfo_max_freq" ] && read -r _hw < "$d/cpuinfo_max_freq"
        _hw=$(numz "$_hw")
        [ "$_hw" -le 0 ] && continue
        _t=$((_hw * _p / 100))
        _t=$(clamp_to_avail "$d" "$_t")
        _nm=$(basename "$d")
        if [ "$(write_max "$d" "$_t")" = "ok" ]; then
            # 读回校验：被其它模块（如 hypercool 的 cpu_watch）压制时会小于目标
            _act=0
            [ -r "$d/scaling_max_freq" ] && read -r _act < "$d/scaling_max_freq" 2>/dev/null
            _act=$(numz "$_act")
            if [ "$_act" -lt "$_t" ]; then
                _blocked=$((_blocked+1))
                _targets="$_targets${_targets:+,}\"$_nm\":{\"want\":$_t,\"actual\":$_act,\"blocked\":true}"
            else
                _ok=$((_ok+1))
                _targets="$_targets${_targets:+,}\"$_nm\":{\"want\":$_t,\"actual\":$_act,\"blocked\":false}"
            fi
        else
            _fail=$((_fail+1))
        fi
    done
    _a=$(current_auto); [ -z "$_a" ] && _a=off
    printf 'mode=%s\nauto=%s\napplied_ts=%s\nok=%s\nfail=%s\n' "$_m" "$_a" "$(now_ts)" "$_ok" "$_fail" > "$SCHED_STATE"
    chmod 0644 "$SCHED_STATE" 2>/dev/null
    sh "$MODDIR/evidence.sh" append sched_mode "mode=$_m ok=$_ok fail=$_fail" >/dev/null 2>&1
    printf '{"ok":true,"mode":"%s","mode_cn":"%s","applied":%s,"failed":%s,"blocked":%s,"targets":{%s}}\n' \
        "$_m" "$(mode_cn "$_m")" "$_ok" "$_fail" "${_blocked:-0}" "$_targets"
}

cmd_mode() {
    _want=$1
    [ -z "$_want" ] && { echo '{"ok":false,"err":"usage"}'; return 1; }
    _a=$(current_auto); [ -z "$_a" ] && _a=off
    apply_mode "$_want" > /dev/null
    sed -i "s/^auto=.*/auto=$_a/" "$SCHED_STATE" 2>/dev/null
    printf '{"ok":true,"mode":"%s","mode_cn":"%s","auto":"%s"}\n' "$_want" "$(mode_cn "$_want")" "$_a"
}

cmd_auto() {
    _v=$1
    case "$_v" in on|off) ;; *) echo '{"ok":false,"err":"usage"}'; return 1 ;; esac
    _m=$(current_mode); [ -z "$_m" ] && _m=daily
    cat > "$SCHED_STATE" << EOF
mode=$_m
auto=$_v
applied_ts=$(now_ts)
ok=0
fail=0
EOF
    chmod 0644 "$SCHED_STATE" 2>/dev/null
    sh "$MODDIR/evidence.sh" append sched_auto "$_v" >/dev/null 2>&1
    printf '{"ok":true,"auto":"%s","mode":"%s"}\n' "$_v" "$_m"
}

cmd_map() {
    _p=$1; _m=$2
    [ -z "$_p" ] || [ -z "$_m" ] && { echo '{"ok":false,"err":"usage"}'; return 1; }
    case "$_m" in daily|game|turbo|reading) ;; *) echo '{"ok":false,"err":"bad_mode"}'; return 1 ;; esac
    grep -v "^$_p=" "$MAP_FILE" > "$MAP_FILE.tmp" 2>/dev/null
    printf '%s=%s\n' "$_p" "$_m" >> "$MAP_FILE.tmp"
    mv -f "$MAP_FILE.tmp" "$MAP_FILE" 2>/dev/null
    printf '{"ok":true,"pkg":"%s","mode":"%s"}\n' "$_p" "$_m"
}

cmd_map_del() {
    _p=$1
    [ -z "$_p" ] && { echo '{"ok":false,"err":"usage"}'; return 1; }
    grep -v "^$_p=" "$MAP_FILE" > "$MAP_FILE.tmp" 2>/dev/null
    mv -f "$MAP_FILE.tmp" "$MAP_FILE" 2>/dev/null
    printf '{"ok":true,"deleted":"%s"}\n' "$_p"
}

cmd_map_list() {
    _first=1
    printf '['
    while IFS='=' read -r p m; do
        [ -z "$p" ] && continue
        [ "$_first" = "1" ] || printf ','
        _first=0
        printf '{"pkg":"%s","mode":"%s"}' "$p" "$m"
    done < "$MAP_FILE"
    printf ']'
}

# ---------------- 场景 tick（守护周期调用） ----------------
cmd_tick() {
    _auto=$(current_auto)
    [ "$_auto" = "on" ] || { echo '{"ok":true,"skipped":"auto_off"}'; return 0; }
    _fg=$(foreground_pkg)
    [ -z "$_fg" ] && { echo '{"ok":true,"skipped":"no_fg"}'; return 0; }
    _target=$(map_of "$_fg")
    if [ -z "$_target" ]; then
        case "$_fg" in
            *tmgp*|*mihoyo*|*Phigros*|*netease.dwrg*|*.games.*|*supercell*|*riot*|*taptap*) _target=game ;;
            *music*|*kindle*|*reader*|*book*|*news*) _target=reading ;;
            *) _target=daily ;;
        esac
    fi
    _cur=$(current_mode); [ -z "$_cur" ] && _cur=default
    if [ "$_target" = "$_cur" ]; then
        rm -f "$MY_DATA/.scene_pending" 2>/dev/null
        echo "{\"ok\":true,\"fg\":\"$(json_esc "$_fg")\",\"mode\":\"$_cur\",\"action\":\"keep\"}"
        return 0
    fi
    _pend=$MY_DATA/.scene_pending
    _prev=""
    [ -f "$_pend" ] && read -r _prev < "$_pend" 2>/dev/null
    if [ "$_prev" != "$_target" ]; then
        printf '%s' "$_target" > "$_pend"
        printf '{"ok":true,"fg":"%s","mode":"%s","target":"%s","action":"pend"}\n' \
            "$(json_esc "$_fg")" "$_cur" "$_target"
        return 0
    fi
    rm -f "$_pend" 2>/dev/null
    apply_mode "$_target" > /dev/null
    sed -i "s/^auto=.*/auto=on/" "$SCHED_STATE" 2>/dev/null
    printf '{"ts":%s,"fg":"%s","from":"%s","to":"%s"}\n' "$(now_ts)" "$(json_esc "$_fg")" "$_cur" "$_target" >> "$SCENE_LOG" 2>/dev/null
    printf '{"ok":true,"fg":"%s","from":"%s","mode":"%s","action":"switch"}\n' \
        "$(json_esc "$_fg")" "$_cur" "$_target"
}

# ---------------- GPU（kgsl） ----------------
KGSL=/sys/class/kgsl/kgsl-3d0
GPU_FREQ_TABLE=$MY_DATA/gpu.conf

gpu_json() {
    _avail=""
    [ -r "$KGSL/gpu_available_frequencies" ] && read -r _avail < "$KGSL/gpu_available_frequencies" 2>/dev/null
    _min=0; _max=0; _cur=0; _gov=""; _busy=0; _model=""
    [ -r "$KGSL/devfreq/min_freq" ] && read -r _min < "$KGSL/devfreq/min_freq" 2>/dev/null
    [ -r "$KGSL/devfreq/max_freq" ] && read -r _max < "$KGSL/devfreq/max_freq" 2>/dev/null
    [ -r "$KGSL/devfreq/cur_freq" ] && read -r _cur < "$KGSL/devfreq/cur_freq" 2>/dev/null
    [ -r "$KGSL/devfreq/governor" ] && read -r _gov < "$KGSL/devfreq/governor" 2>/dev/null
    [ -r "$KGSL/gpu_busy_percentage" ] && read -r _busy < "$KGSL/gpu_busy_percentage" 2>/dev/null
    [ -r "$KGSL/gpu_model" ] && read -r _model < "$KGSL/gpu_model" 2>/dev/null
    _busy=$(printf '%s' "$_busy" | tr -dc '0-9')
    printf '{"model":"%s","governor":"%s","cur_mhz":%s,"min_mhz":%s,"max_mhz":%s,"busy_pm":%s,"avail":"%s"}' \
        "$(json_esc "$_model")" "$(json_esc "$_gov")" \
        "$(( $(numz "$_cur") / 1000000 ))" "$(( $(numz "$_min") / 1000000 ))" "$(( $(numz "$_max") / 1000000 ))" \
        "$(numz "$_busy")" "$(json_esc "$_avail")"
}

gpu_write() {  # $1 min|max  $2 mhz
    _k=$1; _mhz=$2
    _f=$KGSL/devfreq/${_k}_freq
    [ -e "$_f" ] || { echo '{"ok":false,"err":"no_node"}'; return 1; }
    chmod 0644 "$_f" 2>/dev/null
    if printf '%s' "$((_mhz * 1000000))" > "$_f" 2>/dev/null; then
        _act=0; read -r _act < "$_f" 2>/dev/null
        printf '{"ok":true,"%s_mhz":%s,"actual_mhz":%s}\n' "$_k" "$_mhz" "$(( $(numz "$_act") / 1000000 ))"
        sh "$MODDIR/evidence.sh" append gpu_set "${_k}=${_mhz}" >/dev/null 2>&1
    else
        echo '{"ok":false,"err":"write_failed"}'
    fi
}

cmd_gpu() {
    case "$1" in
        set)
            _k=$2; _mhz=$3
            [ -z "$_k" ] || [ -z "$_mhz" ] && { echo '{"ok":false,"err":"usage"}'; return 1; }
            case "$_k" in min|max) ;; *) echo '{"ok":false,"err":"bad_key"}'; return 1 ;; esac
            gpu_write "$_k" "$_mhz" ;;
        mode)
            # powersave 315-608 / balance 315-738 / performance 443-840 / fast 540-840
            case "$2" in
                powersave)   _a=315; _b=608 ;;
                balance)     _a=315; _b=738 ;;
                performance) _a=443; _b=840 ;;
                fast)        _a=540; _b=840 ;;
                *) echo '{"ok":false,"err":"bad_mode"}'; return 1 ;;
            esac
            gpu_write max "$_b" >/dev/null
            gpu_write min "$_a" >/dev/null
            printf '{"ok":true,"mode":"%s","min_mhz":%s,"max_mhz":%s}\n' "$2" "$_a" "$_b" ;;
        *)  gpu_json ;;
    esac
}

# ---------------- 手动控制 ----------------
cmd_set() {
    _pol=$1; _khz=$2
    [ -z "$_pol" ] || [ -z "$_khz" ] && { echo '{"ok":false,"err":"usage"}'; return 1; }
    _d=/sys/devices/system/cpu/cpufreq/$_pol
    [ -d "$_d" ] || _d=$_pol
    [ -d "$_d" ] || { echo '{"ok":false,"err":"no_policy"}'; return 1; }
    _v=$(clamp_to_avail "$_d" "$_khz")
    if [ "$(write_max "$_d" "$_v")" = "ok" ]; then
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
        echo '{"ok":false,"err":"write_failed"}'
    fi
}

cmd_custom() {  # $1=p0 $2=p4 $3=p7  写入自定义百分比
    _c0=${1:-100}; _c4=${2:-58}; _c7=${3:-60}
    _ok=0; _i=0
    for d in /sys/devices/system/cpu/cpufreq/policy*; do
        [ -d "$d" ] || continue
        _i=$((_i + 1))
        case "$_i" in
            1) _p=$_c0 ;;
            2) _p=$_c4 ;;
            *) _p=$_c7 ;;
        esac
        _hw=$(numz "$(cat "$d/cpuinfo_max_freq" 2>/dev/null)")
        [ "$_hw" -le 0 ] && continue
        _t=$(( _hw * _p / 100 ))
        _v=$(sh "$MODDIR/sched.sh" set "$(basename "$d")" "$_t" 2>/dev/null)
        case "$_v" in *'"ok":true'*) _ok=$((_ok + 1)) ;; esac
    done
    _a=$(current_auto); [ -z "$_a" ] && _a=off
    printf 'mode=custom\nauto=%s\npct=%s/%s/%s\napplied_ts=%s\n' "$_a" "$_c0" "$_c4" "$_c7" "$(now_ts)" > "$SCHED_STATE"
    printf '{"ok":true,"mode":"custom","pct":[%s,%s,%s],"applied":%s}\n' "$_c0" "$_c4" "$_c7" "$_ok"
}

cmd_reading() {
    # 阅读档：小核 70%、中核 45%、大核 40%（熄屏/听歌/看小说够用）
    _ok=0; _i=0
    for d in /sys/devices/system/cpu/cpufreq/policy*; do
        [ -d "$d" ] || continue
        _i=$((_i + 1))
        case "$_i" in 1) _p=70 ;; 2) _p=45 ;; *) _p=40 ;; esac
        _hw=$(numz "$(cat "$d/cpuinfo_max_freq" 2>/dev/null)")
        [ "$_hw" -le 0 ] && continue
        _t=$(( _hw * _p / 100 ))
        _v=$(sh "$MODDIR/sched.sh" set "$(basename "$d")" "$_t" 2>/dev/null)
        case "$_v" in *'"ok":true'*) _ok=$((_ok + 1)) ;; esac
    done
    _a=$(current_auto); [ -z "$_a" ] && _a=off
    printf 'mode=reading\nauto=%s\npct=70/45/40\napplied_ts=%s\n' "$_a" "$(now_ts)" > "$SCHED_STATE"
    sh "$MODDIR/evidence.sh" append sched_mode "mode=reading ok=$_ok" >/dev/null 2>&1
    printf '{"ok":true,"mode":"reading","mode_cn":"阅读省电","applied":%s}\n' "$_ok"
    takeover_sync reading
}

# ---------------- 强行接管调度 ----------------
# 开启后：模块会在每次采样周期检查各簇 scaling_max_freq，
# 一旦被温控/第三方模块改写，就按当前档位目标重写回去。
# 同时可选解除 thermal 限频器（由 thermal.sh takeover 负责）。
TAKEOVER_FILE=$MY_DATA/takeover.conf

# 切档后同步接管记录里的 mode，否则 maintain 会一直维持旧档位
takeover_sync() {  # $1 = 新模式
    [ -f "$MY_DATA/takeover.conf" ] || return 0
    [ -z "$1" ] && return 0
    _cur=$(sed -n 's/^mode=//p' "$MY_DATA/takeover.conf" 2>/dev/null | tail -1)
    [ "$_cur" = "$1" ] && return 0
    sed -i "s/^mode=.*/mode=$1/" "$MY_DATA/takeover.conf" 2>/dev/null \
        || printf 'enabled=1\nmode=%s\nsince=%s\nfixed=0\n' "$1" "$(now_ts)" > "$MY_DATA/takeover.conf"
    return 0
}

cmd_takeover() {
    case "$1" in
        on)
            _mode=$(sed -n 's/^mode=//p' "$SCHED_STATE" 2>/dev/null | tail -1)
            [ -z "$_mode" ] && _mode=daily
            printf 'enabled=1\nmode=%s\nsince=%s\nfixed=0\n' \
                "$_mode" "$(now_ts)" > "$TAKEOVER_FILE"
            chmod 0644 "$TAKEOVER_FILE" 2>/dev/null
            # 同步开启温控解除（否则写着也被压）
            sh "$MODDIR/thermal.sh" takeover on >/dev/null 2>&1
            sh "$MODDIR/evidence.sh" append takeover_on "mode=$_mode" >/dev/null 2>&1
            printf '{"ok":true,"takeover":true,"mode":"%s"}\n' "$_mode"
            ;;
        off)
            rm -f "$TAKEOVER_FILE" 2>/dev/null
            sh "$MODDIR/thermal.sh" takeover off >/dev/null 2>&1
            sh "$MODDIR/evidence.sh" append takeover_off "" >/dev/null 2>&1
            echo '{"ok":true,"takeover":false}'
            ;;
        status)
            if [ -f "$TAKEOVER_FILE" ]; then
                _m=$(sed -n 's/^mode=//p' "$TAKEOVER_FILE" 2>/dev/null | tail -1)
                _s=$(sed -n 's/^since=//p' "$TAKEOVER_FILE" 2>/dev/null | tail -1)
                _f=$(sed -n 's/^fixed=//p' "$TAKEOVER_FILE" 2>/dev/null | tail -1)
                printf '{"ok":true,"takeover":true,"mode":"%s","since":%s,"fixed":%s}\n' \
                    "${_m:-daily}" "${_s:-0}" "${_f:-0}"
            else
                echo '{"ok":true,"takeover":false}'
            fi
            ;;
        maintain)
            # 守护周期调用：把被改写的频率上限改回来
            [ -f "$TAKEOVER_FILE" ] || { echo '{"ok":true,"maintain":false}'; return 0; }
            _mode=$(sed -n 's/^mode=//p' "$TAKEOVER_FILE" 2>/dev/null | tail -1)
            [ -z "$_mode" ] && _mode=daily
            set -- $(pct_of_mode "$_mode")
            _p1=$1; _p2=$2; _p3=$3
            _fixed=0; _i=0; _detail=""
            for d in /sys/devices/system/cpu/cpufreq/policy*; do
                [ -d "$d" ] || continue
                _i=$((_i + 1))
                case "$_i" in
                    1) _p=$_p1 ;;
                    2) _p=$_p2 ;;
                    *) _p=$_p3 ;;
                esac
                _hw=$(numz "$(cat "$d/cpuinfo_max_freq" 2>/dev/null)")
                [ "$_hw" -le 0 ] && continue
                _want=$(clamp_to_avail "$d" "$(( _hw * _p / 100 ))")
                [ "$_want" -le 0 ] && continue
                _cur=$(numz "$(cat "$d/scaling_max_freq" 2>/dev/null)")
                # 与目标偏差超过 2% 就重写
                _bad=$(awk -v c="$_cur" -v w="$_want" 'BEGIN{
                    if (w <= 0) { print 0; exit }
                    d = c - w; if (d < 0) d = -d
                    print (d > w * 0.02) ? 1 : 0
                }')
                if [ "$_bad" = "1" ]; then
                    chmod 0644 "$d/scaling_max_freq" 2>/dev/null
                    printf '%s' "$_want" > "$d/scaling_max_freq" 2>/dev/null
                    _now=$(numz "$(cat "$d/scaling_max_freq" 2>/dev/null)")
                    _fixed=$((_fixed + 1))
                    _detail="$_detail $(basename "$d"):${_cur}->${_now}"
                fi
            done
            if [ "$_fixed" -gt 0 ]; then
                _prev=$(sed -n 's/^fixed=//p' "$TAKEOVER_FILE" 2>/dev/null | tail -1)
                _tot=$(( ${_prev:-0} + _fixed ))
                sed -i "s/^fixed=.*/fixed=$_tot/" "$TAKEOVER_FILE" 2>/dev/null \
                    || printf 'enabled=1\nmode=%s\nsince=%s\nfixed=%s\n' \
                        "$_mode" "$(now_ts)" "$_tot" > "$TAKEOVER_FILE"
                sh "$MODDIR/evidence.sh" append takeover_fix "n=$_fixed$_detail" >/dev/null 2>&1
            fi
            printf '{"ok":true,"maintain":true,"mode":"%s","fixed":%s}\n' "$_mode" "$_fixed"
            ;;
        *)
            cmd_takeover status
            ;;
    esac
}

cmd_reset() {
    _n=0
    for d in /sys/devices/system/cpu/cpufreq/policy*; do
        [ -d "$d" ] || continue
        _hw=0
        [ -r "$d/cpuinfo_max_freq" ] && read -r _hw < "$d/cpuinfo_max_freq"
        _hw=$(numz "$_hw")
        [ "$_hw" -le 0 ] && continue
        _v=$(clamp_to_avail "$d" "$_hw")
        [ "$(write_max "$d" "$_v")" = "ok" ] && _n=$((_n+1))
    done
    _a=$(current_auto); [ -z "$_a" ] && _a=off
    cat > "$SCHED_STATE" << EOF
mode=default
auto=$_a
applied_ts=$(now_ts)
ok=$_n
fail=0
EOF
    chmod 0644 "$SCHED_STATE" 2>/dev/null
    sh "$MODDIR/evidence.sh" append sched_reset "restored=$_n" >/dev/null 2>&1
    printf '{"ok":true,"restored":%s}\n' "$_n"
}

case "$1" in
    status)   cmd_status ;;
    presets)  cmd_presets ;;
    mode)     shift; cmd_mode "$1" ;;
    auto)     shift; cmd_auto "$1" ;;
    map)      shift; cmd_map "$1" "$2" ;;
    map-del)  shift; cmd_map_del "$1" ;;
    map-list) cmd_map_list ;;
    tick)     cmd_tick ;;
    set)      shift; cmd_set "$1" "$2" ;;
    gov)      shift; cmd_gov "$1" "$2" ;;
    gpu)      shift; cmd_gpu "$@" ;;
    takeover) shift; cmd_takeover "$1" ;;
    reset)    cmd_reset ;;
    custom)   shift; cmd_custom "$1" "$2" "$3" ;;
    reading)  cmd_reading ;;
        *)        cmd_status ;;
esac
