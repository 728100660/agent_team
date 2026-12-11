#Requires -Version 5.1
<#
.SYNOPSIS
    一条命令推进任务：读任务卡 → 组装协议 → 在工作区里跑中枢 → 存日志。

.DESCRIPTION
    两段式，中间必须有人拍板：
      -Stage plan   只出方案，不改代码。看完再决定要不要往下走。
      -Stage build  实现 + 门禁 + 审查 + 交付。

    这个脚本存在的理由：不依赖 TUI 里敲斜杠命令，也不依赖人记流程。
    命令能验证、能重放、日志能留档。

.PARAMETER Card
    任务卡路径。不传则用最近一张未完成任务卡。

.PARAMETER Stage
    plan / build，默认 plan。

.PARAMETER Extra
    附加给中枢的额外说明（可选）。

.EXAMPLE
    pwsh -File .\run-task.ps1 -Stage plan
    pwsh -File .\run-task.ps1 -Card ..\..\project\tasks\20261203-2230-xxx.md -Stage build
#>
[CmdletBinding()]
param(
    [string]$Card = "",
    [ValidateSet("plan", "build")]
    [string]$Stage = "plan",
    [string]$Extra = ""
)

$ErrorActionPreference = "Stop"

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$tasksDir = Join-Path $root "project\tasks"
$logsDir = Join-Path $root "ai-team\logs"
$promptsDir = Join-Path $root "ai-team\agents"

# ---------- 找卡 ----------
if (-not $Card) {
    $latest = Get-ChildItem $tasksDir -Filter "*.md" -ErrorAction SilentlyContinue |
              Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $latest) {
        Write-Host "没有任务卡。先跑 new-task.ps1。" -ForegroundColor Red
        exit 2
    }
    $Card = $latest.FullName
    Write-Host ("使用最近的任务卡：" + $Card) -ForegroundColor DarkGray
}

if (-not (Test-Path $Card)) { Write-Host "找不到任务卡：$Card" -ForegroundColor Red; exit 2 }
$cardPath = (Resolve-Path $Card).Path
$cardText = Get-Content $cardPath -Raw -Encoding UTF8
$cardId = [System.IO.Path]::GetFileNameWithoutExtension($cardPath)

# ---------- 取工作区路径 ----------
$worktree = ""
$m = [regex]::Match($cardText, '\|\s*工作区\s*\|\s*`([^`]+)`\s*\|')
if ($m.Success) { $worktree = $m.Groups[1].Value }
if (-not $worktree -or -not (Test-Path $worktree)) {
    Write-Host "任务卡里的工作区不存在：$worktree" -ForegroundColor Red
    Write-Host "先跑 new-task.ps1 开工作区，或手动修正卡片。" -ForegroundColor Yellow
    exit 2
}

# ---------- 协议 ----------
$tplName = if ($Stage -eq "plan") { "pipeline-plan.md" } else { "pipeline-build.md" }
$tplPath = Join-Path $promptsDir $tplName
if (-not (Test-Path $tplPath)) { Write-Host "找不到协议模板：$tplPath" -ForegroundColor Red; exit 2 }
$protocol = Get-Content $tplPath -Raw -Encoding UTF8

$prompt = @"
$protocol

---

# 任务卡

$cardText
"@
if ($Extra) { $prompt += "`r`n`r`n---`r`n`r`n# 额外说明`r`n`r`n$Extra`r`n" }

# ---------- 日志 ----------
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$logPath = Join-Path $logsDir ("$cardId.$Stage.$stamp.log")

Write-Host ""
Write-Host "=== 推进任务 ===" -ForegroundColor Cyan
Write-Host ("阶段    : " + $Stage)
Write-Host ("任务卡  : " + $cardPath)
Write-Host ("工作区  : " + $worktree)
Write-Host ("日志    : " + $logPath)
Write-Host ""

# ---------- 跑 ----------
# 优先用真正的 exe：走 opencode.ps1 包装层时，多行中文 prompt 会被重新拆分，参数容易坏
$exe = ""
$candidates = @(
    "C:\Program Files\nodejs\node_modules\@opencode\cli\bin\opencode.exe",
    (Join-Path $env:USERPROFILE "AppData\Roaming\npm\node_modules\@opencode\cli\bin\opencode.exe")
)
foreach ($c in $candidates) { if (Test-Path $c) { $exe = $c; break } }
if (-not $exe) {
    $cmd = Get-Command opencode -ErrorAction SilentlyContinue
    if ($cmd) { $exe = $cmd.Source } else {
        Write-Host "找不到 opencode。" -ForegroundColor Red; exit 2
    }
}

$sw = [Diagnostics.Stopwatch]::StartNew()
$oldPref = $ErrorActionPreference
$ErrorActionPreference = "Continue"   # claude 往 stderr 写东西时不要终止脚本
Push-Location $worktree
try {
    & $exe run --agent build $prompt 2>&1 | Tee-Object -FilePath $logPath | ForEach-Object { Write-Host $_ }
    $code = $LASTEXITCODE
}
finally {
    Pop-Location
    $ErrorActionPreference = $oldPref
}
$sw.Stop()

if (-not (Test-Path $logPath)) {
    Set-Content -Path $logPath -Value "(无输出)" -Encoding UTF8
    Write-Host "注意：中枢没有产生任何输出，日志为空。" -ForegroundColor Yellow
}

Write-Host ""
Write-Host ("耗时 " + [math]::Round($sw.Elapsed.TotalSeconds, 1) + "s，退出码 " + $code) -ForegroundColor $(if ($code -eq 0) { "Green" } else { "Red" })
Write-Host ("日志已存：" + $logPath) -ForegroundColor DarkGray

if ($Stage -eq "plan") {
    Write-Host ""
    Write-Host "下一步：看上面的方案，决定要不要实现。" -ForegroundColor Cyan
    Write-Host ("  同意 → pwsh -File .\run-task.ps1 -Card `"" + $cardPath + """ -Stage build") -ForegroundColor White
    Write-Host ("  不同意 → 改任务卡，再跑 -Stage plan") -ForegroundColor White
}

exit $code
