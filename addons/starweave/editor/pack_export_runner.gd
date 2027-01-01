# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
@tool
extends RefCounted
## 单次非阻塞无头校验/导出子进程运行器（ADR-0017）：
## - 严格单任务状态机（IDLE / RUNNING_VALIDATE / RUNNING_EXPORT / ABORTING / COMMITTING）；
## - 导出先写独占临时路径（目录或 .zip），子进程成功退出后再经 PackExporter.commit_staged_output() 安全替换最终目标；
## - 中止导出调用 OS.kill() 并等待确认子进程退出后再清理临时产物与报告，绝不损坏原有有效内容包；
## - 插件禁用或退出时调用 shutdown_blocking() 确保不遗留孤儿进程或临时文件。

enum State {
	IDLE = 0,
	RUNNING_VALIDATE = 1,
	RUNNING_EXPORT = 2,
	ABORTING = 3,
	COMMITTING = 4,
}

var _state: State = State.IDLE
var _job_seq: int = 0
var _active_job_id: int = 0
var _active_project_path: String = ""
var _active_started_revision: int = 0
var _active_pid: int = -1
var _active_as_zip: bool = false
var _active_final_path: String = ""
var _active_staging_path: String = ""
var _active_report_path: String = ""
var _started_msec: int = 0
## 可选的测试钩子：允许无头单测覆盖 CLI 脚本路径（例如模拟慢速写入过程测试真写入期间中止）。
var cli_script_override: String = ""
var project_root_override: String = ""


func get_state() -> State:
	return _state


func is_busy() -> bool:
	return _state != State.IDLE


func can_abort() -> bool:
	return _state == State.RUNNING_VALIDATE or _state == State.RUNNING_EXPORT


func get_active_project_path() -> String:
	return _active_project_path


func get_active_pid() -> int:
	return _active_pid


func get_active_staging_path() -> String:
	return _active_staging_path


## 启动非阻塞 --validate-only 完整校验子进程（无需输出路径，不生成内容包产物）。
func start_validate(project_path: String, snapshot_path: String = "", started_revision: int = 0) -> Dictionary:
	if is_busy():
		return {"ok": false, "code": "RUNNER_BUSY", "message": "已有正在执行的检查或导出任务，请等待完成或先中止。"}
	var clean_proj := project_path.strip_edges()
	if clean_proj.is_empty():
		return {"ok": false, "code": "MISSING_PROJECT", "message": "请先选择内容包工程（.tres）。"}

	_job_seq += 1
	var report_path := _make_temp_report_path(_job_seq, "val")
	var args := _build_cli_args(clean_proj, "", false, true, snapshot_path, report_path)
	var pid := OS.create_process(OS.get_executable_path(), args)
	if pid <= 0:
		return {"ok": false, "code": "SPAWN_FAILED", "message": "无法启动独立无头校验子进程。"}

	_state = State.RUNNING_VALIDATE
	_active_job_id = _job_seq
	_active_project_path = clean_proj
	_active_started_revision = started_revision
	_active_pid = pid
	_active_as_zip = false
	_active_final_path = ""
	_active_staging_path = ""
	_active_report_path = report_path
	_started_msec = Time.get_ticks_msec()
	return {"ok": true, "job_id": _active_job_id, "pid": pid}


## 启动非阻塞独立导出子进程（先预检最终目标安全性 -> 写独占临时路径 -> 成功后安全替换）。
func start_export(
	project_path: String,
	final_output_path: String,
	as_zip: bool,
	snapshot_path: String = "",
	started_revision: int = 0
) -> Dictionary:
	if is_busy():
		return {"ok": false, "code": "RUNNER_BUSY", "message": "已有正在执行的检查或导出任务，请等待完成或先中止。"}
	var clean_proj := project_path.strip_edges()
	if clean_proj.is_empty():
		return {"ok": false, "code": "MISSING_PROJECT", "message": "请先选择内容包工程（.tres）。"}

	# 复用 PackExporter 统一目标安全检查与独占临时路径分配（不复制目录/路径保护规则）
	var stage_info := PackExporter.make_staging_output_path(final_output_path, as_zip)
	if not bool(stage_info["ok"]):
		return {
			"ok": false,
			"code": String(stage_info["code"]),
			"message": String(stage_info["message"]),
			"diagnostics": [{
				"severity": "error",
				"code": String(stage_info["code"]),
				"message": String(stage_info["message"]),
				"node_path": "",
				"field": "output_path",
			}],
		}

	var clean_final := String(stage_info["final_path"])
	var staging_path := String(stage_info["staging_path"])

	_job_seq += 1
	var report_path := _make_temp_report_path(_job_seq, "exp")
	var args := _build_cli_args(clean_proj, staging_path, as_zip, false, snapshot_path, report_path)
	var pid := OS.create_process(OS.get_executable_path(), args)
	if pid <= 0:
		return {"ok": false, "code": "SPAWN_FAILED", "message": "无法启动独立无头导出子进程。"}

	_state = State.RUNNING_EXPORT
	_active_job_id = _job_seq
	_active_project_path = clean_proj
	_active_started_revision = started_revision
	_active_pid = pid
	_active_as_zip = as_zip
	_active_final_path = clean_final
	_active_staging_path = staging_path
	_active_report_path = report_path
	_started_msec = Time.get_ticks_msec()
	return {"ok": true, "job_id": _active_job_id, "pid": pid, "staging_path": staging_path, "final_path": clean_final}


## 主动中止正在运行的检查/导出子进程（COMMITTING 态禁止中止以防误判已提交产物；等待确认进程退出后再清临时文件）。
func request_abort() -> bool:
	if not can_abort():
		return false
	if _active_pid > 0:
		if OS.is_process_running(_active_pid):
			var kill_err := OS.kill(_active_pid)
			if kill_err == OK:
				# Godot OS.kill() 在 POSIX 上已同步回收子进程并从内部表移除 PID，置 -1 避免后续重复查询报错
				_active_pid = -1
		else:
			_active_pid = -1
	_state = State.ABORTING
	return true


## 非阻塞轮询子进程状态；任务结束时返回完整结果字典（含 done=true），否则返回 { "done": false }。
func poll() -> Dictionary:
	if _state == State.IDLE or _state == State.COMMITTING:
		return {"done": false, "state": _state}
	if _active_pid > 0 and OS.is_process_running(_active_pid):
		return {"done": false, "state": _state, "elapsed_ms": Time.get_ticks_msec() - _started_msec}

	# 子进程已彻底退出，可以安全读取报告并清理临时文件（无写入竞态）
	var exit_code := OS.get_process_exit_code(_active_pid) if _active_pid > 0 else -1
	var elapsed := Time.get_ticks_msec() - _started_msec
	var job_id := _active_job_id
	var proj_path := _active_project_path
	var started_rev := _active_started_revision
	var was_aborting := (_state == State.ABORTING)
	var was_validate := (_state == State.RUNNING_VALIDATE)
	var as_zip := _active_as_zip
	var final_path := _active_final_path
	var staging_path := _active_staging_path
	var report_path := _active_report_path

	if was_aborting:
		_cleanup_temp_files(staging_path, report_path)
		_reset_to_idle()
		return {
			"done": true,
			"kind": "validate" if final_path.is_empty() else "export",
			"ok": false,
			"aborted": true,
			"job_id": job_id,
			"project_path": proj_path,
			"started_revision": started_rev,
			"output_path": final_path,
			"files": PackedStringArray(),
			"diagnostics": [],
			"elapsed_ms": elapsed,
			"exit_code": exit_code,
			"message": "已中止当前操作并清理临时文件，原有内容包保持不变。",
		}

	var report := _read_and_remove_report(report_path)
	if was_validate:
		_reset_to_idle()
		var ok_val := (exit_code == 0) and bool(report.get("ok", false))
		var diags := _extract_diagnostics(report, ok_val, exit_code)
		var files_arr := PackedStringArray()
		var raw_val_files: Variant = report.get("files", [])
		if raw_val_files is Array:
			for f_item in (raw_val_files as Array):
				files_arr.append(String(f_item))
		return {
			"done": true,
			"kind": "validate",
			"ok": ok_val,
			"aborted": false,
			"job_id": job_id,
			"project_path": proj_path,
			"started_revision": started_rev,
			"output_path": "",
			"files": files_arr,
			"diagnostics": diags,
			"elapsed_ms": elapsed,
			"exit_code": exit_code,
			"message": "完整检查通过（预计导出 %d 个文件）。" % files_arr.size() if ok_val else "完整检查发现问题，请查看诊断列表。",
		}

	# 正式导出：先判断子进程本身是否成功且报告文件清单有效，失败仅清理临时产物（保留旧包）
	var expected_files := PackedStringArray()
	var raw_exp_files: Variant = report.get("files", [])
	if raw_exp_files is Array:
		for f_item in (raw_exp_files as Array):
			expected_files.append(String(f_item))
	var child_ok := (exit_code == 0) and bool(report.get("ok", false)) and expected_files.has("pack.json")
	var diags_exp := _extract_diagnostics(report, child_ok, exit_code)
	if not child_ok:
		PackExporter.cleanup_staging_path(staging_path)
		_reset_to_idle()
		return {
			"done": true,
			"kind": "export",
			"ok": false,
			"aborted": false,
			"job_id": job_id,
			"project_path": proj_path,
			"started_revision": started_rev,
			"output_path": final_path,
			"files": PackedStringArray(),
			"diagnostics": diags_exp,
			"elapsed_ms": elapsed,
			"exit_code": exit_code,
			"message": "导出校验或写入失败，原有内容包未被改动。",
		}

	# 进入 COMMITTING 态安全替换最终目标（含复检安全性、预期文件完整度校验与旧产物备份回滚）
	_state = State.COMMITTING
	var commit_res := PackExporter.commit_staged_output(staging_path, final_path, as_zip, expected_files)
	if not bool(commit_res["ok"]):
		PackExporter.cleanup_staging_path(staging_path)
		diags_exp.append({
			"severity": "error",
			"code": String(commit_res.get("code", "EXPORT_IO_ERROR")),
			"message": String(commit_res.get("message", "替换最终导出产物失败。")),
			"node_path": "",
			"field": "output_path",
		})
		_reset_to_idle()
		return {
			"done": true,
			"kind": "export",
			"ok": false,
			"aborted": false,
			"job_id": job_id,
			"project_path": proj_path,
			"started_revision": started_rev,
			"output_path": final_path,
			"files": PackedStringArray(),
			"diagnostics": diags_exp,
			"elapsed_ms": elapsed,
			"exit_code": exit_code,
			"message": String(commit_res.get("message", "替换最终导出产物失败，原有内容包已保留。")),
		}

	_reset_to_idle()
	return {
		"done": true,
		"kind": "export",
		"ok": true,
		"aborted": false,
		"job_id": job_id,
		"project_path": proj_path,
		"started_revision": started_rev,
		"output_path": String(commit_res.get("output_path", final_path)),
		"files": expected_files,
		"diagnostics": diags_exp,
		"elapsed_ms": elapsed,
		"exit_code": exit_code,
		"message": "导出成功（%d 个文件，耗时 %d ms）：%s" % [expected_files.size(), elapsed, String(commit_res.get("output_path", final_path))],
	}


## 插件禁用或编辑器退出时调用：终止仍在运行的子进程、等待退出并清理临时产物与报告。
func shutdown_blocking(max_wait_msec: int = 2000) -> void:
	if _state == State.IDLE:
		return
	if _active_pid > 0 and OS.is_process_running(_active_pid):
		var kill_err := OS.kill(_active_pid)
		if kill_err == OK:
			_active_pid = -1
		else:
			var deadline := Time.get_ticks_msec() + max_wait_msec
			while OS.is_process_running(_active_pid) and Time.get_ticks_msec() < deadline:
				OS.delay_msec(10)
	_cleanup_temp_files(_active_staging_path, _active_report_path)
	_reset_to_idle()


func _build_cli_args(
	project_path: String,
	output_path: String,
	as_zip: bool,
	validate_only: bool,
	snapshot_path: String,
	report_path: String
) -> PackedStringArray:
	var proj_root := project_root_override if not project_root_override.is_empty() else ProjectSettings.globalize_path("res://")
	var cli_script := cli_script_override if not cli_script_override.is_empty() else PackExporter.get_export_cli_script_path()
	var args: Array[String] = [
		"--headless",
		"--path",
		proj_root,
		"--script",
		cli_script,
		"--",
		"--project=" + project_path,
		"--report=" + report_path,
	]
	if validate_only:
		args.append("--validate-only")
	else:
		args.append("--output=" + output_path)
		if as_zip:
			args.append("--zip")
	var clean_snap := snapshot_path.strip_edges()
	if not clean_snap.is_empty():
		args.append("--snapshot=" + clean_snap)
	return PackedStringArray(args)


func _reset_to_idle() -> void:
	_state = State.IDLE
	_active_job_id = 0
	_active_project_path = ""
	_active_started_revision = 0
	_active_pid = -1
	_active_as_zip = false
	_active_final_path = ""
	_active_staging_path = ""
	_active_report_path = ""
	_started_msec = 0


static func _make_temp_report_path(job_seq: int, tag: String) -> String:
	return OS.get_temp_dir().path_join("pack_wb_%s_%d_%d_%d.json" % [tag, OS.get_process_id(), Time.get_ticks_usec(), job_seq])


static func _cleanup_temp_files(staging_path: String, report_path: String) -> void:
	if not staging_path.is_empty():
		PackExporter.cleanup_staging_path(staging_path)
	if not report_path.is_empty() and FileAccess.file_exists(report_path):
		DirAccess.remove_absolute(report_path)


static func _read_and_remove_report(report_path: String) -> Dictionary:
	if report_path.is_empty() or not FileAccess.file_exists(report_path):
		return {}
	var text := FileAccess.get_file_as_string(report_path)
	DirAccess.remove_absolute(report_path)
	var parser := JSON.new()
	if parser.parse(text) != OK or not (parser.data is Dictionary):
		return {}
	return parser.data as Dictionary


static func _extract_diagnostics(report: Dictionary, ok: bool, exit_code: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var raw: Variant = report.get("diagnostics", [])
	if raw is Array:
		for item in (raw as Array):
			if item is Dictionary:
				out.append((item as Dictionary).duplicate(true))
	if not ok and out.is_empty():
		out.append({
			"severity": "error",
			"code": "CLI_PROCESS_FAILED",
			"message": "独立无头子进程异常退出（退出码 %d），未生成有效诊断报告。" % exit_code,
			"node_path": "",
			"field": "",
		})
	return out
