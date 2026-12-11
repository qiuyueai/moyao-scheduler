# 更新日志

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
