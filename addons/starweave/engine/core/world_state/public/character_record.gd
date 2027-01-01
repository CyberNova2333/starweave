# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name CharacterRecord
extends RefCounted
## 角色纯数据模型（独立于场景树与 2D/3D 空间表现，对容器容量设合理上界保证可存必可读）。

const MAX_STATS := 128
const MAX_EQUIPMENT := 64
const MAX_TAGS := 64

var id: String = ""
var display_name: String = ""
var level: int = 1
var xp: int = 0
var hp: int = 1
var max_hp: int = 1
var stats: Dictionary = {}
var equipment: Dictionary = {}
var tags: PackedStringArray = PackedStringArray()


static func create(
	char_id: String,
	name_text: String = "",
	initial_max_hp: int = 20,
	initial_hp: int = -1
) -> CharacterRecord:
	var rec := CharacterRecord.new()
	rec.id = char_id.strip_edges()
	rec.display_name = name_text if not name_text.is_empty() else rec.id
	rec.max_hp = clampi(initial_max_hp, 1, LocationRecord.MAX_SAFE_JSON_INT)
	rec.hp = rec.max_hp if initial_hp < 0 else clampi(initial_hp, 0, rec.max_hp)
	return rec


func is_valid() -> bool:
	if id.is_empty() or id.strip_edges() != id:
		return false
	if level < 1 or not LocationRecord.is_safe_json_int(level):
		return false
	if xp < 0 or not LocationRecord.is_safe_json_int(xp):
		return false
	if max_hp < 1 or not LocationRecord.is_safe_json_int(max_hp):
		return false
	if hp < 0 or hp > max_hp or not LocationRecord.is_safe_json_int(hp):
		return false
	if stats.size() > MAX_STATS or equipment.size() > MAX_EQUIPMENT or tags.size() > MAX_TAGS:
		return false
	for k in stats:
		if not (k is String) or String(k).is_empty():
			return false
		var v: Variant = stats[k]
		if v is int:
			if not LocationRecord.is_safe_json_int(v):
				return false
		elif v is float:
			if not bool(LocationRecord.canonicalize_json_float(float(v)).get("ok", false)):
				return false
		else:
			return false
	for slot in equipment:
		if not (slot is String) or String(slot).is_empty():
			return false
		if not (equipment[slot] is String):
			return false
	return true


func estimate_json_nodes() -> int:
	return 10 + stats.size() + equipment.size() + tags.size()


func clone() -> CharacterRecord:
	var copy := CharacterRecord.new()
	copy.id = id
	copy.display_name = display_name
	copy.level = level
	copy.xp = xp
	copy.hp = hp
	copy.max_hp = max_hp
	var clean_stats: Dictionary = {}
	for k in stats:
		var sv: Variant = stats[k]
		if sv is float:
			var cf := LocationRecord.canonicalize_json_float(float(sv))
			clean_stats[String(k)] = cf["value"] if bool(cf.get("ok", false)) else 0
		else:
			clean_stats[String(k)] = sv
	copy.stats = clean_stats
	copy.equipment = LocationRecord.deep_clone_json_value(equipment)
	copy.tags = tags.duplicate()
	return copy


func to_dict() -> Dictionary:
	return {
		"id": id,
		"display_name": display_name,
		"level": level,
		"xp": xp,
		"hp": hp,
		"max_hp": max_hp,
		"stats": LocationRecord.deep_clone_json_value(stats),
		"equipment": LocationRecord.deep_clone_json_value(equipment),
		"tags": Array(tags),
	}


static func from_dict(data: Dictionary) -> Dictionary:
	var id_raw: Variant = data.get("id", "")
	if not (id_raw is String) or String(id_raw).strip_edges().is_empty() or String(id_raw).strip_edges() != String(id_raw):
		return {"ok": false, "error": ERR_INVALID_DATA, "record": null}

	var lvl := _as_safe_int(data.get("level", 1), -1)
	var exp_val := _as_safe_int(data.get("xp", 0), -1)
	var max_hp_val := _as_safe_int(data.get("max_hp", 1), -1)
	var hp_val := _as_safe_int(data.get("hp", max_hp_val), -1)
	if lvl < 1 or exp_val < 0 or max_hp_val < 1 or hp_val < 0 or hp_val > max_hp_val:
		return {"ok": false, "error": ERR_INVALID_DATA, "record": null}

	var name_raw: Variant = data.get("display_name", String(id_raw))
	if not (name_raw is String):
		return {"ok": false, "error": ERR_INVALID_DATA, "record": null}

	var stats_out: Dictionary = {}
	var stats_raw: Variant = data.get("stats", {})
	if not (stats_raw is Dictionary) or (stats_raw as Dictionary).size() > MAX_STATS:
		return {"ok": false, "error": ERR_INVALID_DATA, "record": null}
	for k in stats_raw:
		if not (k is String) or String(k).is_empty():
			return {"ok": false, "error": ERR_INVALID_DATA, "record": null}
		var sv: Variant = stats_raw[k]
		if sv is int:
			if not LocationRecord.is_safe_json_int(sv):
				return {"ok": false, "error": ERR_INVALID_DATA, "record": null}
			stats_out[String(k)] = sv
		elif sv is float:
			var cf := LocationRecord.canonicalize_json_float(float(sv))
			if not bool(cf.get("ok", false)):
				return {"ok": false, "error": ERR_INVALID_DATA, "record": null}
			stats_out[String(k)] = cf["value"]
		else:
			return {"ok": false, "error": ERR_INVALID_DATA, "record": null}

	var equip_out: Dictionary = {}
	var equip_raw: Variant = data.get("equipment", {})
	if not (equip_raw is Dictionary) or (equip_raw as Dictionary).size() > MAX_EQUIPMENT:
		return {"ok": false, "error": ERR_INVALID_DATA, "record": null}
	for slot in equip_raw:
		if not (slot is String) or String(slot).is_empty() or not (equip_raw[slot] is String):
			return {"ok": false, "error": ERR_INVALID_DATA, "record": null}
		equip_out[String(slot)] = String(equip_raw[slot])

	var tags_out: Array[String] = []
	var tags_raw: Variant = data.get("tags", [])
	if not (tags_raw is Array or tags_raw is PackedStringArray) or tags_raw.size() > MAX_TAGS:
		return {"ok": false, "error": ERR_INVALID_DATA, "record": null}
	for t in tags_raw:
		if not (t is String):
			return {"ok": false, "error": ERR_INVALID_DATA, "record": null}
		tags_out.append(String(t))

	var rec := CharacterRecord.new()
	rec.id = String(id_raw)
	rec.display_name = String(name_raw)
	rec.level = lvl
	rec.xp = exp_val
	rec.max_hp = max_hp_val
	rec.hp = hp_val
	rec.stats = stats_out
	rec.equipment = equip_out
	rec.tags = PackedStringArray(tags_out)
	return {"ok": true, "error": OK, "record": rec}


static func _as_safe_int(value: Variant, fallback: int) -> int:
	if value is int:
		return value if LocationRecord.is_safe_json_int(value) else fallback
	if value is float:
		var f: float = value
		if is_nan(f) or is_inf(f) or floor(f) != f or absf(f) > float(LocationRecord.MAX_SAFE_JSON_INT):
			return fallback
		return int(f)
	return fallback
