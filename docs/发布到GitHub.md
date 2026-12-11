# 发布到 GitHub

三种方式，任选一种。仓库内容完全一样（`dist/*.zip` 与运行期快照已被 `.gitignore` 排除，构建产物由 CI 生成）。

---

## 方式 A：网页上传（不用装 git，最快）

1. 打包源码：

   ```powershell
   python tools/package.py --src . --out dist/src.zip --source-only
   ```

   如果 `package.py` 不支持 `--source-only`，直接用资源管理器：在项目目录全选 → 右键 → 压缩为 zip，
   但**务必先删掉** `dist/`、`webroot/dashboard.*`、`webroot/index.tpl.html`。

2. 打开 <https://github.com/new>
   - Repository name：`moyao-scheduler`
   - **不要**勾选 Add a README / .gitignore / license（仓库里已有）
   - Create repository

3. 在新仓库页面点 **uploading an existing file** → 把解压后的文件全选拖进去 → Commit changes

   > 网页上传对目录层级支持没问题（拖文件夹即可），但单次文件数建议 < 100。

4. 之后建 tag 发版：**Releases → Draft a new release → Choose a tag → `v1.3.0` → Publish**
   Actions 会自动跑 `release.yml` 并把 zip 附到 Release。

---

## 方式 B：本机脚本（推荐，装一次 git）

```powershell
# 1. 装 git（一次）
winget install --id Git.Git -e

# 2. 到项目根目录，跑脚本
cd C:\Users\Administrator\Downloads\模块\moyao-scheduler
.\tools\publish.ps1 -User qiuyueai -Repo moyao-scheduler
```

不带 `-Token` 时脚本会：初始化仓库 → 首提交 → 打印剩下的两条 `git remote add` / `git push` 命令。

带 Token 则全自动（建仓 + 推送）：

```powershell
.\tools\publish.ps1 -User qiuyueai -Repo moyao-scheduler -Token ghp_xxxxxxxx
```

Token 在 <https://github.com/settings/tokens> 生成，勾选 **repo** 即可（classic token），
或用 Fine-grained token 并授予该仓库的 **Contents: Read and write** + **Administration: Read and write**（用于建仓）。

PowerShell 若报「禁止运行脚本」，加一次：

```powershell
Set-ExecutionPolicy -Scope Process -Bypass
```

---

## 方式 C：纯命令行（手动）

```bash
cd moyao-scheduler
git init -b main
git add -A
git commit -m "moyao-scheduler v1.3.0"
git remote add origin https://github.com/qiuyueai/moyao-scheduler.git
git push -u origin main
```

---

## 发版（打 tag → CI 自动构建）

```bash
git tag v1.3.0
git push origin v1.3.0
```

`.github/workflows/release.yml` 会：

1. `bash -n` 校验全部脚本（装了 shellcheck 还会跑 error 级检查）
2. `python tools/package.py` 打出模块 zip
3. 校验 zip 内必备条目（`module.prop`、`customize.sh`、`service.sh`、`action.sh`、
   `META-INF/.../update-binary`、`webroot/index.html`、`scripts/ctl.sh`、`scripts/sched.sh`）
4. 把产物挂到 Release 并自动生成 release notes

---

## 仓库卫生检查清单

提交前确认这些**不该**出现：

| 路径 | 原因 |
|---|---|
| `dist/*.zip` | 构建产物，由 CI 生成 |
| `webroot/dashboard.json` / `.js` | 守护运行期写出的快照 |
| `webroot/index.tpl.html` | 快照模板，安装时生成 |
| `_work/` | 本地调试脚本与解包数据 |
| `*.log` / `*.pid` / `.lock_*` | 运行期文件 |

已在 `.gitignore` 中全部排除。可自查：

```powershell
git status --short          # 应只有源码与文档
git ls-files | Select-String -Pattern 'dist/|dashboard|\.zip$'   # 应无输出
```

---

## 建议的仓库设置

- **About**：填描述 + Topics：`magisk-module` `kernelsu` `apatch` `android` `battery` `snapdragon` `energy`
- **Releases**：每次 tag 自动出包，模块管理器可直接从 Release 安装
- 若希望别人用「添加源」方式订阅：在 `update.json`（可选文件）里给出
  `{"version":"v1.3.0","versionCode":130,"zipUrl":"https://github.com/qiuyueai/moyao-scheduler/releases/download/v1.3.0/moyao-scheduler-v1.3.0.zip"}`
