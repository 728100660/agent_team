#Requires -Version 5.1
<#
.SYNOPSIS
    校验需求追溯链：01 影响范围表 <-> 06 人工检查清单，以及 DONE 授权门禁。

.DESCRIPTION
    存在的理由：不让"人工检查清单"变成一份没人核对的装饰。
    只做机器能判定的事——章节是否存在、编号是否一一对应、预期措辞是否可观察、
    状态是否合法、-ForDone 时是否全部通过。结果是 PASS/FAIL，模型无法反驳。

    机器契约（不许改写）：
      01-requirements-and-design.md 里的固定章节   ## 影响范围表
        列：# | 功能点 | 入口 / 页面 | 代码位置 | 回归要求
        表后必须写：影响功能点数：N
      06-acceptance-report.md       里的固定章节   ## 人工检查清单
        列：# | 操作 | 预期 | 检查状态

    校验项：
      1. 两个固定章节都存在
      2. 影响范围表编号唯一、列齐全、声明点数 = 实际行数
      3. 清单每个编号首字母能在影响范围表找到（无孤儿检查项）
      4. 影响范围表每个字母在清单至少有一条检查项（无漏测）
      5. 预期不含模糊词，检查状态取值合法
      6. -ForDone：所有检查状态必须为「通过」

    完整规则见 ai-team/standards/traceability.md。

.PARAMETER RunDir
    一次运行的交付物目录，通常是 <worktree>/docs/agents/task1/runs/<slug>。

.PARAMETER ForDone
    DONE 授权前的严格模式：额外要求所有状态为「通过」。

.EXAMPLE
    pwsh -File .\validate-traceability.ps1 -RunDir D:\...\runs\my-task
    pwsh -File .\validate-traceability.ps1 -RunDir D:\...\runs\my-task -ForDone
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$RunDir,
    [switch]$ForDone
)

$ErrorActionPreference = 'Stop'

$resolved = (Resolve-Path -LiteralPath $RunDir -ErrorAction SilentlyContinue)
if (-not $resolved) {
    Write-Host "找不到 run 目录：$RunDir" -ForegroundColor Red
    Write-Host "结论：FAIL（环境）" -ForegroundColor Red
    exit 2
}
$runDir = $resolved.Path

$file01 = Join-Path $runDir '01-requirements-and-design.md'
$file06 = Join-Path $runDir '06-acceptance-report.md'

$script:problems = New-Object System.Collections.ArrayList

function Add-Problem {
    param([string]$Message)
    [void]$script:problems.Add($Message)
}

function Write-Check {
    param([string]$Name, [bool]$Ok, [string]$Detail = '')
    $suffix = if ($Detail) { ' — ' + $Detail } else { '' }
    if ($Ok) {
        Write-Host ('  [PASS] ' + $Name + $suffix) -ForegroundColor Green
    }
    else {
        Write-Host ('  [FAIL] ' + $Name + $suffix) -ForegroundColor Red
        Add-Problem ($Name + '：' + $Detail)
    }
}

# 取固定章节的正文，遇到下一个二级标题就停（三级标题不算边界）
function Get-SectionLines {
    param([string[]]$Lines, [string]$Heading)
    $out = New-Object System.Collections.ArrayList
    $inside = $false
    foreach ($line in $Lines) {
        if ($line -match '^\s*##\s') {
            if ($inside) { break }
            if ($line.Trim() -eq $Heading) { $inside = $true }
            continue
        }
        if ($inside) { [void]$out.Add($line) }
    }
    return $out.ToArray()
}

# 只取章节内第一张连续表格；表后遇到非空非表格行就停，避免把示例/说明表格算进来
function Get-TableRows {
    param([string[]]$Lines)
    $rows = New-Object System.Collections.ArrayList
    $started = $false
    foreach ($line in $Lines) {
        $t = $line.Trim()
        if ($t -match '^\|') {
            $cells = @($t.Trim('|').Split('|') | ForEach-Object { $_.Trim() })
            if ($cells.Count -lt 2) { continue }
            $joined = $cells -join ''
            if ($joined -match '^[\-:\s]+$') { continue }
            if ($cells[0] -eq '#' -or $cells[0] -match '^[\-:\s]+$') { continue }
            [void]$rows.Add([pscustomobject]@{ Cells = $cells })
            $started = $true
        }
        elseif ($started) {
            if ($t -eq '') { continue }
            break
        }
    }
    return $rows.ToArray()
}

# 状态允许带图标；先判「不通过」再判「通过」，否则「不通过」会被误判
function Get-CheckStatus {
    param([string]$Raw)
    if (-not $Raw) { return $null }
    $s = $Raw -replace '[^\p{L}\p{N}]', ''
    if ($s -match '不通过') { return '不通过' }
    if ($s -match '通过') { return '通过' }
    if ($s -match '待检查') { return '待检查' }
    return $null
}

$vague = @('显示正常', '体验良好', '正常显示', '无异常', '没问题', '正常可用', '一切正常', '符合预期')

Write-Host ' '
Write-Host '=== 追溯链校验 ===' -ForegroundColor Cyan
Write-Host ('RunDir : ' + $runDir)
Write-Host ('ForDone: ' + $ForDone)
Write-Host ' '

# ---------- 文件存在性 ----------
$exists01 = Test-Path -LiteralPath $file01
$exists06 = Test-Path -LiteralPath $file06
Write-Check '01-requirements-and-design.md 存在' $exists01 $(if (-not $exists01) { $file01 } else { '' })
Write-Check '06-acceptance-report.md 存在' $exists06 $(if (-not $exists06) { $file06 } else { '' })
if (-not $exists01 -or -not $exists06) {
    Write-Host ' '
    Write-Host '结论：FAIL（缺交付物，追溯链无法校验）' -ForegroundColor Red
    exit 1
}

$lines01 = @(Get-Content -LiteralPath $file01 -Encoding UTF8)
$lines06 = @(Get-Content -LiteralPath $file06 -Encoding UTF8)
$sec01 = @(Get-SectionLines -Lines $lines01 -Heading '## 影响范围表')
$sec06 = @(Get-SectionLines -Lines $lines06 -Heading '## 人工检查清单')

Write-Check '01 含固定章节 ## 影响范围表' ($sec01.Count -gt 0) $(if ($sec01.Count -eq 0) { '标题不许改写' } else { '' })
Write-Check '06 含固定章节 ## 人工检查清单' ($sec06.Count -gt 0) $(if ($sec06.Count -eq 0) { '标题不许改写' } else { '' })
if ($sec01.Count -eq 0 -or $sec06.Count -eq 0) {
    Write-Host ' '
    Write-Host '结论：FAIL（固定章节缺失）' -ForegroundColor Red
    exit 1
}

# ---------- 影响范围表 ----------
$scopeRows = @(Get-TableRows -Lines $sec01)
Write-Check '影响范围表有数据行' ($scopeRows.Count -gt 0) ('实际 ' + $scopeRows.Count + ' 行')

$scopeLetters = New-Object System.Collections.ArrayList
$scopeBad = New-Object System.Collections.ArrayList
foreach ($row in $scopeRows) {
    $c = $row.Cells
    $id = $c[0]
    if ($id -notmatch '^[A-Z]$') {
        [void]$scopeBad.Add(('编号「' + $id + '」不是单个大写字母'))
        continue
    }
    if ($scopeLetters -contains $id) { [void]$scopeBad.Add(('编号「' + $id + '」重复')) }
    else { [void]$scopeLetters.Add($id) }
    if ($c.Count -lt 5) {
        [void]$scopeBad.Add(($id + ' 列数不足 5（# / 功能点 / 入口 / 代码位置 / 回归要求）'))
        continue
    }
    if (-not $c[1]) { [void]$scopeBad.Add(($id + ' 功能点为空')) }
    if (-not $c[3]) { [void]$scopeBad.Add(($id + ' 代码位置为空（未定位就写「待定位」）')) }
    if (-not $c[4]) { [void]$scopeBad.Add(($id + ' 回归要求为空')) }
}
Write-Check '影响范围表编号与列完整' ($scopeBad.Count -eq 0) $(if ($scopeBad.Count) { ($scopeBad -join '；') } else { ($scopeLetters -join ', ') })

$declared = $null
foreach ($line in $sec01) {
    if ($line -match '影响功能点数\s*[：:]\s*(\d+)') { $declared = [int]$Matches[1]; break }
}
$declaredOk = ($null -ne $declared) -and ($declared -eq $scopeRows.Count)
Write-Check '影响功能点数声明与实际行数一致' $declaredOk ('声明 ' + $(if ($null -eq $declared) { '缺失' } else { $declared }) + ' / 实际 ' + $scopeRows.Count)

# ---------- 人工检查清单 ----------
$checkRows = @(Get-TableRows -Lines $sec06)
Write-Check '人工检查清单有数据行' ($checkRows.Count -gt 0) ('实际 ' + $checkRows.Count + ' 行')

$checkLetters = New-Object System.Collections.ArrayList
$checkBad = New-Object System.Collections.ArrayList
$statuses = New-Object System.Collections.ArrayList
$seenIds = New-Object System.Collections.ArrayList
$notApproved = New-Object System.Collections.ArrayList

foreach ($row in $checkRows) {
    $c = $row.Cells
    $id = $c[0]
    if ($id -notmatch '^([A-Z])(\d+)$') {
        [void]$checkBad.Add(('编号「' + $id + '」不符合 字母+序号（如 A1）'))
        continue
    }
    $letter = $Matches[1]
    if ($seenIds -contains $id) { [void]$checkBad.Add(('检查项「' + $id + '」重复')) }
    else { [void]$seenIds.Add($id) }
    if ($checkLetters -notcontains $letter) { [void]$checkLetters.Add($letter) }
    if ($c.Count -lt 4) {
        [void]$checkBad.Add(($id + ' 列数不足 4（# / 操作 / 预期 / 检查状态）'))
        continue
    }
    if (-not $c[1]) { [void]$checkBad.Add(($id + ' 操作为空')) }
    if (-not $c[2]) { [void]$checkBad.Add(($id + ' 预期为空')) }
    foreach ($w in $vague) {
        if ($c[2] -match [regex]::Escape($w)) {
            [void]$checkBad.Add(($id + ' 预期含模糊词「' + $w + '」，人无法判断通过与否'))
            break
        }
    }
    $st = Get-CheckStatus -Raw $c[3]
    if (-not $st) { [void]$checkBad.Add(($id + ' 检查状态「' + $c[3] + '」非法（只允许 待检查 / 通过 / 不通过）')) }
    else { [void]$statuses.Add($st) }
    if ($st -ne '通过') { [void]$notApproved.Add(($id + '=' + $(if ($st) { $st } else { '非法' }))) }
}
Write-Check '检查清单编号 / 措辞 / 状态合法' ($checkBad.Count -eq 0) $(if ($checkBad.Count) { ($checkBad -join '；') } else { ($checkRows.Count.ToString() + ' 项') })

# ---------- 覆盖关系 ----------
$orphan = @()
foreach ($l in $checkLetters) { if ($scopeLetters -notcontains $l) { $orphan += $l } }
Write-Check '无孤儿检查项（首字母都在影响范围表）' ($orphan.Count -eq 0) $(if ($orphan.Count) { ('孤儿 ' + ($orphan -join ', ')) } else { '' })

$missed = @()
foreach ($l in $scopeLetters) { if ($checkLetters -notcontains $l) { $missed += $l } }
Write-Check '无漏测（每个功能点至少一条检查项）' ($missed.Count -eq 0) $(if ($missed.Count) { ('漏测 ' + ($missed -join ', ')) } else { ('覆盖 ' + $scopeLetters.Count + ' 个功能点') })

if ($ForDone) {
    Write-Check '人工检查清单全部「通过」' ($notApproved.Count -eq 0 -and $checkRows.Count -gt 0) $(if ($notApproved.Count) { ($notApproved -join '，') } else { '' })
}

# ---------- 结论 ----------
Write-Host ' '
if ($script:problems.Count -eq 0) {
    Write-Host '覆盖：PASS' -ForegroundColor Green
    Write-Host '状态：PASS' -ForegroundColor Green
    Write-Host '结论：PASS' -ForegroundColor Green
    if ($ForDone) { Write-Host '可以授权 DONE（仍须用户明确授权，由人工提交/合并）。' -ForegroundColor Green }
    else { Write-Host '覆盖关系已核对。授权 DONE 前请带 -ForDone 再跑一次。' -ForegroundColor DarkGray }
    exit 0
}

Write-Host '失败项：' -ForegroundColor Red
foreach ($p in $script:problems) { Write-Host ('  - ' + $p) -ForegroundColor Red }
Write-Host '结论：FAIL' -ForegroundColor Red
if ($ForDone) { Write-Host '禁止授权 DONE：人工检查清单未全部通过。' -ForegroundColor Red }
exit 1
