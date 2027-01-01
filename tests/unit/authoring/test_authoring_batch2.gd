# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## Step 5B 批 2（可选场景组件 InteractableMarker2D / MapPortal2D / EncounterZone2D、
## bind_room_triggers 辅助与多子包端到端连贯玩法）真实物理无头测试套件。

var _hosts: Array[Node] = []
var _tmp_dirs: Array[String] = []


func after_each() -> void:
	for i in range(_hosts.size() - 1, -1, -1):
		var h := _hosts[i]
		if is_instance_valid(h):
			if h.get_parent() != null:
				h.get_parent().remove_child(h)
			h.free()
	_hosts.clear()
	for i in range(_tmp_dirs.size() - 1, -1, -1):
		_remove_tree(_tmp_dirs[i])
	_tmp_dirs.clear()


func test_encounter_zone_ten_physics_acceptance_conditions() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var host := _make_host("EncounterPhysicsHost")
	var rt := GameRuntime.new()
	host.add_child(rt)

	# 准备带两场测试遭遇的基础定义（允许一场必胜、一场必败用于验证战败保持挂起）
	var enemy_weak := EnemyResource.new()
	enemy_weak.id = "slime_weak"
	enemy_weak.max_hp = 5
	enemy_weak.atk = 1
	enemy_weak.exp_reward = 6
	enemy_weak.gold_reward = 4

	var enemy_boss := EnemyResource.new()
	enemy_boss.id = "guardian_strong"
	enemy_boss.max_hp = 500
	enemy_boss.atk = 999

	var enc_rearm := EncounterResource.new()
	enc_rearm.id = "base:enc_rearm"
	enc_rearm.enemies = [enemy_weak]

	var enc_once := EncounterResource.new()
	enc_once.id = "base:enc_once"
	enc_once.enemies = [enemy_weak]

	var enc_defeat := EncounterResource.new()
	enc_defeat.id = "base:enc_defeat"
	enc_defeat.enemies = [enemy_boss]

	var hero := CharacterResource.new()
	hero.id = "base:hero"
	hero.max_hp = 20
	hero.initial_hp = 20
	hero.atk = 10
	hero.def = 0

	var bundle := ContentBundleResource.new()
	bundle.characters = [hero]
	bundle.encounters = [enc_rearm, enc_once, enc_defeat]
	var compiled := bundle.compile()
	assert_true(compiled.ok, "十项遭遇物理测试内容束应编译成功")

	var cfg := RuntimeBootConfig.new()
	cfg.base_definitions = compiled.get_base_definitions_copy()
	cfg.save_dir = _make_temp_abs_dir("enc_phys_save")
	var mode_set := ImplementationSet.new(TopDownExplorationMode.new())
	assert_error_code(mode_set.add(&"side", SideScrollExplorationMode.new()), OK, "登记横版模式")
	cfg.exploration_mode_set = mode_set
	assert_error_code(rt.boot(cfg), OK, "启动 GameRuntime 应成功")

	var hero_rec := AuthoringRuntimeHelper.build_character_record(rt.content_registry, "base:hero")
	assert_error_code(rt.world_state.upsert_character(hero_rec), OK, "入库主角")
	assert_error_code(rt.world_state.set_party_order(PackedStringArray(["base:hero"])), OK, "入队主角")

	var arena_room := _build_encounter_test_room_scene()
	var second_room := _build_plain_room_with_interactable_scene("base:side_npc")
	assert_error_code(rt.exploration.register_map("base:arena", arena_room), OK, "注册遭遇测试房")
	assert_error_code(rt.exploration.register_map("base:side_room", second_room, &"side"), OK, "注册横版房")

	var received_triggers: Array[EncounterTrigger] = []
	var auto_start_battle := [true]
	rt.exploration.encounter_requested.connect(func(trig: EncounterTrigger) -> void:
		received_triggers.append(trig)
		if auto_start_battle[0]:
			var req := AuthoringRuntimeHelper.build_battle_request(rt.content_registry, trig.encounter_id)
			if req != null:
				rt.gameplay_flow.start_encounter(req)
	)

	# 进入俯视房间并故意连续调用两次 bind_room_triggers 验证幂等防重复派发
	var enter_err: Error = await rt.exploration.enter_map("base:arena", "default", {}, &"", 0.0)
	assert_error_code(enter_err, OK, "进入遭遇测试房应成功")
	var room := rt.exploration.get_active_room()
	assert_error_code(AuthoringRuntimeHelper.bind_room_triggers(room, rt.exploration), OK, "首次绑定触发器")
	assert_error_code(AuthoringRuntimeHelper.bind_room_triggers(room, rt.exploration), OK, "重复绑定触发器应幂等")
	var player := room.get_node("Player") as CharacterBody2D
	var npc_body := room.get_node("NpcBody") as CharacterBody2D
	var zone_rearm := room.get_node("ZoneRearm") as EncounterZone2D
	var zone_once := room.get_node("ZoneOnce") as EncounterZone2D
	var zone_defeat := room.get_node("ZoneDefeat") as EncounterZone2D
	await _step_physics_frames(tree, 3)

	# 非主角物理体（NPC）进出遭遇区不得触发或影响状态
	npc_body.position = zone_rearm.position
	await _step_physics_frames(tree, 3)
	npc_body.position = Vector2(-120.0, 0.0)
	await _step_physics_frames(tree, 3)
	assert_eq(received_triggers.size(), 0, "NPC 物理体进出遭遇区不得触发遭遇")

	# 条件 1 & 2：主角正常进入 REARM_ON_EXIT 遭遇区，仅触发 1 次并挂起房间进入战斗
	player.position = zone_rearm.position
	await _step_physics_frames(tree, 4)
	assert_eq(received_triggers.size(), 1, "条件1/2：主角进入区域应仅触发 1 次遭遇")
	assert_eq(received_triggers[0].encounter_id, "base:enc_rearm", "触发的遭遇 ID 应正确")
	assert_true(rt.exploration.is_suspended(), "开战后原房间应挂起")
	assert_true(zone_rearm.is_disarmed(), "条件3：挂起产生的 body_exited 不得解除锁定")

	# 条件 3、4、5：击败敌人完成统一结算并自动恢复原房间，在原地停留多帧绝不重新开战
	var sess := rt.battle.get_active_session() as BulletTurnBattleSession
	assert_true(sess != null, "应已进入默认弹幕战斗")
	assert_error_code(sess.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK, "一击击败弱敌")
	assert_true(rt.battle.poll_completion(), "应完成战斗结算")
	assert_false(rt.exploration.is_suspended(), "胜利后应自动恢复房间")
	await _step_physics_frames(tree, 6)
	assert_eq(received_triggers.size(), 1, "条件4/5：战后恢复产生的 body_entered 与原地停留绝不得重开战")
	assert_true(zone_rearm.is_disarmed(), "未真正走出前应保持待离开锁定")

	# 条件 6（REARM_ON_EXIT）：真正走出区域再重新进入，应准确再次触发 1 次
	player.position = Vector2(0.0, 0.0)
	await _step_physics_frames(tree, 4)
	assert_false(zone_rearm.is_disarmed(), "条件6：主角真正走出区域后 REARM_ON_EXIT 应重新武装")
	player.position = zone_rearm.position
	await _step_physics_frames(tree, 4)
	assert_eq(received_triggers.size(), 2, "条件6：再次走入 REARM_ON_EXIT 区域应重新触发 1 次")
	var sess2 := rt.battle.get_active_session() as BulletTurnBattleSession
	assert_error_code(sess2.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK, "击败第2场弱敌")
	assert_true(rt.battle.poll_completion(), "完成第2场结算")
	await _step_physics_frames(tree, 4)
	assert_eq(received_triggers.size(), 2, "第2场战后原地停留仍不重触发")

	# 条件 7：游戏忽略/拒绝遭遇请求（不挂起房间）时，主角停留在区域内不得刷屏；走出再进可按策略重触发
	player.position = Vector2(0.0, 0.0)
	await _step_physics_frames(tree, 4)
	auto_start_battle[0] = false
	player.position = zone_rearm.position
	await _step_physics_frames(tree, 6)
	assert_eq(received_triggers.size(), 3, "条件7：游戏忽略遭遇时停留多帧仍只触发 1 次，绝不刷屏")
	player.position = Vector2(0.0, 0.0)
	await _step_physics_frames(tree, 4)
	player.position = zone_rearm.position
	await _step_physics_frames(tree, 4)
	assert_eq(received_triggers.size(), 4, "条件7：走出再进后可按 REARM_ON_EXIT 清晰重触发")

	# 条件 6（ONCE_PER_INSTANCE）：触发一次后，即使真正走出再走入也绝不再次触发
	auto_start_battle[0] = true
	player.position = Vector2(0.0, 0.0)
	await _step_physics_frames(tree, 3)
	player.position = zone_once.position
	await _step_physics_frames(tree, 4)
	assert_eq(received_triggers.size(), 5, "ONCE_PER_INSTANCE 首次进入应触发 1 次")
	var sess_once := rt.battle.get_active_session() as BulletTurnBattleSession
	assert_error_code(sess_once.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK, "击败 ONCE 敌人")
	assert_true(rt.battle.poll_completion(), "完成 ONCE 结算")
	player.position = Vector2(0.0, 0.0)
	await _step_physics_frames(tree, 4)
	assert_true(zone_once.is_disarmed(), "ONCE_PER_INSTANCE 真正走出后仍保持已消耗")
	player.position = zone_once.position
	await _step_physics_frames(tree, 4)
	assert_eq(received_triggers.size(), 5, "条件6：ONCE_PER_INSTANCE 再次进入不得重复触发")

	# 条件 8：战败后游戏保持探索挂起，组件绝不得擅自恢复探索或重新触发战斗
	var defeated_outcomes: Array[int] = []
	rt.battle.battle_finished.connect(func(res: BattleResult) -> void:
		defeated_outcomes.append(int(res.outcome))
	)
	player.position = zone_defeat.position
	await _step_physics_frames(tree, 4)
	assert_eq(received_triggers.size(), 6, "进入高危遭遇区触发战败测试场")
	var sess_def := rt.battle.get_active_session() as BulletTurnBattleSession
	assert_true(sess_def != null, "应已进入战败测试战斗")
	assert_error_code(sess_def.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK, "进攻进入弹幕阶段")
	assert_eq(sess_def.get_phase(), BulletTurnBattleSession.Phase.BULLET_PHASE, "无对白强敌应直接进入弹幕阶段")
	assert_error_code(sess_def.spawn_custom_bullet(Vector2.ZERO, Vector2.ZERO, 999), OK, "注入致命测试弹幕")
	rt.battle.step_physics(0.05)
	assert_false(rt.battle.is_battle_active(), "致命弹幕命中后应自动完成战败收尾")
	assert_eq(defeated_outcomes, [int(BattleResult.Outcome.DEFEATED)], "战败结果应为 DEFEATED")
	assert_true(rt.exploration.is_suspended(), "条件8：战败后房间应保持挂起由游戏决定")
	await _step_physics_frames(tree, 6)
	assert_true(rt.exploration.is_suspended(), "条件8：等待多帧后遭遇区不得擅自恢复房间")
	assert_eq(received_triggers.size(), 6, "条件8：战败保持挂起期间绝不得重新触发遭遇")

	# 条件 9 & 10：切图瞬间挂起/旧房延迟事件防串扰，并验证横版探索模式同样支持交互与遭遇组件
	assert_error_code(rt.exploration.resume_suspended_map(), OK, "游戏手工恢复挂起房")
	player.position = Vector2(0.0, 0.0)
	await _step_physics_frames(tree, 4)
	auto_start_battle[0] = false
	# 将主角移入 zone_rearm 触发物理进入后，在同一帧立刻切入横版房间，验证旧房延迟事件被拦截不串入新房
	player.position = zone_rearm.position
	await tree.physics_frame
	var enter_side_err: Error = await rt.exploration.enter_map("base:side_room", "default", {}, &"", 0.0)
	assert_error_code(enter_side_err, OK, "切入横版房间应成功")
	await _step_physics_frames(tree, 4)
	assert_eq(received_triggers.size(), 6, "条件9：切房瞬间旧房延迟遭遇事件不得带入新房")
	assert_true(rt.exploration.get_active_mode() is SideScrollExplorationMode, "条件10：应运行横版探索模式")

	var side_room := rt.exploration.get_active_room()
	assert_error_code(AuthoringRuntimeHelper.bind_room_triggers(side_room, rt.exploration), OK, "横版房间绑定触发器")
	var side_player := side_room.get_node("Player") as CharacterBody2D
	var side_zone := side_room.get_node("SideZone") as EncounterZone2D
	var side_interactions: Array[Dictionary] = []
	rt.exploration.interaction_requested.connect(func(iid: String, payload: Dictionary) -> void:
		side_interactions.append({"id": iid, "payload": payload})
	)
	# 横版交互标记探测
	rt.input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
	rt.input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
	assert_eq(side_interactions.size(), 1, "条件10：横版探索模式下 InteractableMarker2D 应正常探测")
	assert_eq(String(side_interactions[0]["id"]), "base:side_npc", "横版交互 ID 应匹配")
	# 横版遭遇区域探测
	side_player.position = side_zone.position
	await _step_physics_frames(tree, 4)
	assert_eq(received_triggers.size(), 7, "条件10：横版探索模式下 EncounterZone2D 应正常触发")
	assert_eq(received_triggers[6].encounter_id, "base:enc_rearm", "横版遭遇 ID 应正确")


func test_end_to_end_authoring_vertical_loop_with_two_maps_triggers_combat_and_save() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var work_dir := _make_temp_user_dir("batch2_e2e")
	var save_dir := _make_temp_abs_dir("batch2_e2e_save")

	# 1. 多子包（菱形共享 common + village + cave）落盘 .tres / .tscn 后重新加载并编译
	var potion := ItemResource.new()
	potion.id = "base:herb"
	potion.display_name = "草药"
	potion.usable_in_battle = true
	potion.heal_hp = 10
	var p_herb := work_dir.path_join("item_herb.tres")
	assert_error_code(ResourceSaver.save(potion, p_herb), OK, "保存草药")

	var hero := CharacterResource.new()
	hero.id = "base:hero"
	hero.display_name = "冒险者"
	hero.max_hp = 24
	hero.initial_hp = 24
	hero.atk = 9
	hero.def = 1
	var p_hero := work_dir.path_join("char_hero.tres")
	assert_error_code(ResourceSaver.save(hero, p_hero), OK, "保存主角")

	var common_bundle := ContentBundleResource.new()
	common_bundle.items = [ResourceLoader.load(p_herb) as ItemResource]
	common_bundle.characters = [ResourceLoader.load(p_hero) as CharacterResource]
	var p_common := work_dir.path_join("bundle_common.tres")
	assert_error_code(ResourceSaver.save(common_bundle, p_common), OK, "保存共享子包")

	# 村庄对话与任务
	var act_give := ActionCallResource.new()
	act_give.kind = ActionCallResource.Kind.ADD_ITEM
	act_give.item_id = "base:herb"
	act_give.amount = 1
	var act_unlock := ActionCallResource.new()
	act_unlock.kind = ActionCallResource.Kind.SET_FLAG
	act_unlock.flag_id = "cave_unlocked"
	act_unlock.value_kind = ActionCallResource.ValueKind.BOOL
	act_unlock.bool_value = true

	var n_guide := DialogueNodeResource.new()
	n_guide.node_id = "start"
	n_guide.speaker = "向导"
	n_guide.text = "带上草药去洞穴调查吧。"
	n_guide.next_node_id = "END"
	n_guide.actions = [act_give, act_unlock]

	var dlg := DeclarativeDialogueResource.new()
	dlg.id = "base:guide_intro"
	dlg.nodes = [n_guide]
	var p_dlg := work_dir.path_join("dlg_guide.tres")
	assert_error_code(ResourceSaver.save(dlg, p_dlg), OK, "保存向导对话")

	var cond_unlocked := ConditionResource.new()
	cond_unlocked.kind = ConditionResource.Kind.FLAG_EQUALS
	cond_unlocked.flag_id = "cave_unlocked"
	cond_unlocked.value_kind = ConditionResource.ValueKind.BOOL
	cond_unlocked.bool_value = true

	var cond_cleared := ConditionResource.new()
	cond_cleared.kind = ConditionResource.Kind.FLAG_EQUALS
	cond_cleared.flag_id = "cave_bat_defeated"
	cond_cleared.value_kind = ConditionResource.ValueKind.BOOL
	cond_cleared.bool_value = true

	var r_accept := QuestRuleResource.new()
	r_accept.rule_id = "r_accept"
	r_accept.from_stage = "idle"
	r_accept.event_id = "talked_guide"
	r_accept.to_stage = "investigating"
	r_accept.condition = cond_unlocked

	var r_done := QuestRuleResource.new()
	r_done.rule_id = "r_done"
	r_done.from_stage = "investigating"
	r_done.event_id = "cave_cleared"
	r_done.to_stage = "completed"
	r_done.condition = cond_cleared

	var quest := QuestResource.new()
	quest.id = "base:cave_survey"
	quest.initial_stage = "idle"
	quest.stages = PackedStringArray(["idle", "investigating", "completed"])
	quest.rules = [r_accept, r_done]
	var p_quest := work_dir.path_join("quest_cave.tres")
	assert_error_code(ResourceSaver.save(quest, p_quest), OK, "保存任务")

	# 村庄场景（俯视 + InteractableMarker2D + MapPortal2D）
	var village_scene := _build_village_e2e_scene()
	var p_vscene := work_dir.path_join("room_village.tscn")
	assert_error_code(ResourceSaver.save(village_scene, p_vscene), OK, "保存村庄场景")
	var map_village := MapEntryResource.new()
	map_village.map_id = "base:village"
	map_village.scene = ResourceLoader.load(p_vscene) as PackedScene
	var p_mvillage := work_dir.path_join("map_village.tres")
	assert_error_code(ResourceSaver.save(map_village, p_mvillage), OK, "保存村庄地图项")

	var village_bundle := ContentBundleResource.new()
	village_bundle.dialogues = [ResourceLoader.load(p_dlg) as DeclarativeDialogueResource]
	village_bundle.quests = [ResourceLoader.load(p_quest) as QuestResource]
	village_bundle.maps = [ResourceLoader.load(p_mvillage) as MapEntryResource]
	village_bundle.included_bundles = [ResourceLoader.load(p_common) as ContentBundleResource]
	var p_bvillage := work_dir.path_join("bundle_village.tres")
	assert_error_code(ResourceSaver.save(village_bundle, p_bvillage), OK, "保存村庄子包")

	# 洞穴遭遇与场景（横版 + EncounterZone2D）
	var bat := EnemyResource.new()
	bat.id = "cave_bat"
	bat.max_hp = 6
	bat.atk = 2
	bat.exp_reward = 12
	bat.gold_reward = 9
	var p_bat := work_dir.path_join("enemy_bat.tres")
	assert_error_code(ResourceSaver.save(bat, p_bat), OK, "保存洞穴蝙蝠")

	var act_bat_flag := ActionCallResource.new()
	act_bat_flag.kind = ActionCallResource.Kind.SET_FLAG
	act_bat_flag.flag_id = "cave_bat_defeated"
	act_bat_flag.value_kind = ActionCallResource.ValueKind.BOOL
	act_bat_flag.bool_value = true

	var enc_cave := EncounterResource.new()
	enc_cave.id = "base:cave_bat"
	enc_cave.enemies = [ResourceLoader.load(p_bat) as EnemyResource]
	enc_cave.reward_actions = [act_bat_flag]
	var p_ecave := work_dir.path_join("enc_cave.tres")
	assert_error_code(ResourceSaver.save(enc_cave, p_ecave), OK, "保存洞穴遭遇")

	var cave_scene := _build_cave_e2e_scene()
	var p_cscene := work_dir.path_join("room_cave.tscn")
	assert_error_code(ResourceSaver.save(cave_scene, p_cscene), OK, "保存洞穴场景")
	var map_cave := MapEntryResource.new()
	map_cave.map_id = "base:cave"
	map_cave.scene = ResourceLoader.load(p_cscene) as PackedScene
	map_cave.default_mode_id = &"side"
	var p_mcave := work_dir.path_join("map_cave.tres")
	assert_error_code(ResourceSaver.save(map_cave, p_mcave), OK, "保存洞穴地图项")

	var cave_bundle := ContentBundleResource.new()
	cave_bundle.encounters = [ResourceLoader.load(p_ecave) as EncounterResource]
	cave_bundle.maps = [ResourceLoader.load(p_mcave) as MapEntryResource]
	cave_bundle.included_bundles = [ResourceLoader.load(p_common) as ContentBundleResource]
	var p_bcave := work_dir.path_join("bundle_cave.tres")
	assert_error_code(ResourceSaver.save(cave_bundle, p_bcave), OK, "保存洞穴子包")

	var root_bundle := ContentBundleResource.new()
	root_bundle.included_bundles = [
		ResourceLoader.load(p_bvillage) as ContentBundleResource,
		ResourceLoader.load(p_bcave) as ContentBundleResource,
	]
	var root_path := work_dir.path_join("bundle_root.tres")
	assert_error_code(ResourceSaver.save(root_bundle, root_path), OK, "保存根内容束")

	var reloaded := ResourceLoader.load(root_path, "", ResourceLoader.CACHE_MODE_IGNORE) as ContentBundleResource
	assert_true(reloaded != null, "多子包根内容束应成功从磁盘重读")
	var catalog := ActionCatalog.new()
	catalog.register_builtin_actions()
	var compiled := reloaded.compile(catalog, true)
	assert_true(compiled.ok, "菱形多子包在 strict_references=true 下应无冲突编译通过")

	# 2. 装配 GameRuntime 并由游戏主流程掌控全部业务决定权
	var host := _make_host("E2EHost")
	var rt := GameRuntime.new()
	host.add_child(rt)
	var cfg := RuntimeBootConfig.new()
	cfg.base_definitions = compiled.get_base_definitions_copy()
	cfg.save_dir = save_dir
	var modes := ImplementationSet.new(TopDownExplorationMode.new())
	assert_error_code(modes.add(&"side", SideScrollExplorationMode.new()), OK, "登记横版模式")
	cfg.exploration_mode_set = modes
	assert_error_code(rt.boot(cfg), OK, "启动 GameRuntime")
	assert_error_code(AuthoringRuntimeHelper.register_compiled_maps(rt.exploration, compiled), OK, "批量注册地图")

	var hero_rec := AuthoringRuntimeHelper.build_character_record(rt.content_registry, "base:hero")
	assert_error_code(rt.world_state.upsert_character(hero_rec), OK, "写入主角")
	assert_error_code(rt.world_state.set_party_order(PackedStringArray(["base:hero"])), OK, "主角入队")

	rt.exploration.map_entered.connect(func(_mid: String, _mode: StringName, entered_room: Node) -> void:
		AuthoringRuntimeHelper.bind_room_triggers(entered_room, rt.exploration)
	)

	var blocked_portal_count := [0]
	var pending_exit: Array[MapExitRequest] = []
	rt.exploration.map_exit_requested.connect(func(req: MapExitRequest) -> void:
		# 门锁与通行条件完全由游戏决定
		if not bool(rt.world_state.get_flag("cave_unlocked", false)):
			blocked_portal_count[0] += 1
			return
		pending_exit.append(req)
	)

	var encounter_count := [0]
	rt.exploration.encounter_requested.connect(func(trig: EncounterTrigger) -> void:
		encounter_count[0] += 1
		var req := AuthoringRuntimeHelper.build_battle_request(rt.content_registry, trig.encounter_id)
		if req != null:
			rt.gameplay_flow.start_encounter(req)
	)

	rt.exploration.interaction_requested.connect(func(_iid: String, payload: Dictionary) -> void:
		var did := String(payload.get("dialogue_id", ""))
		var cue := String(payload.get("dialogue_cue", "start"))
		if not did.is_empty():
			rt.dialogue.start_dialogue(did, cue)
	)

	# 按指南第 4 节方式仅在 &"dialogue" 焦点上下文响应确认推进，验证开启对话的同次按键不跳首句
	rt.input.action_pressed.connect(func(action: StringName, context: StringName) -> void:
		if context != &"dialogue" or not rt.dialogue.is_active():
			return
		if action == InputActionService.ACTION_CONFIRM:
			rt.dialogue.advance(-1)
	)

	# 3. 进入村庄 -> 先测试未解锁出口（门锁拦截且停留不刷屏）
	assert_error_code(await rt.exploration.enter_map("base:village", "default", {}, &"", 0.0), OK, "进入村庄")
	var village := rt.exploration.get_active_room()
	var v_player := village.get_node("Player") as CharacterBody2D
	var v_portal := village.get_node("CavePortal") as MapPortal2D
	var v_guide := village.get_node("GuideMarker") as InteractableMarker2D
	await _step_physics_frames(tree, 3)

	v_player.position = v_portal.position
	await _step_physics_frames(tree, 5)
	assert_eq(blocked_portal_count[0], 1, "未解锁出口应被游戏拦截且停留多帧仅请求 1 次")
	assert_eq(pending_exit.size(), 0, "未解锁时不得切图")

	# 4. 走到向导 InteractableMarker2D 前交互 -> 开启对话 -> 获草药与解锁旗标 -> 再次按确认结束对话并推进任务
	v_player.position = v_guide.position + Vector2(0.0, -12.0)
	await _step_physics_frames(tree, 4)
	rt.input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
	rt.input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
	assert_true(rt.dialogue.is_active(), "首次按确认开启向导对话后首句应保留，不得同帧跳过")
	assert_eq(rt.focus.get_active_context(), &"dialogue", "对话期间焦点上下文应为 &" + "dialogue")
	assert_eq(rt.world_state.get_item_count("base:herb"), 1, "对话进入动作应发放草药")
	assert_true(bool(rt.world_state.get_flag("cave_unlocked", false)), "对话应解锁洞穴出口")
	rt.input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
	rt.input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
	assert_false(rt.dialogue.is_active(), "再次按确认键应经统一输入推进并结束对话")
	assert_eq(rt.focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT, "结束对话后应恢复探索焦点")
	var q1 := rt.quest_runner.dispatch_event("talked_guide")
	assert_true(bool(q1.get("ok", false)), "推进任务至 investigating")
	assert_eq(rt.quest_runner.get_stage("base:cave_survey"), "investigating", "任务应位于 investigating")

	# 5. 再次走入 MapPortal2D -> 切入横版洞穴
	v_player.position = v_portal.position
	await _step_physics_frames(tree, 4)
	assert_eq(pending_exit.size(), 1, "解锁后走入传送口应产出切图请求")
	var exit_req := pending_exit[0]
	assert_eq(exit_req.target_map_id, "base:cave", "切图目标应为 base:cave")
	assert_error_code(
		await rt.exploration.enter_map(exit_req.target_map_id, exit_req.entry_id, exit_req.placement, exit_req.mode_override, exit_req.fade_duration_sec),
		OK,
		"经传送口进入横版洞穴应成功"
	)
	assert_true(rt.exploration.get_active_mode() is SideScrollExplorationMode, "洞穴应自动以横版模式运行")

	# 6. 在洞穴走入 EncounterZone2D -> 战斗胜利统一结算 -> 返回洞穴不原地重开战 -> 完成任务 -> 存读档重启恢复
	var cave := rt.exploration.get_active_room()
	var c_player := cave.get_node("Player") as CharacterBody2D
	var c_zone := cave.get_node("BatZone") as EncounterZone2D
	await _step_physics_frames(tree, 3)

	c_player.position = c_zone.position
	await _step_physics_frames(tree, 4)
	assert_eq(encounter_count[0], 1, "进入洞穴遭遇区应触发 1 次战斗")
	var sess := rt.battle.get_active_session() as BulletTurnBattleSession
	assert_true(sess != null, "应已进入战斗")
	assert_error_code(sess.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK, "击败洞穴蝙蝠")
	assert_true(rt.battle.poll_completion(), "应完成战果结算")
	assert_false(rt.exploration.is_suspended(), "战后应返回洞穴")
	await _step_physics_frames(tree, 6)
	assert_eq(encounter_count[0], 1, "返回洞穴原地停留不得再次开战")

	var q2 := rt.quest_runner.dispatch_event("cave_cleared")
	assert_true(bool(q2.get("ok", false)), "完成洞穴调查任务")
	assert_eq(rt.quest_runner.get_stage("base:cave_survey"), "completed", "任务应进入 completed")
	assert_true(rt.save_repository.save_slot("slot_e2e", rt.world_state, rt.quest_runner, rt.content_registry).ok, "保存进度")

	rt.queue_free()
	await tree.process_frame
	await tree.process_frame

	var rt2 := GameRuntime.new()
	host.add_child(rt2)
	var cfg2 := RuntimeBootConfig.new()
	cfg2.base_definitions = compiled.get_base_definitions_copy()
	cfg2.save_dir = save_dir
	assert_error_code(rt2.boot(cfg2), OK, "重启后重建 GameRuntime")
	assert_true(rt2.save_repository.load_slot("slot_e2e", rt2.world_state, rt2.quest_runner, rt2.content_registry).ok, "重启读档应成功")
	assert_eq(rt2.world_state.get_location().map_id, "base:cave", "读档应恢复洞穴地图位置")
	assert_eq(rt2.quest_runner.get_stage("base:cave_survey"), "completed", "读档应恢复任务完成态")
	assert_eq(rt2.world_state.get_item_count("base:herb"), 1, "读档应恢复草药道具")
	assert_eq(rt2.world_state.get_item_count("currency:gold"), 9, "读档应恢复战斗金币")
	assert_eq(rt2.world_state.get_character("base:hero").xp, 12, "读档应恢复战斗经验")


func test_manual_wiring_without_bind_helper_and_plain_node2d_optionality() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var host := _make_host("ManualWiringHost")

	# 普通 Node2D 房间（无 RoomSettings、不调用 bind_room_triggers）：仅手工连接信号
	var room := Node2D.new()
	room.name = "PlainManualRoom"
	host.add_child(room)

	# 静态墙体紧挨传送口与遭遇区，验证独立模式下 StaticBody2D 绝不误触发
	var wall := StaticBody2D.new()
	wall.name = "Wall"
	wall.position = Vector2(120.0, 0.0)
	wall.collision_layer = 1
	_attach_rect_shape(wall, Vector2(40.0, 40.0))
	room.add_child(wall)

	# 按指南第 3.1 节配置原生碰撞层：Layer 2 = 主角，Layer 3 = NPC，触发器仅检测 Layer 2
	var player := CharacterBody2D.new()
	player.name = "Player"
	player.position = Vector2(0.0, 0.0)
	player.collision_layer = 2
	player.collision_mask = 1
	_attach_rect_shape(player, Vector2(16.0, 16.0))
	room.add_child(player)

	var villager := CharacterBody2D.new()
	villager.name = "VillagerNpc"
	villager.position = Vector2(-60.0, 0.0)
	villager.collision_layer = 4
	villager.collision_mask = 1
	_attach_rect_shape(villager, Vector2(16.0, 16.0))
	room.add_child(villager)

	var portal := MapPortal2D.new()
	portal.name = "ManualPortal"
	portal.position = Vector2(120.0, 0.0)
	portal.target_map_id = "base:next"
	portal.target_entry_id = "west"
	portal.collision_layer = 0
	portal.collision_mask = 2
	_attach_rect_shape(portal, Vector2(24.0, 24.0))
	room.add_child(portal)

	var zone := EncounterZone2D.new()
	zone.name = "ManualZone"
	zone.position = Vector2(60.0, 0.0)
	zone.encounter_id = "base:manual_enc"
	zone.trigger_policy = EncounterZone2D.TriggerPolicy.REARM_ON_EXIT
	zone.collision_layer = 0
	zone.collision_mask = 2
	_attach_rect_shape(zone, Vector2(24.0, 24.0))
	room.add_child(zone)

	var once_zone := EncounterZone2D.new()
	once_zone.name = "ManualOnceZone"
	once_zone.position = Vector2(180.0, 0.0)
	once_zone.encounter_id = "base:manual_once"
	once_zone.trigger_policy = EncounterZone2D.TriggerPolicy.ONCE_PER_INSTANCE
	once_zone.collision_layer = 0
	once_zone.collision_mask = 2
	_attach_rect_shape(once_zone, Vector2(24.0, 24.0))
	room.add_child(once_zone)

	# 交互标记：空 ID 安全返回空，显式导出字段覆盖 extra_payload 同名键
	var empty_marker := InteractableMarker2D.new()
	room.add_child(empty_marker)
	assert_eq(empty_marker.get_interactable_id(), "", "未填 interactable_id 时应安全返回空字符串")

	var rich_marker := InteractableMarker2D.new()
	rich_marker.interactable_id = "chest_1"
	rich_marker.display_name = "木箱"
	rich_marker.dialogue_id = "base:chest_dlg"
	rich_marker.dialogue_cue = "open"
	rich_marker.quest_event_id = "opened_chest"
	rich_marker.extra_payload = {"dialogue_id": "ignored", "tier": 2}
	room.add_child(rich_marker)
	assert_true(rich_marker.is_in_group(ExplorationMode.INTERACTABLE_GROUP), "入树后应自动加入交互分组")
	var payload := rich_marker.get_interactable_payload()
	assert_eq(String(payload["dialogue_id"]), "base:chest_dlg", "显式导出 dialogue_id 应优先于 extra_payload")
	assert_eq(String(payload["dialogue_cue"]), "open", "应写入 dialogue_cue")
	assert_eq(String(payload["quest_event_id"]), "opened_chest", "应写入 quest_event_id")
	assert_eq(int(payload["tier"]), 2, "应保留 extra_payload 中其他纯 JSON 字段")

	var portal_hits: Array[MapExitRequest] = []
	var zone_hits: Array[EncounterTrigger] = []
	var once_hits: Array[EncounterTrigger] = []
	portal.exit_triggered.connect(func(req: MapExitRequest) -> void:
		portal_hits.append(req)
	)
	zone.encounter_triggered.connect(func(trig: EncounterTrigger) -> void:
		zone_hits.append(trig)
	)
	once_zone.encounter_triggered.connect(func(trig: EncounterTrigger) -> void:
		once_hits.append(trig)
	)

	await _step_physics_frames(tree, 4)
	assert_eq(portal_hits.size(), 0, "重叠的 StaticBody2D 墙体绝不得触发独立 MapPortal2D")
	assert_eq(zone_hits.size(), 0, "未进入前独立 EncounterZone2D 不得触发")

	# CharacterBody2D 类型 NPC 走过独立手工接线的传送口、重复遭遇与一次性遭遇区域，均不得误触发或消耗
	villager.position = portal.position
	await _step_physics_frames(tree, 4)
	villager.position = zone.position
	await _step_physics_frames(tree, 4)
	villager.position = once_zone.position
	await _step_physics_frames(tree, 4)
	assert_eq(portal_hits.size(), 0, "手工接线配置原生碰撞层后 NPC 绝不得触发 MapPortal2D")
	assert_eq(zone_hits.size(), 0, "手工接线配置原生碰撞层后 NPC 绝不得触发 EncounterZone2D")
	assert_eq(once_hits.size(), 0, "手工接线配置原生碰撞层后 NPC 绝不得触发 ONCE_PER_INSTANCE 遭遇")
	assert_false(once_zone.is_disarmed(), "NPC 进入后 ONCE_PER_INSTANCE 绝不得被提前消耗")

	# 独立手工接线场景下，房间 process_mode=DISABLED 挂起与恢复同样不得导致原地重触发
	player.position = zone.position
	await _step_physics_frames(tree, 4)
	assert_eq(zone_hits.size(), 1, "手工接线 EncounterZone2D 应正常触发 1 次")
	room.process_mode = Node.PROCESS_MODE_DISABLED
	await _step_physics_frames(tree, 3)
	room.process_mode = Node.PROCESS_MODE_INHERIT
	await _step_physics_frames(tree, 4)
	assert_eq(zone_hits.size(), 1, "手工接线模式挂起恢复后原地停留仍不重触发")

	# 真正走出并走入传送口与一次性遭遇区
	player.position = Vector2(0.0, 0.0)
	await _step_physics_frames(tree, 4)
	assert_false(zone.is_disarmed(), "手工接线模式真正走出后应重新武装")
	player.position = portal.position
	await _step_physics_frames(tree, 4)
	assert_eq(portal_hits.size(), 1, "手工接线 MapPortal2D 应触发 1 次")
	assert_eq(portal_hits[0].target_map_id, "base:next", "目标地图应匹配")
	assert_eq(portal_hits[0].entry_id, "west", "目标入口应匹配")
	player.position = once_zone.position
	await _step_physics_frames(tree, 4)
	assert_eq(once_hits.size(), 1, "NPC 未消耗后主角进入手工接线 ONCE_PER_INSTANCE 仍应正常触发 1 次")
	assert_true(once_zone.is_disarmed(), "主角触发 ONCE_PER_INSTANCE 后应进入已消耗态")


func test_spawn_position_stale_overlap_and_bidirectional_portals() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	for fade in [0.0, 0.08]:
		var label := "zero_fade" if fade == 0.0 else "non_zero_fade"
		var host := _make_host("SpawnStaleOverlap_%s" % label)
		var rt := GameRuntime.new()
		host.add_child(rt)
		var cfg := RuntimeBootConfig.new()
		cfg.save_dir = _make_temp_abs_dir("spawn_stale_%s" % label)
		assert_error_code(rt.boot(cfg), OK, "%s：启动 GameRuntime 应成功" % label)

		# 两张双向互通房间：场景内 Player 初始坐标 (0,0) 与门/遭遇区重叠，正式入口 default 在 (288,0)
		var room_a := _build_spawn_overlap_portal_room_scene("base:room_b", Vector2(288.0, 0.0), "base:once_a")
		var room_b := _build_spawn_overlap_portal_room_scene("base:room_a", Vector2(288.0, 0.0), "base:once_b")
		assert_error_code(rt.exploration.register_map("base:room_a", room_a), OK, "%s：注册房间 A" % label)
		assert_error_code(rt.exploration.register_map("base:room_b", room_b), OK, "%s：注册房间 B" % label)

		rt.exploration.map_entered.connect(func(_mid: String, _m: StringName, entered_room: Node) -> void:
			AuthoringRuntimeHelper.bind_room_triggers(entered_room, rt.exploration)
		)

		var exit_targets: Array[String] = []
		var enc_ids: Array[String] = []
		var auto_transition := [false]
		rt.exploration.map_exit_requested.connect(func(req: MapExitRequest) -> void:
			exit_targets.append(req.target_map_id)
			if auto_transition[0] and exit_targets.size() <= 5:
				rt.exploration.enter_map(req.target_map_id, req.entry_id, {}, &"", fade)
		)
		rt.exploration.encounter_requested.connect(func(trig: EncounterTrigger) -> void:
			enc_ids.append(trig.encounter_id)
		)

		# 1. 进入房间 A，不做任何输入等待物理步进：绝不误触发传送或消耗一次性遭遇
		assert_error_code(await rt.exploration.enter_map("base:room_a", "default", {}, &"", fade), OK, "%s：进房 A" % label)
		var rm_a := rt.exploration.get_active_room()
		var player_a := rm_a.get_node("Player") as CharacterBody2D
		var zone_a := rm_a.get_node("OriginOnceZone") as EncounterZone2D
		assert_true(player_a.global_position.is_equal_approx(Vector2(288.0, 0.0)), "%s：主角应位于正式出生点 (288,0)" % label)
		await _step_physics_frames(tree, 6)
		assert_eq(exit_targets.size(), 0, "%s：初始重叠但正式出生点在区外时，出口绝不得误触发" % label)
		assert_eq(enc_ids.size(), 0, "%s：初始重叠但正式出生点在区外时，遭遇绝不得误触发" % label)
		assert_false(zone_a.is_disarmed(), "%s：ONCE_PER_INSTANCE 绝不得被过期物理事件提前消耗" % label)

		# 2. 主角真正走入 (0,0) 触发区（先关闭自动切图）：ONCE_PER_INSTANCE 与出口均应正常触发 1 次
		player_a.position = Vector2(0.0, 0.0)
		await _step_physics_frames(tree, 5)
		assert_eq(enc_ids.size(), 1, "%s：主角真正走入区域后 ONCE_PER_INSTANCE 应正常触发 1 次" % label)
		assert_eq(enc_ids[0], "base:once_a", "%s：遭遇 ID 应为 base:once_a" % label)
		assert_true(zone_a.is_disarmed(), "%s：ONCE_PER_INSTANCE 触发后应置为已消耗" % label)
		assert_eq(exit_targets.size(), 1, "%s：主角真正走入出口后应触发 1 次切图请求" % label)
		assert_eq(exit_targets[0], "base:room_b", "%s：首次切图目标应为 base:room_b" % label)

		# 3. 走出再走入并开启真实双向切图：切入房间 B 后停在 (288,0)，绝不得因过期重叠自动弹回房间 A
		player_a.position = Vector2(140.0, 0.0)
		await _step_physics_frames(tree, 4)
		auto_transition[0] = true
		player_a.position = Vector2(0.0, 0.0)
		await _step_physics_frames(tree, 6)
		if fade > 0.0:
			await tree.create_timer(fade * 2.5).timeout
			await _step_physics_frames(tree, 6)
		assert_eq(exit_targets.size(), 2, "%s：双向门切入房间 B 后绝不得因过期重叠自动弹回房间 A" % label)
		assert_eq(rt.exploration.get_active_map_id(), "base:room_b", "%s：应稳定停留在房间 B" % label)

		var rm_b := rt.exploration.get_active_room()
		var player_b := rm_b.get_node("Player") as CharacterBody2D
		var zone_b := rm_b.get_node("OriginOnceZone") as EncounterZone2D
		assert_true(player_b.global_position.is_equal_approx(Vector2(288.0, 0.0)), "%s：房间 B 主角应位于正式出生点" % label)
		assert_false(zone_b.is_disarmed(), "%s：房间 B 的一次性遭遇不得被过期物理事件消耗" % label)

		# 4. 主动从房间 B 走回 (0,0) 传送门：应正常切回房间 A 且再次稳定停留
		player_b.position = Vector2(0.0, 0.0)
		await _step_physics_frames(tree, 6)
		if fade > 0.0:
			await tree.create_timer(fade * 2.5).timeout
			await _step_physics_frames(tree, 6)
		assert_eq(exit_targets.size(), 3, "%s：主动从 B 返回 A 应仅产生第 3 次切图且不再自动弹回" % label)
		assert_eq(rt.exploration.get_active_map_id(), "base:room_a", "%s：应稳定停留在房间 A" % label)

		host.queue_free()
		await tree.process_frame
		await tree.process_frame


func test_r1_fade_window_freed_body_control_gates_and_same_frame_resume() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var host := _make_host("R1RegressionHost")
	var ext_rooms := Node2D.new()
	ext_rooms.name = "ExternalRooms"
	host.add_child(ext_rooms)

	var rt := GameRuntime.new()
	host.add_child(rt)

	var enemy := EnemyResource.new()
	enemy.id = "guard_slime"
	enemy.max_hp = 5
	var enc := EncounterResource.new()
	enc.id = "base:fade_enc"
	enc.enemies = [enemy]
	var enc_bad_mode := EncounterResource.new()
	enc_bad_mode.id = "base:bad_mode_enc"
	enc_bad_mode.battle_mode_id = &"nonexistent_mode"
	enc_bad_mode.enemies = [enemy]
	var hero := CharacterResource.new()
	hero.id = "base:hero"
	hero.max_hp = 20
	var bundle := ContentBundleResource.new()
	bundle.characters = [hero]
	bundle.encounters = [enc, enc_bad_mode]
	var compiled := bundle.compile()
	assert_true(compiled.ok, "R1 回归内容束应编译通过")

	var cfg := RuntimeBootConfig.new()
	cfg.base_definitions = compiled.get_base_definitions_copy()
	cfg.save_dir = _make_temp_abs_dir("r1_reg_save")
	cfg.rooms_container = ext_rooms
	assert_error_code(rt.boot(cfg), OK, "启动外部容器 GameRuntime 应成功")
	var hero_rec := AuthoringRuntimeHelper.build_character_record(rt.content_registry, "base:hero")
	assert_error_code(rt.world_state.upsert_character(hero_rec), OK, "写入主角")
	assert_error_code(rt.world_state.set_party_order(PackedStringArray(["base:hero"])), OK, "入队主角")

	var fade_room_scene := _build_r1_fade_and_npc_room_scene()
	assert_error_code(rt.exploration.register_map("base:fade_room", fade_room_scene), OK, "注册淡入回归房")
	rt.exploration.map_entered.connect(func(_mid: String, _m: StringName, entered_room: Node) -> void:
		AuthoringRuntimeHelper.bind_room_triggers(entered_room, rt.exploration)
	)

	var enc_events: Array[EncounterTrigger] = []
	var exit_events: Array[MapExitRequest] = []
	rt.exploration.encounter_requested.connect(func(trig: EncounterTrigger) -> void:
		enc_events.append(trig)
		if trig.encounter_id == "base:bad_mode_enc":
			# 0 物理帧内完成 suspend -> start_battle 失败 -> 同步 resume
			var bad_req := AuthoringRuntimeHelper.build_battle_request(rt.content_registry, "base:bad_mode_enc")
			if bad_req != null:
				rt.gameplay_flow.start_encounter(bad_req)
	)
	rt.exploration.map_exit_requested.connect(func(req: MapExitRequest) -> void:
		exit_events.append(req)
	)

	# 1. B-1：带真实淡入时长（fade_duration_sec = 0.08）进房，房内静止 NPC 恰好重叠 ONCE 遭遇区与传送口
	var fade_err: Error = await rt.exploration.enter_map("base:fade_room", "default", {}, &"", 0.08)
	assert_error_code(fade_err, OK, "带淡入进房应成功")
	var room := rt.exploration.get_active_room()
	var player := room.get_node("Player") as CharacterBody2D
	var zone_once := room.get_node("OnceZone") as EncounterZone2D
	var zone_bad := room.get_node("ZeroFrameZone") as EncounterZone2D
	var portal := room.get_node("NpcPortal") as MapPortal2D
	var bad_marker := room.get_node("BadPayloadMarker") as InteractableMarker2D
	await _step_physics_frames(tree, 3)

	assert_false(zone_once.is_disarmed(), "B-1：淡入未绑定窗口内 NPC 绝不得提前消耗 ONCE 遭遇区")
	assert_eq(enc_events.size(), 0, "B-1：淡入窗口内不得产生误触发")
	assert_eq(exit_events.size(), 0, "B-1：淡入窗口内 NPC 不得锁死传送口")

	# 2. B-3：菜单焦点占用、切后台、外部容器下 runtime 临时离树期间，均不得误触发或白白消耗 ONCE 遭遇
	var menu_owner := Node.new()
	host.add_child(menu_owner)
	var menu_token := rt.focus.push_context(&"menu", menu_owner)
	assert_true(menu_token > 0, "压入菜单焦点应返回有效 token")
	player.position = zone_once.position
	await _step_physics_frames(tree, 4)
	assert_eq(enc_events.size(), 0, "B-3：菜单占用焦点时不得触发遭遇")
	assert_false(zone_once.is_disarmed(), "B-3：菜单占用焦点时不得白白消耗 ONCE 遭遇")
	assert_error_code(rt.focus.pop_token(menu_token), OK, "弹出菜单焦点")
	player.position = Vector2.ZERO
	await _step_physics_frames(tree, 4)

	rt.lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	player.position = zone_once.position
	await _step_physics_frames(tree, 4)
	assert_eq(enc_events.size(), 0, "B-3：应用失焦后台态不得触发遭遇")
	assert_false(zone_once.is_disarmed(), "B-3：后台态不得白白消耗 ONCE 遭遇")
	rt.lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	player.position = Vector2.ZERO
	await _step_physics_frames(tree, 4)

	host.remove_child(rt)
	player.position = zone_once.position
	await _step_physics_frames(tree, 4)
	assert_eq(enc_events.size(), 0, "B-3：GameRuntime 临时离树时不得触发遭遇")
	assert_false(zone_once.is_disarmed(), "B-3：GameRuntime 离树时不得白白消耗 ONCE 遭遇")
	host.add_child(rt)
	player.position = Vector2.ZERO
	await _step_physics_frames(tree, 4)

	# 恢复正常可操控态后，主角走入此前有 NPC 重叠的传送口与 ONCE 遭遇区均应正常触发
	player.position = portal.position
	await _step_physics_frames(tree, 4)
	assert_eq(exit_events.size(), 1, "B-1：NPC 重叠淡入后主角进入传送口仍应正常触发")
	player.position = Vector2.ZERO
	await _step_physics_frames(tree, 3)

	# B-2 回调重入：本地信号回调将 enabled=false 时，不得继续向 ExplorationRunner 转发
	var block_once := [true]
	zone_once.encounter_triggered.connect(func(_t: EncounterTrigger) -> void:
		if block_once[0]:
			block_once[0] = false
			zone_once.enabled = false
	)
	player.position = zone_once.position
	await _step_physics_frames(tree, 4)
	assert_false(block_once[0], "B-2：本地信号回调应实际执行")
	assert_true(zone_once.is_disarmed(), "B-2：触发后组件应置为已锁定态")
	assert_eq(enc_events.size(), 0, "B-2：本地信号回调禁用组件后不得继续转发给 ExplorationRunner")
	zone_once.enabled = true

	# 3. 0 物理帧内完成 suspend -> start_battle 失败 -> 同步 resume：原地停留绝不刷屏，真正走出再进可重触发
	player.position = Vector2.ZERO
	await _step_physics_frames(tree, 3)
	player.position = zone_bad.position
	await _step_physics_frames(tree, 6)
	assert_eq(enc_events.size(), 1, "0 物理帧同帧挂起+恢复后原地停留多帧必须仅触发 1 次，绝不原地刷屏")
	assert_false(rt.exploration.is_suspended(), "开战失败后房间应已同步恢复")
	player.position = Vector2.ZERO
	await _step_physics_frames(tree, 4)
	assert_false(zone_bad.is_disarmed(), "真正走出后 REARM_ON_EXIT 应重新武装")
	player.position = zone_bad.position
	await _step_physics_frames(tree, 4)
	assert_eq(enc_events.size(), 2, "真正走出再进后应再次触发 1 次")

	# 4. B-2 延迟信号前同步 free() 物体：进入物理步进排入延迟回调后在帧末刷新前同步 free()，零类型错误
	var temp_zone := EncounterZone2D.new()
	temp_zone.position = Vector2(-200.0, 0.0)
	temp_zone.encounter_id = "base:fade_enc"
	_attach_rect_shape(temp_zone, Vector2(24.0, 24.0))
	var temp_hits := [0]
	temp_zone.encounter_triggered.connect(func(_t: EncounterTrigger) -> void:
		temp_hits[0] += 1
	)
	host.add_child(temp_zone)
	var temp_body := CharacterBody2D.new()
	temp_body.position = Vector2(-200.0, 0.0)
	_attach_rect_shape(temp_body, Vector2(16.0, 16.0))
	host.add_child(temp_body)
	await tree.physics_frame
	temp_body.free()
	await tree.process_frame
	await tree.process_frame
	assert_eq(temp_hits[0], 0, "B-2：延迟回调刷新前同步 free() 物体时必须安全忽略且零运行时类型报错")

	# 5. 非法非 JSON InteractableMarker2D.extra_payload 须由 L3 交互探测严格拒收
	var bogus_node := Node.new()
	host.add_child(bogus_node)
	bad_marker.extra_payload = {"bad_ref": bogus_node}
	player.position = bad_marker.position
	await _step_physics_frames(tree, 2)
	var probe := rt.exploration.get_active_mode().probe_interaction()
	assert_false(bool(probe.get("found", false)), "包含非 JSON 对象引用的 InteractableMarker2D 载荷须被 L3 拒收")

	# 6. B-2-1：本地信号回调内排删触发器与手工连接 MapPortal2D.exit_triggered 同步切图（fade=0.0），安全短路返回零报错
	var self_free_zone := EncounterZone2D.new()
	self_free_zone.position = Vector2(-280.0, 0.0)
	self_free_zone.encounter_id = "base:fade_enc"
	_attach_rect_shape(self_free_zone, Vector2(24.0, 24.0))
	var freed_in_cb := [false]
	self_free_zone.encounter_triggered.connect(func(_t: EncounterTrigger) -> void:
		freed_in_cb[0] = true
		self_free_zone.queue_free()
	)
	host.add_child(self_free_zone)
	var mover := CharacterBody2D.new()
	mover.position = Vector2(-280.0, 0.0)
	_attach_rect_shape(mover, Vector2(16.0, 16.0))
	host.add_child(mover)
	await _step_physics_frames(tree, 4)
	assert_true(freed_in_cb[0], "B-2-1：遭遇回调应实际执行并排删触发器")
	assert_false(is_instance_valid(self_free_zone), "B-2-1：排删的触发器应在帧末正常释放")

	# 手工连接 MapPortal2D.exit_triggered 并在回调中同步切图（fade=0.0 触发旧房同步释放）
	var sync_dest_scene := _build_plain_room_with_interactable_scene("base:sync_dest_npc")
	assert_error_code(rt.exploration.register_map("base:sync_dest", sync_dest_scene), OK, "注册同步切图目标房")
	var sync_portal_entered := [false]
	portal.exit_triggered.connect(func(req: MapExitRequest) -> void:
		sync_portal_entered[0] = true
		rt.exploration.enter_map("base:sync_dest", req.entry_id, {}, &"", 0.0)
	)
	player.position = Vector2.ZERO
	await _step_physics_frames(tree, 4)
	player.position = portal.position
	await _step_physics_frames(tree, 4)
	assert_true(sync_portal_entered[0], "B-2-1：手工连接 MapPortal2D.exit_triggered 回调应触发")
	assert_eq(rt.exploration.get_active_map_id(), "base:sync_dest", "B-2-1：同步切图后应安全进入目标房且旧房触发器零 UAF 报错")


func _build_spawn_overlap_portal_room_scene(
	target_map_id: String,
	entry_pos: Vector2,
	enc_id: String
) -> PackedScene:
	var root := RoomSettings.new()
	root.name = "SpawnOverlapRoom"

	var player := CharacterBody2D.new()
	player.name = "Player"
	player.position = Vector2(0.0, 0.0)
	_attach_rect_shape(player, Vector2(16.0, 16.0))
	root.add_child(player)

	var entries := Node2D.new()
	entries.name = "Entries"
	root.add_child(entries)
	var def_marker := Marker2D.new()
	def_marker.name = "default"
	def_marker.position = entry_pos
	entries.add_child(def_marker)

	var portal := MapPortal2D.new()
	portal.name = "OriginPortal"
	portal.position = Vector2(0.0, 0.0)
	portal.target_map_id = target_map_id
	portal.target_entry_id = "default"
	_attach_rect_shape(portal, Vector2(24.0, 24.0))
	root.add_child(portal)

	var zone := EncounterZone2D.new()
	zone.name = "OriginOnceZone"
	zone.position = Vector2(0.0, 0.0)
	zone.encounter_id = enc_id
	zone.trigger_policy = EncounterZone2D.TriggerPolicy.ONCE_PER_INSTANCE
	_attach_rect_shape(zone, Vector2(24.0, 24.0))
	root.add_child(zone)

	_set_owner_recursive(root, root)
	var packed := PackedScene.new()
	packed.pack(root)
	root.free()
	return packed


func _build_r1_fade_and_npc_room_scene() -> PackedScene:
	var root := RoomSettings.new()
	root.name = "R1FadeRoom"

	var player := CharacterBody2D.new()
	player.name = "Player"
	_attach_rect_shape(player, Vector2(16.0, 16.0))
	root.add_child(player)

	var entries := Node2D.new()
	entries.name = "Entries"
	root.add_child(entries)
	var def_marker := Marker2D.new()
	def_marker.name = "default"
	def_marker.position = Vector2(0.0, 0.0)
	entries.add_child(def_marker)

	# 静止 NPC 重叠在 OnceZone 与 NpcPortal 上，测试淡入期间不会提前锁死触发器
	var npc1 := CharacterBody2D.new()
	npc1.name = "StandingNpcZone"
	npc1.position = Vector2(90.0, 0.0)
	_attach_rect_shape(npc1, Vector2(16.0, 16.0))
	root.add_child(npc1)

	var npc2 := CharacterBody2D.new()
	npc2.name = "StandingNpcPortal"
	npc2.position = Vector2(180.0, 0.0)
	_attach_rect_shape(npc2, Vector2(16.0, 16.0))
	root.add_child(npc2)

	var once_zone := EncounterZone2D.new()
	once_zone.name = "OnceZone"
	once_zone.position = Vector2(90.0, 0.0)
	once_zone.encounter_id = "base:fade_enc"
	once_zone.trigger_policy = EncounterZone2D.TriggerPolicy.ONCE_PER_INSTANCE
	_attach_rect_shape(once_zone, Vector2(28.0, 28.0))
	root.add_child(once_zone)

	var portal := MapPortal2D.new()
	portal.name = "NpcPortal"
	portal.position = Vector2(180.0, 0.0)
	portal.target_map_id = "base:fade_room"
	portal.target_entry_id = "default"
	_attach_rect_shape(portal, Vector2(28.0, 28.0))
	root.add_child(portal)

	var zero_zone := EncounterZone2D.new()
	zero_zone.name = "ZeroFrameZone"
	zero_zone.position = Vector2(270.0, 0.0)
	zero_zone.encounter_id = "base:bad_mode_enc"
	zero_zone.trigger_policy = EncounterZone2D.TriggerPolicy.REARM_ON_EXIT
	_attach_rect_shape(zero_zone, Vector2(28.0, 28.0))
	root.add_child(zero_zone)

	var bad_marker := InteractableMarker2D.new()
	bad_marker.name = "BadPayloadMarker"
	bad_marker.position = Vector2(0.0, 120.0)
	bad_marker.interactable_id = "bad_marker"
	root.add_child(bad_marker)

	_set_owner_recursive(root, root)
	var packed := PackedScene.new()
	packed.pack(root)
	root.free()
	return packed


func _build_encounter_test_room_scene() -> PackedScene:
	var root := RoomSettings.new()
	root.name = "EncounterArenaRoom"

	var player := CharacterBody2D.new()
	player.name = "Player"
	_attach_rect_shape(player, Vector2(16.0, 16.0))
	root.add_child(player)

	var npc := CharacterBody2D.new()
	npc.name = "NpcBody"
	npc.position = Vector2(-120.0, 0.0)
	_attach_rect_shape(npc, Vector2(16.0, 16.0))
	root.add_child(npc)

	var entries := Node2D.new()
	entries.name = "Entries"
	root.add_child(entries)
	var def_marker := Marker2D.new()
	def_marker.name = "default"
	def_marker.position = Vector2(0.0, 0.0)
	entries.add_child(def_marker)

	var z_rearm := EncounterZone2D.new()
	z_rearm.name = "ZoneRearm"
	z_rearm.position = Vector2(80.0, 0.0)
	z_rearm.encounter_id = "base:enc_rearm"
	z_rearm.trigger_policy = EncounterZone2D.TriggerPolicy.REARM_ON_EXIT
	_attach_rect_shape(z_rearm, Vector2(24.0, 24.0))
	root.add_child(z_rearm)

	var z_once := EncounterZone2D.new()
	z_once.name = "ZoneOnce"
	z_once.position = Vector2(160.0, 0.0)
	z_once.encounter_id = "base:enc_once"
	z_once.trigger_policy = EncounterZone2D.TriggerPolicy.ONCE_PER_INSTANCE
	_attach_rect_shape(z_once, Vector2(24.0, 24.0))
	root.add_child(z_once)

	var z_def := EncounterZone2D.new()
	z_def.name = "ZoneDefeat"
	z_def.position = Vector2(240.0, 0.0)
	z_def.encounter_id = "base:enc_defeat"
	z_def.trigger_policy = EncounterZone2D.TriggerPolicy.REARM_ON_EXIT
	_attach_rect_shape(z_def, Vector2(24.0, 24.0))
	root.add_child(z_def)

	_set_owner_recursive(root, root)
	var packed := PackedScene.new()
	packed.pack(root)
	root.free()
	return packed


func _build_plain_room_with_interactable_scene(interact_id: String) -> PackedScene:
	var root := Node2D.new()
	root.name = "SideScrollRoom"

	var player := CharacterBody2D.new()
	player.name = "Player"
	_attach_rect_shape(player, Vector2(16.0, 16.0))
	root.add_child(player)

	var entries := Node2D.new()
	entries.name = "Entries"
	root.add_child(entries)
	var def_marker := Marker2D.new()
	def_marker.name = "default"
	def_marker.position = Vector2(0.0, 0.0)
	entries.add_child(def_marker)

	var marker := InteractableMarker2D.new()
	marker.name = "SideNpc"
	marker.position = Vector2(16.0, 0.0)
	marker.interactable_id = interact_id
	root.add_child(marker)

	var z_side := EncounterZone2D.new()
	z_side.name = "SideZone"
	z_side.position = Vector2(100.0, 0.0)
	z_side.encounter_id = "base:enc_rearm"
	_attach_rect_shape(z_side, Vector2(24.0, 24.0))
	root.add_child(z_side)

	_set_owner_recursive(root, root)
	var packed := PackedScene.new()
	packed.pack(root)
	root.free()
	return packed


func _build_village_e2e_scene() -> PackedScene:
	var root := RoomSettings.new()
	root.name = "VillageRoom"
	root.use_camera_bounds = true
	root.camera_bounds = Rect2i(0, 0, 640, 360)

	var player := CharacterBody2D.new()
	player.name = "Player"
	_attach_rect_shape(player, Vector2(16.0, 16.0))
	root.add_child(player)

	var entries := Node2D.new()
	entries.name = "Entries"
	root.add_child(entries)
	var def_marker := Marker2D.new()
	def_marker.name = "default"
	def_marker.position = Vector2(0.0, 0.0)
	entries.add_child(def_marker)

	var guide := InteractableMarker2D.new()
	guide.name = "GuideMarker"
	guide.position = Vector2(0.0, 24.0)
	guide.interactable_id = "npc_guide"
	guide.display_name = "向导"
	guide.dialogue_id = "base:guide_intro"
	guide.dialogue_cue = "start"
	guide.quest_event_id = "talked_guide"
	root.add_child(guide)

	var portal := MapPortal2D.new()
	portal.name = "CavePortal"
	portal.position = Vector2(100.0, 0.0)
	portal.target_map_id = "base:cave"
	portal.target_entry_id = "default"
	_attach_rect_shape(portal, Vector2(24.0, 24.0))
	root.add_child(portal)

	_set_owner_recursive(root, root)
	var packed := PackedScene.new()
	packed.pack(root)
	root.free()
	return packed


func _build_cave_e2e_scene() -> PackedScene:
	var root := RoomSettings.new()
	root.name = "CaveRoom"
	root.use_camera_bounds = true
	root.camera_bounds = Rect2i(0, 0, 800, 360)

	var player := CharacterBody2D.new()
	player.name = "Player"
	_attach_rect_shape(player, Vector2(16.0, 16.0))
	root.add_child(player)

	var entries := Node2D.new()
	entries.name = "Entries"
	root.add_child(entries)
	var def_marker := Marker2D.new()
	def_marker.name = "default"
	def_marker.position = Vector2(0.0, 0.0)
	entries.add_child(def_marker)

	var bat_zone := EncounterZone2D.new()
	bat_zone.name = "BatZone"
	bat_zone.position = Vector2(110.0, 0.0)
	bat_zone.encounter_id = "base:cave_bat"
	bat_zone.trigger_policy = EncounterZone2D.TriggerPolicy.REARM_ON_EXIT
	_attach_rect_shape(bat_zone, Vector2(24.0, 24.0))
	root.add_child(bat_zone)

	_set_owner_recursive(root, root)
	var packed := PackedScene.new()
	packed.pack(root)
	root.free()
	return packed


static func _attach_rect_shape(parent: CollisionObject2D, size: Vector2) -> void:
	var shape_node := CollisionShape2D.new()
	shape_node.name = "CollisionShape2D"
	var rect := RectangleShape2D.new()
	rect.size = size
	shape_node.shape = rect
	parent.add_child(shape_node)


static func _set_owner_recursive(node: Node, owner_root: Node) -> void:
	for child in node.get_children():
		child.owner = owner_root
		_set_owner_recursive(child, owner_root)


static func _step_physics_frames(tree: SceneTree, count: int) -> void:
	for _i in range(count):
		await tree.physics_frame
	await tree.process_frame


func _make_host(node_name: String) -> Node2D:
	var tree := Engine.get_main_loop() as SceneTree
	var host := Node2D.new()
	host.name = node_name
	tree.root.add_child(host)
	_hosts.append(host)
	return host


func _make_temp_user_dir(tag: String) -> String:
	var rel := "user://test_%s_%d_%d" % [tag, Time.get_ticks_usec(), _tmp_dirs.size()]
	var abs_dir := ProjectSettings.globalize_path(rel)
	DirAccess.make_dir_recursive_absolute(abs_dir)
	_tmp_dirs.append(abs_dir)
	return rel


func _make_temp_abs_dir(tag: String) -> String:
	var abs_dir := ProjectSettings.globalize_path(
		"user://test_%s_%d_%d" % [tag, Time.get_ticks_usec(), _tmp_dirs.size()]
	)
	DirAccess.make_dir_recursive_absolute(abs_dir)
	_tmp_dirs.append(abs_dir)
	return abs_dir


static func _remove_tree(abs_dir: String) -> void:
	if not DirAccess.dir_exists_absolute(abs_dir):
		return
	var d := DirAccess.open(abs_dir)
	if d == null:
		return
	d.list_dir_begin()
	var name_item := d.get_next()
	while not name_item.is_empty():
		if name_item != "." and name_item != "..":
			var full := abs_dir.path_join(name_item)
			if d.current_is_dir():
				_remove_tree(full)
			else:
				DirAccess.remove_absolute(full)
		name_item = d.get_next()
	d.list_dir_end()
	DirAccess.remove_absolute(abs_dir)
