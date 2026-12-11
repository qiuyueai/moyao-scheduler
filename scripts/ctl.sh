#!/system/bin/sh
# 濹瑶调度 · 统一控制入口（WebUI 只调这个脚本）
# ctl.sh status [plain] | series <h> [max] | batt | chip <h> | rounds | calib <sub> |
#        logs <sub> | evidence <sub> | ai <sub> | tune <sub> |
#        config get|set|list | sample now | daemon start|stop|status | diag | export csv|json
MODDIR=${0%/*}
. "$MODDIR/common.sh"
ensure_dirs

running() { pgrep -f "moyao_scheduler/scripts/collect.sh" >/dev/null 2>&1; }

# ---------------- status ----------------
cmd_status() {
    _snap=$(batt_snapshot 2>/dev/null)
    eval "$(printf '%s\n' "$_snap" | sed 's/^/B_/')"
    _sys=$(sys_snapshot 2>/dev/null)
    eval "$(printf '%s\n' "$_sys" | sed 's/^/S_/')"
    _samples=$(sed -n 's/^samples=//p' "$MY_DATA/state" 2>/dev/null | tail -n1)
    _cal=$(sh "$MODDIR/calibrate.sh" status 2>/dev/null)
    _evn=$(wc -l < "$MY_EVID/chain.log" 2>/dev/null | tr -d ' ')
    _size=$(du -sk "$MY_DATA_DIR" 2>/dev/null | awk '{print $1}')
    _base=$(sed -n 's/^baseline_uw=//p' "$MY_DATA/state" 2>/dev/null | tail -n1)
    _de=$(sed -n 's/^en_uwh=//p' "$MY_DATA/state" 2>/dev/null | tail -n1)
    _dq=$(sed -n 's/^q_uah=//p' "$MY_DATA/state" 2>/dev/null | tail -n1)
    _dce=$(sed -n 's/^dchg_uwh=//p' "$MY_DATA/state" 2>/dev/null | tail -n1)
    _dcq=$(sed -n 's/^dchg_uah=//p' "$MY_DATA/state" 2>/dev/null | tail -n1)
    _run=$(running && echo 1 || echo 0)
    _up=$(cut -d' ' -f1 /proc/uptime 2>/dev/null | cut -d. -f1)

    if [ "$1" = "plain" ]; then
        _ph=$([ "$_run" = "1" ] && echo 运行中 || echo 已停止)
        printf '采集      %s   样本 %s   数据 %s KB\n' "$_ph" "$(num_or "$_samples" 0)" "$(num_or "$_size" 0)"
        printf '电量      %s%%   %sV   %sA   %sW   %s°C   %s\n' \
            "$(num_or "$B_soc" 0)" \
            "$(awk -v v="$(num_or "$B_volt_uv" 0)" 'BEGIN{printf "%.3f", v/1000000}')" \
            "$(awk -v v="$(num_or "$B_curr_ua" 0)" 'BEGIN{printf "%.2f", v/1000000}')" \
            "$(awk -v v="$(num_or "$B_pwr_uw" 0)" 'BEGIN{printf "%.2f", v/1000000}')" \
            "$(awk -v v="$(num_or "$B_temp_dc" 0)" 'BEGIN{printf "%.1f", v/10}')" \
            "${B_status:-?}"
        printf '芯片      CPU %sMHz  GPU %sMHz  负载 %s  屏幕 %s\n' \
            "$(awk -v v="$(num_or "$S_cpu_avg_khz" 0)" 'BEGIN{printf "%.0f", v/1000}')" \
            "$(awk -v v="$(num_or "$S_gpu_khz" 0)" 'BEGIN{printf "%.0f", v/1000}')" \
            "$(awk -v v="$(num_or "$S_load1_x100" 0)" 'BEGIN{printf "%.2f", v/100}')" \
            "$([ "${S_screen:-0}" = "1" ] && echo 亮 || echo 灭)"
        printf '累计能耗  %sWh   放电 %sWh   库仑 %smAh\n' \
            "$(awk -v v="$(num_or "$_de" 0)" 'BEGIN{printf "%.2f", v/1000000}')" \
            "$(awk -v v="$(num_or "$_dce" 0)" 'BEGIN{printf "%.2f", v/1000000}')" \
            "$(awk -v v="$(num_or "$_dcq" 0)" 'BEGIN{printf "%.0f", v/1000}')"
        printf '标定      %s\n' "$_cal"
        printf '证据链    %s 条   系统运行 %ss\n' "$(num_or "$_evn" 0)" "$(num_or "$_up" 0)"
        return 0
    fi

    printf '{"ts":%s,"daemon":%s,"samples":%s,"data_kb":%s,"en_uwh":%s,"q_uah":%s,"dchg_uwh":%s,"dchg_uah":%s,' \
        "$(now_ts)" "$_run" "$(num_or "$_samples" 0)" "$(num_or "$_size" 0)" \
        "$(num_or "$_de" 0)" "$(num_or "$_dq" 0)" "$(num_or "$_dce" 0)" "$(num_or "$_dcq" 0)"
    printf '"batt":{"soc":%s,"volt_uv":%s,"curr_ua":%s,"pwr_uw":%s,"temp_dc":%s,"status":"%s","health":"%s","tech":"%s","full_uah":%s,"design_uah":%s,"charge_uah":%s,"cycle":%s,"cells":%s,"base_uw":%s},' \
        "$(num_or "$B_soc" 0)" "$(num_or "$B_volt_uv" 0)" "$(num_or "$B_curr_ua" 0)" \
        "$(num_or "$B_pwr_uw" 0)" "$(num_or "$B_temp_dc" 0)" "$(json_esc "${B_status:-Unknown}")" \
        "$(json_esc "${B_health:-Unknown}")" "$(json_esc "${B_tech:-Unknown}")" \
        "$(num_or "$B_full_uah" 0)" "$(num_or "$B_design_uah" 0)" "$(num_or "$B_charge_uah" 0)" \
        "$(num_or "$B_cycle" 0)" "$(num_or "$B_cells" 1)" "$(num_or "$_base" 0)"
    printf '"sys":{"cpu_avg_khz":%s,"cpu_max_khz":%s,"gpu_khz":%s,"gpu_load":%s,"screen":%s,"bright":%s,"load1_x100":%s,"mem_avail_kb":%s,"procs":%s},' \
        "$(num_or "$S_cpu_avg_khz" 0)" "$(num_or "$S_cpu_max_khz" 0)" "$(num_or "$S_gpu_khz" 0)" \
        "$(num_or "$S_gpu_load" 0)" "$(num_or "$S_screen" 0)" "$(num_or "$S_bright" 0)" \
        "$(num_or "$S_load1_x100" 0)" "$(num_or "$S_mem_avail_kb" 0)" "$(num_or "$S_procs" 0)"
    printf '"calib":%s,"evidence":%s,"dev":{%s}}\n' "${_cal:-{\}}" "$(num_or "$_evn" 0)" "$(cmd_devinfo)"
}

# ---------------- series ----------------
cmd_series() {
    _hours=$(num_or "$1" 24)
    _max=$(num_or "$2" 720)
    _now=$(now_ts)
    _from=$(( _now - _hours * 3600 ))
    printf '{"from":%s,"to":%s,"hours":%s,"points":[' "$_from" "$_now" "$_hours"
    awk -v from="$_from" -v now="$_now" -v max="$_max" '
    BEGIN{FS=" "}
    /^#/{next}
    NF<27{next}
    {
        ts=$1+0
        if(ts<from) next
        if(bucket==0){ bucket=int((now-from)/max); if(bucket<1) bucket=1 }
        b=int((ts-from)/bucket)
        cnt[b]++
        sum_soc[b]+=$2; sum_curr[b]+=$3; sum_pwr[b]+=$5; sum_temp[b]+=$6
        sum_cpu[b]+=$10; sum_gpu[b]+=$12; sum_volt[b]+=$4
        tsb[b]=ts
        if(!(b in seen)){ seen[b]=1; order[++k]=b }
    }
    END{
        for(i=1;i<=k;i++) for(j=i+1;j<=k;j++) if(order[j]<order[i]){ x=order[i]; order[i]=order[j]; order[j]=x }
        for(i=1;i<=k;i++){
            b=order[i]
            printf "%s[%d,%.0f,%.0f,%.0f,%.1f,%.0f,%.0f,%.3f]", (i>1?",":""), tsb[b], \
                (cnt[b]>0?sum_soc[b]/cnt[b]:0), (cnt[b]>0?sum_curr[b]/cnt[b]/1000:0), \
                (cnt[b]>0?sum_pwr[b]/cnt[b]/1000:0), (cnt[b]>0?sum_temp[b]/cnt[b]/10:0), \
                (cnt[b]>0?sum_cpu[b]/cnt[b]/1000:0), (cnt[b]>0?sum_gpu[b]/cnt[b]/1000:0), \
                (cnt[b]>0?sum_volt[b]/cnt[b]/1000000:0)
        }
    }' "$MY_DATA_DIR"/20*.log
    printf ']}\n'
}

# ---------------- batt ----------------
cmd_batt() {
    _snap=$(batt_snapshot 2>/dev/null)
    eval "$(printf '%s\n' "$_snap" | sed 's/^/B_/')"
    _rounds=$(sh "$MODDIR/calibrate.sh" rounds 2>/dev/null)
    _ev=$(sh "$MODDIR/evidence.sh" verify 2>/dev/null)
    printf '{"ts":%s,"soc":%s,"volt_uv":%s,"curr_ua":%s,"temp_dc":%s,"status":"%s","health":"%s","tech":"%s","cells":%s,"charge_uah":%s,"full_uah":%s,"design_uah":%s,"cycle":%s,"rounds":%s,"evidence":%s}\n' \
        "$(now_ts)" "$(num_or "$B_soc" 0)" "$(num_or "$B_volt_uv" 0)" "$(num_or "$B_curr_ua" 0)" \
        "$(num_or "$B_temp_dc" 0)" "$(json_esc "${B_status:-Unknown}")" "$(json_esc "${B_health:-Unknown}")" \
        "$(json_esc "${B_tech:-Unknown}")" "$(num_or "$B_cells" 1)" "$(num_or "$B_charge_uah" 0)" \
        "$(num_or "$B_full_uah" 0)" "$(num_or "$B_design_uah" 0)" "$(num_or "$B_cycle" 0)" \
        "${_rounds:-{\}}" "${_ev:-{\}}"
}

# ---------------- chip ----------------
cmd_chip() {
    _hours=$(num_or "$1" 24)
    _now=$(now_ts); _from=$(( _now - _hours * 3600 ))
    _base=$(num_or "$(sed -n 's/^baseline_uw=//p' "$MY_DATA/state" 2>/dev/null | tail -n1)" 0)
    printf '{"hours":%s,"base_uw":%s,"stat":' "$_hours" "$_base"
    awk -v from="$_from" -v base="$_base" '
    BEGIN{FS=" "; n=0; pmin=1000000000000; pmax=0; psum=0; cmin=1000000000000; cmax=0; csum=0; for(i=0;i<20;i++) h[i]=0}
    /^#/{next}
    NF<27{next}
    {
        ts=$1+0; if(ts<from) next
        p=$5+0; if(p<0) p=-p
        n++; psum+=p; if(p<pmin) pmin=p; if(p>pmax) pmax=p
        b=int(p/100000); if(b>19) b=19; h[b]++
        c=p-base; if(c<0) c=0; csum+=c; if(c<cmin) cmin=c; if(c>cmax) cmax=c
    }
    END{
        if(n==0){ print "{\"n\":0}"; exit }
        t=int(n*0.95); acc=0; p95=pmax
        for(i=0;i<20;i++){ acc+=h[i]; if(acc>=t){ p95=(i+1)*100000; break } }
        printf "{\"n\":%d,\"pwr\":{\"min\":%d,\"max\":%d,\"avg\":%.0f,\"p95\":%d},\"chip\":{\"min\":%d,\"max\":%d,\"avg\":%.0f}}\n", n, pmin, pmax, psum/n, p95, cmin, cmax, csum/n
    }' "$MY_DATA_DIR"/20*.log
    printf '}\n'
}

# ---------------- devinfo ----------------
cmd_devinfo() {
    [ -f "$MY_DATA/device.prop" ] || return 0
    awk -F= 'NF==2{gsub(/"/,"",$2); printf "%s\"%s\":\"%s\"", (n++?",":""), $1, $2}' "$MY_DATA/device.prop"
}

# ---------------- daemon ----------------
cmd_daemon() {
    case "$1" in
        start)
            if running; then echo '{"ok":true,"already":true}'; return 0; fi
            rm -rf "$MY_DATA/.lock_daemon" 2>/dev/null
            rm -f "$MY_DATA/run.pid" 2>/dev/null
            setsid sh "$MODDIR/collect.sh" daemon >/dev/null 2>&1 < /dev/null &
            sleep 1
            running && echo '{"ok":true,"started":true}' || echo '{"ok":false}'
            ;;
        stop)
            pkill -9 -f "moyao_scheduler/scripts/collect.sh" 2>/dev/null
            _i=0
            while running && [ "$_i" -lt 10 ]; do sleep 0.3; _i=$((_i+1)); done
            pkill -9 -f "moyao_scheduler/scripts/collect.sh" 2>/dev/null
            rm -f "$MY_DATA/run.pid" 2>/dev/null
            rm -rf "$MY_DATA/.lock_daemon" 2>/dev/null
            running && echo '{"ok":false}' || echo '{"ok":true,"stopped":true}'
            ;;
        status) running && echo '{"running":true}' || echo '{"running":false}' ;;
        restart)
            pkill -9 -f "moyao_scheduler/scripts/collect.sh" 2>/dev/null
            _i=0
            while running && [ "$_i" -lt 10 ]; do sleep 0.3; _i=$((_i+1)); done
            rm -f "$MY_DATA/run.pid" 2>/dev/null
            rm -rf "$MY_DATA/.lock_daemon" 2>/dev/null
            setsid sh "$MODDIR/collect.sh" daemon >/dev/null 2>&1 < /dev/null &
            sleep 1.5
            running && echo '{"ok":true,"restarted":true}' || echo '{"ok":false}'
            ;;
        *) echo '{"err":"usage"}' ;;
    esac
}

# ---------------- diag ----------------
cmd_diag() {
    _ts=$(date +%Y%m%d_%H%M%S)
    _d=$MY_EXPORT/diag_$_ts
    mkdir -p "$_d" 2>/dev/null
    cp -f "$MY_DATA/device.prop" "$_d/" 2>/dev/null
    cp -f "$MY_DATA/lab.conf" "$_d/" 2>/dev/null
    cp -f "$MY_DATA/state" "$_d/" 2>/dev/null
    sh "$MODDIR/ctl.sh" status > "$_d/status.json" 2>/dev/null
    sh "$MODDIR/calibrate.sh" rounds > "$_d/rounds.json" 2>/dev/null
    sh "$MODDIR/evidence.sh" verify > "$_d/evidence_verify.json" 2>/dev/null
    sh "$MODDIR/evidence.sh" last 30 > "$_d/evidence_last.json" 2>/dev/null
    sh "$MODDIR/loggrab.sh" list 5 > "$_d/logs.json" 2>/dev/null
    tail -n 200 "$MY_DATA/collect.log" > "$_d/collect.log" 2>/dev/null
    tail -n 100 "$MY_DATA/calib.log" > "$_d/calib.log" 2>/dev/null
    tail -n 100 "$MY_DATA/aggregate.log" > "$_d/aggregate.log" 2>/dev/null
    _out=$MY_EXPORT/moyao_diag_$_ts.tar
    if have tar; then
        ( cd "$MY_EXPORT" && tar -cf "$_out" "diag_$_ts" 2>/dev/null )
    fi
    _size=$(du -sk "$_d" 2>/dev/null | awk '{print $1}')
    printf '{"ok":true,"dir":"%s","tar":"%s","size_kb":%s}\n' "$_d" "$_out" "$(num_or "$_size" 0)"
}

# ---------------- export ----------------
cmd_export() {
    _fmt=${1:-csv}
    _ts=$(date +%Y%m%d_%H%M%S)
    case "$_fmt" in
        csv)
            _o=$MY_EXPORT/moyao_$_ts.csv
            {
                echo "ts,soc,curr_ua,volt_uv,pwr_uw,temp_dc,status,screen,bright,cpu_avg_khz,gpu_khz,charge_uah,full_uah,design_uah,cycle,en_uwh,q_uah,dchg_uwh,dchg_uah"
                for f in "$MY_DATA_DIR"/20*.log; do
                    [ -f "$f" ] && grep -v '^#' "$f"
                done | awk '{printf "%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n", $1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$12,$14,$15,$16,$17,$18,$19,$20,$21}'
            } > "$_o" 2>/dev/null
            echo "{\"ok\":true,\"file\":\"$(json_esc "$_o")\",\"lines\":$(wc -l < "$_o" 2>/dev/null | tr -d ' ')}"
            ;;
        json)
            _o=$MY_EXPORT/moyao_$_ts.json
            {
                printf '{"exported":%s,"status":' "$(now_ts)"
                sh "$MODDIR/ctl.sh" status
                printf ',"rounds":'
                sh "$MODDIR/calibrate.sh" rounds
                printf '}\n'
            } > "$_o" 2>/dev/null
            echo "{\"ok\":true,\"file\":\"$(json_esc "$_o")\"}"
            ;;
        *) echo '{"ok":false}' ;;
    esac
}

# ---------------- dispatch ----------------
# 生成静态快照到模块 webroot（APatch/KSU 的 WebUI 由 SuFilePathHandler 提供该目录，
# 页面可同源 fetch，不需要 exec、不受 mixed content 限制）
cmd_snapshot() {
    _root=$(cd "$MODDIR/.." 2>/dev/null && pwd)
    [ -z "$_root" ] && _root=/data/adb/modules/moyao_scheduler
    _dir=$_root/webroot
    [ -d "$_dir" ] || return 1
    _tmp=$_dir/.dashboard.$$
    {
        printf '{"ts":%s,"static":true,\n' "$(now_ts)"
        printf '"status":'
        sh "$MODDIR/ctl.sh" status 2>/dev/null | head -c 4000
        printf ',\n"batt":'
        sh "$MODDIR/ctl.sh" batt 2>/dev/null | head -c 2000
        printf ',\n"chip":'
        sh "$MODDIR/ctl.sh" chip 24 2>/dev/null | head -c 2000
        printf ',\n"rounds":'
        sh "$MODDIR/calibrate.sh" rounds 2>/dev/null | head -c 4000
        printf ',\n"series":'
        sh "$MODDIR/ctl.sh" series 24 200 2>/dev/null | head -c 60000
        printf ',\n"sched":'
        sh "$MODDIR/sched.sh" status 2>/dev/null | head -c 3000
        printf '}\n'
    } > "$_tmp" 2>/dev/null
    chmod 0644 "$_tmp" 2>/dev/null
    mv -f "$_tmp" "$_dir/dashboard.json" 2>/dev/null
    # JS 版本：页面用 <script src> 加载，不受 CORS 限制
    {
        printf 'window.__MOYAO_DASH = '
        cat "$_dir/dashboard.json" 2>/dev/null
        printf ';\n'
    } > "$_dir/dashboard.js.tmp" 2>/dev/null
    chmod 0644 "$_dir/dashboard.js.tmp" 2>/dev/null
    mv -f "$_dir/dashboard.js.tmp" "$_dir/dashboard.js" 2>/dev/null
    # 内嵌版本：把数据写进 index.html 的 __MOYAO_DASH__ 占位符（终极兜底）
    if [ -f "$_dir/index.tpl.html" ]; then
        awk -v d="$_dir" '
            /__MOYAO_DASH__/ {
                while ((getline line < (d "/dashboard.json")) > 0) print line
                close(d "/dashboard.json")
                next
            }
            { print }
        ' "$_dir/index.tpl.html" > "$_dir/index.html.tmp" 2>/dev/null
        chmod 0644 "$_dir/index.html.tmp" 2>/dev/null
        mv -f "$_dir/index.html.tmp" "$_dir/index.html" 2>/dev/null
    fi
    echo '{"ok":true}'
}

case "$1" in
    status)   shift; cmd_status "$@" ;;
    series)   shift; cmd_series "$@" ;;
    batt)     cmd_batt ;;
    chip)     shift; cmd_chip "$@" ;;
    rounds)   sh "$MODDIR/calibrate.sh" rounds ;;
    calib)    shift; sh "$MODDIR/calibrate.sh" "$@" ;;
    logs)     shift; sh "$MODDIR/loggrab.sh" "$@" ;;
    evidence) shift; sh "$MODDIR/evidence.sh" "$@" ;;
    ai)       shift; sh "$MODDIR/ai.sh" "$@" ;;
    tune)     shift; sh "$MODDIR/tune.sh" "$@" ;;
    hl)       shift; sh "$MODDIR/hl.sh" "$@" ;;
    sched)    shift; sh "$MODDIR/sched.sh" "$@" ;;
    apps)     shift; sh "$MODDIR/apps.sh" "$@" ;;
    config)
        shift
        case "$1" in
            get)  cfg_get "$2" "" ;;
            set)  cfg_set "$2" "$3" && echo '{"ok":true}' ;;
            list) grep -v '^#' "$MY_CONF" 2>/dev/null | grep . ;;
            *)    echo '{"err":"usage"}' ;;
        esac ;;
    sample)
        shift
        [ "$1" = "now" ] && sh "$MODDIR/collect.sh" once ;;
    daemon)   shift; cmd_daemon "$@" ;;
    diag)     cmd_diag ;;
    snapshot) cmd_snapshot ;;
    export)   shift; cmd_export "$@" ;;
    devinfo)  printf '{%s}' "$(cmd_devinfo)" ;;
    *) echo '{"err":"unknown_command"}' ;;
esac
