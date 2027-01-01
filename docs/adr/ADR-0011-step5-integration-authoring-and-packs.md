# ADR-0011 · Step 5 五步集成推进、默认入口、第一方创作套件与玩家包边界

2026-12-25 · 已采纳 · 维护者 CyberNova

> **生效范围**：本条确立 Step 5（L4 游戏集成、第一方与玩家内容创作、中性沙盒及独立文档站）的分步顺序与架构边界。L0、L2 与 L3 保持零改动；仅预批在 **Step 5D** 为 L1 `ContentRegistry` 增加 1 个只读字节查询接口（不引入场景或贴图依赖）。既有 [ADR-0004](ADR-0004-native-modules-and-extension-boundaries.md) 至 [ADR-0010](ADR-0010-step4b-bgm-snapshot-ownership.md) 全部继续有效。

## 背景

Step 0 至 Step 4 已全部通过独立复验并正式验收。进入 Step 5 后，交付范围同时涵盖官方默认装配入口、第一方原生创作体验、带开源素材的中性可玩沙盒、玩家数据包/资源包制作与缺包保护闭环，以及独立构建的 VitePress 文档站。为避免一次性引入过大变更面、重演独立编辑器或第二套运行时膨胀，需在动码前拍板分步粒度与各层职责边界。

## 决定与代价

1. **五段式均衡推进（Step 5A → 5B → 5C → 5D → 5E）。**
   - **Step 5A（官方默认装配入口）**：在 L4 `addons/starweave/runtime/` 交付 `RuntimeBootConfig`、`GameRuntime` 与预制 `game_runtime.tscn`，一次整批装配 L0–L3 默认能力并开放扩展点注入。
   - **Step 5B（第一方内容创作套件）**：在 L4 `addons/starweave/authoring/` 交付 4 个可选轻量场景组件（`RoomSettings`、`InteractableMarker2D`、`MapPortal2D`、`EncounterZone2D`）及全套强类型自定义 `Resource` 与 `ContentBundleResource`，单向编译至既有 L1 契约字典。施工按分批验证推进：先跑通「一件物品 + 一段对话 + 一项任务 + 一次遭遇」的最小 Inspector 编辑→单向编译→注入运行时闭环，再补齐其余已批准资源类型，避免先建未经实际验证的抽象基类或通用编辑框架。
   - **Step 5C（中性可玩沙盒）**：在 L4 `samples/sandbox/` 串联俯视村庄、横版洞穴、对话、任务、弹幕/对决双战斗、存读档、默认虚拟触控与后台恢复；先登记台账再引入受限开源像素图集、短音频与像素字体。
   - **Step 5D（玩家内容包闭环与视口协同 Dock）**：实施 L1 最小增量字节读取，交付受限房间纯 JSON Schema、`DataRoomBuilder`、无头 `PackExporter` 与 Godot 2D 视口协同型轻量工作台 Dock，并在沙盒通过完整连贯的玩家内容创作端到端验收（新房间 + 对话/条件/有限动作任务 + 授权自定义遭遇与统一结算 + 存读档恢复 + 覆盖顺序生效 + 缺 `datapack` 保护原档 + `resourcepack` 变更不阻断读档）。施工同样分批推进：先跑通无头数据导出、重启加载、实玩、存档恢复与缺包保护核心，再将已验证核心接入轻量 Dock。
   - **Step 5E（用户指南与独立 VitePress 文档站）**：补齐 `docs/guide/` 并搭建独立构建的 `docs-site/` 与独立文档 CI 工作流。
   - **代价**：增加小步验收切换次数；**收益**：每步范围聚焦，单步门禁与独立复审均可控。

2. **官方默认入口采用普通 `Node` + 预制 `.tscn` + 显式一次性 `boot(config = null)`，并严格守住长期职责与隔离边界。**
   - `GameRuntime` 严禁注册为 Autoload，严禁持有静态全局单例或全局服务定位器表；`tools/checks/arch_contracts.py`（`ARCH-001`）仅将 `addons/starweave/runtime/` 下已批准的三项公开入口（`game_runtime.gd`、`runtime_boot_config.gd`、`game_runtime.tscn`）划分至 `L4_RUNTIME` 并向同层 `L4_SAMPLES` / `L4_EDITOR` 开放，继续严格拦截 `runtime/` 非公开路径、编辑器内部实现、第三方边界及 L0–L3 反向依赖。
   - **多实例隔离边界**：每个 `GameRuntime` 拥有独立的运行状态与服务实例；默认本地存档使用当前游戏的统一目录（`user://saves`），保证普通单实例游戏具有稳定、可预测的持久化位置。需要持久化数据相互隔离时，由游戏为各实例显式指定独立且稳定的 `save_dir` 或存储后端（`save_storage_set`）；不引入随机存档目录、全局实例身份管理器或额外命名空间框架。
   - 规避 Godot 子节点 `_ready()` 先于父主场景执行的时序陷阱：默认 `@export var auto_boot_on_ready: bool = false`，推荐游戏主场景在 `_ready()` 内按需拼装 `RuntimeBootConfig` 并调用一次 `boot(config)`；纯默认零定制场景亦可勾选 `auto_boot_on_ready = true`（勿与手动 `boot()` 混用）。
   - **长期职责上限**：`GameRuntime` 长期仅负责接收启动配置、装配默认能力、锁定已批准扩展候选、建立必要依赖关系、暴露已装配模块的强类型只读引用及管理自身生命周期，不二次包装转发下层业务方法；后续严禁将 5B 内容编译、5C 游戏流程或 5D 编辑器/导出业务继续堆入 `GameRuntime.boot()`。游戏始终保留主场景、切图、暂停、UI 与战败转场控制权。

3. **第一方创作套件采用“原生场景组件 + 强类型 `Resource` 单向编译”，严守单一 L1 运行时。**
   - 物品、角色、敌人/遭遇、任务、对话、条件与白名单动作均可在 Godot Inspector 中强类型可视化编辑，并通过 `ContentBundleResource` 单向编译为既有 L1 `ContentRegistry` / `QuestRunner` / `DeclarativeDialogueDriver` / `BattleRequest` 字典契约，L0–L3 不新增第二套解释器。
   - 第一方游戏直接使用原生 `.tscn` 与 `.tres`，无须走玩家包打包与导入流程。

4. **沙盒开源媒体资产严格隔离于 `samples/sandbox/assets/` 且零豁免遵守 Tier 1 护栏。**
   - 仅引入许可证清晰（CC0 / OFL 等）的轻量像素图集、短音效/BGM 与轻量像素字体（或系统字体回退），单文件严格 `< 2 MiB`（遵守 `SEC-006` 且不加白名单豁免），**绝不**放入 `addons/starweave/`。
   - 全部媒体资产入库前必须按 `AGENTS.md` 登记至 `ASSETS_LICENSES.md` 第四分区与 `THIRD_PARTY_NOTICES.md` 并随包保留原始完整许可文本。

5. **玩家内容包闭环（Step 5D）：Godot 2D 视口协同型轻量工作台 Dock、端到端可玩任务/遭遇验收与 L1 最小资源字节增量。**
   - 依托 Godot 原生 2D 视口、Inspector、网格吸附与 `EditorUndoRedoManager` 完成可视化编辑；Dock（`addons/starweave/editor/`）仅负责受限白名单组件一键插入、实时白名单与 Schema 合规校验及一键导出目录/`.zip`，核心逻辑 100% 无头可测，不重复造独立 2D 画布或独立编辑器。
   - 玩家包导出产物严格为受限声明式纯 JSON 与白名单静态表现资源（绝不导出 `.tres`、`.gd` 或 `.pck`）；第一方内容继续直接使用原生 `.tscn` / `.tres` 与可信脚本，无须经过玩家包导出与加载流程。
   - **Step 5D 端到端验收场景**：玩家在 Godot 原生编辑器制作一个受限新房间（放置白名单组件），并配置一项需要与 NPC 对话、收集物品、满足条件、触发作者开放范围内自定义遭遇并完成结算的任务，连贯验证 10 项条件：① 制作新房间、任务与遭遇并建立合法内容引用；② 在作者开放范围内选择自定义动作或玩法并填写允许参数；③ 导出仅含受限声明式数据与静态表现资源；④ 游戏重启加载内容包并实际进入新房间；⑤ 任务按既有 L1 事件、条件与有限动作正常推进（不建第二套任务解释器或并行调度器）；⑥ 遭遇调用已授权的 L3 战斗实现完成统一结算并返回探索；⑦ 存读档并重启后按既定规则恢复任务与玩法状态；⑧ 调整授权内容覆盖顺序在下次启动按规则生效；⑨ 移除影响玩法且无兼容/迁移规则的 `datapack` 时完整保护原档并明确提示；⑩ 仅 `resourcepack` 表现资源变更时不阻断读档。
   - 为支持 L4 按需加载玩家 `resourcepack` 中的自定义贴图、音频或翻译字节，预批在 **Step 5D** 为 L1 `ContentRegistry` 增加 1 个只读接口 `get_resource_bytes(resource_id: String) -> PackedByteArray`（复用既有 `PackSource` 单文件 4 MiB / 单包 32 MiB 限额，L1 仍零场景树与资源类型依赖）。

6. **文档站保持独立正文源与工具链物理隔离。**
   - `docs-site/` 直接复用 `docs/guide/` 既有 Markdown 正文，避免维护双份教程；Node.js、pnpm 与 `node_modules` 仅用于文档站独立构建与部署，绝不进入 `addons/starweave/` 或三层门禁。

## 对既有决定的影响

| 记录 | 关系说明 |
| --- | --- |
| [ADR-0004](ADR-0004-native-modules-and-extension-boundaries.md) | 严格遵守原生协作、一次性扩展锁定、玩家受限数据边界与 VitePress 工具链隔离 |
| [ADR-0005](ADR-0005-step3-domain-save-and-pack-decisions.md) | 保持目录/ZIP 纯数据玩家包与缺包保护语义；Step 5D 补充 `ContentRegistry.get_resource_bytes()` 以打通资源包消费 |
| [ADR-0007](ADR-0007-step3b-boundary-convergence.md) | 兑现 L4「默认服务一挂即用」交付承诺，严格遵守一次性候选清单绑定与领域提交分界 |
| [ADR-0008](ADR-0008-step4-exploration-and-combat-boundaries.md) | 复用既有探索、战斗与流程协调器公开契约，Step 5 期间 L3 保持零改动 |
