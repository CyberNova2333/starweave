#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""无密钥、可复现组装 Starweave 沙盒网页预览静态产物（不进入三层门禁）。"""

from __future__ import annotations

import argparse
import hashlib
import html
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.parse
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

import build_release_package as release_pkg
import export_sandbox_release as native_export

ROOT = Path(__file__).resolve().parent.parent
APP_DISPLAY_NAME = "Starweave Sandbox"
APP_ID = "io.github.cybernova2333.starweave.sandbox"
OFFICIAL_PREVIEW_URL = "https://starweave.cbnv.me/"
OFFICIAL_GAME_URL = "https://starweave.cbnv.me/game/"
SOURCE_REPO_URL = "https://github.com/CyberNova2333/starweave"
PREVIEW_MANIFEST_NAME = "preview-release.json"
MAX_PREVIEW_FILE_BYTES = 100 * 1024 * 1024
MAX_PREVIEW_TOTAL_BYTES = 250 * 1024 * 1024

BRAND_SVG_REL = "brand/logo.svg"
BRAND_PNG_REL = "brand/logo.png"
FONT_REL = "web_preview/fonts/cjk_regular.otf"
FONT_LICENSE_REL = "web_preview/fonts/OFL.txt"
STAGED_FONT_RES = "res://preview_fonts/cjk_regular.otf"
STAGED_BRAND_RES = "res://preview_brand/logo.png"

ROOT_LEGAL_FILES = (
    "LICENSE",
    "LICENSE-ADDITIONAL_TERMS-zh-CN.md",
    "LICENSE-ADDITIONAL_TERMS-en.md",
    "ASSETS_LICENSES.md",
    "THIRD_PARTY_NOTICES.md",
)
KENNEY_LICENSE_FILES = (
    "samples/sandbox/assets/LICENSES/KENNEY_1BIT_PACK_CC0.txt",
    "samples/sandbox/assets/LICENSES/KENNEY_MUSIC_JINGLES_CC0.txt",
    "samples/sandbox/assets/LICENSES/KENNEY_DIGITAL_AUDIO_CC0.txt",
)
DEFAULT_DOCS_URL = "https://github.com/CyberNova2333/starweave/tree/main/docs/guide"
THEME_FONTS_DIR = "docs-site/.vitepress/theme/fonts"
THEME_FONT_FILES = (
    "ibm-plex-sans-latin-400.woff2",
    "ibm-plex-sans-latin-500.woff2",
    "ibm-plex-sans-latin-600.woff2",
    "ibm-plex-sans-latin-700.woff2",
    "jetbrains-mono-latin-500-normal.woff2",
)
THEME_FONT_LICENSES = ("LICENSE-ibm-plex-sans.txt", "LICENSE-jetbrains-mono.txt")
REQUIRED_SITE_FILES = frozenset(
    {
        "index.html",
        "sources/index.html",
        "preview.css",
        "preview.js",
        "brand/logo.svg",
        "brand/logo.png",
        "game/index.html",
        "game/index.js",
        "game/index.wasm",
        "game/index.pck",
        "licenses/index.html",
        "licenses/OFL.txt",
        "licenses/LICENSE-ibm-plex-sans.txt",
        "licenses/LICENSE-jetbrains-mono.txt",
        "licenses/GODOT_ENGINE_MIT_LICENSE.txt",
        "licenses/README.txt",
        *(f"fonts/{name}" for name in THEME_FONT_FILES),
    }
)
_TEXT_SOURCE_EXTS = {".gd", ".json", ".tscn", ".tres", ".cfg", ".md", ".txt", ".csv"}
_HEX_40_RE = re.compile(r"^[0-9a-f]{40}$")
_VERSION_RE = re.compile(r"^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$")


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(65536), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _write_text(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8", newline="\n")


def verify_font_provenance(repo_root: Path) -> dict[str, object]:
    font_path = repo_root / FONT_REL
    ofl_path = repo_root / FONT_LICENSE_REL
    if not font_path.is_file() or not ofl_path.is_file():
        raise FileNotFoundError("缺少网页预览字体子集或 OFL 文件。")
    size = font_path.stat().st_size
    if size <= 0 or size >= 2 * 1024 * 1024:
        raise ValueError(f"字体子集大小不符合 < 2 MiB 约束：{size}")
    digest = sha256_file(font_path)
    ofl_text = ofl_path.read_text(encoding="utf-8")
    required_facts = (
        digest,
        "Starweave Preview Sans",
        "© 2014-2021 Adobe",
        "SIL OPEN FONT LICENSE",
        "Sans2.004",
    )
    missing = [fact for fact in required_facts if fact not in ofl_text]
    if missing:
        raise ValueError(f"OFL 文件缺少字体来源或哈希记录：{missing}")
    return {"sha256": digest, "bytes": size}


def collect_preview_codepoints(repo_root: Path) -> list[int]:
    chars = set(range(32, 127)) | set(range(0xA0, 0x100))
    chars.update(
        ord(ch)
        for ch in "（），。：；！？【】《》「」、·—…％℃→←↑↓±×÷√∞•✓★☆①②③④⑤⑥⑦⑧⑨⑩"
    )
    scan_roots = (
        ("addons/starweave", _TEXT_SOURCE_EXTS),
        ("samples/sandbox", _TEXT_SOURCE_EXTS),
        ("tools/release_notes", {".md"}),
    )
    for rel_root, allowed_exts in scan_roots:
        base = repo_root / rel_root
        if not base.is_dir():
            raise FileNotFoundError(f"缺少预览文本来源目录：{rel_root}")
        for path in sorted(base.rglob("*")):
            if path.is_symlink():
                raise ValueError(f"预览文本来源禁止符号链接：{path.relative_to(repo_root).as_posix()}")
            if path.is_file() and path.suffix.lower() in allowed_exts and ".godot" not in path.parts:
                chars.update(ord(ch) for ch in path.read_text(encoding="utf-8", errors="strict"))
    for rel in ROOT_LEGAL_FILES:
        path = repo_root / rel
        if not path.is_file():
            raise FileNotFoundError(f"缺少根级许可文本：{rel}")
        chars.update(ord(ch) for ch in path.read_text(encoding="utf-8"))
    return sorted(
        cp for cp in chars
        if cp not in (0xFE0E, 0xFE0F) and cp >= 32 and not (0x7F <= cp < 0xA0)
    )


def verify_font_coverage(
    godot_bin: str,
    project_dir: Path,
    codepoints: list[int],
    work_dir: Path,
    env: dict[str, str],
) -> dict[str, object]:
    font_path = project_dir / "preview_fonts" / "cjk_regular.otf"
    if not font_path.is_file():
        raise FileNotFoundError(f"隔离工程缺少 CJK 字体子集：{font_path.name}")
    script_path = work_dir / "verify_preview_font.gd"
    codepoint_json = json.dumps(codepoints, ensure_ascii=True)
    font_literal = json.dumps(str(font_path.resolve()))
    script_path.write_text(
        "extends SceneTree\n"
        "func _init() -> void:\n"
        "\tvar font := FontFile.new()\n"
        f"\tvar load_err := font.load_dynamic_font({font_literal})\n"
        "\tif load_err != OK:\n"
        "\t\tprint(\"FONT_LOAD_FAILED=\", load_err)\n"
        "\t\tquit(2)\n"
        "\t\treturn\n"
        f"\tvar required: Array = JSON.parse_string({json.dumps(codepoint_json)})\n"
        "\tvar missing: Array[int] = []\n"
        "\tfor item in required:\n"
        "\t\tvar cp := int(item)\n"
        "\t\tif not font.has_char(cp):\n"
        "\t\t\tmissing.append(cp)\n"
        "\tif not missing.is_empty():\n"
        "\t\tprint(\"FONT_MISSING_CODEPOINTS=\", JSON.stringify(missing))\n"
        "\t\tquit(3)\n"
        "\t\treturn\n"
        "\tprint(\"WEB_PREVIEW_FONT_COVERAGE_OK count=\", required.size())\n"
        "\tquit(0)\n",
        encoding="utf-8",
    )
    result = _run_checked(
        [godot_bin, "--headless", "--path", str(project_dir), "--script", str(script_path)],
        env=env,
        timeout=120,
        label="字体覆盖检查",
    )
    if "WEB_PREVIEW_FONT_COVERAGE_OK" not in result.stdout:
        raise RuntimeError(f"字体覆盖探针未给出成功标记：\n{result.stdout[-2000:]}\n{result.stderr[-2000:]}")
    return {"ok": True, "checked_codepoints": len(codepoints)}


def render_web_project_godot(
    *,
    plugin_version: str,
    engine_version: str,
    initial_import: bool = False,
) -> str:
    if not _VERSION_RE.match(plugin_version) or not _VERSION_RE.match(engine_version):
        raise ValueError(f"非法预览版本标识：{plugin_version!r} / {engine_version!r}")
    presentation_lines = ""
    if not initial_import:
        presentation_lines = (
            f"config/icon={json.dumps(STAGED_BRAND_RES)}\n"
            f"boot_splash/image={json.dumps(STAGED_BRAND_RES)}\n"
            "boot_splash/bg_color=Color(0.05, 0.07, 0.12, 1)\n"
            "boot_splash/fullsize=false\n"
            "boot_splash/use_filter=true\n"
        )
    gui_section = ""
    if not initial_import:
        gui_section = f"[gui]\n\ntheme/custom_font={json.dumps(STAGED_FONT_RES)}\n\n"
    return (
        "; Engine configuration file.\n"
        "; 由 tools/build_web_preview.py 在一次性隔离工程中生成。\n"
        "config_version=5\n\n"
        "[application]\n\n"
        f"config/name={json.dumps(APP_DISPLAY_NAME, ensure_ascii=False)}\n"
        'config/description="Starweave · 星织中性原创 2D RPG 网页试玩"\n'
        f"config/version={json.dumps(engine_version)}\n"
        'run/main_scene="res://samples/sandbox/main.tscn"\n'
        'config/features=PackedStringArray("4.8", "GL Compatibility")\n'
        f"{presentation_lines}\n"
        "[display]\n\n"
        "window/size/viewport_width=640\n"
        "window/size/viewport_height=360\n"
        "window/size/window_width_override=960\n"
        "window/size/window_height_override=540\n"
        'window/stretch/mode="canvas_items"\n'
        'window/stretch/aspect="expand"\n'
        "window/handheld/orientation=4\n\n"
        f"{gui_section}"
        "[rendering]\n\n"
        "textures/vram_compression/import_etc2_astc=true\n"
        "textures/canvas_textures/default_texture_filter=0\n"
        'renderer/rendering_method="gl_compatibility"\n'
        'renderer/rendering_method.mobile="gl_compatibility"\n'
        "environment/defaults/default_clear_color=Color(0.05, 0.07, 0.12, 1)\n"
    )


def render_web_export_presets() -> str:
    include_filter = native_export.DESKTOP_INCLUDE_FILTER + ",preview_fonts/*.txt"
    exclude_filter = native_export.DESKTOP_EXCLUDE_FILTER
    head_include = '<meta name="theme-color" content="#0b1220"><meta name="description" content="Starweave 中性沙盒网页试玩">'
    return (
        "[preset.0]\n\n"
        'name="Web"\n'
        'platform="Web"\n'
        "runnable=true\n"
        'export_filter="all_resources"\n'
        f"include_filter={json.dumps(include_filter)}\n"
        f"exclude_filter={json.dumps(exclude_filter)}\n"
        'export_path=""\n\n'
        "[preset.0.options]\n\n"
        'custom_template/debug=""\n'
        'custom_template/release=""\n'
        "variant/extensions_support=false\n"
        "variant/thread_support=false\n"
        "vram_texture_compression/for_desktop=true\n"
        "vram_texture_compression/for_mobile=true\n"
        "html/export_icon=true\n"
        'html/custom_html_shell=""\n'
        f"html/head_include={json.dumps(head_include, ensure_ascii=False)}\n"
        "html/canvas_resize_policy=2\n"
        "html/focus_canvas_on_start=true\n"
        "html/experimental_virtual_keyboard=false\n"
        "progressive_web_app/enabled=false\n"
        "progressive_web_app/ensure_cross_origin_isolation_headers=false\n"
    )


def _run_checked(
    command: list[str],
    *,
    env: dict[str, str],
    timeout: int,
    label: str,
) -> subprocess.CompletedProcess[str]:
    result = subprocess.run(
        command,
        env=env,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        timeout=timeout,
    )
    combined = result.stdout + "\n" + result.stderr
    if result.returncode != 0 or "ERROR:" in combined or "SCRIPT ERROR" in combined:
        raise RuntimeError(
            f"{label}失败（exit={result.returncode}）：\n"
            f"{result.stdout[-5000:]}\n{result.stderr[-5000:]}"
        )
    return result


def _resolve_godot_bin(explicit: str | None) -> str:
    candidates = [explicit, os.environ.get("GODOT_BIN"), os.environ.get("GODOT4_BIN"), "godot", "godot4"]
    for item in candidates:
        if not item:
            continue
        direct = Path(item)
        if direct.is_file():
            return str(direct.resolve())
        found = shutil.which(item)
        if found:
            return found
    raise RuntimeError("未找到 Godot 4.8 可执行文件，请用 --godot-bin 或 GODOT_BIN 指定。")


def _locate_web_template(godot_version: str) -> Path:
    match = re.search(r"(\d+\.\d+(?:\.\d+)?\.stable)", godot_version)
    if not match:
        raise RuntimeError(f"无法从 Godot 版本识别稳定模板目录：{godot_version!r}")
    data_home = Path(os.environ.get("XDG_DATA_HOME") or (Path.home() / ".local/share"))
    path = data_home / "godot" / "export_templates" / match.group(1) / "web_nothreads_release.zip"
    if not path.is_file():
        raise FileNotFoundError(f"缺少官方单线程 Web Release 模板：{path}")
    return path


def _extract_godot_mit_text(godot_bin: str, work_dir: Path) -> str:
    out_path = work_dir / "godot_mit.txt"
    script_path = work_dir / "dump_mit.gd"
    script_path.write_text(
        "extends SceneTree\n"
        "func _init() -> void:\n"
        f"\tvar file := FileAccess.open({json.dumps(str(out_path.resolve()))}, FileAccess.WRITE)\n"
        "\tif file == null:\n"
        "\t\tquit(2)\n"
        "\t\treturn\n"
        "\tfile.store_string(Engine.get_license_text())\n"
        "\tfile.close()\n"
        "\tquit(0)\n",
        encoding="utf-8",
    )
    subprocess.run(
        [godot_bin, "--headless", "--script", str(script_path)],
        check=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        timeout=60,
    )
    text = out_path.read_text(encoding="utf-8").strip() + "\n"
    if "Permission is hereby granted" not in text or len(text) < 500:
        raise RuntimeError("未能提取完整 Godot MIT 许可正文。")
    return text


def _validate_docs_url(value: str) -> str:
    parsed = urllib.parse.urlparse(value)
    if (
        parsed.scheme != "https"
        or not parsed.hostname
        or parsed.username
        or parsed.password
        or parsed.query
        or parsed.fragment
    ):
        raise ValueError(f"文档链接必须是不含凭据、查询串或片段的 HTTPS URL：{value!r}")
    return value


def _theme_assets(repo_root: Path) -> tuple[str, str]:
    theme_dir = repo_root / "docs-site/.vitepress/theme"
    theme_css = (theme_dir / "style.css").read_text(encoding="utf-8")
    toggle_source = (theme_dir / "toggle.ts").read_text(encoding="utf-8")
    css_match = re.search(r"const TOGGLE_CSS = `([\s\S]*?)`", toggle_source)
    html_match = re.search(r"const TOGGLE_HTML = `([\s\S]*?)`", toggle_source)
    if not css_match or not html_match or "${" in css_match.group(1) or "${" in html_match.group(1):
        raise RuntimeError("未能从共享 toggle.ts 提取静态昼夜开关模板。")
    toggle_css = css_match.group(1).replace(":host", ".entry-appearance-host")
    toggle_html = html_match.group(1)
    bridge_css = (repo_root / "web_preview/bridge.css").read_text(encoding="utf-8")
    combined_css = f"{theme_css}\n{toggle_css}\n{bridge_css}"
    if re.search(r"@import\b", combined_css, re.IGNORECASE):
        raise RuntimeError("预览外壳样式禁止外部 @import。")
    for raw_url in re.findall(r"url\(\s*([^)]+?)\s*\)", combined_css, re.IGNORECASE):
        target = raw_url.strip("'\" ")
        if target.startswith("data:"):
            continue
        parsed = urllib.parse.urlparse(target)
        if parsed.scheme or target.startswith("//") or target.startswith("/") or ".." in target.split("/"):
            raise RuntimeError(f"预览外壳样式包含非本地资源 URL：{target}")
    return combined_css, toggle_html


def _render_shell(
    *,
    title: str,
    prefix: str,
    docs_url: str,
    active: str,
    body_html: str,
    toggle_html: str,
) -> str:
    docs_url = _validate_docs_url(docs_url)
    if re.search(r"\sstyle\s*=", body_html, re.IGNORECASE) or "<style" in body_html.lower():
        raise ValueError("外壳正文片段禁止内联 style 属性或 <style> 块（CSP style-src 'self'）。")
    nav_items = (
        ("home", "首页", prefix),
        ("play", "开始试玩", f"{prefix}game/index.html"),
        ("docs", "使用文档", docs_url),
        ("source", "源码与许可", f"{prefix}sources/index.html"),
    )

    def render_nav() -> str:
        links = []
        for key, label, href in nav_items:
            cls = "VPNavBarMenuLink active" if key == active else "VPNavBarMenuLink"
            current = ' aria-current="page"' if key == active else ""
            links.append(f'<a class="{cls}" href="{html.escape(href, quote=True)}"{current}>{label}</a>')
        return "".join(links)

    controls = (
        '<div class="entry-controls" aria-label="显示设置">'
        '<button class="VPSwitch docs-appearance-mounted" type="button" data-appearance role="switch" '
        'aria-checked="false" aria-label="切换到深色模式">'
        f'<span class="entry-appearance-host" aria-hidden="true">{toggle_html}</span></button></div>'
    )
    nav_html = render_nav()
    return (
        "<!doctype html>\n"
        '<html lang="zh-CN">\n<head>\n'
        '  <meta charset="utf-8">\n'
        '  <meta name="viewport" content="width=device-width,initial-scale=1">\n'
        '  <meta http-equiv="Content-Security-Policy" content="default-src \'self\'; script-src \'self\'; style-src \'self\'; img-src \'self\' data:; font-src \'self\'; object-src \'none\'; base-uri \'none\'; form-action \'none\'">\n'
        f"  <title>{html.escape(title)} · Starweave 星织</title>\n"
        f'  <link rel="icon" type="image/svg+xml" href="{prefix}brand/logo.svg">\n'
        f'  <link rel="stylesheet" href="{prefix}preview.css">\n'
        f'  <script src="{prefix}preview.js"></script>\n'
        "</head>\n"
        '<body><a class="entry-skip" href="#content">跳到主要内容</a>\n'
        '<div class="entry-shell">\n'
        '<header class="entry-header VPNav"><div class="VPNavBar"><div class="entry-bar">\n'
        f'<a class="entry-brand" href="{prefix}" aria-label="Starweave 星织首页"><img src="{prefix}brand/logo.png" width="32" height="32" alt=""><span>Starweave <small>星织</small></span></a>\n'
        f'<nav class="entry-nav" aria-label="主导航">{nav_html}</nav>{controls}\n'
        '<details class="entry-menu"><summary aria-label="导航与显示设置"><svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" aria-hidden="true"><path d="M4 6h16M4 12h16M4 18h16"/></svg></summary>'
        f'<div class="entry-menu-panel"><nav aria-label="手机导航">{nav_html}</nav>{controls}</div></details>\n'
        "</div></div></header>\n"
        f'<main class="entry-main" id="content">{body_html}</main>\n'
        '<footer class="entry-footer VPFooter"><div class="entry-footer-links">'
        f'<a href="{prefix}">Starweave · 星织</a>'
        f'<a href="{html.escape(docs_url, quote=True)}">使用文档</a>'
        f'<a href="{prefix}sources/index.html">对应源码与许可</a>'
        '<a href="https://github.com/CyberNova2333/starweave" rel="noopener noreferrer">GitHub ↗</a></div>'
        "<p>AGPL-3.0-only · 字体与第三方素材遵循各自许可</p><p>Starweave · 星织 — 模块化 RPG 引擎底座</p></footer>\n"
        "</div>\n</body>\n</html>\n"
    )


def _build_license_files(
    stage: Path,
    repo_root: Path,
    *,
    godot_mit_text: str,
    source_commit: str,
    source_dirty: bool,
    plugin_version: str,
    engine_version: str,
    docs_url: str = DEFAULT_DOCS_URL,
) -> None:
    licenses = stage / "licenses"
    licenses.mkdir(parents=True, exist_ok=True)
    for rel in ROOT_LEGAL_FILES:
        shutil.copyfile(repo_root / rel, licenses / Path(rel).name)
    for rel in KENNEY_LICENSE_FILES:
        shutil.copyfile(repo_root / rel, licenses / Path(rel).name)
    for name in THEME_FONT_LICENSES:
        shutil.copyfile(repo_root / THEME_FONTS_DIR / name, licenses / name)
    shutil.copyfile(repo_root / FONT_LICENSE_REL, licenses / "OFL.txt")
    _write_text(licenses / "GODOT_ENGINE_MIT_LICENSE.txt", godot_mit_text)

    source_ref = f"{SOURCE_REPO_URL}/tree/{source_commit}"
    archive_ref = f"{SOURCE_REPO_URL}/archive/{source_commit}.zip"
    dirty_note = (
        "本地产物包含未提交工作区修改；上方提交仅为基础提交，不能单独完整重现本地脏工作区。"
        if source_dirty
        else "本地或 CI 构建时工作区为干净状态，提交树可直接对应本次第一方源码。"
    )
    readme = (
        f"Starweave Sandbox Web Preview（插件版本 {plugin_version}，运行时兼容版本 {engine_version}）\n\n"
        f"对应源码提交：{source_commit}\n"
        f"提交浏览：{source_ref}\n"
        f"源码归档：{archive_ref}\n"
        f"工作区状态：{dirty_note}\n\n"
        "复现入口：仓库 tools/build_web_preview.py 与 web_preview/README.md。\n"
        "字体来源、子集生成与完整 OFL：licenses/OFL.txt，以及源码仓库 web_preview/fonts/README.md。\n"
        "Godot 运行时许可：licenses/GODOT_ENGINE_MIT_LICENSE.txt；当前 Web 运行时内嵌第三方组件的完整版权和许可证正文可在游戏内「许可与声明 → Godot与第三方」离线查看。\n"
        "提示：沙盒内置许可页的分段 0 沿用原生发行说明中的 v0.1.0 标签文案；阶段 C 标签尚未创建，本网页实际源码以本文件上方提交哈希与归档链接为准。\n"
        "沙盒原生正式版与网页预览边界见仓库 ADR-0019、ADR-0020。\n"
    )
    _write_text(licenses / "README.txt", readme)

    labels = [
        ("项目许可与来源说明（README.txt）", "README.txt"),
        ("GNU AGPL-3.0-only 完整原文", "LICENSE"),
        ("附加条款 v1.6.7-r4（简体中文权威版）", "LICENSE-ADDITIONAL_TERMS-zh-CN.md"),
        ("附加条款 v1.6.7-r4（英文参考译文）", "LICENSE-ADDITIONAL_TERMS-en.md"),
        ("人员署名、AI 工具与资产许可台账", "ASSETS_LICENSES.md"),
        ("第三方材料快速索引", "THIRD_PARTY_NOTICES.md"),
        ("Noto CJK 子集 SIL OFL 1.1 与来源说明", "OFL.txt"),
        ("IBM Plex Sans SIL OFL 1.1", "LICENSE-ibm-plex-sans.txt"),
        ("JetBrains Mono SIL OFL 1.1", "LICENSE-jetbrains-mono.txt"),
        ("Godot Engine MIT License", "GODOT_ENGINE_MIT_LICENSE.txt"),
        ("Kenney 1-Bit Pack CC0", Path(KENNEY_LICENSE_FILES[0]).name),
        ("Kenney Music Jingles CC0", Path(KENNEY_LICENSE_FILES[1]).name),
        ("Kenney Digital Audio CC0", Path(KENNEY_LICENSE_FILES[2]).name),
    ]
    links = "\n".join(
        f'<a href="{html.escape(href, quote=True)}">{html.escape(label)}</a>' for label, href in labels
    )
    body = (
        '<section class="entry-hero VPHero entry-hero--compact"><div class="main">'
        '<p class="entry-eyebrow">开放源代码</p>'
        '<h1 class="heading"><span class="name"><span class="clip">Starweave</span></span>'
        '<span class="text">明文许可与来源</span></h1>'
        '<p class="tagline">无需启动游戏即可阅读的许可、第三方声明与构建来源文件。</p>'
        f'<div class="entry-actions"><a class="entry-button entry-button--primary" href="../sources/index.html">返回源码与许可</a>'
        '<a class="entry-button" href="../game/index.html">开始试玩</a></div></div>'
        '<div class="entry-hero-art"><img src="../brand/logo.png" width="180" height="180" alt=""></div></section>'
        '<section class="entry-card entry-card-gap">'
        '<p>完整 Godot Web 运行时第三方组件版权与许可证正文可在游戏标题页「许可与声明 → Godot与第三方」中由当前 Web 运行时的 Engine API 直接读取。</p></section>'
        f'<section class="entry-license-links" aria-label="许可文件列表">{links}</section>'
    )
    _, toggle_html = _theme_assets(repo_root)
    _write_text(
        licenses / "index.html",
        _render_shell(
            title="许可与来源说明",
            prefix="../",
            docs_url=docs_url,
            active="source",
            body_html=body,
            toggle_html=toggle_html,
        ),
    )


def _build_landing(
    repo_root: Path,
    stage: Path,
    *,
    source_commit: str,
    source_dirty: bool,
    plugin_version: str = "",
    docs_url: str = DEFAULT_DOCS_URL,
) -> None:
    docs_url = _validate_docs_url(docs_url)
    site_src = repo_root / "web_preview" / "site"
    _reject_symlinks(site_src)
    expected_sources = {"landing.html", "sources.html", "preview.js"}
    actual_sources = {item.name for item in site_src.iterdir()}
    if actual_sources != expected_sources:
        raise ValueError(f"落地页源文件集合异常：{sorted(actual_sources)}")

    (stage / "brand").mkdir(parents=True, exist_ok=True)
    shutil.copyfile(repo_root / BRAND_SVG_REL, stage / "brand/logo.svg")
    shutil.copyfile(repo_root / BRAND_PNG_REL, stage / "brand/logo.png")
    fonts_stage = stage / "fonts"
    fonts_stage.mkdir(parents=True, exist_ok=True)
    for name in THEME_FONT_FILES:
        shutil.copyfile(repo_root / THEME_FONTS_DIR / name, fonts_stage / name)

    css_text, toggle_html = _theme_assets(repo_root)
    _write_text(stage / "preview.css", css_text)
    shutil.copyfile(site_src / "preview.js", stage / "preview.js")

    landing_body = (site_src / "landing.html").read_text(encoding="utf-8")
    landing_body = landing_body.replace("__ROOT__", "./").replace(
        "__DOCS_URL__", html.escape(docs_url, quote=True)
    )
    commit_url = f"{SOURCE_REPO_URL}/tree/{source_commit}"
    archive_url = f"{SOURCE_REPO_URL}/archive/{source_commit}.zip"
    state_label = "本地预览构建（含未提交修改）" if source_dirty else "当前预览来源"
    sources_body = (site_src / "sources.html").read_text(encoding="utf-8")
    source_replacements = {
        "__ROOT__": "../",
        "__DOCS_URL__": html.escape(docs_url, quote=True),
        "__SOURCE_COMMIT__": html.escape(source_commit),
        "__SOURCE_COMMIT_SHORT__": html.escape(source_commit[:12]),
        "__SOURCE_COMMIT_URL__": html.escape(commit_url, quote=True),
        "__SOURCE_ARCHIVE_URL__": html.escape(archive_url, quote=True),
        "__SOURCE_STATE_LABEL__": html.escape(state_label),
    }
    for token, value in source_replacements.items():
        sources_body = sources_body.replace(token, value)

    pages = (
        (stage / "index.html", "在线试玩", "./", "home", landing_body),
        (stage / "sources" / "index.html", "对应源码与许可", "../", "source", sources_body),
    )
    for path, title, prefix, active, body in pages:
        rendered = _render_shell(
            title=title,
            prefix=prefix,
            docs_url=docs_url,
            active=active,
            body_html=body,
            toggle_html=toggle_html,
        )
        if re.search(r"__[A-Z][A-Z0-9_]+__", rendered):
            raise RuntimeError(f"生成页面存在未替换占位符：{path.name}")
        _write_text(path, rendered)


def _reject_symlinks(root: Path) -> None:
    if root.is_symlink():
        raise ValueError(f"目录不得为符号链接：{root}")
    for current, dirnames, filenames in os.walk(root, followlinks=False):
        for name in (*dirnames, *filenames):
            candidate = Path(current) / name
            if candidate.is_symlink():
                raise ValueError(f"禁止符号链接：{candidate}")


def _is_safe_relative_path(rel: str) -> bool:
    if not rel or rel.startswith("/") or "\\" in rel or "\x00" in rel or rel.startswith("."):
        return False
    parts = rel.split("/")
    return all(part not in ("", ".", "..") for part in parts) and not any(":" in part for part in parts)


def write_manifest(stage: Path, metadata: dict[str, object]) -> dict[str, object]:
    files: dict[str, dict[str, object]] = {}
    for path in sorted(stage.rglob("*"), key=lambda p: p.relative_to(stage).as_posix()):
        if path.is_symlink():
            raise ValueError(f"预览产物禁止符号链接：{path}")
        if path.is_dir():
            continue
        rel = path.relative_to(stage).as_posix()
        if not _is_safe_relative_path(rel) or rel == PREVIEW_MANIFEST_NAME:
            raise ValueError(f"非法或保留预览文件路径：{rel}")
        if path.stat().st_size > MAX_PREVIEW_FILE_BYTES:
            raise ValueError(f"预览单文件超过大小上限：{rel}")
        files[rel] = {"bytes": path.stat().st_size, "sha256": sha256_file(path)}
    total_bytes = sum(int(item["bytes"]) for item in files.values())
    if total_bytes > MAX_PREVIEW_TOTAL_BYTES:
        raise ValueError(f"预览产物总大小超过上限：{total_bytes}")
    manifest = {"schema_version": 1, **metadata, "files": files}
    _write_text(stage / PREVIEW_MANIFEST_NAME, json.dumps(manifest, ensure_ascii=False, sort_keys=True, indent=2) + "\n")
    return manifest


def validate_manifest_data(manifest: object, expected_commit: str | None = None) -> dict[str, object]:
    if not isinstance(manifest, dict) or manifest.get("schema_version") != 1:
        raise ValueError("预览清单 schema_version 不受支持。")
    commit = manifest.get("source_commit")
    if not isinstance(commit, str) or not _HEX_40_RE.fullmatch(commit):
        raise ValueError("预览清单 source_commit 不是 40 位十六进制提交号。")
    if expected_commit is not None and commit != expected_commit:
        raise ValueError(f"预览来源提交不匹配：期望 {expected_commit}，实际 {commit}")
    if manifest.get("thread_support") is not False or manifest.get("extensions_support") is not False:
        raise ValueError("预览清单必须声明 thread_support=false 且 extensions_support=false")
    files = manifest.get("files")
    if not isinstance(files, dict) or not files:
        raise ValueError("预览清单 files 必须为非空对象。")
    missing_required = sorted(REQUIRED_SITE_FILES - set(files.keys()))
    if missing_required:
        raise ValueError(f"预览清单缺少必需文件：{missing_required}")
    lower_seen: set[str] = set()
    for rel, item in files.items():
        if (
            not isinstance(rel, str)
            or not _is_safe_relative_path(rel)
            or rel.lower() in lower_seen
            or not isinstance(item, dict)
            or not isinstance(item.get("bytes"), int)
            or item["bytes"] <= 0
            or not isinstance(item.get("sha256"), str)
            or not re.fullmatch(r"[0-9a-f]{64}", item["sha256"])
        ):
            raise ValueError(f"清单条目格式非法：{rel!r}")
        lower_seen.add(rel.lower())
    return manifest


def verify_manifest(site_dir: Path, expected_commit: str | None = None) -> dict[str, object]:
    if site_dir.is_symlink() or not site_dir.is_dir():
        raise ValueError(f"预览目录无效或为符号链接：{site_dir}")
    site_dir = site_dir.resolve()
    manifest_path = site_dir / PREVIEW_MANIFEST_NAME
    if not manifest_path.is_file():
        raise ValueError(f"缺少 {PREVIEW_MANIFEST_NAME}")
    manifest = validate_manifest_data(json.loads(manifest_path.read_text(encoding="utf-8")), expected_commit)
    files = manifest["files"]

    actual_files: set[str] = set()
    lower_seen: set[str] = set()
    total = 0
    for path in site_dir.rglob("*"):
        if path.is_symlink():
            raise ValueError(f"预览目录存在符号链接：{path}")
        if path.is_dir():
            continue
        rel = path.relative_to(site_dir).as_posix()
        if rel == PREVIEW_MANIFEST_NAME:
            continue
        if not _is_safe_relative_path(rel) or rel.lower() in lower_seen:
            raise ValueError(f"预览目录存在非法或大小写冲突路径：{rel}")
        lower_seen.add(rel.lower())
        actual_files.add(rel)

    expected_files = set(files.keys())
    if actual_files != expected_files:
        extra = sorted(actual_files - expected_files)
        missing = sorted(expected_files - actual_files)
        raise ValueError(f"预览目录与清单不一致：额外={extra[:10]}，缺失={missing[:10]}")
    for rel, item in files.items():
        if not isinstance(rel, str) or not _is_safe_relative_path(rel) or not isinstance(item, dict):
            raise ValueError(f"清单条目格式非法：{rel!r}")
        data = (site_dir / rel).read_bytes()
        total += len(data)
        if item.get("bytes") != len(data) or item.get("sha256") != sha256_bytes(data):
            raise ValueError(f"预览文件哈希或大小不匹配：{rel}")
    if total > MAX_PREVIEW_TOTAL_BYTES:
        raise ValueError("预览目录总大小超过上限。")
    return manifest


def _verify_game_pck_and_layout(game_dir: Path) -> dict[str, object]:
    required = ("index.html", "index.js", "index.wasm", "index.pck")
    for name in required:
        path = game_dir / name
        if not path.is_file() or path.stat().st_size == 0:
            raise RuntimeError(f"Web 导出缺少有效文件：{name}")
    for path in game_dir.iterdir():
        name = path.name.lower()
        if name.endswith((".worker.js", ".service.worker.js", ".gdextension")):
            raise RuntimeError(f"单线程无扩展预览不应包含文件：{path.name}")
    pck_entries = native_export.collect_pck_entries(game_dir / "index.pck")
    isolation_errors = native_export.inspect_archive_isolation(pck_entries, is_android=False)
    if isolation_errors:
        raise RuntimeError(f"Web PCK 隔离或许可检查失败：{isolation_errors}")
    if "preview_fonts/OFL.txt" not in pck_entries:
        raise RuntimeError("Web PCK 未包含字体 OFL 正文。")
    if any(item.endswith(".gdextension") for item in pck_entries):
        raise RuntimeError("Web PCK 不应包含 GDExtension 声明。")
    if not any("cjk_regular" in item for item in pck_entries):
        raise RuntimeError("Web PCK 未找到 CJK 字体导入资源或重映射记录。")
    html_text = (game_dir / "index.html").read_text(encoding="utf-8")
    if "index.js" not in html_text:
        raise RuntimeError("Web index.html 未引用入口脚本。")
    return {"pck_entries": len(pck_entries), "isolation_errors": 0}


def _publish_staged_directory(staged: Path, destination: Path) -> None:
    destination = destination.absolute()
    parent = destination.parent
    parent.mkdir(parents=True, exist_ok=True)
    if destination.is_symlink():
        raise ValueError(f"拒绝覆盖符号链接输出目录：{destination}")
    if destination.exists():
        marker = destination / PREVIEW_MANIFEST_NAME
        if not destination.is_dir() or not marker.is_file():
            raise ValueError(f"拒绝覆盖非本工具生成的非空目录：{destination}")
        try:
            existing = json.loads(marker.read_text(encoding="utf-8"))
        except (OSError, ValueError) as exc:
            raise ValueError(f"既有目录的预览标记损坏，拒绝覆盖：{destination}") from exc
        if not isinstance(existing, dict) or existing.get("schema_version") != 1:
            raise ValueError(f"既有目录不属于可替换的网页预览产物：{destination}")
        backup = parent / f".{destination.name}.backup.{os.getpid()}"
        if backup.exists():
            raise RuntimeError(f"备份路径已存在：{backup}")
        os.replace(destination, backup)
        try:
            os.replace(staged, destination)
        except BaseException:
            os.replace(backup, destination)
            raise
        shutil.rmtree(backup)
    else:
        os.replace(staged, destination)


def build_web_preview(
    *,
    repo_root: Path = ROOT,
    out_dir: Path,
    godot_bin: str | None = None,
    require_clean_source: bool = False,
    docs_url: str = DEFAULT_DOCS_URL,
) -> dict[str, object]:
    docs_url = _validate_docs_url(docs_url)
    repo_root = repo_root.resolve()
    out_dir = out_dir.absolute()
    godot_bin = _resolve_godot_bin(godot_bin)
    if not out_dir.name or out_dir == repo_root or out_dir == Path(out_dir.anchor):
        raise ValueError(f"拒绝不安全的输出目录：{out_dir}")
    if out_dir.is_symlink():
        raise ValueError(f"输出目录不得为符号链接：{out_dir}")
    for protected in ("addons", "samples", "docs", "tools", ".git", "brand"):
        protected_path = (repo_root / protected).resolve()
        try:
            out_dir.resolve().relative_to(protected_path)
        except ValueError:
            continue
        raise ValueError(f"输出目录不得写入源码目录：{out_dir}")

    version_output = subprocess.run(
        [godot_bin, "--version"], check=True, text=True, capture_output=True, timeout=30
    ).stdout.strip()
    if "4.8." not in version_output or "stable" not in version_output:
        raise RuntimeError(f"网页预览要求 Godot 4.8 stable，当前为：{version_output}")
    template_path = _locate_web_template(version_output)
    template_sha = sha256_file(template_path)

    plugin_cfg_text = (repo_root / "addons/starweave/plugin.cfg").read_text(encoding="utf-8")
    plugin_version = release_pkg.parse_plugin_version_text(plugin_cfg_text, allow_prerelease=True)
    engine_version = release_pkg.parse_runtime_engine_version_text(
        (repo_root / "addons/starweave/runtime/game_runtime.gd").read_text(encoding="utf-8")
    )
    commit_result = subprocess.run(
        ["git", "rev-parse", "HEAD"], cwd=repo_root, check=True, text=True, capture_output=True, timeout=30
    )
    source_commit = commit_result.stdout.strip()
    if not _HEX_40_RE.fullmatch(source_commit):
        raise RuntimeError(f"无法确认 Git 来源提交：{source_commit!r}")
    dirty_result = subprocess.run(
        ["git", "status", "--porcelain=v1", "--untracked-files=all"],
        cwd=repo_root,
        check=True,
        text=True,
        capture_output=True,
        timeout=30,
    )
    source_dirty = bool(dirty_result.stdout.strip())
    if require_clean_source and source_dirty:
        raise RuntimeError("要求干净源码构建，但工作区存在未提交变更。")

    font_provenance = verify_font_provenance(repo_root)
    codepoints = collect_preview_codepoints(repo_root)
    out_dir.parent.mkdir(parents=True, exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix=".web_preview_work_", dir=str(out_dir.parent)))
    try:
        package_dir = work / "package"
        package_result = release_pkg.build_release_package(
            repo_root, package_dir, allow_prerelease=True
        )
        addon_zip = Path(str(package_result["zip_path"]))

        project_dir = work / "project"
        project_dir.mkdir(parents=True)
        native_export._safe_extract_zip(addon_zip, project_dir)
        sandbox_src = repo_root / "samples" / "sandbox"
        native_export._reject_symlinks_under(sandbox_src)
        shutil.copytree(sandbox_src, project_dir / "samples" / "sandbox")

        font_stage = project_dir / "preview_fonts"
        font_stage.mkdir(parents=True)
        shutil.copyfile(repo_root / FONT_REL, font_stage / "cjk_regular.otf")
        shutil.copyfile(repo_root / FONT_LICENSE_REL, font_stage / "OFL.txt")
        brand_stage = project_dir / "preview_brand"
        brand_stage.mkdir(parents=True)
        shutil.copyfile(repo_root / BRAND_PNG_REL, brand_stage / "logo.png")

        (project_dir / "project.godot").write_text(
            render_web_project_godot(plugin_version=plugin_version, engine_version=engine_version, initial_import=True),
            encoding="utf-8",
            newline="\n",
        )
        (project_dir / "export_presets.cfg").write_text(
            render_web_export_presets(), encoding="utf-8", newline="\n"
        )

        env = os.environ.copy()
        env["XDG_CONFIG_HOME"] = str(work / "xdg_config")
        env["XDG_CACHE_HOME"] = str(work / "xdg_cache")
        env["PYTHONDONTWRITEBYTECODE"] = "1"
        Path(env["XDG_CONFIG_HOME"]).mkdir(parents=True, exist_ok=True)
        Path(env["XDG_CACHE_HOME"]).mkdir(parents=True, exist_ok=True)

        _run_checked(
            [godot_bin, "--headless", "--import", "--path", str(project_dir)],
            env=env,
            timeout=240,
            label="Web 资源首次导入",
        )
        (project_dir / "project.godot").write_text(
            render_web_project_godot(plugin_version=plugin_version, engine_version=engine_version),
            encoding="utf-8",
            newline="\n",
        )
        _run_checked(
            [godot_bin, "--headless", "--import", "--path", str(project_dir)],
            env=env,
            timeout=240,
            label="Web 主题与图标二次导入",
        )
        font_report = verify_font_coverage(godot_bin, project_dir, codepoints, work, env)

        raw_game = work / "raw_game"
        raw_game.mkdir(parents=True)
        _run_checked(
            [godot_bin, "--headless", "--path", str(project_dir), "--export-release", "Web", str(raw_game / "index.html")],
            env=env,
            timeout=360,
            label="Web Release 导出",
        )
        game_report = _verify_game_pck_and_layout(raw_game)

        stage = work / "site"
        stage.mkdir(parents=True)
        shutil.copytree(raw_game, stage / "game")
        _build_license_files(
            stage,
            repo_root,
            godot_mit_text=_extract_godot_mit_text(godot_bin, work),
            source_commit=source_commit,
            source_dirty=source_dirty,
            plugin_version=plugin_version,
            engine_version=engine_version,
            docs_url=docs_url,
        )
        _build_landing(
            repo_root,
            stage,
            plugin_version=plugin_version,
            source_commit=source_commit,
            source_dirty=source_dirty,
            docs_url=docs_url,
        )
        manifest = write_manifest(
            stage,
            {
                "product": "Starweave Sandbox Web Preview",
                "docs_url": docs_url,
                "source_commit": source_commit,
                "source_dirty": source_dirty,
                "plugin_version": plugin_version,
                "engine_version": engine_version,
                "addon_zip_sha256": sha256_file(addon_zip),
                "addon_source_tree_sha256": package_result["source_tree_sha256"],
                "godot_version": version_output,
                "web_template_name": template_path.name,
                "web_template_sha256": template_sha,
                "font_sha256": font_provenance["sha256"],
                "brand_logo_sha256": sha256_file(repo_root / BRAND_PNG_REL),
                "thread_support": False,
                "extensions_support": False,
            },
        )
        verify_manifest(stage, source_commit)
        _publish_staged_directory(stage, out_dir)
        return {
            "ok": True,
            "out_dir": str(out_dir),
            "source_commit": source_commit,
            "source_dirty": source_dirty,
            "plugin_version": plugin_version,
            "engine_version": engine_version,
            "manifest_files": len(manifest["files"]),
            "font": font_report,
            "game": game_report,
        }
    finally:
        shutil.rmtree(work, ignore_errors=True)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="构建 Starweave 中性沙盒网页预览静态产物（不写回源码或原生冻结目录）。")
    parser.add_argument("--out-dir", default=str(ROOT / "dist" / "web-preview"), help="输出目录（默认 dist/web-preview）")
    parser.add_argument("--godot-bin", default=None, help="Godot 4.8 stable 可执行文件路径或命令")
    parser.add_argument("--require-clean-source", action="store_true", help="要求 Git 工作区无未提交文件（CI 正式构建使用）")
    parser.add_argument("--docs-url", default=DEFAULT_DOCS_URL, help="外壳“使用文档”链接目标（须为 HTTPS URL）")
    args = parser.parse_args(argv)
    try:
        result = build_web_preview(
            out_dir=Path(args.out_dir),
            godot_bin=args.godot_bin,
            require_clean_source=args.require_clean_source,
            docs_url=args.docs_url,
        )
    except Exception as exc:
        print(f"[web-preview-build][FAIL] {exc}", file=sys.stderr)
        return 1
    print(
        f"[web-preview-build][PASS] 插件 v{result['plugin_version']}，文件 {result['manifest_files']} 项，"
        f"字体覆盖 {result['font']['checked_codepoints']} 码点，PCK {result['game']['pck_entries']} 项，"
        f"输出：{result['out_dir']}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
