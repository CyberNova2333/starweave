# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
@tool
extends EditorInspectorPlugin
## 轻量原生 EditorInspectorPlugin（Step 5D 批 3B · ADR-0017）：
## - 仅面向当前已打开内容包资源图内的 ActionCallResource 挂载参数辅助控件（不注册全局 class_name）；
## - 严格按 state.is_resource_in_project_graph() 判定归属：无关第一方资源、其他工程资源绝不命中、绝不受当前包快照干扰；
## - 在 _parse_end() 底部追加辅助面板，完整保留 Godot 原生检查器全部原始属性，不隐藏、不拦截。

const _ActionParamsScript := preload("./workbench_action_params.gd")

var _panel: Object = null
var _mounted_helpers: Array[WeakRef] = []


func setup(panel_ref: Object) -> void:
	_panel = panel_ref


func teardown() -> void:
	_panel = null
	for w in _mounted_helpers:
		var h: Variant = w.get_ref()
		if h is Control and is_instance_valid(h):
			(h as Control).queue_free()
	_mounted_helpers.clear()


## 刷新当前检查器中全部仍存活的 ActionCallParamHelper（覆盖顶层与内联展开于任务/对话/遭遇中的实例）。
func refresh_mounted_helpers() -> int:
	var alive: Array[WeakRef] = []
	var refreshed := 0
	for w in _mounted_helpers:
		var h: Variant = w.get_ref()
		if h is Control and is_instance_valid(h):
			alive.append(w)
			h.call("refresh_from_target")
			refreshed += 1
	_mounted_helpers = alive
	return refreshed


static func can_handle_action(panel_ref: Object, object: Object) -> bool:
	if object == null or not is_instance_valid(object) or not (object is ActionCallResource):
		return false
	if panel_ref == null or not is_instance_valid(panel_ref):
		return false
	return bool(panel_ref.call("is_action_resource_in_active_pack", object as Resource))


func _can_handle(object: Object) -> bool:
	return can_handle_action(_panel, object)


func _parse_end(object: Object) -> void:
	if object == null or not is_instance_valid(object) or not (object is ActionCallResource):
		return
	if _panel == null or not is_instance_valid(_panel):
		return
	var helper: Control = _ActionParamsScript.new() as Control
	var st: Object = _panel.get("state") as Object
	var ur: Variant = _panel.call("get_editor_undo_redo_public")
	helper.call("set_recovery_conflict_resolver", Callable(_panel, &"request_recovery_conflict_resolution"))
	helper.call("bind_target", object as Resource, st, ur)
	helper.connect("action_applied", func(act_res: Resource, msg: String) -> void:
		if _panel != null and is_instance_valid(_panel):
			_panel.call("on_workbench_action_applied", act_res, msg)
	)
	var alive: Array[WeakRef] = []
	for w in _mounted_helpers:
		var existing: Variant = w.get_ref()
		if existing is Control and is_instance_valid(existing):
			alive.append(w)
	alive.append(weakref(helper))
	_mounted_helpers = alive
	add_custom_control(helper)
