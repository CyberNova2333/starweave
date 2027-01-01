# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## Step 5D 批 2A 验收套件（ADR-0016 四项设计纠偏与补充验收 1–6 的 2A 范围）。
## 覆盖：
## 1. 游戏自定义默认玩法解析、冲突诊断与显式候选不回落；
## 2. 创作者能力快照完整 JSON 往返（内置/BootConfig/直注/无参动作区分、未开放隔离、运行期不受快照影响）；
## 3. 5B 内容束导出、跨包/第一方/共享货币引用、缺失引用拦截与授权覆写双序及复验；
## 4. 玩家任务事件归属、双包隔离、保留标准前缀拦截、共享事件与覆写最终 owner 判定；
## 5. 四类内容作者写入路径统一隔离、战斗经验/金币上限边界、缺失 ActionCatalog 拦截与互斥主行为诊断；
## 6. EncounterZone2D 与同目标双独立条件门的导出与 Fail-Closed 重建往返。

var _stage: Node2D
var _temp_dirs: Array[String] = []


func before_each() -> void:
	_stage = Node2D.new()
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.add_child(_stage)
	_temp_dirs.clear()


func after_each() -> void:
	if _stage != null and is_instance_valid(_stage):
		if _stage.get_parent() != null:
			_stage.get_parent().remove_child(_stage)
		_stage.free()
	_stage = null
	for d in _temp_dirs:
		_remove_dir_recursive(d)
	_temp_dirs.clear()


func test_acceptance1_custom_runtime_defaults_and_capability_authorization() -> void:
	var work_dir := _make_temp_dir("b2a_acc1")
	var base_bundle := _make_base_bundle()
	var base_compiled := base_bundle.compile(null, false)
	assert_true(base_compiled.ok)

	# 准备带具名候选的 4 组 ImplementationSet
	var exp_modes := ImplementationSet.new(TopDownExplorationMode.new())
	assert_error_code(exp_modes.add(&"side", SideScrollExplorationMode.new()), OK)
	var bat_modes := ImplementationSet.new(BulletTurnBattleSession.new())
	assert_error_code(bat_modes.add(&"duel", MinimalDuelBattleSession.new()), OK)
	var dmg_formulas := ImplementationSet.new(DamageFormulaPolicy.new())
	assert_error_code(dmg_formulas.add(&"crit", DamageFormulaPolicy.new()), OK)
	var set_policies := ImplementationSet.new(BattleSettlementPolicy.new())
	assert_error_code(set_policies.add(&"strict", BattleSettlementPolicy.new("currency:gold")), OK)

	var host := EngineHost.new()
	_stage.add_child(host)
	assert_error_code(host.start([exp_modes, bat_modes, dmg_formulas, set_policies]), OK)

	var catalog := ActionCatalog.new()
	assert_error_code(catalog.register_builtin_actions(), OK)

	# 1. 引擎内置默认配置（runtime_defaults 为空）："" 合法
	var builtin_manifest := PackCapabilityManifest.new()
	assert_eq(
		builtin_manifest.validate_against_runtime(exp_modes, catalog, bat_modes, dmg_formulas, set_policies, {}),
		[],
		"内置默认配置下默认开放清单应零错误"
	)

	# 2. 游戏配置了具名默认实现（side / duel / crit / strict），但开放清单仅允许 "" 未显式开放具名项 -> 必须冲突报错
	var cfg_named := RuntimeBootConfig.new()
	cfg_named.default_exploration_mode_id = &"side"
	cfg_named.default_battle_mode_id = &"duel"
	cfg_named.default_damage_formula_id = &"crit"
	cfg_named.default_settlement_policy_id = &"strict"
	var named_defaults := PackCapabilityManifest.defaults_from_boot_config(cfg_named)
	assert_eq(String(named_defaults["exploration_mode"]), "side")
	assert_eq(String(named_defaults["battle_mode"]), "duel")

	var conflict_diags := builtin_manifest.validate_against_runtime(
		exp_modes, catalog, bat_modes, dmg_formulas, set_policies, named_defaults
	)
	assert_eq(_count_diag_code(conflict_diags, "CONFLICTING_DEFAULT_CAPABILITY"), 4, "四项具名默认未开放时应全部报 CONFLICTING_DEFAULT_CAPABILITY")

	# 3. 导出一个使用 "" 默认玩法与策略的普通玩家包（含房间 + 遭遇），测试冲突阻断与显式开放后通过
	var pack_proj := PackProjectResource.new()
	pack_proj.pack_id = "pack_def"
	pack_proj.kind = "datapack"
	pack_proj.version = "1.0.0"
	var pb := ContentBundleResource.new()
	pb.encounters.append(_make_simple_encounter("pack_def:slime", "", "", ""))
	pack_proj.content_bundle = pb
	pack_proj.room_entries.append({
		"id": "pack_def:room",
		"scene": _make_simple_room_scene("base:village", "default"),
		"exploration_mode_id": "",
	})
	var pack_dir := work_dir.path_join("pack_def")
	var exp_res := PackExporter.export_pack_to_directory(pack_proj, pack_dir)
	assert_true(bool(exp_res["ok"]))

	# 离线快照带冲突默认时，导出期也可提前报错
	var conflict_snap := PackCapabilityManifest.from_creator_snapshot(
		builtin_manifest.export_creator_snapshot("0.1.0", catalog, named_defaults)
	)
	assert_true(conflict_snap != null)
	var exp_conflict := PackExporter.export_pack_to_directory(pack_proj, work_dir.path_join("pack_def_conflict"), conflict_snap)
	assert_false(bool(exp_conflict["ok"]))
	assert_true(_has_diag_code(exp_conflict["diagnostics"] as Array, "CONFLICTING_DEFAULT_CAPABILITY"))

	var load_res := PackLoader.new().load_packs("0.1.0", base_compiled.base_definitions, {}, PackedStringArray([pack_dir]))
	assert_true(load_res.ok)
	var exploration := _make_bound_exploration(exp_modes, &"side")
	var battle := _make_bound_battle(bat_modes, dmg_formulas, set_policies, &"duel", &"crit", &"strict")
	assert_eq(exploration.get_default_mode_id(), &"side")
	assert_eq(battle.get_default_battle_mode_id(), &"duel")
	assert_eq(battle.get_default_damage_formula_id(), &"crit")
	assert_eq(battle.get_default_settlement_policy_id(), &"strict")
	assert_error_code(exploration.register_map("base:village", _make_first_party_room_scene()), OK)

	# 冲突清单运行期必须 Fail-Closed，绝不注册房间
	var pr_conflict := PackRoomRuntime.new().setup_player_rooms(
		load_res.registry, exploration, builtin_manifest, exp_modes, catalog, bat_modes, dmg_formulas, set_policies, named_defaults, battle
	)
	assert_false(bool(pr_conflict["ok"]))
	assert_true(_has_diag_code(pr_conflict["diagnostics"] as Array, "CONFLICTING_DEFAULT_CAPABILITY"))
	assert_false(exploration.has_map("pack_def:room"))

	# 显式开放具名默认实现后，普通玩家包留空 "" 无须填写高级 ID 即可顺利通过
	var open_named_manifest := PackCapabilityManifest.new()
	open_named_manifest.allowed_exploration_modes = PackedStringArray(["", "side"])
	open_named_manifest.allowed_battle_modes = PackedStringArray(["", "duel"])
	open_named_manifest.allowed_damage_formulas = PackedStringArray(["", "crit"])
	open_named_manifest.allowed_settlement_policies = PackedStringArray(["", "strict"])
	var pr_ok := PackRoomRuntime.new().setup_player_rooms(
		load_res.registry, exploration, open_named_manifest, exp_modes, catalog, bat_modes, dmg_formulas, set_policies, named_defaults, battle
	)
	assert_true(bool(pr_ok["ok"]), "显式开放具名默认后留空 '' 玩家包必须顺利通过：%s" % str(pr_ok["diagnostics"]))
	assert_true(exploration.has_map("pack_def:room"))

	# 4. 清单移除 "" 仅开放具名 "duel" 时，留空 "" 被拒绝（不静默放行），显式 "duel" 通过
	var no_empty_manifest := PackCapabilityManifest.new()
	no_empty_manifest.allowed_exploration_modes = PackedStringArray(["", "side"])
	no_empty_manifest.allowed_battle_modes = PackedStringArray(["duel"])
	no_empty_manifest.allowed_damage_formulas = PackedStringArray(["", "crit"])
	no_empty_manifest.allowed_settlement_policies = PackedStringArray(["", "strict"])
	var pr_no_empty := PackRoomRuntime.new().setup_player_rooms(
		load_res.registry, exploration, no_empty_manifest, exp_modes, catalog, bat_modes, dmg_formulas, set_policies, named_defaults, battle
	)
	assert_false(bool(pr_no_empty["ok"]))
	assert_true(_has_diag_code(pr_no_empty["diagnostics"] as Array, "UNAUTHORIZED_BATTLE_MODE"))

	# 5. 显式点名未开放或不存在的玩法/策略，绝不回落至默认实现
	var bad_explicit_proj := PackProjectResource.new()
	bad_explicit_proj.pack_id = "pack_bad_mode"
	bad_explicit_proj.kind = "datapack"
	bad_explicit_proj.version = "1.0.0"
	var bad_b := ContentBundleResource.new()
	bad_b.encounters.append(_make_simple_encounter("pack_bad_mode:boss", "unopened_battle", "", ""))
	bad_explicit_proj.content_bundle = bad_b
	var bad_dir := work_dir.path_join("pack_bad_mode")
	assert_true(bool(PackExporter.export_pack_to_directory(bad_explicit_proj, bad_dir)["ok"]))
	var bad_load := PackLoader.new().load_packs("0.1.0", base_compiled.base_definitions, {}, PackedStringArray([bad_dir]))
	assert_true(bad_load.ok)
	var pr_bad_exp := PackRoomRuntime.new().setup_player_rooms(
		bad_load.registry, exploration, open_named_manifest, exp_modes, catalog, bat_modes, dmg_formulas, set_policies, named_defaults, battle
	)
	assert_false(bool(pr_bad_exp["ok"]))
	assert_true(_has_diag_code(pr_bad_exp["diagnostics"] as Array, "UNAUTHORIZED_BATTLE_MODE"))

	# 6. 已开放替代玩法（side + duel）正常通过（传入 battle 直接以 Runner 绑定值为准，无须重复手写 runtime_defaults）
	var alt_proj := PackProjectResource.new()
	alt_proj.pack_id = "pack_alt"
	alt_proj.kind = "datapack"
	alt_proj.version = "1.0.0"
	var alt_b := ContentBundleResource.new()
	alt_b.encounters.append(_make_simple_encounter("pack_alt:duel_foe", "duel", "crit", "strict"))
	alt_proj.content_bundle = alt_b
	alt_proj.room_entries.append({
		"id": "pack_alt:side_cavern",
		"scene": _make_simple_room_scene("base:village", "default"),
		"exploration_mode_id": "side",
	})
	var alt_dir := work_dir.path_join("pack_alt")
	assert_true(bool(PackExporter.export_pack_to_directory(alt_proj, alt_dir)["ok"]))
	var alt_load := PackLoader.new().load_packs("0.1.0", base_compiled.base_definitions, {}, PackedStringArray([alt_dir]))
	assert_true(alt_load.ok)
	var pr_alt := PackRoomRuntime.new().setup_player_rooms(
		alt_load.registry, exploration, open_named_manifest, exp_modes, catalog, bat_modes, dmg_formulas, set_policies, {}, battle
	)
	assert_true(bool(pr_alt["ok"]), "已开放具名替代玩法与策略应通过：%s" % str(pr_alt["diagnostics"]))


func test_acceptance2_creator_snapshot_full_roundtrip_and_zero_arg_actions() -> void:
	var work_dir := _make_temp_dir("b2a_acc2")

	# 通过真实 GameRuntime + RuntimeBootConfig.custom_actions 与直接注册 ActionCatalog 双路径准备动作目录
	var rt := GameRuntime.new()
	_stage.add_child(rt)
	var cfg := RuntimeBootConfig.new()
	cfg.custom_actions = [
		{
			"name": "grant_title",
			"schema": {
				"title": {"type": "string", "required": true},
				"rank": {"type": "int", "required": false},
			},
			"handler": func(_w: WorldState, _p: Dictionary) -> Error: return OK,
		},
		{
			"name": "internal_admin",
			"schema": {"secret": {"type": "bool", "required": true}},
			"handler": func(_w: WorldState, _p: Dictionary) -> Error: return OK,
		},
	]
	assert_error_code(rt.boot(cfg), OK)

	# 再构建一份独立 ActionCatalog 验证直接 register_action 的无参数动作与未注册动作区分
	var direct_catalog := ActionCatalog.new()
	assert_error_code(direct_catalog.register_builtin_actions(), OK)
	assert_error_code(
		direct_catalog.register_action(
			"grant_title",
			{"title": {"type": "string", "required": true}, "rank": {"type": "int", "required": false}},
			func(_w: WorldState, _p: Dictionary) -> Error: return OK
		),
		OK
	)
	assert_error_code(
		direct_catalog.register_action("ring_chime", {}, func(_w: WorldState, _p: Dictionary) -> Error: return OK),
		OK
	)
	assert_error_code(
		direct_catalog.register_action("internal_admin", {"secret": {"type": "bool", "required": true}}, func(_w: WorldState, _p: Dictionary) -> Error: return OK),
		OK
	)
	direct_catalog.seal()

	var manifest := PackCapabilityManifest.new()
	manifest.allowed_exploration_modes = PackedStringArray(["", "side"])
	manifest.allowed_battle_modes = PackedStringArray(["", "duel"])
	manifest.allowed_damage_formulas = PackedStringArray(["", "crit"])
	manifest.allowed_settlement_policies = PackedStringArray(["", "strict"])
	manifest.allowed_action_names = PackedStringArray([
		"set_flag",
		"clear_flag",
		"add_item",
		"remove_item",
		"set_room_value",
		"grant_title",
		"ring_chime",
		"ghost_missing_action",
	])
	manifest.open_writable_flags = PackedStringArray(["base:shared_bell"])
	manifest.open_writable_room_keys = PackedStringArray(["base:lantern_lit"])
	manifest.open_writable_items = PackedStringArray(["base:herb", "currency:gold"])
	manifest.open_quest_events = PackedStringArray(["base:festival_start"])
	manifest.open_override_targets = PackedStringArray(["items/base:herb"])
	manifest.open_resource_targets = PackedStringArray(["base:tiles/village"])
	manifest.max_player_encounter_exp = 250
	manifest.max_player_encounter_gold = 120
	assert_error_code(manifest.add_portal_anchor("north_gate", "base:village", Vector2(100.0, 20.0), Vector2(40.0, 20.0), "default", "北门"), OK)

	# 1. 验证从 GameRuntime.action_catalog 导出（含内置与 RuntimeBootConfig.custom_actions，不泄露未开放 internal_admin）
	var rt_snap := manifest.export_creator_snapshot("0.1.0", rt.action_catalog)
	var rt_schemas := rt_snap["allowed_action_schemas"] as Dictionary
	assert_true(rt_schemas.has("add_item"))
	assert_true(rt_schemas.has("grant_title"))
	assert_false(rt_schemas.has("internal_admin"), "未开放的内部动作绝不能出现在创作者快照中")
	assert_false(rt_schemas.has("ghost_missing_action"), "未注册动作不应出现在快照 Schema 中")

	# 2. 验证从直注 ActionCatalog 导出并完整 JSON 序列化/反序列化往返
	var raw_snap := manifest.export_creator_snapshot("0.1.0", direct_catalog, {"battle_mode": "duel"})
	var json_str := JSON.stringify(raw_snap)
	var parsed: Variant = JSON.parse_string(json_str)
	assert_true(parsed is Dictionary)
	var restored := PackCapabilityManifest.from_creator_snapshot(parsed as Dictionary)
	assert_true(restored != null, "合法快照 JSON 必须完整还原")

	assert_eq(Array(restored.allowed_exploration_modes), ["", "side"])
	assert_eq(Array(restored.allowed_battle_modes), ["", "duel"])
	assert_eq(Array(restored.allowed_damage_formulas), ["", "crit"])
	assert_eq(Array(restored.allowed_settlement_policies), ["", "strict"])
	assert_eq(Array(restored.open_writable_flags), ["base:shared_bell"])
	assert_eq(Array(restored.open_writable_room_keys), ["base:lantern_lit"])
	assert_eq(Array(restored.open_writable_items), ["base:herb", "currency:gold"])
	assert_eq(Array(restored.open_quest_events), ["base:festival_start"])
	assert_eq(restored.max_player_encounter_exp, 250)
	assert_eq(restored.max_player_encounter_gold, 120)
	assert_eq(String(restored.get_snapshot_runtime_defaults().get("battle_mode", "")), "duel")
	assert_true(restored.has_portal_anchor("north_gate"))

	# 3. 合法无参数动作与不存在动作精确区分
	assert_true(restored.has_snapshot_action_schema("ring_chime"), "已注册无参动作必须保留在快照中")
	assert_eq(restored.get_snapshot_action_schema("ring_chime"), {})
	assert_false(restored.has_snapshot_action_schema("ghost_missing_action"), "不存在动作不能冒充无参动作")
	assert_false(restored.has_snapshot_action_schema("internal_admin"))
	var gt_schema := restored.get_snapshot_action_schema("grant_title")
	assert_eq(String((gt_schema["title"] as Dictionary)["type"]), "string")
	assert_true(bool((gt_schema["title"] as Dictionary)["required"]))
	assert_false(bool((gt_schema["rank"] as Dictionary)["required"]))

	# 4. 畸形快照 Fail-Closed 返回 null
	var bad_schema_snap := (parsed as Dictionary).duplicate(true)
	(bad_schema_snap["allowed_action_schemas"] as Dictionary)["grant_title"] = {"title": {"type": "eval_script", "required": true}}
	assert_eq(PackCapabilityManifest.from_creator_snapshot(bad_schema_snap), null)
	var bad_def_snap := (parsed as Dictionary).duplicate(true)
	(bad_def_snap["runtime_defaults"] as Dictionary)["unknown_slot"] = "x"
	assert_eq(PackCapabilityManifest.from_creator_snapshot(bad_def_snap), null)

	# 5. 篡改快照 JSON 开放未授权动作（internal_admin），导出虽可用篡改快照绕过离线提示，但运行期必须被游戏权威清单拦截
	var tampered_dict := (parsed as Dictionary).duplicate(true)
	(tampered_dict["allowed_action_names"] as Array).append("internal_admin")
	(tampered_dict["allowed_action_schemas"] as Dictionary)["internal_admin"] = {"secret": {"type": "bool", "required": true}}
	var tampered_snap := PackCapabilityManifest.from_creator_snapshot(tampered_dict)
	assert_true(tampered_snap != null)

	var sneak_proj := PackProjectResource.new()
	sneak_proj.pack_id = "pack_sneak"
	sneak_proj.kind = "datapack"
	sneak_proj.version = "1.0.0"
	var sneak_bundle := ContentBundleResource.new()
	sneak_bundle.dialogues.append(_make_action_dialogue("pack_sneak:hi", _make_custom_action("internal_admin", {"secret": true})))
	sneak_proj.content_bundle = sneak_bundle
	var sneak_dir := work_dir.path_join("pack_sneak")
	assert_true(bool(PackExporter.export_pack_to_directory(sneak_proj, sneak_dir, tampered_snap)["ok"]))

	var base_compiled := _make_base_bundle().compile(null, false)
	var sneak_load := PackLoader.new().load_packs("0.1.0", base_compiled.base_definitions, {}, PackedStringArray([sneak_dir]))
	assert_true(sneak_load.ok)
	var auth_manifest := PackCapabilityManifest.new()
	auth_manifest.allowed_action_names = PackedStringArray(["set_flag", "clear_flag", "add_item", "remove_item", "set_room_value", "grant_title", "ring_chime"])
	var exp_set := ImplementationSet.new(TopDownExplorationMode.new())
	var h2 := EngineHost.new()
	_stage.add_child(h2)
	assert_error_code(h2.start([exp_set]), OK)
	var exploration := _make_bound_exploration(exp_set, &"")
	var rt_check := PackRoomRuntime.new().setup_player_rooms(sneak_load.registry, exploration, auth_manifest, exp_set, direct_catalog)
	assert_false(bool(rt_check["ok"]), "篡改离线快照绝不能绕过游戏运行期权威清单")
	assert_true(_has_diag_code(rt_check["diagnostics"] as Array, "UNAUTHORIZED_ACTION"))


func test_acceptance3_cross_pack_first_party_refs_currency_and_override_revalidation() -> void:
	var work_dir := _make_temp_dir("b2a_acc3")
	var base_compiled := _make_base_bundle().compile(null, false)
	assert_true(base_compiled.ok)

	var exp_set := ImplementationSet.new(TopDownExplorationMode.new())
	var sp_set := ImplementationSet.new(BattleSettlementPolicy.new("currency:star_coin"))
	var host := EngineHost.new()
	_stage.add_child(host)
	assert_error_code(host.start([exp_set, sp_set]), OK)
	var catalog := ActionCatalog.new()
	assert_error_code(catalog.register_builtin_actions(), OK)

	# 0. content_bundle.maps 禁止在玩家包导出
	var maps_proj := PackProjectResource.new()
	maps_proj.pack_id = "pack_maps"
	maps_proj.kind = "datapack"
	maps_proj.version = "1.0.0"
	var maps_bundle := ContentBundleResource.new()
	var me := MapEntryResource.new()
	me.map_id = "pack_maps:illegal_map"
	me.scene = _make_first_party_room_scene()
	maps_bundle.maps.append(me)
	maps_proj.content_bundle = maps_bundle
	var maps_exp := PackExporter.export_pack_to_directory(maps_proj, work_dir.path_join("pack_maps"))
	assert_false(bool(maps_exp["ok"]))
	assert_true(_has_diag_code(maps_exp["diagnostics"] as Array, "UNSUPPORTED_BUNDLE_MAPS"))

	# 1. 依赖包 pack_dep 提供 relic 物品与事件
	var dep_proj := PackProjectResource.new()
	dep_proj.pack_id = "pack_dep"
	dep_proj.kind = "datapack"
	dep_proj.version = "1.0.0"
	var dep_b := ContentBundleResource.new()
	dep_b.items.append(_make_item("pack_dep:relic", "古代遗物", false, 0))
	dep_proj.content_bundle = dep_b
	var dep_dir := work_dir.path_join("pack_dep")
	assert_true(bool(PackExporter.export_pack_to_directory(dep_proj, dep_dir)["ok"]))

	# 2. 主包 pack_main 引用：第一方 base:herb + 依赖 pack_dep:relic + 共享货币 currency:gold / currency:star_coin（均无 ItemResource）
	var main_proj := PackProjectResource.new()
	main_proj.pack_id = "pack_main"
	main_proj.kind = "datapack"
	main_proj.version = "1.0.0"
	main_proj.add_dependency("pack_dep", "1.0.0")
	var main_b := ContentBundleResource.new()
	main_b.items.append(_make_item("pack_main:badge", "探险徽章", false, 0))
	var q := QuestResource.new()
	q.id = "pack_main:collect"
	q.initial_stage = "start"
	q.stages = PackedStringArray(["start", "done"])
	var qr := QuestRuleResource.new()
	qr.rule_id = "finish"
	qr.from_stage = "start"
	qr.event_id = "pack_dep:altar_activated"
	qr.to_stage = "done"
	var c_all := ConditionResource.new()
	c_all.kind = ConditionResource.Kind.ALL
	c_all.sub_conditions = [
		_make_cond_item("base:herb", 1),
		_make_cond_item("pack_dep:relic", 1),
		_make_cond_item("currency:gold", 5),
		_make_cond_item("currency:star_coin", 1),
		_make_cond_flag("pack_main:dynamic_flag"),
	]
	qr.condition = c_all
	qr.actions = [
		_make_item_action(ActionCallResource.Kind.ADD_ITEM, "base:herb", 1),
		_make_item_action(ActionCallResource.Kind.ADD_ITEM, "currency:gold", 10),
	]
	q.rules.append(qr)
	main_b.quests.append(q)
	main_proj.content_bundle = main_b
	var main_dir := work_dir.path_join("pack_main")
	# 离线导出不误拒来自第一方/依赖包/共享货币的引用
	var main_exp := PackExporter.export_pack_to_directory(main_proj, main_dir)
	assert_true(bool(main_exp["ok"]), "离线导出不应误拒第一方、依赖与货币引用：%s" % str(main_exp["diagnostics"]))

	var manifest := PackCapabilityManifest.new()
	manifest.open_writable_items = PackedStringArray(["base:herb", "currency:gold"])
	manifest.open_override_targets = PackedStringArray(["items/base:herb", "dialogues/base:elder"])

	var load_ok := PackLoader.new().load_packs("0.1.0", base_compiled.base_definitions, {}, PackedStringArray([dep_dir, main_dir]), manifest.open_override_targets)
	assert_true(load_ok.ok)
	var exploration := _make_bound_exploration(exp_set, &"")
	var battle_sp := _make_bound_battle(null, null, sp_set, &"", &"", &"")
	assert_error_code(exploration.register_map("base:village", _make_first_party_room_scene()), OK)
	var pr_ok := PackRoomRuntime.new().setup_player_rooms(load_ok.registry, exploration, manifest, exp_set, catalog, null, null, sp_set, {}, battle_sp)
	assert_true(bool(pr_ok["ok"]), "最终合并后合法第一方/依赖/货币引用必须通过：%s" % str(pr_ok["diagnostics"]))

	# 3. 最终确实缺失的物品引用与任务阶段引用必须得到明确诊断
	var broken_proj := PackProjectResource.new()
	broken_proj.pack_id = "pack_broken"
	broken_proj.kind = "datapack"
	broken_proj.version = "1.0.0"
	var broken_b := ContentBundleResource.new()
	var bq := QuestResource.new()
	bq.id = "pack_broken:q"
	bq.initial_stage = "a"
	bq.stages = PackedStringArray(["a", "b"])
	var bqr := QuestRuleResource.new()
	bqr.rule_id = "r1"
	bqr.from_stage = "a"
	bqr.event_id = "pack_broken:go"
	bqr.to_stage = "b"
	bqr.condition = _make_cond_item("pack_broken:ghost_item", 1)
	bq.rules.append(bqr)
	broken_b.quests.append(bq)
	broken_proj.content_bundle = broken_b
	var broken_dir := work_dir.path_join("pack_broken")
	assert_true(bool(PackExporter.export_pack_to_directory(broken_proj, broken_dir)["ok"]))
	var broken_load := PackLoader.new().load_packs("0.1.0", base_compiled.base_definitions, {}, PackedStringArray([broken_dir]))
	assert_true(broken_load.ok)
	var pr_broken := PackRoomRuntime.new().setup_player_rooms(broken_load.registry, exploration, manifest, exp_set, catalog)
	assert_false(bool(pr_broken["ok"]))
	assert_true(_has_diag_code(pr_broken["diagnostics"] as Array, "UNRESOLVED_ITEM_REFERENCE"))

	# 4. 授权覆写双序（药草恢复 10 vs 20）与覆写后依据最终生效内容复验
	var herb10_dir := work_dir.path_join("pack_herb10")
	var herb20_dir := work_dir.path_join("pack_herb20")
	assert_true(bool(_export_herb_override_pack("pack_herb10", 10, herb10_dir)["ok"]))
	assert_true(bool(_export_herb_override_pack("pack_herb20", 20, herb20_dir)["ok"]))

	var load_10_20 := PackLoader.new().load_packs("0.1.0", base_compiled.base_definitions, {}, PackedStringArray([herb10_dir, herb20_dir]), manifest.open_override_targets)
	assert_true(load_10_20.ok)
	assert_eq(load_10_20.registry.get_entry_owner("items", "base:herb"), "pack_herb20")
	assert_eq(int((load_10_20.registry.get_entry("items", "base:herb")["battle_effects"] as Dictionary)["heal_hp"]), 20)
	assert_true(bool(PackRoomRuntime.new().setup_player_rooms(load_10_20.registry, exploration, manifest, exp_set, catalog)["ok"]))

	var load_20_10 := PackLoader.new().load_packs("0.1.0", base_compiled.base_definitions, {}, PackedStringArray([herb20_dir, herb10_dir]), manifest.open_override_targets)
	assert_true(load_20_10.ok)
	assert_eq(load_20_10.registry.get_entry_owner("items", "base:herb"), "pack_herb10")
	assert_eq(int((load_20_10.registry.get_entry("items", "base:herb")["battle_effects"] as Dictionary)["heal_hp"]), 10)
	assert_true(bool(PackRoomRuntime.new().setup_player_rooms(load_20_10.registry, exploration, manifest, exp_set, catalog)["ok"]))

	# 授权覆写 dialogues/base:elder 但内容引用不存在物品 -> 最终生效内容复验拦截
	var bad_ov_proj := PackProjectResource.new()
	bad_ov_proj.pack_id = "pack_bad_ov"
	bad_ov_proj.kind = "datapack"
	bad_ov_proj.version = "1.0.0"
	bad_ov_proj.declared_overrides = PackedStringArray(["dialogues/base:elder"])
	var bad_ov_b := ContentBundleResource.new()
	bad_ov_b.dialogues.append(_make_action_dialogue("base:elder", _make_item_action(ActionCallResource.Kind.ADD_ITEM, "pack_bad_ov:missing_gift", 1)))
	bad_ov_proj.content_bundle = bad_ov_b
	var bad_ov_dir := work_dir.path_join("pack_bad_ov")
	assert_true(bool(PackExporter.export_pack_to_directory(bad_ov_proj, bad_ov_dir)["ok"]))
	var bad_ov_load := PackLoader.new().load_packs("0.1.0", base_compiled.base_definitions, {}, PackedStringArray([bad_ov_dir]), manifest.open_override_targets)
	assert_true(bad_ov_load.ok)
	var pr_bad_ov := PackRoomRuntime.new().setup_player_rooms(bad_ov_load.registry, exploration, manifest, exp_set, catalog)
	assert_false(bool(pr_bad_ov["ok"]))
	assert_true(_has_diag_code(pr_bad_ov["diagnostics"] as Array, "UNRESOLVED_ITEM_REFERENCE"))


func test_acceptance4_quest_event_ownership_standard_events_and_override_owner() -> void:
	var work_dir := _make_temp_dir("b2a_acc4")
	var base_compiled := _make_base_bundle().compile(null, false)
	assert_true(base_compiled.ok)

	var exp_set := ImplementationSet.new(TopDownExplorationMode.new())
	var host := EngineHost.new()
	_stage.add_child(host)
	assert_error_code(host.start([exp_set]), OK)
	var catalog := ActionCatalog.new()
	assert_error_code(catalog.register_builtin_actions(), OK)
	var exploration := _make_bound_exploration(exp_set, &"")
	assert_error_code(exploration.register_map("base:village", _make_first_party_room_scene()), OK)

	# 1. 保留标准前缀在交互点 quest_event_id 上即使不传快照也必须直接拒绝
	for reserved_ev in [
		"dialogue_ended:base:elder",
		"encounter_victory:base:slime",
		"encounter_spared:base:slime",
		"encounter_resolved:base:slime",
	]:
		var res_scene := _make_room_with_interactable("base:village", "default", "pack_a:sign", "", reserved_ev, {})
		var ext := PackExporter.extract_room_from_scene(res_scene, {"id": "pack_a:r", "owner_pack_id": "pack_a"})
		assert_false(bool(ext["ok"]), "保留标准事件 %s 禁止由普通交互点派发" % reserved_ev)
		assert_true(_has_diag_code(ext["diagnostics"] as Array, "RESERVED_QUEST_EVENT"))

	# open_quest_events 同样禁止开放保留前缀
	var bad_manifest := PackCapabilityManifest.new()
	bad_manifest.open_quest_events = PackedStringArray(["dialogue_ended:base:elder"])
	assert_true(_has_diag_code(bad_manifest.validate_against_runtime(exp_set, catalog), "INVALID_OPEN_QUEST_EVENT"))

	# 2. 双独立包使用各自命名空间的同名本地事件（pack_a:bell vs pack_b:bell）+ 监听合法标准事件与作者开放共享事件
	var manifest := PackCapabilityManifest.new()
	manifest.open_quest_events = PackedStringArray(["base:shared_bell"])
	manifest.open_override_targets = PackedStringArray(["rooms/base:village"])

	var pa_dir := work_dir.path_join("pack_a")
	var pa_proj := PackProjectResource.new()
	pa_proj.pack_id = "pack_a"
	pa_proj.kind = "datapack"
	pa_proj.version = "1.0.0"
	pa_proj.room_entries.append({
		"id": "pack_a:hall",
		"scene": _make_room_with_interactable("base:village", "default", "pack_a:bell_obj", "", "pack_a:bell", {}),
	})
	var pa_b := ContentBundleResource.new()
	pa_b.encounters.append(_make_simple_encounter("pack_a:foe", "", "", ""))
	pa_b.quests.append(_make_multi_event_quest("pack_a:q", [
		"pack_a:bell",
		"base:shared_bell",
		"dialogue_ended:base:elder",
		"encounter_victory:pack_a:foe",
		"encounter_spared:pack_a:foe",
		"encounter_resolved:pack_a:foe",
	]))
	pa_proj.content_bundle = pa_b
	assert_true(bool(PackExporter.export_pack_to_directory(pa_proj, pa_dir)["ok"]))

	var pb_dir := work_dir.path_join("pack_b")
	var pb_proj := PackProjectResource.new()
	pb_proj.pack_id = "pack_b"
	pb_proj.kind = "datapack"
	pb_proj.version = "1.0.0"
	pb_proj.room_entries.append({
		"id": "pack_b:hall",
		"scene": _make_room_with_interactable("base:village", "default", "pack_b:bell_obj", "", "pack_b:bell", {}),
	})
	var pb_b := ContentBundleResource.new()
	pb_b.quests.append(_make_multi_event_quest("pack_b:q", ["pack_b:bell", "base:shared_bell"]))
	pb_proj.content_bundle = pb_b
	assert_true(bool(PackExporter.export_pack_to_directory(pb_proj, pb_dir)["ok"]))

	var load_ab := PackLoader.new().load_packs("0.1.0", base_compiled.base_definitions, {}, PackedStringArray([pa_dir, pb_dir]))
	assert_true(load_ab.ok)
	var default_battle := _make_bound_battle(null, null, null, &"", &"", &"")
	var pr_ab := PackRoomRuntime.new().setup_player_rooms(load_ab.registry, exploration, manifest, exp_set, catalog, null, null, null, {}, default_battle)
	assert_true(bool(pr_ab["ok"]), "双包独立事件 + 共享事件 + 合法标准事件应全部通过：%s" % str(pr_ab["diagnostics"]))

	# 验证 L1 QuestRunner 中双包事件互不干扰
	var world := WorldState.new()
	var qr := QuestRunner.new(world, catalog)
	assert_error_code(qr.load_from_registry(load_ab.registry), OK)
	assert_true(bool(qr.dispatch_event("pack_a:bell")["ok"]))
	assert_eq(qr.get_stage("pack_a:q"), "s1")
	assert_eq(qr.get_stage("pack_b:q"), "s0", "pack_a:bell 绝不能意外推进 pack_b 任务")
	assert_true(bool(qr.dispatch_event("pack_b:bell")["ok"]))
	assert_eq(qr.get_stage("pack_b:q"), "s1")

	# 3. 监听不存在对话的标准事件 -> 运行期报错 UNRESOLVED_QUEST_EVENT_TARGET
	var bad_std_proj := PackProjectResource.new()
	bad_std_proj.pack_id = "pack_bad_std"
	bad_std_proj.kind = "datapack"
	bad_std_proj.version = "1.0.0"
	var bad_std_b := ContentBundleResource.new()
	bad_std_b.quests.append(_make_multi_event_quest("pack_bad_std:q", ["dialogue_ended:pack_bad_std:no_such_dlg"]))
	bad_std_proj.content_bundle = bad_std_b
	var bad_std_dir := work_dir.path_join("pack_bad_std")
	assert_true(bool(PackExporter.export_pack_to_directory(bad_std_proj, bad_std_dir)["ok"]))
	var bad_std_load := PackLoader.new().load_packs("0.1.0", base_compiled.base_definitions, {}, PackedStringArray([bad_std_dir]))
	assert_true(bad_std_load.ok)
	var pr_bad_std := PackRoomRuntime.new().setup_player_rooms(bad_std_load.registry, exploration, manifest, exp_set, catalog)
	assert_false(bool(pr_bad_std["ok"]))
	assert_true(_has_diag_code(pr_bad_std["diagnostics"] as Array, "UNRESOLVED_QUEST_EVENT_TARGET"))

	# 4. 授权覆写 rooms/base:village 时，归属必须按最终 owner="pack_ov" 裁决（而非 "base:" 前缀）
	var ov_bad_proj := PackProjectResource.new()
	ov_bad_proj.pack_id = "pack_ov"
	ov_bad_proj.kind = "datapack"
	ov_bad_proj.version = "1.0.0"
	ov_bad_proj.declared_overrides = PackedStringArray(["rooms/base:village"])
	ov_bad_proj.room_entries.append({
		"id": "base:village",
		"scene": _make_room_with_interactable("base:village", "default", "pack_ov:lever", "", "base:unopened_story_ev", {}),
	})
	var ov_bad_dir := work_dir.path_join("pack_ov_bad")
	# 无快照离线导出仅警告，启动期必须以最终 owner="pack_ov" 严拒 base:unopened_story_ev
	assert_true(bool(PackExporter.export_pack_to_directory(ov_bad_proj, ov_bad_dir)["ok"]))
	var ov_bad_load := PackLoader.new().load_packs("0.1.0", base_compiled.base_definitions, {}, PackedStringArray([ov_bad_dir]), manifest.open_override_targets)
	assert_true(ov_bad_load.ok)
	assert_eq(ov_bad_load.registry.get_entry_owner("rooms", "base:village"), "pack_ov")
	var pr_ov_bad := PackRoomRuntime.new().setup_player_rooms(ov_bad_load.registry, exploration, manifest, exp_set, catalog)
	assert_false(bool(pr_ov_bad["ok"]), "授权覆写 base:village 的玩家包不能冒用 base: 未开放事件")
	assert_true(_has_diag_code(pr_ov_bad["diagnostics"] as Array, "UNAUTHORIZED_QUEST_EVENT"))

	# 改用 pack_ov:village_chime 后通过
	var ov_ok_proj := PackProjectResource.new()
	ov_ok_proj.pack_id = "pack_ov"
	ov_ok_proj.kind = "datapack"
	ov_ok_proj.version = "1.0.0"
	ov_ok_proj.declared_overrides = PackedStringArray(["rooms/base:village"])
	ov_ok_proj.room_entries.append({
		"id": "base:village",
		"scene": _make_room_with_interactable("base:village", "default", "pack_ov:lever", "", "pack_ov:village_chime", {}),
	})
	var ov_ok_dir := work_dir.path_join("pack_ov_ok")
	assert_true(bool(PackExporter.export_pack_to_directory(ov_ok_proj, ov_ok_dir)["ok"]))
	var ov_ok_load := PackLoader.new().load_packs("0.1.0", base_compiled.base_definitions, {}, PackedStringArray([ov_ok_dir]), manifest.open_override_targets)
	assert_true(ov_ok_load.ok)
	var pr_ov_ok := PackRoomRuntime.new().setup_player_rooms(ov_ok_load.registry, exploration, manifest, exp_set, catalog)
	assert_true(bool(pr_ov_ok["ok"]), "授权覆写房间使用最终 owner 命名空间事件应通过：%s" % str(pr_ov_ok["diagnostics"]))


func test_acceptance5_unified_write_scope_and_encounter_economy_bounds() -> void:
	var work_dir := _make_temp_dir("b2a_acc5")
	var base_compiled := _make_base_bundle().compile(null, false)
	assert_true(base_compiled.ok)

	var exp_set := ImplementationSet.new(TopDownExplorationMode.new())
	var host := EngineHost.new()
	_stage.add_child(host)
	assert_error_code(host.start([exp_set]), OK)
	var catalog := ActionCatalog.new()
	assert_error_code(catalog.register_builtin_actions(), OK)
	var exploration := _make_bound_exploration(exp_set, &"")
	assert_error_code(exploration.register_map("base:village", _make_first_party_room_scene()), OK)

	# 1. 同一未开放共享物品 base:herb 在四条路径（对话、任务、遭遇 reward_actions、交互拾取）均被一致拒绝
	var closed_manifest := PackCapabilityManifest.new()
	var open_manifest := PackCapabilityManifest.new()
	open_manifest.open_writable_items = PackedStringArray(["base:herb"])
	open_manifest.open_writable_flags = PackedStringArray(["base:shared_flag"])
	open_manifest.open_writable_room_keys = PackedStringArray(["base:shared_key"])

	var default_battle := _make_bound_battle(null, null, null, &"", &"", &"")
	var carriers := ["dialogue", "quest", "encounter_reward", "pickup"]
	for carrier in carriers:
		var proj := PackProjectResource.new()
		proj.pack_id = "pack_w"
		proj.kind = "datapack"
		proj.version = "1.0.0"
		var b := ContentBundleResource.new()
		match carrier:
			"dialogue":
				b.dialogues.append(_make_action_dialogue("pack_w:d", _make_item_action(ActionCallResource.Kind.ADD_ITEM, "base:herb", 1)))
			"quest":
				var q := _make_multi_event_quest("pack_w:q", ["pack_w:ev"])
				q.rules[0].actions = [_make_item_action(ActionCallResource.Kind.ADD_ITEM, "base:herb", 1)]
				b.quests.append(q)
			"encounter_reward":
				var enc := _make_simple_encounter("pack_w:e", "", "", "")
				enc.reward_actions = [_make_item_action(ActionCallResource.Kind.ADD_ITEM, "base:herb", 1)]
				b.encounters.append(enc)
			"pickup":
				proj.room_entries.append({
					"id": "pack_w:r",
					"scene": _make_room_with_interactable("base:village", "default", "pack_w:chest", "", "", {
						"pickup_item_id": "base:herb",
						"pickup_count": 1,
						"pickup_flag": "base:shared_flag",
					}),
				})
		proj.content_bundle = b
		var cdir := work_dir.path_join("carrier_" + carrier)
		assert_true(bool(PackExporter.export_pack_to_directory(proj, cdir)["ok"]))
		var cload := PackLoader.new().load_packs("0.1.0", base_compiled.base_definitions, {}, PackedStringArray([cdir]))
		assert_true(cload.ok)

		var denied := PackRoomRuntime.new().setup_player_rooms(cload.registry, exploration, closed_manifest, exp_set, catalog, null, null, null, {}, default_battle)
		assert_false(bool(denied["ok"]), "载体 %s 写未开放共享物品必须被拒" % carrier)
		assert_true(_has_diag_code(denied["diagnostics"] as Array, "UNAUTHORIZED_ITEM_WRITE"))

		var allowed := PackRoomRuntime.new().setup_player_rooms(cload.registry, exploration, open_manifest, exp_set, catalog, null, null, null, {}, default_battle)
		assert_true(bool(allowed["ok"]), "作者开放后载体 %s 必须一致通过：%s" % [carrier, str(allowed["diagnostics"])])

	# 2. 遭遇普通经验/金币奖励（BattleSettlementPolicy 路径）无须把 currency:gold 加入 open_writable_items，受 max_player_encounter_* 管控
	var econ_proj := PackProjectResource.new()
	econ_proj.pack_id = "pack_econ"
	econ_proj.kind = "datapack"
	econ_proj.version = "1.0.0"
	var econ_b := ContentBundleResource.new()
	var econ_enc := _make_simple_encounter("pack_econ:boar", "", "", "", 35, 25)
	econ_b.encounters.append(econ_enc)
	econ_proj.content_bundle = econ_b
	var econ_dir := work_dir.path_join("pack_econ")
	assert_true(bool(PackExporter.export_pack_to_directory(econ_proj, econ_dir)["ok"]))
	var econ_load := PackLoader.new().load_packs("0.1.0", base_compiled.base_definitions, {}, PackedStringArray([econ_dir]))
	assert_true(econ_load.ok)

	# 默认上限 10000 下直接通过，不要求开放 currency:gold
	var pr_econ_ok := PackRoomRuntime.new().setup_player_rooms(econ_load.registry, exploration, closed_manifest, exp_set, catalog, null, null, null, {}, default_battle)
	assert_true(bool(pr_econ_ok["ok"]), "默认经济上限内正常经验与金币奖励必须通过：%s" % str(pr_econ_ok["diagnostics"]))

	# 作者收紧金币上限为 10 -> 拦截 ENCOUNTER_REWARD_LIMIT_EXCEEDED
	var tight_manifest := PackCapabilityManifest.new()
	tight_manifest.max_player_encounter_gold = 10
	var pr_econ_tight := PackRoomRuntime.new().setup_player_rooms(econ_load.registry, exploration, tight_manifest, exp_set, catalog, null, null, null, {}, default_battle)
	assert_false(bool(pr_econ_tight["ok"]))
	assert_true(_has_diag_code(pr_econ_tight["diagnostics"] as Array, "ENCOUNTER_REWARD_LIMIT_EXCEEDED"))

	# 3. 未传入 ActionCatalog 时若玩家内容含动作必须 Fail-Closed 报 MISSING_ACTION_CATALOG
	var act_proj := PackProjectResource.new()
	act_proj.pack_id = "pack_act"
	act_proj.kind = "datapack"
	act_proj.version = "1.0.0"
	var act_b := ContentBundleResource.new()
	act_b.dialogues.append(_make_action_dialogue("pack_act:d", _make_flag_action("pack_act:seen", true)))
	act_proj.content_bundle = act_b
	var act_dir := work_dir.path_join("pack_act")
	assert_true(bool(PackExporter.export_pack_to_directory(act_proj, act_dir)["ok"]))
	var act_load := PackLoader.new().load_packs("0.1.0", base_compiled.base_definitions, {}, PackedStringArray([act_dir]))
	assert_true(act_load.ok)
	var pr_no_cat := PackRoomRuntime.new().setup_player_rooms(act_load.registry, exploration, closed_manifest, exp_set, null)
	assert_false(bool(pr_no_cat["ok"]))
	assert_true(_has_diag_code(pr_no_cat["diagnostics"] as Array, "MISSING_ACTION_CATALOG"))

	# 4. 互斥主行为诊断（pickup_item_id + dialogue_id 拦截；pickup_item_id + quest_event_id 允许）
	var conflict_scene := _make_room_with_interactable("base:village", "default", "pack_w:bad_chest", "base:elder", "", {
		"pickup_item_id": "pack_w:gem",
	})
	var ext_conf := PackExporter.extract_room_from_scene(conflict_scene, {"id": "pack_w:r_conf", "owner_pack_id": "pack_w"})
	assert_false(bool(ext_conf["ok"]))
	assert_true(_has_diag_code(ext_conf["diagnostics"] as Array, "CONFLICTING_INTERACTABLE_BEHAVIORS"))

	var ok_pickup_ev_scene := _make_room_with_interactable("base:village", "default", "pack_w:good_chest", "", "pack_w:opened_chest", {
		"pickup_item_id": "pack_w:gem",
		"pickup_count": 1,
		"pickup_text": "获得了宝石！",
		"already_taken_text": "宝箱已空。",
	})
	var ext_ok_pe := PackExporter.extract_room_from_scene(ok_pickup_ev_scene, {"id": "pack_w:r_ok", "owner_pack_id": "pack_w"})
	assert_true(bool(ext_ok_pe["ok"]), "拾取 + 本包 quest_event_id 组合必须合法：%s" % str(ext_ok_pe["diagnostics"]))


func test_acceptance6_encounter_zone_and_independent_conditional_portals_roundtrip() -> void:
	var work_dir := _make_temp_dir("b2a_acc6")
	var base_compiled := _make_base_bundle().compile(null, false)
	assert_true(base_compiled.ok)

	# 构造包含：两扇指向相同目标地图+入口但条件不同的门、一扇普通无条件门、两个遭遇区域（启用/禁用）的房间
	var root := RoomSettings.new()
	root.name = "ConditionalDoorsRoom"
	var entries := Node2D.new()
	entries.name = "Entries"
	var sp := Marker2D.new()
	sp.name = "default"
	sp.position = Vector2(64.0, 64.0)
	entries.add_child(sp)
	root.add_child(entries)

	var portals := Node2D.new()
	portals.name = "Portals"

	# 门 1（WestGate）：ConditionResource（需 pack_doors:silver_key >= 1），目标 base:village / default
	var west := _make_portal_node("WestGate", Vector2(24.0, 64.0), Vector2(20.0, 32.0), "base:village", "default", true)
	west.set_meta("condition", _make_cond_item("pack_doors:silver_key", 1))
	west.set_meta("locked_text", "西门紧锁，需要银钥匙。")
	portals.add_child(west)

	# 门 2（EastGate）：纯 JSON 字典条件（需任务 pack_doors:gate_q 到达 opened），相同目标 base:village / default
	var east := _make_portal_node("EastGate", Vector2(180.0, 64.0), Vector2(20.0, 32.0), "base:village", "default", true)
	east.set_meta("condition", {"type": "quest_stage_is", "quest": "pack_doors:gate_q", "stage": "opened"})
	east.set_meta("locked_text", "东门需完成守卫委托。")
	portals.add_child(east)

	# 门 3（NormalExit）：无条件普通门
	var normal_door := _make_portal_node("NormalExit", Vector2(100.0, 140.0), Vector2(32.0, 16.0), "base:village", "default", true)
	portals.add_child(normal_door)
	root.add_child(portals)

	# 遭遇区域 1（启用，ONCE_PER_INSTANCE，具名 duel 模式，含 clear_flag 与 ConditionResource）
	var ez_active := EncounterZone2D.new()
	ez_active.name = "AmbushZone"
	ez_active.position = Vector2(120.0, 80.0)
	ez_active.encounter_id = "pack_doors:ambush"
	ez_active.battle_mode_id = &"duel"
	ez_active.trigger_policy = EncounterZone2D.TriggerPolicy.ONCE_PER_INSTANCE
	ez_active.metadata = {"zone_tag": "bridge"}
	ez_active.set_meta("clear_flag", "pack_doors:ambush_cleared")
	ez_active.set_meta("condition", _make_cond_flag("pack_doors:bridge_armed"))
	var ez_col := CollisionShape2D.new()
	var ez_rect := RectangleShape2D.new()
	ez_rect.size = Vector2(48.0, 24.0)
	ez_col.shape = ez_rect
	ez_active.add_child(ez_col)
	root.add_child(ez_active)

	# 遭遇区域 2（禁用 CollisionShape2D.disabled = true，重建后必须保持禁用）
	var ez_disabled := EncounterZone2D.new()
	ez_disabled.name = "DormantZone"
	ez_disabled.position = Vector2(160.0, 120.0)
	ez_disabled.encounter_id = "pack_doors:ambush"
	ez_disabled.enabled = true
	var ez_dcol := CollisionShape2D.new()
	ez_dcol.disabled = true
	var ez_drect := RectangleShape2D.new()
	ez_drect.size = Vector2(24.0, 24.0)
	ez_dcol.shape = ez_drect
	ez_disabled.add_child(ez_dcol)
	root.add_child(ez_disabled)

	_set_owner_recursive(root, root)
	var room_scene := PackedScene.new()
	room_scene.pack(root)
	root.free()

	# 打包成 ZIP（同时导出 5B 物品、任务与遭遇）
	var proj := PackProjectResource.new()
	proj.pack_id = "pack_doors"
	proj.kind = "datapack"
	proj.version = "1.0.0"
	var bundle := ContentBundleResource.new()
	bundle.items.append(_make_item("pack_doors:silver_key", "银钥匙", false, 0))
	var gq := QuestResource.new()
	gq.id = "pack_doors:gate_q"
	gq.initial_stage = "closed"
	gq.stages = PackedStringArray(["closed", "opened"])
	var gqr := QuestRuleResource.new()
	gqr.rule_id = "open_east"
	gqr.from_stage = "closed"
	gqr.event_id = "pack_doors:guard_ok"
	gqr.to_stage = "opened"
	gq.rules.append(gqr)
	bundle.quests.append(gq)
	bundle.encounters.append(_make_simple_encounter("pack_doors:ambush", "duel", "", ""))
	proj.content_bundle = bundle
	proj.room_entries.append({"id": "pack_doors:chamber", "scene": room_scene, "display_name": "双门大厅"})

	var zip_path := work_dir.path_join("pack_doors.zip")
	var exp_zip := PackExporter.export_pack_to_zip(proj, zip_path)
	assert_true(bool(exp_zip["ok"]), "含双条件门与遭遇区域的 ZIP 导出必须成功：%s" % str(exp_zip["diagnostics"]))

	var exp_set := ImplementationSet.new(TopDownExplorationMode.new())
	var bat_set := ImplementationSet.new(BulletTurnBattleSession.new())
	assert_error_code(bat_set.add(&"duel", MinimalDuelBattleSession.new()), OK)
	var host := EngineHost.new()
	_stage.add_child(host)
	assert_error_code(host.start([exp_set, bat_set]), OK)
	var catalog := ActionCatalog.new()
	assert_error_code(catalog.register_builtin_actions(), OK)

	var manifest := PackCapabilityManifest.new()
	manifest.allowed_battle_modes = PackedStringArray(["", "duel"])
	var load_zip := PackLoader.new().load_packs("0.1.0", base_compiled.base_definitions, {}, PackedStringArray([zip_path]))
	assert_true(load_zip.ok)

	var exploration := _make_bound_exploration(exp_set, &"")
	var battle := _make_bound_battle(bat_set, null, null, &"", &"", &"")
	assert_error_code(exploration.register_map("base:village", _make_first_party_room_scene()), OK)
	var pr := PackRoomRuntime.new().setup_player_rooms(load_zip.registry, exploration, manifest, exp_set, catalog, bat_set, null, null, {}, battle)
	assert_true(bool(pr["ok"]), "ZIP 加载与权威核验必须通过：%s" % str(pr["diagnostics"]))

	# 实例化重建后的房间，核实普通门、两扇独立 Fail-Closed 条件门及两个遭遇区域
	var rebuilt_res := DataRoomBuilder.build_room_scene(load_zip.registry.get_entry("rooms", "pack_doors:chamber"), load_zip.registry)
	assert_true(bool(rebuilt_res["ok"]))
	var inst := (rebuilt_res["scene"] as PackedScene).instantiate() as Node2D
	_stage.add_child(inst)

	var normal_node := inst.get_node_or_null("Portals/NormalExit")
	assert_true(normal_node is MapPortal2D, "无条件普通门必须继续重建为 MapPortal2D")
	assert_true((normal_node as MapPortal2D).enabled)

	var west_node := inst.get_node_or_null("Portals/WestGate")
	var east_node := inst.get_node_or_null("Portals/EastGate")
	assert_true(west_node is Area2D and not (west_node is MapPortal2D), "条件门必须重建为 Fail-Closed 原生 Area2D 防止 bind_room_triggers 绕过门锁")
	assert_true(east_node is Area2D and not (east_node is MapPortal2D))
	assert_true(bool(west_node.get_meta(&"pack_conditional_portal", false)))
	assert_true(bool(east_node.get_meta(&"pack_conditional_portal", false)))
	assert_eq(String(west_node.get_meta(&"pack_portal_target_map_id")), "base:village")
	assert_eq(String(east_node.get_meta(&"pack_portal_target_map_id")), "base:village")
	assert_eq(String(west_node.get_meta(&"pack_portal_locked_text")), "西门紧锁，需要银钥匙。")
	assert_eq(String(east_node.get_meta(&"pack_portal_locked_text")), "东门需完成守卫委托。")

	# 验证两扇同目标门各自独立按 L1 ConditionEvaluator 与最新世界/任务状态求值
	var world := WorldState.new()
	var qr := QuestRunner.new(world, catalog)
	assert_error_code(qr.load_from_registry(load_zip.registry), OK)
	var west_cond := west_node.get_meta(&"pack_portal_condition") as Dictionary
	var east_cond := east_node.get_meta(&"pack_portal_condition") as Dictionary
	assert_false(ConditionEvaluator.evaluate(west_cond, world, qr.get_stages_snapshot()))
	assert_false(ConditionEvaluator.evaluate(east_cond, world, qr.get_stages_snapshot()))

	assert_error_code(world.add_item("pack_doors:silver_key", 1), OK)
	assert_true(ConditionEvaluator.evaluate(west_cond, world, qr.get_stages_snapshot()), "持有银钥匙后西门应解锁")
	assert_false(ConditionEvaluator.evaluate(east_cond, world, qr.get_stages_snapshot()), "东门条件独立，此时仍保持锁定")

	assert_true(bool(qr.dispatch_event("pack_doors:guard_ok")["ok"]))
	assert_true(ConditionEvaluator.evaluate(east_cond, world, qr.get_stages_snapshot()), "任务推进至 opened 后东门独立解锁")

	# 验证 EncounterZone2D 重建结果与禁用语义保留
	var ez1 := inst.get_node_or_null("EncounterZones/AmbushZone") as EncounterZone2D
	assert_true(ez1 != null)
	assert_eq(ez1.encounter_id, "pack_doors:ambush")
	assert_eq(ez1.battle_mode_id, &"duel")
	assert_eq(ez1.trigger_policy, EncounterZone2D.TriggerPolicy.ONCE_PER_INSTANCE)
	assert_true(ez1.enabled)
	assert_false((ez1.get_node("CollisionShape2D") as CollisionShape2D).disabled)
	assert_eq(String(ez1.metadata.get("zone_tag", "")), "bridge")
	assert_eq(String(ez1.get_meta(&"pack_clear_flag", "")), "pack_doors:ambush_cleared")
	assert_eq(String((ez1.get_meta(&"pack_condition", {}) as Dictionary).get("flag", "")), "pack_doors:bridge_armed")

	var ez2 := inst.get_node_or_null("EncounterZones/DormantZone") as EncounterZone2D
	assert_true(ez2 != null)
	assert_false(ez2.enabled, "源场景 CollisionShape2D.disabled=true 的遭遇区重建后必须保持禁用")
	assert_true((ez2.get_node("CollisionShape2D") as CollisionShape2D).disabled)

	# bind_room_triggers 仅绑定普通门与遭遇区（返回 OK），绝不向 Fail-Closed 条件门 Area2D 挂载绕行信号
	assert_error_code(AuthoringRuntimeHelper.bind_room_triggers(inst, exploration), OK)
	assert_true((west_node as Area2D).body_entered.get_connections().is_empty(), "条件门 WestGate 绝不能被 bind_room_triggers 绕过门锁")
	assert_true((east_node as Area2D).body_entered.get_connections().is_empty(), "条件门 EastGate 绝不能被 bind_room_triggers 绕过门锁")
	inst.queue_free()


func test_r1_audit_regressions_shadowed_payload_metadata_overflow_and_named_only_triggers() -> void:
	var work_dir := _make_temp_dir("b2a_r1_reg")
	var base_compiled := _make_base_bundle().compile(null, false)
	assert_true(base_compiled.ok)

	# 补充一条使用 PackedStringArray 声明 stages 的第一方任务，验证跨类别条件校验兼容 L1 契约
	var base_defs := base_compiled.get_base_definitions_copy()
	(base_defs["quests"] as Dictionary)["base:psa_quest"] = {
		"id": "base:psa_quest",
		"initial_stage": "init",
		"stages": PackedStringArray(["init", "cleared"]),
		"rules": [],
	}

	var exp_set := ImplementationSet.new(TopDownExplorationMode.new())
	var bat_set := ImplementationSet.new(BulletTurnBattleSession.new())
	assert_error_code(bat_set.add(&"duel", MinimalDuelBattleSession.new()), OK)
	var host := EngineHost.new()
	_stage.add_child(host)
	assert_error_code(host.start([exp_set, bat_set]), OK)
	var catalog := ActionCatalog.new()
	assert_error_code(catalog.register_builtin_actions(), OK)
	var exploration := _make_bound_exploration(exp_set, &"")
	assert_error_code(exploration.register_map("base:village", _make_first_party_room_scene()), OK)

	# [B-1] InteractableMarker2D.extra_payload 夹带顶层受控键（quest_event_id / dialogue_id / dialogue_cue / display_name）必须在导出期与运行期一律拒收
	for shadowed_key in ["quest_event_id", "dialogue_id", "dialogue_cue", "display_name"]:
		var bad_ep := {}
		bad_ep[shadowed_key] = "encounter_victory:base:boss" if shadowed_key == "quest_event_id" else "base:elder"
		var bad_scene := _make_room_with_interactable("base:village", "default", "pack_b1:obj", "", "", bad_ep)
		var ext_b1 := PackExporter.extract_room_from_scene(bad_scene, {"id": "pack_b1:r", "owner_pack_id": "pack_b1"})
		assert_false(bool(ext_b1["ok"]), "extra_payload 覆盖顶层键 %s 必须被拒绝" % shadowed_key)
		assert_true(_has_diag_code(ext_b1["diagnostics"] as Array, "SHADOWED_INTERACTABLE_FIELD"))

	# [B-2] EncounterZone2D.metadata 与 node meta 冲突、非字符串 clear_flag、保留键与手工 JSON 偷渡均须拦截，且 metadata 中的合法 clear_flag 自动提升至规范字段并从 metadata 剥离
	var b2_root := RoomSettings.new()
	var b2_entries := Node2D.new()
	b2_entries.name = "Entries"
	var b2_sp := Marker2D.new()
	b2_sp.name = "default"
	b2_entries.add_child(b2_sp)
	b2_root.add_child(b2_entries)
	var b2_ez := EncounterZone2D.new()
	b2_ez.name = "ConflictZone"
	b2_ez.encounter_id = "pack_b2:foe"
	b2_ez.set_meta("clear_flag", "pack_b2:ok")
	b2_ez.metadata = {"clear_flag": "base:boss_cleared"}
	var b2_col := CollisionShape2D.new()
	var b2_rect := RectangleShape2D.new()
	b2_rect.size = Vector2(24.0, 24.0)
	b2_col.shape = b2_rect
	b2_ez.add_child(b2_col)
	b2_root.add_child(b2_ez)
	var ext_b2_conflict := PackExporter.extract_room_from_scene(b2_root, {"id": "pack_b2:r", "owner_pack_id": "pack_b2"})
	assert_false(bool(ext_b2_conflict["ok"]))
	assert_true(_has_diag_code(ext_b2_conflict["diagnostics"] as Array, "DUPLICATE_ENCOUNTER_ZONE_FLAG"))

	# 仅通过 metadata 传合法 clear_flag -> 导出提升至顶层且从 metadata 剥离，重建后不在 zone.metadata 残留
	b2_ez.remove_meta("clear_flag")
	b2_ez.metadata = {"clear_flag": "pack_b2:lifted_flag", "tag": "ok"}
	var ext_b2_lifted := PackExporter.extract_room_from_scene(b2_root, {"id": "pack_b2:r", "owner_pack_id": "pack_b2"})
	assert_true(bool(ext_b2_lifted["ok"]), "metadata 中单处合法 clear_flag 应被规范提升：%s" % str(ext_b2_lifted["diagnostics"]))
	var lifted_z := ((ext_b2_lifted["room"] as Dictionary)["encounter_zones"] as Array)[0] as Dictionary
	assert_eq(String(lifted_z.get("clear_flag", "")), "pack_b2:lifted_flag")
	assert_false((lifted_z.get("metadata", {}) as Dictionary).has("clear_flag"), "提升后的 clear_flag 不应继续残留于 metadata")
	b2_root.free()

	# 手工 JSON 向 encounter_zones[0].metadata 偷渡 clear_flag -> 运行期 DataRoomBuilder/PackRoomRuntime 拒收 RESERVED_ENCOUNTER_ZONE_METADATA_KEY
	var smuggled_room := (ext_b2_lifted["room"] as Dictionary).duplicate(true)
	(((smuggled_room["encounter_zones"] as Array)[0] as Dictionary)["metadata"] as Dictionary)["clear_flag"] = "base:boss_cleared"
	var smuggled_build := DataRoomBuilder.build_room_scene(smuggled_room)
	assert_false(bool(smuggled_build["ok"]))
	assert_true(_has_diag_code(smuggled_build["diagnostics"] as Array, "RESERVED_ENCOUNTER_ZONE_METADATA_KEY"))

	# [B-3] 1025 个敌人触发 int64 溢出攻击不得绕过 max_player_encounter_exp / max_player_encounter_gold（含上限为 0 的禁用配置）
	var ovf_dir := work_dir.path_join("pack_ovf")
	DirAccess.make_dir_recursive_absolute(ovf_dir.path_join("data/encounters"))
	var ovf_pack_json := FileAccess.open(ovf_dir.path_join("pack.json"), FileAccess.WRITE)
	ovf_pack_json.store_string(JSON.stringify({
		"schema_version": 1,
		"id": "pack_ovf",
		"kind": "datapack",
		"version": "1.0.0",
		"engine_compat": {"min": "0.1.0"},
	}))
	ovf_pack_json.close()
	var ovf_enemies: Array = []
	for i in range(1024):
		ovf_enemies.append({
			"id": "e_%d" % i,
			"display_name": "E",
			"max_hp": 1,
			"hp": 1,
			"atk": 1,
			"def": 0,
			"exp_reward": LocationRecord.MAX_SAFE_JSON_INT,
			"gold_reward": LocationRecord.MAX_SAFE_JSON_INT,
			"can_spare": true,
			"spare_threshold": 1,
			"pattern_id": "rain",
			"acts": [],
			"dialogue_lines": [],
		})
	ovf_enemies.append({
		"id": "e_final",
		"display_name": "E",
		"max_hp": 1,
		"hp": 1,
		"atk": 1,
		"def": 0,
		"exp_reward": 1025,
		"gold_reward": 1025,
		"can_spare": true,
		"spare_threshold": 1,
		"pattern_id": "rain",
		"acts": [],
		"dialogue_lines": [],
	})
	var ovf_enc_file := FileAccess.open(ovf_dir.path_join("data/encounters/boss.json"), FileAccess.WRITE)
	ovf_enc_file.store_string(JSON.stringify({
		"id": "pack_ovf:boss",
		"display_name": "溢出测试",
		"battle_mode_id": "",
		"damage_formula_id": "",
		"settlement_policy_id": "",
		"allow_flee": true,
		"enemies": ovf_enemies,
		"reward_actions": [],
		"bgm_id": "",
		"bgm_volume_db": 0.0,
		"metadata": {},
	}))
	ovf_enc_file.close()

	var battle := _make_bound_battle(bat_set, null, null, &"", &"", &"")
	var zero_cap_manifest := PackCapabilityManifest.new()
	zero_cap_manifest.max_player_encounter_exp = 0
	zero_cap_manifest.max_player_encounter_gold = 0
	var ovf_load := PackLoader.new().load_packs("0.1.0", base_defs, {}, PackedStringArray([ovf_dir]))
	assert_true(ovf_load.ok)
	var ovf_check := PackRoomRuntime.new().setup_player_rooms(ovf_load.registry, exploration, zero_cap_manifest, exp_set, catalog, bat_set, null, null, {}, battle)
	assert_false(bool(ovf_check["ok"]), "1025 敌人 int64 溢出攻击绝不能绕过 0 上限经济约束")
	assert_eq(_count_diag_code(ovf_check["diagnostics"] as Array, "ENCOUNTER_REWARD_LIMIT_EXCEEDED"), 2)

	# [B-4] allowed_battle_modes 仅开放具名 ["duel"]（不含 ""）时，触发器留空 battle_mode_id 沿用遭遇自身的 "duel" 必须正常通过（离线快照与运行期一致）
	# 同时顺便验证条件引用 PackedStringArray 任务阶段（base:psa_quest == "cleared"）不误拒
	var named_only_manifest := PackCapabilityManifest.new()
	named_only_manifest.allowed_battle_modes = PackedStringArray(["duel"])
	var named_only_snap := PackCapabilityManifest.from_creator_snapshot(named_only_manifest.export_creator_snapshot("0.1.0", catalog))
	assert_true(named_only_snap != null)

	var b4_root := RoomSettings.new()
	var b4_entries := Node2D.new()
	b4_entries.name = "Entries"
	var b4_sp := Marker2D.new()
	b4_sp.name = "default"
	b4_entries.add_child(b4_sp)
	b4_root.add_child(b4_entries)
	var b4_ez := EncounterZone2D.new()
	b4_ez.name = "DuelZone"
	b4_ez.encounter_id = "pack_b4:duel_foe"
	b4_ez.battle_mode_id = &""
	b4_ez.set_meta("condition", {"type": "quest_stage_is", "quest": "base:psa_quest", "stage": "cleared"})
	var b4_col := CollisionShape2D.new()
	var b4_rect := RectangleShape2D.new()
	b4_rect.size = Vector2(24.0, 24.0)
	b4_col.shape = b4_rect
	b4_ez.add_child(b4_col)
	b4_root.add_child(b4_ez)
	var b4_im := InteractableMarker2D.new()
	b4_im.name = "DuelNpc"
	b4_im.interactable_id = "pack_b4:npc"
	b4_im.extra_payload = {"encounter_id": "pack_b4:duel_foe"}
	b4_root.add_child(b4_im)
	_set_owner_recursive(b4_root, b4_root)
	var b4_scene := PackedScene.new()
	b4_scene.pack(b4_root)
	b4_root.free()

	var b4_proj := PackProjectResource.new()
	b4_proj.pack_id = "pack_b4"
	b4_proj.kind = "datapack"
	b4_proj.version = "1.0.0"
	var b4_bundle := ContentBundleResource.new()
	b4_bundle.encounters.append(_make_simple_encounter("pack_b4:duel_foe", "duel", "", ""))
	b4_proj.content_bundle = b4_bundle
	b4_proj.room_entries.append({"id": "pack_b4:arena", "scene": b4_scene})

	var b4_dir := work_dir.path_join("pack_b4")
	var b4_exp := PackExporter.export_pack_to_directory(b4_proj, b4_dir, named_only_snap)
	assert_true(bool(b4_exp["ok"]), "仅开放具名 duel 时触发器留空沿用 duel 遭遇应在离线快照导出通过：%s" % str(b4_exp["diagnostics"]))

	var b4_load := PackLoader.new().load_packs("0.1.0", base_defs, {}, PackedStringArray([b4_dir]))
	assert_true(b4_load.ok)
	var b4_rt := PackRoomRuntime.new().setup_player_rooms(b4_load.registry, exploration, named_only_manifest, exp_set, catalog, bat_set, null, null, {}, battle)
	assert_true(bool(b4_rt["ok"]), "仅开放具名 duel 时运行期沿用 duel 遭遇且条件引用 PackedStringArray 任务阶段应通过：%s" % str(b4_rt["diagnostics"]))


func test_external_p1_default_wiring_parity_and_real_runtime_enter_map() -> void:
	var work_dir := _make_temp_dir("b2a_ext_p1")
	var base_compiled := _make_base_bundle().compile(null, false)
	assert_true(base_compiled.ok)

	# 准备一个留空探索模式的纯玩家房间包（复现外部审查对照实验）
	var room_proj := PackProjectResource.new()
	room_proj.pack_id = "pack_p1"
	room_proj.kind = "datapack"
	room_proj.version = "1.0.0"
	room_proj.room_entries.append({
		"id": "pack_p1:room",
		"scene": _make_simple_room_scene("base:village", "default"),
		"exploration_mode_id": "",
	})
	var room_zip := work_dir.path_join("pack_p1.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(room_proj, room_zip)["ok"]))

	# 1. 引擎内置默认配置 + 最简一行 setup_from_runtime(rt, manifest) + 真实 enter_map -> 实际活动模式为默认俯视
	var rt_builtin := GameRuntime.new()
	_stage.add_child(rt_builtin)
	var cfg_builtin := RuntimeBootConfig.new()
	cfg_builtin.base_definitions = base_compiled.get_base_definitions_copy()
	cfg_builtin.pack_paths = PackedStringArray([room_zip])
	assert_error_code(rt_builtin.boot(cfg_builtin), OK)
	assert_eq(rt_builtin.exploration.get_default_mode_id(), &"")
	assert_eq(rt_builtin.battle.get_default_battle_mode_id(), &"")
	assert_eq(rt_builtin.battle.get_default_damage_formula_id(), &"")
	assert_eq(rt_builtin.battle.get_default_settlement_policy_id(), &"")
	assert_error_code(rt_builtin.exploration.register_map("base:village", _make_first_party_room_scene()), OK)
	var m_builtin := PackCapabilityManifest.new()
	var setup_builtin := PackRoomRuntime.new().setup_from_runtime(rt_builtin, m_builtin)
	assert_true(bool(setup_builtin["ok"]), "引擎内置默认配置下最简 setup_from_runtime 应直接通过：%s" % str(setup_builtin["diagnostics"]))
	assert_error_code(await rt_builtin.exploration.enter_map("pack_p1:room", "default"), OK)
	assert_eq(rt_builtin.exploration.get_active_mode_id(), &"")
	assert_true(rt_builtin.exploration.get_active_mode() is TopDownExplorationMode)
	rt_builtin.queue_free()

	# 2. 复现外部审查核心实验：GameRuntime 将具名 "side" 设为默认探索模式，但 manifest 未开放 "side"
	var exp_modes := ImplementationSet.new(TopDownExplorationMode.new())
	assert_error_code(exp_modes.add(&"side", SideScrollExplorationMode.new()), OK)
	var rt_named := GameRuntime.new()
	_stage.add_child(rt_named)
	var cfg_named := RuntimeBootConfig.new()
	cfg_named.base_definitions = base_compiled.get_base_definitions_copy()
	cfg_named.pack_paths = PackedStringArray([room_zip])
	cfg_named.exploration_mode_set = exp_modes
	cfg_named.default_exploration_mode_id = &"side"
	assert_error_code(rt_named.boot(cfg_named), OK)
	assert_eq(rt_named.exploration.get_default_mode_id(), &"side")
	assert_error_code(rt_named.exploration.register_map("base:village", _make_first_party_room_scene()), OK)

	var m_closed_side := PackCapabilityManifest.new() # 仅 allowed_exploration_modes = [""]
	# 2a. 完整一行 setup_from_runtime（含或省略 boot_config）-> 均报 CONFLICTING_DEFAULT_CAPABILITY
	var res_full := PackRoomRuntime.new().setup_from_runtime(rt_named, m_closed_side, cfg_named)
	assert_false(bool(res_full["ok"]))
	assert_true(_has_diag_code(res_full["diagnostics"] as Array, "CONFLICTING_DEFAULT_CAPABILITY"))
	assert_false(rt_named.exploration.has_map("pack_p1:room"))
	var res_no_cfg := PackRoomRuntime.new().setup_from_runtime(rt_named, m_closed_side)
	assert_false(bool(res_no_cfg["ok"]))
	assert_true(_has_diag_code(res_no_cfg["diagnostics"] as Array, "CONFLICTING_DEFAULT_CAPABILITY"))
	assert_false(rt_named.exploration.has_map("pack_p1:room"))

	# 2b. 沿用批 1 四参 setup_player_rooms（不传 runtime_defaults）-> 与完整接线得出完全一致的 CONFLICTING_DEFAULT_CAPABILITY
	var res_legacy4 := PackRoomRuntime.new().setup_player_rooms(
		rt_named.content_registry, rt_named.exploration, m_closed_side, exp_modes
	)
	assert_false(bool(res_legacy4["ok"]), "沿用批 1 四参接入也必须读取 Runner 真实默认模式并拒绝未开放的 side")
	assert_true(_has_diag_code(res_legacy4["diagnostics"] as Array, "CONFLICTING_DEFAULT_CAPABILITY"))
	assert_false(rt_named.exploration.has_map("pack_p1:room"))

	# 2c. 传入与 Runner 实际绑定值矛盾的过期 runtime_defaults（谎称 exploration_mode=""）-> MISMATCHED_RUNTIME_DEFAULT
	var res_mismatch := PackRoomRuntime.new().setup_player_rooms(
		rt_named.content_registry, rt_named.exploration, m_closed_side, exp_modes, rt_named.action_catalog, null, null, null, {"exploration_mode": ""}
	)
	assert_false(bool(res_mismatch["ok"]))
	assert_true(_has_diag_code(res_mismatch["diagnostics"] as Array, "MISMATCHED_RUNTIME_DEFAULT"))

	# 2d. 明确开放 "side" 后，批 1 四参与 setup_from_runtime 均通过，且实际进入玩家房间确实使用 SideScrollExplorationMode（side）
	var m_open_side := PackCapabilityManifest.new()
	m_open_side.allowed_exploration_modes = PackedStringArray(["", "side"])
	var res_open4 := PackRoomRuntime.new().setup_player_rooms(
		rt_named.content_registry, rt_named.exploration, m_open_side, exp_modes
	)
	assert_true(bool(res_open4["ok"]), "显式开放 side 后四参接入应通过：%s" % str(res_open4["diagnostics"]))
	var res_open_rt := PackRoomRuntime.new().setup_from_runtime(rt_named, m_open_side, cfg_named)
	assert_true(bool(res_open_rt["ok"]), "显式开放 side 后 setup_from_runtime 应通过：%s" % str(res_open_rt["diagnostics"]))
	assert_error_code(await rt_named.exploration.enter_map("pack_p1:room", "default"), OK)
	assert_eq(rt_named.exploration.get_active_mode_id(), &"side", "玩家房间留空 ID 实际进入后必须选中游戏默认 side")
	assert_true(rt_named.exploration.get_active_mode() is SideScrollExplorationMode)
	rt_named.queue_free()

	# 3. 战斗玩法、伤害公式与结算策略默认配置一致性与 MISSING_RUNTIME_DEFAULTS / MISMATCHED_RUNTIME_DEFAULT 防护
	var enc_proj := PackProjectResource.new()
	enc_proj.pack_id = "pack_p1c"
	enc_proj.kind = "datapack"
	enc_proj.version = "1.0.0"
	var eb := ContentBundleResource.new()
	eb.encounters.append(_make_simple_encounter("pack_p1c:slime", "", "", ""))
	enc_proj.content_bundle = eb
	var enc_dir := work_dir.path_join("pack_p1c")
	assert_true(bool(PackExporter.export_pack_to_directory(enc_proj, enc_dir)["ok"]))

	var bat_set := ImplementationSet.new(BulletTurnBattleSession.new())
	assert_error_code(bat_set.add(&"duel", MinimalDuelBattleSession.new()), OK)
	var dmg_set := ImplementationSet.new(DamageFormulaPolicy.new())
	assert_error_code(dmg_set.add(&"crit", DamageFormulaPolicy.new()), OK)
	var pol_set := ImplementationSet.new(BattleSettlementPolicy.new())
	assert_error_code(pol_set.add(&"strict", BattleSettlementPolicy.new("currency:gold")), OK)

	var rt_combat := GameRuntime.new()
	_stage.add_child(rt_combat)
	var cfg_combat := RuntimeBootConfig.new()
	cfg_combat.base_definitions = base_compiled.get_base_definitions_copy()
	cfg_combat.pack_paths = PackedStringArray([enc_dir])
	cfg_combat.battle_mode_set = bat_set
	cfg_combat.default_battle_mode_id = &"duel"
	cfg_combat.damage_formula_set = dmg_set
	cfg_combat.default_damage_formula_id = &"crit"
	cfg_combat.settlement_policy_set = pol_set
	cfg_combat.default_settlement_policy_id = &"strict"
	assert_error_code(rt_combat.boot(cfg_combat), OK)
	assert_eq(rt_combat.battle.get_default_battle_mode_id(), &"duel")
	assert_eq(rt_combat.battle.get_default_damage_formula_id(), &"crit")
	assert_eq(rt_combat.battle.get_default_settlement_policy_id(), &"strict")

	# 3a. 未开放三项具名战斗默认 -> setup_from_runtime 精确报 3 条 CONFLICTING_DEFAULT_CAPABILITY
	var c_closed := PackCapabilityManifest.new()
	var c_res_closed := PackRoomRuntime.new().setup_from_runtime(rt_combat, c_closed, cfg_combat)
	assert_false(bool(c_res_closed["ok"]))
	assert_eq(_count_diag_code(c_res_closed["diagnostics"] as Array, "CONFLICTING_DEFAULT_CAPABILITY"), 3)

	# 3b. 对含遭遇内容包调用 setup_player_rooms 时既不传 BattleRunner 也不传战斗默认键 -> Fail-Closed 报 MISSING_RUNTIME_DEFAULTS（绝不假定 ""）
	var c_res_missing := PackRoomRuntime.new().setup_player_rooms(
		rt_combat.content_registry, rt_combat.exploration, c_closed, null, rt_combat.action_catalog
	)
	assert_false(bool(c_res_missing["ok"]))
	assert_eq(_count_diag_code(c_res_missing["diagnostics"] as Array, "MISSING_RUNTIME_DEFAULTS"), 3)

	# 3c. 传入与 BattleRunner 绑定矛盾的 runtime_defaults -> MISMATCHED_RUNTIME_DEFAULT
	var c_res_mis := PackRoomRuntime.new().setup_player_rooms(
		rt_combat.content_registry, rt_combat.exploration, c_closed, null, rt_combat.action_catalog, bat_set, dmg_set, pol_set,
		{"battle_mode": "", "damage_formula": "", "settlement_policy": ""}, rt_combat.battle
	)
	assert_false(bool(c_res_mis["ok"]))
	assert_eq(_count_diag_code(c_res_mis["diagnostics"] as Array, "MISMATCHED_RUNTIME_DEFAULT"), 3)

	# 3d. 开放三项具名默认后 setup_from_runtime 顺利通过
	var c_open := PackCapabilityManifest.new()
	c_open.allowed_battle_modes = PackedStringArray(["", "duel"])
	c_open.allowed_damage_formulas = PackedStringArray(["", "crit"])
	c_open.allowed_settlement_policies = PackedStringArray(["", "strict"])
	var c_res_open := PackRoomRuntime.new().setup_from_runtime(rt_combat, c_open, cfg_combat)
	assert_true(bool(c_res_open["ok"]), "开放全部三项具名战斗默认后 setup_from_runtime 应通过：%s" % str(c_res_open["diagnostics"]))
	rt_combat.queue_free()


func test_external_p2_first_party_encounter_references_unified_three_combat_slots() -> void:
	var work_dir := _make_temp_dir("b2a_ext_p2")

	# 构建包含多组第一方遭遇（含具名战斗玩法、具名伤害公式、具名结算策略及第一方可信 reward_actions）的真实 Step 5B 内容束
	var base_b := _make_base_bundle()
	base_b.encounters.append(_make_simple_encounter("base:enc_secret_mode", "secret_mode", "", ""))
	base_b.encounters.append(_make_simple_encounter("base:enc_secret_formula", "", "secret_formula", ""))
	base_b.encounters.append(_make_simple_encounter("base:enc_secret_policy", "", "", "secret_policy"))
	var enc_open_all := _make_simple_encounter("base:enc_open_all", "duel", "crit", "strict", 50, 40)
	# 第一方遭遇自身的可信剧情动作写入 base: 旗标与 base: 物品，被玩家引用时不得当作玩家声明式写入误拒
	enc_open_all.reward_actions = [
		_make_flag_action("base:first_party_boss_flag", true),
		_make_item_action(ActionCallResource.Kind.ADD_ITEM, "base:herb", 1),
	]
	base_b.encounters.append(enc_open_all)
	var base_compiled := base_b.compile(null, false)
	assert_true(base_compiled.ok)

	# 依赖包 pack_dep 提供依赖遭遇；覆写包 pack_ov 授权覆写 base:enc_secret_formula 为开放公式 crit
	var dep_proj := PackProjectResource.new()
	dep_proj.pack_id = "pack_dep"
	dep_proj.kind = "datapack"
	dep_proj.version = "1.0.0"
	var dep_b := ContentBundleResource.new()
	dep_b.encounters.append(_make_simple_encounter("pack_dep:dep_enc", "duel", "crit", "strict"))
	dep_proj.content_bundle = dep_b
	var dep_zip := work_dir.path_join("pack_dep.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(dep_proj, dep_zip)["ok"]))

	var ov_proj := PackProjectResource.new()
	ov_proj.pack_id = "pack_ov"
	ov_proj.kind = "datapack"
	ov_proj.version = "1.0.0"
	ov_proj.declared_overrides = PackedStringArray(["encounters/base:enc_secret_formula"])
	var ov_b := ContentBundleResource.new()
	ov_b.encounters.append(_make_simple_encounter("base:enc_secret_formula", "duel", "crit", "strict"))
	ov_proj.content_bundle = ov_b
	var ov_zip := work_dir.path_join("pack_ov.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(ov_proj, ov_zip)["ok"]))

	# 准备带公开与私有候选的战斗扩展点集合（仅开放 duel / crit / strict，不开放 secret_*）
	var m_open_subset := PackCapabilityManifest.new()
	m_open_subset.allowed_battle_modes = PackedStringArray(["", "duel"])
	m_open_subset.allowed_damage_formulas = PackedStringArray(["", "crit"])
	m_open_subset.allowed_settlement_policies = PackedStringArray(["", "strict"])
	m_open_subset.open_override_targets = PackedStringArray(["encounters/base:enc_secret_formula"])

	# 1. 逐一验证 EncounterZone2D 与 InteractableMarker2D 引用第一方未开放玩法/公式/策略均一致拦截
	var matrix := [
		["base:enc_secret_mode", "", "UNAUTHORIZED_BATTLE_MODE"],
		["base:enc_secret_formula", "", "UNAUTHORIZED_DAMAGE_FORMULA"],
		["base:enc_secret_policy", "", "UNAUTHORIZED_SETTLEMENT_POLICY"],
	]
	for carrier_kind in ["zone", "interactable"]:
		for row_idx in range(matrix.size()):
			var row: Array = matrix[row_idx]
			var target_enc := String(row[0])
			var trig_bm := String(row[1])
			var expect_code := String(row[2])
			var pid := "p2_%s_%d" % ["z" if carrier_kind == "zone" else "i", row_idx]
			var p_zip := _export_encounter_ref_room_zip(work_dir, pid, carrier_kind, target_enc, trig_bm)
			assert_false(p_zip.is_empty(), "测试房间包 %s 导出应成功" % pid)
			var rt_and_cfg := _boot_combat_matrix_runtime(base_compiled.get_base_definitions_copy(), PackedStringArray([p_zip]), m_open_subset.open_override_targets)
			var rt := rt_and_cfg["runtime"] as GameRuntime
			var cfg := rt_and_cfg["cfg"] as RuntimeBootConfig
			assert_error_code(rt.exploration.register_map("base:village", _make_first_party_room_scene()), OK)
			var setup := PackRoomRuntime.new().setup_from_runtime(rt, m_open_subset, cfg)
			assert_false(bool(setup["ok"]), "载体 %s 引用 %s 必须拦截 %s" % [carrier_kind, target_enc, expect_code])
			assert_true(_has_diag_code(setup["diagnostics"] as Array, expect_code), "预期错误码 %s，实际：%s" % [expect_code, str(setup["diagnostics"])])
			rt.queue_free()

	# 2. 触发器战斗玩法覆盖双向核验：
	# 2a. 合法的触发器覆盖（已开放 duel 覆盖第一方未开放 secret_mode）-> 仅检查最终生效的 duel，放行通过
	for carrier_kind in ["zone", "interactable"]:
		var ov_pid := "p2_ov_%s" % ("z" if carrier_kind == "zone" else "i")
		var override_zip := _export_encounter_ref_room_zip(work_dir, ov_pid, carrier_kind, "base:enc_secret_mode", "duel")
		assert_false(override_zip.is_empty())
		var rt_ov_pair := _boot_combat_matrix_runtime(base_compiled.get_base_definitions_copy(), PackedStringArray([override_zip]), m_open_subset.open_override_targets)
		var rt_ov := rt_ov_pair["runtime"] as GameRuntime
		var cfg_ov := rt_ov_pair["cfg"] as RuntimeBootConfig
		assert_error_code(rt_ov.exploration.register_map("base:village", _make_first_party_room_scene()), OK)
		var setup_ov := PackRoomRuntime.new().setup_from_runtime(rt_ov, m_open_subset, cfg_ov)
		assert_true(bool(setup_ov["ok"]), "载体 %s 以已开放 duel 合法覆盖原未开放模式时应通过：%s" % [carrier_kind, str(setup_ov["diagnostics"])])
		rt_ov.queue_free()

	# 2b. 未开放的触发器覆盖（secret_mode 覆盖原本已开放的 base:enc_open_all）-> 明确拦截 UNAUTHORIZED_BATTLE_MODE
	var bad_ov_zip := _export_encounter_ref_room_zip(work_dir, "p2_bad_ov", "zone", "base:enc_open_all", "secret_mode")
	assert_false(bad_ov_zip.is_empty())
	var rt_bad_ov_pair := _boot_combat_matrix_runtime(base_compiled.get_base_definitions_copy(), PackedStringArray([bad_ov_zip]), m_open_subset.open_override_targets)
	var rt_bad_ov := rt_bad_ov_pair["runtime"] as GameRuntime
	var cfg_bad_ov := rt_bad_ov_pair["cfg"] as RuntimeBootConfig
	assert_error_code(rt_bad_ov.exploration.register_map("base:village", _make_first_party_room_scene()), OK)
	var setup_bad_ov := PackRoomRuntime.new().setup_from_runtime(rt_bad_ov, m_open_subset, cfg_bad_ov)
	assert_false(bool(setup_bad_ov["ok"]))
	assert_true(_has_diag_code(setup_bad_ov["diagnostics"] as Array, "UNAUTHORIZED_BATTLE_MODE"))
	rt_bad_ov.queue_free()

	# 3. 组合验证：同时通过 EncounterZone2D & 交互点引用已开放的第一方遭遇（含可信 base: 奖励动作）、依赖遭遇与授权覆写后的遭遇，
	# 并对照最终 AuthoringRuntimeHelper.build_battle_request() 及验证第一方自身仍可自由开战未开放公式/策略遭遇
	var combo_proj := PackProjectResource.new()
	combo_proj.pack_id = "pack_combo"
	combo_proj.kind = "datapack"
	combo_proj.version = "1.0.0"
	combo_proj.add_dependency("pack_dep", "1.0.0")
	combo_proj.room_entries.append({
		"id": "pack_combo:arena",
		"scene": _make_combo_encounter_ref_scene("base:enc_open_all", "pack_dep:dep_enc", "base:enc_secret_formula"),
	})
	var combo_zip := work_dir.path_join("pack_combo.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(combo_proj, combo_zip)["ok"]))

	var rt_combo_pair := _boot_combat_matrix_runtime(
		base_compiled.get_base_definitions_copy(),
		PackedStringArray([dep_zip, ov_zip, combo_zip]),
		m_open_subset.open_override_targets
	)
	var rt_combo := rt_combo_pair["runtime"] as GameRuntime
	var cfg_combo := rt_combo_pair["cfg"] as RuntimeBootConfig
	assert_error_code(rt_combo.exploration.register_map("base:village", _make_first_party_room_scene()), OK)
	var setup_combo := PackRoomRuntime.new().setup_from_runtime(rt_combo, m_open_subset, cfg_combo)
	assert_true(bool(setup_combo["ok"]), "开放三项能力后引用第一方/依赖/覆写遭遇应全部通过：%s" % str(setup_combo["diagnostics"]))

	# 对照实际构建出的 BattleRequest：核验最终生效配置与装配校验完全一致
	var req_fp := AuthoringRuntimeHelper.build_battle_request(rt_combo.content_registry, "base:enc_open_all")
	assert_true(req_fp != null)
	assert_eq(req_fp.battle_mode_id, &"duel")
	assert_eq(req_fp.damage_formula_id, &"crit")
	assert_eq(req_fp.settlement_policy_id, &"strict")

	var req_ov := AuthoringRuntimeHelper.build_battle_request(rt_combo.content_registry, "base:enc_secret_formula")
	assert_true(req_ov != null)
	assert_eq(req_ov.damage_formula_id, &"crit", "授权覆写后的最终 BattleRequest 应采用覆写后的 crit 公式")

	# 第一方原生游戏自身使用未向玩家开放的 base:enc_secret_policy（settlement_policy = secret_policy）仍完全不受影响
	var hero := CharacterRecord.new()
	hero.id = "base:hero"
	hero.display_name = "旅人"
	hero.max_hp = 20
	hero.hp = 20
	assert_error_code(rt_combo.world_state.upsert_character(hero), OK)
	assert_error_code(rt_combo.world_state.set_party_order(PackedStringArray(["base:hero"])), OK)
	var req_first_party_only := AuthoringRuntimeHelper.build_battle_request(rt_combo.content_registry, "base:enc_secret_policy")
	assert_true(req_first_party_only != null)
	assert_eq(req_first_party_only.settlement_policy_id, &"secret_policy")
	assert_error_code(rt_combo.battle.start_battle(req_first_party_only), OK, "第一方自身正常启动未向玩家开放的策略遭遇不得受限")
	assert_error_code(rt_combo.battle.cancel_battle(), OK)
	rt_combo.queue_free()


func test_external_p3_complete_partial_and_empty_action_snapshots_parity() -> void:
	var work_dir := _make_temp_dir("b2a_ext_p3")
	var base_compiled := _make_base_bundle().compile(null, false)
	assert_true(base_compiled.ok)

	# 准备真实 ActionCatalog（5 内置 + 无参自定义 ring_chime + 带参自定义 grant_title + 未开放内部 internal_admin）
	var catalog := ActionCatalog.new()
	assert_error_code(catalog.register_builtin_actions(), OK)
	assert_error_code(catalog.register_action("ring_chime", {}, func(_w: WorldState, _p: Dictionary) -> Error: return OK), OK)
	assert_error_code(
		catalog.register_action(
			"grant_title",
			{"title": {"type": "string", "required": true}, "rank": {"type": "int", "required": false}},
			func(_w: WorldState, _p: Dictionary) -> Error: return OK
		),
		OK
	)
	assert_error_code(
		catalog.register_action("internal_admin", {"secret": {"type": "bool", "required": true}}, func(_w: WorldState, _p: Dictionary) -> Error: return OK),
		OK
	)
	catalog.seal()

	var manifest := PackCapabilityManifest.new()
	manifest.allowed_action_names = PackedStringArray([
		"set_flag",
		"clear_flag",
		"add_item",
		"remove_item",
		"set_room_value",
		"ring_chime",
		"grant_title",
	])

	# 三份经真实 JSON 序列化再读取的能力快照：完整 ActionCatalog / 旧版部分自定义字典 / 无 Schema
	var snap_complete := _roundtrip_snapshot(manifest.export_creator_snapshot("0.1.0", catalog))
	assert_true(snap_complete != null and snap_complete.is_snapshot_action_schemas_complete())

	var partial_dict := {
		"ring_chime": {},
		"grant_title": {"title": {"type": "string", "required": true}, "rank": {"type": "int", "required": false}},
	}
	var snap_partial := _roundtrip_snapshot(manifest.export_creator_snapshot("0.1.0", partial_dict))
	assert_true(snap_partial != null and not snap_partial.is_snapshot_action_schemas_complete())
	assert_true(snap_partial.has_snapshot_action_schema("ring_chime"))

	# 额外模拟历史上未写入 action_schemas_complete 键的旧版落盘快照 JSON
	var legacy_no_flag_raw := manifest.export_creator_snapshot("0.1.0", partial_dict)
	legacy_no_flag_raw.erase("action_schemas_complete")
	var snap_legacy_no_flag := _roundtrip_snapshot(legacy_no_flag_raw)
	assert_true(snap_legacy_no_flag != null and not snap_legacy_no_flag.is_snapshot_action_schemas_complete())
	assert_true(snap_legacy_no_flag.has_snapshot_action_schema("ring_chime"))

	var snap_empty := _roundtrip_snapshot(manifest.export_creator_snapshot("0.1.0", null))
	assert_true(snap_empty != null and not snap_empty.is_snapshot_action_schemas_complete())

	# 同一份混合了合法内置动作（set_flag + add_item）与合法自定义动作（无参 ring_chime + 带参 grant_title）的真实内容束
	var mix_proj := PackProjectResource.new()
	mix_proj.pack_id = "pack_mix"
	mix_proj.kind = "datapack"
	mix_proj.version = "1.0.0"
	var mix_b := ContentBundleResource.new()
	mix_b.items.append(_make_item("pack_mix:token", "信物", false, 0))
	var dlg := DeclarativeDialogueResource.new()
	dlg.id = "pack_mix:welcome"
	var dn := DialogueNodeResource.new()
	dn.node_id = "start"
	dn.speaker = "向导"
	dn.text = "收下信物并敲钟。"
	dn.actions = [
		_make_flag_action("pack_mix:greeted", true),
		_make_item_action(ActionCallResource.Kind.ADD_ITEM, "pack_mix:token", 1),
		_make_custom_action("ring_chime", {}),
		_make_custom_action("grant_title", {"title": "旅者", "rank": 2}),
	]
	dn.next_node_id = "END"
	dlg.nodes.append(dn)
	mix_b.dialogues.append(dlg)
	mix_proj.content_bundle = mix_b

	# 1. 四种合法快照来源（完整 / 旧版部分 / 缺 action_schemas_complete 键历史快照 / 无 Schema）均应顺利导出（绝不再误拒内置动作）
	var exp_c := PackExporter.export_pack_to_directory(mix_proj, work_dir.path_join("out_complete"), snap_complete)
	var exp_p := PackExporter.export_pack_to_directory(mix_proj, work_dir.path_join("out_partial"), snap_partial)
	var exp_legacy := PackExporter.export_pack_to_directory(mix_proj, work_dir.path_join("out_legacy_no_flag"), snap_legacy_no_flag)
	var exp_e := PackExporter.export_pack_to_directory(mix_proj, work_dir.path_join("out_empty"), snap_empty)
	assert_true(bool(exp_c["ok"]), "完整 ActionCatalog 快照导出应通过：%s" % str(exp_c["diagnostics"]))
	assert_true(bool(exp_p["ok"]), "旧版部分自定义字典快照导出不应误拒内置动作：%s" % str(exp_p["diagnostics"]))
	assert_true(bool(exp_legacy["ok"]), "缺失 action_schemas_complete 键的历史快照导出不应误拒内置动作：%s" % str(exp_legacy["diagnostics"]))
	assert_true(bool(exp_e["ok"]), "无 Schema 快照导出应通过：%s" % str(exp_e["diagnostics"]))
	assert_true(_has_diag_code(exp_e["diagnostics"] as Array, "UNVERIFIED_OFFLINE_ACTION_SCHEMA"), "无 Schema 快照应对自定义动作给出明确离线提示警告")

	# 2. 已知 Schema 下的错误参数在完整与旧版部分快照中均被精确拦截（同时验证 ActionCatalog 复用一致性）
	var bad_param_proj := PackProjectResource.new()
	bad_param_proj.pack_id = "pack_badp"
	bad_param_proj.kind = "datapack"
	bad_param_proj.version = "1.0.0"
	var bp_b := ContentBundleResource.new()
	bp_b.dialogues.append(_make_action_dialogue("pack_badp:d", _make_custom_action("grant_title", {"title": 12345})))
	bad_param_proj.content_bundle = bp_b
	var bp_c := PackExporter.export_pack_to_directory(bad_param_proj, work_dir.path_join("bp_c"), snap_complete)
	var bp_p := PackExporter.export_pack_to_directory(bad_param_proj, work_dir.path_join("bp_p"), snap_partial)
	assert_false(bool(bp_c["ok"]))
	assert_true(_has_diag_code(bp_c["diagnostics"] as Array, "INVALID_ACTION_PARAMS"))
	assert_false(bool(bp_p["ok"]))
	assert_true(_has_diag_code(bp_p["diagnostics"] as Array, "INVALID_ACTION_PARAMS"))

	# 3. 未开放内部动作 internal_admin 在三种快照下全部明确拒绝
	var unauth_proj := PackProjectResource.new()
	unauth_proj.pack_id = "pack_unauth"
	unauth_proj.kind = "datapack"
	unauth_proj.version = "1.0.0"
	var ua_b := ContentBundleResource.new()
	ua_b.dialogues.append(_make_action_dialogue("pack_unauth:d", _make_custom_action("internal_admin", {"secret": true})))
	unauth_proj.content_bundle = ua_b
	for snap_i in [snap_complete, snap_partial, snap_empty]:
		var ua_res := PackExporter.export_pack_to_directory(unauth_proj, work_dir.path_join("ua_%d" % Time.get_ticks_usec()), snap_i)
		assert_false(bool(ua_res["ok"]))
		assert_true(_has_diag_code(ua_res["diagnostics"] as Array, "UNAUTHORIZED_ACTION"))

	# 4. 运行期实际不存在的动作（ghost_action）：完整快照离线即拒；部分快照虽离线只发警告，但运行期绝不被接受
	var ghost_manifest := PackCapabilityManifest.new()
	ghost_manifest.allowed_action_names = PackedStringArray(["set_flag", "ghost_action"])
	var ghost_snap_complete := _roundtrip_snapshot(ghost_manifest.export_creator_snapshot("0.1.0", catalog))
	var ghost_snap_partial := _roundtrip_snapshot(ghost_manifest.export_creator_snapshot("0.1.0", {"ring_chime": {}}))

	var ghost_proj := PackProjectResource.new()
	ghost_proj.pack_id = "pack_ghost"
	ghost_proj.kind = "datapack"
	ghost_proj.version = "1.0.0"
	var gb := ContentBundleResource.new()
	gb.dialogues.append(_make_action_dialogue("pack_ghost:d", _make_custom_action("ghost_action", {})))
	ghost_proj.content_bundle = gb

	var g_exp_c := PackExporter.export_pack_to_directory(ghost_proj, work_dir.path_join("g_c"), ghost_snap_complete)
	assert_false(bool(g_exp_c["ok"]))
	assert_true(_has_diag_code(g_exp_c["diagnostics"] as Array, "UNREGISTERED_ACTION"))

	var g_dir := work_dir.path_join("g_p")
	var g_exp_p := PackExporter.export_pack_to_directory(ghost_proj, g_dir, ghost_snap_partial)
	assert_true(bool(g_exp_p["ok"]))
	assert_true(_has_diag_code(g_exp_p["diagnostics"] as Array, "UNVERIFIED_OFFLINE_ACTION_SCHEMA"))

	var g_load := PackLoader.new().load_packs("0.1.0", base_compiled.base_definitions, {}, PackedStringArray([g_dir]))
	assert_true(g_load.ok)
	var exp_set := ImplementationSet.new(TopDownExplorationMode.new())
	var h := EngineHost.new()
	_stage.add_child(h)
	assert_error_code(h.start([exp_set]), OK)
	var exploration := _make_bound_exploration(exp_set, &"")
	var g_rt := PackRoomRuntime.new().setup_player_rooms(g_load.registry, exploration, ghost_manifest, exp_set, catalog)
	assert_false(bool(g_rt["ok"]), "离线宽松提示绝不能让运行期实际未注册的动作通过核验")
	assert_true(_has_diag_code(g_rt["diagnostics"] as Array, "UNREGISTERED_OPEN_ACTION"))


# ---------------------------------------------------------------------------
# 测试夹具辅助
# ---------------------------------------------------------------------------

func _make_bound_exploration(exp_modes: ImplementationSet, default_mode_id: StringName) -> ExplorationRunner:
	var runner := ExplorationRunner.new()
	var container := Node2D.new()
	var world := WorldState.new()
	var focus := FocusStackService.new()
	var input := InputActionService.new()
	_stage.add_child(container)
	_stage.add_child(focus)
	_stage.add_child(input)
	_stage.add_child(runner)
	assert_error_code(runner.configure(container, world, input, focus), OK)
	assert_error_code(runner.bind_mode_set(exp_modes, default_mode_id), OK)
	return runner


func _make_bound_battle(
	bat_modes: ImplementationSet,
	dmg_formulas: ImplementationSet,
	set_policies: ImplementationSet,
	default_bm: StringName,
	default_df: StringName,
	default_sp: StringName
) -> BattleRunner:
	var runner := BattleRunner.new()
	var container := Node2D.new()
	var world := WorldState.new()
	var focus := FocusStackService.new()
	var input := InputActionService.new()
	_stage.add_child(container)
	_stage.add_child(focus)
	_stage.add_child(input)
	_stage.add_child(runner)
	assert_error_code(runner.configure(container, world, input, focus), OK)
	if bat_modes != null:
		assert_error_code(runner.bind_battle_mode_set(bat_modes, default_bm), OK)
	if dmg_formulas != null:
		assert_error_code(runner.bind_damage_formula_set(dmg_formulas, default_df), OK)
	if set_policies != null:
		assert_error_code(runner.bind_settlement_policy_set(set_policies, default_sp), OK)
	return runner


func _boot_combat_matrix_runtime(
	base_defs: Dictionary,
	pack_paths: PackedStringArray,
	open_overrides: PackedStringArray
) -> Dictionary:
	var bat_set := ImplementationSet.new(BulletTurnBattleSession.new())
	assert_error_code(bat_set.add(&"duel", MinimalDuelBattleSession.new()), OK)
	assert_error_code(bat_set.add(&"secret_mode", MinimalDuelBattleSession.new()), OK)
	var dmg_set := ImplementationSet.new(DamageFormulaPolicy.new())
	assert_error_code(dmg_set.add(&"crit", DamageFormulaPolicy.new()), OK)
	assert_error_code(dmg_set.add(&"secret_formula", DamageFormulaPolicy.new()), OK)
	var pol_set := ImplementationSet.new(BattleSettlementPolicy.new())
	assert_error_code(pol_set.add(&"strict", BattleSettlementPolicy.new("currency:gold")), OK)
	assert_error_code(pol_set.add(&"secret_policy", BattleSettlementPolicy.new("currency:gold")), OK)

	var rt := GameRuntime.new()
	_stage.add_child(rt)
	var cfg := RuntimeBootConfig.new()
	cfg.base_definitions = base_defs
	cfg.pack_paths = pack_paths
	cfg.open_override_targets = open_overrides
	cfg.battle_mode_set = bat_set
	cfg.damage_formula_set = dmg_set
	cfg.settlement_policy_set = pol_set
	assert_error_code(rt.boot(cfg), OK)
	return {"runtime": rt, "cfg": cfg}


static func _export_encounter_ref_room_zip(
	work_dir: String,
	pack_id: String,
	carrier_kind: String,
	encounter_id: String,
	trigger_battle_mode: String
) -> String:
	var root := RoomSettings.new()
	var entries := Node2D.new()
	entries.name = "Entries"
	var sp := Marker2D.new()
	sp.name = "default"
	entries.add_child(sp)
	root.add_child(entries)
	if carrier_kind == "zone":
		var ez := EncounterZone2D.new()
		ez.name = "RefZone"
		ez.encounter_id = encounter_id
		ez.battle_mode_id = StringName(trigger_battle_mode)
		var col := CollisionShape2D.new()
		var rect := RectangleShape2D.new()
		rect.size = Vector2(24.0, 24.0)
		col.shape = rect
		ez.add_child(col)
		root.add_child(ez)
	else:
		var im := InteractableMarker2D.new()
		im.name = "RefNpc"
		im.interactable_id = pack_id + ":npc"
		var ep := {"encounter_id": encounter_id}
		if not trigger_battle_mode.is_empty():
			ep["battle_mode_id"] = trigger_battle_mode
		im.extra_payload = ep
		root.add_child(im)
	_set_owner_recursive(root, root)
	var scene := PackedScene.new()
	scene.pack(root)
	root.free()

	var proj := PackProjectResource.new()
	proj.pack_id = pack_id
	proj.kind = "datapack"
	proj.version = "1.0.0"
	proj.room_entries.append({"id": pack_id + ":room", "scene": scene})
	var zip_path := work_dir.path_join(pack_id + ".zip")
	var res := PackExporter.export_pack_to_zip(proj, zip_path)
	if not bool(res["ok"]):
		return ""
	return zip_path


static func _make_combo_encounter_ref_scene(fp_enc: String, dep_enc: String, ov_enc: String) -> PackedScene:
	var root := RoomSettings.new()
	var entries := Node2D.new()
	entries.name = "Entries"
	var sp := Marker2D.new()
	sp.name = "default"
	entries.add_child(sp)
	root.add_child(entries)
	for pair in [["ZoneFP", fp_enc, Vector2(40, 40)], ["ZoneDep", dep_enc, Vector2(90, 40)]]:
		var ez := EncounterZone2D.new()
		ez.name = String(pair[0])
		ez.position = pair[2] as Vector2
		ez.encounter_id = String(pair[1])
		var col := CollisionShape2D.new()
		var rect := RectangleShape2D.new()
		rect.size = Vector2(24.0, 24.0)
		col.shape = rect
		ez.add_child(col)
		root.add_child(ez)
	var im := InteractableMarker2D.new()
	im.name = "NpcOv"
	im.position = Vector2(140, 40)
	im.interactable_id = "pack_combo:npc_ov"
	im.extra_payload = {"encounter_id": ov_enc}
	root.add_child(im)
	_set_owner_recursive(root, root)
	var scene := PackedScene.new()
	scene.pack(root)
	root.free()
	return scene


static func _roundtrip_snapshot(snap_dict: Dictionary) -> PackCapabilityManifest:
	var text := JSON.stringify(snap_dict)
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return null
	return PackCapabilityManifest.from_creator_snapshot(parsed as Dictionary)


static func _make_base_bundle() -> ContentBundleResource:
	var b := ContentBundleResource.new()
	b.items.append(_make_item("base:herb", "药草", true, 12))
	var ch := CharacterResource.new()
	ch.id = "base:hero"
	ch.display_name = "旅人"
	b.characters.append(ch)
	var dlg := DeclarativeDialogueResource.new()
	dlg.id = "base:elder"
	var dn := DialogueNodeResource.new()
	dn.node_id = "start"
	dn.speaker = "长老"
	dn.text = "欢迎。"
	dn.next_node_id = "END"
	dlg.nodes.append(dn)
	b.dialogues.append(dlg)
	var village := MapEntryResource.new()
	village.map_id = "base:village"
	village.display_name = "雾灯村"
	village.scene = _make_first_party_room_scene()
	b.maps.append(village)
	return b


static func _make_item(id: String, name_text: String, usable: bool, heal: int) -> ItemResource:
	var item := ItemResource.new()
	item.id = id
	item.display_name = name_text
	item.usable_in_battle = usable
	item.heal_hp = heal
	return item


static func _make_simple_encounter(
	id: String,
	battle_mode: String,
	damage_formula: String,
	settlement_policy: String,
	exp_val: int = 10,
	gold_val: int = 5
) -> EncounterResource:
	var enc := EncounterResource.new()
	enc.id = id
	enc.battle_mode_id = StringName(battle_mode)
	enc.damage_formula_id = StringName(damage_formula)
	enc.settlement_policy_id = StringName(settlement_policy)
	var enemy := EnemyResource.new()
	enemy.id = "foe_1"
	enemy.display_name = "史莱姆"
	enemy.max_hp = 10
	enemy.exp_reward = exp_val
	enemy.gold_reward = gold_val
	enc.enemies.append(enemy)
	return enc


static func _make_action_dialogue(dlg_id: String, act: ActionCallResource) -> DeclarativeDialogueResource:
	var dlg := DeclarativeDialogueResource.new()
	dlg.id = dlg_id
	var dn := DialogueNodeResource.new()
	dn.node_id = "start"
	dn.speaker = "NPC"
	dn.text = "你好。"
	dn.actions.append(act)
	dn.next_node_id = "END"
	dlg.nodes.append(dn)
	return dlg


static func _make_item_action(kind: ActionCallResource.Kind, item_id: String, amt: int) -> ActionCallResource:
	var a := ActionCallResource.new()
	a.kind = kind
	a.item_id = item_id
	a.amount = amt
	return a


static func _make_flag_action(flag_id: String, val: bool) -> ActionCallResource:
	var a := ActionCallResource.new()
	a.kind = ActionCallResource.Kind.SET_FLAG
	a.flag_id = flag_id
	a.value_kind = ActionCallResource.ValueKind.BOOL
	a.bool_value = val
	return a


static func _make_custom_action(name_str: String, params: Dictionary) -> ActionCallResource:
	var a := ActionCallResource.new()
	a.kind = ActionCallResource.Kind.CUSTOM
	a.custom_action_name = name_str
	a.custom_params = params.duplicate(true)
	return a


static func _make_cond_item(item_id: String, min_cnt: int) -> ConditionResource:
	var c := ConditionResource.new()
	c.kind = ConditionResource.Kind.ITEM_AT_LEAST
	c.item_id = item_id
	c.min_count = min_cnt
	return c


static func _make_cond_flag(flag_id: String) -> ConditionResource:
	var c := ConditionResource.new()
	c.kind = ConditionResource.Kind.FLAG_EXISTS
	c.flag_id = flag_id
	return c


static func _make_multi_event_quest(quest_id: String, events: Array[String]) -> QuestResource:
	var q := QuestResource.new()
	q.id = quest_id
	var st_list: Array[String] = ["s0"]
	for i in range(events.size()):
		st_list.append("s%d" % (i + 1))
	q.initial_stage = "s0"
	q.stages = PackedStringArray(st_list)
	for i in range(events.size()):
		var r := QuestRuleResource.new()
		r.rule_id = "r%d" % i
		r.from_stage = "s%d" % i
		r.event_id = events[i]
		r.to_stage = "s%d" % (i + 1)
		q.rules.append(r)
	return q


static func _export_herb_override_pack(pack_id: String, heal_hp: int, out_dir: String) -> Dictionary:
	var proj := PackProjectResource.new()
	proj.pack_id = pack_id
	proj.kind = "datapack"
	proj.version = "1.0.0"
	proj.declared_overrides = PackedStringArray(["items/base:herb"])
	var b := ContentBundleResource.new()
	b.items.append(_make_item("base:herb", "药草(%d)" % heal_hp, true, heal_hp))
	proj.content_bundle = b
	return PackExporter.export_pack_to_directory(proj, out_dir)


static func _make_portal_node(
	pname: String,
	pos: Vector2,
	sz: Vector2,
	target_map: String,
	target_entry: String,
	enabled: bool
) -> MapPortal2D:
	var p := MapPortal2D.new()
	p.name = pname
	p.position = pos
	p.target_map_id = target_map
	p.target_entry_id = target_entry
	p.enabled = enabled
	var col := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = sz
	col.shape = rect
	p.add_child(col)
	return p


static func _make_first_party_room_scene() -> PackedScene:
	var root := Node2D.new()
	root.name = "FirstPartyRoom"
	var entries := Node2D.new()
	entries.name = "Entries"
	var sp := Marker2D.new()
	sp.name = "default"
	sp.position = Vector2(32.0, 32.0)
	entries.add_child(sp)
	root.add_child(entries)
	var player := CharacterBody2D.new()
	player.name = "Player"
	var col := CollisionShape2D.new()
	var r := RectangleShape2D.new()
	r.size = Vector2(12.0, 12.0)
	col.shape = r
	player.add_child(col)
	root.add_child(player)
	_set_owner_recursive(root, root)
	var ps := PackedScene.new()
	ps.pack(root)
	root.free()
	return ps


static func _make_simple_room_scene(return_map: String, return_entry: String) -> PackedScene:
	var root := RoomSettings.new()
	root.name = "SimplePackRoom"
	var entries := Node2D.new()
	entries.name = "Entries"
	var sp := Marker2D.new()
	sp.name = "default"
	sp.position = Vector2(48.0, 48.0)
	entries.add_child(sp)
	root.add_child(entries)
	root.add_child(_make_portal_node("Return", Vector2(120.0, 48.0), Vector2(24.0, 24.0), return_map, return_entry, true))
	_set_owner_recursive(root, root)
	var ps := PackedScene.new()
	ps.pack(root)
	root.free()
	return ps


static func _make_room_with_interactable(
	return_map: String,
	return_entry: String,
	inter_id: String,
	dialogue_id: String,
	quest_event_id: String,
	extra_payload: Dictionary
) -> PackedScene:
	var root := RoomSettings.new()
	root.name = "InterPackRoom"
	var entries := Node2D.new()
	entries.name = "Entries"
	var sp := Marker2D.new()
	sp.name = "default"
	sp.position = Vector2(48.0, 48.0)
	entries.add_child(sp)
	root.add_child(entries)
	root.add_child(_make_portal_node("Return", Vector2(120.0, 48.0), Vector2(24.0, 24.0), return_map, return_entry, true))
	var im := InteractableMarker2D.new()
	im.name = "Marker"
	im.position = Vector2(72.0, 48.0)
	im.interactable_id = inter_id
	im.display_name = "交互点"
	im.dialogue_id = dialogue_id
	im.quest_event_id = quest_event_id
	im.extra_payload = extra_payload.duplicate(true)
	root.add_child(im)
	_set_owner_recursive(root, root)
	var ps := PackedScene.new()
	ps.pack(root)
	root.free()
	return ps


static func _set_owner_recursive(node: Node, owner_node: Node) -> void:
	for child in node.get_children():
		if child is Node:
			(child as Node).owner = owner_node
			_set_owner_recursive(child as Node, owner_node)


static func _has_diag_code(diags: Array, code: String) -> bool:
	return _count_diag_code(diags, code) > 0


static func _count_diag_code(diags: Array, code: String) -> int:
	var count := 0
	for d in diags:
		if d is Dictionary and String((d as Dictionary).get("code", "")) == code:
			count += 1
	return count


func _make_temp_dir(prefix: String) -> String:
	var base := ProjectSettings.globalize_path("user://tmp_pack_tests_b2a")
	var dir_path := base.path_join("%s_%d" % [prefix, Time.get_ticks_usec()])
	DirAccess.make_dir_recursive_absolute(dir_path)
	_temp_dirs.append(dir_path)
	return dir_path


static func _remove_dir_recursive(abs_dir: String) -> void:
	if not DirAccess.dir_exists_absolute(abs_dir):
		return
	var d := DirAccess.open(abs_dir)
	if d == null:
		return
	d.include_navigational = false
	d.include_hidden = true
	if d.list_dir_begin() != OK:
		return
	var names: Array[String] = []
	while true:
		var item := d.get_next()
		if item.is_empty():
			break
		names.append(item)
	d.list_dir_end()
	for n in names:
		var full := abs_dir.path_join(n)
		if DirAccess.dir_exists_absolute(full):
			_remove_dir_recursive(full)
		else:
			DirAccess.remove_absolute(full)
	DirAccess.remove_absolute(abs_dir)
