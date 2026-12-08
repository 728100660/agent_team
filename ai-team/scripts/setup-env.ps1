#Requires -Version 5.1
<#
.SYNOPSIS
    设置三家网关的 Key（用户级环境变量，不写入任何仓库文件）。

.DESCRIPTION
    Claude / Gemini 走 Sidrune，GPT 走 micuapi。
    已存在的值回车即保留，不用每次全部重填。

.EXAMPLE
    pwsh -File .\setup-env.ps1
    pwsh -File .\setup-env.ps1 -BaseUrl "https://www.micuapi.ai" -SkipClaude -SkipGemini
#>
[CmdletBinding()]
param(
    [string]$BaseUrl,
    [switch]$SkipClaude,
    [switch]$SkipGemini,
    [switch]$SkipGpt,
    [switch]$SkipKey
)

$ErrorActionPreference = "Stop"

function Set-UserEnv {
    param([string]$Name, [string]$Value)
    [Environment]::SetEnvironmentVariable($Name, $Value, "User")
    Set-Item -Path "Env:$Name" -Value $Value
    Write-Host ("  [ok] {0}" -f $Name) -ForegroundColor Green
}

function Read-SecretOrKeep {
    param([string]$Label, [string]$EnvName)
    $existing = [Environment]::GetEnvironmentVariable($EnvName, "User")
    $hint = if ($existing) { "回车保留现有（长度 $($existing.Length)）" } else { "必填" }
    Write-Host ("{0}（{1}）：" -f $Label, $hint) -ForegroundColor Cyan
    $secure = Read-Host -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { $v = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }

    if ([string]::IsNullOrWhiteSpace($v)) {
        if ($existing) { Write-Host "  保留原值" -ForegroundColor DarkGray; return }
        Write-Host "  未填写，跳过" -ForegroundColor Yellow; return
    }
    Set-UserEnv -Name $EnvName -Value $v
    Remove-Variable v -ErrorAction SilentlyContinue
}

Write-Host ""
Write-Host "=== 飞哨 GEO · 环境变量设置 ===" -ForegroundColor Cyan
Write-Host ""

# ---------- GPT 网关地址 ----------
if (-not $SkipGpt) {
    if (-not $BaseUrl) {
        $existingUrl = [Environment]::GetEnvironmentVariable("NEWAPI_BASE_URL", "User")
        $prompt = if ($existingUrl) { "GPT 网关地址（回车保留 $existingUrl）" } else { "GPT 网关地址，例如 https://api.example.com" }
        $BaseUrl = Read-Host $prompt
        if ([string]::IsNullOrWhiteSpace($BaseUrl)) { $BaseUrl = $existingUrl }
    }

    if (-not [string]::IsNullOrWhiteSpace($BaseUrl)) {
        $BaseUrl = $BaseUrl.TrimEnd("/")
        $nativeRoot = $BaseUrl -replace "/v1$", ""

        # OpenAI 兼容端点必须是 /v1，用户常忘了带，这里自动补齐
        if ($BaseUrl -notmatch "/v1$") {
            Write-Host ("  已自动补全 /v1：{0} -> {1}/v1" -f $BaseUrl, $BaseUrl) -ForegroundColor Yellow
            $BaseUrl = "$BaseUrl/v1"
        }
        Set-UserEnv -Name "NEWAPI_BASE_URL" -Value $BaseUrl
        Set-UserEnv -Name "NEWAPI_BASE_URL_NATIVE" -Value $nativeRoot
    }
}

# ---------- GPT Key ----------
if (-not $SkipKey -and -not $SkipGpt) {
    Write-Host ""
    Read-SecretOrKeep -Label "micuapi GPT Key" -EnvName "NEWAPI_API_KEY"
}

# ---------- Claude Key ----------
if (-not $SkipClaude) {
    Write-Host ""
    Read-SecretOrKeep -Label "Sidrune Claude Key" -EnvName "SIDRUNE_CLAUDE_KEY"
}

# ---------- Gemini Key ----------
if (-not $SkipGemini) {
    Write-Host ""
    Read-SecretOrKeep -Label "Sidrune Gemini Key" -EnvName "SIDRUNE_GEMINI_KEY"
}

Write-Host ""
Write-Host "完成。三个要点：" -ForegroundColor Green
Write-Host "  1. 新开的终端窗口才会继承变量" -ForegroundColor DarkGray
Write-Host "  2. 改完 Key 必须 opencode service restart，否则常驻服务还在用旧值" -ForegroundColor DarkGray
Write-Host "  3. 验证：pwsh -File .\list-models.ps1" -ForegroundColor DarkGray
Write-Host ""
