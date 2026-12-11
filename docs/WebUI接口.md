# 濹瑶调度 · WebUI ↔ 后端接口

WebUI 只有一个入口：`sh /data/adb/moyao_scheduler/scripts/ctl.sh <command> [args]`。
所有命令都向 stdout 输出**单行或单块 JSON**（`status plain` 除外，那是给人看的文本）。

## 0. 桥接方式

WebUI 通过 KernelSU / APatch 注入的全局对象执行命令：

```js
window.ksu.exec(cmd, callbackName, opts?)   // 三参回调式
window.ksu.exec(cmd)                        // 新版本返回 Promise
window.apatch.exec(...)                     // APatch 兼容
```

本模块只依赖 `exec`，不依赖 `listPackages` 等扩展 API（应用清单由 shell 侧 `pm list packages` 提供）。
若桥不存在（用浏览器直接打开 html），页面会提示从管理器入口打开。

## 1. 命令表

| 命令 | 参数 | 返回 |
|---|---|---|
| `status` | 无 / `plain` | JSON 状态 / 文本仪表盘 |
| `series` | `<小时> [最大点数]` | `{"from","to","hours","points":[[ts,soc,curr_mA,pwr_mW,temp_C,cpu_MHz,gpu_MHz,volt_V]]}` |
| `batt` | — | `{"ts","soc","volt_uv",...,"cycle","rounds":{...},"evidence":{...}}` |
| `chip` | `<小时>` | `{"hours","base_uw","stat":{"n","pwr":{"min","max","avg","p95"},"chip":{...}}}` |
| `rounds` | — | `{"count","rounds":[...]}` |
| `calib` | `status\|start\|stop\|reset\|rounds\|tick ...` | 状态机 JSON |
| `logs` | `now\|list [n]\|analyze <dir>\|clean` | 抓取/分析 JSON |
| `evidence` | `init\|append t d\|verify\|last [n]\|export [file]` | 链操作 JSON |
| `ai` | `prompt\|analyze\|test\|key set\|clear\|status\|history [n]` | 分析结果 / 状态 |
| `tune` | `probe\|actions\|apply <file>\|revert` | 可调项 / 执行结果 |
| `config` | `get <k>\|set <k> <v>\|list` | 值 / `{"ok":true}` |
| `sample` | `now` | 一行采样 |
| `daemon` | `start\|stop\|restart\|status` | `{"ok":...,"running":...}` |
| `diag` | — | `{"ok","dir","tar","size_kb"}` |
| `export` | `csv\|json` | `{"ok","file","lines"}` |

## 2. `status` 结构

```json
{
  "ts": 1765432100, "daemon": 1, "samples": 812, "data_kb": 4211,
  "en_uwh": 123456789, "q_uah": 9876543, "dchg_uwh": 45678900, "dchg_uah": 6123456,
  "batt": {
    "soc": 87, "volt_uv": 4312000, "curr_ua": -1234000, "pwr_uw": -5321000,
    "temp_dc": 312, "status": "Discharging", "health": "Good", "tech": "Li-ion",
    "full_uah": 4821000, "design_uah": 5000000, "charge_uah": 4198000,
    "cycle": 210, "cells": 1, "base_uw": 300000
  },
  "sys": {
    "cpu_avg_khz": 2100000, "cpu_max_khz": 3200000, "gpu_khz": 587000000,
    "gpu_load": 12, "screen": 1, "bright": 120, "load1_x100": 245,
    "mem_avail_kb": 3210456, "procs": 682
  },
  "calib": { "state": "idle", "rounds": 3, "max_rounds": 20, "target_soc": 5 },
  "evidence": 42,
  "dev": { "soc_model": "sm8750", "soc_hint": "8E", "product": "..." }
}
```

## 3. `series` 点格式

```
[ts, soc%, curr_mA, pwr_mW, temp_C, cpu_MHz, gpu_MHz, volt_V]
```

`series` 在 shell 侧按时间桶做算术平均降采样（桶宽 = 时间跨度/最大点数），因此点数 ≈ `min(原始点数, max)`。

## 4. `rounds` 单轮结构

```json
{"round":4,"ts":1765432100,"dur_s":18420,"soc_from":100,"soc_to":5,"dod":95,
 "q_uah":4580000,"e_uwh":17800000,"cap_uah":4821053,"cap_mah":4821.1,"wh":18.74,
 "avg_i_ua":-893,"temp_dc":308,"samples":307,"v_min_uv":3410000,"v_max_uv":4385000,
 "i_abs_max_ua":-3210000,"cc_delta_uah":4750000,"conf":88,"reason":"target_soc"}
```

## 5. AI 行式协议

请求（`ai.sh` 内部）：OpenAI 兼容 `POST {AI_ENDPOINT}`，body 为 `{model, temperature:0.2, max_tokens, messages[system,user]}`，
`Authorization: Bearer <AI_KEY_FILE 内容>`。

模型必须返回：

```
SUMMARY: <一句话>
FINDING: <发现，可多行>
ACTION: <id>|<kind>|<args>|<risk>|<why>
SCHEDULE: <场景>|<档位>|<参数>
```

`ai.sh` 用 grep 逐行提取，**不使用 JSON 解析**（避免模型输出格式漂移导致解析失败）。
ACTION 转为 TSV 动作文件后由 `tune.sh apply` 执行。

## 6. 调优动作白名单

| kind | args | risk | 实现节点 |
|---|---|---|---|
| `maxfreq` | `policyN <kHz>` | low | `cpufreq/policyN/scaling_max_freq`（clamp 到可用频点） |
| `minfreq` | `policyN <kHz>` | low | `scaling_min_freq` |
| `gov` | `policyN <name>` | mid | `scaling_governor` |
| `uclamp_min` | `<0-1024>` | mid | `/proc/sys/kernel/sched_util_clamp_min` 或 cpuctl |
| `uclamp_max` | `<0-1024>` | mid | 同上 |
| `cpuset` | `<group> <cpu-list>` | mid | `/dev/cpuset/<group>/cpus` |
| `standby` | `<pkg\|all> <bucket>` | mid | `am set-standby-bucket` + `cmd appops` |
| `appops` | `<pkg> <allow\|ignore>` | mid | `cmd appops set RUN_IN_BACKGROUND` |
| `dropcache` | — | low | `/proc/sys/vm/drop_caches` |
| `thermal` | `<sconfig>` | high | `thermal_message/sconfig`（多数平台不支持则跳过） |

动作文件格式（TSV）：

```
id<TAB>kind<TAB>args<TAB>risk<TAB>why
```

## 7. 错误约定

- 无法识别命令：`{"err":"unknown_command"}`
- 无桥：前端抛 `NO_BRIDGE`，页面显示提示
- 执行超时：前端 25s 抛 `TIMEOUT`
- 脚本内部错误尽量不中断输出（用 `2>/dev/null`），失败时返回带 `"ok":false` 或 `"err":...` 的 JSON
