# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name DefaultCameraDriver
extends RefCounted
## 原生 2D 相机默认驱动实现（零第三方依赖）。
## 负责驱动原生 Camera2D 的目标跟随、矩形边界限制、缩放同步、即时定位与屏幕抖动，
## 同时可直接作为 ImplementationSet 的默认实现项（取代无行为空占位对象）。

const DEFAULT_LIMIT := 10000000

var _camera: Camera2D = null
var _target: WeakRef = null
var _has_bounds: bool = false
var _bounds: Rect2i = Rect2i()
var _follow_smoothing: float = 0.0
var _zoom: Vector2 = Vector2.ONE

var _shake_intensity: float = 0.0
var _shake_remaining: float = 0.0
var _shake_duration: float = 0.0
var _shake_phase: float = 0.0


func on_camera_bound(camera: Camera2D) -> void:
	_camera = camera
	if is_instance_valid(_camera):
		_camera.zoom = _zoom
		_write_bounds_to_camera(_camera)


func on_camera_unbound() -> void:
	stop_shake()
	if is_instance_valid(_camera):
		_camera.offset = Vector2.ZERO
	_camera = null


func on_target_changed(target: Node2D, snap_immediately: bool) -> void:
	_target = weakref(target) if is_instance_valid(target) else null
	if snap_immediately and is_instance_valid(target):
		snap_to(target.global_position)


func on_follow_smoothing_changed(speed: float) -> void:
	_follow_smoothing = speed


func on_zoom_changed(next_zoom: Vector2) -> void:
	_zoom = next_zoom
	if is_instance_valid(_camera):
		_camera.zoom = _zoom


func on_bounds_changed(bounds: Rect2i) -> void:
	_has_bounds = true
	_bounds = bounds
	if is_instance_valid(_camera):
		_write_bounds_to_camera(_camera)


func on_bounds_cleared() -> void:
	_has_bounds = false
	_bounds = Rect2i()
	if is_instance_valid(_camera):
		_write_bounds_to_camera(_camera)


func snap_to(world_position: Vector2) -> void:
	if not world_position.is_finite() or not is_instance_valid(_camera):
		return
	_camera.global_position = _clamp_position_to_bounds(world_position)


func trigger_shake(intensity: float, duration_sec: float) -> void:
	var current_amp := 0.0
	if _shake_remaining > 0.0 and _shake_duration > 0.0:
		current_amp = _shake_intensity * (_shake_remaining / _shake_duration)
	_shake_intensity = maxf(current_amp, intensity)
	_shake_remaining = maxf(_shake_remaining, duration_sec)
	_shake_duration = _shake_remaining


func stop_shake() -> void:
	_shake_intensity = 0.0
	_shake_remaining = 0.0
	_shake_duration = 0.0
	_shake_phase = 0.0
	if is_instance_valid(_camera):
		_camera.offset = Vector2.ZERO


func step(delta: float) -> void:
	if not is_instance_valid(_camera):
		_camera = null
	if _camera != null:
		var tgt := _resolve_target()
		if tgt != null and tgt.global_position.is_finite():
			var desired := _clamp_position_to_bounds(tgt.global_position)
			if _follow_smoothing <= 0.0 or not _camera.global_position.is_finite():
				_camera.global_position = desired
			else:
				var weight := 1.0 - exp(-_follow_smoothing * delta)
				_camera.global_position = _camera.global_position.lerp(desired, clampf(weight, 0.0, 1.0))

	if _shake_remaining > 0.0:
		_shake_remaining = maxf(0.0, _shake_remaining - delta)
		if _shake_remaining <= 0.0:
			stop_shake()
		elif _camera != null:
			_shake_phase += delta * 47.0
			var decay := _shake_remaining / maxf(0.0001, _shake_duration)
			var amp := _shake_intensity * decay
			_camera.offset = Vector2(sin(_shake_phase) * amp, cos(_shake_phase * 1.37) * amp)


func _resolve_target() -> Node2D:
	if _target == null:
		return null
	var obj: Variant = _target.get_ref()
	return (obj as Node2D) if (obj is Node2D and is_instance_valid(obj)) else null


func _write_bounds_to_camera(cam: Camera2D) -> void:
	if _has_bounds:
		cam.limit_left = _bounds.position.x
		cam.limit_top = _bounds.position.y
		cam.limit_right = _bounds.position.x + _bounds.size.x
		cam.limit_bottom = _bounds.position.y + _bounds.size.y
	else:
		cam.limit_left = -DEFAULT_LIMIT
		cam.limit_top = -DEFAULT_LIMIT
		cam.limit_right = DEFAULT_LIMIT
		cam.limit_bottom = DEFAULT_LIMIT


func _clamp_position_to_bounds(pos: Vector2) -> Vector2:
	if not _has_bounds:
		return pos
	return Vector2(
		clampf(pos.x, float(_bounds.position.x), float(_bounds.position.x + _bounds.size.x)),
		clampf(pos.y, float(_bounds.position.y), float(_bounds.position.y + _bounds.size.y))
	)
