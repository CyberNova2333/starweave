# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name DefaultBattleOverlay
extends CanvasLayer
## L4 官方默认战斗表现层组件（可选、可修改、可整体替换，零特定剧情、敌人或外部素材耦合）。
## 仅通过 L3 BattleRunner / BattleSession / BulletTurnBattleSession / MinimalDuelBattleSession 公开接口驱动，
## 支持通过 Inspector 替换心魂/弹幕/敌人贴图、配色与 Godot Theme，或整体替换为自定义战斗界面。

class _BulletArenaCanvas:
	extends Control

	var session: BulletTurnBattleSession = null
	var soul_texture: Texture2D = null
	var bullet_texture: Texture2D = null
	var border_color: Color = Color(0.95, 0.96, 1.0, 1.0)
	var fill_color: Color = Color(0.05, 0.06, 0.10, 0.96)

	func _draw() -> void:
		if session == null or not session.is_active():
			return
		var arena := session.get_arena_rect()
		var center_offset := size * 0.5 - arena.get_center()
		var box_rect := Rect2(arena.position + center_offset, arena.size)
		draw_rect(box_rect, fill_color, true)
		draw_rect(box_rect, border_color, false, 3.0)

		# 1. 绘制心魂（无敌帧闪烁）
		var soul_pos := session.get_soul_position() + center_offset
		var invuln := session.get_invulnerability_remaining()
		var blink_hide := invuln > 0.0 and (int(floor(invuln * 20.0)) % 2 == 0)
		if not blink_hide:
			if soul_texture != null:
				var s_size := Vector2(16.0, 16.0)
				draw_texture_rect(soul_texture, Rect2(soul_pos - s_size * 0.5, s_size), false)
			else:
				draw_circle(soul_pos, maxf(5.0, session.soul_radius), Color(0.95, 0.22, 0.25, 1.0))

		# 2. 仅通过 ADR-0013 公开只读接口绘制存活弹幕（零内部节点名依赖）
		var bullets := session.get_active_bullet_positions()
		var b_size := Vector2(14.0, 14.0)
		for pos in bullets:
			var draw_pos := pos + center_offset
			if bullet_texture != null:
				draw_texture_rect(bullet_texture, Rect2(draw_pos - b_size * 0.5, b_size), false)
			else:
				draw_circle(draw_pos, maxf(4.0, session.bullet_radius), Color(1.0, 0.92, 0.45, 1.0))


@export var soul_texture: Texture2D = null
@export var bullet_texture: Texture2D = null
@export var default_enemy_texture: Texture2D = null
## 可选敌人 ID -> Texture2D 映射，纯数据配置，不在脚本内写死具体敌人 ID。
@export var enemy_textures: Dictionary = {}
@export var arena_border_color: Color = Color(0.95, 0.96, 1.0, 1.0)
@export var arena_fill_color: Color = Color(0.05, 0.06, 0.10, 0.96)

var _battle: BattleRunner = null
var _registry: ContentRegistry = null
var _arena_canvas: _BulletArenaCanvas = null

var _cached_sub_sig: String = ""
var _cached_duel_sig: String = ""
var _cached_enemy_sig: String = ""
var _inset_left: float = 0.0
var _inset_right: float = 0.0
var _tracked_viewport: Viewport = null
var _enemy_cards: Array[Control] = []
var _submenu_buttons: Array[Button] = []
var _command_buttons: Array[Button] = []
var _last_submenu_visible: bool = false
var _last_submenu_scroll_key: String = ""
var _last_duel_scroll_key: String = ""
var _is_duel_mode: bool = false
var _selection_vis_sync_queued: bool = false
var _scroll_drag_active: bool = false
var _scroll_drag_start: Vector2 = Vector2.ZERO
var _scroll_drag_pointer: int = -2

@onready var _frame: PanelContainer = $Root/Frame
@onready var _mode_badge: Label = $Root/Frame/Margin/VBox/TopBar/ModeBadge
@onready var _turn_label: Label = $Root/Frame/Margin/VBox/TopBar/TurnLabel
@onready var _enemies_scroll: ScrollContainer = $Root/Frame/Margin/VBox/EnemiesScroll
@onready var _enemies_box: HBoxContainer = $Root/Frame/Margin/VBox/EnemiesScroll/EnemiesBox
@onready var _stage_panel: PanelContainer = $Root/Frame/Margin/VBox/StagePanel
@onready var _stage_box: VBoxContainer = $Root/Frame/Margin/VBox/StagePanel/StageMargin/StageBox
@onready var _feedback_label: Label = $Root/Frame/Margin/VBox/StagePanel/StageMargin/StageBox/FeedbackLabel
@onready var _arena_holder: Control = $Root/Frame/Margin/VBox/StagePanel/StageMargin/StageBox/ArenaHolder
@onready var _submenu_scroll: ScrollContainer = $Root/Frame/Margin/VBox/StagePanel/StageMargin/StageBox/SubmenuScroll
@onready var _submenu_box: VBoxContainer = $Root/Frame/Margin/VBox/StagePanel/StageMargin/StageBox/SubmenuScroll/SubmenuBox
@onready var _dialogue_continue_btn: Button = $Root/Frame/Margin/VBox/StagePanel/StageMargin/StageBox/DialogueContinueButton
@onready var _commands_scroll: ScrollContainer = $Root/Frame/Margin/VBox/CommandsScroll
@onready var _commands_bar: Container = $Root/Frame/Margin/VBox/CommandsScroll/CommandsBar
@onready var _party_label: Label = $Root/Frame/Margin/VBox/BottomBar/PartyLabel
@onready var _hint_label: Label = $Root/Frame/Margin/VBox/BottomBar/HintLabel


func _ready() -> void:
	_dialogue_continue_btn.focus_mode = Control.FOCUS_NONE
	_dialogue_continue_btn.pressed.connect(_on_enemy_dialogue_continue_pressed)
	_submenu_scroll.gui_input.connect(_on_scrollable_gui_input.bind(_submenu_scroll))
	_commands_scroll.gui_input.connect(_on_scrollable_gui_input.bind(_commands_scroll))
	_commands_bar.minimum_size_changed.connect(_sync_commands_scroll_height)
	_commands_bar.resized.connect(_sync_commands_scroll_height)
	_connect_selection_visibility_signals()
	_arena_canvas = _BulletArenaCanvas.new()
	_arena_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	_arena_canvas.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_arena_holder.add_child(_arena_canvas)
	_apply_frame_layout()
	if _battle != null and is_instance_valid(_battle) and _battle.is_battle_active():
		visible = true
		_refresh_frame()
	else:
		visible = false


func _enter_tree() -> void:
	if _tracked_viewport != null and is_instance_valid(_tracked_viewport):
		if _tracked_viewport.size_changed.is_connected(_apply_frame_layout):
			_tracked_viewport.size_changed.disconnect(_apply_frame_layout)
	_tracked_viewport = get_viewport()
	if _tracked_viewport != null and is_instance_valid(_tracked_viewport):
		if not _tracked_viewport.size_changed.is_connected(_apply_frame_layout):
			_tracked_viewport.size_changed.connect(_apply_frame_layout)
	_apply_frame_layout()


func _exit_tree() -> void:
	if _tracked_viewport != null and is_instance_valid(_tracked_viewport):
		if _tracked_viewport.size_changed.is_connected(_apply_frame_layout):
			_tracked_viewport.size_changed.disconnect(_apply_frame_layout)
	_tracked_viewport = null
	unbind()


## 可选：为左右虚拟触控或安全区预留水平内边距（像素），零参数时恢复默认全宽布局。
func set_horizontal_insets(left_px: float, right_px: float) -> void:
	_inset_left = maxf(0.0, left_px) if is_finite(left_px) else 0.0
	_inset_right = maxf(0.0, right_px) if is_finite(right_px) else 0.0
	_apply_frame_layout()


func _apply_frame_layout() -> void:
	if not is_node_ready() or not is_instance_valid(_frame):
		return
	var vp := get_viewport()
	var vp_size := vp.get_visible_rect().size if vp != null else Vector2(640.0, 360.0)
	var left_pad := maxf(16.0, _inset_left)
	var right_pad := maxf(16.0, _inset_right)
	# 若左右内边距合计过宽导致内容区不足 260px，按安全比例退让避免控件挤压崩溃
	if vp_size.x - left_pad - right_pad < 260.0:
		var fallback_pad := maxf(8.0, (vp_size.x - 260.0) * 0.5)
		left_pad = fallback_pad
		right_pad = fallback_pad
	_frame.offset_left = left_pad
	_frame.offset_right = -right_pad
	if vp_size.y > 460.0:
		var box_h := minf(380.0, vp_size.y - 24.0)
		var v_pad := (vp_size.y - box_h) * 0.5
		_frame.offset_top = v_pad
		_frame.offset_bottom = -v_pad
	else:
		_frame.offset_top = 10.0
		_frame.offset_bottom = -10.0
	call_deferred(&"_sync_commands_scroll_height")
	_schedule_active_selection_visibility_sync()


func bind(battle: BattleRunner, content_registry: ContentRegistry = null) -> void:
	unbind()
	_battle = battle
	_registry = content_registry
	if _battle != null and is_instance_valid(_battle):
		_battle.battle_started.connect(_on_battle_started)
		_battle.battle_finished.connect(_on_battle_closed_result)
		_battle.battle_cancelled.connect(_on_battle_closed_id)
		_battle.battle_settlement_failed.connect(_on_battle_settlement_failed)
		if _battle.is_battle_active():
			visible = true
			_refresh_frame()


func unbind() -> void:
	if _battle != null and is_instance_valid(_battle):
		if _battle.battle_started.is_connected(_on_battle_started):
			_battle.battle_started.disconnect(_on_battle_started)
		if _battle.battle_finished.is_connected(_on_battle_closed_result):
			_battle.battle_finished.disconnect(_on_battle_closed_result)
		if _battle.battle_cancelled.is_connected(_on_battle_closed_id):
			_battle.battle_cancelled.disconnect(_on_battle_closed_id)
		if _battle.battle_settlement_failed.is_connected(_on_battle_settlement_failed):
			_battle.battle_settlement_failed.disconnect(_on_battle_settlement_failed)
	_battle = null
	_registry = null
	_cached_sub_sig = ""
	_cached_duel_sig = ""
	_cached_enemy_sig = ""
	_reset_scroll_tracking()
	if _arena_canvas != null:
		_arena_canvas.session = null
	visible = false


func _process(_delta: float) -> void:
	if not visible or _battle == null or not is_instance_valid(_battle) or not _battle.is_battle_active():
		return
	_refresh_frame()


func _on_battle_started(_encounter_id: String, _mode_id: StringName) -> void:
	_cached_sub_sig = ""
	_cached_duel_sig = ""
	_cached_enemy_sig = ""
	_reset_scroll_tracking()
	visible = true
	_refresh_frame()


func _on_battle_closed_result(_result: BattleResult) -> void:
	_hide_battle()


func _on_battle_closed_id(_encounter_id: String) -> void:
	_hide_battle()


func _on_battle_settlement_failed(_result: BattleResult, _err: Error) -> void:
	_hide_battle()


func _hide_battle() -> void:
	visible = false
	_cached_sub_sig = ""
	_cached_duel_sig = ""
	_cached_enemy_sig = ""
	_reset_scroll_tracking()
	if _arena_canvas != null:
		_arena_canvas.session = null


func _reset_scroll_tracking() -> void:
	_last_submenu_visible = false
	_last_submenu_scroll_key = ""
	_last_duel_scroll_key = ""
	_is_duel_mode = false
	_selection_vis_sync_queued = false
	_scroll_drag_active = false
	_scroll_drag_pointer = -2
	if is_node_ready():
		if is_instance_valid(_enemies_scroll):
			_enemies_scroll.scroll_horizontal = 0
		if is_instance_valid(_submenu_scroll):
			_submenu_scroll.scroll_vertical = 0
		if is_instance_valid(_commands_scroll):
			_commands_scroll.scroll_vertical = 0


func _refresh_frame() -> void:
	if not is_node_ready() or _battle == null or not is_instance_valid(_battle):
		return
	var session := _battle.get_active_session()
	if session == null or not session.is_active():
		_hide_battle()
		return

	_turn_label.text = "回合 %d" % (session.get_turns_elapsed() + 1)
	var highlighted_enemy := _resolve_highlighted_enemy_index(session)
	_refresh_enemies(session.get_enemies_snapshot(), highlighted_enemy)
	_refresh_party(session.get_party_snapshot())

	if session is BulletTurnBattleSession:
		_render_bullet_session(session as BulletTurnBattleSession)
	elif session is MinimalDuelBattleSession:
		_render_duel_session(session as MinimalDuelBattleSession)


static func _resolve_highlighted_enemy_index(session: BattleSession) -> int:
	if session is BulletTurnBattleSession:
		var bs := session as BulletTurnBattleSession
		if bs.get_phase() == BulletTurnBattleSession.Phase.PLAYER_MENU and bs.is_in_submenu():
			var cmd := bs.get_selected_command()
			if cmd == BulletTurnBattleSession.Command.FIGHT or cmd == BulletTurnBattleSession.Command.ACT:
				var opts := bs.get_submenu_options()
				var sel := bs.get_submenu_index()
				if sel >= 0 and sel < opts.size():
					return int(opts[sel].get("target_index", -1))
	return -1


func _refresh_enemies(enemies: Array[Dictionary], highlighted_index: int = -1) -> void:
	var sig := "%d|" % highlighted_index
	for e in enemies:
		sig += "%s:%d:%d:%s:%s:%s|" % [
			String(e.get("id", "")),
			int(e.get("hp", 0)),
			int(e.get("max_hp", 1)),
			str(e.get("defeated", false)),
			str(e.get("spared", false)),
			str(e.get("can_spare", false)),
		]
	if sig == _cached_enemy_sig:
		return
	_cached_enemy_sig = sig
	for child in _enemies_box.get_children():
		_enemies_box.remove_child(child)
		child.queue_free()
	_enemy_cards.clear()

	# 1–2 敌采用宽松卡片；3 敌以上采用 86×60 紧凑卡片（640×360 触控开启时 3 敌可单行完整同屏，4+ 敌在固定 66px 高 EnemiesScroll 内横滚）
	var compact := enemies.size() >= 3
	var card_w := 86.0 if compact else 124.0
	var card_h := 60.0
	var sprite_side := 20.0 if compact else 26.0
	var name_font := 11 if compact else 12
	var hp_font := 10 if compact else 11
	_enemies_box.add_theme_constant_override(&"separation", 6 if compact else 10)

	for i in range(enemies.size()):
		var e := enemies[i]
		var is_targeted := (i == highlighted_index)
		var card := PanelContainer.new()
		card.custom_minimum_size = Vector2(card_w, card_h)
		card.mouse_filter = Control.MOUSE_FILTER_PASS
		if is_targeted:
			var hi_sb := StyleBoxFlat.new()
			hi_sb.bg_color = Color(0.14, 0.16, 0.24, 0.96)
			hi_sb.border_color = Color(1.0, 0.90, 0.35, 1.0)
			hi_sb.set_border_width_all(2)
			hi_sb.set_corner_radius_all(4)
			card.add_theme_stylebox_override(&"panel", hi_sb)
		var vb := VBoxContainer.new()
		vb.alignment = BoxContainer.ALIGNMENT_CENTER
		vb.add_theme_constant_override(&"separation", 1)
		vb.mouse_filter = Control.MOUSE_FILTER_PASS
		card.add_child(vb)

		var eid := String(e.get("id", ""))
		var disp := String(e.get("display_name", eid))
		if disp.is_empty():
			disp = eid
		var tex: Texture2D = enemy_textures.get(eid, default_enemy_texture) as Texture2D
		if tex != null:
			var tr := TextureRect.new()
			tr.texture = tex
			tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			tr.custom_minimum_size = Vector2(sprite_side, sprite_side)
			tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			tr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			tr.mouse_filter = Control.MOUSE_FILTER_PASS
			vb.add_child(tr)

		var defeated := bool(e.get("defeated", false))
		var spared := bool(e.get("spared", false))
		var can_spare := bool(e.get("can_spare", false))
		var status_tag := ""
		if defeated:
			status_tag = " [败]" if compact else " [已击败]"
		elif spared:
			status_tag = " [恕]" if compact else " [已饶恕]"
		elif can_spare:
			status_tag = " *" if compact else " [可饶恕]"

		var name_lbl := Label.new()
		name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		name_lbl.clip_text = true
		name_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		name_lbl.add_theme_font_size_override(&"font_size", name_font)
		name_lbl.text = ("%s%s%s" % ["▶" if is_targeted else "", disp, status_tag])
		if can_spare and not defeated and not spared:
			name_lbl.add_theme_color_override(&"font_color", Color(1.0, 0.9, 0.3))
		elif defeated or spared:
			name_lbl.add_theme_color_override(&"font_color", Color(0.58, 0.62, 0.70))
		vb.add_child(name_lbl)

		var hp_lbl := Label.new()
		hp_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		hp_lbl.clip_text = true
		hp_lbl.add_theme_font_size_override(&"font_size", hp_font)
		hp_lbl.text = "HP %d/%d" % [int(e.get("hp", 0)), int(e.get("max_hp", 1))]
		vb.add_child(hp_lbl)
		_enemies_box.add_child(card)
		_enemy_cards.append(card)

	if highlighted_index >= 0 and highlighted_index < _enemy_cards.size():
		_schedule_active_selection_visibility_sync()


func _refresh_party(party: Array[CharacterRecord]) -> void:
	var parts: PackedStringArray = PackedStringArray()
	for m in party:
		if m != null:
			var label := m.display_name if not m.display_name.is_empty() else m.id
			parts.append("%s  HP %d/%d" % [label, m.hp, m.max_hp])
	_party_label.text = "   |   ".join(parts)


func _render_bullet_session(sess: BulletTurnBattleSession) -> void:
	_is_duel_mode = false
	_mode_badge.text = "实时弹幕回合战"
	var phase := sess.get_phase()
	var controllable := _battle.can_accept_battle_control()
	var show_sub := (phase == BulletTurnBattleSession.Phase.PLAYER_MENU and sess.is_in_submenu())

	_arena_holder.visible = (phase == BulletTurnBattleSession.Phase.BULLET_PHASE)
	_dialogue_continue_btn.visible = (phase == BulletTurnBattleSession.Phase.ENEMY_DIALOGUE)
	_submenu_scroll.visible = show_sub
	_commands_scroll.visible = (phase != BulletTurnBattleSession.Phase.BULLET_PHASE)
	if not show_sub and _last_submenu_visible:
		_submenu_scroll.scroll_vertical = 0
		_last_submenu_scroll_key = ""
		_scroll_drag_active = false
		_scroll_drag_pointer = -2
	_last_submenu_visible = show_sub

	if phase == BulletTurnBattleSession.Phase.BULLET_PHASE:
		_feedback_label.text = "躲避弹幕！（方向键 / 虚拟摇杆移动红心）"
		_hint_label.text = "方向移动红心" if controllable else "已暂停"
		_arena_canvas.session = sess
		_arena_canvas.soul_texture = soul_texture
		_arena_canvas.bullet_texture = bullet_texture
		_arena_canvas.border_color = arena_border_color
		_arena_canvas.fill_color = arena_fill_color
		_arena_canvas.queue_redraw()
	elif phase == BulletTurnBattleSession.Phase.ENEMY_DIALOGUE:
		var dlg := sess.get_current_dialogue()
		_feedback_label.text = "%s：%s" % [String(dlg.get("speaker_id", "")), String(dlg.get("text", ""))]
		_hint_label.text = "Z / 点击 进入弹幕躲避" if controllable else "已暂停"
	else:
		var fb := _format_bullet_feedback(sess.get_last_action_feedback())
		_feedback_label.text = fb if not fb.is_empty() else "请选择本回合行动"
		_hint_label.text = "←→ 选 · Z 确认 · X 返回" if controllable else "已暂停"
		if show_sub:
			_rebuild_bullet_submenu(sess)

	_rebuild_bullet_commands(sess)


func _rebuild_bullet_commands(sess: BulletTurnBattleSession) -> void:
	var cmd := sess.get_selected_command()
	var in_sub := sess.is_in_submenu()
	var sig := "B|%d|%s|%d" % [int(cmd), str(in_sub), int(sess.get_phase())]
	if sig == _cached_duel_sig:
		return
	_cached_duel_sig = sig
	_scroll_drag_active = false
	_scroll_drag_pointer = -2
	_commands_scroll.scroll_vertical = 0
	for child in _commands_bar.get_children():
		_commands_bar.remove_child(child)
		child.queue_free()
	_command_buttons.clear()

	var specs := [
		[BulletTurnBattleSession.Command.FIGHT, "战斗 FIGHT"],
		[BulletTurnBattleSession.Command.ACT, "行动 ACT"],
		[BulletTurnBattleSession.Command.ITEM, "物品 ITEM"],
		[BulletTurnBattleSession.Command.MERCY, "宽恕 MERCY"],
	]
	for item in specs:
		var c_enum: BulletTurnBattleSession.Command = item[0]
		var btn := Button.new()
		btn.focus_mode = Control.FOCUS_NONE
		btn.mouse_filter = Control.MOUSE_FILTER_PASS
		btn.add_theme_font_size_override(&"font_size", 12)
		var selected := (cmd == c_enum)
		btn.text = ("▶ " if selected else "  ") + String(item[1])
		btn.gui_input.connect(_on_scrollable_gui_input.bind(btn))
		btn.pressed.connect(func() -> void: _on_bullet_command_clicked(c_enum))
		_commands_bar.add_child(btn)
		_command_buttons.append(btn)
	call_deferred(&"_sync_commands_scroll_height")


func _rebuild_bullet_submenu(sess: BulletTurnBattleSession) -> void:
	var opts := sess.get_submenu_options()
	var sel := sess.get_submenu_index()
	var cur_cmd := sess.get_selected_command()
	var sig := "%d|%d|%d" % [int(cur_cmd), sel, opts.size()]
	for o in opts:
		sig += "|%s:%s:%s:%s:%s:%s" % [
			String(o.get("id", "")),
			str(o.get("target_index", "")),
			str(o.get("hp", "")),
			str(o.get("max_hp", "")),
			str(o.get("count", "")),
			str(o.get("any_can_spare", o.get("can_spare", ""))),
		]
	if sig != _cached_sub_sig:
		_cached_sub_sig = sig
		_scroll_drag_active = false
		_scroll_drag_pointer = -2
		for child in _submenu_box.get_children():
			_submenu_box.remove_child(child)
			child.queue_free()
		_submenu_buttons.clear()

		if opts.is_empty():
			var empty_lbl := Label.new()
			empty_lbl.text = "（当前没有可用项目，按 X 返回）"
			empty_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			empty_lbl.add_theme_font_size_override(&"font_size", 12)
			_submenu_box.add_child(empty_lbl)
			_submenu_scroll.scroll_vertical = 0
			_last_submenu_scroll_key = ""
			return

		for i in range(opts.size()):
			var opt := opts[i]
			var btn := Button.new()
			btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
			btn.focus_mode = Control.FOCUS_NONE
			btn.mouse_filter = Control.MOUSE_FILTER_PASS
			btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			btn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			btn.add_theme_font_size_override(&"font_size", 12)
			var prefix := "▶ " if i == sel else "   "
			var kind := String(opt.get("kind", ""))
			if kind == "enemy":
				var extra := " · %s" % String(opt.get("act_label", "")) if cur_cmd == BulletTurnBattleSession.Command.ACT else ""
				var spare_tag := " [可饶恕]" if bool(opt.get("can_spare", false)) else ""
				btn.text = "%s%s (HP %d/%d)%s%s" % [
					prefix, String(opt.get("label", "")), int(opt.get("hp", 0)), int(opt.get("max_hp", 1)), spare_tag, extra
				]
			elif kind == "item":
				var disp_name := _resolve_item_display_name(String(opt.get("id", "")))
				btn.text = "%s%s ×%d" % [prefix, disp_name, int(opt.get("count", 0))]
			else:
				var mid := String(opt.get("id", ""))
				if mid == "spare":
					var ready := " [可饶恕]" if bool(opt.get("any_can_spare", false)) else ""
					btn.text = "%s饶恕 SPARE%s" % [prefix, ready]
				else:
					btn.text = "%s逃跑 FLEE" % prefix
			var opt_copy := opt.duplicate(true)
			btn.gui_input.connect(_on_scrollable_gui_input.bind(btn))
			btn.pressed.connect(func() -> void: _on_bullet_submenu_clicked(cur_cmd, opt_copy))
			_submenu_box.add_child(btn)
			_submenu_buttons.append(btn)

	# 仅当选中项、指令类别或列表长度变化时将当前光标项自动滚入可视区，避免每帧覆盖玩家手动滚动位置
	var scroll_key := "%d|%d|%d" % [int(cur_cmd), sel, _submenu_buttons.size()]
	if scroll_key != _last_submenu_scroll_key:
		_last_submenu_scroll_key = scroll_key
		if sel >= 0 and sel < _submenu_buttons.size():
			_schedule_active_selection_visibility_sync()


func _render_duel_session(sess: MinimalDuelBattleSession) -> void:
	_is_duel_mode = true
	_mode_badge.text = "回合对决战"
	var controllable := _battle.can_accept_battle_control()
	_arena_holder.visible = false
	_dialogue_continue_btn.visible = false
	_submenu_scroll.visible = false
	_commands_scroll.visible = true
	_last_submenu_visible = false

	var log_text := _format_duel_log(sess.get_last_action_log())
	_feedback_label.text = log_text if not log_text.is_empty() else "遭遇对决开始！请选择本回合指令。"
	_hint_label.text = "←→ 切换 · Z 确认" + (" · X 逃跑" if sess.is_flee_allowed() else "") if controllable else "已暂停"

	var actions := sess.get_duel_actions()
	var sel := sess.get_selected_action_index()

	var sig := "D|%d|%d" % [sel, actions.size()]
	for a in actions:
		sig += "|%s:%s:%s" % [String(a.get("action_id", "")), String(a.get("detail_id", "")), str(a.get("any_can_spare", a.get("count", "")))]
	if sig != _cached_duel_sig:
		_cached_duel_sig = sig
		_scroll_drag_active = false
		_scroll_drag_pointer = -2
		for child in _commands_bar.get_children():
			_commands_bar.remove_child(child)
			child.queue_free()
		_command_buttons.clear()

		for i in range(actions.size()):
			var act := actions[i]
			var act_id := act["action_id"] as StringName
			var detail_id := String(act.get("detail_id", ""))
			var btn := Button.new()
			btn.focus_mode = Control.FOCUS_NONE
			btn.mouse_filter = Control.MOUSE_FILTER_PASS
			btn.add_theme_font_size_override(&"font_size", 12)
			var prefix := "▶ " if i == sel else "  "
			match act_id:
				&"strike":
					btn.text = prefix + "攻击"
				&"guard":
					btn.text = prefix + "防御(攒饶恕)"
				&"item":
					btn.text = "%s%s×%d" % [prefix, _resolve_item_display_name(detail_id), int(act.get("count", 0))]
				&"spare":
					var ready := "*" if bool(act.get("any_can_spare", false)) else ""
					btn.text = prefix + "饶恕" + ready
				&"flee":
					btn.text = prefix + "逃跑"
				_:
					btn.text = prefix + String(act.get("label", ""))
			btn.gui_input.connect(_on_scrollable_gui_input.bind(btn))
			btn.pressed.connect(func() -> void: _on_duel_button_clicked(act_id, detail_id))
			_commands_bar.add_child(btn)
			_command_buttons.append(btn)
		call_deferred(&"_sync_commands_scroll_height")

	var duel_scroll_key := "D|%d|%d" % [sel, _command_buttons.size()]
	if duel_scroll_key != _last_duel_scroll_key:
		_last_duel_scroll_key = duel_scroll_key
		if sel >= 0 and sel < _command_buttons.size():
			_schedule_active_selection_visibility_sync()


func _connect_selection_visibility_signals() -> void:
	# 监听滚动容器与内容容器的原生尺寸/重排及滚动条范围变化（Range.changed 仅在 page/max_value 变更时触发，
	# 玩家鼠标滚轮或触控拖动仅改 value 不触发 changed，因此绝不干扰手动浏览）
	var scroll_ctrls: Array[ScrollContainer] = [_enemies_scroll, _submenu_scroll, _commands_scroll]
	for scroll_ctrl in scroll_ctrls:
		scroll_ctrl.resized.connect(_schedule_active_selection_visibility_sync)
	var inner_ctrls: Array[Container] = [_enemies_box, _submenu_box, _commands_bar]
	for inner_ctrl in inner_ctrls:
		inner_ctrl.resized.connect(_schedule_active_selection_visibility_sync)
	var h_bar := _enemies_scroll.get_h_scroll_bar()
	if h_bar != null:
		h_bar.changed.connect(_schedule_active_selection_visibility_sync)
	var v_scrolls: Array[ScrollContainer] = [_submenu_scroll, _commands_scroll]
	for v_scroll in v_scrolls:
		var v_bar := v_scroll.get_v_scroll_bar()
		if v_bar != null:
			v_bar.changed.connect(_schedule_active_selection_visibility_sync)


func _sync_commands_scroll_height() -> void:
	if not is_node_ready() or not is_instance_valid(_commands_scroll) or not is_instance_valid(_commands_bar):
		return
	var max_h := 84.0 if _is_duel_mode else 60.0
	var bar_h := maxf(_commands_bar.get_combined_minimum_size().y, _commands_bar.size.y)
	var target_h := clampf(bar_h + 2.0, 30.0, max_h)
	if not is_equal_approx(_commands_scroll.custom_minimum_size.y, target_h):
		_commands_scroll.custom_minimum_size = Vector2(0.0, target_h)
		_schedule_active_selection_visibility_sync()


func _schedule_active_selection_visibility_sync() -> void:
	if _selection_vis_sync_queued or not is_node_ready() or not visible:
		return
	if _battle == null or not is_instance_valid(_battle) or not _battle.is_battle_active():
		return
	_selection_vis_sync_queued = true
	call_deferred(&"_flush_active_selection_visibility")


func _flush_active_selection_visibility() -> void:
	_selection_vis_sync_queued = false
	if not is_instance_valid(self) or not is_inside_tree() or not visible:
		return
	if _battle == null or not is_instance_valid(_battle) or not _battle.is_battle_active():
		return
	var session := _battle.get_active_session()
	if session == null or not session.is_active():
		return

	var hi_enemy := _resolve_highlighted_enemy_index(session)
	if hi_enemy >= 0 and hi_enemy < _enemy_cards.size():
		_ensure_control_visible_now(_enemies_scroll, _enemy_cards[hi_enemy])

	if session is BulletTurnBattleSession:
		var bs := session as BulletTurnBattleSession
		if bs.get_phase() == BulletTurnBattleSession.Phase.PLAYER_MENU and bs.is_in_submenu() and _submenu_scroll.visible:
			var sel := bs.get_submenu_index()
			if sel >= 0 and sel < _submenu_buttons.size():
				_ensure_control_visible_now(_submenu_scroll, _submenu_buttons[sel])
	elif session is MinimalDuelBattleSession and _commands_scroll.visible:
		var ds := session as MinimalDuelBattleSession
		var sel := ds.get_selected_action_index()
		if sel >= 0 and sel < _command_buttons.size():
			_ensure_control_visible_now(_commands_scroll, _command_buttons[sel])


static func _ensure_control_visible_now(scroll: ScrollContainer, target: Control) -> void:
	if not is_instance_valid(scroll) or not is_instance_valid(target):
		return
	if not scroll.is_inside_tree() or not target.is_inside_tree():
		return
	scroll.ensure_control_visible(target)


## 触屏/指针拖动列表守卫：当拖动距离达到滚动死区（12px）时标记拖动中，避免抬手时将正常滑动误判为点击使用物品或提交指令。
## 触屏事件在子按钮与父 ScrollContainer 冒泡时会转换到各自局部坐标系，因此经发送控件逆变换回统一画布坐标后再测距。
func _on_scrollable_gui_input(event: InputEvent, source: Control = null) -> void:
	if event is InputEventScreenTouch:
		var tev := event as InputEventScreenTouch
		var pos := _to_canvas_pos(tev.position, source)
		if tev.pressed:
			_scroll_drag_pointer = tev.index
			_scroll_drag_start = pos
			_scroll_drag_active = false
		elif tev.index == _scroll_drag_pointer:
			_scroll_drag_pointer = -2
			if _scroll_drag_active:
				call_deferred(&"_clear_scroll_drag_flag")
	elif event is InputEventScreenDrag:
		var dev := event as InputEventScreenDrag
		var pos := _to_canvas_pos(dev.position, source)
		if dev.index == _scroll_drag_pointer and pos.distance_to(_scroll_drag_start) >= 12.0:
			_scroll_drag_active = true
	elif event is InputEventMouseButton:
		var mev := event as InputEventMouseButton
		if mev.device == InputEvent.DEVICE_ID_EMULATION and _scroll_drag_pointer >= 0:
			return
		if mev.button_index == MOUSE_BUTTON_LEFT:
			if mev.pressed:
				_scroll_drag_pointer = -1
				_scroll_drag_start = mev.global_position
				_scroll_drag_active = false
			elif _scroll_drag_pointer == -1:
				_scroll_drag_pointer = -2
				if _scroll_drag_active:
					call_deferred(&"_clear_scroll_drag_flag")
	elif event is InputEventMouseMotion:
		var mmev := event as InputEventMouseMotion
		if mmev.device == InputEvent.DEVICE_ID_EMULATION and _scroll_drag_pointer >= 0:
			return
		if _scroll_drag_pointer == -1 and (mmev.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
			if mmev.global_position.distance_to(_scroll_drag_start) >= 12.0:
				_scroll_drag_active = true


static func _to_canvas_pos(local_pos: Vector2, source: Control) -> Vector2:
	if source != null and is_instance_valid(source) and source.is_inside_tree():
		return source.get_global_transform_with_canvas() * local_pos
	return local_pos


func _clear_scroll_drag_flag() -> void:
	_scroll_drag_active = false


func _on_bullet_command_clicked(cmd: BulletTurnBattleSession.Command) -> void:
	if _scroll_drag_active:
		return
	if _battle == null or not is_instance_valid(_battle) or not _battle.can_accept_battle_control():
		return
	var sess := _battle.get_active_session() as BulletTurnBattleSession
	if sess == null or sess.select_command(cmd, true) != OK:
		return
	_cached_sub_sig = ""
	_cached_duel_sig = ""
	_last_submenu_scroll_key = ""
	if is_node_ready() and is_instance_valid(_submenu_scroll):
		_submenu_scroll.scroll_vertical = 0
	_refresh_frame()


func _on_bullet_submenu_clicked(cmd: BulletTurnBattleSession.Command, opt: Dictionary) -> void:
	if _scroll_drag_active:
		return
	if _battle == null or not is_instance_valid(_battle) or not _battle.can_accept_battle_control():
		return
	var sess := _battle.get_active_session() as BulletTurnBattleSession
	if sess == null or sess.get_phase() != BulletTurnBattleSession.Phase.PLAYER_MENU:
		return
	if not sess.is_in_submenu() or sess.get_selected_command() != cmd:
		return
	match cmd:
		BulletTurnBattleSession.Command.FIGHT, BulletTurnBattleSession.Command.ACT:
			sess.submit_player_action(cmd, int(opt.get("target_index", 0)))
		BulletTurnBattleSession.Command.ITEM:
			sess.submit_player_action(cmd, 0, String(opt.get("id", "")))
		BulletTurnBattleSession.Command.MERCY:
			sess.submit_player_action(cmd, -1, String(opt.get("id", "spare")))
	_battle.poll_completion()


func _on_enemy_dialogue_continue_pressed() -> void:
	if _battle == null or not is_instance_valid(_battle) or not _battle.can_accept_battle_control():
		return
	var sess := _battle.get_active_session() as BulletTurnBattleSession
	if sess != null and sess.get_phase() == BulletTurnBattleSession.Phase.ENEMY_DIALOGUE:
		sess.advance_dialogue()
		_battle.poll_completion()


func _on_duel_button_clicked(act_id: StringName, detail_id: String) -> void:
	if _scroll_drag_active:
		return
	if _battle == null or not is_instance_valid(_battle) or not _battle.can_accept_battle_control():
		return
	var sess := _battle.get_active_session() as MinimalDuelBattleSession
	if sess == null:
		return
	var alive_idx := _first_alive_enemy_index(sess)
	match act_id:
		&"strike":
			if alive_idx >= 0:
				sess.submit_duel_action(&"strike", alive_idx)
		&"guard":
			sess.submit_duel_action(&"guard", maxi(0, alive_idx))
		&"item":
			sess.submit_duel_action(&"item", 0, detail_id)
		&"spare":
			sess.submit_duel_action(&"spare", -1)
		&"flee":
			sess.submit_duel_action(&"flee")
	_battle.poll_completion()


func _resolve_item_display_name(item_id: String) -> String:
	if _registry != null and _registry.has_entry("items", item_id):
		var entry := _registry.get_entry("items", item_id)
		var disp := String(entry.get("display_name", item_id))
		if not disp.is_empty():
			return disp
	return item_id


static func _first_alive_enemy_index(sess: BattleSession) -> int:
	var enemies := sess.get_enemies_snapshot()
	for i in range(enemies.size()):
		if not bool(enemies[i].get("defeated", false)) and not bool(enemies[i].get("spared", false)):
			return i
	return -1


static func _format_bullet_feedback(raw: String) -> String:
	if raw.is_empty():
		return ""
	if raw.begins_with("hit:"):
		var parts := raw.split(":")
		if parts.size() >= 3:
			return "造成了 %s 点伤害！" % parts[2]
	if raw.begins_with("item:"):
		return "使用了恢复道具！"
	if raw == "spare:not_ready":
		return "对方尚未愿意停手，试着用 ACT 安抚。"
	return raw


static func _format_duel_log(raw: String) -> String:
	if raw.is_empty():
		return ""
	if raw.begins_with("strike:"):
		var parts := raw.split(":")
		if parts.size() >= 3:
			return "你挥击造成 %s 点伤害，随后迎击对方反攻！" % parts[2]
	if raw == "guard":
		return "你摆出防御姿态减轻了反击，对手显露出可饶恕的松动！"
	if raw.begins_with("item:"):
		return "你使用了道具恢复体力！"
	if raw == "spare":
		return "对手尚未放松警惕，先尝试防御积累饶恕。"
	return raw
