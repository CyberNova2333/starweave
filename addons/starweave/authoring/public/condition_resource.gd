# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name ConditionResource
extends Resource
## L4 强类型剧情与任务条件编辑资源（单类枚举分型，单向编译至 L1 ConditionEvaluator 字典）。

enum Kind {
	ALWAYS_TRUE = 0,
	FLAG_EQUALS = 1,
	FLAG_EXISTS = 2,
	FLAG_COMPARE = 3,
	ITEM_AT_LEAST = 4,
	QUEST_STAGE_IS = 5,
	ROOM_VALUE_EQUALS = 6,
	PARTY_HAS = 7,
	ALL = 8,
	ANY = 9,
	NOT = 10,
}

enum ValueKind {
	BOOL = 0,
	INT = 1,
	FLOAT = 2,
	STRING = 3,
}

enum CompareOp {
	EQ = 0,
	NE = 1,
	LT = 2,
	LE = 3,
	GT = 4,
	GE = 5,
}

const _COMPARE_OP_STRINGS := {
	CompareOp.EQ: "==",
	CompareOp.NE: "!=",
	CompareOp.LT: "<",
	CompareOp.LE: "<=",
	CompareOp.GT: ">",
	CompareOp.GE: ">=",
}

@export var kind: Kind = Kind.ALWAYS_TRUE

@export_group("Flag / Room")
@export var flag_id: String = ""
@export var compare_op: CompareOp = CompareOp.GE
@export var room_id: String = ""
@export var room_key: String = ""
@export var value_kind: ValueKind = ValueKind.BOOL
@export var bool_value: bool = true
@export var int_value: int = 0
@export var float_value: float = 0.0
@export var string_value: String = ""

@export_group("Item / Quest / Party")
@export var item_id: String = ""
@export_range(1, 999999999, 1) var min_count: int = 1
@export var quest_id: String = ""
@export var required_stage: String = ""
@export var character_id: String = ""

@export_group("Composition")
## 使用 Array[Resource] + PROPERTY_HINT_TYPE_STRING 避免 Godot 4.8 自引用类型数组导致 GDScript 退出泄漏，同时保留 Inspector 下拉筛选。
@export_custom(PROPERTY_HINT_TYPE_STRING, "24/17:ConditionResource") var sub_conditions: Array[Resource] = []
@export var negated_condition: ConditionResource = null


## 单向编译为 L1 ConditionEvaluator 兼容字典；任一结构、环引用或深度越界错误写入 diagnostics 并返回 ok=false。
func compile_to_dict(
	diagnostics: Array[Dictionary],
	res_path: String,
	entry_id: String,
	field_path: String,
	refs: Dictionary = {}
) -> Dictionary:
	var visited: Dictionary = {}
	var budget: Array[int] = [ConditionEvaluator.MAX_NODES]
	var built := _compile_recursive(diagnostics, res_path, entry_id, field_path, refs, visited, 0, budget)
	if not bool(built["ok"]):
		return built
	var cond_dict: Dictionary = built["value"]
	var l1_err := ConditionEvaluator.validate(cond_dict)
	if l1_err != OK:
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": entry_id,
			"field": field_path,
			"code": "INVALID_CONDITION_SCHEMA",
			"message": "条件未通过 L1 ConditionEvaluator 校验（%s）。" % error_string(l1_err),
		})
		return {"ok": false, "value": {}}
	return {"ok": true, "value": cond_dict}


func _compile_recursive(
	diagnostics: Array[Dictionary],
	res_path: String,
	entry_id: String,
	field_path: String,
	refs: Dictionary,
	visited: Dictionary,
	depth: int,
	budget: Array[int]
) -> Dictionary:
	if visited.has(self):
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": entry_id,
			"field": field_path,
			"code": "CYCLIC_CONDITION",
			"message": "条件资源存在循环引用，禁止编译。",
		})
		return {"ok": false, "value": {}}
	if depth > ConditionEvaluator.MAX_DEPTH:
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": entry_id,
			"field": field_path,
			"code": "CONDITION_DEPTH_EXCEEDED",
			"message": "条件嵌套深度超过上限（%d）。" % ConditionEvaluator.MAX_DEPTH,
		})
		return {"ok": false, "value": {}}
	budget[0] -= 1
	if budget[0] < 0:
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": entry_id,
			"field": field_path,
			"code": "CONDITION_NODES_EXCEEDED",
			"message": "条件展开后的节点总数超过 L1 上限（%d），请简化或减少共享子条件重复展开。" % ConditionEvaluator.MAX_NODES,
		})
		return {"ok": false, "value": {}}

	visited[self] = true
	var out: Dictionary = {}
	var ok := true

	match kind:
		Kind.ALWAYS_TRUE:
			out = {}
		Kind.FLAG_EQUALS:
			var clean_flag := _require_trimmed(flag_id, diagnostics, res_path, entry_id, field_path + ".flag_id", "INVALID_FLAG_ID", "flag_equals 条件缺少合法的 flag_id。")
			var val_res := _extract_scalar_value(diagnostics, res_path, entry_id, field_path)
			if clean_flag.is_empty() or not bool(val_res["ok"]):
				ok = false
			else:
				out = {"type": "flag_equals", "flag": clean_flag, "value": val_res["value"]}
		Kind.FLAG_EXISTS:
			var clean_flag := _require_trimmed(flag_id, diagnostics, res_path, entry_id, field_path + ".flag_id", "INVALID_FLAG_ID", "flag_exists 条件缺少合法的 flag_id。")
			if clean_flag.is_empty():
				ok = false
			else:
				out = {"type": "flag_exists", "flag": clean_flag}
		Kind.FLAG_COMPARE:
			var clean_flag := _require_trimmed(flag_id, diagnostics, res_path, entry_id, field_path + ".flag_id", "INVALID_FLAG_ID", "flag_compare 条件缺少合法的 flag_id。")
			var op_str := String(_COMPARE_OP_STRINGS.get(compare_op, ""))
			if op_str.is_empty():
				diagnostics.append({
					"resource_path": res_path,
					"entry_id": entry_id,
					"field": field_path + ".compare_op",
					"code": "INVALID_COMPARE_OP",
					"message": "flag_compare 使用了未知比较运算符。",
				})
				ok = false
			if value_kind != ValueKind.INT and value_kind != ValueKind.FLOAT:
				diagnostics.append({
					"resource_path": res_path,
					"entry_id": entry_id,
					"field": field_path + ".value_kind",
					"code": "NON_NUMERIC_COMPARE_VALUE",
					"message": "flag_compare 仅支持 INT 或 FLOAT 数值比较。",
				})
				ok = false
			var val_res := _extract_scalar_value(diagnostics, res_path, entry_id, field_path) if ok else {"ok": false, "value": 0}
			if clean_flag.is_empty() or not ok or not bool(val_res["ok"]):
				ok = false
			else:
				out = {"type": "flag_compare", "flag": clean_flag, "op": op_str, "value": val_res["value"]}
		Kind.ITEM_AT_LEAST:
			var clean_item := _require_trimmed(item_id, diagnostics, res_path, entry_id, field_path + ".item_id", "INVALID_ITEM_ID", "item_at_least 条件缺少合法的 item_id。")
			if min_count < 1 or not LocationRecord.is_safe_json_int(min_count):
				diagnostics.append({
					"resource_path": res_path,
					"entry_id": entry_id,
					"field": field_path + ".min_count",
					"code": "INVALID_ITEM_COUNT",
					"message": "item_at_least 的 min_count 必须为 >= 1 的安全整数。",
				})
				ok = false
			if clean_item.is_empty() or not ok:
				ok = false
			else:
				_record_ref(refs, "items", clean_item, res_path, entry_id, field_path + ".item_id")
				out = {"type": "item_at_least", "item": clean_item, "count": min_count}
		Kind.QUEST_STAGE_IS:
			var clean_quest := _require_trimmed(quest_id, diagnostics, res_path, entry_id, field_path + ".quest_id", "INVALID_QUEST_ID", "quest_stage_is 条件缺少合法的 quest_id。")
			var clean_stage := _require_trimmed(required_stage, diagnostics, res_path, entry_id, field_path + ".required_stage", "INVALID_QUEST_STAGE", "quest_stage_is 条件缺少合法的 required_stage。")
			if clean_quest.is_empty() or clean_stage.is_empty():
				ok = false
			else:
				_record_ref(refs, "quests", clean_quest, res_path, entry_id, field_path + ".quest_id")
				out = {"type": "quest_stage_is", "quest": clean_quest, "stage": clean_stage}
		Kind.ROOM_VALUE_EQUALS:
			var clean_room := _require_trimmed(room_id, diagnostics, res_path, entry_id, field_path + ".room_id", "INVALID_ROOM_ID", "room_value_equals 条件缺少合法的 room_id。")
			var clean_key := _require_trimmed(room_key, diagnostics, res_path, entry_id, field_path + ".room_key", "INVALID_ROOM_KEY", "room_value_equals 条件缺少合法的 room_key。")
			var val_res := _extract_scalar_value(diagnostics, res_path, entry_id, field_path)
			if clean_room.is_empty() or clean_key.is_empty() or not bool(val_res["ok"]):
				ok = false
			else:
				out = {"type": "room_value_equals", "room": clean_room, "key": clean_key, "value": val_res["value"]}
		Kind.PARTY_HAS:
			var clean_char := _require_trimmed(character_id, diagnostics, res_path, entry_id, field_path + ".character_id", "INVALID_CHARACTER_ID", "party_has 条件缺少合法的 character_id。")
			if clean_char.is_empty():
				ok = false
			else:
				_record_ref(refs, "characters", clean_char, res_path, entry_id, field_path + ".character_id")
				out = {"type": "party_has", "character": clean_char}
		Kind.ALL, Kind.ANY:
			var key_name := "all" if kind == Kind.ALL else "any"
			if sub_conditions.is_empty():
				diagnostics.append({
					"resource_path": res_path,
					"entry_id": entry_id,
					"field": field_path + ".sub_conditions",
					"code": "EMPTY_SUB_CONDITIONS",
					"message": "%s 组合条件至少需要 1 个子条件。" % key_name,
				})
				ok = false
			else:
				var compiled_children: Array = []
				for idx in range(sub_conditions.size()):
					if budget[0] < 0:
						ok = false
						break
					var raw_child := sub_conditions[idx]
					var child_field := "%s.sub_conditions[%d]" % [field_path, idx]
					if raw_child == null:
						diagnostics.append({
							"resource_path": res_path,
							"entry_id": entry_id,
							"field": child_field,
							"code": "NULL_SUB_CONDITION",
							"message": "%s 组合条件包含空子条件项。" % key_name,
						})
						ok = false
						continue
					if not (raw_child is ConditionResource):
						diagnostics.append({
							"resource_path": res_path,
							"entry_id": entry_id,
							"field": child_field,
							"code": "INVALID_SUB_CONDITION_TYPE",
							"message": "%s 组合条件的子项必须为 ConditionResource。" % key_name,
						})
						ok = false
						continue
					var child := raw_child as ConditionResource
					var child_res := child._compile_recursive(diagnostics, res_path, entry_id, child_field, refs, visited, depth + 1, budget)
					if not bool(child_res["ok"]):
						ok = false
						if budget[0] < 0:
							break
					else:
						compiled_children.append(child_res["value"])
				if ok:
					out = {key_name: compiled_children}
		Kind.NOT:
			if negated_condition == null:
				diagnostics.append({
					"resource_path": res_path,
					"entry_id": entry_id,
					"field": field_path + ".negated_condition",
					"code": "NULL_NEGATED_CONDITION",
					"message": "not 条件缺少 negated_condition 子条件。",
				})
				ok = false
			else:
				var neg_res := negated_condition._compile_recursive(diagnostics, res_path, entry_id, field_path + ".negated_condition", refs, visited, depth + 1, budget)
				if not bool(neg_res["ok"]):
					ok = false
				else:
					out = {"not": neg_res["value"]}
		_:
			diagnostics.append({
				"resource_path": res_path,
				"entry_id": entry_id,
				"field": field_path + ".kind",
				"code": "UNKNOWN_CONDITION_KIND",
				"message": "未知条件类型枚举值：%d" % int(kind),
			})
			ok = false

	visited.erase(self)
	return {"ok": ok, "value": out}


func _extract_scalar_value(
	diagnostics: Array[Dictionary],
	res_path: String,
	entry_id: String,
	field_path: String
) -> Dictionary:
	match value_kind:
		ValueKind.BOOL:
			return {"ok": true, "value": bool_value}
		ValueKind.INT:
			if not LocationRecord.is_safe_json_int(int_value):
				diagnostics.append({
					"resource_path": res_path,
					"entry_id": entry_id,
					"field": field_path + ".int_value",
					"code": "UNSAFE_JSON_INT",
					"message": "整数值超出安全 JSON 整数范围。",
				})
				return {"ok": false, "value": 0}
			return {"ok": true, "value": int_value}
		ValueKind.FLOAT:
			var canon := LocationRecord.canonicalize_json_float(float_value)
			if not bool(canon.get("ok", false)):
				diagnostics.append({
					"resource_path": res_path,
					"entry_id": entry_id,
					"field": field_path + ".float_value",
					"code": "INVALID_FLOAT_VALUE",
					"message": "浮点数值必须为有限数（禁止 NaN / Inf）。",
				})
				return {"ok": false, "value": 0.0}
			return {"ok": true, "value": canon["value"]}
		ValueKind.STRING:
			return {"ok": true, "value": string_value}
	diagnostics.append({
		"resource_path": res_path,
		"entry_id": entry_id,
		"field": field_path + ".value_kind",
		"code": "UNKNOWN_VALUE_KIND",
		"message": "未知标量值类型枚举：%d" % int(value_kind),
	})
	return {"ok": false, "value": null}


static func _require_trimmed(
	raw: String,
	diagnostics: Array[Dictionary],
	res_path: String,
	entry_id: String,
	field_path: String,
	code: String,
	message: String
) -> String:
	var clean := raw.strip_edges()
	if clean.is_empty() or clean != raw:
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": entry_id,
			"field": field_path,
			"code": code,
			"message": message,
		})
		return ""
	return clean


static func _record_ref(
	refs: Dictionary,
	category: String,
	target_id: String,
	res_path: String,
	entry_id: String,
	field_path: String
) -> void:
	if not refs.has(category):
		refs[category] = []
	(refs[category] as Array).append({
		"target_id": target_id,
		"resource_path": res_path,
		"entry_id": entry_id,
		"field": field_path,
	})
