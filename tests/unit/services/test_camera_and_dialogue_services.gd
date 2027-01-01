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


