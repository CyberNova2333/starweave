# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends SceneTree
## 单次独立无头玩家内容包导出命令行入口（供图形编辑器子进程或脚本调用，ADR-0015）。
## 用法：
##   godot --headless --path <proj> --script res://addons/starweave/packs/internal/export_cli.gd -- \
##     --project=res://my_pack.tres [--output=/abs/out_dir_or_zip] [--zip] [--validate-only] [--snapshot=/abs/snapshot.json] [--report=/abs/report.json]


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var project_path := ""
	var output_path := ""
	var snapshot_path := ""
	var report_path := ""
	var as_zip := false
	var validate_only := false

	for arg in args:
		if arg.begins_with("--project="):
			project_path = arg.substr("--project=".length())
		elif arg.begins_with("--output="):
			output_path = arg.substr("--output=".length())
		elif arg.begins_with("--snapshot="):
			snapshot_path = arg.substr("--snapshot=".length())
		elif arg.begins_with("--report="):
			report_path = arg.substr("--report=".length())
		elif arg == "--zip":
			as_zip = true
		elif arg == "--validate-only":
			validate_only = true

	if project_path.is_empty() or (not validate_only and output_path.is_empty()):
		_finish_report(report_path, {
			"ok": false,
			"validate_only": validate_only,
			"output_path": output_path,
			"files": [],
			"diagnostics": [{"severity": "error", "code": "CLI_MISSING_ARGS", "message": "缺少必填参数 --project（非只检查模式下还需提供 --output）。", "node_path": "", "field": ""}],
		}, 1)
		return

	var proj_res := ResourceLoader.load(project_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if proj_res == null or not (proj_res is PackProjectResource):
		_finish_report(report_path, {
			"ok": false,
			"output_path": output_path,
			"files": [],
			"diagnostics": [{"severity": "error", "code": "CLI_LOAD_PROJECT_FAILED", "message": "无法加载 PackProjectResource：%s" % project_path, "node_path": "", "field": ""}],
		}, 2)
		return

	var snapshot: PackCapabilityManifest = null
	if not snapshot_path.is_empty():
		var abs_snap := ProjectSettings.globalize_path(snapshot_path) if snapshot_path.begins_with("res://") or snapshot_path.begins_with("user://") else snapshot_path
		if not FileAccess.file_exists(abs_snap):
			_finish_report(report_path, {
				"ok": false,
				"output_path": output_path,
				"files": [],
				"diagnostics": [{"severity": "error", "code": "CLI_MISSING_SNAPSHOT", "message": "能力快照文件不存在：%s" % snapshot_path, "node_path": "", "field": ""}],
			}, 2)
			return
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(abs_snap))
		if not (parsed is Dictionary):
			_finish_report(report_path, {
				"ok": false,
				"output_path": output_path,
				"files": [],
				"diagnostics": [{"severity": "error", "code": "CLI_INVALID_SNAPSHOT", "message": "能力快照 JSON 解析失败：%s" % snapshot_path, "node_path": "", "field": ""}],
			}, 2)
			return
		snapshot = PackCapabilityManifest.from_creator_snapshot(parsed as Dictionary)
		if snapshot == null:
			_finish_report(report_path, {
				"ok": false,
				"output_path": output_path,
				"files": [],
				"diagnostics": [{"severity": "error", "code": "CLI_INVALID_SNAPSHOT", "message": "能力快照内容缺少必填字段或类型非法：%s" % snapshot_path, "node_path": "", "field": ""}],
			}, 2)
			return

	if validate_only:
		var val_res := PackExporter.validate_project(proj_res as PackProjectResource, snapshot)
		var val_out := {
			"ok": bool(val_res["ok"]),
			"validate_only": true,
			"output_path": "",
			"files": Array(val_res["files"] as PackedStringArray),
			"diagnostics": val_res["diagnostics"],
		}
		_finish_report(report_path, val_out, 0 if bool(val_res["ok"]) else 2)
		return

	var result: Dictionary = (
		PackExporter.export_pack_to_zip(proj_res as PackProjectResource, output_path, snapshot)
		if as_zip
		else PackExporter.export_pack_to_directory(proj_res as PackProjectResource, output_path, snapshot)
	)
	var out_dict := {
		"ok": bool(result["ok"]),
		"validate_only": false,
		"output_path": String(result["output_path"]),
		"files": Array(result["files"] as PackedStringArray),
		"diagnostics": result["diagnostics"],
	}
	_finish_report(report_path, out_dict, 0 if bool(result["ok"]) else 2)


func _finish_report(report_path: String, report: Dictionary, exit_code: int) -> void:
	var json_text := JSON.stringify(report)
	var final_exit := exit_code
	if not report_path.is_empty():
		var abs_rep := ProjectSettings.globalize_path(report_path) if report_path.begins_with("res://") or report_path.begins_with("user://") else report_path
		var base := abs_rep.get_base_dir()
		if not base.is_empty():
			DirAccess.make_dir_recursive_absolute(base)
		var f := FileAccess.open(abs_rep, FileAccess.WRITE)
		if f == null:
			final_exit = 2 if final_exit == 0 else final_exit
		else:
			var ok_write := f.store_string(json_text)
			f.flush()
			var io_err := f.get_error()
			f.close()
			if not ok_write or io_err != OK or FileAccess.get_file_as_string(abs_rep) != json_text:
				final_exit = 2 if final_exit == 0 else final_exit
	print("[PACK_EXPORT_REPORT] " + json_text)
	quit(final_exit)
