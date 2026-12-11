#!/system/bin/sh
# 濹瑶调度 · HyperLight Soft Glass 联动（只读）
# HyperLight 通过 ContentProvider 暴露 42 槽玻璃参数；这里读快照并把关键值映射给 WebUI。
# 用法：
#   hl.sh probe            探测是否安装/可用
#   hl.sh snapshot         读取快照（JSON）
#   hl.sh map              读取并映射为 WebUI 主题参数（blur/bright/tint）
MODDIR=${0%/*}
. "$MODDIR/common.sh"

HL_PKG=com.kiminonawa.HyperLight
HL_AUTH=com.kiminonawa.HyperLight.provider.softglass
HL_CLIENT=com.moyao.scheduler

has_pkg() {
    pm path "$HL_PKG" >/dev/null 2>&1 && return 0
    pm list packages 2>/dev/null | grep -q "$HL_PKG" && return 0
    return 1
}

call_snapshot() {
    command -v content >/dev/null 2>&1 || return 1
    content call --uri "content://$HL_AUTH" --method get_snapshot \
        --arg client_package "$HL_CLIENT" 2>/dev/null
}

# 从 Bundle 文本里取标量：key=value
bget() {
    printf '%s' "$1" | tr ',{}[]' '\n\n\n\n' | sed -n "s/^[[:space:]]*$2=//p" | head -n1 | tr -d ' '
}

cmd_probe() {
    if ! has_pkg; then
        printf '{"available":false,"reason":"not_installed","pkg":"%s"}\n' "$HL_PKG"
        return 0
    fi
    _raw=$(call_snapshot)
    if [ -z "$_raw" ]; then
        printf '{"available":false,"reason":"no_provider","pkg":"%s"}\n' "$HL_PKG"
        return 0
    fi
    printf '{"available":true,"pkg":"%s","provider":true,"raw_len":%s}\n' "$HL_PKG" "${#_raw}"
}

cmd_snapshot() {
    if ! has_pkg; then
        echo '{"available":false,"reason":"not_installed"}'
        return 0
    fi
    _raw=$(call_snapshot)
    if [ -z "$_raw" ]; then
        echo '{"available":false,"reason":"no_provider"}'
        return 0
    fi
    _api=$(bget "$_raw" api_version); _api=$(numz "$_api")
    _rev=$(bget "$_raw" revision); _rev=$(numz "$_rev")
    _sg=$(bget "$_raw" soft_glass_enabled)
    _lg=$(bget "$_raw" liquid_glass_enabled)
    _un=$(bget "$_raw" unify_enabled)
    _gb=$(bget "$_raw" glass_blur_percent); _gb=$(numz "$_gb")
    _bb=$(bget "$_raw" background_blur_percent); _bb=$(numz "$_bb")
    _preset=$(bget "$_raw" current_preset_id)
    _bdef=$(bget "$_raw" default)
    _tcol=$(bget "$_raw" color)
    _tstr=$(bget "$_raw" strength)
    [ -z "$_gb" ] && _gb=100
    [ -z "$_bb" ] && _bb=100
    [ -z "$_bdef" ] && _bdef=0
    [ -z "$_tstr" ] && _tstr=0
    printf '{"available":true,"api":%s,"revision":%s,"soft_glass":%s,"liquid_glass":%s,"unify":%s,"blur_pct":%s,"bg_blur_pct":%s,"preset":"%s","brightness":%s,"tint_color":"%s","tint_strength":%s,"raw_len":%s}\n' \
        "${_api:-0}" "${_rev:-0}" "${_sg:-false}" "${_lg:-false}" "${_un:-false}" \
        "$_gb" "$_bb" "$(json_esc "$_preset")" "$_bdef" "$(json_esc "$_tcol")" "$_tstr" "${#_raw}"
}

# 映射到 WebUI 视觉参数：blur 4..60px、bright 0..0.25、radius 8..34、tint RGB
cmd_map() {
    _snap=$(cmd_snapshot)
    _avail=$(printf '%s' "$_snap" | sed -n 's/.*"available":\(true\|false\).*/\1/p')
    if [ "$_avail" != "true" ]; then
        printf '{"available":false,"fallback":true,"blur":26,"bright":0.06,"radius":22,"tint":"78,161,255"}\n'
        return 0
    fi
    _gb=$(printf '%s' "$_snap" | sed -n 's/.*"blur_pct":\([0-9]*\).*/\1/p')
    _bd=$(printf '%s' "$_snap" | sed -n 's/.*"brightness":\([-0-9.]*\).*/\1/p')
    [ -z "$_gb" ] && _gb=100
    [ -z "$_bd" ] && _bd=0
    # blur_pct 100 → 26px；0 → 6px；150 → 40px
    _blur=$(awk -v p="$_gb" 'BEGIN{v=6+p*0.20; if(v<4)v=4; if(v>60)v=60; printf "%d", v}')
    # brightness 0..1 → 0..0.20（叠加在基底 0.06 上）
    _bright=$(awk -v b="$_bd" 'BEGIN{v=0.06+b*0.18; if(v<0)v=0; if(v>0.26)v=0.26; printf "%.3f", v}')
    printf '{"available":true,"blur":%s,"bright":%s,"radius":22,"tint":"78,161,255","preset":"%s"}\n' \
        "$_blur" "$_bright" "$(printf '%s' "$_snap" | sed -n 's/.*"preset":"\([^"]*\)".*/\1/p')"
}

case "$1" in
    probe)    cmd_probe ;;
    snapshot) cmd_snapshot ;;
    map)      cmd_map ;;
    *)        cmd_probe ;;
esac
