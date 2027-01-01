# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""候选插件发布包构建、确定性归档、源码一致性与失败反例单元测试（纯 Python 标准库）。"""

from __future__ import annotations

import contextlib
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TOOLS_DIR = ROOT / "tools"
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

import build_release_package as pkg  # noqa: E402


def _write_text(base: Path, rel: str, text: str) -> Path:
    target = base / rel
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(text, encoding="utf-8", newline="\n")
    return target


def _make_minimal_repo(base: Path, version: str = "0.1.0", engine_version: str = "0.1.0") -> Path:
    """构造可独立运行的最小合法源码仓夹具（无须拷贝整个大仓库）。"""
    _write_text(
        base,
        "addons/starweave/plugin.cfg",
        f'[plugin]\nname="Starweave"\ndescription="desc"\nauthor="CyberNova"\nversion="{version}"\nscript="plugin.gd"\n',
    )
    _write_text(base, "addons/starweave/plugin.gd", "@tool\nextends EditorPlugin\n")
    _write_text(base, "addons/starweave/plugin.gd.uid", "uid://plug\n")
    _write_text(
        base,
        "addons/starweave/runtime/game_runtime.gd",
        f'class_name GameRuntime\nextends Node\n@export var engine_version: String = "{engine_version}"\n',
    )
    _write_text(base, "addons/starweave/runtime/game_runtime.gd.uid", "uid://rt\n")
    _write_text(base, "addons/starweave/runtime/game_runtime.tscn", "[gd_scene format=3]\n")
    _write_text(base, "addons/starweave/runtime/runtime_boot_config.gd", "class_name RuntimeBootConfig\nextends RefCounted\n")
    _write_text(base, "addons/starweave/runtime/runtime_boot_config.gd.uid", "uid://cfg\n")
    _write_text(base, "addons/starweave/engine/kernel/engine_host.gd", "class_name EngineHost\nextends Node\n")
    _write_text(base, "addons/starweave/engine/kernel/engine_host.gd.uid", "uid://host\n")
    _write_text(base, "addons/starweave/engine/contracts/implementation_set.gd", "class_name ImplementationSet\nextends RefCounted\n")
    _write_text(base, "addons/starweave/engine/contracts/implementation_set.gd.uid", "uid://set\n")
    _write_text(base, "addons/starweave/engine/contracts/save_storage_contract.gd", "class_name SaveStorageContract\nextends RefCounted\n")
    _write_text(base, "addons/starweave/engine/contracts/save_storage_contract.gd.uid", "uid://save\n")
    _write_text(base, "addons/starweave/engine/extra_module.gd", "extends RefCounted\n")
    _write_text(base, "addons/starweave/engine/extra_module.gd.uid", "uid://extra\n")

    for name in pkg.VERBATIM_LEGAL_FILES:
        _write_text(base, name, f"# {name}\ncontent\n")

    _write_text(
        base,
        "docs/guide/getting-started.md",
        "# 快速开始\n\n<a id=\"first-room\"></a>\n\n## 第一间房间\n",
    )
    _write_text(
        base,
        "docs/guide/en/getting-started.md",
        "# Quick Start\n\n<a id=\"first-room\"></a>\n\n## First Room\n",
    )
    _write_text(
        base,
        "tools/release_notes/addon_readme_zh.md",
        "# 中文说明 v{{VERSION}}\n[EN](README.en.md) [L](LICENSE)\n"
        "[首房](https://github.com/CyberNova2333/starweave/blob/v{{VERSION}}/docs/guide/getting-started.md#first-room)\n",
    )
    _write_text(
        base,
        "tools/release_notes/addon_readme_en.md",
        "# EN Notes v{{VERSION}}\n[ZH](README.md) [L](LICENSE)\n"
        "[Room](https://github.com/CyberNova2333/starweave/blob/v{{VERSION}}/docs/guide/en/getting-started.md#first-room)\n",
    )
    return base


class TestReleasePackageBuilderAndVerifier(unittest.TestCase):
    def test_real_repo_deterministic_build_source_consistency_and_existing_project_protection(self) -> None:
        with tempfile.TemporaryDirectory(prefix="rel_pkg_real_") as tmp:
            tmp_path = Path(tmp)
            out1 = tmp_path / "out1"
            out2 = tmp_path / "out2"
            res1 = pkg.build_release_package(ROOT, out1)
            res2 = pkg.build_release_package(ROOT, out2)

            self.assertEqual(res1["version"], "0.1.0")
            self.assertEqual(res1["zip_sha256"], res2["zip_sha256"], "两次确定性构建必须产出一致的 SHA-256")
            zip1 = Path(str(res1["zip_path"]))
            zip2 = Path(str(res2["zip_path"]))
            sha1 = Path(str(res1["sha256_path"]))
            self.assertEqual(zip1.read_bytes(), zip2.read_bytes(), "两次确定性构建 ZIP 必须逐字节一致")
            self.assertGreater(int(res1["addon_file_count"]), 0)
            self.assertEqual(int(res1["injected_file_count"]), len(pkg.INJECTED_TOP_NAMES))

            # 1. 独立归档校验（不依赖源码仓）
            standalone = pkg.verify_archive_standalone(zip1, sha256_path=sha1, expected_version="0.1.0")
            self.assertTrue(standalone["ok"])
            self.assertEqual(standalone["zip_sha256"], res1["zip_sha256"])

            # 2. 源码逐字节一致性校验与本地指南锚点核验
            src_check = pkg.verify_archive_against_source(zip1, ROOT, sha256_path=sha1)
            self.assertTrue(src_check["ok"])
            checked_guides = src_check["local_guide_targets_checked"]
            self.assertIn("docs/guide/getting-started.md#first-room", checked_guides)
            self.assertIn("docs/guide/en/getting-started.md#first-room", checked_guides)
            self.assertIn("docs/guide/player-packs.md#pack-workbench", checked_guides)
            self.assertIn("docs/guide/en/player-packs.md#pack-workbench", checked_guides)

            # 3. 已有工程直接解压不得覆盖 README / LICENSE / project.godot 及其他插件
            existing_proj = tmp_path / "existing_game"
            user_files = {
                "project.godot": 'config_version=5\n[application]\nconfig/name="ExistingGame"\n',
                "README.md": "# My Existing Game README\nDo not overwrite.\n",
                "README.en.md": "# My Existing English README\n",
                "LICENSE": "Custom Game License Text\n",
                "addons/other_plugin/plugin.cfg": '[plugin]\nname="Other"\n',
            }
            for rel, content in user_files.items():
                _write_text(existing_proj, rel, content)

            with zipfile.ZipFile(zip1, "r") as zf:
                zf.extractall(existing_proj)

            for rel, content in user_files.items():
                self.assertEqual((existing_proj / rel).read_text(encoding="utf-8"), content, f"不得覆盖已有文件 {rel}")
            self.assertTrue((existing_proj / "addons" / "starweave" / "plugin.cfg").is_file())
            self.assertTrue((existing_proj / "addons" / "starweave" / "README.md").is_file())
            self.assertTrue((existing_proj / "addons" / "starweave" / "README.en.md").is_file())
            self.assertTrue((existing_proj / "addons" / "starweave" / "LICENSE").is_file())

    def test_build_rejects_version_mismatch_prerelease_missing_uid_symlink_and_forbidden_files(self) -> None:
        # 1. 预发布后缀默认拒绝，显式允许时通过
        with tempfile.TemporaryDirectory() as tmp:
            repo = _make_minimal_repo(Path(tmp) / "repo", version="0.1.0-dev", engine_version="0.1.0")
            with self.assertRaisesRegex(ValueError, "预发布后缀"):
                pkg.build_release_package(repo, Path(tmp) / "out")
            ok_pre = pkg.build_release_package(repo, Path(tmp) / "out_pre", allow_prerelease=True)
            self.assertEqual(ok_pre["version"], "0.1.0-dev")

        # 2. plugin.cfg 与 GameRuntime.engine_version 版本不一致必须拒绝
        with tempfile.TemporaryDirectory() as tmp:
            repo = _make_minimal_repo(Path(tmp) / "repo", version="0.2.0", engine_version="0.1.0")
            with self.assertRaisesRegex(ValueError, "版本不一致"):
                pkg.build_release_package(repo, Path(tmp) / "out")

        # 3. 缺少必需入口文件与缺少 .gd.uid 必须拒绝
        with tempfile.TemporaryDirectory() as tmp:
            repo = _make_minimal_repo(Path(tmp) / "repo")
            (repo / "addons/starweave/runtime/game_runtime.tscn").unlink()
            with self.assertRaisesRegex(ValueError, "缺少必需交付文件"):
                pkg.build_release_package(repo, Path(tmp) / "out")

        with tempfile.TemporaryDirectory() as tmp:
            repo = _make_minimal_repo(Path(tmp) / "repo")
            (repo / "addons/starweave/engine/extra_module.gd.uid").unlink()
            with self.assertRaisesRegex(ValueError, "缺少配套 UID"):
                pkg.build_release_package(repo, Path(tmp) / "out")

        with tempfile.TemporaryDirectory() as tmp:
            repo = _make_minimal_repo(Path(tmp) / "repo")
            (repo / "addons/starweave/engine/extra_module.gd").unlink()
            with self.assertRaisesRegex(ValueError, "孤立 UID"):
                pkg.build_release_package(repo, Path(tmp) / "out")

        # 4. 源码内混入缓存目录、原生动态库或符号链接必须拒绝
        for bad_rel in ("addons/starweave/.godot/cache.cfg", "addons/starweave/engine/libbad.so", "addons/starweave/temp.tmp"):
            with tempfile.TemporaryDirectory() as tmp:
                repo = _make_minimal_repo(Path(tmp) / "repo")
                _write_text(repo, bad_rel, "x")
                with self.assertRaises(ValueError):
                    pkg.build_release_package(repo, Path(tmp) / "out")

        if os.name == "posix":
            with tempfile.TemporaryDirectory() as tmp:
                repo = _make_minimal_repo(Path(tmp) / "repo")
                outside = _write_text(Path(tmp), "secret.txt", "nope")
                os.symlink(outside, repo / "addons/starweave/engine/link.gd")
                with self.assertRaisesRegex(ValueError, "符号链接"):
                    pkg.build_release_package(repo, Path(tmp) / "out")

    def test_verify_standalone_rejects_nesting_root_files_symlinks_broken_links_and_bad_sha(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            repo = _make_minimal_repo(tmp_path / "repo")
            built = pkg.build_release_package(repo, tmp_path / "out")
            base_zip = Path(str(built["zip_path"]))
            base_sha = Path(str(built["sha256_path"]))

            # 1. 篡改 SHA-256 文件必须拒绝
            bad_sha = tmp_path / "bad.sha256"
            bad_sha.write_text(f"{'0' * 64}  {base_zip.name}\n", encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "SHA-256 校验不匹配"):
                pkg.verify_archive_standalone(base_zip, sha256_path=bad_sha)

            # 2. 额外外层包裹目录（双层嵌套）必须拒绝
            nested_zip = tmp_path / "nested.zip"
            with zipfile.ZipFile(base_zip, "r") as zin, zipfile.ZipFile(nested_zip, "w") as zout:
                for info in zin.infolist():
                    zout.writestr(f"starweave-addon-0.1.0/{info.filename}", zin.read(info))
            with self.assertRaisesRegex(ValueError, "越界或额外嵌套"):
                pkg.verify_archive_standalone(nested_zip)

            # 3. 根目录散落 README.md（会覆盖用户工程文件）必须拒绝
            root_leak_zip = tmp_path / "root_leak.zip"
            shutil.copy2(base_zip, root_leak_zip)
            with zipfile.ZipFile(root_leak_zip, "a") as zf:
                zf.writestr("README.md", "# leaks into project root\n")
            with self.assertRaisesRegex(ValueError, "越界或额外嵌套"):
                pkg.verify_archive_standalone(root_leak_zip)

            # 4. 归档内符号链接条目必须拒绝
            sym_zip = tmp_path / "sym.zip"
            shutil.copy2(base_zip, sym_zip)
            with zipfile.ZipFile(sym_zip, "a") as zf:
                sinfo = zipfile.ZipInfo("addons/starweave/engine/sym.txt")
                sinfo.external_attr = (0o120777 & 0xFFFF) << 16
                zf.writestr(sinfo, "../../etc/passwd")
            with self.assertRaisesRegex(ValueError, "符号链接"):
                pkg.verify_archive_standalone(sym_zip)

            # 5. 包内 README 含断链必须拒绝
            broken_link_zip = tmp_path / "broken_link.zip"
            with zipfile.ZipFile(base_zip, "r") as zin, zipfile.ZipFile(broken_link_zip, "w") as zout:
                for info in zin.infolist():
                    data = zin.read(info)
                    if info.filename == "addons/starweave/README.md":
                        data = b"# Broken\n[missing](DOES_NOT_EXIST.md)\n"
                    zout.writestr(info, data)
            with self.assertRaisesRegex(ValueError, "无法在插件包内解析的相对链接"):
                pkg.verify_archive_standalone(broken_link_zip)

            # 确认原有效包仍通过
            self.assertTrue(pkg.verify_archive_standalone(base_zip, sha256_path=base_sha)["ok"])

    def test_verify_against_source_detects_missing_extra_and_tampered_ordinary_files(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            repo = _make_minimal_repo(tmp_path / "repo")
            built = pkg.build_release_package(repo, tmp_path / "out")
            base_zip = Path(str(built["zip_path"]))

            # 1. 缺少普通源码文件（即使仍能通过独立结构检查，源码一致性检查必须拦截）
            missing_zip = tmp_path / "missing_ordinary.zip"
            with zipfile.ZipFile(base_zip, "r") as zin, zipfile.ZipFile(missing_zip, "w") as zout:
                for info in zin.infolist():
                    if info.filename in (
                        "addons/starweave/engine/extra_module.gd",
                        "addons/starweave/engine/extra_module.gd.uid",
                    ):
                        continue
                    zout.writestr(info, zin.read(info))
            self.assertTrue(pkg.verify_archive_standalone(missing_zip)["ok"])
            with self.assertRaisesRegex(ValueError, "缺失条目"):
                pkg.verify_archive_against_source(missing_zip, repo)

            # 2. 混入源码中不存在的额外文件必须拦截
            extra_zip = tmp_path / "extra_file.zip"
            shutil.copy2(base_zip, extra_zip)
            with zipfile.ZipFile(extra_zip, "a") as zf:
                zf.writestr("addons/starweave/engine/stray_note.txt", "unexpected")
            self.assertTrue(pkg.verify_archive_standalone(extra_zip)["ok"])
            with self.assertRaisesRegex(ValueError, "多余条目"):
                pkg.verify_archive_against_source(extra_zip, repo)

            # 3. 路径和数量完全一致，但单文件内容被改动（含重算后的新 SHA-256）必须拦截
            tampered_zip = tmp_path / "tampered_content.zip"
            with zipfile.ZipFile(base_zip, "r") as zin, zipfile.ZipFile(tampered_zip, "w") as zout:
                for info in zin.infolist():
                    data = zin.read(info)
                    if info.filename == "addons/starweave/engine/extra_module.gd":
                        data = b"extends RefCounted\n# tampered\n"
                    zout.writestr(info, data)
            recomputed_sha = tmp_path / "tampered.sha256"
            recomputed_sha.write_text(f"{pkg.sha256_file(tampered_zip)}  {tampered_zip.name}\n", encoding="utf-8")
            self.assertTrue(pkg.verify_archive_standalone(tampered_zip, sha256_path=recomputed_sha)["ok"])
            with self.assertRaisesRegex(ValueError, "内容不一致"):
                pkg.verify_archive_against_source(tampered_zip, repo, sha256_path=recomputed_sha)

    def test_r1_audit_dir_entry_security_case_collision_atomic_rollback_and_ref_check(self) -> None:
        """回归覆盖 R1 复审全部 5 项 Blocking 及远程链接标签与 Fail-Closed 校验。"""
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            repo = _make_minimal_repo(tmp_path / "repo")
            out_dir = tmp_path / "out"
            built = pkg.build_release_package(repo, out_dir)
            base_zip = Path(str(built["zip_path"]))
            base_sha = Path(str(built["sha256_path"]))
            orig_zip_bytes = base_zip.read_bytes()
            orig_sha_text = base_sha.read_text(encoding="utf-8")

            # B-1a: 目录符号链接条目必须拒绝
            dir_sym_zip = tmp_path / "dir_sym.zip"
            shutil.copy2(base_zip, dir_sym_zip)
            with zipfile.ZipFile(dir_sym_zip, "a") as zf:
                dinfo = zipfile.ZipInfo("addons/starweave/engine/pwn/")
                dinfo.external_attr = (0o120777 & 0xFFFF) << 16
                zf.writestr(dinfo, "../../outside")
            with self.assertRaisesRegex(ValueError, "符号链接"):
                pkg.verify_archive_standalone(dir_sym_zip)

            # B-1b: 路径穿越目录、脏目录、双斜杠目录、非空载荷目录均必须拒绝
            for bad_dir, payload, pattern in (
                ("addons/starweave/../../outside/", b"", "非法段"),
                ("addons/starweave/.godot/", b"", "隐藏"),
                ("addons/starweave/target/", b"", "缓存或构建目录"),
                ("addons/starweave///", b"", "多余斜杠"),
                ("addons/starweave/engine/", b"hidden-bytes", "非空载荷"),
            ):
                bad_zip = tmp_path / f"bad_dir_{abs(hash(bad_dir))}.zip"
                shutil.copy2(base_zip, bad_zip)
                with zipfile.ZipFile(bad_zip, "a") as zf:
                    dinfo = zipfile.ZipInfo(bad_dir)
                    dinfo.external_attr = (0o040755 & 0xFFFF) << 16
                    zf.writestr(dinfo, payload)
                with self.assertRaisesRegex(ValueError, pattern):
                    pkg.verify_archive_standalone(bad_zip)

            # B-1c: 源码中不存在的多余空目录必须在源码一致性校验中被拒绝
            ghost_dir_zip = tmp_path / "ghost_dir.zip"
            shutil.copy2(base_zip, ghost_dir_zip)
            with zipfile.ZipFile(ghost_dir_zip, "a") as zf:
                dinfo = zipfile.ZipInfo("addons/starweave/ghost_dir/")
                dinfo.external_attr = (0o040755 & 0xFFFF) << 16
                zf.writestr(dinfo, b"")
            with self.assertRaisesRegex(ValueError, "多余目录"):
                pkg.verify_archive_against_source(ghost_dir_zip, repo)

            # B-2: 打包期若发行说明模板出现断链导致自检失败，绝不覆写已存在的有效 ZIP 与 .sha256
            _write_text(repo, "tools/release_notes/addon_readme_zh.md", "# Broken v{{VERSION}}\n[bad](MISSING.md)\n")
            with self.assertRaisesRegex(ValueError, "无法在插件包内解析的相对链接"):
                pkg.build_release_package(repo, out_dir)
            self.assertEqual(base_zip.read_bytes(), orig_zip_bytes)
            self.assertEqual(base_sha.read_text(encoding="utf-8"), orig_sha_text)

            # 恢复模板后继续测试 B-3 与 NB-1
            repo2 = _make_minimal_repo(tmp_path / "repo2")
            # B-3a: 源码中出现小写 readme.md（与注入 README.md 大小写碰撞）必须拒绝
            _write_text(repo2, "addons/starweave/readme.md", "lowercase collision\n")
            with self.assertRaisesRegex(ValueError, "说明/许可文件"):
                pkg.collect_package_entries(repo2)

            # B-3b: 归档中存在仅大小写不同的重复文件必须拒绝
            case_zip = tmp_path / "case_collision.zip"
            shutil.copy2(base_zip, case_zip)
            with zipfile.ZipFile(case_zip, "a") as zf:
                zf.writestr("addons/starweave/engine/Extra_Module.gd", "extends RefCounted\n")
                zf.writestr("addons/starweave/engine/Extra_Module.gd.uid", "uid://case\n")
            with self.assertRaisesRegex(ValueError, "大小写路径碰撞"):
                pkg.verify_archive_standalone(case_zip)

            # NB-1: 远程指南链接误写 blob/main/...（非 v0.1.0）必须被源码校验拦截，不得静默跳过
            repo3 = _make_minimal_repo(tmp_path / "repo3")
            _write_text(
                repo3,
                "tools/release_notes/addon_readme_zh.md",
                "# Addon v{{VERSION}}\n[Guide](https://github.com/CyberNova2333/starweave/blob/main/docs/guide/getting-started.md#first-room)\n",
            )
            built3 = pkg.build_release_package(repo3, tmp_path / "out3")
            with self.assertRaisesRegex(ValueError, "链接标签"):
                pkg.verify_archive_against_source(Path(str(built3["zip_path"])), repo3)

            # B-4: verify_release_package.py 在缺失伴随 .sha256 时必须 Fail-Closed 拒绝（隔离 Godot 环境并精确断言错误原因）
            import verify_release_package as verify_cli  # noqa: PLC0415

            no_sha_zip = tmp_path / "no_sidecar.zip"
            shutil.copy2(base_zip, no_sha_zip)
            fake_ver = subprocess.CompletedProcess(["godot", "--version"], 0, stdout="4.8.stable.official\n", stderr="")
            buf = io.StringIO()
            with (
                mock.patch.object(verify_cli, "_resolve_godot_bin", return_value="/fake/godot"),
                mock.patch.object(verify_cli, "_run", return_value=fake_ver),
                contextlib.redirect_stdout(buf),
            ):
                rc = verify_cli.main(["--zip", str(no_sha_zip), "--skip-source-check", "--json"])
            self.assertNotEqual(rc, 0)
            payload = json.loads(buf.getvalue())
            self.assertFalse(payload["ok"])
            self.assertIn("缺少 SHA-256 校验文件", payload["error"])

            # R2 B-1: 独立归档校验必须拦截隐式父目录大小写碰撞与任意顺序的文件/目录路径冲突
            # 1) 零目录条目 ZIP 中 Engine/x.gd 与 engine/... 隐式父目录大小写碰撞
            implicit_parent_zip = tmp_path / "implicit_parent_case.zip"
            shutil.copy2(base_zip, implicit_parent_zip)
            with zipfile.ZipFile(implicit_parent_zip, "a") as zf:
                zf.writestr("addons/starweave/Engine/x.gd", "extends RefCounted\n")
                zf.writestr("addons/starweave/Engine/x.gd.uid", "uid://x\n")
            with self.assertRaisesRegex(ValueError, "大小写路径碰撞"):
                pkg.verify_archive_standalone(implicit_parent_zip)

            # 2) 文件在同名目录条目之前（顺序敏感绕过防护）
            file_before_dir_zip = tmp_path / "file_before_dir.zip"
            shutil.copy2(base_zip, file_before_dir_zip)
            with zipfile.ZipFile(file_before_dir_zip, "a") as zf:
                zf.writestr("addons/starweave/engine/collide", "file-bytes")
                dinfo = zipfile.ZipInfo("addons/starweave/engine/collide/")
                dinfo.external_attr = (0o040755 & 0xFFFF) << 16
                zf.writestr(dinfo, b"")
            with self.assertRaisesRegex(ValueError, "文件与目录路径冲突"):
                pkg.verify_archive_standalone(file_before_dir_zip)

            # 3) 文件路径作为另一文件的隐式父目录前缀（file/sub.txt）
            file_as_parent_zip = tmp_path / "file_as_parent.zip"
            shutil.copy2(base_zip, file_as_parent_zip)
            with zipfile.ZipFile(file_as_parent_zip, "a") as zf:
                zf.writestr("addons/starweave/engine/collide", "file-bytes")
                zf.writestr("addons/starweave/engine/collide/sub.txt", "child-bytes")
            with self.assertRaisesRegex(ValueError, "文件与目录路径冲突"):
                pkg.verify_archive_standalone(file_as_parent_zip)

            # 4) 显式目录条目 fresh_dir/ + 大小写不同父目录文件 Fresh_Dir/x.gd
            dir_then_case_file_zip = tmp_path / "dir_then_case_file.zip"
            shutil.copy2(base_zip, dir_then_case_file_zip)
            with zipfile.ZipFile(dir_then_case_file_zip, "a") as zf:
                dinfo = zipfile.ZipInfo("addons/starweave/fresh_dir/")
                dinfo.external_attr = (0o040755 & 0xFFFF) << 16
                zf.writestr(dinfo, b"")
                zf.writestr("addons/starweave/Fresh_Dir/x.gd", "extends RefCounted\n")
                zf.writestr("addons/starweave/Fresh_Dir/x.gd.uid", "uid://x\n")
            with self.assertRaisesRegex(ValueError, "大小写路径碰撞"):
                pkg.verify_archive_standalone(dir_then_case_file_zip)

    def test_verify_script_godot_clean_diagnostic_distinction(self) -> None:
        """验证 _assert_godot_clean 拦截真实 Godot 报错与退出资源占用，同时放行正常环境告警。"""
        import verify_release_package as verify_cli  # noqa: PLC0415

        # 1. 正常 X11/Xvfb 环境提示不得误报
        ok_proc = subprocess.CompletedProcess(
            ["godot"],
            0,
            stdout=(
                "Godot Engine v4.8.stable.official\n"
                "WARNING: Failed to create wd.xic as the input method or its xim server may not have started yet.\n"
                "WARNING: Could not set V-Sync mode, as changing V-Sync mode is not supported by the graphics driver.\n"
                "[pkg-verify][PASS] ok\n"
            ),
            stderr="",
        )
        verify_cli._assert_godot_clean("正常环境告警", ok_proc, "[pkg-verify][PASS] ok")

        # 2. 退出码为 0 但包含资源占用、ObjectDB 泄漏或真实 ERROR: 行必须拦截
        for bad_label, stderr_line in (
            ("资源占用", "ERROR: 4 resources still in use at exit (run with --verbose for details)."),
            ("对象泄漏", "WARNING: 8 ObjectDB instances were leaked at exit (run with `--verbose` for details)."),
            ("RID泄漏", "WARNING: 2 RID allocations of type 'N10RendererRD' were leaked at exit."),
            ("通用错误", "ERROR: Invalid audio bus index."),
            ("用户错误", "USER ERROR: unexpected failure"),
        ):
            bad_proc = subprocess.CompletedProcess(["godot"], 0, stdout="[pkg-verify][PASS] ok\n", stderr=stderr_line + "\n")
            with self.assertRaisesRegex(RuntimeError, "真实 Godot 错误或退出资源占用诊断"):
                verify_cli._assert_godot_clean(bad_label, bad_proc, "[pkg-verify][PASS] ok")

    def test_item_conflict_does_not_hide_exit_failures(self) -> None:
        """同名类冲突是预期反例，其他脚本错误、异常退出及泄漏仍须阻断。"""
        import verify_release_package as verify_cli  # noqa: PLC0415

        marker = '[pkg-verify][conflict_probe] local_ok=true addon_ok=false bundle_ok=false\n'
        conflict = 'SCRIPT ERROR: Parse Error: Class "ItemResource" hides a global script class.'
        path = "res://addons/starweave/authoring/public/item_resource.gd"
        expected = (
            f"{conflict}\n    at: GDScript::reload ({path}:4)\n"
            f'ERROR: Failed to load script "{path}" with error "Parse error".\n'
        )

        def check(output: str, errors: str, code: int = 0) -> None:
            proc = subprocess.CompletedProcess(["godot"], code, stdout=output, stderr=errors)
            verify_cli._assert_godot_clean("同名类反例", proc, conflict, expect_item_conflict=True)

        check(marker, expected)
        for output, errors, code in (
            (marker, expected + "WARNING: ObjectDB instances were leaked at exit.\n", 0),
            (marker + "ERROR: Invalid audio bus index.\n", expected, 0),
            (marker, expected, 1),
            (marker, expected.replace(path, "res://unrelated.gd"), 0),
            (marker, "SCRIPT ERROR: Parse Error: Unexpected token.\n", 0),
            (marker, "", 0),
        ):
            with self.subTest(output=output, errors=errors, code=code), self.assertRaises(RuntimeError):
                check(output, errors, code)


if __name__ == "__main__":
    unittest.main()
