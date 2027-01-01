# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name MinimalDuelBattleSession
extends BattleSession
## 第二套最小验证战斗实现：纯回合制对决（无实时弹幕阶段）。
## 复用相同的 BattleRequest / BattleResult / DamageFormulaPolicy / BattleSettlementPolicy 与 WorldState，
## 内置向后兼容的指令光标导航（初始默认选中索引 0 即 &"strike"，方向输入与虚拟摇杆滞回切换，确认执行当前项，取消可逃跑）。

var menu_nav_enter_threshold: float = 0.55
var menu_nav_exit_threshold: float = 0.25

var _last_action_log: String = ""
var _selected_action_index: int = 0
var _menu_axis_dir: Vector2i = Vector2i.ZERO
var _last_move_vec: Vector2 = Vector2.ZERO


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
	_selected_action_index = 0
	_menu_axis_dir = Vector2i.ZERO
	_last_move_vec = Vector2.ZERO
	return OK


func stop() -> void:
	_selected_action_index = 0
	_menu_axis_dir = Vector2i.ZERO
	_last_move_vec = Vector2.ZERO
	super.stop()


func halt_input() -> void:
	_menu_axis_dir = Vector2i.ZERO
	_last_move_vec = Vector2.ZERO


func get_last_action_log() -> String:
	return _last_action_log


## 只读查询当前光标选中的对决指令索引（与 get_duel_actions() 数组索引严格一致；非活动态返回 -1）。
func get_selected_action_index() -> int:
	var actions := get_duel_actions()
	if actions.is_empty():
		return -1
	return clampi(_selected_action_index, 0, actions.size() - 1)


## 只读查询当前可选对决指令列表（每项为只读副本字典）：
## - 索引 0 恒为 { "action_id": &"strike", "label": "STRIKE", "detail_id": "", "enabled": true }
## - 索引 1 为 { "action_id": &"guard", "label": "GUARD", "detail_id": "", "enabled": true }
## - 随后按 get_usable_item_ids() 字典序逐项列出可用物品：{ "action_id": &"item", "label": item_id, "detail_id": item_id, "count": int, "enabled": true }
## - 饶恕项：{ "action_id": &"spare", "label": "SPARE", "detail_id": "", "any_can_spare": bool, "enabled": true }
## - 若 is_flee_allowed() 为真，末项为 { "action_id": &"flee", "label": "FLEE", "detail_id": "", "enabled": true }。
func get_duel_actions() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not _active or _finished:
		return out
	out.append({
		"action_id": &"strike",
		"label": "STRIKE",
		"detail_id": "",
		"enabled": true,
	})
	out.append({
		"action_id": &"guard",
		"label": "GUARD",
		"detail_id": "",
		"enabled": true,
	})
	for item_id in get_usable_item_ids():
		out.append({
			"action_id": &"item",
			"label": item_id,
			"detail_id": item_id,
			"count": int(_inventory.get(item_id, 0)),
			"enabled": true,
		})
	var any_spare := false
	for idx in _get_alive_enemy_indices():
		if bool(_enemies[idx]["can_spare"]):
			any_spare = true
			break
	out.append({
		"action_id": &"spare",
		"label": "SPARE",
		"detail_id": "",
		"any_can_spare": any_spare,
		"enabled": true,
	})
	if is_flee_allowed():
		out.append({
			"action_id": &"flee",
			"label": "FLEE",
			"detail_id": "",
			"enabled": true,
		})
	return out


func handle_action_pressed(action: StringName) -> void:
	if not _active or _finished:
		return
	if action == InputActionService.ACTION_MOVE_LEFT or action == InputActionService.ACTION_MOVE_UP:
		_navigate_action(-1)
		return
	if action == InputActionService.ACTION_MOVE_RIGHT or action == InputActionService.ACTION_MOVE_DOWN:
		_navigate_action(1)
		return
	if action == InputActionService.ACTION_CONFIRM:
		_execute_selected_action()
		return
	if action == InputActionService.ACTION_CANCEL:
		if is_flee_allowed():
			submit_duel_action(&"flee")


func handle_move_vector_changed(vector: Vector2, input_service: InputActionService = null) -> void:
	_consume_menu_move_vector(vector, input_service)


func step_physics(_delta: float, input_service: InputActionService, can_control: bool) -> void:
	if not _active or _finished or not can_control:
		return
	if input_service != null and is_instance_valid(input_service):
		_consume_menu_move_vector(input_service.get_move_vector(), input_service)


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
			if not is_flee_allowed():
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

	_clamp_selected_action_index()
	return OK


func _navigate_action(delta: int) -> void:
	var actions := get_duel_actions()
	if actions.is_empty():
		return
	var cur := clampi(_selected_action_index, 0, actions.size() - 1)
	_selected_action_index = posmod(cur + delta, actions.size())


func _execute_selected_action() -> void:
	var actions := get_duel_actions()
	if actions.is_empty():
		return
	var idx := clampi(_selected_action_index, 0, actions.size() - 1)
	var chosen := actions[idx]
	var act_id := chosen["action_id"] as StringName
	var alive := _get_alive_enemy_indices()
	match act_id:
		&"strike":
			if not alive.is_empty():
				submit_duel_action(&"strike", alive[0])
		&"guard":
			submit_duel_action(&"guard", alive[0] if not alive.is_empty() else 0)
		&"item":
			submit_duel_action(&"item", 0, String(chosen.get("detail_id", "")))
		&"spare":
			submit_duel_action(&"spare", -1)
		&"flee":
			submit_duel_action(&"flee")


func _clamp_selected_action_index() -> void:
	var count := get_duel_actions().size()
	if count <= 0:
		_selected_action_index = 0
	else:
		_selected_action_index = clampi(_selected_action_index, 0, count - 1)


func _consume_menu_move_vector(vec: Vector2, input_service: InputActionService) -> void:
	_last_move_vec = vec if vec.is_finite() else Vector2.ZERO
	if not _active or _finished:
		return
	var next_dir := _compute_menu_axis_dir(_last_move_vec)
	if next_dir == _menu_axis_dir:
		return
	_menu_axis_dir = next_dir
	if next_dir != Vector2i.ZERO and not _is_digital_dir_pressed(input_service, next_dir):
		var delta := 1 if (next_dir.x > 0 or next_dir.y > 0) else -1
		_navigate_action(delta)


func _compute_menu_axis_dir(vec: Vector2) -> Vector2i:
	if not vec.is_finite():
		return Vector2i.ZERO
	var enter_t := clampf(menu_nav_enter_threshold, 0.1, 0.99)
	var exit_t := clampf(menu_nav_exit_threshold, 0.0, enter_t * 0.9)
	var orth_hyst := enter_t - exit_t
	var ax := absf(vec.x)
	var ay := absf(vec.y)

	if _menu_axis_dir != Vector2i.ZERO:
		if _menu_axis_dir.x != 0 and (vec.x * float(_menu_axis_dir.x)) > exit_t:
			if ay >= enter_t and ay >= ax + orth_hyst:
				return Vector2i(0, 1 if vec.y > 0.0 else -1)
			return _menu_axis_dir
		if _menu_axis_dir.y != 0 and (vec.y * float(_menu_axis_dir.y)) > exit_t:
			if ax >= enter_t and ax >= ay + orth_hyst:
				return Vector2i(1 if vec.x > 0.0 else -1, 0)
			return _menu_axis_dir

	if ax >= enter_t and ax >= ay:
		return Vector2i(1 if vec.x > 0.0 else -1, 0)
	if ay >= enter_t and ay > ax:
		return Vector2i(0, 1 if vec.y > 0.0 else -1)
	return Vector2i.ZERO


static func _is_digital_dir_pressed(input_service: InputActionService, dir: Vector2i) -> bool:
	if input_service == null or not is_instance_valid(input_service):
		return false
	if dir == Vector2i.LEFT:
		return input_service.is_action_pressed(InputActionService.ACTION_MOVE_LEFT)
	if dir == Vector2i.RIGHT:
		return input_service.is_action_pressed(InputActionService.ACTION_MOVE_RIGHT)
	if dir == Vector2i.UP:
		return input_service.is_action_pressed(InputActionService.ACTION_MOVE_UP)
	if dir == Vector2i.DOWN:
		return input_service.is_action_pressed(InputActionService.ACTION_MOVE_DOWN)
	return false
