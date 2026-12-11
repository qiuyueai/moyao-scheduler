#!/system/bin/sh
# 濹瑶调度 · 容量标定状态机（20 轮 × 满充→放电至 5%）
# 用法：
#   calibrate.sh tick <soc> <status> <charge_uah> <volt_uv> <curr_ua> <temp_dc> <ts>
#   calibrate.sh status | start | stop | reset | rounds
MODDIR=${0%/*}
. "$MODDIR/common.sh"
ensure_dirs

ACTIVE=$MY_CALIB/active
ROUNDS=$MY_CALIB/rounds.jsonl        # 每行一个 round 对象（避免数组拼接损坏）
LOG=$MY_DATA/calib.log

clog() { printf '[%s] %s\n' "$(date '+%m-%d %H:%M:%S')" "$*" >> "$LOG"; }

numz() { case "$1" in ''|*[!0-9-]*) printf '0' ;; *) printf '%s' "$1" ;; esac; }

kv_get() { [ -f "$ACTIVE" ] || { printf ''; return; }; sed -n "s/^$1=//p" "$ACTIVE" 2>/dev/null | tail -n1; }
kv_set() {
    _k=$1; _v=$2
    [ -f "$ACTIVE" ] || : > "$ACTIVE"
    if grep -q "^$_k=" "$ACTIVE" 2>/dev/null; then
        sed "s|^$_k=.*|$_k=$_v|" "$ACTIVE" > "$ACTIVE.t" 2>/dev/null && mv -f "$ACTIVE.t" "$ACTIVE"
    else
        printf '%s=%s\n' "$_k" "$_v" >> "$ACTIVE"
    fi
}

get_state() { _s=$(kv_get state); [ -z "$_s" ] && _s=idle; printf '%s' "$_s"; }
round_count() { [ -f "$ROUNDS" ] && wc -l < "$ROUNDS" 2>/dev/null | tr -d ' ' || printf '0'; }

settle() {
    _reason=$1
    _st=$(get_state)
    [ "$_st" = "discharging" ] || return 1

    _start_soc=$(numz "$(kv_get start_soc)"); _end_soc=$(numz "$(kv_get end_soc)")
    _q=$(numz "$(kv_get q_int)");  _e=$(numz "$(kv_get e_int)"); _n=$(numz "$(kv_get n)")
    _t0=$(numz "$(kv_get start_ts)"); _t1=$(numz "$(kv_get last_ts)")
    _tsum=$(numz "$(kv_get temp_sum)"); _vmin=$(numz "$(kv_get volt_min)")
    _vmax=$(numz "$(kv_get volt_max)"); _imax=$(numz "$(kv_get curr_abs_max)")
    _cc0=$(numz "$(kv_get start_cc)"); _cc1=$(numz "$(kv_get end_cc)")
    _full0=$(numz "$(kv_get full_uah)")

    _dod=$((_start_soc - _end_soc))
    _min_span=$(cfg_get CALIB_MIN_SPAN_PCT 60)

    if [ "$_n" -lt 20 ] || [ "$_dod" -lt "$_min_span" ] 2>/dev/null; then
        clog "round void: n=$_n dod=$_dod reason=$_reason"
        rm -f "$ACTIVE"
        return 1
    fi

    _cap=$((_q * 100 / _dod))
    _wh=$((_e * 100 / _dod))
    _dur=$((_t1 - _t0)); [ "$_dur" -le 0 ] && _dur=1
    _avg_i=$((_q / _dur))
    _tavg=$((_tsum / _n))

    _ccd=$((_cc1 - _cc0)); [ "$_ccd" -lt 0 ] && _ccd=$((-_ccd))

    _score=100
    [ "$_n" -lt 60 ] && _score=$((_score - 20))
    [ "$_tavg" -gt 400 ] && _score=$((_score - 10))
    [ "$_tavg" -lt 100 ] && _score=$((_score - 5))
    _rate=0
    [ "$_full0" -gt 0 ] && _rate=$((_avg_i * 100 / _full0))
    [ "$_rate" -gt 70 ] && _score=$((_score - 10))
    if [ "$_ccd" -gt 0 ] && [ "$_cap" -gt 0 ]; then
        _diff=$((_ccd - _cap)); [ "$_diff" -lt 0 ] && _diff=$((-_diff))
        [ $((_diff * 100 / _cap)) -gt 8 ] && _score=$((_score - 15))
    fi
    [ "$_score" -lt 0 ] && _score=0

    _rn=$(( $(round_count) + 1 ))
    printf '{"round":%s,"ts":%s,"dur_s":%s,"soc_from":%s,"soc_to":%s,"dod":%s,"q_uah":%s,"e_uwh":%s,"cap_uah":%s,"cap_mah":%s,"wh":%s,"avg_i_ua":%s,"temp_dc":%s,"samples":%s,"v_min_uv":%s,"v_max_uv":%s,"i_abs_max_ua":%s,"cc_delta_uah":%s,"conf":%s,"reason":"%s"}\n' \
        "$_rn" "$(now_ts)" "$_dur" "$_start_soc" "$_end_soc" "$_dod" "$_q" "$_e" "$_cap" \
        "$(awk -v v="$_cap" 'BEGIN{printf "%.1f", v/1000}')" \
        "$(awk -v v="$_wh" 'BEGIN{printf "%.2f", v/1000000}')" \
        "$_avg_i" "$_tavg" "$_n" "$_vmin" "$_vmax" "$_imax" "$_ccd" "$_score" "$_reason" >> "$ROUNDS"

    clog "round $_rn settled: cap=${_cap}uAh conf=$_score dod=$_dod n=$_n"
    sh "$MODDIR/evidence.sh" append calib_round "r=$_rn cap_uah=$_cap conf=$_score" >/dev/null 2>&1
    rm -f "$ACTIVE"
    return 0
}

cmd_tick() {
    _soc=$(numz "$1"); _status=$2; _cc=$(numz "$3"); _volt=$(numz "$4")
    _curr=$(numz "$5"); _temp=$(numz "$6"); _ts=$(numz "$7")
    _auto=$(cfg_get CALIB_AUTO 1)
    _state=$(get_state)
    _hold_min=$(cfg_get CALIB_FULL_HOLD_MIN 30)
    _target=$(cfg_get CALIB_TARGET_SOC 5)
    _maxr=$(cfg_get CALIB_MAX_ROUNDS 20)

    [ "$_state" = "done" ] && return 0
    [ "$_auto" != "1" ] && [ "$_state" != "discharging" ] && return 0

    _full_seen=$(kv_get full_since)
    case "$_status" in
        Full*|full*)
            if [ -z "$_full_seen" ]; then
                kv_set full_since "$_ts"
                kv_set full_uah "$(numz "$(kv_get full_uah)")"
                clog "detect full, hold ${_hold_min}min before arm"
            else
                _held=$(( (_ts - _full_seen) / 60 ))
                if [ "$_state" = "idle" ] && [ "$_held" -ge "$_hold_min" ]; then
                    kv_set state armed
                    clog "armed after ${_held}min full hold"
                fi
            fi
            ;;
        Discharging*|discharging*)
            kv_set full_since ""
            if [ "$_state" = "armed" ]; then
                kv_set state discharging
                kv_set start_ts "$_ts"; kv_set last_ts "$_ts"
                kv_set start_soc "$_soc"; kv_set end_soc "$_soc"
                kv_set start_cc "$_cc"; kv_set end_cc "$_cc"
                kv_set q_int 0; kv_set e_int 0; kv_set n 0
                kv_set temp_sum 0; kv_set volt_min 99999999; kv_set volt_max 0
                kv_set curr_abs_max 0
                clog "start discharge round at soc=$_soc"
                sh "$MODDIR/evidence.sh" append calib_start "soc=$_soc" >/dev/null 2>&1
            elif [ "$_state" = "idle" ] && [ "$_soc" -ge 95 ]; then
                # 自动模式：从 95%+ 直接开始（未经历完整满充静置）
                kv_set state discharging
                kv_set start_ts "$_ts"; kv_set last_ts "$_ts"
                kv_set start_soc "$_soc"; kv_set end_soc "$_soc"
                kv_set start_cc "$_cc"; kv_set end_cc "$_cc"
                kv_set q_int 0; kv_set e_int 0; kv_set n 0
                kv_set temp_sum 0; kv_set volt_min 99999999; kv_set volt_max 0
                kv_set curr_abs_max 0
                clog "start discharge round (auto) at soc=$_soc"
                sh "$MODDIR/evidence.sh" append calib_start "soc=$_soc auto=1" >/dev/null 2>&1
            fi
            ;;
        Charging*|charging*)
            if [ "$_state" = "discharging" ]; then
                kv_set end_soc "$_soc"; kv_set end_cc "$_cc"
                settle "interrupted_by_charge"
            fi
            kv_set full_since ""
            ;;
    esac

    [ "$_state" = "discharging" ] || return 0

    _lt=$(numz "$(kv_get last_ts)"); [ "$_lt" = "0" ] && _lt=$_ts
    _dt=$((_ts - _lt)); [ "$_dt" -lt 0 ] && _dt=0; [ "$_dt" -gt 300 ] && _dt=300
    _i=${_curr#-}
    _q=$(( _i * _dt / 3600 ))
    _p=$(( (_volt / 1000) * (_i / 1000) ))   # mV × mA = µW
    _e=$(( _p * _dt / 3600 ))

    _n=$(numz "$(kv_get n)"); _qi=$(numz "$(kv_get q_int)"); _ei=$(numz "$(kv_get e_int)")
    _tsum=$(numz "$(kv_get temp_sum)"); _vmin=$(numz "$(kv_get volt_min)")
    _vmax=$(numz "$(kv_get volt_max)"); _imax=$(numz "$(kv_get curr_abs_max)")

    kv_set q_int $((_qi + _q))
    kv_set e_int $((_ei + _e))
    kv_set n $((_n + 1))
    kv_set temp_sum $((_tsum + _temp))
    [ "$_volt" -gt 0 ] && [ "$_volt" -lt "$_vmin" ] && kv_set volt_min "$_volt"
    [ "$_volt" -gt "$_vmax" ] && kv_set volt_max "$_volt"
    [ "$_i" -gt "$_imax" ] && kv_set curr_abs_max "$_i"
    kv_set end_soc "$_soc"; kv_set end_cc "$_cc"; kv_set last_ts "$_ts"

    if [ "$_soc" -le "$_target" ]; then
        settle "target_soc"
        _rc=$(round_count)
        if [ "$_rc" -ge "$_maxr" ] 2>/dev/null; then
            kv_set state done
            clog "rounds complete ($_rc/$_maxr)"
        fi
    fi
    return 0
}

cmd_status() {
    _st=$(get_state)
    printf '{"state":"%s","rounds":%s,"max_rounds":%s,"target_soc":%s' \
        "$_st" "$(round_count)" "$(cfg_get CALIB_MAX_ROUNDS 20)" "$(cfg_get CALIB_TARGET_SOC 5)"
    if [ -s "$ACTIVE" ]; then
        printf ',"active":{"start_soc":%s,"start_ts":%s,"q_int":%s,"e_int":%s,"n":%s,"last_soc":%s}' \
            "$(numz "$(kv_get start_soc)")" "$(numz "$(kv_get start_ts)")" \
            "$(numz "$(kv_get q_int)")" "$(numz "$(kv_get e_int)")" \
            "$(numz "$(kv_get n)")" "$(numz "$(kv_get end_soc)")"
    fi
    printf '}\n'
}

cmd_start() {
    [ -f "$ACTIVE" ] || : > "$ACTIVE"
    kv_set state idle; kv_set full_since ""
    cfg_set CALIB_AUTO 1
    clog "manual start"
    echo '{"ok":true,"state":"idle"}'
}

cmd_stop() {
    [ "$(get_state)" = "discharging" ] && settle "manual_stop"
    rm -f "$ACTIVE"
    cfg_set CALIB_AUTO 0
    clog "manual stop"
    echo '{"ok":true,"state":"stopped"}'
}

cmd_reset() { rm -f "$ACTIVE" "$ROUNDS"; clog "reset"; echo '{"ok":true,"state":"reset"}'; }

cmd_rounds() {
    _n=$(round_count)
    printf '{"count":%s,"rounds":[' "$_n"
    _first=1
    if [ -f "$ROUNDS" ]; then
        while read -r line; do
            [ -z "$line" ] && continue
            [ "$_first" = "1" ] || printf ','
            printf '%s' "$line"
            _first=0
        done < "$ROUNDS"
    fi
    printf ']}\n'
}

case "$1" in
    tick)   shift; cmd_tick "$@" ;;
    status) cmd_status ;;
    start)  cmd_start ;;
    stop)   cmd_stop ;;
    reset)  cmd_reset ;;
    rounds) cmd_rounds ;;
    *)      cmd_status ;;
esac
