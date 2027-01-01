# ADR-0016 · Step 5D 第二批玩家内容衔接、四项设计边界与底层最小增量

2026-12-27 · 已采纳（批 2A、批 2B-1、批 2B-2 已整体正式验收） · 维护者 CyberNova

> **生效范围**：本条补充 [ADR-0011](ADR-0011-step5-integration-authoring-and-packs.md) 与 [ADR-0015](ADR-0015-step5d-player-packs-and-batch1-room-pipeline.md)，正式确立 Step 5D 第二批的 **2A → 2B-1 → 2B-2** 施工拆分、经维护者批准的底层最小只读/信号/诊断增量（L2 `DialogueService.dialogue_completed`、L1 `ActionCatalog.get_action_schema`、L3 `ExplorationRunner` / `BattleRunner` 四个纯只读默认实现 ID getter、批 2B-1 的 L1 `SaveOperationResult.expected_datapacks` 只读属性，以及批 2B-2 获批的 L1 `PackLoader` 最小来源诊断增量），以及批 2A/2B 全部玩法衔接、表现替换、安装发现与安全模式边界。既有 [ADR-0004](ADR-0004-native-modules-and-extension-boundaries.md) 至 [ADR-0015](ADR-0015-step5d-player-packs-and-batch1-room-pipeline.md) 其余约束继续有效；L0、`GameRuntime` 与 Step 5B `InteractableMarker2D` / `MapPortal2D` / `EncounterZone2D` 保持零改动。

## 背景

Step 5D 第一批（最小玩家房间创作与游玩闭环）已正式验收。第二批进入完整 5B 强类型玩家内容复用、受限遭遇/条件门、可选通用玩法衔接、表现资源替换与存读档兼容保护阶段。经独立架构复审，总体设计与 2A → 2B 拆分原则通过，施工前须同步闭合四项边界：空字符串 `""` 默认玩法语义、玩家任务事件归属与保留标准事件隔离、内容作者声明写入与正常战斗结算的分界，以及条件门从编辑器到实际切场的完整接线路径。

## 决定与代价

### 1. 经批准的底层最小公开接口增量（对 ADR-0011 / ADR-0015 的有限例外）

- **L2 `DialogueService.dialogue_completed(dialogue_id: String)`**：仅在对话驱动正常到达终结（含选项结束及零行直达结束）且暂存提交成功后发出一次；`cancel_dialogue()`、`_exit_tree()` 离树中止、启动失败、驱动异常或提交前失败均**不发出**。完全保留既有 `dialogue_ended(dialogue_id)` 的向后兼容语义。
- **L1 `ActionCatalog.get_action_schema(action_name: String) -> Dictionary`**：纯只读返回指定已注册动作的参数 Schema 深拷贝（未注册返回 `{}`），零场景依赖。调用方须配合既有 `has_action(action_name)` 区分「已注册的无参数动作（schema 为 `{}`）」与「未注册动作」，仅导出 `allowed_action_names` 开放子集。
- **L3 四个纯只读默认实现 ID getter（方案 A，仅返回原始 `StringName`，零状态变更、不暴露内部 `ImplementationSet`）**：
  - `ExplorationRunner.get_default_mode_id() -> StringName`
  - `BattleRunner.get_default_battle_mode_id() -> StringName`
  - `BattleRunner.get_default_damage_formula_id() -> StringName`
  - `BattleRunner.get_default_settlement_policy_id() -> StringName`
  - 使 L4 `PackRoomRuntime` 直接以已绑定的 Runner 实际默认实现为唯一真值源，消除「旧版四参调用或手工传 `runtime_defaults` 与 Runner 实际绑定漂移」的隐患，并允许通过 L4 `PackRoomRuntime.setup_from_runtime(runtime, manifest, boot_config = null)` 一行接入而无须扩展 `GameRuntime`。
- **L1 `SaveOperationResult.expected_datapacks: Array[Dictionary]`（批 2B-1 获批的极小只读增量）**：
  - 在 `pack_compatibility.gd` 与 `SaveRepository` 报告数据包不兼容/改序时，通过 `SaveOperationResult.failure()` 同步构造只读属性（无公开 setter，外层数组与内层仅含 `{"id": String, "version": String}` 的字典均以 Godot 原生 `make_read_only()` 冻结，不暴露校验哈希或原始载荷），供 L4 格式化恢复提示直接向玩家说明缺失包版本与必需加载顺序，避免在 L4 重复解析磁盘存档信封。
- **L1 `PackLoader` 最小来源诊断增量（批 2B-2 获批）**：
  - 为 `PackLoader` / `pack_source.gd` / `pack_merger.gd` 产出的打开、解析与合并诊断附带不泄露本机绝对路径的 `source_label`（文件名或目录名）与 `source_index`，在尚未解析出 `pack_id`（如缺 `pack.json` 的 ZIP）或发生依赖缺项/顺序颠倒/重复包冲突时均可精确定位具体故障包，完全向后兼容既有 `code` / `pack_id` / `message` 并由 `GameRuntime.get_boot_diagnostics()` 透传。

### 2. 纠偏一 · `""` 默认玩法/策略的统一解析与开放授权

- `PackCapabilityManifest` 新建实例默认开放 `""`（游戏当前配置的默认实现：探索模式、战斗玩法、伤害公式、结算策略）与 5 个内置基础动作（`set_flag`、`clear_flag`、`add_item`、`remove_item`、`set_room_value`）；所有具名扩展玩法/策略、游戏自定义动作及跨命名空间覆写默认关闭。
- **空 ID `""` 解析规则**（复用 `ExplorationRunner` / `BattleRunner` 已绑定的默认 ID、`ImplementationSet` 与 L3 选择逻辑，不建新选择器）：
  - `""` 表示「使用游戏当前配置的默认实现」（游戏采用内置默认配置时自然对应默认俯视探索、弹幕战斗与内置策略）。
  - 运行期由 `PackRoomRuntime` 直接从 `ExplorationRunner`（以及 `BattleRunner`，或未传 `BattleRunner` 时要求调用方对涉战内容显式提供完整战斗默认键）读取权威默认实现 ID；若调用方同时传入 `runtime_defaults` 且与 Runner 实际绑定值矛盾，直接报 `MISMATCHED_RUNTIME_DEFAULT` 阻止装配。
  - 若游戏将某个**具名实现**（如 `&"side"` / `&"duel"`）设为默认，则运行时授权判断必须检查该实际解析结果：`allowed_*` 包含 `""` 但未显式开放该具名默认实现时，`validate_against_runtime()` 输出明确配置诊断 `CONFLICTING_DEFAULT_CAPABILITY` 并 Fail-Closed，绝不静默降级或绕过「具名能力须明确开放」原则；若作者已显式开放该具名默认实现，普通玩家创作者仍可留空 `""` 直接沿用游戏默认玩法。
  - 任何非空显式请求 ID 必须同时满足「在开放清单内」且「已在对应 `ImplementationSet` 注册」，绝不静默回落至默认实现；玩家房间遭遇区域与交互点引用第一方、依赖包或授权覆写后的遭遇时，统一按最终生效的战斗玩法（含合法触发器覆盖）、伤害公式与结算策略三项扩展点执行一致核验（第一方遭遇自身在第一方游戏中免受限制，其内部可信奖励动作不按玩家声明内容重复限制）。

```mermaid
flowchart LR
    Req["玩家请求 mode/strategy ID"] --> IsEmpty{"ID 为空 \"\"?"}
    IsEmpty -- "是" --> CheckEmpty{"清单允许 \"\"?"}
    CheckEmpty -- "否" --> Deny["拒绝 UNAUTHORIZED_*"]
    CheckEmpty -- "是" --> Resolve["resolved = 游戏配置默认 ID"]
    Resolve --> NamedDef{"resolved 非空?"}
    NamedDef -- "是" --> CheckNamed{"清单允许 resolved 且已注册?"}
    CheckNamed -- "否" --> Conflict["报错 CONFLICTING_DEFAULT_CAPABILITY / UNREGISTERED"]
    CheckNamed -- "是" --> Allow["放行（普通玩家可留空使用游戏默认）"]
    NamedDef -- "否" --> Allow
    IsEmpty -- "否" --> CheckExplicit{"清单允许 ID 且已注册?"}
    CheckExplicit -- "否" --> Deny2["拒绝（绝不回落默认）"]
    CheckExplicit -- "是" --> Allow
```

### 3. 纠偏二 · 玩家任务事件归属与标准事件边界

- **四类保留标准事件前缀**（仅在批 2B 由真实玩法结果产生，禁止任何普通 `InteractableMarker2D.quest_event_id` 填写，否则导出与运行期均拒收 `RESERVED_QUEST_EVENT`）：
  - `dialogue_ended:<dialogue_id>`（仅在 `DialogueService.dialogue_completed` 触发后派发）
  - `encounter_victory:<encounter_id>`、`encounter_spared:<encounter_id>`、`encounter_resolved:<encounter_id>`（仅在 `BattleRunner` 统一结算成功后按实际结局派发）
- **区分「主动产生」与「监听」两种职责**（归属一律以合并后最终生效条目的实际 `owner := ContentRegistry.get_entry_owner(...)` 为准，授权覆写时以最终 `owner` 而非目标 ID 前缀裁决）：
  - **主动产生**（玩家房间 `InteractableMarker2D.quest_event_id`）：仅允许本包命名空间 `<owner>:<local_event>` 或作者在 `PackCapabilityManifest.open_quest_events` 中显式开放的共享事件。
  - **监听**（玩家任务 `QuestRuleResource.event_id`）：允许监听（1）指向最终有效对话/遭遇的标准事件、（2）本包 `<owner>:*` 事件、（3）作者开放的 `open_quest_events`、（4）已声明依赖包 `<dep_id>:*` 事件。
- 不建事件总线、发布订阅中心、事件代理层或第二套任务执行器。

### 4. 纠偏三 · 内容声明式写入与正常战斗结算的分界

- **第一类：内容作者主动声明的状态修改**（对话节点/选项动作、任务规则动作、遭遇 `reward_actions`、房间交互点一次性拾取 `pickup_item_id` / `pickup_flag`、遭遇/交互点 `clear_flag`）全部共用一份规则校验（`addons/starweave/packs/internal/pack_content_rules.gd`）：
  - 旗标与房间状态键默认仅限 `<owner>:*` 及作者显式开放的 `open_writable_flags` / `open_writable_room_keys`；
  - 物品增减与一次性拾取默认仅限 `<owner>:*` 及作者显式开放的 `open_writable_items`；
  - 第一方内容（`owner == "base"`）免受玩家包限制；普通只读条件查询保留合理自由度。
- **第二类：游戏已授权玩法正常运行结果**（战斗中消耗已有物品、战后队伍 HP 变化、`BattleSettlementPolicy` 按 `EnemyResource.exp_reward` / `gold_reward` 执行正常经验与金币结算）：继续由 L3 `BattleSession` 与 `BattleSettlementPolicy` 单次统一结算，不套用声明式动作限制，亦不在 L4 重复执行；游戏作者可通过 `PackCapabilityManifest.max_player_encounter_exp` / `max_player_encounter_gold`（默认 `10000`，`0` 禁用，`< 0` 不限）直接控制玩家单场遭遇的经验/金币总上限，不另建货币权限或经济框架。
- **离线导出与运行期引用检查分工**：离线导出保持 `ContentBundleResource` 宽松语义，不误拒可能由第一方或依赖包提供的合法引用；启动期由 `PackRoomRuntime` 基于最终合并后的 `ContentRegistry` 完成权威引用核验，同时将 `BattleSettlementPolicy.gold_item_id`（默认 `"currency:gold"`）识别为合法领域货币状态键，不强迫第一方制作无用 `ItemResource`。

### 5. 纠偏四 · 条件门从创作到切场的完整接线路径（L3 与 Step 5B 零改动）

```mermaid
flowchart LR
    Edit["1. Godot 编辑器\nMapPortal2D 元数据\ncondition(ConditionResource/Dict)\n+ locked_text"] --> Export["2. PackExporter (2A)\n校验并导出至 room.json\nportals[i].condition / locked_text"]
    Export --> Build["3. DataRoomBuilder (2A)\n无条件 -> MapPortal2D（不变）\n有条件 -> Fail-Closed 原生 Area2D\n携带本门专属元数据与碰撞体"]
    Build --> Bridge["4. PlayerContentBridge (2B)\n逐门连接 body_entered / body_exited\n触碰时调用 L1 ConditionEvaluator"]
    Bridge -- "不满足" --> Lock["不调用 request_map_exit\n发出 portal_locked(name, locked_text)"]
    Bridge -- "满足" --> Exit["构造标准 MapExitRequest\n调用 exploration.request_map_exit()\n回归游戏主场景既有切场流程"]
```

- **Fail-Closed 与同目标双门独立**：`DataRoomBuilder` 仅对无条件出口继续生成 `MapPortal2D`（普通门、单向门与既有第一方门行为零退化）；对带非空 `condition` 的出口生成携带逐门独立元数据的 Godot 原生 `Area2D`，既避免仅调用 `AuthoringRuntimeHelper.bind_room_triggers()` 时意外绕过门锁，又使同一房间内两扇通往相同 `target_map_id` 与 `target_entry_id`、条件不同的门天然各自独立判断、独立提示、按最新世界与任务状态实时重算。
- **常见 RPG 交互组合与互斥诊断**：保留 `条件判断 → 一次性拾取 → 对话 → 遭遇 → 普通查看` 优先级；宝箱提示使用 `pickup_item_id` + `pickup_text` + `already_taken_text`（多句宝箱对话可直接使用声明式对话 `branch` + `add_item` + `set_flag`）；战斗胜利推进剧情与任务后改变 NPC 对白分别通过标准事件与 `QUEST_STAGE_IS` 分支自然实现；同一交互点同时配置多个互斥主行为（`pickup_item_id` / `dialogue_id` / `encounter_id` 任两项）时输出明确错误诊断 `CONFLICTING_INTERACTABLE_BEHAVIORS` 避免静默丢弃配置；「对话关闭当帧无缝自动开战」暂记为后续编排能力，当前通过 `dialogue_ended:<id>` 设旗标衔接条件遭遇或再次交互实现。

### 6. 2A 与 2B 清晰职责划分

- **批 2A（本批施工）**：
  1. 落地 L2 `DialogueService.dialogue_completed`、L1 `ActionCatalog.get_action_schema` 及 L3 四个纯只读默认实现 ID getter（`ExplorationRunner.get_default_mode_id()`、`BattleRunner.get_default_battle_mode_id()` / `get_default_damage_formula_id()` / `get_default_settlement_policy_id()`）与契约单测；
  2. 扩展 `PackCapabilityManifest`（写范围、共享事件、遭遇奖励上限、基于 `ActionCatalog` + `has_action()` 的 `export_creator_snapshot()` / `from_creator_snapshot()` 完整往返、`validate_against_runtime()` 全扩展点与自定义默认冲突诊断）；
  3. 扩展 `room_schema.gd`、提取单一共享内部规则模块 `packs/internal/pack_content_rules.gd`（零抽象框架/验证管线）；
  4. `PackProjectResource` 复用 5B `ContentBundleResource`、`PackExporter` 纯数据导出（含 `EncounterZone2D`、条件门元数据、交互扩展字段）、`DataRoomBuilder` 重建（含 `EncounterZone2D` 与 Fail-Closed 条件门 `Area2D`）、`PackRoomRuntime` 全类别权威核验与最终合并引用校验；
  5. 补齐批 2A 最小用户说明（[player-packs.md](../guide/player-packs.md)）与全套批 2A 验收测试（含补充验收 1–6 的 2A 部分）。
- **批 2B（已获批总设计与四项定向纠偏，拆为 2B-1 → 2B-2 两小步）**：
  - **纠偏 1 · 一次性拾取默认持久化与任务重派优先（补充验收 7 / 验收 A–B）**：
    - 显式配置 `pickup_flag` 时继续写入 `WorldState` 旗标供剧情/条件关联；未配置 `pickup_flag` 时默认以 `WorldState` 房间状态 `(map_id, "__pack_picked:<interactable_id>")` 持久化（同 ID 跨房隔离、离房与存读档不重奖），与物品增发同属一次 `WorldState.commit_from_staging()` 原子提交。
    - 仅当拾取原子提交成功且 `QuestRunner.dispatch_event(quest_event_id)` 返回 `ok == false`（与 `ok == true` 但当前无匹配规则严格区分）时，不回滚已提交物品与拾取记录，尝试写入房间状态 `(map_id, "__pack_pending_ev:<interactable_id>") = quest_event_id`（若写入失败亦明确报错，绝不静默宣称可恢复）；正常成功路径零额外写入。`PlayerContentBridge` 须在完成单次原子提交、可选任务派发及失败待补派落盘后，再依次发出 `pickup_granted`、`quest_event_failed` 与 `message_requested`，确保下游游戏在 `pickup_granted` 回调中立即自动存档时取得最终一致的状态。
    - 再次交互时**先于首次拾取 `condition` 检查是否存在有效待补派记录**：存在则跳过原条件与发奖，仅单次补派原 `quest_event_id`（成功即失效化标记，再失败则保留并报错），避免「未持有钥匙才可开箱」类条件永久阻断补派。
  - **纠偏 2 · 遭遇区域与清除旗标逐触发器精确关联（验收 C–E）**：
    - 在 L4 房间装配期由 `PlayerContentBridge.bind_room()` 将已核验的 `pack_clear_flag` 注入该 `EncounterZone2D` 实例的保留运行期元数据键 `"__pack_runtime_clear_flag"`（该键同时在 `room_schema.gd` / `pack_exporter.gd` 列为保留禁用键，防止玩家 JSON 伪造）；交互点触发遭遇亦走同一 `ExplorationRunner.emit_encounter(trig)` 唯一转发路径，绝不双启动战斗或凭 `encounter_id` / 最近信号猜测来源。
    - `build_battle_request()` 从当前 `EncounterTrigger.metadata` 读取并剥离该保留键后，将 `set_flag(clear_flag, true)` 追加至 `BattleRequest.reward_actions`，由 `BattleSettlementPolicy` 仅在 `VICTORY`/`SPARED` 统一结算时原子提交；逃跑、战败、取消、启动失败与结算失败均不清除区域、不派发标准事件，且绝不污染后续遭遇。动态刷新 `zone.enabled` 时严格尊重创作者原始禁用状态与碰撞体禁用态，条件未满不提前消耗 `ONCE_PER_INSTANCE`。
  - **纠偏 3 · 第一方表现替换基础资源登记链路**：
    - 第一方原生资源须先在 `RuntimeBootConfig.base_resources` 登记可覆盖槽位、再由 `open_resource_targets` 开放、`resourcepack` 在 `overrides` 声明后经既有 `PackLoader`/`PackMerger` 合并，最后由 `PackPresentationHelper` 应用替换与回退（不要求第一方资源重新打包，2B-1 以最小夹具实证，2B-2 接入沙盒）。
  - **纠偏 4 · BGM 实际解析优先级与原生回退语义（验收 F）**：
    - 保持 L2 `AudioService` 与 L3 `ExplorationRunner` 零改动：第一方房 BGM 替换失败保留原生流；玩家房未配 `bgm_resource_id` 或音频不可用时沿用 `ExplorationRunner._sync_audio_for_room()` 既有行为（不强制停止当前音乐），同曲目跨房续播与战斗 BGM 快照归属保持不变。
    - 遭遇音乐解析优先级：`BattleRequest.metadata["bgm_resource_id"]`（若 `bgm_id` 为空自动补齐为 `StringName(bgm_resource_id)`）→ 第一方开放曲目槽位映射 → 直接匹配的 `req.bgm_id` 资源 → 原生 `req.bgm_stream`（缺失/损坏/超预算安全回退，绝不阻断战斗）。
    - 单向依赖收敛：`PackRoomRuntime` → `DataRoomBuilder` → `PackPresentationHelper`（`DataRoomBuilder` 复写方法改为薄转发至 `PackPresentationHelper`），全会话共享单一局部解码缓存与纹理/音频累计内存预算上下文（零循环依赖、零全局单例）；`TileMapLayer` 贴图替换直接复用 Godot 原生 `TileSetAtlasSource.get_tiles_to_be_removed_on_change()` 校验静态与动画瓦片全部帧兼容性，不兼容时安全保留原生图集与碰撞。
  - **批 2B-1（本批施工）**：落地 `SaveOperationResult.expected_datapacks`、`PackPresentationHelper`、`DataRoomBuilder` 玩家房 `bgm_resource_id` 重建、`PackRoomRuntime.format_save_recovery_message()` / `get_decode_context()`、`PlayerContentBridge`，以及覆盖补充验收 1/4/5/6/7 与验收 A–G 的真实组合测试。
  - **批 2B-2（获批单批实施，分三项内部施工阶段）**：
    - **L4 轻量目录与排序解析辅助 `PackPathResolver`**（`addons/starweave/packs/public/pack_path_resolver.gd`，无状态静态辅助，不堆积入 `PackRoomRuntime`）：解析默认用户内容包目录（`user://packs`）与可选 `pack_order.json`（`{"enabled": [...]}`，`enabled: []` 明确停用全部包，删文件恢复确定性排序自动发现，损坏或引用缺项一律 Fail-Closed 报错不静默降级，统一容量上限 128 项 / 256 KiB），**严禁与存档目录配置隐式耦合**；
    - **L4 `DefaultPauseSaveMenu` 极小向后兼容布局增强**：用原生 `ScrollContainer` 包裹 `StatusLabel`、按视口自适应放宽面板并支持滚轮/触控/键盘（`PgUp`/`PgDn` 与溢出时 `←`/`→`）阅读长恢复提示而不挤出操作按钮，公开信号/方法/导出属性零破坏；
    - **官方沙盒完整接入与四项边界**：`samples/sandbox/main.gd` 切换至 `setup_from_runtime(runtime, active_manifest, cfg)` 并接入 `PlayerContentBridge`、`PackPresentationHelper`、`format_save_recovery_message()` 与 `PackPathResolver`；修正 `village_room.gd` 雾灯切换不覆写已替换贴图；启动期按「目录/排序错 / 玩家包错 / 第一方自身错 / 安全模式失败」分流诊断，玩家主动选择的**纯第一方安全模式定位为只读试玩模式**（经统一写档入口禁止覆盖磁盘主档与备份，不修改内容包目录）；第一方复用与主线保护按最终 `ContentRegistry.get_entry_owner()` 与沙盒自身明确受保护主线清单区分（允许 `base:cavern_bat` 等普通第一方内容正常复用，对 `base:guide_talk` / `base:cavern_warden` 等主线内容给明确反馈而非静默丢弃）；
    - **真实验收与指南补全**：完成 ADR-0011 全部 10 项条件、多进程真实实验 A–E、六项补充验收（含小屏真实图形窗口交互与隔离用户数据默认安装闭环）以及面向三类使用者的 `docs/guide/player-packs.md`。

## 对既有决定的影响

| 记录 | 关系说明 |
| --- | --- |
| [ADR-0007](ADR-0007-step3b-boundary-convergence.md) / [ADR-0011](ADR-0011-step5-integration-authoring-and-packs.md) | 保留 L1/L2 领域提交分界线与 `GameRuntime` 职责上限；仅增加 `DialogueService.dialogue_completed`、`ActionCatalog.get_action_schema`、L3 `ExplorationRunner`/`BattleRunner` 四个只读默认 ID getter 及批 2B 的 L1 `SaveOperationResult.expected_datapacks` 有限只读例外 |
| [ADR-0012](ADR-0012-default-reusable-rpg-capabilities.md) / [ADR-0015](ADR-0015-step5d-player-packs-and-batch1-room-pipeline.md) | 落实默认可复用能力与玩家受限数据边界，统一导出期与运行期规则真值源，避免过度设计与过分保守 |
