# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
@tool
extends VBoxContainer
## 玩家内容包编辑器工作台主面板（Step 5D 批 3A/3B · ADR-0017）：
## - 普通 Control 节点（由 plugin.gd 包装进原生 EditorDock），经由可注入的编辑器桥接字典调用 EditorInterface / UndoRedo，
##   既在真实 Godot 4.8 编辑器无缝协作，也可在 Tier 3 无头单测中直接实例化驱动全部公开控件；
## - 主面板负责工程/快照顶栏、页签协调、保存确认、非阻塞校验/导出/中止与诊断定位；
##   房间与瓦片（workbench_rooms_tab.gd）、静态资源（workbench_assets_tab.gd）等拆为独立原生页签控件，无重复代理属性。

const _StateScript := preload("./pack_workbench_state.gd")
const _PresetsScript := preload("./pack_node_presets.gd")
const _QuickCheckScript := preload("./pack_live_quick_check.gd")
const _RunnerScript := preload("./pack_export_runner.gd")
const _RoomsTabScript := preload("./workbench_rooms_tab.gd")
const _ContentTabScript := preload("./workbench_content_tab.gd")
const _AssetsTabScript := preload("./workbench_assets_tab.gd")

const _QUICK_DEBOUNCE_SEC := 0.30

var state: _StateScript = _StateScript.new()
var runner: _RunnerScript = _RunnerScript.new()

var _bridge: Dictionary = {}
var _active_scene_path: String = ""
var _selected_room_index: int = -1
var _syncing_ui: bool = false
var _internal_saving: bool = false
var _quick_check_pending: bool = false
var _quick_check_timer: float = 0.0
var _watch_refresh_pending: bool = false
var _watch_refresh_timer: float = 0.0
var _quick_check_state: String = "none"
var _quick_diagnostics: Array[Dictionary] = []
var _displayed_diagnostics: Array[Dictionary] = []
var _diag_source_mode: String = "quick"

## 待确认操作的上下文（"validate" 或 "export"）
var _pending_job_kind: String = ""
var _pending_save_plan: Dictionary = {}
## 待确认工程切换的上下文（{"kind": "open"|"create", ...}）
var _pending_switch_action: Dictionary = {}
## 当前工程待处理的禁用保存失败恢复副本元信息
var _pending_recovery_info: Dictionary = {}
## 单文件恢复冲突待决操作（{"conflict_path", "action_label", "continue_cb", "abort_cb"}）
var _pending_conflict_op: Dictionary = {}
## 方案 B：按包工程规范路径单独记住的「允许禁用时自动保存关联外部资源」显式授权表（默认关闭，仅存编辑器布局配置）
var _auto_save_ext_authorized_projects: Dictionary = {}
## 同一次原生操作的管理器通知无需再按检查器焦点猜测目标（并记录版本号吸收同一动作伴随的第二条信号）。
var _handled_workbench_history := false
var _handled_workbench_history_ver: int = -2

# --- 顶栏与独立页签控件引用 ---
var project_path_edit: LineEdit
var new_project_btn: Button
var open_project_btn: Button
var inspect_project_btn: Button
var project_info_label: Label
var auto_save_ext_on_disable_check: CheckBox

var snapshot_path_edit: LineEdit
var open_snapshot_btn: Button
var reload_snapshot_btn: Button
var clear_snapshot_btn: Button
var snapshot_banner_label: Label

var tabs: TabContainer
var rooms_tab: _RoomsTabScript
var content_tab: _ContentTabScript
var assets_tab: _AssetsTabScript

# 检查与导出页签控件
var validate_btn: Button
var export_format_option: OptionButton
var export_output_edit: LineEdit
var browse_export_btn: Button
var export_btn: Button
var abort_btn: Button
var reveal_output_btn: Button
var stale_banner_label: Label
var status_label: Label
var diag_list: ItemList
var diag_detail_label: Label

# 对话框
var save_confirm_dialog: ConfirmationDialog
var save_confirm_text: Label
var project_switch_confirm_dialog: ConfirmationDialog
var project_switch_confirm_text: Label
var recovery_confirm_dialog: ConfirmationDialog
var recovery_confirm_text: Label
var _recovery_discard_btn: Button
var no_snapshot_confirm_dialog: ConfirmationDialog
var new_project_dialog: ConfirmationDialog
var new_proj_kind_option: OptionButton
var new_proj_id_edit: LineEdit
var new_proj_name_edit: LineEdit
var new_proj_path_edit: LineEdit
var new_room_dialog: ConfirmationDialog
var new_room_id_edit: LineEdit
var new_room_name_edit: LineEdit
var new_room_path_edit: LineEdit
var new_content_dialog: ConfirmationDialog
var new_content_id_edit: LineEdit
var new_content_name_edit: LineEdit
var new_content_path_edit: LineEdit
var _new_content_category: String = "items"

var _file_dialog: FileDialog
var _file_dialog_purpose: String = ""
var _file_dialog_category: String = ""


func _init() -> void:
	name = "PackWorkbenchPanel"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	state.set_edited_root_provider(_get_edited_scene_root)
	state.workbench_history_applied.connect(_on_workbench_history_applied)
	_build_ui()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		if runner != null:
			runner.shutdown_blocking()


func _process(delta: float) -> void:
	if _watch_refresh_pending:
		_watch_refresh_timer -= delta
		if _watch_refresh_timer <= 0.0:
			_watch_refresh_pending = false
			state.watch_refresh_deferred = false
			if state.has_project():
				state.refresh_resource_watches(_get_edited_scene_root())

	if _quick_check_pending:
		_quick_check_timer -= delta
		if _quick_check_timer <= 0.0:
			_quick_check_pending = false
			run_live_quick_check()
			if _is_selected_room_active_in_editor():
				rooms_tab.refresh_tile_layer_inspection(state, _get_edited_scene_root(), runner.is_busy())

	if runner.is_busy():
		var poll_res := runner.poll()
		if bool(poll_res.get("done", false)):
			_handle_runner_completed(poll_res)


func set_editor_bridge(bridge: Dictionary) -> void:
	_bridge = bridge.duplicate(false)
	_refresh_all_ui()


## 供 EditorPlugin._get_window_layout 保存本工程工作区偏好（不写入 project.godot 或 .tres）。
func export_layout_state() -> Dictionary:
	return {
		"project_path": state.project_path,
		"snapshot_path": state.snapshot_path,
		"export_output_path": export_output_edit.text.strip_edges(),
		"export_as_zip": is_export_as_zip(),
		"auto_save_ext_authorized_projects": _auto_save_ext_authorized_projects.duplicate(true),
	}


## 供 EditorPlugin._set_window_layout 恢复本工程工作区偏好。
func import_layout_state(cfg: Dictionary) -> void:
	var saved_proj := String(cfg.get("project_path", "")).strip_edges()
	var saved_snap := String(cfg.get("snapshot_path", "")).strip_edges()
	var saved_out := String(cfg.get("export_output_path", "")).strip_edges()
	var saved_zip := bool(cfg.get("export_as_zip", true))
	var raw_auth: Variant = cfg.get("auto_save_ext_authorized_projects", {})
	_auto_save_ext_authorized_projects.clear()
	if raw_auth is Dictionary:
		for k in (raw_auth as Dictionary):
			var nk := _StateScript.resolve_owning_external_path(String(k))
			if not nk.is_empty() and bool((raw_auth as Dictionary)[k]):
				_auto_save_ext_authorized_projects[nk] = true

	_syncing_ui = true
	export_format_option.select(1 if saved_zip else 0)
	export_output_edit.text = saved_out
	_syncing_ui = false

	if not saved_proj.is_empty():
		var abs_p := ProjectSettings.globalize_path(saved_proj) if saved_proj.begins_with("res://") or saved_proj.begins_with("user://") else saved_proj
		if FileAccess.file_exists(abs_p):
			var load_res := state.load_project(saved_proj)
			if bool(load_res.get("ok", false)):
				if _selected_room_index < 0 and state.get_room_entries().size() > 0:
					_selected_room_index = 0
				_check_pending_recovery_for_current_project()
	if not saved_snap.is_empty():
		state.load_snapshot(saved_snap)
	_refresh_all_ui()
	run_live_quick_check()


func is_auto_save_workbench_ext_on_disable_enabled(target_project_path: String = "") -> bool:
	var p := target_project_path.strip_edges() if not target_project_path.strip_edges().is_empty() else state.project_path
	var norm := _StateScript.resolve_owning_external_path(p)
	if norm.is_empty():
		return false
	return bool(_auto_save_ext_authorized_projects.get(norm, false))


func set_auto_save_workbench_ext_on_disable(enabled: bool, target_project_path: String = "") -> void:
	var p := target_project_path.strip_edges() if not target_project_path.strip_edges().is_empty() else state.project_path
	var norm := _StateScript.resolve_owning_external_path(p)
	if norm.is_empty():
		return
	if enabled:
		_auto_save_ext_authorized_projects[norm] = true
	else:
		_auto_save_ext_authorized_projects.erase(norm)
	if norm == _StateScript.resolve_owning_external_path(state.project_path) and auto_save_ext_on_disable_check != null:
		_syncing_ui = true
		auto_save_ext_on_disable_check.button_pressed = enabled
		_syncing_ui = false
	_notify_layout_dirty()


func is_export_as_zip() -> bool:
	return export_format_option.selected == 1


# ------------------------------------------------------------------------------
# 编辑器场景与资源生命周期回调（纠偏三生命周期分离 + 纠偏四局部防抖保正确性）
# ------------------------------------------------------------------------------

func on_scene_changed(scene_root: Node) -> void:
	if _internal_saving:
		return
	_active_scene_path = scene_root.scene_file_path if (scene_root != null and is_instance_valid(scene_root)) else ""
	if not _active_scene_path.is_empty() and state.has_project():
		var idx := state.find_room_index_by_scene_path(_active_scene_path)
		if idx >= 0:
			_selected_room_index = idx
			_watch_refresh_pending = false
			state.refresh_resource_watches(scene_root)
	_refresh_room_list_and_form()
	_refresh_content_selection_context()
	run_live_quick_check()


## 关闭单个场景时仅清理该场景局部轻扫上下文，绝不销毁工作台，绝不无故中止已启动的独立导出。
func on_scene_closed(closed_scene_path: String) -> void:
	var norm_closed := _StateScript.resolve_owning_external_path(closed_scene_path)
	var norm_active := _StateScript.resolve_owning_external_path(_active_scene_path)
	if not norm_closed.is_empty() and norm_closed == norm_active:
		_active_scene_path = ""
		_quick_diagnostics.clear()
		_quick_check_pending = false
		_quick_check_state = "none"
		_refresh_room_action_buttons()
		_refresh_quick_summary()
		_refresh_diagnostics_list()


func on_scene_saved(saved_scene_path: String) -> void:
	if not _internal_saving and state.is_project_scene_path(saved_scene_path):
		state.bump_content_revision()
		_watch_refresh_pending = false
		state.refresh_resource_watches(_get_edited_scene_root())
		_refresh_stale_banner()
		if _is_selected_room_active_in_editor():
			rooms_tab.refresh_tile_layer_inspection(state, _get_edited_scene_root(), runner.is_busy())
		run_live_quick_check()


func on_resource_saved(res: Resource) -> void:
	if res == null:
		return
	var rpath := res.resource_path
	state.mark_resource_path_saved(rpath)
	if state.get_pending_recovery_info().is_empty():
		_pending_recovery_info = {}
	var root_node := _get_edited_scene_root()
	if not _internal_saving and state.is_project_resource_path(rpath, root_node):
		state.bump_content_revision()
		_watch_refresh_pending = false
		state.refresh_resource_watches(root_node)
		state.refresh_snapshot_state()
		_refresh_all_ui()


func on_inspector_property_edited(edited_obj: Object, property: String) -> void:
	if edited_obj == null or not is_instance_valid(edited_obj):
		return
	var root_node := _get_edited_scene_root()
	if edited_obj is Resource:
		var r := edited_obj as Resource
		# 仅在监听表无待刷新拓扑变化时走 O(1) 精确实例快路径；待刷新或未命中时按实时内容束或全图核对，
		# 既保证标量高频编辑零全图扫描，又杜绝移除/替换资源后在防抖窗口内的误命中或漏判。
		var in_graph := (not _watch_refresh_pending and state.is_watched_resource_instance(r))
		if not in_graph:
			in_graph = state.is_resource_in_project_graph(r, root_node)
		if in_graph:
			# 脏标记、内容修订号与过期状态同步立即生效（绝不防抖）
			state.mark_resource_dirty(r, root_node)
			if _property_may_alter_resource_graph(r, property):
				schedule_watch_refresh()
			_refresh_stale_banner()
			if r == state.project_resource:
				state.refresh_snapshot_state()
				_refresh_project_header()
				_refresh_snapshot_banner()
				_refresh_room_list_and_form()
				assets_tab.refresh_assets(state, runner.is_busy())
				_refresh_content_tab_if_visible()
			elif r == state.get_content_bundle():
				_refresh_content_tab_if_visible()
			elif r is ActionCallResource:
				_refresh_content_selection_context()
			return
		var res_owner := _StateScript.resolve_owning_external_path(r.resource_path)
		if not res_owner.is_empty() and state.is_project_scene_path(res_owner):
			state.bump_content_revision()
			_refresh_stale_banner()
			if _is_scene_eligible_for_auto_quick_check(root_node):
				schedule_live_quick_check()
			return
	if edited_obj is Node:
		var n := edited_obj as Node
		if root_node != null and (n == root_node or root_node.is_ancestor_of(n)):
			if _is_scene_eligible_for_auto_quick_check(root_node):
				state.bump_content_revision()
				if _property_may_alter_resource_graph(n, property):
					schedule_watch_refresh()
				_refresh_stale_banner()
				schedule_live_quick_check()


## 监听 EditorUndoRedoManager 历史/版本变化，覆盖 2D 视口拖拽、瓦片绘制、内容束原生撤销/重做及外部资源编辑。
## - 若命中本工作台记录的内容束操作撤销/重做，严格按当前工程资源图归属同步脏状态、监听与界面（绝不跨工程污染）；
## - 对不可持有子资源的叶级资源（如 ItemResource / ActionCallResource / 基础碰撞形状）跳过冗余监听刷新，消除连续编辑全图重扫。
func on_undo_redo_changed(global_history_changed: bool = false) -> void:
	if _internal_saving or state.is_committing_workbench_edit():
		return
	var root_node := _get_edited_scene_root()

	var cur_global_ver := _get_global_undo_version()
	if _handled_workbench_history:
		_handled_workbench_history = false
		_handled_workbench_history_ver = cur_global_ver
		return
	if _handled_workbench_history_ver >= 0 and cur_global_ver == _handled_workbench_history_ver:
		return

	var edited_obj: Variant = _call_bridge("get_inspected_object")
	if edited_obj is Resource:
		var r := edited_obj as Resource
		var in_graph := (not _watch_refresh_pending and state.is_watched_resource_instance(r))
		if not in_graph:
			in_graph = state.is_resource_in_project_graph(r, root_node)
		if in_graph:
			state.mark_resource_dirty(r, root_node)
			if _resource_can_hold_subresources(r):
				schedule_watch_refresh()
			_refresh_stale_banner()
			if r == state.project_resource:
				state.refresh_snapshot_state()
				_refresh_project_header()
				_refresh_snapshot_banner()
				_refresh_room_list_and_form()
				assets_tab.refresh_assets(state, runner.is_busy())
				_refresh_content_tab_if_visible()
			elif r == state.get_content_bundle():
				_refresh_content_tab_if_visible()
			else:
				_refresh_content_selection_context()
			return
	if _is_scene_eligible_for_auto_quick_check(root_node):
		state.bump_content_revision()
		schedule_watch_refresh()
		_refresh_stale_banner()
		schedule_live_quick_check()
		_refresh_content_selection_context()
	elif global_history_changed and state.has_project():
		state.bump_content_revision()
		schedule_watch_refresh()
		state.refresh_snapshot_state()
		_refresh_snapshot_banner()
		_refresh_stale_banner()


static func _resource_can_hold_subresources(res: Resource) -> bool:
	if res == null:
		return false
	if (
		res is ItemResource
		or res is CharacterResource
		or res is EnemyActResource
		or res is ActionCallResource
		or res is RectangleShape2D
		or res is CircleShape2D
		or res is CapsuleShape2D
	):
		return false
	return true


func _on_workbench_history_applied(target: Resource) -> void:
	if state.was_last_history_commit():
		# 来自刚提交完成的 commit_workbench_edit：仅按当前版本号吸收同一次提交的后续伴随信号，
		# 不设置无条件吞噬标志，避免同帧内随后的原生检查器编辑被误吞。
		_handled_workbench_history = false
		_handled_workbench_history_ver = _get_global_undo_version()
		_clear_history_notification.call_deferred()
		return
	_handled_workbench_history = true
	_handled_workbench_history_ver = -2
	# 直接执行底层 UndoRedo 时管理器不发通知，不能吞掉下一帧的其他编辑。
	_clear_history_notification.call_deferred()
	if target == null:
		return
	if not (target is ActionCallResource):
		_watch_refresh_pending = false
		_refresh_project_header()
		_refresh_content_tab()
	_refresh_stale_banner()


func _clear_history_notification() -> void:
	_handled_workbench_history = false
	_handled_workbench_history_ver = -2


func _get_global_undo_version() -> int:
	var ur: Variant = _get_undo_redo()
	if ur == null:
		return -1
	if ur is EditorUndoRedoManager:
		var gh := (ur as EditorUndoRedoManager).get_history_undo_redo(EditorUndoRedoManager.GLOBAL_HISTORY)
		return gh.get_version() if gh != null else -1
	if ur is UndoRedo:
		return (ur as UndoRedo).get_version()
	return -1


static func _property_may_alter_resource_graph(obj: Object, property: String) -> bool:
	var p := property.strip_edges()
	if p.is_empty():
		return true
	var val: Variant = obj.get(p)
	if val == null or val is Resource or val is Array or val is Dictionary:
		return true
	return false


func on_selection_changed() -> void:
	_refresh_content_selection_context()
	var root_node := _get_edited_scene_root()
	if _is_scene_eligible_for_auto_quick_check(root_node):
		schedule_live_quick_check()


func on_inspected_object_changed() -> void:
	_refresh_content_selection_context()


## 供 EditorInspectorPlugin._can_handle() 调用：严格仅对当前包工程资源图内的 ActionCallResource 放行，
## 绝不对无关第一方资源或其他工程施加当前包快照限制（ADR-0017 批 3B 纠偏二）。
func is_action_resource_in_active_pack(res: Resource) -> bool:
	if res == null or not (res is ActionCallResource) or not state.has_project():
		return false
	return state.is_resource_in_project_graph(res, _get_edited_scene_root())


func get_editor_undo_redo_public() -> Variant:
	return _get_undo_redo()


func on_workbench_action_applied(act_res: Resource, msg: String) -> void:
	if act_res != null:
		# R1 Blocking #2: 严格复核归属，防止切换工程后旧 Inspector 辅助面板将另一工程资源误标脏或纳入当前工程保存
		var root_node := _get_edited_scene_root()
		if not state.has_project() or not state.is_resource_in_project_graph(act_res, root_node):
			_set_status("提示：该动作资源不属于当前打开的内容包工程，未计入当前工程修改。")
			return
		state.mark_workbench_applied_resource(act_res, root_node)
		schedule_watch_refresh()
	else:
		state.bump_content_revision()
	_refresh_stale_banner()
	_set_status(msg)


func schedule_live_quick_check() -> void:
	_quick_check_pending = true
	_quick_check_timer = _QUICK_DEBOUNCE_SEC


func schedule_watch_refresh() -> void:
	_watch_refresh_pending = true
	_watch_refresh_timer = _QUICK_DEBOUNCE_SEC
	state.watch_refresh_deferred = true


func flush_pending_watch_refresh() -> void:
	if _watch_refresh_pending:
		_watch_refresh_pending = false
		state.watch_refresh_deferred = false
		if state.has_project():
			state.refresh_resource_watches(_get_edited_scene_root())


func _is_scene_eligible_for_auto_quick_check(root_node: Node) -> bool:
	if root_node == null or not is_instance_valid(root_node) or not state.has_project():
		return false
	return state.is_project_scene_path(root_node.scene_file_path)


func run_live_quick_check(prefer_display: bool = false, force_manual: bool = false) -> Array[Dictionary]:
	_quick_check_pending = false
	var root_node := _get_edited_scene_root()
	if root_node == null:
		_quick_diagnostics.clear()
		_quick_check_state = "none"
		if prefer_display:
			_diag_source_mode = "quick"
		_refresh_quick_summary()
		_refresh_diagnostics_list()
		return _quick_diagnostics

	var spath := root_node.scene_file_path
	_active_scene_path = spath
	if not force_manual and not _is_scene_eligible_for_auto_quick_check(root_node):
		_quick_diagnostics.clear()
		_quick_check_state = "skipped_unregistered"
		_refresh_quick_summary()
		if _diag_source_mode == "quick":
			_refresh_diagnostics_list()
		return _quick_diagnostics

	if prefer_display or state.last_result_kind.is_empty():
		_diag_source_mode = "quick"
	var rid := ""
	var known_rooms: Dictionary = {}
	for entry in state.get_room_entries():
		var eid := String(entry.get("id", "")).strip_edges()
		if not eid.is_empty():
			known_rooms[eid] = true
		if _StateScript.resolve_owning_external_path(String(entry.get("scene_path", ""))) == _StateScript.resolve_owning_external_path(spath):
			rid = eid
	_quick_diagnostics = _QuickCheckScript.scan_live_room(root_node, spath, rid, state.get_pack_id(), known_rooms)
	_quick_check_state = "manual_done" if force_manual else "auto_done"
	_refresh_quick_summary()
	_refresh_diagnostics_list()
	return _quick_diagnostics


## 供 EditorPlugin._get_unsaved_status() 查询当前包工程是否有未保存的工作台外部资源修改。
func get_unsaved_status_text() -> String:
	flush_pending_watch_refresh()
	if not state.has_unsaved_project_changes():
		return ""
	var dirty := state.get_dirty_resource_paths(_get_edited_scene_root())
	if dirty.is_empty():
		return ""
	return "内容包工作台存在未保存的工程或关联资源修改（%s）。" % ", ".join(dirty)


## 供 EditorPlugin._save_external_data() 在 Godot 原生全存或关闭退出确认时落盘本工程脏外部资源。
func save_external_data_from_editor() -> Dictionary:
	flush_pending_watch_refresh()
	if not state.has_unsaved_project_changes():
		return {"ok": true}
	_internal_saving = true
	var res := state.save_dirty_external_resources(_get_edited_scene_root())
	_internal_saving = false
	if bool(res.get("ok", false)):
		if state.get_pending_recovery_info().is_empty():
			_pending_recovery_info = {}
		_set_status("已随编辑器保存当前内容包工程修改。")
	else:
		_set_status(String(res.get("message", "保存当前内容包工程失败。")))
	_refresh_project_header()
	return res


## 供 EditorPlugin._disable_plugin() 在插件被主动禁用、即将销毁工作台前执行方案 B 保护：
## 1) 当前包工程 pack.tres 保持 3A 行为（已撤销回干净态跳过，否则原子保存，写盘失败写单文件恢复副本）；
## 2) 工作台主动修改的其他外部 .tres（内容束、任务内嵌动作等）：
##    - 默认关闭自动保存：绝不覆写磁盘原件，全部写入隔离恢复副本 <rec>/<key>_ext/；
##    - 当前工程显式勾选「允许禁用时自动保存关联外部资源」：尝试原子写盘，写盘失败自动回退隔离恢复副本；
## 3) 无关检查器修改（如 shared_wall.tres）绝不自动保存也不混入工作台恢复副本，仅在 skipped_other_dirty 提示。
func prepare_for_plugin_disable() -> Dictionary:
	flush_pending_watch_refresh()
	var result := {
		"saved_project": false,
		"saved_workbench_resources": [],
		"ext_backups_written": [],
		"failed_workbench_resources": [],
		"backup_written": false,
		"backup_path": "",
		"auto_save_ext_authorized": false,
		"skipped_other_dirty": [],
		"warning_message": "",
		"error_message": "",
		"ok": true,
	}
	if not state.has_project():
		return result

	var root_node := _get_edited_scene_root()
	var warnings: Array[String] = []
	var auto_save_ext := is_auto_save_workbench_ext_on_disable_enabled(state.project_path)
	result["auto_save_ext_authorized"] = auto_save_ext

	if state.has_dirty_project_file():
		if state.does_project_match_disk():
			state.mark_resource_path_saved(state.project_path)
		else:
			_internal_saving = true
			var save_res := state.save_project_resource_only()
			_internal_saving = false
			if bool(save_res.get("ok", false)):
				result["saved_project"] = true
				_call_bridge("notify_file_created", [state.project_path])
			else:
				result["ok"] = false
				var err_msg := String(save_res.get("message", "写入包工程失败"))
				var bak := state.write_disable_recovery_backup()
				if bool(bak.get("ok", false)):
					result["backup_written"] = true
					result["backup_path"] = String(bak.get("backup_path", ""))
					var warn_txt := (
						"禁用插件前保存当前内容包工程（%s）失败（%s）。已将未保存的工作台修改写入恢复副本：%s；请修复权限或磁盘问题后重新启用插件并打开该工程以恢复修改。"
						% [state.project_path, err_msg, String(bak.get("backup_path", ""))]
					)
					warnings.append(warn_txt)
					if Engine.is_editor_hint():
						push_warning(warn_txt)
				else:
					var fatal_txt := (
						"禁用插件前保存当前内容包工程（%s）失败（%s），且写入恢复副本也失败（%s）；本次未保存的工作台修改将在插件卸载后丢失。"
						% [state.project_path, err_msg, String(bak.get("message", ""))]
					)
					result["error_message"] = fatal_txt
					if Engine.is_editor_hint():
						push_error(fatal_txt)

	_internal_saving = true
	var wb_res := state.protect_workbench_external_resources_on_disable(auto_save_ext, root_node)
	_internal_saving = false
	var saved_wb: Array = wb_res.get("saved_paths", [])
	var ext_baks: Array = wb_res.get("backup_written_paths", [])
	var preserved_conflicts: Array = wb_res.get("preserved_conflicts", [])
	var save_failed_wb: Array = wb_res.get("save_failed", [])
	var bak_failed_wb: Array = wb_res.get("backup_failed", [])
	var handled_paths: Dictionary = wb_res.get("handled_paths", {})
	result["saved_workbench_resources"] = saved_wb
	result["ext_backups_written"] = ext_baks
	result["preserved_conflicts"] = preserved_conflicts
	result["failed_workbench_resources"] = save_failed_wb + bak_failed_wb
	for sp in saved_wb:
		_call_bridge("notify_file_created", [String(sp)])
	if not ext_baks.is_empty():
		result["backup_written"] = true
		if String(result["backup_path"]).is_empty():
			var rec_info := state.get_pending_recovery_info(state.project_path)
			result["backup_path"] = String(rec_info.get("ext_dir_path", ""))
	if not preserved_conflicts.is_empty():
		var pc_paths: Array[String] = []
		for pc_raw in preserved_conflicts:
			pc_paths.append(String((pc_raw as Dictionary).get("path", "")))
		var pc_warn := (
			"禁用插件保护：文件（%s）此前已存在尚未处理的恢复副本；为防止覆盖旧修改，原恢复副本已保持不变，并将本次新快照另存至当前工程隔离恢复目录。"
			% ", ".join(pc_paths)
		)
		warnings.append(pc_warn)
		if Engine.is_editor_hint():
			push_warning(pc_warn)
	if not save_failed_wb.is_empty():
		result["ok"] = false
		var fail_parts: Array[String] = []
		for f_item in save_failed_wb:
			var fd := f_item as Dictionary
			fail_parts.append("%s（%s）" % [String(fd.get("path", "")), String(fd.get("message", ""))])
		var fb_note := "。已写入恢复副本的文件有 %s，重新启用插件并打开本工程时可恢复。" % ", ".join(ext_baks) if not ext_baks.is_empty() else ""
		var wb_warn := "禁用插件前自动保存工作台修改的关联外部资源失败：%s%s" % ["; ".join(fail_parts), fb_note]
		warnings.append(wb_warn)
		if Engine.is_editor_hint():
			push_warning(wb_warn)
	elif not ext_baks.is_empty():
		var info_txt := (
			"禁用插件保护：当前工程未启用自动保存关联外部资源，已将工作台修改的外部资源（%s）写入隔离恢复副本（未改动磁盘原件）；重新启用插件并打开该工程时可确认恢复并保存或放弃。"
			% ", ".join(ext_baks)
		)
		warnings.append(info_txt)
	if not bak_failed_wb.is_empty():
		result["ok"] = false
		var bf_parts: Array[String] = []
		for bf_item in bak_failed_wb:
			var bfd := bf_item as Dictionary
			bf_parts.append("%s（%s）" % [String(bfd.get("path", "")), String(bfd.get("message", ""))])
		var fatal_wb := "禁用插件前写入工作台外部资源恢复副本失败：%s" % "; ".join(bf_parts)
		result["error_message"] = (String(result["error_message"]) + "\n" + fatal_wb).strip_edges()
		if Engine.is_editor_hint():
			push_error(fatal_wb)

	var other_dirty := state.get_non_project_dirty_resource_paths(root_node, handled_paths)
	result["skipped_other_dirty"] = other_dirty
	if not other_dirty.is_empty():
		var other_warn := (
			"禁用插件提示：以下非工作台直接修改的外部资源存在未保存修改（%s）。为避免未经授权覆盖其他场景或工程资源，插件禁用时未自动写入这些文件，请在检查器或编辑器保存中自行确认。"
			% ", ".join(other_dirty)
		)
		warnings.append(other_warn)
		if Engine.is_editor_hint():
			push_warning(other_warn)

	result["warning_message"] = "\n".join(warnings)
	return result


func has_pending_recovery() -> bool:
	return not _pending_recovery_info.is_empty() and not state.get_pending_recovery_info().is_empty()


func apply_pending_recovery() -> Dictionary:
	if _pending_recovery_info.is_empty():
		return {"ok": false, "saved": false, "message": "当前工程没有待恢复副本。"}
	_internal_saving = true
	var res := state.apply_pending_recovery()
	_internal_saving = false
	if bool(res.get("ok", false)):
		for sp in (res.get("saved_paths", []) as Array):
			_call_bridge("notify_file_created", [String(sp)])
		var remain := state.get_pending_recovery_info(state.project_path)
		_pending_recovery_info = remain
		_set_status(String(res.get("message", "")))
		_refresh_all_ui()
		run_live_quick_check()
		_call_bridge("refresh_inspected_action")
	else:
		_set_status(String(res.get("message", "恢复未保存修改失败。")))
	return res


func discard_pending_recovery() -> void:
	if state.has_project():
		var failed := state.restore_backed_up_cache()
		if not failed.is_empty():
			_set_status("无法载入磁盘版本，已保留恢复副本，请修复后重试：%s" % ", ".join(failed))
			return
		state.clear_pending_recovery(state.project_path)
		state.refresh_resource_watches(_get_edited_scene_root())
		state.refresh_snapshot_state()
		_refresh_all_ui()
		_call_bridge("refresh_inspected_action")
	_pending_recovery_info = {}
	_set_status("已放弃恢复副本，继续使用磁盘上的当前工程内容。")


func shutdown() -> void:
	_quick_check_pending = false
	_watch_refresh_pending = false
	_quick_check_state = "none"
	_pending_job_kind = ""
	_pending_save_plan = {}
	_pending_switch_action = {}
	_pending_recovery_info = {}
	_pending_conflict_op = {}
	runner.shutdown_blocking()
	# 原生历史可能继续持有外部资源。已备份的改动不能借共享缓存混入另一包或稍后处理的保存清单。
	if state.has_unsaved_project_changes():
		var failed := state.restore_backed_up_cache()
		if not failed.is_empty() and Engine.is_editor_hint():
			push_warning("以下文件无法恢复缓存中的磁盘版本，已保留恢复副本：%s" % ", ".join(failed))
	state.clear_project()


# ------------------------------------------------------------------------------
# 核心公开操作（按钮回调及测试均可直接驱动）
# ------------------------------------------------------------------------------

func open_project_file(path: String) -> Dictionary:
	if runner.is_busy():
		var msg := "检查或导出进行中，暂不允许切换内容包工程；请等待完成或先点击「中止导出」。"
		_set_status(msg)
		return {"ok": false, "message": msg}
	var precheck := state.validate_existing_project_file(path)
	if not bool(precheck["ok"]):
		_set_status(String(precheck["message"]))
		return precheck
	var clean_path := String(precheck["clean_path"])
	flush_pending_watch_refresh()
	if state.has_unsaved_project_changes():
		return _prompt_project_switch_confirmation({"kind": "open", "path": clean_path})
	return _execute_open_project(clean_path)


func create_project_from_inputs(target_path: String, pack_id: String, display_name: String, pack_kind: String = "datapack") -> Dictionary:
	if runner.is_busy():
		var msg := "检查或导出进行中，暂不允许新建工程。"
		_set_status(msg)
		return {"ok": false, "message": msg}
	var precheck := _StateScript.validate_new_project_inputs(target_path, pack_id, pack_kind)
	if not bool(precheck["ok"]):
		_set_status(String(precheck["message"]))
		return precheck
	flush_pending_watch_refresh()
	if state.has_unsaved_project_changes():
		return _prompt_project_switch_confirmation({
			"kind": "create",
			"path": String(precheck["clean_path"]),
			"pack_id": String(precheck["clean_id"]),
			"pack_kind": pack_kind,
			"display_name": display_name,
		})
	return _execute_create_project(String(precheck["clean_path"]), String(precheck["clean_id"]), display_name, pack_kind)


func _prompt_project_switch_confirmation(action: Dictionary) -> Dictionary:
	_pending_switch_action = action.duplicate(true)
	var dirty_paths := state.get_dirty_resource_paths(_get_edited_scene_root())
	var lines: Array[String] = [
		"当前内容包工程（%s）存在尚未保存的工作台修改：" % state.project_path,
		"",
	]
	for dp in dirty_paths:
		lines.append("  • " + dp)
	lines.append("")
	lines.append("请选择如何处理当前工程修改后再继续（绝不会触碰其他无关工程或场景）：")
	lines.append("• 保存并继续：落盘上述修改后再切换；任一保存失败将留在当前工程。")
	lines.append("• 放弃修改并继续：仅将上述资源恢复为磁盘已保存内容后再切换。")
	lines.append("• 取消切换：留在当前工程，保留全部未保存修改。")
	project_switch_confirm_text.text = "\n".join(lines)
	if is_inside_tree():
		project_switch_confirm_dialog.call_deferred("popup_centered", Vector2i(520, 280))
	return {"ok": true, "awaiting": "project_switch_confirm", "dirty_paths": dirty_paths}


func _on_project_switch_save_confirmed() -> void:
	if _pending_switch_action.is_empty():
		return
	project_switch_confirm_dialog.hide()
	var action := _pending_switch_action
	_pending_switch_action = {}
	flush_pending_watch_refresh()
	_internal_saving = true
	var save_res := state.save_dirty_external_resources(_get_edited_scene_root())
	_internal_saving = false
	if not bool(save_res.get("ok", false)):
		_set_status("保存当前内容包工程失败，已中止切换以保护修改：%s" % String(save_res.get("message", "")))
		_refresh_all_ui()
		return
	_execute_switch_action(action)


func _on_project_switch_custom_action(action_name: StringName) -> void:
	if action_name != &"discard" or _pending_switch_action.is_empty():
		return
	project_switch_confirm_dialog.hide()
	var action := _pending_switch_action
	_pending_switch_action = {}
	_watch_refresh_pending = false
	state.discard_dirty_external_resources(_get_edited_scene_root())
	_execute_switch_action(action)


func _on_project_switch_canceled() -> void:
	_pending_switch_action = {}
	_set_status("已取消切换，保留当前内容包工程与未保存修改。")


func _execute_switch_action(action: Dictionary) -> Dictionary:
	var kind := String(action.get("kind", ""))
	if kind == "open":
		return _execute_open_project(String(action.get("path", "")))
	if kind == "create":
		return _execute_create_project(
			String(action.get("path", "")),
			String(action.get("pack_id", "")),
			String(action.get("display_name", "")),
			String(action.get("pack_kind", "datapack"))
		)
	return {"ok": false, "message": "未知工程切换操作。"}


func _execute_open_project(clean_path: String) -> Dictionary:
	_watch_refresh_pending = false
	_pending_job_kind = ""
	_pending_save_plan = {}
	_pending_switch_action = {}
	_pending_recovery_info = {}
	_pending_conflict_op = {}
	var res := state.load_project(clean_path)
	_set_status(String(res.get("message", "")))
	if not bool(res["ok"]):
		_refresh_all_ui()
		return res
	var root_node := _get_edited_scene_root()
	state.refresh_resource_watches(root_node)
	var active_idx := state.find_room_index_by_scene_path(root_node.scene_file_path) if root_node != null else -1
	_selected_room_index = active_idx if active_idx >= 0 else (0 if state.get_room_entries().size() > 0 else -1)
	_check_pending_recovery_for_current_project()
	_refresh_all_ui()
	run_live_quick_check()
	_notify_layout_dirty()
	_call_bridge("refresh_inspected_action")
	return res


func _configure_recovery_dialog_mode(is_conflict: bool) -> void:
	if is_conflict:
		recovery_confirm_dialog.title = "目标文件存在待处理的恢复副本"
		recovery_confirm_dialog.ok_button_text = "恢复此前修改并继续"
		recovery_confirm_dialog.cancel_button_text = "取消本次操作"
		if _recovery_discard_btn != null:
			_recovery_discard_btn.text = "放弃此前修改并继续"
	else:
		recovery_confirm_dialog.title = "发现上次禁用插件时保留的恢复副本"
		recovery_confirm_dialog.ok_button_text = "恢复并保存"
		recovery_confirm_dialog.cancel_button_text = "稍后处理"
		if _recovery_discard_btn != null:
			_recovery_discard_btn.text = "放弃恢复副本"


func _check_pending_recovery_for_current_project() -> void:
	_pending_recovery_info = {}
	_pending_conflict_op = {}
	if not state.has_project():
		return
	var info := state.get_pending_recovery_info(state.project_path)
	if info.is_empty():
		return
	_pending_recovery_info = info
	_configure_recovery_dialog_mode(false)
	var lines: Array[String] = [
		"检测到上次禁用插件时保留的未保存工作台修改副本（工程：%s）：" % state.project_path,
		"",
	]
	if bool(info.get("has_project_backup", false)):
		var p_add: Array = info.get("project_additional_backup_paths", []) as Array
		var p_extra := "（另保留 %d 份后续快照）" % p_add.size() if not p_add.is_empty() else ""
		lines.append("  • [包工程] %s（副本：%s）%s" % [state.project_path, String(info.get("backup_tres_path", "")), p_extra])
	for ext_raw in (info.get("ext_entries", []) as Array):
		var ext_e := ext_raw as Dictionary
		var r_tag := "写入失败回退" if String(ext_e.get("reason", "")) == "save_failed" else "默认隔离保护"
		var e_add: Array = ext_e.get("additional_backup_paths", []) as Array
		var e_extra := "（另保留 %d 份后续快照）" % e_add.size() if not e_add.is_empty() else ""
		lines.append("  • [%s] %s%s" % [r_tag, String(ext_e.get("original_path", "")), e_extra])
	lines.append("")
	lines.append("注意：若上述外部资源被多个工程共享，「恢复并保存」会将改动写回对应磁盘文件。")
	lines.append("请选择如何处理这些恢复副本：")
	lines.append("• 恢复并保存：原位还原到当前内存实例并尝试保存落盘（保留原始引用与共享身份）。")
	lines.append("• 放弃恢复副本：删除备份，保留当前磁盘版本。")
	lines.append("• 稍后处理：暂不覆盖当前内容，保留恢复副本。")
	recovery_confirm_text.text = "\n".join(lines)
	_set_status("检测到该工程存在上次禁用插件保留的恢复副本，请选择恢复或放弃。")
	if is_inside_tree():
		recovery_confirm_dialog.call_deferred("popup_centered", Vector2i(540, 300))


## 单文件恢复冲突守卫（供包工程表单、内容束操作及动作参数助手统一复用）：
## 若目标外部文件存在此前选择「稍后处理」而尚未处理的恢复副本，则在执行任何写盘或内存改动前暂停并询问用户：
## 1) 恢复此前修改并继续；2) 放弃此前修改并继续；3) 取消本次操作。
## 绝不拦截没有待处理副本的其他文件或其他包工程。
func request_recovery_conflict_resolution(
	target_path: String,
	action_label: String,
	continue_cb: Callable,
	abort_cb: Callable = Callable()
) -> Dictionary:
	var norm_target := _StateScript.resolve_owning_external_path(target_path)
	if not state.has_project() or norm_target.is_empty() or not state.has_pending_recovery_for_path(norm_target):
		return continue_cb.call(false) as Dictionary
	var entry := state.get_pending_recovery_entry_for_path(norm_target)
	_pending_recovery_info = state.get_pending_recovery_info(state.project_path)
	_pending_conflict_op = {
		"conflict_path": norm_target,
		"action_label": action_label,
		"continue_cb": continue_cb,
		"abort_cb": abort_cb,
	}
	_configure_recovery_dialog_mode(true)
	var r_tag := "写入失败回退" if String(entry.get("reason", "")) == "save_failed" else "默认隔离保护"
	var add_baks: Array = entry.get("additional_backup_paths", []) as Array
	var add_note := "\n（该文件另有 %d 份保留快照，均位于当前工程隔离恢复目录）" % add_baks.size() if not add_baks.is_empty() else ""
	var lines: Array[String] = [
		"准备执行「%s」将修改以下文件，但该文件存在上次禁用插件保留且尚未处理的恢复副本：" % action_label,
		"",
		"  • [%s] %s" % [r_tag, norm_target],
		"  • 副本位置：%s%s" % [String(entry.get("backup_path", "")), add_note],
		"",
		"为避免后续修改静默覆盖此前保留的改动，请选择如何处理该文件的恢复副本（不影响其他文件或工程）：",
		"• 恢复此前修改并继续：先原位恢复该文件的备份并保存到磁盘，成功后再继续本次操作。",
		"• 放弃此前修改并继续：删除该文件的备份、保留当前磁盘版本，并继续本次操作。",
		"• 取消本次操作：保留恢复副本，不对当前内容或磁盘作任何改动。",
	]
	recovery_confirm_text.text = "\n".join(lines)
	_set_status("文件 %s 存在待处理恢复副本，请先选择恢复、放弃或取消「%s」。" % [norm_target, action_label])
	if is_inside_tree():
		recovery_confirm_dialog.call_deferred("popup_centered", Vector2i(560, 320))
	return {
		"ok": true,
		"awaiting": "recovery_conflict",
		"conflict_path": norm_target,
		"action_label": action_label,
	}


func has_pending_recovery_conflict() -> bool:
	return not _pending_conflict_op.is_empty()


func _apply_pending_recovery_for_path(conflict_path: String) -> Dictionary:
	_internal_saving = true
	var res := state.apply_pending_recovery_for_path(conflict_path)
	_internal_saving = false
	if bool(res.get("ok", false)):
		for sp in (res.get("saved_paths", []) as Array):
			_call_bridge("notify_file_created", [String(sp)])
		_pending_recovery_info = state.get_pending_recovery_info(state.project_path)
		_set_status(String(res.get("message", "")))
		_refresh_all_ui()
		run_live_quick_check()
	else:
		_set_status(String(res.get("message", "恢复未保存修改失败。")))
	return res


func _discard_pending_recovery_for_path(conflict_path: String) -> Dictionary:
	var res := state.discard_pending_recovery_for_path(conflict_path)
	if bool(res.get("ok", false)):
		_pending_recovery_info = state.get_pending_recovery_info(state.project_path)
		state.refresh_resource_watches(_get_edited_scene_root())
		state.refresh_snapshot_state()
		_refresh_all_ui()
	else:
		_set_status(String(res.get("message", "无法放弃该文件恢复副本。")))
	return res


func _on_recovery_confirmed() -> void:
	recovery_confirm_dialog.hide()
	if not _pending_conflict_op.is_empty():
		var op := _pending_conflict_op
		_pending_conflict_op = {}
		var cpath := String(op.get("conflict_path", ""))
		var rec_res := _apply_pending_recovery_for_path(cpath)
		if not bool(rec_res.get("ok", false)) or not bool(rec_res.get("saved", false)):
			var abort_cb: Variant = op.get("abort_cb")
			if abort_cb is Callable and (abort_cb as Callable).is_valid():
				(abort_cb as Callable).call("restore_save_failed")
			_call_bridge("refresh_inspected_action")
			return
		# 若该文件仍存在被提升的附加快照，继续保护该快照而不直接覆盖
		if state.has_pending_recovery_for_path(cpath):
			_set_status("已恢复并保存该文件的首份副本，但该文件仍有其他保留快照待确认，请先处理后再继续。")
			var abort_cb2: Variant = op.get("abort_cb")
			if abort_cb2 is Callable and (abort_cb2 as Callable).is_valid():
				(abort_cb2 as Callable).call("additional_recovery_remaining")
			_call_bridge("refresh_inspected_action")
			return
		var cont_cb: Variant = op.get("continue_cb")
		if cont_cb is Callable and (cont_cb as Callable).is_valid():
			(cont_cb as Callable).call(true)
		_call_bridge("refresh_inspected_action")
		return
	apply_pending_recovery()


func _on_recovery_custom_action(action_name: StringName) -> void:
	if action_name != &"discard_recovery":
		return
	recovery_confirm_dialog.hide()
	if not _pending_conflict_op.is_empty():
		var op := _pending_conflict_op
		_pending_conflict_op = {}
		var cpath := String(op.get("conflict_path", ""))
		var disc_res := _discard_pending_recovery_for_path(cpath)
		if not bool(disc_res.get("ok", false)):
			var abort_cb: Variant = op.get("abort_cb")
			if abort_cb is Callable and (abort_cb as Callable).is_valid():
				(abort_cb as Callable).call("discard_failed")
			_call_bridge("refresh_inspected_action")
			return
		var cont_cb: Variant = op.get("continue_cb")
		if cont_cb is Callable and (cont_cb as Callable).is_valid():
			# 放弃分支会回滚与副本一致的内存缓存，同样须将 rebased=true 传给回调以基于最新磁盘状态重定位与叠加。
			(cont_cb as Callable).call(true)
		_call_bridge("refresh_inspected_action")
		return
	discard_pending_recovery()


func _on_recovery_canceled() -> void:
	if not _pending_conflict_op.is_empty():
		var op := _pending_conflict_op
		_pending_conflict_op = {}
		var cpath := String(op.get("conflict_path", ""))
		var label := String(op.get("action_label", "操作"))
		_set_status("已取消「%s」，继续保留文件 %s 的待处理恢复副本。" % [label, cpath])
		return
	_set_status("已暂缓处理恢复副本，可重新打开工程或在修复权限后继续恢复。")


func _execute_create_project(target_path: String, pack_id: String, display_name: String, pack_kind: String = "datapack") -> Dictionary:
	_watch_refresh_pending = false
	_pending_job_kind = ""
	_pending_save_plan = {}
	_pending_switch_action = {}
	_pending_recovery_info = {}
	_pending_conflict_op = {}
	var res := state.create_new_project(target_path, pack_id, pack_kind, display_name)
	_selected_room_index = -1
	_set_status(String(res.get("message", "")))
	if bool(res["ok"]):
		_call_bridge("notify_file_created", [target_path])
		_notify_layout_dirty()
		if pack_kind == "resourcepack":
			var assets_idx := tabs.get_tab_idx_from_control(assets_tab)
			if assets_idx >= 0:
				tabs.current_tab = assets_idx
	_refresh_all_ui()
	run_live_quick_check()
	_call_bridge("refresh_inspected_action")
	return res


func load_snapshot_file(path: String) -> Dictionary:
	if runner.is_busy():
		return {"ok": false, "message": "检查或导出进行中，暂不允许切换能力快照。"}
	_pending_job_kind = ""
	_pending_save_plan = {}
	_pending_switch_action = {}
	var res := state.load_snapshot(path)
	_set_status(String(res.get("message", "")))
	_refresh_all_ui()
	_notify_layout_dirty()
	_call_bridge("refresh_inspected_action")
	return res


func clear_snapshot_file() -> void:
	if runner.is_busy():
		_set_status("检查或导出进行中，暂不允许清除能力快照。")
		return
	_pending_job_kind = ""
	_pending_save_plan = {}
	_pending_switch_action = {}
	state.clear_snapshot()
	_set_status(state.snapshot_status_message)
	_refresh_all_ui()
	_notify_layout_dirty()
	_call_bridge("refresh_inspected_action")


func create_and_register_room(room_id: String, display_name: String, scene_path: String) -> Dictionary:
	if not state.has_project():
		return {"ok": false, "message": "请先新建或选择一个内容包工程。"}
	if state.get_pack_kind() != "datapack":
		var kind_msg := "当前工程类别为 resourcepack，仅 datapack 支持新建玩家房间。"
		_set_status(kind_msg)
		return {"ok": false, "message": kind_msg}
	var clean_id := room_id.strip_edges()
	if clean_id.is_empty():
		var id_msg := "房间 ID 不能为空。"
		_set_status(id_msg)
		return {"ok": false, "message": id_msg}
	if state.find_room_index_by_id(clean_id) >= 0:
		var dup_msg := "房间 ID 已存在，请更换其他名称：%s" % clean_id
		_set_status(dup_msg)
		return {"ok": false, "message": dup_msg}
	var clean_scene := scene_path.strip_edges()
	if clean_scene.is_empty() or not clean_scene.to_lower().ends_with(".tscn"):
		var sc_msg := "房间场景路径必须以 .tscn 结尾。"
		_set_status(sc_msg)
		return {"ok": false, "message": sc_msg}
	var abs_scene := ProjectSettings.globalize_path(clean_scene) if clean_scene.begins_with("res://") or clean_scene.begins_with("user://") else clean_scene
	if FileAccess.file_exists(abs_scene) or DirAccess.dir_exists_absolute(abs_scene):
		var ex_msg := "目标房间场景文件已存在，为避免覆盖已取消创建：%s（如需纳管已有场景，请打开它后点击「+登记当前场景」）。" % clean_scene
		_set_status(ex_msg)
		return {"ok": false, "message": ex_msg}
	return request_recovery_conflict_resolution(state.project_path, "新建并登记房间", func(_after_restore: bool) -> Dictionary:
		if state.find_room_index_by_id(clean_id) >= 0:
			var dup2 := "恢复后房间 ID 已存在，请更换其他名称：%s" % clean_id
			_set_status(dup2)
			return {"ok": false, "message": dup2}
		var mk := _PresetsScript.create_standard_room_scene(clean_scene, clean_id.get_slice(":", 1).to_pascal_case())
		if not bool(mk["ok"]):
			_set_status(String(mk["message"]))
			return mk
		var reg := state.register_room_entry(clean_id, clean_scene, display_name)
		if not bool(reg["ok"]):
			_set_status(String(reg["message"]))
			return reg
		_selected_room_index = int(reg["index"])
		_call_bridge("notify_file_created", [clean_scene])
		_call_bridge("open_scene", [clean_scene])
		_set_status("已创建并登记房间：%s（请按需选择开放门锚点并保存工程）。" % clean_id)
		_refresh_all_ui()
		return {"ok": true, "scene_path": clean_scene, "room_id": clean_id, "index": _selected_room_index}
	)


func register_currently_edited_scene() -> Dictionary:
	if not state.has_project():
		var msg := "请先新建或选择一个内容包工程。"
		_set_status(msg)
		return {"ok": false, "message": msg}
	var root_node := _get_edited_scene_root()
	if root_node == null or root_node.scene_file_path.is_empty():
		var msg2 := "请先保存当前编辑的场景（.tscn），再将其登记为玩家房间。"
		_set_status(msg2)
		return {"ok": false, "message": msg2}
	var spath := root_node.scene_file_path
	var existing_idx := state.find_room_index_by_scene_path(spath)
	if existing_idx >= 0:
		_selected_room_index = existing_idx
		_refresh_room_list_and_form()
		var msg3 := "当前场景已在房间列表中，已为您定位选中。"
		_set_status(msg3)
		return {"ok": true, "index": existing_idx, "already_registered": true}
	var root_name := root_node.name
	return request_recovery_conflict_resolution(state.project_path, "登记当前场景为房间", func(_after_restore: bool) -> Dictionary:
		var live_root := _get_edited_scene_root()
		var cur_idx := state.find_room_index_by_scene_path(spath)
		if cur_idx >= 0:
			_selected_room_index = cur_idx
			_refresh_all_ui()
			return {"ok": true, "index": cur_idx, "already_registered": true}
		var suggested_id := state.suggest_unique_room_id(spath.get_file().get_basename())
		var reg := state.register_room_entry(suggested_id, spath, root_name)
		if bool(reg["ok"]):
			_selected_room_index = int(reg["index"])
			_watch_refresh_pending = false
			state.refresh_resource_watches(live_root)
			_set_status("已登记当前场景为房间：%s" % suggested_id)
		else:
			_set_status(String(reg["message"]))
		_refresh_all_ui()
		run_live_quick_check()
		return reg
	)


func apply_room_form_changes() -> Dictionary:
	var pre_entries := state.get_room_entries()
	if not state.has_project() or _selected_room_index < 0 or _selected_room_index >= pre_entries.size():
		return {"ok": false, "message": "请先在列表中选择一个房间条目。"}
	var target_idx := _selected_room_index
	var pre_entry := pre_entries[target_idx]
	var target_room_id := String(pre_entry.get("id", ""))
	var fields := rooms_tab.collect_room_form_fields()
	var changed_fields: Dictionary = {}
	for k in fields:
		var ks := String(k)
		var new_v := String(fields[k]).strip_edges()
		if ks == "portal_target_entry_id" and new_v.is_empty():
			new_v = "default"
		var old_v := String(pre_entry.get(ks, "")).strip_edges()
		if ks == "portal_target_entry_id" and old_v.is_empty():
			old_v = "default"
		if new_v != old_v:
			changed_fields[ks] = fields[k]
	return request_recovery_conflict_resolution(state.project_path, "应用房间配置", func(rebased: bool) -> Dictionary:
		var use_idx := target_idx
		var apply_dict := fields
		if rebased:
			use_idx = state.find_room_index_by_id(target_room_id)
			if use_idx < 0:
				var gone_msg := "恢复或放弃副本后原房间条目 '%s' 已不存在，已中止应用以避免覆盖其他房间。" % target_room_id
				_set_status(gone_msg)
				_refresh_all_ui()
				return {"ok": false, "message": gone_msg}
			apply_dict = changed_fields
		var res := state.update_room_entry(use_idx, apply_dict)
		if bool(res["ok"]):
			_selected_room_index = use_idx
			if not state.watch_refresh_deferred:
				_watch_refresh_pending = false
			var updated_id := String((res.get("entry", {}) as Dictionary).get("id", target_room_id))
			_set_status("已更新房间配置：%s（导出或完整检查前将提示保存）。" % updated_id)
		else:
			_set_status(String(res["message"]))
		_refresh_all_ui()
		run_live_quick_check()
		return res
	)


## 显式经原生 UndoRedo 清除活动房间中指定 TileMapLayer 的节点元数据 atlas_resource_id（绝不跨房误改，绝不隐式改写）。
func clear_layer_meta_atlas_for_active_room(node_path: String) -> Dictionary:
	if runner.is_busy():
		return {"ok": false, "message": "任务进行中，暂不允许修改场景节点元数据。"}
	if not _is_selected_room_active_in_editor():
		var mismatch_msg := "当前活动编辑场景与所选房间不一致，请先打开目标房间后再清除图层元数据。"
		_set_status(mismatch_msg)
		return {"ok": false, "code": "ACTIVE_SCENE_MISMATCH", "message": mismatch_msg}
	var root_node := _get_edited_scene_root()
	if root_node == null:
		return {"ok": false, "message": "未打开有效场景。"}
	var target := root_node.get_node_or_null(node_path)
	if target == null or not (target is TileMapLayer):
		return {"ok": false, "message": "找不到目标 TileMapLayer 节点：%s" % node_path}
	if not target.has_meta(&"atlas_resource_id"):
		return {"ok": true, "changed": false, "message": "该图层未设置 atlas_resource_id 元数据。"}

	var prev_val: Variant = target.get_meta(&"atlas_resource_id")
	var ur: Variant = _get_undo_redo()
	if ur != null and ur is EditorUndoRedoManager:
		var eur := ur as EditorUndoRedoManager
		eur.create_action("清除瓦片层 atlas_resource_id 元数据")
		eur.add_do_method(target, &"remove_meta", &"atlas_resource_id")
		eur.add_undo_method(target, &"set_meta", &"atlas_resource_id", prev_val)
		eur.commit_action()
	else:
		target.remove_meta(&"atlas_resource_id")

	state.bump_content_revision()
	_refresh_stale_banner()
	rooms_tab.refresh_tile_layer_inspection(state, root_node, runner.is_busy())
	run_live_quick_check()
	var ok_msg := "已清除图层 '%s' 的节点元数据 atlas_resource_id（支持 Ctrl+Z 撤销），现在将采用房间映射或无图集回退。" % target.name
	_set_status(ok_msg)
	return {"ok": true, "changed": true, "previous_value": prev_val, "message": ok_msg}


## 根据当前房间的开放门锚点，自动生成返回宿主地图的 MapPortal2D。
func add_return_portal_for_selected_room() -> Dictionary:
	var entries := state.get_room_entries()
	if not state.has_project() or _selected_room_index < 0 or _selected_room_index >= entries.size():
		var no_sel_msg := "请先在房间列表中选择一个已登记房间。"
		_set_status(no_sel_msg)
		return {"ok": false, "code": "NO_ROOM_SELECTED", "message": no_sel_msg}
	var sel_entry := entries[_selected_room_index]
	var sel_scene := _StateScript.resolve_owning_external_path(String(sel_entry.get("scene_path", "")))
	var root_node := _get_edited_scene_root()
	var active_scene := _StateScript.resolve_owning_external_path(root_node.scene_file_path) if root_node != null else ""
	if root_node == null or sel_scene.is_empty() or active_scene != sel_scene:
		var mismatch_msg := "当前活动编辑场景与选中的房间「%s」（%s）不一致，请先点击「打开」或双击房间列表切换到目标房间，再添加返回原地图出口。" % [
			String(sel_entry.get("id", "")),
			String(sel_entry.get("scene_path", "")),
		]
		_set_status(mismatch_msg)
		_refresh_room_action_buttons()
		return {"ok": false, "code": "ACTIVE_SCENE_MISMATCH", "message": mismatch_msg}
	var anchor_id := rooms_tab.read_selected_anchor_value()
	var resolved := state.resolve_anchor_return_target(anchor_id)
	if not bool(resolved["ok"]):
		_set_status(String(resolved["message"]))
		return resolved
	var res := _PresetsScript.add_map_portal(
		root_node,
		_get_undo_redo(),
		String(resolved["host_map_id"]),
		String(resolved["return_entry_id"]),
		Vector2(64.0, 200.0),
		"ReturnToHostPortal"
	)
	_on_preset_added(res)
	return res


func create_and_attach_content_bundle(target_path: String) -> Dictionary:
	if runner.is_busy():
		var bmsg := "检查或导出进行中，暂不允许修改内容束。"
		_set_status(bmsg)
		return {"ok": false, "message": bmsg}
	var chk := state.precheck_create_content_bundle(target_path)
	if not bool(chk["ok"]):
		_set_status(String(chk.get("message", "")))
		return chk
	return request_recovery_conflict_resolution(state.project_path, "新建并挂载内容束", func(_after_restore: bool) -> Dictionary:
		var res := state.create_and_attach_content_bundle(target_path, _get_undo_redo())
		_set_status(String(res.get("message", "")))
		if bool(res["ok"]):
			_call_bridge("notify_file_created", [String(res.get("path", target_path))])
			_refresh_all_ui()
		return res
	)


func attach_existing_content_bundle(res_path: String) -> Dictionary:
	if runner.is_busy():
		var bmsg := "检查或导出进行中，暂不允许修改内容束。"
		_set_status(bmsg)
		return {"ok": false, "message": bmsg}
	var chk := state.precheck_attach_content_bundle(res_path)
	if not bool(chk["ok"]):
		_set_status(String(chk.get("message", "")))
		return chk
	return request_recovery_conflict_resolution(state.project_path, "挂载内容束", func(_after_restore: bool) -> Dictionary:
		var res := state.attach_existing_content_bundle(res_path, _get_undo_redo())
		_set_status(String(res.get("message", "")))
		if bool(res["ok"]):
			_refresh_all_ui()
		return res
	)


func create_and_register_content_resource(category: String, entry_id: String, display_name: String, target_path: String) -> Dictionary:
	if runner.is_busy():
		var bmsg := "检查或导出进行中，暂不允许新建内容资源。"
		_set_status(bmsg)
		return {"ok": false, "message": bmsg}
	var chk := state.precheck_create_content_resource(category, entry_id, target_path)
	if not bool(chk["ok"]):
		_set_status(String(chk.get("message", "")))
		return chk
	var bundle_path := String(chk.get("bundle_path", ""))
	return request_recovery_conflict_resolution(bundle_path, "新建并登记内容资源", func(_after_restore: bool) -> Dictionary:
		var res := state.create_and_register_content_resource(category, entry_id, display_name, target_path, _get_undo_redo())
		_set_status(String(res.get("message", "")))
		if bool(res["ok"]):
			_call_bridge("notify_file_created", [String(res.get("path", target_path))])
			var created_res: Variant = res.get("resource")
			if created_res is Resource:
				_call_bridge("inspect_object", [created_res as Resource, ""])
			_refresh_all_ui()
		return res
	)


func register_existing_content_resource(category: String, res_path: String) -> Dictionary:
	if runner.is_busy():
		var bmsg := "检查或导出进行中，暂不允许挂入内容资源。"
		_set_status(bmsg)
		return {"ok": false, "message": bmsg}
	var chk := state.precheck_register_existing_content_resource(category, res_path)
	if not bool(chk["ok"]):
		_set_status(String(chk.get("message", "")))
		return chk
	var bundle_path := String(chk.get("bundle_path", ""))
	return request_recovery_conflict_resolution(bundle_path, "挂入已有内容资源", func(_after_restore: bool) -> Dictionary:
		var res := state.register_existing_content_resource(category, res_path, _get_undo_redo())
		_set_status(String(res.get("message", "")))
		if bool(res["ok"]):
			_refresh_all_ui()
		return res
	)


func remove_content_resource_ref(category: String, direct_index: int) -> Dictionary:
	if runner.is_busy():
		var bmsg := "检查或导出进行中，暂不允许移除内容引用。"
		_set_status(bmsg)
		return {"ok": false, "message": bmsg}
	var chk := state.precheck_remove_content_resource_ref(category, direct_index)
	if not bool(chk["ok"]):
		_set_status(String(chk.get("message", "")))
		return chk
	var bundle_path := String(chk.get("bundle_path", ""))
	var old_arr := chk.get("old_arr", []) as Array
	var target_elem: Variant = old_arr[direct_index]
	return request_recovery_conflict_resolution(bundle_path, "从内容束移除资源引用", func(rebased: bool) -> Dictionary:
		var use_idx := direct_index
		if rebased:
			var cur_bundle := state.get_content_bundle()
			var cur_raw: Variant = cur_bundle.get(category) if cur_bundle != null else null
			if cur_raw is Array:
				use_idx = (cur_raw as Array).find(target_elem)
				if use_idx < 0:
					var gone_msg := "恢复或放弃副本后原目标条目已不在列表中，已取消移除以避免误删其他条目。"
					_set_status(gone_msg)
					_refresh_all_ui()
					return {"ok": false, "message": gone_msg}
		var res := state.remove_content_resource_ref(category, use_idx, _get_undo_redo())
		_set_status(String(res.get("message", "")))
		if bool(res["ok"]):
			_refresh_all_ui()
		return res
	)


func request_full_validate() -> Dictionary:
	return _begin_job_flow("validate")


func request_export() -> Dictionary:
	return _begin_job_flow("export")


func request_abort_job() -> bool:
	var ok := runner.request_abort()
	if ok:
		_set_status("正在中止子进程并清理临时文件...")
		_refresh_job_buttons()
	return ok


func locate_diagnostic(diag: Dictionary) -> Dictionary:
	if diag.is_empty():
		return {"ok": false, "message": "无效诊断项。"}
	var spath := String(diag.get("scene_path", "")).strip_edges()
	var npath := String(diag.get("node_path", "")).strip_edges()
	var rpath := String(diag.get("resource_path", "")).strip_edges()
	var field := String(diag.get("field", "")).strip_edges()

	if not spath.is_empty() and (not npath.is_empty() or rpath.is_empty()):
		var norm_target := _StateScript.resolve_owning_external_path(spath)
		var cur_root := _get_edited_scene_root()
		var cur_path := _StateScript.resolve_owning_external_path(cur_root.scene_file_path) if cur_root != null else ""
		if cur_path != norm_target:
			_call_bridge("open_scene", [spath])
		var target_root := _get_edited_scene_root()
		var opened_path := _StateScript.resolve_owning_external_path(target_root.scene_file_path) if target_root != null else ""
		if target_root != null and opened_path == norm_target:
			var target_node: Node = target_root
			if not npath.is_empty() and npath != ".":
				var found := target_root.get_node_or_null(npath)
				if found == null and not npath.contains("/"):
					found = target_root.find_child(npath, true, false)
				if found != null:
					target_node = found
			_call_bridge("edit_node", [target_node])
			_call_bridge("select_node", [target_node])
			if not field.is_empty():
				_call_bridge("inspect_object", [target_node, field])
			return {"ok": true, "target_type": "node", "node": target_node, "scene_path": spath}
		return {"ok": false, "message": "无法打开目标房间场景进行定位：%s" % spath}

	if not rpath.is_empty():
		var file_only := _StateScript.resolve_owning_external_path(rpath)
		if not file_only.is_empty():
			var loaded := ResourceLoader.load(file_only)
			if loaded != null:
				_call_bridge("inspect_object", [loaded, field])
				return {"ok": true, "target_type": "resource", "resource": loaded, "resource_path": file_only}

	if state.has_project():
		_call_bridge("inspect_object", [state.project_resource, field])
		return {"ok": true, "target_type": "project", "resource": state.project_resource}
	return {"ok": false, "message": "无法定位该诊断条目。"}


# ------------------------------------------------------------------------------
# 保存确认、无快照二次确认与子进程启动编排（关键操作前强制实时图校验，绝不依赖未到期防抖）
# ------------------------------------------------------------------------------

func _begin_job_flow(kind: String) -> Dictionary:
	if runner.is_busy():
		var msg := "已有任务正在运行，请等待完成或先点击「中止导出」。"
		_set_status(msg)
		return {"ok": false, "code": "RUNNER_BUSY", "message": msg}
	if not state.has_project():
		var msg2 := "请先新建或选择一个内容包工程（.tres）。"
		_set_status(msg2)
		return {"ok": false, "code": "MISSING_PROJECT", "message": msg2}
	if state.is_snapshot_blocking_export():
		_set_status(state.snapshot_status_message)
		return {"ok": false, "code": state.snapshot_error_code, "message": state.snapshot_status_message}

	if kind == "export":
		var out_target := export_output_edit.text.strip_edges()
		if out_target.is_empty():
			var msg3 := "请先指定导出输出路径（目录或 .zip 文件）。"
			_set_status(msg3)
			return {"ok": false, "code": "INVALID_OUTPUT_PATH", "message": msg3}
		var safe := PackExporter.check_output_target_safety(out_target, is_export_as_zip())
		if not bool(safe["ok"]):
			_set_status(String(safe["message"]))
			return safe

	_pending_job_kind = kind
	_pending_switch_action = {}
	flush_pending_watch_refresh()
	var unsaved_scenes := _get_unsaved_scenes()
	_pending_save_plan = state.build_save_confirmation_plan(unsaved_scenes, _get_edited_scene_root())

	if bool(_pending_save_plan.get("has_items", false)):
		save_confirm_text.text = _format_save_plan_text(_pending_save_plan, kind)
		save_confirm_dialog.title = "确认保存关联场景与资源"
		if is_inside_tree():
			save_confirm_dialog.popup_centered(Vector2i(520, 320))
		return {"ok": true, "awaiting": "save_confirm", "save_plan": _pending_save_plan}

	return _after_save_confirmed()


func _on_save_confirmed() -> void:
	if _pending_job_kind.is_empty():
		return
	save_confirm_dialog.hide()
	var scenes_to_save: Array[String] = []
	for s in (_pending_save_plan.get("unsaved_project_scenes", []) as Array):
		scenes_to_save.append(String(s))

	_internal_saving = true
	if not scenes_to_save.is_empty():
		var scene_save_res := _save_specific_scenes(scenes_to_save)
		if not bool(scene_save_res.get("ok", false)):
			_internal_saving = false
			_pending_job_kind = ""
			_pending_save_plan = {}
			_set_status("保存场景失败，已中止操作：%s" % String(scene_save_res.get("message", "")))
			return

	var ext_order: Array[String] = []
	for ep in (_pending_save_plan.get("all_external_order", []) as Array):
		ext_order.append(String(ep))
	var res_save_res := state.save_external_resources(ext_order, _pending_save_plan.get("external_resources", {}) as Dictionary)
	_internal_saving = false
	var restored_root := _get_edited_scene_root()
	_active_scene_path = restored_root.scene_file_path if restored_root != null else ""
	if not bool(res_save_res.get("ok", false)):
		_pending_job_kind = ""
		_pending_save_plan = {}
		_set_status("保存外部资源失败，已中止操作：%s" % String(res_save_res.get("message", "")))
		return

	if state.get_pending_recovery_info().is_empty():
		_pending_recovery_info = {}
	_pending_save_plan = {}
	_after_save_confirmed()


func _on_save_canceled() -> void:
	_pending_job_kind = ""
	_pending_save_plan = {}
	_set_status("已取消保存，未启动检查或导出。")


func _after_save_confirmed() -> Dictionary:
	var kind := _pending_job_kind
	if kind == "export" and state.needs_no_snapshot_export_confirmation():
		if is_inside_tree():
			no_snapshot_confirm_dialog.call_deferred("popup_centered", Vector2i(480, 200))
		return {"ok": true, "awaiting": "no_snapshot_confirm"}
	return _launch_pending_job()


func _on_no_snapshot_confirmed() -> void:
	_launch_pending_job()


func _on_no_snapshot_canceled() -> void:
	_pending_job_kind = ""
	_set_status("已取消导出；您可以先导入目标游戏的能力快照，或重新点击导出。")


func _launch_pending_job() -> Dictionary:
	var kind := _pending_job_kind
	_pending_job_kind = ""
	if kind != "validate" and kind != "export":
		return {"ok": false, "code": "INVALID_JOB_KIND", "message": "无待执行的检查或导出任务。"}
	var snap_arg := state.snapshot_path if state.has_usable_snapshot() else ""
	var start_rev := state.content_revision

	var res: Dictionary
	if kind == "validate":
		res = runner.start_validate(state.project_path, snap_arg, start_rev)
		if bool(res["ok"]):
			_set_status("正在独立无头子进程中执行完整校验...")
	else:
		var out_target := export_output_edit.text.strip_edges()
		res = runner.start_export(state.project_path, out_target, is_export_as_zip(), snap_arg, start_rev)
		if bool(res["ok"]):
			_set_status("正在独立无头子进程中导出内容包（写入临时位置，原产物保持安全）...")
			_notify_layout_dirty()

	if not bool(res["ok"]):
		_set_status(String(res.get("message", "启动任务失败。")))
	_refresh_job_buttons()
	return res


func _handle_runner_completed(res: Dictionary) -> void:
	if String(res.get("project_path", "")) != state.project_path:
		_refresh_job_buttons()
		return
	if bool(res.get("aborted", false)):
		_set_status(String(res.get("message", "已中止。")))
		_refresh_job_buttons()
		return

	var kind := String(res.get("kind", ""))
	var ok := bool(res.get("ok", false))
	var out_p := String(res.get("output_path", ""))
	var diags: Array[Dictionary] = []
	for d in (res.get("diagnostics", []) as Array):
		if d is Dictionary:
			diags.append(d as Dictionary)
	state.record_job_result(kind, ok, out_p, diags, int(res.get("started_revision", 0)))
	_diag_source_mode = "job"
	_set_status(String(res.get("message", "")))
	_refresh_job_buttons()
	_refresh_stale_banner()
	_refresh_diagnostics_list()


# ------------------------------------------------------------------------------
# 页签信号响应与 UI 刷新辅助
# ------------------------------------------------------------------------------

func _on_preset_requested(preset_id: String) -> void:
	var root := _get_edited_scene_root()
	var ur: Variant = _get_undo_redo()
	var pid := state.get_pack_id()
	var res: Dictionary
	match preset_id:
		"spawn":
			res = _PresetsScript.add_spawn_point(root, ur)
		"npc":
			res = _PresetsScript.add_npc_interactable(root, ur, pid)
		"chest":
			res = _PresetsScript.add_pickup_chest_preset(root, ur, pid)
		"portal":
			res = _PresetsScript.add_map_portal(root, ur)
		"cond_portal":
			res = _PresetsScript.add_conditional_portal_preset(root, ur, pid)
		"encounter":
			res = _PresetsScript.add_encounter_zone(root, ur, pid)
		"solid":
			res = _PresetsScript.add_solid_box(root, ur)
		"vis_tile":
			res = _PresetsScript.add_tile_layer(root, ur, false)
		"solid_tile":
			res = _PresetsScript.add_tile_layer(root, ur, true)
		_:
			res = {"ok": false, "message": "未知预设：%s" % preset_id}
	_on_preset_added(res)


func _on_preset_added(res: Dictionary) -> void:
	_set_status(String(res.get("message", "")))
	if bool(res.get("ok", false)):
		var added_node := res.get("node") as Node
		if added_node != null:
			_call_bridge("edit_node", [added_node])
			_call_bridge("select_node", [added_node])
		state.bump_content_revision()
		_refresh_stale_banner()
		if _is_selected_room_active_in_editor():
			rooms_tab.refresh_tile_layer_inspection(state, _get_edited_scene_root(), runner.is_busy())
		run_live_quick_check()


func _refresh_all_ui() -> void:
	_refresh_project_header()
	_refresh_snapshot_banner()
	_refresh_room_list_and_form()
	_refresh_content_tab()
	assets_tab.refresh_assets(state, runner.is_busy())
	_refresh_quick_summary()
	_refresh_stale_banner()
	_refresh_job_buttons()
	_refresh_diagnostics_list()


func _refresh_content_tab() -> void:
	if content_tab == null:
		return
	content_tab.refresh_all(
		state,
		_get_edited_scene_root(),
		_get_selected_nodes(),
		_get_inspected_object(),
		_get_undo_redo(),
		runner.is_busy()
	)


func _refresh_content_selection_context() -> void:
	if content_tab == null:
		return
	content_tab.refresh_selection_context(_get_edited_scene_root(), _get_selected_nodes(), _get_inspected_object())


func _refresh_content_tab_if_visible() -> void:
	if content_tab != null and tabs != null and tabs.get_current_tab_control() == content_tab:
		_refresh_content_tab()


func _refresh_project_header() -> void:
	_syncing_ui = true
	project_path_edit.text = state.project_path
	inspect_project_btn.disabled = not state.has_project()
	if auto_save_ext_on_disable_check != null:
		auto_save_ext_on_disable_check.disabled = not state.has_project()
		auto_save_ext_on_disable_check.button_pressed = is_auto_save_workbench_ext_on_disable_enabled() if state.has_project() else false
	if state.has_project():
		var s := state.get_project_summary()
		if String(s["kind"]) == "resourcepack":
			project_info_label.text = "包 ID: %s · 类别: resourcepack · 版本: %s · 静态资源数: %d" % [
				String(s["pack_id"]),
				String(s["version"]),
				state.get_resource_files().size(),
			]
		else:
			project_info_label.text = "包 ID: %s · 类别: %s · 版本: %s · 房间数: %d" % [
				String(s["pack_id"]),
				String(s["kind"]),
				String(s["version"]),
				int(s["room_count"]),
			]
	else:
		project_info_label.text = "尚未选择包工程：请新建或打开一个 PackProjectResource（.tres）。"
	_syncing_ui = false


func _refresh_snapshot_banner() -> void:
	_syncing_ui = true
	snapshot_path_edit.text = state.snapshot_path
	reload_snapshot_btn.disabled = state.snapshot_path.is_empty() or runner.is_busy()
	clear_snapshot_btn.disabled = state.snapshot_path.is_empty() or runner.is_busy()
	snapshot_banner_label.text = state.snapshot_status_message
	match state.snapshot_state:
		_StateScript.SnapshotState.VALID_COMPLETE:
			snapshot_banner_label.add_theme_color_override("font_color", Color(0.55, 0.9, 0.6))
		_StateScript.SnapshotState.ERROR:
			snapshot_banner_label.add_theme_color_override("font_color", Color(1.0, 0.45, 0.45))
		_:
			snapshot_banner_label.add_theme_color_override("font_color", Color(0.95, 0.82, 0.45))
	_syncing_ui = false


func _refresh_room_list_and_form() -> void:
	_selected_room_index = rooms_tab.refresh_rooms(state, _selected_room_index, _get_edited_scene_root(), runner.is_busy())


func _is_selected_room_active_in_editor() -> bool:
	var entries := state.get_room_entries()
	if not state.has_project() or _selected_room_index < 0 or _selected_room_index >= entries.size():
		return false
	var sel_scene := _StateScript.resolve_owning_external_path(String(entries[_selected_room_index].get("scene_path", "")))
	if sel_scene.is_empty():
		return false
	var root_node := _get_edited_scene_root()
	if root_node == null:
		return false
	return _StateScript.resolve_owning_external_path(root_node.scene_file_path) == sel_scene


func _refresh_room_action_buttons() -> void:
	rooms_tab.refresh_action_buttons(state, _get_edited_scene_root(), runner.is_busy())


func _refresh_quick_summary() -> void:
	var root_node := _get_edited_scene_root()
	if _active_scene_path.is_empty() and root_node == null:
		rooms_tab.quick_summary_label.text = "当前未打开房间场景。"
		return
	if _quick_check_state == "none":
		rooms_tab.quick_summary_label.text = "当前场景尚未执行即时轻扫（可点击「立即轻扫」手动检查）。"
		return
	if _quick_check_state == "skipped_unregistered":
		rooms_tab.quick_summary_label.text = "当前场景未登记为玩家房间，已跳过自动轻扫（可点击「立即轻扫」手动检查，或点击「+登记当前场景」纳管）。"
		return
	var errs := 0
	var infos := 0
	for d in _quick_diagnostics:
		var sev := String(d.get("severity", "error"))
		if sev == "error":
			errs += 1
		elif sev == "info":
			infos += 1
	if _quick_check_state == "manual_done":
		var reg_note := "" if _is_scene_eligible_for_auto_quick_check(root_node) else "（当前场景尚未登记为玩家房间）"
		if errs == 0 and infos == 0:
			rooms_tab.quick_summary_label.text = "手动轻扫通过：0 项错误，0 项运行期提示%s（不逐格遍历瓦片）。" % reg_note
		else:
			rooms_tab.quick_summary_label.text = "手动轻扫完成：%d 项错误，%d 项运行期提示%s（不逐格遍历瓦片）。" % [errs, infos, reg_note]
		return
	rooms_tab.quick_summary_label.text = "当前场景即时轻扫：%d 项错误，%d 项运行期提示（不逐格遍历瓦片）。" % [errs, infos]


func _refresh_stale_banner() -> void:
	stale_banner_label.visible = state.results_stale
	if state.results_stale:
		stale_banner_label.text = "⚠ 内容在最近一次检查/导出后发生了修改，下方历史结果已过期，请重新执行完整检查或导出。"


func _refresh_job_buttons() -> void:
	var busy := runner.is_busy()
	var can_run := state.has_project() and not busy and not state.is_snapshot_blocking_export()
	new_project_btn.disabled = busy
	open_project_btn.disabled = busy
	open_snapshot_btn.disabled = busy
	reload_snapshot_btn.disabled = busy or state.snapshot_path.is_empty()
	clear_snapshot_btn.disabled = busy or state.snapshot_path.is_empty()
	validate_btn.disabled = not can_run
	export_btn.disabled = not can_run
	export_btn.text = "导出中..." if runner.get_state() == _RunnerScript.State.RUNNING_EXPORT else "导出内容包"
	abort_btn.disabled = not runner.can_abort()
	reveal_output_btn.disabled = state.last_result_output_path.is_empty()
	_refresh_room_action_buttons()
	_refresh_content_tab()
	assets_tab.refresh_assets(state, busy)


func _refresh_diagnostics_list() -> void:
	diag_list.clear()
	_displayed_diagnostics.clear()
	var use_job := (_diag_source_mode == "job" and not state.last_result_kind.is_empty())
	var source := state.last_result_diagnostics if use_job else _quick_diagnostics
	for d in source:
		_displayed_diagnostics.append(d)
		var sev := String(d.get("severity", "error"))
		var pfx := "[错误]" if sev == "error" else ("[警告]" if sev == "warning" else "[说明]")
		var code := String(d.get("code", ""))
		var loc := String(d.get("room_id", d.get("entry_id", "")))
		var np := String(d.get("node_path", ""))
		var loc_txt := ""
		if not loc.is_empty() and not np.is_empty():
			loc_txt = " (%s · %s)" % [loc, np]
		elif not np.is_empty():
			loc_txt = " (%s)" % np
		elif not loc.is_empty():
			loc_txt = " (%s)" % loc
		diag_list.add_item("%s [%s]%s %s" % [pfx, code, loc_txt, String(d.get("message", ""))])
	if _displayed_diagnostics.is_empty():
		if use_job and state.last_result_ok:
			diag_detail_label.text = "最近一次完整检查/导出通过（0 项诊断问题）。"
		else:
			diag_detail_label.text = "当前无诊断问题。"


func _set_status(msg: String) -> void:
	if status_label != null:
		status_label.text = msg


static func _format_save_plan_text(plan: Dictionary, kind: String) -> String:
	var action_name := "完整检查" if kind == "validate" else "导出内容包"
	var lines: Array[String] = ["执行%s前需确认保存当前包工程关联文件（绝不会触碰无关工程或场景）：" % action_name, ""]
	var scenes: Array = plan.get("unsaved_project_scenes", [])
	if not scenes.is_empty():
		lines.append("【未保存的关联房间场景】")
		for s in scenes:
			lines.append("  • " + String(s))
	var dirty_r: Array = plan.get("dirty_external_resources", [])
	if not dirty_r.is_empty():
		lines.append("【已标记修改的包资源】")
		for r in dirty_r:
			lines.append("  • " + String(r))
	var other_r: Array = plan.get("other_external_resources", [])
	if not other_r.is_empty():
		lines.append("【其他关联外部 .tres 资源（含嵌套资源，建议一并落盘以保证子进程一致）】")
		for r in other_r:
			lines.append("  • " + String(r))
	lines.append("")
	lines.append("点击「保存并继续」落盘以上文件；取消或任一保存失败将中止本次操作。")
	return "\n".join(lines)


# ------------------------------------------------------------------------------
# 桥接调用辅助
# ------------------------------------------------------------------------------

func _call_bridge(key: String, args: Array = []) -> Variant:
	if not _bridge.has(key):
		return null
	var cb: Variant = _bridge[key]
	if cb is Callable and (cb as Callable).is_valid():
		return (cb as Callable).callv(args)
	return null


func _get_edited_scene_root() -> Node:
	var r: Variant = _call_bridge("get_edited_scene_root")
	return r as Node if (r is Node and is_instance_valid(r)) else null


func _get_unsaved_scenes() -> PackedStringArray:
	var r: Variant = _call_bridge("get_unsaved_scenes")
	return r as PackedStringArray if r is PackedStringArray else PackedStringArray()


func _get_undo_redo() -> Variant:
	return _call_bridge("get_undo_redo")


func _get_selected_nodes() -> Array:
	var r: Variant = _call_bridge("get_selected_nodes")
	return r as Array if r is Array else []


func _get_inspected_object() -> Object:
	var r: Variant = _call_bridge("get_inspected_object")
	return r as Object if (r is Object and is_instance_valid(r)) else null


func _save_specific_scenes(scene_paths: Array[String]) -> Dictionary:
	var r: Variant = _call_bridge("save_specific_scenes", [scene_paths])
	return r as Dictionary if r is Dictionary else {"ok": true}


func _notify_layout_dirty() -> void:
	_call_bridge("queue_save_layout")


# ------------------------------------------------------------------------------
# 纯原生 Godot Control 界面构建
# ------------------------------------------------------------------------------

func _build_ui() -> void:
	add_theme_constant_override("separation", 6)

	var proj_row := HBoxContainer.new()
	var proj_lbl := Label.new()
	proj_lbl.text = "包工程:"
	project_path_edit = LineEdit.new()
	project_path_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	project_path_edit.placeholder_text = "选择或新建 .tres 包工程文件"
	project_path_edit.editable = false
	new_project_btn = Button.new()
	new_project_btn.text = "新建"
	new_project_btn.pressed.connect(_on_new_project_pressed)
	open_project_btn = Button.new()
	open_project_btn.text = "选择"
	open_project_btn.pressed.connect(func() -> void: _open_file_dialog("open_project", FileDialog.FILE_MODE_OPEN_FILE, PackedStringArray(["*.tres ; 包工程资源"])))
	inspect_project_btn = Button.new()
	inspect_project_btn.text = "检查器"
	inspect_project_btn.pressed.connect(func() -> void:
		if state.has_project():
			_call_bridge("inspect_object", [state.project_resource, ""])
	)
	proj_row.add_child(proj_lbl)
	proj_row.add_child(project_path_edit)
	proj_row.add_child(new_project_btn)
	proj_row.add_child(open_project_btn)
	proj_row.add_child(inspect_project_btn)
	add_child(proj_row)

	project_info_label = Label.new()
	project_info_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(project_info_label)

	auto_save_ext_on_disable_check = CheckBox.new()
	auto_save_ext_on_disable_check.text = "允许禁用插件时自动保存关联外部资源（默认关闭，改存恢复副本）"
	auto_save_ext_on_disable_check.tooltip_text = "默认关闭：禁用插件时不覆写内容束/任务等外部 .tres 原件，而是写入隔离恢复副本并在重开本工程时确认（保护跨工程共享资源）。勾选后仅针对当前包工程自动原子保存工作台修改的关联外部资源，写盘失败自动回退恢复副本；仍绝不自动保存无关检查器修改。"
	auto_save_ext_on_disable_check.disabled = true
	auto_save_ext_on_disable_check.button_pressed = false
	auto_save_ext_on_disable_check.toggled.connect(func(pressed: bool) -> void:
		if not _syncing_ui and state.has_project():
			set_auto_save_workbench_ext_on_disable(pressed, state.project_path)
	)
	add_child(auto_save_ext_on_disable_check)

	var snap_row := HBoxContainer.new()
	var snap_lbl := Label.new()
	snap_lbl.text = "能力快照:"
	snapshot_path_edit = LineEdit.new()
	snapshot_path_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	snapshot_path_edit.placeholder_text = "可选：导入目标游戏 capability_snapshot.json"
	snapshot_path_edit.editable = false
	open_snapshot_btn = Button.new()
	open_snapshot_btn.text = "导入"
	open_snapshot_btn.pressed.connect(func() -> void: _open_file_dialog("open_snapshot", FileDialog.FILE_MODE_OPEN_FILE, PackedStringArray(["*.json ; 能力快照 JSON"]), FileDialog.ACCESS_FILESYSTEM))
	reload_snapshot_btn = Button.new()
	reload_snapshot_btn.text = "重载"
	reload_snapshot_btn.pressed.connect(func() -> void: load_snapshot_file(state.snapshot_path))
	clear_snapshot_btn = Button.new()
	clear_snapshot_btn.text = "清除"
	clear_snapshot_btn.pressed.connect(clear_snapshot_file)
	snap_row.add_child(snap_lbl)
	snap_row.add_child(snapshot_path_edit)
	snap_row.add_child(open_snapshot_btn)
	snap_row.add_child(reload_snapshot_btn)
	snap_row.add_child(clear_snapshot_btn)
	add_child(snap_row)

	snapshot_banner_label = Label.new()
	snapshot_banner_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(snapshot_banner_label)

	tabs = TabContainer.new()
	tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.tab_changed.connect(func(tab_idx: int) -> void:
		if content_tab != null and tabs.get_tab_control(tab_idx) == content_tab:
			_refresh_content_tab()
	)
	add_child(tabs)

	_mount_rooms_tab()
	_mount_content_tab()
	_mount_assets_tab()
	_build_tab_check_export()
	_build_dialogs()


func _mount_rooms_tab() -> void:
	rooms_tab = _RoomsTabScript.new()
	rooms_tab.room_selected.connect(func(idx: int) -> void:
		_selected_room_index = idx
		_refresh_room_list_and_form()
	)
	rooms_tab.room_open_requested.connect(func(idx: int) -> void:
		var entries := state.get_room_entries()
		if idx >= 0 and idx < entries.size():
			_call_bridge("open_scene", [String(entries[idx].get("scene_path", ""))])
	)
	rooms_tab.new_room_requested.connect(_on_new_room_pressed)
	rooms_tab.register_current_scene_requested.connect(register_currently_edited_scene)
	rooms_tab.remove_room_requested.connect(func(idx: int) -> void:
		var pre_entries := state.get_room_entries()
		if idx >= 0 and idx < pre_entries.size() and not runner.is_busy():
			var rm_id := String(pre_entries[idx].get("id", ""))
			request_recovery_conflict_resolution(state.project_path, "移除房间条目", func(rebased: bool) -> Dictionary:
				var use_idx := state.find_room_index_by_id(rm_id) if rebased else idx
				if use_idx < 0:
					_set_status("恢复或放弃副本后房间 '%s' 已不在列表中，已取消移除。" % rm_id)
					_refresh_all_ui()
					return {"ok": false, "message": "基线变更后目标房间已不存在。"}
				_watch_refresh_pending = false
				var rm_res := state.remove_room_entry(use_idx)
				_refresh_all_ui()
				run_live_quick_check()
				return rm_res
			)
	)
	rooms_tab.apply_room_form_requested.connect(func(_fields: Dictionary) -> void:
		apply_room_form_changes()
	)
	rooms_tab.add_return_portal_requested.connect(add_return_portal_for_selected_room)
	rooms_tab.anchor_input_changed.connect(_refresh_room_action_buttons)
	rooms_tab.refresh_tiles_requested.connect(func() -> void:
		rooms_tab.refresh_tile_layer_inspection(state, _get_edited_scene_root(), runner.is_busy())
	)
	rooms_tab.tile_atlases_updated.connect(func(room_idx: int, atlases: Dictionary, status_msg: String) -> void:
		var pre_entries := state.get_room_entries()
		if runner.is_busy() or room_idx < 0 or room_idx >= pre_entries.size():
			return
		var target_rid := String(pre_entries[room_idx].get("id", ""))
		var pre_raw: Variant = pre_entries[room_idx].get("tile_layer_atlases", {})
		var pre_atlases: Dictionary = (pre_raw as Dictionary).duplicate(true) if pre_raw is Dictionary else {}
		var atl_copy := atlases.duplicate(true)
		var added_or_changed: Dictionary = {}
		var removed_keys: Array[String] = []
		for k in atl_copy:
			var ks := String(k).strip_edges()
			var vs := String(atl_copy[k]).strip_edges()
			if not ks.is_empty() and not vs.is_empty() and String(pre_atlases.get(ks, "")).strip_edges() != vs:
				added_or_changed[ks] = vs
		for pk in pre_atlases:
			var pks := String(pk).strip_edges()
			if not pks.is_empty() and (not atl_copy.has(pks) or String(atl_copy.get(pks, "")).strip_edges().is_empty()):
				removed_keys.append(pks)
		request_recovery_conflict_resolution(state.project_path, "更新房间瓦片图集映射", func(rebased: bool) -> Dictionary:
			var use_idx := state.find_room_index_by_id(target_rid) if rebased else room_idx
			if use_idx < 0:
				_set_status("恢复或放弃副本后房间 '%s' 已不存在，已中止瓦片映射更新。" % target_rid)
				_refresh_all_ui()
				return {"ok": false, "message": "基线变更后目标房间已不存在。"}
			var final_atlases := atl_copy
			if rebased:
				var live_entries := state.get_room_entries()
				var live_raw: Variant = live_entries[use_idx].get("tile_layer_atlases", {})
				final_atlases = (live_raw as Dictionary).duplicate(true) if live_raw is Dictionary else {}
				for rk in removed_keys:
					final_atlases.erase(rk)
				for ak in added_or_changed:
					final_atlases[ak] = added_or_changed[ak]
			var res := state.update_room_tile_atlases(use_idx, final_atlases)
			if bool(res["ok"]):
				_set_status(status_msg)
			else:
				_set_status(String(res["message"]))
			if rebased and use_idx != _selected_room_index:
				_selected_room_index = use_idx
				_refresh_room_list_and_form()
			_refresh_stale_banner()
			rooms_tab.refresh_tile_layer_inspection(state, _get_edited_scene_root(), runner.is_busy())
			return res
		)
	)
	rooms_tab.clear_layer_meta_atlas_requested.connect(clear_layer_meta_atlas_for_active_room)
	rooms_tab.preset_requested.connect(_on_preset_requested)
	rooms_tab.manual_quick_check_requested.connect(func() -> void: run_live_quick_check(true, true))
	tabs.add_child(rooms_tab)


func _mount_content_tab() -> void:
	content_tab = _ContentTabScript.new()
	content_tab.create_bundle_requested.connect(func() -> void:
		var base_dir := state.project_path.get_base_dir() if state.has_project() else "res://"
		var candidate := base_dir.path_join("content_bundle.tres")
		var seq := 2
		while FileAccess.file_exists(ProjectSettings.globalize_path(candidate) if candidate.begins_with("res://") or candidate.begins_with("user://") else candidate):
			candidate = base_dir.path_join("content_bundle_%d.tres" % seq)
			seq += 1
		create_and_attach_content_bundle(candidate)
	)
	content_tab.attach_bundle_requested.connect(func() -> void:
		_open_file_dialog("attach_bundle", FileDialog.FILE_MODE_OPEN_FILE, PackedStringArray(["*.tres ; ContentBundleResource"]))
	)
	content_tab.inspect_resource_requested.connect(func(res: Resource) -> void:
		_call_bridge("inspect_object", [res, ""])
	)
	content_tab.create_content_resource_requested.connect(_on_new_content_resource_pressed)
	content_tab.attach_existing_content_requested.connect(func(cat: String) -> void:
		_file_dialog_category = cat
		_open_file_dialog("attach_content_resource", FileDialog.FILE_MODE_OPEN_FILE, PackedStringArray(["*.tres ; 5B 内容资源"]))
	)
	content_tab.remove_content_ref_requested.connect(func(cat: String, d_idx: int) -> void:
		remove_content_resource_ref(cat, d_idx)
	)
	content_tab.scene_node_associated.connect(func(_node: Node, msg: String) -> void:
		state.bump_content_revision()
		_refresh_stale_banner()
		_set_status(msg)
		run_live_quick_check()
	)
	content_tab.action_helper_applied.connect(on_workbench_action_applied)
	content_tab.action_params_helper.set_recovery_conflict_resolver(Callable(self, &"request_recovery_conflict_resolution"))
	content_tab.status_message_emitted.connect(func(msg: String) -> void: _set_status(msg))
	tabs.add_child(content_tab)


func _mount_assets_tab() -> void:
	assets_tab = _AssetsTabScript.new()
	assets_tab.browse_asset_file_requested.connect(func() -> void:
		_open_file_dialog(
			"pick_asset_file",
			FileDialog.FILE_MODE_OPEN_FILE,
			PackedStringArray([
				"*.png,*.webp,*.jpg,*.jpeg,*.svg,*.ogg,*.wav,*.mp3,*.ttf,*.otf,*.woff2,*.json,*.csv,*.po ; 允许的静态表现资源",
			]),
			FileDialog.ACCESS_RESOURCES
		)
	)
	assets_tab.asset_mapping_set_requested.connect(func(rid: String, src: String, sync_ov: bool) -> void:
		var chk := state.precheck_set_resource_file(rid, src)
		if not bool(chk["ok"]):
			_set_status(String(chk.get("message", "")))
			return
		request_recovery_conflict_resolution(state.project_path, "更新静态资源映射", func(_rebased: bool) -> Dictionary:
			var res := state.set_resource_file(rid, src, sync_ov)
			_set_status(String(res.get("message", "")))
			_refresh_project_header()
			_refresh_stale_banner()
			assets_tab.refresh_assets(state, runner.is_busy())
			return res
		)
	)
	assets_tab.asset_mapping_remove_requested.connect(func(rid: String, rm_ov: bool) -> void:
		var chk := state.precheck_remove_resource_file(rid)
		if not bool(chk["ok"]):
			_set_status(String(chk.get("message", "")))
			return
		request_recovery_conflict_resolution(state.project_path, "移除静态资源映射", func(_rebased: bool) -> Dictionary:
			var res := state.remove_resource_file(rid, rm_ov)
			_set_status(String(res.get("message", "")))
			_refresh_project_header()
			_refresh_stale_banner()
			assets_tab.refresh_assets(state, runner.is_busy())
			return res
		)
	)
	tabs.add_child(assets_tab)


func _build_tab_check_export() -> void:
	var box := VBoxContainer.new()
	box.name = "检查与导出"
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 6)
	tabs.add_child(box)

	var out_row := HBoxContainer.new()
	export_format_option = OptionButton.new()
	export_format_option.add_item("目录包")
	export_format_option.add_item("ZIP 包")
	export_format_option.select(1)
	export_output_edit = LineEdit.new()
	export_output_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	export_output_edit.placeholder_text = "选择导出目录或 .zip 路径"
	browse_export_btn = Button.new()
	browse_export_btn.text = "浏览"
	browse_export_btn.pressed.connect(func() -> void:
		if is_export_as_zip():
			_open_file_dialog("export_zip", FileDialog.FILE_MODE_SAVE_FILE, PackedStringArray(["*.zip ; 内容包 ZIP"]), FileDialog.ACCESS_FILESYSTEM)
		else:
			_open_file_dialog("export_dir", FileDialog.FILE_MODE_OPEN_DIR, PackedStringArray(), FileDialog.ACCESS_FILESYSTEM)
	)
	out_row.add_child(export_format_option)
	out_row.add_child(export_output_edit)
	out_row.add_child(browse_export_btn)
	box.add_child(out_row)

	var act_row := HBoxContainer.new()
	validate_btn = Button.new()
	validate_btn.text = "完整检查"
	validate_btn.pressed.connect(request_full_validate)
	export_btn = Button.new()
	export_btn.text = "导出内容包"
	export_btn.pressed.connect(request_export)
	abort_btn = Button.new()
	abort_btn.text = "中止导出"
	abort_btn.disabled = true
	abort_btn.pressed.connect(request_abort_job)
	reveal_output_btn = Button.new()
	reveal_output_btn.text = "打开输出位置"
	reveal_output_btn.disabled = true
	reveal_output_btn.pressed.connect(func() -> void:
		if not state.last_result_output_path.is_empty():
			_call_bridge("show_in_file_manager", [state.last_result_output_path])
	)
	act_row.add_child(validate_btn)
	act_row.add_child(export_btn)
	act_row.add_child(abort_btn)
	act_row.add_child(reveal_output_btn)
	box.add_child(act_row)

	stale_banner_label = Label.new()
	stale_banner_label.visible = false
	stale_banner_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stale_banner_label.add_theme_color_override("font_color", Color(1.0, 0.78, 0.35))
	box.add_child(stale_banner_label)

	status_label = Label.new()
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.text = "就绪。"
	box.add_child(status_label)

	diag_list = ItemList.new()
	diag_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	diag_list.custom_minimum_size = Vector2(0.0, 140.0)
	diag_list.item_selected.connect(func(idx: int) -> void:
		if idx >= 0 and idx < _displayed_diagnostics.size():
			var d := _displayed_diagnostics[idx]
			var hint := _QuickCheckScript.get_fix_hint(String(d.get("code", "")))
			diag_detail_label.text = "%s%s" % [String(d.get("message", "")), ("\n建议：" + hint) if not hint.is_empty() else ""]
			locate_diagnostic(d)
	)
	diag_list.item_activated.connect(func(idx: int) -> void:
		if idx >= 0 and idx < _displayed_diagnostics.size():
			locate_diagnostic(_displayed_diagnostics[idx])
	)
	box.add_child(diag_list)

	diag_detail_label = Label.new()
	diag_detail_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	diag_detail_label.text = "点击诊断项可跳转到对应房间节点或资源字段。"
	box.add_child(diag_detail_label)


func _build_dialogs() -> void:
	save_confirm_dialog = ConfirmationDialog.new()
	save_confirm_dialog.title = "确认保存关联场景与资源"
	save_confirm_dialog.ok_button_text = "保存并继续"
	save_confirm_dialog.cancel_button_text = "取消"
	var sc_scroll := ScrollContainer.new()
	sc_scroll.custom_minimum_size = Vector2(460.0, 200.0)
	save_confirm_text = Label.new()
	save_confirm_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	save_confirm_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc_scroll.add_child(save_confirm_text)
	save_confirm_dialog.add_child(sc_scroll)
	save_confirm_dialog.confirmed.connect(_on_save_confirmed)
	save_confirm_dialog.canceled.connect(_on_save_canceled)
	add_child(save_confirm_dialog)

	project_switch_confirm_dialog = ConfirmationDialog.new()
	project_switch_confirm_dialog.title = "当前内容包工程有未保存修改"
	project_switch_confirm_dialog.ok_button_text = "保存并继续"
	project_switch_confirm_dialog.cancel_button_text = "取消切换"
	project_switch_confirm_dialog.add_button("放弃修改并继续", false, "discard")
	var ps_scroll := ScrollContainer.new()
	ps_scroll.custom_minimum_size = Vector2(460.0, 170.0)
	project_switch_confirm_text = Label.new()
	project_switch_confirm_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	project_switch_confirm_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ps_scroll.add_child(project_switch_confirm_text)
	project_switch_confirm_dialog.add_child(ps_scroll)
	project_switch_confirm_dialog.confirmed.connect(_on_project_switch_save_confirmed)
	project_switch_confirm_dialog.custom_action.connect(_on_project_switch_custom_action)
	project_switch_confirm_dialog.canceled.connect(_on_project_switch_canceled)
	add_child(project_switch_confirm_dialog)

	recovery_confirm_dialog = ConfirmationDialog.new()
	recovery_confirm_dialog.title = "发现上次禁用插件时保留的恢复副本"
	recovery_confirm_dialog.ok_button_text = "恢复并保存"
	recovery_confirm_dialog.cancel_button_text = "稍后处理"
	_recovery_discard_btn = recovery_confirm_dialog.add_button("放弃恢复副本", false, "discard_recovery")
	var rec_scroll := ScrollContainer.new()
	rec_scroll.custom_minimum_size = Vector2(460.0, 170.0)
	recovery_confirm_text = Label.new()
	recovery_confirm_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	recovery_confirm_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rec_scroll.add_child(recovery_confirm_text)
	recovery_confirm_dialog.add_child(rec_scroll)
	recovery_confirm_dialog.confirmed.connect(_on_recovery_confirmed)
	recovery_confirm_dialog.custom_action.connect(_on_recovery_custom_action)
	recovery_confirm_dialog.canceled.connect(_on_recovery_canceled)
	add_child(recovery_confirm_dialog)

	no_snapshot_confirm_dialog = ConfirmationDialog.new()
	no_snapshot_confirm_dialog.title = "未导入目标游戏能力快照"
	no_snapshot_confirm_dialog.dialog_text = "当前尚未导入目标游戏的能力快照（capability_snapshot.json）。\n离线阶段无法提前核验开放门锚点、自定义动作或覆写白名单，最终由目标游戏启动时权威裁决。\n是否仍要继续导出？"
	no_snapshot_confirm_dialog.ok_button_text = "仍要导出"
	no_snapshot_confirm_dialog.cancel_button_text = "取消"
	no_snapshot_confirm_dialog.confirmed.connect(_on_no_snapshot_confirmed)
	no_snapshot_confirm_dialog.canceled.connect(_on_no_snapshot_canceled)
	add_child(no_snapshot_confirm_dialog)

	new_project_dialog = ConfirmationDialog.new()
	new_project_dialog.title = "新建玩家内容包工程"
	var np_grid := GridContainer.new()
	np_grid.columns = 2
	var kind_lbl := Label.new()
	kind_lbl.text = "包类别:"
	new_proj_kind_option = OptionButton.new()
	new_proj_kind_option.add_item("数据包 (datapack · 房间/物品/对话/任务/遭遇)")
	new_proj_kind_option.set_item_metadata(0, "datapack")
	new_proj_kind_option.add_item("资源包 (resourcepack · 贴图/音频/字体/翻译)")
	new_proj_kind_option.set_item_metadata(1, "resourcepack")
	new_proj_kind_option.select(0)
	np_grid.add_child(kind_lbl)
	np_grid.add_child(new_proj_kind_option)
	new_proj_id_edit = _add_form_line(np_grid, "包 ID:")
	new_proj_id_edit.text = "my_pack"
	new_proj_name_edit = _add_form_line(np_grid, "显示名称:")
	new_proj_name_edit.text = "我的扩展包"
	new_proj_path_edit = _add_form_line(np_grid, "保存路径:")
	new_proj_path_edit.text = "res://packs/%s/pack.tres" % "my_pack"
	new_project_dialog.add_child(np_grid)
	new_project_dialog.confirmed.connect(func() -> void:
		new_project_dialog.hide()
		var pkind := String(new_proj_kind_option.get_item_metadata(new_proj_kind_option.selected))
		create_project_from_inputs(new_proj_path_edit.text, new_proj_id_edit.text, new_proj_name_edit.text, pkind)
	)
	add_child(new_project_dialog)

	new_room_dialog = ConfirmationDialog.new()
	new_room_dialog.title = "新建标准玩家房间"
	var nr_grid := GridContainer.new()
	nr_grid.columns = 2
	new_room_id_edit = _add_form_line(nr_grid, "房间 ID:")
	new_room_name_edit = _add_form_line(nr_grid, "显示名称:")
	new_room_path_edit = _add_form_line(nr_grid, "场景路径:")
	new_room_dialog.add_child(nr_grid)
	new_room_dialog.confirmed.connect(func() -> void:
		create_and_register_room(new_room_id_edit.text, new_room_name_edit.text, new_room_path_edit.text)
	)
	add_child(new_room_dialog)

	new_content_dialog = ConfirmationDialog.new()
	new_content_dialog.title = "新建 5B 内容模板资源"
	var nc_grid := GridContainer.new()
	nc_grid.columns = 2
	new_content_id_edit = _add_form_line(nc_grid, "内容 ID:")
	new_content_name_edit = _add_form_line(nc_grid, "显示名称:")
	new_content_path_edit = _add_form_line(nc_grid, "保存路径:")
	new_content_dialog.add_child(nc_grid)
	new_content_dialog.confirmed.connect(func() -> void:
		create_and_register_content_resource(
			_new_content_category,
			new_content_id_edit.text,
			new_content_name_edit.text,
			new_content_path_edit.text
		)
	)
	add_child(new_content_dialog)

	_file_dialog = FileDialog.new()
	_file_dialog.file_selected.connect(_on_file_dialog_selected)
	_file_dialog.dir_selected.connect(_on_file_dialog_selected)
	add_child(_file_dialog)


func _on_new_project_pressed() -> void:
	# R1 Blocking #1: 默认生成在独立包目录 res://packs/<id>/pack.tres 下，避免落在工程根目录 res:// 导致与第一方/其他包同目录
	var base := "my_pack"
	var candidate := "res://packs/%s/pack.tres" % base
	var seq := 2
	while FileAccess.file_exists(ProjectSettings.globalize_path(candidate)):
		candidate = "res://packs/%s_%d/pack.tres" % [base, seq]
		seq += 1
	new_proj_path_edit.text = candidate
	if is_inside_tree():
		new_project_dialog.popup_centered(Vector2i(460, 220))


func _on_new_room_pressed() -> void:
	var suggested := state.suggest_unique_room_id("room")
	var local_part := suggested.get_slice(":", 1)
	new_room_id_edit.text = suggested
	new_room_name_edit.text = "玩家房间"
	new_room_path_edit.text = "res://rooms/%s.tscn" % local_part
	if is_inside_tree():
		new_room_dialog.popup_centered(Vector2i(420, 180))


func _on_new_content_resource_pressed(category: String) -> void:
	_new_content_category = category
	var suggested_id := state.suggest_unique_content_id(category)
	var local_part := suggested_id.get_slice(":", 1)
	var base_dir := state.project_path.get_base_dir() if state.has_project() else "res://"
	new_content_dialog.title = "新建 %s 模板资源" % category
	new_content_id_edit.text = suggested_id
	new_content_name_edit.text = local_part.replace("_", " ").capitalize()
	new_content_path_edit.text = base_dir.path_join("content/%s/%s.tres" % [category, local_part])
	if is_inside_tree():
		new_content_dialog.popup_centered(Vector2i(450, 190))


func _open_file_dialog(purpose: String, mode: FileDialog.FileMode, filters: PackedStringArray, access: FileDialog.Access = FileDialog.ACCESS_RESOURCES) -> void:
	_file_dialog_purpose = purpose
	_file_dialog.access = access
	_file_dialog.file_mode = mode
	_file_dialog.filters = filters
	if is_inside_tree():
		_file_dialog.popup_centered_ratio(0.55)


func _on_file_dialog_selected(path: String) -> void:
	match _file_dialog_purpose:
		"open_project":
			open_project_file(path)
		"open_snapshot":
			load_snapshot_file(path)
		"pick_asset_file":
			assets_tab.set_selected_source_file(path)
		"attach_bundle":
			attach_existing_content_bundle(path)
		"attach_content_resource":
			register_existing_content_resource(_file_dialog_category, path)
		"export_zip", "export_dir":
			export_output_edit.text = path
			_notify_layout_dirty()


static func _add_form_line(grid: GridContainer, label_text: String) -> LineEdit:
	var l := Label.new()
	l.text = label_text
	var e := LineEdit.new()
	e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(l)
	grid.add_child(e)
	return e
