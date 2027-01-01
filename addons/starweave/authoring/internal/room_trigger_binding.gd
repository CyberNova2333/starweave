# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends RefCounted
## L4 创作套件内部组合辅助：仅封装 MapPortal2D 与 EncounterZone2D 共享的房间绑定、
## 主角身份核对、实时几何重叠复核与进出防重锁状态（无全局 class_name，不对外公开）。

var _locked: bool = false
var _tracked_body: WeakRef = null
var _bound_exploration: WeakRef = null
var _bound_room: WeakRef = null


func is_locked() -> bool:
	return _locked


func bind(owner_area: Area2D, exploration: ExplorationRunner, room: Node) -> Error:
	if owner_area == null or not is_instance_valid(owner_area) or owner_area.is_queued_for_deletion():
		return ERR_INVALID_PARAMETER
	if exploration == null or not is_instance_valid(exploration) or exploration.is_queued_for_deletion():
		return ERR_INVALID_PARAMETER
	if room == null or not is_instance_valid(room) or room.is_queued_for_deletion():
		return ERR_INVALID_PARAMETER
	if room != owner_area and not room.is_ancestor_of(owner_area):
		return ERR_INVALID_PARAMETER

	var prev_exp := get_live_exploration()
	var prev_room := get_live_room(owner_area)
	var changed := (_bound_exploration == null or _bound_room == null or prev_exp != exploration or prev_room != room)
	_bound_exploration = weakref(exploration)
	_bound_room = weakref(room)
	# 首次绑定或绑定目标变更时，清理此前非受控角色产生的残留锁；同目标重复绑定严格幂等
	if changed and (_locked or _tracked_body != null):
		var mode := exploration.get_active_mode()
		var actor := mode.get_actor() if mode != null else null
		var tracked: Variant = _tracked_body.get_ref() if _tracked_body != null else null
		if actor == null or not is_instance_valid(tracked) or tracked != actor:
			_locked = false
			_tracked_body = null
	return OK


func can_trigger_entry(owner_area: Area2D, body: Variant, enabled: bool, has_local_listeners: bool) -> bool:
	if not enabled or _locked:
		return false
	if not owner_area.is_inside_tree() or owner_area.is_queued_for_deletion() or not owner_area.can_process():
		return false
	# 切图淡入等尚未绑定且无本地监听的窗口期不消耗状态，防止 NPC 或过渡帧提前锁死区域
	if _bound_exploration == null and not has_local_listeners:
		return false
	if not is_instance_valid(body) or not (body is Node):
		return false
	var body_node := body as Node
	if body_node.is_queued_for_deletion() or not owner_area.overlaps_body(body_node):
		return false
	# Godot 零秒进房时，apply_location 更新主角节点坐标后，PhysicsServer2D 可能仍基于初始坐标
	# 派发一次滞后的 body_entered 且 Area2D.overlaps_body() 要到下一物理步进才清零；
	# 结合双方当前实时 global_transform 做几何复核，可零延迟拦截过期物理重叠而不误伤真实进入。
	if not shapes_currently_overlap(owner_area, body_node):
		return false
	return is_valid_actor_for_entry(owner_area, body_node)


func lock_for_body(body_node: Node) -> void:
	_locked = true
	_tracked_body = weakref(body_node)


## 本地信号回调返回后复核组件与角色状态，安全返回可转发的 ExplorationRunner（不满足时返回 null）。
## 调用方必须在调用本方法前先行检查 is_instance_valid(self)，防止信号回调同步释放节点后访问成员。
func resolve_forward_runner(owner_area: Area2D, body: Variant, enabled: bool) -> ExplorationRunner:
	if _bound_exploration == null or not enabled:
		return null
	if not owner_area.is_inside_tree() or owner_area.is_queued_for_deletion() or not owner_area.can_process():
		return null
	if not is_instance_valid(body) or not (body is Node):
		return null
	var body_node := body as Node
	if body_node.is_queued_for_deletion() or not owner_area.overlaps_body(body_node):
		return null
	if not shapes_currently_overlap(owner_area, body_node):
		return null
	var exp := get_live_exploration()
	if exp != null and is_valid_actor_for_entry(owner_area, body_node):
		return exp
	return null


func try_unlock_on_exit(owner_area: Area2D, body: Variant, allow_rearm: bool) -> void:
	if not _locked or not allow_rearm:
		return
	# 房间挂起（process_mode=DISABLED）、树暂停或销毁期间触发的 body_exited 绝不视为主角真正离开区域
	if not owner_area.is_inside_tree() or owner_area.is_queued_for_deletion() or not owner_area.can_process():
		return
	if not is_instance_valid(body) or not (body is Node):
		return
	var body_node := body as Node
	if _bound_exploration != null:
		var exp := get_live_exploration()
		var room := get_live_room(owner_area)
		if exp == null or room == null or exp.is_suspended() or exp.get_active_room() != room:
			return
	var tracked: Variant = _tracked_body.get_ref() if _tracked_body != null else null
	if tracked == null or not is_instance_valid(tracked) or body_node != tracked:
		return
	if owner_area.overlaps_body(body_node):
		return
	_locked = false
	_tracked_body = null


func is_valid_actor_for_entry(owner_area: Area2D, body: Variant) -> bool:
	if not is_instance_valid(body) or not (body is Node):
		return false
	if _bound_exploration != null:
		var exp := get_live_exploration()
		var room := get_live_room(owner_area)
		if exp == null or room == null:
			return false
		if not exp.can_accept_gameplay_control():
			return false
		if exp.get_active_room() != room:
			return false
		var mode := exp.get_active_mode()
		if mode == null:
			return false
		return body == mode.get_actor()
	# 独立手工接线模式不依赖 ExplorationRunner，匹配所有通过原生碰撞层/遮罩过滤后的 CharacterBody2D；
	# 同房内存在 CharacterBody2D 类型 NPC 时，请通过 Godot 原生 collision_layer / collision_mask 限定主角层。
	return body is CharacterBody2D


func get_live_exploration() -> ExplorationRunner:
	if _bound_exploration == null:
		return null
	var obj: Variant = _bound_exploration.get_ref()
	if obj != null and is_instance_valid(obj) and obj is ExplorationRunner:
		var runner := obj as ExplorationRunner
		if not runner.is_queued_for_deletion() and runner.is_inside_tree():
			return runner
	return null


func get_live_room(owner_area: Area2D) -> Node:
	if _bound_room == null:
		return null
	var obj: Variant = _bound_room.get_ref()
	if obj != null and is_instance_valid(obj) and obj is Node:
		var room := obj as Node
		if not room.is_queued_for_deletion() and room.is_inside_tree() and (room == owner_area or room.is_ancestor_of(owner_area)):
			return room
	return null


## 基于双方当前实时 global_transform 与已启用碰撞形状执行精确几何复核，拦截 PhysicsServer2D 滞后一帧的旧位置重叠事件。
static func shapes_currently_overlap(area: Area2D, body: Node) -> bool:
	if not (body is CollisionObject2D):
		return true
	var col_body := body as CollisionObject2D
	var area_xform := area.global_transform
	var body_xform := col_body.global_transform
	if not area_xform.is_finite() or not body_xform.is_finite():
		return false
	var area_owners := area.get_shape_owners()
	var body_owners := col_body.get_shape_owners()
	for a_oid in area_owners:
		if area.is_shape_owner_disabled(a_oid):
			continue
		var a_own_xform := area_xform * area.shape_owner_get_transform(a_oid)
		if not a_own_xform.is_finite():
			continue
		var a_cnt := area.shape_owner_get_shape_count(a_oid)
		for ai in range(a_cnt):
			var a_shape := area.shape_owner_get_shape(a_oid, ai)
			if a_shape == null:
				continue
			for b_oid in body_owners:
				if col_body.is_shape_owner_disabled(b_oid):
					continue
				var b_own_xform := body_xform * col_body.shape_owner_get_transform(b_oid)
				if not b_own_xform.is_finite():
					continue
				var b_cnt := col_body.shape_owner_get_shape_count(b_oid)
				for bi in range(b_cnt):
					var b_shape := col_body.shape_owner_get_shape(b_oid, bi)
					if b_shape == null:
						continue
					if a_shape.collide(a_own_xform, b_shape, b_own_xform):
						return true
	return false
