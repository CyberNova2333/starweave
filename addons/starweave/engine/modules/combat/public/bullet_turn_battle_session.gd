# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name BulletTurnBattleSession
extends BattleSession
## 默认战斗玩法实现：Undertale / UTY 风格多敌人实时弹幕回合战斗。
## 完整实现「玩家行动菜单 (FIGHT/ACT/ITEM/MERCY) -> 敌人对白 -> 实时心魂弹幕躲避 -> 回合清理」四阶段循环；
## 菜单导航与心魂移动全部通过 L2 统一逻辑动作驱动，后台或上层焦点遮挡时冻结弹幕计时与心魂位置。

enum Phase {
	PLAYER_MENU = 0,
	ENEMY_DIALOGUE = 1,
	BULLET_PHASE = 2,
	TURN_CLEANUP = 3,
	FINISHED = 4,
}

enum Command {
	FIGHT = 0,
	ACT = 1,
	ITEM = 2,
	MERCY = 3,
}

var arena_rect: Rect2 = Rect2(-80.0, -50.0, 160.0, 100.0)
var soul_speed: float = 150.0
var soul_radius: float = 6.0
var bullet_radius: float = 5.0
var bullet_speed: float = 95.0
var bullet_phase_duration_sec: float = 1.6
var bullet_spawn_interval_sec: float = 0.4
var invuln_duration_sec: float = 0.6
var menu_nav_enter_threshold: float = 0.55
var menu_nav_exit_threshold: float = 0.25

var _phase: Phase = Phase.FINISHED
var _menu_command: Command = Command.FIGHT
var _menu_in_submenu: bool = false
var _submenu_index: int = 0
var _menu_axis_dir: Vector2i = Vector2i.ZERO
var _last_move_vec: Vector2 = Vector2.ZERO

var _soul_node: Node2D = null
var _bullets_root: Node2D = null
var _active_bullets: Array[Dictionary] = [] # { "node": Node2D, "vel": Vector2, "atk": int }
var _bullet_elapsed: float = 0.0
var _spawn_accum: float = 0.0
var _wave_seq: int = 0
var _invuln_remaining: float = 0.0

var _dialogue_queue: Array[Dictionary] = [] # { "speaker_id": String, "text": String }
var _dialogue_index: int = 0
var _last_action_feedback: String = ""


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
	arena.name = "BulletBattleArena"
	var soul := Node2D.new()
	soul.name = "PlayerSoul"
	soul.position = arena_rect.get_center()
	arena.add_child(soul)
	var bullets_root := Node2D.new()
	bullets_root.name = "Bullets"
	arena.add_child(bullets_root)
	container.add_child(arena)
	if (
		not is_instance_valid(arena)
		or arena.is_queued_for_deletion()
		or not arena.is_inside_tree()
		or not is_instance_valid(soul)
		or soul.is_queued_for_deletion()
		or not is_instance_valid(bullets_root)
		or bullets_root.is_queued_for_deletion()
	):
		_retire_node(arena)
		stop()
		return ERR_UNAVAILABLE

	_arena_root = arena
	_expects_arena = true
	_soul_node = soul
	_bullets_root = bullets_root
	_active_bullets.clear()
	_dialogue_queue.clear()
	_dialogue_index = 0
	_last_action_feedback = ""
	_bullet_elapsed = 0.0
	_spawn_accum = 0.0
	_wave_seq = 0
	_invuln_remaining = 0.0
	_menu_command = Command.FIGHT
	_menu_in_submenu = false
	_submenu_index = 0
	_menu_axis_dir = Vector2i.ZERO
	_last_move_vec = Vector2.ZERO
	_phase = Phase.PLAYER_MENU
	return OK


func stop() -> void:
	_clear_bullets()
	_soul_node = null
	_bullets_root = null
	_dialogue_queue.clear()
	_dialogue_index = 0
	_menu_axis_dir = Vector2i.ZERO
	_last_move_vec = Vector2.ZERO
	_phase = Phase.FINISHED
	super.stop()


func halt_input() -> void:
	_menu_axis_dir = Vector2i.ZERO
	_last_move_vec = Vector2.ZERO


func is_arena_alive() -> bool:
	if not super.is_arena_alive():
		return false
	return (
		_soul_node != null
		and is_instance_valid(_soul_node)
		and not _soul_node.is_queued_for_deletion()
		and _soul_node.is_inside_tree()
		and _bullets_root != null
		and is_instance_valid(_bullets_root)
		and not _bullets_root.is_queued_for_deletion()
		and _bullets_root.is_inside_tree()
	)


func get_phase() -> Phase:
	return _phase


func get_selected_command() -> Command:
	return _menu_command


func is_in_submenu() -> bool:
	return _menu_in_submenu


func get_submenu_index() -> int:
	return _submenu_index


## 供鼠标/触控战斗界面直接选择合法主指令并可选展开对应子菜单，不消耗回合亦不触发结算。
func select_command(command: Command, open_submenu: bool = false) -> Error:
	if not _active or _finished:
		return ERR_UNAVAILABLE
	if _phase != Phase.PLAYER_MENU:
		return ERR_BUSY
	if (
		command != Command.FIGHT
		and command != Command.ACT
		and command != Command.ITEM
		and command != Command.MERCY
	):
		return ERR_INVALID_PARAMETER
	_menu_command = command
	_menu_in_submenu = open_submenu
	_submenu_index = 0
	return OK


func get_soul_position() -> Vector2:
	if _soul_node != null and is_instance_valid(_soul_node):
		return _soul_node.position
	return Vector2.ZERO


func get_arena_rect() -> Rect2:
	return arena_rect


func get_active_bullet_count() -> int:
	return _active_bullets.size()


## 只读查询当前所有存活弹幕相对于场地原点的局部坐标（用于外部表现层绘制，不暴露内部节点引用）。
func get_active_bullet_positions() -> PackedVector2Array:
	var positions := PackedVector2Array()
	if not _active or _phase != Phase.BULLET_PHASE:
		return positions
	for entry in _active_bullets:
		var b_node: Variant = entry.get("node", null)
		if is_instance_valid(b_node) and (b_node is Node2D):
			positions.append((b_node as Node2D).position)
	return positions


## 只读查询当前主指令（get_selected_command）对应的子菜单选项列表（数组索引与 get_submenu_index 严格一致）：
## - FIGHT / ACT：{ "kind": "enemy", "id": String, "label": String, "target_index": int, "hp": int, "max_hp": int, "can_spare": bool, "act_label": String, "enabled": true }
## - ITEM：{ "kind": "item", "id": String, "label": String, "count": int, "enabled": true }
## - MERCY：索引 0 为 { "kind": "mercy", "id": "spare", "label": "SPARE", "any_can_spare": bool, "enabled": true }；
##   若 is_flee_allowed() 为真，索引 1 为 { "kind": "mercy", "id": "flee", "label": "FLEE", "enabled": true }。
func get_submenu_options() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not _active or _finished:
		return out
	match _menu_command:
		Command.FIGHT, Command.ACT:
			for enemy_idx in _get_alive_enemy_indices():
				var e := _enemies[enemy_idx]
				var eid := String(e["id"])
				var disp := String(e.get("display_name", eid))
				if disp.is_empty():
					disp = eid
				var act_label := "Check"
				var acts: Array = e.get("acts", []) as Array
				if not acts.is_empty():
					var first_act := acts[0] as Dictionary
					var al := String(first_act.get("label", first_act.get("id", "Check")))
					if not al.is_empty():
						act_label = al
				out.append({
					"kind": "enemy",
					"id": eid,
					"label": disp,
					"target_index": enemy_idx,
					"hp": int(e["hp"]),
					"max_hp": int(e["max_hp"]),
					"can_spare": bool(e["can_spare"]),
					"act_label": act_label,
					"enabled": true,
				})
		Command.ITEM:
			for item_id in get_usable_item_ids():
				out.append({
					"kind": "item",
					"id": item_id,
					"label": item_id,
					"count": int(_inventory.get(item_id, 0)),
					"enabled": true,
				})
		Command.MERCY:
			var any_spare := false
			for enemy_idx in _get_alive_enemy_indices():
				if bool(_enemies[enemy_idx]["can_spare"]):
					any_spare = true
					break
			out.append({
				"kind": "mercy",
				"id": "spare",
				"label": "SPARE",
				"any_can_spare": any_spare,
				"enabled": true,
			})
			if is_flee_allowed():
				out.append({
					"kind": "mercy",
					"id": "flee",
					"label": "FLEE",
					"enabled": true,
				})
	return out


func get_invulnerability_remaining() -> float:
	return _invuln_remaining


func get_current_dialogue() -> Dictionary:
	if _phase != Phase.ENEMY_DIALOGUE or _dialogue_index < 0 or _dialogue_index >= _dialogue_queue.size():
		return {}
	return (_dialogue_queue[_dialogue_index] as Dictionary).duplicate(true)


func get_last_action_feedback() -> String:
	return _last_action_feedback


func handle_action_pressed(action: StringName) -> void:
	if not _active or _finished:
		return
	if _phase == Phase.ENEMY_DIALOGUE:
		if action == InputActionService.ACTION_CONFIRM:
			advance_dialogue()
		return
	if _phase != Phase.PLAYER_MENU:
		return

	if action == InputActionService.ACTION_MOVE_LEFT:
		_navigate_menu_direction(Vector2i.LEFT)
		return
	if action == InputActionService.ACTION_MOVE_RIGHT:
		_navigate_menu_direction(Vector2i.RIGHT)
		return
	if action == InputActionService.ACTION_MOVE_UP:
		_navigate_menu_direction(Vector2i.UP)
		return
	if action == InputActionService.ACTION_MOVE_DOWN:
		_navigate_menu_direction(Vector2i.DOWN)
		return

	if not _menu_in_submenu:
		if action == InputActionService.ACTION_CONFIRM:
			_menu_in_submenu = true
			_submenu_index = 0
		return

	if action == InputActionService.ACTION_CANCEL:
		_menu_in_submenu = false
		_submenu_index = 0
		return

	var options_count := _get_submenu_option_count()
	if options_count <= 0:
		if action == InputActionService.ACTION_CONFIRM:
			_menu_in_submenu = false
		return
	if action == InputActionService.ACTION_CONFIRM:
		_execute_submenu_selection()


func handle_move_vector_changed(vector: Vector2, input_service: InputActionService = null) -> void:
	_consume_menu_move_vector(vector, input_service)


## 确定性提交玩家本回合指令（便于界面直接绑定与无头测试精确验证）。
func submit_player_action(
	command: Command,
	target_index: int = 0,
	detail_id: String = "",
	timing_multiplier: float = 1.0
) -> Error:
	if not _active or _finished:
		return ERR_UNAVAILABLE
	if _phase != Phase.PLAYER_MENU:
		return ERR_BUSY
	if is_nan(timing_multiplier) or is_inf(timing_multiplier) or timing_multiplier < 0.0 or timing_multiplier > 10.0:
		return ERR_INVALID_PARAMETER

	_menu_in_submenu = false
	_submenu_index = 0

	match command:
		Command.FIGHT:
			if not _is_enemy_alive(target_index):
				return ERR_DOES_NOT_EXIST
			var enemy := _enemies[target_index]
			var dmg_res := _compute_damage_safe({
				"kind": "player_attack",
				"atk": _get_party_attack(),
				"def": int(enemy["def"]),
				"multiplier": timing_multiplier,
				"min_damage": 1,
				"guarding": false,
			})
			if not bool(dmg_res["ok"]):
				return ERR_INVALID_DATA
			var dmg := int(dmg_res["damage"])
			_apply_enemy_damage(target_index, dmg)
			_last_action_feedback = "hit:%s:%d" % [String(enemy["id"]), dmg]
			if _check_enemies_cleared():
				_phase = Phase.FINISHED
				return OK
			_enter_enemy_dialogue()
			return OK

		Command.ACT:
			if not _is_enemy_alive(target_index):
				return ERR_DOES_NOT_EXIST
			var enemy := _enemies[target_index]
			var acts: Array = enemy["acts"] as Array
			var chosen_act: Dictionary = {}
			if not detail_id.is_empty():
				for raw_a in acts:
					var ad := raw_a as Dictionary
					if String(ad["id"]) == detail_id:
						chosen_act = ad
						break
				if chosen_act.is_empty():
					return ERR_DOES_NOT_EXIST
			elif not acts.is_empty():
				chosen_act = acts[0] as Dictionary
			else:
				chosen_act = {"id": "check", "spare_delta": 1, "response": ""}
			var next_prog := int(enemy["spare_progress"]) + int(chosen_act["spare_delta"])
			enemy["spare_progress"] = next_prog
			if next_prog >= int(enemy["spare_threshold"]):
				enemy["can_spare"] = true
			_last_action_feedback = String(chosen_act.get("response", ""))
			_enter_enemy_dialogue()
			return OK

		Command.ITEM:
			var item_err := _use_item_in_battle(detail_id, target_index)
			if item_err != OK:
				return item_err
			_last_action_feedback = "item:%s" % detail_id
			_enter_enemy_dialogue()
			return OK

		Command.MERCY:
			if detail_id == "flee":
				if _request == null or not _request.allow_flee:
					return ERR_UNAUTHORIZED
				_last_action_feedback = "flee"
				_finish_with_outcome(BattleResult.Outcome.FLED)
				_phase = Phase.FINISHED
				return OK
			var spared_any := false
			if target_index < 0:
				for i in _get_alive_enemy_indices():
					if bool(_enemies[i]["can_spare"]):
						_enemies[i]["spared"] = true
						spared_any = true
			else:
				if not _is_enemy_alive(target_index):
					return ERR_DOES_NOT_EXIST
				if bool(_enemies[target_index]["can_spare"]):
					_enemies[target_index]["spared"] = true
					spared_any = true
			_last_action_feedback = "spare:ok" if spared_any else "spare:not_ready"
			if _check_enemies_cleared():
				_phase = Phase.FINISHED
				return OK
			_enter_enemy_dialogue()
			return OK

	return ERR_INVALID_PARAMETER


func advance_dialogue() -> Error:
	if not _active or _finished or _phase != Phase.ENEMY_DIALOGUE:
		return ERR_BUSY
	_dialogue_index += 1
	if _dialogue_index >= _dialogue_queue.size():
		_enter_bullet_phase()
	return OK


## 便捷无头测试/脚本接口：在弹幕阶段手动注入一枚确定性测试弹幕。
func spawn_custom_bullet(local_pos: Vector2, velocity: Vector2, atk: int) -> Error:
	if not _active or _finished or _phase != Phase.BULLET_PHASE:
		return ERR_BUSY
	if not local_pos.is_finite() or not velocity.is_finite() or atk < 0:
		return ERR_INVALID_PARAMETER
	_spawn_bullet_node(local_pos, velocity, atk)
	return OK


func step_physics(delta: float, input_service: InputActionService, can_control: bool) -> void:
	if not _active or _finished:
		return
	if is_nan(delta) or is_inf(delta) or delta <= 0.0:
		return
	# 后台切出、失焦或上层菜单遮挡焦点时，冻结菜单导航、弹幕倒计时与心魂移动，绝不在后台扣血或误切选项
	if not can_control:
		return
	if _phase == Phase.PLAYER_MENU:
		if input_service != null and is_instance_valid(input_service):
			_consume_menu_move_vector(input_service.get_move_vector(), input_service)
		return
	if _phase != Phase.BULLET_PHASE:
		return
	if _soul_node == null or not is_instance_valid(_soul_node):
		return

	# 1. 心魂 8 向统一逻辑移动（零设备型号判断）并严格限制在弹幕框内
	if input_service != null and is_instance_valid(input_service):
		var move_vec := input_service.get_move_vector()
		_last_move_vec = move_vec if move_vec.is_finite() else Vector2.ZERO
		if move_vec.is_finite() and move_vec.length_squared() > 0.0001:
			var clamped_dir := move_vec.limit_length(1.0)
			var next_pos := _soul_node.position + clamped_dir * soul_speed * delta
			_soul_node.position = _clamp_soul_to_arena(next_pos)

	# 2. 更新无敌帧与弹幕波次计时
	if _invuln_remaining > 0.0:
		_invuln_remaining = maxf(0.0, _invuln_remaining - delta)

	_bullet_elapsed += delta
	_spawn_accum += delta
	var interval := maxf(0.05, bullet_spawn_interval_sec)
	while _spawn_accum >= interval and _bullet_elapsed < bullet_phase_duration_sec:
		_spawn_accum -= interval
		_spawn_enemy_wave()

	# 3. 推进弹幕并判定碰撞受击
	var hit_dist_sq := (soul_radius + bullet_radius) * (soul_radius + bullet_radius)
	var expanded := arena_rect.grow(48.0)
	var soul_pos := _soul_node.position
	for i in range(_active_bullets.size() - 1, -1, -1):
		var entry := _active_bullets[i]
		var b_node: Variant = entry["node"]
		if not is_instance_valid(b_node) or not (b_node is Node2D):
			_active_bullets.remove_at(i)
			continue
		var bn := b_node as Node2D
		var vel := entry["vel"] as Vector2
		bn.position += vel * delta
		if bn.position.distance_squared_to(soul_pos) <= hit_dist_sq:
			if _invuln_remaining <= 0.0:
				var dmg_res := _compute_damage_safe({
					"kind": "enemy_bullet",
					"atk": int(entry["atk"]),
					"def": _get_party_defense(),
					"multiplier": 1.0,
					"min_damage": 1,
					"guarding": false,
				})
				var dmg := int(dmg_res["damage"]) if bool(dmg_res["ok"]) else 1
				_apply_party_damage(dmg)
				_invuln_remaining = maxf(0.0, invuln_duration_sec)
			_retire_node(bn)
			_active_bullets.remove_at(i)
			if _finished:
				_clear_bullets()
				_phase = Phase.FINISHED
				return
			continue
		if not expanded.has_point(bn.position):
			_retire_node(bn)
			_active_bullets.remove_at(i)

	# 4. 弹幕时长到达后进入回合清理并回到玩家行动菜单
	if _bullet_elapsed >= bullet_phase_duration_sec:
		_enter_turn_cleanup()


func _is_enemy_alive(index: int) -> bool:
	return index >= 0 and index < _enemies.size() and not bool(_enemies[index]["defeated"]) and not bool(_enemies[index]["spared"])


func _get_submenu_option_count() -> int:
	match _menu_command:
		Command.FIGHT, Command.ACT:
			return _get_alive_enemy_indices().size()
		Command.ITEM:
			return get_usable_item_ids().size()
		Command.MERCY:
			return 2 if is_flee_allowed() else 1
	return 0


func _execute_submenu_selection() -> void:
	match _menu_command:
		Command.FIGHT:
			var alive := _get_alive_enemy_indices()
			if _submenu_index >= 0 and _submenu_index < alive.size():
				submit_player_action(Command.FIGHT, alive[_submenu_index])
		Command.ACT:
			var alive := _get_alive_enemy_indices()
			if _submenu_index >= 0 and _submenu_index < alive.size():
				submit_player_action(Command.ACT, alive[_submenu_index])
		Command.ITEM:
			var keys := get_usable_item_ids()
			if _submenu_index >= 0 and _submenu_index < keys.size():
				submit_player_action(Command.ITEM, 0, keys[_submenu_index])
		Command.MERCY:
			if _submenu_index == 1 and is_flee_allowed():
				submit_player_action(Command.MERCY, -1, "flee")
			else:
				submit_player_action(Command.MERCY, -1, "spare")


func _enter_enemy_dialogue() -> void:
	_dialogue_queue.clear()
	_dialogue_index = 0
	for i in _get_alive_enemy_indices():
		var e := _enemies[i]
		var lines: Array = e["dialogue_lines"] as Array
		if not lines.is_empty():
			var line_text := String(lines[_turns_elapsed % lines.size()])
			if not line_text.is_empty():
				_dialogue_queue.append({"speaker_id": String(e["id"]), "text": line_text})
	if _dialogue_queue.is_empty():
		_enter_bullet_phase()
	else:
		_phase = Phase.ENEMY_DIALOGUE


func _enter_bullet_phase() -> void:
	_clear_bullets()
	_phase = Phase.BULLET_PHASE
	_bullet_elapsed = 0.0
	_spawn_accum = 0.0
	_wave_seq = 0
	_invuln_remaining = 0.0
	if _soul_node != null and is_instance_valid(_soul_node):
		_soul_node.position = arena_rect.get_center()
	_spawn_enemy_wave()


func _enter_turn_cleanup() -> void:
	_phase = Phase.TURN_CLEANUP
	_clear_bullets()
	_turns_elapsed += 1
	if _check_enemies_cleared():
		_phase = Phase.FINISHED
		return
	_menu_in_submenu = false
	_submenu_index = 0
	# 先清零上回合菜单残留锁存，再按弹幕结束瞬间实时向量锁存（仅当仍达触发阈值时防止回菜单首帧误移光标）
	_menu_axis_dir = Vector2i.ZERO
	_menu_axis_dir = _compute_menu_axis_dir(_last_move_vec)
	_phase = Phase.PLAYER_MENU


func _navigate_menu_direction(dir: Vector2i) -> void:
	if not _active or _finished or _phase != Phase.PLAYER_MENU:
		return
	if not _menu_in_submenu:
		if dir.x < 0:
			_menu_command = ((int(_menu_command) + 3) % 4) as Command
		elif dir.x > 0:
			_menu_command = ((int(_menu_command) + 1) % 4) as Command
		return
	var options_count := _get_submenu_option_count()
	if options_count <= 0:
		return
	if dir.y < 0:
		_submenu_index = (_submenu_index + options_count - 1) % options_count
	elif dir.y > 0:
		_submenu_index = (_submenu_index + 1) % options_count


func _consume_menu_move_vector(vec: Vector2, input_service: InputActionService) -> void:
	_last_move_vec = vec if vec.is_finite() else Vector2.ZERO
	if not _active or _finished or _phase != Phase.PLAYER_MENU:
		return
	var next_dir := _compute_menu_axis_dir(_last_move_vec)
	if next_dir == _menu_axis_dir:
		return
	_menu_axis_dir = next_dir
	# 若对应方向已由数字按键/方向键按下触发 action_pressed，跳过向量重复导航，防止单次按键移动两格
	if next_dir != Vector2i.ZERO and not _is_digital_dir_pressed(input_service, next_dir):
		_navigate_menu_direction(next_dir)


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


func _spawn_enemy_wave() -> void:
	var alive := _get_alive_enemy_indices()
	if alive.is_empty():
		return
	var seq := _wave_seq
	_wave_seq += 1
	var soul_pos := get_soul_position()
	for slot in range(alive.size()):
		var enemy := _enemies[alive[slot]]
		var pattern := String(enemy["pattern_id"])
		var atk := int(enemy["atk"])
		match pattern:
			"aimed":
				var spawn_pos := Vector2(arena_rect.position.x + arena_rect.size.x * 0.5, arena_rect.position.y - 10.0)
				var dir := (soul_pos - spawn_pos)
				var norm := dir.normalized() if dir.length_squared() > 0.001 else Vector2.DOWN
				_spawn_bullet_node(spawn_pos, norm * bullet_speed, atk)
			"sweep":
				var y_frac := float((seq + slot) % 3 + 1) / 4.0
				var spawn_pos := Vector2(arena_rect.position.x - 10.0, arena_rect.position.y + arena_rect.size.y * y_frac)
				_spawn_bullet_node(spawn_pos, Vector2.RIGHT * bullet_speed, atk)
			_:
				var x_frac := float((seq + slot) % 4 + 1) / 5.0
				var spawn_pos := Vector2(arena_rect.position.x + arena_rect.size.x * x_frac, arena_rect.position.y - 10.0)
				_spawn_bullet_node(spawn_pos, Vector2.DOWN * bullet_speed, atk)


func _spawn_bullet_node(local_pos: Vector2, velocity: Vector2, atk: int) -> void:
	if (
		_bullets_root == null
		or not is_instance_valid(_bullets_root)
		or _bullets_root.is_queued_for_deletion()
		or not _bullets_root.is_inside_tree()
	):
		return
	var bullet := Node2D.new()
	bullet.name = "Bullet_%d" % _active_bullets.size()
	bullet.position = local_pos
	_bullets_root.add_child(bullet)
	_active_bullets.append({
		"node": bullet,
		"vel": velocity,
		"atk": maxi(0, atk),
	})


func _clear_bullets() -> void:
	for entry in _active_bullets:
		_retire_node(entry.get("node", null))
	_active_bullets.clear()


func _clamp_soul_to_arena(pos: Vector2) -> Vector2:
	var pad := clampf(soul_radius, 0.0, minf(arena_rect.size.x, arena_rect.size.y) * 0.5)
	return Vector2(
		clampf(pos.x, arena_rect.position.x + pad, arena_rect.end.x - pad),
		clampf(pos.y, arena_rect.position.y + pad, arena_rect.end.y - pad)
	)
