# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name PackExporter
extends RefCounted
## 无头玩家内容包提取与打包导出器（Step 5D 第一批）。
## 从 Godot 原生 2D 房间场景提取受限声明式纯 JSON，对不受支持的节点、脚本、变换、材质与碰撞形状输出可定位诊断，
## 并支持导出为标准目录包或 .zip 只读归档（绝不导出 .gd、.tscn、.tres 或 .pck）。

const _RoomSchema := preload("../internal/room_schema.gd")
const _ContentRules := preload("../internal/pack_content_rules.gd")
const _EXPORT_CLI_SCRIPT_PATH := "res://addons/starweave/packs/internal/export_cli.gd"
const _STAGING_PREFIX := ".pack_stage_"
const _BACKUP_PREFIX := ".pack_bak_"

const MAX_SINGLE_FILE_BYTES := 4 * 1024 * 1024
const MAX_PACK_TOTAL_BYTES := 32 * 1024 * 1024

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

const _WHITELIST_SCRIPT_PATHS := {
	"res://addons/starweave/authoring/public/room_settings.gd": true,
	"res://addons/starweave/authoring/public/map_portal_2d.gd": true,
	"res://addons/starweave/authoring/public/interactable_marker_2d.gd": true,
	"res://addons/starweave/authoring/public/encounter_zone_2d.gd": true,
}

const _EPS := 0.001


## 从 Godot PackedScene 或已实例化 Node2D 根节点提取受限房间纯 JSON 字典。
## 返回 { "ok": bool, "room": Dictionary, "diagnostics": Array[Dictionary] }。
static func extract_room_from_scene(
	scene_or_root: Variant,
	room_meta: Dictionary,
	capability_snapshot: PackCapabilityManifest = null
) -> Dictionary:
	var diags: Array[Dictionary] = []
	var room_id := String(room_meta.get("id", "")).strip_edges()
	if not _RoomSchema.is_valid_scoped_id(room_id):
		diags.append(_RoomSchema.make_diag("error", "INVALID_ROOM_ID", "房间 id 必须为合法 namespace:local_id：%s" % room_id, "", "id"))
		return {"ok": false, "room": {}, "diagnostics": diags}

	var owner_pack_id := String(room_meta.get("owner_pack_id", room_id.get_slice(":", 0))).strip_edges()
	if owner_pack_id.is_empty():
		owner_pack_id = room_id.get_slice(":", 0)
	var snap_defaults: Dictionary = capability_snapshot.get_snapshot_runtime_defaults() if capability_snapshot != null else {}

	var mode_id := String(room_meta.get("exploration_mode_id", ""))
	_ContentRules.validate_capability_selection(
		mode_id,
		"exploration_mode",
		capability_snapshot,
		null,
		snap_defaults,
		owner_pack_id,
		room_id,
		"exploration_mode_id",
		diags,
		true
	)

	var root_node: Node2D = null
	var owns_root := false
	if scene_or_root is PackedScene:
		var ps := scene_or_root as PackedScene
		if not ps.can_instantiate():
			diags.append(_RoomSchema.make_diag("error", "INVALID_ROOM_SCENE", "房间 PackedScene 无法实例化。"))
			return {"ok": false, "room": {}, "diagnostics": diags}
		var inst := ps.instantiate()
		if inst == null or inst.get_class() != "Node2D":
			if inst != null:
				inst.free()
			diags.append(_RoomSchema.make_diag("error", "INVALID_ROOM_ROOT", "玩家房间场景根节点必须为普通 Node2D（或 RoomSettings），不支持子类节点。"))
			return {"ok": false, "room": {}, "diagnostics": diags}
		root_node = inst as Node2D
		owns_root = true
	elif scene_or_root is Node2D and is_instance_valid(scene_or_root) and (scene_or_root as Node).get_class() == "Node2D":
		root_node = scene_or_root as Node2D
	else:
		diags.append(_RoomSchema.make_diag("error", "INVALID_ROOM_ROOT", "缺少有效的普通 Node2D（或 RoomSettings）房间根节点。"))
		return {"ok": false, "room": {}, "diagnostics": diags}

	var atlases_raw: Variant = room_meta.get("tile_layer_atlases", {})
	var atlases_dict: Dictionary = atlases_raw as Dictionary if atlases_raw is Dictionary else {}
	var ctx := {
		"root": root_node,
		"room_id": room_id,
		"owner_pack_id": owner_pack_id,
		"snap_defaults": snap_defaults,
		"tile_size": -1,
		"total_tiles": 0,
		"tile_layers": [],
		"solids": [],
		"visual_props": [],
		"entries": [],
		"portals": [],
		"encounter_zones": [],
		"interactables": [],
		"atlases": atlases_dict,
		"snapshot": capability_snapshot,
		"diags": diags,
	}

	_check_node_script_and_material(root_node, ".", diags)
	_check_strict_transform(root_node, ".", diags, true)

	for child in root_node.get_children():
		if child is Node:
			_visit_room_node(child as Node, Vector2.ZERO, false, ctx)

	var camera_bounds_arr: Array[int] = []
	if root_node is RoomSettings:
		var rs := root_node as RoomSettings
		var cb := rs.get_room_camera_bounds()
		if cb.size.x > 0 and cb.size.y > 0:
			camera_bounds_arr = [cb.position.x, cb.position.y, cb.size.x, cb.size.y]
		if rs.bgm_stream != null and String(room_meta.get("bgm_resource_id", "")).is_empty():
			diags.append(_RoomSchema.make_diag(
				"warning",
				"UNBOUND_ROOM_BGM",
				"RoomSettings 直接引用了本地 AudioStream，玩家包导出不会内嵌原生音频资源；如需自定义背景音乐请配置 bgm_resource_id 并随 resourcepack 提供。",
				".",
				"bgm_stream"
			))

	var final_tile_size: int = int(ctx["tile_size"])
	if final_tile_size <= 0:
		var meta_ts := _RoomSchema.as_exact_int(room_meta.get("tile_size", _RoomSchema.DEFAULT_TILE_SIZE))
		final_tile_size = int(meta_ts["value"]) if bool(meta_ts["ok"]) else _RoomSchema.DEFAULT_TILE_SIZE

	var room_dict: Dictionary = {
		"schema_version": _RoomSchema.SCHEMA_VERSION,
		"id": room_id,
		"display_name": String(room_meta.get("display_name", room_id)),
		"exploration_mode_id": mode_id,
		"tile_size": final_tile_size,
		"camera_bounds": camera_bounds_arr,
		"bgm_resource_id": String(room_meta.get("bgm_resource_id", "")),
		"tile_layers": ctx["tile_layers"],
		"solids": ctx["solids"],
		"visual_props": ctx["visual_props"],
		"entries": ctx["entries"],
		"portals": ctx["portals"],
		"interactables": ctx["interactables"],
	}
	if not (ctx["encounter_zones"] as Array).is_empty():
		room_dict["encounter_zones"] = ctx["encounter_zones"]

	var anchor_id := String(room_meta.get("portal_anchor_id", "")).strip_edges()
	if not anchor_id.is_empty():
		var target_entry := String(room_meta.get("portal_target_entry_id", "default")).strip_edges()
		if target_entry.is_empty():
			target_entry = "default"
		if capability_snapshot != null and not capability_snapshot.has_portal_anchor(anchor_id):
			diags.append(_RoomSchema.make_diag(
				"error",
				"CLOSED_PORTAL_ANCHOR",
				"门锚点 '%s' 未在游戏作者的开放锚点清单中声明。" % anchor_id,
				"",
				"portal_anchor_id"
			))
		room_dict["portal_anchor"] = {
			"anchor_id": anchor_id,
			"target_entry_id": target_entry,
			"label": String(room_meta.get("portal_label", room_dict["display_name"])),
		}

	if owns_root:
		root_node.free()

	var schema_res := _RoomSchema.validate_room_dict(room_dict)
	for sd in (schema_res["diagnostics"] as Array):
		diags.append(sd)

	var has_err := _has_errors(diags)
	return {
		"ok": not has_err,
		"room": room_dict if not has_err else {},
		"diagnostics": diags,
	}


## 返回独立无头导出命令行脚本路径（供编辑器等上层模块通过 packs/public/ 入口调用，遵守分层边界）。
static func get_export_cli_script_path() -> String:
	return _EXPORT_CLI_SCRIPT_PATH


## 只读校验整个 PackProjectResource（与正式导出 100% 同源，不创建或修改任何内容包文件）。
## 返回 { "ok": bool, "files": PackedStringArray, "diagnostics": Array[Dictionary] }。
static func validate_project(
	project: PackProjectResource,
	capability_snapshot: PackCapabilityManifest = null
) -> Dictionary:
	var built := _build_pack_file_map(project, capability_snapshot)
	var file_map: Dictionary = built["files"]
	var rel_paths: Array[String] = []
	for k in file_map:
		rel_paths.append(String(k))
	rel_paths.sort()
	return {
		"ok": bool(built["ok"]),
		"files": PackedStringArray(rel_paths),
		"diagnostics": built["diagnostics"],
	}


## 预检导出目标路径安全性（禁止空路径、NUL、跳段、根目录/工程根、符号链接与非内容包非空目录覆写）。
## 返回 { "ok": bool, "output_path": String, "code": String, "message": String }。
static func check_output_target_safety(output_path: String, as_zip: bool) -> Dictionary:
	var clean := _resolve_safe_output_path(output_path)
	if as_zip:
		if clean.is_empty() or not clean.to_lower().ends_with(".zip") or _is_path_symlink(clean) or DirAccess.dir_exists_absolute(clean):
			return {
				"ok": false,
				"output_path": clean,
				"code": "INVALID_OUTPUT_PATH",
				"message": "ZIP 导出路径非法、为符号链接/目录或未以 .zip 结尾：%s" % output_path,
			}
		return {"ok": true, "output_path": clean, "code": "", "message": ""}

	if clean.is_empty():
		return {
			"ok": false,
			"output_path": "",
			"code": "INVALID_OUTPUT_PATH",
			"message": "导出目录路径非法（不得为空、含 NUL、相对跳段、系统根目录或当前工程根目录）：%s" % output_path,
		}
	if _is_path_symlink(clean):
		return {
			"ok": false,
			"output_path": clean,
			"code": "OUTPUT_DIR_NOT_EMPTY",
			"message": "目标导出目录本身为符号链接，拒绝清空覆写：%s" % clean,
		}
	if FileAccess.file_exists(clean) and not DirAccess.dir_exists_absolute(clean):
		return {
			"ok": false,
			"output_path": clean,
			"code": "INVALID_OUTPUT_PATH",
			"message": "目标导出目录路径已存在普通文件，拒绝覆盖：%s" % clean,
		}
	if DirAccess.dir_exists_absolute(clean):
		var dir_check := _verify_safe_export_dir_overwrite(clean)
		if not bool(dir_check["ok"]):
			return {
				"ok": false,
				"output_path": clean,
				"code": "OUTPUT_DIR_NOT_EMPTY",
				"message": String(dir_check["message"]),
			}
	return {"ok": true, "output_path": clean, "code": "", "message": ""}


## 为最终导出目标在同父目录下分配独占临时路径（先校验目标安全性；ZIP 临时路径保持 .zip 后缀）。
## 返回 { "ok": bool, "final_path": String, "staging_path": String, "code": String, "message": String }。
static func make_staging_output_path(output_path: String, as_zip: bool) -> Dictionary:
	var safe := check_output_target_safety(output_path, as_zip)
	if not bool(safe["ok"]):
		return {
			"ok": false,
			"final_path": String(safe["output_path"]),
			"staging_path": "",
			"code": String(safe["code"]),
			"message": String(safe["message"]),
		}
	var clean_final := String(safe["output_path"])
	var parent_dir := clean_final.get_base_dir()
	var suffix := ".zip" if as_zip else ""
	var staging := _allocate_sibling_path(parent_dir, _STAGING_PREFIX, suffix)
	if staging.is_empty():
		return {
			"ok": false,
			"final_path": clean_final,
			"staging_path": "",
			"code": "EXPORT_IO_ERROR",
			"message": "无法为导出目标分配临时输出路径：%s" % clean_final,
		}
	return {
		"ok": true,
		"final_path": clean_final,
		"staging_path": staging,
		"code": "",
		"message": "",
	}


## 安全清理本次导出生成的独占临时路径（仅允许清理名称以 .pack_stage_ 开头的路径，绝不触碰用户真实产物）。
static func cleanup_staging_path(staged_path: String) -> void:
	var clean := _resolve_safe_output_path(staged_path)
	if clean.is_empty():
		return
	var leaf := clean.get_file()
	if not leaf.begins_with(_STAGING_PREFIX):
		return
	if _is_path_symlink(clean):
		DirAccess.remove_absolute(clean)
	elif DirAccess.dir_exists_absolute(clean):
		_remove_tree(clean)
	elif FileAccess.file_exists(clean):
		DirAccess.remove_absolute(clean)


## 将已生成并验证成功的临时输出安全替换至最终目标（替换前复检目标安全性与临时产物完整性，支持旧产物备份与失败回滚）。
## expected_files 可选：传入预期导出相对路径清单时将逐项复核非空/存在，向后兼容既有三参调用。
## 返回 { "ok": bool, "output_path": String, "code": String, "message": String }。
static func commit_staged_output(
	staged_path: String,
	final_path: String,
	as_zip: bool,
	expected_files: PackedStringArray = PackedStringArray()
) -> Dictionary:
	return _commit_staged_output_internal(staged_path, final_path, as_zip, expected_files, false)


static func _commit_staged_output_internal(
	staged_path: String,
	final_path: String,
	as_zip: bool,
	expected_files: PackedStringArray,
	skip_integrity_recheck: bool
) -> Dictionary:
	var safe := check_output_target_safety(final_path, as_zip)
	if not bool(safe["ok"]):
		return safe
	var clean_final := String(safe["output_path"])
	var clean_staged := _resolve_safe_output_path(staged_path)
	if clean_staged.is_empty() or clean_staged == clean_final or _is_path_symlink(clean_staged):
		return {
			"ok": false,
			"output_path": clean_final,
			"code": "INVALID_OUTPUT_PATH",
			"message": "临时输出路径非法或与最终目标冲突：%s" % staged_path,
		}
	if clean_final.begins_with(clean_staged + "/") or clean_staged.begins_with(clean_final + "/"):
		return {
			"ok": false,
			"output_path": clean_final,
			"code": "INVALID_OUTPUT_PATH",
			"message": "临时输出路径与最终目标存在嵌套关系，拒绝替换。",
		}

	if not skip_integrity_recheck:
		var integrity := _verify_staged_output_integrity(clean_staged, as_zip, expected_files)
		if not bool(integrity["ok"]):
			return {
				"ok": false,
				"output_path": clean_final,
				"code": String(integrity["code"]),
				"message": String(integrity["message"]),
			}

	var parent_dir := clean_final.get_base_dir()
	if not parent_dir.is_empty() and not DirAccess.dir_exists_absolute(parent_dir):
		var mk_parent := DirAccess.make_dir_recursive_absolute(parent_dir)
		if mk_parent != OK:
			return {
				"ok": false,
				"output_path": clean_final,
				"code": "EXPORT_IO_ERROR",
				"message": "无法创建导出父目录 %s（错误码 %d）。" % [parent_dir, mk_parent],
			}

	var had_existing := FileAccess.file_exists(clean_final) if as_zip else DirAccess.dir_exists_absolute(clean_final)
	var backup_path := ""
	if had_existing:
		backup_path = _allocate_sibling_path(parent_dir, _BACKUP_PREFIX, ".zip" if as_zip else "")
		if backup_path.is_empty():
			return {
				"ok": false,
				"output_path": clean_final,
				"code": "EXPORT_IO_ERROR",
				"message": "无法为旧产物分配备份路径，已中止替换以保护原内容包。",
			}
		var bak_err := DirAccess.rename_absolute(clean_final, backup_path)
		if bak_err != OK:
			return {
				"ok": false,
				"output_path": clean_final,
				"code": "EXPORT_IO_ERROR",
				"message": "无法暂存原有导出产物（错误码 %d），已中止替换并保留原内容包。" % bak_err,
			}

	var swap_err := DirAccess.rename_absolute(clean_staged, clean_final)
	if swap_err != OK:
		if not backup_path.is_empty():
			var restore_err := DirAccess.rename_absolute(backup_path, clean_final)
			if restore_err != OK:
				return {
					"ok": false,
					"output_path": clean_final,
					"code": "EXPORT_IO_ERROR",
					"message": "替换最终导出产物失败（错误码 %d），且回滚旧产物失败（错误码 %d，备份位于 %s）。" % [swap_err, restore_err, backup_path],
				}
		return {
			"ok": false,
			"output_path": clean_final,
			"code": "EXPORT_IO_ERROR",
			"message": "替换最终导出产物失败（错误码 %d），已恢复并保留原有内容包。" % swap_err,
		}

	if not backup_path.is_empty():
		if as_zip:
			DirAccess.remove_absolute(backup_path)
		else:
			_remove_tree(backup_path)

	return {"ok": true, "output_path": clean_final, "code": "", "message": ""}


## 将 PackProjectResource 校验并导出至纯数据目录包（先写独占临时目录，全部成功后安全替换，失败保留旧产物）。
## 返回 { "ok": bool, "output_path": String, "files": PackedStringArray, "diagnostics": Array[Dictionary] }。
static func export_pack_to_directory(
	project: PackProjectResource,
	output_dir: String,
	capability_snapshot: PackCapabilityManifest = null
) -> Dictionary:
	var built := _build_pack_file_map(project, capability_snapshot)
	if not bool(built["ok"]):
		return {"ok": false, "output_path": output_dir, "files": PackedStringArray(), "diagnostics": built["diagnostics"]}

	var safe := check_output_target_safety(output_dir, false)
	if not bool(safe["ok"]):
		var diags: Array[Dictionary] = built["diagnostics"]
		diags.append(_RoomSchema.make_diag("error", String(safe["code"]), String(safe["message"])))
		return {"ok": false, "output_path": String(safe["output_path"]), "files": PackedStringArray(), "diagnostics": diags}

	var clean_dir := String(safe["output_path"])
	var direct_staging := _is_exclusive_unused_staging_target(clean_dir)
	var staging_dir := clean_dir
	if not direct_staging:
		var stage_info := make_staging_output_path(clean_dir, false)
		if not bool(stage_info["ok"]):
			var diags: Array[Dictionary] = built["diagnostics"]
			diags.append(_RoomSchema.make_diag("error", String(stage_info["code"]), String(stage_info["message"])))
			return {"ok": false, "output_path": clean_dir, "files": PackedStringArray(), "diagnostics": diags}
		staging_dir = String(stage_info["staging_path"])

	var mk_err := DirAccess.make_dir_recursive_absolute(staging_dir)
	if mk_err != OK:
		var diags: Array[Dictionary] = built["diagnostics"]
		diags.append(_RoomSchema.make_diag("error", "EXPORT_IO_ERROR", "无法创建临时导出目录 %s（错误码 %d）。" % [staging_dir, mk_err]))
		return {"ok": false, "output_path": clean_dir, "files": PackedStringArray(), "diagnostics": diags}

	var file_map: Dictionary = built["files"]
	var rel_paths: Array[String] = []
	for k in file_map:
		rel_paths.append(String(k))
	rel_paths.sort()

	for rel in rel_paths:
		var abs_target := staging_dir.path_join(rel)
		var sub_err := DirAccess.make_dir_recursive_absolute(abs_target.get_base_dir())
		if sub_err != OK:
			cleanup_staging_path(staging_dir)
			var diags: Array[Dictionary] = built["diagnostics"]
			diags.append(_RoomSchema.make_diag("error", "EXPORT_IO_ERROR", "无法创建子目录：%s" % rel))
			return {"ok": false, "output_path": clean_dir, "files": PackedStringArray(), "diagnostics": diags}
		var expected_bytes := file_map[rel] as PackedByteArray
		var f := FileAccess.open(abs_target, FileAccess.WRITE)
		if f == null:
			cleanup_staging_path(staging_dir)
			var diags: Array[Dictionary] = built["diagnostics"]
			diags.append(_RoomSchema.make_diag("error", "EXPORT_IO_ERROR", "无法写入导出文件：%s" % rel))
			return {"ok": false, "output_path": clean_dir, "files": PackedStringArray(), "diagnostics": diags}
		var stored_ok := f.store_buffer(expected_bytes)
		f.flush()
		var io_err := f.get_error()
		f.close()
		if not stored_ok or io_err != OK:
			cleanup_staging_path(staging_dir)
			var diags: Array[Dictionary] = built["diagnostics"]
			diags.append(_RoomSchema.make_diag("error", "EXPORT_IO_ERROR", "写入导出文件失败（可能磁盘空间不足，错误码 %d）：%s" % [io_err, rel]))
			return {"ok": false, "output_path": clean_dir, "files": PackedStringArray(), "diagnostics": diags}

	# 关闭句柄后逐文件回读磁盘核对字节一致性，拦截 stdio/OS 在 close 阶段静默截断或写出 0 字节
	var dir_verify := _verify_written_directory_exact(staging_dir, file_map, rel_paths)
	if not bool(dir_verify["ok"]):
		cleanup_staging_path(staging_dir)
		var diags: Array[Dictionary] = built["diagnostics"]
		diags.append(_RoomSchema.make_diag("error", "EXPORT_IO_ERROR", String(dir_verify["message"])))
		return {"ok": false, "output_path": clean_dir, "files": PackedStringArray(), "diagnostics": diags}

	if not direct_staging:
		# 已在上方通过 _verify_written_directory_exact 逐文件逐字节核对落盘内容，提交阶段跳过冗余重复读取与 JSON 解析
		var commit_res := _commit_staged_output_internal(staging_dir, clean_dir, false, PackedStringArray(rel_paths), true)
		if not bool(commit_res["ok"]):
			cleanup_staging_path(staging_dir)
			var diags: Array[Dictionary] = built["diagnostics"]
			diags.append(_RoomSchema.make_diag("error", String(commit_res["code"]), String(commit_res["message"])))
			return {"ok": false, "output_path": clean_dir, "files": PackedStringArray(), "diagnostics": diags}

	return {
		"ok": true,
		"output_path": clean_dir,
		"files": PackedStringArray(rel_paths),
		"diagnostics": built["diagnostics"],
	}


## 将 PackProjectResource 校验并导出至标准 .zip 只读归档包（先写独占临时 .zip，全部成功后安全替换，失败保留旧产物）。
## 返回 { "ok": bool, "output_path": String, "files": PackedStringArray, "diagnostics": Array[Dictionary] }。
static func export_pack_to_zip(
	project: PackProjectResource,
	output_zip_path: String,
	capability_snapshot: PackCapabilityManifest = null
) -> Dictionary:
	var built := _build_pack_file_map(project, capability_snapshot)
	if not bool(built["ok"]):
		return {"ok": false, "output_path": output_zip_path, "files": PackedStringArray(), "diagnostics": built["diagnostics"]}

	var safe := check_output_target_safety(output_zip_path, true)
	if not bool(safe["ok"]):
		var diags: Array[Dictionary] = built["diagnostics"]
		diags.append(_RoomSchema.make_diag("error", String(safe["code"]), String(safe["message"])))
		return {"ok": false, "output_path": String(safe["output_path"]), "files": PackedStringArray(), "diagnostics": diags}

	var clean_zip := String(safe["output_path"])
	var direct_staging := _is_exclusive_unused_staging_target(clean_zip)
	var staging_zip := clean_zip
	if not direct_staging:
		var stage_info := make_staging_output_path(clean_zip, true)
		if not bool(stage_info["ok"]):
			var diags: Array[Dictionary] = built["diagnostics"]
			diags.append(_RoomSchema.make_diag("error", String(stage_info["code"]), String(stage_info["message"])))
			return {"ok": false, "output_path": clean_zip, "files": PackedStringArray(), "diagnostics": diags}
		staging_zip = String(stage_info["staging_path"])

	var base_dir := clean_zip.get_base_dir()
	if not base_dir.is_empty():
		var mk_base := DirAccess.make_dir_recursive_absolute(base_dir)
		if mk_base != OK:
			var diags: Array[Dictionary] = built["diagnostics"]
			diags.append(_RoomSchema.make_diag("error", "EXPORT_IO_ERROR", "无法创建导出父目录 %s（错误码 %d）。" % [base_dir, mk_base]))
			return {"ok": false, "output_path": clean_zip, "files": PackedStringArray(), "diagnostics": diags}

	var file_map: Dictionary = built["files"]
	var rel_paths: Array[String] = []
	for k in file_map:
		rel_paths.append(String(k))
	rel_paths.sort()

	var packer := ZIPPacker.new()
	var open_err := packer.open(staging_zip)
	if open_err != OK:
		cleanup_staging_path(staging_zip)
		var diags: Array[Dictionary] = built["diagnostics"]
		diags.append(_RoomSchema.make_diag("error", "EXPORT_IO_ERROR", "无法创建临时 ZIP 归档 %s（错误码 %d）。" % [staging_zip, open_err]))
		return {"ok": false, "output_path": clean_zip, "files": PackedStringArray(), "diagnostics": diags}

	for rel in rel_paths:
		var st_err := packer.start_file(rel)
		if st_err != OK:
			packer.close()
			cleanup_staging_path(staging_zip)
			var diags: Array[Dictionary] = built["diagnostics"]
			diags.append(_RoomSchema.make_diag("error", "EXPORT_IO_ERROR", "写入 ZIP 条目头失败：%s" % rel))
			return {"ok": false, "output_path": clean_zip, "files": PackedStringArray(), "diagnostics": diags}
		var wr_err := packer.write_file(file_map[rel] as PackedByteArray)
		var cl_err := packer.close_file()
		if wr_err != OK or cl_err != OK:
			packer.close()
			cleanup_staging_path(staging_zip)
			var diags: Array[Dictionary] = built["diagnostics"]
			diags.append(_RoomSchema.make_diag("error", "EXPORT_IO_ERROR", "写入 ZIP 条目载荷失败：%s" % rel))
			return {"ok": false, "output_path": clean_zip, "files": PackedStringArray(), "diagnostics": diags}

	var close_err := packer.close()
	if close_err != OK:
		cleanup_staging_path(staging_zip)
		var diags: Array[Dictionary] = built["diagnostics"]
		diags.append(_RoomSchema.make_diag("error", "EXPORT_IO_ERROR", "关闭 ZIP 归档失败（错误码 %d）。" % close_err))
		return {"ok": false, "output_path": clean_zip, "files": PackedStringArray(), "diagnostics": diags}

	# 使用原生 ZIPReader 完整回读核验归档与全部条目字节，拦截 close 阶段磁盘空间不足导致的 0 字节或截断归档
	var zip_verify := _verify_written_zip_exact(staging_zip, file_map, rel_paths)
	if not bool(zip_verify["ok"]):
		cleanup_staging_path(staging_zip)
		var diags: Array[Dictionary] = built["diagnostics"]
		diags.append(_RoomSchema.make_diag("error", "EXPORT_IO_ERROR", String(zip_verify["message"])))
		return {"ok": false, "output_path": clean_zip, "files": PackedStringArray(), "diagnostics": diags}

	if not direct_staging:
		# 已在上方通过 _verify_written_zip_exact 使用 ZIPReader 逐条目逐字节核对归档内容，提交阶段跳过冗余重读
		var commit_res := _commit_staged_output_internal(staging_zip, clean_zip, true, PackedStringArray(rel_paths), true)
		if not bool(commit_res["ok"]):
			cleanup_staging_path(staging_zip)
			var diags: Array[Dictionary] = built["diagnostics"]
			diags.append(_RoomSchema.make_diag("error", String(commit_res["code"]), String(commit_res["message"])))
			return {"ok": false, "output_path": clean_zip, "files": PackedStringArray(), "diagnostics": diags}

	return {
		"ok": true,
		"output_path": clean_zip,
		"files": PackedStringArray(rel_paths),
		"diagnostics": built["diagnostics"],
	}


static func _verify_written_directory_exact(staging_dir: String, file_map: Dictionary, rel_paths: Array[String]) -> Dictionary:
	for rel in rel_paths:
		var abs_target := staging_dir.path_join(rel)
		if not FileAccess.file_exists(abs_target) or DirAccess.dir_exists_absolute(abs_target):
			return {"ok": false, "message": "导出文件落盘校验失败（文件缺失，可能磁盘空间不足）：%s" % rel}
		var expected := file_map[rel] as PackedByteArray
		var actual := FileAccess.get_file_as_bytes(abs_target)
		if actual.size() != expected.size() or actual != expected:
			return {
				"ok": false,
				"message": "导出文件落盘不完整（预期 %d 字节，实际 %d 字节，可能磁盘空间不足）：%s" % [expected.size(), actual.size(), rel],
			}
	return {"ok": true, "message": ""}


static func _verify_written_zip_exact(staging_zip: String, file_map: Dictionary, rel_paths: Array[String]) -> Dictionary:
	if not FileAccess.file_exists(staging_zip) or DirAccess.dir_exists_absolute(staging_zip):
		return {"ok": false, "message": "临时 ZIP 归档落盘失败（文件不存在，可能磁盘空间不足）。"}
	var f_chk := FileAccess.open(staging_zip, FileAccess.READ)
	var zip_len := f_chk.get_length() if f_chk != null else 0
	if f_chk != null:
		f_chk.close()
	if zip_len <= 0:
		return {"ok": false, "message": "临时 ZIP 归档写入为空（0 字节，可能磁盘空间不足），已取消提交。"}

	var zr := ZIPReader.new()
	var open_err := zr.open(staging_zip)
	if open_err != OK:
		return {"ok": false, "message": "临时 ZIP 归档损坏或被截断（无法打开，错误码 %d，可能磁盘空间不足）。" % open_err}

	var actual_file_count := 0
	for zf in zr.get_files():
		if not String(zf).ends_with("/"):
			actual_file_count += 1
	if actual_file_count != rel_paths.size():
		zr.close()
		return {
			"ok": false,
			"message": "临时 ZIP 归档文件数量不完整（预期 %d 个，实际 %d 个，可能磁盘空间不足）。" % [rel_paths.size(), actual_file_count],
		}
	for rel in rel_paths:
		if not zr.file_exists(rel):
			zr.close()
			return {"ok": false, "message": "临时 ZIP 归档缺少条目：%s" % rel}
		var expected := file_map[rel] as PackedByteArray
		var actual := zr.read_file(rel)
		if actual.size() != expected.size() or actual != expected:
			zr.close()
			return {
				"ok": false,
				"message": "临时 ZIP 归档条目内容不完整（预期 %d 字节，实际 %d 字节）：%s" % [expected.size(), actual.size(), rel],
			}
	zr.close()
	return {"ok": true, "message": ""}


static func _verify_staged_output_integrity(clean_staged: String, as_zip: bool, expected_files: PackedStringArray) -> Dictionary:
	for rel in expected_files:
		var r_chk := String(rel)
		if not _is_safe_rel_pack_path(r_chk):
			return {"ok": false, "code": "INVALID_OUTPUT_PATH", "message": "待提交清单包含非法相对路径（%s），已保留原有内容包。" % r_chk}

	if as_zip:
		if not FileAccess.file_exists(clean_staged) or DirAccess.dir_exists_absolute(clean_staged):
			return {"ok": false, "code": "EXPORT_IO_ERROR", "message": "待提交的临时 ZIP 文件不存在：%s" % clean_staged}
		var f_z := FileAccess.open(clean_staged, FileAccess.READ)
		var z_len := f_z.get_length() if f_z != null else 0
		if f_z != null:
			f_z.close()
		if z_len <= 0:
			return {"ok": false, "code": "EXPORT_IO_ERROR", "message": "待提交的临时 ZIP 文件为空（0 字节，可能磁盘空间不足），已保留原有内容包。"}
		var zr := ZIPReader.new()
		var z_err := zr.open(clean_staged)
		if z_err != OK:
			return {"ok": false, "code": "EXPORT_IO_ERROR", "message": "待提交的临时 ZIP 归档损坏或未写完（错误码 %d），已保留原有内容包。" % z_err}
		if not zr.file_exists("pack.json"):
			zr.close()
			return {"ok": false, "code": "EXPORT_IO_ERROR", "message": "待提交的临时 ZIP 归档缺少 pack.json，已保留原有内容包。"}
		var z_manifest_bytes := zr.read_file("pack.json")
		if not _is_valid_manifest_json_bytes(z_manifest_bytes):
			zr.close()
			return {"ok": false, "code": "EXPORT_IO_ERROR", "message": "待提交的临时 ZIP 归档中 pack.json 为空或损坏，已保留原有内容包。"}
		for rel in expected_files:
			var r_str := String(rel)
			if r_str == "pack.json":
				continue
			if not zr.file_exists(r_str):
				zr.close()
				return {"ok": false, "code": "EXPORT_IO_ERROR", "message": "待提交的临时 ZIP 归档缺少预期文件（%s），已保留原有内容包。" % r_str}
			if _is_pack_structure_json_path(r_str):
				var struct_bytes := zr.read_file(r_str)
				if not _is_valid_json_dict_bytes(struct_bytes):
					zr.close()
					return {"ok": false, "code": "EXPORT_IO_ERROR", "message": "待提交的临时 ZIP 归档中包结构 JSON 损坏或为空（%s），已保留原有内容包。" % r_str}
		zr.close()
		return {"ok": true, "code": "", "message": ""}

	if not DirAccess.dir_exists_absolute(clean_staged):
		return {"ok": false, "code": "EXPORT_IO_ERROR", "message": "待提交的临时目录包不存在：%s" % clean_staged}
	var manifest_abs := clean_staged.path_join("pack.json")
	if _is_path_symlink(manifest_abs) or not FileAccess.file_exists(manifest_abs) or DirAccess.dir_exists_absolute(manifest_abs):
		return {"ok": false, "code": "EXPORT_IO_ERROR", "message": "待提交的临时目录包不完整（缺少 pack.json）：%s" % clean_staged}
	if not _is_valid_manifest_json_bytes(FileAccess.get_file_as_bytes(manifest_abs)):
		return {"ok": false, "code": "EXPORT_IO_ERROR", "message": "待提交的临时目录包 pack.json 为空或损坏（可能磁盘空间不足），已保留原有内容包。"}
	for rel in expected_files:
		var r_str := String(rel)
		if r_str == "pack.json":
			continue
		var f_abs := clean_staged.path_join(r_str)
		if _is_path_symlink(f_abs) or not FileAccess.file_exists(f_abs) or DirAccess.dir_exists_absolute(f_abs):
			return {"ok": false, "code": "EXPORT_IO_ERROR", "message": "待提交的临时目录包缺少预期文件（%s），已保留原有内容包。" % r_str}
		if _is_pack_structure_json_path(r_str):
			if not _is_valid_json_dict_bytes(FileAccess.get_file_as_bytes(f_abs)):
				return {"ok": false, "code": "EXPORT_IO_ERROR", "message": "待提交的临时目录包结构 JSON 文件截断或损坏（%s），已保留原有内容包。" % r_str}
	return {"ok": true, "code": "", "message": ""}


static func _is_safe_rel_pack_path(rel_path: String) -> bool:
	if rel_path.is_empty() or rel_path.contains("\\") or rel_path.contains(":") or rel_path.is_absolute_path() or rel_path.begins_with("/"):
		return false
	for i in range(rel_path.length()):
		if rel_path.unicode_at(i) < 32:
			return false
	for seg in rel_path.split("/"):
		if seg.is_empty() or seg == "." or seg == "..":
			return false
	return true


static func _is_pack_structure_json_path(rel_path: String) -> bool:
	if rel_path == "pack.json" or rel_path == "resources.json":
		return true
	return rel_path.begins_with("data/") and rel_path.to_lower().ends_with(".json")


static func _is_valid_json_dict_bytes(bytes: PackedByteArray) -> bool:
	if bytes.is_empty():
		return false
	var parser := JSON.new()
	return parser.parse(bytes.get_string_from_utf8()) == OK and parser.data is Dictionary


static func _is_valid_manifest_json_bytes(bytes: PackedByteArray) -> bool:
	if bytes.is_empty():
		return false
	var parser := JSON.new()
	if parser.parse(bytes.get_string_from_utf8()) != OK or not (parser.data is Dictionary):
		return false
	var d := parser.data as Dictionary
	return not String(d.get("id", "")).strip_edges().is_empty() \
		and not String(d.get("kind", "")).strip_edges().is_empty() \
		and not String(d.get("version", "")).strip_edges().is_empty()


## 当调用方（如编辑器独立子进程导出）已分配独占且尚不存在的 .pack_stage_* 临时目标时，直接写入该路径，避免双重临时路径导致中止残留。
static func _is_exclusive_unused_staging_target(clean_path: String) -> bool:
	if clean_path.is_empty():
		return false
	if not clean_path.get_file().begins_with(_STAGING_PREFIX):
		return false
	if _is_path_symlink(clean_path) or FileAccess.file_exists(clean_path) or DirAccess.dir_exists_absolute(clean_path):
		return false
	return true


static func _build_pack_file_map(
	project: PackProjectResource,
	capability_snapshot: PackCapabilityManifest
) -> Dictionary:
	var diags: Array[Dictionary] = []
	if project == null:
		diags.append(_RoomSchema.make_diag("error", "INVALID_PROJECT", "PackProjectResource 不能为空。"))
		return {"ok": false, "files": {}, "diagnostics": diags}

	var pid := project.pack_id.strip_edges()
	if not _RoomSchema.is_valid_namespace(pid) or pid in ["core", "engine", "builtin", "base", "system"]:
		diags.append(_RoomSchema.make_diag("error", "INVALID_PACK_ID", "pack_id 非法或使用了保留命名空间：%s" % pid, "", "pack_id"))
	if project.kind != "datapack" and project.kind != "resourcepack":
		diags.append(_RoomSchema.make_diag("error", "INVALID_PACK_KIND", "kind 必须为 datapack 或 resourcepack。", "", "kind"))
	var pack_ver := project.version.strip_edges()
	var pack_ver_ok := _RoomSchema.is_valid_semver(pack_ver)
	if not pack_ver_ok:
		diags.append(_RoomSchema.make_diag("error", "INVALID_PACK_VERSION", "version 必须为合法语义化版本：%s" % project.version, "", "version"))
	var ec_min := project.engine_compat_min.strip_edges()
	var ec_max := project.engine_compat_max.strip_edges()
	var ec_min_ok := _RoomSchema.is_valid_semver(ec_min)
	if not ec_min_ok:
		diags.append(_RoomSchema.make_diag("error", "INVALID_ENGINE_COMPAT", "engine_compat_min 必须为合法语义化版本。", "", "engine_compat_min"))
	var ec_max_ok := ec_max.is_empty() or _RoomSchema.is_valid_semver(ec_max)
	if not ec_max_ok:
		diags.append(_RoomSchema.make_diag("error", "INVALID_ENGINE_COMPAT", "engine_compat_max 必须为空或合法语义化版本。", "", "engine_compat_max"))
	if ec_min_ok and ec_max_ok and not ec_max.is_empty() and _RoomSchema.compare_semver(ec_min, ec_max) > 0:
		diags.append(_RoomSchema.make_diag("error", "INVALID_ENGINE_COMPAT", "engine_compat_min（%s）不能大于 engine_compat_max（%s）。" % [ec_min, ec_max], "", "engine_compat_min"))

	# 统一校验并规范化依赖、覆写与向下兼容版本声明，使导出产物严格匹配 L1 PackLoader / PackMerger 契约
	var normalized_deps := _normalize_and_validate_dependencies(project.dependencies, pid, diags)
	var normalized_overrides := _normalize_and_validate_overrides(project.declared_overrides, project.kind, diags)
	var normalized_compat_from := _normalize_and_validate_compat_versions(project.compatible_from_versions, pack_ver, pack_ver_ok, diags)

	var ov_set: Dictionary = {}
	for ov in normalized_overrides:
		ov_set[ov] = true

	var file_map: Dictionary = {}
	var total_bytes := 0

	if project.kind == "datapack":
		var dep_ids: Dictionary = {}
		for dep in normalized_deps:
			dep_ids[String(dep["id"])] = true
		var snap_defaults: Dictionary = capability_snapshot.get_snapshot_runtime_defaults() if capability_snapshot != null else {}

		var seen_room_ids: Dictionary = {}
		var seen_anchors: Dictionary = {}
		var extracted_rooms: Dictionary = {}
		var room_scene_paths: Dictionary = {}
		for i in range(project.room_entries.size()):
			var entry_raw: Variant = project.room_entries[i]
			if not (entry_raw is Dictionary):
				diags.append(_RoomSchema.make_diag("error", "INVALID_ROOM_ENTRY", "room_entries[%d] 必须为字典对象。" % i, "", "room_entries"))
				continue
			var entry := entry_raw as Dictionary
			var rid := String(entry.get("id", "")).strip_edges()
			var entry_scene_path := String(entry.get("scene_path", "")).strip_edges()
			if not _RoomSchema.is_valid_scoped_id(rid):
				diags.append(_attach_diag_loc(_RoomSchema.make_diag("error", "INVALID_ROOM_ID", "room_entries[%d] 房间 id 非法：%s" % [i, rid], "", "room_entries[%d].id" % i), rid, entry_scene_path, project.resource_path, ""))
				continue
			if seen_room_ids.has(rid):
				diags.append(_attach_diag_loc(_RoomSchema.make_diag("error", "DUPLICATE_ROOM_ID", "同包存在重复房间 id：%s" % rid, "", "room_entries[%d].id" % i), rid, entry_scene_path, project.resource_path, ""))
				continue
			seen_room_ids[rid] = true

			var ns := rid.get_slice(":", 0)
			if ns != pid:
				var exact_target := "rooms/" + rid
				if not ov_set.has(exact_target):
					diags.append(_attach_diag_loc(_RoomSchema.make_diag(
						"error",
						"UNDECLARED_OVERRIDE",
						"房间 %s 不属于本包命名空间 %s，须在 declared_overrides 中声明 %s。" % [rid, pid, exact_target],
						"",
						"declared_overrides"
					), rid, entry_scene_path, project.resource_path, rid))
				if capability_snapshot != null and not capability_snapshot.is_override_target_open(exact_target):
					diags.append(_attach_diag_loc(_RoomSchema.make_diag(
						"error",
						"OVERRIDE_NOT_ALLOWED",
						"目标 %s 未在游戏作者开放的覆写清单内。" % exact_target,
						"",
						"room_entries[%d].id" % i
					), rid, entry_scene_path, project.resource_path, rid))

			var anchor_id := String(entry.get("portal_anchor_id", "")).strip_edges()
			if not anchor_id.is_empty():
				if seen_anchors.has(anchor_id):
					diags.append(_attach_diag_loc(_RoomSchema.make_diag(
						"error",
						"DUPLICATE_ANCHOR_IN_PACK",
						"同一内容包禁止将两个房间挂载到同一个独占门锚点：%s" % anchor_id,
						"",
						"room_entries[%d].portal_anchor_id" % i
					), rid, entry_scene_path, project.resource_path, rid))
				seen_anchors[anchor_id] = rid

			var scene_obj: Variant = entry.get("scene", null)
			if scene_obj == null:
				if entry_scene_path.is_empty():
					diags.append(_attach_diag_loc(_RoomSchema.make_diag("error", "MISSING_ROOM_SCENE", "房间 %s 缺少 scene_path。" % rid, "", "room_entries[%d].scene_path" % i), rid, "", project.resource_path, rid))
					continue
				scene_obj = ResourceLoader.load(entry_scene_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
				if scene_obj == null or not (scene_obj is PackedScene):
					diags.append(_attach_diag_loc(_RoomSchema.make_diag("error", "LOAD_ROOM_SCENE_FAILED", "无法加载房间场景：%s" % entry_scene_path, "", "room_entries[%d].scene_path" % i), rid, entry_scene_path, project.resource_path, rid))
					continue
			elif entry_scene_path.is_empty() and scene_obj is Resource:
				entry_scene_path = (scene_obj as Resource).resource_path

			room_scene_paths[rid] = entry_scene_path
			var room_meta_with_owner := entry.duplicate(false)
			room_meta_with_owner["owner_pack_id"] = pid
			var ext := extract_room_from_scene(scene_obj, room_meta_with_owner, capability_snapshot)
			for d in (ext["diagnostics"] as Array):
				if d is Dictionary:
					diags.append(_attach_diag_loc((d as Dictionary).duplicate(true), rid, entry_scene_path, "", rid))
			if not bool(ext["ok"]):
				continue

			extracted_rooms[rid] = ext["room"] as Dictionary
			var json_bytes := JSON.stringify(ext["room"]).to_utf8_buffer()
			if json_bytes.size() > MAX_SINGLE_FILE_BYTES:
				diags.append(_attach_diag_loc(_RoomSchema.make_diag(
					"error",
					"PACK_FILE_TOO_LARGE",
					"房间 %s 导出 JSON 体积 %d 字节超过单文件安全上限（4 MiB）。" % [rid, json_bytes.size()],
					"",
					"room_entries[%d]" % i
				), rid, entry_scene_path, project.resource_path, rid))
				continue
			total_bytes += json_bytes.size()
			var rel_room := _allocate_unique_export_path(file_map, "data/rooms/", rid, ".json")
			file_map[rel_room] = json_bytes

		# 导出期提前核验同包内部房间互相指向的出口出生点，跨包或指向第一方地图的出口留给运行期 PackRoomRuntime 核验
		_validate_intra_pack_portal_entries(extracted_rooms, room_scene_paths, diags)

		# 批 2A：复用 Step 5B ContentBundleResource 导出 items / characters / dialogues / quests / encounters 纯 JSON
		if project.content_bundle != null:
			total_bytes = _export_content_bundle(
				project.content_bundle,
				pid,
				ov_set,
				dep_ids,
				capability_snapshot,
				snap_defaults,
				file_map,
				total_bytes,
				diags
			)
	else:
		var res_index: Dictionary = {}
		var res_keys: Array[String] = []
		for k in project.resource_files:
			res_keys.append(String(k))
		res_keys.sort()
		for rid in res_keys:
			if not _RoomSchema.is_valid_scoped_id(rid):
				diags.append(_RoomSchema.make_diag("error", "INVALID_RESOURCE_ID", "资源 ID 格式非法：%s" % rid, "", "resource_files"))
				continue
			var r_ns := rid.get_slice(":", 0)
			if r_ns != pid:
				if not ov_set.has(rid):
					diags.append(_RoomSchema.make_diag("error", "UNDECLARED_OVERRIDE", "覆盖外部资源 %s 须在 declared_overrides 中声明。" % rid, "", "declared_overrides"))
				if capability_snapshot != null and not capability_snapshot.is_resource_target_open(rid):
					diags.append(_RoomSchema.make_diag("error", "RESOURCE_OVERRIDE_NOT_ALLOWED", "资源 %s 未向玩家资源包开放覆写。" % rid, "", "resource_files"))
			var src_path := String(project.resource_files[rid]).strip_edges()
			var abs_path := ProjectSettings.globalize_path(src_path) if src_path.begins_with("res://") or src_path.begins_with("user://") else src_path
			if src_path.is_empty() or not FileAccess.file_exists(abs_path):
				diags.append(_RoomSchema.make_diag("error", "MISSING_SOURCE_ASSET", "资源源文件不存在：%s" % src_path, "", "resource_files." + rid))
				continue
			var ext_name := abs_path.get_extension().to_lower()
			if not ALLOWED_RESOURCE_EXTS.has(ext_name):
				diags.append(_RoomSchema.make_diag("error", "FORBIDDEN_FILE_TYPE", "资源包禁止该文件扩展名：%s" % src_path, "", "resource_files." + rid))
				continue
			var rf := FileAccess.open(abs_path, FileAccess.READ)
			if rf == null:
				diags.append(_RoomSchema.make_diag("error", "MISSING_SOURCE_ASSET", "无法读取资源源文件：%s" % src_path, "", "resource_files." + rid))
				continue
			var f_len := rf.get_length()
			if f_len > MAX_SINGLE_FILE_BYTES:
				rf.close()
				diags.append(_RoomSchema.make_diag("error", "PACK_FILE_TOO_LARGE", "资源文件超过 4 MiB 单文件上限：%s" % src_path, "", "resource_files." + rid))
				continue
			if total_bytes + f_len > MAX_PACK_TOTAL_BYTES:
				rf.close()
				diags.append(_RoomSchema.make_diag("error", "PACK_TOTAL_SIZE_EXCEEDED", "内容包累计体积超过 32 MiB 安全上限。", "", "resource_files." + rid))
				continue
			var raw_bytes := rf.get_buffer(f_len)
			rf.close()
			total_bytes += raw_bytes.size()
			var rel_asset := _allocate_unique_export_path(file_map, "assets/", rid, "." + ext_name)
			file_map[rel_asset] = raw_bytes
			res_index[rid] = rel_asset
		var idx_bytes := JSON.stringify(res_index).to_utf8_buffer()
		total_bytes += idx_bytes.size()
		file_map["resources.json"] = idx_bytes

	var manifest := {
		"schema_version": 1,
		"id": pid,
		"kind": project.kind,
		"version": pack_ver,
		"engine_compat": {"min": ec_min},
	}
	if not ec_max.is_empty():
		(manifest["engine_compat"] as Dictionary)["max"] = ec_max
	if not project.display_name.is_empty():
		manifest["display_name"] = project.display_name
	if not project.description.is_empty():
		manifest["description"] = project.description
	if not normalized_deps.is_empty():
		manifest["dependencies"] = normalized_deps
	if not normalized_overrides.is_empty():
		manifest["overrides"] = normalized_overrides
	if not normalized_compat_from.is_empty():
		manifest["compatible_from_versions"] = normalized_compat_from

	var manifest_bytes := JSON.stringify(manifest).to_utf8_buffer()
	total_bytes += manifest_bytes.size()
	file_map["pack.json"] = manifest_bytes

	if total_bytes > MAX_PACK_TOTAL_BYTES:
		diags.append(_RoomSchema.make_diag("error", "PACK_TOTAL_SIZE_EXCEEDED", "内容包总体积 %d 字节超过安全上限（32 MiB）。" % total_bytes))

	# 为尚未携带资源或场景定位信息的包级诊断补充工程资源路径（向后兼容旧字段）
	var proj_res_path := project.resource_path
	if not proj_res_path.is_empty():
		for d_item in diags:
			if d_item is Dictionary:
				var dd := d_item as Dictionary
				if String(dd.get("scene_path", "")).is_empty() and String(dd.get("resource_path", "")).is_empty():
					dd["resource_path"] = proj_res_path

	return {"ok": not _has_errors(diags), "files": file_map, "diagnostics": diags}


static func _visit_room_node(
	node: Node,
	parent_offset: Vector2,
	in_entries_group: bool,
	ctx: Dictionary
) -> void:
	var root: Node2D = ctx["root"] as Node2D
	var diags: Array[Dictionary] = ctx["diags"]
	var npath := String(root.get_path_to(node))

	# 1. 预览主角节点（名为 Player 的 CharacterBody2D）跳过数据导出，由 DataRoomBuilder 运行期统一重建
	if node is CharacterBody2D and node.name == &"Player":
		_check_node_script_and_material(node, npath, diags)
		return

	_check_node_script_and_material(node, npath, diags)

	if node is TileMapLayer:
		_extract_tile_layer(node as TileMapLayer, parent_offset, npath, ctx)
		return

	if node is MapPortal2D:
		_extract_portal(node as MapPortal2D, parent_offset, npath, ctx)
		return

	if node is EncounterZone2D:
		_extract_encounter_zone(node as EncounterZone2D, parent_offset, npath, ctx)
		return

	if node is InteractableMarker2D:
		_extract_interactable(node as InteractableMarker2D, parent_offset, npath, ctx)
		return

	if node is StaticBody2D:
		_extract_static_body(node as StaticBody2D, parent_offset, npath, ctx)
		return

	if node is Marker2D:
		_check_strict_transform(node as Node2D, npath, diags, false)
		_reject_unexpected_children(node, npath, diags)
		if in_entries_group:
			var pos := parent_offset + (node as Node2D).position
			(ctx["entries"] as Array).append({
				"id": String(node.name),
				"x": pos.x,
				"y": pos.y,
			})
		else:
			diags.append(_RoomSchema.make_diag(
				"error",
				"UNSUPPORTED_NODE_LOCATION",
				"普通 Marker2D 仅允许放置在 Entries 容器下作为出生点；交互点请使用 InteractableMarker2D。",
				npath
			))
		return

	if node is ColorRect:
		_extract_color_rect(node as ColorRect, parent_offset, npath, ctx)
		return

	if node is Sprite2D:
		_extract_sprite(node as Sprite2D, parent_offset, npath, ctx)
		return

	# 纯容器分组 Node2D（如 Entries / Solids / Decor / Portals / Interactables / TileLayers）
	if node.get_class() == "Node2D":
		var n2d := node as Node2D
		_check_strict_transform(n2d, npath, diags, false)
		var next_offset := parent_offset + n2d.position
		var next_entries := in_entries_group or node.name == &"Entries"
		for child in node.get_children():
			if child is Node:
				_visit_room_node(child as Node, next_offset, next_entries, ctx)
		return

	diags.append(_RoomSchema.make_diag(
		"error",
		"UNSUPPORTED_NODE_TYPE",
		"玩家房间不支持导出节点类型 '%s'（仅支持 Node2D 分组、TileMapLayer、StaticBody2D+RectangleShape2D、Entries/Marker2D、MapPortal2D、EncounterZone2D、InteractableMarker2D、ColorRect 与 Sprite2D）。" % node.get_class(),
		npath
	))


static func _extract_tile_layer(
	layer: TileMapLayer,
	parent_offset: Vector2,
	npath: String,
	ctx: Dictionary
) -> void:
	var diags: Array[Dictionary] = ctx["diags"]
	_check_strict_transform(layer, npath, diags, false)
	_reject_unexpected_children(layer, npath, diags)
	# 若整个 TileMapLayer 被原生禁用（enabled=false），在 Godot 中既不绘制也不碰撞，导出时直接跳过以避免重建后误激活
	if not layer.enabled:
		return
	var total_pos := parent_offset + layer.position
	if total_pos.length() > _EPS:
		diags.append(_RoomSchema.make_diag(
			"error",
			"UNSUPPORTED_TILE_LAYER_OFFSET",
			"TileMapLayer 必须位于房间原点 (0, 0) 以避免网格偏移（当前偏移 %s）。" % str(total_pos),
			npath,
			"position"
		))
	if layer.tile_set == null:
		diags.append(_RoomSchema.make_diag("error", "MISSING_TILESET", "TileMapLayer 缺少 TileSet。", npath, "tile_set"))
		return
	var ts := layer.tile_set
	if ts.tile_shape != TileSet.TILE_SHAPE_SQUARE:
		diags.append(_RoomSchema.make_diag(
			"error",
			"UNSUPPORTED_TILE_SHAPE",
			"首版玩家房间仅支持正交方形 TileSet（TILE_SHAPE_SQUARE），不支持等距/六边形网格。",
			npath,
			"tile_set.tile_shape"
		))
		return
	if ts.tile_size.x != ts.tile_size.y or ts.tile_size.x < _RoomSchema.MIN_TILE_SIZE or ts.tile_size.x > _RoomSchema.MAX_TILE_SIZE:
		diags.append(_RoomSchema.make_diag(
			"error",
			"INVALID_TILE_SIZE",
			"TileSet.tile_size 必须为 [%d, %d] 内的正方形像素尺寸（当前 %s）。" % [_RoomSchema.MIN_TILE_SIZE, _RoomSchema.MAX_TILE_SIZE, str(ts.tile_size)],
			npath,
			"tile_set.tile_size"
		))
		return
	if int(ctx["tile_size"]) < 0:
		ctx["tile_size"] = ts.tile_size.x
	elif int(ctx["tile_size"]) != ts.tile_size.x:
		diags.append(_RoomSchema.make_diag(
			"error",
			"INCONSISTENT_TILE_SIZE",
			"同一房间内所有 TileMapLayer 的 tile_size 必须一致（期望 %d，实际 %d）。" % [int(ctx["tile_size"]), ts.tile_size.x],
			npath,
			"tile_set.tile_size"
		))
		return

	var used := layer.get_used_cells()
	used.sort()
	var source_id_seen := -1
	var palette: Array = []
	var palette_map: Dictionary = {}
	var cells: Array[int] = []
	var solid_tile_hits := 0
	var non_solid_tile_hits := 0
	var explicit_solid := bool(layer.get_meta("solid", false))
	var collision_active := layer.collision_enabled
	if not collision_active and explicit_solid:
		diags.append(_RoomSchema.make_diag(
			"error",
			"CONFLICTING_TILE_COLLISION",
			"TileMapLayer 已关闭 collision_enabled，但同时设置了元数据 solid=true；请移除 solid=true 或重新开启 collision_enabled。",
			npath,
			"collision_enabled"
		))
		return
	var phys_layer_count := ts.get_physics_layers_count()
	if collision_active and phys_layer_count > 1:
		diags.append(_RoomSchema.make_diag("error", "UNSUPPORTED_TILE_COLLISION_SHAPE", "首版 TileSet 仅支持单个物理层（当前含 %d 个物理层）。" % phys_layer_count, npath, "tile_set.physics"))
		return
	var phys_col_layer := ts.get_physics_layer_collision_layer(0) if (collision_active and phys_layer_count == 1) else 0
	var has_physics_layer := collision_active and phys_layer_count == 1 and phys_col_layer != 0
	var nav_layer_count := ts.get_navigation_layers_count()

	for cell in used:
		if (
			cell.x < _RoomSchema.MIN_TILE_COORD or cell.x > _RoomSchema.MAX_TILE_COORD
			or cell.y < _RoomSchema.MIN_TILE_COORD or cell.y > _RoomSchema.MAX_TILE_COORD
		):
			diags.append(_RoomSchema.make_diag(
				"error",
				"TILE_COORD_OUT_OF_RANGE",
				"瓦片坐标 %s 超出允许范围 [%d, %d]。" % [str(cell), _RoomSchema.MIN_TILE_COORD, _RoomSchema.MAX_TILE_COORD],
				npath,
				"cells"
			))
			return
		var sid := layer.get_cell_source_id(cell)
		if source_id_seen < 0:
			source_id_seen = sid
		elif sid != source_id_seen:
			diags.append(_RoomSchema.make_diag(
				"error",
				"UNSUPPORTED_TILE_SOURCE",
				"首版单个 TileMapLayer 仅支持单一图集来源（TileSetAtlasSource），请拆分图层。",
				npath,
				"tile_set"
			))
			return
		var alt := layer.get_cell_alternative_tile(cell)
		if alt != 0:
			diags.append(_RoomSchema.make_diag(
				"error",
				"UNSUPPORTED_TILE_ALTERNATIVE",
				"首版暂不支持翻转/旋转/替代瓦片（alternative_tile=%d，位于 %s）。" % [alt, str(cell)],
				npath,
				"cells"
			))
			return
		var ac := layer.get_cell_atlas_coords(cell)
		var pkey := "%d,%d" % [ac.x, ac.y]
		var pidx := -1
		if palette_map.has(pkey):
			pidx = int(palette_map[pkey])
		else:
			pidx = palette.size()
			palette_map[pkey] = pidx
			palette.append([ac.x, ac.y])
			var src_obj := ts.get_source(sid)
			if not (src_obj is TileSetAtlasSource):
				diags.append(_RoomSchema.make_diag("error", "UNSUPPORTED_TILE_SOURCE", "仅支持 TileSetAtlasSource，不支持场景瓦片集。", npath, "tile_set"))
				return
			var atlas_src := src_obj as TileSetAtlasSource
			if atlas_src.get_tile_animation_frames_count(ac) > 1:
				diags.append(_RoomSchema.make_diag("error", "UNSUPPORTED_ANIMATED_TILE", "首版暂不支持动画瓦片（图集坐标 %s）。" % str(ac), npath, "tile_set.animation"))
				return
			var td := atlas_src.get_tile_data(ac, 0)
			if nav_layer_count > 0 and td != null:
				for nav_i in range(nav_layer_count):
					if td.get_navigation_polygon(nav_i) != null:
						diags.append(_RoomSchema.make_diag("error", "UNSUPPORTED_TILE_NAVIGATION", "首版暂不支持瓦片自定义导航网格（图集坐标 %s）。" % str(ac), npath, "tile_set.navigation"))
						return
			if has_physics_layer:
				if td != null and td.get_collision_polygons_count(0) > 0:
					if td.is_collision_polygon_one_way(0, 0):
						diags.append(_RoomSchema.make_diag(
							"error",
							"UNSUPPORTED_COLLISION_OPTION",
							"首版瓦片碰撞暂不支持 one_way 单向穿透（图集坐标 %s）；请关闭单向碰撞或改用普通实心平台。" % str(ac),
							npath,
							"tile_set.physics"
						))
						return
					if not _is_tile_box_collision(td, ts.tile_size.x):
						diags.append(_RoomSchema.make_diag(
							"error",
							"UNSUPPORTED_TILE_COLLISION_SHAPE",
							"首版瓦片碰撞仅支持整格矩形，暂不支持斜面、半格或复杂多边形碰撞（图集坐标 %s）。" % str(ac),
							npath,
							"tile_set.physics"
						))
						return
					solid_tile_hits += 1
				else:
					non_solid_tile_hits += 1
		cells.append(cell.x)
		cells.append(cell.y)
		cells.append(pidx)

	if source_id_seen >= 0 and not (ts.get_source(source_id_seen) is TileSetAtlasSource):
		diags.append(_RoomSchema.make_diag("error", "UNSUPPORTED_TILE_SOURCE", "仅支持 TileSetAtlasSource，不支持场景瓦片集。", npath, "tile_set"))
		return

	var is_solid := explicit_solid
	if solid_tile_hits > 0:
		if phys_col_layer != 1:
			diags.append(_RoomSchema.make_diag(
				"error",
				"UNSUPPORTED_COLLISION_LAYER",
				"实心瓦片物理层的 collision_layer 必须为默认第 1 层（当前为 %d），以匹配玩家角色默认碰撞遮罩；若仅作视觉层请关闭 TileMapLayer.collision_enabled。" % phys_col_layer,
				npath,
				"tile_set.physics"
			))
			return
		if non_solid_tile_hits > 0 and not explicit_solid:
			diags.append(_RoomSchema.make_diag(
				"error",
				"MIXED_TILE_LAYER_COLLISION",
				"同一 TileMapLayer 同时混用了带碰撞与无碰撞瓦片；请拆分为独立视觉层与独立实心碰撞层（或在碰撞层标记 solid=true）。",
				npath,
				"tile_set.physics"
			))
			return
		is_solid = true

	var lname := String(layer.name)
	var atlases: Dictionary = ctx["atlases"]
	var atlas_rid := String(layer.get_meta("atlas_resource_id", atlases.get(lname, "")))
	var fb_col := Color(0.24, 0.34, 0.30, 1.0) if not is_solid else Color(0.42, 0.38, 0.46, 1.0)
	if layer.has_meta("fallback_color") and layer.get_meta("fallback_color") is Color:
		fb_col = layer.get_meta("fallback_color") as Color

	ctx["total_tiles"] = int(ctx["total_tiles"]) + used.size()
	(ctx["tile_layers"] as Array).append({
		"name": lname,
		"z_index": layer.z_index,
		"solid": is_solid,
		"visible": layer.visible,
		"atlas_resource_id": atlas_rid,
		"fallback_color": [fb_col.r, fb_col.g, fb_col.b, fb_col.a],
		"palette": palette,
		"cells": cells,
	})


static func _is_tile_box_collision(td: TileData, tile_size: int) -> bool:
	if td.get_collision_polygons_count(0) != 1:
		return false
	var pts := td.get_collision_polygon_points(0, 0)
	if pts.size() != 4:
		return false
	var half := float(tile_size) * 0.5
	var expected: Array[Vector2] = [
		Vector2(-half, -half),
		Vector2(half, -half),
		Vector2(half, half),
		Vector2(-half, half),
	]
	for exp_pt in expected:
		var matched := false
		for p in pts:
			if absf(p.x - exp_pt.x) <= 0.5 and absf(p.y - exp_pt.y) <= 0.5:
				matched = true
				break
		if not matched:
			return false
	return true


static func _extract_static_body(
	body: StaticBody2D,
	parent_offset: Vector2,
	npath: String,
	ctx: Dictionary
) -> void:
	var diags: Array[Dictionary] = ctx["diags"]
	_check_strict_transform(body, npath, diags, false)
	var body_pos := parent_offset + body.position
	var body_collides := body.collision_layer != 0
	var bad_layer_reported := false
	var found_shape := false
	for child in body.get_children():
		if not (child is Node):
			continue
		var cpath := npath + "/" + String((child as Node).name)
		_check_node_script_and_material(child as Node, cpath, diags)
		if child is CollisionShape2D:
			var cs := child as CollisionShape2D
			_check_strict_transform(cs, cpath, diags, false)
			_reject_unexpected_children(cs, cpath, diags)
			if cs.shape is RectangleShape2D:
				found_shape = true
				# 禁用碰撞形状或 collision_layer=0 时保留为可通行（跳过写入 solids，仍保留同节点下的视觉装饰子节点）
				if cs.disabled or not body_collides:
					continue
				if body.collision_layer != 1 and not bad_layer_reported:
					bad_layer_reported = true
					diags.append(_RoomSchema.make_diag(
						"error",
						"UNSUPPORTED_COLLISION_LAYER",
						"StaticBody2D 的 collision_layer 仅支持默认第 1 层（碰撞）或 0（关闭碰撞），当前为 %d。" % body.collision_layer,
						npath,
						"collision_layer"
					))
					continue
				if cs.one_way_collision:
					diags.append(_RoomSchema.make_diag(
						"error",
						"UNSUPPORTED_COLLISION_OPTION",
						"首版矩形碰撞体暂不支持 one_way_collision 单向穿透；请关闭该选项或改用普通实心平台。",
						cpath,
						"one_way_collision"
					))
					continue
				var r := cs.shape as RectangleShape2D
				var pos := body_pos + cs.position
				(ctx["solids"] as Array).append({
					"name": String(body.name) if body.get_child_count() == 1 else "%s_%s" % [String(body.name), String(cs.name)],
					"x": pos.x,
					"y": pos.y,
					"w": r.size.x,
					"h": r.size.y,
				})
			else:
				diags.append(_RoomSchema.make_diag(
					"error",
					"UNSUPPORTED_COLLISION_SHAPE",
					"首版碰撞体仅支持 RectangleShape2D，不支持 '%s'。" % (cs.shape.get_class() if cs.shape != null else "null"),
					cpath,
					"shape"
				))
		elif child is CollisionPolygon2D:
			diags.append(_RoomSchema.make_diag("error", "UNSUPPORTED_COLLISION_SHAPE", "首版不支持 CollisionPolygon2D，请使用矩形 RectangleShape2D。", cpath))
		elif child is ColorRect:
			_extract_color_rect(child as ColorRect, body_pos, cpath, ctx)
		elif child is Sprite2D:
			_extract_sprite(child as Sprite2D, body_pos, cpath, ctx)
		else:
			diags.append(_RoomSchema.make_diag("error", "UNSUPPORTED_NODE_TYPE", "StaticBody2D 下不支持子节点类型 '%s'。" % (child as Node).get_class(), cpath))
	if not found_shape:
		diags.append(_RoomSchema.make_diag("error", "MISSING_COLLISION_SHAPE", "StaticBody2D 缺少有效的 RectangleShape2D 子节点。", npath))


static func _extract_portal(
	portal: MapPortal2D,
	parent_offset: Vector2,
	npath: String,
	ctx: Dictionary
) -> void:
	var diags: Array[Dictionary] = ctx["diags"]
	_check_strict_transform(portal, npath, diags, false)
	var p_pos := parent_offset + portal.position
	var rect_sz := Vector2.ZERO
	var shape_offset := Vector2.ZERO
	var shape_disabled := false
	var shape_count := 0
	for child in portal.get_children():
		if not (child is Node):
			continue
		var cpath := npath + "/" + String((child as Node).name)
		_check_node_script_and_material(child as Node, cpath, diags)
		if child is CollisionShape2D:
			var cs := child as CollisionShape2D
			_check_strict_transform(cs, cpath, diags, false)
			_reject_unexpected_children(cs, cpath, diags)
			if cs.shape is RectangleShape2D:
				shape_count += 1
				if shape_count > 1:
					diags.append(_RoomSchema.make_diag("error", "MULTIPLE_PORTAL_SHAPES", "MapPortal2D 仅允许包含一个 RectangleShape2D 触发区域。", cpath))
				else:
					rect_sz = (cs.shape as RectangleShape2D).size
					shape_offset = cs.position
					shape_disabled = cs.disabled
			else:
				diags.append(_RoomSchema.make_diag("error", "UNSUPPORTED_COLLISION_SHAPE", "MapPortal2D 仅支持 RectangleShape2D。", cpath, "shape"))
		elif child is ColorRect:
			_extract_color_rect(child as ColorRect, p_pos, cpath, ctx)
		else:
			diags.append(_RoomSchema.make_diag("error", "UNSUPPORTED_NODE_TYPE", "MapPortal2D 下不支持子节点类型 '%s'。" % (child as Node).get_class(), cpath))
	if rect_sz.x <= 0.0 or rect_sz.y <= 0.0:
		diags.append(_RoomSchema.make_diag("error", "MISSING_PORTAL_SHAPE", "MapPortal2D 缺少有效的 RectangleShape2D 触发区域。", npath))
		return

	var snap: PackCapabilityManifest = ctx["snapshot"] as PackCapabilityManifest
	var owner_pid := String(ctx["owner_pack_id"])
	var room_id := String(ctx["room_id"])
	var snap_defs: Dictionary = ctx["snap_defaults"] as Dictionary
	if not String(portal.mode_override).is_empty():
		_ContentRules.validate_capability_selection(
			String(portal.mode_override),
			"exploration_mode",
			snap,
			null,
			snap_defs,
			owner_pid,
			room_id,
			"mode_override",
			diags,
			true
		)

	var clean_placement: Dictionary = {}
	if not portal.target_placement.is_empty():
		var tp_val := _RoomSchema.validate_placement_dict(portal.target_placement, "target_placement", diags, npath)
		if bool(tp_val["ok"]):
			clean_placement = tp_val["value"] as Dictionary

	var cond_res := _extract_optional_condition_meta(portal, "condition", npath, "condition", diags)
	var locked_text := ""
	if portal.has_meta("locked_text"):
		var lt_raw: Variant = portal.get_meta("locked_text")
		if lt_raw is String:
			locked_text = String(lt_raw)
		else:
			diags.append(_RoomSchema.make_diag("error", "INVALID_PORTAL_LOCKED_TEXT", "MapPortal2D 元数据 locked_text 必须为字符串。", npath, "locked_text"))

	# 统一保留禁用语义：CollisionShape2D.disabled、monitoring=false 或 collision_mask=0 均导出为 enabled=false，绝不静默恢复触发
	var effective_enabled := portal.enabled and portal.monitoring and portal.collision_mask != 0 and not shape_disabled
	if effective_enabled and (portal.collision_mask & 1) == 0:
		diags.append(_RoomSchema.make_diag(
			"error",
			"UNSUPPORTED_COLLISION_LAYER",
			"启用状态的 MapPortal2D 的 collision_mask 必须包含主角默认第 1 层（当前为 %d）；若需禁用触发请关闭 enabled 或设 collision_mask=0。" % portal.collision_mask,
			npath,
			"collision_mask"
		))
	var final_pos := p_pos + shape_offset
	var portal_dict: Dictionary = {
		"name": String(portal.name),
		"x": final_pos.x,
		"y": final_pos.y,
		"w": rect_sz.x,
		"h": rect_sz.y,
		"target_map_id": portal.target_map_id,
		"target_entry_id": portal.target_entry_id,
		"mode_override": String(portal.mode_override),
		"fade_duration_sec": portal.fade_duration_sec,
		"enabled": effective_enabled,
	}
	if not clean_placement.is_empty():
		portal_dict["target_placement"] = clean_placement
	if bool(cond_res["present"]) and not (cond_res["value"] as Dictionary).is_empty():
		portal_dict["condition"] = cond_res["value"]
	if not locked_text.is_empty():
		portal_dict["locked_text"] = locked_text
	(ctx["portals"] as Array).append(portal_dict)


static func _extract_encounter_zone(
	zone: EncounterZone2D,
	parent_offset: Vector2,
	npath: String,
	ctx: Dictionary
) -> void:
	var diags: Array[Dictionary] = ctx["diags"]
	_check_strict_transform(zone, npath, diags, false)
	var z_pos := parent_offset + zone.position
	var rect_sz := Vector2.ZERO
	var shape_offset := Vector2.ZERO
	var shape_disabled := false
	var shape_count := 0
	for child in zone.get_children():
		if not (child is Node):
			continue
		var cpath := npath + "/" + String((child as Node).name)
		_check_node_script_and_material(child as Node, cpath, diags)
		if child is CollisionShape2D:
			var cs := child as CollisionShape2D
			_check_strict_transform(cs, cpath, diags, false)
			_reject_unexpected_children(cs, cpath, diags)
			if cs.shape is RectangleShape2D:
				shape_count += 1
				if shape_count > 1:
					diags.append(_RoomSchema.make_diag("error", "MULTIPLE_ENCOUNTER_ZONE_SHAPES", "EncounterZone2D 仅允许包含一个 RectangleShape2D 触发区域。", cpath))
				else:
					rect_sz = (cs.shape as RectangleShape2D).size
					shape_offset = cs.position
					shape_disabled = cs.disabled
			else:
				diags.append(_RoomSchema.make_diag("error", "UNSUPPORTED_COLLISION_SHAPE", "EncounterZone2D 仅支持 RectangleShape2D。", cpath, "shape"))
		elif child is ColorRect:
			_extract_color_rect(child as ColorRect, z_pos, cpath, ctx)
		else:
			diags.append(_RoomSchema.make_diag("error", "UNSUPPORTED_NODE_TYPE", "EncounterZone2D 下不支持子节点类型 '%s'。" % (child as Node).get_class(), cpath))
	if rect_sz.x <= 0.0 or rect_sz.y <= 0.0:
		diags.append(_RoomSchema.make_diag("error", "MISSING_ENCOUNTER_ZONE_SHAPE", "EncounterZone2D 缺少有效的 RectangleShape2D 触发区域。", npath))
		return

	var snap: PackCapabilityManifest = ctx["snapshot"] as PackCapabilityManifest
	var owner_pid := String(ctx["owner_pack_id"])
	var room_id := String(ctx["room_id"])
	var snap_defs: Dictionary = ctx["snap_defaults"] as Dictionary
	var bm_str := String(zone.battle_mode_id)
	# 留空表示沿用所引遭遇自身的 battle_mode_id（与 MapPortal2D.mode_override 语义一致，启动期再按最终遭遇解析校验）
	if not bm_str.is_empty():
		_ContentRules.validate_capability_selection(
			bm_str,
			"battle_mode",
			snap,
			null,
			snap_defs,
			owner_pid,
			room_id,
			"battle_mode_id",
			diags,
			true
		)

	var san_meta := LocationRecord.sanitize_json_value(zone.metadata, 0)
	var clean_meta: Dictionary = {}
	if not bool(san_meta.get("ok", false)) or not (san_meta["value"] is Dictionary):
		diags.append(_RoomSchema.make_diag("error", "INVALID_ENCOUNTER_ZONE_METADATA", "EncounterZone2D.metadata 必须为合法纯 JSON 对象。", npath, "metadata"))
	else:
		clean_meta = (san_meta["value"] as Dictionary).duplicate(true)

	for reserved_mk in ["pack_clear_flag", "pack_condition", "__pack_runtime_clear_flag"]:
		if clean_meta.has(reserved_mk):
			diags.append(_RoomSchema.make_diag("error", "RESERVED_ENCOUNTER_ZONE_METADATA_KEY", "EncounterZone2D.metadata 禁止使用保留键 '%s'。" % reserved_mk, npath, "metadata." + reserved_mk))

	var has_meta_cf := zone.has_meta("clear_flag") and zone.get_meta("clear_flag") != null
	var has_dict_cf := clean_meta.has("clear_flag")
	var clear_flag := ""
	if has_meta_cf and has_dict_cf:
		diags.append(_RoomSchema.make_diag("error", "DUPLICATE_ENCOUNTER_ZONE_FLAG", "EncounterZone2D 同时在节点元数据与 metadata 中设置了 clear_flag，请只保留一处。", npath, "clear_flag"))
		clean_meta.erase("clear_flag")
	elif has_meta_cf:
		var cf_raw: Variant = zone.get_meta("clear_flag")
		if cf_raw is String:
			clear_flag = String(cf_raw)
		else:
			diags.append(_RoomSchema.make_diag("error", "INVALID_ENCOUNTER_ZONE_FLAG", "EncounterZone2D 元数据 clear_flag 必须为字符串。", npath, "clear_flag"))
	elif has_dict_cf:
		var dict_cf: Variant = clean_meta["clear_flag"]
		clean_meta.erase("clear_flag")
		if dict_cf is String:
			clear_flag = String(dict_cf)
		else:
			diags.append(_RoomSchema.make_diag("error", "INVALID_ENCOUNTER_ZONE_FLAG", "EncounterZone2D.metadata.clear_flag 必须为字符串。", npath, "metadata.clear_flag"))
	if not clear_flag.is_empty():
		_ContentRules.validate_flag_write(clear_flag, owner_pid, snap, diags, room_id, "encounter_zones.clear_flag", true)

	var cond_res := _extract_optional_condition_meta(zone, "condition", npath, "condition", diags)
	var has_dict_cond := clean_meta.has("condition")
	var cond_dict: Dictionary = cond_res["value"] as Dictionary if bool(cond_res["present"]) else {}
	if bool(cond_res["present"]) and has_dict_cond:
		diags.append(_RoomSchema.make_diag("error", "DUPLICATE_ENCOUNTER_ZONE_CONDITION", "EncounterZone2D 同时在节点元数据与 metadata 中设置了 condition，请只保留一处。", npath, "condition"))
		clean_meta.erase("condition")
	elif has_dict_cond:
		var dict_cond: Variant = clean_meta["condition"]
		clean_meta.erase("condition")
		if dict_cond is Dictionary and ConditionEvaluator.validate(dict_cond as Dictionary) == OK:
			cond_dict = (dict_cond as Dictionary).duplicate(true)
		else:
			diags.append(_RoomSchema.make_diag("error", "INVALID_ENCOUNTER_ZONE_CONDITION", "EncounterZone2D.metadata.condition 非法。", npath, "metadata.condition"))

	var effective_enabled := zone.enabled and zone.monitoring and zone.collision_mask != 0 and not shape_disabled
	if effective_enabled and (zone.collision_mask & 1) == 0:
		diags.append(_RoomSchema.make_diag(
			"error",
			"UNSUPPORTED_COLLISION_LAYER",
			"启用状态的 EncounterZone2D 的 collision_mask 必须包含主角默认第 1 层（当前为 %d）；若需禁用触发请关闭 enabled 或设 collision_mask=0。" % zone.collision_mask,
			npath,
			"collision_mask"
		))
	var pol_str := (
		"once_per_instance"
		if zone.trigger_policy == EncounterZone2D.TriggerPolicy.ONCE_PER_INSTANCE
		else "rearm_on_exit"
	)
	var final_pos := z_pos + shape_offset
	var zone_dict: Dictionary = {
		"name": String(zone.name),
		"x": final_pos.x,
		"y": final_pos.y,
		"w": rect_sz.x,
		"h": rect_sz.y,
		"encounter_id": zone.encounter_id,
		"battle_mode_id": bm_str,
		"trigger_policy": pol_str,
		"enabled": effective_enabled,
	}
	if not clear_flag.is_empty():
		zone_dict["clear_flag"] = clear_flag
	if not cond_dict.is_empty():
		zone_dict["condition"] = cond_dict
	if not clean_meta.is_empty():
		zone_dict["metadata"] = clean_meta
	(ctx["encounter_zones"] as Array).append(zone_dict)


static func _extract_interactable(
	im: InteractableMarker2D,
	parent_offset: Vector2,
	npath: String,
	ctx: Dictionary
) -> void:
	var diags: Array[Dictionary] = ctx["diags"]
	_check_strict_transform(im, npath, diags, false)
	var pos := parent_offset + im.position
	var owner_pid := String(ctx["owner_pack_id"])
	var room_id := String(ctx["room_id"])
	var snap: PackCapabilityManifest = ctx["snapshot"] as PackCapabilityManifest
	var snap_defs: Dictionary = ctx["snap_defaults"] as Dictionary

	var payload: Dictionary = im.extra_payload.duplicate(true)
	var cond_meta := _extract_optional_condition_meta(im, "condition", npath, "condition", diags)
	if bool(cond_meta["present"]) and not (cond_meta["value"] as Dictionary).is_empty():
		if payload.has("condition"):
			diags.append(_RoomSchema.make_diag("error", "DUPLICATE_INTERACTABLE_CONDITION", "InteractableMarker2D 同时在节点元数据与 extra_payload 中设置了 condition，请只保留一处。", npath, "condition"))
		else:
			payload["condition"] = cond_meta["value"]

	# 纠偏二：交互点主动派发的自定义任务事件不得使用保留标准前缀且须符合命名空间或开放事件规则
	if not im.quest_event_id.is_empty():
		_ContentRules.validate_produced_quest_event(im.quest_event_id, owner_pid, snap, diags, room_id, "interactables.quest_event_id", true)
		if not im.dialogue_id.is_empty():
			diags.append(_RoomSchema.make_diag(
				"warning",
				"REDUNDANT_INTERACTABLE_QUEST_EVENT",
				"交互标记 '%s' 已配置 dialogue_id（对话正常完成将自动产生 dialogue_ended:%s），同时填写 quest_event_id 易造成歧义。" % [im.interactable_id, im.dialogue_id],
				npath,
				"quest_event_id"
			))

	# 纠偏三：统一核验交互点一次性拾取与遭遇清除旗标的写入隔离及战斗玩法开放范围
	var pickup_item := String(payload.get("pickup_item_id", "")) if payload.get("pickup_item_id", "") is String else ""
	if not pickup_item.is_empty():
		_ContentRules.validate_item_write(pickup_item, owner_pid, snap, diags, room_id, "extra_payload.pickup_item_id", true)
	var pickup_flag := String(payload.get("pickup_flag", "")) if payload.get("pickup_flag", "") is String else ""
	if not pickup_flag.is_empty():
		_ContentRules.validate_flag_write(pickup_flag, owner_pid, snap, diags, room_id, "extra_payload.pickup_flag", true)
	var clear_flag := String(payload.get("clear_flag", "")) if payload.get("clear_flag", "") is String else ""
	if not clear_flag.is_empty():
		_ContentRules.validate_flag_write(clear_flag, owner_pid, snap, diags, room_id, "extra_payload.clear_flag", true)
	var bm_str := String(payload.get("battle_mode_id", "")) if payload.get("battle_mode_id", "") is String else ""
	if not bm_str.is_empty():
		_ContentRules.validate_capability_selection(bm_str, "battle_mode", snap, null, snap_defs, owner_pid, room_id, "extra_payload.battle_mode_id", diags, true)

	(ctx["interactables"] as Array).append({
		"id": im.interactable_id,
		"display_name": im.display_name,
		"x": pos.x,
		"y": pos.y,
		"dialogue_id": im.dialogue_id,
		"dialogue_cue": im.dialogue_cue,
		"quest_event_id": im.quest_event_id,
		"extra_payload": payload,
	})
	for child in im.get_children():
		if not (child is Node):
			continue
		var cpath := npath + "/" + String((child as Node).name)
		_check_node_script_and_material(child as Node, cpath, diags)
		if child is ColorRect:
			_extract_color_rect(child as ColorRect, pos, cpath, ctx)
		elif child is Sprite2D:
			_extract_sprite(child as Sprite2D, pos, cpath, ctx)
		else:
			diags.append(_RoomSchema.make_diag("error", "UNSUPPORTED_NODE_TYPE", "InteractableMarker2D 下不支持子节点 '%s'。" % (child as Node).get_class(), cpath))


static func _extract_color_rect(
	cr: ColorRect,
	parent_offset: Vector2,
	npath: String,
	ctx: Dictionary
) -> void:
	var diags: Array[Dictionary] = ctx["diags"]
	_reject_unexpected_children(cr, npath, diags)
	if absf(cr.rotation) > _EPS or not cr.scale.is_equal_approx(Vector2.ONE):
		diags.append(_RoomSchema.make_diag("error", "UNSUPPORTED_TRANSFORM", "ColorRect 不支持旋转或缩放，请直接调整 size/offset。", npath, "transform"))
		return
	var w := cr.offset_right - cr.offset_left
	var h := cr.offset_bottom - cr.offset_top
	if w <= 0.0:
		w = cr.size.x
	if h <= 0.0:
		h = cr.size.y
	(ctx["visual_props"] as Array).append({
		"name": String(cr.name),
		"kind": "color_rect",
		"x": parent_offset.x + cr.offset_left,
		"y": parent_offset.y + cr.offset_top,
		"w": w,
		"h": h,
		"z_index": cr.z_index,
		"color": [cr.color.r, cr.color.g, cr.color.b, cr.color.a],
	})


static func _extract_sprite(
	spr: Sprite2D,
	parent_offset: Vector2,
	npath: String,
	ctx: Dictionary
) -> void:
	var diags: Array[Dictionary] = ctx["diags"]
	_reject_unexpected_children(spr, npath, diags)
	if absf(spr.rotation) > _EPS or absf(spr.skew) > _EPS:
		diags.append(_RoomSchema.make_diag("error", "UNSUPPORTED_TRANSFORM", "首版 Sprite2D 装饰不支持旋转或斜切。", npath, "transform"))
		return
	if spr.scale.x <= 0.0 or spr.scale.y <= 0.0:
		diags.append(_RoomSchema.make_diag("error", "UNSUPPORTED_TRANSFORM", "Sprite2D 缩放分量必须为正值。", npath, "scale"))
		return
	var base_sz := Vector2(16.0, 16.0)
	var reg: Array[float] = []
	if spr.region_enabled and spr.region_rect.size.x > 0.0 and spr.region_rect.size.y > 0.0:
		base_sz = spr.region_rect.size
		reg = [spr.region_rect.position.x, spr.region_rect.position.y, spr.region_rect.size.x, spr.region_rect.size.y]
	elif spr.texture != null:
		base_sz = spr.texture.get_size()
	var rid := String(spr.get_meta("resource_id", "")).strip_edges()
	if spr.texture != null and rid.is_empty():
		diags.append(_RoomSchema.make_diag(
			"warning",
			"UNBOUND_SPRITE_RESOURCE",
			"Sprite2D 未设置 resource_id 元数据，导出后将回退为色块占位；如需保留贴图请绑定 resourcepack 资源 ID。",
			npath,
			"resource_id"
		))
	var pos := parent_offset + spr.position
	(ctx["visual_props"] as Array).append({
		"name": String(spr.name),
		"kind": "sprite",
		"x": pos.x,
		"y": pos.y,
		"w": base_sz.x * spr.scale.x,
		"h": base_sz.y * spr.scale.y,
		"z_index": spr.z_index,
		"resource_id": rid,
		"region": reg,
		"color": [spr.modulate.r, spr.modulate.g, spr.modulate.b, spr.modulate.a],
	})


static func _check_node_script_and_material(node: Node, npath: String, diags: Array[Dictionary]) -> void:
	var scr: Variant = node.get_script()
	if scr != null and scr is Script:
		var spath := String((scr as Script).resource_path)
		if not _WHITELIST_SCRIPT_PATHS.has(spath):
			diags.append(_RoomSchema.make_diag(
				"error",
				"UNSUPPORTED_SCRIPT",
				"玩家房间禁止附加自定义脚本（%s）；首版仅允许引擎白名单房间组件。" % (spath if not spath.is_empty() else "<inline_script>"),
				npath,
				"script"
			))
	if node is CanvasItem and (node as CanvasItem).material != null:
		diags.append(_RoomSchema.make_diag(
			"error",
			"UNSUPPORTED_MATERIAL",
			"首版玩家房间不支持自定义 ShaderMaterial / CanvasItemMaterial。",
			npath,
			"material"
		))


static func _check_strict_transform(node: Node2D, npath: String, diags: Array[Dictionary], disallow_pos: bool) -> void:
	if disallow_pos and node.position.length() > _EPS:
		diags.append(_RoomSchema.make_diag("error", "UNSUPPORTED_TRANSFORM", "房间根节点位置必须为 (0, 0)。", npath, "position"))
	if absf(node.rotation) > _EPS:
		diags.append(_RoomSchema.make_diag("error", "UNSUPPORTED_TRANSFORM", "首版玩家房间不支持非零旋转（rotation=%.3f）。" % node.rotation, npath, "rotation"))
	if absf(node.skew) > _EPS:
		diags.append(_RoomSchema.make_diag("error", "UNSUPPORTED_TRANSFORM", "首版玩家房间不支持非零斜切（skew=%.3f）。" % node.skew, npath, "skew"))
	if not node.scale.is_equal_approx(Vector2.ONE):
		diags.append(_RoomSchema.make_diag("error", "UNSUPPORTED_TRANSFORM", "首版碰撞/瓦片/触发节点不支持非 (1, 1) 缩放（scale=%s）。" % str(node.scale), npath, "scale"))


static func _reject_unexpected_children(node: Node, npath: String, diags: Array[Dictionary]) -> void:
	for child in node.get_children():
		if not (child is Node):
			continue
		var cpath := npath + "/" + String((child as Node).name)
		_check_node_script_and_material(child as Node, cpath, diags)
		diags.append(_RoomSchema.make_diag(
			"error",
			"UNSUPPORTED_NODE_TYPE",
			"叶节点 '%s' 下不支持继续挂载子节点 '%s'（导出不会静默忽略子树，请移至房间根节点或分组节点下）。" % [node.get_class(), (child as Node).get_class()],
			cpath
		))


static func _allocate_unique_export_path(file_map: Dictionary, prefix: String, scoped_id: String, ext_suffix: String) -> String:
	var base := prefix + scoped_id.replace(":", "__").replace("/", "__") + ext_suffix
	if not file_map.has(base):
		return base
	var digest := scoped_id.sha256_text().substr(0, 8)
	var candidate := prefix + scoped_id.replace(":", "__").replace("/", "__") + "_" + digest + ext_suffix
	var seq := 2
	while file_map.has(candidate):
		candidate = prefix + scoped_id.replace(":", "__").replace("/", "__") + "_" + digest + "_" + str(seq) + ext_suffix
		seq += 1
	return candidate


static func _resolve_safe_output_path(raw_path: String) -> String:
	var trimmed := raw_path.strip_edges()
	if trimmed.is_empty() or trimmed.to_utf8_buffer().has(0):
		return ""
	var norm_raw := trimmed.replace("\\", "/")
	for seg in norm_raw.split("/"):
		if seg == "..":
			return ""
	var raw_simple := norm_raw.simplify_path()
	if raw_simple.is_empty() or raw_simple == "." or raw_simple == "/":
		return ""
	var abs_p := ProjectSettings.globalize_path(trimmed) if (trimmed.begins_with("res://") or trimmed.begins_with("user://")) else norm_raw
	if not abs_p.is_absolute_path():
		var cwd_dir := DirAccess.open(".")
		if cwd_dir == null:
			return ""
		abs_p = cwd_dir.get_current_dir().path_join(abs_p)
	abs_p = abs_p.simplify_path()
	if abs_p.ends_with("/") and abs_p.length() > 1:
		abs_p = abs_p.trim_suffix("/")
	if abs_p.is_empty() or abs_p == "." or abs_p == "/" or (abs_p.length() <= 3 and abs_p.ends_with(":")):
		return ""
	var proj_root := ProjectSettings.globalize_path("res://").simplify_path().trim_suffix("/")
	if abs_p == proj_root:
		return ""
	return abs_p


static func _is_path_symlink(abs_path: String) -> bool:
	var clean := abs_path.trim_suffix("/")
	var parent := clean.get_base_dir()
	var leaf := clean.get_file()
	if parent.is_empty() or leaf.is_empty():
		return false
	var d := DirAccess.open(parent)
	if d == null:
		return false
	return d.is_link(leaf)


static func _verify_safe_export_dir_overwrite(abs_dir: String) -> Dictionary:
	if _is_path_symlink(abs_dir):
		return {"ok": false, "message": "目标导出目录本身为符号链接，拒绝清空覆写：%s" % abs_dir}
	var d := DirAccess.open(abs_dir)
	if d == null:
		return {"ok": false, "message": "无法检查目标导出目录：%s" % abs_dir}
	d.include_navigational = false
	d.include_hidden = true
	if d.list_dir_begin() != OK:
		return {"ok": false, "message": "无法枚举目标导出目录：%s" % abs_dir}
	var top_entries: Array[String] = []
	while true:
		var item := d.get_next()
		if item.is_empty():
			break
		if d.is_link(item):
			d.list_dir_end()
			return {"ok": false, "message": "目标导出目录包含符号链接 '%s'，拒绝清空覆写。" % item}
		top_entries.append(item)
	d.list_dir_end()
	if top_entries.is_empty():
		return {"ok": true, "message": ""}
	# 非空目录仅当确为既有导出包目录（根含普通文件 pack.json 且仅含白名单包顶层项，且内部无任何符号链接）才允许覆写
	var pack_json_path := abs_dir.path_join("pack.json")
	if not top_entries.has("pack.json") or not FileAccess.file_exists(pack_json_path) or DirAccess.dir_exists_absolute(pack_json_path):
		return {"ok": false, "message": "目标导出目录非空且不含普通文件 pack.json，为防止误删无关文件已拒绝覆盖：%s" % abs_dir}
	var allowed_top := {"pack.json": true, "resources.json": true, "data": true, "assets": true}
	for name in top_entries:
		if not allowed_top.has(name):
			return {"ok": false, "message": "目标导出目录包含非内容包条目 '%s'，拒绝清空覆写：%s" % [name, abs_dir]}
		var full := abs_dir.path_join(name)
		if DirAccess.dir_exists_absolute(full) and _dir_contains_symlink(full):
			return {"ok": false, "message": "目标导出目录子目录 '%s' 含符号链接，拒绝清空覆写。" % name}
	return {"ok": true, "message": ""}


static func _dir_contains_symlink(abs_dir: String) -> bool:
	var d := DirAccess.open(abs_dir)
	if d == null:
		return true
	d.include_navigational = false
	d.include_hidden = true
	if d.list_dir_begin() != OK:
		return true
	var subdirs: Array[String] = []
	while true:
		var item := d.get_next()
		if item.is_empty():
			break
		if d.is_link(item):
			d.list_dir_end()
			return true
		var full := abs_dir.path_join(item)
		if DirAccess.dir_exists_absolute(full):
			subdirs.append(full)
	d.list_dir_end()
	for sub in subdirs:
		if _dir_contains_symlink(sub):
			return true
	return false


static func _normalize_and_validate_dependencies(
	deps_in: Array[Dictionary],
	pack_id: String,
	diags: Array[Dictionary]
) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var seen: Dictionary = {}
	for i in range(deps_in.size()):
		var raw: Variant = deps_in[i]
		if not (raw is Dictionary):
			diags.append(_RoomSchema.make_diag("error", "INVALID_DEPENDENCIES", "dependencies[%d] 必须为字典对象。" % i, "", "dependencies"))
			continue
		var d := raw as Dictionary
		var ok_keys := true
		for dk in d:
			var dks := String(dk)
			if dks != "id" and dks != "min_version" and dks != "max_version":
				diags.append(_RoomSchema.make_diag("error", "INVALID_DEPENDENCIES", "dependencies[%d] 包含未知字段：%s" % [i, dks], "", "dependencies"))
				ok_keys = false
		var id_raw: Variant = d.get("id", "")
		if not (id_raw is String) or not _RoomSchema.is_valid_namespace(String(id_raw)):
			diags.append(_RoomSchema.make_diag("error", "INVALID_DEPENDENCIES", "dependencies[%d].id 格式非法：%s" % [i, str(id_raw)], "", "dependencies"))
			continue
		var dep_id := String(id_raw)
		if dep_id == pack_id:
			diags.append(_RoomSchema.make_diag("error", "SELF_DEPENDENCY", "内容包不能依赖自身：%s" % dep_id, "", "dependencies"))
			continue
		if seen.has(dep_id):
			diags.append(_RoomSchema.make_diag("error", "DUPLICATE_DEPENDENCY", "存在重复依赖项：%s" % dep_id, "", "dependencies"))
			continue
		seen[dep_id] = true

		var dep_min := ""
		var min_ok := true
		if d.has("min_version") and d["min_version"] != null:
			if not (d["min_version"] is String):
				diags.append(_RoomSchema.make_diag("error", "INVALID_DEPENDENCIES", "依赖 %s 的 min_version 必须为字符串。" % dep_id, "", "dependencies"))
				min_ok = false
			else:
				dep_min = String(d["min_version"]).strip_edges()
				if not dep_min.is_empty() and not _RoomSchema.is_valid_semver(dep_min):
					diags.append(_RoomSchema.make_diag("error", "INVALID_DEPENDENCIES", "依赖 %s 的 min_version 必须为合法语义化版本：%s" % [dep_id, dep_min], "", "dependencies"))
					min_ok = false

		var dep_max := ""
		var max_ok := true
		if d.has("max_version") and d["max_version"] != null:
			if not (d["max_version"] is String):
				diags.append(_RoomSchema.make_diag("error", "INVALID_DEPENDENCIES", "依赖 %s 的 max_version 必须为字符串。" % dep_id, "", "dependencies"))
				max_ok = false
			else:
				dep_max = String(d["max_version"]).strip_edges()
				if not dep_max.is_empty() and not _RoomSchema.is_valid_semver(dep_max):
					diags.append(_RoomSchema.make_diag("error", "INVALID_DEPENDENCIES", "依赖 %s 的 max_version 必须为合法语义化版本：%s" % [dep_id, dep_max], "", "dependencies"))
					max_ok = false

		if min_ok and max_ok and not dep_min.is_empty() and not dep_max.is_empty():
			if _RoomSchema.compare_semver(dep_min, dep_max) > 0:
				diags.append(_RoomSchema.make_diag("error", "INVALID_DEPENDENCIES", "依赖 %s 的版本上下界矛盾（%s > %s）。" % [dep_id, dep_min, dep_max], "", "dependencies"))
				continue

		if ok_keys and min_ok and max_ok:
			var item: Dictionary = {"id": dep_id}
			if not dep_min.is_empty():
				item["min_version"] = dep_min
			if not dep_max.is_empty():
				item["max_version"] = dep_max
			out.append(item)
	return out


static func _normalize_and_validate_overrides(
	overrides_in: PackedStringArray,
	kind: String,
	diags: Array[Dictionary]
) -> Array[String]:
	var out: Array[String] = []
	var seen: Dictionary = {}
	for ov in overrides_in:
		var ovs := String(ov)
		var valid := (
			_RoomSchema.is_valid_category_target(ovs)
			if kind == "datapack"
			else _RoomSchema.is_valid_scoped_id(ovs)
		)
		if not valid:
			diags.append(_RoomSchema.make_diag("error", "INVALID_OVERRIDES", "declared_overrides 目标格式非法：%s" % ovs, "", "declared_overrides"))
			continue
		if not seen.has(ovs):
			seen[ovs] = true
			out.append(ovs)
	return out


static func _normalize_and_validate_compat_versions(
	compat_in: PackedStringArray,
	pack_version: String,
	pack_version_ok: bool,
	diags: Array[Dictionary]
) -> Array[String]:
	var out: Array[String] = []
	var seen: Dictionary = {}
	for cv in compat_in:
		var cvs := String(cv).strip_edges()
		if not _RoomSchema.is_valid_semver(cvs):
			diags.append(_RoomSchema.make_diag("error", "INVALID_COMPAT_VERSIONS", "compatible_from_versions 包含非法版本号：%s" % cvs, "", "compatible_from_versions"))
			continue
		if pack_version_ok and _RoomSchema.compare_semver(cvs, pack_version) >= 0:
			diags.append(_RoomSchema.make_diag("error", "INVALID_COMPAT_VERSIONS", "compatible_from_versions 仅允许声明低于当前版本 %s 的旧版本：%s" % [pack_version, cvs], "", "compatible_from_versions"))
			continue
		if seen.has(cvs):
			diags.append(_RoomSchema.make_diag("error", "INVALID_COMPAT_VERSIONS", "compatible_from_versions 包含重复版本号：%s" % cvs, "", "compatible_from_versions"))
			continue
		seen[cvs] = true
		out.append(cvs)
	return out


static func _validate_intra_pack_portal_entries(
	extracted_rooms: Dictionary,
	room_scene_paths: Dictionary,
	diags: Array[Dictionary]
) -> void:
	var entry_sets: Dictionary = {}
	for rid in extracted_rooms:
		var rd := extracted_rooms[rid] as Dictionary
		var eset: Dictionary = {}
		for eraw in (rd.get("entries", []) as Array):
			if eraw is Dictionary and (eraw as Dictionary).has("id"):
				eset[String((eraw as Dictionary)["id"])] = true
		entry_sets[String(rid)] = eset

	var rids: Array[String] = []
	for rid in extracted_rooms:
		rids.append(String(rid))
	rids.sort()
	for src_rid in rids:
		var src_rd := extracted_rooms[src_rid] as Dictionary
		var src_scene := String(room_scene_paths.get(src_rid, ""))
		for praw in (src_rd.get("portals", []) as Array):
			var pd := praw as Dictionary
			var tmap := String(pd.get("target_map_id", ""))
			if not entry_sets.has(tmap):
				continue
			var tentry := String(pd.get("target_entry_id", "default"))
			if tentry.is_empty():
				continue
			var eset := entry_sets[tmap] as Dictionary
			if not eset.has(tentry):
				diags.append(_attach_diag_loc(_RoomSchema.make_diag(
					"error",
					"INVALID_PORTAL_TARGET_ENTRY",
					"房间 %s 的出口 '%s' 指向同包目标房间 %s 中不存在的出生点 '%s'。" % [src_rid, String(pd.get("name", "")), tmap, tentry],
					String(pd.get("name", "")),
					"portals.target_entry_id"
				), src_rid, src_scene, "", src_rid))


static func _has_errors(diags: Array[Dictionary]) -> bool:
	for d in diags:
		if String(d.get("severity", "error")) == "error":
			return true
	return false


static func _extract_optional_condition_meta(
	node: Node,
	meta_key: String,
	npath: String,
	field: String,
	diags: Array[Dictionary]
) -> Dictionary:
	if not node.has_meta(meta_key):
		return {"ok": true, "present": false, "value": {}}
	var raw: Variant = node.get_meta(meta_key)
	if raw == null:
		return {"ok": true, "present": false, "value": {}}
	if raw is ConditionResource:
		var c_diags: Array[Dictionary] = []
		var compiled := (raw as ConditionResource).compile_to_dict(c_diags, npath, String(node.name), field)
		for cd in c_diags:
			diags.append(_RoomSchema.make_diag(
				"error",
				String(cd.get("code", "INVALID_CONDITION_METADATA")),
				String(cd.get("message", "条件资源编译失败。")),
				npath,
				String(cd.get("field", field))
			))
		if not bool(compiled["ok"]):
			return {"ok": false, "present": true, "value": {}}
		return {"ok": true, "present": true, "value": compiled["value"] as Dictionary}
	if raw is Dictionary:
		var san := LocationRecord.sanitize_json_value(raw, 0)
		if not bool(san.get("ok", false)) or not (san["value"] is Dictionary):
			diags.append(_RoomSchema.make_diag("error", "INVALID_CONDITION_METADATA", "节点元数据 %s 必须为纯 JSON 条件字典或 ConditionResource。" % meta_key, npath, field))
			return {"ok": false, "present": true, "value": {}}
		var clean_cond := san["value"] as Dictionary
		if ConditionEvaluator.validate(clean_cond) != OK:
			diags.append(_RoomSchema.make_diag("error", "INVALID_CONDITION_METADATA", "节点元数据 %s 未通过 L1 ConditionEvaluator 校验。" % meta_key, npath, field))
			return {"ok": false, "present": true, "value": {}}
		return {"ok": true, "present": true, "value": clean_cond}
	diags.append(_RoomSchema.make_diag("error", "INVALID_CONDITION_METADATA", "节点元数据 %s 仅支持 ConditionResource 或纯 JSON 条件字典。" % meta_key, npath, field))
	return {"ok": false, "present": true, "value": {}}


static func _export_content_bundle(
	bundle: ContentBundleResource,
	pack_id: String,
	ov_set: Dictionary,
	dep_ids: Dictionary,
	capability_snapshot: PackCapabilityManifest,
	snap_defaults: Dictionary,
	file_map: Dictionary,
	total_bytes_in: int,
	diags: Array[Dictionary]
) -> int:
	var total_bytes := total_bytes_in
	var res_path_by_entry := _collect_bundle_entry_resource_paths(bundle)
	# 离线导出使用宽松引用模式，避免把游戏本体或依赖包中合法存在的条目误报为错误（启动期由 PackRoomRuntime 做权威引用核验）
	var compiled := bundle.compile(null, false)
	if not compiled.ok:
		for cd in compiled.diagnostics:
			var rpath := String(cd.get("resource_path", ""))
			var ceid := String(cd.get("entry_id", ""))
			diags.append(_attach_diag_loc(_RoomSchema.make_diag(
				"error",
				String(cd.get("code", "CONTENT_BUNDLE_COMPILE_ERROR")),
				String(cd.get("message", "内容束编译失败。")),
				rpath,
				String(cd.get("field", "content_bundle"))
			), "", "", rpath if not rpath.is_empty() else bundle.resource_path, ceid))
		return total_bytes

	if not (compiled.base_definitions.get("rooms", {}) as Dictionary).is_empty() or not compiled.room_scenes.is_empty():
		diags.append(_attach_diag_loc(_RoomSchema.make_diag(
			"error",
			"UNSUPPORTED_BUNDLE_MAPS",
			"玩家数据包禁止在 content_bundle.maps 中导出第一方原生地图场景，请将受限玩家房间填入 PackProjectResource.room_entries。",
			bundle.resource_path,
			"content_bundle.maps"
		), "", "", bundle.resource_path, ""))
		return total_bytes

	if not compiled.bgm_streams.is_empty():
		diags.append(_attach_diag_loc(_RoomSchema.make_diag(
			"warning",
			"UNBOUND_ENCOUNTER_BGM",
			"EncounterResource 直接引用了本地 AudioStream，玩家包导出不会内嵌原生音频；如需自定义战斗音乐请在 metadata 中声明 bgm_resource_id 并随 resourcepack 提供。",
			bundle.resource_path,
			"content_bundle.encounters"
		), "", "", bundle.resource_path, ""))

	for cat in ["items", "characters", "dialogues", "quests", "encounters"]:
		var table := compiled.base_definitions.get(cat, {}) as Dictionary
		if table.is_empty():
			continue
		var ids: Array[String] = []
		for k in table:
			ids.append(String(k))
		ids.sort()
		for eid in ids:
			var entry_dict := table[eid] as Dictionary
			var entry_res_path := String(res_path_by_entry.get("%s/%s" % [cat, eid], bundle.resource_path))
			var ns := eid.get_slice(":", 0)
			if ns != pack_id:
				var exact_target := "%s/%s" % [cat, eid]
				if not ov_set.has(exact_target):
					diags.append(_attach_diag_loc(_RoomSchema.make_diag(
						"error",
						"UNDECLARED_OVERRIDE",
						"%s 条目 %s 不属于本包命名空间 %s，须在 declared_overrides 中声明 %s。" % [cat, eid, pack_id, exact_target],
						"",
						"declared_overrides"
					), "", "", entry_res_path, eid))
				if capability_snapshot != null and not capability_snapshot.is_override_target_open(exact_target):
					diags.append(_attach_diag_loc(_RoomSchema.make_diag(
						"error",
						"OVERRIDE_NOT_ALLOWED",
						"目标 %s 未在游戏作者开放的覆写清单内。" % exact_target,
						"",
						"content_bundle." + cat
					), "", "", entry_res_path, eid))

			var before_count := diags.size()
			match cat:
				"dialogues":
					_validate_exported_dialogue(eid, entry_dict, pack_id, capability_snapshot, diags)
				"quests":
					_validate_exported_quest(eid, entry_dict, pack_id, dep_ids, capability_snapshot, diags)
				"encounters":
					_validate_exported_encounter(eid, entry_dict, pack_id, capability_snapshot, snap_defaults, diags)
			for idx in range(before_count, diags.size()):
				if diags[idx] is Dictionary:
					_attach_diag_loc(diags[idx] as Dictionary, "", "", entry_res_path, eid)

			var json_bytes := JSON.stringify(entry_dict).to_utf8_buffer()
			if json_bytes.size() > MAX_SINGLE_FILE_BYTES:
				diags.append(_attach_diag_loc(_RoomSchema.make_diag(
					"error",
					"PACK_FILE_TOO_LARGE",
					"%s 条目 %s 导出 JSON 体积 %d 字节超过单文件安全上限（4 MiB）。" % [cat, eid, json_bytes.size()],
					"",
					"content_bundle." + cat
				), "", "", entry_res_path, eid))
				continue
			total_bytes += json_bytes.size()
			var rel_path := _allocate_unique_export_path(file_map, "data/%s/" % cat, eid, ".json")
			file_map[rel_path] = json_bytes
	return total_bytes


static func _attach_diag_loc(
	diag: Dictionary,
	room_id: String,
	scene_path: String,
	resource_path: String,
	entry_id: String
) -> Dictionary:
	if not room_id.is_empty() and String(diag.get("room_id", "")).is_empty():
		diag["room_id"] = room_id
	if not scene_path.is_empty() and String(diag.get("scene_path", "")).is_empty():
		diag["scene_path"] = scene_path
	if not resource_path.is_empty() and String(diag.get("resource_path", "")).is_empty():
		diag["resource_path"] = resource_path
	if not entry_id.is_empty() and String(diag.get("entry_id", "")).is_empty():
		diag["entry_id"] = entry_id
	return diag


static func _collect_bundle_entry_resource_paths(bundle: ContentBundleResource) -> Dictionary:
	var out: Dictionary = {}
	var visited: Dictionary = {}
	_collect_bundle_paths_recursive(bundle, out, visited, 0)
	return out


static func _collect_bundle_paths_recursive(
	bundle: ContentBundleResource,
	out: Dictionary,
	visited: Dictionary,
	depth: int
) -> void:
	if bundle == null or depth > 16:
		return
	var bid := bundle.get_instance_id()
	if visited.has(bid):
		return
	visited[bid] = true
	var fallback := bundle.resource_path
	for sub in bundle.included_bundles:
		if sub is ContentBundleResource:
			_collect_bundle_paths_recursive(sub as ContentBundleResource, out, visited, depth + 1)
	var groups := [
		["items", bundle.items],
		["characters", bundle.characters],
		["dialogues", bundle.dialogues],
		["quests", bundle.quests],
		["encounters", bundle.encounters],
	]
	for g in groups:
		var cat := String(g[0])
		var arr := g[1] as Array
		for item in arr:
			if item == null or not (item is Resource):
				continue
			var res := item as Resource
			var eid := String(res.get("id")).strip_edges()
			if eid.is_empty():
				continue
			var rp := res.resource_path if not res.resource_path.is_empty() else fallback
			if not rp.is_empty():
				out["%s/%s" % [cat, eid]] = rp


static func _allocate_sibling_path(parent_dir: String, prefix: String, suffix: String) -> String:
	if parent_dir.is_empty():
		return ""
	var pid := OS.get_process_id()
	var tick := Time.get_ticks_usec()
	for seq in range(64):
		var candidate := parent_dir.path_join("%s%d_%d_%d%s" % [prefix, pid, tick, seq, suffix])
		if not FileAccess.file_exists(candidate) and not DirAccess.dir_exists_absolute(candidate) and not _is_path_symlink(candidate):
			return candidate
	return ""


static func _validate_exported_dialogue(
	dlg_id: String,
	dlg_dict: Dictionary,
	pack_id: String,
	snap: PackCapabilityManifest,
	diags: Array[Dictionary]
) -> void:
	var nodes_raw: Variant = dlg_dict.get("nodes", {})
	if not (nodes_raw is Dictionary):
		return
	for nid_raw in (nodes_raw as Dictionary):
		var nd_raw: Variant = (nodes_raw as Dictionary)[nid_raw]
		if not (nd_raw is Dictionary):
			continue
		var nd := nd_raw as Dictionary
		var acts_raw: Variant = nd.get("actions", [])
		if acts_raw is Array:
			for ai in range((acts_raw as Array).size()):
				_ContentRules.validate_action_call(
					(acts_raw as Array)[ai],
					pack_id,
					snap,
					null,
					diags,
					dlg_id,
					"nodes.%s.actions[%d]" % [String(nid_raw), ai],
					true
				)
		var ch_raw: Variant = nd.get("choices", [])
		if ch_raw is Array:
			for ci in range((ch_raw as Array).size()):
				var ch_item: Variant = (ch_raw as Array)[ci]
				if ch_item is Dictionary and (ch_item as Dictionary).get("actions", []) is Array:
					var c_acts := (ch_item as Dictionary)["actions"] as Array
					for ai in range(c_acts.size()):
						_ContentRules.validate_action_call(
							c_acts[ai],
							pack_id,
							snap,
							null,
							diags,
							dlg_id,
							"nodes.%s.choices[%d].actions[%d]" % [String(nid_raw), ci, ai],
							true
						)


static func _validate_exported_quest(
	quest_id: String,
	quest_dict: Dictionary,
	pack_id: String,
	dep_ids: Dictionary,
	snap: PackCapabilityManifest,
	diags: Array[Dictionary]
) -> void:
	var rules_raw: Variant = quest_dict.get("rules", [])
	if not (rules_raw is Array):
		return
	for ri in range((rules_raw as Array).size()):
		var rule_raw: Variant = (rules_raw as Array)[ri]
		if not (rule_raw is Dictionary):
			continue
		var rule := rule_raw as Dictionary
		_ContentRules.validate_listened_quest_event(
			String(rule.get("event", "")),
			pack_id,
			dep_ids,
			snap,
			null,
			diags,
			quest_id,
			"rules[%d].event" % ri,
			true
		)
		var acts_raw: Variant = rule.get("actions", [])
		if acts_raw is Array:
			for ai in range((acts_raw as Array).size()):
				_ContentRules.validate_action_call(
					(acts_raw as Array)[ai],
					pack_id,
					snap,
					null,
					diags,
					quest_id,
					"rules[%d].actions[%d]" % [ri, ai],
					true
				)


static func _validate_exported_encounter(
	enc_id: String,
	enc_dict: Dictionary,
	pack_id: String,
	snap: PackCapabilityManifest,
	snap_defaults: Dictionary,
	diags: Array[Dictionary]
) -> void:
	_ContentRules.validate_encounter_capabilities(
		enc_dict,
		"",
		snap,
		null,
		null,
		null,
		snap_defaults,
		pack_id,
		enc_id,
		"encounters." + enc_id,
		diags,
		true
	)
	_ContentRules.validate_encounter_rewards(enc_dict, pack_id, snap, diags, enc_id, "encounters." + enc_id)
	var rewards_raw: Variant = enc_dict.get("reward_actions", [])
	if rewards_raw is Array:
		for ai in range((rewards_raw as Array).size()):
			_ContentRules.validate_action_call(
				(rewards_raw as Array)[ai],
				pack_id,
				snap,
				null,
				diags,
				enc_id,
				"reward_actions[%d]" % ai,
				true
			)


static func _remove_tree(abs_dir: String) -> void:
	if _is_path_symlink(abs_dir):
		return
	if not DirAccess.dir_exists_absolute(abs_dir):
		return
	var d := DirAccess.open(abs_dir)
	if d == null:
		return
	d.include_navigational = false
	d.include_hidden = true
	if d.list_dir_begin() != OK:
		return
	var names: Array[String] = []
	while true:
		var item := d.get_next()
		if item.is_empty():
			break
		names.append(item)
	d.list_dir_end()
	for name in names:
		var full := abs_dir.path_join(name)
		# 先判符号链接再判目录，绝不跟随符号链接误删外部目录
		if d.is_link(name):
			DirAccess.remove_absolute(full)
		elif DirAccess.dir_exists_absolute(full):
			_remove_tree(full)
		else:
			DirAccess.remove_absolute(full)
	DirAccess.remove_absolute(abs_dir)
