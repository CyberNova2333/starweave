# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
@tool
extends VBoxContainer
## ActionCallResource 参数与物品快捷辅助编辑器（Step 5D 批 3B · ADR-0017）：
## - 同时供原生 EditorInspectorPlugin（嵌入 Quest / Dialogue / Encounter 检查器底部）与 Dock 页签复用；
## - 完整落实纠偏二：
##   1) 按单动作 Schema 判定可用性（旧版部分快照只要给目标动作提供了 Schema 仍可正常辅助）；
##   2) 明确区分：可用 Schema / 有效无参动作 / 允许但缺 Schema / 未开放 / 无快照 / 错误快照；
##   3) 可选参数以显式「启用」复选框区分「省略未填」与「显式设为 false / 0 / ""」；
##   4) 标量辅助（bool/int/float/string）与复杂参数（dict/array/any_json）和平共存，应用时完整保留复杂参数值；
##   5) 切换动作时显式提示不适用旧键并提供勾选清理开关，应用与撤销/重做通过复合 EditorUndoRedoManager 原子恢复；
##   6) 绝不悄悄改写内置 ActionCallResource.Kind；ADD_ITEM/REMOVE_ITEM 提供物品 ID 快捷选择。

signal action_applied(action_res: Resource, message: String)

const _BUILTIN_NAMES := ["set_flag", "clear_flag", "add_item", "remove_item", "set_room_value"]

var title_label: Label
var mode_info_label: Label
var switch_to_custom_btn: Button

# 内置 ADD_ITEM / REMOVE_ITEM 快捷选物品区域
var builtin_item_box: VBoxContainer
var builtin_item_option: OptionButton
var builtin_item_custom_edit: LineEdit
var apply_builtin_item_btn: Button

# CUSTOM 自定义动作参数表单区域
var custom_box: VBoxContainer
var action_name_option: OptionButton
var action_name_custom_edit: LineEdit
var assist_banner_label: Label
var stale_keys_label: Label
var clean_stale_keys_check: CheckBox
var params_container: VBoxContainer
var apply_custom_btn: Button
var reload_from_res_btn: Button

var _target_action: Resource = null
var _state: Object = null
var _undo_redo: Variant = null
var _conflict_resolver: Callable = Callable()
var _syncing: bool = false
var _initial_action_name: String = ""
var _current_info: Dictionary = {}
## pname -> { "type": String, "required": bool, "enable_check": CheckBox, "editor": Control }
var _field_widgets: Dictionary = {}
var _detected_stale_keys: Array[String] = []


func _init() -> void:
	name = "ActionCallParamHelper"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_build_ui()


func _build_ui() -> void:
	add_theme_constant_override("separation", 5)

	title_label = Label.new()
	title_label.text = "内容包动作调用辅助（保留上方原生检查器完整可编辑）"
	title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title_label.add_theme_color_override("font_color", Color(0.75, 0.9, 1.0))
	add_child(title_label)

	mode_info_label = Label.new()
	mode_info_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(mode_info_label)

	switch_to_custom_btn = Button.new()
	switch_to_custom_btn.text = "切换为自定义动作 (CUSTOM)"
	switch_to_custom_btn.visible = false
	switch_to_custom_btn.pressed.connect(switch_target_to_custom_kind)
	add_child(switch_to_custom_btn)

	# 内置物品动作辅助
	builtin_item_box = VBoxContainer.new()
	builtin_item_box.visible = false
	builtin_item_box.add_theme_constant_override("separation", 4)
	var bi_lbl := Label.new()
	bi_lbl.text = "快捷选择物品 ID（保留原内置 Kind 与数量）："
	builtin_item_box.add_child(bi_lbl)
	builtin_item_option = OptionButton.new()
	builtin_item_option.item_selected.connect(func(_idx: int) -> void:
		if builtin_item_option.selected >= 0:
			builtin_item_custom_edit.visible = (String(builtin_item_option.get_item_metadata(builtin_item_option.selected)) == "__CUSTOM__")
	)
	builtin_item_custom_edit = LineEdit.new()
	builtin_item_custom_edit.placeholder_text = "手工输入物品 ID（namespace:local_id）"
	builtin_item_custom_edit.visible = false
	apply_builtin_item_btn = Button.new()
	apply_builtin_item_btn.text = "应用物品 ID 到动作"
	apply_builtin_item_btn.pressed.connect(apply_builtin_item_id)
	builtin_item_box.add_child(builtin_item_option)
	builtin_item_box.add_child(builtin_item_custom_edit)
	builtin_item_box.add_child(apply_builtin_item_btn)
	add_child(builtin_item_box)

	# 自定义动作参数表单
	custom_box = VBoxContainer.new()
	custom_box.visible = false
	custom_box.add_theme_constant_override("separation", 5)

	var act_row := HBoxContainer.new()
	var act_lbl := Label.new()
	act_lbl.text = "自定义动作:"
	action_name_option = OptionButton.new()
	action_name_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	action_name_option.item_selected.connect(_on_action_option_selected)
	act_row.add_child(act_lbl)
	act_row.add_child(action_name_option)
	custom_box.add_child(act_row)

	action_name_custom_edit = LineEdit.new()
	action_name_custom_edit.placeholder_text = "手工输入自定义动作名（如 sandbox_heal_party）"
	action_name_custom_edit.visible = false
	action_name_custom_edit.text_changed.connect(func(_t: String) -> void:
		if not _syncing:
			_rebuild_param_fields_for_name(read_selected_action_name())
	)
	custom_box.add_child(action_name_custom_edit)

	assist_banner_label = Label.new()
	assist_banner_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	custom_box.add_child(assist_banner_label)

	stale_keys_label = Label.new()
	stale_keys_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stale_keys_label.visible = false
	stale_keys_label.add_theme_color_override("font_color", Color(1.0, 0.78, 0.35))
	custom_box.add_child(stale_keys_label)

	clean_stale_keys_check = CheckBox.new()
	clean_stale_keys_check.text = "应用时清理不属于当前动作 Schema 的旧参数键"
	clean_stale_keys_check.button_pressed = true
	clean_stale_keys_check.visible = false
	custom_box.add_child(clean_stale_keys_check)

	params_container = VBoxContainer.new()
	params_container.add_theme_constant_override("separation", 4)
	custom_box.add_child(params_container)

	var btn_row := HBoxContainer.new()
	apply_custom_btn = Button.new()
	apply_custom_btn.text = "应用动作与参数"
	apply_custom_btn.pressed.connect(apply_custom_action_changes)
	reload_from_res_btn = Button.new()
	reload_from_res_btn.text = "从资源刷新"
	reload_from_res_btn.pressed.connect(refresh_from_target)
	btn_row.add_child(apply_custom_btn)
	btn_row.add_child(reload_from_res_btn)
	custom_box.add_child(btn_row)

	add_child(custom_box)


func bind_target(action_res: Resource, state_obj: Object, undo_redo: Variant = null) -> void:
	if _state != state_obj:
		if is_instance_valid(_state) and _state.is_connected("workbench_history_applied", _on_history_applied):
			_state.disconnect("workbench_history_applied", _on_history_applied)
		if state_obj != null:
			state_obj.connect("workbench_history_applied", _on_history_applied)
	_target_action = action_res
	_state = state_obj
	_undo_redo = undo_redo
	refresh_from_target()


## 注入由工作台面板提供的单文件恢复冲突确认入口（Dock 与 Inspector 助手共用同一套恢复对话框）。
func set_recovery_conflict_resolver(resolver: Callable) -> void:
	_conflict_resolver = resolver


## Inspector 与工作台各有一个表单，原生历史只刷新仍显示该动作的表单。
func _on_history_applied(target: Resource) -> void:
	if target != null and target == _target_action:
		refresh_from_target()


func get_target_action() -> Resource:
	return _target_action


func get_last_assist_info() -> Dictionary:
	return _current_info


func get_field_widget_map() -> Dictionary:
	return _field_widgets


func read_selected_action_name() -> String:
	if action_name_option.selected < 0:
		return action_name_custom_edit.text.strip_edges()
	var meta := String(action_name_option.get_item_metadata(action_name_option.selected))
	return action_name_custom_edit.text.strip_edges() if meta == "__CUSTOM__" else meta


func refresh_from_target() -> void:
	_syncing = true
	if _target_action == null or not is_instance_valid(_target_action) or not (_target_action is ActionCallResource):
		mode_info_label.text = "在检查器选中当前包内的 ActionCallResource 后，可在此辅助编辑开放自定义动作参数或快捷选择物品。"
		switch_to_custom_btn.visible = false
		builtin_item_box.visible = false
		custom_box.visible = false
		_syncing = false
		return

	var kind_val := int(_target_action.get("kind"))
	if kind_val != int(ActionCallResource.Kind.CUSTOM):
		var kind_name := _kind_label(kind_val)
		mode_info_label.text = "当前为内置动作类型：%s（请直接在上方原生检查器编辑其强类型字段，本助手绝不会隐式将其改为 CUSTOM）。" % kind_name
		switch_to_custom_btn.visible = true
		custom_box.visible = false
		var is_item_kind := (kind_val == int(ActionCallResource.Kind.ADD_ITEM) or kind_val == int(ActionCallResource.Kind.REMOVE_ITEM))
		builtin_item_box.visible = is_item_kind
		if is_item_kind:
			_rebuild_builtin_item_options()
		_syncing = false
		return

	mode_info_label.text = "当前为自定义动作（CUSTOM）：可直接选择快照开放动作并按 Schema 填写参数。"
	switch_to_custom_btn.visible = false
	builtin_item_box.visible = false
	custom_box.visible = true
	_rebuild_action_name_options()
	var cur_name := String(_target_action.get("custom_action_name")).strip_edges()
	_initial_action_name = cur_name
	_select_action_option(cur_name)
	_rebuild_param_fields_for_name(cur_name)
	_syncing = false


## 实时核验目标 ActionCallResource 是否仍隶属于当前活动包工程且快照未处于错误阻断态（R1 Blocking #2）。
func _verify_target_scope_and_snapshot(check_snapshot_error: bool = false) -> Dictionary:
	if _target_action == null or not is_instance_valid(_target_action):
		return {"ok": false, "code": "NO_TARGET", "message": "未绑定动作资源。"}
	if _state == null:
		return {"ok": false, "code": "NO_STATE", "message": "未连接工作台状态。"}
	if not bool(_state.call("has_project")):
		return {"ok": false, "code": "NO_PROJECT", "message": "工作台当前未打开内容包工程，已阻止应用以避免越界修改。"}
	var live_root: Node = _state.call("_resolve_edited_root") as Node
	if not bool(_state.call("is_resource_in_project_graph", _target_action, live_root)):
		refresh_from_target()
		return {
			"ok": false,
			"code": "OUT_OF_ACTIVE_PACK",
			"message": "该 ActionCallResource 已不属于当前打开的内容包工程（可能已切换工程或已从内容束移除），已拒绝应用并保护其他工程资源。",
		}
	if check_snapshot_error and bool(_state.call("is_snapshot_blocking_export")):
		refresh_from_target()
		return {
			"ok": false,
			"code": "SNAPSHOT_ERROR",
			"message": "当前能力快照处于错误状态，已阻断自定义动作参数应用；请修复或清除快照后重试。",
		}
	return {"ok": true}


## 核查目标动作所在宿主外部文件是否存在待处理的恢复副本：
## - 无冲突时同步执行 continue_cb(false) 并返回结果；
## - 存在冲突时通过工作台恢复冲突对话框请用户显式选择「恢复此前修改并继续 / 放弃此前修改并继续 / 取消本次操作」；
## - 无冲突对话框（独立无头调用）时 Fail-Closed 拒绝，绝不静默覆盖待处理副本。
func _guard_target_recovery_conflict(action_label: String, continue_cb: Callable) -> Dictionary:
	if _state == null or _target_action == null or not is_instance_valid(_target_action):
		return continue_cb.call(false) as Dictionary
	var pending_info: Variant = _state.call("get_pending_recovery_info")
	if not (pending_info is Dictionary) or (pending_info as Dictionary).is_empty():
		return continue_cb.call(false) as Dictionary
	var live_root: Node = _state.call("_resolve_edited_root") as Node
	var owner_path := String(_state.call("resolve_resource_owning_external_path", _target_action, live_root))
	if owner_path.is_empty() or not bool(_state.call("has_pending_recovery_for_path", owner_path)):
		return continue_cb.call(false) as Dictionary
	if not _conflict_resolver.is_valid():
		var msg := "目标文件 %s 存在尚未处理的恢复副本，请先在工作台决定恢复或放弃后再继续%s。" % [owner_path, action_label]
		assist_banner_label.add_theme_color_override("font_color", Color(1.0, 0.78, 0.35))
		assist_banner_label.text = msg
		mode_info_label.text = msg
		return {"ok": false, "code": "RECOVERY_CONFLICT", "conflict_path": owner_path, "message": msg}
	var helper_ref := weakref(self)
	var wrapped_continue := func(rebased: bool) -> Dictionary:
		var live_h: Variant = helper_ref.get_ref()
		if live_h == null or not is_instance_valid(live_h):
			return {"ok": false, "code": "HELPER_DISPOSED", "message": "动作参数编辑界面已关闭，未重复执行后续修改。"}
		return continue_cb.call(rebased) as Dictionary
	var wrapped_abort := func(_reason: String) -> void:
		var live_h: Variant = helper_ref.get_ref()
		if live_h != null and is_instance_valid(live_h):
			live_h.call("refresh_from_target")
	return _conflict_resolver.call(owner_path, action_label, wrapped_continue, wrapped_abort) as Dictionary


func switch_target_to_custom_kind() -> Dictionary:
	var chk := _verify_target_scope_and_snapshot(false)
	if not bool(chk["ok"]):
		mode_info_label.text = String(chk["message"])
		return chk
	var old_kind: int = int(_target_action.get("kind"))
	var new_kind: int = int(ActionCallResource.Kind.CUSTOM)
	if old_kind == new_kind:
		return {"ok": true, "changed": false}
	return _guard_target_recovery_conflict("切换动作类型为 CUSTOM", func(_after_restore: bool) -> Dictionary:
		var rechk := _verify_target_scope_and_snapshot(false)
		if not bool(rechk["ok"]):
			mode_info_label.text = String(rechk["message"])
			return rechk
		if int(_target_action.get("kind")) == new_kind:
			refresh_from_target()
			return {"ok": true, "changed": false}
		_state.call("commit_workbench_edit", _undo_redo, _target_action, {&"kind": new_kind}, "切换动作类型为 CUSTOM")
		refresh_from_target()
		var msg := "已将 ActionCallResource.kind 切换为 CUSTOM（支持 Ctrl+Z 撤销）。"
		action_applied.emit(_target_action, msg)
		return {"ok": true, "changed": true, "message": msg}
	)


func apply_builtin_item_id() -> Dictionary:
	var chk := _verify_target_scope_and_snapshot(false)
	if not bool(chk["ok"]):
		mode_info_label.text = String(chk["message"])
		return chk
	var kind_val := int(_target_action.get("kind"))
	if kind_val != int(ActionCallResource.Kind.ADD_ITEM) and kind_val != int(ActionCallResource.Kind.REMOVE_ITEM):
		return {"ok": false, "message": "仅 ADD_ITEM / REMOVE_ITEM 支持快捷应用 item_id。"}
	var meta := String(builtin_item_option.get_item_metadata(builtin_item_option.selected)) if builtin_item_option.selected >= 0 else "__CUSTOM__"
	var next_id := builtin_item_custom_edit.text.strip_edges() if meta == "__CUSTOM__" else meta
	if next_id.is_empty():
		return {"ok": false, "message": "物品 ID 不能为空。"}
	return _guard_target_recovery_conflict("关联动作物品 ID", func(_after_restore: bool) -> Dictionary:
		var rechk := _verify_target_scope_and_snapshot(false)
		if not bool(rechk["ok"]):
			mode_info_label.text = String(rechk["message"])
			return rechk
		var cur_k := int(_target_action.get("kind"))
		if cur_k != int(ActionCallResource.Kind.ADD_ITEM) and cur_k != int(ActionCallResource.Kind.REMOVE_ITEM):
			refresh_from_target()
			return {"ok": false, "message": "恢复后该动作已不再是内置物品动作，已刷新表单且未覆写。"}
		_state.call("commit_workbench_edit", _undo_redo, _target_action, {&"item_id": next_id}, "关联动作物品 ID")
		refresh_from_target()
		var msg := "已为内置物品动作设置 item_id = %s（保留原 Kind 与数量）。" % next_id
		action_applied.emit(_target_action, msg)
		return {"ok": true, "item_id": next_id, "message": msg}
	)


## 将表单中的 custom_action_name 与标量参数原子写入 ActionCallResource：
## - 应用前实时复核目标仍隶属于当前活动包、快照未处于错误态，并检测宿主文件是否存在待处理恢复副本；
## - 完整保留复杂参数（dict/array/any_json）的既有值；
## - 可选参数仅在显式勾选启用时写入（确保省略与 false/0/"" 严格区分）；
## - 仅在勾选「清理不适用旧键」且当前动作有 Schema 时移除陈旧键；
## - 若用户选择先恢复待处理副本再继续，仅叠加本次在表单中实际改动过的字段，保留副本中已恢复的其他字段；
## - 将动作名与整组参数作为一次原生编辑提交。
func apply_custom_action_changes() -> Dictionary:
	var chk := _verify_target_scope_and_snapshot(true)
	if not bool(chk["ok"]):
		assist_banner_label.text = String(chk["message"])
		return chk
	var target_name := read_selected_action_name()
	if target_name.is_empty():
		return {"ok": false, "message": "自定义动作名不能为空。"}

	# 实时从当前 state 重新核对动作 Schema，防止挂载后快照被重载/替换导致陈旧判定
	var live_info: Dictionary = _state.call("get_action_param_assist_info", target_name) as Dictionary
	if String(live_info.get("status", "")) == "snapshot_error":
		refresh_from_target()
		return {"ok": false, "code": "SNAPSHOT_ERROR", "message": String(live_info.get("message", "快照错误"))}

	var old_kind := int(_target_action.get("kind"))
	if old_kind != int(ActionCallResource.Kind.CUSTOM):
		refresh_from_target()
		return {
			"ok": false,
			"code": "KIND_CHANGED_TO_BUILTIN",
			"message": "该动作已在检查器切换为内置类型，已中止自定义参数写入并刷新助手界面以保护内置配置。",
		}
	var raw_old_params: Variant = _target_action.get("custom_params")
	var old_params: Dictionary = (raw_old_params as Dictionary).duplicate(true) if raw_old_params is Dictionary else {}
	var next_params: Dictionary = old_params.duplicate(true)
	var edited_ops: Dictionary = {}

	var has_schema := bool(live_info.get("has_schema", false))
	var live_schema: Dictionary = live_info.get("schema", {}) as Dictionary
	var clean_stale := clean_stale_keys_check.visible and clean_stale_keys_check.button_pressed
	var action_name_changed := (target_name != _initial_action_name)
	var pre_action_name := _initial_action_name

	if has_schema:
		if clean_stale:
			for k_old in old_params.keys():
				var ks := String(k_old)
				if not live_schema.has(ks):
					next_params.erase(ks)
		for pname in _field_widgets:
			if not live_schema.has(pname):
				continue
			var w := _field_widgets[pname] as Dictionary
			var t := String(w["type"])
			if String((live_schema[pname] as Dictionary).get("type", "")) != t:
				continue
			var req := bool(w["required"])
			var en_cb := w.get("enable_check") as CheckBox
			var opt_toggled := (en_cb != null) and (bool(w.get("optional_toggled", false)) or (en_cb.button_pressed != bool(w.get("initial_enabled", false))))
			if not req and en_cb != null and not en_cb.button_pressed:
				if opt_toggled or bool(w.get("initial_enabled", false)):
					next_params.erase(pname)
				if opt_toggled:
					edited_ops[pname] = {"action": "erase", "type": t, "explicit": true}
				continue
			var ed := w["editor"] as Control
			var had_initial := bool(w.get("had_initial", false))
			var user_edited := bool(w.get("user_edited", false))
			match t:
				"bool":
					var bval := (ed as CheckBox).button_pressed
					var b_changed := opt_toggled or user_edited or bval != bool(w.get("initial_bool", false))
					if had_initial and not b_changed and old_params.has(pname):
						next_params[pname] = old_params[pname]
					else:
						next_params[pname] = bval
						if b_changed or not had_initial:
							edited_ops[pname] = {"action": "set", "type": t, "value": bval, "explicit": b_changed}
				"int":
					var le_i := ed as LineEdit
					var raw_text := le_i.text.strip_edges()
					var text_changed_from_init := (raw_text != String(w.get("initial_text", "")))
					var i_changed := opt_toggled or user_edited or text_changed_from_init
					if had_initial and not i_changed and old_params.has(pname):
						next_params[pname] = old_params[pname]
					else:
						var parsed_int := parse_safe_json_int(raw_text)
						if not bool(parsed_int["ok"]):
							var err_msg := "参数 '%s' 不是合法的安全 JSON 整数（%s）。" % [pname, String(parsed_int["message"])]
							assist_banner_label.add_theme_color_override("font_color", Color(1.0, 0.48, 0.48))
							assist_banner_label.text = err_msg
							return {"ok": false, "code": "INVALID_INT_PARAM", "field": pname, "message": err_msg}
						var iv := int(parsed_int["value"])
						next_params[pname] = iv
						edited_ops[pname] = {"action": "set", "type": t, "value": iv, "explicit": i_changed}
				"float":
					var sb_fl := ed as SpinBox
					# SpinBox 入树后才格式化显示文本。只有实际编辑过的值才重新解析，
					# 否则显示精度和 JSON 规范化都会改变原数值，甚至把整数改为浮点数。
					var input := sb_fl.get_line_edit()
					# text_changed 可能延至下一帧。直接点应用时与进入编辑态的文本对比。
					var pending := input.is_editing() and input.text != String(w.get("edit_start", input.text))
					var f_changed: bool = opt_toggled or pending or user_edited or sb_fl.value != float(w.get("initial_float", 0.0))
					if had_initial and not f_changed:
						continue
					if pending or bool(w.get("text_dirty", false)):
						sb_fl.apply()
					var canon_fl := LocationRecord.canonicalize_json_float(float(sb_fl.value))
					if not bool(canon_fl.get("ok", false)):
						var fl_err := "参数 '%s' 必须为有限浮点数（禁止 NaN / Inf）。" % pname
						assist_banner_label.add_theme_color_override("font_color", Color(1.0, 0.48, 0.48))
						assist_banner_label.text = fl_err
						return {"ok": false, "code": "INVALID_FLOAT_PARAM", "field": pname, "message": fl_err}
					var fv := float(canon_fl["value"])
					next_params[pname] = fv
					edited_ops[pname] = {"action": "set", "type": t, "value": fv, "explicit": f_changed}
				"string":
					var sval := (ed as LineEdit).text
					var s_changed := opt_toggled or user_edited or sval != String(w.get("initial_text", ""))
					if had_initial and not s_changed and old_params.has(pname):
						next_params[pname] = old_params[pname]
					else:
						next_params[pname] = sval
						if s_changed or not had_initial:
							edited_ops[pname] = {"action": "set", "type": t, "value": sval, "explicit": s_changed}

	var parsed_full := next_params.duplicate(true)
	return _guard_target_recovery_conflict("应用自定义动作参数", func(rebased: bool) -> Dictionary:
		var rechk := _verify_target_scope_and_snapshot(true)
		if not bool(rechk["ok"]):
			assist_banner_label.text = String(rechk["message"])
			return rechk
		if int(_target_action.get("kind")) != int(ActionCallResource.Kind.CUSTOM):
			refresh_from_target()
			return {
				"ok": false,
				"code": "KIND_CHANGED_TO_BUILTIN",
				"message": "恢复或放弃副本后该动作已为内置类型，已中止自定义参数写入并刷新助手界面。",
			}
		var commit_name := target_name
		var commit_params := parsed_full.duplicate(true)
		if rebased:
			var restored_name := String(_target_action.get("custom_action_name")).strip_edges()
			var raw_restored_params: Variant = _target_action.get("custom_params")
			var restored_params: Dictionary = (raw_restored_params as Dictionary).duplicate(true) if raw_restored_params is Dictionary else {}
			commit_name = target_name if action_name_changed else (restored_name if not restored_name.is_empty() else target_name)
			var commit_info: Dictionary = _state.call("get_action_param_assist_info", commit_name) as Dictionary
			var commit_has_schema := bool(commit_info.get("has_schema", false))
			var commit_schema: Dictionary = commit_info.get("schema", {}) as Dictionary
			commit_params = restored_params
			if not action_name_changed and not restored_name.is_empty() and restored_name != pre_action_name:
				# 恢复副本已切换动作名：仅叠加仍匹配恢复后动作 Schema 且由用户显式改动的字段，其余完整保留恢复值
				for ep_k in edited_ops:
					var op := edited_ops[ep_k] as Dictionary
					if not bool(op.get("explicit", false)):
						continue
					if commit_has_schema:
						if not commit_schema.has(ep_k) or String((commit_schema[ep_k] as Dictionary).get("type", "")) != String(op["type"]):
							continue
					if String(op["action"]) == "erase":
						commit_params.erase(ep_k)
					else:
						commit_params[ep_k] = op["value"]
			else:
				if commit_has_schema and clean_stale:
					for rk in commit_params.keys():
						var rks := String(rk)
						if not commit_schema.has(rks):
							commit_params.erase(rks)
				for ep_k in edited_ops:
					var op := edited_ops[ep_k] as Dictionary
					if not bool(op.get("explicit", false)) and commit_params.has(ep_k):
						continue
					if String(op["action"]) == "erase":
						commit_params.erase(ep_k)
					else:
						commit_params[ep_k] = op["value"]
		_state.call("commit_workbench_edit", _undo_redo, _target_action, {
			&"custom_action_name": commit_name,
			&"custom_params": commit_params.duplicate(true),
		}, "更新自定义动作与参数")
		refresh_from_target()
		var msg := "已应用动作 '%s' 参数（%d 个键，支持原生撤销/重做）。" % [commit_name, commit_params.size()]
		action_applied.emit(_target_action, msg)
		return {"ok": true, "action_name": commit_name, "params": commit_params, "message": msg}
	)


func _on_action_option_selected(idx: int) -> void:
	if _syncing or idx < 0:
		return
	var meta := String(action_name_option.get_item_metadata(idx))
	action_name_custom_edit.visible = (meta == "__CUSTOM__")
	_rebuild_param_fields_for_name(read_selected_action_name())


func _rebuild_builtin_item_options() -> void:
	builtin_item_option.clear()
	var seen := {}
	if _state != null and bool(_state.call("has_project")):
		var cat: Dictionary = _state.call("collect_bundle_content_catalog")
		for row_raw in (cat.get("items", []) as Array):
			var row := row_raw as Dictionary
			var iid := String(row.get("id", "")).strip_edges()
			if iid.is_empty() or seen.has(iid):
				continue
			seen[iid] = true
			var dname := String(row.get("display_name", ""))
			builtin_item_option.add_item("%s%s [本包物品]" % [iid, (" · " + dname) if not dname.is_empty() else ""])
			builtin_item_option.set_item_metadata(builtin_item_option.item_count - 1, iid)
		var open_items: PackedStringArray = _state.call("get_open_writable_items")
		for oid in open_items:
			var os := String(oid)
			if os.is_empty() or seen.has(os):
				continue
			seen[os] = true
			builtin_item_option.add_item("%s [快照开放可写物品]" % os)
			builtin_item_option.set_item_metadata(builtin_item_option.item_count - 1, os)
	builtin_item_option.add_item("自定义手填物品 ID...")
	builtin_item_option.set_item_metadata(builtin_item_option.item_count - 1, "__CUSTOM__")

	var cur_item := String(_target_action.get("item_id")).strip_edges()
	for i in range(builtin_item_option.item_count):
		if String(builtin_item_option.get_item_metadata(i)) == cur_item:
			builtin_item_option.select(i)
			builtin_item_custom_edit.visible = false
			builtin_item_custom_edit.text = cur_item
			return
	builtin_item_option.select(builtin_item_option.item_count - 1)
	builtin_item_custom_edit.visible = true
	builtin_item_custom_edit.text = cur_item


func _rebuild_action_name_options() -> void:
	action_name_option.clear()
	if _state != null and bool(_state.call("has_usable_snapshot")):
		var overview: Dictionary = _state.call("get_snapshot_overview")
		var acts: Array = overview.get("allowed_actions", []) as Array
		for a_raw in acts:
			var a := a_raw as Dictionary
			if bool(a.get("is_builtin", false)):
				continue
			var an := String(a.get("name", ""))
			var st := String(a.get("status", ""))
			var tag := "[无参]" if bool(a.get("is_zero_arg", false)) else ("[可辅助]" if st == "schema_ready" else "[缺Schema]")
			action_name_option.add_item("%s %s" % [an, tag])
			action_name_option.set_item_metadata(action_name_option.item_count - 1, an)
	action_name_option.add_item("手动输入动作名...")
	action_name_option.set_item_metadata(action_name_option.item_count - 1, "__CUSTOM__")


func _select_action_option(action_name: String) -> void:
	for i in range(action_name_option.item_count):
		if String(action_name_option.get_item_metadata(i)) == action_name:
			action_name_option.select(i)
			action_name_custom_edit.visible = false
			action_name_custom_edit.text = action_name
			return
	action_name_option.select(action_name_option.item_count - 1)
	action_name_custom_edit.visible = true
	action_name_custom_edit.text = action_name


func _rebuild_param_fields_for_name(action_name: String) -> void:
	for ch in params_container.get_children():
		params_container.remove_child(ch)
		ch.free()
	_field_widgets.clear()
	_detected_stale_keys.clear()

	if _state != null:
		_current_info = _state.call("get_action_param_assist_info", action_name) as Dictionary
	else:
		_current_info = {"status": "no_snapshot", "has_schema": false, "schema": {}, "message": "未连接工作台状态。"}

	var st := String(_current_info.get("status", "no_snapshot"))
	assist_banner_label.text = String(_current_info.get("message", ""))
	if st == "schema_ready":
		assist_banner_label.add_theme_color_override("font_color", Color(0.55, 0.9, 0.6))
	elif st == "unauthorized" or st == "snapshot_error":
		assist_banner_label.add_theme_color_override("font_color", Color(1.0, 0.48, 0.48))
	else:
		assist_banner_label.add_theme_color_override("font_color", Color(0.95, 0.82, 0.45))

	var raw_params: Variant = _target_action.get("custom_params") if _target_action != null else {}
	var cur_params: Dictionary = (raw_params as Dictionary) if raw_params is Dictionary else {}
	var has_schema := bool(_current_info.get("has_schema", false))
	var schema: Dictionary = _current_info.get("schema", {}) as Dictionary

	if has_schema:
		for k in cur_params:
			var ks := String(k)
			if not schema.has(ks):
				_detected_stale_keys.append(ks)
		_detected_stale_keys.sort()

	if not _detected_stale_keys.is_empty():
		stale_keys_label.visible = true
		stale_keys_label.text = "⚠ 检测到不属于动作 '%s' Schema 的旧参数键：%s" % [action_name, ", ".join(_detected_stale_keys)]
		clean_stale_keys_check.visible = true
	else:
		stale_keys_label.visible = false
		clean_stale_keys_check.visible = false

	apply_custom_btn.disabled = (st == "snapshot_error" or action_name.strip_edges().is_empty())

	if not has_schema:
		return

	if bool(_current_info.get("is_zero_arg", false)):
		var zero_lbl := Label.new()
		zero_lbl.text = "（无参数动作：可直接点击「应用动作与参数」确认动作名并按需清理旧键）"
		zero_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		params_container.add_child(zero_lbl)
		return

	var pkeys := schema.keys()
	pkeys.sort()
	for pk in pkeys:
		var pname := String(pk)
		var spec := schema[pk] as Dictionary
		var ptype := String(spec.get("type", "string"))
		var req := bool(spec.get("required", true))
		var has_cur := cur_params.has(pname)
		var cur_v: Variant = cur_params.get(pname, null)

		if not (ptype in ["bool", "int", "float", "string"]):
			var cx_lbl := Label.new()
			cx_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			var present_txt := "当前已有值，应用时原样保留" if has_cur else "当前未填写"
			cx_lbl.text = "• %s (%s · %s)：复杂类型请在原生检查器 custom_params 编辑（%s）。" % [
				pname,
				ptype,
				"必填" if req else "可选",
				present_txt,
			]
			params_container.add_child(cx_lbl)
			continue

		var row := HBoxContainer.new()
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

		var en_cb: CheckBox = null
		if not req:
			en_cb = CheckBox.new()
			en_cb.text = "启用"
			en_cb.tooltip_text = "未勾选时省略该可选参数；勾选后即使值为 false / 0 / 空串也会显式写入"
			en_cb.button_pressed = has_cur
			row.add_child(en_cb)

		var lbl := Label.new()
		lbl.text = "%s (%s%s):" % [pname, ptype, "*" if req else ""]
		row.add_child(lbl)

		var ed: Control = null
		var initial_text := ""
		var init_bool_val := (cur_v is bool and bool(cur_v)) if (has_cur and ptype == "bool") else false
		var field_entry: Dictionary = {
			"type": ptype,
			"required": req,
			"enable_check": en_cb,
			"editor": null,
			"had_initial": has_cur,
			"initial_enabled": has_cur,
			"optional_toggled": false,
			"initial_text": "",
			"initial_bool": init_bool_val,
			"user_edited": false,
			"text_dirty": false,
		}
		match ptype:
			"bool":
				var cb := CheckBox.new()
				cb.text = "true"
				cb.button_pressed = init_bool_val
				cb.toggled.connect(func(_p: bool) -> void:
					if not _syncing:
						field_entry["user_edited"] = true
				)
				ed = cb
			"int":
				# 使用 LineEdit 完整无损支持全部安全 JSON 整数范围（[-9007199254740991, 9007199254740991]），
				# 彻底消除 Godot SpinBox 浮点尾数舍入与人为 ±999999999 夹紧导致的静默数据篡改。
				var le_int := LineEdit.new()
				le_int.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				le_int.placeholder_text = "安全整数（%d .. %d）" % [LocationRecord.MIN_SAFE_JSON_INT, LocationRecord.MAX_SAFE_JSON_INT]
				if has_cur:
					if cur_v is int:
						initial_text = str(int(cur_v))
					elif cur_v is float and is_finite(float(cur_v)) and absf(float(cur_v)) <= float(LocationRecord.MAX_SAFE_JSON_INT) and floor(float(cur_v)) == float(cur_v) and LocationRecord.is_safe_json_int(int(cur_v)):
						initial_text = str(int(cur_v))
					else:
						initial_text = str(cur_v)
						le_int.tooltip_text = "原参数值（%s）不在常规整数格式内：未修改此字段时将原样保留，修改后须填写合法安全 JSON 整数。" % initial_text
				else:
					initial_text = "0"
				le_int.text = initial_text
				le_int.text_changed.connect(func(_t: String) -> void:
					if not _syncing:
						field_entry["user_edited"] = true
				)
				ed = le_int
			"float":
				var sb_f := SpinBox.new()
				# step = 0.0 允许任意精度小数（如 0.25 / 0.05 / 1.375）无损读写，allow_greater/lesser 放开范围限制
				sb_f.step = 0.0
				sb_f.custom_arrow_step = 0.1
				sb_f.allow_greater = true
				sb_f.allow_lesser = true
				sb_f.min_value = -1000000000000.0
				sb_f.max_value = 1000000000000.0
				sb_f.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				var init_f := float(cur_v) if (has_cur and (cur_v is int or cur_v is float) and is_finite(float(cur_v))) else 0.0
				sb_f.value = init_f
				field_entry["initial_float"] = sb_f.value
				var input := sb_f.get_line_edit()
				input.editing_toggled.connect(func(editing: bool) -> void:
					if editing:
						field_entry["edit_start"] = input.text
				)
				sb_f.value_changed.connect(func(_v: float) -> void:
					if not _syncing:
						field_entry["user_edited"] = true
						field_entry["text_dirty"] = false
				)
				input.text_changed.connect(func(_t: String) -> void:
					if not _syncing:
						field_entry["user_edited"] = true
						field_entry["text_dirty"] = true
				)
				ed = sb_f
			"string":
				var le := LineEdit.new()
				le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				initial_text = String(cur_v) if has_cur else ""
				le.text = initial_text
				le.text_changed.connect(func(_t: String) -> void:
					if not _syncing:
						field_entry["user_edited"] = true
				)
				ed = le

		if en_cb != null and ed != null:
			_set_editor_enabled(ed, en_cb.button_pressed)
			en_cb.toggled.connect(func(pressed: bool) -> void:
				_set_editor_enabled(ed, pressed)
				if not _syncing:
					field_entry["optional_toggled"] = true
			)

		row.add_child(ed)
		params_container.add_child(row)
		field_entry["editor"] = ed
		field_entry["initial_text"] = initial_text
		_field_widgets[pname] = field_entry


## 严格按 LocationRecord.is_safe_json_int() 解析安全 JSON 整数（±9007199254740991），
## 超长数字串在调用 to_int() 前提前拦截，杜绝 C++ 64 位溢出报错。
static func parse_safe_json_int(raw_text: String) -> Dictionary:
	var s := raw_text.strip_edges()
	if s.is_empty():
		return {"ok": false, "value": 0, "message": "整数不能为空"}
	var neg := false
	var body := s
	if body.begins_with("+"):
		body = body.substr(1)
	elif body.begins_with("-"):
		neg = true
		body = body.substr(1)
	if body.is_empty():
		return {"ok": false, "value": 0, "message": "缺少数字位：%s" % raw_text}
	for i in range(body.length()):
		var c := body.unicode_at(i)
		if c < 48 or c > 57:
			return {"ok": false, "value": 0, "message": "包含非十进制整数字符：%s" % raw_text}
	var lead := 0
	while lead < body.length() - 1 and body.unicode_at(lead) == 48:
		lead += 1
	var canon_digits := body.substr(lead)
	if canon_digits.length() > 16:
		return {
			"ok": false,
			"value": 0,
			"message": "超出安全 JSON 整数范围 [%d, %d]" % [LocationRecord.MIN_SAFE_JSON_INT, LocationRecord.MAX_SAFE_JSON_INT],
		}
	var canon := "0" if canon_digits == "0" else (("-" + canon_digits) if neg else canon_digits)
	var val := canon.to_int()
	if str(val) != canon or not LocationRecord.is_safe_json_int(val):
		return {
			"ok": false,
			"value": 0,
			"message": "超出安全 JSON 整数范围 [%d, %d]" % [LocationRecord.MIN_SAFE_JSON_INT, LocationRecord.MAX_SAFE_JSON_INT],
		}
	return {"ok": true, "value": val, "message": ""}


static func _set_editor_enabled(ed: Control, enabled: bool) -> void:
	if ed is BaseButton:
		(ed as BaseButton).disabled = not enabled
	elif ed is LineEdit:
		(ed as LineEdit).editable = enabled
	elif ed is SpinBox:
		(ed as SpinBox).editable = enabled


static func _kind_label(kind_val: int) -> String:
	match kind_val:
		ActionCallResource.Kind.SET_FLAG:
			return "SET_FLAG"
		ActionCallResource.Kind.CLEAR_FLAG:
			return "CLEAR_FLAG"
		ActionCallResource.Kind.ADD_ITEM:
			return "ADD_ITEM"
		ActionCallResource.Kind.REMOVE_ITEM:
			return "REMOVE_ITEM"
		ActionCallResource.Kind.SET_ROOM_VALUE:
			return "SET_ROOM_VALUE"
		ActionCallResource.Kind.CUSTOM:
			return "CUSTOM"
		_:
			return "UNKNOWN(%d)" % kind_val
