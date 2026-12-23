# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## L1 声明式对话领域驱动与 DialogueLineView 纯领域测试（完全脱离 Godot 场景树与节点独立运行）。


func test_declarative_driver_runs_conditions_quests_and_atomic_staging_without_scene_tree() -> void:
	var base_defs := {
		"quests": {
			"base:gate_quest": {
				"id": "base:gate_quest",
				"initial_stage": "locked",
				"stages": ["locked", "permitted"],
				"rules": [
					{
						"id": "grant_permit",
						"event": "permit_signed",
						"from_stage": "locked",
						"to_stage": "permitted",
						"condition": {},
						"actions": [],
					},
				],
			},
		},
		"dialogues": {
			"base:guard": {
				"id": "base:guard",
				"nodes": {
					"start": {
						"speaker": "守卫",
						"text": "出示通行证。",
						"tags": ["npc", "gate"],
						"choices": [
							{
								"text": "出示通行证",
								"next": "granted",
								"condition": {
									"all": [
										{"type": "item_at_least", "item": "base:pass", "count": 1},
										{"type": "quest_stage_is", "quest": "base:gate_quest", "stage": "permitted"},
									],
								},
								"actions": [
									{"action": "remove_item", "params": {"item": "base:pass", "count": 1}},
									{"action": "set_flag", "params": {"flag": "gate_open", "value": true}},
								],
							},
							{
								"text": "隐藏暗号",
								"next": "END",
								"condition": {"type": "flag_exists", "flag": "secret_code"},
								"hide_if_disabled": true,
							},
							{
								"text": "离开",
								"next": "END",
							},
						],
					},
					"granted": {
						"speaker": "守卫",
						"text": "放行！",
						"next": "END",
					},
				},
			},
			"base:atomic_fail": {
				"id": "base:atomic_fail",
				"nodes": {
					"start": {
						"speaker": "商人",
						"text": "交易？",
						"choices": [
							{
								"text": "加钱但目标缺失",
								"next": "missing_node",
								"actions": [
									{"action": "add_item", "params": {"item": "base:gold", "count": 100}},
								],
							},
						],
					},
				},
			},
		},
	}

	var pack_res := PackLoader.new().load_packs("0.1.0", base_defs)
	assert_true(pack_res.ok)
	var world := WorldState.new()
	var catalog := ActionCatalog.new()
	assert_error_code(catalog.register_builtin_actions(), OK)
	var quests := QuestRunner.new(world, catalog)
	assert_error_code(quests.load_from_registry(pack_res.registry), OK)

	var driver := DeclarativeDialogueDriver.new(pack_res.registry)

	# 1. 未满足道具与任务阶段时：选项 0 禁用、隐藏选项过滤、选项视图绝不暴露私有 actions 载荷
	var s1 := world.clone_state()
	var start1 := driver.start_session("base:guard", "start", s1, catalog, quests.get_stages_snapshot())
	assert_true(bool(start1["ok"]))
	assert_false(bool(start1["ended"]))
	var line1 := start1["line"] as DialogueLineView
	assert_eq(line1.speaker, "守卫")
	assert_eq(line1.tags, PackedStringArray(["npc", "gate"]))
	assert_eq(line1.choices.size(), 2, "hide_if_disabled 选项在未满足条件时必须被过滤")
	assert_false(bool(line1.choices[0]["enabled"]))
	assert_false((line1.choices[0] as Dictionary).has("actions"), "UI 行视图不得泄露私有 actions 载荷")

	var denied := driver.advance_session(0, world.clone_state(), catalog, quests.get_stages_snapshot())
	assert_false(bool(denied["ok"]))
	assert_error_code(denied["error"] as Error, ERR_UNAUTHORIZED)
	assert_true(driver.is_session_active())

	var leave := driver.advance_session(1, world.clone_state(), catalog, quests.get_stages_snapshot())
	assert_true(bool(leave["ok"]))
	assert_true(bool(leave["ended"]))
	assert_false(driver.is_session_active())

	# 2. 道具与任务阶段均满足后：通过轻量原生只读 get_stages_snapshot() 启用选项 0，在 staging 上扣道具设旗标并提交
	var initial_snap := quests.get_stages_snapshot()
	assert_true(initial_snap.is_read_only(), "get_stages_snapshot 必须返回原生只读字典")
	assert_eq(initial_snap, {"base:gate_quest": "locked"})

	assert_error_code(world.add_item("base:pass", 1), OK)
	var disp := quests.dispatch_event("permit_signed")
	assert_true(bool(disp["ok"]))
	var permitted_snap := quests.get_stages_snapshot()
	assert_true(permitted_snap.is_read_only(), "推进任务后返回的阶段快照仍须保持原生只读")
	assert_eq(permitted_snap, {"base:gate_quest": "permitted"})
	assert_eq(initial_snap, {"base:gate_quest": "locked"}, "旧快照须与后续任务推进隔离")

	var start2 := driver.start_session("base:guard", "start", world.clone_state(), catalog, quests.get_stages_snapshot())
	assert_true(bool(start2["ok"]))
	assert_true(bool((start2["line"] as DialogueLineView).choices[0]["enabled"]))

	var step_staging := world.clone_state()
	var adv := driver.advance_session(0, step_staging, catalog, quests.get_stages_snapshot())
	assert_true(bool(adv["ok"]))
	assert_true(bool(adv["dirty"]))
	assert_eq((adv["line"] as DialogueLineView).text, "放行！")
	# 驱动仅修改 staging，在调用方提交前权威 world 尚未变化
	assert_eq(world.get_item_count("base:pass"), 1)
	assert_error_code(world.commit_from_staging(step_staging), OK)
	assert_eq(world.get_item_count("base:pass"), 0)
	assert_eq(world.get_flag("gate_open"), true)

	var end2 := driver.advance_session(-1, world.clone_state(), catalog, quests.get_stages_snapshot())
	assert_true(bool(end2["ok"]))
	assert_true(bool(end2["ended"]))

	# 3. 选项动作成功但目标节点缺失时：返回 ERR_DOES_NOT_EXIST、驱动保持原行，调用方丢弃 staging 实现零半提交
	var start3 := driver.start_session("base:atomic_fail", "start", world.clone_state(), catalog, {})
	assert_true(bool(start3["ok"]))
	var bad_staging := world.clone_state()
	var bad_adv := driver.advance_session(0, bad_staging, catalog, {})
	assert_false(bool(bad_adv["ok"]))
	assert_error_code(bad_adv["error"] as Error, ERR_DOES_NOT_EXIST)
	assert_eq(driver.get_current_line().line_id, "start")
	assert_eq(world.get_item_count("base:gold"), 0, "失败步进丢弃 staging 后权威世界状态不得被污染")
	driver.cancel_session()


func test_declarative_driver_schema_validation_fail_closed_and_line_view_bounds() -> void:
	var base_defs := {
		"dialogues": {
			"base:bad_cond": {
				"id": "base:bad_cond",
				"nodes": {
					"start": {
						"text": "测试",
						"choices": [{"text": "绕过", "next": "END", "condition": false}],
					},
				},
			},
			"base:null_next": {
				"id": "base:null_next",
				"nodes": {
					"start": {"text": "空下一跳", "next": null},
				},
			},
			"base:bad_branch": {
				"id": "base:bad_branch",
				"nodes": {
					"start": {
						"type": "branch",
						"condition": {"type": "flag_equals", "flag": "missing_val"},
						"then": "END",
						"else": "award",
					},
					"award": {"text": "不应执行", "next": "END"},
				},
			},
			"base:loop_branch": {
				"id": "base:loop_branch",
				"nodes": {
					"start": {"type": "branch", "condition": {}, "then": "start", "else": "END"},
				},
			},
			"base:empty_cond": {
				"id": "base:empty_cond",
				"nodes": {
					"start": {"type": "branch", "condition": {}, "then": "ok_line", "else": "bad_line"},
					"ok_line": {
						"text": "无条件通过",
						"choices": [{"text": "继续", "next": "END", "condition": {}}],
					},
					"bad_line": {"text": "错误分支", "next": "END"},
				},
			},
			"base:non_empty_cond": {
				"id": "base:non_empty_cond",
				"nodes": {
					"start": {
						"type": "branch",
						"condition": {"type": "flag_exists", "flag": "any"},
						"then": "END",
						"else": "END",
					},
				},
			},
		},
	}

	var pack_res := PackLoader.new().load_packs("0.1.0", base_defs)
	assert_true(pack_res.ok)
	var world := WorldState.new()
	var driver := DeclarativeDialogueDriver.new(pack_res.registry)

	assert_error_code(driver.start_session("base:bad_cond", "start", world.clone_state())["error"] as Error, ERR_INVALID_DATA)
	assert_error_code(driver.start_session("base:null_next", "start", world.clone_state())["error"] as Error, ERR_INVALID_DATA)
	assert_error_code(driver.start_session("base:bad_branch", "start", world.clone_state())["error"] as Error, ERR_INVALID_DATA)
	assert_error_code(driver.start_session("base:loop_branch", "start", world.clone_state())["error"] as Error, ERR_TIMEOUT)

	# 无 WorldState 时：非空条件报 ERR_UNCONFIGURED，空条件 {} 按无条件真通过
	assert_error_code(driver.start_session("base:non_empty_cond", "start", null)["error"] as Error, ERR_UNCONFIGURED)
	var ok_empty := driver.start_session("base:empty_cond", "start", null)
	assert_true(bool(ok_empty["ok"]))
	assert_eq((ok_empty["line"] as DialogueLineView).text, "无条件通过")
	assert_true(bool((ok_empty["line"] as DialogueLineView).choices[0]["enabled"]))
	driver.cancel_session()

	# DialogueLineView.clone 对循环引用 metadata 有界截断不栈溢出，测试后显式断环释放
	var cyclic := {}
	cyclic["self"] = cyclic
	var view := DialogueLineView.new()
	view.metadata = cyclic
	var cloned := view.clone()
	assert_true(cloned != null)
	assert_true(cloned.metadata is Dictionary)
	cyclic.clear()
