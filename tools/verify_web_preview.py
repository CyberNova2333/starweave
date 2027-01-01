#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""Starweave 网页预览产物的清单、公网哈希与真实浏览器试玩验收（不进入三层门禁）。"""

from __future__ import annotations

import argparse
from contextlib import contextmanager
from functools import partial
import hashlib
import json
import math
import os
from pathlib import Path
import struct
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import zlib
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

TOOLS_DIR = Path(__file__).resolve().parent
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

import build_web_preview as preview_build

LOCAL_HTTP_HOST = "127.0.0.1"


def _paeth(a: int, b: int, c: int) -> int:
    p = a + b - c
    pa = abs(p - a)
    pb = abs(p - b)
    pc = abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c


def decode_png_rgb(data: bytes) -> tuple[int, int, bytes]:
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("截图不是 PNG。")
    pos = 8
    width = height = 0
    color_type = bit_depth = interlace = 0
    idat = bytearray()
    while pos + 12 <= len(data):
        length = struct.unpack_from(">I", data, pos)[0]
        kind = data[pos + 4 : pos + 8]
        body = data[pos + 8 : pos + 8 + length]
        pos += 12 + length
        if kind == b"IHDR":
            width, height, bit_depth, color_type, _comp, _filter, interlace = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            idat.extend(body)
        elif kind == b"IEND":
            break
    if bit_depth != 8 or color_type not in (2, 6) or interlace != 0 or width <= 0 or height <= 0:
        raise ValueError(f"不支持的截图 PNG 格式：depth={bit_depth}, type={color_type}, interlace={interlace}")
    bpp = 4 if color_type == 6 else 3
    stride = width * bpp
    raw = zlib.decompress(bytes(idat))
    if len(raw) != (stride + 1) * height:
        raise ValueError("PNG 解压长度与尺寸不符。")
    rows: list[bytearray] = []
    previous = bytearray(stride)
    offset = 0
    for _y in range(height):
        filter_type = raw[offset]
        line = bytearray(raw[offset + 1 : offset + 1 + stride])
        offset += stride + 1
        for i in range(stride):
            left = line[i - bpp] if i >= bpp else 0
            up = previous[i]
            up_left = previous[i - bpp] if i >= bpp else 0
            if filter_type == 1:
                line[i] = (line[i] + left) & 0xFF
            elif filter_type == 2:
                line[i] = (line[i] + up) & 0xFF
            elif filter_type == 3:
                line[i] = (line[i] + ((left + up) >> 1)) & 0xFF
            elif filter_type == 4:
                line[i] = (line[i] + _paeth(left, up, up_left)) & 0xFF
            elif filter_type != 0:
                raise ValueError(f"未知 PNG 行过滤器：{filter_type}")
        rows.append(line)
        previous = line
    rgb = bytearray(width * height * 3)
    dst = 0
    for row in rows:
        for x in range(width):
            src = x * bpp
            rgb[dst : dst + 3] = row[src : src + 3]
            dst += 3
    return width, height, bytes(rgb)


def image_diff_ratio(first: bytes, second: bytes) -> float:
    w1, h1, a = decode_png_rgb(first)
    w2, h2, b = decode_png_rgb(second)
    if (w1, h1) != (w2, h2):
        raise ValueError(f"截图尺寸不一致：{(w1, h1)} vs {(w2, h2)}")
    pixels = w1 * h1
    changed = 0
    for offset in range(0, len(a), 3):
        delta = abs(a[offset] - b[offset]) + abs(a[offset + 1] - b[offset + 1]) + abs(a[offset + 2] - b[offset + 2])
        if delta > 45:
            changed += 1
    return changed / pixels


def sample_unique_colors(data: bytes, limit: int = 4096) -> int:
    width, height, rgb = decode_png_rgb(data)
    pixels = width * height
    step = max(1, pixels // limit)
    colors = set()
    for pixel in range(0, pixels, step):
        offset = pixel * 3
        colors.add((rgb[offset], rgb[offset + 1], rgb[offset + 2]))
    return len(colors)


class ErrorCollector:
    def __init__(self, page) -> None:
        self.page_errors: list[str] = []
        self.console_errors: list[str] = []
        self.request_failures: list[str] = []
        self.http_errors: list[str] = []
        page.on("pageerror", lambda exc: self.page_errors.append(str(exc)))
        page.on("console", lambda msg: self.console_errors.append(msg.text) if msg.type == "error" else None)
        page.on("requestfailed", self._on_request_failed)
        page.on("response", self._on_response)

    def _on_request_failed(self, request) -> None:
        failure = str(request.failure or "")
        if "ERR_ABORTED" in failure:
            return
        self.request_failures.append(f"{request.url}: {failure}")

    def _on_response(self, response) -> None:
        if response.status >= 400:
            self.http_errors.append(f"{response.status} {response.url}")

    def reset(self) -> None:
        self.page_errors.clear()
        self.console_errors.clear()
        self.request_failures.clear()
        self.http_errors.clear()

    def assert_clean(self, label: str) -> None:
        problems = (
            [f"pageerror: {x}" for x in self.page_errors]
            + [f"console.error: {x}" for x in self.console_errors]
            + [f"requestfailed: {x}" for x in self.request_failures]
            + [f"http: {x}" for x in self.http_errors]
        )
        if problems:
            raise RuntimeError(f"{label}出现浏览器错误（{len(problems)} 项）：\n" + "\n".join(problems[:12]))


class QuietHandler(SimpleHTTPRequestHandler):
    extensions_map = {
        **SimpleHTTPRequestHandler.extensions_map,
        ".wasm": "application/wasm",
        ".pck": "application/octet-stream",
        ".js": "text/javascript",
        ".mjs": "text/javascript",
        ".svg": "image/svg+xml",
        ".otf": "font/otf",
        ".json": "application/json",
        ".css": "text/css",
    }

    def end_headers(self) -> None:
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        super().end_headers()

    def log_message(self, _format: str, *args) -> None:
        return


@contextmanager
def local_preview_server(site_dir: Path):
    handler = partial(QuietHandler, directory=str(site_dir.resolve()))
    server = ThreadingHTTPServer((LOCAL_HTTP_HOST, 0), handler)
    server.daemon_threads = True
    thread = threading.Thread(target=server.serve_forever, name="web-preview-verify-http", daemon=True)
    thread.start()
    try:
        yield f"http://{LOCAL_HTTP_HOST}:{server.server_port}/"
    finally:
        server.shutdown()
        server.server_close()
        thread.join(timeout=10)


def _http_get_bytes(url: str, timeout: int = 120) -> bytes:
    request = urllib.request.Request(
        url,
        headers={"User-Agent": "starweave-web-preview-verifier/1.0", "Cache-Control": "no-cache"},
    )
    with urllib.request.urlopen(request, timeout=timeout) as response:
        status = getattr(response, "status", 200)
        if status != 200:
            raise RuntimeError(f"HTTP {status}：{url}")
        return response.read()


def verify_remote_files(
    base_url: str,
    *,
    expected_manifest: Path,
    expected_commit: str | None,
    wait_seconds: int = 0,
) -> tuple[str, dict[str, object]]:
    normalized_base = base_url if base_url.endswith("/") else f"{base_url}/"
    expected_raw = expected_manifest.read_bytes()
    expected_data = preview_build.validate_manifest_data(json.loads(expected_raw.decode("utf-8")), expected_commit)
    manifest_url = urllib.parse.urljoin(normalized_base, preview_build.PREVIEW_MANIFEST_NAME)
    deadline = time.monotonic() + max(0, wait_seconds)
    last_error: Exception | None = None
    remote_raw = b""
    while True:
        try:
            remote_raw = _http_get_bytes(manifest_url)
            remote_data = preview_build.validate_manifest_data(
                json.loads(remote_raw.decode("utf-8")), expected_commit
            )
            break
        except Exception as exc:
            last_error = exc
            if time.monotonic() >= deadline:
                raise RuntimeError(f"在 {wait_seconds}s 内未能读取有效线上预览清单：{last_error}") from exc
            time.sleep(5)
    if remote_raw != expected_raw:
        raise ValueError("线上 preview-release.json 与本次构建期期望清单不一致（含元数据或文件哈希差异）。")
    if remote_data.get("source_dirty") is not False:
        raise ValueError("线上预览清单标记 source_dirty=true，不允许作为干净提交发布。")

    files = remote_data["files"]
    for rel in sorted(files.keys()):
        quoted = urllib.parse.quote(rel, safe="/")
        data = _http_get_bytes(urllib.parse.urljoin(normalized_base, quoted))
        expected_size = int(files[rel]["bytes"])
        expected_sha = str(files[rel]["sha256"])
        if len(data) != expected_size or hashlib.sha256(data).hexdigest() != expected_sha:
            raise ValueError(f"线上文件字节或 SHA-256 与期望清单不符：{rel}")
    return normalized_base, remote_data


def _wait_game_ready(page, timeout_seconds: float = 60) -> None:
    page.wait_for_selector("canvas#canvas", state="visible", timeout=int(timeout_seconds * 1000))
    deadline = time.monotonic() + timeout_seconds
    while time.monotonic() < deadline:
        status_count = page.locator("#status").count()
        if status_count == 0:
            page.wait_for_timeout(1500)
            return
        notice_locator = page.locator("#status-notice")
        notice = notice_locator.inner_text() if notice_locator.count() else ""
        if notice.strip():
            raise RuntimeError(f"Godot Web 启动失败提示：{notice.strip()}")
        page.wait_for_timeout(250)
    raise RuntimeError("Godot Web 启动状态在超时后仍未完成。")


def _screenshot(page, directory: Path, name: str, *, full_page: bool = False) -> bytes:
    directory.mkdir(parents=True, exist_ok=True)
    path = directory / name
    page.screenshot(path=str(path), full_page=full_page)
    data = path.read_bytes()
    if len(data) < 2000:
        raise RuntimeError(f"截图异常小，疑似空白：{name}")
    return data


_IDB_SAVE_JS = r"""
async () => {
  const found = [];
  const databases = await indexedDB.databases();
  const requestValue = (req) => new Promise((resolve, reject) => {
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
  for (const info of databases) {
    if (!info.name) continue;
    let db;
    try {
      db = await new Promise((resolve, reject) => {
        const req = indexedDB.open(info.name);
        req.onsuccess = () => resolve(req.result);
        req.onerror = () => reject(req.error);
      });
    } catch (_err) {
      continue;
    }
    for (const storeName of Array.from(db.objectStoreNames)) {
      const tx = db.transaction(storeName, 'readonly');
      const store = tx.objectStore(storeName);
      const keys = await requestValue(store.getAllKeys());
      for (const key of keys) {
        const keyText = String(key);
        if (!keyText.includes('slot_1')) continue;
        const value = await requestValue(store.get(key));
        let bytes = null;
        if (value && value.contents !== undefined) {
          const c = value.contents;
          if (c instanceof Uint8Array) bytes = c;
          else if (c instanceof ArrayBuffer) bytes = new Uint8Array(c);
          else if (Array.isArray(c)) bytes = new Uint8Array(c);
          else if (c && Array.isArray(c.data)) bytes = new Uint8Array(c.data);
        } else if (typeof value === 'string') {
          bytes = new TextEncoder().encode(value);
        }
        if (!bytes) continue;
        const text = new TextDecoder('utf-8', { fatal: false }).decode(bytes);
        const ts = value && value.timestamp
          ? (typeof value.timestamp === 'number' ? value.timestamp : (value.timestamp.getTime ? value.timestamp.getTime() : 0))
          : 0;
        found.push({ database: info.name, store: storeName, key: keyText, size: bytes.byteLength, timestamp: ts, text });
      }
    }
    db.close();
  }
  return found;
}
"""


def _extract_save_position(parsed: object) -> dict[str, object] | None:
    if not isinstance(parsed, dict):
        return None
    payload = parsed.get("payload")
    if not isinstance(payload, dict):
        return None
    world = payload.get("world")
    if not isinstance(world, dict):
        return None
    location = world.get("location")
    if not isinstance(location, dict) or not isinstance(location.get("map_id"), str):
        return None
    placement = location.get("placement")
    if not isinstance(placement, dict):
        return None
    x, y = placement.get("x"), placement.get("y")
    if isinstance(x, bool) or isinstance(y, bool) or not isinstance(x, (int, float)) or not isinstance(y, (int, float)):
        return None
    if not (math.isfinite(float(x)) and math.isfinite(float(y))) or not location["map_id"]:
        return None
    return {"map_id": location["map_id"], "x": float(x), "y": float(y)}


def _positions_close(first: dict[str, object], second: dict[str, object], tolerance: float = 1.5) -> bool:
    return (
        first.get("map_id") == second.get("map_id")
        and abs(float(first["x"]) - float(second["x"])) <= tolerance
        and abs(float(first["y"]) - float(second["y"])) <= tolerance
    )


def _collect_slot_records(page) -> list[dict[str, object]]:
    parsed_records = []
    for item in page.evaluate(_IDB_SAVE_JS):
        key = str(item.get("key", ""))
        text = str(item.get("text", ""))
        try:
            parsed = json.loads(text)
        except (ValueError, TypeError):
            continue
        if not isinstance(parsed, dict):
            continue
        raw = text.encode("utf-8")
        parsed_records.append(
            {
                "key": key,
                "bytes": len(raw),
                "timestamp": float(item.get("timestamp") or 0),
                "sha256": hashlib.sha256(raw).hexdigest(),
                "position": _extract_save_position(parsed),
                "is_backup": key.endswith(".bak"),
            }
        )
    return parsed_records


def _public_save_record(record: dict[str, object]) -> dict[str, object]:
    return {
        "key": record["key"],
        "bytes": record["bytes"],
        "timestamp": record["timestamp"],
        "sha256": record["sha256"],
        "position": record["position"],
    }


def _find_json_save_record(page) -> dict[str, object] | None:
    best: dict[str, object] | None = None
    for item in _collect_slot_records(page):
        if item["is_backup"] or item["position"] is None or int(item["bytes"]) < 100:
            continue
        if best is None or float(item["timestamp"]) > float(best["timestamp"]):
            best = item
    return _public_save_record(best) if best is not None else None


def _wait_json_save_record(page, timeout_seconds: float = 20) -> dict[str, object]:
    deadline = time.monotonic() + timeout_seconds
    while time.monotonic() < deadline:
        found = _find_json_save_record(page)
        if found is not None and float(found["timestamp"]) > 0:
            return found
        page.wait_for_timeout(1000)
    raise RuntimeError("保存后未在浏览器 IndexedDB 中找到带时间戳与位置的可解析 slot_1 主档记录。")


def _wait_post_load_save_with_backup(page, first_record: dict[str, object], timeout_seconds: float = 20) -> dict[str, object]:
    deadline = time.monotonic() + timeout_seconds
    while time.monotonic() < deadline:
        records = _collect_slot_records(page)
        main_candidates = [
            item
            for item in records
            if not item["is_backup"]
            and item["position"] is not None
            and float(item["timestamp"]) > float(first_record["timestamp"])
        ]
        backups = [
            item
            for item in records
            if item["is_backup"] and item["sha256"] == first_record["sha256"]
        ]
        if main_candidates and backups:
            return {
                "main": _public_save_record(main_candidates[0]),
                "backup_key": backups[0]["key"],
                "backup_sha256": backups[0]["sha256"],
            }
        page.wait_for_timeout(1000)
    raise RuntimeError("读档后回存未生成时间戳更新的主档及对应第一次主档的 .bak 备份，不能证明回存实际发生。")


def _run_desktop_flow(browser, base_url: str, shots: Path, timeout_ms: int) -> dict[str, object]:
    context = browser.new_context(viewport={"width": 1280, "height": 720}, locale="zh-CN")
    page = context.new_page()
    collector = ErrorCollector(page)
    page.set_default_timeout(timeout_ms)
    try:
        response = page.goto(base_url, wait_until="networkidle", timeout=timeout_ms)
        if response is None or response.status >= 400:
            raise RuntimeError(f"落地页加载失败：{getattr(response, 'status', None)}")
        logo = page.locator("#brand-logo")
        logo_info = logo.evaluate("(img) => ({complete: img.complete, width: img.naturalWidth, height: img.naturalHeight})")
        if not logo_info["complete"] or logo_info["width"] != 512 or logo_info["height"] != 512:
            raise RuntimeError(f"品牌 Logo 未完整加载：{logo_info}")
        play_href = page.locator("#play-link").get_attribute("href")
        if play_href != "./game/index.html":
            raise RuntimeError(f"试玩入口链接异常：{play_href}")
        manifest_raw = _http_get_bytes(urllib.parse.urljoin(base_url, "preview-release.json"))
        landing_commit = str(json.loads(manifest_raw.decode("utf-8"))["source_commit"])
        for relative in (
            "game/index.html",
            "sources/index.html",
            "preview.css",
            "preview.js",
            "licenses/index.html",
            "licenses/OFL.txt",
            "licenses/LICENSE-ibm-plex-sans.txt",
            "licenses/LICENSE-jetbrains-mono.txt",
        ):
            target = urllib.parse.urljoin(base_url, relative)
            if not _http_get_bytes(target):
                raise RuntimeError(f"预览必需链接返回空内容：{relative}")
        body_text = page.locator("body").inner_text()
        if (
            landing_commit in body_text
            or landing_commit[:12] in body_text
            or "来源提交" in body_text
            or "构建状态" in body_text
            or page.locator('a[href*="preview-release.json"]').count() != 0
        ):
            raise RuntimeError("试玩主页面泄露了面向开发者的提交哈希、构建状态或哈希清单直链。")
        if page.locator("script:not([src])").count() != 0 or page.locator("script[src]").count() != 1:
            raise RuntimeError("共享主题外壳脚本不符合单一外部 preview.js 的 CSP 结构。")
        font_family = page.evaluate(
            "async () => { await document.fonts.ready; return getComputedStyle(document.body).fontFamily; }"
        )
        font_face_loaded = page.evaluate("() => document.fonts.check('400 16px \"IBM Plex Sans\"')")
        if "IBM Plex Sans" not in font_family or not font_face_loaded:
            raise RuntimeError(f"共享主题正文字体未生效：family={font_family} loaded={font_face_loaded}")
        desktop_overflow = page.evaluate("() => document.documentElement.scrollWidth > window.innerWidth + 1")
        if desktop_overflow:
            raise RuntimeError("桌面落地页出现横向溢出。")

        initial_dark = page.evaluate("() => document.documentElement.classList.contains('dark')")
        page.locator("button[data-appearance]").first.click()
        page.wait_for_timeout(900)
        toggled_dark = page.evaluate("() => document.documentElement.classList.contains('dark')")
        if toggled_dark == initial_dark:
            raise RuntimeError("昼夜开关点击后未切换 dark 类。")
        _screenshot(page, shots, "landing-dark.png" if toggled_dark else "landing-light.png")
        page.reload(wait_until="networkidle", timeout=timeout_ms)
        after_theme_reload_dark = page.evaluate("() => document.documentElement.classList.contains('dark')")
        if after_theme_reload_dark != toggled_dark:
            raise RuntimeError("昼夜主题偏好在重载后未保持。")
        page.locator("button[data-appearance]").first.click()
        page.wait_for_timeout(900)
        if page.evaluate("() => document.documentElement.classList.contains('dark')") != initial_dark:
            raise RuntimeError("昼夜开关恢复初始状态失败。")

        landing_png = _screenshot(page, shots, "landing-desktop.png")
        _screenshot(page, shots, "landing-full.png", full_page=True)
        if sample_unique_colors(landing_png) < 32:
            raise RuntimeError("落地页截图颜色过少，疑似未正常渲染。")
        collector.assert_clean("共享主题外壳与昼夜开关")
        collector.reset()

        page.locator("#play-link").click()
        page.wait_for_url("**/game/index.html", timeout=timeout_ms)
        _wait_game_ready(page)
        collector.assert_clean("落地页与游戏首载")
        collector.reset()
        title_png = _screenshot(page, shots, "game-title.png")

        page.keyboard.press("Enter")
        page.wait_for_timeout(2800)
        room_initial = _screenshot(page, shots, "room-initial.png")
        start_diff = image_diff_ratio(title_png, room_initial)
        if start_diff < 0.08:
            raise RuntimeError(f"按键开始后画面未进入游戏房间：差异比例 {start_diff:.4f}")

        page.keyboard.down("ArrowDown")
        page.wait_for_timeout(480)
        page.keyboard.up("ArrowDown")
        page.wait_for_timeout(250)
        room_moved = _screenshot(page, shots, "room-moved.png")
        move_diff = image_diff_ratio(room_initial, room_moved)
        if move_diff < 0.005:
            raise RuntimeError(f"方向键移动后角色画面变化不足：{move_diff:.6f}")

        page.keyboard.press("c")
        page.wait_for_timeout(500)
        pause_png = _screenshot(page, shots, "pause-menu.png")
        if image_diff_ratio(room_moved, pause_png) < 0.02:
            raise RuntimeError("暂停菜单未在按键后出现。")
        page.keyboard.press("ArrowDown")
        page.keyboard.press("Enter")
        saved_record = _wait_json_save_record(page)
        page.keyboard.press("ArrowUp")
        page.keyboard.press("Enter")
        page.wait_for_timeout(600)
        collector.assert_clean("键盘移动与暂停存档")
        collector.reset()

        page.reload(wait_until="networkidle", timeout=timeout_ms)
        _wait_game_ready(page)
        after_reload_record = _wait_json_save_record(page)
        if after_reload_record["sha256"] != saved_record["sha256"]:
            raise RuntimeError("整页重载后 IndexedDB 中的 slot_1 内容哈希发生变化。")
        title_after_reload = _screenshot(page, shots, "title-after-reload.png")
        if image_diff_ratio(room_initial, title_after_reload) < 0.05:
            raise RuntimeError("整页重载后未回到可操作的标题界面。")

        page.keyboard.press("ArrowDown")
        page.keyboard.press("Enter")
        page.wait_for_timeout(3200)
        loaded_png = _screenshot(page, shots, "loaded-room.png")
        load_diff = image_diff_ratio(title_after_reload, loaded_png)
        if load_diff < 0.08:
            raise RuntimeError(f"读档后未从标题进入房间：差异比例 {load_diff:.4f}")
        collector.assert_clean("重载持久化与读档初检")
        collector.reset()

        page.keyboard.press("c")
        page.wait_for_timeout(500)
        loaded_pause_png = _screenshot(page, shots, "loaded-pause-menu.png")
        if image_diff_ratio(loaded_png, loaded_pause_png) < 0.02:
            raise RuntimeError("读档后按 C 未打开暂停菜单，不能继续用回存位置证明读档。")
        page.keyboard.press("ArrowDown")
        page.keyboard.press("Enter")
        post_load_save = _wait_post_load_save_with_backup(page, saved_record)
        restored_position = post_load_save["main"]["position"]
        if not _positions_close(saved_record["position"], restored_position, tolerance=1.5):
            raise RuntimeError(
                f"读档后回存位置与第一次存档不一致（疑似误进新局或读档未生效）："
                f"saved={saved_record['position']} restored={restored_position}"
            )
        page.keyboard.press("ArrowUp")
        page.keyboard.press("Enter")
        page.wait_for_timeout(700)
        room_after_load = _screenshot(page, shots, "loaded-room-resumed.png")
        collector.assert_clean("读档后回存位置与备份核验")
        collector.reset()

        page.reload(wait_until="networkidle", timeout=timeout_ms)
        _wait_game_ready(page)
        title_for_license = _screenshot(page, shots, "title-before-licenses.png")
        collector.assert_clean("许可检查前重载")
        collector.reset()
        page.keyboard.press("ArrowDown")
        page.keyboard.press("ArrowDown")
        page.keyboard.press("Enter")
        page.wait_for_timeout(1200)
        license_png = _screenshot(page, shots, "licenses-view.png")
        license_vs_title = image_diff_ratio(title_for_license, license_png)
        license_vs_room = image_diff_ratio(room_after_load, license_png)
        if license_vs_title < 0.05 or license_vs_room < 0.08:
            raise RuntimeError(
                f"离线许可视图与标题/房间差异不足，疑似仍在标题或新开局：title={license_vs_title:.4f} room={license_vs_room:.4f}"
            )
        page.keyboard.press("ArrowRight")
        page.wait_for_timeout(800)
        license_next_png = _screenshot(page, shots, "licenses-page-2.png")
        license_page_turn_diff = image_diff_ratio(license_png, license_next_png)
        license_next_vs_room = image_diff_ratio(room_after_load, license_next_png)
        if license_page_turn_diff < 0.01 or license_next_vs_room < 0.08:
            raise RuntimeError(
                f"许可视图翻页未改变正文或已退出许可视图：turn={license_page_turn_diff:.4f} room={license_next_vs_room:.4f}"
            )
        collector.assert_clean("离线许可视图与正文翻页")
        collector.reset()

        sources_response = page.goto(
            urllib.parse.urljoin(base_url, "sources/index.html"),
            wait_until="networkidle",
            timeout=timeout_ms,
        )
        if sources_response is None or sources_response.status >= 400:
            raise RuntimeError("对应源码与许可子页加载失败。")
        sources_text = page.locator("body").inner_text()
        if landing_commit not in sources_text or "对应源码与许可" not in sources_text:
            raise RuntimeError("对应源码与许可子页未展示实际来源提交。")
        if page.locator('a[href*="preview-release.json"]').count() == 0:
            raise RuntimeError("对应源码与许可子页缺少文件哈希清单入口。")
        _screenshot(page, shots, "sources-page.png")
        collector.assert_clean("对应源码与许可子页")
        collector.reset()

        plain_license_response = page.goto(
            urllib.parse.urljoin(base_url, "licenses/index.html"),
            wait_until="networkidle",
            timeout=timeout_ms,
        )
        if plain_license_response is None or plain_license_response.status >= 400:
            raise RuntimeError("明文许可与来源子页加载失败。")
        if page.locator('.entry-license-links a[href="LICENSE-ibm-plex-sans.txt"]').count() != 1:
            raise RuntimeError("明文许可子页缺少 IBM Plex Sans OFL 链接。")
        _screenshot(page, shots, "licenses-page.png")
        collector.assert_clean("明文许可与来源子页")

        return {
            "landing_hides_source_metadata": True,
            "theme_toggle_persists": True,
            "sources_page_checked": True,
            "plain_licenses_page_checked": True,
            "logo": logo_info,
            "start_diff_ratio": round(start_diff, 5),
            "move_diff_ratio": round(move_diff, 6),
            "save_record": saved_record,
            "persisted_across_reload": True,
            "load_diff_ratio": round(load_diff, 5),
            "restored_position": restored_position,
            "post_load_backup_key": post_load_save["backup_key"],
            "position_matches_after_reload_and_load": True,
            "license_vs_room_diff_ratio": round(license_vs_room, 5),
            "license_page_turn_diff_ratio": round(license_page_turn_diff, 5),
            "license_view_opened": True,
        }
    finally:
        context.close()


def _run_touch_flow(browser, base_url: str, shots: Path, timeout_ms: int) -> dict[str, object]:
    context = browser.new_context(
        viewport={"width": 844, "height": 390},
        has_touch=True,
        is_mobile=True,
        locale="zh-CN",
    )
    page = context.new_page()
    collector = ErrorCollector(page)
    page.set_default_timeout(timeout_ms)
    try:
        page.goto(base_url, wait_until="networkidle", timeout=timeout_ms)
        mobile_landing_png = _screenshot(page, shots, "touch-landing.png")
        if sample_unique_colors(mobile_landing_png) < 24:
            raise RuntimeError("移动端落地页截图异常。")
        mobile_metrics = page.evaluate(
            "() => ({overflow: document.documentElement.scrollWidth > window.innerWidth + 1, logoWidth: document.querySelector('#brand-logo')?.naturalWidth || 0})"
        )
        if mobile_metrics["overflow"] or mobile_metrics["logoWidth"] != 512:
            raise RuntimeError(f"移动端落地页溢出或 Logo 异常：{mobile_metrics}")
        page.locator("#play-link").tap()
        page.wait_for_url("**/game/index.html", timeout=timeout_ms)
        _wait_game_ready(page)
        collector.assert_clean("移动端落地页点击与触控上下文首载")
        collector.reset()
        title_png = _screenshot(page, shots, "touch-title.png")
        box = page.locator("canvas").bounding_box()
        if not box or box["width"] < 500 or box["height"] < 250:
            raise RuntimeError(f"触控画布尺寸异常：{box}")
        page.touchscreen.tap(box["x"] + box["width"] * 0.5, box["y"] + box["height"] * 0.44)
        page.wait_for_timeout(2800)
        room_png = _screenshot(page, shots, "touch-room.png")
        start_diff = image_diff_ratio(title_png, room_png)
        if start_diff < 0.05:
            raise RuntimeError(f"touchscreen.tap 未从标题进入游戏：差异比例 {start_diff:.4f}")

        page.touchscreen.tap(box["x"] + box["width"] * 0.935, box["y"] + box["height"] * 0.12)
        page.wait_for_timeout(900)
        menu_png = _screenshot(page, shots, "touch-menu.png")
        menu_diff = image_diff_ratio(room_png, menu_png)
        if menu_diff < 0.02:
            raise RuntimeError(f"触控 C 键未打开暂停菜单：差异比例 {menu_diff:.4f}")
        collector.assert_clean("触控点击与虚拟菜单键")
        return {
            "viewport": [844, 390],
            "touch_start_diff_ratio": round(start_diff, 5),
            "touch_menu_diff_ratio": round(menu_diff, 5),
            "real_touch_events": True,
            "mobile_landing_no_overflow": True,
        }
    finally:
        context.close()


def run_browser_verification(
    base_url: str,
    *,
    engine: str,
    screenshots_dir: Path,
    timeout_seconds: int = 60,
    browser_executable: str | None = None,
) -> dict[str, object]:
    try:
        from playwright.sync_api import sync_playwright
    except ImportError as exc:
        raise RuntimeError("当前 Python 环境未安装 Playwright；请在独立验证环境安装固定版本后运行。") from exc

    screenshots_dir.mkdir(parents=True, exist_ok=True)
    timeout_ms = int(timeout_seconds * 1000)
    with sync_playwright() as p:
        browser_type = getattr(p, engine, None)
        if browser_type is None:
            raise ValueError(f"不支持的浏览器引擎：{engine}")
        args: list[str] = []
        if engine == "chromium":
            args = ["--use-angle=swiftshader", "--enable-unsafe-swiftshader"]
            if hasattr(os, "geteuid") and os.geteuid() == 0:
                args.append("--no-sandbox")
        launch_options: dict[str, object] = {"headless": True, "args": args}
        if browser_executable:
            executable_path = Path(browser_executable).resolve()
            if not executable_path.is_file():
                raise ValueError(f"指定的浏览器可执行文件不存在：{browser_executable}")
            launch_options["executable_path"] = str(executable_path)
        browser = browser_type.launch(**launch_options)
        try:
            desktop = _run_desktop_flow(browser, base_url, screenshots_dir, timeout_ms)
            touch = _run_touch_flow(browser, base_url, screenshots_dir, timeout_ms)
        finally:
            browser.close()
    return {"engine": engine, "base_url": base_url, "custom_executable": bool(browser_executable), "desktop": desktop, "touch": touch}


def run_verification(args: argparse.Namespace) -> dict[str, object]:
    screenshots_dir = Path(args.screenshots_dir).absolute()
    screenshots_dir.mkdir(parents=True, exist_ok=True)
    if bool(args.site_dir) == bool(args.base_url):
        raise ValueError("必须且只能传入 --site-dir（本地模式）或 --base-url（公网模式）之一。")

    if args.site_dir:
        site_dir = Path(args.site_dir)
        preview_build.verify_manifest(site_dir, args.expected_commit)
        with local_preview_server(site_dir) as base_url:
            browser_result = run_browser_verification(
                base_url,
                engine=args.engine,
                screenshots_dir=screenshots_dir,
                timeout_seconds=args.timeout_seconds,
                browser_executable=args.browser_executable,
            )
        return {
            "ok": True,
            "mode": "local",
            "engine": args.engine,
            "source_commit": preview_build.verify_manifest(site_dir, args.expected_commit)["source_commit"],
            "browser": browser_result,
        }

    parsed_url = urllib.parse.urlparse(args.base_url)
    if parsed_url.scheme != "https" and parsed_url.hostname not in ("127.0.0.1", "localhost"):
        raise ValueError("公网预览验收只允许 HTTPS URL（本机回环地址除外）。")
    normalized_base, manifest = verify_remote_files(
        args.base_url,
        expected_manifest=Path(args.expected_manifest).resolve(),
        expected_commit=args.expected_commit,
        wait_seconds=args.wait_seconds,
    )
    browser_result = run_browser_verification(
        normalized_base,
        engine=args.engine,
        screenshots_dir=screenshots_dir,
        timeout_seconds=args.timeout_seconds,
        browser_executable=args.browser_executable,
    )
    return {
        "ok": True,
        "mode": "public",
        "engine": args.engine,
        "base_url": normalized_base,
        "source_commit": manifest["source_commit"],
        "remote_files_verified": len(manifest["files"]),
        "browser": browser_result,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="验证 Starweave 网页预览的本地产物或公网发布结果。")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--site-dir", default=None, help="本地静态预览目录")
    mode.add_argument("--base-url", default=None, help="公网预览基础 URL（支持 HTTPS 自定义域名或 github.io 子路径）")
    parser.add_argument("--expected-commit", default=None, help="期望的 40 位来源提交 SHA")
    parser.add_argument("--expected-manifest", default=None, help="公网模式期望的 preview-release.json 本地路径")
    parser.add_argument("--engine", default="chromium", choices=("chromium", "firefox", "webkit"))
    parser.add_argument("--wait-seconds", type=int, default=0, help="公网清单初始读取的最大等待秒数")
    parser.add_argument("--timeout-seconds", type=int, default=60, help="单次浏览器导航与元素等待超时秒数")
    parser.add_argument("--browser-executable", default=None, help="可选：本机已有浏览器可执行文件路径（CI 默认不使用）")
    parser.add_argument("--report", default=None, help="JSON 验收报告输出路径")
    parser.add_argument("--screenshots-dir", required=True, help="浏览器截图证据目录")
    args = parser.parse_args(argv)

    if args.base_url and not args.expected_manifest:
        print("[web-preview-verify][FAIL] --base-url 模式必须同时提供 --expected-manifest", file=sys.stderr)
        return 2
    if args.expected_commit and len(args.expected_commit) != 40:
        print("[web-preview-verify][FAIL] --expected-commit 必须为 40 位 SHA", file=sys.stderr)
        return 2

    try:
        report = run_verification(args)
    except Exception as exc:
        report = {"ok": False, "engine": args.engine, "error": str(exc)}
        if args.report:
            path = Path(args.report)
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        print(f"[web-preview-verify][FAIL] {exc}", file=sys.stderr)
        return 1

    if args.report:
        path = Path(args.report)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(
        f"[web-preview-verify][PASS] 模式={report['mode']}，浏览器={args.engine}，"
        f"来源提交={report['source_commit']}，截图目录={args.screenshots_dir}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
