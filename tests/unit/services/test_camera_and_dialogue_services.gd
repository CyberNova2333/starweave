# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## L2 原生相机服务与对话会话服务（装配截止、一次性候选清单、清单内切换、领域提交分界线与焦点协调）最小场景测试。

class StubCameraDriver:
	extends RefCounted

	var bound_cam: Camera2D = null
	var unbound_count: int = 0
	var last_snap: Vector2 = Vector2.ZERO
	var stepped_total: float = 0.0
	var last_target: Variant = null
	var on_unbound_cb: Callable = Callable()
	var on_bounds_cb: Callable = Callable()
	var on_step_cb: Callable = Callable()

	func on_camera_bound(cam: Camera2D) -> void:
		bound_cam = cam

	func on_camera_unbound() -> void:
		unbound_count += 1
		bound_cam = null
		if on_unbound_cb.is_valid():
			on_unbound_cb.call()

	func on_bounds_changed(b: Rect2i) -> void:
		if on_bounds_cb.is_valid():
			on_bounds_cb.call(b)

	func on_target_changed(tgt: Node2D, _snap: bool) -> void:
		last_target = tgt

	func snap_to(pos: Vector2) -> void:
		last_snap = pos

	func step(delta: float) -> void:
		stepped_total += delta
		if on_step_cb.is_valid():
			on_step_cb.call(delta)


class StubDialogueDriver:
	extends RefCounted

	var cancel_count: int = 0
	var mode: String = "normal"
	var service_ref: DialogueService = null
	var last_quest_stages_read_only: bool = false

	func start_session(
		dlg_id: String,
		cue: String,
		staging: WorldState,
		catalog: ActionCatalog,
		quest_stages: Dictionary
	) -> Dictionary:
		last_quest_stages_read_only = quest_stages.is_read_only()
		if mode == "zero_err":
			return {"ok": false, "error": 0}
		if mode == "str_err":
			return {"ok": false, "error": "boom"}
		if mode == "null_err":
			return {"ok": false, "error": null}
		if mode == "bad_line":
			return {"ok": true, "line": null}
		if mode == "bad_line_exit_tree":
			if service_ref != null and service_ref.get_parent() != null:
				service_ref.get_parent().remove_child(service_ref)
			return {"ok": true, "ended": false, "line": null}
		if mode == "mutating_fail":
			# 外部驱动改动了 staging 但最终返回失败，权威 WorldState 必须零半提交
			if staging != null and catalog != null:
				catalog.execute("add_item", {"item": "base:gold", "count": 77}, staging)
			return {"ok": false, "error": ERR_CANT_OPEN}
		if mode == "mutating_ok":
			var dirty := false
			if staging != null and catalog != null:
				var err := catalog.execute("add_item", {"item": "base:gold", "count": 10}, staging)
				if err != OK:
					return {"ok": false, "error": err}
				dirty = true
			var mline := DialogueLineView.new()
			mline.line_id = cue
			mline.speaker = "Adapter"
			mline.text = "%s:%s" % [dlg_id, cue]
			return {"ok": true, "ended": false, "dirty": dirty, "line": mline}
		var line := DialogueLineView.new()
		line.line_id = cue
		line.speaker = "Adapter"
		line.text = "%s:%s" % [dlg_id, cue]
		return {"ok": true, "ended": false, "dirty": false, "line": line}

	func advance_session(
		_choice: int,
		staging: WorldState,
		catalog: ActionCatalog,
		quest_stages: Dictionary
	) -> Dictionary:
		last_quest_stages_read_only = quest_stages.is_read_only()
		if mode == "advance_fail":
			if staging != null and catalog != null:
				catalog.execute("add_item", {"item": "base:gold", "count": 88}, staging)
			return {"ok": false, "error": ERR_INVALID_DATA}
		if mode == "advance_exit_before_commit":
			if staging != null and catalog != null:
				catalog.execute("add_item", {"item": "base:gold", "count": 66}, staging)
			if service_ref != null and service_ref.get_parent() != null:
				service_ref.get_parent().remove_child(service_ref)
			var line_pre := DialogueLineView.new()
			line_pre.line_id = "next"
			line_pre.text = "不应提交"
			return {"ok": true, "ended": false, "dirty": true, "line": line_pre}
		if mode == "advance_mutating_ok":
			var dirty := false
			if staging != null and catalog != null:
				var err := catalog.execute("add_item", {"item": "base:gold", "count": 15}, staging)
				if err != OK:
					return {"ok": false, "error": err}
				dirty = true
			var next_line := DialogueLineView.new()
			next_line.line_id = "next"
			next_line.speaker = "Adapter"
			next_line.text = "推进后下一行"
			return {"ok": true, "ended": false, "dirty": dirty, "line": next_line}
		if mode == "advance_bad_line":
			return {"ok": true, "ended": false, "dirty": false, "line": null}
		return {"ok": true, "ended": true, "dirty": false, "line": null}

	func cancel_session() -> void:
		cancel_count += 1
		if service_ref != null:
			# 企图在 cancel_session 中同步重入 cancel_dialogue，不得导致栈溢出
			service_ref.cancel_dialogue()


class IncompleteDialogueDriver:
	extends RefCounted

	var cancel_count: int = 0

	func start_session(dlg_id: String, cue: String, _s: WorldState, _c: ActionCatalog, _q: Dictionary) -> Dictionary:
		var line := DialogueLineView.new()
		line.line_id = cue
		line.text = dlg_id
		return {"ok": true, "ended": false, "dirty": false, "line": line}

	func cancel_session() -> void:
		cancel_count += 1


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


func test_default_camera_standalone_and_assembly_cutoff() -> void:
	var cam := Camera2D.new()
	var player := Node2D.new()
	player.position = Vector2(300.0, 200.0)
	var cam_svc := CameraService.new()
	_stage.add_child(cam)
	_stage.add_child(player)
	_stage.add_child(cam_svc)

	# 1. 无外部候选清单时，内置 DefaultCameraDriver 直接可用
	assert_true(cam_svc.get_active_driver() is DefaultCameraDriver)
	assert_error_code(cam_svc.select_driver(&"missing"), ERR_DOES_NOT_EXIST)
	assert_error_code(cam_svc.bind_camera(cam), OK)
	assert_error_code(cam_svc.set_bounds(Rect2i(0, 0, 200, 150)), OK)
	cam_svc.set_follow_target(player, true)
	assert_eq(cam.global_position, Vector2(200.0, 150.0), "相机位置应受矩形边界约束")
	assert_eq(cam.limit_right, 200)
	assert_eq(cam.limit_bottom, 150)

	assert_error_code(cam_svc.trigger_shake(8.0, 0.2), OK)
	assert_true(cam_svc.is_shaking())
	cam_svc.step(0.05)
	assert_ne(cam.offset, Vector2.ZERO)
	cam_svc.step(0.20)
	assert_false(cam_svc.is_shaking())
	assert_eq(cam.offset, Vector2.ZERO)

	# 2. 投入正式使用后候选范围即固定：尝试首次 bind_driver_set 必须返回 ERR_ALREADY_IN_USE 且保留原相机
	var late_set := ImplementationSet.new(DefaultCameraDriver.new())
	assert_error_code(late_set.add(&"late", StubCameraDriver.new()), OK)
	assert_error_code(_host.start([late_set]), OK)
	assert_error_code(cam_svc.bind_driver_set(late_set, &"late"), ERR_ALREADY_IN_USE, "投入默认使用后不得再引入新候选清单")
	assert_true(cam_svc.get_active_driver() is DefaultCameraDriver)
	assert_eq(cam_svc.get_bound_camera(), cam)

	# 3. 解绑相机或离树重挂均不重新开放候选清单装配
	cam_svc.unbind_camera()
	_stage.remove_child(cam_svc)
	_stage.add_child(cam_svc)
	assert_error_code(cam_svc.bind_driver_set(late_set), ERR_ALREADY_IN_USE, "解绑相机或离树重挂后仍不得改变候选范围")

	# 4. 独立新服务实例与静态预配/空闲 step 不提前锁死：允许在入口启动后正常装配
	var fresh_svc := CameraService.new()
	_stage.add_child(fresh_svc)
	assert_error_code(fresh_svc.set_zoom(Vector2(2.0, 2.0)), OK)
	assert_error_code(fresh_svc.set_bounds(Rect2i(0, 0, 120, 80)), OK)
	fresh_svc.step(0.016)
	assert_error_code(fresh_svc.bind_driver_set(late_set, &"late"), OK, "预配静态参数与空闲帧不应阻塞装配期绑定")
	assert_error_code(fresh_svc.bind_camera(cam), OK)
	assert_eq(cam.zoom, Vector2(2.0, 2.0))


func test_camera_driver_set_assembly_switching_and_guards() -> void:
	var cam := Camera2D.new()
	var player := Node2D.new()
	player.position = Vector2(300.0, 200.0)
	var cam_svc := CameraService.new()
	_stage.add_child(cam)
	_stage.add_child(player)
	_stage.add_child(cam_svc)

	# 1. 未锁定清单无法用于驱动装配且不会锁死服务；锁定后装配成功
	var default_driver := DefaultCameraDriver.new()
	var custom_driver := StubCameraDriver.new()
	var driver_set := ImplementationSet.new(default_driver)
	assert_error_code(driver_set.add(&"phantom", custom_driver), OK)
	assert_error_code(cam_svc.bind_driver_set(driver_set, &"phantom"), ERR_DOES_NOT_EXIST, "未锁定的候选清单必须被拒绝")
	assert_error_code(_host.start([driver_set]), OK)

	assert_error_code(cam_svc.bind_driver_set(driver_set, &"phantom"), OK)
	assert_eq(cam_svc.get_active_driver(), custom_driver)
	assert_error_code(cam_svc.set_bounds(Rect2i(0, 0, 200, 150)), OK)
	assert_error_code(cam_svc.bind_camera(cam), OK)
	assert_eq(custom_driver.bound_cam, cam)
	cam_svc.snap_to(Vector2(50.0, 60.0))
	assert_eq(custom_driver.last_snap, Vector2(50.0, 60.0))
	cam_svc.step(0.1)
	assert_true(absf(custom_driver.stepped_total - 0.1) < 0.001)

	# 2. 禁止重复绑定另一份候选清单：返回 ERR_ALREADY_IN_USE 且保留原驱动与相机绑定
	var other_host := EngineHost.new()
	_stage.add_child(other_host)
	var other_set := ImplementationSet.new(DefaultCameraDriver.new())
	assert_error_code(other_set.add(&"other", StubCameraDriver.new()), OK)
	assert_error_code(other_host.start([other_set]), OK)
	assert_error_code(cam_svc.bind_driver_set(other_set, &"other"), ERR_ALREADY_IN_USE)
	assert_eq(cam_svc.get_active_driver(), custom_driver)
	assert_eq(cam_svc.get_bound_camera(), cam)

	# 3. 同清单内允许合法切换，点名不存在保持原驱动与绑定；切回默认驱动前清空目标须防幽灵跟随
	assert_error_code(cam_svc.select_driver(&"not_registered"), ERR_DOES_NOT_EXIST)
	assert_eq(cam_svc.get_active_driver(), custom_driver)
	assert_eq(cam_svc.get_bound_camera(), cam)

	assert_error_code(cam_svc.select_driver(), OK, "空名应在当前清单内切回默认 DefaultCameraDriver")
	assert_eq(cam_svc.get_active_driver(), default_driver)
	assert_eq(custom_driver.unbound_count, 1)
	assert_error_code(cam_svc.bind_camera(cam), OK)
	cam_svc.snap_to(Vector2(500.0, 500.0))
	assert_eq(cam.global_position, Vector2(200.0, 150.0))

	cam_svc.set_follow_target(player, false)
	assert_error_code(cam_svc.select_driver(&"phantom"), OK)
	cam_svc.set_follow_target(null, false)
	assert_error_code(cam_svc.select_driver(), OK)
	var cam2 := Camera2D.new()
	cam2.position = Vector2(10.0, 15.0)
	_stage.add_child(cam2)
	assert_error_code(cam_svc.bind_camera(cam2), OK)
	cam_svc.step(0.1)
	assert_eq(cam2.global_position, Vector2(10.0, 15.0), "目标已清空后切回旧驱动不得继续幽灵跟随")

	# 4. 32 位边界溢出、NaN 目标、抖动叠加与释放/回调防重入保护
	var guard_svc := CameraService.new()
	var guard_cam := Camera2D.new()
	var target := Node2D.new()
	_stage.add_child(guard_svc)
	_stage.add_child(guard_cam)
	_stage.add_child(target)
	var stub := StubCameraDriver.new()
	var guard_host := EngineHost.new()
	_stage.add_child(guard_host)
	var guard_set := ImplementationSet.new(DefaultCameraDriver.new())
	assert_error_code(guard_set.add(&"stub", stub), OK)
	assert_error_code(guard_host.start([guard_set]), OK)
	assert_error_code(guard_svc.bind_driver_set(guard_set), OK)
	assert_error_code(guard_svc.bind_camera(guard_cam), OK)

	assert_error_code(guard_svc.set_bounds(Rect2i(1500000000, 0, 1500000000, 100)), ERR_INVALID_PARAMETER)
	assert_false(guard_svc.has_bounds())

	guard_cam.global_position = Vector2(10.0, 20.0)
	target.position = Vector2(NAN, 50.0)
	guard_svc.set_follow_target(target, false)
	guard_svc.step(0.05)
	assert_true(guard_cam.global_position.is_finite())

	assert_error_code(guard_svc.trigger_shake(2.0, 5.0), OK)
	guard_svc.step(4.9)
	assert_error_code(guard_svc.trigger_shake(20.0, 0.2), OK)
	guard_svc.step(0.02)
	assert_true(guard_cam.offset.length() > 5.0, "叠加短强抖动不应被旧长抖动压扁振幅")

	# 切到外部替身驱动验证目标释放、相机释放清理、回调防重入与同相机重绑失效清理
	assert_error_code(guard_svc.select_driver(&"stub"), OK)
	assert_eq(guard_cam.offset, Vector2.ZERO)
	assert_error_code(guard_svc.bind_camera(guard_cam), OK)
	assert_error_code(guard_svc.trigger_shake(4.0, 0.1), OK)
	guard_svc.step(0.15)
	assert_false(guard_svc.is_shaking())

	var doomed := Node2D.new()
	_stage.add_child(doomed)
	guard_svc.set_follow_target(doomed, false)
	assert_eq(stub.last_target, doomed)
	doomed.free()
	assert_eq(guard_svc.get_follow_target(), null)
	guard_svc.set_follow_target(null, false)
	assert_eq(stub.last_target, null)
	guard_svc.unbind_camera()
	assert_eq(stub.unbound_count, 1)

	var cam_temp := Camera2D.new()
	var cam_next := Camera2D.new()
	_stage.add_child(cam_temp)
	_stage.add_child(cam_next)
	assert_error_code(guard_svc.bind_camera(cam_temp), OK)
	assert_error_code(guard_svc.trigger_shake(10.0, 0.2), OK)
	cam_temp.free()
	assert_error_code(guard_svc.bind_camera(cam_next), OK)
	assert_false(guard_svc.is_shaking())
	assert_eq(stub.unbound_count, 2)

	var cam_other := Camera2D.new()
	_stage.add_child(cam_other)
	var reenter_bind_err := [OK]
	var reenter_select_err := [OK]
	stub.on_unbound_cb = func() -> void:
		reenter_bind_err[0] = guard_svc.bind_camera(cam_other)
		reenter_select_err[0] = guard_svc.select_driver()
	assert_error_code(guard_svc.bind_camera(cam_other), OK)
	assert_error_code(reenter_bind_err[0] as Error, ERR_BUSY)
	assert_error_code(reenter_select_err[0] as Error, ERR_BUSY)
	assert_eq(guard_svc.get_bound_camera(), cam_other)
	stub.on_unbound_cb = Callable()

	var bounds_log: Array[Rect2i] = []
	guard_svc.bounds_changed.connect(func(r: Rect2i) -> void: bounds_log.append(r))
	var redirected := [false]
	stub.on_bounds_cb = func(_b: Rect2i) -> void:
		if not bool(redirected[0]):
			redirected[0] = true
			guard_svc.set_bounds(Rect2i(0, 0, 50, 50))
	assert_error_code(guard_svc.set_bounds(Rect2i(0, 0, 400, 300)), OK)
	assert_eq(bounds_log, [Rect2i(0, 0, 50, 50)])
	stub.on_bounds_cb = Callable()

	guard_svc.stop_shake()
	var triggered_in_step := [false]
	stub.on_step_cb = func(_d: float) -> void:
		if not bool(triggered_in_step[0]):
			triggered_in_step[0] = true
			guard_svc.trigger_shake(12.0, 0.1)
	guard_svc.step(0.1)
	assert_true(guard_svc.is_shaking())
	stub.on_step_cb = Callable()

	var cam_self_free := Camera2D.new()
	_stage.add_child(cam_self_free)
	assert_error_code(guard_svc.bind_camera(cam_self_free), OK)
	assert_error_code(guard_svc.set_bounds(Rect2i(0, 0, 100, 100)), OK)
	assert_error_code(guard_svc.trigger_shake(8.0, 0.5), OK)
	var unbind_before := stub.unbound_count
	stub.on_bounds_cb = func(_b: Rect2i) -> void:
		if is_instance_valid(cam_self_free):
			cam_self_free.free()
	assert_error_code(guard_svc.bind_camera(cam_self_free), ERR_UNAVAILABLE)
	assert_false(guard_svc.is_shaking())
	assert_eq(stub.unbound_count, unbind_before + 1)
	stub.on_bounds_cb = Callable()


func test_default_dialogue_standalone_commit_boundary_and_assembly_cutoff() -> void:
	var pack_res := _load_dialogue_fixture()
	assert_true(pack_res.ok)
	var world := WorldState.new()
	var catalog := ActionCatalog.new()
	assert_error_code(catalog.register_builtin_actions(), OK)
	var focus := FocusStackService.new()
	var dlg := DialogueService.new()
	_stage.add_child(focus)
	_stage.add_child(dlg)
	assert_error_code(dlg.configure(pack_res.registry, world, catalog, null, focus), OK)

	# 1. 不装配候选清单时，内置 L1 DeclarativeDialogueDriver 直接工作并协调焦点栈
	assert_true(dlg.get_active_driver() is DeclarativeDialogueDriver)
	assert_error_code(dlg.start_dialogue("base:guard", "start"), OK)
	assert_eq(focus.get_active_context(), &"dialogue")
	assert_error_code(dlg.configure(pack_res.registry, world, catalog, null, focus), ERR_BUSY)
	assert_error_code(dlg.advance(0), ERR_UNAUTHORIZED)
	assert_error_code(dlg.advance(1), OK)
	assert_false(dlg.is_active())
	assert_eq(focus.get_active_context(), &"gameplay")

	# 2. 完成默认对话后候选范围即固定：即使离树重挂，尝试首次 bind_driver_set 仍必须返回 ERR_ALREADY_IN_USE
	var late_dlg_set := ImplementationSet.new(DeclarativeDialogueDriver.new(pack_res.registry))
	assert_error_code(late_dlg_set.add(&"stub", StubDialogueDriver.new()), OK)
	assert_error_code(_host.start([late_dlg_set]), OK)
	assert_error_code(dlg.bind_driver_set(late_dlg_set, &"stub"), ERR_ALREADY_IN_USE, "使用默认对话后不得再引入新候选清单")
	_stage.remove_child(dlg)
	_stage.add_child(dlg)
	assert_error_code(dlg.bind_driver_set(late_dlg_set), ERR_ALREADY_IN_USE, "离树重挂后仍不得开放候选清单装配")

	# 3. 交易推进提交 + WorldState 信号重入锁 + 焦点栈满拒启 + 瞬时结束信号顺序 + dialogue_started 内 advance 防重发
	assert_error_code(world.add_item("base:pass", 1), OK)
	var reentry_err := [OK]
	world.inventory_changed.connect(
		func(_item: String, _cnt: int) -> void: reentry_err[0] = dlg.advance(0),
		CONNECT_ONE_SHOT
	)
	assert_error_code(dlg.start_dialogue("base:guard", "start"), OK)
	assert_error_code(dlg.advance(0), OK)
	assert_error_code(reentry_err[0] as Error, ERR_BUSY)
	assert_eq(world.get_item_count("base:pass"), 0)
	assert_eq(world.get_flag("gate_open"), true)
	assert_eq(dlg.get_current_line().text, "放行！")
	assert_error_code(dlg.advance(), OK)
	assert_false(dlg.is_active())

	var fill_tokens: Array[int] = []
	for _i in range(FocusStackService.MAX_STACK_DEPTH):
		fill_tokens.append(focus.push_context(&"menu"))
	assert_error_code(dlg.start_dialogue("base:auto_skip", "start"), ERR_OUT_OF_MEMORY)
	assert_false(dlg.is_active())
	for tok in fill_tokens:
		assert_error_code(focus.pop_token(tok), OK)

	var instant_log: Array[String] = []
	var nested_start_err := [OK]
	var on_inst_start := func(did: String, _cue: String) -> void:
		instant_log.append("start:" + did)
		if did == "base:instant":
			nested_start_err[0] = dlg.start_dialogue("base:auto_skip", "start")
	var on_inst_end := func(did: String) -> void: instant_log.append("end:" + did)
	dlg.dialogue_started.connect(on_inst_start)
	dlg.dialogue_ended.connect(on_inst_end)
	assert_error_code(dlg.start_dialogue("base:instant", "start"), OK)
	assert_error_code(nested_start_err[0] as Error, ERR_BUSY)
	assert_eq(instant_log, ["start:base:instant", "end:base:instant"])
	dlg.dialogue_started.disconnect(on_inst_start)
	dlg.dialogue_ended.disconnect(on_inst_end)

	var seen_lines: Array[String] = []
	var on_line := func(l: DialogueLineView) -> void: seen_lines.append(l.text)
	dlg.line_presented.connect(on_line)
	dlg.dialogue_started.connect(func(_did: String, _cue: String) -> void: dlg.advance(), CONNECT_ONE_SHOT)
	assert_error_code(dlg.start_dialogue("base:auto_skip", "start"), OK)
	assert_eq(seen_lines, ["L2"])
	assert_error_code(dlg.advance(), OK)
	dlg.line_presented.disconnect(on_line)

	# 4. 提交前中断（焦点压栈期间离树）-> 返回 ERR_UNAVAILABLE 且 WorldState 零半提交
	var apple_before := world.get_item_count("base:apple")
	focus.active_context_changed.connect(
		func(_p: StringName, c: StringName) -> void:
			if c == &"dialogue" and dlg.get_parent() == _stage:
				_stage.remove_child(dlg),
		CONNECT_ONE_SHOT
	)
	assert_error_code(dlg.start_dialogue("base:enter_apple", "start"), ERR_UNAVAILABLE)
	assert_eq(world.get_item_count("base:apple"), apple_before, "提交前中断时入口奖励必须零半提交")
	assert_eq(focus.get_active_context(), &"gameplay")
	_stage.add_child(dlg)

	# 焦点回调写入 WorldState 时基于最新状态复演防 Lost-Update
	focus.active_context_changed.connect(
		func(_p: StringName, c: StringName) -> void:
			if c == &"dialogue":
				world.set_flag("ui_locked_by_focus", true),
		CONNECT_ONE_SHOT
	)
	assert_error_code(dlg.start_dialogue("base:enter_apple", "start"), OK)
	assert_eq(world.get_flag("ui_locked_by_focus"), true)
	assert_eq(world.get_item_count("base:apple"), apple_before + 1)
	dlg.cancel_dialogue()

	# 5. 场景 A（默认驱动 start_dialogue 提交后表现层离树）：
	# 苹果已只增加一次，start_dialogue 必须返回 OK 反映领域已提交，同时清理会话、归还焦点、不发失效行
	var apple_a_before := world.get_item_count("base:apple")
	var start_a_signals: Array[String] = []
	var on_sa_start := func(did: String, _cue: String) -> void: start_a_signals.append("start:" + did)
	var on_sa_line := func(_l: DialogueLineView) -> void: start_a_signals.append("line")
	var on_sa_end := func(did: String) -> void: start_a_signals.append("end:" + did)
	dlg.dialogue_started.connect(on_sa_start)
	dlg.line_presented.connect(on_sa_line)
	dlg.dialogue_ended.connect(on_sa_end)
	world.inventory_changed.connect(
		func(item_id: String, _cnt: int) -> void:
			if item_id == "base:apple" and dlg.get_parent() == _stage:
				_stage.remove_child(dlg),
		CONNECT_ONE_SHOT
	)
	assert_error_code(dlg.start_dialogue("base:enter_apple", "start"), OK, "领域提交成功后表现层离树仍须返回 OK")
	assert_eq(world.get_item_count("base:apple"), apple_a_before + 1, "进入奖励只生效一次且不被撤销")
	assert_false(dlg.is_active(), "表现层离树后会话应已结束")
	assert_eq(dlg.get_current_line(), null)
	assert_eq(focus.get_active_context(), &"gameplay", "焦点必须正确归还")
	assert_eq(start_a_signals, [], "未曾发出 dialogue_started 时不得发射失效行或孤立结束信号")
	dlg.dialogue_started.disconnect(on_sa_start)
	dlg.line_presented.disconnect(on_sa_line)
	dlg.dialogue_ended.disconnect(on_sa_end)
	_stage.add_child(dlg)

	# 6. 场景 B（默认驱动 advance 提交后表现层离树）：
	# 交出一个苹果已生效，advance 必须返回 OK、只扣一次、归还焦点、发一次 dialogue_ended 且不发失效行
	var apple_b_before := world.get_item_count("base:apple")
	assert_true(apple_b_before >= 1)
	var adv_b_presented := [0]
	var adv_b_ended := [0]
	var on_bp := func(_l: DialogueLineView) -> void: adv_b_presented[0] = int(adv_b_presented[0]) + 1
	var on_be := func(_d: String) -> void: adv_b_ended[0] = int(adv_b_ended[0]) + 1
	dlg.line_presented.connect(on_bp)
	dlg.dialogue_ended.connect(on_be)
	assert_error_code(dlg.start_dialogue("base:trade_apple", "start"), OK)
	adv_b_presented[0] = 0
	adv_b_ended[0] = 0
	world.inventory_changed.connect(
		func(item_id: String, _cnt: int) -> void:
			if item_id == "base:apple" and dlg.get_parent() == _stage:
				_stage.remove_child(dlg),
		CONNECT_ONE_SHOT
	)
	assert_error_code(dlg.advance(0), OK, "推进领域提交成功后表现层离树仍须返回 OK")
	assert_eq(world.get_item_count("base:apple"), apple_b_before - 1, "消耗苹果必须准确生效且只扣一次")
	assert_false(dlg.is_active())
	assert_eq(dlg.get_current_line(), null)
	assert_eq(int(adv_b_presented[0]), 0, "表现层中断后不得展示失效的下一行")
	assert_eq(int(adv_b_ended[0]), 1, "已开始会话在表现层中断后必须补发一次 dialogue_ended")
	assert_eq(focus.get_active_context(), &"gameplay")
	dlg.line_presented.disconnect(on_bp)
	dlg.dialogue_ended.disconnect(on_be)
	_stage.add_child(dlg)


func test_dialogue_driver_set_assembly_unified_staging_and_commit_boundary() -> void:
	var pack_res := _load_dialogue_fixture()
	assert_true(pack_res.ok)
	var world := WorldState.new()
	var catalog := ActionCatalog.new()
	assert_error_code(catalog.register_builtin_actions(), OK)
	var quests := QuestRunner.new(world, catalog)
	var focus := FocusStackService.new()
	var dlg := DialogueService.new()
	_stage.add_child(focus)
	_stage.add_child(dlg)

	# 1. configure 属于装配接线不提前锁死；未锁定候选清单被拒绝且不锁死；锁定后一次性绑定成功
	assert_error_code(dlg.configure(pack_res.registry, world, catalog, quests, focus), OK)
	var decl_driver := DeclarativeDialogueDriver.new(pack_res.registry)
	var stub_drv := StubDialogueDriver.new()
	stub_drv.service_ref = dlg
	var incomplete_drv := IncompleteDialogueDriver.new()
	var dlg_drivers := ImplementationSet.new(decl_driver)
	assert_error_code(dlg_drivers.add(&"gdm_stub", stub_drv), OK)
	assert_error_code(dlg_drivers.add(&"incomplete", incomplete_drv), OK)
	assert_error_code(dlg.bind_driver_set(dlg_drivers, &"gdm_stub"), ERR_DOES_NOT_EXIST, "未锁定的清单不可用于装配")
	assert_error_code(_host.start([dlg_drivers]), OK)
	assert_error_code(dlg.bind_driver_set(dlg_drivers, &"gdm_stub"), OK)
	assert_eq(dlg.get_active_driver(), stub_drv)

	# 2. 禁止重复绑定另一份清单；独立实例仍可正常装配互不影响
	var other_host := EngineHost.new()
	_stage.add_child(other_host)
	var other_dlg_set := ImplementationSet.new(DeclarativeDialogueDriver.new(pack_res.registry))
	assert_error_code(other_host.start([other_dlg_set]), OK)
	assert_error_code(dlg.bind_driver_set(other_dlg_set), ERR_ALREADY_IN_USE)
	assert_eq(dlg.get_active_driver(), stub_drv)

	var isolated_dlg := DialogueService.new()
	_stage.add_child(isolated_dlg)
	assert_error_code(isolated_dlg.bind_driver_set(other_dlg_set), OK, "独立服务实例应可独立完成装配")

	# 3. 外部驱动提交前失败路径：非法 error、staging 写入后失败、畸形行、推进前离树均不污染权威 WorldState
	var gold_cur := world.get_item_count("base:gold")
	for m in ["zero_err", "str_err", "null_err"]:
		stub_drv.mode = m
		assert_ne(dlg.start_dialogue("x", "y"), OK)
	assert_true(stub_drv.last_quest_stages_read_only, "配置 QuestRunner 时驱动须收到原生只读任务阶段快照")
	stub_drv.mode = "mutating_fail"
	assert_error_code(dlg.start_dialogue("x", "y"), ERR_CANT_OPEN)
	assert_eq(world.get_item_count("base:gold"), gold_cur, "外部驱动启动失败时 staging 必须整步丢弃")
	stub_drv.mode = "bad_line"
	assert_error_code(dlg.start_dialogue("x", "y"), ERR_INVALID_DATA)
	assert_eq(stub_drv.cancel_count, 1)

	stub_drv.mode = "bad_line_exit_tree"
	assert_error_code(dlg.start_dialogue("x", "y"), ERR_UNAVAILABLE)
	assert_eq(stub_drv.cancel_count, 2)
	_stage.add_child(dlg)

	# 未配置 QuestRunner 时驱动同样收到只读空任务阶段快照
	assert_error_code(dlg.configure(pack_res.registry, world, catalog, null, focus), OK)
	stub_drv.mode = "mutating_ok"
	assert_error_code(dlg.start_dialogue("custom_script", "intro"), OK)
	assert_true(stub_drv.last_quest_stages_read_only, "未配置 QuestRunner 时驱动仍须收到只读空快照")
	assert_eq(world.get_item_count("base:gold"), gold_cur + 10)
	assert_eq(dlg.get_current_line().speaker, "Adapter")
	assert_error_code(dlg.select_driver(), ERR_BUSY, "对话进行中禁止切换驱动")

	stub_drv.mode = "advance_fail"
	assert_error_code(dlg.advance(), ERR_INVALID_DATA)
	assert_eq(world.get_item_count("base:gold"), gold_cur + 10, "外部驱动推进失败必须丢弃 staging")
	assert_true(dlg.is_active())

	# 外部驱动推进提交前离树 -> 返回 ERR_UNAVAILABLE 且 staging 丢弃
	stub_drv.mode = "advance_exit_before_commit"
	assert_error_code(dlg.advance(), ERR_UNAVAILABLE)
	assert_eq(world.get_item_count("base:gold"), gold_cur + 10, "提交前离树必须丢弃 staging 零半提交")
	assert_false(dlg.is_active())
	assert_eq(focus.get_active_context(), &"gameplay")
	_stage.add_child(dlg)

	# 4. 外部驱动同样严格遵循领域提交分界线：start_dialogue / advance 提交后离树均返回 OK、取消驱动并归还焦点
	var gold_ext_a := world.get_item_count("base:gold")
	var cancel_before_a := stub_drv.cancel_count
	stub_drv.mode = "mutating_ok"
	world.inventory_changed.connect(
		func(item_id: String, _cnt: int) -> void:
			if item_id == "base:gold" and dlg.get_parent() == _stage:
				_stage.remove_child(dlg),
		CONNECT_ONE_SHOT
	)
	assert_error_code(dlg.start_dialogue("custom_script", "a"), OK, "外部驱动 start 提交后离树仍须返回 OK")
	assert_eq(world.get_item_count("base:gold"), gold_ext_a + 10)
	assert_false(dlg.is_active())
	assert_eq(focus.get_active_context(), &"gameplay")
	assert_eq(stub_drv.cancel_count, cancel_before_a + 1)
	_stage.add_child(dlg)

	stub_drv.mode = "normal"
	assert_error_code(dlg.start_dialogue("custom_script", "b"), OK)
	var gold_ext_b := world.get_item_count("base:gold")
	var cancel_before_b := stub_drv.cancel_count
	var ext_b_presented := [0]
	var ext_b_ended := [0]
	var on_ep := func(_l: DialogueLineView) -> void: ext_b_presented[0] = int(ext_b_presented[0]) + 1
	var on_ee := func(_d: String) -> void: ext_b_ended[0] = int(ext_b_ended[0]) + 1
	dlg.line_presented.connect(on_ep)
	dlg.dialogue_ended.connect(on_ee)
	stub_drv.mode = "advance_mutating_ok"
	world.inventory_changed.connect(
		func(item_id: String, _cnt: int) -> void:
			if item_id == "base:gold" and dlg.get_parent() == _stage:
				_stage.remove_child(dlg),
		CONNECT_ONE_SHOT
	)
	assert_error_code(dlg.advance(), OK, "外部驱动 advance 提交后离树仍须返回 OK")
	assert_eq(world.get_item_count("base:gold"), gold_ext_b + 15)
	assert_false(dlg.is_active())
	assert_eq(focus.get_active_context(), &"gameplay")
	assert_eq(stub_drv.cancel_count, cancel_before_b + 1)
	assert_eq(int(ext_b_presented[0]), 0)
	assert_eq(int(ext_b_ended[0]), 1)
	dlg.line_presented.disconnect(on_ep)
	dlg.dialogue_ended.disconnect(on_ee)
	_stage.add_child(dlg)

	# 外部驱动 advance 畸形成功载荷（ok=true 但 line=null）中止失步会话并归还焦点
	stub_drv.mode = "normal"
	assert_error_code(dlg.start_dialogue("custom_script", "c"), OK)
	var bad_end_log: Array[String] = []
	var on_bad_end := func(did: String) -> void: bad_end_log.append(did)
	var cancel_before_bad := stub_drv.cancel_count
	dlg.dialogue_ended.connect(on_bad_end)
	stub_drv.mode = "advance_bad_line"
	assert_error_code(dlg.advance(), ERR_INVALID_DATA)
	assert_false(dlg.is_active())
	assert_eq(focus.get_active_context(), &"gameplay")
	assert_eq(stub_drv.cancel_count, cancel_before_bad + 1)
	assert_eq(bad_end_log, ["custom_script"])
	dlg.dialogue_ended.disconnect(on_bad_end)
	stub_drv.mode = "normal"

	# 5. 同清单内切换不完整驱动与默认 DeclarativeDialogueDriver 正常工作
	assert_error_code(dlg.select_driver(&"unknown"), ERR_DOES_NOT_EXIST)
	assert_error_code(dlg.select_driver(&"incomplete"), OK)
	assert_error_code(dlg.start_dialogue("x", "y"), OK)
	assert_error_code(dlg.advance(), ERR_UNAVAILABLE)
	assert_eq(incomplete_drv.cancel_count, 1)

	assert_error_code(dlg.select_driver(), OK)
	assert_eq(dlg.get_active_driver(), decl_driver)
	assert_error_code(dlg.start_dialogue("base:auto_skip", "start"), OK)
	assert_eq(dlg.get_current_line().text, "L1")
	dlg.cancel_dialogue()


func test_dialogue_completed_signal_distinguishes_normal_finish_from_cancel_detach_and_failure() -> void:
	var pack_res := _load_dialogue_fixture()
	assert_true(pack_res.ok)
	var world := WorldState.new()
	var catalog := ActionCatalog.new()
	assert_error_code(catalog.register_builtin_actions(), OK)
	var focus := FocusStackService.new()
	var dlg := DialogueService.new()
	_stage.add_child(focus)
	_stage.add_child(dlg)
	assert_error_code(dlg.configure(pack_res.registry, world, catalog, null, focus), OK)

	var event_log: Array[String] = []
	var completed_ids: Array[String] = []
	dlg.dialogue_ended.connect(func(did: String) -> void: event_log.append("ended:" + did))
	dlg.dialogue_completed.connect(func(did: String) -> void:
		event_log.append("completed:" + did)
		completed_ids.append(did)
	)

	# 1. 零行直接结束的对话：正常发出一次 dialogue_ended 与一次 dialogue_completed（先 ended 后 completed）
	assert_error_code(dlg.start_dialogue("base:instant", "start"), OK)
	assert_eq(event_log, ["ended:base:instant", "completed:base:instant"])
	assert_eq(completed_ids, ["base:instant"])

	# 2. 选项自然结束（离开 -> END）与多行推进自然结束：各只发出一次 dialogue_completed
	event_log.clear()
	completed_ids.clear()
	assert_error_code(dlg.start_dialogue("base:guard", "start"), OK)
	assert_error_code(dlg.advance(1), OK)
	assert_eq(event_log, ["ended:base:guard", "completed:base:guard"])

	event_log.clear()
	completed_ids.clear()
	assert_error_code(dlg.start_dialogue("base:auto_skip", "start"), OK)
	assert_error_code(dlg.advance(), OK)
	assert_eq(completed_ids, [], "对话未到达终结前不得提前发出 dialogue_completed")
	assert_error_code(dlg.advance(), OK)
	assert_eq(event_log, ["ended:base:auto_skip", "completed:base:auto_skip"])

	# 3. 主动 cancel_dialogue()：仅发 dialogue_ended，绝不发 dialogue_completed
	event_log.clear()
	completed_ids.clear()
	assert_error_code(dlg.start_dialogue("base:auto_skip", "start"), OK)
	dlg.cancel_dialogue()
	assert_eq(event_log, ["ended:base:auto_skip"])
	assert_eq(completed_ids, [])

	# 4. 离树 _exit_tree() 中止：仅发 dialogue_ended，绝不发 dialogue_completed
	event_log.clear()
	completed_ids.clear()
	assert_error_code(dlg.start_dialogue("base:auto_skip", "start"), OK)
	_stage.remove_child(dlg)
	assert_eq(event_log, ["ended:base:auto_skip"])
	assert_eq(completed_ids, [])
	_stage.add_child(dlg)

	# 5. 启动失败与非法选项推进失败：绝不发 dialogue_completed
	event_log.clear()
	completed_ids.clear()
	assert_error_code(dlg.start_dialogue("base:missing_dialogue", "start"), ERR_DOES_NOT_EXIST)
	assert_eq(event_log, [])
	assert_error_code(dlg.start_dialogue("base:guard", "start"), OK)
	assert_error_code(dlg.advance(0), ERR_UNAUTHORIZED)
	assert_eq(completed_ids, [])
	dlg.cancel_dialogue()
	assert_eq(completed_ids, [])

	# 6. 提交阶段观察者令 DialogueService 离树中止：虽返回 OK 反映领域提交，但表现中止不发 dialogue_completed
	event_log.clear()
	completed_ids.clear()
	assert_error_code(world.add_item("base:apple", 2), OK)
	assert_error_code(dlg.start_dialogue("base:trade_apple", "start"), OK)
	world.inventory_changed.connect(
		func(item_id: String, _cnt: int) -> void:
			if item_id == "base:apple" and dlg.get_parent() == _stage:
				_stage.remove_child(dlg),
		CONNECT_ONE_SHOT
	)
	assert_error_code(dlg.advance(0), OK)
	assert_eq(completed_ids, [], "推进提交期间服务离树中止不得发出 dialogue_completed")
	assert_eq(event_log, ["ended:base:trade_apple"])
	_stage.add_child(dlg)

	# 7. 监听 dialogue_completed 启动下一段对话不会与旧对话 dialogue_ended 互相干扰
	event_log.clear()
	completed_ids.clear()
	var chained_err := [ERR_BUG]
	dlg.dialogue_completed.connect(func(did: String) -> void:
		if did == "base:enter_apple":
			chained_err[0] = dlg.start_dialogue("base:instant", "start")
	, CONNECT_ONE_SHOT)
	assert_error_code(dlg.start_dialogue("base:enter_apple", "start"), OK)
	assert_error_code(dlg.advance(), OK)
	assert_error_code(chained_err[0] as Error, OK)
	assert_eq(completed_ids, ["base:enter_apple", "base:instant"])


func _load_dialogue_fixture() -> PackLoadResult:
	var base_defs := {
		"dialogues": {
			"base:guard": {
				"id": "base:guard",
				"nodes": {
					"start": {
						"speaker": "守卫",
						"text": "出示通行证。",
						"choices": [
							{
								"text": "出示通行证",
								"next": "granted",
								"condition": {"type": "item_at_least", "item": "base:pass", "count": 1},
								"actions": [
									{"action": "remove_item", "params": {"item": "base:pass", "count": 1}},
									{"action": "set_flag", "params": {"flag": "gate_open", "value": true}},
								],
							},
							{"text": "离开", "next": "END"},
						],
					},
					"granted": {"speaker": "守卫", "text": "放行！", "next": "END"},
				},
			},
			"base:instant": {
				"id": "base:instant",
				"nodes": {
					"start": {
						"type": "branch",
						"condition": {"type": "flag_exists", "flag": "never"},
						"then": "END",
						"else": "END",
					},
				},
			},
			"base:auto_skip": {
				"id": "base:auto_skip",
				"nodes": {
					"start": {"text": "L1", "next": "second"},
					"second": {"text": "L2", "next": "END"},
				},
			},
			"base:enter_apple": {
				"id": "base:enter_apple",
				"nodes": {
					"start": {
						"text": "进场送你一个苹果。",
						"actions": [
							{"action": "add_item", "params": {"item": "base:apple", "count": 1}},
						],
						"next": "END",
					},
				},
			},
			"base:trade_apple": {
				"id": "base:trade_apple",
				"nodes": {
					"start": {
						"text": "愿意交出一个苹果吗？",
						"choices": [
							{
								"text": "交出苹果",
								"next": "thanks",
								"condition": {"type": "item_at_least", "item": "base:apple", "count": 1},
								"actions": [
									{"action": "remove_item", "params": {"item": "base:apple", "count": 1}},
								],
							},
						],
					},
					"thanks": {"text": "多谢！", "next": "END"},
				},
			},
		},
	}
	return PackLoader.new().load_packs("0.1.0", base_defs)
