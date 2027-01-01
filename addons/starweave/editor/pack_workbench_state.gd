# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
@tool
extends RefCounted
## 玩家内容包编辑器工作台状态管理（ADR-0017）：
## - 统一管理当前包工程、能力快照五态、房间条目读写、嵌套外部/内嵌资源收集与保存确认计划；
## - 严格兼容 Godot 4.8 编辑器中非 @tool 载入资源（PlaceHolderScriptInstance），全部经 .get() / .set() 读写属性；
## - 绝不将创作者快照视为运行期授权，绝不静默降级损坏/缺失快照为无快照模式。

## 原生撤销/重做执行后通知工作台；目标已离开工程时传 null。
signal workbench_history_applied(target: Resource)

enum SnapshotState {
	NONE = 0,
	VALID_COMPLETE = 1,
	VALID_PARTIAL = 2,
	VERSION_MISMATCH = 3,
	ERROR = 4,
}

const _RecoveryScript := preload("./pack_workbench_recovery.gd")

var project_path: String = ""
var project_resource: Resource = null

var snapshot_path: String = ""
var snapshot_manifest: PackCapabilityManifest = null
var snapshot_raw: Dictionary = {}
var snapshot_state: SnapshotState = SnapshotState.NONE
var snapshot_status_message: String = "未导入能力快照（允许编辑与检查，正式导出前将再次确认）。"
var snapshot_error_code: String = ""
var snapshot_engine_version: String = ""

## 显式追踪由工作台、UndoRedo 或检查器信号触发的脏外部资源路径（不含 :: 子资源）。
var _dirty_resource_paths: Dictionary = {}
## 保留工作台改过且尚未保存的文件实例。换下内容束、清空原生历史后仍须能保存或备份。
var _workbench_applied_paths: Dictionary = {}
var _committing_edit := false
var _last_history_was_commit := false
## 已连接 changed 信号的外部资源弱引用（resource_path -> WeakRef）。
var _watched_resources: Dictionary = {}
## 可选恢复目录覆写（仅用于自动化测试隔离，留空时默认使用当前工程的 user://pack_workbench_recovery）。
var recovery_dir_override: String = ""
## 只有已应用到内存的恢复条目路径，才在对应资源成功保存落盘后逐条清理副本；「稍后处理」时不列入，避免误删。
var _applied_recovery_paths: Dictionary = {}

## 编辑修订版本号：每次相关修改递增，用于判定异步检查/导出结果是否已过期。
var content_revision: int = 1
var last_result_revision: int = 0
var last_result_ok: bool = false
var last_result_kind: String = ""
var last_result_output_path: String = ""
var last_result_diagnostics: Array[Dictionary] = []
var results_stale: bool = false

## 标记是否处于面板拓扑防抖窗口内（仅在待刷新窗口内对 Resource.changed 复核实时图，稳态保持 O(1) 零全图扫描）。
var watch_refresh_deferred: bool = false
## 可选活动场景根节点提供者（供 _on_watched_resource_changed 在防抖窗口内复核实时房间外部资源图）。
var _edited_root_provider: Callable = Callable()

## 实验 F 轻量计数（供性能实测统计全图收集与监听刷新次数，零额外逻辑负担）。
var graph_collect_count: int = 0
var watch_refresh_count: int = 0


func set_edited_root_provider(cb: Callable) -> void:
	_edited_root_provider = cb


func _resolve_edited_root(explicit_root: Node = null) -> Node:
	if explicit_root != null and is_instance_valid(explicit_root):
		return explicit_root
	if _edited_root_provider.is_valid():
		var r: Variant = _edited_root_provider.call()
		if r is Node and is_instance_valid(r):
			return r as Node
	return null


func has_project() -> bool:
	return project_resource != null and not project_path.is_empty()


func clear_project() -> void:
	_disconnect_watched_resources()
	project_path = ""
	project_resource = null
	_applied_recovery_paths.clear()
	_dirty_resource_paths.clear()
	_workbench_applied_paths.clear()
	watch_refresh_deferred = false
	reset_results()
	_recompute_snapshot_state()


## 仅预检新建包工程的入参合法性与防覆写存在性（不写磁盘，供切换工程前无副作用校验）。
static func validate_new_project_inputs(target_path: String, pack_id: String, pack_kind: String = "datapack") -> Dictionary:
	var clean_path := target_path.strip_edges()
	var clean_id := pack_id.strip_edges()
	if clean_path.is_empty() or not clean_path.to_lower().ends_with(".tres"):
		return {"ok": false, "message": "工程路径必须以 .tres 结尾。"}
	if not is_valid_pack_id(clean_id):
		return {"ok": false, "message": "pack_id 非法（须以小写字母开头、2-48 位小写字母/数字/下划线/短横线，且不得使用 core/engine/builtin/base/system）。"}
	if pack_kind != "datapack" and pack_kind != "resourcepack":
		return {"ok": false, "message": "包类别必须为 datapack 或 resourcepack。"}
	var abs_target := ProjectSettings.globalize_path(clean_path) if clean_path.begins_with("res://") or clean_path.begins_with("user://") else clean_path
	if FileAccess.file_exists(abs_target) or DirAccess.dir_exists_absolute(abs_target):
		return {"ok": false, "message": "目标包工程文件已存在，为避免覆盖已取消创建：%s（请更换路径或使用「选择」打开已有工程）。" % clean_path}
	return {"ok": true, "clean_path": clean_path, "clean_id": clean_id, "abs_target": abs_target}


## 创建一份新的标准 PackProjectResource 并落盘至 target_path（res://... .tres）。
func create_new_project(target_path: String, pack_id: String, pack_kind: String = "datapack", display_name: String = "") -> Dictionary:
	var chk := validate_new_project_inputs(target_path, pack_id, pack_kind)
	if not bool(chk["ok"]):
		return chk
	var clean_path := String(chk["clean_path"])
	var clean_id := String(chk["clean_id"])
	var abs_target := String(chk["abs_target"])

	var proj := PackProjectResource.new()
	proj.set("pack_id", clean_id)
	proj.set("kind", pack_kind)
	proj.set("version", "1.0.0")
	proj.set("display_name", display_name.strip_edges() if not display_name.strip_edges().is_empty() else clean_id)
	proj.set("engine_compat_min", "0.1.0")
	proj.set("engine_compat_max", "")

	var abs_parent := abs_target.get_base_dir()
	if not abs_parent.is_empty() and not DirAccess.dir_exists_absolute(abs_parent):
		var mk_err := DirAccess.make_dir_recursive_absolute(abs_parent)
		if mk_err != OK:
			return {"ok": false, "message": "无法创建工程目录（错误码 %d）。" % mk_err}

	var save_err := _save_pack_file(proj, clean_path)
	if save_err != OK:
		return {"ok": false, "message": "保存新包工程失败（错误码 %d）：%s" % [save_err, clean_path]}

	return load_project(clean_path)


## 无副作用预检目标文件是否为可打开的有效 PackProjectResource（用于切换工程弹窗前拦截普通 .tres 误选）。
func validate_existing_project_file(res_path: String) -> Dictionary:
	var clean_path := res_path.strip_edges()
	if clean_path.is_empty():
		return {"ok": false, "message": "工程路径不能为空。"}
	var abs_p := ProjectSettings.globalize_path(clean_path) if clean_path.begins_with("res://") or clean_path.begins_with("user://") else clean_path
	if not FileAccess.file_exists(abs_p) or DirAccess.dir_exists_absolute(abs_p):
		return {"ok": false, "message": "找不到内容包工程文件：%s" % clean_path}
	if has_project() and _normalize_res_path(clean_path) == _normalize_res_path(project_path):
		return {"ok": true, "clean_path": clean_path}
	var loaded := ResourceLoader.load(clean_path)
	if loaded == null or not (loaded is PackProjectResource):
		return {"ok": false, "message": "所选文件不是有效的 PackProjectResource：%s" % clean_path}
	return {"ok": true, "clean_path": clean_path}


## 加载已有 PackProjectResource（使用默认缓存模式以便与编辑器 Inspector 共享同一内存实例）。
func load_project(res_path: String) -> Dictionary:
	var clean_path := res_path.strip_edges()
	if clean_path.is_empty():
		return {"ok": false, "message": "工程路径不能为空。"}
	var abs_p := ProjectSettings.globalize_path(clean_path) if clean_path.begins_with("res://") or clean_path.begins_with("user://") else clean_path
	if not FileAccess.file_exists(abs_p):
		return {"ok": false, "message": "找不到内容包工程文件：%s" % clean_path}

	var loaded := ResourceLoader.load(clean_path)
	if loaded == null or not (loaded is PackProjectResource):
		return {"ok": false, "message": "所选文件不是有效的 PackProjectResource：%s" % clean_path}

	_disconnect_watched_resources()
	project_path = clean_path
	project_resource = loaded
	_applied_recovery_paths.clear()
	_dirty_resource_paths.clear()
	_workbench_applied_paths.clear()
	watch_refresh_deferred = false
	reset_results()
	refresh_resource_watches()
	_recompute_snapshot_state()
	return {"ok": true, "message": "已载入包工程：%s" % clean_path}


## 读取包元信息快照（全部经 .get()，兼容 PlaceHolderScriptInstance）。
func get_project_summary() -> Dictionary:
	if not has_project():
		return {}
	return {
		"path": project_path,
		"pack_id": String(project_resource.get("pack_id")).strip_edges(),
		"kind": String(project_resource.get("kind")).strip_edges(),
		"version": String(project_resource.get("version")).strip_edges(),
		"display_name": String(project_resource.get("display_name")),
		"engine_compat_min": String(project_resource.get("engine_compat_min")).strip_edges(),
		"engine_compat_max": String(project_resource.get("engine_compat_max")).strip_edges(),
		"room_count": get_room_entries().size(),
	}


func get_pack_id() -> String:
	return String(project_resource.get("pack_id")).strip_edges() if has_project() else ""


func get_pack_kind() -> String:
	return String(project_resource.get("kind")).strip_edges() if has_project() else ""


func get_room_entries() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not has_project():
		return out
	var raw: Variant = project_resource.get("room_entries")
	if raw is Array:
		for item in (raw as Array):
			if item is Dictionary:
				out.append((item as Dictionary).duplicate(true))
	return out


func find_room_index_by_scene_path(scene_path: String) -> int:
	var target := _normalize_res_path(scene_path)
	if target.is_empty():
		return -1
	var entries := get_room_entries()
	for i in range(entries.size()):
		if _normalize_res_path(String(entries[i].get("scene_path", ""))) == target:
			return i
	return -1


func find_room_index_by_id(room_id: String) -> int:
	var target := room_id.strip_edges()
	if target.is_empty():
		return -1
	var entries := get_room_entries()
	for i in range(entries.size()):
		if String(entries[i].get("id", "")).strip_edges() == target:
			return i
	return -1


## 登记或更新房间条目（支持 3A 基础房间字段，自动保留该条目已有的高级字段如 tile_layer_atlases / bgm_resource_id）。
func register_room_entry(
	room_id: String,
	scene_path: String,
	display_name: String = "",
	exploration_mode_id: String = "",
	portal_anchor_id: String = "",
	portal_target_entry_id: String = "default",
	portal_label: String = ""
) -> Dictionary:
	if not has_project():
		return {"ok": false, "message": "请先新建或选择一个内容包工程。"}
	if get_pack_kind() != "datapack":
		return {"ok": false, "message": "当前工程类别为 resourcepack，仅 datapack 支持登记房间。"}
	var clean_id := room_id.strip_edges()
	var clean_scene := scene_path.strip_edges()
	if clean_id.is_empty():
		return {"ok": false, "message": "房间 ID 不能为空。"}
	if clean_scene.is_empty():
		return {"ok": false, "message": "房间场景路径不能为空。"}

	var existing_arr: Variant = project_resource.get("room_entries")
	var updated: Array[Dictionary] = []
	if existing_arr is Array:
		for item in (existing_arr as Array):
			if item is Dictionary:
				updated.append((item as Dictionary).duplicate(true))

	var entry := {
		"id": clean_id,
		"scene_path": clean_scene,
		"display_name": display_name.strip_edges() if not display_name.strip_edges().is_empty() else clean_id,
		"exploration_mode_id": exploration_mode_id.strip_edges(),
		"portal_anchor_id": portal_anchor_id.strip_edges(),
		"portal_target_entry_id": portal_target_entry_id.strip_edges() if not portal_target_entry_id.strip_edges().is_empty() else "default",
		"portal_label": portal_label.strip_edges(),
		"tile_layer_atlases": {},
	}
	updated.append(entry)
	project_resource.set("room_entries", updated)
	mark_resource_dirty(project_resource)
	return {"ok": true, "index": updated.size() - 1, "message": "已登记房间：%s" % clean_id}


func update_room_entry(index: int, fields: Dictionary) -> Dictionary:
	if not has_project():
		return {"ok": false, "message": "未载入包工程。"}
	var entries := get_room_entries()
	if index < 0 or index >= entries.size():
		return {"ok": false, "message": "房间条目索引越界：%d" % index}
	var entry: Dictionary = entries[index].duplicate(true)
	var old_scene := resolve_owning_external_path(String(entry.get("scene_path", "")))
	for key in ["id", "scene_path", "display_name", "exploration_mode_id", "portal_anchor_id", "portal_target_entry_id", "portal_label", "bgm_resource_id"]:
		if fields.has(key):
			var val := String(fields[key]).strip_edges()
			if key == "portal_target_entry_id" and val.is_empty():
				val = "default"
			entry[key] = val
	entries[index] = entry
	project_resource.set("room_entries", entries)
	mark_resource_dirty(project_resource)
	if resolve_owning_external_path(String(entry.get("scene_path", ""))) != old_scene:
		refresh_resource_watches()
	return {"ok": true, "entry": entry}


func remove_room_entry(index: int) -> Dictionary:
	if not has_project():
		return {"ok": false, "message": "未载入包工程。"}
	var entries := get_room_entries()
	if index < 0 or index >= entries.size():
		return {"ok": false, "message": "房间条目索引越界：%d" % index}
	entries.remove_at(index)
	project_resource.set("room_entries", entries)
	mark_resource_dirty(project_resource)
	refresh_resource_watches()
	return {"ok": true}


## 更新指定房间的 tile_layer_atlases（图层名 -> atlas_resource_id）字典。
func update_room_tile_atlases(index: int, tile_layer_atlases: Dictionary) -> Dictionary:
	if not has_project():
		return {"ok": false, "message": "未载入包工程。"}
	var entries := get_room_entries()
	if index < 0 or index >= entries.size():
		return {"ok": false, "message": "房间条目索引越界：%d" % index}
	var clean_map: Dictionary = {}
	for k in tile_layer_atlases:
		var ks := String(k).strip_edges()
		if ks.is_empty():
			continue
		var vs := String(tile_layer_atlases[k]).strip_edges()
		if not vs.is_empty():
			clean_map[ks] = vs
	var entry: Dictionary = entries[index].duplicate(true)
	entry["tile_layer_atlases"] = clean_map
	entries[index] = entry
	project_resource.set("room_entries", entries)
	mark_resource_dirty(project_resource)
	return {"ok": true, "tile_layer_atlases": clean_map}


## 扫描指定房间场景中的 TileMapLayer（优先使用当前活动场景且严格校验场景路径匹配，避免跨房错位），
## 如实反映 PackExporter 的导出优先级（图层元数据 atlas_resource_id 优先于房间 tile_layer_atlases），
## 不逐格遍历瓦片、不隐式改写元数据、不凭 collision_enabled 对最终碰撞作绝对保证。
func inspect_room_tile_layers(room_index: int, edited_scene_root: Node = null) -> Dictionary:
	var empty_out := {
		"ok": false,
		"source": "missing",
		"is_active_scene": false,
		"scene_path": "",
		"layers": [],
		"unmatched_mappings": [],
		"all_mappings": {},
		"has_duplicate_names": false,
		"message": "未选择有效房间。",
	}
	if not has_project():
		return empty_out
	var entries := get_room_entries()
	if room_index < 0 or room_index >= entries.size():
		return empty_out
	var entry := entries[room_index]
	var raw_scene := String(entry.get("scene_path", "")).strip_edges()
	var norm_scene := resolve_owning_external_path(raw_scene)
	var raw_atlases: Variant = entry.get("tile_layer_atlases", {})
	var room_atlases: Dictionary = (raw_atlases as Dictionary).duplicate(true) if raw_atlases is Dictionary else {}
	empty_out["scene_path"] = raw_scene
	empty_out["all_mappings"] = room_atlases

	var target_root: Node = null
	var owns_temp_root := false
	var source_tag := "missing"
	var is_active := false

	if edited_scene_root != null and is_instance_valid(edited_scene_root):
		var active_norm := resolve_owning_external_path(edited_scene_root.scene_file_path)
		if not norm_scene.is_empty() and active_norm == norm_scene:
			target_root = edited_scene_root
			source_tag = "live_scene"
			is_active = true

	if target_root == null and not raw_scene.is_empty():
		var abs_s := ProjectSettings.globalize_path(raw_scene) if raw_scene.begins_with("res://") or raw_scene.begins_with("user://") else raw_scene
		if FileAccess.file_exists(abs_s):
			var ps := ResourceLoader.load(raw_scene, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
			if ps is PackedScene:
				var inst := (ps as PackedScene).instantiate()
				if inst != null:
					target_root = inst
					owns_temp_root = true
					source_tag = "saved_disk"

	if target_root == null:
		var unmatched_only: Array[Dictionary] = []
		var m_keys := room_atlases.keys()
		m_keys.sort()
		for k in m_keys:
			unmatched_only.append({"layer_name": String(k), "atlas_resource_id": String(room_atlases[k])})
		empty_out["unmatched_mappings"] = unmatched_only
		empty_out["message"] = "找不到房间场景文件，仅显示已配置的房间映射。"
		return empty_out

	var raw_layers: Array[TileMapLayer] = []
	_collect_tile_map_layers_rec(target_root, raw_layers, 0)

	var name_counts: Dictionary = {}
	for tl in raw_layers:
		var ln := String(tl.name)
		name_counts[ln] = int(name_counts.get(ln, 0)) + 1

	var layers_info: Array[Dictionary] = []
	var active_layer_names: Dictionary = {}
	var has_dup := false
	for tl in raw_layers:
		var ln := String(tl.name)
		var dup := int(name_counts.get(ln, 0)) > 1
		if dup:
			has_dup = true
		if tl.enabled:
			active_layer_names[ln] = true
		var has_meta_atlas := tl.has_meta("atlas_resource_id")
		var meta_atlas := String(tl.get_meta("atlas_resource_id", "")) if has_meta_atlas else ""
		var mapped_atlas := String(room_atlases.get(ln, ""))
		var effective_atlas := ""
		var effective_source := "none"
		if has_meta_atlas:
			effective_atlas = meta_atlas
			effective_source = "meta_empty" if meta_atlas.strip_edges().is_empty() else "meta"
		elif not mapped_atlas.strip_edges().is_empty():
			effective_atlas = mapped_atlas
			effective_source = "room_map"

		var explicit_solid := bool(tl.get_meta("solid", false))
		var ts: TileSet = tl.tile_set
		var has_ts := ts != null
		var phys_cnt := ts.get_physics_layers_count() if ts != null else 0
		var phys_layer_mask := ts.get_physics_layer_collision_layer(0) if (ts != null and phys_cnt == 1) else 0
		var has_phys := tl.collision_enabled and phys_cnt == 1 and phys_layer_mask != 0
		var col_hint := ""
		if not tl.enabled:
			col_hint = "已禁用（导出跳过）"
		elif not tl.collision_enabled:
			col_hint = "配置冲突（关闭碰撞但设了 solid=true）" if explicit_solid else "视觉层（已关闭碰撞）"
		elif not has_ts:
			col_hint = "缺少 TileSet（请先在检查器配置）"
		elif phys_cnt > 1:
			col_hint = "TileSet 含多个物理层（完整检查将报错）"
		elif not has_phys:
			col_hint = "已标 solid=true（以完整检查为准）" if explicit_solid else "已开碰撞但 TileSet 无有效物理层（导出可能为视觉层）"
		else:
			col_hint = "已启用碰撞（是否实心取决于实际绘制瓦片，以完整检查为准）"

		layers_info.append({
			"name": ln,
			"node_path": String(target_root.get_path_to(tl)),
			"enabled": tl.enabled,
			"collision_enabled": tl.collision_enabled,
			"explicit_solid": explicit_solid,
			"has_tileset": has_ts,
			"has_physics_layer": has_phys,
			"collision_hint": col_hint,
			"has_meta_atlas": has_meta_atlas,
			"meta_atlas": meta_atlas,
			"room_mapped_atlas": mapped_atlas,
			"effective_atlas": effective_atlas,
			"effective_source": effective_source,
			"duplicate_name": dup,
		})

	var unmatched: Array[Dictionary] = []
	var all_keys := room_atlases.keys()
	all_keys.sort()
	for k in all_keys:
		var ks := String(k)
		if not active_layer_names.has(ks):
			unmatched.append({"layer_name": ks, "atlas_resource_id": String(room_atlases[k])})

	if owns_temp_root:
		target_root.free()

	return {
		"ok": true,
		"source": source_tag,
		"is_active_scene": is_active,
		"scene_path": raw_scene,
		"layers": layers_info,
		"unmatched_mappings": unmatched,
		"all_mappings": room_atlases,
		"has_duplicate_names": has_dup,
		"message": "",
	}


static func _collect_tile_map_layers_rec(node: Node, out: Array[TileMapLayer], depth: int) -> void:
	if node == null or not is_instance_valid(node) or depth > 32:
		return
	if node is TileMapLayer:
		out.append(node as TileMapLayer)
		return
	for ch in node.get_children():
		if ch is Node:
			_collect_tile_map_layers_rec(ch as Node, out, depth + 1)


# ------------------------------------------------------------------------------
# 资源包（resourcepack）静态素材映射与扩展名用途提示（3B）
# ------------------------------------------------------------------------------

func get_resource_files() -> Dictionary:
	if not has_project():
		return {}
	var raw: Variant = project_resource.get("resource_files")
	return (raw as Dictionary).duplicate(true) if raw is Dictionary else {}


func get_declared_overrides() -> PackedStringArray:
	if not has_project():
		return PackedStringArray()
	var raw: Variant = project_resource.get("declared_overrides")
	return (raw as PackedStringArray).duplicate() if raw is PackedStringArray else PackedStringArray()


func precheck_set_resource_file(resource_id: String, source_path: String) -> Dictionary:
	if not has_project():
		return {"ok": false, "message": "请先新建或选择一个内容包工程。"}
	if get_pack_kind() != "resourcepack":
		return {"ok": false, "message": "当前工程类别为 datapack，静态表现资源映射仅用于 resourcepack。"}
	var clean_id := resource_id.strip_edges()
	var clean_src := source_path.strip_edges()
	if not _is_valid_scoped_id(clean_id):
		return {"ok": false, "message": "资源 ID 格式非法，须满足 namespace:local_id（例如 my_rp:tiles/hall 或 base:bgm/village）。"}
	if clean_src.is_empty():
		return {"ok": false, "message": "资源源文件路径不能为空。"}
	var ext_info := classify_asset_extension(clean_src)
	if not bool(ext_info["allowed"]):
		return {"ok": false, "message": "不支持的文件扩展名 .%s（允许：%s）。" % [String(ext_info["ext"]), ", ".join(PackExporter.ALLOWED_RESOURCE_EXTS.keys())]}
	return {"ok": true, "clean_id": clean_id, "clean_src": clean_src, "ext_info": ext_info}


func set_resource_file(resource_id: String, source_path: String, sync_override: bool = false) -> Dictionary:
	var chk := precheck_set_resource_file(resource_id, source_path)
	if not bool(chk["ok"]):
		return chk
	var clean_id := String(chk["clean_id"])
	var clean_src := String(chk["clean_src"])
	var ext_info := chk["ext_info"] as Dictionary

	var files := get_resource_files()
	files[clean_id] = clean_src
	project_resource.set("resource_files", files)

	var override_added := false
	var ns := clean_id.get_slice(":", 0)
	if sync_override and ns != get_pack_id():
		var ovs := get_declared_overrides()
		if not ovs.has(clean_id):
			ovs.append(clean_id)
			project_resource.set("declared_overrides", ovs)
			override_added = true

	mark_resource_dirty(project_resource)
	return {
		"ok": true,
		"resource_id": clean_id,
		"source_path": clean_src,
		"override_added": override_added,
		"ext_info": ext_info,
		"message": "已保存资源映射：%s -> %s%s" % [clean_id, clean_src, "（已同步加入 declared_overrides）" if override_added else ""],
	}


func precheck_remove_resource_file(resource_id: String) -> Dictionary:
	if not has_project():
		return {"ok": false, "message": "未载入包工程。"}
	var clean_id := resource_id.strip_edges()
	var files := get_resource_files()
	if not files.has(clean_id):
		return {"ok": false, "message": "未找到资源映射：%s" % clean_id}
	return {"ok": true, "clean_id": clean_id}


func remove_resource_file(resource_id: String, remove_override_if_unused: bool = false) -> Dictionary:
	var chk := precheck_remove_resource_file(resource_id)
	if not bool(chk["ok"]):
		return chk
	var clean_id := String(chk["clean_id"])
	var files := get_resource_files()
	files.erase(clean_id)
	project_resource.set("resource_files", files)

	var override_removed := false
	if remove_override_if_unused:
		var ovs := get_declared_overrides()
		var next_ovs := PackedStringArray()
		for item in ovs:
			if String(item) == clean_id:
				override_removed = true
			else:
				next_ovs.append(String(item))
		if override_removed:
			project_resource.set("declared_overrides", next_ovs)

	mark_resource_dirty(project_resource)
	return {
		"ok": true,
		"override_removed": override_removed,
		"message": "已移除资源映射：%s%s" % [clean_id, "（并同步摘除对应覆写声明）" if override_removed else "（保留原 declared_overrides）"],
	}


## 按 PackExporter.ALLOWED_RESOURCE_EXTS 与默认表现加载器实际支持范围分类文件扩展名，
## 保留全部合法打包资产的同时，不将可打包格式误宣传为所有默认表现功能通用格式。
static func classify_asset_extension(file_path: String) -> Dictionary:
	var ext := file_path.strip_edges().get_extension().to_lower()
	var allowed := PackExporter.ALLOWED_RESOURCE_EXTS.has(ext)
	if not allowed:
		return {"ext": ext, "allowed": false, "category": "forbidden", "default_texture_ok": false, "default_audio_ok": false, "loader_hint": "不在允许的静态资产扩展名白名单内"}
	if ext in ["png", "webp", "jpg", "jpeg"]:
		return {"ext": ext, "allowed": true, "category": "texture", "default_texture_ok": true, "default_audio_ok": false, "loader_hint": "贴图/瓦片图集（默认贴图加载器支持）"}
	if ext == "svg":
		return {"ext": ext, "allowed": true, "category": "vector", "default_texture_ok": false, "default_audio_ok": false, "loader_hint": "可原样打包的矢量静态文件（注意：默认瓦片/贴图加载器仅支持 PNG/WebP/JPG）"}
	if ext in ["ogg", "wav", "mp3"]:
		return {"ext": ext, "allowed": true, "category": "audio", "default_texture_ok": false, "default_audio_ok": true, "loader_hint": "音频/BGM（默认音频加载器支持）"}
	if ext in ["ttf", "otf", "woff2"]:
		return {"ext": ext, "allowed": true, "category": "font", "default_texture_ok": false, "default_audio_ok": false, "loader_hint": "字体静态文件（原样打包供游戏消费）"}
	return {"ext": ext, "allowed": true, "category": "data", "default_texture_ok": false, "default_audio_ok": false, "loader_hint": "翻译/数据静态文件（原样保留原始字节，含数组或对象 JSON）"}


static func _is_valid_scoped_id(text: String) -> bool:
	return AuthoringCompileResult.is_valid_scoped_id(text)


func suggest_unique_room_id(base_local: String = "new_room") -> String:
	var pid := get_pack_id()
	if pid.is_empty():
		pid = "my_pack"
	var clean_local := base_local.strip_edges().to_lower()
	if clean_local.is_empty():
		clean_local = "room"
	var candidate := "%s:%s" % [pid, clean_local]
	if find_room_index_by_id(candidate) < 0:
		return candidate
	var seq := 2
	while find_room_index_by_id("%s:%s_%d" % [pid, clean_local, seq]) >= 0:
		seq += 1
	return "%s:%s_%d" % [pid, clean_local, seq]


# ------------------------------------------------------------------------------
# 能力快照管理（严格区分五态：无快照 / 完整 / 旧版部分 / 引擎版本差异 / 损坏或失效报错）
# ------------------------------------------------------------------------------

func clear_snapshot() -> void:
	snapshot_path = ""
	snapshot_manifest = null
	snapshot_raw = {}
	snapshot_error_code = ""
	snapshot_engine_version = ""
	_recompute_snapshot_state()


func load_snapshot(file_path: String) -> Dictionary:
	var clean_path := file_path.strip_edges()
	if clean_path.is_empty():
		clear_snapshot()
		return {"ok": true, "state": snapshot_state, "message": snapshot_status_message}

	snapshot_path = clean_path
	snapshot_manifest = null
	snapshot_raw = {}
	snapshot_engine_version = ""
	snapshot_error_code = ""

	var abs_path := ProjectSettings.globalize_path(clean_path) if clean_path.begins_with("res://") or clean_path.begins_with("user://") else clean_path
	if not FileAccess.file_exists(abs_path):
		snapshot_state = SnapshotState.ERROR
		snapshot_error_code = "SNAPSHOT_NOT_FOUND"
		snapshot_status_message = "能力快照文件不存在：%s（已拒绝静默降级；请修正路径或主动清除快照）。" % clean_path
		return {"ok": false, "state": snapshot_state, "code": snapshot_error_code, "message": snapshot_status_message}

	var raw_text := FileAccess.get_file_as_string(abs_path)
	var parser := JSON.new()
	if parser.parse(raw_text) != OK or not (parser.data is Dictionary):
		snapshot_state = SnapshotState.ERROR
		snapshot_error_code = "INVALID_SNAPSHOT_JSON"
		snapshot_status_message = "能力快照 JSON 格式损坏：%s（已拒绝静默降级；请重新导入或主动清除快照）。" % clean_path
		return {"ok": false, "state": snapshot_state, "code": snapshot_error_code, "message": snapshot_status_message}

	var dict := parser.data as Dictionary
	var manifest := PackCapabilityManifest.from_creator_snapshot(dict)
	if manifest == null:
		snapshot_state = SnapshotState.ERROR
		snapshot_error_code = "UNSUPPORTED_SNAPSHOT_SCHEMA"
		snapshot_status_message = "能力快照结构非法或版本不受支持：%s（已拒绝静默降级；请向目标游戏作者获取合法快照或主动清除）。" % clean_path
		return {"ok": false, "state": snapshot_state, "code": snapshot_error_code, "message": snapshot_status_message}

	snapshot_manifest = manifest
	snapshot_raw = dict.duplicate(true)
	snapshot_engine_version = String(dict.get("engine_version", "")).strip_edges()
	_recompute_snapshot_state()
	return {"ok": true, "state": snapshot_state, "message": snapshot_status_message}


func has_usable_snapshot() -> bool:
	return snapshot_manifest != null and snapshot_state != SnapshotState.ERROR and snapshot_state != SnapshotState.NONE


func is_snapshot_blocking_export() -> bool:
	return snapshot_state == SnapshotState.ERROR


func needs_no_snapshot_export_confirmation() -> bool:
	return snapshot_state == SnapshotState.NONE


func get_open_exploration_modes() -> PackedStringArray:
	if not has_usable_snapshot():
		return PackedStringArray([""])
	var raw: Variant = snapshot_raw.get("allowed_exploration_modes", [""])
	var out: Array[String] = []
	if raw is Array:
		for item in (raw as Array):
			out.append(String(item))
	return PackedStringArray(out)


## 返回开放门锚点字典（anchor_id -> { host_map_id, return_entry_id, label, position, size }）。
func get_open_portal_anchors() -> Dictionary:
	if not has_usable_snapshot():
		return {}
	var raw: Variant = snapshot_raw.get("open_portal_anchors", {})
	return (raw as Dictionary).duplicate(true) if raw is Dictionary else {}


## 返回快照中游戏作者开放覆写的第一方表现资源槽位 ID。
func get_open_resource_targets() -> PackedStringArray:
	if not has_usable_snapshot():
		return PackedStringArray()
	var raw: Variant = snapshot_raw.get("open_resource_targets", [])
	var out: Array[String] = []
	if raw is Array:
		for item in (raw as Array):
			var s := String(item).strip_edges()
			if not s.is_empty():
				out.append(s)
	out.sort()
	return PackedStringArray(out)


func get_open_battle_modes() -> PackedStringArray:
	if not has_usable_snapshot():
		return PackedStringArray([""])
	var raw: Variant = snapshot_raw.get("allowed_battle_modes", [""])
	var out: Array[String] = []
	if raw is Array:
		for item in (raw as Array):
			out.append(String(item))
	return PackedStringArray(out)


func get_open_writable_items() -> PackedStringArray:
	if not has_usable_snapshot():
		return PackedStringArray()
	var raw: Variant = snapshot_raw.get("open_writable_items", [])
	var out: Array[String] = []
	if raw is Array:
		for item in (raw as Array):
			var s := String(item).strip_edges()
			if not s.is_empty():
				out.append(s)
	out.sort()
	return PackedStringArray(out)


## 返回能力快照全部开放类别的只读概览（供「内容与能力」速查页签展示）。
func get_snapshot_overview() -> Dictionary:
	if not has_usable_snapshot():
		return {
			"has_snapshot": false,
			"state": snapshot_state,
			"status_message": snapshot_status_message,
		}
	var actions_out: Array[Dictionary] = []
	var allowed_acts: Array = snapshot_raw.get("allowed_action_names", []) as Array
	var act_names: Array[String] = []
	for a in allowed_acts:
		var s := String(a).strip_edges()
		if not s.is_empty():
			act_names.append(s)
	act_names.sort()
	for an in act_names:
		var info := get_action_param_assist_info(an)
		actions_out.append({
			"name": an,
			"is_builtin": an in ["set_flag", "clear_flag", "add_item", "remove_item", "set_room_value"],
			"status": String(info.get("status", "")),
			"is_zero_arg": bool(info.get("is_zero_arg", false)),
			"schema": (info.get("schema", {}) as Dictionary).duplicate(true),
		})
	return {
		"has_snapshot": true,
		"state": snapshot_state,
		"engine_version": snapshot_engine_version,
		"action_schemas_complete": snapshot_manifest.is_snapshot_action_schemas_complete(),
		"allowed_exploration_modes": _sorted_str_array(snapshot_raw.get("allowed_exploration_modes", [])),
		"allowed_battle_modes": _sorted_str_array(snapshot_raw.get("allowed_battle_modes", [])),
		"allowed_damage_formulas": _sorted_str_array(snapshot_raw.get("allowed_damage_formulas", [])),
		"allowed_settlement_policies": _sorted_str_array(snapshot_raw.get("allowed_settlement_policies", [])),
		"allowed_actions": actions_out,
		"open_portal_anchors": get_open_portal_anchors(),
		"open_writable_items": _sorted_str_array(snapshot_raw.get("open_writable_items", [])),
		"open_writable_flags": _sorted_str_array(snapshot_raw.get("open_writable_flags", [])),
		"open_writable_room_keys": _sorted_str_array(snapshot_raw.get("open_writable_room_keys", [])),
		"open_quest_events": _sorted_str_array(snapshot_raw.get("open_quest_events", [])),
		"open_override_targets": _sorted_str_array(snapshot_raw.get("open_override_targets", [])),
		"open_resource_targets": _sorted_str_array(snapshot_raw.get("open_resource_targets", [])),
		"max_player_encounter_exp": int(snapshot_raw.get("max_player_encounter_exp", 10000)),
		"max_player_encounter_gold": int(snapshot_raw.get("max_player_encounter_gold", 10000)),
		"runtime_defaults": snapshot_manifest.get_snapshot_runtime_defaults(),
	}


## 按单个动作的真实 Schema 可用性决定参数辅助能力（ADR-0017 批 3B 纠偏二）：
## - 绝不因 action_schemas_complete == false 就一刀切禁用全部动作辅助；
## - 准确区分：快照错误 / 无快照 / 空动作名 / 未开放 / 已开放且有 Schema（含有效无参动作）/ 已开放但缺 Schema；
## - 准确分离标量辅助字段（bool/int/float/string）与复杂字段（dict/array/any_json）。
func get_action_param_assist_info(action_name: String) -> Dictionary:
	var clean := action_name.strip_edges()
	if snapshot_state == SnapshotState.ERROR:
		return {
			"status": "snapshot_error",
			"action_name": clean,
			"allowed": false,
			"has_schema": false,
			"is_zero_arg": false,
			"schema_complete": false,
			"schema": {},
			"supported_fields": [],
			"complex_fields": [],
			"message": "当前能力快照处于错误状态（%s），请修复或主动清除快照后再辅助配置。" % snapshot_error_code,
		}
	if not has_usable_snapshot():
		return {
			"status": "no_snapshot",
			"action_name": clean,
			"allowed": false,
			"has_schema": false,
			"is_zero_arg": false,
			"schema_complete": false,
			"schema": {},
			"supported_fields": [],
			"complex_fields": [],
			"message": "当前未导入能力快照，无法离线生成参数表单；您仍可在原生检查器手工填写 custom_action_name 与 custom_params，最终由目标游戏启动时核验。",
		}
	if clean.is_empty():
		return {
			"status": "empty_name",
			"action_name": "",
			"allowed": false,
			"has_schema": false,
			"is_zero_arg": false,
			"schema_complete": snapshot_manifest.is_snapshot_action_schemas_complete(),
			"schema": {},
			"supported_fields": [],
			"complex_fields": [],
			"message": "请先在下拉列表选择一个开放自定义动作，或手动输入动作名。",
		}
	if not snapshot_manifest.is_action_allowed(clean):
		return {
			"status": "unauthorized",
			"action_name": clean,
			"allowed": false,
			"has_schema": false,
			"is_zero_arg": false,
			"schema_complete": snapshot_manifest.is_snapshot_action_schemas_complete(),
			"schema": {},
			"supported_fields": [],
			"complex_fields": [],
			"message": "动作 '%s' 未在当前能力快照的 allowed_action_names 中开放；导出或目标游戏启动时将被拒绝。" % clean,
		}

	var complete := snapshot_manifest.is_snapshot_action_schemas_complete()
	if not snapshot_manifest.has_snapshot_action_schema(clean):
		var miss_msg := (
			"动作 '%s' 在当前快照中已开放，但快照未提供该动作的参数定义（旧版或无 Schema 快照）；请直接在原生检查器 custom_params 字典中手工填写参数。" % clean
		)
		return {
			"status": "schema_missing",
			"action_name": clean,
			"allowed": true,
			"has_schema": false,
			"is_zero_arg": false,
			"schema_complete": complete,
			"schema": {},
			"supported_fields": [],
			"complex_fields": [],
			"message": miss_msg,
		}

	var schema := snapshot_manifest.get_snapshot_action_schema(clean)
	var supported: Array[String] = []
	var complex_f: Array[String] = []
	var pkeys := schema.keys()
	pkeys.sort()
	for pk in pkeys:
		var pname := String(pk)
		var spec := schema[pk] as Dictionary
		var t := String(spec.get("type", ""))
		if t in ["bool", "int", "float", "string"]:
			supported.append(pname)
		else:
			complex_f.append(pname)

	var is_zero := schema.is_empty()
	var partial_note := "" if complete else "（来源：旧版部分快照，本动作已含参数定义）"
	var ready_msg := ""
	if is_zero:
		ready_msg = "动作 '%s' 为已开放的有效无参数动作%s；无需填写参数（提交时可清空旧参数）。" % [clean, partial_note]
	elif complex_f.is_empty():
		ready_msg = "动作 '%s' 参数定义就绪%s，共 %d 个标量参数。" % [clean, partial_note, supported.size()]
	else:
		ready_msg = "动作 '%s' 参数定义就绪%s：%d 个标量参数可在此表单编辑，%d 个复杂参数（%s）请继续在原生检查器 custom_params 中编辑（应用时会原样保留）。" % [
			clean,
			partial_note,
			supported.size(),
			complex_f.size(),
			", ".join(complex_f),
		]
	return {
		"status": "schema_ready",
		"action_name": clean,
		"allowed": true,
		"has_schema": true,
		"is_zero_arg": is_zero,
		"schema_complete": complete,
		"schema": schema,
		"supported_fields": supported,
		"complex_fields": complex_f,
		"message": ready_msg,
	}


static func _sorted_str_array(raw: Variant) -> Array[String]:
	var out: Array[String] = []
	if raw is Array:
		for item in (raw as Array):
			out.append(String(item))
	out.sort()
	return out


## 严格按门锚点契约解析“返回原地图”的目标信息（host_map_id + return_entry_id），绝不将 anchor_id 当作 target_map_id。
func resolve_anchor_return_target(anchor_id: String) -> Dictionary:
	var clean_aid := anchor_id.strip_edges()
	if clean_aid.is_empty():
		return {"ok": false, "message": "当前房间尚未选择开放门锚点。"}
	var anchors := get_open_portal_anchors()
	if not anchors.has(clean_aid):
		return {"ok": false, "message": "当前快照中未找到门锚点 '%s'；若尚未导入快照，请手动填写返回出口的 target_map_id 与 target_entry_id。" % clean_aid}
	var spec := anchors[clean_aid] as Dictionary
	var host_map := String(spec.get("host_map_id", "")).strip_edges()
	var ret_entry := String(spec.get("return_entry_id", "default")).strip_edges()
	if ret_entry.is_empty():
		ret_entry = "default"
	if host_map.is_empty():
		return {"ok": false, "message": "门锚点 '%s' 缺少宿主地图 host_map_id。" % clean_aid}
	return {
		"ok": true,
		"anchor_id": clean_aid,
		"host_map_id": host_map,
		"return_entry_id": ret_entry,
		"label": String(spec.get("label", "")),
	}


func refresh_snapshot_state() -> void:
	_recompute_snapshot_state()


func _recompute_snapshot_state() -> void:
	if snapshot_path.is_empty():
		snapshot_state = SnapshotState.NONE
		snapshot_status_message = "未导入能力快照（允许编辑与检查，正式导出前将弹窗二次确认；最终由目标游戏启动时核验）。"
		return
	if snapshot_manifest == null:
		snapshot_state = SnapshotState.ERROR
		return

	var is_complete := bool(snapshot_raw.get("action_schemas_complete", false))
	var mismatch_hint := _check_engine_version_hint()
	if not mismatch_hint.is_empty():
		snapshot_state = SnapshotState.VERSION_MISMATCH
		var partial_note := "；另该快照仅含部分动作参数定义（旧版快照）" if not is_complete else ""
		snapshot_status_message = "快照已载入（%s），注意：%s%s。最终以目标游戏运行时清单为准。" % [snapshot_engine_version, mismatch_hint, partial_note]
		return

	if not is_complete:
		snapshot_state = SnapshotState.VALID_PARTIAL
		snapshot_status_message = "已载入旧版/部分快照（引擎 %s）：动作参数定义不完整（action_schemas_complete=false），已提供项仍可辅助检查，最终由目标游戏启动时权威核验。" % (snapshot_engine_version if not snapshot_engine_version.is_empty() else "未知")
		return

	snapshot_state = SnapshotState.VALID_COMPLETE
	snapshot_status_message = "已载入能力快照（引擎 %s，动作参数定义完整；不含游戏全部内容清单，跨包/第一方引用最终由运行时核验）。" % (snapshot_engine_version if not snapshot_engine_version.is_empty() else "未知")


func _check_engine_version_hint() -> String:
	if snapshot_engine_version.is_empty() or not has_project():
		return ""
	var snap_v := _parse_semver(snapshot_engine_version)
	if snap_v.is_empty():
		return ""
	var min_s := String(project_resource.get("engine_compat_min")).strip_edges()
	var max_s := String(project_resource.get("engine_compat_max")).strip_edges()
	var min_v := _parse_semver(min_s)
	if not min_v.is_empty() and _cmp_semver(snap_v, min_v) < 0:
		return "快照记录的引擎版本（%s）低于本包声明的 engine_compat_min（%s）；引擎版本不等同于目标游戏内容版本，请确认兼容性" % [snapshot_engine_version, min_s]
	var max_v := _parse_semver(max_s)
	if not max_v.is_empty() and _cmp_semver(snap_v, max_v) > 0:
		return "快照记录的引擎版本（%s）高于本包声明的 engine_compat_max（%s）；引擎版本不等同于目标游戏内容版本，请确认兼容性" % [snapshot_engine_version, max_s]
	return ""


# ------------------------------------------------------------------------------
# 嵌套外部/内嵌资源收集、脏状态追踪、保存确认计划与结果过期感知（ADR-0017 纠偏一）
# ------------------------------------------------------------------------------

func bump_content_revision() -> void:
	content_revision += 1
	if not last_result_kind.is_empty() and last_result_revision < content_revision:
		results_stale = true


func reset_results() -> void:
	last_result_revision = 0
	last_result_ok = false
	last_result_kind = ""
	last_result_output_path = ""
	last_result_diagnostics = []
	results_stale = false


func record_job_result(kind: String, ok: bool, output_path: String, diagnostics: Array[Dictionary], started_revision: int) -> void:
	last_result_kind = kind
	last_result_ok = ok
	last_result_output_path = output_path
	last_result_diagnostics = diagnostics.duplicate(true)
	last_result_revision = started_revision
	results_stale = (started_revision < content_revision)


func has_unsaved_project_changes() -> bool:
	return has_project() and not _dirty_resource_paths.is_empty()


func has_dirty_project_file() -> bool:
	if not has_project():
		return false
	var root_norm := resolve_owning_external_path(project_path)
	return not root_norm.is_empty() and _dirty_resource_paths.has(root_norm)


func get_non_project_dirty_resource_paths(edited_scene_root: Node = null, exclude_paths: Dictionary = {}) -> Array[String]:
	var out: Array[String] = []
	if not has_project() or _dirty_resource_paths.is_empty():
		return out
	var root_norm := resolve_owning_external_path(project_path)
	for p in get_dirty_resource_paths(edited_scene_root):
		if p == root_norm or exclude_paths.has(p):
			continue
		if ResourceLoader.has_cached(p):
			var cached := ResourceLoader.load(p)
			if cached is Resource and _RecoveryScript.does_resource_match_disk(cached as Resource, p):
				_dirty_resource_paths.erase(p)
				continue
		out.append(p)
	return out


func does_project_match_disk() -> bool:
	if not has_project():
		return true
	return _RecoveryScript.does_resource_match_disk(project_resource, project_path)


## 仅同步保存当前包工程文件本身（pack.tres），绝不擅自覆写其他无关工程、场景或可能共享的外部子资源。
func save_project_resource_only() -> Dictionary:
	if not has_dirty_project_file():
		return {"ok": true, "failed_path": "", "error": OK, "saved_paths": [], "message": ""}
	var root_norm := resolve_owning_external_path(project_path)
	return save_external_resources([root_norm], {root_norm: project_resource})


## 统一委托 pack_workbench_recovery.gd 执行原子写盘与全字段回读核验。
static func _save_pack_file(project: Resource, path: String) -> Error:
	return _RecoveryScript.save_resource_atomic(project, path)


static func _pack_storage_properties_match(expected: Resource, actual: Resource) -> bool:
	return _RecoveryScript.storage_properties_match(expected, actual)


## 当禁用插件同步保存当前包工程失败时，写入面向该工程的单文件恢复副本（保留 3A 既定契约）。
func write_disable_recovery_backup() -> Dictionary:
	if not has_project():
		return {"ok": false, "backup_path": "", "message": "未载入内容包工程。"}
	return _RecoveryScript.write_project_backup(project_resource, project_path, recovery_dir_override)


## 查询当前工程待处理的恢复副本（含单文件 pack.tres 副本及可选外部资源恢复目录 <key>_ext/）。
func get_pending_recovery_info(target_project_path: String = "") -> Dictionary:
	var p := target_project_path.strip_edges() if not target_project_path.strip_edges().is_empty() else project_path
	return _RecoveryScript.get_pending_recovery_info(p, recovery_dir_override)


## 解析任意资源（含外链 .tres、pack.tres 与内嵌 "::" 子资源）对应的宿主外部磁盘路径。
func resolve_resource_owning_external_path(res: Resource, edited_scene_root: Node = null) -> String:
	if res == null:
		return ""
	var rp := res.resource_path.strip_edges()
	if not rp.is_empty() and not rp.contains("::"):
		return resolve_owning_external_path(rp)
	if not has_project():
		return ""
	if res == project_resource:
		return resolve_owning_external_path(project_path)
	var graph := collect_project_resource_graph(_resolve_edited_root(edited_scene_root))
	return String((graph["sub_to_owner"] as Dictionary).get(res.get_instance_id(), ""))


## 判断单个外部 .tres 路径在当前工程下是否存在尚未处理的恢复副本。
func has_pending_recovery_for_path(target_path: String) -> bool:
	return not get_pending_recovery_entry_for_path(target_path).is_empty()


func get_pending_recovery_entry_for_path(target_path: String) -> Dictionary:
	if not has_project():
		return {}
	return _RecoveryScript.get_pending_recovery_entry(project_path, recovery_dir_override, target_path)


## 原位从待恢复副本恢复全部外部资源（子依赖在先）及包工程属性，并尝试原子落盘：
## - 保留所有目标与外链资源的原始对象身份、UID 与共享引用，绝不克隆、扁平化或重绑；
## - 某条落盘成功即单独清理该条副本；部分或全部落盘失败时保留内存修改与剩余副本以供修复权限后重试。
func apply_pending_recovery() -> Dictionary:
	return _apply_pending_recovery_impl("")


## 仅恢复并保存指定单个冲突文件的待处理恢复副本（不影响当前工程内其他文件的待处理副本）。
func apply_pending_recovery_for_path(target_path: String) -> Dictionary:
	var norm := resolve_owning_external_path(target_path)
	if norm.is_empty():
		return {"ok": false, "saved": false, "message": "无效的恢复目标路径。"}
	return _apply_pending_recovery_impl(norm)


func _apply_pending_recovery_impl(only_norm_path: String) -> Dictionary:
	if not has_project():
		return {"ok": false, "saved": false, "message": "未载入内容包工程。"}
	var info := get_pending_recovery_info(project_path)
	if info.is_empty():
		return {"ok": false, "saved": false, "message": "当前工程没有待处理的恢复副本。"}

	var root_norm := resolve_owning_external_path(project_path)
	var restored_order: Array[String] = []
	var restored_map: Dictionary = {}
	var read_errors: Array[String] = []

	# 1. 先按依赖顺序原位恢复外部资源（例如 quest.tres 先于 content_bundle.tres）
	var ext_entries: Array = info.get("ext_entries", []) as Array
	for entry_raw in ext_entries:
		var entry := entry_raw as Dictionary
		var orig_p := resolve_owning_external_path(String(entry.get("original_path", "")))
		var bak_p := String(entry.get("backup_path", "")).strip_edges()
		if orig_p.is_empty() or bak_p.is_empty():
			continue
		if not only_norm_path.is_empty() and orig_p != only_norm_path:
			continue
		var bak_res := ResourceLoader.load(bak_p, "", ResourceLoader.CACHE_MODE_IGNORE)
		if bak_res == null or not (bak_res is Resource):
			read_errors.append("外部恢复副本损坏或无法读取：%s" % bak_p)
			continue
		var abs_orig := _RecoveryScript.to_abs_path(orig_p)
		var live_res: Resource = null
		if orig_p == root_norm:
			if bak_res is PackProjectResource:
				live_res = project_resource
			else:
				read_errors.append("工程附加恢复副本类型无效：%s" % bak_p)
				continue
		elif FileAccess.file_exists(abs_orig):
			var loaded_live := ResourceLoader.load(orig_p)
			if loaded_live is Resource and loaded_live.get_class() == bak_res.get_class() and loaded_live.get_script() == bak_res.get_script():
				live_res = loaded_live as Resource
		if live_res != null:
			_RecoveryScript.copy_storage_properties_in_place(bak_res, live_res, bak_p)
		else:
			_RecoveryScript.detach_embedded_backup_paths(bak_res, bak_p, {}, 0)
			bak_res.take_over_path(orig_p)
			live_res = bak_res
		_applied_recovery_paths[orig_p] = true
		restored_order.append(orig_p)
		restored_map[orig_p] = live_res
		if orig_p == root_norm:
			mark_resource_dirty(project_resource)
		else:
			mark_workbench_applied_resource(live_res)

	# 2. 再原位恢复包工程本身（若存在单文件 pack.tres 恢复副本）
	if bool(info.get("has_project_backup", false)) and (only_norm_path.is_empty() or only_norm_path == root_norm):
		var backup_tres := String(info.get("backup_tres_path", ""))
		var backup_res := ResourceLoader.load(backup_tres, "", ResourceLoader.CACHE_MODE_IGNORE)
		if backup_res == null or not (backup_res is PackProjectResource):
			read_errors.append("工程恢复副本损坏或无法读取：%s" % backup_tres)
		else:
			_RecoveryScript.copy_storage_properties_in_place(backup_res, project_resource, backup_tres)
			_applied_recovery_paths[root_norm] = true
			restored_order.append(root_norm)
			restored_map[root_norm] = project_resource
			mark_resource_dirty(project_resource)

	if restored_order.is_empty():
		return {
			"ok": false,
			"saved": false,
			"message": "; ".join(read_errors) if not read_errors.is_empty() else "没有可恢复的有效副本。",
		}

	refresh_resource_watches()
	_recompute_snapshot_state()

	# 3. 逐条尝试原子落盘：每成功一条自动清理该条副本，失败项保留在内存与恢复目录供重试
	var saved_paths: Array[String] = []
	var failed_paths: Array[String] = []
	var fail_msgs: Array[String] = []
	for p in restored_order:
		var one := save_external_resources([p], {p: restored_map[p]})
		if bool(one.get("ok", false)):
			saved_paths.append(p)
		else:
			failed_paths.append(p)
			fail_msgs.append(String(one.get("message", "写入失败：%s" % p)))

	var all_ok := failed_paths.is_empty() and read_errors.is_empty()
	if all_ok:
		return {
			"ok": true,
			"saved": true,
			"restored_paths": restored_order,
			"saved_paths": saved_paths,
			"failed_paths": failed_paths,
			"message": "已从禁用前恢复副本还原 %d 项未保存修改并成功保存到磁盘。" % saved_paths.size(),
		}
	var err_summary := "; ".join(fail_msgs + read_errors)
	return {
		"ok": true,
		"saved": false,
		"restored_paths": restored_order,
		"saved_paths": saved_paths,
		"failed_paths": failed_paths,
		"save_error": err_summary,
		"message": "已将恢复副本中的修改还原到工作台内存（已落盘 %d 项，剩余 %d 项写入失败：%s）；请修正目录权限后保存，未落盘项的恢复副本已保留。" % [
			saved_paths.size(),
			failed_paths.size(),
			err_summary,
		],
	}


## 仅放弃指定单个文件的待处理恢复副本（先回滚与之匹配的缓存至磁盘版本，再清理该文件副本，不影响其他文件）。
func discard_pending_recovery_for_path(target_path: String) -> Dictionary:
	if not has_project():
		return {"ok": false, "message": "未载入内容包工程。"}
	var norm := resolve_owning_external_path(target_path)
	if norm.is_empty():
		return {"ok": false, "message": "无效的恢复目标路径。"}
	var failed := restore_backed_up_cache(norm)
	if not failed.is_empty():
		return {
			"ok": false,
			"failed_paths": failed,
			"message": "无法载入磁盘版本，已保留恢复副本，请修复后重试：%s" % ", ".join(failed),
		}
	_applied_recovery_paths.erase(norm)
	_RecoveryScript.discard_recovery_entry(project_path, recovery_dir_override, norm)
	return {"ok": true, "discarded_path": norm}


## 只撤回与已落盘副本仍完全一致的缓存修改，保留后续编辑和其他文件的内存状态。
## 不替换共享对象，也不依靠缓存是否存活来决定是否保留副本。
func restore_backed_up_cache(only_norm_path: String = "") -> Array[String]:
	var failed: Array[String] = []
	var info := get_pending_recovery_info()
	if info.is_empty():
		return failed
	var entries: Array = []
	for e_raw in (info.get("ext_entries", []) as Array):
		var e := e_raw as Dictionary
		var op := resolve_owning_external_path(String(e.get("original_path", "")))
		if not only_norm_path.is_empty() and op != only_norm_path:
			continue
		var bak_paths: Array[String] = [String(e.get("backup_path", ""))]
		for ap in (e.get("additional_backup_paths", []) as Array):
			bak_paths.append(String(ap))
		entries.append({"original_path": op, "backup_paths": bak_paths})
	if info.get("has_project_backup", false):
		var root_norm := resolve_owning_external_path(project_path)
		if only_norm_path.is_empty() or root_norm == only_norm_path:
			var p_baks: Array[String] = [String(info["backup_tres_path"])]
			for ap in (info.get("project_additional_backup_paths", []) as Array):
				p_baks.append(String(ap))
			entries.append({"original_path": root_norm, "backup_paths": p_baks})
	for entry in entries:
		var path := String(entry["original_path"])
		if not ResourceLoader.has_cached(path):
			continue
		var live := ResourceLoader.load(path)
		var matches_any := false
		for bp in (entry["backup_paths"] as Array):
			if not String(bp).is_empty() and _RecoveryScript.does_resource_match_disk(live, String(bp)):
				matches_any = true
				break
		if not matches_any:
			continue
		var disk := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
		if disk == null or disk.get_script() != live.get_script() or disk.get_class() != live.get_class():
			failed.append(path)
			continue
		if not _RecoveryScript.storage_properties_match(live, disk):
			_RecoveryScript.copy_storage_properties_in_place(disk, live, path)
		_dirty_resource_paths.erase(path)
		_workbench_applied_paths.erase(path)
	return failed


func clear_pending_recovery(target_project_path: String = "") -> void:
	var p := target_project_path.strip_edges() if not target_project_path.strip_edges().is_empty() else project_path
	if p == project_path or p.is_empty():
		_applied_recovery_paths.clear()
	if p.is_empty():
		return
	_RecoveryScript.clear_all_recovery(p, recovery_dir_override)


func _recovery_path(target_project_path: String) -> String:
	return _RecoveryScript.project_backup_path(target_project_path, recovery_dir_override)


func get_dirty_resource_paths(edited_scene_root: Node = null) -> Array[String]:
	var out: Array[String] = []
	if not has_project() or _dirty_resource_paths.is_empty():
		return out
	var graph := collect_project_resource_graph(edited_scene_root)
	var seen: Dictionary = {}
	for p in (graph["external_order"] as Array):
		var ps := String(p)
		if _dirty_resource_paths.has(ps):
			seen[ps] = true
			out.append(ps)
	for k in _dirty_resource_paths:
		var ks := String(k)
		if not seen.has(ks):
			out.append(ks)
	return out


## 合并 _dirty_resource_paths 中暂未出现在当前资源图（如另一已打开房间尚未保存新引用或刚解绑）的脏路径，
## 保证保存确认清单与实际落盘列表 100% 一致，绝不漏保存或盲目清空脏标记。
func _merge_residual_dirty_resources(graph: Dictionary) -> Dictionary:
	var ext_order: Array[String] = (graph["external_order"] as Array[String]).duplicate()
	var ext_map: Dictionary = (graph["external_resources"] as Dictionary).duplicate(false)
	var missing_dirty: Array[String] = []
	var root_norm := resolve_owning_external_path(project_path)
	if _dirty_resource_paths.has(root_norm) and not ext_map.has(root_norm) and project_resource != null:
		ext_map[root_norm] = project_resource
		ext_order.append(root_norm)

	var extra_keys: Array[String] = []
	for k in _dirty_resource_paths:
		var ks := String(k)
		if not ext_map.has(ks):
			extra_keys.append(ks)
	extra_keys.sort()

	var insert_at := ext_order.find(root_norm)
	for ks in extra_keys:
		var cached := _workbench_applied_paths.get(ks) as Resource
		if cached == null and ResourceLoader.has_cached(ks):
			cached = ResourceLoader.load(ks)
		if cached != null:
			ext_map[ks] = cached
			if insert_at >= 0:
				ext_order.insert(insert_at, ks)
				insert_at += 1
			else:
				ext_order.append(ks)
			continue
		missing_dirty.append(ks)

	return {
		"external_order": ext_order,
		"external_resources": ext_map,
		"missing_dirty": missing_dirty,
	}


## 仅保存当前包工程中已标记修改的外部 .tres 资源（子依赖在先、父文件在后），任一失败或找不到脏实例立即中止，绝不盲目清空脏标记。
func save_dirty_external_resources(edited_scene_root: Node = null) -> Dictionary:
	if not has_unsaved_project_changes():
		return {"ok": true, "failed_path": "", "error": OK, "saved_paths": [], "message": ""}
	var merged := _merge_residual_dirty_resources(collect_project_resource_graph(edited_scene_root))
	var missing_dirty: Array[String] = merged["missing_dirty"]
	if not missing_dirty.is_empty():
		return {
			"ok": false,
			"failed_path": missing_dirty[0],
			"error": ERR_CANT_OPEN,
			"saved_paths": [],
			"message": "无法定位待保存的已修改资源实例：%s（已中止切换以防丢失修改）。" % ", ".join(missing_dirty),
		}
	var ext_map := merged["external_resources"] as Dictionary
	var dirty_order: Array[String] = []
	for p in (merged["external_order"] as Array):
		var ps := String(p)
		if _dirty_resource_paths.has(ps):
			dirty_order.append(ps)
	return save_external_resources(dirty_order, ext_map)


## 放弃当前包工程中已标记修改的外部 .tres 资源：仅对本工程脏路径按 CACHE_MODE_REPLACE 从磁盘恢复缓存，绝不触碰其他无关工程。
func discard_dirty_external_resources(edited_scene_root: Node = null) -> Dictionary:
	var discarded: Array[String] = []
	_applied_recovery_paths.clear()
	if not has_project():
		_dirty_resource_paths.clear()
		return {"ok": true, "discarded_paths": discarded}
	var dirty_list := get_dirty_resource_paths(edited_scene_root)
	for p in dirty_list:
		var abs_p := ProjectSettings.globalize_path(p) if p.begins_with("res://") or p.begins_with("user://") else p
		if FileAccess.file_exists(abs_p):
			var fresh_disk := ResourceLoader.load(p, "", ResourceLoader.CACHE_MODE_IGNORE)
			if fresh_disk != null:
				if ResourceLoader.has_cached(p):
					var cached := ResourceLoader.load(p)
					if cached != null and cached.get_class() == fresh_disk.get_class() and cached.get_script() == fresh_disk.get_script():
						_RecoveryScript.copy_storage_properties_in_place(fresh_disk, cached, p)
						if p == resolve_owning_external_path(project_path):
							project_resource = cached
						discarded.append(p)
						continue
				var reloaded := ResourceLoader.load(p, "", ResourceLoader.CACHE_MODE_REPLACE)
				if reloaded != null:
					if p == resolve_owning_external_path(project_path):
						project_resource = reloaded
					discarded.append(p)
	_dirty_resource_paths.clear()
	_workbench_applied_paths.clear()
	return {"ok": true, "discarded_paths": discarded}


func mark_resource_dirty(res: Variant, edited_scene_root: Node = null) -> void:
	if res == null or not (res is Resource):
		return
	var r := res as Resource
	var own_file := resolve_owning_external_path(r.resource_path)
	if not own_file.is_empty():
		var ext := own_file.get_extension().to_lower()
		if ext == "tres" or ext == "res":
			_dirty_resource_paths[own_file] = true
		bump_content_revision()
		return
	# 无自身路径的内嵌子资源：若位于当前工程资源图内，保守标记其所属外部资源为脏
	if has_project():
		var owner_map := collect_project_resource_graph(edited_scene_root)["sub_to_owner"] as Dictionary
		var mapped := String(owner_map.get(r.get_instance_id(), ""))
		if not mapped.is_empty():
			var m_ext := mapped.get_extension().to_lower()
			if m_ext == "tres" or m_ext == "res":
				_dirty_resource_paths[mapped] = true
			bump_content_revision()


func mark_resource_path_dirty(res_path: String, edited_scene_root: Node = null) -> void:
	var own_file := resolve_owning_external_path(res_path)
	if own_file.is_empty():
		return
	var graph := collect_project_resource_graph(edited_scene_root)
	var ext_map := graph["external_resources"] as Dictionary
	if ext_map.has(own_file) or own_file == _normalize_res_path(project_path):
		var ext := own_file.get_extension().to_lower()
		if ext == "tres" or ext == "res":
			_dirty_resource_paths[own_file] = true
		bump_content_revision()


func mark_resource_path_saved(res_path: String) -> void:
	var own_file := resolve_owning_external_path(res_path)
	if own_file.is_empty():
		return
	_dirty_resource_paths.erase(own_file)
	_workbench_applied_paths.erase(own_file)
	if _applied_recovery_paths.has(own_file):
		_applied_recovery_paths.erase(own_file)
		_RecoveryScript.prune_saved_recovery_entry(project_path, recovery_dir_override, own_file)


func is_project_scene_path(scene_path: String) -> bool:
	return find_room_index_by_scene_path(scene_path) >= 0


func is_project_resource_path(res_path: String, edited_scene_root: Node = null) -> bool:
	var own_file := resolve_owning_external_path(res_path)
	if own_file.is_empty() or not has_project():
		return false
	if own_file == _normalize_res_path(project_path):
		return true
	var ext_map := collect_project_resource_graph(edited_scene_root)["external_resources"] as Dictionary
	return ext_map.has(own_file)


## O(1) 快速判断某外部 Resource 实例是否已在当前监听表中且对象引用完全匹配（避免同名路径重载后的旧实例误判）；
## 快速路径未命中绝不等同于不属于当前工程，调用方必须回退到完整图判断。
func is_watched_resource_instance(res: Resource) -> bool:
	if res == null or not has_project():
		return false
	if res == project_resource:
		return true
	var own_file := resolve_owning_external_path(res.resource_path)
	if own_file.is_empty() or not _watched_resources.has(own_file):
		return false
	var entry := _watched_resources[own_file] as Dictionary
	var wref := entry.get("ref") as WeakRef
	if wref == null:
		return false
	var watched_obj: Variant = wref.get_ref()
	return watched_obj != null and watched_obj == res


## 权威实时判断任意 Resource（含未单独存盘或含 "::" 的内嵌子资源，及已登记房间引用的外部 .tres）是否隶属于当前包工程资源图。
## 始终基于实时活对象图校验（不短路可能待刷新的 _watched_resources 缓存），杜绝防抖窗口内移除/替换资源后的误命中。
func is_resource_in_project_graph(res: Resource, edited_scene_root: Node = null) -> bool:
	if res == null or not has_project():
		return false
	if res == project_resource:
		return true
	# 直接成员可从当前数组按实例确认，不依赖待刷新的监听表。嵌套、房间及未命中仍查实时图。
	var bundle := get_content_bundle()
	if bundle != null:
		if res == bundle:
			return true
		for category in CONTENT_CATEGORIES:
			var raw_cat: Variant = bundle.get(category)
			if raw_cat is Array and _matches_content_category_type(category, res) and (raw_cat as Array).has(res):
				return true
	var graph := collect_project_resource_graph(edited_scene_root)
	if res.resource_path.is_empty() or res.resource_path.contains("::"):
		return (graph["sub_to_owner"] as Dictionary).has(res.get_instance_id())
	var own_file := resolve_owning_external_path(res.resource_path)
	return (graph["external_resources"] as Dictionary).get(own_file) == res


## 解析任意资源路径对应的独立磁盘文件路径（剥离 "::SubResource" 归并到宿主文件）。
static func resolve_owning_external_path(raw_path: String) -> String:
	var p := raw_path.strip_edges()
	if p.is_empty():
		return ""
	var sub_idx := p.find("::")
	if sub_idx >= 0:
		p = p.substr(0, sub_idx)
	return _normalize_res_path(p)


## 遍历当前 PackProjectResource 关联的全部外部 .tres 与内嵌子资源（含内容束及已登记房间场景引用的外部 .tres，子依赖在先、父文件在后，带环路防护）。
## 返回 { "external_order": Array[String], "external_resources": Dictionary(path->Resource), "sub_to_owner": Dictionary(int->String) }。
func collect_project_resource_graph(edited_scene_root: Node = null) -> Dictionary:
	graph_collect_count += 1
	var ext_order: Array[String] = []
	var ext_map: Dictionary = {}
	var sub_to_owner: Dictionary = {}
	if not has_project():
		return {"external_order": ext_order, "external_resources": ext_map, "sub_to_owner": sub_to_owner}

	var visited: Dictionary = {}
	# 先收集已登记房间引用的外部 .tres（含当前活动房间活节点树及 ResourceLoader.get_dependencies 中已缓存的内存实例）
	_collect_registered_room_external_resources(edited_scene_root, visited, ext_order, ext_map, sub_to_owner)
	var root_file := resolve_owning_external_path(project_path)
	_walk_resource_graph(project_resource, root_file, visited, ext_order, ext_map, sub_to_owner, 0)
	return {
		"external_order": ext_order,
		"external_resources": ext_map,
		"sub_to_owner": sub_to_owner,
	}


func refresh_resource_watches(edited_scene_root: Node = null) -> void:
	watch_refresh_deferred = false
	watch_refresh_count += 1
	_disconnect_watched_resources()
	if not has_project():
		return
	var graph := collect_project_resource_graph(_resolve_edited_root(edited_scene_root))
	var ext_map := graph["external_resources"] as Dictionary
	for path in ext_map:
		var res := ext_map[path] as Resource
		if res == null:
			continue
		var cb := _on_watched_resource_changed.bind(String(path))
		if not res.changed.is_connected(cb):
			res.changed.connect(cb)
		_watched_resources[String(path)] = {"ref": weakref(res), "cb": cb}


func _on_watched_resource_changed(res_path: String) -> void:
	if not has_project():
		return
	# R1 Blocking #3: 拓扑防抖窗口内（旧 changed 信号尚未断开前）必须复核该资源是否仍在实时资源图内，
	# 防止刚从房间/内容束移除的外部资源发出 changed 时被永久误标脏或误置过期；稳态零额外全图扫描。
	if watch_refresh_deferred:
		var live_root := _resolve_edited_root()
		var live_graph := collect_project_resource_graph(live_root)
		var ext_map := live_graph["external_resources"] as Dictionary
		if res_path != _normalize_res_path(project_path) and not ext_map.has(res_path):
			return
	_dirty_resource_paths[res_path] = true
	bump_content_revision()


func _disconnect_watched_resources() -> void:
	for path in _watched_resources:
		var entry := _watched_resources[path] as Dictionary
		var wref := entry.get("ref") as WeakRef
		var cb: Callable = entry.get("cb", Callable())
		if wref != null and cb.is_valid():
			var obj: Variant = wref.get_ref()
			if obj != null and is_instance_valid(obj) and obj is Resource:
				var res := obj as Resource
				if res.changed.is_connected(cb):
					res.changed.disconnect(cb)
	_watched_resources.clear()


## 汇总完整检查或正式导出前的保存确认清单（绝不纳入无关工程或场景）：
## - unsaved_project_scenes: 当前在编辑器中未保存且属于本包工程的 .tscn 场景路径；
## - dirty_external_resources: 明确记录已修改的关联外部 .tres（按子依赖到父文件排序）；
## - other_external_resources: 本包关联的其他外部 .tres（含内容束嵌套及已登记房间引用的外部 .tres，建议一并确认保存）。
func build_save_confirmation_plan(unsaved_open_scenes: PackedStringArray, edited_scene_root: Node = null) -> Dictionary:
	var unsaved_proj_scenes: Array[String] = []
	var seen_scenes: Dictionary = {}
	for raw_s in unsaved_open_scenes:
		var ns := _normalize_res_path(String(raw_s))
		if ns.is_empty() or seen_scenes.has(ns):
			continue
		if is_project_scene_path(ns):
			seen_scenes[ns] = true
			unsaved_proj_scenes.append(ns)
	unsaved_proj_scenes.sort()

	var merged := _merge_residual_dirty_resources(collect_project_resource_graph(edited_scene_root))
	var ext_order: Array[String] = merged["external_order"]
	var ext_map: Dictionary = merged["external_resources"]
	var dirty_res: Array[String] = []
	var other_res: Array[String] = []
	for p in ext_order:
		if _dirty_resource_paths.has(p):
			dirty_res.append(p)
		else:
			other_res.append(p)

	return {
		"unsaved_project_scenes": unsaved_proj_scenes,
		"dirty_external_resources": dirty_res,
		"other_external_resources": other_res,
		"all_external_order": ext_order,
		"external_resources": ext_map,
		"has_items": (not unsaved_proj_scenes.is_empty() or not dirty_res.is_empty() or not other_res.is_empty()),
	}


## 仅保存传入清单内的关联外部 .tres 资源（按子依赖在先、父文件在后），任一失败立即中止并返回错误。
func save_external_resources(paths_in_order: Array[String], external_map: Dictionary) -> Dictionary:
	var saved_paths: Array[String] = []
	for p in paths_in_order:
		if not external_map.has(p):
			continue
		var res := external_map[p] as Resource
		if res == null:
			continue
		var abs_p := ProjectSettings.globalize_path(p) if p.begins_with("res://") or p.begins_with("user://") else p
		var parent_dir := abs_p.get_base_dir()
		if DirAccess.dir_exists_absolute(abs_p) or (not parent_dir.is_empty() and not DirAccess.dir_exists_absolute(parent_dir)):
			return {
				"ok": false,
				"failed_path": p,
				"error": ERR_CANT_OPEN,
				"saved_paths": saved_paths,
				"message": "保存资源失败（目标路径为目录或父目录不存在）：%s" % p,
			}
		var err := _RecoveryScript.save_resource_atomic(res, p)
		if err != OK:
			return {
				"ok": false,
				"failed_path": p,
				"error": err,
				"saved_paths": saved_paths,
				"message": "保存资源失败（%s，错误码 %d）。" % [p, err],
			}
		mark_resource_path_saved(p)
		saved_paths.append(p)
	return {"ok": true, "failed_path": "", "error": OK, "saved_paths": saved_paths, "message": ""}


## 收集当前包工程已登记房间实际引用的外部 .tres/.res 资源（不执行任何玩家脚本，不扫描整个 Godot 工程）：
## 1) 若当前编辑器活动场景属于本包已登记房间，直接从活节点树读取受支持导出属性（CollisionShape2D.shape、TileMapLayer.tile_set、元数据 condition）；
## 2) 对全部已登记房间通过 Godot 原生 ResourceLoader.get_dependencies() 静态解析依赖，仅收集内存中已缓存（has_cached）或已标脏的 .tres/.res 实例。
func _collect_registered_room_external_resources(
	edited_scene_root: Node,
	visited: Dictionary,
	ext_order: Array[String],
	ext_map: Dictionary,
	sub_to_owner: Dictionary
) -> void:
	if edited_scene_root != null and is_instance_valid(edited_scene_root):
		var edited_path := edited_scene_root.scene_file_path
		if is_project_scene_path(edited_path):
			_walk_live_room_nodes_for_external_resources(edited_scene_root, visited, ext_order, ext_map, sub_to_owner, 0)

	var seen_dep_paths: Dictionary = {}
	for entry in get_room_entries():
		var spath := _normalize_res_path(String(entry.get("scene_path", "")))
		if spath.is_empty():
			continue
		var abs_s := ProjectSettings.globalize_path(spath) if spath.begins_with("res://") or spath.begins_with("user://") else spath
		if not FileAccess.file_exists(abs_s):
			continue
		var deps := ResourceLoader.get_dependencies(spath)
		for dep_raw in deps:
			var dep_path := _extract_dependency_res_path(String(dep_raw))
			if dep_path.is_empty() or seen_dep_paths.has(dep_path):
				continue
			var ext := dep_path.get_extension().to_lower()
			if ext != "tres" and ext != "res":
				continue
			seen_dep_paths[dep_path] = true
			if not ResourceLoader.has_cached(dep_path) and not _dirty_resource_paths.has(dep_path):
				continue
			var loaded := ResourceLoader.load(dep_path)
			if loaded is Resource:
				var r := loaded as Resource
				if not (r is PackedScene or r is Script or r is Texture2D or r is AudioStream):
					_walk_resource_graph(r, dep_path, visited, ext_order, ext_map, sub_to_owner, 0)


func _walk_live_room_nodes_for_external_resources(
	node: Node,
	visited: Dictionary,
	ext_order: Array[String],
	ext_map: Dictionary,
	sub_to_owner: Dictionary,
	depth: int
) -> void:
	if node == null or not is_instance_valid(node) or depth > 32:
		return
	var cls := node.get_class()
	if cls == "CollisionShape2D":
		var sh: Variant = node.get("shape")
		if sh is Resource:
			_collect_if_external_config_resource(sh as Resource, visited, ext_order, ext_map, sub_to_owner)
	elif cls == "TileMapLayer":
		var ts: Variant = node.get("tile_set")
		if ts is Resource:
			_collect_if_external_config_resource(ts as Resource, visited, ext_order, ext_map, sub_to_owner)
	if node.has_meta(&"condition"):
		var cond_v: Variant = node.get_meta(&"condition")
		if cond_v is Resource:
			_collect_if_external_config_resource(cond_v as Resource, visited, ext_order, ext_map, sub_to_owner)
	for ch in node.get_children():
		if ch is Node:
			_walk_live_room_nodes_for_external_resources(ch as Node, visited, ext_order, ext_map, sub_to_owner, depth + 1)


func _collect_if_external_config_resource(
	res: Resource,
	visited: Dictionary,
	ext_order: Array[String],
	ext_map: Dictionary,
	sub_to_owner: Dictionary
) -> void:
	if res == null or res is PackedScene or res is Script or res is Texture2D or res is AudioStream:
		return
	var raw_p := res.resource_path.strip_edges()
	if raw_p.is_empty() or raw_p.contains("::"):
		# 场景内嵌子资源随所属 .tscn 保存，但若内部字段（例如内嵌 ConditionResource 的子条件）引用了独立外部 .tres 则继续向下收集
		_walk_resource_graph(res, "", visited, ext_order, ext_map, sub_to_owner, 0)
		return
	var own_file := resolve_owning_external_path(raw_p)
	var ext := own_file.get_extension().to_lower()
	if ext == "tres" or ext == "res":
		_walk_resource_graph(res, own_file, visited, ext_order, ext_map, sub_to_owner, 0)


static func _extract_dependency_res_path(dep_entry: String) -> String:
	var s := dep_entry.strip_edges()
	if s.is_empty():
		return ""
	# Godot 4.x get_dependencies() 可能返回 "res://..." 或 "uid://...::Type::res://..."
	if s.contains("::"):
		var parts := s.split("::")
		for i in range(parts.size() - 1, -1, -1):
			var part := String(parts[i]).strip_edges()
			if part.begins_with("res://") or part.begins_with("user://") or part.is_absolute_path():
				return _normalize_res_path(part)
		return ""
	return _normalize_res_path(s)


func _walk_resource_graph(
	res: Resource,
	parent_owner_file: String,
	visited: Dictionary,
	ext_order: Array[String],
	ext_map: Dictionary,
	sub_to_owner: Dictionary,
	depth: int
) -> void:
	if res == null or depth > 24:
		return
	var iid := res.get_instance_id()
	if visited.has(iid):
		return
	visited[iid] = true

	var raw_path := res.resource_path.strip_edges()
	var is_embedded := raw_path.is_empty() or raw_path.contains("::")
	var own_file := parent_owner_file if is_embedded else resolve_owning_external_path(raw_path)
	if is_embedded and not own_file.is_empty():
		sub_to_owner[iid] = own_file

	# 针对原生 TileSet，遍历其 TileSetSource（将内嵌 TileSetAtlasSource 归并至所属外部 TileSet.tres）
	if res is TileSet:
		var ts := res as TileSet
		for idx in range(ts.get_source_count()):
			var sid := ts.get_source_id(idx)
			var src := ts.get_source(sid)
			if src != null:
				_walk_resource_graph(src, own_file, visited, ext_order, ext_map, sub_to_owner, depth + 1)

	# 仅遍历项目自定义资源（带脚本的资源）的存储属性，跳过贴图/音频等内置媒体资源
	if res.get_script() != null:
		for prop in res.get_property_list():
			var usage := int(prop.get("usage", 0))
			if (usage & PROPERTY_USAGE_STORAGE) == 0:
				continue
			var pname := String(prop.get("name", ""))
			if pname.is_empty() or pname == "script" or pname == "resource_local_to_scene" or pname == "resource_name" or pname == "resource_path":
				continue
			var val: Variant = res.get(pname)
			_walk_variant_for_resources(val, own_file, visited, ext_order, ext_map, sub_to_owner, depth + 1)

	if not is_embedded and not own_file.is_empty() and not ext_map.has(own_file):
		# 仅收集 .tres / .res 文本或二进制配置资源（不把 .tscn/.png/.ogg 当外部配置资源保存）
		var ext := own_file.get_extension().to_lower()
		if ext == "tres" or ext == "res":
			ext_map[own_file] = res
			ext_order.append(own_file)


func _walk_variant_for_resources(
	val: Variant,
	parent_owner_file: String,
	visited: Dictionary,
	ext_order: Array[String],
	ext_map: Dictionary,
	sub_to_owner: Dictionary,
	depth: int
) -> void:
	if depth > 24 or val == null:
		return
	if val is Resource:
		var r := val as Resource
		# 跳过场景、脚本与媒体资源
		if r is PackedScene or r is Script or r is Texture2D or r is AudioStream:
			return
		_walk_resource_graph(r, parent_owner_file, visited, ext_order, ext_map, sub_to_owner, depth)
	elif val is Array:
		for elem in (val as Array):
			_walk_variant_for_resources(elem, parent_owner_file, visited, ext_order, ext_map, sub_to_owner, depth + 1)
	elif val is Dictionary:
		for k in (val as Dictionary):
			_walk_variant_for_resources((val as Dictionary)[k], parent_owner_file, visited, ext_order, ext_map, sub_to_owner, depth + 1)


## 记录由工作台主动发起的外部资源修改（供插件禁用时的有边界落盘保护使用）。
func mark_workbench_applied_resource(res: Variant, edited_scene_root: Node = null) -> void:
	if res == null or not (res is Resource):
		return
	var owner := res as Resource
	var own_file := resolve_owning_external_path(owner.resource_path)
	if own_file.is_empty() or owner.resource_path.contains("::"):
		var graph := collect_project_resource_graph(edited_scene_root)
		own_file = String(graph["sub_to_owner"].get(owner.get_instance_id(), ""))
		owner = graph["external_resources"].get(own_file) as Resource
	if owner != null and own_file.get_extension().to_lower() in ["tres", "res"]:
		_dirty_resource_paths[own_file] = true
		_workbench_applied_paths[own_file] = owner
	bump_content_revision()


## 仅供界面显示「潜在共享提示」标签参考（绝不作为禁用插件自动覆盖磁盘文件的授权依据）。
func is_path_inside_project_dir(res_path: String) -> bool:
	if not has_project():
		return false
	var proj_dir := resolve_owning_external_path(project_path).get_base_dir()
	var target := resolve_owning_external_path(res_path)
	if proj_dir.is_empty() or target.is_empty():
		return false
	if _is_root_directory_path(proj_dir):
		return false
	return target == proj_dir or target.begins_with(proj_dir + "/")


static func _is_root_directory_path(dir_path: String) -> bool:
	var d := dir_path.strip_edges().replace("\\", "/")
	if d.is_empty():
		return true
	if d == "res://" or d == "res:" or d == "user://" or d == "user:" or d == "/":
		return true
	if d.length() <= 3 and d.find(":") == 1 and (d.length() == 2 or d.ends_with("/")):
		return true
	return false


## 仅供界面显示「共享风险提示」参考（绝不据此决定禁用插件时能否自动覆写磁盘原件）。
func is_resource_potentially_shared(res_path: String) -> bool:
	var norm := resolve_owning_external_path(res_path)
	if norm.is_empty() or not has_project():
		return false
	if not is_path_inside_project_dir(norm):
		return true
	var ref_rooms := 0
	for entry in get_room_entries():
		var spath := _normalize_res_path(String(entry.get("scene_path", "")))
		if spath.is_empty():
			continue
		var abs_s := ProjectSettings.globalize_path(spath) if spath.begins_with("res://") or spath.begins_with("user://") else spath
		if not FileAccess.file_exists(abs_s):
			continue
		for dep_raw in ResourceLoader.get_dependencies(spath):
			if _extract_dependency_res_path(String(dep_raw)) == norm:
				ref_rooms += 1
				if ref_rooms > 1:
					return true
				break
	return false


## 方案 B：按维护者拍板的显式授权策略保护禁用插件前工作台主动修改的非工程外部 .tres 资源：
## - 不再依赖目录位置或房间静态依赖数猜测是否独占；
## - 已撤销回与磁盘完全一致的资源跳过零写入、零副本；
## - auto_save_authorized == false（默认）：绝不覆盖磁盘原件，全部写入隔离恢复副本（<rec>/<key>_ext/）；
## - auto_save_authorized == true（当前工程显式勾选授权）：尝试原子写盘，写入失败时自动回退至隔离恢复副本；
## - 无关检查器修改（不在 _workbench_applied_paths 中）绝不自动保存也不混入工作台恢复副本。
func protect_workbench_external_resources_on_disable(auto_save_authorized: bool, edited_scene_root: Node = null) -> Dictionary:
	var saved_paths: Array[String] = []
	var backup_written_paths: Array[String] = []
	var save_failed_entries: Array[Dictionary] = []
	var backup_failed_entries: Array[Dictionary] = []
	var handled_paths: Dictionary = {}
	if not has_project() or _workbench_applied_paths.is_empty():
		return {
			"ok": true,
			"saved_paths": saved_paths,
			"backup_written_paths": backup_written_paths,
			"save_failed": save_failed_entries,
			"backup_failed": backup_failed_entries,
			"handled_paths": handled_paths,
		}

	var root_norm := resolve_owning_external_path(project_path)
	var merged := _merge_residual_dirty_resources(collect_project_resource_graph(edited_scene_root))
	var ext_order: Array[String] = merged["external_order"]
	var ext_map: Dictionary = merged["external_resources"]
	var backup_queue: Array[Dictionary] = []

	for p in ext_order:
		if p == root_norm:
			continue
		if not _workbench_applied_paths.has(p) or not _dirty_resource_paths.has(p):
			continue
		if not ext_map.has(p):
			backup_failed_entries.append({"path": p, "message": "找不到内存实例，无法保存或写入恢复副本。"})
			handled_paths[p] = true
			continue
		var res := ext_map[p] as Resource
		# 若用户经 Ctrl+Z 已撤销回与磁盘完全一致状态，清理脏标记且不写盘、不生成多余恢复副本
		if _RecoveryScript.does_resource_match_disk(res, p):
			_dirty_resource_paths.erase(p)
			_workbench_applied_paths.erase(p)
			handled_paths[p] = true
			continue

		handled_paths[p] = true
		if auto_save_authorized:
			var one := save_external_resources([p], {p: res})
			if bool(one.get("ok", false)):
				saved_paths.append(p)
			else:
				save_failed_entries.append({"path": p, "message": String(one.get("message", "保存失败"))})
				backup_queue.append({"path": p, "resource": res, "reason": "save_failed"})
		else:
			backup_queue.append({"path": p, "resource": res, "reason": "unauthorized_default"})

	for miss_raw in (merged.get("missing_dirty", []) as Array):
		var mp := String(miss_raw)
		if mp != root_norm and _workbench_applied_paths.has(mp) and not handled_paths.has(mp):
			handled_paths[mp] = true
			backup_failed_entries.append({"path": mp, "message": "找不到内存实例，无法保存或写入恢复副本。"})

	var preserved_conflicts: Array = []
	if not backup_queue.is_empty():
		var bak_res := _RecoveryScript.write_external_backups(project_path, recovery_dir_override, backup_queue)
		for wp in (bak_res.get("written", []) as Array):
			backup_written_paths.append(String(wp))
		for bf in (bak_res.get("failed", []) as Array):
			backup_failed_entries.append(bf as Dictionary)
		preserved_conflicts = bak_res.get("preserved_conflicts", []) as Array

	return {
		"ok": save_failed_entries.is_empty() and backup_failed_entries.is_empty(),
		"saved_paths": saved_paths,
		"backup_written_paths": backup_written_paths,
		"preserved_conflicts": preserved_conflicts,
		"save_failed": save_failed_entries,
		"backup_failed": backup_failed_entries,
		"handled_paths": handled_paths,
	}


func is_committing_workbench_edit() -> bool:
	return _committing_edit


func was_last_history_commit() -> bool:
	return _last_history_was_commit


## 属性和通知放在同一个原生动作中，撤销时不依赖当前检查器焦点或历史版本号。
func commit_workbench_edit(undo_redo: Variant, target: Resource, changes: Dictionary, title: String) -> bool:
	var native := undo_redo is EditorUndoRedoManager or undo_redo is UndoRedo
	if native:
		undo_redo.create_action(title)
		for prop in changes:
			var old: Variant = target.get(prop)
			if old is Array or old is Dictionary:
				old = old.duplicate(old is Dictionary)
			undo_redo.add_do_property(target, prop, changes[prop])
			undo_redo.add_undo_property(target, prop, old)
		if undo_redo is EditorUndoRedoManager:
			undo_redo.add_do_method(self, &"_on_history_edit", target)
			undo_redo.add_undo_method(self, &"_on_history_edit", target)
		else:
			var notify := _on_history_edit.bind(target)
			undo_redo.add_do_method(notify)
			undo_redo.add_undo_method(notify)
		_committing_edit = true
		undo_redo.commit_action()
		_committing_edit = false
		# 通知面板记录本次提交后的全局历史版本，以吸收 EditorUndoRedoManager 随后可能发出的伴随信号。
		_last_history_was_commit = true
		workbench_history_applied.emit(null)
		_last_history_was_commit = false
	else:
		for prop in changes:
			target.set(prop, changes[prop])
	# 动作表单在首次应用时通过 action_applied 通知面板。
	if not (target is ActionCallResource):
		mark_workbench_applied_resource(target)
		refresh_resource_watches()
	return native


func _on_history_edit(target: Resource) -> void:
	if _committing_edit:
		return
	var root := _resolve_edited_root()
	if not is_resource_in_project_graph(target, root):
		workbench_history_applied.emit(null)
		return
	mark_workbench_applied_resource(target, root)
	if not (target is ActionCallResource):
		refresh_resource_watches(root)
	workbench_history_applied.emit(target)


# ------------------------------------------------------------------------------
# 5B 内容束与四类内容资源（物品/对话/任务/遭遇）日常创作与只读目录发现（3B 纠偏三）
# ------------------------------------------------------------------------------

const CONTENT_CATEGORIES := ["items", "dialogues", "quests", "encounters"]


func get_content_bundle() -> Resource:
	if not has_project():
		return null
	var raw: Variant = project_resource.get("content_bundle")
	return raw as Resource if raw is ContentBundleResource else null


func get_content_bundle_path() -> String:
	var b := get_content_bundle()
	return resolve_owning_external_path(b.resource_path) if b != null else ""


func precheck_create_content_bundle(target_path: String) -> Dictionary:
	if not has_project():
		return {"ok": false, "message": "请先新建或选择一个内容包工程。"}
	if get_pack_kind() != "datapack":
		return {"ok": false, "message": "仅 datapack 支持挂载内容束（ContentBundleResource）。"}
	var clean_path := target_path.strip_edges()
	if clean_path.is_empty() or not clean_path.to_lower().ends_with(".tres"):
		return {"ok": false, "message": "内容束路径必须以 .tres 结尾。"}
	var abs_target := ProjectSettings.globalize_path(clean_path) if clean_path.begins_with("res://") or clean_path.begins_with("user://") else clean_path
	if FileAccess.file_exists(abs_target) or DirAccess.dir_exists_absolute(abs_target):
		return {"ok": false, "message": "目标内容束文件已存在，为避免覆盖已取消创建：%s（可使用「选择已有内容束」挂入）。" % clean_path}
	return {"ok": true, "clean_path": clean_path, "abs_target": abs_target}


func create_and_attach_content_bundle(target_path: String, undo_redo: Variant = null) -> Dictionary:
	var chk := precheck_create_content_bundle(target_path)
	if not bool(chk["ok"]):
		return chk
	var clean_path := String(chk["clean_path"])
	var abs_target := String(chk["abs_target"])
	var abs_parent := abs_target.get_base_dir()
	if not abs_parent.is_empty() and not DirAccess.dir_exists_absolute(abs_parent):
		var mk_err := DirAccess.make_dir_recursive_absolute(abs_parent)
		if mk_err != OK:
			return {"ok": false, "message": "创建内容束目录失败（错误码 %d）。" % mk_err}

	# 磁盘文件创建先于撤销记录执行：Ctrl+Z 仅撤销挂载引用，不删除已创建的 .tres 文件，Ctrl+Y 不重复写盘
	var bundle := ContentBundleResource.new()
	var err := _RecoveryScript.save_resource_atomic(bundle, clean_path)
	if err != OK:
		return {"ok": false, "message": "保存新内容束失败（错误码 %d）：%s" % [err, clean_path]}
	var loaded := ResourceLoader.load(clean_path)
	if not (loaded is ContentBundleResource):
		return {"ok": false, "message": "载入新建内容束失败：%s" % clean_path}
	var used_ur := commit_workbench_edit(undo_redo, project_resource, {&"content_bundle": loaded}, "新建并挂载内容束")
	return {
		"ok": true,
		"bundle": loaded,
		"path": clean_path,
		"undo_recorded": used_ur,
		"message": "已新建并挂载内容束：%s（支持 Ctrl+Z 撤销挂载，原文件保留）" % clean_path,
	}


func precheck_attach_content_bundle(res_path: String) -> Dictionary:
	if not has_project():
		return {"ok": false, "message": "请先新建或选择一个内容包工程。"}
	if get_pack_kind() != "datapack":
		return {"ok": false, "message": "仅 datapack 支持挂载内容束（ContentBundleResource）。"}
	var clean_path := res_path.strip_edges()
	var abs_p := ProjectSettings.globalize_path(clean_path) if clean_path.begins_with("res://") or clean_path.begins_with("user://") else clean_path
	if clean_path.is_empty() or not FileAccess.file_exists(abs_p):
		return {"ok": false, "message": "找不到内容束文件：%s" % clean_path}
	var loaded := ResourceLoader.load(clean_path)
	if not (loaded is ContentBundleResource):
		return {"ok": false, "message": "所选文件不是有效的 ContentBundleResource：%s" % clean_path}
	return {"ok": true, "clean_path": clean_path, "loaded": loaded}


func attach_existing_content_bundle(res_path: String, undo_redo: Variant = null) -> Dictionary:
	var chk := precheck_attach_content_bundle(res_path)
	if not bool(chk["ok"]):
		return chk
	var clean_path := String(chk["clean_path"])
	var loaded := chk["loaded"] as Resource
	var old_bundle: Variant = project_resource.get("content_bundle")
	if old_bundle == loaded:
		return {
			"ok": true,
			"changed": false,
			"bundle": loaded,
			"path": clean_path,
			"undo_recorded": false,
			"message": "当前工程已挂载该内容束：%s" % clean_path,
		}
	var used_ur := commit_workbench_edit(undo_redo, project_resource, {&"content_bundle": loaded}, "挂载内容束")
	var shared_note := "（提示：该内容束可能被其他工程共享；默认禁用插件时不自动覆写磁盘原件）" if is_resource_potentially_shared(clean_path) else ""
	return {
		"ok": true,
		"changed": true,
		"bundle": loaded,
		"path": clean_path,
		"undo_recorded": used_ur,
		"shared_notice": shared_note,
		"message": "已挂载内容束：%s%s" % [clean_path, shared_note],
	}


func suggest_unique_content_id(category: String, base_local: String = "") -> String:
	var pid := get_pack_id()
	if pid.is_empty():
		pid = "my_pack"
	var fallback := base_local.strip_edges().to_lower()
	if fallback.is_empty():
		match category:
			"items":
				fallback = "item"
			"dialogues":
				fallback = "dialogue"
			"quests":
				fallback = "quest"
			"encounters":
				fallback = "encounter"
			_:
				fallback = "entry"
	var cat := collect_bundle_content_catalog()
	var existing: Dictionary = {}
	for row_raw in (cat.get(category, []) as Array):
		existing[String((row_raw as Dictionary).get("id", ""))] = true
	var candidate := "%s:%s" % [pid, fallback]
	if not existing.has(candidate):
		return candidate
	var seq := 2
	while existing.has("%s:%s_%d" % [pid, fallback, seq]):
		seq += 1
	return "%s:%s_%d" % [pid, fallback, seq]


func precheck_create_content_resource(
	category: String,
	entry_id: String,
	target_path: String
) -> Dictionary:
	if not has_project():
		return {"ok": false, "message": "请先新建或选择一个内容包工程。"}
	if get_pack_kind() != "datapack":
		return {"ok": false, "message": "仅 datapack 支持管理 5B 内容资源。"}
	if not (category in CONTENT_CATEGORIES):
		return {"ok": false, "message": "不支持的内容类别：%s" % category}
	var bundle := get_content_bundle()
	if bundle == null:
		return {"ok": false, "code": "MISSING_CONTENT_BUNDLE", "message": "当前工程尚未挂载 ContentBundleResource，请先点击「新建并挂载内容束」或「选择已有内容束」。"}
	var clean_id := entry_id.strip_edges()
	if clean_id.is_empty():
		clean_id = suggest_unique_content_id(category)
	if not _is_valid_scoped_id(clean_id):
		return {"ok": false, "message": "内容 ID 格式非法，须满足 namespace:local_id：%s" % clean_id}
	var clean_path := target_path.strip_edges()
	if clean_path.is_empty() or not clean_path.to_lower().ends_with(".tres"):
		return {"ok": false, "message": "资源保存路径必须以 .tres 结尾。"}
	var abs_target := ProjectSettings.globalize_path(clean_path) if clean_path.begins_with("res://") or clean_path.begins_with("user://") else clean_path
	if FileAccess.file_exists(abs_target) or DirAccess.dir_exists_absolute(abs_target):
		return {"ok": false, "message": "目标资源文件已存在，为避免覆盖已取消创建：%s（如需复用请使用「挂入已有 .tres」）。" % clean_path}
	return {
		"ok": true,
		"bundle": bundle,
		"bundle_path": resolve_owning_external_path(bundle.resource_path),
		"clean_id": clean_id,
		"clean_path": clean_path,
		"abs_target": abs_target,
	}


## 创建一份立即合法可编译的 5B 起步模板资源（Item / DeclarativeDialogue / Quest / Encounter），落盘并经原生 UndoRedo 登记入主 content_bundle。
## 仅在 entry_id 为空时自动补齐 <pack_id>: 前缀；若用户主动提供合法覆写 ID（如 base:herb）则原样保留。
func create_and_register_content_resource(
	category: String,
	entry_id: String,
	display_name: String,
	target_path: String,
	undo_redo: Variant = null
) -> Dictionary:
	var chk := precheck_create_content_resource(category, entry_id, target_path)
	if not bool(chk["ok"]):
		return chk
	var bundle := chk["bundle"] as Resource
	var clean_id := String(chk["clean_id"])
	var clean_path := String(chk["clean_path"])
	var abs_target := String(chk["abs_target"])
	var abs_parent := abs_target.get_base_dir()
	if not abs_parent.is_empty() and not DirAccess.dir_exists_absolute(abs_parent):
		var mk_err := DirAccess.make_dir_recursive_absolute(abs_parent)
		if mk_err != OK:
			return {"ok": false, "message": "创建资源目录失败（错误码 %d）。" % mk_err}

	var dname := display_name.strip_edges()
	if dname.is_empty():
		dname = clean_id.get_slice(":", 1).replace("_", " ").capitalize()

	var res: Resource = _build_starter_content_resource(category, clean_id, dname)
	if res == null:
		return {"ok": false, "message": "无法构造模板资源：%s" % category}

	# 磁盘文件创建与撤销历史解耦：撤销仅恢复内容束引用数组，绝不删除磁盘 .tres，重做绝不重复写盘
	var save_err := _RecoveryScript.save_resource_atomic(res, clean_path)
	if save_err != OK:
		return {"ok": false, "message": "保存新建模板资源失败（错误码 %d）：%s" % [save_err, clean_path]}

	var loaded := ResourceLoader.load(clean_path)
	if loaded == null:
		return {"ok": false, "message": "载入新建模板资源失败：%s" % clean_path}

	var append_res := _append_resource_to_bundle(bundle, category, loaded, undo_redo, "新建并登记内容资源")
	if not bool(append_res["ok"]):
		return append_res
	return {
		"ok": true,
		"category": category,
		"id": clean_id,
		"path": clean_path,
		"resource": loaded,
		"undo_recorded": bool(append_res.get("undo_recorded", false)),
		"message": "已创建并登记 %s 模板：%s（%s）" % [category, clean_id, clean_path],
	}


func precheck_register_existing_content_resource(category: String, res_path: String) -> Dictionary:
	if not has_project():
		return {"ok": false, "message": "请先新建或选择一个内容包工程。"}
	if get_pack_kind() != "datapack":
		return {"ok": false, "message": "仅 datapack 支持管理 5B 内容资源。"}
	if not (category in CONTENT_CATEGORIES):
		return {"ok": false, "message": "不支持的内容类别：%s" % category}
	var bundle := get_content_bundle()
	if bundle == null:
		return {"ok": false, "code": "MISSING_CONTENT_BUNDLE", "message": "请先新建或挂载 ContentBundleResource。"}
	var clean_path := res_path.strip_edges()
	var abs_p := ProjectSettings.globalize_path(clean_path) if clean_path.begins_with("res://") or clean_path.begins_with("user://") else clean_path
	if clean_path.is_empty() or not FileAccess.file_exists(abs_p):
		return {"ok": false, "message": "找不到内容资源文件：%s" % clean_path}
	var loaded := ResourceLoader.load(clean_path)
	if loaded == null or not _matches_content_category_type(category, loaded):
		return {"ok": false, "message": "所选资源类型与当前类别 %s 不匹配：%s" % [category, clean_path]}
	return {
		"ok": true,
		"bundle": bundle,
		"bundle_path": resolve_owning_external_path(bundle.resource_path),
		"clean_path": clean_path,
		"loaded": loaded,
	}


## 将磁盘上已有的 5B .tres 经原生 UndoRedo 挂入主 content_bundle（绝不改写其内部 ID）。
func register_existing_content_resource(category: String, res_path: String, undo_redo: Variant = null) -> Dictionary:
	var chk := precheck_register_existing_content_resource(category, res_path)
	if not bool(chk["ok"]):
		return chk
	var bundle := chk["bundle"] as Resource
	var clean_path := String(chk["clean_path"])
	var loaded := chk["loaded"] as Resource

	var append_res := _append_resource_to_bundle(bundle, category, loaded, undo_redo, "挂入已有内容资源")
	if not bool(append_res["ok"]):
		return append_res
	var eid := String(loaded.get("id")).strip_edges()
	var shared_note := "（共享资源提示：该文件位于包目录外，修改它将同时影响其他引用它的工程）" if is_resource_potentially_shared(clean_path) else ""
	return {
		"ok": true,
		"category": category,
		"id": eid,
		"path": clean_path,
		"resource": loaded,
		"undo_recorded": bool(append_res.get("undo_recorded", false)),
		"shared_notice": shared_note,
		"message": "已挂入已有资源：%s（%s）%s" % [eid if not eid.is_empty() else clean_path.get_file(), clean_path, shared_note],
	}


func precheck_remove_content_resource_ref(category: String, direct_index: int) -> Dictionary:
	if not has_project():
		return {"ok": false, "message": "未载入包工程。"}
	if not (category in CONTENT_CATEGORIES):
		return {"ok": false, "message": "不支持的内容类别：%s" % category}
	var bundle := get_content_bundle()
	if bundle == null:
		return {"ok": false, "message": "当前工程尚未挂载内容束。"}
	var raw_arr: Variant = bundle.get(category)
	if not (raw_arr is Array):
		return {"ok": false, "message": "内容束缺少类别数组：%s" % category}
	var old_arr := raw_arr as Array
	if direct_index < 0 or direct_index >= old_arr.size():
		return {"ok": false, "message": "移除索引越界：%d" % direct_index}
	return {
		"ok": true,
		"bundle": bundle,
		"bundle_path": resolve_owning_external_path(bundle.resource_path),
		"old_arr": old_arr,
	}


## 仅从主 content_bundle 经原生 UndoRedo 移除指定类别的引用条目，绝不删除磁盘 .tres 文件。
func remove_content_resource_ref(category: String, direct_index: int, undo_redo: Variant = null) -> Dictionary:
	var chk := precheck_remove_content_resource_ref(category, direct_index)
	if not bool(chk["ok"]):
		return chk
	var bundle := chk["bundle"] as Resource
	var old_arr := chk["old_arr"] as Array
	var removed: Variant = old_arr[direct_index]
	var next_arr := old_arr.duplicate(false)
	next_arr.remove_at(direct_index)
	var used_ur := commit_workbench_edit(undo_redo, bundle, {StringName(category): next_arr}, "从内容束移除资源引用")
	var rpath := resolve_owning_external_path((removed as Resource).resource_path) if removed is Resource else ""
	return {
		"ok": true,
		"removed_path": rpath,
		"undo_recorded": used_ur,
		"message": "已从内容束移除引用（支持 Ctrl+Z 撤销，原磁盘文件保留不变：%s）。" % (rpath if not rpath.is_empty() else "内嵌资源"),
	}


## 只读扫描主 content_bundle 及其递归 included_bundles 子包的四类资源目录（带环路/深度保护，绝不扁平化或修改子包）。
func collect_bundle_content_catalog() -> Dictionary:
	var catalog := {
		"items": [],
		"dialogues": [],
		"quests": [],
		"encounters": [],
	}
	var bundle := get_content_bundle()
	if bundle == null:
		return catalog
	var visited: Dictionary = {}
	_walk_bundle_catalog_readonly(bundle, true, visited, 0, catalog)
	return catalog


func _walk_bundle_catalog_readonly(
	bundle: Resource,
	is_root_bundle: bool,
	visited: Dictionary,
	depth: int,
	catalog: Dictionary
) -> void:
	if bundle == null or depth > ContentBundleResource.MAX_BUNDLE_DEPTH:
		return
	var bid := bundle.get_instance_id()
	if visited.has(bid):
		return
	visited[bid] = true

	var owner_bundle_path := resolve_owning_external_path(bundle.resource_path)
	for cat_name in CONTENT_CATEGORIES:
		var raw_list: Variant = bundle.get(cat_name)
		if not (raw_list is Array):
			continue
		var list_arr := raw_list as Array
		var out_list := catalog[cat_name] as Array
		for i in range(list_arr.size()):
			var entry: Variant = list_arr[i]
			if not (entry is Resource):
				continue
			var res := entry as Resource
			var eid := String(res.get("id")).strip_edges()
			var dname := ""
			if cat_name != "dialogues":
				dname = String(res.get("display_name")).strip_edges()
			var rpath := resolve_owning_external_path(res.resource_path)
			var is_embedded := res.resource_path.strip_edges().is_empty() or res.resource_path.contains("::")
			out_list.append({
				"category": cat_name,
				"id": eid,
				"display_name": dname,
				"resource": res,
				"resource_path": rpath,
				"is_embedded": is_embedded,
				"owner_bundle_path": owner_bundle_path,
				"from_included_bundle": not is_root_bundle,
				"direct_index": i if is_root_bundle else -1,
				"potentially_shared": (not is_embedded) and is_resource_potentially_shared(rpath),
			})

	var raw_inc: Variant = bundle.get("included_bundles")
	if raw_inc is Array:
		for sub in (raw_inc as Array):
			if sub is ContentBundleResource:
				_walk_bundle_catalog_readonly(sub as Resource, false, visited, depth + 1, catalog)


## 可靠发现指定已登记房间内 Entries/* 下的出生点名（活动房间直读活树，否则只读载入后立即释放，绝不猜测不存在的入口）。
func discover_room_entry_ids(room_index: int, edited_scene_root: Node = null) -> PackedStringArray:
	var out: Array[String] = []
	var entries := get_room_entries()
	if not has_project() or room_index < 0 or room_index >= entries.size():
		return PackedStringArray()
	var raw_scene := String(entries[room_index].get("scene_path", "")).strip_edges()
	var norm_scene := resolve_owning_external_path(raw_scene)
	var target_root: Node = null
	var owns_temp := false
	if edited_scene_root != null and is_instance_valid(edited_scene_root):
		if not norm_scene.is_empty() and resolve_owning_external_path(edited_scene_root.scene_file_path) == norm_scene:
			target_root = edited_scene_root
	if target_root == null and not raw_scene.is_empty():
		var abs_s := ProjectSettings.globalize_path(raw_scene) if raw_scene.begins_with("res://") or raw_scene.begins_with("user://") else raw_scene
		if FileAccess.file_exists(abs_s):
			var ps := ResourceLoader.load(raw_scene, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
			if ps is PackedScene:
				target_root = (ps as PackedScene).instantiate()
				owns_temp = target_root != null
	if target_root != null:
		var entries_node := target_root.get_node_or_null("Entries")
		if entries_node != null:
			for ch in entries_node.get_children():
				if ch is Marker2D:
					var nm := String(ch.name).strip_edges()
					if not nm.is_empty() and not out.has(nm):
						out.append(nm)
		if owns_temp:
			target_root.free()
	out.sort()
	return PackedStringArray(out)


static func _build_starter_content_resource(category: String, entry_id: String, display_name: String) -> Resource:
	match category:
		"items":
			var it := ItemResource.new()
			it.set("id", entry_id)
			it.set("display_name", display_name)
			it.set("category", "consumable")
			it.set("description", "")
			return it
		"dialogues":
			var n0 := DialogueNodeResource.new()
			n0.set("node_id", "start")
			n0.set("node_kind", DialogueNodeResource.NodeKind.LINE)
			n0.set("speaker", display_name)
			n0.set("text", "你好。")
			n0.set("next_node_id", "END")
			var dlg := DeclarativeDialogueResource.new()
			dlg.set("id", entry_id)
			var nodes_arr: Array[DialogueNodeResource] = [n0]
			dlg.set("nodes", nodes_arr)
			return dlg
		"quests":
			var q := QuestResource.new()
			q.set("id", entry_id)
			q.set("display_name", display_name)
			q.set("initial_stage", "not_started")
			q.set("stages", PackedStringArray(["not_started", "completed"]))
			return q
		"encounters":
			var local_part := entry_id.get_slice(":", 1)
			var enemy := EnemyResource.new()
			enemy.set("id", "%s_foe" % local_part)
			enemy.set("display_name", "%s 敌人" % display_name)
			enemy.set("max_hp", 12)
			enemy.set("initial_hp", -1)
			enemy.set("atk", 3)
			enemy.set("def", 0)
			enemy.set("exp_reward", 5)
			enemy.set("gold_reward", 3)
			enemy.set("can_spare", true)
			enemy.set("spare_threshold", 1)
			enemy.set("pattern_id", "rain")
			var enc := EncounterResource.new()
			enc.set("id", entry_id)
			enc.set("display_name", display_name)
			enc.set("battle_mode_id", &"")
			var enemies_arr: Array[EnemyResource] = [enemy]
			enc.set("enemies", enemies_arr)
			return enc
	return null


static func _matches_content_category_type(category: String, res: Resource) -> bool:
	match category:
		"items":
			return res is ItemResource
		"dialogues":
			return res is DeclarativeDialogueResource
		"quests":
			return res is QuestResource
		"encounters":
			return res is EncounterResource
	return false


func _append_resource_to_bundle(
	bundle: Resource,
	category: String,
	item: Resource,
	undo_redo: Variant = null,
	action_title: String = "登记内容资源"
) -> Dictionary:
	var raw: Variant = bundle.get(category)
	if not (raw is Array):
		return {"ok": false, "message": "内容束缺少数组字段：%s" % category}
	var src := raw as Array
	var new_path := resolve_owning_external_path(item.resource_path)
	for existing in src:
		if existing == item:
			return {"ok": false, "message": "该资源已在主内容束 %s 列表中，无需重复挂入。" % category}
		if not new_path.is_empty() and existing is Resource and resolve_owning_external_path((existing as Resource).resource_path) == new_path:
			return {"ok": false, "message": "该路径资源已在主内容束 %s 列表中：%s" % [category, new_path]}
	var next_arr := src.duplicate(false)
	next_arr.append(item)
	var used_ur := commit_workbench_edit(undo_redo, bundle, {StringName(category): next_arr}, action_title)
	return {"ok": true, "undo_recorded": used_ur}


static func is_valid_pack_id(pid: String) -> bool:
	if pid.length() < 2 or pid.length() > 48:
		return false
	if pid in ["core", "engine", "builtin", "base", "system"]:
		return false
	var first := pid.unicode_at(0)
	if first < 97 or first > 122:
		return false
	for i in range(1, pid.length()):
		var c := pid.unicode_at(i)
		var ok := (c >= 97 and c <= 122) or (c >= 48 and c <= 57) or c == 95 or c == 45
		if not ok:
			return false
	return true


static func _normalize_res_path(p: String) -> String:
	var s := p.strip_edges().replace("\\", "/")
	if s.is_empty():
		return ""
	if s.begins_with("res://"):
		return "res://" + s.substr(6).simplify_path().trim_prefix("/")
	return s.simplify_path()


static func _parse_semver(text: String) -> PackedInt32Array:
	var parts := text.split(".")
	if parts.size() != 3:
		return PackedInt32Array()
	var nums := PackedInt32Array()
	for part in parts:
		if part.is_empty() or not part.is_valid_int():
			return PackedInt32Array()
		var v := int(part)
		if v < 0:
			return PackedInt32Array()
		nums.append(v)
	return nums


static func _cmp_semver(a: PackedInt32Array, b: PackedInt32Array) -> int:
	for i in range(3):
		if a[i] < b[i]:
			return -1
		if a[i] > b[i]:
			return 1
	return 0
