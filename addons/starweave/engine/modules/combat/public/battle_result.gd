# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name BattleResult
extends RefCounted
## 单场战斗结局与待结算净变化纯数据值对象。
## 由 BattleSession 产出并交由 BattleSettlementPolicy 在 WorldState 暂存副本上统一结算。

enum Outcome {
	VICTORY = 0,
	SPARED = 1,
	FLED = 2,
	DEFEATED = 3,
	CANCELLED = 4,
}

var encounter_id: String = ""
var battle_mode_id: StringName = &""
var outcome: Outcome = Outcome.CANCELLED
var party_hp: Dictionary = {} # character_id -> final_hp (int >= 0)
var consumed_items: Dictionary = {} # item_id -> count (int > 0)
var xp_gained: int = 0
var gold_gained: int = 0
var spared_enemy_ids: PackedStringArray = PackedStringArray()
var defeated_enemy_ids: PackedStringArray = PackedStringArray()
var story_actions: Array[Dictionary] = []
var turns_elapsed: int = 0
var metadata: Dictionary = {}
var _payload_valid: bool = true


static func create(
	id: String,
	result_outcome: Outcome,
	mode_id: StringName = &""
) -> BattleResult:
	var res := BattleResult.new()
	res.encounter_id = id.strip_edges()
	res.outcome = result_outcome
	res.battle_mode_id = mode_id
	return res


func is_valid() -> bool:
	if not _payload_valid:
		return false
	if encounter_id.is_empty() or encounter_id.strip_edges() != encounter_id:
		return false
	if String(battle_mode_id).strip_edges() != String(battle_mode_id):
		return false
	if outcome < Outcome.VICTORY or outcome > Outcome.CANCELLED:
		return false
	if xp_gained < 0 or not LocationRecord.is_safe_json_int(xp_gained):
		return false
	if gold_gained < 0 or not LocationRecord.is_safe_json_int(gold_gained):
		return false
	if turns_elapsed < 0 or not LocationRecord.is_safe_json_int(turns_elapsed):
		return false
	for cid in party_hp:
		if not (cid is String):
			return false
		var cs := String(cid)
		if cs.is_empty() or cs.strip_edges() != cs:
			return false
		var hp_val: Variant = party_hp[cid]
		if not (hp_val is int) or int(hp_val) < 0 or not LocationRecord.is_safe_json_int(int(hp_val)):
			return false
	for item_id in consumed_items:
		if not (item_id is String):
			return false
		var is_str := String(item_id)
		if is_str.is_empty() or is_str.strip_edges() != is_str:
			return false
		var cnt: Variant = consumed_items[item_id]
		if not (cnt is int) or int(cnt) <= 0 or int(cnt) > WorldState.MAX_ITEM_STACK:
			return false
	for act in story_actions:
		if not BattleRequest._is_valid_story_action(act):
			return false
	var san_meta := LocationRecord.sanitize_json_value(metadata, 0)
	return bool(san_meta.get("ok", false)) and (san_meta["value"] is Dictionary)


func clone() -> BattleResult:
	var copy := BattleResult.new()
	copy.encounter_id = encounter_id
	copy.battle_mode_id = battle_mode_id
	copy.outcome = outcome
	copy.xp_gained = xp_gained
	copy.gold_gained = gold_gained
	copy.spared_enemy_ids = spared_enemy_ids.duplicate()
	copy.defeated_enemy_ids = defeated_enemy_ids.duplicate()
	copy.turns_elapsed = turns_elapsed
	copy._payload_valid = _payload_valid
	for cid in party_hp:
		if not (cid is String):
			copy._payload_valid = false
			continue
		var cs := String(cid)
		if cs.is_empty() or cs.strip_edges() != cs:
			copy._payload_valid = false
			continue
		var hp_val: Variant = party_hp[cid]
		if not (hp_val is int) or int(hp_val) < 0 or not LocationRecord.is_safe_json_int(int(hp_val)):
			copy._payload_valid = false
			continue
		copy.party_hp[cs] = int(hp_val)
	for item_id in consumed_items:
		if not (item_id is String):
			copy._payload_valid = false
			continue
		var is_str := String(item_id)
		if is_str.is_empty() or is_str.strip_edges() != is_str:
			copy._payload_valid = false
			continue
		var cnt: Variant = consumed_items[item_id]
		if not (cnt is int) or int(cnt) <= 0 or int(cnt) > WorldState.MAX_ITEM_STACK:
			copy._payload_valid = false
			continue
		copy.consumed_items[is_str] = int(cnt)
	for act in story_actions:
		var san_act := BattleRequest._sanitize_story_action(act)
		if bool(san_act.get("ok", false)):
			copy.story_actions.append(san_act["value"] as Dictionary)
		else:
			copy._payload_valid = false
	var san_meta := LocationRecord.sanitize_json_value(metadata, 0)
	if bool(san_meta.get("ok", false)) and (san_meta["value"] is Dictionary):
		copy.metadata = san_meta["value"]
	else:
		copy.metadata = {}
		copy._payload_valid = false
	return copy
