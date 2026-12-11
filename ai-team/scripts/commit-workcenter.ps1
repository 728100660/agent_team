#Requires -Version 5.1
<#
.SYNOPSIS
    只提交「工作中心」范围的改动到容器根仓库；code/ 与 worktrees/ 永不进入。

.DESCRIPTION
    存在的理由：不让 lead 手滑 git add -A 把业务仓库或 worktree 塞进根仓库，
    也不让「改了工作中心却没提交」变成一句无法追溯的口头汇报。

    白名单路径（相对容器根目录）：
      .gitignore, .gitattributes, AGENTS.md, CLAUDE.md, GEMINI.md, README.md,
      ai-team/, .opencode/, .claude/, .codex/, .cursor/

    项目产物（knowledge / tasks / docs / memory / 业务素材）在 project/ 独立仓，
    不归本脚本提交。提交前检查暂存区，含 project/ / code/ / worktrees/ 直接报错。

.PARAMETER Message
    一句话说清改了什么。建议写「动作 + 对象」，不要写「更新」两个字。

.PARAMETER TaskId
    任务 ID，写进 commit message 前缀，便于按任务追溯。

.PARAMETER Stage
    阶段名（如 UI_DESIGN / SMOKE_TEST / KNOWLEDGE_SYNC），与 TaskId 一起写进前缀。

.PARAMETER DryRun
    只显示将提交什么，不真的提交。

.EXAMPLE
    pwsh -File .\commit-workcenter.ps1 -TaskId 20261208-1200-x -Stage UI_DESIGN -Message "01 影响范围表经用户确认"
    pwsh -File .\commit-workcenter.ps1 -DryRun -Message "看看会提交什么"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Message,
    [string]$TaskId = '',
    [string]$Stage = '',
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Push-Location $root
try {
    $gitRoot = & git rev-parse --show-toplevel 2>$null
    if (-not $gitRoot -or $LASTEXITCODE -ne 0) {
        throw '容器根目录还不是 git 仓库。先执行 git init 并做基线提交。'
    }

    $allow = @(
        '.gitignore', '.gitattributes', 'AGENTS.md', 'CLAUDE.md', 'GEMINI.md', 'README.md',
        'ai-team',
        '.opencode', '.claude', '.codex', '.cursor'
    )
    $rootMd = @(Get-ChildItem -Path $root -Filter '*.md' -File -ErrorAction SilentlyContinue |
                ForEach-Object { $_.Name })
    if ($rootMd.Count -gt 0) { $allow += $rootMd }
    $denyPrefix = @('project/', 'code/', 'worktrees/', 'geo-vue/', 'geo-vue-deps-backup-', 'claude-hub/')

    $staged = @(& git diff --cached --name-only)
    $bad = @()
    foreach ($f in $staged) {
        foreach ($p in $denyPrefix) {
            if ($f -like ($p + '*')) { $bad += $f; break }
        }
    }
    if ($bad.Count -gt 0) {
        throw ('暂存区含排除路径，先 git reset 撤出：' + "`n  " + ($bad -join "`n  "))
    }

    $existing = @($allow | Where-Object { Test-Path -LiteralPath $_ })
    if ($existing.Count -gt 0) {
        & git add -- $existing
        if ($LASTEXITCODE -ne 0) { throw 'git add 失败' }
    }
    # 白名单收窄后，旧产物可能仍留在索引里但已不在 $allow（Test-Path 为 false）。
    # 用 add -u 把这些「已追踪但已删除」的条目一并撤出索引；denyPrefix 会拦下任何意外路径。
    & git add -u -- .
    if ($LASTEXITCODE -ne 0) { throw 'git add -u 失败' }

    $changed = @(& git status --porcelain)
    if ($changed.Count -eq 0) {
        Write-Host '工作中心没有改动，无需提交。' -ForegroundColor DarkGray
        exit 0
    }

    Write-Host ''
    Write-Host '=== 工作中心待提交 ===' -ForegroundColor Cyan
    & git status --short

    if ($DryRun) {
        Write-Host ''
        Write-Host '[DryRun] 未执行提交。' -ForegroundColor Yellow
        exit 0
    }

    $prefix = ''
    if ($TaskId) {
        $prefix = '[' + $TaskId + $(if ($Stage) { '/' + $Stage } else { '' }) + '] '
    }
    & git commit -m ($prefix + $Message)
    if ($LASTEXITCODE -ne 0) { throw 'git commit 失败' }

    Write-Host ''
    Write-Host '=== 最新提交 ===' -ForegroundColor Cyan
    & git log -1 --oneline
}
finally {
    Pop-Location
}
