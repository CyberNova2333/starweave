# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends RefCounted
## 玩家包只读源抽象：统一支持目录直读与 .zip 只读归档。
## 解压前通过纯字节解析 ZIP EOCD 与 Central Directory 拦截 ZIP 炸弹、ZIP64、加密条目、符号链接与路径穿越。

const SOURCE_KIND_DIRECTORY := &"directory"
const SOURCE_KIND_ZIP := &"zip"

const MAX_DIR_DEPTH := 16
const MAX_PACK_ENTRIES := 2048
const MAX_SINGLE_FILE_BYTES := 4 * 1024 * 1024
const MAX_PACK_TOTAL_BYTES := 32 * 1024 * 1024
const MAX_ZIP_ARCHIVE_BYTES := 32 * 1024 * 1024

const _SIG_EOCD := 0x06054b50
const _SIG_ZIP64_LOCATOR := 0x07064b50
const _SIG_CD_HEADER := 0x02014b50
const _SIG_LOCAL_HEADER := 0x04034b50

var source_kind: StringName = &""
var source_label: String = ""
var _files_bytes: Dictionary = {}
var _sorted_paths: PackedStringArray = PackedStringArray()
var _sha256_cache: Dictionary = {}


static func open_path(path: String) -> Dictionary:
	var trimmed := path.strip_edges()
	if trimmed.is_empty():
		return _fail("INVALID_SOURCE_PATH", "内容包路径为空。")
	if trimmed.to_utf8_buffer().has(0):
		return _fail("INVALID_SOURCE_PATH", "内容包路径包含 NUL 字节。")

	var lower := trimmed.to_lower()
	var safe_label := _safe_label_from_path(trimmed)
	if lower.ends_with(".pck"):
		return _fail("FORBIDDEN_PCK_ARCHIVE", "严禁通过 .pck 装载外部内容包，请使用目录或 .zip 纯数据包。", safe_label)

	if DirAccess.dir_exists_absolute(trimmed):
		return _load_from_directory(trimmed)
	if FileAccess.file_exists(trimmed):
		if not lower.ends_with(".zip"):
			return _fail("UNSUPPORTED_PACK_SOURCE", "文件内容包仅支持 .zip 只读归档：%s" % safe_label, safe_label)
		return _load_from_zip(trimmed)
	return _fail("PACK_SOURCE_NOT_FOUND", "内容包路径不存在：%s" % safe_label, safe_label)


func has_file(rel_path: String) -> bool:
	return _files_bytes.has(rel_path)


func get_file_size(rel_path: String) -> int:
	if not _files_bytes.has(rel_path):
		return -1
	return (_files_bytes[rel_path] as PackedByteArray).size()


func get_file_sha256(rel_path: String) -> String:
	if not _files_bytes.has(rel_path):
		return ""
	if _sha256_cache.has(rel_path):
		return String(_sha256_cache[rel_path])
	var raw: PackedByteArray = _files_bytes[rel_path]
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	if not raw.is_empty():
		h.update(raw)
	var digest := h.finish().hex_encode()
	_sha256_cache[rel_path] = digest
	return digest


func read_bytes(rel_path: String) -> PackedByteArray:
	if not _files_bytes.has(rel_path):
		return PackedByteArray()
	return (_files_bytes[rel_path] as PackedByteArray).duplicate()


## 严格 UTF-8 读取：拒绝含 NUL 字节或非法 UTF-8 编码序列的文件，杜绝解析截断与哈希漂移。
func read_utf8(rel_path: String) -> Dictionary:
	if not _files_bytes.has(rel_path):
		return {"ok": false, "text": "", "error": ERR_FILE_NOT_FOUND}
	var raw: PackedByteArray = _files_bytes[rel_path]
	var decoded := decode_strict_utf8(raw)
	if not bool(decoded.get("ok", false)):
		return {"ok": false, "text": "", "error": ERR_FILE_CORRUPT}
	return {"ok": true, "text": String(decoded["text"]), "error": OK}


func list_files() -> PackedStringArray:
	return _sorted_paths.duplicate()


func compute_content_sha256() -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	var header := ("pack_v1:" + str(_sorted_paths.size()) + "\n").to_utf8_buffer()
	ctx.update(header)
	for rel_path in _sorted_paths:
		var raw: PackedByteArray = _files_bytes[rel_path]
		var entry_meta := ("%d:%s:%d\n" % [rel_path.to_utf8_buffer().size(), rel_path, raw.size()]).to_utf8_buffer()
		ctx.update(entry_meta)
		if not raw.is_empty():
			ctx.update(raw)
	return ctx.finish().hex_encode()


static func decode_strict_utf8(raw: PackedByteArray) -> Dictionary:
	if raw.has(0):
		return {"ok": false, "text": ""}
	var text := raw.get_string_from_utf8()
	if text.to_utf8_buffer() != raw:
		return {"ok": false, "text": ""}
	return {"ok": true, "text": text}


static func validate_relative_path(raw_path: String) -> Dictionary:
	if raw_path.is_empty():
		return {"ok": false, "reason": "包内相对路径为空。"}
	if raw_path.contains("\\") or raw_path.contains(":"):
		return {"ok": false, "reason": "包内路径禁止包含反斜杠或冒号：%s" % raw_path}
	if raw_path.begins_with("/") or raw_path.ends_with("/") or raw_path.contains("//"):
		return {"ok": false, "reason": "包内文件路径格式非法：%s" % raw_path}
	for idx in range(raw_path.length()):
		var ch := raw_path.unicode_at(idx)
		if ch < 32 or ch == 127:
			return {"ok": false, "reason": "包内路径包含控制字符：%s" % raw_path}
	var segments := raw_path.split("/")
	if segments.size() > MAX_DIR_DEPTH + 1:
		return {"ok": false, "reason": "包内路径目录深度超过安全上限（%d 层）：%s" % [MAX_DIR_DEPTH, raw_path]}
	for seg in segments:
		if seg.is_empty() or seg == "." or seg == "..":
			return {"ok": false, "reason": "包内路径存在越权跳段：%s" % raw_path}
	return {"ok": true, "normalized": raw_path}


static func _load_from_directory(root_dir: String) -> Dictionary:
	var src := new()
	src.source_kind = SOURCE_KIND_DIRECTORY
	src.source_label = _safe_label_from_path(root_dir)
	if src.source_label.is_empty():
		src.source_label = "directory"

	# 统计文件与子目录总条目数，拦截海量空目录 DoS
	var counters: Array[int] = [0, 0] # [total_bytes, total_entries]
	var lower_seen: Dictionary = {}
	var err_dict := _walk_dir(root_dir, "", 0, src._files_bytes, lower_seen, counters)
	if not err_dict.is_empty():
		return err_dict

	var paths: Array[String] = []
	for k in src._files_bytes:
		paths.append(String(k))
	paths.sort()
	src._sorted_paths = PackedStringArray(paths)
	return {"ok": true, "source": src}


static func _walk_dir(
	abs_dir: String,
	rel_prefix: String,
	depth: int,
	files_out: Dictionary,
	lower_seen: Dictionary,
	counters: Array[int]
) -> Dictionary:
	if depth > MAX_DIR_DEPTH:
		return _fail("PACK_DEPTH_EXCEEDED", "内容包目录嵌套超过安全上限（%d 层）。" % MAX_DIR_DEPTH)

	var dir := DirAccess.open(abs_dir)
	if dir == null:
		return _fail("PACK_IO_ERROR", "无法打开内容包目录：%s" % rel_prefix)
	dir.include_navigational = false
	dir.include_hidden = true

	var list_err := dir.list_dir_begin()
	if list_err != OK:
		return _fail("PACK_IO_ERROR", "枚举内容包目录失败：%s" % rel_prefix)

	var entries: Array[String] = []
	while true:
		var name := dir.get_next()
		if name.is_empty():
			break
		counters[1] += 1
		if counters[1] > MAX_PACK_ENTRIES:
			dir.list_dir_end()
			return _fail("PACK_FILE_LIMIT_EXCEEDED", "内容包条目总数（含目录）超过安全上限（%d）。" % MAX_PACK_ENTRIES)
		entries.append(name)
	dir.list_dir_end()
	entries.sort()

	for name in entries:

		var rel_path := name if rel_prefix.is_empty() else (rel_prefix + "/" + name)
		var check := validate_relative_path(rel_path)
		if not bool(check.get("ok", false)):
			return _fail("INVALID_ENTRY_PATH", String(check.get("reason", "非法路径")))

		var full_path := abs_dir.path_join(name)
		if dir.is_link(name):
			return _fail("FORBIDDEN_SYMLINK", "内容包目录禁止包含符号链接：%s" % rel_path)

		var lowered := rel_path.to_lower()
		if lower_seen.has(lowered):
			return _fail("CASE_COLLISION_PATH", "内容包内存在大小写冲突路径：%s" % rel_path)
		lower_seen[lowered] = true

		if DirAccess.dir_exists_absolute(full_path):
			var sub_err := _walk_dir(full_path, rel_path, depth + 1, files_out, lower_seen, counters)
			if not sub_err.is_empty():
				return sub_err
			continue

		var f := FileAccess.open(full_path, FileAccess.READ)
		if f == null:
			return _fail("PACK_IO_ERROR", "无法读取包内文件：%s" % rel_path)
		var f_len := f.get_length()
		if f_len > MAX_SINGLE_FILE_BYTES:
			f.close()
			return _fail("PACK_FILE_TOO_LARGE", "包内单个文件超过大小上限：%s" % rel_path)
		counters[0] += f_len
		if counters[0] > MAX_PACK_TOTAL_BYTES:
			f.close()
			return _fail("PACK_TOTAL_SIZE_EXCEEDED", "内容包累计体积超过安全上限。")
		var bytes := f.get_buffer(f_len)
		var read_err := f.get_error()
		f.close()
		if (read_err != OK and read_err != ERR_FILE_EOF) or bytes.size() != f_len:
			return _fail("PACK_IO_ERROR", "包内文件读取长度异常：%s" % rel_path)
		files_out[rel_path] = bytes

	return {}


static func _load_from_zip(zip_path: String) -> Dictionary:
	# 阶段 1：解压前纯字节预审 ZIP 中央目录，彻底杜绝 ZIP 炸弹 OOM、加密条目、ZIP64、符号链接与空目录 DoS
	var precheck := _prescan_zip_central_directory(zip_path)
	if not bool(precheck.get("ok", false)):
		return precheck
	var expected_files: Dictionary = precheck["files"]

	# 阶段 2：在已确认解压上限安全的前提下使用 ZIPReader 读取并核验每份文件解压后的精确长度
	var reader := ZIPReader.new()
	var open_err := reader.open(zip_path)
	if open_err != OK:
		return _fail("INVALID_ZIP_ARCHIVE", ".zip 内容包无法解析或已损坏（错误码 %d）。" % open_err)

	var src := new()
	src.source_kind = SOURCE_KIND_ZIP
	src.source_label = zip_path.get_file()

	var reader_entries := reader.get_files()
	var seen_in_reader: Dictionary = {}
	var total_bytes := 0
	var file_paths: Array[String] = []

	for raw_entry in reader_entries:
		if raw_entry.ends_with("/"):
			continue
		if not expected_files.has(raw_entry) or seen_in_reader.has(raw_entry):
			reader.close()
			return _fail("INVALID_ZIP_ARCHIVE", ".zip 目录结构与中央目录不一致：%s" % raw_entry)
		seen_in_reader[raw_entry] = true

		var meta: Dictionary = expected_files[raw_entry]
		var expected_size := int(meta["uncomp_size"])
		var bytes := reader.read_file(raw_entry, true)
		if bytes.size() != expected_size or bytes.size() > MAX_SINGLE_FILE_BYTES:
			reader.close()
			return _fail("CORRUPTED_ZIP_ENTRY", ".zip 条目解压尺寸与声明不符或已损坏：%s" % raw_entry)
		total_bytes += bytes.size()
		if total_bytes > MAX_PACK_TOTAL_BYTES:
			reader.close()
			return _fail("PACK_TOTAL_SIZE_EXCEEDED", ".zip 解压总体积超过安全上限。")

		src._files_bytes[raw_entry] = bytes
		file_paths.append(raw_entry)

	reader.close()
	if seen_in_reader.size() != expected_files.size():
		return _fail("INVALID_ZIP_ARCHIVE", ".zip 条目数量与中央目录不匹配。")

	file_paths.sort()
	src._sorted_paths = PackedStringArray(file_paths)
	return {"ok": true, "source": src}


static func _prescan_zip_central_directory(zip_path: String) -> Dictionary:
	var f := FileAccess.open(zip_path, FileAccess.READ)
	if f == null:
		return _fail("PACK_IO_ERROR", "无法打开 .zip 内容包：%s" % zip_path.get_file())
	var archive_size := f.get_length()
	if archive_size < 22:
		f.close()
		return _fail("INVALID_ZIP_ARCHIVE", ".zip 内容包过短或已损坏。")
	if archive_size > MAX_ZIP_ARCHIVE_BYTES:
		f.close()
		return _fail("PACK_ARCHIVE_TOO_LARGE", ".zip 内容包体积超过安全上限。")

	var tail_len := mini(archive_size, 65557)
	var tail_start := archive_size - tail_len
	f.seek(tail_start)
	var tail := f.get_buffer(tail_len)
	if tail.size() != tail_len:
		f.close()
		return _fail("PACK_IO_ERROR", "读取 .zip 尾部记录失败。")

	# 严格匹配 minizip 行为：从文件尾逆向定位最后一个 EOCD 签名并立即停止，禁止跳过 comment 走私回退
	var eocd_rel := -1
	for i in range(tail.size() - 4, -1, -1):
		if _u32(tail, i) == _SIG_EOCD:
			eocd_rel = i
			break
	if eocd_rel == -1 or eocd_rel > tail.size() - 22:
		f.close()
		return _fail("INVALID_ZIP_ARCHIVE", "未找到合法 .zip EOCD 目录尾。")
	var comment_len_eocd := _u16(tail, eocd_rel + 20)
	if eocd_rel + 22 + comment_len_eocd != tail.size():
		f.close()
		return _fail("INVALID_ZIP_ARCHIVE", ".zip EOCD 注释长度与文件尾不匹配（禁止注释区走私）。")

	var eocd_abs := tail_start + eocd_rel
	if eocd_abs >= 20:
		f.seek(eocd_abs - 20)
		var loc_sig_buf := f.get_buffer(4)
		if loc_sig_buf.size() == 4 and _u32(loc_sig_buf, 0) == _SIG_ZIP64_LOCATOR:
			f.close()
			return _fail("UNSUPPORTED_ZIP64", "内容包不支持 ZIP64 归档格式。")

	var disk_num := _u16(tail, eocd_rel + 4)
	var cd_disk := _u16(tail, eocd_rel + 6)
	var entries_on_disk := _u16(tail, eocd_rel + 8)
	var total_entries := _u16(tail, eocd_rel + 10)
	var cd_size := _u32(tail, eocd_rel + 12)
	var cd_offset := _u32(tail, eocd_rel + 16)

	if disk_num != 0 or cd_disk != 0 or entries_on_disk != total_entries:
		f.close()
		return _fail("INVALID_ZIP_ARCHIVE", "内容包不支持分卷 .zip 归档。")
	if total_entries == 0xFFFF or cd_size == 0xFFFFFFFF or cd_offset == 0xFFFFFFFF:
		f.close()
		return _fail("UNSUPPORTED_ZIP64", "内容包不支持 ZIP64 归档格式。")
	if total_entries > MAX_PACK_ENTRIES:
		f.close()
		return _fail("PACK_FILE_LIMIT_EXCEEDED", ".zip 条目总数（含目录）超过安全上限（%d）。" % MAX_PACK_ENTRIES)
	# 强制 cd_offset + cd_size == eocd_abs，锁定 minizip 的 byte_before_the_zipfile == 0，杜绝 SFX 偏移双解析绕过
	if cd_offset + cd_size != eocd_abs:
		f.close()
		return _fail("INVALID_ZIP_ARCHIVE", ".zip 中央目录偏移与 EOCD 不连续（禁止前缀偏移归档）。")

	f.seek(cd_offset)
	var cd := f.get_buffer(cd_size)
	if cd.size() != cd_size:
		f.close()
		return _fail("PACK_IO_ERROR", "读取 .zip 中央目录失败。")

	var pos := 0
	var total_uncomp := 0
	var file_lower_set: Dictionary = {}
	var dir_canonical_by_lower: Dictionary = {}
	var explicit_dir_seen: Dictionary = {}
	var expected_files: Dictionary = {}
	var local_spans: Array[Vector2i] = []

	for _idx in range(total_entries):
		if pos + 46 > cd.size() or _u32(cd, pos) != _SIG_CD_HEADER:
			f.close()
			return _fail("INVALID_ZIP_ARCHIVE", ".zip 中央目录头损坏。")
		var version_made_by := _u16(cd, pos + 4)
		var flags := _u16(cd, pos + 8)
		var method := _u16(cd, pos + 10)
		var cd_crc := _u32(cd, pos + 16)
		var comp_size := _u32(cd, pos + 20)
		var uncomp_size := _u32(cd, pos + 24)
		var name_len := _u16(cd, pos + 28)
		var extra_len := _u16(cd, pos + 30)
		var comment_len := _u16(cd, pos + 32)
		var ext_attrs := _u32(cd, pos + 38)
		var local_offset := _u32(cd, pos + 42)

		if (flags & 0x2041) != 0:
			f.close()
			return _fail("ENCRYPTED_ZIP_ENTRY", ".zip 内容包禁止包含加密或隐藏头条目。")
		if method != 0 and method != 8:
			f.close()
			return _fail("UNSUPPORTED_ZIP_COMPRESSION", ".zip 内容包仅支持 STORE(0) 与 DEFLATE(8) 压缩。")
		if comp_size == 0xFFFFFFFF or uncomp_size == 0xFFFFFFFF or local_offset == 0xFFFFFFFF:
			f.close()
			return _fail("UNSUPPORTED_ZIP64", "内容包不支持 ZIP64 条目。")

		var host_os := (version_made_by >> 8) & 0xFF
		if host_os == 3 or host_os == 19:
			var unix_ftype := (ext_attrs >> 16) & 0xF000
			if unix_ftype == 0xA000:
				f.close()
				return _fail("FORBIDDEN_SYMLINK", ".zip 内容包禁止包含 UNIX/macOS 符号链接条目。")

		var end_pos := pos + 46 + name_len + extra_len + comment_len
		if end_pos > cd.size():
			f.close()
			return _fail("INVALID_ZIP_ARCHIVE", ".zip 中央目录条目长度越界。")

		# 扫描 CD extra 字段：校验每块边界并拦截 ZIP64 扩展块（tag 0x0001）
		var ep := pos + 46 + name_len
		var extra_end := ep + extra_len
		while ep < extra_end:
			if ep + 4 > extra_end:
				f.close()
				return _fail("INVALID_ZIP_ARCHIVE", ".zip 中央目录扩展头截断。")
			var tag := _u16(cd, ep)
			var sz := _u16(cd, ep + 2)
			if ep + 4 + sz > extra_end:
				f.close()
				return _fail("INVALID_ZIP_ARCHIVE", ".zip 中央目录扩展块长度越界。")
			if tag == 0x0001:
				f.close()
				return _fail("UNSUPPORTED_ZIP64", "内容包不支持 ZIP64 扩展条目。")
			ep += 4 + sz

		var name_bytes := cd.slice(pos + 46, pos + 46 + name_len)
		var name_decoded := decode_strict_utf8(name_bytes)
		if not bool(name_decoded.get("ok", false)):
			f.close()
			return _fail("INVALID_ENTRY_PATH", ".zip 条目文件名包含非法 UTF-8 或 NUL 字节。")
		var raw_entry := String(name_decoded["text"])

		# 核验对应的本地文件头签名、加密位、Data Descriptor 对齐、CRC/尺寸、压缩方式、文件名与 extra 块
		if local_offset + 30 > cd_offset:
			f.close()
			return _fail("INVALID_ZIP_ARCHIVE", ".zip 本地文件头偏移越界。")
		f.seek(local_offset)
		var lhdr := f.get_buffer(30)
		if lhdr.size() != 30 or _u32(lhdr, 0) != _SIG_LOCAL_HEADER:
			f.close()
			return _fail("INVALID_ZIP_ARCHIVE", ".zip 本地文件头签名无效。")
		var lh_flags := _u16(lhdr, 6)
		var lh_method := _u16(lhdr, 8)
		var lh_crc := _u32(lhdr, 14)
		var lh_comp_size := _u32(lhdr, 18)
		var lh_uncomp_size := _u32(lhdr, 22)
		var lh_name_len := _u16(lhdr, 26)
		var lh_extra_len := _u16(lhdr, 28)
		if (lh_flags & 0x2041) != 0:
			f.close()
			return _fail("ENCRYPTED_ZIP_ENTRY", ".zip 内容包禁止包含加密或隐藏头条目。")
		if lh_method != method:
			f.close()
			return _fail("INVALID_ZIP_ARCHIVE", ".zip 本地文件头压缩方式与中央目录不一致：%s" % raw_entry)
		if (lh_flags & 0x0008) != (flags & 0x0008):
			f.close()
			return _fail("INVALID_ZIP_ARCHIVE", ".zip 本地文件头与中央目录 Data Descriptor 标志不一致：%s" % raw_entry)
		var data_end := local_offset + 30 + lh_name_len + lh_extra_len + comp_size
		if data_end > cd_offset:
			f.close()
			return _fail("INVALID_ZIP_ARCHIVE", ".zip 本地文件数据区间越界：%s" % raw_entry)
		var dd_len := 0
		if (lh_flags & 0x0008) == 0:
			if lh_crc != cd_crc or lh_comp_size != comp_size or lh_uncomp_size != uncomp_size:
				f.close()
				return _fail("INVALID_ZIP_ARCHIVE", ".zip 本地文件头 CRC/尺寸与中央目录不一致：%s" % raw_entry)
		else:
			if lh_crc != 0 or lh_comp_size != 0 or lh_uncomp_size != 0:
				f.close()
				return _fail("INVALID_ZIP_ARCHIVE", ".zip Data Descriptor 模式下本地文件头 CRC/尺寸须为 0：%s" % raw_entry)
			var dd_avail := cd_offset - data_end
			if dd_avail < 12:
				f.close()
				return _fail("INVALID_ZIP_ARCHIVE", ".zip 缺少合法 Data Descriptor：%s" % raw_entry)
			f.seek(data_end)
			var dd := f.get_buffer(mini(16, dd_avail))
			var dd_ok := false
			if dd.size() >= 16 and _u32(dd, 0) == 0x08074b50:
				if _u32(dd, 4) == cd_crc and _u32(dd, 8) == comp_size and _u32(dd, 12) == uncomp_size:
					dd_ok = true
					dd_len = 16
			if not dd_ok and dd.size() >= 12:
				if _u32(dd, 0) == cd_crc and _u32(dd, 4) == comp_size and _u32(dd, 8) == uncomp_size:
					dd_ok = true
					dd_len = 12
			if not dd_ok:
				f.close()
				return _fail("INVALID_ZIP_ARCHIVE", ".zip Data Descriptor 校验与中央目录不匹配：%s" % raw_entry)
			f.seek(local_offset + 30)

		local_spans.append(Vector2i(local_offset, data_end + dd_len))

		var lh_var := f.get_buffer(lh_name_len + lh_extra_len)
		if lh_var.size() != lh_name_len + lh_extra_len:
			f.close()
			return _fail("PACK_IO_ERROR", "读取 .zip 本地文件头扩展区失败。")
		if lh_name_len != name_len or lh_var.slice(0, lh_name_len) != name_bytes:
			f.close()
			return _fail("INVALID_ZIP_ARCHIVE", ".zip 本地文件名与中央目录不一致：%s" % raw_entry)
		var lep := lh_name_len
		var lextra_end := lh_name_len + lh_extra_len
		while lep < lextra_end:
			if lep + 4 > lextra_end:
				f.close()
				return _fail("INVALID_ZIP_ARCHIVE", ".zip 本地文件扩展头截断。")
			var ltag := _u16(lh_var, lep)
			var lsz := _u16(lh_var, lep + 2)
			if lep + 4 + lsz > lextra_end:
				f.close()
				return _fail("INVALID_ZIP_ARCHIVE", ".zip 本地文件扩展块长度越界。")
			if ltag == 0x0001:
				f.close()
				return _fail("UNSUPPORTED_ZIP64", "内容包不支持 ZIP64 本地扩展条目。")
			lep += 4 + lsz

		if raw_entry.ends_with("/"):
			var trimmed_dir := raw_entry.trim_suffix("/")
			if trimmed_dir.is_empty():
				f.close()
				return _fail("INVALID_ENTRY_PATH", ".zip 禁止包含根目录条目 '/'。")
			var dir_check := validate_relative_path(trimmed_dir)
			if not bool(dir_check.get("ok", false)):
				f.close()
				return _fail("INVALID_ENTRY_PATH", String(dir_check.get("reason", "非法目录路径")))
			if trimmed_dir.split("/").size() > MAX_DIR_DEPTH:
				f.close()
				return _fail("PACK_DEPTH_EXCEEDED", ".zip 目录深度超过安全上限（%d 层）：%s" % [MAX_DIR_DEPTH, raw_entry])
			var dir_lower := trimmed_dir.to_lower()
			if explicit_dir_seen.has(dir_lower):
				f.close()
				return _fail("CASE_COLLISION_PATH", ".zip 存在重复或大小写冲突的目录条目：%s" % raw_entry)
			explicit_dir_seen[dir_lower] = true
			var dir_reg_err := _register_zip_dir_chain(trimmed_dir, dir_canonical_by_lower, file_lower_set)
			if not dir_reg_err.is_empty():
				f.close()
				return dir_reg_err
			if not _verify_empty_zip_payload(f, method, cd_crc, comp_size, uncomp_size):
				f.close()
				return _fail("INVALID_ZIP_ARCHIVE", ".zip 目录条目载荷、CRC 或空 DEFLATE 流非法：%s" % raw_entry)
			pos = end_pos
			continue

		var check := validate_relative_path(raw_entry)
		if not bool(check.get("ok", false)):
			f.close()
			return _fail("INVALID_ENTRY_PATH", String(check.get("reason", "非法文件路径")))

		var lowered := raw_entry.to_lower()
		if file_lower_set.has(lowered) or dir_canonical_by_lower.has(lowered):
			f.close()
			return _fail("CASE_COLLISION_PATH", ".zip 内容包存在重复、大小写冲突或文件/目录同名路径：%s" % raw_entry)
		if raw_entry.contains("/"):
			var parent_err := _register_zip_dir_chain(raw_entry.get_base_dir(), dir_canonical_by_lower, file_lower_set)
			if not parent_err.is_empty():
				f.close()
				return parent_err
		file_lower_set[lowered] = true

		if uncomp_size > MAX_SINGLE_FILE_BYTES:
			f.close()
			return _fail("PACK_FILE_TOO_LARGE", ".zip 单文件声明解压尺寸超过安全上限：%s" % raw_entry)
		if method == 0 and comp_size != uncomp_size:
			f.close()
			return _fail("CORRUPTED_ZIP_ENTRY", ".zip STORE 条目压缩与未压缩尺寸不一致：%s" % raw_entry)
		if uncomp_size == 0 and not _verify_empty_zip_payload(f, method, cd_crc, comp_size, uncomp_size):
			f.close()
			return _fail("CORRUPTED_ZIP_ENTRY", ".zip 0 字节文件条目 CRC 或空 DEFLATE 流非法：%s" % raw_entry)
		total_uncomp += uncomp_size
		if total_uncomp > MAX_PACK_TOTAL_BYTES:
			f.close()
			return _fail("PACK_TOTAL_SIZE_EXCEEDED", ".zip 累计声明解压体积超过安全上限（疑似 ZIP 炸弹）。")

		expected_files[raw_entry] = {
			"uncomp_size": uncomp_size,
			"comp_size": comp_size,
			"method": method,
		}
		pos = end_pos

	f.close()
	if pos != cd.size():
		return _fail("INVALID_ZIP_ARCHIVE", ".zip 中央目录存在尾随畸形字节。")

	# 校验全部本地条目占用字节区间 [local_offset, data_end + dd_len) 互不重叠，从根源封死重叠解压 CPU 放大炸弹
	local_spans.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return a.x < b.x if a.x != b.x else a.y < b.y
	)
	for i in range(1, local_spans.size()):
		if local_spans[i].x < local_spans[i - 1].y:
			return _fail("INVALID_ZIP_ARCHIVE", ".zip 本地文件条目字节区间存在重叠（禁止重叠解压放大归档）。")

	return {"ok": true, "files": expected_files}


## 统一校验目录条目与 0 字节文件条目的空载荷：
## STORE 要求 0 字节；DEFLATE 要求 2..16 字节并执行 RFC 1951 逐块位级空流验证，彻底杜绝损坏/非空流/尾随垃圾走私。
static func _verify_empty_zip_payload(
	f: FileAccess,
	method: int,
	cd_crc: int,
	comp_size: int,
	uncomp_size: int
) -> bool:
	if uncomp_size != 0 or cd_crc != 0:
		return false
	if method == 0:
		return comp_size == 0
	if method == 8:
		if comp_size < 2 or comp_size > 16:
			return false
		# 此时文件游标位于刚读完 lh_var 后的压缩载荷起点
		var raw := f.get_buffer(comp_size)
		if raw.size() != comp_size:
			return false
		return _is_valid_empty_deflate_stream(raw)
	return false


## 严格按 RFC 1951 位级解析 raw DEFLATE 空输出流（仅允许 0 输出的 BTYPE=00 存储空块与 BTYPE=01 固定 Huffman EOB 块，
## 强制到达 BFINAL=1 且末字节之外无任何多余字节、末字节剩余填充位全为 0）。
static func _is_valid_empty_deflate_stream(raw: PackedByteArray) -> bool:
	var total_bits := raw.size() * 8
	var bit_pos := 0
	var bfinal := 0
	var blocks := 0

	while bfinal == 0:
		blocks += 1
		if blocks > 16 or bit_pos + 3 > total_bits:
			return false
		bfinal = _read_deflate_bits(raw, bit_pos, 1)
		var btype := _read_deflate_bits(raw, bit_pos + 1, 2)
		bit_pos += 3

		if btype == 0:
			# BTYPE=00 存储块：对齐到下一字节边界（要求对齐跳过位全为 0），随后 LEN=0x0000 且 NLEN=0xFFFF
			var pad := (8 - (bit_pos & 7)) & 7
			if pad > 0:
				if _read_deflate_bits(raw, bit_pos, pad) != 0:
					return false
				bit_pos += pad
			if bit_pos + 32 > total_bits:
				return false
			var byte_off := bit_pos >> 3
			var block_len := _u16(raw, byte_off)
			var block_nlen := _u16(raw, byte_off + 2)
			if block_len != 0 or block_nlen != 0xFFFF:
				return false
			bit_pos += 32
		elif btype == 1:
			# BTYPE=01 固定 Huffman：空块唯一合法符号为 7 位 0000000（EOB = 256）
			if bit_pos + 7 > total_bits:
				return false
			if _read_deflate_bits(raw, bit_pos, 7) != 0:
				return false
			bit_pos += 7
		else:
			# 0 字节空流拒绝 BTYPE=10（无必要动态树）与保留类型 BTYPE=11
			return false

	# 仅允许当前末字节的 0..7 位零填充，禁止任何尾随多余字节
	var used_bytes := (bit_pos + 7) >> 3
	if used_bytes != raw.size():
		return false
	var rem_bits := used_bytes * 8 - bit_pos
	if rem_bits > 0 and _read_deflate_bits(raw, bit_pos, rem_bits) != 0:
		return false
	return true


static func _read_deflate_bits(buf: PackedByteArray, bit_offset: int, count: int) -> int:
	var val := 0
	for i in range(count):
		var cur := bit_offset + i
		var bit := (int(buf[cur >> 3]) >> (cur & 7)) & 1
		val |= (bit << i)
	return val


static func _register_zip_dir_chain(
	dir_path: String,
	dir_canonical_by_lower: Dictionary,
	file_lower_set: Dictionary
) -> Dictionary:
	var cur := ""
	for seg in dir_path.split("/"):
		cur = seg if cur.is_empty() else (cur + "/" + seg)
		var lowered := cur.to_lower()
		if file_lower_set.has(lowered):
			return _fail("CASE_COLLISION_PATH", ".zip 目录路径与既有文件冲突：%s" % cur)
		if dir_canonical_by_lower.has(lowered):
			if String(dir_canonical_by_lower[lowered]) != cur:
				return _fail("CASE_COLLISION_PATH", ".zip 父目录存在大小写冲突：%s 与 %s" % [String(dir_canonical_by_lower[lowered]), cur])
		else:
			dir_canonical_by_lower[lowered] = cur
	return {}


static func _u16(buf: PackedByteArray, offset: int) -> int:
	return int(buf[offset]) | (int(buf[offset + 1]) << 8)


static func _u32(buf: PackedByteArray, offset: int) -> int:
	return (
		int(buf[offset])
		| (int(buf[offset + 1]) << 8)
		| (int(buf[offset + 2]) << 16)
		| (int(buf[offset + 3]) << 24)
	)


static func _safe_label_from_path(raw_path: String) -> String:
	var norm := raw_path.strip_edges().replace("\\", "/")
	while norm.ends_with("/") and norm.length() > 1:
		norm = norm.left(norm.length() - 1)
	var base := norm.get_file()
	return base if not base.is_empty() else norm


static func _fail(code: String, message: String, label: String = "") -> Dictionary:
	var diag: Dictionary = {
		"code": code,
		"pack_id": "",
		"message": message,
	}
	if not label.is_empty():
		diag["source_label"] = label
	return {
		"ok": false,
		"diagnostic": diag,
	}
