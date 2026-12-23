# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## L3 轻量可选第三方适配器（PhantomCameraDriver / DialogueManagerDriver）契约替身与回退单测。

class FakePhantomCamera2D:
	extends Node2D

	signal physics_target_changed
	signal noise_emitted(noise_output: Transform2D)

	var host_layers: int = 1
	var follow_mode: int = 0
	var follow_target: Node2D = null
	var follow_damping: bool = false
	var follow_damping_value: Vector2 = Vector2.ZERO
	var zoom: Vector2 = Vector2.ONE
	var limit_left: int = -10000000
	var limit_top: int = -10000000
	var limit_right: int = 10000000
	var limit_bottom: int = 10000000
	var teleport_count: int = 0
	var noise_log: Array[Transform2D] = []
	var on_noise_cb: Callable = Callable()

	func get_follow_mode() -> int:
		return follow_mode

	func is_following() -> bool:
		return follow_mode != 0 and follow_target != null and is_instance_valid(follow_target)

	func set_follow_target(t: Node2D) -> void:
		follow_target = t
		physics_target_changed.emit()

	func set_follow_damping(enabled: bool) -> void:
		follow_damping = enabled

	func set_follow_damping_value(val: Vector2) -> void:
		follow_damping_value = val

	func set_zoom(z: Vector2) -> void:
		zoom = z

	func set_limit_left(v: int) -> void:
		limit_left = v

	func set_limit_top(v: int) -> void:
		limit_top = v

	func set_limit_right(v: int) -> void:
		limit_right = v

	func set_limit_bottom(v: int) -> void:
		limit_bottom = v

	func teleport_position() -> void:
		teleport_count += 1

	func emit_noise(xform: Transform2D) -> void:
		noise_log.append(xform)
		noise_emitted.emit(xform)
		if on_noise_cb.is_valid():
			on_noise_cb.call(xform)


class FakePhantomCameraHost:
	extends Node

	var host_layers: int = 1
	var tracked_pcam: FakePhantomCamera2D = null
	var active_pcam: FakePhantomCamera2D = null
	var on_layers_changed_cb: Callable = Callable()
	var zoom_seen_on_activate: Vector2 = Vector2.ZERO
	var damping_seen_on_activate: bool = false
	var target_seen_on_activate: Node2D = null
	var null_deref_hazards: int = 0
	var active_physics_events: int = 0
	var active_noise_events: int = 0
	var custom_physics_events: int = 0
	var custom_noise_events: int = 0
	var custom_persist_noise_events: int = 0

	func get_host_layers() -> int:
		return host_layers

	func set_host_layers(value: int) -> void:
		var was_active := active_pcam != null
		host_layers = value
		_refresh_active()
		if not was_active and active_pcam != null:
			zoom_seen_on_activate = active_pcam.zoom
			damping_seen_on_activate = active_pcam.follow_damping
			target_seen_on_activate = active_pcam.follow_target
		if on_layers_changed_cb.is_valid():
			on_layers_changed_cb.call(value)

	func get_active_pcam() -> Node:
		return active_pcam

	func _check_pcam_physics() -> void:
		# 与上游 phantom-camera v0.12.1.1 保持精确同名：在 _active_pcam_2d 为空时触发空引用风险
		if active_pcam == null or not is_instance_valid(active_pcam):
			null_deref_hazards += 1
			return
		active_physics_events += 1

	func _noise_emitted_2d(_noise_output: Transform2D) -> void:
		if active_pcam == null or not is_instance_valid(active_pcam):
			null_deref_hazards += 1
			return
		active_noise_events += 1

	func on_game_physics_target() -> void:
		custom_physics_events += 1

	func on_game_noise_runtime(noise_output: Transform2D) -> void:
		if get_active_pcam() != null and noise_output.origin != Vector2.ZERO:
			custom_noise_events += 1

	func on_game_noise_persist(noise_output: Transform2D) -> void:
		if get_active_pcam() != null and noise_output.origin != Vector2.ZERO:
			custom_persist_noise_events += 1

	func _refresh_active() -> void:
		if (
			tracked_pcam != null
			and is_instance_valid(tracked_pcam)
			and tracked_pcam.visible
			and (tracked_pcam.host_layers & host_layers) != 0
		):
			active_pcam = tracked_pcam
			if not active_pcam.physics_target_changed.is_connected(_check_pcam_physics):
				active_pcam.physics_target_changed.connect(_check_pcam_physics)
			if not active_pcam.noise_emitted.is_connected(_noise_emitted_2d):
				active_pcam.noise_emitted.connect(_noise_emitted_2d)
			var parent_cam := get_parent() as Camera2D
			if parent_cam != null:
				parent_cam.top_level = true
		else:
			# 故意模拟上游 _pcam_host_layer_changed：置空 active_pcam 但不断开 _check_pcam_physics 与 _noise_emitted_2d
			active_pcam = null

	func _physics_process(_delta: float) -> void:
		_refresh_active()
		var parent_cam := get_parent() as Camera2D
		if parent_cam == null or active_pcam == null or not is_instance_valid(active_pcam):
			return
		var pos := active_pcam.global_position
		if active_pcam.is_following():
			pos = active_pcam.follow_target.global_position
		parent_cam.global_position = pos
		parent_cam.zoom = active_pcam.zoom


class FakeDialogueResource:
	extends Resource

	var cues: Dictionary = {}
	var lines: Dictionary = {}


class FakeDialogueResponse:
	extends RefCounted

	var text: String = ""
	var next_id: String = ""
	var is_allowed: bool = true
	var tags: PackedStringArray = PackedStringArray()


class FakeDialogueLine:
	extends RefCounted

	var id: String = ""
	var character: String = ""
	var text: String = ""
	var next_id: String = ""
	var tags: PackedStringArray = PackedStringArray()
	var responses: Array = []


class FakeDialogueManager:
	extends RefCounted

	signal resume_async

	var captured_bridge: Object = null
	var force_async_on_key: String = ""
	var force_malformed_on_key: String = ""
	var on_fetch_cb: Callable = Callable()

	func get_next_dialogue_line(resource: Resource, key: String, extra_game_states: Array = []) -> Variant:
		var bridge: Object = extra_game_states[0] if (not extra_game_states.is_empty() and extra_game_states[0] is Object) else null
		captured_bridge = bridge
		if on_fetch_cb.is_valid():
			on_fetch_cb.call(key, bridge)
		if key == force_malformed_on_key and not force_malformed_on_key.is_empty():
			return {"bad": true}
		if key == force_async_on_key and not force_async_on_key.is_empty():
			if bridge != null:
				bridge.call("add_item", "base:gold", 99)
			await resume_async
			if bridge != null:
				bridge.call("set_flag", "late_async_leak", true)
			return null

		var cues_map: Dictionary = resource.get("cues")
		# 模拟上游片段栈弹栈：如 "END|snippet_done" 弹栈继续执行；"end!|snippet_done" 立即终止整段对话
		var effective_key := key
		if "|" in key:
			var segs := key.split("|")
			if segs[0] == "END!" or segs[0] == "end!" or segs[0] == "@end!":
				return null
			if segs[0] == "END" or segs[0] == "end":
				effective_key = segs[1]
		var clean_key := effective_key.substr(1) if effective_key.begins_with("@") else effective_key
		var resolved_key := String(cues_map.get(clean_key, clean_key))
		if resolved_key == "END" or resolved_key == "end" or resolved_key == "END!" or resolved_key == "end!" or resolved_key.is_empty():
			return null

		if resolved_key == "snippet_sub":
			var lsub := FakeDialogueLine.new()
			lsub.id = "snippet_sub"
			lsub.character = "旅人"
			lsub.text = "子片段内容"
			lsub.next_id = "END|snippet_done"
			return lsub

		if resolved_key == "snippet_done":
			var ldone := FakeDialogueLine.new()
			ldone.id = "snippet_done"
			ldone.character = "旅人"
			ldone.text = "回到主对话"
			ldone.next_id = "END"
			return ldone

		if resolved_key == "bad_at_next":
			var lbad := FakeDialogueLine.new()
			lbad.id = "bad_at_next"
			lbad.character = "旅人"
			lbad.text = "指向畸形 next_id"
			lbad.next_id = "bad@"
			return lbad

		if resolved_key == "force_end_bang":
			var lbang := FakeDialogueLine.new()
			lbang.id = "force_end_bang"
			lbang.character = "旅人"
			lbang.text = "直接终止整段对话"
			lbang.next_id = "@end!"
			return lbang

		if resolved_key == "snippet_force_end":
			var lsb := FakeDialogueLine.new()
			lsb.id = "snippet_force_end"
			lsb.character = "旅人"
			lsb.text = "子片段内强制终止"
			lsb.next_id = "end!|snippet_done"
			return lsb

		if resolved_key == "1":
			var line1 := FakeDialogueLine.new()
			line1.id = "1"
			line1.character = "旅人"
			line1.text = "要交换通行证吗？"
			line1.tags = PackedStringArray(["npc", "trade"])

			var r_trade := FakeDialogueResponse.new()
			r_trade.text = "交出金币并开启任务门"
			r_trade.next_id = "@2"
			r_trade.is_allowed = (
				bridge != null
				and bool(bridge.call("has_item", "base:gold", 10))
				and bool(bridge.call("is_quest_stage", "base:gate", "permitted"))
			)

			var r_hidden := FakeDialogueResponse.new()
			r_hidden.text = "隐藏密语"
			r_hidden.next_id = "@end"
			r_hidden.is_allowed = bridge != null and bool(bridge.call("has_flag", "secret"))
			r_hidden.tags = PackedStringArray(["hide_if_disabled"])

			var r_fail_action := FakeDialogueResponse.new()
			r_fail_action.text = "执行非法动作"
			r_fail_action.next_id = "@3"
			r_fail_action.is_allowed = true

			var r_leave := FakeDialogueResponse.new()
			r_leave.text = "离开"
			r_leave.next_id = "@end"
			r_leave.is_allowed = true

			line1.responses = [r_trade, r_hidden, r_fail_action, r_leave]
			return line1

		if resolved_key == "2":
			if bridge != null:
				bridge.call("remove_item", "base:gold", 10)
				bridge.call("set_flag", "traded", true)
			var line2 := FakeDialogueLine.new()
			line2.id = "2"
			line2.character = "旅人"
			line2.text = "交易完成！"
			line2.next_id = "END"
			return line2

		if resolved_key == "3":
			if bridge != null:
				bridge.call("add_item", "base:gold", 50)
				bridge.call("run_action", "unregistered_cheat_action", {})
			var line3 := FakeDialogueLine.new()
			line3.id = "3"
			line3.text = "不应到达"
			line3.next_id = "END"
			return line3

		return null


var _stage: Node2D = null
var _host: EngineHost = null


func before_each() -> void:
	_stage = Node2D.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(_stage)
	_host = EngineHost.new()
	_stage.add_child(_host)


func after_each() -> void:
	if is_instance_valid(_stage):
		_stage.free()
	_stage = null
	_host = null


func test_phantom_camera_adapter_maps_camera_service_and_falls_back_to_default() -> void:
	# 1. 未安装第三方插件时检测返回 false，不崩溃；非法节点被拒绝
	assert_false(PhantomCameraDriver.is_plugin_available())
	var pcam_drv := PhantomCameraDriver.new()
	var bad_node := Node2D.new()
	_stage.add_child(bad_node)
	assert_error_code(pcam_drv.bind_phantom_camera(null), ERR_INVALID_PARAMETER)
	assert_error_code(pcam_drv.bind_phantom_camera(bad_node), ERR_INVALID_PARAMETER)
	assert_eq(pcam_drv.get_phantom_camera(), null)

	# 2. 通过一次性 ImplementationSet 装配进 CameraService，与默认 DefaultCameraDriver 共存
	var default_cam_drv := DefaultCameraDriver.new()
	var cam_choices := ImplementationSet.new(default_cam_drv)
	assert_error_code(cam_choices.add(&"phantom", pcam_drv), OK)
	assert_error_code(_host.start([cam_choices]), OK)

	var cam_svc := CameraService.new()
	var cam := Camera2D.new()
	var pcam := FakePhantomCamera2D.new()
	var player := Node2D.new()
	player.position = Vector2(260.0, 180.0)
	_stage.add_child(cam_svc)
	_stage.add_child(cam)
	_stage.add_child(pcam)
	_stage.add_child(player)

	assert_error_code(cam_svc.bind_driver_set(cam_choices, &"phantom"), OK)
	assert_error_code(cam_svc.set_zoom(Vector2(2.0, 2.0)), OK)
	assert_error_code(cam_svc.set_follow_smoothing(5.0), OK)
	assert_error_code(cam_svc.set_bounds(Rect2i(0, 0, 200, 150)), OK)
	assert_error_code(cam_svc.bind_camera(cam), OK)
	cam_svc.set_follow_target(player, false)

	# R1-#2: 未绑定 pcam 期间触发抖动会回退写入 Camera2D.offset；随后绑定 pcam 必须立刻清零旧 offset 防叠加残留
	assert_error_code(cam_svc.trigger_shake(8.0, 0.2), OK)
	cam_svc.step(0.05)
	assert_ne(cam.offset, Vector2.ZERO)

	# 绑定 FakePhantomCamera2D 后，所有已缓存状态（缩放、阻尼、边界、目标与自动 SIMPLE 模式）立即同步且 cam.offset 归零
	assert_error_code(pcam_drv.bind_phantom_camera(pcam), OK)
	assert_eq(cam.offset, Vector2.ZERO, "绑定带 emit_noise 的 pcam 后必须清空此前回退写入的 Camera2D.offset")
	cam_svc.step(0.20)
	assert_eq(cam.offset, Vector2.ZERO)
	assert_eq(pcam_drv.get_phantom_camera(), pcam)
	assert_eq(pcam.zoom, Vector2(2.0, 2.0))
	assert_true(pcam.follow_damping)
	assert_true(absf(pcam.follow_damping_value.x - 0.2) < 0.001)
	assert_eq(pcam.limit_right, 200)
	assert_eq(pcam.limit_bottom, 150)
	assert_eq(pcam.follow_target, player)
	assert_eq(pcam.follow_mode, PhantomCameraDriver.FOLLOW_MODE_SIMPLE)

	# 若策划在编辑器中已设为 FRAMED(5)，换目标时不得覆盖原模式
	var framed_pcam := FakePhantomCamera2D.new()
	framed_pcam.follow_mode = 5
	_stage.add_child(framed_pcam)
	assert_error_code(pcam_drv.bind_phantom_camera(framed_pcam), OK)
	assert_eq(framed_pcam.follow_mode, 5)

	# 瞬移定位与噪声抖动/停止归零
	cam_svc.snap_to(Vector2(500.0, 400.0))
	assert_eq(framed_pcam.global_position, Vector2(200.0, 150.0))
	assert_eq(framed_pcam.teleport_count, 1)

	assert_error_code(cam_svc.trigger_shake(10.0, 0.2), OK)
	cam_svc.step(0.05)
	assert_true(framed_pcam.noise_log.size() >= 1)
	assert_ne(framed_pcam.noise_log[-1].origin, Vector2.ZERO)
	cam_svc.step(0.20)
	assert_eq(framed_pcam.noise_log[-1], Transform2D.IDENTITY, "抖动结束必须将 PhantomCamera 噪声复位为单位阵")

	# 清除边界、解绑 pcam（仅复位一次噪声不重复发送）与释放节点后安全降级不报错
	cam_svc.clear_bounds()
	assert_eq(framed_pcam.limit_right, PhantomCameraDriver.DEFAULT_LIMIT)
	var noise_before_unbind := framed_pcam.noise_log.size()
	pcam_drv.unbind_phantom_camera()
	assert_eq(framed_pcam.noise_log.size(), noise_before_unbind + 1, "解绑 pcam 应恰好复位一次噪声")
	assert_eq(framed_pcam.noise_log[-1], Transform2D.IDENTITY)
	assert_error_code(pcam_drv.bind_phantom_camera(framed_pcam), OK)
	framed_pcam.free()
	assert_eq(pcam_drv.get_phantom_camera(), null)
	cam_svc.step(0.05)

	# 3. 同清单内切回内置 DefaultCameraDriver 后完整可用（模拟移除第三方插件后的默认路径）
	assert_error_code(cam_svc.select_driver(), OK)
	assert_eq(cam_svc.get_active_driver(), default_cam_drv)
	assert_error_code(cam_svc.bind_camera(cam), OK)
	cam_svc.snap_to(Vector2(30.0, 40.0))
	assert_eq(cam.global_position, Vector2(30.0, 40.0))


func test_phantom_camera_host_ownership_handoff_preserves_default_control_across_frames() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	# 1. Phantom -> Default -> Phantom（保留 FakePhantomCameraHost 与 FakePhantomCamera2D 不释放，持续多物理/处理帧）
	var cam := Camera2D.new()
	cam.top_level = false
	var pcam_host := FakePhantomCameraHost.new()
	pcam_host.host_layers = 4 # 验证保留作者自定义层掩码
	pcam_host.process_mode = Node.PROCESS_MODE_ALWAYS
	var pcam := FakePhantomCamera2D.new()
	pcam.host_layers = 4
	pcam.follow_mode = 5 # 保留作者自定义 FRAMED 跟随模式
	pcam_host.tracked_pcam = pcam
	var player := Node2D.new()
	player.position = Vector2(180.0, 90.0)
	var cam_svc := CameraService.new()
	_stage.add_child(cam_svc)
	_stage.add_child(cam)
	cam.add_child(pcam_host)
	_stage.add_child(pcam)
	_stage.add_child(player)

	var pcam_drv := PhantomCameraDriver.new()
	var bad_host := Node.new()
	_stage.add_child(bad_host)
	assert_error_code(pcam_drv.bind_phantom_host(null), ERR_INVALID_PARAMETER)
	assert_error_code(pcam_drv.bind_phantom_host(bad_host), ERR_INVALID_PARAMETER)

	var def_drv := DefaultCameraDriver.new()
	var choices := ImplementationSet.new(def_drv)
	assert_error_code(choices.add(&"phantom", pcam_drv), OK)
	assert_error_code(_host.start([choices]), OK)

	assert_error_code(cam_svc.bind_driver_set(choices, &"phantom"), OK)
	assert_error_code(cam_svc.set_zoom(Vector2(2.0, 2.0)), OK)
	assert_error_code(cam_svc.bind_camera(cam), OK)
	assert_error_code(pcam_drv.bind_phantom_camera(pcam), OK)
	cam_svc.set_follow_target(player, true)
	assert_eq(pcam_drv.get_phantom_host(), pcam_host, "on_camera_bound 应自动发现并管理 Camera2D 下的 PhantomCameraHost")

	for _i in range(4):
		await tree.physics_frame
		await tree.process_frame
	assert_eq(cam.global_position, Vector2(180.0, 90.0))
	assert_eq(cam.zoom, Vector2(2.0, 2.0))
	assert_eq(pcam_host.get_active_pcam(), pcam)

	# 切回默认驱动（不释放 pcam_host / pcam），移动旧跟随目标并等待 5 组物理/处理帧
	assert_error_code(cam_svc.select_driver(), OK)
	assert_eq(pcam_host.get_host_layers(), 0, "退出第三方驱动后宿主层必须归零停控")
	assert_eq(pcam_host.process_mode, Node.PROCESS_MODE_DISABLED)
	assert_false(cam.top_level, "交还控制权时应恢复 Camera2D 原 top_level")
	assert_error_code(cam_svc.bind_camera(cam), OK)
	cam_svc.set_follow_target(null, false)
	cam_svc.clear_bounds()
	cam_svc.snap_to(Vector2(45.0, 65.0))
	assert_error_code(cam_svc.set_zoom(Vector2(1.25, 1.25)), OK)
	player.position = Vector2(245.0, 120.0)

	for _i in range(5):
		await tree.physics_frame
		await tree.process_frame
	assert_eq(cam.global_position, Vector2(45.0, 65.0), "切回默认驱动后等待多帧，旧第三方宿主不得覆写默认相机位置")
	assert_eq(cam.zoom, Vector2(1.25, 1.25), "切回默认驱动后等待多帧，旧第三方宿主不得覆写默认相机缩放")
	assert_eq(pcam_host.get_active_pcam(), null)

	# 再次切入第三方驱动：恢复原自定义 host_layers=4、process_mode=ALWAYS 与 FRAMED 跟随模式
	assert_error_code(cam_svc.select_driver(&"phantom"), OK)
	assert_error_code(cam_svc.bind_camera(cam), OK)
	assert_eq(pcam_host.get_host_layers(), 4, "重新接管时必须无损恢复作者原 host_layers")
	assert_eq(pcam_host.process_mode, Node.PROCESS_MODE_ALWAYS, "重新接管时必须无损恢复作者原 process_mode")
	assert_eq(pcam.follow_mode, 5, "重新接管不得破坏作者原 FRAMED 跟随模式")
	cam_svc.set_follow_target(player, true)
	assert_error_code(cam_svc.set_zoom(Vector2(2.0, 2.0)), OK)
	for _i in range(5):
		await tree.physics_frame
		await tree.process_frame
	assert_eq(cam.global_position, Vector2(245.0, 120.0))
	assert_eq(cam.zoom, Vector2(2.0, 2.0))
	assert_eq(pcam_host.get_active_pcam(), pcam)

	# 2. Default -> Phantom -> Default：装配期 bind_phantom_host 提前挂起宿主，避免默认起步期间被抢控
	var host2 := EngineHost.new()
	var cam_svc2 := CameraService.new()
	var cam2 := Camera2D.new()
	var pcam_host2 := FakePhantomCameraHost.new()
	pcam_host2.host_layers = 2
	var pcam2 := FakePhantomCamera2D.new()
	pcam2.host_layers = 2
	pcam2.position = Vector2(999.0, 999.0)
	pcam2.zoom = Vector2(3.0, 3.0)
	pcam_host2.tracked_pcam = pcam2
	var p2 := Node2D.new()
	p2.position = Vector2(30.0, 40.0)
	_stage.add_child(host2)
	_stage.add_child(cam_svc2)
	_stage.add_child(cam2)
	cam2.add_child(pcam_host2)
	_stage.add_child(pcam2)
	_stage.add_child(p2)

	var pcam_drv2 := PhantomCameraDriver.new()
	assert_error_code(pcam_drv2.bind_phantom_host(pcam_host2), OK)
	assert_eq(pcam_host2.get_host_layers(), 0, "待机态登记宿主必须立即挂起，防止默认起步期抢控")
	assert_error_code(pcam_drv2.bind_phantom_camera(pcam2), OK)
	var choices2 := ImplementationSet.new(DefaultCameraDriver.new())
	assert_error_code(choices2.add(&"phantom", pcam_drv2), OK)
	assert_error_code(host2.start([choices2]), OK)

	assert_error_code(cam_svc2.bind_driver_set(choices2), OK) # 默认驱动起步
	assert_error_code(cam_svc2.bind_camera(cam2), OK)
	cam_svc2.snap_to(Vector2(12.0, 34.0))
	assert_error_code(cam_svc2.set_zoom(Vector2(1.5, 1.5)), OK)
	for _i in range(5):
		await tree.physics_frame
		await tree.process_frame
	assert_eq(cam2.global_position, Vector2(12.0, 34.0), "默认起步期等待多帧，挂起的第三方宿主不得抢控")
	assert_eq(cam2.zoom, Vector2(1.5, 1.5))

	assert_error_code(cam_svc2.select_driver(&"phantom"), OK)
	assert_error_code(cam_svc2.bind_camera(cam2), OK)
	cam_svc2.set_follow_target(p2, true)
	for _i in range(5):
		await tree.physics_frame
		await tree.process_frame
	assert_eq(cam2.global_position, Vector2(30.0, 40.0))
	assert_eq(pcam_host2.get_host_layers(), 2)

	assert_error_code(cam_svc2.select_driver(), OK)
	assert_error_code(cam_svc2.bind_camera(cam2), OK)
	cam_svc2.set_follow_target(null, false)
	cam_svc2.snap_to(Vector2(70.0, 80.0))
	p2.position = Vector2(500.0, 500.0)
	for _i in range(5):
		await tree.physics_frame
		await tree.process_frame
	assert_eq(cam2.global_position, Vector2(70.0, 80.0))

	# 3. 换绑另一台无宿主的 Camera2D 时不误恢复旧相机的宿主且不触发挂起宿主 physics_target_changed 空引用；
	#    换回原相机或 unbind_phantom_host 后改目标再重绑仍无损恢复原层掩码并补同步最新目标与缩放
	var cam_plain := Camera2D.new()
	_stage.add_child(cam_plain)
	assert_error_code(cam_svc2.select_driver(&"phantom"), OK)
	assert_error_code(cam_svc2.bind_camera(cam2), OK)
	cam_svc2.set_follow_target(p2, false)
	assert_eq(pcam_host2.get_active_pcam(), pcam2)

	assert_error_code(cam_svc2.bind_camera(cam_plain), OK)
	assert_eq(pcam_host2.get_host_layers(), 0, "绑定另一台 Camera2D 时不得恢复旧相机的 PhantomCameraHost")
	assert_eq(pcam_drv2.get_phantom_host(), null)
	cam_svc2.set_follow_target(null, false)
	assert_eq(pcam_host2.null_deref_hazards, 0, "切至无宿主相机并改目标不得触发已挂起旧宿主的 physics_target_changed 空引用")

	assert_error_code(cam_svc2.bind_camera(cam2), OK)
	assert_eq(pcam_host2.get_host_layers(), 2, "切回原 Camera2D 时必须无损恢复此前保存的 host_layers")
	assert_eq(pcam2.follow_target, null, "切回原宿主后必须自动补同步此前推迟的目标变更")
	assert_eq(pcam_host2.null_deref_hazards, 0)

	# 活跃态 unbind_phantom_host 后更新目标与重绑 pcam 不得触发挂起宿主空引用；再 bind_phantom_host 须补同步最新缩放与目标
	pcam_drv2.unbind_phantom_host()
	assert_eq(pcam_host2.get_host_layers(), 0)
	cam_svc2.set_follow_target(p2, false)
	assert_error_code(cam_svc2.set_zoom(Vector2(1.75, 1.75)), OK)
	assert_error_code(pcam_drv2.bind_phantom_camera(pcam2), OK)
	assert_eq(pcam_host2.null_deref_hazards, 0, "unbind_phantom_host 后改目标或重绑 pcam 不得触发已挂起宿主空引用")
	assert_error_code(pcam_drv2.bind_phantom_host(pcam_host2), OK)
	assert_eq(pcam_host2.get_host_layers(), 2, "活跃态重新 bind_phantom_host 必须无损恢复原 host_layers")
	assert_eq(pcam_host2.zoom_seen_on_activate, Vector2(1.75, 1.75), "活跃态 bind_phantom_host 唤醒瞬间须先同步最新 zoom")
	assert_eq(pcam_host2.target_seen_on_activate, p2, "活跃态 bind_phantom_host 唤醒瞬间须已同步最新 follow_target")
	assert_eq(pcam2.follow_target, p2, "活跃态 bind_phantom_host 唤醒后须自动补同步此前推迟的目标")
	assert_eq(pcam_host2.null_deref_hazards, 0)

	# 4. 唤醒宿主瞬间 pcam 已先同步最新 zoom/damping/target；双相机双宿主往返与回调释放/重入不崩溃不覆盖
	var p2_next := Node2D.new()
	_stage.add_child(p2_next)
	assert_error_code(cam_svc2.select_driver(), OK)
	assert_error_code(cam_svc2.set_zoom(Vector2(2.5, 2.5)), OK)
	assert_error_code(cam_svc2.set_follow_smoothing(4.0), OK)
	cam_svc2.set_follow_target(p2_next, false)
	assert_error_code(cam_svc2.select_driver(&"phantom"), OK)
	assert_error_code(cam_svc2.bind_camera(cam2), OK)
	assert_eq(pcam_host2.zoom_seen_on_activate, Vector2(2.5, 2.5), "宿主唤醒瞬间 pcam 必须已同步最新 zoom")
	assert_true(pcam_host2.damping_seen_on_activate, "宿主唤醒瞬间 pcam 必须已同步最新 damping")
	assert_eq(pcam_host2.target_seen_on_activate, p2_next, "宿主唤醒瞬间 pcam 必须已同步切默认期间更新的最新 follow_target")

	var cam3 := Camera2D.new()
	var pcam_host3 := FakePhantomCameraHost.new()
	pcam_host3.host_layers = 8
	pcam_host3.process_mode = Node.PROCESS_MODE_WHEN_PAUSED
	_stage.add_child(cam3)
	cam3.add_child(pcam_host3)
	assert_error_code(cam_svc2.bind_camera(cam3), OK)
	assert_eq(pcam_host2.get_host_layers(), 0, "切至第二台带宿主相机时，旧相机宿主必须挂起")
	assert_eq(pcam_host3.get_host_layers(), 8)
	cam_svc2.set_follow_target(null, false)
	assert_eq(pcam_host2.null_deref_hazards, 0, "切至不同层宿主相机并改目标不得触发旧挂起宿主空引用")
	assert_error_code(cam_svc2.bind_camera(cam2), OK)
	assert_eq(pcam_host3.get_host_layers(), 0, "切回第一台相机时，第二台宿主必须挂起")
	assert_eq(pcam_host2.get_host_layers(), 2, "切回第一台相机时，原宿主层掩码必须无损恢复")
	assert_eq(pcam2.follow_target, null)
	assert_error_code(cam_svc2.bind_camera(cam3), OK)
	assert_eq(pcam_host3.get_host_layers(), 8, "再次切回第二台相机时，其自定义 host_layers=8 必须无损恢复")
	assert_eq(pcam_host3.process_mode, Node.PROCESS_MODE_WHEN_PAUSED)
	assert_eq(pcam_host2.null_deref_hazards, 0)
	assert_eq(pcam_host3.null_deref_hazards, 0)

	# set_host_layers(0) 同步回调释放原宿主或目标宿主、或同步重入 bind_phantom_host 时均安全失败不崩溃不覆盖
	var cb_drv := PhantomCameraDriver.new()
	var h_old := FakePhantomCameraHost.new()
	var h_new := FakePhantomCameraHost.new()
	var h_reenter := FakePhantomCameraHost.new()
	_stage.add_child(h_old)
	_stage.add_child(h_new)
	_stage.add_child(h_reenter)
	assert_error_code(cb_drv.bind_phantom_host(h_old), OK)
	h_old.on_layers_changed_cb = func(v: int) -> void:
		if v == 0:
			h_old.on_layers_changed_cb = Callable()
			cb_drv.bind_phantom_host(h_reenter)
	assert_error_code(cb_drv.bind_phantom_host(h_new), ERR_UNAVAILABLE, "挂起旧宿主回调重入 bind_phantom_host 不得覆盖新绑定的宿主")
	assert_eq(cb_drv.get_phantom_host(), h_reenter)

	var h_free_target := FakePhantomCameraHost.new()
	_stage.add_child(h_free_target)
	h_reenter.on_layers_changed_cb = func(v: int) -> void:
		if v == 0:
			h_reenter.on_layers_changed_cb = Callable()
			h_free_target.free()
	assert_error_code(cb_drv.bind_phantom_host(h_free_target), ERR_UNAVAILABLE, "挂起回调释放目标宿主不得崩溃")
	assert_eq(cb_drv.get_phantom_host(), null)

	var p_old := FakePhantomCamera2D.new()
	var p_new := FakePhantomCamera2D.new()
	_stage.add_child(p_old)
	_stage.add_child(p_new)
	assert_error_code(cb_drv.bind_phantom_camera(p_old), OK)
	p_old.on_noise_cb = func(_x: Transform2D) -> void:
		p_old.on_noise_cb = Callable()
		p_new.free()
	assert_error_code(cb_drv.bind_phantom_camera(p_new), ERR_UNAVAILABLE, "emit_noise 回调释放新 pcam 不得崩溃")
	assert_eq(cb_drv.get_phantom_camera(), null)

	# 5. 目标同步端到端回归：覆盖 Phantom -> Default -> Phantom 换目标、暂失活后恢复、多次改目标、清空目标与双相机复用同一 pcam
	var target_a := Node2D.new()
	var target_b := Node2D.new()
	var target_c := Node2D.new()
	target_a.position = Vector2(20.0, 15.0)
	target_b.position = Vector2(350.0, 220.0)
	target_c.position = Vector2(610.0, 140.0)
	_stage.add_child(target_a)
	_stage.add_child(target_b)
	_stage.add_child(target_c)

	# 5a. 场景 A：同相机切默认、改目标并暂隐藏/层不匹配，再切回并恢复可见与层匹配，等待多帧核验真实 Camera2D 位置
	assert_error_code(cam_svc2.bind_camera(cam2), OK)
	cam_svc2.set_follow_target(target_a, true)
	for _i in range(4):
		await tree.physics_frame
		await tree.process_frame
	assert_eq(cam2.global_position, Vector2(20.0, 15.0))

	assert_error_code(cam_svc2.select_driver(), OK)
	assert_error_code(cam_svc2.bind_camera(cam2), OK)
	cam_svc2.set_follow_target(target_c, false)
	cam_svc2.set_follow_target(target_b, false) # 多次更换目标，最终应以 target_b 为准
	pcam2.visible = false
	pcam2.host_layers = 16 # 同时测试隐藏与层不匹配
	assert_error_code(cam_svc2.select_driver(&"phantom"), OK)
	assert_error_code(cam_svc2.bind_camera(cam2), OK)
	assert_eq(pcam_host2.get_active_pcam(), null)
	assert_eq(pcam_host2.null_deref_hazards, 0, "宿主暂未激活时写入目标不得触发空引用")

	pcam2.visible = true
	pcam2.host_layers = 2
	target_a.position = Vector2(25.0, 18.0)
	target_b.position = Vector2(350.0, 220.0)
	for _i in range(5):
		await tree.physics_frame
		await tree.process_frame
	assert_eq(cam_svc2.get_follow_target(), target_b)
	assert_eq(pcam2.follow_target, target_b, "恢复可见与层匹配后 pcam 必须实际持有最新目标 B")
	assert_eq(pcam_host2.get_active_pcam(), pcam2)
	assert_eq(cam2.global_position, Vector2(350.0, 220.0), "等待多帧后 Camera2D 必须跟随最新目标 B，而非旧目标 A")
	assert_eq(pcam_host2.null_deref_hazards, 0)

	# 5b. 暂失活期间清空目标，恢复后不得重新跟随旧目标
	assert_error_code(cam_svc2.select_driver(), OK)
	assert_error_code(cam_svc2.bind_camera(cam2), OK)
	cam_svc2.set_follow_target(null, false)
	pcam2.visible = false
	assert_error_code(cam_svc2.select_driver(&"phantom"), OK)
	assert_error_code(cam_svc2.bind_camera(cam2), OK)
	pcam2.global_position = Vector2(111.0, 222.0)
	pcam2.visible = true
	target_b.position = Vector2(900.0, 800.0)
	for _i in range(5):
		await tree.physics_frame
		await tree.process_frame
	assert_eq(cam_svc2.get_follow_target(), null)
	assert_eq(pcam2.follow_target, null, "失活期间清空目标后，恢复激活不得复活旧目标")
	assert_eq(cam2.global_position, Vector2(111.0, 222.0), "旧目标移动不得继续影响已清空目标的镜头")
	assert_eq(pcam_host2.null_deref_hazards, 0)

	# 5c. 场景 B：两台原生相机（cam2/pcam_host2 -> cam4/pcam_host4）复用同一个 pcam2，保留旧宿主但不得阻止新宿主更新目标
	var cam4 := Camera2D.new()
	var pcam_host4 := FakePhantomCameraHost.new()
	pcam_host4.host_layers = 2
	pcam_host4.tracked_pcam = pcam2
	_stage.add_child(cam4)
	cam4.add_child(pcam_host4)
	assert_error_code(cam_svc2.select_driver(), OK)
	assert_error_code(pcam_drv2.bind_phantom_host(pcam_host4), OK) # 待机挂起 cam4 宿主
	assert_error_code(cam_svc2.select_driver(&"phantom"), OK)
	assert_error_code(cam_svc2.bind_camera(cam2), OK)
	cam_svc2.set_follow_target(target_a, true)
	for _i in range(4):
		await tree.physics_frame
		await tree.process_frame
	assert_eq(cam2.global_position, Vector2(25.0, 18.0))
	cam_svc2.unbind_camera()
	assert_eq(pcam_host2.get_host_layers(), 0)
	assert_error_code(cam_svc2.bind_camera(cam4), OK)
	assert_eq(pcam_host4.get_active_pcam(), pcam2)
	cam_svc2.set_follow_target(target_c, false)
	target_a.position = Vector2(10.0, 10.0)
	target_c.position = Vector2(640.0, 180.0)
	for _i in range(5):
		await tree.physics_frame
		await tree.process_frame
	assert_eq(cam_svc2.get_follow_target(), target_c)
	assert_eq(pcam2.follow_target, target_c, "旧宿主挂起保留期间，新宿主必须能正常更新复用 pcam 的跟随目标")
	assert_eq(pcam_host2.get_active_pcam(), null)
	assert_eq(pcam_host4.get_active_pcam(), pcam2)
	assert_eq(cam4.global_position, Vector2(640.0, 180.0), "交接至第二台相机后等待多帧必须稳定跟随最新目标 C")
	assert_eq(cam2.global_position, Vector2(25.0, 18.0), "已挂起的旧宿主不得继续覆写第一台相机")
	assert_eq(pcam_host2.null_deref_hazards, 0)
	assert_eq(pcam_host4.null_deref_hazards, 0)

	# 5d. 验证信号所有权边界：仅精确断开失活宿主的上游内部回调（_check_pcam_physics / _noise_emitted_2d），
	#     绝不误删同一宿主节点上游戏作者建立的自定义回调（普通连接与 CONNECT_PERSIST）以及外部观察者监听
	var non_host_observer := Node.new()
	_stage.add_child(non_host_observer)
	var observer_counts := [0, 0]
	var obs_phys_cb := func() -> void:
		observer_counts[0] = int(observer_counts[0]) + 1
	var obs_noise_cb := func(_x: Transform2D) -> void:
		observer_counts[1] = int(observer_counts[1]) + 1
	var node_phys_cb := non_host_observer.set_meta.bind("phys_seen", true)
	pcam2.physics_target_changed.connect(obs_phys_cb)
	pcam2.physics_target_changed.connect(node_phys_cb)
	pcam2.noise_emitted.connect(obs_noise_cb)
	# 在同一宿主节点 pcam_host4 上同时挂载游戏作者的普通连接与持久化（CONNECT_PERSIST）自定义回调
	pcam2.physics_target_changed.connect(pcam_host4.on_game_physics_target)
	pcam2.noise_emitted.connect(pcam_host4.on_game_noise_runtime)
	pcam2.noise_emitted.connect(pcam_host4.on_game_noise_persist, Object.CONNECT_PERSIST)

	var h4_phys_before := pcam_host4.active_physics_events
	var h4_noise_before := pcam_host4.active_noise_events
	cam_svc2.set_follow_target(target_b, false)
	assert_error_code(cam_svc2.trigger_shake(8.0, 0.2), OK)
	cam_svc2.step(0.05)
	assert_true(pcam_host4.active_physics_events > h4_phys_before, "清理陈旧监听时必须保留当前活跃宿主的上游 _check_pcam_physics 连接")
	assert_true(pcam_host4.active_noise_events > h4_noise_before, "清理陈旧监听时必须保留当前活跃宿主的上游 _noise_emitted_2d 连接")
	assert_eq(pcam_host4.custom_physics_events, 1, "宿主上的自定义 physics_target_changed 回调应正常执行")
	assert_eq(pcam_host4.custom_noise_events, 1, "宿主上的普通自定义 noise_emitted 回调应正常执行")
	assert_eq(pcam_host4.custom_persist_noise_events, 1, "宿主上的 CONNECT_PERSIST 自定义 noise_emitted 回调应正常执行")
	assert_true(pcam2.physics_target_changed.is_connected(obs_phys_cb) and int(observer_counts[0]) >= 1, "不得断开非宿主观察者的 physics_target_changed 连接")
	assert_true(pcam2.physics_target_changed.is_connected(node_phys_cb) and bool(non_host_observer.get_meta("phys_seen", false)), "不得断开普通 Node 观察者的信号连接")
	assert_true(pcam2.noise_emitted.is_connected(obs_noise_cb) and int(observer_counts[1]) >= 1, "不得断开非宿主观察者的 noise_emitted 连接")

	# 抖动进行中隐藏 pcam 或解绑宿主：仅断失活宿主的上游内部回调，同一宿主上的自定义回调与非宿主监听必须全程保留
	pcam2.visible = false
	pcam_host4._refresh_active()
	cam_svc2.step(0.05)
	assert_eq(pcam_host4.null_deref_hazards, 0, "抖动中途 pcam 隐藏失活后，step() 不得向失活宿主派发 _noise_emitted_2d")
	pcam2.visible = true
	pcam_host4._refresh_active()
	pcam_drv2.unbind_phantom_host()
	assert_false(pcam2.physics_target_changed.is_connected(pcam_host4._check_pcam_physics), "挂起宿主后应立即清理原活跃 pcam 的上游 _check_pcam_physics 连接")
	assert_false(pcam2.noise_emitted.is_connected(pcam_host4._noise_emitted_2d), "挂起宿主后应立即清理原活跃 pcam 的上游 _noise_emitted_2d 连接")
	assert_true(pcam2.physics_target_changed.is_connected(pcam_host4.on_game_physics_target), "挂起宿主时绝不得误删宿主上游戏作者的自定义 physics_target_changed 连接")
	assert_true(pcam2.noise_emitted.is_connected(pcam_host4.on_game_noise_runtime), "挂起宿主时绝不得误删宿主上游戏作者的普通自定义 noise_emitted 连接")
	assert_true(pcam2.noise_emitted.is_connected(pcam_host4.on_game_noise_persist), "挂起宿主时绝不得误删宿主上游戏作者的 CONNECT_PERSIST 自定义 noise_emitted 连接")
	cam_svc2.step(0.05)
	assert_eq(pcam_host4.null_deref_hazards, 0, "unbind_phantom_host 后继续抖动 step() 不得向已挂起宿主派发 _noise_emitted_2d")
	assert_true(pcam2.physics_target_changed.is_connected(obs_phys_cb))
	assert_true(pcam2.physics_target_changed.is_connected(node_phys_cb))
	assert_true(pcam2.noise_emitted.is_connected(obs_noise_cb))
	cam_svc2.stop_shake()

	# 先隐藏 pcam2 使 host4 的 prev_active == null（不触发 step），再 unbind_phantom_host，仍应精确清理上游内部连接且保留全部自定义连接
	assert_error_code(pcam_drv2.bind_phantom_host(pcam_host4), OK)
	assert_true(pcam2.physics_target_changed.is_connected(pcam_host4._check_pcam_physics))
	pcam2.visible = false
	pcam_host4._refresh_active()
	assert_eq(pcam_host4.get_active_pcam(), null)
	pcam_drv2.unbind_phantom_host()
	assert_false(pcam2.physics_target_changed.is_connected(pcam_host4._check_pcam_physics), "pcam 先失活（prev_active==null）再挂起宿主时，仍须立即清理上游 _check_pcam_physics 连接")
	assert_false(pcam2.noise_emitted.is_connected(pcam_host4._noise_emitted_2d), "pcam 先失活（prev_active==null）再挂起宿主时，仍须立即清理上游 _noise_emitted_2d 连接")
	assert_true(pcam2.physics_target_changed.is_connected(pcam_host4.on_game_physics_target))
	assert_true(pcam2.noise_emitted.is_connected(pcam_host4.on_game_noise_runtime))
	assert_true(pcam2.noise_emitted.is_connected(pcam_host4.on_game_noise_persist))
	pcam2.visible = true

	# 多次重复 Phantom -> Default -> Phantom 切换：自定义回调不丢失、不重复连接，恢复后按精确次数继续触发
	assert_error_code(pcam_drv2.bind_phantom_host(pcam_host4), OK)
	for _cycle in range(2):
		assert_error_code(cam_svc2.select_driver(), OK)
		assert_error_code(cam_svc2.bind_camera(cam4), OK)
		assert_true(pcam2.noise_emitted.is_connected(pcam_host4.on_game_noise_runtime))
		assert_true(pcam2.noise_emitted.is_connected(pcam_host4.on_game_noise_persist))
		assert_error_code(cam_svc2.select_driver(&"phantom"), OK)
		assert_error_code(cam_svc2.bind_camera(cam4), OK)
		for _f in range(2):
			await tree.physics_frame
			await tree.process_frame
	var phys_custom_before := pcam_host4.custom_physics_events
	var noise_rt_before := pcam_host4.custom_noise_events
	var noise_ps_before := pcam_host4.custom_persist_noise_events
	cam_svc2.set_follow_target(target_c, false)
	pcam2.emit_noise(Transform2D(0.0, Vector2(5.0, 0.0)))
	assert_eq(pcam_host4.custom_physics_events, phys_custom_before + 1, "多次切换恢复后，宿主自定义 physics_target_changed 回调应恰好触发 1 次（不丢失、不重复）")
	assert_eq(pcam_host4.custom_noise_events, noise_rt_before + 1, "多次切换恢复后，宿主普通自定义 noise_emitted 回调应恰好触发 1 次")
	assert_eq(pcam_host4.custom_persist_noise_events, noise_ps_before + 1, "多次切换恢复后，宿主 CONNECT_PERSIST 自定义 noise_emitted 回调应恰好触发 1 次")
	assert_eq(pcam_host4.null_deref_hazards, 0)

	pcam2.physics_target_changed.disconnect(pcam_host4.on_game_physics_target)
	pcam2.noise_emitted.disconnect(pcam_host4.on_game_noise_runtime)
	pcam2.noise_emitted.disconnect(pcam_host4.on_game_noise_persist)
	pcam2.physics_target_changed.disconnect(obs_phys_cb)
	pcam2.physics_target_changed.disconnect(node_phys_cb)
	pcam2.noise_emitted.disconnect(obs_noise_cb)

	# R3: bind_phantom_host 挂起旧宿主回调触发 on_camera_bound(含子宿主) 不得覆写新采纳的子宿主；
	#     待机态 bind_phantom_host 回调重入或释放目标宿主必须返回 ERR_UNAVAILABLE
	var adopt_drv := PhantomCameraDriver.new()
	var adopt_cam := Camera2D.new()
	var adopt_child_host := FakePhantomCameraHost.new()
	var adopt_old := FakePhantomCameraHost.new()
	var adopt_new := FakePhantomCameraHost.new()
	_stage.add_child(adopt_cam)
	adopt_cam.add_child(adopt_child_host)
	_stage.add_child(adopt_old)
	_stage.add_child(adopt_new)
	assert_error_code(adopt_drv.bind_phantom_host(adopt_old), OK)
	adopt_old.on_layers_changed_cb = func(v: int) -> void:
		if v == 0:
			adopt_old.on_layers_changed_cb = Callable()
			adopt_drv.on_camera_bound(adopt_cam)
	assert_error_code(adopt_drv.bind_phantom_host(adopt_new), ERR_UNAVAILABLE, "挂起旧宿主回调采纳新相机子宿主后不得被外层覆写")
	assert_eq(adopt_drv.get_phantom_host(), adopt_child_host)

	var sb_drv := PhantomCameraDriver.new()
	var sb_host := FakePhantomCameraHost.new()
	var sb_reenter := FakePhantomCameraHost.new()
	_stage.add_child(sb_host)
	_stage.add_child(sb_reenter)
	sb_host.on_layers_changed_cb = func(v: int) -> void:
		if v == 0:
			sb_host.on_layers_changed_cb = Callable()
			sb_drv.bind_phantom_host(sb_reenter)
	assert_error_code(sb_drv.bind_phantom_host(sb_host), ERR_UNAVAILABLE, "待机态 bind_phantom_host 回调重入必须返回 ERR_UNAVAILABLE 且不覆写重入宿主")
	assert_eq(sb_drv.get_phantom_host(), sb_reenter)


func test_single_engine_host_combines_camera_and_dialogue_adapters_independently() -> void:
	# 验证单个 EngineHost 一次性整批锁定双扩展点清单，两项服务独立切换互不干扰
	var base_defs := {
		"dialogues": {
			"base:guard": {
				"id": "base:guard",
				"nodes": {
					"start": {"speaker": "原生守卫", "text": "默认声明式对话", "next": "END"},
				},
			},
		},
	}
	var pack_res := PackLoader.new().load_packs("0.1.0", base_defs)
	assert_true(pack_res.ok)
	var world := WorldState.new()
	var catalog := ActionCatalog.new()
	assert_error_code(catalog.register_builtin_actions(), OK)
	var focus := FocusStackService.new()
	var cam_svc := CameraService.new()
	var dlg_svc := DialogueService.new()
	var cam := Camera2D.new()
	var pcam := FakePhantomCamera2D.new()
	_stage.add_child(focus)
	_stage.add_child(cam_svc)
	_stage.add_child(dlg_svc)
	_stage.add_child(cam)
	_stage.add_child(pcam)

	var pcam_drv := PhantomCameraDriver.new()
	var cam_choices := ImplementationSet.new(DefaultCameraDriver.new())
	assert_error_code(cam_choices.add(&"phantom", pcam_drv), OK)

	var fake_res := FakeDialogueResource.new()
	fake_res.cues = {"start": "1"}
	fake_res.lines = {"1": {}, "2": {}, "3": {}}
	var fake_mgr := FakeDialogueManager.new()
	var gdm_drv := DialogueManagerDriver.new()
	assert_error_code(gdm_drv.set_dialogue_manager(fake_mgr), OK)
	assert_error_code(gdm_drv.register_resource("base:guard", fake_res), OK)
	var dlg_choices := ImplementationSet.new(DeclarativeDialogueDriver.new(pack_res.registry))
	assert_error_code(dlg_choices.add(&"dialogue_manager", gdm_drv), OK)

	# 单一 EngineHost 一次性锁定两份清单；重复启动返回 ERR_ALREADY_IN_USE
	assert_error_code(_host.start([cam_choices, dlg_choices]), OK)
	assert_error_code(_host.start([dlg_choices]), ERR_ALREADY_IN_USE)

	assert_error_code(cam_svc.bind_driver_set(cam_choices, &"phantom"), OK)
	assert_error_code(cam_svc.bind_camera(cam), OK)
	assert_error_code(pcam_drv.bind_phantom_camera(pcam), OK)
	assert_error_code(dlg_svc.configure(pack_res.registry, world, catalog, null, focus), OK)
	assert_error_code(dlg_svc.bind_driver_set(dlg_choices, &"dialogue_manager"), OK)

	# 相机切回默认，对话仍保持第三方适配器工作；随后对话再切回默认互不干扰
	assert_error_code(cam_svc.select_driver(), OK)
	assert_error_code(dlg_svc.start_dialogue("base:guard", "start"), OK)
	assert_eq(dlg_svc.get_current_line().speaker, "旅人")
	assert_error_code(dlg_svc.advance(2), OK)

	assert_error_code(dlg_svc.select_driver(&"missing"), ERR_DOES_NOT_EXIST)
	assert_eq(dlg_svc.get_active_driver(), gdm_drv)
	assert_error_code(dlg_svc.select_driver(), OK)
	assert_error_code(dlg_svc.start_dialogue("base:guard", "start"), OK)
	assert_eq(dlg_svc.get_current_line().speaker, "原生守卫")
	assert_error_code(dlg_svc.advance(), OK)


func test_dialogue_manager_adapter_staging_fail_closed_async_guard_and_fallback() -> void:
	# 1. 未安装第三方插件时检测返回 false；缺失 manager / resource / cue 均清晰失败
	assert_false(DialogueManagerDriver.is_plugin_available())
	var gdm_drv := DialogueManagerDriver.new()
	assert_error_code(gdm_drv.set_dialogue_manager(RefCounted.new()), ERR_INVALID_PARAMETER)
	assert_error_code(gdm_drv.register_resource("", FakeDialogueResource.new()), ERR_INVALID_PARAMETER)
	assert_error_code(gdm_drv.register_resource("empty", FakeDialogueResource.new()), ERR_INVALID_PARAMETER)

	var fake_res := FakeDialogueResource.new()
	fake_res.cues = {
		"start": "1",
		"async_cue": "async_cue",
		"malformed_cue": "malformed_cue",
		"snippet": "snippet_sub",
		"bad_at_next": "bad_at_next",
		"force_end_bang": "force_end_bang",
		"snippet_force_end": "snippet_force_end",
	}
	fake_res.lines = {
		"1": {},
		"2": {},
		"3": {},
		"async_cue": {},
		"malformed_cue": {},
		"snippet_sub": {},
		"snippet_done": {},
		"bad_at_next": {},
		"force_end_bang": {},
		"snippet_force_end": {},
	}
	assert_error_code(gdm_drv.register_resource("base:traveler", fake_res), OK)
	assert_true(gdm_drv.has_resource("base:traveler"))

	# 2. 准备 L1 领域状态、白名单动作、任务状态机与焦点服务，通过 ImplementationSet 装配进 DialogueService
	var base_defs := {
		"quests": {
			"base:gate": {
				"id": "base:gate",
				"initial_stage": "locked",
				"stages": ["locked", "permitted"],
				"rules": [
					{
						"id": "open_permit",
						"event": "permit_granted",
						"from_stage": "locked",
						"to_stage": "permitted",
						"condition": {},
						"actions": [],
					},
				],
			},
		},
		"dialogues": {
			"base:fallback": {
				"id": "base:fallback",
				"nodes": {
					"start": {"speaker": "系统", "text": "默认声明式驱动正常工作", "next": "END"},
				},
			},
		},
	}
	var pack_res := PackLoader.new().load_packs("0.1.0", base_defs)
	assert_true(pack_res.ok)
	var world := WorldState.new()
	var catalog := ActionCatalog.new()
	assert_error_code(catalog.register_builtin_actions(), OK)
	var quests := QuestRunner.new(world, catalog)
	assert_error_code(quests.load_from_registry(pack_res.registry), OK)
	var focus := FocusStackService.new()
	var dlg := DialogueService.new()
	_stage.add_child(focus)
	_stage.add_child(dlg)
	assert_error_code(dlg.configure(pack_res.registry, world, catalog, quests, focus), OK)

	var decl_drv := DeclarativeDialogueDriver.new(pack_res.registry)
	var dlg_choices := ImplementationSet.new(decl_drv)
	assert_error_code(dlg_choices.add(&"dialogue_manager", gdm_drv), OK)
	assert_error_code(_host.start([dlg_choices]), OK)
	assert_error_code(dlg.bind_driver_set(dlg_choices, &"dialogue_manager"), OK)

	# 未注入/未启用 DialogueManager 时返回 ERR_UNCONFIGURED
	assert_error_code(dlg.start_dialogue("base:traveler", "start"), ERR_UNCONFIGURED)

	# 注入受控替身管理器，测试缺失资源、缺失/畸形 cue 与非法入口结束标记的前置拦截
	var fake_mgr := FakeDialogueManager.new()
	assert_error_code(gdm_drv.set_dialogue_manager(fake_mgr), OK)
	assert_error_code(dlg.start_dialogue("base:unknown", "start"), ERR_DOES_NOT_EXIST)
	assert_error_code(dlg.start_dialogue("base:traveler", "missing_cue"), ERR_DOES_NOT_EXIST)
	assert_error_code(dlg.start_dialogue("base:traveler", "bad@"), ERR_DOES_NOT_EXIST, "畸形空键 bad@ 不可绕过前置校验")
	assert_error_code(dlg.start_dialogue("base:traveler", "@"), ERR_DOES_NOT_EXIST)
	assert_error_code(dlg.start_dialogue("base:traveler", "END"), ERR_DOES_NOT_EXIST, "入口 cue 不得将 END 当作合法瞬时会话放行")
	assert_error_code(dlg.start_dialogue("base:traveler", "@end"), ERR_DOES_NOT_EXIST)
	assert_error_code(dlg.start_dialogue("base:traveler", "end!"), ERR_DOES_NOT_EXIST)
	assert_error_code(dlg.start_dialogue("base:traveler", "@end!"), ERR_DOES_NOT_EXIST)
	assert_error_code(dlg.start_dialogue("base:traveler", "END|"), ERR_DOES_NOT_EXIST)
	assert_error_code(dlg.start_dialogue("base:traveler", "END|snippet_done"), ERR_DOES_NOT_EXIST)
	assert_error_code(dlg.start_dialogue("base:traveler", "end!|snippet_done"), ERR_DOES_NOT_EXIST)
	var existing_res := "res://project.godot"
	assert_error_code(dlg.start_dialogue("base:traveler", "%s@end" % existing_res), ERR_DOES_NOT_EXIST, "入口 cue 禁止借真实资源前缀绕过结束标记拦截")
	assert_error_code(dlg.start_dialogue("base:traveler", "%s@end!" % existing_res), ERR_DOES_NOT_EXIST)
	assert_error_code(dlg.start_dialogue("base:traveler", "%s@missing_cue" % existing_res), ERR_DOES_NOT_EXIST)
	assert_error_code(dlg.start_dialogue("base:traveler", "%s@start" % existing_res), ERR_DOES_NOT_EXIST, "入口 cue 禁止跨资源 @ 前缀注入")

	# 3. 条件未满足：选项 0 禁用，隐藏密语被 #hide_if_disabled 过滤，选禁用项返回 ERR_UNAUTHORIZED
	assert_error_code(dlg.start_dialogue("base:traveler", "start"), OK)
	assert_eq(focus.get_active_context(), &"dialogue")
	assert_error_code(gdm_drv.register_resource("base:other", fake_res), ERR_BUSY, "会话进行中禁止修改资源表")
	var line1 := dlg.get_current_line()
	assert_eq(line1.speaker, "旅人")
	assert_eq(line1.tags, PackedStringArray(["npc", "trade"]))
	assert_eq(line1.choices.size(), 3, "带 #hide_if_disabled 标签且未满足条件的选项必须隐藏")
	assert_eq(int(line1.choices[0]["index"]), 0, "可见选项须补齐连续 index 契约键")
	assert_eq(int(line1.choices[1]["index"]), 1)
	assert_eq(int(line1.choices[2]["index"]), 2)
	assert_false("dirty" in fake_mgr.captured_bridge, "内部状态键不得以无下划线 dirty 暴露冲突")
	assert_false("last_error" in fake_mgr.captured_bridge)
	assert_false(fake_mgr.captured_bridge.has_method("seal"))
	assert_false(bool(line1.choices[0]["enabled"]))
	assert_error_code(dlg.advance(0), ERR_UNAUTHORIZED)

	# 4. 动作失败整步回滚：选项 1 先加 50 金币再调未登记动作，权威 WorldState 必须零半提交且留在当前行
	assert_error_code(dlg.advance(1), ERR_DOES_NOT_EXIST)
	assert_eq(world.get_item_count("base:gold"), 0, "白名单动作失败必须整步丢弃 staging，不得半提交金币")
	assert_true(dlg.is_active())
	assert_eq(dlg.get_current_line().text, "要交换通行证吗？")
	assert_error_code(dlg.advance(2), OK)
	assert_false(dlg.is_active())
	assert_eq(focus.get_active_context(), &"gameplay")

	# 5. 异步挂起与畸形返回值 Fail-Closed：拒绝返回 ERR_UNAVAILABLE、丢弃 staging 且封存 bridge 防延迟泄漏
	fake_mgr.force_async_on_key = "async_cue"
	assert_error_code(dlg.start_dialogue("base:traveler", "async_cue"), ERR_UNAVAILABLE)
	assert_eq(world.get_item_count("base:gold"), 0, "异步挂起前的暂存写入必须被丢弃")
	assert_false(dlg.is_active())
	fake_mgr.resume_async.emit()
	assert_false(world.has_flag("late_async_leak"), "滞后恢复的异步协程不得经已封存 bridge 写入状态")
	fake_mgr.force_async_on_key = ""

	fake_mgr.force_malformed_on_key = "malformed_cue"
	assert_error_code(dlg.start_dialogue("base:traveler", "malformed_cue"), ERR_UNAVAILABLE)
	fake_mgr.force_malformed_on_key = ""

	# 6. 条件满足后交易提交 + ADR-0007 提交分界线（提交后表现层离树仍返回 OK、只扣一次、归还焦点）
	assert_error_code(world.add_item("base:gold", 15), OK)
	var disp := quests.dispatch_event("permit_granted")
	assert_true(bool(disp["ok"]))
	assert_error_code(dlg.start_dialogue("base:traveler", "start"), OK)
	assert_true(bool(dlg.get_current_line().choices[0]["enabled"]))
	world.inventory_changed.connect(
		func(item_id: String, _cnt: int) -> void:
			if item_id == "base:gold" and dlg.get_parent() == _stage:
				_stage.remove_child(dlg),
		CONNECT_ONE_SHOT
	)
	assert_error_code(dlg.advance(0), OK, "适配器推进提交成功后表现层离树仍须返回 OK")
	assert_eq(world.get_item_count("base:gold"), 5)
	assert_eq(world.get_flag("traded"), true)
	assert_false(dlg.is_active())
	assert_false(gdm_drv.is_session_active(), "提交后离树必须同步取消适配器会话")
	assert_eq(focus.get_active_context(), &"gameplay")
	_stage.add_child(dlg)

	# 6b. 无 @ 片段调用栈返回（"END|snippet_done"）、畸形 next_id "bad@" 拒吞错与 _fetch_line 同步重入/取消守卫
	assert_error_code(dlg.start_dialogue("base:traveler", "snippet"), OK)
	assert_eq(dlg.get_current_line().text, "子片段内容")
	assert_error_code(dlg.advance(), OK, "无 @ 的 END|return_id 子片段返回栈应被放行并正常弹栈推进")
	assert_eq(dlg.get_current_line().text, "回到主对话")
	assert_error_code(dlg.advance(), OK)
	assert_false(dlg.is_active())

	assert_error_code(dlg.start_dialogue("base:traveler", "bad_at_next"), OK)
	assert_error_code(dlg.advance(), ERR_DOES_NOT_EXIST, "畸形 next_id 'bad@' 不得被误判为正常结束")
	assert_true(dlg.is_active())
	dlg.cancel_dialogue()

	# R3: godot-dialogue-manager v4 小写结束常量 @end! 与子片段强制终止 end!|return_id 均正常结束会话并归还焦点
	assert_error_code(dlg.start_dialogue("base:traveler", "force_end_bang"), OK)
	assert_error_code(dlg.advance(), OK, "小写 @end! 强制终止标记必须正常结束会话")
	assert_false(dlg.is_active())
	assert_eq(focus.get_active_context(), &"gameplay")

	assert_error_code(dlg.start_dialogue("base:traveler", "snippet_force_end"), OK)
	assert_error_code(dlg.advance(), OK, "子片段内 end!|return_id 必须终结整段会话且不弹栈复活")
	assert_false(dlg.is_active())
	assert_eq(focus.get_active_context(), &"gameplay")

	var reenter_reg_err := [OK]
	var reenter_start_err := [OK]
	fake_mgr.on_fetch_cb = func(_k: String, _b: Object) -> void:
		reenter_reg_err[0] = gdm_drv.register_resource("base:reenter", fake_res)
		reenter_start_err[0] = gdm_drv.start_session("base:traveler", "start", null)["error"]
	assert_error_code(dlg.start_dialogue("base:traveler", "start"), OK)
	assert_error_code(reenter_reg_err[0] as Error, ERR_BUSY, "_fetch_line 期间必须阻止同步改写资源表")
	assert_error_code(reenter_start_err[0] as Error, ERR_BUSY, "_fetch_line 期间必须阻止同步重入 start_session")
	fake_mgr.on_fetch_cb = func(_k: String, _b: Object) -> void:
		gdm_drv.cancel_session()
	assert_error_code(dlg.advance(1), ERR_UNAVAILABLE)
	assert_eq(gdm_drv.get_current_line(), null, "推进期间被同步取消后不得残留幽灵行")
	fake_mgr.on_fetch_cb = Callable()
	dlg.cancel_dialogue()

	# 7. 同清单内切回内置 DeclarativeDialogueDriver（模拟移除第三方插件后的完整默认路径）
	assert_error_code(dlg.select_driver(), OK)
	assert_eq(dlg.get_active_driver(), decl_drv)
	assert_error_code(dlg.start_dialogue("base:fallback", "start"), OK)
	assert_eq(dlg.get_current_line().text, "默认声明式驱动正常工作")
	assert_error_code(dlg.advance(), OK)
	assert_false(dlg.is_active())
