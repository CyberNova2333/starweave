#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""本地与 CI 统一三层质量门禁引擎（纯 Python 3.10+ 标准库 + Godot 4.8 CLI）。"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOOLS_DIR = Path(__file__).resolve().parent
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

from checks.antipatterns import run_antipattern_checks  # noqa: E402
from checks.arch_contracts import run_arch_contract_checks  # noqa: E402
from checks.common import Finding, build_scan_context, find_godot_executable  # noqa: E402
from checks.license_audit import run_license_audit_checks  # noqa: E402
from checks.repo_governance import run_repo_governance_checks  # noqa: E402
from checks.security_hygiene import run_security_hygiene_checks  # noqa: E402

_GODOT_FATAL_PATTERNS = (
    re.compile(r"SCRIPT ERROR:"),
    re.compile(r"Parse Error:"),
    re.compile(r"ERROR:\s*Failed loading resource"),
    re.compile(r"Cannot load source code"),
    re.compile(r"Failed to load script"),
)


def _run_cmd_safe(
    cmd: list[str],
    timeout_sec: int,
    cwd: Path | None = None,
) -> tuple[subprocess.CompletedProcess[str] | None, str | None]:
    """统一带超时捕获的子进程执行封装，确保超时不会崩溃破坏 --json 输出契约。"""
    try:
        proc = subprocess.run(
            cmd,
            cwd=str(cwd) if cwd is not None else None,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout_sec,
            check=False,
        )
        return proc, None
    except subprocess.TimeoutExpired:
        return None, f"命令执行超时（>{timeout_sec}s）：{' '.join(cmd)}"
    except OSError as exc:
        return None, f"命令启动失败：{exc}"


def run_tier1(root: Path, is_snapshot: bool = False) -> tuple[bool, list[Finding], dict[str, int]]:
    """执行 Tier 1 全部五大静态规则组（共享只读文件与 GDScript 词法缓存）。"""
    ctx = build_scan_context(root, is_snapshot=is_snapshot)
    groups = (
        ("security_hygiene", run_security_hygiene_checks),
        ("repo_governance", run_repo_governance_checks),
        ("license_audit", run_license_audit_checks),
        ("arch_contracts", run_arch_contract_checks),
        ("antipatterns", run_antipattern_checks),
    )
    all_findings: list[Finding] = []
    group_counts: dict[str, int] = {}
    for name, fn in groups:
        found = fn(root, ctx.rel_files, ctx=ctx)
        group_counts[name] = len(found)
        all_findings.extend(found)
    ok = not any(f.severity == "error" for f in all_findings)
    return ok, all_findings, group_counts


def _extract_godot_fatal_lines(combined_output: str) -> list[str]:
    hits: list[str] = []
    for line in combined_output.splitlines():
        if any(pat.search(line) for pat in _GODOT_FATAL_PATTERNS):
            hits.append(line.strip())
    return hits


def _verify_godot_48(godot_bin: str) -> tuple[bool, str]:
    proc, err = _run_cmd_safe([godot_bin, "--version"], timeout_sec=30)
    if err is not None or proc is None:
        return False, err or "无法获取版本"
    version_text = (proc.stdout or proc.stderr).strip()
    if proc.returncode != 0 or not version_text.startswith("4.8."):
        return False, version_text or f"退出码 {proc.returncode}"
    return True, version_text


def run_tier2(root: Path) -> tuple[bool, list[Finding], dict[str, object]]:
    """执行 Tier 2：Godot 4.8 无头导入（--headless --import）+ 全量第一方 .gd 编译解析校验。"""
    findings: list[Finding] = []
    meta: dict[str, object] = {}

    godot_bin = find_godot_executable()
    if not godot_bin:
        findings.append(
            Finding(
                "T2-001",
                "error",
                "project.godot",
                0,
                "未找到 Godot 4.8 可执行文件（godot / godot4）。",
                hint="请安装 Godot 4.8 Standard 并加入 PATH，或通过 GODOT_BIN 指定路径。",
            )
        )
        return False, findings, meta

    ok_ver, ver_str = _verify_godot_48(godot_bin)
    meta["godot_version"] = ver_str
    if not ok_ver:
        findings.append(
            Finding(
                "T2-001",
                "error",
                "project.godot",
                0,
                f"Godot 版本不符合 4.8 基线要求：{ver_str}",
                hint="请使用 Godot 4.8 Standard（见 ADR-0001）。",
            )
        )
        return False, findings, meta

    if not (root / "project.godot").is_file():
        findings.append(Finding("T2-001", "error", "project.godot", 0, "根目录缺少 project.godot。"))
        return False, findings, meta

    # 阶段 2A: 无头资源与全局类名完整导入
    imp, imp_err = _run_cmd_safe([godot_bin, "--headless", "--import", "--path", str(root)], timeout_sec=180)
    if imp_err is not None or imp is None:
        findings.append(Finding("T2-002", "error", "project.godot", 0, f"Godot 无头导入异常：{imp_err}"))
    else:
        imp_output = f"{imp.stdout}\n{imp.stderr}"
        imp_fatals = _extract_godot_fatal_lines(imp_output)
        meta["import_returncode"] = imp.returncode
        if imp.returncode != 0 or imp_fatals:
            detail = "; ".join(imp_fatals[:5]) if imp_fatals else f"退出码 {imp.returncode}"
            findings.append(
                Finding(
                    "T2-002",
                    "error",
                    "project.godot",
                    0,
                    f"Godot 无头导入阶段失败：{detail}",
                    hint="请检查 project.godot、场景与脚本解析日志，消除全部 SCRIPT ERROR / Parse Error。",
                )
            )

    # 阶段 2B: 单进程加载校验全量第一方 .gd 脚本
    verify_script = root / "tests" / "headless" / "verify_scripts.gd"
    if not verify_script.is_file():
        findings.append(
            Finding(
                "T2-003",
                "error",
                "tests/headless/verify_scripts.gd",
                0,
                "缺少 Tier 2 全量脚本校验入口 tests/headless/verify_scripts.gd。",
            )
        )
    else:
        ver_proc, ver_err = _run_cmd_safe(
            [godot_bin, "--headless", "--path", str(root), "--script", "res://tests/headless/verify_scripts.gd"],
            timeout_sec=180,
        )
        if ver_err is not None or ver_proc is None:
            findings.append(
                Finding("T2-003", "error", "tests/headless/verify_scripts.gd", 0, f"全量脚本校验异常：{ver_err}")
            )
        else:
            ver_output = f"{ver_proc.stdout}\n{ver_proc.stderr}"
            ver_fatals = _extract_godot_fatal_lines(ver_output)
            meta["verify_scripts_returncode"] = ver_proc.returncode
            meta["verify_scripts_stdout"] = ver_proc.stdout.strip()
            if ver_proc.returncode != 0 or ver_fatals:
                if ver_fatals:
                    detail = "; ".join(ver_fatals[:5])
                else:
                    stderr_tail = ver_proc.stderr.strip()[-400:]
                    stdout_tail = ver_proc.stdout.strip()[-400:]
                    detail = f"退出码 {ver_proc.returncode}"
                    if stderr_tail:
                        detail += f" | stderr: {stderr_tail}"
                    elif stdout_tail:
                        detail += f" | stdout: {stdout_tail}"
                findings.append(
                    Finding(
                        "T2-003",
                        "error",
                        "tests/headless/verify_scripts.gd",
                        0,
                        f"全量第一方 GDScript 编译解析校验失败：{detail}",
                    )
                )

    return len(findings) == 0, findings, meta


def run_tier3(root: Path) -> tuple[bool, list[Finding], dict[str, object]]:
    """执行 Tier 3：Python 护栏自测 + Godot 4.8 无头自动化测试套件。"""
    findings: list[Finding] = []
    meta: dict[str, object] = {}

    # 阶段 3A: Python 静态护栏与 Hooks 单元测试（目录缺失或 0 用例均直接报错，禁止静默跳过）
    py_tests_dir = root / "tests" / "tools"
    if not py_tests_dir.is_dir():
        findings.append(Finding("T3-001", "error", "tests/tools", 0, "缺少 Python 护栏测试目录 tests/tools。"))
    elif not any(py_tests_dir.rglob("test_*.py")):
        findings.append(Finding("T3-001", "error", "tests/tools", 0, "tests/tools 下未发现任何 test_*.py 用例（禁止静默跳过）。"))
    else:
        py_proc, py_err = _run_cmd_safe(
            [sys.executable, "-m", "unittest", "discover", "-s", str(py_tests_dir), "-p", "test_*.py"],
            timeout_sec=180,
            cwd=root,
        )
        if py_err is not None or py_proc is None:
            findings.append(Finding("T3-001", "error", "tests/tools", 0, f"Python 护栏单元测试执行异常：{py_err}"))
        else:
            py_combined = f"{py_proc.stdout}\n{py_proc.stderr}"
            meta["python_tests_returncode"] = py_proc.returncode
            meta["python_tests_summary"] = (py_proc.stderr or py_proc.stdout).strip().splitlines()[-3:]
            if py_proc.returncode != 0:
                findings.append(
                    Finding(
                        "T3-001",
                        "error",
                        "tests/tools",
                        0,
                        f"Python 护栏单元测试失败（退出码 {py_proc.returncode}）。",
                        hint=(py_proc.stderr or py_proc.stdout).strip()[-600:],
                    )
                )
            elif not re.search(r"\bRan\s+[1-9]\d*\s+tests?\b", py_combined):
                findings.append(
                    Finding(
                        "T3-001",
                        "error",
                        "tests/tools",
                        0,
                        "Python 护栏单元测试实际执行用例数为 0（禁止静默通过）。",
                    )
                )

    # 阶段 3B: Godot 4.8 版本校验与无头测试运行器
    godot_bin = find_godot_executable()
    runner_script = root / "tests" / "headless" / "run_tests.gd"
    if not godot_bin:
        findings.append(
            Finding("T3-002", "error", "tests/headless/run_tests.gd", 0, "未找到 Godot 4.8 可执行文件，无法执行无头测试套件。")
        )
        return False, findings, meta

    ok_ver, ver_str = _verify_godot_48(godot_bin)
    meta["godot_version"] = ver_str
    if not ok_ver:
        findings.append(
            Finding("T3-002", "error", "tests/headless/run_tests.gd", 0, f"Tier 3 Godot 版本不符合 4.8 基线：{ver_str}")
        )
        return False, findings, meta

    if not runner_script.is_file():
        findings.append(
            Finding("T3-002", "error", "tests/headless/run_tests.gd", 0, "缺少无头测试运行器 tests/headless/run_tests.gd。")
        )
        return False, findings, meta

    gd_proc, gd_err = _run_cmd_safe(
        [godot_bin, "--headless", "--path", str(root), "--script", "res://tests/headless/run_tests.gd"],
        timeout_sec=300,
    )
    if gd_err is not None or gd_proc is None:
        findings.append(Finding("T3-002", "error", "tests/headless/run_tests.gd", 0, f"Godot 无头测试异常：{gd_err}"))
        return False, findings, meta

    combined = f"{gd_proc.stdout}\n{gd_proc.stderr}"
    fatals = _extract_godot_fatal_lines(combined)
    meta["godot_tests_returncode"] = gd_proc.returncode
    meta["godot_tests_stdout"] = gd_proc.stdout.strip()
    if gd_proc.returncode != 0 or fatals:
        detail = "; ".join(fatals[:5]) if fatals else gd_proc.stdout.strip()[-600:] or f"退出码 {gd_proc.returncode}"
        findings.append(
            Finding("T3-002", "error", "tests/headless/run_tests.gd", 0, f"Godot 无头测试套件失败：{detail}")
        )

    return len(findings) == 0, findings, meta


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="三层质量门禁统一检查器")
    parser.add_argument("--fast", action="store_true", help="仅执行 Tier 1 秒级静态护栏")
    parser.add_argument(
        "--tier",
        action="append",
        type=int,
        choices=(1, 2, 3),
        help="指定执行的门禁层级（可重复，默认 1/2/3 全部执行）",
    )
    parser.add_argument("--json", action="store_true", dest="as_json", help="以 JSON 格式输出检查报告")
    parser.add_argument("--root", type=Path, default=ROOT, help="待检查仓库根目录（默认为当前仓库）")
    parser.add_argument(
        "--snapshot-mode",
        action="store_true",
        help="内部标志：表明 --root 为 pre-commit 导出的纯索引快照，不跳过 .godot/.venv/__pycache__ 等目录",
    )
    args = parser.parse_args(argv)

    if args.fast:
        tiers = [1]
    elif args.tier:
        tiers = sorted(set(args.tier))
    else:
        tiers = [1, 2, 3]

    root = args.root.resolve()
    start_ts = time.monotonic()
    overall_ok = True
    report: dict[str, object] = {"root": str(root), "tiers": {}}

    for tier in tiers:
        t0 = time.monotonic()
        if tier == 1:
            ok, findings, extra = run_tier1(root, is_snapshot=args.snapshot_mode)
        elif tier == 2:
            ok, findings, extra = run_tier2(root)
        else:
            ok, findings, extra = run_tier3(root)
        elapsed = round(time.monotonic() - t0, 3)
        overall_ok = overall_ok and ok
        report["tiers"][f"tier{tier}"] = {  # type: ignore[index]
            "ok": ok,
            "elapsed_sec": elapsed,
            "finding_count": len(findings),
            "findings": [f.to_dict() for f in findings],
            "meta": extra,
        }

        if not args.as_json:
            status = "PASS" if ok else "FAIL"
            print(f"=== Tier {tier} [{status}] ({elapsed:.2f}s, {len(findings)} 项问题) ===")
            if tier == 1 and isinstance(extra, dict):
                summary = ", ".join(f"{k}={v}" for k, v in extra.items())
                print(f"    规则组统计: {summary}")
            elif tier == 2 and isinstance(extra, dict) and extra.get("verify_scripts_stdout"):
                for line in str(extra["verify_scripts_stdout"]).splitlines():
                    if line.startswith("[verify_scripts]"):
                        print(f"    {line}")
            elif tier == 3 and isinstance(extra, dict):
                if extra.get("godot_tests_stdout"):
                    for line in str(extra["godot_tests_stdout"]).splitlines():
                        if line.startswith("[headless-test]"):
                            print(f"    {line}")
            for finding in findings:
                print(finding.format_human())

    report["ok"] = overall_ok
    report["elapsed_sec"] = round(time.monotonic() - start_ts, 3)

    if args.as_json:
        print(json.dumps(report, ensure_ascii=False, indent=2))
    else:
        total_status = "全部通过" if overall_ok else "门禁拦截"
        print(f"\n[quality-gate] {total_status}（总耗时 {report['elapsed_sec']}s）")

    return 0 if overall_ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
