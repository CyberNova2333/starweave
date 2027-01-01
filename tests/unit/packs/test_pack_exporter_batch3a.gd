# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## Step 5D 批 3A 阶段一回归测试：
## 覆盖 PackExporter.validate_project()、get_export_cli_script_path()、多房间/嵌套资源诊断定位键、
## export_cli.gd --validate-only（无 --output 不落盘、与正式导出同源）、
## 以及 check_output_target_safety / make_staging_output_path / commit_staged_output 安全替换与旧产物保护。

var _temp_dirs: Array[String] = []
var _seq: int = 0


func after_each() -> void:
	for d in _temp_dirs:
		_remove_tree(d)
	_temp_dirs.clear()


func test_validate_project_and_cli_validate_only_parity_with_locators() -> void:
	var tmp := _make_temp_dir("b3a_s1_val")
	# 1. 创建三张房间场景（room_a 出口指向 room_c 不存在的出生点，room_b 在根节点下放裸 Marker2D，room_c 合法）与独立外部任务资源（含未授权动作）
	var room_a_path := tmp.path_join("room_a.tscn")
	var room_b_path := tmp.path_join("room_b.tscn")
	var room_c_path := tmp.path_join("room_c.tscn")
	_save_room_scene(room_a_path, false, "pack_val:room_c", "missing_spawn")
	_save_room_scene(room_b_path, true, "", "")
	_save_room_scene(room_c_path, false, "", "")

	var bad_act := ActionCallResource.new()
	bad_act.kind = ActionCallResource.Kind.CUSTOM
	bad_act.custom_action_name = "forbidden_action"
	bad_act.custom_params = {"x": 1}

	var rule := QuestRuleResource.new()
	rule.rule_id = "r1"
	rule.from_stage = "start"
	rule.event_id = "pack_val:go"
	rule.to_stage = "done"
	rule.actions = [bad_act]

	var quest := QuestResource.new()
	quest.id = "pack_val:main_q"
	quest.initial_stage = "start"
	quest.stages = PackedStringArray(["start", "done"])
	quest.rules = [rule]
	var quest_path := tmp.path_join("main_q.tres")
	assert_error_code(ResourceSaver.save(quest, quest_path), OK)

	var bundle := ContentBundleResource.new()
	bundle.quests = [ResourceLoader.load(quest_path, "", ResourceLoader.CACHE_MODE_IGNORE)]
	var bundle_path := tmp.path_join("bundle.tres")
	assert_error_code(ResourceSaver.save(bundle, bundle_path), OK)

	var proj := PackProjectResource.new()
	proj.pack_id = "pack_val"
	proj.kind = "datapack"
	proj.version = "1.0.0"
	proj.add_room_entry("pack_val:room_a", room_a_path, "大厅")
	proj.add_room_entry("pack_val:room_b", room_b_path, "密室")
	proj.add_room_entry("pack_val:room_c", room_c_path, "庭院")
	proj.content_bundle = ResourceLoader.load(bundle_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	var proj_path := tmp.path_join("pack_val.tres")
	assert_error_code(ResourceSaver.save(proj, proj_path), OK)

	var loaded_proj := ResourceLoader.load(proj_path, "", ResourceLoader.CACHE_MODE_IGNORE) as PackProjectResource
	assert_true(loaded_proj != null)

	var snap := PackCapabilityManifest.new()
	var snap_path := tmp.path_join("snapshot.json")
	_write_text(snap_path, JSON.stringify(snap.export_creator_snapshot("0.1.0")))

	# 2. 直接调用 PackExporter.validate_project() 与 export_pack_to_zip() 核对内容诊断完全同源且带定位键
	var val_res := PackExporter.validate_project(loaded_proj, snap)
	assert_false(bool(val_res["ok"]))
	var val_diags: Array = val_res["diagnostics"]

	var zip_attempt := tmp.path_join("never_written.zip")
	var exp_res := PackExporter.export_pack_to_zip(loaded_proj, zip_attempt, snap)
	assert_false(bool(exp_res["ok"]))
	assert_false(FileAccess.file_exists(zip_attempt), "内容校验失败时不得写出 ZIP 文件")
	assert_eq(val_diags, exp_res["diagnostics"], "validate_project 与正式导出内容校验诊断必须 100% 一致")

	# 核验定位信息：room_b 节点错带 scene_path & room_id；room_a 同包出口出生点错带 scene_path & room_id；任务动作错带独立 quest resource_path & entry_id
	var found_room_b_loc := false
	var found_portal_loc := false
	var found_quest_loc := false
	for d_raw in val_diags:
		var d := d_raw as Dictionary
		var code := String(d.get("code", ""))
		if code == "UNSUPPORTED_NODE_LOCATION":
			assert_eq(String(d.get("room_id", "")), "pack_val:room_b")
			assert_eq(String(d.get("scene_path", "")), room_b_path)
			assert_eq(String(d.get("node_path", "")), "LooseMarker")
			found_room_b_loc = true
		elif code == "INVALID_PORTAL_TARGET_ENTRY":
			assert_eq(String(d.get("room_id", "")), "pack_val:room_a")
			assert_eq(String(d.get("scene_path", "")), room_a_path)
			assert_eq(String(d.get("node_path", "")), "ToRoomB")
			found_portal_loc = true
		elif code == "UNAUTHORIZED_ACTION":
			assert_eq(String(d.get("resource_path", "")), quest_path)
			assert_eq(String(d.get("entry_id", "")), "pack_val:main_q")
			found_quest_loc = true
	assert_true(found_room_b_loc, "应捕获 room_b 裸 Marker2D 错误并附带精确 scene_path/room_id")
	assert_true(found_portal_loc, "应捕获 room_a 同包跨房出生点错误并附带源房间 scene_path/room_id")
	assert_true(found_quest_loc, "应捕获任务未授权动作错误并附带独立任务 resource_path/entry_id")

	# 3. 核验 get_export_cli_script_path() 与 export_cli.gd --validate-only（无需 --output，不生成产物，支持 --report）
	var cli_path := PackExporter.get_export_cli_script_path()
	assert_true(cli_path.begins_with("res://addons/starweave/packs/"))
	var rep_path := tmp.path_join("val_report.json")
	var cli_run := _run_export_cli([
		"--project=" + proj_path,
		"--validate-only",
		"--snapshot=" + snap_path,
		"--report=" + rep_path,
	])
	assert_eq(int(cli_run["exit_code"]), 2, "有错误时 --validate-only 应返回退出码 2")
	assert_true(FileAccess.file_exists(rep_path), "--validate-only 应按需生成诊断报告文件")
	var rep_dict: Variant = JSON.parse_string(FileAccess.get_file_as_string(rep_path))
	assert_true(rep_dict is Dictionary)
	assert_false(bool((rep_dict as Dictionary).get("ok", true)))
	assert_true(bool((rep_dict as Dictionary).get("validate_only", false)))
	assert_eq(String((rep_dict as Dictionary).get("output_path", "x")), "")
	assert_eq(((rep_dict as Dictionary).get("diagnostics", []) as Array).size(), val_diags.size())

	# 4. 构造合法工程核验 --validate-only 返回 0 且不创建任何内容包目录或 ZIP
	var ok_room_path := tmp.path_join("ok_room.tscn")
	_save_room_scene(ok_room_path, false, "", "")
	var ok_proj := PackProjectResource.new()
	ok_proj.pack_id = "pack_ok"
	ok_proj.kind = "datapack"
	ok_proj.version = "1.0.0"
	ok_proj.add_room_entry("pack_ok:hall", ok_room_path, "合法大厅")
	var ok_proj_path := tmp.path_join("pack_ok.tres")
	assert_error_code(ResourceSaver.save(ok_proj, ok_proj_path), OK)

	var ok_rep := tmp.path_join("ok_report.json")
	var ok_run := _run_export_cli([
		"--project=" + ok_proj_path,
		"--validate-only",
		"--report=" + ok_rep,
	])
	assert_eq(int(ok_run["exit_code"]), 0, "合法工程 --validate-only 应返回 0：%s" % String(ok_run["output"]))
	var ok_rep_dict: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(ok_rep))
	assert_true(bool(ok_rep_dict.get("ok", false)))
	assert_true((ok_rep_dict.get("files", []) as Array).has("pack.json"))
	assert_false(FileAccess.file_exists(tmp.path_join("pack.json")), "--validate-only 不得写出任何包文件")


func test_staged_output_safety_atomic_replace_and_old_pack_protection() -> void:
	var tmp := _make_temp_dir("b3a_s1_stage")
	var room_path := tmp.path_join("room.tscn")
	_save_room_scene(room_path, false, "", "")

	var proj_v1 := PackProjectResource.new()
	proj_v1.pack_id = "pack_safe"
	proj_v1.kind = "datapack"
	proj_v1.version = "1.0.0"
	proj_v1.add_room_entry("pack_safe:hall", room_path, "一版大厅")

	var proj_v2 := PackProjectResource.new()
	proj_v2.pack_id = "pack_safe"
	proj_v2.kind = "datapack"
	proj_v2.version = "2.0.0"
	proj_v2.add_room_entry("pack_safe:hall", room_path, "二版大厅")

	# 1. 非内容包非空目录保护 + 符号链接/普通文件覆盖保护
	var non_pack_dir := tmp.path_join("user_docs")
	DirAccess.make_dir_recursive_absolute(non_pack_dir)
	_write_text(non_pack_dir.path_join("important.txt"), "keep me")
	var chk_non_pack := PackExporter.check_output_target_safety(non_pack_dir, false)
	assert_false(bool(chk_non_pack["ok"]))
	assert_eq(String(chk_non_pack["code"]), "OUTPUT_DIR_NOT_EMPTY")

	var plain_file := tmp.path_join("regular_file")
	_write_text(plain_file, "hello")
	var chk_file_as_dir := PackExporter.check_output_target_safety(plain_file, false)
	assert_false(bool(chk_file_as_dir["ok"]))
	assert_eq(String(chk_file_as_dir["code"]), "INVALID_OUTPUT_PATH")

	var chk_bad_zip := PackExporter.check_output_target_safety(tmp.path_join("not_zip.txt"), true)
	assert_false(bool(chk_bad_zip["ok"]))
	assert_eq(String(chk_bad_zip["code"]), "INVALID_OUTPUT_PATH")

	# 2. 目录包：导出 v1 -> 先用 stage 模拟新导出成功替换至 v2 -> 再模拟损坏 stage 提交失败仍保留 v2
	var out_dir := tmp.path_join("pack_safe_dir")
	var d1 := PackExporter.export_pack_to_directory(proj_v1, out_dir)
	assert_true(bool(d1["ok"]))
	assert_true(FileAccess.get_file_as_string(out_dir.path_join("pack.json")).contains("\"1.0.0\""))

	var st_dir_info := PackExporter.make_staging_output_path(out_dir, false)
	assert_true(bool(st_dir_info["ok"]))
	var st_dir := String(st_dir_info["staging_path"])
	assert_true(st_dir.get_file().begins_with(".pack_stage_"))
	var d2_stage := PackExporter.export_pack_to_directory(proj_v2, st_dir)
	assert_true(bool(d2_stage["ok"]))
	# 此时尚未 commit，原 out_dir 仍应保持 v1！
	assert_true(FileAccess.get_file_as_string(out_dir.path_join("pack.json")).contains("\"1.0.0\""), "提交前原有目录包必须完全保持旧版")
	var commit_dir := PackExporter.commit_staged_output(st_dir, out_dir, false)
	assert_true(bool(commit_dir["ok"]), "安全提交应成功替换目录包：" + str(commit_dir))
	assert_true(FileAccess.get_file_as_string(out_dir.path_join("pack.json")).contains("\"2.0.0\""))
	assert_false(DirAccess.dir_exists_absolute(st_dir), "提交成功后临时目录不应残留")

	# 模拟不完整临时目录提交（缺少 pack.json）-> 必须拒绝且保留 v2 原目录包
	var broken_stage_dir := String(PackExporter.make_staging_output_path(out_dir, false)["staging_path"])
	DirAccess.make_dir_recursive_absolute(broken_stage_dir)
	var bad_commit := PackExporter.commit_staged_output(broken_stage_dir, out_dir, false)
	assert_false(bool(bad_commit["ok"]))
	assert_true(FileAccess.get_file_as_string(out_dir.path_join("pack.json")).contains("\"2.0.0\""), "失败提交不得损坏已有目录包")
	PackExporter.cleanup_staging_path(broken_stage_dir)
	assert_false(DirAccess.dir_exists_absolute(broken_stage_dir))
	# cleanup_staging_path 严禁删除非 .pack_stage_ 前缀的用户目录
	PackExporter.cleanup_staging_path(out_dir)
	assert_true(FileAccess.file_exists(out_dir.path_join("pack.json")), "cleanup_staging_path 绝不得删除真实用户目录")

	# 3. ZIP 包：导出 v1 -> 临时 .zip 替换至 v2 -> 清理未提交临时 .zip 不伤及 v2
	var out_zip := tmp.path_join("pack_safe.zip")
	var z1 := PackExporter.export_pack_to_zip(proj_v1, out_zip)
	assert_true(bool(z1["ok"]))
	var v1_bytes := FileAccess.get_file_as_bytes(out_zip)
	var st_zip_info := PackExporter.make_staging_output_path(out_zip, true)
	assert_true(bool(st_zip_info["ok"]))
	var st_zip := String(st_zip_info["staging_path"])
	assert_true(st_zip.ends_with(".zip"), "ZIP 临时路径必须保持合法 .zip 扩展名")
	var z2_stage := PackExporter.export_pack_to_zip(proj_v2, st_zip)
	assert_true(bool(z2_stage["ok"]))
	assert_eq(FileAccess.get_file_as_bytes(out_zip), v1_bytes, "提交前原 ZIP 字节必须保持不变")
	var commit_zip := PackExporter.commit_staged_output(st_zip, out_zip, true)
	assert_true(bool(commit_zip["ok"]))
	assert_ne(FileAccess.get_file_as_bytes(out_zip), v1_bytes)
	assert_false(FileAccess.file_exists(st_zip))
	# 验证新 ZIP 可被 PackLoader 正常读取且版本为 2.0.0
	var load_res := PackLoader.new().load_packs("0.1.0", {}, {}, PackedStringArray([out_zip]))
	assert_true(load_res.ok)
	assert_eq(load_res.registry.get_datapacks()[0].version, "2.0.0")

	# 4. 核验单层 staging（不产生二次 .pack_stage_* 兄弟目录/文件，避免中止子进程时残留）
	var stage_only_dir := tmp.path_join(".pack_stage_direct_dir")
	assert_true(bool(PackExporter.export_pack_to_directory(proj_v2, stage_only_dir)["ok"]))
	var stage_only_zip := tmp.path_join(".pack_stage_direct_zip.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(proj_v2, stage_only_zip)["ok"]))
	var leftover_stages := 0
	var scan := DirAccess.open(tmp)
	if scan != null:
		scan.include_hidden = true
		scan.list_dir_begin()
		while true:
			var nm := scan.get_next()
			if nm.is_empty():
				break
			if nm.begins_with(".pack_stage_") and nm != ".pack_stage_direct_dir" and nm != ".pack_stage_direct_zip.zip":
				leftover_stages += 1
		scan.list_dir_end()
	assert_eq(leftover_stages, 0, "写入已分配 .pack_stage_* 路径时绝不得再生成第二层临时路径")
	PackExporter.cleanup_staging_path(stage_only_dir)
	PackExporter.cleanup_staging_path(stage_only_zip)

	# 5. 问题一提交守门回归：0 字节 / 截断 JSON / 损坏 ZIP / 缺预期文件一律拒收，原有效 v2 目录与 ZIP 包完好无损
	var v2_dir_manifest := FileAccess.get_file_as_string(out_dir.path_join("pack.json"))
	var v2_zip_bytes := FileAccess.get_file_as_bytes(out_zip)

	# 5a) 0 字节 pack.json 目录 staging -> 拒收
	var zero_dir_stage := String(PackExporter.make_staging_output_path(out_dir, false)["staging_path"])
	DirAccess.make_dir_recursive_absolute(zero_dir_stage)
	_write_text(zero_dir_stage.path_join("pack.json"), "")
	var c_zero_dir := PackExporter.commit_staged_output(zero_dir_stage, out_dir, false, PackedStringArray(["pack.json"]))
	assert_false(bool(c_zero_dir["ok"]), "0 字节 pack.json 目录 staging 必须拒绝提交")
	PackExporter.cleanup_staging_path(zero_dir_stage)
	assert_eq(FileAccess.get_file_as_string(out_dir.path_join("pack.json")), v2_dir_manifest)

	# 5b) pack.json 有效但预期房间 JSON 被截断 -> 拒收
	var trunc_dir_stage := String(PackExporter.make_staging_output_path(out_dir, false)["staging_path"])
	DirAccess.make_dir_recursive_absolute(trunc_dir_stage.path_join("data/rooms"))
	_write_text(trunc_dir_stage.path_join("pack.json"), v2_dir_manifest)
	_write_text(trunc_dir_stage.path_join("data/rooms/pack_safe__hall.json"), "{\"broken\":")
	var c_trunc_dir := PackExporter.commit_staged_output(
		trunc_dir_stage,
		out_dir,
		false,
		PackedStringArray(["pack.json", "data/rooms/pack_safe__hall.json"])
	)
	assert_false(bool(c_trunc_dir["ok"]), "截断 JSON 文件的目录 staging 必须拒绝提交")
	PackExporter.cleanup_staging_path(trunc_dir_stage)
	assert_eq(FileAccess.get_file_as_string(out_dir.path_join("pack.json")), v2_dir_manifest)

	# 5c) 0 字节 ZIP staging 与截断垃圾字节 ZIP staging -> 拒收
	var zero_zip_stage := String(PackExporter.make_staging_output_path(out_zip, true)["staging_path"])
	_write_text(zero_zip_stage, "")
	var c_zero_zip := PackExporter.commit_staged_output(zero_zip_stage, out_zip, true, PackedStringArray(["pack.json"]))
	assert_false(bool(c_zero_zip["ok"]), "0 字节 ZIP staging 必须拒绝提交")
	PackExporter.cleanup_staging_path(zero_zip_stage)

	var corrupt_zip_stage := String(PackExporter.make_staging_output_path(out_zip, true)["staging_path"])
	_write_text(corrupt_zip_stage, "PK_TRUNCATED_NOT_A_VALID_ARCHIVE")
	var c_corrupt_zip := PackExporter.commit_staged_output(corrupt_zip_stage, out_zip, true, PackedStringArray(["pack.json"]))
	assert_false(bool(c_corrupt_zip["ok"]), "损坏截断的 ZIP staging 必须拒绝提交")
	PackExporter.cleanup_staging_path(corrupt_zip_stage)

	# 5d) 合法 ZIP 但缺少预期文件 -> 拒收
	var partial_zip_stage := String(PackExporter.make_staging_output_path(out_zip, true)["staging_path"])
	var zp := ZIPPacker.new()
	assert_error_code(zp.open(partial_zip_stage), OK)
	assert_error_code(zp.start_file("pack.json"), OK)
	assert_error_code(zp.write_file(v2_dir_manifest.to_utf8_buffer()), OK)
	assert_error_code(zp.close_file(), OK)
	assert_error_code(zp.close(), OK)
	var c_partial_zip := PackExporter.commit_staged_output(
		partial_zip_stage,
		out_zip,
		true,
		PackedStringArray(["pack.json", "data/rooms/pack_safe__hall.json"])
	)
	assert_false(bool(c_partial_zip["ok"]), "缺少预期条目的 ZIP staging 必须拒绝提交")
	PackExporter.cleanup_staging_path(partial_zip_stage)

	assert_eq(FileAccess.get_file_as_bytes(out_zip), v2_zip_bytes, "所有异常提交失败后原 v2 ZIP 字节必须保持不变")
	var reload_dir := PackLoader.new().load_packs("0.1.0", {}, {}, PackedStringArray([out_dir]))
	var reload_zip := PackLoader.new().load_packs("0.1.0", {}, {}, PackedStringArray([out_zip]))
	assert_true(reload_dir.ok and reload_dir.registry.get_datapacks()[0].version == "2.0.0")
	assert_true(reload_zip.ok and reload_zip.registry.get_datapacks()[0].version == "2.0.0")


func test_resourcepack_array_and_object_json_static_assets_parity_and_commit_safety() -> void:
	var tmp := _make_temp_dir("b3a_p2_rp_json")
	var arr_src := tmp.path_join("zh_array.json")
	var obj_src := tmp.path_join("zh_object.json")
	var empty_src := tmp.path_join("empty_note.csv")
	var arr_text := "[{\"key\":\"menu\",\"text\":\"菜单\"}]"
	var obj_text := "{\"menu\":\"菜单\"}"
	_write_text(arr_src, arr_text)
	_write_text(obj_src, obj_text)
	_write_text(empty_src, "")
	var arr_bytes := FileAccess.get_file_as_bytes(arr_src)
	var obj_bytes := FileAccess.get_file_as_bytes(obj_src)

	# 1. 数组形式与对象形式合法 JSON 静态资源（texts:lang/zh）对照：
	#    完整检查、直接目录/ZIP 导出、独立 CLI + commit_staged_output、PackLoader 与 get_resource_bytes 全部一致且逐字节相同
	for variant_spec in [
		{"tag": "arr", "src": arr_src, "bytes": arr_bytes},
		{"tag": "obj", "src": obj_src, "bytes": obj_bytes},
	]:
		var tag := String(variant_spec["tag"])
		var src_p := String(variant_spec["src"])
		var expect_bytes := variant_spec["bytes"] as PackedByteArray

		var rp := PackProjectResource.new()
		rp.pack_id = "texts"
		rp.kind = "resourcepack"
		rp.version = "1.0.0"
		rp.add_resource_file("texts:lang/zh", src_p)
		rp.add_resource_file("texts:notes/empty", empty_src)
		var rp_path := tmp.path_join("rp_%s.tres" % tag)
		assert_error_code(ResourceSaver.save(rp, rp_path), OK)

		var val := PackExporter.validate_project(rp)
		assert_true(bool(val["ok"]), "%s JSON 资源包完整检查应通过：%s" % [tag, str(val["diagnostics"])])

		var dir_out := tmp.path_join("rp_%s_dir" % tag)
		var zip_out := tmp.path_join("rp_%s.zip" % tag)
		var d_res := PackExporter.export_pack_to_directory(rp, dir_out)
		var z_res := PackExporter.export_pack_to_zip(rp, zip_out)
		assert_true(bool(d_res["ok"]), "%s JSON 目录导出应通过：%s" % [tag, str(d_res["diagnostics"])])
		assert_true(bool(z_res["ok"]), "%s JSON ZIP 导出应通过：%s" % [tag, str(z_res["diagnostics"])])

		# 再走一次 staging -> 公开 commit_staged_output 路径（与 PackExportRunner 跨进程提交完全同路径）
		var st_dir := String(PackExporter.make_staging_output_path(dir_out, false)["staging_path"])
		var st_dir_exp := PackExporter.export_pack_to_directory(rp, st_dir)
		assert_true(bool(st_dir_exp["ok"]))
		var c_dir := PackExporter.commit_staged_output(st_dir, dir_out, false, st_dir_exp["files"] as PackedStringArray)
		assert_true(bool(c_dir["ok"]), "%s JSON 目录 commit_staged_output 必须放行合法静态 JSON 资产：%s" % [tag, str(c_dir)])

		var st_zip := String(PackExporter.make_staging_output_path(zip_out, true)["staging_path"])
		var st_zip_exp := PackExporter.export_pack_to_zip(rp, st_zip)
		assert_true(bool(st_zip_exp["ok"]))
		var c_zip := PackExporter.commit_staged_output(st_zip, zip_out, true, st_zip_exp["files"] as PackedStringArray)
		assert_true(bool(c_zip["ok"]), "%s JSON ZIP commit_staged_output 必须通过：%s" % [tag, str(c_zip)])

		# 走独立 CLI --validate-only 确认同样一致
		var cli_val := _run_export_cli(["--project=" + rp_path, "--validate-only"])
		assert_eq(int(cli_val["exit_code"]), 0, "%s JSON CLI 完整检查应通过" % tag)

		# 用既有 PackLoader 分别加载目录包与 ZIP 包并核对 get_resource_bytes 逐字节一致
		var ld_dir := PackLoader.new().load_packs("0.1.0", {}, {}, PackedStringArray([dir_out]))
		var ld_zip := PackLoader.new().load_packs("0.1.0", {}, {}, PackedStringArray([zip_out]))
		assert_true(ld_dir.ok, "%s 目录资源包加载应成功：%s" % [tag, str(ld_dir.diagnostics)])
		assert_true(ld_zip.ok, "%s ZIP 资源包加载应成功：%s" % [tag, str(ld_zip.diagnostics)])
		if not ld_dir.ok or not ld_zip.ok:
			return
		assert_eq(ld_dir.registry.get_resource_bytes("texts:lang/zh"), expect_bytes, "%s 目录包静态 JSON 字节必须与源文件逐字节一致" % tag)
		assert_eq(ld_zip.registry.get_resource_bytes("texts:lang/zh"), expect_bytes, "%s ZIP 包静态 JSON 字节必须与源文件逐字节一致" % tag)
		# 缺失的资源也返回空字节，先核对映射确实存在。
		assert_true(ld_dir.registry.has_resource("texts:notes/empty"))
		assert_true(ld_zip.registry.has_resource("texts:notes/empty"))
		assert_eq(ld_dir.registry.get_resource_bytes("texts:notes/empty"), PackedByteArray(), "合法 0 字节静态文本资产应保持空字节")
		assert_eq(ld_zip.registry.get_resource_bytes("texts:notes/empty"), PackedByteArray())

	# 2. 结构 JSON（resources.json / data/**/*.json）仍受非空 Dictionary 强校验保护（目录与 ZIP 一致）且拦截路径穿越
	var dir_target := tmp.path_join("rp_arr_dir")
	var zip_target := tmp.path_join("rp_arr.zip")
	var orig_manifest := FileAccess.get_file_as_string(dir_target.path_join("pack.json"))
	var orig_zip_bytes := FileAccess.get_file_as_bytes(zip_target)

	# 2a) resources.json 被截断或写成数组 -> 目录与 ZIP 均拒绝提交且保留旧包
	var bad_res_dir := String(PackExporter.make_staging_output_path(dir_target, false)["staging_path"])
	DirAccess.make_dir_recursive_absolute(bad_res_dir)
	_write_text(bad_res_dir.path_join("pack.json"), orig_manifest)
	_write_text(bad_res_dir.path_join("resources.json"), "[]")
	var rej_dir := PackExporter.commit_staged_output(bad_res_dir, dir_target, false, PackedStringArray(["pack.json", "resources.json"]))
	assert_false(bool(rej_dir["ok"]), "顶层非 Dictionary 的 resources.json 必须在目录提交时被拒绝")
	PackExporter.cleanup_staging_path(bad_res_dir)

	var bad_res_zip := String(PackExporter.make_staging_output_path(zip_target, true)["staging_path"])
	var zp_bad := ZIPPacker.new()
	assert_error_code(zp_bad.open(bad_res_zip), OK)
	assert_error_code(zp_bad.start_file("pack.json"), OK)
	assert_error_code(zp_bad.write_file(orig_manifest.to_utf8_buffer()), OK)
	assert_error_code(zp_bad.close_file(), OK)
	assert_error_code(zp_bad.start_file("resources.json"), OK)
	assert_error_code(zp_bad.write_file("[]".to_utf8_buffer()), OK)
	assert_error_code(zp_bad.close_file(), OK)
	assert_error_code(zp_bad.close(), OK)
	var rej_zip := PackExporter.commit_staged_output(bad_res_zip, zip_target, true, PackedStringArray(["pack.json", "resources.json"]))
	assert_false(bool(rej_zip["ok"]), "顶层非 Dictionary 的 resources.json 必须在 ZIP 提交时被一致拒绝")
	PackExporter.cleanup_staging_path(bad_res_zip)

	# 2b) expected_files 路径穿越拦截
	var trav_dir := String(PackExporter.make_staging_output_path(dir_target, false)["staging_path"])
	DirAccess.make_dir_recursive_absolute(trav_dir)
	_write_text(trav_dir.path_join("pack.json"), orig_manifest)
	for bad_rel in ["../escape.json", "/etc/passwd", "assets\\win.json"]:
		var rej_t := PackExporter.commit_staged_output(trav_dir, dir_target, false, PackedStringArray(["pack.json", bad_rel]))
		assert_false(bool(rej_t["ok"]), "expected_files 必须拒绝非法相对路径：" + bad_rel)
		assert_eq(String(rej_t["code"]), "INVALID_OUTPUT_PATH")
	PackExporter.cleanup_staging_path(trav_dir)

	assert_eq(FileAccess.get_file_as_string(dir_target.path_join("pack.json")), orig_manifest)
	assert_eq(FileAccess.get_file_as_bytes(zip_target), orig_zip_bytes)


func _run_export_cli(extra_args: Array[String]) -> Dictionary:
	var project_root := ProjectSettings.globalize_path("res://")
	var args: Array[String] = [
		"--headless",
		"--path",
		project_root,
		"--script",
		PackExporter.get_export_cli_script_path(),
		"--",
	]
	for a in extra_args:
		args.append(a)
	var out: Array = []
	var code := OS.execute(OS.get_executable_path(), PackedStringArray(args), out, true)
	return {"exit_code": code, "output": "\n".join(out)}


func _save_room_scene(path: String, add_loose_marker: bool, portal_target_map: String, portal_target_entry: String) -> void:
	var root := RoomSettings.new()
	root.name = "Room"
	root.use_camera_bounds = true
	root.camera_bounds = Rect2i(0, 0, 320, 240)
	var entries := Node2D.new()
	entries.name = "Entries"
	var def := Marker2D.new()
	def.name = "default"
	def.position = Vector2(64.0, 64.0)
	entries.add_child(def)
	root.add_child(entries)
	if add_loose_marker:
		var loose := Marker2D.new()
		loose.name = "LooseMarker"
		root.add_child(loose)
	if not portal_target_map.is_empty():
		var p := MapPortal2D.new()
		p.name = "ToRoomB"
		p.target_map_id = portal_target_map
		p.target_entry_id = portal_target_entry
		var cs := CollisionShape2D.new()
		cs.name = "CollisionShape2D"
		var rect := RectangleShape2D.new()
		rect.size = Vector2(32.0, 32.0)
		cs.shape = rect
		p.add_child(cs)
		root.add_child(p)
	_set_owner_rec(root, root)
	var ps := PackedScene.new()
	ps.pack(root)
	ResourceSaver.save(ps, path)
	root.free()


static func _set_owner_rec(node: Node, owner_node: Node) -> void:
	for ch in node.get_children():
		ch.owner = owner_node
		_set_owner_rec(ch, owner_node)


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
