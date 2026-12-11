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
        _g=$12+0; if(_g>1000000) _g=_g/1000
        # $7 是 status：Charging/Full 记为 1，用于图上画"接电"色带
        if ($7 ~ /Charging|Full/) { sum_chg[b]+=1 } else { sum_chg[b]+=0 }
        sum_cpu[b]+=$10; sum_gpu[b]+=_g; sum_volt[b]+=$4
        sum_gl[b]+=$13; sum_mem[b]+=$23; sum_scr[b]+=$8; sum_bri[b]+=$9
        tsb[b]=ts
        if(!(b in seen)){ seen[b]=1; order[++k]=b }
    }
    END{
        for(i=1;i<=k;i++) for(j=i+1;j<=k;j++) if(order[j]<order[i]){ x=order[i]; order[i]=order[j]; order[j]=x }
        for(i=1;i<=k;i++){
            b=order[i]
            printf "%s[%d,%.0f,%.0f,%.0f,%.1f,%.0f,%.0f,%.3f,%.0f,%.1f,%d,%d,%d]", (i>1?",":""), tsb[b], \
                (cnt[b]>0?sum_soc[b]/cnt[b]:0), (cnt[b]>0?sum_curr[b]/cnt[b]/1000:0), \
                (cnt[b]>0?sum_pwr[b]/cnt[b]/1000:0), (cnt[b]>0?sum_temp[b]/cnt[b]/10:0), \
                (cnt[b]>0?sum_cpu[b]/cnt[b]/1000:0), (cnt[b]>0?sum_gpu[b]/cnt[b]/1000:0), \
                (cnt[b]>0?sum_volt[b]/cnt[b]/1000000:0), \
                (cnt[b]>0?sum_gl[b]/cnt[b]:0), (cnt[b]>0?sum_mem[b]/cnt[b]/1048576:0), \
                (cnt[b]>0 && sum_scr[b]/cnt[b] > 0.5 ? 1 : 0), (cnt[b]>0?sum_bri[b]/cnt[b]:0), \
                (cnt[b]>0 && sum_chg[b] > cnt[b]*0.5 ? 1 : 0)
        }
    }' "$MY_DATA_DIR"/20*.log
    printf '],"apps":['
    # 前台应用时间线（只取本时段内的切换点）
    if [ -f "$MY_DATA/fg.log" ]; then
        awk -v from="$_from" -F'|' '
            $1+0 >= from {
                if ($2 != last) { printf "%s{\"ts\":%s,\"pkg\":\"%s\"}", (n++?",":""), $1, $2; last=$2 }
            }
        ' "$MY_DATA/fg.log" 2>/dev/null
    fi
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
    # 动态字段优先：机型/品牌/SoC 每次都重新算，避免 device.prop 里的静态值过时
    _dv_model=$(getprop ro.product.model 2>/dev/null)
    [ -z "$_dv_model" ] && _dv_model=$(getprop ro.product.device 2>/dev/null)
    _dv_brand=$(getprop ro.product.brand 2>/dev/null)
    [ -z "$_dv_brand" ] && _dv_brand=$(getprop ro.product.manufacturer 2>/dev/null)
    _dv_soc=$(soc_family 2>/dev/null)
    _dv_name=$(device_name 2>/dev/null)
    [ -z "$_dv_name" ] && _dv_name="$_dv_brand $_dv_model"

    printf '"model":"%s","brand":"%s","device":"%s","soc_hint":"%s"' \
        "$(json_esc "$_dv_model")" "$(json_esc "$_dv_brand")" \
        "$(json_esc "$_dv_name")" "$(json_esc "$_dv_soc")"

    # 其余来自 device.prop（跳过上面已给的、以及旧的 soc_hint）
    if [ -f "$MY_DATA/device.prop" ]; then
        awk -F= 'NF==2{
            k=$1; v=$2; gsub(/"/,"",v)
            if (k=="soc_hint"||k=="model"||k=="brand"||k=="device") next
            printf ",\"%s\":\"%s\"", k, v
        }' "$MY_DATA/device.prop" 2>/dev/null
    fi

    # 额外硬件信息
    printf ',"cores":%s,"mem_kb":%s' \
        "$(grep -c ^processor /proc/cpuinfo 2>/dev/null || echo 0)" \
        "$(awk '/MemTotal/{print $2}' /proc/meminfo 2>/dev/null || echo 0)"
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

# 功率 / 续航 / 芯片估算（只用放电样本，避免充电时把"流入功率"当成"整机功耗"）
cmd_power() {
    _f=$MY_DATA/data/$(date +%Y%m%d).log
    if [ ! -f "$_f" ]; then echo '{"ok":false,"err":"no_data"}'; return 1; fi

    # 当前样本
    _cur=$(awk '
        /^#/ || NF < 20 { next }
        { ts=$1; soc=$2; curr=$3; volt=$4; pwr=$5; temp=$6; status=$7; scr=$8; cpu=$10; gpu=$12 }
        END {
            if (ts == "") { print "0|0|0|0|0||0|0|0"; exit }
            printf "%s|%.0f|%.0f|%.0f|%.0f|%s|%.0f|%.0f|%.0f\n", ts, soc, curr, volt, pwr, status, temp, cpu, gpu
        }
    ' "$_f" 2>/dev/null)
    _ts=$(printf '%s' "$_cur" | cut -d'|' -f1)
    _soc=$(printf '%s' "$_cur" | cut -d'|' -f2)
    _curr=$(printf '%s' "$_cur" | cut -d'|' -f3)
    _volt=$(printf '%s' "$_cur" | cut -d'|' -f4)
    _pwr=$(printf '%s' "$_cur" | cut -d'|' -f5)
    _status=$(printf '%s' "$_cur" | cut -d'|' -f6)
    _temp=$(printf '%s' "$_cur" | cut -d'|' -f7)
    _cpu=$(printf '%s' "$_cur" | cut -d'|' -f8)
    _gpu=$(printf '%s' "$_cur" | cut -d'|' -f9)

    # 放电样本分位（排除充电/满电）
    _stat=$(awk '
        /^#/ || NF < 20 { next }
        {
            st=$7; p=$5
            if (st ~ /Charging|Full|Not charging/) next
            if (p < 0) p = -p
            if (p <= 0) next
            a[++n] = p
            sp += p
            if ($8 > 0) { sa[++sn] = p }
            if ($8 == 0) { da[++dn] = p }
        }
        function q(arr, m, qq,   i,j,tmp,k) {
            if (m <= 0) return -1
            for (i = 2; i <= m; i++) { tmp = arr[i]; for (j = i-1; j >= 1 && arr[j] > tmp; j--) arr[j+1] = arr[j]; arr[j+1] = tmp }
            k = int(m * qq); if (k < 1) k = 1; if (k > m) k = m
            return arr[k]
        }
        END {
            if (n == 0) { print "-1|-1|-1|-1|-1|0|0|-1|-1"; exit }
            med = q(a, n, 0.5)
            p25 = q(a, n, 0.25)
            p75 = q(a, n, 0.75)
            smed = q(sa, sn, 0.5)
            dmed = q(da, dn, 0.5)
            printf "%.0f|%.0f|%.0f|%.0f|%.0f|%d|%d|%.0f|%.0f\n", med, p25, p75, (sp/n), n, sn, dn, smed, dmed
        }
    ' "$_f" 2>/dev/null)
    _med=$(printf '%s' "$_stat" | cut -d'|' -f1)
    _p25=$(printf '%s' "$_stat" | cut -d'|' -f2)
    _p75=$(printf '%s' "$_stat" | cut -d'|' -f3)
    _avg=$(printf '%s' "$_stat" | cut -d'|' -f4)
    _n=$(printf '%s' "$_stat" | cut -d'|' -f5)
    _smed=$(printf '%s' "$_stat" | cut -d'|' -f8)
    _dmed=$(printf '%s' "$_stat" | cut -d'|' -f9)

    # 电池剩余能量（Wh） = 电荷(Ah) × 电压(V)
    _full=$(awk 'NR==1{for(i=1;i<=NF;i++) if($i=="full_uah"){print i; exit}}' "$_f" 2>/dev/null)
    # 用当前采样里的 full（第 15 列）
    _fulluah=$(awk '/^#/ || NF < 20 { next } { f=$15 } END { print f+0 }' "$_f" 2>/dev/null)
    # 双电芯：full_uah 是两芯总容量、volt 是两芯总电压，直接相乘会把能量算成 2 倍。
    # 用单芯标称电压 3.85V 估算（与厂商标称能量一致）。
    _cells=$(detect_cells 2>/dev/null)
    [ -z "$_cells" ] && _cells=1
    # 采样记录里的 cells 与自动识别不一致时，以自动/手动识别为准
    _enuwh=$(awk '/^#/ || NF < 20 { next } { e=$18 } END { print e+0 }' "$_f" 2>/dev/null)
    # energy_wh = 当前"剩余"能量（容量 × 单芯标称电压），不是累计放电量
    _wh=$(awk -v f="$_fulluah" -v soc="$_soc" 'BEGIN{
        if (f <= 0 || soc <= 0) { print "0"; exit }
        printf "%.2f", (f/1000000.0*(soc/100.0))*3.85
    }' 2>/dev/null)
    # 累计放电能量单独输出
    _enwh_total=$(awk -v e="$_enuwh" 'BEGIN{ printf "%.2f", e/1000000.0 }' 2>/dev/null)

    _avail=""
    _alo=""
    _ahi=""
    _chip=""
    _chipok=false
    if [ "$_med" -gt 0 ] 2>/dev/null; then
        _avail=$(awk -v wh="$_wh" -v p="$_med" 'BEGIN{ if (p<=0){print 0; exit} printf "%.1f", wh/(p/1000000.0) }')
        _ahi=$(awk -v wh="$_wh" -v p="$_p25" 'BEGIN{ if (p<=0){print 0; exit} printf "%.1f", wh/(p/1000000.0) }')
        _alo=$(awk -v wh="$_wh" -v p="$_p75" 'BEGIN{ if (p<=0){print 0; exit} printf "%.1f", wh/(p/1000000.0) }')
        # 芯片估算：放电时 = 整机功率 - 熄屏基线；充电时无意义
        if [ "$_dmed" -gt 0 ] 2>/dev/null; then
            _chip=$((_med - _dmed))
            [ "$_chip" -lt 0 ] && _chip=$_med
            _chipok=true
        fi
    fi

    _charging=false
    case "$_status" in *Charging*|*Full*) _charging=true ;; esac
    # 功率取绝对值：充电瞬间电流可能为负，避免 UI 显示 -0.07W
    _pwr_abs=$(awk -v p="$_pwr" 'BEGIN{ if(p<0)p=-p; print p }')
    _pwr_in=0
    _pwr_out=0
    if [ "$_charging" = "true" ]; then
        _pwr_in=$_pwr_abs
    else
        _pwr_out=$_pwr_abs
    fi

    printf '{"ok":true,"ts":%s,"soc":%s,"volt_uv":%s,"curr_ua":%s,"status":"%s","temp_dc":%s,"cpu_khz":%s,"gpu_khz":%s,\n' \
        "${_ts:-0}" "${_soc:-0}" "${_volt:-0}" "${_curr:-0}" "$(json_esc "$_status")" "${_temp:-0}" "${_cpu:-0}" "${_gpu:-0}"
    _cv=$(( ${_volt:-0} / (${_cells:-1}) ))
    _csrc=auto
    case "$(cfg_get BATT_CELLS auto)" in 1|2|3) _csrc=manual ;; esac
    _vok=true
    cells_volt_ok "${_volt:-0}" "${_cells:-1}" || _vok=false
    printf '"charging":%s,"pwr_in_uw":%s,"pwr_out_uw":%s,"energy_wh":%s,"cells":%s,"cells_source":"%s","nominal_wh":%s,\n' \
        "$_charging" "${_pwr_in:-0}" "${_pwr_out:-0}" "${_wh:-0}" "${_cells:-1}" "$_csrc" \
        "$(awk -v f="$_fulluah" 'BEGIN{ printf "%.2f", f/1000000.0*3.85 }' 2>/dev/null)"
    printf '"cell_volt_uv":%s,"volt_ok":%s,"en_wh_total":%s,\n' "$_cv" "$_vok" "${_enwh_total:-0}"
    printf '"dischg":{"samples":%s,"median_uw":%s,"p25_uw":%s,"p75_uw":%s,"avg_uw":%s,"screen_median_uw":%s,"idle_median_uw":%s},\n' \
        "${_n:-0}" "${_med:--1}" "${_p25:--1}" "${_p75:--1}" "${_avg:--1}" "${_smed:--1}" "${_dmed:--1}"
    printf '"avail_h":%s,"avail_h_lo":%s,"avail_h_hi":%s,"chip_est_uw":%s,"chip_valid":%s}\n' \
        "${_avail:-null}" "${_alo:-null}" "${_ahi:-null}" "${_chip:-null}" "$_chipok"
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
    profile) shift; sh "$MODDIR/profile.sh" "$@" ;;
    bench)   shift; sh "$MODDIR/bench.sh" "$@" ;;
    stress)  shift; sh "$MODDIR/stress.sh" "$@" ;;
    autotune) shift; sh "$MODDIR/autotune.sh" "$@" ;;
    thermal) shift; sh "$MODDIR/thermal.sh" "$@" ;;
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
    httpd)   shift; sh "$MODDIR/httpd.sh" "$@" ;;
    daemon)   shift; cmd_daemon "$@" ;;
    diag)     cmd_diag ;;
    power)    cmd_power ;;
    battery)  shift; sh "$MODDIR/battery.sh" "$@" ;;
    rules)    shift; sh "$MODDIR/rules.sh" "$@" ;;
    jank)     shift; sh "$MODDIR/jank.sh" "$@" ;;
    integrity) shift; sh "$MODDIR/integrity.sh" "$@" ;;
    selfcheck) shift; sh "$MODDIR/selfcheck.sh" "$@" ;;
    verify)    shift; sh "$MODDIR/verify.sh" "$@" ;;
    charge)   shift; sh "$MODDIR/charge.sh" "$@" ;;
    snapshot) cmd_snapshot ;;
    export)   shift; cmd_export "$@" ;;
    devinfo)  printf '{%s}' "$(cmd_devinfo)" ;;
    *) echo '{"err":"unknown_command"}' ;;
esac
