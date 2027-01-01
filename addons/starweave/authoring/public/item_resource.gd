# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name ItemResource
extends Resource
## L4 第一方物品定义资源（只读创作模板，单向编译至 ContentRegistry "items" 条目）。

## 稳定内容 ID（须满足 namespace:local_id，例如 "base:apple"）。
@export var id: String = ""
@export var display_name: String = ""
@export_multiline var description: String = ""
@export var category: String = "consumable"
@export var tags: PackedStringArray = PackedStringArray()

@export_group("Battle Usage")
@export var usable_in_battle: bool = false
@export_range(0, 999999999, 1) var heal_hp: int = 0
## 可选扩展战斗效果字典（不得重复声明 heal_hp，须为纯 JSON 兼容数据）。
@export var extra_battle_effects: Dictionary = {}

@export_group("Metadata")
@export var metadata: Dictionary = {}


## 单向编译为纯 JSON 兼容字典，写入 base_definitions["items"][id]。
func compile_to_dict(diagnostics: Array[Dictionary], field_prefix: String = "") -> Dictionary:
	var res_path := resource_path
	var prefix := (field_prefix + ".") if not field_prefix.is_empty() else ""
	if not AuthoringCompileResult.is_valid_scoped_id(id):
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": id,
			"field": prefix + "id",
			"code": "INVALID_SCOPED_ID",
			"message": "物品 id 必须满足 namespace:local_id 格式：%s" % id,
		})
		return {"ok": false, "value": {}}

	var clean_category := category.strip_edges()
	if clean_category.is_empty() or clean_category != category:
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": id,
			"field": prefix + "category",
			"code": "INVALID_ITEM_CATEGORY",
			"message": "物品 category 不能为空且不能含前后空白。",
		})
		return {"ok": false, "value": {}}

	if heal_hp < 0 or not LocationRecord.is_safe_json_int(heal_hp):
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": id,
			"field": prefix + "heal_hp",
			"code": "INVALID_HEAL_HP",
			"message": "heal_hp 必须为非负安全整数。",
		})
		return {"ok": false, "value": {}}

	if extra_battle_effects.has("heal_hp"):
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": id,
			"field": prefix + "extra_battle_effects",
			"code": "DUPLICATE_HEAL_HP",
			"message": "请使用 heal_hp 字段配置回复量，不要在 extra_battle_effects 中重复填写 heal_hp。",
		})
		return {"ok": false, "value": {}}

	var san_eff := LocationRecord.sanitize_json_value(extra_battle_effects, 0)
	if not bool(san_eff.get("ok", false)) or not (san_eff["value"] is Dictionary):
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": id,
			"field": prefix + "extra_battle_effects",
			"code": "INVALID_BATTLE_EFFECTS",
			"message": "extra_battle_effects 必须为纯 JSON 兼容字典。",
		})
		return {"ok": false, "value": {}}

	var san_meta := LocationRecord.sanitize_json_value(metadata, 0)
	if not bool(san_meta.get("ok", false)) or not (san_meta["value"] is Dictionary):
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": id,
			"field": prefix + "metadata",
			"code": "INVALID_METADATA",
			"message": "metadata 必须为纯 JSON 兼容字典。",
		})
		return {"ok": false, "value": {}}

	var battle_effects: Dictionary = {}
	if usable_in_battle:
		battle_effects = (san_eff["value"] as Dictionary).duplicate(true)
		battle_effects["heal_hp"] = heal_hp
		if LocationRecord.count_json_nodes(battle_effects) > LocationRecord.MAX_SINGLE_VALUE_NODES:
			diagnostics.append({
				"resource_path": res_path,
				"entry_id": id,
				"field": prefix + "extra_battle_effects",
				"code": "BATTLE_EFFECTS_TOO_LARGE",
				"message": "合并 heal_hp 后的 battle_effects 节点总数超过上限（%d）。" % LocationRecord.MAX_SINGLE_VALUE_NODES,
			})
			return {"ok": false, "value": {}}

	var clean_tags: Array[String] = []
	for t in tags:
		var ts := String(t).strip_edges()
		if not ts.is_empty():
			clean_tags.append(ts)

	return {
		"ok": true,
		"value": {
			"id": id,
			"display_name": display_name if not display_name.is_empty() else id,
			"description": description,
			"category": clean_category,
			"tags": clean_tags,
			"usable_in_battle": usable_in_battle,
			"battle_effects": battle_effects,
			"metadata": san_meta["value"] as Dictionary,
		},
	}
