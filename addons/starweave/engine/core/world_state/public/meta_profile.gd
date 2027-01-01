# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name MetaProfile
extends RefCounted
## 跨周目持久档案模型（与单槽位 WorldState 物理分存，读写统一受 MAX_TOTAL_JSON_NODES 预算保护）。

const MAX_TOTAL_JSON_NODES := 24576

signal profile_changed(key: String)

var _endings: Dictionary = {}
var _counters: Dictionary = {}
var _flags: Dictionary = {}
var _custom_sections: Dictionary = {}
var _total_nodes: int = 0


func get_total_json_nodes() -> int:
	return _total_nodes


func unlock_ending(ending_id: String) -> Error:
	if not _is_valid_key(ending_id):
		return ERR_INVALID_PARAMETER
	if not _endings.has(ending_id):
		if _total_nodes + 1 > MAX_TOTAL_JSON_NODES:
			return ERR_OUT_OF_MEMORY
		_endings[ending_id] = true
		_total_nodes += 1
		profile_changed.emit("ending:" + ending_id)
	return OK


func has_ending(ending_id: String) -> bool:
	return _endings.has(ending_id)


func get_unlocked_endings() -> PackedStringArray:
	var keys: Array[String] = []
	for k in _endings:
		keys.append(String(k))
	keys.sort()
	return PackedStringArray(keys)


## 溢出安全递增/递减计数器，始终约束在 [0, MAX_SAFE_JSON_INT] 范围内并计入总额预算。
func increment_counter(counter_id: String, delta: int = 1) -> Error:
	if not _is_valid_key(counter_id):
		return ERR_INVALID_PARAMETER
	var existed := _counters.has(counter_id)
	var current := int(_counters.get(counter_id, 0))
	if delta > 0:
		if delta > LocationRecord.MAX_SAFE_JSON_INT - current:
			return ERR_PARAMETER_RANGE_ERROR
	elif delta < 0:
		if delta < -current:
			return ERR_PARAMETER_RANGE_ERROR
	if not existed and _total_nodes + 1 > MAX_TOTAL_JSON_NODES:
		return ERR_OUT_OF_MEMORY
	_counters[counter_id] = current + delta
	if not existed:
		_total_nodes += 1
	profile_changed.emit("counter:" + counter_id)
	return OK


func get_counter(counter_id: String) -> int:
	return int(_counters.get(counter_id, 0))


func set_flag(flag_id: String, value: Variant) -> Error:
	if not _is_valid_key(flag_id):
		return ERR_INVALID_PARAMETER
	var san := LocationRecord.sanitize_json_value(value, 0)
	if not bool(san.get("ok", false)):
		return ERR_INVALID_DATA
	var clean_val: Variant = san["value"]
	var old_cost := LocationRecord.count_json_nodes(_flags[flag_id]) if _flags.has(flag_id) else 0
	var new_cost := LocationRecord.count_json_nodes(clean_val)
	if _total_nodes + (new_cost - old_cost) > MAX_TOTAL_JSON_NODES:
		return ERR_OUT_OF_MEMORY
	_flags[flag_id] = clean_val
	_total_nodes += (new_cost - old_cost)
	profile_changed.emit("flag:" + flag_id)
	return OK


func get_flag(flag_id: String, default_value: Variant = null) -> Variant:
	if not _flags.has(flag_id):
		return default_value
	return LocationRecord.deep_clone_json_value(_flags[flag_id])


func set_custom_section(section_id: String, data: Dictionary) -> Error:
	if not _is_valid_key(section_id):
		return ERR_INVALID_PARAMETER
	var san := LocationRecord.sanitize_json_value(data, 0)
	if not bool(san.get("ok", false)) or not (san["value"] is Dictionary):
		return ERR_INVALID_DATA
	var clean_sec: Dictionary = san["value"]
	var old_cost := LocationRecord.count_json_nodes(_custom_sections[section_id]) if _custom_sections.has(section_id) else 0
	var new_cost := LocationRecord.count_json_nodes(clean_sec)
	if _total_nodes + (new_cost - old_cost) > MAX_TOTAL_JSON_NODES:
		return ERR_OUT_OF_MEMORY
	_custom_sections[section_id] = clean_sec
	_total_nodes += (new_cost - old_cost)
	profile_changed.emit("section:" + section_id)
	return OK


func get_custom_section(section_id: String) -> Dictionary:
	if not _custom_sections.has(section_id):
		return {}
	return LocationRecord.deep_clone_json_value(_custom_sections[section_id])


func export_dict() -> Dictionary:
	return {
		"endings": Array(get_unlocked_endings()),
		"counters": _counters.duplicate(true),
		"flags": LocationRecord.deep_clone_json_value(_flags),
		"custom_sections": LocationRecord.deep_clone_json_value(_custom_sections),
	}


func import_dict(data: Dictionary) -> Error:
	var endings_raw: Variant = data.get("endings", [])
	var counters_raw: Variant = data.get("counters", {})
	var flags_raw: Variant = data.get("flags", {})
	var custom_raw: Variant = data.get("custom_sections", {})

	if not (endings_raw is Array or endings_raw is PackedStringArray):
		return ERR_INVALID_DATA
	if not (counters_raw is Dictionary) or not (flags_raw is Dictionary) or not (custom_raw is Dictionary):
		return ERR_INVALID_DATA

	var used_nodes := 0

	var next_endings: Dictionary = {}
	for e in endings_raw:
		if not (e is String) or not _is_valid_key(String(e)):
			return ERR_INVALID_DATA
		next_endings[String(e)] = true
	used_nodes += next_endings.size()
	if used_nodes > MAX_TOTAL_JSON_NODES:
		return ERR_INVALID_DATA

	var next_counters: Dictionary = {}
	for ck in counters_raw:
		if not (ck is String) or not _is_valid_key(String(ck)):
			return ERR_INVALID_DATA
		var val := _as_non_neg_safe_int(counters_raw[ck])
		if val < 0:
			return ERR_INVALID_DATA
		next_counters[String(ck)] = val
	used_nodes += next_counters.size()
	if used_nodes > MAX_TOTAL_JSON_NODES:
		return ERR_INVALID_DATA

	var next_flags: Dictionary = {}
	for fk in flags_raw:
		if not (fk is String) or not _is_valid_key(String(fk)):
			return ERR_INVALID_DATA
		var rem := MAX_TOTAL_JSON_NODES - used_nodes
		if rem <= 0:
			return ERR_INVALID_DATA
		var f_budget: Array[int] = [mini(LocationRecord.MAX_SINGLE_VALUE_NODES, rem)]
		var before_fb := f_budget[0]
		var san_flag := LocationRecord.sanitize_json_value(flags_raw[fk], 0, f_budget)
		if not bool(san_flag.get("ok", false)):
			return ERR_INVALID_DATA
		used_nodes += (before_fb - f_budget[0])
		next_flags[String(fk)] = san_flag["value"]

	var next_custom: Dictionary = {}
	for sid in custom_raw:
		if not (sid is String) or not _is_valid_key(String(sid)) or not (custom_raw[sid] is Dictionary):
			return ERR_INVALID_DATA
		var rem := MAX_TOTAL_JSON_NODES - used_nodes
		if rem <= 0:
			return ERR_INVALID_DATA
		var s_budget: Array[int] = [mini(LocationRecord.MAX_SINGLE_VALUE_NODES, rem)]
		var before_sb := s_budget[0]
		var san_sec := LocationRecord.sanitize_json_value(custom_raw[sid], 0, s_budget)
		if not bool(san_sec.get("ok", false)) or not (san_sec["value"] is Dictionary):
			return ERR_INVALID_DATA
		used_nodes += (before_sb - s_budget[0])
		next_custom[String(sid)] = san_sec["value"]

	_endings = next_endings
	_counters = next_counters
	_flags = next_flags
	_custom_sections = next_custom
	_total_nodes = used_nodes
	return OK


static func _is_valid_key(key: String) -> bool:
	return not key.is_empty() and key.strip_edges() == key and key.length() <= 128


static func _as_non_neg_safe_int(value: Variant) -> int:
	if value is int:
		return value if (value >= 0 and LocationRecord.is_safe_json_int(value)) else -1
	if value is float:
		var f: float = value
		if is_nan(f) or is_inf(f) or floor(f) != f or f < 0.0 or f > float(LocationRecord.MAX_SAFE_JSON_INT):
			return -1
		return int(f)
	return -1
