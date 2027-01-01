# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name QuestRuleResource
extends Resource
## L4 声明式任务流转规则子资源（单向编译至 L1 QuestDefinition 规则条目）。

@export var rule_id: String = ""
## 触发来源阶段（"*" 表示任意阶段，或填写父任务 stages 中已声明的阶段名）。
@export var from_stage: String = ""
@export var event_id: String = ""
## 目标阶段（须为父任务 stages 中已声明的阶段名）。
@export var to_stage: String = ""
@export var allow_revisit: bool = true
@export var condition: ConditionResource = null
@export var actions: Array[ActionCallResource] = []


func compile_to_dict(
	diagnostics: Array[Dictionary],
	parent_res_path: String,
	entry_id: String,
	field_path: String,
	stage_set: Dictionary,
	action_catalog: ActionCatalog = null,
	refs: Dictionary = {}
) -> Dictionary:
	var res_path := resource_path if not resource_path.is_empty() else parent_res_path
	var ok := true

	if rule_id.is_empty() or rule_id.strip_edges() != rule_id:
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": entry_id,
			"field": field_path + ".rule_id",
			"code": "INVALID_QUEST_RULE_ID",
			"message": "任务规则 rule_id 不能为空且不能含前后空白。",
		})
		ok = false

	if from_stage.is_empty() or from_stage.strip_edges() != from_stage:
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": entry_id,
			"field": field_path + ".from_stage",
			"code": "INVALID_QUEST_STAGE",
			"message": "任务规则 from_stage 不能为空且不能含前后空白。",
		})
		ok = false
	elif from_stage != "*" and not stage_set.has(from_stage):
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": entry_id,
			"field": field_path + ".from_stage",
			"code": "UNKNOWN_QUEST_STAGE",
			"message": "任务规则 from_stage 引用了未声明阶段：%s" % from_stage,
		})
		ok = false

	if event_id.is_empty() or event_id.strip_edges() != event_id:
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": entry_id,
			"field": field_path + ".event_id",
			"code": "INVALID_QUEST_EVENT",
			"message": "任务规则 event_id 不能为空且不能含前后空白。",
		})
		ok = false

	if to_stage.is_empty() or to_stage.strip_edges() != to_stage:
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": entry_id,
			"field": field_path + ".to_stage",
			"code": "INVALID_QUEST_STAGE",
			"message": "任务规则 to_stage 不能为空且不能含前后空白。",
		})
		ok = false
	elif not stage_set.has(to_stage):
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": entry_id,
			"field": field_path + ".to_stage",
			"code": "UNKNOWN_QUEST_STAGE",
			"message": "任务规则 to_stage 引用了未声明阶段：%s" % to_stage,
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
				"message": "任务规则动作项 actions[%d] 为空。" % idx,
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
			"id": rule_id,
			"from_stage": from_stage,
			"event": event_id,
			"condition": cond_dict,
			"to_stage": to_stage,
			"actions": compiled_actions,
			"allow_revisit": allow_revisit,
		},
	}
