# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name PackDescriptor
extends RefCounted
## 已校验玩家内容包（datapack / resourcepack）的元信息描述。

const KIND_DATAPACK := &"datapack"
const KIND_RESOURCEPACK := &"resourcepack"

var id: String = ""
var kind: StringName = &""
var version: String = ""
var engine_compat_min: String = ""
var engine_compat_max: String = ""
var dependencies: Array[Dictionary] = []
var declared_overrides: PackedStringArray = PackedStringArray()
var compatible_from_versions: PackedStringArray = PackedStringArray()
var content_sha256: String = ""
var source_kind: StringName = &""
var source_label: String = ""


func clone() -> PackDescriptor:
	var copy := PackDescriptor.new()
	copy.id = id
	copy.kind = kind
	copy.version = version
	copy.engine_compat_min = engine_compat_min
	copy.engine_compat_max = engine_compat_max
	for dep in dependencies:
		copy.dependencies.append(dep.duplicate(true))
	copy.declared_overrides = declared_overrides.duplicate()
	copy.compatible_from_versions = compatible_from_versions.duplicate()
	copy.content_sha256 = content_sha256
	copy.source_kind = source_kind
	copy.source_label = source_label
	return copy


func to_dict() -> Dictionary:
	var deps_copy: Array = []
	for dep in dependencies:
		deps_copy.append(dep.duplicate(true))
	return {
		"id": id,
		"kind": String(kind),
		"version": version,
		"engine_compat_min": engine_compat_min,
		"engine_compat_max": engine_compat_max,
		"dependencies": deps_copy,
		"declared_overrides": Array(declared_overrides),
		"compatible_from_versions": Array(compatible_from_versions),
		"content_sha256": content_sha256,
		"source_kind": String(source_kind),
	}


func to_save_record() -> Dictionary:
	return {
		"id": id,
		"version": version,
		"content_sha256": content_sha256,
	}


func is_compatible_with_saved_version(saved_version: String) -> bool:
	if saved_version == version:
		return true
	for allowed in compatible_from_versions:
		if allowed == saved_version:
			return true
	return false
