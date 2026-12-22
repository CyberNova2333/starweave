# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name StarweaveTestCase
extends RefCounted
## Starweave 零依赖 GDScript 无头测试基类。

var _failures: Array[String] = []
var _assertion_count: int = 0


func before_each() -> void:
	pass


func after_each() -> void:
	pass


func reset_case_state() -> void:
	_failures.clear()
	_assertion_count = 0


func get_failures() -> Array[String]:
	return _failures.duplicate()


func get_assertion_count() -> int:
	return _assertion_count


func has_failures() -> bool:
	return not _failures.is_empty()


func fail(message: String) -> void:
	_assertion_count += 1
	_failures.append(message)


func assert_true(condition: bool, message: String = "") -> void:
	_assertion_count += 1
	if not condition:
		_failures.append(message if not message.is_empty() else "预期条件为 true，实际为 false。")


func assert_false(condition: bool, message: String = "") -> void:
	_assertion_count += 1
	if condition:
		_failures.append(message if not message.is_empty() else "预期条件为 false，实际为 true。")


func assert_eq(actual: Variant, expected: Variant, message: String = "") -> void:
	_assertion_count += 1
	if actual != expected:
		var detail: String = "预期相等：期望 %s，实际 %s。" % [var_to_str(expected), var_to_str(actual)]
		_failures.append("%s（%s）" % [message, detail] if not message.is_empty() else detail)


func assert_ne(actual: Variant, unexpected: Variant, message: String = "") -> void:
	_assertion_count += 1
	if actual == unexpected:
		var detail: String = "预期不相等：实际值与禁止值均为 %s。" % var_to_str(actual)
		_failures.append("%s（%s）" % [message, detail] if not message.is_empty() else detail)


func assert_has(container: Variant, key: Variant, message: String = "") -> void:
	_assertion_count += 1
	var found: bool = false
	if container is Dictionary:
		found = (container as Dictionary).has(key)
	elif container is Array:
		found = (container as Array).has(key)
	if not found:
		var detail: String = "容器不包含预期元素或键：%s。" % var_to_str(key)
		_failures.append("%s（%s）" % [message, detail] if not message.is_empty() else detail)


func assert_error_code(actual: Error, expected: Error, message: String = "") -> void:
	_assertion_count += 1
	if actual != expected:
		var detail: String = "错误码不匹配：期望 %s(%d)，实际 %s(%d)。" % [
			error_string(expected),
			int(expected),
			error_string(actual),
			int(actual),
		]
		_failures.append("%s（%s）" % [message, detail] if not message.is_empty() else detail)
