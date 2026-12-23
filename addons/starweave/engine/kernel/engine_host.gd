# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name EngineHost
extends Node
## 挂在游戏常驻主场景下。游戏负责创建模块并传入依赖，入口只在主线程上装配一次。

## 整批候选已可用。监听者可以立即选择实现。
signal started

# 持有本次启动的清单，避免调用方修改传入数组时影响其生命周期。
var _active_sets: Array[ImplementationSet] = []


## 失败时不锁定任何新清单，可以改正后重试。没有扩展点的游戏可直接启动。
func start(sets: Array[ImplementationSet] = []) -> Error:
	if is_started():
		return ERR_ALREADY_IN_USE

	var result := ImplementationSet._lock_all(sets)
	if result != OK:
		return result

	_active_sets = sets.duplicate()
	_active_sets.make_read_only()
	started.emit()
	return OK


func is_started() -> bool:
	return _active_sets.is_read_only()
