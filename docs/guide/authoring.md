# 在 Godot 编辑器中制作第一方 RPG 内容

本指南面向在 **Godot 4.8 Standard** 中使用 `addons/starweave/` 开发游戏内容的策划、文案与程序开发者。你将学会用 Godot 原生 Inspector 与 2D 视口制作物品、角色、敌人、对话、任务、遭遇和房间，并用少量主场景脚本串起一段可玩的完整流程。

> 所有创作辅助组件与自定义资源都位于 `addons/starweave/authoring/public/`，**全部可选**。游戏随时可以直接手写字典、使用普通 `Node2D` 房间、手工调用 `register_map()` 或手工连接节点信号。

---

## 1. 先分清谁管什么

在开始建资源前，先记住四条清晰的分工：

| 关注点 | 唯一配置位置 | 说明 |
| --- | --- | --- |
| 地图 ID、场景文件与默认探索玩法 | `MapEntryResource`（或代码 `register_map()`） | 决定进入这张地图时默认用俯视还是横版等玩法 |
| 单个房间的相机边界、BGM 与主角路径 | `RoomSettings`（可选挂载在房间根节点） | 只管当前房间场景自身的表现与节点配置，不决定地图 ID 或探索模式 |
| 物品、角色、敌人、对话、任务、遭遇模板 | 各类 `.tres` 自定义资源 -> `ContentBundleResource` | 只读创作模板，启动前单向编译给 `RuntimeBootConfig.base_definitions` |
| 玩家当前血量、背包、剧情旗标、门锁、遭遇是否永久清除 | 运行期 `WorldState` 与 `QuestRunner` | 游玩时的实时状态，由存档系统负责保存与恢复 |

---

## 2. 在 Godot Inspector 中制作内容资源

在 Godot 文件系统面板右键「新建资源...（New Resource...）」，按需创建并保存为 `.tres` 文件。所有顶层内容 ID 均采用 `命名空间:本地名` 格式（例如 `base:apple`、`base:village`）。

### 2.1 物品（`ItemResource`）与角色（`CharacterResource`）

- **`ItemResource`**：填写 `id`（如 `base:herb`）、`display_name`、`category`。若要在战斗中使用，勾选 `usable_in_battle = true` 并填写 `heal_hp`（不要在 `extra_battle_effects` 中重复填 `heal_hp`）。
- **`CharacterResource`**：填写 `id`（如 `base:hero`）、`max_hp`、`initial_hp`（`-1` 表示自动取满血）、`atk`、`def`，需要额外属性可填 `extra_stats`（不要重复填 `atk` / `def`），初始装备可填 `equipment`（如 `{"weapon": "base:stick"}`）。

### 2.2 敌人模板（`EnemyResource`）与战斗遭遇（`EncounterResource`）

- **`EnemyResource`**：填写敌人 `id`、`display_name`、`max_hp`、`atk`、`def`、`exp_reward`、`gold_reward`、`can_spare`、`spare_threshold`，并在 `acts` 中添加 `EnemyActResource`（交互选项与饶恕增量）与 `dialogue_lines`。
- **`EncounterResource`**：填写 `id`（如 `base:cave_bat`），直接把已保存的 `EnemyResource` `.tres` 拖入 `enemies` 数组即可复用（同一敌人模板可拖给多场不同遭遇，无需在内容束里另行登记敌人目录）。
- 需要切换战斗音乐时，同时填写 `bgm_id` 与 `bgm_stream`；需要该场遭遇使用特殊战斗玩法时，填写启动时通过 `RuntimeBootConfig.battle_mode_set` 登记的 `battle_mode_id`（例如 `&"minimal_duel"`，登记示例见[快速开始第 4.1 节](getting-started.md#runtime-boot-extensions)，留空则用默认弹幕回合战斗）。

### 2.3 声明式对话（`DeclarativeDialogueResource`）

> 类名刻意采用 `DeclarativeDialogueResource`，以便与可选第三方插件 `godot-dialogue-manager` 的 `DialogueResource` 和平共存。

- 新建 `DeclarativeDialogueResource`，填写 `id`（如 `base:guide_intro`），在 `nodes` 中添加 `DialogueNodeResource`：
  - **`NodeKind.LINE`**：填写 `node_id`（不能为保留终结名 `"END"`）、`speaker`、`text`、`next_node_id`（留空或 `"END"` 结束对话）、进入该行时触发的 `actions`（`ActionCallResource`）及分支选项 `choices`（`DialogueChoiceResource`，可配 `condition`、`hide_if_disabled` 与选项动作）。
  - **`NodeKind.BRANCH`**：填写 `branch_condition`（`ConditionResource`）、`then_node_id` 与 `else_node_id`，用于按剧情旗标、物品数量或任务阶段自动分流。

### 2.4 任务（`QuestResource`）

- 新建 `QuestResource`，填写 `id`、`stages`（如 `["idle", "investigating", "completed"]`）与 `initial_stage`（必须在 `stages` 内）。
- 在 `rules` 中添加 `QuestRuleResource`：填写 `rule_id`、`from_stage`（某阶段名或 `"*"`）、`event_id`、`to_stage`，按需配置前置 `condition`（`ConditionResource`）与流转动作 `actions`（`ActionCallResource`）。

### 2.5 用 `ContentBundleResource` 聚合与拆分章节

- 新建根内容束 `ContentBundleResource`（如 `res://data/content_bundle.tres`），把物品、角色、遭遇、任务、对话与可选的地图清单（`MapEntryResource`）拖入对应列表。
- 内容规模增长时，可按章节或区域建多个子 `ContentBundleResource` 并拖入根内容束的 `included_bundles`。编译器会自动去重共享子包（菱形复用），并拦截循环引用。

---

## 3. 在 2D 视口搭建房间与触发组件

打开任意 2D 房间场景（普通 `Node2D` 即可，不强制继承特定基类）：

1. **主角与出生点**：放置名为 `Player` 的 `CharacterBody2D`（或使用 `RoomSettings.actor_path` 指定房间子树内的主角节点），为 `Player` 添加**有效且已启用**的 `CollisionShape2D`（或 `CollisionPolygon2D`）；建立 `Entries` 子节点，在其下放置名为 `default`（及其他入口名）的 `Marker2D`。
   - **出生点摆放建议**：`Player` 在编辑器中的场景初始位置无需与所有入口一致（进房应用正式入口后会按实时几何位置校验，不会误发旧坐标残留重叠）；但**正式入口 `Entries/*` 应当摆放在 `MapPortal2D` 与常规 `EncounterZone2D` 碰撞形状之外**。若正式出生点本身就放在触发区域内，组件沿用 Godot `Area2D` 原生边缘触发语义（零秒转场会在首帧物理重叠时触发一次，非零淡入期间不会补发），因此“进房必发 Boss 战/剧情演出”建议由游戏主场景在 `map_entered` 信号回调中按剧情旗标显式触发。
2. **可选房间配置（`RoomSettings`）**：若需要在 Inspector 中配置房间相机边界或房间背景音乐，可将根节点脚本设为 `RoomSettings`，按需勾选 `use_camera_bounds` 并填写 `camera_bounds`，或填写 `bgm_id` 与 `bgm_stream`。
3. **交互点（`InteractableMarker2D`）**：拖入 NPC、告示牌或宝箱位置，填写 `interactable_id`；需要提示对话或任务事件时可直接填 `dialogue_id`、`dialogue_cue` 与 `quest_event_id`。
4. **地图出口（`MapPortal2D`）**：添加 `MapPortal2D` 及**有效且已启用**的子 `CollisionShape2D`（或 `CollisionPolygon2D`），填写 `target_map_id`、`target_entry_id` 及可选的 `fade_duration_sec` / `mode_override`。
5. **遭遇区域（`EncounterZone2D`）**：添加 `EncounterZone2D` 及**有效且已启用**的子 `CollisionShape2D`（或 `CollisionPolygon2D`），填写 `encounter_id` 与触发策略 `trigger_policy`：
   - **`REARM_ON_EXIT`**（默认）：进入触发一次；战斗挂起与战后返回原地不会重复触发，玩家真正走出区域并再次走入后才可重新触发。
   - **`ONCE_PER_INSTANCE`**：当前房间实例存续期间最多触发一次。永久击败不再出现等跨切房/跨存档规则，请通过游戏逻辑检查 `WorldState` 旗标决定。

### 3.1 触发器角色筛选责任（绑定辅助 vs 独立手工接线）

| 接入方式 | 谁负责识别“进入区域的是主角而非 NPC” | 适用场景 |
| --- | --- | --- |
| **使用 `AuthoringRuntimeHelper.bind_room_triggers(room, exploration)`** | 组件自动核对当前活动房间与 `ExplorationRunner` 受控主角，其他 `CharacterBody2D`（如村民、巡逻 NPC）自动忽略 | 接入官方 `ExplorationRunner` 的常规房间 |
| **不绑定、直接手工连接 `exit_triggered` / `encounter_triggered`** | 组件仅要求进入体是 `CharacterBody2D`；**由游戏作者通过 Godot 原生 `collision_layer` / `collision_mask` 限定只检测主角层** | 独立房间原型或自定义探索控制器 |

若采用**不绑定、独立手工接线**且房内存在 `CharacterBody2D` 类型的 NPC，推荐在 Godot 节点 Inspector 的 **CollisionObject2D → Collision** 中按如下物理层规划配置：

| 节点 | `collision_layer`（所在层） | `collision_mask`（检测层） | 说明 |
| --- | --- | --- | --- |
| 地形/墙体（`StaticBody2D` / `TileMapLayer`） | 仅勾选 Layer 1（值 `1`） | 按需 | 环境静态碰撞体 |
| 主角 `Player`（`CharacterBody2D`） | 勾选 Layer 2（值 `2`） | 勾选 Layer 1（值 `1`） | 主角占据专属 Layer 2 |
| 村民/巡逻 NPC（`CharacterBody2D`） | 勾选 Layer 3（值 `4`） | 勾选 Layer 1（值 `1`） | NPC 不占据主角 Layer 2 |
| `MapPortal2D` / `EncounterZone2D`（`Area2D`） | 全部取消勾选（值 `0`） | **仅勾选 Layer 2（值 `2`）** | 原生物理层只响应主角，不误触 NPC |

---

## 4. 在主场景中用少量代码串起玩法

### 4.1 示例前置条件与职责分工

运行下方完整脚本前，请确认工程中已准备以下内容：

- `res://data/content_bundle.tres`：包含角色 `base:hero`、任务与对话（例如 `base:guide_intro`，入口 `start` 在进入动作中解锁旗标 `cave_unlocked`）、遭遇模板及至少两张地图（`base:village` 俯视、`base:cave` 使用 `&"side"` 横版模式，其中村庄放置指向 `base:guide_intro` 与 `talked_guide` 的 `InteractableMarker2D` 和指向 `base:cave` 的 `MapPortal2D`）。
- **引擎 vs 游戏职责分工**：引擎的 `DialogueService`、`FocusStackService` 与 `InputActionService` 负责对话会话状态、焦点栈切换（对话期间自动压入 `&"dialogue"` 并屏蔽探索移动与触发器）和领域状态提交；**对话框 UI 显示、选项光标与调用 `runtime.dialogue.advance()` 推进对话由游戏主场景负责**（下方示例用控制台打印代替正式对话框 UI，可直接替换为你的 `Control` 界面）。
- **条件选项设计提示**：使用条件选项时，请确保玩家在任何可能的剧情状态下都至少拥有一个可用选项（例如提供一个无条件可用的「暂时离开」选项并指向 `"END"`）；若游戏允许主动取消对话，也可由游戏自行处理取消操作（例如调用 `runtime.dialogue.cancel_dialogue()`）。
- **为什么不会在打开对话的同一帧跳过首句？** 在探索态按下确认键时，`InputActionService` 先记录本次事件上下文为 `&"gameplay"` 再发出 `action_pressed`；`ExplorationRunner` 响应该事件开启对话并将焦点切至 `&"dialogue"`，而主场景的对话输入处理只响应 `context == &"dialogue"`，因此首句自然完整停留，玩家再次按确认键才会推进或结束对话。

### 4.2 完整可运行主场景脚本

```gdscript
extends Node2D

const GAME_RUNTIME_SCENE := preload("res://addons/starweave/runtime/game_runtime.tscn")
const CONTENT_BUNDLE := preload("res://data/content_bundle.tres")

var runtime: GameRuntime
var compiled: AuthoringCompileResult
var _current_line: DialogueLineView = null
var _selected_choice_slot: int = 0


func _ready() -> void:
	# 1. 启动前单向编译内容束（可选传入 ActionCatalog 校验白名单动作）
	var check_catalog := ActionCatalog.new()
	check_catalog.register_builtin_actions()
	compiled = CONTENT_BUNDLE.compile(check_catalog, false)
	if not compiled.ok:
		for diag in compiled.diagnostics:
			push_error("[%s] %s (%s.%s): %s" % [
				diag["code"], diag["resource_path"], diag["entry_id"], diag["field"], diag["message"]
			])
		return
	for warn in compiled.warnings:
		push_warning("[%s] %s: %s" % [warn["code"], warn["entry_id"], warn["message"]])

	# 2. 启动官方默认入口并注册编译地图
	runtime = GAME_RUNTIME_SCENE.instantiate()
	add_child(runtime)
	var cfg := RuntimeBootConfig.new()
	cfg.base_definitions = compiled.get_base_definitions_copy()
	var modes := ImplementationSet.new(TopDownExplorationMode.new())
	if modes.add(&"side", SideScrollExplorationMode.new()) != OK:
		return
	cfg.exploration_mode_set = modes
	if runtime.boot(cfg) != OK:
		return
	if AuthoringRuntimeHelper.register_compiled_maps(runtime.exploration, compiled) != OK:
		return

	# 3. 实例化初始主角入队
	var hero := AuthoringRuntimeHelper.build_character_record(runtime.content_registry, "base:hero")
	if hero != null:
		runtime.world_state.upsert_character(hero)
		runtime.world_state.set_party_order(PackedStringArray([hero.id]))

	# 4. 连接探索、对话表现与统一逻辑输入
	runtime.exploration.map_entered.connect(_on_map_entered)
	runtime.exploration.interaction_requested.connect(_on_interaction_requested)
	runtime.exploration.map_exit_requested.connect(_on_map_exit_requested)
	runtime.exploration.encounter_requested.connect(_on_encounter_requested)
	runtime.dialogue.line_presented.connect(_on_dialogue_line_presented)
	runtime.dialogue.dialogue_ended.connect(_on_dialogue_ended)
	runtime.input.action_pressed.connect(_on_input_action_pressed)

	runtime.exploration.enter_map("base:village", "default")


func _on_map_entered(_map_id: String, _mode_id: StringName, room: Node) -> void:
	# 每次进房后一行绑定房间内的 MapPortal2D / EncounterZone2D（也可不调用，改由游戏手工连接信号）
	AuthoringRuntimeHelper.bind_room_triggers(room, runtime.exploration)


func _on_interaction_requested(_interactable_id: String, payload: Dictionary) -> void:
	var dlg_id := String(payload.get("dialogue_id", ""))
	if not dlg_id.is_empty():
		runtime.dialogue.start_dialogue(dlg_id, String(payload.get("dialogue_cue", "start")))
	var ev := String(payload.get("quest_event_id", ""))
	if not ev.is_empty():
		runtime.quest_runner.dispatch_event(ev)


func _on_dialogue_line_presented(line: DialogueLineView) -> void:
	# 最小表现示例：刷新当前行与首个可用选项（正式游戏可在此更新对话框 Label / 选项列表）
	_current_line = line
	_selected_choice_slot = _find_first_enabled_choice_slot(line)
	print("[%s] %s" % [line.speaker, line.text])
	for i in range(line.choices.size()):
		var ch := line.choices[i]
		if bool(ch.get("enabled", true)):
			print("  %s %s" % [">" if i == _selected_choice_slot else " ", String(ch.get("text", ""))])


func _on_dialogue_ended(_dialogue_id: String) -> void:
	_current_line = null
	_selected_choice_slot = 0


func _on_input_action_pressed(action: StringName, context: StringName) -> void:
	# 仅在焦点处于 &"dialogue" 时响应推进与选项切换，天然避免开启对话的同一次确认键跳过首句
	if context != &"dialogue" or not runtime.dialogue.is_active():
		return
	var line := _current_line if _current_line != null else runtime.dialogue.get_current_line()
	if line == null:
		return
	if line.has_choices():
		if action == InputActionService.ACTION_MOVE_UP:
			_selected_choice_slot = _step_enabled_choice_slot(line, _selected_choice_slot, -1)
		elif action == InputActionService.ACTION_MOVE_DOWN:
			_selected_choice_slot = _step_enabled_choice_slot(line, _selected_choice_slot, 1)
		elif action == InputActionService.ACTION_CONFIRM and _selected_choice_slot >= 0 and _selected_choice_slot < line.choices.size():
			var choice_index := int(line.choices[_selected_choice_slot].get("index", _selected_choice_slot))
			runtime.dialogue.advance(choice_index)
	elif action == InputActionService.ACTION_CONFIRM:
		runtime.dialogue.advance(-1)


func _on_map_exit_requested(req: MapExitRequest) -> void:
	# 门锁与通行条件完全由游戏逻辑判断；切房失败时请检查 get_active_room()，若旧房已退出则由游戏决定回到安全点或标题界面
	if req.target_map_id == "base:cave" and not bool(runtime.world_state.get_flag("cave_unlocked", false)):
		return
	runtime.exploration.enter_map(req.target_map_id, req.entry_id, req.placement, req.mode_override, req.fade_duration_sec)


func _on_encounter_requested(trigger: EncounterTrigger) -> void:
	# 永久清除或开战门槛由游戏逻辑结合 WorldState 决定
	if bool(runtime.world_state.get_flag("cleared:" + trigger.encounter_id, false)):
		return
	var req := AuthoringRuntimeHelper.build_battle_request(
		runtime.content_registry,
		trigger.encounter_id,
		compiled.bgm_streams
	)
	if req != null:
		if not trigger.battle_mode_id.is_empty():
			req.battle_mode_id = trigger.battle_mode_id
		runtime.gameplay_flow.start_encounter(req)


static func _find_first_enabled_choice_slot(line: DialogueLineView) -> int:
	if line == null:
		return -1
	for i in range(line.choices.size()):
		if bool(line.choices[i].get("enabled", true)):
			return i
	return -1


static func _step_enabled_choice_slot(line: DialogueLineView, current_slot: int, delta: int) -> int:
	if line == null or line.choices.is_empty():
		return -1
	var count := line.choices.size()
	var base := current_slot if (current_slot >= 0 and current_slot < count) else 0
	for step in range(1, count + 1):
		var idx := posmod(base + delta * step, count)
		if bool(line.choices[idx].get("enabled", true)):
			return idx
	return current_slot
```

---

## 5. 如何定位常见创作错误

`ContentBundleResource.compile()` 采用「出错即中止、不产出半成品」策略，每条诊断字典都包含 `resource_path`、`entry_id`、`field`、`code` 和中文 `message`：

| 常见错误码 | 含义与排查方向 |
| --- | --- |
| `INVALID_SCOPED_ID` | 内容 ID 未按 `namespace:local_id` 填写（需小写字母开头、无大写或空格） |
| `DUPLICATE_ENTRY_ID` | 同类别内（含子内容束）出现重复 ID |
| `BROKEN_DIALOGUE_TARGET` / `CYCLIC_BRANCH_NODES` | 对话跳转指向不存在的 `node_id`，或纯条件分支形成死循环 |
| `UNKNOWN_INITIAL_STAGE` / `UNKNOWN_QUEST_STAGE` | 任务初始阶段或规则引用的阶段不在 `stages` 中 |
| `DUPLICATE_ENCOUNTER_ENEMY_ID` | 同一场遭遇重复拖入了相同 `id` 的敌人模板（同场每位敌人需要唯一 `id`） |
| `BGM_STREAM_WITHOUT_ID` / `CONFLICTING_BGM_STREAM` | 配置了 `bgm_stream` 却未填 `bgm_id`，或同一 `bgm_id` 绑定了不同音频流 |
| `UNRESOLVED_REFERENCE` | 对话/任务/装备引用了本内容束未定义的物品、任务或角色 ID（默认进 `warnings`，开启 `strict_references = true` 时转为编译错误） |

---

## 6. 不使用便利组件如何接入，以及第一方与玩家包的区别

- **完全可选**：
  - 不使用 `ContentBundleResource`：直接传入字典给 `RuntimeBootConfig.base_definitions` 即可。
  - 不使用 `RoomSettings`：普通 `Node2D` 房间按需自行实现 `get_room_camera_bounds()` / `get_room_bgm_id()` / `get_room_bgm()` / `get_exploration_actor()` 即可。
  - 不使用 `AuthoringRuntimeHelper.bind_room_triggers()`：直接连接 `MapPortal2D.exit_triggered` 或 `EncounterZone2D.encounter_triggered` 信号，并按第 3.1 节用 Godot 原生 `collision_layer` / `collision_mask` 区分主角与 NPC；亦可在自定义脚本中直接调用 `exploration.request_map_exit()` / `exploration.emit_encounter()`。
- **第一方原生创作 vs 玩家内容包**：
  - 游戏团队制作的第一方内容直接使用 Godot 原生 `.tscn`、`.tres` 与可信脚本，**无需**走玩家包打包或导入流程。
  - 玩家自制内容包（`datapack` / `resourcepack`）使用受限声明式 JSON 与静态表现资源，在下次启动时由 `PackLoader` 合并进同一个 `ContentRegistry`；因为 `AuthoringRuntimeHelper.build_battle_request()` 与 `build_character_record()` 均以 `ContentRegistry` 为唯一读取来源，玩家在作者开放范围内覆写的物品、角色或遭遇会自动生效。

返回：[使用者指南总览](index.md)。
