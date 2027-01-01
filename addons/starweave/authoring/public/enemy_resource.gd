# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name EnemyResource
extends Resource
## L4 可复用第一方敌人模板资源（供 EncounterResource 拖拽引用，编译时展开至 encounters 敌人数组）。

@export var id: String = ""
@export var display_name: String = ""
@export_range(1, 999999999, 1) var max_hp: int = 20
## 设为 -1 时自动取满血 max_hp。
@export var initial_hp: int = -1
@export_range(0, 999999999, 1) var atk: int = 4
@export_range(0, 999999999, 1) var def: int = 0

@export_group("Rewards & Mercy")
@export_range(0, 999999999, 1) var exp_reward: int = 0
@export_range(0, 999999999, 1) var gold_reward: int = 0
@export var can_spare: bool = false
@export_range(1, 999999999, 1) var spare_threshold: int = 1
@export var acts: Array[EnemyActResource] = []

@export_group("Pattern & Lines")
@export var pattern_id: String = "rain"
@export var dialogue_lines: PackedStringArray = PackedStringArray()


## 单向编译为严格通过 BattleRequest.normalize_enemy_def() 的敌人定义字典。
func compile_to_enemy_dict(
	diagnostics: Array[Dictionary],
	parent_res_path: String = "",
	parent_entry_id: String = "",
	field_prefix: String = ""
) -> Dictionary:
	var res_path := resource_path if not resource_path.is_empty() else parent_res_path
	var entry_tag := id if not id.is_empty() else parent_entry_id
	var prefix := (field_prefix + ".") if not field_prefix.is_empty() else ""

	if id.is_empty() or id.strip_edges() != id:
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": entry_tag,
			"field": prefix + "id",
			"code": "INVALID_ENEMY_ID",
			"message": "敌人 id 不能为空且不得含前后空白。",
		})
		return {"ok": false, "value": {}}

	var resolved_hp := max_hp if initial_hp == -1 else initial_hp
	if max_hp < 1 or resolved_hp < 1 or resolved_hp > max_hp:
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": entry_tag,
			"field": prefix + "initial_hp",
			"code": "INVALID_ENEMY_HP",
			"message": "敌人 max_hp 须 >= 1，且 initial_hp 须为 -1 或位于 [1, max_hp]。",
		})
		return {"ok": false, "value": {}}

	var acts_compiled: Array = []
	var seen_act_ids: Dictionary = {}
	for idx in range(acts.size()):
		var act_res := acts[idx]
		var act_field := "%sacts[%d]" % [prefix, idx]
		if act_res == null:
			diagnostics.append({
				"resource_path": res_path,
				"entry_id": entry_tag,
				"field": act_field,
				"code": "NULL_ENEMY_ACT",
				"message": "敌人 acts[%d] 为空。" % idx,
			})
			return {"ok": false, "value": {}}
		var act_out := act_res.compile_to_dict(diagnostics, res_path, entry_tag, act_field)
		if not bool(act_out["ok"]):
			return {"ok": false, "value": {}}
		var aid := String((act_out["value"] as Dictionary)["id"])
		if seen_act_ids.has(aid):
			diagnostics.append({
				"resource_path": res_path,
				"entry_id": entry_tag,
				"field": act_field + ".id",
				"code": "DUPLICATE_ACT_ID",
				"message": "敌人包含重复的 ACT id：%s" % aid,
			})
			return {"ok": false, "value": {}}
		seen_act_ids[aid] = true
		acts_compiled.append(act_out["value"])

	var raw := {
		"id": id,
		"display_name": display_name if not display_name.is_empty() else id,
		"max_hp": max_hp,
		"hp": resolved_hp,
		"atk": atk,
		"def": def,
		"exp_reward": exp_reward,
		"gold_reward": gold_reward,
		"can_spare": can_spare,
		"spare_threshold": spare_threshold,
		"pattern_id": pattern_id if not pattern_id.strip_edges().is_empty() else "rain",
		"acts": acts_compiled,
		"dialogue_lines": Array(dialogue_lines),
	}
	var norm := BattleRequest.normalize_enemy_def(raw)
	if not bool(norm.get("ok", false)):
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": entry_tag,
			"field": field_prefix if not field_prefix.is_empty() else "enemy",
			"code": "INVALID_ENEMY_DEFINITION",
			"message": "敌人定义未通过 L3 BattleRequest.normalize_enemy_def 校验。",
		})
		return {"ok": false, "value": {}}
	return {"ok": true, "value": norm["enemy"] as Dictionary}
