# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name RoomSettings
extends Node2D
## L4 可选第一方房间根节点组件。
## 专注房间场景自身的表现与节点配置：直接实现 L3 ExplorationRunner 约定的四个房间钩子方法，
## 零代码在 Inspector 中配置房间相机边界、BGM 与主角节点路径。
## 地图身份（map_id）与默认探索模式归属 MapEntryResource 或手工 register_map() 唯一配置。

@export_group("Camera")
@export var use_camera_bounds: bool = false
@export var camera_bounds: Rect2i = Rect2i()

@export_group("Audio")
@export var bgm_id: StringName = &""
@export var bgm_stream: AudioStream = null

@export_group("Actor")
## 留空时默认回退查找直接子节点 "Player"；设置后须指向本房间子节点树内的存活节点。
@export var actor_path: NodePath = NodePath()


## 供 L3 ExplorationRunner 查询房间相机边界；未启用或矩形尺寸非法时返回空 Rect2i()。
func get_room_camera_bounds() -> Rect2i:
	if use_camera_bounds and camera_bounds.size.x > 0 and camera_bounds.size.y > 0:
		return camera_bounds
	return Rect2i()


## 供 L3 ExplorationRunner 查询房间 BGM 曲目 ID；仅当 bgm_stream 与合法 bgm_id 同时就绪时返回非空。
func get_room_bgm_id() -> StringName:
	if bgm_stream == null:
		return &""
	var raw := String(bgm_id)
	var clean := raw.strip_edges()
	if clean.is_empty() or clean != raw:
		return &""
	return bgm_id


## 供 L3 ExplorationRunner 查询房间 BGM 音频流。
func get_room_bgm() -> AudioStream:
	if String(get_room_bgm_id()).is_empty():
		return null
	return bgm_stream


## 供 L3 ExplorationRunner 解析当前房间的主角节点（严格限制于本房间子节点树内，拒绝根节点自身与跨树逃逸）。
func get_exploration_actor() -> Node:
	if not actor_path.is_empty():
		var custom := get_node_or_null(actor_path)
		if custom != null and is_instance_valid(custom) and not custom.is_queued_for_deletion():
			if is_ancestor_of(custom):
				return custom
		return null
	var direct := get_node_or_null("Player")
	if direct != null and is_instance_valid(direct) and not direct.is_queued_for_deletion():
		return direct
	return null
