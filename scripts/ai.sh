#!/system/bin/sh
# 濹瑶调度 · AI 日志/能耗分析与调优建议
# 设计：AI 只输出“行式协议”，不输出 JSON（避免 shell 解析脆弱）
#   SUMMARY: 一句话结论
#   FINDING: 发现（可多条）
#   ACTION: id|kind|args|risk|why    ← 经 tune.sh 白名单执行
#   SCHEDULE: 场景|建议档位|参数      ← 仅展示
# 用法：
#   ai.sh prompt [focus]        打印将发送的 prompt（WebUI 复用）
#   ai.sh analyze [focus]       调用云端分析
#   ai.sh test                  连通性测试
#   ai.sh key set <key>|clear|status
#   ai.sh history [n]
MODDIR=${0%/*}
. "$MODDIR/common.sh"
ensure_dirs

AI_KEY_FILE=$(cfg_get AI_KEY_FILE "$MY_DATA/ai.key")
AI_HIST=$MY_DATA/ai_history.jsonl

build_context() {
    _focus=$1
    _dev=$(cat "$MY_DATA/device.prop" 2>/dev/null | tr '\n' ' ')
    _st=$(cat "$MY_DATA/state" 2>/dev/null | tr '\n' ' ')
    _cal=$(sh "$MODDIR/calibrate.sh" status 2>/dev/null)
    _rounds=$(sh "$MODDIR/calibrate.sh" rounds 2>/dev/null | tr -d '\n' | cut -c1-1200)
    _last_hour=$(ls -1t "$MY_HOURLY"/*.json 2>/dev/null | head -n1)
    _hour=$(cat "$_last_hour" 2>/dev/null | tr -d '\n')
    _day=$(cat "$MY_DAILY/$(date +%Y%m%d).json" 2>/dev/null | tr -d '\n')
    _ev=$(tail -n 40 "$MY_EVENTS"/*.log 2>/dev/null | tail -n 40 | tr '\n' ';')
    _probe=$(sh "$MODDIR/tune.sh" probe 2>/dev/null | cut -c1-1500)
    _grab=$(ls -1dt "$MY_LOGS"/[0-9]* 2>/dev/null | head -n1)
    _grab_sum=""
    [ -n "$_grab" ] && _grab_sum=$(sh "$MODDIR/loggrab.sh" analyze "$_grab" 2>/dev/null)
    cat << EOF
[设备] $_dev
[实时状态] $_st
[标定] $_cal
[标定轮次] $_rounds
[最近小时聚合] $_hour
[今日聚合] $_day
[最近事件] $_ev
[可调项] $_probe
[最近日志抓取分析] $_grab_sum
[用户关注] ${_focus:-整体功耗、待机、充电、衰减与调优}
EOF
}

build_prompt() {
    _focus=$1
    cat << 'EOF'
你是资深安卓功耗与电池系统工程师，专精高通骁龙平台（SM8750/SM8850）的电源管理、库仑计、
热管理、调度器（schedutil/uclamp/cpuset）与电池老化建模。基于下面的实测数据做诊断。

要求：
1) 只依据数据说话；数据不足时明确指出缺什么，不要编造。
2) 结论要可执行，动作必须落在允许的白名单里。
3) 严格按行输出，不要输出 markdown 表格/代码块，不要输出其它内容：
SUMMARY: <一句话结论>
FINDING: <一条发现，含数据依据>
ACTION: <id>|<kind>|<args>|<risk>|<why>
SCHEDULE: <场景:待机/视频/游戏/充电>|<建议档位>|<参数建议>

允许的 kind 与 args 格式（args 不得包含竖线）：
maxfreq    policyN <kHz>
minfreq    policyN <kHz>
gov        policyN <governor>
uclamp_min <0-1024>
uclamp_max <0-1024>
cpuset     <group> <cpu-list 如 0-7>
standby    <包名或 all> <active|working_set|frequent|rare|restricted>
appops     <包名> <allow|ignore>
dropcache  （空）
thermal    <sconfig 数值，仅部分平台支持>
risk 只能取 low/mid/high；优先 low，涉及频率/调度用 mid，温控与系统级改动用 high。
ACTION 最多 6 条，按收益从高到低排序。

=== 实测数据 ===
EOF
    build_context "$_focus"
}

json_body() {
    _p=$(printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | awk '{printf "%s\\n", $0}')
    _model=$(cfg_get AI_MODEL gpt-4o-mini)
    _mt=$(cfg_get AI_MAX_TOKENS 1400)
    printf '{"model":"%s","temperature":0.2,"max_tokens":%s,"messages":[{"role":"system","content":"你是严谨的安卓功耗工程师，只输出规定格式的行。"},{"role":"user","content":"%s"}]}' \
        "$_model" "$_mt" "$_p"
}

read_key() {
    [ -f "$AI_KEY_FILE" ] && cat "$AI_KEY_FILE" 2>/dev/null | tr -d '\r\n '
}

http_post() {
    _url=$1; _body=$2; _out=$3
    _to=$(cfg_get AI_TIMEOUT 90)
    _key=$(read_key)
    [ -z "$_key" ] && return 2
    if have curl; then
        curl -s -m "$_to" -H "Authorization: Bearer $_key" -H 'Content-Type: application/json' \
             --data-binary @"$_body" "$_url" > "$_out" 2>/dev/null
        return $?
    elif have wget; then
        wget -q -O "$_out" -T "$_to" \
             --header "Authorization: Bearer $_key" \
             --header "Content-Type: application/json" \
             --post-file="$_body" "$_url" 2>/dev/null
        return $?
    fi
    return 127
}

extract_content() {
    sed -n 's/.*"content"[[:space:]]*:[[:space:]]*"\(.*\)".*/\1/p' "$1" 2>/dev/null | head -n1 | \
        sed 's/\\n/\n/g; s/\\"/"/g; s/\\t/ /g'
}

cmd_prompt() { build_prompt "$1"; }

cmd_test() {
    _key=$(read_key)
    [ -z "$_key" ] && { echo '{"ok":false,"err":"no_key"}'; return 1; }
    _ep=$(cfg_get AI_ENDPOINT)
    _body=$MY_DATA/.ai_test.json
    _out=$MY_DATA/.ai_test.out
    printf '{"model":"%s","max_tokens":8,"messages":[{"role":"user","content":"ping"}]}' "$(cfg_get AI_MODEL gpt-4o-mini)" > "$_body"
    http_post "$_ep" "$_body" "$_out"
    _rc=$?
    rm -f "$_body"
    if [ "$_rc" = "0" ] && [ -s "$_out" ]; then
        if grep -q '"error"' "$_out" 2>/dev/null; then
            _err=$(head -c 200 "$_out" | tr -d '\n')
            printf '{"ok":false,"err":"%s"}\n' "$(json_esc "$_err")"
        else
            printf '{"ok":true,"endpoint":"%s"}\n' "$(json_esc "$_ep")"
        fi
    else
        printf '{"ok":false,"err":"http_%s"}\n' "$_rc"
    fi
    rm -f "$_out"
}

cmd_analyze() {
    _focus=$1
    _key=$(read_key)
    [ -z "$_key" ] && { echo '{"ok":false,"err":"no_key"}'; return 2; }
    _ep=$(cfg_get AI_ENDPOINT)
    _body=$MY_DATA/.ai_body.json
    _out=$MY_DATA/.ai_resp.json
    build_prompt "$_focus" > "$MY_DATA/.ai_prompt.txt"
    json_body "$(cat "$MY_DATA/.ai_prompt.txt")" > "$_body"

    http_post "$_ep" "$_body" "$_out"
    _rc=$?
    if [ "$_rc" != "0" ] || [ ! -s "$_out" ]; then
        printf '{"ok":false,"err":"http_%s","hint":"可在 WebUI 设置页用浏览器直连 fetch"}\n' "$_rc"
        rm -f "$_body" "$_out"
        return 3
    fi

    _content=$(extract_content "$_out")
    if [ -z "$_content" ]; then
        _err=$(head -c 300 "$_out" | tr -d '\n')
        printf '{"ok":false,"err":"no_content","raw":"%s"}\n' "$(json_esc "$_err")"
        rm -f "$_body" "$_out"
        return 4
    fi

    _summary=$(printf '%s\n' "$_content" | grep -m1 '^SUMMARY:' | sed 's/^SUMMARY:[[:space:]]*//')
    _find=$(printf '%s\n' "$_content" | grep '^FINDING:' | sed 's/^FINDING:[[:space:]]*//' | head -n 8)
    _sched=$(printf '%s\n' "$_content" | grep '^SCHEDULE:' | sed 's/^SCHEDULE:[[:space:]]*//' | head -n 8)
    _acts=$(printf '%s\n' "$_content" | grep '^ACTION:' | sed 's/^ACTION:[[:space:]]*//' | head -n 8)

    _afile=$MY_TUNE/actions_$(date +%Y%m%d_%H%M%S).tsv
    : > "$_afile"
    if [ -n "$_acts" ]; then
        printf '%s\n' "$_acts" | awk -F'|' 'NF>=4 { printf "a%d\t%s\t%s\t%s\t%s\n", NR, $2, $3, ($4==""?"mid":$4), $5 }' > "$_afile"
    fi
    _n=$(grep -c . "$_afile" 2>/dev/null)

    _auto=$(cfg_get AI_AUTO_TUNE 0)
    _apply=""
    if [ "$_auto" = "1" ] && [ "${_n:-0}" -gt 0 ]; then
        _apply=$(sh "$MODDIR/tune.sh" apply "$_afile" 2>/dev/null)
    fi

    printf '{"ts":%s,"focus":"%s","summary":"%s","actions":%s,"file":"%s"}\n' \
        "$(now_ts)" "$(json_esc "$_focus")" "$(json_esc "$_summary")" "${_n:-0}" "$(json_esc "$_afile")" >> "$AI_HIST"

    printf '{"ok":true,"summary":"%s","findings":[%s],"schedule":[%s],"actions":[%s],"auto_applied":%s,"actions_file":"%s"}\n' \
        "$(json_esc "$_summary")" \
        "$(printf '%s\n' "$_find" | awk 'NF{printf "%s\"%s\"", (n++?",":""), $0}')" \
        "$(printf '%s\n' "$_sched" | awk 'NF{printf "%s\"%s\"", (n++?",":""), $0}')" \
        "$(printf '%s\n' "$_acts" | awk -F'|' 'NF>=4 { printf "%s{\"id\":\"%s\",\"kind\":\"%s\",\"args\":\"%s\",\"risk\":\"%s\",\"why\":\"%s\"}", (n++?",":""), $1,$2,$3,$4,$5 }')" \
        "${_apply:-null}" "$(json_esc "$_afile")"

    sh "$MODDIR/evidence.sh" append ai_analyze "n=${_n:-0}" >/dev/null 2>&1
    rm -f "$_body" "$_out"
    return 0
}

cmd_key() {
    case "$2" in
        set)
            [ -z "$3" ] && { echo '{"ok":false,"err":"empty"}'; return 1; }
            printf '%s' "$3" > "$AI_KEY_FILE"
            chmod 0600 "$AI_KEY_FILE" 2>/dev/null
            echo '{"ok":true}' ;;
        setb64)
            [ -z "$3" ] && { echo '{"ok":false,"err":"empty"}'; return 1; }
            printf '%s' "$3" | base64 -d > "$AI_KEY_FILE" 2>/dev/null
            chmod 0600 "$AI_KEY_FILE" 2>/dev/null
            echo '{"ok":true}' ;;
        clear)
            rm -f "$AI_KEY_FILE"
            echo '{"ok":true}' ;;
        status)
            if [ -s "$AI_KEY_FILE" ]; then
                _p=$(cut -c1-4 "$AI_KEY_FILE" 2>/dev/null)
                printf '{"ok":true,"configured":true,"hint":"%s****"}\n' "$_p"
            else
                echo '{"ok":true,"configured":false}'
            fi ;;
        *) echo '{"ok":false,"err":"usage"}'; return 1 ;;
    esac
}

cmd_history() {
    _n=${1:-10}
    printf '{"items":['
    _first=1
    tail -n "$_n" "$AI_HIST" 2>/dev/null | while read -r line; do
        [ -z "$line" ] && continue
        [ "$_first" = "1" ] || printf ','
        printf '%s' "$line"
        _first=0
    done
    printf ']}\n'
}

# 分析设备印象 + 使用画像，输出可执行的频率建议（JSON）
cmd_ask_profile() {
    _ctxfile=$1
    [ -f "$_ctxfile" ] || { echo '{"ok":false,"err":"no_ctx"}'; return 1; }
    _sys='你是安卓 SoC 功耗与调度工程师。基于给定的设备印象与 7 天使用画像，输出一份可直接写入的 CPU/GPU 频率方案。
只输出一行 JSON，不要解释，格式：
{"policy0_pct":100,"policy4_pct":55,"policy7_pct":58,"gpu_min_mhz":315,"gpu_max_mhz":676,"reason":"一句话理由"}
约束：policy0_pct 通常 100（小核不要压）；policy4_pct 取值 40-100；policy7_pct 40-100；gpu_min_mhz/gpu_max_mhz 必须来自给定可用频率。'
    _user=$(head -c 6000 "$_ctxfile" 2>/dev/null)
    _body=$(json_escape_body "$_sys" "$_user")
    _resp=$(http_post "$_body")
    if [ -z "$_resp" ]; then echo '{"ok":false,"err":"empty_response"}'; return 1; fi
    _content=$(extract_content "$_resp")
    if [ -z "$_content" ]; then echo '{"ok":false,"err":"no_content"}'; return 1; fi
    # 提取 JSON 行
    _line=$(printf '%s\n' "$_content" | grep -o '{.*}' | head -1)
    [ -z "$_line" ] && { echo '{"ok":false,"err":"bad_json","raw":"'"$(json_esc "$_content")"'"}'; return 1; }
    # 转成 proposal 结构
    _p0=$(printf '%s' "$_line" | sed -n 's/.*"policy0_pct":\([0-9]*\).*/\1/p')
    _p4=$(printf '%s' "$_line" | sed -n 's/.*"policy4_pct":\([0-9]*\).*/\1/p')
    _p7=$(printf '%s' "$_line" | sed -n 's/.*"policy7_pct":\([0-9]*\).*/\1/p')
    _gmin=$(printf '%s' "$_line" | sed -n 's/.*"gpu_min_mhz":\([0-9]*\).*/\1/p')
    _gmax=$(printf '%s' "$_line" | sed -n 's/.*"gpu_max_mhz":\([0-9]*\).*/\1/p')
    _rsn=$(printf '%s' "$_line" | sed -n 's/.*"reason":"\([^"]*\)".*/\1/p')
    [ -z "$_p0" ] && { echo '{"ok":false,"err":"parse_failed","raw":"'"$(json_esc "$_line")"'"}'; return 1; }
    printf '{"ok":true,"source":"ai","pct":{"policy0":%s,"policy4":%s,"policy7":%s},"gpu":{"min_mhz":%s,"max_mhz":%s},"reason":"%s"}\n' \
        "$_p0" "${_p4:-60}" "${_p7:-60}" "${_gmin:-315}" "${_gmax:-840}" "$(json_esc "$_rsn")"
}

case "$1" in
    ask-profile) shift; cmd_ask_profile "$1" ;;
    prompt)  shift; cmd_prompt "$@" ;;
    analyze) shift; cmd_analyze "$@" ;;
    test)    cmd_test ;;
    key)     shift; cmd_key "$@" ;;
    history) shift; cmd_history "$@" ;;
    *) echo "usage: ai.sh prompt|analyze|test|key|history" ;;
esac
