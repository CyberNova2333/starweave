# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name SaveMigrator
extends RefCounted
## 存档链式版本迁移器与显式玩法包兼容/迁移规则注册表。
## 仅允许严格向高版本单调迁移，同时支持槽位（world.custom_sections）与跨周目（custom_sections）链式扩展段迁移。

const MAX_MIGRATION_HOPS := 64

var _steps: Dictionary = {}
var _section_steps_by_id: Dictionary = {} # section_id -> { from_ver -> { to_version, handler } }
var _pack_rules: Array[Dictionary] = []


## 注册顶层载荷迁移步（from_version -> to_version，必须严格递增）。
## handler 签名：func(payload: Dictionary, context: Dictionary) -> Dictionary
## 返回 {"ok": bool, "payload": Dictionary}。
func register_step(from_version: int, to_version: int, handler: Callable) -> Error:
	if from_version < 1 or to_version <= from_version or not handler.is_valid():
		return ERR_INVALID_PARAMETER
	if _steps.has(from_version):
		return ERR_ALREADY_EXISTS
	_steps[from_version] = {
		"to_version": to_version,
		"handler": handler,
	}
	return OK


## 为游戏自定义扩展段（slot: world.custom_sections[section_id]；meta_profile: custom_sections[section_id]）注册版本迁移步。
## handler 签名：func(section_data: Dictionary, context: Dictionary) -> Dictionary
## 返回 {"ok": bool, "data": Dictionary}。
func register_section_migrator(
	section_id: String,
	from_version: int,
	to_version: int,
	handler: Callable
) -> Error:
	var clean_id := section_id.strip_edges()
	if clean_id.is_empty() or clean_id != section_id or from_version < 1 or to_version <= from_version or not handler.is_valid():
		return ERR_INVALID_PARAMETER
	if not _section_steps_by_id.has(clean_id):
		_section_steps_by_id[clean_id] = {}
	var by_ver: Dictionary = _section_steps_by_id[clean_id]
	if by_ver.has(from_version):
		return ERR_ALREADY_EXISTS
	by_ver[from_version] = {
		"to_version": to_version,
		"handler": handler,
	}
	return OK


## 注册显式 datapack 组合变动迁移/兼容规则。
## evaluator 签名：func(saved_packs: Array, current_packs: Array, payload: Dictionary) -> Dictionary
## 返回 {"handled": bool, "ok": bool, "payload": Dictionary}。
func register_pack_rule(rule_id: String, evaluator: Callable) -> Error:
	var clean_id := rule_id.strip_edges()
	if clean_id.is_empty() or not evaluator.is_valid():
		return ERR_INVALID_PARAMETER
	for item in _pack_rules:
		if String(item["id"]) == clean_id:
			return ERR_ALREADY_EXISTS
	_pack_rules.append({
		"id": clean_id,
		"evaluator": evaluator,
	})
	return OK


func has_pack_rules() -> bool:
	return not _pack_rules.is_empty()


func evaluate_pack_rules(
	saved_packs: Array,
	current_packs: Array,
	payload: Dictionary
) -> Dictionary:
	var working: Dictionary = payload.duplicate(true)
	for item in _pack_rules:
		var fn: Callable = item["evaluator"]
		var res_raw: Variant = fn.call(saved_packs.duplicate(true), current_packs.duplicate(true), working.duplicate(true))
		if not (res_raw is Dictionary):
			return {"handled": true, "ok": false, "payload": {}}
		var res: Dictionary = res_raw
		if not bool(res.get("handled", false)):
			continue
		if not bool(res.get("ok", false)):
			return {"handled": true, "ok": false, "payload": {}}
		var next_payload: Variant = res.get("payload", working)
		if not (next_payload is Dictionary):
			return {"handled": true, "ok": false, "payload": {}}
		return {"handled": true, "ok": true, "payload": (next_payload as Dictionary).duplicate(true)}
	return {"handled": false, "ok": false, "payload": working}


func migrate(
	payload: Dictionary,
	from_version: int,
	target_version: int,
	context: Dictionary = {}
) -> Dictionary:
	if from_version < 1 or target_version < 1:
		return {"ok": false, "code": SaveOperationResult.CODE_INVALID_PARAMETER, "error": ERR_INVALID_PARAMETER, "payload": {}}
	if from_version > target_version:
		return {"ok": false, "code": SaveOperationResult.CODE_FUTURE_VERSION, "error": ERR_FILE_UNRECOGNIZED, "payload": {}}

	var working: Dictionary = payload.duplicate(true)
	var current := from_version
	var hops := 0

	while current < target_version:
		hops += 1
		if hops > MAX_MIGRATION_HOPS:
			return {"ok": false, "code": SaveOperationResult.CODE_MIGRATION_FAILED, "error": ERR_TIMEOUT, "payload": {}}
		if not _steps.has(current):
			return {"ok": false, "code": SaveOperationResult.CODE_MISSING_MIGRATION, "error": ERR_UNAVAILABLE, "payload": {}}

		var step: Dictionary = _steps[current]
		var next_ver := int(step["to_version"])
		if next_ver > target_version:
			return {"ok": false, "code": SaveOperationResult.CODE_MISSING_MIGRATION, "error": ERR_UNAVAILABLE, "payload": {}}

		var step_ctx := context.duplicate(true)
		step_ctx["from_version"] = current
		step_ctx["to_version"] = next_ver

		var fn: Callable = step["handler"]
		var res_raw: Variant = fn.call(working.duplicate(true), step_ctx)
		if not (res_raw is Dictionary) or not bool((res_raw as Dictionary).get("ok", false)):
			return {"ok": false, "code": SaveOperationResult.CODE_MIGRATION_FAILED, "error": ERR_INVALID_DATA, "payload": {}}
		var next_payload: Variant = (res_raw as Dictionary).get("payload", null)
		if not (next_payload is Dictionary):
			return {"ok": false, "code": SaveOperationResult.CODE_MIGRATION_FAILED, "error": ERR_INVALID_DATA, "payload": {}}
		working = (next_payload as Dictionary).duplicate(true)

		# 链式推进槽位或跨周目中对应区间 [current, next_ver] 的扩展段迁移器；断链或跨界一律显式报错，严禁静默跳过
		var sec_err := _migrate_sections_in_range(working, current, next_ver, context)
		if sec_err != OK:
			return {"ok": false, "code": SaveOperationResult.CODE_MIGRATION_FAILED, "error": sec_err, "payload": {}}

		current = next_ver

	return {
		"ok": true,
		"code": SaveOperationResult.CODE_OK,
		"error": OK,
		"payload": working,
	}


func _migrate_sections_in_range(
	working: Dictionary,
	from_ver: int,
	to_ver: int,
	base_context: Dictionary
) -> Error:
	if _section_steps_by_id.is_empty():
		return OK
	var sections := _locate_custom_sections(working, String(base_context.get("kind", "slot")))
	if sections == null:
		return OK

	for sid in _section_steps_by_id:
		if not sections.has(sid):
			continue
		var by_ver: Dictionary = _section_steps_by_id[sid]
		var has_relevant_step := false
		for sv in by_ver:
			var svi := int(sv)
			var rule_to := int((by_ver[sv] as Dictionary)["to_version"])
			if (svi >= from_ver and svi < to_ver) or (svi < from_ver and rule_to > from_ver):
				has_relevant_step = true
				break
		if not has_relevant_step:
			continue

		var sec_val: Variant = sections[sid]
		if not (sec_val is Dictionary):
			return ERR_INVALID_DATA
		var sec_cur_data: Dictionary = (sec_val as Dictionary).duplicate(true)
		var sec_ver := from_ver
		var sec_hops := 0

		while sec_ver < to_ver:
			sec_hops += 1
			if sec_hops > MAX_MIGRATION_HOPS:
				return ERR_TIMEOUT
			if not by_ver.has(sec_ver):
				return ERR_UNAVAILABLE
			var rule: Dictionary = by_ver[sec_ver]
			var sec_next := int(rule["to_version"])
			if sec_next > to_ver:
				return ERR_INVALID_DATA
			var sec_ctx := base_context.duplicate(true)
			sec_ctx["section_id"] = sid
			sec_ctx["from_version"] = sec_ver
			sec_ctx["to_version"] = sec_next
			var sec_fn: Callable = rule["handler"]
			var sec_res: Variant = sec_fn.call(sec_cur_data.duplicate(true), sec_ctx)
			if not (sec_res is Dictionary) or not bool((sec_res as Dictionary).get("ok", false)):
				return ERR_INVALID_DATA
			var next_data: Variant = (sec_res as Dictionary).get("data", null)
			if not (next_data is Dictionary):
				return ERR_INVALID_DATA
			sec_cur_data = (next_data as Dictionary).duplicate(true)
			sec_ver = sec_next

		sections[sid] = sec_cur_data
	return OK


static func _locate_custom_sections(working: Dictionary, kind: String) -> Variant:
	if kind == "meta_profile":
		var meta_sec: Variant = working.get("custom_sections", null)
		return meta_sec if meta_sec is Dictionary else null
	var world_part: Variant = working.get("world", null)
	if world_part is Dictionary:
		var slot_sec: Variant = (world_part as Dictionary).get("custom_sections", null)
		return slot_sec if slot_sec is Dictionary else null
	return null
