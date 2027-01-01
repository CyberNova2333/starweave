# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name QuestResource
extends Resource
## L4 第一方声明式任务定义资源（单向编译至 ContentRegistry "quests" 条目，并经 L1 QuestDefinition.from_dict 验证）。

## 稳定任务 ID（须满足 namespace:local_id，例如 "base:collect_apples"）。
@export var id: String = ""
@export var display_name: String = ""
@export_multiline var description: String = ""
@export var initial_stage: String = ""
@export var stages: PackedStringArray = PackedStringArray()
@export var rules: Array[QuestRuleResource] = []


## 单向编译为 L1 QuestDefinition 兼容字典，静态校验阶段集合、初始阶段、重复规则 ID 与白名单动作。
func compile_to_dict(
	diagnostics: Array[Dictionary],
	field_prefix: String = "",
	action_catalog: ActionCatalog = null,
	refs: Dictionary = {}
) -> Dictionary:
	var res_path := resource_path
	var prefix := (field_prefix + ".") if not field_prefix.is_empty() else ""
	var ok := true

	if not AuthoringCompileResult.is_valid_scoped_id(id):
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": id,
			"field": prefix + "id",
			"code": "INVALID_SCOPED_ID",
			"message": "任务 id 必须满足 namespace:local_id 格式：%s" % id,
		})
		ok = false

	var stage_set: Dictionary = {}
	var stage_list: Array[String] = []
	if stages.is_empty():
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": id,
			"field": prefix + "stages",
			"code": "EMPTY_QUEST_STAGES",
			"message": "任务至少需要声明 1 个阶段。",
		})
		ok = false
	else:
		for idx in range(stages.size()):
			var s := String(stages[idx])
			var s_field := "%sstages[%d]" % [prefix, idx]
			if s.is_empty() or s.strip_edges() != s or s == "*":
				diagnostics.append({
					"resource_path": res_path,
					"entry_id": id,
					"field": s_field,
					"code": "INVALID_QUEST_STAGE",
					"message": "任务阶段名不能为空、不能含前后空白且不能为通配符 *。",
				})
				ok = false
				continue
			if stage_set.has(s):
				diagnostics.append({
					"resource_path": res_path,
					"entry_id": id,
					"field": s_field,
					"code": "DUPLICATE_QUEST_STAGE",
					"message": "任务包含重复阶段名：%s" % s,
				})
				ok = false
				continue
			stage_set[s] = true
			stage_list.append(s)

	if initial_stage.is_empty() or initial_stage.strip_edges() != initial_stage:
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": id,
			"field": prefix + "initial_stage",
			"code": "INVALID_INITIAL_STAGE",
			"message": "任务 initial_stage 不能为空且不能含前后空白。",
		})
		ok = false
	elif not stage_set.has(initial_stage):
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": id,
			"field": prefix + "initial_stage",
			"code": "UNKNOWN_INITIAL_STAGE",
			"message": "任务 initial_stage 不在 stages 列表中：%s" % initial_stage,
		})
		ok = false

	var compiled_rules: Array = []
	var seen_rule_ids: Dictionary = {}
	for idx in range(rules.size()):
		var rule := rules[idx]
		var r_field := "%srules[%d]" % [prefix, idx]
		if rule == null:
			diagnostics.append({
				"resource_path": res_path,
				"entry_id": id,
				"field": r_field,
				"code": "NULL_QUEST_RULE",
				"message": "任务规则 rules[%d] 为空。" % idx,
			})
			ok = false
			continue
		var r_res := rule.compile_to_dict(diagnostics, res_path, id, r_field, stage_set, action_catalog, refs)
		if not bool(r_res["ok"]):
			ok = false
			continue
		var r_dict := r_res["value"] as Dictionary
		var rid := String(r_dict["id"])
		if seen_rule_ids.has(rid):
			diagnostics.append({
				"resource_path": res_path,
				"entry_id": id,
				"field": r_field + ".rule_id",
				"code": "DUPLICATE_QUEST_RULE_ID",
				"message": "任务中存在重复的规则 ID：%s" % rid,
			})
			ok = false
			continue
		seen_rule_ids[rid] = true
		compiled_rules.append(r_dict)

	if not ok:
		return {"ok": false, "value": {}}

	var compiled := {
		"id": id,
		"display_name": display_name if not display_name.is_empty() else id,
		"description": description,
		"initial_stage": initial_stage,
		"stages": stage_list,
		"rules": compiled_rules,
	}

	var parsed := QuestDefinition.from_dict(compiled, action_catalog)
	if not bool(parsed.get("ok", false)):
		var err_code: Error = parsed.get("error", ERR_INVALID_DATA) as Error
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": id,
			"field": field_prefix if not field_prefix.is_empty() else "quest",
			"code": "INVALID_QUEST_DEFINITION",
			"message": "任务定义未通过 L1 QuestDefinition.from_dict 校验（%s）。" % error_string(err_code),
		})
		return {"ok": false, "value": {}}

	return {"ok": true, "value": compiled}
