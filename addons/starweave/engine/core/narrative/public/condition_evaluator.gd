# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name ConditionEvaluator
extends RefCounted
## 纯函数式剧情与任务条件求值器（零副作用、三态 Fail-Closed 求值杜绝 not 翻转畸形/超限误判）。

const MAX_DEPTH := 12
const MAX_NODES := 256

const _EVAL_INVALID := -1
const _EVAL_FALSE := 0
const _EVAL_TRUE := 1

const COMPARE_OPS := {
	"==": true,
	"!=": true,
	"<": true,
	"<=": true,
	">": true,
	">=": true,
}

const LEAF_ALLOWED_KEYS := {
	"flag_equals": {"type": true, "flag": true, "value": true},
	"flag_exists": {"type": true, "flag": true},
	"flag_compare": {"type": true, "flag": true, "op": true, "value": true},
	"item_at_least": {"type": true, "item": true, "count": true},
	"quest_stage_is": {"type": true, "quest": true, "stage": true},
	"room_value_equals": {"type": true, "room": true, "key": true, "value": true},
	"party_has": {"type": true, "character": true},
}


static func validate(condition: Dictionary, depth: int = 0, budget: Array[int] = []) -> Error:
	if budget.is_empty():
		budget = [MAX_NODES]
	if depth > MAX_DEPTH:
		return ERR_PARAMETER_RANGE_ERROR
	budget[0] -= 1
	if budget[0] < 0:
		return ERR_PARAMETER_RANGE_ERROR
	if condition.is_empty():
		return OK

	if condition.has("all"):
		if condition.size() != 1 or not (condition["all"] is Array):
			return ERR_INVALID_DATA
		for sub in (condition["all"] as Array):
			if not (sub is Dictionary):
				return ERR_INVALID_DATA
			var err := validate(sub, depth + 1, budget)
			if err != OK:
				return err
		return OK

	if condition.has("any"):
		if condition.size() != 1 or not (condition["any"] is Array):
			return ERR_INVALID_DATA
		for sub in (condition["any"] as Array):
			if not (sub is Dictionary):
				return ERR_INVALID_DATA
			var err := validate(sub, depth + 1, budget)
			if err != OK:
				return err
		return OK

	if condition.has("not"):
		if condition.size() != 1 or not (condition["not"] is Dictionary):
			return ERR_INVALID_DATA
		return validate(condition["not"], depth + 1, budget)

	var kind_raw: Variant = condition.get("type", "")
	if not (kind_raw is String) or not LEAF_ALLOWED_KEYS.has(String(kind_raw)):
		return ERR_INVALID_DATA
	var kind := String(kind_raw)
	var allowed: Dictionary = LEAF_ALLOWED_KEYS[kind]
	for k in condition:
		if not (k is String) or not allowed.has(String(k)):
			return ERR_INVALID_DATA

	match kind:
		"flag_equals":
			if not (condition.get("flag", null) is String) or String(condition["flag"]).is_empty() or not condition.has("value"):
				return ERR_INVALID_DATA
			return OK if bool(LocationRecord.sanitize_json_value(condition["value"], 0).get("ok", false)) else ERR_INVALID_DATA
		"flag_exists":
			return OK if (condition.get("flag", null) is String and not String(condition["flag"]).is_empty()) else ERR_INVALID_DATA
		"flag_compare":
			var op_raw: Variant = condition.get("op", null)
			var rhs: Variant = condition.get("value", null)
			if not (condition.get("flag", null) is String) or String(condition["flag"]).is_empty():
				return ERR_INVALID_DATA
			if not (op_raw is String) or not COMPARE_OPS.has(String(op_raw)):
				return ERR_INVALID_DATA
			if rhs is int:
				return OK if LocationRecord.is_safe_json_int(rhs) else ERR_INVALID_DATA
			if rhs is float:
				return OK if bool(LocationRecord.canonicalize_json_float(float(rhs)).get("ok", false)) else ERR_INVALID_DATA
			return ERR_INVALID_DATA
		"item_at_least":
			if not (condition.get("item", null) is String) or String(condition["item"]).is_empty():
				return ERR_INVALID_DATA
			var cnt := _as_safe_int(condition.get("count", null), -1)
			return OK if cnt >= 0 else ERR_INVALID_DATA
		"quest_stage_is":
			if not (condition.get("quest", null) is String) or String(condition["quest"]).is_empty():
				return ERR_INVALID_DATA
			if not (condition.get("stage", null) is String) or String(condition["stage"]).is_empty():
				return ERR_INVALID_DATA
			return OK
		"room_value_equals":
			if not (condition.get("room", null) is String) or String(condition["room"]).is_empty():
				return ERR_INVALID_DATA
			if not (condition.get("key", null) is String) or String(condition["key"]).is_empty():
				return ERR_INVALID_DATA
			if not condition.has("value"):
				return ERR_INVALID_DATA
			return OK if bool(LocationRecord.sanitize_json_value(condition["value"], 0).get("ok", false)) else ERR_INVALID_DATA
		"party_has":
			return OK if (condition.get("character", null) is String and not String(condition["character"]).is_empty()) else ERR_INVALID_DATA
		_:
			return ERR_INVALID_DATA


static func evaluate(
	condition: Dictionary,
	world: WorldState,
	quest_stages: Dictionary,
	depth: int = 0,
	budget: Array[int] = []
) -> bool:
	var local_budget: Array[int] = budget
	if local_budget.is_empty():
		local_budget = [MAX_NODES]
	return _eval_tristate(condition, world, quest_stages, depth, local_budget) == _EVAL_TRUE


static func _eval_tristate(
	condition: Dictionary,
	world: WorldState,
	quest_stages: Dictionary,
	depth: int,
	budget: Array[int]
) -> int:
	if depth > MAX_DEPTH or world == null:
		return _EVAL_INVALID
	budget[0] -= 1
	if budget[0] < 0:
		return _EVAL_INVALID
	if condition.is_empty():
		return _EVAL_TRUE

	if condition.has("all"):
		if condition.size() != 1 or not (condition["all"] is Array):
			return _EVAL_INVALID
		var all_true := true
		for sub in (condition["all"] as Array):
			if not (sub is Dictionary):
				return _EVAL_INVALID
			var st := _eval_tristate(sub, world, quest_stages, depth + 1, budget)
			if st == _EVAL_INVALID:
				return _EVAL_INVALID
			if st == _EVAL_FALSE:
				all_true = false
		return _EVAL_TRUE if all_true else _EVAL_FALSE

	if condition.has("any"):
		if condition.size() != 1 or not (condition["any"] is Array):
			return _EVAL_INVALID
		var any_true := false
		for sub in (condition["any"] as Array):
			if not (sub is Dictionary):
				return _EVAL_INVALID
			var st := _eval_tristate(sub, world, quest_stages, depth + 1, budget)
			if st == _EVAL_INVALID:
				return _EVAL_INVALID
			if st == _EVAL_TRUE:
				any_true = true
		return _EVAL_TRUE if any_true else _EVAL_FALSE

	if condition.has("not"):
		if condition.size() != 1 or not (condition["not"] is Dictionary):
			return _EVAL_INVALID
		var inner := _eval_tristate(condition["not"], world, quest_stages, depth + 1, budget)
		if inner == _EVAL_INVALID:
			return _EVAL_INVALID
		return _EVAL_FALSE if inner == _EVAL_TRUE else _EVAL_TRUE

	var kind_raw: Variant = condition.get("type", "")
	if not (kind_raw is String) or not LEAF_ALLOWED_KEYS.has(String(kind_raw)):
		return _EVAL_INVALID
	var kind := String(kind_raw)
	var allowed: Dictionary = LEAF_ALLOWED_KEYS[kind]
	for k in condition:
		if not (k is String) or not allowed.has(String(k)):
			return _EVAL_INVALID

	match kind:
		"flag_equals":
			var flag_raw: Variant = condition.get("flag", null)
			if not (flag_raw is String) or String(flag_raw).is_empty() or not condition.has("value"):
				return _EVAL_INVALID
			var san := LocationRecord.sanitize_json_value(condition["value"], 0)
			if not bool(san.get("ok", false)):
				return _EVAL_INVALID
			var flag_name := String(flag_raw)
			if not world.has_flag(flag_name):
				return _EVAL_FALSE
			return _EVAL_TRUE if _strict_json_eq(world.get_flag(flag_name), san["value"]) else _EVAL_FALSE
		"flag_exists":
			var flag_raw: Variant = condition.get("flag", null)
			if not (flag_raw is String) or String(flag_raw).is_empty():
				return _EVAL_INVALID
			return _EVAL_TRUE if world.has_flag(String(flag_raw)) else _EVAL_FALSE
		"flag_compare":
			var flag_raw: Variant = condition.get("flag", null)
			var op_raw: Variant = condition.get("op", null)
			if not (flag_raw is String) or String(flag_raw).is_empty():
				return _EVAL_INVALID
			if not (op_raw is String) or not COMPARE_OPS.has(String(op_raw)) or not condition.has("value"):
				return _EVAL_INVALID
			var san_rhs := LocationRecord.sanitize_json_value(condition["value"], 0)
			if not bool(san_rhs.get("ok", false)):
				return _EVAL_INVALID
			var rhs: Variant = san_rhs["value"]
			if not (rhs is int or rhs is float):
				return _EVAL_INVALID
			var flag_name := String(flag_raw)
			if not world.has_flag(flag_name):
				return _EVAL_FALSE
			var lhs: Variant = world.get_flag(flag_name)
			if lhs is int and rhs is int:
				return _EVAL_TRUE if _compare_ints(int(lhs), int(rhs), String(op_raw)) else _EVAL_FALSE
			if (lhs is int or lhs is float) and (rhs is int or rhs is float):
				return _EVAL_TRUE if _compare_floats(float(lhs), float(rhs), String(op_raw)) else _EVAL_FALSE
			return _EVAL_FALSE
		"item_at_least":
			var item_raw: Variant = condition.get("item", null)
			if not (item_raw is String) or String(item_raw).is_empty():
				return _EVAL_INVALID
			var count := _as_safe_int(condition.get("count", null), -1)
			if count < 0:
				return _EVAL_INVALID
			return _EVAL_TRUE if world.get_item_count(String(item_raw)) >= count else _EVAL_FALSE
		"quest_stage_is":
			var q_raw: Variant = condition.get("quest", null)
			var s_raw: Variant = condition.get("stage", null)
			if not (q_raw is String) or not (s_raw is String):
				return _EVAL_INVALID
			var qname := String(q_raw)
			var sname := String(s_raw)
			if qname.is_empty() or sname.is_empty():
				return _EVAL_INVALID
			if not quest_stages.has(qname):
				return _EVAL_FALSE
			return _EVAL_TRUE if String(quest_stages[qname]) == sname else _EVAL_FALSE
		"room_value_equals":
			var room_raw: Variant = condition.get("room", null)
			var key_raw: Variant = condition.get("key", null)
			if not (room_raw is String) or String(room_raw).is_empty():
				return _EVAL_INVALID
			if not (key_raw is String) or String(key_raw).is_empty() or not condition.has("value"):
				return _EVAL_INVALID
			var san := LocationRecord.sanitize_json_value(condition["value"], 0)
			if not bool(san.get("ok", false)):
				return _EVAL_INVALID
			var room_str := String(room_raw)
			var key_str := String(key_raw)
			if not world.has_room_value(room_str, key_str):
				return _EVAL_FALSE
			return _EVAL_TRUE if _strict_json_eq(world.get_room_value(room_str, key_str), san["value"]) else _EVAL_FALSE
		"party_has":
			var char_raw: Variant = condition.get("character", null)
			if not (char_raw is String) or String(char_raw).is_empty():
				return _EVAL_INVALID
			return _EVAL_TRUE if world.is_in_party(String(char_raw)) else _EVAL_FALSE
		_:
			return _EVAL_INVALID


static func _compare_ints(lhs: int, rhs: int, op: String) -> bool:
	match op:
		"==":
			return lhs == rhs
		"!=":
			return lhs != rhs
		"<":
			return lhs < rhs
		"<=":
			return lhs <= rhs
		">":
			return lhs > rhs
		">=":
			return lhs >= rhs
		_:
			return false


static func _compare_floats(lhs: float, rhs: float, op: String) -> bool:
	if is_nan(lhs) or is_nan(rhs) or is_inf(lhs) or is_inf(rhs):
		return false
	match op:
		"==":
			return lhs == rhs
		"!=":
			return lhs != rhs
		"<":
			return lhs < rhs
		"<=":
			return lhs <= rhs
		">":
			return lhs > rhs
		">=":
			return lhs >= rhs
		_:
			return false


static func _strict_json_eq(a: Variant, b: Variant) -> bool:
	if typeof(a) != typeof(b):
		return false
	if a is Array:
		var aa: Array = a
		var ab: Array = b
		if aa.size() != ab.size():
			return false
		for i in range(aa.size()):
			if not _strict_json_eq(aa[i], ab[i]):
				return false
		return true
	if a is Dictionary:
		var da: Dictionary = a
		var db: Dictionary = b
		if da.size() != db.size():
			return false
		for k in da:
			if not db.has(k) or not _strict_json_eq(da[k], db[k]):
				return false
		return true
	return a == b


static func _as_safe_int(value: Variant, fallback: int) -> int:
	if value is int:
		return value if LocationRecord.is_safe_json_int(value) else fallback
	if value is float:
		var f: float = value
		if is_nan(f) or is_inf(f) or floor(f) != f or absf(f) > float(LocationRecord.MAX_SAFE_JSON_INT):
			return fallback
		return int(f)
	return fallback
