# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
@tool
extends RefCounted
## 编辑器内即时轻量检查（ADR-0017）：
## - 仅遍历当前已打开房间的节点树并读取原生/导出属性，绝不调用非 @tool 实例方法，绝不逐格遍历大型 TileMapLayer；
## - 与 PackExporter 交集规则保持严格一致（不产生矛盾），并提供人类可读的中文修复建议映射。

const _EPS := 0.001

const _WHITELIST_SCRIPTS := {
	"res://addons/starweave/authoring/public/room_settings.gd": true,
	"res://addons/starweave/authoring/public/map_portal_2d.gd": true,
	"res://addons/starweave/authoring/public/interactable_marker_2d.gd": true,
	"res://addons/starweave/authoring/public/encounter_zone_2d.gd": true,
}

const _RESERVED_EVENT_PREFIXES := [
	"dialogue_ended:",
	"encounter_victory:",
	"encounter_spared:",
	"encounter_resolved:",
]

const _ALLOWED_NODE_CLASSES := {
	"Node2D": true,
	"TileMapLayer": true,
	"StaticBody2D": true,
	"Area2D": true,
	"CollisionShape2D": true,
	"Marker2D": true,
	"ColorRect": true,
	"Sprite2D": true,
}


## 对当前已打开的房间节点树与可选包工程元信息执行毫秒级轻扫，返回诊断字典数组。
static func scan_live_room(
	edited_root: Node,
	scene_path: String = "",
	room_id: String = "",
	pack_id: String = "",
	known_room_ids: Dictionary = {}
) -> Array[Dictionary]:
	var diags: Array[Dictionary] = []
	if edited_root == null or not is_instance_valid(edited_root):
		return diags

	if edited_root.get_class() != "Node2D":
		diags.append(_make_diag("error", "INVALID_ROOM_ROOT", "玩家房间根节点必须为普通 Node2D（或 RoomSettings），当前为 %s。" % edited_root.get_class(), ".", "", room_id, scene_path))
		return diags

	var root2d := edited_root as Node2D
	_check_script_and_material(root2d, ".", room_id, scene_path, diags)
	_check_transform(root2d, ".", true, room_id, scene_path, diags)

	var ctx := {
		"entry_count": 0,
		"seen_entries": {},
		"seen_interactables": {},
		"tile_layer_count": 0,
		"room_id": room_id,
		"scene_path": scene_path,
		"pack_id": pack_id,
		"known_room_ids": known_room_ids,
		"diags": diags,
	}

	for child in root2d.get_children():
		if child is Node:
			_visit_node(child as Node, Vector2.ZERO, String(child.name), false, ctx)

	if int(ctx["entry_count"]) == 0:
		diags.append(_make_diag("error", "MISSING_ROOM_ENTRIES", "房间缺少出生点，请在 Entries/ 容器下放置至少一个 Marker2D（推荐命名为 default）。", ".", "entries", room_id, scene_path))
	if int(ctx["tile_layer_count"]) > 6:
		diags.append(_make_diag("error", "TILE_LAYER_LIMIT_EXCEEDED", "瓦片图层数量超过默认上限（最多 6 层）。", ".", "tile_layers", room_id, scene_path))

	return diags


## 为常见诊断错误码提供简洁的中文修复建议（未命中时直接返回原诊断 message）。
static func get_fix_hint(code: String) -> String:
	match code:
		"INVALID_ROOM_ROOT":
			return "请将根节点更换为 RoomSettings 或普通 Node2D。"
		"UNSUPPORTED_NODE_LOCATION":
			return "出生点 Marker2D 请放进 Entries/ 容器下；交互对象请改用 InteractableMarker2D。"
		"MISSING_ROOM_ENTRIES":
			return "点击工作台「+出生点」即可自动创建 Entries/default。"
		"UNSUPPORTED_SCRIPT":
			return "玩家房间仅允许白名单组件脚本，请移除自定义 .gd 脚本。"
		"UNSUPPORTED_MATERIAL":
			return "玩家房间不支持自定义 Shader/Material，请清空材质属性。"
		"UNSUPPORTED_TRANSFORM", "UNSUPPORTED_TILE_LAYER_OFFSET":
			return "请将节点旋转归 0、缩放设为 (1, 1)（根节点与瓦片层位置亦须为 (0, 0)）。"
		"MISSING_COLLISION_SHAPE", "UNSUPPORTED_COLLISION_SHAPE":
			return "请为出口、遭遇区或墙体添加单个 RectangleShape2D 碰撞形状。"
		"CONFLICTING_INTERACTABLE_BEHAVIORS":
			return "同一交互点不能同时填写拾取、对话和遭遇，请拆分为不同节点。"
		"RESERVED_QUEST_EVENT":
			return "请勿填写 dialogue_ended:/encounter_* 等标准事件前缀，改用 <你的包ID>:<事件名>。"
		"INVALID_PORTAL_TARGET_ENTRY":
			return "请核对目标房间 Entries/ 下是否存在对应名称的出生点 Marker2D。"
		"CLOSED_PORTAL_ANCHOR":
			return "请从能力快照已开放的门锚点下拉列表中选择，或留空改为普通门连通。"
		"RUNTIME_ONLY_REF":
			return "该目标属于外部游戏或依赖包，离线阶段无法终裁，将在目标游戏启动时核验。"
		_:
			return ""


static func _visit_node(node: Node, parent_offset: Vector2, npath: String, under_entries: bool, ctx: Dictionary) -> void:
	var diags: Array[Dictionary] = ctx["diags"]
	var rid := String(ctx["room_id"])
	var spath := String(ctx["scene_path"])
	var cls := node.get_class()
	var sc_path := _get_script_path(node)

	# 跳过预览主角（名为 Player 的 CharacterBody2D，仍核验脚本与材质，与 PackExporter 一致）
	if cls == "CharacterBody2D" and String(node.name) == "Player":
		_check_script_and_material(node, npath, rid, spath, diags)
		return

	_check_script_and_material(node, npath, rid, spath, diags)

	if not _ALLOWED_NODE_CLASSES.has(cls):
		diags.append(_make_diag("error", "UNSUPPORTED_NODE_TYPE", "玩家房间不支持节点类型 %s（%s）。" % [cls, npath], npath, "", rid, spath))
		return

	if sc_path == "res://addons/starweave/authoring/public/interactable_marker_2d.gd":
		_check_interactable(node, npath, ctx)
		return
	if sc_path == "res://addons/starweave/authoring/public/map_portal_2d.gd":
		_check_portal(node, npath, ctx)
		return
	if sc_path == "res://addons/starweave/authoring/public/encounter_zone_2d.gd":
		_check_encounter_zone(node, npath, ctx)
		return

	match cls:
		"Node2D":
			var next_offset := parent_offset
			if node is Node2D:
				var n2d := node as Node2D
				_check_transform(n2d, npath, false, rid, spath, diags)
				next_offset = parent_offset + n2d.position
			var next_entries := under_entries or String(node.name) == "Entries"
			for ch in node.get_children():
				if ch is Node:
					_visit_node(ch as Node, next_offset, "%s/%s" % [npath, String((ch as Node).name)], next_entries, ctx)
		"Marker2D":
			if not under_entries:
				diags.append(_make_diag("error", "UNSUPPORTED_NODE_LOCATION", "普通 Marker2D 仅允许放置在 Entries 容器下作为出生点；交互点请使用 InteractableMarker2D。", npath, "", rid, spath))
				return
			var eid := String(node.name).strip_edges()
			var seen_entries: Dictionary = ctx["seen_entries"]
			if seen_entries.has(eid):
				diags.append(_make_diag("error", "DUPLICATE_ENTRY_ID", "存在重复的出生点名称：%s" % eid, npath, "name", rid, spath))
			else:
				seen_entries[eid] = true
				ctx["entry_count"] = int(ctx["entry_count"]) + 1
		"TileMapLayer":
			var tl_enabled := true
			var en_raw: Variant = node.get("enabled")
			if en_raw is bool:
				tl_enabled = bool(en_raw)
			if node is Node2D:
				var tl2d := node as Node2D
				_check_transform(tl2d, npath, false, rid, spath, diags)
				if tl_enabled:
					ctx["tile_layer_count"] = int(ctx["tile_layer_count"]) + 1
					var eff_pos := parent_offset + tl2d.position
					if absf(eff_pos.x) > _EPS or absf(eff_pos.y) > _EPS:
						diags.append(_make_diag("error", "UNSUPPORTED_TILE_LAYER_OFFSET", "瓦片图层 %s 有效偏移必须为 (0, 0)。" % npath, npath, "position", rid, spath))
			elif tl_enabled:
				ctx["tile_layer_count"] = int(ctx["tile_layer_count"]) + 1
		"StaticBody2D":
			if node is Node2D:
				_check_transform(node as Node2D, npath, false, rid, spath, diags)
			_check_rect_shapes(node, npath, rid, spath, diags, true)
		"Area2D":
			diags.append(_make_diag("error", "UNSUPPORTED_NODE_TYPE", "普通 Area2D 不可直接导出；地图出口请使用 MapPortal2D，遭遇区域请使用 EncounterZone2D。", npath, "", rid, spath))
		"ColorRect", "Sprite2D":
			pass
		_:
			diags.append(_make_diag("error", "UNSUPPORTED_NODE_TYPE", "节点 %s（%s）未处于支持的父级容器下。" % [npath, cls], npath, "", rid, spath))


static func _check_interactable(node: Node, npath: String, ctx: Dictionary) -> void:
	var diags: Array[Dictionary] = ctx["diags"]
	var rid := String(ctx["room_id"])
	var spath := String(ctx["scene_path"])
	if node is Node2D:
		_check_transform(node as Node2D, npath, false, rid, spath, diags)

	var iid_raw: Variant = node.get("interactable_id")
	var iid := String(iid_raw).strip_edges() if iid_raw != null else ""
	if iid.is_empty():
		diags.append(_make_diag("error", "INVALID_INTERACTABLE_ID", "交互点 %s 缺少非空 interactable_id。" % npath, npath, "interactable_id", rid, spath))
	else:
		var seen: Dictionary = ctx["seen_interactables"]
		if seen.has(iid):
			diags.append(_make_diag("error", "DUPLICATE_INTERACTABLE_ID", "同一房间存在重复 interactable_id：%s" % iid, npath, "interactable_id", rid, spath))
		else:
			seen[iid] = true

	var dlg_id := String(node.get("dialogue_id")).strip_edges() if node.get("dialogue_id") != null else ""
	var qev_id := String(node.get("quest_event_id")).strip_edges() if node.get("quest_event_id") != null else ""
	var extra_raw: Variant = node.get("extra_payload")
	var extra: Dictionary = extra_raw as Dictionary if extra_raw is Dictionary else {}
	var pickup_item := String(extra.get("pickup_item_id", "")).strip_edges()
	var enc_id := String(extra.get("encounter_id", "")).strip_edges()

	var primary_count := (1 if not pickup_item.is_empty() else 0) + (1 if not dlg_id.is_empty() else 0) + (1 if not enc_id.is_empty() else 0)
	if primary_count > 1:
		diags.append(_make_diag("error", "CONFLICTING_INTERACTABLE_BEHAVIORS", "交互点 %s 同时配置了拾取、对话、遭遇中的多项主行为。" % npath, npath, "extra_payload", rid, spath))

	if not qev_id.is_empty():
		for pfx in _RESERVED_EVENT_PREFIXES:
			if qev_id.begins_with(pfx):
				diags.append(_make_diag("error", "RESERVED_QUEST_EVENT", "交互点 %s 的 quest_event_id 不得使用保留标准事件前缀：%s" % [npath, qev_id], npath, "quest_event_id", rid, spath))
				break


static func _check_portal(node: Node, npath: String, ctx: Dictionary) -> void:
	var diags: Array[Dictionary] = ctx["diags"]
	var rid := String(ctx["room_id"])
	var spath := String(ctx["scene_path"])
	if node is Node2D:
		_check_transform(node as Node2D, npath, false, rid, spath, diags)
	_check_rect_shapes(node, npath, rid, spath, diags, false)

	var tmap := String(node.get("target_map_id")).strip_edges() if node.get("target_map_id") != null else ""
	if tmap.is_empty():
		diags.append(_make_diag("error", "INVALID_PORTAL_TARGET_MAP", "出口 %s 缺少 target_map_id。" % npath, npath, "target_map_id", rid, spath))
		return
	var known_rooms: Dictionary = ctx["known_room_ids"]
	var pid := String(ctx["pack_id"])
	if not known_rooms.is_empty() and not known_rooms.has(tmap):
		if pid.is_empty() or not tmap.begins_with(pid + ":"):
			diags.append(_make_diag("info", "RUNTIME_ONLY_REF", "出口 %s 指向外部地图 '%s'，离线阶段不阻止编辑，将在目标游戏启动时权威核验。" % [npath, tmap], npath, "target_map_id", rid, spath))


static func _check_encounter_zone(node: Node, npath: String, ctx: Dictionary) -> void:
	var diags: Array[Dictionary] = ctx["diags"]
	var rid := String(ctx["room_id"])
	var spath := String(ctx["scene_path"])
	if node is Node2D:
		_check_transform(node as Node2D, npath, false, rid, spath, diags)
	_check_rect_shapes(node, npath, rid, spath, diags, false)

	var enc_id := String(node.get("encounter_id")).strip_edges() if node.get("encounter_id") != null else ""
	if enc_id.is_empty():
		diags.append(_make_diag("error", "INVALID_ENCOUNTER_ID", "遭遇区域 %s 缺少 encounter_id。" % npath, npath, "encounter_id", rid, spath))


static func _check_rect_shapes(
	node: Node,
	npath: String,
	rid: String,
	spath: String,
	diags: Array[Dictionary],
	allow_multiple: bool
) -> void:
	var shape_count := 0
	for ch in node.get_children():
		if ch is CollisionShape2D:
			var cs := ch as CollisionShape2D
			if cs.shape == null or not (cs.shape is RectangleShape2D):
				diags.append(_make_diag("error", "UNSUPPORTED_COLLISION_SHAPE", "节点 %s 的碰撞形状必须为 RectangleShape2D。" % npath, "%s/%s" % [npath, String(cs.name)], "shape", rid, spath))
			else:
				shape_count += 1
				if not allow_multiple and shape_count > 1:
					diags.append(_make_diag("error", "UNSUPPORTED_COLLISION_SHAPE", "节点 %s 仅允许包含一个 RectangleShape2D 形状。" % npath, "%s/%s" % [npath, String(cs.name)], "shape", rid, spath))
	if shape_count == 0:
		diags.append(_make_diag("error", "MISSING_COLLISION_SHAPE", "节点 %s 缺少 CollisionShape2D（RectangleShape2D）。" % npath, npath, "", rid, spath))


static func _check_script_and_material(node: Node, npath: String, rid: String, spath: String, diags: Array[Dictionary]) -> void:
	var scr: Variant = node.get_script()
	if scr != null and scr is Script:
		var sc_path := String((scr as Script).resource_path)
		if not _WHITELIST_SCRIPTS.has(sc_path):
			var label := sc_path if not sc_path.is_empty() else "<内置脚本>"
			diags.append(_make_diag("error", "UNSUPPORTED_SCRIPT", "玩家房间禁止附加自定义脚本：%s（节点 %s）。" % [label, npath], npath, "script", rid, spath))
	if node is CanvasItem and (node as CanvasItem).material != null:
		diags.append(_make_diag("error", "UNSUPPORTED_MATERIAL", "玩家房间不支持自定义材质/Shader（节点 %s）。" % npath, npath, "material", rid, spath))


static func _check_transform(node: Node2D, npath: String, disallow_pos: bool, rid: String, spath: String, diags: Array[Dictionary]) -> void:
	if disallow_pos and (absf(node.position.x) > _EPS or absf(node.position.y) > _EPS):
		var code := "UNSUPPORTED_TILE_LAYER_OFFSET" if node is TileMapLayer else "UNSUPPORTED_TRANSFORM"
		diags.append(_make_diag("error", code, "节点 %s 位置必须保持为 (0, 0)。" % npath, npath, "position", rid, spath))
	if absf(node.rotation) > _EPS or absf(node.scale.x - 1.0) > _EPS or absf(node.scale.y - 1.0) > _EPS:
		diags.append(_make_diag("error", "UNSUPPORTED_TRANSFORM", "节点 %s 旋转必须为 0 且缩放必须为 (1, 1)。" % npath, npath, "transform", rid, spath))


static func _get_script_path(node: Node) -> String:
	var sc: Variant = node.get_script()
	if sc is Script:
		return (sc as Script).resource_path
	return ""


static func _make_diag(
	severity: String,
	code: String,
	message: String,
	node_path: String,
	field: String,
	room_id: String,
	scene_path: String
) -> Dictionary:
	var d := {
		"severity": severity,
		"code": code,
		"message": message,
		"node_path": node_path,
		"field": field,
	}
	if not room_id.is_empty():
		d["room_id"] = room_id
	if not scene_path.is_empty():
		d["scene_path"] = scene_path
	return d
