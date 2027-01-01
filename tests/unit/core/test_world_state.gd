# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## L1 世界状态（队伍、背包、旗标、房间变化、通用位置）与跨周目档案契约测试。


func test_party_inventory_flags_and_signals_work_with_snapshot_isolation() -> void:
	var world := WorldState.new()
	var flag_events: Array[String] = []
	var inv_events: Array[String] = []
	world.flag_changed.connect(func(fid: String, _v: Variant) -> void: flag_events.append(fid))
	world.inventory_changed.connect(func(iid: String, cnt: int) -> void: inv_events.append("%s=%d" % [iid, cnt]))

	var hero := CharacterRecord.create("hero", "旅人", 20, 18)
	var ally := CharacterRecord.create("ally", "同伴", 30, 30)
	assert_error_code(world.upsert_character(hero), OK)
	assert_error_code(world.upsert_character(ally), OK)
	assert_error_code(world.set_party_order(PackedStringArray(["hero"])), OK)
	assert_eq(world.get_party_ids(), PackedStringArray(["hero"]))
	assert_error_code(world.set_party_order(PackedStringArray(["hero", "ally"])), OK)
	assert_eq(world.get_party_members().size(), 2)
	assert_error_code(world.set_party_order(PackedStringArray(["hero", "hero"])), ERR_INVALID_PARAMETER)
	assert_error_code(world.set_party_order(PackedStringArray(["unknown"])), ERR_INVALID_PARAMETER)

	# 返回角色为副本，外部修改不污染领域状态
	var copy_hero := world.get_character("hero")
	copy_hero.hp = 1
	assert_eq(world.get_character("hero").hp, 18)

	# 背包增减与下溢保护
	assert_error_code(world.add_item("base:apple", 3), OK)
	assert_error_code(world.remove_item("base:apple", 2), OK)
	assert_eq(world.get_item_count("base:apple"), 1)
	assert_error_code(world.remove_item("base:apple", 2), ERR_DOES_NOT_EXIST)
	assert_eq(world.get_item_count("base:apple"), 1)
	assert_eq(inv_events, ["base:apple=3", "base:apple=1"])

	# 旗标纯 JSON 校验（拒绝对象、NaN、超出 JSON 安全整数范围）与深拷贝隔离
	assert_error_code(world.set_flag("story.door", {"opened": true}), OK)
	assert_error_code(world.set_flag("bad_obj", RefCounted.new()), ERR_INVALID_DATA)
	assert_error_code(world.set_flag("bad_nan", NAN), ERR_INVALID_DATA)
	assert_error_code(world.set_flag("bad_int", 9007199254740992), ERR_INVALID_DATA)
	var fval: Dictionary = world.get_flag("story.door")
	fval["opened"] = false
	assert_eq(bool((world.get_flag("story.door") as Dictionary)["opened"]), true)
	assert_eq(flag_events, ["story.door"])


func test_max_depth_nested_flag_and_room_state_export_import_without_truncation() -> void:
	var world := WorldState.new()
	# 构造满 12 层合法嵌套字典，验证 get_*_snapshot / export_dict / import_dict 绝不因外层容器叠加深度崩溃或置 null
	var nested: Variant = "leaf"
	for _i in range(LocationRecord.MAX_PAYLOAD_DEPTH):
		nested = {"n": nested}
	assert_error_code(world.set_flag("deep_flag", nested), OK)
	assert_error_code(world.set_room_value("room_a", "deep_room", nested), OK)

	var flags_snap := world.get_flags_snapshot()
	var room_snap := world.get_room_snapshot("room_a")
	assert_true(flags_snap.has("deep_flag"))
	assert_true(room_snap.has("deep_room"))

	var exported := world.export_dict()
	assert_true(exported["flags"] is Dictionary)
	assert_true(exported["room_states"] is Dictionary)

	var restored := WorldState.new()
	assert_error_code(restored.import_dict(exported), OK)
	assert_eq(restored.get_flag("deep_flag"), nested)
	assert_eq(restored.get_room_value("room_a", "deep_room"), nested)


func test_location_room_state_and_transactional_import_rollback() -> void:
	var world := WorldState.new()
	var loc := LocationRecord.create("village_square", "north_gate", {"x": 120, "y": 64, "facing": "down"})
	loc.placement["raw_float"] = 2.0
	loc.placement["neg_zero"] = -0.0
	assert_error_code(world.set_location(loc), OK)
	assert_eq(world.get_location().placement["raw_float"], 2, "set_location 必须对 placement 浮点定型")
	assert_eq(world.get_location().placement["neg_zero"], 0)
	assert_false(world.has_room_value("village_square", "chest_opened"))
	assert_error_code(world.set_room_value("village_square", "null_marker", null), OK)
	assert_true(world.has_room_value("village_square", "null_marker"), "值为 null 的房间键 has_room_value 应为 true")
	assert_error_code(world.set_room_value("village_square", "chest_opened", true), OK)
	assert_error_code(world.set_custom_section("battle_stats", {"spared": 4}), OK)

	var snap := world.export_dict()
	var bad := snap.duplicate(true)
	bad["party_order"] = ["non_existent_member"]
	assert_error_code(world.import_dict(bad), ERR_INVALID_DATA, "非法快照导入必须失败")

	# 失败导入后原有数据 100% 保持不变
	assert_eq(world.get_location().map_id, "village_square")
	assert_eq(world.get_room_value("village_square", "chest_opened"), true)
	assert_eq(int(world.get_custom_section("battle_stats")["spared"]), 4)


func test_meta_profile_round_trip_overflow_guard_and_rollback() -> void:
	var meta := MetaProfile.new()
	assert_error_code(meta.unlock_ending("pacifist"), OK)
	assert_error_code(meta.increment_counter("resets", 2), OK)
	assert_error_code(meta.increment_counter("resets", LocationRecord.MAX_SAFE_JSON_INT), ERR_PARAMETER_RANGE_ERROR)
	assert_error_code(meta.increment_counter("resets", -10), ERR_PARAMETER_RANGE_ERROR)
	assert_error_code(meta.set_flag("remembered_name", true), OK)

	var exported := meta.export_dict()
	var restored := MetaProfile.new()
	assert_error_code(restored.import_dict(exported), OK)
	assert_true(restored.has_ending("pacifist"))
	assert_eq(restored.get_counter("resets"), 2)
	assert_eq(restored.get_flag("remembered_name"), true)

	assert_error_code(restored.import_dict({"counters": {"resets": -5}}), ERR_INVALID_DATA)
	assert_eq(restored.get_counter("resets"), 2, "失败导入不得覆盖已有跨周目档案")


func test_total_node_budget_and_commit_from_staging_signal_reentrancy() -> void:
	# 1. 容器节点总额上限在写入时拦截，保证任何已写入内存的状态均可无损导出与导回
	var world := WorldState.new()
	var chunk: Array = []
	chunk.resize(3800)
	for i in range(3800):
		chunk[i] = i
	for i in range(6):
		assert_error_code(world.set_flag("f%d" % i, chunk), OK)
	assert_error_code(world.set_flag("f_over", chunk), ERR_OUT_OF_MEMORY, "超出全容器 24576 节点预算必须在写入期拦截")
	var reimported := WorldState.new()
	assert_error_code(reimported.import_dict(world.export_dict()), OK, "合法写入的内存状态必须必可导回")

	# 2. commit_from_staging 回调内修改未变更旗标 b 不得导致 b 发射两次信号
	var w2 := WorldState.new()
	assert_error_code(w2.set_flag("a", 1), OK)
	assert_error_code(w2.set_flag("b", 1), OK)
	var staging := w2.clone_state()
	assert_error_code(staging.set_flag("a", 2), OK)

	var seen_events: Array[String] = []
	var on_flag_changed := func(fid: String, val: Variant) -> void:
		seen_events.append("%s=%s" % [fid, str(val)])
		if fid == "a" and val == 2:
			w2.set_flag("b", 2)
	w2.flag_changed.connect(on_flag_changed)
	assert_error_code(w2.commit_from_staging(staging), OK)
	w2.flag_changed.disconnect(on_flag_changed)
	assert_eq(seen_events, ["a=2", "b=2"], "回调修改 b 仅应发射一次信号，不得与旧差异循环重复")


func test_reset_restores_initial_state_in_place_without_touching_external_state() -> void:
	var world := WorldState.new()
	var meta := MetaProfile.new()
	assert_error_code(meta.set_flag("cleared_once", true), OK)

	var hero := CharacterRecord.create("base:hero", "旅人", 24, 15)
	assert_error_code(world.upsert_character(hero), OK)
	assert_error_code(world.set_party_order(PackedStringArray(["base:hero"])), OK)
	assert_error_code(world.add_item("base:herb", 3), OK)
	assert_error_code(world.set_flag("cave_unlocked", true), OK)
	assert_error_code(world.set_room_value("base:village", "lantern_lit", true), OK)
	assert_error_code(world.set_location(LocationRecord.create("base:cavern", "west", {"x": 120, "y": 40})), OK)
	assert_error_code(world.set_custom_section("stats", {"steps": 42}), OK)

	var same_ref := world
	var sig_hits: Array[String] = []
	world.flag_changed.connect(func(fid: String, _v: Variant) -> void: sig_hits.append(fid))

	world.reset()

	assert_eq(world, same_ref, "reset 必须保持原有 WorldState 实例引用有效")
	assert_eq(world.get_party_ids(), PackedStringArray(), "reset 后队伍列表应为空")
	assert_eq(world.get_character("base:hero"), null, "reset 后角色表应清空")
	assert_eq(world.get_item_count("base:herb"), 0, "reset 后背包应清空")
	assert_eq(world.get_flag("cave_unlocked", false), false, "reset 后剧情旗标应清空")
	assert_eq(world.get_room_value("base:village", "lantern_lit", false), false, "reset 后房间状态应清空")
	assert_eq(world.get_location().map_id, "", "reset 后当前位置应恢复空记录")
	assert_true(world.get_custom_section("stats").is_empty(), "reset 后自定义扩展段应清空")
	assert_eq(world.get_total_json_nodes(), 4, "reset 后节点预算计数应准确回到初始值 4")
	assert_eq(sig_hits, [], "reset 共用 import_dict 静默语义，不发出半成品中间信号")
	assert_eq(meta.get_flag("cleared_once", false), true, "WorldState.reset 绝不得触碰 MetaProfile")

	# 重置后原有信号连接与正常写入能力保持完整可用
	assert_error_code(world.set_flag("after_reset", true), OK)
	assert_eq(sig_hits, ["after_reset"], "reset 后既有信号监听应保持有效")
