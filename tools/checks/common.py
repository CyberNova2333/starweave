# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""门禁引擎公共数据结构、仓库文件/符号链接枚举、共享词法缓存、编码解码与白名单校验。"""

from __future__ import annotations

import codecs
import hashlib
import json
import os
import re
import shutil
import subprocess
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Callable, Iterable

EXPECTED_REPOSITORY = "CyberNova2333/starweave"
EXPECTED_REPOSITORY_URL = "https://github.com/CyberNova2333/starweave"
EXPECTED_SLUG = "starweave"
EXPECTED_LICENSE = "AGPL-3.0-only"
EXPECTED_TERMS_VERSION = "v1.6.7-r4"
MAX_FILE_SIZE_BYTES = 2 * 1024 * 1024  # 2 MiB
ALLOWLIST_REL_PATH = ".repo-security-allowlist.json"

KNOWN_TEXT_EXTENSIONS = frozenset(
    {
        ".gd",
        ".gdshader",
        ".tscn",
        ".tres",
        ".cfg",
        ".godot",
        ".uid",
        ".dialogue",
        ".py",
        ".sh",
        ".md",
        ".txt",
        ".json",
        ".yml",
        ".yaml",
        ".toml",
        ".ini",
        ".env",
        ".editorconfig",
        ".gitattributes",
        ".gitignore",
        ".gitkeep",
        ".pem",
        ".key",
        ".rs",
        ".cs",
        ".csproj",
        ".sln",
        ".cpp",
        ".hpp",
        ".c",
        ".h",
        ".xml",
        ".csv",
        ".conf",
        ".sql",
        ".html",
        ".css",
        ".js",
        ".mjs",
        ".cjs",
        ".ts",
        ".mts",
        ".vue",
        ".lock",
        ".svg",
        ".gdextension",
        ".import",
        ".rst",
    }
)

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


@dataclass
class RepoScanContext:
    """Tier 1 单趟共享只读扫描缓存，消除跨规则组重复读盘与多遍 GDScript 词法剥离。"""

    root: Path
    rel_files: list[str]
    symlinks: list[str] = field(default_factory=list)
    enum_findings: list[Finding] = field(default_factory=list)
    _bytes_cache: dict[str, bytes] = field(default_factory=dict)
    _text_cache: dict[str, str] = field(default_factory=dict)
    _gd_lex_cache: dict[str, tuple[str, str, list[bool]]] = field(default_factory=dict)

    def read_bytes(self, rel: str) -> bytes:
        cached = self._bytes_cache.get(rel)
        if cached is None:
            cached = (self.root / rel).read_bytes()
            self._bytes_cache[rel] = cached
        return cached

    def read_text(self, rel: str) -> str:
        cached = self._text_cache.get(rel)
        if cached is None:
            cached = self.read_bytes(rel).decode("utf-8", errors="replace").removeprefix("\ufeff")
            self._text_cache[rel] = cached
        return cached

    def get_gd_lexed_full(self, rel: str) -> tuple[str, str, list[bool]]:
        """返回 (no_comments_keep_strings, stripped_no_comments_no_strings, in_string_after_line)。"""
        cached = self._gd_lex_cache.get(rel)
        if cached is None:
            cached = strip_gdscript_lex(self.read_text(rel))
            self._gd_lex_cache[rel] = cached
        return cached

    def get_gd_lexed(self, rel: str) -> tuple[str, str]:
        """兼容入口：返回 (no_comments_keep_strings, stripped_no_comments_no_strings)。"""
        nc, st, _ = self.get_gd_lexed_full(rel)
        return nc, st


def to_posix_rel(root: Path, path: Path) -> str:
    return path.relative_to(root).as_posix()


def is_third_party_addon_file(rel_path: str) -> bool:
    """仅 addons/<third_party_dir>/... 子目录内文件视为第三方插件文件；addons/ 根目录散落文件不予豁免。"""
    norm = rel_path.replace("\\", "/")
    parts = [p for p in norm.split("/") if p]
    return len(parts) >= 3 and parts[0] == "addons" and parts[1] != "starweave"


def decode_text_views_for_security_scan(rel_path: str, raw: bytes) -> tuple[list[str], bool]:
    """多视图安全解码（杜绝 BOM / 前段 UTF-16 启发式致盲与无 BOM UTF-32 逃逸）。

    返回 `(候选文本视图列表, 是否执行字节级二进制扫描)`：
    1. 命中 UTF-32 / UTF-16 BOM 或前段无 BOM UTF-16/UTF-32 启发式时，除宽字符解码视图外，
       始终保留 `run_binary=True`，并对非二进制扩展名文件补充原始 UTF-8 / 去 NUL 文本视图；
    2. 正常纯 UTF-8 无 NUL 文件仅产出 1 份文本视图且 `run_binary=False`，保持零额外开销。
    """
    if not raw:
        return [], False

    views: list[str] = []
    run_binary = False

    def _add_view(text: str) -> None:
        if text and text not in views:
            views.append(text)

    # 1. BOM 检测（UTF-32 必须在 UTF-16 之前判断，因 UTF-32LE 前 2 字节与 UTF-16LE 相同）
    has_wide_bom = False
    if raw.startswith(codecs.BOM_UTF32_LE) or raw.startswith(codecs.BOM_UTF32_BE):
        _add_view(raw.decode("utf-32", errors="replace"))
        has_wide_bom = True
        run_binary = True
    elif raw.startswith(codecs.BOM_UTF16_LE) or raw.startswith(codecs.BOM_UTF16_BE):
        _add_view(raw.decode("utf-16", errors="replace"))
        has_wide_bom = True
        run_binary = True

    suffix = Path(rel_path).suffix.lower()
    is_known_text = suffix in KNOWN_TEXT_EXTENSIONS or rel_path.startswith("tools/repo_maintenance_hooks/")

    # 2. 无 BOM UTF-16 / UTF-32 启发式检测（按 2 / 4 字节对齐截断前 4096 字节）
    if not has_wide_bom and b"\x00" in raw[:4096]:
        sample2 = raw[:4096]
        sample2 = sample2[: len(sample2) & ~1]
        if len(sample2) >= 4:
            even_nuls = sum(1 for i in range(0, len(sample2), 2) if sample2[i] == 0)
            odd_nuls = sum(1 for i in range(1, len(sample2), 2) if sample2[i] == 0)
            half = len(sample2) // 2
            if odd_nuls >= half * 0.6 and even_nuls <= half * 0.1:
                _add_view(raw.decode("utf-16-le", errors="replace"))
                run_binary = True
            elif even_nuls >= half * 0.6 and odd_nuls <= half * 0.1:
                _add_view(raw.decode("utf-16-be", errors="replace"))
                run_binary = True

        sample4 = raw[:4096]
        sample4 = sample4[: len(sample4) & ~3]
        if len(sample4) >= 8:
            quads = len(sample4) // 4
            m0 = sum(1 for i in range(0, len(sample4), 4) if sample4[i] == 0)
            m1 = sum(1 for i in range(1, len(sample4), 4) if sample4[i] == 0)
            m2 = sum(1 for i in range(2, len(sample4), 4) if sample4[i] == 0)
            m3 = sum(1 for i in range(3, len(sample4), 4) if sample4[i] == 0)
            if m1 >= quads * 0.6 and m2 >= quads * 0.6 and m3 >= quads * 0.6 and m0 <= quads * 0.1:
                _add_view(raw.decode("utf-32-le", errors="replace"))
                run_binary = True
            elif m0 >= quads * 0.6 and m1 >= quads * 0.6 and m2 >= quads * 0.6 and m3 <= quads * 0.1:
                _add_view(raw.decode("utf-32-be", errors="replace"))
                run_binary = True

    if suffix in BINARY_EXTENSIONS:
        return views, True

    # 3. 非二进制扩展名文件始终补充原始 UTF-8 / 去 NUL 文本视图（彻底消除 NUL 占比阈值与无 BOM 中英混排 UTF-16 致盲）
    if b"\x00" in raw:
        run_binary = True
        _add_view(raw.replace(b"\x00", b"").decode("utf-8", errors="replace"))
    else:
        _add_view(raw.decode("utf-8", errors="replace"))

    return views, run_binary


def decode_text_for_security_scan(rel_path: str, raw: bytes) -> tuple[str | None, bool]:
    """兼容封装：返回首个解码文本视图（若无则 None）与是否疑似二进制。"""
    views, run_binary = decode_text_views_for_security_scan(rel_path, raw)
    return (views[0] if views else None), run_binary


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def run_git(
    root: Path,
    args: list[str],
    stdin_data: bytes | None = None,
    timeout: float = 30.0,
) -> subprocess.CompletedProcess[bytes]:
    """统一执行 Git 子进程，捕获 OSError 与 TimeoutExpired 返回非零结果以支持调用方 Fail-Closed。"""
    cmd = ["git", *args]
    try:
        return subprocess.run(
            cmd,
            cwd=str(root),
            input=stdin_data,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=timeout,
            check=False,
        )
    except subprocess.TimeoutExpired:
        return subprocess.CompletedProcess(
            cmd,
            returncode=124,
            stdout=b"",
            stderr=f"git 命令执行超时（>{timeout}s）：{' '.join(args)}".encode("utf-8"),
        )
    except (OSError, ValueError) as exc:
        return subprocess.CompletedProcess(
            cmd,
            returncode=127,
            stdout=b"",
            stderr=f"git 命令启动失败或参数非法：{exc}".encode("utf-8"),
        )


def list_repo_entries(root: Path, is_snapshot: bool = False) -> tuple[list[str], list[str], list[Finding]]:
    """返回 (常规文件路径列表, 符号链接路径列表, 枚举异常 Finding 列表)。

    - 当 `is_snapshot=True`（如 pre-commit 导出的索引快照）：不跳过 `.godot/`/`__pycache__`/`.venv`/`.pytest_cache`，
      确保所有暂存区目录与 CI 的 `git ls-files` 保持 100% 一致。
    """
    git_dir = root / ".git"
    if not is_snapshot and git_dir.exists():
        regulars: set[str] = set()
        symlinks: set[str] = set()
        findings: list[Finding] = []

        staged_proc = run_git(root, ["ls-files", "-s", "-z"])
        if staged_proc.returncode != 0:
            err = staged_proc.stderr.decode("utf-8", errors="replace").strip()
            findings.append(
                Finding("SEC-004", "error", ".", 0, f"git ls-files -s 执行失败（Fail-Closed）：{err}")
            )
            return [], [], findings

        for raw_rec in staged_proc.stdout.split(b"\x00"):
            if not raw_rec:
                continue
            tab_idx = raw_rec.find(b"\t")
            if tab_idx == -1:
                continue
            meta = raw_rec[:tab_idx].decode("ascii", errors="replace").split()
            rel = raw_rec[tab_idx + 1 :].decode("utf-8", errors="surrogateescape")
            mode = meta[0] if meta else ""
            full = root / rel
            if mode == "120000" or full.is_symlink():
                symlinks.add(rel)
            elif full.is_file():
                regulars.add(rel)

        others_proc = run_git(root, ["ls-files", "--others", "--exclude-standard", "-z"])
        if others_proc.returncode != 0:
            err = others_proc.stderr.decode("utf-8", errors="replace").strip()
            findings.append(
                Finding("SEC-004", "error", ".", 0, f"git ls-files --others 执行失败（Fail-Closed）：{err}")
            )
            return sorted(regulars), sorted(symlinks), findings

        for raw_item in others_proc.stdout.split(b"\x00"):
            if not raw_item:
                continue
            rel = raw_item.decode("utf-8", errors="surrogateescape")
            full = root / rel
            if full.is_symlink():
                symlinks.add(rel)
            elif full.is_file():
                regulars.add(rel)

        return sorted(regulars), sorted(symlinks), findings

    regulars_list: list[str] = []
    symlinks_list: list[str] = []
    skip_dirs = (
        {".git"}
        if is_snapshot
        else {".git", ".godot", "__pycache__", ".pytest_cache", ".venv", "node_modules"}
    )
    skip_rel_prefixes = () if is_snapshot else (".vitepress/dist", ".vitepress/cache", "samples/rust_extensions/target")
    skip_root_dirs = () if is_snapshot else ("dist",)
    for dirpath, dirnames, filenames in os.walk(root):
        base = Path(dirpath)
        kept_dirs: list[str] = []
        for d in sorted(dirnames):
            if d in skip_dirs:
                continue
            dpath = base / d
            if dpath.is_symlink():
                symlinks_list.append(to_posix_rel(root, dpath))
            else:
                drel = to_posix_rel(root, dpath)
                if drel in skip_root_dirs or any(drel == pref or drel.endswith(f"/{pref}") for pref in skip_rel_prefixes):
                    continue
                kept_dirs.append(d)
        dirnames[:] = kept_dirs
        for name in sorted(filenames):
            full = base / name
            if full.is_symlink():
                symlinks_list.append(to_posix_rel(root, full))
            elif full.is_file():
                regulars_list.append(to_posix_rel(root, full))
    return sorted(regulars_list), sorted(symlinks_list), []


def list_repo_files(root: Path) -> list[str]:
    """兼容入口：返回常规仓库文件路径列表。"""
    regulars, _, _ = list_repo_entries(root)
    return regulars


def build_scan_context(root: Path, is_snapshot: bool = False) -> RepoScanContext:
    regulars, symlinks, enum_findings = list_repo_entries(root, is_snapshot=is_snapshot)
    return RepoScanContext(root=root, rel_files=regulars, symlinks=symlinks, enum_findings=enum_findings)


def validate_allowlist_bytes(
    root: Path,
    raw_json: bytes | None,
    read_target_bytes: Callable[[str], bytes | None] | None = None,
) -> tuple[dict[str, dict[str, object]], list[Finding]]:
    """校验 `.repo-security-allowlist.json` 内容与目标夹具精确 sha256（SEC-006）。

    支持传入自定义 `read_target_bytes(rel_path)` 以审计暂存区（`:0:<path>`）或目标提交树（`<sha>:<path>`），
    杜绝未提交工作区白名单污染钩子决策。
    """
    findings: list[Finding] = []
    entries_by_path: dict[str, dict[str, object]] = {}

    if raw_json is None:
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
        data = json.loads(raw_json.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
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

    if (
        not isinstance(data, dict)
        or type(data.get("schemaVersion")) is not int
        or data.get("schemaVersion") != 1
        or not isinstance(data.get("entries"), list)
    ):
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

    resolved_root = root.resolve()
    fixtures_dir = root / "tests" / "fixtures"

    for idx, entry in enumerate(data["entries"]):
        if not isinstance(entry, dict):
            findings.append(
                Finding("SEC-006", "error", ALLOWLIST_REL_PATH, 0, f"第 {idx + 1} 条白名单记录必须为 JSON 对象。")
            )
            continue

        rel = entry.get("path")
        expected_sha = entry.get("sha256")
        reason = entry.get("reason")

        if not isinstance(rel, str) or not rel:
            findings.append(
                Finding("SEC-006", "error", ALLOWLIST_REL_PATH, 0, f"第 {idx + 1} 条白名单缺少非空 path 字段。")
            )
            continue

        parts = rel.split("/")
        if (
            "\x00" in rel
            or "\\" in rel
            or "" in parts
            or ".." in parts
            or "." in parts
            or any(ch in rel for ch in ("*", "?", "[", "]"))
            or not rel.startswith("tests/fixtures/")
        ):
            findings.append(
                Finding(
                    "SEC-006",
                    "error",
                    ALLOWLIST_REL_PATH,
                    0,
                    f"白名单路径越权或含通配符：{rel}",
                    hint="仅允许精确登记 tests/fixtures/ 下的公开测试夹具文件路径。",
                )
            )
            continue

        if not isinstance(expected_sha, str) or not SHA256_RE.match(expected_sha):
            findings.append(
                Finding(
                    "SEC-006",
                    "error",
                    ALLOWLIST_REL_PATH,
                    0,
                    f"白名单条目 {rel} 的 sha256 必须为 64 位小写十六进制摘要。",
                )
            )
            continue

        if not isinstance(reason, str) or not reason.strip():
            findings.append(
                Finding(
                    "SEC-006",
                    "error",
                    ALLOWLIST_REL_PATH,
                    0,
                    f"白名单条目 {rel} 必须填写非空 reason 说明豁免原因。",
                )
            )
            continue

        if rel in entries_by_path:
            findings.append(Finding("SEC-006", "error", ALLOWLIST_REL_PATH, 0, f"白名单存在重复路径登记：{rel}"))
            continue

        if read_target_bytes is not None:
            target_bytes = read_target_bytes(rel)
            if target_bytes is None:
                findings.append(
                    Finding(
                        "SEC-006",
                        "error",
                        ALLOWLIST_REL_PATH,
                        0,
                        f"白名单登记的夹具文件在待检快照中不存在或非普通文件（禁止符号链接/目录）：{rel}",
                    )
                )
                continue
            actual_sha = sha256_bytes(target_bytes)
        else:
            # G8-08: 逐级校验父目录与叶节点不得存在符号链接，且 fixtures 根目录与目标文件解析后均须留在当前仓库内
            cur_check = root
            has_symlink_segment = False
            for seg in parts:
                cur_check = cur_check / seg
                try:
                    if cur_check.is_symlink():
                        has_symlink_segment = True
                        break
                except OSError:
                    has_symlink_segment = True
                    break
            if has_symlink_segment:
                findings.append(
                    Finding("SEC-006", "error", ALLOWLIST_REL_PATH, 0, f"白名单路径或其父目录禁止包含符号链接：{rel}")
                )
                continue
            target = root / rel
            try:
                resolved_fixtures = fixtures_dir.resolve()
                resolved_fixtures.relative_to(resolved_root)
                resolved_target = target.resolve()
                resolved_target.relative_to(resolved_fixtures)
            except (OSError, ValueError):
                findings.append(
                    Finding("SEC-006", "error", ALLOWLIST_REL_PATH, 0, f"白名单路径非法或解析后脱离当前仓库 tests/fixtures/：{rel}")
                )
                continue
            if not resolved_target.is_file():
                findings.append(
                    Finding(
                        "SEC-006",
                        "error",
                        ALLOWLIST_REL_PATH,
                        0,
                        f"白名单登记的夹具文件不存在：{rel}",
                        hint="若夹具已删除，请同步清理白名单条目。",
                    )
                )
                continue
            actual_sha = sha256_file(resolved_target)

        if actual_sha != expected_sha:
            findings.append(
                Finding(
                    "SEC-006",
                    "error",
                    ALLOWLIST_REL_PATH,
                    0,
                    f"白名单条目 {rel} 的 sha256 与实际文件不一致（登记 {expected_sha[:12]}...，实际 {actual_sha[:12]}...）。",
                    hint="夹具变更后须重新核验内容并更新精确 sha256。",
                )
            )
            continue

        entries_by_path[rel] = entry

    return entries_by_path, findings


def load_allowlist(root: Path) -> tuple[dict[str, dict[str, object]], list[Finding]]:
    """从文件系统根目录加载并校验 `.repo-security-allowlist.json`（SEC-006）。"""
    allowlist_path = root / ALLOWLIST_REL_PATH
    if not allowlist_path.is_file() or allowlist_path.is_symlink():
        return validate_allowlist_bytes(root, None)
    try:
        raw = allowlist_path.read_bytes()
    except OSError:
        return validate_allowlist_bytes(root, None)
    return validate_allowlist_bytes(root, raw)


def split_lf_lines(text: str) -> list[str]:
    """仅按 LF/CRLF/CR 切分物理行，严禁按 Unicode \\u2028/\\u2029/\\v/\\f 拆分破坏双视图行对齐。"""
    if not text:
        return []
    norm = text.replace("\r\n", "\n").replace("\r", "\n")
    lines = norm.split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    return lines


def strip_gdscript_lex(text: str) -> tuple[str, str, list[bool]]:
    """单趟词法扫描 GDScript，剥离前导 UTF-8 BOM 并归一化换行为 LF，同时产出：
    1. `no_comments`（去注释留字符串）
    2. `stripped`（去注释去字符串，逐字符等长）
    3. `in_string_after_line`（每行行末是否仍处于未闭合跨行字符串内，供下游缩进/语句合并器保持真实缩进）
    """
    norm = text.removeprefix("\ufeff").replace("\r\n", "\n").replace("\r", "\n")
    keep_out: list[str] = []
    strip_out: list[str] = []
    in_string_after_line: list[bool] = []
    i = 0
    n = len(norm)
    in_string: str | None = None
    is_raw = False

    while i < n:
        ch = norm[i]
        if in_string is not None:
            if ch == "\n":
                keep_out.append("\n")
                strip_out.append("\n")
                in_string_after_line.append(True)
                i += 1
                continue
            # 处理反斜杠转义：普通字符串任意转义，raw 字符串依据 Godot 4 词法规则处理 \\ 与 \" / \' 成对转义
            if ch == "\\" and i + 1 < n:
                nxt = norm[i + 1]
                if (not is_raw) or nxt in ("\\", in_string[0]):
                    keep_out.append(ch)
                    keep_out.append(nxt)
                    strip_out.append(" ")
                    strip_out.append("\n" if nxt == "\n" else " ")
                    if nxt == "\n":
                        in_string_after_line.append(True)
                    i += 2
                    continue
            if len(in_string) == 3:
                if norm[i : i + 3] == in_string:
                    keep_out.append(in_string)
                    strip_out.append("   ")
                    in_string = None
                    is_raw = False
                    i += 3
                    continue
                keep_out.append(ch)
                strip_out.append(" ")
                i += 1
                continue
            if ch == in_string:
                keep_out.append(ch)
                strip_out.append(" ")
                in_string = None
                is_raw = False
                i += 1
                continue
            keep_out.append(ch)
            strip_out.append(" ")
            i += 1
            continue

        if ch == "\n":
            keep_out.append("\n")
            strip_out.append("\n")
            in_string_after_line.append(False)
            i += 1
            continue

        if ch == "#":
            while i < n and norm[i] != "\n":
                keep_out.append(" ")
                strip_out.append(" ")
                i += 1
            continue

        # Godot 4 仅小写 `r` 且不紧接标识符字符时才是 raw string 前缀（防止 `or"..."` 误判脱轨）
        if (
            ch == "r"
            and i + 1 < n
            and norm[i + 1] in ('"', "'")
            and not (i > 0 and (norm[i - 1].isalnum() or norm[i - 1] == "_"))
        ):
            quote = norm[i + 1]
            if norm[i + 1 : i + 4] == quote * 3:
                in_string = quote * 3
                is_raw = True
                keep_out.append(norm[i : i + 4])
                strip_out.append("    ")
                i += 4
                continue
            in_string = quote
            is_raw = True
            keep_out.append(norm[i : i + 2])
            strip_out.append("  ")
            i += 2
            continue

        if ch in ('"', "'"):
            if norm[i : i + 3] == ch * 3:
                in_string = ch * 3
                is_raw = False
                keep_out.append(in_string)
                strip_out.append("   ")
                i += 3
                continue
            in_string = ch
            is_raw = False
            keep_out.append(ch)
            strip_out.append(" ")
            i += 1
            continue

        keep_out.append(ch)
        strip_out.append(ch)
        i += 1

    if norm and not norm.endswith("\n"):
        in_string_after_line.append(in_string is not None)

    return "".join(keep_out), "".join(strip_out), in_string_after_line


def strip_gdscript_dual(text: str) -> tuple[str, str]:
    """兼容入口：返回 (去注释留字符串, 去注释去字符串)。"""
    no_comments, stripped, _ = strip_gdscript_lex(text)
    return no_comments, stripped


def strip_gdscript_comments_and_strings(text: str, keep_strings: bool = False) -> str:
    """兼容封装：按词法剥离 GDScript 注释与可选字符串字面量。"""
    no_comments, stripped = strip_gdscript_dual(text)
    return no_comments if keep_strings else stripped


_GD_SIMPLE_ESCAPES = {
    "\\": "\\",
    '"': '"',
    "'": "'",
    "n": "\n",
    "r": "\r",
    "t": "\t",
    "a": "\a",
    "b": "\b",
    "f": "\f",
    "v": "\v",
}


def decode_gdscript_string_inner(inner: str, is_raw: bool = False) -> str:
    """按 Godot 4 GDScriptTokenizer 词法规则解码非 raw 字符串字面量内容（支持 \\uXXXX 与 6 位 \\UXXXXXX）。"""
    if is_raw or "\\" not in inner:
        return inner
    out: list[str] = []
    i = 0
    n = len(inner)
    while i < n:
        ch = inner[i]
        if ch == "\\" and i + 1 < n:
            nxt = inner[i + 1]
            if nxt == "\n":
                i += 2
                continue
            if nxt in _GD_SIMPLE_ESCAPES:
                out.append(_GD_SIMPLE_ESCAPES[nxt])
                i += 2
                continue
            if nxt == "u" and i + 6 <= n:
                hex_part = inner[i + 2 : i + 6]
                if all(c in "0123456789abcdefABCDEF" for c in hex_part):
                    code = int(hex_part, 16)
                    if not (0xD800 <= code <= 0xDFFF):
                        out.append(chr(code))
                    i += 6
                    continue
            if nxt == "U" and i + 8 <= n:
                hex_part = inner[i + 2 : i + 8]
                if all(c in "0123456789abcdefABCDEF" for c in hex_part):
                    code = int(hex_part, 16)
                    if 0 <= code <= 0x10FFFF and not (0xD800 <= code <= 0xDFFF):
                        out.append(chr(code))
                    i += 8
                    continue
            out.append(nxt)
            i += 2
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def iter_gdscript_string_literals(no_comments: str) -> list[tuple[int, int, str, str]]:
    """单趟扫描已去注释的 GDScript 文本，返回 `(start, end, prefix, decoded_value)` 列表。

    `prefix` 取值为 `""`、`"r"`、`"&"` 或 `"^"`；非 raw 字面量自动完成 `\\uXXXX`/`\\UXXXXXX` 解码。
    """
    results: list[tuple[int, int, str, str]] = []
    i = 0
    n = len(no_comments)
    while i < n:
        ch = no_comments[i]
        prefix = ""
        is_raw = False
        start = i
        if (
            ch == "r"
            and i + 1 < n
            and no_comments[i + 1] in ('"', "'")
            and not (i > 0 and (no_comments[i - 1].isalnum() or no_comments[i - 1] == "_"))
        ):
            prefix = "r"
            is_raw = True
            i += 1
            ch = no_comments[i]
        elif ch in ("&", "^") and i + 1 < n and no_comments[i + 1] in ('"', "'"):
            prefix = ch
            i += 1
            ch = no_comments[i]

        if ch not in ('"', "'"):
            i += 1
            continue

        delim = ch * 3 if no_comments[i : i + 3] == ch * 3 else ch
        i += len(delim)
        body_start = i
        while i < n:
            cur = no_comments[i]
            if cur == "\\" and i + 1 < n:
                nxt = no_comments[i + 1]
                if (not is_raw) or nxt in ("\\", delim[0]):
                    i += 2
                    continue
            if len(delim) == 3:
                if no_comments[i : i + 3] == delim:
                    inner = no_comments[body_start:i]
                    i += 3
                    results.append((start, i, prefix, decode_gdscript_string_inner(inner, is_raw=is_raw)))
                    break
            elif cur == delim:
                inner = no_comments[body_start:i]
                i += 1
                results.append((start, i, prefix, decode_gdscript_string_inner(inner, is_raw=is_raw)))
                break
            i += 1
        else:
            inner = no_comments[body_start:n]
            results.append((start, n, prefix, decode_gdscript_string_inner(inner, is_raw=is_raw)))
    return results


def decode_gdscript_non_raw_strings(no_comments_snippet: str) -> str:
    """将已去注释 GDScript 片段中的非 raw 字符串字面量解码为明文（保留界定引号），供静态正则统一匹配。"""
    if "\\" not in no_comments_snippet:
        return no_comments_snippet
    literals = iter_gdscript_string_literals(no_comments_snippet)
    if not literals:
        return no_comments_snippet
    out: list[str] = []
    last = 0
    for start, end, prefix, decoded in literals:
        out.append(no_comments_snippet[last:start])
        if prefix == "r":
            out.append(no_comments_snippet[start:end])
        else:
            raw_lit = no_comments_snippet[start + len(prefix) : end]
            quote = raw_lit[0]
            delim = quote * 3 if raw_lit.startswith(quote * 3) else quote
            safe_decoded = decoded.replace("\n", " ").replace(quote, " ")
            out.append(f"{prefix}{delim}{safe_decoded}{delim}")
        last = end
    out.append(no_comments_snippet[last:])
    return "".join(out)


def _slice_aligned_segment(stripped_stmt: str, nc: str, start: int, end: int) -> tuple[str, str] | None:
    """按 `nc` 首尾非空白边界同步切片 `stripped_stmt` 与 `nc`，保证双视图逐字符严格等长对齐（G9-05）。"""
    lo = start
    hi = end
    while lo < hi and nc[lo].isspace():
        lo += 1
    while hi > lo and nc[hi - 1].isspace():
        hi -= 1
    if lo >= hi:
        return None
    s_part = stripped_stmt[lo:hi]
    if not s_part.strip():
        return None
    return s_part, nc[lo:hi]


def split_top_level_semicolons_aligned(
    stripped_stmt: str,
    no_comments_stmt: str | None = None,
) -> list[tuple[str, str]]:
    """按顶层括号深度 0 处的 `;` 对齐拆分等长 `stripped` 与 `no_comments` 逻辑语句（保持双视图等长）。"""
    nc = (
        no_comments_stmt
        if no_comments_stmt is not None and len(no_comments_stmt) == len(stripped_stmt)
        else stripped_stmt
    )
    parts: list[tuple[str, str]] = []
    depth = 0
    start = 0
    for idx, ch in enumerate(stripped_stmt):
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth = max(0, depth - 1)
        elif ch == ";" and depth == 0:
            seg = _slice_aligned_segment(stripped_stmt, nc, start, idx)
            if seg is not None:
                parts.append(seg)
            start = idx + 1
    tail_seg = _slice_aligned_segment(stripped_stmt, nc, start, len(stripped_stmt))
    if tail_seg is not None:
        parts.append(tail_seg)
    return parts


def find_godot_executable() -> str | None:
    """定位 Godot 4.8 可执行文件，支持 GODOT_BIN 环境变量覆盖。"""
    env_bin = os.environ.get("GODOT_BIN", "").strip()
    if env_bin:
        candidate = Path(env_bin)
        if candidate.is_file() and os.access(candidate, os.X_OK):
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
    for idx, line in enumerate(split_lf_lines(text), start=1):
        yield idx, line
