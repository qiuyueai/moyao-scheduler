#!/system/bin/sh
# 濹瑶调度 · 本地 HTTP 通道（无 KernelSU/APatch WebUI 桥时的回退）
#   - 只监听 127.0.0.1，供手机浏览器 / WebView 直连
#   - 用 busybox httpd + CGI，命令仍由 ctl.sh 白名单执行
# 用法：
#   httpd.sh start|stop|restart|status|url
MODDIR=${0%/*}
. "$MODDIR/common.sh"
ensure_dirs

# 模块根目录（脚本在 scripts/ 下，WebUI 在 ../webroot）
MY_ROOT=$(cd "$MODDIR/.." 2>/dev/null && pwd)
[ -n "$MY_ROOT" ] || MY_ROOT=/data/adb/modules/moyao_scheduler

PORT=$(cfg_get HTTPD_PORT 8899)
WWW=$MY_DATA/www
PIDF=$MY_DATA/httpd.pid
TOKENF=$WWW/token

running() {
    [ -f "$PIDF" ] && kill -0 "$(cat "$PIDF" 2>/dev/null)" 2>/dev/null
}

build_www() {
    mkdir -p "$WWW/cgi-bin" 2>/dev/null
    cp -f "$MY_ROOT/webroot/index.html" "$WWW/index.html" 2>/dev/null
    cp -f "$MY_ROOT/webroot/icon.png" "$WWW/icon.png" 2>/dev/null
    chmod 0644 "$WWW/index.html" "$WWW/icon.png" 2>/dev/null

    # token：同源页面可读，避免局域网随手可调
    [ -s "$TOKENF" ] || { head -c 16 /dev/urandom 2>/dev/null | base64 | tr -d '\n=+/' > "$TOKENF"; }
    chmod 0644 "$TOKENF" 2>/dev/null

    cat > "$WWW/cgi-bin/api" << 'CGI'
#!/system/bin/sh
echo "Content-Type: application/json; charset=utf-8"
echo "Access-Control-Allow-Origin: *"
echo "Cache-Control: no-store"
echo ""

dec() {
    printf '%s' "$1" | sed -e 's/+/ /g' -e 's/%20/ /g' -e 's/%26/\&/g' -e 's/%3D/=/g' \
        -e 's/%2F/\//g' -e 's/%2E/./g' -e 's/%3A/:/g' -e 's/%7C/|/g' -e 's/%28/(/g' \
        -e 's/%29/)/g' -e 's/%2D/-/g' -e 's/%5F/_/g' -e 's/%2C/,/g' -e 's/%5B/[/g' -e 's/%5D/]/g'
}

QS=${QUERY_STRING:-}
# token：t= 后面的值
TOK=$(printf '%s' "$QS" | sed -n 's/.*[&?]t=\([^&]*\).*/\1/p')
TOK=$(dec "$TOK")
# 命令：cmd= 之后、&t= 之前
CMD=$(printf '%s' "$QS" | sed -n 's/.*cmd=\([^&]*\).*/\1/p')
CMD=$(dec "$CMD")
CMD=$(printf '%s' "$CMD" | sed 's/[[:space:]]*$//')
[ -z "$CMD" ] && CMD=$(printf '%s' "$QS" | sed 's/^cmd=//;s/&.*//' | dec)

printf '%s %s\n' "$(date +%H:%M:%S)" "$CMD" >> /data/adb/moyao_scheduler/httpd_req.log 2>/dev/null
WANT=$(cat /data/adb/moyao_scheduler/www/token 2>/dev/null)
# token 命令豁免鉴权（页面初始化时还没有 token；服务仅监听 127.0.0.1）
if [ "$CMD" != "token" ]; then
    if [ -n "$WANT" ] && [ "$TOK" != "$WANT" ]; then
        echo '{"ok":false,"err":"token"}'
        exit 0
    fi
fi

case "$CMD" in
    # token 命令不需要鉴权（仅供本页初始化；服务只监听 127.0.0.1）
    token)
        printf '{"ok":true,"token":"%s"}\n' "$(cat /data/adb/moyao_scheduler/www/token 2>/dev/null)"
        exit 0 ;;
    ping) echo '{"ok":true,"mode":"httpd"}'; exit 0 ;;
    "")   echo '{"ok":false,"err":"no_cmd"}'; exit 0 ;;
esac

sh /data/adb/modules/moyao_scheduler/scripts/ctl.sh $CMD 2>/dev/null
CGI
    chmod 0755 "$WWW/cgi-bin/api" 2>/dev/null
}

start() {
    if running; then echo '{"ok":true,"already":true,"port":'"$PORT"'}'; return 0; fi
    [ -n "$MY_BUSYBOX" ] || { echo '{"ok":false,"err":"no_busybox"}'; return 1; }
    build_www
    "$MY_BUSYBOX" httpd -p "127.0.0.1:$PORT" -h "$WWW" >/dev/null 2>&1 &
    sleep 1
    _p=$(pgrep -f "httpd -p 127.0.0.1:$PORT" 2>/dev/null | head -n1)
    [ -z "$_p" ] && _p=$(pgrep -f "busybox httpd" 2>/dev/null | head -n1)
    [ -n "$_p" ] && echo "$_p" > "$PIDF"
    if running; then
        echo '{"ok":true,"port":'"$PORT"',"url":"http://127.0.0.1:'"$PORT"'/","pid":'"${_p:-0}"'}'
    else
        echo '{"ok":false,"err":"start_failed"}'
    fi
}

stop() {
    if [ -f "$PIDF" ]; then
        kill "$(cat "$PIDF" 2>/dev/null)" 2>/dev/null
        rm -f "$PIDF"
    fi
    pkill -f "httpd -p 127.0.0.1:$PORT" 2>/dev/null
    echo '{"ok":true,"stopped":true}'
}

status() {
    if running; then
        echo '{"running":true,"port":'"$PORT"',"url":"http://127.0.0.1:'"$PORT"'/"}'
    else
        echo '{"running":false,"port":'"$PORT"'}'
    fi
}

case "$1" in
    start)   start ;;
    stop)    stop ;;
    restart) stop >/dev/null; start ;;
    status)  status ;;
    url)     printf 'http://127.0.0.1:%s/\n' "$PORT" ;;
    *)       status ;;
esac
