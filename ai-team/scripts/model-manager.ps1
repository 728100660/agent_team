#Requires -Version 5.1
<#
.SYNOPSIS
    模型绑定管理菜单。一个界面看完并修改 OpenCode 与 OMO 的全部模型绑定。

.DESCRIPTION
    只做两件事：读绑定、改一行。改之前自动备份，改完立刻回读校验。
    不重写整个文件，只替换目标那一行的 model 值，注释和排版都不动。

.EXAMPLE
    pwsh -File .\model-manager.ps1
    pwsh -File .\model-manager.ps1 -Show
    pwsh -File .\model-manager.ps1 -Role reviewer -Model "openai/gpt-6.2-astra"
#>
[CmdletBinding()]
param(
    [switch]$Show,
    [string]$Role,
    [string]$Model
)

$ErrorActionPreference = "Stop"

$OpenCodeCfg = Join-Path $HOME ".config\opencode\opencode.jsonc"
$OmoCfg = Join-Path $HOME ".omo\omo.jsonc"

$script:Files = @(
    @{ Name = "OpenCode"; Path = $OpenCodeCfg; Label = "默认/角色" },
    @{ Name = "OMO"; Path = $OmoCfg; Label = "自动调度" }
)

# ---------------------------------------------------------------
# 读：用缩进栈判断每个 model 属于哪个 { 块
# ---------------------------------------------------------------
function Get-Bindings {
    param([string]$Path, [string]$Source)

    if (-not (Test-Path $Path)) { return @() }

    $lines = Get-Content $Path -Encoding UTF8
    $stack = New-Object System.Collections.ArrayList
    $result = @()

    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]

        # 记录 model 绑定
        $m = [regex]::Match($line, '^(\s*)"model":\s*"([^"]*)"')
        if ($m.Success) {
            $indent = $m.Groups[1].Value.Length
            $value = $m.Groups[2].Value

            $scope = "(默认)"
            for ($k = $stack.Count - 1; $k -ge 0; $k--) {
                if ($stack[$k].Indent -lt $indent) { $scope = $stack[$k].Key; break }
            }

            $result += [pscustomobject]@{
                Source    = $Source
                Scope     = $scope
                Model     = $value
                LineIndex = $i
                Line      = $line
            }
            continue
        }

        # 入栈：形如 "key": {
        $open = [regex]::Match($line, '^(\s*)"([^"]+)":\s*\{\s*$')
        if ($open.Success) {
            [void]$stack.Add([pscustomobject]@{
                    Indent = $open.Groups[1].Value.Length
                    Key    = $open.Groups[2].Value
                })
            continue
        }

        # 出栈：整行只有 } 或 },
        if ($line -match '^\s*\},?\s*$') {
            if ($stack.Count -gt 0) { $stack.RemoveAt($stack.Count - 1) }
            continue
        }
    }

    return $result
}

function Get-AllBindings {
    $all = @()
    foreach ($f in $script:Files) {
        $all += Get-Bindings -Path $f.Path -Source $f.Name
    }
    return $all
}

function Show-Bindings {
    $all = Get-AllBindings
    if (-not $all) { Write-Host "没读到任何绑定，检查配置文件是否存在。" -ForegroundColor Yellow; return }

    Write-Host ""
    Write-Host "  层           角色 / 分类            当前模型" -ForegroundColor Cyan
    Write-Host "  ------------ ----------------------- ------------------------------------"
    foreach ($b in $all) {
        $color = if ($b.Source -eq "OpenCode") { "White" } else { "Gray" }
        Write-Host ("  {0,-12} {1,-23} {2}" -f $b.Source, $b.Scope, $b.Model) -ForegroundColor $color
    }
    Write-Host ""
}

# ---------------------------------------------------------------
# 写：只替换目标行，保留缩进与行尾逗号
# ---------------------------------------------------------------
function Set-Binding {
    param([string]$SourceName, [string]$ScopeName, [string]$NewModel)

    $file = $script:Files | Where-Object { $_.Name -eq $SourceName }
    if (-not $file) { throw "未知的层：$SourceName" }
    if (-not (Test-Path $file.Path)) { throw "配置不存在：$($file.Path)" }

    $all = Get-Bindings -Path $file.Path -Source $SourceName
    $target = $all | Where-Object { $_.Scope -eq $ScopeName } | Select-Object -First 1
    if (-not $target) { throw "在 $SourceName 里找不到角色：$ScopeName" }

    $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
    Copy-Item $file.Path "$($file.Path).bak-$stamp" -Force

    $lines = Get-Content $file.Path -Encoding UTF8
    $old = $target.Line
    $new = [regex]::Replace($old, '^(\s*"model":\s*")[^"]*(".*)$', "`${1}$NewModel`${2}")
    $lines[$target.LineIndex] = $new

    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllLines($file.Path, $lines, $utf8)

    # 回读校验
    $verify = Get-Bindings -Path $file.Path -Source $SourceName |
        Where-Object { $_.Scope -eq $ScopeName } | Select-Object -First 1

    if ($verify.Model -ne $NewModel) {
        Copy-Item "$($file.Path).bak-$stamp" $file.Path -Force
        throw "写入后校验失败，已回滚。"
    }

    Write-Host ""
    Write-Host ("  [OK] {0} / {1}" -f $SourceName, $ScopeName) -ForegroundColor Green
    Write-Host ("       {0}  ->  {1}" -f $target.Model, $NewModel) -ForegroundColor DarkGray
    Write-Host ("       备份：{0}.bak-{1}" -f (Split-Path $file.Path -Leaf), $stamp) -ForegroundColor DarkGray
}

function Show-Menu {
    Clear-Host
    Write-Host ""
    Write-Host "  ===== 飞哨 GEO · 模型管理 =====" -ForegroundColor Cyan
    Show-Bindings
    Write-Host "  1  改默认中枢（主会话模型）" -ForegroundColor White
    Write-Host "  2  改某个角色 / 分类的模型"
    Write-Host "  3  查中转站有哪些模型可用"
    Write-Host "  4  只看绑定（刷新）"
    Write-Host "  0  退出"
    Write-Host ""
}

function Read-Role {
    $all = Get-AllBindings
    $i = 1
    $map = @{}
    foreach ($b in $all) {
        Write-Host ("   {0,2}  [{1}] {2}" -f $i, $b.Source, $b.Scope)
        $map["$i"] = $b
        $i++
    }
    Write-Host ""
    $pick = Read-Host "  输入编号（回车取消）"
    if ([string]::IsNullOrWhiteSpace($pick)) { return $null }
    if (-not $map.ContainsKey($pick)) { Write-Host "  编号无效" -ForegroundColor Yellow; return $null }
    return $map[$pick]
}

# ---------------------------------------------------------------
# 入口
# ---------------------------------------------------------------
if ($Show) { Show-Bindings; exit 0 }

if ($Role -and $Model) {
    $all = Get-AllBindings
    $hit = $all | Where-Object { $_.Scope -eq $Role }
    if (-not $hit) { Write-Host "找不到角色：$Role" -ForegroundColor Red; exit 1 }
    Set-Binding -SourceName $hit[0].Source -ScopeName $hit[0].Scope -NewModel $Model
    exit 0
}

while ($true) {
    Show-Menu
    $choice = Read-Host "  选择"

    switch ($choice) {
        "1" {
            $cur = (Get-AllBindings | Where-Object { $_.Source -eq "OpenCode" -and $_.Scope -eq "(默认)" } | Select-Object -First 1).Model
            Write-Host ("  当前：{0}" -f $cur) -ForegroundColor DarkGray
            $m = Read-Host "  新模型（provider/模型ID，回车取消）"
            if (-not [string]::IsNullOrWhiteSpace($m)) {
                Set-Binding -SourceName "OpenCode" -ScopeName "(默认)" -NewModel $m.Trim()
            }
            Read-Host "  回车继续" | Out-Null
        }
        "2" {
            $b = Read-Role
            if ($b) {
                Write-Host ("  当前：{0}" -f $b.Model) -ForegroundColor DarkGray
                $m = Read-Host "  新模型（回车取消）"
                if (-not [string]::IsNullOrWhiteSpace($m)) {
                    Set-Binding -SourceName $b.Source -ScopeName $b.Scope -NewModel $m.Trim()
                }
            }
            Read-Host "  回车继续" | Out-Null
        }
        "3" {
            $listScript = Join-Path $PSScriptRoot "list-models.ps1"
            if (Test-Path $listScript) { & $listScript } else { Write-Host "  缺 list-models.ps1" -ForegroundColor Yellow }
            Read-Host "  回车继续" | Out-Null
        }
        "4" { continue }
        "0" { break }
        default { }
    }
    if ($choice -eq "0") { break }
}

Write-Host ""
Write-Host "  改完记得让 OpenCode 重新读配置：" -ForegroundColor Cyan
Write-Host "    opencode reload" -ForegroundColor White
Write-Host ""
