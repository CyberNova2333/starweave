# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## L1 内容索引与玩家内容包（目录 / .zip）加载、覆写顺序、防 ZIP 炸弹与安全拦截契约测试。

var _tmp_root: String = ""


func before_each() -> void:
	_tmp_root = ProjectSettings.globalize_path(
		"user://test_packs_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	)
	DirAccess.make_dir_recursive_absolute(_tmp_root)


func after_each() -> void:
	if not _tmp_root.is_empty():
		_remove_tree(_tmp_root)
		_tmp_root = ""


func test_directory_and_zip_packs_merge_in_player_order_and_isolate_resources() -> void:
	var dir_pack := _tmp_root.path_join("alpha_dir")
	_write_text(dir_pack.path_join("pack.json"), JSON.stringify({
		"schema_version": 1,
		"id": "alpha_pack",
		"kind": "datapack",
		"version": "1.0.0",
		"engine_compat": {"min": "0.1.0", "max": "0.2.0"},
		"overrides": ["items/base:potion"],
	}))
	_write_text(dir_pack.path_join("data/items/base_potion.json"), JSON.stringify({
		"id": "base:potion",
		"heal": 35,
	}))
	_write_text(dir_pack.path_join("data/items/alpha_elixir.json"), JSON.stringify({
		"id": "alpha_pack:elixir",
		"heal": 80,
	}))

	var zip_pack := _tmp_root.path_join("beta_pack.zip")
	_build_zip(zip_pack, {
		"pack.json": JSON.stringify({
			"schema_version": 1,
			"id": "beta_pack",
			"kind": "datapack",
			"version": "1.2.0",
			"engine_compat": {"min": "0.1.0"},
			"dependencies": [{"id": "alpha_pack", "min_version": "1.0.0"}],
			"overrides": ["items/base:potion"],
		}),
		"data/items/override_potion.json": JSON.stringify({
			"id": "base:potion",
			"heal": 50,
		}),
	})

	var res_pack := _tmp_root.path_join("visual_pack.zip")
	_build_zip(res_pack, {
		"pack.json": JSON.stringify({
			"schema_version": 1,
			"id": "visual_pack",
			"kind": "resourcepack",
			"version": "1.0.0",
			"engine_compat": {"min": "0.1.0"},
			"overrides": ["base:bgm/village"],
		}),
		"resources.json": JSON.stringify({
			"base:bgm/village": "assets/audio/village.ogg",
			"visual_pack:ui/frame": "assets/ui/frame.png",
		}),
		"assets/audio/village.ogg": "OGG_PLACEHOLDER",
		"assets/ui/frame.png": "PNG_PLACEHOLDER",
	})

	var loader := PackLoader.new()
	var base_defs := {"items": {"base:potion": {"id": "base:potion", "heal": 20}}}
	var base_res := {"base:bgm/village": {"id": "base:bgm/village", "asset_path": "builtin/village.ogg"}}

	var res_without_rp := loader.load_packs(
		"0.1.0",
		base_defs,
		base_res,
		PackedStringArray([dir_pack, zip_pack]),
		["items/base:potion"],
		["base:bgm/village"]
	)
	assert_true(res_without_rp.ok, "目录与 .zip datapack 应合并成功")
	var reg1 := res_without_rp.registry
	assert_eq(int(reg1.get_entry("items", "base:potion")["heal"]), 50, "后排包应覆盖开放目标")
	assert_eq(reg1.get_entry_owner("items", "base:potion"), "beta_pack")
	assert_eq(int(reg1.get_entry("items", "alpha_pack:elixir")["heal"]), 80)
	assert_eq(reg1.get_datapacks().size(), 2)

	# 返回条目与 PackDescriptor 均为副本，外部修改不污染注册表
	var fetched := reg1.get_entry("items", "base:potion")
	fetched["heal"] = 999
	assert_eq(int(reg1.get_entry("items", "base:potion")["heal"]), 50)
	var leaked_desc := reg1.find_datapack("alpha_pack")
	leaked_desc.version = "9.9.9"
	leaked_desc.content_sha256 = "0000"
	assert_eq(reg1.find_datapack("alpha_pack").version, "1.0.0")

	# 仅增加 resourcepack 不改变 datapack 组合指纹
	var res_with_rp := loader.load_packs(
		"0.1.0",
		base_defs,
		base_res,
		PackedStringArray([dir_pack, zip_pack, res_pack]),
		["items/base:potion"],
		["base:bgm/village"]
	)
	assert_true(res_with_rp.ok)
	var reg2 := res_with_rp.registry
	assert_eq(reg2.get_datapack_fingerprint(), reg1.get_datapack_fingerprint(), "资源包变化不得改变玩法指纹")
	assert_eq(reg2.get_resource_owner("base:bgm/village"), "visual_pack")
	assert_true(reg2.has_resource("visual_pack:ui/frame"))


func test_unopened_override_and_foreign_namespace_are_rejected() -> void:
	var pack_dir := _tmp_root.path_join("closed_override")
	_write_text(pack_dir.path_join("pack.json"), JSON.stringify({
		"schema_version": 1,
		"id": "modder_pack",
		"kind": "datapack",
		"version": "1.0.0",
		"engine_compat": {"min": "0.1.0"},
		"overrides": ["items/base:locked_key"],
	}))
	_write_text(pack_dir.path_join("data/items/locked.json"), JSON.stringify({
		"id": "base:locked_key",
		"power": 999,
	}))

	var loader := PackLoader.new()
	var closed_res := loader.load_packs(
		"0.1.0",
		{"items": {"base:locked_key": {"id": "base:locked_key", "power": 1}}},
		{},
		PackedStringArray([pack_dir]),
		[]
	)
	assert_false(closed_res.ok)
	assert_true(closed_res.has_code("OVERRIDE_NOT_ALLOWED"))
	assert_eq(closed_res.registry, null)

	var foreign_dir := _tmp_root.path_join("foreign_ns")
	_write_text(foreign_dir.path_join("pack.json"), JSON.stringify({
		"schema_version": 1,
		"id": "modder_pack",
		"kind": "datapack",
		"version": "1.0.0",
		"engine_compat": {"min": "0.1.0"},
	}))
	_write_text(foreign_dir.path_join("data/items/new.json"), JSON.stringify({
		"id": "base:smuggled_item",
		"power": 999,
	}))
	var foreign_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([foreign_dir]), [])
	assert_false(foreign_res.ok)
	assert_true(foreign_res.has_code("FOREIGN_NAMESPACE_ADD"))


func test_pck_code_write_edges_zip_slip_and_zip_bomb_are_blocked() -> void:
	var loader := PackLoader.new()

	# 1. 禁止 .pck
	var pck_path := _tmp_root.path_join("evil.pck")
	_write_text(pck_path, "FAKE_PCK")
	var pck_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([pck_path]))
	assert_false(pck_res.ok)
	assert_true(pck_res.has_code("FORBIDDEN_PCK_ARCHIVE"))

	# 2. 禁止包内脚本文件 .gd
	var gd_pack := _tmp_root.path_join("has_script")
	_write_text(gd_pack.path_join("pack.json"), JSON.stringify({
		"schema_version": 1,
		"id": "script_pack",
		"kind": "datapack",
		"version": "1.0.0",
		"engine_compat": {"min": "0.1.0"},
	}))
	_write_text(gd_pack.path_join("data/items/evil.gd"), "extends RefCounted\n")
	var gd_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([gd_pack]))
	assert_false(gd_res.ok)
	assert_true(gd_res.has_code("FORBIDDEN_FILE_TYPE"))

	# 3. 禁止写边字段（即便为空数组）
	var edge_pack := _tmp_root.path_join("has_edge")
	_write_text(edge_pack.path_join("pack.json"), JSON.stringify({
		"schema_version": 1,
		"id": "edge_pack",
		"kind": "datapack",
		"version": "1.0.0",
		"engine_compat": {"min": "0.1.0"},
		"hooks": [],
	}))
	var edge_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([edge_pack]))
	assert_false(edge_res.ok)
	assert_true(edge_res.has_code("FORBIDDEN_WRITE_EDGE_OR_CODE"))

	# 4. 禁止 Zip Slip 路径穿越
	var slip_zip := _tmp_root.path_join("slip.zip")
	_build_zip(slip_zip, {
		"pack.json": JSON.stringify({
			"schema_version": 1,
			"id": "slip_pack",
			"kind": "datapack",
			"version": "1.0.0",
			"engine_compat": {"min": "0.1.0"},
		}),
		"../escape.json": "{}",
	})
	var slip_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([slip_zip]))
	assert_false(slip_res.ok)
	assert_true(slip_res.has_code("INVALID_ENTRY_PATH"))

	# 5. ZIP 炸弹在解压前即被中央目录预检阻断（超过单文件 4 MiB 上限）
	var bomb_zip := _tmp_root.path_join("bomb.zip")
	var zero_5mb := PackedByteArray()
	zero_5mb.resize(5 * 1024 * 1024)
	_build_zip_bytes(bomb_zip, {
		"pack.json": JSON.stringify({
			"schema_version": 1,
			"id": "bomb_pack",
			"kind": "resourcepack",
			"version": "1.0.0",
			"engine_compat": {"min": "0.1.0"},
		}).to_utf8_buffer(),
		"assets/huge.png": zero_5mb,
	})
	var bomb_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([bomb_zip]))
	assert_false(bomb_res.ok)
	assert_true(bomb_res.has_code("PACK_FILE_TOO_LARGE"))

	# 6. SFX 前缀偏移（cd_offset + cd_size < eocd_abs）与 EOCD 注释走私必须被预检拒绝
	var clean_zip := _tmp_root.path_join("clean_for_tamper.zip")
	_build_zip(clean_zip, {
		"pack.json": JSON.stringify({
			"schema_version": 1,
			"id": "clean_pack",
			"kind": "datapack",
			"version": "1.0.0",
			"engine_compat": {"min": "0.1.0"},
		}),
	})
	var rf := FileAccess.open(clean_zip, FileAccess.READ)
	var clean_bytes := rf.get_buffer(rf.get_length())
	rf.close()

	var sfx_zip := _tmp_root.path_join("sfx_prefix.zip")
	var sfx_bytes := "PREPEND_SFX_STUB".to_utf8_buffer()
	sfx_bytes.append_array(clean_bytes)
	var sf := FileAccess.open(sfx_zip, FileAccess.WRITE)
	sf.store_buffer(sfx_bytes)
	sf.close()
	var sfx_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([sfx_zip]))
	assert_false(sfx_res.ok)
	assert_true(sfx_res.has_code("INVALID_ZIP_ARCHIVE"))

	# EOCD 注释内走私另一个伪造 EOCD 签名（comment_len 不匹配末尾）
	var smuggle_zip := _tmp_root.path_join("smuggle_eocd.zip")
	var smuggle_bytes := clean_bytes.duplicate()
	var eocd_pos := smuggle_bytes.size() - 22
	var bogus_tail := PackedByteArray([0x50, 0x4b, 0x05, 0x06, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0])
	smuggle_bytes[eocd_pos + 20] = bogus_tail.size() & 0xFF
	smuggle_bytes[eocd_pos + 21] = (bogus_tail.size() >> 8) & 0xFF
	smuggle_bytes.append_array(bogus_tail)
	var smf := FileAccess.open(smuggle_zip, FileAccess.WRITE)
	smf.store_buffer(smuggle_bytes)
	smf.close()
	var smuggle_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([smuggle_zip]))
	assert_false(smuggle_res.ok)
	assert_true(smuggle_res.has_code("INVALID_ZIP_ARCHIVE"))

	# 7. .zip 父目录大小写冲突（assets/UI/a.png 与 assets/ui/b.png）必须被拦截
	var case_dir_zip := _tmp_root.path_join("case_dir_conflict.zip")
	_build_zip(case_dir_zip, {
		"pack.json": JSON.stringify({
			"schema_version": 1,
			"id": "case_pack",
			"kind": "resourcepack",
			"version": "1.0.0",
			"engine_compat": {"min": "0.1.0"},
		}),
		"assets/UI/a.png": "A",
		"assets/ui/b.png": "B",
	})
	var case_dir_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([case_dir_zip]))
	assert_false(case_dir_res.ok)
	assert_true(case_dir_res.has_code("CASE_COLLISION_PATH"))

	# 8. .zip 本地文件头单比特翻转 Data Descriptor（lh_flags |= 0x0008）与中央目录不一致必须拒绝
	var dd_tamper_zip := _tmp_root.path_join("dd_tamper.zip")
	var dd_bytes := clean_bytes.duplicate()
	dd_bytes[6] = dd_bytes[6] | 0x08
	var ddf := FileAccess.open(dd_tamper_zip, FileAccess.WRITE)
	ddf.store_buffer(dd_bytes)
	ddf.close()
	var dd_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([dd_tamper_zip]))
	assert_false(dd_res.ok)
	assert_true(dd_res.has_code("INVALID_ZIP_ARCHIVE"))

	# 9. .zip 0 字节文件条目若将 LFH 与 CD 的 CRC 均篡改为非零值，必须拦截为 CORRUPTED_ZIP_ENTRY
	var empty_zip := _tmp_root.path_join("empty_crc_bad.zip")
	_build_zip_bytes(empty_zip, {
		"pack.json": JSON.stringify({
			"schema_version": 1,
			"id": "empty_pack",
			"kind": "resourcepack",
			"version": "1.0.0",
			"engine_compat": {"min": "0.1.0"},
		}).to_utf8_buffer(),
		"assets/empty.png": PackedByteArray(),
	})
	var ef_read := FileAccess.open(empty_zip, FileAccess.READ)
	var empty_bytes := ef_read.get_buffer(ef_read.get_length())
	ef_read.close()
	# 定位第二份条目 assets/empty.png 的 LFH 与 CD 并将 crc32 同步篡改为 0x12345678
	var needle := "assets/empty.png".to_utf8_buffer()
	var patched := 0
	for i in range(empty_bytes.size() - needle.size()):
		if empty_bytes.slice(i, i + needle.size()) == needle:
			if i >= 30 and empty_bytes[i - 30] == 0x50 and empty_bytes[i - 29] == 0x4b and empty_bytes[i - 28] == 0x03 and empty_bytes[i - 27] == 0x04:
				empty_bytes[i - 16] = 0x78
				empty_bytes[i - 15] = 0x56
				empty_bytes[i - 14] = 0x34
				empty_bytes[i - 13] = 0x12
				patched += 1
			elif i >= 46 and empty_bytes[i - 46] == 0x50 and empty_bytes[i - 45] == 0x4b and empty_bytes[i - 44] == 0x01 and empty_bytes[i - 43] == 0x02:
				empty_bytes[i - 30] = 0x78
				empty_bytes[i - 29] = 0x56
				empty_bytes[i - 28] = 0x34
				empty_bytes[i - 27] = 0x12
				patched += 1
	assert_eq(patched, 2, "应同时定位并篡改空文件条目的 LFH 与 CD CRC")
	var ef_write := FileAccess.open(empty_zip, FileAccess.WRITE)
	ef_write.store_buffer(empty_bytes)
	ef_write.close()
	var empty_crc_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([empty_zip]))
	assert_false(empty_crc_res.ok)
	assert_true(empty_crc_res.has_code("CORRUPTED_ZIP_ENTRY"))

	# 10. .zip 本地文件条目通过 lh_extra 嵌套重叠共享压缩载荷必须被拦截为 INVALID_ZIP_ARCHIVE
	var overlap_zip := _tmp_root.path_join("overlap_local.zip")
	_write_overlapping_zip_fixture(overlap_zip)
	var overlap_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([overlap_zip]))
	assert_false(overlap_res.ok)
	assert_true(overlap_res.has_code("INVALID_ZIP_ARCHIVE"))

	# 11. 0 字节 DEFLATE 文件条目位级 RFC 1951 空流校验（反例：保留块、截断块、非空 HELLO 走私、尾随垃圾；正例：合法存储空块与 Z_SYNC_FLUSH 空流）
	var bad_empty_deflate := _tmp_root.path_join("bad_empty_deflate.zip")
	_write_empty_deflate_pack_zip(bad_empty_deflate, PackedByteArray([0xFF, 0xFF]))
	var bad_def_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([bad_empty_deflate]))
	assert_false(bad_def_res.ok)
	assert_true(bad_def_res.has_code("CORRUPTED_ZIP_ENTRY"))

	var trunc_deflate := _tmp_root.path_join("trunc_empty_deflate.zip")
	_write_empty_deflate_pack_zip(trunc_deflate, PackedByteArray([0x00, 0xFF, 0xFF]))
	var trunc_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([trunc_deflate]))
	assert_false(trunc_res.ok)
	assert_true(trunc_res.has_code("CORRUPTED_ZIP_ENTRY"))

	var smuggle_hello := _tmp_root.path_join("smuggle_hello_deflate.zip")
	_write_empty_deflate_pack_zip(smuggle_hello, PackedByteArray([0xF3, 0x48, 0xCD, 0xC9, 0xC9, 0x07, 0x00]))
	var hello_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([smuggle_hello]))
	assert_false(hello_res.ok)
	assert_true(hello_res.has_code("CORRUPTED_ZIP_ENTRY"))

	var trailing_junk := _tmp_root.path_join("trailing_junk_deflate.zip")
	_write_empty_deflate_pack_zip(trailing_junk, PackedByteArray([0x03, 0x00, 0xDE, 0xAD, 0xBE, 0xEF]))
	var junk_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([trailing_junk]))
	assert_false(junk_res.ok)
	assert_true(junk_res.has_code("CORRUPTED_ZIP_ENTRY"))

	# 正例：5 字节合法存储空块（BFINAL=1, BTYPE=00, LEN=0, NLEN=0xFFFF）与 7 字节 Z_SYNC_FLUSH 空流必须放行
	var valid_stored_empty := _tmp_root.path_join("valid_stored_empty.zip")
	_write_empty_deflate_pack_zip(valid_stored_empty, PackedByteArray([0x01, 0x00, 0x00, 0xFF, 0xFF]))
	var valid_stored_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([valid_stored_empty]))
	assert_true(valid_stored_res.ok, "合法 5 字节存储空块 DEFLATE 0 字节文件应通过加载")

	var valid_sync_empty := _tmp_root.path_join("valid_sync_empty.zip")
	_write_empty_deflate_pack_zip(valid_sync_empty, PackedByteArray([0x00, 0x00, 0x00, 0xFF, 0xFF, 0x03, 0x00]))
	var valid_sync_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([valid_sync_empty]))
	assert_true(valid_sync_res.ok, "合法 7 字节 Z_SYNC_FLUSH 空流 DEFLATE 0 字节文件应通过加载")


func test_dependency_order_kind_semver_overflow_and_downgrade_are_rejected() -> void:
	var dep_a := _tmp_root.path_join("dep_a")
	_write_text(dep_a.path_join("pack.json"), JSON.stringify({
		"schema_version": 1,
		"id": "pack_a",
		"kind": "datapack",
		"version": "1.0.0",
		"engine_compat": {"min": "0.1.0"},
	}))
	var dep_b := _tmp_root.path_join("dep_b")
	_write_text(dep_b.path_join("pack.json"), JSON.stringify({
		"schema_version": 1,
		"id": "pack_b",
		"kind": "datapack",
		"version": "1.0.0",
		"engine_compat": {"min": "0.1.0"},
		"dependencies": [{"id": "pack_a", "min_version": "1.0.0"}],
	}))

	var loader := PackLoader.new()
	var reversed := loader.load_packs("0.1.0", {}, {}, PackedStringArray([dep_b, dep_a]))
	assert_false(reversed.ok)
	assert_true(reversed.has_code("MISSING_OR_OUT_OF_ORDER_DEPENDENCY"))

	var ok_order := loader.load_packs("0.1.0", {}, {}, PackedStringArray([dep_a, dep_b]))
	assert_true(ok_order.ok)

	var bad_engine := loader.load_packs("0.0.9", {}, {}, PackedStringArray([dep_a]))
	assert_false(bad_engine.ok)
	assert_true(bad_engine.has_code("ENGINE_VERSION_INCOMPATIBLE"))

	# semver 32 位溢出绕过必须被拒绝
	var overflow_dir := _tmp_root.path_join("ver_overflow")
	_write_text(overflow_dir.path_join("pack.json"), JSON.stringify({
		"schema_version": 1,
		"id": "over_pack",
		"kind": "datapack",
		"version": "1.0.0",
		"engine_compat": {"min": "2147483648.0.0"},
	}))
	var over_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([overflow_dir]))
	assert_false(over_res.ok)
	assert_true(over_res.has_code("INVALID_ENGINE_COMPAT"))

	# compatible_from_versions 禁止声明大于等于自身版本的逆向降级
	var downgrade_dir := _tmp_root.path_join("ver_downgrade")
	_write_text(downgrade_dir.path_join("pack.json"), JSON.stringify({
		"schema_version": 1,
		"id": "down_pack",
		"kind": "datapack",
		"version": "1.0.0",
		"engine_compat": {"min": "0.1.0"},
		"compatible_from_versions": ["2.0.0"],
	}))
	var down_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([downgrade_dir]))
	assert_false(down_res.ok)
	assert_true(down_res.has_code("INVALID_COMPAT_VERSIONS"))

	# datapack 禁止依赖 resourcepack
	var rp_dir := _tmp_root.path_join("rp_dep")
	_write_text(rp_dir.path_join("pack.json"), JSON.stringify({
		"schema_version": 1,
		"id": "skin_pack",
		"kind": "resourcepack",
		"version": "1.0.0",
		"engine_compat": {"min": "0.1.0"},
	}))
	var dp_dep_rp := _tmp_root.path_join("dp_dep_rp")
	_write_text(dp_dep_rp.path_join("pack.json"), JSON.stringify({
		"schema_version": 1,
		"id": "bad_dp",
		"kind": "datapack",
		"version": "1.0.0",
		"engine_compat": {"min": "0.1.0"},
		"dependencies": [{"id": "skin_pack", "min_version": "1.0.0"}],
	}))
	var bad_dep_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([rp_dir, dp_dep_rp]))
	assert_false(bad_dep_res.ok)
	assert_true(bad_dep_res.has_code("INVALID_DEPENDENCY_KIND"))


func test_get_resource_bytes_dedup_override_immutability_and_zero_source_retention() -> void:
	var bytes_a := PackedByteArray([0x89, 0x50, 0x4E, 0x47, 0x01, 0x02, 0x03, 0x04])
	var bytes_b := PackedByteArray([0x89, 0x50, 0x4E, 0x47, 0x0A, 0x0B, 0x0C, 0x0D, 0x0E])
	var bytes_unused := PackedByteArray([0xDE, 0xAD, 0xBE, 0xEF])

	var rp_a := _tmp_root.path_join("rp_bytes_a")
	_write_text(rp_a.path_join("pack.json"), JSON.stringify({
		"schema_version": 1,
		"id": "rp_a",
		"kind": "resourcepack",
		"version": "1.0.0",
		"engine_compat": {"min": "0.1.0"},
		"overrides": ["base:tileset/village"],
	}))
	_write_text(rp_a.path_join("resources.json"), JSON.stringify({
		"base:tileset/village": "assets/shared.png",
		"rp_a:alias_1": "assets/shared.png",
		"rp_a:alias_2": "assets/shared.png",
	}))
	DirAccess.make_dir_recursive_absolute(rp_a.path_join("assets"))
	var fa := FileAccess.open(rp_a.path_join("assets/shared.png"), FileAccess.WRITE)
	fa.store_buffer(bytes_a)
	fa.close()
	var fu := FileAccess.open(rp_a.path_join("assets/unreferenced.png"), FileAccess.WRITE)
	fu.store_buffer(bytes_unused)
	fu.close()

	var rp_b_zip := _tmp_root.path_join("rp_bytes_b.zip")
	_build_zip_bytes(rp_b_zip, {
		"pack.json": JSON.stringify({
			"schema_version": 1,
			"id": "rp_b",
			"kind": "resourcepack",
			"version": "1.0.0",
			"engine_compat": {"min": "0.1.0"},
			"overrides": ["base:tileset/village"],
		}).to_utf8_buffer(),
		"resources.json": JSON.stringify({
			"base:tileset/village": "assets/override.png",
			"rp_b:banner": "assets/override.png",
		}).to_utf8_buffer(),
		"assets/override.png": bytes_b,
	})

	var base_resources := {
		"base:tileset/village": {"id": "base:tileset/village", "asset_path": "assets/base_village.png"},
		"base:unreplaced": {"id": "base:unreplaced", "asset_path": "assets/base_unreplaced.png"},
	}
	var loader := PackLoader.new()
	var res := loader.load_packs(
		"0.1.0",
		{},
		base_resources,
		PackedStringArray([rp_a, rp_b_zip]),
		[],
		["base:tileset/village"]
	)
	assert_true(res.ok, "目录与 ZIP 资源包合并应成功：" + str(res.diagnostics))
	var reg := res.registry

	# 1. 后加载的 ZIP 包胜出覆盖 base:tileset/village，且目录包自有别名仍可读取原字节
	assert_eq(reg.get_resource_owner("base:tileset/village"), "rp_b")
	assert_eq(reg.get_resource_bytes("base:tileset/village"), bytes_b, "覆盖后应返回后加载 ZIP 包字节")
	assert_eq(reg.get_resource_bytes("rp_b:banner"), bytes_b, "同包别名应返回相同字节")
	assert_eq(reg.get_resource_bytes("rp_a:alias_1"), bytes_a, "未覆盖的自有资源仍可读取目录包字节")
	assert_eq(reg.get_resource_bytes("rp_a:alias_2"), bytes_a, "同内容别名应可读取目录包字节")

	# 2. 基础未替换条目与不存在 ID 返回空 PackedByteArray
	assert_eq(reg.get_resource_bytes("base:unreplaced"), PackedByteArray())
	assert_eq(reg.get_resource_bytes("missing:id"), PackedByteArray())

	# 3. 拷贝不可变性：外部篡改返回字节不得污染 ContentRegistry 内部池
	var mutated := reg.get_resource_bytes("base:tileset/village")
	mutated[0] = 0x00
	assert_eq(reg.get_resource_bytes("base:tileset/village"), bytes_b, "修改返回副本不得污染内部字节池")

	# 4. 仅保留 2 份去重后的最终胜出字节块（bytes_a 与 bytes_b），未引用资产不常驻
	var internal_blobs: Dictionary = reg.get("_resource_blobs")
	assert_eq(internal_blobs.size(), 2, "4 个资源 ID 指向 2 份不同内容，内部去重池应严格为 2 块")


func test_pack_loader_diagnostics_attach_source_labels_and_distinguish_dep_errors() -> void:
	var loader := PackLoader.new()

	# 1. 多包中混入缺少 pack.json 的 ZIP：即使尚未解析出 pack_id，也必须通过 source_label 定位到具体文件名且不泄露宿主绝对路径
	var good_zip := _tmp_root.path_join("good_pack.zip")
	_build_zip(good_zip, {
		"pack.json": JSON.stringify({
			"schema_version": 1,
			"id": "good_pack",
			"kind": "datapack",
			"version": "1.0.0",
			"engine_compat": {"min": "0.1.0"},
		}),
	})
	var bad_zip := _tmp_root.path_join("broken_no_manifest.zip")
	_build_zip(bad_zip, {"README.txt": "missing pack.json"})
	var missing_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([good_zip, bad_zip]))
	assert_false(missing_res.ok)
	assert_true(missing_res.has_code("MISSING_MANIFEST"))
	assert_eq(missing_res.diagnostics.size(), 1)
	assert_eq(String(missing_res.diagnostics[0].get("pack_id", "")), "")
	assert_eq(String(missing_res.diagnostics[0].get("source_label", "")), "broken_no_manifest.zip", "缺 pack.json 诊断必须标明故障文件名")
	assert_eq(int(missing_res.diagnostics[0].get("source_index", -1)), 1)
	assert_false(String(missing_res.diagnostics[0].get("message", "")).contains(_tmp_root), "诊断消息不应无必要暴露宿主绝对路径")

	# 2. 不存在的路径同样仅返回安全文件名作为 source_label，不泄露完整宿主路径
	var not_found_path := _tmp_root.path_join("ghost_pack.zip")
	var nf_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([not_found_path]))
	assert_false(nf_res.ok)
	assert_true(nf_res.has_code("PACK_SOURCE_NOT_FOUND"))
	assert_eq(String(nf_res.diagnostics[0].get("source_label", "")), "ghost_pack.zip")
	assert_false(String(nf_res.diagnostics[0].get("message", "")).contains(_tmp_root))

	# 3. 依赖顺序颠倒 vs 依赖缺失：同样保持原错误码并附带 source_label，文案区分「顺序排在后面」与「缺少必需前置包」
	var child_zip := _tmp_root.path_join("child_addon.zip")
	_build_zip(child_zip, {
		"pack.json": JSON.stringify({
			"schema_version": 1,
			"id": "child_addon",
			"kind": "datapack",
			"version": "1.0.0",
			"engine_compat": {"min": "0.1.0"},
			"dependencies": [{"id": "good_pack", "min_version": "1.0.0"}],
		}),
	})
	var order_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([child_zip, good_zip]))
	assert_false(order_res.ok)
	assert_true(order_res.has_code("MISSING_OR_OUT_OF_ORDER_DEPENDENCY"))
	assert_eq(String(order_res.diagnostics[0].get("pack_id", "")), "child_addon")
	assert_eq(String(order_res.diagnostics[0].get("source_label", "")), "child_addon.zip")
	assert_true(String(order_res.diagnostics[0].get("message", "")).contains("排在其之后"), "依赖已安装但顺序错误时应明确提示调序")

	var absent_dep_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([child_zip]))
	assert_false(absent_dep_res.ok)
	assert_true(absent_dep_res.has_code("MISSING_OR_OUT_OF_ORDER_DEPENDENCY"))
	assert_eq(String(absent_dep_res.diagnostics[0].get("source_label", "")), "child_addon.zip")
	assert_true(String(absent_dep_res.diagnostics[0].get("message", "")).contains("缺少必需的前置包"), "前置包未安装时应明确提示缺失")

	# 4. 重复包 ID 冲突提示两个来源文件名
	var good_dup_zip := _tmp_root.path_join("good_pack_copy.zip")
	_build_zip(good_dup_zip, {
		"pack.json": JSON.stringify({
			"schema_version": 1,
			"id": "good_pack",
			"kind": "datapack",
			"version": "1.0.0",
			"engine_compat": {"min": "0.1.0"},
		}),
	})
	var dup_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([good_zip, good_dup_zip]))
	assert_false(dup_res.ok)
	assert_true(dup_res.has_code("DUPLICATE_PACK_ID"))
	assert_eq(String(dup_res.diagnostics[0].get("source_label", "")), "good_pack_copy.zip")
	assert_true(String(dup_res.diagnostics[0].get("message", "")).contains("good_pack.zip"))
	assert_true(String(dup_res.diagnostics[0].get("message", "")).contains("good_pack_copy.zip"))

	# 5. 带尾斜杠目录路径仍保留真实目录名作为 source_label（不退化为 "directory"）
	var trail_dir := _tmp_root.path_join("trailing_bad_dir")
	_write_text(trail_dir.path_join("notes.txt"), "missing pack json")
	var trail_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([trail_dir + "/"]))
	assert_false(trail_res.ok)
	assert_true(trail_res.has_code("MISSING_MANIFEST"))
	assert_eq(String(trail_res.diagnostics[0].get("source_label", "")), "trailing_bad_dir")

	# 6. 玩法包误依赖排在后面的资源包 -> 一步直接报告 INVALID_DEPENDENCY_KIND（不误导玩家先调序）
	var dp_dep_rp_zip := _tmp_root.path_join("dp_needs_rp.zip")
	_build_zip(dp_dep_rp_zip, {
		"pack.json": JSON.stringify({
			"schema_version": 1,
			"id": "dp_needs_rp",
			"kind": "datapack",
			"version": "1.0.0",
			"engine_compat": {"min": "0.1.0"},
			"dependencies": [{"id": "later_rp", "min_version": "1.0.0"}],
		}),
	})
	var later_rp_zip := _tmp_root.path_join("later_rp.zip")
	_build_zip(later_rp_zip, {
		"pack.json": JSON.stringify({
			"schema_version": 1,
			"id": "later_rp",
			"kind": "resourcepack",
			"version": "1.0.0",
			"engine_compat": {"min": "0.1.0"},
		}),
		"resources.json": "{}",
	})
	var kind_res := loader.load_packs("0.1.0", {}, {}, PackedStringArray([dp_dep_rp_zip, later_rp_zip]))
	assert_false(kind_res.ok)
	assert_true(kind_res.has_code("INVALID_DEPENDENCY_KIND"))
	assert_eq(String(kind_res.diagnostics[0].get("source_label", "")), "dp_needs_rp.zip")
	assert_true(String(kind_res.diagnostics[0].get("message", "")).contains("later_rp.zip"))


func _write_text(abs_path: String, content: String) -> void:
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	var f := FileAccess.open(abs_path, FileAccess.WRITE)
	assert_ne(f, null)
	f.store_string(content)
	f.close()


func _build_zip(abs_zip_path: String, entries: Dictionary) -> void:
	var byte_entries: Dictionary = {}
	for rel in entries:
		byte_entries[rel] = String(entries[rel]).to_utf8_buffer()
	_build_zip_bytes(abs_zip_path, byte_entries)


func _build_zip_bytes(abs_zip_path: String, entries: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(abs_zip_path.get_base_dir())
	var packer := ZIPPacker.new()
	assert_error_code(packer.open(abs_zip_path), OK)
	for rel in entries:
		assert_error_code(packer.start_file(String(rel)), OK)
		assert_error_code(packer.write_file(entries[rel]), OK)
		assert_error_code(packer.close_file(), OK)
	assert_error_code(packer.close(), OK)


func _write_overlapping_zip_fixture(abs_zip_path: String) -> void:
	# 构造两条通过 lh_extra 包裹共享同一段载荷的 STORE 条目，验证重叠区间拦截
	var name1 := "assets/a.png".to_utf8_buffer()
	var name2 := "assets/b.png".to_utf8_buffer()
	var payload := "HELLO".to_utf8_buffer()
	var crc := 0x3610a686 # CRC32("HELLO")

	var lfh2_len := 30 + name2.size()
	var extra1_len := 4 + lfh2_len
	var out := PackedByteArray()

	# LFH 1（offset 0）+ name1 + TLV extra 头（包裹紧随其后的 LFH 2）
	var off1 := 0
	out.append_array(_zip_lfh(0, crc, payload.size(), payload.size(), name1.size(), extra1_len))
	out.append_array(name1)
	out.append_array(_u16_le(0x5555))
	out.append_array(_u16_le(lfh2_len))

	# LFH 2（嵌套位于 LFH 1 的 extra 区域内部）+ name2 + 共享 payload
	var off2 := out.size()
	out.append_array(_zip_lfh(0, crc, payload.size(), payload.size(), name2.size(), 0))
	out.append_array(name2)
	out.append_array(payload)

	var cd_off := out.size()
	out.append_array(_zip_cdh(0, crc, payload.size(), payload.size(), name1.size(), off1))
	out.append_array(name1)
	out.append_array(_zip_cdh(0, crc, payload.size(), payload.size(), name2.size(), off2))
	out.append_array(name2)
	var cd_size := out.size() - cd_off
	out.append_array(_zip_eocd(2, cd_size, cd_off))

	DirAccess.make_dir_recursive_absolute(abs_zip_path.get_base_dir())
	var f := FileAccess.open(abs_zip_path, FileAccess.WRITE)
	assert_ne(f, null)
	f.store_buffer(out)
	f.close()


func _write_empty_deflate_pack_zip(abs_zip_path: String, empty_deflate_payload: PackedByteArray) -> void:
	# 构造包含合法 pack.json（STORE）与指定 0 字节 DEFLATE 载荷 assets/empty.png 的资源包 .zip
	var manifest_name := "pack.json".to_utf8_buffer()
	var manifest_bytes := JSON.stringify({
		"schema_version": 1,
		"id": "empty_deflate_pack",
		"kind": "resourcepack",
		"version": "1.0.0",
		"engine_compat": {"min": "0.1.0"},
	}).to_utf8_buffer()
	var manifest_crc := _crc32(manifest_bytes)

	var empty_name := "assets/empty.png".to_utf8_buffer()
	var out := PackedByteArray()

	var off1 := 0
	out.append_array(_zip_lfh(0, manifest_crc, manifest_bytes.size(), manifest_bytes.size(), manifest_name.size(), 0))
	out.append_array(manifest_name)
	out.append_array(manifest_bytes)

	var off2 := out.size()
	out.append_array(_zip_lfh(8, 0, empty_deflate_payload.size(), 0, empty_name.size(), 0))
	out.append_array(empty_name)
	out.append_array(empty_deflate_payload)

	var cd_off := out.size()
	out.append_array(_zip_cdh(0, manifest_crc, manifest_bytes.size(), manifest_bytes.size(), manifest_name.size(), off1))
	out.append_array(manifest_name)
	out.append_array(_zip_cdh(8, 0, empty_deflate_payload.size(), 0, empty_name.size(), off2))
	out.append_array(empty_name)
	var cd_size := out.size() - cd_off
	out.append_array(_zip_eocd(2, cd_size, cd_off))

	DirAccess.make_dir_recursive_absolute(abs_zip_path.get_base_dir())
	var f := FileAccess.open(abs_zip_path, FileAccess.WRITE)
	assert_ne(f, null)
	f.store_buffer(out)
	f.close()


func _crc32(data: PackedByteArray) -> int:
	var crc := 0xFFFFFFFF
	for b in data:
		crc ^= int(b)
		for _bit in range(8):
			if (crc & 1) != 0:
				crc = ((crc >> 1) & 0x7FFFFFFF) ^ 0xEDB88320
			else:
				crc = (crc >> 1) & 0x7FFFFFFF
	return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF


func _zip_lfh(method: int, crc: int, comp_sz: int, uncomp_sz: int, name_len: int, extra_len: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.append_array(_u32_le(0x04034b50))
	b.append_array(_u16_le(20))
	b.append_array(_u16_le(0))
	b.append_array(_u16_le(method))
	b.append_array(_u16_le(0))
	b.append_array(_u16_le(0))
	b.append_array(_u32_le(crc))
	b.append_array(_u32_le(comp_sz))
	b.append_array(_u32_le(uncomp_sz))
	b.append_array(_u16_le(name_len))
	b.append_array(_u16_le(extra_len))
	return b


func _zip_cdh(method: int, crc: int, comp_sz: int, uncomp_sz: int, name_len: int, local_off: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.append_array(_u32_le(0x02014b50))
	b.append_array(_u16_le(20))
	b.append_array(_u16_le(20))
	b.append_array(_u16_le(0))
	b.append_array(_u16_le(method))
	b.append_array(_u16_le(0))
	b.append_array(_u16_le(0))
	b.append_array(_u32_le(crc))
	b.append_array(_u32_le(comp_sz))
	b.append_array(_u32_le(uncomp_sz))
	b.append_array(_u16_le(name_len))
	b.append_array(_u16_le(0))
	b.append_array(_u16_le(0))
	b.append_array(_u16_le(0))
	b.append_array(_u16_le(0))
	b.append_array(_u32_le(0))
	b.append_array(_u32_le(local_off))
	return b


func _zip_eocd(count: int, cd_size: int, cd_off: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.append_array(_u32_le(0x06054b50))
	b.append_array(_u16_le(0))
	b.append_array(_u16_le(0))
	b.append_array(_u16_le(count))
	b.append_array(_u16_le(count))
	b.append_array(_u32_le(cd_size))
	b.append_array(_u32_le(cd_off))
	b.append_array(_u16_le(0))
	return b


func _u16_le(v: int) -> PackedByteArray:
	return PackedByteArray([v & 0xFF, (v >> 8) & 0xFF])


func _u32_le(v: int) -> PackedByteArray:
	return PackedByteArray([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF])


func _remove_tree(abs_dir: String) -> void:
	var dir := DirAccess.open(abs_dir)
	if dir == null:
		return
	dir.include_navigational = false
	dir.include_hidden = true
	if dir.list_dir_begin() != OK:
		return
	var entries: Array[String] = []
	while true:
		var name := dir.get_next()
		if name.is_empty():
			break
		entries.append(name)
	dir.list_dir_end()
	for name in entries:
		var full := abs_dir.path_join(name)
		if DirAccess.dir_exists_absolute(full):
			_remove_tree(full)
		else:
			DirAccess.remove_absolute(full)
	DirAccess.remove_absolute(abs_dir)
