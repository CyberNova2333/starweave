#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""仓库一键接电脚本：配置本地离线 Git Hooks、提交模板并执行环境自检。"""

from __future__ import annotations

import os
import shutil
import stat
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOOLS_DIR = Path(__file__).resolve().parent
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

from checks.common import find_godot_executable, run_git  # noqa: E402

HOOK_NAMES = ("pre-commit", "commit-msg", "pre-push")


def _get_git_config(root: Path, key: str) -> str:
    proc = run_git(root, ["config", "--get", key])
    if proc.returncode != 0:
        return ""
    return proc.stdout.decode("utf-8", errors="replace").strip()


def _set_git_local_config(root: Path, key: str, value: str) -> bool:
    proc = run_git(root, ["config", "--local", key, value])
    return proc.returncode == 0


def _ensure_executable(path: Path) -> None:
    mode = path.stat().st_mode
    path.chmod(mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)


def main() -> int:
    print("=== Starweave · 星织 本地开发与护栏一键接电 ===")
    has_error = False

    # 1. Python 版本核查
    py_ver = sys.version_info
    if (py_ver.major, py_ver.minor) < (3, 10):
        print(f"[ERROR] 需要 Python 3.10+，当前版本：{py_ver.major}.{py_ver.minor}.{py_ver.micro}")
        has_error = True
    else:
        print(f"[OK] Python 版本：{py_ver.major}.{py_ver.minor}.{py_ver.micro}")

    # 2. 校验处于 Git 仓库并配置 hooksPath 与 commit.template
    hooks_dir = ROOT / "tools" / "repo_maintenance_hooks"
    template_file = ROOT / ".gitmessage.txt"

    if not (ROOT / ".git").exists():
        print("[ERROR] 当前目录不是有效的 Git 仓库根目录。")
        return 1

    for hook_name in HOOK_NAMES:
        hook_path = hooks_dir / hook_name
        if not hook_path.is_file():
            print(f"[ERROR] 缺少本地钩子文件：tools/repo_maintenance_hooks/{hook_name}")
            has_error = True
            continue
        _ensure_executable(hook_path)

    for script_rel in ("tools/setup_repo.py", "tools/check_all.py", "tools/check_history.py"):
        script_path = ROOT / script_rel
        if script_path.is_file():
            _ensure_executable(script_path)

    if _set_git_local_config(ROOT, "core.hooksPath", "tools/repo_maintenance_hooks"):
        print("[OK] 已配置 core.hooksPath = tools/repo_maintenance_hooks")
    else:
        print("[ERROR] 配置 core.hooksPath 失败。")
        has_error = True

    if template_file.is_file():
        if _set_git_local_config(ROOT, "commit.template", ".gitmessage.txt"):
            print("[OK] 已配置 commit.template = .gitmessage.txt")
        else:
            print("[ERROR] 配置 commit.template 失败。")
            has_error = True
    else:
        print("[ERROR] 缺少提交模板 .gitmessage.txt。")
        has_error = True

    # 3. 核查 Git 身份与 SSH 签名状态（仅只读提示，不覆盖个人凭据）
    user_name = _get_git_config(ROOT, "user.name")
    user_email = _get_git_config(ROOT, "user.email")
    gpg_format = _get_git_config(ROOT, "gpg.format")
    gpg_sign = _get_git_config(ROOT, "commit.gpgsign")
    if user_name and user_email:
        print(f"[OK] Git 身份已配置：{user_name} <{user_email}>")
    else:
        print("[WARN] 尚未配置完整的 Git user.name / user.email。")
    if gpg_format == "ssh" and gpg_sign.lower() == "true":
        print("[OK] Git SSH 提交签名已启用（gpg.format=ssh, commit.gpgsign=true）")
    else:
        print("[WARN] Git SSH 提交签名未完整启用（建议配置 gpg.format=ssh 与 commit.gpgsign=true）。")

    # 4. Godot 4.8 Standard 运行时核查
    godot_bin = find_godot_executable()
    if not godot_bin:
        print("[WARN] 未在 PATH 中找到 godot / godot4（Tier 1 静态检查仍可离线运行，Tier 2/3 需要 Godot 4.8）。")
    else:
        try:
            proc = subprocess.run(
                [godot_bin, "--version"],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=30,
                check=False,
            )
            ver = (proc.stdout or proc.stderr).strip()
            if proc.returncode == 0 and ver.startswith("4.8."):
                print(f"[OK] Godot 4.8 已就绪：{ver}")
            else:
                print(f"[WARN] 检测到 Godot，但版本并非 4.8 基线：{ver}")
        except (OSError, subprocess.TimeoutExpired) as exc:
            print(f"[WARN] Godot 可执行文件无法运行或超时：{exc}")

    # 5. 可选原生扩展工具链提示（非必需，缺省完全不阻塞）
    optional_tools = []
    for tool_name in ("rustc", "cargo", "cmake"):
        if shutil.which(tool_name):
            optional_tools.append(tool_name)
    if optional_tools:
        print(f"[INFO] 检测到可选原生扩展工具链（首版 Rust 验证单独进行）：{', '.join(optional_tools)}")
    else:
        print("[INFO] 未安装原生扩展工具链。日常开发、试玩和三层门禁可直接使用 GDScript 默认实现。")

    if os.environ.get("REPO_SETUP_SKIP_HINTS") != "1":
        print("\n接电完成。后续常用门禁命令：")
        print("  python3 tools/check_all.py --fast   # Tier 1 秒级静态护栏")
        print("  python3 tools/check_all.py          # Tier 1 + Tier 2 + Tier 3 全量门禁")

    return 1 if has_error else 0


if __name__ == "__main__":
    raise SystemExit(main())
