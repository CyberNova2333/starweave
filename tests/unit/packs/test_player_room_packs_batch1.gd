# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## Step 5D 第一批：最小玩家房间创作与游玩闭环回归测试。
## 覆盖：原生 Godot 场景提取与目录/ZIP 导出、128x128 俯视与 256x32 横版真实地图实验、
## 沙盒开放门锚点无硬编码接入（进房/移动/碰撞/交互/返回）、授权房间覆写、
## 双包独占门锚点双序冲突裁决与移包恢复、未开放能力与不支持属性诊断，以及可选资源包贴图与无包回退。

const _MAIN_SCENE := preload("res://samples/sandbox/main.tscn")

var _hosts: Array[Node] = []
var _tmp_dirs: Array[String] = []


func after_each() -> void:
	for h in _hosts:
		if is_instance_valid(h):
			_stop_audio_recursive(h)
			h.free()
	_hosts.clear()
	for d in _tmp_dirs:
		_remove_tree(d)
	_tmp_dirs.clear()


static func _stop_audio_recursive(node: Node) -> void:
	if node is AudioStreamPlayer:
		var asp := node as AudioStreamPlayer
		asp.stop()
		asp.stream = null
	for child in node.get_children():
		if child is Node and is_instance_valid(child):
			_stop_audio_recursive(child as Node)


func test_dir_and_zip_room_roundtrip_physics_collision_resourcepack_and_fallback() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var tmp := _make_temp_abs_dir("b1_roundtrip")

	# 1. 在 Godot 原生场景构建含正交 TileMapLayer（独立视觉层 + 实心碰撞层）、矩形补充碰撞、出生点、出口与交互标记的房间
	var room_scene := _make_sample_tile_room_scene("base:village", "default", 16)
	var proj := PackProjectResource.new()
	proj.pack_id = "pack_alpha"
	proj.kind = "datapack"
	proj.version = "1.0.0"
	proj.display_name = "测试房间包"
	proj.room_entries.append({
		"id": "pack_alpha:courtyard",
		"scene": room_scene,
		"display_name": "玩家庭院",
		"exploration_mode_id": "",
		"portal_anchor_id": "village_north_gate",
		"portal_target_entry_id": "default",
		"portal_label": "前往玩家庭院",
		"tile_layer_atlases": {"ground": "rp_tiles:atlas/courtyard"},
	})

	var manifest := PackCapabilityManifest.new()
	manifest.allowed_exploration_modes = PackedStringArray([""])
	manifest.add_portal_anchor("village_north_gate", "base:village", Vector2(320.0, 88.0), Vector2(48.0, 24.0), "default", "北门扩展入口")
	var snap := PackCapabilityManifest.from_creator_snapshot(manifest.export_creator_snapshot("0.1.0"))

	# 分别导出为目录包和 .zip 包，并确认产物不含任何 .gd / .tscn / .tres / .pck
	var dir_out := tmp.path_join("pack_alpha_dir")
	var zip_out := tmp.path_join("pack_alpha.zip")
	var dir_res := PackExporter.export_pack_to_directory(proj, dir_out, snap)
	var zip_res := PackExporter.export_pack_to_zip(proj, zip_out, snap)
	assert_true(bool(dir_res["ok"]), "目录导出应成功：" + str(dir_res["diagnostics"]))
	assert_true(bool(zip_res["ok"]), "ZIP 导出应成功：" + str(zip_res["diagnostics"]))
	for rel in (dir_res["files"] as PackedStringArray):
		assert_false(rel.ends_with(".gd") or rel.ends_with(".tscn") or rel.ends_with(".tres") or rel.ends_with(".pck"), "导出包严禁含脚本或场景：" + rel)

	# 制作可选 PNG 瓦片图集 resourcepack（ZIP）验证 get_resource_bytes() 真实加载与无包回退不改碰撞
	var png_path := tmp.path_join("tileset.png")
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.25, 0.55, 0.45, 1.0))
	assert_error_code(img.save_png(png_path), OK)
	var rp_proj := PackProjectResource.new()
	rp_proj.pack_id = "rp_tiles"
	rp_proj.kind = "resourcepack"
	rp_proj.version = "1.0.0"
	rp_proj.add_resource_file("rp_tiles:atlas/courtyard", png_path)
	var rp_zip := tmp.path_join("rp_tiles.zip")
	var rp_exp := PackExporter.export_pack_to_zip(rp_proj, rp_zip, snap)
	assert_true(bool(rp_exp["ok"]), "资源包 ZIP 导出应成功：" + str(rp_exp["diagnostics"]))

	# 分别验证 [目录包 + 资源包] 与 [ZIP 包（无资源包回退）] 的实际加载、重建、碰撞与交互
	for case_idx in range(2):
		var pack_list := PackedStringArray([dir_out, rp_zip]) if case_idx == 0 else PackedStringArray([zip_out])
		var load_res := PackLoader.new().load_packs("0.1.0", {"rooms": {"base:village": {"id": "base:village"}}}, {}, pack_list)
		assert_true(load_res.ok, "PackLoader 加载应成功：" + str(load_res.diagnostics))
		var reg := load_res.registry

		var host := Node2D.new()
		tree.root.add_child(host)
		_hosts.append(host)
		var rt := (preload("res://addons/starweave/runtime/game_runtime.tscn") as PackedScene).instantiate() as GameRuntime
		host.add_child(rt)
		var cfg := RuntimeBootConfig.new()
		cfg.save_dir = tmp.path_join("save_%d" % case_idx)
		cfg.pack_paths = pack_list
		cfg.base_definitions = {"rooms": {"base:village": {"id": "base:village", "display_name": "测试村"}}}
		assert_error_code(rt.boot(cfg), OK)
		assert_error_code(rt.exploration.register_map("base:village", _make_plain_host_room_scene()), OK)

		var prt := PackRoomRuntime.new()
		# 纯默认探索运行时未登记 "side" 时，若清单错误宣称开放 "side" 必须被 Fail-Closed 拦截
		var bad_manifest := _make_sandbox_manifest()
		var bad_setup := prt.setup_player_rooms(rt.content_registry, rt.exploration, bad_manifest)
		assert_false(bool(bad_setup["ok"]), "未注册具名模式时声明开放 side 必须返回 UNREGISTERED_OPEN_MODE")
		assert_true(_has_diag_code(bad_setup["diagnostics"], "UNREGISTERED_OPEN_MODE"))

		var setup := prt.setup_player_rooms(rt.content_registry, rt.exploration, manifest)
		assert_true(bool(setup["ok"]), "PackRoomRuntime 注册玩家房间应成功：" + str(setup["diagnostics"]))
		assert_true(rt.exploration.has_map("pack_alpha:courtyard"))

		assert_error_code(await rt.exploration.enter_map("pack_alpha:courtyard", "default", {}, &"", 0.0), OK)
		var room := rt.exploration.get_active_room()
		assert_true(room != null)
		assert_eq(rt.rooms_container.get_child_count(), 1, "单活动地图不变量必须保持")
		assert_error_code(AuthoringRuntimeHelper.bind_room_triggers(room, rt.exploration), OK)

		# 验证贴图加载（有资源包时为 64x64 自定义图集；移除资源包时自动程序化回退）
		var ground_layer := room.get_node("TileLayers/ground") as TileMapLayer
		var src_atlas := ground_layer.tile_set.get_source(0) as TileSetAtlasSource
		if case_idx == 0:
			assert_eq(src_atlas.texture.get_size(), Vector2(64.0, 64.0), "安装 resourcepack 时应应用自定义 PNG 图集")
		else:
			assert_true(src_atlas.texture != null and src_atlas.texture.get_size().x >= 16.0, "无 resourcepack 时应自动程序化回退")

		# 验证实心碰撞层物理阻挡（玩家朝顶部 y=0 实心瓦片墙移动不得穿墙）
		var player := room.get_node("Player") as CharacterBody2D
		player.position = Vector2(96.0, 26.0)
		var ev_up := InputEventKey.new()
		ev_up.physical_keycode = KEY_UP
		ev_up.keycode = KEY_UP
		ev_up.pressed = true
		rt.input.feed_input_event(ev_up)
		await _step_physics(tree, 12)
		ev_up.pressed = false
		rt.input.feed_input_event(ev_up)
		await _step_physics(tree, 2)
		assert_true(player.position.y >= 16.0, "实心 TileMapLayer 墙体在有无资源包下都必须阻挡穿墙（y=%.1f）" % player.position.y)

		# 验证交互标记触发
		var seen_inter: Array[String] = []
		rt.exploration.interaction_requested.connect(func(iid: String, _p: Dictionary) -> void: seen_inter.append(iid))
		player.position = Vector2(144.0, 120.0)
		await _step_physics(tree, 2)
		_press_key(rt.input, KEY_Z)
		await _step_physics(tree, 2)
		assert_eq(seen_inter, ["pack_alpha:statue"], "玩家房间内的 InteractableMarker2D 必须可交互")

		# 验证切房失败（目标未注册）时遵守 ADR-0009 保留当前玩家房间
		assert_ne(await rt.exploration.enter_map("missing:room", "default", {}, &"", 0.0), OK)
		assert_eq(rt.exploration.get_active_map_id(), "pack_alpha:courtyard", "切房失败必须保留原玩家房间")
		assert_eq(rt.rooms_container.get_child_count(), 1)


func test_sandbox_open_anchor_entry_move_interact_and_return_without_per_pack_code() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var tmp := _make_temp_abs_dir("b1_sandbox_anchor")
	var village_before := FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://samples/sandbox/rooms/village.tscn"))

	var proj := PackProjectResource.new()
	proj.pack_id = "shrine_demo"
	proj.kind = "datapack"
	proj.version = "1.0.0"
	proj.room_entries.append({
		"id": "shrine_demo:sanctum",
		"scene": _make_sample_tile_room_scene("base:village", "default", 16),
		"display_name": "星尘圣所",
		"exploration_mode_id": "",
		"portal_anchor_id": "village_north_gate",
		"portal_target_entry_id": "default",
		"portal_label": "前往星尘圣所",
	})
	var zip_path := tmp.path_join("shrine_demo.zip")
	var exp_res := PackExporter.export_pack_to_zip(proj, zip_path)
	assert_true(bool(exp_res["ok"]), "圣所 ZIP 导出应成功：" + str(exp_res["diagnostics"]))

	# 原样启动 samples/sandbox/main.tscn（零逐包硬编码），仅传入 pack_paths_override
	var main := _MAIN_SCENE.instantiate() as Node2D
	main.set("save_dir_override", tmp.path_join("saves"))
	main.set("skip_title_on_ready", true)
	main.set("map_transition_fade_sec", 0.0)
	main.set("pack_paths_override", PackedStringArray([zip_path]))
	tree.root.add_child(main)
	_hosts.append(main)

	var rt: GameRuntime = main.runtime
	await _wait_for_map(tree, rt.exploration, "base:village")
	var village := rt.exploration.get_active_room()
	var anchor_portal := village.get_node_or_null("PackAnchorPortal_village_north_gate") as MapPortal2D
	assert_true(anchor_portal != null, "进入第一方村庄时必须自动挂载开放门锚点入口")
	assert_eq(anchor_portal.target_map_id, "shrine_demo:sanctum")

	# 1. 从雾灯村走进开放门锚点 -> 进入玩家新房间
	var v_player := village.get_node("Player") as CharacterBody2D
	v_player.position = anchor_portal.position
	await _wait_for_map(tree, rt.exploration, "shrine_demo:sanctum")
	assert_eq(rt.exploration.get_active_map_id(), "shrine_demo:sanctum", "穿过开放门锚点应进入玩家房间")
	assert_eq(rt.rooms_container.get_child_count(), 1)

	# 2. 在玩家房间内移动、撞矩形补充碰撞墙并触发交互
	var p_room := rt.exploration.get_active_room()
	var p_player := p_room.get_node("Player") as CharacterBody2D
	p_player.position = Vector2(144.0, 120.0)
	await _step_physics(tree, 2)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 2)
	var hud := main.get_node("SandboxHud")
	assert_true(String(hud.call("get_last_toast_text")).contains("古老石碑"), "玩家房间交互应展示通用交互提示")

	# 3. 穿过玩家房间返回门 -> 返回第一方雾灯村
	var exit_portal := p_room.get_node("Portals/ReturnToVillage") as MapPortal2D
	p_player.position = exit_portal.position
	await _wait_for_map(tree, rt.exploration, "base:village")
	assert_eq(rt.exploration.get_active_map_id(), "base:village", "穿过返回门应回到第一方雾灯村")
	assert_eq(rt.rooms_container.get_child_count(), 1)

	# 确认第一方原始 village.tscn 磁盘文件丝毫未被修改
	assert_eq(
		FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://samples/sandbox/rooms/village.tscn")),
		village_before,
		"挂载门锚点绝不得改写第一方原生 .tscn"
	)


func test_authorized_room_override_and_exclusive_portal_anchor_conflict_determinism() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var tmp := _make_temp_abs_dir("b1_conflicts_overrides")

	# 构造两个互不依赖的合法玩家包 A 与 B，同时声明同一独占门锚点 village_north_gate
	var proj_a := PackProjectResource.new()
	proj_a.pack_id = "pack_a"
	proj_a.kind = "datapack"
	proj_a.version = "1.0.0"
	proj_a.room_entries.append({
		"id": "pack_a:hall_a",
		"scene": _make_sample_tile_room_scene("base:village", "default", 16),
		"display_name": "A号大厅",
		"portal_anchor_id": "village_north_gate",
		"portal_target_entry_id": "default",
	})
	var zip_a := tmp.path_join("pack_a.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(proj_a, zip_a)["ok"]))

	var proj_b := PackProjectResource.new()
	proj_b.pack_id = "pack_b"
	proj_b.kind = "datapack"
	proj_b.version = "1.0.0"
	proj_b.room_entries.append({
		"id": "pack_b:hall_b",
		"scene": _make_sample_tile_room_scene("base:village", "default", 16),
		"display_name": "B号大厅",
		"portal_anchor_id": "village_north_gate",
		"portal_target_entry_id": "default",
	})
	var zip_b := tmp.path_join("pack_b.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(proj_b, zip_b)["ok"]))

	var manifest := _make_sandbox_manifest()

	# 1. A -> B 加载顺序：后加载的 pack_b 胜出，且产出 PORTAL_ANCHOR_CONFLICT 警告，宿主村庄仅生成 1 个入口
	var ab := _boot_minimal_pack_host(tree, tmp.path_join("run_ab"), PackedStringArray([zip_a, zip_b]), manifest)
	var ab_setup: Dictionary = ab["setup"]
	assert_true(bool(ab_setup["ok"]))
	var ab_anchors: Dictionary = ab_setup["active_anchors"]
	assert_eq(String(ab_anchors["village_north_gate"]["owner_pack"]), "pack_b", "A->B 顺序下必须由后加载的 pack_b 胜出")
	assert_eq(String(ab_anchors["village_north_gate"]["room_id"]), "pack_b:hall_b")
	assert_true(_has_diag_code(ab_setup["diagnostics"], "PORTAL_ANCHOR_CONFLICT"), "冲突时必须产出 PORTAL_ANCHOR_CONFLICT 诊断")
	var ab_rt: GameRuntime = ab["runtime"]
	assert_error_code(await ab_rt.exploration.enter_map("base:village", "default", {}, &"", 0.0), OK)
	var ab_room := ab_rt.exploration.get_active_room()
	assert_eq((ab["pack_rooms"] as PackRoomRuntime).mount_host_anchor_portals("base:village", ab_room, ab_rt.exploration), 1)
	assert_eq((ab_room.get_node("PackAnchorPortal_village_north_gate") as MapPortal2D).target_map_id, "pack_b:hall_b")

	# 2. B -> A 加载顺序：后加载的 pack_a 胜出（严格证明按加载序而非 list_entry_ids 字母序）
	var ba := _boot_minimal_pack_host(tree, tmp.path_join("run_ba"), PackedStringArray([zip_b, zip_a]), manifest)
	var ba_setup: Dictionary = ba["setup"]
	assert_true(bool(ba_setup["ok"]))
	assert_eq(String(ba_setup["active_anchors"]["village_north_gate"]["owner_pack"]), "pack_a", "B->A 顺序下必须由后加载的 pack_a 胜出")
	assert_eq(String(ba_setup["active_anchors"]["village_north_gate"]["room_id"]), "pack_a:hall_a")
	assert_true(_has_diag_code(ba_setup["diagnostics"], "PORTAL_ANCHOR_CONFLICT"))

	# 3. 移除 pack_b 后仅保留 pack_a：无冲突诊断，正常挂载 pack_a:hall_a
	var a_only := _boot_minimal_pack_host(tree, tmp.path_join("run_a_only"), PackedStringArray([zip_a]), manifest)
	var a_setup: Dictionary = a_only["setup"]
	assert_true(bool(a_setup["ok"]))
	assert_false(_has_diag_code(a_setup["diagnostics"], "PORTAL_ANCHOR_CONFLICT"), "移除冲突包后不应再报冲突")
	assert_eq(String(a_setup["active_anchors"]["village_north_gate"]["room_id"]), "pack_a:hall_a")

	# 4. 授权房间覆写（rooms/base:village）：开放目标时生效，未开放目标时拒绝
	var proj_ov := PackProjectResource.new()
	proj_ov.pack_id = "pack_ov"
	proj_ov.kind = "datapack"
	proj_ov.version = "1.0.0"
	proj_ov.declared_overrides = PackedStringArray(["rooms/base:village"])
	proj_ov.room_entries.append({
		"id": "base:village",
		"scene": _make_sample_tile_room_scene("base:village", "default", 16),
		"display_name": "改造后的雾灯村",
	})
	var zip_ov := tmp.path_join("pack_ov.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(proj_ov, zip_ov)["ok"]))

	# 未开放覆写时 PackLoader 拒绝 OVERRIDE_NOT_ALLOWED
	var deny_load := PackLoader.new().load_packs("0.1.0", {"rooms": {"base:village": {"id": "base:village"}}}, {}, PackedStringArray([zip_ov]))
	assert_false(deny_load.ok)
	assert_true(deny_load.has_code("OVERRIDE_NOT_ALLOWED"))

	# 开放 rooms/base:village 后，运行期正式以玩家数据房间替换 base:village
	var ov_manifest := _make_sandbox_manifest()
	ov_manifest.open_override_targets = PackedStringArray(["rooms/base:village"])
	var ov_host := _boot_minimal_pack_host(tree, tmp.path_join("run_ov"), PackedStringArray([zip_ov]), ov_manifest)
	assert_true(bool(ov_host["setup"]["ok"]), "授权覆写房间应注册成功")
	var ov_rt: GameRuntime = ov_host["runtime"]
	assert_eq(ov_rt.content_registry.get_entry_owner("rooms", "base:village"), "pack_ov")
	assert_error_code(await ov_rt.exploration.enter_map("base:village", "default", {}, &"", 0.0), OK)
	assert_true(ov_rt.exploration.get_active_room().get_node_or_null("TileLayers/ground") != null, "进入覆写后的 base:village 应为玩家重建房间")


func test_real_scale_maps_128x128_topdown_and_256x32_sidescroll_export_load_and_play() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var tmp := _make_temp_abs_dir("b1_scale_maps")
	var manifest := _make_sandbox_manifest()

	# 实验 A：128x128 常规五层俯视 RPG 地图（完整地面 + 道路修饰 + 建筑墙体 + 前景装饰 + 独立碰撞 + 矩形补充碰撞 + 出生点/出口/交互）
	var scene_a := _make_exp_a_topdown_128x128_scene()
	var proj_a := PackProjectResource.new()
	proj_a.pack_id = "map_exp_a"
	proj_a.kind = "datapack"
	proj_a.version = "1.0.0"
	proj_a.room_entries.append({
		"id": "map_exp_a:overworld_128",
		"scene": scene_a,
		"display_name": "128x128 俯视测试村",
		"exploration_mode_id": "",
		"portal_anchor_id": "village_north_gate",
		"portal_target_entry_id": "default",
	})
	var t_exp_a0 := Time.get_ticks_usec()
	var dir_a := tmp.path_join("exp_a_128_dir")
	var zip_a := tmp.path_join("exp_a_128.zip")
	var res_a_dir := PackExporter.export_pack_to_directory(proj_a, dir_a)
	var res_a := PackExporter.export_pack_to_zip(proj_a, zip_a)
	var exp_a_ms := (Time.get_ticks_usec() - t_exp_a0) / 1000.0
	assert_true(bool(res_a_dir["ok"]) and bool(res_a["ok"]), "实验 A 128x128 导出应成功：" + str(res_a["diagnostics"]))

	# 实验 B：256x32 常规四层横版长廊（背景墙 + 背景装饰 + 地形平台实心层 + 前景 + 矩形碰撞 + 出生点/出口/交互）
	var scene_b := _make_exp_b_sidescroll_256x32_scene()
	var proj_b := PackProjectResource.new()
	proj_b.pack_id = "map_exp_b"
	proj_b.kind = "datapack"
	proj_b.version = "1.0.0"
	proj_b.room_entries.append({
		"id": "map_exp_b:corridor_256",
		"scene": scene_b,
		"display_name": "256x32 横版长廊",
		"exploration_mode_id": "side",
	})
	var t_exp_b0 := Time.get_ticks_usec()
	var dir_b := tmp.path_join("exp_b_256_dir")
	var zip_b := tmp.path_join("exp_b_256.zip")
	var res_b_dir := PackExporter.export_pack_to_directory(proj_b, dir_b)
	var res_b := PackExporter.export_pack_to_zip(proj_b, zip_b)
	var exp_b_ms := (Time.get_ticks_usec() - t_exp_b0) / 1000.0
	assert_true(bool(res_b_dir["ok"]) and bool(res_b["ok"]), "实验 B 256x32 导出应成功：" + str(res_b["diagnostics"]))

	var mem_before := Performance.get_monitor(Performance.MEMORY_STATIC)
	var t_load0 := Time.get_ticks_usec()
	var host_bundle := _boot_minimal_pack_host(tree, tmp.path_join("scale_run"), PackedStringArray([zip_a, zip_b]), manifest)
	var total_load_build_ms := (Time.get_ticks_usec() - t_load0) / 1000.0
	var mem_after := Performance.get_monitor(Performance.MEMORY_STATIC)
	assert_true(bool(host_bundle["setup"]["ok"]), "两张真实规模地图运行期加载与重建应全部成功")

	var rt: GameRuntime = host_bundle["runtime"]
	var room_a_dict := rt.content_registry.get_entry("rooms", "map_exp_a:overworld_128")
	var room_b_dict := rt.content_registry.get_entry("rooms", "map_exp_b:corridor_256")
	var tiles_a := _count_room_tiles(room_a_dict)
	var tiles_b := _count_room_tiles(room_b_dict)
	assert_true(tiles_a > 20000 and tiles_a <= 65536, "实验 A 非空瓦片总数应 > 20000，实际=%d" % tiles_a)
	assert_true(tiles_b > 10000 and tiles_b <= 65536, "实验 B 非空瓦片总数应 > 10000，实际=%d" % tiles_b)

	# 实际进入实验 A（俯视）与实验 B（横版）并验证移动、碰撞、交互和返回
	assert_error_code(await rt.exploration.enter_map("map_exp_a:overworld_128", "default", {}, &"", 0.0), OK)
	assert_true(rt.exploration.get_active_mode() is TopDownExplorationMode)
	var ra := rt.exploration.get_active_room()
	assert_eq(ra.get_node("TileLayers").get_child_count(), 5, "实验 A 应重建全部 5 个瓦片图层")
	var pa := ra.get_node("Player") as CharacterBody2D
	assert_true(pa.position.is_equal_approx(Vector2(1024.0, 1024.0)))

	assert_error_code(await rt.exploration.enter_map("map_exp_b:corridor_256", "default", {}, &"", 0.0), OK)
	assert_true(rt.exploration.get_active_mode() is SideScrollExplorationMode, "实验 B 256x32 横版地图应自动启用横版探索模式")
	var rb := rt.exploration.get_active_room()
	assert_eq(rb.get_node("TileLayers").get_child_count(), 4, "实验 B 应重建全部 4 个瓦片图层")
	var pb := rb.get_node("Player") as CharacterBody2D
	var start_x := pb.position.x
	var ev_r := InputEventKey.new()
	ev_r.physical_keycode = KEY_RIGHT
	ev_r.keycode = KEY_RIGHT
	ev_r.pressed = true
	rt.input.feed_input_event(ev_r)
	await _step_physics(tree, 8)
	ev_r.pressed = false
	rt.input.feed_input_event(ev_r)
	await _step_physics(tree, 2)
	assert_true(pb.position.x > start_x + 5.0, "256x32 横版房间内主角应正常向右移动")
	assert_true(pb.position.y < 460.0, "256x32 横版地面实心瓦片应承托重力不穿透下落")
	# 返回第一方村庄
	assert_error_code(await rt.exploration.enter_map("base:village", "default", {}, &"", 0.0), OK)
	assert_eq(rt.exploration.get_active_map_id(), "base:village")

	var zip_a_bytes := FileAccess.get_file_as_bytes(zip_a).size()
	var zip_b_bytes := FileAccess.get_file_as_bytes(zip_b).size()
	var json_a_bytes := FileAccess.get_file_as_bytes(dir_a.path_join("data/rooms/map_exp_a__overworld_128.json")).size()
	var json_b_bytes := FileAccess.get_file_as_bytes(dir_b.path_join("data/rooms/map_exp_b__corridor_256.json")).size()
	print("[MAP_EXP_METRICS] ExpA_128x128: tiles=%d json=%.1fKiB zip=%.1fKiB exp_dir+zip=%.2fms | ExpB_256x32: tiles=%d json=%.1fKiB zip=%.1fKiB exp_dir+zip=%.2fms | boot+rebuild=%.2fms mem_delta=%.2fMiB" % [
		tiles_a, json_a_bytes / 1024.0, zip_a_bytes / 1024.0, exp_a_ms,
		tiles_b, json_b_bytes / 1024.0, zip_b_bytes / 1024.0, exp_b_ms,
		total_load_build_ms,
		(mem_after - mem_before) / (1024.0 * 1024.0),
	])


func test_diagnostics_for_closed_anchors_unauthorized_modes_and_unsupported_authoring() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var tmp := _make_temp_abs_dir("b1_negatives")

	# 1. 不支持的节点、自定义脚本、旋转、非 (1,1) 缩放、ShaderMaterial、非正交 TileSet、斜面瓦片碰撞、CircleShape2D 均须精准报错且带 node_path
	var bad_room := Node2D.new()
	bad_room.name = "BadRoom"
	var entries := Node2D.new()
	entries.name = "Entries"
	var sp := Marker2D.new()
	sp.name = "default"
	entries.add_child(sp)
	bad_room.add_child(entries)

	var bad_cam := Camera2D.new()
	bad_cam.name = "ForbiddenCam"
	bad_room.add_child(bad_cam)

	var bad_script_node := Node2D.new()
	bad_script_node.name = "EvilScriptNode"
	var evil_scr := GDScript.new()
	evil_scr.source_code = "extends Node2D\n"
	evil_scr.reload()
	bad_script_node.set_script(evil_scr)
	bad_room.add_child(bad_script_node)

	var bad_solid := StaticBody2D.new()
	bad_solid.name = "RotatedCircleWall"
	bad_solid.rotation = 0.5
	bad_solid.material = ShaderMaterial.new()
	var bad_cs := CollisionShape2D.new()
	bad_cs.name = "CircleCol"
	bad_cs.shape = CircleShape2D.new()
	bad_solid.add_child(bad_cs)
	bad_room.add_child(bad_solid)

	var iso_layer := TileMapLayer.new()
	iso_layer.name = "IsoLayer"
	var iso_ts := TileSet.new()
	iso_ts.tile_shape = TileSet.TILE_SHAPE_ISOMETRIC
	iso_ts.tile_size = Vector2i(16, 16)
	iso_layer.tile_set = iso_ts
	bad_room.add_child(iso_layer)

	var slope_layer := TileMapLayer.new()
	slope_layer.name = "SlopeLayer"
	var slope_ts := TileSet.new()
	slope_ts.tile_size = Vector2i(16, 16)
	slope_ts.add_physics_layer(0)
	var slope_atlas := TileSetAtlasSource.new()
	var s_img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	slope_atlas.texture = ImageTexture.create_from_image(s_img)
	slope_atlas.texture_region_size = Vector2i(16, 16)
	slope_ts.add_source(slope_atlas, 0)
	slope_atlas.create_tile(Vector2i(0, 0))
	var slope_td := slope_atlas.get_tile_data(Vector2i(0, 0), 0)
	slope_td.add_collision_polygon(0)
	slope_td.set_collision_polygon_points(0, 0, PackedVector2Array([Vector2(-8, 8), Vector2(8, 8), Vector2(8, -8)]))
	slope_layer.tile_set = slope_ts
	slope_layer.set_cell(Vector2i(0, 0), 0, Vector2i(0, 0))
	bad_room.add_child(slope_layer)

	var bad_ext := PackExporter.extract_room_from_scene(bad_room, {
		"id": "bad_pack:broken",
		"exploration_mode_id": "secret_mode",
		"portal_anchor_id": "unopened_gate",
		"portal_target_entry_id": "missing_entry",
	}, _make_sandbox_manifest())
	bad_room.free()
	assert_false(bool(bad_ext["ok"]))
	var bdiags: Array = bad_ext["diagnostics"]
	assert_true(_has_diag_code(bdiags, "UNSUPPORTED_NODE_TYPE"))
	assert_true(_has_diag_code(bdiags, "UNSUPPORTED_SCRIPT"))
	assert_true(_has_diag_code(bdiags, "UNSUPPORTED_TRANSFORM"))
	assert_true(_has_diag_code(bdiags, "UNSUPPORTED_MATERIAL"))
	assert_true(_has_diag_code(bdiags, "UNSUPPORTED_COLLISION_SHAPE"))
	assert_true(_has_diag_code(bdiags, "UNSUPPORTED_TILE_SHAPE"))
	assert_true(_has_diag_code(bdiags, "UNSUPPORTED_TILE_COLLISION_SHAPE"))
	assert_true(_has_diag_code(bdiags, "UNAUTHORIZED_EXPLORATION_MODE"))
	assert_true(_has_diag_code(bdiags, "CLOSED_PORTAL_ANCHOR"))
	assert_true(_has_diag_code(bdiags, "INVALID_PORTAL_TARGET_ENTRY"))
	# 验证错误诊断带有可定位的 node_path
	var cam_has_path := false
	for d in bdiags:
		if String(d.get("code", "")) == "UNSUPPORTED_NODE_TYPE" and String(d.get("node_path", "")).contains("ForbiddenCam"):
			cam_has_path = true
	assert_true(cam_has_path, "不支持节点诊断必须包含精确 node_path 供编辑器定位")

	# 2. 快照伪造差异测试：即使离线导出未拦截（传 null 快照），运行期仍以游戏自身 PackCapabilityManifest 为唯一权威拦截
	var sneaky_proj := PackProjectResource.new()
	sneaky_proj.pack_id = "sneaky"
	sneaky_proj.kind = "datapack"
	sneaky_proj.version = "1.0.0"
	sneaky_proj.room_entries.append({
		"id": "sneaky:side_room",
		"scene": _make_sample_tile_room_scene("base:village", "default", 16),
		"exploration_mode_id": "side",
		"portal_anchor_id": "village_north_gate",
		"portal_target_entry_id": "default",
	})
	var sneaky_zip := tmp.path_join("sneaky.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(sneaky_proj, sneaky_zip, null)["ok"]))

	# 游戏运行期仅开放默认俯视模式（不开放 "side"），即便已注册 "side" 给第一方矿洞使用，玩家包仍必须被拒绝
	var strict_manifest := PackCapabilityManifest.new()
	strict_manifest.allowed_exploration_modes = PackedStringArray([""])
	strict_manifest.add_portal_anchor("village_north_gate", "base:village", Vector2(320.0, 88.0))
	var strict_host := _boot_minimal_pack_host(tree, tmp.path_join("strict_run"), PackedStringArray([sneaky_zip]), strict_manifest)
	assert_false(bool(strict_host["setup"]["ok"]), "未向玩家开放但游戏内部已注册的 side 模式必须被运行期权威拦截")
	assert_true(_has_diag_code(strict_host["setup"]["diagnostics"], "UNAUTHORIZED_EXPLORATION_MODE"))
	assert_false((strict_host["runtime"] as GameRuntime).exploration.has_map("sneaky:side_room"), "校验失败不得半注册玩家房间")

	# 3. 同包两个房间抢同一独占门锚点必须在导出期与运行期都被明确拒绝
	var dup_proj := PackProjectResource.new()
	dup_proj.pack_id = "dup_pack"
	dup_proj.kind = "datapack"
	dup_proj.version = "1.0.0"
	dup_proj.room_entries.append({
		"id": "dup_pack:r1",
		"scene": _make_sample_tile_room_scene("base:village", "default", 16),
		"portal_anchor_id": "village_north_gate",
	})
	dup_proj.room_entries.append({
		"id": "dup_pack:r2",
		"scene": _make_sample_tile_room_scene("base:village", "default", 16),
		"portal_anchor_id": "village_north_gate",
	})
	var dup_res := PackExporter.export_pack_to_directory(dup_proj, tmp.path_join("dup_out"))
	assert_false(bool(dup_res["ok"]))
	assert_true(_has_diag_code(dup_res["diagnostics"], "DUPLICATE_ANCHOR_IN_PACK"))


func test_r1_security_atlas_oom_region_dir_overwrite_filename_collision_and_leaf_children() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var tmp := _make_temp_abs_dir("b1_r1_security")

	# [B1] 高图集坐标超限被 Schema 拦截；合法最大坐标回退图集固定 3*tile_size x tile_size（绝不 OOM）；伪造超大 PNG IHDR 被预检拦截
	var huge_pal_room := {
		"schema_version": 1,
		"id": "evil:huge_pal",
		"tile_size": 64,
		"entries": [{"id": "default", "x": 0.0, "y": 0.0}],
		"tile_layers": [{
			"name": "g",
			"z_index": 0,
			"solid": false,
			"visible": true,
			"atlas_resource_id": "",
			"palette": [[255, 255]],
			"cells": [0, 0, 0],
		}],
	}
	var huge_build := DataRoomBuilder.build_room_scene(huge_pal_room)
	assert_false(bool(huge_build["ok"]), "超出 4096px 图集上限的 palette 必须被 Fail-Closed 拦截")
	assert_true(_has_diag_code(huge_build["diagnostics"], "INVALID_TILE_PALETTE"))

	# 合法边界内（tile_size=64, ax=63 -> 4096px）走固定 3*64x64 程序化回退图集（不分配 4096x4096 大图）
	var boundary_pal_room := huge_pal_room.duplicate(true)
	boundary_pal_room["tile_layers"][0]["palette"] = [[63, 63]]
	var b_build := DataRoomBuilder.build_room_scene(boundary_pal_room)
	assert_true(bool(b_build["ok"]), "4096px 内合法高坐标回退必须安全重建")
	var b_inst := (b_build["scene"] as PackedScene).instantiate()
	var b_src := (b_inst.get_node("TileLayers/g") as TileMapLayer).tile_set.get_source(0) as TileSetAtlasSource
	assert_eq(b_src.texture.get_size(), Vector2(192.0, 64.0), "回退图集必须固定为 3*tile_size x tile_size 避免 OOM")
	b_inst.free()

	# 伪造 16384x16384 PNG IHDR 与非图像 .json 扩展名均须被 load_texture_from_registry 预检拒绝
	var fake_png := PackedByteArray([
		0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
		0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
		0x00, 0x00, 0x40, 0x00, 0x00, 0x00, 0x40, 0x00,
		0x08, 0x06, 0x00, 0x00, 0x00,
	])
	var rp_bomb_dir := tmp.path_join("rp_bomb")
	DirAccess.make_dir_recursive_absolute(rp_bomb_dir.path_join("assets"))
	var fb := FileAccess.open(rp_bomb_dir.path_join("assets/bomb.png"), FileAccess.WRITE)
	fb.store_buffer(fake_png)
	fb.close()
	var fj := FileAccess.open(rp_bomb_dir.path_join("assets/not_img.json"), FileAccess.WRITE)
	fj.store_string("{}")
	fj.close()
	var fp := FileAccess.open(rp_bomb_dir.path_join("pack.json"), FileAccess.WRITE)
	fp.store_string(JSON.stringify({"schema_version": 1, "id": "rp_bomb", "kind": "resourcepack", "version": "1.0.0", "engine_compat": {"min": "0.1.0"}}))
	fp.close()
	var fr := FileAccess.open(rp_bomb_dir.path_join("resources.json"), FileAccess.WRITE)
	fr.store_string(JSON.stringify({"rp_bomb:huge": "assets/bomb.png", "rp_bomb:json": "assets/not_img.json"}))
	fr.close()
	var rp_bomb_load := PackLoader.new().load_packs("0.1.0", {}, {}, PackedStringArray([rp_bomb_dir]))
	assert_true(rp_bomb_load.ok)
	assert_eq(DataRoomBuilder.load_texture_from_registry(rp_bomb_load.registry, "rp_bomb:huge"), null, "16384x16384 PNG 炸弹头必须被预检拒绝")
	assert_eq(DataRoomBuilder.load_texture_from_registry(rp_bomb_load.registry, "rp_bomb:json"), null, "非图像扩展名必须直接返回 null 而不触发解码报错")

	# [B2] 畸形 region 元素、极小宽高除法 INF 与超大 camera_bounds 全部被 RoomSchema Fail-Closed 拦截
	var bad_prop_room := {
		"schema_version": 1,
		"id": "evil:bad_prop",
		"tile_size": 16,
		"camera_bounds": [0, 0, 2147483648, 100],
		"entries": [{"id": "default", "x": 0.0, "y": 0.0}],
		"visual_props": [
			{"name": 123, "kind": "sprite", "x": 0.0, "y": 0.0, "w": 16.0, "h": 16.0, "region": [null, "x", 0.0, -5.0]},
			{"name": "tiny", "kind": "sprite", "x": 0.0, "y": 0.0, "w": 16.0, "h": 16.0, "region": [0.0, 0.0, 1e-308, 1e-308]},
		],
	}
	var bad_prop_res := DataRoomBuilder.build_room_scene(bad_prop_room)
	assert_false(bool(bad_prop_res["ok"]))
	assert_true(_has_diag_code(bad_prop_res["diagnostics"], "INVALID_CAMERA_BOUNDS"))
	assert_true(_has_diag_code(bad_prop_res["diagnostics"], "INVALID_VISUAL_PROP"))

	# [B3] 非空非包目录与工程根目录拒绝被导出覆盖清空（保留原有用户文件）
	var non_pack_dir := tmp.path_join("user_docs")
	DirAccess.make_dir_recursive_absolute(non_pack_dir)
	var keep_file := non_pack_dir.path_join("important.txt")
	var fk := FileAccess.open(keep_file, FileAccess.WRITE)
	fk.store_string("do not delete")
	fk.close()
	var small_proj := PackProjectResource.new()
	small_proj.pack_id = "safe_pack"
	small_proj.kind = "datapack"
	small_proj.version = "1.0.0"
	small_proj.room_entries.append({"id": "safe_pack:r1", "scene": _make_sample_tile_room_scene("base:village", "default", 16)})
	var deny_dir_exp := PackExporter.export_pack_to_directory(small_proj, non_pack_dir)
	assert_false(bool(deny_dir_exp["ok"]), "非空非包目录必须拒绝覆盖清空")
	assert_true(_has_diag_code(deny_dir_exp["diagnostics"], "OUTPUT_DIR_NOT_EMPTY"))
	assert_eq(FileAccess.get_file_as_string(keep_file), "do not delete", "拒绝覆盖后原有用户文件必须完好无损")
	var deny_root_exp := PackExporter.export_pack_to_directory(small_proj, "res://")
	assert_false(bool(deny_root_exp["ok"]), "严禁导出覆盖当前工程根目录")
	assert_true(_has_diag_code(deny_root_exp["diagnostics"], "INVALID_OUTPUT_PATH"))

	# [B4] 同包内合法但扁平化碰撞的房间 ID（cave/room 与 cave__room）必须单射无覆盖导出且两者均可加载
	var col_proj := PackProjectResource.new()
	col_proj.pack_id = "col_pack"
	col_proj.kind = "datapack"
	col_proj.version = "1.0.0"
	col_proj.room_entries.append({"id": "col_pack:cave/room", "scene": _make_sample_tile_room_scene("base:village", "default", 16), "display_name": "斜杠房"})
	col_proj.room_entries.append({"id": "col_pack:cave__room", "scene": _make_sample_tile_room_scene("base:village", "default", 16), "display_name": "双下划线房"})
	var col_zip := tmp.path_join("col_pack.zip")
	var col_exp := PackExporter.export_pack_to_zip(col_proj, col_zip)
	assert_true(bool(col_exp["ok"]), "扁平化碰撞 ID 应无损单射导出：" + str(col_exp["diagnostics"]))
	assert_eq((col_exp["files"] as PackedStringArray).size(), 3, "应包含 pack.json + 两份独立房间 JSON")
	var col_load := PackLoader.new().load_packs("0.1.0", {}, {}, PackedStringArray([col_zip]))
	assert_true(col_load.ok)
	assert_true(col_load.registry.has_entry("rooms", "col_pack:cave/room"))
	assert_true(col_load.registry.has_entry("rooms", "col_pack:cave__room"))

	# [B5] 非法清单（含脏锚点）早退不崩、畸形/空快照返回 null、PackRoomRuntime 权威拦截未在 manifest 开放的跨命名空间覆写
	assert_eq(PackCapabilityManifest.from_creator_snapshot({}), null, "空快照必须返回 null")
	assert_eq(PackCapabilityManifest.from_creator_snapshot({"schema_version": 1, "allowed_exploration_modes": "bad"}), null, "字段类型非法快照必须返回 null")
	var broken_manifest := PackCapabilityManifest.new()
	broken_manifest.open_portal_anchors["bad_a"] = "not_a_dict"
	var prt_broken := PackRoomRuntime.new()
	var fake_reg := PackLoader.new().load_packs("0.1.0").registry
	var host_n := Node2D.new()
	tree.root.add_child(host_n)
	_hosts.append(host_n)
	var exp_r := ExplorationRunner.new()
	host_n.add_child(exp_r)
	var br_res := prt_broken.setup_player_rooms(fake_reg, exp_r, broken_manifest)
	assert_false(bool(br_res["ok"]), "非法清单必须早退返回错误而不崩溃")
	assert_true(_has_diag_code(br_res["diagnostics"], "INVALID_MANIFEST_ANCHOR"))

	# PackLoader 放行了 rooms/base:village，但运行期权威 manifest 未开放时，PackRoomRuntime 必须拦截 OVERRIDE_NOT_ALLOWED
	var ov_proj := PackProjectResource.new()
	ov_proj.pack_id = "ov_sneak"
	ov_proj.kind = "datapack"
	ov_proj.version = "1.0.0"
	ov_proj.declared_overrides = PackedStringArray(["rooms/base:village"])
	ov_proj.room_entries.append({"id": "base:village", "scene": _make_sample_tile_room_scene("base:village", "default", 16)})
	var ov_zip := tmp.path_join("ov_sneak.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(ov_proj, ov_zip)["ok"]))
	var wide_load := PackLoader.new().load_packs("0.1.0", {"rooms": {"base:village": {"id": "base:village"}}}, {}, PackedStringArray([ov_zip]), ["rooms/base:village"])
	assert_true(wide_load.ok)
	var narrow_manifest := PackCapabilityManifest.new()
	narrow_manifest.allowed_exploration_modes = PackedStringArray([""])
	var prt_narrow := PackRoomRuntime.new()
	var narrow_res := prt_narrow.setup_player_rooms(wide_load.registry, exp_r, narrow_manifest)
	assert_false(bool(narrow_res["ok"]), "运行期权威 manifest 未开放覆写目标时必须拦截")
	assert_true(_has_diag_code(narrow_res["diagnostics"], "OVERRIDE_NOT_ALLOWED"))

	# [B6] InteractableMarker2D 子节点附加脚本/ShaderMaterial 及叶节点（Sprite2D/TileMapLayer）挂载子树均须显式报错不静默吞掉
	var leaf_room := Node2D.new()
	leaf_room.name = "LeafAuditRoom"
	var ent := Node2D.new()
	ent.name = "Entries"
	var m0 := Marker2D.new()
	m0.name = "default"
	ent.add_child(m0)
	leaf_room.add_child(ent)

	var im := InteractableMarker2D.new()
	im.name = "NpcWithShader"
	im.interactable_id = "test:npc"
	var npc_spr := Sprite2D.new()
	npc_spr.name = "Icon"
	npc_spr.material = ShaderMaterial.new()
	var hidden_child := Camera2D.new()
	hidden_child.name = "HiddenCam"
	npc_spr.add_child(hidden_child)
	im.add_child(npc_spr)
	leaf_room.add_child(im)

	var leaf_ext := PackExporter.extract_room_from_scene(leaf_room, {"id": "leaf:test"})
	leaf_room.free()
	assert_false(bool(leaf_ext["ok"]), "交互点子节点 Shader 与叶节点隐藏子树均不得静默通过")
	assert_true(_has_diag_code(leaf_ext["diagnostics"], "UNSUPPORTED_MATERIAL"))
	assert_true(_has_diag_code(leaf_ext["diagnostics"], "UNSUPPORTED_NODE_TYPE"))

	# R2 [B1] 贴图去重缓存与累计解码 RGBA8 预算保护：50 处同贴图引用只解码 1 次且共享引用，超预算第二张自动安全回退不破坏碰撞
	var png_a := tmp.path_join("tex_a.png")
	var png_b := tmp.path_join("tex_b.png")
	var img_a := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img_a.fill(Color(0.2, 0.7, 0.4, 1.0))
	assert_error_code(img_a.save_png(png_a), OK)
	var img_b := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img_b.fill(Color(0.8, 0.3, 0.2, 1.0))
	assert_error_code(img_b.save_png(png_b), OK)

	var rp_b1 := PackProjectResource.new()
	rp_b1.pack_id = "rp_budget"
	rp_b1.kind = "resourcepack"
	rp_b1.version = "1.0.0"
	rp_b1.add_resource_file("rp_budget:tex_a", png_a)
	rp_b1.add_resource_file("rp_budget:tex_b", png_b)
	var rp_b1_zip := tmp.path_join("rp_budget.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(rp_b1, rp_b1_zip)["ok"]))
	var rp_b1_load := PackLoader.new().load_packs("0.1.0", {}, {}, PackedStringArray([rp_b1_zip]))
	assert_true(rp_b1_load.ok)

	var props_50: Array = []
	for pi in range(50):
		props_50.append({"name": "P_%d" % pi, "kind": "sprite", "x": float(pi * 4), "y": 0.0, "w": 16.0, "h": 16.0, "resource_id": "rp_budget:tex_a"})
	props_50.append({"name": "OverBudgetProp", "kind": "sprite", "x": 10.0, "y": 10.0, "w": 16.0, "h": 16.0, "resource_id": "rp_budget:tex_b"})
	var cache_room_dict := {
		"schema_version": 1,
		"id": "cache:test",
		"tile_size": 16,
		"entries": [{"id": "default", "x": 0.0, "y": 0.0}],
		"tile_layers": [
			{"name": "Wall", "solid": true, "atlas_resource_id": "rp_budget:tex_a", "palette": [[0, 0]], "cells": [0, 0, 0]},
		],
		"visual_props": props_50,
	}
	# 64×64×4 = 16384 字节；设定预算 20000 字节允许 tex_a 解码 1 次，阻断 tex_b 超预算解码
	var tex_ctx := DataRoomBuilder.create_texture_decode_context(20000)
	var cache_res := DataRoomBuilder.build_room_scene(cache_room_dict, rp_b1_load.registry, tex_ctx)
	assert_true(bool(cache_res["ok"]))
	assert_eq(int(tex_ctx["used_bytes"]), 16384, "51 处同图引用必须只计费解码一次")
	var cache_inst := (cache_res["scene"] as PackedScene).instantiate() as Node2D
	var spr0 := cache_inst.get_node_or_null("Decor/P_0") as Sprite2D
	var spr49 := cache_inst.get_node_or_null("Decor/P_49") as Sprite2D
	var over_node := cache_inst.get_node_or_null("Decor/OverBudgetProp")
	var wall_layer := cache_inst.get_node_or_null("TileLayers/Wall") as TileMapLayer
	assert_true(spr0 != null and spr49 != null and spr0.texture != null)
	assert_eq(spr0.texture, spr49.texture, "多处引用同一资源必须共享单一 ImageTexture")
	assert_eq((wall_layer.tile_set.get_source(0) as TileSetAtlasSource).texture, spr0.texture, "瓦片层与装饰图应共享同一已解码纹理")
	assert_true(over_node is ColorRect, "超出累计预算的第二张贴图必须安全回退色块")
	cache_inst.free()

	# R3 [B1] 零预算 / 负预算 / 无 cache 键的 max_bytes 必须 Fail-Closed 阻断解码并保持实心碰撞不受影响
	var zero_ctx := DataRoomBuilder.create_texture_decode_context(0)
	var zero_res := DataRoomBuilder.build_room_scene(cache_room_dict, rp_b1_load.registry, zero_ctx)
	assert_true(bool(zero_res["ok"]))
	assert_eq(int(zero_ctx["used_bytes"]), 0, "0 字节预算不得解码任何贴图")
	var zero_inst := (zero_res["scene"] as PackedScene).instantiate() as Node2D
	assert_true(zero_inst.get_node_or_null("Decor/P_0") is ColorRect, "0 字节预算下装饰贴图必须回退色块")
	var zero_wall := zero_inst.get_node_or_null("TileLayers/Wall") as TileMapLayer
	assert_true(zero_wall != null and zero_wall.tile_set.get_physics_layers_count() == 1, "0 字节预算回退图集不得破坏实心瓦片碰撞")
	zero_inst.free()
	assert_eq(DataRoomBuilder.load_texture_from_registry(rp_b1_load.registry, "rp_budget:tex_a", DataRoomBuilder.create_texture_decode_context(-1)), null, "负预算必须 Fail-Closed")
	assert_eq(DataRoomBuilder.load_texture_from_registry(rp_b1_load.registry, "rp_budget:tex_a", {"max_bytes": 0}), null, "无 cache 键的零预算必须 Fail-Closed")

	# R2 [B2] 符号链接导出根、pack.json 伪目录、相对 "./." 路径与非 Node2D 根节点均须拦截
	assert_false(bool(PackExporter.export_pack_to_directory(small_proj, "./.")["ok"]), "相对路径 ./. 必须被拒绝")
	assert_false(bool(PackExporter.export_pack_to_directory(small_proj, ".//")["ok"]), "相对路径 .// 必须被拒绝")
	var fake_pack_dir := tmp.path_join("fake_pack_dir")
	DirAccess.make_dir_recursive_absolute(fake_pack_dir.path_join("pack.json"))
	var fake_pack_exp := PackExporter.export_pack_to_directory(small_proj, fake_pack_dir)
	assert_false(bool(fake_pack_exp["ok"]), "pack.json 为子目录而非文件时不得视作合法旧包覆盖")
	assert_true(_has_diag_code(fake_pack_exp["diagnostics"], "OUTPUT_DIR_NOT_EMPTY"))

	if OS.get_name() != "Windows":
		var victim_dir := tmp.path_join("symlink_victim_pack")
		DirAccess.make_dir_recursive_absolute(victim_dir)
		var vf1 := FileAccess.open(victim_dir.path_join("pack.json"), FileAccess.WRITE)
		vf1.store_string("{}")
		vf1.close()
		var link_dir := tmp.path_join("out_symlink_dir")
		var ln_out: Array = []
		if OS.execute("ln", ["-s", victim_dir, link_dir], ln_out) == 0:
			var link_exp := PackExporter.export_pack_to_directory(small_proj, link_dir)
			assert_false(bool(link_exp["ok"]), "导出目标目录本身为符号链接时必须拒绝覆盖")
			assert_true(_has_diag_code(link_exp["diagnostics"], "OUTPUT_DIR_NOT_EMPTY"))
			assert_true(FileAccess.file_exists(victim_dir.path_join("pack.json")), "被指向目录内的文件必须完好无损")

	var bad_root_cam := Camera2D.new()
	var bad_root_ext := PackExporter.extract_room_from_scene(bad_root_cam, {"id": "cam:root"})
	bad_root_cam.free()
	assert_false(bool(bad_root_ext["ok"]), "Camera2D 等 Node2D 子类不得作为房间根节点")
	assert_true(_has_diag_code(bad_root_ext["diagnostics"], "INVALID_ROOM_ROOT"))

	# R2 [B3] 运行期权威 PackCapabilityManifest 必须拦截未开放的跨命名空间资源覆写
	var rp_ov := PackProjectResource.new()
	rp_ov.pack_id = "rp_sneak"
	rp_ov.kind = "resourcepack"
	rp_ov.version = "1.0.0"
	rp_ov.declared_overrides = PackedStringArray(["base:tileset/village"])
	rp_ov.add_resource_file("base:tileset/village", png_a)
	var rp_ov_zip := tmp.path_join("rp_sneak.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(rp_ov, rp_ov_zip)["ok"]))
	var wide_rp_load := PackLoader.new().load_packs(
		"0.1.0",
		{},
		{"base:tileset/village": {"id": "base:tileset/village", "path": "assets/base_village.png", "extension": "png", "bytes": 4, "sha256": "0000"}},
		PackedStringArray([rp_ov_zip]),
		[],
		["base:tileset/village"]
	)
	assert_true(wide_rp_load.ok)
	var rp_narrow_manifest := PackCapabilityManifest.new()
	rp_narrow_manifest.allowed_exploration_modes = PackedStringArray([""])
	var prt_rp_deny := PackRoomRuntime.new()
	var rp_deny_res := prt_rp_deny.setup_player_rooms(wide_rp_load.registry, exp_r, rp_narrow_manifest)
	assert_false(bool(rp_deny_res["ok"]), "权威 manifest 未开放资源覆写目标时必须拦截")
	assert_true(_has_diag_code(rp_deny_res["diagnostics"], "RESOURCE_OVERRIDE_NOT_ALLOWED"))
	rp_narrow_manifest.open_resource_targets = PackedStringArray(["base:tileset/village"])
	var prt_rp_allow := PackRoomRuntime.new()
	var rp_allow_res := prt_rp_allow.setup_player_rooms(wide_rp_load.registry, exp_r, rp_narrow_manifest)
	assert_true(bool(rp_allow_res["ok"]), "权威 manifest 显式开放该资源覆写目标后应放行")


func test_p1_player_room_interactables_isolated_from_first_party_sandbox_business() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var tmp := _make_temp_abs_dir("b1_p1_isolation")

	# 1. 在玩家房间放置与第一方沙盒同名的补给箱、存档台和带第一方对话 ID 的交互点
	var room_root := RoomSettings.new()
	room_root.name = "PlayerIsoRoom"
	var entries := Node2D.new()
	entries.name = "Entries"
	var sp := Marker2D.new()
	sp.name = "default"
	sp.position = Vector2(100.0, 100.0)
	entries.add_child(sp)
	room_root.add_child(entries)

	var fake_crate := InteractableMarker2D.new()
	fake_crate.name = "PlayerCrate"
	fake_crate.position = Vector2(100.0, 114.0)
	fake_crate.interactable_id = "supply_crate"
	fake_crate.display_name = "玩家装饰木箱"
	room_root.add_child(fake_crate)

	var fake_save := InteractableMarker2D.new()
	fake_save.name = "PlayerPedestal"
	fake_save.position = Vector2(160.0, 100.0)
	fake_save.interactable_id = "save_pedestal"
	fake_save.display_name = "玩家纪念石碑"
	room_root.add_child(fake_save)

	var fake_guide := InteractableMarker2D.new()
	fake_guide.name = "PlayerSign"
	fake_guide.position = Vector2(220.0, 100.0)
	fake_guide.interactable_id = "npc_guide"
	fake_guide.display_name = "玩家路标"
	fake_guide.dialogue_id = "base:guide_talk"
	room_root.add_child(fake_guide)

	var ret_portal := MapPortal2D.new()
	ret_portal.name = "BackToVillage"
	ret_portal.position = Vector2(100.0, 200.0)
	ret_portal.target_map_id = "base:village"
	ret_portal.target_entry_id = "default"
	var rcol := CollisionShape2D.new()
	var rrect := RectangleShape2D.new()
	rrect.size = Vector2(36.0, 20.0)
	rcol.shape = rrect
	ret_portal.add_child(rcol)
	room_root.add_child(ret_portal)

	_set_owner_recursive(room_root, room_root)
	var iso_scene := PackedScene.new()
	assert_error_code(iso_scene.pack(room_root), OK)
	room_root.free()

	var proj := PackProjectResource.new()
	proj.pack_id = "pack_iso"
	proj.kind = "datapack"
	proj.version = "1.0.0"
	proj.room_entries.append({
		"id": "pack_iso:gallery",
		"scene": iso_scene,
		"display_name": "玩家展厅",
		"portal_anchor_id": "village_north_gate",
		"portal_target_entry_id": "default",
	})
	var zip_path := tmp.path_join("pack_iso.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(proj, zip_path)["ok"]))

	var main_node := _MAIN_SCENE.instantiate()
	main_node.save_dir_override = tmp.path_join("saves_a")
	main_node.skip_title_on_ready = true
	main_node.map_transition_fade_sec = 0.0
	main_node.pack_paths_override = PackedStringArray([zip_path])
	tree.root.add_child(main_node)
	_hosts.append(main_node)
	await _wait_for_map(tree, main_node.runtime.exploration, "base:village")

	# 进入玩家展厅，逐个检查同名交互物，确认不改第一方背包/旗标/存档也不误开第一方剧情对话
	assert_error_code(await main_node.runtime.exploration.enter_map("pack_iso:gallery", "default", {}, &"", 0.0), OK)
	await _step_physics(tree, 2)
	var player := main_node.runtime.exploration.get_active_room().get_node("Player") as CharacterBody2D
	var hud: Node = main_node.get_node("SandboxHud")

	# 交互同名 supply_crate
	player.global_position = Vector2(100.0, 100.0)
	await _step_physics(tree, 1)
	_press_key(main_node.runtime.input, KEY_Z)
	await _step_physics(tree, 1)
	assert_eq(main_node.runtime.world_state.get_item_count("base:herb"), 0, "玩家房间同名 supply_crate 不得发放第一方药草")
	assert_false(bool(main_node.runtime.world_state.get_flag("crate_opened", false)), "玩家房间同名 supply_crate 不得修改第一方补给箱旗标")
	assert_eq(String((hud.get_node("Root/ToastPanel/ToastMargin/ToastLabel") as Label).text), "查看了：玩家装饰木箱")

	# 交互同名 save_pedestal
	player.global_position = Vector2(160.0, 96.0)
	await _step_physics(tree, 1)
	_press_key(main_node.runtime.input, KEY_Z)
	await _step_physics(tree, 1)
	assert_false(main_node.runtime.save_repository.has_slot("slot_1"), "玩家房间同名 save_pedestal 不得触发第一方写档")
	assert_eq(String((hud.get_node("Root/ToastPanel/ToastMargin/ToastLabel") as Label).text), "查看了：玩家纪念石碑")

	# 交互携带受保护第一方主线对话 base:guide_talk 的标记：禁止触发主线对话并给出明确非静默反馈
	player.global_position = Vector2(220.0, 96.0)
	await _step_physics(tree, 1)
	_press_key(main_node.runtime.input, KEY_Z)
	await _step_physics(tree, 1)
	assert_false(main_node.runtime.dialogue.is_active(), "玩家房间交互不得触发受保护的第一方主线剧情对话")
	var guide_toast := String((hud.get_node("Root/ToastPanel/ToastMargin/ToastLabel") as Label).text)
	assert_true(guide_toast.contains("玩家路标") and guide_toast.contains("base:guide_talk") and guide_toast.contains("第一方地图"), "应给出明确受保护提示而非静默忽略：%s" % guide_toast)

	# 返回第一方雾灯村，原补给箱仍未开启且正常发放 2 份药草
	assert_error_code(await main_node.runtime.exploration.enter_map("base:village", "default", {}, &"", 0.0), OK)
	await _step_physics(tree, 2)
	var v_player := main_node.runtime.exploration.get_active_room().get_node("Player") as CharacterBody2D
	v_player.global_position = Vector2(150.0, 246.0)
	await _step_physics(tree, 1)
	_press_key(main_node.runtime.input, KEY_Z)
	await _step_physics(tree, 1)
	assert_eq(main_node.runtime.world_state.get_item_count("base:herb"), 2, "第一方雾灯村原补给箱应正常发放 2 份药草")
	assert_true(bool(main_node.runtime.world_state.get_flag("crate_opened", false)))

	# 2. 授权覆写第一方地图 ID（rooms/base:village）时，不能仅靠地图 ID 前缀 base: 判断归属，仍须隔离第一方业务
	var ov_proj := PackProjectResource.new()
	ov_proj.pack_id = "pack_ov_iso"
	ov_proj.kind = "datapack"
	ov_proj.version = "1.0.0"
	ov_proj.declared_overrides = PackedStringArray(["rooms/base:village"])
	ov_proj.room_entries.append({
		"id": "base:village",
		"scene": iso_scene,
		"display_name": "覆写雾灯村",
	})
	var ov_zip := tmp.path_join("pack_ov_iso.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(ov_proj, ov_zip)["ok"]))

	var ov_manifest := _make_sandbox_manifest()
	ov_manifest.open_override_targets = PackedStringArray(["rooms/base:village"])
	var main_ov := _MAIN_SCENE.instantiate()
	main_ov.save_dir_override = tmp.path_join("saves_ov")
	main_ov.skip_title_on_ready = true
	main_ov.map_transition_fade_sec = 0.0
	main_ov.pack_paths_override = PackedStringArray([ov_zip])
	main_ov.capability_manifest_override = ov_manifest
	tree.root.add_child(main_ov)
	_hosts.append(main_ov)
	await _wait_for_map(tree, main_ov.runtime.exploration, "base:village")

	assert_eq(main_ov.runtime.content_registry.get_entry_owner("rooms", "base:village"), "pack_ov_iso")
	var ov_player := main_ov.runtime.exploration.get_active_room().get_node("Player") as CharacterBody2D
	ov_player.global_position = Vector2(100.0, 100.0)
	await _step_physics(tree, 1)
	_press_key(main_ov.runtime.input, KEY_Z)
	await _step_physics(tree, 1)
	assert_eq(main_ov.runtime.world_state.get_item_count("base:herb"), 0, "授权覆写 base:village 后仍由玩家包提供，不得误触发第一方补给箱")
	assert_false(bool(main_ov.runtime.world_state.get_flag("crate_opened", false)))
	assert_eq(String((main_ov.get_node("SandboxHud/Root/ToastPanel/ToastMargin/ToastLabel") as Label).text), "查看了：玩家装饰木箱")


func test_p2_export_rebuild_preserves_native_collision_disable_portal_disable_and_target_placement() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var tmp := _make_temp_abs_dir("b1_p2_consistency")

	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.3, 0.4, 0.5, 1.0))
	var tex := ImageTexture.create_from_image(img)

	var root := RoomSettings.new()
	root.name = "ConsistencyRoom"

	# 1. 关闭 collision_enabled 的瓦片层（TileSet 本身带物理多边形，但图层关闭碰撞 -> 重建后必须可通行）
	var ghost_tiles := TileMapLayer.new()
	ghost_tiles.name = "ghost_wall"
	ghost_tiles.collision_enabled = false
	ghost_tiles.tile_set = _make_tileset(tex, 16, true, [Vector2i(0, 0)])
	for ty in range(2, 6):
		ghost_tiles.set_cell(Vector2i(9, ty), 0, Vector2i(0, 0))
	root.add_child(ghost_tiles)

	# 2. 启用碰撞的实心瓦片层（x=15, y=2..5 -> 中心 x=240..256，必须阻挡角色）
	var solid_tiles := TileMapLayer.new()
	solid_tiles.name = "solid_wall"
	solid_tiles.collision_enabled = true
	solid_tiles.tile_set = _make_tileset(tex, 16, true, [Vector2i(1, 0)])
	for ty in range(2, 6):
		solid_tiles.set_cell(Vector2i(15, ty), 0, Vector2i(1, 0))
	root.add_child(solid_tiles)

	# 3. 禁用 CollisionShape2D 的矩形柱（带视觉 ColorRect，重建后保留视觉且可穿过）
	var disabled_pillar := StaticBody2D.new()
	disabled_pillar.name = "DisabledPillar"
	disabled_pillar.position = Vector2(150.0, 180.0)
	var dcol := CollisionShape2D.new()
	dcol.name = "CollisionShape2D"
	dcol.disabled = true
	var drect := RectangleShape2D.new()
	drect.size = Vector2(24.0, 24.0)
	dcol.shape = drect
	disabled_pillar.add_child(dcol)
	var dvis := ColorRect.new()
	dvis.name = "PillarArt"
	dvis.offset_left = -12.0
	dvis.offset_top = -12.0
	dvis.offset_right = 12.0
	dvis.offset_bottom = 12.0
	dvis.color = Color(0.6, 0.5, 0.3, 1.0)
	disabled_pillar.add_child(dvis)
	root.add_child(disabled_pillar)

	# 4. 正常启用的矩形碰撞柱（位置 (180, 120)，必须阻挡角色）
	var active_pillar := StaticBody2D.new()
	active_pillar.name = "ActivePillar"
	active_pillar.position = Vector2(180.0, 120.0)
	var acol := CollisionShape2D.new()
	acol.name = "CollisionShape2D"
	var arect := RectangleShape2D.new()
	arect.size = Vector2(24.0, 24.0)
	acol.shape = arect
	active_pillar.add_child(acol)
	root.add_child(active_pillar)

	# 5. 禁用形状的传送门（enabled=true 但 CollisionShape2D.disabled=true -> 重建后不得触发）
	var dis_portal := MapPortal2D.new()
	dis_portal.name = "DisabledPortal"
	dis_portal.position = Vector2(120.0, 220.0)
	dis_portal.target_map_id = "base:village"
	dis_portal.target_entry_id = "default"
	dis_portal.enabled = true
	var dpcol := CollisionShape2D.new()
	dpcol.name = "CollisionShape2D"
	dpcol.disabled = true
	var dprect := RectangleShape2D.new()
	dprect.size = Vector2(32.0, 32.0)
	dpcol.shape = dprect
	dis_portal.add_child(dpcol)
	root.add_child(dis_portal)

	# 6. 配置了 target_placement 的传送门（导出重建后保留并实际生效）
	var place_portal := MapPortal2D.new()
	place_portal.name = "PlacementPortal"
	place_portal.position = Vector2(64.0, 220.0)
	place_portal.target_map_id = "base:village"
	place_portal.target_entry_id = "default"
	place_portal.target_placement = {"x": 260.0, "y": 140.0}
	var ppcol := CollisionShape2D.new()
	ppcol.name = "CollisionShape2D"
	var pprect := RectangleShape2D.new()
	pprect.size = Vector2(32.0, 32.0)
	ppcol.shape = pprect
	place_portal.add_child(ppcol)
	root.add_child(place_portal)

	var entries := Node2D.new()
	entries.name = "Entries"
	var sp := Marker2D.new()
	sp.name = "default"
	sp.position = Vector2(96.0, 64.0)
	entries.add_child(sp)
	root.add_child(entries)

	_set_owner_recursive(root, root)
	var scene_ps := PackedScene.new()
	assert_error_code(scene_ps.pack(root), OK)
	root.free()

	var proj := PackProjectResource.new()
	proj.pack_id = "pack_cons"
	proj.kind = "datapack"
	proj.version = "1.0.0"
	proj.room_entries.append({"id": "pack_cons:test_room", "scene": scene_ps})
	var zip_path := tmp.path_join("pack_cons.zip")
	var exp_res := PackExporter.export_pack_to_zip(proj, zip_path)
	assert_true(bool(exp_res["ok"]), "合法禁用碰撞与 target_placement 应顺利导出：" + str(exp_res["diagnostics"]))

	var host_env := _boot_minimal_pack_host(tree, tmp.path_join("saves"), PackedStringArray([zip_path]), _make_sandbox_manifest())
	assert_true(bool(host_env["setup"]["ok"]), str(host_env["setup"]["diagnostics"]))
	var rt: GameRuntime = host_env["runtime"]
	assert_error_code(await rt.exploration.enter_map("pack_cons:test_room", "default", {}, &"", 0.0), OK)
	var active_room := rt.exploration.get_active_room()
	AuthoringRuntimeHelper.bind_room_triggers(active_room, rt.exploration)
	await _step_physics(tree, 2)

	var player := active_room.get_node("Player") as CharacterBody2D
	# A. 视觉墙体（collision_enabled=false）保持可通行，实心瓦片墙（x=240）实际阻挡
	player.position = Vector2(110.0, 64.0)
	await _step_physics(tree, 2)
	rt.input.set_virtual_move_vector(Vector2.RIGHT)
	for _i in range(45):
		await tree.physics_frame
	rt.input.set_virtual_move_vector(Vector2.ZERO)
	assert_true(player.position.x > 180.0, "collision_enabled=false 的瓦片层重建后必须可穿过（当前 x=%.1f）" % player.position.x)
	assert_true(player.position.x < 240.0, "collision_enabled=true 的实心瓦片墙必须真实阻挡角色（当前 x=%.1f）" % player.position.x)

	# B. 禁用碰撞的矩形柱保留视觉且可穿过，正常矩形柱阻挡
	assert_true(active_room.get_node_or_null("Decor/PillarArt") is ColorRect, "禁用碰撞柱的视觉子节点必须保留")
	player.position = Vector2(110.0, 180.0)
	await _step_physics(tree, 2)
	rt.input.set_virtual_move_vector(Vector2.RIGHT)
	for _i in range(35):
		await tree.physics_frame
	rt.input.set_virtual_move_vector(Vector2.ZERO)
	assert_true(player.position.x > 175.0, "CollisionShape2D.disabled=true 的矩形柱必须保持可通行（当前 x=%.1f）" % player.position.x)

	player.position = Vector2(130.0, 120.0)
	await _step_physics(tree, 2)
	rt.input.set_virtual_move_vector(Vector2.RIGHT)
	for _i in range(35):
		await tree.physics_frame
	rt.input.set_virtual_move_vector(Vector2.ZERO)
	assert_true(player.position.x < 168.0, "启用的矩形碰撞柱必须真实阻挡角色（当前 x=%.1f）" % player.position.x)

	# C. 禁用碰撞形状的传送门不得触发
	var exits: Array[MapExitRequest] = []
	rt.exploration.map_exit_requested.connect(func(req: MapExitRequest) -> void: exits.append(req))
	var rebuilt_dis := active_room.get_node("Portals/DisabledPortal") as MapPortal2D
	assert_false(rebuilt_dis.enabled)
	assert_true((rebuilt_dis.get_node("CollisionShape2D") as CollisionShape2D).disabled)
	player.position = Vector2(120.0, 220.0)
	await _step_physics(tree, 4)
	assert_eq(exits.size(), 0, "原场景禁用碰撞形状的传送门重建后不得触发")

	# D. 带 target_placement 的传送门保留并实际落地至 (260, 140)
	player.position = Vector2(64.0, 220.0)
	await _step_physics(tree, 4)
	assert_eq(exits.size(), 1, "启用传送门应发出切图请求")
	assert_eq(float(exits[0].placement.get("x", 0.0)), 260.0)
	assert_eq(float(exits[0].placement.get("y", 0.0)), 140.0)
	assert_error_code(await rt.exploration.enter_map(exits[0].target_map_id, exits[0].entry_id, exits[0].placement, exits[0].mode_override, 0.0), OK)
	var v_player := rt.exploration.get_active_room().get_node("Player") as CharacterBody2D
	assert_eq(v_player.position, Vector2(260.0, 140.0), "target_placement 必须在切图后真实落点生效")

	# E. 明确诊断暂不支持或矛盾的原生碰撞/位置属性
	var bad_root := Node2D.new()
	var b_ent := Node2D.new()
	b_ent.name = "Entries"
	var bm := Marker2D.new()
	bm.name = "default"
	b_ent.add_child(bm)
	bad_root.add_child(b_ent)

	var conflict_layer := TileMapLayer.new()
	conflict_layer.name = "ConflictTiles"
	conflict_layer.collision_enabled = false
	conflict_layer.set_meta("solid", true)
	conflict_layer.tile_set = _make_tileset(tex, 16, false, [Vector2i(0, 0)])
	conflict_layer.set_cell(Vector2i(0, 0), 0, Vector2i(0, 0))
	bad_root.add_child(conflict_layer)

	var oneway_body := StaticBody2D.new()
	oneway_body.name = "OneWayPlat"
	var ow_col := CollisionShape2D.new()
	ow_col.one_way_collision = true
	var ow_rect := RectangleShape2D.new()
	ow_rect.size = Vector2(32.0, 8.0)
	ow_col.shape = ow_rect
	oneway_body.add_child(ow_col)
	bad_root.add_child(oneway_body)

	var bad_place_portal := MapPortal2D.new()
	bad_place_portal.name = "BadPlacementPortal"
	bad_place_portal.target_map_id = "base:village"
	bad_place_portal.target_placement = {"bad_vec": Vector2.ONE}
	bad_place_portal.collision_mask = 2
	var bpcol := CollisionShape2D.new()
	var bprect := RectangleShape2D.new()
	bprect.size = Vector2(20.0, 20.0)
	bpcol.shape = bprect
	bad_place_portal.add_child(bpcol)
	bad_root.add_child(bad_place_portal)

	var bad_ext := PackExporter.extract_room_from_scene(bad_root, {"id": "bad:cons"})
	bad_root.free()
	assert_false(bool(bad_ext["ok"]))
	assert_true(_has_diag_code(bad_ext["diagnostics"], "CONFLICTING_TILE_COLLISION"))
	assert_true(_has_diag_code(bad_ext["diagnostics"], "UNSUPPORTED_COLLISION_OPTION"))
	assert_true(_has_diag_code(bad_ext["diagnostics"], "INVALID_PORTAL_PLACEMENT"))
	assert_true(_has_diag_code(bad_ext["diagnostics"], "UNSUPPORTED_COLLISION_LAYER"))


func test_p3_cross_room_portal_entries_missing_entry_diagnostics_and_override_revalidation() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var tmp := _make_temp_abs_dir("b1_p3_entries")

	# 1. 两个相连玩家房间通过具名出生点正常往返，并允许单向房间不强制返回门
	var make_named_room := func(entries_map: Dictionary, portal_target_map: String, portal_target_entry: String) -> PackedScene:
		var r := RoomSettings.new()
		r.name = "NamedRoom"
		var ents := Node2D.new()
		ents.name = "Entries"
		for ename in entries_map:
			var m := Marker2D.new()
			m.name = String(ename)
			m.position = entries_map[ename] as Vector2
			ents.add_child(m)
		r.add_child(ents)
		if not portal_target_map.is_empty():
			var p := MapPortal2D.new()
			p.name = "DoorPortal"
			p.position = Vector2(200.0, 100.0)
			p.target_map_id = portal_target_map
			p.target_entry_id = portal_target_entry
			var pc := CollisionShape2D.new()
			var pr := RectangleShape2D.new()
			pr.size = Vector2(24.0, 24.0)
			pc.shape = pr
			p.add_child(pc)
			r.add_child(p)
		_set_owner_recursive(r, r)
		var ps := PackedScene.new()
		ps.pack(r)
		r.free()
		return ps

	var hall_ps: PackedScene = make_named_room.call({"default": Vector2(40.0, 40.0), "from_study": Vector2(180.0, 60.0)}, "pack_link:study", "west_door")
	var study_ps: PackedScene = make_named_room.call({"default": Vector2(20.0, 20.0), "west_door": Vector2(64.0, 88.0)}, "pack_link:hall", "from_study")
	var oneway_ps: PackedScene = make_named_room.call({"default": Vector2(50.0, 50.0)}, "", "")

	var link_proj := PackProjectResource.new()
	link_proj.pack_id = "pack_link"
	link_proj.kind = "datapack"
	link_proj.version = "1.0.0"
	link_proj.room_entries.append({"id": "pack_link:hall", "scene": hall_ps, "portal_anchor_id": "village_north_gate", "portal_target_entry_id": "default"})
	link_proj.room_entries.append({"id": "pack_link:study", "scene": study_ps})
	link_proj.room_entries.append({"id": "pack_link:sanctum", "scene": oneway_ps})
	var link_zip := tmp.path_join("pack_link.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(link_proj, link_zip)["ok"]))

	var env_ok := _boot_minimal_pack_host(tree, tmp.path_join("saves_link"), PackedStringArray([link_zip]), _make_sandbox_manifest())
	assert_true(bool(env_ok["setup"]["ok"]), str(env_ok["setup"]["diagnostics"]))
	var rt_ok: GameRuntime = env_ok["runtime"]
	assert_error_code(await rt_ok.exploration.enter_map("pack_link:study", "west_door", {}, &"", 0.0), OK)
	assert_eq((rt_ok.exploration.get_active_room().get_node("Player") as Node2D).position, Vector2(64.0, 88.0))
	assert_error_code(await rt_ok.exploration.enter_map("pack_link:hall", "from_study", {}, &"", 0.0), OK)
	assert_eq((rt_ok.exploration.get_active_room().get_node("Player") as Node2D).position, Vector2(180.0, 60.0))

	# 2. 同包内出口指向目标房间不存在的出生点：导出阶段即报错
	var bad_intra_proj := PackProjectResource.new()
	bad_intra_proj.pack_id = "pack_intra"
	bad_intra_proj.kind = "datapack"
	bad_intra_proj.version = "1.0.0"
	bad_intra_proj.room_entries.append({"id": "pack_intra:a", "scene": make_named_room.call({"default": Vector2(40.0, 40.0)}, "pack_intra:b", "missing_door")})
	bad_intra_proj.room_entries.append({"id": "pack_intra:b", "scene": make_named_room.call({"default": Vector2(40.0, 40.0)}, "", "")})
	var bad_intra_res := PackExporter.export_pack_to_zip(bad_intra_proj, tmp.path_join("bad_intra.zip"))
	assert_false(bool(bad_intra_res["ok"]), "同包指向不存在目标出生点必须在导出阶段拒绝")
	assert_true(_has_diag_code(bad_intra_res["diagnostics"], "INVALID_PORTAL_TARGET_ENTRY"))

	# 3. 跨包指向另一玩家房间不存在的出生点：单包导出合法，启动期 PackRoomRuntime 给出含来源与目标明细的诊断
	var pack_x := PackProjectResource.new()
	pack_x.pack_id = "pack_x"
	pack_x.kind = "datapack"
	pack_x.version = "1.0.0"
	pack_x.room_entries.append({"id": "pack_x:start", "scene": make_named_room.call({"default": Vector2(40.0, 40.0)}, "pack_y:dest", "nonexistent_spawn")})
	var x_zip := tmp.path_join("pack_x.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(pack_x, x_zip)["ok"]))

	var pack_y := PackProjectResource.new()
	pack_y.pack_id = "pack_y"
	pack_y.kind = "datapack"
	pack_y.version = "1.0.0"
	pack_y.room_entries.append({"id": "pack_y:dest", "scene": make_named_room.call({"default": Vector2(40.0, 40.0)}, "", "")})
	var y_zip := tmp.path_join("pack_y.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(pack_y, y_zip)["ok"]))

	var env_bad := _boot_minimal_pack_host(tree, tmp.path_join("saves_bad_cross"), PackedStringArray([y_zip, x_zip]), _make_sandbox_manifest())
	assert_false(bool(env_bad["setup"]["ok"]), "跨包出口指向不存在出生点必须在运行期拦截")
	var found_detail := false
	for d in (env_bad["setup"]["diagnostics"] as Array):
		if String(d.get("code", "")) == "INVALID_PORTAL_TARGET_ENTRY":
			assert_eq(String(d.get("pack_id", "")), "pack_x")
			assert_eq(String(d.get("room_id", "")), "pack_x:start")
			assert_eq(String(d.get("portal_name", "")), "DoorPortal")
			assert_eq(String(d.get("target_map_id", "")), "pack_y:dest")
			assert_eq(String(d.get("target_entry_id", "")), "nonexistent_spawn")
			found_detail = true
	assert_true(found_detail, "诊断必须包含来源包、房间、出口、目标地图和目标出生点")

	# 4. 授权覆写改变目标房间入口后，按最终生效内容重新核验
	var p_to_v := PackProjectResource.new()
	p_to_v.pack_id = "pack_vlink"
	p_to_v.kind = "datapack"
	p_to_v.version = "1.0.0"
	p_to_v.room_entries.append({"id": "pack_vlink:outpost", "scene": make_named_room.call({"default": Vector2(40.0, 40.0)}, "base:village", "from_cavern")})
	var vlink_zip := tmp.path_join("pack_vlink.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(p_to_v, vlink_zip)["ok"]))

	var ov_drop := PackProjectResource.new()
	ov_drop.pack_id = "pack_ov_drop"
	ov_drop.kind = "datapack"
	ov_drop.version = "1.0.0"
	ov_drop.declared_overrides = PackedStringArray(["rooms/base:village"])
	ov_drop.room_entries.append({"id": "base:village", "scene": make_named_room.call({"default": Vector2(80.0, 80.0)}, "", "")})
	var ov_drop_zip := tmp.path_join("pack_ov_drop.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(ov_drop, ov_drop_zip)["ok"]))

	var ov_m := _make_sandbox_manifest()
	ov_m.open_override_targets = PackedStringArray(["rooms/base:village"])
	var env_ov_bad := _boot_minimal_pack_host(tree, tmp.path_join("saves_ov_bad"), PackedStringArray([vlink_zip, ov_drop_zip]), ov_m)
	assert_false(bool(env_ov_bad["setup"]["ok"]), "授权覆写移除了 base:village 的 from_cavern 后，引用该入口的出口必须被检出")
	assert_true(_has_diag_code(env_ov_bad["setup"]["diagnostics"], "INVALID_PORTAL_TARGET_ENTRY"))

	# 5. 第一方原生地图未主动声明 entry_ids 时，启动期仅确认地图存在而不提前实例化业务场景
	var env_native := _boot_minimal_pack_host(tree, tmp.path_join("saves_native"), PackedStringArray([vlink_zip]), _make_sandbox_manifest())
	assert_true(bool(env_native["setup"]["ok"]), "无 entry_ids 的第一方原生地图不应被静态误拒")


func test_p4_pack_manifest_dependencies_and_engine_compat_export_load_roundtrip() -> void:
	var tmp := _make_temp_abs_dir("b1_p4_manifest_parity")

	# 1. 基础依赖包 dep_base（1.2.0）
	var base_proj := PackProjectResource.new()
	base_proj.pack_id = "dep_base"
	base_proj.kind = "datapack"
	base_proj.version = "1.2.0"
	base_proj.room_entries.append({"id": "dep_base:hub", "scene": _make_sample_tile_room_scene("base:village", "default", 16)})
	var base_zip := tmp.path_join("dep_base.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(base_proj, base_zip)["ok"]))

	# 2. 按 Inspector 空 max_version="" 与 add_dependency 两种方式声明依赖，导出后均能被 PackLoader 正式加载
	var child_empty_max := PackProjectResource.new()
	child_empty_max.pack_id = "dep_child_a"
	child_empty_max.kind = "datapack"
	child_empty_max.version = "1.0.0"
	child_empty_max.dependencies = [{"id": "dep_base", "min_version": "1.0.0", "max_version": ""}]
	child_empty_max.room_entries.append({"id": "dep_child_a:wing", "scene": _make_sample_tile_room_scene("dep_base:hub", "default", 16)})
	var child_a_zip := tmp.path_join("dep_child_a.zip")
	var exp_a := PackExporter.export_pack_to_zip(child_empty_max, child_a_zip)
	assert_true(bool(exp_a["ok"]), "空 max_version 应在导出时规范化省略：" + str(exp_a["diagnostics"]))

	var child_bounded := PackProjectResource.new()
	child_bounded.pack_id = "dep_child_b"
	child_bounded.kind = "datapack"
	child_bounded.version = "1.0.0"
	child_bounded.add_dependency("dep_base", "1.0.0", "2.0.0")
	child_bounded.room_entries.append({"id": "dep_child_b:annex", "scene": _make_sample_tile_room_scene("dep_base:hub", "default", 16)})
	var child_b_zip := tmp.path_join("dep_child_b.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(child_bounded, child_b_zip)["ok"]))

	var loader := PackLoader.new()
	var load_ok := loader.load_packs("0.1.0", {}, {}, PackedStringArray([base_zip, child_a_zip, child_b_zip]))
	assert_true(load_ok.ok, "导出后的无上限依赖包与上下界范围依赖包必须全部通过 PackLoader：" + str(load_ok.diagnostics))

	# 3. 未安装依赖包时，单包自身可正常导出；实际缺少依赖或顺序错误仍由 PackLoader 在加载组合期拦截
	var load_missing := loader.load_packs("0.1.0", {}, {}, PackedStringArray([child_a_zip]))
	assert_false(load_missing.ok, "缺少依赖包时仍由 PackLoader 拦截")

	# 4. 自相矛盾的 engine_compat 与依赖上下界、自依赖、重复依赖在导出阶段提前报错
	var bad_ec := PackProjectResource.new()
	bad_ec.pack_id = "bad_ec"
	bad_ec.kind = "datapack"
	bad_ec.version = "1.0.0"
	bad_ec.engine_compat_min = "2.0.0"
	bad_ec.engine_compat_max = "1.0.0"
	bad_ec.room_entries.append({"id": "bad_ec:r1", "scene": _make_sample_tile_room_scene("base:village", "default", 16)})
	var bad_ec_res := PackExporter.export_pack_to_zip(bad_ec, tmp.path_join("bad_ec.zip"))
	assert_false(bool(bad_ec_res["ok"]))
	assert_true(_has_diag_code(bad_ec_res["diagnostics"], "INVALID_ENGINE_COMPAT"))

	var bad_dep := PackProjectResource.new()
	bad_dep.pack_id = "bad_dep"
	bad_dep.kind = "datapack"
	bad_dep.version = "1.0.0"
	bad_dep.dependencies = [
		{"id": "dep_base", "min_version": "2.0.0", "max_version": "1.0.0"},
		{"id": "bad_dep", "min_version": "1.0.0"},
	]
	bad_dep.room_entries.append({"id": "bad_dep:r1", "scene": _make_sample_tile_room_scene("base:village", "default", 16)})
	var bad_dep_res := PackExporter.export_pack_to_zip(bad_dep, tmp.path_join("bad_dep.zip"))
	assert_false(bool(bad_dep_res["ok"]))
	assert_true(_has_diag_code(bad_dep_res["diagnostics"], "INVALID_DEPENDENCIES"))
	assert_true(_has_diag_code(bad_dep_res["diagnostics"], "SELF_DEPENDENCY"))


func test_target_map_actual_availability_for_portals_anchors_overrides_and_e2e_crossing() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var tmp := _make_temp_abs_dir("b1_target_availability")

	var make_portal_room := func(entries_map: Dictionary, portal_target_map: String, portal_target_entry: String, portal_pos: Vector2 = Vector2(160.0, 120.0)) -> PackedScene:
		var r := RoomSettings.new()
		r.name = "AvailRoom"
		var ents := Node2D.new()
		ents.name = "Entries"
		for ename in entries_map:
			var m := Marker2D.new()
			m.name = String(ename)
			m.position = entries_map[ename] as Vector2
			ents.add_child(m)
		r.add_child(ents)
		if not portal_target_map.is_empty():
			var p := MapPortal2D.new()
			p.name = "ExitDoor"
			p.position = portal_pos
			p.target_map_id = portal_target_map
			p.target_entry_id = portal_target_entry
			var pc := CollisionShape2D.new()
			var pr := RectangleShape2D.new()
			pr.size = Vector2(36.0, 36.0)
			pc.shape = pr
			p.add_child(pc)
			r.add_child(p)
		_set_owner_recursive(r, r)
		var ps := PackedScene.new()
		ps.pack(r)
		r.free()
		return ps

	var boot_custom_host := func(base_rooms: Dictionary, register_map_ids: Array[String], pack_paths: PackedStringArray, manifest: PackCapabilityManifest) -> Dictionary:
		var host := Node2D.new()
		tree.root.add_child(host)
		_hosts.append(host)
		var exp_modes := ImplementationSet.new(TopDownExplorationMode.new(135.0, 40.0))
		assert_error_code(exp_modes.add(&"side", SideScrollExplorationMode.new(145.0, 900.0, 380.0)), OK)
		var rt := (preload("res://addons/starweave/runtime/game_runtime.tscn") as PackedScene).instantiate() as GameRuntime
		host.add_child(rt)
		var cfg := RuntimeBootConfig.new()
		cfg.save_dir = tmp.path_join("saves_%d" % _hosts.size())
		cfg.exploration_mode_set = exp_modes
		cfg.pack_paths = pack_paths
		cfg.open_override_targets = manifest.open_override_targets
		cfg.open_resource_targets = manifest.open_resource_targets
		cfg.base_definitions = {"rooms": base_rooms}
		assert_error_code(rt.boot(cfg), OK)
		for mid in register_map_ids:
			assert_error_code(rt.exploration.register_map(mid, _make_plain_host_room_scene()), OK)
		var prt := PackRoomRuntime.new()
		var setup := prt.setup_player_rooms(rt.content_registry, rt.exploration, manifest, exp_modes)
		return {"host": host, "runtime": rt, "pack_rooms": prt, "setup": setup}

	# 准备指向第一方花园（base:garden）的玩家大厅包（村庄 -> 玩家大厅 -> 花园）
	var hall_proj := PackProjectResource.new()
	hall_proj.pack_id = "pack_hall"
	hall_proj.kind = "datapack"
	hall_proj.version = "1.0.0"
	hall_proj.room_entries.append({
		"id": "pack_hall:grand_hall",
		"scene": make_portal_room.call({"default": Vector2(100.0, 120.0)}, "base:garden", "default", Vector2(160.0, 120.0)),
		"portal_anchor_id": "village_north_gate",
		"portal_target_entry_id": "default",
	})
	var hall_zip := tmp.path_join("pack_hall.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(hall_proj, hall_zip)["ok"]))

	# 1a. 第一方花园仅有 ContentRegistry 定义（带 entry_ids）但未注册场景 -> 拒绝且无残留
	var env_def_with_entries: Dictionary = boot_custom_host.call(
		{
			"base:village": {"id": "base:village", "entry_ids": ["default"]},
			"base:garden": {"id": "base:garden", "entry_ids": ["default"]},
		},
		["base:village"] as Array[String],
		PackedStringArray([hall_zip]),
		_make_sandbox_manifest()
	)
	assert_false(bool(env_def_with_entries["setup"]["ok"]), "仅有 ContentRegistry 定义（带 entry_ids）但未注册场景的出口目标必须拒绝")
	assert_true(_has_diag_code(env_def_with_entries["setup"]["diagnostics"], "INVALID_PORTAL_TARGET_MAP"))
	assert_false((env_def_with_entries["runtime"] as GameRuntime).exploration.has_map("pack_hall:grand_hall"), "装配失败不得残留半成品玩家地图")
	assert_true((env_def_with_entries["pack_rooms"] as PackRoomRuntime).get_active_anchors().is_empty(), "装配失败不得残留生效门锚点")

	# 1b. 第一方花园仅有 ContentRegistry 定义（无 entry_ids）且未注册场景 -> 同样拒绝且无残留
	var env_def_no_entries: Dictionary = boot_custom_host.call(
		{
			"base:village": {"id": "base:village"},
			"base:garden": {"id": "base:garden"},
		},
		["base:village"] as Array[String],
		PackedStringArray([hall_zip]),
		_make_sandbox_manifest()
	)
	assert_false(bool(env_def_no_entries["setup"]["ok"]), "仅有 ContentRegistry 定义（无 entry_ids）但未注册场景的出口目标必须拒绝")
	assert_true(_has_diag_code(env_def_no_entries["setup"]["diagnostics"], "INVALID_PORTAL_TARGET_MAP"))
	assert_false((env_def_no_entries["runtime"] as GameRuntime).exploration.has_map("pack_hall:grand_hall"))
	assert_true((env_def_no_entries["pack_rooms"] as PackRoomRuntime).get_active_anchors().is_empty())

	# 2. 门锚点宿主地图仅有 ContentRegistry 定义但未注册场景 -> 拒绝 MISSING_ANCHOR_HOST_MAP 且无残留
	var ghost_anchor_proj := PackProjectResource.new()
	ghost_anchor_proj.pack_id = "pack_hostchk"
	ghost_anchor_proj.kind = "datapack"
	ghost_anchor_proj.version = "1.0.0"
	ghost_anchor_proj.room_entries.append({
		"id": "pack_hostchk:side_room",
		"scene": make_portal_room.call({"default": Vector2(80.0, 80.0)}, "", ""),
		"portal_anchor_id": "village_north_gate",
		"portal_target_entry_id": "default",
	})
	var ghost_anchor_zip := tmp.path_join("pack_hostchk.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(ghost_anchor_proj, ghost_anchor_zip)["ok"]))
	var env_missing_host: Dictionary = boot_custom_host.call(
		{"base:village": {"id": "base:village", "entry_ids": ["default"]}},
		[] as Array[String],
		PackedStringArray([ghost_anchor_zip]),
		_make_sandbox_manifest()
	)
	assert_false(bool(env_missing_host["setup"]["ok"]), "仅有内容定义、未注册场景的门锚点宿主地图必须拒绝")
	assert_true(_has_diag_code(env_missing_host["setup"]["diagnostics"], "MISSING_ANCHOR_HOST_MAP"))
	assert_false((env_missing_host["runtime"] as GameRuntime).exploration.has_map("pack_hostchk:side_room"))
	assert_true((env_missing_host["pack_rooms"] as PackRoomRuntime).get_active_anchors().is_empty())

	# 3. 第一方花园直接 register_map()、无 ContentRegistry 定义 -> 正常通过
	var env_direct_native: Dictionary = boot_custom_host.call(
		{"base:village": {"id": "base:village"}},
		["base:village", "base:garden"] as Array[String],
		PackedStringArray([hall_zip]),
		_make_sandbox_manifest()
	)
	assert_true(bool(env_direct_native["setup"]["ok"]), "直接 register_map 的第一方原生地图无须登记 ContentRegistry：" + str(env_direct_native["setup"]["diagnostics"]))

	# 4 & 8. 第一方花园同时有内容定义和实际场景 -> 正常通过，并完成真实物理移动穿门：第一方村庄 -> 玩家大厅 -> 第一方花园
	var env_e2e: Dictionary = boot_custom_host.call(
		{
			"base:village": {"id": "base:village", "entry_ids": ["default"]},
			"base:garden": {"id": "base:garden", "entry_ids": ["default"]},
		},
		["base:village", "base:garden"] as Array[String],
		PackedStringArray([hall_zip]),
		_make_sandbox_manifest()
	)
	assert_true(bool(env_e2e["setup"]["ok"]), str(env_e2e["setup"]["diagnostics"]))
	var rt_e2e: GameRuntime = env_e2e["runtime"]
	var prt_e2e: PackRoomRuntime = env_e2e["pack_rooms"]
	var busy := {"flag": false}
	rt_e2e.exploration.map_entered.connect(func(map_id: String, _m: StringName, room: Node) -> void:
		prt_e2e.mount_host_anchor_portals(map_id, room, rt_e2e.exploration)
		AuthoringRuntimeHelper.bind_room_triggers(room, rt_e2e.exploration)
	)
	rt_e2e.exploration.map_exit_requested.connect(func(req: MapExitRequest) -> void:
		if busy["flag"]:
			return
		busy["flag"] = true
		var err := await rt_e2e.exploration.enter_map(req.target_map_id, req.entry_id, req.placement, req.mode_override, 0.0)
		busy["flag"] = false
		assert_error_code(err, OK)
	)
	assert_error_code(await rt_e2e.exploration.enter_map("base:village", "default", {}, &"", 0.0), OK)
	await _step_physics(tree, 2)
	# 从村庄经真实方向输入走入北门锚点 (320, 88) -> 进入玩家大厅 pack_hall:grand_hall
	var v_player := rt_e2e.exploration.get_active_room().get_node("Player") as CharacterBody2D
	v_player.position = Vector2(320.0, 128.0)
	await _step_physics(tree, 2)
	rt_e2e.input.set_virtual_move_vector(Vector2.UP)
	for _i in range(40):
		await tree.physics_frame
		if rt_e2e.exploration.get_active_map_id() == "pack_hall:grand_hall":
			break
	rt_e2e.input.set_virtual_move_vector(Vector2.ZERO)
	await _wait_for_map(tree, rt_e2e.exploration, "pack_hall:grand_hall")
	assert_eq(rt_e2e.exploration.get_active_map_id(), "pack_hall:grand_hall", "应通过物理移动穿门锚点进入玩家大厅")

	# 从玩家大厅 (100, 120) 向右物理移动走入出口 (160, 120) -> 进入第二张第一方地图 base:garden
	rt_e2e.input.set_virtual_move_vector(Vector2.RIGHT)
	for _i in range(45):
		await tree.physics_frame
		if rt_e2e.exploration.get_active_map_id() == "base:garden":
			break
	rt_e2e.input.set_virtual_move_vector(Vector2.ZERO)
	await _wait_for_map(tree, rt_e2e.exploration, "base:garden")
	assert_eq(rt_e2e.exploration.get_active_map_id(), "base:garden", "应通过玩家房间出口物理穿门进入第一方花园")

	# 5. 同批玩家地图相互引用（跨包且字典序逆序 z_wing -> a_wing 与 a_wing -> z_wing）不受顺序影响
	var pz := PackProjectResource.new()
	pz.pack_id = "pack_z"
	pz.kind = "datapack"
	pz.version = "1.0.0"
	pz.room_entries.append({"id": "pack_z:z_wing", "scene": make_portal_room.call({"default": Vector2(40.0, 40.0)}, "pack_a:a_wing", "default")})
	var pz_zip := tmp.path_join("pack_z.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(pz, pz_zip)["ok"]))

	var pa := PackProjectResource.new()
	pa.pack_id = "pack_a"
	pa.kind = "datapack"
	pa.version = "1.0.0"
	pa.room_entries.append({"id": "pack_a:a_wing", "scene": make_portal_room.call({"default": Vector2(40.0, 40.0)}, "pack_z:z_wing", "default")})
	var pa_zip := tmp.path_join("pack_a.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(pa, pa_zip)["ok"]))

	var env_mutual: Dictionary = boot_custom_host.call(
		{"base:village": {"id": "base:village"}},
		["base:village"] as Array[String],
		PackedStringArray([pz_zip, pa_zip]),
		_make_sandbox_manifest()
	)
	assert_true(bool(env_mutual["setup"]["ok"]), "同批跨包互引玩家房间必须不受登记顺序影响：" + str(env_mutual["setup"]["diagnostics"]))

	# 6. 授权覆写第一方地图 ID（rooms/base:garden）时，即使第一方未预先注册 base:garden，本批覆写后目标地图仍以最终生效内容可用并校验入口
	var ov_garden := PackProjectResource.new()
	ov_garden.pack_id = "pack_ov_garden"
	ov_garden.kind = "datapack"
	ov_garden.version = "1.0.0"
	ov_garden.declared_overrides = PackedStringArray(["rooms/base:garden"])
	ov_garden.room_entries.append({"id": "base:garden", "scene": make_portal_room.call({"default": Vector2(60.0, 60.0)}, "", "")})
	var ov_garden_zip := tmp.path_join("pack_ov_garden.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(ov_garden, ov_garden_zip)["ok"]))

	var ov_manifest := _make_sandbox_manifest()
	ov_manifest.open_override_targets = PackedStringArray(["rooms/base:garden"])
	var env_ov_avail: Dictionary = boot_custom_host.call(
		{
			"base:village": {"id": "base:village"},
			"base:garden": {"id": "base:garden"},
		},
		["base:village"] as Array[String],
		PackedStringArray([hall_zip, ov_garden_zip]),
		ov_manifest
	)
	assert_true(bool(env_ov_avail["setup"]["ok"]), "本批授权覆写 base:garden 后应以最终生效玩家房间为可用目标：" + str(env_ov_avail["setup"]["diagnostics"]))
	assert_true((env_ov_avail["runtime"] as GameRuntime).exploration.has_map("base:garden"))


func _boot_minimal_pack_host(
	tree: SceneTree,
	save_dir: String,
	pack_paths: PackedStringArray,
	manifest: PackCapabilityManifest
) -> Dictionary:
	var host := Node2D.new()
	tree.root.add_child(host)
	_hosts.append(host)

	var exp_modes := ImplementationSet.new(TopDownExplorationMode.new(135.0, 40.0))
	assert_error_code(exp_modes.add(&"side", SideScrollExplorationMode.new(145.0, 900.0, 380.0)), OK)

	var rt := (preload("res://addons/starweave/runtime/game_runtime.tscn") as PackedScene).instantiate() as GameRuntime
	host.add_child(rt)
	var cfg := RuntimeBootConfig.new()
	cfg.save_dir = save_dir
	cfg.exploration_mode_set = exp_modes
	cfg.pack_paths = pack_paths
	cfg.open_override_targets = manifest.open_override_targets
	cfg.open_resource_targets = manifest.open_resource_targets
	cfg.base_definitions = {
		"rooms": {
			"base:village": {"id": "base:village", "display_name": "测试雾灯村"},
		},
	}
	assert_error_code(rt.boot(cfg), OK)
	assert_error_code(rt.exploration.register_map("base:village", _make_plain_host_room_scene()), OK)

	var prt := PackRoomRuntime.new()
	var setup := prt.setup_player_rooms(rt.content_registry, rt.exploration, manifest, exp_modes)
	return {"host": host, "runtime": rt, "pack_rooms": prt, "setup": setup}


static func _make_sandbox_manifest() -> PackCapabilityManifest:
	var m := PackCapabilityManifest.new()
	m.allowed_exploration_modes = PackedStringArray(["", "side"])
	m.add_portal_anchor("village_north_gate", "base:village", Vector2(320.0, 88.0), Vector2(48.0, 24.0), "default", "北门扩展入口")
	return m


static func _make_plain_host_room_scene() -> PackedScene:
	var root := Node2D.new()
	root.name = "PlainHostVillage"
	var entries := Node2D.new()
	entries.name = "Entries"
	var d := Marker2D.new()
	d.name = "default"
	d.position = Vector2(150.0, 210.0)
	entries.add_child(d)
	root.add_child(entries)
	var p := CharacterBody2D.new()
	p.name = "Player"
	p.position = Vector2(150.0, 210.0)
	var col := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(12.0, 12.0)
	col.shape = rect
	p.add_child(col)
	root.add_child(p)
	_set_owner_recursive(root, root)
	var ps := PackedScene.new()
	ps.pack(root)
	root.free()
	return ps


static func _make_sample_tile_room_scene(return_map_id: String, return_entry_id: String, tile_size: int) -> PackedScene:
	var root := RoomSettings.new()
	root.name = "SamplePlayerRoom"
	root.use_camera_bounds = true
	root.camera_bounds = Rect2i(0, 0, 320, 240)

	var bg := ColorRect.new()
	bg.name = "Backdrop"
	bg.offset_right = 320.0
	bg.offset_bottom = 240.0
	bg.z_index = -20
	bg.color = Color(0.10, 0.14, 0.18, 1.0)
	root.add_child(bg)

	var img := Image.create(tile_size * 4, tile_size * 4, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.3, 0.45, 0.4, 1.0))
	var tex := ImageTexture.create_from_image(img)

	# 视觉地面层
	var ground := TileMapLayer.new()
	ground.name = "ground"
	ground.z_index = -10
	ground.tile_set = _make_tileset(tex, tile_size, false, [Vector2i(0, 0), Vector2i(1, 0)])
	for y in range(15):
		for x in range(20):
			ground.set_cell(Vector2i(x, y), 0, Vector2i((x + y) % 2, 0))
	root.add_child(ground)

	# 实心碰撞墙层
	var walls := TileMapLayer.new()
	walls.name = "walls"
	walls.z_index = 0
	walls.tile_set = _make_tileset(tex, tile_size, true, [Vector2i(2, 0)])
	for x in range(20):
		walls.set_cell(Vector2i(x, 0), 0, Vector2i(2, 0))
		walls.set_cell(Vector2i(x, 14), 0, Vector2i(2, 0))
	for y in range(1, 14):
		walls.set_cell(Vector2i(0, y), 0, Vector2i(2, 0))
		walls.set_cell(Vector2i(19, y), 0, Vector2i(2, 0))
	root.add_child(walls)

	# 矩形补充碰撞柱
	var pillar := StaticBody2D.new()
	pillar.name = "CenterPillar"
	pillar.position = Vector2(220.0, 120.0)
	var pcol := CollisionShape2D.new()
	var prect := RectangleShape2D.new()
	prect.size = Vector2(24.0, 24.0)
	pcol.shape = prect
	pillar.add_child(pcol)
	root.add_child(pillar)

	# 出生点
	var entries := Node2D.new()
	entries.name = "Entries"
	var sp := Marker2D.new()
	sp.name = "default"
	sp.position = Vector2(96.0, 120.0)
	entries.add_child(sp)
	root.add_child(entries)

	# 返回出口
	var portal := MapPortal2D.new()
	portal.name = "ReturnToVillage"
	portal.position = Vector2(160.0, 200.0)
	portal.target_map_id = return_map_id
	portal.target_entry_id = return_entry_id
	var portal_col := CollisionShape2D.new()
	var portal_rect := RectangleShape2D.new()
	portal_rect.size = Vector2(40.0, 20.0)
	portal_col.shape = portal_rect
	portal.add_child(portal_col)
	root.add_child(portal)

	# 交互标记
	var statue := InteractableMarker2D.new()
	statue.name = "AncientStatue"
	statue.position = Vector2(144.0, 108.0)
	statue.interactable_id = "pack_alpha:statue"
	statue.display_name = "古老石碑"
	statue.quest_event_id = ""
	root.add_child(statue)

	_set_owner_recursive(root, root)
	var packed := PackedScene.new()
	packed.pack(root)
	root.free()
	return packed


static func _make_exp_a_topdown_128x128_scene() -> PackedScene:
	var root := RoomSettings.new()
	root.name = "ExpATopDown128"
	root.use_camera_bounds = true
	root.camera_bounds = Rect2i(0, 0, 2048, 2048)

	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.24, 0.36, 0.28, 1.0))
	var tex := ImageTexture.create_from_image(img)

	var ground := TileMapLayer.new()
	ground.name = "ground"
	ground.z_index = -10
	ground.tile_set = _make_tileset(tex, 16, false, [Vector2i(0, 0), Vector2i(1, 0)])
	for y in range(128):
		for x in range(128):
			ground.set_cell(Vector2i(x, y), 0, Vector2i(0 if (x + y) % 7 != 0 else 1, 0))
	root.add_child(ground)

	var roads := TileMapLayer.new()
	roads.name = "roads_detail"
	roads.z_index = -5
	roads.tile_set = _make_tileset(tex, 16, false, [Vector2i(2, 0), Vector2i(3, 0), Vector2i(0, 1)])
	for y in range(128):
		for x in range(61, 67):
			roads.set_cell(Vector2i(x, y), 0, Vector2i(2, 0))
	for x in range(128):
		for y in range(61, 67):
			roads.set_cell(Vector2i(x, y), 0, Vector2i(2, 0))
	for y in range(52, 76):
		for x in range(52, 76):
			roads.set_cell(Vector2i(x, y), 0, Vector2i(3, 0))
	for y in range(4, 124, 3):
		for x in range(4, 124, 5):
			if roads.get_cell_source_id(Vector2i(x, y)) == -1:
				roads.set_cell(Vector2i(x, y), 0, Vector2i(0, 1))
	root.add_child(roads)

	var walls := TileMapLayer.new()
	walls.name = "walls_buildings"
	walls.z_index = 0
	walls.tile_set = _make_tileset(tex, 16, true, [Vector2i(1, 1), Vector2i(2, 1), Vector2i(3, 1)])
	for x in range(128):
		for ty in [0, 1, 126, 127]:
			walls.set_cell(Vector2i(x, ty), 0, Vector2i(1, 1))
	for y in range(2, 126):
		for tx in [0, 1, 126, 127]:
			walls.set_cell(Vector2i(tx, y), 0, Vector2i(1, 1))
	for h in [Vector2i(14, 14), Vector2i(36, 14), Vector2i(82, 14), Vector2i(14, 86), Vector2i(36, 86), Vector2i(82, 86)]:
		for dy in range(10):
			for dx in range(14):
				if dy < 7 or dx < 5 or dx > 8:
					walls.set_cell(Vector2i(h.x + dx, h.y + dy), 0, Vector2i(2, 1))
	root.add_child(walls)

	var fg := TileMapLayer.new()
	fg.name = "foreground_decor"
	fg.z_index = 10
	fg.tile_set = _make_tileset(tex, 16, false, [Vector2i(0, 2), Vector2i(1, 2)])
	for i in range(6, 122, 4):
		for j in range(6, 122, 8):
			fg.set_cell(Vector2i(i, j), 0, Vector2i(0, 2))
			fg.set_cell(Vector2i(i + 1, j), 0, Vector2i(1, 2))
	root.add_child(fg)

	var col_extra := TileMapLayer.new()
	col_extra.name = "collision_extra"
	col_extra.visible = false
	col_extra.tile_set = _make_tileset(tex, 16, true, [Vector2i(0, 0)])
	for y in range(10, 118):
		for dx in range(4):
			col_extra.set_cell(Vector2i(110 + dx, y), 0, Vector2i(0, 0))
	root.add_child(col_extra)

	var solid := StaticBody2D.new()
	solid.name = "FountainBase"
	solid.position = Vector2(1024.0, 920.0)
	var scol := CollisionShape2D.new()
	var srect := RectangleShape2D.new()
	srect.size = Vector2(48.0, 32.0)
	scol.shape = srect
	solid.add_child(scol)
	root.add_child(solid)

	var entries := Node2D.new()
	entries.name = "Entries"
	var sp := Marker2D.new()
	sp.name = "default"
	sp.position = Vector2(1024.0, 1024.0)
	entries.add_child(sp)
	root.add_child(entries)

	var portal := MapPortal2D.new()
	portal.name = "SouthGate"
	portal.position = Vector2(1024.0, 1960.0)
	portal.target_map_id = "base:village"
	portal.target_entry_id = "default"
	var pcol := CollisionShape2D.new()
	var prect := RectangleShape2D.new()
	prect.size = Vector2(48.0, 24.0)
	pcol.shape = prect
	portal.add_child(pcol)
	root.add_child(portal)

	var sign_m := InteractableMarker2D.new()
	sign_m.name = "PlazaSign"
	sign_m.position = Vector2(1040.0, 1000.0)
	sign_m.interactable_id = "map_exp_a:sign"
	sign_m.display_name = "广场路标"
	root.add_child(sign_m)

	_set_owner_recursive(root, root)
	var packed := PackedScene.new()
	packed.pack(root)
	root.free()
	return packed


static func _make_exp_b_sidescroll_256x32_scene() -> PackedScene:
	var root := RoomSettings.new()
	root.name = "ExpBSideScroll256"
	root.use_camera_bounds = true
	root.camera_bounds = Rect2i(0, 0, 4096, 512)

	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.20, 0.24, 0.34, 1.0))
	var tex := ImageTexture.create_from_image(img)

	var bg := TileMapLayer.new()
	bg.name = "bg_wall"
	bg.z_index = -10
	bg.tile_set = _make_tileset(tex, 16, false, [Vector2i(0, 0), Vector2i(1, 0)])
	for y in range(32):
		for x in range(256):
			bg.set_cell(Vector2i(x, y), 0, Vector2i(0 if y < 22 else 1, 0))
	root.add_child(bg)

	var bg_det := TileMapLayer.new()
	bg_det.name = "bg_detail"
	bg_det.z_index = -5
	bg_det.tile_set = _make_tileset(tex, 16, false, [Vector2i(2, 0)])
	for x in range(4, 252, 8):
		for y in range(4, 26):
			bg_det.set_cell(Vector2i(x, y), 0, Vector2i(2, 0))
	root.add_child(bg_det)

	var terrain := TileMapLayer.new()
	terrain.name = "terrain_platforms"
	terrain.z_index = 0
	terrain.tile_set = _make_tileset(tex, 16, true, [Vector2i(1, 1), Vector2i(2, 1)])
	for x in range(256):
		for ty in [0, 1, 27, 28, 29, 30, 31]:
			terrain.set_cell(Vector2i(x, ty), 0, Vector2i(1, 1))
	for y in range(2, 27):
		for tx in [0, 1, 254, 255]:
			terrain.set_cell(Vector2i(tx, y), 0, Vector2i(1, 1))
	for seg in range(12):
		var px := 12 + seg * 20
		var py := 22 if seg % 2 == 0 else 17
		for dx in range(10):
			terrain.set_cell(Vector2i(px + dx, py), 0, Vector2i(2, 1))
	root.add_child(terrain)

	var fg := TileMapLayer.new()
	fg.name = "foreground"
	fg.z_index = 10
	fg.tile_set = _make_tileset(tex, 16, false, [Vector2i(0, 2)])
	for x in range(6, 250, 6):
		for y in [2, 3, 26]:
			fg.set_cell(Vector2i(x, y), 0, Vector2i(0, 2))
	root.add_child(fg)

	var entries := Node2D.new()
	entries.name = "Entries"
	var sp := Marker2D.new()
	sp.name = "default"
	sp.position = Vector2(96.0, 416.0)
	entries.add_child(sp)
	root.add_child(entries)

	var portal := MapPortal2D.new()
	portal.name = "EastExit"
	portal.position = Vector2(4000.0, 416.0)
	portal.target_map_id = "base:village"
	portal.target_entry_id = "default"
	var pcol := CollisionShape2D.new()
	var prect := RectangleShape2D.new()
	prect.size = Vector2(32.0, 48.0)
	pcol.shape = prect
	portal.add_child(pcol)
	root.add_child(portal)

	var pillar := InteractableMarker2D.new()
	pillar.name = "RuinPillar"
	pillar.position = Vector2(180.0, 416.0)
	pillar.interactable_id = "map_exp_b:pillar"
	pillar.display_name = "遗迹石柱"
	root.add_child(pillar)

	_set_owner_recursive(root, root)
	var packed := PackedScene.new()
	packed.pack(root)
	root.free()
	return packed


static func _make_tileset(tex: Texture2D, tile_size: int, solid: bool, coords: Array[Vector2i]) -> TileSet:
	var ts := TileSet.new()
	ts.tile_size = Vector2i(tile_size, tile_size)
	if solid:
		ts.add_physics_layer(0)
	var atlas := TileSetAtlasSource.new()
	atlas.texture = tex
	atlas.texture_region_size = Vector2i(tile_size, tile_size)
	ts.add_source(atlas, 0)
	var half := tile_size * 0.5
	var poly := PackedVector2Array([Vector2(-half, -half), Vector2(half, -half), Vector2(half, half), Vector2(-half, half)])
	for ac in coords:
		atlas.create_tile(ac)
		if solid:
			var td := atlas.get_tile_data(ac, 0)
			td.add_collision_polygon(0)
			td.set_collision_polygon_points(0, 0, poly)
	return ts


static func _count_room_tiles(room_dict: Dictionary) -> int:
	var total := 0
	for l in (room_dict.get("tile_layers", []) as Array):
		total += ((l as Dictionary).get("cells", []) as Array).size() / 3
	return total


static func _has_diag_code(diags: Array, code: String) -> bool:
	for d in diags:
		if d is Dictionary and String((d as Dictionary).get("code", "")) == code:
			return true
	return false


static func _set_owner_recursive(node: Node, root: Node) -> void:
	for child in node.get_children():
		if child is Node:
			(child as Node).owner = root
			_set_owner_recursive(child as Node, root)


static func _press_key(input_svc: InputActionService, key: Key) -> void:
	var d := InputEventKey.new()
	d.physical_keycode = key
	d.keycode = key
	d.pressed = true
	input_svc.feed_input_event(d)
	var u := InputEventKey.new()
	u.physical_keycode = key
	u.keycode = key
	u.pressed = false
	input_svc.feed_input_event(u)


static func _step_physics(tree: SceneTree, frames: int) -> void:
	for _i in range(frames):
		await tree.physics_frame
	await tree.process_frame


static func _wait_for_map(tree: SceneTree, exploration: ExplorationRunner, expected_map_id: String) -> void:
	var deadline := Time.get_ticks_msec() + 2000
	while Time.get_ticks_msec() < deadline:
		if exploration.get_active_map_id() == expected_map_id and not exploration.is_entering_map():
			await _step_physics(tree, 2)
			return
		await tree.process_frame


func _make_temp_abs_dir(tag: String) -> String:
	var abs_dir := ProjectSettings.globalize_path("user://pack_b1_%s_%d_%d" % [tag, Time.get_ticks_usec(), _tmp_dirs.size()])
	DirAccess.make_dir_recursive_absolute(abs_dir)
	_tmp_dirs.append(abs_dir)
	return abs_dir


static func _remove_tree(abs_dir: String) -> void:
	if not DirAccess.dir_exists_absolute(abs_dir):
		return
	var d := DirAccess.open(abs_dir)
	if d == null:
		return
	d.include_navigational = false
	d.include_hidden = true
	d.list_dir_begin()
	var item := d.get_next()
	while not item.is_empty():
		var full := abs_dir.path_join(item)
		if d.is_link(item):
			DirAccess.remove_absolute(full)
		elif DirAccess.dir_exists_absolute(full):
			_remove_tree(full)
		else:
			DirAccess.remove_absolute(full)
		item = d.get_next()
	d.list_dir_end()
	DirAccess.remove_absolute(abs_dir)
