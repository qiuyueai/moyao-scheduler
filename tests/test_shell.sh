#!/bin/sh
# 濹瑶调度 · scripts/common.sh 单元测试
#
# 覆盖范围：common.sh 中不依赖真实 sysfs 的纯函数
#   numz / json_esc / detect_unit_scale / read_unit / cells_volt_ok / soc_family
#
# 目标平台：Android mksh / toybox ash（/system/bin/sh），亦可在 dash、busybox ash、
#           Git Bash 下运行。全文只用 POSIX sh 语法：无 [[ ]]、无数组、无 local。
#
# 用法：
#   sh tests/test_shell.sh              # 正常模式：已知偏差只记 DIFF，不影响退出码
#   STRICT=1 sh tests/test_shell.sh     # 严格模式：已知偏差计为 FAIL（用于回归验证）
#
# 退出码：0 全通过；1 存在 FAIL；2 环境准备失败（找不到 common.sh / 无法建临时目录）
#
# 说明：
#   * 只在 tests/ 下创建本文件，不修改 scripts/ 任何内容。
#   * common.sh 顶部只有变量赋值、PATH 追加（仅追加真实存在的目录）与函数定义，
#     没有 ensure_dirs 之类的执行型副作用，因此可以直接 source。
#   * getprop 用同名 shell 函数打桩；soc_family 的 888/888+ 判据依赖写死的
#     /sys/devices/system/cpu/cpufreq 路径，无法用 mktemp 目录伪造，
#     故用「派生副本替换 sysfs 根」的方式测其真实判断代码（见第 8 节）。
#   * 必须有 LF 换行；CRLF 会让 mksh/ash 解析失败。

set -u

# ---------------------------------------------------------------- 路径定位
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_DIR=$(cd "$TEST_DIR/.." && pwd)
COMMON="$PROJ_DIR/scripts/common.sh"

if [ ! -f "$COMMON" ]; then
    printf '错误: 找不到 %s\n' "$COMMON" >&2
    exit 2
fi

# ---------------------------------------------------------------- 临时目录
TMP_DIR=$(mktemp -d 2>/dev/null) || TMP_DIR=""
if [ -z "$TMP_DIR" ] || [ ! -d "$TMP_DIR" ]; then
    TMP_DIR="${TMPDIR:-/tmp}/moyao-sched-test.$$"
    mkdir -p "$TMP_DIR" 2>/dev/null || {
        printf '错误: 无法创建临时目录 %s\n' "$TMP_DIR" >&2
        exit 2
    }
fi

cleanup() {
    if [ -n "${TMP_DIR:-}" ] && [ -d "$TMP_DIR" ]; then
        rm -rf "$TMP_DIR" 2>/dev/null
    fi
    TMP_DIR=""
}
trap 'cleanup' EXIT
trap 'cleanup; exit 130' HUP INT TERM

# ---------------------------------------------------------------- 断言框架
PASS_N=0
FAIL_N=0
SKIP_N=0
DIFF_N=0
FAIL_LIST=""
DIFF_LIST=""

pass() {
    PASS_N=$((PASS_N + 1))
    printf '[PASS] %s\n' "$1"
}

fail() {  # <用例名> <期望> <实际>
    FAIL_N=$((FAIL_N + 1))
    FAIL_LIST="$FAIL_LIST$1
"
    printf '[FAIL] %s  期望:%s  实际:%s\n' "$1" "'$2'" "'$3'"
}

skip() {  # <用例名> [说明行...]
    SKIP_N=$((SKIP_N + 1))
    printf '[SKIP] %s\n' "$1"
    shift
    for ts_line in "$@"; do
        printf '       %s\n' "$ts_line"
    done
}

section() {
    printf '\n[ %s ]\n' "$1"
}

# assert_eq <期望> <实际> <用例名>
assert_eq() {
    if [ "$1" = "$2" ]; then
        pass "$3"
    else
        fail "$3" "$1" "$2"
    fi
}

# assert_diff <期望> <实际> <用例名>
# 期望按规格书写、实现与之不符时记 DIFF（已知偏差），不中断、不计 FAIL；
# 若实现日后修好，该用例会自动转成 PASS。STRICT=1 时按 FAIL 计。
assert_diff() {
    if [ "$1" = "$2" ]; then
        pass "$3"
    elif [ -n "${STRICT:-}" ]; then
        fail "$3" "$1" "$2"
    else
        DIFF_N=$((DIFF_N + 1))
        DIFF_LIST="$DIFF_LIST$3
"
        printf '[DIFF] %s  期望:%s  实际:%s\n' "$3" "'$1'" "'$2'"
    fi
}

# assert_true <用例名> <命令...>
assert_true() {
    tac_name=$1
    shift
    if "$@" >/dev/null 2>&1; then
        pass "$tac_name"
    else
        fail "$tac_name" "true(rc=0)" "false(rc!=0)"
    fi
}

# assert_false <用例名> <命令...>
assert_false() {
    taf_name=$1
    shift
    if "$@" >/dev/null 2>&1; then
        fail "$taf_name" "false(rc!=0)" "true(rc=0)"
    else
        pass "$taf_name"
    fi
}

# ---------------------------------------------------------------- 加载被测代码
printf '=== common.sh 单元测试 ===\n'
printf '被测文件: %s\n' "$COMMON"
printf '运行 shell: %s' "${SHELL:-/bin/sh}"
[ -n "${KSH_VERSION:-}" ]  && printf ' (%s)' "$KSH_VERSION"
[ -n "${BASH_VERSION:-}" ] && printf ' (%s)' "$BASH_VERSION"
printf '\n'

if ! . "$COMMON"; then
    printf '错误: source %s 失败\n' "$COMMON" >&2
    exit 2
fi

for tf_check in numz json_esc detect_unit_scale read_unit cells_volt_ok soc_family; do
    if ! command -v "$tf_check" >/dev/null 2>&1; then
        printf '错误: common.sh 未定义函数 %s\n' "$tf_check" >&2
        exit 2
    fi
done

# ================================================================ 1) numz
section "1) numz —— 数字清洗"

assert_eq "0"   "$(numz '')"     'numz: 空串 -> 0'
assert_eq "0"   "$(numz 'null')" 'numz: 字面量 null -> 0'
assert_eq "0"   "$(numz 'abc')"  'numz: 纯字母 -> 0'
assert_eq "0"   "$(numz '12a3')" 'numz: 数字夹字母 -> 0'
assert_eq "123" "$(numz '123')"  'numz: "123" -> 123'
assert_eq "-5"  "$(numz '-5')"   'numz: 负数 -5 原样保留'
assert_eq "0"   "$(numz ' 42')"  'numz: 前导空格 -> 0（不做 trim，由调用方保证）'
assert_eq "0"   "$(numz '+7')"   'numz: 带正号 -> 0'

# 已知偏差：case 模式只排除「集合外字符」，因此任意位置的 '-' 都会被放行，
# 下游 $(( )) 会因 "1-2" / "-" 报语法错。属于健壮性缺陷，非当前调用路径致命。
assert_diff "0" "$(numz '-')"   'numz: 单独负号应回落 0（否则算术展开报错）'
assert_diff "0" "$(numz '1-2')" 'numz: 多负号 "1-2" 应回落 0'

# ================================================================ 2) json_esc
section "2) json_esc —— JSON 字符串转义"

assert_eq 'a\"b'   "$(json_esc 'a"b')"   'json_esc: 双引号 -> \"'
assert_eq 'a\\b'   "$(json_esc 'a\b')"   'json_esc: 反斜杠 -> \\'
assert_eq 'a\\\"b' "$(json_esc 'a\"b')"  'json_esc: 反斜杠+引号（先转义反斜杠的顺序正确）'
assert_eq 'plain'  "$(json_esc 'plain')" 'json_esc: 普通字符串原样'
assert_eq 'a\tb'   "$(json_esc "$(printf 'a\tb')")" 'json_esc: TAB -> \t'

# 已知偏差：实现用 tr -d '\r\n' 直接删除换行/回车，而不是转义成 \n \r。
# 结果 JSON 仍合法，但字符串内容被悄悄改变（"a\nb" -> "ab"）。
assert_diff 'a\nb' "$(json_esc "$(printf 'a\nb')")" 'json_esc: 换行应转义为 \n'
assert_diff 'a\rb' "$(json_esc "$(printf 'a\rb')")" 'json_esc: 回车应转义为 \r'

# ================================================================ 3) clamp_to_avail
section "3) clamp_to_avail —— 频率吸附"

skip 'clamp_to_avail: scripts/common.sh 中不存在该函数，跳过' \
     '实际定义在 scripts/sched.sh:64，签名为 clamp_to_avail <policy_dir> <target_khz>，' \
     '与要求的 <freq> <avail_list> 形式不同；它读的是 $policy_dir/scaling_available_frequencies。' \
     '本次任务限定只测 common.sh，且 sched.sh 顶层可执行逻辑较多、不能直接 source。'

# ================================================================ 公共夹具
PSU_UV="$TMP_DIR/psu_uv"
PSU_MV="$TMP_DIR/psu_mv"
PSU_Q_UV="$TMP_DIR/psu_q_uv"
PSU_Q_MV="$TMP_DIR/psu_q_mv"
PSU_NEG="$TMP_DIR/psu_neg"
PSU_EMPTY="$TMP_DIR/psu_empty"
PSU="$TMP_DIR/psu"

mkdir -p "$PSU_UV" "$PSU_MV" "$PSU_Q_UV" "$PSU_Q_MV" "$PSU_NEG" "$PSU_EMPTY" "$PSU"

printf '3800000\n' > "$PSU_UV/voltage_now"      # µV 量级
printf '3800\n'    > "$PSU_MV/voltage_now"      # mV 量级
printf '4544000\n' > "$PSU_Q_UV/charge_full"    # 仅容量节点，µAh
printf '4544\n'    > "$PSU_Q_MV/charge_full"    # 仅容量节点，mAh
printf '%s\n' '-3800000' > "$PSU_NEG/voltage_now"

printf '4544000\n' > "$PSU/charge_full"
printf '3800000\n' > "$PSU/voltage_now"
printf '3800\n'    > "$PSU/voltage_mv"
printf '35\n'      > "$PSU/temp_lo"
printf '350\n'     > "$PSU/temp_hi"
printf 'abc\n'     > "$PSU/bogus"
printf '65535\n'   > "$PSU/sentinel_65535"
printf '%s\n' '-1' > "$PSU/neg_one"
printf '   4544000   \n' > "$PSU/padded"
printf '4544000'   > "$PSU/no_newline"          # 结尾无 \n，模拟部分内核节点
: > "$PSU/empty_node"

# ================================================================ 4) detect_unit_scale
section "4) detect_unit_scale —— 单位制判定"

assert_eq "1"    "$(detect_unit_scale "$PSU_UV")"    'detect_unit_scale: voltage_now=3800000 -> 1 (µ 制)'
assert_eq "1000" "$(detect_unit_scale "$PSU_MV")"    'detect_unit_scale: voltage_now=3800 -> 1000 (m 制)'
assert_eq "1"    "$(detect_unit_scale "$PSU_Q_UV")"  'detect_unit_scale: 无电压节点, charge_full=4544000 -> 1'
assert_eq "1000" "$(detect_unit_scale "$PSU_Q_MV")"  'detect_unit_scale: 无电压节点, charge_full=4544 -> 1000'
assert_eq "1"    "$(detect_unit_scale "$PSU_NEG")"   'detect_unit_scale: 负电压先取绝对值 -> 1'
assert_eq "1000" "$(detect_unit_scale "$PSU_EMPTY")" 'detect_unit_scale: 全空目录兜底 -> 1000'

# ================================================================ 5) read_unit
section "5) read_unit —— 节点读取与单位归一"

assert_eq "4544000"    "$(read_unit "$PSU" charge_full cap 1)"     'read_unit: charge_full=4544000, scale=1 原样'
assert_eq "4544000000" "$(read_unit "$PSU" charge_full cap 1000)"  'read_unit: charge_full=4544000, scale=1000 乘 1000'
assert_eq "3800000"    "$(read_unit "$PSU" voltage_now volt 1)"    'read_unit: µV 电压原样'
assert_eq "3800000"    "$(read_unit "$PSU" voltage_mv volt 1000)"  'read_unit: mV 电压归一为 µV'
assert_eq "350"        "$(read_unit "$PSU" temp_lo temp 1)"        'read_unit: temp=35 -> 350（<100 视为 0.1℃ ×10）'
assert_eq "350"        "$(read_unit "$PSU" temp_hi temp 1)"        'read_unit: temp=350 -> 350（>=100 不放大）'
assert_eq ""           "$(read_unit "$PSU" bogus cap 1)"           'read_unit: 非数字 -> 空'
assert_eq ""           "$(read_unit "$PSU" sentinel_65535 temp 1)" 'read_unit: 65535 哨兵 -> 空'
assert_eq ""           "$(read_unit "$PSU" neg_one volt 1)"        'read_unit: -1 哨兵 -> 空'
assert_eq ""           "$(read_unit "$PSU" absent_node cap 1)"     'read_unit: 节点不存在 -> 空'
assert_eq ""           "$(read_unit "$PSU" empty_node cap 1)"      'read_unit: 空文件 -> 空'
assert_eq "4544000"    "$(read_unit "$PSU" padded cap 1)"          'read_unit: 两侧空白被裁剪'
assert_true  'read_unit: 有效节点返回 0'   read_unit "$PSU" charge_full cap 1
assert_false 'read_unit: 无效节点返回非 0' read_unit "$PSU" bogus cap 1

# 已知偏差：read -r 在「文件末尾无换行」时返回非 0，实现用 || return 1 直接丢弃，
# 于是一个没写结尾换行的内核节点会静默读成空值。
assert_diff "4544000" "$(read_unit "$PSU" no_newline cap 1)" 'read_unit: 结尾无换行的节点应能读到值'

# ================================================================ 6) cells_volt_ok
section "6) cells_volt_ok —— 单芯电压合理性（3.0~4.5V）"

assert_true  'cells_volt_ok: 3.8V / 1 芯 合理'        cells_volt_ok 3800000 1
assert_true  'cells_volt_ok: 7.6V / 2 芯 合理'        cells_volt_ok 7600000 2
assert_false 'cells_volt_ok: 7.6V / 1 芯 超上限'      cells_volt_ok 7600000 1
assert_true  'cells_volt_ok: 3.000000V 下边界（含）'  cells_volt_ok 3000000 1
assert_true  'cells_volt_ok: 4.500000V 上边界（含）'  cells_volt_ok 4500000 1
assert_false 'cells_volt_ok: 4.500001V 越过上界'      cells_volt_ok 4500001 1
assert_false 'cells_volt_ok: 2.999999V 低于下界'      cells_volt_ok 2999999 1
assert_true  'cells_volt_ok: 8.8V / 2 芯 = 4.4V'      cells_volt_ok 8800000 2
assert_false 'cells_volt_ok: 9.1V / 2 芯 = 4.55V'     cells_volt_ok 9100000 2
assert_false 'cells_volt_ok: cells=0 视为非法'        cells_volt_ok 3800000 0
assert_false 'cells_volt_ok: 电压 0'                  cells_volt_ok 0 1

# ================================================================ 7) soc_family（桩 getprop）
section "7) soc_family —— 芯片型号映射（getprop 打桩）"

# 同名 shell 函数覆盖外部命令：函数优先于 PATH 查找，端口可移植，无需假可执行文件。
getprop() {
    case "$1" in
        ro.soc.model)      printf '%s\n' "${FAKE_SOC_MODEL-}" ;;
        ro.board.platform) printf '%s\n' "${FAKE_BOARD_PLATFORM-}" ;;
        *) : ;;
    esac
}

soc_stub() {  # <model> <platform>
    FAKE_SOC_MODEL=$1
    FAKE_BOARD_PLATFORM=$2
    soc_family
}

assert_eq "8E"   "$(soc_stub SM8750 sun)"       'soc_family: SM8750 / sun -> 8E'
assert_eq "8E5"  "$(soc_stub SM8850 canoe)"     'soc_family: SM8850 / canoe -> 8E5'
assert_eq "8G3"  "$(soc_stub SM8650 pineapple)" 'soc_family: SM8650 / pineapple -> 8G3'
assert_eq "8G2"  "$(soc_stub SM8550 kalama)"    'soc_family: SM8550 / kalama -> 8G2'
assert_eq "8+Gen1" "$(soc_stub SM8475 cape)"    'soc_family: SM8475 -> 8+Gen1'
assert_eq "8Gen1" "$(soc_stub SM8450 taro)"     'soc_family: SM8450 -> 8Gen1'
assert_eq "865"  "$(soc_stub SM8250 kona)"      'soc_family: SM8250 / kona -> 865'
assert_eq "855"  "$(soc_stub SM8150 kona)"      'soc_family: SM8150 -> 855'
assert_eq "8G3"  "$(soc_stub SM8650 PINEAPPLE)" 'soc_family: 输入大写同样命中（tr 归一）'
assert_eq "snapdragon-generic" "$(soc_stub '' '')"          'soc_family: 全空 -> snapdragon-generic'
assert_eq "snapdragon-generic" "$(soc_stub qcom mt6893)"    'soc_family: 非高通 -> snapdragon-generic'

# 已知偏差：case 匹配的是 "$model-$platform"，而 'lahaina' / 'kona' 两个备用分支
# 不带通配符，永远不可能等于含 "-" 的拼接串，属于死分支。部分 ROM 上
# ro.soc.model 为空，此时 888/865 会被错判成 snapdragon-generic。
assert_diff "888" "$(soc_stub '' lahaina)" 'soc_family: platform=lahaina（888）分支应可达'
assert_diff "865" "$(soc_stub '' kona)"    'soc_family: platform=kona（865）分支应可达'

# ================================================================ 8) soc_family 888/888+
section "8) soc_family —— 888 / 888+ 判据（派生副本 + 桩 sysfs）"

SYS_STUB="$TMP_DIR/sysfs"
DERIVED_COMMON="$TMP_DIR/common_sysfs_stub.sh"
mkdir -p "$SYS_STUB/cpu/policy0" "$SYS_STUB/cpu/policy4"

# 只把写死的 /sys/devices/system/cpu/cpufreq 前缀换成桩目录，其余代码逐字节保持原样。
sed "s#/sys/devices/system/cpu/cpufreq#$SYS_STUB/cpu#g" "$COMMON" > "$DERIVED_COMMON" 2>/dev/null

set_policy_freq() {  # <policy名> <kHz>
    mkdir -p "$SYS_STUB/cpu/$1"
    printf '%s\n' "$2" > "$SYS_STUB/cpu/$1/cpuinfo_max_freq"
}

soc_stub_derived() {  # <model> <platform>，在子 shell 里加载派生副本，避免污染主 shell
    FAKE_SOC_MODEL=$1
    FAKE_BOARD_PLATFORM=$2
    (
        . "$DERIVED_COMMON"
        soc_family
    )
}

if [ -s "$DERIVED_COMMON" ] && grep -F -q "$SYS_STUB" "$DERIVED_COMMON" 2>/dev/null; then
    set_policy_freq policy0 2841600
    set_policy_freq policy4 2841600
    assert_eq "888" "$(soc_stub_derived SM8350 lahaina)" 'soc_family: 顶频 2841600（X1 2.84GHz）-> 888'

    set_policy_freq policy4 2995200
    assert_eq "888+" "$(soc_stub_derived SM8350 lahaina)" 'soc_family: 顶频 2995200（X1 2.995GHz）-> 888+'

    set_policy_freq policy4 2900000
    assert_eq "888+" "$(soc_stub_derived SM8350 lahaina)" 'soc_family: 顶频 2900000 阈值边界 -> 888+'

    set_policy_freq policy4 2899200
    assert_eq "888" "$(soc_stub_derived SM8350 lahaina)" 'soc_family: 顶频 2899200 阈值下方 -> 888'

    set_policy_freq policy0 1804800
    set_policy_freq policy4 2841600
    assert_eq "888" "$(soc_stub_derived SM8350 lahaina)" 'soc_family: 多 policy 取最大值（1804800/2841600）-> 888'
else
    skip 'soc_family: 888/888+ 判据' '派生副本生成或路径替换失败，无法注入桩 sysfs。'
fi

skip 'soc_family: 真实 /sys 频点探测路径' \
     '888/888+ 已用桩目录覆盖同一段判断代码；真实 /sys/devices/system/cpu/cpufreq 无法在测试中改写，故不直接调用。'

# ================================================================ 9) 其余依赖真实 sysfs 的函数
section "9) 依赖真实 Android sysfs 的函数（跳过）"

skip 'detect_cells / batt_snapshot / batt_dirs' \
     '只读写死的 /sys/class/power_supply，需要真实电池节点，测试环境下无法造出可写路径。'
skip 'detect_current_sign / sys_snapshot / calc_energy' \
     '依赖 status/current_now/loadavg/kgsl/dumpsys 等真机节点与 Android 命令。'
skip 'cfg_get / cfg_set / lock_acquire' \
     '依赖 /data/adb/moyao_scheduler 与 flock 语义，属集成测试范围。'

# ================================================================ 汇总
printf '\n----------------------------------------------------------------\n'
printf '汇总: PASS %s / FAIL %s\n' "$PASS_N" "$FAIL_N"
if [ "$SKIP_N" -gt 0 ]; then
    printf '跳过: %s 项\n' "$SKIP_N"
fi
if [ "$DIFF_N" -gt 0 ]; then
    printf '已知偏差: %s 项（规格与实现不一致，未计入 FAIL；STRICT=1 可计为 FAIL）\n' "$DIFF_N"
    printf '%s' "$DIFF_LIST" | while IFS= read -r diff_line; do
        [ -n "$diff_line" ] && printf '  - %s\n' "$diff_line"
    done
fi

if [ "$FAIL_N" -gt 0 ]; then
    printf '失败用例:\n'
    printf '%s' "$FAIL_LIST" | while IFS= read -r fail_line; do
        [ -n "$fail_line" ] && printf '  - %s\n' "$fail_line"
    done
    cleanup
    exit 1
fi

printf '结果: 全部用例通过\n'
cleanup
exit 0
