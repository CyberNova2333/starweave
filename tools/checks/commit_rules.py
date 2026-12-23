# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""提交信息规范（Conventional Commits 中文标题 + 与真实 git diff --cached 精确核验的防伪造剪刀线扫描）。"""

from __future__ import annotations

import re

from .common import Finding
from .security_hygiene import scan_text_hygiene

_SCISSORS_LINE = "# ------------------------ >8 ------------------------"
_ALLOWED_TYPES = "feat|fix|docs|style|refactor|perf|test|build|ci|chore|revert|data"
_CONVENTIONAL_RE = re.compile(rf"^(?:{_ALLOWED_TYPES})(?:\([a-z0-9_./-]+\))?(!)?: (.+)$")
_MERGE_RE = re.compile(r"^Merge (?:branch|pull request|remote-tracking branch)\b")
_CJK_RE = re.compile(r"[\u4e00-\u9fff]")
_FORBIDDEN_SUBJECT_BREAK_CHARS = ("\r", "\x0b", "\x0c", "\x1c", "\x1d", "\x1e", "\x85", "\u2028", "\u2029")
MAX_SUBJECT_LENGTH = 100


def _split_for_commit_msg_hook(
    raw_message: str,
    expected_cached_diff: str | None = None,
    expected_cached_diffs: list[str] | None = None,
) -> tuple[str, str]:
    """区分提交标题/正文清洗文本与需做安全扫描的完整原文。

    仅当同时满足以下条件时才截断剪刀线后方的 `git commit -v` 差异块：
    1. 调用方提供了当前仓库真实的 `expected_cached_diff(s)`（含常规与 `--amend` 确定性 `git diff --cached`）；
    2. 剪刀线之后到首个 `diff --git ` 之间全部为 `#` 注释行或空行；
    3. 自首个 `diff --git ` 起的剩余内容与真实候选差异之一精确一致；
    4. 剪刀线至 `diff --git ` 之间的 `#` 注释行仍完整纳入 `scan_lines` 安全扫描，杜绝在注释区藏匿密钥。
    """
    norm_raw = raw_message.replace("\r\n", "\n")
    lines = norm_raw.split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    norm_candidates: set[str] = set()
    if expected_cached_diff is not None:
        cand = expected_cached_diff.replace("\r\n", "\n").rstrip("\n")
        if cand:
            norm_candidates.add(cand)
    if expected_cached_diffs is not None:
        for item in expected_cached_diffs:
            cand = item.replace("\r\n", "\n").rstrip("\n")
            if cand:
                norm_candidates.add(cand)

    scan_lines: list[str] = []
    cleaned_lines: list[str] = []

    idx = 0
    while idx < len(lines):
        line = lines[idx]
        if line.strip() == _SCISSORS_LINE and norm_candidates:
            # 查找剪刀线下方首个 `diff --git ` 行，且之间只能是空行或 `#` 注释行
            j = idx + 1
            valid_header = True
            diff_start = -1
            while j < len(lines):
                cand = lines[j]
                if cand.startswith("diff --git "):
                    diff_start = j
                    break
                if cand.strip() != "" and not cand.startswith("#"):
                    valid_header = False
                    break
                j += 1
            if valid_header and diff_start != -1:
                actual_diff = "\n".join(lines[diff_start:]).rstrip("\n")
                if actual_diff in norm_candidates:
                    # 仍完整扫描剪刀线与真实 diff 之间的全部注释行，仅跳过已由 pre-commit 审计的真实 diff 正文
                    scan_lines.extend(lines[idx:diff_start])
                    break
            # 未与真实暂存差异精确匹配：按疑似伪造处理，全量保留扫描
            scan_lines.append(line)
            idx += 1
            continue

        scan_lines.append(line)
        if not line.startswith("#"):
            cleaned_lines.append(line)
        idx += 1

    return "\n".join(cleaned_lines).strip(), "\n".join(scan_lines)


def validate_commit_message(
    raw_message: str,
    source_label: str = "COMMIT_EDITMSG",
    strip_git_comments: bool = True,
    allow_merge_subject: bool = False,
    expected_cached_diff: str | None = None,
    expected_cached_diffs: list[str] | None = None,
) -> list[Finding]:
    """校验提交信息标题格式与完整正文安全卫生（不强制要求 Co-Authored-By）。"""
    findings: list[Finding] = []
    if strip_git_comments:
        cleaned, scan_text = _split_for_commit_msg_hook(
            raw_message,
            expected_cached_diff=expected_cached_diff,
            expected_cached_diffs=expected_cached_diffs,
        )
    else:
        cleaned = raw_message.strip()
        scan_text = raw_message

    if not cleaned:
        findings.append(
            Finding(
                "CMT-001",
                "error",
                source_label,
                1,
                "提交信息为空。",
                hint="请使用格式 `type(scope): 简体中文描述`（总长度 <= 100 字符）。",
            )
        )
        return findings

    subject = cleaned.replace("\r\n", "\n").split("\n", 1)[0].strip()
    is_allowed_merge = allow_merge_subject and bool(_MERGE_RE.match(subject))

    for bad_ch in _FORBIDDEN_SUBJECT_BREAK_CHARS:
        if bad_ch in subject:
            findings.append(
                Finding(
                    "CMT-001",
                    "error",
                    source_label,
                    1,
                    f"提交标题禁止包含孤立 CR 或 Unicode 行分隔控制符 U+{ord(bad_ch):04X}。",
                    hint="请仅使用标准 LF 换行分隔标题与正文。",
                )
            )
            break

    if not is_allowed_merge:
        if len(subject) > MAX_SUBJECT_LENGTH:
            findings.append(
                Finding(
                    "CMT-001",
                    "error",
                    source_label,
                    1,
                    f"提交标题过长（{len(subject)} > {MAX_SUBJECT_LENGTH} 字符）：{subject}",
                )
            )
        m = _CONVENTIONAL_RE.match(subject)
        if not m:
            findings.append(
                Finding(
                    "CMT-001",
                    "error",
                    source_label,
                    1,
                    f"提交标题不符合 Conventional Commits 规范：{subject}",
                    hint="格式须为 `type(scope): 简体中文描述`（仅真实合并提交允许 Merge 前缀）。",
                )
            )
        else:
            desc = m.group(2).strip()
            if not _CJK_RE.search(desc):
                findings.append(
                    Finding(
                        "CMT-001",
                        "error",
                        source_label,
                        1,
                        f"提交标题描述部分应使用简体中文：{subject}",
                        hint="示例：feat(kernel): 实现 PluginRegistry 拓扑排序",
                    )
                )

    findings.extend(scan_text_hygiene(scan_text, source_label, is_allowlisted=False))
    return findings
