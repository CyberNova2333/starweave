# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name SaveRepository
extends RefCounted
## 存档总入口：统一管理槽位存档与跨周目档案的分文件写入、原子备份、SHA-256 防损、版本迁移与玩家包兼容保护。

const _Envelope := preload("../internal/save_envelope.gd")
const _PackCompat := preload("../internal/pack_compatibility.gd")

const META_PROFILE_KEY := "meta_profile.json"

signal slot_saved(slot_id: String)
signal slot_loaded(slot_id: String, from_backup: bool)
signal meta_profile_saved()
signal meta_profile_loaded(from_backup: bool)

var _storage_choices: ImplementationSet
var _slot_schema_version: int = 1
var _meta_schema_version: int = 1


func _init(
	storage_choices: ImplementationSet,
	slot_schema_version: int = 1,
	meta_schema_version: int = 1
) -> void:
	_storage_choices = storage_choices
	_slot_schema_version = maxi(1, slot_schema_version)
	_meta_schema_version = maxi(1, meta_schema_version)


func save_slot(
	slot_id: String,
	world: WorldState,
	quests: QuestRunner,
	registry: ContentRegistry,
	backend_id: StringName = &""
) -> SaveOperationResult:
	if not _is_valid_slot_id(slot_id) or world == null or quests == null or registry == null:
		return SaveOperationResult.failure(ERR_INVALID_PARAMETER, SaveOperationResult.CODE_INVALID_PARAMETER, "存盘参数无效。")

	var backend := _select_backend(backend_id)
	if backend == null:
		return SaveOperationResult.failure(ERR_UNAVAILABLE, SaveOperationResult.CODE_INVALID_BACKEND, "未找到满足 SaveStorageContract 的存储后端。")

	var payload := {
		"world": world.export_dict(),
		"quests": quests.export_state(),
	}
	var encoded := _Envelope.encode_envelope(
		_Envelope.KIND_SLOT,
		_slot_schema_version,
		registry.get_datapack_save_manifest(),
		payload
	)
	if not bool(encoded.get("ok", false)):
		return SaveOperationResult.failure(encoded["error"] as Error, SaveOperationResult.CODE_IO_ERROR, "槽位存档信封编码失败。")

	var primary_key := _slot_key(slot_id)
	var backup_key := _backup_key(primary_key)

	# 现有主档状态探测必须 Fail-Closed：若 exists 返回异常类型或读旧档遇非 NOT_FOUND 的 I/O 异常则中止写入，绝不覆写未知主档
	var exists_check := _backend_exists_checked(backend, primary_key)
	if not bool(exists_check["ok"]):
		return SaveOperationResult.failure(ERR_INVALID_DATA, SaveOperationResult.CODE_IO_ERROR, "存储后端 exists 返回值非法，已中止覆写以保护原档。")
	if bool(exists_check["exists"]):
		var old_read := _backend_read(backend, primary_key)
		var old_err := int(old_read["error"]) as Error
		if old_err != OK and old_err != ERR_FILE_NOT_FOUND:
			return SaveOperationResult.failure(old_err, SaveOperationResult.CODE_IO_ERROR, "读取既有主档失败，已中止覆写以保护原档。")
		if old_err == OK:
			var old_bytes: PackedByteArray = old_read["bytes"]
			var old_check := _Envelope.decode_and_verify(old_bytes, _Envelope.KIND_SLOT)
			if bool(old_check.get("ok", false)):
				var bak_err := _backend_write_atomic(backend, backup_key, old_bytes)
				if bak_err != OK:
					return SaveOperationResult.failure(bak_err, SaveOperationResult.CODE_IO_ERROR, "写入槽位备份失败，原主档未变动。")

	var write_err := _backend_write_atomic(backend, primary_key, encoded["bytes"])
	if write_err != OK:
		return SaveOperationResult.failure(write_err, SaveOperationResult.CODE_IO_ERROR, "原子写入槽位存档失败。")

	slot_saved.emit(slot_id)
	return SaveOperationResult.success(_slot_schema_version, _slot_schema_version)


func load_slot(
	slot_id: String,
	world: WorldState,
	quests: QuestRunner,
	registry: ContentRegistry,
	migrator: SaveMigrator = null,
	backend_id: StringName = &""
) -> SaveOperationResult:
	return _load_slot_internal(slot_id, world, quests, registry, migrator, backend_id, false)


func load_slot_from_backup(
	slot_id: String,
	world: WorldState,
	quests: QuestRunner,
	registry: ContentRegistry,
	migrator: SaveMigrator = null,
	backend_id: StringName = &""
) -> SaveOperationResult:
	return _load_slot_internal(slot_id, world, quests, registry, migrator, backend_id, true)


## 无副作用查询指定槽位在存储后端中是否存在。
## 仅反映槽位文件/条目存在与否，不加载存档、不修改 WorldState 或 QuestRunner，亦不保证主档未损坏或与当前版本/数据包兼容。
func has_slot(slot_id: String, backend_id: StringName = &"") -> bool:
	if not _is_valid_slot_id(slot_id):
		return false
	var backend := _select_backend(backend_id)
	if backend == null:
		return false
	var check := _backend_exists_checked(backend, _slot_key(slot_id))
	return bool(check["ok"]) and bool(check["exists"])


func save_meta_profile(
	profile: MetaProfile,
	backend_id: StringName = &""
) -> SaveOperationResult:
	if profile == null:
		return SaveOperationResult.failure(ERR_INVALID_PARAMETER, SaveOperationResult.CODE_INVALID_PARAMETER, "跨周目档案对象为空。")
	var backend := _select_backend(backend_id)
	if backend == null:
		return SaveOperationResult.failure(ERR_UNAVAILABLE, SaveOperationResult.CODE_INVALID_BACKEND, "未找到满足 SaveStorageContract 的存储后端。")

	var empty_packs: Array[Dictionary] = []
	var encoded := _Envelope.encode_envelope(
		_Envelope.KIND_META,
		_meta_schema_version,
		empty_packs,
		profile.export_dict()
	)
	if not bool(encoded.get("ok", false)):
		return SaveOperationResult.failure(encoded["error"] as Error, SaveOperationResult.CODE_IO_ERROR, "跨周目档案信封编码失败。")

	var backup_key := _backup_key(META_PROFILE_KEY)
	var meta_exists := _backend_exists_checked(backend, META_PROFILE_KEY)
	if not bool(meta_exists["ok"]):
		return SaveOperationResult.failure(ERR_INVALID_DATA, SaveOperationResult.CODE_IO_ERROR, "存储后端 exists 返回值非法，已中止覆写跨周目原档。")
	if bool(meta_exists["exists"]):
		var old_read := _backend_read(backend, META_PROFILE_KEY)
		var old_err := int(old_read["error"]) as Error
		if old_err != OK and old_err != ERR_FILE_NOT_FOUND:
			return SaveOperationResult.failure(old_err, SaveOperationResult.CODE_IO_ERROR, "读取既有跨周目档案失败，已中止覆写以保护原档。")
		if old_err == OK:
			var old_bytes: PackedByteArray = old_read["bytes"]
			var old_check := _Envelope.decode_and_verify(old_bytes, _Envelope.KIND_META)
			if bool(old_check.get("ok", false)):
				var bak_err := _backend_write_atomic(backend, backup_key, old_bytes)
				if bak_err != OK:
					return SaveOperationResult.failure(bak_err, SaveOperationResult.CODE_IO_ERROR, "写入跨周目备份失败，原档未变动。")

	var write_err := _backend_write_atomic(backend, META_PROFILE_KEY, encoded["bytes"])
	if write_err != OK:
		return SaveOperationResult.failure(write_err, SaveOperationResult.CODE_IO_ERROR, "原子写入跨周目档案失败。")

	meta_profile_saved.emit()
	return SaveOperationResult.success(_meta_schema_version, _meta_schema_version)


func load_meta_profile(
	profile: MetaProfile,
	migrator: SaveMigrator = null,
	backend_id: StringName = &""
) -> SaveOperationResult:
	return _load_meta_internal(profile, migrator, backend_id, false)


func load_meta_profile_from_backup(
	profile: MetaProfile,
	migrator: SaveMigrator = null,
	backend_id: StringName = &""
) -> SaveOperationResult:
	return _load_meta_internal(profile, migrator, backend_id, true)


func has_valid_slot_backup(slot_id: String, backend_id: StringName = &"") -> bool:
	if not _is_valid_slot_id(slot_id):
		return false
	var backend := _select_backend(backend_id)
	if backend == null:
		return false
	return _has_valid_envelope(backend, _backup_key(_slot_key(slot_id)), _Envelope.KIND_SLOT)


func _load_slot_internal(
	slot_id: String,
	world: WorldState,
	quests: QuestRunner,
	registry: ContentRegistry,
	migrator: SaveMigrator,
	backend_id: StringName,
	from_backup: bool
) -> SaveOperationResult:
	if not _is_valid_slot_id(slot_id) or world == null or quests == null or registry == null:
		return SaveOperationResult.failure(ERR_INVALID_PARAMETER, SaveOperationResult.CODE_INVALID_PARAMETER, "读档参数无效。")

	var backend := _select_backend(backend_id)
	if backend == null:
		return SaveOperationResult.failure(ERR_UNAVAILABLE, SaveOperationResult.CODE_INVALID_BACKEND, "未找到满足 SaveStorageContract 的存储后端。")

	var primary_key := _slot_key(slot_id)
	var backup_key := _backup_key(primary_key)
	var target_key := backup_key if from_backup else primary_key

	var target_exists := _backend_exists_checked(backend, target_key)
	if not bool(target_exists["ok"]):
		return _fail_load(backend, backup_key, _Envelope.KIND_SLOT, from_backup, ERR_INVALID_DATA, SaveOperationResult.CODE_IO_ERROR, "存储后端 exists 返回值非法。")
	if not bool(target_exists["exists"]):
		return _fail_load(backend, backup_key, _Envelope.KIND_SLOT, from_backup, ERR_FILE_NOT_FOUND, SaveOperationResult.CODE_NOT_FOUND, "目标存档文件不存在。")

	var read_res := _backend_read(backend, target_key)
	var read_err := int(read_res["error"]) as Error
	if read_err != OK:
		return _fail_load(backend, backup_key, _Envelope.KIND_SLOT, from_backup, read_err, SaveOperationResult.CODE_IO_ERROR, "读取存档文件失败。")

	var decoded := _Envelope.decode_and_verify(read_res["bytes"], _Envelope.KIND_SLOT)
	if not bool(decoded.get("ok", false)):
		var fail_code := SaveOperationResult.CODE_CORRUPTED_BACKUP if from_backup else SaveOperationResult.CODE_CORRUPTED_PRIMARY
		return _fail_load(backend, backup_key, _Envelope.KIND_SLOT, from_backup, ERR_FILE_CORRUPT, fail_code, "存档损坏或 SHA-256 校验失败，已保留原件。")

	var env: Dictionary = decoded["envelope"]
	var saved_ver := int(env["schema_version"])
	var saved_packs: Array = env["datapacks"]
	var payload: Dictionary = env["payload"]

	# 1. 最先拦截未来版本存档，绝不把未知高版本载荷传给 pack_rule 或旧版迁移器
	if saved_ver > _slot_schema_version:
		return _fail_load(backend, backup_key, _Envelope.KIND_SLOT, from_backup, ERR_FILE_UNRECOGNIZED, SaveOperationResult.CODE_FUTURE_VERSION, "存档版本高于当前引擎支持版本，已保留原档。")

	# 2. 预判 datapack 兼容性；若不兼容且无显式 pack_rule，立即阻断并报告缺包/改序明细
	var compat := _PackCompat.check_datapack_compatibility(saved_packs, registry)
	var needs_pack_rule := not bool(compat.get("ok", false))
	if needs_pack_rule and (migrator == null or not migrator.has_pack_rules()):
		return _build_pack_mismatch_result(compat, _probe_backup_if_needed(backend, backup_key, _Envelope.KIND_SLOT, from_backup))

	# 3. 先将旧版本载荷迁移到当前 schema 版本，确保后续 pack_rule 与状态恢复均基于当前 schema 契约
	if saved_ver < _slot_schema_version:
		if migrator == null:
			return _fail_load(backend, backup_key, _Envelope.KIND_SLOT, from_backup, ERR_UNAVAILABLE, SaveOperationResult.CODE_MISSING_MIGRATION, "缺少从 v%d 到 v%d 的存档迁移器。" % [saved_ver, _slot_schema_version])
		var mig_res := migrator.migrate(payload, saved_ver, _slot_schema_version, {"slot_id": slot_id, "kind": _Envelope.KIND_SLOT})
		if not bool(mig_res.get("ok", false)):
			return _fail_load(backend, backup_key, _Envelope.KIND_SLOT, from_backup, mig_res["error"] as Error, String(mig_res["code"]), "存档版本迁移失败，已保留原档。")
		payload = mig_res["payload"]

	# 4. 对不兼容的 datapack 组合调用显式 pack_rule（已处于当前 schema 版本）；未认领则保护原档
	if needs_pack_rule:
		var rule_res := migrator.evaluate_pack_rules(saved_packs, registry.get_datapack_save_manifest(), payload)
		if not bool(rule_res.get("handled", false)):
			return _build_pack_mismatch_result(compat, _probe_backup_if_needed(backend, backup_key, _Envelope.KIND_SLOT, from_backup))
		if not bool(rule_res.get("ok", false)):
			return _fail_load(backend, backup_key, _Envelope.KIND_SLOT, from_backup, ERR_INVALID_DATA, SaveOperationResult.CODE_MIGRATION_FAILED, "内容包迁移规则执行失败，已保留原档。")
		payload = rule_res["payload"]

	# 5. 两阶段事务恢复：先在独立沙盒 WorldState 校验，再事务恢复 QuestRunner，两者全通过才静默替换线上 WorldState
	var world_part: Variant = payload.get("world", null)
	var quests_part: Variant = payload.get("quests", null)
	if not (world_part is Dictionary) or not (quests_part is Dictionary):
		return _fail_load(backend, backup_key, _Envelope.KIND_SLOT, from_backup, ERR_INVALID_DATA, SaveOperationResult.CODE_STATE_RESTORE_FAILED, "存档载荷缺少 world 或 quests 字段。")

	var staged_world := WorldState.new()
	var w_err := staged_world.import_dict(world_part)
	if w_err != OK:
		return _fail_load(backend, backup_key, _Envelope.KIND_SLOT, from_backup, w_err, SaveOperationResult.CODE_STATE_RESTORE_FAILED, "恢复世界状态失败，内存原状态未受影响。")

	var q_err := quests.import_state(quests_part)
	if q_err != OK:
		return _fail_load(backend, backup_key, _Envelope.KIND_SLOT, from_backup, q_err, SaveOperationResult.CODE_STATE_RESTORE_FAILED, "恢复任务进度失败，内存原状态未受影响。")

	world.replace_from_validated(staged_world)
	slot_loaded.emit(slot_id, from_backup)
	return SaveOperationResult.success(saved_ver, _slot_schema_version)


func _load_meta_internal(
	profile: MetaProfile,
	migrator: SaveMigrator,
	backend_id: StringName,
	from_backup: bool
) -> SaveOperationResult:
	if profile == null:
		return SaveOperationResult.failure(ERR_INVALID_PARAMETER, SaveOperationResult.CODE_INVALID_PARAMETER, "跨周目档案对象为空。")
	var backend := _select_backend(backend_id)
	if backend == null:
		return SaveOperationResult.failure(ERR_UNAVAILABLE, SaveOperationResult.CODE_INVALID_BACKEND, "未找到满足 SaveStorageContract 的存储后端。")

	var backup_key := _backup_key(META_PROFILE_KEY)
	var target_key := backup_key if from_backup else META_PROFILE_KEY

	var target_exists := _backend_exists_checked(backend, target_key)
	if not bool(target_exists["ok"]):
		return _fail_load(backend, backup_key, _Envelope.KIND_META, from_backup, ERR_INVALID_DATA, SaveOperationResult.CODE_IO_ERROR, "存储后端 exists 返回值非法。")
	if not bool(target_exists["exists"]):
		return _fail_load(backend, backup_key, _Envelope.KIND_META, from_backup, ERR_FILE_NOT_FOUND, SaveOperationResult.CODE_NOT_FOUND, "跨周目档案文件不存在。")

	var read_res := _backend_read(backend, target_key)
	var read_err := int(read_res["error"]) as Error
	if read_err != OK:
		return _fail_load(backend, backup_key, _Envelope.KIND_META, from_backup, read_err, SaveOperationResult.CODE_IO_ERROR, "读取跨周目档案失败。")

	var decoded := _Envelope.decode_and_verify(read_res["bytes"], _Envelope.KIND_META)
	if not bool(decoded.get("ok", false)):
		var fail_code := SaveOperationResult.CODE_CORRUPTED_BACKUP if from_backup else SaveOperationResult.CODE_CORRUPTED_PRIMARY
		return _fail_load(backend, backup_key, _Envelope.KIND_META, from_backup, ERR_FILE_CORRUPT, fail_code, "跨周目档案损坏或 SHA-256 校验失败，已保留原件。")

	var env: Dictionary = decoded["envelope"]
	var saved_ver := int(env["schema_version"])
	var payload: Dictionary = env["payload"]

	if saved_ver > _meta_schema_version:
		return _fail_load(backend, backup_key, _Envelope.KIND_META, from_backup, ERR_FILE_UNRECOGNIZED, SaveOperationResult.CODE_FUTURE_VERSION, "跨周目档案版本高于当前引擎支持版本。")
	if saved_ver < _meta_schema_version:
		if migrator == null:
			return _fail_load(backend, backup_key, _Envelope.KIND_META, from_backup, ERR_UNAVAILABLE, SaveOperationResult.CODE_MISSING_MIGRATION, "缺少跨周目档案迁移器。")
		var mig_res := migrator.migrate(payload, saved_ver, _meta_schema_version, {"kind": _Envelope.KIND_META})
		if not bool(mig_res.get("ok", false)):
			return _fail_load(backend, backup_key, _Envelope.KIND_META, from_backup, mig_res["error"] as Error, String(mig_res["code"]), "跨周目档案迁移失败。")
		payload = mig_res["payload"]

	var imp_err := profile.import_dict(payload)
	if imp_err != OK:
		return _fail_load(backend, backup_key, _Envelope.KIND_META, from_backup, imp_err, SaveOperationResult.CODE_STATE_RESTORE_FAILED, "恢复跨周目档案失败，原状态未变动。")

	meta_profile_loaded.emit(from_backup)
	return SaveOperationResult.success(saved_ver, _meta_schema_version)


func _probe_backup_if_needed(backend: RefCounted, backup_key: String, kind: String, from_backup: bool) -> bool:
	return false if from_backup else _has_valid_envelope(backend, backup_key, kind)


func _fail_load(
	backend: RefCounted,
	backup_key: String,
	kind: String,
	from_backup: bool,
	err_code: Error,
	status_code: String,
	msg: String
) -> SaveOperationResult:
	return SaveOperationResult.failure(
		err_code,
		status_code,
		msg,
		_probe_backup_if_needed(backend, backup_key, kind, from_backup)
	)


func _select_backend(backend_id: StringName) -> RefCounted:
	if _storage_choices == null:
		return null
	var candidate := _storage_choices.select(backend_id)
	if not SaveStorageContract.is_valid_backend(candidate):
		return null
	return candidate


func _has_valid_envelope(backend: RefCounted, key: String, kind: String) -> bool:
	var check := _backend_exists_checked(backend, key)
	if not bool(check["ok"]) or not bool(check["exists"]):
		return false
	var res := _backend_read(backend, key)
	if int(res["error"]) != OK:
		return false
	return bool(_Envelope.decode_and_verify(res["bytes"], kind).get("ok", false))


static func _build_pack_mismatch_result(compat: Dictionary, backup_ok: bool) -> SaveOperationResult:
	var mismatch := SaveOperationResult.failure(
		ERR_FILE_UNRECOGNIZED,
		String(compat["code"]),
		"存档记录的玩法数据包组合与当前不兼容，已保留原档，请恢复所需内容包或提供迁移规则。",
		backup_ok,
		compat.get("expected_datapacks", []) as Array
	)
	mismatch.missing_packs = compat["missing_packs"]
	mismatch.added_packs = compat["added_packs"]
	mismatch.incompatible_packs = compat["incompatible_packs"]
	mismatch.order_changed = bool(compat["order_changed"])
	return mismatch


static func _backend_exists_checked(backend: RefCounted, key: String) -> Dictionary:
	if backend is SaveStorageContract:
		return {"ok": true, "exists": (backend as SaveStorageContract).exists(key)}
	var raw: Variant = backend.call("exists", key)
	if raw is bool:
		return {"ok": true, "exists": bool(raw)}
	return {"ok": false, "exists": false}


static func _backend_read(backend: RefCounted, key: String) -> Dictionary:
	var raw: Variant
	if backend is SaveStorageContract:
		raw = (backend as SaveStorageContract).read_bytes(key)
	else:
		raw = backend.call("read_bytes", key)
	if not (raw is Dictionary):
		return {"error": ERR_INVALID_DATA, "bytes": PackedByteArray()}
	var d: Dictionary = raw
	if not d.has("error") or not d.has("bytes"):
		return {"error": ERR_INVALID_DATA, "bytes": PackedByteArray()}
	var err_raw: Variant = d["error"]
	var bytes_raw: Variant = d["bytes"]
	if not (err_raw is int) or not (bytes_raw is PackedByteArray):
		return {"error": ERR_INVALID_DATA, "bytes": PackedByteArray()}
	return {
		"error": int(err_raw),
		"bytes": bytes_raw,
	}


static func _backend_write_atomic(backend: RefCounted, key: String, data: PackedByteArray) -> Error:
	if backend is SaveStorageContract:
		return (backend as SaveStorageContract).write_bytes_atomic(key, data)
	var raw: Variant = backend.call("write_bytes_atomic", key, data)
	return (raw as Error) if raw is int else ERR_INVALID_DATA


static func _slot_key(slot_id: String) -> String:
	return "slots/" + slot_id + ".json"


static func _backup_key(primary_key: String) -> String:
	return primary_key + ".bak"


static func _is_valid_slot_id(slot_id: String) -> bool:
	if slot_id.is_empty() or slot_id.length() > 32:
		return false
	for idx in range(slot_id.length()):
		var c := slot_id.unicode_at(idx)
		var ok := (
			(c >= 48 and c <= 57)
			or (c >= 65 and c <= 90)
			or (c >= 97 and c <= 122)
			or c == 95
			or c == 45
		)
		if not ok:
			return false
	return SaveStorageContract.is_safe_key(_slot_key(slot_id))
