#!/system/bin/sh
# 濹瑶调度 · 应用引擎
#   apps.sh scan                     扫描全部应用并缓存
#   apps.sh list                     列出应用（JSON）
#   apps.sh info <pkg>               单应用详情
#   apps.sh freeze <pkg...>          冻结（记录可恢复）
#   apps.sh unfreeze <pkg...>        解冻
#   apps.sh restore-all              恢复本模块冻结过的全部
#   apps.sh frozen                   冻结记录
#   apps.sh cloud                    云控/遥测清单（分级 + 本机存在性）
#   apps.sh cloud-apply <l1|l2>      批量冻结该级别云控
#   apps.sh guard <pkg>              是否受保护
MODDIR=${0%/*}
. "$MODDIR/common.sh"
ensure_dirs

CACHE=$MY_DATA/apps.json
FROZEN_DB=$MY_DATA/frozen_db.conf
mkdir -p "$MY_DATA" 2>/dev/null
[ -f "$FROZEN_DB" ] || : > "$FROZEN_DB"

# ---------------- 中文名 ----------------
name_of() {
    case "$1" in
        com.tencent.mm) echo 微信 ;;
        com.tencent.mobileqq) echo QQ ;;
        com.tencent.tim) echo TIM ;;
        com.tencent.androidqqmail) echo QQ邮箱 ;;
        com.tencent.qqmusic) echo QQ音乐 ;;
        com.tencent.mtt) echo QQ浏览器 ;;
        com.tencent.wework) echo 企业微信 ;;
        com.tencent.tmgp.*) echo 腾讯游戏 ;;
        com.eg.android.AlipayGphone) echo 支付宝 ;;
        com.taobao.taobao) echo 淘宝 ;;
        com.taobao.idlefish) echo 闲鱼 ;;
        com.tmall.wireless) echo 天猫 ;;
        com.jingdong.app.mall) echo 京东 ;;
        com.xunmeng.pinduoduo) echo 拼多多 ;;
        com.sankuai.meituan) echo 美团 ;;
        me.ele) echo 饿了么 ;;
        com.sina.weibo) echo 微博 ;;
        com.xingin.xhs) echo 小红书 ;;
        com.zhihu.android) echo 知乎 ;;
        com.ss.android.ugc.aweme) echo 抖音 ;;
        com.ss.android.article.news) echo 今日头条 ;;
        com.smile.gifmaker) echo 快手 ;;
        tv.danmaku.bili|com.bilibili.app.in) echo 哔哩哔哩 ;;
        com.netease.cloudmusic) echo 网易云音乐 ;;
        com.netease.dwrg) echo 第五人格 ;;
        com.google.android.youtube) echo YouTube ;;
        com.google.android.gm) echo Gmail ;;
        com.google.android.apps.messaging) echo Google短信 ;;
        com.google.android.apps.bard) echo Gemini ;;
        com.google.android.apps.walletnfcrel) echo Google钱包 ;;
        com.google.android.apps.adm) echo 查找设备 ;;
        com.google.android.calendar) echo Google日历 ;;
        com.google.android.apps.photos) echo Google相册 ;;
        com.android.vending) echo Play商店 ;;
        com.google.android.gms) echo Google服务 ;;
        org.telegram.messenger|org.telegram.messenger.web) echo Telegram ;;
        com.instagram.android) echo Instagram ;;
        com.twitter.android) echo X ;;
        com.whatsapp) echo WhatsApp ;;
        com.facebook.katana) echo Facebook ;;
        com.discord) echo Discord ;;
        com.autonavi.minimap) echo 高德地图 ;;
        com.baidu.BaiduMap) echo 百度地图 ;;
        com.baidu.searchbox) echo 百度 ;;
        ctrip.android.view) echo 携程 ;;
        com.MobileTicket) echo 铁路12306 ;;
        com.sdu.didi.psnger) echo 滴滴出行 ;;
        cn.wps.moffice_eng) echo WPS ;;
        com.coolapk.market) echo 酷安 ;;
        com.taptap) echo TapTap ;;
        com.apple.android.music) echo AppleMusic ;;
        com.dragon.read.oversea.gp) echo 番茄小说 ;;
        com.hpbr.bosszhipin) echo BOSS直聘 ;;
        com.iguopin.app) echo 国聘 ;;
        com.sinovatech.unicom.ui) echo 中国联通 ;;
        cmb.pb) echo 招商银行 ;;
        com.PigeonGames.Phigros) echo Phigros ;;
        com.kobbin.leica.wmrebuild) echo 徕卡水印 ;;
        com.aerospire.mirror) echo 镜像工具 ;;
        com.sonickeyframe.app) echo Sonickeyframe ;;
        com.yd.circle) echo YD圈子 ;;
        com.follow.clash) echo Clash客户端 ;;
        com.tiktok.unlocker) echo TikTokUnlocker ;;
        my.maya.android) echo Maya ;;
        me.alzz.awsl) echo AWSL ;;
        me.bmax.apatch) echo APatch ;;
        io.github.a13e300.ksuwebui) echo KsuWebUI ;;
        io.github.hehe15855.dshxpandh) echo DSHXpand ;;
        io.github.mangi.eta) echo Eta ;;
        io.github.tophtab.lspstore) echo LSPStore ;;
        moe.shizuku.privileged.api) echo Shizuku ;;
        dev.vibboost.module) echo VibBoost ;;
        com.android.settings) echo 设置 ;;
        com.android.systemui) echo 系统界面 ;;
        com.android.phone) echo 电话 ;;
        com.android.dialer) echo 拨号 ;;
        com.android.contacts) echo 联系人 ;;
        com.android.documentsui) echo 文件 ;;
        com.android.launcher3) echo 桌面 ;;
        com.android.camera*) echo 相机 ;;
        com.android.vending) echo Play商店 ;;
        com.qualcomm.qti.devicestatisticsservice) echo 高通统计 ;;
        com.qti.qualcomm.datastatusnotification) echo 高通数据上报 ;;
        com.android.statementservice) echo 链接验证 ;;
        com.android.smspush) echo WAP推送 ;;
        com.google.android.gms.location.history) echo 位置历史 ;;
        com.android.frameworks.core.batterystatsviewer) echo 电池统计 ;;
        *) echo "" ;;
    esac
}

cat_of() {
    case "$1" in
        *apatch*|*magisk*|*kernelsu*|*ksuwebui*|*lspstore*|*shizuku*|*termux*|*dshxpand*) echo dev ;;
        com.tencent.mm|com.tencent.mobileqq|com.tencent.tim|org.telegram*|com.instagram*|com.twitter*|com.whatsapp|com.facebook*|com.discord|com.sina.weibo|com.xingin.xhs|com.zhihu.android|*messaging*) echo social ;;
        *aweme*|*gifmaker*|*bili*|*youtube*|*iqiyi*|*youku*|*qqlive*|*mgtv*|*article.news*) echo video ;;
        *cloudmusic*|*qqmusic*|*kugou*|*kuwo*|*spotify*|*music*) echo music ;;
        *taobao*|*tmall*|*jingdong*|*pinduoduo*|*suning*|*idlefish*) echo shop ;;
        *meituan*|me.ele|*dianping*) echo food ;;
        *minimap*|*BaiduMap*|*ctrip*|*MobileTicket*|*didi*|*12306*) echo travel ;;
        *tmgp*|*mihoyo*|*netease.dwrg*|*Phigros*|*supercell*|*.games.*|*riot*|*taptap*) echo game ;;
        *Alipay*|*wallet*|*unionpay*|cmb.*|*icbc*|*bank*) echo pay ;;
        *wps*|*office*|*microsoft*) echo office ;;
        com.android.*|*overlay*|*provider*|com.google.*|*qualcomm*|*qti*|android*) echo system ;;
        *) echo app ;;
    esac
}

guard() {
    case "$1" in
        com.android.systemui|com.android.settings|com.android.phone|com.android.shell|\
        com.android.packageinstaller|com.google.android.packageinstaller|\
        com.android.permissioncontroller|com.android.providers.*|com.android.server.*|\
        android|android.overlay.*|com.android.overlay.*|*overlay*|*\.rro*) return 0 ;;
        com.google.android.gms|com.google.android.gsf) return 0 ;;
        me.bmax.apatch|com.topjohnwu.magisk|me.weishu.kernelsu|moe.shizuku.privileged.api) return 0 ;;
        com.android.launcher3|*launcher*|*inputmethod*|*keyboard*|*\.ime*) return 0 ;;
        com.android.camera*|com.android.dialer|com.android.contacts|com.android.mms) return 0 ;;
        *) return 1 ;;
    esac
}

# ---------------- 扫描 ----------------
cmd_scan() {
    _user=$(pm list packages -3 2>/dev/null | sed 's/package://' | tr '\n' ' ')
    _sys=$(pm list packages -s 2>/dev/null | sed 's/package://' | tr '\n' ' ')
    _dis=$(pm list packages -d 2>/dev/null | sed 's/package://' | tr '\n' ' ')
    _sus=$(pm list packages --suspended 2>/dev/null | sed 's/package://' | tr '\n' ' ')
    _fg=$(dumpsys activity activities 2>/dev/null | grep -m1 'ResumedActivity' | sed 's/.*u0 //;s/ .*//')
    _fgpkg=${_fg%%/*}

    _tmp=$MY_DATA/.apps.$$
    printf '{"ts":%s,"foreground":"%s","apps":[' "$(now_ts)" "$(json_esc "$_fgpkg")" > "$_tmp"
    _first=1
    _nu=0; _ns=0
    for p in $_user $_sys; do
        [ -z "$p" ] && continue
        _kind=system
        case " $_user " in *" $p "*) _kind=user; _nu=$((_nu+1)) ;; *) _ns=$((_ns+1)) ;; esac
        _fz=0; case " $_dis " in *" $p "*) _fz=1 ;; esac
        _sp=0; case " $_sus " in *" $p "*) _sp=1 ;; esac
        _gd=0; if guard "$p"; then _gd=1; fi
        _nm=$(name_of "$p")
        [ -z "$_nm" ] && _nm=$(printf '%s' "$p" | awk -F. '{print $NF}')
        _ct=$(cat_of "$p")
        [ "$_first" = "1" ] || printf ',' >> "$_tmp"
        _first=0
        printf '{"pkg":"%s","name":"%s","kind":"%s","cat":"%s","frozen":%s,"suspended":%s,"guarded":%s}' \
            "$p" "$(json_esc "$_nm")" "$_kind" "$_ct" "$_fz" "$_sp" "$_gd" >> "$_tmp"
    done
    printf ']}\n' >> "$_tmp"
    mv -f "$_tmp" "$CACHE" 2>/dev/null
    chmod 0644 "$CACHE" 2>/dev/null
    _tot=$((_nu + _ns))
    printf '{"ok":true,"total":%s,"user":%s,"system":%s}\n' "$_tot" "$_nu" "$_ns"
}

cmd_list() {
    [ -f "$CACHE" ] || cmd_scan >/dev/null 2>&1
    if [ -f "$CACHE" ]; then cat "$CACHE"; else echo '{"ok":false,"err":"no_cache"}'; fi
}

cmd_info() {
    _p=$1
    [ -z "$_p" ] && { echo '{"ok":false,"err":"usage"}'; return 1; }
    _sz=0
    for f in $(pm path "$_p" 2>/dev/null | sed 's/package://'); do
        _s=$(stat -c %s "$f" 2>/dev/null)
        [ -n "$_s" ] && _sz=$((_sz + _s))
    done
    _ver=$(dumpsys package "$_p" 2>/dev/null | grep -m1 versionName | sed 's/.*=//' | tr -d ' ')
    printf '{"ok":true,"pkg":"%s","name":"%s","cat":"%s","version":"%s","size_kb":%s}\n' \
        "$_p" "$(json_esc "$(name_of "$_p")")" "$(cat_of "$_p")" "$(json_esc "$_ver")" "$((_sz / 1024))"
}

# ---------------- 冻结 ----------------

cmd_freeze() {
    _ok=0; _fail=0; _skip=0; _list=""
    for p in "$@"; do
        [ -z "$p" ] && continue
        if guard "$p"; then
            _skip=$((_skip+1)); _list="$_list${_list:+,}\"$p:guarded\""; continue
        fi
        if pm list packages -d 2>/dev/null | grep -qx "package:$p"; then
            _skip=$((_skip+1)); _list="$_list${_list:+,}\"$p:already\""; continue
        fi
        if pm disable-user --user 0 "$p" >/dev/null 2>&1; then
            grep -q "^$p|" "$FROZEN_DB" || printf '%s|%s\n' "$p" "$(now_ts)" >> "$FROZEN_DB"
            _ok=$((_ok+1)); _list="$_list${_list:+,}\"$p:ok\""
            sh "$MODDIR/evidence.sh" append freeze "$p" >/dev/null 2>&1
        else
            _fail=$((_fail+1)); _list="$_list${_list:+,}\"$p:fail\""
        fi
    done
    printf '{"ok":true,"frozen":%s,"failed":%s,"skipped":%s,"detail":[%s]}\n' "$_ok" "$_fail" "$_skip" "$_list"
}

cmd_unfreeze() {
    _ok=0; _fail=0
    for p in "$@"; do
        [ -z "$p" ] && continue
        if pm enable "$p" >/dev/null 2>&1; then
            _ok=$((_ok+1))
            grep -v "^$p|" "$FROZEN_DB" > "$FROZEN_DB.tmp" 2>/dev/null && mv -f "$FROZEN_DB.tmp" "$FROZEN_DB"
            sh "$MODDIR/evidence.sh" append unfreeze "$p" >/dev/null 2>&1
        else
            _fail=$((_fail+1))
        fi
    done
    printf '{"ok":true,"unfrozen":%s,"failed":%s}\n' "$_ok" "$_fail"
}

cmd_restore_all() {
    _n=0
    while IFS='|' read -r p ts; do
        [ -z "$p" ] && continue
        pm enable "$p" >/dev/null 2>&1 && _n=$((_n+1))
    done < "$FROZEN_DB"
    : > "$FROZEN_DB"
    printf '{"ok":true,"restored":%s}\n' "$_n"
}

cmd_frozen() {
    _first=1
    printf '{"ok":true,"items":['
    while IFS='|' read -r p ts; do
        [ -z "$p" ] && continue
        _fz=false
        pm list packages -d 2>/dev/null | grep -qx "package:$p" && _fz=true
        [ "$_first" = "1" ] || printf ','
        _first=0
        printf '{"pkg":"%s","name":"%s","ts":%s,"frozen":%s}' "$p" "$(json_esc "$(name_of "$p")")" "${ts:-0}" "$_fz"
    done < "$FROZEN_DB"
    printf ']}\n'
}

# ---------------- 云控 ----------------
CLOUD_FILE=$MY_DATA/cloud_list.txt
if [ ! -f "$CLOUD_FILE" ]; then
    cat > "$CLOUD_FILE" << 'EOF'
com.qualcomm.qti.devicestatisticsservice|L1|高通设备统计遥测
com.qti.qualcomm.datastatusnotification|L1|高通数据状态上报
com.android.statementservice|L1|应用链接验证
com.android.smspush|L1|WAP短信推送
com.google.android.gms.location.history|L1|Google位置历史
com.android.frameworks.core.batterystatsviewer|L1|电池统计查看器
com.google.android.apps.turbo|L1|Google智能电池
com.miui.msa|L1|小米广告服务
com.miui.systemAdSolution|L1|小米系统广告
com.miui.analytics|L1|小米统计
com.xiaomi.mipicks|L1|小米应用推荐
com.coloros.assistantscreen|L1|OPPO负一屏
com.oplus.statistics.rom|L1|OPPO统计
com.vivo.abe|L1|vivo云控引擎
com.samsung.android.kgclient|L1|三星Knox Guard
com.xiaomi.market|L2|小米应用商店
com.miui.player|L2|小米音乐
com.miui.video|L2|小米视频
com.heytap.browser|L2|OPPO浏览器
com.vivo.browser|L2|vivo浏览器
com.bbk.appstore|L2|vivo应用商店
com.huawei.android.pushagent|L2|华为推送(冻结后无通知)
com.hihonor.android.pushagent|L2|荣耀推送
EOF
fi

cmd_cloud() {
    _all=$(pm list packages 2>/dev/null | sed 's/package://' | tr '\n' ' ')
    _dis=$(pm list packages -d 2>/dev/null | sed 's/package://' | tr '\n' ' ')
    _first=1
    printf '{"ok":true,"items":['
    while IFS='|' read -r p lvl desc; do
        [ -z "$p" ] && continue
        case "$p" in \#*) continue ;; esac
        case " $_all " in *" $p "*) ;; *) continue ;; esac
        _isf=false
        case " $_dis " in *" $p "*) _isf=true ;; esac
        [ "$_first" = "1" ] || printf ','
        _first=0
        printf '{"pkg":"%s","level":"%s","desc":"%s","frozen":%s}' "$p" "$lvl" "$(json_esc "$desc")" "$_isf"
    done < "$CLOUD_FILE"
    printf ']}\n'
}

cmd_cloud_apply() {
    _lvl=$1
    [ -z "$_lvl" ] && { echo '{"ok":false,"err":"usage"}'; return 1; }
    _all=$(pm list packages 2>/dev/null | sed 's/package://' | tr '\n' ' ')
    _targets=""
    while IFS='|' read -r p lvl desc; do
        [ -z "$p" ] && continue
        [ "$lvl" = "$_lvl" ] || continue
        case " $_all " in *" $p "*) _targets="$_targets $p" ;; esac
    done < "$CLOUD_FILE"
    [ -z "$_targets" ] && { echo '{"ok":true,"frozen":0,"note":"none_present"}'; return 0; }
    cmd_freeze $_targets
}

case "$1" in
    scan)        cmd_scan ;;
    list)        cmd_list ;;
    info)        shift; cmd_info "$1" ;;
    freeze)      shift; cmd_freeze "$@" ;;
    unfreeze)    shift; cmd_unfreeze "$@" ;;
    restore-all) cmd_restore_all ;;
    frozen)      cmd_frozen ;;
    cloud)       cmd_cloud ;;
    cloud-apply) shift; cmd_cloud_apply "$1" ;;
    guard)       shift; if guard "$1"; then echo '{"guarded":true}'; else echo '{"guarded":false}'; fi ;;
    *)           cmd_scan ;;
esac
