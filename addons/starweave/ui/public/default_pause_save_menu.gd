# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name DefaultPauseSaveMenu
extends CanvasLayer
## L4 官方默认轻量单槽暂停与存读档菜单组件（可选、可修改、可整体替换，零特定地图或剧情耦合）。
## 打开时压入 &"menu" 焦点栈阻止底层玩法响应，通过语义信号把保存、读档与触控开关交由游戏主场景裁决。
## 长状态/恢复说明自动落入原生 ScrollContainer，支持鼠标滚轮、触屏拖动及键盘/手柄（PgUp/PgDn 与溢出时 ←/→）阅读，
## 并在 640×360、844×390、720×480、960×540 等视口下保证所有按钮始终位于可视区域内。

const _MENU_CONTEXT := &"menu"
const _SCROLL_STEP_PX := 36

signal resume_requested()
signal save_requested(slot_id: String)
signal load_requested(slot_id: String)
signal virtual_controls_toggled(enabled: bool)

@export var slot_id: String = "slot_1"
@export var title_text: String = "暂停菜单"
@export var show_virtual_controls_toggle: bool = true
@export var resume_button_text: String = "继续游戏"
@export var save_button_format: String = "保存进度（%s）"
@export var load_button_format: String = "读取存档（%s）"
@export var virtual_controls_on_text: String = "虚拟触控：开启"
@export var virtual_controls_off_text: String = "虚拟触控：关闭"

var _input_svc: InputActionService = null
var _focus: FocusStackService = null
var _repeater: MenuAxisRepeater = MenuAxisRepeater.new()
var _focus_token: int = 0
var _open: bool = false
var _selected_index: int = 0
var _vc_enabled: bool = false
var _status_message: String = ""
var _buttons: Array[Button] = []
var _tracked_viewport: Viewport = null
var _left_inset: float = 0.0
var _right_inset: float = 0.0
var _touch_drag_active: bool = false
var _touch_drag_last_y: float = 0.0
var _touch_drag_index: int = -1

@onready var _menu_panel: PanelContainer = $Root/MenuPanel
@onready var _title_label: Label = $Root/MenuPanel/Margin/VBox/TitleLabel
@onready var _status_scroll: ScrollContainer = $Root/MenuPanel/Margin/VBox/StatusScroll
@onready var _status_label: Label = $Root/MenuPanel/Margin/VBox/StatusScroll/StatusLabel
@onready var _scroll_hint: Label = $Root/MenuPanel/Margin/VBox/ScrollHintLabel
@onready var _buttons_box: VBoxContainer = $Root/MenuPanel/Margin/VBox/ButtonsBox


func _ready() -> void:
	visible = _open
	_title_label.text = title_text
	_status_label.text = _status_message
	_status_scroll.gui_input.connect(_on_status_scroll_gui_input)
	_rebuild_buttons()
	_connect_viewport_resize()
	_sync_panel_layout()


func _enter_tree() -> void:
	_connect_viewport_resize()


func _exit_tree() -> void:
	_disconnect_viewport_resize()
	close_menu()
	unbind()


func _input(event: InputEvent) -> void:
	if not _can_accept_menu_input() or not _can_scroll_status():
		return
	if event is InputEventKey:
		var key_ev := event as InputEventKey
		if key_ev.pressed and not key_ev.echo:
			if key_ev.keycode == KEY_PAGEUP or key_ev.physical_keycode == KEY_PAGEUP:
				_scroll_status_page(-1)
				_mark_input_handled()
			elif key_ev.keycode == KEY_PAGEDOWN or key_ev.physical_keycode == KEY_PAGEDOWN:
				_scroll_status_page(1)
				_mark_input_handled()


func bind(input: InputActionService, focus: FocusStackService) -> void:
	unbind()
	_input_svc = input
	_focus = focus
	if _input_svc != null and is_instance_valid(_input_svc):
		_input_svc.action_pressed.connect(_on_action_pressed)
		_input_svc.move_vector_changed.connect(_on_move_vector_changed)
	if _focus != null and is_instance_valid(_focus):
		_focus.active_context_changed.connect(_on_focus_context_changed)


func unbind() -> void:
	close_menu()
	if _input_svc != null and is_instance_valid(_input_svc):
		if _input_svc.action_pressed.is_connected(_on_action_pressed):
			_input_svc.action_pressed.disconnect(_on_action_pressed)
		if _input_svc.move_vector_changed.is_connected(_on_move_vector_changed):
			_input_svc.move_vector_changed.disconnect(_on_move_vector_changed)
	if _focus != null and is_instance_valid(_focus):
		if _focus.active_context_changed.is_connected(_on_focus_context_changed):
			_focus.active_context_changed.disconnect(_on_focus_context_changed)
	_input_svc = null
	_focus = null


func is_open() -> bool:
	return _open


func get_selected_index() -> int:
	return _selected_index


func get_status_message() -> String:
	return _status_message


func open_menu(vc_enabled: bool, status_msg: String = "") -> void:
	if _open:
		set_virtual_controls_state(vc_enabled)
		if not status_msg.is_empty():
			set_status_message(status_msg)
		return
	if _focus != null and is_instance_valid(_focus):
		var tok := _focus.push_context(_MENU_CONTEXT, self)
		if tok <= 0:
			return
		_focus_token = tok
	_vc_enabled = vc_enabled
	_selected_index = 0
	_status_message = status_msg
	_repeater.reset()
	_touch_drag_active = false
	_touch_drag_index = -1
	_open = true
	visible = true
	if is_node_ready():
		_title_label.text = title_text
		_status_label.text = _status_message
		_status_scroll.scroll_vertical = 0
		_rebuild_buttons()
		_sync_panel_layout()
		call_deferred("_sync_panel_layout")


func close_menu() -> void:
	if not _open and _focus_token <= 0:
		return
	_open = false
	visible = false
	_repeater.reset()
	_touch_drag_active = false
	_touch_drag_index = -1
	var tok := _focus_token
	_focus_token = 0
	if tok > 0 and _focus != null and is_instance_valid(_focus):
		_focus.pop_token(tok)


func set_status_message(msg: String) -> void:
	var changed := (_status_message != msg)
	_status_message = msg
	if is_node_ready() and is_instance_valid(_status_label):
		_status_label.text = _status_message
		if changed:
			_status_scroll.scroll_vertical = 0
		_sync_panel_layout()
		call_deferred("_sync_panel_layout")


func set_virtual_controls_state(vc_enabled: bool) -> void:
	_vc_enabled = vc_enabled
	_refresh_button_labels()


## 可选水平安全边距（与 DefaultDialogueBox / DefaultBattleOverlay 保持一致，虚拟触控开启时避让左右摇杆与动作键）。
func set_horizontal_insets(left_px: float, right_px: float) -> void:
	var nl := maxf(0.0, left_px)
	var nr := maxf(0.0, right_px)
	if is_equal_approx(_left_inset, nl) and is_equal_approx(_right_inset, nr):
		return
	_left_inset = nl
	_right_inset = nr
	if is_node_ready():
		_sync_panel_layout()


func _can_accept_menu_input() -> bool:
	if not is_inside_tree() or not _open or not visible:
		return false
	if _input_svc != null and is_instance_valid(_input_svc) and not _input_svc.is_accepting_input():
		return false
	if _focus != null and is_instance_valid(_focus) and _focus.get_active_context() != _MENU_CONTEXT:
		return false
	return true


func _can_scroll_status() -> bool:
	if not is_node_ready() or not is_instance_valid(_status_scroll) or not _status_scroll.visible:
		return false
	var vbar := _status_scroll.get_v_scroll_bar()
	if vbar != null and vbar.max_value > vbar.page + 1.0:
		return true
	var label_h := _status_label.get_combined_minimum_size().y
	var view_h := maxf(_status_scroll.size.y, _status_scroll.custom_minimum_size.y)
	return view_h > 0.0 and label_h > view_h + 2.0


func _scroll_status_delta(delta_px: int) -> void:
	if not is_node_ready() or not is_instance_valid(_status_scroll) or not _status_scroll.visible:
		return
	var vbar := _status_scroll.get_v_scroll_bar()
	var max_scroll := maxi(0, int(ceil(vbar.max_value - vbar.page))) if vbar != null else 0
	if max_scroll <= 0:
		var est := int(ceil(_status_label.get_combined_minimum_size().y - maxf(_status_scroll.size.y, _status_scroll.custom_minimum_size.y)))
		max_scroll = maxi(0, est)
	_status_scroll.scroll_vertical = clampi(_status_scroll.scroll_vertical + delta_px, 0, max_scroll)


func _scroll_status_page(dir: int) -> void:
	var page_px := int(maxf(float(_SCROLL_STEP_PX), maxf(_status_scroll.size.y, _status_scroll.custom_minimum_size.y) * 0.72))
	_scroll_status_delta(dir * page_px)


func _on_status_scroll_gui_input(event: InputEvent) -> void:
	if not _can_accept_menu_input() or not _status_scroll.visible:
		return
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed and not _touch_drag_active and _can_scroll_status():
			_touch_drag_active = true
			_touch_drag_index = st.index
			_touch_drag_last_y = st.position.y
			_mark_input_handled()
		elif not st.pressed and st.index == _touch_drag_index:
			_touch_drag_active = false
			_touch_drag_index = -1
			_mark_input_handled()
	elif event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		if _touch_drag_active and sd.index == _touch_drag_index:
			var dy := _touch_drag_last_y - sd.position.y
			_touch_drag_last_y = sd.position.y
			_scroll_status_delta(int(round(dy)))
			_mark_input_handled()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_scroll_status_delta(-_SCROLL_STEP_PX)
			_mark_input_handled()
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_scroll_status_delta(_SCROLL_STEP_PX)
			_mark_input_handled()


func _on_focus_context_changed(_prev: StringName, _cur: StringName) -> void:
	_repeater.reset()


func _on_action_pressed(action: StringName, context: StringName) -> void:
	if context != _MENU_CONTEXT or not _can_accept_menu_input():
		return
	if action == InputActionService.ACTION_CANCEL or action == InputActionService.ACTION_MENU:
		resume_requested.emit()
		return
	if action == InputActionService.ACTION_MOVE_UP:
		_step_selection(-1)
		return
	if action == InputActionService.ACTION_MOVE_DOWN:
		_step_selection(1)
		return
	if action == InputActionService.ACTION_MOVE_LEFT:
		if _can_scroll_status():
			_scroll_status_delta(-_SCROLL_STEP_PX)
		else:
			_step_selection(-1)
		return
	if action == InputActionService.ACTION_MOVE_RIGHT:
		if _can_scroll_status():
			_scroll_status_delta(_SCROLL_STEP_PX)
		else:
			_step_selection(1)
		return
	if action == InputActionService.ACTION_CONFIRM:
		_trigger_item(_selected_index)


func _on_move_vector_changed(vec: Vector2, context: StringName) -> void:
	if context != _MENU_CONTEXT or not _can_accept_menu_input():
		_repeater.reset()
		return
	var step: Vector2i = _repeater.consume_move_vector(vec, _input_svc)
	if step.y < 0:
		_step_selection(-1)
	elif step.y > 0:
		_step_selection(1)
	elif step.x < 0:
		if _can_scroll_status():
			_scroll_status_delta(-_SCROLL_STEP_PX)
		else:
			_step_selection(-1)
	elif step.x > 0:
		if _can_scroll_status():
			_scroll_status_delta(_SCROLL_STEP_PX)
		else:
			_step_selection(1)


func _step_selection(delta: int) -> void:
	if _buttons.is_empty():
		return
	_selected_index = posmod(_selected_index + delta, _buttons.size())
	_refresh_button_labels()


func _trigger_item(idx: int) -> void:
	if not _can_accept_menu_input():
		return
	match idx:
		0:
			resume_requested.emit()
		1:
			save_requested.emit(slot_id)
		2:
			load_requested.emit(slot_id)
		3:
			if show_virtual_controls_toggle:
				_vc_enabled = not _vc_enabled
				_refresh_button_labels()
				virtual_controls_toggled.emit(_vc_enabled)


func _rebuild_buttons() -> void:
	if not is_instance_valid(_buttons_box):
		return
	for child in _buttons_box.get_children():
		_buttons_box.remove_child(child)
		child.queue_free()
	_buttons.clear()
	var count := 4 if show_virtual_controls_toggle else 3
	for i in range(count):
		var btn := Button.new()
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.focus_mode = Control.FOCUS_NONE
		var slot := i
		btn.pressed.connect(func() -> void:
			if not _can_accept_menu_input():
				return
			_selected_index = slot
			_refresh_button_labels()
			_trigger_item(slot)
		)
		_buttons_box.add_child(btn)
		_buttons.append(btn)
	_selected_index = clampi(_selected_index, 0, maxi(0, _buttons.size() - 1))
	_refresh_button_labels()


func _refresh_button_labels() -> void:
	var save_lbl := save_button_format.replace("%s", slot_id)
	var load_lbl := load_button_format.replace("%s", slot_id)
	var labels := [
		resume_button_text,
		save_lbl,
		load_lbl,
		virtual_controls_on_text if _vc_enabled else virtual_controls_off_text,
	]
	for i in range(_buttons.size()):
		var prefix := "▶ " if i == _selected_index else "   "
		_buttons[i].text = prefix + labels[i]


func _sync_panel_layout() -> void:
	if not is_node_ready() or not is_instance_valid(_menu_panel):
		return
	var vp := get_viewport()
	var vp_size := vp.get_visible_rect().size if vp != null else Vector2(640.0, 360.0)
	var has_status := not _status_message.is_empty()

	var has_insets := _left_inset > 0.0 or _right_inset > 0.0
	var left_bound := _left_inset if has_insets else 16.0
	var right_bound := (vp_size.x - _right_inset) if has_insets else (vp_size.x - 16.0)
	var avail_w := right_bound - left_bound
	if avail_w < 196.0:
		left_bound = 16.0
		right_bound = vp_size.x - 16.0
		avail_w = maxf(196.0, right_bound - left_bound)
	var center_x := (left_bound + right_bound) * 0.5
	var preferred_w := 440.0 if has_status else 300.0
	var panel_w := minf(avail_w, preferred_w)
	var max_panel_h := maxf(184.0, vp_size.y - 20.0)

	_menu_panel.custom_minimum_size = Vector2(panel_w, 0.0)
	_status_scroll.visible = false
	_scroll_hint.visible = false
	_status_scroll.custom_minimum_size = Vector2.ZERO
	var other_h := _menu_panel.get_combined_minimum_size().y

	if has_status:
		var inner_w := maxf(140.0, panel_w - 48.0)
		_status_label.custom_minimum_size = Vector2(inner_w, 0.0)
		_status_label.size.x = inner_w
		var status_max_h := clampf(max_panel_h - other_h - 10.0, 38.0, 128.0)
		var content_h := _status_label.get_combined_minimum_size().y
		var overflows := content_h > status_max_h + 2.0
		_scroll_hint.visible = overflows
		if overflows:
			var hint_h := _scroll_hint.get_combined_minimum_size().y + 6.0
			status_max_h = clampf(max_panel_h - other_h - hint_h - 10.0, 34.0, 114.0)
		_status_scroll.visible = true
		_status_scroll.custom_minimum_size = Vector2(0.0, minf(maxf(20.0, content_h + 4.0), status_max_h))

	_menu_panel.reset_size()
	var final_h := minf(max_panel_h, maxf(160.0, _menu_panel.get_combined_minimum_size().y))
	var dx := center_x - vp_size.x * 0.5
	_menu_panel.offset_left = dx - panel_w * 0.5
	_menu_panel.offset_right = dx + panel_w * 0.5
	_menu_panel.offset_top = -final_h * 0.5
	_menu_panel.offset_bottom = final_h * 0.5


func _connect_viewport_resize() -> void:
	var vp := get_viewport()
	if vp == _tracked_viewport:
		return
	_disconnect_viewport_resize()
	if vp != null and is_instance_valid(vp):
		_tracked_viewport = vp
		if not vp.size_changed.is_connected(_sync_panel_layout):
			vp.size_changed.connect(_sync_panel_layout)


func _disconnect_viewport_resize() -> void:
	if _tracked_viewport != null and is_instance_valid(_tracked_viewport):
		if _tracked_viewport.size_changed.is_connected(_sync_panel_layout):
			_tracked_viewport.size_changed.disconnect(_sync_panel_layout)
	_tracked_viewport = null


func _mark_input_handled() -> void:
	var vp := get_viewport()
	if vp != null:
		vp.set_input_as_handled()
