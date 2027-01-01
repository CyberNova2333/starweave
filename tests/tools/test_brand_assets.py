#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""品牌母版与文档站派生资源一致性测试（纯标准库）。"""

from __future__ import annotations

import re
import struct
import unittest
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def png_size(path: Path) -> tuple[int, int, int, int]:
    raw = path.read_bytes()
    if raw[:8] != b"\x89PNG\r\n\x1a\n" or raw[12:16] != b"IHDR":
        raise AssertionError(f"不是有效 PNG：{path}")
    width, height, bit_depth, color_type = struct.unpack(">IIBB", raw[16:26])
    return width, height, bit_depth, color_type


def _decode_rgba(path: Path) -> tuple[int, int, bytes]:
    raw = path.read_bytes()
    pos = 8
    width = height = 0
    idat = bytearray()
    while pos + 12 <= len(raw):
        length = struct.unpack_from(">I", raw, pos)[0]
        kind = raw[pos + 4 : pos + 8]
        body = raw[pos + 8 : pos + 8 + length]
        pos += 12 + length
        if kind == b"IHDR":
            width, height, depth, color_type, _c, _f, interlace = struct.unpack(">IIBBBBB", body)
            if depth != 8 or color_type != 6 or interlace != 0:
                raise AssertionError(f"非 8 位非交错 RGBA PNG：{path}")
        elif kind == b"IDAT":
            idat.extend(body)
        elif kind == b"IEND":
            break
    bpp = 4
    stride = width * bpp
    stream = zlib.decompress(bytes(idat))
    previous = bytearray(stride)
    rgba = bytearray(stride * height)
    for y in range(height):
        offset = y * (stride + 1)
        ftype = stream[offset]
        line = bytearray(stream[offset + 1 : offset + 1 + stride])
        for i in range(stride):
            left = line[i - bpp] if i >= bpp else 0
            up = previous[i]
            up_left = previous[i - bpp] if i >= bpp else 0
            if ftype == 1:
                line[i] = (line[i] + left) & 0xFF
            elif ftype == 2:
                line[i] = (line[i] + up) & 0xFF
            elif ftype == 3:
                line[i] = (line[i] + ((left + up) >> 1)) & 0xFF
            elif ftype == 4:
                p = left + up - up_left
                pa, pb, pc = abs(p - left), abs(p - up), abs(p - up_left)
                predictor = left if pa <= pb and pa <= pc else (up if pb <= pc else up_left)
                line[i] = (line[i] + predictor) & 0xFF
            elif ftype != 0:
                raise AssertionError(f"未知 PNG 过滤器：{ftype}")
        rgba[y * stride : (y + 1) * stride] = line
        previous = line
    return width, height, bytes(rgba)


def _premultiply(rgba: bytes) -> bytes:
    # SVG 独立栅格化会改变边缘的透明度。先按透明度加权，避免把半透明像素当成实色。
    out = bytearray(rgba)
    for i in range(0, len(out), 4):
        alpha = out[i + 3]
        for ch in range(i, i + 3):
            out[ch] = (out[ch] * alpha + 127) // 255
    return bytes(out)


def _box_downsample(src: bytes, sw: int, sh: int, dw: int, dh: int) -> bytes:
    out = bytearray(dw * dh * 4)
    scale_x = sw / dw
    scale_y = sh / dh
    for dy in range(dh):
        y0 = dy * scale_y
        y1 = (dy + 1) * scale_y
        for dx in range(dw):
            x0 = dx * scale_x
            x1 = (dx + 1) * scale_x
            acc = [0.0, 0.0, 0.0, 0.0]
            total = 0.0
            for sy in range(int(y0), min(sh, int(y1) + 1)):
                wy = min(y1, sy + 1) - max(y0, sy)
                if wy <= 0:
                    continue
                for sx in range(int(x0), min(sw, int(x1) + 1)):
                    wx = min(x1, sx + 1) - max(x0, sx)
                    if wx <= 0:
                        continue
                    weight = wx * wy
                    total += weight
                    offset = (sy * sw + sx) * 4
                    for ch in range(4):
                        acc[ch] += src[offset + ch] * weight
            dst = (dy * dw + dx) * 4
            for ch in range(4):
                out[dst + ch] = max(0, min(255, round(acc[ch] / total)))
    return bytes(out)


def _mean_channel_error(first: bytes, second: bytes) -> float:
    return sum(abs(a - b) for a, b in zip(first, second)) / len(first)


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

    def test_derived_icons_match_master_pixels(self) -> None:
        sw, sh, master = _decode_rgba(ROOT / "brand/logo.png")
        master = _premultiply(master)
        for rel, max_mae in (
            ("docs-site/public/brand/icon-32.png", 6.0),
            ("docs-site/public/brand/icon-180.png", 2.0),
        ):
            with self.subTest(path=rel):
                w, h, actual = _decode_rgba(ROOT / rel)
                expected = _box_downsample(master, sw, sh, w, h)
                actual = _premultiply(actual)
                # 分通道核对颜色和每个位置的覆盖率，防止透明度误差被其他通道平均掉。
                for ch in range(4):
                    self.assertLess(_mean_channel_error(expected[ch::4], actual[ch::4]), max_mae)
                for corner in (0, w - 1, (h - 1) * w, w * h - 1):
                    self.assertEqual(actual[corner * 4 + 3], 0)


if __name__ == "__main__":
    unittest.main()
