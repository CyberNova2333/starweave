# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends RefCounted
## 沙盒离线「许可与声明」只读正文加载与分页辅助（仅限 samples/sandbox 使用，不进入核心插件包）。
## 依次适配三种环境：
## 1. 洁净插件包工程与正式导出产物（res://addons/starweave/<根级许可文件>）；
## 2. 仓库源码直接运行（res://<根级许可文件>）；
## 3. 沙盒素材声明（res://samples/sandbox/assets/LICENSES/*.txt）与 Godot 运行时原生 Engine 许可 API。

const APP_DISPLAY_NAME := "Starweave Sandbox"
const APP_VERSION := "0.1.0"
const APP_IDENTIFIER := "io.github.cybernova2333.starweave.sandbox"
const SOURCE_REPO_URL := "https://github.com/CyberNova2333/starweave"
const SOURCE_TAG := "v0.1.0"
const DEFAULT_PAGE_CHAR_LIMIT := 3600

const SECTION_TITLES: PackedStringArray = [
	"项目与源码",
	"附加条款",
	"署名与素材",
	"Godot与第三方",
]

const _ROOT_LEGAL_FILES: PackedStringArray = [
	"LICENSE",
	"LICENSE-ADDITIONAL_TERMS-zh-CN.md",
	"LICENSE-ADDITIONAL_TERMS-en.md",
	"ASSETS_LICENSES.md",
	"THIRD_PARTY_NOTICES.md",
]

## 显式列出候选包/导出包（addons/starweave/<name>）与源码仓根目录（res://<name>）的确定路径，
## 遵守 ARCH-001 分层规则，不使用裸目录前缀探测。
const _ROOT_LEGAL_CANDIDATE_PATHS := {
	"LICENSE": [
		"res://addons/starweave/LICENSE",
		"res://LICENSE",
	],
	"LICENSE-ADDITIONAL_TERMS-zh-CN.md": [
		"res://addons/starweave/LICENSE-ADDITIONAL_TERMS-zh-CN.md",
		"res://LICENSE-ADDITIONAL_TERMS-zh-CN.md",
	],
	"LICENSE-ADDITIONAL_TERMS-en.md": [
		"res://addons/starweave/LICENSE-ADDITIONAL_TERMS-en.md",
		"res://LICENSE-ADDITIONAL_TERMS-en.md",
	],
	"ASSETS_LICENSES.md": [
		"res://addons/starweave/ASSETS_LICENSES.md",
		"res://ASSETS_LICENSES.md",
	],
	"THIRD_PARTY_NOTICES.md": [
		"res://addons/starweave/THIRD_PARTY_NOTICES.md",
		"res://THIRD_PARTY_NOTICES.md",
	],
}

const _SANDBOX_ASSET_LICENSE_FILES: PackedStringArray = [
	"res://samples/sandbox/assets/LICENSES/KENNEY_1BIT_PACK_CC0.txt",
	"res://samples/sandbox/assets/LICENSES/KENNEY_MUSIC_JINGLES_CC0.txt",
	"res://samples/sandbox/assets/LICENSES/KENNEY_DIGITAL_AUDIO_CC0.txt",
]

const _ANDROID_TEMPLATE_LICENSE_FILE := "res://samples/sandbox/assets/LICENSES/ANDROID_TEMPLATE_NOTICES.txt"


static func _default_include_android_notices() -> bool:
	return OS.get_name() == "Android"


## 按需构建指定分段的只读分页内容；返回 {title, pages, missing_files, ok}。
static func build_section(
	section_index: int,
	page_char_limit: int = DEFAULT_PAGE_CHAR_LIMIT,
	include_android_template_notices: Variant = null
) -> Dictionary:
	var idx := clampi(section_index, 0, SECTION_TITLES.size() - 1)
	var limit := maxi(800, page_char_limit)
	var need_android := (
		bool(include_android_template_notices)
		if include_android_template_notices != null
		else _default_include_android_notices()
	)
	var missing: PackedStringArray = PackedStringArray()
	var full_text := ""

	match idx:
		0:
			full_text = _build_project_and_source_section(missing)
		1:
			full_text = _build_additional_terms_section(missing)
		2:
			full_text = _build_assets_and_notices_section(missing)
		3:
			full_text = _build_godot_runtime_section(missing, need_android)

	if not missing.is_empty():
		var warn := (
			"[离线材料提示] 以下许可文件在当前运行环境中未能读取：%s。\n"
			+ "对应源码与完整许可文本仍可从 %s（标签 %s）获取。\n\n"
		) % [", ".join(missing), SOURCE_REPO_URL, SOURCE_TAG]
		full_text = warn + full_text

	var pages := paginate_text(full_text, limit)
	if pages.is_empty():
		pages = PackedStringArray(["（暂无可展示内容）"])
	return {
		"index": idx,
		"title": SECTION_TITLES[idx],
		"pages": pages,
		"missing_files": missing,
		"ok": missing.is_empty(),
	}


## 发行与测试用严格离线完整性核查（不以摘要替代缺失原文）。
static func inspect_offline_completeness(
	page_char_limit: int = DEFAULT_PAGE_CHAR_LIMIT,
	include_android_template_notices: Variant = null
) -> Dictionary:
	var need_android := (
		bool(include_android_template_notices)
		if include_android_template_notices != null
		else _default_include_android_notices()
	)
	var missing: PackedStringArray = PackedStringArray()
	var resolved: Dictionary = {}
	for name in _ROOT_LEGAL_FILES:
		var path := resolve_root_legal_path(name)
		if path.is_empty():
			missing.append(name)
		else:
			resolved[name] = path
	for asset_path in _SANDBOX_ASSET_LICENSE_FILES:
		if not _can_read_non_empty(asset_path):
			missing.append(asset_path)
		else:
			resolved[asset_path] = asset_path
	if need_android:
		if not _can_read_non_empty(_ANDROID_TEMPLATE_LICENSE_FILE):
			missing.append(_ANDROID_TEMPLATE_LICENSE_FILE)
		else:
			resolved[_ANDROID_TEMPLATE_LICENSE_FILE] = _ANDROID_TEMPLATE_LICENSE_FILE

	var total_pages := 0
	var section_page_counts: Array[int] = []
	for i in range(SECTION_TITLES.size()):
		var sec := build_section(i, page_char_limit, need_android)
		var pages: PackedStringArray = sec["pages"]
		section_page_counts.append(pages.size())
		total_pages += pages.size()
		for m in sec["missing_files"]:
			if not missing.has(m):
				missing.append(m)

	var godot_mit := Engine.get_license_text()
	var copyright_info := Engine.get_copyright_info()
	var license_info := Engine.get_license_info()
	var ok := (
		missing.is_empty()
		and not godot_mit.strip_edges().is_empty()
		and not copyright_info.is_empty()
		and not license_info.is_empty()
	)
	return {
		"ok": ok,
		"missing_files": missing,
		"resolved_paths": resolved,
		"section_count": SECTION_TITLES.size(),
		"section_page_counts": section_page_counts,
		"total_pages": total_pages,
		"android_template_notices_included": need_android,
		"godot_license_len": godot_mit.length(),
		"godot_copyright_count": copyright_info.size(),
		"godot_third_party_license_count": license_info.size(),
	}


## 查找根级许可与声明：优先插件包/导出包明确路径，回退源码仓根目录。
static func resolve_root_legal_path(filename: String) -> String:
	var candidates: Array = _ROOT_LEGAL_CANDIDATE_PATHS.get(filename, [])
	for p_v in candidates:
		var p := String(p_v)
		if _can_read_non_empty(p):
			return p
	return ""


## 按自然段落与行边界分页，保持全文零丢失且单页字符数受控，避免大段 Label 一次性排版卡顿。
static func paginate_text(text: String, max_chars: int = DEFAULT_PAGE_CHAR_LIMIT) -> PackedStringArray:
	var norm := text.replace("\r\n", "\n").replace("\r", "\n").strip_edges()
	if norm.is_empty():
		return PackedStringArray()
	var limit := maxi(400, max_chars)
	if norm.length() <= limit:
		return PackedStringArray([norm])

	var pages: PackedStringArray = PackedStringArray()
	var paragraphs := norm.split("\n\n", true)
	var current := ""

	for para in paragraphs:
		var candidate := para if current.is_empty() else (current + "\n\n" + para)
		if candidate.length() <= limit:
			current = candidate
			continue

		if not current.is_empty():
			pages.append(current)
			current = ""

		if para.length() <= limit:
			current = para
			continue

		# 单个段落超过单页上限：按行边界拆分，超长单行再按字符安全切分
		var lines := para.split("\n", true)
		for line in lines:
			if line.length() > limit:
				if not current.is_empty():
					pages.append(current)
					current = ""
				var pos := 0
				while pos < line.length():
					var chunk := line.substr(pos, mini(limit, line.length() - pos))
					if pos + chunk.length() < line.length():
						pages.append(chunk)
					else:
						current = chunk
					pos += chunk.length()
				continue

			var line_cand := line if current.is_empty() else (current + "\n" + line)
			if line_cand.length() <= limit:
				current = line_cand
			else:
				if not current.is_empty():
					pages.append(current)
				current = line

	if not current.is_empty():
		pages.append(current)
	return pages


static func _build_project_and_source_section(missing: PackedStringArray) -> String:
	var engine_ver := String(Engine.get_version_info().get("string", "Godot 4.8"))
	var header := (
		"【应用与对应源码说明】\n"
		+ "应用名称：%s（版本 %s）\n"
		+ "应用标识：%s\n"
		+ "宿主引擎：Godot Engine %s\n"
		+ "基础许可：GNU Affero General Public License v3.0（AGPL-3.0-only）\n"
		+ "附加条款：Starweave AGPLv3 附加条款 v1.6.7-r4（见「附加条款」分页）\n"
		+ "对应源码仓库：%s\n"
		+ "发行版本标签：%s（含第一方引擎、示例沙盒源码、无密钥导出脚本 tools/export_sandbox_release.py 及构建说明 samples/sandbox/RELEASE_BUILD.md）\n"
		+ "硬件边界提示：桌面实体手柄与物理 Mac（Apple Silicon / CoreAudio）音频待具备实体硬件后补签；桌面归档顶层亦随附明文 LICENSES/ 目录。\n\n"
		+ "========================================\n"
		+ "GNU AGPL-3.0-only 完整原文（LICENSE）\n"
		+ "========================================\n\n"
	) % [APP_DISPLAY_NAME, APP_VERSION, APP_IDENTIFIER, engine_ver, SOURCE_REPO_URL, SOURCE_TAG]
	var agpl := _read_root_legal_file("LICENSE", missing)
	return header + agpl


static func _build_additional_terms_section(missing: PackedStringArray) -> String:
	var zh := _read_root_legal_file("LICENSE-ADDITIONAL_TERMS-zh-CN.md", missing)
	var en := _read_root_legal_file("LICENSE-ADDITIONAL_TERMS-en.md", missing)
	return (
		"========================================\n"
		+ "AGPLv3 附加条款 v1.6.7-r4 · 简体中文权威正文\n"
		+ "========================================\n\n"
		+ zh
		+ "\n\n========================================\n"
		+ "AGPLv3 Additional Terms v1.6.7-r4 · English Reference Translation\n"
		+ "========================================\n\n"
		+ en
	)


static func _build_assets_and_notices_section(missing: PackedStringArray) -> String:
	var parts: PackedStringArray = PackedStringArray()
	parts.append(
		"========================================\n"
		+ "第三方软件与独立资产快速索引（THIRD_PARTY_NOTICES.md）\n"
		+ "========================================\n\n"
		+ _read_root_legal_file("THIRD_PARTY_NOTICES.md", missing)
	)
	for asset_path in _SANDBOX_ASSET_LICENSE_FILES:
		var fname := asset_path.get_file()
		var body := _read_file_or_record(asset_path, asset_path, missing)
		parts.append(
			"========================================\n"
			+ "沙盒示例资产原始许可（%s）\n" % fname
			+ "========================================\n\n"
			+ body
		)
	parts.append(
		"========================================\n"
		+ "人员署名、AI 工具、代码与资产许可综合清单（ASSETS_LICENSES.md）\n"
		+ "========================================\n\n"
		+ _read_root_legal_file("ASSETS_LICENSES.md", missing)
	)
	return "\n\n".join(parts)


static func _build_godot_runtime_section(missing: PackedStringArray, include_android_template_notices: bool = false) -> String:
	var parts: PackedStringArray = PackedStringArray()
	var engine_ver := String(Engine.get_version_info().get("string", "Godot 4.8"))
	var godot_mit := Engine.get_license_text()
	if godot_mit.strip_edges().is_empty():
		missing.append("Engine.get_license_text()")
	parts.append(
		"========================================\n"
		+ "Godot Engine 运行时许可（%s · MIT License）\n" % engine_ver
		+ "========================================\n\n"
		+ godot_mit
	)

	var copyright_info := Engine.get_copyright_info()
	if copyright_info.is_empty():
		missing.append("Engine.get_copyright_info()")
	var comp_lines: PackedStringArray = PackedStringArray([
		"========================================",
		"当前运行时内嵌第三方组件版权归属（共 %d 项，由当前 Godot 运行时动态提供）" % copyright_info.size(),
		"========================================",
		"",
	])
	for item_v in copyright_info:
		if not (item_v is Dictionary):
			continue
		var item: Dictionary = item_v
		var comp_name := String(item.get("name", ""))
		var item_parts: Array = item.get("parts", [])
		var block := PackedStringArray(["• " + comp_name])
		for part_v in item_parts:
			if not (part_v is Dictionary):
				continue
			var part: Dictionary = part_v
			var lic := String(part.get("license", ""))
			var crs: Array = part.get("copyright", [])
			if not lic.is_empty():
				block.append("  License: " + lic)
			for cr_v in crs:
				block.append("  Copyright: " + String(cr_v))
		comp_lines.append("\n".join(block))
	parts.append("\n\n".join(comp_lines))

	if include_android_template_notices:
		var android_body := _read_file_or_record(
			_ANDROID_TEMPLATE_LICENSE_FILE,
			_ANDROID_TEMPLATE_LICENSE_FILE,
			missing
		)
		parts.append(
			"========================================\n"
			+ "Android 官方导出模板额外运行时组件声明（ANDROID_TEMPLATE_NOTICES.txt）\n"
			+ "========================================\n\n"
			+ android_body
		)

	var license_info := Engine.get_license_info()
	if license_info.is_empty():
		missing.append("Engine.get_license_info()")
	var lic_keys: Array[String] = []
	for k in license_info.keys():
		lic_keys.append(String(k))
	lic_keys.sort()
	var lic_blocks: PackedStringArray = PackedStringArray([
		"========================================",
		"Godot 运行时第三方许可证完整正文（共 %d 份）" % lic_keys.size(),
		"========================================",
	])
	for key in lic_keys:
		lic_blocks.append(
			"-------- %s --------\n%s" % [key, String(license_info.get(key, "")).strip_edges()]
		)
	parts.append("\n\n".join(lic_blocks))
	return "\n\n".join(parts)


static func _read_root_legal_file(filename: String, missing: PackedStringArray) -> String:
	var path := resolve_root_legal_path(filename)
	if path.is_empty():
		if not missing.has(filename):
			missing.append(filename)
		return "（未在当前资源目录找到 %s，请访问 %s 获取完整原文。）" % [filename, SOURCE_REPO_URL]
	return _read_file_or_record(path, filename, missing)


static func _read_file_or_record(path: String, label: String, missing: PackedStringArray) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		if not missing.has(label):
			missing.append(label)
		return "（无法打开 %s，请访问 %s 获取完整原文。）" % [label, SOURCE_REPO_URL]
	var txt := f.get_as_text()
	f.close()
	if txt.strip_edges().is_empty():
		if not missing.has(label):
			missing.append(label)
		return "（%s 内容为空，请访问 %s 获取完整原文。）" % [label, SOURCE_REPO_URL]
	return txt


static func _can_read_non_empty(path: String) -> bool:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var length := f.get_length()
	f.close()
	return length > 0
