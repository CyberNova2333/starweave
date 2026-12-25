# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name ExplorationMode
extends RefCounted
## L3 探索玩法模式基类契约。
## 每种探索模式负责解释特定空间维度与移动规则（如 2D 俯视、2D 横版或未来 3D），
## 仅通过 L2 统一逻辑动作输入驱动，不直接判断桌面或移动设备型号。

const INTERACTABLE_GROUP := &"exploration_interactable"

var _room: WeakRef = null
var _actor: WeakRef = null


## 可选静态预检：在新房间实例化完成后、旧房间保存状态与退场之前调用。
## 返回非 OK 将立即终止切房并完整保留旧房间、旧模式、世界状态与相机。
func validate_room(_room: Node) -> Error:
	return OK


func activate(room: Node, actor: Node) -> Error:
	if room == null or not is_instance_valid(room):
		return ERR_INVALID_PARAMETER
	if actor != null and not is_instance_valid(actor):
		return ERR_INVALID_PARAMETER
	_room = weakref(room)
	_actor = weakref(actor) if actor != null else null
	return OK


func deactivate() -> void:
	halt_motion()
	_room = null
	_actor = null


func halt_motion() -> void:
	var actor := get_actor()
	if actor is CharacterBody2D:
		(actor as CharacterBody2D).velocity = Vector2.ZERO


func step_physics(_delta: float, _input_service: InputActionService, can_control: bool) -> void:
	if not can_control:
		halt_motion()


func apply_location(location: LocationRecord) -> void:
	var room := get_room()
	var actor := get_actor()
	if room == null or not (actor is Node2D):
		return
	var entry_name := location.entry_id if location != null else ""
	var marker := resolve_entry_marker(room, entry_name)
	if marker != null:
		_place_actor_at_marker(actor as Node2D, marker)
	halt_motion()


func capture_location(map_id: String, entry_id: String = "") -> LocationRecord:
	return LocationRecord.create(map_id, entry_id, {})


func probe_interaction() -> Dictionary:
	return {"found": false, "id": "", "payload": {}}


func get_room() -> Node:
	if _room == null:
		return null
	var obj: Variant = _room.get_ref()
	return (obj as Node) if (obj is Node and is_instance_valid(obj)) else null


func get_actor() -> Node:
	if _actor == null:
		return null
	var obj: Variant = _actor.get_ref()
	return (obj as Node) if (obj is Node and is_instance_valid(obj)) else null


static func resolve_entry_marker(room: Node, entry_id: String) -> Node2D:
	if room == null or not is_instance_valid(room):
		return null
	var entries_root := room.get_node_or_null("Entries")
	if entries_root == null or not is_instance_valid(entries_root):
		return null
	var clean_id := entry_id.strip_edges()
	if not clean_id.is_empty() and _is_safe_child_name(clean_id):
		var exact := _find_direct_node2d(entries_root, clean_id)
		if exact != null:
			return exact
	return _find_direct_node2d(entries_root, "default")


static func _is_safe_child_name(child_name: String) -> bool:
	return (
		not child_name.is_empty()
		and child_name != "."
		and child_name != ".."
		and "/" not in child_name
		and ":" not in child_name
		and "@" not in child_name
	)


static func _find_direct_node2d(parent: Node, target_name: String) -> Node2D:
	for child in parent.get_children():
		if child is Node2D and is_instance_valid(child) and String(child.name) == target_name:
			return child as Node2D
	return null


static func _place_actor_at_marker(actor: Node2D, marker: Node2D) -> void:
	if actor == null or not is_instance_valid(actor) or marker == null or not is_instance_valid(marker):
		return
	if marker.global_position.is_finite():
		actor.global_position = marker.global_position


static func _collect_room_interactables_2d(room: Node) -> Array[Node2D]:
	var result: Array[Node2D] = []
	if room == null or not is_instance_valid(room) or room.is_queued_for_deletion():
		return result
	var room_in_tree := room.is_inside_tree()
	var stack: Array[Node] = [room]
	while not stack.is_empty():
		var current: Node = stack.pop_back()
		if not is_instance_valid(current) or current.is_queued_for_deletion():
			continue
		if current is CanvasItem and not (current as CanvasItem).visible:
			continue
		if current is CanvasLayer and not (current as CanvasLayer).visible:
			continue
		if current != room and current is Node2D:
			var n2d := current as Node2D
			var visible_ok := n2d.is_visible_in_tree() if room_in_tree else true
			if visible_ok and (n2d.is_in_group(INTERACTABLE_GROUP) or n2d.has_method("get_interactable_id")):
				result.append(n2d)
		for child in current.get_children():
			if child is Node and is_instance_valid(child):
				stack.append(child)
	return result


static func _extract_interactable_info(node: Node2D) -> Dictionary:
	if node == null or not is_instance_valid(node):
		return {"valid": false, "id": "", "payload": {}}
	var raw_id: Variant = node.call("get_interactable_id") if node.has_method("get_interactable_id") else node.get_meta(&"interactable_id", String(node.name))
	if not is_instance_valid(node):
		return {"valid": false, "id": "", "payload": {}}
	if not (raw_id is String or raw_id is StringName):
		return {"valid": false, "id": "", "payload": {}}
	var raw_id_str := String(raw_id)
	var clean_id := raw_id_str.strip_edges()
	if clean_id.is_empty() or clean_id != raw_id_str:
		return {"valid": false, "id": "", "payload": {}}
	var raw_payload: Variant = node.call("get_interactable_payload") if node.has_method("get_interactable_payload") else node.get_meta(&"interactable_payload", {})
	if not (raw_payload is Dictionary):
		return {"valid": false, "id": "", "payload": {}}
	var san := LocationRecord.sanitize_json_value(raw_payload, 0)
	if not bool(san.get("ok", false)) or not (san["value"] is Dictionary):
		return {"valid": false, "id": "", "payload": {}}
	return {"valid": true, "id": clean_id, "payload": san["value"]}


static func _read_finite_float(dict: Dictionary, key: String, fallback: float) -> Dictionary:
	if not dict.has(key):
		return {"ok": false, "value": fallback}
	var raw: Variant = dict[key]
	if raw is int or raw is float:
		var f := float(raw)
		if not is_nan(f) and not is_inf(f):
			return {"ok": true, "value": f}
	return {"ok": false, "value": fallback}
