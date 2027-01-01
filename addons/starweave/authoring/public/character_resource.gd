# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name CharacterResource
extends Resource
## L4 第一方角色模板资源（只读创作模板，单向编译至 ContentRegistry "characters" 条目，数值与容量规则交由 L1 CharacterRecord.from_dict 统一裁决）。

## 稳定角色 ID（须满足 namespace:local_id，例如 "base:hero"）。
@export var id: String = ""
@export var display_name: String = ""
@export_range(1, 999999999, 1) var level: int = 1
@export_range(0, 999999999, 1) var xp: int = 0
@export_range(1, 999999999, 1) var max_hp: int = 20
## 设为 -1 时自动取满血 max_hp；否则须位于 [0, max_hp]。
@export var initial_hp: int = -1

@export_group("Stats")
@export_range(0, 999999999, 1) var atk: int = 5
@export_range(0, 999999999, 1) var def: int = 1
## 可选附加数值属性（不得重复声明 atk / def，键值须为非空字符串 -> 安全整数或有限浮点数）。
@export var extra_stats: Dictionary = {}

@export_group("Equipment & Tags")
## 初始装备槽位映射（槽位名 -> 物品 ID 或空字符串）。
@export var equipment: Dictionary = {}
@export var tags: PackedStringArray = PackedStringArray()


## 单向编译为与 CharacterRecord.from_dict() 100% 一致的纯 JSON 兼容字典。
## 创作层仅校验 scoped_id、字段歧义（atk/def 冲突、initial_hp 哨兵）与装备引用，其余领域数值与上限交由 L1 裁决。
func compile_to_dict(
	diagnostics: Array[Dictionary],
	field_prefix: String = "",
	refs: Dictionary = {}
) -> Dictionary:
	var res_path := resource_path
	var prefix := (field_prefix + ".") if not field_prefix.is_empty() else ""

	if not AuthoringCompileResult.is_valid_scoped_id(id):
		return _fail(diagnostics, res_path, id, prefix + "id", "INVALID_SCOPED_ID", "角色 id 必须满足 namespace:local_id 格式：%s" % id)

	var resolved_hp := max_hp if initial_hp == -1 else initial_hp
	if max_hp < 1 or resolved_hp < 0 or resolved_hp > max_hp:
		return _fail(diagnostics, res_path, id, prefix + "initial_hp", "INVALID_CHARACTER_HP", "角色 max_hp 须 >= 1，且 initial_hp 须为 -1 或位于 [0, max_hp]。")

	if atk < 0 or def < 0:
		return _fail(diagnostics, res_path, id, prefix + ("atk" if atk < 0 else "def"), "INVALID_CHARACTER_STAT", "角色 atk / def 必须为非负整数。")

	var merged_stats: Dictionary = {"atk": atk, "def": def}
	for k in extra_stats:
		if not (k is String) or String(k).is_empty() or String(k).strip_edges() != String(k):
			return _fail(diagnostics, res_path, id, prefix + "extra_stats", "INVALID_CHARACTER_STAT", "extra_stats 的键必须为非空且不含前后空白的字符串。")
		var ks := String(k)
		if ks == "atk" or ks == "def":
			return _fail(diagnostics, res_path, id, prefix + "extra_stats", "DUPLICATE_CORE_STAT", "请直接使用 atk / def 字段，不要在 extra_stats 中重复填写 %s。" % ks)
		merged_stats[ks] = extra_stats[k]

	var clean_equipment: Dictionary = {}
	for slot in equipment:
		if not (slot is String) or String(slot).is_empty() or String(slot).strip_edges() != String(slot):
			return _fail(diagnostics, res_path, id, prefix + "equipment", "INVALID_EQUIPMENT_SLOT", "equipment 槽位键必须为非空且不含前后空白的字符串。")
		var slot_key := String(slot)
		var equip_val: Variant = equipment[slot]
		if not (equip_val is String) or String(equip_val).strip_edges() != String(equip_val):
			return _fail(diagnostics, res_path, id, "%sequipment.%s" % [prefix, slot_key], "INVALID_EQUIPMENT_VALUE", "equipment[%s] 的值必须为不含前后空白的字符串。" % slot_key)
		var equip_str := String(equip_val)
		clean_equipment[slot_key] = equip_str
		if not equip_str.is_empty():
			if not refs.has("items"):
				refs["items"] = []
			(refs["items"] as Array).append({
				"target_id": equip_str,
				"resource_path": res_path,
				"entry_id": id,
				"field": "%sequipment.%s" % [prefix, slot_key],
			})

	var clean_tags: Array[String] = []
	for t in tags:
		var ts := String(t).strip_edges()
		if not ts.is_empty():
			clean_tags.append(ts)

	var raw := {
		"id": id,
		"display_name": display_name if not display_name.is_empty() else id,
		"level": level,
		"xp": xp,
		"max_hp": max_hp,
		"hp": resolved_hp,
		"stats": merged_stats,
		"equipment": clean_equipment,
		"tags": clean_tags,
	}
	var parsed := CharacterRecord.from_dict(raw)
	if not bool(parsed.get("ok", false)):
		return _fail(diagnostics, res_path, id, field_prefix if not field_prefix.is_empty() else "character", "INVALID_CHARACTER_DEFINITION", "角色定义未通过 L1 CharacterRecord.from_dict 校验（请检查数值范围、属性类型或数量上限）。")
	return {
		"ok": true,
		"value": (parsed["record"] as CharacterRecord).to_dict(),
	}


static func _fail(
	diagnostics: Array[Dictionary],
	res_path: String,
	entry_id: String,
	field_path: String,
	code: String,
	message: String
) -> Dictionary:
	diagnostics.append({
		"resource_path": res_path,
		"entry_id": entry_id,
		"field": field_path,
		"code": code,
		"message": message,
	})
	return {"ok": false, "value": {}}
