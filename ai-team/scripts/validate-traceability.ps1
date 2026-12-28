#Requires -Version 5.1
<#
.SYNOPSIS
    校验 01 影响范围表与 06 验收报告，以及 DONE 授权门禁。

.DESCRIPTION
    格式 2 机器契约：
      01-requirements-and-design.md 里的固定章节 ## 影响范围表
        列：# | 功能点 | 入口 / 页面 | 代码位置 | 回归要求
        表后必须写：影响功能点数：N
      06-acceptance-report.md 声明「验收格式：2」，含固定章节：
        ## 自动化用例      列：# | 场景 | 结果 | 证据路径
        ## 验收前准备      列：项 | 内容
        ## 人工检查清单    列：# | 操作 | 预期 | 检查状态
      自动化与人工检查共同覆盖影响范围。已执行的自动化用例须有证据路径。
      无格式声明的旧报告沿用旧版人工覆盖及授权门禁。

.PARAMETER RunDir
    一次运行的交付物目录，通常是 <worktree>/docs/agents/task1/runs/<slug>。

.PARAMETER ForDone
    DONE 授权前的严格模式，要求必需用例和人工检查结果均为「通过」。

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
    param([string[]]$Lines, [switch]$AllRows)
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
        elseif ($started -and -not $AllRows) {
            if ($t -eq '') { continue }
            break
        }
    }
    return $rows.ToArray()
}

# 状态允许带图标；先判「不通过」再判「通过」，否则「不通过」会被误判
function Get-CheckStatus {
    param([string]$Raw, [switch]$Exact)
    if (-not $Raw) { return $null }
    $s = $Raw -replace '[^\p{L}\p{N}]', ''
    if ($Exact) {
        if ($s -in @('待检查', '通过', '不通过')) { return $s }
        return $null
    }
    if ($s -match '不通过') { return '不通过' }
    if ($s -match '通过') { return '通过' }
    if ($s -match '待检查') { return '待检查' }
    return $null
}

$vague = @('显示正常', '体验良好', '正常显示', '无异常', '没问题', '正常可用', '一切正常', '符合预期')
# 这些动作需要工具造环境，人做不到；出现在 [实操] 里就拦下
$manualVerbs = @('模拟', '构造', '投递', '重放', '注入', '抓包', '限速', '造数', 'mock')
# 证据路径必须带扩展名，否则「见截图」这种空话也能过关
$evidencePattern = '\.(png|jpe?g|log|txt|json|md)\b'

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
$secAuto = @(Get-SectionLines -Lines $lines06 -Heading '## 自动化用例')
$secPrep = @(Get-SectionLines -Lines $lines06 -Heading '## 验收前准备')
$sec06 = @(Get-SectionLines -Lines $lines06 -Heading '## 人工检查清单')

Write-Check '01 含固定章节 ## 影响范围表' ($sec01.Count -gt 0) $(if ($sec01.Count -eq 0) { '标题不许改写' } else { '' })
Write-Check '06 含固定章节 ## 自动化用例' ($secAuto.Count -gt 0) $(if ($secAuto.Count -eq 0) { '标题不许改写' } else { '' })
Write-Check '06 含固定章节 ## 验收前准备' ($secPrep.Count -gt 0) $(if ($secPrep.Count -eq 0) { '标题不许改写' } else { '' })
Write-Check '06 含固定章节 ## 人工检查清单' ($sec06.Count -gt 0) $(if ($sec06.Count -eq 0) { '标题不许改写' } else { '' })
if ($sec01.Count -eq 0 -or $secAuto.Count -eq 0 -or $secPrep.Count -eq 0 -or $sec06.Count -eq 0) {
    Write-Host ' '
    Write-Host '结论：FAIL（固定章节缺失）' -ForegroundColor Red
    exit 1
}
$autoText = $secAuto -join "`n"
$formatLines = @($lines06 | Where-Object { $_ -match '^\s*验收格式\s*[：:]' })
$isV2 = $formatLines.Count -eq 1 -and $formatLines[0].Trim() -match '^验收格式\s*[：:]\s*2$'
$autoHeaderPattern = '^\s*\|\s*#\s*\|\s*场景\s*\|\s*结果\s*\|\s*证据路径\s*\|\s*$'
$autoHeaderCount = @($secAuto -match $autoHeaderPattern).Count
if (-not $isV2 -and ($formatLines.Count -gt 0 -or $autoHeaderCount -gt 0)) {
    Write-Host '结论：FAIL（格式 2 报告必须有且仅有一行「验收格式：2」）' -ForegroundColor Red
    exit 1
}
if ($isV2) {
    $scopeHeadingCount = @($lines01 | Where-Object { $_.Trim() -eq '## 影响范围表' }).Count
    Write-Check '01 的 ## 影响范围表 恰好出现一次' ($scopeHeadingCount -eq 1) ('实际 ' + $scopeHeadingCount + ' 次')
    foreach ($heading in @('## 自动化用例', '## 验收前准备', '## 人工检查清单')) {
        $count = @($lines06 | Where-Object { $_.Trim() -eq $heading }).Count
        Write-Check ('06 的 ' + $heading + ' 恰好出现一次') ($count -eq 1) ('实际 ' + $count + ' 次')
    }
}

# ---------- 影响范围表 ----------
$scopeRows = @(Get-TableRows -Lines $sec01)
Write-Check '影响范围表有数据行' ($scopeRows.Count -gt 0) ('实际 ' + $scopeRows.Count + ' 行')

$scopeLetters = New-Object System.Collections.ArrayList
$scopeBad = New-Object System.Collections.ArrayList
foreach ($row in $scopeRows) {
    $c = $row.Cells
    $id = $c[0]
    if ($id -cnotmatch '^[A-Z]$') {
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
$checkRows = @(Get-TableRows -Lines $sec06 -AllRows:$isV2)
$manualEmptyCount = @($sec06 | Where-Object { $_.Trim() -eq '本次无必须人工检查项。' }).Count
$manualEmpty = $manualEmptyCount -eq 1
if ($isV2) {
    $validManualSection = ($checkRows.Count -gt 0 -and $manualEmptyCount -eq 0) -or ($checkRows.Count -eq 0 -and $manualEmpty)
    Write-Check '人工检查清单有数据行或声明无必需人工项' $validManualSection ('实际 ' + $checkRows.Count + ' 行')
    if ($checkRows.Count -gt 0) {
        $manualHeaderPattern = '^\s*\|\s*#\s*\|\s*操作\s*\|\s*预期\s*\|\s*检查状态\s*\|\s*$'
        Write-Check '人工检查清单表头完整' (@($sec06 -match $manualHeaderPattern).Count -eq 1)
    }
}
else {
    Write-Check '人工检查清单有数据行' ($checkRows.Count -gt 0) ('实际 ' + $checkRows.Count + ' 行')
}

$checkLetters = New-Object System.Collections.ArrayList
$checkBad = New-Object System.Collections.ArrayList
$seenIds = New-Object System.Collections.ArrayList
$notApproved = New-Object System.Collections.ArrayList
$manualIds = New-Object System.Collections.ArrayList
$evidenceIds = New-Object System.Collections.ArrayList

# ---------- 自动化用例（格式 2） ----------
$autoIds = @{}
$autoNotPassed = New-Object System.Collections.ArrayList
if ($isV2) {
    $autoRows = @(Get-TableRows -Lines $secAuto -AllRows)
    $autoEmptyCount = @($secAuto | Where-Object { $_.Trim() -eq '本次无必需自动化用例。' }).Count
    $hasAutoTable = $autoRows.Count -gt 0 -and $autoHeaderCount -eq 1 -and $autoEmptyCount -eq 0
    $hasAutoEmptyDeclaration = $autoRows.Count -eq 0 -and $autoEmptyCount -eq 1
    Write-Check '自动化主表有数据行及结果列或声明无必需自动化用例' ($hasAutoTable -or $hasAutoEmptyDeclaration) ('实际 ' + $autoRows.Count + ' 行')
    $autoBad = New-Object System.Collections.ArrayList
    foreach ($row in $autoRows) {
        $c = $row.Cells
        $id = $c[0]
        if ($id -cnotmatch '^[A-Z]\d+$') {
            [void]$autoBad.Add(('自动化编号「' + $id + '」不符合 字母+序号（如 A1）'))
            continue
        }
        if ($autoIds.ContainsKey($id)) {
            [void]$autoBad.Add(('自动化用例「' + $id + '」重复'))
            continue
        }
        $autoIds[$id] = $true
        $letter = $id.Substring(0, 1)
        if ($checkLetters -notcontains $letter) { [void]$checkLetters.Add($letter) }
        if ($c.Count -ne 4) {
            [void]$autoBad.Add(($id + ' 自动化列数必须为 4（# / 场景 / 结果 / 证据路径）'))
            continue
        }
        if (-not $c[1]) { [void]$autoBad.Add(($id + ' 自动化场景为空')) }
        $result = $c[2]
        if ($result -notin @('通过', '不通过', '阻塞', '未执行')) {
            [void]$autoBad.Add(($id + ' 自动化结果「' + $result + '」非法'))
        }
        if ($result -in @('通过', '不通过') -and $c[3] -notmatch $evidencePattern) {
            [void]$autoBad.Add(($id + ' 已执行但缺少带扩展名的证据路径'))
        }
        if ($result -ne '通过') { [void]$autoNotPassed.Add(($id + '=' + $result)) }
    }
    Write-Check '自动化编号 / 场景 / 结果 / 证据合法' ($autoBad.Count -eq 0) ($autoBad -join '；')
}

foreach ($row in $checkRows) {
    $c = $row.Cells
    $id = $c[0]
    if ($id -cnotmatch '^([A-Z])(\d+)$') {
        [void]$checkBad.Add(('编号「' + $id + '」不符合 字母+序号（如 A1）'))
        continue
    }
    $letter = $id.Substring(0, 1)
    if ($seenIds -contains $id) { [void]$checkBad.Add(('检查项「' + $id + '」重复')) }
    else { [void]$seenIds.Add($id) }
    if ($checkLetters -notcontains $letter) { [void]$checkLetters.Add($letter) }
    if ($c.Count -lt 4 -or ($isV2 -and $c.Count -ne 4)) {
        [void]$checkBad.Add(($id + ' 人工检查列数不符（# / 操作 / 预期 / 检查状态）'))
        continue
    }
    if (-not $c[1]) {
        [void]$checkBad.Add(($id + ' 操作为空'))
    }
    else {
        $op = $c[1]
        $kind = $null
        if ($op -match '^\s*\[实操\]') { $kind = '实操' }
        elseif ($op -match '^\s*\[核证据\]') { $kind = '核证据' }
        else { [void]$checkBad.Add(($id + ' 操作列缺少 [实操] 或 [核证据] 标记')) }
        if ($kind -eq '实操') { [void]$manualIds.Add($id) }
        if ($kind -eq '核证据') { [void]$evidenceIds.Add($id) }
        foreach ($v in $manualVerbs) {
            if ($op -imatch [regex]::Escape($v)) {
                if ($kind -ne '核证据') {
                    [void]$checkBad.Add(($id + ' 操作含「' + $v + '」，人做不到；造环境场景应标 [核证据]'))
                }
                break
            }
        }
    }
    if (-not $c[2]) { [void]$checkBad.Add(($id + ' 预期为空')) }
    foreach ($w in $vague) {
        if ($c[2] -match [regex]::Escape($w)) {
            [void]$checkBad.Add(($id + ' 预期含模糊词「' + $w + '」，人无法判断通过与否'))
            break
        }
    }
    if (($evidenceIds -contains $id) -and ($c[2] -notmatch $evidencePattern)) {
        [void]$checkBad.Add(($id + ' 是 [核证据] 但预期没有具体证据路径（.png / .log / .json / .md）'))
    }
    # 必须大小写敏感：-match 默认不敏感，会把证据路径里的 b1.log 当成用例 B1
    if ($evidenceIds -contains $id) {
        $hasCase = if ($isV2) { $autoIds.ContainsKey($id) } else { $autoText -cmatch ('(?<![A-Z0-9])' + [regex]::Escape($id) + '(?![0-9])') }
        if (-not $hasCase) { [void]$checkBad.Add(($id + ' 是 [核证据] 但 ## 自动化用例 段找不到同编号用例')) }
    }
    $st = Get-CheckStatus -Raw $c[3] -Exact:$isV2
    if (-not $st) { [void]$checkBad.Add(($id + ' 检查状态「' + $c[3] + '」非法（只允许 待检查 / 通过 / 不通过）')) }
    if ($st -ne '通过') { [void]$notApproved.Add(($id + '=' + $(if ($st) { $st } else { '非法' }))) }
}
Write-Check '检查清单编号 / 类型 / 措辞 / 状态合法' ($checkBad.Count -eq 0) $(if ($checkBad.Count) { ($checkBad -join '；') } else { ($checkRows.Count.ToString() + ' 项') })

$prepOk = (($secPrep -join "`n") -match '\S')
Write-Check '[实操] 项有验收前准备' (($manualIds.Count -eq 0) -or $prepOk) $(if ($manualIds.Count -eq 0) { '本次无实操项' } else { ('实操 ' + $manualIds.Count + ' 项') })
Write-Check '[实操] / [核证据] 标记齐全' (($manualIds.Count + $evidenceIds.Count) -eq $checkRows.Count) ('实操 ' + $manualIds.Count + ' / 核证据 ' + $evidenceIds.Count)

# ---------- 覆盖关系 ----------
$orphan = @()
foreach ($l in $checkLetters) { if ($scopeLetters -notcontains $l) { $orphan += $l } }
Write-Check '无孤儿检查项（首字母都在影响范围表）' ($orphan.Count -eq 0) $(if ($orphan.Count) { ('孤儿 ' + ($orphan -join ', ')) } else { '' })

$missed = @()
foreach ($l in $scopeLetters) { if ($checkLetters -notcontains $l) { $missed += $l } }
Write-Check '无漏测（每个功能点至少一条检查项）' ($missed.Count -eq 0) $(if ($missed.Count) { ('漏测 ' + ($missed -join ', ')) } else { ('覆盖 ' + $scopeLetters.Count + ' 个功能点') })

if ($ForDone) {
    if ($isV2) { Write-Check '必需自动化用例全部「通过」' ($autoNotPassed.Count -eq 0) ($autoNotPassed -join '，') }
    Write-Check '必需人工检查全部「通过」' ($notApproved.Count -eq 0 -and ($checkRows.Count -gt 0 -or ($isV2 -and $manualEmpty))) ($notApproved -join '，')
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
if ($ForDone) { Write-Host '禁止授权 DONE：验收门禁未通过。' -ForegroundColor Red }
exit 1
