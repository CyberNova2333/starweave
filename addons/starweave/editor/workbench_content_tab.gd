# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
@tool
extends ScrollContainer
## 工作台「内容与能力」独立原生页签控件（Step 5D 批 3B · ADR-0017）：
## - 5B 内容束（ContentBundleResource）挂载、四类起步模板一键新建、已有 .tres 挂入、多房共享复用与移除引用（绝不删磁盘文件）；
## - 面向当前选中地图对象的日常高频快捷关联（全部走原生 EditorUndoRedoManager，保留手填选项）：
##   InteractableMarker2D（NPC 对话 / 宝箱物品）、EncounterZone2D（遭遇与可选战斗玩法）、MapPortal2D（目标房间与出生点）；
## - 复用 workbench_action_params.gd 为当前检查器选中的包内 ActionCallResource 提供 Dock 侧参数编辑入口；
## - 完整展示能力快照的开放玩法、策略、动作、写入范围、门锚点、覆写槽位与遭遇奖励上限速查。

const _ActionParamsScript := preload("./workbench_action_params.gd")

signal create_bundle_requested()
signal attach_bundle_requested()
signal inspect_resource_requested(res: Resource)
signal create_content_resource_requested(category: String)
signal attach_existing_content_requested(category: String)
signal remove_content_ref_requested(category: String, direct_index: int)
signal scene_node_associated(node: Node, message: String)
signal action_helper_applied(action_res: Resource, message: String)
signal status_message_emitted(message: String)

# 1. 内容束栏
var bundle_status_label: Label
var new_bundle_btn: Button
var attach_bundle_btn: Button
var inspect_bundle_btn: Button

# 2. 5B 内容资源管理
var category_option: OptionButton
var new_content_btn: Button
var attach_existing_btn: Button
var inspect_content_btn: Button
var copy_content_id_btn: Button
var remove_content_ref_btn: Button
var content_list: ItemList
var content_hint_label: Label

# 3. 当前选中地图对象快捷关联
var selected_node_label: Label
var assoc_interactable_box: VBoxContainer
var npc_dialogue_option: OptionButton
var npc_dialogue_custom_edit: LineEdit
var apply_npc_dialogue_btn: Button
var chest_item_option: OptionButton
var chest_item_custom_edit: LineEdit
var apply_chest_item_btn: Button

var assoc_encounter_box: VBoxContainer
var zone_encounter_option: OptionButton
var zone_encounter_custom_edit: LineEdit
var zone_battle_mode_option: OptionButton
var zone_battle_mode_custom_edit: LineEdit
var apply_zone_encounter_btn: Button

var assoc_portal_box: VBoxContainer
var portal_map_option: OptionButton
var portal_map_custom_edit: LineEdit
var portal_entry_option: OptionButton
var portal_entry_custom_edit: LineEdit
var apply_portal_target_btn: Button

# 4. Dock 侧 ActionCallResource 同步参数助手（与 Inspector 插件同源）
var action_helper_section: VBoxContainer
var action_params_helper: _ActionParamsScript

# 5. 能力快照全类别速查
var snapshot_filter_option: OptionButton
var snapshot_ref_list: ItemList
var snapshot_ref_detail_label: Label
var copy_snapshot_ref_btn: Button

var _syncing: bool = false
var _state: Object = null
var _edited_root: Node = null
var _undo_redo: Variant = null
var _busy: bool = false
var _catalog: Dictionary = {"items": [], "dialogues": [], "quests": [], "encounters": []}
var _displayed_rows: Array[Dictionary] = []
var _selected_content_idx: int = -1
var _selected_scene_node: Node = null
var _snapshot_ref_entries: Array[Dictionary] = []


func _init() -> void:
	name = "内容与能力"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_build_ui()


func _build_ui() -> void:
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 6)
	add_child(box)

	# 1. 内容束
	var b_head := HBoxContainer.new()
	var b_lbl := Label.new()
	b_lbl.text = "内容束 (ContentBundle)"
	b_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	new_bundle_btn = Button.new()
	new_bundle_btn.text = "+新建并挂载"
	new_bundle_btn.pressed.connect(func() -> void: create_bundle_requested.emit())
	attach_bundle_btn = Button.new()
	attach_bundle_btn.text = "挂入已有"
	attach_bundle_btn.pressed.connect(func() -> void: attach_bundle_requested.emit())
	inspect_bundle_btn = Button.new()
	inspect_bundle_btn.text = "检查器"
	inspect_bundle_btn.pressed.connect(func() -> void:
		if _state != null:
			var b: Variant = _state.call("get_content_bundle")
			if b is Resource:
				inspect_resource_requested.emit(b as Resource)
	)
	b_head.add_child(b_lbl)
	b_head.add_child(new_bundle_btn)
	b_head.add_child(attach_bundle_btn)
	b_head.add_child(inspect_bundle_btn)
	box.add_child(b_head)

	bundle_status_label = Label.new()
	bundle_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(bundle_status_label)

	# 2. 四类 5B 资源管理
	box.add_child(HSeparator.new())
	var c_head := HBoxContainer.new()
	category_option = OptionButton.new()
	category_option.add_item("物品 (ItemResource)")
	category_option.set_item_metadata(0, "items")
	category_option.add_item("对话 (DeclarativeDialogue)")
	category_option.set_item_metadata(1, "dialogues")
	category_option.add_item("任务 (QuestResource)")
	category_option.set_item_metadata(2, "quests")
	category_option.add_item("遭遇 (EncounterResource)")
	category_option.set_item_metadata(3, "encounters")
	category_option.select(0)
	category_option.item_selected.connect(func(_i: int) -> void:
		_selected_content_idx = -1
		_rebuild_content_list()
	)
	new_content_btn = Button.new()
	new_content_btn.text = "+新建模板"
	new_content_btn.pressed.connect(func() -> void: create_content_resource_requested.emit(get_selected_category()))
	attach_existing_btn = Button.new()
	attach_existing_btn.text = "+挂入已有"
	attach_existing_btn.pressed.connect(func() -> void: attach_existing_content_requested.emit(get_selected_category()))
	c_head.add_child(category_option)
	c_head.add_child(new_content_btn)
	c_head.add_child(attach_existing_btn)
	box.add_child(c_head)

	content_list = ItemList.new()
	content_list.custom_minimum_size = Vector2(0.0, 92.0)
	content_list.item_selected.connect(func(idx: int) -> void:
		_selected_content_idx = idx
		_refresh_content_item_buttons()
	)
	content_list.item_activated.connect(func(idx: int) -> void:
		if idx >= 0 and idx < _displayed_rows.size():
			var r: Variant = _displayed_rows[idx].get("resource")
			if r is Resource:
				inspect_resource_requested.emit(r as Resource)
	)
	box.add_child(content_list)

	var c_btns := HBoxContainer.new()
	inspect_content_btn = Button.new()
	inspect_content_btn.text = "在检查器编辑"
	inspect_content_btn.pressed.connect(func() -> void:
		if _selected_content_idx >= 0 and _selected_content_idx < _displayed_rows.size():
			var r: Variant = _displayed_rows[_selected_content_idx].get("resource")
			if r is Resource:
				inspect_resource_requested.emit(r as Resource)
	)
	copy_content_id_btn = Button.new()
	copy_content_id_btn.text = "复制 ID"
	copy_content_id_btn.pressed.connect(func() -> void:
		if _selected_content_idx >= 0 and _selected_content_idx < _displayed_rows.size():
			var cid := String(_displayed_rows[_selected_content_idx].get("id", ""))
			if not cid.is_empty():
				DisplayServer.clipboard_set(cid)
				status_message_emitted.emit("已复制内容 ID：%s" % cid)
	)
	remove_content_ref_btn = Button.new()
	remove_content_ref_btn.text = "移除引用(保留文件)"
	remove_content_ref_btn.pressed.connect(func() -> void:
		if _selected_content_idx >= 0 and _selected_content_idx < _displayed_rows.size():
			var row := _displayed_rows[_selected_content_idx]
			var d_idx := int(row.get("direct_index", -1))
			if d_idx >= 0:
				remove_content_ref_requested.emit(get_selected_category(), d_idx)
	)
	c_btns.add_child(inspect_content_btn)
	c_btns.add_child(copy_content_id_btn)
	c_btns.add_child(remove_content_ref_btn)
	box.add_child(c_btns)

	content_hint_label = Label.new()
	content_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content_hint_label.text = "提示：支持读取 included_bundles 子包内容供快捷关联（不扁平化）；移除引用仅从主内容束摘除，不删除磁盘 .tres。"
	box.add_child(content_hint_label)

	# 3. 当前选中地图对象快捷关联
	box.add_child(HSeparator.new())
	var a_lbl := Label.new()
	a_lbl.text = "选中地图对象快捷关联（走原生撤销/重做，保留手填选项）"
	box.add_child(a_lbl)

	selected_node_label = Label.new()
	selected_node_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	selected_node_label.text = "在场景树选中 InteractableMarker2D / EncounterZone2D / MapPortal2D 后可一键关联。"
	box.add_child(selected_node_label)

	# 3a) InteractableMarker2D：NPC 对话 & 宝箱物品
	assoc_interactable_box = VBoxContainer.new()
	assoc_interactable_box.visible = false
	assoc_interactable_box.add_theme_constant_override("separation", 4)
	var dlg_grid := GridContainer.new()
	dlg_grid.columns = 2
	var dl_lbl := Label.new()
	dl_lbl.text = "NPC 对话 ID:"
	var dl_v := VBoxContainer.new()
	dl_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	npc_dialogue_option = OptionButton.new()
	npc_dialogue_option.item_selected.connect(func(_i: int) -> void:
		npc_dialogue_custom_edit.visible = (String(npc_dialogue_option.get_item_metadata(npc_dialogue_option.selected)) == "__CUSTOM__")
	)
	npc_dialogue_custom_edit = LineEdit.new()
	npc_dialogue_custom_edit.placeholder_text = "手填对话 ID（含跨包/第一方）"
	npc_dialogue_custom_edit.visible = false
	dl_v.add_child(npc_dialogue_option)
	dl_v.add_child(npc_dialogue_custom_edit)
	dlg_grid.add_child(dl_lbl)
	dlg_grid.add_child(dl_v)
	assoc_interactable_box.add_child(dlg_grid)
	apply_npc_dialogue_btn = Button.new()
	apply_npc_dialogue_btn.text = "应用到 NPC dialogue_id"
	apply_npc_dialogue_btn.pressed.connect(apply_npc_dialogue_association)
	assoc_interactable_box.add_child(apply_npc_dialogue_btn)

	var ch_grid := GridContainer.new()
	ch_grid.columns = 2
	var ch_lbl := Label.new()
	ch_lbl.text = "宝箱物品 ID:"
	var ch_v := VBoxContainer.new()
	ch_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	chest_item_option = OptionButton.new()
	chest_item_option.item_selected.connect(func(_i: int) -> void:
		chest_item_custom_edit.visible = (String(chest_item_option.get_item_metadata(chest_item_option.selected)) == "__CUSTOM__")
	)
	chest_item_custom_edit = LineEdit.new()
	chest_item_custom_edit.placeholder_text = "手填拾取物品 ID（写入 extra_payload.pickup_item_id）"
	chest_item_custom_edit.visible = false
	ch_v.add_child(chest_item_option)
	ch_v.add_child(chest_item_custom_edit)
	ch_grid.add_child(ch_lbl)
	ch_grid.add_child(ch_v)
	assoc_interactable_box.add_child(ch_grid)
	apply_chest_item_btn = Button.new()
	apply_chest_item_btn.text = "应用到宝箱 pickup_item_id"
	apply_chest_item_btn.pressed.connect(apply_chest_item_association)
	assoc_interactable_box.add_child(apply_chest_item_btn)
	box.add_child(assoc_interactable_box)

	# 3b) EncounterZone2D：遭遇 ID + 可选战斗玩法覆写
	assoc_encounter_box = VBoxContainer.new()
	assoc_encounter_box.visible = false
	assoc_encounter_box.add_theme_constant_override("separation", 4)
	var ez_grid := GridContainer.new()
	ez_grid.columns = 2
	var e_lbl := Label.new()
	e_lbl.text = "遭遇 ID:"
	var e_v := VBoxContainer.new()
	e_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	zone_encounter_option = OptionButton.new()
	zone_encounter_option.item_selected.connect(func(_i: int) -> void:
		zone_encounter_custom_edit.visible = (String(zone_encounter_option.get_item_metadata(zone_encounter_option.selected)) == "__CUSTOM__")
	)
	zone_encounter_custom_edit = LineEdit.new()
	zone_encounter_custom_edit.placeholder_text = "手填遭遇 ID"
	zone_encounter_custom_edit.visible = false
	e_v.add_child(zone_encounter_option)
	e_v.add_child(zone_encounter_custom_edit)
	ez_grid.add_child(e_lbl)
	ez_grid.add_child(e_v)

	var bm_lbl := Label.new()
	bm_lbl.text = "战斗玩法覆写:"
	var bm_v := VBoxContainer.new()
	bm_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	zone_battle_mode_option = OptionButton.new()
	zone_battle_mode_option.item_selected.connect(func(_i: int) -> void:
		zone_battle_mode_custom_edit.visible = (String(zone_battle_mode_option.get_item_metadata(zone_battle_mode_option.selected)) == "__CUSTOM__")
	)
	zone_battle_mode_custom_edit = LineEdit.new()
	zone_battle_mode_custom_edit.placeholder_text = "留空沿用遭遇自身配置，或填开放玩法 ID"
	zone_battle_mode_custom_edit.visible = false
	bm_v.add_child(zone_battle_mode_option)
	bm_v.add_child(zone_battle_mode_custom_edit)
	ez_grid.add_child(bm_lbl)
	ez_grid.add_child(bm_v)
	assoc_encounter_box.add_child(ez_grid)
	apply_zone_encounter_btn = Button.new()
	apply_zone_encounter_btn.text = "应用到遭遇区域"
	apply_zone_encounter_btn.pressed.connect(apply_encounter_zone_association)
	assoc_encounter_box.add_child(apply_zone_encounter_btn)
	box.add_child(assoc_encounter_box)

	# 3c) MapPortal2D：目标房间与出生点
	assoc_portal_box = VBoxContainer.new()
	assoc_portal_box.visible = false
	assoc_portal_box.add_theme_constant_override("separation", 4)
	var p_grid := GridContainer.new()
	p_grid.columns = 2
	var pm_lbl := Label.new()
	pm_lbl.text = "目标地图 ID:"
	var pm_v := VBoxContainer.new()
	pm_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	portal_map_option = OptionButton.new()
	portal_map_option.item_selected.connect(_on_portal_map_selected)
	portal_map_custom_edit = LineEdit.new()
	portal_map_custom_edit.placeholder_text = "手填目标地图 ID（含第一方或跨包地图）"
	portal_map_custom_edit.visible = false
	pm_v.add_child(portal_map_option)
	pm_v.add_child(portal_map_custom_edit)
	p_grid.add_child(pm_lbl)
	p_grid.add_child(pm_v)

	var pe_lbl := Label.new()
	pe_lbl.text = "目标出生点:"
	var pe_v := VBoxContainer.new()
	pe_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	portal_entry_option = OptionButton.new()
	portal_entry_option.item_selected.connect(func(_i: int) -> void:
		portal_entry_custom_edit.visible = (String(portal_entry_option.get_item_metadata(portal_entry_option.selected)) == "__CUSTOM__")
	)
	portal_entry_custom_edit = LineEdit.new()
	portal_entry_custom_edit.placeholder_text = "例如 default 或手工输入外部地图入口名"
	portal_entry_custom_edit.visible = false
	pe_v.add_child(portal_entry_option)
	pe_v.add_child(portal_entry_custom_edit)
	p_grid.add_child(pe_lbl)
	p_grid.add_child(pe_v)
	assoc_portal_box.add_child(p_grid)
	apply_portal_target_btn = Button.new()
	apply_portal_target_btn.text = "应用到地图出口"
	apply_portal_target_btn.pressed.connect(apply_portal_target_association)
	assoc_portal_box.add_child(apply_portal_target_btn)
	box.add_child(assoc_portal_box)

	# 4. Dock 侧 ActionCallResource 参数助手（选中包内动作资源时展示）
	action_helper_section = VBoxContainer.new()
	action_helper_section.visible = false
	action_helper_section.add_child(HSeparator.new())
	action_params_helper = _ActionParamsScript.new()
	action_params_helper.action_applied.connect(func(act_res: Resource, msg: String) -> void:
		action_helper_applied.emit(act_res, msg)
	)
	action_helper_section.add_child(action_params_helper)
	box.add_child(action_helper_section)

	# 5. 能力快照全类别速查
	box.add_child(HSeparator.new())
	var s_head := HBoxContainer.new()
	var s_lbl := Label.new()
	s_lbl.text = "能力快照速查"
	s_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	snapshot_filter_option = OptionButton.new()
	snapshot_filter_option.add_item("全部开放能力")
	snapshot_filter_option.set_item_metadata(0, "all")
	snapshot_filter_option.add_item("玩法与策略")
	snapshot_filter_option.set_item_metadata(1, "modes")
	snapshot_filter_option.add_item("开放动作与参数")
	snapshot_filter_option.set_item_metadata(2, "actions")
	snapshot_filter_option.add_item("开放写入与共享事件")
	snapshot_filter_option.set_item_metadata(3, "writes")
	snapshot_filter_option.add_item("门锚点与覆写槽位")
	snapshot_filter_option.set_item_metadata(4, "targets")
	snapshot_filter_option.select(0)
	snapshot_filter_option.item_selected.connect(func(_i: int) -> void: _rebuild_snapshot_ref_list())
	copy_snapshot_ref_btn = Button.new()
	copy_snapshot_ref_btn.text = "复制 ID"
	copy_snapshot_ref_btn.disabled = true
	copy_snapshot_ref_btn.pressed.connect(_on_copy_snapshot_ref_pressed)
	s_head.add_child(s_lbl)
	s_head.add_child(snapshot_filter_option)
	s_head.add_child(copy_snapshot_ref_btn)
	box.add_child(s_head)

	snapshot_ref_list = ItemList.new()
	snapshot_ref_list.custom_minimum_size = Vector2(0.0, 108.0)
	snapshot_ref_list.item_selected.connect(_on_snapshot_ref_selected)
	box.add_child(snapshot_ref_list)

	snapshot_ref_detail_label = Label.new()
	snapshot_ref_detail_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	snapshot_ref_detail_label.text = "快照仅列出目标游戏开放给玩家的能力子集（不含游戏全部第一方内容），未列出项仍可手工填写并由运行期核验。"
	box.add_child(snapshot_ref_detail_label)


func get_selected_category() -> String:
	if category_option.selected < 0:
		return "items"
	return String(category_option.get_item_metadata(category_option.selected))


func select_category(cat: String) -> void:
	for i in range(category_option.item_count):
		if String(category_option.get_item_metadata(i)) == cat:
			category_option.select(i)
			_selected_content_idx = -1
			_rebuild_content_list()
			return


func refresh_all(
	state: Object,
	edited_root: Node,
	selected_nodes: Array,
	inspected_obj: Object,
	undo_redo: Variant,
	busy: bool
) -> void:
	_syncing = true
	_state = state
	_edited_root = edited_root
	_undo_redo = undo_redo
	_busy = busy

	var has_proj := state != null and bool(state.call("has_project"))
	var is_dp := has_proj and String(state.call("get_pack_kind")) == "datapack"
	var bundle: Variant = state.call("get_content_bundle") if has_proj else null
	var has_bundle := bundle is ContentBundleResource

	if not has_proj:
		bundle_status_label.text = "请先新建或选择一个 datapack 工程。"
	elif not is_dp:
		bundle_status_label.text = "当前工程类别为 resourcepack；5B 玩法内容束仅用于 datapack。"
	elif not has_bundle:
		bundle_status_label.text = "尚未挂载 ContentBundleResource：请先点击「+新建并挂载」或「挂入已有」。"
	else:
		var bp := String(state.call("get_content_bundle_path"))
		bundle_status_label.text = "已挂载内容束：%s" % (bp if not bp.is_empty() else "内嵌内容束")

	new_bundle_btn.disabled = (not is_dp) or busy
	attach_bundle_btn.disabled = (not is_dp) or busy
	inspect_bundle_btn.disabled = not has_bundle
	new_content_btn.disabled = (not is_dp) or (not has_bundle) or busy
	attach_existing_btn.disabled = (not is_dp) or (not has_bundle) or busy

	_catalog = state.call("collect_bundle_content_catalog") as Dictionary if has_proj else {"items": [], "dialogues": [], "quests": [], "encounters": []}
	_rebuild_content_list()
	refresh_selection_context(edited_root, selected_nodes, inspected_obj)
	_rebuild_snapshot_ref_list()
	_syncing = false


func refresh_selection_context(edited_root: Node, selected_nodes: Array, inspected_obj: Object) -> void:
	var prev_sync := _syncing
	_syncing = true
	_edited_root = edited_root if (edited_root != null and is_instance_valid(edited_root)) else null

	# 1. 地图节点快捷关联
	_selected_scene_node = null
	for n_raw in selected_nodes:
		if n_raw is Node and is_instance_valid(n_raw):
			_selected_scene_node = n_raw as Node
			break

	assoc_interactable_box.visible = false
	assoc_encounter_box.visible = false
	assoc_portal_box.visible = false

	var is_dp := _state != null and bool(_state.call("has_project")) and String(_state.call("get_pack_kind")) == "datapack"
	if not is_dp or _selected_scene_node == null:
		selected_node_label.text = "在场景树选中 InteractableMarker2D / EncounterZone2D / MapPortal2D 后，可在此一键关联本包内容。"
	elif _selected_scene_node is InteractableMarker2D:
		selected_node_label.text = "当前选中交互点：%s（按用途点击下方 NPC 对话或宝箱物品关联）" % _selected_scene_node.name
		assoc_interactable_box.visible = true
		_populate_interactable_options(_selected_scene_node)
	elif _selected_scene_node is EncounterZone2D:
		selected_node_label.text = "当前选中遭遇区域：%s" % _selected_scene_node.name
		assoc_encounter_box.visible = true
		_populate_encounter_zone_options(_selected_scene_node)
	elif _selected_scene_node is MapPortal2D:
		selected_node_label.text = "当前选中地图出口：%s" % _selected_scene_node.name
		assoc_portal_box.visible = true
		_populate_portal_options(_selected_scene_node)
	else:
		selected_node_label.text = "当前选中节点 %s（%s）暂无需内容快捷关联；选中 InteractableMarker2D / EncounterZone2D / MapPortal2D 可快捷关联。" % [
			_selected_scene_node.name,
			_selected_scene_node.get_class(),
		]

	# 2. 检查器若当前选中本包内的 ActionCallResource，则在 Dock 同步展示辅助入口（严格隔离无关第一方资源！）
	var show_action_helper := false
	var safe_root: Node = _edited_root if (_edited_root != null and is_instance_valid(_edited_root)) else null
	if (
		inspected_obj != null
		and is_instance_valid(inspected_obj)
		and inspected_obj is ActionCallResource
		and _state != null
		and bool(_state.call("has_project"))
		and bool(_state.call("is_resource_in_project_graph", inspected_obj as Resource, safe_root))
	):
		show_action_helper = true
		action_params_helper.bind_target(inspected_obj as Resource, _state, _undo_redo)
	else:
		action_params_helper.bind_target(null, _state, _undo_redo)
	action_helper_section.visible = show_action_helper
	_syncing = prev_sync


# ------------------------------------------------------------------------------
# 地图对象快捷关联操作（走原生 UndoRedo，保留手填自由与复杂负载其他字段）
# ------------------------------------------------------------------------------

func apply_npc_dialogue_association() -> Dictionary:
	if _selected_scene_node == null or not is_instance_valid(_selected_scene_node) or not (_selected_scene_node is InteractableMarker2D):
		return {"ok": false, "message": "请先选中一个 InteractableMarker2D 节点。"}
	var next_id := _read_opt_or_custom(npc_dialogue_option, npc_dialogue_custom_edit)
	var old_id := String(_selected_scene_node.get("dialogue_id"))
	_commit_single_property(_selected_scene_node, &"dialogue_id", old_id, next_id, "关联 NPC 对话 ID")
	var warn := ""
	var raw_extra: Variant = _selected_scene_node.get("extra_payload")
	if raw_extra is Dictionary and not String((raw_extra as Dictionary).get("pickup_item_id", "")).strip_edges().is_empty():
		warn = "（提示：该交互点仍带有 pickup_item_id，导出时会报主行为互斥，请按实际用途清理）"
	var msg := "已为交互点 '%s' 关联对话：%s%s" % [_selected_scene_node.name, next_id, warn]
	scene_node_associated.emit(_selected_scene_node, msg)
	return {"ok": true, "dialogue_id": next_id, "message": msg}


func apply_chest_item_association() -> Dictionary:
	if _selected_scene_node == null or not is_instance_valid(_selected_scene_node) or not (_selected_scene_node is InteractableMarker2D):
		return {"ok": false, "message": "请先选中一个 InteractableMarker2D 节点。"}
	var next_item := _read_opt_or_custom(chest_item_option, chest_item_custom_edit)
	var raw_extra: Variant = _selected_scene_node.get("extra_payload")
	var old_extra: Dictionary = (raw_extra as Dictionary).duplicate(true) if raw_extra is Dictionary else {}
	var next_extra: Dictionary = old_extra.duplicate(true)
	if next_item.is_empty():
		next_extra.erase("pickup_item_id")
	else:
		next_extra["pickup_item_id"] = next_item
	_commit_single_property(_selected_scene_node, &"extra_payload", old_extra, next_extra, "关联宝箱拾取物品 ID")
	var msg := "已为交互点 '%s' 关联拾取物品：%s（保留其他拾取文案与旗标配置）。" % [_selected_scene_node.name, next_item]
	scene_node_associated.emit(_selected_scene_node, msg)
	return {"ok": true, "pickup_item_id": next_item, "message": msg}


func apply_encounter_zone_association() -> Dictionary:
	if _selected_scene_node == null or not is_instance_valid(_selected_scene_node) or not (_selected_scene_node is EncounterZone2D):
		return {"ok": false, "message": "请先选中一个 EncounterZone2D 节点。"}
	var next_enc := _read_opt_or_custom(zone_encounter_option, zone_encounter_custom_edit)
	var next_mode := StringName(_read_opt_or_custom(zone_battle_mode_option, zone_battle_mode_custom_edit))
	var old_enc := String(_selected_scene_node.get("encounter_id"))
	var old_mode := StringName(String(_selected_scene_node.get("battle_mode_id")))
	if _undo_redo != null and _undo_redo is EditorUndoRedoManager:
		var eur := _undo_redo as EditorUndoRedoManager
		eur.create_action("关联遭遇区域与战斗玩法")
		eur.add_do_property(_selected_scene_node, &"encounter_id", next_enc)
		eur.add_do_property(_selected_scene_node, &"battle_mode_id", next_mode)
		eur.add_undo_property(_selected_scene_node, &"encounter_id", old_enc)
		eur.add_undo_property(_selected_scene_node, &"battle_mode_id", old_mode)
		eur.commit_action()
	else:
		_selected_scene_node.set("encounter_id", next_enc)
		_selected_scene_node.set("battle_mode_id", next_mode)
	var msg := "已为遭遇区域 '%s' 关联遭遇：%s（玩法覆写：%s）。" % [
		_selected_scene_node.name,
		next_enc,
		String(next_mode) if not String(next_mode).is_empty() else "沿用遭遇配置",
	]
	scene_node_associated.emit(_selected_scene_node, msg)
	return {"ok": true, "encounter_id": next_enc, "battle_mode_id": String(next_mode), "message": msg}


func apply_portal_target_association() -> Dictionary:
	if _selected_scene_node == null or not is_instance_valid(_selected_scene_node) or not (_selected_scene_node is MapPortal2D):
		return {"ok": false, "message": "请先选中一个 MapPortal2D 节点。"}
	var next_map := _read_opt_or_custom(portal_map_option, portal_map_custom_edit)
	var next_entry := _read_opt_or_custom(portal_entry_option, portal_entry_custom_edit)
	if next_entry.is_empty():
		next_entry = "default"
	var old_map := String(_selected_scene_node.get("target_map_id"))
	var old_entry := String(_selected_scene_node.get("target_entry_id"))
	if _undo_redo != null and _undo_redo is EditorUndoRedoManager:
		var eur := _undo_redo as EditorUndoRedoManager
		eur.create_action("关联地图出口目标")
		eur.add_do_property(_selected_scene_node, &"target_map_id", next_map)
		eur.add_do_property(_selected_scene_node, &"target_entry_id", next_entry)
		eur.add_undo_property(_selected_scene_node, &"target_map_id", old_map)
		eur.add_undo_property(_selected_scene_node, &"target_entry_id", old_entry)
		eur.commit_action()
	else:
		_selected_scene_node.set("target_map_id", next_map)
		_selected_scene_node.set("target_entry_id", next_entry)
	var msg := "已为出口 '%s' 设置目标：%s -> 出生点 %s。" % [_selected_scene_node.name, next_map, next_entry]
	scene_node_associated.emit(_selected_scene_node, msg)
	return {"ok": true, "target_map_id": next_map, "target_entry_id": next_entry, "message": msg}


func _commit_single_property(node: Node, prop: StringName, old_val: Variant, new_val: Variant, title: String) -> void:
	if _undo_redo != null and _undo_redo is EditorUndoRedoManager:
		var eur := _undo_redo as EditorUndoRedoManager
		eur.create_action(title)
		eur.add_do_property(node, prop, new_val)
		eur.add_undo_property(node, prop, old_val)
		eur.commit_action()
	else:
		node.set(prop, new_val)


# ------------------------------------------------------------------------------
# 内部列表与下拉框刷新辅助
# ------------------------------------------------------------------------------

func _rebuild_content_list() -> void:
	content_list.clear()
	_displayed_rows.clear()
	var cat := get_selected_category()
	var rows: Array = _catalog.get(cat, []) as Array
	for r_raw in rows:
		var r := r_raw as Dictionary
		_displayed_rows.append(r)
		var eid := String(r.get("id", ""))
		var dname := String(r.get("display_name", ""))
		var rpath := String(r.get("resource_path", ""))
		var tags: Array[String] = []
		if bool(r.get("from_included_bundle", false)):
			tags.append("子包只读")
		if bool(r.get("potentially_shared", false)):
			tags.append("⚠共享风险")
		if bool(r.get("is_embedded", false)):
			tags.append("内嵌")
		var tag_str := (" [" + ", ".join(tags) + "]") if not tags.is_empty() else ""
		var label_name := "%s (%s)" % [eid, dname] if not dname.is_empty() else eid
		var file_tag := " · " + rpath.get_file() if not rpath.is_empty() else ""
		content_list.add_item("%s%s%s" % [label_name, file_tag, tag_str])

	if _selected_content_idx >= _displayed_rows.size():
		_selected_content_idx = _displayed_rows.size() - 1
	if _selected_content_idx >= 0:
		content_list.select(_selected_content_idx)
	_refresh_content_item_buttons()


func _refresh_content_item_buttons() -> void:
	var has_sel := _selected_content_idx >= 0 and _selected_content_idx < _displayed_rows.size()
	inspect_content_btn.disabled = not has_sel
	copy_content_id_btn.disabled = not has_sel
	var can_remove := has_sel and (not _busy) and int(_displayed_rows[_selected_content_idx].get("direct_index", -1)) >= 0
	remove_content_ref_btn.disabled = not can_remove


func _populate_interactable_options(node: Node) -> void:
	npc_dialogue_option.clear()
	for r_raw in (_catalog.get("dialogues", []) as Array):
		var r := r_raw as Dictionary
		var did := String(r.get("id", "")).strip_edges()
		if did.is_empty():
			continue
		npc_dialogue_option.add_item(did + (" [子包]" if bool(r.get("from_included_bundle", false)) else " [本包]"))
		npc_dialogue_option.set_item_metadata(npc_dialogue_option.item_count - 1, did)
	npc_dialogue_option.add_item("手动输入对话 ID...")
	npc_dialogue_option.set_item_metadata(npc_dialogue_option.item_count - 1, "__CUSTOM__")
	_select_opt_value(npc_dialogue_option, npc_dialogue_custom_edit, String(node.get("dialogue_id")).strip_edges())

	chest_item_option.clear()
	var seen_it := {}
	for r_raw in (_catalog.get("items", []) as Array):
		var r := r_raw as Dictionary
		var iid := String(r.get("id", "")).strip_edges()
		if iid.is_empty() or seen_it.has(iid):
			continue
		seen_it[iid] = true
		var dn := String(r.get("display_name", ""))
		chest_item_option.add_item("%s%s [本包]" % [iid, (" · " + dn) if not dn.is_empty() else ""])
		chest_item_option.set_item_metadata(chest_item_option.item_count - 1, iid)
	if _state != null:
		for oid in (_state.call("get_open_writable_items") as PackedStringArray):
			var os := String(oid)
			if os.is_empty() or seen_it.has(os):
				continue
			seen_it[os] = true
			chest_item_option.add_item("%s [快照开放可写物品]" % os)
			chest_item_option.set_item_metadata(chest_item_option.item_count - 1, os)
	chest_item_option.add_item("手动输入物品 ID...")
	chest_item_option.set_item_metadata(chest_item_option.item_count - 1, "__CUSTOM__")
	var raw_ex: Variant = node.get("extra_payload")
	var cur_item := String((raw_ex as Dictionary).get("pickup_item_id", "")).strip_edges() if raw_ex is Dictionary else ""
	_select_opt_value(chest_item_option, chest_item_custom_edit, cur_item)


func _populate_encounter_zone_options(node: Node) -> void:
	zone_encounter_option.clear()
	for r_raw in (_catalog.get("encounters", []) as Array):
		var r := r_raw as Dictionary
		var eid := String(r.get("id", "")).strip_edges()
		if eid.is_empty():
			continue
		var dn := String(r.get("display_name", ""))
		zone_encounter_option.add_item("%s%s" % [eid, (" · " + dn) if not dn.is_empty() else ""])
		zone_encounter_option.set_item_metadata(zone_encounter_option.item_count - 1, eid)
	zone_encounter_option.add_item("手动输入遭遇 ID（含第一方或跨包）...")
	zone_encounter_option.set_item_metadata(zone_encounter_option.item_count - 1, "__CUSTOM__")
	_select_opt_value(zone_encounter_option, zone_encounter_custom_edit, String(node.get("encounter_id")).strip_edges())

	zone_battle_mode_option.clear()
	zone_battle_mode_option.add_item("沿用遭遇默认配置 (\"\")")
	zone_battle_mode_option.set_item_metadata(0, "")
	if _state != null:
		for bm in (_state.call("get_open_battle_modes") as PackedStringArray):
			var s := String(bm).strip_edges()
			if s.is_empty():
				continue
			zone_battle_mode_option.add_item(s + " [快照开放]")
			zone_battle_mode_option.set_item_metadata(zone_battle_mode_option.item_count - 1, s)
	zone_battle_mode_option.add_item("手动输入战斗玩法 ID...")
	zone_battle_mode_option.set_item_metadata(zone_battle_mode_option.item_count - 1, "__CUSTOM__")
	_select_opt_value(zone_battle_mode_option, zone_battle_mode_custom_edit, String(node.get("battle_mode_id")).strip_edges())


func _populate_portal_options(node: Node) -> void:
	portal_map_option.clear()
	var seen_m := {}
	if _state != null:
		var rooms: Array = _state.call("get_room_entries") as Array
		for rm_raw in rooms:
			var rm := rm_raw as Dictionary
			var rid := String(rm.get("id", "")).strip_edges()
			if rid.is_empty() or seen_m.has(rid):
				continue
			seen_m[rid] = true
			portal_map_option.add_item("%s (%s) [本包房间]" % [rid, String(rm.get("display_name", ""))])
			portal_map_option.set_item_metadata(portal_map_option.item_count - 1, rid)
		var anchors: Dictionary = _state.call("get_open_portal_anchors") as Dictionary
		for aid in anchors:
			var hmap := String((anchors[aid] as Dictionary).get("host_map_id", "")).strip_edges()
			if hmap.is_empty() or seen_m.has(hmap):
				continue
			seen_m[hmap] = true
			portal_map_option.add_item("%s [快照锚点宿主地图]" % hmap)
			portal_map_option.set_item_metadata(portal_map_option.item_count - 1, hmap)
	portal_map_option.add_item("手动输入目标地图 ID...")
	portal_map_option.set_item_metadata(portal_map_option.item_count - 1, "__CUSTOM__")

	var cur_map := String(node.get("target_map_id")).strip_edges()
	var cur_entry := String(node.get("target_entry_id")).strip_edges()
	_select_opt_value(portal_map_option, portal_map_custom_edit, cur_map)
	_populate_portal_entry_options(cur_map, cur_entry)


func _on_portal_map_selected(idx: int) -> void:
	if _syncing or idx < 0:
		return
	var meta := String(portal_map_option.get_item_metadata(idx))
	portal_map_custom_edit.visible = (meta == "__CUSTOM__")
	var chosen_map := _read_opt_or_custom(portal_map_option, portal_map_custom_edit)
	_populate_portal_entry_options(chosen_map, _read_opt_or_custom(portal_entry_option, portal_entry_custom_edit))


func _populate_portal_entry_options(map_id: String, current_entry: String) -> void:
	portal_entry_option.clear()
	var discovered := PackedStringArray()
	var safe_root: Node = _edited_root if (_edited_root != null and is_instance_valid(_edited_root)) else null
	if _state != null and not map_id.is_empty():
		var ridx: int = int(_state.call("find_room_index_by_id", map_id))
		if ridx >= 0:
			discovered = _state.call("discover_room_entry_ids", ridx, safe_root) as PackedStringArray
	if not discovered.is_empty():
		for en in discovered:
			portal_entry_option.add_item("%s [房间 Entries 实测发现]" % String(en))
			portal_entry_option.set_item_metadata(portal_entry_option.item_count - 1, String(en))
	else:
		# 外部地图无法离线枚举其出生点，仅保留常用 default 并开放手工填写，不猜测未证实的入口名
		portal_entry_option.add_item("default（常用默认入口，可改手填）")
		portal_entry_option.set_item_metadata(0, "default")
	portal_entry_option.add_item("手动输入出生点名称...")
	portal_entry_option.set_item_metadata(portal_entry_option.item_count - 1, "__CUSTOM__")
	_select_opt_value(portal_entry_option, portal_entry_custom_edit, current_entry if not current_entry.is_empty() else "default")


func _rebuild_snapshot_ref_list() -> void:
	snapshot_ref_list.clear()
	_snapshot_ref_entries.clear()
	copy_snapshot_ref_btn.disabled = true
	if _state == null or not bool(_state.call("has_usable_snapshot")):
		snapshot_ref_detail_label.text = String(_state.get("snapshot_status_message")) if _state != null else "尚未导入能力快照。"
		return

	var ov: Dictionary = _state.call("get_snapshot_overview") as Dictionary
	var filt := String(snapshot_filter_option.get_item_metadata(snapshot_filter_option.selected)) if snapshot_filter_option.selected >= 0 else "all"

	if filt == "all" or filt == "modes":
		for m in (ov.get("allowed_exploration_modes", []) as Array):
			_add_ref_item("探索模式", String(m), "房间 exploration_mode_id 可选值（空串表示游戏默认探索模式）")
		for bm in (ov.get("allowed_battle_modes", []) as Array):
			_add_ref_item("战斗玩法", String(bm), "遭遇/遭遇区域 battle_mode_id 可选值（空串表示游戏默认战斗）")
		for df in (ov.get("allowed_damage_formulas", []) as Array):
			_add_ref_item("伤害公式", String(df), "遭遇 damage_formula_id 可选值")
		for sp in (ov.get("allowed_settlement_policies", []) as Array):
			_add_ref_item("结算策略", String(sp), "遭遇 settlement_policy_id 可选值")
		var max_exp := int(ov.get("max_player_encounter_exp", 10000))
		var max_gold := int(ov.get("max_player_encounter_gold", 10000))
		_add_ref_item("遭遇奖励上限", "EXP<=%s, GOLD<=%s" % [
			"不限" if max_exp < 0 else str(max_exp),
			"不限" if max_gold < 0 else str(max_gold),
		], "玩家单场遭遇所有敌人 exp_reward / gold_reward 累计总上限")

	if filt == "all" or filt == "actions":
		for a_raw in (ov.get("allowed_actions", []) as Array):
			var a := a_raw as Dictionary
			var an := String(a.get("name", ""))
			var sc := a.get("schema", {}) as Dictionary
			var st := String(a.get("status", ""))
			var param_desc := ""
			if bool(a.get("is_zero_arg", false)):
				param_desc = "有效无参数动作"
			elif st == "schema_ready":
				var p_parts: Array[String] = []
				var pks := sc.keys()
				pks.sort()
				for pk in pks:
					var sp := sc[pk] as Dictionary
					p_parts.append("%s:%s%s" % [String(pk), String(sp.get("type", "")), "*" if bool(sp.get("required", true)) else "?"])
				param_desc = "参数(%s)" % ", ".join(p_parts)
			else:
				param_desc = "已开放但快照缺参数 Schema（原生检查器手填）"
			var kind_tag := "内置动作" if bool(a.get("is_builtin", false)) else "自定义动作"
			_add_ref_item(kind_tag, an, "%s · %s" % [kind_tag, param_desc])

	if filt == "all" or filt == "writes":
		for wi in (ov.get("open_writable_items", []) as Array):
			_add_ref_item("开放可写物品", String(wi), "可用于 add_item / remove_item / pickup_item_id")
		for wf in (ov.get("open_writable_flags", []) as Array):
			_add_ref_item("开放可写旗标", String(wf), "可用于 set_flag / clear_flag / pickup_flag / clear_flag")
		for wk in (ov.get("open_writable_room_keys", []) as Array):
			_add_ref_item("开放房间键", String(wk), "可用于 set_room_value")
		for qe in (ov.get("open_quest_events", []) as Array):
			_add_ref_item("共享任务事件", String(qe), "玩家交互点可主动派发且多包任务可监听")

	if filt == "all" or filt == "targets":
		var anchors := ov.get("open_portal_anchors", {}) as Dictionary
		var aks := anchors.keys()
		aks.sort()
		for ak in aks:
			var sp := anchors[ak] as Dictionary
			_add_ref_item("门锚点", String(ak), "宿主地图=%s · 返回出生点=%s · %s" % [
				String(sp.get("host_map_id", "")),
				String(sp.get("return_entry_id", "default")),
				String(sp.get("label", "")),
			])
		for ot in (ov.get("open_override_targets", []) as Array):
			_add_ref_item("开放数据覆写", String(ot), "datapack 需在 declared_overrides 声明后覆写")
		for rt in (ov.get("open_resource_targets", []) as Array):
			_add_ref_item("开放表现槽位", String(rt), "resourcepack 需在 declared_overrides 声明后替换")


func _add_ref_item(group_label: String, id_val: String, detail: String) -> void:
	var shown := id_val if not id_val.is_empty() else "\"\" (默认)"
	snapshot_ref_list.add_item("[%s] %s — %s" % [group_label, shown, detail])
	_snapshot_ref_entries.append({"group": group_label, "copy_value": id_val, "detail": detail})


func _on_snapshot_ref_selected(idx: int) -> void:
	if idx < 0 or idx >= _snapshot_ref_entries.size():
		copy_snapshot_ref_btn.disabled = true
		return
	var row := _snapshot_ref_entries[idx]
	snapshot_ref_detail_label.text = "[%s] %s：%s" % [String(row["group"]), String(row["copy_value"]), String(row["detail"])]
	copy_snapshot_ref_btn.disabled = String(row["copy_value"]).is_empty()


func _on_copy_snapshot_ref_pressed() -> void:
	var sel := snapshot_ref_list.get_selected_items()
	if sel.is_empty():
		return
	var idx := sel[0]
	if idx >= 0 and idx < _snapshot_ref_entries.size():
		var val := String(_snapshot_ref_entries[idx]["copy_value"])
		if not val.is_empty():
			DisplayServer.clipboard_set(val)
			status_message_emitted.emit("已复制快照能力 ID：%s" % val)


static func _select_opt_value(opt: OptionButton, custom_edit: LineEdit, val: String) -> void:
	for i in range(opt.item_count):
		if String(opt.get_item_metadata(i)) == val:
			opt.select(i)
			custom_edit.visible = false
			custom_edit.text = val
			return
	opt.select(opt.item_count - 1)
	custom_edit.visible = true
	custom_edit.text = val


static func _read_opt_or_custom(opt: OptionButton, custom_edit: LineEdit) -> String:
	if opt.selected < 0:
		return custom_edit.text.strip_edges()
	var meta := String(opt.get_item_metadata(opt.selected))
	return custom_edit.text.strip_edges() if meta == "__CUSTOM__" else meta
