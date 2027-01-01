# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
@tool
extends EditorPlugin
## Godot 编辑器插件唯一入口（ADR-0017）：
## - 启用插件后通过 Godot 4.8 原生 EditorDock 在右侧栏提供可折叠玩家内容包工作台，并在「项目 → 工具」保留显隐入口；
## - 严格分离插件生命周期（_enter_tree / _exit_tree / 退出）与场景生命周期（scene_changed / scene_closed / scene_saved）；
## - 禁用再启用幂等防重复注册，退出或禁用时妥善终止独立导出子进程并清理临时文件。

const _PANEL_SCRIPT := preload("./editor/pack_workbench_panel.gd")
const _ACTION_INSPECTOR_SCRIPT := preload("./editor/workbench_action_inspector.gd")
const _TOOL_MENU_LABEL := "内容包工作台"
const _LAYOUT_SECTION := "pack_workbench"

var _dock: EditorDock = null
var _panel: VBoxContainer = null
var _action_inspector: EditorInspectorPlugin = null
var _inspector_connected: bool = false
var _inspector_obj_connected: bool = false
var _selection_connected: bool = false
var _undo_redo_connected: bool = false
var _last_global_undo_version: int = -1


func _enter_tree() -> void:
	# 幂等保护：避免重复创建 Dock、菜单项或叠加信号监听
	_teardown_workbench()

	_panel = _PANEL_SCRIPT.new() as VBoxContainer
	_panel.call("set_editor_bridge", _build_editor_bridge())

	_action_inspector = _ACTION_INSPECTOR_SCRIPT.new() as EditorInspectorPlugin
	_action_inspector.call("setup", _panel)
	add_inspector_plugin(_action_inspector)

	_dock = EditorDock.new()
	_dock.name = "PackWorkbenchDock"
	_dock.title = "内容包工作台"
	_dock.layout_key = _LAYOUT_SECTION
	_dock.closable = true
	_dock.default_slot = EditorDock.DOCK_SLOT_RIGHT_UL
	_dock.add_child(_panel)
	add_dock(_dock)

	add_tool_menu_item(_TOOL_MENU_LABEL, _on_tool_menu_toggle)

	if not scene_changed.is_connected(_on_scene_changed):
		scene_changed.connect(_on_scene_changed)
	if not scene_closed.is_connected(_on_scene_closed):
		scene_closed.connect(_on_scene_closed)
	if not scene_saved.is_connected(_on_scene_saved):
		scene_saved.connect(_on_scene_saved)
	if not resource_saved.is_connected(_on_resource_saved):
		resource_saved.connect(_on_resource_saved)

	var insp := EditorInterface.get_inspector()
	if insp != null and not insp.property_edited.is_connected(_on_inspector_property_edited):
		insp.property_edited.connect(_on_inspector_property_edited)
		_inspector_connected = true
	if insp != null and insp.has_signal(&"edited_object_changed") and not insp.is_connected(&"edited_object_changed", _on_inspected_object_changed):
		insp.connect(&"edited_object_changed", _on_inspected_object_changed)
		_inspector_obj_connected = true

	var sel := EditorInterface.get_selection()
	if sel != null and not sel.selection_changed.is_connected(_on_selection_changed):
		sel.selection_changed.connect(_on_selection_changed)
		_selection_connected = true

	var ur := get_undo_redo()
	if ur != null:
		var gh := ur.get_history_undo_redo(EditorUndoRedoManager.GLOBAL_HISTORY)
		_last_global_undo_version = gh.get_version() if gh != null else -1
		if not ur.history_changed.is_connected(_on_undo_redo_changed):
			ur.history_changed.connect(_on_undo_redo_changed)
		if not ur.version_changed.is_connected(_on_undo_redo_changed):
			ur.version_changed.connect(_on_undo_redo_changed)
		_undo_redo_connected = true

	_on_scene_changed(EditorInterface.get_edited_scene_root())
	_refresh_inspected_action_if_needed.call_deferred()


func _exit_tree() -> void:
	_teardown_workbench()


func _disable_plugin() -> void:
	if _panel != null and is_instance_valid(_panel):
		_panel.call("prepare_for_plugin_disable")


func _get_unsaved_status(for_scene: String) -> String:
	if not for_scene.is_empty() or _panel == null or not is_instance_valid(_panel):
		return ""
	return String(_panel.call("get_unsaved_status_text"))


func _save_external_data() -> void:
	if _panel != null and is_instance_valid(_panel):
		_panel.call("save_external_data_from_editor")


func _get_window_layout(configuration: ConfigFile) -> void:
	if configuration == null or _panel == null or not is_instance_valid(_panel):
		return
	var st: Dictionary = _panel.call("export_layout_state")
	for k in st:
		configuration.set_value(_LAYOUT_SECTION, String(k), st[k])


func _set_window_layout(configuration: ConfigFile) -> void:
	if configuration == null or _panel == null or not is_instance_valid(_panel):
		return
	if not configuration.has_section(_LAYOUT_SECTION):
		return
	var cfg: Dictionary = {}
	for k in ["project_path", "snapshot_path", "export_output_path", "export_as_zip", "auto_save_ext_authorized_projects"]:
		if configuration.has_section_key(_LAYOUT_SECTION, k):
			cfg[k] = configuration.get_value(_LAYOUT_SECTION, k)
	_panel.call("import_layout_state", cfg)
	_refresh_inspected_action_if_needed.call_deferred()


## 供测试与工具访问当前工作台面板实例（无全局单例）。
func get_workbench_panel() -> VBoxContainer:
	return _panel


func get_workbench_dock() -> EditorDock:
	return _dock


func get_action_inspector_plugin() -> EditorInspectorPlugin:
	return _action_inspector


func _on_tool_menu_toggle() -> void:
	if _dock == null or not is_instance_valid(_dock):
		return
	if _dock.is_visible_in_tree():
		_dock.close()
	else:
		_dock.open()
		_dock.make_visible()


func _on_scene_changed(scene_root: Node) -> void:
	if _panel != null and is_instance_valid(_panel):
		_panel.call("on_scene_changed", scene_root)


func _on_scene_closed(filepath: String) -> void:
	if _panel != null and is_instance_valid(_panel):
		_panel.call("on_scene_closed", filepath)


func _on_scene_saved(filepath: String) -> void:
	if _panel != null and is_instance_valid(_panel):
		_panel.call("on_scene_saved", filepath)


func _on_resource_saved(res: Resource) -> void:
	if _panel != null and is_instance_valid(_panel):
		_panel.call("on_resource_saved", res)


func _on_inspector_property_edited(property: String) -> void:
	if _panel == null or not is_instance_valid(_panel):
		return
	var insp := EditorInterface.get_inspector()
	var edited_obj: Object = insp.get_edited_object() if insp != null else null
	_panel.call("on_inspector_property_edited", edited_obj, property)


func _on_inspected_object_changed() -> void:
	if _panel != null and is_instance_valid(_panel):
		_panel.call("on_inspected_object_changed")


func _on_selection_changed() -> void:
	if _panel != null and is_instance_valid(_panel):
		_panel.call("on_selection_changed")


func _on_undo_redo_changed() -> void:
	if _panel == null or not is_instance_valid(_panel):
		return
	var global_changed := false
	var ur := get_undo_redo()
	if ur != null:
		var gh := ur.get_history_undo_redo(EditorUndoRedoManager.GLOBAL_HISTORY)
		if gh != null:
			var cur_ver := gh.get_version()
			if cur_ver != _last_global_undo_version:
				_last_global_undo_version = cur_ver
				global_changed = true
	_panel.call("on_undo_redo_changed", global_changed)


func _build_editor_bridge() -> Dictionary:
	return {
		"get_edited_scene_root": func() -> Node:
			return EditorInterface.get_edited_scene_root(),
		"get_unsaved_scenes": func() -> PackedStringArray:
			return EditorInterface.get_unsaved_scenes(),
		"get_undo_redo": func() -> EditorUndoRedoManager:
			return get_undo_redo(),
		"get_inspected_object": func() -> Object:
			var insp := EditorInterface.get_inspector()
			return insp.get_edited_object() if insp != null else null,
		"get_selected_nodes": func() -> Array:
			var sel := EditorInterface.get_selection()
			return sel.get_selected_nodes() if sel != null else [],
		"open_scene": func(scene_path: String) -> void:
			EditorInterface.open_scene_from_path(scene_path),
		"save_specific_scenes": _save_specific_project_scenes,
		"inspect_object": func(obj: Object, property: String = "") -> void:
			EditorInterface.inspect_object(obj, property, false),
		"edit_node": func(node: Node) -> void:
			EditorInterface.edit_node(node),
		"select_node": func(node: Node) -> void:
			var sel := EditorInterface.get_selection()
			if sel != null and node != null and is_instance_valid(node):
				sel.clear()
				sel.add_node(node),
		"notify_file_created": func(res_path: String) -> void:
			var fs := EditorInterface.get_resource_filesystem()
			if fs != null and not fs.is_scanning() and not res_path.is_empty():
				fs.update_file(res_path),
		"show_in_file_manager": func(abs_path: String) -> void:
			OS.shell_show_in_file_manager(abs_path, true),
		"queue_save_layout": func() -> void:
			queue_save_layout(),
		"refresh_inspected_action": func() -> void:
			_refresh_inspected_action_if_needed(),
	}


func _refresh_inspected_action_if_needed() -> void:
	var insp := EditorInterface.get_inspector()
	if insp == null:
		return
	var cur := insp.get_edited_object()
	if cur is ActionCallResource:
		EditorInterface.inspect_object(null)
		EditorInterface.inspect_object(cur)
	elif _action_inspector != null and is_instance_valid(_action_inspector):
		_action_inspector.call("refresh_mounted_helpers")


## 仅保存传入清单中的项目场景（通过切换并校验活动场景匹配后再调用 EditorInterface.save_scene()，随后切回原活动标签，绝不误保存无关场景）。
func _save_specific_project_scenes(scene_paths: Array[String]) -> Dictionary:
	var orig_root := EditorInterface.get_edited_scene_root()
	var orig_path := orig_root.scene_file_path if orig_root != null else ""

	for target in scene_paths:
		var clean := _norm_scene_path(String(target))
		if clean.is_empty():
			continue
		var cur := EditorInterface.get_edited_scene_root()
		var cur_path := _norm_scene_path(cur.scene_file_path) if cur != null else ""
		if cur_path != clean:
			EditorInterface.open_scene_from_path(clean)
		var switched := EditorInterface.get_edited_scene_root()
		var switched_path := _norm_scene_path(switched.scene_file_path) if switched != null else ""
		if switched == null or switched_path != clean:
			if not orig_path.is_empty():
				EditorInterface.open_scene_from_path(orig_path)
			return {
				"ok": false,
				"failed_path": clean,
				"error": ERR_CANT_OPEN,
				"message": "无法切换到待保存场景 %s（当前活动场景：%s），已中止以防误保存其他场景。" % [clean, switched_path],
			}
		var err := EditorInterface.save_scene()
		if err != OK:
			if not orig_path.is_empty():
				EditorInterface.open_scene_from_path(orig_path)
			return {"ok": false, "failed_path": clean, "error": err, "message": "保存场景 %s 失败（错误码 %d）。" % [clean, err]}

	if not orig_path.is_empty():
		var after_root := EditorInterface.get_edited_scene_root()
		if after_root == null or _norm_scene_path(after_root.scene_file_path) != _norm_scene_path(orig_path):
			EditorInterface.open_scene_from_path(orig_path)
	return {"ok": true}


static func _norm_scene_path(p: String) -> String:
	var s := p.strip_edges().replace("\\", "/")
	if s.is_empty():
		return ""
	if s.begins_with("res://"):
		return "res://" + s.substr(6).simplify_path().trim_prefix("/")
	return s.simplify_path()


func _teardown_workbench() -> void:
	if scene_changed.is_connected(_on_scene_changed):
		scene_changed.disconnect(_on_scene_changed)
	if scene_closed.is_connected(_on_scene_closed):
		scene_closed.disconnect(_on_scene_closed)
	if scene_saved.is_connected(_on_scene_saved):
		scene_saved.disconnect(_on_scene_saved)
	if resource_saved.is_connected(_on_resource_saved):
		resource_saved.disconnect(_on_resource_saved)

	if _inspector_connected:
		var insp := EditorInterface.get_inspector()
		if insp != null and insp.property_edited.is_connected(_on_inspector_property_edited):
			insp.property_edited.disconnect(_on_inspector_property_edited)
		_inspector_connected = false

	if _inspector_obj_connected:
		var insp2 := EditorInterface.get_inspector()
		if insp2 != null and insp2.is_connected(&"edited_object_changed", _on_inspected_object_changed):
			insp2.disconnect(&"edited_object_changed", _on_inspected_object_changed)
		_inspector_obj_connected = false

	if _action_inspector != null:
		remove_inspector_plugin(_action_inspector)
		_action_inspector.call("teardown")
		_action_inspector = null

	if _selection_connected:
		var sel := EditorInterface.get_selection()
		if sel != null and sel.selection_changed.is_connected(_on_selection_changed):
			sel.selection_changed.disconnect(_on_selection_changed)
		_selection_connected = false

	if _undo_redo_connected:
		var ur := get_undo_redo()
		if ur != null:
			if ur.history_changed.is_connected(_on_undo_redo_changed):
				ur.history_changed.disconnect(_on_undo_redo_changed)
			if ur.version_changed.is_connected(_on_undo_redo_changed):
				ur.version_changed.disconnect(_on_undo_redo_changed)
		_undo_redo_connected = false
		_last_global_undo_version = -1

	if _dock != null:
		remove_tool_menu_item(_TOOL_MENU_LABEL)

	if _panel != null and is_instance_valid(_panel):
		_panel.call("shutdown")
	_panel = null

	if _dock != null and is_instance_valid(_dock):
		remove_dock(_dock)
		_dock.queue_free()
	_dock = null
