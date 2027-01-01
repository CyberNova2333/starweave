# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name AuthoringRuntimeHelper
extends RefCounted
## L4 无状态创作运行期衔接辅助工具（纯静态函数，零全局状态，不修改 L0–L3 或 GameRuntime）。
## 坚持以 ContentRegistry 为单一真值源，使第一方内容与后续玩家内容包覆写自动走同一读取链路。


## 从 ContentRegistry "characters" 条目实例化全新 CharacterRecord（失败返回 null，与原资源彻底解耦）。
static func build_character_record(registry: ContentRegistry, character_id: String) -> CharacterRecord:
	if registry == null or character_id.is_empty() or not registry.has_entry("characters", character_id):
		return null
	var entry := registry.get_entry("characters", character_id)
	var parsed := CharacterRecord.from_dict(entry)
	if not bool(parsed.get("ok", false)):
		return null
	var rec := parsed["record"] as CharacterRecord
	if rec == null or rec.id != character_id:
		return null
	return rec


## 从 ContentRegistry "items" 条目自动推导战斗可用物品效果表（item_id -> effect_dict）。
## 兼容第一方 ItemResource 编译结果与玩家 datapack 覆写或新增的战斗物品定义。
static func derive_battle_item_effects(registry: ContentRegistry) -> Dictionary:
	var out: Dictionary = {}
	if registry == null:
		return out
	for item_id in registry.list_entry_ids("items"):
		var entry := registry.get_entry("items", item_id)
		var usable := false
		if entry.has("usable_in_battle"):
			if not (entry["usable_in_battle"] is bool):
				continue
			usable = bool(entry["usable_in_battle"])
		else:
			var probe_eff: Variant = entry.get("battle_effects", null)
			usable = (probe_eff is Dictionary) and not (probe_eff as Dictionary).is_empty()
		if not usable:
			continue
		var eff_raw: Variant = entry.get("battle_effects", {})
		if not (eff_raw is Dictionary):
			continue
		var san := LocationRecord.sanitize_json_value(eff_raw, 0)
		if not bool(san.get("ok", false)) or not (san["value"] is Dictionary):
			continue
		var clean_eff := san["value"] as Dictionary
		if clean_eff.has("heal_hp"):
			var heal := _as_safe_int(clean_eff["heal_hp"], -1)
			if heal < 0:
				continue
			clean_eff["heal_hp"] = heal
		out[item_id] = clean_eff
	return out


## 从 ContentRegistry "encounters" 与 "items" 组装单场 BattleRequest：
## - 自动推导战斗可用物品效果，并支持可选 item_effects_override 局部覆盖；
## - 自动按 bgm_id 从 bgm_streams（来自 AuthoringCompileResult.bgm_streams）或可选 bgm_resolver 回调解析 AudioStream；
## - 任何字段类型不合法或最终 BattleRequest.is_valid() 为 false 时安全返回 null。
static func build_battle_request(
	registry: ContentRegistry,
	encounter_id: String,
	bgm_streams: Dictionary = {},
	bgm_resolver: Callable = Callable(),
	item_effects_override: Dictionary = {}
) -> BattleRequest:
	if registry == null or encounter_id.is_empty() or not registry.has_entry("encounters", encounter_id):
		return null

	var enc := registry.get_entry("encounters", encounter_id)
	if enc.has("id") and (not (enc["id"] is String) or String(enc["id"]) != encounter_id):
		return null
	var enemies_raw: Variant = enc.get("enemies", null)
	if not (enemies_raw is Array) or (enemies_raw as Array).is_empty():
		return null

	var mode_id_res := _read_optional_string_name(enc, "battle_mode_id")
	var formula_id_res := _read_optional_string_name(enc, "damage_formula_id")
	var policy_id_res := _read_optional_string_name(enc, "settlement_policy_id")
	var bgm_id_res := _read_optional_string_name(enc, "bgm_id")
	if (
		not bool(mode_id_res["ok"])
		or not bool(formula_id_res["ok"])
		or not bool(policy_id_res["ok"])
		or not bool(bgm_id_res["ok"])
	):
		return null

	var allow_flee := true
	if enc.has("allow_flee"):
		if not (enc["allow_flee"] is bool):
			return null
		allow_flee = bool(enc["allow_flee"])

	var bgm_vol := 0.0
	if enc.has("bgm_volume_db"):
		var vol_raw: Variant = enc["bgm_volume_db"]
		if vol_raw is int:
			bgm_vol = float(vol_raw)
		elif vol_raw is float:
			var cf := LocationRecord.canonicalize_json_float(float(vol_raw))
			if not bool(cf.get("ok", false)):
				return null
			bgm_vol = float(cf["value"])
		else:
			return null

	var rewards_out: Array[Dictionary] = []
	if enc.has("reward_actions"):
		var rew_raw: Variant = enc["reward_actions"]
		if not (rew_raw is Array):
			return null
		for item in (rew_raw as Array):
			var san_act := _sanitize_story_action(item)
			if not bool(san_act["ok"]):
				return null
			rewards_out.append(san_act["value"] as Dictionary)

	var meta_out: Dictionary = {}
	if enc.has("metadata"):
		var meta_raw: Variant = enc["metadata"]
		if not (meta_raw is Dictionary):
			return null
		var san_meta := LocationRecord.sanitize_json_value(meta_raw, 0)
		if not bool(san_meta.get("ok", false)) or not (san_meta["value"] is Dictionary):
			return null
		meta_out = san_meta["value"] as Dictionary

	var req := BattleRequest.create(
		encounter_id,
		enemies_raw as Array,
		mode_id_res["value"] as StringName,
		formula_id_res["value"] as StringName,
		policy_id_res["value"] as StringName
	)
	req.allow_flee = allow_flee
	req.bgm_id = bgm_id_res["value"] as StringName
	req.bgm_volume_db = bgm_vol
	req.reward_actions = rewards_out
	req.metadata = meta_out

	if not req.bgm_id.is_empty():
		var resolved_stream_res := _resolve_bgm_stream(req.bgm_id, bgm_streams, bgm_resolver)
		if not bool(resolved_stream_res["ok"]):
			return null
		req.bgm_stream = resolved_stream_res["stream"] as AudioStream

	var effects := derive_battle_item_effects(registry)
	if not item_effects_override.is_empty():
		for k in item_effects_override:
			if not (k is String):
				return null
			var ks := String(k)
			if ks.is_empty() or ks.strip_edges() != ks:
				return null
			var v: Variant = item_effects_override[k]
			if not (v is Dictionary):
				return null
			var san_v := LocationRecord.sanitize_json_value(v, 0)
			if not bool(san_v.get("ok", false)) or not (san_v["value"] is Dictionary):
				return null
			effects[ks] = san_v["value"] as Dictionary
	req.item_effects = effects

	if not req.is_valid():
		return null
	return req


static func _read_optional_string_name(dict: Dictionary, key: String) -> Dictionary:
	if not dict.has(key):
		return {"ok": true, "value": &""}
	var raw: Variant = dict[key]
	if raw is StringName:
		var s := String(raw)
		if s.strip_edges() != s:
			return {"ok": false, "value": &""}
		return {"ok": true, "value": raw}
	if raw is String:
		var s := String(raw)
		if s.strip_edges() != s:
			return {"ok": false, "value": &""}
		return {"ok": true, "value": StringName(s)}
	return {"ok": false, "value": &""}


static func _resolve_bgm_stream(
	bgm_id: StringName,
	bgm_streams: Dictionary,
	bgm_resolver: Callable
) -> Dictionary:
	if bgm_streams.has(bgm_id):
		var found: Variant = bgm_streams[bgm_id]
		if typeof(found) == TYPE_NIL:
			return {"ok": true, "stream": null}
		if is_instance_valid(found) and found is AudioStream:
			return {"ok": true, "stream": found as AudioStream}
		return {"ok": false, "stream": null}
	var key_str := String(bgm_id)
	if bgm_streams.has(key_str):
		var found_s: Variant = bgm_streams[key_str]
		if typeof(found_s) == TYPE_NIL:
			return {"ok": true, "stream": null}
		if is_instance_valid(found_s) and found_s is AudioStream:
			return {"ok": true, "stream": found_s as AudioStream}
		return {"ok": false, "stream": null}
	if bgm_resolver.is_valid():
		var resolved: Variant = bgm_resolver.call(bgm_id)
		if typeof(resolved) == TYPE_NIL:
			return {"ok": true, "stream": null}
		if is_instance_valid(resolved) and resolved is AudioStream:
			return {"ok": true, "stream": resolved as AudioStream}
		return {"ok": false, "stream": null}
	return {"ok": true, "stream": null}


static func _sanitize_story_action(act: Variant) -> Dictionary:
	if not (act is Dictionary):
		return {"ok": false, "value": {}}
	var d := act as Dictionary
	for k in d:
		if not (k is String):
			return {"ok": false, "value": {}}
		var ks := String(k)
		if ks != "action" and ks != "params":
			return {"ok": false, "value": {}}
	var name_raw: Variant = d.get("action", "")
	if not (name_raw is String):
		return {"ok": false, "value": {}}
	var name_str := String(name_raw)
	if name_str.is_empty() or name_str.strip_edges() != name_str:
		return {"ok": false, "value": {}}
	var params_raw: Variant = d.get("params", {})
	if not (params_raw is Dictionary):
		return {"ok": false, "value": {}}
	var san := LocationRecord.sanitize_json_value(params_raw, 0)
	if not bool(san.get("ok", false)) or not (san["value"] is Dictionary):
		return {"ok": false, "value": {}}
	return {
		"ok": true,
		"value": {
			"action": name_str,
			"params": san["value"] as Dictionary,
		},
	}


static func _as_safe_int(value: Variant, fallback: int) -> int:
	if value is int:
		return int(value) if LocationRecord.is_safe_json_int(int(value)) else fallback
	if value is float:
		var f: float = value
		if is_nan(f) or is_inf(f) or floor(f) != f or absf(f) > float(LocationRecord.MAX_SAFE_JSON_INT):
			return fallback
		return int(f)
	return fallback
