# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name HeadlessTestCase
extends RefCounted
## 零依赖 GDScript 无头测试基类（含严格类型比对，避免 String/StringName 静默漂移）。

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
	if not _strict_variant_eq(actual, expected):
		var detail: String = "预期严格相等：期望 (%s)%s，实际 (%s)%s。" % [
			type_string(typeof(expected)),
			_format_variant_bounded(expected),
			type_string(typeof(actual)),
			_format_variant_bounded(actual),
		]
		_failures.append("%s（%s）" % [message, detail] if not message.is_empty() else detail)


func assert_ne(actual: Variant, unexpected: Variant, message: String = "") -> void:
	_assertion_count += 1
	if _strict_variant_eq(actual, unexpected):
		var detail: String = "预期不相等：实际值与禁止值均为 (%s)%s。" % [
			type_string(typeof(actual)),
			_format_variant_bounded(actual),
		]
		_failures.append("%s（%s）" % [message, detail] if not message.is_empty() else detail)


func assert_has(container: Variant, key: Variant, message: String = "") -> void:
	_assertion_count += 1
	var found: bool = false
	if container is Dictionary:
		var d: Dictionary = container as Dictionary
		if d.has(key):
			for existing_k in d.keys():
				if _strict_variant_eq(existing_k, key, 0):
					found = true
					break
	elif container is Array:
		for elem in container as Array:
			if _strict_variant_eq(elem, key, 0):
				found = true
				break
	if not found:
		var detail: String = "容器不包含严格匹配的预期元素或键：(%s)%s。" % [
			type_string(typeof(key)),
			_format_variant_bounded(key),
		]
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


const _MAX_EQ_DEPTH: int = 64
const _MAX_FORMAT_DEPTH: int = 8


static func _format_variant_bounded(value: Variant, depth: int = 0) -> String:
	if depth >= _MAX_FORMAT_DEPTH:
		return "<max-depth>"
	var t := typeof(value)
	if t == TYPE_ARRAY:
		var parts: Array[String] = []
		for item in (value as Array):
			parts.append(_format_variant_bounded(item, depth + 1))
		return "[%s]" % ", ".join(parts)
	if t == TYPE_DICTIONARY:
		var parts: Array[String] = []
		for k in (value as Dictionary):
			parts.append("%s: %s" % [_format_variant_bounded(k, depth + 1), _format_variant_bounded((value as Dictionary)[k], depth + 1)])
		return "{%s}" % ", ".join(parts)
	return var_to_str(value)


func _strict_variant_eq(a: Variant, b: Variant, depth: int = 0) -> bool:
	if depth > _MAX_EQ_DEPTH:
		return false
	var ta: int = typeof(a)
	var tb: int = typeof(b)
	if ta != tb:
		return false
	if ta == TYPE_FLOAT:
		var fa: float = float(a)
		var fb: float = float(b)
		if is_nan(fa) and is_nan(fb):
			return true
		return fa == fb
	if ta == TYPE_ARRAY:
		var aa: Array = a as Array
		var ab: Array = b as Array
		if aa.size() != ab.size():
			return false
		for i in range(aa.size()):
			if not _strict_variant_eq(aa[i], ab[i], depth + 1):
				return false
		return true
	if ta == TYPE_DICTIONARY:
		var da: Dictionary = a as Dictionary
		var db: Dictionary = b as Dictionary
		if da.size() != db.size():
			return false
		# 按 Variant 类型分桶建立 O(1) 标量索引，避免 O(K^2) 嵌套全扫描，仅对容器键与 NaN 键回退线性比对
		var scalar_buckets: Dictionary = {}
		var fallback_keys: Array = []
		for kb in db.keys():
			var tk: int = typeof(kb)
			if tk == TYPE_ARRAY or tk == TYPE_DICTIONARY or (tk == TYPE_FLOAT and is_nan(float(kb))):
				fallback_keys.append(kb)
			else:
				if not scalar_buckets.has(tk):
					scalar_buckets[tk] = {}
				(scalar_buckets[tk] as Dictionary)[kb] = db[kb]

		for ka in da.keys():
			var tk: int = typeof(ka)
			if tk == TYPE_ARRAY or tk == TYPE_DICTIONARY or (tk == TYPE_FLOAT and is_nan(float(ka))):
				var matched_kb: bool = false
				for kb in fallback_keys:
					if _strict_variant_eq(ka, kb, depth + 1):
						if not _strict_variant_eq(da[ka], db[kb], depth + 1):
							return false
						matched_kb = true
						break
				if not matched_kb:
					return false
			else:
				if not scalar_buckets.has(tk):
					return false
				var bucket: Dictionary = scalar_buckets[tk] as Dictionary
				if not bucket.has(ka):
					return false
				if not _strict_variant_eq(da[ka], bucket[ka], depth + 1):
					return false
		return true
	return a == b
