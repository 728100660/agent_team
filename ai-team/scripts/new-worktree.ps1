#Requires -Version 5.1
<#
.SYNOPSIS
    为某个仓库创建一个 Agent 独立工作区（Git Worktree）。

.DESCRIPTION
    工作区统一放在 <工作区根目录>\worktrees\<repo>\<名字>，分支名固定为 ai/<名字>。
    创建前会检查主仓库是否有未提交改动 —— Worktree 不会带上这些改动，带着脏工作区开工容易丢东西。

.EXAMPLE
    pwsh -File .\new-worktree.ps1 -Repo geo-java -Name backend-001

.EXAMPLE
    pwsh -File .\new-worktree.ps1 -Repo geo-vue -Name frontend-001 -From origin/dev
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("geo-java", "geo-vue", "geo-miniapp")]
    [string]$Repo,

    [Parameter(Mandatory = $true)]
    [string]$Name,

    [string]$From = "",
    [switch]$Force
)

$ErrorActionPreference = "Stop"

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$repoPath = Join-Path (Join-Path $root "code") $Repo
$targetPath = Join-Path (Join-Path (Join-Path $root "worktrees") $Repo) $Name
$branch = "ai/$Name"

Write-Host ""
Write-Host "=== 创建 Worktree: $Repo / $Name ===" -ForegroundColor Cyan

if (-not (Test-Path $repoPath)) { Write-Host "找不到仓库：$repoPath" -ForegroundColor Red; exit 1 }
if (-not (Test-Path (Join-Path $repoPath ".git"))) { Write-Host "不是 git 仓库：$repoPath" -ForegroundColor Red; exit 1 }
if (Test-Path $targetPath) { Write-Host "目标目录已存在：$targetPath" -ForegroundColor Red; exit 1 }

# ---------- 主仓库是否干净 ----------
git -C $repoPath fetch --all --quiet 2>$null
$dirty = git -C $repoPath status --porcelain
if ($dirty) {
    Write-Host "主仓库有未提交改动：" -ForegroundColor Yellow
    $dirty | ForEach-Object { Write-Host "  $_" -ForegroundColor Yellow }
    Write-Host "Worktree 不会带上这些改动。先提交/stash，或加 -Force 强行继续。" -ForegroundColor Yellow
    if (-not $Force) { exit 1 }
}

# ---------- 分支 ----------
$baseRef = if ($From) { $From } else { "HEAD" }
$existingBranch = git -C $repoPath branch --list $branch
$branchExists = -not [string]::IsNullOrWhiteSpace(($existingBranch | Out-String))

Write-Host ("基础引用：{0}" -f $baseRef) -ForegroundColor DarkGray
Write-Host ("分支：{0}（{1}）" -f $branch, $(if ($branchExists) { "已存在，直接检出" } else { "新建" })) -ForegroundColor DarkGray

New-Item -ItemType Directory -Force -Path (Split-Path -Parent $targetPath) | Out-Null

if ($branchExists) {
    git -C $repoPath worktree add $targetPath $branch
}
else {
    git -C $repoPath worktree add $targetPath -b $branch $baseRef
}

if ($LASTEXITCODE -ne 0) { Write-Host "创建失败。" -ForegroundColor Red; exit 1 }

Write-Host ""
Write-Host "创建成功。" -ForegroundColor Green
Write-Host "路径：$targetPath" -ForegroundColor Green
Write-Host ""
Write-Host "下一步：" -ForegroundColor Cyan
Write-Host "  cd `"$targetPath`""
Write-Host "  opencode"
Write-Host ""
Write-Host "收尾（确认不需要后）：" -ForegroundColor DarkGray
Write-Host "  git -C `"$repoPath`" worktree remove `"$targetPath`"" -ForegroundColor DarkGray
