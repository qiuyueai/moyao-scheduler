#!/system/bin/sh
# 濹瑶调度 · AI 夜间自动调试（温和调控）
#   autotune.sh enable|disable     开关
#   autotune.sh status             状态与上次结果
#   autotune.sh run [--force]      立即执行一次
#   autotune.sh tick               守护每轮调用：满足条件才触发（夜间/充电/未跑过）
#   autotune.sh suggest-freeze     AI 给出可冻结应用建议（不自动冻结）
MODDIR=${0%/*}
. "$MODDIR/common.sh"
ensure_dirs

CONF=$MY_DATA/autotune.conf
LOG=$MY_DATA/autotune.log
LAST=$MY_DATA/autotune_last.json
SUGG=$MY_DATA/freeze_suggest.json
[ -f "$CONF" ] || printf 'enabled=1\nwindow_start=22\nwindow_end=6\nmin_soc=60\nmax_step=5\n' > "$CONF"

get() { sed -n "s/^$1=//p" "$CONF" 2>/dev/null | tail -n1; }
setk() {
    grep -v "^$1=" "$CONF" > "$CONF.tmp" 2>/dev/null
    printf '%s=%s\n' "$1" "$2" >> "$CONF.tmp"
    mv -f "$CONF.tmp" "$CONF" 2>/dev/null
}

cmd_enable()  { setk enabled 1; echo '{"ok":true,"enabled":true}'; }
cmd_disable() { setk enabled 0; echo '{"ok":true,"enabled":false}'; }

cmd_status() {
    _en=$(get enabled); [ -z "$_en" ] && _en=1
    _ws=$(get window_start); _we=$(get window_end); _ms=$(get min_soc); _st=$(get max_step)
    _last=""
    [ -f "$LAST" ] && _last=$(cat "$LAST" 2>/dev/null)
    printf '{"ok":true,"enabled":%s,"window":"%s:00-%s:00","min_soc":%s,"max_step":%s,"last":%s}\n' \
        "$_en" "${_ws:-22}" "${_we:-6}" "${_ms:-60}" "${_st:-5}" "${_last:-null}"
}

# 是否满足夜间调试条件
should_run() {
    _en=$(get enabled); [ "$_en" = "1" ] || { echo '{"ok":true,"skip":"disabled"}'; return 0; }
    _h=$(date +%H | sed 's/^0//'); [ -z "$_h" ] && _h=0
    _ws=$(get window_start); _we=$(get window_end)
    _in=0
    if [ "$_ws" -gt "$_we" ]; then
        [ "$_h" -ge "$_ws" ] || [ "$_h" -lt "$_we" ] && _in=1
    else
        [ "$_h" -ge "$_ws" ] && [ "$_h" -lt "$_we" ] && _in=1
    fi
    [ "$_in" = "1" ] || { echo '{"ok":true,"skip":"not_night"}'; return 0; }
    # 充电中
    _dirs=$(batt_dirs); set -- $_dirs; _d=$1
    read -r _st < "$_d/status" 2>/dev/null
    case "$_st" in *Charging*|*Full*) ;; *) echo '{"ok":true,"skip":"not_charging"}'; return 0 ;; esac
    # 电量门槛
    _soc=$(numz "$(cat "$_d/capacity" 2>/dev/null)")
    _ms=$(get min_soc); [ -z "$_ms" ] && _ms=60
    [ "$_soc" -ge "$_ms" ] || { echo "{\"ok\":true,\"skip\":\"soc_low\",\"soc\":$_soc}"; return 0; }
    # 今晚跑过没有
    _today=$(date +%Y%m%d)
    _mark=$MY_DATA/.autotune_$_today
    [ -f "$_mark" ] && { echo '{"ok":true,"skip":"done_today"}'; return 0; }
    echo '{"ok":true,"go":true}'
}

# 温和应用：与当前档位比较，单簇变化不超过 max_step 个百分点，小核不动
apply_gentle() {  # $1=p0 $2=p4 $3=p7 $4=gpu_min $5=gpu_max
    _t0=$1; _t4=$2; _t7=$3; _gmin=$4; _gmax=$5
    _step=$(get max_step); [ -z "$_step" ] && _step=5

    # 当前百分比
    _cur=$(sed -n 's/^mode=//p' "$MY_DATA/sched.conf" 2>/dev/null | tail -n1)
    case "$_cur" in
        daily) set -- 100 58 60 ;;
        game)  set -- 100 87 81 ;;
        turbo) set -- 100 100 100 ;;
        *)     set -- 100 58 60 ;;
    esac
    _c0=$1; _c4=$2; _c7=$3

    # 小核永远不降
    [ "$_t0" -lt 100 ] && _t0=100
    # 限幅
    _d4=$(( _t4 - _c4 )); [ "$_d4" -gt "$_step" ] && _d4=$_step; [ "$_d4" -lt "-$_step" ] && _d4=$((-_step))
    _d7=$(( _t7 - _c7 )); [ "$_d7" -gt "$_step" ] && _d7=$_step; [ "$_d7" -lt "-$_step" ] && _d7=$((-_step))
    _n4=$(( _c4 + _d4 )); _n7=$(( _c7 + _d7 ))
    [ "$_n4" -lt 40 ] && _n4=40; [ "$_n4" -gt 100 ] && _n4=100
    [ "$_n7" -lt 40 ] && _n7=40; [ "$_n7" -gt 100 ] && _n7=100

    # 写入（逐簇）
    _i=0; _ok=0
    for d in /sys/devices/system/cpu/cpufreq/policy*; do
        [ -d "$d" ] || continue
        _i=$((_i + 1))
        # 第 1 簇（小核）固定 100%，永不降；第 2 簇中核；其余大核。
        # 之前这里有两层 case 叠加，第一层被第二层覆盖，导致小核被写成中核百分比
        # （_n4），实际违反了"小核永不降"的设计约束。
        case "$_i" in
            1) _p=100 ;;
            2) _p=$_n4 ;;
            *) _p=$_n7 ;;
        esac
        _hw=$(numz "$(cat "$d/cpuinfo_max_freq" 2>/dev/null)")
        [ "$_hw" -le 0 ] && continue
        _t=$(( _hw * _p / 100 ))
        _v=$(sh "$MODDIR/sched.sh" set "$(basename "$d")" "$_t" 2>/dev/null)
        case "$_v" in *'"ok":true'*) _ok=$((_ok + 1)) ;; esac
    done

    # GPU
    if [ -n "$_gmin" ] && [ "$_gmin" -ge 315 ] && [ "$_gmin" -le 540 ]; then
        sh "$MODDIR/sched.sh" gpu set min "$_gmin" >/dev/null 2>&1
    fi
    if [ -n "$_gmax" ] && [ "$_gmax" -ge 540 ] && [ "$_gmax" -le 840 ]; then
        sh "$MODDIR/sched.sh" gpu set max "$_gmax" >/dev/null 2>&1
    fi

    # JANK_GUARD：采样一次掉帧率，>5% 则回退 5%（负反馈闭环）
    _jk=$(sh "$MODDIR/jank.sh" sample 2>/dev/null)
    _jpct=$(printf '%s' "$_jk" | sed -n 's/.*"jank_pct":\([0-9.]*\).*/\1/p')
    _jact=""
    if [ -n "$_jpct" ]; then
        _jint=$(printf '%s' "$_jpct" | cut -d. -f1)
        if [ "${_jint:-0}" -gt 5 ] 2>/dev/null; then
            _bk4=$((_n4 + _step)); [ "$_bk4" -gt 100 ] && _bk4=100
            _bk7=$((_n7 + _step)); [ "$_bk7" -gt 100 ] && _bk7=100
            _i2=0
            for d in /sys/devices/system/cpu/cpufreq/policy*; do
                [ -d "$d" ] || continue
                _i2=$((_i2 + 1))
                case "$_i2" in 1) _p=$_bk4 ;; 2) _p=$_bk4 ;; *) _p=$_bk7 ;; esac
                _hw=$(numz "$(cat "$d/cpuinfo_max_freq" 2>/dev/null)")
                [ "$_hw" -le 0 ] && continue
                sh "$MODDIR/sched.sh" set "$(basename "$d")" "$(( _hw * _p / 100 ))" >/dev/null 2>&1
            done
            _n4=$_bk4; _n7=$_bk7
            _jact="rollback"
            sh "$MODDIR/evidence.sh" append jank_rollback "pct=$_jpct -> $(_n4)/$(_n7)" >/dev/null 2>&1
        else
            _jact="ok"
        fi
    fi

    printf '{"applied":%s,"pct":{"policy0":100,"policy4":%s,"policy7":%s},"from":{"policy4":%s,"policy7":%s},"step":%s,"gpu":[%s,%s],"jank_pct":"%s","jank_action":"%s"}' \
        "$_ok" "$_n4" "$_n7" "$_c4" "$_c7" "$_step" "${_gmin:-0}" "${_gmax:-0}" "${_jpct:-}" "${_jact}"
}

cmd_run() {
    _force=$1
    if [ "$_force" != "--force" ]; then
        _chk=$(should_run)
        case "$_chk" in
            *'"go":true'*) ;;
            *) echo "$_chk"; return 0 ;;
        esac
    fi

    _t0=$(now_ts)
    # 1) 采集当天画像
    _learn=$(sh "$MODDIR/profile.sh" learn 2>/dev/null | head -c 200)
    # 2) 本地建议
    _prop=$(sh "$MODDIR/profile.sh" propose 2>/dev/null)
    _p4=$(printf '%s' "$_prop" | sed -n 's/.*"policy4":\([0-9]*\).*/\1/p')
    _p7=$(printf '%s' "$_prop" | sed -n 's/.*"policy7":\([0-9]*\).*/\1/p')
    _gmin=$(printf '%s' "$_prop" | sed -n 's/.*"min_mhz":\([0-9]*\).*/\1/p')
    _gmax=$(printf '%s' "$_prop" | sed -n 's/.*"max_mhz":\([0-9]*\).*/\1/p')
    _src="local"
    _reason=$(printf '%s' "$_prop" | sed -n 's/.*"reason":"\([^"]*\)".*/\1/p')

    # 3) 有 AI 则用 AI 的建议（更综合）
    if [ -s "$MY_DATA/ai.key" ]; then
        _ai=$(sh "$MODDIR/profile.sh" ai 2>/dev/null)
        case "$_ai" in
            *'"ok":true'*)
                _ap4=$(printf '%s' "$_ai" | sed -n 's/.*"policy4":\([0-9]*\).*/\1/p')
                _ap7=$(printf '%s' "$_ai" | sed -n 's/.*"policy7":\([0-9]*\).*/\1/p')
                _agmin=$(printf '%s' "$_ai" | sed -n 's/.*"min_mhz":\([0-9]*\).*/\1/p')
                _agmax=$(printf '%s' "$_ai" | sed -n 's/.*"max_mhz":\([0-9]*\).*/\1/p')
                [ -n "$_ap4" ] && _p4=$_ap4
                [ -n "$_ap7" ] && _p7=$_ap7
                [ -n "$_agmin" ] && _gmin=$_agmin
                [ -n "$_agmax" ] && _gmax=$_agmax
                _src="ai"
                _reason=$(printf '%s' "$_ai" | sed -n 's/.*"reason":"\([^"]*\)".*/\1/p')
                ;;
        esac
    fi

    # 4) 温和应用
    _apply=$(apply_gentle 100 "${_p4:-60}" "${_p7:-60}" "${_gmin:-315}" "${_gmax:-840}")

    # 5) 记录
    printf '{"ts":%s,"source":"%s","reason":"%s","learn":"%s","apply":%s}\n' \
        "$_t0" "$_src" "$(json_esc "$_reason")" "$(json_esc "$_learn")" "$_apply" > "$LAST" 2>/dev/null
    printf '[%s] autotune src=%s p4=%s p7=%s gpu=%s-%s\n' "$(date '+%F %T')" "$_src" "${_p4:-}" "${_p7:-}" "${_gmin:-}" "${_gmax:-}" >> "$LOG" 2>/dev/null
    date +%Y%m%d > "$MY_DATA/.autotune_$(date +%Y%m%d)" 2>/dev/null
    sh "$MODDIR/evidence.sh" append autotune "src=$_src p4=${_p4:-} p7=${_p7:-}" >/dev/null 2>&1
    cat "$LAST"
}

cmd_tick() {
    _chk=$(should_run)
    case "$_chk" in
        *'"go":true'*) cmd_run ;;
        *) echo "$_chk" ;;
    esac
}

# AI 给出可冻结应用建议（不自动执行）
cmd_suggest() {
    if [ ! -s "$MY_DATA/ai.key" ]; then
        echo '{"ok":false,"err":"no_api_key"}'
        return 1
    fi
    _apps=$(sh "$MODDIR/apps.sh" list 2>/dev/null | head -c 5000)
    _cloud=$(sh "$MODDIR/apps.sh" cloud 2>/dev/null | head -c 1500)
    _ctx=$MY_DATA/.freeze_ctx.txt
    {
        echo "设备：$(device_name)  SoC: $(soc_family)"
        echo "已安装应用（含分类/冻结状态）："
        echo "$_apps"
        echo "系统云控候选："
        echo "$_cloud"
    } > "$_ctx" 2>/dev/null
    _sys='你是安卓省电专家。基于给定应用列表，挑出建议冻结的应用（仅建议，不会自动执行）。
只输出一行 JSON 数组，最多 10 项：
[{"pkg":"包名","name":"中文名","risk":"low|mid","why":"一句话理由"}]
原则：只挑后台常驻/广告/遥测/长期不用的应用；绝不包括微信/QQ/支付宝/银行/输入法/桌面/系统UI/GMS 等必需应用。'
    _user=$(head -c 4000 "$_ctx" 2>/dev/null)
    _prompt=$(printf '%s\n\n=== 应用列表 ===\n%s' "$_sys" "$_user")
    _body=$MY_DATA/.ai_body.json
    _out=$MY_DATA/.ai_resp.json
    json_body "$_prompt" > "$_body" 2>/dev/null
    sh "$MODDIR/ai.sh" analyze-freeze "$_ctx" 2>/dev/null > "$SUGG" || true
    if [ -s "$SUGG" ]; then cat "$SUGG"; else echo '{"ok":false,"err":"suggest_failed"}'; fi
}

case "$1" in
    enable)   cmd_enable ;;
    disable)  cmd_disable ;;
    status)   cmd_status ;;
    run)      shift; cmd_run "$1" ;;
    tick)     cmd_tick ;;
    suggest-freeze) cmd_suggest ;;
    *)        cmd_status ;;
esac
