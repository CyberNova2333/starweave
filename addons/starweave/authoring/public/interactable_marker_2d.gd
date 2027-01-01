# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name InteractableMarker2D
extends Marker2D
## L4 可选第一方 2D 交互标记组件。
## 基于 Godot 原生 Marker2D 实现 L3 ExplorationMode 约定的 get_interactable_id() / get_interactable_payload() 契约，
## 直接接入现有交互探测机制；交互后的对话、任务或剧情逻辑仍由游戏主场景脚本自行决定。

## 稳定交互标识（留空或含前后空白时探测阶段自动忽略，避免误用默认节点名）。
@export var interactable_id: String = ""
@export var display_name: String = ""

@export_group("Interaction Hints")
## 可选对话 ID 提示（非空时写入 payload["dialogue_id"] 与 payload["dialogue_cue"]，供游戏脚本直接消费）。
@export var dialogue_id: String = ""
@export var dialogue_cue: String = "start"
## 可选任务事件提示（非空时写入 payload["quest_event_id"]）。
@export var quest_event_id: String = ""
## 可选附加纯 JSON 数据字典（不得包含非 JSON 对象引用）。
@export var extra_payload: Dictionary = {}


func _enter_tree() -> void:
	if not is_in_group(ExplorationMode.INTERACTABLE_GROUP):
		add_to_group(ExplorationMode.INTERACTABLE_GROUP)


## 供 L3 ExplorationMode 读取交互对象 ID。
func get_interactable_id() -> String:
	var clean := interactable_id.strip_edges()
	if clean.is_empty() or clean != interactable_id:
		return ""
	return clean


## 供 L3 ExplorationMode 读取纯 JSON 交互载荷（显式导出字段优先于 extra_payload 同名键）。
func get_interactable_payload() -> Dictionary:
	var san := LocationRecord.sanitize_json_value(extra_payload, 0)
	if not bool(san.get("ok", false)) or not (san["value"] is Dictionary):
		# 原样返回深层非法字典以交由 L3 ExplorationMode._extract_interactable_info() 严格拒收，不静默丢弃错误数据
		return extra_payload.duplicate()
	var out := (san["value"] as Dictionary).duplicate(true)
	if not display_name.is_empty():
		out["display_name"] = display_name
	var clean_dlg := dialogue_id.strip_edges()
	if not clean_dlg.is_empty():
		out["dialogue_id"] = clean_dlg
		var clean_cue := dialogue_cue.strip_edges()
		out["dialogue_cue"] = clean_cue if not clean_cue.is_empty() else "start"
	var clean_ev := quest_event_id.strip_edges()
	if not clean_ev.is_empty():
		out["quest_event_id"] = clean_ev
	return out
