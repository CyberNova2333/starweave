# ADR-0015 · Step 5D 玩家内容包三批施工边界、三项设计纠偏与第一批房间管线契约

2026-12-26 · 已采纳 · 维护者 CyberNova

> **生效范围**：本条细化并补充 [ADR-0011](ADR-0011-step5-integration-authoring-and-packs.md) 第 5 项的 Step 5D 玩家内容包架构，正式确立三批施工拆分、三项设计纠偏（对话完成语义缺口、能力注册与开放授权边界、基于实测的瓦片容量默认配额）、`ARCH-001` `L4_PACKS` 规则及 L1 `ContentRegistry.get_resource_bytes()` 去重保留策略。L0、L2、L3 与 `GameRuntime` 在 Step 5D 第一批保持零改动；任何面向第二批的 L2/L1 新增只读接口均须在第二批开工前单独提交维护者确认。

## 背景

默认 UI 组件迁入与三项便利接口（[ADR-0014](ADR-0014-default-ui-promotion-and-convenience-apis.md)）已正式验收。Step 5D 总体方案经外部独立审查与维护者拍板确认三批拆分及三项技术取舍（标准任务事件名约定、仅保留最终胜出 `resourcepack` 字节并释放 `_PackSource`、编辑器导出前落盘确认），同时要求在施工前明确三处设计边界。

## 决定与代价

1. **三批均衡推进（批 1 → 批 2 → 批 3）。**
   - **批 1（最小玩家房间创作与游玩闭环）**：在 L4 `addons/starweave/packs/` 交付最小包工程资源、最小作者开放能力声明 `PackCapabilityManifest`、受限房间纯 JSON Schema v1（含可配置 `tile_size` 正交 `TileMapLayer`、视觉与碰撞分离、矩形碰撞、出生点、出口、交互标记与开放门锚点）、原生场景提取与无头 `PackExporter`（目录 + `.zip` + 不支持变换/属性明确诊断）、`DataRoomBuilder`、`PackRoomRuntime`（按 `ContentRegistry.get_datapacks()` 实际加载序确定性裁决独占门锚点并校验授权边界）、L1 `ContentRegistry.get_resource_bytes()`、`ARCH-001` `L4_PACKS` 规则，以及真实 Godot 4.8 图形编辑器→单次独立无头子进程导出协作实测。
   - **批 2（完整玩家内容、通用玩法衔接与闭环验收）**：复用 5B 强类型物品/对话/任务/遭遇资源，交付轻量 `PlayerContentBridge`、可选第一方表现资源映射与回退、作者开放动作/玩法/策略校验、以及 ADR-0011 全部 10 项与修订 5 项验收实验。
   - **批 3（Godot 原生编辑器工作台与创作体验）**：在 `addons/starweave/editor/` 交付轻量 `EditorPlugin` Dock（白名单组件一键插入、即时基础校验、错误点击定位、保存确认后唤起独立无头子进程导出），零重写前两批逻辑，并编写玩家创作者指南。

2. **设计纠偏一 · 对话正常完成与取消语义区分（记录接口缺口，批 1 不改 L2）。**
   - 已批准的玩家任务事件 `dialogue_ended:<id>` 明确表示**对话正常完成**；玩家主动取消（`cancel_dialogue()`）、启动失败或异常中止均不得派发该任务事件。
   - 经核实，现有 L2 `DialogueService` 的正常结束、主动取消与部分异常中止均发出同一 `dialogue_ended(dialogue_id)` 信号且公开会话状态一致，**无法仅靠现有公开信号可靠区分正常完成与取消**；严禁通过猜按键、读私有字段或监听顺序推断。
   - **处理边界**：批 1 不修改 L2；建议在**批 2 开工前**向维护者申请最小 L2 增量——在 `DialogueService` 新增仅于正常完成时发出的 `dialogue_completed(dialogue_id: String)` 信号（完全保留既有 `dialogue_ended` 兼容语义）。战斗结果事件（`encounter_victory:<id>` / `encounter_spared:<id>` / `encounter_resolved:<id>`）同样仅在统一结算成功后按结局派发，避免重复奖励。

3. **设计纠偏二 · 能力注册、开放授权与运行时核验分离（不建第二套规则系统）。**
   - **能力注册真值源**：`ActionCatalog` 维护游戏注册的动作与参数 Schema，`ImplementationSet` 维护已登记玩法/策略，`PackLoader` 负责数据与资源覆写白名单合并。
   - **作者开放子集（`PackCapabilityManifest`）**：仅声明作者允许玩家内容使用的子集（`allowed_exploration_modes`、`open_portal_anchors`、`open_override_targets`、`open_resource_targets`，及批 2 启用的 `allowed_action_names`、`allowed_battle_modes`、`allowed_damage_formulas`、`allowed_settlement_policies`）。
   - **只读创作者快照 vs 运行时权威校验**：快照 JSON 仅作编辑器/导出工具辅助资料，无运行时授权效力；游戏启动期在 L4 `addons/starweave/packs/` 内以游戏自身持有的 `PackCapabilityManifest` 为唯一权威，按 `ContentRegistry.get_entry_owner()` 区分第一方内容（`owner == "base"` 免受玩家包限制）与玩家内容（`owner != "base"`），同时核验「开放项确实已注册」与「玩家内容及覆写最终引用均在开放范围内」，不继续向 `GameRuntime.boot()` 堆砌业务。
   - **批 2 前观察项**：批 1 仅凭既有 `ImplementationSet.select()` 与 `ExplorationRunner` 即可完成地图玩法存在性校验（L0/L1 零额外扩展）；批 2 若需为未通过 `RuntimeBootConfig.custom_actions` 注册动作的游戏自动导出完整参数 Schema 快照，将在批 2 开工前单独申请 `ActionCatalog.get_action_schema(action_name)` 只读接口。

4. **设计纠偏三 · 基于 Godot 4.8 实测确立房间 Schema 与瓦片默认配额。**
   - 采用纯 JSON 紧凑扁平整数三元组 `cells: [x, y, palette_idx, ...]` 与逐层 `palette: [[ax, ay], ...]`（零自定义二进制或 base64 编码，避免海量嵌套小数组分配）。
   - Godot 4.8 正式测试实测结果：128×128 五层完整俯视地图（`22,136` 格）JSON `180.5 KiB`（ZIP `54.1 KiB`）、独立重建 `7.61 ms`；256×32 四层常规横版地图（`11,009` 格）JSON `90.2 KiB`（ZIP `26.2 KiB`）、独立重建 `3.01 ms`；四满层压测（`65,536` 格）JSON `530.6 KiB`（仅占 L1 `4 MiB` 单文件硬上限 `13.0%`、ZIP `144.5 KiB`）、重建 `21.28 ms`。
   - 据此确立首版默认配额：`tile_size ∈ [8, 64]`（默认 `16`）、最多 **`6` 个瓦片层**、单房间跨图层非空瓦片总量上限 **`65,536` 格**、单轴瓦片坐标范围 **`[-512, 512]`**、支持独立视觉层与碰撞层叠加矩形 `solids`，既保留 2–3 倍常规 RPG 多图层创作余量，又不与既有 L1 `4 MiB`/`32 MiB` 限制冲突。

5. **L1 `ContentRegistry.get_resource_bytes()` 去重保留策略与 `ARCH-001` `L4_PACKS` 分层。**
   - 落实 [ADR-0011](ADR-0011-step5-integration-authoring-and-packs.md) 预批的 L1 最小增量：`PackMerger.merge_packs()` 完成后仅把**最终胜出 `resourcepack` 资源**对应的字节按内容去重键存入 `ContentRegistry` 内部字节池（杜绝多资源 ID 指向同一大文件触发拷贝放大 DoS），并立即释放全部 `_PackSource`、JSON 原文与被覆盖资源；`get_resource_bytes(resource_id)` 返回拷贝副本，缺失返空 `PackedByteArray()`，L1 仍零场景树与贴图/音频类型依赖。
   - `tools/checks/arch_contracts.py` 新增 `L4_PACKS`（`addons/starweave/packs/`）：向 `L4_SAMPLES`/`L4_EDITOR` 精准放行 `addons/starweave/packs/public/<file>`，允许 `L4_PACKS` 消费 L0–L3 及 `L4_RUNTIME`/`L4_AUTHORING` 公开接口，严禁 `L0–L3`、`L4_RUNTIME`、`L4_AUTHORING`、`L4_UI` 反向依赖 `L4_PACKS`，严禁 `L4_PACKS` 依赖 `samples/`、`L4_EDITOR`、第三方或内部实现。

## 对既有决定的影响

| 记录 | 关系说明 |
| --- | --- |
| [ADR-0005](ADR-0005-step3-domain-save-and-pack-decisions.md) / [ADR-0011](ADR-0011-step5-integration-authoring-and-packs.md) | 保持目录/ZIP 纯声明式玩家包与单文件 4 MiB / 单包 32 MiB 限额；正式落地预批的 `ContentRegistry.get_resource_bytes()` 并细化 Step 5D 三批边界 |
| [ADR-0012](ADR-0012-default-reusable-rpg-capabilities.md) / [ADR-0014](ADR-0014-default-ui-promotion-and-convenience-apis.md) | 保持默认可复用能力边界与 `GameRuntime` 职责上限，不把玩家包校验与编辑器逻辑堆入 `GameRuntime.boot()` |
