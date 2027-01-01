# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name PackProjectResource
extends Resource
## 最小玩家内容包工程资源（Step 5D 第一批）。
## 在 Godot Inspector 中组织一个玩家数据包或资源包的清单元信息、待导出房间场景列表及静态表现资源映射，
## 交由无头 PackExporter 统一校验并导出为纯声明式目录包或 .zip 归档。

@export_group("Manifest")
@export var pack_id: String = ""
@export_enum("datapack", "resourcepack") var kind: String = "datapack"
@export var version: String = "1.0.0"
@export var display_name: String = ""
@export var description: String = ""
@export var engine_compat_min: String = "0.1.0"
@export var engine_compat_max: String = ""
## 依赖列表，每项形如 { "id": "other_pack", "min_version": "1.0.0" } 或带上限 { "id": "other_pack", "min_version": "1.0.0", "max_version": "2.0.0" }。
## 在 Inspector 中将可选的 min_version / max_version 留空（""）时，导出器会自动省略对应可选键以符合 L1 PackLoader 契约。
@export var dependencies: Array[Dictionary] = []
## 精确覆写声明列表（datapack 形如 "rooms/base:village"，resourcepack 形如 "base:tileset/village"）。
@export var declared_overrides: PackedStringArray = PackedStringArray()
@export var compatible_from_versions: PackedStringArray = PackedStringArray()

@export_group("Rooms (Datapack)")
## 待导出房间列表，每项字典支持：
## - id (String, 必填): 如 "pack_a:crystal_hall" 或开放覆写目标 "base:village"
## - scene_path (String, 必填): 原生 Godot .tscn 路径（或运行期测试也可直接传 PackedScene 到 scene 字段）
## - display_name (String, 可选)
## - exploration_mode_id (String, 可选，"" 表示默认探索模式)
## - bgm_resource_id (String, 可选)
## - portal_anchor_id (String, 可选，作者开放的独占门锚点 ID)
## - portal_target_entry_id (String, 可选，默认 "default")
## - portal_label (String, 可选)
## - tile_layer_atlases (Dictionary, 可选，图层名 -> atlas_resource_id)
@export var room_entries: Array[Dictionary] = []

@export_group("Content (Datapack - Batch 2)")
## 可选 Step 5B 强类型内容束（物品、对话、任务、遭遇与受限角色覆写）；
## 导出器会单向编译为纯 JSON 写入 data/<category>/*.json（不导出 .tres/.gd，且禁止在玩家 content_bundle 中填写 maps）。
@export var content_bundle: ContentBundleResource = null

@export_group("Static Assets (Resourcepack)")
## 资源包静态资产映射：resource_id (String) -> 源文件路径（res:// 或绝对路径，导出时自动打包至 assets/ 并生成 resources.json）。
@export var resource_files: Dictionary = {}


func add_room_entry(
	room_id: String,
	scene_path: String,
	room_display_name: String = "",
	exploration_mode_id: String = "",
	portal_anchor_id: String = "",
	portal_target_entry_id: String = "default",
	portal_label: String = "",
	tile_layer_atlases: Dictionary = {}
) -> void:
	room_entries.append({
		"id": room_id,
		"scene_path": scene_path,
		"display_name": room_display_name,
		"exploration_mode_id": exploration_mode_id,
		"portal_anchor_id": portal_anchor_id,
		"portal_target_entry_id": portal_target_entry_id,
		"portal_label": portal_label,
		"tile_layer_atlases": tile_layer_atlases.duplicate(true),
	})


func add_resource_file(resource_id: String, source_path: String) -> void:
	resource_files[resource_id] = source_path


## 便捷添加一条包依赖声明；留空的 min_version / max_version 将在导出时自动省略。
func add_dependency(dep_id: String, min_version: String = "", max_version: String = "") -> void:
	var dep: Dictionary = {"id": dep_id}
	if not min_version.strip_edges().is_empty():
		dep["min_version"] = min_version.strip_edges()
	if not max_version.strip_edges().is_empty():
		dep["max_version"] = max_version.strip_edges()
	dependencies.append(dep)
