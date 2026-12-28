#Requires -Version 5.1
<#
.SYNOPSIS
    从工具无关的真相源生成各工具的 agent 定义。

.DESCRIPTION
    输入：
      ai-team/agents/registry.yaml   角色元数据（职责/权限/流转/门禁）
      ai-team/agents/prompts/*.md    每个角色的完整提示词（正文即 system prompt）
      ai-team/config/models.yaml     模型槽位与当前 profile

    输出（生成物，一律不要手改）：
      AGENTS.md                      项目规则入口，正文 = prompts/lead.md
      CLAUDE.md                      WorkBuddy/Claude Code 入口，正文 = prompts/lead.md
      .opencode/agents/<id>.md       OpenCode 原生 agent 定义
      .codex/agents/<id>.toml        Codex 原生子代理定义
      .claude/agents/<id>.md         Claude Code 原生 subagent 定义
      GEMINI.md                      指向 AGENTS.md 的薄壳
      .cursor/rules/agents.mdc       指向 AGENTS.md 的薄壳

    lead 的完整提示词就是项目规则本身：中枢直接面对用户，提示词必须自包含，
    不依赖"工具会不会自动加载 AGENTS.md"这种隐式行为。所以项目根两份入口
    也从 prompts/lead.md 生成，改一处全局同步。

    改角色/改模型/改提示词，只改三个输入文件，然后重跑本脚本。

.EXAMPLE
    pwsh -File ai-team/scripts/sync-agents.ps1
    pwsh -File ai-team/scripts/sync-agents.ps1 -Target opencode
    pwsh -File ai-team/scripts/sync-agents.ps1 -Show
#>
[CmdletBinding()]
param(
    [ValidateSet('all', 'rules', 'opencode', 'codex', 'claude', 'cursor', 'gemini')]
    [string]$Target = 'all',
    [switch]$Show
)

$ErrorActionPreference = 'Stop'

# ---------- 极简 YAML 读取：只解析本项目的 registry/models 结构 ----------
# 不引第三方库，PowerShell 5.1 / 7 都能跑。
function Read-SimpleYaml {
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) { throw "找不到输入文件：$Path" }
    $lines = Get-Content -LiteralPath $Path -Encoding UTF8

    $roles = New-Object System.Collections.ArrayList
    $profileName = $null
    $profiles = @{}
    $activeProfile = $null
    $currentRole = $null
    $section = ''
    $inOverrides = $false

    for ($i = 0; $i -lt $lines.Count; $i++) {
        $raw = $lines[$i]
        if ($raw -match '^\s*#') { continue }
        if ([string]::IsNullOrWhiteSpace($raw)) { continue }

        $indent = $raw.Length - $raw.TrimStart().Length
        $line = $raw.Trim()

        if ($indent -eq 0 -and $line -match '^active_profile:\s*(.+)$') {
            $activeProfile = $Matches[1].Trim().Trim('"')
            continue
        }
        if ($indent -eq 0 -and $line -match '^profiles:\s*$') { $section = 'profiles'; continue }
        if ($indent -eq 0 -and $line -match '^roles:\s*$') { $section = 'roles'; continue }
        if ($indent -eq 0 -and $line -notmatch '^  ') { $section = '' }

        if ($section -eq 'profiles') {
            if ($indent -eq 2 -and $line -match '^([\w-]+):\s*$') {
                $profileName = $Matches[1]
                $profiles[$profileName] = @{ slots = @{}; overrides = @{} }
                $inOverrides = $false
                continue
            }
            if ($indent -eq 4 -and $line -match '^(lead|reasoning|creative|fast):\s*(.+)$') {
                $profiles[$profileName].slots[$Matches[1]] = $Matches[2].Trim().Trim('"')
                continue
            }
            if ($indent -eq 4 -and $line -match '^overrides:\s*$') { $inOverrides = $true; continue }
            if ($indent -eq 6 -and $inOverrides -and $line -match '^([\w-]+):\s*(.+)$') {
                $profiles[$profileName].overrides[$Matches[1]] = $Matches[2].Trim().Trim('"')
                continue
            }
        }

        if ($section -eq 'roles') {
            if ($indent -eq 2 -and $line -match '^-\s*id:\s*(.+)$') {
                if ($currentRole) { [void]$roles.Add($currentRole) }
                $currentRole = @{ id = $Matches[1].Trim().Trim('"') }
                continue
            }
            if (-not $currentRole) { continue }
            if ($indent -eq 4 -and $line -match '^name:\s*(.+)$') {
                $currentRole.name = $Matches[1].Trim().Trim('"'); continue
            }
            if ($indent -eq 4 -and $line -match '^prompt:\s*(.+)$') {
                $currentRole.prompt = $Matches[1].Trim().Trim('"'); continue
            }
            if ($indent -eq 4 -and $line -match '^model_slot:\s*(.+)$') {
                $currentRole.slot = $Matches[1].Trim().Trim('"'); continue
            }
            if ($indent -eq 4 -and $line -match '^mode:\s*(.+)$') {
                $currentRole.mode = $Matches[1].Trim().Trim('"'); continue
            }
            if ($indent -eq 6 -and $line -match '^edit:\s*(.+)$') {
                $currentRole.edit = $Matches[1].Trim().Trim('"'); continue
            }
            if ($indent -eq 6 -and $line -match '^code:\s*(.+)$') {
                $currentRole.code = $Matches[1].Trim().Trim('"'); continue
            }
        }
    }
    if ($currentRole) { [void]$roles.Add($currentRole) }

    return [pscustomobject]@{
        Roles         = $roles
        ActiveProfile = $activeProfile
        Profiles      = $profiles
    }
}

function Resolve-Model {
    param($Registry, $Models, [string]$RoleId, [string]$Slot)
    $profile = $Models.Profiles[$Models.ActiveProfile]
    if (-not $profile) { throw "models.yaml 里找不到 active_profile：$($Models.ActiveProfile)" }
    if ($profile.overrides.ContainsKey($RoleId)) { return $profile.overrides[$RoleId] }
    if ($profile.slots.ContainsKey($Slot)) { return $profile.slots[$Slot] }
    throw "profile $($Models.ActiveProfile) 里找不到槽位 $Slot"
}

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$registry = Read-SimpleYaml -Path (Join-Path $root 'ai-team\agents\registry.yaml')
$models = Read-SimpleYaml -Path (Join-Path $root 'ai-team\config\models.yaml')

if ($Show) {
    Write-Host "`n  profile: $($models.ActiveProfile)`n"
    Write-Host ("  {0,-22} {1,-12} {2}" -f '角色', '槽位', '模型')
    Write-Host "  ------------------------------------------------------------"
    foreach ($r in $registry.Roles) {
        $m = Resolve-Model -Registry $registry -Models $models -RoleId $r.id -Slot $r.slot
        Write-Host ("  {0,-22} {1,-12} {2}" -f $r.id, $r.slot, $m)
    }
    exit 0
}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$generated = @()

function Write-Generated {
    param([string]$Path, [string]$Content)
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
    [System.IO.File]::WriteAllText($Path, $Content, $utf8NoBom)
    $script:generated += $Path
}

$codexDir = Join-Path $root '.codex\agents'
$codexMarker = '# Generated by ai-team/scripts/sync-agents.ps1 (codex)'
if ($Target -in 'all', 'codex') {
    $codexRoles = @($registry.Roles | Where-Object { $_.mode -eq 'subagent' })
    foreach ($r in $codexRoles) {
        $file = Join-Path $codexDir ($r.id + '.toml')
        if ((Test-Path -LiteralPath $file) -and
            (Get-Content -LiteralPath $file -Encoding UTF8 -TotalCount 1) -ne $codexMarker) {
            throw "同名 Codex 角色由用户维护，请先处理冲突：$file"
        }
    }
}

# ---------- 项目规则入口：AGENTS.md / CLAUDE.md ----------
# 正文直接取 lead 的完整提示词。lead 就是用户直接对话的中枢，
# 它的提示词必须包含全部项目规则，否则换工具/换加载机制就会"失忆"。
if ($Target -in 'all', 'rules', 'codex') {
    $leadPrompt = Join-Path $root 'ai-team\agents\prompts\lead.md'
    if (-not (Test-Path -LiteralPath $leadPrompt)) { throw "缺 lead 提示词：$leadPrompt" }
    $leadBody = (Get-Content -LiteralPath $leadPrompt -Raw -Encoding UTF8).Trim()

    $banner = @'
<!-- 本文件由 ai-team/scripts/sync-agents.ps1 从 ai-team/agents/prompts/lead.md 生成，不要手改。 -->
<!-- 改规则请改 prompts/lead.md 后重跑脚本；AGENTS.md 与 CLAUDE.md 内容始终一致。 -->

'@

    Write-Generated -Path (Join-Path $root 'AGENTS.md') -Content ($banner + $leadBody + "`n")
    Write-Generated -Path (Join-Path $root 'CLAUDE.md') -Content ($banner + $leadBody + "`n")
}

# ---------- Codex: .codex/agents/<id>.toml ----------
if ($Target -in 'all', 'codex') {
    $activeFiles = @()
    foreach ($r in $codexRoles) {
        $promptPath = Join-Path (Join-Path $root 'ai-team/agents') $r.prompt
        $body = (Get-Content -LiteralPath $promptPath -Raw -Encoding UTF8).Trim()
        $model = Resolve-Model -Registry $registry -Models $models -RoleId $r.id -Slot $r.slot
        $lines = @($codexMarker, ('name = ' + (ConvertTo-Json $r.id -Compress)),
            ('description = ' + (ConvertTo-Json $r.name -Compress)))
        if ($model -match '^openai/(.+)$') {
            $lines += 'model = ' + (ConvertTo-Json $Matches[1] -Compress)
        }
        if ($r.edit -eq 'deny') {
            $lines += 'sandbox_mode = "read-only"'
        }
        if ($r.code -eq 'deny') {
            $body += "`n`n本角色禁止修改业务代码。"
        }
        # 子 agent 成本护栏：Codex subagent 会继承父会话历史，首轮即 10~14 万 token。
        # 预算数值在 registry.yaml 的 dispatch_budget 段（真相源）；此处极简 YAML 解析器
        # 不读该段，故数值同步写死在这里，改预算时两处一起改。
        $body += "`n`n## 上下文预算（硬性）`n`n"
        $body += "- 本轮工具调用上限 25 次；到 20 次还没定位到关键代码，立即停下返回当前结论 + 卡在哪，不要继续钻。`n"
        $body += "- 你继承了父会话历史，不要重复复述背景；只处理本次增量任务。`n"
        $body += "- 产出只回传结论与证据路径，不要把中间探索日志塞进回复。`n"
        # JSON escapes line endings inside TOML, so use the same payload on every platform.
        $tomlBody = $body -replace '\r\n', [string][char]10
        $lines += 'developer_instructions = ' + (ConvertTo-Json $tomlBody -Compress)
        $file = Join-Path $codexDir ($r.id + '.toml')
        Write-Generated -Path $file -Content (($lines -join "`n") + "`n")
        $activeFiles += $file
    }
    # 仅清理已从注册表移除且带有本生成器标记的角色，保留用户自定义文件。
    foreach ($file in $(if (Test-Path -LiteralPath $codexDir) { Get-ChildItem -LiteralPath $codexDir -Filter '*.toml' -File })) {
        if ($file.FullName -notin $activeFiles -and
            (Get-Content -LiteralPath $file.FullName -Encoding UTF8 -TotalCount 1) -eq $codexMarker) {
            Remove-Item -LiteralPath $file.FullName
        }
    }
}

# ---------- OpenCode: .opencode/agents/<id>.md ----------
if ($Target -eq 'all' -or $Target -eq 'opencode') {
    foreach ($r in $registry.Roles) {
        $promptPath = Join-Path $root ('ai-team\agents\' + $r.prompt.Replace('/', '\'))
        if (-not (Test-Path -LiteralPath $promptPath)) { throw "缺提示词文件：$promptPath" }
        $body = (Get-Content -LiteralPath $promptPath -Raw -Encoding UTF8).Trim()
        $model = Resolve-Model -Registry $registry -Models $models -RoleId $r.id -Slot $r.slot

        $sb = New-Object System.Text.StringBuilder
        [void]$sb.AppendLine('---')
        [void]$sb.AppendLine("description: `"$($r.name)`"")
        [void]$sb.AppendLine("mode: $($r.mode)")
        [void]$sb.AppendLine("model: $model")
        [void]$sb.AppendLine('permissions:')
        [void]$sb.AppendLine("  - action: edit")
        [void]$sb.AppendLine("    resource: `"*`"")
        [void]$sb.AppendLine("    effect: $($r.edit)")
        if ($r.edit -eq 'allow' -and $r.code -eq 'deny') {
            [void]$sb.AppendLine("  - action: edit")
            [void]$sb.AppendLine("    resource: `"code/**`"")
            [void]$sb.AppendLine('    effect: deny')
        }
        [void]$sb.AppendLine('---')
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine($body)

        Write-Generated -Path (Join-Path $root ".opencode\agents\$($r.id).md") -Content $sb.ToString()
    }
}

# ---------- Claude Code: .claude/agents/<id>.md ----------
if ($Target -eq 'all' -or $Target -eq 'claude') {
    foreach ($r in $registry.Roles) {
        $promptPath = Join-Path $root ('ai-team\agents\' + $r.prompt.Replace('/', '\'))
        $body = (Get-Content -LiteralPath $promptPath -Raw -Encoding UTF8).Trim()
        $tools = if ($r.edit -eq 'deny') { 'Read, Grep, Glob' } else { 'Read, Write, Edit, Grep, Glob, Bash' }

        $sb = New-Object System.Text.StringBuilder
        [void]$sb.AppendLine('---')
        [void]$sb.AppendLine("name: $($r.id)")
        [void]$sb.AppendLine("description: `"$($r.name)`"")
        [void]$sb.AppendLine("tools: $tools")
        [void]$sb.AppendLine('model: inherit')
        [void]$sb.AppendLine('---')
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine($body)

        Write-Generated -Path (Join-Path $root ".claude\agents\$($r.id).md") -Content $sb.ToString()
    }
}

# ---------- 薄壳：Gemini CLI / Cursor 指向 AGENTS.md ----------
if ($Target -eq 'all' -or $Target -eq 'gemini') {
    Write-Generated -Path (Join-Path $root 'GEMINI.md') -Content @'
# Gemini CLI 入口

项目规则以仓库根目录的 `AGENTS.md` 为准。本文件只作为 Gemini CLI 的加载入口。
角色定义与提示词真相源见 `ai-team/agents/registry.yaml` 与 `ai-team/agents/prompts/`。

@AGENTS.md
'@
}
if ($Target -eq 'all' -or $Target -eq 'cursor') {
    Write-Generated -Path (Join-Path $root '.cursor\rules\agents.mdc') -Content @'
---
description: 飞哨 GEO 项目全局规则
globs: **
alwaysApply: true
---

项目规则以仓库根目录的 `AGENTS.md` 为准。本文件只作为 Cursor 的加载入口，不复制规则正文。
角色定义与提示词真相源见 `ai-team/agents/registry.yaml` 与 `ai-team/agents/prompts/`。

@AGENTS.md
'@
}

Write-Host "`n  已生成 $($generated.Count) 个文件（profile: $($models.ActiveProfile)）："
foreach ($f in $generated) { Write-Host "    $f" }
Write-Host "`n  这些是生成物，不要手改。改角色/模型/提示词请改真相源后重跑本脚本。`n"
