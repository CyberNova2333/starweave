# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name ImplementationSet
extends RefCounted
## 一个扩展点的实现清单。由游戏在启动时创建，只传给需要这个扩展点的模块。
## 候选是策略或工厂等对象。锁定清单不会复制候选，也不会冻结对象自己的状态。

var _items: Dictionary[StringName, RefCounted] = {}


func _init(default_impl: RefCounted) -> void:
	_items[&""] = default_impl


## 空名称留给默认实现。重复登记返回错误，已有候选保持不变。
func add(id: StringName, implementation: RefCounted) -> Error:
	if _items.is_read_only():
		return ERR_LOCKED
	if implementation == null or id.is_empty() or String(id).strip_edges() != String(id):
		return ERR_INVALID_PARAMETER
	if _items.has(id):
		return ERR_ALREADY_EXISTS
	_items[id] = implementation
	return OK


## 省略名称时选默认项。启动前或点名的实现不存在时返回 null，调用方应停止本次操作。
func select(id: StringName = &"") -> RefCounted:
	if not _items.is_read_only():
		return null
	return _items.get(id)


# 入口同步调用。检查完全部清单再锁定，两次遍历之间不调用候选或发出信号。
static func _lock_all(sets: Array[ImplementationSet]) -> Error:
	var seen: Dictionary[ImplementationSet, bool] = {}
	for choices in sets:
		if choices == null or choices._items[&""] == null:
			return ERR_INVALID_PARAMETER
		if choices._items.is_read_only():
			return ERR_ALREADY_IN_USE
		if seen.has(choices):
			return ERR_ALREADY_EXISTS
		seen[choices] = true

	for choices in sets:
		choices._items.make_read_only()
	return OK
