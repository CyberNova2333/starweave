# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name BattleRunner
extends Node
## L3 战斗运行协调器。
## 维护「任一时刻最多一场活动战斗」「一次性装配截止（ADR-0007）」「单操作所有权（ADR-0009）」
## 与「单次幂等统一结算（ADR-0007 / ADR-0008）」：
## 逐遭遇选择战斗玩法、伤害公式与结算策略，自动协调战斗焦点栈、后台暂停、可选 BGM 压栈/恢复与永久销毁清理。

const BATTLE_FOCUS_CONTEXT := &"battle"

signal battle_started(encounter_id: String, mode_id: StringName)
signal battle_finished(result: BattleResult)
signal battle_cancelled(encounter_id: String)
signal battle_settlement_failed(result: BattleResult, error: Error)

var _battle_container: Node = null
var _world_state: WorldState = null
var _input_service: InputActionService = null
var _focus_service: FocusStackService = null
var _lifecycle_service: AppLifecycleService = null
var _action_catalog: ActionCatalog = null
var _audio_service: AudioService = null
var _configured: bool = false

var _default_mode: BulletTurnBattleSession = null
var _mode_choices: ImplementationSet = null
var _default_mode_id: StringName = &""
var _mode_set_locked: bool = false

var _default_formula: DamageFormulaPolicy = null
var _formula_choices: ImplementationSet = null
var _default_formula_id: StringName = &""
var _formula_set_locked: bool = false

var _default_policy: BattleSettlementPolicy = null
var _policy_choices: ImplementationSet = null
var _default_policy_id: StringName = &""
var _policy_set_locked: bool = false

var _battle_active: bool = false
var _settled: bool = false
var _op_active: bool = false
var _deleting: bool = false
var _tree_gen: int = 0

var _active_encounter_id: String = ""
var _active_mode_id: StringName = &""
var _active_session: BattleSession = null
var _active_policy: BattleSettlementPolicy = null
var _focus_token: int = 0
var _bgm_token: int = 0
var _pushed_bgm_id: StringName = &""


func _init() -> void:
	_default_mode = BulletTurnBattleSession.new()
	_default_formula = DamageFormulaPolicy.new()
	_default_policy = BattleSettlementPolicy.new()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		# 永久销毁与临时离树区分边界：
		# 临时 remove_child 仅断监听并冻结输入，不销毁战斗也不提前解锁；
		# 永久销毁触发 NOTIFICATION_PREDELETE，统一停用会话、回收 arena、归还焦点与托管 BGM，不提交未结算状态且不发信号。
		_deleting = true
		_tree_gen += 1
		_disconnect_services()
		var session := _active_session
		var token := _focus_token
		var bgm_token := _bgm_token
		var pushed_bgm_id := _pushed_bgm_id
		var audio_srv: Variant = _audio_service
		var focus_srv: Variant = _focus_service
		_clear_active_refs()
		_op_active = false
		if session != null:
			session.stop()
		if bgm_token > 0:
			_release_owned_bgm_on(audio_srv, bgm_token, pushed_bgm_id)
		if token > 0:
			_pop_focus_token_on(focus_srv, token)


func _exit_tree() -> void:
	_tree_gen += 1
	_disconnect_services()
	if _active_session != null:
		_active_session.halt_input()


func _enter_tree() -> void:
	if _configured and not _deleting:
		_connect_services()


## 装配战斗协调器所需的容器、L1 世界状态与 L2 服务（前 4 项必填，后 3 项按需可选）。
func configure(
	battle_container: Node,
	world_state: WorldState,
	input_service: InputActionService,
	focus_service: FocusStackService,
	lifecycle_service: AppLifecycleService = null,
	action_catalog: ActionCatalog = null,
	audio_service: AudioService = null
) -> Error:
	if _deleting or is_queued_for_deletion():
		return ERR_UNAVAILABLE
	if _op_active:
		return ERR_BUSY
	if _battle_active and _is_active_presentation_alive():
		return ERR_BUSY
	if not _is_node_alive_variant(battle_container):
		return ERR_INVALID_PARAMETER
	if world_state == null or not _is_node_alive_variant(input_service) or not _is_node_alive_variant(focus_service):
		return ERR_INVALID_PARAMETER
	if lifecycle_service != null and not _is_node_alive_variant(lifecycle_service):
		return ERR_INVALID_PARAMETER
	if audio_service != null and not _is_node_alive_variant(audio_service):
		return ERR_INVALID_PARAMETER

	# 若旧战斗的容器或受管 arena 已被外部提前销毁/移除，在单操作锁下安全清理残留未提交状态再复检参数存活
	if _battle_active:
		_cleanup_stale_battle_silently()
		if not is_instance_valid(self) or _deleting or is_queued_for_deletion():
			return ERR_UNAVAILABLE
		if (
			not _is_node_alive_variant(battle_container)
			or not _is_node_alive_variant(input_service)
			or not _is_node_alive_variant(focus_service)
			or (lifecycle_service != null and not _is_node_alive_variant(lifecycle_service))
			or (audio_service != null and not _is_node_alive_variant(audio_service))
		):
			return ERR_INVALID_PARAMETER

	_disconnect_services()
	_battle_container = battle_container
	_world_state = world_state
	_input_service = input_service
	_focus_service = focus_service
	_lifecycle_service = lifecycle_service
	_action_catalog = action_catalog
	_audio_service = audio_service
	_configured = true
	if is_inside_tree():
		_connect_services()
	return OK


## 启动装配期一次性绑定已锁定的战斗玩法候选清单（ADR-0007）。
func bind_battle_mode_set(choices: ImplementationSet, default_mode_id: StringName = &"") -> Error:
	if _deleting or is_queued_for_deletion():
		return ERR_UNAVAILABLE
	if _op_active:
		return ERR_BUSY
	if _mode_set_locked:
		return ERR_ALREADY_IN_USE
	if _battle_active:
		return ERR_BUSY
	if choices == null:
		return ERR_INVALID_PARAMETER
	var selected := choices.select(default_mode_id)
	if selected == null:
		return ERR_DOES_NOT_EXIST
	if not (selected is BattleSession):
		return ERR_INVALID_DATA
	_mode_choices = choices
	_default_mode_id = default_mode_id
	_mode_set_locked = true
	return OK


## 启动装配期一次性绑定已锁定的伤害公式候选清单（仅校验 compute_damage 契约，跨语言实现无需继承 GDScript 基类）。
func bind_damage_formula_set(choices: ImplementationSet, default_formula_id: StringName = &"") -> Error:
	if _deleting or is_queued_for_deletion():
		return ERR_UNAVAILABLE
	if _op_active:
		return ERR_BUSY
	if _formula_set_locked:
		return ERR_ALREADY_IN_USE
	if _battle_active:
		return ERR_BUSY
	if choices == null:
		return ERR_INVALID_PARAMETER
	var selected := choices.select(default_formula_id)
	if selected == null:
		return ERR_DOES_NOT_EXIST
	if not DamageFormulaPolicy.is_valid_formula(selected):
		return ERR_INVALID_DATA
	_formula_choices = choices
	_default_formula_id = default_formula_id
	_formula_set_locked = true
	return OK


## 启动装配期一次性绑定已锁定的战斗结算策略候选清单（ADR-0007）。
func bind_settlement_policy_set(choices: ImplementationSet, default_policy_id: StringName = &"") -> Error:
	if _deleting or is_queued_for_deletion():
		return ERR_UNAVAILABLE
	if _op_active:
		return ERR_BUSY
	if _policy_set_locked:
		return ERR_ALREADY_IN_USE
	if _battle_active:
		return ERR_BUSY
	if choices == null:
		return ERR_INVALID_PARAMETER
	var selected := choices.select(default_policy_id)
	if selected == null:
		return ERR_DOES_NOT_EXIST
	if not (selected is BattleSettlementPolicy):
		return ERR_INVALID_DATA
	_policy_choices = choices
	_default_policy_id = default_policy_id
	_policy_set_locked = true
	return OK


func is_battle_active() -> bool:
	return _battle_active


func get_active_encounter_id() -> String:
	return _active_encounter_id if _battle_active else ""


func get_active_mode_id() -> StringName:
	return _active_mode_id if _battle_active else &""


## 只读返回当前绑定的默认战斗玩法、伤害公式与结算策略 ID（未绑定具名默认时为 &""，供上层核对玩家开放清单，ADR-0016）。
func get_default_battle_mode_id() -> StringName:
	return _default_mode_id


func get_default_damage_formula_id() -> StringName:
	return _default_formula_id


func get_default_settlement_policy_id() -> StringName:
	return _default_policy_id


func get_active_session() -> BattleSession:
	return _active_session if _battle_active else null


func can_accept_battle_control() -> bool:
	if not is_instance_valid(self) or _deleting or is_queued_for_deletion() or not is_inside_tree():
		return false
	# 暂停只会停止节点处理，常驻输入服务仍能发出信号。按本节点的处理模式决定是否接收。
	if not can_process() or not _configured or _op_active or not _is_active_presentation_alive():
		return false
	if _active_session.is_finished():
		return false
	if _focus_service != null and is_instance_valid(_focus_service):
		var active_ctx := _focus_service.get_active_context()
		if (
			not is_instance_valid(self)
			or _deleting
			or is_queued_for_deletion()
			or not is_inside_tree()
			or not can_process()
			or not _configured
			or _op_active
			or not _is_active_presentation_alive()
		):
			return false
		if active_ctx != BATTLE_FOCUS_CONTEXT:
			return false
	if _lifecycle_service != null and is_instance_valid(_lifecycle_service):
		if not _lifecycle_service.is_foreground_active():
			return false
	return true


## 启动一场新战斗。
## 若请求未显式提供队伍或背包快照，自动从 WorldState 拍取只读副本；任一前置校验或选择失败保留原状态且不锁死装配。
func start_battle(request: BattleRequest) -> Error:
	if not _configured or not _is_battle_container_ready() or not _are_required_services_ready():
		return ERR_UNCONFIGURED
	if _deleting or is_queued_for_deletion() or not is_inside_tree():
		return ERR_UNAVAILABLE
	if _op_active or _battle_active:
		return ERR_BUSY
	if request == null or not request.is_valid():
		return ERR_INVALID_PARAMETER

	var resolved_mode_id := request.battle_mode_id if not request.battle_mode_id.is_empty() else _default_mode_id
	var resolved_formula_id := request.damage_formula_id if not request.damage_formula_id.is_empty() else _default_formula_id
	var resolved_policy_id := request.settlement_policy_id if not request.settlement_policy_id.is_empty() else _default_policy_id

	var selected_mode := _select_mode(resolved_mode_id)
	if selected_mode == null:
		return ERR_DOES_NOT_EXIST
	if not (selected_mode is BattleSession):
		return ERR_INVALID_DATA
	var next_session := selected_mode as BattleSession

	var selected_formula := _select_formula(resolved_formula_id)
	if selected_formula == null:
		return ERR_DOES_NOT_EXIST
	if not DamageFormulaPolicy.is_valid_formula(selected_formula):
		return ERR_INVALID_DATA

	var selected_policy := _select_policy(resolved_policy_id)
	if selected_policy == null:
		return ERR_DOES_NOT_EXIST
	if not (selected_policy is BattleSettlementPolicy):
		return ERR_INVALID_DATA
	var next_policy := selected_policy as BattleSettlementPolicy

	var effective_req := request.clone()
	if effective_req.party.is_empty():
		effective_req.party = _world_state.get_party_members()
	if effective_req.inventory.is_empty() and request.inventory.is_empty():
		effective_req.inventory = _world_state.get_inventory_snapshot()
	if not effective_req.is_valid() or effective_req.party.is_empty():
		return ERR_INVALID_DATA
	var any_alive := false
	for member in effective_req.party:
		if member != null and member.hp > 0:
			any_alive = true
			break
	if not any_alive:
		return ERR_INVALID_DATA

	var start_tree_gen := _tree_gen
	var focus_srv: Variant = _focus_service
	var audio_srv: Variant = _audio_service
	_op_active = true

	var token := 0
	if _is_node_alive_variant(focus_srv):
		token = (focus_srv as FocusStackService).push_context(BATTLE_FOCUS_CONTEXT, self)
		if token <= 0:
			if is_instance_valid(self):
				_op_active = false
			return ERR_UNAVAILABLE
	if not is_instance_valid(self) or not _is_op_intact(start_tree_gen) or not _is_battle_container_ready() or not _are_required_services_ready():
		if token > 0:
			_pop_focus_token_on(focus_srv, token)
		if is_instance_valid(self):
			_op_active = false
		return ERR_UNAVAILABLE

	var start_err := next_session.start(_battle_container, effective_req, selected_formula, resolved_mode_id)
	if start_err != OK or not is_instance_valid(self) or not _is_op_intact(start_tree_gen) or not _is_battle_container_ready() or not _are_required_services_ready() or not next_session.is_arena_alive():
		next_session.stop()
		if token > 0:
			_pop_focus_token_on(focus_srv, token)
		if is_instance_valid(self):
			_op_active = false
		return start_err if start_err != OK else ERR_UNAVAILABLE

	var bgm_token := 0
	var pushed_bgm_id: StringName = &""
	if (
		_is_node_alive_variant(audio_srv)
		and not effective_req.bgm_id.is_empty()
		and effective_req.bgm_stream != null
	):
		var asrv := audio_srv as AudioService
		var candidate_token := asrv.push_bgm_snapshot_token()
		if candidate_token > 0:
			var play_err := asrv.play_bgm(
				effective_req.bgm_id,
				effective_req.bgm_stream,
				0.0,
				effective_req.bgm_volume_db,
				true
			)
			if play_err == OK:
				bgm_token = candidate_token
				pushed_bgm_id = effective_req.bgm_id
			elif _is_node_alive_variant(audio_srv):
				(audio_srv as AudioService).release_bgm_snapshot(candidate_token, false)

	if not is_instance_valid(self) or not _is_op_intact(start_tree_gen) or not _is_battle_container_ready() or not _are_required_services_ready() or not next_session.is_arena_alive():
		next_session.stop()
		if bgm_token > 0:
			_release_owned_bgm_on(audio_srv, bgm_token, pushed_bgm_id)
		if token > 0:
			_pop_focus_token_on(focus_srv, token)
		if is_instance_valid(self):
			_op_active = false
		return ERR_UNAVAILABLE

	_battle_active = true
	_settled = false
	_active_encounter_id = effective_req.encounter_id
	_active_mode_id = resolved_mode_id
	_active_session = next_session
	_active_policy = next_policy
	_focus_token = token
	_bgm_token = bgm_token
	_pushed_bgm_id = pushed_bgm_id
	_mode_set_locked = true
	_formula_set_locked = true
	_policy_set_locked = true
	_op_active = false

	battle_started.emit(_active_encounter_id, _active_mode_id)
	return OK


## 提交前中断当前战斗：彻底丢弃本场所有临时变化，权威 WorldState 零改动，归还焦点与 BGM。
func cancel_battle() -> Error:
	if _deleting:
		return ERR_UNAVAILABLE
	if _op_active:
		return ERR_BUSY
	if not _battle_active or _active_session == null:
		return ERR_DOES_NOT_EXIST

	_op_active = true
	_settled = true
	var enc_id := _active_encounter_id
	var session := _active_session
	var token := _focus_token
	var bgm_token := _bgm_token
	var pushed_bgm_id := _pushed_bgm_id
	var audio_srv: Variant = _audio_service
	var focus_srv: Variant = _focus_service
	_clear_active_refs()

	session.stop()
	if bgm_token > 0:
		_release_owned_bgm_on(audio_srv, bgm_token, pushed_bgm_id)
	if token > 0:
		_pop_focus_token_on(focus_srv, token)
	if is_instance_valid(self):
		_op_active = false

	if is_instance_valid(self) and not _deleting and not is_queued_for_deletion() and is_inside_tree():
		battle_cancelled.emit(enc_id)
	return OK


## 检查当前战斗会话是否已产生结局并触发单次幂等统一结算（供外部 UI 调用会话指令后立即收口，重复调用幂等安全）。
## 若提交前受管战斗场地或容器已失效，按中断语义安全取消（零改动 WorldState）并返回 false。
func poll_completion() -> bool:
	if not _battle_active or _settled or _op_active or _deleting or is_queued_for_deletion() or not is_inside_tree():
		return false
	if _active_session == null or not _active_session.is_finished():
		return false
	return _complete_active_battle()


func _physics_process(delta: float) -> void:
	step_physics(delta)


## 显式物理步进入口（便于无头测试确定性推进弹幕与受击判定）。
func step_physics(delta: float) -> void:
	if _deleting or is_queued_for_deletion() or not is_inside_tree() or _op_active or not _battle_active or _active_session == null:
		return
	if not _is_active_presentation_alive():
		cancel_battle()
		return
	if _active_session.is_finished():
		_complete_active_battle()
		return
	var controllable := can_accept_battle_control()
	if not is_instance_valid(self) or _deleting or is_queued_for_deletion() or not is_inside_tree() or _op_active or not _battle_active or _active_session == null:
		return
	_active_session.step_physics(delta, _input_service, controllable)
	if is_instance_valid(self) and not _deleting and not is_queued_for_deletion() and is_inside_tree() and _battle_active and not _op_active and _active_session != null:
		if not _is_active_presentation_alive():
			cancel_battle()
		elif _active_session.is_finished():
			_complete_active_battle()


func _on_action_pressed(action: StringName, context: StringName) -> void:
	if context != BATTLE_FOCUS_CONTEXT:
		return
	if not can_accept_battle_control():
		return
	_active_session.handle_action_pressed(action)
	if is_instance_valid(self) and not _deleting and not is_queued_for_deletion() and is_inside_tree() and _battle_active and not _op_active and _active_session != null and _active_session.is_finished():
		_complete_active_battle()


func _on_move_vector_changed(vector: Vector2, context: StringName) -> void:
	if context != BATTLE_FOCUS_CONTEXT:
		return
	if not can_accept_battle_control():
		return
	_active_session.handle_move_vector_changed(vector, _input_service)
	if is_instance_valid(self) and not _deleting and not is_queued_for_deletion() and is_inside_tree() and _battle_active and not _op_active and _active_session != null and _active_session.is_finished():
		_complete_active_battle()


func _on_focus_context_changed(_prev_context: StringName, _active_context: StringName) -> void:
	var controllable := can_accept_battle_control()
	if not is_instance_valid(self):
		return
	if not controllable and _active_session != null:
		_active_session.halt_input()


func _on_lifecycle_input_reset() -> void:
	if _active_session != null:
		_active_session.halt_input()


func _complete_active_battle() -> bool:
	if not _battle_active or _settled or _op_active or _deleting or is_queued_for_deletion() or not is_inside_tree() or _active_session == null or _active_policy == null:
		return false
	# 场地已失效时，不再执行本场的奖励动作。
	if not _is_active_presentation_alive():
		cancel_battle()
		return false
	_op_active = true

	var session := _active_session
	var policy := _active_policy
	var world_state := _world_state
	var result := session.build_result()
	var prepared := policy._prepare_settlement(result, world_state, _action_catalog)
	# 游戏注册的剧情动作可能同步切场。保持操作锁直到写回，提交之后只做清理。
	if not is_instance_valid(self) or _deleting:
		return false
	if is_queued_for_deletion() or not _is_active_presentation_alive():
		_op_active = false
		cancel_battle()
		return false
	if not is_inside_tree():
		_op_active = false
		return false

	_settled = true
	var token := _focus_token
	var bgm_token := _bgm_token
	var pushed_bgm_id := _pushed_bgm_id
	var audio_srv: Variant = _audio_service
	var focus_srv: Variant = _focus_service
	_clear_active_refs()

	var settle_res := BattleSettlementPolicy._commit_prepared(prepared, world_state)
	var settle_ok := bool(settle_res.get("ok", false))
	var raw_err: Variant = settle_res.get("error", ERR_CANT_CREATE)
	var settle_err: Error = (int(raw_err) as Error) if (raw_err is int) else ERR_CANT_CREATE

	session.stop()
	if bgm_token > 0:
		_release_owned_bgm_on(audio_srv, bgm_token, pushed_bgm_id)
	if token > 0:
		_pop_focus_token_on(focus_srv, token)
	if is_instance_valid(self):
		_op_active = false

	if not is_instance_valid(self) or _deleting or is_queued_for_deletion() or not is_inside_tree():
		return true
	var result_copy: BattleResult = result.clone() if result != null else null
	if settle_ok:
		battle_finished.emit(result_copy)
	else:
		battle_settlement_failed.emit(result_copy, settle_err)
	return true


func _connect_services() -> void:
	if _is_node_alive_variant(_input_service):
		if not _input_service.action_pressed.is_connected(_on_action_pressed):
			_input_service.action_pressed.connect(_on_action_pressed)
		if not _input_service.move_vector_changed.is_connected(_on_move_vector_changed):
			_input_service.move_vector_changed.connect(_on_move_vector_changed)
	if _is_node_alive_variant(_focus_service):
		if not _focus_service.active_context_changed.is_connected(_on_focus_context_changed):
			_focus_service.active_context_changed.connect(_on_focus_context_changed)
	if _is_node_alive_variant(_lifecycle_service):
		if not _lifecycle_service.input_reset_requested.is_connected(_on_lifecycle_input_reset):
			_lifecycle_service.input_reset_requested.connect(_on_lifecycle_input_reset)


func _disconnect_services() -> void:
	if _input_service != null and is_instance_valid(_input_service):
		if _input_service.action_pressed.is_connected(_on_action_pressed):
			_input_service.action_pressed.disconnect(_on_action_pressed)
		if _input_service.move_vector_changed.is_connected(_on_move_vector_changed):
			_input_service.move_vector_changed.disconnect(_on_move_vector_changed)
	if _focus_service != null and is_instance_valid(_focus_service):
		if _focus_service.active_context_changed.is_connected(_on_focus_context_changed):
			_focus_service.active_context_changed.disconnect(_on_focus_context_changed)
	if _lifecycle_service != null and is_instance_valid(_lifecycle_service):
		if _lifecycle_service.input_reset_requested.is_connected(_on_lifecycle_input_reset):
			_lifecycle_service.input_reset_requested.disconnect(_on_lifecycle_input_reset)


func _clear_active_refs() -> void:
	_battle_active = false
	_active_encounter_id = ""
	_active_mode_id = &""
	_active_session = null
	_active_policy = null
	_focus_token = 0
	_bgm_token = 0
	_pushed_bgm_id = &""


func _cleanup_stale_battle_silently() -> void:
	if not _battle_active:
		return
	_op_active = true
	_settled = true
	var session := _active_session
	var token := _focus_token
	var bgm_token := _bgm_token
	var pushed_bgm_id := _pushed_bgm_id
	var audio_srv: Variant = _audio_service
	var focus_srv: Variant = _focus_service
	_clear_active_refs()
	if session != null:
		session.stop()
	if bgm_token > 0:
		_release_owned_bgm_on(audio_srv, bgm_token, pushed_bgm_id)
	if token > 0:
		_pop_focus_token_on(focus_srv, token)
	if is_instance_valid(self):
		_op_active = false


static func _pop_focus_token_on(focus_srv: Variant, token: int) -> void:
	if token > 0 and _is_node_alive_variant(focus_srv):
		(focus_srv as FocusStackService).pop_token(token)


static func _release_owned_bgm_on(audio_srv: Variant, bgm_token: int, pushed_bgm_id: StringName) -> void:
	if bgm_token <= 0 or not _is_node_alive_variant(audio_srv):
		return
	var srv := audio_srv as AudioService
	# 仅当当前曲目仍归本场战斗所有或自然播完为空时弹栈恢复；
	# 若外部系统已接管 BGM，仍按令牌静默移除本场快照，不覆盖新曲且绝不泄漏栈深或误删外层快照。
	var cur_bgm := srv.get_current_bgm_id()
	var should_restore := (cur_bgm == pushed_bgm_id or cur_bgm.is_empty())
	srv.release_bgm_snapshot(bgm_token, should_restore)


func _select_mode(mode_id: StringName) -> Object:
	if _mode_choices == null:
		return _default_mode if mode_id.is_empty() else null
	return _mode_choices.select(mode_id)


func _select_formula(formula_id: StringName) -> Object:
	if _formula_choices == null:
		return _default_formula if formula_id.is_empty() else null
	return _formula_choices.select(formula_id)


func _select_policy(policy_id: StringName) -> Object:
	if _policy_choices == null:
		return _default_policy if policy_id.is_empty() else null
	return _policy_choices.select(policy_id)


func _is_battle_container_ready() -> bool:
	return _is_node_alive_variant(_battle_container) and _battle_container.is_inside_tree()


func _are_required_services_ready() -> bool:
	return (
		_world_state != null
		and _is_node_alive_variant(_input_service)
		and _is_node_alive_variant(_focus_service)
	)


func _is_active_presentation_alive() -> bool:
	if not _battle_active or _active_session == null or not _active_session.is_active():
		return false
	if not _is_battle_container_ready():
		return false
	return _active_session.is_arena_alive()


func _is_op_intact(start_tree_gen: int) -> bool:
	return (
		is_instance_valid(self)
		and not _deleting
		and not is_queued_for_deletion()
		and is_inside_tree()
		and _tree_gen == start_tree_gen
	)


static func _is_node_alive_variant(node: Variant) -> bool:
	return node != null and is_instance_valid(node) and (node is Node) and not (node as Node).is_queued_for_deletion()
