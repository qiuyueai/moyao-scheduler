#!/system/bin/sh
# 濹瑶调度 · 电池健康评估（兼容魔改/扩容电池）
#   battery.sh health        健康评估（预判 or 实测）
#   battery.sh grade         仅分级
#   battery.sh doctor        魔改检测与数据自洽性检查
MODDIR=${0%/*}
. "$MODDIR/common.sh"
ensure_dirs

ROUNDS=$MY_DATA/calib/rounds.jsonl

# 分级阈值（千分比 soh_pm）
grade_of() {
    _s=$1
    if   [ "$_s" -ge 950 ]; then echo '"grade":"excellent","label":"优秀","color":"ok"'
    elif [ "$_s" -ge 900 ]; then echo '"grade":"good","label":"良好","color":"ok"'
    elif [ "$_s" -ge 800 ]; then echo '"grade":"fair","label":"一般","color":"warn"'
    elif [ "$_s" -ge 700 ]; then echo '"grade":"poor","label":"较差","color":"warn"'
    else                         echo '"grade":"bad","label":"差","color":"bad"'
    fi
}

# 从标定轮次取实测容量（加权中位数）
measured_cap() {
    [ -f "$ROUNDS" ] || return 1
    _n=$(wc -l < "$ROUNDS" 2>/dev/null)
    [ "$_n" -le 0 ] && return 1
    awk -F'"' '
        /cap_mah/ {
            cap = 0; conf = 1
            for (i = 1; i < NF; i++) {
                if ($i ~ /cap_mah/) { split($(i+2), a, /[:,]/); cap = a[2] + 0 }
                if ($i ~ /conf/) { split($(i+2), b, /[:,]/); conf = b[2] + 0 }
            }
            if (cap > 0) { n++; v[n] = cap; w[n] = (conf > 0 ? conf : 500) }
        }
        END {
            if (n == 0) exit 1
            # 按 cap 排序（简单插入排序）
            for (i = 2; i <= n; i++) {
                tv = v[i]; tw = w[i]; j = i - 1
                while (j >= 1 && v[j] > tv) { v[j+1] = v[j]; w[j+1] = w[j]; j-- }
                v[j+1] = tv; w[j+1] = tw
            }
            # 加权中位数
            tw_sum = 0
            for (i = 1; i <= n; i++) tw_sum += w[i]
            acc = 0
            for (i = 1; i <= n; i++) {
                acc += w[i]
                if (acc >= tw_sum / 2) { printf "%.0f", v[i]; exit }
            }
            printf "%.0f", v[int((n+1)/2)]
        }
    ' "$ROUNDS" 2>/dev/null
}

# 魔改/异常检测
cmd_doctor() {
    _dirs=$(batt_dirs); set -- $_dirs; _d=$1
    _s=$(detect_unit_scale "$_d")
    _full=0; _des=0
    read_unit_v "$_d/charge_full" cap "$_s" && _full=$RV
    read_unit_v "$_d/charge_full_design" cap "$_s" && _des=$RV
    _cyc=0; [ -r "$_d/cycle_count" ] && read -r _cyc < "$_d/cycle_count" 2>/dev/null
    _cyc=$(numz "$_cyc")

    # 统一按 mAh 比较
    _fm=$((_full / 1000)); _dm=$((_des / 1000))
    _flag=""; _score=0
    if [ "$_dm" -gt 0 ]; then
        _r=$(( _fm * 100 / _dm ))
        [ "$_r" -gt 120 ] && { _flag="$_flag capacity_high"; _score=$((_score + 2)); }
        [ "$_r" -lt 60 ]  && { _flag="$_flag capacity_low";  _score=$((_score + 2)); }
        # 低循环但容量明显衰减（<80%）才算不匹配
        if [ "$_cyc" -lt 50 ] && [ "$_r" -lt 80 ]; then
            _flag="$_flag cycle_mismatch"; _score=$((_score + 1))
        fi
    fi
    [ "$_cyc" -le 0 ] && { _flag="$_flag no_cycle_data"; _score=$((_score + 1)); }

    printf '{"ok":true,"full_mah":%s,"design_mah":%s,"ratio_pm":%s,"cycle":%s,"flags":"%s","score":%s,"suspect":%s}\n' \
        "$_fm" "$_dm" "$([ "$_dm" -gt 0 ] && echo $(( _fm * 1000 / _dm )) || echo 0)" "$_cyc" \
        "$(printf '%s' "$_flag" | sed 's/^ //')" "$_score" \
        "$([ "$_score" -ge 2 ] && echo true || echo false)"
}

cmd_health() {
    _dirs=$(batt_dirs); set -- $_dirs; _d=$1
    _s=$(detect_unit_scale "$_d")
    _full=0; _des=0
    read_unit_v "$_d/charge_full" cap "$_s" && _full=$RV
    read_unit_v "$_d/charge_full_design" cap "$_s" && _des=$RV
    _cyc=0; [ -r "$_d/cycle_count" ] && read -r _cyc < "$_d/cycle_count" 2>/dev/null
    _cyc=$(numz "$_cyc")

    # 1) 优先用实测（标定轮次）
    _cap=$(measured_cap)
    _mode=estimate
    if [ -n "$_cap" ] && [ "$_cap" -gt 0 ]; then
        _mode=measured
    else
        _cap=$((_full / 1000))
    fi

    _soh=0
    [ "$_des" -gt 0 ] && _soh=$(( _cap * 1000 / (_des / 1000) ))

    # 2) 魔改检测
    _mod=false; _note=""
    if [ "$_des" -gt 0 ] && [ "$(( _full * 1000 / _des ))" -gt 1150 ]; then
        _mod=true
        _note="满充容量比设计值高 $(( _full * 100 / _des - 100 ))% ，可能为扩容/魔改电池；预估值仅供参考"
    fi
    if [ "$_cyc" -le 0 ]; then
        _note="${_note}${_note:+；}循环数不可读，按容量推算"
    fi

    # 3) 分级
    _g=$(grade_of "$_soh")
    _rounds=0
    [ -f "$ROUNDS" ] && _rounds=$(wc -l < "$ROUNDS" 2>/dev/null | tr -d ' ')

    printf '{"ok":true,"mode":"%s","soh_pm":%s,%s,"cap_mah":%s,"design_mah":%s,"cycle":%s,"rounds":%s,"target_rounds":20,"modified":%s,"note":"%s"}\n' \
        "$_mode" "$_soh" "$_g" "$_cap" "$((_des / 1000))" "$_cyc" "${_rounds:-0}" "$_mod" "$(json_esc "$_note")"
}

cmd_grade() {
    _dirs=$(batt_dirs); set -- $_dirs; _d=$1
    _s=$(detect_unit_scale "$_d")
    _full=0; _des=0
    read_unit_v "$_d/charge_full" cap "$_s" && _full=$RV
    read_unit_v "$_d/charge_full_design" cap "$_s" && _des=$RV
    _cap=$((_full / 1000)); [ "$_des" -gt 0 ] && _cap=$((_full / 1000))
    _soh=0; [ "$_des" -gt 0 ] && _soh=$(( _cap * 1000 / (_des / 1000) ))
    printf '{%s}\n' "$(grade_of "$_soh")"
}

case "$1" in
    health) cmd_health ;;
    grade)  cmd_grade ;;
    doctor) cmd_doctor ;;
    *)      cmd_health ;;
esac
