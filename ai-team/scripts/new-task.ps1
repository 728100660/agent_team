#Requires -Version 5.1
<#
.SYNOPSIS
    开一张任务卡：写卡、开 worktree、建日志，最后打印"下一步该敲什么"。

.DESCRIPTION
    一次需求 = 一张卡 + 一个 worktree + 一个日志文件，三者用同一个 ID 关联。
    卡的路径会写进日志，日志会写进卡，事后能对上。

.PARAMETER Title
    一句话说清要做什么。会成为卡标题和分支名。

.PARAMETER Repo
    geo-java / geo-vue / geo-miniapp

.PARAMETER Goal
    要做成什么（用户能看到/做到什么）。

.PARAMETER Scope
    在哪端、改哪些模块。

.PARAMETER NoTouch
    不能动什么（接口契约、表结构、别的模块）。

.PARAMETER Accept
    验收标准，要能被验证。

.PARAMETER NoWorktree
    只写卡，不开 worktree。

.EXAMPLE
    pwsh -File .\new-task.ps1 -Repo geo-java -Title "用户积分流水查询" `
        -Goal "用户能查自己的积分流水，时间倒序，区分消耗与充值" `
        -Scope "geo 模块，新增只读分页接口 + 前端页面" `
        -NoTouch "不改 CreditLedgerService 扣减逻辑，不动 credit_transaction 表结构" `
        -Accept "只能查到自己的数据；mvn test 与 next build 通过"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Title,
    [Parameter(Mandatory = $true)][ValidateSet("geo-java", "geo-vue", "geo-miniapp")][string]$Repo,
    [string]$Goal = "",
    [string]$Scope = "",
    [string]$NoTouch = "",
    [string]$Accept = "",
    [switch]$NoWorktree,
    [switch]$Force
)

$ErrorActionPreference = "Stop"

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$tasksDir = Join-Path $root "project\tasks"
$logsDir = Join-Path $root "ai-team\logs"
New-Item -ItemType Directory -Force -Path $tasksDir, $logsDir | Out-Null

# ---------- ID 与文件名 ----------
$stamp = Get-Date -Format "yyyyMMdd-HHmm"
# 标题里只保留安全字符做 slug，中文标题走时间戳兜底
$slug = ($Title -replace '[^\w\-]', '-') -replace '-+', '-'
$slug = $slug.Trim('-')
if (-not $slug -or $slug -eq "") { $slug = "task" }
if ($slug.Length -gt 40) { $slug = $slug.Substring(0, 40) }

$id = "$stamp-$slug"
$cardPath = Join-Path $tasksDir "$id.md"
$logPath = Join-Path $logsDir "$id.log"
$worktreeName = "$stamp-" + ($slug.ToLower())

# ---------- 建 worktree ----------
$worktreePath = ""
if (-not $NoWorktree) {
    $wtScript = Join-Path $PSScriptRoot "new-worktree.ps1"
    $wtBase = Join-Path $root (Join-Path "worktrees" $Repo)
    $candidate = Join-Path $wtBase $worktreeName

    if (Test-Path $candidate) {
        Write-Host "工作区已存在，直接复用：$candidate" -ForegroundColor Yellow
        $worktreePath = $candidate
    }
    else {
        $wtArgs = @{ Repo = $Repo; Name = $worktreeName }
        if ($Force) { $wtArgs["Force"] = $true }
        & $wtScript @wtArgs
        if (Test-Path $candidate) { $worktreePath = $candidate }
        else { Write-Host "worktree 创建失败，只写卡。" -ForegroundColor Red }
    }
}

# ---------- 写卡 ----------
$now = Get-Date -Format "yyyy-MM-dd HH:mm"
$lines = @()
$lines += "# $Title"
$lines += ""
$lines += "| 项 | 值 |"
$lines += "|---|---|"
$lines += "| 任务 ID | ``$id`` |"
$lines += "| 仓库 | ``$Repo`` |"
$lines += "| 工作区 | ``$worktreePath`` |"
$lines += "| 日志 | ``$logPath`` |"
$lines += "| 创建时间 | $now |"
$lines += "| 状态 | 待拆解 |"
$lines += ""
$lines += "## 要做成什么"
$lines += ""
$lines += $(if ($Goal) { $Goal } else { "> 待补充" })
$lines += ""
$lines += "## 范围"
$lines += ""
$lines += $(if ($Scope) { $Scope } else { "> 待补充" })
$lines += ""
$lines += "## 不能动"
$lines += ""
$lines += $(if ($NoTouch) { $NoTouch } else { "> 默认：不改现有接口契约、不加表、不动扣减与权限逻辑" })
$lines += ""
$lines += "## 验收标准"
$lines += ""
$lines += $(if ($Accept) { $Accept } else { "> 默认：门禁全部通过（编译/类型检查），审查无拦截级问题" })
$lines += ""
$lines += "## 流程记录"
$lines += ""
$lines += "- [ ] 拆解（中枢）：明确改哪些文件、不碰哪些"
$lines += "- [ ] 独立方案（consult / Gemini）：只给需求与背景，不给中枢草稿"
$lines += "- [ ] 方案合并与拍板（人）"
$lines += "- [ ] 后端实现（backend / GPT）"
$lines += "- [ ] 门禁（gate.ps1）"
$lines += "- [ ] 独立审查（reviewer / GPT）"
$lines += "- [ ] 拍板合并（人）"
$lines += ""
$lines += "## 交付记录"
$lines += ""
$lines += "> 实现方必须填写：改动文件清单 / 核心实现说明 / 测试命令与结果 / 未完成事项与风险"

Set-Content -Path $cardPath -Value ($lines -join "`r`n") -Encoding UTF8

# ---------- 写日志头 ----------
$logLines = @(
    "# $id",
    "# 任务：$Title",
    "# 仓库：$Repo",
    "# 工作区：$worktreePath",
    "# 卡：$cardPath",
    ""
)
Set-Content -Path $logPath -Value ($logLines -join "`r`n") -Encoding UTF8

# ---------- 输出下一步 ----------
Write-Host ""
Write-Host "=== 任务已创建 ===" -ForegroundColor Green
Write-Host ("卡    : " + $cardPath)
Write-Host ("日志  : " + $logPath)
if ($worktreePath) { Write-Host ("工作区: " + $worktreePath) }
Write-Host ""
Write-Host "下一步——在工作区里开中枢，然后一条命令接活：" -ForegroundColor Cyan
if ($worktreePath) {
    Write-Host ("  cd `"" + $worktreePath + """") -ForegroundColor White
}
Write-Host "  opencode" -ForegroundColor White
Write-Host ("  /task " + $cardPath) -ForegroundColor White
Write-Host ""
