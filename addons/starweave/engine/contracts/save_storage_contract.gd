# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name SaveStorageContract
extends RefCounted
## 存档存储后端的正式跨语言契约（ClassDB + Variant ABI）。
## GDScript 实现可直接继承本类；Rust / GDExtension 等外部实现只需继承 RefCounted
## 并提供同名同参数签名的公开方法，无需继承本 GDScript 脚本。

const MAX_KEY_LENGTH := 128

const _WINDOWS_RESERVED_NAMES := {
	"CON": true,
	"PRN": true,
	"AUX": true,
	"NUL": true,
	"COM1": true,
	"COM2": true,
	"COM3": true,
	"COM4": true,
	"COM5": true,
	"COM6": true,
	"COM7": true,
	"COM8": true,
	"COM9": true,
	"LPT1": true,
	"LPT2": true,
	"LPT3": true,
	"LPT4": true,
	"LPT5": true,
	"LPT6": true,
	"LPT7": true,
	"LPT8": true,
	"LPT9": true,
}


## 按键读取完整字节。返回字典固定包含：
## { "error": int (Error), "bytes": PackedByteArray }。
func read_bytes(_key: String) -> Dictionary:
	return {
		"error": ERR_UNAVAILABLE,
		"bytes": PackedByteArray(),
	}


## 按键原子写入字节（实现须保证写入临时位置并原子替换，失败时不得破坏原数据）。
func write_bytes_atomic(_key: String, _data: PackedByteArray) -> Error:
	return ERR_UNAVAILABLE


## 检查指定键是否存在可读数据。
func exists(_key: String) -> bool:
	return false


## 删除指定键。
func remove(_key: String) -> Error:
	return ERR_UNAVAILABLE


## 列出匹配前缀的全部存储键（按字典序返回）。
func list_keys(_prefix: String = "") -> PackedStringArray:
	return PackedStringArray()


## 校验存储键是否安全：禁止路径穿越、隐藏段（前导点）、尾随点、反斜杠、控制字符与非法分隔符。
static func is_safe_key(key: String) -> bool:
	if key.is_empty() or key.length() > MAX_KEY_LENGTH:
		return false
	if key.strip_edges() != key:
		return false
	if key.begins_with("/") or key.ends_with("/") or key.contains("//"):
		return false
	for idx in range(key.length()):
		var code := key.unicode_at(idx)
		var ok := (
			(code >= 48 and code <= 57) # 0-9
			or (code >= 65 and code <= 90) # A-Z
			or (code >= 97 and code <= 122) # a-z
			or code == 45 # -
			or code == 46 # .
			or code == 47 # /
			or code == 95 # _
		)
		if not ok:
			return false
	for segment in key.split("/"):
		if segment.is_empty() or segment == "." or segment == "..":
			return false
		# 禁止前导点（隐藏文件）、尾随点（Windows 路径尾点静默剥离碰撞）与 Windows 保留设备名
		if segment.begins_with(".") or segment.ends_with("."):
			return false
		var base_upper := segment.get_slice(".", 0).to_upper()
		if _WINDOWS_RESERVED_NAMES.has(base_upper):
			return false
	return true


## 检查任意 RefCounted 候选对象（含跨语言 GDExtension 实现）是否满足本存储契约签名。
static func is_valid_backend(candidate: RefCounted) -> bool:
	if candidate == null:
		return false
	if candidate is SaveStorageContract:
		return true

	# 契约方法规格：min_call_argc / max_call_argc 以及各位置参数允许的 Variant 类型集合（TYPE_NIL 表示 Variant）
	var specs: Dictionary = {
		"read_bytes": {"min_call": 1, "max_call": 1, "arg_types": [TYPE_STRING]},
		"write_bytes_atomic": {"min_call": 2, "max_call": 2, "arg_types": [TYPE_STRING, TYPE_PACKED_BYTE_ARRAY]},
		"exists": {"min_call": 1, "max_call": 1, "arg_types": [TYPE_STRING]},
		"remove": {"min_call": 1, "max_call": 1, "arg_types": [TYPE_STRING]},
		"list_keys": {"min_call": 0, "max_call": 1, "arg_types": [TYPE_STRING]},
	}

	# Godot get_method_list() 按派生类到基类顺序返回，首次出现即为最派生覆写，禁止被基类覆盖
	var method_map: Dictionary = {}
	for entry in candidate.get_method_list():
		if entry is Dictionary:
			var name_str := String(entry.get("name", ""))
			if specs.has(name_str) and not method_map.has(name_str):
				method_map[name_str] = entry

	for method_name in specs:
		if not method_map.has(method_name):
			return false
		var meta: Dictionary = method_map[method_name]
		var flags := int(meta.get("flags", 0))
		if (flags & METHOD_FLAG_STATIC) != 0:
			return false
		var args_raw: Variant = meta.get("args", [])
		var defaults_raw: Variant = meta.get("default_args", [])
		var args_list: Array = (args_raw as Array) if args_raw is Array else []
		var total_args: int = args_list.size()
		var default_count: int = (defaults_raw as Array).size() if defaults_raw is Array else 0
		var min_args: int = maxi(0, total_args - default_count)
		var is_vararg := (flags & METHOD_FLAG_VARARG) != 0

		var spec: Dictionary = specs[method_name]
		var min_call: int = int(spec["min_call"])
		var max_call: int = int(spec["max_call"])
		if min_args > min_call:
			return false
		if not is_vararg and total_args < max_call:
			return false

		var expected_types: Array = spec["arg_types"]
		var check_count := mini(args_list.size(), expected_types.size())
		for i in range(check_count):
			var arg_info: Variant = args_list[i]
			if arg_info is Dictionary:
				var arg_type := int((arg_info as Dictionary).get("type", TYPE_NIL))
				var want_type := int(expected_types[i])
				if arg_type != TYPE_NIL and arg_type != want_type:
					return false
	return true
