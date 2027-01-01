# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name DataRoomBuilder
extends RefCounted
## 纯声明式房间 JSON → 原生 Godot 2D 可探索房间 PackedScene 重建器（Step 5D 第一批）。
## 严格仅消费受限纯数据与可选的 ContentRegistry.get_resource_bytes() 静态表现字节，
## 绝不从玩家包直接加载任意外部 .tscn、.gd 或 .pck；缺失可选表现资源时自动回退原生几何与程序化瓦片图集，
## 且表现资源缺失或更换绝不改变房间碰撞体。

const _RoomSchema := preload("../internal/room_schema.gd")
## 单次构建/启动会话累计解码 RGBA8 贴图内存上限（128 MiB），与 PackPresentationHelper 保持一致。
const MAX_TOTAL_DECODED_TEXTURE_BYTES: int = PackPresentationHelper.MAX_TOTAL_DECODED_TEXTURE_BYTES


## 创建跨多房间共享的贴图/音频解码缓存与累计内存预算上下文（委托 PackPresentationHelper 单一真值源）。
static func create_texture_decode_context(max_bytes: int = MAX_TOTAL_DECODED_TEXTURE_BYTES) -> Dictionary:
	return PackPresentationHelper.create_decode_context(max_bytes)


## 将单份房间 JSON 字典重建为可直接交给 ExplorationRunner.register_map() 的 PackedScene。
## 返回 { "ok": bool, "scene": PackedScene, "diagnostics": Array[Dictionary] }。
static func build_room_scene(
	room_dict: Dictionary,
	registry: ContentRegistry = null,
	decode_ctx: Dictionary = {}
) -> Dictionary:
	var val := _RoomSchema.validate_room_dict(room_dict)
	if not bool(val["ok"]):
		return {"ok": false, "scene": null, "diagnostics": val["diagnostics"]}

	var tex_ctx: Dictionary = decode_ctx
	if tex_ctx.is_empty():
		tex_ctx = PackPresentationHelper.create_decode_context()
	else:
		if not tex_ctx.has("cache") or not (tex_ctx["cache"] is Dictionary):
			tex_ctx["cache"] = {}
		if not tex_ctx.has("fallback_cache") or not (tex_ctx["fallback_cache"] is Dictionary):
			tex_ctx["fallback_cache"] = {}
		if not tex_ctx.has("used_bytes"):
			tex_ctx["used_bytes"] = 0
		if not tex_ctx.has("max_bytes"):
			tex_ctx["max_bytes"] = MAX_TOTAL_DECODED_TEXTURE_BYTES
		if not tex_ctx.has("audio_cache") or not (tex_ctx["audio_cache"] is Dictionary):
			tex_ctx["audio_cache"] = {}
		if not tex_ctx.has("audio_used_bytes"):
			tex_ctx["audio_used_bytes"] = 0
		if not tex_ctx.has("audio_max_bytes"):
			tex_ctx["audio_max_bytes"] = PackPresentationHelper.MAX_TOTAL_DECODED_AUDIO_BYTES

	var root := RoomSettings.new()
	var room_id := String(room_dict["id"])
	root.name = _sanitize_node_name("DataRoom_" + room_id)

	var cb_raw: Variant = room_dict.get("camera_bounds", [])
	if cb_raw is Array and (cb_raw as Array).size() == 4:
		var cb := cb_raw as Array
		root.use_camera_bounds = true
		root.camera_bounds = Rect2i(int(cb[0]), int(cb[1]), int(cb[2]), int(cb[3]))

	# 批 2B-1：解析玩家房间声明的 bgm_resource_id 并写入 RoomSettings（缺失/不可用时保持空流，沿用 ExplorationRunner 既有音频语义）
	var bgm_rid := String(room_dict.get("bgm_resource_id", "")).strip_edges()
	if not bgm_rid.is_empty() and registry != null:
		var bgm_stream := PackPresentationHelper.load_audio_from_registry(registry, bgm_rid, true, tex_ctx)
		if bgm_stream != null:
			root.bgm_id = StringName(bgm_rid)
			root.bgm_stream = bgm_stream

	var tile_size := int(room_dict.get("tile_size", _RoomSchema.DEFAULT_TILE_SIZE))
	var diags: Array[Dictionary] = []

	# 1. 视觉装饰元素（ColorRect / Sprite2D + 可选 resourcepack 字节解码与安全回退）
	var props_raw: Array = room_dict.get("visual_props", []) as Array
	if not props_raw.is_empty():
		var decor_root := Node2D.new()
		decor_root.name = "Decor"
		root.add_child(decor_root)
		for i in range(props_raw.size()):
			var prop_node := _build_visual_prop(props_raw[i] as Dictionary, i, registry, tex_ctx)
			if prop_node != null:
				decor_root.add_child(prop_node)

	# 2. 正交 TileMapLayer（独立视觉层与碰撞层，先 add_source 再为实心层写入矩形物理多边形）
	var layers_raw: Array = room_dict.get("tile_layers", []) as Array
	if not layers_raw.is_empty():
		var tiles_root := Node2D.new()
		tiles_root.name = "TileLayers"
		root.add_child(tiles_root)
		for l_raw in layers_raw:
			var layer := _build_tile_layer(l_raw as Dictionary, tile_size, registry, tex_ctx)
			tiles_root.add_child(layer)

	# 3. 矩形补充碰撞体（StaticBody2D + RectangleShape2D）
	var solids_raw: Array = room_dict.get("solids", []) as Array
	if not solids_raw.is_empty():
		var solids_root := Node2D.new()
		solids_root.name = "Solids"
		root.add_child(solids_root)
		for i in range(solids_raw.size()):
			var sd := solids_raw[i] as Dictionary
			var body := StaticBody2D.new()
			body.name = _sanitize_node_name(String(sd.get("name", "Solid_%d" % i)))
			body.position = Vector2(float(sd["x"]), float(sd["y"]))
			var col := CollisionShape2D.new()
			col.name = "CollisionShape2D"
			var rect := RectangleShape2D.new()
			rect.size = Vector2(float(sd["w"]), float(sd["h"]))
			col.shape = rect
			body.add_child(col)
			solids_root.add_child(body)

	# 4. 出生点 Entries/Marker2D
	var entries_root := Node2D.new()
	entries_root.name = "Entries"
	root.add_child(entries_root)
	var default_spawn := Vector2.ZERO
	var has_default_spawn := false
	var entries_raw: Array = room_dict.get("entries", []) as Array
	for i in range(entries_raw.size()):
		var ed := entries_raw[i] as Dictionary
		var marker := Marker2D.new()
		marker.name = String(ed["id"])
		marker.position = Vector2(float(ed["x"]), float(ed["y"]))
		entries_root.add_child(marker)
		if i == 0 and not has_default_spawn:
			default_spawn = marker.position
		if marker.name == "default":
			default_spawn = marker.position
			has_default_spawn = true

	# 5. 受控主角 Player（标准 CharacterBody2D + 矩形碰撞 + 零外部素材回退轮廓）
	var player := CharacterBody2D.new()
	player.name = "Player"
	player.position = default_spawn
	var p_col := CollisionShape2D.new()
	p_col.name = "CollisionShape2D"
	var p_shape := RectangleShape2D.new()
	p_shape.size = Vector2(12.0, 12.0)
	p_col.shape = p_shape
	player.add_child(p_col)
	var p_vis := ColorRect.new()
	p_vis.name = "BodyVisual"
	p_vis.offset_left = -6.0
	p_vis.offset_top = -8.0
	p_vis.offset_right = 6.0
	p_vis.offset_bottom = 8.0
	p_vis.color = Color(0.28, 0.72, 0.96, 1.0)
	player.add_child(p_vis)
	root.add_child(player)

	# 6. 出口（无条件出口继续重建为 MapPortal2D；带条件出口重建为 Fail-Closed 原生 Area2D 防止未经校验绕过门锁，ADR-0016）
	var portals_raw: Array = room_dict.get("portals", []) as Array
	if not portals_raw.is_empty():
		var portals_root := Node2D.new()
		portals_root.name = "Portals"
		root.add_child(portals_root)
		for i in range(portals_raw.size()):
			var pd := portals_raw[i] as Dictionary
			var portal_name := _sanitize_node_name(String(pd.get("name", "Portal_%d" % i)))
			var portal_enabled := bool(pd.get("enabled", true))
			var tp_raw: Variant = pd.get("target_placement", {})
			var tp_dict: Dictionary = (tp_raw as Dictionary).duplicate(true) if (tp_raw is Dictionary and not (tp_raw as Dictionary).is_empty()) else {}
			var cond_raw: Variant = pd.get("condition", {})
			var has_condition := cond_raw is Dictionary and not (cond_raw as Dictionary).is_empty()

			var col := CollisionShape2D.new()
			col.name = "CollisionShape2D"
			col.disabled = not portal_enabled
			var shape := RectangleShape2D.new()
			shape.size = Vector2(float(pd["w"]), float(pd["h"]))
			col.shape = shape

			if has_condition:
				var gated_portal := Area2D.new()
				gated_portal.name = portal_name
				gated_portal.position = Vector2(float(pd["x"]), float(pd["y"]))
				gated_portal.monitoring = portal_enabled
				var raw_pname := String(pd.get("name", ""))
				gated_portal.set_meta(&"pack_conditional_portal", true)
				gated_portal.set_meta(&"pack_portal_name", raw_pname if not raw_pname.is_empty() else portal_name)
				gated_portal.set_meta(&"pack_portal_condition", (cond_raw as Dictionary).duplicate(true))
				gated_portal.set_meta(&"pack_portal_locked_text", String(pd.get("locked_text", "")))
				gated_portal.set_meta(&"pack_portal_target_map_id", String(pd["target_map_id"]))
				gated_portal.set_meta(&"pack_portal_target_entry_id", String(pd.get("target_entry_id", "default")))
				gated_portal.set_meta(&"pack_portal_target_placement", tp_dict)
				gated_portal.set_meta(&"pack_portal_mode_override", String(pd.get("mode_override", "")))
				gated_portal.set_meta(&"pack_portal_fade_duration_sec", float(pd.get("fade_duration_sec", 0.0)))
				gated_portal.set_meta(&"pack_portal_enabled", portal_enabled)
				gated_portal.add_child(col)
				portals_root.add_child(gated_portal)
			else:
				var portal := MapPortal2D.new()
				portal.name = portal_name
				portal.position = Vector2(float(pd["x"]), float(pd["y"]))
				portal.target_map_id = String(pd["target_map_id"])
				portal.target_entry_id = String(pd.get("target_entry_id", "default"))
				if not tp_dict.is_empty():
					portal.target_placement = tp_dict
				portal.mode_override = StringName(String(pd.get("mode_override", "")))
				portal.fade_duration_sec = float(pd.get("fade_duration_sec", 0.0))
				portal.enabled = portal_enabled
				portal.add_child(col)
				portals_root.add_child(portal)

	# 7. 遭遇区域 EncounterZone2D（批 2A 新增，复用既有 5B 组件并保留禁用与元数据语义）
	var zones_raw: Array = room_dict.get("encounter_zones", []) as Array
	if not zones_raw.is_empty():
		var zones_root := Node2D.new()
		zones_root.name = "EncounterZones"
		root.add_child(zones_root)
		for i in range(zones_raw.size()):
			var zd := zones_raw[i] as Dictionary
			var zone := EncounterZone2D.new()
			zone.name = _sanitize_node_name(String(zd.get("name", "EncounterZone_%d" % i)))
			zone.position = Vector2(float(zd["x"]), float(zd["y"]))
			zone.encounter_id = String(zd["encounter_id"])
			zone.battle_mode_id = StringName(String(zd.get("battle_mode_id", "")))
			var pol_str := String(zd.get("trigger_policy", "rearm_on_exit"))
			zone.trigger_policy = (
				EncounterZone2D.TriggerPolicy.ONCE_PER_INSTANCE
				if pol_str == "once_per_instance"
				else EncounterZone2D.TriggerPolicy.REARM_ON_EXIT
			)
			zone.enabled = bool(zd.get("enabled", true))
			var zm_raw: Variant = zd.get("metadata", {})
			if zm_raw is Dictionary:
				zone.metadata = (zm_raw as Dictionary).duplicate(true)
			var clear_flag := String(zd.get("clear_flag", ""))
			if not clear_flag.is_empty():
				zone.set_meta(&"pack_clear_flag", clear_flag)
			var zcond_raw: Variant = zd.get("condition", {})
			if zcond_raw is Dictionary and not (zcond_raw as Dictionary).is_empty():
				zone.set_meta(&"pack_condition", (zcond_raw as Dictionary).duplicate(true))
			var zcol := CollisionShape2D.new()
			zcol.name = "CollisionShape2D"
			zcol.disabled = not zone.enabled
			var zshape := RectangleShape2D.new()
			zshape.size = Vector2(float(zd["w"]), float(zd["h"]))
			zcol.shape = zshape
			zone.add_child(zcol)
			zones_root.add_child(zone)

	# 8. 交互标记 InteractableMarker2D（复用既有 5B 组件，入树自动加入 INTERACTABLE_GROUP）
	var inter_raw: Array = room_dict.get("interactables", []) as Array
	if not inter_raw.is_empty():
		var inter_root := Node2D.new()
		inter_root.name = "Interactables"
		root.add_child(inter_root)
		for i in range(inter_raw.size()):
			var idict := inter_raw[i] as Dictionary
			var im := InteractableMarker2D.new()
			im.name = _sanitize_node_name("Interactable_%d_%s" % [i, String(idict["id"])])
			im.position = Vector2(float(idict["x"]), float(idict["y"]))
			im.interactable_id = String(idict["id"])
			im.display_name = String(idict.get("display_name", ""))
			im.dialogue_id = String(idict.get("dialogue_id", ""))
			im.dialogue_cue = String(idict.get("dialogue_cue", "start"))
			im.quest_event_id = String(idict.get("quest_event_id", ""))
			var ep_raw: Variant = idict.get("extra_payload", {})
			if ep_raw is Dictionary:
				im.extra_payload = (ep_raw as Dictionary).duplicate(true)
			inter_root.add_child(im)

	_assign_owner_recursive(root, root)
	var packed := PackedScene.new()
	var pack_err := packed.pack(root)
	root.free()
	if pack_err != OK:
		diags.append(_RoomSchema.make_diag("error", "ROOM_PACK_FAILED", "房间场景打包失败（错误码 %d）。" % pack_err))
		return {"ok": false, "scene": null, "diagnostics": diags}

	return {"ok": true, "scene": packed, "diagnostics": diags}


## 可选静态辅助：委托 PackPresentationHelper 从 ContentRegistry.get_resource_bytes() 解码受支持格式静态贴图。
static func load_texture_from_registry(
	registry: ContentRegistry,
	resource_id: String,
	decode_ctx: Dictionary = {}
) -> ImageTexture:
	return PackPresentationHelper.load_texture_from_registry(registry, resource_id, decode_ctx)


static func _build_tile_layer(
	l_dict: Dictionary,
	tile_size: int,
	registry: ContentRegistry,
	decode_ctx: Dictionary
) -> TileMapLayer:
	var layer := TileMapLayer.new()
	layer.name = _sanitize_node_name(String(l_dict["name"]))
	layer.z_index = int(l_dict.get("z_index", 0))
	layer.visible = bool(l_dict.get("visible", true))
	layer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var solid := bool(l_dict.get("solid", false))

	var palette: Array = l_dict.get("palette", []) as Array
	var max_ax := 0
	var max_ay := 0
	for pe in palette:
		var pair := pe as Array
		max_ax = maxi(max_ax, int(pair[0]))
		max_ay = maxi(max_ay, int(pair[1]))

	var required_w := (max_ax + 1) * tile_size
	var required_h := (max_ay + 1) * tile_size
	var atlas_id := String(l_dict.get("atlas_resource_id", ""))
	var tex: Texture2D = load_texture_from_registry(registry, atlas_id, decode_ctx)
	if tex != null:
		var tsize := tex.get_size()
		if int(tsize.x) < required_w or int(tsize.y) < required_h:
			# 贴图尺寸不足以覆盖调色板图集坐标时安全回退程序化图集，绝不破坏碰撞体
			tex = null

	var using_fallback := (tex == null)
	if using_fallback:
		var base_col := _parse_color(l_dict.get("fallback_color", null), Color(0.24, 0.34, 0.30, 1.0) if not solid else Color(0.42, 0.38, 0.46, 1.0))
		# 固定 3×1 格程序化回退图集（最大仅 192×64 px），并按尺寸+色值复用，杜绝 OOM 分配
		tex = _make_fallback_atlas_texture(tile_size, base_col, decode_ctx)

	var ts := TileSet.new()
	ts.tile_size = Vector2i(tile_size, tile_size)
	if solid:
		ts.add_physics_layer(0)

	var atlas := TileSetAtlasSource.new()
	atlas.texture = tex
	atlas.texture_region_size = Vector2i(tile_size, tile_size)
	# Godot 4.8 必须先 add_source 再写入物理多边形，确保 TileData 绑定物理层 0
	ts.add_source(atlas, 0)

	var half := tile_size * 0.5
	var box_poly := PackedVector2Array([
		Vector2(-half, -half),
		Vector2(half, -half),
		Vector2(half, half),
		Vector2(-half, half),
	])
	var resolved_palette: Array[Vector2i] = []
	for pe in palette:
		var pair := pe as Array
		var ax := int(pair[0])
		var ay := int(pair[1])
		var ac := Vector2i((ax + ay * 3) % 3, 0) if using_fallback else Vector2i(ax, ay)
		resolved_palette.append(ac)
		if not atlas.has_tile(ac):
			atlas.create_tile(ac)
			if solid:
				var td := atlas.get_tile_data(ac, 0)
				if td != null:
					td.add_collision_polygon(0)
					td.set_collision_polygon_points(0, 0, box_poly)

	layer.tile_set = ts
	var cells: Array = l_dict.get("cells", []) as Array
	var i := 0
	var n := cells.size()
	while i + 2 < n:
		var cx := int(cells[i])
		var cy := int(cells[i + 1])
		var pi := int(cells[i + 2])
		layer.set_cell(Vector2i(cx, cy), 0, resolved_palette[pi])
		i += 3
	return layer


static func _build_visual_prop(
	pd: Dictionary,
	idx: int,
	registry: ContentRegistry,
	decode_ctx: Dictionary
) -> Node:
	var kind := String(pd.get("kind", "color_rect"))
	var pname := _sanitize_node_name(String(pd.get("name", "Prop_%d" % idx)))
	var x := float(pd["x"])
	var y := float(pd["y"])
	var w := float(pd["w"])
	var h := float(pd["h"])
	var zi := int(pd.get("z_index", 0))
	var col := _parse_color(pd.get("color", null), Color(1.0, 1.0, 1.0, 1.0))

	if kind == "sprite":
		var rid := String(pd.get("resource_id", ""))
		var tex := load_texture_from_registry(registry, rid, decode_ctx)
		if tex != null:
			var spr := Sprite2D.new()
			spr.name = pname
			spr.position = Vector2(x, y)
			spr.z_index = zi
			spr.modulate = col
			spr.texture = tex
			spr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			var reg_raw: Variant = pd.get("region", [])
			if reg_raw is Array and (reg_raw as Array).size() == 4:
				var ra := reg_raw as Array
				spr.region_enabled = true
				spr.region_rect = Rect2(float(ra[0]), float(ra[1]), float(ra[2]), float(ra[3]))
			var src_sz := spr.region_rect.size if spr.region_enabled else tex.get_size()
			if src_sz.x >= 1.0 and src_sz.y >= 1.0:
				var sx := w / src_sz.x
				var sy := h / src_sz.y
				if is_finite(sx) and is_finite(sy) and sx > 0.0 and sy > 0.0:
					spr.scale = Vector2(sx, sy)
			return spr
		# 缺失可选表现贴图时回退轻量色块，不影响玩法与碰撞
		var fb := ColorRect.new()
		fb.name = pname
		fb.offset_left = x - w * 0.5
		fb.offset_top = y - h * 0.5
		fb.offset_right = x + w * 0.5
		fb.offset_bottom = y + h * 0.5
		fb.z_index = zi
		fb.color = Color(col.r * 0.7, col.g * 0.7, col.b * 0.8, maxf(0.45, col.a))
		return fb

	var cr := ColorRect.new()
	cr.name = pname
	cr.offset_left = x
	cr.offset_top = y
	cr.offset_right = x + w
	cr.offset_bottom = y + h
	cr.z_index = zi
	cr.color = col
	return cr


static func _make_fallback_atlas_texture(tile_size: int, base_col: Color, decode_ctx: Dictionary = {}) -> ImageTexture:
	var safe_ts := clampi(tile_size, _RoomSchema.MIN_TILE_SIZE, _RoomSchema.MAX_TILE_SIZE)
	var fb_key := "%d:%s" % [safe_ts, base_col.to_html(true)]
	var fb_cache: Dictionary = decode_ctx["fallback_cache"] as Dictionary if (decode_ctx.has("fallback_cache") and decode_ctx["fallback_cache"] is Dictionary) else {}
	if fb_cache.has(fb_key) and fb_cache[fb_key] is ImageTexture:
		return fb_cache[fb_key] as ImageTexture
	var img := Image.create(safe_ts * 3, safe_ts, false, Image.FORMAT_RGBA8)
	for rx in range(3):
		var shade := 0.88 + 0.08 * float(rx)
		var cell_col := Color(
			clampf(base_col.r * shade, 0.0, 1.0),
			clampf(base_col.g * shade, 0.0, 1.0),
			clampf(base_col.b * shade, 0.0, 1.0),
			base_col.a
		)
		img.fill_rect(Rect2i(rx * safe_ts, 0, safe_ts, safe_ts), cell_col)
	var tex := ImageTexture.create_from_image(img)
	if decode_ctx.has("fallback_cache") and decode_ctx["fallback_cache"] is Dictionary:
		fb_cache[fb_key] = tex
	return tex


static func _parse_color(raw: Variant, fallback: Color) -> Color:
	if raw is Array and (raw as Array).size() == 4:
		var a := raw as Array
		return Color(float(a[0]), float(a[1]), float(a[2]), float(a[3]))
	return fallback


static func _assign_owner_recursive(node: Node, scene_root: Node) -> void:
	for child in node.get_children():
		if child is Node:
			(child as Node).owner = scene_root
			_assign_owner_recursive(child as Node, scene_root)


static func _sanitize_node_name(raw: String) -> String:
	var out := raw.strip_edges()
	for bad in [":", "/", "@", ".", "\"", "%", " "]:
		out = out.replace(bad, "_")
	return out if not out.is_empty() else "Node"
