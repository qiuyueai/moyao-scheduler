#!/system/bin/sh
# 濹瑶调度 · 聚合（小时 / 天）与过期清理
# 用法：aggregate.sh hour|day|clean|rebuild
MODDIR=${0%/*}
. "$MODDIR/common.sh"
ensure_dirs

# 把原始采样聚合成一个 JSON 行
# $1 输入文件  $2 tag  $3 输出文件（空则打印到 stdout）
aggregate_file() {
    _in=$1; _tag=$2; _out=$3
    [ -f "$_in" ] || return 1
    awk -v tag="$_tag" '
    BEGIN{
        FS=" "; n=0
        socmin=999; socmax=-1; socsum=0
        cmin=0; cmax=0; csum=0; cn=0
        vmin=99999999; vmax=0; vsum=0; vn=0
        pmin=99999999; pmax=0; psum=0; pn=0
        tmax=-999; tsum=0; tn=0
        screen_on=0; cpu_sum=0; gpu_sum=0; fast=0
        e0=0; e1=0; q0=0; q1=0; de0=0; de1=0; dq0=0; dq1=0
        for(i=0;i<20;i++) ph[i]=0
        ts0=0; ts1=0; first_soc=-1; last_soc=-1
    }
    /^#/ { next }
    NF < 27 { next }
    {
        ts=$1+0; soc=$2+0; curr=$3+0; volt=$4+0; pwr=$5+0; temp=$6+0; screen=$8+0
        cpuavg=$10+0; gpu=$12+0; en=$18+0; q=$19+0; de=$20+0; dq=$21+0; flag=$26+0
        if(n==0){ ts0=ts; first_soc=soc; e0=en; q0=q; de0=de; dq0=dq }
        ts1=ts; last_soc=soc; e1=en; q1=q; de1=de; dq1=dq
        n++
        if(soc<socmin) socmin=soc
        if(soc>socmax) socmax=soc
        socsum+=soc
        if(curr<cmin) cmin=curr
        if(curr>cmax) cmax=curr
        csum+=curr; cn++
        if(volt>0){ if(volt<vmin) vmin=volt; if(volt>vmax) vmax=volt; vsum+=volt; vn++ }
        p=pwr; if(p<0) p=-p
        if(p<pmin) pmin=p
        if(p>pmax) pmax=p
        psum+=p; pn++
        b=int(p/50000); if(b>19) b=19; if(b<0) b=0; ph[b]++
        if(temp>tmax) tmax=temp
        tsum+=temp; tn++
        if(screen==1) screen_on++
        cpu_sum+=cpuavg; gpu_sum+=gpu
        if(int(flag/8)%2==1) fast++
    }
    END{
        if(n==0){ printf "{\"tag\":\"%s\",\"n\":0}\n", tag; exit }
        avg_soc=socsum/n
        avg_c=(cn>0)?csum/cn:0
        avg_v=(vn>0)?vsum/vn:0
        avg_p=(pn>0)?psum/pn:0
        avg_t=(tn>0)?tsum/tn:0
        target=int(n*0.95); acc=0; p95=pmax
        for(i=0;i<20;i++){ acc+=ph[i]; if(acc>=target){ p95=(i+1)*50000; break } }
        printf "{\"tag\":\"%s\",\"n\":%d,\"ts0\":%d,\"ts1\":%d,\"soc\":{\"min\":%d,\"max\":%d,\"avg\":%.1f,\"first\":%d,\"last\":%d},\"curr\":{\"min\":%d,\"max\":%d,\"avg\":%.0f},\"volt\":{\"min\":%d,\"max\":%d,\"avg\":%.0f},\"pwr\":{\"min\":%d,\"max\":%d,\"avg\":%.0f,\"p95\":%d},\"temp\":{\"avg\":%.1f,\"max\":%.1f},\"en_uwh\":%d,\"q_uah\":%d,\"dchg_uwh\":%d,\"dchg_uah\":%d,\"screen_pct\":%.0f,\"cpu_avg_khz\":%.0f,\"gpu_avg_khz\":%.0f,\"fast\":%d}\n", \
            tag, n, ts0, ts1, socmin, socmax, avg_soc, first_soc, last_soc, \
            cmin, cmax, avg_c, vmin, vmax, avg_v, pmin, pmax, avg_p, p95, \
            avg_t, tmax, e1-e0, q1-q0, de1-de0, dq1-dq0, \
            screen_on*100.0/n, cpu_sum/n, gpu_sum/n, fast
    }'
}

cmd_hour() {
    _now=$(now_ts)
    _hs=$(( _now / 3600 * 3600 ))
    _he=$(( _hs + 3600 ))
    _tag=$(date -d "@$_hs" +%Y%m%d_%H 2>/dev/null || date +%Y%m%d_%H)
    _src=$MY_DATA_DIR/$(date +%Y%m%d).log
    _out=$MY_HOURLY/$_tag.json
    [ -f "$_src" ] || return 0
    _tmp=$MY_DATA_DIR/.slice.$$
    awk -v a="$_hs" -v b="$_he" '/^#/{next} { if($1+0>=a && $1+0<b) print }' "$_src" > "$_tmp" 2>/dev/null
    _n=$(grep -vc '^#' "$_tmp" 2>/dev/null)
    if [ "${_n:-0}" -gt 0 ]; then
        aggregate_file "$_tmp" "$_tag" "$_out"
        chmod 0644 "$_out" 2>/dev/null
    fi
    rm -f "$_tmp"
}

cmd_day() {
    _d=$(date +%Y%m%d)
    _src=$MY_DATA_DIR/$_d.log
    _out=$MY_DAILY/$_d.json
    [ -f "$_src" ] || return 0
    aggregate_file "$_src" "$_d" "$_out"
    chmod 0644 "$_out" 2>/dev/null
}

cmd_clean() {
    _keep=$(cfg_get RETENTION_DAYS 120)
    if have find; then
        find "$MY_DATA_DIR" -maxdepth 1 -name '20*.log' -mtime +"$_keep" -delete 2>/dev/null
        find "$MY_HOURLY" -name '20*.json' -mtime +$((_keep * 3)) -delete 2>/dev/null
        find "$MY_DAILY" -name '20*.json' -mtime +$((_keep * 3)) -delete 2>/dev/null
        _lk=$(cfg_get LOG_KEEP 20)
        find "$MY_LOGS" -maxdepth 1 -type d -mtime +"$_lk" -exec rm -rf {} + 2>/dev/null
        find "$MY_EVENTS" -name '20*.log' -mtime +180 -delete 2>/dev/null
    fi
    _sz=$(du -sk "$MY_DATA_DIR" 2>/dev/null | awk '{print $1}')
    [ -n "$_sz" ] && printf '%s data_kb=%s\n' "$(now_ts)" "$_sz" >> "$MY_DATA/usage.log"
}

cmd_rebuild() {
    rm -f "$MY_HOURLY"/*.json "$MY_DAILY"/*.json 2>/dev/null
    for f in "$MY_DATA_DIR"/20*.log; do
        [ -f "$f" ] || continue
        _d=$(basename "$f" .log)
        aggregate_file "$f" "$_d" "$MY_HOURLY/${_d}_all.json"
    done
    cmd_clean
    echo '{"ok":true}'
}

case "$1" in
    hour)    cmd_hour ;;
    day)     cmd_day ;;
    clean)   cmd_clean ;;
    rebuild) cmd_rebuild ;;
    *) echo "usage: aggregate.sh hour|day|clean|rebuild" ;;
esac
