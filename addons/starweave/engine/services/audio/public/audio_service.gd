# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name AudioService
extends Node
## 原生音频服务：负责 BGM 跨房间同曲无缝续播、战斗压栈与战后按秒数恢复、以及固定池 SFX 播放。

const DEFAULT_SFX_POOL_SIZE := 8
const MAX_BGM_STACK_DEPTH := 16

signal bgm_changed(track_id: StringName, from_position_sec: float)
signal bgm_stopped(previous_track_id: StringName)
signal sfx_played(sfx_id: StringName)

var _bgm_player: AudioStreamPlayer = null
var _sfx_players: Array[AudioStreamPlayer] = []
var _sfx_cursor: int = 0

var _current_track_id: StringName = &""
var _current_stream: AudioStream = null
var _current_volume_db: float = 0.0
var _tracked_position_sec: float = 0.0
var _player_baseline_pos: float = 0.0
var _has_player_baseline: bool = false
var _bgm_playing: bool = false
var _bgm_stack: Array[Dictionary] = []
var _next_bgm_token: int = 0


func _init(sfx_pool_size: int = DEFAULT_SFX_POOL_SIZE) -> void:
	_bgm_player = AudioStreamPlayer.new()
	_bgm_player.name = "BgmPlayer"
	_bgm_player.tree_entered.connect(_on_bgm_player_tree_entered)
	_bgm_player.tree_exiting.connect(_on_bgm_player_tree_exiting)
	_bgm_player.finished.connect(_on_bgm_player_finished)
	add_child(_bgm_player)

	var pool_count := clampi(sfx_pool_size, 1, 32)
	for i in range(pool_count):
		var p := AudioStreamPlayer.new()
		p.name = "SfxPlayer_%d" % i
		add_child(p)
		_sfx_players.append(p)


func _on_bgm_player_tree_entered() -> void:
	if _bgm_playing and _current_stream != null and not _bgm_player.playing:
		_bgm_player.stream = _current_stream
		_bgm_player.volume_db = _current_volume_db
		_bgm_player.play(_tracked_position_sec)
		_capture_player_baseline()


func _on_bgm_player_tree_exiting() -> void:
	if _bgm_playing:
		_sync_bgm_position()
	_player_baseline_pos = 0.0
	_has_player_baseline = false


func _on_bgm_player_finished() -> void:
	if not _bgm_playing or not _bgm_player.is_inside_tree():
		return
	var prev := _current_track_id
	_bgm_player.stream = null
	_current_track_id = &""
	_current_stream = null
	_tracked_position_sec = 0.0
	_player_baseline_pos = 0.0
	_has_player_baseline = false
	_bgm_playing = false
	if not prev.is_empty():
		bgm_stopped.emit(prev)


func _process(delta: float) -> void:
	if not _bgm_playing:
		return
	if _bgm_player.playing:
		_sync_bgm_position()
	elif delta > 0.0 and not is_nan(delta) and not is_inf(delta):
		# 未入树或无活跃播放后端时维持逻辑播放进度
		_tracked_position_sec = _clamp_position_for_stream(_current_stream, _tracked_position_sec + delta)


## 播放指定 BGM。若 track_id 与当前曲目相同且未强制重启，则无缝续播不重置播放位置。
func play_bgm(
	track_id: StringName,
	stream: AudioStream,
	from_position_sec: float = 0.0,
	volume_db: float = 0.0,
	restart_if_same: bool = false
) -> Error:
	if track_id.is_empty() or stream == null:
		return ERR_INVALID_PARAMETER
	if is_nan(from_position_sec) or is_inf(from_position_sec) or from_position_sec < 0.0:
		return ERR_INVALID_PARAMETER
	if is_nan(volume_db) or is_inf(volume_db):
		return ERR_INVALID_PARAMETER

	if _bgm_playing and _current_track_id == track_id and not restart_if_same:
		_sync_bgm_position()
		_current_volume_db = volume_db
		_bgm_player.volume_db = volume_db
		return OK

	var clamped_pos := _clamp_position_for_stream(stream, from_position_sec)
	_current_track_id = track_id
	_current_stream = stream
	_current_volume_db = volume_db
	_tracked_position_sec = clamped_pos
	_has_player_baseline = false
	_bgm_playing = true

	_bgm_player.stream = stream
	_bgm_player.volume_db = volume_db
	if _bgm_player.is_inside_tree():
		_bgm_player.play(clamped_pos)
		_capture_player_baseline()
	bgm_changed.emit(track_id, clamped_pos)
	return OK


func stop_bgm() -> void:
	var prev := _current_track_id
	_bgm_player.stop()
	_bgm_player.stream = null
	_current_track_id = &""
	_current_stream = null
	_tracked_position_sec = 0.0
	_player_baseline_pos = 0.0
	_has_player_baseline = false
	_bgm_playing = false
	if not prev.is_empty():
		bgm_stopped.emit(prev)


## 进战斗或临时切段前压栈保存当前探索 BGM 与播放位置，返回是否成功压栈。
func push_bgm_snapshot() -> Error:
	return OK if push_bgm_snapshot_token() > 0 else ERR_OUT_OF_MEMORY


## 进战斗或临时切段前压栈保存当前 BGM 快照，返回正整数令牌（满栈返回 0）。
## 配合 release_bgm_snapshot(token, restore_playback) 可按令牌精准恢复或静默释放，避免外部接管或乱序清理时泄漏/误删其他系统快照。
func push_bgm_snapshot_token() -> int:
	if _bgm_stack.size() >= MAX_BGM_STACK_DEPTH:
		return 0
	_next_bgm_token += 1
	var token := _next_bgm_token
	_bgm_stack.append({
		"token": token,
		"was_playing": _bgm_playing,
		"track_id": _current_track_id,
		"stream": _current_stream,
		"position_sec": get_bgm_position_sec(),
		"volume_db": _current_volume_db,
	})
	return token


## 战后恢复压栈保存的探索 BGM 与播放秒数。
func pop_and_restore_bgm() -> Error:
	if _bgm_stack.is_empty():
		return ERR_DOES_NOT_EXIST
	var snap: Dictionary = _bgm_stack.pop_back()
	return _restore_bgm_snapshot(snap)


## 按令牌精准释放压入的 BGM 快照（支持非栈顶安全移除）。
## 仅当 restore_playback 为 true 且该条目仍位于栈顶时恢复曲目；否则仅移除该快照，不改动当前播放也不发射音频信号。
func release_bgm_snapshot(token: int, restore_playback: bool = true) -> Error:
	if token <= 0:
		return ERR_INVALID_PARAMETER
	var idx := -1
	for i in range(_bgm_stack.size() - 1, -1, -1):
		if int(_bgm_stack[i].get("token", 0)) == token:
			idx = i
			break
	if idx == -1:
		return ERR_DOES_NOT_EXIST
	var is_top := (idx == _bgm_stack.size() - 1)
	var snap: Dictionary = _bgm_stack[idx]
	_bgm_stack.remove_at(idx)
	if restore_playback and is_top:
		return _restore_bgm_snapshot(snap)
	return OK


func _restore_bgm_snapshot(snap: Dictionary) -> Error:
	if not bool(snap["was_playing"]):
		stop_bgm()
		return OK
	var track_id := snap["track_id"] as StringName
	var stream := snap["stream"] as AudioStream
	var pos_sec := float(snap["position_sec"])
	var vol_db := float(snap["volume_db"])
	return play_bgm(track_id, stream, pos_sec, vol_db, true)


func get_bgm_stack_depth() -> int:
	return _bgm_stack.size()


func get_current_bgm_id() -> StringName:
	return _current_track_id


func is_bgm_playing() -> bool:
	return _bgm_playing


func get_bgm_position_sec() -> float:
	if not _bgm_playing:
		return 0.0
	_sync_bgm_position()
	return _tracked_position_sec


## 手动推进逻辑秒数（同步底层播放器位置并重采样基线，便于无头测试验证战后按精确秒数恢复）。
func advance_bgm_clock(seconds: float) -> void:
	if not _bgm_playing or seconds <= 0.0 or is_nan(seconds) or is_inf(seconds):
		return
	_sync_bgm_position()
	_tracked_position_sec = _clamp_position_for_stream(_current_stream, _tracked_position_sec + seconds)
	if _bgm_player.playing:
		_bgm_player.seek(_tracked_position_sec)
		_capture_player_baseline()


func _capture_player_baseline() -> void:
	if _bgm_player.playing:
		_player_baseline_pos = _bgm_player.get_playback_position()
		_has_player_baseline = true
	else:
		_player_baseline_pos = 0.0
		_has_player_baseline = false


func _sync_bgm_position() -> void:
	if not _bgm_playing or not _bgm_player.playing:
		return
	var live := _bgm_player.get_playback_position()
	if not _has_player_baseline:
		_player_baseline_pos = live
		_has_player_baseline = true
		return
	var delta_live := live - _player_baseline_pos
	if delta_live > 0.0:
		_tracked_position_sec = _clamp_position_for_stream(_current_stream, _tracked_position_sec + delta_live)
		_player_baseline_pos = live
	elif live < _player_baseline_pos:
		# 循环曲目自然回绕时对齐新的回绕位置并重设基线
		_tracked_position_sec = _clamp_position_for_stream(_current_stream, live)
		_player_baseline_pos = live


func play_sfx(sfx_id: StringName, stream: AudioStream, volume_db: float = 0.0) -> Error:
	if sfx_id.is_empty() or stream == null or is_nan(volume_db) or is_inf(volume_db):
		return ERR_INVALID_PARAMETER
	var player := _acquire_sfx_player()
	player.stream = stream
	player.volume_db = volume_db
	if player.is_inside_tree():
		player.play()
	sfx_played.emit(sfx_id)
	return OK


func _acquire_sfx_player() -> AudioStreamPlayer:
	for p in _sfx_players:
		if not p.playing:
			return p
	var chosen := _sfx_players[_sfx_cursor % _sfx_players.size()]
	_sfx_cursor = (_sfx_cursor + 1) % _sfx_players.size()
	return chosen


static func _clamp_position_for_stream(stream: AudioStream, pos_sec: float) -> float:
	if stream == null:
		return maxf(0.0, pos_sec)
	var length := stream.get_length()
	if length > 0.0 and not is_nan(length) and not is_inf(length):
		return clampf(pos_sec, 0.0, length)
	return maxf(0.0, pos_sec)
