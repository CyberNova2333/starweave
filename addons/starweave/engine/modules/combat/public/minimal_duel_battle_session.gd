# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name MinimalDuelBattleSession
extends BattleSession
## 第二套最小验证战斗实现：纯回合制对决（无实时弹幕阶段）。
## 复用相同的 BattleRequest / BattleResult / DamageFormulaPolicy / BattleSettlementPolicy 与 WorldState，
## 用于验证同一游戏可逐场遭遇替换完全不同的战斗规则。

var _last_action_log: String = ""


func start(
	container: Node,
	request: BattleRequest,
	damage_formula: Object,
	mode_id: StringName = &""
) -> Error:
	var err := super.start(container, request, damage_formula, mode_id)
	if err != OK:
		return err
	var arena := Node2D.new()
	arena.name = "MinimalDuelArena"
	container.add_child(arena)
	if not is_instance_valid(arena) or arena.is_queued_for_deletion() or not arena.is_inside_tree():
		_retire_node(arena)
		stop()
		return ERR_UNAVAILABLE
	_arena_root = arena
	_expects_arena = true
	_last_action_log = ""
	return OK


func get_last_action_log() -> String:
	return _last_action_log


func handle_action_pressed(action: StringName) -> void:
	if not _active or _finished:
		return
	if action == InputActionService.ACTION_CONFIRM:
		var alive := _get_alive_enemy_indices()
		if not alive.is_empty():
			submit_duel_action(&"strike", alive[0])
	elif action == InputActionService.ACTION_CANCEL:
		if _request != null and _request.allow_flee:
			submit_duel_action(&"flee")


## 提交最小回合对决指令：&"strike" / &"guard" / &"item" / &"spare" / &"flee"。
func submit_duel_action(action_id: StringName, target_index: int = 0, item_id: String = "") -> Error:
	if not _active or _finished:
		return ERR_UNAVAILABLE
	var guarding := false
	match action_id:
		&"strike":
			if target_index < 0 or target_index >= _enemies.size() or bool(_enemies[target_index]["defeated"]) or bool(_enemies[target_index]["spared"]):
				return ERR_DOES_NOT_EXIST
			var enemy := _enemies[target_index]
			var dmg_res := _compute_damage_safe({
				"kind": "player_attack",
				"atk": _get_party_attack(),
				"def": int(enemy["def"]),
				"multiplier": 1.0,
				"min_damage": 1,
				"guarding": false,
			})
			if not bool(dmg_res["ok"]):
				return ERR_INVALID_DATA
			var dmg := int(dmg_res["damage"])
			_apply_enemy_damage(target_index, dmg)
			_last_action_log = "strike:%s:%d" % [String(enemy["id"]), dmg]
		&"guard":
			guarding = true
			var alive := _get_alive_enemy_indices()
			if target_index >= 0 and target_index < _enemies.size() and not bool(_enemies[target_index]["defeated"]) and not bool(_enemies[target_index]["spared"]):
				var e := _enemies[target_index]
				e["spare_progress"] = int(e["spare_progress"]) + 1
				if int(e["spare_progress"]) >= int(e["spare_threshold"]):
					e["can_spare"] = true
			elif not alive.is_empty():
				var e0 := _enemies[alive[0]]
				e0["spare_progress"] = int(e0["spare_progress"]) + 1
				if int(e0["spare_progress"]) >= int(e0["spare_threshold"]):
					e0["can_spare"] = true
			_last_action_log = "guard"
		&"item":
			var item_err := _use_item_in_battle(item_id, target_index)
			if item_err != OK:
				return item_err
			_last_action_log = "item:%s" % item_id
		&"spare":
			if target_index < 0:
				for i in _get_alive_enemy_indices():
					if bool(_enemies[i]["can_spare"]):
						_enemies[i]["spared"] = true
			else:
				if target_index >= _enemies.size() or bool(_enemies[target_index]["defeated"]) or bool(_enemies[target_index]["spared"]):
					return ERR_DOES_NOT_EXIST
				if bool(_enemies[target_index]["can_spare"]):
					_enemies[target_index]["spared"] = true
			_last_action_log = "spare"
		&"flee":
			if _request == null or not _request.allow_flee:
				return ERR_UNAUTHORIZED
			_last_action_log = "flee"
			_finish_with_outcome(BattleResult.Outcome.FLED)
			return OK
		_:
			return ERR_INVALID_PARAMETER

	_turns_elapsed += 1
	if _check_enemies_cleared():
		return OK

	# 存活敌人依次反击，防御姿态减伤
	for i in _get_alive_enemy_indices():
		var enemy := _enemies[i]
		var counter_res := _compute_damage_safe({
			"kind": "enemy_strike",
			"atk": int(enemy["atk"]),
			"def": _get_party_defense(),
			"multiplier": 1.0,
			"min_damage": 1,
			"guarding": guarding,
		})
		var counter_dmg := int(counter_res["damage"]) if bool(counter_res["ok"]) else 1
		_apply_party_damage(counter_dmg)
		if _finished:
			return OK
	return OK
