# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
@tool
extends ScrollContainer
## 工作台「房间与瓦片」独立原生页签控件（Step 5D 批 3B · ADR-0017）：
## - 承接房间列表、基础房间表单（含 bgm_resource_id）、门锚点与返回出口、9 项白名单预设与即时轻扫摘要；
## - 新增 TileMapLayer 自动发现与 tile_layer_atlases 图集映射辅助，如实展示 PackExporter 的导出优先级
##   （图层节点元数据 atlas_resource_id 优先于房间映射，含显式空元数据、改名/失效键处理与手工映射保留），
##   绝不在用户不知情时删改节点元数据，亦不凭 collision_enabled 对最终碰撞作绝对保证。

signal room_selected(index: int)
signal room_open_requested(index: int)
signal new_room_requested()
signal register_current_scene_requested()
signal remove_room_requested(index: int)
signal apply_room_form_requested(fields: Dictionary)
signal add_return_portal_requested()
signal preset_requested(preset_id: String)
signal manual_quick_check_requested()
signal tile_atlases_updated(room_index: int, atlases: Dictionary, status_message: String)
signal clear_layer_meta_atlas_requested(node_path: String)
signal anchor_input_changed()
signal refresh_tiles_requested()

var room_list: ItemList
var new_room_btn: Button
var register_current_room_btn: Button
var open_room_btn: Button
var remove_room_btn: Button

var room_id_edit: LineEdit
var room_name_edit: LineEdit
var room_scene_edit: LineEdit
var room_mode_option: OptionButton
var room_mode_custom_edit: LineEdit
var room_anchor_option: OptionButton
var room_anchor_custom_edit: LineEdit
var room_anchor_entry_edit: LineEdit
var room_anchor_label_edit: LineEdit
var room_bgm_option: OptionButton
var room_bgm_custom_edit: LineEdit
var apply_room_btn: Button
var add_return_portal_btn: Button
var room_target_hint_label: Label

# 3B 瓦片图层与图集映射辅助区域
var tile_source_label: Label
var refresh_tiles_btn: Button
var tile_layer_list: ItemList
var tile_detail_label: Label
var tile_layer_name_edit: LineEdit
var tile_atlas_option: OptionButton
var tile_atlas_custom_edit: LineEdit
var apply_tile_atlas_btn: Button
var remove_tile_atlas_btn: Button
var clear_layer_meta_btn: Button
var unmatched_atlas_list: ItemList
var remap_unmatched_btn: Button
var remove_unmatched_btn: Button

var preset_spawn_btn: Button
var preset_npc_btn: Button
var preset_chest_btn: Button
var preset_portal_btn: Button
var preset_cond_portal_btn: Button
var preset_encounter_btn: Button
var preset_solid_btn: Button
var preset_vis_tile_btn: Button
var preset_solid_tile_btn: Button

var quick_check_btn: Button
var quick_summary_label: Label

var _syncing_ui: bool = false
var _busy: bool = false
var _selected_room_index: int = -1
var _last_tile_inspection: Dictionary = {}
var _selected_layer_idx: int = -1
var _selected_unmatched_idx: int = -1


func _init() -> void:
	name = "房间与瓦片"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_build_ui()


func _build_ui() -> void:
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 6)
	add_child(box)

	var r_head := HBoxContainer.new()
	var r_lbl := Label.new()
	r_lbl.text = "已登记房间"
	r_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	new_room_btn = Button.new()
	new_room_btn.text = "+新建房间"
	new_room_btn.pressed.connect(func() -> void: new_room_requested.emit())
	register_current_room_btn = Button.new()
	register_current_room_btn.text = "+登记当前场景"
	register_current_room_btn.pressed.connect(func() -> void: register_current_scene_requested.emit())
	open_room_btn = Button.new()
	open_room_btn.text = "打开"
	open_room_btn.pressed.connect(func() -> void:
		if _selected_room_index >= 0:
			room_open_requested.emit(_selected_room_index)
	)
	remove_room_btn = Button.new()
	remove_room_btn.text = "移除"
	remove_room_btn.pressed.connect(func() -> void:
		if _selected_room_index >= 0:
			remove_room_requested.emit(_selected_room_index)
	)
	r_head.add_child(r_lbl)
	r_head.add_child(new_room_btn)
	r_head.add_child(register_current_room_btn)
	r_head.add_child(open_room_btn)
	r_head.add_child(remove_room_btn)
	box.add_child(r_head)

	room_list = ItemList.new()
	room_list.custom_minimum_size = Vector2(0.0, 82.0)
	room_list.item_selected.connect(func(idx: int) -> void:
		if not _syncing_ui:
			_selected_room_index = idx
			room_selected.emit(idx)
	)
	room_list.item_activated.connect(func(idx: int) -> void:
		if idx >= 0:
			room_open_requested.emit(idx)
	)
	box.add_child(room_list)

	# 基础房间配置表单（含 3B 房间 BGM 选填）
	var form := GridContainer.new()
	form.columns = 2
	room_id_edit = _add_form_line(form, "房间 ID:")
	room_name_edit = _add_form_line(form, "显示名称:")
	room_scene_edit = _add_form_line(form, "场景路径:")

	var mode_lbl := Label.new()
	mode_lbl.text = "探索模式:"
	var mode_box := VBoxContainer.new()
	mode_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	room_mode_option = OptionButton.new()
	room_mode_option.item_selected.connect(func(_idx: int) -> void:
		room_mode_custom_edit.visible = (String(room_mode_option.get_item_metadata(room_mode_option.selected)) == "__CUSTOM__")
	)
	room_mode_custom_edit = LineEdit.new()
	room_mode_custom_edit.placeholder_text = "留空用默认，或手填模式 ID"
	room_mode_custom_edit.visible = false
	mode_box.add_child(room_mode_option)
	mode_box.add_child(room_mode_custom_edit)
	form.add_child(mode_lbl)
	form.add_child(mode_box)

	var anc_lbl := Label.new()
	anc_lbl.text = "宿主门锚点:"
	var anc_box := VBoxContainer.new()
	anc_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	room_anchor_option = OptionButton.new()
	room_anchor_option.item_selected.connect(func(_idx: int) -> void:
		room_anchor_custom_edit.visible = (String(room_anchor_option.get_item_metadata(room_anchor_option.selected)) == "__CUSTOM__")
		if not _syncing_ui:
			anchor_input_changed.emit()
	)
	room_anchor_custom_edit = LineEdit.new()
	room_anchor_custom_edit.placeholder_text = "输入宿主门锚点 ID（非目标地图 ID）"
	room_anchor_custom_edit.visible = false
	room_anchor_custom_edit.text_changed.connect(func(_txt: String) -> void:
		if not _syncing_ui:
			anchor_input_changed.emit()
	)
	anc_box.add_child(room_anchor_option)
	anc_box.add_child(room_anchor_custom_edit)
	form.add_child(anc_lbl)
	form.add_child(anc_box)

	room_anchor_entry_edit = _add_form_line(form, "锚点落点入口:")
	room_anchor_label_edit = _add_form_line(form, "锚点入口文案:")

	var bgm_lbl := Label.new()
	bgm_lbl.text = "房间 BGM:"
	var bgm_box := VBoxContainer.new()
	bgm_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	room_bgm_option = OptionButton.new()
	room_bgm_option.item_selected.connect(func(_idx: int) -> void:
		room_bgm_custom_edit.visible = (String(room_bgm_option.get_item_metadata(room_bgm_option.selected)) == "__CUSTOM__")
	)
	room_bgm_custom_edit = LineEdit.new()
	room_bgm_custom_edit.placeholder_text = "可选：音频资源 ID（默认支持 OGG/WAV/MP3）"
	room_bgm_custom_edit.visible = false
	bgm_box.add_child(room_bgm_option)
	bgm_box.add_child(room_bgm_custom_edit)
	form.add_child(bgm_lbl)
	form.add_child(bgm_box)
	box.add_child(form)

	var form_btns := HBoxContainer.new()
	apply_room_btn = Button.new()
	apply_room_btn.text = "应用房间配置"
	apply_room_btn.pressed.connect(func() -> void:
		apply_room_form_requested.emit(collect_room_form_fields())
	)
	add_return_portal_btn = Button.new()
	add_return_portal_btn.text = "+添加返回原地图出口"
	add_return_portal_btn.tooltip_text = "按所选门锚点的宿主地图（host_map_id）与返回出生点自动创建 MapPortal2D"
	add_return_portal_btn.pressed.connect(func() -> void: add_return_portal_requested.emit())
	form_btns.add_child(apply_room_btn)
	form_btns.add_child(add_return_portal_btn)
	box.add_child(form_btns)

	room_target_hint_label = Label.new()
	room_target_hint_label.visible = false
	room_target_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	room_target_hint_label.add_theme_color_override("font_color", Color(0.95, 0.82, 0.45))
	box.add_child(room_target_hint_label)

	# 3B 瓦片图层与图集映射辅助
	box.add_child(HSeparator.new())
	var t_head := HBoxContainer.new()
	var t_lbl := Label.new()
	t_lbl.text = "瓦片图层与图集映射（tile_layer_atlases）"
	t_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	refresh_tiles_btn = Button.new()
	refresh_tiles_btn.text = "刷新图层"
	refresh_tiles_btn.pressed.connect(func() -> void: refresh_tiles_requested.emit())
	t_head.add_child(t_lbl)
	t_head.add_child(refresh_tiles_btn)
	box.add_child(t_head)

	tile_source_label = Label.new()
	tile_source_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tile_source_label.text = "选择房间后将列出其 TileMapLayer 及实际生效图集来源。"
	box.add_child(tile_source_label)

	tile_layer_list = ItemList.new()
	tile_layer_list.custom_minimum_size = Vector2(0.0, 74.0)
	tile_layer_list.item_selected.connect(func(idx: int) -> void:
		if not _syncing_ui:
			_selected_layer_idx = idx
			_sync_selected_tile_layer_editor(_busy)
			_refresh_unmatched_buttons(_busy)
	)
	box.add_child(tile_layer_list)

	tile_detail_label = Label.new()
	tile_detail_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tile_detail_label.add_theme_color_override("font_color", Color(0.85, 0.9, 0.95))
	box.add_child(tile_detail_label)

	var t_form := GridContainer.new()
	t_form.columns = 2
	tile_layer_name_edit = _add_form_line(t_form, "图层名:")
	tile_layer_name_edit.placeholder_text = "选择上方图层，或手填 TileMapLayer 节点名"

	var ta_lbl := Label.new()
	ta_lbl.text = "房间映射图集:"
	var ta_box := VBoxContainer.new()
	ta_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tile_atlas_option = OptionButton.new()
	tile_atlas_option.item_selected.connect(func(_idx: int) -> void:
		tile_atlas_custom_edit.visible = (String(tile_atlas_option.get_item_metadata(tile_atlas_option.selected)) == "__CUSTOM__")
	)
	tile_atlas_custom_edit = LineEdit.new()
	tile_atlas_custom_edit.placeholder_text = "留空走无图集回退，或填贴图资源 ID（PNG/WebP/JPG）"
	tile_atlas_custom_edit.visible = false
	ta_box.add_child(tile_atlas_option)
	ta_box.add_child(tile_atlas_custom_edit)
	t_form.add_child(ta_lbl)
	t_form.add_child(ta_box)
	box.add_child(t_form)

	var t_btns := HBoxContainer.new()
	apply_tile_atlas_btn = Button.new()
	apply_tile_atlas_btn.text = "设置房间图层映射"
	apply_tile_atlas_btn.pressed.connect(_on_apply_tile_atlas_pressed)
	remove_tile_atlas_btn = Button.new()
	remove_tile_atlas_btn.text = "移除此层映射"
	remove_tile_atlas_btn.pressed.connect(_on_remove_tile_atlas_pressed)
	clear_layer_meta_btn = Button.new()
	clear_layer_meta_btn.text = "清除节点元数据"
	clear_layer_meta_btn.tooltip_text = "该图层自身设置了 atlas_resource_id 元数据（优先于房间映射）；点击可经原生撤销清除该元数据以改用房间映射"
	clear_layer_meta_btn.visible = false
	clear_layer_meta_btn.pressed.connect(_on_clear_layer_meta_pressed)
	t_btns.add_child(apply_tile_atlas_btn)
	t_btns.add_child(remove_tile_atlas_btn)
	t_btns.add_child(clear_layer_meta_btn)
	box.add_child(t_btns)

	var u_lbl := Label.new()
	u_lbl.text = "未匹配到活动图层的既有映射（图层改名/删除或场景未保存时显示）："
	u_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(u_lbl)

	unmatched_atlas_list = ItemList.new()
	unmatched_atlas_list.custom_minimum_size = Vector2(0.0, 48.0)
	unmatched_atlas_list.item_selected.connect(func(idx: int) -> void:
		_selected_unmatched_idx = idx
		_refresh_unmatched_buttons(_busy)
	)
	box.add_child(unmatched_atlas_list)

	var u_btns := HBoxContainer.new()
	remap_unmatched_btn = Button.new()
	remap_unmatched_btn.text = "迁移到当前所选图层"
	remap_unmatched_btn.disabled = true
	remap_unmatched_btn.pressed.connect(_on_remap_unmatched_pressed)
	remove_unmatched_btn = Button.new()
	remove_unmatched_btn.text = "删除该失效映射"
	remove_unmatched_btn.disabled = true
	remove_unmatched_btn.pressed.connect(_on_remove_unmatched_pressed)
	u_btns.add_child(remap_unmatched_btn)
	u_btns.add_child(remove_unmatched_btn)
	box.add_child(u_btns)

	# 常用白名单组件一键插入（3A 原有 9 项）
	box.add_child(HSeparator.new())
	var p_lbl := Label.new()
	p_lbl.text = "常用白名单组件一键插入（走原生撤销/重做，自动设 owner）"
	box.add_child(p_lbl)

	var p_grid := GridContainer.new()
	p_grid.columns = 3
	preset_spawn_btn = _add_preset_btn(p_grid, "+出生点", func() -> void: preset_requested.emit("spawn"))
	preset_npc_btn = _add_preset_btn(p_grid, "+NPC交互", func() -> void: preset_requested.emit("npc"))
	preset_chest_btn = _add_preset_btn(p_grid, "+宝箱预设", func() -> void: preset_requested.emit("chest"))
	preset_portal_btn = _add_preset_btn(p_grid, "+普通出口", func() -> void: preset_requested.emit("portal"))
	preset_cond_portal_btn = _add_preset_btn(p_grid, "+条件门预设", func() -> void: preset_requested.emit("cond_portal"))
	preset_encounter_btn = _add_preset_btn(p_grid, "+遭遇区域", func() -> void: preset_requested.emit("encounter"))
	preset_solid_btn = _add_preset_btn(p_grid, "+矩形碰撞", func() -> void: preset_requested.emit("solid"))
	preset_vis_tile_btn = _add_preset_btn(p_grid, "+视觉瓦片层", func() -> void: preset_requested.emit("vis_tile"))
	preset_solid_tile_btn = _add_preset_btn(p_grid, "+碰撞瓦片层", func() -> void: preset_requested.emit("solid_tile"))
	box.add_child(p_grid)

	box.add_child(HSeparator.new())
	var q_row := HBoxContainer.new()
	quick_summary_label = Label.new()
	quick_summary_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	quick_summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	quick_check_btn = Button.new()
	quick_check_btn.text = "立即轻扫"
	quick_check_btn.pressed.connect(func() -> void: manual_quick_check_requested.emit())
	q_row.add_child(quick_summary_label)
	q_row.add_child(quick_check_btn)
	box.add_child(q_row)


func collect_room_form_fields() -> Dictionary:
	return {
		"id": room_id_edit.text.strip_edges(),
		"display_name": room_name_edit.text.strip_edges(),
		"scene_path": room_scene_edit.text.strip_edges(),
		"exploration_mode_id": read_selected_mode_value(),
		"portal_anchor_id": read_selected_anchor_value(),
		"portal_target_entry_id": room_anchor_entry_edit.text.strip_edges(),
		"portal_label": room_anchor_label_edit.text.strip_edges(),
		"bgm_resource_id": read_selected_bgm_value(),
	}


func read_selected_mode_value() -> String:
	if room_mode_option.selected < 0:
		return ""
	var meta := String(room_mode_option.get_item_metadata(room_mode_option.selected))
	return room_mode_custom_edit.text.strip_edges() if meta == "__CUSTOM__" else meta


func read_selected_anchor_value() -> String:
	if room_anchor_option.selected < 0:
		return ""
	var meta := String(room_anchor_option.get_item_metadata(room_anchor_option.selected))
	return room_anchor_custom_edit.text.strip_edges() if meta == "__CUSTOM__" else meta


func read_selected_bgm_value() -> String:
	if room_bgm_option.selected < 0:
		return ""
	var meta := String(room_bgm_option.get_item_metadata(room_bgm_option.selected))
	return room_bgm_custom_edit.text.strip_edges() if meta == "__CUSTOM__" else meta


func read_selected_tile_atlas_value() -> String:
	if tile_atlas_option.selected < 0:
		return ""
	var meta := String(tile_atlas_option.get_item_metadata(tile_atlas_option.selected))
	return tile_atlas_custom_edit.text.strip_edges() if meta == "__CUSTOM__" else meta


## 刷新房间列表、表单下拉与按钮状态（由主面板在工程/快照/房间选择变化时调用）。
func refresh_rooms(
	state: Object,
	selected_index: int,
	edited_root: Node,
	busy: bool
) -> int:
	_syncing_ui = true
	room_list.clear()
	var entries: Array = state.call("get_room_entries") if state.call("has_project") else []
	for i in range(entries.size()):
		var e := entries[i] as Dictionary
		var rid := String(e.get("id", ""))
		var dname := String(e.get("display_name", ""))
		var anchor := String(e.get("portal_anchor_id", ""))
		var tag := " [锚点:%s]" % anchor if not anchor.is_empty() else ""
		room_list.add_item("%s (%s)%s" % [rid, dname, tag])

	_selected_room_index = selected_index
	if _selected_room_index >= entries.size():
		_selected_room_index = entries.size() - 1
	elif _selected_room_index < 0 and not entries.is_empty():
		_selected_room_index = 0
	if _selected_room_index >= 0:
		room_list.select(_selected_room_index)

	_rebuild_dropdowns(state)

	var has_sel: bool = bool(state.call("has_project")) and _selected_room_index >= 0 and _selected_room_index < entries.size()
	if has_sel:
		var sel := entries[_selected_room_index] as Dictionary
		room_id_edit.text = String(sel.get("id", ""))
		room_name_edit.text = String(sel.get("display_name", ""))
		room_scene_edit.text = String(sel.get("scene_path", ""))
		room_anchor_entry_edit.text = String(sel.get("portal_target_entry_id", "default"))
		room_anchor_label_edit.text = String(sel.get("portal_label", ""))
		_select_option_value(room_mode_option, room_mode_custom_edit, String(sel.get("exploration_mode_id", "")))
		_select_option_value(room_anchor_option, room_anchor_custom_edit, String(sel.get("portal_anchor_id", "")))
		_select_option_value(room_bgm_option, room_bgm_custom_edit, String(sel.get("bgm_resource_id", "")))
	else:
		room_id_edit.text = ""
		room_name_edit.text = ""
		room_scene_edit.text = ""
		room_anchor_entry_edit.text = "default"
		room_anchor_label_edit.text = ""
		_select_option_value(room_mode_option, room_mode_custom_edit, "")
		_select_option_value(room_anchor_option, room_anchor_custom_edit, "")
		_select_option_value(room_bgm_option, room_bgm_custom_edit, "")

	refresh_action_buttons(state, edited_root, busy)
	refresh_tile_layer_inspection(state, edited_root, busy)
	_syncing_ui = false
	return _selected_room_index


func refresh_action_buttons(state: Object, edited_root: Node, busy: bool) -> void:
	_busy = busy
	var has_proj: bool = bool(state.call("has_project"))
	var is_dp: bool = has_proj and String(state.call("get_pack_kind")) == "datapack"
	var entries: Array = state.call("get_room_entries") if has_proj else []
	var has_sel := has_proj and _selected_room_index >= 0 and _selected_room_index < entries.size()
	open_room_btn.disabled = not has_sel
	remove_room_btn.disabled = not has_sel or busy
	apply_room_btn.disabled = not has_sel or busy
	new_room_btn.disabled = (not is_dp) or busy
	register_current_room_btn.disabled = (not is_dp) or busy

	var cur_anchor := read_selected_anchor_value()
	var anchor_valid := not cur_anchor.is_empty() and bool((state.call("resolve_anchor_return_target", cur_anchor) as Dictionary).get("ok", false))
	var active_matches := _is_selected_room_active(entries, edited_root)
	add_return_portal_btn.disabled = busy or not has_sel or not anchor_valid or not active_matches
	if has_sel and not active_matches:
		var sel_id := String((entries[_selected_room_index] as Dictionary).get("id", ""))
		room_target_hint_label.visible = true
		room_target_hint_label.text = "提示：当前编辑场景与所选房间「%s」不一致，请先点击「打开」或双击房间列表切换后再添加返回出口或修改节点元数据。" % sel_id
		add_return_portal_btn.tooltip_text = room_target_hint_label.text
	else:
		room_target_hint_label.visible = false
		room_target_hint_label.text = ""
		add_return_portal_btn.tooltip_text = "按所选门锚点的宿主地图（host_map_id）与返回出生点自动创建 MapPortal2D"

	apply_tile_atlas_btn.disabled = not has_sel or busy
	remove_tile_atlas_btn.disabled = not has_sel or busy
	refresh_tiles_btn.disabled = not has_sel or busy
	var is_active_insp := bool(_last_tile_inspection.get("is_active_scene", false))
	clear_layer_meta_btn.disabled = busy or (not is_active_insp)
	_refresh_unmatched_buttons(busy)


func refresh_tile_layer_inspection(state: Object, edited_root: Node, busy: bool) -> void:
	_busy = busy
	var prev_sync := _syncing_ui
	_syncing_ui = true
	tile_layer_list.clear()
	unmatched_atlas_list.clear()
	_selected_unmatched_idx = -1

	if not bool(state.call("has_project")) or _selected_room_index < 0:
		_last_tile_inspection = {}
		_selected_layer_idx = -1
		tile_source_label.text = "请先选择已登记的玩家房间。"
		tile_detail_label.text = ""
		tile_layer_name_edit.text = ""
		clear_layer_meta_btn.visible = false
		_refresh_unmatched_buttons(busy)
		_syncing_ui = prev_sync
		return

	_last_tile_inspection = state.call("inspect_room_tile_layers", _selected_room_index, edited_root) as Dictionary
	var src := String(_last_tile_inspection.get("source", "missing"))
	var layers: Array = _last_tile_inspection.get("layers", [])
	var unmatched: Array = _last_tile_inspection.get("unmatched_mappings", [])
	var has_dup := bool(_last_tile_inspection.get("has_duplicate_names", false))

	if src == "live_scene":
		tile_source_label.text = "图层来源：当前编辑器活动房间（实时，发现 %d 个 TileMapLayer）。%s" % [
			layers.size(),
			"⚠ 检测到重名图层，请在场景树重命名以防映射冲突。" if has_dup else "",
		]
	elif src == "saved_disk":
		tile_source_label.text = "图层来源：磁盘已保存房间（当前活动场景不是此房间；仅只读查看，修改节点元数据前请先点「打开」）。%s" % (
			"⚠ 检测到重名图层。" if has_dup else ""
		)
	else:
		tile_source_label.text = String(_last_tile_inspection.get("message", "未找到房间场景。"))

	for item_raw in layers:
		var info := item_raw as Dictionary
		var ln := String(info.get("name", ""))
		var eff := String(info.get("effective_atlas", ""))
		var eff_src := String(info.get("effective_source", "none"))
		var src_tag := ""
		match eff_src:
			"meta":
				src_tag = "生效:%s [节点元数据优先]" % eff
			"meta_empty":
				src_tag = "生效:(空) [节点元数据显式留空，覆盖房间映射]"
			"room_map":
				src_tag = "生效:%s [房间映射]" % eff
			_:
				src_tag = "生效:无图集(纯色回退)"
		var dup_tag := "[重名!] " if bool(info.get("duplicate_name", false)) else ""
		var col_tag := String(info.get("collision_hint", ""))
		tile_layer_list.add_item("%s%s · %s · %s" % [dup_tag, ln, src_tag, col_tag])

	for u_raw in unmatched:
		var u := u_raw as Dictionary
		unmatched_atlas_list.add_item("%s -> %s（未匹配到当前启用图层）" % [String(u.get("layer_name", "")), String(u.get("atlas_resource_id", ""))])

	if _selected_layer_idx >= layers.size():
		_selected_layer_idx = layers.size() - 1
	if _selected_layer_idx < 0 and not layers.is_empty():
		_selected_layer_idx = 0
	if _selected_layer_idx >= 0 and _selected_layer_idx < layers.size():
		tile_layer_list.select(_selected_layer_idx)
	_sync_selected_tile_layer_editor(busy)
	_refresh_unmatched_buttons(busy)
	_syncing_ui = prev_sync


func get_last_tile_inspection() -> Dictionary:
	return _last_tile_inspection


func _sync_selected_tile_layer_editor(busy: bool = false) -> void:
	var layers: Array = _last_tile_inspection.get("layers", [])
	if _selected_layer_idx < 0 or _selected_layer_idx >= layers.size():
		tile_detail_label.text = "当前房间尚无 TileMapLayer；可点击下方「+视觉瓦片层 / +碰撞瓦片层」添加，或直接手填图层名维护映射。"
		clear_layer_meta_btn.visible = false
		return
	var info := layers[_selected_layer_idx] as Dictionary
	var ln := String(info.get("name", ""))
	var has_meta := bool(info.get("has_meta_atlas", false))
	var meta_val := String(info.get("meta_atlas", ""))
	var room_val := String(info.get("room_mapped_atlas", ""))
	var eff_src := String(info.get("effective_source", "none"))
	var is_active := bool(_last_tile_inspection.get("is_active_scene", false))

	tile_layer_name_edit.text = ln
	_select_option_value(tile_atlas_option, tile_atlas_custom_edit, room_val)

	var detail_parts: Array[String] = [
		"节点：%s · 碰撞说明：%s" % [String(info.get("node_path", ln)), String(info.get("collision_hint", ""))],
	]
	if eff_src == "meta":
		detail_parts.append("⚠ 导出优先级提示：该节点自身设置了元数据 atlas_resource_id='%s'，会优先于房间映射（'%s'）生效；不会自动覆盖节点元数据。" % [meta_val, room_val])
	elif eff_src == "meta_empty":
		detail_parts.append("⚠ 导出优先级提示：该节点元数据 atlas_resource_id 被显式设为空字符串，导出结果将为空（即使房间映射填了 '%s'）；如需改用房间映射，请点「清除节点元数据」。" % room_val)
	elif eff_src == "room_map":
		detail_parts.append("当前生效：房间映射 '%s'（导出时使用此图集 ID，默认贴图加载器支持 PNG/WebP/JPG）。" % room_val)
	else:
		detail_parts.append("当前生效：无图集（运行时使用纯色回退表现，符合既有协议）。")
	if bool(info.get("duplicate_name", false)):
		detail_parts.append("⚠ 同房间存在多个同名 TileMapLayer，房间映射按图层名匹配，请先重命名节点避免歧义。")
	tile_detail_label.text = "\n".join(detail_parts)

	clear_layer_meta_btn.visible = has_meta
	clear_layer_meta_btn.disabled = busy or (not is_active)


func _refresh_unmatched_buttons(busy: bool = false) -> void:
	var unmatched: Array = _last_tile_inspection.get("unmatched_mappings", [])
	var layers: Array = _last_tile_inspection.get("layers", [])
	var has_u := _selected_unmatched_idx >= 0 and _selected_unmatched_idx < unmatched.size()
	var has_l := _selected_layer_idx >= 0 and _selected_layer_idx < layers.size()
	remove_unmatched_btn.disabled = busy or not has_u
	remap_unmatched_btn.disabled = busy or not has_u or not has_l


func _on_apply_tile_atlas_pressed() -> void:
	if _selected_room_index < 0:
		return
	var lname := tile_layer_name_edit.text.strip_edges()
	if lname.is_empty():
		return
	var atlases: Dictionary = (_last_tile_inspection.get("all_mappings", {}) as Dictionary).duplicate(true)
	var val := read_selected_tile_atlas_value()
	if val.is_empty():
		atlases.erase(lname)
		tile_atlases_updated.emit(_selected_room_index, atlases, "已清空房间映射中的图层 '%s'（若节点无自定义元数据将回退无图集表现）。" % lname)
	else:
		atlases[lname] = val
		var msg := "已更新房间映射：%s -> %s" % [lname, val]
		var layers: Array = _last_tile_inspection.get("layers", [])
		for l_raw in layers:
			var linfo := l_raw as Dictionary
			if String(linfo.get("name", "")) == lname and bool(linfo.get("has_meta_atlas", false)):
				msg += "（注意：该图层存在节点元数据 atlas_resource_id，导出时仍以节点元数据为准，如需生效请点击「清除节点元数据」）"
				break
		tile_atlases_updated.emit(_selected_room_index, atlases, msg)


func _on_remove_tile_atlas_pressed() -> void:
	if _selected_room_index < 0:
		return
	var lname := tile_layer_name_edit.text.strip_edges()
	if lname.is_empty():
		return
	var atlases: Dictionary = (_last_tile_inspection.get("all_mappings", {}) as Dictionary).duplicate(true)
	atlases.erase(lname)
	tile_atlases_updated.emit(_selected_room_index, atlases, "已从房间映射移除图层 '%s'。" % lname)


func _on_clear_layer_meta_pressed() -> void:
	var layers: Array = _last_tile_inspection.get("layers", [])
	if _selected_layer_idx < 0 or _selected_layer_idx >= layers.size():
		return
	var info := layers[_selected_layer_idx] as Dictionary
	var npath := String(info.get("node_path", ""))
	if not npath.is_empty():
		clear_layer_meta_atlas_requested.emit(npath)


func _on_remap_unmatched_pressed() -> void:
	var unmatched: Array = _last_tile_inspection.get("unmatched_mappings", [])
	var layers: Array = _last_tile_inspection.get("layers", [])
	if _selected_unmatched_idx < 0 or _selected_unmatched_idx >= unmatched.size() or _selected_layer_idx < 0 or _selected_layer_idx >= layers.size():
		return
	var u := unmatched[_selected_unmatched_idx] as Dictionary
	var target_name := String((layers[_selected_layer_idx] as Dictionary).get("name", ""))
	var old_name := String(u.get("layer_name", ""))
	var atlas_id := String(u.get("atlas_resource_id", ""))
	if target_name.is_empty() or old_name.is_empty():
		return
	var atlases: Dictionary = (_last_tile_inspection.get("all_mappings", {}) as Dictionary).duplicate(true)
	atlases.erase(old_name)
	atlases[target_name] = atlas_id
	tile_atlases_updated.emit(_selected_room_index, atlases, "已将失效映射 '%s' 迁移至当前图层 '%s' -> '%s'。" % [old_name, target_name, atlas_id])


func _on_remove_unmatched_pressed() -> void:
	var unmatched: Array = _last_tile_inspection.get("unmatched_mappings", [])
	if _selected_unmatched_idx < 0 or _selected_unmatched_idx >= unmatched.size():
		return
	var old_name := String((unmatched[_selected_unmatched_idx] as Dictionary).get("layer_name", ""))
	var atlases: Dictionary = (_last_tile_inspection.get("all_mappings", {}) as Dictionary).duplicate(true)
	atlases.erase(old_name)
	tile_atlases_updated.emit(_selected_room_index, atlases, "已移除未匹配映射 '%s'。" % old_name)


func _rebuild_dropdowns(state: Object) -> void:
	room_mode_option.clear()
	var modes: PackedStringArray = state.call("get_open_exploration_modes")
	var seen_m := {}
	for m in modes:
		var ms := String(m)
		if seen_m.has(ms):
			continue
		seen_m[ms] = true
		room_mode_option.add_item("默认探索模式 (\"\")" if ms.is_empty() else ms)
		room_mode_option.set_item_metadata(room_mode_option.item_count - 1, ms)
	room_mode_option.add_item("自定义手填...")
	room_mode_option.set_item_metadata(room_mode_option.item_count - 1, "__CUSTOM__")

	room_anchor_option.clear()
	room_anchor_option.add_item("无（仅通过普通门连通）")
	room_anchor_option.set_item_metadata(0, "")
	var anchors: Dictionary = state.call("get_open_portal_anchors")
	var a_keys: Array[String] = []
	for k in anchors:
		a_keys.append(String(k))
	a_keys.sort()
	for aid in a_keys:
		var spec := anchors[aid] as Dictionary
		var hmap := String(spec.get("host_map_id", ""))
		var lbl := String(spec.get("label", ""))
		var text := "%s（宿主:%s%s）" % [aid, hmap, (" · " + lbl) if not lbl.is_empty() else ""]
		room_anchor_option.add_item(text)
		room_anchor_option.set_item_metadata(room_anchor_option.item_count - 1, aid)
	room_anchor_option.add_item("自定义手填锚点 ID...")
	room_anchor_option.set_item_metadata(room_anchor_option.item_count - 1, "__CUSTOM__")

	var open_res: PackedStringArray = state.call("get_open_resource_targets")
	room_bgm_option.clear()
	room_bgm_option.add_item("不覆盖（沿用探索默认音乐）")
	room_bgm_option.set_item_metadata(0, "")
	for rid in open_res:
		var rs := String(rid)
		if rs.contains("bgm") or rs.contains("audio") or rs.contains("music"):
			room_bgm_option.add_item(rs + " [开放槽位]")
			room_bgm_option.set_item_metadata(room_bgm_option.item_count - 1, rs)
	room_bgm_option.add_item("自定义手填音频资源 ID...")
	room_bgm_option.set_item_metadata(room_bgm_option.item_count - 1, "__CUSTOM__")

	tile_atlas_option.clear()
	tile_atlas_option.add_item("无图集（使用默认纯色回退）")
	tile_atlas_option.set_item_metadata(0, "")
	for rid in open_res:
		var rs := String(rid)
		if not (rs.contains("bgm") or rs.contains("audio") or rs.contains("music")):
			tile_atlas_option.add_item(rs + " [开放槽位]")
			tile_atlas_option.set_item_metadata(tile_atlas_option.item_count - 1, rs)
	tile_atlas_option.add_item("自定义手填图集资源 ID...")
	tile_atlas_option.set_item_metadata(tile_atlas_option.item_count - 1, "__CUSTOM__")


static func _select_option_value(opt: OptionButton, custom_edit: LineEdit, val: String) -> void:
	for i in range(opt.item_count):
		if String(opt.get_item_metadata(i)) == val:
			opt.select(i)
			custom_edit.visible = false
			custom_edit.text = val
			return
	opt.select(opt.item_count - 1)
	custom_edit.visible = true
	custom_edit.text = val


func _is_selected_room_active(entries: Array, edited_root: Node) -> bool:
	if _selected_room_index < 0 or _selected_room_index >= entries.size() or edited_root == null or not is_instance_valid(edited_root):
		return false
	var sel_scene := _norm_path(String((entries[_selected_room_index] as Dictionary).get("scene_path", "")))
	if sel_scene.is_empty():
		return false
	return _norm_path(edited_root.scene_file_path) == sel_scene


static func _norm_path(p: String) -> String:
	var s := p.strip_edges().replace("\\", "/")
	var sub_idx := s.find("::")
	if sub_idx >= 0:
		s = s.substr(0, sub_idx)
	if s.is_empty():
		return ""
	if s.begins_with("res://"):
		return "res://" + s.substr(6).simplify_path().trim_prefix("/")
	return s.simplify_path()


static func _add_form_line(grid: GridContainer, label_text: String) -> LineEdit:
	var l := Label.new()
	l.text = label_text
	var e := LineEdit.new()
	e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(l)
	grid.add_child(e)
	return e


static func _add_preset_btn(grid: GridContainer, label_text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = label_text
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(cb)
	grid.add_child(b)
	return b
