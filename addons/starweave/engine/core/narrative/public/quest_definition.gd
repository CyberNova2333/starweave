# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name QuestDefinition
extends RefCounted
## 声明式任务状态机定义（可从基础内容或玩家 datapack 的 quests JSON 解析并生成规范化副本）。

const _ALLOWED_RULE_KEYS := {
	"id": true,
	"from_stage": true,
	"event": true,
	"condition": true,
	"to_stage": true,
	"actions": true,
	"allow_revisit": true,
}

const _ALLOWED_ACTION_KEYS := {
	"action": true,
	"params": true,
}

var id: String = ""
var initial_stage: String = ""
var stages: PackedStringArray = PackedStringArray()
var rules: Array[Dictionary] = []


static func from_dict(data: Dictionary, action_catalog: ActionCatalog = null) -> Dictionary:
	var id_raw: Variant = data.get("id", "")
	var init_raw: Variant = data.get("initial_stage", "")
	var stages_raw: Variant = data.get("stages", [])
	var rules_raw: Variant = data.get("rules", [])

	if not (id_raw is String) or String(id_raw).strip_edges().is_empty() or String(id_raw).strip_edges() != String(id_raw):
		return {"ok": false, "error": ERR_INVALID_DATA, "definition": null}
	if not (init_raw is String) or String(init_raw).strip_edges().is_empty():
		return {"ok": false, "error": ERR_INVALID_DATA, "definition": null}
	if not (stages_raw is Array or stages_raw is PackedStringArray) or stages_raw.is_empty():
		return {"ok": false, "error": ERR_INVALID_DATA, "definition": null}
	if not (rules_raw is Array):
		return {"ok": false, "error": ERR_INVALID_DATA, "definition": null}

	var stage_set: Dictionary = {}
	var stage_list: Array[String] = []
	for s in stages_raw:
		if not (s is String) or String(s).strip_edges().is_empty() or String(s) == "*":
			return {"ok": false, "error": ERR_INVALID_DATA, "definition": null}
		var ss := String(s)
		if stage_set.has(ss):
			return {"ok": false, "error": ERR_INVALID_DATA, "definition": null}
		stage_set[ss] = true
		stage_list.append(ss)

	var init_stage := String(init_raw)
	if not stage_set.has(init_stage):
		return {"ok": false, "error": ERR_INVALID_DATA, "definition": null}

	var parsed_rules: Array[Dictionary] = []
	var rule_ids: Dictionary = {}
	for r in rules_raw:
		if not (r is Dictionary):
			return {"ok": false, "error": ERR_INVALID_DATA, "definition": null}
		var rule: Dictionary = r
		for rk in rule:
			if not (rk is String) or not _ALLOWED_RULE_KEYS.has(String(rk)):
				return {"ok": false, "error": ERR_INVALID_DATA, "definition": null}
		var rid_raw: Variant = rule.get("id", "")
		var from_raw: Variant = rule.get("from_stage", "")
		var event_raw: Variant = rule.get("event", "")
		var to_raw: Variant = rule.get("to_stage", "")
		if not (rid_raw is String) or String(rid_raw).strip_edges().is_empty() or rule_ids.has(String(rid_raw)):
			return {"ok": false, "error": ERR_INVALID_DATA, "definition": null}
		if not (from_raw is String) or (String(from_raw) != "*" and not stage_set.has(String(from_raw))):
			return {"ok": false, "error": ERR_INVALID_DATA, "definition": null}
		if not (event_raw is String) or String(event_raw).strip_edges().is_empty():
			return {"ok": false, "error": ERR_INVALID_DATA, "definition": null}
		if not (to_raw is String) or not stage_set.has(String(to_raw)):
			return {"ok": false, "error": ERR_INVALID_DATA, "definition": null}

		var cond: Dictionary = {}
		if rule.has("condition"):
			if not (rule["condition"] is Dictionary):
				return {"ok": false, "error": ERR_INVALID_DATA, "definition": null}
			var cond_err := ConditionEvaluator.validate(rule["condition"])
			if cond_err != OK:
				return {"ok": false, "error": cond_err, "definition": null}
			cond = LocationRecord.deep_clone_json_value(rule["condition"])

		var actions_out: Array[Dictionary] = []
		if rule.has("actions"):
			if not (rule["actions"] is Array):
				return {"ok": false, "error": ERR_INVALID_DATA, "definition": null}
			for act in (rule["actions"] as Array):
				if not (act is Dictionary):
					return {"ok": false, "error": ERR_INVALID_DATA, "definition": null}
				var act_dict: Dictionary = act
				for ak in act_dict:
					if not (ak is String) or not _ALLOWED_ACTION_KEYS.has(String(ak)):
						return {"ok": false, "error": ERR_INVALID_DATA, "definition": null}
				var act_name_raw: Variant = act_dict.get("action", "")
				var act_params_raw: Variant = act_dict.get("params", {})
				if not (act_name_raw is String) or String(act_name_raw).strip_edges().is_empty() or not (act_params_raw is Dictionary):
					return {"ok": false, "error": ERR_INVALID_DATA, "definition": null}
				var act_name := String(act_name_raw)
				var san_params := LocationRecord.sanitize_json_value(act_params_raw, 0)
				if not bool(san_params.get("ok", false)) or not (san_params["value"] is Dictionary):
					return {"ok": false, "error": ERR_INVALID_DATA, "definition": null}
				if action_catalog != null:
					var check := action_catalog.validate_call(act_name, san_params["value"])
					if not bool(check.get("ok", false)):
						return {"ok": false, "error": check["error"], "definition": null}
				actions_out.append({
					"action": act_name,
					"params": san_params["value"],
				})

		var allow_revisit := true
		if rule.has("allow_revisit"):
			if not (rule["allow_revisit"] is bool):
				return {"ok": false, "error": ERR_INVALID_DATA, "definition": null}
			allow_revisit = bool(rule["allow_revisit"])

		rule_ids[String(rid_raw)] = true
		parsed_rules.append({
			"id": String(rid_raw),
			"from_stage": String(from_raw),
			"event": String(event_raw),
			"condition": cond,
			"to_stage": String(to_raw),
			"actions": actions_out,
			"allow_revisit": allow_revisit,
		})

	var def := QuestDefinition.new()
	def.id = String(id_raw)
	def.initial_stage = init_stage
	def.stages = PackedStringArray(stage_list)
	def.rules = parsed_rules
	return {"ok": true, "error": OK, "definition": def}


## 校验并生成补齐全部默认字段、剔除外部引用与未知键的规范化 QuestDefinition 副本。
func normalize(action_catalog: ActionCatalog = null) -> Dictionary:
	return from_dict({
		"id": id,
		"initial_stage": initial_stage,
		"stages": Array(stages),
		"rules": rules,
	}, action_catalog)


func validate_definition(action_catalog: ActionCatalog = null) -> Error:
	var parsed := normalize(action_catalog)
	return OK if bool(parsed.get("ok", false)) else (parsed["error"] as Error)


func clone() -> QuestDefinition:
	var parsed := normalize(null)
	if bool(parsed.get("ok", false)):
		return parsed["definition"]
	var copy := QuestDefinition.new()
	copy.id = id
	copy.initial_stage = initial_stage
	copy.stages = stages.duplicate()
	return copy


func has_stage(stage_name: String) -> bool:
	for s in stages:
		if s == stage_name:
			return true
	return false
