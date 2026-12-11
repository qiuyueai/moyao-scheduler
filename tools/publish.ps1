# 濹瑶调度 · 一键发布到 GitHub
#
# 用法（在本目录执行，或任意位置指定 -Src）：
#   .\tools\publish.ps1 -User 你的用户名 -Repo moyao-scheduler -Token ghp_xxxx
#
# 参数：
#   -User     GitHub 用户名（必填）
#   -Repo     仓库名，默认 moyao-scheduler
#   -Token    Personal Access Token（需要 repo 权限）；不填则只做本地提交并打印手动步骤
#   -Private  创建私有仓库
#   -Message  提交信息，默认自动生成
#   -Src      项目根目录，默认脚本所在目录的上一级
#
# 依赖：git（https://git-scm.com/download/win）；Token 方式额外需要能访问 api.github.com

[CmdletBinding()]
param(
    [string]$User = 'qiuyueai',
    [string]$Repo = 'moyao-scheduler',
    [string]$Token = '',
    [switch]$Private,
    [string]$Message = '',
    [string]$Src = ''
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

function Say($m, $c = 'Gray') { Write-Host $m -ForegroundColor $c }
function Die($m) { Say "✗ $m" 'Red'; exit 1 }

if (-not $Src) {
    $Src = Split-Path -Parent $PSScriptRoot
    if (-not (Test-Path (Join-Path $Src 'module.prop'))) {
        $Src = (Get-Location).Path
    }
}
if (-not (Test-Path (Join-Path $Src 'module.prop'))) { Die "找不到 module.prop，-Src 应指向项目根目录：$Src" }
Set-Location $Src

# ---------- 1. 检查 git ----------
$git = (Get-Command git.exe -ErrorAction SilentlyContinue).Source
if (-not $git) {
    foreach ($p in @(
        "$env:ProgramFiles\Git\cmd\git.exe",
        "${env:ProgramFiles(x86)}\Git\cmd\git.exe",
        "$env:LOCALAPPDATA\Programs\Git\cmd\git.exe")) {
        if (Test-Path $p) { $git = $p; break }
    }
}
if (-not $git) {
    Say '未找到 git。安装后重试：' 'Yellow'
    Say '  winget install --id Git.Git -e' 'Yellow'
    Say '  或下载 https://git-scm.com/download/win' 'Yellow'
    Say ''
    Say '不想装 git？用网页上传：docs/发布到GitHub.md 里的「方式 A」。'
    exit 1
}
Say "git: $git" 'DarkGray'

# ---------- 2. 仓库初始化 ----------
if (-not (Test-Path '.git')) {
    & $git init -q
    & $git branch -M main
    Say '已初始化本地仓库（main）' 'Green'
} else {
    Say '本地仓库已存在' 'DarkGray'
}

# 身份（缺失时用占位，避免首次提交失败）
$name = (& $git config user.name) 2>$null
if (-not $name) { & $git config user.name ($User ? $User : 'moyao') }
$mail = (& $git config user.email) 2>$null
if (-not $mail) {
    $handle = if ($User) { $User } else { 'moyao' }
    & $git config user.email "$handle@users.noreply.github.com"
}

# ---------- 3. 提交 ----------
& $git add -A
$staged = (& $git diff --cached --name-only) 2>$null
if (-not $staged) {
    Say '没有需要提交的变更' 'DarkGray'
} else {
    if (-not $Message) {
        $ver = (Select-String -Path 'module.prop' -Pattern '^version=(.+)$').Matches.Groups[1].Value
        $Message = "moyao-scheduler $ver"
    }
    & $git commit -q -m $Message
    Say "已提交：$Message（$((($staged | Measure-Object).Count)) 个文件）" 'Green'
}

# 已被忽略、不会上传的内容提示
Say ''
Say '以下内容不会进仓库（见 .gitignore）：' 'DarkGray'
Say '  dist/*.zip（构建产物，改由 GitHub Actions 生成）' 'DarkGray'
Say '  webroot/dashboard.*（运行期生成的快照）' 'DarkGray'

# ---------- 4. 无 Token：打印手动步骤 ----------
if (-not $Token) {
    Say ''
    Say '=== 本地仓库已就绪，剩下推送 ===' 'Cyan'
    Say '1) 在 GitHub 新建仓库（不要勾选 README/.gitignore/LICENSE）：'
    Say '   https://github.com/new'
    Say '2) 然后执行（把 用户名 换成你的）：'
    Say "   git remote add origin https://github.com/<用户名>/$Repo.git"
    Say '   git push -u origin main'
    Say ''
    Say '或者带 Token 再跑一次本脚本，自动建仓并推送：'
    Say "   .\tools\publish.ps1 -User <用户名> -Repo $Repo -Token ghp_xxx"
    exit 0
}

# ---------- 5. 带 Token：建仓 + 推送 ----------
if (-not $User) { Die '使用 -Token 时必须同时提供 -User' }

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$api = 'https://api.github.com'
$headers = @{
    Authorization          = "Bearer $Token"
    Accept                 = 'application/vnd.github+json'
    'User-Agent'           = 'moyao-publish'
    'X-GitHub-Api-Version' = '2022-11-28'
}

Say ''
Say "检查远程仓库 $User/$Repo …" 'DarkGray'
$exists = $true
try {
    Invoke-RestMethod "$api/repos/$User/$Repo" -Headers $headers -TimeoutSec 30 | Out-Null
} catch {
    if ($_.Exception.Response.StatusCode.value__ -eq 404) { $exists = $false }
    else { Die "查询仓库失败：$($_.Exception.Message)" }
}

if (-not $exists) {
    $body = @{
        name        = $Repo
        description = '濹瑶调度 · 骁龙能耗与容量实验室（KernelSU / APatch / Magisk 模块）'
        private     = [bool]$Private
        has_issues  = $true
        has_wiki    = $false
    } | ConvertTo-Json
    try {
        Invoke-RestMethod "$api/user/repos" -Method Post -Headers $headers -Body $body -TimeoutSec 40 | Out-Null
        Say "已创建仓库：https://github.com/$User/$Repo" 'Green'
    } catch {
        Die "创建仓库失败：$($_.Exception.Message)"
    }
} else {
    Say '远程仓库已存在，直接推送' 'DarkGray'
}

# remote（token 不写入 .git/config，用一次性注入的 URL）
$url = "https://x-access-token:$Token@github.com/$User/$Repo.git"
& $git remote remove origin 2>$null
& $git remote add origin "https://github.com/$User/$Repo.git"

Say '推送中 …' 'DarkGray'
& $git -c "http.extraheader=" push --set-upstream $url main 2>&1 | ForEach-Object { Say "  $_" 'DarkGray' }
if ($LASTEXITCODE -ne 0) { Die '推送失败（检查 Token 的 repo 权限、仓库是否为空）' }

Say ''
Say "✓ 完成：https://github.com/$User/$Repo" 'Green'
Say ''
Say '打 tag 可触发 Actions 自动构建并发布 Release：' 'Cyan'
$ver = (Select-String -Path 'module.prop' -Pattern '^version=(.+)$').Matches.Groups[1].Value
Say "  git tag $ver"
Say "  git push origin $ver"
