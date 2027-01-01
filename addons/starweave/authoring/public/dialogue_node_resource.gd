# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name DialogueNodeResource
extends Resource
## L4 声明式对话节点子资源（支持对白节点 LINE 与纯条件跳转节点 BRANCH）。

enum NodeKind {
	LINE = 0,
	BRANCH = 1,
}

## 节点唯一标识（同一 DeclarativeDialogueResource 内不可重复，且不能为保留终结符 "END"）。
@export var node_id: String = ""
@export var node_kind: NodeKind = NodeKind.LINE

@export_group("Line")
@export var speaker: String = ""
@export_multiline var text: String = ""
## 留空或填 "END" 表示结束对话；否则须指向同一对话中已存在的 node_id。
@export var next_node_id: String = ""
@export var tags: PackedStringArray = PackedStringArray()
@export var actions: Array[ActionCallResource] = []
@export var choices: Array[DialogueChoiceResource] = []

@export_group("Branch")
@export var branch_condition: ConditionResource = null
@export var then_node_id: String = ""
@export var else_node_id: String = ""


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

	match node_kind:
		NodeKind.LINE:
			if not _check_target(next_node_id, diagnostics, res_path, entry_id, field_path + ".next_node_id", valid_node_ids):
				ok = false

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
						"message": "对白节点动作项 actions[%d] 为空。" % idx,
					})
					ok = false
					continue
				var act_res := act.compile_to_dict(diagnostics, res_path, entry_id, act_field, action_catalog, refs)
				if not bool(act_res["ok"]):
					ok = false
				else:
					compiled_actions.append(act_res["value"])

			var compiled_choices: Array = []
			for idx in range(choices.size()):
				var ch := choices[idx]
				var ch_field := "%s.choices[%d]" % [field_path, idx]
				if ch == null:
					diagnostics.append({
						"resource_path": res_path,
						"entry_id": entry_id,
						"field": ch_field,
						"code": "NULL_DIALOGUE_CHOICE",
						"message": "对白节点选项 choices[%d] 为空。" % idx,
					})
					ok = false
					continue
				var ch_res := ch.compile_to_dict(diagnostics, res_path, entry_id, ch_field, valid_node_ids, action_catalog, refs)
				if not bool(ch_res["ok"]):
					ok = false
				else:
					compiled_choices.append(ch_res["value"])

			var clean_tags: Array[String] = []
			for t in tags:
				var ts := String(t).strip_edges()
				if not ts.is_empty():
					clean_tags.append(ts)

			if not ok:
				return {"ok": false, "value": {}}

			return {
				"ok": true,
				"value": {
					"type": "line",
					"speaker": speaker,
					"text": text,
					"next": next_node_id,
					"tags": clean_tags,
					"actions": compiled_actions,
					"choices": compiled_choices,
				},
			}

		NodeKind.BRANCH:
			var cond_dict: Dictionary = {}
			if branch_condition == null:
				diagnostics.append({
					"resource_path": res_path,
					"entry_id": entry_id,
					"field": field_path + ".branch_condition",
					"code": "NULL_BRANCH_CONDITION",
					"message": "分支节点必须配置 branch_condition。",
				})
				ok = false
			else:
				var cond_res := branch_condition.compile_to_dict(diagnostics, res_path, entry_id, field_path + ".branch_condition", refs)
				if not bool(cond_res["ok"]):
					ok = false
				else:
					cond_dict = cond_res["value"] as Dictionary

			if not _check_target(then_node_id, diagnostics, res_path, entry_id, field_path + ".then_node_id", valid_node_ids):
				ok = false
			if not _check_target(else_node_id, diagnostics, res_path, entry_id, field_path + ".else_node_id", valid_node_ids):
				ok = false

			if not ok:
				return {"ok": false, "value": {}}

			return {
				"ok": true,
				"value": {
					"type": "branch",
					"condition": cond_dict,
					"then": then_node_id,
					"else": else_node_id,
				},
			}

		_:
			diagnostics.append({
				"resource_path": res_path,
				"entry_id": entry_id,
				"field": field_path + ".node_kind",
				"code": "UNKNOWN_DIALOGUE_NODE_KIND",
				"message": "未知对话节点类型枚举：%d" % int(node_kind),
			})
			return {"ok": false, "value": {}}


static func _check_target(
	target_id: String,
	diagnostics: Array[Dictionary],
	res_path: String,
	entry_id: String,
	field_path: String,
	valid_node_ids: Dictionary
) -> bool:
	if target_id.strip_edges() != target_id:
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": entry_id,
			"field": field_path,
			"code": "INVALID_DIALOGUE_TARGET",
			"message": "目标节点 ID 不得包含前后空白。",
		})
		return false
	if not target_id.is_empty() and target_id != "END" and not valid_node_ids.has(target_id):
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": entry_id,
			"field": field_path,
			"code": "BROKEN_DIALOGUE_TARGET",
			"message": "指向不存在的目标节点：%s" % target_id,
		})
		return false
	return true
