# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## L1 存档仓库（JSON 信封、SHA-256 防损、原子备份、版本迁移、玩家包兼容与跨语言存储后端）契约测试。

class DuckMemoryStorage:
	extends RefCounted
	## 模拟不继承 SaveStorageContract 的跨语言 RefCounted 存储后端。

	var store: Dictionary = {}
	var fail_next_read_error: Error = OK
	var read_log: Array[String] = []

	func read_bytes(key: String) -> Dictionary:
		read_log.append(key)
		if fail_next_read_error != OK:
			var err := fail_next_read_error
			fail_next_read_error = OK
			return {"error": err, "bytes": PackedByteArray()}
		if not SaveStorageContract.is_safe_key(key):
			return {"error": ERR_INVALID_PARAMETER, "bytes": PackedByteArray()}
		if not store.has(key):
			return {"error": ERR_FILE_NOT_FOUND, "bytes": PackedByteArray()}
		return {"error": OK, "bytes": (store[key] as PackedByteArray).duplicate()}

	func write_bytes_atomic(key: String, data: PackedByteArray) -> Error:
		if not SaveStorageContract.is_safe_key(key):
			return ERR_INVALID_PARAMETER
		store[key] = data.duplicate()
		return OK

	func exists(key: String) -> bool:
		return SaveStorageContract.is_safe_key(key) and store.has(key)

	func remove(key: String) -> Error:
		if not SaveStorageContract.is_safe_key(key):
			return ERR_INVALID_PARAMETER
		if not store.has(key):
			return ERR_DOES_NOT_EXIST
		store.erase(key)
		return OK

	func list_keys(prefix: String = "") -> PackedStringArray:
		var out: Array[String] = []
		for k in store:
			var ks := String(k)
			if prefix.is_empty() or ks.begins_with(prefix):
				out.append(ks)
		out.sort()
		return PackedStringArray(out)


class BrokenDuckStorage:
	extends RefCounted
	## 模拟返回异常类型的跨语言故障后端，验证严格防御不把字符串误判为 OK 或 true。

	func read_bytes(_key: String) -> Dictionary:
		return {"error": "disk_err", "bytes": PackedByteArray()}

	func write_bytes_atomic(_key: String, _data: PackedByteArray) -> Error:
		return OK

	func exists(_key: String) -> Variant:
		return "false"

	func remove(_key: String) -> Error:
		return OK

	func list_keys(_prefix: String = "") -> PackedStringArray:
		return PackedStringArray()


class BadTypedStorage:
	extends RefCounted
	## 模拟参数类型与 SaveStorageContract 契约不符的错误外部实现。

	func read_bytes(_bad_key: int) -> Dictionary:
		return {"error": OK, "bytes": PackedByteArray()}

	func write_bytes_atomic(_key: String, _data: PackedByteArray) -> Error:
		return OK

	func exists(_key: String) -> bool:
		return false

	func remove(_key: String) -> Error:
		return OK

	func list_keys(_prefix: String = "") -> PackedStringArray:
		return PackedStringArray()


class BadListArgsStorage:
	extends RefCounted
	## list_keys 缺少默认值导致不支持 0 参调用，必须被 is_valid_backend 拒绝。

	func read_bytes(_key: String) -> Dictionary:
		return {"error": OK, "bytes": PackedByteArray()}

	func write_bytes_atomic(_key: String, _data: PackedByteArray) -> Error:
		return OK

	func exists(_key: String) -> bool:
		return false

	func remove(_key: String) -> Error:
		return OK

	func list_keys(_required_prefix: String) -> PackedStringArray:
		return PackedStringArray()


var _tmp_root: String = ""
var _host: EngineHost = null


func before_each() -> void:
	_tmp_root = ProjectSettings.globalize_path(
		"user://test_saves_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	)
	DirAccess.make_dir_recursive_absolute(_tmp_root)
	_host = EngineHost.new()


func after_each() -> void:
	if is_instance_valid(_host):
		_host.free()
		_host = null
	if not _tmp_root.is_empty():
		_remove_tree(_tmp_root)
		_tmp_root = ""


func test_local_storage_backup_corruption_protection_and_meta_separation() -> void:
	var local_storage := LocalFileSaveStorage.new(_tmp_root.path_join("saves"))
	var duck_storage := DuckMemoryStorage.new()
	assert_true(SaveStorageContract.is_valid_backend(local_storage))
	assert_true(SaveStorageContract.is_valid_backend(duck_storage))
	assert_false(SaveStorageContract.is_valid_backend(RefCounted.new()))
	assert_false(SaveStorageContract.is_valid_backend(BadTypedStorage.new()), "参数类型不符必须拒绝")
	assert_false(SaveStorageContract.is_valid_backend(BadListArgsStorage.new()), "list_keys 不支持 0 参调用必须拒绝")
	assert_false(SaveStorageContract.is_safe_key("../escape.json"))
	assert_false(SaveStorageContract.is_safe_key("slots\\a.json"))
	assert_false(SaveStorageContract.is_safe_key(".hidden.json"))
	assert_false(SaveStorageContract.is_safe_key("slots/trailing."))
	assert_false(SaveStorageContract.is_safe_key("slots/NUL.json"))
	assert_false(SaveStorageContract.is_safe_key("COM1/data.json"))
	assert_true(LocalFileSaveStorage.new("user://").is_configured(), "user:// 虚拟根路径必须保持合法")
	assert_false(LocalFileSaveStorage.new("/").is_configured(), "文件系统根目录 / 不得作为存档目录")
	assert_false(LocalFileSaveStorage.new("\\").is_configured(), "反斜杠根目录不得作为存档目录")
	assert_false(LocalFileSaveStorage.new("C:/").is_configured(), "Windows 盘符根目录 C:/ 不得作为存档目录")
	assert_false(LocalFileSaveStorage.new("C:\\").is_configured(), "Windows 盘符根目录 C:\\ 不得作为存档目录")
	assert_false(LocalFileSaveStorage.new("C://").is_configured(), "Windows 盘符多斜杠根 C:// 不得作为存档目录")
	assert_false(LocalFileSaveStorage.new("C:\\\\").is_configured(), "Windows 盘符多反斜杠根 C:\\\\ 不得作为存档目录")
	assert_false(LocalFileSaveStorage.new("C:///").is_configured(), "Windows 盘符三斜杠根 C:/// 不得作为存档目录")
	assert_false(LocalFileSaveStorage.new(":/").is_configured(), "非法路径 :/ 不得作为存档目录")
	assert_false(LocalFileSaveStorage.new("://").is_configured(), "空协议头 :// 不得作为存档目录")
	assert_false(LocalFileSaveStorage.new("123://saves").is_configured(), "带子路径的非法协议头不得作为存档目录")
	assert_false(LocalFileSaveStorage.new("1://").is_configured(), "单数字协议头 1:// 不得放行")
	assert_false(LocalFileSaveStorage.new("1:///").is_configured(), "单数字多斜杠协议头 1:/// 不得放行")
	assert_false(LocalFileSaveStorage.new("user:/").is_configured(), "单斜杠伪协议头 user:/ 不得放行")
	assert_false(LocalFileSaveStorage.new("123:/").is_configured(), "单斜杠数字伪协议头 123:/ 不得放行")
	assert_false(LocalFileSaveStorage.new("C:saves").is_configured(), "Windows 盘符相对路径 C:saves 不得放行")
	assert_false(LocalFileSaveStorage.new("/.").is_configured(), "指向根目录的 /. 不得放行")
	assert_false(LocalFileSaveStorage.new("/tmp/..").is_configured(), "含 .. 跳段的路径不得放行")
	assert_false(LocalFileSaveStorage.new("C:/.").is_configured(), "指向盘符根目录的 C:/. 不得放行")
	assert_false(LocalFileSaveStorage.new("user://..").is_configured(), "逃逸 user:// 沙箱的跳段路径不得放行")
	assert_false(LocalFileSaveStorage.new("USER://").is_configured(), "大写 USER:// 在 Godot 中不映射用户目录，不得放行")
	assert_false(LocalFileSaveStorage.new("USER://saves").is_configured(), "大写 USER://saves 不得放行")
	assert_false(LocalFileSaveStorage.new("res://").is_configured(), "导出构建只读的 res:// 不得作为存档目录")
	assert_false(LocalFileSaveStorage.new("file:///").is_configured(), "非 Godot 虚拟协议 file:/// 不得放行")
	assert_false(LocalFileSaveStorage.new("http://example.com").is_configured(), "网络协议 http:// 不得作为本地存档目录")
	assert_false(LocalFileSaveStorage.new("uid://abc").is_configured(), "资源 UID 协议 uid:// 不得作为本地存档目录")
	assert_false(LocalFileSaveStorage.new("C:/   /").is_configured(), "尾斜杠包裹纯空白段不得绕过盘符根保护")
	assert_false(LocalFileSaveStorage.new("C:/. /").is_configured(), "尾随空格点段不得绕过根目录保护")
	assert_false(LocalFileSaveStorage.new("C:/...").is_configured(), "尾随点折叠段不得放行")
	assert_false(LocalFileSaveStorage.new("user://.. /").is_configured(), "尾随空格跳段不得逃逸 user:// 沙箱")
	assert_false(LocalFileSaveStorage.new("//server/share").is_configured(), "UNC 网络共享路径不得放行")
	assert_false(LocalFileSaveStorage.new("\\\\server\\share").is_configured(), "Windows 反斜杠 UNC 路径不得放行")
	assert_false(LocalFileSaveStorage.new("\\\\?\\GlobalRoot").is_configured(), "Windows 设备命名空间路径不得放行")
	assert_false(LocalFileSaveStorage.new("saves").is_configured(), "裸相对路径 saves 不得放行")
	assert_false(LocalFileSaveStorage.new("user/saves").is_configured(), "漏写协议分隔符的相对路径 user/saves 不得放行")
	assert_false(LocalFileSaveStorage.new("~/saves").is_configured(), "未展开的 ~/saves 相对路径不得放行")
	assert_false(LocalFileSaveStorage.new(".local").is_configured(), "裸相对隐藏路径 .local 不得放行")
	assert_true(LocalFileSaveStorage.new("user://saves").is_configured(), "合法 user:// 子路径必须放行")
	assert_true(LocalFileSaveStorage.new("/tmp/.local/saves").is_configured(), "合法前导点目录段（如 .local）必须放行")
	assert_true(LocalFileSaveStorage.new("C:/Users/Player One/Saves").is_configured(), "合法段内空格目录必须放行")
	assert_true(LocalFileSaveStorage.new("C:/saves").is_configured(), "合法 Windows 子目录 C:/saves 必须放行")
	assert_true(LocalFileSaveStorage.new("C:\\saves").is_configured(), "合法 Windows 反斜杠子目录 C:\\saves 必须放行")

	var choices := ImplementationSet.new(local_storage)
	assert_error_code(choices.add(&"duck_mem", duck_storage), OK)
	assert_error_code(choices.add(&"broken_duck", BrokenDuckStorage.new()), OK)
	assert_error_code(_host.start([choices]), OK)

	var registry := _build_empty_registry()
	var repo := SaveRepository.new(choices, 1, 1)
	var world := WorldState.new()
	var catalog := ActionCatalog.new()
	catalog.register_builtin_actions()
	var quests := _build_sample_quests(world, catalog)

	# 1. 保存第一版槽位进度
	assert_error_code(world.set_flag("chapter", 1), OK)
	assert_error_code(world.add_item("base:potion", 2), OK)
	var s1 := repo.save_slot("slot_1", world, quests, registry)
	assert_true(s1.ok)

	# 2. 更新进度并再次保存，旧主档自动轮转为 .bak
	assert_error_code(world.set_flag("chapter", 2), OK)
	assert_true(bool(quests.dispatch_event("start_quest")["ok"]))
	var s2 := repo.save_slot("slot_1", world, quests, registry)
	assert_true(s2.ok)
	assert_true(repo.has_valid_slot_backup("slot_1"))

	# 3. 破坏主档文件内容：读档应报错 CORRUPTED_PRIMARY、保留被损原件且不改内存状态
	var primary_path := _tmp_root.path_join("saves/slots/slot_1.json")
	var corrupted_text := "{\"corrupted\": true"
	_write_text(primary_path, corrupted_text)

	var probe_world := WorldState.new()
	assert_error_code(probe_world.set_flag("untouched", true), OK)
	var probe_quests := _build_sample_quests(probe_world, catalog)
	var load_corrupt := repo.load_slot("slot_1", probe_world, probe_quests, registry)
	assert_false(load_corrupt.ok)
	assert_eq(load_corrupt.code, SaveOperationResult.CODE_CORRUPTED_PRIMARY)
	assert_true(load_corrupt.backup_available)
	assert_eq(_read_text(primary_path), corrupted_text, "损坏主档原件必须保留")
	assert_eq(probe_world.get_flag("untouched"), true, "读档失败不得修改内存状态")

	# 4. 显式从备份恢复第一版健康存档
	var load_bak := repo.load_slot_from_backup("slot_1", probe_world, probe_quests, registry)
	assert_true(load_bak.ok)
	assert_eq(probe_world.get_flag("chapter"), 1)
	assert_eq(probe_world.get_item_count("base:potion"), 2)
	assert_eq(probe_quests.get_stage("base:intro"), "idle")

	# 5. 跨周目 MetaProfile 独立分存且支持跨语言 duck_mem 后端；读旧档遇 I/O 失败必须中止覆写
	var meta := MetaProfile.new()
	assert_error_code(meta.unlock_ending("neutral"), OK)
	assert_error_code(meta.increment_counter("clears", 1), OK)
	assert_true(repo.save_meta_profile(meta, &"duck_mem").ok)
	var prev_meta_bytes: PackedByteArray = (duck_storage.store["meta_profile.json"] as PackedByteArray).duplicate()
	duck_storage.fail_next_read_error = ERR_FILE_CANT_READ
	var io_abort := repo.save_meta_profile(meta, &"duck_mem")
	assert_false(io_abort.ok)
	assert_eq(io_abort.code, SaveOperationResult.CODE_IO_ERROR)
	assert_eq(duck_storage.store["meta_profile.json"], prev_meta_bytes, "读旧档遇 I/O 异常不得覆写原档")

	var loaded_meta := MetaProfile.new()
	assert_true(repo.load_meta_profile(loaded_meta, null, &"duck_mem").ok)
	assert_true(loaded_meta.has_ending("neutral"))
	assert_eq(loaded_meta.get_counter("clears"), 1)

	# 6. 故障 duck-type 后端返回非 bool 的 exists 在读档与写档均必须 Fail-Closed 报 CODE_IO_ERROR
	var broken_load := repo.load_meta_profile(loaded_meta, null, &"broken_duck")
	assert_false(broken_load.ok)
	assert_eq(broken_load.code, SaveOperationResult.CODE_IO_ERROR)
	var broken_save := repo.save_meta_profile(meta, &"broken_duck")
	assert_false(broken_save.ok)
	assert_eq(broken_save.code, SaveOperationResult.CODE_IO_ERROR)

	# 7. Windows 保留设备名槽位（CON / NUL）必须拒绝
	var reserved_slot := repo.save_slot("CON", world, quests, registry)
	assert_false(reserved_slot.ok)
	assert_eq(reserved_slot.code, SaveOperationResult.CODE_INVALID_PARAMETER)

	# 8. 近整数浮点（累加 0.1*10、1.0+1e-15、-0.0）与常规浮点存盘后必须无损通过 SHA-256 校验读回
	var near_one := 0.0
	for _i in range(10):
		near_one += 0.1
	var float_world := WorldState.new()
	assert_error_code(float_world.set_flag("f_sum", near_one), OK)
	assert_error_code(float_world.set_flag("f_eps", 1.0 + 1e-15), OK)
	assert_error_code(float_world.set_flag("f_neg_zero", -0.0), OK)
	assert_error_code(float_world.set_flag("f_frac", 123.456), OK)
	assert_error_code(float_world.set_flag("f_large", 1e20), OK)
	var float_quests := _build_sample_quests(float_world, catalog)
	assert_true(repo.save_slot("floats", float_world, float_quests, registry, &"duck_mem").ok)
	# 二次保存生成 .bak 后执行健康读档，必须仅读取主档而完全不读取 .bak（惰性备份探测）
	assert_true(repo.save_slot("floats", float_world, float_quests, registry, &"duck_mem").ok)
	duck_storage.read_log.clear()
	var float_loaded := WorldState.new()
	var float_q_loaded := _build_sample_quests(float_loaded, catalog)
	var load_float_res := repo.load_slot("floats", float_loaded, float_q_loaded, registry, null, &"duck_mem")
	assert_true(load_float_res.ok, "近整数与任意有限浮点往返存档必须通过 SHA-256 校验")
	assert_eq(duck_storage.read_log, ["slots/floats.json"], "健康读档不得无故读取与解析 .bak 备份")
	assert_eq(float_loaded.get_flag("f_sum"), 1)
	assert_eq(float_loaded.get_flag("f_neg_zero"), 0)


func test_schema_migration_chain_meta_sections_and_future_version_guard() -> void:
	var mem := DuckMemoryStorage.new()
	var choices := ImplementationSet.new(mem)
	assert_error_code(_host.start([choices]), OK)

	var registry := _build_empty_registry()
	var catalog := ActionCatalog.new()
	catalog.register_builtin_actions()

	# 以 v1 写入旧格式槽位（含游戏自定义段）与跨周目档案（含自定义段）
	var repo_v1 := SaveRepository.new(choices, 1, 1)
	var world_v1 := WorldState.new()
	assert_error_code(world_v1.set_flag("legacy_gold", 50), OK)
	assert_error_code(world_v1.set_custom_section("arena", {"rank": 1}), OK)
	var quests_v1 := _build_sample_quests(world_v1, catalog)
	assert_true(repo_v1.save_slot("mig", world_v1, quests_v1, registry).ok)

	var meta_v1 := MetaProfile.new()
	assert_error_code(meta_v1.set_custom_section("gallery", {"unlocked": 3}), OK)
	assert_true(repo_v1.save_meta_profile(meta_v1).ok)

	# 升级至 v3 仓库，无迁移器应返回 MISSING_MIGRATION
	var repo_v3 := SaveRepository.new(choices, 3, 2)
	var world_v3 := WorldState.new()
	var quests_v3 := _build_sample_quests(world_v3, catalog)
	var no_mig := repo_v3.load_slot("mig", world_v3, quests_v3, registry)
	assert_false(no_mig.ok)
	assert_eq(no_mig.code, SaveOperationResult.CODE_MISSING_MIGRATION)

	# 注册 v1->v2->v3 链式迁移 + 槽位与跨周目自定义段迁移
	var migrator := SaveMigrator.new()
	assert_error_code(migrator.register_step(1, 2, func(payload: Dictionary, ctx: Dictionary) -> Dictionary:
		if String(ctx.get("kind", "")) == "slot":
			var flags: Dictionary = payload["world"]["flags"]
			flags["gold"] = int(flags.get("legacy_gold", 0)) * 2
			flags.erase("legacy_gold")
		return {"ok": true, "payload": payload}
	), OK)
	assert_error_code(migrator.register_section_migrator("arena", 1, 2, func(sec: Dictionary, _ctx: Dictionary) -> Dictionary:
		sec["tier"] = "bronze_" + str(sec.get("rank", 0))
		return {"ok": true, "data": sec}
	), OK)
	assert_error_code(migrator.register_section_migrator("gallery", 1, 2, func(sec: Dictionary, _ctx: Dictionary) -> Dictionary:
		sec["migrated_meta_sec"] = true
		return {"ok": true, "data": sec}
	), OK)
	assert_error_code(migrator.register_step(2, 3, func(payload: Dictionary, _ctx: Dictionary) -> Dictionary:
		payload["world"]["flags"]["migrated_v3"] = true
		return {"ok": true, "payload": payload}
	), OK)

	var mig_ok := repo_v3.load_slot("mig", world_v3, quests_v3, registry, migrator)
	assert_true(mig_ok.ok)
	assert_eq(mig_ok.migrated_from_version, 1)
	assert_eq(mig_ok.migrated_to_version, 3)
	assert_eq(world_v3.get_flag("gold"), 100)
	assert_eq(world_v3.get_flag("migrated_v3"), true)
	assert_eq(String(world_v3.get_custom_section("arena")["tier"]), "bronze_1")

	var meta_v2 := MetaProfile.new()
	var meta_mig_ok := repo_v3.load_meta_profile(meta_v2, migrator)
	assert_true(meta_mig_ok.ok)
	assert_eq(bool(meta_v2.get_custom_section("gallery").get("migrated_meta_sec", false)), true, "MetaProfile 自定义段必须被迁移")

	# 用 v3 写回后，旧版 v1 仓库读取（即便带 pack_rule）应最先返回 UNSUPPORTED_FUTURE_VERSION
	assert_true(repo_v3.save_slot("future", world_v3, quests_v3, registry).ok)
	var pack_rule_called: Array[bool] = []
	migrator.register_pack_rule("should_not_run_on_future", func(_s: Array, _c: Array, p: Dictionary) -> Dictionary:
		pack_rule_called.append(true)
		return {"handled": true, "ok": true, "payload": p}
	)
	var future_res := repo_v1.load_slot("future", world_v1, quests_v1, registry, migrator)
	assert_false(future_res.ok)
	assert_eq(future_res.code, SaveOperationResult.CODE_FUTURE_VERSION)
	assert_true(pack_rule_called.is_empty(), "未来版本存档绝不可先触发 pack_rule")

	# 顶层跨跳 1->3 但扩展段仅注册 1->2 断链时，不得静默跳过，必须返回 MIGRATION_FAILED
	var broken_mig := SaveMigrator.new()
	broken_mig.register_step(1, 3, func(p: Dictionary, _c: Dictionary) -> Dictionary: return {"ok": true, "payload": p})
	broken_mig.register_section_migrator("arena", 1, 2, func(s: Dictionary, _c: Dictionary) -> Dictionary: return {"ok": true, "data": s})
	var gap_res := repo_v3.load_slot("mig", world_v3, quests_v3, registry, broken_mig)
	assert_false(gap_res.ok)
	assert_eq(gap_res.code, SaveOperationResult.CODE_MIGRATION_FAILED)

	# 跨越左边界的扩展段迁移器（注册 1->3，迁移 2->3）不得静默跳过，必须返回 MIGRATION_FAILED
	var repo_v2 := SaveRepository.new(choices, 2, 1)
	var world_v2 := WorldState.new()
	assert_error_code(world_v2.set_custom_section("arena", {"rank": 2}), OK)
	var quests_v2 := _build_sample_quests(world_v2, catalog)
	assert_true(repo_v2.save_slot("mig_v2", world_v2, quests_v2, registry).ok)

	var left_span_mig := SaveMigrator.new()
	left_span_mig.register_step(2, 3, func(p: Dictionary, _c: Dictionary) -> Dictionary: return {"ok": true, "payload": p})
	left_span_mig.register_section_migrator("arena", 1, 3, func(s: Dictionary, _c: Dictionary) -> Dictionary: return {"ok": true, "data": s})
	var left_span_res := repo_v3.load_slot("mig_v2", world_v3, quests_v3, registry, left_span_mig)
	assert_false(left_span_res.ok)
	assert_eq(left_span_res.code, SaveOperationResult.CODE_MIGRATION_FAILED)


func test_datapack_mismatch_protects_save_and_envelope_rejects_extra_keys() -> void:
	var mem := DuckMemoryStorage.new()
	var choices := ImplementationSet.new(mem)
	assert_error_code(_host.start([choices]), OK)

	var pack_a := _tmp_root.path_join("dp_a")
	_write_text(pack_a.path_join("pack.json"), JSON.stringify({
		"schema_version": 1,
		"id": "pack_a",
		"kind": "datapack",
		"version": "1.0.0",
		"engine_compat": {"min": "0.1.0"},
	}))
	var pack_b := _tmp_root.path_join("dp_b")
	_write_text(pack_b.path_join("pack.json"), JSON.stringify({
		"schema_version": 1,
		"id": "pack_b",
		"kind": "datapack",
		"version": "1.0.0",
		"engine_compat": {"min": "0.1.0"},
	}))
	var rp_dir := _tmp_root.path_join("rp_skin")
	_write_text(rp_dir.path_join("pack.json"), JSON.stringify({
		"schema_version": 1,
		"id": "rp_skin",
		"kind": "resourcepack",
		"version": "1.0.0",
		"engine_compat": {"min": "0.1.0"},
	}))

	var loader := PackLoader.new()
	var reg_ab := loader.load_packs("0.1.0", {}, {}, PackedStringArray([pack_a, pack_b])).registry
	var reg_ab_rp := loader.load_packs("0.1.0", {}, {}, PackedStringArray([pack_a, pack_b, rp_dir])).registry
	var reg_a_only := loader.load_packs("0.1.0", {}, {}, PackedStringArray([pack_a])).registry
	var reg_ba := loader.load_packs("0.1.0", {}, {}, PackedStringArray([pack_b, pack_a])).registry

	var repo := SaveRepository.new(choices, 1, 1)
	var catalog := ActionCatalog.new()
	catalog.register_builtin_actions()
	var world := WorldState.new()
	assert_error_code(world.set_flag("with_packs", true), OK)
	var quests := _build_sample_quests(world, catalog)
	assert_true(repo.save_slot("packs", world, quests, reg_ab).ok)
	var original_bytes: PackedByteArray = (mem.store["slots/packs.json"] as PackedByteArray).duplicate()

	# 1. 仅增加 resourcepack 放行
	var w_rp := WorldState.new()
	var q_rp := _build_sample_quests(w_rp, catalog)
	assert_true(repo.load_slot("packs", w_rp, q_rp, reg_ab_rp).ok)
	assert_eq(w_rp.get_flag("with_packs"), true)

	# 2. 缺少 pack_b 阻断并保护原档
	var w_miss := WorldState.new()
	var q_miss := _build_sample_quests(w_miss, catalog)
	var miss_res := repo.load_slot("packs", w_miss, q_miss, reg_a_only)
	assert_false(miss_res.ok)
	assert_eq(miss_res.code, SaveOperationResult.CODE_PACK_MISMATCH)
	assert_eq(miss_res.missing_packs, PackedStringArray(["pack_b"]))
	assert_eq(miss_res.expected_datapacks.size(), 2, "缺包结果必须携带存档记录的有序期望数据包列表")
	assert_true(miss_res.expected_datapacks.is_read_only(), "expected_datapacks 外层数组必须只读")
	assert_true(miss_res.expected_datapacks[0].is_read_only(), "expected_datapacks 内层字典必须只读")
	assert_true(miss_res.expected_datapacks[1].is_read_only(), "expected_datapacks 全部内层字典必须只读")
	var exp0_keys := miss_res.expected_datapacks[0].keys()
	exp0_keys.sort()
	assert_eq(exp0_keys, ["id", "version"], "expected_datapacks 仅允许包含 id 与 version 字段")
	assert_eq(miss_res.expected_datapacks[0], {"id": "pack_a", "version": "1.0.0"})
	assert_eq(miss_res.expected_datapacks[1], {"id": "pack_b", "version": "1.0.0"})
	assert_false(miss_res.expected_datapacks[0].has("content_sha256"), "expected_datapacks 不得暴露内部哈希字段")
	# 动态属性整体赋值与副本修改均不得改写权威恢复信息，且不产生运行错误日志
	miss_res.set("expected_datapacks", [{"id": "tampered", "version": "9.9.9"}])
	var working_copy := miss_res.expected_datapacks.duplicate(true)
	(working_copy[0] as Dictionary)["version"] = "9.9.9"
	working_copy.clear()
	assert_eq(miss_res.expected_datapacks.size(), 2, "外部属性赋值或副本篡改不得影响权威 expected_datapacks")
	assert_eq(miss_res.expected_datapacks[0], {"id": "pack_a", "version": "1.0.0"})
	assert_eq(miss_res.expected_datapacks[1], {"id": "pack_b", "version": "1.0.0"})
	assert_true(SaveOperationResult.success().expected_datapacks.is_read_only(), "成功结果默认空 expected_datapacks 亦须只读")
	assert_eq(mem.store["slots/packs.json"], original_bytes, "缺包时严禁修改原档")

	# 3. 调换 datapack 顺序阻断（PACK_ORDER_MISMATCH）
	var order_res := repo.load_slot("packs", w_miss, q_miss, reg_ba)
	assert_false(order_res.ok)
	assert_eq(order_res.code, SaveOperationResult.CODE_PACK_ORDER_MISMATCH)
	assert_true(order_res.order_changed)
	assert_true(order_res.expected_datapacks.is_read_only(), "改序结果的 expected_datapacks 外层数组必须只读")
	assert_true(order_res.expected_datapacks[0].is_read_only(), "改序结果的 expected_datapacks 内层字典必须只读")
	assert_eq(order_res.expected_datapacks.size(), 2)
	assert_eq(order_res.expected_datapacks[0], {"id": "pack_a", "version": "1.0.0"})
	assert_eq(order_res.expected_datapacks[1], {"id": "pack_b", "version": "1.0.0"})

	# 4. 注册显式 pack_rule 后允许受控迁移并读档
	var pack_mig := SaveMigrator.new()
	assert_error_code(pack_mig.register_pack_rule("allow_drop_pack_b", func(_saved: Array, _cur: Array, payload: Dictionary) -> Dictionary:
		payload["world"]["flags"]["dropped_pack_b"] = true
		return {"handled": true, "ok": true, "payload": payload}
	), OK)
	var rule_ok := repo.load_slot("packs", w_miss, q_miss, reg_a_only, pack_mig)
	assert_true(rule_ok.ok)
	assert_eq(w_miss.get_flag("dropped_pack_b"), true)

	# 5. 向已签发信封注入额外未签名顶层字段必须被判 CORRUPTED_PRIMARY
	var env_obj: Dictionary = JSON.parse_string(original_bytes.get_string_from_utf8())
	env_obj["smuggled"] = "extra"
	mem.store["slots/tampered.json"] = JSON.stringify(env_obj).to_utf8_buffer()
	var tampered_res := repo.load_slot("tampered", w_miss, q_miss, reg_ab)
	assert_false(tampered_res.ok)
	assert_eq(tampered_res.code, SaveOperationResult.CODE_CORRUPTED_PRIMARY)


func test_has_slot_existence_side_effect_free_and_distinct_from_loadability() -> void:
	var local := LocalFileSaveStorage.new(_tmp_root.path_join("has_slot_saves"))
	var mem := DuckMemoryStorage.new()
	var broken := BrokenDuckStorage.new()
	var choices := ImplementationSet.new(local)
	assert_error_code(choices.add(&"mem", mem), OK)
	assert_error_code(choices.add(&"broken", broken), OK)
	assert_error_code(_host.start([choices]), OK)

	var repo := SaveRepository.new(choices, 1, 1)
	var catalog := ActionCatalog.new()
	catalog.register_builtin_actions()
	var world := WorldState.new()
	assert_error_code(world.set_flag("untouched", true), OK)
	var quests := _build_sample_quests(world, catalog)
	var reg := _build_empty_registry()

	# 1. 不存在槽位、非法槽位名、未知后端与故障返回非 bool 均按 Fail-Closed 返回 false 且零副作用
	assert_false(repo.has_slot("slot_1"), "尚未保存时 has_slot 应为 false")
	assert_false(repo.has_slot(""), "空白槽位 ID 应返回 false")
	assert_false(repo.has_slot("../escape"), "非法路径槽位 ID 应返回 false")
	assert_false(repo.has_slot("slot_1", &"missing_backend"), "未知存储后端应返回 false")
	assert_false(repo.has_slot("slot_1", &"mem"), "内存后端尚无存档时应返回 false")
	assert_false(repo.has_slot("slot_1", &"broken"), "故障后端返回非 bool 时 has_slot 必须 Fail-Closed 返回 false")

	# 2. 保存后返回 true，且不修改当前 WorldState / QuestRunner、不触发任何 read_bytes()
	assert_true(repo.save_slot("slot_1", world, quests, reg).ok)
	assert_true(repo.has_slot("slot_1"), "本地文件保存后 has_slot 应返回 true")
	assert_false(repo.has_slot("slot_2"), "其他槽位仍为 false")
	assert_false(repo.has_slot("slot_1", &"mem"), "另一存储后端隔离不受影响")
	assert_eq(mem.read_log, [], "has_slot 仅探测 exists()，不得读取文件内容")
	assert_eq(world.get_flag("untouched"), true, "has_slot 绝不得修改 WorldState")
	assert_eq(quests.get_stage("base:intro"), "idle", "has_slot 绝不得修改 QuestRunner")

	# 3. 明确区分「文件存在」与「存档完整可读」：写入损坏文本后 has_slot 为 true，但 load_slot 报错保护原档
	mem.store["slots/corrupt.json"] = "{broken".to_utf8_buffer()
	assert_true(repo.has_slot("corrupt", &"mem"), "损坏文件物理存在时 has_slot 仍如实返回 true")
	assert_eq(mem.read_log, [], "探测损坏槽位存在性时亦不得执行 read_bytes()")
	var bad_load := repo.load_slot("corrupt", world, quests, reg, null, &"mem")
	assert_false(bad_load.ok)
	assert_eq(bad_load.code, SaveOperationResult.CODE_CORRUPTED_PRIMARY)
	assert_eq(world.get_flag("untouched"), true, "探测与失败读档均不得篡改 WorldState")


func _build_empty_registry() -> ContentRegistry:
	var res := PackLoader.new().load_packs("0.1.0")
	assert_true(res.ok)
	return res.registry


func _build_sample_quests(world: WorldState, catalog: ActionCatalog) -> QuestRunner:
	var def := QuestDefinition.from_dict({
		"id": "base:intro",
		"initial_stage": "idle",
		"stages": ["idle", "active"],
		"rules": [{"id": "go", "from_stage": "idle", "event": "start_quest", "to_stage": "active"}],
	}, catalog)
	assert_true(bool(def["ok"]))
	var runner := QuestRunner.new(world, catalog)
	assert_error_code(runner.register_quest(def["definition"]), OK)
	return runner


func _write_text(abs_path: String, content: String) -> void:
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	var f := FileAccess.open(abs_path, FileAccess.WRITE)
	assert_ne(f, null)
	f.store_string(content)
	f.close()


func _read_text(abs_path: String) -> String:
	var f := FileAccess.open(abs_path, FileAccess.READ)
	if f == null:
		return ""
	var text := f.get_as_text()
	f.close()
	return text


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
