# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## L2 音频（BGM 跨房同曲续播与战后秒数恢复）与原子防重入场景切换最小场景测试。

var _stage: Node = null
var _audio: AudioService = null
var _transition: SceneTransitionService = null
var _rooms_container: Node = null


func before_each() -> void:
	_stage = Node.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(_stage)

	_audio = AudioService.new(4)
	_transition = SceneTransitionService.new()
	_rooms_container = Node.new()
	_rooms_container.name = "Rooms"

	_stage.add_child(_audio)
	_stage.add_child(_transition)
	_stage.add_child(_rooms_container)


func after_each() -> void:
	if is_instance_valid(_stage):
		_stage.free()
	_stage = null
	_audio = null
	_transition = null
	_rooms_container = null


func test_bgm_persists_across_rooms_and_restores_position_after_battle() -> void:
	var village_stream := _make_dummy_stream(120.0)
	var battle_stream := _make_dummy_stream(90.0)
	var bgm_events: Array[String] = []
	_audio.bgm_changed.connect(
		func(tid: StringName, pos: float) -> void: bgm_events.append("%s@%.1f" % [String(tid), pos])
	)

	# 1. 进入村庄 A 播放村庄音乐并推进 18.5 秒
	assert_error_code(_audio.play_bgm(&"bgm_village", village_stream), OK)
	_audio.advance_bgm_clock(18.5)
	assert_eq(_audio.get_current_bgm_id(), &"bgm_village")

	# 2. 切换到同样配乐的村庄 B：不重启、不重发 bgm_changed、播放秒数连续保持
	assert_error_code(_audio.play_bgm(&"bgm_village", village_stream), OK)
	assert_true(absf(_audio.get_bgm_position_sec() - 18.5) < 0.01)
	assert_eq(bgm_events.size(), 1)

	# 3. 进入战斗：压栈保存探索曲目及 18.5 秒位置，切到战斗音乐
	assert_error_code(_audio.push_bgm_snapshot(), OK)
	assert_error_code(_audio.play_bgm(&"bgm_battle", battle_stream), OK)
	_audio.advance_bgm_clock(7.0)
	assert_eq(_audio.get_current_bgm_id(), &"bgm_battle")

	# 4. 离开战斗：恢复村庄音乐并精准回到 18.5 秒位置
	assert_error_code(_audio.pop_and_restore_bgm(), OK)
	assert_eq(_audio.get_current_bgm_id(), &"bgm_village")
	assert_true(absf(_audio.get_bgm_position_sec() - 18.5) < 0.01)
	assert_eq(_audio.get_bgm_stack_depth(), 0)

	# 5. SFX 池播放正常
	var sfx_played: Array[StringName] = []
	_audio.sfx_played.connect(func(sid: StringName) -> void: sfx_played.append(sid))
	assert_error_code(_audio.play_sfx(&"sfx_hit", _make_dummy_stream(0.5)), OK)
	assert_eq(sfx_played, [&"sfx_hit"])


func test_bgm_snapshot_token_release_preserves_outer_and_newer_snapshots() -> void:
	var field_stream := _make_dummy_stream(120.0)
	var cutscene_stream := _make_dummy_stream(90.0)
	var battle_stream := _make_dummy_stream(60.0)
	var epilogue_stream := _make_dummy_stream(60.0)

	var changed_events: Array[StringName] = []
	var stopped_events: Array[StringName] = []
	_audio.bgm_changed.connect(func(tid: StringName, _pos: float) -> void: changed_events.append(tid))
	_audio.bgm_stopped.connect(func(tid: StringName) -> void: stopped_events.append(tid))

	# 1. 非法/不存在令牌防御
	assert_error_code(_audio.release_bgm_snapshot(0, false), ERR_INVALID_PARAMETER)
	assert_error_code(_audio.release_bgm_snapshot(-5, true), ERR_INVALID_PARAMETER)
	assert_error_code(_audio.release_bgm_snapshot(999, false), ERR_DOES_NOT_EXIST)

	# 2. 正常栈顶按令牌恢复
	assert_error_code(_audio.play_bgm(&"bgm_field", field_stream), OK)
	_audio.advance_bgm_clock(14.0)
	var t_battle := _audio.push_bgm_snapshot_token()
	assert_true(t_battle > 0)
	assert_error_code(_audio.play_bgm(&"bgm_battle", battle_stream), OK)
	assert_error_code(_audio.release_bgm_snapshot(t_battle, true), OK)
	assert_eq(_audio.get_current_bgm_id(), &"bgm_field")
	assert_true(absf(_audio.get_bgm_position_sec() - 14.0) < 0.05)
	assert_eq(_audio.get_bgm_stack_depth(), 0)
	assert_error_code(_audio.release_bgm_snapshot(t_battle, true), ERR_DOES_NOT_EXIST, "重复释放同一令牌必须返回 ERR_DOES_NOT_EXIST")

	# 3. 外层剧情压栈 + 内层战斗压栈 + 外部接管切歌 -> 静默释放战斗令牌，保留外层剧情快照且零多余信号
	assert_error_code(_audio.push_bgm_snapshot(), OK) # 保存 bgm_field
	assert_error_code(_audio.play_bgm(&"bgm_cutscene", cutscene_stream), OK)
	var t_inner := _audio.push_bgm_snapshot_token() # 保存 bgm_cutscene
	assert_true(t_inner > 0)
	assert_error_code(_audio.play_bgm(&"bgm_battle", battle_stream), OK)
	assert_eq(_audio.get_bgm_stack_depth(), 2)
	assert_error_code(_audio.play_bgm(&"bgm_epilogue", epilogue_stream), OK)

	var before_changed := changed_events.size()
	var before_stopped := stopped_events.size()
	assert_error_code(_audio.release_bgm_snapshot(t_inner, false), OK)
	assert_eq(_audio.get_bgm_stack_depth(), 1, "静默释放内层令牌后必须仅保留外层剧情快照")
	assert_eq(_audio.get_current_bgm_id(), &"bgm_epilogue", "静默释放绝不得覆盖外部已接管的曲目")
	assert_eq(changed_events.size(), before_changed, "静默释放绝不得产生多余 bgm_changed 信号")
	assert_eq(stopped_events.size(), before_stopped, "静默释放绝不得产生多余 bgm_stopped 信号")
	assert_error_code(_audio.pop_and_restore_bgm(), OK)
	assert_eq(_audio.get_current_bgm_id(), &"bgm_field", "外层剧情弹栈必须正确恢复地图曲目")
	assert_eq(_audio.get_bgm_stack_depth(), 0)

	# 4. 乱序释放（旧令牌下方已叠入外部新快照）：即使传 restore_playback=true 也仅移除旧条目，绝不覆盖新曲或误删新栈顶
	var t_old := _audio.push_bgm_snapshot_token()
	assert_error_code(_audio.play_bgm(&"bgm_battle", battle_stream), OK)
	var t_new := _audio.push_bgm_snapshot_token()
	assert_error_code(_audio.play_bgm(&"bgm_cutscene", cutscene_stream), OK)
	assert_eq(_audio.get_bgm_stack_depth(), 2)
	var pre_ooo_changed := changed_events.size()
	assert_error_code(_audio.release_bgm_snapshot(t_old, true), OK)
	assert_eq(_audio.get_bgm_stack_depth(), 1)
	assert_eq(_audio.get_current_bgm_id(), &"bgm_cutscene", "非栈顶令牌释放绝不得覆盖当前播放曲目")
	assert_eq(changed_events.size(), pre_ooo_changed)
	assert_error_code(_audio.release_bgm_snapshot(t_new, true), OK)
	assert_eq(_audio.get_current_bgm_id(), &"bgm_battle")
	assert_eq(_audio.get_bgm_stack_depth(), 0)


func test_scene_transition_replaces_room_and_keeps_original_on_failure() -> void:
	var initial_room := Node.new()
	initial_room.name = "Village"
	_rooms_container.add_child(initial_room)
	assert_error_code(_transition.attach_initial_scene(_rooms_container, initial_room), OK)

	# 1. 前置钩子失败时必须保留原房间 Village、释放失败候选场景并清空遮罩
	var cave_scene := _pack_node(&"Cave")
	var failed_res := await _transition.transition_to_packed(
		_rooms_container,
		cave_scene,
		&"to_cave_fail",
		0.0,
		func(_candidate: Node) -> Error: return ERR_UNAUTHORIZED
	)
	assert_false(bool(failed_res["ok"]))
	assert_error_code(failed_res["error"] as Error, ERR_UNAUTHORIZED)
	assert_eq(_transition.get_active_scene(), initial_room, "切场失败必须保留原房间")
	assert_true(is_instance_valid(initial_room) and initial_room.is_inside_tree())
	assert_eq(_rooms_container.get_child_count(), 1)
	assert_false(_transition.is_transitioning())
	assert_eq(_transition.get_fade_alpha(), 0.0)

	# 2. 正常切场至 Cave，原房间释放、新房间入树、过渡标志清零
	var ok_res := await _transition.transition_to_packed(_rooms_container, cave_scene, &"to_cave")
	assert_true(bool(ok_res["ok"]))
	assert_false(is_instance_valid(initial_room))
	assert_eq(_transition.get_active_scene().name, &"Cave")
	assert_eq(_rooms_container.get_child_count(), 1)
	assert_false(_transition.is_transitioning())


func test_audio_pre_tree_playback_reattach_and_non_looping_finish() -> void:
	# F7: 入树前调用 play_bgm，挂入树后由子节点 tree_entered 自动开始播放，无引擎错误
	var late_audio := AudioService.new(2)
	var stream := _make_dummy_stream(60.0)
	assert_error_code(late_audio.play_bgm(&"bgm_pre", stream, 5.0), OK)
	assert_true(late_audio.is_bgm_playing())
	assert_true(absf(late_audio.get_bgm_position_sec() - 5.0) < 0.01)
	_stage.add_child(late_audio)
	assert_true(late_audio.is_bgm_playing())
	assert_true(absf(late_audio.get_bgm_position_sec() - 5.0) < 0.01)

	# F7: 离树重挂保持原播放秒数
	late_audio.advance_bgm_clock(4.0)
	_stage.remove_child(late_audio)
	assert_true(absf(late_audio.get_bgm_position_sec() - 9.0) < 0.01)
	_stage.add_child(late_audio)
	assert_true(absf(late_audio.get_bgm_position_sec() - 9.0) < 0.01)

	# F12: 非循环曲目自然播完发射 finished 后，停止状态正确并允许再次同曲播放
	var stopped_log: Array[StringName] = []
	late_audio.bgm_stopped.connect(func(tid: StringName) -> void: stopped_log.append(tid))
	var bgm_player := late_audio.get_node("BgmPlayer") as AudioStreamPlayer
	bgm_player.finished.emit()
	assert_false(late_audio.is_bgm_playing())
	assert_eq(stopped_log, [&"bgm_pre"])
	assert_error_code(late_audio.play_bgm(&"bgm_pre", stream), OK)
	assert_true(late_audio.is_bgm_playing())


func test_scene_transition_handles_bad_hook_param_order_and_mid_fade_exit() -> void:
	var room_a := Node.new()
	room_a.name = "RoomA"
	_rooms_container.add_child(room_a)
	assert_error_code(_transition.attach_initial_scene(_rooms_container, room_a), OK)

	# F14: 非法 fade_duration_sec 优先静默返回 ERR_INVALID_PARAMETER，不误发 transition_failed
	var fail_signals: Array[String] = []
	_transition.transition_failed.connect(func(lbl: StringName, e: Error) -> void: fail_signals.append("%s:%d" % [String(lbl), int(e)]))
	var bad_param := await _transition.transition_to_packed(_rooms_container, null, &"bad", NAN)
	assert_false(bool(bad_param["ok"]))
	assert_error_code(bad_param["error"] as Error, ERR_INVALID_PARAMETER)
	assert_eq(fail_signals.size(), 0)

	# F6: on_before_activate 释放了 candidate 却返回 OK 时，不得销毁原活动场景 room_a
	var room_b := _pack_node(&"RoomB")
	var freed_hook_res := await _transition.transition_to_packed(
		_rooms_container,
		room_b,
		&"freed_cand",
		0.0,
		func(cand: Node) -> Error:
			cand.free()
			return OK
	)
	assert_false(bool(freed_hook_res["ok"]))
	assert_error_code(freed_hook_res["error"] as Error, ERR_INVALID_DATA)
	assert_eq(_transition.get_active_scene(), room_a)
	assert_true(is_instance_valid(room_a) and room_a.is_inside_tree())

	# F6: 带正 fade_duration_sec 过渡中途将服务节点移出树，不得永久挂起或卡死锁/遮罩
	var tree := Engine.get_main_loop() as SceneTree
	tree.process_frame.connect(
		func() -> void:
			if is_instance_valid(_transition) and _transition.get_parent() == _stage:
				_stage.remove_child(_transition),
		CONNECT_ONE_SHOT
	)
	var mid_exit_res := await _transition.transition_to_packed(_rooms_container, room_b, &"mid_exit", 0.5)
	assert_false(bool(mid_exit_res["ok"]))
	assert_error_code(mid_exit_res["error"] as Error, ERR_UNAVAILABLE)
	assert_false(_transition.is_transitioning())
	assert_eq(_transition.get_fade_alpha(), 0.0)
	assert_true(is_instance_valid(room_a) and room_a.is_inside_tree())
	_stage.add_child(_transition)

	# R2-#1: on_before_activate 擅自将 candidate 挂进 container 并返回 OK 时，必须清理 candidate 不得并存
	var pre_parent_res := await _transition.transition_to_packed(
		_rooms_container,
		room_b,
		&"pre_parent",
		0.0,
		func(cand: Node) -> Error:
			_rooms_container.add_child(cand)
			return OK
	)
	assert_false(bool(pre_parent_res["ok"]))
	assert_error_code(pre_parent_res["error"] as Error, ERR_INVALID_DATA)
	assert_eq(_rooms_container.get_child_count(), 1)
	assert_eq(_transition.get_active_scene(), room_a)

	# R2-#1: T1 中途离树重挂并立即启动 T2，T1 延迟唤醒绝不得破坏 T2 锁，并发 T3 必须被 ERR_BUSY 拒绝
	var room_c := _pack_node(&"RoomC")
	var t2_state := {"started": false, "t3_err": OK, "t2_res": {}}
	tree.process_frame.connect(
		func() -> void:
			_stage.remove_child(_transition)
			_stage.add_child(_transition)
			t2_state["started"] = true
			_start_t2_and_probe_t3(room_c, t2_state),
		CONNECT_ONE_SHOT
	)
	var t1_res := await _transition.transition_to_packed(_rooms_container, room_b, &"t1_old", 0.5)
	assert_false(bool(t1_res["ok"]))
	assert_true(bool(t2_state["started"]))
	# 等待 T2 淡出淡入完成（短时长 0.06s）
	while _transition.is_transitioning():
		await tree.process_frame
	assert_error_code(t2_state["t3_err"] as Error, ERR_BUSY, "旧世代 T1 唤醒绝不可击穿 T2 锁")
	assert_true(bool((t2_state["t2_res"] as Dictionary).get("ok", false)))
	assert_eq(_transition.get_active_scene().name, &"RoomC")

	# R3-#2: 非空但目标已失效的 on_before_activate 门禁回调必须 Fail-Closed 拒绝（含入口与跨 await 中途失效）
	var dead_guard := Node.new()
	var dead_cb := Callable(dead_guard, &"get_name")
	dead_guard.free()
	var dead_entry := await _transition.transition_to_packed(_rooms_container, room_b, &"dead_hook", 0.0, dead_cb)
	assert_false(bool(dead_entry["ok"]))
	assert_error_code(dead_entry["error"] as Error, ERR_INVALID_PARAMETER)

	var mid_guard := Node.new()
	_stage.add_child(mid_guard)
	var mid_cb := Callable(mid_guard, &"get_child_count")
	tree.process_frame.connect(
		func() -> void:
			if is_instance_valid(mid_guard):
				mid_guard.free(),
		CONNECT_ONE_SHOT
	)
	var mid_fail := await _transition.transition_to_packed(_rooms_container, room_b, &"mid_dead_hook", 0.06, mid_cb)
	assert_false(bool(mid_fail["ok"]))
	assert_error_code(mid_fail["error"] as Error, ERR_UNAVAILABLE, "跨 await 回调失效绝不可 Fail-Open 放行")
	assert_eq(_transition.get_active_scene().name, &"RoomC")

	# R6-#1 & R7-#2: await _run_fade 期间服务节点被 queue_free() / remove_child+free() 销毁，
	# 协程必须经 PREDELETE 载体安全唤醒绝不挂死，且析构栈帧内绝不对外发射 transition_failed
	var ephemeral_tr := SceneTransitionService.new()
	_stage.add_child(ephemeral_tr)
	var predelete_fails := [0]
	ephemeral_tr.transition_failed.connect(func(_l: StringName, _e: Error) -> void: predelete_fails[0] = int(predelete_fails[0]) + 1)
	tree.process_frame.connect(
		func() -> void:
			if is_instance_valid(ephemeral_tr):
				ephemeral_tr.queue_free(),
		CONNECT_ONE_SHOT
	)
	var freed_res := await ephemeral_tr.transition_to_packed(_rooms_container, room_b, &"freed_mid_fade", 0.5)
	assert_false(bool(freed_res["ok"]))
	assert_error_code(freed_res["error"] as Error, ERR_UNAVAILABLE)
	assert_eq(int(predelete_fails[0]), 0, "PREDELETE 析构栈帧内绝不可发射 transition_failed")
	await tree.process_frame
	assert_false(is_instance_valid(ephemeral_tr))

	var ephemeral_tr2 := SceneTransitionService.new()
	_stage.add_child(ephemeral_tr2)
	tree.process_frame.connect(
		func() -> void:
			if is_instance_valid(ephemeral_tr2):
				_stage.remove_child(ephemeral_tr2)
				ephemeral_tr2.free(),
		CONNECT_ONE_SHOT
	)
	var freed_res2 := await ephemeral_tr2.transition_to_packed(_rooms_container, room_b, &"remove_and_free", 0.5)
	assert_false(bool(freed_res2["ok"]))
	assert_error_code(freed_res2["error"] as Error, ERR_UNAVAILABLE)
	await tree.process_frame
	assert_false(is_instance_valid(ephemeral_tr2))

	# R7-#3: 移除旧场景触发 tree_exiting 时若已登记新房间 Fallback 并中止切场，绝不可再插回已退役的旧房间导致双房间并存
	var fallback_container := Node.new()
	fallback_container.name = "FallbackRooms"
	_stage.add_child(fallback_container)
	var room_c_cur := _transition.get_active_scene()
	room_c_cur.tree_exiting.connect(
		func() -> void:
			_stage.remove_child(_transition)
			var fb := Node.new()
			fb.name = &"RoomFallback"
			fallback_container.add_child(fb)
			_transition.attach_initial_scene(fallback_container, fb),
		CONNECT_ONE_SHOT
	)
	var abort_fb := await _transition.transition_to_packed(_rooms_container, room_b, &"abort_with_fb", 0.0)
	assert_false(bool(abort_fb["ok"]))
	assert_eq(_rooms_container.get_child_count(), 0, "已切换 Fallback 时绝不可插回旧场景导致双房间并存")
	assert_eq(_transition.get_active_scene().name, &"RoomFallback")
	# R8-#4: 已被摘除且活动场景已切走的退休旧场景必须由服务自动释放，不遗留孤立节点
	assert_false(is_instance_valid(room_c_cur))
	_stage.add_child(_transition)

	# R8-#2: on_before_activate 调用 candidate.queue_free() 并返回 OK 时必须拦截，绝不销毁原活动场景 RoomFallback
	var fb_node := _transition.get_active_scene()
	var qf_res := await _transition.transition_to_packed(
		fallback_container,
		room_b,
		&"cand_queue_free",
		0.0,
		func(cand: Node) -> Error:
			cand.queue_free()
			return OK
	)
	assert_false(bool(qf_res["ok"]))
	assert_error_code(qf_res["error"] as Error, ERR_INVALID_DATA)
	assert_eq(_transition.get_active_scene(), fb_node, "candidate 已 queue_free 时绝不可销毁原活动场景")
	assert_true(is_instance_valid(fb_node) and fb_node.is_inside_tree())

	# R9-#1: 同步回调内调用 transition_service.queue_free() 时，同帧仍必须释放切场锁并把遮罩 alpha 归零
	var qf_tr := SceneTransitionService.new()
	_stage.add_child(qf_tr)
	var self_qf_res := await qf_tr.transition_to_packed(
		fallback_container,
		room_b,
		&"self_queue_free",
		0.0,
		func(_cand: Node) -> Error:
			qf_tr.queue_free()
			return OK
	)
	assert_false(bool(self_qf_res["ok"]))
	assert_error_code(self_qf_res["error"] as Error, ERR_UNAVAILABLE)
	assert_false(qf_tr.is_transitioning(), "同帧排删中止切场后仍必须释放锁")
	assert_eq(qf_tr.get_fade_alpha(), 0.0, "同帧排删中止切场后仍必须清空黑屏遮罩")
	await tree.process_frame
	assert_false(is_instance_valid(qf_tr))


func _start_t2_and_probe_t3(room_c: PackedScene, state: Dictionary) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	tree.process_frame.connect(
		func() -> void:
			# 在 T1 的 call_deferred 延迟唤醒执行完毕后的下一帧再发起 T3 探测锁完整性
			var probe := await _transition.transition_to_packed(_rooms_container, room_c, &"t3_concurrent", 0.0)
			state["t3_err"] = probe["error"],
		CONNECT_ONE_SHOT
	)
	state["t2_res"] = await _transition.transition_to_packed(_rooms_container, room_c, &"t2_new", 0.08)


func _make_dummy_stream(duration_sec: float) -> AudioStreamWAV:
	var wav := AudioStreamWAV.new()
	wav.mix_rate = 1000
	wav.format = AudioStreamWAV.FORMAT_8_BITS
	var raw := PackedByteArray()
	raw.resize(int(duration_sec * 1000.0))
	wav.data = raw
	return wav


func _pack_node(label: StringName) -> PackedScene:
	var n := Node.new()
	n.name = label
	var ps := PackedScene.new()
	assert_error_code(ps.pack(n), OK)
	n.free()
	return ps
