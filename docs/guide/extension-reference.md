# 扩展点与公开 API 速查

本页汇总 Starweave · 星织 的七处启动时扩展点、正式跨语言契约（`SaveStorageContract`）以及 L0–L4 常用公开类型与引用规则，方便在接入或定制游戏时快速对照。

## 1. 七处可替换扩展点（启动时一次性锁定）

所有扩展点均通过 L0 `ImplementationSet` 登记，并在 `EngineHost.start([...])`（或 `GameRuntime.boot(config)` 内部）一次性检查并锁定。启动后不可增删候选集合，运行期仅可在已锁定清单内按 ID 选择；显式点名不存在的 ID 时返回错误并保留原状态。

| 扩展点 | `RuntimeBootConfig` 字段 | 默认内置实现 | 选择时机 | 常见定制用途 |
| --- | --- | --- | --- | --- |
| **存档存储后端** | `save_storage_set` | `LocalFileSaveStorage` | 按 `save_slot` / `load_slot` 后端 ID | 替换为内存测试后端、加密封装后端或 Rust / GDExtension 存储实现 |
| **相机驱动** | `camera_driver_set` + `initial_camera_driver_id` | `DefaultCameraDriver`（原生 `Camera2D`） | 初始化或运行中 `CameraService.select_driver()` | 接入可选第三方 `PhantomCameraDriver` 或自定义镜头平滑策略 |
| **对话驱动** | `dialogue_driver_set` + `initial_dialogue_driver_id` | `DeclarativeDialogueDriver`（L1 声明式 JSON） | 初始化或运行中 `DialogueService.select_driver()` | 接入可选第三方 `DialogueManagerDriver` 或自定义剧本解析器 |
| **探索玩法模式** | `exploration_mode_set` + `default_exploration_mode_id` | `TopDownExplorationMode`（可并存 `SideScrollExplorationMode`） | 逐张地图切入 `ExplorationRunner.enter_map()` | 同款游戏内按地图切换俯视、横版或自定义探索规则 |
| **战斗玩法模式** | `battle_mode_set` + `default_battle_mode_id` | `BulletTurnBattleSession`（可并存 `MinimalDuelBattleSession`） | 逐场遭遇 `BattleRequest.battle_mode_id` | 按普通怪、首领或剧情战切换实时弹幕、最小对决或自定义战斗 |
| **伤害计算公式** | `damage_formula_set` + `default_damage_formula_id` | [`DamageFormulaPolicy`](../../addons/starweave/engine/modules/combat/public/damage_formula_policy.gd) | 逐场遭遇 `BattleRequest.damage_formula_id` | 覆写 `compute_damage(context)`，调整伤害曲线或暴击规则 |
| **战后结算策略** | `settlement_policy_set` + `default_settlement_policy_id` | `BattleSettlementPolicy` 默认实现 | 逐场遭遇 `BattleRequest.settlement_policy_id` | 覆写 `_apply_to_staging()` 定制战败处罚、奖励倍率或特殊战果写回 |

## 2. 正式跨语言契约（`addons/starweave/engine/contracts/`）

只有 `contracts/` 目录下的公开契约受 Godot `ClassDB + Variant` 最小公分母 ABI 约束；普通 GDScript 模块间的公开接口可直接使用具体脚本类型。

### `ImplementationSet`

- `ImplementationSet.new(default_impl: RefCounted)`：以非空默认实现创建未锁定清单（键 `&""` 保留给默认项）。
- `add(id: StringName, implementation: RefCounted) -> Error`：锁定前登记具名候选；空名、首尾空白或重复 ID 返回错误且不改原值。
- `select(id: StringName = &"") -> RefCounted`：启动锁定后按 ID 取得实现；启动前或名称不存在时返回 `null`。

### `SaveStorageContract`

GDScript 实现可直接继承 `SaveStorageContract`；Rust（`gdext`）或其他 GDExtension 实现只需继承 `RefCounted` 并暴露以下同名同签名公开方法，通过 `SaveStorageContract.is_valid_backend(candidate)` 校验即可使用：

| 方法签名 | 返回约定 | 说明 |
| --- | --- | --- |
| `read_bytes(key: String) -> Dictionary` | `{"error": Error, "bytes": PackedByteArray}` | 按键读取完整字节；内置文件后端读取不存在的文件时返回 `ERR_FILE_NOT_FOUND` 与空字节数组 |
| `write_bytes_atomic(key: String, data: PackedByteArray) -> Error` | `OK` 或错误码 | 写入临时位置并原子替换，失败不得破坏原数据 |
| `exists(key: String) -> bool` | 布尔值 | 无副作用检查存储键是否存在 |
| `remove(key: String) -> Error` | `OK` 或错误码 | 删除指定存储键 |
| `list_keys(prefix: String = "") -> PackedStringArray` | 字典序键数组 | 列出匹配前缀的全部存储键 |

> 存储键由 `SaveStorageContract.is_safe_key(key)` 统一校验：长度 `1..128`，仅允许 `[A-Za-z0-9._/-]`，严禁路径穿越（`..`）、隐藏段（前导 `.`）、尾随 `.` 及 Windows 保留设备名（`CON`/`PRN`/`AUX`/`NUL`/`COM1..9`/`LPT1..9`）。

### `DamageFormulaPolicy` 跨语言友好策略与独立 Rust 验证样例

L3 [`DamageFormulaPolicy`](../../addons/starweave/engine/modules/combat/public/damage_formula_policy.gd) 保持 `ClassDB + Variant` 友好签名 `compute_damage(context: Dictionary) -> Dictionary`（首参须接受普通 `Dictionary` 或 `Variant`，不支持带键值约束的类型化字典输入如 `Dictionary[String, Variant]`；允许额外可选参数、可选首参、变长参数与类型化字典返回值，不要求跨语言实现继承 GDScript 类）。`BattleRunner` 在绑定默认公式与开战选择具名公式时通过 `DamageFormulaPolicy.is_valid_formula(candidate)` 执行一次性签名预检，运行期仍由 `BattleSession` 逐次校验返回值字典范围。

仓库在 [`samples/rust_extensions/`](../../samples/rust_extensions/README.md) 提供了独立于 `addons/starweave/` 与日常三层门禁的 Rust（`gdext` `=0.5.6`）双扩展点验证样例（`RustDamageFormula` 与 `RustFileSaveStorage`）及一键验证入口 [`tools/verify_rust_extension.py`](../../tools/verify_rust_extension.py)；普通游戏开发无须安装 Rust 工具链，移除原生扩展后默认 GDScript 路径保持完整可用。

## 3. 五层公开目录与依赖边界速查

上层只可引用同层或下层的公开入口，严禁引用其他模块的 `internal/` 私有实现，亦严禁下层反向依赖上层：

| 层次 | 公开入口目录 | 核心公开类型 |
| --- | --- | --- |
| **L0 基础与契约** | `engine/kernel/`、`engine/contracts/` | `EngineHost`、`ImplementationSet`、`SaveStorageContract` |
| **L1 RPG 领域**（零场景树依赖） | `engine/core/<模块>/public/` | `ContentRegistry`、`PackLoader`、`WorldState`、`MetaProfile`、`LocationRecord`、`CharacterRecord`、`ActionCatalog`、`ConditionEvaluator`、`QuestDefinition`、`QuestRunner`、`DialogueLineView`、`DeclarativeDialogueDriver`、`SaveMigrator`、`SaveRepository`、`SaveOperationResult`、`LocalFileSaveStorage` |
| **L2 Godot 原生服务** | `engine/services/<模块>/public/` | `FocusStackService`、`AppLifecycleService`、`InputActionService`、`VirtualControlsOverlay`、`AudioService`、`SceneTransitionService`、`CameraService`、`DefaultCameraDriver`、`DialogueService` |
| **L3 玩法与适配器** | `engine/modules/<模块>/public/`、`engine/adapters/<模块>/public/` | `ExplorationMode`、`ExplorationRunner`、`TopDownExplorationMode`、`SideScrollExplorationMode`、`MapExitRequest`、`EncounterTrigger`、`BattleRequest`、`BattleResult`、`BattleSession`、`BattleRunner`、`DamageFormulaPolicy`、`BattleSettlementPolicy`、`BulletTurnBattleSession`、`MinimalDuelBattleSession`、`GameplayFlowCoordinator`、`PhantomCameraDriver`、`DialogueManagerDriver` |
| **L4 运行入口（可选）** | `addons/starweave/runtime/` | `GameRuntime`、`RuntimeBootConfig`、`game_runtime.tscn`（仅此三项对游戏工程开放） |
| **L4 第一方创作（可选）** | `addons/starweave/authoring/public/` | `ContentBundleResource`、`AuthoringCompileResult`、`AuthoringRuntimeHelper`、`RoomSettings`、`InteractableMarker2D`、`MapPortal2D`、`EncounterZone2D` 及全部强类型内容 `Resource` |
| **L4 默认 UI（可选）** | `addons/starweave/ui/public/` | `DefaultDialogueBox`、`DefaultPauseSaveMenu`、`DefaultBattleOverlay`、`MenuAxisRepeater` |
| **L4 玩家内容包（可选）** | `addons/starweave/packs/public/` | `PackCapabilityManifest`、`PackProjectResource`、`PackExporter`、`DataRoomBuilder`、`PackRoomRuntime`、`PlayerContentBridge`、`PackPresentationHelper`、`PackPathResolver` |

> 完整分层依赖检查规则见仓库工程规范 [`docs/architecture/ARCHITECTURE.md`](../architecture/ARCHITECTURE.md) 与静态架构门禁 [`tools/checks/arch_contracts.py`](../../tools/checks/arch_contracts.py)。
