# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name MenuAxisRepeater
extends RefCounted
## 轻量公开菜单方向步进辅助（零全局状态、无输入框架封装）。
## 统一处理虚拟摇杆/手柄摇杆的滞回阈值，并与数字方向键去重，供默认 UI 组件与游戏自定义菜单共享。

var enter_threshold: float = 0.55
var exit_threshold: float = 0.25

var _axis_dir: Vector2i = Vector2i.ZERO


func reset() -> void:
	_axis_dir = Vector2i.ZERO


## 消费一次方向向量变化；仅当跨入新方向且对应数字方向键当前未按下时返回非零步进方向。
func consume_move_vector(vec: Vector2, input_service: InputActionService = null) -> Vector2i:
	var next_dir := _compute_dir(vec)
	if next_dir == _axis_dir:
		return Vector2i.ZERO
	_axis_dir = next_dir
	if next_dir != Vector2i.ZERO and not _is_digital_pressed(input_service, next_dir):
		return next_dir
	return Vector2i.ZERO


func _compute_dir(vec: Vector2) -> Vector2i:
	if not vec.is_finite():
		return Vector2i.ZERO
	var enter_t := clampf(enter_threshold, 0.1, 0.99)
	var exit_t := clampf(exit_threshold, 0.0, enter_t * 0.9)
	var orth_hyst := enter_t - exit_t
	var ax := absf(vec.x)
	var ay := absf(vec.y)

	if _axis_dir != Vector2i.ZERO:
		if _axis_dir.x != 0 and (vec.x * float(_axis_dir.x)) > exit_t:
			if ay >= enter_t and ay >= ax + orth_hyst:
				return Vector2i(0, 1 if vec.y > 0.0 else -1)
			return _axis_dir
		if _axis_dir.y != 0 and (vec.y * float(_axis_dir.y)) > exit_t:
			if ax >= enter_t and ax >= ay + orth_hyst:
				return Vector2i(1 if vec.x > 0.0 else -1, 0)
			return _axis_dir

	if ax >= enter_t and ax >= ay:
		return Vector2i(1 if vec.x > 0.0 else -1, 0)
	if ay >= enter_t and ay > ax:
		return Vector2i(0, 1 if vec.y > 0.0 else -1)
	return Vector2i.ZERO


static func _is_digital_pressed(input_service: InputActionService, dir: Vector2i) -> bool:
	if input_service == null or not is_instance_valid(input_service):
		return false
	if dir == Vector2i.LEFT:
		return input_service.is_action_pressed(InputActionService.ACTION_MOVE_LEFT)
	if dir == Vector2i.RIGHT:
		return input_service.is_action_pressed(InputActionService.ACTION_MOVE_RIGHT)
	if dir == Vector2i.UP:
		return input_service.is_action_pressed(InputActionService.ACTION_MOVE_UP)
	if dir == Vector2i.DOWN:
		return input_service.is_action_pressed(InputActionService.ACTION_MOVE_DOWN)
	return false
