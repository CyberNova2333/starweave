# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
@tool
extends ScrollContainer
## 工作台「静态资源」独立原生页签控件（Step 5D 批 3B · ADR-0017）：
## - 面向 resourcepack 管理 PackProjectResource.resource_files 与 declared_overrides 联动；
## - 保留 PackExporter.ALLOWED_RESOURCE_EXTS 全部合法静态素材及原始字节，同时按用途准确提示默认加载器格式范围；
## - 移除映射时默认保留用户自行维护的 declared_overrides，仅在显式勾选时同步摘除。

signal asset_mapping_set_requested(resource_id: String, source_path: String, sync_override: bool)
signal asset_mapping_remove_requested(resource_id: String, remove_override: bool)
signal browse_asset_file_requested()

var kind_notice_label: Label
var target_preset_option: OptionButton
var resource_id_edit: LineEdit
var source_path_edit: LineEdit
var browse_source_btn: Button
var format_hint_label: Label
var sync_override_check: CheckBox
var set_mapping_btn: Button
var remove_override_on_delete_check: CheckBox
var remove_mapping_btn: Button
var asset_list: ItemList

var _syncing_ui: bool = false
var _listed_ids: Array[String] = []
var _listed_paths: Array[String] = []
var _selected_id: String = ""
var _current_pack_id: String = ""


func _init() -> void:
	name = "静态资源"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_build_ui()


func _build_ui() -> void:
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 6)
	add_child(box)

	kind_notice_label = Label.new()
	kind_notice_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	kind_notice_label.add_theme_color_override("font_color", Color(0.95, 0.82, 0.45))
	box.add_child(kind_notice_label)

	var form := GridContainer.new()
	form.columns = 2

	var preset_lbl := Label.new()
	preset_lbl.text = "目标槽位:"
	target_preset_option = OptionButton.new()
	target_preset_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	target_preset_option.item_selected.connect(_on_target_preset_selected)
	form.add_child(preset_lbl)
	form.add_child(target_preset_option)

	var rid_lbl := Label.new()
	rid_lbl.text = "资源 ID:"
	resource_id_edit = LineEdit.new()
	resource_id_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	resource_id_edit.placeholder_text = "例如 my_rp:tiles/hall 或开放槽位 base:bgm/village"
	form.add_child(rid_lbl)
	form.add_child(resource_id_edit)

	var src_lbl := Label.new()
	src_lbl.text = "源文件:"
	var src_row := HBoxContainer.new()
	src_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	source_path_edit = LineEdit.new()
	source_path_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	source_path_edit.placeholder_text = "选择 res:// 或本地静态素材文件（原样打包保留原始字节）"
	source_path_edit.text_changed.connect(func(new_text: String) -> void: _update_format_hint(new_text))
	browse_source_btn = Button.new()
	browse_source_btn.text = "浏览"
	browse_source_btn.pressed.connect(func() -> void: browse_asset_file_requested.emit())
	src_row.add_child(source_path_edit)
	src_row.add_child(browse_source_btn)
	form.add_child(src_lbl)
	form.add_child(src_row)
	box.add_child(form)

	format_hint_label = Label.new()
	format_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	format_hint_label.text = "默认贴图/图集支持 PNG/WebP/JPG；默认 BGM 支持 OGG/WAV/MP3；SVG/字体/JSON/CSV/PO 均支持原样打包。"
	box.add_child(format_hint_label)

	sync_override_check = CheckBox.new()
	sync_override_check.text = "覆盖外部开放槽位时，自动将其加入 declared_overrides"
	sync_override_check.button_pressed = true
	box.add_child(sync_override_check)

	var btn_row := HBoxContainer.new()
	set_mapping_btn = Button.new()
	set_mapping_btn.text = "添加 / 更新资源映射"
	set_mapping_btn.pressed.connect(func() -> void:
		asset_mapping_set_requested.emit(
			resource_id_edit.text.strip_edges(),
			source_path_edit.text.strip_edges(),
			sync_override_check.button_pressed
		)
	)
	remove_mapping_btn = Button.new()
	remove_mapping_btn.text = "移除选中映射"
	remove_mapping_btn.disabled = true
	remove_mapping_btn.pressed.connect(func() -> void:
		if not _selected_id.is_empty():
			asset_mapping_remove_requested.emit(_selected_id, remove_override_on_delete_check.button_pressed)
	)
	btn_row.add_child(set_mapping_btn)
	btn_row.add_child(remove_mapping_btn)
	box.add_child(btn_row)

	remove_override_on_delete_check = CheckBox.new()
	remove_override_on_delete_check.text = "移除映射时同步从 declared_overrides 摘除该 ID（默认关闭，保护手工声明）"
	remove_override_on_delete_check.button_pressed = false
	box.add_child(remove_override_on_delete_check)

	box.add_child(HSeparator.new())
	var list_lbl := Label.new()
	list_lbl.text = "已映射静态表现资源（PackProjectResource.resource_files）"
	box.add_child(list_lbl)

	asset_list = ItemList.new()
	asset_list.custom_minimum_size = Vector2(0.0, 150.0)
	asset_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	asset_list.item_selected.connect(_on_asset_selected)
	box.add_child(asset_list)


func set_selected_source_file(file_path: String) -> void:
	source_path_edit.text = file_path.strip_edges()
	_update_format_hint(source_path_edit.text)
	if resource_id_edit.text.strip_edges().is_empty() and not _current_pack_id.is_empty():
		var base := source_path_edit.text.get_file().get_basename().to_snake_case()
		if not base.is_empty():
			resource_id_edit.text = "%s:%s" % [_current_pack_id, base]


func refresh_assets(state: Object, busy: bool) -> void:
	_syncing_ui = true
	var has_proj: bool = bool(state.call("has_project"))
	var kind: String = String(state.call("get_pack_kind")) if has_proj else ""
	_current_pack_id = String(state.call("get_pack_id")) if has_proj else ""
	var is_rp := has_proj and kind == "resourcepack"

	if not has_proj:
		kind_notice_label.visible = true
		kind_notice_label.text = "请先新建或选择一个 resourcepack 工程以管理静态表现资源。"
	elif not is_rp:
		kind_notice_label.visible = true
		kind_notice_label.text = "当前工程类别为 datapack；如需制作纯表现资源包（贴图/音频/字体/翻译），请新建类别为 resourcepack 的工程。"
	else:
		kind_notice_label.visible = false
		kind_notice_label.text = ""

	target_preset_option.clear()
	target_preset_option.add_item("自有资源（%s:<local>）" % (_current_pack_id if not _current_pack_id.is_empty() else "my_rp"))
	target_preset_option.set_item_metadata(0, "__OWN__")
	var open_targets: PackedStringArray = state.call("get_open_resource_targets")
	for tid in open_targets:
		var ts := String(tid)
		target_preset_option.add_item("%s [快照开放覆写槽位]" % ts)
		target_preset_option.set_item_metadata(target_preset_option.item_count - 1, ts)
	target_preset_option.select(0)

	asset_list.clear()
	_listed_ids.clear()
	_listed_paths.clear()
	var files: Dictionary = state.call("get_resource_files") if has_proj else {}
	var ovs: PackedStringArray = state.call("get_declared_overrides") if has_proj else PackedStringArray()
	var keys := files.keys()
	keys.sort()
	var sel_idx := -1
	for k in keys:
		var rid := String(k)
		var src := String(files[k])
		_listed_ids.append(rid)
		_listed_paths.append(src)
		var ns := rid.get_slice(":", 0)
		var ext_info: Dictionary = state.call("classify_asset_extension", src)
		var ov_tag := ""
		if ns != _current_pack_id:
			ov_tag = " [覆写已声明]" if ovs.has(rid) else " [⚠缺覆写声明]"
		asset_list.add_item("%s -> %s (%s)%s" % [rid, src, String(ext_info.get("category", "unknown")), ov_tag])
		if rid == _selected_id:
			sel_idx = _listed_ids.size() - 1

	if sel_idx >= 0:
		asset_list.select(sel_idx)
	else:
		_selected_id = ""

	var editable := is_rp and not busy
	target_preset_option.disabled = not editable
	resource_id_edit.editable = editable
	source_path_edit.editable = editable
	browse_source_btn.disabled = not editable
	sync_override_check.disabled = not editable
	set_mapping_btn.disabled = not editable
	remove_override_on_delete_check.disabled = not editable
	remove_mapping_btn.disabled = (not editable) or _selected_id.is_empty()
	_syncing_ui = false


func _on_target_preset_selected(idx: int) -> void:
	if _syncing_ui or idx < 0:
		return
	var meta := String(target_preset_option.get_item_metadata(idx))
	if meta == "__OWN__":
		if not _current_pack_id.is_empty() and not resource_id_edit.text.begins_with(_current_pack_id + ":"):
			resource_id_edit.text = "%s:" % _current_pack_id
		return
	resource_id_edit.text = meta
	sync_override_check.button_pressed = true


func _on_asset_selected(idx: int) -> void:
	if idx < 0 or idx >= _listed_ids.size():
		_selected_id = ""
		remove_mapping_btn.disabled = true
		return
	_selected_id = _listed_ids[idx]
	resource_id_edit.text = _selected_id
	if idx < _listed_paths.size():
		source_path_edit.text = _listed_paths[idx]
		_update_format_hint(source_path_edit.text)
	remove_mapping_btn.disabled = set_mapping_btn.disabled


func _update_format_hint(path: String) -> void:
	var clean := path.strip_edges()
	if clean.is_empty():
		format_hint_label.text = "默认贴图/图集支持 PNG/WebP/JPG；默认 BGM 支持 OGG/WAV/MP3；SVG/字体/JSON/CSV/PO 均支持原样打包。"
		return
	var ext := clean.get_extension().to_lower()
	if ext in ["png", "webp", "jpg", "jpeg"]:
		format_hint_label.text = "格式 .%s：默认贴图与瓦片图集加载器直接支持（原样保留字节）。" % ext
	elif ext == "svg":
		format_hint_label.text = "格式 .svg：允许原样打包供游戏自定义消费；注意默认瓦片/贴图加载器不解码 SVG。"
	elif ext in ["ogg", "wav", "mp3"]:
		format_hint_label.text = "格式 .%s：默认音频与 BGM 加载器直接支持（原样保留字节）。" % ext
	elif ext in ["ttf", "otf", "woff2"]:
		format_hint_label.text = "格式 .%s：字体静态资产，原样打包供游戏消费。" % ext
	elif ext in ["json", "csv", "po"]:
		format_hint_label.text = "格式 .%s：文本/数据静态资产，目录与 ZIP 导出均原样保留字节（支持数组或对象 JSON）。" % ext
	else:
		format_hint_label.text = "⚠ 格式 .%s 不在资源包允许的白名单扩展名内，导出将被拒绝。" % ext
