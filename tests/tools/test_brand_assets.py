#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""品牌母版与文档站派生资源一致性测试（纯标准库）。"""

from __future__ import annotations

import re
import struct
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def png_size(path: Path) -> tuple[int, int, int, int]:
    raw = path.read_bytes()
    if raw[:8] != b"\x89PNG\r\n\x1a\n" or raw[12:16] != b"IHDR":
        raise AssertionError(f"不是有效 PNG：{path}")
    width, height, bit_depth, color_type = struct.unpack(">IIBB", raw[16:26])
    return width, height, bit_depth, color_type


class TestBrandAssets(unittest.TestCase):
    def test_svg_master_is_self_contained(self) -> None:
        text = (ROOT / "brand/logo.svg").read_text(encoding="utf-8")
        self.assertIn('viewBox="0 0 512 512"', text)
        self.assertIn('width="512"', text)
        self.assertIn('height="512"', text)
        self.assertNotIn("<image", text.lower())
        self.assertNotIn("<text", text.lower())
        urls = re.findall(r"url\(([^)]+)\)", text, re.IGNORECASE)
        self.assertEqual(urls, [])
        hrefs = re.findall(r"(?:href|xlink:href)\s*=\s*['\"]([^'\"]+)", text, re.IGNORECASE)
        self.assertEqual(hrefs, [])

    def test_gdignore_and_exact_derivatives(self) -> None:
        self.assertTrue((ROOT / "brand/.gdignore").is_file())
        master_svg = (ROOT / "brand/logo.svg").read_bytes()
        master_png = (ROOT / "brand/logo.png").read_bytes()
        self.assertEqual((ROOT / "docs-site/public/favicon.svg").read_bytes(), master_svg)
        self.assertEqual((ROOT / "docs-site/public/brand/logo.png").read_bytes(), master_png)

    def test_png_dimensions_and_alpha(self) -> None:
        for rel, expected in (
            ("brand/logo.png", (512, 512)),
            ("docs-site/public/brand/logo.png", (512, 512)),
            ("docs-site/public/brand/icon-32.png", (32, 32)),
            ("docs-site/public/brand/icon-180.png", (180, 180)),
        ):
            with self.subTest(path=rel):
                width, height, depth, color_type = png_size(ROOT / rel)
                self.assertEqual((width, height), expected)
                self.assertEqual(depth, 8)
                self.assertEqual(color_type, 6, "必须保留 RGBA 透明通道")


if __name__ == "__main__":
    unittest.main()
