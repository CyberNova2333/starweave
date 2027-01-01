# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## L2 音频（BGM 跨房同曲续播与战后秒数恢复）与原子防重入场景切换最小场景测试。

var _stage: Node = null
var _audio: AudioService = null


func before_each() -> void:
	_stage = Node.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(_stage)

	_audio = AudioService.new(4)
	_stage.add_child(_audio)


func after_each() -> void:
	if is_instance_valid(_stage):
		_stage.free()
	_stage = null
	_audio = null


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



func _make_dummy_stream(duration_sec: float) -> AudioStreamWAV:
	var wav := AudioStreamWAV.new()
	wav.mix_rate = 1000
	wav.format = AudioStreamWAV.FORMAT_8_BITS
	var raw := PackedByteArray()
	raw.resize(int(duration_sec * 1000.0))
	wav.data = raw
	return wav

