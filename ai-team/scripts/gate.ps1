#Requires -Version 5.1
<#
.SYNOPSIS
    门禁：对指定目录跑真实构建/测试，只拦"新增"问题，不拦历史欠账。

.DESCRIPTION
    存在的理由：不让模型"自称跑过测试"。
    只做机器能判定的事——编译、类型检查、单测、lint，结果是 PASS/FAIL/ENV，模型无法反驳。

    存量处理（关键）：
      第一次在某个仓库跑之前，先执行 -Baseline 把当前所有问题记成欠账。
      之后每次只比对"新增"。新增一条就 FAIL，历史欠账不影响结论。
      欠账清单在 ai-team\config\baseline\<仓库>.txt，只许减少。

    ENV 表示环境本身有问题（缺依赖、命令找不到），不计为代码失败，但会在结论里标出来。

.PARAMETER Path
    要检查的目录（通常是 worktree）。默认当前目录。

.PARAMETER Mode
    quick = 编译 / 类型检查（默认）
    full  = 编译 + 全部单测 + 完整构建

.PARAMETER Only
    只跑指定项：compile,test,type,lint,build（逗号分隔）

.PARAMETER Baseline
    把当前问题记为基线（欠账），不判失败。

.PARAMETER DryRun
    只输出检测到的技术栈和将要执行的命令。

.EXAMPLE
    pwsh -File .\gate.ps1 -Path D:\...\geo-vue -Baseline      # 首次：记账
    pwsh -File .\gate.ps1 -Path . -Mode quick                 # 日常：只拦新增
#>
[CmdletBinding()]
param(
    [string]$Path = ".",
    [ValidateSet("quick", "full")]
    [string]$Mode = "quick",
    [string]$Only = "",
    [switch]$Baseline,
    [switch]$DryRun
)

$ErrorActionPreference = "Continue"

$targetInfo = (Resolve-Path -LiteralPath $Path -ErrorAction SilentlyContinue)
if (-not $targetInfo) { Write-Host "目录不存在：$Path" -ForegroundColor Red; exit 2 }
$target = $targetInfo.Path

# 注意：PowerShell 变量名大小写不敏感，不能叫 $only（会撞参数 $Only，被 [string] 约束后丢失数组语义）
$onlyList = @()
if ($Only) { $onlyList = $Only -split "," | ForEach-Object { $_.Trim().ToLower() } | Where-Object { $_ } }
function Want($name) { return ($onlyList.Count -eq 0) -or ($onlyList -contains $name) }

# ---------- 技术栈识别 ----------
$stacks = @()
$isMiniapp = (Test-Path (Join-Path $target "project.config.json")) -or
             (Test-Path (Join-Path $target "src\app.config.ts")) -or
             (Test-Path (Join-Path $target "src\app.json"))

if (Test-Path (Join-Path $target "pom.xml")) { $stacks += "maven" }
if (Test-Path (Join-Path $target "build.gradle")) { $stacks += "gradle" }
if ($isMiniapp) {
    $stacks += "miniapp"
}
elseif (Test-Path (Join-Path $target "package.json")) {
    $pkgRaw = Get-Content (Join-Path $target "package.json") -Raw -ErrorAction SilentlyContinue
    if ($pkgRaw -match '"next"\s*:') { $stacks += "next" } else { $stacks += "npm" }
}

if (-not $stacks) {
    Write-Host "未识别出技术栈（没有 pom.xml / package.json / src\app.config.ts）。" -ForegroundColor Yellow
    exit 2
}

# ---------- 组装检查项 ----------
$checks = @()
foreach ($s in $stacks) {
    switch ($s) {
        "maven" {
            if (Want "compile") { $checks += @{ Id = "mvn-compile"; Name = "mvn compile"; Cmd = "mvn"; Args = @("-q", "-B", "-DskipTests", "compile"); Parser = "maven" } }
            if ($Mode -eq "full" -and (Want "test")) { $checks += @{ Id = "mvn-test"; Name = "mvn test"; Cmd = "mvn"; Args = @("-B", "test"); Parser = "maven" } }
        }
        "gradle" {
            if (Want "compile") { $checks += @{ Id = "gradle-compile"; Name = "gradle compileJava"; Cmd = "gradle"; Args = @("-q", "compileJava"); Parser = "gradle" } }
            if ($Mode -eq "full" -and (Want "test")) { $checks += @{ Id = "gradle-test"; Name = "gradle test"; Cmd = "gradle"; Args = @("test"); Parser = "gradle" } }
        }
        "next" {
            if (Want "type") { $checks += @{ Id = "tsc"; Name = "tsc --noEmit"; Cmd = "npm"; Args = @("run", "type-check", "--silent"); Parser = "tsc" } }
            if (Want "lint") { $checks += @{ Id = "eslint"; Name = "eslint"; Cmd = "npm"; Args = @("run", "lint", "--silent"); Parser = "eslint" } }
            if ($Mode -eq "full" -and (Want "build")) { $checks += @{ Id = "next-build"; Name = "next build"; Cmd = "npm"; Args = @("run", "build"); Parser = "text" } }
        }
        "npm" {
            if ($Mode -eq "full" -and (Want "build")) { $checks += @{ Id = "npm-build"; Name = "npm build"; Cmd = "npm"; Args = @("run", "build", "--silent"); Parser = "text" } }
        }
        "miniapp" {
            if (Want "type") { $checks += @{ Id = "tsc"; Name = "tsc --noEmit"; Cmd = "npx"; Args = @("tsc", "--noEmit"); Parser = "tsc" } }
            if ($Mode -eq "full" -and (Want "build")) { $checks += @{ Id = "taro-build"; Name = "taro build:weapp"; Cmd = "npm"; Args = @("run", "build:weapp"); Parser = "text" } }
        }
    }
}

if (-not $checks) {
    Write-Host "按当前参数没有要执行的检查项；换 -Mode full 或指定 -Only。" -ForegroundColor Yellow
    exit 2
}

# ---------- 基线目录 ----------
$repoName = (Split-Path -Leaf $target)
Push-Location $target
try {
    $gitRoot = git rev-parse --show-toplevel 2>$null
    if ($gitRoot) { $repoName = (Split-Path -Leaf $gitRoot) }
    $branch = git rev-parse --abbrev-ref HEAD 2>$null
    $changed = (git status --porcelain 2>$null | Measure-Object).Count
}
finally { Pop-Location }

$baselineDir = Join-Path $PSScriptRoot "..\config\baseline"
New-Item -ItemType Directory -Force -Path $baselineDir | Out-Null
$baselineDir = (Resolve-Path $baselineDir).Path

# ---------- 头部 ----------
Write-Host ""
Write-Host "=== 门禁 ===" -ForegroundColor Cyan
Write-Host ("目录    : " + $target)
Write-Host ("技术栈  : " + ($stacks -join ", "))
Write-Host ("模式    : " + $Mode + $(if ($Baseline) { "  [记录基线]" } else { "" }))
Write-Host ("分支    : " + $branch + "  改动文件: " + $changed)
Write-Host ("检查项  : " + (($checks | ForEach-Object { $_.Name }) -join " | "))

if ($DryRun) {
    Write-Host ""
    Write-Host "=== DryRun：以下命令会被执行 ===" -ForegroundColor Yellow
    foreach ($c in $checks) { Write-Host ("  " + $c.Cmd + " " + ($c.Args -join " ")) }
    Write-Host ""
    exit 0
}

# ---------- 解析器 ----------
function Get-IssueKeys {
    param([string]$Output, [string]$Parser)

    $keys = New-Object System.Collections.ArrayList

    switch ($Parser) {
        "tsc" {
            # src/x.ts(12,3): error TS2322: message
            foreach ($line in ($Output -split "`r?`n")) {
                $m = [regex]::Match($line, '^(?<f>.+?)\((?<l>\d+),(?<c>\d+)\):\s+error\s+(?<code>TS\d+):\s*(?<msg>.+)$')
                if ($m.Success) {
                    $msg = $m.Groups['msg'].Value.Trim()
                    # 行号会漂移，用 文件+错误码+消息前80字符 做指纹
                    if ($msg.Length -gt 80) { $msg = $msg.Substring(0, 80) }
                    [void]$keys.Add(($m.Groups['f'].Value -replace '\\', '/' ) + "|" + $m.Groups['code'].Value + "|" + $msg)
                }
            }
        }
        "eslint" {
            # D:\path\file.tsx
            #   12:5  error  message  rule-name
            $curFile = ""
            foreach ($line in ($Output -split "`r?`n")) {
                if ($line -match '^\s*$') { continue }
                if ($line -match '\.(tsx?|jsx?|mjs|cjs|vue)\s*$' -and $line -notmatch '^\s+\d') {
                    $curFile = ($line.Trim() -replace '\\', '/'); continue
                }
                $m = [regex]::Match($line, '^\s+(?<l>\d+):(?<c>\d+)\s+(?<sev>error|warning)\s+(?<msg>.+?)\s{2,}(?<rule>\S+)\s*$')
                if ($m.Success -and $m.Groups['sev'].Value -eq 'error') {
                    $msg = $m.Groups['msg'].Value.Trim()
                    if ($msg.Length -gt 60) { $msg = $msg.Substring(0, 60) }
                    [void]$keys.Add($curFile + "|" + $m.Groups['rule'].Value + "|" + $msg)
                }
            }
        }
        default {
            # 编译类：取含 error / ERROR / 失败 的行，整行做指纹
            foreach ($line in ($Output -split "`r?`n")) {
                if ($line -match 'error|ERROR|\[FAIL|BUILD FAILURE|cannot find symbol') {
                    $t = $line.Trim()
                    if ($t.Length -gt 160) { $t = $t.Substring(0, 160) }
                    [void]$keys.Add($t)
                }
            }
        }
    }

    return ($keys | Sort-Object -Unique)
}

function Test-EnvProblem {
    param([string]$Output, [int]$Code)
    if ($Code -eq 0) { return $false }
    foreach ($p in @('ERR_MODULE_NOT_FOUND', 'Cannot find package', 'ENOENT', 'not recognized as the name of a cmdlet', 'command not found', 'is not recognized as an internal or external command', 'Could not resolve dependency')) {
        if ($Output -match [regex]::Escape($p)) { return $true }
    }
    return $false
}

# ---------- 执行 ----------
$results = @()
foreach ($c in $checks) {
    Write-Host ""
    Write-Host ("--- " + $c.Name + " ---") -ForegroundColor Cyan
    $sw = [Diagnostics.Stopwatch]::StartNew()
    Push-Location $target
    try {
        $out = & $c.Cmd @($c.Args) 2>&1 | Out-String
        $code = $LASTEXITCODE
    }
    catch {
        $out = $_.Exception.Message
        $code = 1
    }
    finally { Pop-Location }
    $sw.Stop()
    if ($null -eq $code) { $code = 0 }

    $isEnv = Test-EnvProblem -Output $out -Code $code
    $issues = @()
    if ($code -ne 0 -and -not $isEnv) { $issues = Get-IssueKeys -Output $out -Parser $c.Parser }

    # 基线比对
    $baseFile = Join-Path $baselineDir ($repoName + "." + $c.Id + ".txt")
    $old = @()
    if ((Test-Path $baseFile) -and -not $Baseline) {
        $old = Get-Content $baseFile -Encoding UTF8 | Where-Object { $_.Trim() }
    }

    $new = @()
    $fixed = @()
    if (-not $Baseline -and $old.Count -gt 0) {
        $new = $issues | Where-Object { $old -notcontains $_ }
        $fixed = $old | Where-Object { $issues -notcontains $_ }
    }
    elseif (-not $Baseline -and $old.Count -eq 0 -and $issues.Count -gt 0) {
        $new = $issues
    }

    $status = "PASS"
    if ($isEnv) { $status = "ENV" }
    elseif ($Baseline) { $status = "BASE" }
    elseif ($old.Count -gt 0) { if ($new.Count -gt 0) { $status = "FAIL" } }
    elseif ($issues.Count -gt 0) { $status = "FAIL" }

    $results += [pscustomobject]@{
        Name    = $c.Name
        Parser  = $c.Parser
        Status  = $status
        Seconds = [math]::Round($sw.Elapsed.TotalSeconds, 1)
        Exit    = $code
        Total   = $issues.Count
        Old     = $old.Count
        New     = $new
        Fixed   = $fixed.Count
        Output  = $out
        BaseFile = $baseFile
    }
}

# ---------- 结论 ----------
Write-Host ""
Write-Host "=== 结论 ===" -ForegroundColor Cyan
foreach ($r in $results) {
    $color = switch ($r.Status) {
        "PASS" { "Green" }
        "ENV" { "Yellow" }
        "BASE" { "Cyan" }
        default { "Red" }
    }
    $extra = ""
    if ($r.Status -eq "FAIL") {
        $extra = "  新增 " + $r.New.Count + " 条"
        if ($r.Old -gt 0) { $extra += "（存量欠账 " + $r.Old + " 条未计入）" }
    }
    elseif ($r.Status -eq "BASE") { $extra = "  记录 " + $r.Total + " 条欠账" }
    elseif ($r.Status -eq "PASS" -and $r.Old -gt 0) { $extra = "  欠账 " + $r.Old + " 条，已还 " + $r.Fixed + " 条" }
    Write-Host ("  [{0}] {1,-14} {2,6}s{3}" -f $r.Status, $r.Name, $r.Seconds, $extra) -ForegroundColor $color
}

# 基线写入
if ($Baseline) {
    foreach ($r in $results) {
        if ($r.Status -eq "ENV") { continue }
        $issues = Get-IssueKeys -Output $r.Output -Parser $r.Parser
        if ($issues.Count -gt 0) {
            Set-Content -Path $r.BaseFile -Value ($issues -join "`r`n") -Encoding UTF8
            Write-Host ("  基线已写入 " + (Split-Path -Leaf $r.BaseFile) + "（" + $issues.Count + " 条）") -ForegroundColor DarkGray
        }
        elseif (Test-Path $r.BaseFile) {
            Remove-Item $r.BaseFile -Force
            Write-Host ("  基线已清空 " + (Split-Path -Leaf $r.BaseFile)) -ForegroundColor DarkGray
        }
    }
    Write-Host ""
    Write-Host "基线记录完成。以后只拦新增问题。" -ForegroundColor Green
    exit 0
}

$failed = $results | Where-Object { $_.Status -eq "FAIL" }
if ($failed) {
    Write-Host ""
    Write-Host "门禁未通过。以下只列新增问题，存量欠账不在此列。" -ForegroundColor Red
    foreach ($f in $failed) {
        Write-Host ""
        Write-Host ("----- " + $f.Name + "：新增 " + $f.New.Count + " 条 -----") -ForegroundColor Yellow
        $f.New | Select-Object -First 25 | ForEach-Object { Write-Host ("  " + $_) }
        if ($f.New.Count -gt 25) { Write-Host ("  ... 还有 " + ($f.New.Count - 25) + " 条") -ForegroundColor DarkGray }
    }
    exit 1
}

$envIssues = $results | Where-Object { $_.Status -eq "ENV" }
if ($envIssues) {
    Write-Host ""
    Write-Host "以下检查项是环境问题，不是代码问题，未计入失败：" -ForegroundColor Yellow
    foreach ($e in $envIssues) {
        $firstLine = ($e.Output -split "`r?`n" | Where-Object { $_ -match 'Cannot find|not recognized|ERR_MODULE' } | Select-Object -First 2) -join " / "
        Write-Host ("  " + $e.Name + " : " + $firstLine) -ForegroundColor DarkGray
    }
    Write-Host "  修法：在对应仓库补装依赖（这一步由人做，Agent 不许装依赖）。" -ForegroundColor DarkGray
}

Write-Host ""
Write-Host "无新增问题。" -ForegroundColor Green
exit 0
