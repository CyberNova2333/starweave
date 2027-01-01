# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name PackLoader
extends RefCounted
## 玩家内容包（datapack / resourcepack）启动期加载入口。
## 同时支持目录直读与 .zip 只读归档；任一包校验失败则整批中止，不产出半成品索引。

const _PackSource := preload("../internal/pack_source.gd")
const _PackMerger := preload("../internal/pack_merger.gd")


## 按给定玩家顺序加载并合并基础内容与外部内容包。
## - open_override_targets: 游戏作者开放的 datapack 目标（精确格式 "category/namespace:id"，如 "items/base:potion"）。
## - open_resource_targets: 游戏作者开放的 resourcepack 目标（格式 "namespace:id"，如 "base:bgm/village"）。
func load_packs(
	engine_version: String,
	base_definitions: Dictionary = {},
	base_resources: Dictionary = {},
	pack_paths: PackedStringArray = PackedStringArray(),
	open_override_targets: Variant = [],
	open_resource_targets: Variant = []
) -> PackLoadResult:
	if _PackMerger.parse_semver(engine_version).is_empty():
		return PackLoadResult.failure(
			ERR_INVALID_PARAMETER,
			[{"code": "INVALID_ENGINE_VERSION", "pack_id": "", "message": "引擎版本必须为合法语义化版本：%s" % engine_version}]
		)

	var open_data_set := _to_lookup_set(open_override_targets)
	var open_res_set := _to_lookup_set(open_resource_targets)

	var parsed_packs: Array[Dictionary] = []
	var diagnostics: Array[Dictionary] = []

	for i in range(pack_paths.size()):
		var path := String(pack_paths[i])
		var src_label := _extract_source_label(path)
		var opened: Dictionary = _PackSource.open_path(path)
		if not bool(opened.get("ok", false)):
			diagnostics.append(_attach_source_context(opened["diagnostic"], src_label, i))
			continue
		var source: RefCounted = opened["source"]
		var resolved_label := String(source.source_label) if not String(source.source_label).is_empty() else src_label
		var validated: Dictionary = _PackMerger.parse_and_validate_pack(source, engine_version)
		if not bool(validated.get("ok", false)):
			diagnostics.append(_attach_source_context(validated["diagnostic"], resolved_label, i))
			continue
		validated["source_index"] = i
		parsed_packs.append(validated)

	if not diagnostics.is_empty():
		return PackLoadResult.failure(ERR_INVALID_DATA, diagnostics)

	var merged: Dictionary = _PackMerger.merge_packs(
		base_definitions,
		base_resources,
		parsed_packs,
		open_data_set,
		open_res_set
	)
	if not bool(merged.get("ok", false)):
		return PackLoadResult.failure(ERR_UNAUTHORIZED, [merged["diagnostic"]])

	return PackLoadResult.success(merged["registry"])


static func _extract_source_label(raw_path: String) -> String:
	var trimmed := raw_path.strip_edges().replace("\\", "/")
	while trimmed.ends_with("/") and trimmed.length() > 1:
		trimmed = trimmed.left(trimmed.length() - 1)
	if trimmed.is_empty() or trimmed == "/":
		return ""
	var label := trimmed.get_file()
	return label if not label.is_empty() else trimmed


static func _attach_source_context(raw_diag: Variant, source_label: String, source_index: int) -> Dictionary:
	var out: Dictionary = (raw_diag as Dictionary).duplicate(true) if raw_diag is Dictionary else {}
	if not source_label.is_empty() and String(out.get("source_label", "")).is_empty():
		out["source_label"] = source_label
	if source_index >= 0 and not out.has("source_index"):
		out["source_index"] = source_index
	return out


static func _to_lookup_set(raw: Variant) -> Dictionary:
	var out: Dictionary = {}
	if raw is Dictionary:
		for k in raw:
			if bool(raw[k]):
				out[String(k)] = true
	elif raw is Array or raw is PackedStringArray:
		for item in raw:
			out[String(item)] = true
	return out
