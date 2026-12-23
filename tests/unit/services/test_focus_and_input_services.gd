# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## L2 焦点栈、应用生命周期与跨平台统一输入/默认多点虚拟触控最小场景测试。

var _stage: Node = null
var _focus: FocusStackService = null
var _lifecycle: AppLifecycleService = null
var _input: InputActionService = null
var _overlay: VirtualControlsOverlay = null


func before_each() -> void:
	_stage = Node.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(_stage)

	_focus = FocusStackService.new()
	_lifecycle = AppLifecycleService.new()
	_input = InputActionService.new()
	_overlay = VirtualControlsOverlay.new()

	_stage.add_child(_focus)
	_stage.add_child(_lifecycle)
	_stage.add_child(_input)
	_stage.add_child(_overlay)

	_input.bind_services(_focus, _lifecycle)
	_overlay.bind_input_service(_input)


func after_each() -> void:
	if is_instance_valid(_stage):
		_stage.free()
	_stage = null
	_focus = null
	_lifecycle = null
	_input = null
	_overlay = null


func test_focus_stack_prevents_menu_confirm_from_leaking_to_gameplay() -> void:
	var ctx_events: Array[String] = []
	var pressed_events: Array[String] = []
	_focus.active_context_changed.connect(
		func(prev: StringName, cur: StringName) -> void: ctx_events.append("%s->%s" % [String(prev), String(cur)])
	)
	_input.action_pressed.connect(
		func(act: StringName, ctx: StringName) -> void: pressed_events.append("%s@%s" % [String(act), String(ctx)])
	)

	assert_eq(_focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT)

	# 1. 玩法态按下向右移动
	var k_right := _make_key_event(KEY_RIGHT, true)
	assert_true(_input.feed_input_event(k_right))
	assert_true(_input.get_move_vector_for(&"gameplay").x > 0.9)

	# 2. 菜单压栈后，自动清零玩法态残留方向，且菜单态按确认键不会穿透到 gameplay
	var menu_token := _focus.push_context(&"menu")
	assert_true(menu_token > 0)
	assert_eq(_input.get_move_vector(), Vector2.ZERO, "切焦点时必须立即清零上一上下文残留按下状态")

	var k_confirm := _make_key_event(KEY_Z, true)
	assert_true(_input.feed_input_event(k_confirm))
	assert_true(_input.is_action_pressed_for(InputActionService.ACTION_CONFIRM, &"menu"))
	assert_false(_input.is_action_pressed_for(InputActionService.ACTION_CONFIRM, &"gameplay"), "菜单确认键不得穿透到玩法层")

	# 3. 弹出菜单焦点，恢复默认 gameplay 并清理残留确认态
	assert_error_code(_focus.pop_token(menu_token), OK)
	assert_eq(_focus.get_active_context(), &"gameplay")
	assert_false(_input.is_action_pressed(InputActionService.ACTION_CONFIRM))
	assert_eq(ctx_events, ["gameplay->menu", "menu->gameplay"])
	assert_eq(pressed_events, ["move_right@gameplay", "confirm@menu"])


func test_virtual_controls_safe_area_and_multitouch_move_plus_action() -> void:
	var viewport_size := Vector2(1280.0, 720.0)
	var safe_area := Rect2(Vector2(60.0, 40.0), Vector2(1160.0, 640.0))
	_overlay.apply_safe_area_layout(viewport_size, safe_area)

	var joy_rect := _overlay.get_joystick_global_rect()
	var confirm_rect := _overlay.get_action_button_global_rect(InputActionService.ACTION_CONFIRM)
	assert_true(safe_area.encloses(joy_rect), "虚拟摇杆必须位于安全区域内")
	assert_true(safe_area.encloses(confirm_rect), "虚拟确认键必须位于安全区域内")

	# 手指 0 在左侧摇杆按下并向右拖动
	var joy_center := joy_rect.get_center()
	assert_true(_overlay.feed_touch_event(_make_touch_event(0, true, joy_center)))
	assert_true(_overlay.feed_touch_event(_make_drag_event(0, joy_center + Vector2(56.0, 0.0))))
	assert_true(_input.get_move_vector_for(&"gameplay").x > 0.7, "左手摇杆拖动应产生向右移动向量")

	# 同时手指 1 在右侧按下确认键（移动端多点触控并发）
	assert_true(_overlay.feed_touch_event(_make_touch_event(1, true, confirm_rect.get_center())))
	assert_true(_input.is_action_pressed_for(InputActionService.ACTION_CONFIRM, &"gameplay"))
	assert_true(_input.get_move_vector_for(&"gameplay").x > 0.7, "按动作键不得打断左手移动")

	# 仅抬起手指 1，左手移动仍保持；再抬起手指 0，移动归零
	assert_true(_overlay.feed_touch_event(_make_touch_event(1, false, confirm_rect.get_center())))
	assert_false(_input.is_action_pressed(InputActionService.ACTION_CONFIRM))
	assert_true(_input.get_move_vector().x > 0.7)

	assert_true(_overlay.feed_touch_event(_make_touch_event(0, false, joy_center)))
	assert_eq(_input.get_move_vector(), Vector2.ZERO)


func test_background_pause_clears_pressed_state_and_deduplicates_notifications() -> void:
	var lifecycle_log: Array[String] = []
	_lifecycle.focus_lost.connect(func() -> void: lifecycle_log.append("focus_lost"))
	_lifecycle.app_paused.connect(func() -> void: lifecycle_log.append("paused"))
	_lifecycle.app_resumed.connect(func() -> void: lifecycle_log.append("resumed"))
	_lifecycle.focus_gained.connect(func() -> void: lifecycle_log.append("focus_gained"))

	_overlay.apply_safe_area_layout(Vector2(1280.0, 720.0), Rect2(Vector2.ZERO, Vector2(1280.0, 720.0)))
	var joy_center := _overlay.get_joystick_global_rect().get_center()
	assert_true(_overlay.feed_touch_event(_make_touch_event(0, true, joy_center + Vector2(48.0, 0.0))))
	assert_true(_input.get_move_vector().x > 0.5)

	# 切后台通知（即便连发两次）只触发一次 paused，且立即清零移动向量，恢复后角色绝不自行移动
	_lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	_lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	assert_true(_lifecycle.is_in_background())
	assert_eq(_input.get_move_vector(), Vector2.ZERO, "切后台必须清零所有移动状态")

	# 后台态拒绝新按下输入
	assert_false(_input.feed_input_event(_make_key_event(KEY_RIGHT, true)))
	assert_eq(_input.get_move_vector(), Vector2.ZERO)

	# 回到前台并重获焦点：恢复前移动仍为 0，恢复后新输入正常工作
	_lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	_lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	assert_true(_lifecycle.is_foreground_active())
	assert_eq(_input.get_move_vector(), Vector2.ZERO, "后台恢复后角色不得自行移动")
	assert_eq(lifecycle_log, ["focus_lost", "paused", "resumed", "focus_gained"])


func test_focus_owner_auto_prunes_when_node_is_freed() -> void:
	var dialog_node := Node.new()
	var unrelated_node := Node.new()
	_stage.add_child(dialog_node)
	_stage.add_child(unrelated_node)
	var tok := _focus.push_context(&"dialogue", dialog_node)
	assert_true(tok > 0)
	assert_eq(_focus.get_active_context(), &"dialogue")
	dialog_node.free()
	# F14: 无关存活对象 remove_owner 顺带清理失效帧时，返回值仍只计自身移除数（0）
	assert_eq(_focus.remove_owner(unrelated_node), 0)
	assert_eq(_focus.get_active_context(), &"gameplay", "持有者释放后焦点栈必须自动回收并恢复下一层")
	assert_eq(_focus.remove_owner(null), 0)


func test_lazy_focus_prune_rebind_and_context_release_ownership() -> void:
	var events: Array[String] = []
	_input.action_pressed.connect(func(a: StringName, c: StringName) -> void: events.append("+%s@%s" % [String(a), String(c)]))
	_input.action_released.connect(func(a: StringName, c: StringName) -> void: events.append("-%s@%s" % [String(a), String(c)]))
	var move_log: Array[String] = []
	_input.move_vector_changed.connect(func(v: Vector2, c: StringName) -> void: move_log.append("%.1f@%s" % [v.x, String(c)]))

	# F8: 在 gameplay 按住确认键后切到 menu，释放信号必须归属旧上下文 gameplay，绝不串层到 menu
	assert_true(_input.feed_input_event(_make_key_event(KEY_Z, true)))
	var menu_tok := _focus.push_context(&"menu")
	assert_eq(events, ["+confirm@gameplay", "-confirm@gameplay"])
	assert_error_code(_focus.pop_token(menu_tok), OK)
	events.clear()
	move_log.clear()

	# F1: 持有者释放后立即按确认键和推摇杆，绝不可出现先 released 后 pressed 或幽灵归零
	var owner_node := Node.new()
	_stage.add_child(owner_node)
	assert_true(_focus.push_context(&"dialogue", owner_node) > 0)
	owner_node.free()
	assert_true(_input.feed_input_event(_make_key_event(KEY_Z, true)))
	assert_true(_input.is_action_pressed_for(InputActionService.ACTION_CONFIRM, &"gameplay"))
	assert_eq(events, ["+confirm@gameplay"])

	var owner_node2 := Node.new()
	_stage.add_child(owner_node2)
	assert_true(_focus.push_context(&"dialogue", owner_node2) > 0)
	owner_node2.free()
	move_log.clear()
	_input.set_virtual_move_vector(Vector2.RIGHT)
	assert_true(_input.get_move_vector_for(&"gameplay").x > 0.9)
	assert_eq(move_log, ["1.0@gameplay"])
	_input.clear_all_state()

	# F8: 按住 KEY_Z 期间改绑或解绑该键，必须立刻释放旧动作防止永久卡键
	assert_true(_input.feed_input_event(_make_key_event(KEY_Z, true)))
	assert_true(_input.is_action_pressed(InputActionService.ACTION_CONFIRM))
	_input.set_key_binding(KEY_Z, InputActionService.ACTION_CANCEL)
	assert_false(_input.is_action_pressed(InputActionService.ACTION_CONFIRM))


func test_virtual_controls_edge_guards_background_visibility_and_rebind() -> void:
	var vp := Vector2(1280.0, 720.0)
	var safe := Rect2(Vector2(20.0, 20.0), Vector2(1240.0, 680.0))
	_overlay.apply_safe_area_layout(vp, safe)
	var before_rect := _overlay.get_safe_area_rect()

	# F13: NaN/Inf 视口被忽略；NaN 安全区回退到全视口
	_overlay.apply_safe_area_layout(Vector2(NAN, 720.0), safe)
	assert_eq(_overlay.get_safe_area_rect(), before_rect)
	_overlay.apply_safe_area_layout(vp, Rect2(Vector2(NAN, 0.0), Vector2(100.0, 100.0)))
	assert_eq(_overlay.get_safe_area_rect(), Rect2(Vector2.ZERO, vp))
	_overlay.apply_safe_area_layout(vp, safe)

	# F13: 负数手指索引 -1 不可碰撞空闲哨兵注入幽灵移动
	assert_false(_overlay.feed_touch_event(_make_drag_event(-1, Vector2(500.0, 500.0))))
	assert_false(_overlay.feed_touch_event(_make_touch_event(-1, false, Vector2.ZERO)))
	assert_eq(_input.get_move_vector(), Vector2.ZERO)

	# F2: 摇杆死区内按住后切焦点，即使向量为 0 也必须清除摇杆手指绑定
	var joy_center := _overlay.get_joystick_global_rect().get_center()
	assert_true(_overlay.feed_touch_event(_make_touch_event(0, true, joy_center)))
	assert_eq(_input.get_move_vector(), Vector2.ZERO)
	var tok := _focus.push_context(&"menu")
	assert_false(_overlay.feed_touch_event(_make_drag_event(0, joy_center + Vector2(60.0, 0.0))))
	assert_eq(_input.get_move_vector(), Vector2.ZERO)
	assert_error_code(_focus.pop_token(tok), OK)

	# F2: 后台态触摸确认键被拒录，回到前台后正常按下并抬起不会卡死
	var confirm_center := _overlay.get_action_button_global_rect(InputActionService.ACTION_CONFIRM).get_center()
	_lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	assert_false(_overlay.feed_touch_event(_make_touch_event(0, true, confirm_center)))
	_lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	_lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	assert_true(_overlay.feed_touch_event(_make_touch_event(1, true, confirm_center)))
	assert_true(_input.is_action_pressed(InputActionService.ACTION_CONFIRM))
	assert_true(_overlay.feed_touch_event(_make_touch_event(1, false, confirm_center)))
	assert_false(_input.is_action_pressed(InputActionService.ACTION_CONFIRM))

	# F2: 按住动作键时隐藏 overlay 或换绑服务，必须自动释放旧服务上的按下态
	assert_true(_overlay.feed_touch_event(_make_touch_event(2, true, confirm_center)))
	assert_true(_input.is_action_pressed(InputActionService.ACTION_CONFIRM))
	_overlay.visible = false
	assert_false(_input.is_action_pressed(InputActionService.ACTION_CONFIRM))
	_overlay.visible = true

	assert_true(_overlay.feed_touch_event(_make_touch_event(3, true, confirm_center)))
	assert_true(_input.is_action_pressed(InputActionService.ACTION_CONFIRM))
	var other_input := InputActionService.new()
	_stage.add_child(other_input)
	_overlay.bind_input_service(other_input)
	assert_false(_input.is_action_pressed(InputActionService.ACTION_CONFIRM))
	other_input.free()
	_overlay.bind_input_service(_input)

	# R2-#2: 焦点持有者释放（惰性清理尚未触发）瞬间按下虚拟确认键再松开，绝不发生本地触控表清空但按键永久卡死
	var dlg_owner := Node.new()
	_stage.add_child(dlg_owner)
	assert_true(_focus.push_context(&"dialogue", dlg_owner) > 0)
	dlg_owner.free()
	assert_true(_overlay.feed_touch_event(_make_touch_event(4, true, confirm_center)))
	assert_true(_input.is_action_pressed_for(InputActionService.ACTION_CONFIRM, &"gameplay"))
	assert_true(_overlay.feed_touch_event(_make_touch_event(4, false, confirm_center)))
	assert_false(_input.is_action_pressed(InputActionService.ACTION_CONFIRM), "松开虚拟确认键必须完整释放不得卡键")

	# R2-#2: 按住摇杆期间焦点持有者释放，后续拖动必须被新焦点清理拦截，绝不注入残留移动
	var dlg_owner2 := Node.new()
	_stage.add_child(dlg_owner2)
	assert_true(_focus.push_context(&"dialogue", dlg_owner2) > 0)
	assert_true(_overlay.feed_touch_event(_make_touch_event(5, true, joy_center)))
	dlg_owner2.free()
	assert_false(_overlay.feed_touch_event(_make_drag_event(5, joy_center + Vector2(60.0, 0.0))))
	assert_eq(_input.get_move_vector(), Vector2.ZERO)

	# R2-#6: 在 menu 焦点按住确认键期间将 InputActionService 移出树，action_released 必须归属 menu 而非 gameplay
	var exit_releases: Array[String] = []
	_input.action_released.connect(func(a: StringName, c: StringName) -> void: exit_releases.append("%s@%s" % [String(a), String(c)]))
	var menu_tok2 := _focus.push_context(&"menu")
	assert_true(_input.feed_input_event(_make_key_event(KEY_Z, true)))
	exit_releases.clear()
	_stage.remove_child(_input)
	assert_eq(exit_releases, ["confirm@menu"])
	_stage.add_child(_input)
	_input.bind_services(_focus, _lifecycle)
	assert_error_code(_focus.pop_token(menu_tok2), OK)

	# R3-#1: 同时按住摇杆与确认键，在 move_vector_changed 回调中解绑 overlay，reset_touches 不得崩溃且不得卡键
	assert_true(_overlay.feed_touch_event(_make_touch_event(6, true, joy_center + Vector2(50.0, 0.0))))
	assert_true(_overlay.feed_touch_event(_make_touch_event(7, true, confirm_center)))
	assert_true(_input.is_action_pressed(InputActionService.ACTION_CONFIRM))
	_input.move_vector_changed.connect(
		func(v: Vector2, _c: StringName) -> void:
			if v == Vector2.ZERO:
				_overlay.bind_input_service(null),
		CONNECT_ONE_SHOT
	)
	_overlay.reset_touches()
	assert_false(_input.is_action_pressed(InputActionService.ACTION_CONFIRM), "回调解绑后原服务确认键仍必须释放")
	_overlay.bind_input_service(_input)

	# R4-#3: 惰性焦点清理触发 active_context_changed 回调并解绑 _overlay 时，touch_down / drag 不得在 null 上崩溃
	var stale_owner := Node.new()
	_stage.add_child(stale_owner)
	assert_true(_focus.push_context(&"menu", stale_owner) > 0)
	stale_owner.free()
	_focus.active_context_changed.connect(
		func(_p: StringName, _c: StringName) -> void:
			_overlay.bind_input_service(null),
		CONNECT_ONE_SHOT
	)
	assert_true(_overlay.feed_touch_event(_make_touch_event(8, true, confirm_center)))
	assert_true(_overlay.feed_touch_event(_make_touch_event(8, false, confirm_center)))
	_overlay.bind_input_service(_input)

	# R5-#5: 与视口无交集的安全区（如多屏副屏全局坐标）必须回退到全视口，绝不压扁为零尺寸
	_overlay.apply_safe_area_layout(vp, Rect2(Vector2(1920.0, 0.0), Vector2(1280.0, 720.0)))
	assert_eq(_overlay.get_safe_area_rect(), Rect2(Vector2.ZERO, vp))
	_overlay.apply_safe_area_layout(vp, safe)

	# R5-#3: 惰性焦点清理回调中切后台后，当前正在执行的 set_action_pressed 不得穿透写入
	var bg_owner := Node.new()
	_stage.add_child(bg_owner)
	assert_true(_focus.push_context(&"menu", bg_owner) > 0)
	bg_owner.free()
	_focus.active_context_changed.connect(
		func(_p: StringName, _c: StringName) -> void:
			_lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_PAUSED),
		CONNECT_ONE_SHOT
	)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, true, &"test_bg")
	assert_false(_input.is_action_pressed(InputActionService.ACTION_CONFIRM), "回调切后台后不得穿透写入按下态")
	_lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	_lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)

	# R5-#3: clear_all_state 发射 action_released 回调内产生新按键并嵌套触发 clear_all_state 时必须排空清零不残留
	assert_true(_input.feed_input_event(_make_key_event(KEY_Z, true)))
	_input.action_released.connect(
		func(_a: StringName, _c: StringName) -> void:
			_input.set_action_pressed(InputActionService.ACTION_CANCEL, true, &"nested_src")
			_input.clear_all_state(),
		CONNECT_ONE_SHOT
	)
	var tok_nest := _focus.push_context(&"menu")
	assert_false(_input.is_action_pressed(InputActionService.ACTION_CANCEL), "嵌套清理请求必须排空不得残留按键")
	assert_error_code(_focus.pop_token(tok_nest), OK)

	# R6-#3: 按住按键期间改绑，action_released 回调内再次改绑同一键绝不可被外层静默覆写
	_input.set_key_binding(KEY_Z, InputActionService.ACTION_CONFIRM)
	assert_true(_input.feed_input_event(_make_key_event(KEY_Z, true)))
	_input.action_released.connect(
		func(_a: StringName, _c: StringName) -> void:
			_input.set_key_binding(KEY_Z, InputActionService.ACTION_MENU),
		CONNECT_ONE_SHOT
	)
	_input.set_key_binding(KEY_Z, InputActionService.ACTION_CANCEL)
	assert_true(_input.feed_input_event(_make_key_event(KEY_Z, true)))
	assert_true(_input.is_action_pressed(InputActionService.ACTION_MENU), "改绑回调中设置的新绑定不得被外层覆写")
	_input.clear_all_state()

	# R6-#6: AppLifecycleService 在 input_reset_requested 回调内重入切回前台时，不得补发因果倒置的 focus_lost
	var reenter_log: Array[String] = []
	_lifecycle.focus_lost.connect(func() -> void: reenter_log.append("lost"))
	_lifecycle.focus_gained.connect(func() -> void: reenter_log.append("gained"))
	_lifecycle.input_reset_requested.connect(
		func() -> void:
			_lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN),
		CONNECT_ONE_SHOT
	)
	_lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	assert_true(_lifecycle.is_window_focused())
	assert_eq(reenter_log, ["gained"], "已切回前台后不得再补发过期 focus_lost")

	# R7-#5: AppLifecycleService ABA 重入（FOCUS_OUT -> 回调内 FOCUS_IN + FOCUS_OUT）只允许发射一次配对 focus_lost
	reenter_log.clear()
	_lifecycle.input_reset_requested.connect(
		func() -> void:
			_lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
			_lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT),
		CONNECT_ONE_SHOT
	)
	_lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	assert_false(_lifecycle.is_window_focused())
	assert_eq(reenter_log, ["gained", "lost"], "ABA 重入绝不可重复发射多余的 focus_lost")
	_lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)

	# R7-#6: VirtualControlsOverlay.bind_input_service 换绑触发旧服务释放回调内再切到 svc_c 时，外层绝不可覆写回 svc_b
	var svc_b := InputActionService.new()
	var svc_c := InputActionService.new()
	_stage.add_child(svc_b)
	_stage.add_child(svc_c)
	assert_true(_overlay.feed_touch_event(_make_touch_event(9, true, confirm_center)))
	_input.action_released.connect(
		func(_a: StringName, _c: StringName) -> void:
			_overlay.bind_input_service(svc_c),
		CONNECT_ONE_SHOT
	)
	_overlay.bind_input_service(svc_b)
	assert_true(_overlay.feed_touch_event(_make_touch_event(10, true, confirm_center)))
	assert_true(svc_c.is_action_pressed(InputActionService.ACTION_CONFIRM))
	assert_false(svc_b.is_action_pressed(InputActionService.ACTION_CONFIRM))
	_overlay.bind_input_service(_input)

	# ADR-0007: 物理屏幕安全区到逻辑视口映射（高 DPI Stretch + Keep Aspect 黑边 + 副屏窗口偏移）及窄竖屏防重叠
	# 模拟物理屏 2400x1080（窗口位于 0,0），逻辑视口 1280x720，Keep Aspect 居中缩放 1.5x 且左右各留 240px 黑边
	# 即逻辑坐标 (x, y) -> 物理像素 (240 + 1.5*x, 1.5*y)；左侧刘海 120px（位于黑边内），右侧留 300px（侵占逻辑区 40px）
	var stretch_tf := Transform2D(Vector2(1.5, 0.0), Vector2(0.0, 1.5), Vector2(240.0, 0.0))
	var mapped := VirtualControlsOverlay.map_display_safe_area_to_viewport(
		Vector2(1280.0, 720.0),
		Rect2(Vector2.ZERO, Vector2(2400.0, 1080.0)),
		Rect2(Vector2(120.0, 30.0), Vector2(1980.0, 990.0)),
		stretch_tf
	)
	assert_true(absf(mapped.position.x - 0.0) < 0.01, "黑边内的物理刘海不应错误内缩逻辑左边界")
	assert_true(absf(mapped.position.y - 20.0) < 0.01)
	assert_true(absf(mapped.size.x - 1240.0) < 0.01, "右侧物理安全区侵占应按缩放比折算为逻辑宽度 1240")
	assert_true(absf(mapped.size.y - 660.0) < 0.01)

	# 模拟副屏桌面窗口偏移（窗口起点 1920,0，安全区起点 1960,40，比例 1:1）
	var second_mon := VirtualControlsOverlay.map_display_safe_area_to_viewport(
		Vector2(1280.0, 720.0),
		Rect2(Vector2(1920.0, 0.0), Vector2(1280.0, 720.0)),
		Rect2(Vector2(1960.0, 40.0), Vector2(1200.0, 640.0)),
		Transform2D.IDENTITY
	)
	assert_eq(second_mon, Rect2(Vector2(40.0, 40.0), Vector2(1200.0, 640.0)))

	# 非有限 origin 与退化奇异矩阵必须安全回退至全视口，绝不穿透返回 NaN 矩形
	var nan_origin_mapped := VirtualControlsOverlay.map_display_safe_area_to_viewport(
		Vector2(1280.0, 720.0),
		Rect2(Vector2.ZERO, Vector2(1280.0, 720.0)),
		Rect2(Vector2.ZERO, Vector2(1280.0, 720.0)),
		Transform2D(Vector2(2.0, 0.0), Vector2(0.0, 2.0), Vector2(NAN, 0.0))
	)
	assert_eq(nan_origin_mapped, Rect2(Vector2.ZERO, Vector2(1280.0, 720.0)))
	var singular_mapped := VirtualControlsOverlay.map_display_safe_area_to_viewport(
		Vector2(1280.0, 720.0),
		Rect2(Vector2.ZERO, Vector2(1280.0, 720.0)),
		Rect2(Vector2.ZERO, Vector2(1280.0, 720.0)),
		Transform2D(Vector2.ZERO, Vector2.ZERO, Vector2.ZERO)
	)
	assert_eq(singular_mapped, Rect2(Vector2.ZERO, Vector2(1280.0, 720.0)))

	# 模拟窄竖屏旋转后逻辑尺寸 360x640：摇杆与右侧动作键自适应缩放、位于安全区内且互不重叠
	var portrait_vp := Vector2(360.0, 640.0)
	var portrait_safe := Rect2(Vector2(12.0, 36.0), Vector2(336.0, 568.0))
	_overlay.apply_safe_area_layout(portrait_vp, portrait_safe)
	var p_joy := _overlay.get_joystick_global_rect()
	var p_cancel := _overlay.get_action_button_global_rect(InputActionService.ACTION_CANCEL)
	var p_confirm := _overlay.get_action_button_global_rect(InputActionService.ACTION_CONFIRM)
	assert_true(portrait_safe.encloses(p_joy))
	assert_true(portrait_safe.encloses(p_cancel))
	assert_true(portrait_safe.encloses(p_confirm))
	assert_false(p_joy.intersects(p_cancel), "窄竖屏下左摇杆与取消键不得重叠")
	assert_false(p_cancel.intersects(p_confirm), "窄竖屏下取消键与确认键不得重叠")

	# 按住摇杆期间触发重排，_joystick_origin 同步更新到新中心，拖动到新中心归零不发生偏移
	assert_true(_overlay.feed_touch_event(_make_touch_event(11, true, p_joy.get_center())))
	_overlay.apply_safe_area_layout(Vector2(1280.0, 720.0), Rect2(Vector2(60.0, 40.0), Vector2(1160.0, 640.0)))
	var new_joy_center := _overlay.get_joystick_global_rect().get_center()
	assert_true(_overlay.feed_touch_event(_make_drag_event(11, new_joy_center)))
	assert_eq(_input.get_move_vector(), Vector2.ZERO, "重排后拖至新摇杆中心移动向量必须归零")
	assert_true(_overlay.feed_touch_event(_make_touch_event(11, false, new_joy_center)))

	# 移出场景树再重新入树后，Viewport.size_changed 监听必须自动重连
	var tracked_vp := _overlay.get_viewport()
	_stage.remove_child(_overlay)
	assert_false(tracked_vp.size_changed.is_connected(_overlay.refresh_layout))
	_stage.add_child(_overlay)
	_overlay.bind_input_service(_input)
	assert_true(_overlay.get_viewport().size_changed.is_connected(_overlay.refresh_layout))
	_overlay.refresh_layout()


func _make_key_event(code: Key, pressed: bool) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = pressed
	return ev


func _make_touch_event(idx: int, pressed: bool, pos: Vector2) -> InputEventScreenTouch:
	var ev := InputEventScreenTouch.new()
	ev.index = idx
	ev.pressed = pressed
	ev.position = pos
	return ev


func _make_drag_event(idx: int, pos: Vector2) -> InputEventScreenDrag:
	var ev := InputEventScreenDrag.new()
	ev.index = idx
	ev.position = pos
	return ev
