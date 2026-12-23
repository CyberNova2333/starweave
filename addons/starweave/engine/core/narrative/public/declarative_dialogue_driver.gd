# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name DeclarativeDialogueDriver
extends RefCounted
## L1 默认声明式 JSON 对话领域驱动（零场景树、零第三方依赖）。
## 负责读取 ContentRegistry 对话定义、严格校验节点 Schema、基于 ConditionEvaluator 求值条件分支与选项、
## 在调用方传入的隔离暂存副本（staging WorldState）上执行 ActionCatalog 白名单动作并产出 DialogueLineView。
## 可完全脱离 Godot 场景树独立测试，也可直接作为 ImplementationSet 的默认驱动项装配进 L2 DialogueService。

const MAX_AUTO_JUMPS := 32

var _registry: ContentRegistry = null
var _active: bool = false
var _active_dialogue_data: Dictionary = {}
var _current_line: DialogueLineView = null
var _current_choice_actions: Array[Array] = []


func _init(registry: ContentRegistry = null) -> void:
	_registry = registry


func set_registry(registry: ContentRegistry) -> void:
	_registry = registry


func is_session_active() -> bool:
	return _active


func get_current_line() -> DialogueLineView:
	return _current_line.clone() if _current_line != null else null


## 开启声明式对话会话（统一驱动协议）：
## 仅在调用方传入的 staging WorldState 上预演与执行进入动作，绝不自行提交权威状态；
## 任一步失败时本驱动会话保持未激活状态。
func start_session(
	dialogue_id: String,
	cue: String,
	staging: WorldState,
	catalog: ActionCatalog = null,
	quest_stages: Dictionary = {}
) -> Dictionary:
	if _active:
		return _fail(ERR_BUSY)
	var clean_id := dialogue_id.strip_edges()
	var clean_cue := cue.strip_edges()
	if clean_id.is_empty() or clean_cue.is_empty():
		return _fail(ERR_INVALID_PARAMETER)
	if _registry == null or not _registry.has_entry("dialogues", clean_id):
		return _fail(ERR_DOES_NOT_EXIST)

	var raw_dlg := _registry.get_entry("dialogues", clean_id)
	var nodes_raw: Variant = raw_dlg.get("nodes", null)
	if not (nodes_raw is Dictionary) or not (nodes_raw as Dictionary).has(clean_cue):
		return _fail(ERR_DOES_NOT_EXIST)

	var resolved := _resolve_node(raw_dlg, clean_cue, staging, catalog, quest_stages)
	if not bool(resolved["ok"]):
		return _fail(resolved["error"] as Error)

	var dirty := bool(resolved["dirty"])
	if bool(resolved["ended"]):
		return {"ok": true, "error": OK, "ended": true, "dirty": dirty, "line": null}

	var view := resolved["line"] as DialogueLineView
	var choice_actions: Array[Array] = []
	for act_list in (resolved["choice_actions"] as Array):
		choice_actions.append(act_list as Array)

	_active = true
	_active_dialogue_data = raw_dlg
	_current_line = view
	_current_choice_actions = choice_actions
	return {"ok": true, "error": OK, "ended": false, "dirty": dirty, "line": view.clone()}


## 推进声明式对话会话（统一驱动协议）：
## 单次步进的选项动作、条件分支与目标节点进入动作均在同一 staging 上执行；
## 任一步失败时保留当前行与选项动作不变，由调用方丢弃 staging 实现整步回滚。
func advance_session(
	choice_index: int,
	staging: WorldState,
	catalog: ActionCatalog = null,
	quest_stages: Dictionary = {}
) -> Dictionary:
	if not _active or _current_line == null:
		return _fail(ERR_UNAVAILABLE)

	var target_next := ""
	var opt_actions: Array = []
	if _current_line.has_choices():
		if choice_index < 0 or choice_index >= _current_line.choices.size():
			return _fail(ERR_INVALID_PARAMETER)
		var chosen: Dictionary = _current_line.choices[choice_index]
		if not bool(chosen.get("enabled", true)):
			return _fail(ERR_UNAUTHORIZED)
		if choice_index < _current_choice_actions.size():
			opt_actions = _current_choice_actions[choice_index]
		target_next = String(chosen.get("next_id", ""))
	else:
		if choice_index != -1:
			return _fail(ERR_INVALID_PARAMETER)
		target_next = _current_line.next_id

	var dirty := false
	if not opt_actions.is_empty():
		var opt_err := _execute_actions(opt_actions, staging, catalog)
		if opt_err != OK:
			return _fail(opt_err)
		dirty = true

	if target_next.is_empty() or target_next == "END":
		cancel_session()
		return {"ok": true, "error": OK, "ended": true, "dirty": dirty, "line": null}

	var resolved := _resolve_node(_active_dialogue_data, target_next, staging, catalog, quest_stages)
	if not bool(resolved["ok"]):
		return _fail(resolved["error"] as Error)
	if bool(resolved["dirty"]):
		dirty = true

	if bool(resolved["ended"]):
		cancel_session()
		return {"ok": true, "error": OK, "ended": true, "dirty": dirty, "line": null}

	var next_view := resolved["line"] as DialogueLineView
	var next_choice_actions: Array[Array] = []
	for act_list in (resolved["choice_actions"] as Array):
		next_choice_actions.append(act_list as Array)

	_current_line = next_view
	_current_choice_actions = next_choice_actions
	return {"ok": true, "error": OK, "ended": false, "dirty": dirty, "line": next_view.clone()}


func cancel_session() -> void:
	_active = false
	_active_dialogue_data = {}
	_current_line = null
	_current_choice_actions.clear()


func _resolve_node(
	raw_dlg: Dictionary,
	start_node_id: String,
	staging: WorldState,
	catalog: ActionCatalog,
	quest_stages: Dictionary
) -> Dictionary:
	var nodes_raw: Variant = raw_dlg.get("nodes", null)
	if not (nodes_raw is Dictionary):
		return {"ok": false, "error": ERR_INVALID_DATA}
	var nodes: Dictionary = nodes_raw
	var cur_id := start_node_id
	var jumps := 0
	var dirty := false

	while true:
		jumps += 1
		if jumps > MAX_AUTO_JUMPS:
			return {"ok": false, "error": ERR_TIMEOUT}
		if cur_id.is_empty() or cur_id == "END":
			return {"ok": true, "ended": true, "dirty": dirty}
		if not nodes.has(cur_id) or not (nodes[cur_id] is Dictionary):
			return {"ok": false, "error": ERR_DOES_NOT_EXIST}
		var node_data: Dictionary = nodes[cur_id]

		var type_res := _read_optional_string(node_data, "type", "line")
		if not bool(type_res["ok"]):
			return {"ok": false, "error": ERR_INVALID_DATA}
		var node_type := type_res["value"] as String
		if node_type != "line" and node_type != "branch":
			return {"ok": false, "error": ERR_INVALID_DATA}

		if node_type == "branch":
			if not node_data.has("condition") or not (node_data["condition"] is Dictionary):
				return {"ok": false, "error": ERR_INVALID_DATA}
			var branch_cond: Dictionary = node_data["condition"]
			var branch_cond_err := ConditionEvaluator.validate(branch_cond)
			if branch_cond_err != OK:
				return {"ok": false, "error": branch_cond_err}
			var then_res := _read_optional_string(node_data, "then", "")
			var else_res := _read_optional_string(node_data, "else", "")
			if not bool(then_res["ok"]) or not bool(else_res["ok"]):
				return {"ok": false, "error": ERR_INVALID_DATA}
			var matched := true
			if not branch_cond.is_empty():
				if staging == null:
					return {"ok": false, "error": ERR_UNCONFIGURED}
				matched = ConditionEvaluator.evaluate(branch_cond, staging, quest_stages)
			cur_id = (then_res["value"] as String) if matched else (else_res["value"] as String)
			continue

		var speaker_res := _read_optional_string(node_data, "speaker", "")
		var text_res := _read_optional_string(node_data, "text", "")
		var next_res := _read_optional_string(node_data, "next", "")
		if not bool(speaker_res["ok"]) or not bool(text_res["ok"]) or not bool(next_res["ok"]):
			return {"ok": false, "error": ERR_INVALID_DATA}

		if node_data.has("actions"):
			if not (node_data["actions"] is Array):
				return {"ok": false, "error": ERR_INVALID_DATA}
			var enter_actions: Array = node_data["actions"]
			if not enter_actions.is_empty():
				var act_err := _execute_actions(enter_actions, staging, catalog)
				if act_err != OK:
					return {"ok": false, "error": act_err}
				dirty = true

		var view := DialogueLineView.new()
		view.line_id = cur_id
		view.speaker = speaker_res["value"] as String
		view.text = text_res["value"] as String
		view.next_id = next_res["value"] as String

		if node_data.has("tags"):
			if not (node_data["tags"] is Array):
				return {"ok": false, "error": ERR_INVALID_DATA}
			var t_arr: Array[String] = []
			for t in (node_data["tags"] as Array):
				if not (t is String):
					return {"ok": false, "error": ERR_INVALID_DATA}
				t_arr.append(t as String)
			view.tags = PackedStringArray(t_arr)

		var choice_actions: Array[Array] = []
		if node_data.has("choices"):
			if not (node_data["choices"] is Array):
				return {"ok": false, "error": ERR_INVALID_DATA}
			var idx := 0
			for ch in (node_data["choices"] as Array):
				if not (ch is Dictionary):
					return {"ok": false, "error": ERR_INVALID_DATA}
				var ch_dict: Dictionary = ch
				var ch_text_res := _read_optional_string(ch_dict, "text", "")
				var ch_next_res := _read_optional_string(ch_dict, "next", "")
				if not bool(ch_text_res["ok"]) or not bool(ch_next_res["ok"]):
					return {"ok": false, "error": ERR_INVALID_DATA}
				var enabled := true
				if ch_dict.has("condition"):
					if not (ch_dict["condition"] is Dictionary):
						return {"ok": false, "error": ERR_INVALID_DATA}
					var ch_cond: Dictionary = ch_dict["condition"]
					var ch_cond_err := ConditionEvaluator.validate(ch_cond)
					if ch_cond_err != OK:
						return {"ok": false, "error": ch_cond_err}
					if not ch_cond.is_empty():
						if staging == null:
							return {"ok": false, "error": ERR_UNCONFIGURED}
						enabled = ConditionEvaluator.evaluate(ch_cond, staging, quest_stages)
				var hide_disabled := false
				if ch_dict.has("hide_if_disabled"):
					if not (ch_dict["hide_if_disabled"] is bool):
						return {"ok": false, "error": ERR_INVALID_DATA}
					hide_disabled = ch_dict["hide_if_disabled"] as bool
				var ch_acts: Array = []
				if ch_dict.has("actions"):
					if not (ch_dict["actions"] is Array):
						return {"ok": false, "error": ERR_INVALID_DATA}
					ch_acts = (ch_dict["actions"] as Array).duplicate(true)
				if not enabled and hide_disabled:
					continue
				view.choices.append({
					"index": idx,
					"text": ch_text_res["value"] as String,
					"next_id": ch_next_res["value"] as String,
					"enabled": enabled,
				})
				choice_actions.append(ch_acts)
				idx += 1

		return {
			"ok": true,
			"ended": false,
			"dirty": dirty,
			"line": view,
			"choice_actions": choice_actions,
		}

	return {"ok": false, "error": ERR_BUG}


static func _execute_actions(actions: Array, staging: WorldState, catalog: ActionCatalog) -> Error:
	if staging == null or catalog == null:
		return ERR_UNCONFIGURED
	for item in actions:
		if not (item is Dictionary):
			return ERR_INVALID_DATA
		var d: Dictionary = item
		if not d.has("action") or not (d["action"] is String):
			return ERR_INVALID_DATA
		var act_name := (d["action"] as String).strip_edges()
		if act_name.is_empty():
			return ERR_INVALID_DATA
		var params: Dictionary = {}
		if d.has("params"):
			if not (d["params"] is Dictionary):
				return ERR_INVALID_DATA
			params = d["params"] as Dictionary
		var err := catalog.execute(act_name, params, staging)
		if err != OK:
			return err
	return OK


static func _read_optional_string(dict: Dictionary, key: String, default_val: String) -> Dictionary:
	if not dict.has(key):
		return {"ok": true, "value": default_val}
	var raw: Variant = dict[key]
	if raw is String:
		return {"ok": true, "value": raw as String}
	return {"ok": false, "value": ""}


static func _fail(err: Error) -> Dictionary:
	return {"ok": false, "error": err, "ended": false, "dirty": false, "line": null}
