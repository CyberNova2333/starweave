# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name LocationRecord
extends RefCounted
## 地图返回位置记录与通用 JSON 纯值校验、节点计数和深拷贝工具。
## 坐标或锚点载荷的语义由对应 2D/3D 探索实现自行解释。

const MAX_PAYLOAD_DEPTH := 12
const MAX_SINGLE_VALUE_NODES := 4096
const MAX_SAFE_JSON_INT := 9007199254740991
const MIN_SAFE_JSON_INT := -9007199254740991

var map_id: String = ""
var entry_id: String = ""
var placement: Dictionary = {}


static func create(target_map_id: String, target_entry_id: String = "", target_placement: Dictionary = {}) -> LocationRecord:
	var rec := LocationRecord.new()
	rec.map_id = target_map_id.strip_edges()
	rec.entry_id = target_entry_id.strip_edges()
	var cloned := sanitize_json_value(target_placement, 0)
	if bool(cloned.get("ok", false)) and cloned["value"] is Dictionary:
		rec.placement = cloned["value"]
	return rec


func is_valid() -> bool:
	if map_id.strip_edges() != map_id or entry_id.strip_edges() != entry_id:
		return false
	var check := sanitize_json_value(placement, 0)
	return bool(check.get("ok", false)) and check["value"] is Dictionary


func clone() -> LocationRecord:
	var copy := LocationRecord.new()
	copy.map_id = map_id
	copy.entry_id = entry_id
	var cloned := deep_clone_json_value(placement)
	copy.placement = cloned if cloned is Dictionary else {}
	return copy


func to_dict() -> Dictionary:
	var cloned := deep_clone_json_value(placement)
	return {
		"map_id": map_id,
		"entry_id": entry_id,
		"placement": cloned if cloned is Dictionary else {},
	}


static func from_dict(data: Dictionary) -> Dictionary:
	var map_raw: Variant = data.get("map_id", "")
	var entry_raw: Variant = data.get("entry_id", "")
	var place_raw: Variant = data.get("placement", {})
	if not (map_raw is String) or not (entry_raw is String) or not (place_raw is Dictionary):
		return {"ok": false, "error": ERR_INVALID_DATA, "record": null}
	if String(map_raw).strip_edges() != String(map_raw) or String(entry_raw).strip_edges() != String(entry_raw):
		return {"ok": false, "error": ERR_INVALID_DATA, "record": null}
	var san := sanitize_json_value(place_raw, 0)
	if not bool(san.get("ok", false)) or not (san["value"] is Dictionary):
		return {"ok": false, "error": ERR_INVALID_DATA, "record": null}
	var rec := LocationRecord.new()
	rec.map_id = String(map_raw)
	rec.entry_id = String(entry_raw)
	rec.placement = san["value"]
	return {"ok": true, "error": OK, "record": rec}


static func is_safe_json_int(n: int) -> bool:
	return n >= MIN_SAFE_JSON_INT and n <= MAX_SAFE_JSON_INT


## 将任意有限浮点按 JSON 文本往返定型：消除近整数舍入漂移与 -0.0，确保后续 JSON/SHA-256 严格幂等。
static func canonicalize_json_float(f: float) -> Dictionary:
	if is_nan(f) or is_inf(f):
		return {"ok": false, "value": null}
	if f == 0.0:
		return {"ok": true, "value": 0}
	var s1 := JSON.stringify(f)
	var p := JSON.new()
	if p.parse(s1) != OK or not (p.data is float or p.data is int):
		return {"ok": false, "value": null}
	var f2: float = float(p.data)
	if is_nan(f2) or is_inf(f2):
		return {"ok": false, "value": null}
	if f2 == 0.0:
		return {"ok": true, "value": 0}
	if floor(f2) == f2 and absf(f2) <= float(MAX_SAFE_JSON_INT):
		return {"ok": true, "value": int(f2)}
	# 再做一次严格 Fail-Closed 定型验证，确保 stringify(f2) -> parse -> stringify 稳定文本不动点
	var s2 := JSON.stringify(f2)
	if p.parse(s2) != OK or not (p.data is float or p.data is int):
		return {"ok": false, "value": null}
	var f3: float = float(p.data)
	if is_nan(f3) or is_inf(f3):
		return {"ok": false, "value": null}
	if f3 == 0.0:
		return {"ok": true, "value": 0}
	if floor(f3) == f3 and absf(f3) <= float(MAX_SAFE_JSON_INT):
		return {"ok": true, "value": int(f3)}
	if JSON.stringify(f3) != s2:
		return {"ok": false, "value": null}
	return {"ok": true, "value": f3}


## 入口消毒器：校验纯 JSON 兼容值（含安全整数范围、JSON 定型浮点、无对象引用、有界深度与节点预算）。
static func sanitize_json_value(
	value: Variant,
	depth: int = 0,
	budget: Array[int] = [],
	max_depth: int = MAX_PAYLOAD_DEPTH
) -> Dictionary:
	if budget.is_empty():
		budget = [MAX_SINGLE_VALUE_NODES]
	if depth > max_depth:
		return {"ok": false, "value": null}
	budget[0] -= 1
	if budget[0] < 0:
		return {"ok": false, "value": null}
	match typeof(value):
		TYPE_NIL, TYPE_BOOL, TYPE_STRING:
			return {"ok": true, "value": value}
		TYPE_INT:
			var n: int = value
			if not is_safe_json_int(n):
				return {"ok": false, "value": null}
			return {"ok": true, "value": n}
		TYPE_FLOAT:
			return canonicalize_json_float(float(value))
		TYPE_ARRAY:
			var out_arr: Array = []
			for item in (value as Array):
				var sub := sanitize_json_value(item, depth + 1, budget, max_depth)
				if not bool(sub.get("ok", false)):
					return {"ok": false, "value": null}
				out_arr.append(sub["value"])
			return {"ok": true, "value": out_arr}
		TYPE_DICTIONARY:
			var out_dict: Dictionary = {}
			for k in (value as Dictionary):
				if not (k is String):
					return {"ok": false, "value": null}
				var sub := sanitize_json_value(value[k], depth + 1, budget, max_depth)
				if not bool(sub.get("ok", false)):
					return {"ok": false, "value": null}
				out_dict[String(k)] = sub["value"]
			return {"ok": true, "value": out_dict}
		_:
			return {"ok": false, "value": null}


## 计算已消毒纯 JSON 值的精确节点数（用于 O(单次变更规模) 维护容器总额预算）。
static func count_json_nodes(value: Variant) -> int:
	match typeof(value):
		TYPE_ARRAY:
			var total := 1
			for item in (value as Array):
				total += count_json_nodes(item)
			return total
		TYPE_DICTIONARY:
			var total := 1
			for k in (value as Dictionary):
				total += count_json_nodes(value[k])
			return total
		_:
			return 1


## 对已通过入库校验的内部纯 JSON 容器执行无截断深拷贝（绝不会因外层容器叠加深度或节点数返回 null）。
static func deep_clone_json_value(value: Variant) -> Variant:
	match typeof(value):
		TYPE_ARRAY:
			var src_arr: Array = value
			var dst_arr: Array = []
			dst_arr.resize(src_arr.size())
			for i in range(src_arr.size()):
				dst_arr[i] = deep_clone_json_value(src_arr[i])
			return dst_arr
		TYPE_DICTIONARY:
			var src_dict: Dictionary = value
			var dst_dict: Dictionary = {}
			for k in src_dict:
				dst_dict[k] = deep_clone_json_value(src_dict[k])
			return dst_dict
		_:
			return value
