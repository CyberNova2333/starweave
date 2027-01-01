# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name DialogueService
extends Node
## L2 原生对话会话协调服务。
## 负责对话会话启停/推进/取消、FocusStackService 焦点取得与归还、Godot 信号通知、一次性候选清单绑定与清单内选择；
## 领域解释由 L1 DeclarativeDialogueDriver（默认驱动）或 L3 第三方适配器承担，二者共享统一的隔离 staging 提交契约。

signal dialogue_started(dialogue_id: String, cue: String)
signal line_presented(line: DialogueLineView)
signal dialogue_ended(dialogue_id: String)
## 仅在对话自然到达终结且暂存提交成功后发出一次；主动取消、离树中止、启动或提交失败均不发出（ADR-0016）。
signal dialogue_completed(dialogue_id: String)

var _world: WorldState = null
var _catalog: ActionCatalog = null
var _quests: QuestRunner = null
var _focus_service: FocusStackService = null

var _default_driver: DeclarativeDialogueDriver = null
var _driver_choices: ImplementationSet = null
var _active_driver: RefCounted = null
var _driver_set_locked: bool = false

var _active: bool = false
var _busy: bool = false
var _session_gen: int = 0
var _line_seq: int = 0
var _active_dialogue_id: String = ""
var _current_line: DialogueLineView = null
var _focus_token: int = 0


func _init() -> void:
	_default_driver = DeclarativeDialogueDriver.new()
	_active_driver = _default_driver


func _exit_tree() -> void:
	if not _active:
		return
	if _busy:
		var tok := _focus_token
		var focus := _focus_service
		_reset_session_fields()
		if tok > 0 and focus != null and is_instance_valid(focus):
			focus.pop_token(tok)
		return
	cancel_dialogue()


func configure(
	registry: ContentRegistry,
	world: WorldState,
	action_catalog: ActionCatalog = null,
	quest_runner: QuestRunner = null,
	focus_service: FocusStackService = null
) -> Error:
	if _active or _busy:
		return ERR_BUSY
	_default_driver.set_registry(registry)
	_world = world
	_catalog = action_catalog
	_quests = quest_runner
	_focus_service = focus_service if (focus_service != null and is_instance_valid(focus_service)) else null
	return OK


## 启动装配期一次性绑定已锁定的对话驱动候选清单；重复绑定或在服务投入正式使用后绑定均返回 ERR_ALREADY_IN_USE，保持原集合与驱动不变。
func bind_driver_set(choices: ImplementationSet, initial_driver_id: StringName = &"") -> Error:
	if _busy:
		return ERR_BUSY
	if _driver_set_locked:
		return ERR_ALREADY_IN_USE
	if _active:
		return ERR_BUSY
	if choices == null:
		return ERR_INVALID_PARAMETER
	var selected := choices.select(initial_driver_id)
	if selected == null:
		return ERR_DOES_NOT_EXIST
	_driver_choices = choices
	_active_driver = selected
	_driver_set_locked = true
	return OK


## 在当前已锁定的候选清单内按 ID 选择驱动；未绑定清单时仅接受空名选用内置默认驱动并固定默认装配。
func select_driver(driver_id: StringName = &"") -> Error:
	if _active or _busy:
		return ERR_BUSY
	if _driver_choices == null:
		if driver_id.is_empty():
			_active_driver = _default_driver
			_driver_set_locked = true
			return OK
		return ERR_DOES_NOT_EXIST
	var selected := _driver_choices.select(driver_id)
	if selected == null:
		return ERR_DOES_NOT_EXIST
	_active_driver = selected
	return OK


func get_active_driver() -> RefCounted:
	return _active_driver


func is_active() -> bool:
	return _active


func get_current_line() -> DialogueLineView:
	return _current_line.clone() if _current_line != null else null


func get_active_dialogue_id() -> String:
	return _active_dialogue_id


## 开启一段对话（cue 为入口节点名，对齐 Dialogue Manager v4 的 cue 概念）。
## 默认驱动与外部驱动均只接收隔离 staging 副本、ActionCatalog 与只读任务阶段快照；
## 失败不产生半提交、不泄漏焦点、不发出孤立 dialogue_started。
func start_dialogue(dialogue_id: String, cue: String = "start") -> Error:
	if _active or _busy:
		return ERR_BUSY
	var clean_id := dialogue_id.strip_edges()
	var clean_cue := cue.strip_edges()
	if clean_id.is_empty() or clean_cue.is_empty():
		return ERR_INVALID_PARAMETER

	var drv := _active_driver
	if drv == null or not drv.has_method("start_session"):
		return ERR_UNCONFIGURED

	var was_in_tree := is_inside_tree()
	_busy = true

	var focus_full := _is_focus_stack_full()
	if not is_instance_valid(self):
		return ERR_UNAVAILABLE
	if was_in_tree and not is_inside_tree():
		_busy = false
		return ERR_UNAVAILABLE
	if focus_full:
		_busy = false
		return ERR_OUT_OF_MEMORY

	var staging: WorldState = _world.clone_state() if _world != null else null
	var quest_stages := _get_quest_stages()
	var need_focus_recheck := _focus_service != null and is_instance_valid(_focus_service)
	var pre_world_snap: Dictionary = _world.export_dict() if (need_focus_recheck and _world != null) else {}
	var drv_res: Variant = drv.call("start_session", clean_id, clean_cue, staging, _catalog, quest_stages)
	var parsed := _parse_driver_result(drv_res, ERR_CANT_OPEN)
	if not is_instance_valid(self) or (was_in_tree and not is_inside_tree()):
		if _needs_driver_cancel(parsed):
			_safe_cancel_driver(drv)
		if is_instance_valid(self):
			_busy = false
		return ERR_UNAVAILABLE
	if not bool(parsed["ok"]):
		if bool(parsed["cancel_driver"]):
			_safe_cancel_driver(drv)
			if not is_instance_valid(self):
				return ERR_UNAVAILABLE
		_busy = false
		return parsed["error"] as Error

	if bool(parsed["ended"]):
		if bool(parsed["dirty"]) and _world != null:
			var end_commit_err := _world.commit_from_staging(staging)
			if end_commit_err != OK:
				if is_instance_valid(self):
					_busy = false
				return end_commit_err
			# 领域提交分界线之后（end_commit_err == OK）：变更已生效，后续表现层离树/销毁仍返回 OK
			if not is_instance_valid(self):
				return OK
			_driver_set_locked = true
			if was_in_tree and not is_inside_tree():
				_busy = false
				return OK
		else:
			_driver_set_locked = true
		# 保持 _busy=true 跨越 dialogue_started，阻止回调交错启动新会话导致 dialogue_ended 乱序
		dialogue_started.emit(clean_id, clean_cue)
		if is_instance_valid(self):
			_busy = false
			dialogue_ended.emit(clean_id)
			if is_instance_valid(self):
				dialogue_completed.emit(clean_id)
		return OK

	var first_line := (parsed["line"] as DialogueLineView).clone()
	var pre_quests_snap := quest_stages
	var gen := _commit_session_enter(clean_id, first_line, was_in_tree)
	if gen == 0:
		_safe_cancel_driver(drv)
		if is_instance_valid(self):
			_busy = false
		return ERR_UNAVAILABLE

	# 若压入焦点触发的同步回调修改了世界或任务状态，基于最新权威状态复演避免过期 staging 覆盖写入
	if _focus_token > 0 and (_world != null or _quests != null):
		var post_world_snap: Dictionary = _world.export_dict() if _world != null else {}
		var post_quests_snap := _get_quest_stages()
		if post_world_snap != pre_world_snap or post_quests_snap != pre_quests_snap:
			_safe_cancel_driver(drv)
			if not is_instance_valid(self):
				return ERR_UNAVAILABLE
			if not _active or _session_gen != gen or (was_in_tree and not is_inside_tree()):
				if _active:
					_commit_session_exit()
				if is_instance_valid(self):
					_busy = false
				return ERR_UNAVAILABLE
			staging = _world.clone_state() if _world != null else null
			drv_res = drv.call("start_session", clean_id, clean_cue, staging, _catalog, post_quests_snap)
			parsed = _parse_driver_result(drv_res, ERR_CANT_OPEN)
			if not is_instance_valid(self):
				if _needs_driver_cancel(parsed):
					_safe_cancel_driver(drv)
				return ERR_UNAVAILABLE
			if not _active or _session_gen != gen or (was_in_tree and not is_inside_tree()):
				if _needs_driver_cancel(parsed):
					_safe_cancel_driver(drv)
					if not is_instance_valid(self):
						return ERR_UNAVAILABLE
				if _active:
					_commit_session_exit()
				if is_instance_valid(self):
					_busy = false
				return ERR_UNAVAILABLE
			if not bool(parsed["ok"]):
				if bool(parsed["cancel_driver"]):
					_safe_cancel_driver(drv)
					if not is_instance_valid(self):
						return ERR_UNAVAILABLE
				_commit_session_exit()
				if is_instance_valid(self):
					_busy = false
				return parsed["error"] as Error
			if bool(parsed["ended"]):
				if bool(parsed["dirty"]) and _world != null:
					var re_commit_err := _world.commit_from_staging(staging)
					if re_commit_err != OK:
						if is_instance_valid(self):
							_commit_session_exit()
							if is_instance_valid(self):
								_busy = false
						return re_commit_err
					# 领域提交分界线之后（re_commit_err == OK）：变更已生效，后续表现层中断仍返回 OK
					if not is_instance_valid(self):
						return OK
					_driver_set_locked = true
					if not _active or _session_gen != gen or (was_in_tree and not is_inside_tree()):
						if _active:
							_commit_session_exit()
						if is_instance_valid(self):
							_busy = false
						return OK
				else:
					_driver_set_locked = true
				_commit_session_exit()
				if not is_instance_valid(self):
					return OK
				if was_in_tree and not is_inside_tree():
					_busy = false
					return OK
				dialogue_started.emit(clean_id, clean_cue)
				if is_instance_valid(self):
					_busy = false
					dialogue_ended.emit(clean_id)
					if is_instance_valid(self):
						dialogue_completed.emit(clean_id)
				return OK
			_current_line = (parsed["line"] as DialogueLineView).clone()

	if bool(parsed["dirty"]) and _world != null:
		var commit_err := _world.commit_from_staging(staging)
		if commit_err != OK:
			_safe_cancel_driver(drv)
			if not is_instance_valid(self):
				return commit_err
			_commit_session_exit()
			if is_instance_valid(self):
				_busy = false
			return commit_err
		# 领域提交分界线之后（commit_err == OK）：变更已生效，后续表现层离树/销毁仍返回 OK 并完成收尾清理
		if not is_instance_valid(self):
			_safe_cancel_driver(drv)
			return OK
		_driver_set_locked = true
		if not _active or _session_gen != gen or (was_in_tree and not is_inside_tree()):
			_safe_cancel_driver(drv)
			if not is_instance_valid(self):
				return OK
			if _active:
				_commit_session_exit()
			if is_instance_valid(self):
				_busy = false
			return OK

	_driver_set_locked = true
	var start_line_seq := _line_seq
	_busy = false
	dialogue_started.emit(clean_id, clean_cue)
	if is_instance_valid(self) and _active and _session_gen == gen and _line_seq == start_line_seq and _current_line != null:
		line_presented.emit(_current_line.clone())
	return OK


## 推进至下一行或按索引选择分支选项。
## 驱动在隔离 staging 副本上执行本步领域逻辑，成功后再由服务统一提交回权威 WorldState：
## 提交前失败/中断全量丢弃 staging 并返回错误码；提交返回 OK 后即便表现层中断，仍返回 OK 如实反映领域已提交并完成会话收尾。
func advance(choice_index: int = -1) -> Error:
	if _busy:
		return ERR_BUSY
	if not _active or _current_line == null:
		return ERR_UNAVAILABLE

	var gen := _session_gen
	var prev_id := _active_dialogue_id
	var drv := _active_driver
	var was_in_tree := is_inside_tree()

	_busy = true
	if drv == null or not drv.has_method("advance_session"):
		var aborted_id := _commit_session_exit()
		_safe_cancel_driver(drv)
		if not is_instance_valid(self):
			return ERR_UNAVAILABLE
		_busy = false
		if not aborted_id.is_empty():
			dialogue_ended.emit(aborted_id)
		return ERR_UNAVAILABLE

	var staging: WorldState = _world.clone_state() if _world != null else null
	var quest_stages := _get_quest_stages()
	var drv_res: Variant = drv.call("advance_session", choice_index, staging, _catalog, quest_stages)
	var parsed := _parse_driver_result(drv_res, ERR_INVALID_DATA)
	var drv_ended := bool(parsed["ok"]) and bool(parsed["ended"])

	if not is_instance_valid(self):
		if not drv_ended:
			_safe_cancel_driver(drv)
		return ERR_UNAVAILABLE
	if not _active or _session_gen != gen or (was_in_tree and not is_inside_tree()):
		if not drv_ended:
			_safe_cancel_driver(drv)
			if not is_instance_valid(self):
				return ERR_UNAVAILABLE
		if _active:
			_commit_session_exit()
		if not is_instance_valid(self):
			return ERR_UNAVAILABLE
		_busy = false
		if not prev_id.is_empty():
			dialogue_ended.emit(prev_id)
		return ERR_UNAVAILABLE
	if not bool(parsed["ok"]):
		var err := parsed["error"] as Error
		if bool(parsed["cancel_driver"]):
			var aborted_id := _commit_session_exit()
			_safe_cancel_driver(drv)
			if not is_instance_valid(self):
				return ERR_UNAVAILABLE
			_busy = false
			if not aborted_id.is_empty():
				dialogue_ended.emit(aborted_id)
			return err
		_busy = false
		return err

	if bool(parsed["dirty"]) and _world != null:
		var commit_err := _world.commit_from_staging(staging)
		if commit_err != OK:
			# 提交前失败：权威 WorldState 未修改；因驱动内部游标已推进，中止失步会话并归还焦点
			var aborted_id := _commit_session_exit() if is_instance_valid(self) else ""
			if not drv_ended:
				_safe_cancel_driver(drv)
			if not is_instance_valid(self):
				return commit_err
			_busy = false
			if not aborted_id.is_empty():
				dialogue_ended.emit(aborted_id)
			return commit_err
		# 领域提交分界线之后（commit_err == OK）：变更已生效，后续表现层离树/销毁仍返回 OK 并完成会话结束通知
		if not is_instance_valid(self):
			if not drv_ended:
				_safe_cancel_driver(drv)
			return OK
		if not _active or _session_gen != gen or (was_in_tree and not is_inside_tree()):
			if not drv_ended:
				_safe_cancel_driver(drv)
			if not is_instance_valid(self):
				return OK
			if _active:
				_commit_session_exit()
			if not is_instance_valid(self):
				return OK
			_busy = false
			if not prev_id.is_empty():
				dialogue_ended.emit(prev_id)
			return OK

	if drv_ended:
		var ended_id := _commit_session_exit()
		if not is_instance_valid(self):
			return OK
		_busy = false
		if not ended_id.is_empty():
			dialogue_ended.emit(ended_id)
			if is_instance_valid(self):
				dialogue_completed.emit(ended_id)
		return OK

	_current_line = (parsed["line"] as DialogueLineView).clone()
	_line_seq += 1
	_busy = false
	line_presented.emit(_current_line.clone())
	return OK


func cancel_dialogue() -> void:
	if _busy or not _active:
		return
	_busy = true
	var drv := _active_driver
	var prev_id := _commit_session_exit()
	_safe_cancel_driver(drv)
	if not is_instance_valid(self):
		return
	_busy = false
	if not prev_id.is_empty():
		dialogue_ended.emit(prev_id)


func _is_focus_stack_full() -> bool:
	return (
		_focus_service != null
		and is_instance_valid(_focus_service)
		and _focus_service.get_depth() >= FocusStackService.MAX_STACK_DEPTH
	)


func _get_quest_stages() -> Dictionary:
	if _quests != null:
		return _quests.get_stages_snapshot()
	var empty: Dictionary = {}
	empty.make_read_only()
	return empty


func _commit_session_enter(dialogue_id: String, first_line: DialogueLineView, was_in_tree: bool) -> int:
	_session_gen += 1
	_line_seq += 1
	var gen := _session_gen
	_active = true
	_active_dialogue_id = dialogue_id
	_current_line = first_line
	_focus_token = 0
	var focus := _focus_service
	var need_focus := focus != null and is_instance_valid(focus)
	var pushed_tok := 0
	if need_focus:
		pushed_tok = focus.push_context(&"dialogue", self)
	if (
		not is_instance_valid(self)
		or (need_focus and pushed_tok <= 0)
		or _session_gen != gen
		or not _active
		or (was_in_tree and not is_inside_tree())
	):
		if pushed_tok > 0 and focus != null and is_instance_valid(focus):
			focus.pop_token(pushed_tok)
		if is_instance_valid(self):
			_reset_session_fields()
		return 0
	_focus_token = pushed_tok
	return gen


func _commit_session_exit() -> String:
	var prev_id := _active_dialogue_id
	var tok := _focus_token
	var focus := _focus_service
	_reset_session_fields()
	if tok > 0 and focus != null and is_instance_valid(focus):
		focus.pop_token(tok)
	return prev_id


func _reset_session_fields() -> void:
	_session_gen += 1
	_active = false
	_active_dialogue_id = ""
	_current_line = null
	_focus_token = 0


static func _needs_driver_cancel(parsed: Dictionary) -> bool:
	return (bool(parsed["ok"]) and not bool(parsed["ended"])) or bool(parsed["cancel_driver"])


static func _safe_cancel_driver(drv: RefCounted) -> void:
	if drv != null and drv.has_method("cancel_session"):
		drv.call("cancel_session")


static func _parse_driver_result(drv_res: Variant, fallback_err: Error) -> Dictionary:
	if not (drv_res is Dictionary):
		return {"ok": false, "error": fallback_err, "ended": false, "dirty": false, "line": null, "cancel_driver": false}
	var res_dict := drv_res as Dictionary
	if not bool(res_dict.get("ok", false)):
		var raw_err: Variant = res_dict.get("error", fallback_err)
		var err: Error = (int(raw_err) as Error) if (raw_err is int and int(raw_err) != OK) else fallback_err
		return {"ok": false, "error": err, "ended": false, "dirty": false, "line": null, "cancel_driver": false}
	var ended := bool(res_dict.get("ended", false))
	var dirty := bool(res_dict.get("dirty", false))
	if ended:
		return {"ok": true, "error": OK, "ended": true, "dirty": dirty, "line": null, "cancel_driver": false}
	var line_raw: Variant = res_dict.get("line", null)
	if not (line_raw is DialogueLineView):
		return {"ok": false, "error": ERR_INVALID_DATA, "ended": false, "dirty": false, "line": null, "cancel_driver": true}
	return {"ok": true, "error": OK, "ended": false, "dirty": dirty, "line": line_raw, "cancel_driver": false}
