# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name BattleSession
extends RefCounted
## L3 战斗玩法实现基类契约（RefCounted，可登记进 ImplementationSet 跨遭遇复用）。
## 每场战斗仅操作本地临时队伍/背包副本，在 container 中挂载并回收本场临时 arena 子树，
## 绝不直接改写权威 WorldState；结束后产出 BattleResult 交由 BattleRunner 统一结算。

var _active: bool = false
var _finished: bool = false
var _outcome: BattleResult.Outcome = BattleResult.Outcome.CANCELLED
var _request: BattleRequest = null
var _damage_formula: Object = null
var _mode_id: StringName = &""
var _arena_root: Node = null
var _expects_arena: bool = false

var _enemies: Array[Dictionary] = []
var _party: Array[CharacterRecord] = []
var _inventory: Dictionary = {}
var _consumed_items: Dictionary = {}
var _turns_elapsed: int = 0


func start(
	container: Node,
	request: BattleRequest,
	damage_formula: Object,
	mode_id: StringName = &""
) -> Error:
	if container == null or not is_instance_valid(container) or container.is_queued_for_deletion() or not container.is_inside_tree():
		return ERR_INVALID_PARAMETER
	if request == null or not request.is_valid():
		return ERR_INVALID_PARAMETER
	if damage_formula == null or not is_instance_valid(damage_formula):
		return ERR_INVALID_PARAMETER
	if damage_formula is RefCounted:
		if not DamageFormulaPolicy.is_valid_formula(damage_formula as RefCounted):
			return ERR_INVALID_PARAMETER
	elif not damage_formula.has_method("compute_damage"):
		return ERR_INVALID_PARAMETER
	if request.party.is_empty():
		return ERR_INVALID_DATA
	var has_alive_member := false
	for member in request.party:
		if member != null and member.hp > 0:
			has_alive_member = true
			break
	if not has_alive_member:
		return ERR_INVALID_DATA

	stop()
	_request = request.clone()
	if not _request.is_valid():
		stop()
		return ERR_INVALID_DATA
	_damage_formula = damage_formula
	_mode_id = mode_id
	_finished = false
	_outcome = BattleResult.Outcome.CANCELLED
	_turns_elapsed = 0
	_consumed_items = {}
	_inventory = _request.inventory.duplicate()
	_party.clear()
	for m in _request.party:
		_party.append(m.clone())

	_enemies.clear()
	for e in _request.enemies:
		var ec: Dictionary = LocationRecord.deep_clone_json_value(e)
		ec["spare_progress"] = int(ec["spare_threshold"]) if bool(ec["can_spare"]) else 0
		ec["spared"] = false
		ec["defeated"] = false
		_enemies.append(ec)

	_active = true
	return OK


func stop() -> void:
	halt_input()
	if _arena_root != null and is_instance_valid(_arena_root):
		_retire_node(_arena_root)
	_arena_root = null
	_expects_arena = false
	_active = false
	_damage_formula = null


func halt_input() -> void:
	pass


func step_physics(_delta: float, _input_service: InputActionService, _can_control: bool) -> void:
	pass


func handle_action_pressed(_action: StringName) -> void:
	pass


func handle_move_vector_changed(_vector: Vector2, _input_service: InputActionService = null) -> void:
	pass


func is_active() -> bool:
	return _active


func is_finished() -> bool:
	return _finished


func get_outcome() -> BattleResult.Outcome:
	return _outcome


func get_arena_root() -> Node:
	return _arena_root if (_arena_root != null and is_instance_valid(_arena_root) and not _arena_root.is_queued_for_deletion()) else null


func is_arena_alive() -> bool:
	if not _expects_arena:
		return true
	return (
		_arena_root != null
		and is_instance_valid(_arena_root)
		and not _arena_root.is_queued_for_deletion()
		and _arena_root.is_inside_tree()
	)


func get_turns_elapsed() -> int:
	return _turns_elapsed


func get_enemies_snapshot() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e in _enemies:
		out.append(LocationRecord.deep_clone_json_value(e))
	return out


func get_party_snapshot() -> Array[CharacterRecord]:
	var out: Array[CharacterRecord] = []
	for m in _party:
		out.append(m.clone())
	return out


func get_inventory_snapshot() -> Dictionary:
	return LocationRecord.deep_clone_json_value(_inventory)


## 只读查询当前战斗是否允许逃跑（纯只读、零副作用）。
func is_flee_allowed() -> bool:
	return _active and _request != null and _request.allow_flee


## 只读查询本场战斗背包中剩余数量 > 0 且配置了有效战斗效果的物品 ID（稳定字典序）。
func get_usable_item_ids() -> PackedStringArray:
	if not _active or _request == null:
		return PackedStringArray()
	var keys: Array[String] = []
	for k in _inventory:
		var ks := String(k)
		if int(_inventory[k]) > 0 and _request.item_effects.has(ks):
			keys.append(ks)
	keys.sort()
	return PackedStringArray(keys)


func build_result() -> BattleResult:
	var enc_id := _request.encounter_id if _request != null else ""
	var res := BattleResult.create(enc_id, _outcome, _mode_id)
	for m in _party:
		res.party_hp[m.id] = clampi(m.hp, 0, m.max_hp)
	res.consumed_items = _consumed_items.duplicate()
	res.turns_elapsed = _turns_elapsed

	var defeated_ids: Array[String] = []
	var spared_ids: Array[String] = []
	var total_xp := 0
	var total_gold := 0
	for e in _enemies:
		var eid := String(e["id"])
		if bool(e["defeated"]):
			defeated_ids.append(eid)
			var xp_add := int(e["exp_reward"])
			total_xp = mini(LocationRecord.MAX_SAFE_JSON_INT, total_xp + maxi(0, xp_add))
			var g_add := int(e["gold_reward"])
			total_gold = mini(WorldState.MAX_ITEM_STACK, total_gold + maxi(0, g_add))
		elif bool(e["spared"]):
			spared_ids.append(eid)
			var sg_add := int(e["gold_reward"])
			total_gold = mini(WorldState.MAX_ITEM_STACK, total_gold + maxi(0, sg_add))
	res.defeated_enemy_ids = PackedStringArray(defeated_ids)
	res.spared_enemy_ids = PackedStringArray(spared_ids)
	if _outcome == BattleResult.Outcome.VICTORY or _outcome == BattleResult.Outcome.SPARED:
		res.xp_gained = total_xp
		res.gold_gained = total_gold
		if _request != null:
			for act in _request.reward_actions:
				var san_act := BattleRequest._sanitize_story_action(act)
				if bool(san_act.get("ok", false)):
					res.story_actions.append(san_act["value"] as Dictionary)
	return res


func _compute_damage_safe(context: Dictionary) -> Dictionary:
	if _damage_formula == null or not is_instance_valid(_damage_formula) or not _damage_formula.has_method("compute_damage"):
		return {"ok": false, "damage": 0, "is_critical": false}
	var raw: Variant = _damage_formula.call("compute_damage", context)
	if not (raw is Dictionary):
		return {"ok": false, "damage": 0, "is_critical": false}
	var dict := raw as Dictionary
	if not bool(dict.get("ok", false)):
		return {"ok": false, "damage": 0, "is_critical": false}
	var dmg_raw: Variant = dict.get("damage", -1)
	var dmg := -1
	if dmg_raw is int:
		dmg = int(dmg_raw)
	elif dmg_raw is float:
		var f := float(dmg_raw)
		if not is_nan(f) and not is_inf(f) and floor(f) == f and f >= 0.0 and f <= float(DamageFormulaPolicy.MAX_DAMAGE_VALUE):
			dmg = int(f)
	if dmg < 0 or dmg > DamageFormulaPolicy.MAX_DAMAGE_VALUE:
		return {"ok": false, "damage": 0, "is_critical": false}
	return {
		"ok": true,
		"damage": dmg,
		"is_critical": bool(dict.get("is_critical", false)),
	}


func _get_first_alive_party_index() -> int:
	for i in range(_party.size()):
		if _party[i].hp > 0:
			return i
	return -1


func _get_party_attack() -> int:
	var idx := _get_first_alive_party_index()
	if idx < 0:
		return 0
	var member := _party[idx]
	var raw: Variant = member.stats.get("atk", 10)
	if raw is int or raw is float:
		var f := float(raw)
		if not is_nan(f) and not is_inf(f) and f >= 0.0:
			if f >= float(DamageFormulaPolicy.MAX_DAMAGE_VALUE):
				return DamageFormulaPolicy.MAX_DAMAGE_VALUE
			return mini(int(round(f)), DamageFormulaPolicy.MAX_DAMAGE_VALUE)
	return 10


func _get_party_defense() -> int:
	var idx := _get_first_alive_party_index()
	if idx < 0:
		return 0
	var member := _party[idx]
	var raw: Variant = member.stats.get("def", 0)
	if raw is int or raw is float:
		var f := float(raw)
		if not is_nan(f) and not is_inf(f) and f >= 0.0:
			if f >= float(DamageFormulaPolicy.MAX_DAMAGE_VALUE):
				return DamageFormulaPolicy.MAX_DAMAGE_VALUE
			return mini(int(round(f)), DamageFormulaPolicy.MAX_DAMAGE_VALUE)
	return 0


func _get_alive_enemy_indices() -> Array[int]:
	var indices: Array[int] = []
	for i in range(_enemies.size()):
		if not bool(_enemies[i]["defeated"]) and not bool(_enemies[i]["spared"]):
			indices.append(i)
	return indices


func _apply_enemy_damage(enemy_index: int, damage: int) -> void:
	if enemy_index < 0 or enemy_index >= _enemies.size():
		return
	var e := _enemies[enemy_index]
	if bool(e["defeated"]) or bool(e["spared"]):
		return
	var next_hp := maxi(0, int(e["hp"]) - maxi(0, damage))
	e["hp"] = next_hp
	if next_hp <= 0:
		e["defeated"] = true


func _apply_party_damage(damage: int, target_party_index: int = -1) -> void:
	var idx := target_party_index
	if idx < 0 or idx >= _party.size() or _party[idx].hp <= 0:
		idx = _get_first_alive_party_index()
	if idx < 0:
		_finish_with_outcome(BattleResult.Outcome.DEFEATED)
		return
	var member := _party[idx]
	member.hp = maxi(0, member.hp - maxi(0, damage))
	if _get_first_alive_party_index() < 0:
		_finish_with_outcome(BattleResult.Outcome.DEFEATED)


func _use_item_in_battle(item_id: String, target_party_index: int = 0) -> Error:
	var clean_id := item_id.strip_edges()
	if clean_id.is_empty() or clean_id != item_id:
		return ERR_INVALID_PARAMETER
	if _request == null or not _request.item_effects.has(clean_id):
		return ERR_UNAVAILABLE
	var current_count := int(_inventory.get(clean_id, 0))
	if current_count <= 0:
		return ERR_DOES_NOT_EXIST
	var idx := target_party_index
	if idx < 0 or idx >= _party.size():
		idx = _get_first_alive_party_index()
	if idx < 0:
		return ERR_UNAVAILABLE
	var next_count := current_count - 1
	if next_count == 0:
		_inventory.erase(clean_id)
	else:
		_inventory[clean_id] = next_count
	_consumed_items[clean_id] = int(_consumed_items.get(clean_id, 0)) + 1

	var heal_hp := 0
	if _request != null and _request.item_effects.has(clean_id):
		var eff: Variant = _request.item_effects[clean_id]
		if eff is Dictionary:
			heal_hp = maxi(0, BattleRequest._read_safe_int((eff as Dictionary).get("heal_hp", 0), 0))
	if heal_hp > 0:
		var member := _party[idx]
		member.hp = clampi(member.hp + heal_hp, 0, member.max_hp)
	return OK


func _check_enemies_cleared() -> bool:
	if not _get_alive_enemy_indices().is_empty():
		return false
	var any_defeated := false
	for e in _enemies:
		if bool(e["defeated"]):
			any_defeated = true
			break
	_finish_with_outcome(BattleResult.Outcome.VICTORY if any_defeated else BattleResult.Outcome.SPARED)
	return true


func _finish_with_outcome(outcome: BattleResult.Outcome) -> void:
	_finished = true
	_outcome = outcome


static func _retire_node(node: Variant) -> void:
	if not is_instance_valid(node) or not (node is Node):
		return
	var n := node as Node
	var parent := n.get_parent()
	if parent != null:
		parent.remove_child(n)
	if is_instance_valid(n) and not n.is_queued_for_deletion():
		n.queue_free()
