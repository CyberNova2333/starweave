# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
@tool
extends RefCounted
## 玩家房间骨架与白名单节点预设工厂（ADR-0015 / ADR-0017）：
## - 所有预设均复用既有 Step 5B / Godot 原生组件（不新增第二套运行时节点类）；
## - 严格通过 .set() / .set_meta() 配置属性以兼容编辑器非 @tool PlaceHolderScriptInstance；
## - 所有向已打开场景插入节点的操作均经 EditorUndoRedoManager 提交，并正确设置父子节点 owner，确保撤销、重做与存盘一致。


## 创建标准玩家房间场景（RoomSettings 根 + Entries/default + 常用分组容器）并保存为 .tscn。
static func create_standard_room_scene(
	scene_path: String,
	root_name: String = "PlayerRoom",
	camera_size: Vector2i = Vector2i(480, 320),
	spawn_pos: Vector2 = Vector2(96.0, 144.0)
) -> Dictionary:
	var clean_path := scene_path.strip_edges()
	if clean_path.is_empty() or not clean_path.to_lower().ends_with(".tscn"):
		return {"ok": false, "message": "房间场景路径必须以 .tscn 结尾。"}

	var abs_target := ProjectSettings.globalize_path(clean_path) if clean_path.begins_with("res://") or clean_path.begins_with("user://") else clean_path
	if FileAccess.file_exists(abs_target) or DirAccess.dir_exists_absolute(abs_target):
		return {"ok": false, "message": "目标房间场景文件已存在，为避免覆盖已取消创建：%s（如需纳管已有场景，请打开它后点击「+登记当前场景」）。" % clean_path}

	var abs_parent := abs_target.get_base_dir()
	if not abs_parent.is_empty() and not DirAccess.dir_exists_absolute(abs_parent):
		var mk_err := DirAccess.make_dir_recursive_absolute(abs_parent)
		if mk_err != OK:
			return {"ok": false, "message": "无法创建房间目录（错误码 %d）。" % mk_err}

	var root := RoomSettings.new()
	root.name = root_name.strip_edges() if not root_name.strip_edges().is_empty() else "PlayerRoom"
	root.set("use_camera_bounds", true)
	root.set("camera_bounds", Rect2i(Vector2i.ZERO, camera_size))

	var tile_layers := Node2D.new()
	tile_layers.name = "TileLayers"
	root.add_child(tile_layers)

	var solids := Node2D.new()
	solids.name = "Solids"
	root.add_child(solids)

	var entries := Node2D.new()
	entries.name = "Entries"
	var def_spawn := Marker2D.new()
	def_spawn.name = "default"
	def_spawn.position = spawn_pos
	entries.add_child(def_spawn)
	root.add_child(entries)

	var portals := Node2D.new()
	portals.name = "Portals"
	root.add_child(portals)

	var encounters := Node2D.new()
	encounters.name = "Encounters"
	root.add_child(encounters)

	var interactables := Node2D.new()
	interactables.name = "Interactables"
	root.add_child(interactables)

	_assign_owner_recursive(root, root)
	var packed := PackedScene.new()
	var pack_err := packed.pack(root)
	root.free()
	if pack_err != OK:
		return {"ok": false, "message": "打包标准房间场景失败（错误码 %d）。" % pack_err}

	var save_err := ResourceSaver.save(packed, clean_path)
	if save_err != OK:
		return {"ok": false, "message": "保存标准房间场景失败（错误码 %d）：%s" % [save_err, clean_path]}
	return {"ok": true, "scene_path": clean_path, "message": "已创建标准房间场景：%s" % clean_path}


## 向当前编辑房间插入出生点 Marker2D（严格挂入 Entries 容器，缺失时连同 Entries 容器一并经 UndoRedo 创建）。
static func add_spawn_point(
	edited_root: Node,
	undo_redo: Variant,
	pos: Vector2 = Vector2(128.0, 144.0),
	entry_name: String = ""
) -> Dictionary:
	var root_err := _validate_room_root(edited_root)
	if not root_err.is_empty():
		return {"ok": false, "message": root_err}
	var existing_entries := edited_root.get_node_or_null("Entries")
	var parent_node: Node = existing_entries
	var created_container: Node2D = null
	if parent_node == null:
		created_container = Node2D.new()
		created_container.name = "Entries"
		parent_node = created_container

	var marker := Marker2D.new()
	var desired := entry_name.strip_edges()
	if desired.is_empty():
		desired = "default" if (existing_entries == null or existing_entries.get_node_or_null("default") == null) else _unique_child_name(parent_node, "entry")
	else:
		desired = _unique_child_name(parent_node, desired)
	marker.name = desired
	marker.position = pos

	if created_container != null:
		created_container.add_child(marker)
		_commit_add_subtree(edited_root, edited_root, created_container, [created_container, marker], "添加出生点 " + desired, undo_redo)
	else:
		_commit_add_subtree(edited_root, parent_node, marker, [marker], "添加出生点 " + desired, undo_redo)
	return {"ok": true, "node": marker, "message": "已添加出生点：%s" % marker.name}


## 插入普通交互点 / NPC（InteractableMarker2D）。
static func add_npc_interactable(
	edited_root: Node,
	undo_redo: Variant,
	pack_id: String,
	pos: Vector2 = Vector2(160.0, 144.0)
) -> Dictionary:
	var root_err := _validate_room_root(edited_root)
	if not root_err.is_empty():
		return {"ok": false, "message": root_err}
	var target_parent := _resolve_group_parent(edited_root, "Interactables")
	var npc := InteractableMarker2D.new()
	var node_name := _unique_child_name(target_parent, "NpcInteractable")
	npc.name = node_name
	npc.position = pos
	var base_id := node_name.to_snake_case()
	npc.set("interactable_id", base_id)
	npc.set("display_name", "守卫")
	npc.set("dialogue_id", "")
	npc.set("extra_payload", {"inspect_text": "你好，旅人。"})
	_commit_add_subtree(edited_root, target_parent, npc, [npc], "添加 NPC 交互点", undo_redo)
	return {"ok": true, "node": npc, "message": "已添加 NPC 交互点：%s（可在检查器修改 inspect_text 或关联 dialogue_id）" % npc.name}


## 插入一次性拾取宝箱预设（复用 InteractableMarker2D，预填标准 extra_payload 五键，不新增运行时类）。
static func add_pickup_chest_preset(
	edited_root: Node,
	undo_redo: Variant,
	pack_id: String,
	pos: Vector2 = Vector2(208.0, 144.0)
) -> Dictionary:
	var root_err := _validate_room_root(edited_root)
	if not root_err.is_empty():
		return {"ok": false, "message": root_err}
	var target_parent := _resolve_group_parent(edited_root, "Interactables")
	var chest := InteractableMarker2D.new()
	var node_name := _unique_child_name(target_parent, "PickupChest")
	chest.name = node_name
	chest.position = pos
	var base_id := node_name.to_snake_case()
	var ns := pack_id if not pack_id.is_empty() else "my_pack"
	chest.set("interactable_id", base_id)
	chest.set("display_name", "宝箱")
	chest.set("extra_payload", {
		"pickup_item_id": "%s:chest_item" % ns,
		"pickup_count": 1,
		"pickup_flag": "%s:opened_%s" % [ns, base_id],
		"pickup_text": "打开宝箱获得了物品！",
		"already_taken_text": "宝箱已经空了。",
	})
	_commit_add_subtree(edited_root, target_parent, chest, [chest], "添加一次性宝箱预设", undo_redo)
	return {"ok": true, "node": chest, "message": "已添加宝箱预设：%s（可在检查器调整 pickup_item_id 等字段）" % chest.name}


## 插入普通地图出口（MapPortal2D + 32×32 RectangleShape2D）。
static func add_map_portal(
	edited_root: Node,
	undo_redo: Variant,
	target_map_id: String = "",
	target_entry_id: String = "default",
	pos: Vector2 = Vector2(300.0, 144.0),
	portal_name: String = "MapPortal"
) -> Dictionary:
	var root_err := _validate_room_root(edited_root)
	if not root_err.is_empty():
		return {"ok": false, "message": root_err}
	var target_parent := _resolve_group_parent(edited_root, "Portals")
	var portal := MapPortal2D.new()
	portal.name = _unique_child_name(target_parent, portal_name)
	portal.position = pos
	portal.set("target_map_id", target_map_id.strip_edges())
	portal.set("target_entry_id", target_entry_id.strip_edges() if not target_entry_id.strip_edges().is_empty() else "default")
	var cs := _make_rect_collision_shape(Vector2(32.0, 32.0))
	portal.add_child(cs)
	_commit_add_subtree(edited_root, target_parent, portal, [portal, cs], "添加地图出口 " + portal.name, undo_redo)
	return {"ok": true, "node": portal, "message": "已添加出口：%s" % portal.name}


## 插入条件门预设（复用 MapPortal2D + 碰撞体，预填合法 condition 与 locked_text 元数据）。
static func add_conditional_portal_preset(
	edited_root: Node,
	undo_redo: Variant,
	pack_id: String,
	target_map_id: String = "",
	target_entry_id: String = "default",
	pos: Vector2 = Vector2(300.0, 96.0)
) -> Dictionary:
	var root_err := _validate_room_root(edited_root)
	if not root_err.is_empty():
		return {"ok": false, "message": root_err}
	var target_parent := _resolve_group_parent(edited_root, "Portals")
	var gate := MapPortal2D.new()
	gate.name = _unique_child_name(target_parent, "ConditionalGate")
	gate.position = pos
	gate.set("target_map_id", target_map_id.strip_edges())
	gate.set("target_entry_id", target_entry_id.strip_edges() if not target_entry_id.strip_edges().is_empty() else "default")
	var ns := pack_id if not pack_id.is_empty() else "my_pack"
	gate.set_meta(&"condition", {"type": "flag_equals", "flag": "%s:gate_unlocked" % ns, "value": true})
	gate.set_meta(&"locked_text", "大门紧锁，请先满足开启条件。")
	var cs := _make_rect_collision_shape(Vector2(36.0, 36.0))
	gate.add_child(cs)
	_commit_add_subtree(edited_root, target_parent, gate, [gate, cs], "添加条件门预设", undo_redo)
	return {"ok": true, "node": gate, "message": "已添加条件门预设：%s" % gate.name}


## 插入遭遇区域（EncounterZone2D + 44×44 RectangleShape2D + 可选 clear_flag 元数据）。
static func add_encounter_zone(
	edited_root: Node,
	undo_redo: Variant,
	pack_id: String,
	pos: Vector2 = Vector2(240.0, 180.0)
) -> Dictionary:
	var root_err := _validate_room_root(edited_root)
	if not root_err.is_empty():
		return {"ok": false, "message": root_err}
	var target_parent := _resolve_group_parent(edited_root, "Encounters")
	var zone := EncounterZone2D.new()
	zone.name = _unique_child_name(target_parent, "EncounterZone")
	zone.position = pos
	var ns := pack_id if not pack_id.is_empty() else "my_pack"
	var base_id := zone.name.to_snake_case()
	zone.set("encounter_id", "%s:%s" % [ns, base_id])
	zone.set_meta(&"clear_flag", "%s:cleared_%s" % [ns, base_id])
	var cs := _make_rect_collision_shape(Vector2(44.0, 44.0))
	zone.add_child(cs)
	_commit_add_subtree(edited_root, target_parent, zone, [zone, cs], "添加遭遇区域", undo_redo)
	return {"ok": true, "node": zone, "message": "已添加遭遇区域：%s" % zone.name}


## 插入矩形碰撞墙体（StaticBody2D + RectangleShape2D）。
static func add_solid_box(
	edited_root: Node,
	undo_redo: Variant,
	pos: Vector2 = Vector2(180.0, 96.0),
	box_size: Vector2 = Vector2(64.0, 16.0)
) -> Dictionary:
	var root_err := _validate_room_root(edited_root)
	if not root_err.is_empty():
		return {"ok": false, "message": root_err}
	var target_parent := _resolve_group_parent(edited_root, "Solids")
	var body := StaticBody2D.new()
	body.name = _unique_child_name(target_parent, "WallBox")
	body.position = pos
	var cs := _make_rect_collision_shape(box_size)
	body.add_child(cs)
	_commit_add_subtree(edited_root, target_parent, body, [body, cs], "添加矩形碰撞体", undo_redo)
	return {"ok": true, "node": body, "message": "已添加矩形碰撞体：%s" % body.name}


## 插入正交 TileMapLayer（视觉层 collision_enabled=false 或实心碰撞层带整格矩形碰撞 TileSet 骨架）。
static func add_tile_layer(
	edited_root: Node,
	undo_redo: Variant,
	solid: bool = false,
	tile_size: int = 16
) -> Dictionary:
	var root_err := _validate_room_root(edited_root)
	if not root_err.is_empty():
		return {"ok": false, "message": root_err}
	var target_parent := _resolve_group_parent(edited_root, "TileLayers")
	var layer := TileMapLayer.new()
	layer.name = _unique_child_name(target_parent, "WallsLayer" if solid else "GroundLayer")
	layer.collision_enabled = solid
	layer.tile_set = _make_starter_tileset(tile_size, solid)
	_commit_add_subtree(edited_root, target_parent, layer, [layer], "添加碰撞瓦片层" if solid else "添加视觉瓦片层", undo_redo)
	return {"ok": true, "node": layer, "message": "已添加瓦片图层：%s（可直接使用 Godot 原生 TileMap 笔刷绘制）" % layer.name}


static func _make_starter_tileset(tile_size: int, solid: bool) -> TileSet:
	var ts := TileSet.new()
	ts.tile_size = Vector2i(tile_size, tile_size)
	if solid:
		ts.add_physics_layer(0)
	var img := Image.create(tile_size * 2, tile_size, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.28, 0.34, 0.44, 1.0) if solid else Color(0.18, 0.28, 0.24, 1.0))
	var atlas := TileSetAtlasSource.new()
	atlas.texture = ImageTexture.create_from_image(img)
	atlas.texture_region_size = Vector2i(tile_size, tile_size)
	ts.add_source(atlas, 0)
	var half := float(tile_size) * 0.5
	var poly := PackedVector2Array([Vector2(-half, -half), Vector2(half, -half), Vector2(half, half), Vector2(-half, half)])
	for gx in range(2):
		var coords := Vector2i(gx, 0)
		atlas.create_tile(coords)
		if solid:
			var td := atlas.get_tile_data(coords, 0)
			td.add_collision_polygon(0)
			td.set_collision_polygon_points(0, 0, poly)
	return ts


static func _make_rect_collision_shape(box_size: Vector2) -> CollisionShape2D:
	var cs := CollisionShape2D.new()
	cs.name = "CollisionShape2D"
	var rect := RectangleShape2D.new()
	rect.size = box_size
	cs.shape = rect
	return cs


static func _resolve_group_parent(edited_root: Node, group_name: String) -> Node:
	var existing := edited_root.get_node_or_null(group_name)
	if existing != null and existing.get_class() == "Node2D":
		return existing
	return edited_root


static func _validate_room_root(edited_root: Node) -> String:
	if edited_root == null or not is_instance_valid(edited_root):
		return "请先在 Godot 编辑器中打开一个玩家房间场景（.tscn）。"
	if edited_root.get_class() != "Node2D":
		return "当前打开的场景根节点类型为 %s，玩家房间根节点必须为普通 Node2D（或 RoomSettings）。" % edited_root.get_class()
	return ""


static func _unique_child_name(parent: Node, base_name: String) -> String:
	if parent.get_node_or_null(base_name) == null:
		return base_name
	var idx := 2
	while parent.get_node_or_null("%s_%d" % [base_name, idx]) != null:
		idx += 1
	return "%s_%d" % [base_name, idx]


static func _commit_add_subtree(
	edited_root: Node,
	parent: Node,
	subtree_root: Node,
	owned_nodes: Array[Node],
	action_name: String,
	undo_redo: Variant
) -> void:
	if undo_redo != null and undo_redo.has_method("create_action"):
		undo_redo.create_action(action_name, UndoRedo.MERGE_DISABLE, edited_root)
		undo_redo.add_do_method(parent, &"add_child", subtree_root, true)
		for n in owned_nodes:
			undo_redo.add_do_property(n, &"owner", edited_root)
		undo_redo.add_do_reference(subtree_root)
		undo_redo.add_undo_method(parent, &"remove_child", subtree_root)
		undo_redo.commit_action()
		return
	# 无头单测或非编辑器上下文直接挂载并设 owner
	parent.add_child(subtree_root, true)
	for n in owned_nodes:
		n.owner = edited_root


static func _assign_owner_recursive(node: Node, owner_node: Node) -> void:
	for ch in node.get_children():
		ch.owner = owner_node
		_assign_owner_recursive(ch, owner_node)
