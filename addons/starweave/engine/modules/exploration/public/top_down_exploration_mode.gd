# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name TopDownExplorationMode
extends ExplorationMode
## 默认 2D 俯视探索玩法实现（零第三方依赖）。
## 支持八向归一化碰撞移动、面向更新、前方扇区/重叠交互探测，以及 placement 坐标与面向持久化。

const OVERLAP_INTERACT_DIST := 12.0

var move_speed: float = 140.0
var interact_range: float = 36.0
var interact_min_dot: float = 0.25

var _facing: Vector2 = Vector2.DOWN


func _init(speed: float = 140.0, range_px: float = 36.0) -> void:
	if not is_nan(speed) and not is_inf(speed) and speed > 0.0:
		move_speed = speed
	if not is_nan(range_px) and not is_inf(range_px) and range_px > 0.0:
		interact_range = range_px


func activate(room: Node, actor: Node) -> Error:
	var err := super.activate(room, actor)
	if err != OK:
		return err
	_facing = Vector2.DOWN
	halt_motion()
	return OK


func get_facing() -> Vector2:
	return _facing


func step_physics(delta: float, input_service: InputActionService, can_control: bool) -> void:
	if is_nan(delta) or is_inf(delta) or delta <= 0.0:
		return
	var actor := get_actor() as CharacterBody2D
	if actor == null or not actor.is_inside_tree():
		return
	if not can_control or input_service == null or not is_instance_valid(input_service):
		actor.velocity = Vector2.ZERO
		return
	var move_vec := input_service.get_move_vector()
	if not move_vec.is_finite():
		actor.velocity = Vector2.ZERO
		return
	if move_vec.length_squared() <= 0.0001:
		actor.velocity = Vector2.ZERO
		return
	var clamped := move_vec.limit_length(1.0)
	_facing = clamped.normalized()
	actor.velocity = clamped * move_speed
	actor.move_and_slide()


func apply_location(location: LocationRecord) -> void:
	var room := get_room()
	var actor := get_actor() as Node2D
	if room == null or actor == null:
		return
	var applied_pos := false
	var applied_facing := false
	if location != null and not location.placement.is_empty():
		var px := _read_finite_float(location.placement, "x", actor.position.x)
		var py := _read_finite_float(location.placement, "y", actor.position.y)
		if bool(px["ok"]) and bool(py["ok"]):
			var next_pos := Vector2(float(px["value"]), float(py["value"]))
			if next_pos.is_finite():
				actor.position = next_pos
				applied_pos = true
		var fx := _read_finite_float(location.placement, "facing_x", _facing.x)
		var fy := _read_finite_float(location.placement, "facing_y", _facing.y)
		if bool(fx["ok"]) and bool(fy["ok"]):
			var next_facing := Vector2(float(fx["value"]), float(fy["value"]))
			if next_facing.is_finite() and next_facing.length_squared() > 0.0001:
				var norm_facing := next_facing.normalized()
				if norm_facing.is_finite() and norm_facing.length_squared() > 0.5:
					_facing = norm_facing
					applied_facing = true
	if not applied_pos:
		var entry_name := location.entry_id if location != null else ""
		var marker := resolve_entry_marker(room, entry_name)
		if marker != null:
			_place_actor_at_marker(actor, marker)
			if not applied_facing:
				var marker_facing: Variant = marker.get_meta(&"facing", Vector2.ZERO)
				if marker_facing is Vector2 and (marker_facing as Vector2).is_finite() and (marker_facing as Vector2).length_squared() > 0.0001:
					var norm_marker := (marker_facing as Vector2).normalized()
					if norm_marker.is_finite() and norm_marker.length_squared() > 0.5:
						_facing = norm_marker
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
			"facing_x": _facing.x,
			"facing_y": _facing.y,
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
		if dist > OVERLAP_INTERACT_DIST:
			var dot := _facing.dot(delta_vec / dist)
			if dot < interact_min_dot:
				continue
		if dist < best_dist:
			var info := _extract_interactable_info(node)
			if bool(info["valid"]):
				best_dist = dist
				best_info = info
	if best_info.is_empty():
		return {"found": false, "id": "", "payload": {}}
	return {"found": true, "id": String(best_info["id"]), "payload": best_info["payload"]}
