# 濹瑶调度 · Moyao Scheduler

[![release](https://github.com/qiuyueai/moyao-scheduler/actions/workflows/release.yml/badge.svg)](https://github.com/qiuyueai/moyao-scheduler/actions/workflows/release.yml)
[![license](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![platform](https://img.shields.io/badge/platform-KernelSU%20%7C%20APatch%20%7C%20Magisk-3ddc84.svg)](#2-安装)

> 骁龙平台的**能耗与电池容量实验室**：功耗/电流/电压/温度全量采样 → 芯片能耗曲线 → 20 轮满充放电容量标定 →
> 衰减/内阻/循环当量建模 → 证据链留痕 → 日志抓取 → AI 诊断与白名单自动调优。
>
> KernelSU / APatch / Magisk 模块形态，WebUI 内置，无需外部 App。
> 版本：v1.3.0 · 适用：高通骁龙（SM8350 真机验证，SM8750 / SM8850 已适配模型，其它骁龙走通用模型）

---

## 1. 它做什么

| 能力 | 说明 | 位置 |
|---|---|---|
| 实时采样 | 电量、电流、电压、功率、温度、状态、屏幕、CPU/GPU 频率与负载、内存、进程数；充电/亮屏自动快采（10s），其余 60s | `scripts/collect.sh` |
| 能耗曲线 | 功率/电流/温度/频率多曲线，6h / 24h / 3d / 7d，可降采样到 720 点 | WebUI → 曲线 |
| 芯片能耗 | 峰值 / 平均 / 最低 / P95 整机功率；扣基线后的芯片估算 | WebUI → 芯片 |
| 容量标定 | **满充 → 静置 30min → 放电至 5%** 为一轮，最多 20 轮；每轮记录 DoD、积分电荷、能量、平均电流、温度、样本数、可信度 | `scripts/calibrate.sh` |
| 衰减预测 | 容量–循环数做**线性 + 幂律**双模型拟合，AIC 选优，输出 500/800 循环容量、SOH、到 80% 的循环数 | WebUI → 电池 |
| 循环当量 | Σ\|ΔSoC\|/100，把零散充放电折算成等效全循环 | WebUI → 电池 |
| 内阻 | 相邻采样 ΔV/ΔI（要求 \|ΔI\|≥300mA），中位数 + IQR，Arrhenius 温度补偿到 25℃ | WebUI → 电池 |
| 使用时长预测 | 按 24 小时时段分桶统计功率，近端加权，预测剩余可用时间 | WebUI → 概览 |
| 数据可信度 | 采样完整率 / 温度合规 / 电流稳定 / 标定轮次 / 证据链 五因子加权 | WebUI → 概览/电池 |
| 日志分析 | `logcat -b events/system`、`dmesg`、`dumpsys batterystats`、全 power_supply 节点快照、温控区 | `scripts/loggrab.sh` |
| 算法校准档案 | 每轮标定的输入、参数、结果、可信度全部落盘，可导出 | `data/calib/rounds.jsonl` |
| 证据链 | 每条关键事件写入哈希链（seq\|ts\|type\|payload\|prev\|hash），可校验、可导出 | `scripts/evidence.sh` |
| AI 分析 | 自备 OpenAI 兼容 API：把统计+日志摘要发给模型，返回诊断与调优建议 | `scripts/ai.sh` |
| 自动调优 | AI 只输出**行式协议**，由 `tune.sh` 白名单执行，支持快照回滚 | `scripts/tune.sh` |

## 已测试机型

| 机型 | SoC | 系统 | 状态 | 备注 |
|---|---|---|---|---|
| 小米 MIX 4（2106118C / odin） | 骁龙 888+（SM8350-AC） | Android 17 / SDK 37 | ✅ 主力测试机 | 双电芯 4500mAh，120Hz，全功能验证通过 |
| 其它骁龙机型 | SM8xxx | Android 12+ | ⚪ 待验证 | 走通用模型，欢迎提交实测数据 |

> 小米 MIX 4 实测数据：满血大核 2995MHz / 中核 2419MHz / 整机 4.45W / 温度平台 ≈79℃（详见 `docs/` 与 `CHANGELOG.md` v1.7.0）。


## 2. 安装

1. 从 [Releases](https://github.com/qiuyueai/moyao-scheduler/releases) 下载最新 `moyao-scheduler-v1.3.0.zip`。
2. KernelSU / APatch / Magisk → 模块 → 从本地安装 → 选择 zip → 重启（部分管理器可免重启）。
3. 重启后模块列表点「打开」进入 WebUI；执行按钮可看终端状态。

首次安装会自动：
- 建立 `/data/adb/moyao_scheduler/`（配置、采样、标定、日志、证据链、调优快照、导出）
- 复制默认配置 `lab.conf`（**升级不覆盖**）
- 写入机型档案 `device.prop`
- 初始化证据链（genesis）
- 尝试拉起采集守护

> 刷入后建议在终端跑一次自检：`su -c sh /data/adb/modules/moyao_scheduler/scripts/selftest.sh`

### 3.0 三种打开方式

| 方式 | 适用 | 步骤 |
|---|---|---|
| 管理器内 WebUI | KernelSU / APatch / KsuWebUI | 模块列表 → 打开 WebUI（走 `window.ksu` / `window.apatch`） |
| 本机 HTTP | 任意浏览器 / 无桥环境 | `su -c sh /data/adb/modules/moyao_scheduler/scripts/httpd.sh start`，然后打开 **http://127.0.0.1:8899/** |
| 只读终端 | 无 WebUI | `sh scripts/ctl.sh status plain`（终端仪表盘） |

HTTP 通道只监听 `127.0.0.1`，带随机 token（页面同源自动读取），命令仍由 `ctl.sh` 白名单执行；
`httpd.sh stop` 可随时关闭。

### 3.0.1 外观 · Soft Glass

WebUI 采用 Soft Glass 风格（多层模糊、边缘折射、内高光、可调色调），在「更多 → 外观 · Soft Glass」里可实时调：

- 模糊强度（对应 HyperLight 的 `glass_blur_percent`）
- 背景亮度（对应 42 槽里的槽 34）
- 边缘高光 / 圆角（对应 SDF maxSize）/ 饱和度 / 色调

设备装了 **HyperLight**（`com.kiminonawa.HyperLight`）时，打开「跟随 HyperLight Soft Glass」，
模块会通过 `content call ... get_snapshot` 读取其快照并同步模糊与亮度；未安装则使用内置默认。

## 3. 使用

### 3.1 概览
电量环、电压/电流/功率/温度、SOH、剩余可用时长、近 6h 功率曲线、运行状态、今日统计、可信度、快捷按钮（立即采样/抓日志/诊断包）。

### 3.2 曲线
6h/24h/3d/7d 切换，功率/电流/温度/CPU 频率四张图，区间统计（均/峰/谷/P95），最近 12 条采样明细。

### 3.3 电池
SOH 环、当前估计容量与设计容量、循环次数、等效循环、内阻（实测 + R25）、标定进度与轮次表、容量估计（加权中位数 + 95% 区间）、衰减预测（含拟合曲线）、可信度。

标定按钮：**开始 / 停止 / 重置**。中途充电当前轮作废（会记入证据链）。

### 3.4 芯片
24h 整机功率曲线、峰值/平均/最低/P95、芯片估算与基线、频率/负载曲线、可调项探测、**规则建议**（不依赖 AI 的保守三连）、回滚。

### 3.5 更多
- **AI**：填 Endpoint / Model / API Key（Key 写入模块私有文件，0600），测试连通性，一键分析
- **日志**：抓取、列表、分析最近一次
- **证据链**：校验、查看最近 12 条、导出
- **设置**：采样间隔、快采间隔、标定目标电量/轮次/静置时间、自动标定、AI 自动调优、风险上限
- **运维**：诊断包（tar）、导出 CSV、重启/停止守护

## 4. 20 轮容量标定怎么算

```
一轮有效条件：满充(Full)静置 ≥30min → 放电 → 到达 ≤5% 且 DoD ≥60% 且样本 ≥20
单轮 100% 等效容量 = ∫|I|dt / DoD × 100
                   （同时记录 ∫P dt / DoD × 100 作为能量口径）
多轮合成：权重 = 可信度 × (DoD/100) × min(1, 样本/120) × 温度修正
         先 IQR(1.5) 剔除异常轮 → 加权中位数作为容量估计
         95% 区间 = ±1.96 × σ/√n（σ 为稳健标准差）
```

标定完成 3 轮即可拟合衰减，20 轮为推荐值。详见 [docs/算法说明.md](docs/算法说明.md)。

## 5. AI 与自动调优

- **数据不出设备**：只有你点「AI 分析」时，才会把**统计摘要**（不含原始逐条采样、不含包名清单）POST 到你填的 endpoint。
- **AI 不能直接改系统**：模型只能输出
  ```
  SUMMARY: ...
  FINDING: ...
  ACTION: id|kind|args|risk|why
  SCHEDULE: 场景|档位|参数
  ```
  `kind` 必须是白名单动作（`maxfreq/minfreq/gov/uclamp_min/uclamp_max/cpuset/standby/appops/dropcache/thermal`），
  由 `tune.sh` 二次校验风险等级与参数格式后才执行，执行前自动快照，随时可 `回滚上次调优`。
- `AI_AUTO_TUNE=1` 时才自动执行；默认只出建议。

## 6. 证据链

```
seq | ts | type | payload_hash | prev_hash | hash
hash = H(seq | ts | type | payload_hash | prev_hash)
```
哈希算法自动选择 `sha256sum → md5sum → cksum`。任何一条被改动，`verify` 会指出首个断链序号。
事件类型：`genesis / boot / plug / unplug / full / calib_start / calib_round / tune_apply / tune_revert / ai_analyze / loggrab`。

## 7. 数据与隐私

| 路径 | 内容 |
|---|---|
| `/data/adb/moyao_scheduler/lab.conf` | 配置（升级不覆盖） |
| `…/data/YYYYMMDD.log` | 原始采样（定宽 TSV，一行一点） |
| `…/data/hourly/*.json`、`daily/*.json` | 聚合 |
| `…/data/calib/rounds.jsonl` | 标定档案（每行一轮） |
| `…/data/evidence/chain.log` | 证据链（0600） |
| `…/data/logs/<ts>/` | 日志抓取 |
| `…/data/events/YYYYMM.log` | 事件流 |
| `…/tune/*.tsv`、`*.snap` | 调优动作与快照 |
| `…/ai.key` | API Key（0600，可随时清除） |
| `…/export/` | 诊断包 / CSV / 证据链导出 |

- 不联网、不上传，除非你主动点 AI 分析。
- 卸载时会先把 `export/` 复制到 `/sdcard/Android/moyao_export` 再删除运行时数据。

## 8. 目录结构

```
moyao-scheduler/
├── module.prop              # 模块元信息
├── customize.sh             # 安装器（环境探测/权限/目录/配置/证据链/拉起守护）
├── service.sh               # 开机启动
├── action.sh                # 执行按钮（音量键）
├── uninstall.sh             # 卸载（回滚调优、保留导出）
├── sepolicy.rule            # SELinux 放行
├── META-INF/com/google/android/{update-binary,updater-script}
├── config/lab.conf          # 默认配置模板
├── scripts/
│   ├── common.sh            # 基础库（配置/锁/电池节点/单位归一/能量积分）
│   ├── collect.sh           # 采样守护
│   ├── aggregate.sh         # 小时/天聚合与清理
│   ├── calibrate.sh         # 20 轮容量标定状态机
│   ├── evidence.sh          # 哈希链
│   ├── loggrab.sh           # 日志抓取与统计
│   ├── ai.sh                # AI 分析（行式协议）
│   ├── tune.sh              # 白名单调优 + 快照回滚
│   ├── ctl.sh               # 统一入口（WebUI 只调它）
│   └── selftest.sh          # 真机自检
├── webroot/index.html       # 单文件 WebUI（无外部依赖）
├── docs/算法说明.md
├── docs/WebUI接口.md
└── .github/workflows/release.yml
```

## 9. 构建

```bash
# 打模块 zip（自动带 META-INF 与权限）
python tools/package.py --src . --out dist/moyao-scheduler-v1.0.0.zip
```
CI：推送 `v*` tag 会自动打包并发布 Release（见 `.github/workflows/release.yml`）。

## 10. 兼容性

- 采样层只依赖 `/sys/class/power_supply`、`/proc`、`/sys/devices/system/cpu`，理论通用于所有 Android 8+ 设备。
- 芯片功耗与调度建议针对**高通骁龙**（SM8750/SM8850 已按 8 核/双簇模型调参），其它平台会退化为通用基线。
- 双电芯：`battery.0/battery.1` 自动合并；单节点串联（电压 >6V，如小米 11）按 2 芯识别。
- 电流符号自动校准：部分平台（小米/高通）充电时 `current_now` 为负，模块会按 `status` 自动翻转。
- 功率以 V×I 为准（`power_now` 在部分平台是充电器能力值，仅记录不作积分）。
- 若 `charge_counter` 单位是 mAh（<20000）或电压是 mV（<10000），会自动归一化。

## 11. 已知限制

- 芯片功耗为**估算**（总功率 − 基线），不含分硬件域（CPU/GPU/DRAM 各自）拆分。
- 内阻为**动态估算**（依赖电流阶跃），不是直流内阻仪级别的精确值；温度补偿采用 Ea=0.35eV 工程近似。
- 容量标定依赖库仑计精度与完整放电流程；频繁中断会导致轮次作废。
- 深度睡眠/驱动级电流无法在用户态完全捕捉，熄屏长间隔会按 600s 上限截断积分（避免跳变放大）。
- 充电中不预测可用时长（无放电样本），放电累计 ≥20 点后自动恢复。
- HTTP 通道无鉴权（仅本机回环），建议只在 beta 调试时开启。

## 12. 真机测试

按 [docs/测试清单.md](docs/测试清单.md) 的 8 个阶段走，每阶段有通过标准与回传材料清单。
自检脚本：su -c sh /data/adb/modules/moyao_scheduler/scripts/selftest.sh。

## 13. 许可

MIT。见 [LICENSE](LICENSE)。
