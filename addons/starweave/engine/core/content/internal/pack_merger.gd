# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends RefCounted
## 玩家包清单校验、文件白名单审计、依赖/覆写边界检查与按序合并引擎。

const ALLOWED_MANIFEST_KEYS := {
	"schema_version": true,
	"id": true,
	"kind": true,
	"version": true,
	"engine_compat": true,
	"dependencies": true,
	"overrides": true,
	"compatible_from_versions": true,
	"display_name": true,
	"description": true,
}

const FORBIDDEN_CODE_OR_EDGE_KEYS := {
	"hooks": true,
	"intercepts": true,
	"isolateProvides": true,
	"isolate_provides": true,
	"invokes": true,
	"scripts": true,
	"script": true,
	"entrypoint": true,
	"entry_point": true,
	"code": true,
	"gdextension": true,
	"pck": true,
}

const RESERVED_PACK_IDS := {
	"core": true,
	"engine": true,
	"builtin": true,
	"base": true,
	"system": true,
}

const ALLOWED_RESOURCE_EXTS := {
	"png": true,
	"webp": true,
	"jpg": true,
	"jpeg": true,
	"svg": true,
	"ogg": true,
	"wav": true,
	"mp3": true,
	"ttf": true,
	"otf": true,
	"woff2": true,
	"json": true,
	"csv": true,
	"po": true,
}

const MAX_JSON_DEPTH := 24
const MAX_RESOURCE_MAPPINGS := 4096
const MAX_SEMVER_COMPONENT := 999999999


static func parse_and_validate_pack(
	source: RefCounted,
	engine_version: String
) -> Dictionary:
	if not source.has_file("pack.json"):
		return _fail("MISSING_MANIFEST", "", "内容包根目录缺少 pack.json。")

	var manifest_utf8: Dictionary = source.read_utf8("pack.json")
	if not bool(manifest_utf8.get("ok", false)):
		return _fail("INVALID_MANIFEST_UTF8", "", "无法以严格 UTF-8 读取 pack.json。")

	var parser := JSON.new()
	if parser.parse(String(manifest_utf8["text"])) != OK or not (parser.data is Dictionary):
		return _fail("INVALID_MANIFEST_JSON", "", "pack.json 顶层必须是合法 JSON 对象。")
	var manifest: Dictionary = parser.data

	# 1. 严禁代码与写边字段（即便为空数组/null 也一律硬阻断）
	var forbidden_hit := _find_forbidden_key_recursive(manifest, 0)
	if not forbidden_hit.is_empty():
		return _fail(
			"FORBIDDEN_WRITE_EDGE_OR_CODE",
			String(manifest.get("id", "")),
			"玩家数据包/资源包禁止声明代码或写边字段：%s" % forbidden_hit
		)

	# 2. 拒绝未知顶层键
	for key in manifest:
		if not ALLOWED_MANIFEST_KEYS.has(String(key)):
			return _fail(
				"UNKNOWN_MANIFEST_KEY",
				String(manifest.get("id", "")),
				"pack.json 包含未定义的顶层字段：%s" % String(key)
			)

	# 3. 校验 schema_version
	var schema_ver := _as_exact_int(manifest.get("schema_version", null))
	if schema_ver != 1:
		return _fail("UNSUPPORTED_PACK_SCHEMA", String(manifest.get("id", "")), "pack.json 的 schema_version 必须为整数 1。")

	# 4. 校验包 ID
	var id_raw: Variant = manifest.get("id", "")
	if not (id_raw is String) or not is_valid_namespace(String(id_raw)):
		return _fail("INVALID_PACK_ID", String(id_raw), "pack.json 的 id 格式非法（须为小写字母开头的 2~48 位命名空间标识）。")
	var pack_id := String(id_raw)
	if RESERVED_PACK_IDS.has(pack_id):
		return _fail("RESERVED_PACK_ID", pack_id, "内容包禁止使用保留命名空间 ID：%s" % pack_id)

	# 5. 校验类别
	var kind_raw: Variant = manifest.get("kind", "")
	if not (kind_raw is String) or (kind_raw != "datapack" and kind_raw != "resourcepack"):
		return _fail("INVALID_PACK_KIND", pack_id, "pack.json 的 kind 必须为 datapack 或 resourcepack。")
	var kind_sn := StringName(String(kind_raw))

	# 6. 校验版本号与引擎兼容范围
	var ver_raw: Variant = manifest.get("version", "")
	if not (ver_raw is String) or parse_semver(String(ver_raw)).is_empty():
		return _fail("INVALID_PACK_VERSION", pack_id, "pack.json 的 version 必须为 MAJOR.MINOR.PATCH 语义化版本。")
	var version := String(ver_raw)

	var compat_raw: Variant = manifest.get("engine_compat", null)
	if not (compat_raw is Dictionary):
		return _fail("INVALID_ENGINE_COMPAT", pack_id, "pack.json 缺少有效的 engine_compat 对象。")
	var compat: Dictionary = compat_raw
	for ck in compat:
		if String(ck) != "min" and String(ck) != "max":
			return _fail("INVALID_ENGINE_COMPAT", pack_id, "engine_compat 仅允许 min / max 字段。")
	var min_ver_raw: Variant = compat.get("min", "")
	if not (min_ver_raw is String) or parse_semver(String(min_ver_raw)).is_empty():
		return _fail("INVALID_ENGINE_COMPAT", pack_id, "engine_compat.min 必须为有效语义化版本。")
	var max_ver := ""
	if compat.has("max"):
		var max_ver_raw: Variant = compat.get("max", "")
		if not (max_ver_raw is String) or parse_semver(String(max_ver_raw)).is_empty():
			return _fail("INVALID_ENGINE_COMPAT", pack_id, "engine_compat.max 必须为有效语义化版本。")
		max_ver = String(max_ver_raw)
		if compare_semver(String(min_ver_raw), max_ver) > 0:
			return _fail("INVALID_ENGINE_COMPAT", pack_id, "engine_compat.min 不能大于 engine_compat.max。")
	if not is_version_in_range(engine_version, String(min_ver_raw), max_ver):
		return _fail(
			"ENGINE_VERSION_INCOMPATIBLE",
			pack_id,
			"内容包要求引擎版本 [%s, %s]，当前版本 %s 不满足。" % [String(min_ver_raw), max_ver if not max_ver.is_empty() else "*", engine_version]
		)

	# 7. 校验依赖声明
	var deps_out: Array[Dictionary] = []
	var dep_seen: Dictionary = {}
	if manifest.has("dependencies"):
		var deps_raw: Variant = manifest["dependencies"]
		if not (deps_raw is Array):
			return _fail("INVALID_DEPENDENCIES", pack_id, "dependencies 必须为数组。")
		for dep_item in deps_raw:
			if not (dep_item is Dictionary):
				return _fail("INVALID_DEPENDENCIES", pack_id, "dependencies 元素必须为对象。")
			var dep_dict: Dictionary = dep_item
			for dk in dep_dict:
				var dks := String(dk)
				if dks != "id" and dks != "min_version" and dks != "max_version":
					return _fail("INVALID_DEPENDENCIES", pack_id, "依赖项包含未知字段：%s" % dks)
			var dep_id_raw: Variant = dep_dict.get("id", "")
			if not (dep_id_raw is String) or not is_valid_namespace(String(dep_id_raw)):
				return _fail("INVALID_DEPENDENCIES", pack_id, "依赖项 id 非法。")
			var dep_id := String(dep_id_raw)
			if dep_id == pack_id:
				return _fail("SELF_DEPENDENCY", pack_id, "内容包不能依赖自身。")
			if dep_seen.has(dep_id):
				return _fail("DUPLICATE_DEPENDENCY", pack_id, "存在重复依赖项：%s" % dep_id)
			dep_seen[dep_id] = true
			var dep_min := ""
			if dep_dict.has("min_version"):
				if not (dep_dict["min_version"] is String) or parse_semver(String(dep_dict["min_version"])).is_empty():
					return _fail("INVALID_DEPENDENCIES", pack_id, "依赖 %s 的 min_version 非法。" % dep_id)
				dep_min = String(dep_dict["min_version"])
			var dep_max := ""
			if dep_dict.has("max_version"):
				if not (dep_dict["max_version"] is String) or parse_semver(String(dep_dict["max_version"])).is_empty():
					return _fail("INVALID_DEPENDENCIES", pack_id, "依赖 %s 的 max_version 非法。" % dep_id)
				dep_max = String(dep_dict["max_version"])
			if not dep_min.is_empty() and not dep_max.is_empty() and compare_semver(dep_min, dep_max) > 0:
				return _fail("INVALID_DEPENDENCIES", pack_id, "依赖 %s 的版本上下界矛盾。" % dep_id)
			deps_out.append({"id": dep_id, "min_version": dep_min, "max_version": dep_max})

	# 8. 校验覆写声明（datapack 必须精确到 category/namespace:id，resourcepack 为 namespace:id）
	var overrides_out: Array[String] = []
	var override_seen: Dictionary = {}
	if manifest.has("overrides"):
		var ov_raw: Variant = manifest["overrides"]
		if not (ov_raw is Array):
			return _fail("INVALID_OVERRIDES", pack_id, "overrides 必须为字符串数组。")
		for ov in ov_raw:
			if not (ov is String):
				return _fail("INVALID_OVERRIDES", pack_id, "overrides 目标必须为字符串：%s" % str(ov))
			var ovs := String(ov)
			var valid_ov := (
				is_valid_category_target(ovs)
				if kind_sn == PackDescriptor.KIND_DATAPACK
				else is_valid_scoped_id(ovs)
			)
			if not valid_ov:
				return _fail("INVALID_OVERRIDES", pack_id, "overrides 目标 ID 格式非法：%s" % ovs)
			if not override_seen.has(ovs):
				override_seen[ovs] = true
				overrides_out.append(ovs)

	# 9. 校验向下兼容旧版本声明（必须严格低于当前版本且无重复，杜绝反向降级绕过）
	var compat_from_out: Array[String] = []
	var compat_seen: Dictionary = {}
	if manifest.has("compatible_from_versions"):
		var cf_raw: Variant = manifest["compatible_from_versions"]
		if not (cf_raw is Array):
			return _fail("INVALID_COMPAT_VERSIONS", pack_id, "compatible_from_versions 必须为语义化版本字符串数组。")
		for cv in cf_raw:
			if not (cv is String) or parse_semver(String(cv)).is_empty():
				return _fail("INVALID_COMPAT_VERSIONS", pack_id, "compatible_from_versions 包含非法版本号：%s" % str(cv))
			var cvs := String(cv)
			if compare_semver(cvs, version) >= 0:
				return _fail("INVALID_COMPAT_VERSIONS", pack_id, "compatible_from_versions 仅允许声明低于当前版本 %s 的旧版本：%s" % [version, cvs])
			if compat_seen.has(cvs):
				return _fail("INVALID_COMPAT_VERSIONS", pack_id, "compatible_from_versions 包含重复版本号：%s" % cvs)
			compat_seen[cvs] = true
			compat_from_out.append(cvs)

	# 10. 审计包内全部文件白名单，并解析有效载荷
	var files: PackedStringArray = source.list_files()
	var parsed_data: Dictionary = {}
	for cat in ContentRegistry.CATEGORIES:
		parsed_data[cat] = {}
	var parsed_resources: Dictionary = {}

	for rel_path in files:
		if rel_path == "pack.json" or rel_path == "README.md" or rel_path == "LICENSE" or rel_path == "LICENSE.txt":
			continue

		if kind_sn == PackDescriptor.KIND_DATAPACK:
			var dp_err := _parse_datapack_file(source, pack_id, rel_path, parsed_data)
			if not dp_err.is_empty():
				return dp_err
		else:
			var rp_err := _parse_resourcepack_file(source, pack_id, rel_path, parsed_resources)
			if not rp_err.is_empty():
				return rp_err

	var desc := PackDescriptor.new()
	desc.id = pack_id
	desc.kind = kind_sn
	desc.version = version
	desc.engine_compat_min = String(min_ver_raw)
	desc.engine_compat_max = max_ver
	desc.dependencies = deps_out
	desc.declared_overrides = PackedStringArray(overrides_out)
	desc.compatible_from_versions = PackedStringArray(compat_from_out)
	desc.content_sha256 = source.compute_content_sha256()
	desc.source_kind = source.source_kind
	desc.source_label = source.source_label

	return {
		"ok": true,
		"descriptor": desc,
		"data": parsed_data,
		"resources": parsed_resources,
		"source": source,
	}


static func merge_packs(
	base_definitions: Dictionary,
	base_resources: Dictionary,
	parsed_packs: Array[Dictionary],
	open_override_targets: Dictionary,
	open_resource_targets: Dictionary
) -> Dictionary:
	var entries: Dictionary = {}
	var owners: Dictionary = {}
	for cat in ContentRegistry.CATEGORIES:
		entries[cat] = {}
		owners[cat] = {}
		var base_cat: Variant = base_definitions.get(cat, {})
		if base_cat is Dictionary:
			for entry_id in base_cat:
				var eid := String(entry_id)
				if not is_valid_scoped_id(eid):
					return _fail("INVALID_BASE_ENTRY_ID", "base", "基础内容 ID 格式非法：%s" % eid)
				var payload: Variant = base_cat[entry_id]
				if not (payload is Dictionary):
					return _fail("INVALID_BASE_ENTRY", "base", "基础内容 %s 必须为字典对象。" % eid)
				entries[cat][eid] = (payload as Dictionary).duplicate(true)
				owners[cat][eid] = "base"

	var resources: Dictionary = {}
	var resource_owners: Dictionary = {}
	var resource_winners: Dictionary = {}
	for res_id in base_resources:
		var rid := String(res_id)
		if not is_valid_scoped_id(rid):
			return _fail("INVALID_BASE_RESOURCE_ID", "base", "基础资源 ID 格式非法：%s" % rid)
		var rval: Variant = base_resources[res_id]
		if not (rval is Dictionary):
			return _fail("INVALID_BASE_RESOURCE", "base", "基础资源 %s 必须为字典对象。" % rid)
		resources[rid] = (rval as Dictionary).duplicate(true)
		resource_owners[rid] = "base"

	# 按玩家加载顺序校验：datapack 只能依赖 datapack（禁止依赖 resourcepack），resourcepack 可依赖任一前置包
	var all_parsed_by_id: Dictionary = {}
	for b in parsed_packs:
		var bdesc: PackDescriptor = b["descriptor"]
		if not all_parsed_by_id.has(bdesc.id):
			all_parsed_by_id[bdesc.id] = {
				"label": bdesc.source_label,
				"kind": bdesc.kind,
			}
	var seen_pack_sources: Dictionary = {}
	var loaded_datapack_versions: Dictionary = {}
	var loaded_all_versions: Dictionary = {}
	var datapacks: Array[PackDescriptor] = []
	var resourcepacks: Array[PackDescriptor] = []

	for bundle in parsed_packs:
		var desc: PackDescriptor = bundle["descriptor"]
		var src_tag := "（%s）" % desc.source_label if not desc.source_label.is_empty() else ""
		if seen_pack_sources.has(desc.id):
			var prev_src := String(seen_pack_sources[desc.id])
			var dup_msg := (
				"重复加载同名内容包 %s（来源 %s 与 %s），请移除重复包。" % [desc.id, prev_src, desc.source_label]
				if (not prev_src.is_empty() and not desc.source_label.is_empty())
				else "重复加载同名内容包：%s" % desc.id
			)
			return _fail_bundle("DUPLICATE_PACK_ID", desc, bundle, dup_msg)

		for dep in desc.dependencies:
			var dep_id := String(dep["id"])
			if desc.kind == PackDescriptor.KIND_DATAPACK:
				if not loaded_datapack_versions.has(dep_id):
					if loaded_all_versions.has(dep_id):
						return _fail_bundle("INVALID_DEPENDENCY_KIND", desc, bundle, "玩法包 %s%s 禁止依赖纯表现资源包 %s。" % [desc.id, src_tag, dep_id])
					if all_parsed_by_id.has(dep_id):
						var dep_info: Dictionary = all_parsed_by_id[dep_id] as Dictionary
						var dep_src := String(dep_info.get("label", ""))
						var dep_tag := "（%s）" % dep_src if not dep_src.is_empty() else ""
						if String(dep_info.get("kind", "")) != PackDescriptor.KIND_DATAPACK:
							return _fail_bundle("INVALID_DEPENDENCY_KIND", desc, bundle, "玩法包 %s%s 禁止依赖纯表现资源包 %s%s。" % [desc.id, src_tag, dep_id, dep_tag])
						return _fail_bundle(
							"MISSING_OR_OUT_OF_ORDER_DEPENDENCY",
							desc,
							bundle,
							"内容包 %s%s 依赖的前置包 %s%s 当前排在其之后，请调整加载顺序将前置包放到前面。" % [desc.id, src_tag, dep_id, dep_tag]
						)
					return _fail_bundle("MISSING_OR_OUT_OF_ORDER_DEPENDENCY", desc, bundle, "内容包 %s%s 缺少必需的前置包 %s，请安装该前置包或停用 %s。" % [desc.id, src_tag, dep_id, desc.id])
			else:
				if not loaded_all_versions.has(dep_id):
					if all_parsed_by_id.has(dep_id):
						var dep_info_r: Dictionary = all_parsed_by_id[dep_id] as Dictionary
						var dep_src_r := String(dep_info_r.get("label", ""))
						var dep_tag_r := "（%s）" % dep_src_r if not dep_src_r.is_empty() else ""
						return _fail_bundle(
							"MISSING_OR_OUT_OF_ORDER_DEPENDENCY",
							desc,
							bundle,
							"资源包 %s%s 依赖的前置包 %s%s 当前排在其之后，请调整加载顺序将前置包放到前面。" % [desc.id, src_tag, dep_id, dep_tag_r]
						)
					return _fail_bundle("MISSING_OR_OUT_OF_ORDER_DEPENDENCY", desc, bundle, "资源包 %s%s 缺少必需的前置包 %s，请安装该前置包或停用 %s。" % [desc.id, src_tag, dep_id, desc.id])
			var actual_ver := String(loaded_all_versions[dep_id])
			if not is_version_in_range(actual_ver, String(dep["min_version"]), String(dep["max_version"])):
				return _fail_bundle(
					"DEPENDENCY_VERSION_MISMATCH",
					desc,
					bundle,
					"内容包 %s%s 依赖的 %s 版本为 %s，不满足约束 [%s, %s]。" % [desc.id, src_tag, dep_id, actual_ver, String(dep["min_version"]), String(dep["max_version"])]
				)

		var declared_ov_set: Dictionary = {}
		for ov in desc.declared_overrides:
			declared_ov_set[ov] = true

		if desc.kind == PackDescriptor.KIND_DATAPACK:
			var pdata: Dictionary = bundle["data"]
			for cat in ContentRegistry.CATEGORIES:
				var cat_items: Dictionary = pdata.get(cat, {})
				for entry_id in cat_items:
					var eid := String(entry_id)
					var entry_payload: Dictionary = cat_items[eid]
					var existing_table: Dictionary = entries[cat]
					var target_ns := eid.get_slice(":", 0)
					if existing_table.has(eid):
						var exact_target := cat + "/" + eid
						if not bool(open_override_targets.get(exact_target, false)):
							return _fail_bundle("OVERRIDE_NOT_ALLOWED", desc, bundle, "内容包 %s%s 尝试覆写未开放的目标 %s。" % [desc.id, src_tag, exact_target])
						if not declared_ov_set.has(exact_target):
							return _fail_bundle("UNDECLARED_OVERRIDE", desc, bundle, "内容包 %s%s 覆写了 %s 但未在 pack.json.overrides 中精确声明。" % [desc.id, src_tag, exact_target])
						existing_table[eid] = entry_payload.duplicate(true)
						owners[cat][eid] = desc.id
					else:
						if target_ns != desc.id:
							return _fail_bundle("FOREIGN_NAMESPACE_ADD", desc, bundle, "内容包 %s%s 只能在自身命名空间新增条目，禁止新增 %s。" % [desc.id, src_tag, eid])
						existing_table[eid] = entry_payload.duplicate(true)
						owners[cat][eid] = desc.id
			datapacks.append(desc)
			loaded_datapack_versions[desc.id] = desc.version
		else:
			var pres: Dictionary = bundle["resources"]
			var psrc: RefCounted = bundle.get("source", null) as RefCounted
			for res_id in pres:
				var rid := String(res_id)
				var res_payload: Dictionary = pres[rid]
				var target_ns := rid.get_slice(":", 0)
				if resources.has(rid):
					if not bool(open_resource_targets.get(rid, false)):
						return _fail_bundle("RESOURCE_OVERRIDE_NOT_ALLOWED", desc, bundle, "资源包 %s%s 尝试覆写未开放的资源目标 %s。" % [desc.id, src_tag, rid])
					if not declared_ov_set.has(rid):
						return _fail_bundle("UNDECLARED_OVERRIDE", desc, bundle, "资源包 %s%s 覆写了 %s 但未在 pack.json.overrides 中声明。" % [desc.id, src_tag, rid])
					resources[rid] = res_payload.duplicate(true)
					resource_owners[rid] = desc.id
				else:
					if target_ns != desc.id:
						return _fail_bundle("FOREIGN_NAMESPACE_ADD", desc, bundle, "资源包 %s%s 只能在自身命名空间新增资源，禁止新增 %s。" % [desc.id, src_tag, rid])
					resources[rid] = res_payload.duplicate(true)
					resource_owners[rid] = desc.id
				if psrc != null:
					resource_winners[rid] = {
						"source": psrc,
						"asset_path": String(res_payload.get("asset_path", "")),
						"sha256": String(res_payload.get("sha256", "")),
					}
			resourcepacks.append(desc)

		seen_pack_sources[desc.id] = desc.source_label
		loaded_all_versions[desc.id] = desc.version

	# 仅提取最终胜出 resourcepack 条目的去重原始字节（按内容 SHA-256 去重，防止多键别名拷贝放大 DoS），
	# 合并返回后所有 PackSource 立即脱离作用域释放，不长期驻留被覆盖资源或 datapack JSON 原文。
	var resource_blobs: Dictionary = {}
	var resource_blob_keys: Dictionary = {}
	for rid in resource_winners:
		var win: Dictionary = resource_winners[rid]
		var w_src: RefCounted = win["source"] as RefCounted
		var w_path := String(win["asset_path"])
		var w_sha := String(win["sha256"])
		if w_src == null or w_path.is_empty() or w_sha.is_empty():
			continue
		if not resource_blobs.has(w_sha):
			resource_blobs[w_sha] = w_src.read_bytes(w_path)
		resource_blob_keys[rid] = w_sha

	var fingerprint := compute_datapack_fingerprint(datapacks)
	var registry := ContentRegistry.new()
	registry._seal_from_merger(
		entries,
		owners,
		resources,
		resource_owners,
		datapacks,
		resourcepacks,
		fingerprint,
		resource_blobs,
		resource_blob_keys
	)
	return {"ok": true, "registry": registry}


static func compute_datapack_fingerprint(datapacks: Array[PackDescriptor]) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(("dp_chain_v1:%d\n" % datapacks.size()).to_utf8_buffer())
	for desc in datapacks:
		var line := "%s@%s#%s\n" % [desc.id, desc.version, desc.content_sha256]
		ctx.update(line.to_utf8_buffer())
	return ctx.finish().hex_encode()


static func is_valid_namespace(text: String) -> bool:
	if text.length() < 2 or text.length() > 48:
		return false
	var first := text.unicode_at(0)
	if first < 97 or first > 122:
		return false
	for idx in range(1, text.length()):
		var c := text.unicode_at(idx)
		var ok := (c >= 97 and c <= 122) or (c >= 48 and c <= 57) or c == 95 or c == 45
		if not ok:
			return false
	return true


static func is_valid_scoped_id(text: String) -> bool:
	var parts := text.split(":")
	if parts.size() != 2:
		return false
	var ns := parts[0]
	var local := parts[1]
	if not is_valid_namespace(ns):
		return false
	if local.is_empty() or local.length() > 64:
		return false
	if local.begins_with("/") or local.ends_with("/") or local.contains("//"):
		return false
	for seg in local.split("/"):
		if seg.is_empty() or seg == "." or seg == "..":
			return false
		var first := seg.unicode_at(0)
		if not ((first >= 97 and first <= 122) or (first >= 48 and first <= 57)):
			return false
		for idx in range(seg.length()):
			var c := seg.unicode_at(idx)
			var ok := (c >= 97 and c <= 122) or (c >= 48 and c <= 57) or c == 95 or c == 45
			if not ok:
				return false
	return true


static func is_valid_category_target(text: String) -> bool:
	var slash_pos := text.find("/")
	if slash_pos <= 0:
		return false
	var category := text.substr(0, slash_pos)
	var scoped_id := text.substr(slash_pos + 1)
	var cat_ok := false
	for c in ContentRegistry.CATEGORIES:
		if c == category:
			cat_ok = true
			break
	return cat_ok and is_valid_scoped_id(scoped_id)


static func parse_semver(ver: String) -> PackedInt32Array:
	var parts := ver.split(".")
	if parts.size() != 3:
		return PackedInt32Array()
	var nums := PackedInt32Array()
	for part in parts:
		if part.is_empty() or part.length() > 9 or (part.length() > 1 and part.begins_with("0")):
			return PackedInt32Array()
		for idx in range(part.length()):
			var c := part.unicode_at(idx)
			if c < 48 or c > 57:
				return PackedInt32Array()
		var n := int(part)
		if n < 0 or n > MAX_SEMVER_COMPONENT:
			return PackedInt32Array()
		nums.append(n)
	return nums


static func compare_semver(a: String, b: String) -> int:
	var pa := parse_semver(a)
	var pb := parse_semver(b)
	if pa.size() != 3 or pb.size() != 3:
		return 0
	for i in range(3):
		if pa[i] < pb[i]:
			return -1
		if pa[i] > pb[i]:
			return 1
	return 0


static func is_version_in_range(actual: String, min_ver: String, max_ver: String) -> bool:
	if parse_semver(actual).is_empty():
		return false
	if not min_ver.is_empty() and compare_semver(actual, min_ver) < 0:
		return false
	if not max_ver.is_empty() and compare_semver(actual, max_ver) > 0:
		return false
	return true


static func _parse_datapack_file(
	source: RefCounted,
	pack_id: String,
	rel_path: String,
	parsed_data: Dictionary
) -> Dictionary:
	if not rel_path.begins_with("data/") or not rel_path.to_lower().ends_with(".json"):
		return _fail("FORBIDDEN_FILE_TYPE", pack_id, "datapack 仅允许在 data/<类别>/ 下放置 .json 文件，禁止：%s" % rel_path)
	var segments := rel_path.split("/")
	if segments.size() < 3:
		return _fail("INVALID_DATA_LAYOUT", pack_id, "datapack 文件路径缺少类别目录：%s" % rel_path)
	var category := segments[1]
	if not parsed_data.has(category):
		return _fail("UNKNOWN_CONTENT_CATEGORY", pack_id, "未知内容类别 %s（文件 %s）。" % [category, rel_path])

	var utf8_res: Dictionary = source.read_utf8(rel_path)
	if not bool(utf8_res.get("ok", false)):
		return _fail("INVALID_DATA_JSON", pack_id, "数据文件 UTF-8 解码失败：%s" % rel_path)
	var parser := JSON.new()
	if parser.parse(String(utf8_res["text"])) != OK or not (parser.data is Dictionary):
		return _fail("INVALID_DATA_JSON", pack_id, "数据文件顶层必须是合法 JSON 对象：%s" % rel_path)
	var obj: Dictionary = parser.data

	var forbidden_hit := _find_forbidden_key_recursive(obj, 0)
	if not forbidden_hit.is_empty():
		return _fail("FORBIDDEN_WRITE_EDGE_OR_CODE", pack_id, "数据文件 %s 禁止包含代码或写边字段：%s" % [rel_path, forbidden_hit])

	var entry_id_raw: Variant = obj.get("id", "")
	if not (entry_id_raw is String) or not is_valid_scoped_id(String(entry_id_raw)):
		return _fail("INVALID_ENTRY_ID", pack_id, "数据文件 %s 缺少合法的 namespace:local_id 格式 id 字段。" % rel_path)
	var entry_id := String(entry_id_raw)
	var cat_map: Dictionary = parsed_data[category]
	if cat_map.has(entry_id):
		return _fail("DUPLICATE_ENTRY_IN_PACK", pack_id, "包内存在重复条目 ID：%s（文件 %s）。" % [entry_id, rel_path])
	cat_map[entry_id] = obj
	return {}


static func _parse_resourcepack_file(
	source: RefCounted,
	pack_id: String,
	rel_path: String,
	parsed_resources: Dictionary
) -> Dictionary:
	if rel_path == "resources.json":
		var utf8_res: Dictionary = source.read_utf8(rel_path)
		if not bool(utf8_res.get("ok", false)):
			return _fail("INVALID_RESOURCE_INDEX", pack_id, "resources.json UTF-8 解码失败。")
		var parser := JSON.new()
		if parser.parse(String(utf8_res["text"])) != OK or not (parser.data is Dictionary):
			return _fail("INVALID_RESOURCE_INDEX", pack_id, "resources.json 顶层必须是合法 JSON 对象。")
		var obj: Dictionary = parser.data
		if obj.size() > MAX_RESOURCE_MAPPINGS:
			return _fail("RESOURCE_MAPPING_LIMIT_EXCEEDED", pack_id, "resources.json 映射条目数超过上限（%d）。" % MAX_RESOURCE_MAPPINGS)
		var forbidden_hit := _find_forbidden_key_recursive(obj, 0)
		if not forbidden_hit.is_empty():
			return _fail("FORBIDDEN_WRITE_EDGE_OR_CODE", pack_id, "resources.json 禁止包含代码或写边字段：%s" % forbidden_hit)
		for res_id in obj:
			var rid := String(res_id)
			if not is_valid_scoped_id(rid):
				return _fail("INVALID_RESOURCE_ID", pack_id, "resources.json 资源 ID 非法：%s" % rid)
			var target_path_raw: Variant = obj[res_id]
			if not (target_path_raw is String):
				return _fail("INVALID_RESOURCE_MAPPING", pack_id, "resources.json 映射值必须为相对资产路径：%s" % rid)
			var target_path := String(target_path_raw)
			if not target_path.begins_with("assets/") or not source.has_file(target_path):
				return _fail("MISSING_RESOURCE_ASSET", pack_id, "resources.json 引用的资产文件不存在或不在 assets/ 下：%s" % target_path)
			var ext := target_path.get_extension().to_lower()
			if not ALLOWED_RESOURCE_EXTS.has(ext):
				return _fail("FORBIDDEN_FILE_TYPE", pack_id, "resourcepack 禁止该资产扩展名：%s" % target_path)
			# 复用源对象缓存的尺寸与 SHA-256，防止多键指向同一大文件触发拷贝/哈希放大 DoS
			parsed_resources[rid] = {
				"id": rid,
				"asset_path": target_path,
				"extension": ext,
				"byte_size": int(source.get_file_size(target_path)),
				"sha256": String(source.get_file_sha256(target_path)),
			}
		return {}

	if not rel_path.begins_with("assets/"):
		return _fail("FORBIDDEN_FILE_TYPE", pack_id, "resourcepack 仅允许 resources.json 与 assets/ 下静态资产，禁止：%s" % rel_path)
	var file_ext := rel_path.get_extension().to_lower()
	if not ALLOWED_RESOURCE_EXTS.has(file_ext):
		return _fail("FORBIDDEN_FILE_TYPE", pack_id, "resourcepack 禁止包含可执行或脚本类文件：%s" % rel_path)
	return {}


static func _find_forbidden_key_recursive(value: Variant, depth: int) -> String:
	if depth > MAX_JSON_DEPTH:
		return "<max_depth_exceeded>"
	if value is Dictionary:
		for k in value:
			var ks := String(k)
			if FORBIDDEN_CODE_OR_EDGE_KEYS.has(ks):
				return ks
			var nested := _find_forbidden_key_recursive(value[k], depth + 1)
			if not nested.is_empty():
				return nested
	elif value is Array:
		for item in value:
			var nested := _find_forbidden_key_recursive(item, depth + 1)
			if not nested.is_empty():
				return nested
	return ""


static func _as_exact_int(value: Variant) -> int:
	if value is int:
		return value
	if value is float:
		var f: float = value
		if is_nan(f) or is_inf(f) or floor(f) != f:
			return -1
		if absf(f) > 9007199254740991.0:
			return -1
		return int(f)
	return -1


static func _fail(code: String, pack_id: String, message: String) -> Dictionary:
	return {
		"ok": false,
		"diagnostic": {
			"code": code,
			"pack_id": pack_id,
			"message": message,
		},
	}


static func _fail_bundle(code: String, desc: PackDescriptor, bundle: Dictionary, message: String) -> Dictionary:
	var diag: Dictionary = {
		"code": code,
		"pack_id": desc.id if desc != null else "",
		"message": message,
	}
	if desc != null and not desc.source_label.is_empty():
		diag["source_label"] = desc.source_label
	var sidx := int(bundle.get("source_index", -1))
	if sidx >= 0:
		diag["source_index"] = sidx
	return {
		"ok": false,
		"diagnostic": diag,
	}
