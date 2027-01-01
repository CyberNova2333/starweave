# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name BattleRequest
extends RefCounted
## 单场战斗遭遇请求纯数据值对象（与探索模块零依赖）。
## 支持逐遭遇指定战斗玩法、伤害公式与结算策略；party / inventory 留空时由 BattleRunner 自动从 WorldState 拍取只读快照。

var encounter_id: String = ""
var battle_mode_id: StringName = &""
var damage_formula_id: StringName = &""
var settlement_policy_id: StringName = &""
var enemies: Array[Dictionary] = []
var party: Array[CharacterRecord] = []
var inventory: Dictionary = {}
var item_effects: Dictionary = {}
var allow_flee: bool = true
var reward_actions: Array[Dictionary] = []
var bgm_id: StringName = &""
var bgm_stream: AudioStream = null
var bgm_volume_db: float = 0.0
var metadata: Dictionary = {}

var _payload_valid: bool = true


static func create(
	id: String,
	enemy_defs: Array = [],
	mode_id: StringName = &"",
	formula_id: StringName = &"",
	policy_id: StringName = &""
) -> BattleRequest:
	var req := BattleRequest.new()
	req.encounter_id = id.strip_edges()
	req.battle_mode_id = mode_id
	req.damage_formula_id = formula_id
	req.settlement_policy_id = policy_id
	for raw_enemy in enemy_defs:
		if not (raw_enemy is Dictionary):
			req._payload_valid = false
			break
		var norm := normalize_enemy_def(raw_enemy as Dictionary)
		if not bool(norm.get("ok", false)):
			req._payload_valid = false
			break
		req.enemies.append(norm["enemy"] as Dictionary)
	return req


static func normalize_enemy_def(raw: Dictionary) -> Dictionary:
	if raw == null:
		return {"ok": false, "enemy": {}}
	var id_raw: Variant = raw.get("id", "")
	if not (id_raw is String):
		return {"ok": false, "enemy": {}}
	var clean_id := String(id_raw).strip_edges()
	if clean_id.is_empty() or clean_id != String(id_raw):
		return {"ok": false, "enemy": {}}

	var name_raw: Variant = raw.get("display_name", clean_id)
	if not (name_raw is String):
		return {"ok": false, "enemy": {}}

	var max_hp := _read_safe_int(raw.get("max_hp", 20), -1)
	if max_hp < 1:
		return {"ok": false, "enemy": {}}
	var hp := _read_safe_int(raw.get("hp", max_hp), -1)
	if hp < 1 or hp > max_hp:
		return {"ok": false, "enemy": {}}
	var atk := _read_safe_int(raw.get("atk", 4), -1)
	var def_val := _read_safe_int(raw.get("def", 0), -1)
	var exp_reward := _read_safe_int(raw.get("exp_reward", 0), -1)
	var gold_reward := _read_safe_int(raw.get("gold_reward", 0), -1)
	var spare_threshold := _read_safe_int(raw.get("spare_threshold", 1), -1)
	if atk < 0 or def_val < 0 or exp_reward < 0 or gold_reward < 0 or spare_threshold < 1:
		return {"ok": false, "enemy": {}}

	var can_spare_raw: Variant = raw.get("can_spare", false)
	if not (can_spare_raw is bool):
		return {"ok": false, "enemy": {}}

	var pattern_raw: Variant = raw.get("pattern_id", "rain")
	if not (pattern_raw is String or pattern_raw is StringName):
		return {"ok": false, "enemy": {}}
	var pattern_str := String(pattern_raw).strip_edges()
	if pattern_str.is_empty():
		pattern_str = "rain"

	var acts_out: Array[Dictionary] = []
	var acts_raw: Variant = raw.get("acts", [])
	if not (acts_raw is Array):
		return {"ok": false, "enemy": {}}
	for a in acts_raw as Array:
		if not (a is Dictionary):
			return {"ok": false, "enemy": {}}
		var ad := a as Dictionary
		var aid_raw: Variant = ad.get("id", "")
		if not (aid_raw is String) or String(aid_raw).strip_edges().is_empty():
			return {"ok": false, "enemy": {}}
		var alabel_raw: Variant = ad.get("label", String(aid_raw))
		if not (alabel_raw is String):
			return {"ok": false, "enemy": {}}
		var spare_delta := _read_safe_int(ad.get("spare_delta", 1), -1)
		if spare_delta < 0:
			return {"ok": false, "enemy": {}}
		var resp_raw: Variant = ad.get("response", "")
		if not (resp_raw is String):
			return {"ok": false, "enemy": {}}
		acts_out.append({
			"id": String(aid_raw).strip_edges(),
			"label": String(alabel_raw),
			"spare_delta": spare_delta,
			"response": String(resp_raw),
		})

	var lines_out: PackedStringArray = PackedStringArray()
	var lines_raw: Variant = raw.get("dialogue_lines", [])
	if lines_raw is Array or lines_raw is PackedStringArray:
		for line_item in lines_raw:
			if not (line_item is String):
				return {"ok": false, "enemy": {}}
			lines_out.append(String(line_item))
	else:
		return {"ok": false, "enemy": {}}

	return {
		"ok": true,
		"enemy": {
			"id": clean_id,
			"display_name": String(name_raw),
			"max_hp": max_hp,
			"hp": hp,
			"atk": atk,
			"def": def_val,
			"exp_reward": exp_reward,
			"gold_reward": gold_reward,
			"can_spare": bool(can_spare_raw),
			"spare_threshold": spare_threshold,
			"pattern_id": pattern_str,
			"acts": acts_out,
			"dialogue_lines": Array(lines_out),
		},
	}


func is_valid() -> bool:
	if not _payload_valid:
		return false
	if encounter_id.is_empty() or encounter_id.strip_edges() != encounter_id:
		return false
	if String(battle_mode_id).strip_edges() != String(battle_mode_id):
		return false
	if String(damage_formula_id).strip_edges() != String(damage_formula_id):
		return false
	if String(settlement_policy_id).strip_edges() != String(settlement_policy_id):
		return false
	if String(bgm_id).strip_edges() != String(bgm_id):
		return false
	if is_nan(bgm_volume_db) or is_inf(bgm_volume_db):
		return false
	if enemies.is_empty():
		return false
	var seen_enemies: Dictionary = {}
	for e in enemies:
		if not (e is Dictionary):
			return false
		var norm := normalize_enemy_def(e)
		if not bool(norm.get("ok", false)):
			return false
		var eid := String((norm["enemy"] as Dictionary)["id"])
		if seen_enemies.has(eid):
			return false
		seen_enemies[eid] = true
	var seen_party: Dictionary = {}
	for member in party:
		if member == null or not member.is_valid():
			return false
		if seen_party.has(member.id):
			return false
		seen_party[member.id] = true
	for item_key in inventory:
		if not (item_key is String):
			return false
		var ik := String(item_key)
		if ik.is_empty() or ik.strip_edges() != ik:
			return false
		var cnt := _read_safe_int(inventory[item_key], -1)
		if cnt < 0 or cnt > WorldState.MAX_ITEM_STACK:
			return false
	for eff_key in item_effects:
		if not (eff_key is String):
			return false
		var ek := String(eff_key)
		if ek.is_empty() or ek.strip_edges() != ek:
			return false
		if not (item_effects[eff_key] is Dictionary):
			return false
		var ed := item_effects[eff_key] as Dictionary
		var san_eff := LocationRecord.sanitize_json_value(ed, 0)
		if not bool(san_eff.get("ok", false)) or not (san_eff["value"] is Dictionary):
			return false
		var heal := _read_safe_int(ed.get("heal_hp", 0), -1)
		if heal < 0:
			return false
	for act in reward_actions:
		if not _is_valid_story_action(act):
			return false
	var san_meta := LocationRecord.sanitize_json_value(metadata, 0)
	return bool(san_meta.get("ok", false)) and (san_meta["value"] is Dictionary)


func clone() -> BattleRequest:
	var copy := BattleRequest.new()
	copy.encounter_id = encounter_id
	copy.battle_mode_id = battle_mode_id
	copy.damage_formula_id = damage_formula_id
	copy.settlement_policy_id = settlement_policy_id
	copy.allow_flee = allow_flee
	copy.bgm_id = bgm_id
	copy.bgm_stream = bgm_stream
	copy.bgm_volume_db = bgm_volume_db
	copy._payload_valid = _payload_valid
	for e in enemies:
		if e is Dictionary:
			var norm := normalize_enemy_def(e)
			if bool(norm.get("ok", false)):
				copy.enemies.append(norm["enemy"] as Dictionary)
			else:
				copy._payload_valid = false
		else:
			copy._payload_valid = false
	for member in party:
		if member != null:
			copy.party.append(member.clone())
		else:
			copy._payload_valid = false
	for item_key in inventory:
		if not (item_key is String):
			copy._payload_valid = false
			continue
		var ik := String(item_key)
		if ik.is_empty() or ik.strip_edges() != ik:
			copy._payload_valid = false
			continue
		var cnt := _read_safe_int(inventory[item_key], -1)
		if cnt < 0 or cnt > WorldState.MAX_ITEM_STACK:
			copy._payload_valid = false
			continue
		copy.inventory[ik] = cnt
	for eff_key in item_effects:
		if not (eff_key is String):
			copy._payload_valid = false
			continue
		var ek := String(eff_key)
		if ek.is_empty() or ek.strip_edges() != ek:
			copy._payload_valid = false
			continue
		var eff_raw: Variant = item_effects[eff_key]
		if not (eff_raw is Dictionary):
			copy._payload_valid = false
			continue
		var ed := eff_raw as Dictionary
		var san_eff := LocationRecord.sanitize_json_value(ed, 0)
		if not bool(san_eff.get("ok", false)) or not (san_eff["value"] is Dictionary):
			copy._payload_valid = false
			continue
		var heal := _read_safe_int(ed.get("heal_hp", 0), -1)
		if heal < 0:
			copy._payload_valid = false
			continue
		copy.item_effects[ek] = san_eff["value"]
	for act in reward_actions:
		var san_act := _sanitize_story_action(act)
		if bool(san_act.get("ok", false)):
			copy.reward_actions.append(san_act["value"] as Dictionary)
		else:
			copy._payload_valid = false
	var san_meta := LocationRecord.sanitize_json_value(metadata, 0)
	if bool(san_meta.get("ok", false)) and (san_meta["value"] is Dictionary):
		copy.metadata = san_meta["value"]
	else:
		copy.metadata = {}
		copy._payload_valid = false
	return copy


static func _sanitize_story_action(act: Variant) -> Dictionary:
	if not (act is Dictionary):
		return {"ok": false}
	var d := act as Dictionary
	for k in d:
		if not (k is String):
			return {"ok": false}
		var ks := String(k)
		if ks != "action" and ks != "params":
			return {"ok": false}
	var name_raw: Variant = d.get("action", "")
	if not (name_raw is String):
		return {"ok": false}
	var name_str := String(name_raw)
	if name_str.is_empty() or name_str.strip_edges() != name_str:
		return {"ok": false}
	var params_raw: Variant = d.get("params", {})
	if not (params_raw is Dictionary):
		return {"ok": false}
	var san := LocationRecord.sanitize_json_value(params_raw, 0)
	if not bool(san.get("ok", false)) or not (san["value"] is Dictionary):
		return {"ok": false}
	return {
		"ok": true,
		"value": {
			"action": name_str,
			"params": san["value"] as Dictionary,
		},
	}


static func _is_valid_story_action(act: Variant) -> bool:
	return bool(_sanitize_story_action(act).get("ok", false))


static func _read_safe_int(value: Variant, fallback: int) -> int:
	if value is int:
		return int(value) if LocationRecord.is_safe_json_int(int(value)) else fallback
	if value is float:
		var f: float = value
		if is_nan(f) or is_inf(f) or floor(f) != f or absf(f) > float(LocationRecord.MAX_SAFE_JSON_INT):
			return fallback
		return int(f)
	return fallback
