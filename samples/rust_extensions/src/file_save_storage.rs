// SPDX-License-Identifier: AGPL-3.0-only
// 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
// LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。

//! L0 `SaveStorageContract` 跨语言样例实现（ADR-0019）。
//! 严格仅实现五个存储契约接口（`read_bytes`、`write_bytes_atomic`、`exists`、`remove`、`list_keys`）
//! 及必要的文件原子写入、键安全与符号链接防护；存档信封、版本迁移、备份策略与内容包兼容均由既有 L1 `SaveRepository` 负责。

use std::fs::{self, File, OpenOptions};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

use godot::classes::ProjectSettings;
use godot::global::Error;
use godot::prelude::*;

const MAX_KEY_LENGTH: usize = 128;
const MAX_READ_BYTES: usize = 16 * 1024 * 1024;
const MAX_LIST_DEPTH: usize = 8;
const TMP_TAG: &str = "~tmp~";

const WINDOWS_RESERVED_NAMES: &[&str] = &[
    "CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8",
    "COM9", "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9",
];

static TMP_NONCE: AtomicU64 = AtomicU64::new(1);

#[derive(GodotClass)]
#[class(init, base = RefCounted)]
pub struct RustFileSaveStorage {
    base: Base<RefCounted>,
    #[init(val = None)]
    root_dir: Option<PathBuf>,
    #[init(val = 0)]
    read_count: i64,
    #[init(val = 0)]
    write_count: i64,
    #[init(val = 0)]
    exists_count: i64,
    #[init(val = 0)]
    remove_count: i64,
    #[init(val = 0)]
    list_count: i64,
}

#[godot_api]
impl RustFileSaveStorage {
    /// 配置本地存储根目录（支持 Godot `user://` 路径、POSIX 绝对路径与 Windows 绝对盘符路径，语义对齐 `LocalFileSaveStorage`）。
    #[func]
    fn configure_root_dir(&mut self, base_directory: GString) -> Error {
        let raw = base_directory.to_string();
        let mut cleaned = raw.trim().replace('\\', "/");
        while cleaned.ends_with('/') && cleaned != "user://" {
            cleaned.pop();
        }
        if !is_valid_base_dir(&cleaned) {
            self.root_dir = None;
            return Error::ERR_INVALID_PARAMETER;
        }
        let resolved = if cleaned.starts_with("user://") {
            let g_path = ProjectSettings::singleton().globalize_path(&cleaned);
            PathBuf::from(strip_non_root_trailing_slashes(&g_path.to_string()))
        } else {
            PathBuf::from(strip_non_root_trailing_slashes(&cleaned))
        };
        if resolved.as_os_str().is_empty() {
            self.root_dir = None;
            return Error::ERR_INVALID_PARAMETER;
        }
        self.root_dir = Some(resolved);
        Error::OK
    }

    #[func]
    fn is_configured(&self) -> bool {
        self.root_dir.is_some()
    }

    /// 契约接口 1：按键读取完整字节，返回 `{"error": Error, "bytes": PackedByteArray}`。
    #[func]
    fn read_bytes(&mut self, key: GString) -> VarDictionary {
        self.read_count = self.read_count.saturating_add(1);
        let key_str = key.to_string();
        let Some(root) = self.root_dir.as_deref() else {
            return make_read_result(Error::ERR_INVALID_PARAMETER, &[]);
        };
        if !is_safe_key(&key_str) {
            return make_read_result(Error::ERR_INVALID_PARAMETER, &[]);
        }
        if has_symlink_in_key_path(root, &key_str) {
            return make_read_result(Error::ERR_UNAUTHORIZED, &[]);
        }
        let target = resolve_key_path(root, &key_str);
        let meta = match fs::symlink_metadata(&target) {
            Ok(m) => m,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
                return make_read_result(Error::ERR_FILE_NOT_FOUND, &[]);
            }
            Err(_) => return make_read_result(Error::ERR_FILE_CANT_OPEN, &[]),
        };
        if meta.file_type().is_symlink() {
            return make_read_result(Error::ERR_UNAUTHORIZED, &[]);
        }
        if !meta.is_file() {
            return make_read_result(Error::ERR_FILE_NOT_FOUND, &[]);
        }
        if meta.len() > MAX_READ_BYTES as u64 {
            return make_read_result(Error::ERR_FILE_CORRUPT, &[]);
        }
        let file = match File::open(&target) {
            Ok(f) => f,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
                return make_read_result(Error::ERR_FILE_NOT_FOUND, &[]);
            }
            Err(_) => return make_read_result(Error::ERR_FILE_CANT_OPEN, &[]),
        };
        let open_meta = match file.metadata() {
            Ok(m) => m,
            Err(_) => return make_read_result(Error::ERR_FILE_CANT_READ, &[]),
        };
        if !open_meta.is_file() {
            return make_read_result(Error::ERR_FILE_NOT_FOUND, &[]);
        }
        if open_meta.len() > MAX_READ_BYTES as u64 {
            return make_read_result(Error::ERR_FILE_CORRUPT, &[]);
        }
        let mut buf = Vec::new();
        match file.take((MAX_READ_BYTES as u64) + 1).read_to_end(&mut buf) {
            Ok(_) => {
                if buf.len() > MAX_READ_BYTES {
                    make_read_result(Error::ERR_FILE_CORRUPT, &[])
                } else {
                    make_read_result(Error::OK, &buf)
                }
            }
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
                make_read_result(Error::ERR_FILE_NOT_FOUND, &[])
            }
            Err(_) => make_read_result(Error::ERR_FILE_CANT_READ, &[]),
        }
    }

    /// 契约接口 2：通过同目录临时文件 + 落盘同步 + 原子重命名写入字节，失败时保留原文件。
    #[func]
    fn write_bytes_atomic(&mut self, key: GString, data: PackedByteArray) -> Error {
        self.write_count = self.write_count.saturating_add(1);
        let key_str = key.to_string();
        let Some(root) = self.root_dir.as_deref() else {
            return Error::ERR_INVALID_PARAMETER;
        };
        if !is_safe_key(&key_str) {
            return Error::ERR_INVALID_PARAMETER;
        }
        let slice = data.as_slice();
        if slice.len() > MAX_READ_BYTES {
            return Error::ERR_OUT_OF_MEMORY;
        }
        if has_symlink_in_key_path(root, &key_str) {
            return Error::ERR_UNAUTHORIZED;
        }

        let target = resolve_key_path(root, &key_str);
        if let Some(parent) = target.parent() {
            if fs::create_dir_all(parent).is_err() {
                return Error::ERR_CANT_CREATE;
            }
        }
        if has_symlink_in_key_path(root, &key_str) {
            return Error::ERR_UNAUTHORIZED;
        }

        let nonce = TMP_NONCE.fetch_add(1, Ordering::Relaxed);
        let pid = std::process::id();
        let stamp_ns = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let file_name = target
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("save");
        let tmp_name = format!("{file_name}{TMP_TAG}{pid}~{stamp_ns}~{nonce}");
        let tmp_path = target.with_file_name(tmp_name);

        let mut file = match OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&tmp_path)
        {
            Ok(f) => f,
            Err(_) => return Error::ERR_FILE_CANT_OPEN,
        };

        let write_outcome: Result<(), Error> = (|| {
            if !slice.is_empty() {
                file.write_all(slice)
                    .map_err(|_| Error::ERR_FILE_CANT_WRITE)?;
            }
            file.sync_all().map_err(|_| Error::ERR_FILE_CANT_WRITE)?;
            Ok(())
        })();
        drop(file);

        if let Err(err) = write_outcome {
            let _ = fs::remove_file(&tmp_path);
            return err;
        }

        if fs::rename(&tmp_path, &target).is_err() {
            let _ = fs::remove_file(&tmp_path);
            return Error::ERR_FILE_CANT_WRITE;
        }
        Error::OK
    }

    /// 契约接口 3：无副作用检查存储键是否存在。
    #[func]
    fn exists(&mut self, key: GString) -> bool {
        self.exists_count = self.exists_count.saturating_add(1);
        let key_str = key.to_string();
        let Some(root) = self.root_dir.as_deref() else {
            return false;
        };
        if !is_safe_key(&key_str) || has_symlink_in_key_path(root, &key_str) {
            return false;
        }
        let target = resolve_key_path(root, &key_str);
        fs::symlink_metadata(&target)
            .map(|m| !m.file_type().is_symlink() && m.is_file())
            .unwrap_or(false)
    }

    /// 契约接口 4：删除指定存储键。
    #[func]
    fn remove(&mut self, key: GString) -> Error {
        self.remove_count = self.remove_count.saturating_add(1);
        let key_str = key.to_string();
        let Some(root) = self.root_dir.as_deref() else {
            return Error::ERR_INVALID_PARAMETER;
        };
        if !is_safe_key(&key_str) {
            return Error::ERR_INVALID_PARAMETER;
        }
        if has_symlink_in_key_path(root, &key_str) {
            return Error::ERR_UNAUTHORIZED;
        }
        let target = resolve_key_path(root, &key_str);
        match fs::symlink_metadata(&target) {
            Ok(m) if m.file_type().is_symlink() => Error::ERR_UNAUTHORIZED,
            Ok(m) if m.is_file() => match fs::remove_file(&target) {
                Ok(()) => Error::OK,
                Err(_) => Error::ERR_FILE_CANT_WRITE,
            },
            Ok(_) => Error::ERR_DOES_NOT_EXIST,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Error::ERR_DOES_NOT_EXIST,
            Err(_) => Error::ERR_FILE_CANT_OPEN,
        }
    }

    /// 契约接口 5：按字典序返回匹配前缀的全部存储键（支持无参默认空前缀调用）。
    #[func]
    fn list_keys(&mut self, #[opt(default = "")] prefix: GString) -> PackedStringArray {
        self.list_count = self.list_count.saturating_add(1);
        let Some(root) = self.root_dir.as_deref() else {
            return PackedStringArray::new();
        };
        let Ok(root_meta) = fs::symlink_metadata(root) else {
            return PackedStringArray::new();
        };
        if root_meta.file_type().is_symlink() || !root_meta.is_dir() {
            return PackedStringArray::new();
        }
        let prefix_str = prefix.to_string();
        let mut found = Vec::new();
        walk_keys(root, "", 0, &prefix_str, &mut found);
        found.sort();
        let mut out = PackedStringArray::new();
        for item in found {
            out.push(&GString::from(item.as_str()));
        }
        out
    }

    /// 样例验证用：返回五个契约接口的累计调用次数。
    #[func]
    fn get_op_counts(&self) -> VarDictionary {
        let mut out = VarDictionary::new();
        out.set("read", self.read_count);
        out.set("write", self.write_count);
        out.set("exists", self.exists_count);
        out.set("remove", self.remove_count);
        out.set("list", self.list_count);
        out
    }

    #[func]
    fn reset_op_counts(&mut self) {
        self.read_count = 0;
        self.write_count = 0;
        self.exists_count = 0;
        self.remove_count = 0;
        self.list_count = 0;
    }
}

fn make_read_result(err: Error, bytes: &[u8]) -> VarDictionary {
    let packed = PackedByteArray::from(bytes);
    let mut out = VarDictionary::new();
    out.set("error", err.ord());
    out.set("bytes", &packed);
    out
}

fn strip_non_root_trailing_slashes(path: &str) -> String {
    let mut s = path.replace('\\', "/");
    while s.ends_with('/') && s.len() > 1 {
        let b = s.as_bytes();
        if b.len() == 3 && b[0].is_ascii_alphabetic() && b[1] == b':' && b[2] == b'/' {
            break;
        }
        s.pop();
    }
    s
}

fn is_valid_base_dir(cleaned: &str) -> bool {
    if cleaned.is_empty() || cleaned.as_bytes().contains(&0) {
        return false;
    }
    if cleaned.starts_with(':') || cleaned.ends_with(':') {
        return false;
    }

    let bytes = cleaned.as_bytes();
    let tail: &str;
    let allow_empty_tail: bool;

    if let Some(scheme_idx) = cleaned.find("://") {
        if scheme_idx == 1 {
            if !bytes[0].is_ascii_alphabetic() {
                return false;
            }
            tail = &cleaned[4..];
            allow_empty_tail = false;
        } else {
            if &cleaned[..scheme_idx] != "user" {
                return false;
            }
            tail = &cleaned[scheme_idx + 3..];
            allow_empty_tail = true;
        }
    } else if bytes.len() >= 2 && bytes[1] == b':' {
        if !bytes[0].is_ascii_alphabetic() || bytes.len() < 4 || bytes[2] != b'/' {
            return false;
        }
        tail = &cleaned[3..];
        allow_empty_tail = false;
    } else if cleaned.contains(':') || cleaned.starts_with("//") {
        return false;
    } else if let Some(stripped) = cleaned.strip_prefix('/') {
        tail = stripped;
        allow_empty_tail = false;
    } else {
        return false;
    }

    let mut has_valid_segment = false;
    for seg in tail.split('/') {
        if seg.is_empty() {
            continue;
        }
        if seg.trim() != seg || seg.ends_with('.') || seg.contains(':') {
            return false;
        }
        has_valid_segment = true;
    }

    has_valid_segment || allow_empty_tail
}

fn is_safe_key(key: &str) -> bool {
    if key.is_empty() || key.len() > MAX_KEY_LENGTH || key.trim() != key {
        return false;
    }
    if key.starts_with('/') || key.ends_with('/') || key.contains("//") {
        return false;
    }
    if !key.bytes().all(|b| {
        b.is_ascii_alphanumeric() || matches!(b, b'-' | b'.' | b'/' | b'_')
    }) {
        return false;
    }
    for segment in key.split('/') {
        if segment.is_empty()
            || segment == "."
            || segment == ".."
            || segment.starts_with('.')
            || segment.ends_with('.')
        {
            return false;
        }
        let base_upper = segment
            .split('.')
            .next()
            .unwrap_or("")
            .to_ascii_uppercase();
        if WINDOWS_RESERVED_NAMES.contains(&base_upper.as_str()) {
            return false;
        }
    }
    true
}

fn resolve_key_path(root: &Path, key: &str) -> PathBuf {
    let mut path = root.to_path_buf();
    for seg in key.split('/') {
        path.push(seg);
    }
    path
}

fn has_symlink_in_key_path(root: &Path, key: &str) -> bool {
    let mut cur = root.to_path_buf();
    if let Ok(meta) = fs::symlink_metadata(&cur) {
        if meta.file_type().is_symlink() {
            return true;
        }
    }
    for seg in key.split('/') {
        cur.push(seg);
        match fs::symlink_metadata(&cur) {
            Ok(meta) if meta.file_type().is_symlink() => return true,
            Ok(_) => {}
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => return false,
            Err(_) => return true,
        }
    }
    false
}

fn walk_keys(
    dir: &Path,
    rel_prefix: &str,
    depth: usize,
    filter_prefix: &str,
    out: &mut Vec<String>,
) {
    if depth > MAX_LIST_DEPTH {
        return;
    }
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let Ok(file_type) = entry.file_type() else {
            continue;
        };
        if file_type.is_symlink() {
            continue;
        }
        let Some(name) = entry.file_name().to_str().map(str::to_owned) else {
            continue;
        };
        if name.starts_with('.') {
            continue;
        }
        let rel = if rel_prefix.is_empty() {
            name.clone()
        } else {
            format!("{rel_prefix}/{name}")
        };
        if file_type.is_dir() {
            if name.contains(TMP_TAG) || !is_safe_key(&rel) {
                continue;
            }
            walk_keys(&entry.path(), &rel, depth + 1, filter_prefix, out);
        } else if file_type.is_file() {
            if name.contains(TMP_TAG) || !is_safe_key(&rel) {
                continue;
            }
            if filter_prefix.is_empty() || rel.starts_with(filter_prefix) {
                out.push(rel);
            }
        }
    }
}
