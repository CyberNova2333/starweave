# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name InputActionService
extends Node
## 统一跨平台逻辑输入动作服务。
## 桌面键盘/手柄与移动端虚拟触控全部汇聚到同一逻辑动作集合（move / confirm / cancel / menu），
## 严禁玩法层判断设备型号；焦点切换或应用失焦/后台时立刻清空全部残留按下与方向状态。

const ACTION_MOVE_UP := &"move_up"
const ACTION_MOVE_DOWN := &"move_down"
const ACTION_MOVE_LEFT := &"move_left"
const ACTION_MOVE_RIGHT := &"move_right"
const ACTION_CONFIRM := &"confirm"
const ACTION_CANCEL := &"cancel"
const ACTION_MENU := &"menu"

const SOURCE_PHYSICAL := &"physical"
const SOURCE_VIRTUAL := &"virtual"
const MAX_CLEAR_PASSES := 8

signal action_pressed(action: StringName, context: StringName)
signal action_released(action: StringName, context: StringName)
signal move_vector_changed(vector: Vector2, context: StringName)
signal state_cleared()

var _focus_service: FocusStackService = null
var _lifecycle_service: AppLifecycleService = null

# 按逻辑动作记录哪些输入源正处于按下态：action -> { source_id -> true }
var _pressed_sources: Dictionary = {}
var _virtual_axis: Vector2 = Vector2.ZERO
var _physical_axis: Vector2 = Vector2.ZERO
var _last_emitted_move: Vector2 = Vector2.ZERO
var _clearing_state: bool = false
var _pending_clear: bool = false
var _pending_clear_ctx: StringName = &""
var _bind_gen: int = 0

# 默认物理按键映射（可由游戏按需覆盖，不依赖全局 ProjectSettings InputMap 也可在无头场景直接测试）
var _key_bindings: Dictionary = {
	KEY_UP: ACTION_MOVE_UP,
	KEY_W: ACTION_MOVE_UP,
	KEY_DOWN: ACTION_MOVE_DOWN,
	KEY_S: ACTION_MOVE_DOWN,
	KEY_LEFT: ACTION_MOVE_LEFT,
	KEY_A: ACTION_MOVE_LEFT,
	KEY_RIGHT: ACTION_MOVE_RIGHT,
	KEY_D: ACTION_MOVE_RIGHT,
	KEY_Z: ACTION_CONFIRM,
	KEY_ENTER: ACTION_CONFIRM,
	KEY_SPACE: ACTION_CONFIRM,
	KEY_X: ACTION_CANCEL,
	KEY_SHIFT: ACTION_CANCEL,
	KEY_ESCAPE: ACTION_MENU,
	KEY_C: ACTION_MENU,
}

var _joy_button_bindings: Dictionary = {
	JOY_BUTTON_DPAD_UP: ACTION_MOVE_UP,
	JOY_BUTTON_DPAD_DOWN: ACTION_MOVE_DOWN,
	JOY_BUTTON_DPAD_LEFT: ACTION_MOVE_LEFT,
	JOY_BUTTON_DPAD_RIGHT: ACTION_MOVE_RIGHT,
	JOY_BUTTON_A: ACTION_CONFIRM,
	JOY_BUTTON_B: ACTION_CANCEL,
	JOY_BUTTON_Y: ACTION_MENU,
	JOY_BUTTON_START: ACTION_MENU,
}

var _joy_deadzone: float = 0.2


func bind_services(focus: FocusStackService, lifecycle: AppLifecycleService = null) -> void:
	_bind_gen += 1
	var gen := _bind_gen
	# 在断开旧焦点服务前先捕获真实旧上下文，随后复检自身、世代与新入参存活态，防回调重入换绑被外层覆写
	var prev_ctx := get_active_context()
	if not is_instance_valid(self) or _bind_gen != gen:
		return
	var next_focus: FocusStackService = focus if (focus != null and is_instance_valid(focus)) else null
	var next_lifecycle: AppLifecycleService = lifecycle if (lifecycle != null and is_instance_valid(lifecycle)) else null
	var changed := (_focus_service != next_focus or _lifecycle_service != next_lifecycle)
	_disconnect_services()

	_focus_service = next_focus
	_lifecycle_service = next_lifecycle

	if _focus_service != null:
		_focus_service.active_context_changed.connect(_on_context_changed)
	if _lifecycle_service != null:
		_lifecycle_service.input_reset_requested.connect(clear_all_state)
	if changed:
		_clear_state_with_context(prev_ctx)


func _exit_tree() -> void:
	_bind_gen += 1
	var prev_ctx := get_active_context()
	if not is_instance_valid(self):
		return
	_disconnect_services()
	_focus_service = null
	_lifecycle_service = null
	_clear_state_with_context(prev_ctx)


func _disconnect_services() -> void:
	if _focus_service != null and is_instance_valid(_focus_service):
		if _focus_service.active_context_changed.is_connected(_on_context_changed):
			_focus_service.active_context_changed.disconnect(_on_context_changed)
	if _lifecycle_service != null and is_instance_valid(_lifecycle_service):
		if _lifecycle_service.input_reset_requested.is_connected(clear_all_state):
			_lifecycle_service.input_reset_requested.disconnect(clear_all_state)


func is_accepting_input() -> bool:
	return _lifecycle_service == null or not is_instance_valid(_lifecycle_service) or _lifecycle_service.is_foreground_active()


func get_active_context() -> StringName:
	if _focus_service != null and is_instance_valid(_focus_service):
		return _focus_service.get_active_context()
	return FocusStackService.DEFAULT_CONTEXT


func set_key_binding(keycode: Key, action: StringName) -> void:
	var has_old := _key_bindings.has(keycode)
	var old_action: StringName = (_key_bindings[keycode] as StringName) if has_old else &""
	var clean_str := String(action).strip_edges()
	var next_action: StringName = &"" if clean_str.is_empty() else action
	# 先更新绑定表再释放旧按下态，避免释放信号回调中重入改绑被外层覆写或回调释放 self 后写属性报错
	if next_action.is_empty():
		_key_bindings.erase(keycode)
	else:
		_key_bindings[keycode] = next_action
	if has_old and old_action != next_action:
		set_action_pressed(old_action, false, &"key_%d" % int(keycode))


func set_joy_button_binding(button: JoyButton, action: StringName) -> void:
	var has_old := _joy_button_bindings.has(button)
	var old_action: StringName = (_joy_button_bindings[button] as StringName) if has_old else &""
	var clean_str := String(action).strip_edges()
	var next_action: StringName = &"" if clean_str.is_empty() else action
	if next_action.is_empty():
		_joy_button_bindings.erase(button)
	else:
		_joy_button_bindings[button] = next_action
	if has_old and old_action != next_action:
		set_action_pressed(old_action, false, &"joy_btn_%d" % int(button))


## 接收桌面键盘/手柄 InputEvent（可在 _unhandled_input 或无头测试中直接喂入）。
func feed_input_event(event: InputEvent) -> bool:
	if event == null:
		return false
	if not is_accepting_input():
		return false

	if event is InputEventKey:
		var kev := event as InputEventKey
		if kev.echo:
			return false
		var code: Key = kev.physical_keycode if kev.physical_keycode != KEY_NONE else kev.keycode
		if not _key_bindings.has(code):
			return false
		var action := _key_bindings[code] as StringName
		set_action_pressed(action, kev.pressed, &"key_%d" % int(code))
		return true

	if event is InputEventJoypadButton:
		var jev := event as InputEventJoypadButton
		if not _joy_button_bindings.has(jev.button_index):
			return false
		var action := _joy_button_bindings[jev.button_index] as StringName
		set_action_pressed(action, jev.pressed, &"joy_btn_%d" % int(jev.button_index))
		return true

	if event is InputEventJoypadMotion:
		var mev := event as InputEventJoypadMotion
		if mev.axis == JOY_AXIS_LEFT_X or mev.axis == JOY_AXIS_LEFT_Y:
			# 先解析并稳定焦点栈上下文，再复检自身存活与前台接受态，防回调切后台穿透写入
			var ctx := get_active_context()
			if not is_instance_valid(self) or not is_accepting_input():
				return false
			var raw_val := mev.axis_value
			var sanitized := 0.0
			if not is_nan(raw_val) and not is_inf(raw_val) and absf(raw_val) >= _joy_deadzone:
				sanitized = clampf(raw_val, -1.0, 1.0)
			if mev.axis == JOY_AXIS_LEFT_X:
				_physical_axis.x = sanitized
			else:
				_physical_axis.y = sanitized
			_emit_move_if_changed(ctx)
			return true

	return false


## 实体或虚拟触控统一上报单个逻辑动作的按下/抬起，按 source_id 隔离，避免双端同时按住时提前释放。
func set_action_pressed(action: StringName, pressed: bool, source_id: StringName = SOURCE_VIRTUAL) -> void:
	if action.is_empty() or source_id.is_empty():
		return

	# 修改内部状态前先稳定上下文，再复检自身存活与前台接受态，杜绝回调切后台穿透或惰性清理因果倒置
	var ctx := get_active_context()
	if not is_instance_valid(self):
		return
	if pressed and not is_accepting_input():
		return

	var was_pressed := is_action_pressed(action)
	if pressed:
		if not _pressed_sources.has(action):
			_pressed_sources[action] = {}
		(_pressed_sources[action] as Dictionary)[source_id] = true
	else:
		if _pressed_sources.has(action):
			var bucket: Dictionary = _pressed_sources[action]
			bucket.erase(source_id)
			if bucket.is_empty():
				_pressed_sources.erase(action)

	var now_pressed := is_action_pressed(action)
	if now_pressed != was_pressed:
		if now_pressed:
			action_pressed.emit(action, ctx)
		else:
			action_released.emit(action, ctx)
		if not is_instance_valid(self):
			return
	if _is_directional_action(action):
		_emit_move_if_changed()


## 由虚拟摇杆上报归一化方向向量（长度限制在 <= 1.0，NaN/Inf 归零保护）。
func set_virtual_move_vector(vec: Vector2) -> void:
	var ctx := get_active_context()
	if not is_instance_valid(self):
		return
	if not vec.is_finite() or not is_accepting_input():
		_virtual_axis = Vector2.ZERO
	else:
		_virtual_axis = vec.limit_length(1.0)
	_emit_move_if_changed(ctx)


func is_action_pressed(action: StringName) -> bool:
	if not _pressed_sources.has(action):
		return false
	return not (_pressed_sources[action] as Dictionary).is_empty()


## 带焦点上下文过滤的动作查询：仅当当前栈顶上下文匹配 expected_context 时才返回 true，杜绝菜单穿透玩法。
func is_action_pressed_for(action: StringName, expected_context: StringName) -> bool:
	var ctx := get_active_context()
	if not is_instance_valid(self) or ctx != expected_context:
		return false
	return is_action_pressed(action)


func get_move_vector() -> Vector2:
	var digital := Vector2(
		(1.0 if is_action_pressed(ACTION_MOVE_RIGHT) else 0.0) - (1.0 if is_action_pressed(ACTION_MOVE_LEFT) else 0.0),
		(1.0 if is_action_pressed(ACTION_MOVE_DOWN) else 0.0) - (1.0 if is_action_pressed(ACTION_MOVE_UP) else 0.0)
	)
	var combined := digital + _physical_axis + _virtual_axis
	if combined.length_squared() < 0.0001:
		return Vector2.ZERO
	return combined.limit_length(1.0)


func get_move_vector_for(expected_context: StringName) -> Vector2:
	var ctx := get_active_context()
	if not is_instance_valid(self) or ctx != expected_context:
		return Vector2.ZERO
	return get_move_vector()


## 失焦、切后台或上下文切换时强制清空全部按下状态与方向向量，防止恢复后角色自行移动。
func clear_all_state() -> void:
	var ctx := get_active_context()
	if not is_instance_valid(self):
		return
	_clear_state_with_context(ctx)


func _clear_state_with_context(ctx: StringName) -> void:
	if _clearing_state:
		# 记录嵌套清理请求，待外层本轮信号发完后有界排空，既防无限递归又不丢失回调期间产生的新残留
		_pending_clear = true
		_pending_clear_ctx = ctx
		return
	_clearing_state = true
	var current_ctx := ctx
	var passes := 0
	while passes < MAX_CLEAR_PASSES:
		passes += 1
		_pending_clear = false
		_pending_clear_ctx = &""

		var had_any := (
			not _pressed_sources.is_empty()
			or _virtual_axis != Vector2.ZERO
			or _physical_axis != Vector2.ZERO
			or _last_emitted_move != Vector2.ZERO
		)
		var prev_actions: Array[StringName] = []
		for k in _pressed_sources:
			prev_actions.append(k as StringName)
		_pressed_sources.clear()
		_virtual_axis = Vector2.ZERO
		_physical_axis = Vector2.ZERO
		_last_emitted_move = Vector2.ZERO

		if had_any:
			for act in prev_actions:
				action_released.emit(act, current_ctx)
				if not is_instance_valid(self):
					return
			move_vector_changed.emit(Vector2.ZERO, current_ctx)
			if not is_instance_valid(self):
				return
		# 无论此前是否产生非零输入（如摇杆停留在死区内），都无条件通知虚拟触控层归零手指绑定
		state_cleared.emit()
		if not is_instance_valid(self):
			return
		if not _pending_clear:
			break
		current_ctx = _pending_clear_ctx
	_pending_clear = false
	_pending_clear_ctx = &""
	_clearing_state = false


func _unhandled_input(event: InputEvent) -> void:
	var vp := get_viewport()
	if feed_input_event(event):
		if vp != null and is_instance_valid(vp):
			vp.set_input_as_handled()


func _on_context_changed(prev: StringName, _cur: StringName) -> void:
	_clear_state_with_context(prev)


func _emit_move_if_changed(known_ctx: StringName = &"") -> void:
	var ctx := known_ctx if not known_ctx.is_empty() else get_active_context()
	if not is_instance_valid(self):
		return
	var cur := get_move_vector()
	if not cur.is_equal_approx(_last_emitted_move):
		_last_emitted_move = cur
		move_vector_changed.emit(cur, ctx)


static func _is_directional_action(action: StringName) -> bool:
	return (
		action == ACTION_MOVE_UP
		or action == ACTION_MOVE_DOWN
		or action == ACTION_MOVE_LEFT
		or action == ACTION_MOVE_RIGHT
	)
