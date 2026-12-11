# 飞哨 GEO · AI 团队工作区

```
D:\data\code\chitong_open_code\        ← 工作中心仓：只放机制
├── ai-team\              团队配置真相源
│   ├── agents\           角色注册表 + 提示词
│   │   ├── registry.yaml   角色注册表（单一真相源）
│   │   └── prompts\        每个角色的完整提示词
│   ├── config\           模型分工与调度规则
│   ├── scripts\          PowerShell 工具
│   ├── standards\        工程规范
│   ├── templates\        追溯链两张表骨架
│   └── logs\             Worker 运行日志（不入库）
│
├── project\              项目产物仓：独立 git，只放实例
│   ├── knowledge\        中央知识库（只读基线 + 串行维护）
│   ├── tasks\            任务卡 + index.md 全局索引
│   ├── docs\             项目文档
│   ├── memory\           工作记忆（.workbuddy\memory 联接到这里）
│   └── *.md              业务素材
│
├── code\                 三个业务仓库（git，dev 分支）
│   ├── geo-java\         后端（Spring Boot + Maven）
│   ├── geo-vue\          前端（Next.js + TypeScript）
│   └── geo-miniapp\      小程序（Taro）
│
├── worktrees\            Agent 独立工作区（Git Worktree）
│
└── CLAUDE.md             工作区规则（生成物）
```

## 为什么 worktree 放在仓库外面

放在仓库内部会被误提交、也会被 `git status` 污染。放在同级目录，主仓库永远是干净的。

## 快速上手

```powershell
# 一次性：设置三个网关的 Key（只写用户环境变量，不落仓库）
pwsh -File .\ai-team\scripts\setup-env.ps1
opencode service restart

# 体检：查三个网关真实模型，并核对每个角色能否真的跑起来
pwsh -File .\ai-team\scripts\list-models.ps1
```

## 日常：就是聊天

三个界面，共用同一份配置（`~/.config/opencode`）和同一套子 Agent：

| 界面 | 怎么开 | 适合 |
|---|---|---|
| **Desktop** | 开始菜单搜 OpenCode | 推荐。图形界面、多标签、看 diff |
| **终端** | `cd` 到项目目录，敲 `opencode` | 习惯键盘、SSH |
| **网页** | `opencode pair` 生成一次性链接 | 手机、另一台电脑 |

打开后直接说话，不要敲命令。中枢会自己判断哪些活自己干、哪些派给 `backend` / `consult` / `reviewer` / `design`。

几个真实说法：

```
用户能查自己的积分流水，时间倒序，能看到每笔是消耗还是充值
```
```
这个接口为什么返回 500，查一下
```
```
积分这块我打算加个退款，你觉得要不要动表结构
```

想指定某个角色，在输入框里 @ 它，比如 `@consult 这个方案独立看一下，别顺着我说`。
子 Agent 在后台跑，你可以继续聊别的，它跑完会把结果送回来。

**规则从哪来**：`C:\Users\QC\.config\opencode\AGENTS.md`。这是全局指令，任何会话都会加载。改它等于改整套系统的行为。

## 什么时候才用脚本

只有一种情况：**要无人值守地批量跑**（比如晚上排三个任务）。日常不要用。

```powershell
# 开卡 + 开工作区（不动主仓库）
pwsh -File .\ai-team\scripts\new-task.ps1 -Repo geo-java -Title "积分流水查询" `
  -Goal "用户能查自己的积分流水，时间倒序" -Scope "geo 模块 + 前端页面" `
  -NoTouch "不改 CreditLedgerService 扣减逻辑，不动表结构" `
  -Accept "只能查自己的数据；门禁通过"

pwsh -File .\ai-team\scripts\run-task.ps1 -Stage plan    # 只出方案
pwsh -File .\ai-team\scripts\run-task.ps1 -Stage build   # 实现 + 门禁 + 审查
```

门禁也可以单独跑（中枢在聊天里会自己调它，你不用管）：

```powershell
pwsh -File .\ai-team\scripts\gate.ps1 -Path . -Mode quick     # 只拦新增问题
pwsh -File .\ai-team\scripts\gate.ps1 -Path . -Baseline       # 首次给老仓库记账
```

追溯链校验（`SMOKE_TEST` 交付自检 / 授权 `DONE` 前必跑，中枢会自己调）：

```powershell
pwsh -File .\ai-team\scripts\validate-traceability.ps1 -RunDir <worktree>\docs\agents\task1\runs\<slug>
pwsh -File .\ai-team\scripts\validate-traceability.ps1 -RunDir <worktree>\docs\agents\task1\runs\<slug> -ForDone
```

`01` 影响范围表与 `06` 的三个固定章节（`## 自动化用例` / `## 验收前准备` / `## 人工检查清单`）
规则见 `ai-team\standards\traceability.md`，骨架在 `ai-team\templates\`。
清单每条须标 `[实操]` 或 `[核证据]`；前者要有验收前准备，后者要有证据路径与同编号自动化用例。
检查状态只有人能改，`-ForDone` 会拦住任何「待检查 / 不通过」。

子 agent 派活（并发数恒为 1，无例外；预算规则见 `registry.yaml` 的 `dispatch_budget`）。
`lead` 自主按 `flow` 推进阶段，只在硬门禁处取用户原话确认，不要每阶段都回头问——本末倒置。
硬门禁有三道：`UI_DESIGN` 确认、`ARCHITECTURE` 确认、`DONE` 授权；**方案含数据库修改时额外增加一道**：
`ARCHITECTURE` 后单独汇报变更清单并取明确同意，lead 自己认可不算，且这类方案禁止走 fast_lane。
换工具时先按 `ai-team\standards\tool-adapters.md` 第四节实测子 agent
是否继承父上下文，再决定派活等级；Codex 的实测结论不能套用到别的工具。

工作中心提交（lead 每次改完就调，**禁止 `git add -A`**）：

```powershell
pwsh -File .\ai-team\scripts\commit-workcenter.ps1 -TaskId <id> -Stage <阶段> -Message "做了什么"
```

脚本只 add 白名单路径，发现暂存区含 `project/` / `code/` / `worktrees/` 会直接报错；
`git log` 里每条提交带任务 ID 与阶段。

**项目产物提交到 `project/` 自己的仓**（任务卡、知识库回写、docs 变更）：

```powershell
cd project
git add knowledge tasks docs memory
git commit -m "[任务ID/阶段] 做了什么"
```

两个仓变更历史互不污染：机制改动工作中心仓，实例改动 project 仓。

## 三个网关

| 用途 | 网关 | provider id | Key 环境变量 |
|---|---|---|---|
| Claude（中枢） | `https://cn.sidrune.ai/v1` | `claude` | `SIDRUNE_CLAUDE_KEY` |
| Gemini（顾问） | `https://cn.sidrune.ai/v1` | `google` | `SIDRUNE_GEMINI_KEY` |
| GPT（执行/审查） | `https://www.micuapi.ai/v1` | `openai` | `NEWAPI_API_KEY` |

三条铁律：

1. 地址必须带 `/v1`；不带时网关返回前端网页，脚本会解析出 0 个模型且不报错。
2. provider id 不能用 `anthropic`（OpenCode 保留 id，会走它自己的账号报 `insufficient balance`）。
3. 改 Key 后必须 `opencode service restart`，常驻服务只在启动时读环境变量。

## 关键配置文件位置

| 文件 | 作用 |
|---|---|
| `C:\Users\QC\.config\opencode\opencode.jsonc` | 全局：三个 Provider、中枢模型、角色化子 Agent |
| `geo-java\opencode.jsonc` | 项目：worktree 目录 |
| `geo-java\AGENTS.md` | 项目：工程规则（Agent 会读） |
| `ai-team\config\model-routing.md` | 人看：分工原则与派活门槛 |

## 三条硬约束

1. **Key 不进仓库** —— 只放用户环境变量
2. **Worker 不推代码** —— 提交、推送、合并都是中枢的活
3. **没过审查不进 CI** —— 拦截级问题一条都不放
