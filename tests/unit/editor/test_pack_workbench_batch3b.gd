# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## Step 5D 批 3B 无头测试套件（覆盖验收一至验收四与四项设计纠偏）：
## - 验收一：TileMapLayer 发现、节点元数据 atlas_resource_id 优先于房间映射（含显式空串）、碰撞提示诚实性、
##   改名/失效键迁移、手工映射、跨房活动场景不一致保护、显式清除元数据、房间 BGM 与无图集回退，及导出+运行期重建一致性；
## - 验收二：ContentBundle 挂载、四类 5B 立即合法可编译起步模板、已有 .tres 挂入（不改原 ID）、included_bundles 只读发现、
##   NPC/宝箱/遭遇区域/出口四类日常快捷关联、多房复用、移除引用保留磁盘文件；
## - 验收三：ActionCallResource 参数助手与 EditorInspectorPlugin 作用域严格隔离（完整快照/旧版部分快照单动作 Schema/
##   缺 Schema/有效无参/未开放/无快照/错误快照/可选参数省略 vs falsy 显式启用/标量+复杂参数共存/切动作旧键清理/内置 Kind 保护/
##   Quest/Dialogue/Encounter 内嵌资源/无关第一方资源零干扰）；
## - 验收四与资源包：防抖窗口内挂入外部 Quest -> 立刻编辑内嵌动作 -> 立刻导出不丢修改、移除外部资源防误命中、高频标量编辑零全图扫描、
##   插件禁用保护包内工作台修改而不覆写共享/包外资源、resourcepack 全扩展名原样打包与覆写联动。

const _PanelScript := preload("res://addons/starweave/editor/pack_workbench_panel.gd")
const _StateScript := preload("res://addons/starweave/editor/pack_workbench_state.gd")
const _PresetsScript := preload("res://addons/starweave/editor/pack_node_presets.gd")
const _ActionParamsScript := preload("res://addons/starweave/editor/workbench_action_params.gd")
const _ActionInspectorScript := preload("res://addons/starweave/editor/workbench_action_inspector.gd")
const _RecoveryScript := preload("res://addons/starweave/editor/pack_workbench_recovery.gd")

var _temp_dirs: Array[String] = []
var _seq: int = 0


func after_each() -> void:
	for d in _temp_dirs:
		_remove_tree(d)
	_temp_dirs.clear()


func test_acc1_tile_layer_atlas_priority_collision_honesty_mismatch_and_runtime_rebuild() -> void:
	var tmp := _make_temp_dir("b3b_acc1_tiles")
	var proj_path := tmp.path_join("tile_pack.tres")
	var room_a_path := tmp.path_join("room_a.tscn")
	var room_b_path := tmp.path_join("room_b.tscn")
	var out_zip := tmp.path_join("tile_pack.zip")

	var cur_root: Array = [null]
	var panel := _create_panel(cur_root)

	assert_true(bool(panel.create_project_from_inputs(proj_path, "tile_p", "瓦片验证包", "datapack")["ok"]))
	assert_true(bool(panel.create_and_register_room("tile_p:room_a", "瓦片室 A", room_a_path)["ok"]))
	assert_true(bool(panel.create_and_register_room("tile_p:room_b", "瓦片室 B", room_b_path)["ok"]))

	# 切回 room_a 构建：Ground（视觉层）、Walls（带真实物理层碰撞瓦片）、FakeSolid（开启 collision_enabled 但无物理层）
	panel.rooms_tab.room_list.select(0)
	panel.rooms_tab.room_list.item_selected.emit(0)
	panel.rooms_tab.open_room_btn.pressed.emit()
	var root_a := cur_root[0] as Node2D
	assert_eq(root_a.scene_file_path, room_a_path)

	var tl_parent := root_a.get_node("TileLayers")
	var img := Image.create(32, 16, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.2, 0.7, 0.4, 1.0))
	var tex := ImageTexture.create_from_image(img)

	# 视觉层 Ground
	var ts_vis := TileSet.new()
	ts_vis.tile_size = Vector2i(16, 16)
	var src_vis := TileSetAtlasSource.new()
	src_vis.texture = tex
	src_vis.texture_region_size = Vector2i(16, 16)
	ts_vis.add_source(src_vis, 0)
	src_vis.create_tile(Vector2i(0, 0))
	var ground_tl := TileMapLayer.new()
	ground_tl.name = "Ground"
	ground_tl.collision_enabled = false
	ground_tl.tile_set = ts_vis
	ground_tl.set_cell(Vector2i(1, 1), 0, Vector2i(0, 0))
	tl_parent.add_child(ground_tl)
	ground_tl.owner = root_a

	# 真实碰撞层 Walls
	var ts_col := TileSet.new()
	ts_col.tile_size = Vector2i(16, 16)
	ts_col.add_physics_layer()
	ts_col.set_physics_layer_collision_layer(0, 1)
	var src_col := TileSetAtlasSource.new()
	src_col.texture = tex
	src_col.texture_region_size = Vector2i(16, 16)
	ts_col.add_source(src_col, 0)
	src_col.create_tile(Vector2i(1, 0))
	var td := src_col.get_tile_data(Vector2i(1, 0), 0)
	td.add_collision_polygon(0)
	td.set_collision_polygon_points(0, 0, PackedVector2Array([Vector2(-8, -8), Vector2(8, -8), Vector2(8, 8), Vector2(-8, 8)]))
	var walls_tl := TileMapLayer.new()
	walls_tl.name = "Walls"
	walls_tl.collision_enabled = true
	walls_tl.tile_set = ts_col
	walls_tl.set_cell(Vector2i(2, 2), 0, Vector2i(1, 0))
	tl_parent.add_child(walls_tl)
	walls_tl.owner = root_a

	# 开启 collision_enabled 但 TileSet 无物理层的图层 FakeSolid -> 工作台不得把其绝对标为实心
	var fake_tl := TileMapLayer.new()
	fake_tl.name = "FakeSolid"
	fake_tl.collision_enabled = true
	fake_tl.tile_set = ts_vis
	tl_parent.add_child(fake_tl)
	fake_tl.owner = root_a

	# 设置房间映射与房间 BGM
	panel.rooms_tab.room_bgm_option.select(panel.rooms_tab.room_bgm_option.item_count - 1)
	panel.rooms_tab.room_bgm_option.item_selected.emit(panel.rooms_tab.room_bgm_option.selected)
	panel.rooms_tab.room_bgm_custom_edit.text = "rp_tile:bgm/hall"
	assert_true(bool(panel.apply_room_form_changes()["ok"]))
	assert_eq(String(panel.state.get_room_entries()[0].get("bgm_resource_id", "")), "rp_tile:bgm/hall")

	assert_true(bool(panel.state.update_room_tile_atlases(0, {"Ground": "rp_tile:tiles/ground", "ManualExtra": "rp_tile:tiles/extra"})["ok"]))
	panel.rooms_tab.refresh_tile_layer_inspection(panel.state, root_a, false)
	var insp1: Dictionary = panel.rooms_tab.get_last_tile_inspection()
	assert_eq(String(insp1["source"]), "live_scene")
	var by_name1 := _index_layers_by_name(insp1["layers"] as Array)
	assert_eq(String(by_name1["Ground"]["effective_source"]), "room_map")
	assert_eq(String(by_name1["Ground"]["effective_atlas"]), "rp_tile:tiles/ground")
	assert_eq(String(by_name1["Walls"]["effective_source"]), "none", "未配置映射时走无图集回退")
	assert_true(String(by_name1["Walls"]["collision_hint"]).contains("取决于实际绘制瓦片"), "碰撞层不得对最终实心作绝对保证")
	assert_true(String(by_name1["FakeSolid"]["collision_hint"]).contains("无有效物理层"), "无物理层的图层必须诚实提示")

	# 1. 节点元数据 atlas_resource_id 优先于房间映射（且工作台绝不静默改写节点元数据）
	ground_tl.set_meta("atlas_resource_id", "rp_tile:tiles/meta_wins")
	panel.rooms_tab.refresh_tile_layer_inspection(panel.state, root_a, false)
	var by_name2 := _index_layers_by_name(panel.rooms_tab.get_last_tile_inspection()["layers"] as Array)
	assert_eq(String(by_name2["Ground"]["effective_source"]), "meta")
	assert_eq(String(by_name2["Ground"]["effective_atlas"]), "rp_tile:tiles/meta_wins")
	# 更新房间映射不得覆盖节点元数据
	panel.rooms_tab.tile_layer_name_edit.text = "Ground"
	panel.rooms_tab.tile_atlas_option.select(panel.rooms_tab.tile_atlas_option.item_count - 1)
	panel.rooms_tab.tile_atlas_custom_edit.text = "rp_tile:tiles/room_changed"
	panel.rooms_tab.apply_tile_atlas_btn.pressed.emit()
	assert_eq(String(ground_tl.get_meta("atlas_resource_id")), "rp_tile:tiles/meta_wins", "更新房间映射绝不得静默改写节点元数据")
	# 核验与 PackExporter 提取 100% 一致
	var ext_meta := PackExporter.extract_room_from_scene(root_a, panel.state.get_room_entries()[0])
	assert_true(bool(ext_meta["ok"]))
	var ext_layers1 := _index_exported_layers(ext_meta["room"] as Dictionary)
	assert_eq(String(ext_layers1["Ground"]["atlas_resource_id"]), "rp_tile:tiles/meta_wins")

	# 2. 节点元数据显式设为空字符串 "" -> 仍优先于非空房间映射（与 PackExporter 一致）
	ground_tl.set_meta("atlas_resource_id", "")
	panel.rooms_tab.refresh_tile_layer_inspection(panel.state, root_a, false)
	var by_name3 := _index_layers_by_name(panel.rooms_tab.get_last_tile_inspection()["layers"] as Array)
	assert_eq(String(by_name3["Ground"]["effective_source"]), "meta_empty")
	assert_eq(String(by_name3["Ground"]["effective_atlas"]), "")
	var ext_empty_meta := PackExporter.extract_room_from_scene(root_a, panel.state.get_room_entries()[0])
	assert_eq(String(_index_exported_layers(ext_empty_meta["room"] as Dictionary)["Ground"]["atlas_resource_id"]), "")

	# 保存当前 room_a 以便切走后验证磁盘只读视图与跨房防错位保护
	var ps_a := PackedScene.new()
	ps_a.pack(root_a)
	assert_error_code(ResourceSaver.save(ps_a, room_a_path), OK)

	# 3. 切到 room_b，但房间列表仍选 room_a -> 读取磁盘只读、禁用清除元数据按钮、直接调用拒绝且不误改 room_b
	panel.rooms_tab.room_list.select(1)
	panel.rooms_tab.room_list.item_selected.emit(1)
	panel.rooms_tab.open_room_btn.pressed.emit()
	assert_eq((cur_root[0] as Node).scene_file_path, room_b_path)
	panel.rooms_tab.room_list.select(0)
	panel.rooms_tab.room_list.item_selected.emit(0)
	var insp_mismatch: Dictionary = panel.rooms_tab.get_last_tile_inspection()
	assert_eq(String(insp_mismatch["source"]), "saved_disk", "活动场景不匹配时必须从磁盘只读读取所选房间")
	assert_true(panel.rooms_tab.clear_layer_meta_btn.disabled, "活动场景不匹配时必须禁用清除节点元数据按钮")
	var blocked_clear: Dictionary = panel.clear_layer_meta_atlas_for_active_room("TileLayers/Ground")
	assert_false(bool(blocked_clear["ok"]))
	assert_eq(String(blocked_clear.get("code", "")), "ACTIVE_SCENE_MISMATCH")

	# 4. 切回 room_a 后显式清除节点元数据 -> 生效来源切回 room_map
	panel.rooms_tab.open_room_btn.pressed.emit()
	root_a = cur_root[0] as Node2D
	assert_false(panel.rooms_tab.clear_layer_meta_btn.disabled)
	var cleared_res: Dictionary = panel.clear_layer_meta_atlas_for_active_room("TileLayers/Ground")
	assert_true(bool(cleared_res["ok"]) and bool(cleared_res["changed"]))
	assert_false(root_a.get_node("TileLayers/Ground").has_meta(&"atlas_resource_id"))
	var by_name4 := _index_layers_by_name(panel.rooms_tab.get_last_tile_inspection()["layers"] as Array)
	assert_eq(String(by_name4["Ground"]["effective_source"]), "room_map")
	assert_eq(String(by_name4["Ground"]["effective_atlas"]), "rp_tile:tiles/room_changed")

	# 5. 图层改名（Ground -> MainFloor）-> 未匹配列表列出 Ground 与 ManualExtra -> 迁移到 MainFloor 并删掉无效键
	root_a.get_node("TileLayers/Ground").name = "MainFloor"
	panel.rooms_tab.refresh_tile_layer_inspection(panel.state, root_a, false)
	var unmatched_arr: Array = panel.rooms_tab.get_last_tile_inspection()["unmatched_mappings"]
	assert_eq(unmatched_arr.size(), 2, "未匹配列表应包含改名前的 Ground 与手工映射 ManualExtra")
	# 选中 Ground 映射与 MainFloor 图层执行迁移
	var g_u_idx := -1
	for i in range(unmatched_arr.size()):
		if String((unmatched_arr[i] as Dictionary)["layer_name"]) == "Ground":
			g_u_idx = i
	assert_true(g_u_idx >= 0)
	panel.rooms_tab.tile_layer_list.select(0)
	panel.rooms_tab.tile_layer_list.item_selected.emit(0)
	panel.rooms_tab.unmatched_atlas_list.select(g_u_idx)
	panel.rooms_tab.unmatched_atlas_list.item_selected.emit(g_u_idx)
	panel.rooms_tab.remap_unmatched_btn.pressed.emit()
	var after_remap := panel.state.get_room_entries()[0]["tile_layer_atlases"] as Dictionary
	assert_false(after_remap.has("Ground"), "迁移后原失效键 Ground 应移除")
	assert_eq(String(after_remap.get("MainFloor", "")), "rp_tile:tiles/room_changed")
	assert_eq(String(after_remap.get("ManualExtra", "")), "rp_tile:tiles/extra", "手工维护映射应保持不动")

	# 6. 正式导出 ZIP 并经 PackLoader + DataRoomBuilder 实际重建房间验证一致性
	var ps_a2 := PackedScene.new()
	ps_a2.pack(root_a)
	assert_error_code(ResourceSaver.save(ps_a2, room_a_path), OK)
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))
	var exp_zip := PackExporter.export_pack_to_zip(panel.state.project_resource, out_zip)
	assert_true(bool(exp_zip["ok"]), "含瓦片映射与 BGM 的房间导出应通过：" + str(exp_zip["diagnostics"]))

	var loaded := PackLoader.new().load_packs("0.1.0", {}, {}, PackedStringArray([out_zip]))
	assert_true(loaded.ok)
	var room_def := loaded.registry.get_entry("rooms", "tile_p:room_a")
	assert_eq(String(room_def.get("bgm_resource_id", "")), "rp_tile:bgm/hall")
	var built := DataRoomBuilder.build_room_scene(room_def, loaded.registry)
	assert_true(bool(built["ok"]), "DataRoomBuilder 应能无图集回退并重建带物理碰撞的房间：" + str(built["diagnostics"]))
	var built_root := (built["scene"] as PackedScene).instantiate() as Node2D
	assert_true(built_root.get_node_or_null("TileLayers/MainFloor") != null)
	assert_true(built_root.get_node_or_null("TileLayers/Walls") != null)
	var rebuilt_walls := built_root.get_node("TileLayers/Walls") as TileMapLayer
	assert_true(rebuilt_walls.collision_enabled, "真实碰撞瓦片层重建后必须保留碰撞能力")
	built_root.free()

	_cleanup_panel(panel, cur_root)


func test_acc2_content_bundle_four_templates_existing_reuse_associations_and_ref_removal() -> void:
	var tmp := _make_temp_dir("b3b_acc2_content")
	var proj_path := tmp.path_join("adv_pack.tres")
	var bundle_path := tmp.path_join("content_bundle.tres")
	var sub_bundle_path := tmp.path_join("sub_bundle.tres")
	var existing_override_item_path := tmp.path_join("override_herb.tres")
	var sub_dlg_path := tmp.path_join("sub_npc_dlg.tres")
	var room1_path := tmp.path_join("hall.tscn")
	var room2_path := tmp.path_join("sanctum.tscn")

	# 准备已有外部资源（合法覆写 ID base:herb，验证挂入时绝不改写原 ID）与 included_bundles 子包
	var herb_ov := ItemResource.new()
	herb_ov.id = "base:herb"
	herb_ov.display_name = "星草药"
	assert_error_code(ResourceSaver.save(herb_ov, existing_override_item_path), OK)

	var sub_dlg := DeclarativeDialogueResource.new()
	sub_dlg.id = "adv:sub_guide"
	var sn0 := DialogueNodeResource.new()
	sn0.node_id = "start"
	sn0.text = "来自子内容束的对白。"
	sn0.next_node_id = "END"
	sub_dlg.nodes = [sn0]
	assert_error_code(ResourceSaver.save(sub_dlg, sub_dlg_path), OK)

	var sub_bundle := ContentBundleResource.new()
	sub_bundle.dialogues = [ResourceLoader.load(sub_dlg_path)]
	assert_error_code(ResourceSaver.save(sub_bundle, sub_bundle_path), OK)

	var cur_root: Array = [null]
	var selected_nodes: Array = [[]]
	var panel := _create_panel(cur_root, selected_nodes)

	assert_true(bool(panel.create_project_from_inputs(proj_path, "adv", "内容冒险包", "datapack")["ok"]))
	assert_true(bool(panel.create_and_attach_content_bundle(bundle_path)["ok"]))

	# 挂载一个 included_bundles 子内容束，验证只读发现且绝不扁平化
	var root_bundle := panel.state.get_content_bundle() as ContentBundleResource
	root_bundle.included_bundles = [ResourceLoader.load(sub_bundle_path)]
	panel.state.refresh_resource_watches()

	# 1. 一键新建 4 类 5B 起步模板，确认自动带前缀且直接通过 ContentBundleResource.compile() 零错误编译！
	var item_path := tmp.path_join("content/items/key.tres")
	var dlg_path := tmp.path_join("content/dialogues/healer.tres")
	var quest_path := tmp.path_join("content/quests/trial.tres")
	var enc_path := tmp.path_join("content/encounters/sentinel.tres")

	var mk_item := panel.create_and_register_content_resource("items", "", "圣殿钥匙", item_path)
	var mk_dlg := panel.create_and_register_content_resource("dialogues", "", "守林人", dlg_path)
	var mk_quest := panel.create_and_register_content_resource("quests", "", "密林试炼", quest_path)
	var mk_enc := panel.create_and_register_content_resource("encounters", "", "石像守卫", enc_path)
	for r in [mk_item, mk_dlg, mk_quest, mk_enc]:
		assert_true(bool(r["ok"]), "新建 5B 起步模板应成功：" + str(r))
		assert_true(String(r["id"]).begins_with("adv:"), "未手填 ID 时应自动带本包前缀：" + str(r["id"]))

	var compiled := root_bundle.compile()
	assert_true(compiled.ok, "四类起步模板应立即合法可编译：" + str(compiled.diagnostics))
	assert_true((compiled.base_definitions["items"] as Dictionary).has(String(mk_item["id"])))
	assert_true((compiled.base_definitions["dialogues"] as Dictionary).has(String(mk_dlg["id"])))
	assert_true((compiled.base_definitions["dialogues"] as Dictionary).has("adv:sub_guide"))
	assert_true((compiled.base_definitions["quests"] as Dictionary).has(String(mk_quest["id"])))
	assert_true((compiled.base_definitions["encounters"] as Dictionary).has(String(mk_enc["id"])))

	# 2. 挂入已有外部 .tres（覆写 ID base:herb）：原 ID 不得被强行改名
	var reg_ov := panel.register_existing_content_resource("items", existing_override_item_path)
	assert_true(bool(reg_ov["ok"]))
	assert_eq(String(reg_ov["id"]), "base:herb", "挂入已有资源绝不得改写原 ID")
	assert_eq(root_bundle.included_bundles.size(), 1, "只读扫描与登记绝不得扁平化 included_bundles")

	# 3. 两个房间 + 全部 4 类地图对象快捷关联（NPC 对话 / 宝箱物品 / 遭遇区域 / 出口房间与实测出生点）+ 跨房复用
	var manifest := PackCapabilityManifest.new()
	manifest.allowed_battle_modes = PackedStringArray(["", "duel"])
	manifest.open_writable_items = PackedStringArray(["base:herb"])
	var snap_p := tmp.path_join("snap_acc2.json")
	_write_text(snap_p, JSON.stringify(manifest.export_creator_snapshot("0.1.0", {})))
	assert_true(bool(panel.load_snapshot_file(snap_p)["ok"]))

	assert_true(bool(panel.create_and_register_room("adv:hall", "外厅", room1_path)["ok"]))
	assert_true(bool(panel.create_and_register_room("adv:sanctum", "内殿", room2_path)["ok"]))
	# 在 sanctum 新增一个名为 north_spawn 的出生点并保存
	var r2_root := cur_root[0] as Node2D
	assert_true(bool(_PresetsScript.add_spawn_point(r2_root, null, Vector2(120, 80), "north_spawn")["ok"]))
	var r2_ps := PackedScene.new()
	r2_ps.pack(r2_root)
	assert_error_code(ResourceSaver.save(r2_ps, room2_path), OK)

	# 切回 hall 添加 NPC、宝箱、遭遇区域、传送门并用 content_tab 快捷关联
	panel.rooms_tab.room_list.select(0)
	panel.rooms_tab.room_list.item_selected.emit(0)
	panel.rooms_tab.open_room_btn.pressed.emit()
	var r1_root := cur_root[0] as Node2D

	var npc_node := _PresetsScript.add_npc_interactable(r1_root, null, "adv")["node"] as Node
	var chest_node := _PresetsScript.add_pickup_chest_preset(r1_root, null, "adv")["node"] as Node
	var zone_node := _PresetsScript.add_encounter_zone(r1_root, null, "adv")["node"] as Node
	var portal_node := _PresetsScript.add_map_portal(r1_root, null)["node"] as Node

	# 3a) NPC <-> 子内容束对话 adv:sub_guide（验证子包发现直接可用于快捷关联）
	selected_nodes[0] = [npc_node]
	panel.on_selection_changed()
	assert_true(panel.content_tab.assoc_interactable_box.visible)
	_select_option_by_meta(panel.content_tab.npc_dialogue_option, "adv:sub_guide")
	assert_true(bool(panel.content_tab.apply_npc_dialogue_association()["ok"]))
	assert_eq(String(npc_node.get("dialogue_id")), "adv:sub_guide")

	# 3b) 宝箱 <-> 本包物品（且完整保留原有 pickup_flag 与 pickup_text）
	var orig_flag := String((chest_node.get("extra_payload") as Dictionary).get("pickup_flag", ""))
	selected_nodes[0] = [chest_node]
	panel.on_selection_changed()
	_select_option_by_meta(panel.content_tab.chest_item_option, String(mk_item["id"]))
	assert_true(bool(panel.content_tab.apply_chest_item_association()["ok"]))
	var chest_ex := chest_node.get("extra_payload") as Dictionary
	assert_eq(String(chest_ex.get("pickup_item_id", "")), String(mk_item["id"]))
	assert_eq(String(chest_ex.get("pickup_flag", "")), orig_flag, "关联拾取物品必须保留既有 pickup_flag 等字段")

	# 3c) 遭遇区域 <-> 本包遭遇 + 开放 duel 玩法
	selected_nodes[0] = [zone_node]
	panel.on_selection_changed()
	assert_true(panel.content_tab.assoc_encounter_box.visible)
	_select_option_by_meta(panel.content_tab.zone_encounter_option, String(mk_enc["id"]))
	_select_option_by_meta(panel.content_tab.zone_battle_mode_option, "duel")
	assert_true(bool(panel.content_tab.apply_encounter_zone_association()["ok"]))
	assert_eq(String(zone_node.get("encounter_id")), String(mk_enc["id"]))
	assert_eq(String(zone_node.get("battle_mode_id")), "duel")

	# 3d) 地图出口 <-> 本包房间 adv:sanctum + 实测发现出生点 north_spawn
	selected_nodes[0] = [portal_node]
	panel.on_selection_changed()
	assert_true(panel.content_tab.assoc_portal_box.visible)
	_select_option_by_meta(panel.content_tab.portal_map_option, "adv:sanctum")
	panel.content_tab.portal_map_option.item_selected.emit(panel.content_tab.portal_map_option.selected)
	assert_true(_has_option_meta(panel.content_tab.portal_entry_option, "north_spawn"), "选择本包房间后必须可靠发现 Entries/north_spawn 出生点")
	_select_option_by_meta(panel.content_tab.portal_entry_option, "north_spawn")
	assert_true(bool(panel.content_tab.apply_portal_target_association()["ok"]))
	assert_eq(String(portal_node.get("target_map_id")), "adv:sanctum")
	assert_eq(String(portal_node.get("target_entry_id")), "north_spawn")

	# 4. 移除引用（保留磁盘原文件）+ 保存并重开工程验证持久化
	var rm_res := panel.remove_content_resource_ref("items", 1) # 移除 base:herb 引用
	assert_true(bool(rm_res["ok"]))
	assert_true(FileAccess.file_exists(existing_override_item_path), "移除引用绝不得删除磁盘 .tres 文件")
	assert_eq(root_bundle.items.size(), 1)
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))

	var panel2 := _create_panel(cur_root)
	assert_true(bool(panel2.open_project_file(proj_path)["ok"]))
	var cat2: Dictionary = panel2.state.collect_bundle_content_catalog()
	assert_eq((cat2["items"] as Array).size(), 1)
	assert_eq((cat2["dialogues"] as Array).size(), 2, "重开工程后主包 + included_bundles 子包对话均应完整恢复")
	assert_eq((cat2["quests"] as Array).size(), 1)
	assert_eq((cat2["encounters"] as Array).size(), 1)

	panel2.shutdown()
	panel2.free()
	_cleanup_panel(panel, cur_root)


func test_acc3_action_param_helper_complete_partial_optional_complex_switch_and_scope_isolation() -> void:
	var tmp := _make_temp_dir("b3b_acc3_actions")
	var proj_path := tmp.path_join("act_pack.tres")
	var bundle_path := tmp.path_join("bundle.tres")
	var quest_path := tmp.path_join("q_emb.tres")
	var dlg_path := tmp.path_join("d_emb.tres")
	var enc_path := tmp.path_join("e_emb.tres")
	var unrelated_fp_act_path := tmp.path_join("first_party_action.tres")

	# 构建 3 类资源中的内嵌 ActionCallResource（Quest / Dialogue / Encounter）以及 1 份无关第一方动作资源
	var q_act := ActionCallResource.new()
	q_act.kind = ActionCallResource.Kind.CUSTOM
	q_act.custom_action_name = "sandbox_heal_party"
	q_act.custom_params = {"amount": 4}
	var q_rule := QuestRuleResource.new()
	q_rule.rule_id = "r_heal"
	q_rule.from_stage = "s0"
	q_rule.event_id = "act_p:ev"
	q_rule.to_stage = "s1"
	q_rule.actions = [q_act]
	var quest := QuestResource.new()
	quest.id = "act_p:q1"
	quest.initial_stage = "s0"
	quest.stages = PackedStringArray(["s0", "s1"])
	quest.rules = [q_rule]
	assert_error_code(ResourceSaver.save(quest, quest_path), OK)

	var d_act := ActionCallResource.new()
	d_act.kind = ActionCallResource.Kind.ADD_ITEM
	d_act.item_id = "base:herb"
	d_act.amount = 2
	var d_node := DialogueNodeResource.new()
	d_node.node_id = "start"
	d_node.text = "收下药草。"
	d_node.next_node_id = "END"
	d_node.actions = [d_act]
	var dlg := DeclarativeDialogueResource.new()
	dlg.id = "act_p:d1"
	dlg.nodes = [d_node]
	assert_error_code(ResourceSaver.save(dlg, dlg_path), OK)

	var e_act := ActionCallResource.new()
	e_act.kind = ActionCallResource.Kind.CUSTOM
	e_act.custom_action_name = "rich_act"
	e_act.custom_params = {"count": 3, "meta": {"keep": "yes"}, "items_arr": [1, 2], "any_v": {"nested": true}}
	var foe := EnemyResource.new()
	foe.id = "foe1"
	foe.display_name = "木偶"
	var enc := EncounterResource.new()
	enc.id = "act_p:e1"
	enc.enemies = [foe]
	enc.reward_actions = [e_act]
	assert_error_code(ResourceSaver.save(enc, enc_path), OK)

	var fp_act := ActionCallResource.new()
	fp_act.kind = ActionCallResource.Kind.CUSTOM
	fp_act.custom_action_name = "first_party_secret_fx"
	assert_error_code(ResourceSaver.save(fp_act, unrelated_fp_act_path), OK)

	var bundle := ContentBundleResource.new()
	bundle.quests = [ResourceLoader.load(quest_path)]
	bundle.dialogues = [ResourceLoader.load(dlg_path)]
	bundle.encounters = [ResourceLoader.load(enc_path)]
	assert_error_code(ResourceSaver.save(bundle, bundle_path), OK)

	var cur_root: Array = [null]
	var panel := _create_panel(cur_root)
	assert_true(bool(panel.create_project_from_inputs(proj_path, "act_p", "动作助手测试", "datapack")["ok"]))
	assert_true(bool(panel.attach_existing_content_bundle(bundle_path)["ok"]))

	# 准备完整快照、旧版部分快照（含 sandbox_heal_party 但缺 mystery_open）与损坏快照
	var cat := ActionCatalog.new()
	cat.register_builtin_actions()
	cat.register_action("sandbox_heal_party", {"amount": {"type": "int", "required": true}}, func(_w: WorldState, _p: Dictionary) -> Error: return OK)
	cat.register_action("sandbox_ping", {}, func(_w: WorldState, _p: Dictionary) -> Error: return OK)
	cat.register_action("rich_act", {
		"flag": {"type": "bool", "required": false},
		"count": {"type": "int", "required": true},
		"ratio": {"type": "float", "required": false},
		"tag": {"type": "string", "required": false},
		"meta": {"type": "dict", "required": false},
		"items_arr": {"type": "array", "required": false},
		"any_v": {"type": "any_json", "required": false},
	}, func(_w: WorldState, _p: Dictionary) -> Error: return OK)

	var manifest := PackCapabilityManifest.new()
	manifest.allowed_action_names = PackedStringArray(["set_flag", "clear_flag", "add_item", "remove_item", "set_room_value", "sandbox_heal_party", "sandbox_ping", "rich_act"])
	manifest.open_writable_items = PackedStringArray(["base:herb", "currency:gold"])
	var full_snap_p := tmp.path_join("snap_full.json")
	_write_text(full_snap_p, JSON.stringify(manifest.export_creator_snapshot("0.1.0", cat)))

	var part_manifest := PackCapabilityManifest.new()
	part_manifest.allowed_action_names = PackedStringArray(["set_flag", "sandbox_heal_party", "mystery_open"])
	var part_snap_p := tmp.path_join("snap_partial.json")
	_write_text(part_snap_p, JSON.stringify(part_manifest.export_creator_snapshot("0.1.0", {
		"sandbox_heal_party": {"amount": {"type": "int", "required": true}},
	})))

	# 1. 无快照状态 -> no_snapshot
	var loaded_q := (panel.state.get_content_bundle().get("quests") as Array)[0] as Resource
	var live_q_act := ((loaded_q.get("rules") as Array)[0] as Resource).get("actions")[0] as Resource
	var loaded_d := (panel.state.get_content_bundle().get("dialogues") as Array)[0] as Resource
	var live_d_act := ((loaded_d.get("nodes") as Array)[0] as Resource).get("actions")[0] as Resource
	var loaded_e := (panel.state.get_content_bundle().get("encounters") as Array)[0] as Resource
	var live_e_act := (loaded_e.get("reward_actions") as Array)[0] as Resource
	var live_fp_act := ResourceLoader.load(unrelated_fp_act_path) as Resource

	# 2. 作用域严格隔离：三类包内内嵌 ActionCallResource 均命中；无关第一方 ActionCallResource 绝不命中！
	assert_true(_ActionInspectorScript.can_handle_action(panel, live_q_act), "Quest 内嵌 ActionCallResource 必须命中检查器插件")
	assert_true(_ActionInspectorScript.can_handle_action(panel, live_d_act), "Dialogue 内嵌 ActionCallResource 必须命中检查器插件")
	assert_true(_ActionInspectorScript.can_handle_action(panel, live_e_act), "Encounter 内嵌 ActionCallResource 必须命中检查器插件")
	assert_false(_ActionInspectorScript.can_handle_action(panel, live_fp_act), "无关第一方 ActionCallResource 绝不得被当前包检查器插件命中")

	var helper: _ActionParamsScript = _ActionParamsScript.new()
	helper.bind_target(live_q_act, panel.state, null)
	assert_eq(String(helper.get_last_assist_info()["status"]), "no_snapshot")

	# 3. 旧版部分快照（action_schemas_complete=false）-> 对已有 Schema 的 sandbox_heal_party 依然完整启用辅助！
	assert_true(bool(panel.load_snapshot_file(part_snap_p)["ok"]))
	assert_false(panel.state.snapshot_manifest.is_snapshot_action_schemas_complete())
	var info_part_heal: Dictionary = panel.state.get_action_param_assist_info("sandbox_heal_party")
	assert_eq(String(info_part_heal["status"]), "schema_ready", "旧版部分快照中有 Schema 的动作不得被一刀切禁用")
	var info_part_miss: Dictionary = panel.state.get_action_param_assist_info("mystery_open")
	assert_eq(String(info_part_miss["status"]), "schema_missing", "允许但缺 Schema 的动作必须明确区分")
	var info_part_unauth: Dictionary = panel.state.get_action_param_assist_info("forbidden_x")
	assert_eq(String(info_part_unauth["status"]), "unauthorized", "未开放动作必须明确报 unauthorized")

	# 用部分快照辅助把 sandbox_heal_party 的 amount 改成 8 并应用
	helper.bind_target(live_q_act, panel.state, null)
	var amt_ed := (helper.get_field_widget_map()["amount"]["editor"]) as LineEdit
	amt_ed.text = "8"
	assert_true(bool(helper.apply_custom_action_changes()["ok"]))
	assert_eq(int((live_q_act.get("custom_params") as Dictionary)["amount"]), 8)

	# 4. 完整快照：可选参数省略 vs 显式启用 falsy 值（false / 0.0 / ""）+ 保留复杂参数（dict/array/any_json）
	assert_true(bool(panel.load_snapshot_file(full_snap_p)["ok"]))
	helper.bind_target(live_e_act, panel.state, null)
	var fw: Dictionary = helper.get_field_widget_map()
	assert_true(fw.has("flag") and fw.has("count") and fw.has("ratio") and fw.has("tag"))
	assert_false(fw.has("meta") or fw.has("items_arr") or fw.has("any_v"), "复杂参数应交由原生检查器编辑")

	# 未勾选可选参数 ratio -> 提交时应省略 ratio；勾选可选 flag=false 与 tag="" -> 必须显式写入 falsy 值！
	(fw["flag"]["enable_check"] as CheckBox).button_pressed = true
	(fw["flag"]["editor"] as CheckBox).button_pressed = false
	(fw["count"]["editor"] as LineEdit).text = "12"
	(fw["ratio"]["enable_check"] as CheckBox).button_pressed = false
	(fw["tag"]["enable_check"] as CheckBox).button_pressed = true
	(fw["tag"]["editor"] as LineEdit).text = ""
	assert_true(bool(helper.apply_custom_action_changes()["ok"]))
	var p_after := live_e_act.get("custom_params") as Dictionary
	assert_true(p_after.has("flag") and p_after["flag"] == false, "显式启用的可选 bool=false 必须写入")
	assert_eq(int(p_after["count"]), 12)
	assert_false(p_after.has("ratio"), "未启用的可选参数必须省略")
	assert_true(p_after.has("tag") and String(p_after["tag"]) == "", "显式启用的可选 string=\"\" 必须写入")
	assert_eq(p_after["meta"], {"keep": "yes"}, "应用标量时必须完整保留 dict 复杂参数")
	assert_eq(p_after["items_arr"], [1, 2], "应用标量时必须完整保留 array 复杂参数")
	assert_eq(p_after["any_v"], {"nested": true}, "应用标量时必须完整保留 any_json 复杂参数")

	# 5. 切换动作至有效无参动作 sandbox_ping -> 检测并提示全部旧键，取消清理保留旧键，勾选清理清空旧键
	_select_option_by_meta(helper.action_name_option, "sandbox_ping")
	helper.action_name_option.item_selected.emit(helper.action_name_option.selected)
	assert_true(bool(helper.get_last_assist_info()["is_zero_arg"]), "sandbox_ping 必须识别为有效无参动作")
	assert_true(helper.stale_keys_label.visible and helper.clean_stale_keys_check.visible)
	helper.clean_stale_keys_check.button_pressed = false
	assert_true(bool(helper.apply_custom_action_changes()["ok"]))
	assert_true((live_e_act.get("custom_params") as Dictionary).has("count"), "取消清理开关时应保留旧键")
	helper.clean_stale_keys_check.button_pressed = true
	assert_true(bool(helper.apply_custom_action_changes()["ok"]))
	assert_true((live_e_act.get("custom_params") as Dictionary).is_empty(), "勾选清理开关后无参动作旧键应安全清空")

	# 6. 内置 ActionCallResource.Kind 保护（绝不悄悄转成 CUSTOM，且 ADD_ITEM 支持快捷选物品保留 Kind 与 amount）
	helper.bind_target(live_d_act, panel.state, null)
	assert_true(helper.builtin_item_box.visible)
	assert_false(helper.custom_box.visible)
	assert_eq(int(live_d_act.get("kind")), int(ActionCallResource.Kind.ADD_ITEM))
	_select_option_by_meta(helper.builtin_item_option, "currency:gold")
	assert_true(bool(helper.apply_builtin_item_id()["ok"]))
	assert_eq(int(live_d_act.get("kind")), int(ActionCallResource.Kind.ADD_ITEM), "快捷关联物品绝不得破坏内置 ADD_ITEM Kind")
	assert_eq(int(live_d_act.get("amount")), 2)
	assert_eq(String(live_d_act.get("item_id")), "currency:gold")

	# 7. 损坏快照 -> status == snapshot_error 且禁用应用，绝不静默降级
	var bad_snap := tmp.path_join("bad_snap.json")
	_write_text(bad_snap, "{bad")
	assert_false(bool(panel.load_snapshot_file(bad_snap)["ok"]))
	helper.bind_target(live_q_act, panel.state, null)
	assert_eq(String(helper.get_last_assist_info()["status"]), "snapshot_error")
	assert_true(helper.apply_custom_btn.disabled)

	helper.free()
	_cleanup_panel(panel, cur_root)


func test_acc4_continuous_edit_mid_debounce_save_export_resourcepack_and_disable_boundary() -> void:
	var tmp := _make_temp_dir("b3b_acc4_perf_rp")
	var proj_dir := tmp.path_join("my_pack_dir")
	var ext_dir := tmp.path_join("outside_shared")
	DirAccess.make_dir_recursive_absolute(proj_dir)
	DirAccess.make_dir_recursive_absolute(ext_dir)

	var proj_path := proj_dir.path_join("pack.tres")
	var bundle_path := proj_dir.path_join("content_bundle.tres")
	var quest_path := proj_dir.path_join("quest_late.tres")
	var room_path := proj_dir.path_join("hall.tscn")
	var outside_item_path := ext_dir.path_join("shared_ext_item.tres")
	var out_zip := tmp.path_join("acc4_out.zip")

	# 准备外部任务（含内嵌 ActionCallResource）与包外共享物品
	var q_act := ActionCallResource.new()
	q_act.kind = ActionCallResource.Kind.CUSTOM
	q_act.custom_action_name = "sandbox_heal_party"
	q_act.custom_params = {"amount": 2}
	var q_rule := QuestRuleResource.new()
	q_rule.rule_id = "r1"
	q_rule.from_stage = "s0"
	q_rule.event_id = "p_deb:ev"
	q_rule.to_stage = "s1"
	q_rule.actions = [q_act]
	var q_res := QuestResource.new()
	q_res.id = "p_deb:q_late"
	q_res.initial_stage = "s0"
	q_res.stages = PackedStringArray(["s0", "s1"])
	q_res.rules = [q_rule]
	assert_error_code(ResourceSaver.save(q_res, quest_path), OK)

	var out_it := ItemResource.new()
	out_it.id = "p_deb:shared_gem"
	out_it.display_name = "包外共享原名"
	assert_error_code(ResourceSaver.save(out_it, outside_item_path), OK)

	var cur_root: Array = [null]
	var panel := _create_panel(cur_root)
	assert_true(bool(panel.create_project_from_inputs(proj_path, "p_deb", "防抖与边界测试", "datapack")["ok"]))
	assert_true(bool(panel.create_and_register_room("p_deb:hall", "厅", room_path)["ok"]))
	assert_true(bool(panel.create_and_attach_content_bundle(bundle_path)["ok"]))
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))

	# 1. 纠偏四黄金竞态测试：直接经检查器挂入外部 QuestResource（触发防抖待刷新）-> 0ms 不等防抖立刻改内嵌动作 -> 0ms 立刻导出！
	var live_bundle := panel.state.get_content_bundle() as ContentBundleResource
	var loaded_q := ResourceLoader.load(quest_path) as QuestResource
	var q_arr: Array[QuestResource] = [loaded_q]
	live_bundle.set("quests", q_arr)
	panel.on_inspector_property_edited(live_bundle, "quests")
	assert_true(panel._watch_refresh_pending, "拓扑变更应调度监听刷新防抖")

	# 在防抖尚未到期时立刻编辑内嵌 ActionCallResource！
	var live_emb_act := loaded_q.rules[0].actions[0]
	live_emb_act.set("custom_params", {"amount": 9})
	panel.on_inspector_property_edited(live_emb_act, "custom_params")

	# 在防抖仍未到期时立刻点击导出并确认保存！
	panel.export_format_option.select(1)
	panel.export_output_edit.text = out_zip
	var exp_step := panel.request_export()
	assert_eq(String(exp_step.get("awaiting", "")), "save_confirm")
	var plan := exp_step["save_plan"] as Dictionary
	assert_true((plan["dirty_external_resources"] as Array).has(quest_path), "防抖未到期时新挂任务的内嵌动作修改必须已标脏并纳入保存计划")
	panel.save_confirm_dialog.confirmed.emit()
	panel.no_snapshot_confirm_dialog.confirmed.emit()
	assert_true(_poll_panel_until_idle(panel, 10000))
	assert_true(panel.state.last_result_ok, "导出应成功：" + panel.status_label.text)

	var zr := ZIPReader.new()
	assert_error_code(zr.open(out_zip), OK)
	var q_json := zr.read_file("data/quests/p_deb__q_late.json").get_string_from_utf8()
	zr.close()
	assert_true(q_json.contains("\"amount\":9") or q_json.contains("\"amount\": 9"), "防抖未到期直接导出必须落盘并导出最新动作参数 amount=9")

	# 2. 高频标量编辑零全图扫描 + 过期横幅即时同步（绝不防抖脏状态与过期提示）
	panel.flush_pending_watch_refresh()
	var gc_before: int = panel.state.graph_collect_count
	var wr_before: int = panel.state.watch_refresh_count
	assert_false(panel.stale_banner_label.visible)
	for i in range(30):
		loaded_q.set("display_name", "标题_%d" % i)
		panel.on_inspector_property_edited(loaded_q, "display_name")
	assert_eq(panel.state.graph_collect_count, gc_before, "已监听资源的标量属性连续编辑应零次全图收集")
	assert_eq(panel.state.watch_refresh_count, wr_before, "标量属性连续编辑不应触发监听全量重建")
	assert_true(panel.stale_banner_label.visible, "修改后过期提示必须立刻同步亮起")

	# 3. 防抖窗口内移除外部资源后再编辑已移除资源 -> 绝不误命中当前工程！
	var empty_q: Array[QuestResource] = []
	live_bundle.set("quests", empty_q)
	panel.on_inspector_property_edited(live_bundle, "quests")
	assert_true(panel._watch_refresh_pending)
	panel.state.mark_resource_path_saved(quest_path)
	loaded_q.set("display_name", "已移除后的编辑")
	panel.on_inspector_property_edited(loaded_q, "display_name")
	assert_false(panel.state.get_dirty_resource_paths().has(quest_path), "防抖窗口内移除外部资源后编辑它绝不得误标脏为当前工程资源")

	# 4. 插件禁用边界（方案 B）：默认关闭外部自动保存 -> 不覆盖磁盘原件而写入隔离恢复副本；
	#    显式开启本工程授权后 -> 自动原子落盘工作台修改的关联外部资源，而无关检查器修改的包外资源仍绝不覆写！
	var rec_dir := tmp.path_join("acc4_rec")
	panel.state.recovery_dir_override = rec_dir
	assert_false(panel.is_auto_save_workbench_ext_on_disable_enabled(), "方案 B 默认必须关闭禁用时自动保存关联外部资源")
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))
	var local_item_path := proj_dir.path_join("content/items/local_gem.tres")
	assert_true(bool(panel.create_and_register_content_resource("items", "p_deb:local_gem", "本地宝石", local_item_path)["ok"]))
	var reg_ext := panel.register_existing_content_resource("items", outside_item_path)
	assert_true(bool(reg_ext["ok"]))
	assert_true(String(reg_ext.get("shared_notice", "")).contains("共享资源提示"))
	var loaded_out := ResourceLoader.load(outside_item_path) as Resource
	loaded_out.set("display_name", "包外共享内存中未存改动")
	panel.on_inspector_property_edited(loaded_out, "display_name")

	# 4a) 默认关闭：不改动磁盘 content_bundle.tres，改为写入隔离恢复副本；包外检查器改动跳过不覆写
	var dis_def: Dictionary = panel.prepare_for_plugin_disable()
	assert_true(bool(dis_def["ok"]))
	assert_eq((dis_def["saved_workbench_resources"] as Array).size(), 0, "默认关闭自动保存时绝不得未经授权覆写外部资源原件")
	assert_true((dis_def["ext_backups_written"] as Array).has(bundle_path), "默认关闭时必须将工作台修改的内容束写入隔离恢复副本")
	assert_true((dis_def["skipped_other_dirty"] as Array).has(outside_item_path), "无关检查器修改必须列入 skipped_other_dirty 且不覆写")
	assert_true(FileAccess.get_file_as_string(outside_item_path).contains("包外共享原名"))
	var disk_bundle_def := ResourceLoader.load(bundle_path, "", ResourceLoader.CACHE_MODE_IGNORE) as ContentBundleResource
	assert_eq(disk_bundle_def.items.size(), 0, "默认关闭时磁盘 content_bundle.tres 应保持原状")

	# 4b) 显式开启本工程授权后禁用：自动保存工作台修改的 content_bundle.tres，仍跳过无关检查器修改的 outside_item_path
	panel.state.clear_pending_recovery(proj_path)
	panel.set_auto_save_workbench_ext_on_disable(true)
	var dis_opt: Dictionary = panel.prepare_for_plugin_disable()
	assert_true(bool(dis_opt["ok"]))
	assert_true((dis_opt["saved_workbench_resources"] as Array).has(bundle_path), "显式授权后应自动保存工作台修改的 content_bundle.tres")
	assert_true((dis_opt["skipped_other_dirty"] as Array).has(outside_item_path), "即使开启工作台外部资源自动保存，无关检查器修改仍绝不覆写")
	assert_true(FileAccess.get_file_as_string(outside_item_path).contains("包外共享原名"), "包外共享资源磁盘必须保持原状")
	var disk_bundle := ResourceLoader.load(bundle_path, "", ResourceLoader.CACHE_MODE_IGNORE) as ContentBundleResource
	assert_eq(disk_bundle.items.size(), 2, "显式授权后 content_bundle.tres 的登记改动必须已持久化")

	# 5. resourcepack 完整流程（全白名单扩展名原样字节 + SVG 加载器提示 + 覆写联动与移除默认保留）
	var rp_path := tmp.path_join("my_rp.tres")
	var rp_zip := tmp.path_join("my_rp.zip")
	var png_p := tmp.path_join("atlas.png")
	var svg_p := tmp.path_join("icon.svg")
	var ttf_p := tmp.path_join("font.ttf")
	var arr_json_p := tmp.path_join("strings.json")
	var img_rp := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	img_rp.fill(Color(0.8, 0.3, 0.2, 1.0))
	assert_error_code(img_rp.save_png(png_p), OK)
	_write_text(svg_p, "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\"></svg>")
	_write_text(ttf_p, "DUMMY_FONT_BYTES_OK")
	_write_text(arr_json_p, "[{\"k\":\"v\"}, 42]")

	assert_true(bool(panel.save_external_data_from_editor()["ok"]))
	assert_true(bool(panel.create_project_from_inputs(rp_path, "my_rp", "外观资源包", "resourcepack")["ok"]))
	assert_eq(panel.state.get_pack_kind(), "resourcepack")
	var svg_cls: Dictionary = _StateScript.classify_asset_extension(svg_p)
	assert_true(bool(svg_cls["allowed"]) and not bool(svg_cls["default_texture_ok"]), "SVG 应允许打包但明确提示默认贴图加载器不解码")

	assert_true(bool(panel.state.set_resource_file("my_rp:tiles/atlas", png_p, true)["ok"]))
	assert_true(bool(panel.state.set_resource_file("my_rp:ui/icon", svg_p, true)["ok"]))
	assert_true(bool(panel.state.set_resource_file("my_rp:fonts/main", ttf_p, true)["ok"]))
	assert_true(bool(panel.state.set_resource_file("my_rp:i18n/list", arr_json_p, true)["ok"]))
	# 覆盖外部开放槽位自动加入 declared_overrides
	var ov_set := panel.state.set_resource_file("base:tiles/village", png_p, true)
	assert_true(bool(ov_set["ok"]) and bool(ov_set["override_added"]))
	assert_true(panel.state.get_declared_overrides().has("base:tiles/village"))
	# 默认移除映射保留 declared_overrides；显式勾选才摘除
	assert_true(bool(panel.state.remove_resource_file("base:tiles/village", false)["ok"]))
	assert_true(panel.state.get_declared_overrides().has("base:tiles/village"), "默认移除映射不得擅自删除用户声明的 declared_overrides")
	assert_true(bool(panel.state.set_resource_file("base:tiles/village", png_p, true)["ok"]))
	assert_true(bool(panel.state.remove_resource_file("base:tiles/village", true)["ok"]))
	assert_false(panel.state.get_declared_overrides().has("base:tiles/village"), "显式勾选移除覆写声明时应同步摘除")

	assert_true(bool(panel.save_external_data_from_editor()["ok"]))
	var rp_exp := PackExporter.export_pack_to_zip(panel.state.project_resource, rp_zip)
	assert_true(bool(rp_exp["ok"]), "含 png/svg/ttf/数组json 的 resourcepack 导出应成功：" + str(rp_exp["diagnostics"]))
	var rp_loaded := PackLoader.new().load_packs("0.1.0", {}, {}, PackedStringArray([rp_zip]))
	assert_true(rp_loaded.ok)
	assert_eq(rp_loaded.registry.get_resource_bytes("my_rp:ui/icon").get_string_from_utf8(), FileAccess.get_file_as_string(svg_p))
	assert_eq(rp_loaded.registry.get_resource_bytes("my_rp:fonts/main").get_string_from_utf8(), "DUMMY_FONT_BYTES_OK")
	assert_eq(rp_loaded.registry.get_resource_bytes("my_rp:i18n/list").get_string_from_utf8(), "[{\"k\":\"v\"}, 42]")

	_cleanup_panel(panel, cur_root)


func test_r1_review_regressions_root_dir_guard_stale_inspector_changed_signal_and_float_precision() -> void:
	var tmp := _make_temp_dir("b3b_r1_reg")
	var dir_a := tmp.path_join("pack_a")
	var dir_b := tmp.path_join("pack_b")
	DirAccess.make_dir_recursive_absolute(dir_a)
	DirAccess.make_dir_recursive_absolute(dir_b)

	var proj_a_path := dir_a.path_join("pack.tres")
	var proj_b_path := dir_b.path_join("pack.tres")
	var bundle_a_path := dir_a.path_join("bundle_a.tres")
	var quest_a_path := dir_a.path_join("quest_a.tres")
	var wall_path := dir_a.path_join("wall_detached.tres")
	var room_a_path := dir_a.path_join("room_a.tscn")

	# 1. R1 Blocking #1: 根目录工程（res://my_pack.tres）绝不得将整个 res:// 当作包独占子目录！
	var st_root: _StateScript = _StateScript.new()
	var root_proj_str := "res://%s.tres" % "my_pack"
	var other_bundle_str := "res://%s/content_bundle.tres" % "other_pack"
	st_root.project_path = root_proj_str
	st_root.project_resource = PackProjectResource.new()
	assert_false(st_root.is_path_inside_project_dir(other_bundle_str), "res:// 根目录工程绝不得将其他子目录判定为本包独占")
	assert_true(st_root.is_resource_potentially_shared(other_bundle_str), "res:// 根目录工程挂入任何 res:// 外部资源必须判定为潜在共享并保护不覆写")
	assert_false(_StateScript._is_valid_scoped_id("Bad:Upper"), "Non-Blocking #1: _is_valid_scoped_id 必须与 AuthoringCompileResult 对齐拒绝大写")
	assert_true(_StateScript._is_valid_scoped_id("good_ns:sub/item_1"))

	# 准备包 A（含带两位小数 float 参数的动作资源与独立外部 RectangleShape2D）与包 B
	var q_act := ActionCallResource.new()
	q_act.kind = ActionCallResource.Kind.CUSTOM
	q_act.custom_action_name = "float_act"
	q_act.custom_params = {"ratio": 0.25, "count": 3}
	var q_rule := QuestRuleResource.new()
	q_rule.rule_id = "r_f"
	q_rule.from_stage = "s0"
	q_rule.event_id = "pa:ev"
	q_rule.to_stage = "s1"
	q_rule.actions = [q_act]
	var q_res := QuestResource.new()
	q_res.id = "pa:q_f"
	q_res.initial_stage = "s0"
	q_res.stages = PackedStringArray(["s0", "s1"])
	q_res.rules = [q_rule]
	assert_error_code(ResourceSaver.save(q_res, quest_a_path), OK)

	var bundle_a := ContentBundleResource.new()
	bundle_a.quests = [ResourceLoader.load(quest_a_path)]
	assert_error_code(ResourceSaver.save(bundle_a, bundle_a_path), OK)

	var wall_shape := RectangleShape2D.new()
	wall_shape.size = Vector2(32.0, 16.0)
	assert_error_code(ResourceSaver.save(wall_shape, wall_path), OK)

	var cat := ActionCatalog.new()
	cat.register_builtin_actions()
	cat.register_action("float_act", {
		"ratio": {"type": "float", "required": true},
		"count": {"type": "int", "required": true},
	}, func(_w: WorldState, _p: Dictionary) -> Error: return OK)
	var manifest := PackCapabilityManifest.new()
	manifest.allowed_action_names = PackedStringArray(["set_flag", "float_act"])
	var snap_ok := tmp.path_join("snap_f.json")
	_write_text(snap_ok, JSON.stringify(manifest.export_creator_snapshot("0.1.0", cat)))
	var snap_bad := tmp.path_join("snap_bad.json")
	_write_text(snap_bad, "{broken")

	var cur_root: Array = [null]
	var panel := _create_panel(cur_root)
	assert_true(panel.new_proj_path_edit.text.begins_with("res://packs/"), "默认新建包工程路径应位于独立子目录而非 res:// 根")
	assert_true(bool(panel.create_project_from_inputs(proj_a_path, "pa", "包 A", "datapack")["ok"]))
	assert_true(bool(panel.attach_existing_content_bundle(bundle_a_path)["ok"]))
	assert_true(bool(panel.create_and_register_room("pa:r1", "房 A", room_a_path)["ok"]))
	assert_true(bool(panel.load_snapshot_file(snap_ok)["ok"]))
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))

	# 2. R1 Blocking #4: float 两位小数（0.25 -> 修改同动作 count=5 后 ratio 必须无损保持 0.25，并能写入 1.375）
	var loaded_qa := (panel.state.get_content_bundle().get("quests") as Array)[0] as Resource
	var live_act_a := ((loaded_qa.get("rules") as Array)[0] as Resource).get("actions")[0] as Resource
	var helper: _ActionParamsScript = _ActionParamsScript.new()
	helper.bind_target(live_act_a, panel.state, null)
	var fw := helper.get_field_widget_map()
	var ratio_sb := fw["ratio"]["editor"] as SpinBox
	var count_ed := fw["count"]["editor"] as LineEdit
	assert_true(absf(ratio_sb.value - 0.25) < 0.0001, "绑定 0.25 浮点数绝不得被 step=0.1 静默舍入，实际=%f" % ratio_sb.value)
	count_ed.text = "5"
	assert_true(bool(helper.apply_custom_action_changes()["ok"]))
	assert_true(absf(float((live_act_a.get("custom_params") as Dictionary)["ratio"]) - 0.25) < 0.0001, "修改同动作其他字段绝不得篡改既有 0.25 浮点值")
	ratio_sb = helper.get_field_widget_map()["ratio"]["editor"] as SpinBox
	ratio_sb.value = 1.375
	assert_true(bool(helper.apply_custom_action_changes()["ok"]))
	assert_true(absf(float((live_act_a.get("custom_params") as Dictionary)["ratio"]) - 1.375) < 0.0001, "应支持任意多位小数 1.375 无损写入")

	# 3. R1 Blocking #2a: 已挂载的 Inspector helper 在 Dock 载入损坏快照后点击应用 -> 必须实时 Fail-Closed 拒绝！
	assert_false(bool(panel.load_snapshot_file(snap_bad)["ok"]))
	var blocked_by_err: Dictionary = helper.apply_custom_action_changes()
	assert_false(bool(blocked_by_err["ok"]), "Dock 载入损坏快照后，旧挂载的 Inspector helper 必须实时阻断应用")
	assert_eq(String(blocked_by_err.get("code", "")), "SNAPSHOT_ERROR")

	# 4. R1 Blocking #2b: 切到包 B 后，旧挂载的包 A helper 点击应用与回调均必须拒绝，绝不污染包 B 保存计划！
	assert_true(bool(panel.load_snapshot_file(snap_ok)["ok"]))
	helper.bind_target(live_act_a, panel.state, null)
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))
	assert_true(bool(panel.create_project_from_inputs(proj_b_path, "pb", "包 B", "datapack")["ok"]))
	assert_eq(panel.state.project_path, proj_b_path)

	var cross_apply: Dictionary = helper.apply_custom_action_changes()
	assert_false(bool(cross_apply["ok"]), "切换至包 B 后，旧包 A 的 Inspector helper 必须拒绝应用")
	assert_eq(String(cross_apply.get("code", "")), "OUT_OF_ACTIVE_PACK")
	# 即使外部直接调用 on_workbench_action_applied(live_act_a)，也不得将 pack_a/quest_a.tres 写入包 B 脏表！
	panel.on_workbench_action_applied(live_act_a, "越界尝试")
	var plan_b := panel.state.build_save_confirmation_plan(PackedStringArray())
	assert_false((plan_b["all_external_order"] as Array).has(quest_a_path), "包 B 保存计划绝不得纳入无关包 A 的 quest_a.tres")
	assert_false((plan_b["dirty_external_resources"] as Array).has(quest_a_path))

	# 5. R1 Blocking #3: 防抖窗口内移除发出真实 Resource.changed 信号的外部 RectangleShape2D -> 再改其 size 绝不得误标脏或置过期！
	assert_true(bool(panel.open_project_file(proj_a_path)["ok"]))
	panel.rooms_tab.open_room_btn.pressed.emit()
	var root_a := cur_root[0] as Node2D
	var sb_w := StaticBody2D.new()
	sb_w.name = "DetachedWall"
	var cs_w := CollisionShape2D.new()
	cs_w.name = "CollisionShape2D"
	var loaded_wall := ResourceLoader.load(wall_path) as RectangleShape2D
	cs_w.shape = loaded_wall
	sb_w.add_child(cs_w)
	root_a.get_node("Solids").add_child(sb_w)
	sb_w.owner = root_a
	cs_w.owner = root_a
	panel.state.refresh_resource_watches(root_a)
	assert_true(panel.state.is_watched_resource_instance(loaded_wall), "wall_detached.tres 应已被挂载监听")
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))
	panel.state.record_job_result("validate", true, "", [], panel.state.content_revision)

	# 清除 CollisionShape2D.shape 触发防抖窗口（旧 wall.changed 尚未断开），清理当前场景产生的修订以孤立检验 wall.changed
	cs_w.shape = null
	panel.on_inspector_property_edited(cs_w, "shape")
	assert_true(panel._watch_refresh_pending and panel.state.watch_refresh_deferred)
	var rev_after_detach: int = panel.state.content_revision
	panel.state.record_job_result("validate", true, "", [], rev_after_detach)
	# 在防抖窗口内修改已移除的 RectangleShape2D.size（必然触发 C++ Resource.changed 信号！）
	loaded_wall.size = Vector2(99.0, 16.0)
	assert_false(panel.state.get_dirty_resource_paths(root_a).has(wall_path), "防抖窗口内已移除资源发出 Resource.changed 绝不得被永久误标脏")
	assert_false(panel.state.results_stale, "防抖窗口内已移除资源发出 Resource.changed 绝不得误置结果过期")
	assert_eq(panel.state.content_revision, rev_after_detach)

	# 6. R2 Blocking #1: 移除带外部 RectangleShape2D 的房间（或更换 scene_path）后必须同步解绑监听，
	#    之后在稳态修改该 shape（触发真实 Resource.changed）绝不得永久越界标脏或纳入保存计划！
	cs_w.shape = loaded_wall
	panel.state.refresh_resource_watches(root_a)
	assert_true(panel.state.is_watched_resource_instance(loaded_wall))
	assert_true(bool(panel.state.remove_room_entry(0)["ok"]))
	assert_false(panel.state.is_watched_resource_instance(loaded_wall), "移除房间后必须立刻解除该房间外部资源的 changed 监听")
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))
	var rev_after_rm_room: int = panel.state.content_revision
	panel.state.record_job_result("validate", true, "", [], rev_after_rm_room)
	loaded_wall.size = Vector2(144.0, 24.0)
	assert_false(panel.state.get_dirty_resource_paths(root_a).has(wall_path), "移除房间后修改旧房间外部资源绝不得越界标脏")
	assert_false(panel.state.results_stale)
	var plan_after_rm := panel.state.build_save_confirmation_plan(PackedStringArray(), root_a)
	assert_false((plan_after_rm["all_external_order"] as Array).has(wall_path), "已移出房间引用的外部资源绝不得进入后续保存确认清单")

	# 7. R2 Non-Blocking #2: 陈旧助手在检查器将 kind 改回内置 SET_FLAG 后点击自定义应用必须拒绝而不覆盖内置 Kind
	assert_true(bool(panel.load_snapshot_file(snap_ok)["ok"]))
	helper.bind_target(live_act_a, panel.state, null)
	live_act_a.set("kind", ActionCallResource.Kind.SET_FLAG)
	var kind_guard_res: Dictionary = helper.apply_custom_action_changes()
	assert_false(bool(kind_guard_res["ok"]))
	assert_eq(String(kind_guard_res.get("code", "")), "KIND_CHANGED_TO_BUILTIN")
	assert_eq(int(live_act_a.get("kind")), int(ActionCallResource.Kind.SET_FLAG))

	helper.free()
	_cleanup_panel(panel, cur_root)


func test_conv_issue1_option_b_external_recovery_shared_bundle_write_fail_and_embedded() -> void:
	var tmp := _make_temp_dir("b3b_conv_issue1")
	var rec_dir := tmp.path_join("rec_store")
	var dir_a := tmp.path_join("pack_a")
	var dir_b := tmp.path_join("pack_b")
	DirAccess.make_dir_recursive_absolute(dir_a)
	DirAccess.make_dir_recursive_absolute(dir_b)

	var proj_a := dir_a.path_join("pack_a.tres")
	var proj_b := dir_b.path_join("pack_b.tres")
	var shared_bundle := dir_a.path_join("shared_bundle.tres")
	var shared_cond_path := tmp.path_join("shared_cond.tres")
	var quest_a_path := dir_a.path_join("quest_a.tres")
	var item1_path := dir_a.path_join("item_one.tres")
	var item2_path := dir_a.path_join("item_two.tres")
	var shared_wall_path := tmp.path_join("shared_wall.tres")

	# 准备带外链共享条件 + 内嵌 ActionCallResource 的 QuestResource 与无关共享墙体
	var s_cond := ConditionResource.new()
	s_cond.kind = ConditionResource.Kind.FLAG_EQUALS
	s_cond.flag_id = "pa:ready"
	assert_error_code(ResourceSaver.save(s_cond, shared_cond_path), OK)

	var emb_act := ActionCallResource.new()
	emb_act.kind = ActionCallResource.Kind.CUSTOM
	emb_act.custom_action_name = "sandbox_heal_party"
	emb_act.custom_params = {"amount": 4}
	var q_rule := QuestRuleResource.new()
	q_rule.rule_id = "r1"
	q_rule.from_stage = "s0"
	q_rule.event_id = "pa:ev"
	q_rule.to_stage = "s1"
	q_rule.condition = ResourceLoader.load(shared_cond_path)
	q_rule.actions = [emb_act]
	var q_res := QuestResource.new()
	q_res.id = "pa:q1"
	q_res.initial_stage = "s0"
	q_res.stages = PackedStringArray(["s0", "s1"])
	q_res.rules = [q_rule]
	assert_error_code(ResourceSaver.save(q_res, quest_a_path), OK)

	var wall := RectangleShape2D.new()
	wall.size = Vector2(32.0, 16.0)
	assert_error_code(ResourceSaver.save(wall, shared_wall_path), OK)

	var cat := ActionCatalog.new()
	cat.register_builtin_actions()
	cat.register_action("sandbox_heal_party", {"amount": {"type": "int", "required": true}}, func(_w: WorldState, _p: Dictionary) -> Error: return OK)
	var manifest := PackCapabilityManifest.new()
	manifest.allowed_action_names = PackedStringArray(["set_flag", "sandbox_heal_party"])
	var snap_path := tmp.path_join("snap_i1.json")
	_write_text(snap_path, JSON.stringify(manifest.export_creator_snapshot("0.1.0", cat)))

	var cur_root: Array = [null]
	var panel := _create_panel(cur_root)
	panel.state.recovery_dir_override = rec_dir

	# 1. 工程 A 与工程 B 均挂载位于目录 A 内的同一个共享内容束 C，建立干净磁盘基线
	assert_true(bool(panel.create_project_from_inputs(proj_a, "pa", "包 A", "datapack")["ok"]))
	assert_true(bool(panel.create_and_attach_content_bundle(shared_bundle)["ok"]))
	assert_true(bool(panel.register_existing_content_resource("quests", quest_a_path)["ok"]))
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))

	assert_true(bool(panel.create_project_from_inputs(proj_b, "pb", "包 B", "datapack")["ok"]))
	assert_true(bool(panel.attach_existing_content_bundle(shared_bundle)["ok"]))
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))

	# 切回工程 A（默认自动保存为关闭），新建并登记 item1 到共享内容束 C，并用助手修改内嵌动作 amount=9
	assert_true(bool(panel.open_project_file(proj_a)["ok"]))
	assert_true(bool(panel.load_snapshot_file(snap_path)["ok"]))
	assert_false(panel.is_auto_save_workbench_ext_on_disable_enabled(), "默认关闭禁用自动保存外部资源")
	assert_true(bool(panel.create_and_register_content_resource("items", "pa:gem", "宝石", item1_path)["ok"]))

	var live_q := (panel.state.get_content_bundle().get("quests") as Array)[0] as QuestResource
	var live_act := live_q.rules[0].actions[0]
	var helper: _ActionParamsScript = _ActionParamsScript.new()
	helper.bind_target(live_act, panel.state, null)
	(helper.get_field_widget_map()["amount"]["editor"] as LineEdit).text = "9"
	assert_true(bool(helper.apply_custom_action_changes()["ok"]))
	panel.on_workbench_action_applied(live_act, "测试应用内嵌动作")
	helper.free()

	# 同步模拟无关检查器脏修改 shared_wall.tres
	var loaded_wall := ResourceLoader.load(shared_wall_path) as RectangleShape2D
	loaded_wall.size = Vector2(99.0, 16.0)
	panel.state._dirty_resource_paths[shared_wall_path] = true

	# 2. 主动禁用插件（默认 OFF）：共享内容束 C 与 quest_a 磁盘原件必须 100% 保持原样，均写入隔离恢复副本！
	var dis_a := panel.prepare_for_plugin_disable()
	assert_true(bool(dis_a["ok"]))
	assert_eq((dis_a["saved_workbench_resources"] as Array).size(), 0)
	assert_true((dis_a["ext_backups_written"] as Array).has(shared_bundle))
	assert_true((dis_a["ext_backups_written"] as Array).has(quest_a_path))
	assert_true((dis_a["skipped_other_dirty"] as Array).has(shared_wall_path))
	assert_true(FileAccess.get_file_as_string(shared_wall_path).contains("32"), "无关检查器修改绝不得被落盘")

	# 从磁盘独立验证工程 B：未受污染（items 仍为 0，quest amount 仍为 4），且打开工程 B 不弹出 A 的恢复副本！
	var disk_b_proj := ResourceLoader.load(proj_b, "", ResourceLoader.CACHE_MODE_IGNORE) as PackProjectResource
	var disk_b_bundle := ResourceLoader.load(shared_bundle, "", ResourceLoader.CACHE_MODE_IGNORE) as ContentBundleResource
	assert_eq(disk_b_proj.pack_id, "pb")
	assert_eq(disk_b_bundle.items.size(), 0, "工程 A 禁用插件（默认关闭）绝不得擅自改写共享内容束影响工程 B")
	var disk_q_before := ResourceLoader.load(quest_a_path, "", ResourceLoader.CACHE_MODE_IGNORE) as QuestResource
	assert_eq(int(disk_q_before.rules[0].actions[0].custom_params["amount"]), 4)

	panel.shutdown()
	panel.free()

	# 模拟插件重新启用前的缓存释放（清空原变量与面板引用，从磁盘以全新实例重载验证不依赖内存缓存！）
	live_q = null
	live_act = null
	disk_b_proj = null
	disk_b_bundle = null
	disk_q_before = null
	var fresh_bundle := ResourceLoader.load(shared_bundle) as ContentBundleResource
	var fresh_quest := ResourceLoader.load(quest_a_path) as QuestResource
	var live_shared_cond := ResourceLoader.load(shared_cond_path) as ConditionResource
	assert_eq(fresh_bundle.items.size(), 0)
	assert_eq(int(fresh_quest.rules[0].actions[0].custom_params["amount"]), 4)

	# 3. 新面板先打开工程 B：必须无待恢复副本；再打开工程 A：检测到恢复副本 -> 测试「稍后处理」不被普通保存误清 -> 再确认「恢复并保存」！
	var panel2 := _create_panel(cur_root)
	panel2.state.recovery_dir_override = rec_dir
	assert_true(bool(panel2.open_project_file(proj_b)["ok"]))
	assert_false(panel2.has_pending_recovery(), "工程 B 不得看到工程 A 的隔离恢复副本")

	assert_true(bool(panel2.open_project_file(proj_a)["ok"]))
	assert_true(panel2.has_pending_recovery(), "重开工程 A 必须检测到外部资源隔离恢复副本")
	panel2.recovery_confirm_dialog.canceled.emit() # 稍后处理
	assert_true(bool(panel2.state.save_external_resources([shared_bundle], {shared_bundle: fresh_bundle})["ok"]))
	assert_false(panel2.state.get_pending_recovery_info(proj_a).is_empty(), "稍后处理期间保存磁盘版本绝不得误清恢复副本")

	# 确认恢复并保存：核验原位还原保持共享对象身份、外链 shared_cond 不被复制、无备份路径残留且全部落盘！
	var rec_apply := panel2.apply_pending_recovery()
	assert_true(bool(rec_apply["ok"]) and bool(rec_apply["saved"]), "恢复并保存应全部成功：" + str(rec_apply))
	assert_false(panel2.has_pending_recovery())
	assert_true(panel2.state.get_content_bundle() == fresh_bundle, "恢复必须原位更新活 ContentBundle 实例，不替换对象身份")
	assert_eq(fresh_bundle.items.size(), 1)
	assert_eq(String(fresh_bundle.items[0].id), "pa:gem")
	assert_true(fresh_bundle.quests[0] == fresh_quest, "外链 QuestResource 共享身份必须保持一致")
	assert_eq(int(fresh_quest.rules[0].actions[0].custom_params["amount"]), 9, "内嵌动作参数必须精确恢复为 9")
	assert_true(fresh_quest.rules[0].condition == live_shared_cond, "外链共享 ConditionResource 身份必须保持同一对象，绝不克隆")
	var saved_q_text := FileAccess.get_file_as_string(quest_a_path)
	assert_false(saved_q_text.contains("rec_store"), "恢复保存后的 quest.tres 绝不得引用临时恢复目录路径")
	assert_true(saved_q_text.contains("shared_cond.tres"), "恢复保存后的 quest.tres 必须保留外链 shared_cond.tres")

	# 4. 显式按工程授权（方案 B 勾选开启）+ 布局配置往返 + 只读写入失败自动回退恢复副本 -> 修复权限后恢复成功！
	panel2.set_auto_save_workbench_ext_on_disable(true, proj_a)
	assert_true(panel2.is_auto_save_workbench_ext_on_disable_enabled(proj_a))
	assert_false(panel2.is_auto_save_workbench_ext_on_disable_enabled(proj_b), "授权必须严格按包工程独立，不得串到工程 B")
	var layout_snap := panel2.export_layout_state()
	var panel3 := _create_panel(cur_root)
	panel3.state.recovery_dir_override = rec_dir
	panel3.import_layout_state(layout_snap)
	assert_true(panel3.is_auto_save_workbench_ext_on_disable_enabled(proj_a), "布局导入后应还原工程 A 的显式授权")
	assert_false(panel3.is_auto_save_workbench_ext_on_disable_enabled(proj_b))

	# 在工程 A 新增 item2，然后把 shared_bundle.tres 设为只读（仅 Unix），验证自动保存失败时自动回退到隔离恢复副本！
	assert_true(bool(panel3.create_and_register_content_resource("items", "pa:ring", "指环", item2_path)["ok"]))
	if _supports_posix_perms():
		assert_error_code(FileAccess.set_unix_permissions(shared_bundle, 292), OK) # 0444 只读
		var dis_fail := panel3.prepare_for_plugin_disable()
		assert_false(bool(dis_fail["ok"]), "只读写入失败应报告 ok=false")
		assert_true(bool(dis_fail["backup_written"]), "自动保存失败必须自动回退写入隔离恢复副本")
		assert_true((dis_fail["ext_backups_written"] as Array).has(shared_bundle))
		# 恢复写权限、重置内存缓存模拟插件重开 -> 恢复并保存成功，items == 2！
		assert_error_code(FileAccess.set_unix_permissions(shared_bundle, 420), OK) # 0644
		var disk_after_fail := ResourceLoader.load(shared_bundle, "", ResourceLoader.CACHE_MODE_REPLACE) as ContentBundleResource
		assert_eq(disk_after_fail.items.size(), 1, "只读写入失败时原磁盘文件必须完好保留为 1 项")
		panel3.shutdown()
		panel3.free()

		var panel4 := _create_panel(cur_root)
		panel4.state.recovery_dir_override = rec_dir
		assert_true(bool(panel4.open_project_file(proj_a)["ok"]))
		assert_true(panel4.has_pending_recovery(), "自动保存失败回退副本必须在重开时可发现")
		var rec_ok := panel4.apply_pending_recovery()
		assert_true(bool(rec_ok["ok"]) and bool(rec_ok["saved"]))
		var disk_final := ResourceLoader.load(shared_bundle, "", ResourceLoader.CACHE_MODE_IGNORE) as ContentBundleResource
		assert_eq(disk_final.items.size(), 2, "权限修复后恢复保存必须找回全部 2 项物品登记关系")
		panel4.shutdown()
		panel4.free()
	else:
		panel3.shutdown()
		panel3.free()

	panel2.shutdown()
	panel2.free()
	if cur_root[0] != null and is_instance_valid(cur_root[0]):
		(cur_root[0] as Node).free()
		cur_root[0] = null


func test_conv_issue2_safe_json_int_precision_untouched_preservation_and_mixed_params() -> void:
	var tmp := _make_temp_dir("b3b_conv_issue2")
	var proj_path := tmp.path_join("pack_int.tres")
	var bundle_path := tmp.path_join("bundle.tres")
	var quest_path := tmp.path_join("quest_int.tres")
	var snap_path := tmp.path_join("snap_int.json")

	var act := ActionCallResource.new()
	act.kind = ActionCallResource.Kind.CUSTOM
	act.custom_action_name = "seeded_reward"
	act.custom_params = {
		"amount": 1,
		"seed": 1700000000,
		"neg_big": -1700000000,
		"ratio": 0.25,
		"meta": {"keep": [1, 2, 3]},
	}
	var rule := QuestRuleResource.new()
	rule.rule_id = "r_int"
	rule.from_stage = "s0"
	rule.event_id = "pi:ev"
	rule.to_stage = "s1"
	rule.actions = [act]
	var quest := QuestResource.new()
	quest.id = "pi:q1"
	quest.initial_stage = "s0"
	quest.stages = PackedStringArray(["s0", "s1"])
	quest.rules = [rule]
	assert_error_code(ResourceSaver.save(quest, quest_path), OK)

	var bundle := ContentBundleResource.new()
	bundle.quests = [ResourceLoader.load(quest_path)]
	assert_error_code(ResourceSaver.save(bundle, bundle_path), OK)

	var cat := ActionCatalog.new()
	cat.register_builtin_actions()
	cat.register_action("seeded_reward", {
		"amount": {"type": "int", "required": true},
		"seed": {"type": "int", "required": true},
		"neg_big": {"type": "int", "required": false},
		"opt_zero": {"type": "int", "required": false},
		"ratio": {"type": "float", "required": false},
		"flag": {"type": "bool", "required": false},
		"label": {"type": "string", "required": false},
		"meta": {"type": "dict", "required": false},
	}, func(_w: WorldState, _p: Dictionary) -> Error: return OK)
	var manifest := PackCapabilityManifest.new()
	manifest.allowed_action_names = PackedStringArray(["set_flag", "seeded_reward"])
	_write_text(snap_path, JSON.stringify(manifest.export_creator_snapshot("0.1.0", cat)))

	var cur_root: Array = [null]
	var ur := UndoRedo.new()
	var panel := _create_panel(cur_root, [[]], ur)
	assert_true(bool(panel.create_project_from_inputs(proj_path, "pi", "大整数测试包", "datapack")["ok"]))
	assert_true(bool(panel.attach_existing_content_bundle(bundle_path)["ok"]))
	assert_true(bool(panel.load_snapshot_file(snap_path)["ok"]))

	var live_q := (panel.state.get_content_bundle().get("quests") as Array)[0] as QuestResource
	var live_act := live_q.rules[0].actions[0]
	var helper: _ActionParamsScript = _ActionParamsScript.new()
	helper.action_applied.connect(panel.on_workbench_action_applied)
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.add_child(helper)
	helper.bind_target(live_act, panel.state, ur)
	await tree.process_frame

	# 1. 复现问题二核心场景：原 seed=1700000000、neg_big=-1700000000，仅改 amount=8 -> 大整数 100% 原样保留！
	var fw := helper.get_field_widget_map()
	assert_eq((fw["seed"]["editor"] as LineEdit).text, "1700000000")
	assert_eq((fw["neg_big"]["editor"] as LineEdit).text, "-1700000000")
	(fw["amount"]["editor"] as LineEdit).text = "8"
	var res1 := helper.apply_custom_action_changes()
	assert_true(bool(res1["ok"]), "修改 amount 不得失败：" + str(res1))
	var p1 := live_act.custom_params
	assert_eq(int(p1["amount"]), 8)
	assert_eq(int(p1["seed"]), 1700000000, "未改动的 1700000000 绝不得被夹紧为 999999999")
	assert_eq(int(p1["neg_big"]), -1700000000)
	assert_true(absf(float(p1["ratio"]) - 0.25) < 0.0001)
	assert_eq(p1["meta"], {"keep": [1, 2, 3]})

	# 原生控件入树会格式化显示文本，未改动的合法数值仍须逐位、逐类型保留。
	for original in [1, 0.1234567890123456, 1.23456789e-11]:
		live_act.custom_params["ratio"] = original
		helper.bind_target(live_act, panel.state, ur)
		await tree.process_frame
		fw = helper.get_field_widget_map()
		(fw["amount"]["editor"] as LineEdit).text = "9"
		assert_true(bool(helper.apply_custom_action_changes()["ok"]))
		assert_eq(typeof(live_act.custom_params["ratio"]), typeof(original))
		assert_true(live_act.custom_params["ratio"] == original, "只改其他字段不能舍入已有浮点数")

	# 2. 安全 JSON 整数最大/最小精确边界 ±9007199254740991 + 混合 float/bool/string/可选 0 + 单步 Undo/Redo + 落盘重读
	fw = helper.get_field_widget_map()
	(fw["seed"]["editor"] as LineEdit).text = str(LocationRecord.MAX_SAFE_JSON_INT)
	(fw["neg_big"]["editor"] as LineEdit).text = str(LocationRecord.MIN_SAFE_JSON_INT)
	(fw["opt_zero"]["enable_check"] as CheckBox).button_pressed = true
	(fw["opt_zero"]["editor"] as LineEdit).text = "0"
	(fw["flag"]["enable_check"] as CheckBox).button_pressed = true
	(fw["flag"]["editor"] as CheckBox).button_pressed = false
	(fw["label"]["enable_check"] as CheckBox).button_pressed = true
	(fw["label"]["editor"] as LineEdit).text = ""
	var ratio_sb := fw["ratio"]["editor"] as SpinBox
	var line := ratio_sb.get_line_edit()
	line.grab_focus()
	line.edit()
	line.delete_text(0, line.text.length())
	line.insert_text_at_caret("1.375")
	assert_true(bool(helper.apply_custom_action_changes()["ok"]))

	var p2 := live_act.custom_params
	assert_eq(int(p2["seed"]), 9007199254740991, "MAX_SAFE_JSON_INT 必须逐位精确无损")
	assert_eq(int(p2["neg_big"]), -9007199254740991, "MIN_SAFE_JSON_INT 必须逐位精确无损")
	assert_true(p2.has("opt_zero") and int(p2["opt_zero"]) == 0)
	assert_true(p2.has("flag") and p2["flag"] == false)
	assert_true(p2.has("label") and String(p2["label"]) == "")
	assert_true(absf(float(p2["ratio"]) - 1.375) < 0.0001, "SpinBox LineEdit 文本输入应经 apply() 正确读取 1.375")
	assert_eq(p2["meta"], {"keep": [1, 2, 3]})

	# 保存后检查器已切走，原生历史仍须能指出内嵌动作的实际宿主文件。
	panel.state.recovery_dir_override = tmp.path_join("recovery")
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))
	assert_true(ur.has_undo())
	ur.undo()
	assert_eq(int(live_act.custom_params["seed"]), 1700000000, "单步撤销应恢复前一次参数字典")
	assert_false(live_act.custom_params.has("opt_zero"))
	assert_eq((helper.get_field_widget_map()["seed"]["editor"] as LineEdit).text, "1700000000", "撤销后检查器表单须同步实际值")
	assert_true(panel.state.get_dirty_resource_paths().has(quest_path))
	var dis := panel.prepare_for_plugin_disable()
	assert_true(dis["ext_backups_written"].has(quest_path), "撤销动作后禁用插件应保护实际宿主文件")
	panel.state.clear_pending_recovery()
	ur.redo()
	assert_eq(int(live_act.custom_params["seed"]), 9007199254740991, "单步重做应恢复边界大整数")

	# 3. 越界与非法整数（含 30 位超长串无 C++ 报错）拒绝写回且不损坏原参数
	for bad_txt in ["9007199254740992", "-9007199254740992", "999999999999999999999999999999", "12.5", "abc", ""]:
		helper.bind_target(live_act, panel.state, ur)
		(helper.get_field_widget_map()["seed"]["editor"] as LineEdit).text = bad_txt
		var bad_res := helper.apply_custom_action_changes()
		assert_false(bool(bad_res["ok"]), "非法整数 '%s' 必须被拒绝" % bad_txt)
		assert_eq(String(bad_res.get("code", "")), "INVALID_INT_PARAM")
		assert_eq(int(live_act.custom_params["seed"]), 9007199254740991, "失败校验绝不得损坏原参数")

	# 4. 保存并 CACHE_MODE_IGNORE 重载，核验磁盘持久化与 ActionCatalog 校验通过
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))
	var disk_q := ResourceLoader.load(quest_path, "", ResourceLoader.CACHE_MODE_IGNORE) as QuestResource
	var disk_params := disk_q.rules[0].actions[0].custom_params
	assert_eq(int(disk_params["seed"]), 9007199254740991)
	assert_eq(int(disk_params["neg_big"]), -9007199254740991)
	assert_true(bool(cat.validate_call("seeded_reward", disk_params)["ok"]))

	helper.free()
	_cleanup_panel(panel, cur_root)
	ur.free()


func test_conv_issue3_content_bundle_native_undo_redo_and_project_switch_isolation() -> void:
	var tmp := _make_temp_dir("b3b_conv_issue3")
	var rec_dir := tmp.path_join("rec_i3")
	var dir_a := tmp.path_join("pack_a")
	var dir_b := tmp.path_join("pack_b")
	DirAccess.make_dir_recursive_absolute(dir_a)
	DirAccess.make_dir_recursive_absolute(dir_b)

	var proj_a := dir_a.path_join("pack_a.tres")
	var proj_b := dir_b.path_join("pack_b.tres")
	var bundle_a1 := dir_a.path_join("bundle_a1.tres")
	var bundle_a2 := dir_a.path_join("bundle_a2.tres")
	var bundle_b := dir_b.path_join("bundle_b.tres")
	var item1_path := dir_a.path_join("item_first.tres")
	var item2_path := dir_a.path_join("item_second.tres")

	var existing_item2 := ItemResource.new()
	existing_item2.id = "pa:second"
	existing_item2.display_name = "第二物品"
	assert_error_code(ResourceSaver.save(existing_item2, item2_path), OK)

	var alt_bundle := ContentBundleResource.new()
	assert_error_code(ResourceSaver.save(alt_bundle, bundle_a2), OK)

	var cur_root: Array = [null]
	var ur := UndoRedo.new()
	var panel := _create_panel(cur_root, [[]], ur)
	panel.state.recovery_dir_override = rec_dir

	assert_true(bool(panel.create_project_from_inputs(proj_a, "pa", "撤销测试 A", "datapack")["ok"]))

	# 1. 新建并挂载内容束 -> 撤销（bundle 归空，磁盘文件保留！）-> 重做（恢复原内容束对象，不重复写盘）
	var mk_b := panel.create_and_attach_content_bundle(bundle_a1)
	assert_true(bool(mk_b["ok"]) and bool(mk_b["undo_recorded"]))
	var live_b1 := panel.state.get_content_bundle() as ContentBundleResource
	assert_true(live_b1 != null and FileAccess.file_exists(bundle_a1))
	assert_true(ur.has_undo())

	ur.undo()
	panel.on_undo_redo_changed(true)
	assert_true(panel.state.get_content_bundle() == null, "撤销新建挂载应恢复为未挂载状态")
	assert_true(FileAccess.file_exists(bundle_a1), "撤销绝不得删除已创建的内容束磁盘文件")

	ur.redo()
	panel.on_undo_redo_changed(true)
	assert_true(panel.state.get_content_bundle() == live_b1, "重做应精确恢复原 ContentBundle 实例")

	# 2. 替换挂载已有内容束 -> 撤销还原 bundle_a1 -> 重做切到 bundle_a2 -> 再撤销回到 bundle_a1
	var rep_b := panel.attach_existing_content_bundle(bundle_a2)
	assert_true(bool(rep_b["ok"]) and bool(rep_b["undo_recorded"]))
	assert_eq(panel.state.get_content_bundle_path(), bundle_a2)
	ur.undo()
	panel.on_undo_redo_changed(true)
	assert_true(panel.state.get_content_bundle() == live_b1, "替换内容束撤销必须还原先前挂载的 bundle_a1")
	ur.redo()
	panel.on_undo_redo_changed(true)
	assert_eq(panel.state.get_content_bundle_path(), bundle_a2)
	ur.undo()
	panel.on_undo_redo_changed(true)
	assert_true(panel.state.get_content_bundle() == live_b1)
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))

	# 3. 完整链路：新建并登记 item1 -> 挂入已有 item2 -> 撤销 -> 撤销 -> 重做 -> 重做 -> 摘除 item1 -> 撤销恢复顺序 -> 保存 -> 重开核验
	var mk_i1 := panel.create_and_register_content_resource("items", "pa:first", "第一物品", item1_path)
	assert_true(bool(mk_i1["ok"]) and bool(mk_i1["undo_recorded"]))
	var live_i1 := mk_i1["resource"] as ItemResource
	var reg_i2 := panel.register_existing_content_resource("items", item2_path)
	assert_true(bool(reg_i2["ok"]) and bool(reg_i2["undo_recorded"]))
	var live_i2 := reg_i2["resource"] as ItemResource
	assert_eq(live_b1.items.size(), 2)
	assert_true(live_b1.items[0] == live_i1 and live_b1.items[1] == live_i2)

	# 撤销挂入 item2
	ur.undo()
	panel.on_undo_redo_changed(true)
	assert_eq(live_b1.items.size(), 1)
	assert_true(live_b1.items[0] == live_i1)
	assert_true(FileAccess.file_exists(item2_path))

	# 撤销新建登记 item1（磁盘 item_first.tres 必须保留！）
	ur.undo()
	panel.on_undo_redo_changed(true)
	assert_eq(live_b1.items.size(), 0)
	assert_true(FileAccess.file_exists(item1_path), "撤销新建并登记绝不得删除已落盘的物品文件")

	# 撤销回与磁盘一致态后调用禁用保护：零多余恢复副本！
	var dis_clean := panel.prepare_for_plugin_disable()
	assert_eq((dis_clean["ext_backups_written"] as Array).size(), 0, "撤销回与磁盘一致态时禁用插件不应生成多余恢复副本")

	# 连续两次重做：恢复原顺序与原对象引用，不产生重复条目
	ur.redo()
	panel.on_undo_redo_changed(true)
	ur.redo()
	panel.on_undo_redo_changed(true)
	assert_eq(live_b1.items.size(), 2)
	assert_true(live_b1.items[0] == live_i1 and live_b1.items[1] == live_i2, "重做后数组顺序与对象身份必须保持一致")
	assert_eq(panel.content_tab.content_list.item_count, 2, "重做后 UI 列表必须同步刷新为 2 项")

	# 记录检查结果后摘除索引 0 (item1) -> 过期横幅亮起 -> 撤销恢复 item1 回到索引 0！
	panel.state.record_job_result("validate", true, "", [], panel.state.content_revision)
	var rm_res := panel.remove_content_resource_ref("items", 0)
	assert_true(bool(rm_res["ok"]) and bool(rm_res["undo_recorded"]))
	assert_eq(live_b1.items.size(), 1)
	assert_true(live_b1.items[0] == live_i2)
	assert_true(panel.stale_banner_label.visible)

	ur.undo()
	panel.on_undo_redo_changed(true)
	assert_eq(live_b1.items.size(), 2)
	assert_true(live_b1.items[0] == live_i1 and live_b1.items[1] == live_i2, "撤销移除引用必须将 item1 精确还原至原索引 0")
	assert_eq(panel.content_tab.content_list.item_count, 2)

	# 保存并重新打开核验磁盘持久化
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))
	var disk_b1 := ResourceLoader.load(bundle_a1, "", ResourceLoader.CACHE_MODE_IGNORE) as ContentBundleResource
	assert_eq(disk_b1.items.size(), 2)
	assert_eq(String(disk_b1.items[0].id), "pa:first")
	assert_eq(String(disk_b1.items[1].id), "pa:second")

	# 4. 工程切换隔离：在工程 A 再次摘除 -> 保存工程 A -> 切到工程 B -> 触发全局 Undo 绝不得改动工程 B 或把 B 误标脏/过期！
	assert_true(bool(panel.remove_content_resource_ref("items", 1)["ok"]))
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))
	assert_true(bool(panel.create_project_from_inputs(proj_b, "pb", "工程 B", "datapack")["ok"]))
	assert_true(bool(panel.create_and_attach_content_bundle(bundle_b)["ok"]))
	var live_b_proj := panel.state.project_resource
	var live_b_bundle := panel.state.get_content_bundle() as ContentBundleResource
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))
	panel.state.record_job_result("validate", true, "", [], panel.state.content_revision)
	assert_false(panel.state.has_unsaved_project_changes())
	assert_false(panel.stale_banner_label.visible)

	# 撤销工程 B 之前的历史步（跳过刚记录的 bundle_b，先手动把 A 的那次 remove 放到 B 切入后的历史演练）：
	# 先验证仅回退一步（撤销 B 自身挂载）作用于 B，再重做回来并验证切换前记录的 A 操作绝不影响 B
	# 重建隔离场景：在 A 登记 item2 -> 切到 B（先保存 A）-> 调用 undo() 退回 A 的那一步
	assert_true(bool(panel.open_project_file(proj_a)["ok"]))
	assert_true(bool(panel.register_existing_content_resource("items", item2_path)["ok"]))
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))
	assert_true(bool(panel.open_project_file(proj_b)["ok"]))
	panel.state.record_job_result("validate", true, "", [], panel.state.content_revision)
	assert_eq(live_b_bundle.items.size(), 0)
	ur.undo() # 这步 Undo 属于工程 A 的 live_b1，绝不得触碰工程 B！
	panel.on_undo_redo_changed(true)
	assert_true(panel.state.project_resource == live_b_proj)
	assert_true(panel.state.get_content_bundle() == live_b_bundle, "切换至工程 B 后撤销工程 A 操作绝不得改动工程 B 的内容束")
	assert_eq(live_b_bundle.items.size(), 0)
	assert_false(panel.state.has_unsaved_project_changes(), "工程 A 的撤销绝不得将工程 B 误标为有未保存修改")
	assert_false(panel.stale_banner_label.visible, "工程 A 的撤销绝不得将工程 B 误标为结果过期")

	_cleanup_panel(panel, cur_root)
	ur.free()


func test_cached_bundle_remains_at_disk_baseline_until_recovery_is_confirmed() -> void:
	var tmp := _make_temp_dir("b3b_cached_backup")
	var pack := tmp.path_join("pack.tres")
	var path := tmp.path_join("bundle.tres")
	var cur_root: Array = [null]
	var ur := UndoRedo.new()
	var panel := _create_panel(cur_root, [[]], ur)
	panel.state.recovery_dir_override = tmp.path_join("backup")
	assert_true(bool(panel.create_project_from_inputs(pack, "pf", "保留历史", "datapack")["ok"]))
	assert_true(bool(panel.create_and_attach_content_bundle(path)["ok"]))
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))
	var bundle := panel.state.get_content_bundle() as ContentBundleResource
	assert_true(bool(panel.create_and_register_content_resource("items", "pf:herb", "草药", tmp.path_join("herb.tres"))["ok"]))
	assert_true(panel.prepare_for_plugin_disable()["ext_backups_written"].has(path))
	_cleanup_panel(panel, cur_root)
	assert_true(ur.has_undo())
	assert_eq(bundle.items.size(), 0, "仍被原生历史持有的共享实例不能泄漏未确认恢复的登记")

	panel = _create_panel(cur_root, [[]], ur)
	panel.state.recovery_dir_override = tmp.path_join("backup")
	assert_true(bool(panel.open_project_file(pack)["ok"]))
	assert_true(panel.state.get_content_bundle() == bundle)
	panel.recovery_confirm_dialog.canceled.emit()
	assert_true(panel.has_pending_recovery())
	assert_eq(bundle.items.size(), 0)
	panel.recovery_confirm_dialog.custom_action.emit(&"discard_recovery")
	assert_false(panel.has_pending_recovery())
	var plan := panel.state.build_save_confirmation_plan(PackedStringArray())
	assert_true(bool(panel.state.save_external_resources(plan["all_external_order"], plan["external_resources"])["ok"]))
	var disk := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as ContentBundleResource
	assert_eq(disk.items.size(), 0, "放弃副本后完整检查的保存清单不得把旧修改写回")
	_cleanup_panel(panel, cur_root)
	ur.free()


func test_replaced_bundle_survives_history_clear_and_recovers_to_original_file() -> void:
	var tmp := _make_temp_dir("b3b_replaced_bundle")
	var pack := tmp.path_join("pack.tres")
	var first := tmp.path_join("first.tres")
	var second := tmp.path_join("second.tres")
	var cur_root: Array = [null]
	var ur := UndoRedo.new()
	var panel := _create_panel(cur_root, [[]], ur)
	panel.state.recovery_dir_override = tmp.path_join("recovery")
	assert_true(bool(panel.create_project_from_inputs(pack, "pf", "换束恢复", "datapack")["ok"]))
	assert_true(bool(panel.create_and_attach_content_bundle(first)["ok"]))
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))
	assert_true(bool(panel.create_and_register_content_resource("items", "pf:herb", "草药", tmp.path_join("herb.tres"))["ok"]))
	assert_true(bool(panel.create_and_attach_content_bundle(second)["ok"]))
	ur.clear_history()
	var dis := panel.prepare_for_plugin_disable()
	assert_true(dis["ext_backups_written"].has(first), "原生历史释放后应能备份已换下的内容束")
	_cleanup_panel(panel, cur_root)
	ur.free()

	panel = _create_panel(cur_root)
	panel.state.recovery_dir_override = tmp.path_join("recovery")
	assert_true(bool(panel.open_project_file(pack)["ok"]))
	assert_true(bool(panel.apply_pending_recovery()["saved"]))
	assert_eq(panel.state.get_content_bundle().resource_path, second, "恢复旧文件不能改回当前挂载")
	var old := ResourceLoader.load(first, "", ResourceLoader.CACHE_MODE_IGNORE) as ContentBundleResource
	assert_eq(old.items.size(), 1)
	if old.items.size() == 1:
		assert_eq(String(old.items[0].id), "pf:herb")
	_cleanup_panel(panel, cur_root)


func test_conv_exp_f_leaf_resource_undo_redo_avoids_redundant_graph_scans() -> void:
	var tmp := _make_temp_dir("b3b_conv_expf")
	var proj_path := tmp.path_join("pack_f.tres")
	var bundle_path := tmp.path_join("bundle_f.tres")
	var item_path := tmp.path_join("item_f.tres")

	var cur_root: Array = [null]
	var inspected_obj: Array = [null]
	var ur := UndoRedo.new()
	var panel := _create_panel(cur_root, [[]], ur, inspected_obj)

	assert_true(bool(panel.create_project_from_inputs(proj_path, "pf", "性能回归包", "datapack")["ok"]))
	assert_true(bool(panel.create_and_attach_content_bundle(bundle_path)["ok"]))
	var mk := panel.create_and_register_content_resource("items", "pf:herb", "草药", item_path)
	assert_true(bool(mk["ok"]))
	var live_item := mk["resource"] as ItemResource
	var quest_path := tmp.path_join("quest_f.tres")
	var quest := panel.create_and_register_content_resource("quests", "pf:trial", "试炼", quest_path)["resource"] as QuestResource
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))
	panel.flush_pending_watch_refresh()
	panel.state.record_job_result("validate", true, "", [], panel.state.content_revision)

	inspected_obj[0] = live_item
	var gc_before: int = panel.state.graph_collect_count
	var wr_before: int = panel.state.watch_refresh_count

	# 模拟真实 Inspector + EditorUndoRedoManager 连续 20 次编辑叶级 ItemResource 标量属性
	for i in range(20):
		var prev_name := live_item.display_name
		var next_name := "草药_%d" % i
		ur.create_action("编辑物品名")
		ur.add_do_property(live_item, &"display_name", next_name)
		ur.add_undo_property(live_item, &"display_name", prev_name)
		ur.commit_action()
		panel.on_undo_redo_changed(true)
		panel.on_inspector_property_edited(live_item, "display_name")

	assert_eq(panel.state.graph_collect_count, gc_before, "叶级 ItemResource 经 UndoRedo + 检查器连续 20 次编辑应零次全图重扫")
	assert_eq(panel.state.watch_refresh_count, wr_before, "叶级 ItemResource 标量编辑不应调度或触发监听重建")
	assert_true(panel.state.get_dirty_resource_paths().has(item_path), "标量编辑仍须准确标脏 item_f.tres")
	assert_true(panel.stale_banner_label.visible, "标量编辑仍须立即点亮结果过期提示")

	# 任务可持有嵌套资源，撤销通知会触发延迟刷新。窗口内直接成员仍能按实时数组确认。
	inspected_obj[0] = quest
	gc_before = panel.state.graph_collect_count
	for i in range(20):
		ur.create_action("编辑任务名")
		ur.add_do_property(quest, &"display_name", "试炼_%d" % i)
		ur.add_undo_property(quest, &"display_name", quest.display_name)
		ur.commit_action()
		panel.on_undo_redo_changed(true)
		panel.on_inspector_property_edited(quest, "display_name")
	assert_eq(panel.state.graph_collect_count, gc_before, "直接登记的任务连续改名无需重复遍历房间与嵌套资源")
	assert_true(panel.state.get_dirty_resource_paths().has(quest_path))
	panel.flush_pending_watch_refresh()
	assert_eq(panel.state.watch_refresh_count, wr_before + 1, "合并窗口结束后仍须刷新监听")

	_cleanup_panel(panel, cur_root)
	ur.free()


func test_deferred_recovery_conflict_action_bundle_project_isolation_and_fallback() -> void:
	var tmp := _make_temp_dir("b3b_defer_conflict")
	var rec_dir := tmp.path_join("rec_conflict")
	var dir_a := tmp.path_join("pack_a")
	var dir_b := tmp.path_join("pack_b")
	DirAccess.make_dir_recursive_absolute(dir_a)
	DirAccess.make_dir_recursive_absolute(dir_b)

	var proj_a := dir_a.path_join("pack_a.tres")
	var bundle_a := dir_a.path_join("bundle_a.tres")
	var dlg_a := dir_a.path_join("dlg_a.tres")
	var snap_path := tmp.path_join("snap.json")

	# 准备自定义动作快照：seed (int) + title (string) + note (string)
	var cat := ActionCatalog.new()
	cat.register_builtin_actions()
	cat.register_action("seeded_note", {
		"seed": {"type": "int", "required": true},
		"title": {"type": "string", "required": true},
		"note": {"type": "string", "required": false},
	}, func(_w: WorldState, _p: Dictionary) -> Error: return OK)
	var manifest := PackCapabilityManifest.new()
	manifest.allowed_action_names = PackedStringArray(["set_flag", "seeded_note"])
	_write_text(snap_path, JSON.stringify(manifest.export_creator_snapshot("0.1.0", cat)))

	# 初始对话：seed=1700000000, title="before", note="keep_me"
	var act := ActionCallResource.new()
	act.kind = ActionCallResource.Kind.CUSTOM
	act.custom_action_name = "seeded_note"
	act.custom_params = {"seed": 1700000000, "title": "before", "note": "keep_me"}
	var dnode := DialogueNodeResource.new()
	dnode.node_id = "start"
	dnode.speaker = "守望者"
	dnode.text = "初始文本"
	dnode.next_node_id = "END"
	dnode.actions = [act]
	var dlg := DeclarativeDialogueResource.new()
	dlg.id = "pa:dlg_a"
	dlg.nodes = [dnode]
	assert_error_code(ResourceSaver.save(dlg, dlg_a), OK)

	var bundle := ContentBundleResource.new()
	bundle.dialogues = [ResourceLoader.load(dlg_a)]
	assert_error_code(ResourceSaver.save(bundle, bundle_a), OK)

	var cur_root: Array = [null]
	var ur := UndoRedo.new()
	var panel := _create_panel(cur_root, [[]], ur)
	panel.state.recovery_dir_override = rec_dir
	assert_true(bool(panel.create_project_from_inputs(proj_a, "pa", "稍后处理冲突包", "datapack")["ok"]))
	assert_true(bool(panel.attach_existing_content_bundle(bundle_a)["ok"]))
	assert_true(bool(panel.load_snapshot_file(snap_path)["ok"]))
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))

	# ---------- 验收 A / C / D / E：动作参数助手修改 seed -> 禁用 -> 稍后处理 -> 改 title ----------
	var live_dlg := (panel.state.get_content_bundle().get("dialogues") as Array)[0] as DeclarativeDialogueResource
	var live_act := live_dlg.nodes[0].actions[0]
	var helper: _ActionParamsScript = _ActionParamsScript.new()
	helper.action_applied.connect(panel.on_workbench_action_applied)
	helper.set_recovery_conflict_resolver(Callable(panel, &"request_recovery_conflict_resolution"))
	helper.bind_target(live_act, panel.state, ur)
	(helper.get_field_widget_map()["seed"]["editor"] as LineEdit).text = "1800000000"
	assert_true(bool(helper.apply_custom_action_changes()["ok"]))
	var dis1 := panel.prepare_for_plugin_disable()
	assert_true((dis1["ext_backups_written"] as Array).has(dlg_a))
	var bak_entry1 := panel.state.get_pending_recovery_entry_for_path(dlg_a)
	var bak_path1 := String(bak_entry1.get("backup_path", ""))
	var bak_dlg1 := ResourceLoader.load(bak_path1, "", ResourceLoader.CACHE_MODE_IGNORE) as DeclarativeDialogueResource
	assert_eq(int(bak_dlg1.nodes[0].actions[0].custom_params["seed"]), 1800000000, "首次恢复副本磁盘必须保存 seed=1800000000")
	helper.free()
	_cleanup_panel(panel, cur_root)
	ur.free()

	# 重启面板 -> 打开工程 -> 选「稍后处理」
	var ur2 := UndoRedo.new()
	var panel2 := _create_panel(cur_root, [[]], ur2)
	panel2.state.recovery_dir_override = rec_dir
	assert_true(bool(panel2.open_project_file(proj_a)["ok"]))
	assert_true(bool(panel2.load_snapshot_file(snap_path)["ok"]))
	assert_true(panel2.has_pending_recovery())
	panel2.recovery_confirm_dialog.canceled.emit() # 稍后处理
	assert_true(panel2.has_pending_recovery(), "稍后处理必须保留恢复副本")

	var live_dlg2 := (panel2.state.get_content_bundle().get("dialogues") as Array)[0] as DeclarativeDialogueResource
	var live_act2 := live_dlg2.nodes[0].actions[0]
	assert_eq(int(live_act2.custom_params["seed"]), 1700000000, "稍后处理期间当前仍为磁盘版本")

	# 独立无冲突对话框的助手必须 Fail-Closed 拒绝，绝不静默覆写
	var standalone_h: _ActionParamsScript = _ActionParamsScript.new()
	standalone_h.bind_target(live_act2, panel2.state, ur2)
	(standalone_h.get_field_widget_map()["title"]["editor"] as LineEdit).text = "blocked"
	var blocked_res := standalone_h.apply_custom_action_changes()
	assert_false(bool(blocked_res["ok"]))
	assert_eq(String(blocked_res.get("code", "")), "RECOVERY_CONFLICT")
	assert_eq(String(live_act2.custom_params["title"]), "before")
	standalone_h.free()

	# 接入面板冲突守卫 -> 改 title="after" -> 弹出冲突询问 -> 先测验收 E（取消本次操作）
	var applied_count: Array[int] = [0]
	var helper2: _ActionParamsScript = _ActionParamsScript.new()
	helper2.action_applied.connect(func(a: Resource, m: String) -> void:
		applied_count[0] += 1
		panel2.on_workbench_action_applied(a, m)
	)
	helper2.set_recovery_conflict_resolver(Callable(panel2, &"request_recovery_conflict_resolution"))
	helper2.bind_target(live_act2, panel2.state, ur2)
	(helper2.get_field_widget_map()["title"]["editor"] as LineEdit).text = "after"
	var req_e := helper2.apply_custom_action_changes()
	assert_eq(String(req_e.get("awaiting", "")), "recovery_conflict", "对存在待恢复副本的同一文件再次修改必须先冲突询问")
	assert_true(panel2.has_pending_recovery_conflict())
	assert_eq(String(live_act2.custom_params["title"]), "before", "用户未决定前绝不得修改资源")
	assert_false(ur2.has_undo(), "用户未决定前绝不得写入撤销记录")

	# 验收 E：取消本次操作 -> 原副本不变、内存不变、无撤销记录
	panel2.recovery_confirm_dialog.canceled.emit()
	assert_false(panel2.has_pending_recovery_conflict())
	assert_eq(applied_count[0], 0)
	assert_eq(String(live_act2.custom_params["title"]), "before")
	assert_false(ur2.has_undo())
	var bak_still := ResourceLoader.load(bak_path1, "", ResourceLoader.CACHE_MODE_IGNORE) as DeclarativeDialogueResource
	assert_eq(int(bak_still.nodes[0].actions[0].custom_params["seed"]), 1800000000, "取消后原恢复副本必须完整保留")

	# 验收 C 失败分支：恢复写回失败（只读）-> 诚实报错、中止后续新修改、保留备份与内存恢复值，修复权限后重试成功
	if _supports_posix_perms():
		assert_error_code(FileAccess.set_unix_permissions(dlg_a, 292), OK) # 0444 只读
		(helper2.get_field_widget_map()["title"]["editor"] as LineEdit).text = "after"
		var req_ro := helper2.apply_custom_action_changes()
		assert_eq(String(req_ro.get("awaiting", "")), "recovery_conflict")
		panel2.recovery_confirm_dialog.confirmed.emit() # 恢复此前修改并继续 -> 写回失败
		assert_eq(applied_count[0], 0, "恢复写回失败时绝不得继续执行本次新修改")
		assert_eq(int(live_act2.custom_params["seed"]), 1800000000, "写回失败仍应保留已恢复的内存值")
		assert_eq(String(live_act2.custom_params["title"]), "before", "写回失败时本次新 title 不得写入")
		assert_true(panel2.state.has_pending_recovery_for_path(dlg_a), "写回失败时恢复副本必须继续保留在磁盘")
		assert_error_code(FileAccess.set_unix_permissions(dlg_a, 420), OK) # 0644 恢复权限
		# 恢复内存回磁盘基线以便完整测试一次干净的「恢复此前修改并继续」
		live_act2.custom_params = {"seed": 1700000000, "title": "before", "note": "keep_me"}
		helper2.refresh_from_target()

	# 验收 C 成功分支：修改 title="after"（未动 seed）-> 选「恢复此前修改并继续」
	(helper2.get_field_widget_map()["title"]["editor"] as LineEdit).text = "after"
	var req_c := helper2.apply_custom_action_changes()
	assert_eq(String(req_c.get("awaiting", "")), "recovery_conflict")
	panel2.recovery_confirm_dialog.confirmed.emit()
	assert_false(panel2.has_pending_recovery_conflict())
	assert_false(panel2.state.has_pending_recovery_for_path(dlg_a), "恢复并落盘后应清理该文件副本")
	assert_eq(applied_count[0], 1, "本次修改只能执行一次，不得重复提交")
	assert_true(live_dlg2.nodes[0].actions[0] == live_act2, "原位恢复必须保留内嵌 ActionCallResource 活对象身份")
	assert_eq(int(live_act2.custom_params["seed"]), 1800000000, "此前保留的 seed=1800000000 必须完整保留")
	assert_eq(String(live_act2.custom_params["title"]), "after", "本次新修改的 title='after' 必须生效")
	assert_eq(String(live_act2.custom_params["note"]), "keep_me", "未改动的可选参数必须保留")
	assert_true(bool(panel2.save_external_data_from_editor()["ok"]))
	var disk_dlg_c := ResourceLoader.load(dlg_a, "", ResourceLoader.CACHE_MODE_IGNORE) as DeclarativeDialogueResource
	assert_eq(int(disk_dlg_c.nodes[0].actions[0].custom_params["seed"]), 1800000000, "最终磁盘文件必须保留 seed=1800000000")
	assert_eq(String(disk_dlg_c.nodes[0].actions[0].custom_params["title"]), "after", "最终磁盘文件必须包含 title='after'")
	# 核验撤销重做：一步撤回仅撤回本次 title 修改，仍保留恢复后的 seed=1800000000
	assert_true(ur2.has_undo())
	ur2.undo()
	assert_eq(int(live_act2.custom_params["seed"]), 1800000000)
	assert_eq(String(live_act2.custom_params["title"]), "before")
	ur2.redo()
	assert_eq(int(live_act2.custom_params["seed"]), 1800000000)
	assert_eq(String(live_act2.custom_params["title"]), "after")
	assert_true(bool(panel2.save_external_data_from_editor()["ok"]))

	# 验收 D：再做一次未保存修改 seed=1900000000 -> 禁用 -> 重开稍后处理 -> 改 title="discarded" -> 选「放弃此前修改并继续」
	(helper2.get_field_widget_map()["seed"]["editor"] as LineEdit).text = "1900000000"
	assert_true(bool(helper2.apply_custom_action_changes()["ok"]))
	assert_true((panel2.prepare_for_plugin_disable()["ext_backups_written"] as Array).has(dlg_a))
	helper2.free()
	_cleanup_panel(panel2, cur_root)
	ur2.free()

	var ur3 := UndoRedo.new()
	var panel3 := _create_panel(cur_root, [[]], ur3)
	panel3.state.recovery_dir_override = rec_dir
	assert_true(bool(panel3.open_project_file(proj_a)["ok"]))
	assert_true(bool(panel3.load_snapshot_file(snap_path)["ok"]))
	panel3.recovery_confirm_dialog.canceled.emit() # 稍后处理
	var live_dlg3 := (panel3.state.get_content_bundle().get("dialogues") as Array)[0] as DeclarativeDialogueResource
	var live_act3 := live_dlg3.nodes[0].actions[0]
	var helper3: _ActionParamsScript = _ActionParamsScript.new()
	helper3.action_applied.connect(panel3.on_workbench_action_applied)
	helper3.set_recovery_conflict_resolver(Callable(panel3, &"request_recovery_conflict_resolution"))
	helper3.bind_target(live_act3, panel3.state, ur3)
	(helper3.get_field_widget_map()["title"]["editor"] as LineEdit).text = "discarded"
	var req_d := helper3.apply_custom_action_changes()
	assert_eq(String(req_d.get("awaiting", "")), "recovery_conflict")
	panel3.recovery_confirm_dialog.custom_action.emit(&"discard_recovery") # 放弃此前修改并继续
	assert_false(panel3.state.has_pending_recovery_for_path(dlg_a), "放弃此前修改后旧副本必须清理")
	assert_eq(int(live_act3.custom_params["seed"]), 1800000000, "放弃旧副本后应沿用磁盘 seed=1800000000，而非被放弃的 1900000000")
	assert_eq(String(live_act3.custom_params["title"]), "discarded")
	assert_true((panel3.prepare_for_plugin_disable()["ext_backups_written"] as Array).has(dlg_a))
	helper3.free()
	_cleanup_panel(panel3, cur_root)
	ur3.free()

	var panel4 := _create_panel(cur_root)
	panel4.state.recovery_dir_override = rec_dir
	assert_true(bool(panel4.open_project_file(proj_a)["ok"]))
	assert_true(bool(panel4.apply_pending_recovery()["saved"]))
	var disk_dlg_d := ResourceLoader.load(dlg_a, "", ResourceLoader.CACHE_MODE_IGNORE) as DeclarativeDialogueResource
	assert_eq(int(disk_dlg_d.nodes[0].actions[0].custom_params["seed"]), 1800000000)
	assert_eq(String(disk_dlg_d.nodes[0].actions[0].custom_params["title"]), "discarded")

	# ---------- 验收 B / F：内容束登记物品 A -> 禁用 -> 稍后处理 -> 隔离操作无关文件/工程 -> 登记物品 B ----------
	var item_a_path := dir_a.path_join("item_a.tres")
	var item_b_path := dir_a.path_join("item_b.tres")
	var item_c_path := dir_a.path_join("item_c.tres")
	var item_d_path := dir_a.path_join("item_d.tres")
	assert_true(bool(panel4.create_and_register_content_resource("items", "pa:item_a", "物品A", item_a_path)["ok"]))
	assert_true((panel4.prepare_for_plugin_disable()["ext_backups_written"] as Array).has(bundle_a))
	_cleanup_panel(panel4, cur_root)

	var ur5 := UndoRedo.new()
	var panel5 := _create_panel(cur_root, [[]], ur5)
	panel5.state.recovery_dir_override = rec_dir
	assert_true(bool(panel5.open_project_file(proj_a)["ok"]))
	assert_true(bool(panel5.load_snapshot_file(snap_path)["ok"]))
	panel5.recovery_confirm_dialog.canceled.emit() # 稍后处理（此时仅 bundle_a 有待处理副本）
	assert_true(panel5.state.has_pending_recovery_for_path(bundle_a))
	assert_false(panel5.state.has_pending_recovery_for_path(dlg_a))

	# 验收 F（同工程无关文件 dlg_a 仍可无阻塞直接编辑与保存，不弹任何冲突确认！）
	var live_dlg5 := (panel5.state.get_content_bundle().get("dialogues") as Array)[0] as DeclarativeDialogueResource
	var live_act5 := live_dlg5.nodes[0].actions[0]
	var helper5: _ActionParamsScript = _ActionParamsScript.new()
	helper5.action_applied.connect(panel5.on_workbench_action_applied)
	helper5.set_recovery_conflict_resolver(Callable(panel5, &"request_recovery_conflict_resolution"))
	helper5.bind_target(live_act5, panel5.state, ur5)
	(helper5.get_field_widget_map()["title"]["editor"] as LineEdit).text = "unrelated_ok"
	var unrelated_res := helper5.apply_custom_action_changes()
	assert_true(bool(unrelated_res["ok"]) and String(unrelated_res.get("awaiting", "")).is_empty(), "文件 A 存在待恢复副本时，同工程文件 B 必须无阻编辑")
	assert_eq(String(live_act5.custom_params["title"]), "unrelated_ok")
	assert_true(bool(panel5.state.save_external_resources([dlg_a], {dlg_a: live_dlg5})["ok"]))
	helper5.free()

	# 验收 F（另一包工程 Pack B 仍可完全正常新建、建房、保存、校验并导出 ZIP）
	var proj_b := dir_b.path_join("pack_b.tres")
	var room_b := dir_b.path_join("hall_b.tscn")
	var out_zip_b := tmp.path_join("pack_b.zip")
	var panel_b := _create_panel(cur_root)
	panel_b.state.recovery_dir_override = rec_dir
	assert_true(bool(panel_b.create_project_from_inputs(proj_b, "pb", "无关包B", "datapack")["ok"]))
	assert_true(bool(panel_b.create_and_register_room("pb:hall", "大厅B", room_b)["ok"]))
	assert_true(bool(panel_b.save_external_data_from_editor()["ok"]))
	var exp_b := PackExporter.export_pack_to_zip(panel_b.state.project_resource, out_zip_b)
	assert_true(bool(exp_b["ok"]) and FileAccess.file_exists(out_zip_b), "其他包工程应正常保存校验与导出")
	_cleanup_panel(panel_b, cur_root)

	# 验收 B + E：准备新建并登记物品 B -> 触发冲突 -> 在用户决定前绝不得提前创建 item_b.tres！取消后仍无磁盘文件
	var req_b_cancel := panel5.create_and_register_content_resource("items", "pa:item_b", "物品B", item_b_path)
	assert_eq(String(req_b_cancel.get("awaiting", "")), "recovery_conflict")
	assert_false(FileAccess.file_exists(item_b_path), "用户未决时绝不得提前在磁盘创建 item_b.tres")
	panel5.recovery_confirm_dialog.canceled.emit()
	assert_false(FileAccess.file_exists(item_b_path), "取消本次操作后 item_b.tres 仍不得存在")
	assert_true(panel5.state.has_pending_recovery_for_path(bundle_a), "取消后 bundle_a 恢复副本必须完好保留")

	# 验收 B + C：选择「恢复此前修改并继续」-> 先恢复 Item A 再新建登记 Item B -> 两者并存且 Undo/Redo 精确！
	var req_b_ok := panel5.create_and_register_content_resource("items", "pa:item_b", "物品B", item_b_path)
	assert_eq(String(req_b_ok.get("awaiting", "")), "recovery_conflict")
	panel5.recovery_confirm_dialog.confirmed.emit()
	assert_false(panel5.state.has_pending_recovery_for_path(bundle_a))
	assert_true(FileAccess.file_exists(item_b_path))
	var live_b5 := panel5.state.get_content_bundle() as ContentBundleResource
	assert_eq(live_b5.items.size(), 2, "恢复此前修改后继续登记应同时保留 Item A 与 Item B")
	assert_eq(String(live_b5.items[0].id), "pa:item_a")
	assert_eq(String(live_b5.items[1].id), "pa:item_b")
	assert_true(bool(panel5.save_external_data_from_editor()["ok"]))
	var disk_b5 := ResourceLoader.load(bundle_a, "", ResourceLoader.CACHE_MODE_IGNORE) as ContentBundleResource
	assert_eq(disk_b5.items.size(), 2)
	assert_eq(String(disk_b5.items[0].id), "pa:item_a")
	assert_eq(String(disk_b5.items[1].id), "pa:item_b")
	ur5.undo()
	assert_eq(live_b5.items.size(), 1, "单步撤销仅撤回 Item B 登记，保留已恢复的 Item A")
	assert_eq(String(live_b5.items[0].id), "pa:item_a")
	ur5.redo()
	assert_eq(live_b5.items.size(), 2)
	assert_true(bool(panel5.save_external_data_from_editor()["ok"]))

	# 验收 B + D：登记 Item C -> 禁用 -> 重开稍后处理 -> 登记 Item D 时选「放弃此前修改并继续」
	assert_true(bool(panel5.create_and_register_content_resource("items", "pa:item_c", "物品C", item_c_path)["ok"]))
	assert_true((panel5.prepare_for_plugin_disable()["ext_backups_written"] as Array).has(bundle_a))
	_cleanup_panel(panel5, cur_root)
	ur5.free()

	var panel6 := _create_panel(cur_root)
	panel6.state.recovery_dir_override = rec_dir
	assert_true(bool(panel6.open_project_file(proj_a)["ok"]))
	panel6.recovery_confirm_dialog.canceled.emit() # 稍后处理
	var req_d_bundle := panel6.create_and_register_content_resource("items", "pa:item_d", "物品D", item_d_path)
	assert_eq(String(req_d_bundle.get("awaiting", "")), "recovery_conflict")
	assert_false(FileAccess.file_exists(item_d_path))
	panel6.recovery_confirm_dialog.custom_action.emit(&"discard_recovery") # 放弃 Item C 副本并继续
	assert_false(panel6.state.has_pending_recovery_for_path(bundle_a))
	assert_true(bool(panel6.save_external_data_from_editor()["ok"]))
	var disk_b6 := ResourceLoader.load(bundle_a, "", ResourceLoader.CACHE_MODE_IGNORE) as ContentBundleResource
	var ids_b6: Array[String] = []
	for it in disk_b6.items:
		ids_b6.append(String(it.id))
	assert_eq(ids_b6, ["pa:item_a", "pa:item_b", "pa:item_d"], "放弃 Item C 副本后仅保留 A/B 并正确登记 D")

	# ---------- PackProjectResource 同源冲突 + 非破坏性兜底（additional_backups） ----------
	if _supports_posix_perms():
		var r1_path := dir_a.path_join("r1.tscn")
		var r2_path := dir_a.path_join("r2.tscn")
		assert_true(bool(panel6.create_and_register_room("pa:r1", "一厅", r1_path)["ok"]))
		assert_error_code(FileAccess.set_unix_permissions(proj_a, 292), OK) # 0444 触发 pack.tres 写入失败回退备份
		var dis_p := panel6.prepare_for_plugin_disable()
		assert_false(bool(dis_p["ok"]))
		assert_true(bool(dis_p["backup_written"]))
		assert_error_code(FileAccess.set_unix_permissions(proj_a, 420), OK)
		_cleanup_panel(panel6, cur_root)

		var panel7 := _create_panel(cur_root)
		panel7.state.recovery_dir_override = rec_dir
		assert_true(bool(panel7.open_project_file(proj_a)["ok"]))
		assert_true(panel7.has_pending_recovery())
		panel7.recovery_confirm_dialog.canceled.emit() # 稍后处理 pack.tres 副本
		# 尝试新建 r2.tscn：在用户未决定前绝不得提前创建 r2.tscn！
		var req_r2 := panel7.create_and_register_room("pa:r2", "二厅", r2_path)
		assert_eq(String(req_r2.get("awaiting", "")), "recovery_conflict")
		assert_false(FileAccess.file_exists(r2_path), "pack.tres 存在待处理副本时不得提前创建 r2.tscn")
		panel7.recovery_confirm_dialog.confirmed.emit() # 恢复 r1 并继续建 r2
		assert_true(FileAccess.file_exists(r2_path))
		assert_eq(panel7.state.get_room_entries().size(), 2, "pack.tres 恢复并继续后应同时保留 r1 与 r2")
		assert_true(bool(panel7.save_external_data_from_editor()["ok"]))

		# 兜底验证：未拦截路径再次备份同一外部文件时，原副本字节 100% 保留，新快照另存为 additional_backups 并可逐条提升
		var b_snap1 := ContentBundleResource.new()
		b_snap1.items = [ResourceLoader.load(item_a_path)]
		var b_snap2 := ContentBundleResource.new()
		b_snap2.items = [ResourceLoader.load(item_b_path)]
		var w1 := _RecoveryScript.write_external_backups(proj_a, rec_dir, [{"path": bundle_a, "resource": b_snap1, "reason": "unauthorized_default"}])
		assert_true(bool(w1["ok"]))
		var e1 := _RecoveryScript.get_pending_recovery_entry(proj_a, rec_dir, bundle_a)
		var primary_bak := String(e1.get("backup_path", ""))
		var primary_bytes := FileAccess.get_file_as_bytes(primary_bak)
		var w2 := _RecoveryScript.write_external_backups(proj_a, rec_dir, [{"path": bundle_a, "resource": b_snap2, "reason": "unauthorized_default"}])
		assert_true(bool(w2["ok"]))
		assert_eq((w2["preserved_conflicts"] as Array).size(), 1, "再次备份不同内容必须保留原副本并报告 preserved_conflicts")
		assert_eq(FileAccess.get_file_as_bytes(primary_bak), primary_bytes, "原备份文件字节绝不得被二次写入覆写")
		var e2 := _RecoveryScript.get_pending_recovery_entry(proj_a, rec_dir, bundle_a)
		assert_eq((e2["additional_backup_paths"] as Array).size(), 1)
		_RecoveryScript.prune_saved_recovery_entry(proj_a, rec_dir, bundle_a)
		var e_promoted := _RecoveryScript.get_pending_recovery_entry(proj_a, rec_dir, bundle_a)
		assert_false(e_promoted.is_empty(), "清理首份副本时必须提升附加快照，绝不静默删除")
		var promoted_res := ResourceLoader.load(String(e_promoted["backup_path"]), "", ResourceLoader.CACHE_MODE_IGNORE) as ContentBundleResource
		assert_eq(String(promoted_res.items[0].id), "pa:item_b")
		_RecoveryScript.discard_recovery_entry(proj_a, rec_dir, bundle_a)
		assert_true(_RecoveryScript.get_pending_recovery_entry(proj_a, rec_dir, bundle_a).is_empty())
		_cleanup_panel(panel7, cur_root)
	else:
		_cleanup_panel(panel6, cur_root)


func test_bundle_undo_redo_avoids_false_dirty_warning_while_keeping_real_inspector_dirty() -> void:
	var tmp := _make_temp_dir("b3b_undo_dirty_warn")
	var rec_dir := tmp.path_join("rec_warn")
	var proj_path := tmp.path_join("pack_w.tres")
	var bundle_path := tmp.path_join("bundle_w.tres")
	var item_path := tmp.path_join("item_w.tres")
	var other_item_path := tmp.path_join("other_w.tres")

	var cur_root: Array = [null]
	var inspected_obj: Array = [null]
	var ur := UndoRedo.new()
	var panel := _create_panel(cur_root, [[]], ur, inspected_obj)
	panel.state.recovery_dir_override = rec_dir
	assert_true(bool(panel.create_project_from_inputs(proj_path, "pw", "撤销误报回归", "datapack")["ok"]))
	assert_true(bool(panel.create_and_attach_content_bundle(bundle_path)["ok"]))
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))

	# 1. 新建并登记 item_w（模拟真实编辑器自动在检查器中打开该物品）
	var mk := panel.create_and_register_content_resource("items", "pw:gem", "宝石", item_path)
	assert_true(bool(mk["ok"]))
	var live_item := mk["resource"] as ItemResource
	inspected_obj[0] = live_item
	# 模拟同一动作连续触发 history_changed 与 version_changed（真实 EditorUndoRedoManager 行为）
	panel.on_undo_redo_changed(true)
	panel.on_undo_redo_changed(false)

	# 2. 撤销登记 -> 重做登记 -> 移除引用 -> 撤销移除（每步均模拟双信号触发）
	ur.undo()
	panel.on_undo_redo_changed(true)
	panel.on_undo_redo_changed(false)
	ur.redo()
	panel.on_undo_redo_changed(true)
	panel.on_undo_redo_changed(false)
	assert_true(bool(panel.remove_content_resource_ref("items", 0)["ok"]))
	panel.on_undo_redo_changed(true)
	panel.on_undo_redo_changed(false)
	ur.undo()
	panel.on_undo_redo_changed(true)
	panel.on_undo_redo_changed(false)

	assert_false(panel.state.get_dirty_resource_paths().has(item_path), "仅撤销/重做内容束引用时，与磁盘一致的物品不应被误标脏")

	# 3. 纵深防御：即使某未改动外部文件因其他途径进入脏表，禁用前也不应误报
	var mk2 := panel.create_and_register_content_resource("items", "pw:leaf", "树叶", other_item_path)
	assert_true(bool(mk2["ok"]))
	var live_other := mk2["resource"] as ItemResource
	panel.state._dirty_resource_paths[other_item_path] = true

	var dis1 := panel.prepare_for_plugin_disable()
	assert_false((dis1["skipped_other_dirty"] as Array).has(item_path), "未改动的 item_w.tres 不得误报为非工作台未保存资源")
	assert_false((dis1["skipped_other_dirty"] as Array).has(other_item_path), "与磁盘完全一致的 other_w.tres 不得误报")
	assert_true((dis1["ext_backups_written"] as Array).has(bundle_path), "真正发生引用变化的内容束仍须受到保护")

	# 4. 真正经检查器修改但未保存的外部资源必须继续准确提示且绝不自动写入磁盘！
	panel.state.clear_pending_recovery(proj_path)
	live_other.display_name = "检查器真正改名"
	inspected_obj[0] = live_other
	ur.create_action("检查器改物品名")
	ur.add_do_property(live_other, &"display_name", "检查器真正改名")
	ur.add_undo_property(live_other, &"display_name", "树叶")
	ur.commit_action()
	panel.on_undo_redo_changed(true)
	panel.on_inspector_property_edited(live_other, "display_name")

	var dis2 := panel.prepare_for_plugin_disable()
	assert_true((dis2["skipped_other_dirty"] as Array).has(other_item_path), "真正由检查器修改且未保存的外部资源必须继续收到警告")
	assert_false((dis2["saved_workbench_resources"] as Array).has(other_item_path), "非工作台修改的资源绝不得被自动保存")
	var disk_other := ResourceLoader.load(other_item_path, "", ResourceLoader.CACHE_MODE_IGNORE) as ItemResource
	assert_eq(disk_other.display_name, "树叶", "检查器修改的外部文件磁盘原件必须保持未写回")

	_cleanup_panel(panel, cur_root)
	ur.free()


func test_r1_recovery_conflict_incremental_pack_merge_and_discard_rebase() -> void:
	if not _supports_posix_perms():
		assert_true(true)
		return
	var tmp := _make_temp_dir("b3b_r1_rebase")
	var rec_dir := tmp.path_join("rec_r1")
	var proj_path := tmp.path_join("pack_r1.tres")
	var room_path := tmp.path_join("hall_r1.tscn")
	var bundle_path := tmp.path_join("bundle_r1.tres")
	var dlg_path := tmp.path_join("dlg_r1.tres")
	var item_a_path := tmp.path_join("item_a.tres")
	var item_b_path := tmp.path_join("item_b.tres")
	var item_new_path := tmp.path_join("item_new.tres")
	var snap_path := tmp.path_join("snap_r1.json")

	var cat := ActionCatalog.new()
	cat.register_builtin_actions()
	cat.register_action("seeded_note", {
		"seed": {"type": "int", "required": true},
		"title": {"type": "string", "required": true},
	}, func(_w: WorldState, _p: Dictionary) -> Error: return OK)
	var manifest := PackCapabilityManifest.new()
	manifest.allowed_action_names = PackedStringArray(["set_flag", "seeded_note"])
	manifest.add_portal_anchor("village_north_gate", "base:village", Vector2(320, 88), Vector2(48, 24), "default", "北门")
	_write_text(snap_path, JSON.stringify(manifest.export_creator_snapshot("0.1.0", cat)))

	var act := ActionCallResource.new()
	act.kind = ActionCallResource.Kind.CUSTOM
	act.custom_action_name = "seeded_note"
	act.custom_params = {"seed": 1700000000, "title": "before"}
	var dnode := DialogueNodeResource.new()
	dnode.node_id = "start"
	dnode.speaker = "守望者"
	dnode.text = "初始"
	dnode.next_node_id = "END"
	dnode.actions = [act]
	var dlg := DeclarativeDialogueResource.new()
	dlg.id = "pr:dlg"
	dlg.nodes = [dnode]
	assert_error_code(ResourceSaver.save(dlg, dlg_path), OK)

	var ia := ItemResource.new()
	ia.id = "pr:item_a"
	ia.display_name = "甲"
	assert_error_code(ResourceSaver.save(ia, item_a_path), OK)
	var ib := ItemResource.new()
	ib.id = "pr:item_b"
	ib.display_name = "乙"
	assert_error_code(ResourceSaver.save(ib, item_b_path), OK)
	var inew := ItemResource.new()
	inew.id = "pr:item_new"
	inew.display_name = "新"
	assert_error_code(ResourceSaver.save(inew, item_new_path), OK)

	var bundle := ContentBundleResource.new()
	bundle.items = [ResourceLoader.load(item_a_path), ResourceLoader.load(item_b_path)]
	bundle.dialogues = [ResourceLoader.load(dlg_path)]
	assert_error_code(ResourceSaver.save(bundle, bundle_path), OK)

	var cur_root: Array = [null]
	var ur := UndoRedo.new()
	var panel := _create_panel(cur_root, [[]], ur)
	panel.state.recovery_dir_override = rec_dir
	assert_true(bool(panel.create_project_from_inputs(proj_path, "pr", "R1纠偏包", "datapack")["ok"]))
	assert_true(bool(panel.load_snapshot_file(snap_path)["ok"]))
	assert_true(bool(panel.create_and_register_room("pr:hall", "旧名", room_path)["ok"]))
	assert_true(bool(panel.attach_existing_content_bundle(bundle_path)["ok"]))
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))

	# ---------- Blocking #1 路径 A + B：pack.tres 副本含 bgm/anchor/Ground图集 -> 稍后处理 -> 仅改显示名与 Walls图集 -> 恢复并继续 ----------
	assert_true(bool(panel.state.update_room_entry(0, {
		"bgm_resource_id": "rp:bgm/hall",
		"portal_anchor_id": "village_north_gate",
	})["ok"]))
	assert_true(bool(panel.state.update_room_tile_atlases(0, {"Ground": "rp:tiles/ground"})["ok"]))
	assert_error_code(FileAccess.set_unix_permissions(proj_path, 292), OK) # 0444 触发 pack.tres 恢复副本
	var dis_pack := panel.prepare_for_plugin_disable()
	assert_true(bool(dis_pack["backup_written"]))
	assert_error_code(FileAccess.set_unix_permissions(proj_path, 420), OK)
	_cleanup_panel(panel, cur_root)
	ur.free()

	# 路径 B：稍后处理后仅改显示名 -> 选「恢复此前修改并继续」-> 刚恢复的 bgm / anchor / Ground 必须全数保留
	var panel2 := _create_panel(cur_root)
	panel2.state.recovery_dir_override = rec_dir
	assert_true(bool(panel2.open_project_file(proj_path)["ok"]))
	assert_true(bool(panel2.load_snapshot_file(snap_path)["ok"]))
	panel2.recovery_confirm_dialog.canceled.emit() # 稍后处理
	panel2.rooms_tab.room_name_edit.text = "星林大厅"
	var req_form := panel2.apply_room_form_changes()
	assert_eq(String(req_form.get("awaiting", "")), "recovery_conflict")
	panel2.recovery_confirm_dialog.confirmed.emit() # 恢复此前修改并继续
	var entry_after_b := panel2.state.get_room_entries()[0]
	assert_eq(String(entry_after_b.get("display_name", "")), "星林大厅", "本次修改的显示名称必须生效")
	assert_eq(String(entry_after_b.get("bgm_resource_id", "")), "rp:bgm/hall", "刚恢复的 bgm_resource_id 不得被表单旧空值覆写")
	assert_eq(String(entry_after_b.get("portal_anchor_id", "")), "village_north_gate", "刚恢复的 portal_anchor_id 不得被表单旧空值覆写")
	assert_eq(String((entry_after_b.get("tile_layer_atlases", {}) as Dictionary).get("Ground", "")), "rp:tiles/ground")
	assert_true(bool(panel2.save_external_data_from_editor()["ok"]))

	# 路径 A：再次构造含 Ground2 映射的 pack.tres 副本 -> 稍后处理 -> 仅设置 Walls 映射 -> 恢复并继续 -> Ground/Ground2/Walls 全保留！
	assert_true(bool(panel2.state.update_room_tile_atlases(0, {"Ground": "rp:tiles/ground", "Ground2": "rp:tiles/ground2"})["ok"]))
	assert_error_code(FileAccess.set_unix_permissions(proj_path, 292), OK)
	assert_true(bool(panel2.prepare_for_plugin_disable()["backup_written"]))
	assert_error_code(FileAccess.set_unix_permissions(proj_path, 420), OK)
	_cleanup_panel(panel2, cur_root)

	var panel3 := _create_panel(cur_root)
	panel3.state.recovery_dir_override = rec_dir
	assert_true(bool(panel3.open_project_file(proj_path)["ok"]))
	panel3.recovery_confirm_dialog.canceled.emit() # 稍后处理（当前内存仅含 Ground）
	panel3.rooms_tab.tile_atlases_updated.emit(0, {"Ground": "rp:tiles/ground", "Walls": "rp:tiles/walls"}, "新增 Walls")
	assert_true(panel3.has_pending_recovery_conflict())
	panel3.recovery_confirm_dialog.confirmed.emit() # 恢复此前修改并继续
	var atl_after_a: Dictionary = panel3.state.get_room_entries()[0].get("tile_layer_atlases", {}) as Dictionary
	assert_eq(String(atl_after_a.get("Ground", "")), "rp:tiles/ground")
	assert_eq(String(atl_after_a.get("Ground2", "")), "rp:tiles/ground2", "刚恢复的 Ground2 图层映射绝不得被整表覆盖丢失")
	assert_eq(String(atl_after_a.get("Walls", "")), "rp:tiles/walls", "本次新增的 Walls 图层映射必须生效")
	assert_true(bool(panel3.save_external_data_from_editor()["ok"]))

	# ---------- Blocking #2 路径 A：恢复写盘失败后改选「放弃此前修改并继续」不得复活已放弃的 seed=1800000000 ----------
	var ur3 := UndoRedo.new()
	panel3.set_editor_bridge({
		"get_edited_scene_root": func() -> Node: return cur_root[0] as Node,
		"get_unsaved_scenes": func() -> PackedStringArray: return PackedStringArray(),
		"get_undo_redo": func() -> Variant: return ur3,
		"get_inspected_object": func() -> Object: return null,
		"get_selected_nodes": func() -> Array: return [],
	})
	assert_true(bool(panel3.load_snapshot_file(snap_path)["ok"]))
	var live_dlg3 := (panel3.state.get_content_bundle().get("dialogues") as Array)[0] as DeclarativeDialogueResource
	var live_act3 := live_dlg3.nodes[0].actions[0]
	var h3: _ActionParamsScript = _ActionParamsScript.new()
	h3.action_applied.connect(panel3.on_workbench_action_applied)
	h3.set_recovery_conflict_resolver(Callable(panel3, &"request_recovery_conflict_resolution"))
	h3.bind_target(live_act3, panel3.state, ur3)
	(h3.get_field_widget_map()["seed"]["editor"] as LineEdit).text = "1800000000"
	assert_true(bool(h3.apply_custom_action_changes()["ok"]))
	assert_true((panel3.prepare_for_plugin_disable()["ext_backups_written"] as Array).has(dlg_path))
	h3.free()
	_cleanup_panel(panel3, cur_root)
	ur3.free()

	var ur4 := UndoRedo.new()
	var panel4 := _create_panel(cur_root, [[]], ur4)
	panel4.state.recovery_dir_override = rec_dir
	assert_true(bool(panel4.open_project_file(proj_path)["ok"]))
	assert_true(bool(panel4.load_snapshot_file(snap_path)["ok"]))
	# 模拟只读导致整包恢复写盘失败：内存停在恢复后的 seed=1800000000，副本仍在磁盘
	assert_error_code(FileAccess.set_unix_permissions(dlg_path, 292), OK)
	var fail_rec := panel4.apply_pending_recovery()
	assert_false(bool(fail_rec.get("saved", true)))
	assert_error_code(FileAccess.set_unix_permissions(dlg_path, 420), OK)
	var live_dlg4 := (panel4.state.get_content_bundle().get("dialogues") as Array)[0] as DeclarativeDialogueResource
	var live_act4 := live_dlg4.nodes[0].actions[0]
	assert_eq(int(live_act4.custom_params["seed"]), 1800000000, "写盘失败后内存暂时停在已恢复的 1800000000")
	# 用户修复权限后改主意想放弃旧副本：仅改 title="after"，在冲突框选「放弃此前修改并继续」
	var h4: _ActionParamsScript = _ActionParamsScript.new()
	h4.action_applied.connect(panel4.on_workbench_action_applied)
	h4.set_recovery_conflict_resolver(Callable(panel4, &"request_recovery_conflict_resolution"))
	h4.bind_target(live_act4, panel4.state, ur4)
	(h4.get_field_widget_map()["title"]["editor"] as LineEdit).text = "after"
	var req_disc_a := h4.apply_custom_action_changes()
	assert_eq(String(req_disc_a.get("awaiting", "")), "recovery_conflict")
	panel4.recovery_confirm_dialog.custom_action.emit(&"discard_recovery")
	assert_false(panel4.state.has_pending_recovery_for_path(dlg_path))
	assert_eq(int(live_act4.custom_params["seed"]), 1700000000, "放弃此前修改后绝不得复活已放弃的 seed=1800000000")
	assert_eq(String(live_act4.custom_params["title"]), "after", "本次新修改的 title='after' 必须生效")
	h4.free()

	# ---------- Blocking #2 路径 B：恢复写盘失败后对副本头部条目点移除 -> 选「放弃此前修改并继续」不得误删磁盘首项 item_a ----------
	var live_b4 := panel4.state.get_content_bundle() as ContentBundleResource
	# 将 item_new 插到头部 [item_new, item_a, item_b] 并生成恢复副本
	var b_snap := ContentBundleResource.new()
	b_snap.items = [ResourceLoader.load(item_new_path), ResourceLoader.load(item_a_path), ResourceLoader.load(item_b_path)]
	b_snap.dialogues = [ResourceLoader.load(dlg_path)]
	assert_true(bool(_RecoveryScript.write_external_backups(proj_path, rec_dir, [{"path": bundle_path, "resource": b_snap, "reason": "unauthorized_default"}])["ok"]))
	assert_error_code(FileAccess.set_unix_permissions(bundle_path, 292), OK)
	var fail_rec_b := panel4.state.apply_pending_recovery_for_path(bundle_path)
	assert_false(bool(fail_rec_b.get("saved", true)))
	assert_error_code(FileAccess.set_unix_permissions(bundle_path, 420), OK)
	assert_eq(live_b4.items.size(), 3)
	assert_eq(String(live_b4.items[0].id), "pr:item_new")
	# 用户点击移除索引 0 (item_new) -> 弹冲突框 -> 选「放弃此前修改并继续」-> 缓存回滚为 [item_a, item_b]，item_new 不存在，绝不得按旧索引 0 误删 item_a！
	var req_rm_b := panel4.remove_content_resource_ref("items", 0)
	assert_eq(String(req_rm_b.get("awaiting", "")), "recovery_conflict")
	panel4.recovery_confirm_dialog.custom_action.emit(&"discard_recovery")
	assert_false(panel4.state.has_pending_recovery_for_path(bundle_path))
	assert_eq(live_b4.items.size(), 2, "放弃副本回滚后原索引 0 不得误删磁盘首项 item_a")
	assert_eq(String(live_b4.items[0].id), "pr:item_a")
	assert_eq(String(live_b4.items[1].id), "pr:item_b")

	# ---------- 非阻塞 #2：resourcepack 非法映射输入必须在弹冲突框前拦截且不触碰恢复副本 ----------
	var rp_proj := tmp.path_join("rp_precheck.tres")
	assert_true(bool(panel4.save_external_data_from_editor()["ok"]))
	assert_true(bool(panel4.create_project_from_inputs(rp_proj, "rp_pre", "预检资源包", "resourcepack")["ok"]))
	assert_true(bool(panel4.state.set_resource_file("rp_pre:img/a", tmp.path_join("a.png"), false)["ok"]))
	assert_error_code(FileAccess.set_unix_permissions(rp_proj, 292), OK)
	assert_true(bool(panel4.prepare_for_plugin_disable()["backup_written"]))
	assert_error_code(FileAccess.set_unix_permissions(rp_proj, 420), OK)
	_cleanup_panel(panel4, cur_root)
	ur4.free()

	var panel5 := _create_panel(cur_root)
	panel5.state.recovery_dir_override = rec_dir
	assert_true(bool(panel5.open_project_file(rp_proj)["ok"]))
	panel5.recovery_confirm_dialog.canceled.emit() # 稍后处理
	assert_true(panel5.state.has_pending_recovery_for_path(rp_proj))
	panel5.assets_tab.asset_mapping_set_requested.emit("BAD_ID", tmp.path_join("x.exe"), false)
	assert_false(panel5.has_pending_recovery_conflict(), "非法资源映射输入应在冲突弹窗前被预检拦截")
	assert_true(panel5.state.has_pending_recovery_for_path(rp_proj), "预检拦截不得删除待处理副本")
	panel5.assets_tab.asset_mapping_remove_requested.emit("rp_pre:not_exist", false)
	assert_false(panel5.has_pending_recovery_conflict(), "移除不存在映射应在冲突弹窗前被预检拦截")
	assert_true(panel5.state.has_pending_recovery_for_path(rp_proj))
	_cleanup_panel(panel5, cur_root)


func test_r2_mounted_inspector_helper_syncs_after_recovery_discard_and_keeps_untouched_scalars() -> void:
	var tmp := _make_temp_dir("b3b_r2_sync")
	var rec_dir := tmp.path_join("rec_r2")
	var proj_path := tmp.path_join("pack_r2.tres")
	var bundle_path := tmp.path_join("bundle_r2.tres")
	var dlg_path := tmp.path_join("dlg_r2.tres")
	var snap_path := tmp.path_join("snap_r2.json")

	var cat := ActionCatalog.new()
	cat.register_builtin_actions()
	cat.register_action("multi_scalar", {
		"seed": {"type": "int", "required": true},
		"title": {"type": "string", "required": true},
		"loud": {"type": "bool", "required": true},
		"note": {"type": "string", "required": false},
	}, func(_w: WorldState, _p: Dictionary) -> Error: return OK)
	var manifest := PackCapabilityManifest.new()
	manifest.allowed_action_names = PackedStringArray(["set_flag", "multi_scalar"])
	_write_text(snap_path, JSON.stringify(manifest.export_creator_snapshot("0.1.0", cat)))

	var act := ActionCallResource.new()
	act.kind = ActionCallResource.Kind.CUSTOM
	act.custom_action_name = "multi_scalar"
	act.custom_params = {"seed": 1700000000, "title": "before", "loud": false}
	var dn := DialogueNodeResource.new()
	dn.node_id = "start"
	dn.speaker = "守望者"
	dn.text = "初始"
	dn.next_node_id = "END"
	dn.actions = [act]
	var dlg := DeclarativeDialogueResource.new()
	dlg.id = "pr2:dlg"
	dlg.nodes = [dn]
	assert_error_code(ResourceSaver.save(dlg, dlg_path), OK)
	var bundle := ContentBundleResource.new()
	bundle.dialogues = [ResourceLoader.load(dlg_path)]
	assert_error_code(ResourceSaver.save(bundle, bundle_path), OK)

	var cur_root: Array = [null]
	var ur := UndoRedo.new()
	var refresh_calls: Array[int] = [0]
	var helper_holder: Array = [null]
	var panel := _create_panel(cur_root, [[]], ur)
	panel.state.recovery_dir_override = rec_dir
	assert_true(bool(panel.create_project_from_inputs(proj_path, "pr2", "R2同步包", "datapack")["ok"]))
	assert_true(bool(panel.attach_existing_content_bundle(bundle_path)["ok"]))
	assert_true(bool(panel.load_snapshot_file(snap_path)["ok"]))
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))

	# 1. 修改 title="recovered_v2"、loud=true、启用可选 note="keep" -> 禁用生成恢复副本
	var live_dlg := (panel.state.get_content_bundle().get("dialogues") as Array)[0] as DeclarativeDialogueResource
	var live_act := live_dlg.nodes[0].actions[0]
	var h1: _ActionParamsScript = _ActionParamsScript.new()
	h1.action_applied.connect(panel.on_workbench_action_applied)
	h1.bind_target(live_act, panel.state, ur)
	var fw1 := h1.get_field_widget_map()
	(fw1["title"]["editor"] as LineEdit).text = "recovered_v2"
	(fw1["loud"]["editor"] as CheckBox).button_pressed = true
	(fw1["note"]["enable_check"] as CheckBox).button_pressed = true
	(fw1["note"]["editor"] as LineEdit).text = "keep"
	assert_true(bool(h1.apply_custom_action_changes()["ok"]))
	assert_true((panel.prepare_for_plugin_disable()["ext_backups_written"] as Array).has(dlg_path))
	h1.free()
	_cleanup_panel(panel, cur_root)
	ur.free()

	# 2. 重启面板，在点击「恢复并保存」前就挂载了 Inspector 助手（显示磁盘旧值 before/false/未勾选 note）
	var ur2 := UndoRedo.new()
	var panel2 := _create_panel(cur_root, [[]], ur2)
	panel2.state.recovery_dir_override = rec_dir
	panel2.set_editor_bridge({
		"get_edited_scene_root": func() -> Node: return cur_root[0] as Node,
		"get_unsaved_scenes": func() -> PackedStringArray: return PackedStringArray(),
		"get_undo_redo": func() -> Variant: return ur2,
		"get_inspected_object": func() -> Object: return null,
		"get_selected_nodes": func() -> Array: return [],
		"refresh_inspected_action": func() -> void:
			refresh_calls[0] += 1
			if helper_holder[0] != null and is_instance_valid(helper_holder[0]):
				(helper_holder[0] as Object).call("refresh_from_target"),
	})
	assert_true(bool(panel2.open_project_file(proj_path)["ok"]))
	assert_true(bool(panel2.load_snapshot_file(snap_path)["ok"]))
	var live_dlg2 := (panel2.state.get_content_bundle().get("dialogues") as Array)[0] as DeclarativeDialogueResource
	var live_act2 := live_dlg2.nodes[0].actions[0]
	var h2: _ActionParamsScript = _ActionParamsScript.new()
	helper_holder[0] = h2
	h2.action_applied.connect(panel2.on_workbench_action_applied)
	h2.set_recovery_conflict_resolver(Callable(panel2, &"request_recovery_conflict_resolution"))
	h2.bind_target(live_act2, panel2.state, ur2)
	assert_eq((h2.get_field_widget_map()["title"]["editor"] as LineEdit).text, "before")

	# 点击启动恢复「恢复并保存」-> 必须自动触发 refresh_inspected_action 同步表单！
	var ref_before: int = refresh_calls[0]
	var rec_ok := panel2.apply_pending_recovery()
	assert_true(bool(rec_ok["ok"]) and bool(rec_ok["saved"]))
	assert_true(refresh_calls[0] > ref_before, "apply_pending_recovery 必须触发刷新已挂载的 Inspector 助手")
	var fw2 := h2.get_field_widget_map()
	assert_eq((fw2["title"]["editor"] as LineEdit).text, "recovered_v2", "恢复后 Inspector 助手必须同步显示 recovered_v2")
	assert_true((fw2["loud"]["editor"] as CheckBox).button_pressed, "恢复后 Inspector 助手必须同步显示 loud=true")
	assert_true((fw2["note"]["enable_check"] as CheckBox).button_pressed, "恢复后 Inspector 助手必须同步勾选可选 note")
	assert_eq((fw2["note"]["editor"] as LineEdit).text, "keep")

	# 仅改 seed=1800000000 并应用 -> title/loud/note 必须完好无损
	(fw2["seed"]["editor"] as LineEdit).text = "1800000000"
	assert_true(bool(h2.apply_custom_action_changes()["ok"]))
	assert_eq(int(live_act2.custom_params["seed"]), 1800000000)
	assert_eq(String(live_act2.custom_params["title"]), "recovered_v2")
	assert_eq(bool(live_act2.custom_params["loud"]), true)
	assert_eq(String(live_act2.custom_params["note"]), "keep")

	# 3. 纵深防御：即使未手动刷新表单，直接修改底层 live_act2 的 title/loud/新增可选 note 后仅在表单改 seed -> 未改动标量与未触碰可选键不得被陈旧控件覆写或删除！
	h2.refresh_from_target()
	live_act2.custom_params = {"seed": 1800000000, "title": "from_native_inspector", "loud": false, "note": "keep"}
	(h2.get_field_widget_map()["seed"]["editor"] as LineEdit).text = "1850000000"
	assert_true(bool(h2.apply_custom_action_changes()["ok"]))
	assert_eq(int(live_act2.custom_params["seed"]), 1850000000)
	assert_eq(String(live_act2.custom_params["title"]), "from_native_inspector", "未改动 string 字段不得被陈旧控件覆写")
	assert_eq(bool(live_act2.custom_params["loud"]), false, "未改动 bool 字段不得被陈旧控件覆写")

	# 未勾选的初始缺席可选键，若外部新增了 note，未触碰复选框时绝不得被误删
	live_act2.custom_params = {"seed": 1850000000, "title": "x", "loud": false}
	h2.refresh_from_target()
	assert_false((h2.get_field_widget_map()["note"]["enable_check"] as CheckBox).button_pressed)
	live_act2.custom_params["note"] = "added_elsewhere"
	(h2.get_field_widget_map()["seed"]["editor"] as LineEdit).text = "1860000000"
	assert_true(bool(h2.apply_custom_action_changes()["ok"]))
	assert_eq(String(live_act2.custom_params.get("note", "")), "added_elsewhere", "未触碰的可选键不得被未勾选控件静默删除")

	# 4. 整包 discard_pending_recovery() 也必须刷新已挂载的 Inspector 助手，防止写盘失败后放弃再改其他字段复活旧值！
	assert_true(bool(panel2.save_external_data_from_editor()["ok"]))
	h2.refresh_from_target()
	(h2.get_field_widget_map()["title"]["editor"] as LineEdit).text = "will_discard"
	assert_true(bool(h2.apply_custom_action_changes()["ok"]))
	assert_true((panel2.prepare_for_plugin_disable()["ext_backups_written"] as Array).has(dlg_path))
	if _supports_posix_perms():
		assert_error_code(FileAccess.set_unix_permissions(dlg_path, 292), OK)
		panel2._pending_recovery_info = panel2.state.get_pending_recovery_info(proj_path)
		var f_rec := panel2.apply_pending_recovery()
		assert_false(bool(f_rec.get("saved", true)))
		assert_error_code(FileAccess.set_unix_permissions(dlg_path, 420), OK)
		assert_eq((h2.get_field_widget_map()["title"]["editor"] as LineEdit).text, "will_discard")
		var ref_before_disc: int = refresh_calls[0]
		panel2.discard_pending_recovery()
		assert_true(refresh_calls[0] > ref_before_disc, "discard_pending_recovery 必须触发刷新已挂载的 Inspector 助手")
		assert_eq((h2.get_field_widget_map()["title"]["editor"] as LineEdit).text, "x", "放弃副本后表单必须同步回到磁盘值 x")
		(h2.get_field_widget_map()["seed"]["editor"] as LineEdit).text = "1870000000"
		assert_true(bool(h2.apply_custom_action_changes()["ok"]))
		assert_eq(String(live_act2.custom_params["title"]), "x", "放弃后继续编辑其他字段绝不得复活 will_discard")
		assert_eq(int(live_act2.custom_params["seed"]), 1870000000)

	helper_holder[0] = null
	h2.free()
	_cleanup_panel(panel2, cur_root)
	ur2.free()


# ------------------------------------------------------------------------------
# 局部辅助
# ------------------------------------------------------------------------------

func _create_panel(cur_root: Array, selected_nodes: Array = [[]], undo_redo_obj: Variant = null, inspected_holder: Array = [null]) -> _PanelScript:
	var p: _PanelScript = _PanelScript.new()
	p.set_editor_bridge({
		"get_edited_scene_root": func() -> Node:
			return cur_root[0] as Node,
		"get_unsaved_scenes": func() -> PackedStringArray:
			return PackedStringArray(),
		"get_undo_redo": func() -> Variant:
			return undo_redo_obj,
		"get_inspected_object": func() -> Object:
			return inspected_holder[0] as Object,
		"get_selected_nodes": func() -> Array:
			return selected_nodes[0] as Array,
		"open_scene": func(sp: String) -> void:
			if cur_root[0] != null and is_instance_valid(cur_root[0]):
				(cur_root[0] as Node).free()
			var ps := ResourceLoader.load(sp, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
			var inst := ps.instantiate() if ps != null else null
			if inst != null:
				inst.scene_file_path = sp
			cur_root[0] = inst
			p.on_scene_changed(inst),
		"save_specific_scenes": func(_paths: Array[String]) -> Dictionary:
			return {"ok": true},
		"edit_node": func(_n: Node) -> void:
			pass,
		"select_node": func(_n: Node) -> void:
			pass,
		"inspect_object": func(_o: Object, _f: String = "") -> void:
			pass,
	})
	return p


func _cleanup_panel(panel: _PanelScript, cur_root: Array) -> void:
	if cur_root[0] != null and is_instance_valid(cur_root[0]):
		(cur_root[0] as Node).free()
		cur_root[0] = null
	panel.shutdown()
	panel.free()


static func _index_layers_by_name(layers: Array) -> Dictionary:
	var out := {}
	for l_raw in layers:
		var l := l_raw as Dictionary
		out[String(l["name"])] = l
	return out


static func _index_exported_layers(room_dict: Dictionary) -> Dictionary:
	var out := {}
	for l_raw in (room_dict.get("tile_layers", []) as Array):
		var l := l_raw as Dictionary
		out[String(l["name"])] = l
	return out


static func _select_option_by_meta(opt: OptionButton, meta_val: String) -> void:
	for i in range(opt.item_count):
		if String(opt.get_item_metadata(i)) == meta_val:
			opt.select(i)
			return


static func _has_option_meta(opt: OptionButton, meta_val: String) -> bool:
	for i in range(opt.item_count):
		if String(opt.get_item_metadata(i)) == meta_val:
			return true
	return false


static func _poll_panel_until_idle(panel: _PanelScript, timeout_ms: int) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		panel._process(0.05)
		if not panel.runner.is_busy():
			return true
		OS.delay_msec(20)
	return false


func _make_temp_dir(prefix: String) -> String:
	_seq += 1
	var p := OS.get_temp_dir().path_join("%s_%d_%d" % [prefix, OS.get_process_id(), _seq])
	DirAccess.make_dir_recursive_absolute(p)
	_temp_dirs.append(p)
	return p


static func _supports_posix_perms() -> bool:
	return OS.has_feature("linuxbsd") or OS.has_feature("macos") or OS.has_feature("bsd")


static func _write_text(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(text)
		f.close()


static func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	var d := DirAccess.open(path)
	if d == null:
		return
	d.include_hidden = true
	d.include_navigational = false
	d.list_dir_begin()
	while true:
		var n := d.get_next()
		if n.is_empty():
			break
		var full := path.path_join(n)
		if d.is_link(n) or not DirAccess.dir_exists_absolute(full):
			DirAccess.remove_absolute(full)
		else:
			_remove_tree(full)
	d.list_dir_end()
	DirAccess.remove_absolute(path)
