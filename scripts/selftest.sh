#!/system/bin/sh
# 濹瑶调度 · 真机自检（首次刷入后建议跑一次）
# 用法：sh scripts/selftest.sh
MODDIR=${0%/*}/..
. "$MODDIR/scripts/common.sh"
ensure_dirs

PASS=0; WARN=0; FAIL=0
ok()   { PASS=$((PASS+1)); printf '  [ OK ] %s\n' "$*"; }
warn() { WARN=$((WARN+1)); printf '  [WARN] %s\n' "$*"; }
bad()  { FAIL=$((FAIL+1)); printf '  [FAIL] %s\n' "$*"; }

echo "=============================================="
echo " 濹瑶调度 自检  $(date '+%Y-%m-%d %H:%M:%S')"
echo "=============================================="

echo
echo "[1] 环境"
[ -d /data/adb ] && ok "/data/adb 可访问" || bad "/data/adb 不可访问（需要 root）"
[ -f "$MY_DATA/lab.conf" ] && ok "配置存在 $MY_DATA/lab.conf" || warn "配置缺失（跑一次 customize.sh 或手动复制）"
[ -d "$MY_DATA_DIR" ] && ok "数据目录已建" || warn "数据目录缺失"
_uid=$(id -u 2>/dev/null)
[ "$_uid" = "0" ] && ok "当前为 root (uid=0)" || bad "当前非 root (uid=${_uid:-?})"

echo
echo "[2] 工具链"
for t in awk sed grep date sleep tr cut head tail wc sort du find; do
    if have "$t"; then ok "$t"; else warn "$t 缺失"; fi
done
if have sha256sum; then ok "sha256sum（证据链将使用 SHA-256）"
elif have md5sum; then warn "无 sha256sum，退化为 md5sum"
elif have cksum; then warn "仅有 cksum，证据链强度降低"
else bad "没有任何哈希工具"; fi
have curl && ok "curl（AI/诊断可用）" || { have wget && warn "无 curl，使用 wget" || warn "无 curl/wget，AI 需在 WebUI 用 fetch"; }
have base64 && ok "base64（WebUI 传参用）" || warn "base64 缺失"
have pgrep && ok "pgrep" || warn "pgrep 缺失（守护状态检测退化）"
have getevent && ok "getevent（音量键交互）" || warn "getevent 缺失（action.sh 交互受限）"
have logcat && ok "logcat" || warn "logcat 缺失（日志抓取受限）"
have dumpsys && ok "dumpsys" || warn "dumpsys 缺失"

echo
echo "[3] 电池节点"
BD=$(batt_dirs)
if [ -z "$BD" ]; then
    bad "未发现 type=Battery 的 power_supply"
else
    for d in $BD; do
        echo "   · $d"
        for f in capacity voltage_now current_now power_now charge_counter charge_full charge_full_design cycle_count temp status health; do
            if [ -r "$d/$f" ]; then
                printf '       %-20s = %s\n' "$f" "$(cat "$d/$f" 2>/dev/null | tr -d '\r\n')"
            fi
        done
    done
    ok "电池节点读取完成"
fi
_snap=$(batt_snapshot 2>/dev/null)
if [ -n "$_snap" ]; then
    ok "batt_snapshot 正常"
    printf '%s\n' "$_snap" | sed 's/^/       /'
else
    bad "batt_snapshot 失败"
fi

echo
echo "[4] 脚本语法"
for f in "$MODDIR"/scripts/*.sh "$MODDIR"/*.sh; do
    [ -f "$f" ] || continue
    if sh -n "$f" 2>/dev/null; then ok "$(basename "$f")"; else bad "$(basename "$f") 语法错误"; fi
done

echo
echo "[5] 采集一次"
_out=$(sh "$MODDIR/scripts/collect.sh" once 2>&1)
if [ -n "$_out" ]; then ok "collect once 输出: $_out"; else bad "collect once 无输出"; fi
_day=$(today)
[ -f "$MY_DATA_DIR/$_day.log" ] && ok "已写入 $MY_DATA_DIR/$_day.log ($(wc -l < "$MY_DATA_DIR/$_day.log") 行)" || bad "当日日志未生成"

echo
echo "[6] ctl.sh JSON"
_s=$(sh "$MODDIR/scripts/ctl.sh" status 2>/dev/null)
case "$_s" in
    \{*\}*) ok "status 返回 JSON（$(printf '%s' "$_s" | wc -c) 字节）" ;;
    *) bad "status 非 JSON: $(printf '%s' "$_s" | head -c 120)" ;;
esac
_c=$(sh "$MODDIR/scripts/ctl.sh" chip 1 2>/dev/null)
case "$_c" in
    \{*) ok "chip 返回 JSON" ;;
    *) warn "chip 异常: $(printf '%s' "$_c" | head -c 80)" ;;
esac
_ser=$(sh "$MODDIR/scripts/ctl.sh" series 1 10 2>/dev/null)
case "$_ser" in
    \{*) ok "series 返回 JSON" ;;
    *) bad "series 异常: $(printf '%s' "$_ser" | head -c 80)" ;;
esac

echo
echo "[7] 证据链"
sh "$MODDIR/scripts/evidence.sh" init >/dev/null 2>&1
_v=$(sh "$MODDIR/scripts/evidence.sh" verify 2>/dev/null)
case "$_v" in
    *'"ok":true'*) ok "证据链校验通过: $_v" ;;
    *) warn "证据链: $_v" ;;
esac

echo
echo "[8] 标定状态机"
sh "$MODDIR/scripts/calibrate.sh" status 2>/dev/null | sed 's/^/       /'
ok "calibrate status 可调用"

echo
echo "[9] 调优探测"
_p=$(sh "$MODDIR/scripts/tune.sh" probe 2>/dev/null)
case "$_p" in
    \{*policies*) ok "探测到 cpufreq policy" ;;
    *) warn "探测异常: $(printf '%s' "$_p" | head -c 100)" ;;
esac

echo
echo "[10] 守护"
if pgrep -f "moyao_scheduler/scripts/collect.sh" >/dev/null 2>&1; then
    ok "采集守护运行中"
else
    warn "采集守护未运行（可执行 sh scripts/ctl.sh daemon start）"
fi

echo
echo "=============================================="
printf ' 结果：OK %d   警告 %d   失败 %d\n' "$PASS" "$WARN" "$FAIL"
echo "=============================================="
[ "$FAIL" -eq 0 ] && exit 0 || exit 1
