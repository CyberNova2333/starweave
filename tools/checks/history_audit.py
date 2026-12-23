# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""Git 提交历史审计公共模块（供 pre-push 离线钩子与 GitHub Actions CI 共同复用）。

关键安全与性能保障：
- `git diff-tree -m --raw -z --diff-filter=ACMRT` 单次调用同时获取目标 mode（捕获 120000 符号链接与 Evil Merge/Typechange）
  与 blob_sha，彻底消除 `ls-tree -- *paths` ARG_MAX 风险；
- 单次 `git cat-file --batch` 批量读取单条提交全部待检 blob，将子进程派生从 O(C*F) 降至 O(C)；
- 每条历史提交基于自身提交树的 `.repo-security-allowlist.json` 独立核验（纯函数），
  彻底根除多 ref 缓存错配、合法夹具演进误报及事后补白名单绕过；
- 任何 Git 命令异常一律 Fail-Closed 报错。
"""

from __future__ import annotations

import json
from dataclasses import dataclass, field
from pathlib import Path

from .commit_rules import validate_commit_message
from .common import ALLOWLIST_REL_PATH, Finding, run_git, validate_allowlist_bytes
from .security_hygiene import check_blob_security

ZERO_SHA = "0" * 40
_REGULAR_FILE_MODES = frozenset({"100644", "100755"})
_MAX_ALLOWLIST_BLOB_CACHE_BYTES = 32 * 1024 * 1024


@dataclass
class HistoryAuditCache:
    """跨提交轻量缓存：仅缓存白名单相关小对象（带 32 MiB 上限）与不可变 blob 的极小扫描结果，杜绝全历史 OOM。"""

    allowlist_blobs: dict[str, bytes] = field(default_factory=dict)
    allowlist_cache_bytes: int = 0
    allowlists: dict[
        tuple[str, tuple[tuple[str, str, str], ...]],
        tuple[dict[str, dict[str, object]], list[Finding]],
    ] = field(default_factory=dict)
    blob_scan_cache: dict[tuple[str, str, str], list[Finding]] = field(default_factory=dict)


def _ls_tree_entries(
    root: Path,
    commit_sha: str,
    rel_paths: list[str],
) -> tuple[dict[str, tuple[str, str, str]], Finding | None]:
    """通过单次 `git ls-tree -z` 获取指定路径列表的 `(mode, obj_type, obj_sha)`，严格区分普通文件与符号链接/目录。"""
    if not rel_paths:
        return {}, None
    safe_paths = [p for p in dict.fromkeys(rel_paths) if p and "\x00" not in p]
    if not safe_paths:
        return {}, None
    proc = run_git(root, ["ls-tree", "-z", commit_sha, "--", *safe_paths], timeout=30.0)
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace").strip()
        return {}, Finding("SEC-004", "error", f"commit:{commit_sha[:8]}", 0, f"git ls-tree 执行失败（Fail-Closed）：{err}")

    result: dict[str, tuple[str, str, str]] = {}
    for rec in proc.stdout.split(b"\x00"):
        if not rec:
            continue
        tab = rec.find(b"\t")
        if tab == -1:
            continue
        meta = rec[:tab].decode("ascii", errors="replace").split()
        path_str = rec[tab + 1 :].decode("utf-8", errors="surrogateescape")
        if len(meta) >= 3:
            result[path_str] = (meta[0], meta[1], meta[2])
    return result, None


def _read_allowlist_blobs_cached(
    root: Path,
    blob_shas: list[str],
    cache: HistoryAuditCache | None = None,
) -> tuple[dict[str, bytes], Finding | None]:
    """仅对白名单与夹具对象使用带容量上限的内容寻址缓存，避免重复 `git cat-file` 与重复 SHA-256。"""
    unique = list(dict.fromkeys(blob_shas))
    if not unique:
        return {}, None
    missing = [s for s in unique if cache is None or s not in cache.allowlist_blobs]
    fetched: dict[str, bytes] = {}
    if missing:
        fetched, err = _batch_read_blobs(root, missing)
        if err is not None:
            return {}, err
        if cache is not None:
            for s, data in fetched.items():
                if cache.allowlist_cache_bytes + len(data) <= _MAX_ALLOWLIST_BLOB_CACHE_BYTES:
                    cache.allowlist_blobs[s] = data
                    cache.allowlist_cache_bytes += len(data)
    if cache is None:
        return fetched, None
    out: dict[str, bytes] = {}
    for s in unique:
        if s in cache.allowlist_blobs:
            out[s] = cache.allowlist_blobs[s]
        elif s in fetched:
            out[s] = fetched[s]
    return out, None


def load_allowlist_at_commit(
    root: Path,
    commit_sha: str,
    require_present: bool = True,
    cache: HistoryAuditCache | None = None,
) -> tuple[dict[str, dict[str, object]], list[Finding]]:
    """从指定提交对象树中加载并核验 `.repo-security-allowlist.json`（校验普通文件 mode + 内容寻址缓存）。

    - 强制校验白名单自身及每条目标夹具的 Git tree mode 属于普通文件（`100644`/`100755`），杜绝符号链接/目录冒充；
    - 复用 `HistoryAuditCache` 避免跨提交重复 `git show` 与重复 SHA-256 哈希。
    """
    al_tree, tree_err = _ls_tree_entries(root, commit_sha, [ALLOWLIST_REL_PATH])
    if tree_err is not None:
        return {}, [tree_err]

    al_meta = al_tree.get(ALLOWLIST_REL_PATH)
    if al_meta is None:
        if not require_present:
            return {}, []
        return validate_allowlist_bytes(root, None)

    al_mode, al_type, al_sha = al_meta
    if al_mode not in _REGULAR_FILE_MODES or al_type != "blob":
        return {}, [
            Finding(
                "SEC-006",
                "error",
                ALLOWLIST_REL_PATH,
                0,
                f"白名单文件必须为普通文件（检测到 mode={al_mode}, type={al_type}）。",
            )
        ]

    al_blobs, b_err = _read_allowlist_blobs_cached(root, [al_sha], cache=cache)
    if b_err is not None:
        return {}, [b_err]
    raw_al = al_blobs.get(al_sha)
    if raw_al is None:
        return {}, [Finding("SEC-006", "error", ALLOWLIST_REL_PATH, 0, "无法读取提交树中的白名单 blob（Fail-Closed）。")]

    # 预解析白名单中合法候选夹具路径，单次 ls-tree 批量获取 mode 与 blob_sha
    candidate_paths: list[str] = []
    try:
        parsed = json.loads(raw_al.decode("utf-8"))
        if isinstance(parsed, dict) and isinstance(parsed.get("entries"), list):
            for entry in parsed["entries"]:
                if isinstance(entry, dict):
                    p = entry.get("path")
                    if (
                        isinstance(p, str)
                        and p
                        and "\x00" not in p
                        and "\\" not in p
                        and p.startswith("tests/fixtures/")
                        and ".." not in p.split("/")
                        and "." not in p.split("/")
                        and "" not in p.split("/")
                    ):
                        candidate_paths.append(p)
    except (UnicodeDecodeError, json.JSONDecodeError):
        pass

    target_meta: dict[str, tuple[str, str, str]] = {}
    if candidate_paths:
        target_meta, t_err = _ls_tree_entries(root, commit_sha, candidate_paths)
        if t_err is not None:
            return {}, [t_err]

    cache_sig = (
        al_sha,
        tuple(sorted((rel, target_meta[rel][0], target_meta[rel][2]) for rel in target_meta)),
    )
    if cache is not None and cache_sig in cache.allowlists:
        cached_entries, cached_findings = cache.allowlists[cache_sig]
        return dict(cached_entries), list(cached_findings)

    valid_target_shas = [
        sha
        for mode, obj_type, sha in target_meta.values()
        if mode in _REGULAR_FILE_MODES and obj_type == "blob"
    ]
    target_blobs, tb_err = _read_allowlist_blobs_cached(root, valid_target_shas, cache=cache)
    if tb_err is not None:
        return {}, [tb_err]

    def _read_regular_target(rel: str) -> bytes | None:
        info = target_meta.get(rel)
        if info is None:
            return None
        mode, obj_type, sha = info
        if mode not in _REGULAR_FILE_MODES or obj_type != "blob":
            return None
        return target_blobs.get(sha)

    entries, findings = validate_allowlist_bytes(root, raw_al, read_target_bytes=_read_regular_target)
    if cache is not None:
        cache.allowlists[cache_sig] = (dict(entries), list(findings))
    return entries, findings


def resolve_push_commits(
    root: Path,
    local_sha: str,
    remote_sha: str,
    remote_name: str | None = None,
) -> tuple[list[str], list[Finding]]:
    """计算待推送提交列表；支持限定目标 remote 与缺失 remote_sha 回退，异常 Fail-Closed。"""
    if local_sha == ZERO_SHA:
        return [], []

    exclude_arg = f"--remotes={remote_name}" if remote_name else "--remotes"
    if remote_sha != ZERO_SHA:
        verify = run_git(root, ["cat-file", "-e", f"{remote_sha}^{{commit}}"])
        if verify.returncode == 0:
            proc = run_git(root, ["rev-list", f"{remote_sha}..{local_sha}"])
        else:
            proc = run_git(root, ["rev-list", local_sha, "--not", exclude_arg])
    else:
        proc = run_git(root, ["rev-list", local_sha, "--not", exclude_arg])

    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace").strip()
        return [], [
            Finding("SEC-004", "error", "git-history", 0, f"无法枚举待推送提交历史（Fail-Closed）：{err}")
        ]

    commits = [line.strip() for line in proc.stdout.decode("utf-8", errors="replace").splitlines() if line.strip()]
    return commits, []


def _commit_parent_count(root: Path, sha: str) -> tuple[int, Finding | None]:
    proc = run_git(root, ["rev-list", "--parents", "-n", "1", sha])
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace").strip()
        return 0, Finding("SEC-004", "error", f"commit:{sha[:8]}", 0, f"无法读取提交父节点（Fail-Closed）：{err}")
    tokens = proc.stdout.decode("utf-8", errors="replace").strip().split()
    return max(0, len(tokens) - 1), None


def _commit_touched_entries(root: Path, sha: str) -> tuple[list[tuple[str, str, str]], Finding | None]:
    """通过单次 `diff-tree -m --raw -z` 获取 `(dst_path, dst_mode, dst_blob_sha)` 列表（覆盖 Evil Merge 与 Typechange）。"""
    proc = run_git(
        root,
        ["diff-tree", "-m", "--no-commit-id", "-r", "--root", "-z", "--diff-filter=ACMRT", "--raw", sha],
    )
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace").strip()
        return [], Finding("SEC-004", "error", f"commit:{sha[:8]}", 0, f"无法提取提交变更条目（Fail-Closed）：{err}")

    tokens = [tok.decode("utf-8", errors="surrogateescape") for tok in proc.stdout.split(b"\x00") if tok]
    entries: list[tuple[str, str, str]] = []
    seen: set[tuple[str, str, str]] = set()
    idx = 0
    while idx < len(tokens):
        header = tokens[idx]
        idx += 1
        if not header.startswith(":"):
            continue
        parts = header[1:].split()
        if len(parts) < 5:
            continue
        dst_mode = parts[1]
        dst_blob = parts[3]
        status = parts[4]
        if status.startswith(("R", "C")):
            if idx + 1 < len(tokens):
                dst_path = tokens[idx + 1]
                key = (dst_path, dst_mode, dst_blob)
                if key not in seen:
                    seen.add(key)
                    entries.append(key)
            idx += 2
        else:
            if idx < len(tokens):
                dst_path = tokens[idx]
                key = (dst_path, dst_mode, dst_blob)
                if key not in seen:
                    seen.add(key)
                    entries.append(key)
            idx += 1
    return entries, None


def _batch_read_blobs(root: Path, blob_shas: list[str]) -> tuple[dict[str, bytes], Finding | None]:
    """通过单次 `git cat-file --batch` 精确读取全部目标 blob 字节内容（O(1) 子进程，二进制安全）。"""
    if not blob_shas:
        return {}, None

    unique_shas = list(dict.fromkeys(blob_shas))
    stdin_payload = ("\n".join(unique_shas) + "\n").encode("ascii")
    proc = run_git(root, ["cat-file", "--batch"], stdin_data=stdin_payload, timeout=60.0)
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace").strip()
        return {}, Finding("SEC-004", "error", "git-cat-file", 0, f"git cat-file --batch 执行失败（Fail-Closed）：{err}")

    out = proc.stdout
    pos = 0
    n = len(out)
    blobs: dict[str, bytes] = {}

    for req_sha in unique_shas:
        nl = out.find(b"\n", pos)
        if nl == -1:
            return {}, Finding("SEC-004", "error", "git-cat-file", 0, f"读取对象 {req_sha[:12]} 时批量流意外截断（Fail-Closed）。")
        header_line = out[pos:nl].decode("ascii", errors="replace").strip()
        pos = nl + 1
        parts = header_line.split()
        if len(parts) == 2 and parts[1] == "missing":
            return {}, Finding("SEC-004", "error", "git-cat-file", 0, f"提交引用的对象缺失：{req_sha[:12]}（Fail-Closed）。")
        if len(parts) < 3:
            return {}, Finding("SEC-004", "error", "git-cat-file", 0, f"无法解析 cat-file 头部：{header_line}")
        size = int(parts[2])
        if pos + size > n:
            return {}, Finding("SEC-004", "error", "git-cat-file", 0, f"对象 {req_sha[:12]} 内容长度越界（Fail-Closed）。")
        blobs[req_sha] = out[pos : pos + size]
        pos += size
        if pos < n and out[pos : pos + 1] == b"\n":
            pos += 1

    return blobs, None


def audit_commit(root: Path, sha: str, cache: HistoryAuditCache | None = None) -> list[Finding]:
    """基于提交 `sha` 自身提交树执行完整规范与安全审计（内容寻址缓存、Fail-Closed）。"""
    findings: list[Finding] = []
    short_sha = sha[:8]

    parent_count, p_err = _commit_parent_count(root, sha)
    if p_err is not None:
        findings.append(p_err)
        return findings

    # 1. 审计提交信息（strip_git_comments=False 防止剪刀线与 # 藏匿敏感信息）
    msg_proc = run_git(root, ["log", "-1", "--format=%B", sha])
    if msg_proc.returncode != 0:
        err = msg_proc.stderr.decode("utf-8", errors="replace").strip()
        findings.append(Finding("SEC-004", "error", f"commit:{short_sha}", 0, f"无法读取提交信息（Fail-Closed）：{err}"))
        return findings

    raw_msg = msg_proc.stdout.decode("utf-8", errors="replace")
    findings.extend(
        validate_commit_message(
            raw_msg,
            source_label=f"commit:{short_sha}",
            strip_git_comments=False,
            allow_merge_subject=parent_count >= 2,
        )
    )

    # 2. 按该提交自身树加载专属白名单（早期尚无白名单文件的提交视为空白名单）
    commit_allowlist, allowlist_findings = load_allowlist_at_commit(root, sha, require_present=False, cache=cache)
    for af in allowlist_findings:
        findings.append(
            Finding(
                rule_id=af.rule_id,
                severity=af.severity,
                path=f"{short_sha}:{af.path}",
                line=af.line,
                message=af.message,
                hint=af.hint,
            )
        )

    # 3. 单次 diff-tree --raw 提取全部变更条目（含 Evil Merge / Typechange / 符号链接 mode）
    entries, t_err = _commit_touched_entries(root, sha)
    if t_err is not None:
        findings.append(t_err)
        return findings

    blob_targets: list[tuple[str, str]] = []
    for rel, mode, blob_sha in entries:
        if mode == "120000":
            findings.append(Finding("SEC-004", "error", f"{short_sha}:{rel}", 0, f"提交历史禁止包含符号链接：{rel}"))
            continue
        if mode == "160000":
            # Git submodule 指针无本地 blob 内容，跳过 blob 读取
            continue
        blob_targets.append((rel, blob_sha))

    # 4. 仅对未命中轻量扫描结果缓存的变更 blob 执行单次批量读取，审计完成后立即释放原始字节（杜绝全历史内存放大）
    uncached_shas: list[str] = []
    target_keys: list[tuple[str, str, tuple[str, str, str]]] = []
    for rel, blob_sha in blob_targets:
        al_entry = commit_allowlist.get(rel)
        al_sha_val = str(al_entry.get("sha256", "")) if isinstance(al_entry, dict) else ""
        scan_key = (rel, blob_sha, al_sha_val)
        target_keys.append((rel, blob_sha, scan_key))
        if cache is None or scan_key not in cache.blob_scan_cache:
            uncached_shas.append(blob_sha)

    blobs, b_err = _batch_read_blobs(root, uncached_shas)
    if b_err is not None:
        findings.append(b_err)
        return findings

    for rel, blob_sha, scan_key in target_keys:
        if cache is not None and scan_key in cache.blob_scan_cache:
            blob_findings = cache.blob_scan_cache[scan_key]
        else:
            raw = blobs.get(blob_sha)
            if raw is None:
                findings.append(
                    Finding("SEC-004", "error", f"{short_sha}:{rel}", 0, f"无法批量读取提交对象内容（Fail-Closed）：{rel}")
                )
                continue
            blob_findings = check_blob_security(rel, raw, commit_allowlist)
            if cache is not None:
                cache.blob_scan_cache[scan_key] = blob_findings
        for bf in blob_findings:
            findings.append(
                Finding(
                    rule_id=bf.rule_id,
                    severity=bf.severity,
                    path=f"{short_sha}:{bf.path}",
                    line=bf.line,
                    message=bf.message,
                    hint=bf.hint,
                )
            )

    return findings
