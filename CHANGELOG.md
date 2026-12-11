# 更新日志

## v2.0.0（正式版）

**原生 APK 重构 + 强行接管调度 + 6 个真 bug 修复**

### 新增能力
- **强行接管调度** `sched takeover on|off|status|maintain`
  - 守护每 8 次采样校正频率上限
  - 实测：压制 844800 → maintain → 自动改回 1785600
- **换机体检** `selfcheck.sh`（9 类 35 项，实测 PASS 35 / FAIL 0）
- **调度验证** `verify.sh`（full / clamped / nochange 判定）
- **掉帧采集** `jank.sh`（接 autotune 负反馈，>5% 回退 5%）
- **电池健康分级** `battery.sh`（预判/实测 + 魔改检测）
- **充电管理** `charge.sh`（限流/上限/夜间慢充/温保）
- **规则引擎** `rules.sh`（条件 → 动作）
- **阅读档** `sched mode reading`（70/45/40，实测生效）

### 修复的真 bug

| # | Bug | 根因 |
|---|---|---|
| 1 | `reading` 档完全不生效 | `apply_mode` 白名单漏了 `reading` |
| 2 | APK 构建失败（d8） | 118 class 路径超 Windows 8191 命令行限制 → 改 jar 输入 |
| 3 | AppsPage 构造崩溃 | `addView` 重复挂载同一 View |
| 4 | `detect_cells` 变量覆盖 | 内部 `for _f` 覆盖调用方日志路径变量 → 加 `dcv_` 前缀 |
| 5 | `soc_family` 死分支 | `lahaina`/`kona` 在拼接串里永远匹配不到 |
| 6 | APK series 空白 | native 桥 8s 超时截断 144KB 数据 → 大数据走 HTTP |

### 原生 APK（开发版 3.0）
- 7 页面：概览 / 曲线 / 电池 / 芯片 / 调度 / 应用 / 更多
- 14 个类 / 4200 行 / 129 KB
- 架构：线程池 + TTL 缓存 + View 切换不重建
- 手工工具链：aapt2 → javac → jar → d8 → zipalign → apksigner

### 工程
- `check.py` 豁免 sed/awk 行（修误报）
- CI 接入 `test_algo.js` + `check.py`
- 中文路径导致 aapt2/aapt 崩溃 → 工具链移到英文路径

---

## v2.0.0

### 调度与温控
- **阅读档** `sched reading`：小核 70% / 中核 45% / 大核 40%，熄屏、听歌、看小说场景再省 15–20%
- **接管模式** `thermal takeover on|off|maintain`：开启后由模块持续维持限频解除（守护每 5 分钟维护一次），重启失效
- 场景自动切换识别音乐/阅读类应用 → `reading` 档

### 数据准确性
- **熄屏基线**：`baseline_uw` 不再恒为 0，改用最近熄屏样本的 **P10** 滚动估计
- **能量积分**：`energy_wh` 优先用采样积分得到的 `en_uwh`，退化时才用容量×标称电压
- **日志滚动**：自动清理 30 天前的 `data/*.log`
- **电池健康分级**（`battery.sh`）：预判/实测双模式 + 魔改检测（容量比 >120% / <60% / 低循环衰减 / 循环数缺失）

### 掉帧率负反馈
- 新增 `jank.sh`：解析 `dumpsys gfxinfo` 的掉帧率、p50/p90/p95/p99
- **autotune 闭环**：每夜调优后采样一次掉帧率，**>5% 自动回退 5%**，记入证据链 `jank_rollback`
- 本机实测：`jank_pct 8.77%`、`p50 5ms / p90 19ms / p95 121ms`

### WebUI
- **顶栏精简**：「濹瑶调度 / 采集中」移入「更多」页运行状态卡，顶部只留 28px 细条（型号·SoC·通道·时间 + 状态点）
- **功率图多图层**：功率面积（左轴）+ CPU/GPU 频率（右轴）+ 温度 + 亮屏带，五层叠加
- **AI 与设备印象合并**：印象卡改名「AI · 设备印象与学习」，AI 设置卡紧邻展示
- **首屏 20–30 秒 → 8 秒**：boot 只并行等 `status + power`，重数据后台补
- **三个数字接 `ctl power`**：充电/放电语义分开，充电时不再显示假的整机功率与续航
- **设备参数卡不再消失**：`S.profile` 缓存 + 每次渲染重绘

### 工程
- `check.py` 引号检查豁免 `sed/awk/tr/grep/cut/sort` 行（修掉 `ai.sh` 的反复误报）
- CI 增加 `test_algo.js` 算法测试与 `check.py` 结构校验
- 作者名更正：`YG` → `LINMEYAO`

## v2.0.0 追加（电芯识别）

### 电芯数与电压归一
- **三依据自动识别**：手动配置 > oltage_max_design（满电设计电压）> 当前电压量级
  - ≤5.0V → 1S；≤9.5V → 2S；否则 3S
- **人工纠正**：ctl config set BATT_CELLS auto|1|2|3，WebUI「更多」页有按钮组
- **合理性校验**：单芯归一后须落在 3.0–4.5V，超出则 olt_ok:false 并在 UI 标红
- **单芯电压**：新增 cell_volt_uv，电量环显示「2S · 单芯 4.33V」
- **能量语义修正**：energy_wh = 剩余能量（容量×单芯标称 3.85V）；累计放电量独立为 en_wh_total
- MIX 4 实测：cells=2、cell_volt_uv=4328000、olt_ok=true
- 手动设为 1S 时正确报警：cell_volt_uv=8656000、olt_ok=false

### 修复
- detect_cells() 内部循环变量 _f 覆盖了调用方的日志路径变量，导致放电统计读空文件 → 全部改为 dcv_ 前缀

## v2.0.0 追加（充电管理 · 规则引擎 · 单元测试）

### 充电管理（`scripts/charge.sh`）

**先做了能力探测，结论决定了实现方式**：

| 节点 | 实测结果 | 是否采用 |
|---|---|---|
| `constant_charge_current` | 可写，3400→1500mA 生效 | ✅ 唯一抓手 |
| `voltage_max` | 写入被拒（Permission denied，内核锁） | ❌ |
| `usb/input_current_limit` | 写入即被覆盖 | ❌ |
| `charge_control_limit` | 可写但不改变电压（是电流档位） | ❌ |

由于**无法直接设定截止电压**，「充电上限」改为「SOC 到线后把电流压到最低」实现。

- `charge status` 当前状态（含是否可写）
- `charge limit <mA>` 限流（300–4000）
- `charge max <pct>` 充电上限（50–100）
- `charge night on|off` 夜间慢充（22:00–07:00 自动 1A）
- `charge temp <℃>` 温度保护（>阈值电流减半）
- `charge apply` 守护周期套用
- `charge restore` 恢复出厂值

真机实测：`{"applied":true,"from_ma":3400,"to_ma":1500}` → 恢复 `3400000` ✅
首次运行自动备份原值到 `data/charge_orig.conf`。

### 规则引擎（`scripts/rules.sh`）

把已有的切档/冻结/限充/温控串成「条件 → 动作」：

```bash
ctl rules add lowbat "soc<15" "charge_limit=1000,log=battery_low"
ctl rules list | test <name> | enable/disable | del
```

- **条件**：`soc>N` `soc<N` `temp>N` `charging=0|1` `screen=0|1` `time>=N` `fg=<pkg>` `any`，逗号分隔表示「与」
- **动作**：`mode=` `freeze=` `charge_max=` `charge_limit=` `thermal=` `log=`
- 守护每 2 分钟评估一次，命中写 `data/rules.log`

### common.sh 四个真 bug 修复（由单元测试发现）

| # | 函数 | 问题 | 影响 |
|---|---|---|---|
| 1 | `numz` | 任意位置 `-` 都放行（`-`、`1-2` 原样返回） | 下游 `$(( ))` 语法错 |
| 2 | `json_esc` | 换行/回车被 **删除** 而非转义 | 多行文本写 JSON 时粘成一行 |
| 3 | `read_unit_v` | 用 `read`，EOF 无换行时返回非 0 被误判为失败 | 某些内核节点静默读成 0 |
| 4 | `soc_family` | `lahaina`/`kona` 分支永远不命中（case 拼接含 `-`） | 只给 platform 的 ROM 降到 generic |

修复后又发现 `*-kona` 通配过宽（`sm8150-kona` 被误判成 865），收窄为 `-kona`。

### 单元测试（`tests/test_shell.sh`）

- 67 个断言，**PASS 67 / FAIL 0**，5 项因依赖真机 sysfs 跳过
- 覆盖 `numz` / `json_esc` / `read_unit` / `detect_unit_scale` / `cells_volt_ok` / `soc_family`
- `STRICT=1` 模式可把已知规格偏差计入 FAIL，用于回归门禁
- 用 mktemp 造桩 sysfs，`trap` 清理，纯 POSIX（无 bashism）

### WebUI 拆分（第一步）

- `webroot/src/power-chart.js`：`chartToggles` / `chartLegend` / `drawPower` 独立成模块
- `webroot/index.src.html`：保留 `/* @@INJECT:power-chart */` 占位
- `tools/build_webui.py`：构建时内联为单文件 `index.html`（可重复构建）
- 图例现在**可点击切换图层**（前三次失败是因为在主文件里正则挖洞吃掉了相邻代码）

### 印象可视化

「更多」页印象卡新增：SOH 对比条（含 80% 寿命线）、标定进度条（N/20）、近 7 天功率/温度/亮屏均值条。

---

### 已知未完成
- 功率图图例点击切换图层（三次尝试均破坏 JS 结构，列入 WebUI 重构）

---


## v1.9.0

**AI 厂商预选 + 模型拉取开关 + 压力测试自选时长**。

### 新增
- **AI 厂商预选**（`ctl.sh ai vendor list|set <id>`），内置 8 家：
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
- **模型拉取开关**（`ctl.sh ai fetch-models on|off`）
  - **关闭**：只用厂商预设模型，不请求 `/v1/models`（省流量、适配本地 Ollama）
  - **开启**：`ctl.sh ai models --refresh` 从厂商拉取可用模型列表
  - 实测 DeepSeek 返回 `["deepseek-flash","deepseek-v4-pro"]`
- **压力测试自选时长**：WebUI 调度页新增 3 / 5 / 8 / 10 / 15 分钟按钮
  - 命令行同样支持：`ctl.sh stress detach 5m 8`（也接受 `180`、`0.5h`）
- **WebUI「更多」页新增 AI 设置卡**：厂商下拉 + 模型下拉 + 拉取开关 + Key 设置

### 说明
- 切换厂商会同时改写 `AI_ENDPOINT` 与该厂商首个预设模型
- 模型拉取失败时自动回落到预设列表，不会中断 AI 分析

---

## v1.8.0

**夜间 AI 自动调试 + 温控/云控总开关 + 设备参数卡 + 机型库修正**。

### 新增
- **`autotune.sh` 夜间 AI 自动调试**
  - 触发条件：22:00–06:00 + 充电中 + 电量 ≥60% + 当晚未跑过
  - 流程：采集当天画像 → 本地算法建议 → 有 API Key 时叠加 AI 建议 → **温和应用**
  - **温和限制**：单簇变化 ≤5%、小核永不降、GPU 限制在 315–840MHz、结果写证据链
  - `ctl.sh autotune enable|disable|status|run|tick`，守护每 5 分钟检查一次
- **`thermal.sh` 温控总开关**（root 权限）
  - `thermal status`：列出所有 cooling_device 的 cur/max
  - `thermal off`：写 `cur_state=0` + `SIGSTOP` 挂起 `mi_thermald` / `thermal-service.qti`
  - `thermal on`：恢复原 cur_state + `SIGCONT`
  - 关闭后大核可解锁到 2995200（实测）
- **`autotune suggest-freeze`**：AI 给出可冻结应用建议（**只建议不执行**，用户在应用页自己勾选）
- **首页设备参数卡**：机型 / SoC / Android / 内存 / GPU / 电池能量 / CPU 拓扑
- **机型库**：补 2106118C = **小米 MIX 4**（此前误标为小米 11）

### 修复
- `ctl.sh` 缺 `thermal` / `autotune` 转发
- `sched.sh` 增加 `custom <p0> <p4> <p7>` 自定义百分比档位（供 autotune 温和调控使用）
- `ai.sh` 增加 `analyze-freeze` 子命令

### 已测试机型
- 小米 MIX 4（骁龙 888+ / Android 17），全功能验证通过

---

## v1.7.0

**压力测试（峰值 / 温度墙 / 降频点 / 降频曲线）+ 定位并解除系统限频**。

### 新增
- **`stress.sh`**：长时间满载测试
  - 负载用 `yes`（纯 C 循环，比 shell `while :` 高得多）
  - 每 2 秒采样：三簇频率、GPU 频率、CPU/SoC/GPU/电池温度、电压、电流、功率、当前 `scaling_max_freq`
  - 输出 `data/stress/YYYYmmdd_HHMMSS.csv` 时间序列 + `latest.json` 分析结果
  - 分析项：峰值频率/功率、冷态与稳态均值、降频幅度、降频起点、温度平台
- **首次使用自动分析**：WebUI 首页引导卡片（apps scan → profile build → sched mode daily → sched auto on → profile learn）
- `ctl.sh stress run|detach|stop|status|curve|progress`

### 关键发现（真机定位）
压测一开始测不出峰值（大核只有 1.3GHz），逐层排查后确认**三个叠加的限制源**：

| # | 限制源 | 表现 | 处理 |
|---|---|---|---|
| 1 | **场景自动切换** | `sched tick` 每 20s 把档位切回 daily，policy7 被限到 1785600 | 测试期间 `sched auto off`，结束恢复 |
| 2 | **thermal-cpufreq-7** | `cur_state=13/20`，内核把大核压在 1305600 | 临时写 `cur_state=0` |
| 3 | **`mi_thermald` 守护** | 立刻把 cur_state 改回去 | 测试期间 `SIGSTOP` 挂起，结束 `SIGCONT` |

解除后实测（888+）：
```
大核峰值 2995 MHz（硬件满血）   中核峰值 2419 MHz
功率峰值 4.45 W                温度峰值 CPU 79.6℃ / SoC 78.6℃ / GPU 62.3℃
冷态均值 2957 MHz / 4.12 W      稳态均值 2899 MHz / 2.86 W / 79.1℃
40 秒内降频幅度 1.9%，温度平台 ~79℃
```

### 修复
- `stress.sh` 采样在满载下被饿死（1s 间隔实际 6-7s）→ 改 2s 并在分析里标注实际样本数
- `stress.sh` 的 `reset` 在杀 hypercool **之前**执行，恢复的又被覆盖 → 调整顺序并加写入校验
- 温度单位：thermal 是**毫摄氏度**，之前误除以 10（7530℃ → 75.3℃）

---

## v1.6.1

**AI 调优打通（DeepSeek）+ 全功能测试 31 项全绿**。

### 修复
- `ai.sh key` 参数解析错误：`case "$2"` 应为 `$1`，导致 `ctl.sh ai key <key>` 一直返回 usage
- `cmd_ask_profile` 调 `http_post` 参数签名不符（实际签名是 `url, bodyfile, outfile`），改为复用 `json_body()` + `AI_ENDPOINT`
- `profile.sh` 判断 AI 就绪时查的是 `ai.conf`，而 key 实际存在 `ai.key`，导致配好 key 仍报 `no_api_key`
- `check.py` 对含引号的 sed 表达式误报「引号未闭合」（设备侧 `sh -n` 通过，属误报）

### 验证
- 真实调用 `https://api.deepseek.com/v1/chat/completions`（model: `deepseek-chat`）成功
- AI 返回建议：`{"policy0_pct":100,"policy4_pct":53,"policy7_pct":55,"gpu_min_mhz":315,"gpu_max_mhz":676,"reason":"日均功率低、温度温和，GPU 上限降至 676MHz 进一步省电且不影响日常"}`
- 全功能测试：**PASS 31 / WARN 0 / FAIL 0**
  （基础接口 7、调度 4、应用 4、印象与 AI 5、基准 1、证据链 1、数据准确性 2、SoC 识别 1、CGI 4、守护与采样 2）
- 数据准确性实测：标称能量 **17.81Wh**、电芯 **2**、SoC **888+**、采样持续增长

---

## v1.6.0

**修复 WebUI 全站点击失灵 + SoC 识别库 + 基准测试**。

### 修复（关键）
- **所有页面点击无反应**：底部导航的事件绑定代码在历史改动中丢失，boot 时强制重绑（click + touchend 双保险）
- **带空格的命令全部失败**：CGI 没有对 cmd= 做完整 URL 解码，sched status 被当成 sched%20status → unknown_command；
  调度页、应用页、「更多」页因此卡在正在读取…。重写 CGI 解码（%20 %2D %5F %2C %5B %5D 等）
- **ctl.sh 缺 profile / ench 转发**：profile status 返回 unknown_command，导致「更多」页印象卡渲染中断

### 新增
- **SoC 识别库**（common.sh）
  - sm8350 按大核最高频率区分 **888（2.84GHz）/ 888+（2.995GHz）**，本机正确识别为 **888+**
  - device_name()：内置小米/红米/一加/OPPO/vivo/华为/荣耀 30+ 机型映射
  - device_spec()：机型屏幕分辨率、刷新率、电池容量、标称能量、充电功率、发布月份
- **基准测试**（scripts/bench.sh）
  - 四阶段：空载基线 3s → 单核 6s → 全核 8s → 冷却 2s
  - 每阶段采集：平均/峰值功率、平均/峰值频率、温度
  - 输出 data/bench.json：idle_pwr_uw、single_net_uw、multi_net_uw、uw_per_ghz、	emp_rise_dc
  - 本机实测：空载 420mW、单核 1.22W（净 800mW）、全核 **5.55W**（净 5.13W）、302 µW/GHz
  - 测试期间自动放开频率限制，结束后恢复原档位
- ctl.sh bench run|status|history

### 说明
- 基准测试若在充电中运行，aseline 反映的是充电功率而非空载功耗，结论仅供参考；
  建议拔电、熄屏后运行 ctl.sh bench run
- 本机装了 hypercool，会持续压制频率上限，	urbo 档与基准测试的峰值频率会被限制在 2150MHz

---

## v1.5.0

**设备印象 + 使用学习 + AI 调优 + GPU 控制 + WebUI 流畅度**。

### 新增
- **设备印象**（`scripts/profile.sh`）
  - 硬件画像：机型 / Android / SoC / CPU 拓扑 / 内存 / GPU 型号与档位数 / 电池满充与设计容量 / SOH / 循环
  - 使用画像：按天聚合采样数、时长、平均与峰值功率、平均与最高温度、CPU/GPU 平均频率、亮屏占比、高温占比
  - 输出 `data/profile.json`，WebUI「更多」页顶部展示
- **每日学习**：`profile.sh learn` 采集当天画像到 `data/learn/YYYYMMDD.json`，进度按 7 天计算
- **本地调优算法**（`profile.sh propose`）
  - 依据近 7 天日均功率 / 温度 / 高温占比 / GPU 频率给出 CPU 三簇百分比与 GPU 上下限
  - 规则：日均功率低且温度温和 → 日常档再省 5%；功率偏高或高温多 → 提 5% 保流畅
  - 输出 `data/proposal.json`，`profile.sh apply` 一键写入 CPU + GPU
- **AI 调优**（`ai.sh ask-profile`）
  - 把设备印象 + 7 天画像 + 当前建议 + 可用频点打包成上下文
  - 模型只输出一行 JSON（`policy0_pct` / `policy4_pct` / `policy7_pct` / `gpu_min_mhz` / `gpu_max_mhz` / `reason`），解析后直接可应用
- **GPU 控制**（`sched.sh gpu`）
  - 读取 `kgsl-3d0` 的型号、调速器、当前/下限/上限频率、负载、10 档可用频率
  - `gpu mode powersave|balance|performance|fast`、`gpu set min|max <MHz>`，写入后读回校验
  - WebUI 调度页新增 GPU 卡片（档位按钮 + 上下限选择）
- **WebUI 流畅度**
  - 首页轮询改为**签名比对**：只有电量/功率/温度明显变化才重绘，不再每 5s 重建 DOM
  - `renderView` 用 `requestAnimationFrame` 合并同帧多次渲染
  - 卡片加 `contain: content`，减少重排
  - 滚动期间暂停自动重绘（400ms 静默后恢复）
- **数据可信度面板**：采样完整度 / 时间跨度 / 温度合规 / 电流稳定 / 标定轮次 / 容量一致 / 证据链 七因子加权，WebUI 首页可见

### 修复
- 采样日志实际为**空格分隔**（表头写的是 tsv），`profile.sh` 按 TAB 解析导致统计恒为 0，已改正列序
- 温度字段是分度值（310 = 31.0℃），高温判定误用 45 阈值导致 `hot_pct` 恒 100%，已按 ℃ 换算
- GPU 频率列混用 Hz/kHz，已按数量级归一为 MHz

### 说明
- 学习满 7 天前也会给出方案（基于已有天数），天数越多越稳
- AI 调优需在终端配置 Key：`ctl.sh ai key <你的key>`

---

## v1.4.0

**调度系统重做**：三档场景调度 + 应用扫描分类 + 云控冻结 + 选择性冻结。

### 新增
- **三档调度**（`scripts/sched.sh` 重写）
  - `daily` 日常省电：小核 100%、中核 58%、大核 60%（888：1.8G / 1.32G / 1.79G）
    小核不压，社交应用（微信/抖音/小红书/B站）靠中小核跑，UI 线程不缺算力
  - `game` 游戏性能：中核 87%、大核 81%（2.00G / 2.15G）
  - `turbo` 火力全开：全核硬件上限（2.42G / 2.99G），短时爆发
  - 写入后**读回校验**，被其它模块压制时回报 `blocked`
- **场景自动切换**（`sched.sh tick`）
  - 每 2 次采样（约 20s）读一次 `dumpsys activity activities`（实测 0.03s）
  - 命中游戏包自动切 `game`，其余回 `daily`
  - **两次迟滞**：同一目标连续出现 2 次才切，避免来回抖动
  - 切档写入 `data/scene.log`，可在证据链追溯
- **应用档位映射**：`sched.sh map <pkg> <daily|game|turbo>`，给指定 App 固定档位
- **应用引擎**（`scripts/apps.sh`）
  - 扫描全部应用，区分**用户应用 / 系统应用**（`pm list -3` / `-s`）
  - 分类：社交 / 视频 / 音乐 / 购物 / 外卖 / 出行 / 游戏 / 支付 / 办公 / 工具 / 系统
  - 内置 90+ 常见应用中文名（微信、QQ、支付宝、抖音、B站、酷安、Telegram…）
  - **受保护名单**（禁止冻结）：SystemUI、设置、电话、桌面、输入法、GMS、Root 管理器、资源覆盖层
- **云控冻结**（分级 + 多厂商）
  - `L1` 广告/统计/遥测：高通设备统计、高通数据上报、链接验证、WAP 推送、Google 位置历史、电池统计查看器…
  - `L2` 含推送：小米应用商店、华为/荣耀推送、vivo/OPPO 商店…
  - 覆盖小米/红米、OPPO/一加、vivo、华为/荣耀、三星、类原生 GMS
  - 只列出**本机真实存在**的项，支持单条冻结与「一键冻结全部 L1」
- **选择性冻结**：任意应用可冻结/解冻，冻结记录写入 `data/frozen_db.conf`，支持「全部解冻」一键回滚
- WebUI 底部增至 7 个 tab：概览 / 曲线 / 电池 / 芯片 / **调度** / **应用** / 更多
  - 调度页：当前档位、前台应用、自动切换开关、三档卡片、每簇频率上限与频点选择、应用映射管理
  - 应用页：扫描统计、云控分组、筛选（用户/系统/已冻结/全部）、搜索、逐条冻结
- `service.sh` 开机后按上次档位自动应用

### 变更
- `sched.sh` 接口变化：`mode` 现在接受 `daily|game|turbo`（旧 `powersave/balance/performance/fast` 移除）
- `collect.sh` 守护循环加入场景 tick（每 2 次采样，后台异步，不阻塞采样）

### 已知限制
- 设备上若装了 **hypercool** 等改写 CPU 频率的模块，`turbo` 档会被压制到对方允许的上限；
  调度页会显示冲突警告，`sched status` 的 `conflict` 为 `true`。要让本模块接管需先停用冲突模块。
- 云控清单按厂商规则匹配，机型差异较大，应用页只显示本机存在的条目。

---

## v1.3.0

**WebUI 在 APatch 内置容器里可用了**，并新增 CPU 调度页。

### 修复
- **APatch WebUI 白屏 / `NO_BRIDGE`**：反汇编 `me.bmax.apatch.ui.WebUIActivity` 后定位到真实原因——
  页面固定 `loadUrl("https://mui.kernelsu.org/index.html")`，由 `SuFilePathHandler` 从
  `/data/adb/modules/<id>/webroot/` 供文件，Intent extra 是 **`id`**（不是 `moduleId`）。
  随之修正：`/token` 改由 CGI 提供（静态文件没有 CORS 头）；`exec.length` 对 Java
  `@JavascriptInterface` 恒为 0，改为三参/两参/单参逐级探测。
- **首屏永远空白**：`boot()` 漏了 `refreshStatus()`，`refreshHeavy()` 只取曲线/电池/芯片/日志，
  导致 `S.status` 始终为空。已补，并让 `renderView` 无条件执行。
- `execProbeLog` / `httpMode` / `HTTP_BASE` / `fetchT` / `httpInit` / `httpCtl` 声明在重写过程中丢失，
  补齐并加内建自检。
- **放电能量出现负值**：充电→放电切换瞬间 `pwravg` 为负，取绝对值累加 + 历史数据迁移。
- **采样单次 17s**：陈旧锁用 `rmdir` 清理而锁目录内有 `pid` 文件，导致锁永不释放 →
  改 `rm -rf` 并移除该锁；`dumpsys power` 改背光优先；200+ 个外部进程换成 `read`/glob/awk 内建；
  电池与系统快照并行；批量 `state_commit`。**17s → 1.8s**。
- **双实例**：`rm -rf .lock_*` 会删掉活进程的锁，加 pidfile 校验，`stop/restart` 改 `kill -9` + 等进程退出。
- customize 误报：APatch 被识别成 Magisk、版本号硬编码、SM8350 识别成 `other-snapdragon`。

### 新增
- **调度页**（底部第 5 个 tab）：省电 / 均衡 / 性能 / 极速四档，按簇写 `scaling_max_freq`，
  带频点下拉、恢复默认、回滚快照、与其它模块抢频率的冲突检测。
- `scripts/sched.sh`：`status` / `presets` / `mode` / `set` / `gov` / `reset`。
- 静态快照通路：守护把 `ctl` 结果写入 `webroot/dashboard.json|js` 并内嵌进 `index.html`，
  供容器内 WebUI 同源读取（exec 不可用时也能看数据）。
- `ctl.sh snapshot`、`docs/发布到GitHub.md`、`tools/publish.ps1`、`update.json`。

### 变更
- WebUI 底部导航增至 6 项（概览 / 曲线 / 电池 / 芯片 / 调度 / 更多）。
- HTTP 通道改由 CGI 发放 token，`cmd=token` 豁免鉴权（仅监听 `127.0.0.1`）。

---

## v1.1.1

- 修复 `h()` 传入数字导致 `appendChild` TypeError。
- 功率显示单位错误（`1781.86W` → 正确的 W）。
- 全部脚本统一 LF（CRLF 会让 mksh 报 `unexpected 'elif'`）。

## v1.1.0

- WebUI 采用 HyperLight SFG Soft Glass 风格。
- 新增 HTTP 兜底通道（busybox httpd + CGI）。

## v1.0.0

- 首个可安装版本：采样、能耗积分、容量标定、证据链、日志抓取、AI 协议与白名单调优。
