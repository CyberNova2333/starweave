# 给游戏作者：能力开放与标准接入

游戏作者始终掌握常驻主场景、启动流程、切场、暂停、UI、战败处理、存读档时机以及第一方原生剧情与玩法的完全控制权。第一方地图、角色、对话、任务与素材继续直接使用 Godot 原生 `.tscn` / `.tres`，无需走玩家包打包流程。

## 1. 声明开放能力、覆写目标、资源槽位与门锚点

```gdscript
static func build_capability_manifest() -> PackCapabilityManifest:
	var m := PackCapabilityManifest.new()
	# "" 表示允许玩家留空沿用游戏当前默认玩法/策略；具名扩展玩法须显式开放
	m.allowed_exploration_modes = PackedStringArray(["", "side"])
	m.allowed_battle_modes = PackedStringArray(["", "duel"])
	# 基础 5 项动作默认开放；游戏自定义动作须在 RuntimeBootConfig.custom_actions 注册并在此列入
	m.allowed_action_names = PackedStringArray([
		"set_flag", "clear_flag", "add_item", "remove_item", "set_room_value",
		"sandbox_heal_party",
	])
	# 仅允许覆写明确开放的目标（数据用 "<category>/<id>"，表现资源用 "<ns>:<id>"）
	m.open_override_targets = PackedStringArray(["items/base:herb"])
	m.open_resource_targets = PackedStringArray([
		"base:textures/sandbox_spritesheet",
		"base:bgm/village",
		"base:bgm/cavern",
		"base:bgm/battle",
	])
	# 开放独占门锚点：由后加载的合法玩家包按加载序确定性挂载
	m.add_portal_anchor(
		"village_north_gate",
		"base:village",
		Vector2(320.0, 88.0),
		Vector2(48.0, 24.0),
		"default",
		"北门扩展入口"
	)
	return m
```

<a id="creator-snapshot"></a>

## 2. 导出并公开创作者能力快照

在游戏启动完成（或工具脚本）拿到已注册的 `ActionCatalog` 后，可导出一份只读 JSON 快照发布给玩家创作者用于离线导出预检（运行期仍始终以游戏自身持有的 `PackCapabilityManifest` 为唯一权威）：

```gdscript
var defaults := PackCapabilityManifest.defaults_from_boot_config(cfg)
var snapshot_dict := manifest.export_creator_snapshot("0.1.0", runtime.action_catalog, defaults)
# 保存 JSON.stringify(snapshot_dict, "\t") 供创作者在工作台导入或配合 --snapshot 使用
```

## 3. 标准启动接入、玩法桥接、表现替换与恢复提示

下方片段聚焦玩家内容包接入的核心步骤（省略失败实例拆除、安全模式 UI 与切房恢复兜底等细节，完整生产实现请直接参考 [`samples/sandbox/main.gd`](../../../samples/sandbox/main.gd)）。每一步关键装配均须检查返回值，并在失败时按「目录配置错 / 玩家包错 / 游戏自身配置错」分流处理，不能忽略错误继续宣称启动成功：

```gdscript
var pack_rooms := PackRoomRuntime.new()
var content_bridge := PlayerContentBridge.new()
var presentation := PackPresentationHelper.new()

func _boot_game(compiled: AuthoringCompileResult, manifest: PackCapabilityManifest) -> bool:
	# 1. 解析玩家内容包目录与可选 pack_order.json（与 save_dir 完全独立，切勿用 save_dir 猜测测试环境）
	var resolve_res := PackPathResolver.resolve_launch_packs(
		pack_paths_override,
		packs_dir_override,
		OS.get_cmdline_user_args(),
		disable_player_packs
	)
	if not bool(resolve_res["ok"]):
		show_boot_error("pack_config", resolve_res["diagnostics"], true)
		return false
	var pack_paths: PackedStringArray = resolve_res["pack_paths"]

	# 2. 构造统一 RuntimeBootConfig 并启动 GameRuntime
	var cfg := RuntimeBootConfig.new()
	cfg.base_definitions = compiled.get_base_definitions_copy()
	cfg.base_resources = PackPresentationHelper.build_base_resource_slots(manifest.open_resource_targets)
	cfg.custom_actions = [build_heal_party_action_entry()]
	cfg.exploration_mode_set = build_exploration_modes()
	cfg.battle_mode_set = build_battle_modes()
	if not pack_paths.is_empty():
		cfg.pack_paths = pack_paths
		cfg.open_override_targets = manifest.open_override_targets
		cfg.open_resource_targets = manifest.open_resource_targets

	if runtime.boot(cfg) != OK:
		show_boot_error_from_runtime(runtime.get_boot_diagnostics(), pack_paths)
		return false

	# 3. 先注册第一方原生地图，再用推荐的一行入口 setup_from_runtime() 完成玩家内容权威核验与房间注册
	if AuthoringRuntimeHelper.register_compiled_maps(runtime.exploration, compiled) != OK:
		return false
	if not pack_paths.is_empty():
		var setup := pack_rooms.setup_from_runtime(runtime, manifest, cfg)
		if not bool(setup["ok"]):
			# 区分游戏自身能力清单配置错（无 pack_id 的清单校验码 -> first_party，不提供玩家包安全模式）与玩家内容包错误
			var diags: Array[Dictionary] = setup["diagnostics"]
			var is_manifest_cfg_err := are_all_manifest_config_errors(diags)
			show_boot_error("first_party" if is_manifest_cfg_err else "player_packs", diags, not is_manifest_cfg_err)
			return false

	# 4. 在首次进入任何地图前挂载表现替换（共用 pack_rooms.get_decode_context()）与通用玩法桥接器
	var shared_ctx := pack_rooms.get_decode_context()
	if presentation.attach_room_bgm_overrides(
		runtime.rooms_container,
		runtime.content_registry,
		{&"village": "base:bgm/village", &"cavern": "base:bgm/cavern"},
		shared_ctx
	) != OK:
		return false
	if content_bridge.bind_runtime(runtime, shared_ctx, {&"battle": "base:bgm/battle"}) != OK:
		return false

	# 5. 连接运行期信号：游戏主场景始终掌握交互分流、切房决策、遭遇开战与 UI 提示
	_connect_gameplay_signals(compiled)
	return true
```

## 4. 关键信号与交互委派链路（不可遗漏）

`PlayerContentBridge.bind_runtime()` 与 `bind_room()` 负责自动监听标准任务事件（对话完成/战斗结算）及绑定房间内条件门与遭遇区，但**不会**自动接管游戏主场景的全部探索交互与切房决策。游戏主场景须按以下链路完成接收与委派（`interaction_requested` → 归属/主线判定 → `content_bridge.handle_interaction()` → `content_bridge.message_requested` → 游戏 UI）：

> **前置说明（对话界面）**：以下示例假设游戏已经接入默认对话框或自定义对话界面。`PlayerContentBridge` 负责触发玩家内容中的对话及衔接相关任务事件，对话的展示、确认推进与选项操作仍由游戏的对话界面负责；官方默认组件 `DefaultDialogueBox` 的接入方式见[快速开始指南](../getting-started.md#default-ui)与[可选默认 UI 指南](../default-ui-and-input.md)。

```gdscript
func _connect_gameplay_signals(compiled: AuthoringCompileResult) -> void:
	# 1) 进房后挂载宿主门锚点、绑定玩家房间触发器，并对第一方房间应用开放贴图槽位替换
	runtime.exploration.map_entered.connect(func(map_id: String, _mode_id: StringName, room: Node) -> void:
		pack_rooms.mount_host_anchor_portals(map_id, room, runtime.exploration)
		if content_bridge.bind_room(map_id, room) != OK:
			AuthoringRuntimeHelper.bind_room_triggers(room, runtime.exploration)
		if is_active_room_first_party():
			PackPresentationHelper.apply_room_texture_overrides(
				room,
				runtime.content_registry,
				[{"resource_id": "base:textures/sandbox_spritesheet", "match_texture": NATIVE_SPRITESHEET}],
				pack_rooms.get_decode_context()
			)
			refresh_first_party_room_visuals(room)
	)

	# 2) 接收探索交互请求：第一方房间走自身业务；玩家房间仅拦截游戏受保护主线并给明确提示，其余交给 content_bridge
	runtime.exploration.interaction_requested.connect(func(interactable_id: String, payload: Dictionary) -> void:
		if is_active_room_first_party():
			handle_first_party_interaction(interactable_id, payload)
			return
		var dlg_id := String(payload.get("dialogue_id", "")).strip_edges() if payload.get("dialogue_id", "") is String else ""
		if not dlg_id.is_empty() and is_protected_first_party_dialogue(dlg_id):
			show_toast("主线剧情对话（%s）仅限第一方地图触发，已忽略本次对话。" % dlg_id)
			return
		# 委派 PlayerContentBridge 处理一次性拾取、对话、遭遇转发、条件提示与普通查看（无需重复手写内部逻辑）
		content_bridge.handle_interaction(interactable_id, payload)
	)

	# 3) 接收 PlayerContentBridge 语义提示信号交由游戏 UI 展示（带文案的条件门提示已走 message_requested）
	content_bridge.message_requested.connect(func(text: String, _kind: StringName) -> void:
		if not text.is_empty():
			show_toast(text)
	)
	content_bridge.portal_locked.connect(func(_portal_name: String, locked_text: String) -> void:
		if locked_text.is_empty():
			show_toast("通道当前被锁定。")
	)

	# 4) 切房请求仍由游戏主场景裁决门锁与转场（普通门、宿主锚点与通过求值的条件门均汇入此处）
	runtime.exploration.map_exit_requested.connect(func(req: MapExitRequest) -> void:
		handle_map_exit(req) # 内部按需校验第一方门锁后调用 runtime.exploration.enter_map(...)
	)

	# 5) 遭遇请求：玩家房拦截受保护主线首领，其余交 content_bridge.build_battle_request() 并由 gameplay_flow 开战
	runtime.exploration.encounter_requested.connect(func(trigger: EncounterTrigger) -> void:
		if not is_active_room_first_party() and is_protected_first_party_encounter(trigger.encounter_id):
			show_toast("主线特殊遭遇（%s）仅限第一方地图触发，未启动战斗。" % trigger.encounter_id)
			return
		var req := content_bridge.build_battle_request(trigger, compiled.bgm_streams)
		if req != null:
			runtime.gameplay_flow.start_encounter(req)
	)
```

## 5. 第一方主线隔离、动态贴图边界与只读安全模式

- **以最终归属裁决房间来源**：始终以 `runtime.content_registry.get_entry_owner("rooms", active_map_id)` 判断当前房间归属（`""` 或 `"base"` 为第一方，其余为玩家包；切勿按地图 ID 前缀猜归属，因为作者可能开放覆写第一方地图 ID）。
- **区分「普通可复用第一方内容」与「受保护主线内容」**：不要因为条目归属 `"base"` 就一刀切拒绝玩家复用。普通怪物遭遇（如 `base:cavern_bat`）、告示对话、基础药草（`base:herb`）可让玩家内容正常复用；对带有主线剧情副作用的特定条目（如沙盒的 `base:guide_talk`、`base:cavern_warden`），游戏主场景可维护一份简明受保护清单，结合 `get_entry_owner(...) == "base"` 拦截玩家房间的直接触发并给出明确提示。
- **动态表现对象贴图边界**：第一方房间中会在运行期切换 `region_rect` 的动态对象（如沙盒雾灯在 `48,240` 与 `64,240` 间切换、补给箱在 `128,96` 与 `144,96` 间切换），应由房间脚本自身核对当前贴图尺寸是否覆盖全部已知状态区域（参考 [`samples/sandbox/rooms/village_room.gd`](../../../samples/sandbox/rooms/village_room.gd)）：兼容的替换贴图直接保留，尺寸不足时安全回退原生图集，切勿在状态刷新时无条件覆写回原生贴图，也无需强制整张替换图集与原图尺寸完全相同。
- **存档恢复提示与只读安全模式**：
  - `save_repository.load_slot(...)` 失败时，直接调用 `PackRoomRuntime.format_save_recovery_message(slot_id, res, runtime.content_registry)` 输出面向玩家的完整恢复提示；
  - 若提供纯第一方只读安全模式，务必在统一写档入口（而非仅隐藏暂停菜单按钮）拦截全部磁盘写入，并在重建全新 `GameRuntime` 前彻底卸载失败实例的信号与子节点。

> 下一步：查看创作者侧工具与完整约束请见[原生工作台指南](workbench-guide.md)，或返回[玩家内容包总览](../player-packs.md)。
