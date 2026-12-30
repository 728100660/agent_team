# 飞哨 GEO · 多 Agent 协作架构

这套架构的目标：**换工具、换模型、换项目都不用改机制**。角色、提示词、模型绑定、工具配置四者解耦，任何 vibe coding 工具都能搭起同一套 agents 体系；机制（工作中心仓）与项目产物（`project/` 仓）物理分开，多个项目各自调优不冲突。

---

## 一、这套架构怎么组织的

### 真相源（人手改）

| 文件 | 管什么 |
|---|---|
| `ai-team/agents/registry.yaml` | 8 个角色的职责、权限、输入输出契约、阶段流转、人工门禁、返工上限 |
| `ai-team/agents/prompts/*.md` | 每个角色的完整提示词，md 正文就是该角色的 system prompt |
| `ai-team/config/models.yaml` | 4 个逻辑模型槽位（lead / reasoning / creative / fast）与当前 profile |
| `ai-team/standards/development.md` | 开发规范完整版：命名、AI 反模式、后端/SQL/前端/安全/性能纪律 |
| `ai-team/standards/review.md` | 审查规范完整版：Google 六问、安全检查、测试审查、Merge Danger、问题分类 |
| `ai-team/standards/traceability.md` | 需求追溯规范：影响范围表 → 人工检查清单 → DONE 门禁 |
| `ai-team/standards/tool-adapters.md` | 工具适配规范：子 agent 是否继承上下文的实测事实表、换工具自检清单、成本模型 |
| `ai-team/templates/impact-scope.md` / `human-checklist.md` | 两张表的骨架；固定章节标题与列名是机器契约，不许改写 |

规范分两层，避免把几十节清单塞进每轮上下文（中转站没有 prompt 缓存）：
`standards/` 是完整真相源，提示词里只放高频铁律 + 指针，遇到具体判断时才读对应章节。
开发/审查/设计/冒烟角色把 standards 列为必读输入，quick-fix 按需查章节。规范来源为 Google Java Style、
Airbnb React/TS、Google Engineering Practices、OWASP Top 10 2025 与项目 `api-review` 技能，
已剔除本项目不用的 Python / SQLAlchemy 条目。

**特别说明 `prompts/lead.md`：它就是项目规则本身。** 用户直接对话的是 lead，所以它的提示词必须自包含全部规则（工作区地图、worktree、门禁、省钱、用户派活逻辑），不能依赖"工具会不会自动加载某个规则文件"。生成脚本把这份正文原样写入 `AGENTS.md` 与 `CLAUDE.md`，四处内容始终一致。改中枢规则只改这一个文件。

### 生成物（脚本产出，永远别手改）

| 文件 | 给谁用 |
|---|---|
| `AGENTS.md` | 所有工具的事实标准入口（OpenCode / Cursor / Cline / Windsurf / Codex / Copilot 都读） |
| `CLAUDE.md` | Claude Code / WorkBuddy 入口，内容与 AGENTS.md 等价 |
| `.opencode/agents/*.md` | OpenCode 原生 agent 定义（frontmatter + 提示词正文） |
| `.claude/agents/*.md` | Claude Code 原生 subagent 定义 |
| `.codex/agents/*.toml` | Codex 的 7 个项目级子代理，主会话使用根目录 `AGENTS.md` |
| `GEMINI.md` / `.cursor/rules/agents.mdc` | 薄壳，只指向 AGENTS.md，不复制规则正文 |

生成命令：

```
pwsh -File ai-team/scripts/sync-agents.ps1
```

改任何行为 → 改真相源 → 重跑生成。**不要在生成物里直接改**，下次重跑会被覆盖。

### 两个 git 仓库：机制与实例分开

```
D:/data/code/chitong_open_code/        ← 工作中心仓（机制）
├── ai-team/          registry / prompts / standards / scripts / templates
├── AGENTS.md / CLAUDE.md / GEMINI.md  生成物
├── .opencode/ .claude/ .codex/ .cursor/
└── .gitignore / README.md

project/                              ← 项目产物仓（独立 git，实例）
├── knowledge/        中央知识库
├── tasks/            任务卡 + index.md
├── docs/             项目文档
├── memory/           工作记忆（.workbuddy/memory 是它的目录联接）
└── *.md              业务素材

code/<repo>/                          ← 三个业务仓库，各自独立 git
worktrees/<repo>/<任务名>/            ← 各任务 worktree，各自独立 git
```

| 改动性质 | 提交到 |
|---|---|
| agent 怎么干活：门禁、审查规范、追溯规则、提示词、脚本 | 工作中心仓 |
| 这个项目是什么：知识库、任务卡、docs、工作记忆、业务素材 | `project/` 仓 |
| 业务代码 | `code/<repo>/` 各自 |

**铁律：不在 `project/` 里改机制，也不在工作中心仓里留产物。** 两个项目都调优机制时改工作中心仓，走正常 pull/merge；项目特有的信息各写各的 `project/`，不会撞车。换项目 = 换 `project/` + `code/`，机制层一行不动。

**worktree 规则的作用域 = `project/code-dirs.md`（受管代码目录清单）**。表里登记的仓库不论在哪个盘、哪个父目录都套 worktree 规则：主目录任何分支只读，改动只在 `<worktree 根目录>/<任务名>` 的 `ai/<任务名>` 分支里做。用户指定或更换代码目录时必须同步登记清单（并写进 `project/memory/MEMORY.md`），只记路径不算完成；未登记的仓库不承接写代码任务。仓库自带 `AGENTS.md` 与本规则冲突时以清单规则为准。

### 中央知识库 `project/knowledge/`（人工维护资产）

六份文档，是项目级认知地图，**不是**真相源、也**不是**生成物——它是从代码和现有文档提炼出来的人工维护资产：

| 文档 | 回答什么 |
|---|---|
| `INDEX.md` | 全局入口，一页纸，含角色导航表 |
| `architecture.md` | 模块划分、请求流转、代码该放哪 |
| `features.md` | 功能 → Controller / 页面 / 表的映射（按业务域） |
| `tech-stack.md` | 三端依赖、构建命令、路由表 |
| `ui-design.md` | 设计 token、组件库、视觉偏差记录 |
| `database.md` | 核心表、租户隔离、DDL 索引 |

**接入方式**：`reviewer` 开工必读（审查需项目级基准）；`design` 开工必读，按设计类型读对应文档（不读就设计会出现重复造轮子、第二套视觉语言、开发实现不了的方案）；`backend-dev` / `frontend-dev` 按需查（找不到现成实现时）；`quick-fix` / `smoke-tester` 不读。具体触发条件写在各自 `prompts/*.md`，角色导航表在 `INDEX.md` 第四节。

**与 `standards/` 的分工**：knowledge 回答"这是什么、为什么这么组织"，standards 回答"必须怎么做"。两者不混；各仓库 `AGENTS.md` 的业务硬约束由工具实时加载，优先级最高。

**维护纪律与触发链**：业务 session 与 `lead` 一律只读本库；唯一可写的是交付后的 `KNOWLEDGE_SYNC` 条件阶段（`SMOKE_TEST` PASS 之后、`READY_TO_MERGE` 之前）。`lead` 必须按 `registry.yaml` 的 `knowledge_sync.triggers` 做一次影响判定并把结论写进 `00-status.md`：命中才派 `knowledge-maintainer` 串行回写，未命中也要写明"无影响 + 理由"，**判定动作本身不可跳过**。多任务交付串行排队，避免多 worktree 并发写冲突。每条结论带 `文件路径:行号`，代码变了以代码为准并报告差异。判定表与触发链同时写在 `project/knowledge/INDEX.md` 第六节（agent 会读的地方）。

### 变更编年史 `project/PROJECT_HISTORY.md`（轻量演进记录）

知识库回答"现在是什么"，编年史回答"怎么一步步改过来的"。骨架见 `ai-team/templates/project-history.md`。

- `lead` 唯一写入，每个任务进入 `READY_TO_MERGE` 时**只追加一行**：日期 / 任务 ID / 变更摘要 / 决策理由（尤其推翻了什么旧方案）/ 证据路径
- 用户确认的关键决策即便未走完整流水线也记一条（`DECISION-<日期>-<短名>`）
- **只追加、不改写旧条目**，来源只取 `00-status.md` 与已知决策，不做全仓 diff
- 不新增角色、不新增门禁阶段；与 `tasks/index.md` 同源同步（index 记当前阶段，编年史记已交付内容）

### 需求追溯链：影响范围 → 人工检查清单

改一份共享数据，看起来是单文件小改，实际可能波及三个页面。所以流程里有一条强制追溯链：

| 产物 | 阶段 / owner | 落点 | 谁确认 |
|---|---|---|---|
| 影响范围表 | `UI_DESIGN` / `design` | `01-requirements-and-design.md` 固定章节 `## 影响范围表` | 借「产品设计确认」人工门禁一起拍板 |
| 自动化用例 | `SMOKE_TEST` / `smoke-tester` | `06-acceptance-report.md` 固定章节 `## 自动化用例` | 留证据路径，供 `[核证据]` 项核对 |
| 验收前准备 | `SMOKE_TEST` / `smoke-tester` | `06-acceptance-report.md` 固定章节 `## 验收前准备` | 给 `[实操]` 项备好账号与数据 |
| 人工检查清单 | `SMOKE_TEST` / `smoke-tester` | `06-acceptance-report.md` 固定章节 `## 人工检查清单` | 人工逐条勾，是授权 `DONE` 的前置 |

- 一行 = 一个用户可感知**功能点**（`A`/`B`/`C`…），不是一行 = 一个文件。
  起点查 `project/knowledge/features.md`；改到共享数据 / 公共组件 / 公共接口必须 `rg -n` 反查所有引用点。
- 清单是「人做判断」的清单，**不要求人亲手复现**。操作列必须以 `[实操]` 或 `[核证据]` 开头：
  - `[实操]` —— 人点几下能做完，前置写进「验收前准备」，禁止「模拟 / 投递 / 重放 / 造数」这类动词。
  - `[核证据]` —— 人只核对证据，预期带 `.png` / `.log` 等路径，自动化区必须有同编号用例。
  校验脚本会拦下缺标记、动作词、缺证据路径、缺对应用例的条目。
- 清单从影响范围表**派生**：`#` = 功能点字母 + 序号（`A1`/`B1`/`C1`…），每个功能点至少一条；
  `预期` 必须可观察、含边界条件；`检查状态` 只有 `待检查` / `通过` / `不通过`，
  **只有人能改**（`smoke-tester` 一律填「待检查」）。
- 不新增角色、不新增阶段、不新增 `07` 号产物；`fast_lane` 下由 `quick-fix` 只补写 `01` 的这一节。

两条硬规则（写进 `registry.yaml` 的 `traceability` 与 `hard_gates`）：

1. **影响功能点数 > 1 → 禁止 `fast_lane`**。`lead` 派活前先数功能点，结论写进 `00-status.md`。
2. **人工检查清单全部「通过」才允许授权 `DONE`**。授权前跑：

```powershell
pwsh -File ai-team/scripts/validate-traceability.ps1 -RunDir <worktree>/docs/agents/task1/runs/<slug> -ForDone
```

脚本校验章节存在、编号一一对应、无漏测 / 孤儿项、预期措辞、状态合法性，输出 `PASS/FAIL` + 逐条理由，
`lead` 不解释结论。不带 `-ForDone` 时只校验覆盖与措辞，用于 `SMOKE_TEST` 交付自检。
完整规则见 `ai-team/standards/traceability.md`，骨架在 `ai-team/templates/`。

### 关键设计：模型与角色解耦

角色不写死模型，只绑定逻辑槽位：

```
lead       中枢调度，要沟通好、指令稳
reasoning  开发/审查，要严谨、代码强
creative   设计/知识库，要发散、表达好
fast       快速修复/冒烟，要快、便宜
```

换模型只改 `ai-team/config/models.yaml` 的 `active_profile` 或某个槽位，然后重跑 `sync-agents.ps1`。角色定义和提示词一个字都不用动。

### 铁律

- 中枢永远不改代码，无论多小。小改动派 `quick-fix`，大改动派完整流水线。
- 审查/测试结论是结构化的（PASS/FAIL + P0/P1 + 触发路径），脚本校验，中枢不解释结论。
- 默认终点 `READY_TO_MERGE`，`DONE` 只在用户明确授权后由人工提交合并。
- 交付时必做知识库影响判定并留痕；`project/knowledge/` 只有 `KNOWLEDGE_SYNC` 维护任务可写。
- UI 设计与架构阶段后必须有用户原话确认，沉默不构成确认；`UI_DESIGN` 确认时 `01` 影响范围表一起拍板。
- 方案涉及数据库修改 → `ARCHITECTURE` 确认后**单独向你汇报变更清单并取明确同意**才准开发；lead 自己认可不算，且禁止走快速通道。
- 影响功能点数 > 1 禁止 `fast_lane`；人工检查清单全部「通过」才允许授权 `DONE`，状态只能由人改。
- 机制进根仓、产物进 `project/` 仓；每次改完立即提交对应仓库，`project/`、`code/` 与 `worktrees/` 永不进入根仓。
- 子 agent 并发数恒为 1（前后端也不并发）；lead 自主按 `flow` 推进，只在硬门禁处取用户确认；不一轮派完整流水线（质量门禁，非省钱）。
- 换工具先实测子 agent 行为（见 `tool-adapters.md` 第四节），不套用 Codex 结论。
- 同一阶段返工最多 2 轮，超限转人工。

---

## 二、新电脑部署步骤

### 前置依赖

1. **Git**（工作中心仓与三个业务仓库要能 clone）
2. **PowerShell 7**（生成脚本要 5.1+，推荐 7）：
   - Windows：`winget install Microsoft.PowerShell`
   - macOS：`brew install powershell/tap/powershell`
   - Linux：见微软官方文档
3. **一个 vibe coding 工具**：OpenCode / Claude Code / Cursor / Cline / Windsurf / Gemini CLI 任选
4. **模型 API 凭据**：按你用的工具配（见第五节）

### 步骤 1：放置仓库

```
D:\data\code\chitong_open_code\        ← 工作中心仓（机制）
├── project\                           ← 项目产物仓（独立 git）
├── code\
│   ├── geo-java\                      ← 独立 git 仓库，dev 分支
│   ├── geo-vue\                       ← 独立 git 仓库，dev 分支
│   └── geo-miniapp\                   ← 独立 git 仓库，dev 分支
└── worktrees\
```

**只需要 clone 工作中心仓**（唯一有远程的机制仓）。`project/` 是本地产物仓，不 clone——在新电脑上自己 init 起一个空仓，知识库、任务卡、docs、工作记忆从零积累；要连旧产物一起搬就直接拷目录，那是拷贝不是 clone。

```powershell
git clone <工作中心仓远程地址> D:\data\code\chitong_open_code
cd D:\data\code\chitong_open_code
mkdir project
cd project
git init
cd ..
New-Item -ItemType Junction -Path .workbuddy\memory -Target project\memory
```

`code/` 下三个业务仓库各自从它们的远程 clone 到对应目录，`worktrees/` 由派活脚本自建。
根目录 `.gitignore` 已排除 `project/`、`code/`、`worktrees/`、`.workbuddy/`。
根目录 `git status` 只看机制变更；`cd project && git status` 看知识库、任务卡、docs、工作记忆的变更。

若整个目录直接拷过来且根目录丢了 `.git`：根目录 `git init` 后用 `commit-workcenter.ps1` 做基线提交，
`project/` 里已有的 `.git` 保留即可，最后重建目录联接。

### 步骤 2：确认真相源完整

```
ls ai-team/agents/registry.yaml
ls ai-team/agents/prompts/          # 应有 8 个 md
ls ai-team/config/models.yaml
ls ai-team/standards/               # 应有 3 个 md：development / review / traceability
ls ai-team/scripts/validate-traceability.ps1
```

少文件就从备份恢复，别用生成物反推。

### 步骤 3：生成各工具配置

```
pwsh -File ai-team/scripts/sync-agents.ps1
```

先看当前模型绑定对不对：

```
pwsh -File ai-team/scripts/sync-agents.ps1 -Show
```

只想生成某个工具的配置：

```
pwsh -File ai-team/scripts/sync-agents.ps1 -Target opencode
```

### 步骤 4：接你的工具

按你用的工具选一个：

**OpenCode**
- 全局配置放 `~/.config/opencode/opencode.jsonc`，里面要有 `providers` 和顶层 `"model"`、`"default_agent": "lead"`
- 项目级 agent 定义已生成在 `.opencode/agents/`，自动发现
- 规则读项目根 `AGENTS.md`

**Claude Code / WorkBuddy**
- subagent 定义已生成在 `.claude/agents/`，自动发现
- 规则读 `CLAUDE.md`

**Codex**

在 Codex 中打开并信任容器根目录 `D:\data\code\chitong_open_code`。更新角色后执行 `pwsh -File ai-team/scripts/sync-agents.ps1 -Target codex`，在这个目录新开会话。可用“请派 reviewer 只读检查这次修改”验证派发。

主会话使用 Codex 中选定的模型。子代理从当前 profile 读取槽位与角色覆盖值，`openai/` 条目使用其后的模型 ID，其他供应商的条目继承主会话模型。设计和审查角色声明只读并将报告返回中枢落盘；其余角色按各自提示词限制写入范围。

**Cursor**
- 读 `.cursor/rules/agents.mdc`（薄壳）和 `AGENTS.md`

**Gemini CLI**
- 读 `GEMINI.md`（薄壳）和 `AGENTS.md`

**其他工具（Cline / Windsurf / Copilot / Aider …）**
- 都认 `AGENTS.md`，直接开工即可
- 若工具支持原生 subagent 但格式不同，照 `registry.yaml` 的字段手工建等价定义，正文取 `prompts/<id>.md`

### 步骤 5：配模型

编辑 `ai-team/config/models.yaml`，选一个 profile 或新建：

```yaml
active_profile: my-models

profiles:
  my-models:
    lead: <provider>/<model-id>
    reasoning: <provider>/<model-id>
    creative: <provider>/<model-id>
    fast: <provider>/<model-id>
    overrides:
      reviewer: <provider>/<model-id>
```

然后重跑生成脚本。provider 名要和工具的 `providers` 配置一致。

### 步骤 6：验证

```
# 1. 生成物齐全
ls .opencode/agents/          # 8 个 md
ls .claude/agents/            # 8 个 md

# 2. 模型绑定正确
pwsh -File ai-team/scripts/sync-agents.ps1 -Show

# 3. 两个工作中心仓库各自健康
git status --short                  # 根仓：只看机制
git -C project status --short       # project 仓：知识库 / 任务卡 / docs / 记忆

# 4. 三个业务仓库 git 健康
git -C code/geo-java rev-parse --short HEAD
git -C code/geo-vue rev-parse --short HEAD
git -C code/geo-miniapp rev-parse --short HEAD

# 5. 工具能发现 agent
# OpenCode: 会话里 @lead 或让主会话派一个 reviewer
# Claude Code: /agents 看列表
```

---

## 三、日常改什么

| 想改的事 | 改哪里 |
|---|---|
| 加角色 / 改职责 | `ai-team/agents/registry.yaml` + 新增 `prompts/<id>.md` |
| 改某角色的提示词 | `ai-team/agents/prompts/<id>.md` |
| 换模型 | `ai-team/config/models.yaml` |
| 改阶段流转 | `registry.yaml` 的 `flow` 段 |
| 改知识库回写的触发条件 | `registry.yaml` 的 `knowledge_sync.triggers` 段 + `project/knowledge/INDEX.md` 第六节 |
| 改人工门禁 | `registry.yaml` 的 `hard_gates` 段 |
| 改知识库 / 任务卡 / docs / 工作记忆 | `project/` 下的对应目录，提交到 project 仓（不碰机制层） |
| 提交工作中心改动 | `ai-team/scripts/commit-workcenter.ps1`（白名单，禁止 `git add -A`） |
| 改影响范围 / 检查清单规则 | `ai-team/standards/traceability.md` + `ai-team/templates/` + `registry.yaml` 的 `traceability` 段 |
| 校验追溯链 / DONE 门禁 | `ai-team/scripts/validate-traceability.ps1` |
| 加新的 worktree | `ai-team/scripts/new-worktree.ps1` |

改完都重跑 `sync-agents.ps1`。

---

## 四、新工具接入（自举）

任何支持自定义 agent 的 vibe coding 工具都能接入，步骤：

1. 让工具读 `AGENTS.md`（几乎所有工具自动读）
2. 若工具支持原生 subagent 定义：读 `registry.yaml` 拿字段，读 `prompts/<id>.md` 拿正文，建等价定义
3. 不支持原生 subagent 也没关系：AGENTS.md 里已写明全部铁律，工具照样能按流程工作，只是没有角色隔离
4. **实测子 agent 行为**：发一条极短任务派只读子 agent，读会话日志里它的首轮 input token（方法见
   `ai-team/standards/tool-adapters.md` 第四节）。远大于任务描述说明继承父上下文 → 按 A 级派活
   （只写增量、默认串行、交代调用预算）；同量级 → 按 B 级（描述自包含）。把结论回填事实表

真相源不用为新工具改，但**工具行为事实表必须回填**——"子 agent 干不干净"是工具决定的，不是流程能保证的。

---

## 五、常见问题

**Q：两个 git 仓库各显示什么？**
根目录 `git status` 只显示机制改动（规则、提示词、脚本、生成物）。
`cd project && git status` 显示项目产物改动（知识库、任务卡、docs、记忆、业务素材）。
`code/` 与 `worktrees/` 都已被排除；逐阶段证据 `00-status.md` 在 worktree 内，两个仓都看不到，
看 `project/tasks/index.md` 的阶段摘要。

**Q：lead 改了东西，我怎么知道改了什么？**
在对应仓里 `git log` / `git show <id>`。机制改动由白名单脚本提交，
产物改动进 `project/` 仓，message 都带任务 ID 与阶段。如果发现没提交，说明流程没走完。

**Q：改了提示词但工具没反应？**
重跑 `sync-agents.ps1`。OpenCode 从 `.opencode/agents/` 读，Claude Code 监听 `.claude/agents/` 几秒内生效，保险起见重开会话。

**Q：模型 402 / balance 不足？**
改 `models.yaml` 的 `active_profile` 切到另一个通道，重跑生成。

**Q：能不能两个工具同时用？**
可以，生成物互相独立。`sync-agents.ps1` 默认全生成，也可 `-Target` 只生成一个。

**Q：geo-vue 有 18 万文件，agent 扫全库很慢/很贵？**
AGENTS.md 和每个提示词里都写了禁令：禁止全仓遍历，先 `rg` 定位再读片段，单次任务工具调用 ≤ 40 次。

**Q：worktree 在哪里？**
先查 `project/code-dirs.md`：表里登记了每个受管仓库的主目录、基线、worktree 根目录与分支约定。
老工作区里是 `worktrees/<repo>/<任务名>`；外部仓库是 `<worktree 根目录>/<任务名>`，分支统一 `ai/<任务名>`。
子 agent 只 commit，push 和合 dev 必须问用户。

**Q：用户指定了一个新的代码目录，要做什么？**
三步缺一不可：① 在 `project/code-dirs.md` 追加一行（主目录、基线、worktree 根目录、分支 `ai/<任务名>`、推送权限）；② 在 `project/memory/MEMORY.md` 记下该项目的代码工作目录与 worktree 规则；③ 在回复里复述登记结果。只记路径不登记清单 = 作用域没绑定，等于没有规则。

**Q：明明只改一个文件，为什么被要求走完整流水线？**
判断标准是**影响功能点数**，不是文件数。改一份共享模型列表是单文件，但会波及
「设置模型 / 快速开始 / 生成报告」三个页面。> 1 个功能点就禁止 `fast_lane`，
`lead` 派活前会把功能点数与通道结论写进 `00-status.md`。

**Q：冒烟测试都 PASS 了，为什么还不能标 DONE？**
`PASS` 是角色跑出来的结论，人工检查清单是另一回事：状态只能由人逐条勾成「通过」，
授权前还要跑 `validate-traceability.ps1 -ForDone`。两件事都过才算数。
