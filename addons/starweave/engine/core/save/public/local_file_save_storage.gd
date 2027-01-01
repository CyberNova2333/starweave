# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name LocalFileSaveStorage
extends SaveStorageContract
## 默认纯 GDScript 本地文件存档后端。
## 所有键严格经 is_safe_key 与逐段符号链接校验；临时文件使用 ~tmp~ 隔离命名空间并采用 flush + 原子重命名替换。

const MAX_READ_BYTES := 16 * 1024 * 1024
const MAX_LIST_DEPTH := 8
const _TMP_TAG := "~tmp~"

static var _nonce: int = 0

var _base_dir: String = ""


func _init(base_directory: String) -> void:
	var cleaned := base_directory.strip_edges().replace("\\", "/")
	# 仅保留 Godot 4.8 唯一合法的可写虚拟用户目录根 "user://"（精确区分大小写）
	while cleaned.ends_with("/") and cleaned != "user://":
		cleaned = cleaned.left(-1)
	if not _is_valid_base_dir(cleaned):
		_base_dir = ""
		return
	_base_dir = cleaned


static func _is_valid_base_dir(cleaned: String) -> bool:
	if cleaned.is_empty() or cleaned.to_utf8_buffer().has(0):
		return false
	# 拒绝任意以冒号开头或结尾的畸形/裸根路径（":", ":/", "://", "C:", "1:", "user:", "123:" 等）
	if cleaned.begins_with(":") or cleaned.ends_with(":"):
		return false

	var tail := cleaned
	var allow_empty_tail := false

	var scheme_idx := cleaned.find("://")
	if scheme_idx != -1:
		if scheme_idx == 1:
			# 形态 "<单字母>://<子路径>"（如归一化后的 C://saves）视为 Windows 盘符路径，强制子路径非空
			if not _is_ascii_letter(cleaned.unicode_at(0)):
				return false
			tail = cleaned.substr(4)
			allow_empty_tail = false
		else:
			# Godot 4.8 仅对精确小写的 "user://" 映射可写用户数据目录（res:// 导出构建只读，其余协议均回退为字面量相对路径）
			var scheme := cleaned.substr(0, scheme_idx)
			if scheme != "user":
				return false
			tail = cleaned.substr(scheme_idx + 3)
			allow_empty_tail = true
	elif cleaned.length() >= 2 and cleaned.unicode_at(1) == 58:
		# 第 2 字符为冒号（非 ://）：仅允许 Windows 绝对盘符路径 "<ASCII字母>:/<非空子路径>"，拒绝 "C:saves" / "1:/..."
		if not _is_ascii_letter(cleaned.unicode_at(0)):
			return false
		if cleaned.length() < 4 or cleaned.unicode_at(2) != 47:
			return false
		tail = cleaned.substr(3)
		allow_empty_tail = false
	elif cleaned.contains(":"):
		# 拒绝单斜杠伪协议头（如 "user:/saves"、"123:/a"）及其他含冒号畸形根路径
		return false
	elif cleaned.begins_with("//"):
		# 拒绝 UNC 网络共享路径（//server/share、\\server\share）与 Windows 设备命名空间（\\?\...）
		return false
	elif cleaned.begins_with("/"):
		tail = cleaned.substr(1)
		allow_empty_tail = false
	else:
		# 严格白名单：仅允许 user://、POSIX 绝对路径与 Windows 绝对盘符路径，拒绝落入不可预测 CWD 的裸相对路径
		return false

	# 校验剥离根前缀后的全部路径段：禁止 "." / ".." / "..."、段首尾空白（含纯空白）、尾随点与冒号，
	# 同时允许合法前导点（如 .local）与段内空格（如 Users/John Doe/Saves）
	var has_valid_segment := false
	for seg in tail.split("/"):
		if seg.is_empty():
			continue
		if seg.strip_edges() != seg or seg.ends_with(".") or seg.contains(":"):
			return false
		has_valid_segment = true

	if not has_valid_segment and not allow_empty_tail:
		return false
	return true


static func _is_ascii_letter(c: int) -> bool:
	return (c >= 65 and c <= 90) or (c >= 97 and c <= 122)


func is_configured() -> bool:
	return not _base_dir.is_empty() and not _base_dir.to_utf8_buffer().has(0)


func read_bytes(key: String) -> Dictionary:
	if not is_configured() or not SaveStorageContract.is_safe_key(key):
		return {"error": ERR_INVALID_PARAMETER, "bytes": PackedByteArray()}
	if _has_symlink_in_key_path(key):
		return {"error": ERR_UNAUTHORIZED, "bytes": PackedByteArray()}
	var full_path := _resolve_path(key)
	if not FileAccess.file_exists(full_path):
		return {"error": ERR_FILE_NOT_FOUND, "bytes": PackedByteArray()}
	var f := FileAccess.open(full_path, FileAccess.READ)
	if f == null:
		return {"error": FileAccess.get_open_error(), "bytes": PackedByteArray()}
	var f_len := f.get_length()
	if f_len > MAX_READ_BYTES:
		f.close()
		return {"error": ERR_FILE_CORRUPT, "bytes": PackedByteArray()}
	var buf := f.get_buffer(f_len)
	var read_err := f.get_error()
	f.close()
	if (read_err != OK and read_err != ERR_FILE_EOF) or buf.size() != f_len:
		return {"error": ERR_FILE_CANT_READ, "bytes": PackedByteArray()}
	return {"error": OK, "bytes": buf}


func write_bytes_atomic(key: String, data: PackedByteArray) -> Error:
	if not is_configured() or not SaveStorageContract.is_safe_key(key):
		return ERR_INVALID_PARAMETER
	if data.size() > MAX_READ_BYTES:
		return ERR_OUT_OF_MEMORY
	if _has_symlink_in_key_path(key):
		return ERR_UNAUTHORIZED

	var target_path := _resolve_path(key)
	var parent_dir := target_path.get_base_dir()
	var mk_err := DirAccess.make_dir_recursive_absolute(parent_dir)
	if mk_err != OK:
		return mk_err
	if _has_symlink_in_key_path(key):
		return ERR_UNAUTHORIZED

	_nonce += 1
	var tmp_path := "%s%s%d~%d~%d" % [target_path, _TMP_TAG, OS.get_process_id(), Time.get_ticks_usec(), _nonce]
	var f := FileAccess.open(tmp_path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	if not data.is_empty():
		f.store_buffer(data)
	f.flush()
	var write_err := f.get_error()
	var written_len := f.get_length()
	f.close()
	if write_err != OK or written_len != data.size():
		DirAccess.remove_absolute(tmp_path)
		return ERR_FILE_CANT_WRITE

	var ren_err := DirAccess.rename_absolute(tmp_path, target_path)
	if ren_err != OK:
		DirAccess.remove_absolute(tmp_path)
		return ren_err
	return OK


func exists(key: String) -> bool:
	if not is_configured() or not SaveStorageContract.is_safe_key(key):
		return false
	if _has_symlink_in_key_path(key):
		return false
	return FileAccess.file_exists(_resolve_path(key))


func remove(key: String) -> Error:
	if not is_configured() or not SaveStorageContract.is_safe_key(key):
		return ERR_INVALID_PARAMETER
	if _has_symlink_in_key_path(key):
		return ERR_UNAUTHORIZED
	var target_path := _resolve_path(key)
	if not FileAccess.file_exists(target_path):
		return ERR_DOES_NOT_EXIST
	return DirAccess.remove_absolute(target_path)


func list_keys(prefix: String = "") -> PackedStringArray:
	if not is_configured() or not DirAccess.dir_exists_absolute(_base_dir):
		return PackedStringArray()
	var found: Array[String] = []
	_walk_keys(_base_dir, "", 0, prefix, found)
	found.sort()
	return PackedStringArray(found)


func _resolve_path(key: String) -> String:
	return _base_dir.path_join(key)


## 逐段检查 _base_dir 之下每个路径段（含目录与最终文件）是否为符号链接，防止子目录 symlink 逃逸。
func _has_symlink_in_key_path(key: String) -> bool:
	var cur_dir := _base_dir
	for seg in key.split("/"):
		if not DirAccess.dir_exists_absolute(cur_dir):
			return false
		var d := DirAccess.open(cur_dir)
		if d == null:
			return true
		if d.is_link(seg):
			return true
		cur_dir = cur_dir.path_join(seg)
	return false


func _walk_keys(abs_dir: String, rel_prefix: String, depth: int, filter_prefix: String, out: Array[String]) -> void:
	if depth > MAX_LIST_DEPTH:
		return
	var dir := DirAccess.open(abs_dir)
	if dir == null:
		return
	dir.include_navigational = false
	dir.include_hidden = false
	if dir.list_dir_begin() != OK:
		return
	while true:
		var name := dir.get_next()
		if name.is_empty():
			break
		if dir.is_link(name):
			continue
		var rel := name if rel_prefix.is_empty() else (rel_prefix + "/" + name)
		var full := abs_dir.path_join(name)
		if DirAccess.dir_exists_absolute(full):
			_walk_keys(full, rel, depth + 1, filter_prefix, out)
		else:
			if name.contains(_TMP_TAG):
				continue
			if not SaveStorageContract.is_safe_key(rel):
				continue
			if filter_prefix.is_empty() or rel.begins_with(filter_prefix):
				out.append(rel)
	dir.list_dir_end()
