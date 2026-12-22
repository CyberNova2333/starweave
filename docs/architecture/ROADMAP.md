# ROADMAP —— Starweave · 星织 小步演进路线与验收状态（活文档）

> **文档状态**：活文档（最后更新：`2026-12-22`）  
> **状态取值限定**：仅允许使用 `待讨论` / `待确认` / `进行中` / `已验收` / `已调整`。  
> **执行纪律**：同一时刻最多仅有 1 个小步处于 `进行中`；每步开工前先图后码对齐，完工后汇报架构对齐与实跑结果并等待维护者验收。

---

## 一、全局里程碑总览

| 阶段 | 目标摘要 | 状态 | 关键交付与验收门禁 |
| :--- | :--- | :---: | :--- |
| **Step 0** | 环境勘察、5 张架构图确认、D1–D4 拍板、仓库改名克隆至个人系列与持久化活文档落盘 | `已验收` | 本机环境核实、GitHub 改名 `CyberNova2333/starweave` 并克隆、`AGENTS.md` / `NORTH_STAR.md` / `ARCHITECTURE.md` / `ROADMAP.md` / `ADR-0001` 与双语 AGPLv3 附加条款落盘 |
| **Step 1** | Day 0 仓库规范、本地离线护栏接电（含负向拦截实测）、`tools/check_all.py`（Tier 1~3 骨架）、`.github/workflows/ci.yml` 与最小无头测试框架 | `已验收` | 已完成双端推送、对齐标准 README 格式与 v1.0.0 规范，Tier 1~3 全绿与 6 项负向拦截通过 |
| **Step 2** | Layer 0 微内核与跨语言契约层（`EngineHost`、`PluginRegistry`、四类扩展原语、`contracts/*`）+ 内核与 ABI 单测 | `待确认` | **当前聚焦小步**（先图后码方案待确认）；`addons/starweave/engine/kernel/` + `contracts/` + 单测全绿 |
| **Step 3** | Layer 1 + Layer 2 零维度核心与服务 + 第三方插件适配器（先实测 Godot 4.8 兼容性）+ 契约一致性测试套与黄金夹具 | `待讨论` | `core.*` + `service.*` + `adapters/`（含 `fallback`）+ `verify_*_contract` 全绿 |
| **Step 4** | Layer 3 玩法模块（`modules/world_2d` 与 `modules/battle_ut`）+ 无头探索与战斗全链路探针 | `待讨论` | 探索组件、`WorldReturnSnapshot`、同步 FSM、多敌人、弹幕池与无头探针全绿 |
| **Step 5** | 最小中性沙盒 `samples/`（2 房间 + NPC 对话 + 存档点 + 1 场完整中性遭遇战 + 战后精确返图与读档还原）+ 下游接入与非程序协作指南 | `待讨论` | 中性沙盒可玩可测、Tier 1~3 全绿、下游挂载与策划/文案/美术协作文档齐备 |
| **Step 6+（远期）** | 首个原生 GDExtension 加速插件（Rust `gdext`，如 `battle_ut:bullet_solver`）与未来 3D 平行模块 `modules/world_3d` | `待讨论` | 同一套 Contract Conformance Suite 在 GDScript 与 Rust 实现上 100% 通过且可无缝 `fallback` |

---

## 二、当前及下一步细化验收清单

### Step 0：环境核查、架构对齐与持久化蓝图落盘（状态：`已验收`）

- [x] 本机环境核实：`Godot 4.8.stable.official.6b1d9928d`（Standard）、`Python 3.15.3`、`rustc/cargo 1.100.0`、`cmake 3.28.3`、`g++ 13.3.0` / `clang++ 18.1.3`
- [x] 5 张核心架构图讲解并获维护者确认
- [x] D1–D4 决策拍板并记录至 `docs/adr/ADR-0001-architecture-and-governance-baseline.md`
- [x] GitHub 仓库重命名为 `CyberNova2333/starweave` 并克隆至个人系列，配置本地 SSH 签名身份
- [x] 中英双语 AGPLv3 附加条款（v1.6.7-r4）、实施指南、`ASSETS_LICENSES.md` 与 `meta.json` 落盘
- [x] `AGENTS.md` / `CLAUDE.md` / `GEMINI.md` / `NORTH_STAR.md` / `ARCHITECTURE.md` / `ROADMAP.md` 落盘
- [x] 维护者已验收 Step 0 落盘文件，正式进入 Step 1 方案评审

---

### Step 1：Day 0 仓库规范、本地护栏接电与三层门禁骨架（状态：`已验收`）

> **设计确认与决策沉淀**：详见 `docs/adr/ADR-0002-day0-guardrails-and-tier2-headless-verification.md`。

- [x] **仓库标准元数据与基础文件**：
  - `.github/repo-standard.json`（CyberNova 仓库标准 v1：`repository: "CyberNova2333/starweave"`、`category: "framework"`、`license: "AGPL-3.0-only"`、双语 README 声明、`workflows.ci`）
  - 双语 `README.md` 与 `README.en.md`（已替换旧占位名称，同步项目定位、五层架构、许可说明与三层门禁命令）
  - `THIRD_PARTY_NOTICES.md`（与根目录 `ASSETS_LICENSES.md` 第三、四分区保持指向与对账一致）
  - `.repo-security-allowlist.json`（初始为空列表，Schema 限定仅允许 `tests/fixtures/` 精确 `sha256` + `reason`）
  - `.editorconfig`、`.gitattributes`、完善 `.gitignore`、`.gitmessage.txt`
  - 最小 `project.godot`（Godot 4.8 Standard + `gl_compatibility` 渲染器，不含业务脚本）
- [x] **一键接电与离线本地 Git Hooks（纯 Python 3 标准库）**：
  - `tools/setup_repo.py`：完成本机接电（`core.hooksPath = tools/repo_maintenance_hooks`、`commit.template = .gitmessage.txt`、`Python 3.15.3` / `Godot 4.8.stable` / SSH 签名自检）
  - `tools/repo_maintenance_hooks/{pre-commit,commit-msg,pre-push}`：复用 `tools/checks/` 共享规则，实现暂存区 blob 扫描、Conventional Commits 中文标题校验与待推送历史及白名单核验
  - **负向拦截实测**：在隔离 Git 沙盒完成 6 项真实阻断实测（`*.tscn.tmp` 脏文件、伪造密钥、五层越界依赖、非法提交标题、`pre-push` 历史泄露与白名单越权、Tier 2 孤立语法错误 `.gd`），测试后已自动清理临时目录
- [x] **统一三层门禁脚本 `tools/check_all.py`（纯 Python 3 标准库 + Godot 4.8 CLI）**：
  - **Tier 1（`--fast`）**：五大模块 `tools/checks/{security_hygiene,repo_governance,license_audit,arch_contracts,antipatterns}.py` 覆盖 28 条规则，含 8 条零豁免反模式黑名单
  - **Tier 2**：执行 `godot --headless --import --path .` + `tests/headless/verify_scripts.gd` 全量第一方 `.gd` 编译解析校验，严格捕获 `SCRIPT ERROR`、`Parse Error` 与资源加载失败
  - **Tier 3**：执行 `tests/tools/test_tier1_guards.py`（11 项 `unittest` 正反例）与零依赖 GDScript 测试运行器 `tests/headless/run_tests.gd`（含 `StarweaveTestCase` 与冒烟套件，8 项断言全绿）
- [x] **CI 工作流 `.github/workflows/ci.yml`**：
  - 仅依赖固定 40 位 SHA 的 `actions/checkout`（`persist-credentials: false`）与 `actions/setup-python`，官方 Releases 直下 Godot `4.8.stable` 并执行 SHA-256 + SHA-512 双哈希校验，顶层 `permissions: { contents: read }` + `concurrency` + 规范中文 Job 命名 + `timeout-minutes: 20`
- [x] 维护者已验收 Step 1（含按 `weftale` 规范重写双语 README 并升级 `GOV-003` 文件断链检查），正式进入 Step 2「先图后码」设计评审

---

### Step 2：Layer 0 微内核与跨语言契约层（当前聚焦项，状态：`待确认`）

> **开工前置门禁**：先向维护者呈现 Layer 0 目录映射、类图、生命周期序列图、四类扩展原语与 `contracts/*` ABI 接口契约，待确认关键取舍后再落盘 `addons/starweave/`。

- [ ] `addons/starweave/plugin.cfg` 与极简 `addons/starweave/plugin.gd`（`@tool extends EditorPlugin`）
- [ ] `addons/starweave/engine/contracts/`（纯 `ClassDB + Variant` 最小公分母 ABI，自包含零依赖 `kernel/`）
- [ ] `addons/starweave/engine/kernel/`（`EngineHost`、`PluginRegistry` 确定性 DAG 拓扑排序与失败逆序回滚、`Service` / `ImplSlot` / `PipelineSlot` / `EventBus`）
- [ ] `tests/unit/kernel/` 无头单测（DAG 环/缺依赖/可选依赖/`api_major`、启动回滚、`ImplSlot` `SINGLE` 回落与 `MULTI` 分派、`PipelineSlot` 短路、`EventBus` 只读载荷隔离）
- [ ] `python3 tools/check_all.py` 全量三层门禁全绿（含 `ARCH-001`~`004`、`LIC-002`、`ANTI-*`、Tier 2 与 Tier 3）

---

### Step 2–5 概要预告（细节在各自开工前逐项先图后码展开）

- **Step 2（Layer 0 微内核与契约）**：`addons/starweave/plugin.cfg`、`EngineHost`、`PluginRegistry`（Manifest 校验 + DAG 拓扑排序 + 失败逆序回滚）、`Service` / `ImplSlot`（`SINGLE` 含 `on_unload` 回落 + `MULTI`）/ `PipelineSlot` / `EventBus`、`contracts/*` 基础 DTO 与契约基类 + 全套内核与 ABI 单测。
- **Step 3（Layer 1–2 + 适配器 + 契约一致性测试套）**：`core.story`、`core.save`、`core.data`、`core.rpg`、`core.narrative`、`service.ui_input`、`service.audio`、`service.scene`、`service.camera`；实测 Godot 4.8 兼容性后接入 `dialogue_manager` / `phantom_camera` 适配器与内置 `fallback`；落地 `verify_*_contract` 一致性测试套与黄金夹具。
- **Step 4（Layer 3 玩法模块）**：`modules/world_2d`（组件化探索 + `WorldReturnSnapshot`）与 `modules/battle_ut`（同步 FSM、`BattleContext`、`soul_mode`/`attack_meter`/`bullet_solver`、多敌人、`BattleArena` 令牌 Tween、`BattleHurtBox`、弹幕池、`SafeTextTyper`）+ 无头探针测试。
- **Step 5（中性沙盒与协作指南）**：`samples/` 最小可玩中性闭环 + 下游游戏仓接入指南 + 策划/文案/美术原生编辑器协作指南。
