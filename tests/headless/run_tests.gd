# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends SceneTree
## Starweave 轻量零依赖 GDScript 无头测试运行器。
## 用法：godot --headless --path . --script res://tests/headless/run_tests.gd [-- --filter=<关键词>]

const _TEST_ROOT := "res://tests"


func _initialize() -> void:
	call_deferred("_run_all_tests")


func _run_all_tests() -> void:
	var filter_kw: String = _parse_filter_arg()
	var suite_paths: Array[String] = []
	_discover_test_suites(_TEST_ROOT, suite_paths)
	suite_paths.sort()

	var total_cases: int = 0
	var passed_cases: int = 0
	var failed_cases: int = 0
	var total_assertions: int = 0
	var suite_errors: Array[String] = []

	for suite_path in suite_paths:
		var script_res: Resource = ResourceLoader.load(suite_path)
		if script_res == null or not (script_res is GDScript):
			suite_errors.append("无法加载测试套件：%s" % suite_path)
			failed_cases += 1
			continue

		var gd: GDScript = script_res as GDScript
		var instance: Variant = gd.new()
		if not (instance is StarweaveTestCase):
			suite_errors.append("测试套件未继承 StarweaveTestCase：%s" % suite_path)
			failed_cases += 1
			continue

		var test_obj: StarweaveTestCase = instance as StarweaveTestCase
		var test_methods: Array[String] = _extract_test_methods(test_obj)
		for method_name in test_methods:
			var full_name: String = "%s::%s" % [suite_path, method_name]
			if not filter_kw.is_empty() and not full_name.contains(filter_kw):
				continue

			total_cases += 1
			test_obj.reset_case_state()
			await test_obj.before_each()
			await test_obj.call(method_name)
			await test_obj.after_each()

			total_assertions += test_obj.get_assertion_count()
			if test_obj.has_failures():
				failed_cases += 1
				print("[starweave-test][FAIL] %s" % full_name)
				for failure in test_obj.get_failures():
					print("    - %s" % failure)
			else:
				passed_cases += 1
				print("[starweave-test][PASS] %s (%d 项断言)" % [full_name, test_obj.get_assertion_count()])

	for err_msg in suite_errors:
		push_error("[starweave-test] %s" % err_msg)
		print("[starweave-test][ERROR] %s" % err_msg)

	if total_cases == 0 and suite_errors.is_empty():
		print("[starweave-test][ERROR] 未发现任何可执行的 test_* 用例（filter=%s）。" % filter_kw)
		quit(1)
		return

	print(
		"[starweave-test] 汇总：套件 %d 份，用例 %d 项（通过 %d，失败 %d），累计断言 %d 项。"
		% [suite_paths.size(), total_cases, passed_cases, failed_cases, total_assertions]
	)
	quit(0 if failed_cases == 0 and suite_errors.is_empty() else 1)


func _parse_filter_arg() -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--filter="):
			return arg.substr("--filter=".length()).strip_edges()
	return ""


func _discover_test_suites(dir_path: String, out_paths: Array[String]) -> void:
	var dir: DirAccess = DirAccess.open(dir_path)
	if dir == null:
		return

	dir.list_dir_begin()
	var entry: String = dir.get_next()
	while entry != "":
		if entry == "." or entry == ".." or entry.begins_with("."):
			entry = dir.get_next()
			continue

		var full_path: String = dir_path + "/" + entry
		if dir.current_is_dir():
			if full_path != "res://tests/fixtures" and full_path != "res://tests/tools":
				_discover_test_suites(full_path, out_paths)
		elif entry.begins_with("test_") and entry.ends_with(".gd") and entry != "test_case.gd":
			out_paths.append(full_path)

		entry = dir.get_next()
	dir.list_dir_end()


func _extract_test_methods(test_obj: StarweaveTestCase) -> Array[String]:
	var names: Array[String] = []
	for info in test_obj.get_method_list():
		var mname: String = str(info.get("name", ""))
		var args: Array = info.get("args", [])
		if mname.begins_with("test_") and args.is_empty():
			names.append(mname)
	names.sort()
	return names
