#!/system/bin/sh
# 濹瑶调度 · 设备印象 + 使用学习 + AI 调优
#   profile.sh build              构建/刷新设备印象（硬件 + 使用 + 性能）
#   profile.sh show               输出印象 JSON
#   profile.sh learn              采集当天使用画像（守护每天调用一次）
#   profile.sh status             学习进度（天数/样本/置信度）
#   profile.sh propose            本地算法给出频率建议（不依赖 AI）
#   profile.sh ai                 调 AI 分析并生成建议（需配置 key）
#   profile.sh apply              应用最近一次建议到调度
#   profile.sh history            最近 14 天画像摘要
MODDIR=${0%/*}
. "$MODDIR/common.sh"
ensure_dirs

DATA=$MY_DATA/data
LEARN_DIR=$MY_DATA/learn
PROFILE=$MY_DATA/profile.json
AI_SCHED=$MY_DATA/ai_sched.json
PROP_FILE=$MY_DATA/proposal.json
mkdir -p "$LEARN_DIR" 2>/dev/null

# 数据列（实际为空格分隔，表头 "#moyao tsv v2"）：
#  1 ts  2 soc  3 curr_ua  4 volt_uv  5 pwr_uw  6 temp_dc  7 status  8 screen  9 bright
# 10 cpu_avg_khz 11 cpu_max_khz 12 gpu_khz 13 gpu_load 14 charge_uah 15 full_uah 16 design_uah
# 17 cycle 18 en_uwh_tot 19 q_uah_tot 20 dchg_uwh 21 dchg_uah 22 load1x100 23 mem_kb 24 procs
# 25 cells 26 flag 27 dt 28 base_uw 29 curr_raw_ua 30 pwr_ref_uw 31 unit_scale
COL_PWR=5; COL_TEMP=6; COL_SCREEN=8; COL_CPUAVG=10; COL_GPU=12; COL_DT=27

list_logs() {
    ls -1 "$DATA"/[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9].log 2>/dev/null | sort
}

ai_ready() {
    [ -s "$MY_DATA/ai.key" ] && return 0
    [ -s "$MY_DATA/ai.conf" ] && grep -q '^api_key=.' "$MY_DATA/ai.conf" 2>/dev/null && return 0
    return 1
}

# ---------------- 硬件画像 ----------------
hw_json() {
    _model=$(getprop ro.product.model 2>/dev/null)
    _brand=$(getprop ro.product.brand 2>/dev/null)
    _rel=$(getprop ro.build.version.release 2>/dev/null)
    _sdk=$(getprop ro.build.version.sdk 2>/dev/null)
    _soc=$(soc_family)
    _cpu=$(grep -m1 'Hardware' /proc/cpuinfo 2>/dev/null | sed 's/.*: //')
    _mem=$(grep -m1 '^MemTotal:' /proc/meminfo 2>/dev/null | tr -dc '0-9')
    _gpu=$(cat /sys/class/kgsl/kgsl-3d0/gpu_model 2>/dev/null)
    [ -z "$_gpu" ] && _gpu=$(cat /sys/class/kgsl/kgsl-3d0/devfreq/name 2>/dev/null)
    _gpu_freqs=$(cat /sys/class/kgsl/kgsl-3d0/gpu_available_frequencies 2>/dev/null)
    _gc=0
    for f in $_gpu_freqs; do _gc=$((_gc+1)); done
    printf '{"model":"%s","brand":"%s","android":"%s","sdk":"%s","soc":"%s","cpu":"%s","mem_kb":%s,"gpu":"%s","gpu_levels":%s,"gpu_freqs":"%s"}' \
        "$(json_esc "$_model")" "$(json_esc "$_brand")" "$_rel" "$_sdk" "$_soc" \
        "$(json_esc "$_cpu")" "$(numz "$_mem")" "$(json_esc "$_gpu")" "$_gc" "$(json_esc "$_gpu_freqs")"
}

cpu_json() {
    _first=1
    printf '['
    for d in /sys/devices/system/cpu/cpufreq/policy*; do
        [ -d "$d" ] || continue
        _hw=0; _avail=""
        [ -r "$d/cpuinfo_max_freq" ] && read -r _hw < "$d/cpuinfo_max_freq" 2>/dev/null
        [ -r "$d/scaling_available_frequencies" ] && read -r _avail < "$d/scaling_available_frequencies" 2>/dev/null
        _n=$(basename "$d")
        _cpus=$(cat "$d/related_cpus" 2>/dev/null | tr ' ' ',')
        [ "$_first" = "1" ] || printf ','
        _first=0
        printf '{"policy":"%s","hw_khz":%s,"cpus":"%s","avail":"%s"}' "$_n" "$(numz "$_hw")" "$(json_esc "$_cpus")" "$(json_esc "$_avail")"
    done
    printf ']'
}

batt_json() {
    _dirs=$(batt_dirs)
    set -- $_dirs
    _d=$1
    _full=0; _des=0; _cycle=0; _model=""
    for x in $_dirs; do
        _f=$(read_unit "$x" charge_full cap "$(detect_unit_scale "$x")") && _full=$((_full + _f))
        _g=$(read_unit "$x" charge_full_design cap "$(detect_unit_scale "$x")") && _des=$((_des + _g))
        [ -r "$x/cycle_count" ] && read -r _c < "$x/cycle_count" 2>/dev/null && [ "$(numz "$_c")" -gt "$_cycle" ] && _cycle=$(numz "$_c")
        [ -r "$x/model_name" ] && read -r _model < "$x/model_name" 2>/dev/null
    done
    _soh=0
    [ "$_des" -gt 0 ] && _soh=$((_full * 1000 / _des))
    printf '{"full_uah":%s,"design_uah":%s,"cycle":%s,"model":"%s","soh_pm":%s}' \
        "$_full" "$_des" "$_cycle" "$(json_esc "$_model")" "$_soh"
}

# ---------------- 使用画像（按天聚合） ----------------


# 更稳的按天聚合（上面的 awk 只取基础量，这里再算分布）
day_stats() {
    _f=$1
    [ -f "$_f" ] || { echo '{}'; return; }
    awk -v day="$(basename "$_f" .log)" '
        /^#/ || NF < 20 { next }
        {
            n++
            pwr=$5+0; tempc=($6+0)/10.0; scr=$8+0; cpu=$10+0; gpumhz=($12+0); if (gpumhz > 1000000) gpumhz /= 1000000.0; else gpumhz /= 1000.0; dt=$27+0
            if (dt <= 0 || dt > 600) dt = 10
            secs += dt
            spwr += pwr; stemp += tempc; scpu += cpu; sgpu += gpumhz
            if (pwr > mpwr) mpwr = pwr
            if (tempc > mtemp) mtemp = tempc
            if (scr > 0) scrsec += dt
            if (tempc >= 45) hot++
        }
        END {
            if (n == 0) { print "{\"day\":\"" day "\",\"samples\":0}"; exit }
            printf "{\"day\":\"%s\",\"samples\":%d,\"secs\":%d,\"pwr_avg_uw\":%.0f,\"pwr_max_uw\":%.0f,", day, n, secs, spwr/n, mpwr
            printf "\"temp_avg_c\":%.1f,\"temp_max_c\":%.1f,\"cpu_avg_khz\":%.0f,\"gpu_avg_mhz\":%.0f,", stemp/n, mtemp, scpu/n, sgpu/n
            printf "\"screen_secs\":%d,\"screen_pct\":%.1f,\"hot_pct\":%.1f}\n", scrsec, (secs>0? scrsec*100.0/secs : 0), (n>0? hot*100.0/n : 0)
        }
    ' "$_f" 2>/dev/null
}

# ---------------- 构建印象 ----------------
cmd_build() {
    _days=0; _first_day=""; _last_day=""; _tot_samples=0
    _items=""
    for f in $(list_logs); do
        _d=$(basename "$f" .log)
        [ -z "$_first_day" ] && _first_day=$_d
        _last_day=$_d
        _days=$((_days + 1))
        _one=$(day_stats "$f")
        _items="$_items${_items:+,}$_one"
    done
    _tmp=$MY_DATA/.profile.$$
    {
        printf '{"ts":%s,"days":%s,"first_day":"%s","last_day":"%s",\n' "$(now_ts)" "$_days" "$_first_day" "$_last_day"
        printf '"hw":'
        hw_json
        printf ',\n"cpu":'
        cpu_json
        printf ',\n"batt":'
        batt_json
        printf ',\n"usage":[%s]' "$_items"
        printf ',\n"learned":'
        learn_status_json
        printf '}\n'
    } > "$_tmp" 2>/dev/null
    chmod 0644 "$_tmp" 2>/dev/null
    mv -f "$_tmp" "$PROFILE" 2>/dev/null
    printf '{"ok":true,"days":%s,"file":"%s"}\n' "$_days" "$PROFILE"
}

cmd_show() {
    [ -f "$PROFILE" ] || { cmd_build >/dev/null; }
    if [ -f "$PROFILE" ]; then cat "$PROFILE"; else echo '{"ok":false,"err":"no_profile"}'; fi
}

# ---------------- 学习状态 ----------------
learn_status_json() {
    _n=$(ls -1 "$LEARN_DIR"/*.json 2>/dev/null | wc -l | tr -d ' ')
    _last=""
    [ "$_n" -gt 0 ] && _last=$(ls -1 "$LEARN_DIR"/*.json 2>/dev/null | sort | tail -1 | sed 's#.*/##;s#\.json$##')
    _target=7
    _pct=0
    [ "$_n" -gt 0 ] && _pct=$((_n * 100 / _target))
    [ "$_pct" -gt 100 ] && _pct=100
    printf '{"days":%s,"target":%s,"progress_pm":%s,"last_day":"%s"}' "$_n" "$_target" "$_pct" "$_last"
}

cmd_status() {
    _n=$(ls -1 "$LEARN_DIR"/*.json 2>/dev/null | wc -l | tr -d ' ')
    _last=""
    [ "$_n" -gt 0 ] && _last=$(ls -1 "$LEARN_DIR"/*.json 2>/dev/null | sort | tail -1 | sed 's#.*/##;s#\.json$##')
    _pct=0
    [ "$_n" -gt 0 ] && _pct=$((_n * 100 / 7))
    [ "$_pct" -gt 100 ] && _pct=100
    _ai=false
    ai_ready && _ai=true
    printf '{"ok":true,"days":%s,"target":7,"progress_pm":%s,"last_day":"%s","ai_ready":%s}\n' \
        "$_n" "$_pct" "$_last" "$_ai"
}

# ---------------- 每日学习采集 ----------------
cmd_learn() {
    _today=$(date +%Y%m%d)
    _f=$DATA/$_today.log
    [ -f "$_f" ] || { echo '{"ok":false,"err":"no_data_today"}'; return 1; }
    _one=$(day_stats "$_f")
    # 补充：当日前台应用 Top（来自 scene.log 与 apps 缓存）
    _top=$(awk -F'"' '
        /"to":/ { }
        { if (match($0, /"fg":"[^"]+"/)) { s=substr($0, RSTART+6, RLENGTH-7); c[s]++ } }
        END { n=0; for (k in c) { printf "%s%s=%d", (n? ",":""), k, c[k]; n++ } }
    ' "$MY_DATA/scene.log" 2>/dev/null)
    _out=$LEARN_DIR/$_today.json
    printf '%s\n' "$_one" | sed "s/}$/,\"fg_top\":\"$(json_esc "$_top")\"}/" > "$_out" 2>/dev/null
    [ -s "$_out" ] || printf '%s\n' "$_one" > "$_out"
    chmod 0644 "$_out" 2>/dev/null
    _cnt=$(sed -n 's/.*"samples":\([0-9]*\).*/\1/p' "$_out" 2>/dev/null | head -1)
    sh "$MODDIR/evidence.sh" append learn "$_today samples=${_cnt:-0}" >/dev/null 2>&1
    printf '{"ok":true,"day":"%s","file":"%s"}\n' "$_today" "$_out"
}

# ---------------- 本地算法建议 ----------------
# 依据：日均功率、温度、CPU/GPU 平均频率、亮屏占比
cmd_propose() {
    [ -f "$PROFILE" ] || cmd_build >/dev/null
    # 取最近 7 天
    _rows=""
    _k=0
    for f in $(ls -1 "$LEARN_DIR"/*.json 2>/dev/null | sort | tail -7); do
        _rows="$_rows${_rows:+,}$(cat "$f")"
    done
    # 若无 learn 文件，用 profile 的 usage
    if [ -z "$_rows" ] && [ -f "$PROFILE" ]; then
        _rows=$(sed -n 's/.*"usage":\[\(.*\)\],"learned".*/\1/p' "$PROFILE" 2>/dev/null)
    fi
    # 统计
    _agg=$(printf '%s\n' "$_rows" | tr '}' '\n' | awk -F'[:,]' '
        function num(s){ gsub(/[^0-9.\-]/,"",s); return s+0 }
        {
            day=0
            for (i=1;i<=NF;i++){
                if ($i ~ /pwr_avg_uw/) { p=num($(i+1)); sp+=p; n++; day=1 }
                if ($i ~ /temp_avg_c/) { t=num($(i+1)); st+=t }
                if ($i ~ /cpu_avg_khz/) { c=num($(i+1)); sc+=c }
                if ($i ~ /gpu_avg_mhz/) { g=num($(i+1)); sg+=g }
                if ($i ~ /screen_pct/)  { s=num($(i+1)); ss+=s }
                if ($i ~ /hot_pct/)     { h=num($(i+1)); sh+=h }
            }
        }
        END {
            if (n==0) { print "0 0 0 0 0 0"; exit }
            printf "%.0f %.1f %.0f %.0f %.1f %.1f\n", sp/n, st/n, sc/n, sg/n, ss/n, sh/n
        }
    ' 2>/dev/null)
    set -- $_agg
    _pwr=${1:-0}; _temp=${2:-0}; _cpu=${3:-0}; _gpu=${4:-0}; _scr=${5:-0}; _hot=${6:-0}

    # 规则：
    #  日均功率 < 800mW 且温度 < 34℃ → 可以更省（daily 再降 5%）
    #  日均功率 > 1500mW 或 高温占比 > 10% → 说明压不住，daily 提 5% 保流畅
    #  硬件不同簇按比例
    _adj=0
    _reason=""
    if [ "$_pwr" -gt 0 ] && [ "$_pwr" -lt 800000 ] && [ "${_temp%%.*}" -lt 34 ]; then
        _adj=-5; _reason="日均功率低、温度温和，日常档再省 5%"
    elif [ "$_pwr" -gt 1500000 ] || [ "${_hot%%.*}" -gt 10 ]; then
        _adj=5; _reason="日均功率偏高或高温时段多，日常档提 5% 保流畅"
    else
        _adj=0; _reason="当前档位已平衡，暂不调整"
    fi

    # 按簇给出建议上限（在当前百分比上叠加调整）
    _cur=$(sed -n 's/^mode=//p' "$MY_DATA/sched.conf" 2>/dev/null | tail -1)
    [ -z "$_cur" ] && _cur=daily
    case "$_cur" in
        daily) _base="100 58 60" ;;
        game)  _base="100 87 81" ;;
        turbo) _base="100 100 100" ;;
        *)     _base="100 58 60" ;;
    esac
    set -- $_base
    _p1=$1; _p2=$2; _p3=$3
    _p2=$((_p2 + _adj)); _p3=$((_p3 + _adj))
    [ "$_p2" -lt 40 ] && _p2=40; [ "$_p2" -gt 100 ] && _p2=100
    [ "$_p3" -lt 40 ] && _p3=40; [ "$_p3" -gt 100 ] && _p3=100

    # GPU：日均 GPU 频率高或高温 → 提高 min_pwrlevel（即降最低频限制的性能？）
    # 这里给 devfreq min/max 建议（MHz）
    _gmin=315; _gmax=840
    if [ "${_hot%%.*}" -gt 12 ]; then _gmax=676; fi
    if [ "${_gpu%%.*}" -gt 500 ]; then _gmin=379; fi

    _tmp=$MY_DATA/.prop.$$
    printf '{"ts":%s,"mode":"%s","pct":{"policy0":%s,"policy4":%s,"policy7":%s},"gpu":{"min_mhz":%s,"max_mhz":%s},"basis":{"pwr_avg_uw":%s,"temp_avg_c":%s,"cpu_avg_khz":%s,"gpu_avg_mhz":%s,"screen_pct":%s,"hot_pct":%s},"reason":"%s","source":"local"}\n' \
        "$(now_ts)" "$_cur" "$_p1" "$_p2" "$_p3" "$_gmin" "$_gmax" \
        "$_pwr" "$_temp" "$_cpu" "$_gpu" "$_scr" "$_hot" "$(json_esc "$_reason")" > "$_tmp"
    mv -f "$_tmp" "$PROP_FILE" 2>/dev/null
    cat "$PROP_FILE"
}

# ---------------- AI 建议 ----------------
cmd_ai() {
    [ -f "$PROP_FILE" ] || cmd_propose >/dev/null
    if ! ai_ready; then
        echo '{"ok":false,"err":"no_api_key","hint":"先执行 ctl.sh ai key <你的key>"}'
        return 1
    fi
    # 组装上下文
    _ctx=$MY_DATA/.ai_ctx.txt
    {
        echo "【设备印象】"
        cmd_show 2>/dev/null | head -c 2000
        echo
        echo "【最近 7 天使用画像】"
        for f in $(ls -1 "$LEARN_DIR"/*.json 2>/dev/null | sort | tail -7); do cat "$f"; done
        echo
        echo "【当前建议（本地算法）】"
        cat "$PROP_FILE" 2>/dev/null
        echo
        echo "【可用频点】"
        for d in /sys/devices/system/cpu/cpufreq/policy*; do
            echo "$(basename "$d"): hw=$(cat $d/cpuinfo_max_freq) avail=$(cat $d/scaling_available_frequencies 2>/dev/null)"
        done
        echo "GPU: $(cat /sys/class/kgsl/kgsl-3d0/gpu_available_frequencies 2>/dev/null)"
    } > "$_ctx" 2>/dev/null

    _out=$(sh "$MODDIR/ai.sh" ask-profile "$_ctx" 2>/dev/null)
    if [ -z "$_out" ]; then
        echo '{"ok":false,"err":"ai_failed"}'
        return 1
    fi
    printf '%s\n' "$_out"
}

# ---------------- 应用建议 ----------------
cmd_apply() {
    [ -f "$PROP_FILE" ] || { echo '{"ok":false,"err":"no_proposal"}'; return 1; }
    _p1=$(sed -n 's/.*"policy0":\([0-9]*\).*/\1/p' "$PROP_FILE" | head -1)
    _p2=$(sed -n 's/.*"policy4":\([0-9]*\).*/\1/p' "$PROP_FILE" | head -1)
    _p3=$(sed -n 's/.*"policy7":\([0-9]*\).*/\1/p' "$PROP_FILE" | head -1)
    _gmin=$(sed -n 's/.*"min_mhz":\([0-9]*\).*/\1/p' "$PROP_FILE" | head -1)
    _gmax=$(sed -n 's/.*"max_mhz":\([0-9]*\).*/\1/p' "$PROP_FILE" | head -1)

    _ok=0
    _i=0
    for d in /sys/devices/system/cpu/cpufreq/policy*; do
        [ -d "$d" ] || continue
        _i=$((_i+1))
        case "$_i" in 1) _p=$_p1 ;; 2) _p=$_p2 ;; *) _p=$_p3 ;; esac
        [ -z "$_p" ] && continue
        _hw=0; read -r _hw < "$d/cpuinfo_max_freq" 2>/dev/null; _hw=$(numz "$_hw")
        [ "$_hw" -le 0 ] && continue
        _t=$((_hw * _p / 100))
        _v=$(sh "$MODDIR/sched.sh" set "$(basename "$d")" "$_t" 2>/dev/null)
        case "$_v" in *'"ok":true'*) _ok=$((_ok+1)) ;; esac
    done
    # GPU
    if [ -n "$_gmin" ] && [ -e /sys/class/kgsl/kgsl-3d0/devfreq/min_freq ]; then
        chmod 0644 /sys/class/kgsl/kgsl-3d0/devfreq/min_freq 2>/dev/null
        printf '%s' "$((_gmin * 1000000))" > /sys/class/kgsl/kgsl-3d0/devfreq/min_freq 2>/dev/null
    fi
    if [ -n "$_gmax" ] && [ -e /sys/class/kgsl/kgsl-3d0/devfreq/max_freq ]; then
        chmod 0644 /sys/class/kgsl/kgsl-3d0/devfreq/max_freq 2>/dev/null
        printf '%s' "$((_gmax * 1000000))" > /sys/class/kgsl/kgsl-3d0/devfreq/max_freq 2>/dev/null
    fi
    cp -f "$PROP_FILE" "$AI_SCHED" 2>/dev/null
    sh "$MODDIR/evidence.sh" append profile_apply "cpu=$_ok gpu=$_gmin-$_gmax" >/dev/null 2>&1
    printf '{"ok":true,"cpu_clusters":%s,"gpu_min_mhz":%s,"gpu_max_mhz":%s}\n' "$_ok" "${_gmin:-0}" "${_gmax:-0}"
}

cmd_history() {
    _first=1
    printf '['
    for f in $(ls -1 "$LEARN_DIR"/*.json 2>/dev/null | sort | tail -14); do
        [ "$_first" = "1" ] || printf ','
        _first=0
        cat "$f"
    done
    printf ']\n'
}

case "$1" in
    build)   cmd_build ;;
    show)    cmd_show ;;
    learn)   cmd_learn ;;
    status)  cmd_status ;;
    propose) cmd_propose ;;
    ai)      cmd_ai ;;
    apply)   cmd_apply ;;
    history) cmd_history ;;
    *)       cmd_show ;;
esac
