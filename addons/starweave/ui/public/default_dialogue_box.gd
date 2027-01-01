# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name DefaultDialogueBox
extends CanvasLayer
## L4 官方默认原生对话框组件（可选、可修改、可整体替换，零特定剧情或素材耦合）。
## 严格遵循 DialogueService 的 &"dialogue" 焦点契约，支持键盘、手柄、默认虚拟摇杆与鼠标/直接触摸点击，
## 可通过 Inspector、Godot Theme、场景继承或整体替换定制表现。

const _DIALOGUE_CONTEXT := &"dialogue"

## 是否允许玩家在对话期间按取消键主动调用 DialogueService.cancel_dialogue() 退出对话。
@export var allow_cancel_action: bool = false
@export var continue_button_text: String = "继续 (Z)"
@export var continue_hint_text: String = "Z / Enter / 点击 继续"
@export var choice_hint_text: String = "↑↓ 或摇杆选择 · Z / 点击确认"

var _dialogue: DialogueService = null
var _input: InputActionService = null
var _focus: FocusStackService = null
var _repeater: MenuAxisRepeater = MenuAxisRepeater.new()

var _current_line: DialogueLineView = null
var _selected_slot: int = -1
var _choice_buttons: Array[Button] = []
var _inset_left: float = 0.0
var _inset_right: float = 0.0
var _tracked_viewport: Viewport = null

@onready var _panel: PanelContainer = $Root/DialogPanel
@onready var _speaker_label: Label = $Root/DialogPanel/Margin/VBox/SpeakerLabel
@onready var _body_label: Label = $Root/DialogPanel/Margin/VBox/BodyLabel
@onready var _choices_box: VBoxContainer = $Root/DialogPanel/Margin/VBox/ChoicesBox
@onready var _hint_row: HBoxContainer = $Root/DialogPanel/Margin/VBox/HintRow
@onready var _hint_label: Label = $Root/DialogPanel/Margin/VBox/HintRow/HintLabel
@onready var _continue_button: Button = $Root/DialogPanel/Margin/VBox/HintRow/ContinueButton


func _ready() -> void:
	_continue_button.focus_mode = Control.FOCUS_NONE
	if not continue_button_text.is_empty():
		_continue_button.text = continue_button_text
	_continue_button.pressed.connect(_on_continue_pressed)
	_apply_panel_insets()
	if _dialogue != null and is_instance_valid(_dialogue) and _dialogue.is_active():
		var cur := _current_line if _current_line != null else _dialogue.get_current_line()
		if cur != null:
			_on_line_presented(cur)
			return
	visible = false


func _enter_tree() -> void:
	if _tracked_viewport != null and is_instance_valid(_tracked_viewport):
		if _tracked_viewport.size_changed.is_connected(_apply_panel_insets):
			_tracked_viewport.size_changed.disconnect(_apply_panel_insets)
	_tracked_viewport = get_viewport()
	if _tracked_viewport != null and is_instance_valid(_tracked_viewport):
		if not _tracked_viewport.size_changed.is_connected(_apply_panel_insets):
			_tracked_viewport.size_changed.connect(_apply_panel_insets)
	_apply_panel_insets()


func _exit_tree() -> void:
	if _tracked_viewport != null and is_instance_valid(_tracked_viewport):
		if _tracked_viewport.size_changed.is_connected(_apply_panel_insets):
			_tracked_viewport.size_changed.disconnect(_apply_panel_insets)
	_tracked_viewport = null
	unbind()


func bind(dialogue: DialogueService, input: InputActionService, focus: FocusStackService) -> void:
	unbind()
	_dialogue = dialogue
	_input = input
	_focus = focus
	if _dialogue != null and is_instance_valid(_dialogue):
		_dialogue.line_presented.connect(_on_line_presented)
		_dialogue.dialogue_ended.connect(_on_dialogue_ended)
	if _input != null and is_instance_valid(_input):
		_input.action_pressed.connect(_on_action_pressed)
		_input.move_vector_changed.connect(_on_move_vector_changed)
	if _focus != null and is_instance_valid(_focus):
		_focus.active_context_changed.connect(_on_focus_context_changed)
	if _dialogue != null and is_instance_valid(_dialogue) and _dialogue.is_active():
		var cur := _dialogue.get_current_line()
		if cur != null:
			_on_line_presented(cur)


func unbind() -> void:
	if _dialogue != null and is_instance_valid(_dialogue):
		if _dialogue.line_presented.is_connected(_on_line_presented):
			_dialogue.line_presented.disconnect(_on_line_presented)
		if _dialogue.dialogue_ended.is_connected(_on_dialogue_ended):
			_dialogue.dialogue_ended.disconnect(_on_dialogue_ended)
	if _input != null and is_instance_valid(_input):
		if _input.action_pressed.is_connected(_on_action_pressed):
			_input.action_pressed.disconnect(_on_action_pressed)
		if _input.move_vector_changed.is_connected(_on_move_vector_changed):
			_input.move_vector_changed.disconnect(_on_move_vector_changed)
	if _focus != null and is_instance_valid(_focus):
		if _focus.active_context_changed.is_connected(_on_focus_context_changed):
			_focus.active_context_changed.disconnect(_on_focus_context_changed)
	_dialogue = null
	_input = null
	_focus = null
	_clear_view()


func get_selected_choice_slot() -> int:
	return _selected_slot


## 可选：为左右虚拟触控或异形屏安全区预留水平内边距（像素），零参数时恢复默认全宽样式。
func set_horizontal_insets(left_px: float, right_px: float) -> void:
	_inset_left = maxf(0.0, left_px) if is_finite(left_px) else 0.0
	_inset_right = maxf(0.0, right_px) if is_finite(right_px) else 0.0
	_apply_panel_insets()


func _apply_panel_insets() -> void:
	if not is_node_ready() or not is_instance_valid(_panel):
		return
	var vp := get_viewport()
	var vp_w := vp.get_visible_rect().size.x if vp != null else 640.0
	var left_pad := maxf(24.0, _inset_left)
	var right_pad := maxf(24.0, _inset_right)
	if vp_w - left_pad - right_pad < 220.0:
		var fallback := maxf(8.0, (vp_w - 220.0) * 0.5)
		left_pad = fallback
		right_pad = fallback
	_panel.offset_left = left_pad
	_panel.offset_right = -right_pad


func _can_accept_dialogue_input() -> bool:
	if not is_inside_tree() or not visible or _dialogue == null or not is_instance_valid(_dialogue) or not _dialogue.is_active():
		return false
	if _input != null and is_instance_valid(_input) and not _input.is_accepting_input():
		return false
	if _focus != null and is_instance_valid(_focus) and _focus.get_active_context() != _DIALOGUE_CONTEXT:
		return false
	return true


func _on_line_presented(line: DialogueLineView) -> void:
	_repeater.reset()
	_current_line = line
	_selected_slot = _find_first_enabled_slot(line)
	visible = true
	if not is_node_ready():
		return
	_speaker_label.text = line.speaker
	_speaker_label.visible = not line.speaker.is_empty()
	_body_label.text = line.text
	_rebuild_choice_buttons(line)
	_refresh_choice_highlight()


func _on_dialogue_ended(_dialogue_id: String) -> void:
	_clear_view()


func _on_focus_context_changed(_prev: StringName, _cur: StringName) -> void:
	_repeater.reset()


func _on_action_pressed(action: StringName, context: StringName) -> void:
	if context != _DIALOGUE_CONTEXT or not _can_accept_dialogue_input():
		return
	var line := _current_line if _current_line != null else _dialogue.get_current_line()
	if line == null:
		return
	if allow_cancel_action and action == InputActionService.ACTION_CANCEL:
		_dialogue.cancel_dialogue()
		return
	if line.has_choices():
		if action == InputActionService.ACTION_MOVE_UP or action == InputActionService.ACTION_MOVE_LEFT:
			_step_choice(-1)
		elif action == InputActionService.ACTION_MOVE_DOWN or action == InputActionService.ACTION_MOVE_RIGHT:
			_step_choice(1)
		elif action == InputActionService.ACTION_CONFIRM:
			_confirm_selected_choice()
	elif action == InputActionService.ACTION_CONFIRM:
		_dialogue.advance(-1)


func _on_move_vector_changed(vec: Vector2, context: StringName) -> void:
	if context != _DIALOGUE_CONTEXT or not _can_accept_dialogue_input():
		_repeater.reset()
		return
	var step: Vector2i = _repeater.consume_move_vector(vec, _input)
	if step == Vector2i.ZERO:
		return
	if _current_line != null and _current_line.has_choices():
		if step.y < 0 or step.x < 0:
			_step_choice(-1)
		elif step.y > 0 or step.x > 0:
			_step_choice(1)


func _on_continue_pressed() -> void:
	if not _can_accept_dialogue_input():
		return
	if _current_line != null and not _current_line.has_choices():
		_dialogue.advance(-1)


func _on_choice_button_pressed(slot: int) -> void:
	if not _can_accept_dialogue_input():
		return
	if _current_line == null or slot < 0 or slot >= _current_line.choices.size():
		return
	if not bool(_current_line.choices[slot].get("enabled", true)):
		return
	_selected_slot = slot
	_confirm_selected_choice()


func _confirm_selected_choice() -> void:
	if _current_line == null or _selected_slot < 0 or _selected_slot >= _current_line.choices.size():
		return
	var ch := _current_line.choices[_selected_slot]
	if not bool(ch.get("enabled", true)):
		return
	var choice_index := int(ch.get("index", _selected_slot))
	_dialogue.advance(choice_index)


func _step_choice(delta: int) -> void:
	if _current_line == null or _current_line.choices.is_empty():
		return
	var count := _current_line.choices.size()
	var base := _selected_slot if (_selected_slot >= 0 and _selected_slot < count) else 0
	for step in range(1, count + 1):
		var idx := posmod(base + delta * step, count)
		if bool(_current_line.choices[idx].get("enabled", true)):
			_selected_slot = idx
			_refresh_choice_highlight()
			return


func _rebuild_choice_buttons(line: DialogueLineView) -> void:
	for child in _choices_box.get_children():
		_choices_box.remove_child(child)
		child.queue_free()
	_choice_buttons.clear()

	if not line.has_choices():
		_choices_box.visible = false
		_continue_button.visible = true
		_hint_label.text = continue_hint_text
		return

	_choices_box.visible = true
	_continue_button.visible = false
	_hint_label.text = choice_hint_text
	for i in range(line.choices.size()):
		var ch := line.choices[i]
		var btn := Button.new()
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.focus_mode = Control.FOCUS_NONE
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		btn.add_theme_font_size_override(&"font_size", 12)
		var is_enabled := bool(ch.get("enabled", true))
		btn.disabled = not is_enabled
		var slot := i
		btn.pressed.connect(func() -> void: _on_choice_button_pressed(slot))
		_choices_box.add_child(btn)
		_choice_buttons.append(btn)


func _refresh_choice_highlight() -> void:
	if _current_line == null:
		return
	for i in range(_choice_buttons.size()):
		if i >= _current_line.choices.size():
			break
		var ch := _current_line.choices[i]
		var raw_text := String(ch.get("text", ""))
		var is_enabled := bool(ch.get("enabled", true))
		var prefix := "▶ " if (i == _selected_slot and is_enabled) else "   "
		_choice_buttons[i].text = prefix + raw_text


func _clear_view() -> void:
	_repeater.reset()
	_current_line = null
	_selected_slot = -1
	visible = false
	if is_instance_valid(_choices_box):
		for child in _choices_box.get_children():
			_choices_box.remove_child(child)
			child.queue_free()
	_choice_buttons.clear()


static func _find_first_enabled_slot(line: DialogueLineView) -> int:
	if line == null:
		return -1
	for i in range(line.choices.size()):
		if bool(line.choices[i].get("enabled", true)):
			return i
	return -1
