#Requires -Version 5.1
<#
.SYNOPSIS
    体检：列出各网关真实可用的模型 ID，并核对 opencode.jsonc 里配的角色能不能跑。

.DESCRIPTION
    本机是三网关：
      anthropic -> Sidrune（Claude Key）
      google    -> Sidrune（Gemini Key）
      openai    -> micuapi（GPT Key）

    配置里的 provider/model 只是标识，真正发给网关的是模型 ID。
    写错的表现：模型能出现在列表里，但一发消息就 404 或 503。

.EXAMPLE
    pwsh -File .\list-models.ps1
    pwsh -File .\list-models.ps1 -Filter "claude|gpt|gemini"
    pwsh -File .\list-models.ps1 -Raw
#>
[CmdletBinding()]
param(
    [string]$Filter = "",
    [switch]$Raw
)

$ErrorActionPreference = "Stop"

function Get-EnvAny {
    param([string]$Name)
    $v = [Environment]::GetEnvironmentVariable($Name, "Process")
    if (-not $v) { $v = [Environment]::GetEnvironmentVariable($Name, "User") }
    return $v
}

$gateways = @(
    @{
        Name    = "Sidrune · Claude"
        Provider = "anthropic"
        BaseUrl = "https://cn.sidrune.ai/v1"
        KeyVar  = "SIDRUNE_CLAUDE_KEY"
    },
    @{
        Name    = "Sidrune · Gemini"
        Provider = "google"
        BaseUrl = "https://cn.sidrune.ai/v1"
        KeyVar  = "SIDRUNE_GEMINI_KEY"
    },
    @{
        Name    = "micuapi · GPT"
        Provider = "openai"
        BaseUrl = (Get-EnvAny "NEWAPI_BASE_URL")
        KeyVar  = "NEWAPI_API_KEY"
    }
)

$available = @{}

foreach ($g in $gateways) {
    Write-Host ""
    Write-Host ("===== {0} =====" -f $g.Name) -ForegroundColor Cyan

    $key = Get-EnvAny $g.KeyVar
    if (-not $key) {
        Write-Host ("  未设置 {0}，跳过。先跑 setup-env.ps1。" -f $g.KeyVar) -ForegroundColor Red
        continue
    }
    if (-not $g.BaseUrl) {
        Write-Host "  NEWAPI_BASE_URL 未设置，跳过。" -ForegroundColor Red
        continue
    }

    $base = $g.BaseUrl.TrimEnd('/')
    if ($base -notmatch "/v1$") { $base = "$base/v1" }
    $url = "$base/models"
    Write-Host ("  GET {0}" -f $url) -ForegroundColor DarkGray

    try {
        $resp = Invoke-RestMethod -Uri $url -Method Get -TimeoutSec 30 -Headers @{
            "Authorization" = "Bearer $key"
            "Accept"        = "application/json"
        }
    }
    catch {
        Write-Host ("  请求失败：{0}" -f $_.Exception.Message) -ForegroundColor Red
        if ($_.Exception.Response) {
            try {
                $sr = New-Object System.IO.StreamReader($_.Exception.Response.GetResponseStream())
                Write-Host ("  body: " + $sr.ReadToEnd()) -ForegroundColor DarkGray
            }
            catch { }
        }
        continue
    }

    if ($resp -is [string] -and $resp -match "<!doctype html|<html") {
        Write-Host "  返回的是网页不是 JSON —— 地址少了 /v1。" -ForegroundColor Red
        continue
    }

    $ids = @()
    if ($resp.data) { $ids = $resp.data | ForEach-Object { $_.id } }
    elseif ($resp -is [array]) { $ids = $resp | ForEach-Object { $_.id } }
    elseif ($resp.models) { $ids = $resp.models | ForEach-Object { if ($_.id) { $_.id } else { $_ } } }
    $ids = $ids | Where-Object { $_ } | Sort-Object -Unique

    if ($Raw) { $ids | ForEach-Object { Write-Host "    $_" }; continue }

    if ($Filter) {
        $shown = $ids | Where-Object { $_ -match $Filter }
    }
    else {
        $shown = $ids
    }

    Write-Host ("  共 {0} 个模型" -f $ids.Count) -ForegroundColor Green
    $shown | ForEach-Object { Write-Host ("    " + $_) }

    $available[$g.Provider] = $ids
}

# ---------- 核对配置里的角色 ----------
$cfgPath = Join-Path $HOME ".config\opencode\opencode.jsonc"
if ((Test-Path $cfgPath) -and -not $Raw) {
    Write-Host ""
    Write-Host "===== 配置里的角色能否真正跑起来 =====" -ForegroundColor Cyan

    $text = Get-Content $cfgPath -Raw
    # 只看非注释行，避免把注释里的示例当成真实配置
    $live = ($text -split "`r?`n" | Where-Object { $_.TrimStart() -notmatch '^//' }) -join "`n"
    $live = $live -replace '(?m)//.*$', ''

    # 抓 "model": "provider/name"
    $roles = @()
    $defaultMatch = [regex]::Match($live, '^\s*"model"\s*:\s*"([^"/]+)/([^"]+)"', 'Multiline')
    if ($defaultMatch.Success) {
        $roles += [pscustomobject]@{ Role = "(默认/中枢)"; Provider = $defaultMatch.Groups[1].Value; Model = $defaultMatch.Groups[2].Value }
    }

    $agentBlocks = [regex]::Matches($live, '"([A-Za-z0-9_\-]+)"\s*:\s*\{[^{}]*?"model"\s*:\s*"([^"/]+)/([^"]+)"', 'Singleline')
    foreach ($m in $agentBlocks) {
        $roles += [pscustomobject]@{ Role = $m.Groups[1].Value; Provider = $m.Groups[2].Value; Model = $m.Groups[3].Value }
    }

    if (-not $roles) {
        Write-Host "  配置里没找到任何 model，检查文件格式。" -ForegroundColor Yellow
    }

    foreach ($r in $roles) {
        $set = $available[$r.Provider]
        if (-not $set) {
            Write-Host ("  [不可用]  {0,-14} {1}/{2}  (该网关没连通)" -f $r.Role, $r.Provider, $r.Model) -ForegroundColor Red
        }
        elseif ($set -contains $r.Model) {
            Write-Host ("  [ok]      {0,-14} {1}/{2}" -f $r.Role, $r.Provider, $r.Model) -ForegroundColor Green
        }
        else {
            Write-Host ("  [无此模型] {0,-14} {1}/{2}  <- 网关没这个 ID" -f $r.Role, $r.Provider, $r.Model) -ForegroundColor Red
        }
    }
}

Write-Host ""
