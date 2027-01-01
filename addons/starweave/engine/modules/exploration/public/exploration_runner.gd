# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name ExplorationRunner
extends Node
## L3 探索房间运行协调器。
## 维护「任一时刻最多一张活动地图」与「同一时刻仅允许一项未完成房间状态变更」两项不变量：
## 一次性绑定探索模式候选清单（ADR-0007）、逐张地图选择探索模式、协调切房五阶段失败与提交边界（ADR-0009）、
## 房间挂起/恢复（供进战斗使用）、位置记录与 L2 原生服务联动。

signal map_entered(map_id: String, mode_id: StringName, room: Node)
signal map_exited(map_id: String)
signal map_suspended(map_id: String, return_location: LocationRecord)
signal map_resumed(map_id: String)
signal interaction_requested(interactable_id: String, payload: Dictionary)
signal encounter_requested(trigger: EncounterTrigger)
signal map_exit_requested(request: MapExitRequest)

var _world_container: Node = null
var _world_state: WorldState = null
var _input_service: InputActionService = null
var _focus_service: FocusStackService = null
var _lifecycle_service: AppLifecycleService = null
var _transition_service: SceneTransitionService = null
var _camera_service: CameraService = null
var _audio_service: AudioService = null
var _configured: bool = false

var _default_mode: TopDownExplorationMode = null
var _mode_choices: ImplementationSet = null
var _default_mode_id: StringName = &""
var _mode_set_locked: bool = false

# map_id -> {"scene": PackedScene, "mode_id": StringName}
var _maps: Dictionary = {}

var _active_map_id: String = ""
var _active_entry_id: String = ""
var _active_mode_id: StringName = &""
var _active_mode: ExplorationMode = null
var _active_room: Node = null

var _entering_map: bool = false
var _op_active: bool = false
var _deleting: bool = false
var _inflight_room: Node = null
var _inflight_mode: ExplorationMode = null
var _inflight_camera_synced: bool = false
var _synced_camera_target: WeakRef = null
var _synced_camera_has_bounds: bool = false
var _synced_camera_bounds: Rect2i = Rect2i()
var _tree_gen: int = 0
var _suspended: bool = false
var _suspended_location: LocationRecord = null
var _saved_room_process_mode: Node.ProcessMode = Node.PROCESS_MODE_INHERIT
var _saved_room_visible: bool = true


func _init() -> void:
	_default_mode = TopDownExplorationMode.new()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		# 永久销毁与临时离树区分边界（ADR-0009 阶段 5）：
		# 临时 remove_child 仅触发 _exit_tree，保留房间与操作状态供重挂恢复；
		# 永久销毁触发 NOTIFICATION_PREDELETE，清理受管活动/在途房间、探索模式，
		# 且仅清理仍归属于本协调器的共享相机目标与边界，避免覆盖已移交至其他模块的相机状态；析构态不发信号。
		_deleting = true
		_tree_gen += 1
		_disconnect_services()
		var old_room: Variant = _active_room
		var old_mode := _active_mode
		var pending_room: Variant = _inflight_room
		var pending_mode := _inflight_mode
		var synced_target: Variant = _synced_camera_target.get_ref() if _synced_camera_target != null else null
		var synced_has_bounds := _synced_camera_has_bounds
		var synced_bounds := _synced_camera_bounds
		var had_active_state := (
			_is_active_room_alive()
			or old_room != null
			or old_mode != null
			or not _active_map_id.is_empty()
			or _suspended
		)
		var should_check_camera := had_active_state or _inflight_camera_synced
		var had_any_state := had_active_state or pending_room != null or pending_mode != null or _inflight_camera_synced
		var same_room: bool = is_instance_valid(old_room) and is_instance_valid(pending_room) and old_room == pending_room
		_clear_active_refs_without_free()
		_reset_synced_camera_record()
		_unlock_op()
		if not had_any_state:
			return
		if pending_mode != null and pending_mode != old_mode:
			pending_mode.deactivate()
		if old_mode != null:
			old_mode.deactivate()
		if pending_room != null and is_instance_valid(pending_room) and pending_room is Node:
			_retire_room_node(pending_room)
		if not same_room and old_room != null and is_instance_valid(old_room) and old_room is Node:
			_retire_room_node(old_room)
		if should_check_camera:
			_clear_owned_camera_binding(old_room, pending_room, synced_target, synced_has_bounds, synced_bounds)


func _exit_tree() -> void:
	# ADR-0009：离树仅标失效、断开监听并停移，绝不清空操作锁，杜绝回调中离树重挂同步抢占。
	_tree_gen += 1
	_disconnect_services()
	if _active_mode != null:
		_active_mode.halt_motion()


func _enter_tree() -> void:
	if _configured and not _deleting:
		_connect_services()


## 装配探索协调器所需的容器、L1 世界状态与 L2 服务（前 4 项必填，后 4 项按需可选）。
func configure(
	world_container: Node,
	world_state: WorldState,
	input_service: InputActionService,
	focus_service: FocusStackService,
	lifecycle_service: AppLifecycleService = null,
	transition_service: SceneTransitionService = null,
	camera_service: CameraService = null,
	audio_service: AudioService = null
) -> Error:
	if _deleting or is_queued_for_deletion():
		return ERR_UNAVAILABLE
	if _is_busy() or _suspended or _is_active_room_alive():
		return ERR_BUSY
	if not _is_node_alive_variant(world_container):
		return ERR_INVALID_PARAMETER
	if world_state == null or not _is_node_alive_variant(input_service):
		return ERR_INVALID_PARAMETER
	if not _is_node_alive_variant(focus_service):
		return ERR_INVALID_PARAMETER
	if lifecycle_service != null and not _is_node_alive_variant(lifecycle_service):
		return ERR_INVALID_PARAMETER
	if transition_service != null and not _is_node_alive_variant(transition_service):
		return ERR_INVALID_PARAMETER
	if camera_service != null and not _is_node_alive_variant(camera_service):
		return ERR_INVALID_PARAMETER
	if audio_service != null and not _is_node_alive_variant(audio_service):
		return ERR_INVALID_PARAMETER

	# 若旧房间此前已被外部提前释放或排删，在单操作锁保护下静默清理残留引用与相机，再复检自身与入参仍存活
	if _active_room != null or _active_mode != null or not _active_map_id.is_empty():
		_op_active = true
		_cleanup_stale_active_state()
		_unlock_op()
		if not is_instance_valid(self) or is_queued_for_deletion():
			return ERR_UNAVAILABLE
		if (
			not _is_node_alive_variant(world_container)
			or not _is_node_alive_variant(input_service)
			or not _is_node_alive_variant(focus_service)
			or (lifecycle_service != null and not _is_node_alive_variant(lifecycle_service))
			or (transition_service != null and not _is_node_alive_variant(transition_service))
			or (camera_service != null and not _is_node_alive_variant(camera_service))
			or (audio_service != null and not _is_node_alive_variant(audio_service))
		):
			return ERR_UNAVAILABLE

	_disconnect_services()
	_world_container = world_container
	_world_state = world_state
	_input_service = input_service
	_focus_service = focus_service
	_lifecycle_service = lifecycle_service
	_transition_service = transition_service
	_camera_service = camera_service
	_audio_service = audio_service
	_reset_synced_camera_record()
	_configured = true
	if is_inside_tree():
		_connect_services()
	return OK


## 启动装配期一次性绑定已锁定的探索模式候选清单（遵守 ADR-0007 装配截止时机）。
## 无外部扩展时无需调用，默认内置 TopDownExplorationMode 可直接独立工作。
func bind_mode_set(choices: ImplementationSet, default_mode_id: StringName = &"") -> Error:
	if _deleting or is_queued_for_deletion():
		return ERR_UNAVAILABLE
	if _is_busy():
		return ERR_BUSY
	if _mode_set_locked:
		return ERR_ALREADY_IN_USE
	if choices == null:
		return ERR_INVALID_PARAMETER
	var selected := choices.select(default_mode_id)
	if selected == null:
		return ERR_DOES_NOT_EXIST
	if not (selected is ExplorationMode):
		return ERR_INVALID_DATA
	_mode_choices = choices
	_default_mode_id = default_mode_id
	_mode_set_locked = true
	return OK


func register_map(map_id: String, scene: PackedScene, mode_id: StringName = &"") -> Error:
	var clean_id := map_id.strip_edges()
	if clean_id.is_empty() or clean_id != map_id:
		return ERR_INVALID_PARAMETER
	if scene == null or not scene.can_instantiate():
		return ERR_INVALID_PARAMETER
	if String(mode_id).strip_edges() != String(mode_id):
		return ERR_INVALID_PARAMETER
	_maps[clean_id] = {
		"scene": scene,
		"mode_id": mode_id,
	}
	return OK


func unregister_map(map_id: String) -> Error:
	if not _maps.has(map_id):
		return ERR_DOES_NOT_EXIST
	if _active_map_id == map_id and (_is_active_room_alive() or _suspended or _is_busy()):
		return ERR_BUSY
	_maps.erase(map_id)
	return OK


func has_map(map_id: String) -> bool:
	return _maps.has(map_id)


func is_entering_map() -> bool:
	return _entering_map


func is_suspended() -> bool:
	return _suspended


func get_active_map_id() -> String:
	return _active_map_id if (_is_active_room_alive() or _suspended) else ""


func get_active_mode_id() -> StringName:
	return _active_mode_id if (_is_active_room_alive() or _suspended) else &""


## 只读返回当前绑定的默认探索模式 ID（未绑定具名默认时为 &""，供上层核对玩家开放清单，ADR-0016）。
func get_default_mode_id() -> StringName:
	return _default_mode_id


func get_active_mode() -> ExplorationMode:
	return _active_mode if (_is_active_room_alive() or _suspended) else null


func get_active_room() -> Node:
	return _active_room if _is_active_room_alive() else null


func can_accept_gameplay_control() -> bool:
	if not is_instance_valid(self) or _deleting or is_queued_for_deletion() or not is_inside_tree():
		return false
	if not _configured or _is_busy() or _suspended:
		return false
	if _active_mode == null or not _is_active_room_alive() or not _active_room.is_inside_tree():
		return false
	if _focus_service != null and is_instance_valid(_focus_service):
		var active_ctx := _focus_service.get_active_context()
		if (
			not is_instance_valid(self)
			or _deleting
			or is_queued_for_deletion()
			or not is_inside_tree()
			or not _configured
			or _is_busy()
			or _suspended
			or _active_mode == null
			or not _is_active_room_alive()
			or not _active_room.is_inside_tree()
		):
			return false
		if active_ctx != FocusStackService.DEFAULT_CONTEXT:
			return false
	if _lifecycle_service != null and is_instance_valid(_lifecycle_service):
		if not _lifecycle_service.is_foreground_active():
			return false
	return true


## 按已保存的 LocationRecord 还原房间与坐标。
func enter_from_saved_location(
	location: LocationRecord,
	mode_override: StringName = &"",
	fade_duration_sec: float = 0.0
) -> Error:
	if location == null or not location.is_valid() or location.map_id.is_empty():
		return ERR_INVALID_PARAMETER
	return await enter_map(location.map_id, location.entry_id, location.placement, mode_override, fade_duration_sec)


## 进入指定地图并替换当前活动房间。
## 阶段 1–2（含 validate_room 静态预检）失败 100% 保留旧房间与世界状态；
## 阶段 3（旧房退出后新房准备失败）安全清理为空态、发 map_exited、保留原 WorldState 位置并返回错误码；
## 阶段 4（WorldState.set_location 提交后）新房已正式生效，不因协调器离树反悔销毁新房（ADR-0009）。
func enter_map(
	map_id: String,
	entry_id: String = "",
	placement_override: Dictionary = {},
	mode_override: StringName = &"",
	fade_duration_sec: float = 0.0
) -> Error:
	if not _configured or not _is_world_container_ready():
		return ERR_UNCONFIGURED
	if _deleting or is_queued_for_deletion() or not is_inside_tree():
		return ERR_UNAVAILABLE
	if _is_busy() or _suspended:
		return ERR_BUSY
	if is_nan(fade_duration_sec) or is_inf(fade_duration_sec) or fade_duration_sec < 0.0:
		return ERR_INVALID_PARAMETER
	if entry_id.strip_edges() != entry_id or String(mode_override).strip_edges() != String(mode_override):
		return ERR_INVALID_PARAMETER
	if not _maps.has(map_id):
		return ERR_DOES_NOT_EXIST
	var san_place := LocationRecord.sanitize_json_value(placement_override, 0)
	if not bool(san_place.get("ok", false)) or not (san_place["value"] is Dictionary):
		return ERR_INVALID_DATA
	var clean_placement: Dictionary = san_place["value"]

	var map_entry: Dictionary = _maps[map_id]
	var map_scene := map_entry["scene"] as PackedScene
	if map_scene == null or not map_scene.can_instantiate():
		return ERR_CANT_CREATE

	var resolved_mode_id: StringName = mode_override
	if resolved_mode_id.is_empty():
		resolved_mode_id = map_entry["mode_id"] as StringName
	if resolved_mode_id.is_empty():
		resolved_mode_id = _default_mode_id

	var resolved_mode := _select_mode(resolved_mode_id)
	if resolved_mode == null:
		return ERR_DOES_NOT_EXIST
	if not (resolved_mode is ExplorationMode):
		return ERR_INVALID_DATA
	var next_mode := resolved_mode as ExplorationMode

	var start_tree_gen := _tree_gen
	_op_active = true
	_entering_map = true

	# 若旧房间此前已被外部提前释放或排删，在操作锁保护下先静默清理并立即摘除排删节点
	if _active_room != null and not _is_active_room_alive():
		_cleanup_stale_active_state()
		if not _is_op_intact(start_tree_gen) or not _is_world_container_ready():
			_unlock_op()
			return ERR_UNAVAILABLE

	var old_map_id := _active_map_id if _is_active_room_alive() else ""
	var old_entry_id := _active_entry_id
	var old_room: Variant = _active_room if _is_active_room_alive() else null
	var old_mode := _active_mode if old_room != null else null
	var old_saved_loc: LocationRecord = null
	var prep: Dictionary = {
		"deactivated_old": false,
		"activated_next": false,
		"candidate": null,
		"camera_synced": false,
		"prepared": false,
		"prep_err": OK,
		"effective_loc": null,
	}
	if old_mode != null:
		old_mode.halt_motion()
		if not _is_op_intact(start_tree_gen):
			_abort_failed_enter(prep, next_mode, old_room, old_mode, old_map_id, old_saved_loc)
			return ERR_UNAVAILABLE
		old_saved_loc = _capture_safe_location(old_mode, old_map_id, old_entry_id)
		if (
			not _is_op_intact(start_tree_gen)
			or not _is_world_container_ready()
			or (old_room != null and not _is_node_alive_variant(old_room))
		):
			_abort_failed_enter(prep, next_mode, old_room, old_mode, old_map_id, old_saved_loc)
			return ERR_UNAVAILABLE

	var new_room: Node = null
	var use_transition := (
		_is_node_alive_variant(_transition_service)
		and _transition_service.is_inside_tree()
	)
	if use_transition:
		if (
			old_room != null
			and _is_node_alive_variant(old_room)
			and _transition_service.get_active_scene() != old_room
			and (old_room as Node).get_parent() == _world_container
		):
			var attach_err := _transition_service.attach_initial_scene(_world_container, old_room as Node)
			if attach_err != OK:
				_unlock_op()
				return attach_err
		var before_activate := func(candidate: Node) -> Error:
			var stage2_err := _run_stage2_before_retire(candidate, next_mode, old_room, old_mode, start_tree_gen, prep)
			if stage2_err != OK:
				return stage2_err
			# 在新房间 add_child 完成 _ready 后、淡入开始前的黑屏瞬间即同步状态/位置/相机，避免淡入期间角色瞬移跳闪；
			# 若阶段 3 准备失败（如自定义模式 activate 返回错误），立即停用并退役候选房，
			# 防止淡入展示未激活房间、发射虚假 transition_finished 或在 L2 切场服务残留死房引用。
			candidate.ready.connect(func() -> void:
				_prepare_entered_room(candidate, next_mode, map_id, entry_id, clean_placement, start_tree_gen, prep)
				if not bool(prep["prepared"]):
					if bool(prep.get("activated_next", false)):
						next_mode.deactivate()
						prep["activated_next"] = false
					_retire_room_node(candidate)
			, CONNECT_ONE_SHOT)
			return OK
		var trans_res := await _transition_service.transition_to_packed(
			_world_container,
			map_scene,
			StringName(map_id),
			fade_duration_sec,
			before_activate
		)
		var err_code: Error = trans_res.get("error", ERR_CANT_CREATE) as Error
		if not _is_op_intact(start_tree_gen):
			_abort_failed_enter(prep, next_mode, old_room, old_mode, old_map_id, old_saved_loc)
			return ERR_UNAVAILABLE
		if not bool(trans_res.get("ok", false)):
			_abort_failed_enter(prep, next_mode, old_room, old_mode, old_map_id, old_saved_loc)
			var early_prep_err: Error = prep.get("prep_err", OK) as Error
			return early_prep_err if early_prep_err != OK else err_code
		new_room = trans_res.get("scene", null) as Node
		if not _is_candidate_ready_intact(new_room, start_tree_gen):
			_abort_failed_enter(prep, next_mode, old_room, old_mode, old_map_id, old_saved_loc)
			return ERR_UNAVAILABLE
		if not bool(prep["prepared"]):
			var prep_err: Error = prep.get("prep_err", ERR_UNAVAILABLE) as Error
			if prep_err == OK:
				_prepare_entered_room(new_room, next_mode, map_id, entry_id, clean_placement, start_tree_gen, prep)
		if not bool(prep["prepared"]) or not _is_candidate_ready_intact(new_room, start_tree_gen):
			var final_prep_err: Error = prep.get("prep_err", ERR_UNAVAILABLE) as Error
			_abort_failed_enter(prep, next_mode, old_room, old_mode, old_map_id, old_saved_loc)
			return final_prep_err if final_prep_err != OK else ERR_UNAVAILABLE
		# 若旧房间此前已脱离容器处于游离状态而未被 SceneTransitionService 托管，切房成功后统一回收避免孤儿泄漏
		if old_room != null and old_room != new_room and is_instance_valid(old_room) and old_room is Node and (old_room as Node).get_parent() == null:
			_retire_room_node(old_room)
	else:
		var candidate := map_scene.instantiate()
		if not _is_node_alive_variant(candidate):
			_unlock_op()
			return ERR_CANT_CREATE
		var stage2_err := _run_stage2_before_retire(candidate, next_mode, old_room, old_mode, start_tree_gen, prep)
		if stage2_err != OK:
			_abort_failed_enter(prep, next_mode, old_room, old_mode, old_map_id, old_saved_loc)
			return stage2_err
		if old_room != null and is_instance_valid(old_room) and old_room is Node:
			_retire_room_node(old_room)
		if not _is_candidate_stage_intact(candidate, start_tree_gen):
			_abort_failed_enter(prep, next_mode, old_room, old_mode, old_map_id, old_saved_loc)
			return ERR_UNAVAILABLE
		_world_container.add_child(candidate)
		if not _is_candidate_ready_intact(candidate, start_tree_gen):
			_abort_failed_enter(prep, next_mode, old_room, old_mode, old_map_id, old_saved_loc)
			return ERR_UNAVAILABLE
		new_room = candidate
		_prepare_entered_room(new_room, next_mode, map_id, entry_id, clean_placement, start_tree_gen, prep)
		if not bool(prep["prepared"]) or not _is_candidate_ready_intact(new_room, start_tree_gen):
			var direct_err: Error = prep.get("prep_err", ERR_UNAVAILABLE) as Error
			_abort_failed_enter(prep, next_mode, old_room, old_mode, old_map_id, old_saved_loc)
			return direct_err if direct_err != OK else ERR_UNAVAILABLE

	var effective_loc := prep["effective_loc"] as LocationRecord
	if effective_loc == null or not effective_loc.is_valid():
		effective_loc = LocationRecord.create(map_id, entry_id, {})

	var prev_mode_set_locked := _mode_set_locked
	_inflight_room = null
	_inflight_mode = null
	_inflight_camera_synced = false
	_active_map_id = map_id
	_active_entry_id = entry_id
	_active_mode_id = resolved_mode_id
	_active_mode = next_mode
	_active_room = new_room
	_mode_set_locked = true

	# 阶段 4 最终提交分界线（ADR-0007 / ADR-0009）：set_location 返回 OK 才视为正式提交；
	# 提交返回非 OK（如超出 WorldState 节点预算）须清理新房、恢复装配锁状态并返回原错误码；
	# 提交返回 OK 后领域变化与新房替换已生效，观察者令协调器离树不再反悔销毁新房或返回失败。
	var loc_err := _world_state.set_location(effective_loc)
	if loc_err != OK:
		_mode_set_locked = prev_mode_set_locked
		_clear_active_refs_without_free()
		if next_mode != null:
			next_mode.deactivate()
		_retire_room_node(new_room)
		_clear_camera_binding()
		_unlock_op()
		if is_instance_valid(self) and not is_queued_for_deletion() and is_inside_tree() and not old_map_id.is_empty():
			map_exited.emit(old_map_id)
		return loc_err
	if _finalize_if_room_destroyed_post_commit(new_room, next_mode, old_map_id, start_tree_gen):
		return OK

	if _is_op_intact(start_tree_gen) and _is_world_container_ready() and new_room.is_inside_tree():
		_sync_audio_for_room(new_room, start_tree_gen)
		if _finalize_if_room_destroyed_post_commit(new_room, next_mode, old_map_id, start_tree_gen):
			return OK

	# 发射 map_exited 期间维持操作锁，防止回调在 map_entered 发出前重入挂起/清房/切房造成乱序
	if not old_map_id.is_empty() and _is_op_intact(start_tree_gen):
		map_exited.emit(old_map_id)
		if _finalize_if_room_destroyed_post_commit(new_room, next_mode, "", start_tree_gen):
			return OK

	var can_emit_entered := (
		_is_op_intact(start_tree_gen)
		and _is_world_container_ready()
		and _active_room == new_room
		and _is_node_alive_variant(new_room)
		and new_room.is_inside_tree()
		and not _suspended
	)
	if not can_emit_entered and next_mode != null:
		next_mode.halt_motion()
	_unlock_op()
	if can_emit_entered:
		map_entered.emit(map_id, resolved_mode_id, new_room)
	return OK


## 挂起当前活动房间（供进战斗使用）：保留房间实例不销毁，记录返回位置并暂停房间处理与可见性。
func suspend_active_map() -> Dictionary:
	if _deleting:
		return {"ok": false, "error": ERR_UNAVAILABLE, "return_location": null}
	if _is_busy() or _suspended:
		return {"ok": false, "error": ERR_BUSY, "return_location": null}
	if is_queued_for_deletion() or not is_inside_tree():
		return {"ok": false, "error": ERR_UNAVAILABLE, "return_location": null}
	if not _configured or _active_mode == null or not _is_active_room_alive() or not _active_room.is_inside_tree():
		return {"ok": false, "error": ERR_DOES_NOT_EXIST, "return_location": null}

	var start_tree_gen := _tree_gen
	_op_active = true
	var map_id := _active_map_id
	var entry_id := _active_entry_id
	var room := _active_room
	var mode := _active_mode

	mode.halt_motion()
	if not _is_state_transition_intact(start_tree_gen, room, mode):
		_finalize_failed_suspend(room, false, Node.PROCESS_MODE_INHERIT, true)
		return {"ok": false, "error": ERR_UNAVAILABLE, "return_location": null}

	_save_room_state_if_supported(room)
	if not _is_state_transition_intact(start_tree_gen, room, mode):
		_finalize_failed_suspend(room, false, Node.PROCESS_MODE_INHERIT, true)
		return {"ok": false, "error": ERR_UNAVAILABLE, "return_location": null}

	var ret_loc := _capture_safe_location(mode, map_id, entry_id)
	if not _is_state_transition_intact(start_tree_gen, room, mode):
		_finalize_failed_suspend(room, false, Node.PROCESS_MODE_INHERIT, true)
		return {"ok": false, "error": ERR_UNAVAILABLE, "return_location": null}

	# 先固化挂起快照与 _suspended 态再修改 process_mode / visible，防止 visibility_changed 回调观测到半残状态
	var orig_process_mode := room.process_mode
	var orig_visible := (room as CanvasItem).visible if (room is CanvasItem) else true
	_saved_room_process_mode = orig_process_mode
	_saved_room_visible = orig_visible
	_suspended = true
	_suspended_location = ret_loc.clone()
	room.process_mode = Node.PROCESS_MODE_DISABLED
	if room is CanvasItem:
		(room as CanvasItem).visible = false
	if not _is_state_transition_intact(start_tree_gen, room, mode) or not _suspended:
		_finalize_failed_suspend(room, true, orig_process_mode, orig_visible)
		return {"ok": false, "error": ERR_UNAVAILABLE, "return_location": null}

	var loc_err := _world_state.set_location(ret_loc)
	if loc_err != OK:
		_finalize_failed_suspend(room, true, orig_process_mode, orig_visible)
		return {"ok": false, "error": loc_err, "return_location": null}
	if not _is_state_transition_intact(start_tree_gen, room, mode) or not _suspended:
		_finalize_failed_suspend(room, true, orig_process_mode, orig_visible)
		return {"ok": false, "error": ERR_UNAVAILABLE, "return_location": null}

	_unlock_op()
	map_suspended.emit(map_id, ret_loc.clone())
	return {"ok": true, "error": OK, "return_location": ret_loc.clone()}


## 恢复此前挂起的房间、坐标与相机跟随目标。
func resume_suspended_map() -> Error:
	if _deleting:
		return ERR_UNAVAILABLE
	if _is_busy():
		return ERR_BUSY
	if not _suspended:
		return ERR_DOES_NOT_EXIST
	if is_queued_for_deletion() or not is_inside_tree():
		return ERR_UNAVAILABLE
	if not _is_active_room_alive() or _active_mode == null:
		_op_active = true
		_cleanup_stale_active_state()
		_unlock_op()
		return ERR_UNAVAILABLE
	if not _active_room.is_inside_tree():
		return ERR_UNAVAILABLE

	var start_tree_gen := _tree_gen
	_op_active = true
	var map_id := _active_map_id
	var room := _active_room
	var mode := _active_mode
	var saved_loc := _suspended_location

	room.process_mode = _saved_room_process_mode
	if room is CanvasItem:
		(room as CanvasItem).visible = _saved_room_visible
	if not _is_state_transition_intact(start_tree_gen, room, mode):
		_finalize_failed_resume(room, saved_loc)
		return ERR_UNAVAILABLE

	var actor := _resolve_room_actor(room)
	if not _is_state_transition_intact(start_tree_gen, room, mode):
		_finalize_failed_resume(room, saved_loc)
		return ERR_UNAVAILABLE

	var restore_loc := saved_loc if saved_loc != null else _world_state.get_location()
	mode.apply_location(restore_loc)
	if not _is_state_transition_intact(start_tree_gen, room, mode):
		_finalize_failed_resume(room, saved_loc)
		return ERR_UNAVAILABLE

	mode.halt_motion()
	if not _is_state_transition_intact(start_tree_gen, room, mode):
		_finalize_failed_resume(room, saved_loc)
		return ERR_UNAVAILABLE

	_suspended = false
	_suspended_location = null
	_sync_camera_for_room(room, actor, start_tree_gen)
	if not _is_state_transition_intact(start_tree_gen, room, mode) or _suspended:
		_finalize_failed_resume(room, saved_loc)
		return ERR_UNAVAILABLE

	_unlock_op()
	map_resumed.emit(map_id)
	return OK


## 将当前活动房间的真实位置、入口标识与房间自定义状态同步写入 WorldState（供手动存档前调用，ADR-0013）。
## 仅同步探索领域状态，不负责槽位写盘或业务存档权限决策；遵守 ADR-0009 单操作所有权。
func sync_active_location() -> Error:
	if _deleting or is_queued_for_deletion() or not is_inside_tree():
		return ERR_UNAVAILABLE
	if not _configured or _world_state == null:
		return ERR_UNCONFIGURED
	if _is_busy() or _suspended:
		return ERR_BUSY
	if _active_mode == null or not _is_active_room_alive() or not _active_room.is_inside_tree():
		return ERR_DOES_NOT_EXIST

	var start_tree_gen := _tree_gen
	_op_active = true
	var room := _active_room
	var mode := _active_mode
	var map_id := _active_map_id
	var entry_id := _active_entry_id

	# 内置 2D 位置探索模式要求受控主角有效且坐标有限，避免无声回退为空 placement 掩盖位置采集失败
	var is_builtin_2d_mode := (mode is TopDownExplorationMode or mode is SideScrollExplorationMode)
	if is_builtin_2d_mode:
		var actor := mode.get_actor()
		if not _is_node_alive_variant(actor) or not (actor is Node2D) or not (actor as Node2D).is_inside_tree() or not (actor as Node2D).position.is_finite():
			_unlock_op()
			return ERR_INVALID_DATA

	var raw_loc: Variant = mode.capture_location(map_id, entry_id)
	if not _is_state_transition_intact(start_tree_gen, room, mode):
		if not _is_active_room_alive():
			_cleanup_stale_active_state()
		_unlock_op()
		return ERR_UNAVAILABLE
	if not (raw_loc is LocationRecord):
		_unlock_op()
		return ERR_INVALID_DATA
	var captured := raw_loc as LocationRecord
	if not captured.is_valid() or captured.map_id != map_id:
		_unlock_op()
		return ERR_INVALID_DATA
	if is_builtin_2d_mode and captured.placement.is_empty():
		_unlock_op()
		return ERR_INVALID_DATA

	_save_room_state_if_supported(room)
	if not _is_state_transition_intact(start_tree_gen, room, mode):
		if not _is_active_room_alive():
			_cleanup_stale_active_state()
		_unlock_op()
		return ERR_UNAVAILABLE

	var loc_err := _world_state.set_location(captured.clone())
	_unlock_op()
	return loc_err


## 显式清理并释放当前活动或已挂起的房间（例如战败回标题前调用）。
func clear_active_map() -> Error:
	if _deleting:
		return ERR_UNAVAILABLE
	if _is_busy():
		return ERR_BUSY
	var had_live_room := _is_active_room_alive()
	var has_any_state := (
		had_live_room
		or _active_room != null
		or _active_mode != null
		or not _active_map_id.is_empty()
		or _suspended
	)
	if not has_any_state:
		return OK
	_op_active = true
	var old_map_id := _active_map_id if had_live_room else ""
	var old_room: Variant = _active_room if (is_instance_valid(_active_room) and _active_room is Node) else null
	var old_mode := _active_mode
	_clear_active_refs_without_free()
	if old_mode != null:
		old_mode.deactivate()
	if old_room != null and is_instance_valid(old_room) and old_room is Node:
		_retire_room_node(old_room)
	_clear_camera_binding()
	_unlock_op()
	if is_instance_valid(self) and not is_queued_for_deletion() and is_inside_tree() and not old_map_id.is_empty():
		map_exited.emit(old_map_id)
	return OK


func request_map_exit(request: MapExitRequest) -> Error:
	if request == null or not request.is_valid():
		return ERR_INVALID_PARAMETER
	if _deleting:
		return ERR_UNAVAILABLE
	if _is_busy() or _suspended:
		return ERR_BUSY
	if is_queued_for_deletion() or not is_inside_tree():
		return ERR_UNAVAILABLE
	if not _is_active_room_alive() or not _active_room.is_inside_tree():
		return ERR_DOES_NOT_EXIST
	map_exit_requested.emit(request.clone())
	return OK


func emit_encounter(trigger: EncounterTrigger) -> Error:
	if trigger == null or not trigger.is_valid():
		return ERR_INVALID_PARAMETER
	if _deleting:
		return ERR_UNAVAILABLE
	if _is_busy() or _suspended:
		return ERR_BUSY
	if is_queued_for_deletion() or not is_inside_tree():
		return ERR_UNAVAILABLE
	if not _is_active_room_alive() or not _active_room.is_inside_tree():
		return ERR_DOES_NOT_EXIST
	encounter_requested.emit(trigger.clone())
	return OK


func _physics_process(delta: float) -> void:
	step_physics(delta)


## 显式物理步进入口（便于无头测试确定性推进）。
func step_physics(delta: float) -> void:
	if _is_busy() or _suspended or _active_mode == null or not _is_active_room_alive() or not _active_room.is_inside_tree():
		return
	var controllable := can_accept_gameplay_control()
	if not is_instance_valid(self) or _is_busy() or _suspended or _active_mode == null or not _is_active_room_alive() or not _active_room.is_inside_tree():
		return
	_active_mode.step_physics(delta, _input_service, controllable)


func _on_action_pressed(action: StringName, context: StringName) -> void:
	if action != InputActionService.ACTION_CONFIRM or context != FocusStackService.DEFAULT_CONTEXT:
		return
	if not can_accept_gameplay_control():
		return
	var hit: Variant = _active_mode.probe_interaction()
	if not is_instance_valid(self) or not can_accept_gameplay_control():
		return
	if not (hit is Dictionary) or not bool((hit as Dictionary).get("found", false)):
		return
	var hit_dict := hit as Dictionary
	var id_val: Variant = hit_dict.get("id", "")
	if not (id_val is String or id_val is StringName):
		return
	var id_str := String(id_val)
	if id_str.is_empty() or id_str.strip_edges() != id_str:
		return
	var payload_val: Variant = hit_dict.get("payload", {})
	if not (payload_val is Dictionary):
		return
	var san := LocationRecord.sanitize_json_value(payload_val, 0)
	if not bool(san.get("ok", false)) or not (san["value"] is Dictionary):
		return
	interaction_requested.emit(id_str, san["value"] as Dictionary)


func _on_focus_context_changed(_prev_context: StringName, _active_context: StringName) -> void:
	if not can_accept_gameplay_control() and _active_mode != null:
		_active_mode.halt_motion()


func _on_lifecycle_input_reset() -> void:
	if _active_mode != null:
		_active_mode.halt_motion()


func _connect_services() -> void:
	if _input_service != null and is_instance_valid(_input_service):
		if not _input_service.action_pressed.is_connected(_on_action_pressed):
			_input_service.action_pressed.connect(_on_action_pressed)
	if _focus_service != null and is_instance_valid(_focus_service):
		if not _focus_service.active_context_changed.is_connected(_on_focus_context_changed):
			_focus_service.active_context_changed.connect(_on_focus_context_changed)
	if _lifecycle_service != null and is_instance_valid(_lifecycle_service):
		if not _lifecycle_service.input_reset_requested.is_connected(_on_lifecycle_input_reset):
			_lifecycle_service.input_reset_requested.connect(_on_lifecycle_input_reset)


func _disconnect_services() -> void:
	if _input_service != null and is_instance_valid(_input_service):
		if _input_service.action_pressed.is_connected(_on_action_pressed):
			_input_service.action_pressed.disconnect(_on_action_pressed)
	if _focus_service != null and is_instance_valid(_focus_service):
		if _focus_service.active_context_changed.is_connected(_on_focus_context_changed):
			_focus_service.active_context_changed.disconnect(_on_focus_context_changed)
	if _lifecycle_service != null and is_instance_valid(_lifecycle_service):
		if _lifecycle_service.input_reset_requested.is_connected(_on_lifecycle_input_reset):
			_lifecycle_service.input_reset_requested.disconnect(_on_lifecycle_input_reset)


func _is_world_container_ready() -> bool:
	return _is_node_alive_variant(_world_container) and _world_container.is_inside_tree()


func _is_op_intact(start_tree_gen: int) -> bool:
	return (
		is_instance_valid(self)
		and not _deleting
		and not is_queued_for_deletion()
		and is_inside_tree()
		and _tree_gen == start_tree_gen
	)


func _is_state_transition_intact(start_tree_gen: int, room: Variant, mode: ExplorationMode) -> bool:
	return (
		_is_op_intact(start_tree_gen)
		and _is_node_alive_variant(room)
		and (room as Node).is_inside_tree()
		and _active_room == room
		and _active_mode == mode
	)


func _is_candidate_stage_intact(candidate: Variant, start_tree_gen: int) -> bool:
	return _is_op_intact(start_tree_gen) and _is_world_container_ready() and _is_node_alive_variant(candidate)


func _is_candidate_ready_intact(candidate: Variant, start_tree_gen: int) -> bool:
	return _is_candidate_stage_intact(candidate, start_tree_gen) and (candidate as Node).is_inside_tree()


func _run_stage2_before_retire(
	candidate: Node,
	next_mode: ExplorationMode,
	old_room: Variant,
	old_mode: ExplorationMode,
	start_tree_gen: int,
	prep: Dictionary
) -> Error:
	# 先登记候选节点再做完整性校验，确保直挂路径在实例化 _init() 令容器/协调器失活时也能可靠回收，零孤儿泄漏
	prep["candidate"] = candidate
	_inflight_room = candidate
	_inflight_mode = next_mode
	if not _is_op_intact(start_tree_gen) or not _is_world_container_ready():
		return ERR_UNAVAILABLE
	if not _is_node_alive_variant(candidate):
		return ERR_CANT_CREATE
	var val_err := next_mode.validate_room(candidate)
	if val_err != OK:
		return val_err
	if not _is_candidate_stage_intact(candidate, start_tree_gen):
		return ERR_UNAVAILABLE
	if _is_node_alive_variant(old_room):
		_save_room_state_if_supported(old_room)
		if not _is_candidate_stage_intact(candidate, start_tree_gen):
			return ERR_UNAVAILABLE
	if old_mode != null:
		old_mode.deactivate()
		prep["deactivated_old"] = true
		if not _is_candidate_stage_intact(candidate, start_tree_gen):
			return ERR_UNAVAILABLE
	return OK


func _unlock_op() -> void:
	if is_instance_valid(self):
		_op_active = false
		_entering_map = false
		_inflight_room = null
		_inflight_mode = null
		_inflight_camera_synced = false


func _finalize_failed_suspend(
	room: Variant,
	applied_freeze: bool,
	orig_process_mode: Node.ProcessMode,
	orig_visible: bool
) -> void:
	if not is_instance_valid(self):
		return
	var room_node: Node = (room as Node) if (is_instance_valid(room) and room is Node) else null
	if room_node != null and _active_room == room_node and _is_active_room_alive():
		if applied_freeze:
			_suspended = false
			_suspended_location = null
			room_node.process_mode = orig_process_mode
			if room_node is CanvasItem:
				(room_node as CanvasItem).visible = orig_visible
	elif not _is_active_room_alive():
		_cleanup_stale_active_state()
	_unlock_op()


func _finalize_failed_resume(room: Variant, saved_loc: LocationRecord) -> void:
	if not is_instance_valid(self):
		return
	var room_node: Node = (room as Node) if (is_instance_valid(room) and room is Node) else null
	if room_node != null and _active_room == room_node and _is_active_room_alive():
		_suspended = true
		_suspended_location = saved_loc
		room_node.process_mode = Node.PROCESS_MODE_DISABLED
		if room_node is CanvasItem:
			(room_node as CanvasItem).visible = false
	elif not _is_active_room_alive():
		_cleanup_stale_active_state()
	_unlock_op()


func _prepare_entered_room(
	candidate: Node,
	next_mode: ExplorationMode,
	map_id: String,
	entry_id: String,
	clean_placement: Dictionary,
	start_tree_gen: int,
	prep: Dictionary
) -> void:
	if not _is_candidate_ready_intact(candidate, start_tree_gen):
		prep["prep_err"] = ERR_UNAVAILABLE
		return
	_restore_room_state_if_supported(candidate)
	if not _is_candidate_ready_intact(candidate, start_tree_gen):
		prep["prep_err"] = ERR_UNAVAILABLE
		return
	var actor := _resolve_room_actor(candidate)
	if not _is_candidate_ready_intact(candidate, start_tree_gen):
		prep["prep_err"] = ERR_UNAVAILABLE
		return
	var act_err := next_mode.activate(candidate, actor)
	if act_err != OK:
		prep["prep_err"] = act_err
		return
	prep["activated_next"] = true
	if not _is_candidate_ready_intact(candidate, start_tree_gen):
		prep["prep_err"] = ERR_UNAVAILABLE
		return
	var requested_loc := LocationRecord.create(map_id, entry_id, clean_placement)
	next_mode.apply_location(requested_loc)
	if not _is_candidate_ready_intact(candidate, start_tree_gen):
		prep["prep_err"] = ERR_UNAVAILABLE
		return
	prep["effective_loc"] = _capture_safe_location(next_mode, map_id, entry_id)
	if not _is_candidate_ready_intact(candidate, start_tree_gen):
		prep["prep_err"] = ERR_UNAVAILABLE
		return
	prep["camera_synced"] = true
	_inflight_camera_synced = true
	_sync_camera_for_room(candidate, actor, start_tree_gen)
	if not _is_candidate_ready_intact(candidate, start_tree_gen):
		prep["prep_err"] = ERR_UNAVAILABLE
		return
	prep["prepared"] = true
	prep["prep_err"] = OK


func _degrade_dead_old_room_in_abort(
	old_room_node: Variant,
	old_mode: ExplorationMode,
	deactivate_old_mode: bool,
	old_map_id: String,
	pending_room: Variant = null
) -> void:
	_clear_active_refs_without_free()
	if deactivate_old_mode and old_mode != null:
		old_mode.deactivate()
	if old_room_node != null and is_instance_valid(old_room_node) and old_room_node is Node:
		_retire_room_node(old_room_node)
	_clear_owned_camera_binding_from_record(old_room_node, pending_room)
	_unlock_op()
	if is_instance_valid(self) and not is_queued_for_deletion() and is_inside_tree() and not old_map_id.is_empty():
		map_exited.emit(old_map_id)


func _abort_failed_enter(
	prep: Dictionary,
	next_mode: ExplorationMode,
	old_room: Variant,
	old_mode: ExplorationMode,
	old_map_id: String,
	old_saved_loc: LocationRecord
) -> void:
	var cand: Variant = prep.get("candidate", null)
	var cand_node: Node = (cand as Node) if (is_instance_valid(cand) and cand is Node) else null
	var old_room_node: Node = (old_room as Node) if (is_instance_valid(old_room) and old_room is Node) else null
	# 必须以不可变 old_map_id 判定是否曾有旧房：Godot 4 中同步 free() 后的已释放对象与 null 比较可能为 false
	var had_old_room := not old_map_id.is_empty()

	if bool(prep.get("prepared", false)) or bool(prep.get("activated_next", false)):
		next_mode.deactivate()
	if cand_node != null and is_instance_valid(cand_node):
		_retire_room_node(cand_node)

	if not is_instance_valid(self):
		return

	if _is_node_alive_variant(old_room_node):
		if (
			bool(prep.get("deactivated_old", false))
			and _active_room == old_room_node
			and _active_mode == old_mode
			and old_mode != null
			and not _suspended
		):
			var old_actor: Variant = _resolve_room_actor(old_room_node)
			var react_err: Error = ERR_UNAVAILABLE
			if _is_node_alive_variant(old_room_node):
				react_err = old_mode.activate(old_room_node, old_actor if _is_node_alive_variant(old_actor) else null)
			if react_err != OK or not _is_node_alive_variant(old_room_node):
				_degrade_dead_old_room_in_abort(old_room_node, old_mode, react_err == OK, old_map_id, cand_node)
				return
			if old_saved_loc != null:
				old_mode.apply_location(old_saved_loc)
			if not _is_node_alive_variant(old_room_node):
				_degrade_dead_old_room_in_abort(old_room_node, old_mode, true, old_map_id, cand_node)
				return
			if not _deleting and not is_queued_for_deletion() and old_room_node.is_inside_tree():
				_sync_camera_for_room(old_room_node, old_actor)
				if not _is_node_alive_variant(old_room_node):
					_degrade_dead_old_room_in_abort(old_room_node, old_mode, true, old_map_id, cand_node)
					return
			elif bool(prep.get("camera_synced", false)):
				_clear_owned_camera_binding_from_record(old_room_node, cand_node)
		elif bool(prep.get("camera_synced", false)):
			if not _deleting and not is_queued_for_deletion() and _is_node_alive_variant(old_room_node) and old_room_node.is_inside_tree():
				_sync_camera_for_room(old_room_node, _resolve_room_actor(old_room_node))
			else:
				_clear_owned_camera_binding_from_record(old_room_node, cand_node)
		_unlock_op()
		return

	if had_old_room:
		_degrade_dead_old_room_in_abort(
			old_room_node,
			old_mode,
			not bool(prep.get("deactivated_old", false)),
			old_map_id,
			cand_node
		)
		return

	if bool(prep.get("prepared", false)) or bool(prep.get("camera_synced", false)):
		_clear_owned_camera_binding_from_record(old_room_node, cand_node)
	_unlock_op()


func _finalize_if_room_destroyed_post_commit(
	new_room: Variant,
	next_mode: ExplorationMode,
	pending_old_map_id: String,
	start_tree_gen: int
) -> bool:
	if not is_instance_valid(self):
		return true
	if _is_node_alive_variant(new_room):
		return false
	_clear_active_refs_without_free()
	if next_mode != null:
		next_mode.deactivate()
	if new_room != null and is_instance_valid(new_room) and new_room is Node:
		_retire_room_node(new_room)
	_clear_camera_binding()
	_unlock_op()
	if not pending_old_map_id.is_empty() and _is_op_intact(start_tree_gen):
		map_exited.emit(pending_old_map_id)
	return true


func _cleanup_stale_active_state() -> void:
	var stale_room: Variant = _active_room
	var old_mode := _active_mode
	_clear_active_refs_without_free()
	if old_mode != null:
		old_mode.deactivate()
	if stale_room != null and is_instance_valid(stale_room) and stale_room is Node:
		_retire_room_node(stale_room)
	_clear_camera_binding()


func _is_busy() -> bool:
	return _op_active or _entering_map


func _select_mode(mode_id: StringName) -> Object:
	if _mode_choices == null:
		return _default_mode if mode_id.is_empty() else null
	return _mode_choices.select(mode_id)


func _is_active_room_alive() -> bool:
	return _is_node_alive_variant(_active_room)


static func _is_node_alive_variant(node: Variant) -> bool:
	return node != null and is_instance_valid(node) and (node is Node) and not (node as Node).is_queued_for_deletion()


## 安全回收退役房间：立刻从父容器摘除并排入 queue_free()，既确保单活动地图不变量立即生效，
## 又避免在房间自身信号（如 visibility_changed / tree_exiting）回调栈上同步 free() 触发锁定对象报错。
static func _retire_room_node(node: Variant) -> void:
	if not is_instance_valid(node) or not (node is Node):
		return
	var room_node := node as Node
	var parent := room_node.get_parent()
	if parent != null:
		parent.remove_child(room_node)
	if is_instance_valid(room_node) and not room_node.is_queued_for_deletion():
		room_node.queue_free()


func _clear_active_refs_without_free() -> void:
	_active_map_id = ""
	_active_entry_id = ""
	_active_mode_id = &""
	_active_mode = null
	_active_room = null
	_suspended = false
	_suspended_location = null


static func _capture_safe_location(mode: ExplorationMode, map_id: String, entry_id: String) -> LocationRecord:
	if mode != null:
		var raw: Variant = mode.capture_location(map_id, entry_id)
		if raw is LocationRecord:
			var rec := raw as LocationRecord
			if rec.is_valid() and rec.map_id == map_id:
				return rec.clone()
	return LocationRecord.create(map_id, entry_id, {})


static func _resolve_room_actor(room: Variant) -> Node:
	if not _is_node_alive_variant(room):
		return null
	var room_node := room as Node
	if room_node.has_method("get_exploration_actor"):
		var custom_actor: Variant = room_node.call("get_exploration_actor")
		if _is_node_alive_variant(custom_actor):
			return custom_actor as Node
		if not _is_node_alive_variant(room_node):
			return null
	var direct := room_node.get_node_or_null("Player")
	return direct if _is_node_alive_variant(direct) else null


func _save_room_state_if_supported(room: Variant) -> void:
	if _is_node_alive_variant(room) and (room as Node).has_method("save_room_state") and _world_state != null:
		(room as Node).call("save_room_state", _world_state)


func _restore_room_state_if_supported(room: Variant) -> void:
	if _is_node_alive_variant(room) and (room as Node).has_method("restore_room_state") and _world_state != null:
		(room as Node).call("restore_room_state", _world_state)


func _reset_synced_camera_record() -> void:
	_synced_camera_target = null
	_synced_camera_has_bounds = false
	_synced_camera_bounds = Rect2i()


static func _is_node_in_room_subtree(room: Variant, node: Node) -> bool:
	if not is_instance_valid(room) or not (room is Node) or not is_instance_valid(node):
		return false
	var room_node := room as Node
	return node == room_node or room_node.is_ancestor_of(node)


func _clear_camera_binding() -> void:
	_reset_synced_camera_record()
	if not is_instance_valid(self) or not _is_node_alive_variant(_camera_service):
		return
	_camera_service.set_follow_target(null, false)
	if is_instance_valid(self) and _is_node_alive_variant(_camera_service):
		_camera_service.clear_bounds()


func _clear_owned_camera_binding_from_record(old_room: Variant, pending_room: Variant) -> void:
	var synced_target: Variant = _synced_camera_target.get_ref() if _synced_camera_target != null else null
	var synced_has_bounds := _synced_camera_has_bounds
	var synced_bounds := _synced_camera_bounds
	_reset_synced_camera_record()
	_clear_owned_camera_binding(old_room, pending_room, synced_target, synced_has_bounds, synced_bounds)


func _clear_owned_camera_binding(
	old_room: Variant,
	pending_room: Variant,
	synced_target: Variant,
	synced_has_bounds: bool,
	synced_bounds: Rect2i
) -> void:
	if not is_instance_valid(self) or not _is_node_alive_variant(_camera_service):
		return
	var current_target := _camera_service.get_follow_target()
	var target_belongs_to_runner: bool = (
		current_target != null
		and (
			(is_instance_valid(synced_target) and current_target == synced_target)
			or _is_node_in_room_subtree(old_room, current_target)
			or _is_node_in_room_subtree(pending_room, current_target)
		)
	)
	var camera_taken_over := current_target != null and not target_belongs_to_runner
	if target_belongs_to_runner:
		_camera_service.set_follow_target(null, false)
	if (
		not camera_taken_over
		and synced_has_bounds
		and is_instance_valid(self)
		and _is_node_alive_variant(_camera_service)
		and _camera_service.get_follow_target() == null
		and _camera_service.has_bounds()
		and _camera_service.get_bounds() == synced_bounds
	):
		_camera_service.clear_bounds()


func _can_sync_camera_for_room(room: Variant, expected_tree_gen: int) -> bool:
	if expected_tree_gen >= 0:
		if not _is_op_intact(expected_tree_gen):
			return false
	elif not is_instance_valid(self) or _deleting or is_queued_for_deletion():
		return false
	return (
		_camera_service != null
		and is_instance_valid(_camera_service)
		and _is_node_alive_variant(room)
		and (room as Node).is_inside_tree()
	)


func _sync_camera_for_room(room: Variant, actor: Variant, expected_tree_gen: int = -1) -> void:
	if not _can_sync_camera_for_room(room, expected_tree_gen):
		return
	var applied_bounds := false
	if (room as Node).has_method("get_room_camera_bounds"):
		var bounds_val: Variant = (room as Node).call("get_room_camera_bounds")
		if not _can_sync_camera_for_room(room, expected_tree_gen):
			return
		if bounds_val is Rect2i and (bounds_val as Rect2i).size.x > 0 and (bounds_val as Rect2i).size.y > 0:
			var candidate_rect := bounds_val as Rect2i
			if _camera_service.set_bounds(candidate_rect) == OK:
				applied_bounds = true
				_synced_camera_has_bounds = true
				_synced_camera_bounds = candidate_rect
	if not _can_sync_camera_for_room(room, expected_tree_gen):
		return
	if not applied_bounds:
		_synced_camera_has_bounds = false
		_synced_camera_bounds = Rect2i()
		_camera_service.clear_bounds()
	if not _can_sync_camera_for_room(room, expected_tree_gen):
		return
	if _is_node_alive_variant(actor) and actor is Node2D:
		_synced_camera_target = weakref(actor)
		_camera_service.set_follow_target(actor as Node2D, true)
	else:
		_synced_camera_target = null
		_camera_service.set_follow_target(null, false)


func _sync_audio_for_room(room: Variant, start_tree_gen: int) -> void:
	if not _is_op_intact(start_tree_gen):
		return
	if _audio_service == null or not is_instance_valid(_audio_service):
		return
	if not _is_node_alive_variant(room) or not (room as Node).is_inside_tree():
		return
	var room_node := room as Node
	if room_node.has_method("get_room_bgm_id") and room_node.has_method("get_room_bgm"):
		var track_id_val: Variant = room_node.call("get_room_bgm_id")
		if (
			not _is_op_intact(start_tree_gen)
			or not _is_node_alive_variant(room_node)
			or not room_node.is_inside_tree()
			or _audio_service == null
			or not is_instance_valid(_audio_service)
		):
			return
		var stream_val: Variant = room_node.call("get_room_bgm")
		if (
			not _is_op_intact(start_tree_gen)
			or not _is_node_alive_variant(room_node)
			or not room_node.is_inside_tree()
			or _audio_service == null
			or not is_instance_valid(_audio_service)
		):
			return
		if (track_id_val is StringName or track_id_val is String) and stream_val is AudioStream:
			var raw_track := String(track_id_val)
			var clean_track := raw_track.strip_edges()
			if not clean_track.is_empty() and clean_track == raw_track:
				_audio_service.play_bgm(StringName(clean_track), stream_val as AudioStream)
