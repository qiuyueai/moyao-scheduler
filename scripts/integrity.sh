#!/system/bin/sh
# 濹瑶调度 · 模块完整性自检（与 selfcheck.sh 互补）
#   selfcheck.sh  检查**设备**是否支持（SoC / 电池节点 / 频率控制 …）
#   integrity.sh  检查**模块自身**是否完整（文件 / 配置 / 数据 / 功能 / 版本 / 依赖）
#
#   integrity.sh          完整检查
#   integrity.sh quick    只查关键项（文件 + 功能冒烟）
#   integrity.sh json     输出 JSON（给 WebUI / APK 用）
MODDIR=${0%/*}
. "$MODDIR/common.sh"

P=0; W=0; F=0
QUICK=${1:-full}
JSON=0
[ "$QUICK" = "json" ] && { JSON=1; QUICK=full; }

ok()   { [ "$JSON" = "1" ] || printf '  [PASS] %s\n' "$1"; P=$((P+1)); }
warn() { [ "$JSON" = "1" ] || printf '  [WARN] %s — %s\n' "$1" "$2"; W=$((W+1)); }
bad()  { [ "$JSON" = "1" ] || printf '  [FAIL] %s — %s\n' "$1" "$2"; F=$((F+1)); }
sec()  { [ "$JSON" = "1" ] || { printf '\n[%s] %s\n' "$1" "$2"; }; }

[ "$JSON" = "1" ] || {
    echo "======== 濹瑶调度 模块完整性自检 ========"
    echo "模块目录: $MODDIR"
    echo "数据目录: $MY_DATA"
}

# ==================== 1. 文件完整性 ====================
sec 1 "文件完整性"
# 必需脚本清单（漏一个就是残缺包）
REQUIRED="common.sh ctl.sh collect.sh aggregate.sh calibrate.sh evidence.sh
loggrab.sh ai.sh tune.sh sched.sh apps.sh profile.sh bench.sh stress.sh
thermal.sh autotune.sh charge.sh rules.sh battery.sh jank.sh verify.sh
selfcheck.sh integrity.sh httpd.sh selftest.sh hl.sh devinstall.sh"
_miss=""
_n=0
for f in $REQUIRED; do
    if [ -f "$MODDIR/$f" ]; then
        _n=$((_n+1))
        [ -x "$MODDIR/$f" ] || { chmod 755 "$MODDIR/$f" 2>/dev/null; warn "$f 不可执行" "已尝试修复"; }
    else
        _miss="$_miss $f"
    fi
done
[ -z "$_miss" ] && ok "脚本齐全（$_n 个）" || bad "脚本缺失" "$_miss"

# 关键非脚本文件
for f in "module.prop" "customize.sh" "service.sh" "action.sh" "uninstall.sh"; do
    [ -f "$MODDIR/../$(basename $MODDIR)/$f" ] 2>/dev/null || [ -f "/data/adb/modules/moyao_scheduler/$f" ] \
        && ok "$f" || bad "$f" "缺失"
done
[ -f "/data/adb/modules/moyao_scheduler/webroot/index.html" ] && ok "webroot/index.html" || bad "webroot" "缺失"
[ -f "$MY_DATA/../moyao_scheduler/www/index.html" ] && ok "www/index.html" || warn "www/" "未同步（httpd 可能用旧页）"

# ==================== 2. 配置完整性 ====================
if [ "$QUICK" != "quick" ]; then
    sec 2 "配置完整性"
    if [ -f "$MY_DATA/lab.conf" ]; then
        _ln=$(wc -l < "$MY_DATA/lab.conf" 2>/dev/null)
        [ "${_ln:-0}" -gt 5 ] && ok "lab.conf（$_ln 项）" || warn "lab.conf" "内容过少"
    else
        warn "lab.conf" "缺失，将用默认值"
    fi
    [ -f "$MY_DATA/device.prop" ] && ok "device.prop" || bad "device.prop" "缺失"
    # 关键配置项
    for k in INTERVAL RETENTION_DAYS FAST_INTERVAL; do
        _v=$(sed -n "s/^$k=//p" "$MY_DATA/lab.conf" 2>/dev/null | tail -1)
        [ -n "$_v" ] && ok "配置 $k=$_v" || warn "$k" "未设置（用默认）"
    done
    # AI Key 权限
    if [ -f "$MY_DATA/ai.key" ]; then
        _pm=$(stat -c %a "$MY_DATA/ai.key" 2>/dev/null)
        [ "$_pm" = "600" ] && ok "ai.key 权限 600" || warn "ai.key 权限 $_pm" "建议 600"
    fi
fi

# ==================== 3. 数据目录 ====================
if [ "$QUICK" != "quick" ]; then
    sec 3 "数据目录"
    for d in data logs evidence learn stress calib export www; do
        if [ -d "$MY_DATA/$d" ]; then
            _c=$(ls "$MY_DATA/$d" 2>/dev/null | wc -l)
            ok "$d/（$_c 项）"
        else
            mkdir -p "$MY_DATA/$d" 2>/dev/null
            warn "$d/" "缺失，已创建"
        fi
    done
    # 磁盘占用
    _sz=$(du -sm "$MY_DATA" 2>/dev/null | awk '{print $1}')
    [ "${_sz:-0}" -lt 500 ] && ok "数据体积 ${_sz}MB" || warn "数据体积 ${_sz}MB" "偏大，考虑清理"
fi

# ==================== 4. 功能可用性（冒烟） ====================
sec 4 "功能可用性"
# 逐个 ctl.sh 子命令冒烟测试（只查能否返回可解析结果）
_smoke_fail=""
# 注意：stress progress / jank status 在"从未跑过"时本来就返回 err，
# 那是正常状态不是故障，所以不进冒烟列表。
for cmd in status power batt rounds devinfo "sched status" "sched presets" \
           "sched gpu" "apps list" "apps cloud" "apps frozen" \
           "charge status" "thermal status" "thermal takeover" \
           "rules list" "battery health" "battery doctor" \
           "profile status" "profile show" "autotune status" \
           "evidence verify" "ai vendor"; do
    _r=$(sh "$MODDIR/ctl.sh" $cmd 2>/dev/null | head -c 200)
    case "$_r" in
        *'"ok":true'*|*'"ts":'*|*'"daemon":'*|*'"soc":'*|*'"rules"'*|*'"devices"'*|*'"models"'*|*'"current"'*|*'"entries"'*|*'"poi''nts"'*|*'"samples"'*|*'"apps"'*|*'"rounds"'*|*'"dev"'*)
            ;;
        '') case "$cmd" in
                "stress progress"|"jank status") ;;   # 没跑过是正常状态
                *) _smoke_fail="$_smoke_fail [$cmd]" ;;
            esac ;;
        *'"err"'*) _smoke_fail="$_smoke_fail [$cmd]" ;;
    esac
done
[ -z "$_smoke_fail" ] && ok "20 个子命令全部响应" || bad "命令无响应" "$_smoke_fail"

# 守护进程
if pgrep -f "moyao_scheduler/scripts/collect.sh" >/dev/null 2>&1; then
    ok "采集守护运行中"
else
    bad "采集守护" "未运行"
fi
# HTTP 通道
if [ -f "$MY_DATA/run.pid" ] || pgrep -f "busybox.*httpd" >/dev/null 2>&1; then
    ok "HTTP 通道运行中"
else
    warn "HTTP 通道" "未运行（WebUI 不可用，ctl 命令仍可）"
fi

# ==================== 5. 版本一致性 ====================
if [ "$QUICK" != "quick" ]; then
    sec 5 "版本一致性"
    _mv=$(sed -n 's/^version=//p' /data/adb/modules/moyao_scheduler/module.prop 2>/dev/null | tail -1)
    [ -n "$_mv" ] && ok "module.prop: $_mv" || bad "module.prop" "无 version"
    # WebUI 版本
    _wv=$(grep -o 'v[0-9]\+\.[0-9]\+\.[0-9]\+' /data/adb/modules/moyao_scheduler/webroot/index.html 2>/dev/null | head -1)
    [ -n "$_wv" ] && ok "WebUI: $_wv" || true   # 页面里没写版本不算问题
    if [ -n "$_mv" ] && [ -n "$_wv" ] && [ "$_mv" != "$_wv" ]; then
        warn "版本不一致" "module=$_mv web=$_wv"
    fi
    # CHANGELOG 首条
    _cv=$(grep -m1 -o 'v[0-9]\+\.[0-9]\+\.[0-9]\+' /data/adb/modules/moyao_scheduler/CHANGELOG.md 2>/dev/null)
    [ -n "$_cv" ] && ok "CHANGELOG: $_cv" || warn "CHANGELOG" "未找到版本号"
fi

# ==================== 6. 依赖完整性 ====================
if [ "$QUICK" != "quick" ]; then
    sec 6 "依赖完整性"
    for c in awk sed grep tr sort date cat cut wc head tail printf; do
        command -v "$c" >/dev/null 2>&1 && ok "$c" || bad "$c" "缺失"
    done
    command -v curl >/dev/null 2>&1 && ok "curl（AI 可用）" || warn "curl" "缺失，AI 不可用"
    command -v dumpsys >/dev/null 2>&1 && ok "dumpsys（场景识别）" || warn "dumpsys" "缺失"
fi

# ==================== 7. 权限完整性 ====================
if [ "$QUICK" != "quick" ]; then
    sec 7 "权限完整性"
    [ "$(id -u)" = "0" ] && ok "root 权限" || bad "root" "非 root"
    _dp=$(stat -c %a "$MY_DATA" 2>/dev/null)
    [ "$_dp" = "755" ] && ok "数据目录 755" || warn "数据目录 $_dp" "建议 755"
    # 检查是否有 CRLF（会导致 shell 解析失败）
    _crlf=0
    for f in "$MODDIR"/*.sh; do
        [ -f "$f" ] || continue
        grep -q $'\r' "$f" 2>/dev/null && { _crlf=$((_crlf+1)); warn "$(basename $f)" "含 CRLF"; }
    done
    [ "$_crlf" -eq 0 ] && ok "全部脚本 LF 换行" || bad "CRLF" "$_crlf 个文件"
fi

# ==================== 汇总 ====================
if [ "$JSON" = "1" ]; then
    _verdict="ok"
    [ "$F" -gt 0 ] && _verdict="fail"
    [ "$W" -gt 0 ] && [ "$F" -eq 0 ] && _verdict="warn"
    printf '{"ok":true,"pass":%s,"warn":%s,"fail":%s,"verdict":"%s","version":"%s"}\n' \
        "$P" "$W" "$F" "$verdict" \
        "$(sed -n 's/^version=//p' /data/adb/modules/moyao_scheduler/module.prop 2>/dev/null | tail -1)"
else
    echo
    echo "================================================"
    printf '  汇总: PASS %s / WARN %s / FAIL %s\n' "$P" "$W" "$F"
    if [ "$F" -gt 0 ]; then
        echo "  ✗ 模块不完整，建议重新刷入"
    elif [ "$W" -gt 0 ]; then
        echo "  ⚠ 模块可用，但有 $_W 项需要注意"
    else
        echo "  ✓ 模块完整，功能齐全"
    fi
    echo "================================================"
fi

[ "$F" -gt 0 ] && exit 1
exit 0
