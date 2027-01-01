# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## Step 5C 批 1 中性可玩沙盒自动化闭环回归测试。
## 覆盖：键盘完整通关、移动后真实位置跨实例存读档、读档防旧房雾灯状态污染、守卫逃跑重挑战与永久清除、
## 战败复活/读档恢复、模拟触控双视口导航与门控，以及独立原生组件的零剧情耦合复用验证。

const _MAIN_SCENE := preload("res://samples/sandbox/main.tscn")
const _SANDBOX_LICENSE_TEXTS := preload("res://samples/sandbox/ui/sandbox_license_texts.gd")
const _DIALOGUE_BOX_SCENE := preload("res://addons/starweave/ui/public/default_dialogue_box.tscn")
const _BATTLE_OVERLAY_SCENE := preload("res://addons/starweave/ui/public/default_battle_overlay.tscn")
const _PAUSE_MENU_SCENE := preload("res://addons/starweave/ui/public/default_pause_save_menu.tscn")

var _hosts: Array[Node] = []
var _tmp_dirs: Array[String] = []
var _saved_root_size: Vector2i = Vector2i.ZERO


func after_each() -> void:
	for h in _hosts:
		if is_instance_valid(h):
			_stop_audio_players_recursive(h)
			h.free()
	_hosts.clear()
	for d in _tmp_dirs:
		_remove_tree(d)
	_tmp_dirs.clear()
	if _saved_root_size != Vector2i.ZERO:
		var tree := Engine.get_main_loop() as SceneTree
		if tree != null and tree.root != null:
			tree.root.size = _saved_root_size
		_saved_root_size = Vector2i.ZERO


static func _stop_audio_players_recursive(node: Node) -> void:
	if node is AudioStreamPlayer:
		var asp := node as AudioStreamPlayer
		asp.stop()
		asp.stream = null
	for child in node.get_children():
		if child is Node and is_instance_valid(child):
			_stop_audio_players_recursive(child as Node)


func test_sandbox_full_keyboard_loop_moved_save_restart_and_warden_flee_retry() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var save_dir := _make_temp_abs_dir("sandbox_full_loop")
	var main := _spawn_sandbox(save_dir, false)
	await _step_physics(tree, 3)

	var rt: GameRuntime = main.runtime
	assert_true(rt != null and rt.is_booted(), "沙盒主场景应成功启动 GameRuntime")
	assert_true(main.get_node("SandboxHud").is_title_visible(), "默认启动应显示标题覆盖层")
	assert_eq(rt.focus.get_active_context(), &"title", "标题期焦点上下文应为 &" + "title")

	# 1. 键盘按 Z 开始新冒险 -> 进入雾灯村（俯视）
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 5)
	assert_false(main.get_node("SandboxHud").is_title_visible(), "确认开始新冒险后应关闭标题层")
	assert_eq(rt.exploration.get_active_map_id(), "base:village", "初始地图应为雾灯村")
	assert_true(rt.exploration.get_active_mode() is TopDownExplorationMode, "雾灯村应使用俯视探索模式")
	var v_room := rt.exploration.get_active_room()
	var v_player := v_room.get_node("Player") as CharacterBody2D
	assert_true(v_player.global_position.is_equal_approx(Vector2(150.0, 210.0)), "应落于正式出生点 Entries/default")

	# 2. 未解锁直接进东侧矿洞门 -> 被门锁拦截留在村庄
	v_player.position = v_room.get_node("CavernPortal").position
	await _step_physics(tree, 4)
	assert_eq(rt.exploration.get_active_map_id(), "base:village", "未解锁门锁时必须停留在雾灯村")

	# 3. 调查补给箱拾取 2 份药草
	v_player.position = v_room.get_node("SupplyCrate").position + Vector2(0.0, -14.0)
	await _step_physics(tree, 2)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 2)
	assert_eq(rt.world_state.get_item_count("base:herb"), 2, "补给箱应发放 2 份雾叶药草")
	assert_true(bool(rt.world_state.get_flag("crate_opened", false)), "应记录补给箱已开启旗标")

	# 4. 与向导对话：先选无条件「暂时离开」安全结束 -> 再对话接委托解锁矿洞并领药草
	v_player.position = v_room.get_node("VillageGuide").position + Vector2(0.0, 14.0)
	await _face_direction(tree, rt.input, KEY_UP)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 2)
	assert_true(rt.dialogue.is_active(), "交互后应开启向导对话且首句不被同次按键跳过")
	assert_true(main.get_node("DialogueBox").visible, "默认对话框组件应自动显示")
	_press_key(rt.input, KEY_DOWN)
	_press_key(rt.input, KEY_DOWN)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 2)
	assert_false(rt.dialogue.is_active(), "选择「暂时离开」应正常结束对话并恢复探索")
	assert_false(bool(rt.world_state.get_flag("cave_unlocked", false)), "选择离开不得解锁矿洞")

	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 2)
	assert_true(rt.dialogue.is_active(), "再次交互应重新打开向导对话")
	_press_key(rt.input, KEY_Z) # 选中第 0 项：接下委托
	await _step_physics(tree, 2)
	assert_true(rt.dialogue.is_active(), "接下委托后应进入 accepted 确认台词")
	_press_key(rt.input, KEY_Z) # 结束对话
	await _step_physics(tree, 2)
	assert_false(rt.dialogue.is_active(), "确认结束台词后应关闭对话恢复移动")
	assert_true(bool(rt.world_state.get_flag("cave_unlocked", false)), "接下委托应解锁洞穴")
	assert_eq(rt.world_state.get_item_count("base:herb"), 3, "向导应额外发放 1 份药草")
	assert_eq(rt.quest_runner.get_stage("base:cavern_survey"), "investigating", "任务应推进至 investigating")

	# 5. 解锁后走入矿洞入口 -> 切入横版回声矿洞（保留真实 0.15s 淡出淡入转场）
	v_player.position = v_room.get_node("CavernPortal").position
	await _wait_for_map(tree, rt.exploration, "base:cavern")
	assert_eq(rt.exploration.get_active_map_id(), "base:cavern", "解锁后应切入回声矿洞")
	assert_true(rt.exploration.get_active_mode() is SideScrollExplorationMode, "回声矿洞应使用横版探索模式")
	var c_room := rt.exploration.get_active_room()
	var c_player := c_room.get_node("Player") as CharacterBody2D

	# 6. 遭遇 1：回声蝙蝠（默认实时弹幕回合战）-> ACT 安抚 -> 躲避弹幕 -> MERCY 饶恕并统一结算
	c_player.position = c_room.get_node("BatZone").position
	await _step_physics(tree, 5)
	assert_true(rt.battle.is_battle_active(), "进入 BatZone 应触发弹幕战斗")
	assert_true(rt.battle.get_active_session() is BulletTurnBattleSession, "蝙蝠战应使用默认弹幕回合模式")
	assert_true(main.get_node("BattleOverlay").visible, "默认战斗表现层应自动显示")
	var bat_sess := rt.battle.get_active_session() as BulletTurnBattleSession
	_press_key(rt.input, KEY_RIGHT) # ACT
	_press_key(rt.input, KEY_Z)     # 进入子菜单
	assert_eq(bat_sess.get_submenu_options().size(), 1, "只读子菜单接口应返回 1 名存活蝙蝠")
	_press_key(rt.input, KEY_Z)     # 执行安抚
	_press_key(rt.input, KEY_Z)     # 跳过敌人对白进入弹幕阶段
	assert_eq(bat_sess.get_phase(), BulletTurnBattleSession.Phase.BULLET_PHASE, "应进入实时弹幕阶段")
	for _i in range(45):
		rt.battle.step_physics(0.05)
	assert_eq(bat_sess.get_phase(), BulletTurnBattleSession.Phase.PLAYER_MENU, "弹幕回合结束应返回玩家菜单")
	# 切到 MERCY -> SPARE
	for _i in range(2):
		_press_key(rt.input, KEY_RIGHT)
	_press_key(rt.input, KEY_Z)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 4)
	assert_false(rt.battle.is_battle_active(), "饶恕蝙蝠后战斗应结算结束")
	assert_false(rt.exploration.is_suspended(), "战后应自动恢复洞穴探索")
	assert_eq(rt.world_state.get_item_count("currency:gold"), 8, "饶恕蝙蝠应结算 8 金币")
	# 原地停留多帧不得重触发
	await _step_physics(tree, 5)
	assert_false(rt.battle.is_battle_active(), "战后原地停留不得重开战")

	# 7. 遭遇 2：石像守卫（最小回合对决）-> 先逃跑 -> 走出区域再入重新挑战 -> 纯键盘防御+饶恕永久清除
	c_player.position = c_room.get_node("WardenZone").position
	await _step_physics(tree, 5)
	assert_true(rt.battle.is_battle_active(), "进入 WardenZone 应触发石像守卫战")
	assert_true(rt.battle.get_active_session() is MinimalDuelBattleSession, "石像守卫应使用最小对决模式")
	_press_key(rt.input, KEY_X) # 逃跑
	await _step_physics(tree, 4)
	assert_false(rt.battle.is_battle_active(), "按 X 逃跑应结束对决并返回探索")
	assert_false(bool(rt.world_state.get_flag("cleared:base:cavern_warden", false)), "逃跑不得写入永久清除旗标")

	# 真正走出区域再走回 -> 必须可重新挑战（问题 1 纠偏验证）
	c_player.position = Vector2(460.0, 272.0)
	await _step_physics(tree, 4)
	c_player.position = c_room.get_node("WardenZone").position
	await _step_physics(tree, 5)
	assert_true(rt.battle.is_battle_active(), "逃跑后走出再进入守卫区域必须能重新挑战")
	var duel_sess := rt.battle.get_active_session() as MinimalDuelBattleSession
	_press_key(rt.input, KEY_RIGHT) # 选中 guard
	_press_key(rt.input, KEY_Z)     # 执行 guard（仅 1 回合，无意外 strike）
	assert_eq(duel_sess.get_turns_elapsed(), 1, "纯键盘选中防御并确认只应消耗 1 回合")
	assert_eq(int(duel_sess.get_enemies_snapshot()[0]["hp"]), 18, "选择防御时绝不得附带默认攻击伤害")
	_press_key(rt.input, KEY_RIGHT) # item
	_press_key(rt.input, KEY_RIGHT) # spare
	_press_key(rt.input, KEY_Z)     # 饶恕守卫
	await _step_physics(tree, 4)
	assert_false(rt.battle.is_battle_active(), "纯键盘饶恕守卫应完成统一结算并结束对决")
	assert_true(bool(rt.world_state.get_flag("cleared:base:cavern_warden", false)), "饶恕守卫应通过统一结算写入永久清除旗标")
	assert_eq(rt.quest_runner.get_stage("base:cavern_survey"), "warden_cleared", "任务应推进至 warden_cleared")
	# 再次走出再走入守卫区不再开战
	c_player.position = Vector2(460.0, 272.0)
	await _step_physics(tree, 4)
	c_player.position = c_room.get_node("WardenZone").position
	await _step_physics(tree, 5)
	assert_false(rt.battle.is_battle_active(), "守卫永久清除后再次进入区域不得重开战")

	# 8. 返回雾灯村 -> 向向导汇报完成任务 -> 移动到非出生点坐标 -> 通过菜单存档 -> 销毁并重启读档恢复
	c_player.position = c_room.get_node("ReturnPortal").position
	await _wait_for_map(tree, rt.exploration, "base:village")
	assert_eq(rt.exploration.get_active_map_id(), "base:village", "应返回雾灯村")
	v_room = rt.exploration.get_active_room()
	v_player = v_room.get_node("Player") as CharacterBody2D
	v_player.position = v_room.get_node("VillageGuide").position + Vector2(0.0, 14.0)
	await _face_direction(tree, rt.input, KEY_UP)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 2)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 2)
	assert_eq(rt.quest_runner.get_stage("base:cavern_survey"), "completed", "汇报后任务应推进至 completed")
	assert_eq(rt.world_state.get_item_count("currency:gold"), 43, "累计金币应为 8(蝙蝠)+15(守卫)+20(任务奖励)=43")

	# 实际移动远离出生点后再通过暂停菜单存档（问题 2 验收）
	var moved_pos := Vector2(372.5, 228.0)
	v_player.position = moved_pos
	await _step_physics(tree, 2)
	_press_key(rt.input, KEY_C) # 打开暂停菜单
	await _step_physics(tree, 2)
	assert_true(main.get_node("PauseSaveMenu").is_open(), "按 C 应打开暂停菜单")
	_press_key(rt.input, KEY_DOWN) # 保存进度
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 2)
	_press_key(rt.input, KEY_X) # 关闭菜单
	await _step_physics(tree, 2)

	# 彻底销毁主场景，模拟进程重启后新建主场景并在标题画面按菜单读取存档
	main.free()
	await tree.process_frame
	var main2 := _spawn_sandbox(save_dir, false)
	await _step_physics(tree, 3)
	var rt2: GameRuntime = main2.runtime
	_press_key(rt2.input, KEY_DOWN) # 选中读取存档
	_press_key(rt2.input, KEY_Z)
	await _step_physics(tree, 6)
	assert_false(main2.get_node("SandboxHud").is_title_visible(), "读档成功后应关闭标题层")
	assert_eq(rt2.exploration.get_active_map_id(), "base:village", "重启读档应恢复至雾灯村")
	assert_true(rt2.exploration.get_active_mode() is TopDownExplorationMode, "重启读档应恢复俯视探索模式")
	var v2_player := rt2.exploration.get_active_room().get_node("Player") as CharacterBody2D
	assert_true(v2_player.global_position.is_equal_approx(moved_pos), "重启读档必须恢复移动后的真实坐标 (372.5, 228.0)")
	assert_eq(rt2.quest_runner.get_stage("base:cavern_survey"), "completed", "重启读档应恢复任务 completed")
	assert_eq(rt2.world_state.get_item_count("currency:gold"), 43, "重启读档应恢复金币 43")
	assert_true(bool(rt2.world_state.get_flag("cleared:base:cavern_warden", false)), "重启读档应保留守卫永久清除态")


func test_sandbox_load_prevents_old_room_lantern_pollution_and_defeat_recovery() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var save_dir := _make_temp_abs_dir("sandbox_lantern_defeat")
	var main := _spawn_sandbox(save_dir, true)
	await _step_physics(tree, 5)
	var rt: GameRuntime = main.runtime

	# 1. 问题 1 核心回归：雾灯熄灭时移动并存档 -> 点亮雾灯 -> 暂停菜单读档 -> 雾灯必须恢复为熄灭（绝不被旧房保存钩子污染）
	var v_room := rt.exploration.get_active_room()
	var v_player := v_room.get_node("Player") as CharacterBody2D
	assert_false(bool(v_room.get("lantern_lit")), "初始雾灯应为熄灭状态")
	var saved_pos := Vector2(246.0, 214.0)
	v_player.position = saved_pos
	await _step_physics(tree, 2)
	assert_true(main.save_game_to_slot("slot_1").ok, "雾灯熄灭态存档应成功")

	v_player.position = v_room.get_node("VillageLantern").position + Vector2(0.0, 14.0)
	await _face_direction(tree, rt.input, KEY_UP)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 2)
	assert_true(bool(v_room.get("lantern_lit")), "交互雾灯后应变为点亮状态")

	# 通过暂停菜单发起读档（load_slot -> clear_active_map -> enter_from_saved_location）
	_press_key(rt.input, KEY_C)
	await _step_physics(tree, 2)
	_press_key(rt.input, KEY_DOWN)
	_press_key(rt.input, KEY_DOWN)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 6)
	var reloaded_room := rt.exploration.get_active_room()
	assert_false(bool(reloaded_room.get("lantern_lit")), "读档后雾灯必须恢复熄灭，严禁被旧房间 save_room_state 钩子污染")
	var reloaded_player := reloaded_room.get_node("Player") as CharacterBody2D
	assert_true(reloaded_player.global_position.is_equal_approx(saved_pos), "读档应同步恢复移动后坐标")

	# 2. 战败后回村满血复活与战败后读档恢复（问题 3 核心回归）
	rt.world_state.set_flag("cave_unlocked", true)
	assert_error_code(await rt.exploration.enter_map("base:cavern", "default", {}, &"", 0.0), OK)
	var hero := rt.world_state.get_character("base:hero").clone()
	hero.hp = 1
	rt.world_state.upsert_character(hero)

	var c_room := rt.exploration.get_active_room()
	var c_player := c_room.get_node("Player") as CharacterBody2D
	c_player.position = c_room.get_node("WardenZone").position
	await _step_physics(tree, 5)
	assert_true(rt.battle.is_battle_active(), "低血量触发守卫战应成功")
	_press_key(rt.input, KEY_Z) # 攻击触发守卫反击致死
	await _step_physics(tree, 4)
	assert_false(rt.battle.is_battle_active(), "战败后战斗应结束")
	assert_true(rt.exploration.is_suspended(), "默认战败后原探索房间应保持挂起")
	assert_true(main.get_node("SandboxHud").is_defeat_visible(), "战败后应显示战败恢复界面")
	assert_eq(rt.focus.get_active_context(), &"defeat", "战败界面应持有 &" + "defeat 焦点")
	assert_eq(rt.world_state.get_character("base:hero").hp, 1, "默认战败不得覆写永久 HP（零次提交）")

	# 选择第 0 项：回到雾灯村满血复活（先 clear_active_map 再进村）
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 6)
	assert_false(main.get_node("SandboxHud").is_defeat_visible(), "复活后应关闭战败界面")
	assert_false(rt.exploration.is_suspended(), "复活后探索房间不得再处于挂起态")
	assert_eq(rt.exploration.get_active_map_id(), "base:village", "复活应回到雾灯村")
	assert_eq(rt.world_state.get_character("base:hero").hp, 24, "回村复活应补满主角 HP")
	assert_true(rt.exploration.can_accept_gameplay_control(), "复活后应恢复正常探索控制权")

	# 再次触发战败 -> 选择第 1 项：读取上次存档（验证战败读档先清挂起房再恢复存档位置）
	assert_error_code(await rt.exploration.enter_map("base:cavern", "default", {}, &"", 0.0), OK)
	hero = rt.world_state.get_character("base:hero").clone()
	hero.hp = 1
	rt.world_state.upsert_character(hero)
	rt.exploration.get_active_room().get_node("Player").position = rt.exploration.get_active_room().get_node("WardenZone").position
	await _step_physics(tree, 5)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 4)
	assert_true(main.get_node("SandboxHud").is_defeat_visible(), "二次战败应显示战败界面")
	_press_key(rt.input, KEY_DOWN)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 6)
	assert_false(main.get_node("SandboxHud").is_defeat_visible(), "战败读档成功后应关闭战败界面")
	assert_eq(rt.exploration.get_active_map_id(), "base:village", "战败读档应回到已保存的雾灯村")
	assert_eq(rt.world_state.get_character("base:hero").hp, 24, "战败读档应恢复存档时满血状态")
	assert_true(rt.exploration.get_active_room().get_node("Player").global_position.is_equal_approx(saved_pos), "战败读档应恢复存档坐标")


func test_sandbox_touch_navigation_pause_gating_and_independent_component_reuse() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var save_dir := _make_temp_abs_dir("sandbox_touch_reuse")
	var main := _spawn_sandbox(save_dir, true)
	await _step_physics(tree, 5)
	var rt: GameRuntime = main.runtime
	var vc: VirtualControlsOverlay = rt.virtual_controls
	vc.visible = true

	# 1. 在 960x540 与 390x844 双视口下用真实模拟触控事件导航对话框选项与暂停菜单（问题 4 验证）
	vc.apply_safe_area_layout(Vector2(960.0, 540.0), Rect2(0.0, 0.0, 960.0, 540.0))
	var v_room := rt.exploration.get_active_room()
	v_room.get_node("Player").position = v_room.get_node("VillageGuide").position + Vector2(0.0, 14.0)
	await _face_direction(tree, rt.input, KEY_UP)
	_tap_virtual_button(vc, InputActionService.ACTION_CONFIRM)
	await _step_physics(tree, 2)
	assert_true(rt.dialogue.is_active(), "虚拟确认键应能开启向导对话")
	var dlg_box := main.get_node("DialogueBox")
	assert_eq(dlg_box.get_selected_choice_slot(), 0, "对话初始应选中第 0 个可用选项")

	# 虚拟摇杆向下拖一次 -> 跳过已禁用的第 1 项（尚未开补给箱）直接命中第 2 项「暂时离开」
	_drag_virtual_joystick(vc, Vector2(0.0, 1.0))
	await _step_physics(tree, 2)
	assert_eq(dlg_box.get_selected_choice_slot(), 2, "虚拟摇杆下推应跳过禁用条件项选中第 2 项「暂时离开」")
	_tap_virtual_button(vc, InputActionService.ACTION_CONFIRM)
	await _step_physics(tree, 2)
	assert_false(rt.dialogue.is_active(), "虚拟确认键应通过选择「暂时离开」结束对话")

	# 切到竖屏 390x844 布局下用虚拟触控打开暂停菜单、摇杆下移保存并关闭
	vc.apply_safe_area_layout(Vector2(390.0, 844.0), Rect2(0.0, 44.0, 390.0, 766.0))
	_tap_virtual_button(vc, InputActionService.ACTION_MENU)
	await _step_physics(tree, 2)
	var pause_menu := main.get_node("PauseSaveMenu")
	assert_true(pause_menu.is_open(), "390x844 视口下虚拟菜单键应打开暂停菜单")
	_drag_virtual_joystick(vc, Vector2(0.0, 1.0))
	await _step_physics(tree, 2)
	assert_eq(pause_menu.get_selected_index(), 1, "虚拟摇杆在 390x844 下应步进至保存项")
	_tap_virtual_button(vc, InputActionService.ACTION_CANCEL)
	await _step_physics(tree, 2)
	assert_false(pause_menu.is_open(), "虚拟取消键应关闭暂停菜单")

	# 2. 对决战中用虚拟摇杆+Z 操作防御，且暂停菜单占焦后点击战斗按钮必须被门控拦截
	rt.world_state.set_flag("cave_unlocked", true)
	assert_error_code(await rt.exploration.enter_map("base:cavern", "default", {}, &"", 0.0), OK)
	rt.exploration.get_active_room().get_node("Player").position = rt.exploration.get_active_room().get_node("WardenZone").position
	await _step_physics(tree, 5)
	assert_true(rt.battle.is_battle_active())
	var duel := rt.battle.get_active_session() as MinimalDuelBattleSession
	_drag_virtual_joystick(vc, Vector2(1.0, 0.0))
	await _step_physics(tree, 2)
	assert_eq(duel.get_selected_action_index(), 1, "虚拟摇杆右推应选中对决防御项")
	_tap_virtual_button(vc, InputActionService.ACTION_CONFIRM)
	await _step_physics(tree, 2)
	assert_eq(duel.get_turns_elapsed(), 1, "虚拟确认键执行防御应仅消耗 1 回合")
	assert_eq(duel.get_last_action_log(), "guard")

	# 压入菜单焦点后，界面战斗按钮回调不得继续执行战斗指令
	pause_menu.open_menu(true)
	var turns_before := duel.get_turns_elapsed()
	var battle_ov := main.get_node("BattleOverlay")
	var cmd_bar := battle_ov.get_node("Root/Frame/Margin/VBox/CommandsScroll/CommandsBar") as Container
	if cmd_bar.get_child_count() > 0:
		(cmd_bar.get_child(0) as Button).pressed.emit()
	assert_eq(duel.get_turns_elapsed(), turns_before, "暂停菜单取得焦点后点击战斗按钮绝不得继续执行回合")
	pause_menu.close_menu()

	# 3. 独立组件零剧情耦合复用验证：在全新空白宿主中不加载 main.tscn / 雾灯村即可直接复用三大组件
	var iso_host := Node2D.new()
	iso_host.name = "IsolatedComponentReuseHost"
	tree.root.add_child(iso_host)
	_hosts.append(iso_host)
	var iso_rt := GameRuntime.new()
	iso_host.add_child(iso_rt)
	var iso_cfg := RuntimeBootConfig.new()
	iso_cfg.save_dir = _make_temp_abs_dir("iso_reuse")
	iso_cfg.base_definitions = {
		"dialogues": {
			"test:hello": {
				"id": "test:hello",
				"nodes": {
					"start": {"speaker": "路人", "text": "与雾灯村无关的独立对话。", "next": "END"}
				}
			}
		}
	}
	assert_error_code(iso_rt.boot(iso_cfg), OK, "独立复用宿主应成功启动")
	var iso_dlg := _DIALOGUE_BOX_SCENE.instantiate()
	var iso_bat := _BATTLE_OVERLAY_SCENE.instantiate()
	var iso_menu := _PAUSE_MENU_SCENE.instantiate()
	iso_host.add_child(iso_dlg)
	iso_host.add_child(iso_bat)
	iso_host.add_child(iso_menu)
	iso_dlg.bind(iso_rt.dialogue, iso_rt.input, iso_rt.focus)
	iso_bat.bind(iso_rt.battle, iso_rt.content_registry)
	iso_menu.bind(iso_rt.input, iso_rt.focus)
	assert_error_code(iso_rt.dialogue.start_dialogue("test:hello", "start"), OK)
	assert_true(iso_dlg.visible, "脱离沙盒后 dialogue_box 组件应独立展示任意对话")
	_press_key(iso_rt.input, KEY_Z)
	assert_false(iso_dlg.visible, "脱离沙盒后按确认应独立关闭 dialogue_box")
	iso_menu.open_menu(false)
	assert_true(iso_menu.is_open(), "脱离沙盒后 pause_save_menu 应独立开关")
	iso_menu.close_menu()


func test_r1_audit_focus_unbind_pre_ready_bind_submenu_hp_and_fade_reentry() -> void:
	var tree := Engine.get_main_loop() as SceneTree

	# 1. Blocking #1：打开态 unbind() 归还焦点令牌不泄露、不跨焦点误弹，满栈拒绝打开不软锁
	var f_host := Node2D.new()
	f_host.name = "FocusAuditHost"
	tree.root.add_child(f_host)
	_hosts.append(f_host)
	var rt1 := GameRuntime.new()
	var rt2 := GameRuntime.new()
	f_host.add_child(rt1)
	f_host.add_child(rt2)
	var cfg1 := RuntimeBootConfig.new()
	cfg1.save_dir = _make_temp_abs_dir("r1_f1")
	var cfg2 := RuntimeBootConfig.new()
	cfg2.save_dir = _make_temp_abs_dir("r1_f2")
	assert_error_code(rt1.boot(cfg1), OK)
	assert_error_code(rt2.boot(cfg2), OK)

	var menu := _PAUSE_MENU_SCENE.instantiate()
	f_host.add_child(menu)
	menu.bind(rt1.input, rt1.focus)
	menu.open_menu(false)
	assert_eq(rt1.focus.get_active_context(), &"menu")
	var rt2_tok := rt2.focus.push_context(&"battle", f_host)
	menu.bind(rt2.input, rt2.focus)
	assert_eq(rt1.focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT, "改绑前 unbind 必须弹出旧焦点令牌，不得泄漏")
	assert_eq(rt2.focus.get_active_context(), &"battle", "跨焦点改绑不得误弹新焦点栈既有上下文")
	menu.close_menu()
	assert_eq(rt2.focus.get_active_context(), &"battle")
	assert_error_code(rt2.focus.pop_token(rt2_tok), OK)

	# 压满 32 层焦点栈后 open_menu 应安全拒绝，不得显示不可关闭模态遮罩
	var fill_tokens: Array[int] = []
	for _i in range(FocusStackService.MAX_STACK_DEPTH):
		fill_tokens.append(rt2.focus.push_context(&"other", f_host))
	assert_eq(rt2.focus.get_depth(), FocusStackService.MAX_STACK_DEPTH)
	menu.open_menu(false)
	assert_false(menu.is_open(), "焦点栈满时 open_menu 必须拒绝打开，防止软锁")
	assert_false(menu.visible)
	for tok in fill_tokens:
		rt2.focus.pop_token(tok)
	menu.unbind()

	# 2. Blocking #3：标准「先 instantiate + bind、后 add_child」顺序在活动对话/战斗/打开态菜单下零空指针且保留显示
	var pre_cfg := RuntimeBootConfig.new()
	pre_cfg.save_dir = _make_temp_abs_dir("r1_preready")
	pre_cfg.base_definitions = {
		"characters": {"base:hero": {"id": "base:hero", "display_name": "旅人", "max_hp": 20, "hp": 20, "stats": {"atk": 6, "def": 1}}},
		"dialogues": {"test:pre": {"id": "test:pre", "nodes": {"start": {"speaker": "测试者", "text": "先绑后挂", "next": "END"}}}},
	}
	var pre_rt := GameRuntime.new()
	f_host.add_child(pre_rt)
	assert_error_code(pre_rt.boot(pre_cfg), OK)
	var pre_hero := CharacterRecord.create("base:hero", "旅人", 20, 20)
	pre_hero.stats["atk"] = 6
	pre_rt.world_state.upsert_character(pre_hero)
	pre_rt.world_state.set_party_order(PackedStringArray(["base:hero"]))
	assert_error_code(pre_rt.dialogue.start_dialogue("test:pre", "start"), OK)

	var pre_dlg := _DIALOGUE_BOX_SCENE.instantiate()
	pre_dlg.bind(pre_rt.dialogue, pre_rt.input, pre_rt.focus)
	f_host.add_child(pre_dlg)
	assert_true(pre_dlg.visible, "先 bind 后 add_child 应保留活动对话可见态")
	assert_eq((pre_dlg.get_node("Root/DialogPanel/Margin/VBox/BodyLabel") as Label).text, "先绑后挂")
	pre_rt.dialogue.cancel_dialogue()
	assert_false(pre_dlg.visible)

	var pre_req := BattleRequest.create("enc:pre", [{
		"id": "bat",
		"display_name": "测试蝙蝠",
		"hp": 14,
		"max_hp": 14,
		"atk": 2,
		"def": 0,
		"dialogue_lines": ["吱吱！"],
	}])
	assert_error_code(pre_rt.battle.start_battle(pre_req), OK)
	var pre_bat := _BATTLE_OVERLAY_SCENE.instantiate()
	pre_bat.bind(pre_rt.battle, pre_rt.content_registry)
	f_host.add_child(pre_bat)
	assert_true(pre_bat.visible, "先 bind 后 add_child 应保留活动战斗界面可见态")

	# Blocking #2：弹幕战第 1 回合攻击扣血后，第 2 回合纯键盘打开 FIGHT 子菜单必须刷新为最新残血
	var b_sess := pre_rt.battle.get_active_session() as BulletTurnBattleSession
	_press_key(pre_rt.input, KEY_Z) # 打开 FIGHT 子菜单
	await tree.process_frame
	await tree.process_frame
	var sub_box := pre_bat.get_node("Root/Frame/Margin/VBox/StagePanel/StageMargin/StageBox/SubmenuScroll/SubmenuBox") as VBoxContainer
	assert_eq(sub_box.get_child_count(), 1)
	assert_true((sub_box.get_child(0) as Button).text.contains("HP 14/14"), "第 1 回合子菜单应显示满血 14/14")
	_press_key(pre_rt.input, KEY_Z) # 执行 FIGHT 造成 6 点伤害 -> 剩余 8/14
	assert_eq(int(b_sess.get_enemies_snapshot()[0]["hp"]), 8)
	if b_sess.get_phase() == BulletTurnBattleSession.Phase.ENEMY_DIALOGUE:
		_press_key(pre_rt.input, KEY_Z) # 推进敌人对白
	for _i in range(40):
		pre_rt.battle.step_physics(0.1)
		if b_sess.get_phase() == BulletTurnBattleSession.Phase.PLAYER_MENU:
			break
	assert_eq(b_sess.get_phase(), BulletTurnBattleSession.Phase.PLAYER_MENU)
	_press_key(pre_rt.input, KEY_Z) # 第 2 回合纯键盘再次打开 FIGHT 子菜单
	await tree.process_frame
	await tree.process_frame
	assert_true((sub_box.get_child(0) as Button).text.contains("HP 8/14"), "第 2 回合子菜单必须刷新为最新血量 8/14 而非缓存旧值 14/14")
	pre_rt.battle.cancel_battle()
	pre_bat.unbind()

	var pre_menu := _PAUSE_MENU_SCENE.instantiate()
	pre_menu.bind(pre_rt.input, pre_rt.focus)
	pre_menu.open_menu(true, "先开后挂状态")
	f_host.add_child(pre_menu)
	assert_true(pre_menu.is_open() and pre_menu.visible, "先 open_menu 后 add_child 应保留打开态与提示")
	assert_eq((pre_menu.get_node("Root/MenuPanel/Margin/VBox/StatusScroll/StatusLabel") as Label).text, "先开后挂状态")
	pre_menu.unbind()
	assert_eq(pre_rt.focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT)

	# 3. Blocking #4：真实非零淡出淡入（0.05s）期间禁止打开暂停菜单，且读档转场期间禁止中途关闭暂停菜单
	var fade_dir := _make_temp_abs_dir("r1_fade")
	var sb := _MAIN_SCENE.instantiate() as Node2D
	sb.set("save_dir_override", fade_dir)
	sb.set("disable_player_packs", true)
	sb.set("skip_title_on_ready", true)
	sb.set("map_transition_fade_sec", 0.05)
	tree.root.add_child(sb)
	_hosts.append(sb)
	var rt := sb.get("runtime") as GameRuntime
	await _wait_for_map(tree, rt.exploration, "base:village")
	assert_true((sb.call("save_game_to_slot", "slot_1") as SaveOperationResult).ok)
	rt.world_state.set_flag("cave_unlocked", true)

	# 切图淡出窗口中按 C 与切后台均不得偷偷打开暂停菜单
	var pm := sb.get_node("PauseSaveMenu")
	rt.exploration.enter_map("base:cavern", "default", {}, &"", 0.05)
	assert_true(rt.exploration.is_entering_map(), "非零淡出切图应进入 is_entering_map 忙态")
	_press_key(rt.input, KEY_C)
	rt.lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	assert_false(pm.is_open(), "淡出淡入切图期间按菜单键或切后台不得打开暂停菜单")
	assert_eq(rt.focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT)
	rt.lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	rt.lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	await _wait_for_map(tree, rt.exploration, "base:cavern")

	# 从暂停菜单发起非零淡出读档期间，按 X/C 或点击继续均不得提前关闭暂停菜单
	sb.set("map_transition_fade_sec", 0.25)
	_press_key(rt.input, KEY_C)
	assert_true(pm.is_open())
	sb.call("load_game_from_slot", "slot_1")
	assert_true(rt.exploration.is_entering_map(), "异步读档应进入非零淡出切图窗口")
	_press_key(rt.input, KEY_X)
	_press_key(rt.input, KEY_C)
	assert_true(pm.is_open(), "异步读档淡出淡入期间不得允许关闭暂停菜单")
	assert_eq(rt.focus.get_active_context(), &"menu", "异步读档期间应保持菜单焦点")
	await _wait_for_map(tree, rt.exploration, "base:village")
	await _step_physics(tree, 2)
	assert_false(pm.is_open(), "读档全部恢复完成后暂停菜单应自动关闭并归还焦点")
	assert_eq(rt.focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT)

	# 4. R2 Blocking #1：非零淡出读档 await 挂起期间直接销毁主场景，必须零空指针报错干净退场
	_press_key(rt.input, KEY_C)
	assert_true(pm.is_open())
	sb.call("load_game_from_slot", "slot_1")
	assert_true(rt.exploration.is_entering_map(), "二次异步读档应挂起于非零淡出切图窗口")
	sb.free()
	await tree.process_frame
	assert_false(is_instance_valid(sb), "非零淡出读档期间销毁主场景应无脚本报错干净退场")


func test_batch2_component_zero_assets_official_map_names_and_failure_recovery() -> void:
	var tree := Engine.get_main_loop() as SceneTree

	# 1. 验收要求 1：battle_overlay.tscn 自身零沙盒贴图耦合，全部默认贴图为 null；main.tscn 负责注入沙盒 Kenney 贴图
	var raw_bat := _BATTLE_OVERLAY_SCENE.instantiate()
	assert_eq(raw_bat.get("soul_texture"), null, "默认战斗组件不得直接绑定沙盒心魂贴图")
	assert_eq(raw_bat.get("bullet_texture"), null, "默认战斗组件不得直接绑定沙盒弹幕贴图")
	assert_eq(raw_bat.get("default_enemy_texture"), null, "默认战斗组件不得直接绑定沙盒默认敌人贴图")
	assert_true((raw_bat.get("enemy_textures") as Dictionary).is_empty(), "默认战斗组件不得内置敌人贴图映射")
	raw_bat.free()

	var save_dir := _make_temp_abs_dir("b2_errors")
	var main := _spawn_sandbox(save_dir, false)
	await _step_physics(tree, 2)
	var rt := main.get("runtime") as GameRuntime
	var hud := main.get_node("SandboxHud")
	var main_bat := main.get_node("BattleOverlay")
	assert_true(main_bat.get("soul_texture") != null, "沙盒主场景应保留 Kenney 心魂贴图注入")
	assert_true(main_bat.get("bullet_texture") != null, "沙盒主场景应保留 Kenney 弹幕贴图注入")
	assert_true((main_bat.get("enemy_textures") as Dictionary).has("cavern_bat"))
	assert_true((main_bat.get("enemy_textures") as Dictionary).has("stone_warden"))

	# 2. 标题界面无档读档 -> 清晰错误提示且保留标题焦点可继续开始新冒险
	_press_key(rt.input, KEY_DOWN)
	_press_key(rt.input, KEY_Z)
	assert_true(hud.is_title_visible(), "无档读档失败时必须留在标题界面")
	assert_true(String(hud.call("get_title_status_text")).contains("未找到可用存档"), "标题应展示明确无档提示")
	_press_key(rt.input, KEY_UP)
	_press_key(rt.input, KEY_Z)
	await _wait_for_map(tree, rt.exploration, "base:village")
	assert_true(String(hud.call("get_stats_text")).contains("雾灯村（俯视）"), "村庄地图名应来自 MapEntryResource.display_name")

	# 3. 验收要求 2：通过正式 Step 5B MapEntryResource + ContentBundleResource 新增地图，HUD 优先显示 display_name，缺省回退 map_id 而非「未进房」
	var garden_scene := ResourceLoader.load("res://samples/sandbox/rooms/village.tscn") as PackedScene
	var garden_entry := MapEntryResource.new()
	garden_entry.map_id = "extra:garden"
	garden_entry.display_name = "花园"
	garden_entry.scene = garden_scene
	garden_entry.default_mode_id = &""
	var ext_bundle := ContentBundleResource.new()
	ext_bundle.included_bundles = [ResourceLoader.load("res://samples/sandbox/data/sandbox_bundle.tres")]
	ext_bundle.maps = [garden_entry]

	var ext_main := _MAIN_SCENE.instantiate() as Node2D
	ext_main.set("save_dir_override", _make_temp_abs_dir("b2_ext_map"))
	ext_main.set("disable_player_packs", true)
	ext_main.set("skip_title_on_ready", true)
	ext_main.set("map_transition_fade_sec", 0.0)
	ext_main.set("content_bundle_override", ext_bundle)
	tree.root.add_child(ext_main)
	_hosts.append(ext_main)
	var ext_rt := ext_main.get("runtime") as GameRuntime
	var ext_hud := ext_main.get_node("SandboxHud")
	await _wait_for_map(tree, ext_rt.exploration, "base:village")
	assert_error_code(await ext_rt.exploration.enter_map("extra:garden", "default"), OK)
	assert_true(String(ext_hud.call("get_stats_text")).contains("花园（俯视）"), "新增带 display_name 的地图应显示「花园（俯视）」")
	assert_false(String(ext_hud.call("get_stats_text")).contains("未进房"))
	assert_error_code(ext_rt.exploration.register_map("extra:unnamed", garden_scene, &"side"), OK)
	assert_error_code(await ext_rt.exploration.enter_map("extra:unnamed", "default"), OK)
	assert_true(String(ext_hud.call("get_stats_text")).contains("extra:unnamed（横版）"), "未配 display_name 的合法地图应回退 map_id 与模式名")
	assert_error_code(await ext_rt.exploration.enter_map("base:village", "default"), OK)

	# 4. 切房失败、遭遇构建失败与遭遇开战失败均给出可见提示并保持原状
	rt.exploration.request_map_exit(MapExitRequest.create("extra:nonexistent_map", "default"))
	await _step_physics(tree, 2)
	assert_eq(rt.exploration.get_active_map_id(), "base:village", "非法切房失败应留在原房间")
	assert_true(String(hud.call("get_last_toast_text")).contains("切换地图失败"), "切房失败须展示可见提示")

	rt.exploration.emit_encounter(EncounterTrigger.create("extra:missing_encounter"))
	await _step_physics(tree, 1)
	assert_false(rt.battle.is_battle_active())
	assert_true(String(hud.call("get_last_toast_text")).contains("无法构建遭遇"), "遭遇构建失败须展示可见提示")

	rt.exploration.emit_encounter(EncounterTrigger.create("base:cavern_bat", &"missing_battle_mode"))
	await _step_physics(tree, 1)
	assert_false(rt.battle.is_battle_active())
	assert_true(String(hud.call("get_last_toast_text")).contains("开启遭遇失败"), "遭遇启动失败须展示可见提示")

	# 5. 损坏存档与未来版本存档均受保护未覆盖，并在暂停/战败界面展示清晰提示且仍可恢复
	var slots_dir := save_dir.path_join("slots")
	DirAccess.make_dir_recursive_absolute(slots_dir)
	var slot_path := slots_dir.path_join("slot_1.json")
	var f_corrupt := FileAccess.open(slot_path, FileAccess.WRITE)
	f_corrupt.store_string("{corrupted_json_not_valid")
	f_corrupt.close()
	var corrupt_res := main.call("load_game_from_slot", "slot_1") as SaveOperationResult
	assert_false(corrupt_res.ok)
	assert_eq(corrupt_res.code, SaveOperationResult.CODE_CORRUPTED_PRIMARY)
	assert_true(String(hud.call("get_last_toast_text")).contains("已损坏"), "损坏存档应展示清晰提示")
	assert_eq(FileAccess.get_file_as_string(slot_path), "{corrupted_json_not_valid", "损坏原档绝不得被覆盖")

	# 通过更高版本号的 SaveRepository 写入真实有效校验和的未来版本（schema_version=999）存档，精准触发 CODE_FUTURE_VERSION
	var future_host := EngineHost.new()
	tree.root.add_child(future_host)
	var future_set := ImplementationSet.new(LocalFileSaveStorage.new(save_dir))
	assert_error_code(future_host.start([future_set]), OK)
	var future_repo := SaveRepository.new(future_set, 999)
	assert_true(future_repo.save_slot("slot_1", rt.world_state, rt.quest_runner, rt.content_registry).ok)
	future_host.free()
	var future_json := FileAccess.get_file_as_string(slot_path)
	var future_res := main.call("load_game_from_slot", "slot_1") as SaveOperationResult
	assert_false(future_res.ok)
	assert_eq(future_res.code, SaveOperationResult.CODE_FUTURE_VERSION, "未来版本存档必须返回 CODE_FUTURE_VERSION")
	assert_true(String(hud.call("get_last_toast_text")).contains("版本不受当前引擎支持"), "未来版本存档应展示明确版本不兼容提示")
	assert_eq(FileAccess.get_file_as_string(slot_path), future_json, "未来版本原档绝不得被覆盖")

	# 战败界面遇到损坏存档时保留战败菜单可改选「回到雾灯村满血复活」
	var f_corrupt2 := FileAccess.open(slot_path, FileAccess.WRITE)
	f_corrupt2.store_string("BROKEN_SAVE")
	f_corrupt2.close()
	rt.world_state.set_flag("cave_unlocked", true)
	assert_error_code(await rt.exploration.enter_map("base:cavern", "default"), OK)
	var hero := rt.world_state.get_character("base:hero").clone()
	hero.hp = 2
	rt.world_state.upsert_character(hero)
	rt.exploration.get_active_room().get_node("Player").position = rt.exploration.get_active_room().get_node("WardenZone").position
	await _step_physics(tree, 4)
	assert_true(rt.battle.is_battle_active())
	_press_key(rt.input, KEY_Z) # 2 HP 对决攻击触发反击战败
	await _step_physics(tree, 2)
	assert_true(hud.is_defeat_visible())
	_press_key(rt.input, KEY_DOWN)
	_press_key(rt.input, KEY_Z) # 在战败界面尝试读取损坏存档
	await _step_physics(tree, 2)
	assert_true(hud.is_defeat_visible(), "战败读档损坏时必须停留在战败界面供玩家改选复活")
	assert_true(String(hud.call("get_defeat_status_text")).contains("已损坏"), "战败界面应展示损坏存档提示")
	assert_eq(FileAccess.get_file_as_string(slot_path), "BROKEN_SAVE", "战败读档失败后损坏原档仍须完好保留")
	_press_key(rt.input, KEY_UP)
	_press_key(rt.input, KEY_Z) # 改选「回到雾灯村满血复活」
	await _wait_for_map(tree, rt.exploration, "base:village")
	assert_false(hud.is_defeat_visible())
	assert_eq(rt.world_state.get_character("base:hero").hp, 24, "回村复活后必须恢复满血")


func test_batch2_touch_layout_non_overlap_background_pause_jump_and_lifecycle() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var save_dir := _make_temp_abs_dir("b2_layout")
	var main := _spawn_sandbox(save_dir, true)
	var rt := main.get("runtime") as GameRuntime
	await _wait_for_map(tree, rt.exploration, "base:village")

	var hud := main.get_node("SandboxHud")
	var dlg_box := main.get_node("DialogueBox")
	var bat_ov := main.get_node("BattleOverlay")
	var pause_menu := main.get_node("PauseSaveMenu")

	# 1. 验收要求 3：虚拟触控开启时，顶栏 HUD、暂停菜单、对话框、战斗面板均与虚拟摇杆/X/Z/C 零重叠
	main.call("_on_virtual_controls_toggled", true)
	await tree.process_frame
	assert_true(rt.virtual_controls.visible)
	var joy_rect := rt.virtual_controls.get_joystick_global_rect()
	var c_rect := rt.virtual_controls.get_action_button_global_rect(InputActionService.ACTION_MENU)
	var x_rect := rt.virtual_controls.get_action_button_global_rect(InputActionService.ACTION_CANCEL)
	var z_rect := rt.virtual_controls.get_action_button_global_rect(InputActionService.ACTION_CONFIRM)
	var hud_bar := hud.get_node("Root/TopHudBar") as Control
	var hud_menu_btn := hud.get_node("Root/TopHudBar/HudMargin/HudRow/MenuButton") as Control
	assert_false(hud_menu_btn.visible, "虚拟触控开启时应隐藏冗余 HUD 菜单按钮")
	assert_false(hud_bar.get_global_rect().intersects(c_rect), "顶栏 HUD 绝不得与右上虚拟 C 键重叠")

	pause_menu.open_menu(true)
	await tree.process_frame
	var menu_rect := (pause_menu.get_node("Root/MenuPanel") as Control).get_global_rect()
	assert_false(menu_rect.intersects(joy_rect), "暂停菜单不得与虚拟摇杆重叠")
	assert_false(menu_rect.intersects(x_rect), "暂停菜单不得与虚拟 X 键重叠")
	assert_false(menu_rect.intersects(z_rect), "暂停菜单不得与虚拟 Z 键重叠")
	assert_false(menu_rect.intersects(c_rect), "暂停菜单不得与虚拟 C 键重叠")
	pause_menu.close_menu()

	var dlg_panel := dlg_box.get_node("Root/DialogPanel") as Control
	var bat_frame := bat_ov.get_node("Root/Frame") as Control
	assert_true(dlg_panel.offset_left >= joy_rect.end.x, "触控开启时对话框左缘须避开虚拟摇杆")
	assert_true(bat_frame.offset_left >= joy_rect.end.x, "触控开启时战斗面板左缘须避开虚拟摇杆")

	# 实态开启向导长选项对话，断言实际布局后的 DialogPanel 绝不撑破右界覆盖虚拟 X/Z/C 或摇杆
	assert_error_code(rt.dialogue.start_dialogue("base:guide_talk", "start"), OK)
	await tree.process_frame
	await tree.process_frame
	var dlg_rect := dlg_panel.get_global_rect()
	assert_false(dlg_rect.intersects(joy_rect), "实态长选项对话框绝不得与虚拟摇杆重叠")
	assert_false(dlg_rect.intersects(x_rect), "实态长选项对话框绝不得撑破右界覆盖虚拟 X 键")
	assert_false(dlg_rect.intersects(z_rect), "实态长选项对话框绝不得覆盖虚拟 Z 键")
	assert_false(dlg_rect.intersects(c_rect), "实态长选项对话框绝不得覆盖虚拟 C 键")
	rt.dialogue.cancel_dialogue()

	# 实态开启石像守卫对决战（带完整中文底栏提示与 5 项按钮），断言实际布局后的 BattleOverlay 绝不撑破右界覆盖虚拟按键
	var duel_req := AuthoringRuntimeHelper.build_battle_request(
		rt.content_registry,
		"base:cavern_warden",
		main.get("compiled").bgm_streams
	)
	assert_true(duel_req != null)
	assert_error_code(rt.gameplay_flow.start_encounter(duel_req), OK)
	await tree.process_frame
	await tree.process_frame
	var bat_rect := bat_frame.get_global_rect()
	assert_false(bat_rect.intersects(joy_rect), "实态对决战面板绝不得与虚拟摇杆重叠")
	assert_false(bat_rect.intersects(x_rect), "实态对决战面板绝不得撑破右界覆盖虚拟 X 键")
	assert_false(bat_rect.intersects(z_rect), "实态对决战面板绝不得覆盖虚拟 Z 键")
	assert_false(bat_rect.intersects(c_rect), "实态对决战面板绝不得覆盖虚拟 C 键")
	rt.gameplay_flow.cancel_encounter()
	await tree.process_frame

	main.call("_on_virtual_controls_toggled", false)
	await tree.process_frame
	assert_true(hud_menu_btn.visible, "关闭虚拟触控后应恢复 HUD 菜单按钮")

	# R1 Blocking #1 回归：战斗中挂起房间被外部销毁后结束战斗，_on_map_resume_failed 须先清挂起态并自动回村，不得 ERR_BUSY 软锁
	var fb_req := AuthoringRuntimeHelper.build_battle_request(
		rt.content_registry,
		"base:cavern_bat",
		main.get("compiled").bgm_streams
	)
	assert_error_code(rt.gameplay_flow.start_encounter(fb_req), OK)
	var suspended_room := rt.rooms_container.get_child(0)
	suspended_room.free() # 模拟挂起房间在战斗中途失效
	rt.gameplay_flow.cancel_encounter()
	await _wait_for_map(tree, rt.exploration, "base:village")
	assert_false(rt.exploration.is_suspended(), "战后恢复失败兜底回村后绝不得残留挂起态")
	assert_eq(rt.exploration.get_active_map_id(), "base:village", "挂起房间失效后必须先清挂起再成功回村")
	assert_true(String(hud.call("get_last_toast_text")).contains("已安全返回雾灯村"), "兜底回村提示不得被后续战果提示覆写")
	_press_key(rt.input, KEY_C)
	assert_true(pause_menu.is_open(), "兜底回村后玩家必须能正常打开暂停菜单（零软锁）")
	pause_menu.close_menu()

	# 2. 失焦、切后台自动暂停探索、恢复后不自动移动；战斗中切后台冻结弹幕并只结算一次
	var v_player := rt.exploration.get_active_room().get_node("Player") as CharacterBody2D
	var ev_right := InputEventKey.new()
	ev_right.physical_keycode = KEY_RIGHT
	ev_right.keycode = KEY_RIGHT
	ev_right.pressed = true
	rt.input.feed_input_event(ev_right)
	await _step_physics(tree, 2)
	rt.lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	await tree.process_frame
	assert_true(pause_menu.is_open(), "探索期间切后台应自动打开暂停菜单保护玩家")
	var pos_paused := v_player.position
	await _step_physics(tree, 4)
	assert_true(v_player.position.is_equal_approx(pos_paused), "切后台期间主角不得继续移动")
	rt.lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	rt.lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	await _step_physics(tree, 3)
	assert_true(v_player.position.is_equal_approx(pos_paused), "恢复前台且暂停菜单开启期间主角不得自行滑行")
	_press_key(rt.input, KEY_X)
	assert_false(pause_menu.is_open(), "按 X 取消关闭暂停菜单后应安全恢复探索")

	# 3. 横版矿洞跳跃实测（jump_speed=380 可越过 PlatformLow y=222）+ 守卫清除同时隐藏 Sprite 与 Tag + 战斗切后台单次结算
	rt.world_state.set_flag("cave_unlocked", true)
	assert_error_code(await rt.exploration.enter_map("base:cavern", "default"), OK)
	var c_room := rt.exploration.get_active_room()
	var c_player := c_room.get_node("Player") as CharacterBody2D
	c_player.position = Vector2(330.0, 276.0) # 位于 PlatformLow(x=368..496) 左侧无遮挡平地起跳
	await _step_physics(tree, 3)
	var start_y := c_player.position.y
	var min_y := start_y
	var ev_jump := InputEventKey.new()
	ev_jump.physical_keycode = KEY_UP
	ev_jump.keycode = KEY_UP
	ev_jump.pressed = true
	rt.input.feed_input_event(ev_jump)
	for _i in range(28):
		await tree.physics_frame
		min_y = minf(min_y, c_player.position.y)
	var ev_jump_up := InputEventKey.new()
	ev_jump_up.physical_keycode = KEY_UP
	ev_jump_up.keycode = KEY_UP
	ev_jump_up.pressed = false
	rt.input.feed_input_event(ev_jump_up)
	assert_true(start_y - min_y >= 68.0, "横版跳跃高度须稳定超过 PlatformLow 66px 高差（实际 %.1fpx）" % (start_y - min_y))

	# 触发石像守卫对决战 -> 战中切后台再恢复 -> 防御后饶恕只结算一次，并同时隐藏 WardenZone Sprite 与 Tag
	c_player.position = c_room.get_node("WardenZone").position
	await _step_physics(tree, 4)
	assert_true(rt.battle.is_battle_active())
	var gold_before := rt.world_state.get_item_count("currency:gold")
	rt.lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	_press_key(rt.input, KEY_Z)
	assert_eq(rt.battle.get_active_session().get_turns_elapsed(), 0, "战斗切后台期间按键不得执行回合")
	rt.lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	rt.lifecycle.handle_os_notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	_press_key(rt.input, KEY_RIGHT) # guard
	_press_key(rt.input, KEY_Z)
	_press_key(rt.input, KEY_RIGHT) # spare（此时无药草，索引 2 为 spare）
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 3)
	assert_false(rt.battle.is_battle_active(), "恢复后饶恕守卫应正常结算结束")
	assert_eq(rt.world_state.get_item_count("currency:gold"), gold_before + 15, "战后金币必须精确只结算一次")
	assert_false((c_room.get_node("WardenZone/Sprite") as Node2D).visible, "守卫清除后必须隐藏 Sprite")
	assert_false((c_room.get_node("WardenZone/Tag") as CanvasItem).visible, "守卫清除后必须同时隐藏头顶 Tag")
	assert_true(int(main.call("get_battle_build_count")) >= 1, "应记录真实遭遇构建次数")

	# 4. 离树 pre-add_child 输入拦截（独立宿主避免被 main 场景内 DialogueBox 消费）+ 异步读档期间临时离树重挂不遗留 _busy_flow 死锁
	var off_host := Node2D.new()
	tree.root.add_child(off_host)
	_hosts.append(off_host)
	var off_rt := GameRuntime.new()
	off_host.add_child(off_rt)
	var off_cfg := RuntimeBootConfig.new()
	off_cfg.save_dir = _make_temp_abs_dir("b2_offtree")
	off_cfg.base_definitions = {
		"dialogues": {
			"test:off": {"id": "test:off", "nodes": {"start": {"speaker": "测", "text": "离树拦截", "next": "END"}}}
		}
	}
	assert_error_code(off_rt.boot(off_cfg), OK)
	var off_dlg := _DIALOGUE_BOX_SCENE.instantiate()
	off_dlg.bind(off_rt.dialogue, off_rt.input, off_rt.focus)
	assert_error_code(off_rt.dialogue.start_dialogue("test:off", "start"), OK)
	_press_key(off_rt.input, KEY_Z)
	assert_true(off_rt.dialogue.is_active(), "未入树 dialogue_box 不得响应键盘推进对话")
	off_rt.dialogue.cancel_dialogue()
	off_dlg.unbind()
	off_dlg.free()

	assert_true((main.call("save_game_to_slot", "slot_1") as SaveOperationResult).ok)
	main.set("map_transition_fade_sec", 0.25)
	main.call("load_game_from_slot", "slot_1")
	assert_true(rt.exploration.is_entering_map())
	tree.root.remove_child(main)
	await tree.process_frame
	await tree.process_frame
	tree.root.add_child(main)
	await tree.process_frame
	main.set("map_transition_fade_sec", 0.0)
	assert_error_code(await main.call("start_new_game"), OK, "异步读档期间临时离树重挂后 _busy_flow 必须解锁，不得死锁")


func test_targeted_late_map_exit_recovery_early_late_fade_and_double_failure() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var save_dir := _make_temp_abs_dir("t_p1_recovery")
	var main := _spawn_sandbox(save_dir, true)
	var rt := main.get("runtime") as GameRuntime
	await _wait_for_map(tree, rt.exploration, "base:village")

	var hud := main.get_node("SandboxHud")
	var pause_menu := main.get_node("PauseSaveMenu")

	# 准备合法进度与存档，验证全流程恢复均保留既有进度且不损坏原档
	rt.world_state.set_flag("cave_unlocked", true)
	rt.world_state.add_item("currency:gold", 17)
	var v_player := rt.exploration.get_active_room().get_node("Player") as CharacterBody2D
	var saved_pos := Vector2(244.0, 212.0)
	v_player.position = saved_pos
	await _step_physics(tree, 2)
	assert_true((main.call("save_game_to_slot", "slot_1") as SaveOperationResult).ok, "前置存档应成功")
	var slot_path := save_dir.path_join("slots").path_join("slot_1.json")
	var orig_save_bytes := FileAccess.get_file_as_string(slot_path)

	# 1. 早期失败 A：不存在的地图 ID -> 保留原房间实例，提示「已保留当前房间」
	var orig_room := rt.exploration.get_active_room()
	rt.exploration.request_map_exit(MapExitRequest.create("tmp:missing_map", "default"))
	await _step_physics(tree, 3)
	assert_eq(rt.exploration.get_active_room(), orig_room, "不存在地图失败应保持原房间实例不变")
	assert_eq(rt.exploration.get_active_map_id(), "base:village")
	assert_true(String(hud.call("get_last_toast_text")).contains("已保留当前房间"), "早期失败应如实提示已保留当前房间")

	# 2. 早期失败 B：阶段 2 新房间实例化预检失败（_init 中自毁，旧房尚未退出）-> 保留原房间实例
	var invalid_room_scene := _make_stage2_precheck_fail_room_scene()
	assert_error_code(rt.exploration.register_map("tmp:invalid_precheck", invalid_room_scene), OK)
	rt.exploration.request_map_exit(MapExitRequest.create("tmp:invalid_precheck", "default"))
	await _step_physics(tree, 3)
	assert_eq(rt.exploration.get_active_room(), orig_room, "阶段 2 新房预检失败必须保留原房间实例")
	assert_true(String(hud.call("get_last_toast_text")).contains("已保留当前房间"), "预检失败应提示已保留当前房间")

	# 3. 后期失败 A（ADR-0009 阶段 3，0.0s 直挂路径）：旧房已退出，新房 _ready() 调用 queue_free() 取消加载
	var late_fail_scene := _make_late_fail_room_scene()
	assert_error_code(rt.exploration.register_map("tmp:late_fail", late_fail_scene), OK)
	main.set("map_transition_fade_sec", 0.0)
	rt.exploration.request_map_exit(MapExitRequest.create("tmp:late_fail", "default", {}, &"", 0.0))
	await _wait_for_recovery(tree, main, rt.exploration, "base:village")
	assert_eq(rt.exploration.get_active_map_id(), "base:village", "阶段 3 零秒转场失败后必须自动恢复至有效房间")
	assert_true(rt.exploration.get_active_room() != null and rt.exploration.get_active_room().is_inside_tree())
	assert_false(rt.exploration.is_suspended(), "自动恢复后不得残留挂起态")
	assert_false(hud.is_title_visible(), "自动恢复成功后不应误切标题")
	assert_false(String(hud.call("get_stats_text")).contains("未进房"), "自动恢复后 HUD 不得显示未进房")
	assert_true(String(hud.call("get_stats_text")).contains("雾灯村（俯视）"))
	var late_toast := String(hud.call("get_last_toast_text"))
	assert_true(late_toast.contains("原房间已退出，已恢复至"), "后期失败提示必须如实说明原房间已退出并已恢复")
	assert_false(late_toast.contains("已保留当前房间"), "后期失败严禁误报已保留当前房间")
	assert_true(
		(rt.exploration.get_active_room().get_node("Player") as CharacterBody2D).global_position.is_equal_approx(saved_pos),
		"自动恢复应优先恢复 WorldState 中原有的有效位置"
	)
	assert_eq(rt.world_state.get_item_count("currency:gold"), 17, "自动恢复不得清空已提交进度")
	assert_eq(FileAccess.get_file_as_string(slot_path), orig_save_bytes, "自动恢复不得覆写玩家原存档")

	# 恢复后可继续移动、按 C 打开暂停菜单、正常存档
	_press_key(rt.input, KEY_C)
	await _step_physics(tree, 2)
	assert_true(pause_menu.is_open(), "自动恢复后按 C 必须能正常打开暂停菜单")
	_press_key(rt.input, KEY_X)
	await _step_physics(tree, 2)
	assert_false(pause_menu.is_open())

	# 4. 后期失败 B（0.15s 淡入淡出路径，且发生在横版矿洞）：应自动恢复回横版矿洞
	assert_error_code(await rt.exploration.enter_map("base:cavern", "default", {}, &"", 0.0), OK)
	var c_player := rt.exploration.get_active_room().get_node("Player") as CharacterBody2D
	var cavern_pos := Vector2(210.0, 272.0)
	c_player.position = cavern_pos
	await _step_physics(tree, 2)
	assert_error_code(rt.exploration.sync_active_location(), OK)
	main.set("map_transition_fade_sec", 0.15)
	rt.exploration.request_map_exit(MapExitRequest.create("tmp:late_fail", "default", {}, &"", 0.15))
	await _wait_for_recovery(tree, main, rt.exploration, "base:cavern")
	assert_eq(rt.exploration.get_active_map_id(), "base:cavern", "0.15s 淡出阶段 3 失败应自动恢复回矿洞有效位置")
	assert_true(rt.exploration.get_active_mode() is SideScrollExplorationMode, "恢复后应保持横版探索模式")
	assert_true(String(hud.call("get_last_toast_text")).contains("原房间已退出，已恢复至回声矿洞"))
	_press_key(rt.input, KEY_C)
	await _step_physics(tree, 1)
	assert_true(pause_menu.is_open(), "淡出恢复后必须可正常打开暂停菜单")
	_press_key(rt.input, KEY_X)

	# 5. 后期失败 C：原位置地图二次进入失败 -> 自动兜底回雾灯村安全点
	main.set("map_transition_fade_sec", 0.0)
	var one_shot_a := _make_one_shot_room_scene("one_shot_a")
	assert_error_code(rt.exploration.register_map("tmp:one_shot_a", one_shot_a), OK)
	assert_error_code(await rt.exploration.enter_map("tmp:one_shot_a", "default", {}, &"", 0.0), OK)
	rt.exploration.request_map_exit(MapExitRequest.create("tmp:late_fail", "default", {}, &"", 0.0))
	await _wait_for_recovery(tree, main, rt.exploration, "base:village")
	assert_eq(rt.exploration.get_active_map_id(), "base:village", "原地图重入亦失败时应自动兜底返回雾灯村")
	assert_eq(rt.world_state.get_item_count("currency:gold"), 17, "兜底回村不得损失既有进度")

	# 6. 双重失败：原位置与雾灯村安全点均不可用 -> 自动打开标题恢复入口（可正常读档或重开，零忙锁、零空场景软锁）
	var village_scene := ResourceLoader.load("res://samples/sandbox/rooms/village.tscn") as PackedScene
	var one_shot_b := _make_one_shot_room_scene("one_shot_b")
	assert_error_code(rt.exploration.register_map("tmp:one_shot_b", one_shot_b), OK)
	assert_error_code(await rt.exploration.enter_map("tmp:one_shot_b", "default", {}, &"", 0.0), OK)
	assert_error_code(rt.exploration.unregister_map("base:village"), OK)
	rt.exploration.request_map_exit(MapExitRequest.create("tmp:late_fail", "default", {}, &"", 0.0))
	var deadline := Time.get_ticks_msec() + 1500
	while Time.get_ticks_msec() < deadline and (not hud.is_title_visible() or bool(main.get("_busy_flow"))):
		await tree.process_frame
	assert_true(hud.is_title_visible(), "自动恢复亦失败时必须自动打开标题恢复界面")
	assert_false(bool(main.get("_busy_flow")), "双失败切回标题后不得残留 _busy_flow 死锁")
	assert_eq(rt.focus.get_active_context(), &"title", "标题恢复界面必须持有 &" + "title 焦点")
	assert_true(String(hud.call("get_title_status_text")).contains("自动恢复失败"), "标题应展示明确失败与恢复说明")

	# 重新注册合法村庄后，通过标题界面正常按键「读取存档」恢复可玩探索
	assert_error_code(rt.exploration.register_map("base:village", village_scene, &""), OK)
	_press_key(rt.input, KEY_DOWN)
	_press_key(rt.input, KEY_Z)
	await _wait_for_map(tree, rt.exploration, "base:village")
	assert_false(hud.is_title_visible(), "双失败后通过标题界面读档应顺利恢复游戏")
	assert_eq(rt.exploration.get_active_map_id(), "base:village")
	assert_eq(rt.world_state.get_item_count("currency:gold"), 17)

	# 7. 暂停菜单发起读档遭遇双失败时必须关闭暂停菜单并切至标题，避免按「继续」掉进空场景
	assert_true((main.call("save_game_to_slot", "slot_1") as SaveOperationResult).ok)
	assert_error_code(await rt.exploration.enter_map("base:cavern", "default", {}, &"", 0.0), OK)
	assert_error_code(rt.exploration.unregister_map("base:village"), OK)
	_press_key(rt.input, KEY_C)
	await _step_physics(tree, 1)
	assert_true(pause_menu.is_open())
	var fail_load := await main.call("load_game_from_slot", "slot_1") as SaveOperationResult
	assert_false(fail_load.ok, "目标房间与安全点均不可用时读档应返回失败")
	assert_false(pause_menu.is_open(), "双失败后必须关闭暂停菜单，防止继续游戏落入空场景")
	assert_true(hud.is_title_visible(), "双失败后必须提供标题界面恢复入口")
	assert_eq(rt.focus.get_active_context(), &"title")


func test_targeted_multi_enemy_multi_item_scroll_touch_and_duel() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var save_dir := _make_temp_abs_dir("t_p23_battle")

	# 通过正式 Step 5B ItemResource + EnemyResource + EncounterResource + ContentBundleResource 扩展 12 种道具与 1/3/4 敌遭遇
	var ext_items: Array[ItemResource] = []
	for i in range(12):
		var it := ItemResource.new()
		it.id = "extra:potion_%02d" % i
		it.display_name = "测试回复药%02d" % (i + 1)
		it.heal_hp = 4 + i
		it.usable_in_battle = true
		ext_items.append(it)
	var ext_encounters: Array[EncounterResource] = [
		_make_test_encounter_resource("extra:m_1", 1, &""),
		_make_test_encounter_resource("extra:m_3", 3, &""),
		_make_test_encounter_resource("extra:m_4", 4, &""),
		_make_test_encounter_resource("extra:duel_3", 3, &"duel"),
	]
	var ext_bundle := ContentBundleResource.new()
	ext_bundle.included_bundles = [ResourceLoader.load("res://samples/sandbox/data/sandbox_bundle.tres")]
	ext_bundle.items = ext_items
	ext_bundle.encounters = ext_encounters

	var main := _MAIN_SCENE.instantiate() as Node2D
	main.set("save_dir_override", save_dir)
	main.set("disable_player_packs", true)
	main.set("skip_title_on_ready", true)
	main.set("map_transition_fade_sec", 0.0)
	main.set("content_bundle_override", ext_bundle)
	tree.root.add_child(main)
	_hosts.append(main)
	var rt := main.get("runtime") as GameRuntime
	await _wait_for_map(tree, rt.exploration, "base:village")

	var bat_ov := main.get_node("BattleOverlay")
	var bat_frame := bat_ov.get_node("Root/Frame") as Control
	var enemies_scroll := bat_ov.get_node("Root/Frame/Margin/VBox/EnemiesScroll") as ScrollContainer
	var enemies_box := bat_ov.get_node("Root/Frame/Margin/VBox/EnemiesScroll/EnemiesBox") as HBoxContainer
	var sub_scroll := bat_ov.get_node("Root/Frame/Margin/VBox/StagePanel/StageMargin/StageBox/SubmenuScroll") as ScrollContainer
	var sub_box := bat_ov.get_node("Root/Frame/Margin/VBox/StagePanel/StageMargin/StageBox/SubmenuScroll/SubmenuBox") as VBoxContainer
	var cmd_scroll := bat_ov.get_node("Root/Frame/Margin/VBox/CommandsScroll") as ScrollContainer
	var cmd_bar := bat_ov.get_node("Root/Frame/Margin/VBox/CommandsScroll/CommandsBar") as Container
	var bottom_bar := bat_ov.get_node("Root/Frame/Margin/VBox/BottomBar") as Control
	var arena_holder := bat_ov.get_node("Root/Frame/Margin/VBox/StagePanel/StageMargin/StageBox/ArenaHolder") as Control

	var hero := rt.world_state.get_character("base:hero").clone()
	hero.hp = 12
	rt.world_state.upsert_character(hero)

	# 开启虚拟触控并验证 640x360 默认逻辑视口下最严苛水平/垂直空间约束
	main.call("_on_virtual_controls_toggled", true)
	await tree.process_frame
	var vc := rt.virtual_controls
	var vp_size := main.get_viewport().get_visible_rect().size
	var joy_rect := vc.get_joystick_global_rect()
	var x_rect := vc.get_action_button_global_rect(InputActionService.ACTION_CANCEL)
	var z_rect := vc.get_action_button_global_rect(InputActionService.ACTION_CONFIRM)
	var c_rect := vc.get_action_button_global_rect(InputActionService.ACTION_MENU)

	# 1. 问题 2：1 敌、3 敌、4 敌在触控开启时绝不撑破右界，MERCY 触摸命中不被虚拟 X/Z 抢占
	for enemy_count in [1, 3, 4]:
		var req := AuthoringRuntimeHelper.build_battle_request(rt.content_registry, "extra:m_%d" % enemy_count)
		assert_true(req != null, "%d 敌 EncounterResource 应正常构建 BattleRequest" % enemy_count)
		assert_error_code(rt.gameplay_flow.start_encounter(req), OK, "%d 敌遭遇应成功开战" % enemy_count)
		await _step_physics(tree, 3)

		var f_rect := bat_frame.get_global_rect()
		assert_true(f_rect.end.x <= vp_size.x + 0.5, "%d 敌战斗面板右缘不得超出视口" % enemy_count)
		assert_true(f_rect.end.y <= vp_size.y + 0.5, "%d 敌战斗面板底缘不得超出视口" % enemy_count)
		assert_false(f_rect.intersects(joy_rect), "%d 敌战斗面板不得与虚拟摇杆重叠" % enemy_count)
		assert_false(f_rect.intersects(x_rect), "%d 敌战斗面板不得与虚拟 X 键重叠" % enemy_count)
		assert_false(f_rect.intersects(z_rect), "%d 敌战斗面板不得与虚拟 Z 键重叠" % enemy_count)
		assert_false(f_rect.intersects(c_rect), "%d 敌战斗面板不得与虚拟 C 键重叠" % enemy_count)
		assert_eq(enemies_box.get_child_count(), enemy_count, "敌人卡片数应精确匹配 %d" % enemy_count)

		# 所有 4 个指令按钮均在 CommandsScroll 可视区内且与虚拟 X/Z 零重叠；真实模拟触摸点击 MERCY 中心
		assert_eq(cmd_bar.get_child_count(), 4)
		var cmd_vis := cmd_scroll.get_global_rect()
		for b_idx in range(4):
			var btn := cmd_bar.get_child(b_idx) as Button
			var b_rect := btn.get_global_rect()
			assert_true(cmd_vis.grow(1.5).encloses(b_rect), "%d 敌时指令按钮 %d 必须完整可见不被裁剪" % [enemy_count, b_idx])
			assert_false(b_rect.intersects(x_rect), "%d 敌时指令按钮 %d 不得与虚拟 X 键重叠" % [enemy_count, b_idx])
			assert_false(b_rect.intersects(z_rect), "%d 敌时指令按钮 %d 不得与虚拟 Z 键重叠" % [enemy_count, b_idx])

		var mercy_btn := cmd_bar.get_child(3) as Button
		var mercy_center := mercy_btn.get_global_rect().get_center()
		var touch_down := InputEventScreenTouch.new()
		touch_down.index = 9
		touch_down.pressed = true
		touch_down.position = mercy_center
		assert_false(vc.feed_touch_event(touch_down), "%d 敌时点击 MERCY 中心绝不得被虚拟触控按键拦截" % enemy_count)
		var touch_up := InputEventScreenTouch.new()
		touch_up.index = 9
		touch_up.pressed = false
		touch_up.position = mercy_center
		assert_false(vc.feed_touch_event(touch_up))
		mercy_btn.pressed.emit()
		await _step_physics(tree, 2)
		var bs := rt.battle.get_active_session() as BulletTurnBattleSession
		assert_eq(bs.get_selected_command(), BulletTurnBattleSession.Command.MERCY, "点击 MERCY 应选中宽恕指令")
		assert_true(bs.is_in_submenu(), "点击 MERCY 应打开宽恕子菜单而不触发虚拟取消")
		_press_key(rt.input, KEY_X)
		await tree.process_frame

		# 4 敌 FIGHT 目标选择高亮与 EnemiesScroll 自动滚动 + 0 种可用物品空菜单 X 退出
		if enemy_count == 4:
			(cmd_bar.get_child(0) as Button).pressed.emit() # 打开 FIGHT 目标菜单
			await _step_physics(tree, 2)
			for _k in range(3):
				_press_key(rt.input, KEY_DOWN)
			await _step_physics(tree, 2)
			assert_eq(bs.get_submenu_index(), 3, "4 敌目标选择应能移动至第 4 名敌人")
			var card3 := enemies_box.get_child(3) as Control
			var esc_rect := enemies_scroll.get_global_rect()
			assert_true(esc_rect.grow(2.0).encloses(card3.get_global_rect()), "选中第 4 名敌人时对应卡片必须自动滚入 EnemiesScroll 可视区")
			_press_key(rt.input, KEY_X)
			await tree.process_frame
			# 0 种可用物品：打开 ITEM 空菜单并按 X 正常退出
			(cmd_bar.get_child(2) as Button).pressed.emit()
			await _step_physics(tree, 2)
			assert_true(bs.is_in_submenu() and bs.get_submenu_options().is_empty(), "0 物品时子菜单应为空列表")
			_press_key(rt.input, KEY_X)
			await tree.process_frame
			assert_false(bs.is_in_submenu(), "空物品子菜单按 X 必须可正常返回")

		rt.gameplay_flow.cancel_encounter()
		await _step_physics(tree, 2)

	# 2. 问题 3：1 种物品 -> 10 种物品 -> 12 种物品 + 3/4 敌组合场景（滚动跟随、触控拖动防误触、末项消耗、弹幕阶段可见）
	rt.world_state.add_item("extra:potion_00", 1)
	var combo_req := AuthoringRuntimeHelper.build_battle_request(rt.content_registry, "extra:m_3")
	assert_error_code(rt.gameplay_flow.start_encounter(combo_req), OK)
	await _step_physics(tree, 2)
	(cmd_bar.get_child(2) as Button).pressed.emit()
	await _step_physics(tree, 2)
	assert_eq(sub_box.get_child_count(), 1, "1 种可用物品应展示 1 项按钮")
	rt.gameplay_flow.cancel_encounter()
	await _step_physics(tree, 2)

	# 加入全部 12 种战斗物品（末尾项 potion_11 仅 1 份，用于验证消耗末项后的列表缩减与同步）
	for i in range(1, 12):
		rt.world_state.add_item("extra:potion_%02d" % i, 1 if i == 11 else 2)
	var multi_req := AuthoringRuntimeHelper.build_battle_request(rt.content_registry, "extra:m_4")
	assert_error_code(rt.gameplay_flow.start_encounter(multi_req), OK)
	await _step_physics(tree, 2)
	var m_sess := rt.battle.get_active_session() as BulletTurnBattleSession
	(cmd_bar.get_child(2) as Button).pressed.emit() # 打开 ITEM 子菜单
	await _step_physics(tree, 3)

	assert_eq(sub_box.get_child_count(), 12, "12 种战斗物品应全部呈现，严禁截断隐藏")
	var mf_rect := bat_frame.get_global_rect()
	assert_true(mf_rect.end.y <= vp_size.y + 0.5, "4 敌 + 12 物品时战斗面板总高绝不得超出视口（实际 %.1f）" % mf_rect.end.y)
	assert_true(bottom_bar.get_global_rect().end.y <= vp_size.y + 0.5, "多物品时底部生命值与提示栏必须保持可见")
	assert_true(cmd_scroll.get_global_rect().end.y <= vp_size.y + 0.5, "多物品时指令栏必须保持可见")
	assert_false(mf_rect.intersects(x_rect) or mf_rect.intersects(z_rect) or mf_rect.intersects(joy_rect), "组合场景绝不得与虚拟触控重叠")

	# 键盘移动至末项（索引 11）-> 自动滚动进入 SubmenuScroll 可视区 -> 再返首项（索引 0）
	for _k in range(11):
		_press_key(rt.input, KEY_DOWN)
	await _step_physics(tree, 3)
	assert_eq(m_sess.get_submenu_index(), 11, "键盘应能移动至第 12 项物品")
	assert_true(sub_scroll.scroll_vertical > 0, "选中第 12 项时 SubmenuScroll 必须向下滚动")
	var last_item_btn := sub_box.get_child(11) as Button
	assert_true(
		sub_scroll.get_global_rect().grow(2.0).encloses(last_item_btn.get_global_rect()),
		"第 12 项物品按钮必须完整落于 SubmenuScroll 可视区内"
	)
	for _k in range(11):
		_press_key(rt.input, KEY_UP)
	await _step_physics(tree, 3)
	assert_eq(m_sess.get_submenu_index(), 0, "键盘应能从末项返回首项")
	assert_eq(sub_scroll.scroll_vertical, 0, "返回首项后 SubmenuScroll 应回滚到顶部")
	assert_true(sub_scroll.get_global_rect().grow(2.0).encloses((sub_box.get_child(0) as Button).get_global_rect()))

	# 取消并返回再重开子菜单 -> 滚动位置与光标重置回首项可见
	for _k in range(8):
		_press_key(rt.input, KEY_DOWN)
	await _step_physics(tree, 2)
	_press_key(rt.input, KEY_X)
	await _step_physics(tree, 2)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 3)
	assert_eq(m_sess.get_submenu_index(), 0)
	assert_eq(sub_scroll.scroll_vertical, 0, "取消重入子菜单后滚动位置应重置回顶部")
	assert_true(sub_scroll.get_global_rect().grow(2.0).encloses((sub_box.get_child(0) as Button).get_global_rect()))

	# 模拟虚拟摇杆连续下推至末项 -> 末项滚入可视区，再摇杆上推回首项
	for _k in range(11):
		_drag_virtual_joystick(vc, Vector2(0.0, 1.0))
	await _step_physics(tree, 3)
	assert_eq(m_sess.get_submenu_index(), 11, "虚拟摇杆应能步进至第 12 项物品")
	last_item_btn = sub_box.get_child(11) as Button
	assert_true(sub_scroll.get_global_rect().grow(2.0).encloses(last_item_btn.get_global_rect()), "摇杆选中末项后按钮必须可见")

	# 触屏滑动防误触：拖动距离 >= 12px 时抬手即使按钮触发 pressed 也不得误消耗物品
	var drag_btn := sub_box.get_child(11) as Button
	var d_down := InputEventScreenTouch.new()
	d_down.index = 12
	d_down.pressed = true
	d_down.position = drag_btn.get_global_rect().get_center()
	var d_move := InputEventScreenDrag.new()
	d_move.index = 12
	d_move.position = d_down.position + Vector2(0.0, -28.0)
	var d_up := InputEventScreenTouch.new()
	d_up.index = 12
	d_up.pressed = false
	d_up.position = d_move.position
	drag_btn.gui_input.emit(d_down)
	drag_btn.gui_input.emit(d_move)
	drag_btn.gui_input.emit(d_up)
	drag_btn.pressed.emit() # 模拟拖动抬手时同帧触发 pressed
	assert_eq(m_sess.get_phase(), BulletTurnBattleSession.Phase.PLAYER_MENU, "拖动滑动期间绝不得误用物品提交回合")
	assert_eq(m_sess.get_usable_item_ids().size(), 12, "拖动防误触不得消耗末项物品")
	await tree.process_frame # 等帧末释放拖动标志

	# 正常直接点击末项（最后 1 份 potion_11）-> 成功使用并推进全部 4 名敌人对白 -> 进入弹幕阶段验证可见性 -> 下一回合仅剩 11 种物品
	drag_btn.pressed.emit()
	await _step_physics(tree, 2)
	assert_eq(m_sess.get_usable_item_ids().size(), 11, "消耗最后一份末项物品后可用种类应准确缩减为 11")
	var dlg_guard := 0
	while m_sess.get_phase() == BulletTurnBattleSession.Phase.ENEMY_DIALOGUE and dlg_guard < 8:
		_press_key(rt.input, KEY_Z)
		dlg_guard += 1
	await _step_physics(tree, 2)
	assert_eq(m_sess.get_phase(), BulletTurnBattleSession.Phase.BULLET_PHASE, "多敌多物场景应正常进入弹幕阶段")
	assert_true(arena_holder.visible and arena_holder.size.x >= 180.0 and arena_holder.size.y >= 95.0, "弹幕区须保持足够可视与可操作空间")
	for _i in range(45):
		rt.battle.step_physics(0.06)
		if m_sess.get_phase() == BulletTurnBattleSession.Phase.PLAYER_MENU:
			break
	assert_eq(m_sess.get_phase(), BulletTurnBattleSession.Phase.PLAYER_MENU)
	(cmd_bar.get_child(2) as Button).pressed.emit()
	await _step_physics(tree, 3)
	assert_eq(sub_box.get_child_count(), 11, "下一回合重开物品菜单应同步显示剩余 11 种物品")
	assert_true(sub_scroll.get_global_rect().grow(2.0).encloses((sub_box.get_child(0) as Button).get_global_rect()))

	# 额外验证多敌人状态下 ACT 改变第 2 名敌人可饶恕状态时卡片及时同步
	(cmd_bar.get_child(1) as Button).pressed.emit() # ACT
	await _step_physics(tree, 2)
	_press_key(rt.input, KEY_DOWN) # 选中第 2 名敌人（索引 1）
	await _step_physics(tree, 2)
	_press_key(rt.input, KEY_Z) # 安抚第 2 名敌人（spare_threshold = 1 -> can_spare = true）
	await _step_physics(tree, 2)
	var card1 := enemies_box.get_child(1) as PanelContainer
	var card1_name_text := ""
	for ch in card1.get_child(0).get_children():
		if ch is Label:
			card1_name_text = (ch as Label).text
			break
	assert_true(card1_name_text.contains("*"), "安抚第 2 名敌人后对应敌人卡片应及时同步可饶恕标记（实际：%s）" % card1_name_text)

	# 关闭虚拟触控同样验证布局正常
	main.call("_on_virtual_controls_toggled", false)
	await _step_physics(tree, 2)
	assert_true(bat_frame.get_global_rect().end.y <= vp_size.y + 0.5, "关闭触控时多物品面板高度仍不得超出视口")
	rt.gameplay_flow.cancel_encounter()
	await _step_physics(tree, 2)

	# 3. 对决模式（MinimalDuelBattleSession）同源检查：3 敌 + 11 种战斗物品（共 15 项指令按钮），触控开启时零溢出、末项自动滚入可视区、拖动防误触
	main.call("_on_virtual_controls_toggled", true)
	await tree.process_frame
	var duel_req := AuthoringRuntimeHelper.build_battle_request(rt.content_registry, "extra:duel_3")
	assert_error_code(rt.gameplay_flow.start_encounter(duel_req), OK)
	await _step_physics(tree, 3)
	var d_sess := rt.battle.get_active_session() as MinimalDuelBattleSession
	var duel_actions := d_sess.get_duel_actions()
	assert_true(duel_actions.size() >= 14, "对决模式应包含全部基础指令与 11 种物品（实际 %d）" % duel_actions.size())
	var df_rect := bat_frame.get_global_rect()
	assert_true(df_rect.end.y <= vp_size.y + 0.5, "多物品对决战面板总高不得超出视口（实际 %.1f）" % df_rect.end.y)
	assert_false(df_rect.intersects(x_rect) or df_rect.intersects(z_rect) or df_rect.intersects(joy_rect), "多物品对决战面板不得与虚拟触控重叠")
	assert_true(bottom_bar.get_global_rect().end.y <= vp_size.y + 0.5, "多物品对决战底部信息栏须保持可见")

	# 将光标步进至最后一项按钮 -> 自动滚入 CommandsScroll 可视区
	for _k in range(duel_actions.size() - 1):
		_press_key(rt.input, KEY_RIGHT)
	await _step_physics(tree, 3)
	var last_duel_btn := cmd_bar.get_child(duel_actions.size() - 1) as Button
	assert_true(
		cmd_scroll.get_global_rect().grow(2.0).encloses(last_duel_btn.get_global_rect()),
		"对决模式选中末项指令时对应按钮必须自动滚入 CommandsScroll 可视区"
	)
	# 对决指令栏拖动防误触验证
	var dd_down := InputEventScreenTouch.new()
	dd_down.index = 14
	dd_down.pressed = true
	dd_down.position = last_duel_btn.get_global_rect().get_center()
	var dd_move := InputEventScreenDrag.new()
	dd_move.index = 14
	dd_move.position = dd_down.position + Vector2(0.0, -24.0)
	var dd_up := InputEventScreenTouch.new()
	dd_up.index = 14
	dd_up.pressed = false
	dd_up.position = dd_move.position
	last_duel_btn.gui_input.emit(dd_down)
	last_duel_btn.gui_input.emit(dd_move)
	last_duel_btn.gui_input.emit(dd_up)
	last_duel_btn.pressed.emit()
	assert_eq(d_sess.get_turns_elapsed(), 0, "对决滚动拖动期间抬手不得误触指令")
	await tree.process_frame
	rt.gameplay_flow.cancel_encounter()
	await _step_physics(tree, 2)


func test_targeted_battle_menu_dynamic_resize_preserves_selection_visibility_and_manual_scroll() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	_saved_root_size = tree.root.size
	var save_dir := _make_temp_abs_dir("t_resize_vis")

	# 准备 10 种合法战斗可用消耗品 + 单敌弹幕遭遇 + 单敌对决遭遇
	var ext_items: Array[ItemResource] = []
	for i in range(10):
		var it := ItemResource.new()
		it.id = "extra:resize_potion_%02d" % i
		it.display_name = "便携药剂 Potion %02d" % (i + 1)
		it.heal_hp = 5
		it.usable_in_battle = true
		ext_items.append(it)
	var ext_bundle := ContentBundleResource.new()
	ext_bundle.included_bundles = [ResourceLoader.load("res://samples/sandbox/data/sandbox_bundle.tres")]
	ext_bundle.items = ext_items
	ext_bundle.encounters = [
		_make_test_encounter_resource("extra:resize_bullet", 1, &""),
		_make_test_encounter_resource("extra:resize_duel", 1, &"duel"),
	]

	var main := _MAIN_SCENE.instantiate() as Node2D
	main.set("save_dir_override", save_dir)
	main.set("disable_player_packs", true)
	main.set("skip_title_on_ready", true)
	main.set("map_transition_fade_sec", 0.0)
	main.set("content_bundle_override", ext_bundle)
	tree.root.add_child(main)
	_hosts.append(main)
	var rt := main.get("runtime") as GameRuntime
	await _wait_for_map(tree, rt.exploration, "base:village")

	for i in range(10):
		rt.world_state.add_item("extra:resize_potion_%02d" % i, 1)
	var hero := rt.world_state.get_character("base:hero").clone()
	hero.hp = 12
	rt.world_state.upsert_character(hero)

	var bat_ov := main.get_node("BattleOverlay")
	var sub_scroll := bat_ov.get_node("Root/Frame/Margin/VBox/StagePanel/StageMargin/StageBox/SubmenuScroll") as ScrollContainer
	var sub_box := bat_ov.get_node("Root/Frame/Margin/VBox/StagePanel/StageMargin/StageBox/SubmenuScroll/SubmenuBox") as VBoxContainer
	var cmd_scroll := bat_ov.get_node("Root/Frame/Margin/VBox/CommandsScroll") as ScrollContainer
	var cmd_bar := bat_ov.get_node("Root/Frame/Margin/VBox/CommandsScroll/CommandsBar") as Container

	# === 情况 A：弹幕战斗 10 项物品菜单，按 720x480(640x426) -> 844x390(779x360) -> 960x540(640x360) 动态缩放 ===
	tree.root.size = Vector2i(640, 426)
	main.call("_on_virtual_controls_toggled", true)
	await _step_physics(tree, 4)

	var b_req := AuthoringRuntimeHelper.build_battle_request(rt.content_registry, "extra:resize_bullet")
	assert_error_code(rt.gameplay_flow.start_encounter(b_req), OK)
	await _step_physics(tree, 3)
	(cmd_bar.get_child(2) as Button).pressed.emit() # 打开 ITEM 子菜单
	await _step_physics(tree, 3)

	var bs := rt.battle.get_active_session() as BulletTurnBattleSession
	for _k in range(9):
		_press_key(rt.input, KEY_DOWN)
	await _step_physics(tree, 3)
	assert_eq(bs.get_submenu_index(), 9, "情况 A 初始应选中第 10 项物品")
	assert_true(
		sub_scroll.get_global_rect().grow(2.0).encloses((sub_box.get_child(9) as Button).get_global_rect()),
		"720x480 逻辑视口(640x426)下第 10 项物品应可见"
	)

	# 连续切换 844x390(779x360) -> 960x540(640x360)（零方向键输入），选中项不得移出可视区且无副作用
	for target_sz in [Vector2i(779, 360), Vector2i(640, 360)]:
		tree.root.size = target_sz
		await _step_physics(tree, 5)
		assert_true(main.get_viewport().get_visible_rect().size.is_equal_approx(Vector2(target_sz)), "视口尺寸应已真实变更为 %s" % str(target_sz))
		assert_eq(bs.get_submenu_index(), 9, "缩放到 %s 后不得改变当前选中项" % str(target_sz))
		assert_eq(bs.get_turns_elapsed(), 0, "缩放到 %s 不得推进回合" % str(target_sz))
		assert_eq(bs.get_usable_item_ids().size(), 10, "缩放到 %s 不得误消耗物品" % str(target_sz))
		var btn9 := sub_box.get_child(9) as Button
		assert_true(
			sub_scroll.get_global_rect().grow(2.0).encloses(btn9.get_global_rect()),
			"动态缩放到 %s 后第 10 项物品必须自动保持在 SubmenuScroll 可视区内" % str(target_sz)
		)

	# 玩家手动滚轮上滚浏览列表时，连续多帧不得被强行拉回第 10 项
	var before_manual_v := sub_scroll.scroll_vertical
	assert_true(before_manual_v > 0, "960x540 逻辑视口下处于第 10 项时 scroll_vertical 应大于 0")
	var manual_target_v := maxi(0, before_manual_v - 72)
	sub_scroll.scroll_vertical = manual_target_v
	await _step_physics(tree, 5)
	assert_eq(sub_scroll.scroll_vertical, manual_target_v, "未发生尺寸或光标变化时，手动滚动位置绝不得被自动拉回")

	# 再次动态缩放回 720x480(640x426) -> 960x540(640x360)
	tree.root.size = Vector2i(640, 426)
	await _step_physics(tree, 4)
	tree.root.size = Vector2i(640, 360)
	await _step_physics(tree, 5)

	# R1 回归：弹幕主指令按钮拖动 >= 12px 须防误触；子菜单拖动中途被重建销毁时不得锁死后续主指令点击
	var mercy_cmd_btn := cmd_bar.get_child(3) as Button
	var cmd_down := InputEventScreenTouch.new()
	cmd_down.index = 4
	cmd_down.pressed = true
	cmd_down.position = Vector2(20.0, 20.0)
	mercy_cmd_btn.gui_input.emit(cmd_down)
	var cmd_drag := InputEventScreenDrag.new()
	cmd_drag.index = 4
	cmd_drag.position = Vector2(20.0, 44.0)
	mercy_cmd_btn.gui_input.emit(cmd_drag)
	mercy_cmd_btn.pressed.emit()
	assert_eq(bs.get_selected_command(), BulletTurnBattleSession.Command.ITEM, "拖动主指令按钮时不得误切换主指令")
	var cmd_up := InputEventScreenTouch.new()
	cmd_up.index = 4
	cmd_up.pressed = false
	cmd_up.position = Vector2(20.0, 44.0)
	mercy_cmd_btn.gui_input.emit(cmd_up)
	await tree.process_frame

	var sub_drag_btn := sub_box.get_child(9) as Button
	var sub_down := InputEventScreenTouch.new()
	sub_down.index = 5
	sub_down.pressed = true
	sub_down.position = Vector2(30.0, 30.0)
	sub_drag_btn.gui_input.emit(sub_down)
	var sub_drag := InputEventScreenDrag.new()
	sub_drag.index = 5
	sub_drag.position = Vector2(30.0, 56.0)
	sub_drag_btn.gui_input.emit(sub_drag)
	# 未抬手时键盘移动触发子菜单重建销毁旧按钮，陈旧拖动锁须随之清空
	_press_key(rt.input, KEY_UP)
	await _step_physics(tree, 2)
	(cmd_bar.get_child(3) as Button).pressed.emit()
	await _step_physics(tree, 2)
	assert_eq(bs.get_selected_command(), BulletTurnBattleSession.Command.MERCY, "子菜单拖动中途重建销毁后，点击主指令按钮不得被悬空拖动状态锁死")

	# R2 回归：经由真实 Viewport.push_input() 验证子按钮→ScrollContainer 冒泡坐标一致性（<12px 轻点微抖成功，>=12px 拖动抑误触）
	var vp := main.get_viewport()
	var item_cmd_btn := cmd_bar.get_child(2) as Button
	var item_center := item_cmd_btn.get_global_transform_with_canvas() * (item_cmd_btn.size * 0.5)
	assert_true(item_cmd_btn.position.length() >= 12.0, "ITEM 按钮相对父容器偏移应 >= 12px 以真实覆盖坐标系差异")
	var tap_down := InputEventScreenTouch.new()
	tap_down.index = 6
	tap_down.pressed = true
	tap_down.position = item_center
	vp.push_input(tap_down)
	var tap_mouse_down := InputEventMouseButton.new()
	tap_mouse_down.device = InputEvent.DEVICE_ID_EMULATION
	tap_mouse_down.button_index = MOUSE_BUTTON_LEFT
	tap_mouse_down.pressed = true
	tap_mouse_down.position = item_center
	tap_mouse_down.global_position = item_center
	vp.push_input(tap_mouse_down)
	var tap_jitter := InputEventScreenDrag.new()
	tap_jitter.index = 6
	tap_jitter.position = item_center + Vector2(2.0, 1.0)
	vp.push_input(tap_jitter)
	var tap_mouse_up := InputEventMouseButton.new()
	tap_mouse_up.device = InputEvent.DEVICE_ID_EMULATION
	tap_mouse_up.button_index = MOUSE_BUTTON_LEFT
	tap_mouse_up.pressed = false
	tap_mouse_up.position = item_center + Vector2(2.0, 1.0)
	tap_mouse_up.global_position = item_center + Vector2(2.0, 1.0)
	vp.push_input(tap_mouse_up)
	var tap_up := InputEventScreenTouch.new()
	tap_up.index = 6
	tap_up.pressed = false
	tap_up.position = item_center + Vector2(2.0, 1.0)
	vp.push_input(tap_up)
	await _step_physics(tree, 2)
	assert_eq(bs.get_selected_command(), BulletTurnBattleSession.Command.ITEM, "真实 Viewport 冒泡下伴随 2px 手指微抖的轻点必须正常切换至 ITEM")

	var mercy_vp_btn := cmd_bar.get_child(3) as Button
	var mercy_center := mercy_vp_btn.get_global_transform_with_canvas() * (mercy_vp_btn.size * 0.5)
	var drag_down := InputEventScreenTouch.new()
	drag_down.index = 7
	drag_down.pressed = true
	drag_down.position = mercy_center
	vp.push_input(drag_down)
	var drag_mouse_down := InputEventMouseButton.new()
	drag_mouse_down.device = InputEvent.DEVICE_ID_EMULATION
	drag_mouse_down.button_index = MOUSE_BUTTON_LEFT
	drag_mouse_down.pressed = true
	drag_mouse_down.position = mercy_center
	drag_mouse_down.global_position = mercy_center
	vp.push_input(drag_mouse_down)
	var drag_move := InputEventScreenDrag.new()
	drag_move.index = 7
	drag_move.position = mercy_center + Vector2(0.0, 22.0)
	vp.push_input(drag_move)
	var drag_mouse_up := InputEventMouseButton.new()
	drag_mouse_up.device = InputEvent.DEVICE_ID_EMULATION
	drag_mouse_up.button_index = MOUSE_BUTTON_LEFT
	drag_mouse_up.pressed = false
	drag_mouse_up.position = mercy_center
	drag_mouse_up.global_position = mercy_center
	vp.push_input(drag_mouse_up)
	var drag_up := InputEventScreenTouch.new()
	drag_up.index = 7
	drag_up.pressed = false
	drag_up.position = mercy_center + Vector2(0.0, 22.0)
	vp.push_input(drag_up)
	await _step_physics(tree, 2)
	assert_eq(bs.get_selected_command(), BulletTurnBattleSession.Command.ITEM, "真实 Viewport 冒泡下 22px 触屏拖动不得误切至 MERCY")

	for _k2 in range(9):
		_press_key(rt.input, KEY_DOWN)
	await _step_physics(tree, 3)
	assert_eq(bs.get_submenu_index(), 9)
	assert_true(
		sub_scroll.get_global_rect().grow(2.0).encloses((sub_box.get_child(9) as Button).get_global_rect()),
		"再次缩放到 640x360 后第 10 项物品必须重新可见"
	)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 2)
	assert_eq(bs.get_usable_item_ids().size(), 9, "缩放后按一次确认应精确消耗一次第 10 项物品")
	assert_eq(bs.get_party_snapshot()[0].hp, 17, "按一次确认应精确回复 5 点 HP（12 -> 17）")
	rt.gameplay_flow.cancel_encounter()
	await _step_physics(tree, 2)

	# === 情况 B：最小决斗 14 项指令菜单，按 844x390(779x360) -> 960x540(640x360) -> 720x480(640x426) 动态缩放 ===
	tree.root.size = Vector2i(779, 360)
	await _step_physics(tree, 4)
	var d_req := AuthoringRuntimeHelper.build_battle_request(rt.content_registry, "extra:resize_duel")
	assert_error_code(rt.gameplay_flow.start_encounter(d_req), OK)
	await _step_physics(tree, 3)

	var ds := rt.battle.get_active_session() as MinimalDuelBattleSession
	var d_actions := ds.get_duel_actions()
	assert_eq(d_actions.size(), 14, "10 种物品 + 4 基础指令应构成 14 项决斗指令")
	for _k in range(13):
		_press_key(rt.input, KEY_RIGHT)
	await _step_physics(tree, 3)
	assert_eq(ds.get_selected_action_index(), 13, "情况 B 初始应选中第 14 项「逃跑」")
	assert_eq(d_actions[13]["action_id"], &"flee")
	assert_true(
		cmd_scroll.get_global_rect().grow(2.0).encloses((cmd_bar.get_child(13) as Button).get_global_rect()),
		"844x390 逻辑视口(779x360)下第 14 项「逃跑」应可见"
	)

	# 连续切换 960x540(640x360) -> 720x480(640x426)（零方向键输入），选中项始终保持在 CommandsScroll 可视区内且无副作用
	for target_sz in [Vector2i(640, 360), Vector2i(640, 426)]:
		tree.root.size = target_sz
		await _step_physics(tree, 5)
		assert_true(main.get_viewport().get_visible_rect().size.is_equal_approx(Vector2(target_sz)), "决斗视口尺寸应已真实变更为 %s" % str(target_sz))
		assert_eq(ds.get_selected_action_index(), 13, "决斗缩放到 %s 后不得改变选中项" % str(target_sz))
		assert_eq(ds.get_turns_elapsed(), 0, "决斗缩放到 %s 不得推进回合" % str(target_sz))
		assert_true(rt.battle.is_battle_active(), "决斗缩放到 %s 不得误触发逃跑" % str(target_sz))
		var btn13 := cmd_bar.get_child(13) as Button
		assert_true(
			cmd_scroll.get_global_rect().grow(2.0).encloses(btn13.get_global_rect()),
			"决斗动态缩放到 %s 后第 14 项「逃跑」必须保持在 CommandsScroll 可视区内" % str(target_sz)
		)

	# 手动滚动 CommandsScroll 顶部后不被持续拉回
	var duel_before_v := cmd_scroll.scroll_vertical
	assert_true(duel_before_v > 0, "640x426 下处于第 14 项时 CommandsScroll.scroll_vertical 应大于 0")
	cmd_scroll.scroll_vertical = 0
	await _step_physics(tree, 5)
	assert_eq(cmd_scroll.scroll_vertical, 0, "决斗指令栏手动滚动至顶部后不得被自动拉回")

	# 再次缩放到 640x360 恢复选中项可见，按一次确认准确触发单次逃跑结束战斗
	tree.root.size = Vector2i(640, 360)
	await _step_physics(tree, 5)
	assert_true(
		cmd_scroll.get_global_rect().grow(2.0).encloses((cmd_bar.get_child(13) as Button).get_global_rect()),
		"再次缩放到 640x360 后第 14 项「逃跑」应重新可见"
	)
	var finished_outcomes: Array[int] = []
	var finish_cb := func(res: BattleResult) -> void:
		if res != null:
			finished_outcomes.append(int(res.outcome))
	rt.battle.battle_finished.connect(finish_cb)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 3)
	assert_false(rt.battle.is_battle_active(), "确认第 14 项「逃跑」后战斗应干净结束")
	assert_eq(finished_outcomes.size(), 1, "执行一次确认应只产生一次战斗结束结算")
	assert_eq(finished_outcomes[0], int(BattleResult.Outcome.FLED), "结算结局应为 FLED")
	rt.battle.battle_finished.disconnect(finish_cb)


func test_same_process_restart_new_game_resets_world_and_quests_preserving_meta_and_saves() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var save_dir := _make_temp_abs_dir("t_new_game_reset")
	var main := _spawn_sandbox(save_dir, false)
	await _step_physics(tree, 3)

	var rt: GameRuntime = main.runtime
	var hud := main.get_node("SandboxHud")
	assert_false(rt.save_repository.has_slot("slot_1"), "初始未存盘时 has_slot 应为 false")
	assert_true((hud.get_node("Root/TitleOverlay/TitleMargin/TitleVBox/LoadButton") as Button).text.contains("无存档"))

	# 1. 首次新开档 -> 推进调查任务、获取旗标/药草/金币、写入跨周目档案并保存磁盘槽位
	assert_error_code(await main.call("start_new_game"), OK)
	assert_eq(rt.quest_runner.get_stage("base:cavern_survey"), "idle")
	var v_room := rt.exploration.get_active_room()
	var v_player := v_room.get_node("Player") as CharacterBody2D
	v_player.position = v_room.get_node("VillageGuide").position + Vector2(0.0, 14.0)
	await _face_direction(tree, rt.input, KEY_UP)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 2)
	_press_key(rt.input, KEY_Z) # 接下委托
	await _step_physics(tree, 2)
	_press_key(rt.input, KEY_Z) # 关闭对话
	await _step_physics(tree, 2)
	assert_true(bool(rt.world_state.get_flag("cave_unlocked", false)), "接下委托后应解锁矿洞")
	assert_eq(rt.quest_runner.get_stage("base:cavern_survey"), "investigating", "接下委托后任务应处于 investigating")
	assert_eq(rt.world_state.get_item_count("base:herb"), 1)
	assert_error_code(rt.meta_profile.set_flag("meta_badge", true), OK)
	assert_true((main.call("save_game_to_slot", "slot_1") as SaveOperationResult).ok)
	assert_true(rt.save_repository.has_slot("slot_1"), "保存后 has_slot 应为 true")
	var slot_path := save_dir.path_join("slots").path_join("slot_1.json")
	var saved_bytes := FileAccess.get_file_as_string(slot_path)

	# 2. 同一进程再次调用 start_new_game()：世界状态、任务阶段、访问记录与位置须全部复位，跨周目与磁盘存档保持不动
	assert_error_code(await main.call("start_new_game"), OK, "同进程再次 start_new_game 必须返回 OK")
	assert_false(bool(rt.world_state.get_flag("cave_unlocked", false)), "重开档后 cave_unlocked 必须复位为 false")
	assert_eq(rt.world_state.get_item_count("base:herb"), 0, "重开档后背包药草必须清空")
	assert_eq(rt.quest_runner.get_stage("base:cavern_survey"), "idle", "重开档后任务阶段必须恢复初始 idle")
	var q_state := rt.quest_runner.export_state()
	var visited_arr: Array = q_state["visited"]["base:cavern_survey"]
	assert_eq(visited_arr, ["idle"], "重开档后任务访问记录必须恢复仅含初始阶段 idle")
	assert_eq(rt.exploration.get_active_map_id(), "base:village")
	var v2_player := rt.exploration.get_active_room().get_node("Player") as CharacterBody2D
	assert_true(v2_player.global_position.is_equal_approx(Vector2(150.0, 210.0)), "重开档应回到村庄初始出生点")
	assert_eq(rt.meta_profile.get_flag("meta_badge", false), true, "重开档绝不得清空 MetaProfile 跨周目数据")
	assert_true(rt.save_repository.has_slot("slot_1"), "重开档绝不得删除既有磁盘存档")
	assert_eq(FileAccess.get_file_as_string(slot_path), saved_bytes, "重开档绝不得覆写既有磁盘存档")

	# 3. 重开档后可再次正常接任务推进至 investigating（验证任务定义完好且访问记录未残留）
	v2_player.position = rt.exploration.get_active_room().get_node("VillageGuide").position + Vector2(0.0, 14.0)
	await _face_direction(tree, rt.input, KEY_UP)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 2)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 2)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 2)
	assert_eq(rt.quest_runner.get_stage("base:cavern_survey"), "investigating", "重开档后再次接委托应顺利推进至 investigating")


func test_title_licenses_viewer_three_item_navigation_pagination_scroll_and_offline_completeness() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var save_dir := _make_temp_abs_dir("sandbox_licenses_viewer")
	var main := _spawn_sandbox(save_dir, false)
	await _step_physics(tree, 3)

	var rt: GameRuntime = main.runtime
	var hud := main.get_node("SandboxHud")

	# 1. 离线许可完整性与分页无损性校验（不写死静态组件数量，仅核实运行期真实非空且零缺件）
	var report: Dictionary = _SANDBOX_LICENSE_TEXTS.inspect_offline_completeness()
	assert_true(bool(report.get("ok", false)), "源码仓环境离线许可核查必须全部通过，缺失：%s" % str(report.get("missing_files", [])))
	assert_eq((report.get("missing_files", PackedStringArray()) as PackedStringArray).size(), 0, "不得缺少任何必需许可或素材声明文件")
	assert_eq(int(report.get("section_count", 0)), 4, "应包含 4 个离线许可分段")
	assert_true(int(report.get("godot_license_len", 0)) > 200, "Godot Engine MIT 原文不得为空")
	assert_true(int(report.get("godot_copyright_count", 0)) > 0, "Godot 运行时第三方版权清单不得为空")
	assert_true(int(report.get("godot_third_party_license_count", 0)) > 0, "Godot 运行时第三方许可证正文不得为空")

	var s0: Dictionary = _SANDBOX_LICENSE_TEXTS.build_section(0)
	var s1: Dictionary = _SANDBOX_LICENSE_TEXTS.build_section(1)
	var s2: Dictionary = _SANDBOX_LICENSE_TEXTS.build_section(2)
	var s3: Dictionary = _SANDBOX_LICENSE_TEXTS.build_section(3)
	var j0 := "\n\n".join(s0["pages"])
	var j1 := "\n\n".join(s1["pages"])
	var j2 := "\n\n".join(s2["pages"])
	var j3 := "\n\n".join(s3["pages"])
	assert_true(j0.contains("GNU AFFERO GENERAL PUBLIC LICENSE"), "分段 0 必须包含 AGPLv3 完整原文")
	assert_true(j0.contains("io.github.cybernova2333.starweave.sandbox"), "分段 0 必须包含正式应用标识")
	assert_true(j0.contains("https://github.com/CyberNova2333/starweave"), "分段 0 必须包含对应源码仓库")
	assert_true(j1.contains("v1.6.7-r4") and j1.contains("English Reference Translation"), "分段 1 必须包含中英附加条款原文")
	assert_true(j2.contains("ASSETS_LICENSES.md") and j2.contains("THIRD_PARTY_NOTICES.md") and j2.contains("CC0"), "分段 2 必须包含台账与 Kenney CC0 声明")
	assert_true(j3.contains("Godot Engine") and j3.contains("Copyright:"), "分段 3 必须包含 Godot 许可与运行时第三方版权")
	assert_false(j3.contains("ANDROID_TEMPLATE_NOTICES.txt"), "桌面默认视图不得混入仅限 Android 模板的运行时声明")
	var and_report: Dictionary = _SANDBOX_LICENSE_TEXTS.inspect_offline_completeness(_SANDBOX_LICENSE_TEXTS.DEFAULT_PAGE_CHAR_LIMIT, true)
	assert_true(bool(and_report.get("ok", false)), "Android 离线许可完整性核查必须包含官方 Android 模板额外组件声明")
	assert_true(bool(and_report.get("android_template_notices_included", false)), "Android 模式报告必须标记已纳入 Android 模板声明")
	var s3_android: Dictionary = _SANDBOX_LICENSE_TEXTS.build_section(3, _SANDBOX_LICENSE_TEXTS.DEFAULT_PAGE_CHAR_LIMIT, true)
	assert_true(bool(s3_android.get("ok", false)), "Android 模式分段 3 不得缺件")
	var j3_android := "\n".join(s3_android["pages"] as PackedStringArray)
	assert_true(j3_android.contains("libc++_shared.so") and j3_android.contains("LLVM Exceptions to the Apache 2.0 License"), "Android 模式分段 3 必须包含 libc++_shared.so 及 LLVM 例外全文")
	assert_true(j3_android.contains("androidx.fragment:fragment:1.8.6") and j3_android.contains("kotlinx-coroutines-android"), "Android 模式分段 3 必须包含 AndroidX 与 Kotlin Coroutines 声明")
	assert_true(
		j3_android.contains("ThreeTenBP")
		and j3_android.contains("Stephen Colebourne & Michael Nascimento Santos")
		and j3_android.contains("Redistributions in binary form")
		and j3_android.contains("Neither the name of JSR-310")
		and j3_android.contains("THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS"),
		"Android 模式分段 3 必须包含 Kotlin kotlin.time ThreeTenBP 派生代码的完整 BSD 三条款版权、条件与免责声明"
	)
	assert_true(
		j3_android.contains("Boost Software License - Version 1.0")
		and j3_android.contains("Eric Ford & Hubert Holin 2001"),
		"Android 模式分段 3 必须包含 Kotlin kotlin.math Boost 派生代码声明与许可全文"
	)
	assert_true(
		j3_android.contains("kotlinx.coroutines library.")
		and j3_android.contains("Copyright 2016-2021 JetBrains s.r.o and respective authors and developers"),
		"Android 模式分段 3 必须包含 kotlinx.coroutines 1.6.4 上游 license/NOTICE.txt 正文"
	)
	for sec_d in [s0, s1, s2, s3, s3_android]:
		for pg in (sec_d["pages"] as PackedStringArray):
			assert_true(pg.length() <= _SANDBOX_LICENSE_TEXTS.DEFAULT_PAGE_CHAR_LIMIT + 32, "单页字符数应受分页上限控制以防排版卡顿")

	# 2. 三项标题菜单循环导航（键盘 + 摇杆），同时保留原主标题状态文案
	var preserved_status := "示例保留提示：请先检查内容包后继续。"
	hud.call("set_title_status", preserved_status)
	await _step_physics(tree, 2)
	assert_eq(int(hud.call("get_title_selected_index")), 0, "初始光标应停留在 0（开始新冒险）")
	_press_key(rt.input, KEY_DOWN)
	assert_eq(int(hud.call("get_title_selected_index")), 1, "按↓应选至 1（读取存档）")
	_press_key(rt.input, KEY_DOWN)
	assert_eq(int(hud.call("get_title_selected_index")), 2, "按↓应选至 2（许可与声明）")
	_press_key(rt.input, KEY_DOWN)
	assert_eq(int(hud.call("get_title_selected_index")), 0, "从 2 按↓应循环回 0")
	# 模拟摇杆向上步进：0 -> 2
	rt.input.set_virtual_move_vector(Vector2(0.0, -1.0))
	rt.input.set_virtual_move_vector(Vector2.ZERO)
	assert_eq(int(hud.call("get_title_selected_index")), 2, "摇杆向上步进应从 0 循环至 2（许可与声明）")

	# 3. 确认进入许可只读视图：不触发新游戏或读档，焦点保持 &"title"
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 2)
	assert_true(bool(hud.call("is_licenses_view_open")), "选中第 3 项按确认应打开许可与声明只读视图")
	assert_true(bool(hud.call("is_title_visible")), "许可视图期间标题态仍保持有效，防误触发游戏内暂停或失焦提示")
	assert_eq(rt.focus.get_active_context(), &"title", "许可视图必须复用既有 title 焦点上下文")
	assert_true(rt.exploration.get_active_room() == null, "打开许可视图不得意外进入地图或读档")
	assert_eq(int(hud.call("get_license_section_index")), 0, "默认打开分段 0（项目与源码）")
	assert_eq(int(hud.call("get_license_page_index")), 0, "默认位于第 0 页")

	# 4. 键盘/摇杆/滚轮/触屏拖动滚动 + 左右翻页与跨段切换 + 按 Z 切换分段（零误触新游戏）
	var scroll := hud.get_node("Root/TitleOverlay/TitleMargin/TitleVBox/TitleStatusScroll") as ScrollContainer
	var status_lbl := hud.get_node("Root/TitleOverlay/TitleMargin/TitleVBox/TitleStatusScroll/TitleStatus") as Label
	assert_true(scroll.visible, "许可视图滚动区必须可见")
	_press_key(rt.input, KEY_DOWN)
	_press_key(rt.input, KEY_DOWN)
	assert_true(scroll.scroll_vertical > 0, "在许可视图按↓应向下滚动正文")
	_press_key(rt.input, KEY_UP)
	var after_up := scroll.scroll_vertical
	var wheel_down := InputEventMouseButton.new()
	wheel_down.button_index = MOUSE_BUTTON_WHEEL_DOWN
	wheel_down.pressed = true
	hud.call("_on_scroll_gui_input", wheel_down, scroll, status_lbl)
	assert_true(scroll.scroll_vertical >= after_up, "鼠标滚轮向下应正常滚动许可正文")
	var before_drag := scroll.scroll_vertical
	var t_down := InputEventScreenTouch.new()
	t_down.index = 1
	t_down.pressed = true
	t_down.position = Vector2(200.0, 200.0)
	hud.call("_on_scroll_gui_input", t_down, scroll, status_lbl)
	var t_drag := InputEventScreenDrag.new()
	t_drag.index = 1
	t_drag.position = Vector2(200.0, 140.0)
	hud.call("_on_scroll_gui_input", t_drag, scroll, status_lbl)
	var t_up := InputEventScreenTouch.new()
	t_up.index = 1
	t_up.pressed = false
	t_up.position = Vector2(200.0, 140.0)
	hud.call("_on_scroll_gui_input", t_up, scroll, status_lbl)
	assert_true(scroll.scroll_vertical > before_drag, "单指触屏上滑应正常滚动许可正文")

	var page_count_0 := int(hud.call("get_license_page_count"))
	assert_true(page_count_0 >= 2, "AGPLv3 完整原文分段应至少分页为 2 页")
	_press_key(rt.input, KEY_RIGHT)
	assert_eq(int(hud.call("get_license_page_index")), 1, "按→应翻至第 2 页")
	assert_eq(scroll.scroll_vertical, 0, "翻页后滚动位置应归零")
	_press_key(rt.input, KEY_LEFT)
	assert_eq(int(hud.call("get_license_page_index")), 0, "按←应翻回第 1 页")
	_press_key(rt.input, KEY_LEFT)
	assert_eq(int(hud.call("get_license_section_index")), 3, "首页按←应跨段回到末段（Godot与第三方）")

	# 按 Z 切换至下一段（不穿透触发新游戏）
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 2)
	assert_eq(int(hud.call("get_license_section_index")), 0, "末段按 Z 应切回分段 0")
	assert_true(rt.exploration.get_active_room() == null, "许可视图内按 Z 绝不得触发新游戏")

	# 点击分段按钮直接切换至分段 2 与分段 3
	(hud.get_node("Root/TitleOverlay/TitleMargin/TitleVBox/LicenseTabsRow/TabAssetsBtn") as Button).emit_signal("pressed")
	assert_eq(int(hud.call("get_license_section_index")), 2, "点击署名与素材按钮应切换至分段 2")
	(hud.get_node("Root/TitleOverlay/TitleMargin/TitleVBox/LicenseTabsRow/TabGodotBtn") as Button).emit_signal("pressed")
	assert_eq(int(hud.call("get_license_section_index")), 3, "点击 Godot与第三方 按钮应切换至分段 3")

	# 5. 横屏、开启虚拟触控窄安全走廊（4 列 -> 2 列，含直接边距接口与真实虚拟触控切换路径）与竖屏窗口自适应，
	# 同时核对面板位置（position）与右下边界（end），确保首次切换即收敛、无持续布局刷新且不超出逻辑视口
	var tabs_grid := hud.get_node("Root/TitleOverlay/TitleMargin/TitleVBox/LicenseTabsRow") as GridContainer
	var title_panel := hud.get_node("Root/TitleOverlay") as PanelContainer
	var page_info_lbl := hud.get_node("Root/TitleOverlay/TitleMargin/TitleVBox/LicenseNavRow/PageInfoLabel") as Label
	_saved_root_size = tree.root.size
	tree.root.size = Vector2i(640, 360)
	await _step_physics(tree, 2)
	hud.call("set_overlay_horizontal_insets", 0.0, 0.0)
	hud.call("_sync_overlays_layout")
	await _step_physics(tree, 1)
	var vp_land := tree.root.get_visible_rect().size
	var r_wide := title_panel.get_rect()
	assert_eq(tabs_grid.columns, 4, "640×360 宽屏无触控遮挡下 4 个分段按钮应 4 列横排")
	assert_true(page_info_lbl.text.contains("Godot与第三方"), "宽屏下页码标签应保留当前分段名称")
	assert_true(
		r_wide.position.x >= 0.0 and r_wide.position.y >= 0.0
		and r_wide.end.x <= vp_land.x + 0.5 and r_wide.end.y <= vp_land.y + 0.5
		and r_wide.size.x <= vp_land.x and r_wide.size.y <= vp_land.y,
		"640×360 下许可面板位置与尺寸均不得超出逻辑视口"
	)

	# 5a. 直接调用布局边距接口模拟左右 150px 窄安全走廊（首次切换，不翻页，1 物理帧内收敛）
	hud.call("set_overlay_horizontal_insets", 150.0, 150.0)
	await _step_physics(tree, 1)
	var r_narrow := title_panel.get_rect()
	assert_eq(tabs_grid.columns, 2, "触控窄安全走廊下分段按钮应自动折为 2 列避免文字挤压裁切")
	assert_false(page_info_lbl.text.contains("Godot与第三方"), "窄安全走廊下页码标签应切换为紧凑页码以防微裁")
	assert_true(
		r_narrow.position.x >= 148.0 and r_narrow.end.x <= vp_land.x - 148.0
		and r_narrow.position.y >= 0.0 and r_narrow.end.y <= vp_land.y + 0.5
		and r_narrow.size.x <= 342.0 and r_narrow.size.y <= vp_land.y,
		"窄安全走廊下许可面板应避开左右虚拟触控且不超出视口"
	)
	assert_false(bool(hud.get("_deferred_layout_pending")), "延迟布局刷新完成后不得继续保持挂起标记")
	await _step_physics(tree, 3)
	assert_eq(title_panel.get_rect(), r_narrow, "窄安全走廊收敛后多帧内面板位置与尺寸应保持稳定无抖动")

	# 5b. 真实用户虚拟触控开关路径（main._on_virtual_controls_toggled(true/false)），不翻页直接验证
	hud.call("set_overlay_horizontal_insets", 0.0, 0.0)
	await _step_physics(tree, 1)
	main.call("_on_virtual_controls_toggled", true)
	await _step_physics(tree, 1)
	var r_vc := title_panel.get_rect()
	assert_eq(tabs_grid.columns, 2, "真实开启虚拟触控后分段按钮应自动折为 2 列")
	assert_true(
		r_vc.position.x >= 0.0 and r_vc.position.y >= 0.0
		and r_vc.end.x <= vp_land.x + 0.5 and r_vc.end.y <= vp_land.y + 0.5
		and r_vc.size.x < 360.0 and r_vc.size.y <= vp_land.y,
		"真实开启虚拟触控后许可面板顶部与底部均须严格落在 640×360 逻辑视口内"
	)
	await _step_physics(tree, 2)
	assert_eq(title_panel.get_rect(), r_vc, "开启虚拟触控收敛后多帧内应无持续重排或闪烁")
	main.call("_on_virtual_controls_toggled", false)
	await _step_physics(tree, 1)
	var r_vc_off := title_panel.get_rect()
	assert_eq(tabs_grid.columns, 4, "关闭虚拟触控后分段按钮应恢复 4 列横排")
	assert_true(
		r_vc_off.position.x >= 0.0 and r_vc_off.position.y >= 0.0
		and r_vc_off.end.x <= vp_land.x + 0.5 and r_vc_off.end.y <= vp_land.y + 0.5,
		"关闭虚拟触控恢复宽屏后许可面板位置与尺寸均不得超出视口"
	)

	# 5c. 竖屏窗口（420×760 -> expand 下逻辑视口 640×1158）面板须完整落在逻辑视口内
	tree.root.size = Vector2i(420, 760)
	await _step_physics(tree, 2)
	var vp_port := tree.root.get_visible_rect().size
	var r_port := title_panel.get_rect()
	assert_true(
		r_port.position.x >= 0.0 and r_port.position.y >= 0.0
		and r_port.end.x <= vp_port.x + 0.5 and r_port.end.y <= vp_port.y + 0.5
		and r_port.size.x <= vp_port.x and r_port.size.y <= vp_port.y,
		"竖屏窗口下许可面板位置与尺寸均不得超出逻辑视口"
	)
	tree.root.size = _saved_root_size
	await _step_physics(tree, 2)

	# 6. 四种返回路径（X / 虚拟 X / Esc / 返回按钮）均关闭许可视图、保留索引 2、恢复原状态文本且不穿透暂停或新游戏
	_press_key(rt.input, KEY_X)
	await _step_physics(tree, 2)
	assert_false(bool(hud.call("is_licenses_view_open")), "按 X 应关闭许可视图返回主标题")
	assert_eq(int(hud.call("get_title_selected_index")), 2, "返回主标题时光标应保持在 2（许可与声明）")
	assert_eq(String(hud.call("get_title_status_text")), preserved_status, "返回主标题时必须恢复进入前的状态提示")
	assert_false(main.get_node("PauseSaveMenu").is_open(), "返回主标题不得误开暂停菜单")
	assert_true(rt.exploration.get_active_room() == null, "按 X 返回不得穿透触发开始游戏")

	# 重新打开 -> 虚拟 X（ACTION_CANCEL）返回主标题
	hud.call("open_licenses_view", 0)
	assert_true(bool(hud.call("is_licenses_view_open")))
	rt.input.set_action_pressed(InputActionService.ACTION_CANCEL, true)
	rt.input.set_action_pressed(InputActionService.ACTION_CANCEL, false)
	await _step_physics(tree, 2)
	assert_false(bool(hud.call("is_licenses_view_open")), "触按虚拟 X 应关闭许可视图返回主标题")
	assert_eq(int(hud.call("get_title_selected_index")), 2, "虚拟 X 返回后光标应保持在 2")

	# 重新打开 -> 按 Esc（ACTION_MENU）在许可视图上下文内返回主标题
	(hud.get_node("Root/TitleOverlay/TitleMargin/TitleVBox/LicensesButton") as Button).emit_signal("pressed")
	await _step_physics(tree, 2)
	assert_true(bool(hud.call("is_licenses_view_open")), "点击许可与声明按钮应打开许可视图")
	_press_key(rt.input, KEY_ESCAPE)
	await _step_physics(tree, 2)
	assert_false(bool(hud.call("is_licenses_view_open")), "在许可视图按 Esc（ACTION_MENU）应返回主标题")
	assert_eq(int(hud.call("get_title_selected_index")), 2, "按 Esc 返回后光标应保持在 2")
	assert_false(main.get_node("PauseSaveMenu").is_open(), "按 Esc 返回主标题绝不得打开暂停菜单")

	# 再次打开 -> 点击返回按钮 -> 再按↓回到 0 确认进入雾灯村
	hud.call("open_licenses_view", 1)
	assert_true(bool(hud.call("is_licenses_view_open")))
	(hud.get_node("Root/TitleOverlay/TitleMargin/TitleVBox/LicenseNavRow/BackTitleBtn") as Button).emit_signal("pressed")
	await _step_physics(tree, 2)
	assert_false(bool(hud.call("is_licenses_view_open")), "点击返回按钮应关闭许可视图")
	_press_key(rt.input, KEY_DOWN)
	assert_eq(int(hud.call("get_title_selected_index")), 0)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 5)
	assert_false(bool(hud.call("is_title_visible")), "退出许可视图后原开始新冒险操作必须正常进入游戏")
	assert_eq(rt.exploration.get_active_map_id(), "base:village")

	# 7. 启动错误与安全模式入口在许可视图打开期间被唤起时不受干扰
	hud.call("show_title", "", false)
	hud.call("open_licenses_view", 0)
	assert_true(bool(hud.call("is_licenses_view_open")))
	hud.call("show_boot_error", "模拟启动故障", "诊断详情", true)
	assert_false(bool(hud.call("is_licenses_view_open")), "切换至启动错误界面时必须自动关闭许可视图")
	assert_true(bool(hud.call("is_boot_error_visible")), "启动错误诊断界面必须正常展示")
	assert_true(bool(hud.call("is_safe_mode_button_visible")), "允许安全模式时必须展示安全模式按钮")

	# 8. Android 系统 CJK 标点回退字体构造辅助（仅使用系统自带字体，不打包额外字体资产）
	var cjk_fallback: Font = main.get_script().call("build_system_cjk_fallback_font")
	if cjk_fallback != null:
		assert_true(cjk_fallback.has_char(0x41), "合并回退字体必须保留 ASCII 拉丁字形")
		assert_true(cjk_fallback.has_char(0x4E2D), "合并回退字体必须覆盖中文汉字")
		assert_true(cjk_fallback.has_char(0xFF08) and cjk_fallback.has_char(0xFF09) and cjk_fallback.has_char(0x3002), "合并回退字体必须覆盖全角括号与句号（U+FF08/U+FF09/U+3002）")


func test_large_custom_enemy_textures_preserve_battle_viewport_layout() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	_saved_root_size = tree.root.size
	tree.root.size = Vector2i(640, 360)

	var save_dir := _make_temp_abs_dir("t_large_enemy_tex")
	var main := _spawn_sandbox(save_dir, true)
	await _step_physics(tree, 4)
	var rt: GameRuntime = main.runtime
	await _wait_for_map(tree, rt.exploration, "base:village")
	main.call("_on_virtual_controls_toggled", true)
	await _step_physics(tree, 3)

	var bat_ov := main.get_node("BattleOverlay") as DefaultBattleOverlay
	var frame := bat_ov.get_node("Root/Frame") as Control
	var enemies_scroll := bat_ov.get_node("Root/Frame/Margin/VBox/EnemiesScroll") as ScrollContainer
	var enemies_box := bat_ov.get_node("Root/Frame/Margin/VBox/EnemiesScroll/EnemiesBox") as HBoxContainer
	var arena_holder := bat_ov.get_node("Root/Frame/Margin/VBox/StagePanel/StageMargin/StageBox/ArenaHolder") as Control
	var sub_scroll := bat_ov.get_node("Root/Frame/Margin/VBox/StagePanel/StageMargin/StageBox/SubmenuScroll") as ScrollContainer
	var cmd_scroll := bat_ov.get_node("Root/Frame/Margin/VBox/CommandsScroll") as ScrollContainer
	var cmd_bar := bat_ov.get_node("Root/Frame/Margin/VBox/CommandsScroll/CommandsBar") as Container
	var bottom_bar := bat_ov.get_node("Root/Frame/Margin/VBox/BottomBar") as Control

	var make_tex := func(w: int, h: int, col: Color) -> ImageTexture:
		var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
		img.fill(col)
		return ImageTexture.create_from_image(img)

	var tex_128: ImageTexture = make_tex.call(128, 128, Color(0.2, 0.7, 0.9, 1.0))
	var tex_256: ImageTexture = make_tex.call(256, 256, Color(0.9, 0.3, 0.2, 1.0))
	var tex_wide: ImageTexture = make_tex.call(256, 96, Color(0.4, 0.85, 0.4, 1.0))

	# 1. 通过 default_enemy_texture 注入 128x128 与 256x256 大尺寸贴图（单敌，640x360 逻辑视口 + 虚拟触控开启）
	bat_ov.enemy_textures = {}
	bat_ov.default_enemy_texture = tex_128
	var req := BattleRequest.create("enc:big_tex_single", [{
		"id": "big_boss",
		"display_name": "测试大魔物",
		"max_hp": 40,
		"atk": 2,
		"def": 0,
		"dialogue_lines": ["低吼！"],
		"bullet_duration_sec": 1.0,
	}])
	assert_error_code(rt.gameplay_flow.start_encounter(req), OK)
	await _step_physics(tree, 3)

	var vr := main.get_viewport().get_visible_rect()
	for big_tex in [tex_128, tex_256]:
		bat_ov.default_enemy_texture = big_tex
		bat_ov.set("_cached_enemy_sig", "")
		await _step_physics(tree, 3)
		assert_eq(enemies_box.get_child_count(), 1)
		var card := enemies_box.get_child(0) as Control
		var tr := card.get_child(0).get_child(0) as TextureRect
		assert_eq(tr.expand_mode, TextureRect.EXPAND_IGNORE_SIZE, "敌人 TextureRect 必须启用 EXPAND_IGNORE_SIZE")
		assert_eq(tr.stretch_mode, TextureRect.STRETCH_KEEP_ASPECT_CENTERED, "敌人贴图必须保持比例居中")
		assert_true(card.size.y <= 68.0, "大尺寸敌人贴图不得撑高敌人卡片：%s" % str(card.size))
		assert_true(enemies_scroll.get_global_rect().end.y <= vr.end.y, "敌人栏必须位于可见视口内")
		assert_true(cmd_scroll.get_global_rect().end.y <= vr.end.y + 1.0, "主指令栏必须完整位于可见视口内")
		assert_true(bottom_bar.get_global_rect().end.y <= vr.end.y + 1.0, "底部状态栏必须完整位于可见视口内")
		assert_true(frame.get_global_rect().end.y <= vr.end.y + 1.0, "战斗主框体不得超出可见视口下边界")

	# 打开子菜单并点击 ACT 推进到弹幕躲避阶段，验证子菜单与弹幕躲避区均处于 [0, 360] 可视范围内
	(cmd_bar.get_child(1) as Button).pressed.emit()
	await _step_physics(tree, 3)
	assert_true(sub_scroll.visible)
	assert_true(sub_scroll.get_global_rect().position.y >= 0.0 and sub_scroll.get_global_rect().end.y <= vr.end.y + 1.0, "子菜单必须位于可见视口内")
	_press_key(rt.input, KEY_Z) # 执行 ACT -> ENEMY_DIALOGUE
	await _step_physics(tree, 2)
	_press_key(rt.input, KEY_Z) # 推进对白 -> BULLET_PHASE
	await _step_physics(tree, 3)
	var bs := rt.battle.get_active_session() as BulletTurnBattleSession
	assert_eq(bs.get_phase(), BulletTurnBattleSession.Phase.BULLET_PHASE)
	var arena_r := arena_holder.get_global_rect()
	assert_true(arena_holder.visible and arena_r.size.y >= 90.0, "弹幕躲避区必须具有有效可见高度：%s" % str(arena_r))
	assert_true(arena_r.position.y >= 0.0 and arena_r.end.y <= vr.end.y + 1.0, "256x256 敌人贴图下弹幕区绝不得被挤出 640x360 视口：%s" % str(arena_r))
	assert_error_code(rt.gameplay_flow.cancel_encounter(), OK)
	await _step_physics(tree, 3)

	# 2. 通过 enemy_textures 按敌人 ID 覆写 256x256 与 256x96 非方形大图（双敌），验证同样不撑爆布局
	bat_ov.default_enemy_texture = null
	bat_ov.enemy_textures = {"big_a": tex_256, "big_b": tex_wide}
	var req2 := BattleRequest.create("enc:big_tex_map", [
		{"id": "big_a", "display_name": "巨像A", "max_hp": 30, "atk": 2, "def": 0, "dialogue_lines": ["..."]},
		{"id": "big_b", "display_name": "宽翼B", "max_hp": 30, "atk": 2, "def": 0, "dialogue_lines": ["..."]},
	])
	assert_error_code(rt.gameplay_flow.start_encounter(req2), OK)
	await _step_physics(tree, 3)
	assert_eq(enemies_box.get_child_count(), 2)
	for idx in range(2):
		var c := enemies_box.get_child(idx) as Control
		assert_true(c.size.y <= 68.0, "enemy_textures 覆写大图不得撑高第 %d 张敌人卡片：%s" % [idx, str(c.size)])
	assert_true(cmd_scroll.get_global_rect().end.y <= vr.end.y + 1.0, "enemy_textures 覆写大图下主指令栏仍可见")
	assert_true(bottom_bar.get_global_rect().end.y <= vr.end.y + 1.0, "enemy_textures 覆写大图下底部栏仍可见")
	assert_error_code(rt.gameplay_flow.cancel_encounter(), OK)
	await _step_physics(tree, 2)


static func _make_stage2_precheck_fail_room_scene() -> PackedScene:
	var root := Node2D.new()
	root.name = "Stage2PrecheckFailRoom"
	var scr := GDScript.new()
	scr.source_code = "extends Node2D\nfunc _init() -> void:\n\tqueue_free()\n"
	scr.reload()
	root.set_script(scr)
	var packed := PackedScene.new()
	packed.pack(root)
	root.free()
	return packed


static func _make_late_fail_room_scene() -> PackedScene:
	var root := Node2D.new()
	root.name = "LateFailRoom"
	var scr := GDScript.new()
	scr.source_code = "extends Node2D\nfunc _ready() -> void:\n\tqueue_free()\n"
	scr.reload()
	root.set_script(scr)
	var player := CharacterBody2D.new()
	player.name = "Player"
	root.add_child(player)
	player.owner = root
	var entries := Node2D.new()
	entries.name = "Entries"
	root.add_child(entries)
	entries.owner = root
	var def_marker := Marker2D.new()
	def_marker.name = "default"
	entries.add_child(def_marker)
	def_marker.owner = root
	var packed := PackedScene.new()
	packed.pack(root)
	root.free()
	return packed


static func _make_one_shot_room_scene(tag: String) -> PackedScene:
	var root := Node2D.new()
	root.name = "OneShotRoom_" + tag
	var scr := GDScript.new()
	scr.source_code = (
		"extends Node2D\n"
		+ "static var _enters: int = 0\n"
		+ "func _ready() -> void:\n"
		+ "\t_enters += 1\n"
		+ "\tif _enters > 1:\n"
		+ "\t\tqueue_free()\n"
	)
	scr.reload()
	root.set_script(scr)
	var player := CharacterBody2D.new()
	player.name = "Player"
	root.add_child(player)
	player.owner = root
	var entries := Node2D.new()
	entries.name = "Entries"
	root.add_child(entries)
	entries.owner = root
	var def_marker := Marker2D.new()
	def_marker.name = "default"
	entries.add_child(def_marker)
	def_marker.owner = root
	var packed := PackedScene.new()
	packed.pack(root)
	root.free()
	return packed


static func _make_test_encounter_resource(encounter_id: String, enemy_count: int, mode_id: StringName) -> EncounterResource:
	var enc := EncounterResource.new()
	enc.id = encounter_id
	enc.display_name = "测试多敌遭遇%d" % enemy_count
	enc.battle_mode_id = mode_id
	enc.allow_flee = true
	var list: Array[EnemyResource] = []
	for i in range(enemy_count):
		var foe := EnemyResource.new()
		foe.id = "test_foe_%d" % (i + 1)
		foe.display_name = "测试魔物%d" % (i + 1)
		foe.max_hp = 14 + i * 2
		foe.atk = 3
		foe.def = 0
		foe.dialogue_lines = PackedStringArray(["呼啸！"])
		var act := EnemyActResource.new()
		act.id = "calm"
		act.label = "安抚"
		act.spare_delta = 1
		foe.acts = [act]
		list.append(foe)
	enc.enemies = list
	return enc


static func _wait_for_recovery(tree: SceneTree, main: Node2D, exploration: ExplorationRunner, expected_map_id: String) -> void:
	var deadline := Time.get_ticks_msec() + 2000
	while Time.get_ticks_msec() < deadline:
		if not bool(main.get("_busy_flow")) and exploration.get_active_map_id() == expected_map_id and not exploration.is_entering_map():
			await _step_physics(tree, 2)
			return
		await tree.process_frame


func _spawn_sandbox(save_dir: String, skip_title: bool) -> Node2D:
	var tree := Engine.get_main_loop() as SceneTree
	var inst := _MAIN_SCENE.instantiate() as Node2D
	inst.set("save_dir_override", save_dir)
	inst.set("disable_player_packs", true)
	inst.set("skip_title_on_ready", skip_title)
	inst.set("map_transition_fade_sec", 0.0)
	tree.root.add_child(inst)
	_hosts.append(inst)
	return inst


static func _face_direction(tree: SceneTree, input_svc: InputActionService, key: Key) -> void:
	var ev_down := InputEventKey.new()
	ev_down.physical_keycode = key
	ev_down.keycode = key
	ev_down.pressed = true
	input_svc.feed_input_event(ev_down)
	await tree.physics_frame
	await tree.physics_frame
	var ev_up := InputEventKey.new()
	ev_up.physical_keycode = key
	ev_up.keycode = key
	ev_up.pressed = false
	input_svc.feed_input_event(ev_up)
	await tree.process_frame


static func _press_key(input_svc: InputActionService, key: Key) -> void:
	var ev_down := InputEventKey.new()
	ev_down.physical_keycode = key
	ev_down.keycode = key
	ev_down.pressed = true
	input_svc.feed_input_event(ev_down)
	var ev_up := InputEventKey.new()
	ev_up.physical_keycode = key
	ev_up.keycode = key
	ev_up.pressed = false
	input_svc.feed_input_event(ev_up)


static func _tap_virtual_button(vc: VirtualControlsOverlay, action: StringName) -> void:
	var rect := vc.get_action_button_global_rect(action)
	var center := rect.get_center()
	var down := InputEventScreenTouch.new()
	down.index = 7
	down.pressed = true
	down.position = center
	vc.feed_touch_event(down)
	var up := InputEventScreenTouch.new()
	up.index = 7
	up.pressed = false
	up.position = center
	vc.feed_touch_event(up)


static func _drag_virtual_joystick(vc: VirtualControlsOverlay, dir: Vector2) -> void:
	var rect := vc.get_joystick_global_rect()
	var center := rect.get_center()
	var radius := rect.size.x * 0.48
	var down := InputEventScreenTouch.new()
	down.index = 3
	down.pressed = true
	down.position = center
	vc.feed_touch_event(down)
	var drag := InputEventScreenDrag.new()
	drag.index = 3
	drag.position = center + dir.normalized() * radius
	vc.feed_touch_event(drag)
	var up := InputEventScreenTouch.new()
	up.index = 3
	up.pressed = false
	up.position = center
	vc.feed_touch_event(up)


static func _wait_for_map(tree: SceneTree, exploration: ExplorationRunner, expected_map_id: String) -> void:
	var deadline := Time.get_ticks_msec() + 1500
	while Time.get_ticks_msec() < deadline:
		if exploration.get_active_map_id() == expected_map_id and not exploration.is_entering_map():
			await _step_physics(tree, 2)
			return
		await tree.process_frame


static func _step_physics(tree: SceneTree, frames: int) -> void:
	for _i in range(frames):
		await tree.physics_frame
	await tree.process_frame


func _make_temp_abs_dir(tag: String) -> String:
	var abs_dir := ProjectSettings.globalize_path(
		"user://sandbox_test_%s_%d_%d" % [tag, Time.get_ticks_usec(), _tmp_dirs.size()]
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
	var item := d.get_next()
	while not item.is_empty():
		if item != "." and item != "..":
			var full := abs_dir.path_join(item)
			if d.current_is_dir():
				_remove_tree(full)
			else:
				DirAccess.remove_absolute(full)
		item = d.get_next()
	d.list_dir_end()
	DirAccess.remove_absolute(abs_dir)
