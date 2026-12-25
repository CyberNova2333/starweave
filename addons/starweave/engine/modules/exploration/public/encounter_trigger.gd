# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name EncounterTrigger
extends RefCounted
## 探索层触发遭遇的中性纯数据载荷（与战斗模块零依赖）。
## 游戏主流程或上层协调器可据此结合 WorldState 组装具体战斗请求。

var encounter_id: String = ""
var battle_mode_id: StringName = &""
var metadata: Dictionary = {}

var _metadata_valid: bool = true


static func create(
	id: String,
	mode_id: StringName = &"",
	meta: Dictionary = {}
) -> EncounterTrigger:
	var trig := EncounterTrigger.new()
	trig.encounter_id = id.strip_edges()
	trig.battle_mode_id = mode_id
	var san := LocationRecord.sanitize_json_value(meta, 0)
	if bool(san.get("ok", false)) and san["value"] is Dictionary:
		trig.metadata = san["value"]
		trig._metadata_valid = true
	else:
		trig.metadata = {}
		trig._metadata_valid = false
	return trig


func is_valid() -> bool:
	if not _metadata_valid:
		return false
	if encounter_id.is_empty() or encounter_id.strip_edges() != encounter_id:
		return false
	if String(battle_mode_id).strip_edges() != String(battle_mode_id):
		return false
	var san := LocationRecord.sanitize_json_value(metadata, 0)
	return bool(san.get("ok", false)) and san["value"] is Dictionary


func clone() -> EncounterTrigger:
	var copy := EncounterTrigger.new()
	copy.encounter_id = encounter_id
	copy.battle_mode_id = battle_mode_id
	var san := LocationRecord.sanitize_json_value(metadata, 0)
	if _metadata_valid and bool(san.get("ok", false)) and san["value"] is Dictionary:
		copy.metadata = san["value"]
		copy._metadata_valid = true
	else:
		copy.metadata = {}
		copy._metadata_valid = false
	return copy
