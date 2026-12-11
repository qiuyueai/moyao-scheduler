# 濹瑶调度 · 第二轮真机测试报告

- 时间：2026-12-11 13:03 ~ 13:16（CST）
- 设备：Xiaomi 2106118C（odin）· SM8350（骁龙 888）· Android 17 / API 37 · APatch e5b8618(11289)
- 模块：`moyao_scheduler`，测试期间从 v1.1.0 迭代到 v1.1.2
- 方式：APatch 正式刷入（`apd module install`）+ 重启验证 + 回归套件 `test_round2.sh`

---

## 一、本轮修掉的问题（都是真机暴露的）

| # | 问题 | 现象 | 根因 | 修法 |
|---|---|---|---|---|
| 1 | 放电能量出现负值 | `dchg_uwh=-594` | 充电→放电切换瞬间 `pwravg` 为负，`-_pwravg` 变成加法 | 放电能量取绝对值累加 + 一次性迁移（`dchg_fix_v2`） |
| 2 | **采样单次 17s** | 采集几乎占满整个间隔，计时器漂移 | ① `dumpsys power` 每轮都调（2~3s）② 每次采样 fork 近 200 个外部进程 ③ 遗留 `state` 锁死锁 | 屏幕改背光优先；`read` / glob / awk 内建替代 cat/sed；`batt` 与 `sys` 快照并行；标定异步；批量 `state_commit` |
| 3 | **state 锁死锁** | `collect.log` 连续 `state lock busy, skip`；守护起不来 | 陈旧锁清理用 `rmdir`，而锁目录里有 `pid` 文件 → 永远删不掉 | 改 `rm -rf` + 阈值 180s→60s；最终移除该锁（改原子写 + 单写者） |
| 4 | **双实例** | 两个 `collect.sh daemon` 同时写同一份数据（`dt` 在 1s/2s/10s/21s 抖动） | 调试时 `rm -rf .lock_*` 把活进程的锁删了 | 加 `run.pid` 单实例校验；`stop/restart` 改 `kill -9` + 等进程消失；不再盲删 daemon 锁 |
| 5 | 安装日志误报 | customize 显示 `Root 管理器: Magisk`、`v1.0.0`、芯片 `other-snapdragon` | APatch 注入 `MAGISK_*` 兼容变量；版本号硬编码；SOC 判断未复用 `soc_family` | 先按 `/data/adb/apd` 识别 APatch；版本读 `module.prop`；芯片统一走 `soc_family`（SM8350→888） |

---

## 二、回归结果

`test_round2.sh`（15 组、24 项检查）：

```
[R2-1]  版本与文件            PASS
[R2-2]  JSON 接口 (5 个)      PASS ×5
[R2-3]  日志抓取 + 分析        PASS（dmesg 617 行，system 111 行）
[R2-4]  证据链                PASS（26 条，SHA-256，0 断链）
[R2-5]  调优探测/动作表        PASS（policy0/4/7 + 10 种动作）
[R2-6]  诊断包                PASS（44 KB tar）
[R2-7]  导出 CSV              PASS（191 行）
[R2-8]  AI prompt 生成        PASS（3887 字节）
[R2-9]  功率 = V×I            PASS（偏差 0.0%）
[R2-10] 累积量符号            PASS
[R2-11] 标定状态机            PASS
[R2-12] 采样增长 + 性能        PASS（2.07s / 22s 内 +3 行）
[R2-13] 守护单实例            WARN（脚本自身进程被计入，实际 1 个）
[R2-14] HTTP 通道             PASS（index 200 / CGI ping / CGI status）
[R2-15] 数据体积              627 KB

结果：PASS 23   WARN 1   FAIL 0
```

`selftest.sh`：**OK 51 / 警告 0 / 失败 0**（含 17 个脚本的 `sh -n` 语法检查）。

---

## 三、性能对比

| 指标 | 优化前 | 优化后 | 说明 |
|---|---|---|---|
| 单次采样 | 3.4 ~ 17 s | **1.8 ~ 2.1 s** | 降 40%~88%（17s 那次是锁死锁） |
| 采样间隔 | 10 / 21 s 抖动 | 10 ~ 12 s | 去掉锁等待后稳定 |
| 10s 间隔占用 | 34% ~ 170% | ~19% | 后台守护不影响前台 |
| 数据量 | — | 627 KB / 228 样本 | ≈2.7 KB/样本（含 31 列） |

分段剖析（优化后）：`batt_snapshot 0.65s`、`sys_snapshot 0.45s`（两者并行）→ 实测 1.8s 含配置读取与落盘。

---

## 四、新发现：APatch 的 WebUI 机制

用 `am start -n me.bmax.apatch/.ui.WebUIActivity --es module_id ...` 直接拉起时，它加载的是：

```
https://mui.kernelsu.org/index.html
→ net::ERR_INVALID_RESPONSE（本机无外网）
```

- 说明 APatch 的 WebUIActivity 在**没有正确模块参数**时会回退到 KernelSU 官方的在线 WebUI 前端（mui）
- 从模块列表点「打开」才是加载**模块自己的 `webroot/index.html`**（你截图里能看到我们的界面，即此路径）
- 该 WebView 注入的 `ksu.exec` 对我们返回 `errno 127`，因此页面已改为：**HTTP 优先（127.0.0.1:8899）→ exec 自适应（su -c / 直连 / sh -c / abs-sh / busybox-sh）→ 后台静默探测**，顶栏会显示当前通道

---

## 五、待验证（需要你配合，约 1 天）

1. **单轮容量标定**：充满 → 静置 30 min（状态应变 `armed`）→ 拔电用到 ≤5%
   - 验收：`data/calib/rounds.jsonl` 新增一行；`cap_mah` 落在 4300~4700；证据链新增 `calib_start` + `calib_round`
2. **内阻样本**：玩一局游戏制造电流阶跃，看「电池 → 内阻 R」是否出值（目标 30~150 mΩ）
3. **APatch 内 WebUI**：从模块列表重开，确认 2~3 秒出数据、顶栏通道名

---

## 六、遗留与建议

- `run.pid` 目前未落盘成功（单实例仍由目录锁保证），下版排查 `cmd_daemon` 的写入时机
- `loggrab` 的 `logcat -b events` 在本机返回 0 行（system/dmesg 正常），下版补 `-b main`
- 采样还能再压到 <1s（配置缓存 + 减少子 shell），但当前 2s/10s 已不影响使用
- `battery-simulator` 模块处于 disabled 状态，未干扰；`CRecordEvolution` 与本模块并行运行，互不写同一文件
