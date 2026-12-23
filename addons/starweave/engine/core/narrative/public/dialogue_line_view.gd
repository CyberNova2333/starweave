# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name DialogueLineView
extends RefCounted
## L1 纯数据对话行视图 DTO（零场景树依赖，供 L1 默认声明式驱动、L2 对话服务与 L3 第三方适配器单向复用）。

const MAX_METADATA_DEPTH := 16
const MAX_METADATA_NODES := 256

var line_id: String = ""
var speaker: String = ""
var text: String = ""
var choices: Array[Dictionary] = [] # 每项：{ "index": int, "text": String, "next_id": String, "enabled": bool }
var next_id: String = ""
var tags: PackedStringArray = PackedStringArray()
var metadata: Dictionary = {}


func has_choices() -> bool:
	return not choices.is_empty()


func clone() -> DialogueLineView:
	var copy := DialogueLineView.new()
	copy.line_id = line_id
	copy.speaker = speaker
	copy.text = text
	for ch in choices:
		var budget_ch := [MAX_METADATA_NODES]
		var cloned_ch: Variant = _clone_bounded(ch, 0, budget_ch)
		if cloned_ch is Dictionary:
			copy.choices.append(cloned_ch as Dictionary)
	copy.next_id = next_id
	copy.tags = tags.duplicate()
	var budget := [MAX_METADATA_NODES]
	var cloned_meta: Variant = _clone_bounded(metadata, 0, budget)
	copy.metadata = (cloned_meta as Dictionary) if cloned_meta is Dictionary else {}
	return copy


static func _clone_bounded(value: Variant, depth: int, budget: Array) -> Variant:
	if depth > MAX_METADATA_DEPTH or int(budget[0]) <= 0:
		return null
	budget[0] = int(budget[0]) - 1
	if value is Dictionary:
		var out_dict := {}
		for k in (value as Dictionary):
			if int(budget[0]) <= 0:
				break
			out_dict[k] = _clone_bounded((value as Dictionary)[k], depth + 1, budget)
		return out_dict
	if value is Array:
		var out_arr := []
		for item in (value as Array):
			if int(budget[0]) <= 0:
				break
			out_arr.append(_clone_bounded(item, depth + 1, budget))
		return out_arr
	return value
