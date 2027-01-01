# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase

var _temp_dirs: Array[String] = []
var _seq: int = 0


func after_each() -> void:
	for d in _temp_dirs:
		_remove_dir_recursive(d)
	_temp_dirs.clear()


func test_pack_path_resolver_discovery_order_validation_and_limits() -> void:
	var tmp := _make_temp_dir("b2b2_resolver")
	var missing_dir := tmp.path_join("not_created_yet")

	# 1. 默认目录不存在 -> 正常空列表，绝不主动创建目录
	var r_empty := PackPathResolver.resolve_from_directory(missing_dir)
	assert_true(bool(r_empty["ok"]))
	assert_eq(String(r_empty["source"]), "empty")
	assert_eq((r_empty["pack_paths"] as PackedStringArray).size(), 0)
	assert_false(DirAccess.dir_exists_absolute(missing_dir), "目录不存在时不得隐式创建目录")

	# 2. 自动发现：顶层 .zip + 含 pack.json 的子目录，按字典序稳定排序，跳过隐藏项、普通文件、无 pack.json 目录与符号链接
	var packs_dir := tmp.path_join("packs")
	DirAccess.make_dir_recursive_absolute(packs_dir)
	_write_bytes(packs_dir.path_join("z_pack.zip"), PackedByteArray([80, 75, 5, 6]))
	_write_bytes(packs_dir.path_join("a_pack.zip"), PackedByteArray([80, 75, 5, 6]))
	_write_bytes(packs_dir.path_join(".hidden.zip"), PackedByteArray([80, 75, 5, 6]))
	_write_text(packs_dir.path_join("readme.txt"), "ignore")
	DirAccess.make_dir_recursive_absolute(packs_dir.path_join("m_dir"))
	_write_text(packs_dir.path_join("m_dir/pack.json"), "{}")
	DirAccess.make_dir_recursive_absolute(packs_dir.path_join("not_a_pack_dir"))
	_write_text(packs_dir.path_join("not_a_pack_dir/notes.txt"), "x")

	var link_target := tmp.path_join("outside.zip")
	_write_bytes(link_target, PackedByteArray([80, 75, 5, 6]))
	var symlink_created := false
	if OS.get_name() == "Linux" or OS.get_name() == "macOS":
		var ln_out: Array = []
		symlink_created = (OS.execute("ln", ["-s", link_target, packs_dir.path_join("b_link.zip")], ln_out) == 0)

	var r_scan := PackPathResolver.resolve_from_directory(packs_dir)
	assert_true(bool(r_scan["ok"]))
	assert_eq(String(r_scan["source"]), "dir_scan")
	var scanned: PackedStringArray = r_scan["pack_paths"]
	assert_eq(scanned.size(), 3, "自动发现应仅包含合法 .zip 与含 pack.json 的目录并跳过符号链接/隐藏项")
	assert_eq(scanned[0].get_file(), "a_pack.zip")
	assert_eq(scanned[1].get_file(), "m_dir")
	assert_eq(scanned[2].get_file(), "z_pack.zip")

	# 3. pack_order.json 自定义顺序与 schema_version=1
	var order_path := packs_dir.path_join("pack_order.json")
	_write_text(order_path, JSON.stringify({"schema_version": 1, "enabled": ["z_pack.zip", "m_dir"]}))
	var r_ord := PackPathResolver.resolve_from_directory(packs_dir)
	assert_true(bool(r_ord["ok"]))
	assert_eq(String(r_ord["source"]), "order_file")
	var ord_paths: PackedStringArray = r_ord["pack_paths"]
	assert_eq(ord_paths.size(), 2)
	assert_eq(ord_paths[0].get_file(), "z_pack.zip")
	assert_eq(ord_paths[1].get_file(), "m_dir")

	# 4. enabled: [] 明确停用全部内容包
	_write_text(order_path, "{\"enabled\": []}")
	var r_none := PackPathResolver.resolve_from_directory(packs_dir)
	assert_true(bool(r_none["ok"]))
	assert_eq(String(r_none["source"]), "order_file")
	assert_eq((r_none["pack_paths"] as PackedStringArray).size(), 0)

	# 5. 畸形 JSON / 未知字段 / 缺失条目 / .pck / 路径穿越 / 重复项 / 符号链接 / 超体积 / 超数量均 Fail-Closed（绝不静默回退自动发现）
	_write_text(order_path, "{broken json")
	var r_bad_json := PackPathResolver.resolve_from_directory(packs_dir)
	assert_false(bool(r_bad_json["ok"]))
	assert_eq(String((r_bad_json["diagnostics"][0] as Dictionary)["code"]), "INVALID_PACK_ORDER_JSON")

	_write_text(order_path, "{\"enabled\": [], \"extra\": 1}")
	var r_unk := PackPathResolver.resolve_from_directory(packs_dir)
	assert_false(bool(r_unk["ok"]))
	assert_eq(String((r_unk["diagnostics"][0] as Dictionary)["code"]), "UNKNOWN_PACK_ORDER_KEY")

	_write_text(order_path, "{\"schema_version\": 2, \"enabled\": []}")
	var r_sv := PackPathResolver.resolve_from_directory(packs_dir)
	assert_false(bool(r_sv["ok"]))
	assert_eq(String((r_sv["diagnostics"][0] as Dictionary)["code"]), "UNSUPPORTED_PACK_ORDER_SCHEMA")

	_write_text(order_path, "{\"enabled\": [\"removed_pack.zip\"]}")
	var r_miss := PackPathResolver.resolve_from_directory(packs_dir)
	assert_false(bool(r_miss["ok"]))
	assert_eq(String((r_miss["diagnostics"][0] as Dictionary)["code"]), "MISSING_ORDERED_PACK")
	assert_eq(String((r_miss["diagnostics"][0] as Dictionary)["source_label"]), "removed_pack.zip")

	_write_bytes(packs_dir.path_join("bad.pck"), PackedByteArray([71, 68, 80, 67]))
	_write_text(order_path, "{\"enabled\": [\"bad.pck\"]}")
	var r_pck := PackPathResolver.resolve_from_directory(packs_dir)
	assert_false(bool(r_pck["ok"]))
	assert_eq(String((r_pck["diagnostics"][0] as Dictionary)["code"]), "FORBIDDEN_PCK_ARCHIVE")

	_write_text(order_path, "{\"enabled\": [\"../outside.zip\"]}")
	var r_trav := PackPathResolver.resolve_from_directory(packs_dir)
	assert_false(bool(r_trav["ok"]))
	assert_eq(String((r_trav["diagnostics"][0] as Dictionary)["code"]), "INVALID_PACK_ORDER_ENTRY")

	_write_text(order_path, "{\"enabled\": [\"a_pack.zip\", \"a_pack.zip\"]}")
	var r_dup := PackPathResolver.resolve_from_directory(packs_dir)
	assert_false(bool(r_dup["ok"]))
	assert_eq(String((r_dup["diagnostics"][0] as Dictionary)["code"]), "DUPLICATE_PACK_ORDER_ENTRY")

	_write_text(order_path, "{\"enabled\": [\"not_a_pack_dir\"]}")
	var r_nodir := PackPathResolver.resolve_from_directory(packs_dir)
	assert_false(bool(r_nodir["ok"]))
	assert_eq(String((r_nodir["diagnostics"][0] as Dictionary)["code"]), "INVALID_PACK_ORDER_DIR")

	if symlink_created:
		_write_text(order_path, "{\"enabled\": [\"b_link.zip\"]}")
		var r_sym := PackPathResolver.resolve_from_directory(packs_dir)
		assert_false(bool(r_sym["ok"]))
		assert_eq(String((r_sym["diagnostics"][0] as Dictionary)["code"]), "FORBIDDEN_SYMLINK")

	var too_many: Array[String] = []
	for i in range(PackPathResolver.MAX_PACK_ENTRIES + 1):
		too_many.append("p_%03d.zip" % i)
	_write_text(order_path, JSON.stringify({"enabled": too_many}))
	var r_lim := PackPathResolver.resolve_from_directory(packs_dir)
	assert_false(bool(r_lim["ok"]))
	assert_eq(String((r_lim["diagnostics"][0] as Dictionary)["code"]), "PACK_ENTRY_LIMIT_EXCEEDED")

	var oversized := "{\"enabled\": []}" + " ".repeat(PackPathResolver.MAX_ORDER_FILE_BYTES)
	_write_text(order_path, oversized)
	var r_big := PackPathResolver.resolve_from_directory(packs_dir)
	assert_false(bool(r_big["ok"]))
	assert_eq(String((r_big["diagnostics"][0] as Dictionary)["code"]), "PACK_ORDER_FILE_TOO_LARGE")

	# 6. 删除 pack_order.json 恢复自动发现
	DirAccess.remove_absolute(order_path)
	var r_restored := PackPathResolver.resolve_from_directory(packs_dir)
	assert_true(bool(r_restored["ok"]))
	assert_eq(String(r_restored["source"]), "dir_scan")
	assert_eq((r_restored["pack_paths"] as PackedStringArray).size(), 3)

	# 7. resolve_launch_packs 配置优先级
	var p_dis := PackPathResolver.resolve_launch_packs(PackedStringArray([packs_dir.path_join("a_pack.zip")]), packs_dir, PackedStringArray(), true)
	assert_true(bool(p_dis["ok"]) and String(p_dis["source"]) == "disabled" and (p_dis["pack_paths"] as PackedStringArray).is_empty())

	var p_cli_dis := PackPathResolver.resolve_launch_packs(PackedStringArray([packs_dir.path_join("a_pack.zip")]), packs_dir, PackedStringArray(["--disable-packs"]), false)
	assert_true(bool(p_cli_dis["ok"]) and String(p_cli_dis["source"]) == "disabled")

	var p_exp := PackPathResolver.resolve_launch_packs(PackedStringArray([packs_dir.path_join("z_pack.zip")]), packs_dir, PackedStringArray(["--packs-dir=" + missing_dir]), false)
	assert_true(bool(p_exp["ok"]) and String(p_exp["source"]) == "explicit_paths" and (p_exp["pack_paths"] as PackedStringArray).size() == 1)

	var p_cli_dir := PackPathResolver.resolve_launch_packs(PackedStringArray(), missing_dir, PackedStringArray(["--packs-dir=" + packs_dir]), false)
	assert_true(bool(p_cli_dir["ok"]) and String(p_cli_dir["source"]) == "dir_scan" and (p_cli_dir["pack_paths"] as PackedStringArray).size() == 3)

	var p_bad_cli := PackPathResolver.resolve_launch_packs(PackedStringArray(), packs_dir, PackedStringArray(["--packs-dir="]), false)
	assert_false(bool(p_bad_cli["ok"]))
	assert_eq(String((p_bad_cli["diagnostics"][0] as Dictionary)["code"]), "INVALID_CLI_PACKS_DIR")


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


static func _write_bytes(path: String, bytes: PackedByteArray) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_buffer(bytes)
		f.close()


static func _remove_dir_recursive(path: String) -> void:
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
			_remove_dir_recursive(full)
	d.list_dir_end()
	DirAccess.remove_absolute(path)
