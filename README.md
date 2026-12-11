# 濹瑶调度 · Moyao Scheduler

[![release](https://github.com/qiuyueai/moyao-scheduler/actions/workflows/release.yml/badge.svg)](https://github.com/qiuyueai/moyao-scheduler/actions/workflows/release.yml)
[![license](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![platform](https://img.shields.io/badge/platform-KernelSU%20%7C%20APatch%20%7C%20Magisk-3ddc84.svg)](#安装)
[![version](https://img.shields.io/badge/version-v1.9.0-4ea1ff.svg)](https://github.com/qiuyueai/moyao-scheduler/releases)

> 骁龙平台的**能耗实验室 + 调度中枢**：功耗/电流/电压/温度全量采样 → 芯片能耗曲线 → 容量标定 →
> 衰减/内阻建模 → **三档 CPU/GPU 调度** → **应用扫描与云控冻结** → **夜间 AI 自动调试** →
> **压力测试（峰值/温度墙/降频曲线）** → 证据链留痕。
>
> KernelSU / APatch / Magisk 模块形态，WebUI 内置，无需外部 App。

---

## 目录

- [它做什么](#它做什么)
- [已测试机型](#已测试机型)
- [安装](#安装)
- [WebUI 七个页面](#webui-七个页面)
- [调度系统](#调度系统)
- [应用管理](#应用管理)
- [AI 调优](#ai-调优)
- [压力测试与温控](#压力测试与温控)
- [容量标定与算法](#容量标定与算法)
- [命令速查](#命令速查)
- [证据链](#证据链)
- [数据与隐私](#数据与隐私)
- [目录结构](#目录结构)
- [构建与发布](#构建与发布)
- [已知限制](#已知限制)
- [许可](#许可)

---

## 它做什么

### 采集与分析

| 能力 | 说明 | 实现 |
|---|---|---|
| 实时采样 | 电量/电流/电压/功率/温度/状态/屏幕/CPU·GPU 频率负载/内存/进程数；充电或亮屏 10s，其余 60s | `scripts/collect.sh` |
| 能耗曲线 | 功率/电流/温度/频率多曲线，6h / 24h / 3d / 7d，可降采样到 720 点 | WebUI → 曲线 |
| 芯片能耗 | 峰值/平均/最低/P95 整机功率；扣熄屏基线后的芯片估算 | WebUI → 芯片 |
| 功率语义 | **充电功率与整机功耗分开**，充电时不给出错误的"整机功率" | `ctl.sh power` |
| 续航预测 | 用**放电样本中位功率**推算，给 P25–P75 区间；无放电数据时返回 `null` 而非瞎算 | `ctl.sh power` |
| 容量标定 | 满充 → 静置 30min → 放电至 5% 为一轮，最多 20 轮 | `scripts/calibrate.sh` |
| 衰减预测 | 容量–循环数线性 + 幂律双模型，AIC 选优，输出 500/800 循环容量与到 80% 的循环数 | WebUI → 电池 |
| 循环当量 | Σ\|ΔSoC\|/100，把零散充放电折算成等效全循环 | WebUI → 电池 |
| 内阻 | 相邻采样 ΔV/ΔI（要求 \|ΔI\|≥300mA），中位数 + IQR，Arrhenius 补偿到 25℃ | WebUI → 电池 |
| 数据可信度 | 采样完整/时间跨度/温度合规/电流稳定/标定轮次/容量一致/证据链 七因子加权 | WebUI → 概览 |

### 调度与控制

| 能力 | 说明 | 实现 |
|---|---|---|
| **三档调度** | 日常省电 / 游戏性能 / 火力全开，逐簇写 `scaling_max_freq`，写后读回校验 | `scripts/sched.sh` |
| **GPU 调优** | kgsl `devfreq/min_freq`·`max_freq`，四档预设 + 频点手选 | `scripts/sched.sh gpu` |
| **场景自动切换** | 每 20s 检测前台应用，命中游戏包切 `game`，两次迟滞防抖 | `sched.sh tick` |
| **应用扫描** | 区分用户/系统应用，11 类分类，90+ 中文名 | `scripts/apps.sh` |
| **云控冻结** | L1 广告统计 / L2 推送，多厂商规则，只列出本机存在的项 | `ctl.sh apps cloud` |
| **选择性冻结** | 任意应用冻结/解冻，受保护名单拦截，一键全部恢复 | `ctl.sh apps freeze` |
| **温控开关** | `thermal off` 解锁频率上限，`thermal on` 恢复 | `scripts/thermal.sh` |
| **压力测试** | 3–15 分钟满载，逐秒采样，输出峰值/温度墙/降频点/降频曲线 | `scripts/stress.sh` |

### AI 与自动化

| 能力 | 说明 | 实现 |
|---|---|---|
| 设备印象 | 硬件画像 + 7 天使用画像（功率/温度/CPU/GPU/亮屏占比） | `scripts/profile.sh` |
| 每日学习 | 每天采集一次，满 7 天给出稳定方案 | `profile.sh learn` |
| 本地算法 | 依据日均功率/温度/高温占比给出 CPU 百分比与 GPU 上下限 | `profile.sh propose` |
| **夜间自动调试** | 22:00–06:00 + 充电 + 电量≥60%，**温和调控**（单簇 ≤5%、小核不降） | `scripts/autotune.sh` |
| AI 调优 | 8 家厂商预选，模型拉取可关，输出一行 JSON 直接可写 | `ai.sh ask-profile` |
| 冻结建议 | AI 给出可冻结清单（**只建议不执行**） | `ai.sh analyze-freeze` |

---

## 已测试机型

| 机型 | SoC | 系统 | 状态 |
|---|---|---|---|
| **小米 MIX 4**（2106118C / odin） | **骁龙 888+**（SM8350-AC） | Android 17 / SDK 37 | ✅ 主力测试机，全功能验证通过 |
| 其它骁龙机型 | SM8xxx | Android 12+ | ⚪ 待验证，走通用模型 |

**小米 MIX 4 实测数据**（`stress.sh` 关闭温控限频后满载）：

```
大核峰值   2995 MHz   中核峰值   2419 MHz   双簇可同时满频
功率峰值   4.45 W
温度峰值   CPU 79.6℃   SoC 78.6℃   GPU 62.3℃
冷态均值   2957 MHz / 4.12 W
稳态均值   2899 MHz / 2.86 W / 79.1℃   （40s 窗口，降频 1.9%）
电池       4500mAh 双电芯 · 标称 17.4Wh · 120W 快充
屏幕       2400×1080 @120Hz
```

> 基准测试（`bench.sh`）：全核 5.55W、单核净 800mW、**302 µW/GHz**

SoC 识别按**大核最高频率**区分：`2841600 → 888`，`≥2900000 → 888+`。

---

## 安装

1. 从 [Releases](https://github.com/qiuyueai/moyao-scheduler/releases) 下载最新 zip
2. KernelSU / APatch / Magisk → 模块 → 从本地安装 → 选择 zip → 重启
3. 重启后模块列表点「打开」进入 WebUI

首次安装会自动建立 `/data/adb/moyao_scheduler/`（配置、采样、标定、日志、证据链、调优快照、导出），
复制默认配置 `lab.conf`（**升级不覆盖**），写入机型档案 `device.prop`，初始化证据链，拉起采集守护。

刷入后建议跑一次自检：

```bash
su -c sh /data/adb/modules/moyao_scheduler/scripts/selftest.sh
```

### 三种打开方式

| 方式 | 说明 |
|---|---|
| 模块管理器内置 WebUI | APatch / KernelSU 点「打开」 |
| 本地 HTTP | 浏览器访问 `http://127.0.0.1:8899/`（`ctl.sh httpd start` 启动） |
| 命令行 | `ctl.sh` 全部命令均可用 |

---

## WebUI 七个页面

| Tab | 内容 |
|---|---|
| **概览** | 电量环、充电/放电功率（分开）、芯片估算、续航区间、设备参数卡、运行状态、CPU 核心分配、数据可信度 |
| **曲线** | 功率/电流/温度/频率多曲线，6h–7d |
| **电池** | SOH、循环、内阻、衰减预测、标定轮次 |
| **芯片** | 峰值/平均/P95 功率、扣基线芯片估算 |
| **调度** | 三档切换、GPU 档位与频点、每簇上限、应用档位映射、**压力测试按钮组** |
| **应用** | 扫描统计、云控分组、筛选（用户/系统/已冻结）、搜索、逐条冻结 |
| **更多** | 设备印象与学习进度、**AI 设置**（厂商/模型/拉取开关/Key）、日志、证据链、诊断包 |

---

## 调度系统

### 三档参数（骁龙 888+ 实测）

| 档位 | 小核 A55 | 中核 A78 | 大核 X1 | 设计思路 |
|---|---|---|---|---|
| **日常省电** `daily` | 1805（全开） | 1324 | 1785 | 小核不压——社交应用的 UI/网络都在小核；中核 1.3G 是 A55 的 2 倍；大核留 1.78G 给突发 |
| **游戏性能** `game` | 1805 | 2000 | 2150 | 中核 87%、大核 81%，帧率优先 |
| **火力全开** `turbo` | 1805 | 2419 | 2995 | 全核硬件上限 |

**为什么日常档不压小核**：低频率导致社交 App 出错，通常是 GPU 掉频或内存紧张，不是 CPU 上限不够。
所以只压 CPU 上限，**GPU、内存参数、uclamp 全部不碰**，渲染链路不受影响。

### 场景自动切换

```bash
ctl.sh sched auto on                      # 开启
ctl.sh sched map com.tencent.tmgp.dfm game   # 给某 App 固定档位
ctl.sh sched status                       # 看当前档位与前台
```

每 2 次采样（≈20s）读一次 `dumpsys activity activities`（实测 0.03s），命中游戏包切 `game`，
其余回 `daily`。**两次迟滞**：同一目标连续出现 2 次才切，避免刷微博时来回抖动。

---

## 应用管理

```bash
ctl.sh apps scan                 # 扫描（本机 519 个：用户 54 / 系统 465）
ctl.sh apps list                 # 列表（含分类/冻结状态）
ctl.sh apps cloud                # 云控候选（分级）
ctl.sh apps cloud-apply L1       # 一键冻结全部 L1
ctl.sh apps freeze <pkg>         # 冻结
ctl.sh apps unfreeze <pkg>       # 解冻
ctl.sh apps restore-all          # 全部恢复
```

**受保护名单**（拒绝冻结）：SystemUI、设置、电话、桌面、输入法、GMS、Root 管理器、资源覆盖层。

**云控分级**：

| 级别 | 含义 | 示例 |
|---|---|---|
| L1 | 广告/统计/遥测，冻结无副作用 | 高通设备统计、高通数据上报、链接验证、WAP 推送、Google 位置历史 |
| L2 | 含推送，冻结后可能收不到通知 | 小米应用商店、华为/荣耀推送、vivo/OPPO 商店 |

---

## AI 调优

### 厂商预选（8 家）

```bash
ctl.sh ai vendor list          # 列出
ctl.sh ai vendor set qwen      # 切换（自动改写端点和模型）
ctl.sh ai key sk-xxxx          # 设置 Key
ctl.sh ai fetch-models off     # 关闭模型拉取（只用预设，不请求 /v1/models）
ctl.sh ai models --refresh     # 开启时从厂商拉取
```

| id | 厂商 | 预设模型 |
|---|---|---|
| `deepseek` | DeepSeek | deepseek-chat, deepseek-reasoner |
| `openai` | OpenAI | gpt-4o-mini, gpt-4o, gpt-4.1-mini |
| `zhipu` | 智谱 GLM | glm-4-flash, glm-4-plus, glm-4-air |
| `qwen` | 通义千问 | qwen-turbo, qwen-plus, qwen-max |
| `moonshot` | 月之暗面 | moonshot-v1-8k, moonshot-v1-32k |
| `siliconflow` | 硅基流动 | Qwen/Qwen2.5-7B-Instruct |
| `ollama` | 本地 Ollama | qwen2.5:7b |
| `custom` | 自定义 | — |

### 夜间自动调试

```bash
ctl.sh autotune enable|disable|status|run --force
```

**触发条件**：22:00–06:00 + 充电中 + 电量 ≥60% + 当晚未跑过（守护每 5 分钟检查）

**流程**：采集当天画像 → 本地算法建议 → 有 Key 时叠加 AI 建议 → **温和应用** → 写证据链

**温和调控约束**（防止 AI 乱来）：

| 约束 | 值 |
|---|---|
| 单簇变化幅度 | ≤ 5%（每夜） |
| 小核 policy0 | 永不降，固定 100% |
| 中核/大核下限 | ≥ 40% |
| GPU 范围 | 315–840 MHz |

**AI 实际返回示例**：

```json
{"policy0_pct":100,"policy4_pct":53,"policy7_pct":55,
 "gpu_min_mhz":315,"gpu_max_mhz":676,
 "reason":"日均功率低、温度温和，GPU 上限降至 676MHz 进一步省电且不影响日常"}
```

---

## 压力测试与温控

```bash
ctl.sh stress detach 5m 8      # 后台跑 5 分钟，8 线程（也支持 180 / 0.5h）
ctl.sh stress progress         # 看进度
ctl.sh stress status           # 看分析结果
ctl.sh stress curve 60         # 最近 60 个采样点
ctl.sh stress stop             # 停止
```

### 为什么默认测不出峰值

这台设备有**三层限制叠加**，把大核锁在 1.3GHz：

| 层 | 限制源 | 表现 | 处理 |
|---|---|---|---|
| ① | 场景自动切换 | `sched tick` 每 20s 切回 daily，policy7 限到 1785600 | 测试期间 `sched auto off` |
| ② | `thermal-cpufreq-7` | `cur_state=13/20`，内核压到 1305600 | 临时写 `cur_state=0` |
| ③ | `mi_thermald` | 立刻把 cur_state 改回去 | `SIGSTOP` 挂起，结束 `SIGCONT` |

`stress.sh` 会自动处理这三层，并在结束时恢复。

### 温控开关

```bash
ctl.sh thermal status      # 列出所有 cooling_device 的 cur/max
ctl.sh thermal off         # 关闭降频（写 cur_state=0 + 挂起温控守护）
ctl.sh thermal on          # 恢复
```

> ⚠️ 关闭温控后温度会升到 90℃+，**内核硬件保护（110℃ trip）仍在**，模块无法也**不会**绕过它。

---

## 容量标定与算法

`ctl.sh calib start` 后按状态机执行：`idle → armed(满充静置30min) → discharging → settle`

每轮记录：DoD、积分电荷、能量、平均电流、温度、样本数、可信度 → `data/calib/rounds.jsonl`

**容量估计**：加权中位数 + IQR 剔除 + 时间衰减权重 + 贝叶斯收缩
**内阻**：Theil–Sen 回归 + Arrhenius 温度补偿（Ea=0.35 eV）
**衰减**：线性 + 幂律双模型，AICc 选优

---

## 命令速查

```bash
CTL=/data/adb/modules/moyao_scheduler/scripts/ctl.sh

# 数据
$CTL status | power | batt | chip 24 | series 24 200 | rounds | devinfo
$CTL sample now          # 立即采样
$CTL export csv|json     # 导出
$CTL diag                # 诊断包

# 调度
$CTL sched status | presets | gpu | map-list
$CTL sched mode daily|game|turbo
$CTL sched auto on|off
$CTL sched map <pkg> daily|game|turbo
$CTL sched gpu mode powersave|balance|performance|fast
$CTL sched set policy7 2841600
$CTL sched reset

# 应用
$CTL apps scan|list|cloud|frozen
$CTL apps freeze <pkg> | unfreeze <pkg> | restore-all

# 温控 / 压测
$CTL thermal status|off|on
$CTL stress detach 5m 8 | progress | status | stop

# 印象 / AI
$CTL profile build|show|learn|status|propose|ai|apply
$CTL autotune enable|disable|status|run --force|suggest-freeze
$CTL ai vendor list|set <id> | key <key> | models | fetch-models on|off | test

# 守护
$CTL daemon start|stop|restart|status
$CTL httpd start|stop|restart|status|url
```

---

## 证据链

每条关键事件写入哈希链：`seq|ts|type|payload_hash|prev_hash|hash`

```bash
ctl.sh evidence verify    # 校验（本机 65+ 条，0 断链）
ctl.sh evidence export    # 导出
```

哈希算法自动选择：`sha256sum → md5sum → cksum`

---

## 数据与隐私

全部数据本地存储，**不上传任何服务器**：

```
/data/adb/moyao_scheduler/
├── lab.conf          配置（升级不覆盖）
├── device.prop       机型档案
├── data/YYYYMMDD.log 采样（31 列 TSV）
├── learn/            每日使用画像
├── stress/           压测时间序列 CSV
├── calib/rounds.jsonl 标定轮次
├── evidence/         证据链
├── ai.key            API Key（0600，不进仓库）
└── export/           导出与诊断包
```

AI 分析时只发送**聚合统计与日志摘要**，不发送应用列表以外的个人数据。

---

## 目录结构

```
moyao-scheduler/
├── module.prop / customize.sh / service.sh / action.sh / uninstall.sh
├── sepolicy.rule / update.json
├── META-INF/com/google/android/{update-binary,updater-script}
├── webroot/{index.html,icon.png}
├── config/lab.conf
├── scripts/
│   ├── common.sh      公共函数（sysfs 读取、单位归一、机型库）
│   ├── collect.sh     采样守护
│   ├── aggregate.sh   小时/天聚合
│   ├── calibrate.sh   容量标定状态机
│   ├── evidence.sh    证据链
│   ├── loggrab.sh     日志抓取
│   ├── ai.sh          AI（厂商/模型/ask-profile/analyze-freeze）
│   ├── tune.sh        白名单调优执行器
│   ├── sched.sh       三档调度 + GPU + 场景 tick
│   ├── apps.sh        应用扫描/分类/冻结/云控
│   ├── profile.sh     设备印象 + 学习 + 建议
│   ├── bench.sh       短基准（14s）
│   ├── stress.sh      长压测（3–15min）
│   ├── thermal.sh     温控开关
│   ├── autotune.sh    夜间自动调试
│   ├── httpd.sh       本地 HTTP 通道
│   ├── ctl.sh         统一入口
│   ├── selftest.sh    自检
│   ├── devinstall.sh  手动部署
│   └── hl.sh          HyperLight Soft Glass 桥
├── tools/{check.py,package.py,test_algo.js,publish.ps1}
├── docs/{算法说明,WebUI接口,测试清单,BETA_第二轮测试报告,发布到GitHub}.md
└── .github/workflows/release.yml
```

---

## 构建与发布

```bash
# 校验（结构 / module.prop / shell 语法 / CRLF / JS 语法）
python tools/check.py --root .

# 打模块 zip
python tools/package.py --src . --out dist/moyao-scheduler-v1.9.0.zip

# 打源码包（供网页上传）
python tools/package.py --src . --out dist/src.zip --source-only

# 发版（打 tag 触发 CI 自动构建 + 校验 + 发布 Release）
git tag v1.9.0 && git push origin v1.9.0
```

算法单元测试：`node tools/test_algo.js`（36 项断言）

---

## 已知限制

1. **频率上限最终由内核 thermal 决定**：模块只能临时放宽，关不掉硬件保护（110℃ trip）
2. **与 hypercool 冲突**：若装了会改写 CPU 频率的模块，`turbo` 档与压测峰值会被压制——需先停用
3. **压测采样在满载下会被饿死**：8 线程满载时 shell 抢不到 CPU，2s 间隔实际 6–7s
4. **GPU 压不满**：shell 无法产生图形负载，GPU 频率只观察不主动加压
5. **云控清单按厂商规则匹配**：机型差异大，只显示本机存在的条目
6. **AI 分析依赖网络**：Ollama 本地模型可离线，云端厂商需设备能访问对应 API

---

## 许可

MIT License · 作者 LINMEYAO

