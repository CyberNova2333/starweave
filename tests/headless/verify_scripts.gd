# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends SceneTree
## Tier 2 全量第一方 GDScript 无头编译与加载校验入口。
## 通过单进程遍历仓库内所有第一方 .gd 脚本并加载编译，捕获未被场景引用的孤立脚本错误。


func _initialize() -> void:
	var scripts: Array[String] = []
	_collect_first_party_scripts("res://", scripts)
	scripts.sort()

	var loaded_refs: Array[Resource] = []
	var failures: Array[String] = []
	for path in scripts:
		if path == "res://tests/headless/verify_scripts.gd":
			continue
		var res: Resource = ResourceLoader.load(path)
		if res == null:
			failures.append("加载失败：%s" % path)
			continue
		loaded_refs.append(res)
		if not (res is GDScript):
			failures.append("资源类型非 GDScript：%s" % path)
			continue
		var gd: GDScript = res as GDScript
		if not gd.can_instantiate():
			failures.append("脚本编译或实例化校验失败：%s" % path)

	print("[verify_scripts] 已校验 %d 份第一方 GDScript，失败 %d 份。" % [loaded_refs.size(), failures.size()])
	for msg in failures:
		push_error("[verify_scripts] %s" % msg)
		print("[verify_scripts][ERROR] %s" % msg)

	quit(0 if failures.is_empty() else 1)


func _collect_first_party_scripts(dir_path: String, out_scripts: Array[String]) -> void:
	var dir: DirAccess = DirAccess.open(dir_path)
	if dir == null:
		return

	dir.list_dir_begin()
	var entry: String = dir.get_next()
	while entry != "":
		if entry == "." or entry == ".." or entry.begins_with("."):
			entry = dir.get_next()
			continue

		var full_path: String = dir_path + entry if dir_path.ends_with("/") else dir_path + "/" + entry
		if dir.current_is_dir():
			if not _is_skipped_dir(full_path):
				_collect_first_party_scripts(full_path, out_scripts)
		elif entry.ends_with(".gd"):
			out_scripts.append(full_path)

		entry = dir.get_next()
	dir.list_dir_end()


func _is_skipped_dir(res_dir: String) -> bool:
	if res_dir == "res://tests/fixtures" or res_dir == "res://tests/tools":
		return true
	if res_dir.begins_with("res://addons/"):
		var rest: String = res_dir.substr("res://addons/".length())
		var addon_name: String = rest.split("/")[0]
		return addon_name != "starweave"
	return false
