#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""提交历史与提交信息 审计入口（供 GitHub Actions CI 与本地复核复用）。"""

from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOOLS_DIR = Path(__file__).resolve().parent
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

from checks.common import Finding, run_git  # noqa: E402
from checks.history_audit import ZERO_SHA, HistoryAuditCache, audit_commit, load_allowlist_at_commit  # noqa: E402


def _resolve_target_commits(root: Path, base_sha: str, head_sha: str) -> tuple[list[str], list[Finding]]:
    if base_sha and base_sha != ZERO_SHA:
        check = run_git(root, ["cat-file", "-e", f"{base_sha}^{{commit}}"])
        if check.returncode == 0:
            proc = run_git(root, ["rev-list", f"{base_sha}..{head_sha}"])
        else:
            proc = run_git(root, ["rev-list", head_sha])
    else:
        proc = run_git(root, ["rev-list", head_sha])

    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace").strip()
        return [], [Finding("SEC-004", "error", "git-history", 0, f"无法解析待审提交范围（Fail-Closed）：{err}")]

    commits = [line.strip() for line in proc.stdout.decode("utf-8", errors="replace").splitlines() if line.strip()]
    return commits, []


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="审计指定 Git 提交范围的提交信息与历史内容安全")
    parser.add_argument("--root", type=Path, default=ROOT, help="仓库根目录")
    parser.add_argument("--base", default="", help="基准提交 SHA（可选；默认从 CI 环境变量自动推导）")
    parser.add_argument("--head", default="", help="目标提交 SHA（可选；默认 HEAD）")
    args = parser.parse_args(argv)

    root = args.root.resolve()
    head_sha = args.head.strip() or os.environ.get("HISTORY_HEAD_SHA", "").strip() or "HEAD"
    base_sha = args.base.strip() or os.environ.get("HISTORY_BASE_SHA", "").strip()

    head_resolve = run_git(root, ["rev-parse", "--verify", f"{head_sha}^{{commit}}"])
    if head_resolve.returncode != 0:
        print("[check_history] 无法解析目标提交 HEAD（Fail-Closed）。", file=sys.stderr)
        return 1
    resolved_head = head_resolve.stdout.decode("utf-8", errors="replace").strip()

    cache = HistoryAuditCache()
    _, findings = load_allowlist_at_commit(root, resolved_head, require_present=True, cache=cache)
    commits, range_findings = _resolve_target_commits(root, base_sha, resolved_head)
    findings.extend(range_findings)

    for sha in commits:
        findings.extend(audit_commit(root, sha, cache=cache))

    if findings:
        print(f"[check_history] 历史提交审计未通过（扫描 {len(commits)} 条提交，发现 {len(findings)} 项问题）：", file=sys.stderr)
        for item in findings:
            print(item.format_human(), file=sys.stderr)
        return 1

    print(f"[check_history] PASS：已审计 {len(commits)} 条提交，0 项安全或规范问题。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
