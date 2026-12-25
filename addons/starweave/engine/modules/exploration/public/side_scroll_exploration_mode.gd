# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name SideScrollExplorationMode
extends ExplorationMode
## 第二套最小 2D 验证探索实现：横版水平移动、重力落地与边沿触发跳跃。
## 复用同一套 InputActionService 逻辑动作（move_left/move_right 水平移动，move_up 跳跃，confirm 交互），
## 验证同一游戏可逐张地图切换不同探索移动方式而不影响角色、物品、剧情与存档。

var move_speed: float = 150.0
var gravity: float = 900.0
var jump_speed: float = 340.0
var max_fall_speed: float = 600.0
var interact_range: float = 40.0
var jump_axis_threshold: float = 0.5

var _facing_x: int = 1
var _jump_was_pressed: bool = false


func _init(speed: float = 150.0, gravity_accel: float = 900.0, jump_vel: float = 340.0) -> void:
	if not is_nan(speed) and not is_inf(speed) and speed > 0.0:
		move_speed = speed
	if not is_nan(gravity_accel) and not is_inf(gravity_accel) and gravity_accel > 0.0:
		gravity = gravity_accel
	if not is_nan(jump_vel) and not is_inf(jump_vel) and jump_vel > 0.0:
		jump_speed = jump_vel


func activate(room: Node, actor: Node) -> Error:
	var err := super.activate(room, actor)
	if err != OK:
		return err
	_facing_x = 1
	_jump_was_pressed = false
	halt_motion()
	return OK


func halt_motion() -> void:
	super.halt_motion()
	_jump_was_pressed = false


func get_facing_x() -> int:
	return _facing_x


func step_physics(delta: float, input_service: InputActionService, can_control: bool) -> void:
	if is_nan(delta) or is_inf(delta) or delta <= 0.0:
		return
	var actor := get_actor() as CharacterBody2D
	if actor == null or not actor.is_inside_tree():
		return
	if not can_control or input_service == null or not is_instance_valid(input_service):
		halt_motion()
		return
	var move_vec := input_service.get_move_vector()
	var move_x := clampf(move_vec.x, -1.0, 1.0) if move_vec.is_finite() else 0.0
	if absf(move_x) > 0.05:
		_facing_x = 1 if move_x > 0.0 else -1
	actor.velocity.x = move_x * move_speed

	if actor.is_on_floor():
		if actor.velocity.y > 0.0:
			actor.velocity.y = 0.0
	else:
		actor.velocity.y = minf(max_fall_speed, actor.velocity.y + gravity * delta)

	var threshold := jump_axis_threshold if (not is_nan(jump_axis_threshold) and not is_inf(jump_axis_threshold) and jump_axis_threshold > 0.0 and jump_axis_threshold <= 1.0) else 0.5
	var jump_now := input_service.is_action_pressed(InputActionService.ACTION_MOVE_UP) or (move_vec.is_finite() and move_vec.y <= -threshold)
	if jump_now and not _jump_was_pressed and actor.is_on_floor():
		actor.velocity.y = -jump_speed
	_jump_was_pressed = jump_now
	actor.move_and_slide()


func apply_location(location: LocationRecord) -> void:
	var room := get_room()
	var actor := get_actor() as Node2D
	if room == null or actor == null:
		return
	var applied_pos := false
	if location != null and not location.placement.is_empty():
		var px := _read_finite_float(location.placement, "x", actor.position.x)
		var py := _read_finite_float(location.placement, "y", actor.position.y)
		if bool(px["ok"]) and bool(py["ok"]):
			var next_pos := Vector2(float(px["value"]), float(py["value"]))
			if next_pos.is_finite():
				actor.position = next_pos
				applied_pos = true
		var facing_raw := _read_finite_float(location.placement, "facing", float(_facing_x))
		if bool(facing_raw["ok"]) and absf(float(facing_raw["value"])) > 0.01:
			_facing_x = 1 if float(facing_raw["value"]) > 0.0 else -1
	if not applied_pos:
		var entry_name := location.entry_id if location != null else ""
		var marker := resolve_entry_marker(room, entry_name)
		if marker != null:
			_place_actor_at_marker(actor, marker)
	halt_motion()


func capture_location(map_id: String, entry_id: String = "") -> LocationRecord:
	var actor := get_actor() as Node2D
	if actor == null or not actor.position.is_finite():
		return LocationRecord.create(map_id, entry_id, {})
	return LocationRecord.create(
		map_id,
		entry_id,
		{
			"x": actor.position.x,
			"y": actor.position.y,
			"facing": _facing_x,
		}
	)


func probe_interaction() -> Dictionary:
	var room := get_room()
	var actor := get_actor() as Node2D
	if room == null or actor == null or not actor.global_position.is_finite():
		return {"found": false, "id": "", "payload": {}}
	var best_dist := INF
	var best_info: Dictionary = {}
	var origin := actor.global_position
	for node in _collect_room_interactables_2d(room):
		if not is_instance_valid(actor) or not is_instance_valid(node):
			continue
		if node == actor or not node.global_position.is_finite():
			continue
		var delta_vec := node.global_position - origin
		var dist := delta_vec.length()
		if dist > interact_range:
			continue
		if delta_vec.x * float(_facing_x) < -12.0:
			continue
		if dist < best_dist:
			var info := _extract_interactable_info(node)
			if bool(info["valid"]):
				best_dist = dist
				best_info = info
	if best_info.is_empty():
		return {"found": false, "id": "", "payload": {}}
	return {"found": true, "id": String(best_info["id"]), "payload": best_info["payload"]}
