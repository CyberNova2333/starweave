# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name FocusStackService
extends Node
## 有序输入上下文焦点栈服务。
## 栈底始终保留默认上下文（默认 &"gameplay"）；菜单/对话/战斗按需压栈，弹栈后原子恢复上一层。
## 每次栈顶上下文变化都会发出 active_context_changed，供输入服务即时清空上一层残留按下状态。

const DEFAULT_CONTEXT := &"gameplay"
const MAX_STACK_DEPTH := 32

signal active_context_changed(previous_context: StringName, current_context: StringName)

var _base_context: StringName = DEFAULT_CONTEXT
var _stack: Array[Dictionary] = [] # 每项：{ "token": int, "context": StringName, "owner": WeakRef }
var _next_token: int = 0


func _init(base_context: StringName = DEFAULT_CONTEXT) -> void:
	var clean := _normalize_context(base_context)
	_base_context = clean if not clean.is_empty() else DEFAULT_CONTEXT


func get_active_context() -> StringName:
	_prune_invalid_owners()
	if not is_instance_valid(self):
		return DEFAULT_CONTEXT
	if _stack.is_empty():
		return _base_context
	return _stack[_stack.size() - 1]["context"] as StringName


func is_context_active(context: StringName) -> bool:
	return get_active_context() == context


func get_depth() -> int:
	_prune_invalid_owners()
	if not is_instance_valid(self):
		return 0
	return _stack.size()


## 压入一个新输入上下文，返回正整数 token（失败返回 0）。
## 若传入 owner（可选 Object），当 owner 失效时该栈帧会被自动清理并恢复下一层。
func push_context(context: StringName, owner: Object = null) -> int:
	_prune_invalid_owners()
	if not is_instance_valid(self):
		return 0
	var clean := _normalize_context(context)
	if clean.is_empty():
		return 0
	if _stack.size() >= MAX_STACK_DEPTH:
		return 0
	if typeof(owner) == TYPE_OBJECT and not is_instance_valid(owner):
		return 0

	var prev := _peek_context_raw()
	_next_token += 1
	var token := _next_token
	_stack.append({
		"token": token,
		"context": clean,
		"owner": weakref(owner) if owner != null else null,
	})
	var cur := _peek_context_raw()
	if cur != prev:
		active_context_changed.emit(prev, cur)
	return token


## 按压栈 token 精准弹出对应上下文（支持非栈顶条目安全移除，避免 UI 乱序关闭卡死焦点）。
func pop_token(token: int) -> Error:
	_prune_invalid_owners()
	if not is_instance_valid(self):
		return ERR_UNAVAILABLE
	if token <= 0:
		return ERR_INVALID_PARAMETER
	var idx := -1
	for i in range(_stack.size() - 1, -1, -1):
		if int(_stack[i]["token"]) == token:
			idx = i
			break
	if idx == -1:
		return ERR_DOES_NOT_EXIST

	var prev := _peek_context_raw()
	_stack.remove_at(idx)
	var cur := _peek_context_raw()
	if cur != prev:
		active_context_changed.emit(prev, cur)
	return OK


## 按持有者批量移除该对象压入的全部焦点层（如界面关闭或节点退出场景树时调用）。
func remove_owner(owner: Object) -> int:
	if owner == null or not is_instance_valid(owner):
		_prune_invalid_owners()
		return 0
	var prev := _peek_context_raw()
	var removed := 0
	var pruned := false
	for i in range(_stack.size() - 1, -1, -1):
		var ref: Variant = _stack[i]["owner"]
		if ref is WeakRef:
			var obj: Variant = (ref as WeakRef).get_ref()
			if obj == null:
				_stack.remove_at(i)
				pruned = true
			elif obj == owner:
				_stack.remove_at(i)
				removed += 1
	if removed > 0 or pruned:
		var cur := _peek_context_raw()
		if cur != prev:
			active_context_changed.emit(prev, cur)
	return removed


## 清空全部压栈层并回到栈底默认上下文。
func clear_all() -> void:
	var prev := _peek_context_raw()
	if _stack.is_empty():
		return
	_stack.clear()
	var cur := _peek_context_raw()
	if cur != prev:
		active_context_changed.emit(prev, cur)


func get_stack_snapshot() -> Array[StringName]:
	_prune_invalid_owners()
	if not is_instance_valid(self):
		return []
	var out: Array[StringName] = [_base_context]
	for entry in _stack:
		out.append(entry["context"] as StringName)
	return out


func _prune_invalid_owners() -> void:
	if _stack.is_empty():
		return
	var prev := _peek_context_raw()
	var changed := false
	for i in range(_stack.size() - 1, -1, -1):
		var ref: Variant = _stack[i]["owner"]
		if ref is WeakRef and (ref as WeakRef).get_ref() == null:
			_stack.remove_at(i)
			changed = true
	if changed:
		var cur := _peek_context_raw()
		if cur != prev:
			active_context_changed.emit(prev, cur)


func _peek_context_raw() -> StringName:
	if _stack.is_empty():
		return _base_context
	return _stack[_stack.size() - 1]["context"] as StringName


static func _normalize_context(context: StringName) -> StringName:
	var s := String(context)
	if s.is_empty() or s.strip_edges() != s or s.length() > 64:
		return &""
	return context
