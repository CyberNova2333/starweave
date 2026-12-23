# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name CameraService
extends Node
## 原生 2D 相机服务：统一协调 Camera2D 绑定、目标跟随、矩形边界限制、缩放、屏幕抖动与一次性候选清单驱动选择。
## 无外部扩展时内置 DefaultCameraDriver 直接工作；装配期允许一次性绑定已锁定 ImplementationSet，
## 运行期仅允许在已锁定清单内按 ID 切换，禁止运行中更换整份候选清单（见 ADR-0007）。

const DEFAULT_LIMIT := DefaultCameraDriver.DEFAULT_LIMIT
const INT32_MIN := -2147483648
const INT32_MAX := 2147483647

signal target_changed(target: Node2D)
signal bounds_changed(bounds: Rect2i)
signal shake_started(intensity: float, duration_sec: float)

var _camera: Camera2D = null
var _has_bound_camera: bool = false
var _updating_binding: bool = false

var _target: WeakRef = null
var _has_bounds: bool = false
var _bounds: Rect2i = Rect2i()
var _follow_smoothing: float = 0.0
var _zoom: Vector2 = Vector2.ONE

var _shake_remaining: float = 0.0
var _shake_gen: int = 0
var _target_gen: int = 0
var _bounds_gen: int = 0

var _default_driver: DefaultCameraDriver = null
var _driver_choices: ImplementationSet = null
var _active_driver: RefCounted = null
var _driver_set_locked: bool = false


func _init() -> void:
	_default_driver = DefaultCameraDriver.new()
	_active_driver = _default_driver


## 启动装配期一次性绑定已锁定的相机驱动候选清单；重复绑定或在服务投入正式使用后绑定均返回 ERR_ALREADY_IN_USE，保持原集合与绑定不变。
func bind_driver_set(choices: ImplementationSet, initial_driver_id: StringName = &"") -> Error:
	if _updating_binding:
		return ERR_BUSY
	if _driver_set_locked:
		return ERR_ALREADY_IN_USE
	if choices == null:
		return ERR_INVALID_PARAMETER
	var selected := choices.select(initial_driver_id)
	if selected == null:
		return ERR_DOES_NOT_EXIST
	_driver_choices = choices
	_driver_set_locked = true
	return _switch_active_driver(selected)


## 在当前已锁定的候选清单内按 ID 切换相机驱动；未绑定清单时仅接受空名选用默认驱动并固定默认装配。
## 点名不存在时返回 ERR_DOES_NOT_EXIST，原有有效驱动与相机绑定保持不变。
func select_driver(driver_id: StringName = &"") -> Error:
	if _updating_binding:
		return ERR_BUSY
	var selected: RefCounted = null
	if _driver_choices == null:
		if not driver_id.is_empty():
			return ERR_DOES_NOT_EXIST
		selected = _default_driver
	else:
		selected = _driver_choices.select(driver_id)
		if selected == null:
			return ERR_DOES_NOT_EXIST
	_driver_set_locked = true
	return _switch_active_driver(selected)


func get_active_driver() -> RefCounted:
	return _active_driver


func bind_camera(camera: Camera2D) -> Error:
	if _updating_binding:
		return ERR_BUSY
	if camera == null or not is_instance_valid(camera):
		return ERR_INVALID_PARAMETER

	_updating_binding = true
	var prev_cam := _reconcile_bound_camera_locked()
	if not is_instance_valid(self):
		return ERR_UNAVAILABLE
	if prev_cam != null and prev_cam != camera:
		_detach_bound_camera_locked(prev_cam, _active_driver)
		if not is_instance_valid(self):
			return ERR_UNAVAILABLE
	if not is_instance_valid(camera):
		_updating_binding = false
		return ERR_UNAVAILABLE

	var drv := _active_driver
	if not _sync_driver_state_before_bind(drv):
		return ERR_UNAVAILABLE
	if not is_instance_valid(camera):
		if _has_bound_camera:
			_detach_bound_camera_locked(null, _active_driver)
		if is_instance_valid(self):
			_updating_binding = false
		return ERR_UNAVAILABLE

	_camera = camera
	_has_bound_camera = true
	_driver_set_locked = true
	_camera.zoom = _zoom
	if drv != null and drv.has_method("on_camera_bound"):
		drv.call("on_camera_bound", camera)
	if not is_instance_valid(self):
		return ERR_UNAVAILABLE
	if not is_instance_valid(_camera):
		_detach_bound_camera_locked(null, _active_driver)
		if is_instance_valid(self):
			_updating_binding = false
		return ERR_UNAVAILABLE
	_updating_binding = false
	return OK


func unbind_camera() -> void:
	if _updating_binding:
		return
	_updating_binding = true
	var old_cam := _camera if is_instance_valid(_camera) else null
	if _has_bound_camera or old_cam != null:
		_detach_bound_camera_locked(old_cam, _active_driver)
	else:
		_clear_shake_state()
		if _active_driver != null and _active_driver.has_method("stop_shake"):
			_active_driver.call("stop_shake")
	if is_instance_valid(self):
		_updating_binding = false


func get_bound_camera() -> Camera2D:
	return _reconcile_bound_camera()


func set_follow_target(target: Node2D, snap_immediately: bool = false) -> void:
	var valid_target: Node2D = target if (target != null and is_instance_valid(target)) else null
	if valid_target != null:
		_driver_set_locked = true
	_target_gen += 1
	var tgen := _target_gen
	_target = weakref(valid_target) if valid_target != null else null
	if _active_driver != null and _active_driver.has_method("on_target_changed"):
		_active_driver.call("on_target_changed", valid_target, snap_immediately)
	elif snap_immediately and valid_target != null:
		snap_to(valid_target.global_position)
	if not is_instance_valid(self) or _target_gen != tgen:
		return
	var emit_target: Node2D = valid_target if (valid_target != null and is_instance_valid(valid_target)) else null
	target_changed.emit(emit_target)


func get_follow_target() -> Node2D:
	if _target == null:
		return null
	var obj: Variant = _target.get_ref()
	return (obj as Node2D) if (obj is Node2D and is_instance_valid(obj)) else null


func set_follow_smoothing(speed: float) -> Error:
	if is_nan(speed) or is_inf(speed) or speed < 0.0:
		return ERR_INVALID_PARAMETER
	_follow_smoothing = speed
	if _active_driver != null and _active_driver.has_method("on_follow_smoothing_changed"):
		_active_driver.call("on_follow_smoothing_changed", _follow_smoothing)
	return OK


func set_zoom(next_zoom: Vector2) -> Error:
	if not next_zoom.is_finite() or next_zoom.x <= 0.0 or next_zoom.y <= 0.0:
		return ERR_INVALID_PARAMETER
	_zoom = next_zoom
	if is_instance_valid(_camera):
		_camera.zoom = _zoom
	if _active_driver != null and _active_driver.has_method("on_zoom_changed"):
		_active_driver.call("on_zoom_changed", _zoom)
	return OK


func set_bounds(bounds: Rect2i) -> Error:
	if bounds.size.x <= 0 or bounds.size.y <= 0:
		return ERR_INVALID_PARAMETER
	var right := bounds.position.x + bounds.size.x
	var bottom := bounds.position.y + bounds.size.y
	if (
		bounds.position.x < INT32_MIN
		or bounds.position.y < INT32_MIN
		or right > INT32_MAX
		or bottom > INT32_MAX
		or right <= bounds.position.x
		or bottom <= bounds.position.y
	):
		return ERR_INVALID_PARAMETER
	_reconcile_bound_camera()
	if not is_instance_valid(self):
		return ERR_UNAVAILABLE
	_bounds_gen += 1
	var bgen := _bounds_gen
	_has_bounds = true
	_bounds = bounds
	if _active_driver != null and _active_driver.has_method("on_bounds_changed"):
		_active_driver.call("on_bounds_changed", bounds)
	if not is_instance_valid(self):
		return ERR_UNAVAILABLE
	if _bounds_gen == bgen:
		bounds_changed.emit(bounds)
	return OK


func clear_bounds() -> void:
	_reconcile_bound_camera()
	if not is_instance_valid(self):
		return
	_bounds_gen += 1
	var bgen := _bounds_gen
	_has_bounds = false
	_bounds = Rect2i()
	if _active_driver != null and _active_driver.has_method("on_bounds_cleared"):
		_active_driver.call("on_bounds_cleared")
	if not is_instance_valid(self) or _bounds_gen != bgen:
		return
	bounds_changed.emit(Rect2i())


func get_bounds() -> Rect2i:
	return _bounds


func has_bounds() -> bool:
	return _has_bounds


func snap_to(world_position: Vector2) -> void:
	if not world_position.is_finite():
		return
	_driver_set_locked = true
	var clamped := _clamp_position_to_bounds(world_position)
	if _active_driver != null and _active_driver.has_method("snap_to"):
		_active_driver.call("snap_to", clamped)
	elif is_instance_valid(_camera):
		_camera.global_position = clamped


func trigger_shake(intensity: float, duration_sec: float) -> Error:
	if is_nan(intensity) or is_inf(intensity) or intensity < 0.0:
		return ERR_INVALID_PARAMETER
	if is_nan(duration_sec) or is_inf(duration_sec) or duration_sec <= 0.0:
		return ERR_INVALID_PARAMETER
	_driver_set_locked = true
	_shake_gen += 1
	var sgen := _shake_gen
	_shake_remaining = maxf(_shake_remaining, duration_sec)
	if _active_driver != null and _active_driver.has_method("trigger_shake"):
		_active_driver.call("trigger_shake", intensity, duration_sec)
	if not is_instance_valid(self):
		return ERR_UNAVAILABLE
	if _shake_gen == sgen:
		shake_started.emit(intensity, duration_sec)
	return OK


func stop_shake() -> void:
	_clear_shake_state()
	if is_instance_valid(_camera):
		_camera.offset = Vector2.ZERO
	if _active_driver != null and _active_driver.has_method("stop_shake"):
		_active_driver.call("stop_shake")


func is_shaking() -> bool:
	return _shake_remaining > 0.0


## 确定性单步更新（供 _process 自动调用，也便于无头测试按固定 delta 精确步进验证）。
func step(delta: float) -> void:
	if delta < 0.0 or is_nan(delta) or is_inf(delta):
		return
	_reconcile_bound_camera()
	if not is_instance_valid(self):
		return
	var drv := _active_driver
	var sgen := _shake_gen
	if drv != null and drv.has_method("step"):
		drv.call("step", delta)
		if not is_instance_valid(self):
			return
	if _shake_gen == sgen and _shake_remaining > 0.0:
		_shake_remaining = maxf(0.0, _shake_remaining - delta)
		if _shake_remaining <= 0.0:
			_clear_shake_state()


func _process(delta: float) -> void:
	step(delta)


func _switch_active_driver(selected: RefCounted) -> Error:
	if _active_driver == selected:
		return OK
	_updating_binding = true
	var cur_cam := _reconcile_bound_camera_locked()
	if not is_instance_valid(self):
		return ERR_UNAVAILABLE
	var old_driver := _active_driver
	var had_binding := _has_bound_camera or cur_cam != null
	_clear_shake_state()
	if is_instance_valid(cur_cam):
		cur_cam.offset = Vector2.ZERO
	_camera = null
	_has_bound_camera = false
	_active_driver = selected
	if old_driver != null:
		if old_driver.has_method("stop_shake"):
			old_driver.call("stop_shake")
		if had_binding and old_driver.has_method("on_camera_unbound"):
			old_driver.call("on_camera_unbound")
	if is_instance_valid(self):
		_updating_binding = false
	return OK


func _reconcile_bound_camera() -> Camera2D:
	if _updating_binding:
		return _camera if is_instance_valid(_camera) else null
	_updating_binding = true
	var cam := _reconcile_bound_camera_locked()
	if is_instance_valid(self):
		_updating_binding = false
	return cam


func _reconcile_bound_camera_locked() -> Camera2D:
	if not is_instance_valid(_camera):
		_camera = null
	if _camera == null and _has_bound_camera:
		_detach_bound_camera_locked(null, _active_driver)
	return _camera if is_instance_valid(_camera) else null


func _detach_bound_camera_locked(cam: Camera2D, drv: RefCounted) -> void:
	_clear_shake_state()
	if is_instance_valid(cam):
		cam.offset = Vector2.ZERO
	_camera = null
	_has_bound_camera = false
	if drv != null:
		if drv.has_method("stop_shake"):
			drv.call("stop_shake")
		if drv.has_method("on_camera_unbound"):
			drv.call("on_camera_unbound")


func _sync_driver_state_before_bind(drv: RefCounted) -> bool:
	if drv == null:
		return is_instance_valid(self)
	if drv.has_method("on_follow_smoothing_changed"):
		drv.call("on_follow_smoothing_changed", _follow_smoothing)
		if not is_instance_valid(self):
			return false
	if drv.has_method("on_zoom_changed"):
		drv.call("on_zoom_changed", _zoom)
		if not is_instance_valid(self):
			return false
	if _has_bounds:
		if drv.has_method("on_bounds_changed"):
			drv.call("on_bounds_changed", _bounds)
			if not is_instance_valid(self):
				return false
	elif drv.has_method("on_bounds_cleared"):
		drv.call("on_bounds_cleared")
		if not is_instance_valid(self):
			return false
	if drv.has_method("on_target_changed"):
		drv.call("on_target_changed", get_follow_target(), false)
		if not is_instance_valid(self):
			return false
	return true


func _clear_shake_state() -> void:
	_shake_gen += 1
	_shake_remaining = 0.0


func _clamp_position_to_bounds(pos: Vector2) -> Vector2:
	if not _has_bounds:
		return pos
	return Vector2(
		clampf(pos.x, float(_bounds.position.x), float(_bounds.position.x + _bounds.size.x)),
		clampf(pos.y, float(_bounds.position.y), float(_bounds.position.y + _bounds.size.y))
	)
