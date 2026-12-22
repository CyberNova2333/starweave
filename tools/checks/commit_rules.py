# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""提交信息规范（Conventional Commits 中文标题 + 正文信息卫生）共享校验器。"""

from __future__ import annotations

import re

from .common import Finding
from .security_hygiene import scan_text_hygiene

_SCISSORS_LINE = "# ------------------------ >8 ------------------------"
_ALLOWED_TYPES = "feat|fix|docs|style|refactor|perf|test|build|ci|chore|revert|data"
_CONVENTIONAL_RE = re.compile(
    rf"^(?:{_ALLOWED_TYPES})(?:\([a-z0-9_./-]+\))?(!)?: (.+)$"
)
_MERGE_RE = re.compile(r"^Merge (?:branch|pull request|remote-tracking branch)\b")
_CJK_RE = re.compile(r"[\u4e00-\u9fff]")
MAX_SUBJECT_LENGTH = 100


def extract_clean_commit_message(raw_message: str) -> str:
    """剔除 Git 剪刀线下方内容与 `#` 注释行，保留真实提交标题与正文。"""
    lines = raw_message.splitlines()
    kept: list[str] = []
    for line in lines:
        if line.strip() == _SCISSORS_LINE:
            break
        if line.startswith("#"):
            continue
        kept.append(line)
    return "\n".join(kept).strip()


def validate_commit_message(raw_message: str, source_label: str = "COMMIT_EDITMSG") -> list[Finding]:
    """校验提交信息标题格式与正文安全卫生（不强制要求 Co-Authored-By）。"""
    findings: list[Finding] = []
    cleaned = extract_clean_commit_message(raw_message)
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

    subject = cleaned.splitlines()[0].strip()

    if not _MERGE_RE.match(subject):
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
                    hint="格式须为 `type(scope): 简体中文描述`（允许 type：feat/fix/docs/style/refactor/perf/test/build/ci/chore/revert）。",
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

    # 扫描完整提交正文中的凭证、私钥、本机路径与隐私信息
    findings.extend(scan_text_hygiene(cleaned, source_label, is_allowlisted=False))
    return findings
