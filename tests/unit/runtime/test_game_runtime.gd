# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## Step 5A 官方默认装配入口 GameRuntime 与预制场景无头测试套件。

const _RUNTIME_SCENE_PATH := "res://addons/starweave/runtime/game_runtime.tscn"

var _hosts: Array[Node] = []
var _tmp_dirs: Array[String] = []


class MemorySaveStorage:
	extends SaveStorageContract

	var files: Dictionary = {}

	func read_bytes(key: String) -> Dictionary:
		if not SaveStorageContract.is_safe_key(key):
			return {"error": ERR_INVALID_PARAMETER, "bytes": PackedByteArray()}
		if not files.has(key):
			return {"error": ERR_FILE_NOT_FOUND, "bytes": PackedByteArray()}
		return {"error": OK, "bytes": (files[key] as PackedByteArray).duplicate()}

	func write_bytes_atomic(key: String, data: PackedByteArray) -> Error:
		if not SaveStorageContract.is_safe_key(key):
			return ERR_INVALID_PARAMETER
		files[key] = data.duplicate()
		return OK

	func exists(key: String) -> bool:
		return SaveStorageContract.is_safe_key(key) and files.has(key)

	func remove(key: String) -> Error:
		if not SaveStorageContract.is_safe_key(key):
			return ERR_INVALID_PARAMETER
		if not files.has(key):
			return ERR_FILE_NOT_FOUND
		files.erase(key)
		return OK

	func list_keys(prefix: String = "") -> PackedStringArray:
		var out: Array[String] = []
		for k in files.keys():
			var ks := String(k)
			if prefix.is_empty() or ks.begins_with(prefix):
				out.append(ks)
		out.sort()
		return PackedStringArray(out)


class SpyCameraDriver:
	extends RefCounted

	var bound_calls: int = 0
	var unbound_calls: int = 0
	var bound_camera: Camera2D = null
	var on_bound_hook: Callable = Callable()
	var on_zoom_hook: Callable = Callable()
	var saved_top_level: bool = false

	func on_camera_bound(cam: Camera2D) -> void:
		bound_calls += 1
		bound_camera = cam
		if is_instance_valid(cam):
			saved_top_level = cam.top_level
			cam.top_level = true
		if on_bound_hook.is_valid():
			on_bound_hook.call(cam)

	func on_zoom_changed(_zoom: Vector2) -> void:
		if on_zoom_hook.is_valid():
			on_zoom_hook.call()

	func on_camera_unbound() -> void:
		unbound_calls += 1
		if is_instance_valid(bound_camera):
			bound_camera.top_level = saved_top_level
		bound_camera = null


class BoundsSpyCameraDriver:
	extends DefaultCameraDriver

	var events: Array[String] = []
	var saved_top_level: bool = false
	var tracked_cam: Camera2D = null

	func on_camera_bound(cam: Camera2D) -> void:
		super.on_camera_bound(cam)
		tracked_cam = cam
		if is_instance_valid(cam):
			saved_top_level = cam.top_level
			cam.top_level = true
		events.append("bound")

	func on_bounds_cleared() -> void:
		super.on_bounds_cleared()
		events.append("bounds_cleared")

	func on_camera_unbound() -> void:
		events.append("unbound")
		if is_instance_valid(tracked_cam):
			tracked_cam.top_level = saved_top_level
		tracked_cam = null
		super.on_camera_unbound()


class AltDialogueDriver:
	extends RefCounted

	var active: bool = false

	func start_session(
		_dialogue_id: String,
		_cue: String,
		_staging: WorldState,
		_catalog: ActionCatalog = null,
		_quest_stages: Dictionary = {}
	) -> Dictionary:
		active = true
		var line := DialogueLineView.new()
		line.speaker = "AltSpeaker"
		line.text = "AltDriverLine"
		return {"ok": true, "error": OK, "ended": false, "dirty": false, "line": line}

	func advance_session(
		_choice_index: int,
		_staging: WorldState,
		_catalog: ActionCatalog = null,
		_quest_stages: Dictionary = {}
	) -> Dictionary:
		active = false
		return {"ok": true, "error": OK, "ended": true, "dirty": false, "line": null}

	func cancel_session() -> void:
		active = false


class FixedDamageFormula:
	extends DamageFormulaPolicy

	var fixed_damage: int = 99

	func compute_damage(_context: Dictionary) -> Dictionary:
		return {"ok": true, "damage": fixed_damage, "is_critical": true}


class BonusSettlementPolicy:
	extends BattleSettlementPolicy

	var bonus_flag: String = "custom_settled"

	func _apply_to_staging(result: BattleResult, staging: WorldState, action_catalog: ActionCatalog) -> Error:
		var err := super._apply_to_staging(result, staging, action_catalog)
		if err != OK:
			return err
		return staging.set_flag(bonus_flag, true)


class InvalidBackendStub:
	extends RefCounted
	# 缺少 SaveStorageContract 必需方法，用于验证锁后契约核验回滚


func after_each() -> void:
	for i in range(_hosts.size() - 1, -1, -1):
		var h := _hosts[i]
		if is_instance_valid(h):
			if h.get_parent() != null:
				h.get_parent().remove_child(h)
			h.free()
	_hosts.clear()
	for i in range(_tmp_dirs.size() - 1, -1, -1):
		_remove_tree(_tmp_dirs[i])
	_tmp_dirs.clear()


func _make_temp_save_dir(tag: String) -> String:
	var abs_dir := ProjectSettings.globalize_path(
		"user://test_runtime_%s_%d_%d" % [tag, OS.get_process_id(), Time.get_ticks_usec()]
	)
	DirAccess.make_dir_recursive_absolute(abs_dir)
	_tmp_dirs.append(abs_dir)
	return abs_dir


func _remove_tree(abs_dir: String) -> void:
	var dir := DirAccess.open(abs_dir)
	if dir == null:
		return
	dir.include_navigational = false
	dir.include_hidden = true
	if dir.list_dir_begin() != OK:
		return
	var entries: Array[String] = []
	while true:
		var entry := dir.get_next()
		if entry.is_empty():
			break
		entries.append(entry)
	dir.list_dir_end()
	for entry in entries:
		var full := abs_dir.path_join(entry)
		if DirAccess.dir_exists_absolute(full):
			_remove_tree(full)
		else:
			DirAccess.remove_absolute(full)
	DirAccess.remove_absolute(abs_dir)


func _make_host(host_name: String = "RuntimeTestHost") -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	var host := Node.new()
	host.name = host_name
	tree.root.add_child(host)
	_hosts.append(host)
	return host


func _build_simple_room_scene(spawn_pos: Vector2 = Vector2(32.0, 48.0), with_bounds: bool = false) -> PackedScene:
	var root := Node2D.new()
	root.name = "RoomRoot"
	if with_bounds:
		var script := GDScript.new()
		script.source_code = (
			"extends Node2D\n"
			+ "func get_room_camera_bounds() -> Rect2i:\n"
			+ "\treturn Rect2i(0, 0, 640, 360)\n"
		)
		script.reload()
		root.set_script(script)

	var player := CharacterBody2D.new()
	player.name = "Player"
	player.position = spawn_pos
	root.add_child(player)
	player.owner = root

	var entries := Node2D.new()
	entries.name = "Entries"
	root.add_child(entries)
	entries.owner = root

	var spawn := Marker2D.new()
	spawn.name = "default"
	spawn.position = spawn_pos
	entries.add_child(spawn)
	spawn.owner = root

	var packed := PackedScene.new()
	var pack_err := packed.pack(root)
	assert_error_code(pack_err, OK, "构造测试房间 PackedScene 应成功")
	root.free()
	return packed


func _make_sample_definitions() -> Dictionary:
	return {
		"dialogues": {
			"base:greet": {
				"id": "base:greet",
				"nodes": {
					"start": {
						"speaker": "Guide",
						"text": "Welcome!",
						"actions": [
							{"action": "set_flag", "params": {"flag": "talked_guide", "value": true}},
						],
						"next": "",
					},
				},
			},
		},
		"quests": {
			"base:intro": {
				"id": "base:intro",
				"initial_stage": "idle",
				"stages": ["idle", "started", "done"],
				"rules": [
					{
						"id": "accept_intro",
						"from_stage": "idle",
						"event": "talk_guide",
						"to_stage": "started",
						"condition": {"type": "flag_equals", "flag": "talked_guide", "value": true},
						"actions": [
							{"action": "add_item", "params": {"item": "base:ticket", "count": 1}},
						],
					},
				],
			},
		},
	}


func _make_battle_request(encounter_id: String, mode_id: StringName = &"", enemy_hp: int = 5) -> BattleRequest:
	return BattleRequest.create(
		encounter_id,
		[{
			"id": "slime",
			"display_name": "Slime",
			"hp": enemy_hp,
			"max_hp": enemy_hp,
			"atk": 2,
			"def": 0,
			"exp_reward": 12,
			"gold_reward": 7,
		}],
		mode_id
	)


func _seed_hero(world: WorldState) -> void:
	var hero := CharacterRecord.create("hero", "Hero", 20, 20)
	hero.stats = {"atk": 10, "def": 2}
	assert_error_code(world.upsert_character(hero), OK, "写入初始主角应成功")
	assert_error_code(world.set_party_order(PackedStringArray(["hero"])), OK, "设置队伍顺序应成功")


func test_default_code_boot_runs_full_gameplay_and_save_loop() -> void:
	var host := _make_host("DefaultBootHost")
	var runtime := GameRuntime.new()
	host.add_child(runtime)

	assert_false(runtime.is_booted(), "默认 auto_boot_on_ready=false 时入树后不应提前启动")
	assert_eq(runtime.engine_host, null, "启动前 engine_host 应为 null")

	var booted_signals: Array[int] = [0]
	runtime.runtime_booted.connect(func() -> void:
		booted_signals[0] += 1
		assert_true(runtime.is_booted(), "runtime_booted 发出时 is_booted 应已为 true")
		assert_error_code(runtime.boot(), ERR_ALREADY_IN_USE, "runtime_booted 回调内重入 boot 应返回 ERR_ALREADY_IN_USE")
	)

	var mem := MemorySaveStorage.new()
	var cfg := RuntimeBootConfig.new()
	cfg.base_definitions = _make_sample_definitions()
	cfg.save_storage_set = ImplementationSet.new(mem)

	assert_error_code(runtime.boot(cfg), OK, "默认代码挂载 GameRuntime 启动应成功")
	assert_true(runtime.is_booted(), "启动后 is_booted 应为 true")
	assert_error_code(runtime.get_last_boot_error(), OK, "最后启动错误码应为 OK")
	assert_eq(booted_signals[0], 1, "runtime_booted 应精确触发一次")
	assert_true(runtime.engine_host != null and runtime.engine_host.is_started(), "EngineHost 应已锁定")
	assert_true(runtime.world_state != null and runtime.meta_profile != null, "L1 状态模型应就绪")
	assert_true(runtime.action_catalog != null and runtime.action_catalog.is_sealed(), "默认 ActionCatalog 应已封存")
	assert_true(runtime.content_registry != null and runtime.quest_runner != null and runtime.save_repository != null, "L1 内容/任务/存档应就绪")
	assert_true(runtime.focus != null and runtime.lifecycle != null and runtime.input != null and runtime.virtual_controls != null, "L2 焦点/生命周期/输入/虚拟触控应就绪")
	assert_true(runtime.audio != null and runtime.transition != null and runtime.camera != null and runtime.dialogue != null, "L2 音频/切场/相机/对话应就绪")
	assert_true(runtime.exploration != null and runtime.battle != null and runtime.gameplay_flow != null, "L3 探索/战斗/流程协调器应就绪")
	assert_true(runtime.rooms_container != null and runtime.battles_container != null and runtime.main_camera != null, "内置默认容器与相机应自动创建")

	# 1. 探索切图
	_seed_hero(runtime.world_state)
	var room_scene := _build_simple_room_scene(Vector2(64.0, 96.0), true)
	assert_error_code(runtime.exploration.register_map("village", room_scene), OK, "注册默认俯视地图应成功")
	var enter_err: Error = await runtime.exploration.enter_map("village", "default", {}, &"", 0.0)
	assert_error_code(enter_err, OK, "进入地图应成功")
	assert_eq(runtime.exploration.get_active_map_id(), "village", "当前活动地图应为 village")

	# 2. 对话与任务推进
	assert_error_code(runtime.dialogue.start_dialogue("base:greet", "start"), OK, "开启默认声明式对话应成功")
	assert_eq(runtime.dialogue.get_current_line().text, "Welcome!", "对话首行文本应匹配")
	assert_error_code(runtime.dialogue.advance(), OK, "推进结束对话应成功")
	assert_false(runtime.dialogue.is_active(), "对话结束后应非活动")
	assert_eq(runtime.world_state.get_flag("talked_guide", false), true, "对话进入动作应写入旗标")

	var q_res := runtime.quest_runner.dispatch_event("talk_guide")
	assert_true(bool(q_res["ok"]), "任务事件派发应成功")
	assert_eq(runtime.quest_runner.get_stage("base:intro"), "started", "任务应推进到 started")
	assert_eq(runtime.world_state.get_item_count("base:ticket"), 1, "任务奖励道具应入包")

	# 3. 经 GameplayFlowCoordinator 开战、胜利结算并自动恢复原房间
	var b_req := _make_battle_request("enc_slime")
	assert_error_code(runtime.gameplay_flow.start_encounter(b_req), OK, "经默认流程协调器开战应成功")
	assert_true(runtime.exploration.is_suspended(), "开战期间房间应已挂起")
	assert_true(runtime.battle.is_battle_active(), "战斗应处于活动态")
	var active_session := runtime.battle.get_active_session() as BulletTurnBattleSession
	assert_true(active_session != null, "默认战斗会话应为 BulletTurnBattleSession")
	assert_error_code(active_session.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK, "玩家攻击击败敌人应成功")
	assert_true(runtime.battle.poll_completion(), "战斗应完成并统一结算")
	assert_false(runtime.battle.is_battle_active(), "战后战斗应结束")
	assert_false(runtime.exploration.is_suspended(), "胜利后 GameplayFlowCoordinator 应自动恢复原房间")
	assert_eq(runtime.world_state.get_item_count("currency:gold"), 7, "战斗金币应正确结算")
	assert_eq(runtime.world_state.get_character("hero").xp, 12, "战斗经验应正确结算")

	# 4. 槽位与跨周目存读档
	assert_error_code(runtime.meta_profile.unlock_ending("ending_true"), OK, "写入跨周目结局应成功")
	var save_res := runtime.save_repository.save_slot("slot_1", runtime.world_state, runtime.quest_runner, runtime.content_registry)
	assert_true(save_res.ok, "槽位存档应成功")
	var meta_save := runtime.save_repository.save_meta_profile(runtime.meta_profile)
	assert_true(meta_save.ok, "跨周目档案保存应成功")

	assert_error_code(runtime.world_state.set_flag("talked_guide", false), OK, "临时改写内存旗标用于验证读档覆盖")
	var load_res := runtime.save_repository.load_slot("slot_1", runtime.world_state, runtime.quest_runner, runtime.content_registry)
	assert_true(load_res.ok, "槽位读档应成功")
	assert_eq(runtime.world_state.get_flag("talked_guide", false), true, "读档后世界旗标应还原")
	assert_eq(runtime.quest_runner.get_stage("base:intro"), "started", "读档后任务阶段应保持 started")


func test_prebuilt_scene_export_defaults_and_auto_boot_on_ready() -> void:
	var packed := ResourceLoader.load(_RUNTIME_SCENE_PATH) as PackedScene
	assert_true(packed != null and packed.can_instantiate(), "预制 game_runtime.tscn 应可加载并实例化")

	var host := _make_host("PrebuiltSceneHost")
	var runtime := packed.instantiate() as GameRuntime
	assert_true(runtime != null, "预制场景根节点应为 GameRuntime")
	assert_false(runtime.auto_boot_on_ready, "预制场景默认 auto_boot_on_ready 应为 false")

	var prebuilt_cam := runtime.get_node_or_null("MainCamera") as Camera2D
	assert_true(prebuilt_cam != null, "预制场景应自带 MainCamera")
	prebuilt_cam.zoom = Vector2(2.5, 2.5)
	runtime.auto_boot_on_ready = true
	runtime.save_dir = "user://runtime_test_auto_boot"

	var booted_count: Array[int] = [0]
	runtime.runtime_booted.connect(func() -> void: booted_count[0] += 1)
	host.add_child(runtime)

	assert_true(runtime.is_booted(), "勾选 auto_boot_on_ready 后入树 _ready 应自动启动成功")
	assert_eq(booted_count[0], 1, "自动启动应发射一次 runtime_booted")
	assert_eq(runtime.main_camera, prebuilt_cam, "未覆写时应绑定预制 MainCamera")
	assert_eq(prebuilt_cam.zoom, Vector2(2.5, 2.5), "绑定相机时应保留作者在编辑器预设的 zoom")
	assert_eq(runtime.camera.get_bound_camera(), prebuilt_cam, "CameraService 应绑定到预制 MainCamera")
	assert_error_code(runtime.boot(), ERR_ALREADY_IN_USE, "自动启动后再次手动 boot 应返回 ERR_ALREADY_IN_USE")

	# 验证默认虚拟触控已与 InputActionService 连通
	var pressed_actions: Array[StringName] = []
	runtime.input.action_pressed.connect(func(action: StringName, _ctx: StringName) -> void:
		pressed_actions.append(action)
	)
	runtime.virtual_controls.apply_safe_area_layout(Vector2(640.0, 360.0))
	var confirm_rect := runtime.virtual_controls.get_action_button_global_rect(InputActionService.ACTION_CONFIRM)
	var touch := InputEventScreenTouch.new()
	touch.index = 0
	touch.pressed = true
	touch.position = confirm_rect.get_center()
	assert_true(runtime.virtual_controls.feed_touch_event(touch), "默认虚拟触控确认键点击应被消费")
	assert_has(pressed_actions, InputActionService.ACTION_CONFIRM, "默认虚拟触控应直接驱动 InputActionService")


func test_external_containers_camera_overrides_and_optional_toggles() -> void:
	var packed := ResourceLoader.load(_RUNTIME_SCENE_PATH) as PackedScene
	var host := _make_host("ExternalBindingHost")

	var ext_rooms_path_node := Node2D.new()
	ext_rooms_path_node.name = "PathRooms"
	host.add_child(ext_rooms_path_node)

	var ext_rooms_cfg_node := Node2D.new()
	ext_rooms_cfg_node.name = "ConfigRooms"
	host.add_child(ext_rooms_cfg_node)

	var ext_battles := Node2D.new()
	ext_battles.name = "ExternalBattles"
	host.add_child(ext_battles)

	var ext_cam := Camera2D.new()
	ext_cam.name = "ExternalCamera"
	ext_cam.zoom = Vector2(3.0, 3.0)
	host.add_child(ext_cam)

	var runtime := packed.instantiate() as GameRuntime
	host.add_child(runtime)
	var prebuilt_cam := runtime.get_node("MainCamera") as Camera2D
	assert_true(prebuilt_cam.enabled, "启动前预制 MainCamera 默认启用")

	runtime.rooms_container_path = NodePath("../PathRooms")
	runtime.battles_container_path = NodePath("../ExternalBattles")
	runtime.main_camera_path = NodePath("../ExternalCamera")

	var cfg := RuntimeBootConfig.new()
	cfg.save_storage_set = ImplementationSet.new(MemorySaveStorage.new())
	cfg.rooms_container = ext_rooms_cfg_node # config 覆盖优先于 @export NodePath
	cfg.enable_virtual_controls = false
	cfg.enable_audio = false
	cfg.enable_transition = false
	cfg.enable_dialogue = false
	cfg.enable_gameplay_flow = false

	assert_error_code(runtime.boot(cfg), OK, "外部容器与相机覆写及裁剪开关启动应成功")
	assert_eq(runtime.rooms_container, ext_rooms_cfg_node, "config.rooms_container 优先级应高于 rooms_container_path")
	assert_eq(runtime.battles_container, ext_battles, "battles_container_path 应解析到外部节点")
	assert_eq(runtime.main_camera, ext_cam, "main_camera_path 应解析到外部 Camera2D")
	assert_eq(ext_cam.zoom, Vector2(3.0, 3.0), "外部 Camera2D 的预设 zoom 应保留")
	assert_false(prebuilt_cam.enabled, "使用外部相机时应自动停用未使用的预制 MainCamera 防止双相机冲突")
	assert_eq(runtime.virtual_controls, null, "关闭虚拟触控时 virtual_controls 应为 null")
	assert_eq(runtime.audio, null, "关闭音频时 audio 应为 null")
	assert_eq(runtime.transition, null, "关闭切场时 transition 应为 null")
	assert_eq(runtime.dialogue, null, "关闭对话时 dialogue 应为 null")
	assert_eq(runtime.gameplay_flow, null, "关闭流程协调器时 gameplay_flow 应为 null")

	# 另验：关闭相机服务时亦停用预制 MainCamera
	var runtime_no_cam := packed.instantiate() as GameRuntime
	host.add_child(runtime_no_cam)
	var prebuilt_cam_2 := runtime_no_cam.get_node("MainCamera") as Camera2D
	var cfg2 := RuntimeBootConfig.new()
	cfg2.save_storage_set = ImplementationSet.new(MemorySaveStorage.new())
	cfg2.enable_camera = false
	assert_error_code(runtime_no_cam.boot(cfg2), OK, "关闭相机服务启动应成功")
	assert_eq(runtime_no_cam.camera, null, "关闭相机服务时 camera 应为 null")
	assert_eq(runtime_no_cam.main_camera, null, "关闭相机服务时 main_camera 应为 null")
	assert_false(prebuilt_cam_2.enabled, "关闭相机服务时应停用预制 MainCamera")


func test_custom_implementation_sets_batch_lock_and_post_boot_cutoff() -> void:
	var host := _make_host("CustomSetsHost")
	var runtime := GameRuntime.new()
	host.add_child(runtime)

	var mem := MemorySaveStorage.new()
	var spy_cam := SpyCameraDriver.new()
	var cam_set := ImplementationSet.new(DefaultCameraDriver.new())
	assert_error_code(cam_set.add(&"spy", spy_cam), OK, "登记自定义相机驱动应成功")

	var decl_drv := DeclarativeDialogueDriver.new()
	var alt_dlg := AltDialogueDriver.new()
	var dlg_set := ImplementationSet.new(decl_drv)
	assert_error_code(dlg_set.add(&"alt", alt_dlg), OK, "登记自定义对话驱动应成功")

	var exp_set := ImplementationSet.new(TopDownExplorationMode.new())
	assert_error_code(exp_set.add(&"side_view", SideScrollExplorationMode.new()), OK, "登记横版探索模式应成功")

	var bat_set := ImplementationSet.new(BulletTurnBattleSession.new())
	assert_error_code(bat_set.add(&"minimal_duel", MinimalDuelBattleSession.new()), OK, "登记最小对决战斗模式应成功")

	var fixed_dmg := FixedDamageFormula.new()
	fixed_dmg.fixed_damage = 50
	var dmg_set := ImplementationSet.new(DamageFormulaPolicy.new())
	assert_error_code(dmg_set.add(&"fixed", fixed_dmg), OK, "登记自定义伤害公式应成功")

	var bonus_settle := BonusSettlementPolicy.new()
	var settle_set := ImplementationSet.new(BattleSettlementPolicy.new())
	assert_error_code(settle_set.add(&"bonus", bonus_settle), OK, "登记自定义结算策略应成功")

	var cfg := RuntimeBootConfig.new()
	cfg.base_definitions = _make_sample_definitions()
	cfg.save_storage_set = ImplementationSet.new(mem)
	cfg.camera_driver_set = cam_set
	cfg.initial_camera_driver_id = &"spy"
	cfg.dialogue_driver_set = dlg_set
	cfg.initial_dialogue_driver_id = &"alt"
	cfg.exploration_mode_set = exp_set
	cfg.battle_mode_set = bat_set
	cfg.damage_formula_set = dmg_set
	cfg.default_damage_formula_id = &"fixed"
	cfg.settlement_policy_set = settle_set
	cfg.default_settlement_policy_id = &"bonus"
	cfg.add_custom_action(
		"grant_badge",
		{"badge": {"type": "string", "required": true}},
		func(world: WorldState, params: Dictionary) -> Error:
			return world.set_flag("badge:" + String(params["badge"]), true)
	)

	assert_error_code(runtime.boot(cfg), OK, "整批注入全部 7 个自定义扩展清单启动应成功")
	assert_eq(spy_cam.bound_calls, 1, "初始自定义相机驱动应已绑定主相机")
	assert_eq(runtime.camera.get_active_driver(), spy_cam, "当前活动相机驱动应为 spy")

	# 验证初始对话驱动与默认 DeclarativeDialogueDriver 均可切回并直接使用 ContentRegistry
	assert_error_code(runtime.dialogue.start_dialogue("any", "start"), OK, "初始 alt 对话驱动应可用")
	assert_eq(runtime.dialogue.get_current_line().text, "AltDriverLine", "alt 对话行应匹配")
	assert_error_code(runtime.dialogue.advance(), OK, "结束 alt 对话应成功")
	assert_error_code(runtime.dialogue.select_driver(&""), OK, "切回默认声明式对话驱动应成功")
	assert_error_code(runtime.dialogue.start_dialogue("base:greet", "start"), OK, "自动注入 ContentRegistry 的默认驱动应立即可用")
	assert_eq(runtime.dialogue.get_current_line().text, "Welcome!", "声明式对话首行应匹配")
	assert_error_code(runtime.dialogue.advance(), OK, "结束声明式对话应成功")

	# 验证自定义横版探索与自定义最小对决 + 自定义伤害公式 + 自定义结算策略
	_seed_hero(runtime.world_state)
	var side_room := _build_simple_room_scene(Vector2(16.0, 24.0))
	assert_error_code(runtime.exploration.register_map("cave", side_room, &"side_view"), OK, "注册横版地图应成功")
	var enter_err: Error = await runtime.exploration.enter_map("cave", "default", {}, &"", 0.0)
	assert_error_code(enter_err, OK, "进入横版地图应成功")
	assert_eq(runtime.exploration.get_active_mode_id(), &"side_view", "活动探索模式应为 side_view")

	var req := _make_battle_request("duel_1", &"minimal_duel", 40)
	assert_error_code(runtime.gameplay_flow.start_encounter(req), OK, "开启最小对决战斗应成功")
	var duel := runtime.battle.get_active_session() as MinimalDuelBattleSession
	assert_true(duel != null, "活动战斗会话应为 MinimalDuelBattleSession")
	assert_error_code(duel.submit_duel_action(&"strike", 0), OK, "使用固定 50 伤害公式应一击击败 40 HP 敌人")
	assert_true(runtime.battle.poll_completion(), "战斗结算应成功")
	assert_eq(runtime.world_state.get_flag("custom_settled", false), true, "自定义结算策略应生效")

	# 验证自定义白名单动作可执行，且 ActionCatalog 已封存
	assert_error_code(runtime.action_catalog.execute("grant_badge", {"badge": "star"}, runtime.world_state), OK, "自定义动作应可执行")
	assert_eq(runtime.world_state.get_flag("badge:star", false), true, "自定义动作应修改世界状态")
	assert_error_code(
		runtime.action_catalog.register_action("late_act", {}, func(_w: WorldState, _p: Dictionary) -> Error: return OK),
		ERR_LOCKED,
		"启动后 ActionCatalog 应禁止继续登记动作"
	)

	# 验证 ADR-0007 一次性装配截止：所有服务与协调器在 boot 后禁止更换候选清单
	var fresh_host := EngineHost.new()
	host.add_child(fresh_host)
	var extra_cam := ImplementationSet.new(DefaultCameraDriver.new())
	var extra_dlg := ImplementationSet.new(DeclarativeDialogueDriver.new())
	var extra_exp := ImplementationSet.new(TopDownExplorationMode.new())
	var extra_bat := ImplementationSet.new(BulletTurnBattleSession.new())
	var extra_dmg := ImplementationSet.new(DamageFormulaPolicy.new())
	var extra_settle := ImplementationSet.new(BattleSettlementPolicy.new())
	assert_error_code(fresh_host.start([extra_cam, extra_dlg, extra_exp, extra_bat, extra_dmg, extra_settle]), OK, "锁定辅助清单用于拒绝测试")
	assert_error_code(runtime.camera.bind_driver_set(extra_cam), ERR_ALREADY_IN_USE, "启动后 CameraService 应拒绝换绑清单")
	assert_error_code(runtime.dialogue.bind_driver_set(extra_dlg), ERR_ALREADY_IN_USE, "启动后 DialogueService 应拒绝换绑清单")
	assert_error_code(runtime.exploration.bind_mode_set(extra_exp), ERR_ALREADY_IN_USE, "启动后 ExplorationRunner 应拒绝换绑清单")
	assert_error_code(runtime.battle.bind_battle_mode_set(extra_bat), ERR_ALREADY_IN_USE, "启动后 BattleRunner 应拒绝换绑玩法清单")
	assert_error_code(runtime.battle.bind_damage_formula_set(extra_dmg), ERR_ALREADY_IN_USE, "启动后 BattleRunner 应拒绝换绑公式清单")
	assert_error_code(runtime.battle.bind_settlement_policy_set(extra_settle), ERR_ALREADY_IN_USE, "启动后 BattleRunner 应拒绝换绑结算清单")


func test_boot_failures_rollback_cleanly_and_support_retry() -> void:
	# 1. 离树节点禁止启动
	var detached := GameRuntime.new()
	assert_error_code(detached.boot(), ERR_UNAVAILABLE, "未入树节点调用 boot 应返回 ERR_UNAVAILABLE")
	detached.free()

	var host := _make_host("FailureRollbackHost")
	var runtime := GameRuntime.new()
	host.add_child(runtime)

	var booted_calls: Array[int] = [0]
	runtime.runtime_booted.connect(func() -> void: booted_calls[0] += 1)

	# 2. 阶段 1 失败：非法 save_dir / 非法 engine_version / 选项冲突 / 容器碰撞 / 已释放外部节点 / 无效 custom_actions
	var bad_save := RuntimeBootConfig.new()
	bad_save.save_dir = "relative/path/not_allowed"
	assert_error_code(runtime.boot(bad_save), ERR_INVALID_PARAMETER, "裸相对存档路径应在阶段 1 失败")
	assert_false(runtime.is_booted(), "失败后不应标记 booted")
	assert_eq(runtime.get_child_count(), 0, "阶段 1 失败不应残留任何子节点")
	assert_true(runtime.get_boot_diagnostics().size() > 0, "失败后应记录结构化诊断")

	var bad_ver := RuntimeBootConfig.new()
	bad_ver.engine_version = "not-a-semver"
	bad_ver.save_storage_set = ImplementationSet.new(MemorySaveStorage.new())
	assert_error_code(runtime.boot(bad_ver), ERR_INVALID_PARAMETER, "非法语义化版本号应失败")

	var bad_conflict := RuntimeBootConfig.new()
	bad_conflict.enable_camera = false
	bad_conflict.camera_driver_set = ImplementationSet.new(DefaultCameraDriver.new())
	assert_error_code(runtime.boot(bad_conflict), ERR_INVALID_PARAMETER, "关闭相机同时传 camera_driver_set 应失败")

	var bad_init_id := RuntimeBootConfig.new()
	bad_init_id.default_exploration_mode_id = &"side_view"
	assert_error_code(runtime.boot(bad_init_id), ERR_INVALID_PARAMETER, "未传清单却指定非空默认模式 ID 应失败")

	var shared_node := Node2D.new()
	host.add_child(shared_node)
	var bad_collide := RuntimeBootConfig.new()
	bad_collide.rooms_container = shared_node
	bad_collide.battles_container = shared_node
	assert_error_code(runtime.boot(bad_collide), ERR_INVALID_PARAMETER, "rooms 与 battles 指向同一节点应失败")

	var freed_node := Node2D.new()
	var bad_freed := RuntimeBootConfig.new()
	bad_freed.rooms_container = freed_node
	freed_node.free()
	assert_error_code(runtime.boot(bad_freed), ERR_INVALID_PARAMETER, "传入已释放的外部容器节点应被捕获拒绝")

	var bad_action := RuntimeBootConfig.new()
	bad_action.save_storage_set = ImplementationSet.new(MemorySaveStorage.new())
	bad_action.custom_actions = [{"name": "set_flag", "schema": {}, "handler": func(_w: WorldState, _p: Dictionary) -> Error: return OK}]
	assert_error_code(runtime.boot(bad_action), ERR_ALREADY_EXISTS, "自定义动作与内置动作重名应失败")

	# 2.5 P2-1 与 P2-3：纯空白 save_dir / engine_version 与相机容器重合/子树包含均在阶段 1 拦截
	var ws_save := RuntimeBootConfig.new()
	ws_save.save_dir = "   "
	assert_error_code(runtime.boot(ws_save), ERR_INVALID_PARAMETER, "纯空白 save_dir 不得静默回退默认目录")

	var ws_ver := RuntimeBootConfig.new()
	ws_ver.save_storage_set = ImplementationSet.new(MemorySaveStorage.new())
	ws_ver.engine_version = "   "
	assert_error_code(runtime.boot(ws_ver), ERR_INVALID_PARAMETER, "纯空白 engine_version 不得静默回退默认版本")

	var lead_ws_ver := RuntimeBootConfig.new()
	lead_ws_ver.save_storage_set = ImplementationSet.new(MemorySaveStorage.new())
	lead_ws_ver.engine_version = " 1.0.0 "
	assert_error_code(runtime.boot(lead_ws_ver), ERR_INVALID_PARAMETER, "含前后空白的 engine_version 应显式拒绝")

	var cam_collision := Camera2D.new()
	var cam_child_container := Node2D.new()
	cam_collision.add_child(cam_child_container)
	host.add_child(cam_collision)

	var bad_cam_eq := RuntimeBootConfig.new()
	bad_cam_eq.save_storage_set = ImplementationSet.new(MemorySaveStorage.new())
	bad_cam_eq.main_camera = cam_collision
	bad_cam_eq.rooms_container = cam_collision
	assert_error_code(runtime.boot(bad_cam_eq), ERR_INVALID_PARAMETER, "rooms_container 与 main_camera 重合应在阶段 1 拒绝")

	var bad_cam_sub := RuntimeBootConfig.new()
	bad_cam_sub.save_storage_set = ImplementationSet.new(MemorySaveStorage.new())
	bad_cam_sub.main_camera = cam_collision
	bad_cam_sub.battles_container = cam_child_container
	assert_error_code(runtime.boot(bad_cam_sub), ERR_INVALID_PARAMETER, "battles_container 位于 main_camera 子树下应在阶段 1 拒绝")

	# R2 P2：代码挂载 GameRuntime.new() 位于 Camera2D 子树下且未外部覆写容器时，阶段 1 同样必须拦截
	var nested_rt := GameRuntime.new()
	cam_collision.add_child(nested_rt)
	var bad_nested_cam := RuntimeBootConfig.new()
	bad_nested_cam.save_storage_set = ImplementationSet.new(MemorySaveStorage.new())
	bad_nested_cam.main_camera = cam_collision
	assert_error_code(nested_rt.boot(bad_nested_cam), ERR_INVALID_PARAMETER, "GameRuntime.new() 位于 main_camera 子树下且将新建内置容器时应在阶段 1 拒绝")
	assert_eq(nested_rt.get_child_count(), 0, "嵌套于相机子树下预检失败后不得创建任何子节点")

	# 3. 阶段 2 失败：传入已被外部锁定的 ImplementationSet
	var ext_host := EngineHost.new()
	host.add_child(ext_host)
	var prelocked := ImplementationSet.new(MemorySaveStorage.new())
	assert_error_code(ext_host.start([prelocked]), OK, "外部锁定测试清单")
	var bad_locked := RuntimeBootConfig.new()
	bad_locked.save_storage_set = prelocked
	assert_error_code(runtime.boot(bad_locked), ERR_ALREADY_IN_USE, "传入已锁定清单应由 EngineHost.start 原子拒绝")
	assert_eq(runtime.get_child_count(), 0, "阶段 2 失败应回滚清理临时 EngineHost 子节点")

	# 4. 阶段 3 失败：锁后契约校验失败（非法 SaveStorageContract）与不存在的 default_battle_mode_id，均须零外部副作用且可重配置重试
	var ext_cam := Camera2D.new()
	ext_cam.zoom = Vector2(2.0, 2.0)
	host.add_child(ext_cam)
	var spy_cam := SpyCameraDriver.new()
	var bad_storage_cfg := RuntimeBootConfig.new()
	bad_storage_cfg.save_storage_set = ImplementationSet.new(InvalidBackendStub.new())
	bad_storage_cfg.main_camera = ext_cam
	bad_storage_cfg.camera_driver_set = ImplementationSet.new(spy_cam)
	assert_error_code(runtime.boot(bad_storage_cfg), ERR_INVALID_DATA, "不满足 SaveStorageContract 的后端应在阶段 3 回滚")
	assert_eq(runtime.get_child_count(), 0, "阶段 3 回滚后不应残留任何新建子节点")
	assert_eq(spy_cam.bound_calls, 0, "阶段 3 回滚不得提前触发外部相机绑定副作用")

	var spy_cam_2 := SpyCameraDriver.new()
	var untouched_decl := DeclarativeDialogueDriver.new()
	var bad_battle_id_cfg := RuntimeBootConfig.new()
	bad_battle_id_cfg.save_storage_set = ImplementationSet.new(MemorySaveStorage.new())
	bad_battle_id_cfg.main_camera = ext_cam
	bad_battle_id_cfg.camera_driver_set = ImplementationSet.new(spy_cam_2)
	bad_battle_id_cfg.dialogue_driver_set = ImplementationSet.new(untouched_decl)
	bad_battle_id_cfg.battle_mode_set = ImplementationSet.new(BulletTurnBattleSession.new())
	bad_battle_id_cfg.default_battle_mode_id = &"nonexistent_mode"
	assert_error_code(runtime.boot(bad_battle_id_cfg), ERR_DOES_NOT_EXIST, "不存在的 default_battle_mode_id 应在阶段 3 回滚")
	assert_false(runtime.is_booted(), "阶段 3 失败后不应标记 booted")
	assert_eq(runtime.get_child_count(), 0, "阶段 3 失败后应清空全部临时节点")
	assert_eq(spy_cam_2.bound_calls, 0, "战斗绑定失败时不得提前触碰外部相机")
	assert_eq(booted_calls[0], 0, "历次失败均不得发射 runtime_booted")

	# 验证回滚后使用全新合法配置可在同一 GameRuntime 实例重试成功
	var good_cfg := RuntimeBootConfig.new()
	good_cfg.save_storage_set = ImplementationSet.new(MemorySaveStorage.new())
	good_cfg.main_camera = ext_cam
	assert_error_code(runtime.boot(good_cfg), OK, "修正配置后重试 boot 应成功")
	assert_true(runtime.is_booted(), "重试成功后 is_booted 应为 true")
	assert_eq(booted_calls[0], 1, "重试成功后应发出一次 runtime_booted")


func test_multi_instance_isolation_reparent_and_permanent_destruction() -> void:
	var host := _make_host("IsolationAndLifecycleHost")

	# 1. 双实例运行状态、服务实例与独立内存存储后端隔离
	var rt_a := GameRuntime.new()
	var rt_b := GameRuntime.new()
	host.add_child(rt_a)
	host.add_child(rt_b)

	var cfg_a := RuntimeBootConfig.new()
	cfg_a.save_storage_set = ImplementationSet.new(MemorySaveStorage.new())
	var cfg_b := RuntimeBootConfig.new()
	cfg_b.save_storage_set = ImplementationSet.new(MemorySaveStorage.new())
	assert_error_code(rt_a.boot(cfg_a), OK, "实例 A 启动应成功")
	assert_error_code(rt_b.boot(cfg_b), OK, "实例 B 启动应成功")

	assert_error_code(rt_a.world_state.set_flag("owner", "A"), OK, "写入实例 A 旗标")
	assert_eq(rt_b.world_state.get_flag("owner", "none"), "none", "实例 B 不应受实例 A 状态污染")
	assert_ne(rt_a.focus.push_context(&"menu"), 0, "实例 A 压栈焦点")
	assert_eq(rt_b.focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT, "实例 B 焦点栈应保持独立")
	rt_a.lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	assert_true(rt_a.lifecycle.is_in_background(), "实例 A 应已进入后台态")
	assert_false(rt_b.lifecycle.is_in_background(), "实例 B 生命周期状态应保持独立")
	rt_a.lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	rt_a.lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	assert_true(rt_a.lifecycle.is_foreground_active(), "恢复前台后实例 A 应重新接收输入")

	# 2. 临时离树重挂后恢复输入与虚拟触控链路
	host.remove_child(rt_a)
	host.add_child(rt_a)
	assert_true(rt_a.is_booted(), "临时离树重挂不应重置 booted 状态")
	var seen_ctx: Array[StringName] = []
	rt_a.input.action_pressed.connect(func(_act: StringName, ctx: StringName) -> void:
		seen_ctx.append(ctx)
	)
	rt_a.virtual_controls.apply_safe_area_layout(Vector2(640.0, 360.0))
	var rect := rt_a.virtual_controls.get_action_button_global_rect(InputActionService.ACTION_CONFIRM)
	var touch := InputEventScreenTouch.new()
	touch.index = 1
	touch.pressed = true
	touch.position = rect.get_center()
	assert_true(rt_a.virtual_controls.feed_touch_event(touch), "重挂后虚拟触控应恢复上报至 InputActionService")
	assert_has(seen_ctx, &"menu", "重挂后 InputActionService 应恢复读取 FocusStackService 当前上下文")

	# 3. 永久销毁使用外部容器与外部相机的 GameRuntime，验证房间、战斗、相机边界与抖动偏移均被清理
	var ext_rooms := Node2D.new()
	var ext_battles := Node2D.new()
	var ext_cam := Camera2D.new()
	host.add_child(ext_rooms)
	host.add_child(ext_battles)
	host.add_child(ext_cam)

	var rt_c := GameRuntime.new()
	host.add_child(rt_c)
	var bounds_spy := BoundsSpyCameraDriver.new()
	var cam_set_c := ImplementationSet.new(bounds_spy)
	var cfg_c := RuntimeBootConfig.new()
	cfg_c.save_storage_set = ImplementationSet.new(MemorySaveStorage.new())
	cfg_c.camera_driver_set = cam_set_c
	cfg_c.rooms_container = ext_rooms
	cfg_c.battles_container = ext_battles
	cfg_c.main_camera = ext_cam
	assert_error_code(rt_c.boot(cfg_c), OK, "实例 C 启动应成功")
	assert_true(ext_cam.top_level, "绑定自定义相机驱动后外部相机 top_level 应已生效")

	_seed_hero(rt_c.world_state)
	var room_scene := _build_simple_room_scene(Vector2(40.0, 40.0), true)
	assert_error_code(rt_c.exploration.register_map("hall", room_scene), OK, "注册带边界房间")
	var enter_err: Error = await rt_c.exploration.enter_map("hall", "default", {}, &"", 0.0)
	assert_error_code(enter_err, OK, "进入房间应成功")
	assert_eq(ext_rooms.get_child_count(), 1, "外部房间容器应挂载活动房间")
	assert_eq(ext_cam.limit_right, 640, "相机边界应已应用")

	assert_error_code(rt_c.camera.trigger_shake(8.0, 1.0), OK, "触发相机抖动")
	rt_c.camera.step(0.05)
	assert_error_code(rt_c.gameplay_flow.start_encounter(_make_battle_request("enc_destroy")), OK, "开启活动战斗")
	assert_eq(ext_battles.get_child_count(), 1, "外部战斗容器应挂载活动战斗场地")

	rt_c.queue_free()
	var tree := Engine.get_main_loop() as SceneTree
	await tree.process_frame
	await tree.process_frame

	assert_false(is_instance_valid(rt_c), "实例 C 应已永久销毁")
	assert_eq(ext_rooms.get_child_count(), 0, "永久销毁后外部房间容器不得残留无人管理房间")
	assert_eq(ext_battles.get_child_count(), 0, "永久销毁后外部战斗容器不得残留活动场地")
	assert_eq(ext_cam.limit_right, DefaultCameraDriver.DEFAULT_LIMIT, "永久销毁后应恢复外部相机的默认边界")
	assert_eq(ext_cam.offset, Vector2.ZERO, "永久销毁后应归零外部相机残余抖动偏移")
	assert_false(ext_cam.top_level, "永久销毁后应对称触发 on_camera_unbound 并还原外部相机 top_level")
	assert_eq(bounds_spy.events, ["bounds_cleared", "bound", "bounds_cleared", "unbound"], "逆序析构必须先由 ExplorationRunner 清理边界，再由 CameraUnbindGuard 解绑外部相机")


func test_boot_callback_reentry_reparent_free_freed_getters_and_flow_order() -> void:
	var host := _make_host("CallbackAndGuardsHost")

	# 1. boot() 期间回调触发同步重入（返回 ERR_BUSY）与离树重挂（中止回滚返回 ERR_UNAVAILABLE，绝不交付断链运行时）
	var rt_reparent := GameRuntime.new()
	host.add_child(rt_reparent)
	var reentry_err: Array[Error] = [OK]
	var reparent_driver := SpyCameraDriver.new()
	reparent_driver.on_bound_hook = func(_cam: Camera2D) -> void:
		reentry_err[0] = rt_reparent.boot()
		host.remove_child(rt_reparent)
		host.add_child(rt_reparent)
	var reparent_cfg := RuntimeBootConfig.new()
	reparent_cfg.save_storage_set = ImplementationSet.new(MemorySaveStorage.new())
	reparent_cfg.camera_driver_set = ImplementationSet.new(reparent_driver)
	assert_error_code(rt_reparent.boot(reparent_cfg), ERR_UNAVAILABLE, "boot 期间离树重挂必须中止并回滚")
	assert_error_code(reentry_err[0], ERR_BUSY, "boot 期间同步重入必须返回 ERR_BUSY")
	assert_false(rt_reparent.is_booted(), "中止回滚后不得标记 booted")
	assert_eq(rt_reparent.get_child_count(), 0, "中止回滚后不得残留子节点")
	assert_eq(reparent_driver.unbound_calls, 1, "中止回滚时应对称解绑相机驱动")

	# 2. boot() 期间回调触发 queue_free(self) 或外部相机同步 free() 时安全回滚返回 ERR_UNAVAILABLE，无报错零泄漏
	var rt_qfree := GameRuntime.new()
	host.add_child(rt_qfree)
	var qfree_driver := SpyCameraDriver.new()
	qfree_driver.on_bound_hook = func(_cam: Camera2D) -> void:
		if is_instance_valid(rt_qfree):
			rt_qfree.queue_free()
	var qfree_cfg := RuntimeBootConfig.new()
	qfree_cfg.save_storage_set = ImplementationSet.new(MemorySaveStorage.new())
	qfree_cfg.camera_driver_set = ImplementationSet.new(qfree_driver)
	assert_error_code(rt_qfree.boot(qfree_cfg), ERR_UNAVAILABLE, "boot 期间回调 queue_free(self) 应安全中止回滚并返回 ERR_UNAVAILABLE")
	assert_false(rt_qfree.is_booted(), "排删中止后不得标记 booted")
	assert_eq(rt_qfree.get_child_count(), 0, "排删中止回滚后不得残留临时子节点")
	assert_eq(qfree_driver.unbound_calls, 1, "排删中止回滚时应对称解绑相机驱动")

	var ext_cam_zoom_free := Camera2D.new()
	ext_cam_zoom_free.zoom = Vector2(2.0, 2.0)
	host.add_child(ext_cam_zoom_free)
	var rt_zoom_free := GameRuntime.new()
	host.add_child(rt_zoom_free)
	var zoom_free_driver := SpyCameraDriver.new()
	zoom_free_driver.on_zoom_hook = func() -> void:
		if is_instance_valid(ext_cam_zoom_free):
			ext_cam_zoom_free.free()
	var zoom_free_cfg := RuntimeBootConfig.new()
	zoom_free_cfg.save_storage_set = ImplementationSet.new(MemorySaveStorage.new())
	zoom_free_cfg.main_camera = ext_cam_zoom_free
	zoom_free_cfg.camera_driver_set = ImplementationSet.new(zoom_free_driver)
	assert_error_code(rt_zoom_free.boot(zoom_free_cfg), ERR_UNAVAILABLE, "set_zoom 回调释放外部相机后应立即中止回滚")
	assert_false(rt_zoom_free.is_booted(), "外部相机失效回滚后不得标记 booted")
	assert_eq(rt_zoom_free.get_child_count(), 0, "外部相机失效回滚后不得残留临时子节点")
	assert_eq(zoom_free_driver.bound_calls, 0, "外部相机已失效时不得继续调用 bind_camera")

	# 2.5 R2 P1：代码挂载 GameRuntime.new() 在 on_camera_bound 回调中同步释放内置新建 MainCamera 或 Services/CameraService 时，回滚不得因强类型 previously freed 报错中断
	var rt_builtin_cam_free := GameRuntime.new()
	host.add_child(rt_builtin_cam_free)
	var builtin_cam_free_driver := SpyCameraDriver.new()
	builtin_cam_free_driver.on_bound_hook = func(cam: Camera2D) -> void:
		if is_instance_valid(cam):
			cam.free()
	var builtin_cam_free_cfg := RuntimeBootConfig.new()
	builtin_cam_free_cfg.save_storage_set = ImplementationSet.new(MemorySaveStorage.new())
	builtin_cam_free_cfg.camera_driver_set = ImplementationSet.new(builtin_cam_free_driver)
	assert_error_code(rt_builtin_cam_free.boot(builtin_cam_free_cfg), ERR_UNAVAILABLE, "on_camera_bound 释放内置新建 MainCamera 后应完整回滚并返回 ERR_UNAVAILABLE")
	assert_false(rt_builtin_cam_free.is_booted(), "内置相机释放回滚后不得标记 booted")
	assert_eq(rt_builtin_cam_free.get_child_count(), 0, "内置相机释放回滚后不得残留 EngineHost/Rooms/Battles 等子节点")

	var rt_svc_free := GameRuntime.new()
	host.add_child(rt_svc_free)
	var svc_free_driver := SpyCameraDriver.new()
	svc_free_driver.on_zoom_hook = func() -> void:
		var services_node := rt_svc_free.get_node_or_null("Services")
		if is_instance_valid(services_node):
			services_node.free()
	var svc_free_cfg := RuntimeBootConfig.new()
	svc_free_cfg.save_storage_set = ImplementationSet.new(MemorySaveStorage.new())
	svc_free_cfg.camera_driver_set = ImplementationSet.new(svc_free_driver)
	assert_error_code(rt_svc_free.boot(svc_free_cfg), ERR_UNAVAILABLE, "set_zoom 回调释放 Services 后应完整回滚并返回 ERR_UNAVAILABLE")
	assert_false(rt_svc_free.is_booted(), "Services 释放回滚后不得标记 booted")
	assert_eq(rt_svc_free.get_child_count(), 0, "Services 释放回滚后不得残留任何临时子节点")

	# 3. 外部节点释放后只读属性 getter 安全返回 null，不泄露 <Freed Object>
	var ext_rooms := Node2D.new()
	var ext_battles := Node2D.new()
	var ext_cam := Camera2D.new()
	host.add_child(ext_rooms)
	host.add_child(ext_battles)
	host.add_child(ext_cam)

	var rt_getters := GameRuntime.new()
	host.add_child(rt_getters)
	var cfg_g := RuntimeBootConfig.new()
	cfg_g.save_storage_set = ImplementationSet.new(MemorySaveStorage.new())
	cfg_g.rooms_container = ext_rooms
	cfg_g.battles_container = ext_battles
	cfg_g.main_camera = ext_cam
	assert_error_code(rt_getters.boot(cfg_g), OK, "绑定外部节点启动应成功")
	ext_cam.free()
	ext_rooms.free()
	ext_battles.free()
	assert_eq(rt_getters.main_camera, null, "外部相机释放后 main_camera getter 应安全返回 null")
	assert_eq(rt_getters.rooms_container, null, "外部房间容器释放后 rooms_container getter 应安全返回 null")
	assert_eq(rt_getters.battles_container, null, "外部战斗容器释放后 battles_container getter 应安全返回 null")

	# 4. 临时离树重挂触发 state_cleared 回调将自身排删时，不得再为虚拟触控建立新绑定
	var rt_reattach := GameRuntime.new()
	host.add_child(rt_reattach)
	var cfg_r := RuntimeBootConfig.new()
	cfg_r.save_storage_set = ImplementationSet.new(MemorySaveStorage.new())
	assert_error_code(rt_reattach.boot(cfg_r), OK, "重挂防悬挂测试启动应成功")
	host.remove_child(rt_reattach)
	var qfree_on_clear: Array[bool] = [true]
	rt_reattach.input.state_cleared.connect(func() -> void:
		if qfree_on_clear[0] and is_instance_valid(rt_reattach):
			qfree_on_clear[0] = false
			rt_reattach.queue_free()
	)
	host.add_child(rt_reattach)
	assert_true(rt_reattach.is_queued_for_deletion(), "state_cleared 回调已将实例标记为排删")
	var pressed_after_qfree: Array[StringName] = []
	rt_reattach.input.action_pressed.connect(func(act: StringName, _ctx: StringName) -> void:
		pressed_after_qfree.append(act)
	)
	rt_reattach.virtual_controls.apply_safe_area_layout(Vector2(640.0, 360.0))
	var touch := InputEventScreenTouch.new()
	touch.index = 0
	touch.pressed = true
	touch.position = rt_reattach.virtual_controls.get_action_button_global_rect(InputActionService.ACTION_CONFIRM).get_center()
	rt_reattach.virtual_controls.feed_touch_event(touch)
	assert_eq(pressed_after_qfree.size(), 0, "重挂回调中排删自身后不得再为虚拟触控建立输入连接")
	var tree := Engine.get_main_loop() as SceneTree
	await tree.process_frame
	await tree.process_frame
	assert_false(is_instance_valid(rt_reattach), "排删的重挂实例应正常销毁")
	assert_false(is_instance_valid(rt_qfree), "boot 回调排删的实例应正常销毁")

	# 5. GameplayFlowCoordinator 先序保证：游戏在 boot() 后监听 battle_finished，胜利时立即可见已恢复房间，战败时可见仍挂起
	var rt_flow := GameRuntime.new()
	host.add_child(rt_flow)
	var cfg_f := RuntimeBootConfig.new()
	cfg_f.save_storage_set = ImplementationSet.new(MemorySaveStorage.new())
	assert_error_code(rt_flow.boot(cfg_f), OK, "流程先序测试启动应成功")
	_seed_hero(rt_flow.world_state)
	var room := _build_simple_room_scene(Vector2(32.0, 32.0))
	assert_error_code(rt_flow.exploration.register_map("field", room), OK, "注册测试房间")
	var ent_err: Error = await rt_flow.exploration.enter_map("field", "default", {}, &"", 0.0)
	assert_error_code(ent_err, OK, "进入房间应成功")

	var observed_suspended_on_finish: Array[bool] = []
	rt_flow.battle.battle_finished.connect(func(_res: BattleResult) -> void:
		observed_suspended_on_finish.append(rt_flow.exploration.is_suspended())
	)
	assert_error_code(rt_flow.gameplay_flow.start_encounter(_make_battle_request("enc_order_win")), OK, "开战应成功")
	var sess := rt_flow.battle.get_active_session() as BulletTurnBattleSession
	assert_error_code(sess.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK, "击败敌人")
	assert_true(rt_flow.battle.poll_completion(), "应完成结算")
	assert_eq(observed_suspended_on_finish, [false], "游戏在 boot 后监听 battle_finished 时，胜利分支应已观察到房间恢复完毕")


func test_local_file_save_directory_isolation_and_restart_recovery() -> void:
	var host := _make_host("LocalSaveIsolationHost")
	var dir_a := _make_temp_save_dir("profile_a")
	var dir_b := _make_temp_save_dir("profile_b")
	var dir_shared := _make_temp_save_dir("shared")

	# 1. 两个实例使用真实 LocalFileSaveStorage 与各自独立稳定目录：槽位与跨周目档案互不串扰
	var rt_a := GameRuntime.new()
	var rt_b := GameRuntime.new()
	host.add_child(rt_a)
	host.add_child(rt_b)

	var cfg_a := RuntimeBootConfig.new()
	cfg_a.base_definitions = _make_sample_definitions()
	cfg_a.save_dir = dir_a
	var cfg_b := RuntimeBootConfig.new()
	cfg_b.base_definitions = _make_sample_definitions()
	cfg_b.save_dir = dir_b
	assert_error_code(rt_a.boot(cfg_a), OK, "真实本地存档实例 A 启动应成功")
	assert_error_code(rt_b.boot(cfg_b), OK, "真实本地存档实例 B 启动应成功")

	assert_error_code(rt_a.world_state.set_flag("talked_guide", true), OK, "写入实例 A 剧情旗标")
	assert_error_code(rt_a.world_state.set_flag("profile", "alpha"), OK, "写入实例 A 标识")
	assert_true(bool(rt_a.quest_runner.dispatch_event("talk_guide")["ok"]), "推进实例 A 任务")
	assert_error_code(rt_a.meta_profile.unlock_ending("ending_alpha"), OK, "写入实例 A 跨周目结局")
	assert_error_code(rt_a.meta_profile.increment_counter("clears", 3), OK, "递增实例 A 跨周目计数")

	assert_error_code(rt_b.world_state.set_flag("profile", "beta"), OK, "写入实例 B 标识")
	assert_error_code(rt_b.world_state.add_item("base:gem", 5), OK, "写入实例 B 道具")
	assert_error_code(rt_b.meta_profile.unlock_ending("ending_beta"), OK, "写入实例 B 跨周目结局")
	assert_error_code(rt_b.meta_profile.increment_counter("clears", 9), OK, "递增实例 B 跨周目计数")

	assert_true(rt_a.save_repository.save_slot("slot_1", rt_a.world_state, rt_a.quest_runner, rt_a.content_registry).ok, "保存实例 A 槽位 1")
	assert_true(rt_a.save_repository.save_meta_profile(rt_a.meta_profile).ok, "保存实例 A 跨周目档案")
	assert_true(rt_b.save_repository.save_slot("slot_1", rt_b.world_state, rt_b.quest_runner, rt_b.content_registry).ok, "保存实例 B 槽位 1")
	assert_true(rt_b.save_repository.save_meta_profile(rt_b.meta_profile).ok, "保存实例 B 跨周目档案")

	# 2. 销毁两实例并重新创建，验证原稳定目录可各自完整恢复槽位与跨周目记录
	rt_a.queue_free()
	rt_b.queue_free()
	var tree := Engine.get_main_loop() as SceneTree
	await tree.process_frame
	await tree.process_frame
	assert_false(is_instance_valid(rt_a), "旧实例 A 应已销毁")
	assert_false(is_instance_valid(rt_b), "旧实例 B 应已销毁")

	var rt_a2 := GameRuntime.new()
	var rt_b2 := GameRuntime.new()
	host.add_child(rt_a2)
	host.add_child(rt_b2)
	var cfg_a2 := RuntimeBootConfig.new()
	cfg_a2.base_definitions = _make_sample_definitions()
	cfg_a2.save_dir = dir_a
	var cfg_b2 := RuntimeBootConfig.new()
	cfg_b2.base_definitions = _make_sample_definitions()
	cfg_b2.save_dir = dir_b
	assert_error_code(rt_a2.boot(cfg_a2), OK, "重建实例 A 启动应成功")
	assert_error_code(rt_b2.boot(cfg_b2), OK, "重建实例 B 启动应成功")

	assert_true(rt_a2.save_repository.load_slot("slot_1", rt_a2.world_state, rt_a2.quest_runner, rt_a2.content_registry).ok, "实例 A2 恢复槽位 1")
	assert_true(rt_a2.save_repository.load_meta_profile(rt_a2.meta_profile).ok, "实例 A2 恢复跨周目档案")
	assert_true(rt_b2.save_repository.load_slot("slot_1", rt_b2.world_state, rt_b2.quest_runner, rt_b2.content_registry).ok, "实例 B2 恢复槽位 1")
	assert_true(rt_b2.save_repository.load_meta_profile(rt_b2.meta_profile).ok, "实例 B2 恢复跨周目档案")

	assert_eq(rt_a2.world_state.get_flag("profile", ""), "alpha", "目录 A 应恢复 alpha 剧情状态")
	assert_eq(rt_a2.quest_runner.get_stage("base:intro"), "started", "目录 A 应恢复任务阶段")
	assert_eq(rt_a2.world_state.get_item_count("base:ticket"), 1, "目录 A 应恢复任务奖励道具")
	assert_eq(rt_a2.world_state.get_item_count("base:gem"), 0, "目录 A 不得混入目录 B 道具")
	assert_true(rt_a2.meta_profile.has_ending("ending_alpha"), "目录 A 应恢复 ending_alpha")
	assert_false(rt_a2.meta_profile.has_ending("ending_beta"), "目录 A 不得混入 ending_beta")
	assert_eq(rt_a2.meta_profile.get_counter("clears"), 3, "目录 A 应恢复跨周目计数 3")

	assert_eq(rt_b2.world_state.get_flag("profile", ""), "beta", "目录 B 应恢复 beta 剧情状态")
	assert_eq(rt_b2.quest_runner.get_stage("base:intro"), "idle", "目录 B 任务阶段应保持 idle")
	assert_eq(rt_b2.world_state.get_item_count("base:gem"), 5, "目录 B 应恢复 5 颗宝石")
	assert_true(rt_b2.meta_profile.has_ending("ending_beta"), "目录 B 应恢复 ending_beta")
	assert_false(rt_b2.meta_profile.has_ending("ending_alpha"), "目录 B 不得混入 ending_alpha")
	assert_eq(rt_b2.meta_profile.get_counter("clears"), 9, "目录 B 应恢复跨周目计数 9")

	# 3. 明确验证共享同一持久化目录时的契约边界：内存状态独立，磁盘文件按同一目录共享读写
	var rt_s1 := GameRuntime.new()
	var rt_s2 := GameRuntime.new()
	host.add_child(rt_s1)
	host.add_child(rt_s2)
	var cfg_s1 := RuntimeBootConfig.new()
	cfg_s1.save_dir = dir_shared
	var cfg_s2 := RuntimeBootConfig.new()
	cfg_s2.save_dir = dir_shared
	assert_error_code(rt_s1.boot(cfg_s1), OK, "共享目录实例 1 启动应成功")
	assert_error_code(rt_s2.boot(cfg_s2), OK, "共享目录实例 2 启动应成功")

	assert_error_code(rt_s1.world_state.set_flag("shared_flag", "from_s1"), OK, "写入共享目录实例 1 内存旗标")
	assert_eq(rt_s2.world_state.get_flag("shared_flag", "none"), "none", "共享目录时两实例内存状态仍保持独立")
	assert_true(rt_s1.save_repository.save_slot("slot_1", rt_s1.world_state, rt_s1.quest_runner, rt_s1.content_registry).ok, "实例 1 落盘槽位 1")
	assert_true(rt_s2.save_repository.load_slot("slot_1", rt_s2.world_state, rt_s2.quest_runner, rt_s2.content_registry).ok, "同目录实例 2 可按统一持久化目录读出槽位 1")
	assert_eq(rt_s2.world_state.get_flag("shared_flag", "none"), "from_s1", "同目录持久化读出应与落盘内容一致")
