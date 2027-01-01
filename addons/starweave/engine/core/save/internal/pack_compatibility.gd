# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends RefCounted
## 存档玩法内容包（datapack）组合与覆盖顺序兼容性校验器。
## resourcepack 变更不进入校验集合；datapack 缺失、新增、改序、重复或版本变化默认保护原档，除非存在显式兼容声明或迁移规则。


static func check_datapack_compatibility(
	saved_datapacks: Array,
	registry: ContentRegistry
) -> Dictionary:
	var current_list: Array[PackDescriptor] = registry.get_datapacks() if registry != null else []
	var current_by_id: Dictionary = {}
	var current_index: Dictionary = {}
	for i in range(current_list.size()):
		var desc: PackDescriptor = current_list[i]
		current_by_id[desc.id] = desc
		current_index[desc.id] = i

	var saved_by_id: Dictionary = {}
	var expected_datapacks: Array[Dictionary] = []
	var missing_packs: Array[String] = []
	var incompatible_packs: Array[Dictionary] = []
	var surviving_saved_order: Array[String] = []

	for item in saved_datapacks:
		var rec: Dictionary = item
		var pid := String(rec["id"])
		var saved_ver := String(rec["version"])
		var saved_sha := String(rec["content_sha256"])
		expected_datapacks.append({"id": pid, "version": saved_ver})
		if saved_by_id.has(pid):
			incompatible_packs.append({
				"id": pid,
				"saved_version": saved_ver,
				"current_version": "",
				"reason": "DUPLICATE_SAVED_PACK",
			})
			continue
		saved_by_id[pid] = rec
		if not current_by_id.has(pid):
			missing_packs.append(pid)
			continue
		surviving_saved_order.append(pid)
		var cur_desc: PackDescriptor = current_by_id[pid]
		if cur_desc.version != saved_ver:
			if not cur_desc.is_compatible_with_saved_version(saved_ver):
				incompatible_packs.append({
					"id": pid,
					"saved_version": saved_ver,
					"current_version": cur_desc.version,
					"reason": "VERSION_INCOMPATIBLE",
				})
		elif cur_desc.content_sha256 != saved_sha:
			incompatible_packs.append({
				"id": pid,
				"saved_version": saved_ver,
				"current_version": cur_desc.version,
				"reason": "CONTENT_HASH_CHANGED",
			})

	var added_packs: Array[String] = []
	for desc in current_list:
		if not saved_by_id.has(desc.id):
			added_packs.append(desc.id)

	var order_changed := false
	var last_idx := -1
	for pid in surviving_saved_order:
		var cur_idx := int(current_index[pid])
		if cur_idx <= last_idx:
			order_changed = true
			break
		last_idx = cur_idx

	var ok := (
		missing_packs.is_empty()
		and added_packs.is_empty()
		and incompatible_packs.is_empty()
		and not order_changed
	)
	var code := "OK"
	if not ok:
		if order_changed and missing_packs.is_empty() and added_packs.is_empty() and incompatible_packs.is_empty():
			code = "PACK_ORDER_MISMATCH"
		else:
			code = "PACK_MISMATCH"

	return {
		"ok": ok,
		"code": code,
		"missing_packs": PackedStringArray(missing_packs),
		"added_packs": PackedStringArray(added_packs),
		"incompatible_packs": incompatible_packs,
		"order_changed": order_changed,
		"expected_datapacks": expected_datapacks,
	}
