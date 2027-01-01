# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name SaveOperationResult
extends RefCounted
## 存档写入、读取、迁移与备份恢复的结构化结果对象。

const CODE_OK := "OK"
const CODE_NOT_FOUND := "NOT_FOUND"
const CODE_INVALID_PARAMETER := "INVALID_PARAMETER"
const CODE_INVALID_BACKEND := "INVALID_BACKEND"
const CODE_CORRUPTED_PRIMARY := "CORRUPTED_PRIMARY"
const CODE_CORRUPTED_BACKUP := "CORRUPTED_BACKUP"
const CODE_FUTURE_VERSION := "UNSUPPORTED_FUTURE_VERSION"
const CODE_MISSING_MIGRATION := "MISSING_MIGRATION"
const CODE_MIGRATION_FAILED := "MIGRATION_FAILED"
const CODE_PACK_MISMATCH := "PACK_MISMATCH"
const CODE_PACK_ORDER_MISMATCH := "PACK_ORDER_MISMATCH"
const CODE_IO_ERROR := "IO_ERROR"
const CODE_STATE_RESTORE_FAILED := "STATE_RESTORE_FAILED"

var ok: bool = false
var error: Error = ERR_CANT_OPEN
var code: String = CODE_IO_ERROR
var message: String = ""
var migrated_from_version: int = 0
var migrated_to_version: int = 0
var backup_available: bool = false
var missing_packs: PackedStringArray = PackedStringArray()
var added_packs: PackedStringArray = PackedStringArray()
var incompatible_packs: Array[Dictionary] = []
var order_changed: bool = false
var _expected_datapacks: Array[Dictionary] = _freeze_expected_datapacks([])
## 存档记录的有序期望数据包只读列表（外层数组与内层 {"id", "version"} 字典均只读，无公开 setter，ADR-0016）。
var expected_datapacks: Array[Dictionary]:
	get:
		return _expected_datapacks


static func success(
	from_ver: int = 0,
	to_ver: int = 0,
	msg: String = ""
) -> SaveOperationResult:
	var res := SaveOperationResult.new()
	res.ok = true
	res.error = OK
	res.code = CODE_OK
	res.migrated_from_version = from_ver
	res.migrated_to_version = to_ver
	res.message = msg
	return res


static func failure(
	err_code: Error,
	status_code: String,
	msg: String,
	has_backup: bool = false,
	expected_packs: Array = []
) -> SaveOperationResult:
	var res := SaveOperationResult.new()
	res.ok = false
	res.error = err_code
	res.code = status_code
	res.message = msg
	res.backup_available = has_backup
	res._expected_datapacks = _freeze_expected_datapacks(expected_packs)
	return res


static func _freeze_expected_datapacks(raw_items: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for item in raw_items:
		if not (item is Dictionary):
			continue
		var d := item as Dictionary
		var id_raw: Variant = d.get("id", "")
		var ver_raw: Variant = d.get("version", "")
		var clean: Dictionary = {
			"id": String(id_raw) if id_raw is String else "",
			"version": String(ver_raw) if ver_raw is String else "",
		}
		clean.make_read_only()
		out.append(clean)
	out.make_read_only()
	return out
