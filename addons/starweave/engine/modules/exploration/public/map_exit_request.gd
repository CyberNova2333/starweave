# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name MapExitRequest
extends RefCounted
## 探索房间切出意图纯数据值对象。
## placement 载荷须为纯 JSON 兼容字典，其坐标语义由目标探索模式自行解释。

var target_map_id: String = ""
var entry_id: String = ""
var placement: Dictionary = {}
var mode_override: StringName = &""
var fade_duration_sec: float = 0.0

var _placement_valid: bool = true


static func create(
	map_id: String,
	target_entry_id: String = "",
	target_placement: Dictionary = {},
	target_mode_override: StringName = &"",
	fade_sec: float = 0.0
) -> MapExitRequest:
	var req := MapExitRequest.new()
	req.target_map_id = map_id.strip_edges()
	req.entry_id = target_entry_id.strip_edges()
	req.mode_override = target_mode_override
	req.fade_duration_sec = fade_sec
	var san := LocationRecord.sanitize_json_value(target_placement, 0)
	if bool(san.get("ok", false)) and san["value"] is Dictionary:
		req.placement = san["value"]
		req._placement_valid = true
	else:
		req.placement = {}
		req._placement_valid = false
	return req


func is_valid() -> bool:
	if not _placement_valid:
		return false
	if target_map_id.is_empty() or target_map_id.strip_edges() != target_map_id:
		return false
	if entry_id.strip_edges() != entry_id:
		return false
	if String(mode_override).strip_edges() != String(mode_override):
		return false
	if is_nan(fade_duration_sec) or is_inf(fade_duration_sec) or fade_duration_sec < 0.0:
		return false
	var san := LocationRecord.sanitize_json_value(placement, 0)
	return bool(san.get("ok", false)) and san["value"] is Dictionary


func clone() -> MapExitRequest:
	var copy := MapExitRequest.new()
	copy.target_map_id = target_map_id
	copy.entry_id = entry_id
	copy.mode_override = mode_override
	copy.fade_duration_sec = fade_duration_sec
	var san := LocationRecord.sanitize_json_value(placement, 0)
	if _placement_valid and bool(san.get("ok", false)) and san["value"] is Dictionary:
		copy.placement = san["value"]
		copy._placement_valid = true
	else:
		copy.placement = {}
		copy._placement_valid = false
	return copy
