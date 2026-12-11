# 濹瑶调度 · Moyao Scheduler

[![release](https://img.shields.io/badge/version-v2.0.0-4ea1ff.svg)](https://github.com/qiuyueai/moyao-scheduler/releases)
[![license](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![platform](https://img.shields.io/badge/platform-KernelSU%20%7C%20APatch%20%7C%20Magisk-3ddc84.svg)](#安装)
[![android](https://img.shields.io/badge/android-12%2B%20(root)-3ddc84.svg)](#安装)

> 骁龙平台的**能耗实验室 + 调度中枢**：功耗/电流/电压/温度全量采样 → 芯片能耗曲线 → 20 轮容量标定 →
> 衰减/内阻建模 → **三档 + 阅读档调度** → **强行接管** → 应用扫描与云控冻结 →
> **夜间 AI 自动调试** → **压力测试（峰值/温度墙/降频曲线）** → 证据链留痕。

---

## 技术栈与权重

### 运行时构成

| 层 | 技术 | 代码量 | 权重 |
|---|---|---|---|
| **模块核心** | POSIX shell（mksh / toybox ash） | 26 脚本 / ~5800 行 | **55%** |
| **WebUI** | 单文件 HTML + Canvas（构建时内联模块） | 1 文件 / ~2900 行 | 25% |
| **原生 APK**（开发中） | Java 17 + 原生 View（无 XML、无 Gradle） | 14 类 / ~4200 行 | 15% |
| **构建工具** | Python 3（package / check / build_webui / build_apk） | 4 脚本 / ~700 行 | 5% |

### 算法构成

| 算法 | 方法 | 权重 |
|---|---|---|
| **容量标定** | 加权中位数 + IQR 剔除 + 时间衰减权重 + 贝叶斯收缩 | **22%** |
| **能耗分析** | 电压积分 + 熄屏 P10 基线扣除 + P95 分位 | 18% |
| **衰减预测** | 线性 + 幂律双模型，AICc 选优 | 15% |
| **内阻估计** | Theil–Sen 回归 + Arrhenius 温补（Ea=0.35eV） | 12% |
| **健康分级** | 容量比预判 / 20 轮实测切换 + 魔改检测（4 信号） | 10% |
| **调度决策** | 场景识别（两次迟滞）+ 三档百分比 + 频率吸附 | 10% |
| **AI 调优** | 本地规则 + 云端 LLM 叠加，温和约束（单簇 ≤5%） | 8% |
| **负反馈** | 掉帧率 >5% 自动回退 5% | 5% |

### 采样与单位约定

```
采样间隔：充电或亮屏 10s，其余 60s
温度：battery/temp 为 0.1℃（350 = 35.0℃），部分内核为毫℃
电压：2S 串联时 sysfs 给总电压，单芯 = 总压 / 电芯数
能量：E = 容量 × 单芯标称 3.85V（不是总电压，否则翻倍）
```

---

## 已测试机型

| 机型 | SoC | 系统 | 状态 |
|---|---|---|---|
| **小米 MIX 4**（2106118C / odin） | **骁龙 888+**（SM8350-AC） | Android 17 / SDK 37 | ✅ 主力测试机 |
| 其它骁龙机型 | SM6xxx–SM8xxx | Android 12+ | ⚪ 走通用模型，`selfcheck.sh` 自检 |

**MIX 4 实测**（`stress.sh` 解除温控后满载）：

```
大核峰值   2995 MHz   中核峰值   2419 MHz   双簇可同时满频
功率峰值   4.45 W
温度峰值   CPU 79.6℃   SoC 78.6℃   GPU 62.3℃
电池       4500mAh 双电芯 · 标称 17.4Wh · 120W
```

---

## 核心能力

### 强行接管调度（v2.0 新增）

```bash
ctl.sh sched takeover on        # 开启接管
ctl.sh sched takeover status    # 查看状态
ctl.sh sched takeover off       # 关闭
```

开启后守护每 8 次采样校正一次频率上限，被温控或第三方模块改写会自动改回。

**实测闭环**：
```
压制 policy7 到 844800  →  maintain  →  1785600  (daily 目标)
再压到 960000           →  maintain  →  1785600  (持续接管)
关闭接管后压制 844800   →  不干预  →  844800    (开关有效)
```

### 调度有效性验证

```bash
ctl.sh verify run 5    # 四档各稳定 5s，对比目标/读回/实际
ctl.sh verify watch 60 # 持续监控，检测"写进去被打回"
```

判定：`full`（上限读回 == 目标）/ `clamped`（被压制）/ `nochange`（未生效）

已知压制源：`thermal-cpufreq-4`、`thermal-cpufreq-7`、`mi_thermald`。用 `thermal takeover on` 解除。

### 换机体检

```bash
ctl.sh selfcheck    # 9 大类 35 项检查
```

实测：`PASS 35 / WARN 1 / FAIL 0`

### 其余能力

| 能力 | 命令 | 说明 |
|---|---|---|
| 三档 + 阅读档 | `sched mode daily\|game\|turbo\|reading` | 100/58/60 · 100/87/81 · 100/100/100 · 70/45/40 |
| GPU 调优 | `sched gpu mode powersave\|balance\|performance\|fast` | kgsl devfreq |
| 电池健康 | `battery health` | 预判/实测双模式 + 魔改检测 |
| 充电管理 | `charge limit <mA>` / `charge max <pct>` | 仅 `constant_charge_current` 可写 |
| 规则引擎 | `rules add <name> <cond> <action>` | 条件→动作，守护每 2 分钟评估 |
| 掉帧采集 | `jank sample` | 接 autotune 负反馈 |
| 夜间 AI 调试 | `autotune status` | 22:00–06:00 + 充电 + ≥60% |
| 压力测试 | `stress detach 5m 8` | 3–15 分钟，输出降频曲线 |
| 证据链 | `evidence verify` | 哈希链，143 条已验证 |

---

## 安装

1. 从 [Releases](https://github.com/qiuyueai/moyao-scheduler/releases) 下载 zip
2. KernelSU / APatch / Magisk → 模块 → 从本地安装 → 重启
3. 刷入后跑 `ctl.sh selfcheck` 确认设备兼容

**打开方式**：

| 方式 | 说明 |
|---|---|
| 模块管理器 WebUI | APatch / KernelSU 点「打开」 |
| 浏览器 | `http://127.0.0.1:8899/` |
| 命令行 | `ctl.sh <命令>` |
| **原生 APK**（开发中） | 7 页面，通知栏常驻 |

---

## 目录结构

```
moyao-scheduler/
├── module.prop / customize.sh / service.sh / action.sh / uninstall.sh
├── scripts/                 26 个 shell 脚本
│   ├── common.sh            公共函数（单位归一、SoC 识别、电芯识别）
│   ├── ctl.sh               统一入口
│   ├── collect.sh           采样守护
│   ├── sched.sh             三档调度 + GPU + 接管
│   ├── thermal.sh           温控开关
│   ├── charge.sh            充电管理
│   ├── battery.sh           健康分级
│   ├── apps.sh              应用扫描/冻结
│   ├── profile.sh           设备印象 + 学习
│   ├── autotune.sh          夜间调试
│   ├── rules.sh             规则引擎
│   ├── stress.sh            压力测试
│   ├── verify.sh            调度验证
│   ├── selfcheck.sh         换机体检
│   ├── jank.sh              掉帧采集
│   ├── bench.sh             短基准
│   ├── calibrate.sh         容量标定
│   ├── evidence.sh          证据链
│   └── ...
├── webroot/
│   ├── index.src.html       WebUI 源（含 @@INJECT 占位）
│   ├── index.html           构建产物
│   └── src/power-chart.js   图表模块
├── tools/
│   ├── build_webui.py       WebUI 构建
│   ├── package.py           模块打包
│   └── check.py             结构校验
├── tests/test_shell.sh      67 个断言
└── docs/
```

**APK 源码**（独立构建，见《开发手册》）：`com.moyao.scheduler` 14 个类

---

## 构建

```bash
# WebUI（改 index.src.html / src/*.js 后必须重跑）
python tools/build_webui.py --src .

# 校验
python tools/check.py --root .

# 打包
python tools/package.py --src . --out dist/moyao-scheduler-v2.0.0.zip

# 单测
sh tests/test_shell.sh          # 67 断言
node tools/test_algo.js         # 36 断言
```

---

## 已知限制

### 硬件 / 系统层面

1. **频率上限最终由内核 thermal 决定**：模块能接管（`sched takeover`），但关不掉 110℃ 硬件保护
2. **`voltage_max` 内核锁定不可写**：充电上限只能用「到线后把电流压到最低」变相实现
3. **`usb/input_current_limit` 写入即被覆盖**：充电限流只能走 `constant_charge_current`
4. **GPU 压不满**：shell 产生不了图形负载，只能观察频率
5. **部分内核的 `battery/temp` 单位不一致**：可能是 0.1℃（350=35.0℃）或毫℃（35000）

### 采样 / 精度

6. **压测采样在满载下会被饿死**：8 线程满载时 shell 抢不到 CPU，2s 间隔实际 6–7s
7. **`apps scan` 要 43 秒**：`refresh()` 只读缓存，缓存不会自动过期
8. **20 轮标定需要时间**：未满 20 轮前健康度用容量比预判，精度有限
9. **内阻需要大电流阶跃**：ΔI < 300mA 的样本会被跳过，样本不足时整卡隐藏

### AI

10. **AI 必须先配 API Key**：`ctl.sh ai key <你的Key>`，未配置时 `ai prompt` / `ai analyze` 返回 `no_key`
11. **AI 依赖设备能访问厂商 API**：本地 Ollama 需要设备上跑着服务
12. **AI 只做建议不做执行**：`profile ai` 给方案，实际应用要 `profile apply`

### APK（开发版）

13. **APK 未随模块分发**：需单独安装，源码在桌面开发包里
14. **APK 电池 / 芯片页数据对接未完成**：两套取数机制并存（页面自管 vs 框架推送）
15. **`device.prop` 里的 `soc_hint` 是安装时快照**：重装或换 ROM 后可能显示 `unknown`，但 `soc_family()` 本身是动态计算的，不影响调度

### 工程

16. **APK 工具链必须在英文路径**：中文路径会让 `aapt2` 报「数据无效」
17. **keystore 未入库**：换环境无法签同一签名，升级要卸载重装

---

## 许可

MIT License · 作者 **LINMEYAO**

