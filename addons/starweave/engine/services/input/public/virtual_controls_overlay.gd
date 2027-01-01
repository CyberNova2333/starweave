# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name VirtualControlsOverlay
extends CanvasLayer
## 可替换默认移动端多点虚拟触控层（左侧虚拟摇杆 + 右侧确认/取消/菜单动作键）。
## 仅通过 InputActionService 上报逻辑动作与方向向量，严格遵循安全区域布局并独立追踪多点触控手指索引。

const DEFAULT_JOYSTICK_RADIUS := 64.0
const DEFAULT_BUTTON_SIZE := Vector2(72.0, 72.0)
const DEFAULT_MARGIN := 24.0

var _input_service: InputActionService = null
var _root_control: Control = null
var _joystick_zone: Control = null
var _action_buttons: Dictionary = {} # action: StringName -> Control

# 独立手指索引追踪，保证左手摇杆移动与右手按动作键多点并发互不干扰
var _joystick_touch_index: int = -1
var _joystick_origin: Vector2 = Vector2.ZERO
var _joystick_radius: float = DEFAULT_JOYSTICK_RADIUS
var _button_touch_owners: Dictionary = {} # touch_index: int -> action: StringName
var _active_button_touches: Dictionary = {} # action: StringName -> Dictionary[int, bool]
var _last_safe_rect: Rect2 = Rect2()
var _tracked_viewport: Viewport = null


func _init() -> void:
	layer = 100
	_build_default_ui()
	visibility_changed.connect(_on_visibility_changed)


func bind_input_service(service: InputActionService) -> void:
	var old_svc := _input_service
	var next_svc: InputActionService = service if (service != null and is_instance_valid(service)) else null
	# 先快照旧触控态并完成新服务换绑，最后向旧服务释放挂起输入，防止旧服务回调内重入换绑被外层静默覆写
	var had_joy := _joystick_touch_index >= 0
	var released_actions: Array[StringName] = []
	for act in _active_button_touches:
		released_actions.append(act as StringName)
	_clear_local_touches()

	if old_svc != null and is_instance_valid(old_svc):
		if old_svc.state_cleared.is_connected(_on_service_state_cleared):
			old_svc.state_cleared.disconnect(_on_service_state_cleared)
	_input_service = next_svc
	if _input_service != null:
		_input_service.state_cleared.connect(_on_service_state_cleared)

	if old_svc != null and is_instance_valid(old_svc):
		if had_joy:
			old_svc.set_virtual_move_vector(Vector2.ZERO)
		for act in released_actions:
			if is_instance_valid(old_svc):
				old_svc.set_action_pressed(act, false, InputActionService.SOURCE_VIRTUAL)


func _exit_tree() -> void:
	if _tracked_viewport != null and is_instance_valid(_tracked_viewport):
		if _tracked_viewport.size_changed.is_connected(refresh_layout):
			_tracked_viewport.size_changed.disconnect(refresh_layout)
	_tracked_viewport = null
	bind_input_service(null)


## 将操作系统物理屏幕安全区域（DisplayServer.get_display_safe_area）映射至游戏逻辑视口坐标系，
## 正确处理 Stretch/缩放、宽高比黑边及窗口屏幕偏移；无交集或无效参数时安全回退到全视口。
static func map_display_safe_area_to_viewport(
	viewport_size: Vector2,
	window_rect: Rect2,
	display_safe_area: Rect2,
	canvas_transform: Transform2D = Transform2D.IDENTITY
) -> Rect2:
	if not viewport_size.is_finite() or viewport_size.x <= 0.0 or viewport_size.y <= 0.0:
		return Rect2()
	if (
		not window_rect.position.is_finite()
		or not window_rect.size.is_finite()
		or window_rect.size.x <= 0.0
		or window_rect.size.y <= 0.0
		or not display_safe_area.position.is_finite()
		or not display_safe_area.size.is_finite()
		or display_safe_area.size.x <= 0.0
		or display_safe_area.size.y <= 0.0
	):
		return Rect2(Vector2.ZERO, viewport_size)

	var inter := display_safe_area.intersection(window_rect)
	if inter.size.x <= 0.0 or inter.size.y <= 0.0:
		return Rect2(Vector2.ZERO, viewport_size)

	var local_min := inter.position - window_rect.position
	var local_max := local_min + inter.size

	if (
		not canvas_transform.x.is_finite()
		or not canvas_transform.y.is_finite()
		or not canvas_transform.origin.is_finite()
	):
		return Rect2(Vector2.ZERO, viewport_size)

	var mapped_min := local_min
	var mapped_max := local_max
	var det := canvas_transform.determinant()
	var is_identity := canvas_transform == Transform2D.IDENTITY
	if is_identity:
		# 当画布变换为单位阵且物理窗口与逻辑视口存在缩放比时，按窗口/视口比例换算
		var scale_x := viewport_size.x / window_rect.size.x
		var scale_y := viewport_size.y / window_rect.size.y
		mapped_min = Vector2(local_min.x * scale_x, local_min.y * scale_y)
		mapped_max = Vector2(local_max.x * scale_x, local_max.y * scale_y)
	elif is_finite(det) and absf(det) > 0.000001:
		var inv := canvas_transform.affine_inverse()
		var c0 := inv * local_min
		var c1 := inv * Vector2(local_max.x, local_min.y)
		var c2 := inv * Vector2(local_min.x, local_max.y)
		var c3 := inv * local_max
		if not c0.is_finite() or not c1.is_finite() or not c2.is_finite() or not c3.is_finite():
			return Rect2(Vector2.ZERO, viewport_size)
		mapped_min = Vector2(
			minf(minf(c0.x, c1.x), minf(c2.x, c3.x)),
			minf(minf(c0.y, c1.y), minf(c2.y, c3.y))
		)
		mapped_max = Vector2(
			maxf(maxf(c0.x, c1.x), maxf(c2.x, c3.x)),
			maxf(maxf(c0.y, c1.y), maxf(c2.y, c3.y))
		)
	else:
		return Rect2(Vector2.ZERO, viewport_size)

	var sx := clampf(mapped_min.x, 0.0, viewport_size.x)
	var sy := clampf(mapped_min.y, 0.0, viewport_size.y)
	var ex := clampf(mapped_max.x, sx, viewport_size.x)
	var ey := clampf(mapped_max.y, sy, viewport_size.y)
	if not is_finite(sx) or not is_finite(sy) or not is_finite(ex) or not is_finite(ey) or ex <= sx or ey <= sy:
		return Rect2(Vector2.ZERO, viewport_size)
	return Rect2(Vector2(sx, sy), Vector2(ex - sx, ey - sy))


## 重新采集当前视口、窗口矩形、物理安全区与屏幕变换并刷新控件排布（响应窗口缩放与横竖屏旋转）。
func refresh_layout() -> void:
	var vp := get_viewport()
	if vp == null or not is_instance_valid(vp):
		return
	var vp_size := vp.get_visible_rect().size
	var win_pos := Vector2.ZERO
	var win_size := Vector2.ZERO
	var screen_xform := Transform2D.IDENTITY
	if vp is Window:
		var win := vp as Window
		var win_id := win.get_window_id()
		if win_id != DisplayServer.INVALID_WINDOW_ID:
			win_pos = Vector2(DisplayServer.window_get_position(win_id))
			win_size = Vector2(DisplayServer.window_get_size(win_id))
		else:
			win_pos = Vector2(win.position)
			win_size = Vector2(win.size)
		# Window.get_screen_transform() 同时涵盖 canvas_items 与像素风常用的 viewport Stretch 黑边与缩放
		screen_xform = win.get_screen_transform()
	else:
		win_pos = Vector2(DisplayServer.window_get_position())
		win_size = Vector2(DisplayServer.window_get_size())
		screen_xform = vp.get_final_transform()
	var safe_i := DisplayServer.get_display_safe_area()
	var safe_f := Rect2(Vector2(safe_i.position), Vector2(safe_i.size))
	var logical_safe := map_display_safe_area_to_viewport(
		vp_size,
		Rect2(win_pos, win_size),
		safe_f,
		screen_xform
	)
	apply_safe_area_layout(vp_size, logical_safe)


## 按给定逻辑视口尺寸与逻辑安全区域矩形排布虚拟控件，确保刘海/挖孔与手势底条外完整可操作且窄屏不重叠。
func apply_safe_area_layout(viewport_size: Vector2, safe_area: Rect2 = Rect2()) -> void:
	if not viewport_size.is_finite() or viewport_size.x <= 0.0 or viewport_size.y <= 0.0:
		return
	var clamped_safe := safe_area
	if (
		not clamped_safe.position.is_finite()
		or not clamped_safe.size.is_finite()
		or clamped_safe.size.x <= 0.0
		or clamped_safe.size.y <= 0.0
	):
		clamped_safe = Rect2(Vector2.ZERO, viewport_size)
	else:
		var sx := clampf(clamped_safe.position.x, 0.0, viewport_size.x)
		var sy := clampf(clamped_safe.position.y, 0.0, viewport_size.y)
		var ex := clampf(clamped_safe.position.x + clamped_safe.size.x, sx, viewport_size.x)
		var ey := clampf(clamped_safe.position.y + clamped_safe.size.y, sy, viewport_size.y)
		if ex <= sx or ey <= sy:
			clamped_safe = Rect2(Vector2.ZERO, viewport_size)
		else:
			clamped_safe = Rect2(Vector2(sx, sy), Vector2(ex - sx, ey - sy))

	_last_safe_rect = clamped_safe
	if _root_control == null:
		return

	_root_control.position = clamped_safe.position
	_root_control.size = clamped_safe.size

	var safe_w := clamped_safe.size.x
	var safe_h := clamped_safe.size.y
	var margin := minf(DEFAULT_MARGIN, minf(safe_w, safe_h) * 0.05)
	# 窄屏或竖屏下按可用宽度/高度温和约束摇杆与动作键尺寸，避免左右控件互相重叠
	var max_joy_diam := maxf(48.0, minf(safe_w * 0.36, safe_h * 0.45))
	var joy_diam := minf(DEFAULT_JOYSTICK_RADIUS * 2.0, max_joy_diam)
	_joystick_radius = joy_diam * 0.5
	_joystick_zone.position = Vector2(margin, maxf(margin, safe_h - joy_diam - margin))
	_joystick_zone.size = Vector2(joy_diam, joy_diam)
	if _joystick_touch_index >= 0:
		_joystick_origin = get_joystick_global_rect().get_center()

	var max_btn_side := maxf(32.0, minf((safe_w - joy_diam - margin * 3.0) * 0.44, safe_h * 0.35))
	var btn_w := minf(DEFAULT_BUTTON_SIZE.x, max_btn_side)
	var btn_h := minf(DEFAULT_BUTTON_SIZE.y, max_btn_side)
	var btn_gap := minf(16.0, maxf(4.0, safe_w * 0.015))
	var confirm_ctrl: Control = _action_buttons[InputActionService.ACTION_CONFIRM]
	var cancel_ctrl: Control = _action_buttons[InputActionService.ACTION_CANCEL]
	var menu_ctrl: Control = _action_buttons[InputActionService.ACTION_MENU]

	confirm_ctrl.size = Vector2(btn_w, btn_h)
	confirm_ctrl.position = Vector2(
		maxf(margin, safe_w - btn_w - margin),
		maxf(margin, safe_h - btn_h - margin)
	)
	cancel_ctrl.size = Vector2(btn_w, btn_h)
	cancel_ctrl.position = Vector2(
		maxf(margin, confirm_ctrl.position.x - btn_w - btn_gap),
		confirm_ctrl.position.y
	)
	menu_ctrl.size = Vector2(btn_w, minf(44.0, btn_h))
	menu_ctrl.position = Vector2(
		maxf(margin, safe_w - btn_w - margin),
		margin
	)


func get_safe_area_rect() -> Rect2:
	return _last_safe_rect


func get_joystick_global_rect() -> Rect2:
	return Rect2(_root_control.position + _joystick_zone.position, _joystick_zone.size)


func get_action_button_global_rect(action: StringName) -> Rect2:
	if not _action_buttons.has(action):
		return Rect2()
	var ctrl: Control = _action_buttons[action]
	return Rect2(_root_control.position + ctrl.position, ctrl.size)


## 处理单次多点触控事件（屏幕按下/抬起或拖动），支持无头自动化测试直接注入 InputEventScreenTouch/Drag。
func feed_touch_event(event: InputEvent) -> bool:
	if event == null or not visible:
		return false

	if event is InputEventScreenTouch:
		var tev := event as InputEventScreenTouch
		if tev.index < 0 or not tev.position.is_finite():
			return false
		if tev.pressed:
			return _on_touch_down(tev.index, tev.position)
		# 先稳定输入服务焦点栈，避免挂起的惰性清理把旧上下文抬起错送到新上下文；随后复检自身存活
		var svc := _input_service
		if svc != null and is_instance_valid(svc):
			svc.get_active_context()
		if not is_instance_valid(self):
			return false
		return _on_touch_up(tev.index)

	if event is InputEventScreenDrag:
		var dev := event as InputEventScreenDrag
		if dev.index < 0 or not dev.position.is_finite():
			return false
		# 先冲洗可能挂起的焦点清理并复检自身/输入服务有效性，若触发上下文切换则旧摇杆手指已被清空
		if not _sync_focus_and_can_accept():
			return false
		if _joystick_touch_index >= 0 and dev.index == _joystick_touch_index:
			_update_joystick_vector(dev.position)
			return true
		return _button_touch_owners.has(dev.index)

	return false


## 强制清空所有活动手指状态并同步释放输入服务中的虚拟输入。
func reset_touches() -> void:
	var svc := _input_service
	var had_joy := _joystick_touch_index >= 0
	var released_actions: Array[StringName] = []
	for act in _active_button_touches:
		released_actions.append(act as StringName)
	_clear_local_touches()

	if had_joy and svc != null and is_instance_valid(svc):
		svc.set_virtual_move_vector(Vector2.ZERO)
	for act in released_actions:
		if svc != null and is_instance_valid(svc):
			svc.set_action_pressed(act, false, InputActionService.SOURCE_VIRTUAL)


func _clear_local_touches() -> void:
	_joystick_touch_index = -1
	_joystick_origin = Vector2.ZERO
	_button_touch_owners.clear()
	_active_button_touches.clear()


func _on_service_state_cleared() -> void:
	_clear_local_touches()


func _on_visibility_changed() -> void:
	if not visible:
		reset_touches()


func _input(event: InputEvent) -> void:
	var vp := get_viewport()
	if feed_touch_event(event):
		if vp != null and is_instance_valid(vp):
			vp.set_input_as_handled()


func _enter_tree() -> void:
	if _tracked_viewport != null and is_instance_valid(_tracked_viewport):
		if _tracked_viewport.size_changed.is_connected(refresh_layout):
			_tracked_viewport.size_changed.disconnect(refresh_layout)
	_tracked_viewport = get_viewport()
	if _tracked_viewport != null and is_instance_valid(_tracked_viewport):
		if not _tracked_viewport.size_changed.is_connected(refresh_layout):
			_tracked_viewport.size_changed.connect(refresh_layout)
	refresh_layout()


func _sync_focus_and_can_accept() -> bool:
	var svc := _input_service
	if svc != null and is_instance_valid(svc):
		svc.get_active_context()
	if not is_instance_valid(self) or not visible:
		return false
	svc = _input_service
	if svc != null and is_instance_valid(svc) and not svc.is_accepting_input():
		return false
	return true


func _on_touch_down(touch_index: int, pos: Vector2) -> bool:
	if touch_index < 0 or not pos.is_finite():
		return false
	# 写入本地触控表前先稳定焦点栈并复检自身及输入服务存活，防止回调解绑/释放崩溃或本地表被清造成卡键
	if not _sync_focus_and_can_accept():
		return false
	# 若同一手指索引重复按下，先安全释放旧绑定并再次复检上下文与存活态
	if (_joystick_touch_index >= 0 and touch_index == _joystick_touch_index) or _button_touch_owners.has(touch_index):
		_on_touch_up(touch_index)
		if not is_instance_valid(self):
			return false
		if not _sync_focus_and_can_accept():
			return false

	# 1. 优先命中右侧动作键
	for act in _action_buttons:
		var rect := get_action_button_global_rect(act as StringName)
		if rect.has_point(pos):
			_button_touch_owners[touch_index] = act
			if not _active_button_touches.has(act):
				_active_button_touches[act] = {}
			(_active_button_touches[act] as Dictionary)[touch_index] = true
			if _input_service != null and is_instance_valid(_input_service):
				_input_service.set_action_pressed(act as StringName, true, InputActionService.SOURCE_VIRTUAL)
			return true

	# 2. 命中左侧虚拟摇杆区
	var joy_rect := get_joystick_global_rect()
	if _joystick_touch_index == -1 and joy_rect.has_point(pos):
		_joystick_touch_index = touch_index
		_joystick_origin = joy_rect.get_center()
		_update_joystick_vector(pos)
		return true

	return false


func _on_touch_up(touch_index: int) -> bool:
	if touch_index < 0:
		return false
	if _joystick_touch_index >= 0 and touch_index == _joystick_touch_index:
		_joystick_touch_index = -1
		_joystick_origin = Vector2.ZERO
		if _input_service != null and is_instance_valid(_input_service):
			_input_service.set_virtual_move_vector(Vector2.ZERO)
		return true

	if _button_touch_owners.has(touch_index):
		var act := _button_touch_owners[touch_index] as StringName
		_button_touch_owners.erase(touch_index)
		if _active_button_touches.has(act):
			var owners: Dictionary = _active_button_touches[act]
			owners.erase(touch_index)
			if owners.is_empty():
				_active_button_touches.erase(act)
				if _input_service != null and is_instance_valid(_input_service):
					_input_service.set_action_pressed(act, false, InputActionService.SOURCE_VIRTUAL)
		return true

	return false


func _update_joystick_vector(pos: Vector2) -> void:
	if _input_service == null or not is_instance_valid(_input_service):
		return
	var offset := pos - _joystick_origin
	var normalized := offset / maxf(1.0, _joystick_radius)
	if normalized.length() < 0.12:
		normalized = Vector2.ZERO
	_input_service.set_virtual_move_vector(normalized.limit_length(1.0))


func _build_default_ui() -> void:
	_root_control = Control.new()
	_root_control.name = "SafeAreaRoot"
	_root_control.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root_control)

	_joystick_zone = Panel.new()
	_joystick_zone.name = "VirtualJoystick"
	_joystick_zone.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root_control.add_child(_joystick_zone)

	for spec in [
		[InputActionService.ACTION_CONFIRM, "ConfirmButton", "Z"],
		[InputActionService.ACTION_CANCEL, "CancelButton", "X"],
		[InputActionService.ACTION_MENU, "MenuButton", "C"],
	]:
		var act: StringName = spec[0]
		var btn := Button.new()
		btn.name = String(spec[1])
		btn.text = String(spec[2])
		btn.focus_mode = Control.FOCUS_NONE
		btn.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_root_control.add_child(btn)
		_action_buttons[act] = btn
