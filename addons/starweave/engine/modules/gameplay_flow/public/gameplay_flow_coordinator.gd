# SPDX-License-Identifier: AGPL-3.0-only
# 本文件适用 GNU AGPL-3.0-only 及根目录 LICENSE-ADDITIONAL_TERMS-zh-CN.md 附加条款。
class_name GameplayFlowCoordinator
extends Node
## 常驻主场景中的可选接线。游戏组装遭遇请求，战斗节点独自负责焦点、音乐和结算。
## 只恢复本次挂起的房间。战败后由游戏决定何时恢复或清场。

signal map_resume_failed(error: Error)

# 回调只修改发起监听的那一场。复活时若游戏立即接战，仍在分发的旧信号
# 不会碰到新记录。释放记录时，Godot 自动断开它的两个一次性监听。
class SuspendedEncounter:
	var room: Node
	var id := ""

	func on_map_resumed(_map_id: String) -> void:
		# 游戏已先恢复，同一实例随后再挂起也归游戏所有。
		room = null

	func on_next_battle(_id: String, _mode: StringName) -> void:
		# 提交回调使战斗节点离树时可能缺少结束通知。独立开战可复用编号。
		id = ""
		room = null


var _exploration: ExplorationRunner
var _battle: BattleRunner
var _encounter: SuspendedEncounter
var _busy := false


## 在游戏连接战斗结果监听器前装配一次，确保游戏能观察到已处理的房间状态。
func configure(exploration: ExplorationRunner, battle: BattleRunner) -> Error:
	if is_queued_for_deletion():
		return ERR_UNAVAILABLE
	if _busy or _owns_battle():
		return ERR_BUSY
	if is_instance_valid(_exploration) or is_instance_valid(_battle):
		return ERR_ALREADY_IN_USE
	if not _available(exploration) or not _available(battle):
		return ERR_INVALID_PARAMETER
	_exploration = exploration
	_battle = battle
	_battle.battle_finished.connect(_on_finished)
	_battle.battle_cancelled.connect(_on_cancelled)
	_battle.battle_settlement_failed.connect(_on_settlement_failed)
	return OK


func start_encounter(request: BattleRequest) -> Error:
	if _busy:
		return ERR_BUSY
	if not is_inside_tree() or is_queued_for_deletion():
		return ERR_UNAVAILABLE
	if not _available(_exploration) or not _available(_battle):
		return ERR_UNCONFIGURED
	if _battle.is_battle_active() or _exploration.is_suspended():
		return ERR_BUSY
	if request == null or not request.is_valid():
		return ERR_INVALID_PARAMETER

	# 挂起会同步通知游戏。提前固定请求，避免回调改写本场的遭遇或玩法。
	_busy = true
	var error := _suspend_and_start(request.clone())
	if is_instance_valid(self):
		_busy = false
	return error


func _suspend_and_start(request: BattleRequest) -> Error:
	_encounter = SuspendedEncounter.new()
	_encounter.room = _exploration.get_active_room()
	_exploration.map_resumed.connect(_encounter.on_map_resumed, CONNECT_ONE_SHOT)
	var suspended := _exploration.suspend_active_map()
	if not is_instance_valid(self):
		return ERR_UNAVAILABLE
	if not suspended.ok:
		_encounter = null
		return suspended.error as Error

	var error := ERR_UNAVAILABLE
	if is_inside_tree() and not is_queued_for_deletion() and _available(_battle) and _owns_suspension():
		# battle_started 的监听器可以当场结束战斗，返回后不能再次标记为活动。
		_encounter.id = request.encounter_id
		error = _battle.start_battle(request)
	if not is_instance_valid(self):
		return error
	if error != OK:
		_finish(true)
	elif _owns_battle() and _available(_battle):
		_battle.battle_started.connect(_encounter.on_next_battle, CONNECT_ONE_SHOT)
	return error


func cancel_encounter() -> Error:
	if _busy:
		return ERR_BUSY
	if not is_inside_tree() or is_queued_for_deletion() or not _available(_battle):
		return ERR_UNAVAILABLE
	if not _owns_battle() or _battle.get_active_encounter_id() != _encounter.id:
		return ERR_DOES_NOT_EXIST
	_busy = true
	var error := _battle.cancel_battle()
	if is_instance_valid(self):
		# 战斗节点临时离树时可取消，但不会发出终止信号。
		if error == OK and _owns_battle():
			_finish(true)
		if is_instance_valid(self):
			_busy = false
	return error


func _owns_battle() -> bool:
	if _encounter == null or _encounter.id.is_empty():
		return false
	# Godot 在分发前断开一次性连接。即使游戏较早的监听器当场结束下一战，
	# 也能在 on_next_battle 执行前识别交接。同步启动期间尚未安装该监听。
	return _busy or (_available(_battle) and _battle.battle_started.is_connected(_encounter.on_next_battle))


func _on_finished(result: BattleResult) -> void:
	if _owns_battle():
		_finish(result.outcome != BattleResult.Outcome.DEFEATED)


func _on_cancelled(id: String) -> void:
	if _owns_battle() and id == _encounter.id:
		_finish(true)


func _on_settlement_failed(_result: BattleResult, _error: Error) -> void:
	if _owns_battle():
		_finish(true)


func _owns_suspension() -> bool:
	return (
		_available(_exploration) and _available(_encounter.room)
		and _exploration.map_resumed.is_connected(_encounter.on_map_resumed)
		and _exploration.is_suspended() and _exploration.get_active_room() == _encounter.room
	)


func _finish(resume: bool) -> void:
	var was_busy := _busy
	_busy = true
	var can_resume := resume and _owns_suspension()
	_encounter = null
	var error := OK
	if resume:
		error = _exploration.resume_suspended_map() if can_resume else ERR_UNAVAILABLE
	if not is_instance_valid(self):
		return
	_busy = was_busy
	if error != OK:
		map_resume_failed.emit(error)


static func _available(node: Variant) -> bool:
	return is_instance_valid(node) and not node.is_queued_for_deletion()
