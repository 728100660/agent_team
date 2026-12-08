# 飞哨 GEO · 多模型团队：模型分工与调度规则

> 这份文件是给"人"看的。给 Agent 看的规则在各仓库的 `AGENTS.md` 里。

## 一、为什么这么分工

三个模型的性格差异是结构性的，不是版本问题：

| | 可沟通性 | 审美 | 严谨度 | Harness | 定位 |
|---|---|---|---|---|---|
| **Claude** | 好 | 最好 | 一般 | 最好 | 中枢：听需求、拆解、验收、汇报 |
| **GPT** | 差 | 差 | **最好** | 好 | 执行：后端、算法、查 BUG、审查 |
| **Gemini** | **最好** | 好 | 差（幻觉多） | 差 | 顾问：创意、方案、文案、交互 |

中枢这个位置要求最全面：对上听懂半截话，对下把需求翻译成可执行任务，还要能分辨 Gemini 的建议里哪些是真知、哪些是看错了。所以中枢必须是 Claude —— 不是因为它最聪明，而是因为它三项都在及格线以上，且 Harness 能真的把活推到底。

## 二、本机实际角色绑定

配置位置：`C:\Users\QC\.config\opencode\opencode.jsonc`

| 角色 | Agent | 模型 | 走哪个网关 | 权限 |
|---|---|---|---|---|
| 中枢 / 总指挥 | 主会话（默认） | `openai/gpt-6.2-astra`（**临时**，见下） | micuapi（GPT Key） | 全部 |
| 后端执行 | `backend` | `openai/gpt-6.2-astra` | micuapi（GPT Key） | 可写 |
| 代码审查 | `reviewer` | `openai/gpt-6.2-sol` | micuapi（GPT Key） | 只读 |
| 设计/文案顾问 | `design` | `google/gemini-4-neon` | Sidrune（Gemini Key） | 只读 |
| 方案独立出稿 | `consult` | `google/gemini-4-neon` | Sidrune（Gemini Key） | 只读 |

> **2026-12-03 状态：Sidrune 余额为 -0.48 USD，Claude 与 Gemini 全部返回 402。**
> 中枢已临时切到 `openai/gpt-6.2-astra` 保可用。充值后一条命令切回：
> ```powershell
> pwsh -File .\ai-team\scripts\model-manager.ps1 -Role default -Model "claude/claude-sonnet-5-5"
> ```
> 注意：Claude 和 Gemini 两把 Key 属于**同一个 Sidrune 账户**，一起停，也一起恢复。

### 双网关结构（2026-12-03 实测）

三家模型不在同一个中转站，所以 provider 的 `env` 字段各指向不同的 Key：

| provider | 网关 | 地址 | 环境变量 | 实测可用 |
|---|---|---|---|---|
| `claude` | Sidrune | `https://cn.sidrune.ai/v1` | `SIDRUNE_CLAUDE_KEY` | 18 个 Claude 模型 |
| `google` | Sidrune | `https://cn.sidrune.ai/v1` | `SIDRUNE_GEMINI_KEY` | 19 个 Gemini 模型 |
| `openai` | micuapi | `{env:NEWAPI_BASE_URL}` | `NEWAPI_API_KEY` | 9 个 GPT 模型 |

关键点：

1. **Sidrune 按分组发 Key**。Claude 的 Key 只能看到 Claude 模型，Gemini 的 Key 只能看到 Gemini 模型，不能混用。
2. **provider id 不能用 `anthropic`**。那是 OpenCode 内置保留 id，会绕开 `settings` 走它自己的账号，实测报 `insufficient balance`。必须用自定义 id（本项目用 `claude`），并在该 provider 下显式定义 `models`。
3. **成本很贵，必须省 token**。实测：Claude Opus 5.5 走 Sidrune 的倍率后，一次「列全仓库目录 + 读几个文件」的规划会话（33 次请求、23 万输入 token、无缓存）真实扣费约 **4.5 美元**。所以协议里禁止全仓遍历，只许 `rg` 定向定位。

## 二·补、链路自检

```powershell
pwsh -File .\ai-team\scripts\list-models.ps1
```

会依次查三个网关的真实模型列表，再把你 `opencode.jsonc` 里每个角色的 `provider/model` 拿去比对，逐条打 `[ok]` / `[无此模型]` / `[不可用]`。**换 Key、换网关、加模型之后都跑一次。**

## 三、派活的门槛（重要）

**不要所有活都派。** 派一次活的成本 = 写清任务 + 对方读懂 + 你读回改动 + 你重跑测试。活太小，沟通成本大于活本身。

**自己干（Claude）**
- 几十行的改动
- 修审查报出来的问题
- 要和页面来回对接口的功能
- 前端、视觉、动效、拆解、验收

**派给 GPT（`backend`）**
- 接口已经定死、和页面无关的独立模块
- 成块的后端业务、算法、数据处理、性能优化
- 操控浏览器 / 网页自动化

**问 Gemini（`consult` / `design`）**
- 大方案：架构怎么定、数据怎么存、下一步整体怎么改 —— 让 Gemini **独立**出一份，只给它原始需求和背景，**不给 Claude 自己的草稿**
- 界面文案和交互：Claude 先出一版，再请 Gemini 当顾问改一遍（只改几个字的不用）
- 创意、头脑风暴

**必过 GPT 审查（`reviewer`）**
- 每个合并请求上线前都过一遍
- 两级严重度：拦截级（算错钱、丢数据、越权、发错消息、发布事故，且能说出触发路径）/ 建议级
- **最多两轮**，两轮过不去就人工拍板，不许无限退
- 涉及钱、权限与登录、对外发消息、往外部系统写数据的文件，用 `gpt-6.2-astra` 深审；其余用 `gpt-6.2-sol`

## 四、审查退回后必须做的事

> 这条比审查本身更重要，否则同样的错会犯一百次。

纠正一次、审查退回一条，就在**同一个合并请求**里把这一类问题拦住：

1. 能机械判断的 → 写成检查（类型检查 / 守卫测试），报错信息写清该怎么改
2. 能改接口或目录让错写法写不出来的 → 改结构
3. 都做不到 → 才写进文字规则，并注明为什么做不成检查

加检查时，存量违规记成欠账，**只许减少，新代码一处不许有**。

## 五、Worktree 隔离

- 每个 Worker 一个独立 worktree，放在 `D:\data\code\chitong_open_code\worktrees\<repo>\<名字>`
- 两个 Worker 不能同时检出同一个分支
- worktree 不会带上主工作区未提交的修改 —— 开工前先处理
- 禁止 Worker 擅自提交、推送、合并；提交推送由中枢做

## 六、环境变量

Key 不写进任何仓库文件，全部走用户级环境变量。

```powershell
# GPT 网关
NEWAPI_BASE_URL       = https://www.micuapi.ai/v1
NEWAPI_API_KEY        = sk-xxxx

# Sidrune（Claude 与 Gemini 分属不同分组，各一把 Key）
SIDRUNE_CLAUDE_KEY    = sk-xxxx
SIDRUNE_GEMINI_KEY    = sk-xxxx
```

两条铁律：

1. **地址必须带 `/v1`**。不带时 New API / 网关会返回前端网页（状态码仍是 200），脚本会把 HTML 当 JSON 解析，表现为"0 个模型"且不报错。
2. **改完 Key 必须 `opencode service restart`**。常驻服务在启动时读取环境变量并缓存，不重启就会继续用旧值，甚至把 `{env:...}` 解析成空字符串。

设置脚本：`ai-team\scripts\setup-env.ps1`
查真实模型 ID：`ai-team\scripts\list-models.ps1`
开新工作区：`ai-team\scripts\new-worktree.ps1`

## 七、OMO 内置角色的模型绑定

配置位置：`C:\Users\QC\.omo\omo.jsonc`

上面第二节的四个 Agent 是 OpenCode 原生的，用 `@backend` / `@reviewer` / `@design` / `@consult` 手动点名调用。
OMO 装的是一套**自动调度**的角色，触发 `ultrawork` / `ulw` 时会自己分派。两者并存，不冲突。

| OMO 角色 | 干什么 | 绑定模型 |
|---|---|---|
| `hephaestus` | 执行者：成块后端、算法、数据处理 | GPT-6.2 Astra |
| `atlas` | 重活承载 | GPT-6.2 Astra |
| `momus` | 挑错、审查 | GPT-6.2 Sol |
| `sisyphus-junior` | 轻量执行 | GPT-6.2 Sol |
| `oracle` | 独立第二意见（出另一份方案） | Gemini 4 Neon |
| `metis` | 建议、方法论顾问 | Gemini 4 Neon |
| `librarian` | 资料检索（长上下文） | Gemini 4 Neon |
| `explore` | 代码库探索 | Gemini 4 Neon |
| `multimodal-looker` | 截图 / 图像理解 | Gemini 4 Neon |
| `prometheus` | 规划、前瞻 | Claude Opus 5.5 |

主会话本身（Sisyphus）不在这里配，它吃 `opencode.jsonc` 的顶层 `model`，也就是 Claude。

**category 绑定**（派活时按任务类型选分类，OMO 自动挑模型）：

| category | 用于 | 绑定模型 |
|---|---|---|
| `visual-engineering` | 视觉、前端、动效 | Gemini 4 Neon |
| `artistry` | 创意、文案、头脑风暴 | Gemini 4 Neon |
| `quick` | 小改动（要严谨，不要快而不准） | GPT-6.2 Sol |
| `unspecified-low` | 未分类的小活 | GPT-6.2 Sol |
| `unspecified-high` | 未分类的大活（回中枢） | Claude Opus 5.5 |

### 两个提醒

1. **安装器的默认值是坏的**。它会把所有角色写成 `opencode/gpt-5-nano`（OpenCode Zen 备用模型），本机没这个额度，全角色不可用。重装 OMO 后必须回来检查这个文件。
2. **暂不写 `reasoning` 档位**。中转站对 `reasoning` / `reasoning_effort` 的映射不一定支持，写上可能直接 400。确认支持后再加，加完要各跑一次真实请求验证。
