#!/system/bin/sh
# 濹瑶调度 · 证据链（哈希链，防篡改）
# 用法：
#   evidence.sh init
#   evidence.sh append <type> <detail>
#   evidence.sh verify
#   evidence.sh last [n]
#   evidence.sh export <file>
MODDIR=${0%/*}
. "$MODDIR/common.sh"
ensure_dirs

CHAIN=$MY_EVID/chain.log
[ -f "$CHAIN" ] || : > "$CHAIN"

HASHER=""
detect_hasher() {
    _want=$(cfg_get HASH_ALGO auto)
    case "$_want" in
        sha256) HASHER="sha256sum" ;;
        md5)    HASHER="md5sum" ;;
        cksum)  HASHER="cksum" ;;
        *)
            if have sha256sum; then HASHER=sha256sum
            elif have md5sum; then HASHER=md5sum
            elif have cksum; then HASHER=cksum
            else HASHER=none; fi
            ;;
    esac
}

hash_str() {
    case "$HASHER" in
        sha256sum) printf '%s' "$1" | sha256sum | awk '{print $1}' ;;
        md5sum)    printf '%s' "$1" | md5sum    | awk '{print $1}' ;;
        cksum)     printf '%s' "$1" | cksum     | awk '{print $1"-"$2}' ;;
        *)         printf '%s' "$1" | cksum 2>/dev/null | awk '{print $1"-"$2}' ;;
    esac
}

last_hash() {
    tail -n1 "$CHAIN" 2>/dev/null | awk -F'|' '{print $6}'
}

last_seq() {
    tail -n1 "$CHAIN" 2>/dev/null | awk -F'|' '{print $1+0}'
}

cmd_init() {
    detect_hasher
    if [ -s "$CHAIN" ]; then
        echo "{\"ok\":true,\"already\":true,\"algo\":\"$HASHER\"}"
        return 0
    fi
    _ts=$(now_ts)
    _dev=$(sed -n 's/^product=//p' "$MY_DATA/device.prop" 2>/dev/null)
    _payload=$(hash_str "genesis|$_ts|${_dev:-unknown}")
    printf '0|%s|genesis|%s|%s|%s\n' "$_ts" "$_payload" "0000000000000000" \
        "$(hash_str "0|$_ts|genesis|$_payload|0000000000000000")" >> "$CHAIN"
    chmod 0600 "$CHAIN" 2>/dev/null
    echo "{\"ok\":true,\"algo\":\"$HASHER\",\"seq\":0}"
}

cmd_append() {
    _type=$1; _detail=$2
    detect_hasher
    _seq=$(( $(last_seq) + 1 ))
    _prev=$(last_hash); [ -z "$_prev" ] && _prev=0000000000000000
    _ts=$(now_ts)
    _d=$(printf '%s' "$_detail" | tr '|' '/')
    _p=$(hash_str "$_d")
    _h=$(hash_str "$_seq|$_ts|$_type|$_p|$_prev")
    printf '%s|%s|%s|%s|%s|%s\n' "$_seq" "$_ts" "$_type" "$_p" "$_prev" "$_h" >> "$CHAIN"
    printf '{"ok":true,"seq":%s,"hash":"%s"}\n' "$_seq" "$_h"
}

cmd_verify() {
    detect_hasher
    _total=$(wc -l < "$CHAIN" 2>/dev/null | tr -d ' ')
    _bad=0; _badseq=""; _i=0; _prev=0000000000000000
    while IFS='|' read -r seq ts type p prev h; do
        [ -z "$seq" ] && continue
        if [ "$seq" = "0" ]; then
            _prev=$h
            _i=$((_i+1))
            continue
        fi
        _calc=$(hash_str "$seq|$ts|$type|$p|$prev")
        if [ "$_calc" != "$h" ]; then
            _bad=$((_bad+1)); [ -z "$_badseq" ] && _badseq=$seq
        fi
        _prev=$h
        _i=$((_i+1))
    done < "$CHAIN"
    _ok=$([ "$_bad" -eq 0 ] && echo true || echo false)
    printf '{"ok":%s,"entries":%s,"verified":%s,"broken":%s,"first_bad_seq":"%s","algo":"%s"}\n' \
        "$_ok" "${_total:-0}" "$_i" "$_bad" "$_badseq" "$HASHER"
}

cmd_last() {
    _n=${1:-10}
    printf '{"entries":['
    _first=1
    tail -n "$_n" "$CHAIN" 2>/dev/null | while IFS='|' read -r seq ts type p prev h; do
        [ -z "$seq" ] && continue
        [ "$_first" = "1" ] || printf ','
        printf '{"seq":%s,"ts":%s,"type":"%s","hash":"%s"}' "$seq" "$ts" "$(json_esc "$type")" "$h"
        _first=0
    done
    printf ']}\n'
}

cmd_export() {
    _f=$1
    [ -z "$_f" ] && _f=$MY_EXPORT/evidence_$(date +%Y%m%d_%H%M%S).log
    mkdir -p "$(dirname "$_f")" 2>/dev/null
    cp -f "$CHAIN" "$_f" 2>/dev/null
    echo "{\"ok\":true,\"file\":\"$(json_esc "$_f")\",\"entries\":$(wc -l < "$CHAIN" 2>/dev/null | tr -d ' ')}"
}

case "$1" in
    init)   cmd_init ;;
    append) shift; cmd_append "$1" "$2" ;;
    verify) cmd_verify ;;
    last)   shift; cmd_last "$@" ;;
    export) shift; cmd_export "$@" ;;
    *)      cmd_verify ;;
esac
