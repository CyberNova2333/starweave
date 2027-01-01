# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name PackPathResolver
extends RefCounted
## L4 轻量无状态玩家内容包目录发现与排序配置解析辅助（Step 5D 批 2B-2，ADR-0016）。
## - 仅负责从约定目录（默认 user://packs）及可选 pack_order.json 解析有序、安全、规范化的内容包路径列表；
## - 不承担包内容解析、依赖检查、权限授权或运行时装配（均由既有 PackLoader / PackRoomRuntime 承担）；
## - 与存档目录完全独立，绝不通过存档路径隐式开关内容包发现。

const DEFAULT_USER_PACKS_DIR := "user://packs"
const ORDER_FILE_NAME := "pack_order.json"
## 排序文件最大体积（256 KiB，足以容纳上限内全部条目并阻断畸形大文件）。
const MAX_ORDER_FILE_BYTES := 256 * 1024
## 单次启动最大内容包条目数（排序文件与自动发现采用统一配额，防止超量目录扫描）。
const MAX_PACK_ENTRIES := 128

const _ALLOWED_ORDER_KEYS := {
	"enabled": true,
	"schema_version": true,
}


## 解析启动期内容包来源，遵循清晰、无歧义的配置优先级：
## 1) disable_packs == true 或 CLI 传入 --disable-packs -> 停用全部玩家内容包（source="disabled"）；
## 2) explicit_paths 非空（如 pack_paths_override）-> 直接使用显式路径列表（source="explicit_paths"）；
## 3) CLI 传入 --packs-dir=<dir> -> 解析该目录；
## 4) packs_dir 非空 -> 解析该目录；否则解析 DEFAULT_USER_PACKS_DIR（user://packs）。
## 返回 { "ok": bool, "pack_paths": PackedStringArray, "source": String, "resolved_dir": String, "diagnostics": Array[Dictionary] }。
static func resolve_launch_packs(
	explicit_paths: PackedStringArray = PackedStringArray(),
	packs_dir: String = "",
	cli_args: PackedStringArray = PackedStringArray(),
	disable_packs: bool = false
) -> Dictionary:
	if disable_packs:
		return _ok_result(PackedStringArray(), "disabled", "")

	var cli_disable := false
	var cli_dir := ""
	var has_cli_dir := false
	for raw_arg in cli_args:
		var arg := String(raw_arg)
		if arg == "--disable-packs":
			cli_disable = true
		elif arg.begins_with("--packs-dir="):
			cli_dir = arg.substr("--packs-dir=".length())
			has_cli_dir = true
			if cli_dir.strip_edges().is_empty():
				return _fail_result("", [_make_diag(
					"INVALID_CLI_PACKS_DIR",
					"--packs-dir",
					"命令行参数 --packs-dir 不能为空，请提供有效的内容包目录路径。"
				)])
	if cli_disable:
		return _ok_result(PackedStringArray(), "disabled", "")

	if not explicit_paths.is_empty():
		var cleaned := PackedStringArray()
		for i in range(explicit_paths.size()):
			var p := String(explicit_paths[i]).strip_edges()
			if p.is_empty():
				return _fail_result("", [_make_diag(
					"INVALID_EXPLICIT_PACK_PATH",
					"pack_paths[%d]" % i,
					"显式内容包路径第 %d 项为空，请移除空路径或填写有效目录 / .zip 路径。" % (i + 1)
				)])
			cleaned.append(p)
		if cleaned.size() > MAX_PACK_ENTRIES:
			return _fail_result("", [_make_diag(
				"PACK_ENTRY_LIMIT_EXCEEDED",
				"pack_paths",
				"显式配置的内容包数量（%d）超过单次启动上限（%d）。" % [cleaned.size(), MAX_PACK_ENTRIES]
			)])
		return _ok_result(cleaned, "explicit_paths", "")

	var target_dir := cli_dir if has_cli_dir else (packs_dir if not packs_dir.is_empty() else DEFAULT_USER_PACKS_DIR)
	return resolve_from_directory(target_dir)


## 解析指定内容包目录：
## - 目录不存在时正常返回空列表（source="empty"，按纯第一方启动，不主动创建目录）；
## - 存在 pack_order.json 时严格按其 enabled 顺序解析（enabled: [] 表示主动停用全部包；文件损坏或条目缺失一律报错，不静默回退扫描）；
## - 不存在 pack_order.json 时按名称字典序稳定自动发现顶层 .zip 文件与含 pack.json 的直接子目录（跳过隐藏项与符号链接）。
static func resolve_from_directory(packs_dir: String) -> Dictionary:
	var trimmed := packs_dir.strip_edges()
	if trimmed.is_empty() or trimmed != packs_dir or trimmed.to_utf8_buffer().has(0):
		return _fail_result("", [_make_diag(
			"INVALID_PACKS_DIR",
			"packs_dir",
			"内容包目录配置无效（包含空白或非法字符），请检查目录设置。"
		)])

	var abs_dir := _to_absolute_dir(trimmed)
	if abs_dir.is_empty():
		return _fail_result("", [_make_diag(
			"INVALID_PACKS_DIR",
			trimmed.get_file(),
			"无法解析内容包目录路径，请使用 user:// 或有效的本地目录路径。"
		)])

	var dir_label := _safe_dir_label(abs_dir)
	if FileAccess.file_exists(abs_dir) and not DirAccess.dir_exists_absolute(abs_dir):
		return _fail_result(abs_dir, [_make_diag(
			"INVALID_PACKS_DIR",
			dir_label,
			"内容包目录位置（%s）当前是普通文件而非目录，请移除冲突文件后重试。" % dir_label
		)])

	if not DirAccess.dir_exists_absolute(abs_dir):
		return _ok_result(PackedStringArray(), "empty", abs_dir)

	var dir := DirAccess.open(abs_dir)
	if dir == null:
		return _fail_result(abs_dir, [_make_diag(
			"PACKS_DIR_OPEN_FAILED",
			dir_label,
			"无法访问内容包目录（%s），请检查文件系统权限。" % dir_label
		)])

	var order_abs := abs_dir.path_join(ORDER_FILE_NAME)
	var has_order_entry := FileAccess.file_exists(order_abs) or DirAccess.dir_exists_absolute(order_abs) or dir.is_link(ORDER_FILE_NAME)
	if has_order_entry:
		return _resolve_from_order_file(abs_dir, dir, order_abs)
	return _scan_directory_packs(abs_dir, dir)


## 返回面向文档与排障显示的本地内容包目录绝对路径（如 user://packs 对应的系统用户目录）。
static func get_display_packs_dir(packs_dir: String = DEFAULT_USER_PACKS_DIR) -> String:
	var effective := packs_dir if not packs_dir.strip_edges().is_empty() else DEFAULT_USER_PACKS_DIR
	return _to_absolute_dir(effective.strip_edges())


static func _resolve_from_order_file(abs_dir: String, dir: DirAccess, order_abs: String) -> Dictionary:
	if dir.is_link(ORDER_FILE_NAME):
		return _fail_result(abs_dir, [_make_diag(
			"FORBIDDEN_SYMLINK",
			ORDER_FILE_NAME,
			"排序文件 %s 不能是符号链接，请使用普通 UTF-8 JSON 文件。" % ORDER_FILE_NAME
		)])
	if DirAccess.dir_exists_absolute(order_abs):
		return _fail_result(abs_dir, [_make_diag(
			"INVALID_PACK_ORDER_FILE",
			ORDER_FILE_NAME,
			"%s 必须是普通 JSON 文件，不能是目录。" % ORDER_FILE_NAME
		)])

	var f := FileAccess.open(order_abs, FileAccess.READ)
	if f == null:
		return _fail_result(abs_dir, [_make_diag(
			"PACK_ORDER_READ_FAILED",
			ORDER_FILE_NAME,
			"无法读取排序文件 %s，请检查文件权限。" % ORDER_FILE_NAME
		)])
	var flen := f.get_length()
	if flen > MAX_ORDER_FILE_BYTES:
		f.close()
		return _fail_result(abs_dir, [_make_diag(
			"PACK_ORDER_FILE_TOO_LARGE",
			ORDER_FILE_NAME,
			"排序文件 %s 体积超过安全上限（256 KiB）。" % ORDER_FILE_NAME
		)])
	var raw := f.get_buffer(flen)
	var rerr := f.get_error()
	f.close()
	if (rerr != OK and rerr != ERR_FILE_EOF) or raw.size() != flen:
		return _fail_result(abs_dir, [_make_diag(
			"PACK_ORDER_READ_FAILED",
			ORDER_FILE_NAME,
			"读取排序文件 %s 失败。" % ORDER_FILE_NAME
		)])
	if raw.has(0):
		return _fail_result(abs_dir, [_make_diag(
			"INVALID_PACK_ORDER_UTF8",
			ORDER_FILE_NAME,
			"排序文件 %s 包含非法 NUL 字节，请保存为纯 UTF-8 文本。" % ORDER_FILE_NAME
		)])
	var text := raw.get_string_from_utf8()
	if text.to_utf8_buffer() != raw:
		return _fail_result(abs_dir, [_make_diag(
			"INVALID_PACK_ORDER_UTF8",
			ORDER_FILE_NAME,
			"排序文件 %s 不是合法 UTF-8 编码。" % ORDER_FILE_NAME
		)])

	var parser := JSON.new()
	if parser.parse(text) != OK or not (parser.data is Dictionary):
		return _fail_result(abs_dir, [_make_diag(
			"INVALID_PACK_ORDER_JSON",
			ORDER_FILE_NAME,
			"排序文件 %s JSON 语法错误或顶层不是对象，请修正语法（或删除该文件以恢复自动发现）。" % ORDER_FILE_NAME
		)])
	var obj := parser.data as Dictionary
	for k in obj:
		var ks := String(k)
		if not _ALLOWED_ORDER_KEYS.has(ks):
			return _fail_result(abs_dir, [_make_diag(
				"UNKNOWN_PACK_ORDER_KEY",
				ORDER_FILE_NAME,
				"排序文件 %s 包含未知字段 '%s'（仅支持 enabled 与可选 schema_version）。" % [ORDER_FILE_NAME, ks]
			)])
	if obj.has("schema_version"):
		var sv_raw: Variant = obj["schema_version"]
		var sv_ok := (sv_raw is int and int(sv_raw) == 1) or (sv_raw is float and float(sv_raw) == 1.0)
		if not sv_ok:
			return _fail_result(abs_dir, [_make_diag(
				"UNSUPPORTED_PACK_ORDER_SCHEMA",
				ORDER_FILE_NAME,
				"排序文件 %s 的 schema_version 必须为整数 1。" % ORDER_FILE_NAME
			)])
	if not obj.has("enabled") or not (obj["enabled"] is Array):
		return _fail_result(abs_dir, [_make_diag(
			"INVALID_PACK_ORDER_ENABLED",
			ORDER_FILE_NAME,
			"排序文件 %s 必须包含数组字段 enabled（如 {\"enabled\": [\"my_pack.zip\"]}；留空 [] 表示停用全部内容包）。" % ORDER_FILE_NAME
		)])

	var enabled_arr := obj["enabled"] as Array
	if enabled_arr.size() > MAX_PACK_ENTRIES:
		return _fail_result(abs_dir, [_make_diag(
			"PACK_ENTRY_LIMIT_EXCEEDED",
			ORDER_FILE_NAME,
			"排序文件 %s 中启用的条目数（%d）超过单次启动上限（%d）。" % [ORDER_FILE_NAME, enabled_arr.size(), MAX_PACK_ENTRIES]
		)])

	var seen_lower: Dictionary = {}
	var resolved_paths := PackedStringArray()
	var diags: Array[Dictionary] = []

	for idx in range(enabled_arr.size()):
		var item_raw: Variant = enabled_arr[idx]
		if not (item_raw is String):
			diags.append(_make_diag(
				"INVALID_PACK_ORDER_ENTRY",
				ORDER_FILE_NAME,
				"%s 的 enabled[%d] 必须是内容包文件名或目录名字符串。" % [ORDER_FILE_NAME, idx]
			))
			continue
		var entry_name := String(item_raw)
		var name_err := _validate_single_entry_name(entry_name)
		if not name_err.is_empty():
			diags.append(_make_diag("INVALID_PACK_ORDER_ENTRY", entry_name.strip_edges(), name_err))
			continue

		var lowered := entry_name.to_lower()
		if seen_lower.has(lowered):
			diags.append(_make_diag(
				"DUPLICATE_PACK_ORDER_ENTRY",
				entry_name,
				"%s 中重复列出了内容包 '%s'，请删除重复条目。" % [ORDER_FILE_NAME, entry_name]
			))
			continue
		seen_lower[lowered] = true

		if dir.is_link(entry_name):
			diags.append(_make_diag(
				"FORBIDDEN_SYMLINK",
				entry_name,
				"%s 引用的 '%s' 为符号链接，出于安全限制禁止加载。" % [ORDER_FILE_NAME, entry_name]
			))
			continue

		var full_path := abs_dir.path_join(entry_name)
		if DirAccess.dir_exists_absolute(full_path):
			if not FileAccess.file_exists(full_path.path_join("pack.json")):
				diags.append(_make_diag(
					"INVALID_PACK_ORDER_DIR",
					entry_name,
					"%s 引用的目录 '%s' 缺少根目录 pack.json，请确认内容包结构或从 enabled 中移除。" % [ORDER_FILE_NAME, entry_name]
				))
				continue
			resolved_paths.append(full_path)
		elif FileAccess.file_exists(full_path):
			if lowered.ends_with(".pck"):
				diags.append(_make_diag(
					"FORBIDDEN_PCK_ARCHIVE",
					entry_name,
					"%s 引用的 '%s' 为 .pck 包，玩家内容包仅支持纯数据目录或 .zip。" % [ORDER_FILE_NAME, entry_name]
				))
				continue
			if not lowered.ends_with(".zip"):
				diags.append(_make_diag(
					"UNSUPPORTED_PACK_ORDER_ENTRY",
					entry_name,
					"%s 引用的文件 '%s' 不是 .zip 归档，请仅列出 .zip 或内容包目录名。" % [ORDER_FILE_NAME, entry_name]
				))
				continue
			resolved_paths.append(full_path)
		else:
			diags.append(_make_diag(
				"MISSING_ORDERED_PACK",
				entry_name,
				"%s 中启用的内容包 '%s' 不存在（可能已被删除或重命名），请放回该内容包或从 enabled 列表中移除。" % [ORDER_FILE_NAME, entry_name]
			))

	if not diags.is_empty():
		return _fail_result(abs_dir, diags)
	return _ok_result(resolved_paths, "order_file", abs_dir)


static func _scan_directory_packs(abs_dir: String, dir: DirAccess) -> Dictionary:
	dir.include_navigational = false
	dir.include_hidden = false
	if dir.list_dir_begin() != OK:
		return _fail_result(abs_dir, [_make_diag(
			"PACKS_DIR_OPEN_FAILED",
			_safe_dir_label(abs_dir),
			"枚举内容包目录失败，请检查权限。"
		)])

	var candidates: Array[String] = []
	while true:
		var name := dir.get_next()
		if name.is_empty():
			break
		if dir.is_link(name):
			continue
		var full := abs_dir.path_join(name)
		if DirAccess.dir_exists_absolute(full):
			if FileAccess.file_exists(full.path_join("pack.json")):
				candidates.append(name)
		elif FileAccess.file_exists(full):
			if name.to_lower().ends_with(".zip"):
				candidates.append(name)
	dir.list_dir_end()

	candidates.sort()
	if candidates.size() > MAX_PACK_ENTRIES:
		return _fail_result(abs_dir, [_make_diag(
			"PACK_ENTRY_LIMIT_EXCEEDED",
			_safe_dir_label(abs_dir),
			"自动发现的内容包数量（%d）超过单次启动上限（%d），请减少包数量或通过 %s 精选启用列表。" % [candidates.size(), MAX_PACK_ENTRIES, ORDER_FILE_NAME]
		)])

	var out := PackedStringArray()
	for name in candidates:
		out.append(abs_dir.path_join(name))
	var src := "dir_scan" if not out.is_empty() else "empty"
	return _ok_result(out, src, abs_dir)


static func _validate_single_entry_name(entry_name: String) -> String:
	if entry_name.is_empty() or entry_name.strip_edges() != entry_name:
		return "%s 条目不能为空或包含首尾空白。" % ORDER_FILE_NAME
	if entry_name == "." or entry_name == ".." or entry_name.begins_with("."):
		return "%s 条目 '%s' 禁止使用相对跳段或隐藏名称。" % [ORDER_FILE_NAME, entry_name]
	if entry_name.contains("/") or entry_name.contains("\\") or entry_name.contains(":"):
		return "%s 条目 '%s' 必须是目录内单层文件名或目录名，禁止包含路径分隔符或协议前缀。" % [ORDER_FILE_NAME, entry_name]
	if entry_name.to_lower() == ORDER_FILE_NAME:
		return "%s 不能引用自身。" % ORDER_FILE_NAME
	for i in range(entry_name.length()):
		var ch := entry_name.unicode_at(i)
		if ch < 32 or ch == 127:
			return "%s 条目包含控制字符。" % ORDER_FILE_NAME
	return ""


static func _to_absolute_dir(path: String) -> String:
	if path.begins_with("user://") or path.begins_with("res://"):
		return ProjectSettings.globalize_path(path)
	if path.is_absolute_path():
		return path
	return ""


static func _safe_dir_label(abs_dir: String) -> String:
	var norm := abs_dir.replace("\\", "/")
	while norm.ends_with("/") and norm.length() > 1:
		norm = norm.left(norm.length() - 1)
	var base := norm.get_file()
	return base if not base.is_empty() else "packs"


static func _make_diag(code: String, source_label: String, message: String) -> Dictionary:
	return {
		"code": code,
		"pack_id": "",
		"source_label": source_label,
		"message": message,
	}


static func _ok_result(paths: PackedStringArray, source: String, resolved_dir: String) -> Dictionary:
	return {
		"ok": true,
		"pack_paths": paths,
		"source": source,
		"resolved_dir": resolved_dir,
		"diagnostics": [],
	}


static func _fail_result(resolved_dir: String, diagnostics: Array[Dictionary]) -> Dictionary:
	return {
		"ok": false,
		"pack_paths": PackedStringArray(),
		"source": "error",
		"resolved_dir": resolved_dir,
		"diagnostics": diagnostics,
	}
