# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends CanvasLayer
## 沙盒专属 HUD、标题覆盖层、战败界面与启动故障/安全模式引导层。
## 标题与战败状态文案均内置原生 ScrollContainer，支持鼠标滚轮、触屏拖动与键盘/手柄滚动，
## 确保小视口（640×360 / 844×390）展示多包恢复说明或启动故障时，全部按钮始终留在可视区域内。

const _LICENSE_TEXTS := preload("res://samples/sandbox/ui/sandbox_license_texts.gd")

const _TITLE_CONTEXT := &"title"
const _DEFEAT_CONTEXT := &"defeat"
const _TITLE_ITEM_COUNT := 3
const _SCROLL_STEP_PX := 36
const _STATUS_TEXT_COLOR := Color(1.0, 0.72, 0.55, 1.0)
const _LICENSE_TEXT_COLOR := Color(0.9, 0.93, 0.98, 1.0)

signal new_game_requested()
signal title_load_requested()
signal safe_mode_requested()
signal menu_button_pressed()
signal touch_toggle_button_pressed()
signal defeat_respawn_requested()
signal defeat_load_requested()

var _input_svc: InputActionService = null
var _focus: FocusStackService = null
var _repeater: MenuAxisRepeater = MenuAxisRepeater.new()
var _tracked_viewport: Viewport = null

var _title_token: int = 0
var _title_index: int = 0
var _title_has_save: bool = false
var _boot_error_mode: bool = false
var _boot_allow_safe_mode: bool = false
var _license_view_mode: bool = false
var _license_section_index: int = 0
var _license_page_index: int = 0
var _license_section_cache: Dictionary = {}
var _saved_title_status: String = ""
var _defeat_token: int = 0
var _defeat_index: int = 0
var _toast_timer: float = 0.0

var _drag_scroll: ScrollContainer = null
var _drag_index: int = -1
var _drag_last_y: float = 0.0
var _overlay_left_inset: float = 0.0
var _overlay_right_inset: float = 0.0
var _deferred_layout_pending: bool = false

@onready var _hud_bar: PanelContainer = $Root/TopHudBar
@onready var _stats_label: Label = $Root/TopHudBar/HudMargin/HudRow/StatsLabel
@onready var _quest_label: Label = $Root/TopHudBar/HudMargin/HudRow/QuestLabel
@onready var _touch_btn: Button = $Root/TopHudBar/HudMargin/HudRow/TouchButton
@onready var _menu_btn: Button = $Root/TopHudBar/HudMargin/HudRow/MenuButton
@onready var _toast_panel: PanelContainer = $Root/ToastPanel
@onready var _toast_label: Label = $Root/ToastPanel/ToastMargin/ToastLabel

@onready var _title_backdrop: ColorRect = $Root/TitleBackdrop
@onready var _title_panel: PanelContainer = $Root/TitleOverlay
@onready var _title_heading: Label = $Root/TitleOverlay/TitleMargin/TitleVBox/TitleHeading
@onready var _title_subtitle: Label = $Root/TitleOverlay/TitleMargin/TitleVBox/TitleSubtitle
@onready var _license_tabs_row: GridContainer = $Root/TitleOverlay/TitleMargin/TitleVBox/LicenseTabsRow
@onready var _license_tab_btns: Array[Button] = [
	$Root/TitleOverlay/TitleMargin/TitleVBox/LicenseTabsRow/TabProjectBtn,
	$Root/TitleOverlay/TitleMargin/TitleVBox/LicenseTabsRow/TabTermsBtn,
	$Root/TitleOverlay/TitleMargin/TitleVBox/LicenseTabsRow/TabAssetsBtn,
	$Root/TitleOverlay/TitleMargin/TitleVBox/LicenseTabsRow/TabGodotBtn,
]
@onready var _title_status_scroll: ScrollContainer = $Root/TitleOverlay/TitleMargin/TitleVBox/TitleStatusScroll
@onready var _title_status_label: Label = $Root/TitleOverlay/TitleMargin/TitleVBox/TitleStatusScroll/TitleStatus
@onready var _title_scroll_hint: Label = $Root/TitleOverlay/TitleMargin/TitleVBox/TitleScrollHint
@onready var _title_new_btn: Button = $Root/TitleOverlay/TitleMargin/TitleVBox/StartButton
@onready var _title_load_btn: Button = $Root/TitleOverlay/TitleMargin/TitleVBox/LoadButton
@onready var _title_licenses_btn: Button = $Root/TitleOverlay/TitleMargin/TitleVBox/LicensesButton
@onready var _license_nav_row: HBoxContainer = $Root/TitleOverlay/TitleMargin/TitleVBox/LicenseNavRow
@onready var _license_prev_btn: Button = $Root/TitleOverlay/TitleMargin/TitleVBox/LicenseNavRow/PrevPageBtn
@onready var _license_page_label: Label = $Root/TitleOverlay/TitleMargin/TitleVBox/LicenseNavRow/PageInfoLabel
@onready var _license_next_btn: Button = $Root/TitleOverlay/TitleMargin/TitleVBox/LicenseNavRow/NextPageBtn
@onready var _license_back_btn: Button = $Root/TitleOverlay/TitleMargin/TitleVBox/LicenseNavRow/BackTitleBtn
@onready var _title_safe_btn: Button = $Root/TitleOverlay/TitleMargin/TitleVBox/SafeModeButton
@onready var _title_hint: Label = $Root/TitleOverlay/TitleMargin/TitleVBox/TitleHint

@onready var _defeat_backdrop: ColorRect = $Root/DefeatBackdrop
@onready var _defeat_panel: PanelContainer = $Root/DefeatOverlay
@onready var _defeat_heading: Label = $Root/DefeatOverlay/DefeatMargin/DefeatVBox/DefeatHeading
@onready var _defeat_status_scroll: ScrollContainer = $Root/DefeatOverlay/DefeatMargin/DefeatVBox/DefeatStatusScroll
@onready var _defeat_status_label: Label = $Root/DefeatOverlay/DefeatMargin/DefeatVBox/DefeatStatusScroll/DefeatStatus
@onready var _defeat_scroll_hint: Label = $Root/DefeatOverlay/DefeatMargin/DefeatVBox/DefeatScrollHint
@onready var _defeat_respawn_btn: Button = $Root/DefeatOverlay/DefeatMargin/DefeatVBox/RespawnButton
@onready var _defeat_load_btn: Button = $Root/DefeatOverlay/DefeatMargin/DefeatVBox/DefeatLoadButton


func _ready() -> void:
	for b in [
		_touch_btn,
		_menu_btn,
		_title_new_btn,
		_title_load_btn,
		_title_licenses_btn,
		_license_prev_btn,
		_license_next_btn,
		_license_back_btn,
		_title_safe_btn,
		_defeat_respawn_btn,
		_defeat_load_btn,
	]:
		b.focus_mode = Control.FOCUS_NONE
	for i in range(_license_tab_btns.size()):
		var tab_btn := _license_tab_btns[i]
		tab_btn.focus_mode = Control.FOCUS_NONE
		tab_btn.pressed.connect(_on_license_tab_pressed.bind(i))
	_touch_btn.pressed.connect(func() -> void: touch_toggle_button_pressed.emit())
	_menu_btn.pressed.connect(func() -> void: menu_button_pressed.emit())
	_title_new_btn.pressed.connect(func() -> void:
		if _is_title_menu_controllable():
			new_game_requested.emit()
	)
	_title_load_btn.pressed.connect(func() -> void:
		if _is_title_menu_controllable():
			title_load_requested.emit()
	)
	_title_licenses_btn.pressed.connect(func() -> void:
		if _is_title_menu_controllable():
			open_licenses_view(0)
	)
	_license_prev_btn.pressed.connect(func() -> void:
		if _is_license_view_controllable():
			_step_license_page(-1)
	)
	_license_next_btn.pressed.connect(func() -> void:
		if _is_license_view_controllable():
			_step_license_page(1)
	)
	_license_back_btn.pressed.connect(func() -> void:
		if _is_license_view_controllable():
			close_licenses_view()
	)
	_title_safe_btn.pressed.connect(func() -> void:
		if _boot_error_mode and _boot_allow_safe_mode and _title_panel.visible:
			safe_mode_requested.emit()
	)
	_defeat_respawn_btn.pressed.connect(func() -> void:
		if _is_defeat_controllable():
			defeat_respawn_requested.emit()
	)
	_defeat_load_btn.pressed.connect(func() -> void:
		if _is_defeat_controllable():
			defeat_load_requested.emit()
	)
	_title_status_scroll.gui_input.connect(_on_scroll_gui_input.bind(_title_status_scroll, _title_status_label))
	_defeat_status_scroll.gui_input.connect(_on_scroll_gui_input.bind(_defeat_status_scroll, _defeat_status_label))
	_toast_panel.visible = false
	_title_backdrop.visible = false
	_title_panel.visible = false
	_license_tabs_row.visible = false
	_license_nav_row.visible = false
	_defeat_backdrop.visible = false
	_defeat_panel.visible = false
	_connect_viewport_resize()


func _enter_tree() -> void:
	_connect_viewport_resize()


func _exit_tree() -> void:
	_deferred_layout_pending = false
	_disconnect_viewport_resize()
	_reset_drag_state()
	_license_section_cache.clear()
	hide_title()
	hide_defeat()
	unbind()


func _process(delta: float) -> void:
	if _toast_timer > 0.0:
		_toast_timer -= delta
		if _toast_timer <= 0.0:
			_toast_panel.visible = false


func _input(event: InputEvent) -> void:
	if not is_node_ready() or not (event is InputEventKey):
		return
	var kev := event as InputEventKey
	if not kev.pressed or kev.echo:
		return
	# 启动故障界面可能在 runtime.input 尚未成功启动时展示，因此直接用原生按键支持滚动阅读与安全模式确认
	if _boot_error_mode and _title_panel.visible:
		if _matches_key(kev, KEY_PAGEUP):
			_scroll_page(_title_status_scroll, _title_status_label, -1)
			_mark_input_handled()
		elif _matches_key(kev, KEY_PAGEDOWN):
			_scroll_page(_title_status_scroll, _title_status_label, 1)
			_mark_input_handled()
		elif _matches_key(kev, KEY_UP) or _matches_key(kev, KEY_LEFT):
			_scroll_delta(_title_status_scroll, _title_status_label, -_SCROLL_STEP_PX)
			_mark_input_handled()
		elif _matches_key(kev, KEY_DOWN) or _matches_key(kev, KEY_RIGHT):
			_scroll_delta(_title_status_scroll, _title_status_label, _SCROLL_STEP_PX)
			_mark_input_handled()
		elif _boot_allow_safe_mode and (_matches_key(kev, KEY_ENTER) or _matches_key(kev, KEY_KP_ENTER) or _matches_key(kev, KEY_Z) or _matches_key(kev, KEY_SPACE)):
			safe_mode_requested.emit()
			_mark_input_handled()
		return

	if _is_license_view_controllable():
		if _matches_key(kev, KEY_PAGEUP):
			_scroll_page(_title_status_scroll, _title_status_label, -1)
			_mark_input_handled()
		elif _matches_key(kev, KEY_PAGEDOWN):
			_scroll_page(_title_status_scroll, _title_status_label, 1)
			_mark_input_handled()
		elif _input_svc == null and (_matches_key(kev, KEY_ESCAPE) or _matches_key(kev, KEY_X)):
			close_licenses_view()
			_mark_input_handled()
		return

	if _is_title_menu_controllable() and _can_scroll(_title_status_scroll, _title_status_label):
		if _matches_key(kev, KEY_PAGEUP):
			_scroll_page(_title_status_scroll, _title_status_label, -1)
			_mark_input_handled()
		elif _matches_key(kev, KEY_PAGEDOWN):
			_scroll_page(_title_status_scroll, _title_status_label, 1)
			_mark_input_handled()
		return

	if _is_defeat_controllable() and _can_scroll(_defeat_status_scroll, _defeat_status_label):
		if _matches_key(kev, KEY_PAGEUP):
			_scroll_page(_defeat_status_scroll, _defeat_status_label, -1)
			_mark_input_handled()
		elif _matches_key(kev, KEY_PAGEDOWN):
			_scroll_page(_defeat_status_scroll, _defeat_status_label, 1)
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
	_reset_drag_state()
	hide_title()
	hide_defeat()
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


func update_hud(map_label: String, hp: int, max_hp: int, gold: int, herbs: int, objective: String, vc_visible: bool) -> void:
	_stats_label.text = "%s  |  HP %d/%d  |  金币 %d  |  药草 %d" % [map_label, hp, max_hp, gold, herbs]
	_quest_label.text = "目标：%s" % objective
	_touch_btn.text = "触控:开" if vc_visible else "触控:关"


## 按当前虚拟触控状态与逻辑安全区调整顶栏范围：触控开启时隐藏冗余 HUD 菜单键并让出右上虚拟 C 键区域。
func apply_virtual_controls_layout(vc_visible: bool, safe_rect: Rect2, menu_btn_rect: Rect2) -> void:
	if not is_node_ready() or not is_instance_valid(_hud_bar):
		return
	var vp := get_viewport()
	var vp_size := vp.get_visible_rect().size if vp != null else Vector2(640.0, 360.0)
	var left_edge := maxf(6.0, safe_rect.position.x + 6.0) if safe_rect.size.x > 0.0 else 6.0
	var top_edge := maxf(6.0, safe_rect.position.y + 6.0) if safe_rect.size.y > 0.0 else 6.0
	var right_edge := (safe_rect.end.x - 6.0) if safe_rect.size.x > 0.0 else (vp_size.x - 6.0)
	if vc_visible and menu_btn_rect.size.x > 0.0:
		_menu_btn.visible = false
		right_edge = minf(right_edge, menu_btn_rect.position.x - 8.0)
	else:
		_menu_btn.visible = true
	right_edge = maxf(left_edge + 200.0, right_edge)
	_hud_bar.offset_left = left_edge
	_hud_bar.offset_top = top_edge
	_hud_bar.offset_right = right_edge - vp_size.x
	_hud_bar.offset_bottom = top_edge + 30.0
	if is_instance_valid(_toast_panel):
		_toast_panel.offset_left = maxf(left_edge + 24.0, vp_size.x * 0.08)
		_toast_panel.offset_right = -maxf(vp_size.x - right_edge + 24.0, vp_size.x * 0.08)
		_toast_panel.offset_top = top_edge + 36.0
		_sync_toast_height()
	_sync_overlays_layout()
	_schedule_overlays_layout()


## 同步覆盖层水平安全边距（虚拟触控开启时让标题与战败界面避开左右摇杆和动作键）。
func set_overlay_horizontal_insets(left_px: float, right_px: float) -> void:
	var nl := maxf(0.0, left_px)
	var nr := maxf(0.0, right_px)
	if is_equal_approx(_overlay_left_inset, nl) and is_equal_approx(_overlay_right_inset, nr):
		return
	_overlay_left_inset = nl
	_overlay_right_inset = nr
	_sync_overlays_layout()
	_schedule_overlays_layout()


func get_last_toast_text() -> String:
	return _toast_label.text if is_node_ready() and is_instance_valid(_toast_label) else ""


func get_stats_text() -> String:
	return _stats_label.text if is_node_ready() and is_instance_valid(_stats_label) else ""


func get_title_status_text() -> String:
	return _title_status_label.text if is_node_ready() and is_instance_valid(_title_status_label) else ""


func get_defeat_status_text() -> String:
	return _defeat_status_label.text if is_node_ready() and is_instance_valid(_defeat_status_label) else ""


func is_boot_error_visible() -> bool:
	return _boot_error_mode and _title_panel.visible


func is_safe_mode_button_visible() -> bool:
	return is_node_ready() and is_instance_valid(_title_safe_btn) and _title_safe_btn.visible


func is_licenses_view_open() -> bool:
	return _license_view_mode and _title_panel.visible and not _boot_error_mode


func get_title_selected_index() -> int:
	return _title_index


func get_license_section_index() -> int:
	return _license_section_index


func get_license_page_index() -> int:
	return _license_page_index


func get_license_page_count() -> int:
	var sec := _get_license_section(_license_section_index)
	var pages: PackedStringArray = sec["pages"]
	return pages.size()


func set_hud_visible(show_bar: bool) -> void:
	_hud_bar.visible = show_bar


func show_toast(message: String, duration_sec: float = 3.0) -> void:
	_toast_label.text = message
	_toast_panel.visible = not message.is_empty()
	_toast_timer = maxf(0.5, duration_sec)
	if _toast_panel.visible:
		_sync_toast_height()
		call_deferred("_sync_toast_height")


func show_title(status_msg: String = "", has_save: bool = false) -> void:
	_boot_error_mode = false
	_boot_allow_safe_mode = false
	_license_view_mode = false
	_saved_title_status = status_msg
	if _title_token <= 0 and _focus != null and is_instance_valid(_focus):
		var tok := _focus.push_context(_TITLE_CONTEXT, self)
		if tok <= 0:
			return
		_title_token = tok
	_title_index = 0
	_title_has_save = has_save
	_repeater.reset()
	_reset_drag_state()
	_apply_main_title_chrome(status_msg)
	_title_backdrop.visible = true
	_title_panel.visible = true
	_title_status_scroll.scroll_vertical = 0
	_refresh_title_buttons()
	_sync_overlays_layout()
	_schedule_overlays_layout()


## 打开标题页内嵌「许可与声明」只读视图（复用既有 TitleOverlay 与 &"title" 焦点上下文）。
func open_licenses_view(section_idx: int = 0) -> void:
	if not is_node_ready() or _boot_error_mode or not _title_panel.visible:
		return
	if not _license_view_mode:
		_saved_title_status = _title_status_label.text
	_license_view_mode = true
	_title_index = 2
	_license_section_index = clampi(section_idx, 0, _LICENSE_TEXTS.SECTION_TITLES.size() - 1)
	_license_page_index = 0
	_repeater.reset()
	_reset_drag_state()
	_title_heading.text = "许可与声明"
	_title_subtitle.text = "离线只读 · 可切换分段与分页浏览项目许可、素材声明及 Godot 运行时第三方正文"
	_title_new_btn.visible = false
	_title_load_btn.visible = false
	_title_licenses_btn.visible = false
	_title_safe_btn.visible = false
	_license_tabs_row.visible = true
	_license_nav_row.visible = true
	_title_status_label.add_theme_color_override("font_color", _LICENSE_TEXT_COLOR)
	_title_hint.text = "操作：↑↓/PgUp/PgDn/滚轮/拖动阅读 · ←→ 翻页 · Z 切换分段 · X/Esc 返回标题"
	_render_current_license_page()


## 关闭「许可与声明」只读视图，返回主标题并恢复原状态提示与光标位置（零穿透）。
func close_licenses_view() -> void:
	if not _license_view_mode:
		return
	_license_view_mode = false
	_title_index = 2
	_repeater.reset()
	_reset_drag_state()
	_apply_main_title_chrome(_saved_title_status)
	_title_status_scroll.scroll_vertical = 0
	_refresh_title_buttons()
	_sync_overlays_layout()
	_schedule_overlays_layout()


## 展示启动期故障诊断界面（不依赖 runtime.input，支持鼠标/触控/键盘滚动与可选纯第一方安全模式入口）。
func show_boot_error(heading: String, detail_msg: String, allow_safe_mode: bool) -> void:
	hide_defeat()
	set_hud_visible(false)
	_boot_error_mode = true
	_boot_allow_safe_mode = allow_safe_mode
	_license_view_mode = false
	_repeater.reset()
	_reset_drag_state()
	_title_heading.text = heading
	_title_subtitle.text = "启动已中止以保护原有进度与存档，请根据下方诊断处理后重启游戏："
	_title_new_btn.visible = false
	_title_load_btn.visible = false
	_title_licenses_btn.visible = false
	_license_tabs_row.visible = false
	_license_nav_row.visible = false
	_title_safe_btn.visible = allow_safe_mode
	_title_status_label.add_theme_color_override("font_color", _STATUS_TEXT_COLOR)
	_title_hint.text = (
		"可按 ↑/↓/←/→/PgUp/PgDn/滚轮阅读完整诊断，按 Enter/Z 或点击按钮进入只读安全模式。"
		if allow_safe_mode
		else "可按 ↑/↓/←/→/PgUp/PgDn/滚轮阅读完整诊断，请修复故障后重新启动。"
	)
	_title_backdrop.visible = true
	_title_panel.visible = true
	_title_status_label.text = detail_msg
	_title_status_scroll.scroll_vertical = 0
	_sync_overlays_layout()
	_schedule_overlays_layout()


func set_title_has_save(has_save: bool) -> void:
	_title_has_save = has_save
	if is_node_ready() and is_instance_valid(_title_load_btn):
		_refresh_title_buttons()


func set_title_status(status_msg: String) -> void:
	_saved_title_status = status_msg
	if _license_view_mode:
		return
	var changed := (_title_status_label.text != status_msg)
	_title_status_label.text = status_msg
	if changed:
		_title_status_scroll.scroll_vertical = 0
	_sync_overlays_layout()
	_schedule_overlays_layout()


func hide_title() -> void:
	_boot_error_mode = false
	_boot_allow_safe_mode = false
	_license_view_mode = false
	_saved_title_status = ""
	if is_node_ready():
		_title_backdrop.visible = false
		_title_panel.visible = false
		_license_tabs_row.visible = false
		_license_nav_row.visible = false
		_title_safe_btn.visible = false
	_repeater.reset()
	_reset_drag_state()
	var tok := _title_token
	_title_token = 0
	if tok > 0 and _focus != null and is_instance_valid(_focus):
		_focus.pop_token(tok)


func is_title_visible() -> bool:
	return _title_panel.visible and not _boot_error_mode


func show_defeat(status_msg: String = "你在战斗中倒下了。选择恢复方式：") -> void:
	if _defeat_token <= 0 and _focus != null and is_instance_valid(_focus):
		var tok := _focus.push_context(_DEFEAT_CONTEXT, self)
		if tok <= 0:
			return
		_defeat_token = tok
	_defeat_index = 0
	_repeater.reset()
	_reset_drag_state()
	_defeat_backdrop.visible = true
	_defeat_panel.visible = true
	_defeat_status_label.text = status_msg
	_defeat_status_scroll.scroll_vertical = 0
	_refresh_defeat_buttons()
	_sync_overlays_layout()
	_schedule_overlays_layout()


func set_defeat_status(status_msg: String) -> void:
	var changed := (_defeat_status_label.text != status_msg)
	_defeat_status_label.text = status_msg
	if changed:
		_defeat_status_scroll.scroll_vertical = 0
	_sync_overlays_layout()
	_schedule_overlays_layout()


func hide_defeat() -> void:
	if is_node_ready():
		_defeat_backdrop.visible = false
		_defeat_panel.visible = false
	_repeater.reset()
	_reset_drag_state()
	var tok := _defeat_token
	_defeat_token = 0
	if tok > 0 and _focus != null and is_instance_valid(_focus):
		_focus.pop_token(tok)


func is_defeat_visible() -> bool:
	return _defeat_panel.visible


func _is_title_controllable() -> bool:
	if _boot_error_mode or not _title_panel.visible:
		return false
	if _input_svc != null and is_instance_valid(_input_svc) and not _input_svc.is_accepting_input():
		return false
	return _focus == null or not is_instance_valid(_focus) or _focus.get_active_context() == _TITLE_CONTEXT


func _is_title_menu_controllable() -> bool:
	return _is_title_controllable() and not _license_view_mode


func _is_license_view_controllable() -> bool:
	return _is_title_controllable() and _license_view_mode


func _is_defeat_controllable() -> bool:
	if not _defeat_panel.visible:
		return false
	if _input_svc != null and is_instance_valid(_input_svc) and not _input_svc.is_accepting_input():
		return false
	return _focus == null or not is_instance_valid(_focus) or _focus.get_active_context() == _DEFEAT_CONTEXT


func _on_focus_context_changed(_prev: StringName, _cur: StringName) -> void:
	_repeater.reset()


func _on_action_pressed(action: StringName, context: StringName) -> void:
	if context == _TITLE_CONTEXT and _is_license_view_controllable():
		if action == InputActionService.ACTION_CANCEL or action == InputActionService.ACTION_MENU:
			close_licenses_view()
		elif action == InputActionService.ACTION_MOVE_UP:
			_scroll_delta(_title_status_scroll, _title_status_label, -_SCROLL_STEP_PX)
		elif action == InputActionService.ACTION_MOVE_DOWN:
			_scroll_delta(_title_status_scroll, _title_status_label, _SCROLL_STEP_PX)
		elif action == InputActionService.ACTION_MOVE_LEFT:
			_step_license_page(-1)
		elif action == InputActionService.ACTION_MOVE_RIGHT:
			_step_license_page(1)
		elif action == InputActionService.ACTION_CONFIRM:
			_select_license_section(posmod(_license_section_index + 1, _LICENSE_TEXTS.SECTION_TITLES.size()))
		return
	if context == _TITLE_CONTEXT and _is_title_menu_controllable():
		if action == InputActionService.ACTION_MOVE_UP:
			_title_index = posmod(_title_index - 1, _TITLE_ITEM_COUNT)
			_refresh_title_buttons()
		elif action == InputActionService.ACTION_MOVE_DOWN:
			_title_index = posmod(_title_index + 1, _TITLE_ITEM_COUNT)
			_refresh_title_buttons()
		elif action == InputActionService.ACTION_MOVE_LEFT:
			if _can_scroll(_title_status_scroll, _title_status_label):
				_scroll_delta(_title_status_scroll, _title_status_label, -_SCROLL_STEP_PX)
			else:
				_title_index = posmod(_title_index - 1, _TITLE_ITEM_COUNT)
				_refresh_title_buttons()
		elif action == InputActionService.ACTION_MOVE_RIGHT:
			if _can_scroll(_title_status_scroll, _title_status_label):
				_scroll_delta(_title_status_scroll, _title_status_label, _SCROLL_STEP_PX)
			else:
				_title_index = posmod(_title_index + 1, _TITLE_ITEM_COUNT)
				_refresh_title_buttons()
		elif action == InputActionService.ACTION_CONFIRM:
			match _title_index:
				0:
					new_game_requested.emit()
				1:
					title_load_requested.emit()
				2:
					open_licenses_view(0)
		return
	if context == _DEFEAT_CONTEXT and _is_defeat_controllable():
		if action == InputActionService.ACTION_MOVE_UP or action == InputActionService.ACTION_MOVE_DOWN:
			_defeat_index = 1 - _defeat_index
			_refresh_defeat_buttons()
		elif action == InputActionService.ACTION_MOVE_LEFT:
			if _can_scroll(_defeat_status_scroll, _defeat_status_label):
				_scroll_delta(_defeat_status_scroll, _defeat_status_label, -_SCROLL_STEP_PX)
			else:
				_defeat_index = 1 - _defeat_index
				_refresh_defeat_buttons()
		elif action == InputActionService.ACTION_MOVE_RIGHT:
			if _can_scroll(_defeat_status_scroll, _defeat_status_label):
				_scroll_delta(_defeat_status_scroll, _defeat_status_label, _SCROLL_STEP_PX)
			else:
				_defeat_index = 1 - _defeat_index
				_refresh_defeat_buttons()
		elif action == InputActionService.ACTION_CONFIRM:
			if _defeat_index == 0:
				defeat_respawn_requested.emit()
			else:
				defeat_load_requested.emit()


func _on_move_vector_changed(vec: Vector2, context: StringName) -> void:
	if context == _TITLE_CONTEXT and _is_license_view_controllable():
		var step_l := _repeater.consume_move_vector(vec, _input_svc)
		if step_l.y != 0:
			_scroll_delta(_title_status_scroll, _title_status_label, _SCROLL_STEP_PX if step_l.y > 0 else -_SCROLL_STEP_PX)
		elif step_l.x != 0:
			_step_license_page(1 if step_l.x > 0 else -1)
	elif context == _TITLE_CONTEXT and _is_title_menu_controllable():
		var step := _repeater.consume_move_vector(vec, _input_svc)
		if step.y != 0:
			_title_index = posmod(_title_index + (1 if step.y > 0 else -1), _TITLE_ITEM_COUNT)
			_refresh_title_buttons()
		elif step.x != 0:
			if _can_scroll(_title_status_scroll, _title_status_label):
				_scroll_delta(_title_status_scroll, _title_status_label, _SCROLL_STEP_PX if step.x > 0 else -_SCROLL_STEP_PX)
			else:
				_title_index = posmod(_title_index + (1 if step.x > 0 else -1), _TITLE_ITEM_COUNT)
				_refresh_title_buttons()
	elif context == _DEFEAT_CONTEXT and _is_defeat_controllable():
		var step_d := _repeater.consume_move_vector(vec, _input_svc)
		if step_d.y != 0:
			_defeat_index = 1 - _defeat_index
			_refresh_defeat_buttons()
		elif step_d.x != 0:
			if _can_scroll(_defeat_status_scroll, _defeat_status_label):
				_scroll_delta(_defeat_status_scroll, _defeat_status_label, _SCROLL_STEP_PX if step_d.x > 0 else -_SCROLL_STEP_PX)
			else:
				_defeat_index = 1 - _defeat_index
				_refresh_defeat_buttons()
	else:
		_repeater.reset()


func _on_scroll_gui_input(event: InputEvent, sc: ScrollContainer, lbl: Label) -> void:
	if not sc.visible:
		return
	if sc == _title_status_scroll and not ((_boot_error_mode and _title_panel.visible) or _is_title_controllable()):
		return
	if sc == _defeat_status_scroll and not _is_defeat_controllable():
		return
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed and _drag_index == -1 and _can_scroll(sc, lbl):
			_drag_scroll = sc
			_drag_index = st.index
			_drag_last_y = st.position.y
			_mark_input_handled()
		elif not st.pressed and st.index == _drag_index:
			_reset_drag_state()
			_mark_input_handled()
	elif event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		if _drag_scroll == sc and sd.index == _drag_index:
			var dy := _drag_last_y - sd.position.y
			_drag_last_y = sd.position.y
			_scroll_delta(sc, lbl, int(round(dy)))
			_mark_input_handled()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_scroll_delta(sc, lbl, -_SCROLL_STEP_PX)
			_mark_input_handled()
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_scroll_delta(sc, lbl, _SCROLL_STEP_PX)
			_mark_input_handled()


func _reset_drag_state() -> void:
	_drag_scroll = null
	_drag_index = -1
	_drag_last_y = 0.0


static func _matches_key(kev: InputEventKey, target: Key) -> bool:
	return kev.keycode == target or kev.physical_keycode == target


func _can_scroll(sc: ScrollContainer, lbl: Label) -> bool:
	if not is_node_ready() or not is_instance_valid(sc) or not sc.visible:
		return false
	var vbar := sc.get_v_scroll_bar()
	if vbar != null and vbar.max_value > vbar.page + 1.0:
		return true
	var view_h := maxf(sc.size.y, sc.custom_minimum_size.y)
	return view_h > 0.0 and lbl.get_combined_minimum_size().y > view_h + 2.0


func _scroll_delta(sc: ScrollContainer, lbl: Label, delta_px: int) -> void:
	if not is_node_ready() or not is_instance_valid(sc) or not sc.visible:
		return
	var vbar := sc.get_v_scroll_bar()
	var max_scroll := maxi(0, int(ceil(vbar.max_value - vbar.page))) if vbar != null else 0
	if max_scroll <= 0:
		max_scroll = maxi(0, int(ceil(lbl.get_combined_minimum_size().y - maxf(sc.size.y, sc.custom_minimum_size.y))))
	sc.scroll_vertical = clampi(sc.scroll_vertical + delta_px, 0, max_scroll)


func _scroll_page(sc: ScrollContainer, lbl: Label, dir: int) -> void:
	var page_px := int(maxf(float(_SCROLL_STEP_PX), maxf(sc.size.y, sc.custom_minimum_size.y) * 0.72))
	_scroll_delta(sc, lbl, dir * page_px)


func _apply_main_title_chrome(status_msg: String) -> void:
	_title_heading.text = "雾灯村与回声矿洞"
	_title_subtitle.text = "模块化 2D RPG 示例沙盒 · 俯视/横版探索 + 弹幕/对决双战斗 + 存读档"
	_license_tabs_row.visible = false
	_license_nav_row.visible = false
	_title_new_btn.visible = true
	_title_load_btn.visible = true
	_title_licenses_btn.visible = true
	_title_safe_btn.visible = false
	_title_hint.text = "操作：方向键/WASD 移动 · Z/Enter 交互与确认 · X 取消/逃跑 · C/Esc 菜单"
	_title_status_label.add_theme_color_override("font_color", _STATUS_TEXT_COLOR)
	_title_status_label.text = status_msg


func _on_license_tab_pressed(section_idx: int) -> void:
	if _is_license_view_controllable():
		_select_license_section(section_idx)


func _select_license_section(section_idx: int) -> void:
	var count := _LICENSE_TEXTS.SECTION_TITLES.size()
	_license_section_index = clampi(section_idx, 0, count - 1)
	_license_page_index = 0
	_render_current_license_page()


func _step_license_page(delta: int) -> void:
	var sec := _get_license_section(_license_section_index)
	var pages: PackedStringArray = sec["pages"]
	var next_page := _license_page_index + delta
	if next_page >= 0 and next_page < pages.size():
		_license_page_index = next_page
		_render_current_license_page()
		return
	var sec_count := _LICENSE_TEXTS.SECTION_TITLES.size()
	if delta > 0:
		_license_section_index = posmod(_license_section_index + 1, sec_count)
		_license_page_index = 0
	else:
		_license_section_index = posmod(_license_section_index - 1, sec_count)
		var prev_sec := _get_license_section(_license_section_index)
		var prev_pages: PackedStringArray = prev_sec["pages"]
		_license_page_index = maxi(0, prev_pages.size() - 1)
	_render_current_license_page()


func _get_license_section(section_idx: int) -> Dictionary:
	var idx := clampi(section_idx, 0, _LICENSE_TEXTS.SECTION_TITLES.size() - 1)
	if not _license_section_cache.has(idx):
		_license_section_cache[idx] = _LICENSE_TEXTS.build_section(idx)
	return _license_section_cache[idx]


func _render_current_license_page() -> void:
	var sec := _get_license_section(_license_section_index)
	var pages: PackedStringArray = sec["pages"]
	_license_page_index = clampi(_license_page_index, 0, maxi(0, pages.size() - 1))
	for i in range(_license_tab_btns.size()):
		var base_name := _LICENSE_TEXTS.SECTION_TITLES[i]
		_license_tab_btns[i].text = ("[%s]" % base_name) if i == _license_section_index else base_name
	_title_status_label.text = pages[_license_page_index] if not pages.is_empty() else ""
	_title_status_scroll.scroll_vertical = 0
	_update_license_page_label(false)
	_sync_overlays_layout()
	_schedule_overlays_layout()


func _update_license_page_label(compact: bool) -> void:
	if not is_node_ready() or not is_instance_valid(_license_page_label):
		return
	var sec := _get_license_section(_license_section_index)
	var pages: PackedStringArray = sec["pages"]
	var total := maxi(1, pages.size())
	var cur := clampi(_license_page_index, 0, total - 1) + 1
	if compact:
		_license_page_label.text = "第 %d / %d 页" % [cur, total]
	else:
		_license_page_label.text = "%s · 第 %d / %d 页" % [String(sec["title"]), cur, total]


func _refresh_title_buttons() -> void:
	_title_new_btn.text = ("▶ " if _title_index == 0 else "   ") + "开始新冒险"
	var load_caption := "读取存档（slot_1）" if _title_has_save else "读取存档（slot_1 · 无存档）"
	_title_load_btn.text = ("▶ " if _title_index == 1 else "   ") + load_caption
	_title_licenses_btn.text = ("▶ " if _title_index == 2 else "   ") + "许可与声明"


func _refresh_defeat_buttons() -> void:
	_defeat_respawn_btn.text = ("▶ " if _defeat_index == 0 else "   ") + "回到雾灯村满血复活"
	_defeat_load_btn.text = ("▶ " if _defeat_index == 1 else "   ") + "读取上次存档（slot_1）"


func _sync_toast_height() -> void:
	if not is_node_ready() or not is_instance_valid(_toast_panel) or not _toast_panel.visible:
		return
	var vp := get_viewport()
	var vp_size := vp.get_visible_rect().size if vp != null else Vector2(640.0, 360.0)
	var toast_w := maxf(160.0, vp_size.x - _toast_panel.offset_left + _toast_panel.offset_right - 24.0)
	_toast_label.custom_minimum_size = Vector2(toast_w, 0.0)
	var h := clampf(_toast_label.get_combined_minimum_size().y + 12.0, 28.0, 88.0)
	_toast_panel.offset_bottom = _toast_panel.offset_top + h


func _sync_overlays_layout() -> void:
	if not is_node_ready():
		return
	var vp := get_viewport()
	var vp_size := vp.get_visible_rect().size if vp != null else Vector2(640.0, 360.0)
	_layout_modal_panel(
		_title_panel,
		_title_status_scroll,
		_title_status_label,
		_title_scroll_hint,
		[_title_subtitle, _title_hint],
		vp_size,
		520.0 if _license_view_mode else 460.0,
		_license_view_mode
	)
	_layout_modal_panel(
		_defeat_panel,
		_defeat_status_scroll,
		_defeat_status_label,
		_defeat_scroll_hint,
		[],
		vp_size,
		450.0,
		false
	)


func _layout_modal_panel(
	panel: PanelContainer,
	scroll: ScrollContainer,
	status_lbl: Label,
	hint_lbl: Label,
	wrap_labels: Array,
	vp_size: Vector2,
	max_width: float,
	expanded_scroll: bool = false
) -> void:
	if not is_instance_valid(panel):
		return
	var has_status := not status_lbl.text.is_empty()
	var has_insets := _overlay_left_inset > 0.0 or _overlay_right_inset > 0.0
	var left_bound := _overlay_left_inset if has_insets else 14.0
	var right_bound := (vp_size.x - _overlay_right_inset) if has_insets else (vp_size.x - 14.0)
	var avail_w := right_bound - left_bound
	if avail_w < 216.0:
		left_bound = 14.0
		right_bound = vp_size.x - 14.0
		avail_w = maxf(216.0, right_bound - left_bound)
	var center_x := (left_bound + right_bound) * 0.5
	var preferred_w := max_width if (has_status or expanded_scroll) else 360.0
	var panel_w := minf(avail_w, preferred_w)
	var max_panel_h := maxf(184.0, vp_size.y - 16.0)

	panel.custom_minimum_size = Vector2(panel_w, 0.0)
	var inner_w := maxf(140.0, panel_w - 48.0)
	if expanded_scroll:
		var is_compact := inner_w < 340.0
		if is_instance_valid(_license_tabs_row):
			_license_tabs_row.columns = 2 if is_compact else 4
		_update_license_page_label(is_compact)
	for wl in wrap_labels:
		if wl is Label and is_instance_valid(wl):
			(wl as Label).custom_minimum_size = Vector2(inner_w, 0.0)
			(wl as Label).size.x = inner_w

	# 先隐藏滚动区与滚动提示，实测全部非滚动可见子控件（含折行后的副标题/提示与按钮）的真实最小高度
	scroll.visible = false
	hint_lbl.visible = false
	scroll.custom_minimum_size = Vector2.ZERO
	var other_h := panel.get_combined_minimum_size().y

	if has_status:
		status_lbl.custom_minimum_size = Vector2(inner_w, 0.0)
		status_lbl.size.x = inner_w
		var scroll_cap := maxf(148.0, max_panel_h - other_h - 10.0) if expanded_scroll else 148.0
		var status_max_h := clampf(max_panel_h - other_h - 10.0, 36.0, scroll_cap)
		var content_h := status_lbl.get_combined_minimum_size().y
		var overflows := content_h > status_max_h + 2.0
		hint_lbl.visible = overflows and not expanded_scroll
		if hint_lbl.visible:
			var hint_h := hint_lbl.get_combined_minimum_size().y + 6.0
			status_max_h = clampf(max_panel_h - other_h - hint_h - 10.0, 32.0, 132.0)
		scroll.visible = true
		scroll.custom_minimum_size = Vector2(0.0, minf(maxf(20.0, content_h + 4.0), status_max_h))

	panel.reset_size()
	var final_h := minf(max_panel_h, maxf(156.0, panel.get_combined_minimum_size().y))
	var dx := center_x - vp_size.x * 0.5
	panel.offset_left = dx - panel_w * 0.5
	panel.offset_right = dx + panel_w * 0.5
	panel.offset_top = -final_h * 0.5
	panel.offset_bottom = final_h * 0.5


func _schedule_overlays_layout() -> void:
	if _deferred_layout_pending or not is_inside_tree() or not is_node_ready():
		return
	if not _title_panel.visible and not _defeat_panel.visible:
		return
	_deferred_layout_pending = true
	call_deferred("_flush_deferred_overlays_layout")


func _flush_deferred_overlays_layout() -> void:
	_deferred_layout_pending = false
	if not is_inside_tree() or not is_node_ready():
		return
	_sync_overlays_layout()


func _on_viewport_size_changed() -> void:
	_sync_overlays_layout()
	_schedule_overlays_layout()


func _connect_viewport_resize() -> void:
	var vp := get_viewport()
	if vp == _tracked_viewport:
		return
	_disconnect_viewport_resize()
	if vp != null and is_instance_valid(vp):
		_tracked_viewport = vp
		if not vp.size_changed.is_connected(_on_viewport_size_changed):
			vp.size_changed.connect(_on_viewport_size_changed)


func _disconnect_viewport_resize() -> void:
	if _tracked_viewport != null and is_instance_valid(_tracked_viewport):
		if _tracked_viewport.size_changed.is_connected(_on_viewport_size_changed):
			_tracked_viewport.size_changed.disconnect(_on_viewport_size_changed)
	_tracked_viewport = null


func _mark_input_handled() -> void:
	var vp := get_viewport()
	if vp != null:
		vp.set_input_as_handled()
