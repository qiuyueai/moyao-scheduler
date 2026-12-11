#!/system/bin/sh
# 濹瑶调度 · 白名单调优执行器（AI 只会输出动作行，真正落地由本脚本把关）
# 动作文件格式（TSV）：id <TAB> kind <TAB> args <TAB> risk <TAB> why
# 用法：
#   tune.sh apply <file>      执行动作文件（自动快照）
#   tune.sh revert            回滚最近一次 apply
#   tune.sh probe             探测可调项（JSON）
#   tune.sh actions           列出支持的动作类型（JSON）
MODDIR=${0%/*}
. "$MODDIR/common.sh"
ensure_dirs

SNAP=$MY_TUNE/last_apply.snap
LAST=$MY_TUNE/last_apply.json
RISK_LIMIT=$(cfg_get AI_ALLOW_RISK low)

risk_rank() { case "$1" in low) echo 1 ;; mid) echo 2 ;; high) echo 3 ;; *) echo 9 ;; esac; }
risk_allowed() { [ "$(risk_rank "$1")" -le "$(risk_rank "$RISK_LIMIT")" ] && echo 1 || echo 0; }

snap_add() {  # path value
    [ "$(cfg_get TUNE_SNAPSHOT 1)" = "1" ] || return 0
    printf '%s\t%s\n' "$1" "$2" >> "$SNAP"
}

write_node() {  # path value
    _p=$1; _v=$2
    [ -e "$_p" ] || { echo "no:$_p"; return 1; }
    _old=$(cat "$_p" 2>/dev/null | tr -d '\r\n')
    snap_add "$_p" "$_old"
    chmod 0644 "$_p" 2>/dev/null
    if echo "$_v" > "$_p" 2>/dev/null; then
        echo "ok:$_p=$_v"
        return 0
    fi
    echo "fail:$_p"
    return 1
}

clamp_freq() {  # policy_dir target
    _d=$1; _t=$2
    _av=$(cat "$_d/scaling_available_frequencies" 2>/dev/null)
    [ -z "$_av" ] && { echo "$_t"; return; }
    _best=""
    for _f in $_av; do
        [ "$_f" -le "$_t" ] 2>/dev/null || continue
        if [ -z "$_best" ] || [ "$_f" -gt "$_best" ]; then _best=$_f; fi
    done
    [ -z "$_best" ] && _best=$(echo "$_av" | tr ' ' '\n' | sort -n | head -n1)
    echo "$_best"
}

do_action() {  # kind args
    _kind=$1; _args=$2
    case "$_kind" in
        maxfreq)
            set -- $_args; _pol=$1; _val=$2
            _d=/sys/devices/system/cpu/cpufreq/$_pol
            [ -d "$_d" ] || _d=$_pol
            _f=$(clamp_freq "$_d" "$_val")
            write_node "$_d/scaling_max_freq" "$_f" ;;
        minfreq)
            set -- $_args; _pol=$1; _val=$2
            _d=/sys/devices/system/cpu/cpufreq/$_pol
            [ -d "$_d" ] || _d=$_pol
            write_node "$_d/scaling_min_freq" "$_val" ;;
        gov)
            set -- $_args; _pol=$1; _g=$2
            _d=/sys/devices/system/cpu/cpufreq/$_pol
            [ -d "$_d" ] || _d=$_pol
            write_node "$_d/scaling_governor" "$_g" ;;
        uclamp_min)
            if [ -w /proc/sys/kernel/sched_util_clamp_min ]; then
                write_node /proc/sys/kernel/sched_util_clamp_min "$_args"
            else
                write_node /dev/cpuctl/top-app/cpu.uclamp.min "$_args"
            fi ;;
        uclamp_max)
            if [ -w /proc/sys/kernel/sched_util_clamp_max ]; then
                write_node /proc/sys/kernel/sched_util_clamp_max "$_args"
            else
                write_node /dev/cpuctl/top-app/cpu.uclamp.max "$_args"
            fi ;;
        cpuset)
            set -- $_args; _cg=$1; _cpus=$2
            write_node "/dev/cpuset/$_cg/cpus" "$_cpus" ;;
        standby)
            set -- $_args; _pkg=$1; _bucket=$2
            case "$_bucket" in
                active|working_set|frequent|rare|restricted) ;;
                *) echo "fail:bad_bucket"; return 1 ;;
            esac
            if cmd appops set "$_pkg" RUN_IN_BACKGROUND ignore 2>/dev/null; then
                am set-standby-bucket "$_pkg" "$_bucket" >/dev/null 2>&1
                echo "ok:standby=$_pkg,$_bucket"
            else
                echo "fail:standby"
            fi ;;
        appops)
            set -- $_args; _pkg=$1; _mode=$2
            cmd appops set "$_pkg" RUN_IN_BACKGROUND "$_mode" >/dev/null 2>&1 && echo "ok:appops" || echo "fail:appops" ;;
        dropcache)
            sync 2>/dev/null
            write_node /proc/sys/vm/drop_caches 3 ;;
        thermal)
            # 仅允许调 thermal message 的 sconfig（若存在），其余一律拒绝
            if [ -w /sys/class/thermal/thermal_message/sconfig ]; then
                write_node /sys/class/thermal/thermal_message/sconfig "$_args"
            else
                echo "fail:thermal_not_supported"
            fi ;;
        *)
            echo "fail:unknown_kind" ;;
    esac
}

cmd_probe() {
    printf '{"policies":['
    _first=1
    for d in /sys/devices/system/cpu/cpufreq/policy*; do
        [ -d "$d" ] || continue
        _p=$(basename "$d")
        _max=$(cat "$d/cpuinfo_max_freq" 2>/dev/null | tr -d '\r\n')
        _cur=$(cat "$d/scaling_cur_freq" 2>/dev/null | tr -d '\r\n')
        _gov=$(cat "$d/scaling_governor" 2>/dev/null | tr -d '\r\n')
        _av=$(cat "$d/scaling_available_frequencies" 2>/dev/null | tr -d '\r\n')
        _cpus=$(cat "$d/affected_cpus" 2>/dev/null | tr -d '\r\n')
        [ "$_first" = "1" ] || printf ','
        printf '{"name":"%s","max":%s,"cur":%s,"gov":"%s","cpus":"%s","avail":"%s"}' \
            "$_p" "$(num_or "$_max" 0)" "$(num_or "$_cur" 0)" "$(json_esc "$_gov")" \
            "$(json_esc "$_cpus")" "$(json_esc "$_av")"
        _first=0
    done
    printf '],"uclamp":{"min_node":"%s","max_node":"%s"},"cpuset":[' \
        "$( [ -w /proc/sys/kernel/sched_util_clamp_min ] && echo /proc/sys/kernel/sched_util_clamp_min || echo /dev/cpuctl/top-app/cpu.uclamp.min )" \
        "$( [ -w /proc/sys/kernel/sched_util_clamp_max ] && echo /proc/sys/kernel/sched_util_clamp_max || echo /dev/cpuctl/top-app/cpu.uclamp.max )"
    _first=1
    for cg in /dev/cpuset/*; do
        [ -d "$cg" ] || continue
        [ -f "$cg/cpus" ] || continue
        [ "$_first" = "1" ] || printf ','
        printf '{"name":"%s","cpus":"%s"}' "$(basename "$cg")" "$(cat "$cg/cpus" 2>/dev/null | tr -d '\r\n')"
        _first=0
    done
    printf ']}\n'
}

cmd_actions() {
    cat << 'EOF'
{"actions":[
 {"kind":"maxfreq","args":"policyN <kHz>","risk":"low","desc":"限制某簇最高频率（自动对齐可用频点）"},
 {"kind":"minfreq","args":"policyN <kHz>","risk":"low","desc":"抬升某簇最低频率"},
 {"kind":"gov","args":"policyN <governor>","risk":"mid","desc":"切换调速器"},
 {"kind":"uclamp_min","args":"<0-1024>","risk":"mid","desc":"提升 top-app 最低性能需求"},
 {"kind":"uclamp_max","args":"<0-1024>","risk":"mid","desc":"压低后台性能上限"},
 {"kind":"cpuset","args":"<group> <cpu-list>","risk":"mid","desc":"调整 cpuset 分组核集合"},
 {"kind":"standby","args":"<pkg> <bucket>","risk":"mid","desc":"设置应用待机桶"},
 {"kind":"appops","args":"<pkg> allow|ignore","risk":"mid","desc":"后台运行权限"},
 {"kind":"dropcache","args":"","risk":"low","desc":"丢弃页缓存"},
 {"kind":"thermal","args":"<sconfig>","risk":"high","desc":"温控配置（仅部分高通平台支持）"}
]}
EOF
}

cmd_apply() {
    _file=$1
    [ -f "$_file" ] || { echo '{"ok":false,"err":"no file"}'; return 1; }
    lock_acquire tune 20 || { echo '{"ok":false,"err":"busy"}'; return 1; }
    : > "$SNAP"
    : > "$LAST"

    _ok=""; _skip=""; _fail=""
    while IFS='	' read -r id kind args risk why; do
        [ -z "$id" ] && continue
        case "$id" in \#*) continue ;; esac
        [ -z "$risk" ] && risk=mid
        if [ "$(risk_allowed "$risk")" != "1" ]; then
            _skip="$_skip${_skip:+,}{\"id\":\"$(json_esc "$id")\",\"why\":\"risk_$risk\"}"
            continue
        fi
        _res=$(do_action "$kind" "$args" 2>&1)
        case "$_res" in
            ok:*)
                _ok="$_ok${_ok:+,}{\"id\":\"$(json_esc "$id")\",\"kind\":\"$kind\",\"res\":\"$(json_esc "$_res")\"}" ;;
            *)
                _fail="$_fail${_fail:+,}{\"id\":\"$(json_esc "$id")\",\"kind\":\"$kind\",\"res\":\"$(json_esc "$_res")\"}" ;;
        esac
    done < "$_file"

    printf '{"ok":true,"applied":[%s],"skipped":[%s],"failed":[%s],"snapshot":"%s"}\n' \
        "$_ok" "$_skip" "$_fail" "$SNAP" | tee "$LAST"
    lock_release tune
    sh "$MODDIR/evidence.sh" append tune_apply "file=$(basename "$_file")" >/dev/null 2>&1
}

cmd_revert() {
    [ -f "$SNAP" ] || { echo '{"ok":false,"err":"no snapshot"}'; return 1; }
    _n=0; _bad=0
    while IFS='	' read -r path val; do
        [ -z "$path" ] && continue
        [ -e "$path" ] || { _bad=$((_bad+1)); continue; }
        chmod 0644 "$path" 2>/dev/null
        if printf '%s' "$val" > "$path" 2>/dev/null; then _n=$((_n+1)); else _bad=$((_bad+1)); fi
    done < "$SNAP"
    mv -f "$SNAP" "$SNAP.reverted.$(date +%s)" 2>/dev/null
    echo "{\"ok\":true,\"restored\":$_n,\"failed\":$_bad}"
    sh "$MODDIR/evidence.sh" append tune_revert "restored=$_n failed=$_bad" >/dev/null 2>&1
}

cmd_write() {
    _b64=$1
    [ -z "$_b64" ] && { echo '{"ok":false,"err":"empty"}'; return 1; }
    _f=$MY_TUNE/webui_$(date +%Y%m%d_%H%M%S).tsv
    printf '%s' "$_b64" | base64 -d > "$_f" 2>/dev/null
    _n=$(grep -c . "$_f" 2>/dev/null)
    printf '{"ok":true,"file":"%s","lines":%s}\n' "$_f" "${_n:-0}"
}

case "$1" in
    write)   shift; cmd_write "$1" ;;
    apply)   shift; cmd_apply "$1" ;;
    revert)  cmd_revert ;;
    probe)   cmd_probe ;;
    actions) cmd_actions ;;
    *) echo "usage: tune.sh apply <file>|revert|probe|actions" ;;
esac
