# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## Step 5B 批 1（第一方内容创作套件最小垂直闭环）无头测试套件。
## 覆盖真实 .tres/.tscn 落盘重读、单向编译、失败精准定位、菱形/循环子包、零可变状态污染与 GameRuntime 完整游玩闭环。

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


func test_tres_round_trip_and_full_vertical_gameplay_loop() -> void:
	var work_dir := _make_temp_user_dir("authoring_roundtrip")
	var save_dir := _make_temp_abs_dir("authoring_save")

	# 1. 构建全套强类型创作资源并落盘为真实 .tres 与 .tscn 文件
	var apple := ItemResource.new()
	apple.id = "base:healing_apple"
	apple.display_name = "回复苹果"
	apple.description = "在战斗中回复 12 点生命。"
	apple.category = "consumable"
	apple.tags = PackedStringArray(["food", "heal"])
	apple.usable_in_battle = true
	apple.heal_hp = 12
	apple.extra_battle_effects = {"flavor": "sweet"}
	apple.metadata = {"price": 15}
	var apple_path := work_dir + "/item_apple.tres"
	assert_error_code(ResourceSaver.save(apple, apple_path), OK, "保存苹果 ItemResource 应成功")

	var key_item := ItemResource.new()
	key_item.id = "base:village_key"
	key_item.display_name = "村庄钥匙"
	key_item.category = "key_item"
	key_item.usable_in_battle = false
	key_item.heal_hp = 99
	var key_path := work_dir + "/item_key.tres"
	assert_error_code(ResourceSaver.save(key_item, key_path), OK, "保存钥匙 ItemResource 应成功")

	var hero := CharacterResource.new()
	hero.id = "base:hero"
	hero.display_name = "旅人"
	hero.level = 2
	hero.xp = 5
	hero.max_hp = 30
	hero.initial_hp = 20
	hero.atk = 10
	hero.def = 2
	hero.extra_stats = {"luck": 3, "speed_bonus": 1.5}
	hero.equipment = {"charm": "base:village_key"}
	hero.tags = PackedStringArray(["protagonist"])
	var hero_path := work_dir + "/char_hero.tres"
	assert_error_code(ResourceSaver.save(hero, hero_path), OK, "保存主角 CharacterResource 应成功")

	var act_check := EnemyActResource.new()
	act_check.id = "check"
	act_check.label = "观察"
	act_check.spare_delta = 1
	act_check.response = "一只温和的草地史莱姆。"

	var slime := EnemyResource.new()
	slime.id = "slime_alpha"
	slime.display_name = "草地史莱姆"
	slime.max_hp = 6
	slime.initial_hp = -1
	slime.atk = 3
	slime.def = 1
	slime.exp_reward = 10
	slime.gold_reward = 7
	slime.can_spare = true
	slime.spare_threshold = 2
	slime.pattern_id = "rain"
	slime.acts = [act_check]
	slime.dialogue_lines = PackedStringArray(["咕噜噜！"])
	var slime_path := work_dir + "/enemy_slime.tres"
	assert_error_code(ResourceSaver.save(slime, slime_path), OK, "保存敌人 EnemyResource 应成功")

	# 构建带条件分支、进入动作与选项动作的声明式对话
	var cond_talked := ConditionResource.new()
	cond_talked.kind = ConditionResource.Kind.FLAG_EQUALS
	cond_talked.flag_id = "talked_elder"
	cond_talked.value_kind = ConditionResource.ValueKind.BOOL
	cond_talked.bool_value = true

	var act_give_apple := ActionCallResource.new()
	act_give_apple.kind = ActionCallResource.Kind.ADD_ITEM
	act_give_apple.item_id = "base:healing_apple"
	act_give_apple.amount = 2

	var cond_has_apple := ConditionResource.new()
	cond_has_apple.kind = ConditionResource.Kind.ITEM_AT_LEAST
	cond_has_apple.item_id = "base:healing_apple"
	cond_has_apple.min_count = 1

	var act_mark_talked := ActionCallResource.new()
	act_mark_talked.kind = ActionCallResource.Kind.SET_FLAG
	act_mark_talked.flag_id = "talked_elder"
	act_mark_talked.value_kind = ActionCallResource.ValueKind.BOOL
	act_mark_talked.bool_value = true

	var choice_accept := DialogueChoiceResource.new()
	choice_accept.text = "收下苹果并出发"
	choice_accept.next_node_id = "END"
	choice_accept.condition = cond_has_apple
	choice_accept.actions = [act_mark_talked]

	var node_entry := DialogueNodeResource.new()
	node_entry.node_id = "entry"
	node_entry.node_kind = DialogueNodeResource.NodeKind.BRANCH
	node_entry.branch_condition = cond_talked
	node_entry.then_node_id = "revisit"
	node_entry.else_node_id = "greet"

	var node_greet := DialogueNodeResource.new()
	node_greet.node_id = "greet"
	node_greet.node_kind = DialogueNodeResource.NodeKind.LINE
	node_greet.speaker = "长老"
	node_greet.text = "带上这些苹果，清理草地上的史莱姆吧。"
	node_greet.tags = PackedStringArray(["tutorial"])
	node_greet.actions = [act_give_apple]
	node_greet.choices = [choice_accept]

	var node_revisit := DialogueNodeResource.new()
	node_revisit.node_id = "revisit"
	node_revisit.node_kind = DialogueNodeResource.NodeKind.LINE
	node_revisit.speaker = "长老"
	node_revisit.text = "一路顺风！"
	node_revisit.next_node_id = "END"

	var dlg := DeclarativeDialogueResource.new()
	dlg.id = "base:elder_talk"
	dlg.nodes = [node_entry, node_greet, node_revisit]
	var dlg_path := work_dir + "/dlg_elder.tres"
	assert_error_code(ResourceSaver.save(dlg, dlg_path), OK, "保存对话 DeclarativeDialogueResource 应成功")

	# 构建带复合条件与房间状态写入动作的任务
	var cond_party_hero := ConditionResource.new()
	cond_party_hero.kind = ConditionResource.Kind.PARTY_HAS
	cond_party_hero.character_id = "base:hero"

	var cond_accept_all := ConditionResource.new()
	cond_accept_all.kind = ConditionResource.Kind.ALL
	cond_accept_all.sub_conditions = [cond_talked, cond_party_hero]

	var rule_accept := QuestRuleResource.new()
	rule_accept.rule_id = "r_accept"
	rule_accept.from_stage = "idle"
	rule_accept.event_id = "accept_meadow"
	rule_accept.to_stage = "accepted"
	rule_accept.condition = cond_accept_all

	var cond_cleared := ConditionResource.new()
	cond_cleared.kind = ConditionResource.Kind.FLAG_EQUALS
	cond_cleared.flag_id = "meadow_cleared"
	cond_cleared.value_kind = ConditionResource.ValueKind.BOOL
	cond_cleared.bool_value = true

	var act_room_open := ActionCallResource.new()
	act_room_open.kind = ActionCallResource.Kind.SET_ROOM_VALUE
	act_room_open.room_id = "base:meadow"
	act_room_open.room_key = "gate_open"
	act_room_open.value_kind = ActionCallResource.ValueKind.BOOL
	act_room_open.bool_value = true

	var rule_finish := QuestRuleResource.new()
	rule_finish.rule_id = "r_finish"
	rule_finish.from_stage = "accepted"
	rule_finish.event_id = "report_meadow"
	rule_finish.to_stage = "completed"
	rule_finish.condition = cond_cleared
	rule_finish.actions = [act_room_open]

	var quest := QuestResource.new()
	quest.id = "base:clear_meadow"
	quest.display_name = "清理草地"
	quest.description = "与长老对话并击败草地史莱姆。"
	quest.initial_stage = "idle"
	quest.stages = PackedStringArray(["idle", "accepted", "completed"])
	quest.rules = [rule_accept, rule_finish]
	var quest_path := work_dir + "/quest_meadow.tres"
	assert_error_code(ResourceSaver.save(quest, quest_path), OK, "保存任务 QuestResource 应成功")

	# 构建遭遇与音频流
	var battle_bgm := AudioStreamGenerator.new()
	var battle_bgm_path := work_dir + "/bgm_battle.tres"
	assert_error_code(ResourceSaver.save(battle_bgm, battle_bgm_path), OK, "保存战斗音乐流应成功")

	var act_set_cleared := ActionCallResource.new()
	act_set_cleared.kind = ActionCallResource.Kind.SET_FLAG
	act_set_cleared.flag_id = "meadow_cleared"
	act_set_cleared.value_kind = ActionCallResource.ValueKind.BOOL
	act_set_cleared.bool_value = true

	var encounter := EncounterResource.new()
	encounter.id = "base:meadow_slime"
	encounter.display_name = "草地遭遇战"
	encounter.allow_flee = true
	encounter.enemies = [ResourceLoader.load(slime_path) as EnemyResource]
	encounter.reward_actions = [act_set_cleared]
	encounter.bgm_id = &"bgm_meadow_battle"
	encounter.bgm_stream = ResourceLoader.load(battle_bgm_path) as AudioStream
	encounter.bgm_volume_db = -3.0
	encounter.metadata = {"zone": "meadow"}
	var enc_path := work_dir + "/enc_meadow.tres"
	assert_error_code(ResourceSaver.save(encounter, enc_path), OK, "保存遭遇 EncounterResource 应成功")

	# 构建挂有 RoomSettings 的真实 .tscn 房间场景与 MapEntryResource
	var room_bgm := AudioStreamGenerator.new()
	var room_bgm_path := work_dir + "/bgm_meadow.tres"
	assert_error_code(ResourceSaver.save(room_bgm, room_bgm_path), OK, "保存房间音乐流应成功")

	var room_scene := _build_room_settings_scene(
		Rect2i(0, 0, 640, 360),
		&"bgm_meadow",
		ResourceLoader.load(room_bgm_path) as AudioStream,
		Vector2(80.0, 64.0)
	)
	var room_scene_path := work_dir + "/room_meadow.tscn"
	assert_error_code(ResourceSaver.save(room_scene, room_scene_path), OK, "保存 RoomSettings 房间场景应成功")

	var map_entry := MapEntryResource.new()
	map_entry.map_id = "base:meadow"
	map_entry.display_name = "微风草地"
	map_entry.scene = ResourceLoader.load(room_scene_path) as PackedScene
	var map_entry_path := work_dir + "/map_meadow.tres"
	assert_error_code(ResourceSaver.save(map_entry, map_entry_path), OK, "保存 MapEntryResource 应成功")

	# 将钥匙放入子包以验证 included_bundles 真实落盘重读
	var sub_bundle := ContentBundleResource.new()
	sub_bundle.items = [ResourceLoader.load(key_path) as ItemResource]
	var sub_bundle_path := work_dir + "/bundle_sub.tres"
	assert_error_code(ResourceSaver.save(sub_bundle, sub_bundle_path), OK, "保存子内容束应成功")

	var root_bundle := ContentBundleResource.new()
	root_bundle.items = [ResourceLoader.load(apple_path) as ItemResource]
	root_bundle.characters = [ResourceLoader.load(hero_path) as CharacterResource]
	root_bundle.encounters = [ResourceLoader.load(enc_path) as EncounterResource]
	root_bundle.quests = [ResourceLoader.load(quest_path) as QuestResource]
	root_bundle.dialogues = [ResourceLoader.load(dlg_path) as DeclarativeDialogueResource]
	root_bundle.maps = [ResourceLoader.load(map_entry_path) as MapEntryResource]
	root_bundle.included_bundles = [ResourceLoader.load(sub_bundle_path) as ContentBundleResource]
	var bundle_path := work_dir + "/bundle_root.tres"
	assert_error_code(ResourceSaver.save(root_bundle, bundle_path), OK, "保存根 ContentBundleResource 应成功")

	# 2. 使用 CACHE_MODE_IGNORE 从磁盘彻底重新加载，验证 .tres 序列化保真
	var reloaded_res: Resource = ResourceLoader.load(bundle_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_true(reloaded_res is ContentBundleResource, "从磁盘重新加载应还原为 ContentBundleResource")
	var reloaded_bundle := reloaded_res as ContentBundleResource

	var catalog := ActionCatalog.new()
	catalog.register_builtin_actions()
	var compiled := reloaded_bundle.compile(catalog, true)
	assert_true(compiled.ok, "落盘重读后的内容束在 strict_references=true 下应编译通过")
	assert_error_code(compiled.error, OK, "编译成功 error 应为 OK")
	assert_eq(compiled.diagnostics.size(), 0, "编译成功不应有错误诊断")
	assert_eq(compiled.warnings.size(), 0, "全部跨类别引用均已声明，不应有告警")
	assert_true(compiled.bgm_streams.has(&"bgm_meadow_battle"), "应采集战斗 BGM 流映射")
	assert_true(compiled.room_scenes.has("base:meadow"), "应采集地图场景映射")

	# 3. 注入 GameRuntime 跑通 进房 -> 对话 -> 任务 -> 战斗与道具回复 -> 结算 -> 存读档重启恢复
	var host := _make_host("VerticalLoopHost")
	var rt := GameRuntime.new()
	host.add_child(rt)
	var cfg := RuntimeBootConfig.new()
	cfg.base_definitions = compiled.get_base_definitions_copy()
	cfg.save_dir = save_dir
	assert_error_code(rt.boot(cfg), OK, "使用编译产物启动 GameRuntime 应成功")
	assert_error_code(
		AuthoringRuntimeHelper.register_compiled_maps(rt.exploration, compiled),
		OK,
		"批量注册编译地图应成功"
	)

	var hero_rec := AuthoringRuntimeHelper.build_character_record(rt.content_registry, "base:hero")
	assert_true(hero_rec != null, "应从 ContentRegistry 构建主角 CharacterRecord")
	assert_eq(hero_rec.hp, 20, "主角初始 HP 应为 20")
	assert_eq(hero_rec.max_hp, 30, "主角最大 HP 应为 30")
	assert_eq(int(hero_rec.stats.get("atk", 0)), 10, "主角攻击力应为 10")
	assert_eq(int(hero_rec.stats.get("luck", 0)), 3, "主角附加属性 luck 应保留")
	assert_error_code(rt.world_state.upsert_character(hero_rec), OK, "写入主角记录应成功")
	assert_error_code(rt.world_state.set_party_order(PackedStringArray(["base:hero"])), OK, "入队主角应成功")

	# 进入 RoomSettings 房间，验证相机边界、自定义 actor_path 与房间 BGM
	var enter_err: Error = await rt.exploration.enter_map("base:meadow", "default", {}, &"", 0.0)
	assert_error_code(enter_err, OK, "进入 RoomSettings 房间应成功")
	assert_true(rt.camera.has_bounds(), "RoomSettings 应自动配置相机边界")
	assert_eq(rt.camera.get_bounds(), Rect2i(0, 0, 640, 360), "相机边界应与 RoomSettings 一致")
	assert_true(rt.camera.get_follow_target() != null, "相机应自动跟随自定义 actor_path 节点")
	assert_eq(String(rt.camera.get_follow_target().name), "HeroBody", "应解析 RoomSettings.actor_path 指向的 HeroBody")
	assert_eq(rt.audio.get_current_bgm_id(), &"bgm_meadow", "进入房间应自动播放 RoomSettings 配置的 BGM")

	# 跑通条件分支对话：首次进入 greet，获得 2 个苹果，选项设置 talked_elder=true
	assert_error_code(rt.dialogue.start_dialogue("base:elder_talk", "entry"), OK, "启动声明式对话应成功")
	var line := rt.dialogue.get_current_line()
	assert_true(line != null, "应停留在 greet 行")
	assert_eq(line.line_id, "greet", "初始未对话过应分支至 greet")
	assert_eq(rt.world_state.get_item_count("base:healing_apple"), 2, "进入动作应发放 2 个回复苹果")
	assert_eq(line.choices.size(), 1, "应展示 1 个选项")
	assert_true(bool(line.choices[0]["enabled"]), "持有苹果时选项应可用")
	assert_error_code(rt.dialogue.advance(0), OK, "选择选项应推进并结束对话")
	assert_false(rt.dialogue.is_active(), "对话应已结束")
	assert_true(bool(rt.world_state.get_flag("talked_elder", false)), "选项动作应设置 talked_elder")

	# 再次触发对话应走分支至 revisit
	assert_error_code(rt.dialogue.start_dialogue("base:elder_talk", "entry"), OK, "再次对话应成功")
	assert_eq(rt.dialogue.get_current_line().line_id, "revisit", "已对话后应分支至 revisit")
	assert_error_code(rt.dialogue.advance(-1), OK, "结束复访对话")

	# 推进任务第一阶段
	var q_accept := rt.quest_runner.dispatch_event("accept_meadow")
	assert_true(bool(q_accept.get("ok", false)), "触发接任务事件应成功")
	assert_eq(rt.quest_runner.get_stage("base:clear_meadow"), "accepted", "任务应进入 accepted 阶段")

	# 通过 AuthoringRuntimeHelper 组装 BattleRequest，验证自动推导战斗物品效果与 BGM 解析
	var req := AuthoringRuntimeHelper.build_battle_request(
		rt.content_registry,
		"base:meadow_slime",
		compiled.bgm_streams
	)
	assert_true(req != null, "应成功组装 BattleRequest")
	assert_true(req.item_effects.has("base:healing_apple"), "应自动从 ContentRegistry 推导可战斗物品")
	assert_false(req.item_effects.has("base:village_key"), "非战斗物品不得进入 BattleRequest.item_effects")
	assert_eq(int((req.item_effects["base:healing_apple"] as Dictionary).get("heal_hp", 0)), 12, "苹果回复量应为 12")
	assert_eq(req.bgm_id, &"bgm_meadow_battle", "战斗 BGM ID 应匹配遭遇配置")
	assert_true(req.bgm_stream != null, "战斗 BGM 音频流应从 compiled.bgm_streams 自动解析")

	# 开战 -> 先吃苹果回血 -> 走完弹幕回合 -> 攻击击败敌人 -> 统一结算并恢复房间与音乐
	assert_error_code(rt.gameplay_flow.start_encounter(req), OK, "开战应成功")
	assert_eq(rt.audio.get_current_bgm_id(), &"bgm_meadow_battle", "开战应切至战斗 BGM")
	var session := rt.battle.get_active_session() as BulletTurnBattleSession
	assert_true(session != null, "默认应进入 BulletTurnBattleSession")
	assert_error_code(
		session.submit_player_action(BulletTurnBattleSession.Command.ITEM, 0, "base:healing_apple"),
		OK,
		"战斗内使用回复苹果应成功"
	)
	assert_eq(session.get_phase(), BulletTurnBattleSession.Phase.ENEMY_DIALOGUE, "使用道具后应进入敌人对白阶段")
	assert_error_code(session.advance_dialogue(), OK, "推进敌人对白应进入弹幕阶段")
	assert_eq(session.get_phase(), BulletTurnBattleSession.Phase.BULLET_PHASE, "推进对白后应进入弹幕阶段")
	# 推进弹幕阶段结束回到下一玩家回合
	for _step in range(180):
		rt.battle.step_physics(0.05)
		if session.get_phase() == BulletTurnBattleSession.Phase.PLAYER_MENU:
			break
	assert_eq(session.get_phase(), BulletTurnBattleSession.Phase.PLAYER_MENU, "弹幕回合结束后应回到玩家菜单")
	assert_error_code(
		session.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0),
		OK,
		"攻击击败 6 HP 史莱姆应成功"
	)
	assert_true(rt.battle.poll_completion(), "应完成单次战斗结算")
	assert_false(rt.exploration.is_suspended(), "胜利后应自动恢复原房间")
	assert_eq(rt.audio.get_current_bgm_id(), &"bgm_meadow", "战后应恢复房间 BGM")
	assert_eq(rt.world_state.get_item_count("base:healing_apple"), 1, "战斗中消耗 1 个苹果后应剩余 1 个")
	assert_true(bool(rt.world_state.get_flag("meadow_cleared", false)), "遭遇奖励动作应设置 meadow_cleared")
	assert_eq(rt.world_state.get_item_count("currency:gold"), 7, "应发放敌人金币奖励 7")
	var post_hero: CharacterRecord = rt.world_state.get_character("base:hero")
	assert_true(post_hero != null, "战后应仍可查询到主角记录")
	assert_eq(post_hero.xp, 15, "主角经验应由 5 增加至 15")
	assert_true(post_hero.hp > 20, "吃苹果回血效果应体现在战后 HP（即使弹幕未命中亦达上限 30）")

	# 推进任务至完成态并写入槽位存档
	var q_finish := rt.quest_runner.dispatch_event("report_meadow")
	assert_true(bool(q_finish.get("ok", false)), "触发完成任务事件应成功")
	assert_eq(rt.quest_runner.get_stage("base:clear_meadow"), "completed", "任务应进入 completed 阶段")
	assert_eq(rt.world_state.get_room_value("base:meadow", "gate_open", false), true, "任务完成动作应写入房间状态")

	var save_res := rt.save_repository.save_slot("slot_1", rt.world_state, rt.quest_runner, rt.content_registry)
	assert_true(save_res.ok, "保存槽位 1 应成功")

	# 销毁并重建全新 GameRuntime 验证重启读档恢复
	rt.queue_free()
	var tree := Engine.get_main_loop() as SceneTree
	await tree.process_frame
	await tree.process_frame

	var rt2 := GameRuntime.new()
	host.add_child(rt2)
	var cfg2 := RuntimeBootConfig.new()
	cfg2.base_definitions = compiled.get_base_definitions_copy()
	cfg2.save_dir = save_dir
	assert_error_code(rt2.boot(cfg2), OK, "重建 GameRuntime 应成功")
	var load_res := rt2.save_repository.load_slot("slot_1", rt2.world_state, rt2.quest_runner, rt2.content_registry)
	assert_true(load_res.ok, "重开后读档应成功")
	assert_eq(rt2.quest_runner.get_stage("base:clear_meadow"), "completed", "读档应恢复任务 completed 阶段")
	assert_eq(rt2.world_state.get_item_count("base:healing_apple"), 1, "读档应恢复剩余苹果数")
	assert_eq(rt2.world_state.get_item_count("currency:gold"), 7, "读档应恢复金币")
	assert_eq(rt2.world_state.get_location().map_id, "base:meadow", "读档应恢复所在地图 ID")
	assert_eq(rt2.world_state.get_room_value("base:meadow", "gate_open", false), true, "读档应恢复房间状态")


func test_compiler_fail_closed_diagnostics_and_reference_modes() -> void:
	var catalog := ActionCatalog.new()
	catalog.register_builtin_actions()

	# 1. 非法 scoped_id / 重复条目 ID / 物品重复 heal_hp / 角色重复核心属性
	var b1 := ContentBundleResource.new()
	var bad_item := ItemResource.new()
	bad_item.id = "BadUpper"
	var dup_item_a := ItemResource.new()
	dup_item_a.id = "base:potion"
	dup_item_a.usable_in_battle = true
	dup_item_a.heal_hp = 10
	dup_item_a.extra_battle_effects = {"heal_hp": 5}
	var ok_item_1 := ItemResource.new()
	ok_item_1.id = "base:coin"
	var ok_item_2 := ItemResource.new()
	ok_item_2.id = "base:coin"
	var bad_char := CharacterResource.new()
	bad_char.id = "base:bad_hero"
	bad_char.extra_stats = {"atk": 99}
	b1.items = [bad_item, dup_item_a, ok_item_1, ok_item_2]
	b1.characters = [bad_char]
	var r1 := b1.compile(catalog, false)
	assert_false(r1.ok, "含多项结构错误的束必须编译失败")
	assert_true(r1.base_definitions.is_empty(), "失败时必须 fail-closed 返回空 base_definitions")
	assert_true(_has_diag_code(r1.diagnostics, "INVALID_SCOPED_ID"), "应报告 INVALID_SCOPED_ID")
	assert_true(_has_diag_code(r1.diagnostics, "DUPLICATE_HEAL_HP"), "应报告 DUPLICATE_HEAL_HP")
	assert_true(_has_diag_code(r1.diagnostics, "DUPLICATE_ENTRY_ID"), "应报告 DUPLICATE_ENTRY_ID")
	assert_true(_has_diag_code(r1.diagnostics, "DUPLICATE_CORE_STAT"), "应报告 DUPLICATE_CORE_STAT")

	# 2. 循环条件 / 对话断链与纯分支环路 / 未知白名单动作 / 任务未知阶段与重复规则 ID
	var cyclic_cond := ConditionResource.new()
	cyclic_cond.kind = ConditionResource.Kind.ALL
	cyclic_cond.sub_conditions = [cyclic_cond]

	var bad_action := ActionCallResource.new()
	bad_action.kind = ActionCallResource.Kind.CUSTOM
	bad_action.custom_action_name = "unregistered_cheat"

	var dlg_bad := DeclarativeDialogueResource.new()
	dlg_bad.id = "base:bad_dlg"
	var n_reserved := DialogueNodeResource.new()
	n_reserved.node_id = "END"
	var n_broken := DialogueNodeResource.new()
	n_broken.node_id = "n1"
	n_broken.next_node_id = "ghost_node"
	n_broken.actions = [bad_action]
	var c_ok := ConditionResource.new()
	c_ok.kind = ConditionResource.Kind.FLAG_EXISTS
	c_ok.flag_id = "loop_flag"
	var n_b1 := DialogueNodeResource.new()
	n_b1.node_id = "b1"
	n_b1.node_kind = DialogueNodeResource.NodeKind.BRANCH
	n_b1.branch_condition = c_ok
	n_b1.then_node_id = "b2"
	n_b1.else_node_id = "END"
	var n_b2 := DialogueNodeResource.new()
	n_b2.node_id = "b2"
	n_b2.node_kind = DialogueNodeResource.NodeKind.BRANCH
	n_b2.branch_condition = c_ok
	n_b2.then_node_id = "b1"
	n_b2.else_node_id = "END"
	dlg_bad.nodes = [n_reserved, n_broken, n_b1, n_b2]

	var q_bad := QuestResource.new()
	q_bad.id = "base:bad_quest"
	q_bad.initial_stage = "missing_init"
	q_bad.stages = PackedStringArray(["s1", "s2"])
	var qr1 := QuestRuleResource.new()
	qr1.rule_id = "r1"
	qr1.from_stage = "s1"
	qr1.event_id = "ev"
	qr1.to_stage = "no_such_stage"
	qr1.condition = cyclic_cond
	var qr2 := QuestRuleResource.new()
	qr2.rule_id = "r_dup"
	qr2.from_stage = "s1"
	qr2.event_id = "ev2"
	qr2.to_stage = "s2"
	var qr3 := QuestRuleResource.new()
	qr3.rule_id = "r_dup"
	qr3.from_stage = "s1"
	qr3.event_id = "ev3"
	qr3.to_stage = "s2"
	q_bad.rules = [qr1, qr2, qr3]

	var b2 := ContentBundleResource.new()
	b2.dialogues = [dlg_bad]
	b2.quests = [q_bad]
	var r2 := b2.compile(catalog, false)
	assert_false(r2.ok, "含对话与任务错误的束必须编译失败")
	assert_true(_has_diag_code(r2.diagnostics, "INVALID_DIALOGUE_NODE_ID"), "应拦截保留名 END 作为 node_id")
	assert_true(_has_diag_code(r2.diagnostics, "BROKEN_DIALOGUE_TARGET"), "应拦截对话断链")
	assert_true(_has_diag_code(r2.diagnostics, "ACTION_CATALOG_REJECTED"), "应拦截未登记自定义动作")
	assert_true(_has_diag_code(r2.diagnostics, "CYCLIC_BRANCH_NODES"), "应静态拦截纯分支跳转环路")
	assert_true(_has_diag_code(r2.diagnostics, "UNKNOWN_INITIAL_STAGE"), "应拦截未知初始阶段")
	assert_true(_has_diag_code(r2.diagnostics, "UNKNOWN_QUEST_STAGE"), "应拦截规则引用未知阶段")
	assert_true(_has_diag_code(r2.diagnostics, "CYCLIC_CONDITION"), "应拦截条件资源自循环")
	assert_true(_has_diag_code(r2.diagnostics, "DUPLICATE_QUEST_RULE_ID"), "应拦截重复规则 ID")
	# 主动打断测试构造的循环引用，避免 Godot RefCounted 退出报资源泄漏
	cyclic_cond.sub_conditions.clear()

	# 3. 敌人重复 ACT / 遭遇重复敌人 ID / 有 bgm_stream 缺 bgm_id / 同 bgm_id 绑定冲突音频流
	var dup_act_enemy := EnemyResource.new()
	dup_act_enemy.id = "bad_enemy"
	var a1 := EnemyActResource.new()
	a1.id = "talk"
	var a2 := EnemyActResource.new()
	a2.id = "talk"
	dup_act_enemy.acts = [a1, a2]
	var enc_bad_act := EncounterResource.new()
	enc_bad_act.id = "base:enc_bad_act"
	enc_bad_act.enemies = [dup_act_enemy]

	var e_ok := EnemyResource.new()
	e_ok.id = "bat"
	var enc_dup_enemy := EncounterResource.new()
	enc_dup_enemy.id = "base:enc_dup"
	enc_dup_enemy.enemies = [e_ok, e_ok]
	enc_dup_enemy.bgm_stream = AudioStreamGenerator.new()

	var enc_bgm_1 := EncounterResource.new()
	enc_bgm_1.id = "base:enc_bgm_1"
	enc_bgm_1.enemies = [e_ok]
	enc_bgm_1.bgm_id = &"shared_theme"
	enc_bgm_1.bgm_stream = AudioStreamGenerator.new()
	var enc_bgm_2 := EncounterResource.new()
	enc_bgm_2.id = "base:enc_bgm_2"
	enc_bgm_2.enemies = [e_ok]
	enc_bgm_2.bgm_id = &"shared_theme"
	enc_bgm_2.bgm_stream = AudioStreamGenerator.new()

	var b3 := ContentBundleResource.new()
	b3.encounters = [enc_bad_act, enc_dup_enemy, enc_bgm_1, enc_bgm_2]
	var r3 := b3.compile(catalog, false)
	assert_false(r3.ok, "遭遇与敌人配置冲突必须编译失败")
	assert_true(_has_diag_code(r3.diagnostics, "DUPLICATE_ACT_ID"), "应拦截敌人重复 ACT ID")
	assert_true(_has_diag_code(r3.diagnostics, "DUPLICATE_ENCOUNTER_ENEMY_ID"), "应拦截同场遭遇重复敌人 ID")
	assert_true(_has_diag_code(r3.diagnostics, "BGM_STREAM_WITHOUT_ID"), "应拦截配置音频流却未填 bgm_id")
	assert_true(_has_diag_code(r3.diagnostics, "CONFLICTING_BGM_STREAM"), "应拦截同一 bgm_id 绑定不同音频流")

	# 4. 循环子包、非法子包/子条件元素类型 vs 菱形共享子包
	var bad_cond_type := ConditionResource.new()
	bad_cond_type.kind = ConditionResource.Kind.ALL
	bad_cond_type.sub_conditions = [ItemResource.new()]
	var bad_cond_diags: Array[Dictionary] = []
	var bad_cond_res := bad_cond_type.compile_to_dict(bad_cond_diags, "", "test", "cond")
	assert_false(bool(bad_cond_res["ok"]), "sub_conditions 混入非 ConditionResource 必须编译失败")
	assert_true(_has_diag_code(bad_cond_diags, "INVALID_SUB_CONDITION_TYPE"), "应报告 INVALID_SUB_CONDITION_TYPE")

	var bad_bundle_type := ContentBundleResource.new()
	bad_bundle_type.included_bundles = [ItemResource.new()]
	var r_bad_inc := bad_bundle_type.compile()
	assert_false(r_bad_inc.ok, "included_bundles 混入非 ContentBundleResource 必须编译失败")
	assert_true(_has_diag_code(r_bad_inc.diagnostics, "INVALID_INCLUDED_BUNDLE_TYPE"), "应报告 INVALID_INCLUDED_BUNDLE_TYPE")

	var cyc_a := ContentBundleResource.new()
	var cyc_b := ContentBundleResource.new()
	cyc_a.included_bundles = [cyc_b]
	cyc_b.included_bundles = [cyc_a]
	var r_cyc := cyc_a.compile()
	assert_false(r_cyc.ok, "循环引用子包必须编译失败")
	assert_true(_has_diag_code(r_cyc.diagnostics, "CYCLIC_BUNDLE_INCLUDE"), "应报告 CYCLIC_BUNDLE_INCLUDE")
	cyc_a.included_bundles.clear()
	cyc_b.included_bundles.clear()

	var shared_item := ItemResource.new()
	shared_item.id = "base:shared_gem"
	var shared_bundle := ContentBundleResource.new()
	shared_bundle.items = [shared_item]
	var branch_left := ContentBundleResource.new()
	branch_left.included_bundles = [shared_bundle]
	var branch_right := ContentBundleResource.new()
	branch_right.included_bundles = [shared_bundle]
	var diamond_root := ContentBundleResource.new()
	diamond_root.included_bundles = [branch_left, branch_right]
	var r_dia := diamond_root.compile()
	assert_true(r_dia.ok, "菱形共享子包应仅编译一次且不误报重复 ID")
	assert_true((r_dia.base_definitions["items"] as Dictionary).has("base:shared_gem"), "应包含共享子包条目")

	# 5. 跨类别缺失引用：默认告警（编译通过），strict_references=true 升级为硬错误
	var act_missing_item := ActionCallResource.new()
	act_missing_item.kind = ActionCallResource.Kind.ADD_ITEM
	act_missing_item.item_id = "base:nonexistent_item"
	var n_ref := DialogueNodeResource.new()
	n_ref.node_id = "start"
	n_ref.text = "测试引用"
	n_ref.actions = [act_missing_item]
	var dlg_ref := DeclarativeDialogueResource.new()
	dlg_ref.id = "base:ref_check"
	dlg_ref.nodes = [n_ref]
	var b_ref := ContentBundleResource.new()
	b_ref.dialogues = [dlg_ref]

	var r_warn := b_ref.compile(catalog, false)
	assert_true(r_warn.ok, "默认 strict_references=false 时缺失跨类别引用仅产生告警，不阻断编译")
	assert_eq(r_warn.warnings.size(), 1, "应产出 1 条 UNRESOLVED_REFERENCE 告警")
	assert_eq(String(r_warn.warnings[0]["code"]), "UNRESOLVED_REFERENCE", "告警码应为 UNRESOLVED_REFERENCE")

	var r_strict := b_ref.compile(catalog, true)
	assert_false(r_strict.ok, "strict_references=true 时缺失跨类别引用必须阻断编译")
	assert_true(r_strict.base_definitions.is_empty(), "严格模式失败时应 fail-closed")
	assert_true(_has_diag_code(r_strict.diagnostics, "UNRESOLVED_REFERENCE"), "严格模式应把缺失引用升级至 diagnostics")


func test_immutability_and_runtime_helper_boundaries() -> void:
	# 1. 编译产物与运行期实例彻底隔离：修改 WorldState 或外部字典绝不污染原始 Resource 与第二个实例
	var hero := CharacterResource.new()
	hero.id = "base:runner"
	hero.max_hp = 25
	hero.initial_hp = 25
	hero.atk = 7
	var item := ItemResource.new()
	item.id = "base:berry"
	item.usable_in_battle = true
	item.heal_hp = 9
	var enemy := EnemyResource.new()
	enemy.id = "dummy"
	enemy.max_hp = 10
	var enc := EncounterResource.new()
	enc.id = "base:duel"
	enc.enemies = [enemy]
	enc.bgm_id = &"bgm_resolved"

	var bundle := ContentBundleResource.new()
	bundle.characters = [hero]
	bundle.items = [item]
	bundle.encounters = [enc]
	var compiled := bundle.compile()
	assert_true(compiled.ok, "编译隔离测试束应成功")

	# 外部篡改返回的拷贝不得影响 compiled 内部或原 Resource
	var copy_defs := compiled.get_base_definitions_copy()
	((copy_defs["characters"] as Dictionary)["base:runner"] as Dictionary)["hp"] = 1
	assert_eq(
		int(((compiled.base_definitions["characters"] as Dictionary)["base:runner"] as Dictionary)["hp"]),
		25,
		"篡改 get_base_definitions_copy() 不得影响 compiled.base_definitions"
	)

	var loader := PackLoader.new()
	var loaded := loader.load_packs("0.1.0", compiled.get_base_definitions_copy())
	assert_true(loaded.ok, "加载基础内容至 ContentRegistry 应成功")
	var reg := loaded.registry

	var rec_a := AuthoringRuntimeHelper.build_character_record(reg, "base:runner")
	var rec_b := AuthoringRuntimeHelper.build_character_record(reg, "base:runner")
	assert_true(rec_a != null, "实例化角色 A 应成功")
	assert_true(rec_b != null, "实例化角色 B 应成功")
	rec_a.hp = 3
	rec_a.stats["atk"] = 999
	assert_eq(rec_b.hp, 25, "修改角色 A HP 不得污染角色 B")
	assert_eq(int(rec_b.stats["atk"]), 7, "修改角色 A stats 不得污染角色 B")
	assert_eq(hero.atk, 7, "修改运行期记录不得污染原 CharacterResource")

	# 2. bgm_resolver 回调解析与异常返回值拒绝、item_effects_override 覆盖与单真值源校验
	var custom_stream := AudioStreamGenerator.new()
	var req_resolved := AuthoringRuntimeHelper.build_battle_request(
		reg,
		"base:duel",
		{},
		func(bid: StringName) -> Variant:
			return custom_stream if bid == &"bgm_resolved" else null
	)
	assert_true(req_resolved != null, "应通过 bgm_resolver 回调解析 AudioStream")
	assert_eq(req_resolved.bgm_stream, custom_stream, "解析出的 AudioStream 应匹配回调返回值")
	assert_eq(int((req_resolved.item_effects["base:berry"] as Dictionary)["heal_hp"]), 9, "应自动推导莓果回复量")

	var req_bad_resolver := AuthoringRuntimeHelper.build_battle_request(
		reg,
		"base:duel",
		{},
		func(_bid: StringName) -> Variant:
			return "not_an_audio_stream"
	)
	assert_true(req_bad_resolver == null, "bgm_resolver 返回非 AudioStream 时应安全返回 null")

	var req_override := AuthoringRuntimeHelper.build_battle_request(
		reg,
		"base:duel",
		{},
		Callable(),
		{"base:berry": {"heal_hp": 50}}
	)
	assert_true(req_override != null, "合法 item_effects_override 应成功")
	assert_eq(int((req_override.item_effects["base:berry"] as Dictionary)["heal_hp"]), 50, "覆盖值应生效")

	# 3. register_compiled_maps 原子预检：混入非法条目时一张地图也不注册
	var runner := ExplorationRunner.new()
	_hosts.append(runner)
	var valid_scene := _build_room_settings_scene(Rect2i(0, 0, 100, 100), &"", null, Vector2.ZERO)
	var partial_result := AuthoringCompileResult.success(
		{},
		{},
		{},
		{
			"base:a_valid": {"scene": valid_scene, "mode_id": &""},
			"base:b_broken": {"scene": null, "mode_id": &""},
		}
	)
	assert_error_code(
		AuthoringRuntimeHelper.register_compiled_maps(runner, partial_result),
		ERR_INVALID_DATA,
		"存在非法地图条目时应返回 ERR_INVALID_DATA"
	)
	assert_false(runner.has_map("base:a_valid"), "预检失败时不得产生半注册残留")

	# 4. RoomSettings 边界：禁止 actor_path 跨子树逃逸；未启用边界/缺音频流均安全返回空值
	var host := _make_host("RoomSettingsBoundaryHost")
	var outsider := Node2D.new()
	outsider.name = "OutsideActor"
	host.add_child(outsider)
	var room := RoomSettings.new()
	room.name = "RoomRoot"
	room.use_camera_bounds = false
	room.camera_bounds = Rect2i(0, 0, 500, 500)
	room.bgm_id = &"bgm_missing_stream"
	room.bgm_stream = null
	room.actor_path = NodePath("../OutsideActor")
	host.add_child(room)
	assert_eq(room.get_room_camera_bounds(), Rect2i(), "use_camera_bounds=false 时应返回空 Rect2i")
	assert_eq(room.get_room_bgm_id(), &"", "无 bgm_stream 时 get_room_bgm_id 应返回空")
	assert_true(room.get_room_bgm() == null, "无 bgm_stream 时 get_room_bgm 应返回 null")
	assert_true(room.get_exploration_actor() == null, "actor_path 指向房间外节点时必须拒绝绑定")
	room.actor_path = NodePath(".")
	assert_true(room.get_exploration_actor() == null, "actor_path 指向房间根节点自身时必须拒绝绑定")


func test_adversarial_dag_budget_datapack_overrides_and_extended_branches() -> void:
	# 1. P1-2：12 层共享子条件 DAG（每层 3 次复用，无预算时将展开 79 万节点）必须在 O(MAX_NODES) 预算内秒拒
	var leaf := ConditionResource.new()
	leaf.kind = ConditionResource.Kind.FLAG_EXISTS
	leaf.flag_id = "f_leaf"
	var cur: ConditionResource = leaf
	for _lvl in range(11):
		var parent := ConditionResource.new()
		parent.kind = ConditionResource.Kind.ALL
		parent.sub_conditions = [cur, cur, cur]
		cur = parent
	var dag_diags: Array[Dictionary] = []
	var dag_refs: Dictionary = {}
	var dag_res := cur.compile_to_dict(dag_diags, "", "base:dag", "cond", dag_refs)
	assert_false(bool(dag_res["ok"]), "12 层共享 DAG 超出 MAX_NODES 必须快速失败")
	assert_true(_has_diag_code(dag_diags, "CONDITION_NODES_EXCEEDED"), "应报告 CONDITION_NODES_EXCEEDED")
	assert_true(dag_diags.size() <= 4, "触发节点预算后应立即中止循环，避免刷屏重复诊断")

	# 深度超过 MAX_DEPTH（13 层）
	var deep: ConditionResource = leaf
	for _d in range(ConditionEvaluator.MAX_DEPTH + 1):
		var wrap := ConditionResource.new()
		wrap.kind = ConditionResource.Kind.NOT
		wrap.negated_condition = deep
		deep = wrap
	var deep_diags: Array[Dictionary] = []
	var deep_res := deep.compile_to_dict(deep_diags, "", "base:deep", "cond")
	assert_false(bool(deep_res["ok"]), "超过 MAX_DEPTH 必须失败")
	assert_true(_has_diag_code(deep_diags, "CONDITION_DEPTH_EXCEEDED"), "应报告 CONDITION_DEPTH_EXCEEDED")

	# 2. P1-3：真实玩家 JSON datapack 经 PackLoader 覆写（整数被 JSON.parse 解析为 float）与恶意超深 reward_actions / 释放对象 BGM / ID 错配
	var base_item := ItemResource.new()
	base_item.id = "base:berry"
	base_item.usable_in_battle = true
	base_item.heal_hp = 5
	var base_enemy := EnemyResource.new()
	base_enemy.id = "slime"
	base_enemy.max_hp = 10
	var base_enc := EncounterResource.new()
	base_enc.id = "base:field_enc"
	base_enc.enemies = [base_enemy]
	base_enc.bgm_id = &"bgm_pack"
	var base_bundle := ContentBundleResource.new()
	base_bundle.items = [base_item]
	base_bundle.encounters = [base_enc]
	var base_compiled := base_bundle.compile()
	assert_true(base_compiled.ok, "基础内容束应编译通过")

	# 构造合法玩家 datapack 覆写 items/base:berry 与 encounters/base:field_enc
	var pack_dir := _make_temp_abs_dir("dp_override_ok")
	DirAccess.make_dir_recursive_absolute(pack_dir.path_join("data/items"))
	DirAccess.make_dir_recursive_absolute(pack_dir.path_join("data/encounters"))
	_write_utf8(pack_dir.path_join("pack.json"), JSON.stringify({
		"schema_version": 1,
		"id": "mod_balance",
		"kind": "datapack",
		"version": "1.0.0",
		"engine_compat": {"min": "0.1.0", "max": "1.0.0"},
		"overrides": ["items/base:berry", "encounters/base:field_enc"],
	}))
	_write_utf8(pack_dir.path_join("data/items/berry.json"), JSON.stringify({
		"id": "base:berry",
		"usable_in_battle": true,
		"battle_effects": {"heal_hp": 25},
	}))
	_write_utf8(pack_dir.path_join("data/encounters/field_enc.json"), JSON.stringify({
		"id": "base:field_enc",
		"bgm_id": "bgm_pack",
		"enemies": [{"id": "slime_hard", "max_hp": 18, "atk": 6}],
		"reward_actions": [
			{"action": "add_item", "params": {"item": "base:berry", "count": 2}},
		],
	}))

	var loader := PackLoader.new()
	var loaded_ok := loader.load_packs(
		"0.1.0",
		base_compiled.get_base_definitions_copy(),
		{},
		PackedStringArray([pack_dir]),
		["items/base:berry", "encounters/base:field_enc"]
	)
	assert_true(loaded_ok.ok, "合法玩家 datapack 合并应成功")
	var req_pack := AuthoringRuntimeHelper.build_battle_request(loaded_ok.registry, "base:field_enc")
	assert_true(req_pack != null, "经玩家 datapack JSON 覆写后的遭遇应合法组装为 BattleRequest")
	assert_eq(int((req_pack.item_effects["base:berry"] as Dictionary)["heal_hp"]), 25, "应自动消费玩家包覆写后的道具回复量")
	assert_eq(String(req_pack.enemies[0]["id"]), "slime_hard", "应自动消费玩家包覆写后的敌人定义")
	assert_eq(req_pack.reward_actions.size(), 1, "应保留合法 reward_actions")
	assert_eq(typeof((req_pack.reward_actions[0]["params"] as Dictionary)["count"]), TYPE_INT, "JSON 解析产生的浮点整数经消毒后应定型为 TYPE_INT")

	# 已释放 Node 混入 bgm_streams 或由 bgm_resolver 返回时必须拒绝（不得误判为 null）
	var freed_node := Node.new()
	freed_node.free()
	var freed_holder: Array = [freed_node]
	var req_freed_map := AuthoringRuntimeHelper.build_battle_request(
		loaded_ok.registry,
		"base:field_enc",
		{&"bgm_pack": freed_holder[0]}
	)
	assert_true(req_freed_map == null, "bgm_streams 含已释放对象时必须返回 null")
	var freed_resolver := func(_bid: StringName) -> Variant:
		return freed_holder[0]
	var req_freed_cb := AuthoringRuntimeHelper.build_battle_request(
		loaded_ok.registry,
		"base:field_enc",
		{},
		freed_resolver
	)
	assert_true(req_freed_cb == null, "bgm_resolver 返回已释放对象时必须返回 null")

	# 恶意玩家 datapack：reward_actions.params 嵌套 16 层（通过 PackMerger 24 层限额，但超过 LocationRecord 12 层）
	var bad_pack_dir := _make_temp_abs_dir("dp_override_malicious")
	DirAccess.make_dir_recursive_absolute(bad_pack_dir.path_join("data/encounters"))
	_write_utf8(bad_pack_dir.path_join("pack.json"), JSON.stringify({
		"schema_version": 1,
		"id": "mod_deep",
		"kind": "datapack",
		"version": "1.0.0",
		"engine_compat": {"min": "0.1.0", "max": "1.0.0"},
		"overrides": ["encounters/base:field_enc"],
	}))
	var deep_payload: Dictionary = {"leaf": 1}
	for _k in range(16):
		deep_payload = {"nest": deep_payload}
	_write_utf8(bad_pack_dir.path_join("data/encounters/field_enc.json"), JSON.stringify({
		"id": "base:field_enc",
		"enemies": [{"id": "slime", "max_hp": 10}],
		"reward_actions": [{"action": "set_flag", "params": {"flag": "x", "value": deep_payload}}],
	}))
	var loaded_bad := loader.load_packs(
		"0.1.0",
		base_compiled.get_base_definitions_copy(),
		{},
		PackedStringArray([bad_pack_dir]),
		["encounters/base:field_enc"]
	)
	assert_true(loaded_bad.ok, "24 层以内纯 JSON 包可通过 PackMerger，但应由 AuthoringRuntimeHelper 拦截")
	var req_deep := AuthoringRuntimeHelper.build_battle_request(loaded_bad.registry, "base:field_enc")
	assert_true(req_deep == null, "超深 reward_actions 载荷必须被消毒器拦截返回 null")

	# 键与内嵌 id 错配的角色与遭遇应被拒收
	var mismatched_defs := {
		"characters": {"base:alice": {"id": "base:bob", "max_hp": 10, "hp": 10}},
		"encounters": {"base:enc_a": {"id": "base:enc_b", "enemies": [{"id": "e1", "max_hp": 5}]}},
	}
	var loaded_mis := loader.load_packs("0.1.0", mismatched_defs)
	assert_true(loaded_mis.ok, "构造错配基础内容索引")
	assert_true(AuthoringRuntimeHelper.build_character_record(loaded_mis.registry, "base:alice") == null, "角色键与 id 错配时必须返回 null")
	assert_true(AuthoringRuntimeHelper.build_battle_request(loaded_mis.registry, "base:enc_a") == null, "遭遇键与 id 错配时必须返回 null")

	# 3. P2-1 & P2-2：ItemResource 合并 heal_hp 超过 4096 节点拦截；ActionCallResource 超长 key（>128）拦截
	var huge_item := ItemResource.new()
	huge_item.id = "base:huge_item"
	huge_item.usable_in_battle = true
	huge_item.heal_hp = 5
	var huge_extra: Dictionary = {}
	for i in range(LocationRecord.MAX_SINGLE_VALUE_NODES - 1):
		huge_extra["k_%d" % i] = 1
	huge_item.extra_battle_effects = huge_extra
	var huge_diags: Array[Dictionary] = []
	var huge_res := huge_item.compile_to_dict(huge_diags)
	assert_false(bool(huge_res["ok"]), "合并 heal_hp 后节点达 4097 必须编译失败")
	assert_true(_has_diag_code(huge_diags, "BATTLE_EFFECTS_TOO_LARGE"), "应报告 BATTLE_EFFECTS_TOO_LARGE")

	var long_key_act := ActionCallResource.new()
	long_key_act.kind = ActionCallResource.Kind.SET_FLAG
	long_key_act.flag_id = "f".repeat(129)
	var lk_diags: Array[Dictionary] = []
	var lk_res := long_key_act.compile_to_dict(lk_diags, "", "base:act", "act")
	assert_false(bool(lk_res["ok"]), "超过 128 字符的 flag_id 必须编译失败")
	assert_true(_has_diag_code(lk_diags, "INVALID_FLAG_ID"), "应报告 INVALID_FLAG_ID")

	# 4. P2-4：扩展枚举分支与 ContentBundleResource 超深度（MAX_BUNDLE_DEPTH）覆盖
	var catalog := ActionCatalog.new()
	catalog.register_builtin_actions()
	var grant_handler := func(ws: WorldState, p: Dictionary) -> Error:
		return ws.set_flag("title", String(p["title"]))
	assert_error_code(
		catalog.register_action(
			"grant_title",
			{"title": {"type": "string", "required": true}},
			grant_handler
		),
		OK,
		"注册合法自定义动作 grant_title 应成功"
	)

	var c_cmp := ConditionResource.new()
	c_cmp.kind = ConditionResource.Kind.FLAG_COMPARE
	c_cmp.flag_id = "score"
	c_cmp.compare_op = ConditionResource.CompareOp.GE
	c_cmp.value_kind = ConditionResource.ValueKind.INT
	c_cmp.int_value = 10

	var c_room := ConditionResource.new()
	c_room.kind = ConditionResource.Kind.ROOM_VALUE_EQUALS
	c_room.room_id = "base:hall"
	c_room.room_key = "lit"
	c_room.value_kind = ConditionResource.ValueKind.BOOL
	c_room.bool_value = true

	var c_quest := ConditionResource.new()
	c_quest.kind = ConditionResource.Kind.QUEST_STAGE_IS
	c_quest.quest_id = "base:q1"
	c_quest.required_stage = "done"

	var c_not := ConditionResource.new()
	c_not.kind = ConditionResource.Kind.NOT
	c_not.negated_condition = c_room

	var c_any := ConditionResource.new()
	c_any.kind = ConditionResource.Kind.ANY
	c_any.sub_conditions = [c_cmp, c_not, c_quest]

	var ext_diags: Array[Dictionary] = []
	var ext_refs: Dictionary = {}
	var ext_cond_res := c_any.compile_to_dict(ext_diags, "", "base:ext", "cond", ext_refs)
	assert_true(bool(ext_cond_res["ok"]), "ANY/NOT/FLAG_COMPARE/ROOM_VALUE_EQUALS/QUEST_STAGE_IS 组合应编译通过")
	assert_eq((ext_refs.get("quests", []) as Array).size(), 1, "QUEST_STAGE_IS 应记录 quests 引用")

	var act_clear := ActionCallResource.new()
	act_clear.kind = ActionCallResource.Kind.CLEAR_FLAG
	act_clear.flag_id = "temp"
	var act_rem := ActionCallResource.new()
	act_rem.kind = ActionCallResource.Kind.REMOVE_ITEM
	act_rem.item_id = "base:berry"
	act_rem.amount = 1
	var act_custom := ActionCallResource.new()
	act_custom.kind = ActionCallResource.Kind.CUSTOM
	act_custom.custom_action_name = "grant_title"
	act_custom.custom_params = {"title": "Hero"}
	for a_item in [act_clear, act_rem, act_custom]:
		var a_res := (a_item as ActionCallResource).compile_to_dict(ext_diags, "", "base:ext", "act", catalog, ext_refs)
		assert_true(bool(a_res["ok"]), "CLEAR_FLAG / REMOVE_ITEM / 已登记 CUSTOM 动作应编译通过")

	# ContentBundleResource 嵌套超过 MAX_BUNDLE_DEPTH（17 层）
	var tail := ContentBundleResource.new()
	for _bd in range(ContentBundleResource.MAX_BUNDLE_DEPTH + 1):
		var head := ContentBundleResource.new()
		head.included_bundles = [tail]
		tail = head
	var r_bdepth := tail.compile()
	assert_false(r_bdepth.ok, "内容束嵌套深度超过 MAX_BUNDLE_DEPTH 必须编译失败")
	assert_true(_has_diag_code(r_bdepth.diagnostics, "BUNDLE_DEPTH_EXCEEDED"), "应报告 BUNDLE_DEPTH_EXCEEDED")


func test_map_entry_mode_authority_room_settings_optionality_and_scoped_id_parity() -> void:
	# 1. Section 3.3：MapEntryResource 唯一掌管地图默认模式；RoomSettings 可选；手工与批量注册共存
	var side_scene := _build_room_settings_scene(Rect2i(0, 0, 800, 360), &"", null, Vector2(32.0, 32.0))
	var plain_scene := _build_plain_node2d_room_scene(Vector2(48.0, 24.0))
	var manual_scene := _build_plain_node2d_room_scene(Vector2(64.0, 40.0))

	var entry_cave := MapEntryResource.new()
	entry_cave.map_id = "base:cave"
	entry_cave.display_name = "横版洞穴"
	entry_cave.scene = side_scene
	entry_cave.default_mode_id = &"side"

	var entry_plain := MapEntryResource.new()
	entry_plain.map_id = "base:plain"
	entry_plain.display_name = "原生普通房间"
	entry_plain.scene = plain_scene

	# 2. Section 5：单个 EnemyResource 直接被多个 EncounterResource 复用，无需 ContentBundleResource.enemies
	var shared_enemy := EnemyResource.new()
	shared_enemy.id = "shared_slime"
	shared_enemy.max_hp = 12
	shared_enemy.atk = 4
	var enc_a := EncounterResource.new()
	enc_a.id = "base:enc_reuse_a"
	enc_a.enemies = [shared_enemy]
	var enc_b := EncounterResource.new()
	enc_b.id = "base:enc_reuse_b"
	enc_b.enemies = [shared_enemy]

	var bundle := ContentBundleResource.new()
	bundle.maps = [entry_cave, entry_plain]
	bundle.encounters = [enc_a, enc_b]
	var compiled := bundle.compile()
	assert_true(compiled.ok, "包含多模式地图与共享敌人模板的束应编译通过")

	var host := _make_host("MapModeAuthorityHost")
	var rt := GameRuntime.new()
	host.add_child(rt)
	var cfg := RuntimeBootConfig.new()
	cfg.base_definitions = compiled.get_base_definitions_copy()
	cfg.save_dir = _make_temp_abs_dir("mode_auth_save")
	var mode_set := ImplementationSet.new(TopDownExplorationMode.new())
	assert_error_code(mode_set.add(&"side", SideScrollExplorationMode.new()), OK, "登记横版模式应成功")
	cfg.exploration_mode_set = mode_set
	assert_error_code(rt.boot(cfg), OK, "启动带横版探索候选的 GameRuntime 应成功")
	assert_error_code(AuthoringRuntimeHelper.register_compiled_maps(rt.exploration, compiled), OK, "批量注册编译地图应成功")
	assert_error_code(rt.exploration.register_map("base:manual_room", manual_scene), OK, "手工 register_map 应与批量注册共存")

	# 验证 MapEntryResource.default_mode_id = &"side" 生效且 RoomSettings 相机边界仍工作
	var err_cave: Error = await rt.exploration.enter_map("base:cave", "default", {}, &"", 0.0)
	assert_error_code(err_cave, OK, "进入配置了横版模式的地图应成功")
	assert_eq(rt.exploration.get_active_mode_id(), &"side", "应按 MapEntryResource.default_mode_id 选用横版模式")
	assert_true(rt.exploration.get_active_mode() is SideScrollExplorationMode, "活动探索模式实例应为 SideScrollExplorationMode")
	assert_eq(rt.camera.get_bounds(), Rect2i(0, 0, 800, 360), "RoomSettings 相机边界应继续生效")

	# 验证未指定默认模式的原生 Node2D 房间（无 RoomSettings）沿用默认俯视模式
	var err_plain: Error = await rt.exploration.enter_map("base:plain", "default", {}, &"", 0.0)
	assert_error_code(err_plain, OK, "进入不含 RoomSettings 的普通 Node2D 房间应成功")
	assert_eq(rt.exploration.get_active_mode_id(), &"", "未指定 default_mode_id 应沿用默认探索实现")
	assert_true(rt.exploration.get_active_mode() is TopDownExplorationMode, "默认应运行 TopDownExplorationMode")
	assert_false(rt.camera.has_bounds(), "切入无 RoomSettings 房间后应清除上一房间边界")

	# 验证显式模式覆盖仍遵守 L3 选择契约（合法覆盖生效，不存在模式拒收且保留原房）
	var err_override: Error = await rt.exploration.enter_map("base:plain", "default", {}, &"side", 0.0)
	assert_error_code(err_override, OK, "显式覆盖为已登记横版模式应成功")
	assert_true(rt.exploration.get_active_mode() is SideScrollExplorationMode, "显式覆盖后应运行横版模式")
	var err_missing: Error = await rt.exploration.enter_map("base:manual_room", "default", {}, &"missing_mode", 0.0)
	assert_error_code(err_missing, ERR_DOES_NOT_EXIST, "点名不存在探索模式必须返回 ERR_DOES_NOT_EXIST")
	assert_eq(rt.exploration.get_active_map_id(), "base:plain", "切房失败必须保留原活动地图")

	# 验证手工注册房间可正常进入
	var err_manual: Error = await rt.exploration.enter_map("base:manual_room", "default", {}, &"", 0.0)
	assert_error_code(err_manual, OK, "手工注册地图应可正常进入")
	assert_eq(rt.exploration.get_active_map_id(), "base:manual_room", "当前活动地图应切换至手工注册房间")

	# 验证共享 EnemyResource 产出的两场遭遇请求彼此独立
	var req_a := AuthoringRuntimeHelper.build_battle_request(rt.content_registry, "base:enc_reuse_a")
	var req_b := AuthoringRuntimeHelper.build_battle_request(rt.content_registry, "base:enc_reuse_b")
	assert_true(req_a != null and req_b != null, "共享敌人模板的两场遭遇均应成功构建 BattleRequest")
	req_a.enemies[0]["hp"] = 1
	assert_eq(int(req_b.enemies[0]["hp"]), 12, "修改遭遇 A 敌人 HP 不得污染遭遇 B")

	# 3. Section 4.3：AuthoringCompileResult.is_valid_scoped_id 与 L1 PackLoader 公开契约一致性校验
	var loader := PackLoader.new()
	var probe_ids: PackedStringArray = PackedStringArray([
		"base:apple",
		"ab:0/a-b_1",
		"ns_1-2:sub/item_01",
		"a:short",
		"Bad:upper",
		"base:",
		":empty",
		"base:/lead",
		"base:trail/",
		"base:a//b",
		"base:../escape",
		"base:a/./b",
		"base:-bad",
		"base:has space",
	])
	for probe_id in probe_ids:
		var l4_ok := AuthoringCompileResult.is_valid_scoped_id(probe_id)
		var l1_res := loader.load_packs("0.1.0", {"items": {probe_id: {"id": probe_id}}})
		assert_eq(l4_ok, l1_res.ok, "scoped_id 校验结果须与 L1 PackLoader 完全一致：%s" % probe_id)


func _build_plain_node2d_room_scene(spawn_pos: Vector2) -> PackedScene:
	var root := Node2D.new()
	root.name = "PlainRoom"
	var player := CharacterBody2D.new()
	player.name = "Player"
	root.add_child(player)
	player.owner = root
	var entries := Node2D.new()
	entries.name = "Entries"
	root.add_child(entries)
	entries.owner = root
	var default_marker := Marker2D.new()
	default_marker.name = "default"
	default_marker.position = spawn_pos
	entries.add_child(default_marker)
	default_marker.owner = root
	var packed := PackedScene.new()
	packed.pack(root)
	root.free()
	return packed


static func _write_utf8(abs_path: String, text: String) -> void:
	var f := FileAccess.open(abs_path, FileAccess.WRITE)
	if f != null:
		f.store_string(text)
		f.close()


func _build_room_settings_scene(
	bounds: Rect2i,
	bgm_id: StringName,
	bgm_stream: AudioStream,
	spawn_pos: Vector2
) -> PackedScene:
	var root := RoomSettings.new()
	root.name = "RoomRoot"
	root.use_camera_bounds = bounds.size.x > 0 and bounds.size.y > 0
	root.camera_bounds = bounds
	root.bgm_id = bgm_id
	root.bgm_stream = bgm_stream
	root.actor_path = NodePath("HeroBody")

	var player := CharacterBody2D.new()
	player.name = "HeroBody"
	root.add_child(player)
	player.owner = root

	var entries := Node2D.new()
	entries.name = "Entries"
	root.add_child(entries)
	entries.owner = root

	var default_marker := Marker2D.new()
	default_marker.name = "default"
	default_marker.position = spawn_pos
	entries.add_child(default_marker)
	default_marker.owner = root

	var packed := PackedScene.new()
	packed.pack(root)
	root.free()
	return packed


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


static func _has_diag_code(diags: Array[Dictionary], code: String) -> bool:
	for d in diags:
		if String(d.get("code", "")) == code:
			return true
	return false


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
