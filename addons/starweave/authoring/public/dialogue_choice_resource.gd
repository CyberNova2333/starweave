# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name DialogueChoiceResource
extends Resource
## L4 对话分支选项子资源（单向编译至 L1 DeclarativeDialogueDriver 选项字典）。

@export var text: String = ""
## 留空或填 "END" 表示结束对话；否则须指向同一对话中已存在的 node_id。
@export var next_node_id: String = ""
@export var condition: ConditionResource = null
@export var hide_if_disabled: bool = false
@export var actions: Array[ActionCallResource] = []


func compile_to_dict(
	diagnostics: Array[Dictionary],
	parent_res_path: String,
	entry_id: String,
	field_path: String,
	valid_node_ids: Dictionary,
	action_catalog: ActionCatalog = null,
	refs: Dictionary = {}
) -> Dictionary:
	var res_path := resource_path if not resource_path.is_empty() else parent_res_path
	var ok := true

	if next_node_id.strip_edges() != next_node_id:
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": entry_id,
			"field": field_path + ".next_node_id",
			"code": "INVALID_DIALOGUE_TARGET",
			"message": "对话选项 next_node_id 不得包含前后空白。",
		})
		ok = false
	elif not next_node_id.is_empty() and next_node_id != "END" and not valid_node_ids.has(next_node_id):
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": entry_id,
			"field": field_path + ".next_node_id",
			"code": "BROKEN_DIALOGUE_TARGET",
			"message": "对话选项指向不存在的目标节点：%s" % next_node_id,
		})
		ok = false

	var cond_dict: Dictionary = {}
	if condition != null:
		var cond_res := condition.compile_to_dict(diagnostics, res_path, entry_id, field_path + ".condition", refs)
		if not bool(cond_res["ok"]):
			ok = false
		else:
			cond_dict = cond_res["value"] as Dictionary

	var compiled_actions: Array = []
	for idx in range(actions.size()):
		var act := actions[idx]
		var act_field := "%s.actions[%d]" % [field_path, idx]
		if act == null:
			diagnostics.append({
				"resource_path": res_path,
				"entry_id": entry_id,
				"field": act_field,
				"code": "NULL_ACTION_CALL",
				"message": "对话选项动作项 actions[%d] 为空。" % idx,
			})
			ok = false
			continue
		var act_res := act.compile_to_dict(diagnostics, res_path, entry_id, act_field, action_catalog, refs)
		if not bool(act_res["ok"]):
			ok = false
		else:
			compiled_actions.append(act_res["value"])

	if not ok:
		return {"ok": false, "value": {}}

	return {
		"ok": true,
		"value": {
			"text": text,
			"next": next_node_id,
			"condition": cond_dict,
			"hide_if_disabled": hide_if_disabled,
			"actions": compiled_actions,
		},
	}
