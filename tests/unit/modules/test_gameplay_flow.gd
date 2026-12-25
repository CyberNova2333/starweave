# SPDX-License-Identifier: AGPL-3.0-only
# 本文件适用 GNU AGPL-3.0-only 及根目录 LICENSE-ADDITIONAL_TERMS-zh-CN.md 附加条款。
extends HeadlessTestCase
## 用同一主场景中的真实探索、战斗与原生服务验证遭遇往返。

var _stage: Node2D
var _world: WorldState
var _focus: FocusStackService
var _life: AppLifecycleService
var _input: InputActionService
var _camera: CameraService
var _audio: AudioService
var _maps: ExplorationRunner
var _battle: BattleRunner
var _flow: GameplayFlowCoordinator
var _resume_errors: Array[Error] = []
var _resumed: Array[String] = []
var _outcomes: Array[int] = []


func before_each() -> void:
	_stage = Node2D.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(_stage)
	var host := EngineHost.new()
	var rooms := Node2D.new()
	var arenas := Node2D.new()
	var lens := Camera2D.new()
	_focus = FocusStackService.new()
	_life = AppLifecycleService.new()
	_input = InputActionService.new()
	_camera = CameraService.new()
	_audio = AudioService.new()
	_maps = ExplorationRunner.new()
	_battle = BattleRunner.new()
	_flow = GameplayFlowCoordinator.new()
	for node in [host, rooms, arenas, lens, _focus, _life, _input, _camera, _audio, _maps, _battle, _flow]:
		_stage.add_child(node)
	_input.bind_services(_focus, _life)
	assert_error_code(_camera.bind_camera(lens), OK)
	_world = WorldState.new()
	var hero := CharacterRecord.create("hero", "旅人", 20, 20)
	hero.stats["atk"] = 10
	assert_error_code(_world.upsert_character(hero), OK)
	assert_error_code(_world.set_party_order(PackedStringArray(["hero"])), OK)
	var catalog := ActionCatalog.new()
	assert_error_code(catalog.register_builtin_actions(), OK)
	catalog.seal()
	var maps := ImplementationSet.new(TopDownExplorationMode.new())
	var battles := ImplementationSet.new(BulletTurnBattleSession.new())
	assert_error_code(maps.add(&"side", SideScrollExplorationMode.new()), OK)
	assert_error_code(battles.add(&"duel", MinimalDuelBattleSession.new()), OK)
	assert_error_code(host.start([maps, battles]), OK)
	assert_error_code(_maps.configure(rooms, _world, _input, _focus, _life, null, _camera, _audio), OK)
	assert_error_code(_battle.configure(arenas, _world, _input, _focus, _life, catalog, _audio), OK)
	assert_error_code(_maps.bind_mode_set(maps), OK)
	assert_error_code(_battle.bind_battle_mode_set(battles), OK)
	assert_error_code(_maps.register_map("village", _room_scene()), OK)
	assert_error_code(_maps.register_map("cave", _room_scene(), &"side"), OK)
	assert_error_code(_audio.play_bgm(&"field", AudioStreamGenerator.new()), OK)


func _connect_flow() -> void:
	assert_error_code(_flow.configure(_maps, _battle), OK)
	_flow.map_resume_failed.connect(func(err: Error) -> void: _resume_errors.append(err))
	_maps.map_resumed.connect(func(id: String) -> void: _resumed.append(id))
	_battle.battle_finished.connect(func(result: BattleResult) -> void: _outcomes.append(result.outcome))


func after_each() -> void:
	_audio.stop_bgm()
	_stage.free()
	# 让无头音频后端完成已停止播放实例的回收，单独运行此套件也能干净退出。
	await (Engine.get_main_loop() as SceneTree).create_timer(0.1).timeout


func _room_scene() -> PackedScene:
	var room := Node2D.new()
	var actor := CharacterBody2D.new()
	actor.name = "Player"
	room.add_child(actor)
	actor.owner = room
	var scene := PackedScene.new()
	assert_error_code(scene.pack(room), OK)
	room.free()
	return scene


func _request(mode: StringName = &"duel", id: String = "trail") -> BattleRequest:
	var request := BattleRequest.create(id, [{
		"id": "scout", "max_hp": 4, "can_spare": true, "gold_reward": 3,
	}], mode)
	request.bgm_id = &"encounter"
	request.bgm_stream = AudioStreamGenerator.new()
	return request


func _win_duel() -> void:
	var duel := _battle.get_active_session() as MinimalDuelBattleSession
	assert_error_code(duel.submit_duel_action(&"strike"), OK)
	assert_true(_battle.poll_completion())
	assert_false(_battle.poll_completion())


func test_two_maps_by_two_battle_modes_restore_same_room_position_camera_focus_and_music() -> void:
	_connect_flow()
	_maps.encounter_requested.connect(func(trigger: EncounterTrigger) -> void:
		assert_error_code(_flow.start_encounter(_request(trigger.battle_mode_id, trigger.encounter_id)), OK)
	)
	for map_id: String in ["village", "cave"]:
		assert_error_code(await _maps.enter_map(map_id), OK)
		assert_eq(_maps.get_active_mode_id(), &"side" if map_id == "cave" else &"")
		var room := _maps.get_active_room() as Node2D
		var actor := room.get_node("Player") as CharacterBody2D
		var origin := Vector2(91, 48)
		actor.position = origin
		for mode: StringName in [&"", &"duel"]:
			assert_error_code(_maps.emit_encounter(EncounterTrigger.create("trail", mode)), OK)
			assert_true(_maps.is_suspended())
			assert_false(room.visible)
			assert_false(room.can_process())
			assert_false(_maps.can_accept_gameplay_control())
			assert_eq(_battle.get_active_mode_id(), mode)
			assert_eq(_focus.get_active_context(), BattleRunner.BATTLE_FOCUS_CONTEXT)
			assert_eq(_audio.get_current_bgm_id(), &"encounter")
			assert_eq(_audio.get_bgm_stack_depth(), 1)
			_input.set_virtual_move_vector(Vector2.RIGHT)
			_maps.step_physics(0.1)
			assert_eq(actor.position, origin)
			actor.position = Vector2.ZERO
			_camera.set_follow_target(null)
			if mode == &"duel":
				_win_duel()
			else:
				var turn := _battle.get_active_session() as BulletTurnBattleSession
				assert_error_code(turn.submit_player_action(BulletTurnBattleSession.Command.FIGHT), OK)
				assert_true(_battle.poll_completion())
			assert_eq(_maps.get_active_room(), room)
			assert_true(room.visible and room.can_process())
			assert_eq(actor.position, origin)
			assert_eq(_world.get_location().map_id, map_id)
			assert_eq(_camera.get_follow_target(), actor)
			assert_true(_maps.can_accept_gameplay_control())
			assert_eq(_focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT)
			assert_eq(_audio.get_current_bgm_id(), &"field")
			assert_eq(_audio.get_bgm_stack_depth(), 0)
			assert_eq(_input.get_move_vector(), Vector2.ZERO)
	assert_eq(_world.get_item_count("currency:gold"), 12)
	assert_eq(_resumed, ["village", "village", "cave", "cave"])
	assert_true(_resume_errors.is_empty())


func test_spare_and_flee_return_but_defeat_waits_for_game_revival() -> void:
	_connect_flow()
	assert_error_code(await _maps.enter_map("cave"), OK)
	var room := _maps.get_active_room()
	for action: StringName in [&"spare", &"flee"]:
		assert_error_code(_flow.start_encounter(_request()), OK)
		var duel := _battle.get_active_session() as MinimalDuelBattleSession
		assert_error_code(duel.submit_duel_action(action), OK)
		assert_true(_battle.poll_completion())
		assert_false(_maps.is_suspended())
	var defeat := BattleRequest.create("guard", [{"id": "guard", "max_hp": 60, "atk": 80}], &"duel")
	assert_error_code(_flow.start_encounter(defeat), OK)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
	assert_eq(_outcomes, [BattleResult.Outcome.SPARED, BattleResult.Outcome.FLED, BattleResult.Outcome.DEFEATED])
	assert_eq(_resumed, ["cave", "cave"])
	assert_eq(_world.get_character("hero").hp, 20)
	assert_true(_maps.is_suspended())
	assert_false(_battle.is_battle_active())
	assert_error_code(_flow.start_encounter(_request()), ERR_BUSY)
	assert_error_code(_maps.resume_suspended_map(), OK)
	assert_eq(_maps.get_active_room(), room)
	assert_error_code(_flow.start_encounter(_request()), OK)
	assert_error_code(_flow.cancel_encounter(), OK)
	assert_true(_resume_errors.is_empty())


func test_invalid_request_suspend_start_settlement_and_cancel_failures_do_not_overlap() -> void:
	_connect_flow()
	assert_error_code(_flow.start_encounter(_request()), ERR_DOES_NOT_EXIST)
	assert_false(_battle.is_battle_active())
	assert_error_code(await _maps.enter_map("village"), OK)
	var room := _maps.get_active_room()
	assert_error_code(_flow.start_encounter(null), ERR_INVALID_PARAMETER)
	assert_error_code(_flow.start_encounter(BattleRequest.new()), ERR_INVALID_PARAMETER)
	assert_true(_resumed.is_empty())
	assert_error_code(_flow.start_encounter(_request(&"missing")), ERR_DOES_NOT_EXIST)
	assert_eq(_resumed, ["village"])
	var errors: Array[Error] = []
	_battle.battle_settlement_failed.connect(func(_r: BattleResult, err: Error) -> void: errors.append(err))
	var bad := _request()
	bad.reward_actions = [{"action": "unknown", "params": {}}]
	assert_error_code(_flow.start_encounter(bad), OK)
	_win_duel()
	assert_eq(errors, [ERR_DOES_NOT_EXIST])
	assert_eq(_resumed, ["village", "village"])
	assert_error_code(_flow.start_encounter(_request()), OK)
	assert_error_code(_flow.start_encounter(_request()), ERR_BUSY)
	assert_error_code(_flow.cancel_encounter(), OK)
	assert_error_code(_flow.cancel_encounter(), ERR_DOES_NOT_EXIST)
	assert_eq(_resumed.size(), 3)
	assert_eq(_maps.get_active_room(), room)
	assert_eq(_audio.get_bgm_stack_depth(), 0)
	assert_eq(_world.get_item_count("currency:gold"), 0)
	assert_true(_outcomes.is_empty() and _resume_errors.is_empty())
	# 同一遭遇编号的独立战斗仍由游戏持有。
	assert_error_code(_battle.start_battle(_request()), OK)
	assert_error_code(_flow.cancel_encounter(), ERR_DOES_NOT_EXIST)
	assert_error_code(_flow.start_encounter(_request()), ERR_BUSY)
	assert_error_code(_battle.cancel_battle(), OK)
	assert_eq(_resumed.size(), 3)


func test_resume_failure_does_not_overwrite_start_error_new_room_music_or_committed_rewards() -> void:
	_connect_flow()
	assert_error_code(await _maps.enter_map("village"), OK)
	# 选不到战斗模式，挂起回调又使探索节点暂不可用。两种错误均须交给游戏。
	_maps.map_suspended.connect(func(_id: String, _loc: LocationRecord) -> void:
		_stage.remove_child(_maps)
	, CONNECT_ONE_SHOT)
	assert_error_code(_flow.start_encounter(_request(&"missing")), ERR_DOES_NOT_EXIST)
	assert_eq(_resume_errors, [ERR_UNAVAILABLE])
	_stage.add_child(_maps)
	assert_error_code(_maps.resume_suspended_map(), OK)
	assert_error_code(_flow.start_encounter(_request()), OK)
	assert_error_code(_maps.clear_active_map(), OK)
	assert_error_code(await _maps.enter_map("village"), OK)
	var replacement := _maps.get_active_room()
	assert_true(_maps.suspend_active_map().ok)
	assert_error_code(_audio.play_bgm(&"story", AudioStreamGenerator.new()), OK)
	_win_duel()
	assert_eq(_outcomes, [BattleResult.Outcome.VICTORY])
	assert_eq(_resume_errors, [ERR_UNAVAILABLE, ERR_UNAVAILABLE])
	assert_eq(_maps.get_active_room(), replacement)
	assert_true(_maps.is_suspended())
	assert_eq(_world.get_item_count("currency:gold"), 3)
	assert_eq(_audio.get_current_bgm_id(), &"story")
	assert_eq(_audio.get_bgm_stack_depth(), 0)
	assert_error_code(_maps.resume_suspended_map(), OK)
	assert_error_code(_flow.start_encounter(_request()), OK)
	assert_error_code(_maps.resume_suspended_map(), OK)
	assert_true(_maps.suspend_active_map().ok)
	assert_error_code(_flow.cancel_encounter(), OK)
	assert_true(_maps.is_suspended(), "游戏重新挂起的同一房间也不能被上一场战斗恢复")
	assert_eq(_resume_errors.size(), 3)


func test_synchronous_end_reentry_and_temporary_runner_detach() -> void:
	_connect_flow()
	assert_error_code(await _maps.enter_map("village"), OK)
	var request := _request()
	_maps.map_suspended.connect(func(_id: String, _loc: LocationRecord) -> void:
		assert_error_code(_flow.start_encounter(request), ERR_BUSY)
		request.battle_mode_id = &"missing"
	, CONNECT_ONE_SHOT)
	_maps.map_resumed.connect(func(_id: String) -> void:
		assert_error_code(_flow.start_encounter(_request()), ERR_BUSY)
	)
	_battle.battle_started.connect(func(_id: String, _mode: StringName) -> void:
		_win_duel()
	, CONNECT_ONE_SHOT)
	assert_error_code(_flow.start_encounter(request), OK)
	assert_eq(_resumed, ["village"])
	assert_eq(_world.get_item_count("currency:gold"), 3)
	assert_error_code(_flow.start_encounter(_request()), OK)
	_stage.remove_child(_battle)
	assert_error_code(_flow.cancel_encounter(), OK)
	_stage.add_child(_battle)
	assert_eq(_resumed, ["village", "village"])
	assert_false(_battle.is_battle_active())
	assert_true(_resume_errors.is_empty())


func test_revival_listener_can_start_the_next_encounter_after_defeat() -> void:
	# 编辑器预连的复活回调先于流程节点收到 map_resumed。
	_maps.map_resumed.connect(func(_id: String) -> void:
		assert_error_code(_flow.start_encounter(_request()), OK)
	, CONNECT_ONE_SHOT)
	_connect_flow()
	assert_error_code(await _maps.enter_map("village"), OK)
	var defeat := BattleRequest.create("guard", [{"id": "guard", "max_hp": 60, "atk": 80}], &"duel")
	assert_error_code(_flow.start_encounter(defeat), OK)
	var duel := _battle.get_active_session() as MinimalDuelBattleSession
	assert_error_code(duel.submit_duel_action(&"strike"), OK)
	assert_true(_battle.poll_completion())
	assert_true(_maps.is_suspended())
	assert_error_code(_maps.resume_suspended_map(), OK)
	assert_true(_battle.is_battle_active())
	_win_duel()
	assert_eq(_outcomes, [BattleResult.Outcome.DEFEATED, BattleResult.Outcome.VICTORY])
	assert_false(_maps.is_suspended())
	assert_true(_resume_errors.is_empty())


func test_manual_return_after_commit_detach_can_also_chain_an_encounter() -> void:
	_maps.map_resumed.connect(func(_id: String) -> void:
		assert_error_code(_flow.start_encounter(_request()), OK)
	, CONNECT_ONE_SHOT)
	_connect_flow()
	assert_error_code(await _maps.enter_map("village"), OK)
	_world.inventory_changed.connect(func(_id: String, _value: int) -> void:
		_stage.remove_child(_battle)
	, CONNECT_ONE_SHOT)
	assert_error_code(_flow.start_encounter(_request()), OK)
	_win_duel()
	_stage.add_child(_battle)
	assert_error_code(_maps.resume_suspended_map(), OK)
	_win_duel()
	assert_false(_maps.is_suspended())
	assert_true(_resume_errors.is_empty())
	assert_eq(_world.get_item_count("currency:gold"), 6)


func test_standalone_tutorial_can_chain_an_encounter_before_start_signal_returns() -> void:
	_battle.battle_started.connect(func(_id: String, _mode: StringName) -> void:
		_win_duel()
	, CONNECT_ONE_SHOT)
	_connect_flow()
	_battle.battle_finished.connect(func(_result: BattleResult) -> void:
		assert_error_code(_flow.start_encounter(_request()), OK)
	, CONNECT_ONE_SHOT)
	assert_error_code(await _maps.enter_map("cave"), OK)
	assert_error_code(_battle.start_battle(_request(&"duel", "tutorial")), OK)
	assert_eq(_battle.get_active_encounter_id(), "trail")
	_win_duel()
	assert_eq(_resumed, ["cave"])
	assert_false(_maps.is_suspended())
	assert_true(_resume_errors.is_empty())


func test_an_independent_battle_reusing_an_id_after_commit_detach_is_not_owned() -> void:
	_connect_flow()
	assert_error_code(await _maps.enter_map("village"), OK)
	_world.inventory_changed.connect(func(_id: String, _value: int) -> void:
		_stage.remove_child(_battle)
	, CONNECT_ONE_SHOT)
	assert_error_code(_flow.start_encounter(_request()), OK)
	_win_duel()
	assert_eq(_world.get_item_count("currency:gold"), 3)
	assert_true(_outcomes.is_empty(), "提交后离树不发送战斗结束信号")
	_stage.add_child(_battle)
	# 游戏显式接管房间，随后直接启动同编号的另一场战斗。
	assert_error_code(_maps.resume_suspended_map(), OK)
	assert_error_code(_battle.start_battle(_request()), OK)
	assert_error_code(_flow.cancel_encounter(), ERR_DOES_NOT_EXIST)
	assert_true(_battle.is_battle_active())
	assert_error_code(_battle.cancel_battle(), OK)
	assert_true(_resume_errors.is_empty())
	assert_error_code(_flow.start_encounter(_request()), OK)
	assert_error_code(_flow.cancel_encounter(), OK)
	assert_eq(_resumed, ["village", "village"])


func test_synchronous_story_battle_after_commit_detach_leaves_room_to_game() -> void:
	_connect_flow()
	assert_error_code(await _maps.enter_map("village"), OK)
	var story := [false]
	_battle.battle_started.connect(func(_id: String, _mode: StringName) -> void:
		if story[0]:
			assert_error_code(_flow.cancel_encounter(), ERR_DOES_NOT_EXIST)
			_win_duel()
	)
	_world.inventory_changed.connect(func(_id: String, _value: int) -> void:
		_stage.remove_child(_battle)
	, CONNECT_ONE_SHOT)
	assert_error_code(_flow.start_encounter(_request()), OK)
	_win_duel()
	_stage.add_child(_battle)
	# 游戏保留挂起，在独立剧情战的开战回调里同步完成同编号的战斗。
	story[0] = true
	assert_error_code(_battle.start_battle(_request()), OK)
	assert_eq(_world.get_item_count("currency:gold"), 6)
	assert_true(_maps.is_suspended())
	assert_true(_resumed.is_empty() and _resume_errors.is_empty())
	assert_error_code(_maps.resume_suspended_map(), OK)


func test_background_releases_held_inputs_freezes_bullets_and_never_replays_settlement() -> void:
	_connect_flow()
	assert_error_code(await _maps.enter_map("village"), OK)
	var actor := _maps.get_active_room().get_node("Player") as CharacterBody2D
	var origin := actor.position
	_input.set_virtual_move_vector(Vector2.RIGHT)
	_life.handle_os_notification(MainLoop.NOTIFICATION_APPLICATION_PAUSED)
	_maps.step_physics(0.1)
	assert_eq(actor.position, origin)
	_resume_app()
	_maps.step_physics(0.1)
	assert_eq(_input.get_move_vector(), Vector2.ZERO)
	assert_eq(actor.position, origin)
	var request := _request(&"")
	request.enemies[0]["hp"] = 12
	request.enemies[0]["max_hp"] = 12
	assert_error_code(_flow.start_encounter(request), OK)
	var turn := _battle.get_active_session() as BulletTurnBattleSession
	assert_error_code(turn.submit_player_action(BulletTurnBattleSession.Command.FIGHT), OK)
	assert_eq(turn.get_phase(), BulletTurnBattleSession.Phase.BULLET_PHASE)
	var soul := turn.get_soul_position()
	_input.set_virtual_move_vector(Vector2.LEFT)
	_life.handle_os_notification(MainLoop.NOTIFICATION_APPLICATION_PAUSED)
	for i in range(50):
		_battle.step_physics(0.05)
	assert_eq(turn.get_phase(), BulletTurnBattleSession.Phase.BULLET_PHASE)
	assert_eq(turn.get_soul_position(), soul)
	assert_true(_maps.is_suspended())
	_resume_app()
	assert_eq(_input.get_move_vector(), Vector2.ZERO)
	assert_eq(_battle.get_active_session(), turn)
	for i in range(50):
		_battle.step_physics(0.05)
	assert_error_code(turn.submit_player_action(BulletTurnBattleSession.Command.FIGHT), OK)
	assert_true(_battle.poll_completion())
	_life.handle_os_notification(MainLoop.NOTIFICATION_APPLICATION_PAUSED)
	_resume_app()
	assert_false(_battle.poll_completion())
	assert_eq(_resumed, ["village"])
	assert_eq(_world.get_item_count("currency:gold"), 3)
	assert_eq(actor.position, origin)


func _resume_app() -> void:
	_life.handle_os_notification(MainLoop.NOTIFICATION_APPLICATION_RESUMED)
	_life.handle_os_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
