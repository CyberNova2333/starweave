# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""Starweave 门禁引擎公共数据结构、仓库文件枚举、白名单校验与 GDScript 词法预处理。"""

from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import subprocess
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Iterable

EXPECTED_REPOSITORY = "CyberNova2333/starweave"
EXPECTED_REPOSITORY_URL = "https://github.com/CyberNova2333/starweave"
EXPECTED_SLUG = "starweave"
EXPECTED_LICENSE = "AGPL-3.0-only"
EXPECTED_TERMS_VERSION = "v1.6.7-r4"
MAX_FILE_SIZE_BYTES = 2 * 1024 * 1024  # 2 MiB
ALLOWLIST_REL_PATH = ".repo-security-allowlist.json"

BINARY_EXTENSIONS = frozenset(
    {
        ".png",
        ".jpg",
        ".jpeg",
        ".webp",
        ".bmp",
        ".ico",
        ".gif",
        ".ttf",
        ".otf",
        ".woff",
        ".woff2",
        ".ogg",
        ".wav",
        ".mp3",
        ".flac",
        ".pck",
        ".zip",
        ".tar",
        ".gz",
        ".xz",
        ".7z",
        ".so",
        ".dll",
        ".dylib",
        ".wasm",
        ".exe",
        ".pdf",
        ".pyc",
        ".pyo",
    }
)

SHA256_RE = re.compile(r"^[0-9a-f]{64}$")


@dataclass(frozen=True)
class Finding:
    """单条门禁检查问题记录。"""

    rule_id: str
    severity: str
    path: str
    line: int
    message: str
    hint: str = ""

    def to_dict(self) -> dict[str, object]:
        return asdict(self)

    def format_human(self) -> str:
        loc = f"{self.path}:{self.line}" if self.line > 0 else self.path
        tag = "ERROR" if self.severity == "error" else "WARN"
        base = f"[{tag}][{self.rule_id}] {loc} — {self.message}"
        if self.hint:
            return f"{base}\n    建议: {self.hint}"
        return base


def to_posix_rel(root: Path, path: Path) -> str:
    return path.relative_to(root).as_posix()


def is_probably_binary(path: Path, raw: bytes | None = None) -> bool:
    if path.suffix.lower() in BINARY_EXTENSIONS:
        return True
    if raw is not None and b"\x00" in raw[:8192]:
        return True
    return False


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def run_git(root: Path, args: list[str], stdin_data: bytes | None = None) -> subprocess.CompletedProcess[bytes]:
    return subprocess.run(
        ["git", *args],
        cwd=str(root),
        input=stdin_data,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )


def list_repo_files(root: Path) -> list[str]:
    """返回仓库内应参与检查的 POSIX 相对路径列表（有序去重）。

    - 在 Git 仓库中：合并已跟踪文件与未忽略的新建文件，确保既不遗漏新建文件，
      也能捕获被强制跟踪的脏文件（如 `.godot/` 或 `*.tmp`）。
    - 在非 Git 临时目录中（如单元测试沙盒）：直接递归枚举并跳过 `.git/` 与 `__pycache__/`。
    """
    git_dir = root / ".git"
    if git_dir.exists():
        paths: set[str] = set()
        for cmd in (
            ["ls-files", "-z"],
            ["ls-files", "--others", "--exclude-standard", "-z"],
        ):
            proc = run_git(root, cmd)
            if proc.returncode == 0:
                for raw_item in proc.stdout.split(b"\x00"):
                    if not raw_item:
                        continue
                    rel = raw_item.decode("utf-8", errors="surrogateescape")
                    full = root / rel
                    if full.is_file() and not full.is_symlink():
                        paths.add(rel)
        if paths:
            return sorted(paths)

    results: list[str] = []
    skip_dirs = {".git", "__pycache__", ".pytest_cache", ".venv"}
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if d not in skip_dirs)
        base = Path(dirpath)
        for name in sorted(filenames):
            full = base / name
            if full.is_file() and not full.is_symlink():
                results.append(to_posix_rel(root, full))
    return sorted(results)


def load_allowlist(root: Path) -> tuple[dict[str, dict[str, object]], list[Finding]]:
    """加载并严格校验 `.repo-security-allowlist.json`（SEC-006）。"""
    allowlist_path = root / ALLOWLIST_REL_PATH
    findings: list[Finding] = []
    entries_by_path: dict[str, dict[str, object]] = {}

    if not allowlist_path.is_file():
        findings.append(
            Finding(
                rule_id="SEC-006",
                severity="error",
                path=ALLOWLIST_REL_PATH,
                line=0,
                message="缺少安全扫描白名单文件 .repo-security-allowlist.json。",
                hint="请保留根目录 .repo-security-allowlist.json（无豁免时 entries 为空数组）。",
            )
        )
        return entries_by_path, findings

    try:
        data = json.loads(allowlist_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        findings.append(
            Finding(
                rule_id="SEC-006",
                severity="error",
                path=ALLOWLIST_REL_PATH,
                line=0,
                message=f".repo-security-allowlist.json 解析失败：{exc}",
                hint="请修正为合法 UTF-8 JSON 格式。",
            )
        )
        return entries_by_path, findings

    if not isinstance(data, dict) or data.get("schemaVersion") != 1 or not isinstance(data.get("entries"), list):
        findings.append(
            Finding(
                rule_id="SEC-006",
                severity="error",
                path=ALLOWLIST_REL_PATH,
                line=0,
                message="白名单结构无效：必须包含 schemaVersion=1 与 entries 数组。",
            )
        )
        return entries_by_path, findings

    fixtures_root = (root / "tests" / "fixtures").resolve()

    for idx, entry in enumerate(data["entries"]):
        if not isinstance(entry, dict):
            findings.append(
                Finding(
                    rule_id="SEC-006",
                    severity="error",
                    path=ALLOWLIST_REL_PATH,
                    line=0,
                    message=f"第 {idx + 1} 条白名单记录必须为 JSON 对象。",
                )
            )
            continue

        rel = entry.get("path")
        expected_sha = entry.get("sha256")
        reason = entry.get("reason")

        if not isinstance(rel, str) or not rel:
            findings.append(
                Finding(
                    rule_id="SEC-006",
                    severity="error",
                    path=ALLOWLIST_REL_PATH,
                    line=0,
                    message=f"第 {idx + 1} 条白名单缺少非空 path 字段。",
                )
            )
            continue

        if (
            "\\" in rel
            or ".." in rel.split("/")
            or any(ch in rel for ch in ("*", "?", "[", "]"))
            or not rel.startswith("tests/fixtures/")
        ):
            findings.append(
                Finding(
                    rule_id="SEC-006",
                    severity="error",
                    path=ALLOWLIST_REL_PATH,
                    line=0,
                    message=f"白名单路径越权或含通配符：{rel}",
                    hint="仅允许精确登记 tests/fixtures/ 下的公开测试夹具文件路径。",
                )
            )
            continue

        if not isinstance(expected_sha, str) or not SHA256_RE.match(expected_sha):
            findings.append(
                Finding(
                    rule_id="SEC-006",
                    severity="error",
                    path=ALLOWLIST_REL_PATH,
                    line=0,
                    message=f"白名单条目 {rel} 的 sha256 必须为 64 位小写十六进制摘要。",
                )
            )
            continue

        if not isinstance(reason, str) or not reason.strip():
            findings.append(
                Finding(
                    rule_id="SEC-006",
                    severity="error",
                    path=ALLOWLIST_REL_PATH,
                    line=0,
                    message=f"白名单条目 {rel} 必须填写非空 reason 说明豁免原因。",
                )
            )
            continue

        if rel in entries_by_path:
            findings.append(
                Finding(
                    rule_id="SEC-006",
                    severity="error",
                    path=ALLOWLIST_REL_PATH,
                    line=0,
                    message=f"白名单存在重复路径登记：{rel}",
                )
            )
            continue

        target = (root / rel).resolve()
        try:
            target.relative_to(fixtures_root)
        except ValueError:
            findings.append(
                Finding(
                    rule_id="SEC-006",
                    severity="error",
                    path=ALLOWLIST_REL_PATH,
                    line=0,
                    message=f"白名单路径解析后脱离 tests/fixtures/ 目录：{rel}",
                )
            )
            continue

        if not target.is_file():
            findings.append(
                Finding(
                    rule_id="SEC-006",
                    severity="error",
                    path=ALLOWLIST_REL_PATH,
                    line=0,
                    message=f"白名单登记的夹具文件不存在：{rel}",
                    hint="若夹具已删除，请同步清理白名单条目。",
                )
            )
            continue

        actual_sha = sha256_file(target)
        if actual_sha != expected_sha:
            findings.append(
                Finding(
                    rule_id="SEC-006",
                    severity="error",
                    path=ALLOWLIST_REL_PATH,
                    line=0,
                    message=f"白名单条目 {rel} 的 sha256 与实际文件不一致（登记 {expected_sha[:12]}...，实际 {actual_sha[:12]}...）。",
                    hint="夹具变更后须重新核验内容并更新精确 sha256。",
                )
            )
            continue

        entries_by_path[rel] = entry

    return entries_by_path, findings


def strip_gdscript_comments_and_strings(text: str, keep_strings: bool = False) -> str:
    """按词法剥离 GDScript 注释（以及可选字符串字面量），严格保留原始行号。"""
    out: list[str] = []
    i = 0
    n = len(text)
    in_string: str | None = None
    is_raw = False

    while i < n:
        ch = text[i]
        if in_string is not None:
            if ch == "\n":
                out.append("\n")
                i += 1
                continue
            if len(in_string) == 3:
                if text[i : i + 3] == in_string:
                    out.append(in_string if keep_strings else "   ")
                    in_string = None
                    is_raw = False
                    i += 3
                    continue
                out.append(ch if keep_strings else " ")
                i += 1
                continue
            if not is_raw and ch == "\\" and i + 1 < n:
                nxt = text[i + 1]
                if keep_strings:
                    out.append(ch)
                    out.append(nxt)
                else:
                    out.append(" ")
                    out.append("\n" if nxt == "\n" else " ")
                i += 2
                continue
            if ch == in_string:
                out.append(ch if keep_strings else " ")
                in_string = None
                is_raw = False
                i += 1
                continue
            out.append(ch if keep_strings else " ")
            i += 1
            continue

        if ch == "#":
            while i < n and text[i] != "\n":
                out.append(" ")
                i += 1
            continue

        if ch in ("r", "R") and i + 1 < n and text[i + 1] in ('"', "'"):
            quote = text[i + 1]
            if text[i + 1 : i + 4] == quote * 3:
                in_string = quote * 3
                is_raw = True
                out.append(text[i : i + 4] if keep_strings else "    ")
                i += 4
                continue
            in_string = quote
            is_raw = True
            out.append(text[i : i + 2] if keep_strings else "  ")
            i += 2
            continue

        if ch in ('"', "'"):
            if text[i : i + 3] == ch * 3:
                in_string = ch * 3
                is_raw = False
                out.append(in_string if keep_strings else "   ")
                i += 3
                continue
            in_string = ch
            is_raw = False
            out.append(ch if keep_strings else " ")
            i += 1
            continue

        out.append(ch)
        i += 1

    return "".join(out)


def find_godot_executable() -> str | None:
    """定位 Godot 4.8 可执行文件，支持 STARWEAVE_GODOT_BIN 环境变量覆盖。"""
    env_bin = os.environ.get("STARWEAVE_GODOT_BIN", "").strip()
    if env_bin:
        candidate = Path(env_bin)
        if candidate.is_file():
            return str(candidate)
        resolved = shutil.which(env_bin)
        if resolved:
            return resolved
    for name in ("godot", "godot4"):
        found = shutil.which(name)
        if found:
            return found
    return None


def iter_lines_numbered(text: str) -> Iterable[tuple[int, str]]:
    for idx, line in enumerate(text.splitlines(), start=1):
        yield idx, line
