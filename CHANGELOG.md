# 更新日志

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
