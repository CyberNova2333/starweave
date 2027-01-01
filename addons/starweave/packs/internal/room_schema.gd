# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends RefCounted
## 受限玩家房间纯 JSON Schema v1 常量、配额与 Fail-Closed 校验工具（供导出器与房间重建器共用）。
## 默认配额依据 Godot 4.8 正式套件实测确定（128x128 五层俯视 22,136 格 / JSON 180.5 KiB / ZIP 54.1 KiB；
## 256x32 四层横版 11,009 格 / JSON 90.2 KiB / ZIP 26.2 KiB；65,536 格满配额 JSON 530.6 KiB，占 L1 4 MiB 单文件上限 13.0%）。

const SCHEMA_VERSION := 1
const MIN_TILE_SIZE := 8
const MAX_TILE_SIZE := 64
const DEFAULT_TILE_SIZE := 16

const MAX_TILE_LAYERS := 6
const MAX_TOTAL_TILES := 65536
const MIN_TILE_COORD := -512
const MAX_TILE_COORD := 512
const MAX_PALETTE_ENTRIES := 1024
const MAX_ATLAS_PX := 4096

const MAX_SOLIDS := 512
const MAX_ENTRIES := 64
const MAX_PORTALS := 64
const MAX_ENCOUNTER_ZONES := 64
const MAX_INTERACTABLES := 128
const MAX_VISUAL_PROPS := 512
const MAX_WORLD_COORD := 65536.0
const MAX_DIM_SIZE := 32768.0

const RESERVED_STANDARD_EVENT_PREFIXES: PackedStringArray = [
	"dialogue_ended:",
	"encounter_victory:",
	"encounter_spared:",
	"encounter_resolved:",
]

const RUNTIME_DEFAULT_KEYS := {
	"exploration_mode": true,
	"battle_mode": true,
	"damage_formula": true,
	"settlement_policy": true,
}

const ALLOWED_ROOM_KEYS := {
	"schema_version": true,
	"id": true,
	"display_name": true,
	"exploration_mode_id": true,
	"tile_size": true,
	"camera_bounds": true,
	"bgm_resource_id": true,
	"portal_anchor": true,
	"tile_layers": true,
	"solids": true,
	"visual_props": true,
	"entries": true,
	"portals": true,
	"encounter_zones": true,
	"interactables": true,
}

const ALLOWED_LAYER_KEYS := {
	"name": true,
	"z_index": true,
	"solid": true,
	"visible": true,
	"atlas_resource_id": true,
	"fallback_color": true,
	"palette": true,
	"cells": true,
}

const ALLOWED_SOLID_KEYS := {
	"name": true,
	"x": true,
	"y": true,
	"w": true,
	"h": true,
}

const ALLOWED_ENTRY_KEYS := {
	"id": true,
	"x": true,
	"y": true,
}

const ALLOWED_PORTAL_KEYS := {
	"name": true,
	"x": true,
	"y": true,
	"w": true,
	"h": true,
	"target_map_id": true,
	"target_entry_id": true,
	"target_placement": true,
	"mode_override": true,
	"fade_duration_sec": true,
	"enabled": true,
	"condition": true,
	"locked_text": true,
}

const ALLOWED_ENCOUNTER_ZONE_KEYS := {
	"name": true,
	"x": true,
	"y": true,
	"w": true,
	"h": true,
	"encounter_id": true,
	"battle_mode_id": true,
	"trigger_policy": true,
	"enabled": true,
	"clear_flag": true,
	"condition": true,
	"metadata": true,
}

const ALLOWED_INTERACTABLE_KEYS := {
	"id": true,
	"display_name": true,
	"x": true,
	"y": true,
	"dialogue_id": true,
	"dialogue_cue": true,
	"quest_event_id": true,
	"extra_payload": true,
}

const ALLOWED_PROP_KEYS := {
	"name": true,
	"kind": true,
	"x": true,
	"y": true,
	"w": true,
	"h": true,
	"z_index": true,
	"color": true,
	"resource_id": true,
	"region": true,
}

const ALLOWED_ANCHOR_KEYS := {
	"anchor_id": true,
	"target_entry_id": true,
	"label": true,
}


static func make_diag(
	severity: String,
	code: String,
	message: String,
	node_path: String = "",
	field: String = ""
) -> Dictionary:
	return {
		"severity": severity,
		"code": code,
		"message": message,
		"node_path": node_path,
		"field": field,
	}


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


static func is_valid_simple_id(text: String) -> bool:
	if text.is_empty() or text.length() > 64 or text.strip_edges() != text:
		return false
	for idx in range(text.length()):
		var c := text.unicode_at(idx)
		var ok := (
			(c >= 97 and c <= 122)
			or (c >= 65 and c <= 90)
			or (c >= 48 and c <= 57)
			or c == 95
			or c == 45
		)
		if not ok:
			return false
	return true


static func is_valid_semver(text: String) -> bool:
	return not parse_semver(text).is_empty()


static func parse_semver(text: String) -> PackedInt32Array:
	var parts := text.split(".")
	if parts.size() != 3:
		return PackedInt32Array()
	var out := PackedInt32Array()
	for part in parts:
		if part.is_empty() or part.length() > 9 or (part.length() > 1 and part.begins_with("0")):
			return PackedInt32Array()
		for idx in range(part.length()):
			var c := part.unicode_at(idx)
			if c < 48 or c > 57:
				return PackedInt32Array()
		out.append(int(part))
	return out


static func compare_semver(a: String, b: String) -> int:
	var pa := parse_semver(a)
	var pb := parse_semver(b)
	if pa.size() != 3 or pb.size() != 3:
		return 0
	for i in range(3):
		if pa[i] < pb[i]:
			return -1
		if pa[i] > pb[i]:
			return 1
	return 0


static func is_valid_category_target(target: String) -> bool:
	var slash := target.find("/")
	if slash <= 0:
		return false
	var cat := target.substr(0, slash)
	var scoped := target.substr(slash + 1)
	return ContentRegistry.CATEGORIES.has(cat) and is_valid_scoped_id(scoped)


static func validate_placement_dict(raw: Variant, field: String, diags: Array[Dictionary], node_path: String = "") -> Dictionary:
	var san := LocationRecord.sanitize_json_value(raw, 0)
	if not bool(san.get("ok", false)) or not (san["value"] is Dictionary):
		diags.append(make_diag(
			"error",
			"INVALID_PORTAL_PLACEMENT",
			"出口 target_placement 必须为纯 JSON 字典（仅含字符串、有限数字、布尔或嵌套数组/字典，不支持节点/资源对象）。",
			node_path,
			field
		))
		return {"ok": false, "value": {}}
	var clean := san["value"] as Dictionary
	for coord_key in ["x", "y"]:
		if clean.has(coord_key):
			var c := as_finite_float(clean[coord_key])
			if not bool(c["ok"]) or absf(float(c["value"])) > MAX_WORLD_COORD:
				diags.append(make_diag(
					"error",
					"INVALID_PORTAL_PLACEMENT",
					"出口 target_placement.%s 必须为 ±%.0f 范围内的有限数字。" % [coord_key, MAX_WORLD_COORD],
					node_path,
					field + "." + coord_key
				))
				return {"ok": false, "value": {}}
	return {"ok": true, "value": clean}


static func as_exact_int(value: Variant) -> Dictionary:
	if value is int:
		return {"ok": true, "value": int(value)}
	if value is float:
		var f: float = value
		if is_nan(f) or is_inf(f) or floor(f) != f or absf(f) > 9007199254740991.0:
			return {"ok": false, "value": 0}
		return {"ok": true, "value": int(f)}
	return {"ok": false, "value": 0}


static func as_finite_float(value: Variant) -> Dictionary:
	if value is int:
		return {"ok": true, "value": float(value)}
	if value is float:
		var f: float = value
		if is_nan(f) or is_inf(f):
			return {"ok": false, "value": 0.0}
		return {"ok": true, "value": f}
	return {"ok": false, "value": 0.0}


static func validate_room_dict(room: Dictionary) -> Dictionary:
	var diags: Array[Dictionary] = []
	if not (room is Dictionary) or room.is_empty():
		diags.append(make_diag("error", "INVALID_ROOM_OBJECT", "房间数据必须为非空 JSON 对象。"))
		return {"ok": false, "diagnostics": diags}

	for key in room:
		if not ALLOWED_ROOM_KEYS.has(String(key)):
			diags.append(make_diag("error", "UNKNOWN_ROOM_FIELD", "房间 JSON 包含未知字段：%s" % String(key), "", String(key)))

	var sv := as_exact_int(room.get("schema_version", null))
	if not bool(sv["ok"]) or int(sv["value"]) != SCHEMA_VERSION:
		diags.append(make_diag("error", "UNSUPPORTED_ROOM_SCHEMA", "房间 schema_version 必须为整数 %d。" % SCHEMA_VERSION, "", "schema_version"))

	var rid_raw: Variant = room.get("id", "")
	if not (rid_raw is String) or not is_valid_scoped_id(String(rid_raw)):
		diags.append(make_diag("error", "INVALID_ROOM_ID", "房间 id 必须为合法 namespace:local_id 格式。", "", "id"))

	if room.has("display_name") and not (room["display_name"] is String):
		diags.append(make_diag("error", "INVALID_DISPLAY_NAME", "房间 display_name 必须为字符串。", "", "display_name"))

	var mode_raw: Variant = room.get("exploration_mode_id", "")
	if not (mode_raw is String) or String(mode_raw).strip_edges() != String(mode_raw):
		diags.append(make_diag("error", "INVALID_EXPLORATION_MODE", "房间 exploration_mode_id 必须为无前后空白的字符串。", "", "exploration_mode_id"))

	var ts := as_exact_int(room.get("tile_size", DEFAULT_TILE_SIZE))
	var valid_tile_size := DEFAULT_TILE_SIZE
	if not bool(ts["ok"]) or int(ts["value"]) < MIN_TILE_SIZE or int(ts["value"]) > MAX_TILE_SIZE:
		diags.append(make_diag(
			"error",
			"INVALID_TILE_SIZE",
			"房间 tile_size 必须为 [%d, %d] 范围内的整数。" % [MIN_TILE_SIZE, MAX_TILE_SIZE],
			"",
			"tile_size"
		))
	else:
		valid_tile_size = int(ts["value"])

	if room.has("camera_bounds"):
		var cb_raw: Variant = room["camera_bounds"]
		if not (cb_raw is Array) or ((cb_raw as Array).size() != 0 and (cb_raw as Array).size() != 4):
			diags.append(make_diag("error", "INVALID_CAMERA_BOUNDS", "camera_bounds 必须为空数组或 [x, y, w, h] 四元整数数组。", "", "camera_bounds"))
		elif (cb_raw as Array).size() == 4:
			var cb_arr := cb_raw as Array
			var vals: Array[int] = []
			var cb_ok := true
			for item in cb_arr:
				var vi := as_exact_int(item)
				if not bool(vi["ok"]):
					cb_ok = false
					break
				vals.append(int(vi["value"]))
			var max_c := int(MAX_WORLD_COORD)
			var max_d := int(MAX_DIM_SIZE)
			if (
				not cb_ok
				or abs(vals[0]) > max_c
				or abs(vals[1]) > max_c
				or vals[2] <= 0
				or vals[2] > max_d
				or vals[3] <= 0
				or vals[3] > max_d
			):
				diags.append(make_diag("error", "INVALID_CAMERA_BOUNDS", "camera_bounds 超出安全坐标范围或宽高非正。", "", "camera_bounds"))

	if room.has("bgm_resource_id"):
		var bgm_raw: Variant = room["bgm_resource_id"]
		if not (bgm_raw is String) or (not String(bgm_raw).is_empty() and not is_valid_scoped_id(String(bgm_raw))):
			diags.append(make_diag("error", "INVALID_BGM_RESOURCE_ID", "bgm_resource_id 须为空串或合法资源 ID。", "", "bgm_resource_id"))

	# 1. 出生点 entries（必须至少包含一个合法出生点）
	var entry_ids: Dictionary = {}
	var entries_raw: Variant = room.get("entries", [])
	if not (entries_raw is Array) or (entries_raw as Array).is_empty():
		diags.append(make_diag("error", "MISSING_ENTRIES", "房间必须至少定义一个出生点 entries。", "", "entries"))
	else:
		var entries_arr := entries_raw as Array
		if entries_arr.size() > MAX_ENTRIES:
			diags.append(make_diag("error", "ENTRY_LIMIT_EXCEEDED", "房间出生点数量超过上限（%d）。" % MAX_ENTRIES, "", "entries"))
		for i in range(mini(entries_arr.size(), MAX_ENTRIES)):
			_validate_entry(entries_arr[i], i, entry_ids, diags)

	# 2. 可选门锚点 portal_anchor
	if room.has("portal_anchor") and room["portal_anchor"] != null:
		_validate_portal_anchor(room["portal_anchor"], entry_ids, diags)

	# 3. 瓦片图层 tile_layers（<= 6 层，总非空瓦片 <= 65,536，单轴坐标 [-512, 512]）
	var layers_raw: Variant = room.get("tile_layers", [])
	if not (layers_raw is Array):
		diags.append(make_diag("error", "INVALID_TILE_LAYERS", "tile_layers 必须为数组。", "", "tile_layers"))
	else:
		var layers_arr := layers_raw as Array
		if layers_arr.size() > MAX_TILE_LAYERS:
			diags.append(make_diag("error", "TILE_LAYER_LIMIT_EXCEEDED", "瓦片图层数量超过上限（最多 %d 层）。" % MAX_TILE_LAYERS, "", "tile_layers"))
		var total_tiles := 0
		var layer_names: Dictionary = {}
		for i in range(mini(layers_arr.size(), MAX_TILE_LAYERS)):
			total_tiles += _validate_tile_layer(layers_arr[i], i, valid_tile_size, layer_names, diags)
		if total_tiles > MAX_TOTAL_TILES:
			diags.append(make_diag(
				"error",
				"TILE_TOTAL_LIMIT_EXCEEDED",
				"房间跨图层非空瓦片总数 %d 超过默认上限（%d）。" % [total_tiles, MAX_TOTAL_TILES],
				"",
				"tile_layers"
			))

	# 4. 矩形碰撞体 solids
	var solids_raw: Variant = room.get("solids", [])
	if not (solids_raw is Array):
		diags.append(make_diag("error", "INVALID_SOLIDS", "solids 必须为数组。", "", "solids"))
	else:
		var solids_arr := solids_raw as Array
		if solids_arr.size() > MAX_SOLIDS:
			diags.append(make_diag("error", "SOLID_LIMIT_EXCEEDED", "矩形碰撞体数量超过上限（%d）。" % MAX_SOLIDS, "", "solids"))
		for i in range(mini(solids_arr.size(), MAX_SOLIDS)):
			_validate_solid(solids_arr[i], i, diags)

	# 5. 装饰表现元素 visual_props
	var props_raw: Variant = room.get("visual_props", [])
	if not (props_raw is Array):
		diags.append(make_diag("error", "INVALID_VISUAL_PROPS", "visual_props 必须为数组。", "", "visual_props"))
	else:
		var props_arr := props_raw as Array
		if props_arr.size() > MAX_VISUAL_PROPS:
			diags.append(make_diag("error", "VISUAL_PROP_LIMIT_EXCEEDED", "视觉装饰元素数量超过上限（%d）。" % MAX_VISUAL_PROPS, "", "visual_props"))
		for i in range(mini(props_arr.size(), MAX_VISUAL_PROPS)):
			_validate_prop(props_arr[i], i, diags)

	# 6. 房间出口 portals
	var portals_raw: Variant = room.get("portals", [])
	if not (portals_raw is Array):
		diags.append(make_diag("error", "INVALID_PORTALS", "portals 必须为数组。", "", "portals"))
	else:
		var portals_arr := portals_raw as Array
		if portals_arr.size() > MAX_PORTALS:
			diags.append(make_diag("error", "PORTAL_LIMIT_EXCEEDED", "出口数量超过上限（%d）。" % MAX_PORTALS, "", "portals"))
		for i in range(mini(portals_arr.size(), MAX_PORTALS)):
			_validate_portal(portals_arr[i], i, diags)

	# 7. 遭遇区域 encounter_zones（批 2A 新增，可选以兼容批 1 房间 JSON）
	if room.has("encounter_zones"):
		var zones_raw: Variant = room["encounter_zones"]
		if not (zones_raw is Array):
			diags.append(make_diag("error", "INVALID_ENCOUNTER_ZONES", "encounter_zones 必须为数组。", "", "encounter_zones"))
		else:
			var zones_arr := zones_raw as Array
			if zones_arr.size() > MAX_ENCOUNTER_ZONES:
				diags.append(make_diag("error", "ENCOUNTER_ZONE_LIMIT_EXCEEDED", "遭遇区域数量超过上限（%d）。" % MAX_ENCOUNTER_ZONES, "", "encounter_zones"))
			for i in range(mini(zones_arr.size(), MAX_ENCOUNTER_ZONES)):
				_validate_encounter_zone(zones_arr[i], i, diags)

	# 8. 交互标记 interactables
	var inter_raw: Variant = room.get("interactables", [])
	if not (inter_raw is Array):
		diags.append(make_diag("error", "INVALID_INTERACTABLES", "interactables 必须为数组。", "", "interactables"))
	else:
		var inter_arr := inter_raw as Array
		if inter_arr.size() > MAX_INTERACTABLES:
			diags.append(make_diag("error", "INTERACTABLE_LIMIT_EXCEEDED", "交互标记数量超过上限（%d）。" % MAX_INTERACTABLES, "", "interactables"))
		var inter_seen: Dictionary = {}
		for i in range(mini(inter_arr.size(), MAX_INTERACTABLES)):
			_validate_interactable(inter_arr[i], i, inter_seen, diags)

	return {"ok": diags.is_empty(), "diagnostics": diags}


static func _validate_entry(raw: Variant, idx: int, seen: Dictionary, diags: Array[Dictionary]) -> void:
	var field := "entries[%d]" % idx
	if not (raw is Dictionary):
		diags.append(make_diag("error", "INVALID_ENTRY", "出生点元素必须为对象。", "", field))
		return
	var d := raw as Dictionary
	for k in d:
		if not ALLOWED_ENTRY_KEYS.has(String(k)):
			diags.append(make_diag("error", "UNKNOWN_ENTRY_FIELD", "出生点包含未知字段：%s" % String(k), "", field))
	var id_raw: Variant = d.get("id", "")
	if not (id_raw is String) or not is_valid_simple_id(String(id_raw)):
		diags.append(make_diag("error", "INVALID_ENTRY_ID", "出生点 id 非法。", "", field + ".id"))
	else:
		var eid := String(id_raw)
		if seen.has(eid):
			diags.append(make_diag("error", "DUPLICATE_ENTRY_ID", "存在重复出生点 id：%s" % eid, "", field + ".id"))
		seen[eid] = true
	_check_world_coord(d.get("x", null), field + ".x", diags)
	_check_world_coord(d.get("y", null), field + ".y", diags)


static func _validate_portal_anchor(raw: Variant, entry_ids: Dictionary, diags: Array[Dictionary]) -> void:
	if not (raw is Dictionary):
		diags.append(make_diag("error", "INVALID_PORTAL_ANCHOR", "portal_anchor 必须为对象。", "", "portal_anchor"))
		return
	var d := raw as Dictionary
	for k in d:
		if not ALLOWED_ANCHOR_KEYS.has(String(k)):
			diags.append(make_diag("error", "UNKNOWN_ANCHOR_FIELD", "portal_anchor 包含未知字段：%s" % String(k), "", "portal_anchor." + String(k)))
	var aid_raw: Variant = d.get("anchor_id", "")
	if not (aid_raw is String) or not is_valid_simple_id(String(aid_raw)):
		diags.append(make_diag("error", "INVALID_PORTAL_ANCHOR", "portal_anchor.anchor_id 格式非法。", "", "portal_anchor.anchor_id"))
	var target_entry_raw: Variant = d.get("target_entry_id", "default")
	if not (target_entry_raw is String) or not is_valid_simple_id(String(target_entry_raw)):
		diags.append(make_diag("error", "INVALID_PORTAL_TARGET_ENTRY", "portal_anchor.target_entry_id 格式非法。", "", "portal_anchor.target_entry_id"))
	elif not entry_ids.is_empty() and not entry_ids.has(String(target_entry_raw)):
		diags.append(make_diag(
			"error",
			"INVALID_PORTAL_TARGET_ENTRY",
			"门锚点目标出生点 '%s' 不存在于当前房间的 entries 中。" % String(target_entry_raw),
			"",
			"portal_anchor.target_entry_id"
		))
	if d.has("label") and not (d["label"] is String):
		diags.append(make_diag("error", "INVALID_PORTAL_ANCHOR", "portal_anchor.label 必须为字符串。", "", "portal_anchor.label"))


static func _validate_tile_layer(raw: Variant, idx: int, tile_size: int, names_seen: Dictionary, diags: Array[Dictionary]) -> int:
	var field := "tile_layers[%d]" % idx
	if not (raw is Dictionary):
		diags.append(make_diag("error", "INVALID_TILE_LAYER", "瓦片图层必须为对象。", "", field))
		return 0
	var d := raw as Dictionary
	for k in d:
		if not ALLOWED_LAYER_KEYS.has(String(k)):
			diags.append(make_diag("error", "UNKNOWN_LAYER_FIELD", "瓦片图层包含未知字段：%s" % String(k), "", field + "." + String(k)))

	var name_raw: Variant = d.get("name", "")
	if not (name_raw is String) or not is_valid_simple_id(String(name_raw)):
		diags.append(make_diag("error", "INVALID_LAYER_NAME", "瓦片图层名称非法。", "", field + ".name"))
	else:
		var lname := String(name_raw)
		if names_seen.has(lname):
			diags.append(make_diag("error", "DUPLICATE_LAYER_NAME", "瓦片图层重名：%s" % lname, "", field + ".name"))
		names_seen[lname] = true

	var zi := as_exact_int(d.get("z_index", 0))
	if not bool(zi["ok"]) or int(zi["value"]) < -4096 or int(zi["value"]) > 4096:
		diags.append(make_diag("error", "INVALID_LAYER_Z_INDEX", "瓦片图层 z_index 必须为 [-4096, 4096] 整数。", "", field + ".z_index"))
	if d.has("solid") and not (d["solid"] is bool):
		diags.append(make_diag("error", "INVALID_LAYER_FLAG", "solid 必须为布尔值。", "", field + ".solid"))
	if d.has("visible") and not (d["visible"] is bool):
		diags.append(make_diag("error", "INVALID_LAYER_FLAG", "visible 必须为布尔值。", "", field + ".visible"))

	var atlas_raw: Variant = d.get("atlas_resource_id", "")
	if not (atlas_raw is String) or (not String(atlas_raw).is_empty() and not is_valid_scoped_id(String(atlas_raw))):
		diags.append(make_diag("error", "INVALID_ATLAS_RESOURCE_ID", "atlas_resource_id 须为空串或合法资源 ID。", "", field + ".atlas_resource_id"))

	if d.has("fallback_color"):
		_check_rgba_array(d["fallback_color"], field + ".fallback_color", diags)

	var pal_raw: Variant = d.get("palette", [])
	var pal_size := 0
	if not (pal_raw is Array):
		diags.append(make_diag("error", "INVALID_TILE_PALETTE", "palette 必须为 [[ax, ay], ...] 数组。", "", field + ".palette"))
	else:
		var pal_arr := pal_raw as Array
		pal_size = pal_arr.size()
		if pal_size > MAX_PALETTE_ENTRIES:
			diags.append(make_diag("error", "PALETTE_LIMIT_EXCEEDED", "单层 palette 数量超过上限（%d）。" % MAX_PALETTE_ENTRIES, "", field + ".palette"))
		for pi in range(mini(pal_size, MAX_PALETTE_ENTRIES)):
			var pe: Variant = pal_arr[pi]
			if not (pe is Array) or (pe as Array).size() != 2:
				diags.append(make_diag("error", "INVALID_TILE_PALETTE", "palette[%d] 必须为 [ax, ay] 二元整数数组。" % pi, "", field + ".palette"))
				break
			var ax := as_exact_int((pe as Array)[0])
			var ay := as_exact_int((pe as Array)[1])
			var max_idx := (MAX_ATLAS_PX / maxi(1, tile_size)) - 1
			if not bool(ax["ok"]) or not bool(ay["ok"]) or int(ax["value"]) < 0 or int(ay["value"]) < 0 or int(ax["value"]) > max_idx or int(ay["value"]) > max_idx:
				diags.append(make_diag(
					"error",
					"INVALID_TILE_PALETTE",
					"palette[%d] 图集像素范围超出安全上限（最大 %d×%d px，当前 tile_size=%d 最多索引 %d）。" % [pi, MAX_ATLAS_PX, MAX_ATLAS_PX, tile_size, max_idx],
					"",
					field + ".palette"
				))
				break

	var cells_raw: Variant = d.get("cells", [])
	if not (cells_raw is Array):
		diags.append(make_diag("error", "INVALID_TILE_CELLS", "cells 必须为扁平整数数组 [x, y, palette_idx, ...]。", "", field + ".cells"))
		return 0
	var cells_arr := cells_raw as Array
	if cells_arr.size() % 3 != 0:
		diags.append(make_diag("error", "INVALID_TILE_CELLS", "cells 数组长度必须为 3 的倍数（每格 x, y, palette_idx）。", "", field + ".cells"))
		return 0
	var tile_count := cells_arr.size() / 3
	if tile_count > MAX_TOTAL_TILES:
		return tile_count
	var cell_seen: Dictionary = {}
	var i := 0
	while i + 2 < cells_arr.size():
		var cx := as_exact_int(cells_arr[i])
		var cy := as_exact_int(cells_arr[i + 1])
		var cp := as_exact_int(cells_arr[i + 2])
		if not bool(cx["ok"]) or not bool(cy["ok"]) or not bool(cp["ok"]):
			diags.append(make_diag("error", "INVALID_TILE_CELLS", "cells 包含非整数元素。", "", field + ".cells"))
			break
		var x_i := int(cx["value"])
		var y_i := int(cy["value"])
		var p_i := int(cp["value"])
		if x_i < MIN_TILE_COORD or x_i > MAX_TILE_COORD or y_i < MIN_TILE_COORD or y_i > MAX_TILE_COORD:
			diags.append(make_diag(
				"error",
				"TILE_COORD_OUT_OF_RANGE",
				"瓦片坐标 (%d, %d) 超出允许范围 [%d, %d]。" % [x_i, y_i, MIN_TILE_COORD, MAX_TILE_COORD],
				"",
				field + ".cells"
			))
			break
		if p_i < 0 or p_i >= pal_size:
			diags.append(make_diag("error", "INVALID_TILE_PALETTE_INDEX", "瓦片调色板索引 %d 越界（palette 大小 %d）。" % [p_i, pal_size], "", field + ".cells"))
			break
		var key := Vector2i(x_i, y_i)
		if cell_seen.has(key):
			diags.append(make_diag("error", "DUPLICATE_TILE_CELL", "同层存在重复瓦片坐标 (%d, %d)。" % [x_i, y_i], "", field + ".cells"))
			break
		cell_seen[key] = true
		i += 3
	return tile_count


static func _validate_solid(raw: Variant, idx: int, diags: Array[Dictionary]) -> void:
	var field := "solids[%d]" % idx
	if not (raw is Dictionary):
		diags.append(make_diag("error", "INVALID_SOLID", "矩形碰撞体必须为对象。", "", field))
		return
	var d := raw as Dictionary
	for k in d:
		if not ALLOWED_SOLID_KEYS.has(String(k)):
			diags.append(make_diag("error", "UNKNOWN_SOLID_FIELD", "矩形碰撞体包含未知字段：%s" % String(k), "", field))
	if d.has("name") and not (d["name"] is String):
		diags.append(make_diag("error", "INVALID_SOLID", "碰撞体名称必须为字符串。", "", field + ".name"))
	_check_world_coord(d.get("x", null), field + ".x", diags)
	_check_world_coord(d.get("y", null), field + ".y", diags)
	_check_positive_dim(d.get("w", null), field + ".w", diags)
	_check_positive_dim(d.get("h", null), field + ".h", diags)


static func _validate_prop(raw: Variant, idx: int, diags: Array[Dictionary]) -> void:
	var field := "visual_props[%d]" % idx
	if not (raw is Dictionary):
		diags.append(make_diag("error", "INVALID_VISUAL_PROP", "视觉装饰必须为对象。", "", field))
		return
	var d := raw as Dictionary
	for k in d:
		if not ALLOWED_PROP_KEYS.has(String(k)):
			diags.append(make_diag("error", "UNKNOWN_PROP_FIELD", "视觉装饰包含未知字段：%s" % String(k), "", field))
	if d.has("name") and not (d["name"] is String):
		diags.append(make_diag("error", "INVALID_VISUAL_PROP", "视觉装饰名称必须为字符串。", "", field + ".name"))
	var kind_raw: Variant = d.get("kind", "")
	if not (kind_raw is String) or (String(kind_raw) != "color_rect" and String(kind_raw) != "sprite"):
		diags.append(make_diag("error", "INVALID_VISUAL_PROP", "视觉装饰 kind 仅支持 color_rect 或 sprite。", "", field + ".kind"))
	_check_world_coord(d.get("x", null), field + ".x", diags)
	_check_world_coord(d.get("y", null), field + ".y", diags)
	_check_positive_dim(d.get("w", null), field + ".w", diags)
	_check_positive_dim(d.get("h", null), field + ".h", diags)
	if d.has("z_index"):
		var zi := as_exact_int(d["z_index"])
		if not bool(zi["ok"]) or int(zi["value"]) < -4096 or int(zi["value"]) > 4096:
			diags.append(make_diag("error", "INVALID_VISUAL_PROP", "z_index 必须为 [-4096, 4096] 整数。", "", field + ".z_index"))
	if d.has("color"):
		_check_rgba_array(d["color"], field + ".color", diags)
	if d.has("resource_id"):
		var rid_raw: Variant = d["resource_id"]
		if not (rid_raw is String) or (not String(rid_raw).is_empty() and not is_valid_scoped_id(String(rid_raw))):
			diags.append(make_diag("error", "INVALID_VISUAL_PROP", "resource_id 须为空串或合法资源 ID。", "", field + ".resource_id"))
	if d.has("region"):
		var reg_raw: Variant = d["region"]
		if not (reg_raw is Array) or ((reg_raw as Array).size() != 0 and (reg_raw as Array).size() != 4):
			diags.append(make_diag("error", "INVALID_VISUAL_PROP", "region 须为空数组或 [x, y, w, h]。", "", field + ".region"))
		elif (reg_raw as Array).size() == 4:
			var ra := reg_raw as Array
			var rx := as_finite_float(ra[0])
			var ry := as_finite_float(ra[1])
			var rw := as_finite_float(ra[2])
			var rh := as_finite_float(ra[3])
			if (
				not bool(rx["ok"]) or not bool(ry["ok"]) or not bool(rw["ok"]) or not bool(rh["ok"])
				or float(rx["value"]) < 0.0 or float(rx["value"]) > MAX_DIM_SIZE
				or float(ry["value"]) < 0.0 or float(ry["value"]) > MAX_DIM_SIZE
				or float(rw["value"]) < 1.0 or float(rw["value"]) > MAX_DIM_SIZE
				or float(rh["value"]) < 1.0 or float(rh["value"]) > MAX_DIM_SIZE
			):
				diags.append(make_diag("error", "INVALID_VISUAL_PROP", "region 的 [x, y, w, h] 须为有限数且满足 x,y>=0、w,h∈[1, %.0f]。" % MAX_DIM_SIZE, "", field + ".region"))


static func _validate_portal(raw: Variant, idx: int, diags: Array[Dictionary]) -> void:
	var field := "portals[%d]" % idx
	if not (raw is Dictionary):
		diags.append(make_diag("error", "INVALID_PORTAL", "出口元素必须为对象。", "", field))
		return
	var d := raw as Dictionary
	for k in d:
		if not ALLOWED_PORTAL_KEYS.has(String(k)):
			diags.append(make_diag("error", "UNKNOWN_PORTAL_FIELD", "出口包含未知字段：%s" % String(k), "", field))
	if d.has("name") and not (d["name"] is String):
		diags.append(make_diag("error", "INVALID_PORTAL", "出口名称必须为字符串。", "", field + ".name"))
	_check_world_coord(d.get("x", null), field + ".x", diags)
	_check_world_coord(d.get("y", null), field + ".y", diags)
	_check_positive_dim(d.get("w", null), field + ".w", diags)
	_check_positive_dim(d.get("h", null), field + ".h", diags)
	var tmap: Variant = d.get("target_map_id", "")
	if not (tmap is String) or not is_valid_scoped_id(String(tmap)):
		diags.append(make_diag("error", "INVALID_PORTAL_TARGET", "出口 target_map_id 必须为合法 namespace:local_id。", "", field + ".target_map_id"))
	var has_xy_placement := false
	if d.has("target_placement"):
		var tp_res := validate_placement_dict(d["target_placement"], field + ".target_placement", diags)
		if bool(tp_res["ok"]):
			var tp_dict := tp_res["value"] as Dictionary
			has_xy_placement = tp_dict.has("x") and tp_dict.has("y")
	var tentry: Variant = d.get("target_entry_id", "default")
	var allow_empty_entry := has_xy_placement and (tentry is String) and String(tentry).is_empty()
	if not allow_empty_entry and (not (tentry is String) or not is_valid_simple_id(String(tentry))):
		diags.append(make_diag("error", "INVALID_PORTAL_TARGET", "出口 target_entry_id 格式非法。", "", field + ".target_entry_id"))
	var mode_raw: Variant = d.get("mode_override", "")
	if not (mode_raw is String) or String(mode_raw).strip_edges() != String(mode_raw):
		diags.append(make_diag("error", "INVALID_PORTAL_MODE", "出口 mode_override 格式非法。", "", field + ".mode_override"))
	var fade := as_finite_float(d.get("fade_duration_sec", 0.0))
	if not bool(fade["ok"]) or float(fade["value"]) < 0.0 or float(fade["value"]) > 10.0:
		diags.append(make_diag("error", "INVALID_PORTAL_FADE", "出口 fade_duration_sec 须在 [0.0, 10.0] 秒内。", "", field + ".fade_duration_sec"))
	if d.has("enabled") and not (d["enabled"] is bool):
		diags.append(make_diag("error", "INVALID_PORTAL", "出口 enabled 必须为布尔值。", "", field + ".enabled"))
	if d.has("condition"):
		if not (d["condition"] is Dictionary):
			diags.append(make_diag("error", "INVALID_PORTAL_CONDITION", "出口 condition 必须为合法条件字典。", "", field + ".condition"))
		elif ConditionEvaluator.validate(d["condition"] as Dictionary) != OK:
			diags.append(make_diag("error", "INVALID_PORTAL_CONDITION", "出口 condition 未通过 L1 ConditionEvaluator 校验。", "", field + ".condition"))
	if d.has("locked_text") and not (d["locked_text"] is String):
		diags.append(make_diag("error", "INVALID_PORTAL_LOCKED_TEXT", "出口 locked_text 必须为字符串。", "", field + ".locked_text"))


static func _validate_encounter_zone(raw: Variant, idx: int, diags: Array[Dictionary]) -> void:
	var field := "encounter_zones[%d]" % idx
	if not (raw is Dictionary):
		diags.append(make_diag("error", "INVALID_ENCOUNTER_ZONE", "遭遇区域元素必须为对象。", "", field))
		return
	var d := raw as Dictionary
	for k in d:
		if not ALLOWED_ENCOUNTER_ZONE_KEYS.has(String(k)):
			diags.append(make_diag("error", "UNKNOWN_ENCOUNTER_ZONE_FIELD", "遭遇区域包含未知字段：%s" % String(k), "", field))
	if d.has("name") and not (d["name"] is String):
		diags.append(make_diag("error", "INVALID_ENCOUNTER_ZONE", "遭遇区域名称必须为字符串。", "", field + ".name"))
	_check_world_coord(d.get("x", null), field + ".x", diags)
	_check_world_coord(d.get("y", null), field + ".y", diags)
	_check_positive_dim(d.get("w", null), field + ".w", diags)
	_check_positive_dim(d.get("h", null), field + ".h", diags)
	var enc_raw: Variant = d.get("encounter_id", "")
	if not (enc_raw is String) or not is_valid_scoped_id(String(enc_raw)):
		diags.append(make_diag("error", "INVALID_ENCOUNTER_ZONE_ID", "遭遇区域 encounter_id 必须为合法 namespace:local_id。", "", field + ".encounter_id"))
	var bm_raw: Variant = d.get("battle_mode_id", "")
	if not (bm_raw is String) or String(bm_raw).strip_edges() != String(bm_raw):
		diags.append(make_diag("error", "INVALID_ENCOUNTER_ZONE_MODE", "遭遇区域 battle_mode_id 格式非法。", "", field + ".battle_mode_id"))
	var pol_raw: Variant = d.get("trigger_policy", "rearm_on_exit")
	if not (pol_raw is String) or (String(pol_raw) != "rearm_on_exit" and String(pol_raw) != "once_per_instance"):
		diags.append(make_diag("error", "INVALID_ENCOUNTER_ZONE_POLICY", "遭遇区域 trigger_policy 仅支持 rearm_on_exit 或 once_per_instance。", "", field + ".trigger_policy"))
	if d.has("enabled") and not (d["enabled"] is bool):
		diags.append(make_diag("error", "INVALID_ENCOUNTER_ZONE", "遭遇区域 enabled 必须为布尔值。", "", field + ".enabled"))
	if d.has("clear_flag"):
		var cf_raw: Variant = d["clear_flag"]
		if not (cf_raw is String) or String(cf_raw).strip_edges() != String(cf_raw) or String(cf_raw).length() > 128:
			diags.append(make_diag("error", "INVALID_ENCOUNTER_ZONE_FLAG", "遭遇区域 clear_flag 须为无前后空白且 <= 128 字符的字符串。", "", field + ".clear_flag"))
	if d.has("condition"):
		if not (d["condition"] is Dictionary) or ConditionEvaluator.validate(d["condition"] as Dictionary) != OK:
			diags.append(make_diag("error", "INVALID_ENCOUNTER_ZONE_CONDITION", "遭遇区域 condition 未通过 L1 ConditionEvaluator 校验。", "", field + ".condition"))
	if d.has("metadata"):
		var san_meta := LocationRecord.sanitize_json_value(d["metadata"], 0)
		if not bool(san_meta.get("ok", false)) or not (san_meta["value"] is Dictionary):
			diags.append(make_diag("error", "INVALID_ENCOUNTER_ZONE_METADATA", "遭遇区域 metadata 必须为合法纯 JSON 对象。", "", field + ".metadata"))
		else:
			var md := san_meta["value"] as Dictionary
			for reserved_key in ["clear_flag", "condition", "pack_clear_flag", "pack_condition", "__pack_runtime_clear_flag"]:
				if md.has(reserved_key):
					diags.append(make_diag(
						"error",
						"RESERVED_ENCOUNTER_ZONE_METADATA_KEY",
						"遭遇区域 metadata 禁止包含保留或受控键 '%s'；请使用顶层规范字段或导出器自动提升。" % reserved_key,
						"",
						field + ".metadata." + reserved_key
					))


static func _validate_interactable(raw: Variant, idx: int, seen: Dictionary, diags: Array[Dictionary]) -> void:
	var field := "interactables[%d]" % idx
	if not (raw is Dictionary):
		diags.append(make_diag("error", "INVALID_INTERACTABLE", "交互标记必须为对象。", "", field))
		return
	var d := raw as Dictionary
	for k in d:
		if not ALLOWED_INTERACTABLE_KEYS.has(String(k)):
			diags.append(make_diag("error", "UNKNOWN_INTERACTABLE_FIELD", "交互标记包含未知字段：%s" % String(k), "", field))
	var id_raw: Variant = d.get("id", "")
	if not (id_raw is String) or String(id_raw).strip_edges().is_empty() or String(id_raw).strip_edges() != String(id_raw):
		diags.append(make_diag("error", "INVALID_INTERACTABLE_ID", "交互标记 id 不能为空或含前后空白。", "", field + ".id"))
	else:
		var iid := String(id_raw)
		if seen.has(iid):
			diags.append(make_diag("error", "DUPLICATE_INTERACTABLE_ID", "同房存在重复交互标记 id：%s" % iid, "", field + ".id"))
		seen[iid] = true
	_check_world_coord(d.get("x", null), field + ".x", diags)
	_check_world_coord(d.get("y", null), field + ".y", diags)
	for str_key in ["display_name", "dialogue_id", "dialogue_cue", "quest_event_id"]:
		if d.has(str_key) and not (d[str_key] is String):
			diags.append(make_diag("error", "INVALID_INTERACTABLE", "%s 必须为字符串。" % str_key, "", field + "." + str_key))
	if d.has("extra_payload"):
		var ep: Variant = d["extra_payload"]
		var san := LocationRecord.sanitize_json_value(ep, 0)
		if not bool(san.get("ok", false)) or not (san["value"] is Dictionary):
			diags.append(make_diag("error", "INVALID_INTERACTABLE_PAYLOAD", "extra_payload 必须为合法纯 JSON 对象。", "", field + ".extra_payload"))
		else:
			_validate_interactable_batch2_payload(d, san["value"] as Dictionary, field, diags)


static func _validate_interactable_batch2_payload(
	inter_dict: Dictionary,
	ep: Dictionary,
	field: String,
	diags: Array[Dictionary]
) -> void:
	for shadowed_key in ["quest_event_id", "dialogue_id", "dialogue_cue", "display_name"]:
		if ep.has(shadowed_key):
			diags.append(make_diag(
				"error",
				"SHADOWED_INTERACTABLE_FIELD",
				"交互点 extra_payload 禁止覆盖顶层受控字段 '%s'，请直接配置 InteractableMarker2D 对应导出属性。" % shadowed_key,
				"",
				field + ".extra_payload." + shadowed_key
			))
	if ep.has("condition"):
		if not (ep["condition"] is Dictionary) or ConditionEvaluator.validate(ep["condition"] as Dictionary) != OK:
			diags.append(make_diag("error", "INVALID_INTERACTABLE_CONDITION", "交互点 extra_payload.condition 未通过 L1 ConditionEvaluator 校验。", "", field + ".extra_payload.condition"))
	for str_key in ["locked_text", "pickup_text", "already_taken_text", "cleared_text", "inspect_text"]:
		if ep.has(str_key) and not (ep[str_key] is String):
			diags.append(make_diag("error", "INVALID_INTERACTABLE_PAYLOAD", "extra_payload.%s 必须为字符串。" % str_key, "", field + ".extra_payload." + str_key))
	var pickup_item := ""
	if ep.has("pickup_item_id"):
		if not (ep["pickup_item_id"] is String):
			diags.append(make_diag("error", "INVALID_INTERACTABLE_PAYLOAD", "extra_payload.pickup_item_id 必须为字符串。", "", field + ".extra_payload.pickup_item_id"))
		else:
			pickup_item = String(ep["pickup_item_id"])
			if not pickup_item.is_empty() and not is_valid_scoped_id(pickup_item):
				diags.append(make_diag("error", "INVALID_ITEM_ID", "extra_payload.pickup_item_id 必须为合法 namespace:local_id。", "", field + ".extra_payload.pickup_item_id"))
	if ep.has("pickup_count"):
		var cnt := as_exact_int(ep["pickup_count"])
		if not bool(cnt["ok"]) or int(cnt["value"]) < 1 or int(cnt["value"]) > WorldState.MAX_ITEM_STACK:
			diags.append(make_diag("error", "INVALID_INTERACTABLE_PAYLOAD", "extra_payload.pickup_count 必须为 [1, %d] 内的整数。" % WorldState.MAX_ITEM_STACK, "", field + ".extra_payload.pickup_count"))
	for flag_key in ["pickup_flag", "clear_flag"]:
		if ep.has(flag_key):
			var fv: Variant = ep[flag_key]
			if not (fv is String) or String(fv).strip_edges() != String(fv) or String(fv).length() > 128:
				diags.append(make_diag("error", "INVALID_INTERACTABLE_PAYLOAD", "extra_payload.%s 必须为无前后空白且 <= 128 字符的字符串。" % flag_key, "", field + ".extra_payload." + flag_key))
	var enc_id := ""
	if ep.has("encounter_id"):
		if not (ep["encounter_id"] is String):
			diags.append(make_diag("error", "INVALID_INTERACTABLE_PAYLOAD", "extra_payload.encounter_id 必须为字符串。", "", field + ".extra_payload.encounter_id"))
		else:
			enc_id = String(ep["encounter_id"])
			if not enc_id.is_empty() and not is_valid_scoped_id(enc_id):
				diags.append(make_diag("error", "INVALID_ENCOUNTER_ID", "extra_payload.encounter_id 必须为合法 namespace:local_id。", "", field + ".extra_payload.encounter_id"))
	if ep.has("battle_mode_id"):
		var bm: Variant = ep["battle_mode_id"]
		if not (bm is String) or String(bm).strip_edges() != String(bm):
			diags.append(make_diag("error", "INVALID_INTERACTABLE_PAYLOAD", "extra_payload.battle_mode_id 格式非法。", "", field + ".extra_payload.battle_mode_id"))

	# 拦截同时配置多个互斥主行为（pickup_item_id / dialogue_id / encounter_id），避免运行时静默丢弃配置（ADR-0016）
	var active_behaviors: Array[String] = []
	if not pickup_item.is_empty():
		active_behaviors.append("pickup_item_id")
	var dlg_id := String(inter_dict.get("dialogue_id", "")) if inter_dict.get("dialogue_id", "") is String else ""
	if not dlg_id.is_empty():
		active_behaviors.append("dialogue_id")
	if not enc_id.is_empty():
		active_behaviors.append("encounter_id")
	if active_behaviors.size() > 1:
		diags.append(make_diag(
			"error",
			"CONFLICTING_INTERACTABLE_BEHAVIORS",
			"交互标记 '%s' 同时配置了多个互斥主行为（%s）；请拆分为独立交互点，或使用 pickup_text / 对话动作（add_item + set_flag）/ 条件遭遇区域分别表达。" % [String(inter_dict.get("id", "")), "、".join(active_behaviors)],
			"",
			field
		))


static func _check_world_coord(value: Variant, field: String, diags: Array[Dictionary]) -> void:
	var r := as_finite_float(value)
	if not bool(r["ok"]) or absf(float(r["value"])) > MAX_WORLD_COORD:
		diags.append(make_diag("error", "INVALID_COORD", "坐标值非法或超出安全范围（±%.0f）。" % MAX_WORLD_COORD, "", field))


static func _check_positive_dim(value: Variant, field: String, diags: Array[Dictionary]) -> void:
	var r := as_finite_float(value)
	if not bool(r["ok"]) or float(r["value"]) <= 0.0 or float(r["value"]) > MAX_DIM_SIZE:
		diags.append(make_diag("error", "INVALID_DIMENSION", "尺寸必须为正有限数且不超过 %.0f。" % MAX_DIM_SIZE, "", field))


static func _check_rgba_array(value: Variant, field: String, diags: Array[Dictionary]) -> void:
	if not (value is Array) or (value as Array).size() != 4:
		diags.append(make_diag("error", "INVALID_COLOR", "颜色必须为 [r, g, b, a] 四元数组。", "", field))
		return
	for ch in (value as Array):
		var r := as_finite_float(ch)
		if not bool(r["ok"]) or float(r["value"]) < 0.0 or float(r["value"]) > 1.0:
			diags.append(make_diag("error", "INVALID_COLOR", "颜色分量必须在 [0.0, 1.0] 内。", "", field))
			return
