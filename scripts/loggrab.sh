#!/system/bin/sh
# 濹瑶调度 · 日志抓取与初步分析
# 用法：
#   loggrab.sh now           抓一批（logcat/dumpsys/dmesg/节点快照）
#   loggrab.sh list [n]      列出抓取记录
#   loggrab.sh analyze <dir> 对某次抓取做统计
#   loggrab.sh clean         按 LOG_KEEP 清理
MODDIR=${0%/*}
. "$MODDIR/common.sh"
ensure_dirs

grab_now() {
    _ts=$(now_ts)
    _dir=$MY_LOGS/$_ts
    mkdir -p "$_dir" 2>/dev/null || return 1
    chmod 0755 "$_dir" 2>/dev/null

    _ev=$(cfg_get LOG_EVENTS_TAIL 4000)
    _sys=$(cfg_get LOG_SYSTEM_TAIL 2000)
    _dflt=$(cfg_get LOG_DMESG_FILTER 'battery|bms|charger|thermal|qcom')

    # logcat -b events
    if have logcat; then
        ( logcat -b events -d -t "$_ev" 2>/dev/null | grep -i -E 'battery|charger|power|thermal|fuel|health' ) > "$_dir/events.log" 2>/dev/null
        ( logcat -b system -d -t "$_sys" 2>/dev/null | grep -i -E "$_dflt" ) > "$_dir/system.log" 2>/dev/null
    fi
    # dmesg
    ( dmesg 2>/dev/null | grep -i -E "$_dflt" | tail -n 800 ) > "$_dir/dmesg.log" 2>/dev/null
    # batterystats 摘要
    ( dumpsys batterystats --charged 2>/dev/null | head -n 400 ) > "$_dir/batterystats_head.txt" 2>/dev/null
    ( dumpsys batterystats --charged 2>/dev/null | grep -i -E 'Estimated power|Capacity|Cycle|Health|Uid [0-9]+:|Discharge' | head -n 200 ) > "$_dir/batterystats_power.txt" 2>/dev/null
    # 全 power_supply 节点快照
    {
        for d in /sys/class/power_supply/*; do
            [ -d "$d" ] || continue
            echo "### $d"
            for f in "$d"/*; do
                [ -f "$f" ] || continue
                _name=$(basename "$f")
                case "$_name" in
                    uevent|uevent_*) continue ;;
                esac
                echo "$_name=$(cat "$f" 2>/dev/null | tr -d '\r\n')"
            done
        done
    } > "$_dir/psys_nodes.txt" 2>/dev/null
    # 温控区
    { for z in /sys/class/thermal/thermal_zone*; do [ -d "$z" ] || continue; echo "$(basename $z) $(cat $z/type 2>/dev/null)=$(cat $z/temp 2>/dev/null)"; done; } > "$_dir/thermal.txt" 2>/dev/null

    _n_ev=$(wc -l < "$_dir/events.log" 2>/dev/null | tr -d ' ')
    _n_sys=$(wc -l < "$_dir/system.log" 2>/dev/null | tr -d ' ')
    _n_dm=$(wc -l < "$_dir/dmesg.log" 2>/dev/null | tr -d ' ')
    _size=$(du -sk "$_dir" 2>/dev/null | awk '{print $1}')

    cat > "$_dir/meta.json" << EOF
{"ts":$_ts,"dir":"$_dir","events":${_n_ev:-0},"system":${_n_sys:-0},"dmesg":${_n_dm:-0},"size_kb":${_size:-0},"soc":"$(sed -n 's/^soc_hint=//p' "$MY_DATA/device.prop" 2>/dev/null)","product":"$(getprop ro.product.model 2>/dev/null)"}
EOF

    sh "$MODDIR/evidence.sh" append loggrab "dir=$(basename "$_dir") events=${_n_ev:-0}" >/dev/null 2>&1
    printf '{"ok":true,"dir":"%s","events":%s,"system":%s,"dmesg":%s,"size_kb":%s}\n' \
        "$_dir" "${_n_ev:-0}" "${_n_sys:-0}" "${_n_dm:-0}" "${_size:-0}"
}

list_grabs() {
    _n=${1:-20}
    printf '{"grabs":['
    _first=1
    ls -1d "$MY_LOGS"/[0-9]* 2>/dev/null | sort -r | head -n "$_n" | while read -r d; do
        [ -d "$d" ] || continue
        _b=$(basename "$d")
        _ev=$(wc -l < "$d/events.log" 2>/dev/null | tr -d ' ')
        _dm=$(wc -l < "$d/dmesg.log" 2>/dev/null | tr -d ' ')
        _kb=$(du -sk "$d" 2>/dev/null | awk '{print $1}')
        [ "$_first" = "1" ] || printf ','
        printf '{"ts":%s,"dir":"%s","events":%s,"dmesg":%s,"size_kb":%s}' "$_b" "$_b" "${_ev:-0}" "${_dm:-0}" "${_kb:-0}"
        _first=0
    done
    printf ']}\n'
}

analyze_dir() {
    _dir=$1
    [ -d "$_dir" ] || { echo '{"ok":false,"err":"no dir"}'; return 1; }
    _ev=$_dir/events.log; _sys=$_dir/system.log; _dm=$_dir/dmesg.log

    _plug=$(grep -ci 'plug' "$_ev" 2>/dev/null); _plug=${_plug:-0}
    _full=$(grep -ci 'full' "$_ev" 2>/dev/null); _full=${_full:-0}
    _temp=$(grep -ci 'thermal\|overheat\|hot' "$_dm" "$_sys" 2>/dev/null | awk -F: '{s+=$2} END{print s+0}')
    _chg_err=$(grep -ci 'fail\|error\|timeout' "$_ev" "$_sys" 2>/dev/null | awk -F: '{s+=$2} END{print s+0}')
    _usb=$(grep -ci 'usb\|typec\|pd ' "$_ev" 2>/dev/null); _usb=${_usb:-0}
    _top=$(grep -oE '[A-Za-z][A-Za-z0-9_.]+: [EW] ' "$_sys" 2>/dev/null | awk '{print $1}' | sort | uniq -c | sort -rn | head -n 5 | awk '{printf "%s%s:%s", (NR>1?",":""), $2, $1}')
    _dm_top=$(grep -oiE '(battery|bms|charger|thermal)[a-z_]*' "$_dm" 2>/dev/null | tr 'A-Z' 'a-z' | sort | uniq -c | sort -rn | head -n 6 | awk '{printf "%s%s:%s", (NR>1?",":""), $2, $1}')

    printf '{"ok":true,"dir":"%s","plug_events":%s,"full_events":%s,"usb_events":%s,"thermal_hits":%s,"error_hits":%s,"sys_top":"%s","dmesg_top":"%s"}\n' \
        "$(json_esc "$_dir")" "$_plug" "$_full" "$_usb" "$_temp" "$_chg_err" "$_top" "$_dm_top"
}

case "$1" in
    now)     grab_now ;;
    list)    shift; list_grabs "$@" ;;
    analyze) shift; analyze_dir "$1" ;;
    clean)
        _k=$(cfg_get LOG_KEEP 20)
        ls -1d "$MY_LOGS"/[0-9]* 2>/dev/null | sort -r | tail -n +$((_k + 1)) | while read -r d; do
            rm -rf "$d" 2>/dev/null
        done
        echo '{"ok":true}'
        ;;
    *) echo "usage: loggrab.sh now|list|analyze <dir>|clean" ;;
esac
