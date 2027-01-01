# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name EncounterResource
extends Resource
## L4 第一方战斗遭遇定义资源（复用 EnemyResource，编译时展开敌人数组至 ContentRegistry "encounters" 条目）。

## 稳定遭遇 ID（须满足 namespace:local_id，例如 "base:meadow_slime"）。
@export var id: String = ""
@export var display_name: String = ""
## 留空则使用 BattleRunner 默认战斗玩法；可指定如 &"minimal_duel"。
@export var battle_mode_id: StringName = &""
@export var damage_formula_id: StringName = &""
@export var settlement_policy_id: StringName = &""
@export var allow_flee: bool = true
@export var enemies: Array[EnemyResource] = []
@export var reward_actions: Array[ActionCallResource] = []

@export_group("Audio")
@export var bgm_id: StringName = &""
@export var bgm_stream: AudioStream = null
@export var bgm_volume_db: float = 0.0

@export_group("Metadata")
@export var metadata: Dictionary = {}


## 单向编译为两部分：纯 JSON 遭遇定义（进入 base_definitions["encounters"]）与可选 bgm_id -> AudioStream 绑定。
func compile_entry(
	diagnostics: Array[Dictionary],
	field_prefix: String = "",
	action_catalog: ActionCatalog = null,
	refs: Dictionary = {}
) -> Dictionary:
	var res_path := resource_path
	var prefix := (field_prefix + ".") if not field_prefix.is_empty() else ""
	var ok := true

	if not AuthoringCompileResult.is_valid_scoped_id(id):
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": id,
			"field": prefix + "id",
			"code": "INVALID_SCOPED_ID",
			"message": "遭遇 id 必须满足 namespace:local_id 格式：%s" % id,
		})
		ok = false

	for pair in [
		["battle_mode_id", String(battle_mode_id)],
		["damage_formula_id", String(damage_formula_id)],
		["settlement_policy_id", String(settlement_policy_id)],
		["bgm_id", String(bgm_id)],
	]:
		var fname := String(pair[0])
		var fval := String(pair[1])
		if fval.strip_edges() != fval:
			diagnostics.append({
				"resource_path": res_path,
				"entry_id": id,
				"field": prefix + fname,
				"code": "INVALID_IDENTIFIER",
				"message": "%s 不得包含前后空白。" % fname,
			})
			ok = false

	var vol_canon := LocationRecord.canonicalize_json_float(bgm_volume_db)
	if not bool(vol_canon.get("ok", false)):
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": id,
			"field": prefix + "bgm_volume_db",
			"code": "INVALID_BGM_VOLUME_DB",
			"message": "bgm_volume_db 必须为有限浮点数。",
		})
		ok = false

	if bgm_stream != null and String(bgm_id).is_empty():
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": id,
			"field": prefix + "bgm_id",
			"code": "BGM_STREAM_WITHOUT_ID",
			"message": "配置了 bgm_stream 时必须同时填写非空 bgm_id，便于战斗音乐快照识别与交接。",
		})
		ok = false

	var compiled_enemies: Array = []
	var seen_enemy_ids: Dictionary = {}
	if enemies.is_empty():
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": id,
			"field": prefix + "enemies",
			"code": "EMPTY_ENCOUNTER_ENEMIES",
			"message": "遭遇至少需要配置 1 个敌人。",
		})
		ok = false
	else:
		for idx in range(enemies.size()):
			var enemy_res := enemies[idx]
			var e_field := "%senemies[%d]" % [prefix, idx]
			if enemy_res == null:
				diagnostics.append({
					"resource_path": res_path,
					"entry_id": id,
					"field": e_field,
					"code": "NULL_ENCOUNTER_ENEMY",
					"message": "遭遇敌人 enemies[%d] 为空。" % idx,
				})
				ok = false
				continue
			var e_res := enemy_res.compile_to_enemy_dict(diagnostics, res_path, id, e_field)
			if not bool(e_res["ok"]):
				ok = false
				continue
			var enemy_dict := e_res["value"] as Dictionary
			var eid := String(enemy_dict["id"])
			if seen_enemy_ids.has(eid):
				diagnostics.append({
					"resource_path": res_path,
					"entry_id": id,
					"field": e_field + ".id",
					"code": "DUPLICATE_ENCOUNTER_ENEMY_ID",
					"message": "遭遇 %s 中存在重复敌人 id：%s；同一场遭遇的每位敌人必须拥有唯一 id。" % [id, eid],
				})
				ok = false
				continue
			seen_enemy_ids[eid] = true
			compiled_enemies.append(enemy_dict)

	var compiled_rewards: Array = []
	for idx in range(reward_actions.size()):
		var act := reward_actions[idx]
		var a_field := "%sreward_actions[%d]" % [prefix, idx]
		if act == null:
			diagnostics.append({
				"resource_path": res_path,
				"entry_id": id,
				"field": a_field,
				"code": "NULL_ACTION_CALL",
				"message": "遭遇奖励动作 reward_actions[%d] 为空。" % idx,
			})
			ok = false
			continue
		var a_res := act.compile_to_dict(diagnostics, res_path, id, a_field, action_catalog, refs)
		if not bool(a_res["ok"]):
			ok = false
		else:
			compiled_rewards.append(a_res["value"])

	var san_meta := LocationRecord.sanitize_json_value(metadata, 0)
	if not bool(san_meta.get("ok", false)) or not (san_meta["value"] is Dictionary):
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": id,
			"field": prefix + "metadata",
			"code": "INVALID_METADATA",
			"message": "metadata 必须为纯 JSON 兼容字典。",
		})
		ok = false

	if not ok:
		return {"ok": false}

	# 使用 L3 BattleRequest 契约做最终真值检验，杜绝编译成功但运行期被拒
	var probe := BattleRequest.create(
		id,
		compiled_enemies,
		battle_mode_id,
		damage_formula_id,
		settlement_policy_id
	)
	probe.allow_flee = allow_flee
	probe.bgm_id = bgm_id
	probe.bgm_volume_db = float(vol_canon["value"])
	for r_act in compiled_rewards:
		probe.reward_actions.append(r_act as Dictionary)
	probe.metadata = san_meta["value"] as Dictionary
	if not probe.is_valid():
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": id,
			"field": field_prefix if not field_prefix.is_empty() else "encounter",
			"code": "INVALID_ENCOUNTER_DEFINITION",
			"message": "遭遇定义未通过 L3 BattleRequest.is_valid() 校验。",
		})
		return {"ok": false}

	var bgm_binding: Dictionary = {}
	if bgm_stream != null:
		bgm_binding = {
			"bgm_id": bgm_id,
			"stream": bgm_stream,
		}

	return {
		"ok": true,
		"definition": {
			"id": id,
			"display_name": display_name if not display_name.is_empty() else id,
			"battle_mode_id": String(battle_mode_id),
			"damage_formula_id": String(damage_formula_id),
			"settlement_policy_id": String(settlement_policy_id),
			"allow_flee": allow_flee,
			"enemies": compiled_enemies,
			"reward_actions": compiled_rewards,
			"bgm_id": String(bgm_id),
			"bgm_volume_db": vol_canon["value"],
			"metadata": san_meta["value"] as Dictionary,
		},
		"bgm_binding": bgm_binding,
	}
