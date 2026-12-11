#!/system/bin/sh
# 濹瑶调度 · 采集守护 / 单次采样  (v1.1)
# 用法：
#   collect.sh daemon        常驻采样循环（单实例）
#   collect.sh once          立即采样一次（打印一行）
#   collect.sh event <type> [detail]
MODDIR=${0%/*}
. "$MODDIR/common.sh"

ensure_dirs

STATE=$MY_DATA/state
[ -f "$STATE" ] || : > "$STATE"

# STALE_LOCK_CLEAN：只清理旧的 state 锁（旧版 mkdir 锁清理失败会残留）
# 注意：绝不能在这里删 .lock_daemon，否则会绕过单实例检查
rm -rf "$MY_DATA/.lock_state" 2>/dev/null

state_get() { [ -f "$STATE" ] && sed -n "s/^$1=//p" "$STATE" 2>/dev/null | tail -n1; }
state_set() {
    _k=$1; _v=$2
    [ -f "$STATE" ] || : > "$STATE"
    if grep -q "^$_k=" "$STATE" 2>/dev/null; then
        sed "s|^$_k=.*|$_k=$_v|" "$STATE" > "$STATE.tmp" 2>/dev/null && mv -f "$STATE.tmp" "$STATE"
    else
        printf '%s=%s\n' "$_k" "$_v" >> "$STATE"
    fi
}

state_commit() {
    # 一次 awk 批量更新多个键（替代 N 次 sed），用法：state_commit "k=v" "k2=v2" ...
    printf '%s\n' "$@" > "$STATE.new" 2>/dev/null
    awk -F= '
        NR==FNR { new[$1]=$2; order[++n]=$1; next }
        {
            k=$1
            if (k in new) { print k"="new[k]; used[k]=1 }
            else print
        }
        END {
            for (i=1;i<=n;i++) { k=order[i]; if (!(k in used)) print k"="new[k] }
        }
    ' "$STATE.new" "$STATE" > "$STATE.tmp" 2>/dev/null && mv -f "$STATE.tmp" "$STATE"
    rm -f "$STATE.new"
}

logf() {
    printf '[%s] %s\n' "$(date '+%m-%d %H:%M:%S')" "$*" >> "$MY_DATA/collect.log"
    _sz=$(wc -l < "$MY_DATA/collect.log" 2>/dev/null)
    if [ "${_sz:-0}" -gt 4000 ]; then
        tail -n 2000 "$MY_DATA/collect.log" > "$MY_DATA/collect.log.tmp" && mv -f "$MY_DATA/collect.log.tmp" "$MY_DATA/collect.log"
    fi
}

append_event() {
    _type=$1; _detail=$2
    ensure_dirs
    _f=$MY_EVENTS/$(date +%Y%m).log
    printf '%s %s %s\n' "$(now_ts)" "$_type" "$(printf '%s' "$_detail" | tr ' ' '_')" >> "$_f"
    if [ "$(cfg_get EVIDENCE 1)" = "1" ]; then
        sh "$MODDIR/evidence.sh" append "$_type" "$_detail" >/dev/null 2>&1
    fi
}

HEADER='#moyao tsv v2 ts soc curr_ua volt_uv pwr_uw temp_dc status screen bright cpu_avg_khz cpu_max_khz gpu_khz gpu_load charge_uah full_uah design_uah cycle en_uwh_tot q_uah_tot dchg_uwh dchg_uah load1x100 mem_kb procs cells flag dt base_uw curr_raw_ua pwr_ref_uw unit_scale'

do_sample() {
    _ts=$(now_ts)
    # 电池与系统快照并行（各 0.4~0.8s，串行会叠加）
    _bf=$MY_DATA/.snap_b.$$
    _sf=$MY_DATA/.snap_s.$$
    batt_snapshot > "$_bf" 2>/dev/null &
    _pb=$!
    sys_snapshot > "$_sf" 2>/dev/null &
    _ps=$!
    wait "$_pb" 2>/dev/null
    wait "$_ps" 2>/dev/null
    _snap=$(cat "$_bf" 2>/dev/null)
    _sysraw=$(cat "$_sf" 2>/dev/null)
    rm -f "$_bf" "$_sf"
    [ -z "$_snap" ] && { logf "battery snapshot failed"; return 1; }
    eval "$(printf '%s\n' "$_snap" | sed 's/^/B_/')"

    _volt=$(numz "${B_volt_uv:-0}")
    _curr=$(numz "${B_curr_ua:-0}")
    _curr_raw=$(numz "${B_curr_raw_ua:-0}")
    _pwr=$(numz "${B_pwr_uw:-0}")
    _pwr_ref=$(numz "${B_pwr_ref_uw:-0}")
    _soc=$(numz "${B_soc:-0}")
    _cc=$(numz "${B_charge_uah:-0}")
    _full=$(numz "${B_full_uah:-0}")
    _des=$(numz "${B_design_uah:-0}")
    _cycle=$(numz "${B_cycle:-0}")
    _temp=$(numz "${B_temp_dc:-0}")
    _status="${B_status:-Unknown}"
    _health="${B_health:-Unknown}"
    _cells=$(numz "${B_cells:-1}")
    _uscale=$(numz "${B_unit_scale:-1}")

    eval "$(printf '%s\n' "$_sysraw" | sed 's/^/S_/')"
    _cpuavg=$(numz "${S_cpu_avg_khz:-0}")
    _cpumax=$(numz "${S_cpu_max_khz:-0}")
    _gpu=$(numz "${S_gpu_khz:-0}")
    _gpuload=$(numz "${S_gpu_load:-0}")
    _screen=$(numz "${S_screen:-0}")
    _bright=$(numz "${S_bright:-0}")
    _load=$(numz "${S_load1_x100:-0}")
    _mem=$(numz "${S_mem_avail_kb:-0}")
    _procs=$(numz "${S_procs:-0}")

    _last=$(state_get last_ts); [ -z "$_last" ] && _last=$_ts
    _dt=$((_ts - _last)); [ "$_dt" -lt 0 ] && _dt=0; [ "$_dt" -gt 600 ] && _dt=600

    _de=$(numz "$(state_get en_uwh)")
    _dq=$(numz "$(state_get q_uah)")
    _dce=$(numz "$(state_get dchg_uwh)")
    _dcq=$(numz "$(state_get dchg_uah)")
    _lastp=$(state_get last_pwr); [ -z "$_lastp" ] && _lastp=$_pwr

    # 梯形积分：dE = (P_prev + P_now)/2 × dt
    _pwravg=$(( (_lastp + _pwr) / 2 ))
    _de=$((_de + _pwravg * _dt / 3600))
    _dq=$((_dq + _curr * _dt / 3600))
    if [ "$_curr" -lt 0 ]; then
        # 放电能量取绝对值累加（充电→放电切换瞬间 pwravg 可能为负）
        _pa=$_pwravg; [ "$_pa" -lt 0 ] && _pa=$((-_pa))
        _dce=$((_dce + _pa * _dt / 3600))
        _dcq=$((_dcq + (-_curr) * _dt / 3600))
    fi

    # 熄屏基线：用最近熄屏样本的 P10 估计（比固定 0 更真实）
    _base=$(state_get baseline_uw); [ -z "$_base" ] && _base=0
    if [ "$_screenv" = "0" ] && [ "$_pwrv" -gt 0 ] 2>/dev/null; then
        printf '%s\n' "$_pwrv" >> "$MY_DATA/.idle_samples" 2>/dev/null
        _ic=$(wc -l < "$MY_DATA/.idle_samples" 2>/dev/null | tr -d ' ')
        if [ "${_ic:-0}" -ge 30 ]; then
            _base=$(sort -n "$MY_DATA/.idle_samples" 2>/dev/null | awk -v n="$_ic" 'NR==int(n*0.1)+1{print; exit}')
            [ -z "$_base" ] && _base=0
            state_set baseline_uw "$_base"
            tail -n 60 "$MY_DATA/.idle_samples" > "$MY_DATA/.idle_samples.tmp" 2>/dev/null
            mv -f "$MY_DATA/.idle_samples.tmp" "$MY_DATA/.idle_samples" 2>/dev/null
        fi
    fi

    # 一次性修正：历史版本可能写入负的放电能量
    if [ "$(state_get dchg_fix_v2)" != "1" ]; then
        [ "$_dce" -lt 0 ] && _dce=0
        [ "$_dcq" -lt 0 ] && _dcq=0
        state_set dchg_fix_v2 1
    fi
    [ "$_dce" -lt 0 ] && _dce=0
    [ "$_dcq" -lt 0 ] && _dcq=0

    # flag: 1 充电 2 满 4 亮屏 8 快采 16 标定 32 交流
    _flag=0
    case "$_status" in
        Charging*) _flag=$((_flag | 1)) ;;
        Full*)     _flag=$((_flag | 1 | 2)) ;;
    esac
    [ "$_screen" = "1" ] && _flag=$((_flag | 4))

    # 状态变化事件
    _prev_status=$(state_get prev_status)
    if [ "$_status" != "$_prev_status" ]; then
        case "$_status" in
            Charging*)    append_event plug "$_status" ;;
            Discharging*) append_event unplug "$_status" ;;
            Full*)        append_event full "soc=$_soc" ;;
            Not*)         append_event notchg "$_status" ;;
        esac
        state_set prev_status "$_status"
    fi
    _prev_screen=$(state_get prev_screen)
    if [ "$_screen" != "$_prev_screen" ]; then
        [ "$_screen" = "1" ] && append_event screen_on "" || append_event screen_off ""
        state_set prev_screen "$_screen"
    fi

    _day=$(today)
    _file=$MY_DATA_DIR/$_day.log
    if [ ! -f "$_file" ]; then
        printf '%s\n' "$HEADER" > "$_file"
        chmod 0644 "$_file" 2>/dev/null
    fi

    printf '%s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s\n' \
        "$_ts" "$_soc" "$_curr" "$_volt" "$_pwr" "$_temp" "$_status" "$_screen" "$_bright" \
        "$_cpuavg" "$_cpumax" "$_gpu" "$_gpuload" "$_cc" "$_full" "$_des" "$_cycle" \
        "$_de" "$_dq" "$_dce" "$_dcq" "$_load" "$_mem" "$_procs" "$_cells" "$_flag" "$_dt" "$_base" \
        "$_curr_raw" "$_pwr_ref" "$_uscale" >> "$_file"

    _prev_samples=$(numz "$(state_get samples)")
    state_commit \
        "last_ts=$_ts" \
        "last_pwr=$_pwr" \
        "en_uwh=$_de" \
        "q_uah=$_dq" \
        "dchg_uwh=$_dce" \
        "dchg_uah=$_dcq" \
        "last_soc=$_soc" \
        "last_status=$_status" \
        "curr_sign=$(numz "${B_curr_sign:-1}")" \
        "unit_scale=$_uscale" \
        "samples=$((_prev_samples + 1))"

    # 基线功耗（滚动 P5）：最近 200 个样本的 V×I，取最小值附近
    if [ $((_prev_samples % 60)) -eq 0 ] && [ "$_pwr" -gt 0 ]; then
        _bf=$MY_DATA/.baseline_samples
        printf '%s\n' "$_pwr" >> "$_bf"
        _n=$(wc -l < "$_bf" 2>/dev/null); _n=$(numz "$_n")
        if [ "$_n" -ge 120 ]; then
            _base_new=$(sort -n "$_bf" | awk 'NR==6{print; exit}')
            [ -n "$_base_new" ] && state_set baseline_uw "$_base_new"
            tail -n 120 "$_bf" > "$_bf.tmp" && mv -f "$_bf.tmp" "$_bf"
        fi
    fi

    # 标定联动（后台异步，不阻塞采样；标定内部用锁保护 active 文件）
    if [ -f "$MODDIR/calibrate.sh" ]; then
        ( sh "$MODDIR/calibrate.sh" tick "$_soc" "$_status" "$_cc" "$_volt" "$_curr" "$_temp" "$_ts" >> "$MY_DATA/calib.log" 2>&1 ) &
    fi

    printf '%s %s %s %s %s %s %s\n' "$_ts" "$_soc" "$_status" "$_de" "$_dq" "$_dce" "$_dcq"
    return 0
}

next_interval() {
    _iv=$(cfg_get INTERVAL 60)
    _fi=$(cfg_get FAST_INTERVAL 10)
    _fast_chg=$(cfg_get FAST_WHEN_CHARGING 1)
    _fast_scr=$(cfg_get FAST_WHEN_SCREEN_ON 1)
    _status=$(state_get last_status)
    _screen=$(state_get prev_screen)
    _ret=$_iv
    case "$_status" in
        Charging*|Full*) [ "$_fast_chg" = "1" ] && _ret=$_fi ;;
    esac
    [ "$_screen" = "1" ] && [ "$_fast_scr" = "1" ] && _ret=$_fi
    printf '%s' "$_ret"
}

cmd_daemon() {
    # 单实例：pidfile 校验（比目录锁可靠，锁被误删也不会起双实例）
    _pidf=$MY_DATA/run.pid
    if [ -f "$_pidf" ]; then
        _old=$(cat "$_pidf" 2>/dev/null | tr -d ' \r\n')
        if [ -n "$_old" ] && kill -0 "$_old" 2>/dev/null; then
            logf "already running pid=$_old, exit"
            exit 0
        fi
    fi
    echo $$ > "$_pidf"
    if ! lock_acquire daemon 0; then
        logf "lock busy, but continuing with pidfile guard"
    fi
    trap 'rm -f "$MY_DATA/run.pid"; lock_release daemon; exit 0' INT TERM HUP
    logf "daemon start pid=$$"
    append_event daemon_start "ver=1.1.0"

    _last_hour=""; _last_day=""; _prev_samples_now=0
    while :; do
        _t0=$(now_ts)
        do_sample >/dev/null 2>&1
        _prev_samples_now=$((_prev_samples_now + 1))
        # 日志滚动：只保留最近 30 天
        if [ $(( _prev_samples_now % 60 )) -eq 0 ]; then
            _cut=$(date -d "-30 days" +%Y%m%d 2>/dev/null)
            if [ -n "$_cut" ]; then
                for _old in "$MY_DATA/data"/[0-9]*.log; do
                    [ -f "$_old" ] || continue
                    _od=$(basename "$_old" .log)
                    if [ "$_od" -lt "$_cut" ] 2>/dev/null; then rm -f "$_old"; fi
                done
            fi
        fi
        # 规则引擎：每 12 次采样（约 2 分钟）评估一次
        if [ $(( _prev_samples_now % 12 )) -eq 0 ] && [ -f "$MODDIR/rules.sh" ]; then
            ( sh "$MODDIR/rules.sh" tick >/dev/null 2>&1 ) &
        fi
        # 充电策略：每 15 次采样（约 2.5 分钟）套用一次（仅充电时生效）
        if [ $(( _prev_samples_now % 15 )) -eq 0 ] && [ -f "$MODDIR/charge.sh" ]; then
            ( sh "$MODDIR/charge.sh" apply >/dev/null 2>&1 ) &
        fi
        # 前台应用采样：每 3 次（约 30s）记录一次，供功率图叠加"应用占用"
        if [ $(( _prev_samples_now % 3 )) -eq 0 ]; then
            ( _f=$(dumpsys activity activities 2>/dev/null | grep -m1 'ResumedActivity' | sed 's/.*u0 //;s/ .*//')
              _fp=${_f%%/*}
              [ -n "$_fp" ] && printf '%s|%s\n' "$(now_ts)" "$_fp" >> "$MY_DATA/fg.log" 2>/dev/null
              _fl=$(wc -l < "$MY_DATA/fg.log" 2>/dev/null | tr -d ' ')
              if [ "${_fl:-0}" -gt 3000 ]; then
                  tail -n 1500 "$MY_DATA/fg.log" > "$MY_DATA/fg.log.tmp" 2>/dev/null
                  mv -f "$MY_DATA/fg.log.tmp" "$MY_DATA/fg.log" 2>/dev/null
              fi
            ) &
        fi
        # 接管模式：每 30 次采样维护一次限频解除
        if [ $(( _prev_samples_now % 30 )) -eq 0 ] && [ -f "$MODDIR/thermal.sh" ]; then
            ( sh "$MODDIR/thermal.sh" takeover maintain >/dev/null 2>&1 ) &
        fi
        # 夜间 AI 自动调试：每 30 次采样（约 5 分钟）检查一次条件
        if [ $(( _prev_samples_now % 30 )) -eq 0 ] && [ -f "$MODDIR/autotune.sh" ]; then
            ( sh "$MODDIR/autotune.sh" tick >/dev/null 2>&1 ) &
        fi
        # 场景自动切档：每 2 次采样（约 20s）检测前台并按映射切换
        if [ $(( _prev_samples_now % 2 )) -eq 1 ] && [ -f "$MODDIR/sched.sh" ]; then
            ( sh "$MODDIR/sched.sh" tick >/dev/null 2>&1 ) &
        fi

        _h=$(hour_tag)
        if [ "$_h" != "$_last_hour" ]; then
            _last_hour=$_h
            sh "$MODDIR/aggregate.sh" hour >> "$MY_DATA/aggregate.log" 2>&1
        fi
        _d=$(today)
        if [ "$_d" != "$_last_day" ]; then
            _last_day=$_d
            sh "$MODDIR/aggregate.sh" day >> "$MY_DATA/aggregate.log" 2>&1
            sh "$MODDIR/aggregate.sh" clean >> "$MY_DATA/aggregate.log" 2>&1
        fi

        # 时间对齐：扣掉本轮耗时，避免间隔漂移
        _el=$(( $(now_ts) - _t0 ))
        _sleep=$(next_interval)
        _sleep=$(( _sleep - _el ))
        [ "$_sleep" -lt 2 ] && _sleep=2
        sleep "$_sleep"
    done
}

case "$1" in
    daemon) cmd_daemon ;;
    once)   do_sample ;;
    event)  shift; append_event "$1" "$2" ;;
    *)      do_sample ;;
esac
