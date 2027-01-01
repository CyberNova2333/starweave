#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""候选 Godot 插件发布包构建与归档校验工具（纯 Python 3.10+ 标准库）。

功能边界（ADR-0019 · P2）：
1. 以 addons/starweave/plugin.cfg 为唯一版本权威源，核对 GameRuntime.engine_version 一致性；
2. 动态收集实际 addons/starweave/ 源码目录（拒绝符号链接、缓存与非交付产物，核验 .gd/.uid 配对），
   打包时原样注入根目录必需许可材料与轻量中英双语发行说明至归档内 addons/starweave/，不在源码仓维护双份副本；
3. 生成字节级确定性 ZIP（根直接为 addons/starweave/）与伴随 SHA-256 完整性校验文件
   （仅用于完整性核对，不构成发布者密码学数字签名）；
4. 区分「独立归档结构与完整性校验」及「归档与当前源码内容一致性校验」，共用同一套收集与检查规则。
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import posixpath
import re
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ADDON_REL_ROOT = "addons/starweave"
ARCHIVE_PREFIX = "starweave-addon-"
DETERMINISTIC_ZIP_DATE = (2026, 1, 1, 0, 0, 0)
REGULAR_FILE_ATTR = (0o100644 & 0xFFFF) << 16
FILE_TYPE_MODE_MASK = 0o170000
REGULAR_FILE_MODE_VAL = 0o100000
DIRECTORY_MODE_VAL = 0o040000
SYMLINK_MODE_VAL = 0o120000

_SEMVER_RE = re.compile(r"^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-([0-9A-Za-z.-]+))?$")
_PLUGIN_VERSION_RE = re.compile(r'^\s*version\s*=\s*"([^"]+)"\s*$', re.MULTILINE)
_ENGINE_VERSION_RE = re.compile(r'^\s*@export\s+var\s+engine_version\s*:\s*String\s*=\s*"([^"]+)"', re.MULTILINE)
_PLACEHOLDER_RE = re.compile(r"\{\{[A-Za-z0-9_]+\}\}")
_MD_LINK_RE = re.compile(r"!?\[[^\]]*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)")
_GITHUB_BLOB_RE = re.compile(
    r"^https://github\.com/CyberNova2333/starweave/blob/([^/]+)/([^#?]+)(?:\?[^#]*)?(?:#(.*))?$"
)
_SHA256_LINE_RE = re.compile(r"^([0-9a-f]{64})  ([^\r\n]+)$")
_HTML_ANCHOR_RE = re.compile(r'<a\s+id=["\']([^"\']+)["\']', re.IGNORECASE)

REQUIRED_ADDON_REL_FILES = (
    "plugin.cfg",
    "plugin.gd",
    "plugin.gd.uid",
    "runtime/game_runtime.gd",
    "runtime/game_runtime.gd.uid",
    "runtime/game_runtime.tscn",
    "runtime/runtime_boot_config.gd",
    "runtime/runtime_boot_config.gd.uid",
    "engine/kernel/engine_host.gd",
    "engine/kernel/engine_host.gd.uid",
    "engine/contracts/implementation_set.gd",
    "engine/contracts/save_storage_contract.gd",
)

VERBATIM_LEGAL_FILES = (
    "LICENSE",
    "LICENSE-ADDITIONAL_TERMS-zh-CN.md",
    "LICENSE-ADDITIONAL_TERMS-en.md",
    "ASSETS_LICENSES.md",
    "THIRD_PARTY_NOTICES.md",
)

RELEASE_NOTE_TEMPLATES = (
    ("tools/release_notes/addon_readme_zh.md", "README.md"),
    ("tools/release_notes/addon_readme_en.md", "README.en.md"),
)

INJECTED_TOP_NAMES = frozenset((*VERBATIM_LEGAL_FILES, *(dst for _, dst in RELEASE_NOTE_TEMPLATES)))

_FORBIDDEN_DIR_NAMES = frozenset(
    {
        ".git",
        ".godot",
        ".import",
        ".mono",
        "__pycache__",
        ".pytest_cache",
        ".venv",
        "node_modules",
        "target",
    }
)
_FORBIDDEN_FILE_NAMES = frozenset(
    {
        ".ds_store",
        "thumbs.db",
        "export_credentials.cfg",
        ".env",
        ".gdignore",
    }
)
_FORBIDDEN_EXTENSIONS = frozenset(
    {
        ".tmp",
        ".pyc",
        ".pyo",
        ".so",
        ".dll",
        ".dylib",
        ".wasm",
        ".exe",
        ".apk",
        ".aab",
        ".pck",
        ".zip",
        ".pem",
        ".key",
        ".p12",
        ".pfx",
        ".keystore",
    }
)


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def parse_plugin_version_text(plugin_cfg_text: str, *, allow_prerelease: bool = False) -> str:
    in_plugin_section = False
    section_lines: list[str] = []
    for line in plugin_cfg_text.splitlines():
        stripped = line.strip()
        if stripped.startswith("[") and stripped.endswith("]"):
            in_plugin_section = stripped == "[plugin]"
            continue
        if in_plugin_section:
            section_lines.append(line)
    m = _PLUGIN_VERSION_RE.search("\n".join(section_lines))
    if not m:
        raise ValueError("plugin.cfg 的 [plugin] 区段缺少有效的 version=\"...\" 字段。")
    version = m.group(1).strip()
    sm = _SEMVER_RE.match(version)
    if not sm:
        raise ValueError(f"plugin.cfg 版本号不符合语义化版本格式：{version!r}")
    if sm.group(4) and not allow_prerelease:
        raise ValueError(
            f"plugin.cfg 版本号仍带预发布后缀 {version!r}；候选发布包要求正式 SemVer（或显式传入 --allow-prerelease）。"
        )
    return version


def parse_runtime_engine_version_text(game_runtime_text: str) -> str:
    m = _ENGINE_VERSION_RE.search(game_runtime_text)
    if not m:
        raise ValueError("runtime/game_runtime.gd 缺少 @export var engine_version: String = \"...\" 声明。")
    return m.group(1).strip()


def _check_addon_rel_path(rel_inside_addon: str) -> str | None:
    """校验 addons/starweave/ 内部相对路径，不合法时返回错误说明。"""
    if (
        not rel_inside_addon
        or rel_inside_addon.startswith("/")
        or "\\" in rel_inside_addon
        or any(ch in rel_inside_addon for ch in ("\x00", "\r", "\n", ":"))
    ):
        return f"非法归档相对路径：{rel_inside_addon!r}"
    parts = rel_inside_addon.split("/")
    for seg in parts:
        if not seg or seg in (".", ".."):
            return f"路径包含非法段：{rel_inside_addon!r}"
        low = seg.lower()
        if seg.startswith("."):
            return f"禁止混入隐藏文件或隐藏目录：{rel_inside_addon}"
        if low in _FORBIDDEN_DIR_NAMES:
            return f"禁止混入开发缓存或构建目录：{rel_inside_addon}"
    name_low = parts[-1].lower()
    if name_low in _FORBIDDEN_FILE_NAMES or name_low.startswith(".env."):
        return f"禁止混入敏感或系统脏文件：{rel_inside_addon}"
    if any(name_low.endswith(ext) for ext in _FORBIDDEN_EXTENSIONS):
        return f"禁止混入临时、缓存、原生动态库或密钥扩展名文件：{rel_inside_addon}"
    return None


def _check_gd_uid_parity(addon_rel_paths: set[str]) -> list[str]:
    errors: list[str] = []
    gd_files = {p for p in addon_rel_paths if p.endswith(".gd")}
    uid_files = {p for p in addon_rel_paths if p.endswith(".gd.uid")}
    for gd in sorted(gd_files):
        if f"{gd}.uid" not in uid_files:
            errors.append(f"脚本缺少配套 UID 文件：{ADDON_REL_ROOT}/{gd}.uid")
    for uid in sorted(uid_files):
        if uid[:-4] not in gd_files:
            errors.append(f"存在孤立 UID 文件（缺少对应脚本）：{ADDON_REL_ROOT}/{uid}")
    return errors


def _validate_version_alignment(plugin_cfg_bytes: bytes, runtime_gd_bytes: bytes, *, allow_prerelease: bool) -> str:
    version = parse_plugin_version_text(plugin_cfg_bytes.decode("utf-8"), allow_prerelease=allow_prerelease)
    runtime_ver = parse_runtime_engine_version_text(runtime_gd_bytes.decode("utf-8"))
    base_version = version.split("-", 1)[0]
    if (not allow_prerelease and runtime_ver != version) or (allow_prerelease and runtime_ver != base_version and runtime_ver != version):
        raise ValueError(
            f"版本不一致：plugin.cfg 为 {version!r}，但 GameRuntime.engine_version 为 {runtime_ver!r}。"
        )
    return version


def _inspect_git_source_state(repo_root: Path) -> dict[str, object]:
    """记录实际源码快照状态（HEAD、是否有未提交改动、插件目录未跟踪文件数），不依赖 Git 作为收集来源。"""
    if not (repo_root / ".git").exists():
        return {"git_repo": False, "git_head": None, "git_dirty": None, "untracked_addon_files": None}

    def _git(args: list[str]) -> subprocess.CompletedProcess[str] | None:
        try:
            return subprocess.run(
                ["git", *args],
                cwd=str(repo_root),
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=15,
                check=False,
            )
        except (OSError, subprocess.TimeoutExpired):
            return None

    head_proc = _git(["rev-parse", "HEAD"])
    git_head = head_proc.stdout.strip() if (head_proc and head_proc.returncode == 0) else None

    watched_paths = [
        ADDON_REL_ROOT,
        *VERBATIM_LEGAL_FILES,
        *(src for src, _ in RELEASE_NOTE_TEMPLATES),
    ]
    status_proc = _git(["status", "--porcelain", "--untracked-files=all", "--", *watched_paths])
    if not status_proc or status_proc.returncode != 0:
        return {"git_repo": True, "git_head": git_head, "git_dirty": None, "untracked_addon_files": None}

    lines = [ln for ln in status_proc.stdout.splitlines() if ln.strip()]
    untracked_addon = sum(
        1 for ln in lines if ln.startswith("?? ") and ln[3:].strip().startswith(f"{ADDON_REL_ROOT}/")
    )
    tracked_modified = sum(1 for ln in lines if not ln.startswith("?? "))
    return {
        "git_repo": True,
        "git_head": git_head,
        "git_dirty": bool(lines),
        "tracked_modified_relevant": tracked_modified,
        "untracked_addon_files": untracked_addon,
    }


def _compute_entries_tree_sha256(entries: dict[str, bytes]) -> str:
    h = hashlib.sha256()
    for rel in sorted(entries):
        h.update(rel.encode("utf-8"))
        h.update(b"\x00")
        h.update(sha256_bytes(entries[rel]).encode("ascii"))
        h.update(b"\n")
    return h.hexdigest()


def collect_package_entries(
    repo_root: Path,
    *,
    allow_prerelease: bool = False,
) -> tuple[str, dict[str, bytes], dict[str, object]]:
    """从实际源码目录收集候选发布包条目（打包与源码一致性校验共用此单一真值逻辑）。"""
    repo_root = repo_root.resolve()
    for mid_rel in ("addons", ADDON_REL_ROOT):
        mid_path = repo_root / mid_rel
        if mid_path.is_symlink():
            raise ValueError(f"插件源目录或其父目录不得为符号链接：{mid_rel}")
    addon_dir = repo_root / ADDON_REL_ROOT
    if not addon_dir.is_dir():
        raise ValueError(f"缺少有效的插件源目录：{ADDON_REL_ROOT}")

    entries: dict[str, bytes] = {}
    seen_lower: dict[str, str] = {}
    addon_rels: set[str] = set()
    addon_bytes_total = 0
    injected_top_lower = {name.lower(): name for name in INJECTED_TOP_NAMES}

    for dirpath, dirnames, filenames in os.walk(addon_dir, followlinks=False):
        base = Path(dirpath)
        dirnames.sort()
        filenames.sort()
        for d in dirnames:
            dpath = base / d
            drel = dpath.relative_to(addon_dir).as_posix()
            if dpath.is_symlink():
                raise ValueError(f"插件源目录禁止包含符号链接目录：{ADDON_REL_ROOT}/{drel}")
            bad = _check_addon_rel_path(drel)
            if bad is not None:
                raise ValueError(bad)
            dkey = f"{ADDON_REL_ROOT}/{drel}".lower()
            if dkey in seen_lower and seen_lower[dkey] != f"{ADDON_REL_ROOT}/{drel}":
                raise ValueError(
                    f"插件源目录存在跨平台大小写路径碰撞：{seen_lower[dkey]} 与 {ADDON_REL_ROOT}/{drel}"
                )
            seen_lower[dkey] = f"{ADDON_REL_ROOT}/{drel}"
        for name in filenames:
            fpath = base / name
            rel = fpath.relative_to(addon_dir).as_posix()
            if fpath.is_symlink():
                raise ValueError(f"插件源目录禁止包含符号链接文件：{ADDON_REL_ROOT}/{rel}")
            if not fpath.is_file():
                raise ValueError(f"插件源目录包含非常规文件：{ADDON_REL_ROOT}/{rel}")
            bad = _check_addon_rel_path(rel)
            if bad is not None:
                raise ValueError(bad)
            if rel.lower() in injected_top_lower:
                raise ValueError(
                    f"插件源码目录不应直接存放由打包期注入的顶层说明/许可文件（避免双份副本或大小写冲突）：{ADDON_REL_ROOT}/{rel}"
                )
            arc_path = f"{ADDON_REL_ROOT}/{rel}"
            low_key = arc_path.lower()
            if low_key in seen_lower:
                raise ValueError(
                    f"插件源目录存在跨平台大小写路径碰撞：{seen_lower[low_key]} 与 {arc_path}"
                )
            seen_lower[low_key] = arc_path
            raw = fpath.read_bytes()
            entries[arc_path] = raw
            addon_rels.add(rel)
            addon_bytes_total += len(raw)

    for req in REQUIRED_ADDON_REL_FILES:
        if req not in addon_rels:
            raise ValueError(f"插件源目录缺少必需交付文件：{ADDON_REL_ROOT}/{req}")

    uid_errors = _check_gd_uid_parity(addon_rels)
    if uid_errors:
        raise ValueError("; ".join(uid_errors))

    version = _validate_version_alignment(
        entries[f"{ADDON_REL_ROOT}/plugin.cfg"],
        entries[f"{ADDON_REL_ROOT}/runtime/game_runtime.gd"],
        allow_prerelease=allow_prerelease,
    )

    injected_count = 0
    for legal_name in VERBATIM_LEGAL_FILES:
        src_path = repo_root / legal_name
        if src_path.is_symlink() or not src_path.is_file():
            raise ValueError(f"缺少必需的根目录许可/台账文件（且不得为符号链接）：{legal_name}")
        raw = src_path.read_bytes()
        if not raw.strip():
            raise ValueError(f"许可/台账文件内容为空：{legal_name}")
        arc_path = f"{ADDON_REL_ROOT}/{legal_name}"
        low_key = arc_path.lower()
        if low_key in seen_lower:
            raise ValueError(f"注入文件与既有条目存在跨平台大小写碰撞：{seen_lower[low_key]} 与 {arc_path}")
        seen_lower[low_key] = arc_path
        entries[arc_path] = raw
        injected_count += 1

    for mid_rel in ("tools", "tools/release_notes"):
        if (repo_root / mid_rel).is_symlink():
            raise ValueError(f"发行说明模板父目录不得为符号链接：{mid_rel}")
    for tpl_rel, dst_name in RELEASE_NOTE_TEMPLATES:
        tpl_path = repo_root / tpl_rel
        if tpl_path.is_symlink() or not tpl_path.is_file():
            raise ValueError(f"缺少双语发行说明模板：{tpl_rel}")
        rendered = tpl_path.read_text(encoding="utf-8").replace("{{VERSION}}", version)
        leftover = _PLACEHOLDER_RE.findall(rendered)
        if leftover:
            raise ValueError(f"发行说明模板 {tpl_rel} 存在未替换占位符：{leftover}")
        if not rendered.strip():
            raise ValueError(f"渲染后的发行说明为空：{dst_name}")
        arc_path = f"{ADDON_REL_ROOT}/{dst_name}"
        low_key = arc_path.lower()
        if low_key in seen_lower:
            raise ValueError(f"注入文件与既有条目存在跨平台大小写碰撞：{seen_lower[low_key]} 与 {arc_path}")
        seen_lower[low_key] = arc_path
        entries[arc_path] = rendered.encode("utf-8")
        injected_count += 1

    total_uncompressed = sum(len(v) for v in entries.values())
    meta: dict[str, object] = {
        "version": version,
        "addon_file_count": len(addon_rels),
        "injected_file_count": injected_count,
        "total_entry_count": len(entries),
        "addon_uncompressed_bytes": addon_bytes_total,
        "total_uncompressed_bytes": total_uncompressed,
        "source_tree_sha256": _compute_entries_tree_sha256(entries),
        "source_state": _inspect_git_source_state(repo_root),
    }
    return version, entries, meta


def _write_staged_deterministic_zip(parent_dir: Path, entries: dict[str, bytes]) -> tuple[Path, str]:
    parent_dir.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=".pkg_", suffix=".zip.tmp", dir=str(parent_dir))
    os.close(fd)
    tmp_path = Path(tmp_name)
    try:
        with zipfile.ZipFile(tmp_path, mode="w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
            for arc_name in sorted(entries):
                info = zipfile.ZipInfo(filename=arc_name, date_time=DETERMINISTIC_ZIP_DATE)
                info.compress_type = zipfile.ZIP_DEFLATED
                info.create_system = 3  # Unix 权限语义保持跨平台确定性
                info.external_attr = REGULAR_FILE_ATTR
                zf.writestr(info, entries[arc_name])
        if os.name == "posix":
            os.chmod(tmp_path, 0o644)
        return tmp_path, sha256_file(tmp_path)
    except BaseException:
        if tmp_path.exists():
            tmp_path.unlink()
        raise


def _write_staged_text(parent_dir: Path, text: str) -> Path:
    parent_dir.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=".sha_", suffix=".tmp", dir=str(parent_dir))
    os.close(fd)
    tmp_path = Path(tmp_name)
    try:
        tmp_path.write_text(text, encoding="utf-8", newline="\n")
        if os.name == "posix":
            os.chmod(tmp_path, 0o644)
        return tmp_path
    except BaseException:
        if tmp_path.exists():
            tmp_path.unlink()
        raise


def build_release_package(
    repo_root: Path,
    out_dir: Path,
    *,
    allow_prerelease: bool = False,
) -> dict[str, object]:
    """构建确定性候选插件包 ZIP 与伴随 SHA-256 完整性校验文件（先对暂存包完整自检并双暂存后再原子替换落位）。"""
    version, entries, meta = collect_package_entries(repo_root, allow_prerelease=allow_prerelease)
    out_dir = out_dir.resolve()
    archive_name = f"{ARCHIVE_PREFIX}{version}.zip"
    zip_path = out_dir / archive_name
    sha_path = out_dir / f"{archive_name}.sha256"

    staged_zip, zip_sha256 = _write_staged_deterministic_zip(out_dir, entries)
    staged_sha: Path | None = None
    try:
        # 先对未发布的临时归档执行独立自检，再暂存 .sha256；任一失败均不触碰目标路径既有有效产物
        verify_archive_standalone(
            staged_zip,
            sha256_path=None,
            expected_version=version,
            allow_prerelease=allow_prerelease,
        )
        sha_content = f"{zip_sha256}  {archive_name}\n"
        staged_sha = _write_staged_text(out_dir, sha_content)
        os.replace(staged_zip, zip_path)
        os.replace(staged_sha, sha_path)
    except BaseException:
        if staged_zip.exists():
            staged_zip.unlink()
        if staged_sha is not None and staged_sha.exists():
            staged_sha.unlink()
        raise

    _verify_sha256_sidecar(zip_path, sha_path)

    return {
        "ok": True,
        "archive_name": archive_name,
        "zip_path": str(zip_path),
        "sha256_path": str(sha_path),
        "zip_sha256": zip_sha256,
        "zip_bytes": zip_path.stat().st_size,
        "checksum_note": "SHA-256 仅用于下载与传递完整性核对，不构成发布者密码学数字签名。",
        **meta,
    }


def _verify_sha256_sidecar(zip_path: Path, sha256_path: Path) -> str:
    if not sha256_path.is_file():
        raise ValueError(f"缺少 SHA-256 校验文件：{sha256_path}")
    lines = [ln for ln in sha256_path.read_text(encoding="utf-8").splitlines() if ln.strip()]
    if len(lines) != 1:
        raise ValueError(f"SHA-256 校验文件格式异常（应仅含 1 条记录）：{sha256_path}")
    m = _SHA256_LINE_RE.match(lines[0])
    if not m:
        raise ValueError(f"SHA-256 校验行格式不符合标准 '<64位小写hex>  <文件名>'：{lines[0]!r}")
    expected_hash, listed_name = m.group(1), m.group(2)
    if listed_name != zip_path.name:
        raise ValueError(f"SHA-256 校验文件记录的文件名 {listed_name!r} 与目标归档 {zip_path.name!r} 不一致。")
    actual_hash = sha256_file(zip_path)
    if actual_hash != expected_hash:
        raise ValueError(f"SHA-256 校验不匹配（期望 {expected_hash}，实际 {actual_hash}）。")
    return actual_hash


def _extract_markdown_links(markdown_text: str) -> tuple[list[str], list[str]]:
    local_links: list[str] = []
    remote_links: list[str] = []
    in_code_fence = False
    for line in markdown_text.splitlines():
        if line.strip().startswith("```"):
            in_code_fence = not in_code_fence
            continue
        if in_code_fence:
            continue
        for m in _MD_LINK_RE.finditer(line):
            target = m.group(1).strip()
            if not target or target.startswith("#"):
                continue
            if target.startswith(("http://", "https://")):
                remote_links.append(target)
            else:
                local_links.append(target)
    return local_links, remote_links


def verify_archive_standalone(
    zip_path: Path,
    *,
    sha256_path: Path | None = None,
    expected_version: str | None = None,
    allow_prerelease: bool = False,
) -> dict[str, object]:
    """独立校验候选发布包 ZIP 结构、安全性、必需文件、包内链接与可选 SHA-256（无须访问源码仓）。"""
    zip_path = zip_path.resolve()
    if not zip_path.is_file():
        raise ValueError(f"目标归档不存在：{zip_path}")

    actual_sha256 = _verify_sha256_sidecar(zip_path, sha256_path) if sha256_path is not None else sha256_file(zip_path)

    seen_names: set[str] = set()
    seen_dirs_lower: dict[str, str] = {}
    seen_files_lower: dict[str, str] = {}
    addon_rels: set[str] = set()
    file_bytes_map: dict[str, bytes] = {}
    errors: list[str] = []

    def _register_dir_chain(dir_path: str) -> bool:
        """逐级登记目录与所有祖先隐式父目录，拦截跨平台大小写碰撞及文件/目录冲突。"""
        if not dir_path or dir_path == ".":
            return True
        parts = dir_path.split("/")
        cur = ""
        for seg in parts:
            cur = f"{cur}/{seg}" if cur else seg
            low = cur.lower()
            if low in seen_files_lower:
                errors.append(f"归档存在文件与目录路径冲突：{seen_files_lower[low]} 与 {cur}/")
                return False
            if low in seen_dirs_lower and seen_dirs_lower[low] != cur:
                errors.append(f"归档存在跨平台大小写路径碰撞：{seen_dirs_lower[low]} 与 {cur}")
                return False
            seen_dirs_lower[low] = cur
        return True

    with zipfile.ZipFile(zip_path, mode="r") as zf:
        infos = zf.infolist()
        if not infos:
            raise ValueError("归档为空，不包含任何条目。")
        for info in infos:
            name = info.filename
            if name in seen_names:
                errors.append(f"归档包含重复条目：{name}")
                continue
            seen_names.add(name)

            if "\\" in name or name.startswith("/") or any(ch in name for ch in ("\x00", "\r", "\n", ":")):
                errors.append(f"归档包含非法路径格式：{name!r}")
                continue

            mode = (info.external_attr >> 16) & FILE_TYPE_MODE_MASK
            if mode == SYMLINK_MODE_VAL:
                errors.append(f"归档禁止包含符号链接条目：{name}")
                continue

            if info.is_dir():
                if mode not in (0, DIRECTORY_MODE_VAL):
                    errors.append(f"归档目录条目包含非法 Unix 文件模式（{oct(mode)}）：{name}")
                    continue
                if name.endswith("//"):
                    errors.append(f"归档目录条目包含多余斜杠：{name}")
                    continue
                if info.file_size != 0 or len(zf.read(info)) != 0:
                    errors.append(f"归档目录条目不应包含非空载荷：{name}")
                    continue
                norm_dir = name[:-1]
                if norm_dir in ("addons", ADDON_REL_ROOT):
                    _register_dir_chain(norm_dir)
                    continue
                if not norm_dir.startswith(f"{ADDON_REL_ROOT}/"):
                    errors.append(f"归档包含越界目录条目（须全部位于 {ADDON_REL_ROOT}/ 下）：{name}")
                    continue
                rel_dir = norm_dir[len(ADDON_REL_ROOT) + 1 :]
                bad_dir = _check_addon_rel_path(rel_dir)
                if bad_dir is not None:
                    errors.append(bad_dir)
                    continue
                _register_dir_chain(norm_dir)
                continue

            if mode not in (0, REGULAR_FILE_MODE_VAL):
                errors.append(f"归档文件条目包含非常规 Unix 文件模式（{oct(mode)}）：{name}")
                continue

            if not name.startswith(f"{ADDON_REL_ROOT}/"):
                errors.append(
                    f"归档根目录存在越界或额外嵌套条目（必须直接位于 {ADDON_REL_ROOT}/ 下）：{name}"
                )
                continue

            rel_inside = name[len(ADDON_REL_ROOT) + 1 :]
            bad = _check_addon_rel_path(rel_inside)
            if bad is not None:
                errors.append(bad)
                continue

            if not _register_dir_chain(posixpath.dirname(name)):
                continue
            low_key = name.lower()
            if low_key in seen_dirs_lower:
                errors.append(f"归档存在文件与目录路径冲突：{seen_dirs_lower[low_key]}/ 与 {name}")
                continue
            if low_key in seen_files_lower:
                errors.append(f"归档存在跨平台大小写路径碰撞：{seen_files_lower[low_key]} 与 {name}")
                continue
            seen_files_lower[low_key] = name

            addon_rels.add(rel_inside)
            file_bytes_map[name] = zf.read(info)

    if errors:
        raise ValueError("归档结构校验失败：\n  - " + "\n  - ".join(errors[:20]))

    for req in (*REQUIRED_ADDON_REL_FILES, *sorted(INJECTED_TOP_NAMES)):
        if req not in addon_rels:
            errors.append(f"归档缺少必需文件：{ADDON_REL_ROOT}/{req}")
        elif not file_bytes_map[f"{ADDON_REL_ROOT}/{req}"].strip():
            errors.append(f"归档中必需文件为空：{ADDON_REL_ROOT}/{req}")

    errors.extend(_check_gd_uid_parity(addon_rels))
    if errors:
        raise ValueError("归档完整性校验失败：\n  - " + "\n  - ".join(errors[:20]))

    version = _validate_version_alignment(
        file_bytes_map[f"{ADDON_REL_ROOT}/plugin.cfg"],
        file_bytes_map[f"{ADDON_REL_ROOT}/runtime/game_runtime.gd"],
        allow_prerelease=allow_prerelease,
    )
    if expected_version is not None and version != expected_version:
        raise ValueError(f"归档版本 {version!r} 与预期版本 {expected_version!r} 不一致。")

    # 校验随包双语发行说明中的所有包内相对链接均指向归档内实际存在的文件
    remote_doc_links: list[str] = []
    for readme_name in ("README.md", "README.en.md"):
        text = file_bytes_map[f"{ADDON_REL_ROOT}/{readme_name}"].decode("utf-8")
        if _PLACEHOLDER_RE.search(text):
            errors.append(f"归档中 {readme_name} 含有未替换占位符。")
        local_links, remote_links = _extract_markdown_links(text)
        for rel_href in local_links:
            path_part = rel_href.split("#", 1)[0].split("?", 1)[0]
            norm_rel = posixpath.normpath(path_part)
            if norm_rel.startswith("../") or norm_rel.startswith("/") or norm_rel not in addon_rels:
                errors.append(f"{readme_name} 存在无法在插件包内解析的相对链接：{rel_href}")
        remote_doc_links.extend(remote_links)

    if errors:
        raise ValueError("发行说明校验失败：\n  - " + "\n  - ".join(errors[:20]))

    return {
        "ok": True,
        "mode": "standalone",
        "zip_path": str(zip_path),
        "zip_sha256": actual_sha256,
        "version": version,
        "total_entry_count": len(file_bytes_map),
        "addon_file_count": len(addon_rels - INJECTED_TOP_NAMES),
        "injected_file_count": len(INJECTED_TOP_NAMES),
        "archive_tree_sha256": _compute_entries_tree_sha256(file_bytes_map),
        "remote_doc_links": sorted(set(remote_doc_links)),
    }


def _markdown_has_anchor(md_text: str, anchor: str) -> bool:
    for m in _HTML_ANCHOR_RE.finditer(md_text):
        if m.group(1) == anchor:
            return True
    # 兼容普通 Markdown 标题生成的锚点（含字母数字连字符）
    target_low = anchor.lower()
    for line in md_text.splitlines():
        if line.lstrip().startswith("#"):
            heading = line.lstrip("#").strip()
            slug = re.sub(r"[^\w\s-]", "", heading, flags=re.UNICODE).strip().lower()
            slug = re.sub(r"[\s]+", "-", slug)
            if slug == target_low:
                return True
    return False


def verify_archive_against_source(
    zip_path: Path,
    repo_root: Path,
    *,
    sha256_path: Path | None = None,
    expected_version: str | None = None,
    allow_prerelease: bool = False,
) -> dict[str, object]:
    """在具备源码目录的环境中，逐路径、逐字节核对候选包与实际源码及本地指南锚点的一致性。"""
    repo_root = repo_root.resolve()
    standalone = verify_archive_standalone(
        zip_path,
        sha256_path=sha256_path,
        expected_version=expected_version,
        allow_prerelease=allow_prerelease,
    )
    source_version, expected_entries, source_meta = collect_package_entries(
        repo_root,
        allow_prerelease=allow_prerelease,
    )
    if standalone["version"] != source_version:
        raise ValueError(
            f"归档版本 {standalone['version']!r} 与当前源码版本 {source_version!r} 不一致。"
        )

    allowed_dirs: set[str] = {"addons", ADDON_REL_ROOT}
    for arc_key in expected_entries:
        parent = posixpath.dirname(arc_key)
        while parent and parent not in allowed_dirs:
            allowed_dirs.add(parent)
            parent = posixpath.dirname(parent)

    actual_entries: dict[str, bytes] = {}
    extra_dirs: list[str] = []
    with zipfile.ZipFile(zip_path, mode="r") as zf:
        for info in zf.infolist():
            if info.is_dir():
                norm_dir = info.filename[:-1]
                if norm_dir not in allowed_dirs:
                    extra_dirs.append(info.filename)
            else:
                actual_entries[info.filename] = zf.read(info)

    expected_keys = set(expected_entries.keys())
    actual_keys = set(actual_entries.keys())
    missing = sorted(expected_keys - actual_keys)
    extra = sorted(actual_keys - expected_keys)
    mismatched = sorted(
        k for k in (expected_keys & actual_keys) if sha256_bytes(actual_entries[k]) != sha256_bytes(expected_entries[k])
    )
    if missing or extra or extra_dirs or mismatched:
        details: list[str] = []
        if missing:
            details.append(f"缺失条目({len(missing)}): {', '.join(missing[:5])}")
        if extra:
            details.append(f"多余条目({len(extra)}): {', '.join(extra[:5])}")
        if extra_dirs:
            details.append(f"多余目录({len(extra_dirs)}): {', '.join(sorted(extra_dirs)[:5])}")
        if mismatched:
            details.append(f"内容不一致({len(mismatched)}): {', '.join(mismatched[:5])}")
        raise ValueError("候选包与当前源码内容不一致：" + "；".join(details))

    # 校验发行说明中指向本仓库版本标签的远程指南 URL 在本地对应文件与锚点均真实存在
    # （注意：此项仅验证本地对应路径与锚点，远程 GitHub 公网可访问性仍须在打标推送后于公开发布前复验）
    checked_guide_targets: list[str] = []
    guide_errors: list[str] = []
    expected_tag = f"v{source_version}"
    for url in standalone["remote_doc_links"]:  # type: ignore[union-attr]
        url_str = str(url)
        m = _GITHUB_BLOB_RE.match(url_str)
        if not m:
            continue
        ref_tag, rel_path, anchor = m.group(1), m.group(2), m.group(3)
        if ref_tag != expected_tag:
            guide_errors.append(f"远程指南链接标签 {ref_tag!r} 与当前发行版本 {expected_tag!r} 不一致：{url_str}")
            continue
        if anchor is not None and not anchor.strip():
            guide_errors.append(f"远程指南链接包含空锚点：{url_str}")
            continue
        local_target = (repo_root / rel_path).resolve()
        try:
            local_target.relative_to(repo_root)
        except ValueError:
            guide_errors.append(f"远程指南链接路径越界：{rel_path}（来源 {url_str}）")
            continue
        if not local_target.is_file():
            guide_errors.append(f"远程指南链接对应的本地仓库文件不存在：{rel_path}（来源 {url_str}）")
            continue
        if anchor:
            md_text = local_target.read_text(encoding="utf-8")
            if not _markdown_has_anchor(md_text, anchor):
                guide_errors.append(f"远程指南链接对应的本地锚点 #{anchor} 不存在：{rel_path}（来源 {url_str}）")
                continue
        checked_guide_targets.append(f"{rel_path}#{anchor}" if anchor else rel_path)

    if guide_errors:
        raise ValueError("发行说明对应本地指南校验失败：\n  - " + "\n  - ".join(guide_errors))

    return {
        "ok": True,
        "mode": "source_consistency",
        "zip_path": str(zip_path.resolve()),
        "zip_sha256": standalone["zip_sha256"],
        "version": source_version,
        "total_entry_count": len(actual_entries),
        "addon_file_count": source_meta["addon_file_count"],
        "injected_file_count": source_meta["injected_file_count"],
        "source_tree_sha256": source_meta["source_tree_sha256"],
        "source_state": source_meta["source_state"],
        "local_guide_targets_checked": sorted(set(checked_guide_targets)),
        "remote_accessibility_note": "本地对应文件与锚点已核验；远端 GitHub 标签链接与中央文档站须在提交推送/打标后的公开发布前按外部用户条件复验。",
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="构建并校验 Godot 候选插件发布包（纯 Python 标准库）")
    parser.add_argument("--root", type=Path, default=ROOT, help="源码仓库根目录（默认当前仓库）")
    parser.add_argument("--out-dir", type=Path, default=None, help="候选包输出目录（默认 <root>/dist）")
    mode_group = parser.add_mutually_exclusive_group()
    mode_group.add_argument("--verify", type=Path, default=None, help="仅执行独立归档结构与完整性校验（不重建）")
    mode_group.add_argument(
        "--verify-source",
        type=Path,
        default=None,
        help="在源码环境中执行归档与当前源码内容逐字节一致性校验（不重建）",
    )
    parser.add_argument("--sha256", type=Path, default=None, help="配合 --verify / --verify-source 使用的伴随 .sha256 文件")
    parser.add_argument("--expected-version", default=None, help="配合 --verify / --verify-source 指定预期版本号")
    parser.add_argument("--allow-prerelease", action="store_true", help="允许打包/校验含预发布后缀的版本号")
    parser.add_argument("--json", action="store_true", dest="as_json", help="以 JSON 格式输出结果")
    args = parser.parse_args(argv)

    try:
        if args.verify is not None:
            result = verify_archive_standalone(
                args.verify,
                sha256_path=args.sha256,
                expected_version=args.expected_version,
                allow_prerelease=args.allow_prerelease,
            )
        elif args.verify_source is not None:
            result = verify_archive_against_source(
                args.verify_source,
                args.root,
                sha256_path=args.sha256,
                expected_version=args.expected_version,
                allow_prerelease=args.allow_prerelease,
            )
        else:
            out_dir = args.out_dir if args.out_dir is not None else (args.root / "dist")
            result = build_release_package(args.root, out_dir, allow_prerelease=args.allow_prerelease)
    except Exception as exc:  # noqa: BLE001
        err_report = {"ok": False, "error": str(exc)}
        if args.as_json:
            print(json.dumps(err_report, ensure_ascii=False, indent=2))
        else:
            print(f"[release-pkg][FAIL] {exc}", file=sys.stderr)
        return 1

    if args.as_json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        if args.verify is not None:
            print(
                f"[release-pkg][PASS] 独立归档校验通过：v{result['version']} "
                f"({result['addon_file_count']} 插件文件 + {result['injected_file_count']} 注入材料, "
                f"SHA-256={result['zip_sha256']})"
            )
        elif args.verify_source is not None:
            print(
                f"[release-pkg][PASS] 源码一致性校验通过：v{result['version']} "
                f"({result['total_entry_count']} 条目逐字节一致, SHA-256={result['zip_sha256']})"
            )
        else:
            print(
                f"[release-pkg][PASS] 已生成候选发布包：{result['archive_name']} "
                f"({result['zip_bytes']} B, {result['addon_file_count']} 插件文件 + {result['injected_file_count']} 注入材料)"
            )
            print(f"    ZIP:     {result['zip_path']}")
            print(f"    SHA-256: {result['zip_sha256']}  （仅用于完整性核对，非数字签名）")
            print(f"    源码状态: {result['source_state']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
