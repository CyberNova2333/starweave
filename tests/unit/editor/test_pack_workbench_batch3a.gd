# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## Step 5D 批 3A 阶段二核心逻辑无头测试套件：
## 覆盖工作台状态、快照五态与锚点返回语义、嵌套外部/内嵌资源保存计划与过期感知、
## 节点预设与轻扫/正式导出同源性，以及真实写入期间中止子进程并完整保护旧目录/ZIP 包。

const _StateScript := preload("res://addons/starweave/editor/pack_workbench_state.gd")
const _PresetsScript := preload("res://addons/starweave/editor/pack_node_presets.gd")
const _QuickCheckScript := preload("res://addons/starweave/editor/pack_live_quick_check.gd")
const _RunnerScript := preload("res://addons/starweave/editor/pack_export_runner.gd")
const _PanelScript := preload("res://addons/starweave/editor/pack_workbench_panel.gd")

var _temp_dirs: Array[String] = []
var _seq: int = 0


func after_each() -> void:
	for d in _temp_dirs:
		_remove_tree(d)
	_temp_dirs.clear()


func test_state_project_rooms_snapshot_five_states_and_anchor_return_semantics() -> void:
	var tmp := _make_temp_dir("b3a_s2_state")
	var st: _StateScript = _StateScript.new()

	# 1. 默认无快照状态：允许编辑与检查，正式导出前须二次确认，不阻断
	assert_eq(int(st.snapshot_state), int(_StateScript.SnapshotState.NONE))
	assert_true(st.needs_no_snapshot_export_confirmation())
	assert_false(st.is_snapshot_blocking_export())

	# 2. 新建工程与房间登记/更新/移除
	var bad_proj := st.create_new_project(tmp.path_join("bad.tres"), "base")
	assert_false(bool(bad_proj["ok"]), "保留命名空间 base 应被拒绝")
	var proj_path := tmp.path_join("my_pack.tres")
	var mk := st.create_new_project(proj_path, "pack_demo", "datapack", "演示包")
	assert_true(bool(mk["ok"]), "新建合法工程应成功：" + str(mk))
	assert_true(st.has_project())
	assert_eq(st.get_pack_id(), "pack_demo")

	var r_reg := st.register_room_entry("pack_demo:hall", tmp.path_join("hall.tscn"), "大厅", "", "village_north_gate", "default", "进大厅")
	assert_true(bool(r_reg["ok"]))
	assert_eq(st.get_room_entries().size(), 1)
	var r_upd := st.update_room_entry(0, {"display_name": "星光大厅", "exploration_mode_id": "side"})
	assert_true(bool(r_upd["ok"]))
	assert_eq(String(st.get_room_entries()[0]["display_name"]), "星光大厅")
	assert_eq(String(st.get_room_entries()[0]["exploration_mode_id"]), "side")

	# 3. 能力快照五态严格区分：完整 / 旧版部分 / 引擎版本差异 / 路径缺失与损坏（绝不静默降级）
	var manifest := PackCapabilityManifest.new()
	manifest.allowed_exploration_modes = PackedStringArray(["", "side"])
	manifest.add_portal_anchor("village_north_gate", "base:village", Vector2(320.0, 88.0), Vector2(48.0, 24.0), "from_north", "北门入口")
	var cat := ActionCatalog.new()
	cat.register_builtin_actions()

	var full_snap_path := tmp.path_join("snap_full.json")
	_write_text(full_snap_path, JSON.stringify(manifest.export_creator_snapshot("0.1.0", cat)))
	var load_full := st.load_snapshot(full_snap_path)
	assert_true(bool(load_full["ok"]))
	assert_eq(int(st.snapshot_state), int(_StateScript.SnapshotState.VALID_COMPLETE))
	assert_false(st.needs_no_snapshot_export_confirmation())
	assert_false(st.is_snapshot_blocking_export())

	# 门锚点返回目标语义：host_map_id=base:village, return_entry_id=from_north（绝不将 anchor_id 当作 target_map_id）
	var ret_target := st.resolve_anchor_return_target("village_north_gate")
	assert_true(bool(ret_target["ok"]))
	assert_eq(String(ret_target["host_map_id"]), "base:village")
	assert_eq(String(ret_target["return_entry_id"]), "from_north")

	# 旧版部分快照（action_schemas_complete=false）
	var part_snap_path := tmp.path_join("snap_partial.json")
	_write_text(part_snap_path, JSON.stringify(manifest.export_creator_snapshot("0.1.0", {})))
	var load_part := st.load_snapshot(part_snap_path)
	assert_true(bool(load_part["ok"]))
	assert_eq(int(st.snapshot_state), int(_StateScript.SnapshotState.VALID_PARTIAL))

	# 引擎版本差异提醒（包要求 engine_compat_min=0.2.0，而快照为 0.1.0）
	st.project_resource.set("engine_compat_min", "0.2.0")
	var load_ver := st.load_snapshot(full_snap_path)
	assert_true(bool(load_ver["ok"]))
	assert_eq(int(st.snapshot_state), int(_StateScript.SnapshotState.VERSION_MISMATCH))
	assert_true(st.snapshot_status_message.contains("引擎版本不等同于目标游戏内容版本"))
	st.project_resource.set("engine_compat_min", "0.1.0")

	# 路径缺失 -> ERROR（绝不静默降级为 NONE）
	var load_miss := st.load_snapshot(tmp.path_join("does_not_exist.json"))
	assert_false(bool(load_miss["ok"]))
	assert_eq(int(st.snapshot_state), int(_StateScript.SnapshotState.ERROR))
	assert_true(st.is_snapshot_blocking_export())
	assert_false(st.needs_no_snapshot_export_confirmation())

	# JSON 损坏 -> ERROR
	var bad_json_path := tmp.path_join("broken.json")
	_write_text(bad_json_path, "{broken")
	var load_broken := st.load_snapshot(bad_json_path)
	assert_false(bool(load_broken["ok"]))
	assert_eq(int(st.snapshot_state), int(_StateScript.SnapshotState.ERROR))
	assert_true(st.is_snapshot_blocking_export())

	# 主动清除后才回到 NONE
	st.clear_snapshot()
	assert_eq(int(st.snapshot_state), int(_StateScript.SnapshotState.NONE))
	assert_false(st.is_snapshot_blocking_export())
	assert_true(st.needs_no_snapshot_export_confirmation())


func test_nested_external_and_embedded_resource_save_plan_and_staleness() -> void:
	var tmp := _make_temp_dir("b3a_s2_saveplan")
	var item_path := tmp.path_join("item_gem.tres")
	var quest_path := tmp.path_join("quest_main.tres")
	var bundle_path := tmp.path_join("bundle.tres")
	var proj_path := tmp.path_join("pack.tres")
	var room_path := tmp.path_join("room_a.tscn")
	var unrelated_scene := tmp.path_join("unrelated_title.tscn")

	var item := ItemResource.new()
	item.id = "pack_sp:gem"
	item.display_name = "旧宝石"
	assert_error_code(ResourceSaver.save(item, item_path), OK)

	# 带内嵌子资源（ConditionResource 无独立 resource_path）的外部 QuestResource
	var cond := ConditionResource.new()
	cond.kind = ConditionResource.Kind.ITEM_AT_LEAST
	cond.item_id = "pack_sp:gem"
	cond.min_count = 1
	var rule := QuestRuleResource.new()
	rule.rule_id = "r1"
	rule.from_stage = "start"
	rule.event_id = "pack_sp:ev"
	rule.condition = cond
	rule.to_stage = "done"
	var quest := QuestResource.new()
	quest.id = "pack_sp:q1"
	quest.initial_stage = "start"
	quest.stages = PackedStringArray(["start", "done"])
	quest.rules = [rule]
	assert_error_code(ResourceSaver.save(quest, quest_path), OK)

	var bundle := ContentBundleResource.new()
	bundle.items = [ResourceLoader.load(item_path)]
	bundle.quests = [ResourceLoader.load(quest_path)]
	assert_error_code(ResourceSaver.save(bundle, bundle_path), OK)

	assert_true(bool(_PresetsScript.create_standard_room_scene(room_path)["ok"]))
	var proj := PackProjectResource.new()
	proj.pack_id = "pack_sp"
	proj.kind = "datapack"
	proj.version = "1.0.0"
	proj.add_room_entry("pack_sp:room_a", room_path, "房间 A")
	proj.content_bundle = ResourceLoader.load(bundle_path)
	assert_error_code(ResourceSaver.save(proj, proj_path), OK)

	var st: _StateScript = _StateScript.new()
	assert_true(bool(st.load_project(proj_path)["ok"]))

	# 模拟 Godot 4.8 编辑器外部 UndoRedo 修改嵌套 item.tres（不发出 changed 信号！）
	var loaded_bundle := st.project_resource.get("content_bundle") as Resource
	var loaded_item := (loaded_bundle.get("items") as Array)[0] as Resource
	loaded_item.set("display_name", "新璀璨宝石")

	# 核验保存计划：包含 room_a.tscn，忽略无关场景 unrelated_title.tscn，且外部资源顺序包含 item_gem / quest_main / bundle / pack（绝不含 :: 子路径）
	var plan: Dictionary = st.build_save_confirmation_plan(PackedStringArray([room_path, unrelated_scene]))
	var scenes_to_save: Array = plan["unsaved_project_scenes"]
	assert_eq(scenes_to_save.size(), 1, "只应纳入本包工程关联的未保存场景")
	assert_eq(String(scenes_to_save[0]), room_path)

	var all_ext: Array[String] = plan["all_external_order"]
	assert_true(all_ext.has(item_path), "必须收集到深层嵌套外部 item.tres")
	assert_true(all_ext.has(quest_path), "必须收集到外部 quest.tres")
	assert_true(all_ext.has(bundle_path), "必须收集到 bundle.tres")
	assert_true(all_ext.has(proj_path), "必须收集到 pack.tres")
	for ep in all_ext:
		assert_false(ep.contains("::"), "外部保存清单绝不得把内嵌子资源路径当成独立文件：" + ep)
	assert_true(all_ext.find(item_path) < all_ext.find(bundle_path), "子资源应排在父内容束之前保存")
	assert_true(all_ext.find(bundle_path) < all_ext.find(proj_path), "内容束应排在包工程之前保存")

	# 显式保存清单后核对磁盘文件与重新载入值确实更新为 "新璀璨宝石"
	var save_res: Dictionary = st.save_external_resources(all_ext, plan["external_resources"] as Dictionary)
	assert_true(bool(save_res["ok"]))
	assert_true(FileAccess.get_file_as_string(item_path).contains("新璀璨宝石"), "磁盘 item.tres 必须已实际落盘新名称")

	# 验证结果过期感知：记录检查结果后改动工程 -> results_stale 置 true
	var rev_before: int = st.content_revision
	st.record_job_result("validate", true, "", [], rev_before)
	assert_false(st.results_stale)
	st.mark_resource_dirty(st.project_resource)
	assert_true(st.results_stale, "检查完成后修改内容必须标记旧结果为已过期")


func test_presets_and_live_quick_check_align_with_pack_exporter() -> void:
	var tmp := _make_temp_dir("b3a_s2_presets")
	var room_path := tmp.path_join("shrine.tscn")
	assert_true(bool(_PresetsScript.create_standard_room_scene(room_path, "ShrineRoom")["ok"]))

	var ps := ResourceLoader.load(room_path, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	var root := ps.instantiate() as Node2D
	assert_true(root != null)

	# 使用预设工厂逐项添加所有 3A 支持组件
	assert_true(bool(_PresetsScript.add_spawn_point(root, null, Vector2(96.0, 96.0), "east")["ok"]))
	assert_true(bool(_PresetsScript.add_npc_interactable(root, null, "pack_pr")["ok"]))
	assert_true(bool(_PresetsScript.add_pickup_chest_preset(root, null, "pack_pr")["ok"]))
	assert_true(bool(_PresetsScript.add_map_portal(root, null, "base:village", "default")["ok"]))
	assert_true(bool(_PresetsScript.add_conditional_portal_preset(root, null, "pack_pr", "pack_pr:inner", "default")["ok"]))
	assert_true(bool(_PresetsScript.add_encounter_zone(root, null, "pack_pr")["ok"]))
	assert_true(bool(_PresetsScript.add_solid_box(root, null)["ok"]))
	assert_true(bool(_PresetsScript.add_tile_layer(root, null, false, 16)["ok"]))
	assert_true(bool(_PresetsScript.add_tile_layer(root, null, true, 16)["ok"]))

	# 核验轻扫与 PackExporter 正式提取在合法预设场景上均零错误
	var qc_ok: Array[Dictionary] = _QuickCheckScript.scan_live_room(root, room_path, "pack_pr:shrine", "pack_pr", {"pack_pr:shrine": true})
	var qc_err_count := 0
	var qc_info_count := 0
	for d in qc_ok:
		if String(d.get("severity", "")) == "error":
			qc_err_count += 1
		elif String(d.get("severity", "")) == "info":
			qc_info_count += 1
	assert_eq(qc_err_count, 0, "全部预设组件经轻扫应零错误：" + str(qc_ok))
	assert_true(qc_info_count >= 1, "指向外部地图 base:village 的出口应给出 RUNTIME_ONLY_REF 提示而非错误")

	var exp_ok := PackExporter.extract_room_from_scene(root, {"id": "pack_pr:shrine", "owner_pack_id": "pack_pr"})
	assert_true(bool(exp_ok["ok"]), "全部预设组件经 PackExporter 提取应 100% 通过：" + str(exp_ok["diagnostics"]))

	# 注入 3 项典型错误（裸 Marker2D、不受支持的 Label、偏移非零的 TileMapLayer）-> 轻扫与 PackExporter 同报错误，无矛盾
	var loose := Marker2D.new()
	loose.name = "BadMarker"
	root.add_child(loose)
	var lbl := Label.new()
	lbl.name = "BadLabel"
	root.add_child(lbl)
	var bad_tl := root.get_node("TileLayers/GroundLayer") as TileMapLayer
	bad_tl.position = Vector2(8.0, 0.0)

	var qc_bad: Array[Dictionary] = _QuickCheckScript.scan_live_room(root, room_path, "pack_pr:shrine", "pack_pr")
	var exp_bad := PackExporter.extract_room_from_scene(root, {"id": "pack_pr:shrine", "owner_pack_id": "pack_pr"})
	assert_false(bool(exp_bad["ok"]))
	var qc_codes := {}
	for d in qc_bad:
		qc_codes[String(d.get("code", ""))] = true
	var exp_codes := {}
	for d in (exp_bad["diagnostics"] as Array):
		exp_codes[String((d as Dictionary).get("code", ""))] = true
	for expected_code in ["UNSUPPORTED_NODE_LOCATION", "UNSUPPORTED_NODE_TYPE", "UNSUPPORTED_TILE_LAYER_OFFSET"]:
		assert_true(qc_codes.has(expected_code), "轻扫应捕获错误码 %s（实际 %s）" % [expected_code, str(qc_codes.keys())])
		assert_true(exp_codes.has(expected_code), "正式导出应同样捕获错误码 %s（实际 %s）" % [expected_code, str(exp_codes.keys())])

	root.free()


func test_export_runner_mid_write_abort_preserves_old_dir_and_zip_packs() -> void:
	var tmp := _make_temp_dir("b3a_s2_runner")
	var room_path := tmp.path_join("room.tscn")
	assert_true(bool(_PresetsScript.create_standard_room_scene(room_path)["ok"]))

	var proj_v1 := PackProjectResource.new()
	proj_v1.pack_id = "pack_ab"
	proj_v1.kind = "datapack"
	proj_v1.version = "1.0.0"
	proj_v1.add_room_entry("pack_ab:hall", room_path, "一版")
	var proj_v1_path := tmp.path_join("pack_v1.tres")
	assert_error_code(ResourceSaver.save(proj_v1, proj_v1_path), OK)

	var proj_v2 := PackProjectResource.new()
	proj_v2.pack_id = "pack_ab"
	proj_v2.kind = "datapack"
	proj_v2.version = "2.0.0"
	proj_v2.add_room_entry("pack_ab:hall", room_path, "二版")
	var proj_v2_path := tmp.path_join("pack_v2.tres")
	assert_error_code(ResourceSaver.save(proj_v2, proj_v2_path), OK)

	# 准备已有有效 v1 目录包与 v1 ZIP 包
	var out_dir := tmp.path_join("pack_ab_dir")
	var out_zip := tmp.path_join("pack_ab.zip")
	assert_true(bool(PackExporter.export_pack_to_directory(proj_v1, out_dir)["ok"]))
	assert_true(bool(PackExporter.export_pack_to_zip(proj_v1, out_zip)["ok"]))
	var v1_dir_manifest := FileAccess.get_file_as_string(out_dir.path_join("pack.json"))
	var v1_zip_bytes := FileAccess.get_file_as_bytes(out_zip)

	# 准备真实慢速写入模拟脚本：在 staging 路径实际写出部分数据后持续等待，确保中止发生在真实写入期间！
	var slow_cli := tmp.path_join("slow_writer_cli.gd")
	_write_text(slow_cli, """extends SceneTree
func _init() -> void:
	var out_p := ""
	var as_zip := false
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--output="):
			out_p = a.substr(9)
		elif a == "--zip":
			as_zip = true
	if not out_p.is_empty():
		if as_zip:
			DirAccess.make_dir_recursive_absolute(out_p.get_base_dir())
			var f := FileAccess.open(out_p, FileAccess.WRITE)
			if f != null:
				f.store_string("PARTIAL_ZIP_IN_PROGRESS")
				f.close()
		else:
			DirAccess.make_dir_recursive_absolute(out_p)
			var f2 := FileAccess.open(out_p.path_join("partial.tmp"), FileAccess.WRITE)
			if f2 != null:
				f2.store_string("PARTIAL_DIR_IN_PROGRESS")
				f2.close()
	OS.delay_msec(10000)
	quit(0)
""")

	var runner: _RunnerScript = _RunnerScript.new()

	# 1. 目录包：真实写入期间主动中止 -> 旧目录包 100% 完好、临时目录与报告已清理、子进程已退出
	runner.cli_script_override = slow_cli
	var st_dir_run: Dictionary = runner.start_export(proj_v2_path, out_dir, false, "", 1)
	assert_true(bool(st_dir_run["ok"]))
	var dir_staging := String(st_dir_run["staging_path"])
	var dir_pid := int(st_dir_run["pid"])
	# 等待子进程真正开始向 staging 写出 partial.tmp 后再中止
	var waited := 0
	while not FileAccess.file_exists(dir_staging.path_join("partial.tmp")) and waited < 4000:
		OS.delay_msec(20)
		waited += 20
	assert_true(FileAccess.file_exists(dir_staging.path_join("partial.tmp")), "应确认子进程已真正开始写入临时目录后再发起中止")
	assert_true(runner.request_abort())
	var dir_abort_res := _poll_until_done(runner, 5000)
	assert_true(bool(dir_abort_res.get("aborted", false)))
	assert_eq(runner.get_active_pid(), -1, "中止收尾后运行器不得残留活动子进程句柄")
	assert_false(_is_os_pid_alive(dir_pid), "中止收尾后操作系统子进程必须已完全退出")
	assert_false(DirAccess.dir_exists_absolute(dir_staging), "中止收尾后临时目录必须已清理")
	assert_eq(FileAccess.get_file_as_string(out_dir.path_join("pack.json")), v1_dir_manifest, "目录包写入期间中止后原有 v1 包必须完好无损")

	# 2. ZIP 包：真实写入期间主动中止 -> 旧 ZIP 字节 100% 完好、临时 ZIP 已清理、子进程已退出
	var st_zip_run: Dictionary = runner.start_export(proj_v2_path, out_zip, true, "", 2)
	assert_true(bool(st_zip_run["ok"]))
	var zip_staging := String(st_zip_run["staging_path"])
	var zip_pid := int(st_zip_run["pid"])
	waited = 0
	while not FileAccess.file_exists(zip_staging) and waited < 4000:
		OS.delay_msec(20)
		waited += 20
	assert_true(FileAccess.file_exists(zip_staging), "应确认子进程已真正开始写入临时 ZIP 后再发起中止")
	assert_true(runner.request_abort())
	var zip_abort_res := _poll_until_done(runner, 5000)
	assert_true(bool(zip_abort_res.get("aborted", false)))
	assert_eq(runner.get_active_pid(), -1)
	assert_false(_is_os_pid_alive(zip_pid), "ZIP 中止后操作系统子进程必须已完全退出")
	assert_false(FileAccess.file_exists(zip_staging), "中止收尾后临时 ZIP 必须已清理")
	assert_eq(FileAccess.get_file_as_bytes(out_zip), v1_zip_bytes, "ZIP 包写入期间中止后原有 v1 包字节必须完好无损")

	# 3. 恢复真实 export_cli.gd：中止收尾后再次执行目录导出与 ZIP 导出均成功替换至 v2，且 --validate-only 正常通过
	runner.cli_script_override = ""
	var val_st: Dictionary = runner.start_validate(proj_v2_path, "", 3)
	assert_true(bool(val_st["ok"]))
	var val_done := _poll_until_done(runner, 10000)
	assert_true(bool(val_done.get("ok", false)))
	assert_eq(String(val_done.get("kind", "")), "validate")

	var exp_dir_st: Dictionary = runner.start_export(proj_v2_path, out_dir, false, "", 4)
	assert_true(bool(exp_dir_st["ok"]))
	var exp_dir_done := _poll_until_done(runner, 10000)
	assert_true(bool(exp_dir_done.get("ok", false)))
	assert_true(FileAccess.get_file_as_string(out_dir.path_join("pack.json")).contains("\"2.0.0\""))

	var exp_zip_st: Dictionary = runner.start_export(proj_v2_path, out_zip, true, "", 5)
	assert_true(bool(exp_zip_st["ok"]))
	var exp_zip_done := _poll_until_done(runner, 10000)
	assert_true(bool(exp_zip_done.get("ok", false)))
	var load_v2 := PackLoader.new().load_packs("0.1.0", {}, {}, PackedStringArray([out_zip]))
	assert_true(load_v2.ok and load_v2.registry.get_datapacks()[0].version == "2.0.0")

	# 4. 非内容包目录保护：启动前即拒绝，绝不启动子进程或破坏用户文件
	var non_pack := tmp.path_join("keep_my_files")
	DirAccess.make_dir_recursive_absolute(non_pack)
	_write_text(non_pack.path_join("notes.txt"), "important")
	var rej: Dictionary = runner.start_export(proj_v2_path, non_pack, false, "", 6)
	assert_false(bool(rej["ok"]))
	assert_eq(String(rej.get("code", "")), "OUTPUT_DIR_NOT_EMPTY")
	assert_eq(FileAccess.get_file_as_string(non_pack.path_join("notes.txt")), "important")


func test_panel_save_confirm_no_snapshot_confirm_error_blocking_and_anchor_return() -> void:
	var tmp := _make_temp_dir("b3a_s3_panel_flow")
	var proj_path := tmp.path_join("pack_ui.tres")
	var room_path := tmp.path_join("hall.tscn")
	var unrelated_path := tmp.path_join("unrelated.tscn")
	var item_path := tmp.path_join("item_key.tres")
	var bundle_path := tmp.path_join("bundle.tres")
	var out_zip := tmp.path_join("out_ui.zip")

	# 准备嵌套外部资源与内嵌条件子资源，测试面板保存确认与内嵌资源脏追踪
	var item := ItemResource.new()
	item.id = "pack_ui:key"
	item.display_name = "旧钥匙"
	assert_error_code(ResourceSaver.save(item, item_path), OK)

	var cond := ConditionResource.new()
	cond.kind = ConditionResource.Kind.ITEM_AT_LEAST
	cond.item_id = "pack_ui:key"
	cond.min_count = 1
	var rule := QuestRuleResource.new()
	rule.rule_id = "r1"
	rule.from_stage = "s0"
	rule.event_id = "pack_ui:ev"
	rule.condition = cond
	rule.to_stage = "s1"
	var quest := QuestResource.new()
	quest.id = "pack_ui:q1"
	quest.initial_stage = "s0"
	quest.stages = PackedStringArray(["s0", "s1"])
	quest.rules = [rule]
	var bundle := ContentBundleResource.new()
	bundle.items = [ResourceLoader.load(item_path)]
	bundle.quests = [quest]
	assert_error_code(ResourceSaver.save(bundle, bundle_path), OK)

	var panel: _PanelScript = _PanelScript.new()
	var current_root: Array = [null]
	var unsaved_list: Array = [PackedStringArray([room_path, unrelated_path])]
	var saved_batches: Array = []
	var fail_next_scene_save: Array = [false]
	var selected_nodes: Array = []

	panel.set_editor_bridge({
		"get_edited_scene_root": func() -> Node:
			return current_root[0] as Node,
		"get_unsaved_scenes": func() -> PackedStringArray:
			return unsaved_list[0] as PackedStringArray,
		"get_undo_redo": func() -> Variant:
			return null,
		"open_scene": func(spath: String) -> void:
			if current_root[0] != null and is_instance_valid(current_root[0]):
				(current_root[0] as Node).free()
			var ps := ResourceLoader.load(spath, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
			var inst := ps.instantiate() if ps != null else null
			if inst != null:
				inst.scene_file_path = spath
			current_root[0] = inst,
		"save_specific_scenes": func(paths: Array[String]) -> Dictionary:
			saved_batches.append(paths.duplicate())
			if bool(fail_next_scene_save[0]):
				return {"ok": false, "message": "模拟磁盘只读"}
			for sp in paths:
				if current_root[0] != null and (current_root[0] as Node).scene_file_path == sp:
					var ps_out := PackedScene.new()
					ps_out.pack(current_root[0] as Node)
					ResourceSaver.save(ps_out, sp)
			return {"ok": true},
		"select_node": func(n: Node) -> void:
			selected_nodes.append(n),
		"edit_node": func(_n: Node) -> void:
			pass,
		"inspect_object": func(_o: Object, _f: String = "") -> void:
			pass,
	})

	# 1. 新建工程与房间，挂接嵌套内容束并导入快照测试锚点返回出口
	assert_true(bool(panel.create_project_from_inputs(proj_path, "pack_ui", "面板测试包")["ok"]))
	assert_true(bool(panel.create_and_register_room("pack_ui:hall", "测试厅", room_path)["ok"]))
	assert_true(current_root[0] != null, "新建房间后应通过桥接打开场景")
	panel.state.project_resource.set("content_bundle", ResourceLoader.load(bundle_path))
	panel.state.refresh_resource_watches()

	var manifest := PackCapabilityManifest.new()
	manifest.add_portal_anchor("village_north_gate", "base:village", Vector2(320.0, 88.0), Vector2(48.0, 24.0), "from_north", "北门")
	var snap_path := tmp.path_join("snap.json")
	_write_text(snap_path, JSON.stringify(manifest.export_creator_snapshot("0.1.0", {})))
	assert_true(bool(panel.load_snapshot_file(snap_path)["ok"]))

	# 在面板表单中选择锚点并点击添加返回原地图出口
	var anchor_idx := -1
	for i in range(panel.rooms_tab.room_anchor_option.item_count):
		if String(panel.rooms_tab.room_anchor_option.get_item_metadata(i)) == "village_north_gate":
			anchor_idx = i
			break
	assert_true(anchor_idx >= 0, "下拉框应列出快照开放门锚点")
	panel.rooms_tab.room_anchor_option.select(anchor_idx)
	assert_true(bool(panel.apply_room_form_changes()["ok"]))
	var ret_res: Dictionary = panel.add_return_portal_for_selected_room()
	assert_true(bool(ret_res["ok"]), "添加返回原地图出口应成功：" + str(ret_res))
	var ret_portal := ret_res["node"] as Node
	assert_eq(String(ret_portal.get("target_map_id")), "base:village", "返回出口 target_map_id 必须为宿主地图而非锚点 ID")
	assert_eq(String(ret_portal.get("target_entry_id")), "from_north", "返回出口 target_entry_id 必须为锚点 return_entry_id")

	# 2. 内嵌子资源在 Inspector 中被编辑 -> 归并标脏所属外部 .tres
	var loaded_bundle := panel.state.project_resource.get("content_bundle") as Resource
	var loaded_item := (loaded_bundle.get("items") as Array)[0] as Resource
	loaded_item.set("display_name", "面板更新钥匙")
	var embedded_cond := (((loaded_bundle.get("quests") as Array)[0] as Resource).get("rules") as Array)[0].get("condition") as Resource
	panel.on_inspector_property_edited(embedded_cond, "flag_name")
	var plan_check: Dictionary = panel.state.build_save_confirmation_plan(PackedStringArray())
	assert_true((plan_check["dirty_external_resources"] as Array).has(bundle_path), "内嵌条件子资源修改必须将所属 bundle.tres 标脏")

	# 3. 损坏快照 -> 显式阻断导出与检查，绝不静默降级；主动清除后才恢复无快照模式
	var broken_snap := tmp.path_join("broken_snap.json")
	_write_text(broken_snap, "{not_json")
	assert_false(bool(panel.load_snapshot_file(broken_snap)["ok"]))
	assert_true(panel.validate_btn.disabled and panel.export_btn.disabled, "损坏快照必须禁用检查与导出按钮")
	var blocked_exp: Dictionary = panel.request_export()
	assert_false(bool(blocked_exp["ok"]))
	assert_eq(String(blocked_exp.get("code", "")), "INVALID_SNAPSHOT_JSON")

	panel.clear_snapshot_file()
	assert_false(panel.export_btn.disabled, "主动清除损坏快照后应允许无快照模式")

	# 4. 无快照导出全链：保存取消 -> 中止；保存失败 -> 中止；保存通过（不触碰无关场景）-> 无快照二次确认取消 -> 再确认 -> 导出成功且含新 item 名称！
	panel.export_format_option.select(1)
	panel.export_output_edit.text = out_zip
	var step1: Dictionary = panel.request_export()
	assert_eq(String(step1.get("awaiting", "")), "save_confirm")
	panel.save_confirm_dialog.canceled.emit()
	assert_false(panel.runner.is_busy())
	assert_false(FileAccess.file_exists(out_zip), "取消保存绝不得导出内容包")

	fail_next_scene_save[0] = true
	assert_eq(String(panel.request_export().get("awaiting", "")), "save_confirm")
	panel.save_confirm_dialog.confirmed.emit()
	assert_false(panel.runner.is_busy(), "保存场景失败必须中止导出")
	assert_false(FileAccess.file_exists(out_zip))

	fail_next_scene_save[0] = false
	saved_batches.clear()
	assert_eq(String(panel.request_export().get("awaiting", "")), "save_confirm")
	panel.save_confirm_dialog.confirmed.emit()
	assert_eq(saved_batches.size(), 1)
	assert_eq((saved_batches[0] as Array).size(), 1, "只能保存关联场景 room_path，绝不得保存 unrelated.tscn")
	assert_eq(String((saved_batches[0] as Array)[0]), room_path)
	assert_false(panel.runner.is_busy(), "无快照导出在保存确认后必须先进入二次确认，不得直接启动子进程")

	panel.no_snapshot_confirm_dialog.canceled.emit()
	assert_false(panel.runner.is_busy())
	assert_false(FileAccess.file_exists(out_zip))

	# 再次发起并确认保存 + 确认无快照导出
	unsaved_list[0] = PackedStringArray([unrelated_path])
	assert_eq(String(panel.request_export().get("awaiting", "")), "save_confirm")
	panel.save_confirm_dialog.confirmed.emit()
	panel.no_snapshot_confirm_dialog.confirmed.emit()
	assert_true(panel.runner.is_busy(), "确认二次弹窗后应异步启动导出子进程")
	var done_poll := _poll_panel_until_idle(panel, 10000)
	assert_true(done_poll, "异步导出应在超时内完成")
	assert_true(panel.state.last_result_ok, "无快照确认导出应成功：" + panel.status_label.text)
	assert_true(FileAccess.file_exists(out_zip))

	var zr := ZIPReader.new()
	assert_error_code(zr.open(out_zip), OK)
	var items_json := zr.read_file("data/items/pack_ui__key.json").get_string_from_utf8()
	zr.close()
	assert_true(items_json.contains("面板更新钥匙"), "导出 ZIP 内必须体现已确认落盘的嵌套外部 item.tres 修改")

	if current_root[0] != null and is_instance_valid(current_root[0]):
		(current_root[0] as Node).free()
	panel.shutdown()
	panel.free()


func test_panel_lifecycle_scene_closed_busy_lock_stale_and_diagnostic_locate() -> void:
	var tmp := _make_temp_dir("b3a_s3_panel_life")
	var proj_path := tmp.path_join("pack_life.tres")
	var proj2_path := tmp.path_join("pack_other.tres")
	var room_path := tmp.path_join("room_l.tscn")
	var item_path := tmp.path_join("bad_item.tres")
	var out_zip := tmp.path_join("life.zip")

	var other_proj := PackProjectResource.new()
	other_proj.pack_id = "pack_other"
	assert_error_code(ResourceSaver.save(other_proj, proj2_path), OK)

	var bad_item := ItemResource.new()
	bad_item.id = "bad_item"
	assert_error_code(ResourceSaver.save(bad_item, item_path), OK)

	var panel: _PanelScript = _PanelScript.new()
	var current_root: Array = [null]
	var inspected: Array = []
	var selected: Array = []

	panel.set_editor_bridge({
		"get_edited_scene_root": func() -> Node:
			return current_root[0] as Node,
		"get_unsaved_scenes": func() -> PackedStringArray:
			return PackedStringArray(),
		"get_undo_redo": func() -> Variant:
			return null,
		"open_scene": func(spath: String) -> void:
			if current_root[0] != null and is_instance_valid(current_root[0]):
				(current_root[0] as Node).free()
			var ps := ResourceLoader.load(spath, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
			var inst := ps.instantiate() if ps != null else null
			if inst != null:
				inst.scene_file_path = spath
			current_root[0] = inst,
		"select_node": func(n: Node) -> void:
			selected.append(n),
		"edit_node": func(_n: Node) -> void:
			pass,
		"inspect_object": func(obj: Object, field: String = "") -> void:
			inspected.append({"obj": obj, "field": field}),
	})

	assert_true(bool(panel.create_project_from_inputs(proj_path, "pack_life", "生命周期测试")["ok"]))
	assert_true(bool(panel.create_and_register_room("pack_life:r1", "一室", room_path)["ok"]))
	panel.export_format_option.select(1)
	panel.export_output_edit.text = out_zip

	# 1. 启动导出子进程期间：禁止切工程，且关闭场景（on_scene_closed）不得销毁面板或中止导出
	assert_eq(String(panel.request_export().get("awaiting", "")), "save_confirm")
	panel.save_confirm_dialog.confirmed.emit()
	panel.no_snapshot_confirm_dialog.confirmed.emit()
	assert_true(panel.runner.is_busy())

	var sw_res: Dictionary = panel.open_project_file(proj2_path)
	assert_false(bool(sw_res["ok"]), "子进程运行期间必须拒绝切换内容包工程")
	assert_eq(panel.state.project_path, proj_path)

	# 模拟关闭当前正在编辑的房间场景
	(current_root[0] as Node).free()
	current_root[0] = null
	panel.on_scene_closed(room_path)
	assert_true(panel.runner.is_busy(), "关闭单个场景绝不得中止基于磁盘文件的独立导出")
	assert_true(panel.state.has_project(), "关闭场景后工作台仍须保留当前工程")

	assert_true(_poll_panel_until_idle(panel, 10000), "关闭场景后导出仍应顺利完成")
	assert_true(panel.state.last_result_ok)
	assert_false(panel.stale_banner_label.visible)

	# 2. 导出完成后修改工程内容 -> 结果过期横幅立即亮起
	panel.on_inspector_property_edited(panel.state.project_resource, "display_name")
	assert_true(panel.stale_banner_label.visible, "结果产出后内容被修改必须展示已过期提示")

	# 3. 诊断点击定位：场景节点错误应打开目标场景并选中子节点；带 resource_path 且无 node_path 的错误应定位资源而非误切场景
	var loc_node: Dictionary = panel.locate_diagnostic({
		"scene_path": room_path,
		"node_path": "Entries/default",
		"field": "position",
	})
	assert_true(bool(loc_node["ok"]))
	assert_eq(String(loc_node.get("target_type", "")), "node")
	assert_eq(String((loc_node.get("node") as Node).name), "default")
	assert_true(selected.size() >= 1)

	inspected.clear()
	var loc_res: Dictionary = panel.locate_diagnostic({
		"scene_path": room_path,
		"node_path": "",
		"resource_path": item_path,
		"field": "id",
	})
	assert_true(bool(loc_res["ok"]))
	assert_eq(String(loc_res.get("target_type", "")), "resource")
	assert_eq(String(loc_res.get("resource_path", "")), item_path)
	assert_eq(inspected.size(), 1)
	assert_eq(String(inspected[0]["field"]), "id")

	# 4. 布局状态导出与恢复往返（_get_window_layout / _set_window_layout 底座）
	var saved_layout: Dictionary = panel.export_layout_state()
	assert_eq(String(saved_layout["project_path"]), proj_path)
	assert_eq(String(saved_layout["export_output_path"]), out_zip)
	var panel2: _PanelScript = _PanelScript.new()
	panel2.import_layout_state(saved_layout)
	assert_eq(panel2.state.project_path, proj_path)
	assert_eq(panel2.export_output_edit.text, out_zip)
	assert_true(panel2.is_export_as_zip())
	panel2.shutdown()
	panel2.free()

	if current_root[0] != null and is_instance_valid(current_root[0]):
		(current_root[0] as Node).free()
	panel.shutdown()
	panel.free()


func test_r1_review_regressions_overwrite_guards_quick_check_parity_undo_stale_and_button_recovery() -> void:
	var tmp := _make_temp_dir("b3a_r1_reg")
	var proj_path := tmp.path_join("existing_pack.tres")
	var room_path := tmp.path_join("existing_room.tscn")
	var dup_room_path := tmp.path_join("never_written.tscn")
	var out_zip := tmp.path_join("r1_out.zip")

	# 1. Blocking #2: 防覆写已有工程 .tres 与已有房间 .tscn，且重复 room_id 必须在落盘前拦截
	var st: _StateScript = _StateScript.new()
	assert_true(bool(st.create_new_project(proj_path, "pack_r1", "datapack", "原始工程")["ok"]))
	var orig_proj_text := FileAccess.get_file_as_string(proj_path)
	var overwrite_proj := st.create_new_project(proj_path, "pack_r2", "datapack", "覆盖尝试")
	assert_false(bool(overwrite_proj["ok"]), "不得覆写已存在的包工程 .tres")
	assert_eq(FileAccess.get_file_as_string(proj_path), orig_proj_text)

	assert_true(bool(_PresetsScript.create_standard_room_scene(room_path)["ok"]))
	var orig_room_text := FileAccess.get_file_as_string(room_path)
	var overwrite_room := _PresetsScript.create_standard_room_scene(room_path)
	assert_false(bool(overwrite_room["ok"]), "不得覆写已存在的房间场景 .tscn")
	assert_eq(FileAccess.get_file_as_string(room_path), orig_room_text)

	# 2. Blocking #5 & Non-Blocking #11: 多形状 StaticBody2D、6 启用 + 1 禁用偏移 TileMapLayer 与内置脚本轻扫一致
	var ps := ResourceLoader.load(room_path, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	var root := ps.instantiate() as Node2D
	var multi_wall := StaticBody2D.new()
	multi_wall.name = "MultiWall"
	for i in range(2):
		var cs := CollisionShape2D.new()
		cs.name = "Shape%d" % i
		var rect := RectangleShape2D.new()
		rect.size = Vector2(32.0, 16.0)
		cs.shape = rect
		cs.position = Vector2(float(i * 40), 0.0)
		multi_wall.add_child(cs)
	root.get_node("Solids").add_child(multi_wall)
	var tl_parent := root.get_node("TileLayers")
	var valid_ts := TileSet.new()
	valid_ts.tile_size = Vector2i(16, 16)
	for i in range(6):
		var tl := TileMapLayer.new()
		tl.name = "Layer%d" % i
		tl.collision_enabled = false
		tl.tile_set = valid_ts
		tl_parent.add_child(tl)
	var disabled_tl := TileMapLayer.new()
	disabled_tl.name = "DisabledRefLayer"
	disabled_tl.enabled = false
	disabled_tl.position = Vector2(16.0, 16.0)
	tl_parent.add_child(disabled_tl)

	var qc_multi: Array[Dictionary] = _QuickCheckScript.scan_live_room(root, room_path, "pack_r1:r1", "pack_r1")
	var qc_multi_errs := 0
	for d in qc_multi:
		if String(d.get("severity", "")) == "error":
			qc_multi_errs += 1
	assert_eq(qc_multi_errs, 0, "多形状 StaticBody2D 与 6 启用 + 1 禁用偏移瓦片层应与 PackExporter 一致零报错：" + str(qc_multi))
	var exp_multi := PackExporter.extract_room_from_scene(root, {"id": "pack_r1:r1", "owner_pack_id": "pack_r1"})
	assert_true(bool(exp_multi["ok"]), "PackExporter 应同样接受该场景：" + str(exp_multi["diagnostics"]))

	# 内置无路径脚本必须被轻扫捕获为 UNSUPPORTED_SCRIPT
	var embedded_scr := GDScript.new()
	embedded_scr.source_code = "extends Node2D\n"
	embedded_scr.reload()
	var bad_holder := Node2D.new()
	bad_holder.name = "EmbeddedHolder"
	bad_holder.set_script(embedded_scr)
	root.add_child(bad_holder)
	var qc_emb: Array[Dictionary] = _QuickCheckScript.scan_live_room(root, room_path, "pack_r1:r1", "pack_r1")
	var found_emb_err := false
	for d in qc_emb:
		if String(d.get("code", "")) == "UNSUPPORTED_SCRIPT":
			found_emb_err = true
	assert_true(found_emb_err, "轻扫必须捕获无文件路径的内置自定义脚本")
	root.free()

	# 3. Blocking #6 / #7 & Non-Blocking #8 / #9 / #10: 面板级回归验证
	var panel: _PanelScript = _PanelScript.new()
	var cur_root: Array = [null]
	var allow_open_scene: Array = [true]
	panel.set_editor_bridge({
		"get_edited_scene_root": func() -> Node:
			return cur_root[0] as Node,
		"get_unsaved_scenes": func() -> PackedStringArray:
			return PackedStringArray(),
		"get_undo_redo": func() -> Variant:
			return null,
		"get_inspected_object": func() -> Object:
			return null,
		"open_scene": func(sp: String) -> void:
			if not bool(allow_open_scene[0]):
				return
			if cur_root[0] != null and is_instance_valid(cur_root[0]):
				(cur_root[0] as Node).free()
			var p2 := ResourceLoader.load(sp, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
			var inst := p2.instantiate() if p2 != null else null
			if inst != null:
				inst.scene_file_path = sp
			cur_root[0] = inst,
		"edit_node": func(_n: Node) -> void:
			pass,
		"select_node": func(_n: Node) -> void:
			pass,
		"inspect_object": func(_o: Object, _f: String = "") -> void:
			pass,
	})
	assert_true(bool(panel.open_project_file(proj_path)["ok"]))
	assert_true(bool(panel.state.register_room_entry("pack_r1:r1", room_path, "一室")["ok"]))
	panel.call("_refresh_all_ui")

	# 重复 room_id 创建房间必须在写盘前拒绝
	var dup_res: Dictionary = panel.create_and_register_room("pack_r1:r1", "重名室", dup_room_path)
	assert_false(bool(dup_res["ok"]))
	assert_false(FileAccess.file_exists(dup_room_path), "重复 room_id 绝不得先落盘 .tscn")

	# Non-Blocking #10: 检查器修改 engine_compat_min 立即刷新快照状态至 VERSION_MISMATCH
	var manifest := PackCapabilityManifest.new()
	var snap_path := tmp.path_join("snap_v.json")
	_write_text(snap_path, JSON.stringify(manifest.export_creator_snapshot("0.1.0", {})))
	assert_true(bool(panel.load_snapshot_file(snap_path)["ok"]))
	assert_eq(int(panel.state.snapshot_state), int(_StateScript.SnapshotState.VALID_PARTIAL))
	panel.state.project_resource.set("engine_compat_min", "0.9.0")
	panel.on_inspector_property_edited(panel.state.project_resource, "engine_compat_min")
	assert_eq(int(panel.state.snapshot_state), int(_StateScript.SnapshotState.VERSION_MISMATCH))
	panel.state.project_resource.set("engine_compat_min", "0.1.0")
	panel.on_inspector_property_edited(panel.state.project_resource, "engine_compat_min")

	# Blocking #7: 导出运行中切换场景 -> 结束后房间操作按钮必须全部恢复可用
	panel.export_format_option.select(1)
	panel.export_output_edit.text = out_zip
	assert_eq(String(panel.request_export().get("awaiting", "")), "save_confirm")
	panel.save_confirm_dialog.confirmed.emit()
	assert_true(panel.runner.is_busy())
	panel.on_scene_changed(null)
	assert_true(panel.rooms_tab.new_room_btn.disabled and panel.rooms_tab.apply_room_btn.disabled and panel.rooms_tab.remove_room_btn.disabled)
	assert_true(_poll_panel_until_idle(panel, 10000))
	assert_false(panel.rooms_tab.new_room_btn.disabled, "任务结束后新建房间按钮必须恢复可用")
	assert_false(panel.rooms_tab.register_current_room_btn.disabled, "任务结束后登记当前场景按钮必须恢复可用")
	assert_false(panel.rooms_tab.apply_room_btn.disabled, "任务结束后应用房间配置按钮必须恢复可用")
	assert_false(panel.rooms_tab.remove_room_btn.disabled, "任务结束后移除房间按钮必须恢复可用")

	# Blocking #6: 2D 视口 / UndoRedo 变更触发过期横幅（无关场景不误报，活动项目场景或全局历史触发）
	assert_false(panel.stale_banner_label.visible)
	var unrelated_node := Node2D.new()
	unrelated_node.scene_file_path = tmp.path_join("unrelated_other.tscn")
	cur_root[0] = unrelated_node
	panel.on_scene_changed(unrelated_node)
	panel.on_undo_redo_changed(false)
	assert_false(panel.stale_banner_label.visible, "无关场景普通编辑不得误报包结果过期")
	panel.on_undo_redo_changed(true)
	assert_true(panel.stale_banner_label.visible, "全局历史变更（如外部 .tres UndoRedo）必须触发结果过期提醒")

	# Non-Blocking #8: 短节点名回退定位与切场景失败保护
	var p_portal := MapPortal2D.new()
	p_portal.name = "MyNamedPortal"
	var r_inst := (ResourceLoader.load(room_path, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene).instantiate() as Node2D
	r_inst.get_node("Portals").add_child(p_portal)
	p_portal.owner = r_inst
	var r_pack := PackedScene.new()
	r_pack.pack(r_inst)
	r_inst.free()
	assert_error_code(ResourceSaver.save(r_pack, room_path), OK)

	allow_open_scene[0] = false
	var loc_fail: Dictionary = panel.locate_diagnostic({"scene_path": room_path, "node_path": "MyNamedPortal"})
	assert_false(bool(loc_fail["ok"]), "open_scene 未能切至目标场景时 locate_diagnostic 应返回失败")
	allow_open_scene[0] = true
	var loc_short: Dictionary = panel.locate_diagnostic({"scene_path": room_path, "node_path": "MyNamedPortal"})
	assert_true(bool(loc_short["ok"]))
	assert_eq(String((loc_short["node"] as Node).name), "MyNamedPortal", "无斜杠短节点名应回退 find_child 精准命中 Portals/MyNamedPortal")

	# Non-Blocking #9: 空 _pending_job_kind 调用 _launch_pending_job 必须安全拒绝
	var empty_launch: Dictionary = panel.call("_launch_pending_job")
	assert_false(bool(empty_launch["ok"]))

	if cur_root[0] != null and is_instance_valid(cur_root[0]):
		(cur_root[0] as Node).free()
	panel.shutdown()
	panel.free()


func test_p2_project_switch_save_discard_cancel_failure_and_unsaved_hooks() -> void:
	var tmp := _make_temp_dir("b3a_p2_switch")
	var proj_a := tmp.path_join("pack_a.tres")
	var proj_b := tmp.path_join("pack_b.tres")
	var proj_c := tmp.path_join("pack_c.tres")
	var hall_path := tmp.path_join("hall.tscn")
	var cave_path := tmp.path_join("cave.tscn")

	var panel: _PanelScript = _PanelScript.new()
	var cur_root: Array = [null]
	panel.set_editor_bridge({
		"get_edited_scene_root": func() -> Node:
			return cur_root[0] as Node,
		"get_unsaved_scenes": func() -> PackedStringArray:
			return PackedStringArray(),
		"get_undo_redo": func() -> Variant:
			return null,
		"get_inspected_object": func() -> Object:
			return null,
		"open_scene": func(sp: String) -> void:
			if cur_root[0] != null and is_instance_valid(cur_root[0]):
				(cur_root[0] as Node).free()
			var p2 := ResourceLoader.load(sp, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
			var inst := p2.instantiate() if p2 != null else null
			if inst != null:
				inst.scene_file_path = sp
			cur_root[0] = inst,
		"edit_node": func(_n: Node) -> void:
			pass,
		"select_node": func(_n: Node) -> void:
			pass,
		"inspect_object": func(_o: Object, _f: String = "") -> void:
			pass,
	})

	# 1. 创建工程 A + 房间 Hall 并保存干净基线
	assert_true(bool(panel.create_project_from_inputs(proj_a, "pack_a", "工程 A")["ok"]))
	assert_true(bool(panel.create_and_register_room("pack_a:hall", "Hall", hall_path)["ok"]))
	assert_true(bool(panel.get_unsaved_status_text().contains("pack_a.tres")), "原生 _get_unsaved_status 应报告未保存工程修改")
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))
	assert_eq(panel.get_unsaved_status_text(), "", "经原生 _save_external_data 保存后未保存状态应清空")

	# 未发生修改时创建工程 B 绝不弹出无意义保存确认
	assert_true(bool(panel.create_project_from_inputs(proj_b, "pack_b", "工程 B")["ok"]))
	assert_eq(panel.state.project_path, proj_b)
	assert_true(bool(panel.open_project_file(proj_a)["ok"]), "未修改的 B 切回 A 也不应弹窗")
	assert_eq(panel.state.project_path, proj_a)

	# 2. 复现问题二：新增洞穴 Cave + 修改 Hall 显示名为 ChangedHall 点应用 -> 新建工程 C
	assert_true(bool(panel.create_and_register_room("pack_a:cave", "Cave", cave_path)["ok"]))
	panel.rooms_tab.room_list.select(0)
	panel.rooms_tab.room_list.item_selected.emit(0)
	panel.rooms_tab.room_name_edit.text = "ChangedHall"
	assert_true(bool(panel.apply_room_form_changes()["ok"]))
	assert_eq(panel.state.get_room_entries().size(), 2)

	# 2a) 取消切换：不提前创建 proj_c，停留在 A 且保留 2 房与 ChangedHall
	var sw_cancel: Dictionary = panel.create_project_from_inputs(proj_c, "pack_c", "工程 C")
	assert_eq(String(sw_cancel.get("awaiting", "")), "project_switch_confirm")
	assert_false(FileAccess.file_exists(proj_c), "用户确认前绝不得提前创建新工程文件")
	panel.project_switch_confirm_dialog.canceled.emit()
	assert_eq(panel.state.project_path, proj_a)
	assert_eq(panel.state.get_room_entries().size(), 2)
	assert_eq(String(panel.state.get_room_entries()[0]["display_name"]), "ChangedHall")

	# 2b) 保存并继续：保存 A 后创建 C，再重新打开 A 核验 2 房与 ChangedHall 全部持久化保留
	var sw_save: Dictionary = panel.create_project_from_inputs(proj_c, "pack_c", "工程 C")
	assert_eq(String(sw_save.get("awaiting", "")), "project_switch_confirm")
	panel.project_switch_confirm_dialog.confirmed.emit()
	assert_eq(panel.state.project_path, proj_c)
	assert_true(FileAccess.file_exists(proj_c))
	assert_true(bool(panel.open_project_file(proj_a)["ok"]))
	assert_eq(panel.state.get_room_entries().size(), 2, "保存并切换后重开 A 必须保留两个已登记房间")
	assert_eq(String(panel.state.get_room_entries()[0]["display_name"]), "ChangedHall")

	# 3. 放弃修改并继续（覆盖移除房间行为 + ResourceLoader 缓存恢复 + 不影响无关工程 B）
	var loaded_b := ResourceLoader.load(proj_b) as Resource
	loaded_b.set("display_name", "工程B内存独立修改")
	panel.rooms_tab.room_list.select(1)
	panel.rooms_tab.room_list.item_selected.emit(1)
	panel.rooms_tab.remove_room_btn.pressed.emit()
	assert_eq(panel.state.get_room_entries().size(), 1)
	var sw_disc: Dictionary = panel.open_project_file(proj_c)
	assert_eq(String(sw_disc.get("awaiting", "")), "project_switch_confirm")
	panel.project_switch_confirm_dialog.custom_action.emit(&"discard")
	assert_eq(panel.state.project_path, proj_c)
	assert_eq(String((ResourceLoader.load(proj_b) as Resource).get("display_name")), "工程B内存独立修改", "放弃 A 的修改绝不得重载或丢弃无关工程 B")
	assert_true(bool(panel.open_project_file(proj_a)["ok"]))
	assert_eq(panel.state.get_room_entries().size(), 2, "放弃修改后重开 A 必须精确恢复磁盘 2 房状态，不得幽灵残留删除态")

	# 4. 模拟保存失败：将 pack_a 路径暂时指为不可保存目录失败 -> 中止切换并保留原工程与内存修改
	panel.rooms_tab.room_list.select(0)
	panel.rooms_tab.room_list.item_selected.emit(0)
	panel.rooms_tab.room_name_edit.text = "UnsavedBeforeFail"
	assert_true(bool(panel.apply_room_form_changes()["ok"]))
	var bad_dir := tmp.path_join("nonexistent_parent_blocked")
	_write_text(bad_dir, "file_blocking_dir")
	var blocked_path := bad_dir.path_join("cannot_write.tres")
	panel.state.project_resource.resource_path = blocked_path
	panel.state.project_path = blocked_path
	panel.state._dirty_resource_paths.clear()
	panel.state._dirty_resource_paths[blocked_path] = true
	var sw_fail: Dictionary = panel.open_project_file(proj_c)
	assert_eq(String(sw_fail.get("awaiting", "")), "project_switch_confirm")
	panel.project_switch_confirm_dialog.confirmed.emit()
	assert_eq(panel.state.project_path, blocked_path, "保存失败时必须停留在原工程不得切换")
	assert_eq(String(panel.state.get_room_entries()[0]["display_name"]), "UnsavedBeforeFail", "保存失败时必须保留原内存修改")

	if cur_root[0] != null and is_instance_valid(cur_root[0]):
		(cur_root[0] as Node).free()
	panel.shutdown()
	panel.free()


func test_p3_p4_and_non_blocking_room_ext_resources_target_match_and_auto_quick_check() -> void:
	var tmp := _make_temp_dir("b3a_p3_p4_nb")
	var proj_path := tmp.path_join("pack_ext.tres")
	var hall_path := tmp.path_join("hall.tscn")
	var cave_path := tmp.path_join("cave.tscn")
	var wall_path := tmp.path_join("wall.tres")
	var tiles_path := tmp.path_join("tiles.tres")
	var unrelated_tres := tmp.path_join("unrelated_cfg.tres")
	var out_zip := tmp.path_join("ext_out.zip")

	# 准备共享独立 RectangleShape2D (64x16)、独立 TileSet (tile_size=16) 及无关资源
	var wall_shape := RectangleShape2D.new()
	wall_shape.size = Vector2(64.0, 16.0)
	assert_error_code(ResourceSaver.save(wall_shape, wall_path), OK)

	var ext_ts := TileSet.new()
	ext_ts.tile_size = Vector2i(16, 16)
	var img := Image.create(32, 16, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.3, 0.5, 0.4, 1.0))
	var atlas := TileSetAtlasSource.new()
	atlas.texture = ImageTexture.create_from_image(img)
	atlas.texture_region_size = Vector2i(16, 16)
	ext_ts.add_source(atlas, 0)
	atlas.create_tile(Vector2i(0, 0))
	assert_error_code(ResourceSaver.save(ext_ts, tiles_path), OK)

	var un_item := ItemResource.new()
	un_item.id = "other:keep"
	un_item.display_name = "无关资源旧名"
	assert_error_code(ResourceSaver.save(un_item, unrelated_tres), OK)
	var loaded_un := ResourceLoader.load(unrelated_tres) as Resource
	loaded_un.set("display_name", "无关资源内存中未存修改")

	var panel: _PanelScript = _PanelScript.new()
	var cur_root: Array = [null]
	panel.set_editor_bridge({
		"get_edited_scene_root": func() -> Node:
			return cur_root[0] as Node,
		"get_unsaved_scenes": func() -> PackedStringArray:
			return PackedStringArray(),
		"get_undo_redo": func() -> Variant:
			return null,
		"get_inspected_object": func() -> Object:
			return null,
		"open_scene": func(sp: String) -> void:
			if cur_root[0] != null and is_instance_valid(cur_root[0]):
				(cur_root[0] as Node).free()
			var p2 := ResourceLoader.load(sp, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
			var inst := p2.instantiate() if p2 != null else null
			if inst != null:
				inst.scene_file_path = sp
			cur_root[0] = inst
			panel.on_scene_changed(inst),
		"edit_node": func(_n: Node) -> void:
			pass,
		"select_node": func(_n: Node) -> void:
			pass,
		"inspect_object": func(_o: Object, _f: String = "") -> void:
			pass,
	})

	assert_true(bool(panel.create_project_from_inputs(proj_path, "pack_ext", "外部资源测试")["ok"]))
	assert_true(bool(panel.create_and_register_room("pack_ext:hall", "Hall", hall_path)["ok"]))
	assert_true(bool(panel.create_and_register_room("pack_ext:cave", "Cave", cave_path)["ok"]))

	# 在 Hall 挂载共享 wall.tres、独立 tiles.tres 与一个内嵌 RectangleShape2D；在 Cave 也共享 wall.tres
	var loaded_wall := ResourceLoader.load(wall_path) as RectangleShape2D
	var loaded_ts := ResourceLoader.load(tiles_path) as TileSet

	var hall_ps := ResourceLoader.load(hall_path, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	var hall_node := hall_ps.instantiate() as Node2D
	var sb_ext := StaticBody2D.new()
	sb_ext.name = "ExtWall"
	sb_ext.position = Vector2(100.0, 100.0)
	var cs_ext := CollisionShape2D.new()
	cs_ext.name = "CollisionShape2D"
	cs_ext.shape = loaded_wall
	sb_ext.add_child(cs_ext)
	hall_node.get_node("Solids").add_child(sb_ext)
	var sb_emb := StaticBody2D.new()
	sb_emb.name = "EmbWall"
	sb_emb.position = Vector2(200.0, 100.0)
	var cs_emb := CollisionShape2D.new()
	cs_emb.name = "CollisionShape2D"
	var emb_rect := RectangleShape2D.new()
	emb_rect.size = Vector2(24.0, 24.0)
	cs_emb.shape = emb_rect
	sb_emb.add_child(cs_emb)
	hall_node.get_node("Solids").add_child(sb_emb)
	var tl_ext := TileMapLayer.new()
	tl_ext.name = "ExtGround"
	tl_ext.collision_enabled = false
	tl_ext.tile_set = loaded_ts
	tl_ext.set_cell(Vector2i(1, 1), 0, Vector2i(0, 0))
	hall_node.get_node("TileLayers").add_child(tl_ext)
	for n in [sb_ext, cs_ext, sb_emb, cs_emb, tl_ext]:
		n.owner = hall_node
	var hall_packed := PackedScene.new()
	hall_packed.pack(hall_node)
	hall_node.free()
	assert_error_code(ResourceSaver.save(hall_packed, hall_path), OK)

	var cave_ps := ResourceLoader.load(cave_path, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	var cave_node := cave_ps.instantiate() as Node2D
	var sb_sh := StaticBody2D.new()
	sb_sh.name = "SharedWall"
	var cs_sh := CollisionShape2D.new()
	cs_sh.name = "CollisionShape2D"
	cs_sh.shape = loaded_wall
	sb_sh.add_child(cs_sh)
	cave_node.get_node("Solids").add_child(sb_sh)
	sb_sh.owner = cave_node
	cs_sh.owner = cave_node
	var cave_packed := PackedScene.new()
	cave_packed.pack(cave_node)
	cave_node.free()
	assert_error_code(ResourceSaver.save(cave_packed, cave_path), OK)

	# 修改内存中的 wall.tres (64 -> 111) 与 tiles.tres (tile_size 16 -> 32)，不手存、不触发 get_unsaved_scenes！
	loaded_wall.size = Vector2(111.0, 16.0)
	loaded_ts.tile_size = Vector2i(32, 32)
	var plan: Dictionary = panel.state.build_save_confirmation_plan(PackedStringArray(), cur_root[0] as Node)
	var all_ext: Array[String] = plan["all_external_order"]
	assert_true(all_ext.has(wall_path), "保存计划必须自动发现已登记房间引用的独立 wall.tres")
	assert_true(all_ext.has(tiles_path), "保存计划必须自动发现已登记房间引用的独立 tiles.tres")
	assert_eq(all_ext.count(wall_path), 1, "跨两房间共享的 wall.tres 仅可纳入清单一次，绝不重复写入")
	assert_false(all_ext.has(unrelated_tres), "无关外部资源绝不得被纳入保存清单")
	for ep in all_ext:
		assert_false(ep.contains("::") or ep.ends_with(".tscn"), "内嵌子资源与场景路径绝不得进入外部 .tres 列表：" + ep)

	# 走面板导出并确认保存 -> 磁盘 wall.tres / tiles.tres 与导出 ZIP JSON 必须全部反映 111 与 32，且无关资源未落盘
	panel.export_format_option.select(1)
	panel.export_output_edit.text = out_zip
	assert_eq(String(panel.request_export().get("awaiting", "")), "save_confirm")
	panel.save_confirm_dialog.confirmed.emit()
	panel.no_snapshot_confirm_dialog.confirmed.emit()
	assert_true(_poll_panel_until_idle(panel, 10000))
	assert_true(panel.state.last_result_ok, "外部场景资源导出应成功：" + panel.status_label.text)
	assert_true(FileAccess.get_file_as_string(wall_path).contains("111"), "磁盘 wall.tres 必须已更新宽度 111")
	assert_true(FileAccess.get_file_as_string(tiles_path).contains("32, 32"), "磁盘 tiles.tres 必须已更新 tile_size=32")
	assert_true(FileAccess.get_file_as_string(unrelated_tres).contains("无关资源旧名"), "无关外部资源绝不得被擅自落盘")

	var zr := ZIPReader.new()
	assert_error_code(zr.open(out_zip), OK)
	var hall_json := zr.read_file("data/rooms/pack_ext__hall.json").get_string_from_utf8()
	zr.close()
	assert_true(hall_json.contains("111"), "导出房间 JSON 必须反映独立 wall.tres 修改后的宽度 111")
	assert_true(hall_json.contains("\"tile_size\":32") or hall_json.contains("\"tile_size\": 32"), "导出房间 JSON 必须反映独立 tiles.tres 修改后的 tile_size=32")

	# 问题四：多房间选中对象与活动场景一致性（方案 B）
	var manifest := PackCapabilityManifest.new()
	manifest.add_portal_anchor("village_north_gate", "base:village", Vector2(320.0, 88.0), Vector2(48.0, 24.0), "default", "北门")
	var snap_p := tmp.path_join("snap_p4.json")
	_write_text(snap_p, JSON.stringify(manifest.export_creator_snapshot("0.1.0", {})))
	assert_true(bool(panel.load_snapshot_file(snap_p)["ok"]))

	# 当前活动场景为 Cave，单击列表选中 Hall 并配置锚点 -> 按钮必须禁用且提示，直接调用必须拒绝且不污染 Cave！
	panel.rooms_tab.open_room_btn.pressed.emit()
	panel.rooms_tab.room_list.select(1)
	panel.rooms_tab.room_list.item_selected.emit(1)
	panel.rooms_tab.open_room_btn.pressed.emit() # 打开 Cave 为活动场景
	assert_eq((cur_root[0] as Node).scene_file_path, cave_path)

	panel.rooms_tab.room_list.select(0)
	panel.rooms_tab.room_list.item_selected.emit(0) # 列表选中 Hall，但活动场景仍是 Cave！
	var anchor_idx := -1
	for i in range(panel.rooms_tab.room_anchor_option.item_count):
		if String(panel.rooms_tab.room_anchor_option.get_item_metadata(i)) == "village_north_gate":
			anchor_idx = i
			break
	assert_true(anchor_idx >= 0)
	panel.rooms_tab.room_anchor_option.select(anchor_idx)
	panel.rooms_tab.room_anchor_option.item_selected.emit(anchor_idx)
	assert_true(bool(panel.apply_room_form_changes()["ok"]))

	assert_true(panel.rooms_tab.add_return_portal_btn.disabled, "活动场景(Cave)与选中房间(Hall)不一致时必须禁用添加返回出口按钮")
	assert_true(panel.rooms_tab.room_target_hint_label.visible, "不一致时必须展示明确引导提示")
	var blocked_ret: Dictionary = panel.add_return_portal_for_selected_room()
	assert_false(bool(blocked_ret["ok"]))
	assert_eq(String(blocked_ret.get("code", "")), "ACTIVE_SCENE_MISMATCH")
	assert_true((cur_root[0] as Node).get_node_or_null("Portals/ReturnToHostPortal") == null, "绝不得向错误的 Cave 场景插入返回出口")

	# 打开 Hall 为活动场景后，按钮恢复可用且准确插入到 Hall！
	panel.rooms_tab.open_room_btn.pressed.emit()
	assert_eq((cur_root[0] as Node).scene_file_path, hall_path)
	assert_false(panel.rooms_tab.add_return_portal_btn.disabled, "打开目标房间 Hall 后添加返回出口按钮必须恢复可用")
	assert_false(panel.rooms_tab.room_target_hint_label.visible)
	var ok_ret: Dictionary = panel.add_return_portal_for_selected_room()
	assert_true(bool(ok_ret["ok"]))
	assert_true((cur_root[0] as Node).get_node_or_null("Portals/ReturnToHostPortal") != null)

	# 非阻塞改善：切至未登记的普通 Control 菜单场景 -> 跳过自动轻扫零误报，但手动点击「立即轻扫」仍可检查
	if cur_root[0] != null and is_instance_valid(cur_root[0]):
		(cur_root[0] as Node).free()
	var ui_ctrl := Control.new()
	ui_ctrl.name = "TitleMenu"
	ui_ctrl.scene_file_path = tmp.path_join("title_menu.tscn")
	cur_root[0] = ui_ctrl
	panel.on_scene_changed(ui_ctrl)
	assert_eq(panel._quick_diagnostics.size(), 0, "普通未登记 Control 场景绝不得自动报玩家房间格式错误")
	assert_true(panel.rooms_tab.quick_summary_label.text.contains("未登记为玩家房间"))
	panel.on_selection_changed()
	assert_false(panel._quick_check_pending, "无关场景切换选区不得调度自动轻扫")

	# 手动点击「立即轻扫」仍允许对当前未登记场景做检查（创作者先建后登记流程不变）
	var manual_res: Array[Dictionary] = panel.run_live_quick_check(true, true)
	assert_true(manual_res.size() >= 1 and String(manual_res[0].get("code", "")) == "INVALID_ROOM_ROOT")

	if cur_root[0] != null and is_instance_valid(cur_root[0]):
		(cur_root[0] as Node).free()
	panel.shutdown()
	panel.free()


func test_p1_plugin_disable_preservation_failure_recovery_and_manual_quick_check_feedback() -> void:
	var tmp := _make_temp_dir("b3a_p1_disable_nb")
	var rec_dir := tmp.path_join("recovery_store")
	var proj_a := tmp.path_join("pack_a.tres")
	var proj_b := tmp.path_join("pack_b.tres")
	var hall_path := tmp.path_join("hall.tscn")
	var cave_path := tmp.path_join("cave.tscn")
	var unreg_room_path := tmp.path_join("unreg_valid_room.tscn")
	var shared_wall_path := tmp.path_join("shared_wall.tres")
	var not_a_project_path := tmp.path_join("regular_item.tres")

	var shared_wall := RectangleShape2D.new()
	shared_wall.size = Vector2(48.0, 16.0)
	assert_error_code(ResourceSaver.save(shared_wall, shared_wall_path), OK)

	var plain_item := ItemResource.new()
	plain_item.id = "other:plain"
	plain_item.display_name = "普通物品"
	assert_error_code(ResourceSaver.save(plain_item, not_a_project_path), OK)

	var other_proj := PackProjectResource.new()
	other_proj.pack_id = "pack_b"
	other_proj.display_name = "无关工程B磁盘原名"
	assert_error_code(ResourceSaver.save(other_proj, proj_b), OK)

	assert_true(bool(_PresetsScript.create_standard_room_scene(unreg_room_path, "UnregRoom")["ok"]))

	var cur_root: Array = [null]
	var make_panel := func() -> _PanelScript:
		var p: _PanelScript = _PanelScript.new()
		p.state.recovery_dir_override = rec_dir
		p.set_editor_bridge({
			"get_edited_scene_root": func() -> Node:
				return cur_root[0] as Node,
			"get_unsaved_scenes": func() -> PackedStringArray:
				return PackedStringArray(),
			"get_undo_redo": func() -> Variant:
				return null,
			"get_inspected_object": func() -> Object:
				return null,
			"open_scene": func(sp: String) -> void:
				if cur_root[0] != null and is_instance_valid(cur_root[0]):
					(cur_root[0] as Node).free()
				var ps := ResourceLoader.load(sp, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
				var inst := ps.instantiate() if ps != null else null
				if inst != null:
					inst.scene_file_path = sp
				cur_root[0] = inst
				p.on_scene_changed(inst),
			"edit_node": func(_n: Node) -> void:
				pass,
			"select_node": func(_n: Node) -> void:
				pass,
			"inspect_object": func(_o: Object, _f: String = "") -> void:
				pass,
		})
		return p

	# 1. 基线：新建工程 A、登记 Hall 并保存；验证无修改时禁用插件 0 写入
	var panel: _PanelScript = make_panel.call()
	assert_true(bool(panel.create_project_from_inputs(proj_a, "pack_a", "工程 A")["ok"]))
	assert_true(bool(panel.create_and_register_room("pack_a:hall", "Hall", hall_path)["ok"]))
	assert_true(bool(panel.save_external_data_from_editor()["ok"]))
	var clean_disk_before := FileAccess.get_file_as_string(proj_a)
	var clean_disable: Dictionary = panel.prepare_for_plugin_disable()
	assert_true(bool(clean_disable["ok"]))
	assert_false(bool(clean_disable["saved_project"]), "未修改时禁用插件不得执行不必要写入")
	assert_false(bool(clean_disable["backup_written"]))
	assert_eq(String(clean_disable["warning_message"]), "")
	assert_eq(FileAccess.get_file_as_string(proj_a), clean_disk_before)

	# 2. 误选普通 ItemResource .tres 时在弹窗前拒绝，绝不破坏当前脏修改
	panel.rooms_tab.room_list.select(0)
	panel.rooms_tab.room_list.item_selected.emit(0)
	panel.rooms_tab.room_name_edit.text = "ChangedHall"
	assert_true(bool(panel.apply_room_form_changes()["ok"]))
	var bad_open: Dictionary = panel.open_project_file(not_a_project_path)
	assert_false(bool(bad_open["ok"]), "选择非 PackProjectResource 的 .tres 必须直接拒绝且不弹切换确认框")
	assert_eq(panel.state.project_path, proj_a)
	assert_eq(String(panel.state.get_room_entries()[0]["display_name"]), "ChangedHall")

	# 同时在内存中修改无关工程 B 与共享外部资源 shared_wall.tres -> 禁用插件时只保存当前 pack_a.tres，绝不覆写 B 与共享资源！
	var mem_b := ResourceLoader.load(proj_b) as Resource
	mem_b.set("display_name", "无关工程B内存未存改动")
	var mem_wall := ResourceLoader.load(shared_wall_path) as RectangleShape2D
	mem_wall.size = Vector2(99.0, 16.0)
	panel.state._dirty_resource_paths[shared_wall_path] = true

	# 再新增房间 Cave，覆盖「修改配置 + 登记新房」两类变更
	assert_true(bool(panel.create_and_register_room("pack_a:cave", "Cave", cave_path)["ok"]))
	var dis_ok: Dictionary = panel.prepare_for_plugin_disable()
	assert_true(bool(dis_ok["ok"]))
	assert_true(bool(dis_ok["saved_project"]), "禁用插件前必须同步保存当前包工程的已应用修改")
	assert_false(bool(dis_ok["backup_written"]))
	assert_true((dis_ok["skipped_other_dirty"] as Array).has(shared_wall_path), "共享外部资源不应被插件禁用擅自覆盖")
	assert_true(FileAccess.get_file_as_string(proj_b).contains("无关工程B磁盘原名"), "无关工程 B 磁盘不得被擅自写入")
	assert_true(FileAccess.get_file_as_string(shared_wall_path).contains("48"), "共享外部资源磁盘不得被插件禁用擅自覆写")
	panel.shutdown()
	panel.free()

	# 脱离原面板后以 CACHE_MODE_IGNORE 从磁盘验证 ChangedHall 与 Cave 已持久保存，且移除房间后再禁用同样保留
	var disk_a := ResourceLoader.load(proj_a, "", ResourceLoader.CACHE_MODE_IGNORE) as PackProjectResource
	assert_eq(disk_a.room_entries.size(), 2)
	assert_eq(String(disk_a.room_entries[0]["display_name"]), "ChangedHall")
	assert_eq(String(disk_a.room_entries[1]["display_name"]), "Cave")

	var panel2: _PanelScript = make_panel.call()
	assert_true(bool(panel2.open_project_file(proj_a)["ok"]))
	assert_false(panel2.has_pending_recovery())
	panel2.rooms_tab.room_list.select(1)
	panel2.rooms_tab.room_list.item_selected.emit(1)
	panel2.rooms_tab.remove_room_btn.pressed.emit()
	assert_eq(panel2.state.get_room_entries().size(), 1)
	assert_true(bool(panel2.prepare_for_plugin_disable()["saved_project"]))
	panel2.shutdown()
	panel2.free()

	var disk_a_after_rm := ResourceLoader.load(proj_a, "", ResourceLoader.CACHE_MODE_IGNORE) as PackProjectResource
	assert_eq(disk_a_after_rm.room_entries.size(), 1, "移除房间后禁用插件必须准确持久化移除结果")

	# 3. 保存失败实际恢复途径：模拟保存失败写入隔离恢复副本 -> 卸载旧面板 -> 重开工程检测并恢复修改（及放弃分支）
	var panel3: _PanelScript = make_panel.call()
	assert_true(bool(panel3.open_project_file(proj_a)["ok"]))
	panel3.rooms_tab.room_list.select(0)
	panel3.rooms_tab.room_list.item_selected.emit(0)
	panel3.rooms_tab.room_name_edit.text = "RecoveredHall"
	assert_true(bool(panel3.apply_room_form_changes()["ok"]))
	# 模拟保存时目标路径父目录不可写（使用阻塞文件作为父路径制造确定失败，不触发引擎 C++ 报错）
	var blocker := tmp.path_join("ro_blocker")
	_write_text(blocker, "block")
	var blocked_proj_path := blocker.path_join("blocked_pack.tres")
	panel3.state.project_path = blocked_proj_path
	panel3.state._dirty_resource_paths.clear()
	panel3.state._dirty_resource_paths[blocked_proj_path] = true
	var dis_fail: Dictionary = panel3.prepare_for_plugin_disable()
	assert_false(bool(dis_fail["ok"]))
	assert_false(bool(dis_fail["saved_project"]))
	assert_true(bool(dis_fail["backup_written"]), "保存失败时必须写出实际可恢复副本")
	var bak_path := String(dis_fail["backup_path"])
	assert_true(FileAccess.file_exists(bak_path))
	assert_eq(DirAccess.get_files_at(rec_dir), PackedStringArray([bak_path.get_file()]), "只需一份独立工程文件即可发现并恢复修改")
	assert_false(String(dis_fail["warning_message"]).contains("内存缓存已保留"), "提示文案绝不得虚报内存缓存已保留")
	panel3.shutdown()
	panel3.free()

	# 解除阻塞并还原磁盘旧文件（Hall），重开工程 -> 自动检测待恢复副本 -> 确认恢复并落盘 RecoveredHall！
	DirAccess.remove_absolute(blocker)
	DirAccess.make_dir_recursive_absolute(blocker)
	var old_disk_copy := PackProjectResource.new()
	old_disk_copy.pack_id = "pack_a"
	old_disk_copy.add_room_entry("pack_a:hall", hall_path, "Hall")
	assert_error_code(ResourceSaver.save(old_disk_copy, blocked_proj_path), OK)

	var panel4: _PanelScript = make_panel.call()
	assert_true(bool(panel4.open_project_file(blocked_proj_path)["ok"]))
	assert_true(panel4.has_pending_recovery(), "重开保存失败过的工程必须检测到待恢复副本")
	assert_eq(String(panel4.state.get_room_entries()[0]["display_name"]), "Hall", "用户确认前应先展示磁盘原值")
	# 「稍后处理」后完整检查仍会保存工程，不能以此推断用户已恢复副本。
	panel4.recovery_confirm_dialog.canceled.emit()
	var plan := panel4.state.build_save_confirmation_plan(PackedStringArray())
	var saved := panel4.state.save_external_resources(plan["all_external_order"], plan["external_resources"])
	assert_true(bool(saved["ok"]))
	assert_true(FileAccess.file_exists(bak_path), "检查前保存磁盘版本不得清理暂缓恢复的修改")
	assert_true(bool(panel4.open_project_file(blocked_proj_path)["ok"]))
	assert_true(panel4.has_pending_recovery())

	# 首次确认恢复后仍不能写入，修复路径后随原生全存重试。
	var moved := blocker + "_moved"
	assert_error_code(DirAccess.rename_absolute(blocker, moved), OK)
	var rec_res: Dictionary = panel4.apply_pending_recovery()
	assert_true(bool(rec_res["ok"]) and not bool(rec_res["saved"]))
	assert_true(panel4.has_pending_recovery() and FileAccess.file_exists(bak_path))
	assert_eq(String(panel4.state.get_room_entries()[0]["display_name"]), "RecoveredHall")
	assert_error_code(DirAccess.rename_absolute(moved, blocker), OK)
	assert_true(bool(panel4.save_external_data_from_editor()["ok"]))
	assert_false(panel4.has_pending_recovery())
	assert_false(FileAccess.file_exists(bak_path), "恢复并落盘成功后应清理恢复副本")
	assert_eq(String(panel4.state.get_room_entries()[0]["display_name"]), "RecoveredHall")
	var disk_recovered := ResourceLoader.load(blocked_proj_path, "", ResourceLoader.CACHE_MODE_IGNORE) as PackProjectResource
	assert_eq(String(disk_recovered.room_entries[0]["display_name"]), "RecoveredHall", "恢复后的修改必须真实落盘")

	# 验证「放弃恢复副本」分支
	panel4.rooms_tab.room_name_edit.text = "DiscardMe"
	assert_true(bool(panel4.apply_room_form_changes()["ok"]))
	var manual_bak: Dictionary = panel4.state.write_disable_recovery_backup()
	assert_true(bool(manual_bak["ok"]))
	panel4.state.discard_dirty_external_resources()
	assert_true(bool(panel4.open_project_file(blocked_proj_path)["ok"]))
	assert_true(panel4.has_pending_recovery())
	panel4.discard_pending_recovery()
	assert_false(panel4.has_pending_recovery())
	assert_false(FileAccess.file_exists(String(manual_bak["backup_path"])))
	assert_eq(String(panel4.state.get_room_entries()[0]["display_name"]), "RecoveredHall")

	# R1 Blocking #1 回归：_pack_storage_properties_match 拦截尾部 content_bundle / dependencies / version 截断丢失
	var bundle_path := tmp.path_join("tail_bundle.tres")
	var tail_bundle := ContentBundleResource.new()
	assert_error_code(ResourceSaver.save(tail_bundle, bundle_path), OK)
	var loaded_tail_bundle := ResourceLoader.load(bundle_path) as ContentBundleResource
	var full_p := PackProjectResource.new()
	full_p.pack_id = "pack_tail"
	full_p.version = "1.2.3"
	full_p.dependencies = [{"id": "dep_a", "min_version": "1.0.0"}]
	full_p.declared_overrides = PackedStringArray(["items/base:herb"])
	full_p.content_bundle = loaded_tail_bundle
	var trunc_p := PackProjectResource.new()
	trunc_p.pack_id = "pack_tail"
	trunc_p.version = "1.2.3"
	trunc_p.dependencies = [{"id": "dep_a", "min_version": "1.0.0"}]
	trunc_p.declared_overrides = PackedStringArray(["items/base:herb"])
	trunc_p.content_bundle = null
	assert_false(_StateScript._pack_storage_properties_match(full_p, trunc_p), "缺少尾部 content_bundle 必须被全字段比对拦截")
	trunc_p.content_bundle = loaded_tail_bundle
	assert_true(_StateScript._pack_storage_properties_match(full_p, trunc_p), "全部存储字段一致时应通过比对")
	trunc_p.version = "1.0.0"
	assert_false(_StateScript._pack_storage_properties_match(full_p, trunc_p), "version 不一致必须被全字段比对拦截")
	# 确认经 on_resource_saved() 保存已应用恢复的工程时同步清理 panel.has_pending_recovery()
	panel4.state.project_resource.set("version", "1.3.0")
	panel4.state.mark_resource_dirty(panel4.state.project_resource)
	var bak_res2: Dictionary = panel4.state.write_disable_recovery_backup()
	assert_true(bool(bak_res2["ok"]))
	panel4.state.discard_dirty_external_resources()
	assert_true(bool(panel4.open_project_file(blocked_proj_path)["ok"]))
	assert_true(panel4.has_pending_recovery())
	assert_error_code(DirAccess.rename_absolute(blocker, moved), OK)
	var rec_retry: Dictionary = panel4.apply_pending_recovery()
	assert_true(bool(rec_retry["ok"]) and not bool(rec_retry["saved"]))
	assert_true(panel4.has_pending_recovery())
	assert_error_code(DirAccess.rename_absolute(moved, blocker), OK)
	assert_error_code(ResourceSaver.save(panel4.state.project_resource, blocked_proj_path), OK)
	panel4.on_resource_saved(panel4.state.project_resource)
	assert_false(panel4.has_pending_recovery(), "经检查器 Ctrl+S 触发 on_resource_saved 后必须同步清理 has_pending_recovery()")

	# 4. 非阻塞 UX：未登记合法房间先跳过自动轻扫 -> 手动点击「立即轻扫」0 错误时明确反馈通过，不破坏完整检查结果与过期提示
	panel4.state.record_job_result("validate", true, "", [], panel4.state.content_revision)
	var unreg_ps := ResourceLoader.load(unreg_room_path, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	var unreg_inst := unreg_ps.instantiate() as Node2D
	unreg_inst.scene_file_path = unreg_room_path
	if cur_root[0] != null and is_instance_valid(cur_root[0]):
		(cur_root[0] as Node).free()
	cur_root[0] = unreg_inst
	panel4.on_scene_changed(unreg_inst)
	assert_true(panel4.rooms_tab.quick_summary_label.text.contains("已跳过自动轻扫"), "打开未登记房间时应先跳过自动轻扫")

	var manual_ok: Array[Dictionary] = panel4.run_live_quick_check(true, true)
	assert_eq(manual_ok.size(), 0, "合法未登记房间手动轻扫应为 0 错误 0 提示")
	assert_true(panel4.rooms_tab.quick_summary_label.text.contains("手动轻扫通过：0 项错误，0 项运行期提示"), "手动轻扫通过后必须显示明确通过反馈而非已跳过：" + panel4.rooms_tab.quick_summary_label.text)
	assert_true(panel4.rooms_tab.quick_summary_label.text.contains("尚未登记为玩家房间"))
	assert_eq(panel4.state.last_result_kind, "validate", "手动轻扫不得破坏已有完整检查历史")
	assert_false(panel4.state.results_stale)

	# 切换回另一未登记场景应重新回到「已跳过自动轻扫」
	var ui_other := Control.new()
	ui_other.scene_file_path = tmp.path_join("other_ui.tscn")
	(cur_root[0] as Node).free()
	cur_root[0] = ui_other
	panel4.on_scene_changed(ui_other)
	assert_true(panel4.rooms_tab.quick_summary_label.text.contains("已跳过自动轻扫"))

	# 切换到已登记房间应恢复正常自动轻扫摘要
	var hall_inst := (ResourceLoader.load(hall_path, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene).instantiate() as Node2D
	hall_inst.scene_file_path = hall_path
	(cur_root[0] as Node).free()
	cur_root[0] = hall_inst
	panel4.on_scene_changed(hall_inst)
	assert_true(panel4.rooms_tab.quick_summary_label.text.contains("当前场景即时轻扫：0 项错误"))

	if cur_root[0] != null and is_instance_valid(cur_root[0]):
		(cur_root[0] as Node).free()
	panel4.shutdown()
	panel4.free()


static func _poll_panel_until_idle(panel: _PanelScript, timeout_ms: int) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		panel._process(0.05)
		if not panel.runner.is_busy():
			return true
		OS.delay_msec(20)
	return false


static func _is_os_pid_alive(pid: int) -> bool:
	if pid <= 0:
		return false
	if OS.get_name() == "Linux":
		return DirAccess.dir_exists_absolute("/proc/%d" % pid)
	return false


static func _poll_until_done(runner: _RunnerScript, timeout_ms: int) -> Dictionary:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		var res: Dictionary = runner.poll()
		if bool(res.get("done", false)):
			return res
		OS.delay_msec(20)
	return {"done": false, "ok": false, "message": "timeout"}


func _make_temp_dir(prefix: String) -> String:
	_seq += 1
	var p := OS.get_temp_dir().path_join("%s_%d_%d" % [prefix, OS.get_process_id(), _seq])
	DirAccess.make_dir_recursive_absolute(p)
	_temp_dirs.append(p)
	return p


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
