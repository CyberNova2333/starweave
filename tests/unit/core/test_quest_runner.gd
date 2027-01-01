# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## L1 剧情条件求值、白名单动作目录与任务执行器（沙盒事务提交、防脏信号与深拷贝隔离）契约测试。


func test_quest_lifecycle_collect_items_and_open_gate() -> void:
	var world := WorldState.new()
	var catalog := ActionCatalog.new()
	assert_error_code(catalog.register_builtin_actions(), OK)
	catalog.seal()
	assert_error_code(catalog.register_action("late", {}, func(_w: WorldState, _p: Dictionary) -> Error: return OK), ERR_LOCKED)

	var quest_parsed := QuestDefinition.from_dict({
		"id": "base:gate_quest",
		"initial_stage": "idle",
		"stages": ["idle", "collecting", "gate_open"],
		"rules": [
			{
				"id": "accept",
				"from_stage": "idle",
				"event": "talk_guard",
				"to_stage": "collecting",
				"actions": [{"action": "set_flag", "params": {"flag": "guard_met", "value": true}}],
			},
			{
				"id": "open_gate",
				"from_stage": "collecting",
				"event": "talk_guard",
				"condition": {
					"all": [
						{"type": "flag_equals", "flag": "guard_met", "value": true},
						{"type": "item_at_least", "item": "base:crystal", "count": 3},
					]
				},
				"to_stage": "gate_open",
				"actions": [
					{"action": "remove_item", "params": {"item": "base:crystal", "count": 3}},
					{"action": "set_room_value", "params": {"room": "gate_room", "key": "door_open", "value": true}},
				],
			},
		],
	}, catalog)
	assert_true(bool(quest_parsed["ok"]))

	var runner := QuestRunner.new(world, catalog)
	assert_error_code(runner.register_quest(quest_parsed["definition"]), OK)

	var transitions_seen: Array[String] = []
	var world_flags_seen: Array[String] = []
	runner.quest_stage_changed.connect(
		func(qid: String, from_s: String, to_s: String) -> void:
			transitions_seen.append("%s:%s->%s" % [qid, from_s, to_s])
	)
	world.flag_changed.connect(func(fid: String, _v: Variant) -> void: world_flags_seen.append(fid))

	var r1 := runner.dispatch_event("talk_guard")
	assert_true(bool(r1["ok"]))
	assert_eq(runner.get_stage("base:gate_quest"), "collecting")
	assert_eq(world.get_flag("guard_met"), true)
	assert_eq(world_flags_seen, ["guard_met"])

	# 仅收集 2 个晶体，不满足条件，阶段不变
	assert_error_code(world.add_item("base:crystal", 2), OK)
	var r2 := runner.dispatch_event("talk_guard")
	assert_true(bool(r2["ok"]))
	assert_eq(runner.get_stage("base:gate_quest"), "collecting")

	# 收集第 3 个晶体后再次与守卫对话，扣除道具并开门
	assert_error_code(world.add_item("base:crystal", 1), OK)
	var r3 := runner.dispatch_event("talk_guard")
	assert_true(bool(r3["ok"]))
	assert_eq(runner.get_stage("base:gate_quest"), "gate_open")
	assert_eq(world.get_item_count("base:crystal"), 0)
	assert_eq(world.get_room_value("gate_room", "door_open"), true)
	assert_eq(transitions_seen, ["base:gate_quest:idle->collecting", "base:gate_quest:collecting->gate_open"])


func test_revisit_old_stage_zero_dirty_signals_on_rollback_and_isolation() -> void:
	var world := WorldState.new()
	var catalog := ActionCatalog.new()
	assert_error_code(catalog.register_builtin_actions(), OK)

	# 1. 未公布动作必须被 QuestDefinition 拒绝
	var bad_action := QuestDefinition.from_dict({
		"id": "base:bad",
		"initial_stage": "a",
		"stages": ["a", "b"],
		"rules": [{
			"id": "r1",
			"from_stage": "a",
			"event": "go",
			"to_stage": "b",
			"actions": [{"action": "eval_arbitrary_code", "params": {}}],
		}],
	}, catalog)
	assert_false(bool(bad_action["ok"]))
	assert_error_code(bad_action["error"] as Error, ERR_DOES_NOT_EXIST)

	# 2. 支持回到旧阶段（closed -> open -> closed），且注册后篡改原 QuestDefinition 不影响执行器
	var lever_parsed := QuestDefinition.from_dict({
		"id": "base:lever",
		"initial_stage": "closed",
		"stages": ["closed", "open"],
		"rules": [
			{"id": "pull_open", "from_stage": "closed", "event": "open_lever", "to_stage": "open"},
			{"id": "pull_close", "from_stage": "open", "event": "close_lever", "to_stage": "closed", "allow_revisit": true},
		],
	}, catalog)
	var lever_def: QuestDefinition = lever_parsed["definition"]
	var runner := QuestRunner.new(world, catalog)
	assert_error_code(runner.register_quest(lever_def), OK)
	lever_def.rules.clear()
	assert_true(bool(runner.dispatch_event("open_lever")["ok"]))
	assert_eq(runner.get_stage("base:lever"), "open")
	assert_true(bool(runner.dispatch_event("close_lever")["ok"]))
	assert_eq(runner.get_stage("base:lever"), "closed")

	# 3. 动作中途失败必须零脏信号：既不发 quest_stage_changed，也不发 WorldState.flag_changed
	var fail_def := QuestDefinition.from_dict({
		"id": "base:atomic_test",
		"initial_stage": "start",
		"stages": ["start", "done"],
		"rules": [{
			"id": "partial_fail",
			"from_stage": "start",
			"event": "trigger_fail",
			"to_stage": "done",
			"actions": [
				{"action": "set_flag", "params": {"flag": "dirty_flag", "value": true}},
				{"action": "remove_item", "params": {"item": "base:missing_item", "count": 1}},
			],
		}],
	}, catalog)
	assert_error_code(runner.register_quest(fail_def["definition"]), OK)
	var bad_quest_signals: Array[String] = []
	var bad_world_signals: Array[String] = []
	runner.quest_stage_changed.connect(func(q: String, _f: String, _t: String) -> void: bad_quest_signals.append(q))
	world.flag_changed.connect(func(fid: String, _v: Variant) -> void: bad_world_signals.append(fid))

	var fail_res := runner.dispatch_event("trigger_fail")
	assert_false(bool(fail_res["ok"]))
	assert_eq(runner.get_stage("base:atomic_test"), "start")
	assert_false(world.has_flag("dirty_flag"), "失败动作之前已修改的旗标必须回滚")
	assert_true(bad_quest_signals.is_empty(), "失败事务不得发射任务信号")
	assert_true(bad_world_signals.is_empty(), "失败事务不得向 WorldState 监听者泄露脏信号")

	# 4. 死循环乒乓规则必须在步数上限终止且零脏信号
	var pingpong_def := QuestDefinition.from_dict({
		"id": "base:loop",
		"initial_stage": "s1",
		"stages": ["s1", "s2"],
		"rules": [
			{"id": "p1", "from_stage": "s1", "event": "spin", "to_stage": "s2", "actions": [{"action": "set_flag", "params": {"flag": "looped", "value": 1}}]},
			{"id": "p2", "from_stage": "s2", "event": "spin", "to_stage": "s1"},
		],
	}, catalog)
	var loop_runner := QuestRunner.new(world, catalog)
	assert_error_code(loop_runner.register_quest(pingpong_def["definition"]), OK)
	var loop_res := loop_runner.dispatch_event("spin", 6)
	assert_false(bool(loop_res["ok"]))
	assert_error_code(loop_res["error"] as Error, ERR_TIMEOUT)
	assert_eq(loop_runner.get_stage("base:loop"), "s1")
	assert_false(world.has_flag("looped"))
	assert_true(bad_world_signals.is_empty())


func test_condition_evaluator_hardening_and_nested_condition_depth() -> void:
	var world := WorldState.new()
	assert_error_code(world.set_flag("null_flag", null), OK)

	# 1. 畸形条件与非法非 JSON 值直接求值不得崩溃且不得误判为 true
	assert_false(ConditionEvaluator.evaluate({"all": 123}, world, {}))
	assert_false(ConditionEvaluator.evaluate({"not": "bad"}, world, {}))
	assert_false(ConditionEvaluator.evaluate({"type": "flag_equals"}, world, {}))
	assert_false(ConditionEvaluator.evaluate({"type": "flag_equals", "flag": "null_flag", "value": RefCounted.new()}, world, {}))

	# 2. validate 必须拒绝叶子节点的多余未知键
	assert_error_code(
		ConditionEvaluator.validate({"type": "flag_exists", "flag": "a", "value": false}),
		ERR_INVALID_DATA
	)

	# 3. 10 层合法嵌套 all 条件经 QuestDefinition.from_dict 解析不得崩溃
	var deep_cond: Dictionary = {"type": "flag_exists", "flag": "ok"}
	for _i in range(10):
		deep_cond = {"all": [deep_cond]}
	var catalog := ActionCatalog.new()
	var parsed := QuestDefinition.from_dict({
		"id": "base:deep_cond",
		"initial_stage": "a",
		"stages": ["a", "b"],
		"rules": [{
			"id": "r1",
			"from_stage": "a",
			"event": "go",
			"condition": deep_cond,
			"to_stage": "b",
		}],
	}, catalog)
	assert_true(bool(parsed["ok"]), "深度未超限的合法嵌套条件必须无崩溃解析")

	# 4. 三态求值下 not 包裹畸形/非法/超深条件必须保持 Fail-Closed（返回 false）
	assert_false(ConditionEvaluator.evaluate({"not": {"all": 123}}, world, {}))
	assert_false(ConditionEvaluator.evaluate({"not": {"type": "flag_equals", "flag": "null_flag", "value": RefCounted.new()}}, world, {}))
	var too_deep: Dictionary = {"type": "flag_exists", "flag": "ok"}
	for _i in range(ConditionEvaluator.MAX_DEPTH + 2):
		too_deep = {"all": [too_deep]}
	assert_false(ConditionEvaluator.evaluate({"not": too_deep}, world, {}))


func test_manual_quest_definition_normalization_and_signal_reentrancy_lock() -> void:
	var world := WorldState.new()
	var catalog := ActionCatalog.new()
	assert_error_code(catalog.register_builtin_actions(), OK)

	# 1. 手工构造省略可选字段（condition / actions / allow_revisit）的 QuestDefinition 必须规范化后无崩溃运行
	var manual_def := QuestDefinition.new()
	manual_def.id = "base:manual"
	manual_def.initial_stage = "a"
	manual_def.stages = PackedStringArray(["a", "b", "c"])
	manual_def.rules = [
		{"id": "r1", "from_stage": "a", "event": "step1", "to_stage": "b", "actions": [{"action": "set_flag", "params": {"flag": "step1_done", "value": true}}]},
		{"id": "r2", "from_stage": "b", "event": "step2", "to_stage": "c"},
	]
	var runner := QuestRunner.new(world, catalog)
	assert_error_code(runner.register_quest(manual_def), OK)

	# 2. 携带未知字段的规则必须被拒绝（防止环引用逃逸）
	var bad_manual := QuestDefinition.new()
	bad_manual.id = "base:bad_extra"
	bad_manual.initial_stage = "a"
	bad_manual.stages = PackedStringArray(["a", "b"])
	bad_manual.rules = [{"id": "r1", "from_stage": "a", "event": "go", "to_stage": "b", "unknown_extra": 1}]
	assert_error_code(runner.register_quest(bad_manual), ERR_INVALID_DATA)

	# 3. 监听 world.flag_changed 回调同步重入 dispatch_event 必须收到 ERR_BUSY，防止任务信号因果倒置
	var reentry_errors: Array[Error] = []
	var stage_log: Array[String] = []
	runner.quest_stage_changed.connect(func(_q: String, f: String, t: String) -> void: stage_log.append("%s->%s" % [f, t]))
	world.flag_changed.connect(func(fid: String, _v: Variant) -> void:
		if fid == "step1_done":
			var nested := runner.dispatch_event("step2")
			reentry_errors.append(nested["error"] as Error)
	)
	var r1 := runner.dispatch_event("step1")
	assert_true(bool(r1["ok"]))
	assert_eq(reentry_errors, [ERR_BUSY], "提交与发射信号期间重入 dispatch_event 必须返回 ERR_BUSY")
	assert_eq(stage_log, ["a->b"])


func test_action_catalog_get_action_schema_deep_copy_and_zero_arg_distinction() -> void:
	var catalog := ActionCatalog.new()
	assert_error_code(catalog.register_builtin_actions(), OK)
	assert_error_code(
		catalog.register_action("ping_bell", {}, func(_w: WorldState, _p: Dictionary) -> Error: return OK),
		OK
	)
	assert_error_code(
		catalog.register_action(
			"grant_bonus",
			{
				"amount": {"type": "int", "required": true},
				"note": {"type": "string", "required": false},
			},
			func(_w: WorldState, _p: Dictionary) -> Error: return OK
		),
		OK
	)
	catalog.seal()

	# 1. 内置动作 Schema 完整返回且为深拷贝（修改返回值绝不污染内部表）
	var add_schema := catalog.get_action_schema("add_item")
	assert_eq(add_schema.size(), 2)
	assert_eq(String((add_schema["item"] as Dictionary)["type"]), "string")
	assert_true(bool((add_schema["item"] as Dictionary)["required"]))
	assert_eq(String((add_schema["count"] as Dictionary)["type"]), "int")
	(add_schema["item"] as Dictionary)["type"] = "mutated"
	add_schema["injected"] = {"type": "bool", "required": false}
	var add_schema_again := catalog.get_action_schema("add_item")
	assert_eq(String((add_schema_again["item"] as Dictionary)["type"]), "string", "修改返回字典绝不能污染 ActionCatalog 内部 Schema")
	assert_false(add_schema_again.has("injected"))

	# 2. 自定义带可选参数动作 Schema 精确还原
	var bonus_schema := catalog.get_action_schema("grant_bonus")
	assert_eq(String((bonus_schema["amount"] as Dictionary)["type"]), "int")
	assert_true(bool((bonus_schema["amount"] as Dictionary)["required"]))
	assert_eq(String((bonus_schema["note"] as Dictionary)["type"]), "string")
	assert_false(bool((bonus_schema["note"] as Dictionary)["required"]))

	# 3. 已注册的无参数动作与未注册动作通过 has_action() 精确区分
	assert_true(catalog.has_action("ping_bell"))
	assert_eq(catalog.get_action_schema("ping_bell"), {})
	assert_false(catalog.has_action("missing_action"))
	assert_eq(catalog.get_action_schema("missing_action"), {})
