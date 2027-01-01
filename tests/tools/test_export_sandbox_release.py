# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""无密钥沙盒跨平台导出与随附许可归档工具的纯标准库单元测试（不依赖 Godot / Android SDK / 网络）。"""

from __future__ import annotations

import hashlib
import importlib.util
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MOD_PATH = ROOT / "tools" / "export_sandbox_release.py"

_spec = importlib.util.spec_from_file_location("export_sandbox_release", MOD_PATH)
assert _spec is not None and _spec.loader is not None
mod = importlib.util.module_from_spec(_spec)
sys.modules["export_sandbox_release"] = mod
_spec.loader.exec_module(mod)


class TestExportSandboxRelease(unittest.TestCase):
    def test_keyless_project_and_presets_enforce_official_identity_and_isolation(self) -> None:
        desk_proj = mod.render_project_godot(is_android=False, orientation=4)
        self.assertIn('config/name="Starweave Sandbox"', desk_proj)
        self.assertIn('config/icon="res://samples/sandbox/assets/icon.svg"', desk_proj)
        self.assertIn("window/handheld/orientation=4", desk_proj)
        self.assertNotIn("import_etc2_astc", desk_proj)

        and_proj = mod.render_project_godot(is_android=True, orientation=6)
        self.assertIn("window/handheld/orientation=6", and_proj)
        self.assertIn("textures/vram_compression/import_etc2_astc=true", and_proj)

        presets = mod.render_export_presets(
            app_id=mod.APP_ID,
            display_name=mod.APP_DISPLAY_NAME,
            version=mod.APP_VERSION,
            version_code=mod.ANDROID_VERSION_CODE,
            android_signed=False,
            android_arm64_only=True,
        )
        self.assertIn('application/bundle_identifier="io.github.cybernova2333.starweave.sandbox"', presets)
        self.assertIn('package/unique_name="io.github.cybernova2333.starweave.sandbox"', presets)
        self.assertIn("architectures/arm64-v8a=true", presets)
        self.assertIn("architectures/x86_64=false", presets)
        self.assertIn("package/signed=false", presets)
        self.assertIn("addons/starweave/editor/*", presets)
        self.assertIn("addons/starweave/LICENSE*", presets)
        self.assertIn("samples/sandbox/assets/LICENSES/KENNEY_*.txt", presets)
        self.assertIn(mod.ANDROID_TEMPLATE_LICENSE, presets)
        # 严格无密钥、无口令、无本机家目录绝对路径
        for forbidden in ("keystore/release", "keystore/release_password", "/home/", "/Users/", "C:\\"):
            self.assertNotIn(forbidden, presets)

    def test_archive_isolation_rejects_editor_leaks_and_missing_legal_files(self) -> None:
        clean_entries = [
            "samples/sandbox/main.tscn",
            *mod.REQUIRED_PACKAGED_LEGAL_PATHS,
        ]
        self.assertEqual(mod.inspect_archive_isolation(clean_entries, is_android=False), [])
        # 桌面导出包不得混入 Android 模板专属声明
        leaked_android_notice = [*clean_entries, mod.ANDROID_TEMPLATE_LICENSE]
        self.assertEqual(len(mod.inspect_archive_isolation(leaked_android_notice, is_android=False)), 1)
        # Android 导出包必须包含 Android 模板专属声明
        self.assertEqual(mod.inspect_archive_isolation(leaked_android_notice, is_android=True), [])
        self.assertEqual(len(mod.inspect_archive_isolation(clean_entries, is_android=True)), 1)

        leaked = [*clean_entries, "addons/starweave/editor/pack_workbench_panel.gd", "addons/starweave/plugin.gd"]
        errs = mod.inspect_archive_isolation(leaked)
        self.assertEqual(len(errs), 2, errs)

        missing_legal = [e for e in clean_entries if e != "addons/starweave/LICENSE"]
        errs_miss = mod.inspect_archive_isolation(missing_legal)
        self.assertEqual(len(errs_miss), 1, errs_miss)
        self.assertIn("addons/starweave/LICENSE", errs_miss[0])

    def test_platform_readmes_include_honest_signing_hardware_gaps_and_source_links(self) -> None:
        for plat, must_contain in (
            ("linux", ("./sandbox.x86_64", "实体游戏手柄", mod.SOURCE_REPO_URL)),
            ("windows", ("Authenticode", "SmartScreen", "Windows 11", mod.SOURCE_REPO_URL)),
            ("macos", ("Ad Hoc", "notarization=0", "请勿全面关闭系统安全保护", "CoreAudio", mod.SOURCE_REPO_URL)),
            ("android", ("arm64-v8a", "不支持后量子签名算法", "许可与声明", "ANDROID_TEMPLATE_NOTICES.txt", mod.SOURCE_REPO_URL)),
        ):
            txt = mod.render_sandbox_readme(
                platform=plat,
                version="0.1.0",
                app_id=mod.APP_ID,
                godot_version="4.8.stable",
                git_head="0" * 40,
                addon_sha256="a" * 64,
            )
            for token in must_contain:
                self.assertIn(token, txt, f"platform={plat} missing {token!r}")

    def test_desktop_and_macos_bundles_include_plain_licenses_and_preserve_macos_attrs(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            td = Path(tmp)
            fake_bin = td / "sandbox.x86_64"
            fake_pck = td / "sandbox.pck"
            fake_bin.write_bytes(b"ELF-FAKE")
            fake_pck.write_bytes(b"GDPC-FAKE")

            legal_items = mod.collect_plain_legal_bundle(
                ROOT,
                "Godot Engine MIT notice + runtime third-party notices\n",
                "README body\n",
            )
            out_linux = mod.build_desktop_bundle_zip(
                td / "out-linux.zip",
                [("sandbox.x86_64", fake_bin, True), ("sandbox.pck", fake_pck, False)],
                legal_items,
            )
            self.assertTrue(out_linux.with_name(out_linux.name + ".sha256").is_file())
            with zipfile.ZipFile(out_linux, "r") as zf:
                names = set(zf.namelist())
                self.assertIn("sandbox.x86_64", names)
                self.assertIn("LICENSE", names)
                self.assertIn("LICENSES/GODOT_RUNTIME_AND_THIRD_PARTY.txt", names)
                self.assertIn("LICENSES/KENNEY_1BIT_PACK_CC0.txt", names)
                self.assertNotIn("LICENSES/ANDROID_TEMPLATE_NOTICES.txt", names)
                self.assertIn("README-SANDBOX.txt", names)
                exec_mode = (zf.getinfo("sandbox.x86_64").external_attr >> 16) & 0o777
                self.assertEqual(exec_mode, 0o755)

            # 模拟 Godot macOS 导出的 ZIP（含可执行文件权限与符号链接）并核实原样保留
            raw_mac = td / "raw-mac.zip"
            with zipfile.ZipFile(raw_mac, "w") as zm:
                exec_info = zipfile.ZipInfo("Starweave Sandbox.app/Contents/MacOS/Starweave Sandbox")
                exec_info.create_system = 3
                exec_info.external_attr = (0o100755 & 0xFFFF) << 16
                zm.writestr(exec_info, b"MACHO-BIN")
                link_info = zipfile.ZipInfo("Starweave Sandbox.app/Contents/Frameworks/Current")
                link_info.create_system = 3
                link_info.external_attr = (0o120777 & 0xFFFF) << 16
                zm.writestr(link_info, b"A")

            out_mac = mod.build_macos_bundle_zip(td / "out-mac.zip", raw_mac, legal_items)
            with zipfile.ZipFile(out_mac, "r") as zf:
                self.assertEqual(zf.read("Starweave Sandbox.app/Contents/MacOS/Starweave Sandbox"), b"MACHO-BIN")
                self.assertEqual((zf.getinfo("Starweave Sandbox.app/Contents/MacOS/Starweave Sandbox").external_attr >> 16) & 0o170777, 0o100755)
                self.assertEqual((zf.getinfo("Starweave Sandbox.app/Contents/Frameworks/Current").external_attr >> 16) & 0o170777, 0o120777)
                self.assertIn("LICENSES/GODOT_RUNTIME_AND_THIRD_PARTY.txt", set(zf.namelist()))

            # 配套 LICENSES.zip（Android 模式附 ANDROID_TEMPLATE_NOTICES.txt）可独立生成并与校验和一致
            and_legal_items = mod.collect_plain_legal_bundle(
                ROOT,
                "Godot Engine MIT notice + runtime third-party notices\n",
                "README body\n",
                include_android_template_notices=True,
            )
            lic_zip = mod.build_licenses_companion_zip(td / "licenses.zip", and_legal_items)
            with zipfile.ZipFile(lic_zip, "r") as zf:
                self.assertIn("LICENSES/ANDROID_TEMPLATE_NOTICES.txt", set(zf.namelist()))
            sha_line = lic_zip.with_name(lic_zip.name + ".sha256").read_text(encoding="utf-8").strip()
            self.assertEqual(sha_line, f"{hashlib.sha256(lic_zip.read_bytes()).hexdigest()}  licenses.zip")

    def test_extract_screen_orientation_handles_decimal_and_hex_aapt2_formats(self) -> None:
        self.assertEqual(
            mod._extract_screen_orientation("A: http://schemas.android.com/apk/res/android:screenOrientation(0x0101001e)=11"),
            11,
        )
        self.assertEqual(
            mod._extract_screen_orientation("A: android:screenOrientation(0x0101001e)=(type 0x10)0xd"),
            13,
        )
        self.assertIsNone(mod._extract_screen_orientation("no orientation attr"))

    def test_atomic_zip_builders_preserve_existing_archive_and_clean_tmp_on_failure(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            td = Path(tmp)
            existing = td / "out-mac.zip"
            existing.write_bytes(b"ORIGINAL-GOOD-ARCHIVE")

            # 构造与顶层 LICENSE 发生跨平台大小写冲突的 macOS 归档
            bad_mac = td / "raw-mac-case-conflict.zip"
            with zipfile.ZipFile(bad_mac, "w") as zm:
                zm.writestr("license", b"lowercase-conflict")

            legal_items = [("LICENSE", b"AGPL"), ("README-SANDBOX.txt", b"README")]
            with self.assertRaises(ValueError):
                mod.build_macos_bundle_zip(existing, bad_mac, legal_items)

            # 原有效归档毫发无损，且无 .tmp 残留或伪 .sha256 生成
            self.assertEqual(existing.read_bytes(), b"ORIGINAL-GOOD-ARCHIVE")
            self.assertFalse(existing.with_name(existing.name + ".sha256").exists())
            self.assertEqual(list(td.glob("*.tmp.*")), [])

            # 桌面与许可归档亦拒绝大小写冲突并保留既有文件
            desk_out = td / "out-desk.zip"
            desk_out.write_bytes(b"DESK-KEEP")
            fake_bin = td / "sandbox.x86_64"
            fake_bin.write_bytes(b"ELF")
            with self.assertRaises(ValueError):
                mod.build_desktop_bundle_zip(
                    desk_out,
                    [("license", fake_bin, False)],
                    [("LICENSE", b"AGPL")],
                )
            self.assertEqual(desk_out.read_bytes(), b"DESK-KEEP")
            self.assertEqual(list(td.glob("*.tmp.*")), [])

            lic_out = td / "out-lic.zip"
            lic_out.write_bytes(b"LIC-KEEP")
            with self.assertRaises(ValueError):
                mod.build_licenses_companion_zip(lic_out, [("LICENSE", b"A"), ("license", b"B")])
            self.assertEqual(lic_out.read_bytes(), b"LIC-KEEP")
            self.assertEqual(list(td.glob("*.tmp.*")), [])

    def test_zip_slip_symlinks_and_escaping_macos_links_are_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            td = Path(tmp)
            # 1. Zip Slip (.. / absolute / backslash) 必须 Fail-Closed 拒绝
            for bad_name in ("../escape.txt", "/abs/path.txt", "a\\b.txt", "addons/starweave/.."):
                zpath = td / "bad.zip"
                with zipfile.ZipFile(zpath, "w") as zf:
                    zf.writestr(bad_name, b"evil")
                with self.assertRaises(ValueError, msg=f"should reject {bad_name!r}"):
                    mod._safe_extract_zip(zpath, td / "extract_out")

            # 2. 候选包内 Unix 符号链接条目必须拒绝
            zsym = td / "sym.zip"
            with zipfile.ZipFile(zsym, "w") as zf:
                info = zipfile.ZipInfo("addons/starweave/link.gd")
                info.create_system = 3
                info.external_attr = (0o120777 & 0xFFFF) << 16
                zf.writestr(info, b"/etc/passwd")
            with self.assertRaises(ValueError):
                mod._safe_extract_zip(zsym, td / "extract_sym")

            # 3. 沙盒源码目录包含符号链接必须拒绝（禁止静默解引用仓外文件）
            outside = td / "secret.txt"
            outside.write_text("SECRET", encoding="utf-8")
            sandbox_dir = td / "sandbox_with_link"
            sandbox_dir.mkdir()
            (sandbox_dir / "leak.txt").symlink_to(outside)
            with self.assertRaises(ValueError):
                mod._reject_symlinks_under(sandbox_dir)

            # 4. macOS 归档内指向越出归档根的符号链接必须拒绝
            bad_mac_link = td / "raw-mac-escape-link.zip"
            with zipfile.ZipFile(bad_mac_link, "w") as zm:
                linfo = zipfile.ZipInfo("Starweave Sandbox.app/Contents/badlink")
                linfo.create_system = 3
                linfo.external_attr = (0o120777 & 0xFFFF) << 16
                zm.writestr(linfo, b"../../../outside")
            with self.assertRaises(ValueError):
                mod.build_macos_bundle_zip(td / "never.zip", bad_mac_link, [("LICENSE", b"AGPL")])
            self.assertFalse((td / "never.zip").exists())

    def test_verify_before_commit_apk_leaves_no_output_on_violation(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            td = Path(tmp)
            # 构造残留编辑器脚本的暂存 APK
            bad_staged = td / "staged.apk"
            with zipfile.ZipFile(bad_staged, "w") as zf:
                zf.writestr("lib/arm64-v8a/libgodot_android.so", b"SO")
                for req in (*mod.REQUIRED_PACKAGED_LEGAL_PATHS, mod.ANDROID_TEMPLATE_LICENSE):
                    zf.writestr(f"assets/{req}", b"LEGAL")
                zf.writestr("assets/addons/starweave/editor/pack_workbench_panel.gd", b"LEAK")

            final_apk = td / "out" / "release.apk"
            with self.assertRaises(RuntimeError):
                mod._commit_verified_apk(
                    bad_staged,
                    final_apk,
                    Path("/nonexistent/aapt2"),
                    expected_app_id=mod.APP_ID,
                    expected_debuggable=False,
                    expected_orientation=4,
                    arm64_only=True,
                )
            self.assertFalse(final_apk.exists())
            self.assertFalse(final_apk.with_name(final_apk.name + ".sha256").exists())

            # 构造 global_script_class_cache.cfg 残留编辑器路径的暂存 APK
            bad_cache_staged = td / "staged_cache.apk"
            with zipfile.ZipFile(bad_cache_staged, "w") as zf:
                zf.writestr("lib/arm64-v8a/libgodot_android.so", b"SO")
                for req in (*mod.REQUIRED_PACKAGED_LEGAL_PATHS, mod.ANDROID_TEMPLATE_LICENSE):
                    zf.writestr(f"assets/{req}", b"LEGAL")
                zf.writestr(
                    "assets/.godot/global_script_class_cache.cfg",
                    b'list=[{"path": "res://addons/starweave/editor/foo.gd"}]',
                )
            with self.assertRaises(RuntimeError):
                mod._commit_verified_apk(
                    bad_cache_staged,
                    final_apk,
                    Path("/nonexistent/aapt2"),
                    expected_app_id=mod.APP_ID,
                    expected_debuggable=False,
                    expected_orientation=4,
                    arm64_only=True,
                )
            self.assertFalse(final_apk.exists())

    def test_dirty_readme_explicit_cli_fail_closed_and_numeric_build_tools_sort(self) -> None:
        dirty_txt = mod.render_sandbox_readme(
            platform="linux",
            version="0.1.0",
            app_id=mod.APP_ID,
            godot_version="4.8.stable",
            git_head="0" * 40,
            addon_sha256="a" * 64,
            git_dirty=True,
        )
        self.assertIn("含未提交工作区变更", dirty_txt)
        clean_txt = mod.render_sandbox_readme(
            platform="linux",
            version="0.1.0",
            app_id=mod.APP_ID,
            godot_version="4.8.stable",
            git_head="0" * 40,
            addon_sha256="a" * 64,
            git_dirty=False,
        )
        self.assertNotIn("含未提交工作区变更", clean_txt)

        # 显式传入不存在路径必须 Fail-Closed，绝不回退环境变量或 PATH
        with self.assertRaises(RuntimeError):
            mod._resolve_godot_bin("/definitely/missing/godot-4.8-bin")
        with self.assertRaises(RuntimeError):
            mod._resolve_godot_bin("   ")
        with self.assertRaises(RuntimeError):
            mod._resolve_android_sdk("/definitely/missing/android-sdk-dir")
        with self.assertRaises(RuntimeError):
            mod._resolve_android_sdk("   ")

        # 数值版本排序：36.10.0 > 36.9.0，正式版 36.1.0 > 36.1.0-rc1
        with tempfile.TemporaryDirectory() as tmp:
            sdk = Path(tmp)
            for ver in ("36.9.0", "36.10.0-rc1", "36.10.0"):
                d = sdk / "build-tools" / ver
                d.mkdir(parents=True)
                (d / "aapt2").write_bytes(b"bin")
            chosen = mod._find_latest_build_tool(sdk, "aapt2")
            self.assertEqual(chosen.parent.name, "36.10.0")

    def test_commit_verified_apk_removes_stale_idsig_sidecar(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            td = Path(tmp)
            staged = td / "staged.apk"
            staged.write_bytes(b"NEW-APK-BYTES")
            final_apk = td / "out" / "sandbox.apk"
            final_apk.parent.mkdir(parents=True, exist_ok=True)
            final_apk.write_bytes(b"OLD-APK-BYTES")
            stale_idsig = final_apk.with_name(final_apk.name + ".idsig")
            stale_idsig.write_bytes(b"STALE-V4-IDSIG")

            orig_verify = mod._verify_apk_structure
            try:
                mod._verify_apk_structure = lambda *_a, **_kw: {
                    "file": staged.name,
                    "bytes": staged.stat().st_size,
                    "sha256": mod.sha256_file(staged),
                    "app_id": mod.APP_ID,
                    "abis": ["arm64-v8a"],
                    "debuggable": False,
                    "screen_orientation": 11,
                    "assets_count": 10,
                    "editor_leaks": 0,
                }
                info = mod._commit_verified_apk(
                    staged,
                    final_apk,
                    Path("/unused/aapt2"),
                    expected_app_id=mod.APP_ID,
                    expected_debuggable=False,
                    expected_orientation=4,
                    arm64_only=True,
                )
            finally:
                mod._verify_apk_structure = orig_verify

            self.assertEqual(final_apk.read_bytes(), b"NEW-APK-BYTES")
            self.assertFalse(stale_idsig.exists(), "提交新 APK 后必须清理陈旧的同名 .idsig 伴随文件")
            self.assertEqual(info["sha256"], hashlib.sha256(b"NEW-APK-BYTES").hexdigest())
            self.assertTrue(final_apk.with_name(final_apk.name + ".sha256").is_file())


if __name__ == "__main__":
    unittest.main()
