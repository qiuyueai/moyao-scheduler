#!/system/bin/sh
# 濹瑶调度 · 执行按钮（管理器内“执行”）
MODDIR=${0%/*}
DATA=/data/adb/moyao_scheduler
CTL="$MODDIR/scripts/ctl.sh"

key_wait() {
    _limit=$1; _t0=$(date +%s)
    while :; do
        _now=$(date +%s)
        [ $((_now - _t0)) -ge "$_limit" ] && { echo timeout; return; }
        _ev=$(timeout 0.15 getevent -lqc1 2>/dev/null)
        case "$_ev" in
            *VOLUMEUP*DOWN*)   echo up;   return ;;
            *VOLUMEDOWN*DOWN*) echo down; return ;;
        esac
        sleep 0.1
    done
}

clear 2>/dev/null
echo ""
echo "╔══════════════════════════════════════╗"
echo "║   濹瑶调度 · 能耗与容量实验室 v1.0    ║"
echo "╚══════════════════════════════════════╝"
echo ""
sh "$CTL" status plain 2>/dev/null
echo ""
echo "──────────────────────────────────────"
echo "  音量+  立即采样 + 抓取日志"
echo "  音量-  停止 / 恢复采集守护"
echo "  20 秒无操作退出"
echo "──────────────────────────────────────"
echo ""

SEL=$(key_wait 20)
case "$SEL" in
    up)
        echo ""
        echo ">> 采样中…"
        sh "$CTL" sample now 2>/dev/null
        echo ">> 抓取日志…"
        sh "$CTL" loggrab now 2>/dev/null | tail -n 3
        echo ">> 完成，详情见 WebUI"
        ;;
    down)
        if pidof moyao-collect >/dev/null 2>&1; then
            pkill -f "moyao_scheduler/scripts/collect.sh" 2>/dev/null
            pkill -f moyao-collect 2>/dev/null
            echo ">> 已停止采集守护（重启或再次执行可恢复）"
        else
            setsid sh "$MODDIR/scripts/collect.sh" daemon >/dev/null 2>&1 < /dev/null &
            sleep 1
            pidof moyao-collect >/dev/null 2>&1 && echo ">> 已恢复采集守护" || echo ">> 启动失败，请检查日志"
        fi
        ;;
    *)
        echo ">> 超时退出"
        ;;
esac
echo ""
