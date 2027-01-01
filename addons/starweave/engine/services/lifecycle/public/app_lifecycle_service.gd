# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name AppLifecycleService
extends Node
## 应用窗口失焦、移动端切后台与前台恢复的统一生命周期转发服务。
## 去重冗余系统通知（确保单次切后台/恢复不重复触发），并在失焦/后台时强制请求游戏清空残留按键状态。
## 暂停与恢复规则由游戏自身监听信号决定，服务不擅自强改 SceneTree.paused。

signal focus_lost()
signal focus_gained()
signal app_paused()
signal app_resumed()
signal input_reset_requested()

var _focused: bool = true
var _paused_in_background: bool = false
var _focus_gen: int = 0
var _bg_gen: int = 0


func is_window_focused() -> bool:
	return _focused


func is_in_background() -> bool:
	return _paused_in_background


func is_foreground_active() -> bool:
	return _focused and not _paused_in_background


## 供宿主节点通知或无头自动化测试直接驱动系统生命周期事件。
func handle_os_notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT:
			_set_focus(false)
		NOTIFICATION_APPLICATION_FOCUS_IN, NOTIFICATION_WM_WINDOW_FOCUS_IN:
			_set_focus(true)
		NOTIFICATION_APPLICATION_PAUSED:
			_set_background(true)
		NOTIFICATION_APPLICATION_RESUMED:
			_set_background(false)


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_FOCUS_OUT, \
		NOTIFICATION_WM_WINDOW_FOCUS_OUT, \
		NOTIFICATION_APPLICATION_FOCUS_IN, \
		NOTIFICATION_WM_WINDOW_FOCUS_IN, \
		NOTIFICATION_APPLICATION_PAUSED, \
		NOTIFICATION_APPLICATION_RESUMED:
			handle_os_notification(what)


func _set_focus(next_focused: bool) -> void:
	if _focused == next_focused:
		return
	_focused = next_focused
	_focus_gen += 1
	var fgen := _focus_gen
	if not next_focused:
		input_reset_requested.emit()
		if not is_instance_valid(self):
			return
		if _focus_gen == fgen:
			focus_lost.emit()
	else:
		focus_gained.emit()


func _set_background(in_bg: bool) -> void:
	if _paused_in_background == in_bg:
		return
	_paused_in_background = in_bg
	_bg_gen += 1
	var bgen := _bg_gen
	if in_bg:
		var was_focused := _focused
		var fgen := _focus_gen
		if was_focused:
			_focused = false
			_focus_gen += 1
			fgen = _focus_gen
		input_reset_requested.emit()
		if not is_instance_valid(self):
			return
		if was_focused and _focus_gen == fgen:
			focus_lost.emit()
			if not is_instance_valid(self):
				return
		if _bg_gen == bgen:
			app_paused.emit()
	else:
		app_resumed.emit()
