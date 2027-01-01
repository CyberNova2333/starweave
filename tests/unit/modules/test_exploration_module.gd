# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## Step 4A L3 探索玩法（ExplorationRunner / TopDownExplorationMode / SideScrollExplorationMode）无头场景与物理契约测试。

class StatefulVillageRoom:
	extends Node2D

	@export var room_id: String = "base:village"
	var torch_lit: bool = false
	var restored_torch_lit: bool = false
	@export var camera_bounds: Rect2i = Rect2i(0, 0, 400, 300)
	@export var bgm_id: StringName = &"village_theme"
	@export var bgm_stream: AudioStream = null

	func save_room_state(world: WorldState) -> void:
		world.set_room_value(room_id, "torch_lit", torch_lit)

	func restore_room_state(world: WorldState) -> void:
		restored_torch_lit = bool(world.get_room_value(room_id, "torch_lit", false))
		torch_lit = restored_torch_lit

	func get_room_camera_bounds() -> Rect2i:
		return camera_bounds

	func get_room_bgm_id() -> StringName:
		return bgm_id

	func get_room_bgm() -> AudioStream:
		return bgm_stream


class NestedActorRoom:
	extends Node2D

	func get_exploration_actor() -> Node:
		return get_node_or_null("YSort/Player")


class BadBoundsAndBlankBgmRoom:
	extends Node2D

	@export var bgm_stream: AudioStream = null

	func get_room_camera_bounds() -> Rect2i:
		return Rect2i(2147483640, 0, 100, 100)

	func get_room_bgm_id() -> StringName:
		return &"   "

	func get_room_bgm() -> AudioStream:
		return bgm_stream


class ProbeCounterMode:
	extends TopDownExplorationMode

	var step_calls: int = 0
	var bad_probe_node: Node = null
	var free_actor_on_apply: bool = false

	func step_physics(delta: float, input_service: InputActionService, can_control: bool) -> void:
		step_calls += 1
		super.step_physics(delta, input_service, can_control)

	func apply_location(location: LocationRecord) -> void:
		if free_actor_on_apply:
			var a := get_actor()
			if a != null and is_instance_valid(a):
				a.free()
			return
		super.apply_location(location)

	func probe_interaction() -> Dictionary:
		if bad_probe_node != null:
			return {"found": true, "id": "base:custom", "payload": {"bad": bad_probe_node}}
		return super.probe_interaction()


class SelfDetachingRoom:
	extends Node2D

	func restore_room_state(_world: WorldState) -> void:
		var p := get_parent()
		if p != null:
			p.remove_child(self)


class TickingRoom:
	extends StatefulVillageRoom

	var process_ticks: int = 0

	func _process(_delta: float) -> void:
		process_ticks += 1


class MethodOnlyInteractable:
	extends Node2D

	@export var custom_id: String = "base:method_npc"
	@export var custom_step: int = 7

	func get_interactable_id() -> String:
		return custom_id

	func get_interactable_payload() -> Dictionary:
		return {"via": "method", "step": custom_step}


class DetachOnInitRoom:
	extends Node2D

	static var target_to_detach: Node = null
	static var last_instance_ref: WeakRef = null

	func _init() -> void:
		last_instance_ref = weakref(self)
		if target_to_detach != null and is_instance_valid(target_to_detach):
			var target := target_to_detach
			target_to_detach = null
			var parent := target.get_parent()
			if parent != null:
				parent.remove_child(target)


class FailReactivateMode:
	extends TopDownExplorationMode

	var validate_error: Error = OK
	var validate_calls: int = 0
	var fail_next_activate: bool = false
	var always_fail_activate: bool = false
	var queue_free_room_on_apply: bool = false
	var extra_location_key: bool = false

	func validate_room(_room: Node) -> Error:
		validate_calls += 1
		return validate_error

	func activate(room: Node, actor: Node) -> Error:
		if always_fail_activate:
			return ERR_CANT_CREATE
		if fail_next_activate:
			fail_next_activate = false
			return ERR_CANT_CREATE
		return super.activate(room, actor)

	func apply_location(location: LocationRecord) -> void:
		if queue_free_room_on_apply:
			queue_free_room_on_apply = false
			var r := get_room()
			if r != null and is_instance_valid(r):
				r.queue_free()
			return
		super.apply_location(location)

	func capture_location(map_id: String, entry_id: String = "") -> LocationRecord:
		var rec := super.capture_location(map_id, entry_id)
		if extra_location_key:
			rec.placement["extra_budget"] = 1
		return rec


var _stage: Node2D = null
var _world_container: Node2D = null
var _host: EngineHost = null
var _world: WorldState = null
var _focus: FocusStackService = null
var _lifecycle: AppLifecycleService = null
var _input: InputActionService = null
var _transition: SceneTransitionService = null
var _camera_svc: CameraService = null
var _camera: Camera2D = null
var _audio: AudioService = null
var _runner: ExplorationRunner = null


func before_each() -> void:
	_stage = Node2D.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(_stage)
	_world_container = Node2D.new()
	_host = EngineHost.new()
	_world = WorldState.new()
	_focus = FocusStackService.new()
	_lifecycle = AppLifecycleService.new()
	_input = InputActionService.new()
	_transition = SceneTransitionService.new()
	_camera_svc = CameraService.new()
	_camera = Camera2D.new()
	_audio = AudioService.new()
	_runner = ExplorationRunner.new()

	_stage.add_child(_host)
	_stage.add_child(_world_container)
	_stage.add_child(_focus)
	_stage.add_child(_lifecycle)
	_stage.add_child(_input)
	_stage.add_child(_transition)
	_stage.add_child(_camera_svc)
	_stage.add_child(_camera)
	_stage.add_child(_audio)
	_stage.add_child(_runner)

	_input.bind_services(_focus, _lifecycle)
	assert_error_code(_camera_svc.bind_camera(_camera), OK)


func after_each() -> void:
	if is_instance_valid(_stage):
		_stage.free()
	_stage = null
	_world_container = null
	_host = null
	_world = null
	_focus = null
	_lifecycle = null
	_input = null
	_transition = null
	_camera_svc = null
	_camera = null
	_audio = null
	_runner = null


func _pack_top_down_room(with_wall: bool, with_stateful_script: bool = false) -> PackedScene:
	var root: Node2D = StatefulVillageRoom.new() if with_stateful_script else Node2D.new()
	root.name = "VillageRoom"
	if with_stateful_script:
		var stream := AudioStreamGenerator.new()
		stream.buffer_length = 0.5
		(root as StatefulVillageRoom).bgm_stream = stream

	var entries := Node2D.new()
	entries.name = "Entries"
	root.add_child(entries)
	entries.owner = root

	var def_entry := Marker2D.new()
	def_entry.name = "default"
	def_entry.position = Vector2(40.0, 50.0)
	entries.add_child(def_entry)
	def_entry.owner = root

	var cave_entry := Marker2D.new()
	cave_entry.name = "from_cave"
	cave_entry.position = Vector2(220.0, 140.0)
	cave_entry.set_meta(&"facing", Vector2.LEFT)
	entries.add_child(cave_entry)
	cave_entry.owner = root

	var player := CharacterBody2D.new()
	player.name = "Player"
	player.motion_mode = CharacterBody2D.MOTION_MODE_FLOATING
	var p_col := CollisionShape2D.new()
	var p_rect := RectangleShape2D.new()
	p_rect.size = Vector2(16.0, 16.0)
	p_col.shape = p_rect
	player.add_child(p_col)
	root.add_child(player)
	player.owner = root
	p_col.owner = root

	if with_wall:
		var wall := StaticBody2D.new()
		wall.name = "EastWall"
		wall.position = Vector2(96.0, 50.0)
		var w_col := CollisionShape2D.new()
		var w_rect := RectangleShape2D.new()
		w_rect.size = Vector2(16.0, 120.0)
		w_col.shape = w_rect
		wall.add_child(w_col)
		root.add_child(wall)
		wall.owner = root
		w_col.owner = root

	var npc := Node2D.new()
	npc.name = "GuideNpc"
	npc.position = Vector2(40.0, 74.0)
	npc.add_to_group(ExplorationMode.INTERACTABLE_GROUP, true)
	npc.set_meta(&"interactable_id", "base:guide_npc")
	npc.set_meta(&"interactable_payload", {"dialogue_id": "base:welcome", "step": 1})
	root.add_child(npc)
	npc.owner = root

	var scene := PackedScene.new()
	assert_error_code(scene.pack(root), OK)
	root.free()
	return scene


func _pack_side_scroll_cave_room() -> PackedScene:
	var root := Node2D.new()
	root.name = "CaveRoom"

	var entries := Node2D.new()
	entries.name = "Entries"
	root.add_child(entries)
	entries.owner = root

	var def_entry := Marker2D.new()
	def_entry.name = "default"
	def_entry.position = Vector2(60.0, 120.0)
	entries.add_child(def_entry)
	def_entry.owner = root

	var player := CharacterBody2D.new()
	player.name = "Player"
	player.motion_mode = CharacterBody2D.MOTION_MODE_GROUNDED
	var p_col := CollisionShape2D.new()
	var p_rect := RectangleShape2D.new()
	p_rect.size = Vector2(16.0, 24.0)
	p_col.shape = p_rect
	player.add_child(p_col)
	root.add_child(player)
	player.owner = root
	p_col.owner = root

	var floor_body := StaticBody2D.new()
	floor_body.name = "CaveFloor"
	floor_body.position = Vector2(160.0, 160.0)
	var f_col := CollisionShape2D.new()
	var f_rect := RectangleShape2D.new()
	f_rect.size = Vector2(400.0, 24.0)
	f_col.shape = f_rect
	floor_body.add_child(f_col)
	root.add_child(floor_body)
	floor_body.owner = root
	f_col.owner = root

	var lever := Node2D.new()
	lever.name = "CaveLever"
	lever.position = Vector2(92.0, 136.0)
	lever.add_to_group(ExplorationMode.INTERACTABLE_GROUP, true)
	lever.set_meta(&"interactable_id", "base:cave_lever")
	lever.set_meta(&"interactable_payload", {"kind": "lever"})
	root.add_child(lever)
	lever.owner = root

	var scene := PackedScene.new()
	assert_error_code(scene.pack(root), OK)
	root.free()
	return scene


func _pack_self_detaching_room() -> PackedScene:
	var detach_root := SelfDetachingRoom.new()
	var player := CharacterBody2D.new()
	player.name = "Player"
	detach_root.add_child(player)
	player.owner = detach_root
	var scene := PackedScene.new()
	assert_error_code(scene.pack(detach_root), OK)
	detach_root.free()
	return scene


func test_default_top_down_exploration_movement_collision_interaction_focus_and_background() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	# 无外部 ImplementationSet 时内置默认 TopDownExplorationMode 可直接独立工作
	assert_error_code(
		_runner.configure(_world_container, _world, _input, _focus, _lifecycle, null, _camera_svc, _audio),
		OK
	)
	var village_scene := _pack_top_down_room(true, false)
	assert_error_code(_runner.register_map("base:village", village_scene), OK)

	var entered_log: Array[Dictionary] = []
	var interact_log: Array[Dictionary] = []
	_runner.map_entered.connect(func(mid: String, mode_id: StringName, room: Node) -> void:
		entered_log.append({"map": mid, "mode": mode_id, "room": room})
	)
	_runner.interaction_requested.connect(func(iid: String, payload: Dictionary) -> void:
		interact_log.append({"id": iid, "payload": payload})
	)

	assert_error_code(await _runner.enter_map("base:village"), OK)
	assert_eq(entered_log.size(), 1)
	assert_eq(_runner.get_active_map_id(), "base:village")
	assert_eq(_world_container.get_child_count(), 1)

	# 装配截止时机（ADR-0007）：已使用默认探索进入地图后，禁止再 bind_mode_set
	var late_set := ImplementationSet.new(TopDownExplorationMode.new())
	assert_error_code(_host.start([late_set]), OK)
	assert_error_code(_runner.bind_mode_set(late_set), ERR_ALREADY_IN_USE)

	var actor := _runner.get_active_room().get_node("Player") as CharacterBody2D
	assert_eq(actor.position, Vector2(40.0, 50.0))

	# 面向下方（默认）直接按 confirm 探测到前方 GuideNpc（40, 74）
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
	assert_eq(interact_log.size(), 1)
	assert_eq(String(interact_log[0]["id"]), "base:guide_npc")
	assert_eq(String(interact_log[0]["payload"]["dialogue_id"]), "base:welcome")

	# 向右持续移动撞到 EastWall（x=96, 半宽8 -> 墙左面 x=88, 主角半宽8 -> 中心上限 x=80）
	_input.set_virtual_move_vector(Vector2.RIGHT)
	for _i in range(20):
		await tree.physics_frame
	assert_true(actor.position.x > 60.0, "俯视默认探索应驱动主角向右移动")
	assert_true(actor.position.x <= 82.0, "主角应被右侧静态墙体碰撞阻挡而非穿墙")
	assert_eq((_runner.get_active_mode() as TopDownExplorationMode).get_facing(), Vector2.RIGHT)

	# 面向右且远离 GuideNpc 时按 confirm 不触发交互
	_input.set_virtual_move_vector(Vector2.ZERO)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
	assert_eq(interact_log.size(), 1)

	# 菜单得焦（&"menu"）：移动与交互均被屏蔽且主角立刻停稳
	var menu_owner := Node.new()
	_stage.add_child(menu_owner)
	var token := _focus.push_context(&"menu", menu_owner)
	actor.position = Vector2(40.0, 50.0)
	_input.set_virtual_move_vector(Vector2.DOWN)
	for _i in range(4):
		await tree.physics_frame
	assert_eq(actor.position, Vector2(40.0, 50.0), "菜单获得焦点时探索角色不得移动")
	assert_eq(actor.velocity, Vector2.ZERO)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
	assert_eq(interact_log.size(), 1, "菜单获得焦点时确认键不得穿透到探索交互")
	assert_error_code(_focus.pop_token(token), OK)

	# 切后台再恢复前台：AppLifecycleService 清空残留按键，恢复后主角不自行漂移，且后续新输入正常生效
	_input.set_virtual_move_vector(Vector2.LEFT)
	await tree.physics_frame
	var pos_before_bg := actor.position
	_lifecycle.handle_os_notification(MainLoop.NOTIFICATION_APPLICATION_PAUSED)
	for _i in range(4):
		await tree.physics_frame
	assert_eq(actor.velocity, Vector2.ZERO, "切后台后主角速度必须立刻归零")
	assert_false(_lifecycle.is_foreground_active())
	_lifecycle.handle_os_notification(MainLoop.NOTIFICATION_APPLICATION_RESUMED)
	_lifecycle.handle_os_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
	assert_true(_lifecycle.is_foreground_active())
	for _i in range(4):
		await tree.physics_frame
	assert_eq(actor.position, pos_before_bg, "切后台再恢复前台后，主角不得自行继续移动")
	_input.set_virtual_move_vector(Vector2.DOWN)
	for _i in range(4):
		await tree.physics_frame
	assert_true(actor.position.y > pos_before_bg.y + 1.0, "恢复前台后新输入的移动应正常工作")
	_input.set_virtual_move_vector(Vector2.ZERO)


func test_top_down_to_side_scroll_round_trip_room_state_location_and_camera_audio() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var top_down := TopDownExplorationMode.new(160.0, 40.0)
	var side_scroll := SideScrollExplorationMode.new(150.0, 900.0, 320.0)
	var maps_set := ImplementationSet.new(top_down)
	assert_error_code(maps_set.add(&"side_scroll", side_scroll), OK)
	assert_error_code(_host.start([maps_set]), OK)

	assert_error_code(
		_runner.configure(_world_container, _world, _input, _focus, _lifecycle, _transition, _camera_svc, _audio),
		OK
	)
	assert_error_code(_runner.bind_mode_set(maps_set), OK)
	assert_error_code(_runner.register_map("base:village", _pack_top_down_room(false, true)), OK)
	assert_error_code(_runner.register_map("base:cave", _pack_side_scroll_cave_room(), &"side_scroll"), OK)

	var interact_ids: Array[String] = []
	_runner.interaction_requested.connect(func(iid: String, _payload: Dictionary) -> void:
		interact_ids.append(iid)
	)

	# 1. 进入俯视村庄：验证房间 BGM、相机边界与状态变更
	assert_error_code(await _runner.enter_map("base:village"), OK)
	var village_room := _runner.get_active_room() as StatefulVillageRoom
	assert_eq(_runner.get_active_mode(), top_down)
	assert_eq(_audio.get_current_bgm_id(), &"village_theme")
	assert_true(_camera_svc.has_bounds())
	village_room.torch_lit = true

	# 移动主角并保存当前位置快照用于稍后读档还原验证
	var v_actor := village_room.get_node("Player") as CharacterBody2D
	v_actor.position = Vector2(125.0, 95.0)
	var saved_village_loc := top_down.capture_location("base:village", "default")

	# 2. 切入横版洞穴（经 SceneTransitionService 原子替换，逐张地图自动选用 &"side_scroll"）
	assert_error_code(await _runner.enter_map("base:cave"), OK)
	assert_eq(_world_container.get_child_count(), 1, "任一时刻最多只允许一张活动地图")
	assert_false(is_instance_valid(village_room), "切房后旧房间节点必须被释放")
	assert_eq(_runner.get_active_map_id(), "base:cave")
	assert_eq(_runner.get_active_mode_id(), &"side_scroll")
	assert_eq(_runner.get_active_mode(), side_scroll)
	assert_eq(_world.get_room_value("base:village", "torch_lit", false), true, "离开村庄时房间状态必须已写入 WorldState")
	assert_false(_camera_svc.has_bounds(), "新房间未声明相机边界时应清理旧房间边界")

	var cave_actor := _runner.get_active_room().get_node("Player") as CharacterBody2D
	# 重力将洞穴主角拉落至静态地面（y=160, 半高12 -> 地面顶 y=148, 主角半高12 -> 落地中心 y≈136）
	for _i in range(25):
		await tree.physics_frame
	assert_true(cave_actor.is_on_floor(), "横版模式应受重力下落并稳定站立在地面上")
	var floor_y := cave_actor.position.y

	# 按 move_up 跳跃（与桌面/虚拟触控共用同一逻辑动作）并向右移动
	_input.set_action_pressed(InputActionService.ACTION_MOVE_UP, true)
	_input.set_action_pressed(InputActionService.ACTION_MOVE_RIGHT, true)
	await tree.physics_frame
	await tree.physics_frame
	await tree.physics_frame
	assert_true(cave_actor.position.y < floor_y - 5.0, "横版模式在地面按 move_up 应起跳上升")
	assert_true(cave_actor.position.x > 62.0, "横版模式按 move_right 应向右移动")
	_input.set_action_pressed(InputActionService.ACTION_MOVE_UP, false)
	_input.set_action_pressed(InputActionService.ACTION_MOVE_RIGHT, false)

	# 落地后验证移动端虚拟摇杆上推也能起跳，且持续上推不连跳
	for _i in range(55):
		await tree.physics_frame
	assert_true(cave_actor.is_on_floor(), "首次跳跃后应回落至地面")
	var pre_stick_y := cave_actor.position.y
	_input.set_virtual_move_vector(Vector2(0.4, -0.85))
	await tree.physics_frame
	await tree.physics_frame
	await tree.physics_frame
	assert_true(cave_actor.position.y < pre_stick_y - 5.0, "虚拟摇杆向上推动应触发横版跳跃")
	for _i in range(60):
		await tree.physics_frame
	assert_true(cave_actor.is_on_floor(), "持续保持摇杆上推落地后不应自动连跳")
	_input.set_virtual_move_vector(Vector2.ZERO)

	# 靠近拉杆交互
	cave_actor.position = Vector2(78.0, floor_y)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
	assert_true(interact_ids.has("base:cave_lever"), "横版模式面向拉杆按 confirm 应触发交互")

	# 3. 切回俯视村庄（指定 entry_id = "from_cave"），验证返回点、面向、持久化房间状态与原模式恢复
	assert_error_code(await _runner.enter_map("base:village", "from_cave"), OK)
	assert_eq(_world_container.get_child_count(), 1)
	assert_eq(_runner.get_active_mode(), top_down)
	var village_room_2 := _runner.get_active_room() as StatefulVillageRoom
	assert_true(village_room_2.restored_torch_lit, "重返村庄时必须从 WorldState 恢复先前点亮的火把状态")
	var v_actor_2 := village_room_2.get_node("Player") as CharacterBody2D
	assert_eq(v_actor_2.position, Vector2(220.0, 140.0), "按 from_cave 入口切回时必须定位至对应 Marker2D")
	assert_eq(top_down.get_facing(), Vector2.LEFT)

	# 4. 切至洞穴后按保存的 LocationRecord 读档还原精确坐标
	assert_error_code(await _runner.enter_map("base:cave"), OK)
	assert_error_code(await _runner.enter_from_saved_location(saved_village_loc), OK)
	var restored_actor := _runner.get_active_room().get_node("Player") as CharacterBody2D
	assert_eq(restored_actor.position, Vector2(125.0, 95.0), "enter_from_saved_location 必须精确还原保存时的坐标")


func test_suspend_and_resume_preserves_room_instance_location_and_blocks_input() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	assert_error_code(
		_runner.configure(_world_container, _world, _input, _focus, _lifecycle, null, _camera_svc, _audio),
		OK
	)
	assert_error_code(_runner.register_map("base:village", _pack_top_down_room(false, true)), OK)
	assert_error_code(await _runner.enter_map("base:village"), OK)

	var room := _runner.get_active_room() as StatefulVillageRoom
	var actor := room.get_node("Player") as CharacterBody2D
	actor.position = Vector2(145.0, 88.0)
	room.torch_lit = true

	var suspended_events: Array[String] = []
	var resumed_events: Array[String] = []
	var interact_count := [0]
	_runner.map_suspended.connect(func(mid: String, _loc: LocationRecord) -> void: suspended_events.append(mid))
	_runner.map_resumed.connect(func(mid: String) -> void: resumed_events.append(mid))
	_runner.interaction_requested.connect(func(_id: String, _p: Dictionary) -> void: interact_count[0] += 1)

	# 挂起当前房间（模拟进战斗）：保留房间节点实例、暂停处理、隐藏画面并记录返回位置
	var sus := _runner.suspend_active_map()
	assert_true(bool(sus["ok"]))
	assert_error_code(sus["error"] as Error, OK)
	var ret_loc := sus["return_location"] as LocationRecord
	assert_eq(ret_loc.map_id, "base:village")
	assert_eq(float(ret_loc.placement["x"]), 145.0)
	assert_eq(float(ret_loc.placement["y"]), 88.0)
	assert_eq(float(_world.get_location().placement["x"]), 145.0)
	assert_true(is_instance_valid(room), "挂起房间绝不得销毁房间实例")
	assert_false(room.visible)
	assert_eq(room.process_mode, Node.PROCESS_MODE_DISABLED)
	assert_true(_runner.is_suspended())
	assert_eq(suspended_events, ["base:village"])

	# 挂起期间：重复挂起、切房、触发遭遇/切出与移动交互均被拦截
	assert_error_code(_runner.suspend_active_map()["error"] as Error, ERR_BUSY)
	assert_error_code(await _runner.enter_map("base:village"), ERR_BUSY)
	assert_error_code(_runner.emit_encounter(EncounterTrigger.create("base:slime")), ERR_BUSY)
	assert_error_code(_runner.request_map_exit(MapExitRequest.create("base:village")), ERR_BUSY)
	_input.set_virtual_move_vector(Vector2.RIGHT)
	for _i in range(4):
		await tree.physics_frame
	assert_eq(actor.position, Vector2(145.0, 88.0), "房间挂起期间输入不得移动角色")
	_input.set_virtual_move_vector(Vector2.ZERO)

	# 恢复挂起房间：同一实例恢复可见、原位置与控制权
	assert_error_code(_runner.resume_suspended_map(), OK)
	assert_false(_runner.is_suspended())
	assert_eq(_runner.get_active_room(), room)
	assert_true(room.visible)
	assert_eq(room.process_mode, Node.PROCESS_MODE_INHERIT)
	assert_eq(actor.position, Vector2(145.0, 88.0))
	assert_eq(_camera_svc.get_follow_target(), actor)
	assert_eq(resumed_events, ["base:village"])

	# 恢复后交互与事件请求重新可用
	var exit_events: Array[MapExitRequest] = []
	var enc_events: Array[EncounterTrigger] = []
	_runner.map_exit_requested.connect(func(req: MapExitRequest) -> void: exit_events.append(req))
	_runner.encounter_requested.connect(func(trig: EncounterTrigger) -> void: enc_events.append(trig))
	assert_error_code(_runner.request_map_exit(MapExitRequest.create("base:cave", "default", {"x": 10})), OK)
	assert_error_code(_runner.emit_encounter(EncounterTrigger.create("base:slime", &"bullet", {"wave": 1})), OK)
	assert_eq(exit_events.size(), 1)
	assert_eq(enc_events.size(), 1)
	assert_eq(enc_events[0].encounter_id, "base:slime")

	# 显式清理活动房间
	assert_error_code(_runner.clear_active_map(), OK)
	assert_eq(_world_container.get_child_count(), 0)
	assert_eq(_runner.get_active_room(), null)
	assert_eq(_camera_svc.get_follow_target(), null)
	await tree.process_frame
	assert_false(is_instance_valid(room))


func test_exploration_failure_guards_unknown_map_or_mode_invalid_payloads_and_external_free() -> void:
	# 未锁定清单与非法类型均被拒绝
	var unlocked := ImplementationSet.new(TopDownExplorationMode.new())
	assert_error_code(_runner.bind_mode_set(unlocked), ERR_DOES_NOT_EXIST)

	var bad_set := ImplementationSet.new(RefCounted.new())
	var good_set := ImplementationSet.new(TopDownExplorationMode.new())
	assert_error_code(_host.start([bad_set, good_set]), OK)
	assert_error_code(_runner.bind_mode_set(bad_set), ERR_INVALID_DATA)
	assert_error_code(_runner.bind_mode_set(good_set, &"missing"), ERR_DOES_NOT_EXIST)
	assert_error_code(_runner.bind_mode_set(good_set), OK)
	assert_error_code(_runner.bind_mode_set(good_set), ERR_ALREADY_IN_USE)

	assert_error_code(
		_runner.configure(_world_container, _world, _input, _focus, _lifecycle, _transition, _camera_svc, _audio),
		OK
	)
	assert_error_code(_runner.register_map("", _pack_top_down_room(false)), ERR_INVALID_PARAMETER)
	assert_error_code(_runner.register_map("base:village", null), ERR_INVALID_PARAMETER)
	assert_error_code(_runner.register_map("base:village", _pack_top_down_room(false)), OK)
	assert_error_code(await _runner.enter_map("base:village"), OK)
	var current_room := _runner.get_active_room()

	# 活动期间禁止重新 configure 或注销当前活动地图
	assert_error_code(_runner.configure(_world_container, _world, _input, _focus), ERR_BUSY)
	assert_error_code(_runner.unregister_map("base:village"), ERR_BUSY)

	var bad_node := Node.new()
	_stage.add_child(bad_node)
	# 点名不存在的地图或不存在的探索模式，必须失败且保留原房间与世界状态
	assert_error_code(await _runner.enter_map("base:unknown"), ERR_DOES_NOT_EXIST)
	assert_error_code(await _runner.enter_map("base:village", "", {}, &"missing_mode"), ERR_DOES_NOT_EXIST)
	assert_error_code(await _runner.enter_map("base:village", "", {"bad": bad_node}), ERR_INVALID_DATA)
	assert_error_code(await _runner.enter_map("base:village", "", {}, &"", -1.0), ERR_INVALID_PARAMETER)
	assert_eq(_runner.get_active_room(), current_room)
	assert_true(is_instance_valid(current_room))

	# 非法 MapExitRequest / EncounterTrigger 载荷被拒绝且不发射信号
	var bad_exit := MapExitRequest.create("base:village", "", {"obj": bad_node})
	var bad_enc := EncounterTrigger.create("base:slime", &"", {"obj": bad_node})
	assert_false(bad_exit.is_valid())
	assert_false(bad_enc.is_valid())
	assert_error_code(_runner.request_map_exit(bad_exit), ERR_INVALID_PARAMETER)
	assert_error_code(_runner.emit_encounter(bad_enc), ERR_INVALID_PARAMETER)
	assert_error_code(_runner.request_map_exit(MapExitRequest.create("")), ERR_INVALID_PARAMETER)
	assert_error_code(_runner.emit_encounter(EncounterTrigger.create("")), ERR_INVALID_PARAMETER)

	# 挂起房间若被外部异常释放，resume_suspended_map 安全返回 ERR_UNAVAILABLE 不崩溃且清理相机绑定
	assert_true(bool(_runner.suspend_active_map()["ok"]))
	current_room.free()
	assert_error_code(_runner.resume_suspended_map(), ERR_UNAVAILABLE)
	assert_false(_runner.is_suspended())
	assert_eq(_runner.get_active_room(), null)
	assert_eq(_camera_svc.get_follow_target(), null)
	assert_false(_camera_svc.has_bounds())

	# 活动房间提前外部释放后 clear_active_map 静默清理且不发假 map_exited
	var fake_exit_log: Array[String] = []
	_runner.map_exited.connect(func(mid: String) -> void: fake_exit_log.append(mid))
	assert_error_code(await _runner.enter_map("base:village"), OK)
	_runner.get_active_room().free()
	assert_error_code(_runner.clear_active_map(), OK)
	assert_eq(fake_exit_log.size(), 0, "外部提前释放后的 clear_active_map 不得发射假 map_exited")


func test_entry_marker_global_space_facing_override_interactable_visibility_and_fail_closed_payload() -> void:
	# 构造带偏移 Entries 容器、嵌套 YSort/Player、隐藏父级 NPC 与非法 payload 交互物的房间
	var root := NestedActorRoom.new()
	root.name = "NestedRoom"

	var entries := Node2D.new()
	entries.name = "Entries"
	entries.position = Vector2(100.0, 50.0)
	root.add_child(entries)
	entries.owner = root

	var gate_entry := Marker2D.new()
	gate_entry.name = "south_gate"
	gate_entry.position = Vector2(20.0, 30.0) # 全局坐标 (120, 80)
	gate_entry.set_meta(&"facing", Vector2.LEFT)
	entries.add_child(gate_entry)
	gate_entry.owner = root

	var ysort := Node2D.new()
	ysort.name = "YSort"
	ysort.position = Vector2(40.0, 10.0)
	root.add_child(ysort)
	ysort.owner = root

	var player := CharacterBody2D.new()
	player.name = "Player"
	ysort.add_child(player)
	player.owner = root

	var hidden_parent := Node2D.new()
	hidden_parent.name = "HiddenGroup"
	hidden_parent.visible = false
	hidden_parent.position = Vector2(120.0, 70.0)
	root.add_child(hidden_parent)
	hidden_parent.owner = root

	var hidden_npc := Node2D.new()
	hidden_npc.name = "SecretNpc"
	hidden_npc.visible = true
	hidden_npc.add_to_group(ExplorationMode.INTERACTABLE_GROUP, true)
	hidden_npc.set_meta(&"interactable_id", "base:hidden_npc")
	hidden_parent.add_child(hidden_npc)
	hidden_npc.owner = root

	var bad_prop := Node2D.new()
	bad_prop.name = "BrokenSign"
	bad_prop.position = Vector2(120.0, 72.0)
	bad_prop.add_to_group(ExplorationMode.INTERACTABLE_GROUP, true)
	bad_prop.set_meta(&"interactable_id", "base:bad_sign")
	bad_prop.set_meta(&"interactable_payload", "not_a_dict")
	root.add_child(bad_prop)
	bad_prop.owner = root

	var nested_scene := PackedScene.new()
	assert_error_code(nested_scene.pack(root), OK)
	root.free()

	var counter_mode := ProbeCounterMode.new()
	var mode_set := ImplementationSet.new(counter_mode)
	assert_error_code(_host.start([mode_set]), OK)
	assert_error_code(
		_runner.configure(_world_container, _world, _input, _focus, _lifecycle, _transition, _camera_svc, _audio),
		OK
	)
	assert_error_code(_runner.bind_mode_set(mode_set), OK)
	assert_error_code(_runner.register_map("base:nested", nested_scene), OK)

	# 仅覆写朝向（UP）同时指定入口 south_gate：坐标对齐 global_position (120, 80)，且显式朝向不被 marker.facing(LEFT) 覆盖
	assert_error_code(
		await _runner.enter_map("base:nested", "south_gate", {"facing_x": 0.0, "facing_y": -1.0}),
		OK
	)
	var actor := _runner.get_active_room().get_node("YSort/Player") as CharacterBody2D
	assert_eq(actor.global_position, Vector2(120.0, 80.0), "偏移 Entries 与嵌套 YSort/Player 必须按 global_position 精确对齐")
	assert_eq(actor.position, Vector2(80.0, 70.0), "actor 局部坐标应正确换算为相对 YSort 的 (80, 70)")
	assert_eq(counter_mode.get_facing(), Vector2.UP, "placement 显式覆写朝向不得被 marker 默认朝向覆盖")

	# 隐藏父级下的 NPC 与非法 payload 交互物均不得触发交互（fail-closed）
	var interact_log: Array[String] = []
	_runner.interaction_requested.connect(func(iid: String, _p: Dictionary) -> void: interact_log.append(iid))
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
	assert_eq(interact_log.size(), 0, "隐藏父容器下的节点与非法载荷节点均必须被 fail-closed 拦截")
	counter_mode.bad_probe_node = _stage
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
	counter_mode.bad_probe_node = null
	assert_eq(interact_log.size(), 0, "自定义模式返回非 JSON 交互载荷必须被拦截")

	# 挂起房间期间 step_physics 不得继续步进模式
	var calls_before_suspend := counter_mode.step_calls
	assert_true(bool(_runner.suspend_active_map()["ok"]))
	_runner.step_physics(0.016)
	_runner.step_physics(0.016)
	assert_eq(counter_mode.step_calls, calls_before_suspend, "挂起期间 step_physics 不得继续步进探索模式")
	assert_error_code(_runner.resume_suspended_map(), OK)

	# 活动房间被外部移出树时，request_map_exit / emit_encounter / suspend 均须拒绝
	var detached_room := _runner.get_active_room()
	_world_container.remove_child(detached_room)
	assert_error_code(_runner.request_map_exit(MapExitRequest.create("base:nested")), ERR_DOES_NOT_EXIST)
	assert_error_code(_runner.emit_encounter(EncounterTrigger.create("base:slime")), ERR_DOES_NOT_EXIST)
	assert_error_code(_runner.suspend_active_map()["error"] as Error, ERR_DOES_NOT_EXIST)
	# 切到下一张房间时，原先游离无父节点的旧房间须被统一清理不泄漏
	assert_error_code(await _runner.enter_map("base:nested"), OK)
	await (Engine.get_main_loop() as SceneTree).process_frame
	assert_false(is_instance_valid(detached_room), "游离旧房间在后续切房成功后必须被清理释放")


func test_fade_transition_pre_fade_in_readiness_reentrancy_and_bad_bounds_bgm_guards() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	assert_error_code(
		_runner.configure(_world_container, _world, _input, _focus, _lifecycle, _transition, _camera_svc, _audio),
		OK
	)
	assert_error_code(_runner.register_map("base:village", _pack_top_down_room(false, true)), OK)

	# 构造溢出相机边界与空白 BGM 曲目 ID 的房间
	var bad_root := BadBoundsAndBlankBgmRoom.new()
	var bad_stream := AudioStreamGenerator.new()
	bad_stream.buffer_length = 0.2
	bad_root.bgm_stream = bad_stream
	var bad_player := CharacterBody2D.new()
	bad_player.name = "Player"
	bad_root.add_child(bad_player)
	bad_player.owner = bad_root
	var bad_scene := PackedScene.new()
	assert_error_code(bad_scene.pack(bad_root), OK)
	bad_root.free()
	assert_error_code(_runner.register_map("base:bad_meta", bad_scene), OK)

	assert_error_code(await _runner.enter_map("base:village"), OK)
	var v1 := _runner.get_active_room() as StatefulVillageRoom
	v1.torch_lit = true
	assert_true(_camera_svc.has_bounds())
	assert_eq(_audio.get_current_bgm_id(), &"village_theme")

	# 切到溢出边界 + 空白 BGM 房间：旧相机边界必须被清除，空白 BGM 不得覆盖当前有效 BGM
	assert_error_code(await _runner.enter_map("base:bad_meta"), OK)
	assert_false(_camera_svc.has_bounds(), "新房间相机边界非法溢出时应清除旧房间残留边界")
	assert_eq(_audio.get_current_bgm_id(), &"village_theme", "空白 BGM 曲目 ID 应被忽略而不污染 AudioService")

	# 验证淡入淡出切房时：新房间在淡入开始前（黑屏瞬间）即完成状态恢复与角色定位
	var ready_snapshot := {"checked": false, "restored": false, "pos": Vector2.ZERO}
	_world_container.child_entered_tree.connect(func(child: Node) -> void:
		if child is StatefulVillageRoom:
			child.ready.connect(func() -> void:
				var sr := child as StatefulVillageRoom
				var p := sr.get_node("Player") as Node2D
				ready_snapshot["checked"] = true
				ready_snapshot["restored"] = sr.restored_torch_lit
				ready_snapshot["pos"] = p.position
			, CONNECT_ONE_SHOT)
	)
	# 在 map_exited 期间尝试重入 suspend_active_map / clear_active_map 必须全部返回 ERR_BUSY
	var exit_reentry_errors: Array[Error] = []
	_runner.map_exited.connect(func(_mid: String) -> void:
		exit_reentry_errors.append(_runner.suspend_active_map()["error"] as Error)
		exit_reentry_errors.append(_runner.clear_active_map())
	)
	assert_error_code(await _runner.enter_map("base:village", "from_cave", {}, &"", 0.08), OK)
	assert_true(bool(ready_snapshot["checked"]))
	assert_true(bool(ready_snapshot["restored"]), "淡入前应已完成房间持久状态恢复")
	assert_eq(ready_snapshot["pos"] as Vector2, Vector2(220.0, 140.0), "淡入前应已完成入口坐标定位")
	assert_eq(exit_reentry_errors, [ERR_BUSY, ERR_BUSY], "map_exited 回调期间重入挂起或清房必须被防重入锁拦截")

	# 验证 suspend_active_map 期间 WorldState.location_changed 回调尝试重入 resume/clear 均被 ERR_BUSY 拦截
	var loc_reentry_errors: Array[Error] = []
	var loc_cb := func(_mid: String, _eid: String) -> void:
		loc_reentry_errors.append(_runner.resume_suspended_map())
		loc_reentry_errors.append(_runner.clear_active_map())
	_world.location_changed.connect(loc_cb)
	var sus_res := _runner.suspend_active_map()
	_world.location_changed.disconnect(loc_cb)
	assert_true(bool(sus_res["ok"]))
	assert_eq(loc_reentry_errors, [ERR_BUSY, ERR_BUSY], "suspend 写位置回调期间不得重入恢复或清房")
	assert_true(_runner.is_suspended())
	assert_error_code(_runner.resume_suspended_map(), OK)

	# 验证淡入中途 _transition 离树中断：绝不遗留幽灵房间，容器清空且可安全重入新房间
	var mid_fade_done := {"err": OK}
	var enter_coro := func() -> void:
		mid_fade_done["err"] = await _runner.enter_map("base:bad_meta", "", {}, &"", 0.25)
	enter_coro.call()
	for _i in range(40):
		await tree.process_frame
		if _world_container.get_child_count() > 0 and _world_container.get_child(0) is BadBoundsAndBlankBgmRoom:
			_stage.remove_child(_transition)
			break
	for _i in range(5):
		await tree.process_frame
	assert_error_code(mid_fade_done["err"] as Error, ERR_UNAVAILABLE)
	assert_eq(_world_container.get_child_count(), 0, "淡入中途失败绝不得在世界容器中遗留幽灵房间")
	assert_false(_runner.is_entering_map())
	assert_eq(_runner.get_active_room(), null)
	_stage.add_child(_transition)
	assert_error_code(await _runner.enter_map("base:village"), OK)
	assert_eq(_world_container.get_child_count(), 1)


func _fill_world_state_to_headroom(world: WorldState, headroom: int) -> void:
	var target_nodes := WorldState.MAX_TOTAL_JSON_NODES - headroom
	var sec_idx := 0
	while world.get_total_json_nodes() < target_nodes:
		var remain := target_nodes - world.get_total_json_nodes()
		# 单次 custom section 开销：字典(1) + 键数组容器(1) + N 个整型元素 = N + 2
		if remain >= 3:
			var arr_len := mini(remain - 2, 1000)
			var chunk: Array = []
			chunk.resize(arr_len)
			chunk.fill(0)
			assert_error_code(world.set_custom_section("pad_%d" % sec_idx, {"a": chunk}), OK)
			sec_idx += 1
		else:
			assert_error_code(world.set_flag("pad_flag_%d" % sec_idx, 1), OK)
			sec_idx += 1


func test_five_stage_failure_validate_room_activate_fail_and_post_commit_semantics() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var default_td := TopDownExplorationMode.new()
	var bad_validate_mode := FailReactivateMode.new()
	bad_validate_mode.validate_error = ERR_INVALID_DATA
	var bad_activate_mode := FailReactivateMode.new()
	bad_activate_mode.always_fail_activate = true

	var mode_set := ImplementationSet.new(default_td)
	assert_error_code(mode_set.add(&"bad_validate", bad_validate_mode), OK)
	assert_error_code(mode_set.add(&"bad_activate", bad_activate_mode), OK)
	assert_error_code(_host.start([mode_set]), OK)

	var village_scene := _pack_top_down_room(false, true)
	var cave_scene := _pack_side_scroll_cave_room()

	# 1. 双路径验证阶段 2（validate_room 失败保留旧房）与阶段 3（activate 返回 ERR_CANT_CREATE 清为空态 + map_exited + 保留原 WorldState + 恢复）
	for use_trans in [false, true]:
		var runner := ExplorationRunner.new()
		var container := Node2D.new()
		var world := WorldState.new()
		_stage.add_child(runner)
		_stage.add_child(container)
		assert_error_code(
			runner.configure(container, world, _input, _focus, _lifecycle, _transition if use_trans else null, _camera_svc, _audio),
			OK
		)
		assert_error_code(runner.bind_mode_set(mode_set), OK)
		assert_error_code(runner.register_map("base:village", village_scene), OK)
		assert_error_code(runner.register_map("base:bad_val", cave_scene, &"bad_validate"), OK)
		assert_error_code(runner.register_map("base:bad_act", cave_scene, &"bad_activate"), OK)

		var exited_maps: Array[String] = []
		var entered_maps: Array[String] = []
		runner.map_exited.connect(func(mid: String) -> void: exited_maps.append(mid))
		runner.map_entered.connect(func(mid: String, _m: StringName, _r: Node) -> void: entered_maps.append(mid))

		assert_error_code(await runner.enter_map("base:village"), OK)
		var orig_room := runner.get_active_room() as StatefulVillageRoom
		var orig_actor := orig_room.get_node("Player") as Node2D
		orig_room.torch_lit = true
		orig_actor.position = Vector2(130.0, 92.0)

		# 阶段 2：validate_room() 返回 ERR_INVALID_DATA，旧房退场前即拦截，100% 保留旧房、模式、相机与 WorldState
		var prev_calls := bad_validate_mode.validate_calls
		assert_error_code(await runner.enter_map("base:bad_val", "", {}, &"", 0.04 if use_trans else 0.0), ERR_INVALID_DATA)
		assert_eq(bad_validate_mode.validate_calls, prev_calls + 1)
		assert_eq(runner.get_active_room(), orig_room, "validate_room 失败必须 100% 保留原活动房间实例")
		assert_true(is_instance_valid(orig_room) and orig_room.is_inside_tree())
		assert_eq(default_td.get_room(), orig_room, "validate_room 失败不得停用旧模式")
		assert_eq(_camera_svc.get_follow_target(), orig_actor)
		assert_true(_camera_svc.has_bounds())
		assert_eq(world.get_location().map_id, "base:village")
		assert_eq(exited_maps.size(), 0, "旧房未退出时绝不得发射 map_exited")
		assert_false(runner.is_entering_map())

		# 阶段 3：过不可逆分界点后自定义模式 activate() 返回 ERR_CANT_CREATE（L2 路径带淡入实测）：
		# 立即退役失败候选房（不淡入展示破损房、不发虚假 transition_finished、清空 L2 _active_scene）+
		# 清理相机 + 补发 map_exited + 保留原 WorldState 位置与旧房已保存状态 + 交由游戏恢复
		var trans_finished_cnt := [0]
		var trans_failed_cnt := [0]
		var on_tf := func(_lbl: StringName, _s: Node) -> void: trans_finished_cnt[0] += 1
		var on_tfail := func(_lbl: StringName, _e: Error) -> void: trans_failed_cnt[0] += 1
		if use_trans:
			_transition.transition_finished.connect(on_tf)
			_transition.transition_failed.connect(on_tfail)
		assert_error_code(await runner.enter_map("base:bad_act", "", {}, &"", 0.05 if use_trans else 0.0), ERR_CANT_CREATE)
		if use_trans:
			_transition.transition_finished.disconnect(on_tf)
			_transition.transition_failed.disconnect(on_tfail)
			assert_eq(trans_finished_cnt[0], 0, "阶段 3 activate 失败绝不得发射虚假 transition_finished")
			assert_eq(trans_failed_cnt[0], 1, "阶段 3 activate 失败后 L2 切场服务应发射 transition_failed")
			assert_eq(_transition.get_active_scene(), null, "阶段 3 activate 失败后 L2 切场服务不得残留失败房间引用")
		assert_eq(runner.get_active_room(), null, "activate 失败后不得暴露未就绪的新房间")
		assert_eq(container.get_child_count(), 0, "activate 失败后世界容器必须清空")
		assert_eq(_camera_svc.get_follow_target(), null, "activate 失败后必须清理相机跟随目标")
		assert_false(_camera_svc.has_bounds(), "activate 失败后必须清理相机边界")
		assert_eq(exited_maps, ["base:village"], "旧房已退出后 activate 失败必须补发 map_exited")
		assert_eq(world.get_location().map_id, "base:village", "activate 失败不得污染 WorldState 位置记录")
		assert_eq(world.get_room_value("base:village", "torch_lit", false), true, "旧房退出前保存的持久状态应保留")
		assert_false(runner.is_entering_map(), "activate 失败后不得遗留忙锁")

		# 游戏利用保留的 WorldState 位置立即恢复旧房间
		assert_error_code(await runner.enter_from_saved_location(world.get_location()), OK)
		var recovered := runner.get_active_room() as StatefulVillageRoom
		assert_true(recovered != null and recovered.restored_torch_lit, "按 WorldState 恢复旧房应还原此前持久状态")
		assert_eq(_camera_svc.get_follow_target(), recovered.get_node("Player"))
		assert_error_code(runner.clear_active_map(), OK)
		await tree.process_frame
		runner.free()
		container.free()

	# 2. 阶段 4 最终提交分界线（ADR-0007 / ADR-0009 方案 3A）：
	# set_location 提交后 map_exited / location_changed 令 runner 离树，不再反悔销毁新房，返回 OK、停移、跳过 map_entered
	assert_error_code(
		_runner.configure(_world_container, _world, _input, _focus, _lifecycle, _transition, _camera_svc, _audio),
		OK
	)
	assert_error_code(_runner.bind_mode_set(mode_set), OK)
	assert_error_code(_runner.register_map("base:village", village_scene), OK)
	assert_error_code(_runner.register_map("base:cave", cave_scene), OK)
	assert_error_code(await _runner.enter_map("base:cave"), OK)

	var entered_after_detach := [0]
	var on_enter_count := func(_m: String, _md: StringName, _r: Node) -> void: entered_after_detach[0] += 1
	var on_exit_detach_runner := func(_m: String) -> void:
		if _runner.get_parent() != null:
			_runner.get_parent().remove_child(_runner)
	_runner.map_entered.connect(on_enter_count)
	_runner.map_exited.connect(on_exit_detach_runner, CONNECT_ONE_SHOT)
	assert_error_code(await _runner.enter_map("base:village"), OK, "set_location 提交后 map_exited 离树应如实返回 OK")
	_runner.map_entered.disconnect(on_enter_count)
	assert_eq(entered_after_detach[0], 0, "协调器离树后应跳过 map_entered")
	assert_eq(_world.get_location().map_id, "base:village", "已提交的 WorldState 位置保持生效")
	assert_eq(_world_container.get_child_count(), 1, "已提交的新房不得被反悔销毁")
	assert_eq(_runner.get_active_map_id(), "base:village")
	assert_false(_runner.is_entering_map(), "离树后操作锁必须已释放")
	_stage.add_child(_runner)
	assert_error_code(_runner.clear_active_map(), OK)

	# 阶段 4 衍生场景：set_location 回调显式销毁新房节点，协调器清理残留引用与相机、跳过 map_entered、解锁并仍返回 OK
	var entered_after_free := [0]
	var on_enter_free := func(_m: String, _md: StringName, _r: Node) -> void: entered_after_free[0] += 1
	var on_loc_free_room := func(_mid: String, _eid: String) -> void:
		var r := _runner.get_active_room()
		if r != null and is_instance_valid(r):
			r.queue_free()
	_runner.map_entered.connect(on_enter_free)
	_world.location_changed.connect(on_loc_free_room, CONNECT_ONE_SHOT)
	assert_error_code(await _runner.enter_map("base:village"), OK)
	_runner.map_entered.disconnect(on_enter_free)
	assert_eq(entered_after_free[0], 0, "新房被提交回调销毁时不得发射 map_entered")
	assert_eq(_runner.get_active_room(), null, "新房被提交回调销毁后必须清空活动引用")
	assert_eq(_world_container.get_child_count(), 0)
	assert_eq(_camera_svc.get_follow_target(), null)
	assert_false(_camera_svc.has_bounds())
	assert_false(_runner.is_entering_map())
	await tree.process_frame

	# 3. 阶段 4 提交前 WorldState.set_location() 预算超限（ERR_OUT_OF_MEMORY）：
	# (a) 首次进房失败返回 ERR_OUT_OF_MEMORY、清理新房与相机、且不提前锁死默认装配截止时机
	var oom_runner := ExplorationRunner.new()
	var oom_container := Node2D.new()
	var oom_world := WorldState.new()
	_stage.add_child(oom_runner)
	_stage.add_child(oom_container)
	_fill_world_state_to_headroom(oom_world, 1)
	assert_error_code(oom_runner.configure(oom_container, oom_world, _input, _focus, _lifecycle, null, _camera_svc, _audio), OK)
	assert_error_code(oom_runner.register_map("base:village", village_scene), OK)
	assert_error_code(await oom_runner.enter_map("base:village"), ERR_OUT_OF_MEMORY, "WorldState 预算超限时 enter_map 不得吞错返回 OK")
	assert_eq(oom_runner.get_active_room(), null)
	assert_eq(oom_container.get_child_count(), 0)
	assert_eq(oom_world.get_location().map_id, "")
	assert_false(_camera_svc.has_bounds())
	assert_false(oom_runner.is_entering_map())
	assert_error_code(oom_runner.bind_mode_set(mode_set), OK, "首次进房因 set_location 失败不得提前锁死装配截止时机")

	# (b) 切房与 suspend_active_map 遭遇 set_location() 返回 ERR_OUT_OF_MEMORY 均须准确回滚并返回错误码
	var oom_mode := FailReactivateMode.new()
	var oom_set := ImplementationSet.new(oom_mode)
	var oom_host := EngineHost.new()
	_stage.add_child(oom_host)
	assert_error_code(oom_host.start([oom_set]), OK)
	var oom_runner2 := ExplorationRunner.new()
	var oom_container2 := Node2D.new()
	var oom_world2 := WorldState.new()
	_stage.add_child(oom_runner2)
	_stage.add_child(oom_container2)
	assert_error_code(oom_runner2.configure(oom_container2, oom_world2, _input, _focus, _lifecycle, null, _camera_svc, _audio), OK)
	assert_error_code(oom_runner2.bind_mode_set(oom_set), OK)
	assert_error_code(oom_runner2.register_map("base:v1", village_scene), OK)
	assert_error_code(oom_runner2.register_map("base:v2", village_scene), OK)
	assert_error_code(await oom_runner2.enter_map("base:v1"), OK)
	_fill_world_state_to_headroom(oom_world2, 0)
	oom_mode.extra_location_key = true
	var sus_oom_emitted := [0]
	oom_runner2.map_suspended.connect(func(_m: String, _l: LocationRecord) -> void: sus_oom_emitted[0] += 1)
	var sus_oom := oom_runner2.suspend_active_map()
	assert_false(bool(sus_oom["ok"]), "set_location 返回 ERR_OUT_OF_MEMORY 时 suspend 必须失败")
	assert_error_code(sus_oom["error"] as Error, ERR_OUT_OF_MEMORY)
	assert_false(oom_runner2.is_suspended())
	var oom_v1 := oom_runner2.get_active_room() as Node2D
	assert_true(oom_v1 != null and oom_v1.visible and oom_v1.process_mode == Node.PROCESS_MODE_INHERIT)
	assert_eq(sus_oom_emitted[0], 0)

	var oom_exited: Array[String] = []
	var oom_entered := [0]
	oom_runner2.map_exited.connect(func(mid: String) -> void: oom_exited.append(mid))
	oom_runner2.map_entered.connect(func(_m: String, _md: StringName, _r: Node) -> void: oom_entered[0] += 1)
	assert_error_code(await oom_runner2.enter_map("base:v2"), ERR_OUT_OF_MEMORY)
	assert_eq(oom_runner2.get_active_room(), null)
	assert_eq(oom_container2.get_child_count(), 0)
	assert_eq(oom_world2.get_location().map_id, "base:v1")
	assert_eq(oom_exited, ["base:v1"])
	assert_eq(oom_entered[0], 0)
	await tree.process_frame
	oom_runner.free()
	oom_container.free()
	oom_runner2.free()
	oom_container2.free()
	oom_host.free()


func test_single_owner_lock_rejects_reparent_preemption_and_allows_chained_entry_on_both_paths() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var shared_td := TopDownExplorationMode.new()
	var mode_set := ImplementationSet.new(shared_td)
	assert_error_code(_host.start([mode_set]), OK)

	var r1_scene := _pack_top_down_room(false, true)
	var r2_scene := _pack_top_down_room(false, false)

	# 1. 正常连续玩法流程：map_entered 回调中链式切入下一张地图（直挂、L2 瞬切、L2 淡入淡出三条子路径均须正常完成）
	for cfg in [
		{"trans": false, "fade": 0.0},
		{"trans": true, "fade": 0.0},
		{"trans": true, "fade": 0.04},
	]:
		var chain_runner := ExplorationRunner.new()
		var chain_container := Node2D.new()
		var chain_world := WorldState.new()
		_stage.add_child(chain_runner)
		_stage.add_child(chain_container)
		assert_error_code(
			chain_runner.configure(chain_container, chain_world, _input, _focus, _lifecycle, _transition if bool(cfg["trans"]) else null, _camera_svc, _audio),
			OK
		)
		assert_error_code(chain_runner.bind_mode_set(mode_set), OK)
		assert_error_code(chain_runner.register_map("base:r1", r1_scene), OK)
		assert_error_code(chain_runner.register_map("base:r2", r2_scene), OK)

		var chain_state := {"done": false, "err": ERR_CANT_CREATE}
		var chain_cb := func(mid: String, _m: StringName, _r: Node) -> void:
			if mid == "base:r1":
				chain_state["err"] = await chain_runner.enter_map("base:r2", "", {}, &"", float(cfg["fade"]))
				chain_state["done"] = true
		chain_runner.map_entered.connect(chain_cb)
		assert_error_code(await chain_runner.enter_map("base:r1", "", {}, &"", float(cfg["fade"])), OK)
		for _i in range(60):
			if bool(chain_state["done"]):
				break
			await tree.process_frame
		assert_true(bool(chain_state["done"]), "map_entered 回调发起的链式切房应正常收口")
		assert_error_code(chain_state["err"] as Error, OK, "map_entered 回调中发起下一次切房必须成功")
		assert_eq(chain_runner.get_active_map_id(), "base:r2")
		assert_eq(chain_container.get_child_count(), 1)
		assert_error_code(chain_runner.clear_active_map(), OK)
		await tree.process_frame
		chain_runner.free()
		chain_container.free()

	# 2. ADR-0009 双路径一致性：相机 target_changed 回调中离树重挂并同步切房，直挂与 SceneTransitionService 均返回 ERR_BUSY，
	# 外层安全取消释放锁后，再次正常切房成功
	for use_trans in [false, true]:
		var rep_runner := ExplorationRunner.new()
		var rep_container := Node2D.new()
		var rep_world := WorldState.new()
		_stage.add_child(rep_runner)
		_stage.add_child(rep_container)
		assert_error_code(
			rep_runner.configure(rep_container, rep_world, _input, _focus, _lifecycle, _transition if use_trans else null, _camera_svc, _audio),
			OK
		)
		assert_error_code(rep_runner.bind_mode_set(mode_set), OK)
		assert_error_code(rep_runner.register_map("base:r1", r1_scene), OK)
		assert_error_code(rep_runner.register_map("base:r2", r2_scene), OK)

		var inner_err := [OK]
		var target_reparent_cb := func(_t: Node2D) -> void:
			_stage.remove_child(rep_runner)
			_stage.add_child(rep_runner)
			inner_err[0] = await rep_runner.enter_map("base:r2")
		_camera_svc.target_changed.connect(target_reparent_cb, CONNECT_ONE_SHOT)
		assert_error_code(await rep_runner.enter_map("base:r1"), ERR_UNAVAILABLE)
		assert_error_code(inner_err[0] as Error, ERR_BUSY, "双路径下运行中离树重挂抢占切房必须统一返回 ERR_BUSY")
		assert_eq(rep_container.get_child_count(), 0, "中止切房后不得残留幽灵房间")
		assert_eq(rep_runner.get_active_room(), null)
		assert_false(rep_runner.is_entering_map(), "中止收尾后不得遗留忙锁")
		assert_error_code(await rep_runner.enter_map("base:r2"), OK, "原操作收尾释放锁后下一次正常切房必须成功")
		assert_eq(rep_runner.get_active_map_id(), "base:r2")
		assert_eq(rep_container.get_child_count(), 1)
		assert_error_code(rep_runner.clear_active_map(), OK)
		await tree.process_frame
		rep_runner.free()
		rep_container.free()

	# 3. ADR-0009 替换旧 C 类断言：
	# (a) bounds_changed 离树重挂同步切房 -> ERR_BUSY + 外层取消 + 后续恢复
	var d_runner := ExplorationRunner.new()
	var d_container := Node2D.new()
	var d_world := WorldState.new()
	_stage.add_child(d_runner)
	_stage.add_child(d_container)
	assert_error_code(d_runner.configure(d_container, d_world, _input, _focus, _lifecycle, null, _camera_svc, _audio), OK)
	assert_error_code(d_runner.bind_mode_set(mode_set), OK)
	assert_error_code(d_runner.register_map("base:r1", r1_scene), OK)
	assert_error_code(d_runner.register_map("base:r2", r2_scene), OK)

	var bounds_inner_err := [OK]
	var bounds_reparent_cb := func(_b: Rect2i) -> void:
		_stage.remove_child(d_runner)
		_stage.add_child(d_runner)
		bounds_inner_err[0] = await d_runner.enter_map("base:r2")
	_camera_svc.bounds_changed.connect(bounds_reparent_cb, CONNECT_ONE_SHOT)
	assert_error_code(await d_runner.enter_map("base:r1"), ERR_UNAVAILABLE)
	assert_error_code(bounds_inner_err[0] as Error, ERR_BUSY, "bounds_changed 离树重挂同步切房必须返回 ERR_BUSY")
	assert_eq(d_container.get_child_count(), 0)
	assert_false(_camera_svc.has_bounds())
	assert_error_code(await d_runner.enter_map("base:r2"), OK)
	assert_eq(_camera_svc.get_follow_target(), d_runner.get_active_room().get_node("Player"))

	# (b) 阶段 4 location_changed 离树重挂同步切房 -> 内层 ERR_BUSY，外层已提交返回 OK 保留 r1，收尾后可切 r2
	var loc_inner_err := [OK]
	var post_loc_cb := func(_mid: String, _eid: String) -> void:
		_stage.remove_child(d_runner)
		_stage.add_child(d_runner)
		loc_inner_err[0] = await d_runner.enter_map("base:r2")
	d_world.location_changed.connect(post_loc_cb, CONNECT_ONE_SHOT)
	assert_error_code(await d_runner.enter_map("base:r1"), OK, "set_location 提交后外层切房应返回 OK")
	assert_error_code(loc_inner_err[0] as Error, ERR_BUSY, "location_changed 回调内离树重挂同步切房必须返回 ERR_BUSY")
	assert_eq(d_runner.get_active_map_id(), "base:r1")
	assert_eq(d_container.get_child_count(), 1)
	assert_error_code(await d_runner.enter_map("base:r2"), OK, "外层收尾释放锁后下一次切房成功")

	# (c) suspend 期间 location_changed 离树重挂尝试 resume -> ERR_BUSY + 外层回滚 + 收尾后可正常挂起恢复
	var sus_order: Array[String] = []
	var on_sus := func(_m: String, _l: LocationRecord) -> void: sus_order.append("suspended")
	var on_res := func(_m: String) -> void: sus_order.append("resumed")
	d_runner.map_suspended.connect(on_sus)
	d_runner.map_resumed.connect(on_res)
	var sus_inner_err := [OK]
	var sus_reparent_cb := func(_mid: String, _eid: String) -> void:
		_stage.remove_child(d_runner)
		_stage.add_child(d_runner)
		sus_inner_err[0] = d_runner.resume_suspended_map()
	d_world.location_changed.connect(sus_reparent_cb, CONNECT_ONE_SHOT)
	var bad_sus := d_runner.suspend_active_map()
	assert_false(bool(bad_sus["ok"]))
	assert_error_code(bad_sus["error"] as Error, ERR_UNAVAILABLE)
	assert_error_code(sus_inner_err[0] as Error, ERR_BUSY, "suspend 回调离树重挂重入 resume 必须返回 ERR_BUSY")
	assert_false(d_runner.is_suspended())
	assert_eq(sus_order.size(), 0, "中止回滚后不得发射 map_suspended 或 map_resumed")
	assert_true(bool(d_runner.suspend_active_map()["ok"]))
	assert_error_code(d_runner.resume_suspended_map(), OK)
	d_runner.map_suspended.disconnect(on_sus)
	d_runner.map_resumed.disconnect(on_res)

	# (d) suspend 期间 visibility_changed 离树重挂尝试 clear_active_map -> ERR_BUSY + 外层回滚 + 收尾后可正常清房
	var room_vis := d_runner.get_active_room() as Node2D
	var vis_inner_err := [OK]
	var vis_reparent_cb := func() -> void:
		_stage.remove_child(d_runner)
		_stage.add_child(d_runner)
		vis_inner_err[0] = d_runner.clear_active_map()
	room_vis.visibility_changed.connect(vis_reparent_cb, CONNECT_ONE_SHOT)
	var vis_sus := d_runner.suspend_active_map()
	assert_false(bool(vis_sus["ok"]))
	assert_error_code(vis_inner_err[0] as Error, ERR_BUSY, "visibility_changed 回调离树重挂重入清房必须返回 ERR_BUSY")
	assert_false(d_runner.is_suspended())
	assert_true(room_vis.visible and room_vis.process_mode != Node.PROCESS_MODE_DISABLED)
	assert_error_code(d_runner.clear_active_map(), OK)

	# (e) configure 清理死房期间 target_changed 离树重挂尝试二次 configure -> 内层 ERR_BUSY，外层 OK，收尾后新 configure 成功
	assert_error_code(await d_runner.enter_map("base:r2"), OK)
	d_runner.get_active_room().free()
	var c_alt := Node2D.new()
	var w_alt := WorldState.new()
	_stage.add_child(c_alt)
	var cfg_inner_err := [OK]
	var cfg_reparent_cb := func(_t: Node2D) -> void:
		_stage.remove_child(d_runner)
		_stage.add_child(d_runner)
		cfg_inner_err[0] = d_runner.configure(c_alt, w_alt, _input, _focus, _lifecycle, null, _camera_svc, _audio)
	_camera_svc.target_changed.connect(cfg_reparent_cb, CONNECT_ONE_SHOT)
	assert_error_code(
		d_runner.configure(d_container, d_world, _input, _focus, _lifecycle, null, _camera_svc, _audio),
		OK
	)
	assert_error_code(cfg_inner_err[0] as Error, ERR_BUSY, "configure 死房清理期间离树重挂二次 configure 必须返回 ERR_BUSY")
	assert_error_code(
		d_runner.configure(c_alt, w_alt, _input, _focus, _lifecycle, null, _camera_svc, _audio),
		OK,
		"外层 configure 完成后再次 configure 新容器必须成功"
	)
	assert_error_code(await d_runner.enter_map("base:r2"), OK)
	assert_eq(c_alt.get_child_count(), 1)
	assert_eq(d_container.get_child_count(), 0)


func test_float32_overflow_actor_free_detached_container_and_rollback_safety_guards() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var td_mode := ProbeCounterMode.new()
	var ss_mode := SideScrollExplorationMode.new()
	var modes := ImplementationSet.new(td_mode)
	assert_error_code(modes.add(&"side_scroll", ss_mode), OK)
	assert_error_code(_host.start([modes]), OK)
	assert_error_code(
		_runner.configure(_world_container, _world, _input, _focus, _lifecycle, _transition, _camera_svc, _audio),
		OK
	)
	assert_error_code(_runner.bind_mode_set(modes), OK)
	assert_error_code(_runner.register_map("base:village", _pack_top_down_room(false, true)), OK)
	assert_error_code(_runner.register_map("base:village_b", _pack_top_down_room(false, false)), OK)
	assert_error_code(_runner.register_map("base:cave", _pack_side_scroll_cave_room(), &"side_scroll"), OK)

	# 1. 64 位 JSON 有限浮点（1e40 / 1e25）转 32 位 Vector2 溢出时不会注入 INF/NAN/零向量朝向
	assert_error_code(
		await _runner.enter_map("base:village", "default", {"x": 1e40, "y": 0.0, "facing_x": 1e40, "facing_y": 1e40}),
		OK
	)
	var v_actor := _runner.get_active_room().get_node("Player") as Node2D
	assert_true(v_actor.position.is_finite(), "1e40 坐标溢出 32 位浮点时不得写入 INF 坐标")
	assert_eq(v_actor.position, Vector2(40.0, 50.0), "溢出坐标被拒绝后应回退到入口 Marker2D")
	assert_true(td_mode.get_facing().is_finite() and td_mode.get_facing().length_squared() > 0.5, "1e40 朝向不得注入 NAN")

	td_mode.apply_location(LocationRecord.create("base:village", "default", {"facing_x": 1e25, "facing_y": 1e25}))
	assert_true(td_mode.get_facing().is_finite() and td_mode.get_facing().length_squared() > 0.5, "1e25 朝向不得退化为零向量或 NAN")

	assert_error_code(await _runner.enter_map("base:cave", "default", {"x": 1e40, "y": 10.0}), OK)
	var c_actor := _runner.get_active_room().get_node("Player") as Node2D
	assert_true(c_actor.position.is_finite(), "横版模式 1e40 坐标同样不得注入 INF")
	assert_eq(c_actor.position, Vector2(60.0, 120.0))

	# 2. 自定义模式 apply_location 释放 actor 时，_sync_camera_for_room(Variant) 不触发强类型参数错误
	td_mode.free_actor_on_apply = true
	assert_error_code(await _runner.enter_map("base:village"), OK)
	td_mode.free_actor_on_apply = false
	assert_eq(_camera_svc.get_follow_target(), null)

	# 3. suspend / resume 回调仅离树或仅离树重挂（无重入）时，精准回滚不遗留半残隐藏/停摆态
	var room := _runner.get_active_room() as Node2D
	var only_exit_cb := func(_mid: String, _eid: String) -> void:
		_stage.remove_child(_runner)
	_world.location_changed.connect(only_exit_cb, CONNECT_ONE_SHOT)
	var exit_sus := _runner.suspend_active_map()
	assert_false(bool(exit_sus["ok"]))
	assert_false(_runner.is_suspended())
	assert_true(room.visible and room.process_mode != Node.PROCESS_MODE_DISABLED, "suspend 离树失败须回滚房间可见性与处理状态")
	_stage.add_child(_runner)

	var reparent_cb := func(_mid: String, _eid: String) -> void:
		_stage.remove_child(_runner)
		_stage.add_child(_runner)
	_world.location_changed.connect(reparent_cb, CONNECT_ONE_SHOT)
	assert_false(bool(_runner.suspend_active_map()["ok"]))
	assert_false(_runner.is_suspended())
	assert_true(room.visible and room.process_mode != Node.PROCESS_MODE_DISABLED)

	assert_true(bool(_runner.suspend_active_map()["ok"]))
	var cam_exit_cb := func(_t: Node2D) -> void:
		if _runner.get_parent() != null:
			_stage.remove_child(_runner)
	_camera_svc.target_changed.connect(cam_exit_cb, CONNECT_ONE_SHOT)
	assert_error_code(_runner.resume_suspended_map(), ERR_UNAVAILABLE)
	assert_true(_runner.is_suspended(), "resume 离树失败须回滚保持挂起受管态")
	assert_true(room.process_mode == Node.PROCESS_MODE_DISABLED and not room.visible)
	_stage.add_child(_runner)

	var cam_reparent_cb := func(_t: Node2D) -> void:
		_stage.remove_child(_runner)
		_stage.add_child(_runner)
	_camera_svc.target_changed.connect(cam_reparent_cb, CONNECT_ONE_SHOT)
	assert_error_code(_runner.resume_suspended_map(), ERR_UNAVAILABLE)
	assert_true(_runner.is_suspended())
	assert_true(not room.visible and room.process_mode == Node.PROCESS_MODE_DISABLED)

	# 4. 容器暂时离树时保留挂起/活动房间受管，容器回树后恢复与再切房不产生双房
	_stage.remove_child(_world_container)
	assert_error_code(_runner.resume_suspended_map(), ERR_UNAVAILABLE)
	assert_true(_runner.is_suspended(), "容器暂时离树不得丢失挂起房间所有权")
	assert_eq(_runner.get_active_room(), room)
	_stage.add_child(_world_container)
	assert_error_code(_runner.resume_suspended_map(), OK)
	assert_eq(_world_container.get_child_count(), 1)

	var fade_detach := {"done": false, "err": OK}
	var fade_detach_coro := func() -> void:
		fade_detach["err"] = await _runner.enter_map("base:village_b", "", {}, &"", 0.08)
		fade_detach["done"] = true
	fade_detach_coro.call()
	# fade_detach_coro 同步推进至淡出 Tween await 挂起点，直接在此阶段摘除容器以避免高负载单帧超过 0.08s 越过旧房退场点
	assert_true(_runner.is_entering_map() and _transition.is_transitioning(), "切房应处于淡出阶段挂起态")
	assert_eq(room.get_parent(), _world_container, "淡出中途原房尚未退场")
	_stage.remove_child(_world_container)
	for _i in range(120):
		await tree.process_frame
		if bool(fade_detach["done"]):
			break
	assert_true(bool(fade_detach["done"]))
	assert_error_code(fade_detach["err"] as Error, ERR_UNAVAILABLE)
	assert_eq(_runner.get_active_room(), room, "淡出中途容器暂时离树不得将存活原房脱管")
	_stage.add_child(_world_container)
	assert_error_code(await _runner.enter_map("base:village_b"), OK)
	assert_eq(_world_container.get_child_count(), 1, "容器回树后再切房不得残留幽灵双房")

	# 5. 无 transition 的直挂路径若 candidate 在 restore_room_state 离树，不提前锁死模式清单且不脏写 WorldState
	var fresh_runner := ExplorationRunner.new()
	var fresh_world := WorldState.new()
	var fresh_container := Node2D.new()
	_stage.add_child(fresh_runner)
	_stage.add_child(fresh_container)
	assert_error_code(fresh_runner.configure(fresh_container, fresh_world, _input, _focus, _lifecycle, null, _camera_svc, _audio), OK)
	assert_error_code(fresh_runner.register_map("base:detach", _pack_self_detaching_room()), OK)
	assert_error_code(await fresh_runner.enter_map("base:detach"), ERR_UNAVAILABLE)
	assert_eq(fresh_container.get_child_count(), 0)
	assert_eq(fresh_world.get_location().map_id, "", "失败直挂切房不得提前写入 WorldState 位置")
	assert_error_code(fresh_runner.bind_mode_set(modes), OK, "失败切房不得提前锁死默认装配截止时机")

	# 6. 首次无旧房带淡入进房，淡入中途 runner 离树后必须清理已写入的相机边界
	assert_error_code(_runner.clear_active_map(), OK)
	assert_false(_camera_svc.has_bounds())
	var first_fade := {"done": false, "err": OK, "removed": false, "saw_bounds": false}
	var detach_runner_on_fade_in := func() -> void:
		if not bool(first_fade["done"]) and _runner.get_parent() == _stage:
			first_fade["saw_bounds"] = _camera_svc.has_bounds()
			_stage.remove_child(_runner)
			first_fade["removed"] = true
	_world_container.child_entered_tree.connect(func(_node: Node) -> void:
		detach_runner_on_fade_in.call_deferred()
	, CONNECT_ONE_SHOT)
	var first_coro := func() -> void:
		first_fade["err"] = await _runner.enter_map("base:village", "", {}, &"", 0.08)
		first_fade["done"] = true
	first_coro.call()
	for _i in range(120):
		await tree.process_frame
		if bool(first_fade["done"]):
			break
	assert_true(bool(first_fade["removed"]) and bool(first_fade["saw_bounds"]) and bool(first_fade["done"]))
	assert_error_code(first_fade["err"] as Error, ERR_UNAVAILABLE)
	assert_eq(_world_container.get_child_count(), 0)
	assert_false(_camera_svc.has_bounds(), "首次淡入进房中途 runner 离树后必须清除相机残留边界")
	assert_eq(_camera_svc.get_follow_target(), null)
	_stage.add_child(_runner)

	# 7. 同模式淡出中途旧房外部释放、游离旧房淡入失败、以及回滚重激活/apply_location 失败降级清理
	var fail_mode := FailReactivateMode.new()
	var fail_set := ImplementationSet.new(fail_mode)
	var host2 := EngineHost.new()
	_stage.add_child(host2)
	assert_error_code(host2.start([fail_set]), OK)
	var r2 := ExplorationRunner.new()
	var c2 := Node2D.new()
	var w2 := WorldState.new()
	_stage.add_child(r2)
	_stage.add_child(c2)
	assert_error_code(r2.configure(c2, w2, _input, _focus, _lifecycle, _transition, _camera_svc, _audio), OK)
	assert_error_code(r2.bind_mode_set(fail_set), OK)
	assert_error_code(r2.register_map("base:village", _pack_top_down_room(false, true)), OK)
	assert_error_code(r2.register_map("base:village_b", _pack_top_down_room(false, false)), OK)
	assert_error_code(r2.register_map("base:z_bad", _pack_self_detaching_room()), OK)

	# 同模式淡出切房期间旧房外部释放且切场中止，old_mode 必须被停用
	assert_error_code(await r2.enter_map("base:village"), OK)
	var old_v := r2.get_active_room()
	var same_mode_abort := {"done": false, "err": OK}
	var abort_coro := func() -> void:
		same_mode_abort["err"] = await r2.enter_map("base:village_b", "", {}, &"", 0.08)
		same_mode_abort["done"] = true
	abort_coro.call()
	assert_true(r2.is_entering_map() and _transition.is_transitioning() and is_instance_valid(old_v))
	old_v.free()
	_stage.remove_child(c2)
	for _i in range(120):
		await tree.process_frame
		if bool(same_mode_abort["done"]):
			break
	assert_true(bool(same_mode_abort["done"]))
	assert_error_code(same_mode_abort["err"] as Error, ERR_UNAVAILABLE)
	assert_eq(fail_mode.get_room(), null, "同模式切房失败且旧房真亡时必须调用 old_mode.deactivate()")
	_stage.add_child(c2)

	# 未被 _transition 托管的游离旧房切入带边界新房在淡入中途失败，保留游离旧房且清除失败新房相机边界
	_stage.remove_child(_transition)
	assert_error_code(await r2.enter_map("base:village_b"), OK)
	var detached_old := r2.get_active_room()
	c2.remove_child(detached_old)
	_stage.add_child(_transition)
	var leak_fade := {"done": false, "err": OK, "killed": false, "saw_bounds": false}
	var detach_trans_on_fade_in := func() -> void:
		if not bool(leak_fade["done"]) and _transition.get_parent() == _stage:
			leak_fade["saw_bounds"] = _camera_svc.has_bounds()
			_stage.remove_child(_transition)
			leak_fade["killed"] = true
	c2.child_entered_tree.connect(func(_node: Node) -> void:
		detach_trans_on_fade_in.call_deferred()
	, CONNECT_ONE_SHOT)
	var leak_coro := func() -> void:
		leak_fade["err"] = await r2.enter_map("base:village", "", {}, &"", 0.08)
		leak_fade["done"] = true
	leak_coro.call()
	for _i in range(120):
		await tree.process_frame
		if bool(leak_fade["done"]):
			break
	assert_true(bool(leak_fade["killed"]) and bool(leak_fade["saw_bounds"]) and bool(leak_fade["done"]))
	assert_error_code(leak_fade["err"] as Error, ERR_UNAVAILABLE)
	assert_true(is_instance_valid(detached_old))
	assert_false(_camera_svc.has_bounds(), "游离旧房切新房淡入失败后不得残留失败新房的相机边界")
	assert_eq(_camera_svc.get_follow_target(), null)
	_stage.add_child(_transition)
	c2.add_child(detached_old)
	assert_error_code(r2.clear_active_map(), OK)

	# tree_exiting 离树重挂尝试重入返回 ERR_BUSY + _transition 离树中止时，外层回滚重激活 old_mode
	assert_error_code(await r2.enter_map("base:village"), OK)
	var room_a := r2.get_active_room()
	var failed_inner_err := [OK]
	var busy_reentry_cb := func() -> void:
		_stage.remove_child(r2)
		_stage.add_child(r2)
		failed_inner_err[0] = await r2.enter_map("base:village_b")
		_stage.remove_child(_transition)
	room_a.tree_exiting.connect(busy_reentry_cb, CONNECT_ONE_SHOT)
	assert_error_code(await r2.enter_map("base:village_b"), ERR_UNAVAILABLE)
	assert_error_code(failed_inner_err[0] as Error, ERR_BUSY)
	assert_eq(r2.get_active_room(), room_a)
	assert_eq(fail_mode.get_room(), room_a, "中止回滚后必须重激活 old_mode 而非遗留停用僵尸房间")
	_stage.add_child(_transition)

	# 回滚重激活失败时降级清理旧房不遗留僵尸房间
	assert_error_code(await r2.enter_map("base:village_b"), OK)
	var old_z := r2.get_active_room()
	fail_mode.fail_next_activate = true
	var detach_on_exit := func() -> void:
		_stage.remove_child(_transition)
	old_z.tree_exiting.connect(detach_on_exit, CONNECT_ONE_SHOT)
	assert_error_code(await r2.enter_map("base:z_bad"), ERR_UNAVAILABLE)
	assert_eq(r2.get_active_room(), null, "旧房回滚重激活失败时不得遗留已停用的僵尸活动房间")
	await tree.process_frame
	assert_false(is_instance_valid(old_z))
	_stage.add_child(_transition)

	# 回滚期 old_mode.apply_location() 期间旧房排删死亡时，降级停用 old_mode、清空相机并补发 map_exited
	assert_error_code(await r2.enter_map("base:village"), OK)
	var apply_old := r2.get_active_room()
	var apply_exits: Array[String] = []
	r2.map_exited.connect(func(mid: String) -> void: apply_exits.append(mid))
	var abort_trans_cb := func() -> void:
		fail_mode.queue_free_room_on_apply = true
		_stage.remove_child(_transition)
	apply_old.tree_exiting.connect(abort_trans_cb, CONNECT_ONE_SHOT)
	assert_error_code(await r2.enter_map("base:village_b"), ERR_UNAVAILABLE)
	assert_eq(r2.get_active_room(), null)
	assert_eq(fail_mode.get_room(), null)
	assert_eq(c2.get_child_count(), 0)
	assert_false(_camera_svc.has_bounds())
	assert_eq(apply_exits, ["base:village"], "降级清理死旧房后应补发 map_exited")
	await tree.process_frame
	assert_false(is_instance_valid(apply_old))
	_stage.add_child(_transition)


func test_same_frame_queue_free_visibility_reentry_and_cleanup_lock_safety_guards() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	assert_error_code(
		_runner.configure(_world_container, _world, _input, _focus, _lifecycle, null, _camera_svc, _audio),
		OK
	)
	assert_error_code(_runner.register_map("base:village", _pack_top_down_room(false, true)), OK)
	assert_error_code(_runner.register_map("base:r2", _pack_top_down_room(false, false)), OK)
	assert_error_code(_runner.register_map("base:detach", _pack_self_detaching_room()), OK)

	# 1. 旧房外部释放后 enter_map / resume_suspended_map 清理死房期间必须持忙锁拦截重入
	assert_error_code(await _runner.enter_map("base:village"), OK)
	_runner.get_active_room().free()
	var stale_reentry_err := [OK]
	var stale_cb := func(_t: Node2D) -> void:
		stale_reentry_err[0] = await _runner.enter_map("base:r2")
	_camera_svc.target_changed.connect(stale_cb, CONNECT_ONE_SHOT)
	assert_error_code(await _runner.enter_map("base:village"), OK)
	assert_error_code(stale_reentry_err[0] as Error, ERR_BUSY, "enter_map 清理残留旧房期间必须持忙锁拦截重入")

	assert_true(bool(_runner.suspend_active_map()["ok"]))
	_runner.get_active_room().free()
	var dead_resume_reentry := [OK]
	var dead_resume_cb := func(_t: Node2D) -> void:
		dead_resume_reentry[0] = await _runner.enter_map("base:r2")
	_camera_svc.target_changed.connect(dead_resume_cb, CONNECT_ONE_SHOT)
	assert_error_code(_runner.resume_suspended_map(), ERR_UNAVAILABLE)
	assert_error_code(dead_resume_reentry[0] as Error, ERR_BUSY, "resume 清理死房期间必须持忙锁拦截同步重入")

	# 2. 活动房间被外部 queue_free() 后同帧调用 clear_active_map() 与 enter_map()，立刻摘除排删旧房杜绝同帧双房
	assert_error_code(await _runner.enter_map("base:village"), OK)
	var qf_room_1 := _runner.get_active_room()
	qf_room_1.queue_free()
	assert_error_code(_runner.clear_active_map(), OK)
	assert_eq(_world_container.get_child_count(), 0, "外部 queue_free() 后同帧 clear_active_map 必须立即摘除排删旧房")

	assert_error_code(await _runner.enter_map("base:village"), OK)
	var qf_room_2 := _runner.get_active_room()
	qf_room_2.queue_free()
	assert_error_code(await _runner.enter_map("base:village"), OK)
	assert_eq(_world_container.get_child_count(), 1, "外部 queue_free() 后同帧 enter_map 必须先摘除排删旧房，严禁同帧双房并存")
	assert_true(_runner.get_active_room() != qf_room_2)
	await tree.process_frame
	assert_false(is_instance_valid(qf_room_1))
	assert_false(is_instance_valid(qf_room_2))

	# 3. suspend 修改 visible 触发 visibility_changed 回调重入 suspend，返回 ERR_BUSY 且原始 visible/process_mode 完好
	var room_a := _runner.get_active_room() as Node2D
	var nested_sus_err := [OK]
	var vis_reenter_sus := func() -> void:
		_stage.remove_child(_runner)
		_stage.add_child(_runner)
		nested_sus_err[0] = _runner.suspend_active_map()["error"] as Error
	room_a.visibility_changed.connect(vis_reenter_sus, CONNECT_ONE_SHOT)
	var outer_sus := _runner.suspend_active_map()
	assert_false(bool(outer_sus["ok"]))
	assert_error_code(nested_sus_err[0] as Error, ERR_BUSY, "visibility_changed 回调重入 suspend 必须被 ERR_BUSY 拒绝")
	assert_false(_runner.is_suspended())
	assert_true(room_a.visible and room_a.process_mode == Node.PROCESS_MODE_INHERIT)
	assert_true(bool(_runner.suspend_active_map()["ok"]))
	assert_error_code(_runner.resume_suspended_map(), OK)
	assert_true(room_a.visible and room_a.process_mode == Node.PROCESS_MODE_INHERIT)

	# 4. clear_active_map 清理期间在 target_changed 离树重挂后，内层重入与 bounds_changed 观察者均被 ERR_BUSY 拦截，
	# 且相机边界清空并正常发出 map_exited
	assert_true(_camera_svc.has_bounds())
	var clear_exits: Array[String] = []
	var on_clear_exit := func(mid: String) -> void: clear_exits.append(mid)
	_runner.map_exited.connect(on_clear_exit)
	var clear_inner_err := [OK]
	var bounds_reentry_err := [OK]
	var clear_target_cb := func(_t: Node2D) -> void:
		_stage.remove_child(_runner)
		_stage.add_child(_runner)
		clear_inner_err[0] = await _runner.enter_map("base:detach")
	var bounds_observer := func(_b: Rect2i) -> void:
		bounds_reentry_err[0] = await _runner.enter_map("base:village")
	_camera_svc.target_changed.connect(clear_target_cb, CONNECT_ONE_SHOT)
	_camera_svc.bounds_changed.connect(bounds_observer, CONNECT_ONE_SHOT)
	assert_error_code(_runner.clear_active_map(), OK)
	_runner.map_exited.disconnect(on_clear_exit)
	assert_error_code(clear_inner_err[0] as Error, ERR_BUSY, "clear_active_map 清理中途离树重挂重入必须被 ERR_BUSY 拦截")
	assert_error_code(bounds_reentry_err[0] as Error, ERR_BUSY, "clear_active_map 清理期间 bounds_changed 观察者重入必须被 ERR_BUSY 拦截")
	assert_false(_camera_svc.has_bounds(), "clear_active_map 必须清除相机边界")
	assert_eq(clear_exits, ["base:village"], "clear_active_map 不得吞掉旧房 map_exited")

	# 5. resume_suspended_map 在 bounds_changed 回调离树重挂时，立刻中止不发射虚假 target_changed 且回滚维持挂起态
	assert_error_code(await _runner.enter_map("base:village"), OK)
	var r_res := _runner.get_active_room() as Node2D
	assert_true(bool(_runner.suspend_active_map()["ok"]))
	var bogus_target_fired := [false]
	var on_resume_bounds := func(_b: Rect2i) -> void:
		_stage.remove_child(_runner)
		_stage.add_child(_runner)
	var on_resume_target := func(_t: Node2D) -> void:
		bogus_target_fired[0] = true
	_camera_svc.bounds_changed.connect(on_resume_bounds, CONNECT_ONE_SHOT)
	_camera_svc.target_changed.connect(on_resume_target)
	assert_error_code(_runner.resume_suspended_map(), ERR_UNAVAILABLE)
	_camera_svc.target_changed.disconnect(on_resume_target)
	assert_false(bogus_target_fired[0], "resume 回调离树后必须立刻终止相机同步，不得发射虚假 target_changed")
	assert_true(_runner.is_suspended(), "resume 中止后房间必须回滚保持挂起态")
	assert_true(not r_res.visible and r_res.process_mode == Node.PROCESS_MODE_DISABLED)
	assert_error_code(_runner.resume_suspended_map(), OK)

	# 6. 离树态与排删态的 request_map_exit() / emit_encounter() 返回 ERR_UNAVAILABLE 且不发射信号
	var req_emitted := [0]
	var enc_emitted := [0]
	var on_req := func(_r: MapExitRequest) -> void: req_emitted[0] += 1
	var on_enc := func(_t: EncounterTrigger) -> void: enc_emitted[0] += 1
	_runner.map_exit_requested.connect(on_req)
	_runner.encounter_requested.connect(on_enc)
	_stage.remove_child(_runner)
	assert_error_code(_runner.request_map_exit(MapExitRequest.create("base:village")), ERR_UNAVAILABLE)
	assert_error_code(_runner.emit_encounter(EncounterTrigger.create("base:slime")), ERR_UNAVAILABLE)
	assert_eq(req_emitted[0], 0)
	assert_eq(enc_emitted[0], 0)
	_stage.add_child(_runner)
	_runner.map_exit_requested.disconnect(on_req)
	_runner.encounter_requested.disconnect(on_enc)

	# 7. 同帧 queue_free() 作用在容器、runner 或 configure 死房清理回调时，拒绝进入且绝不遗留忙锁
	var q_container := Node2D.new()
	var q_world := WorldState.new()
	var q_runner := ExplorationRunner.new()
	_stage.add_child(q_container)
	_stage.add_child(q_runner)
	assert_error_code(q_runner.configure(q_container, q_world, _input, _focus, _lifecycle, null, _camera_svc, _audio), OK)
	assert_error_code(q_runner.register_map("base:village", _pack_top_down_room(false, true)), OK)
	q_container.queue_free()
	assert_error_code(await q_runner.enter_map("base:village"), ERR_UNCONFIGURED, "待删容器不得接受直挂进房")
	assert_eq(q_container.get_child_count(), 0)
	assert_eq(q_world.get_location().map_id, "")

	var q_container2 := Node2D.new()
	_stage.add_child(q_container2)
	assert_error_code(q_runner.configure(q_container2, q_world, _input, _focus, _lifecycle, null, _camera_svc, _audio), OK)
	assert_error_code(await q_runner.enter_map("base:village"), OK)
	q_runner.get_active_room().free()
	var qf_self_cb := func(_t: Node2D) -> void:
		q_runner.queue_free()
	_camera_svc.target_changed.connect(qf_self_cb, CONNECT_ONE_SHOT)
	assert_error_code(
		q_runner.configure(q_container2, q_world, _input, _focus, _lifecycle, null, _camera_svc, _audio),
		ERR_UNAVAILABLE
	)
	assert_error_code(q_runner.clear_active_map(), OK, "configure 回调排删 self 后不得遗留操作忙锁")
	assert_error_code(await q_runner.enter_map("base:village"), ERR_UNAVAILABLE, "runner 自身排删后同帧不得进入地图")
	assert_error_code(q_runner.request_map_exit(MapExitRequest.create("base:village")), ERR_UNAVAILABLE)
	assert_error_code(q_runner.emit_encounter(EncounterTrigger.create("base:slime")), ERR_UNAVAILABLE)
	assert_eq(q_container2.get_child_count(), 0)
	await tree.process_frame

	# 8. 直挂路径候选房间 _init() 令容器离树时，阶段 2 早退仍须回收已实例化的游离节点，零孤儿泄漏
	var init_runner := ExplorationRunner.new()
	var init_container := Node2D.new()
	var init_world := WorldState.new()
	_stage.add_child(init_runner)
	_stage.add_child(init_container)
	assert_error_code(init_runner.configure(init_container, init_world, _input, _focus, _lifecycle, null, _camera_svc, _audio), OK)
	var init_root := DetachOnInitRoom.new()
	var init_scene := PackedScene.new()
	assert_error_code(init_scene.pack(init_root), OK)
	init_root.free()
	assert_error_code(init_runner.register_map("base:init_detach", init_scene), OK)
	DetachOnInitRoom.target_to_detach = init_container
	DetachOnInitRoom.last_instance_ref = null
	assert_error_code(await init_runner.enter_map("base:init_detach"), ERR_UNAVAILABLE)
	var created_ref := DetachOnInitRoom.last_instance_ref
	DetachOnInitRoom.target_to_detach = null
	DetachOnInitRoom.last_instance_ref = null
	assert_true(created_ref != null)
	await tree.process_frame
	assert_eq(created_ref.get_ref(), null, "直挂路径 _init() 离树早退后必须回收候选节点，不得孤儿泄漏")
	init_runner.free()
	init_container.free()

	# 9. 空态幂等调用 clear_active_map() 不得越权清空共享 CameraService 绑定或发射多余相机信号
	var idle_runner := ExplorationRunner.new()
	var idle_container := Node2D.new()
	var idle_world := WorldState.new()
	var external_target := Node2D.new()
	_stage.add_child(idle_runner)
	_stage.add_child(idle_container)
	_stage.add_child(external_target)
	assert_error_code(idle_runner.configure(idle_container, idle_world, _input, _focus, _lifecycle, null, _camera_svc, _audio), OK)
	assert_error_code(_camera_svc.set_bounds(Rect2i(0, 0, 320, 240)), OK)
	_camera_svc.set_follow_target(external_target, false)
	var cam_sig_count := [0]
	var on_cam_target := func(_t: Node2D) -> void: cam_sig_count[0] += 1
	var on_cam_bounds := func(_b: Rect2i) -> void: cam_sig_count[0] += 1
	_camera_svc.target_changed.connect(on_cam_target)
	_camera_svc.bounds_changed.connect(on_cam_bounds)
	assert_error_code(idle_runner.clear_active_map(), OK)
	_camera_svc.target_changed.disconnect(on_cam_target)
	_camera_svc.bounds_changed.disconnect(on_cam_bounds)
	assert_eq(_camera_svc.get_follow_target(), external_target, "空态 clear_active_map 不得清空其他模块占用的共享相机目标")
	assert_true(_camera_svc.has_bounds(), "空态 clear_active_map 不得清空其他模块设置的共享相机边界")
	assert_eq(cam_sig_count[0], 0, "空态 clear_active_map 不得发射多余相机信号")
	idle_runner.free()
	idle_container.free()
	external_target.free()


func _pack_ticking_room() -> PackedScene:
	var root := TickingRoom.new()
	root.name = "TickingVillageRoom"
	var entries := Node2D.new()
	entries.name = "Entries"
	root.add_child(entries)
	entries.owner = root
	var def_entry := Marker2D.new()
	def_entry.name = "default"
	def_entry.position = Vector2(40.0, 50.0)
	entries.add_child(def_entry)
	def_entry.owner = root
	var player := CharacterBody2D.new()
	player.name = "Player"
	root.add_child(player)
	player.owner = root
	var scene := PackedScene.new()
	assert_error_code(scene.pack(root), OK)
	root.free()
	return scene


func _pack_dense_decor_room(decor_count: int, npc_at_end: bool, side_scroll: bool, method_only_npc: bool = false) -> PackedScene:
	var root := Node2D.new()
	root.name = "DenseDecorRoom"

	var entries := Node2D.new()
	entries.name = "Entries"
	root.add_child(entries)
	entries.owner = root

	var def_entry := Marker2D.new()
	def_entry.name = "default"
	def_entry.position = Vector2(40.0, 50.0)
	entries.add_child(def_entry)
	def_entry.owner = root

	var player := CharacterBody2D.new()
	player.name = "Player"
	player.motion_mode = CharacterBody2D.MOTION_MODE_GROUNDED if side_scroll else CharacterBody2D.MOTION_MODE_FLOATING
	root.add_child(player)
	player.owner = root

	# 放置更近但非法/隐藏的干扰节点，验证移除上限后仍严格保持可见性与载荷 fail-closed
	var hidden_parent := Node2D.new()
	hidden_parent.name = "HiddenGroup"
	hidden_parent.visible = false
	hidden_parent.position = Vector2(54.0, 50.0) if side_scroll else Vector2(40.0, 62.0)
	root.add_child(hidden_parent)
	hidden_parent.owner = root
	var hidden_npc := Node2D.new()
	hidden_npc.name = "HiddenNpc"
	hidden_npc.add_to_group(ExplorationMode.INTERACTABLE_GROUP, true)
	hidden_npc.set_meta(&"interactable_id", "base:hidden_npc")
	hidden_parent.add_child(hidden_npc)
	hidden_npc.owner = root

	var hidden_layer := CanvasLayer.new()
	hidden_layer.name = "HiddenLayer"
	hidden_layer.visible = false
	root.add_child(hidden_layer)
	hidden_layer.owner = root
	var hidden_layer_npc := Node2D.new()
	hidden_layer_npc.name = "HiddenLayerNpc"
	hidden_layer_npc.position = Vector2(56.0, 50.0) if side_scroll else Vector2(40.0, 64.0)
	hidden_layer_npc.add_to_group(ExplorationMode.INTERACTABLE_GROUP, true)
	hidden_layer_npc.set_meta(&"interactable_id", "base:hidden_layer_npc")
	hidden_layer.add_child(hidden_layer_npc)
	hidden_layer_npc.owner = root

	var bad_sign := Node2D.new()
	bad_sign.name = "InvalidPayloadSign"
	bad_sign.position = Vector2(58.0, 50.0) if side_scroll else Vector2(40.0, 66.0)
	bad_sign.add_to_group(ExplorationMode.INTERACTABLE_GROUP, true)
	bad_sign.set_meta(&"interactable_id", "base:bad_sign")
	bad_sign.set_meta(&"interactable_payload", "not_a_dict")
	root.add_child(bad_sign)
	bad_sign.owner = root

	var target_pos := Vector2(64.0, 50.0) if side_scroll else Vector2(40.0, 74.0)
	var far_pos := Vector2(76.0, 50.0) if side_scroll else Vector2(40.0, 82.0)

	var add_target_npc := func() -> void:
		if method_only_npc:
			var m_npc := MethodOnlyInteractable.new()
			m_npc.name = "MethodNpc"
			m_npc.position = target_pos
			root.add_child(m_npc)
			m_npc.owner = root
		else:
			var npc := Node2D.new()
			npc.name = "NearbyNpc"
			npc.position = target_pos
			npc.add_to_group(ExplorationMode.INTERACTABLE_GROUP, true)
			npc.set_meta(&"interactable_id", "base:nearby_npc")
			npc.set_meta(&"interactable_payload", {"kind": "npc", "order": "end" if npc_at_end else "front"})
			root.add_child(npc)
			npc.owner = root

	if not npc_at_end:
		add_target_npc.call()

	for i in range(decor_count):
		var sp := Sprite2D.new()
		sp.name = "Decor_%d" % i
		sp.position = Vector2(600.0 + float(i), 600.0)
		root.add_child(sp)
		sp.owner = root

	var far_npc := Node2D.new()
	far_npc.name = "FarNpc"
	far_npc.position = far_pos
	far_npc.add_to_group(ExplorationMode.INTERACTABLE_GROUP, true)
	far_npc.set_meta(&"interactable_id", "base:far_npc")
	far_npc.set_meta(&"interactable_payload", {"kind": "far"})
	root.add_child(far_npc)
	far_npc.owner = root

	if npc_at_end:
		add_target_npc.call()

	var scene := PackedScene.new()
	assert_error_code(scene.pack(root), OK)
	root.free()
	return scene


func test_runner_permanent_destruction_cleans_room_mode_camera_while_temp_detach_preserves_state() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var ticking_scene := _pack_ticking_room()
	var cave_scene := _pack_side_scroll_cave_room()

	# 1. 直挂与 L2 转场双路径验证：临时离树重挂保留房间与恢复能力；永久销毁清理房间/模式/相机且新协调器最多一房
	for use_trans in [false, true]:
		var box := Node2D.new()
		_stage.add_child(box)
		var container := Node2D.new()
		var world := WorldState.new()
		var cam_svc := CameraService.new()
		var cam := Camera2D.new()
		var trans := SceneTransitionService.new()
		var host := EngineHost.new()
		var mode := TopDownExplorationMode.new()
		var mode_set := ImplementationSet.new(mode)
		assert_error_code(host.start([mode_set]), OK)
		var runner1 := ExplorationRunner.new()
		for n in [container, cam_svc, cam, trans, host, runner1]:
			box.add_child(n)
		assert_error_code(cam_svc.bind_camera(cam), OK)
		assert_error_code(
			runner1.configure(container, world, _input, _focus, _lifecycle, trans if use_trans else null, cam_svc, _audio),
			OK
		)
		assert_error_code(runner1.bind_mode_set(mode_set), OK)
		assert_error_code(runner1.register_map("base:tick", ticking_scene), OK)
		assert_error_code(runner1.register_map("base:cave", cave_scene), OK)

		assert_error_code(await runner1.enter_map("base:tick"), OK)
		var room1 := runner1.get_active_room() as TickingRoom
		var actor1 := room1.get_node("Player") as CharacterBody2D
		assert_eq(container.get_child_count(), 1)
		assert_eq(cam_svc.get_follow_target(), actor1)
		assert_true(cam_svc.has_bounds())
		await tree.process_frame
		assert_true(room1.process_ticks >= 1, "活动房间入树后应正常执行帧处理")

		# A. 临时离树重挂：绝不销毁活动房间或清空相机，重挂后正常恢复控制权
		box.remove_child(runner1)
		assert_false(runner1.can_accept_gameplay_control())
		assert_eq(container.get_child_count(), 1, "协调器临时离树不得销毁受管活动房间")
		assert_true(is_instance_valid(room1) and room1.visible and room1.is_inside_tree())
		assert_eq(cam_svc.get_follow_target(), actor1, "协调器临时离树不得清空相机绑定")
		assert_true(cam_svc.has_bounds())
		assert_eq(mode.get_room(), room1)
		box.add_child(runner1)
		assert_true(runner1.can_accept_gameplay_control(), "协调器重挂后应恢复探索控制权")
		var before_move_x := actor1.position.x
		_input.set_virtual_move_vector(Vector2.RIGHT)
		for _i in range(4):
			await tree.physics_frame
		_input.set_virtual_move_vector(Vector2.ZERO)
		assert_true(actor1.position.x > before_move_x + 1.0, "协调器重挂后原房间移动控制应恢复正常")

		# B. 仅对协调器调用 queue_free() 永久销毁，保留容器与其余服务，等待两个 process_frame
		runner1.queue_free()
		await tree.process_frame
		await tree.process_frame
		assert_false(is_instance_valid(runner1), "协调器应已被实际销毁")
		assert_eq(container.get_child_count(), 0, "协调器永久销毁后世界容器不得残留活动房间")
		assert_false(is_instance_valid(room1), "协调器永久销毁后原活动房间必须被释放而不再显示或处理")
		assert_eq(cam_svc.get_follow_target(), null, "协调器永久销毁后必须清理相机跟随目标")
		assert_false(cam_svc.has_bounds(), "协调器永久销毁后必须清理相机边界")
		assert_eq(mode.get_room(), null, "协调器永久销毁后探索模式必须已停用")
		if use_trans:
			assert_eq(trans.get_active_scene(), null, "L2 路径协调器销毁后切场服务不得残留死房引用")

		# 在同一世界容器中创建新协调器并进入另一张地图：双路径均最多存在一张活动地图
		var runner2 := ExplorationRunner.new()
		box.add_child(runner2)
		assert_error_code(
			runner2.configure(container, world, _input, _focus, _lifecycle, trans if use_trans else null, cam_svc, _audio),
			OK
		)
		assert_error_code(runner2.register_map("base:cave", cave_scene), OK)
		assert_error_code(await runner2.enter_map("base:cave"), OK)
		assert_eq(container.get_child_count(), 1, "同一世界容器换新协调器进图后最多只允许存在一张活动地图")
		var room2 := runner2.get_active_room() as Node2D
		assert_true(is_instance_valid(room2) and room2.is_inside_tree())
		assert_eq(cam_svc.get_follow_target(), room2.get_node("Player"))

		# C. 挂起态永久销毁：隐藏挂起房间同样被清理释放
		assert_true(bool(runner2.suspend_active_map()["ok"]))
		runner2.queue_free()
		await tree.process_frame
		await tree.process_frame
		assert_eq(container.get_child_count(), 0, "挂起态协调器永久销毁后不得残留隐藏房间")
		assert_false(is_instance_valid(room2))
		assert_eq(cam_svc.get_follow_target(), null)

		# D. 先临时离树再永久销毁：离树时保留，永久销毁后清理
		var runner3 := ExplorationRunner.new()
		box.add_child(runner3)
		assert_error_code(
			runner3.configure(container, world, _input, _focus, _lifecycle, trans if use_trans else null, cam_svc, _audio),
			OK
		)
		assert_error_code(runner3.register_map("base:tick", ticking_scene), OK)
		assert_error_code(await runner3.enter_map("base:tick"), OK)
		var room3 := runner3.get_active_room()
		box.remove_child(runner3)
		assert_eq(container.get_child_count(), 1)
		runner3.queue_free()
		await tree.process_frame
		await tree.process_frame
		assert_eq(container.get_child_count(), 0, "离树态协调器永久销毁后同样必须清理受管房间")
		assert_false(is_instance_valid(room3))
		assert_eq(cam_svc.get_follow_target(), null)
		assert_false(cam_svc.has_bounds())

		# E. 空态协调器永久销毁：不得误清其他模块占用的共享相机绑定
		var external_target := Node2D.new()
		box.add_child(external_target)
		assert_error_code(cam_svc.set_bounds(Rect2i(0, 0, 200, 150)), OK)
		cam_svc.set_follow_target(external_target, false)
		var idle_runner := ExplorationRunner.new()
		box.add_child(idle_runner)
		assert_error_code(
			idle_runner.configure(container, world, _input, _focus, _lifecycle, trans if use_trans else null, cam_svc, _audio),
			OK
		)
		idle_runner.queue_free()
		await tree.process_frame
		await tree.process_frame
		assert_eq(cam_svc.get_follow_target(), external_target, "空态协调器永久销毁不得清空其他模块占用的相机目标")
		assert_true(cam_svc.has_bounds(), "空态协调器永久销毁不得清空其他模块设置的相机边界")

		# F. 同帧移交共享相机：进入探索房间 -> queue_free() 同帧移交至标题画面目标与边界 -> 原房释放且新相机目标与边界完整保留
		var title_target := Node2D.new()
		title_target.name = "TitleCameraTarget"
		box.add_child(title_target)
		var title_bounds := Rect2i(50, 25, 1280, 720)
		var runner4 := ExplorationRunner.new()
		box.add_child(runner4)
		assert_error_code(
			runner4.configure(container, world, _input, _focus, _lifecycle, trans if use_trans else null, cam_svc, _audio),
			OK
		)
		assert_error_code(runner4.register_map("base:tick", ticking_scene), OK)
		assert_error_code(await runner4.enter_map("base:tick"), OK)
		var room4 := runner4.get_active_room()
		assert_eq(cam_svc.get_follow_target(), room4.get_node("Player"))
		runner4.queue_free()
		cam_svc.set_follow_target(title_target, true)
		assert_error_code(cam_svc.set_bounds(title_bounds), OK)
		await tree.process_frame
		await tree.process_frame
		assert_false(is_instance_valid(runner4))
		assert_false(is_instance_valid(room4), "同帧移交相机后旧探索房间仍必须被销毁")
		assert_eq(container.get_child_count(), 0)
		assert_eq(cam_svc.get_follow_target(), title_target, "同帧移交相机后旧协调器销毁不得清空标题画面跟随目标")
		assert_true(cam_svc.has_bounds(), "同帧移交相机后旧协调器销毁不得清空标题画面边界")
		assert_eq(cam_svc.get_bounds(), title_bounds, "同帧移交相机后标题画面边界数值必须完整保留")

		# F2. 同帧移交至外部目标但恰好复用与旧房间相同的 Rect2i 边界，以及清目标为 null 并设置新边界：均不得误清边界
		var same_rect_bounds := Rect2i(0, 0, 400, 300)
		var runner4b := ExplorationRunner.new()
		box.add_child(runner4b)
		assert_error_code(
			runner4b.configure(container, world, _input, _focus, _lifecycle, trans if use_trans else null, cam_svc, _audio),
			OK
		)
		assert_error_code(runner4b.register_map("base:tick", ticking_scene), OK)
		assert_error_code(await runner4b.enter_map("base:tick"), OK)
		runner4b.queue_free()
		cam_svc.set_follow_target(title_target, true)
		assert_error_code(cam_svc.set_bounds(same_rect_bounds), OK)
		await tree.process_frame
		await tree.process_frame
		assert_eq(container.get_child_count(), 0)
		assert_eq(cam_svc.get_follow_target(), title_target)
		assert_true(cam_svc.has_bounds() and cam_svc.get_bounds() == same_rect_bounds, "目标已移交外部节点时即便边界数值相同也不得误清")

		var null_target_bounds := Rect2i(80, 40, 800, 600)
		var runner4c := ExplorationRunner.new()
		box.add_child(runner4c)
		assert_error_code(
			runner4c.configure(container, world, _input, _focus, _lifecycle, trans if use_trans else null, cam_svc, _audio),
			OK
		)
		assert_error_code(runner4c.register_map("base:tick", ticking_scene), OK)
		assert_error_code(await runner4c.enter_map("base:tick"), OK)
		runner4c.queue_free()
		cam_svc.set_follow_target(null, false)
		assert_error_code(cam_svc.set_bounds(null_target_bounds), OK)
		await tree.process_frame
		await tree.process_frame
		assert_eq(container.get_child_count(), 0)
		assert_eq(cam_svc.get_follow_target(), null)
		assert_true(cam_svc.has_bounds() and cam_svc.get_bounds() == null_target_bounds, "同帧清目标为 null 并设置新边界时不得误清新边界")

		# G. 挂起探索后移交共享相机：挂起房间 -> 其他模块接管目标与边界 -> 等待一帧 -> 永久销毁旧协调器 -> 原房释放且新相机状态保留
		var other_target := Node2D.new()
		other_target.name = "OtherModuleTarget"
		box.add_child(other_target)
		var other_bounds := Rect2i(10, 20, 640, 480)
		var runner5 := ExplorationRunner.new()
		box.add_child(runner5)
		assert_error_code(
			runner5.configure(container, world, _input, _focus, _lifecycle, trans if use_trans else null, cam_svc, _audio),
			OK
		)
		assert_error_code(runner5.register_map("base:tick", ticking_scene), OK)
		assert_error_code(await runner5.enter_map("base:tick"), OK)
		var room5 := runner5.get_active_room()
		assert_true(bool(runner5.suspend_active_map()["ok"]))
		cam_svc.set_follow_target(other_target, true)
		assert_error_code(cam_svc.set_bounds(other_bounds), OK)
		await tree.process_frame
		assert_eq(cam_svc.get_follow_target(), other_target)
		assert_eq(cam_svc.get_bounds(), other_bounds)
		runner5.queue_free()
		await tree.process_frame
		await tree.process_frame
		assert_false(is_instance_valid(runner5))
		assert_false(is_instance_valid(room5), "挂起移交相机后销毁旧协调器仍须释放挂起房间")
		assert_eq(container.get_child_count(), 0)
		assert_eq(cam_svc.get_follow_target(), other_target, "挂起移交相机后销毁旧协调器不得清空其他模块的跟随目标")
		assert_true(cam_svc.has_bounds() and cam_svc.get_bounds() == other_bounds, "挂起移交相机后销毁旧协调器不得清空其他模块的相机边界")
		box.free()

	# 2. L2 淡入中途永久销毁协调器：在途新房、模式与相机绑定必须全部清理且切场服务恢复空闲
	var fade_box := Node2D.new()
	_stage.add_child(fade_box)
	var fade_container := Node2D.new()
	var fade_world := WorldState.new()
	var fade_cam_svc := CameraService.new()
	var fade_cam := Camera2D.new()
	var fade_trans := SceneTransitionService.new()
	var fade_host := EngineHost.new()
	var fade_mode := TopDownExplorationMode.new()
	var fade_set := ImplementationSet.new(fade_mode)
	assert_error_code(fade_host.start([fade_set]), OK)
	var fade_runner := ExplorationRunner.new()
	for n in [fade_container, fade_cam_svc, fade_cam, fade_trans, fade_host, fade_runner]:
		fade_box.add_child(n)
	assert_error_code(fade_cam_svc.bind_camera(fade_cam), OK)
	assert_error_code(
		fade_runner.configure(fade_container, fade_world, _input, _focus, _lifecycle, fade_trans, fade_cam_svc, _audio),
		OK
	)
	assert_error_code(fade_runner.bind_mode_set(fade_set), OK)
	assert_error_code(fade_runner.register_map("base:tick", ticking_scene), OK)
	var start_fade := func() -> void:
		await fade_runner.enter_map("base:tick", "", {}, &"", 0.08)
	start_fade.call()
	var freed_mid_fade := false
	for _i in range(120):
		await tree.process_frame
		if not freed_mid_fade and fade_container.get_child_count() > 0:
			fade_runner.queue_free()
			freed_mid_fade = true
		if freed_mid_fade and not fade_trans.is_transitioning() and not is_instance_valid(fade_runner):
			break
	await tree.process_frame
	await tree.process_frame
	assert_true(freed_mid_fade, "应在淡入阶段捕获在途新房并销毁协调器")
	assert_false(fade_trans.is_transitioning(), "协调器淡入中途销毁后切场服务必须恢复空闲")
	assert_eq(fade_container.get_child_count(), 0, "协调器淡入中途销毁不得遗留在途新房")
	assert_eq(fade_trans.get_active_scene(), null)
	assert_eq(fade_cam_svc.get_follow_target(), null)
	assert_false(fade_cam_svc.has_bounds())
	assert_eq(fade_mode.get_room(), null)

	# 3. L2 淡入结束（transition_finished）早于帧尾 NOTIFICATION_PREDELETE 时同帧 queue_free + 相机移交（含相同 Rect2i）：
	# _abort_failed_enter() 与 _degrade_dead_old_room_in_abort() 均不得清空新模块的相机目标与边界
	var fade_title_target := Node2D.new()
	fade_box.add_child(fade_title_target)
	var fade_same_bounds := Rect2i(0, 0, 400, 300)
	var fade_runner2 := ExplorationRunner.new()
	fade_box.add_child(fade_runner2)
	assert_error_code(
		fade_runner2.configure(fade_container, fade_world, _input, _focus, _lifecycle, fade_trans, fade_cam_svc, _audio),
		OK
	)
	assert_error_code(fade_runner2.register_map("base:tick", ticking_scene), OK)
	var on_tf_handoff := func(_lbl: StringName, _scene: Node) -> void:
		fade_runner2.queue_free()
		fade_cam_svc.set_follow_target(fade_title_target, true)
		assert_error_code(fade_cam_svc.set_bounds(fade_same_bounds), OK)
	fade_trans.transition_finished.connect(on_tf_handoff, CONNECT_ONE_SHOT)
	assert_error_code(await fade_runner2.enter_map("base:tick", "", {}, &"", 0.05), ERR_UNAVAILABLE)
	await tree.process_frame
	await tree.process_frame
	assert_false(is_instance_valid(fade_runner2))
	assert_eq(fade_container.get_child_count(), 0, "切场收尾早于 PREDELETE 的同帧排删仍须回收新房间")
	assert_eq(fade_cam_svc.get_follow_target(), fade_title_target, "切场中止路径不得清空同帧移交的共享相机目标")
	assert_true(fade_cam_svc.has_bounds() and fade_cam_svc.get_bounds() == fade_same_bounds, "切场中止路径不得清空同帧移交的共享相机边界")
	fade_box.free()


func test_interaction_probe_scales_past_decor_count_and_is_independent_of_child_order() -> void:
	# 覆盖 俯视/横版 × 直挂/L2 转场 四组组合，在 600 个无关装饰节点下验证节点排列顺序、分组与方法约定均正常交互
	var decor_count := 600
	for side_scroll in [false, true]:
		for use_trans in [false, true]:
			for variant in [
				{"end": false, "method_only": false, "expected_id": "base:nearby_npc"},
				{"end": true, "method_only": false, "expected_id": "base:nearby_npc"},
				{"end": false, "method_only": true, "expected_id": "base:method_npc"},
			]:
				var box := Node2D.new()
				_stage.add_child(box)
				var container := Node2D.new()
				var world := WorldState.new()
				var trans := SceneTransitionService.new()
				var host := EngineHost.new()
				var runner := ExplorationRunner.new()
				for n in [container, trans, host, runner]:
					box.add_child(n)
				var td := TopDownExplorationMode.new()
				var ss := SideScrollExplorationMode.new()
				var mset := ImplementationSet.new(td)
				assert_error_code(mset.add(&"side_scroll", ss), OK)
				assert_error_code(host.start([mset]), OK)
				assert_error_code(
					runner.configure(container, world, _input, _focus, _lifecycle, trans if use_trans else null),
					OK
				)
				assert_error_code(runner.bind_mode_set(mset), OK)
				var sc := _pack_dense_decor_room(decor_count, bool(variant["end"]), side_scroll, bool(variant["method_only"]))
				assert_error_code(runner.register_map("base:dense", sc, &"side_scroll" if side_scroll else &""), OK)
				assert_error_code(await runner.enter_map("base:dense"), OK)

				var hits: Array[Dictionary] = []
				runner.interaction_requested.connect(func(iid: String, payload: Dictionary) -> void:
					hits.append({"id": iid, "payload": payload})
				)
				_input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
				_input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
				assert_eq(
					hits.size(),
					1,
					"超过 512 个装饰节点后无论 NPC 位于前置/末尾或分组/方法声明均应正常交互（side_scroll=%s, use_trans=%s）" % [str(side_scroll), str(use_trans)]
				)
				assert_eq(
					String(hits[0]["id"]),
					String(variant["expected_id"]),
					"应选中最近合法 NPC，忽略隐藏节点、隐藏图层节点与非法载荷节点"
				)

				# 面向相反方向时，面向过滤规则仍须正常工作（俯视朝上背对下方 NPC；横版朝左背对右侧 NPC）
				if side_scroll:
					ss.apply_location(LocationRecord.create("base:dense", "default", {"x": 40.0, "y": 50.0, "facing": -1}))
				else:
					td.apply_location(LocationRecord.create("base:dense", "default", {"x": 40.0, "y": 50.0, "facing_x": 0.0, "facing_y": -1.0}))
				_input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
				_input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
				assert_eq(hits.size(), 1, "背对 NPC 时面向过滤应继续拦截交互")

				# 远离至超距后，距离过滤规则仍须正常工作
				var actor := runner.get_active_room().get_node("Player") as Node2D
				actor.position = Vector2(260.0, 50.0)
				_input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
				_input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
				assert_eq(hits.size(), 1, "超出交互距离后距离过滤应继续拦截交互")
				box.free()


class NonXYCustomExplorationMode:
	extends ExplorationMode

	var return_invalid: bool = false
	var cell_id: String = "north_hall"

	func capture_location(map_id: String, entry_id: String = "") -> LocationRecord:
		if return_invalid:
			return null
		return LocationRecord.create(map_id, entry_id, {"cell": cell_id})


func test_adr0013_sync_active_location_captures_real_position_room_state_and_guards() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	# 未配置与无活动房间前置守卫
	assert_error_code(_runner.sync_active_location(), ERR_UNCONFIGURED, "未配置前同步位置应返回 ERR_UNCONFIGURED")

	var modes := ImplementationSet.new(TopDownExplorationMode.new())
	assert_error_code(modes.add(&"side", SideScrollExplorationMode.new()), OK)
	var custom_mode := NonXYCustomExplorationMode.new()
	assert_error_code(modes.add(&"grid", custom_mode), OK)
	assert_error_code(_host.start([modes]), OK)
	assert_error_code(
		_runner.configure(_world_container, _world, _input, _focus, _lifecycle, _transition, _camera_svc, _audio),
		OK
	)
	assert_error_code(_runner.bind_mode_set(modes), OK)
	assert_error_code(_runner.sync_active_location(), ERR_DOES_NOT_EXIST, "无活动房间时同步位置应返回 ERR_DOES_NOT_EXIST")

	# 1. 俯视房间：主角实际移动后 sync_active_location() 写入真实坐标与房间自定义状态
	assert_error_code(_runner.register_map("base:village", _pack_top_down_room(false, true)), OK)
	assert_error_code(_runner.register_map("base:cave", _pack_side_scroll_cave_room()), OK)
	assert_error_code(await _runner.enter_map("base:village", "default"), OK)
	var v_room := _runner.get_active_room() as StatefulVillageRoom
	var v_actor := v_room.get_node("Player") as CharacterBody2D
	var initial_x := float(_world.get_location().placement.get("x", 0.0))
	v_actor.position = Vector2(initial_x + 46.5, 92.25)
	v_room.torch_lit = true
	assert_error_code(_runner.sync_active_location(), OK, "空闲活动俯视房间同步位置应返回 OK")
	var synced := _world.get_location()
	assert_eq(synced.map_id, "base:village")
	assert_eq(synced.entry_id, "default")
	assert_true(absf(float(synced.placement["x"]) - (initial_x + 46.5)) < 0.01, "应采集真实移动后的 X 坐标")
	assert_true(absf(float(synced.placement["y"]) - 92.25) < 0.01, "应采集真实移动后的 Y 坐标")
	assert_true(bool(_world.get_room_value(v_room.room_id, "torch_lit", false)), "sync_active_location 应一并调用房间 save_room_state 钩子")

	# 2. 挂起态与离树态均拒绝同步
	assert_true(bool(_runner.suspend_active_map()["ok"]))
	assert_error_code(_runner.sync_active_location(), ERR_BUSY, "挂起态同步位置应返回 ERR_BUSY")
	assert_error_code(_runner.resume_suspended_map(), OK)
	_stage.remove_child(_runner)
	assert_error_code(_runner.sync_active_location(), ERR_UNAVAILABLE, "离树态同步位置应返回 ERR_UNAVAILABLE")
	_stage.add_child(_runner)

	# 3. 2D 位置探索模式下主角坐标非有限或节点释放时，严禁静默以空 placement 报告成功
	v_actor.position = Vector2(NAN, 10.0)
	assert_error_code(_runner.sync_active_location(), ERR_INVALID_DATA, "主角坐标 NaN 时必须返回 ERR_INVALID_DATA")
	v_actor.position = Vector2(100.0, 20.0)
	v_actor.free()
	assert_error_code(_runner.sync_active_location(), ERR_INVALID_DATA, "受控主角已释放时必须返回 ERR_INVALID_DATA")

	# 4. 非 x/y 自定义探索模式（grid）：合法非 x/y placement 应成功，返回 null 应失败而不污染 WorldState
	assert_error_code(await _runner.enter_map("base:village", "west", {}, &"grid"), OK)
	custom_mode.cell_id = "altar_cell"
	assert_error_code(_runner.sync_active_location(), OK, "自定义非 x/y 模式返回合法 placement 应同步成功")
	assert_eq(String(_world.get_location().placement.get("cell", "")), "altar_cell")
	assert_eq(_world.get_location().entry_id, "west")
	custom_mode.return_invalid = true
	assert_error_code(_runner.sync_active_location(), ERR_INVALID_DATA, "自定义模式采集返回 null 时应返回 ERR_INVALID_DATA")
	assert_eq(String(_world.get_location().placement.get("cell", "")), "altar_cell", "采集失败不得覆写既有 WorldState 位置")

	# 5. 横版模式同步真实移动位置与朝向
	assert_error_code(await _runner.enter_map("base:cave", "default", {}, &"side"), OK)
	var c_actor := _runner.get_active_room().get_node("Player") as CharacterBody2D
	c_actor.position = Vector2(215.0, -18.0)
	assert_error_code(_runner.sync_active_location(), OK)
	assert_eq(_world.get_location().map_id, "base:cave")
	assert_true(absf(float(_world.get_location().placement["x"]) - 215.0) < 0.01)
	assert_true(absf(float(_world.get_location().placement["y"]) - (-18.0)) < 0.01)

	# 6. 非零淡出切图期间 sync_active_location 必须返回 ERR_BUSY
	_runner.enter_map("base:village", "default", {}, &"", 0.08)
	assert_true(_runner.is_entering_map())
	assert_error_code(_runner.sync_active_location(), ERR_BUSY, "淡出淡入切图期间 sync_active_location 必须返回 ERR_BUSY")
	var wait_deadline := Time.get_ticks_msec() + 1500
	while _runner.is_entering_map() and Time.get_ticks_msec() < wait_deadline:
		await tree.process_frame
	assert_false(_runner.is_entering_map())
	assert_eq(_runner.get_active_map_id(), "base:village")
	await tree.process_frame
