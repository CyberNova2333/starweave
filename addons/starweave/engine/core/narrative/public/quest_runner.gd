# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name QuestRunner
extends RefCounted
## 事件驱动的有限任务执行器。
## 在独立 WorldState 沙盒中完成整次派发预演与动作执行，并持有 _dispatching 锁直至全部提交与信号发射完毕，
## 彻底杜绝脏信号泄露、信号因果倒置与重入状态污染。

const MAX_STEPS_PER_DISPATCH := 32

signal quest_stage_changed(quest_id: String, from_stage: String, to_stage: String)
signal action_executed(quest_id: String, action_name: String)

var _world: WorldState
var _catalog: ActionCatalog
var _definitions: Dictionary = {}
var _stages: Dictionary = {}
var _visited_stages: Dictionary = {}
var _dispatching: bool = false


func _init(world: WorldState, action_catalog: ActionCatalog) -> void:
	_world = world
	_catalog = action_catalog


func register_quest(definition: QuestDefinition) -> Error:
	if _dispatching:
		return ERR_BUSY
	if _world == null or _catalog == null:
		return ERR_UNCONFIGURED
	if definition == null:
		return ERR_INVALID_PARAMETER
	# 校验并直接持有规范化后的副本（补齐默认字段并彻底隔离外部可变引用与未知环引用键）
	var parsed := definition.normalize(_catalog)
	if not bool(parsed.get("ok", false)):
		return parsed["error"] as Error
	var isolated: QuestDefinition = parsed["definition"]
	if _definitions.has(isolated.id):
		return ERR_ALREADY_EXISTS

	_definitions[isolated.id] = isolated
	_stages[isolated.id] = isolated.initial_stage
	_visited_stages[isolated.id] = {isolated.initial_stage: true}
	return OK


func load_from_registry(registry: ContentRegistry) -> Error:
	if _dispatching:
		return ERR_BUSY
	if _world == null or _catalog == null:
		return ERR_UNCONFIGURED
	if registry == null:
		return ERR_INVALID_PARAMETER
	var quest_ids := registry.list_entry_ids("quests")
	var staged_defs: Array[QuestDefinition] = []
	for qid in quest_ids:
		var raw := registry.get_entry("quests", qid)
		var parsed := QuestDefinition.from_dict(raw, _catalog)
		if not bool(parsed.get("ok", false)):
			return parsed["error"] as Error
		var def: QuestDefinition = parsed["definition"]
		if def.id != qid or _definitions.has(def.id):
			return ERR_INVALID_DATA
		staged_defs.append(def)
	for def in staged_defs:
		var err := register_quest(def)
		if err != OK:
			return err
	return OK


func get_stage(quest_id: String) -> String:
	return String(_stages.get(quest_id, ""))


## 返回当前各任务阶段的原生只读快照（is_read_only() == true），供对话条件求值等领域调用方轻量读取，无需导出完整存档字典。
func get_stages_snapshot() -> Dictionary:
	var snap: Dictionary = _stages.duplicate(false)
	snap.make_read_only()
	return snap


func has_quest(quest_id: String) -> bool:
	return _definitions.has(quest_id)


func list_quest_ids() -> PackedStringArray:
	var ids: Array[String] = []
	for qid in _definitions:
		ids.append(String(qid))
	ids.sort()
	return PackedStringArray(ids)


## 分发单个具名事件，按确定性任务 ID 顺序在沙盒 WorldState 上求值并执行动作。
## 任一动作失败或超步数上限时直接丢弃沙盒；提交与信号发射全过程持锁，阻止重入导致信号因果倒置。
func dispatch_event(event_id: String, max_steps: int = MAX_STEPS_PER_DISPATCH) -> Dictionary:
	if _dispatching:
		return {"ok": false, "error": ERR_BUSY, "transitions": [], "steps": 0}
	if _world == null or _catalog == null or event_id.strip_edges().is_empty():
		return {"ok": false, "error": ERR_INVALID_PARAMETER, "transitions": [], "steps": 0}
	var step_limit := clampi(max_steps, 1, MAX_STEPS_PER_DISPATCH)

	_dispatching = true
	var staging_world := _world.clone_state()
	var staging_stages: Dictionary = _stages.duplicate(true)
	var staging_visited: Dictionary = _visited_stages.duplicate(true)

	var transitions: Array[Dictionary] = []
	var executed_actions: Array[Dictionary] = []
	var sorted_qids := list_quest_ids()
	var steps := 0
	var aborted_err: Error = OK

	var progressed := true
	while progressed:
		progressed = false
		for qid in sorted_qids:
			var def: QuestDefinition = _definitions[qid]
			var current_stage := String(staging_stages[qid])
			var matched_rule: Dictionary = {}

			for rule in def.rules:
				if String(rule["event"]) != event_id:
					continue
				var from_stage := String(rule["from_stage"])
				if from_stage != "*" and from_stage != current_stage:
					continue
				var target_stage := String(rule["to_stage"])
				var visited_map: Dictionary = staging_visited[qid]
				if not bool(rule["allow_revisit"]) and visited_map.has(target_stage):
					continue
				if not ConditionEvaluator.evaluate(rule["condition"], staging_world, staging_stages):
					continue
				matched_rule = rule
				break

			if matched_rule.is_empty():
				continue

			steps += 1
			if steps > step_limit:
				aborted_err = ERR_TIMEOUT
				break

			var next_stage := String(matched_rule["to_stage"])
			var actions: Array = matched_rule["actions"]
			for act in actions:
				var act_name := String(act["action"])
				var act_err := _catalog.execute(act_name, act["params"], staging_world)
				if act_err != OK:
					aborted_err = act_err
					break
				executed_actions.append({"quest_id": qid, "action": act_name})

			if aborted_err != OK:
				break

			staging_stages[qid] = next_stage
			(staging_visited[qid] as Dictionary)[next_stage] = true
			transitions.append({
				"quest_id": qid,
				"rule_id": String(matched_rule["id"]),
				"from_stage": current_stage,
				"to_stage": next_stage,
			})
			progressed = true

		if aborted_err != OK:
			break

	if aborted_err != OK:
		_dispatching = false
		return {"ok": false, "error": aborted_err, "transitions": [], "steps": steps}

	# 全部通过：保持 _dispatching 锁直至 WorldState 提交与全部信号发射完成，杜绝回调重入造成信号因果倒置
	_stages = staging_stages
	_visited_stages = staging_visited
	_world.commit_from_staging(staging_world)

	for item in executed_actions:
		action_executed.emit(String(item["quest_id"]), String(item["action"]))
	for tr in transitions:
		quest_stage_changed.emit(String(tr["quest_id"]), String(tr["from_stage"]), String(tr["to_stage"]))

	_dispatching = false
	return {"ok": true, "error": OK, "transitions": transitions, "steps": steps}


func export_state() -> Dictionary:
	var visited_out: Dictionary = {}
	for qid in _visited_stages:
		var list: Array[String] = []
		var vmap: Dictionary = _visited_stages[qid]
		for st in vmap:
			list.append(String(st))
		list.sort()
		visited_out[qid] = list
	return {
		"stages": _stages.duplicate(true),
		"visited": visited_out,
	}


## 事务性恢复任务进度：校验全部任务与阶段合法性后才替换当前运行状态。
func import_state(data: Dictionary) -> Error:
	if _dispatching:
		return ERR_BUSY
	var stages_raw: Variant = data.get("stages", {})
	var visited_raw: Variant = data.get("visited", {})
	if not (stages_raw is Dictionary) or not (visited_raw is Dictionary):
		return ERR_INVALID_DATA

	var next_stages: Dictionary = {}
	var next_visited: Dictionary = {}
	for qid in _definitions:
		var def: QuestDefinition = _definitions[qid]
		next_stages[qid] = def.initial_stage
		next_visited[qid] = {def.initial_stage: true}

	for qid in stages_raw:
		if not (qid is String) or not (stages_raw[qid] is String):
			return ERR_INVALID_DATA
		var qids := String(qid)
		var st := String(stages_raw[qid])
		if not _definitions.has(qids):
			return ERR_DOES_NOT_EXIST
		var def: QuestDefinition = _definitions[qids]
		if not def.has_stage(st):
			return ERR_INVALID_DATA
		next_stages[qids] = st
		(next_visited[qids] as Dictionary)[st] = true

	for qid in visited_raw:
		if not (qid is String) or not _definitions.has(String(qid)):
			return ERR_INVALID_DATA
		var qids := String(qid)
		var def: QuestDefinition = _definitions[qids]
		var arr_raw: Variant = visited_raw[qid]
		if not (arr_raw is Array or arr_raw is PackedStringArray):
			return ERR_INVALID_DATA
		var vmap: Dictionary = next_visited[qids]
		for st in arr_raw:
			if not (st is String) or not def.has_stage(String(st)):
				return ERR_INVALID_DATA
			vmap[String(st)] = true

	_stages = next_stages
	_visited_stages = next_visited
	return OK
