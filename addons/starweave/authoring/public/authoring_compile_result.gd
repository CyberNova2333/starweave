# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name AuthoringCompileResult
extends RefCounted
## L4 内容束单向编译结果对象。
## 编译失败时严格返回空产物并保留结构化 diagnostics（含 resource_path、entry_id、field、code、message）。

var ok: bool = false
var error: Error = ERR_INVALID_DATA
var diagnostics: Array[Dictionary] = []
var warnings: Array[Dictionary] = []
## 纯 JSON 兼容字典，严格对应 L1 ContentRegistry.CATEGORIES 六个类别，可直接传入 RuntimeBootConfig.base_definitions。
var base_definitions: Dictionary = {}
## 保留用于与 RuntimeBootConfig.base_resources 对齐的基础资源字典（默认空字典）。
var base_resources: Dictionary = {}
## 遭遇中声明的战斗音乐映射：bgm_id (StringName) -> AudioStream。
var bgm_streams: Dictionary = {}
## 地图清单映射：map_id (String) -> {"scene": PackedScene, "mode_id": StringName}。
var room_scenes: Dictionary = {}


static func success(
	definitions: Dictionary,
	resources: Dictionary,
	streams: Dictionary,
	scenes: Dictionary,
	warning_list: Array[Dictionary] = []
) -> AuthoringCompileResult:
	var res := AuthoringCompileResult.new()
	res.ok = true
	res.error = OK
	res.base_definitions = LocationRecord.deep_clone_json_value(definitions) as Dictionary
	res.base_resources = LocationRecord.deep_clone_json_value(resources) as Dictionary
	res.bgm_streams = streams.duplicate()
	res.room_scenes = _clone_room_scenes(scenes)
	res.warnings = _clone_diag_list(warning_list)
	return res


static func failure(
	err: Error,
	diag_list: Array[Dictionary],
	warning_list: Array[Dictionary] = []
) -> AuthoringCompileResult:
	var res := AuthoringCompileResult.new()
	res.ok = false
	res.error = err if err != OK else ERR_INVALID_DATA
	res.diagnostics = _clone_diag_list(diag_list)
	res.warnings = _clone_diag_list(warning_list)
	return res


## 返回 base_definitions 的深拷贝，防止调用方修改影响同一编译结果的再次复用。
func get_base_definitions_copy() -> Dictionary:
	if not ok:
		return {}
	return LocationRecord.deep_clone_json_value(base_definitions) as Dictionary


## 返回 room_scenes 的安全浅结构拷贝。
func get_room_scenes_copy() -> Dictionary:
	if not ok:
		return {}
	return _clone_room_scenes(room_scenes)


## 返回 bgm_streams 的浅拷贝（StringName -> AudioStream）。
func get_bgm_streams_copy() -> Dictionary:
	if not ok:
		return {}
	return bgm_streams.duplicate()


static func _clone_room_scenes(scenes: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for k in scenes:
		var item: Variant = scenes[k]
		if item is Dictionary:
			out[String(k)] = (item as Dictionary).duplicate()
	return out


static func _clone_diag_list(items: Array[Dictionary]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for item in items:
		out.append(item.duplicate(true))
	return out


## 校验命名空间是否与 L1 PackMerger 一致（2..48 字符，[a-z][a-z0-9_-]*）。
static func is_valid_namespace(text: String) -> bool:
	if text.length() < 2 or text.length() > 48:
		return false
	var first := text.unicode_at(0)
	if first < 97 or first > 122:
		return false
	for idx in range(1, text.length()):
		var c := text.unicode_at(idx)
		var ok := (c >= 97 and c <= 122) or (c >= 48 and c <= 57) or c == 95 or c == 45
		if not ok:
			return false
	return true


## 校验内容 ID 是否满足 L1 ContentRegistry / PackMerger 要求的 namespace:local_id 规则。
static func is_valid_scoped_id(text: String) -> bool:
	var parts := text.split(":")
	if parts.size() != 2:
		return false
	var ns := parts[0]
	var local := parts[1]
	if not is_valid_namespace(ns):
		return false
	if local.is_empty() or local.length() > 64:
		return false
	if local.begins_with("/") or local.ends_with("/") or local.contains("//"):
		return false
	for seg in local.split("/"):
		if seg.is_empty() or seg == "." or seg == "..":
			return false
		var first := seg.unicode_at(0)
		if not ((first >= 97 and first <= 122) or (first >= 48 and first <= 57)):
			return false
		for idx in range(seg.length()):
			var c := seg.unicode_at(idx)
			var ok := (c >= 97 and c <= 122) or (c >= 48 and c <= 57) or c == 95 or c == 45
			if not ok:
				return false
	return true
