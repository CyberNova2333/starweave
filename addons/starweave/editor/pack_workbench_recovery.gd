# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
@tool
extends RefCounted
## 玩家内容包工作台原子保存与隔离恢复辅助（Step 5D 批 3B 定向纠偏 · ADR-0017）：
## - 统一提供面向 PackProjectResource 及 5B 外部 .tres 资源的原子写盘、全存储属性回读核验与磁盘等价判定；
## - 保留 3A 既定单文件工程恢复副本（<base>/<key>.tres），并在存在外部资源恢复项时使用独立目录
##   （<base>/<key>_ext/index.json + 逐文件 .tres 副本），仅在确实有外部恢复项时创建目录；
## - 恢复时原位写回原活 Resource 实例（剥离备份 :: 子路径，保留外链 ext_resource 原始身份与共享引用，绝不克隆或扁平化）。

const _MAX_DEPTH := 24
const _EXT_INDEX_SCHEMA_VERSION := 1

static var _staged_seq: int = 0


static func normalize_res_path(p: String) -> String:
	var s := p.strip_edges().replace("\\", "/")
	if s.is_empty():
		return ""
	if s.begins_with("res://"):
		return "res://" + s.substr(6).simplify_path().trim_prefix("/")
	return s.simplify_path()


static func resolve_owning_external_path(raw_path: String) -> String:
	var p := raw_path.strip_edges()
	if p.is_empty():
		return ""
	var sub_idx := p.find("::")
	if sub_idx >= 0:
		p = p.substr(0, sub_idx)
	return normalize_res_path(p)


static func to_abs_path(p: String) -> String:
	var clean := p.strip_edges()
	if clean.begins_with("res://") or clean.begins_with("user://"):
		return ProjectSettings.globalize_path(clean)
	return clean


static func resolve_recovery_base_dir(override_dir: String) -> String:
	var base_dir := override_dir.strip_edges()
	if not base_dir.is_empty():
		return base_dir
	var user_dir := OS.get_user_data_dir()
	if not user_dir.is_empty():
		return user_dir.path_join("pack_workbench_recovery")
	return OS.get_temp_dir().path_join("pack_workbench_recovery")


static func project_recovery_key(target_project_path: String) -> String:
	var norm_p := resolve_owning_external_path(target_project_path)
	var abs_p := to_abs_path(norm_p).simplify_path()
	return abs_p.sha256_text().substr(0, 24)


static func project_backup_path(target_project_path: String, override_dir: String) -> String:
	var base_dir := resolve_recovery_base_dir(override_dir)
	return base_dir.path_join("%s.tres" % project_recovery_key(target_project_path))


static func ext_recovery_dir(target_project_path: String, override_dir: String) -> String:
	var base_dir := resolve_recovery_base_dir(override_dir)
	return base_dir.path_join("%s_ext" % project_recovery_key(target_project_path))


## 原子写入并回读核验单个外部资源：
## - 先核验目标不是符号链接且已有文件具备写权限（避免父目录可写却覆写只读文件）；
## - 写入同目录隐藏临时文件 -> 核验非空 -> 保留原 UID -> CACHE_MODE_IGNORE 全存储字段回读校验 -> 保留权限 -> rename 替换。
static func save_resource_atomic(res: Resource, path: String) -> Error:
	if res == null:
		return ERR_INVALID_PARAMETER
	var clean := path.strip_edges()
	if clean.is_empty():
		return ERR_INVALID_PARAMETER
	var base_dir := clean.get_base_dir()
	var file_name := clean.get_file()
	if base_dir.is_empty() or file_name.is_empty():
		return ERR_INVALID_PARAMETER
	var parent := DirAccess.open(base_dir)
	if parent == null or parent.is_link(file_name):
		return ERR_CANT_OPEN
	var abs_target := to_abs_path(clean)
	if DirAccess.dir_exists_absolute(abs_target):
		return ERR_CANT_OPEN
	var exists := FileAccess.file_exists(clean)
	if exists:
		var original := FileAccess.open(clean, FileAccess.READ_WRITE)
		if original == null:
			return FileAccess.get_open_error()
		original.close()

	var ext := clean.get_extension()
	if ext.is_empty():
		ext = "tres"
	_staged_seq += 1
	var staged := base_dir.path_join(".pack_save_%d_%d_%d.%s" % [OS.get_process_id(), Time.get_ticks_usec(), _staged_seq, ext])
	var attempt := 0
	while (parent.file_exists(staged.get_file()) or parent.is_link(staged.get_file())) and attempt < 8:
		attempt += 1
		_staged_seq += 1
		staged = base_dir.path_join(".pack_save_%d_%d_%d.%s" % [OS.get_process_id(), Time.get_ticks_usec(), _staged_seq, ext])
	if parent.file_exists(staged.get_file()) or parent.is_link(staged.get_file()):
		return ERR_ALREADY_EXISTS

	var orig_uid := ResourceLoader.get_resource_uid(clean) if exists else ResourceUID.INVALID_ID
	var temp_uid := ResourceUID.INVALID_ID
	var err := ResourceSaver.save(res, staged)
	if err == OK:
		var f := FileAccess.open(staged, FileAccess.READ)
		if f == null or f.get_length() == 0:
			err = ERR_FILE_CANT_WRITE
		if f != null:
			f.close()
	if err == OK and clean.begins_with("res://"):
		temp_uid = ResourceLoader.get_resource_uid(staged)
	if err == OK and exists and orig_uid != ResourceUID.INVALID_ID:
		err = ResourceSaver.set_uid(staged, orig_uid)
	if err == OK:
		var check := ResourceLoader.load(staged, "", ResourceLoader.CACHE_MODE_IGNORE)
		if check == null or check.get_class() != res.get_class() or check.get_script() != res.get_script():
			err = ERR_FILE_CORRUPT
		elif res.get_script() != null and not storage_properties_match(res, check):
			err = ERR_FILE_CORRUPT
	if err == OK and exists and (OS.has_feature("linuxbsd") or OS.has_feature("macos") or OS.has_feature("bsd")):
		var orig_perms := FileAccess.get_unix_permissions(clean)
		if orig_perms > 0:
			err = FileAccess.set_unix_permissions(staged, orig_perms)
	if err == OK:
		err = parent.rename(staged.get_file(), file_name)
	if err == OK and clean.begins_with("res://"):
		var final_uid := ResourceLoader.get_resource_uid(clean)
		if final_uid != ResourceUID.INVALID_ID:
			if ResourceUID.has_id(final_uid):
				ResourceUID.set_id(final_uid, clean)
			else:
				ResourceUID.add_id(final_uid, clean)
		if temp_uid != ResourceUID.INVALID_ID and temp_uid != final_uid and ResourceUID.has_id(temp_uid) and ResourceUID.get_id_path(temp_uid) == staged:
			ResourceUID.remove_id(temp_uid)
	if err != OK:
		if clean.begins_with("res://"):
			if temp_uid != ResourceUID.INVALID_ID and ResourceUID.has_id(temp_uid) and ResourceUID.get_id_path(temp_uid) == staged:
				if exists and orig_uid != ResourceUID.INVALID_ID and temp_uid == orig_uid:
					ResourceUID.set_id(orig_uid, clean)
				else:
					ResourceUID.remove_id(temp_uid)
			if exists and orig_uid != ResourceUID.INVALID_ID and ResourceUID.has_id(orig_uid) and ResourceUID.get_id_path(orig_uid) == staged:
				ResourceUID.set_id(orig_uid, clean)
		if FileAccess.file_exists(staged):
			parent.remove(staged.get_file())
	return err


## 判断内存中的自定义脚本资源是否与磁盘当前文件在全部存储属性上完全一致（供禁用插件识别“已撤销回干净态”）。
static func does_resource_match_disk(res: Resource, path: String) -> bool:
	if res == null:
		return false
	var clean := path.strip_edges()
	var abs_p := to_abs_path(clean)
	if clean.is_empty() or not FileAccess.file_exists(abs_p):
		return false
	var disk_copy := ResourceLoader.load(clean, "", ResourceLoader.CACHE_MODE_IGNORE)
	if disk_copy == null or disk_copy.get_class() != res.get_class() or disk_copy.get_script() != res.get_script():
		return false
	return storage_properties_match(res, disk_copy)


## 递归核对两个 Resource 的全部 PROPERTY_USAGE_STORAGE 属性：
## - 外链 Resource 按规范化路径核对身份（避免 CACHE_MODE_IGNORE 指针不等误判）；
## - 内嵌子资源（空路径或含 ::）递归核对全部存储属性，捕获截断丢字段或内嵌动作参数差异。
static func storage_properties_match(expected: Resource, actual: Resource) -> bool:
	return _resources_match_rec(expected, actual, {}, 0)


static func _resources_match_rec(expected: Resource, actual: Resource, visited: Dictionary, depth: int) -> bool:
	if expected == null or actual == null:
		return expected == actual
	if depth > _MAX_DEPTH:
		return false
	if expected.get_class() != actual.get_class() or expected.get_script() != actual.get_script():
		return false
	var pair_key := "%d:%d" % [expected.get_instance_id(), actual.get_instance_id()]
	if visited.has(pair_key):
		return true
	visited[pair_key] = true

	for prop in expected.get_property_list():
		var usage := int(prop.get("usage", 0))
		if (usage & PROPERTY_USAGE_STORAGE) == 0:
			continue
		var pname := String(prop.get("name", ""))
		if pname.is_empty() or pname in ["script", "resource_local_to_scene", "resource_name", "resource_path"]:
			continue
		if not _values_match_rec(expected.get(pname), actual.get(pname), visited, depth + 1):
			return false
	return true


static func _values_match_rec(exp_v: Variant, act_v: Variant, visited: Dictionary, depth: int) -> bool:
	if depth > _MAX_DEPTH:
		return false
	if exp_v == null or act_v == null:
		return exp_v == null and act_v == null
	if exp_v is Resource:
		if not (act_v is Resource):
			return false
		var exp_r := exp_v as Resource
		var act_r := act_v as Resource
		if exp_r.get_class() != act_r.get_class() or exp_r.get_script() != act_r.get_script():
			return false
		var exp_path := exp_r.resource_path.strip_edges()
		var act_path := act_r.resource_path.strip_edges()
		var exp_ext := not exp_path.is_empty() and not exp_path.contains("::")
		var act_ext := not act_path.is_empty() and not act_path.contains("::")
		if exp_ext or act_ext:
			if exp_ext != act_ext:
				return false
			return resolve_owning_external_path(exp_path) == resolve_owning_external_path(act_path)
		return _resources_match_rec(exp_r, act_r, visited, depth + 1)
	if exp_v is Array:
		if not (act_v is Array):
			return false
		var ea := exp_v as Array
		var aa := act_v as Array
		if ea.size() != aa.size():
			return false
		for i in range(ea.size()):
			if not _values_match_rec(ea[i], aa[i], visited, depth + 1):
				return false
		return true
	if exp_v is Dictionary:
		if not (act_v is Dictionary):
			return false
		var ed := exp_v as Dictionary
		var ad := act_v as Dictionary
		if ed.size() != ad.size():
			return false
		for k in ed:
			if not ad.has(k):
				return false
			if not _values_match_rec(ed[k], ad[k], visited, depth + 1):
				return false
		return true
	if exp_v is PackedStringArray:
		return (act_v is PackedStringArray) and (act_v as PackedStringArray) == (exp_v as PackedStringArray)
	if exp_v is String or exp_v is StringName:
		return String(act_v) == String(exp_v) and typeof(exp_v) == typeof(act_v)
	if exp_v is float and act_v is float:
		var ef := float(exp_v)
		var af := float(act_v)
		if is_nan(ef) and is_nan(af):
			return true
		return ef == af
	if typeof(exp_v) != typeof(act_v):
		return false
	return exp_v == act_v


## 剥离备份文件中加载出的内嵌子资源 "::SubResource" 路径，绝不触碰外链 ext_resource。
static func detach_embedded_backup_paths(val: Variant, backup_file: String, visited: Dictionary, depth: int = 0) -> void:
	if depth > _MAX_DEPTH or val == null:
		return
	if val is Resource:
		var r := val as Resource
		var iid := r.get_instance_id()
		if visited.has(iid):
			return
		visited[iid] = true
		var rp := r.resource_path.strip_edges()
		if rp.contains("::"):
			if backup_file.is_empty() or resolve_owning_external_path(rp) == resolve_owning_external_path(backup_file):
				r.resource_path = ""
		elif not rp.is_empty() and (backup_file.is_empty() or resolve_owning_external_path(rp) != resolve_owning_external_path(backup_file)):
			# 外链共享资源：原样保留其 resource_path 与活对象身份，不深入修改
			return
		for prop in r.get_property_list():
			if (int(prop.get("usage", 0)) & PROPERTY_USAGE_STORAGE) == 0:
				continue
			var pname := String(prop.get("name", ""))
			if pname.is_empty() or pname in ["script", "resource_local_to_scene", "resource_name", "resource_path"]:
				continue
			detach_embedded_backup_paths(r.get(pname), backup_file, visited, depth + 1)
	elif val is Array:
		for elem in (val as Array):
			detach_embedded_backup_paths(elem, backup_file, visited, depth + 1)
	elif val is Dictionary:
		for k in (val as Dictionary):
			detach_embedded_backup_paths((val as Dictionary)[k], backup_file, visited, depth + 1)


## 原位将备份资源的全部存储属性还原至目标活 Resource 实例：
## - 保留目标实例与全部外链共享 Resource 的原始对象身份与 UID；
## - 对匹配类型的内嵌子资源（如对话节点及内嵌 ActionCallResource）递归原位更新，确保检查器与参数助手仍指向同一活对象；
## - 复制外层 Array / Dictionary 容器（保留类型化数组类型），绝不克隆外链 Resource。
static func copy_storage_properties_in_place(src_backup: Resource, dst_live: Resource, backup_file: String) -> void:
	if src_backup == null or dst_live == null:
		return
	detach_embedded_backup_paths(src_backup, backup_file, {}, 0)
	_copy_storage_properties_rec(src_backup, dst_live, backup_file, {}, 0)


static func _copy_storage_properties_rec(
	src_res: Resource,
	dst_res: Resource,
	backup_file: String,
	visited: Dictionary,
	depth: int
) -> void:
	if src_res == null or dst_res == null or depth > _MAX_DEPTH:
		return
	var pair_key := "%d:%d" % [src_res.get_instance_id(), dst_res.get_instance_id()]
	if visited.has(pair_key):
		return
	visited[pair_key] = true
	for prop in src_res.get_property_list():
		var usage := int(prop.get("usage", 0))
		if (usage & PROPERTY_USAGE_STORAGE) == 0:
			continue
		var pname := String(prop.get("name", ""))
		if pname.is_empty() or pname in ["script", "resource_local_to_scene", "resource_name", "resource_path"]:
			continue
		var src_val: Variant = src_res.get(pname)
		var dst_val: Variant = dst_res.get(pname)
		dst_res.set(pname, _merge_value_in_place(src_val, dst_val, backup_file, visited, depth + 1))


static func _is_embedded_subresource(res: Resource, backup_file: String) -> bool:
	if res == null:
		return false
	var rp := res.resource_path.strip_edges()
	if rp.is_empty() or rp.contains("::"):
		return true
	if not backup_file.is_empty() and resolve_owning_external_path(rp) == resolve_owning_external_path(backup_file):
		return true
	return false


static func _merge_value_in_place(
	src_val: Variant,
	dst_val: Variant,
	backup_file: String,
	visited: Dictionary,
	depth: int
) -> Variant:
	if depth > _MAX_DEPTH or src_val == null:
		return src_val
	if src_val is Resource:
		var sr := src_val as Resource
		if _is_embedded_subresource(sr, backup_file) and dst_val is Resource:
			var dr := dst_val as Resource
			if _is_embedded_subresource(dr, "") and sr.get_class() == dr.get_class() and sr.get_script() == dr.get_script():
				_copy_storage_properties_rec(sr, dr, backup_file, visited, depth + 1)
				return dr
		return sr
	if src_val is Array:
		var src_arr := src_val as Array
		var dup_arr := src_arr.duplicate(false)
		var dst_arr: Array = dst_val as Array if dst_val is Array else []
		for i in range(dup_arr.size()):
			var elem: Variant = dup_arr[i]
			var dst_elem: Variant = dst_arr[i] if i < dst_arr.size() else null
			if elem is Resource or elem is Array or elem is Dictionary:
				dup_arr[i] = _merge_value_in_place(elem, dst_elem, backup_file, visited, depth + 1)
		return dup_arr
	if src_val is Dictionary:
		var src_dict := src_val as Dictionary
		var dst_dict: Dictionary = dst_val as Dictionary if dst_val is Dictionary else {}
		var out_dict: Dictionary = {}
		for k in src_dict:
			out_dict[k] = _merge_value_in_place(src_dict[k], dst_dict.get(k, null), backup_file, visited, depth + 1)
		return out_dict
	return src_val


static func _is_safe_backup_filename(fname: String) -> bool:
	var clean := fname.strip_edges()
	return not clean.is_empty() and not clean.contains("/") and not clean.contains("\\") and not clean.contains("..")


static func _allocate_alt_backup_filename(ext_dir: String, hash16: String, ext: String) -> String:
	var seq := 2
	while seq < 1000:
		var candidate := "ext_%s_alt_%d.%s" % [hash16, seq, ext]
		if not FileAccess.file_exists(ext_dir.path_join(candidate)):
			return candidate
		seq += 1
	_staged_seq += 1
	return "ext_%s_alt_%d_%d.%s" % [hash16, Time.get_ticks_usec(), _staged_seq, ext]


static func write_project_backup(project_res: Resource, target_project_path: String, override_dir: String) -> Dictionary:
	if project_res == null or target_project_path.strip_edges().is_empty():
		return {"ok": false, "backup_path": "", "message": "未载入内容包工程。"}
	var backup := project_backup_path(target_project_path, override_dir)
	var err := DirAccess.make_dir_recursive_absolute(backup.get_base_dir())
	if err != OK:
		return {"ok": false, "backup_path": backup, "message": "无法创建工程恢复目录（错误码 %d）：%s" % [err, backup]}

	# 非破坏性兜底：若已存在尚未处理的旧工程恢复副本，绝不静默覆盖；
	# 内容一致则直接复用，内容不同则保留原副本并将新快照另存至隔离目录。
	if FileAccess.file_exists(backup):
		if does_resource_match_disk(project_res, backup):
			return {"ok": true, "backup_path": backup, "preserved_existing": false, "message": "已保留等价工程恢复副本：%s" % backup}
		var norm_proj := resolve_owning_external_path(target_project_path)
		var alt_res := write_external_backups(target_project_path, override_dir, [{
			"path": norm_proj,
			"resource": project_res,
			"reason": "save_failed_additional",
		}])
		if not bool(alt_res.get("ok", false)):
			var fails: Array = alt_res.get("failed", []) as Array
			var fmsg := String((fails[0] as Dictionary).get("message", "写入附加恢复副本失败")) if not fails.is_empty() else "写入附加恢复副本失败"
			return {"ok": false, "backup_path": backup, "preserved_existing": true, "message": "保留旧工程恢复副本后写入新快照失败：%s" % fmsg}
		return {
			"ok": true,
			"backup_path": backup,
			"preserved_existing": true,
			"message": "原工程恢复副本已保留未覆盖（%s），并将本次新修改另存至隔离恢复目录。" % backup,
		}

	err = save_resource_atomic(project_res, backup)
	if err != OK:
		return {"ok": false, "backup_path": backup, "message": "写入工程恢复副本失败（错误码 %d）：%s" % [err, backup]}
	return {"ok": true, "backup_path": backup, "preserved_existing": false, "message": "已保存工程恢复副本：%s" % backup}


## 写入或增量合并外部资源隔离恢复副本至 <base>/<key>_ext/（仅在 entries_spec 非空时创建目录）。
## 非破坏性保护：若同一原始路径已存在尚未处理的恢复副本且内容不同，绝不静默覆盖旧副本，
## 而是保留原副本为首选并将新快照保存为独立附加文件，供创作者审视或显式决定去留。
static func write_external_backups(target_project_path: String, override_dir: String, entries_spec: Array[Dictionary]) -> Dictionary:
	var written: Array[String] = []
	var failed: Array[Dictionary] = []
	var preserved_conflicts: Array[Dictionary] = []
	if target_project_path.strip_edges().is_empty() or entries_spec.is_empty():
		return {"ok": true, "written": written, "failed": failed, "preserved_conflicts": preserved_conflicts, "ext_dir": ""}

	var ext_dir := ext_recovery_dir(target_project_path, override_dir)
	var mk_err := DirAccess.make_dir_recursive_absolute(ext_dir)
	if mk_err != OK:
		for spec in entries_spec:
			failed.append({"path": String(spec.get("path", "")), "message": "无法创建恢复目录（错误码 %d）。" % mk_err})
		return {"ok": false, "written": written, "failed": failed, "preserved_conflicts": preserved_conflicts, "ext_dir": ext_dir}

	var existing_entries := _read_ext_index_entries(ext_dir)
	var by_orig: Dictionary = {}
	var ordered_origs: Array[String] = []
	for ex in existing_entries:
		var op := resolve_owning_external_path(String(ex.get("original_path", "")))
		if op.is_empty() or by_orig.has(op):
			continue
		by_orig[op] = ex.duplicate(true)
		ordered_origs.append(op)

	for spec in entries_spec:
		var orig_p := resolve_owning_external_path(String(spec.get("path", "")))
		var res := spec.get("resource") as Resource
		var reason := String(spec.get("reason", "unauthorized_default"))
		if orig_p.is_empty() or res == null:
			failed.append({"path": orig_p, "message": "缺少可备份的外部资源内存实例。"})
			continue
		var ext := orig_p.get_extension().to_lower()
		if ext != "tres" and ext != "res":
			ext = "tres"
		var hash16 := to_abs_path(orig_p).simplify_path().sha256_text().substr(0, 16)

		if by_orig.has(orig_p):
			var ex_entry := by_orig[orig_p] as Dictionary
			var ex_bf := String(ex_entry.get("backup_file", "")).strip_edges()
			var ex_full := ext_dir.path_join(ex_bf) if _is_safe_backup_filename(ex_bf) else ""
			if not ex_full.is_empty() and FileAccess.file_exists(ex_full):
				if does_resource_match_disk(res, ex_full):
					written.append(orig_p)
					continue
				var add_list: Array = []
				var already_saved := false
				if ex_entry.get("additional_backups") is Array:
					for ab_raw in (ex_entry["additional_backups"] as Array):
						var ab := String(ab_raw).strip_edges()
						if _is_safe_backup_filename(ab) and FileAccess.file_exists(ext_dir.path_join(ab)):
							add_list.append(ab)
							if does_resource_match_disk(res, ext_dir.path_join(ab)):
								already_saved = true
				if already_saved:
					ex_entry["additional_backups"] = add_list
					written.append(orig_p)
					continue
				var alt_file := _allocate_alt_backup_filename(ext_dir, hash16, ext)
				var alt_full := ext_dir.path_join(alt_file)
				var alt_err := save_resource_atomic(res, alt_full)
				if alt_err != OK:
					failed.append({"path": orig_p, "message": "保留旧副本后写入新恢复副本失败（错误码 %d）。" % alt_err})
					continue
				add_list.append(alt_file)
				ex_entry["additional_backups"] = add_list
				by_orig[orig_p] = ex_entry
				preserved_conflicts.append({
					"path": orig_p,
					"existing_backup": ex_full,
					"additional_backup": alt_full,
				})
				written.append(orig_p)
				continue

		var bak_file := "ext_%s.%s" % [hash16, ext]
		var bak_full := ext_dir.path_join(bak_file)
		var save_err := save_resource_atomic(res, bak_full)
		if save_err != OK:
			failed.append({"path": orig_p, "message": "写入外部恢复副本失败（错误码 %d）。" % save_err})
			continue
		if not by_orig.has(orig_p):
			ordered_origs.append(orig_p)
		by_orig[orig_p] = {
			"original_path": orig_p,
			"backup_file": bak_file,
			"reason": reason,
		}
		written.append(orig_p)

	var final_entries: Array[Dictionary] = []
	for op in ordered_origs:
		if by_orig.has(op):
			final_entries.append(by_orig[op] as Dictionary)

	if not final_entries.is_empty():
		var idx_err := _write_ext_index_atomic(ext_dir, resolve_owning_external_path(target_project_path), final_entries)
		if idx_err != OK:
			written.clear()
			failed.append({"path": ext_dir.path_join("index.json"), "message": "写入恢复索引失败（错误码 %d）。" % idx_err})

	return {
		"ok": failed.is_empty(),
		"written": written,
		"failed": failed,
		"preserved_conflicts": preserved_conflicts,
		"ext_dir": ext_dir,
	}


## 查询目标工程是否存在任何待处理的恢复副本（工程单文件副本 与/或 外部资源恢复目录）。
static func get_pending_recovery_info(target_project_path: String, override_dir: String) -> Dictionary:
	var p := target_project_path.strip_edges()
	if p.is_empty():
		return {}
	var norm_proj := resolve_owning_external_path(p)
	var proj_bak := project_backup_path(p, override_dir)
	var has_proj := FileAccess.file_exists(proj_bak)
	var proj_additional: Array[String] = []

	var ext_dir := ext_recovery_dir(p, override_dir)
	var ext_entries: Array[Dictionary] = []
	if DirAccess.dir_exists_absolute(ext_dir):
		for raw_e in _read_ext_index_entries(ext_dir):
			var orig_p := resolve_owning_external_path(String(raw_e.get("original_path", "")))
			var bak_file := String(raw_e.get("backup_file", "")).strip_edges()
			if orig_p.is_empty() or not _is_safe_backup_filename(bak_file):
				continue
			var bak_full := ext_dir.path_join(bak_file)
			var add_paths: Array[String] = []
			if raw_e.get("additional_backups") is Array:
				for ab_raw in (raw_e["additional_backups"] as Array):
					var ab := String(ab_raw).strip_edges()
					if _is_safe_backup_filename(ab):
						var ab_full := ext_dir.path_join(ab)
						if FileAccess.file_exists(ab_full):
							add_paths.append(ab_full)
			if not FileAccess.file_exists(bak_full):
				if add_paths.is_empty():
					continue
				bak_full = add_paths[0]
				bak_file = bak_full.get_file()
				add_paths.remove_at(0)
			if orig_p == norm_proj and has_proj:
				proj_additional.append(bak_full)
				for ap in add_paths:
					proj_additional.append(ap)
				continue
			ext_entries.append({
				"original_path": orig_p,
				"backup_file": bak_file,
				"backup_path": bak_full,
				"reason": String(raw_e.get("reason", "unauthorized_default")),
				"additional_backup_paths": add_paths,
			})

	if not has_proj and ext_entries.is_empty():
		return {}

	var all_orig: Array[String] = []
	for e in ext_entries:
		all_orig.append(String(e["original_path"]))
	if has_proj:
		all_orig.append(norm_proj)

	return {
		"backup_tres_path": proj_bak if has_proj else "",
		"has_project_backup": has_proj,
		"project_additional_backup_paths": proj_additional,
		"ext_dir_path": ext_dir if (not ext_entries.is_empty() or not proj_additional.is_empty()) else "",
		"ext_entries": ext_entries,
		"all_original_paths": all_orig,
	}


## 查询单个规范路径在当前工程下是否存在尚未处理的恢复副本。
static func get_pending_recovery_entry(target_project_path: String, override_dir: String, target_path: String) -> Dictionary:
	var norm_target := resolve_owning_external_path(target_path)
	if norm_target.is_empty():
		return {}
	var info := get_pending_recovery_info(target_project_path, override_dir)
	if info.is_empty():
		return {}
	var norm_proj := resolve_owning_external_path(target_project_path)
	if norm_target == norm_proj and bool(info.get("has_project_backup", false)):
		return {
			"is_project": true,
			"original_path": norm_proj,
			"backup_path": String(info.get("backup_tres_path", "")),
			"reason": "save_failed",
			"additional_backup_paths": (info.get("project_additional_backup_paths", []) as Array).duplicate(),
		}
	for e_raw in (info.get("ext_entries", []) as Array):
		var e := e_raw as Dictionary
		if resolve_owning_external_path(String(e.get("original_path", ""))) == norm_target:
			var out := e.duplicate(true)
			out["is_project"] = (norm_target == norm_proj)
			return out
	return {}


## 当某一条已应用恢复的资源成功保存落盘后，仅清理该条目对应的主恢复副本：
## 若该文件存在未决的附加快照（例如未经拦截的原生操作产生），自动将其提升为待确认项而绝不静默删除。
static func prune_saved_recovery_entry(target_project_path: String, override_dir: String, saved_path: String) -> void:
	_remove_recovery_entry_impl(target_project_path, override_dir, saved_path, false)


## 用户明确选择「放弃该文件的恢复副本」时，清理该文件的全部副本（含任何附加副本），不影响其他文件。
static func discard_recovery_entry(target_project_path: String, override_dir: String, target_path: String) -> void:
	_remove_recovery_entry_impl(target_project_path, override_dir, target_path, true)


static func _remove_recovery_entry_impl(
	target_project_path: String,
	override_dir: String,
	target_path: String,
	discard_additional: bool
) -> void:
	var norm_proj := resolve_owning_external_path(target_project_path)
	var norm_saved := resolve_owning_external_path(target_path)
	if norm_proj.is_empty() or norm_saved.is_empty():
		return
	if norm_saved == norm_proj:
		var proj_bak := project_backup_path(norm_proj, override_dir)
		if FileAccess.file_exists(proj_bak):
			DirAccess.remove_absolute(proj_bak)
			if not discard_additional:
				return

	var ext_dir := ext_recovery_dir(norm_proj, override_dir)
	if not DirAccess.dir_exists_absolute(ext_dir):
		return
	var existing := _read_ext_index_entries(ext_dir)
	var remaining: Array[Dictionary] = []
	var changed := false
	for e in existing:
		var op := resolve_owning_external_path(String(e.get("original_path", "")))
		var bf := String(e.get("backup_file", "")).strip_edges()
		if op == norm_saved:
			changed = true
			if _is_safe_backup_filename(bf):
				var full := ext_dir.path_join(bf)
				if FileAccess.file_exists(full):
					DirAccess.remove_absolute(full)
			var survivors: Array[String] = []
			if e.get("additional_backups") is Array:
				for ab_raw in (e["additional_backups"] as Array):
					var ab := String(ab_raw).strip_edges()
					if not _is_safe_backup_filename(ab):
						continue
					var ab_full := ext_dir.path_join(ab)
					if discard_additional:
						if FileAccess.file_exists(ab_full):
							DirAccess.remove_absolute(ab_full)
					elif FileAccess.file_exists(ab_full):
						survivors.append(ab)
			if not discard_additional and not survivors.is_empty():
				var promoted := e.duplicate(true)
				promoted["backup_file"] = survivors[0]
				survivors.remove_at(0)
				if survivors.is_empty():
					promoted.erase("additional_backups")
				else:
					promoted["additional_backups"] = survivors
				remaining.append(promoted)
		else:
			remaining.append(e)
	if not changed:
		return
	if remaining.is_empty():
		_remove_tree(ext_dir)
	else:
		_write_ext_index_atomic(ext_dir, norm_proj, remaining)


static func clear_all_recovery(target_project_path: String, override_dir: String) -> void:
	var p := target_project_path.strip_edges()
	if p.is_empty():
		return
	var proj_bak := project_backup_path(p, override_dir)
	if FileAccess.file_exists(proj_bak):
		DirAccess.remove_absolute(proj_bak)
	var ext_dir := ext_recovery_dir(p, override_dir)
	if DirAccess.dir_exists_absolute(ext_dir):
		_remove_tree(ext_dir)


static func _read_ext_index_entries(ext_dir: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var idx_path := ext_dir.path_join("index.json")
	if not FileAccess.file_exists(idx_path):
		return out
	var parser := JSON.new()
	if parser.parse(FileAccess.get_file_as_string(idx_path)) != OK or not (parser.data is Dictionary):
		return out
	var raw_entries: Variant = (parser.data as Dictionary).get("entries", [])
	if raw_entries is Array:
		for item in (raw_entries as Array):
			if item is Dictionary:
				out.append((item as Dictionary).duplicate(true))
	return out


static func _write_ext_index_atomic(ext_dir: String, norm_proj_path: String, entries: Array[Dictionary]) -> Error:
	var parent := DirAccess.open(ext_dir)
	if parent == null:
		return ERR_CANT_OPEN
	_staged_seq += 1
	var tmp_name := ".index_%d_%d_%d.tmp" % [OS.get_process_id(), Time.get_ticks_usec(), _staged_seq]
	var tmp_full := ext_dir.path_join(tmp_name)
	var f := FileAccess.open(tmp_full, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	var payload := {
		"schema_version": _EXT_INDEX_SCHEMA_VERSION,
		"project_path": norm_proj_path,
		"entries": entries,
	}
	var data := JSON.stringify(payload, "\t").to_utf8_buffer()
	var complete := f.store_buffer(data)
	f.flush()
	f.close()
	if not complete or FileAccess.get_file_as_bytes(tmp_full) != data:
		parent.remove(tmp_name)
		return ERR_FILE_CANT_WRITE
	var err := parent.rename(tmp_name, "index.json")
	if err != OK and FileAccess.file_exists(tmp_full):
		parent.remove(tmp_name)
	return err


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
