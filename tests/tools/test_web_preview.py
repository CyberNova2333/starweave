#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""网页预览构建与验收工具的纯标准库单元测试（不依赖 Godot、Playwright 或 Node）。"""

from __future__ import annotations

import json
import os
from pathlib import Path
import re
import struct
import sys
import tempfile
import unittest
import zlib

ROOT = Path(__file__).resolve().parents[2]
TOOLS_DIR = ROOT / "tools"
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

import build_web_preview as builder
import verify_web_preview as verifier


def _make_png_rgba(width: int, height: int, pixels: bytes, filter_type: int) -> bytes:
    bpp = 4
    stride = width * bpp
    rows = []
    previous = bytes(stride)
    for y in range(height):
        row = pixels[y * stride : (y + 1) * stride]
        encoded = bytearray(stride)
        for i in range(stride):
            left = row[i - bpp] if i >= bpp else 0
            up = previous[i]
            up_left = previous[i - bpp] if i >= bpp else 0
            if filter_type == 0:
                value = row[i]
            elif filter_type == 1:
                value = (row[i] - left) & 0xFF
            elif filter_type == 2:
                value = (row[i] - up) & 0xFF
            elif filter_type == 3:
                value = (row[i] - ((left + up) >> 1)) & 0xFF
            else:
                value = (row[i] - verifier._paeth(left, up, up_left)) & 0xFF
            encoded[i] = value
        rows.append(bytes([filter_type]) + bytes(encoded))
        previous = row

    def chunk(kind: bytes, body: bytes) -> bytes:
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(b"".join(rows))) + chunk(b"IEND", b"")


class TestWebPreviewStaticChecks(unittest.TestCase):
    def test_web_project_and_preset_are_single_thread_and_isolated(self) -> None:
        project = builder.render_web_project_godot(plugin_version="0.2.0-dev", engine_version="0.2.0")
        self.assertIn('config/version="0.2.0"', project)
        self.assertIn('config/icon="res://preview_brand/logo.png"', project)
        self.assertIn('boot_splash/image="res://preview_brand/logo.png"', project)
        self.assertIn('theme/custom_font="res://preview_fonts/cjk_regular.otf"', project)
        self.assertIn("textures/vram_compression/import_etc2_astc=true", project)
        self.assertIn('renderer/rendering_method="gl_compatibility"', project)
        self.assertNotIn("samples/sandbox/assets/icon.svg", project)

        initial_project = builder.render_web_project_godot(
            plugin_version="0.1.0", engine_version="0.1.0", initial_import=True
        )
        self.assertNotIn("theme/custom_font", initial_project)
        self.assertNotIn("config/icon", initial_project)
        self.assertIn("import_etc2_astc=true", initial_project)

        presets = builder.render_web_export_presets()
        self.assertIn("variant/thread_support=false", presets)
        self.assertIn("variant/extensions_support=false", presets)
        self.assertIn("progressive_web_app/enabled=false", presets)
        self.assertIn("html/export_icon=true", presets)
        self.assertIn("preview_fonts/*.txt", presets)
        self.assertIn("addons/starweave/editor/*", presets)
        self.assertIn(builder.native_export.ANDROID_TEMPLATE_LICENSE, presets)

        native_project = (ROOT / "project.godot").read_text(encoding="utf-8")
        self.assertIn('config/icon="res://samples/sandbox/assets/icon.svg"', native_project)

    def test_font_provenance_and_codepoint_collection(self) -> None:
        info = builder.verify_font_provenance(ROOT)
        self.assertEqual(info["bytes"], 591748)
        self.assertEqual(
            info["sha256"],
            "8e44c41d1b492034e1626b240ba6088aba9e9203bfc9204a4613be9cad15e6b2",
        )
        codepoints = builder.collect_preview_codepoints(ROOT)
        for ch in "雾灯村（），。Starweave":
            self.assertIn(ord(ch), codepoints)
        for control in (9, 10, 13):
            self.assertNotIn(control, codepoints)

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "web_preview/fonts").mkdir(parents=True)
            (root / builder.FONT_REL).write_bytes((ROOT / builder.FONT_REL).read_bytes())
            (root / builder.FONT_LICENSE_REL).write_text("OFL 1.1 但哈希错误", encoding="utf-8")
            with self.assertRaises(ValueError):
                builder.verify_font_provenance(root)

    def _make_valid_site(self, root: Path, commit: str = "a" * 40) -> dict:
        site = root / "site"
        for rel in builder.REQUIRED_SITE_FILES:
            target = site / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(f"payload:{rel}".encode("utf-8"))
        return builder.write_manifest(
            site,
            {
                "source_commit": commit,
                "source_dirty": False,
                "plugin_version": "0.1.0",
                "engine_version": "0.1.0",
                "thread_support": False,
                "extensions_support": False,
            },
        )

    def test_manifest_roundtrip_tamper_and_extra_files_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            manifest = self._make_valid_site(root)
            site = root / "site"
            self.assertEqual(builder.verify_manifest(site, "a" * 40), manifest)
            with self.assertRaises(ValueError):
                builder.verify_manifest(site, "b" * 40)

            target = site / "index.html"
            original = target.read_bytes()
            target.write_bytes(b"tampered")
            with self.assertRaises(ValueError):
                builder.verify_manifest(site)
            target.write_bytes(original)

            (site / "extra.js").write_text("extra", encoding="utf-8")
            with self.assertRaises(ValueError):
                builder.verify_manifest(site)
            (site / "extra.js").unlink()

            (site / ".hidden").write_text("hidden", encoding="utf-8")
            with self.assertRaises(ValueError):
                builder.verify_manifest(site)
            (site / ".hidden").unlink()

            link = site / "brand" / "linked.svg"
            link.symlink_to(site / "brand/logo.svg")
            with self.assertRaises(ValueError):
                builder.verify_manifest(site)

            link_root = root / "linked-site"
            link_root.symlink_to(site, target_is_directory=True)
            with self.assertRaises(ValueError):
                builder.verify_manifest(link_root)

    def test_manifest_data_rejects_invalid_or_missing_entries(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            manifest = self._make_valid_site(Path(tmp))
            bad = dict(manifest)
            bad["thread_support"] = True
            with self.assertRaises(ValueError):
                builder.validate_manifest_data(bad)
            bad_path = dict(manifest)
            bad_path["files"] = dict(manifest["files"])
            bad_path["files"]["../escape"] = {"bytes": 1, "sha256": "0" * 64}
            with self.assertRaises(ValueError):
                builder.validate_manifest_data(bad_path)

    def test_publish_refuses_unowned_or_symlink_destination_and_replaces_owned(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._make_valid_site(root)
            staged = root / "site"
            unowned = root / "keep-me"
            unowned.mkdir()
            (unowned / "important.txt").write_text("do not remove", encoding="utf-8")
            with self.assertRaises(ValueError):
                builder._publish_staged_directory(staged, unowned)
            self.assertEqual((unowned / "important.txt").read_text(encoding="utf-8"), "do not remove")

            victim = root / "victim"
            victim.mkdir()
            (victim / "safe.txt").write_text("safe", encoding="utf-8")
            link_dest = root / "link-dest"
            link_dest.symlink_to(victim, target_is_directory=True)
            with self.assertRaises(ValueError):
                builder._publish_staged_directory(staged, link_dest)
            self.assertTrue((victim / "safe.txt").is_file())

            destination = root / "published"
            destination.mkdir()
            (destination / builder.PREVIEW_MANIFEST_NAME).write_text('{"schema_version": 1}\n', encoding="utf-8")
            (destination / "old.txt").write_text("old", encoding="utf-8")
            builder._publish_staged_directory(staged, destination)
            self.assertTrue((destination / "index.html").is_file())
            self.assertFalse((destination / "old.txt").exists())
            self.assertFalse(list(root.glob(".published.backup.*")))

    def test_png_filters_diff_and_color_sampling(self) -> None:
        width, height = 7, 5
        stride = width * 4
        pixels = bytes((i * 37 + (i // stride) * 53 + (i % 4) * 19) % 256 for i in range(height * stride))
        decoded_target = bytes(
            value for y in range(height) for x in range(width)
            for value in (pixels[y * stride + x * 4], pixels[y * stride + x * 4 + 1], pixels[y * stride + x * 4 + 2])
        )
        reference_png = None
        for filter_type in range(5):
            with self.subTest(filter_type=filter_type):
                png = _make_png_rgba(width, height, pixels, filter_type)
                w, h, rgb = verifier.decode_png_rgb(png)
                self.assertEqual((w, h), (width, height))
                self.assertEqual(rgb, decoded_target)
                if reference_png is None:
                    reference_png = png
        self.assertIsNotNone(reference_png)
        assert reference_png is not None
        self.assertEqual(verifier.image_diff_ratio(reference_png, reference_png), 0.0)
        self.assertGreater(verifier.sample_unique_colors(reference_png), 10)

    def test_local_remote_hash_verification_and_tamper_failure(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            manifest = self._make_valid_site(root)
            site = root / "site"
            expected_manifest = site / builder.PREVIEW_MANIFEST_NAME
            with verifier.local_preview_server(site) as base_url:
                normalized, loaded = verifier.verify_remote_files(
                    base_url,
                    expected_manifest=expected_manifest,
                    expected_commit="a" * 40,
                )
                self.assertEqual(normalized, base_url)
                self.assertEqual(loaded, manifest)
                (site / "index.html").write_bytes(b"changed after manifest")
                with self.assertRaises(ValueError):
                    verifier.verify_remote_files(
                        base_url,
                        expected_manifest=expected_manifest,
                        expected_commit="a" * 40,
                    )
                manifest["source_dirty"] = True
                dirty_manifest = root / "dirty-manifest.json"
                dirty_manifest.write_text(json.dumps(manifest, ensure_ascii=False, sort_keys=True, indent=2) + "\n", encoding="utf-8")
                expected_manifest.write_bytes(dirty_manifest.read_bytes())
                with self.assertRaises(ValueError):
                    verifier.verify_remote_files(
                        base_url,
                        expected_manifest=dirty_manifest,
                        expected_commit="a" * 40,
                    )

    def test_save_position_extraction_and_comparison(self) -> None:
        envelope = {
            "payload": {
                "world": {
                    "location": {
                        "map_id": "base:village",
                        "entry_id": "north",
                        "placement": {"x": 123.25, "y": 210},
                    }
                }
            }
        }
        pos = verifier._extract_save_position(envelope)
        self.assertIsNotNone(pos)
        assert pos is not None
        self.assertTrue(verifier._positions_close(pos, {**pos, "x": pos["x"] + 1.0}))
        self.assertFalse(verifier._positions_close(pos, {**pos, "x": pos["x"] + 5.0}))
        self.assertFalse(verifier._positions_close(pos, {**pos, "map_id": "base:cavern"}))
        self.assertIsNone(verifier._extract_save_position({"payload": {"world": {"location": {"placement": {"x": True, "y": 1}}}}}))
        self.assertIsNone(verifier._extract_save_position({"payload": {}}))

    def test_landing_and_workflow_contracts(self) -> None:
        site_dir = ROOT / "web_preview/site"
        landing_fragment = (site_dir / "landing.html").read_text(encoding="utf-8")
        sources_fragment = (site_dir / "sources.html").read_text(encoding="utf-8")
        for fragment in (landing_fragment, sources_fragment):
            self.assertNotIn("<script", fragment.lower())
            self.assertNotIn("<style", fragment.lower())
            self.assertNotRegex(fragment, r"(?i)\sstyle\s*=")
        self.assertIn("__DOCS_URL__", landing_fragment)
        self.assertIn("__ROOT__game/index.html", landing_fragment)
        self.assertNotIn("__SOURCE_COMMIT", landing_fragment)
        self.assertNotIn("preview-release.json", landing_fragment)
        for token in (
            "__SOURCE_COMMIT__",
            "__SOURCE_COMMIT_SHORT__",
            "__SOURCE_COMMIT_URL__",
            "__SOURCE_ARCHIVE_URL__",
            "__SOURCE_STATE_LABEL__",
        ):
            self.assertIn(token, sources_fragment)
        self.assertTrue((ROOT / "web_preview/.gdignore").is_file())

        commit = "a" * 40
        docs_url = "https://docs.cbnv.me/starweave/"
        with tempfile.TemporaryDirectory() as tmp:
            stage = Path(tmp) / "stage"
            stage.mkdir()
            builder._build_landing(
                ROOT,
                stage,
                plugin_version="0.1.0",
                source_commit=commit,
                source_dirty=False,
                docs_url=docs_url,
            )
            built_html = (stage / "index.html").read_text(encoding="utf-8")
            sources_html = (stage / "sources/index.html").read_text(encoding="utf-8")
            preview_css = (stage / "preview.css").read_text(encoding="utf-8")
            for rendered in (built_html, sources_html):
                self.assertNotRegex(rendered, r"__[A-Z][A-Z0-9_]+__")
                self.assertNotRegex(rendered, r"(?i)\sstyle\s*=")
                self.assertNotIn("<style", rendered.lower())
                self.assertIn("style-src 'self'", rendered)
                self.assertIn("script-src 'self'", rendered)
                self.assertIn(f'href="{docs_url}"', rendered)
            self.assertEqual(re.findall(r"<script\b[^>]*>", built_html), ['<script src="./preview.js">'])
            self.assertEqual(re.findall(r"<script\b[^>]*>", sources_html), ['<script src="../preview.js">'])
            self.assertNotIn(commit, built_html)
            self.assertNotIn(commit[:12], built_html)
            self.assertNotIn("preview-release.json", built_html)
            self.assertNotIn("构建状态", built_html)
            self.assertIn('href="./game/index.html"', built_html)
            self.assertIn(commit, sources_html)
            self.assertIn(commit[:12], sources_html)
            self.assertIn("preview-release.json", sources_html)
            self.assertIn("--docs-primary: #0c5cab", preview_css)
            self.assertNotIn("@import", preview_css.lower())
            self.assertIsNone(re.search(r"url\(\s*['\"]?(?:https?:)?//", preview_css, re.IGNORECASE))
            for name in builder.THEME_FONT_FILES:
                self.assertTrue((stage / "fonts" / name).is_file(), name)
            self.assertTrue((stage / "brand/logo.png").is_file())
            self.assertTrue((stage / "brand/logo.svg").is_file())

    def test_theme_shell_and_docs_url_guards(self) -> None:
        self.assertEqual(builder.DEFAULT_DOCS_URL, "https://docs.cbnv.me/starweave/")
        self.assertEqual(builder._validate_docs_url("https://docs.cbnv.me/starweave/"), "https://docs.cbnv.me/starweave/")
        for bad in (
            "http://docs.cbnv.me/starweave/",
            "https://user:pw@example.com/starweave/",
            "https://docs.cbnv.me/starweave/?x=1",
            "https://docs.cbnv.me/starweave/#top",
            "javascript:alert(1)",
            "/starweave/",
        ):
            with self.assertRaises(ValueError, msg=bad):
                builder._validate_docs_url(bad)
        _, toggle_html = builder._theme_assets(ROOT)
        for bad_body in ('<p style="color:red">x</p>', "<style>p{color:red}</style>"):
            with self.assertRaises(ValueError):
                builder._render_shell(
                    title="测试",
                    prefix="./",
                    docs_url="https://docs.cbnv.me/starweave/",
                    active="home",
                    body_html=bad_body,
                    toggle_html=toggle_html,
                )

    def test_web_preview_workflow_contracts(self) -> None:
        workflow = (ROOT / ".github/workflows/web_preview.yml").read_text(encoding="utf-8")
        auto_trigger_re = re.compile(r"(?m)^\s*['\"]?(?:push|pull_request)['\"]?\s*:")

        def manual_dispatch_only(text: str) -> bool:
            if auto_trigger_re.search(text):
                return False
            lines = text.splitlines()
            on_indices = [i for i, line in enumerate(lines) if re.fullmatch(r"on:\s*(?:#.*)?", line)]
            if len(on_indices) != 1:
                return False
            start = on_indices[0] + 1
            end = next(
                (i for i in range(start, len(lines)) if lines[i] and not lines[i].startswith((" ", "\t", "#"))),
                len(lines),
            )
            event_keys = []
            for raw in lines[start:end]:
                clean = raw.split("#", 1)[0]
                if not clean.strip():
                    continue
                indent = len(clean) - len(clean.lstrip(" "))
                if indent == 2:
                    event_keys.append(clean.strip())
            return event_keys == ["workflow_dispatch:"]

        self.assertTrue(manual_dispatch_only(workflow))
        indented_trigger = workflow.replace("  workflow_dispatch:\n", "    workflow_dispatch:\n    push:\n")
        flow_comment_trigger = workflow.replace("on:\n", "on: [push, workflow_dispatch] #  workflow_dispatch:\n", 1)
        self.assertFalse(manual_dispatch_only(indented_trigger))
        self.assertFalse(manual_dispatch_only(flow_comment_trigger))
        self.assertIn("  workflow_dispatch:", workflow)
        self.assertIn("@sha256:3de745b23fc4b33fccbcb3f592ee52dd5c80ce79f19f839c825ce23364e403c1", workflow)
        for uses in re.findall(r"(?m)^\s*uses:\s*([^\s#]+)", workflow):
            self.assertRegex(uses, r"@[0-9a-f]{40}$")


if __name__ == "__main__":
    unittest.main()
