#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""无密钥官方中性沙盒跨平台导出与随附许可归档工具（纯 Python 3.10+ 标准库）。

职责边界（ADR-0019 §5–§6 · 批 P3c）：
1. 独立于日常三层门禁（tools/check_all.py），不引入任何私钥、口令或本机绝对路径；
2. 基于已核验的候选插件包 starweave-addon-<version>.zip 与 samples/sandbox/ 源码创建洁净导出工程，
   使用 Godot 4.8 官方导出模板生成 Linux/Windows/macOS Release 归档及未签名 Android arm64-v8a Release APK；
3. 通过当前导出所用 Godot 运行时内置 Engine 许可 API 自动提取运行时 MIT 与第三方组件版权/许可正文，
   与 AGPL-3.0-only、附加条款 v1.6.7-r4、Kenney CC0 原文及对应源码说明一同明文随附至发行归档顶层；
4. 仅在显式传入 --include-orient6 时，额外生成绝不对外分发的同源临时 orientation=6 本地调试旋转验证 APK；
5. 自动核验三端桌面 PCK 逐字节一致、零编辑器残留、包内许可完整及导出产物离线许可读取完整性。
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import posixpath
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP_DISPLAY_NAME = "Starweave Sandbox"
APP_ID = "io.github.cybernova2333.starweave.sandbox"
ORIENT6_APP_ID = "io.github.cybernova2333.starweave.sandbox.orient6"
APP_VERSION = "0.1.0"
ANDROID_VERSION_CODE = 1
SOURCE_REPO_URL = "https://github.com/CyberNova2333/starweave"
SOURCE_TAG = f"v{APP_VERSION}"
SANDBOX_ICON_RES = "res://samples/sandbox/assets/icon.svg"

ANDROID_TEMPLATE_LICENSE = "samples/sandbox/assets/LICENSES/ANDROID_TEMPLATE_NOTICES.txt"

DESKTOP_INCLUDE_FILTER = (
    "samples/sandbox/assets/LICENSES/KENNEY_*.txt,"
    "addons/starweave/LICENSE*,"
    "addons/starweave/ASSETS_LICENSES.md,"
    "addons/starweave/THIRD_PARTY_NOTICES.md"
)
ANDROID_INCLUDE_FILTER = (
    "samples/sandbox/assets/LICENSES/*.txt,"
    "addons/starweave/LICENSE*,"
    "addons/starweave/ASSETS_LICENSES.md,"
    "addons/starweave/THIRD_PARTY_NOTICES.md"
)
EXCLUDE_FILTER = (
    "addons/starweave/editor/*,"
    "addons/starweave/plugin.gd,"
    "addons/starweave/plugin.cfg"
)
DESKTOP_EXCLUDE_FILTER = f"{EXCLUDE_FILTER},{ANDROID_TEMPLATE_LICENSE}"

DETERMINISTIC_ZIP_DATE = (2026, 1, 1, 0, 0, 0)
REGULAR_FILE_ATTR = (0o100644 & 0xFFFF) << 16
EXECUTABLE_FILE_ATTR = (0o100755 & 0xFFFF) << 16

ROOT_LEGAL_FILES = (
    "LICENSE",
    "LICENSE-ADDITIONAL_TERMS-zh-CN.md",
    "LICENSE-ADDITIONAL_TERMS-en.md",
    "ASSETS_LICENSES.md",
    "THIRD_PARTY_NOTICES.md",
)

SANDBOX_ASSET_LICENSES = (
    "samples/sandbox/assets/LICENSES/KENNEY_1BIT_PACK_CC0.txt",
    "samples/sandbox/assets/LICENSES/KENNEY_MUSIC_JINGLES_CC0.txt",
    "samples/sandbox/assets/LICENSES/KENNEY_DIGITAL_AUDIO_CC0.txt",
)

REQUIRED_PACKAGED_LEGAL_PATHS = (
    "addons/starweave/LICENSE",
    "addons/starweave/LICENSE-ADDITIONAL_TERMS-zh-CN.md",
    "addons/starweave/LICENSE-ADDITIONAL_TERMS-en.md",
    "addons/starweave/ASSETS_LICENSES.md",
    "addons/starweave/THIRD_PARTY_NOTICES.md",
    *SANDBOX_ASSET_LICENSES,
)

FORBIDDEN_EXPORT_PREFIXES = (
    "addons/starweave/editor/",
    "docs-site/",
    "samples/rust_extensions/",
)
FORBIDDEN_EXPORT_EXACT = frozenset(
    {
        "addons/starweave/plugin.gd",
        "addons/starweave/plugin.gd.uid",
        "addons/starweave/plugin.cfg",
        "addons/starweave/plugin.gd.remap",
    }
)


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def _atomic_write_text(path: Path, content: str) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f".{path.name}.tmp.{os.getpid()}")
    try:
        tmp.write_text(content, encoding="utf-8", newline="\n")
        os.chmod(tmp, 0o644)
        os.replace(tmp, path)
    except BaseException:
        if tmp.exists():
            tmp.unlink(missing_ok=True)
        raise
    return path


def _atomic_replace_file(src_path: Path, dst_path: Path) -> Path:
    dst_path.parent.mkdir(parents=True, exist_ok=True)
    tmp = dst_path.with_name(f".{dst_path.name}.tmp.{os.getpid()}")
    try:
        shutil.copyfile(src_path, tmp)
        os.chmod(tmp, 0o644)
        os.replace(tmp, dst_path)
    except BaseException:
        if tmp.exists():
            tmp.unlink(missing_ok=True)
        raise
    return dst_path


def write_sha256_file(artifact_path: Path) -> Path:
    digest = sha256_file(artifact_path)
    out = artifact_path.with_name(artifact_path.name + ".sha256")
    return _atomic_write_text(out, f"{digest}  {artifact_path.name}\n")


def render_project_godot(*, is_android: bool, orientation: int, display_name: str = APP_DISPLAY_NAME) -> str:
    lines = [
        "; Engine configuration file.",
        "; 由 tools/export_sandbox_release.py 自动生成的无密钥导出工程配置。",
        "",
        "config_version=5",
        "",
        "[application]",
        "",
        f'config/name="{display_name}"',
        'config/description="Starweave · 星织中性原创 2D RPG 示例沙盒"',
        f'config/version="{APP_VERSION}"',
        'run/main_scene="res://samples/sandbox/main.tscn"',
        'config/features=PackedStringArray("4.8", "GL Compatibility")',
        f'config/icon="{SANDBOX_ICON_RES}"',
        "",
        "[display]",
        "",
        "window/size/viewport_width=640",
        "window/size/viewport_height=360",
        "window/size/window_width_override=960",
        "window/size/window_height_override=540",
        'window/stretch/mode="canvas_items"',
        'window/stretch/aspect="expand"',
        f"window/handheld/orientation={int(orientation)}",
        "",
        "[rendering]",
        "",
        "textures/canvas_textures/default_texture_filter=0",
        'renderer/rendering_method="gl_compatibility"',
        'renderer/rendering_method.mobile="gl_compatibility"',
        "environment/defaults/default_clear_color=Color(0.05, 0.07, 0.12, 1)",
    ]
    if is_android:
        lines.append("textures/vram_compression/import_etc2_astc=true")
    lines.append("")
    return "\n".join(lines)


def render_export_presets(
    *,
    app_id: str = APP_ID,
    display_name: str = APP_DISPLAY_NAME,
    version: str = APP_VERSION,
    version_code: int = ANDROID_VERSION_CODE,
    android_signed: bool = False,
    android_arm64_only: bool = True,
) -> str:
    x86_64_flag = "false" if android_arm64_only else "true"
    signed_flag = "true" if android_signed else "false"
    return (
        "[preset.0]\n\n"
        'name="Linux"\n'
        'platform="Linux"\n'
        "runnable=true\n"
        'export_filter="all_resources"\n'
        f'include_filter="{DESKTOP_INCLUDE_FILTER}"\n'
        f'exclude_filter="{DESKTOP_EXCLUDE_FILTER}"\n'
        'export_path=""\n\n'
        "[preset.0.options]\n\n"
        "binary_format/embed_pck=false\n"
        'binary_format/architecture="x86_64"\n\n'
        "[preset.1]\n\n"
        'name="Windows"\n'
        'platform="Windows Desktop"\n'
        "runnable=true\n"
        'export_filter="all_resources"\n'
        f'include_filter="{DESKTOP_INCLUDE_FILTER}"\n'
        f'exclude_filter="{DESKTOP_EXCLUDE_FILTER}"\n'
        'export_path=""\n\n'
        "[preset.1.options]\n\n"
        "binary_format/embed_pck=false\n"
        'binary_format/architecture="x86_64"\n'
        "application/modify_resources=false\n"
        "codesign/enable=false\n\n"
        "[preset.2]\n\n"
        'name="macOS"\n'
        'platform="macOS"\n'
        "runnable=true\n"
        'export_filter="all_resources"\n'
        f'include_filter="{DESKTOP_INCLUDE_FILTER}"\n'
        f'exclude_filter="{DESKTOP_EXCLUDE_FILTER}"\n'
        'export_path=""\n\n'
        "[preset.2.options]\n\n"
        f'application/bundle_identifier="{app_id}"\n'
        'application/app_category="Games"\n'
        f'application/short_version="{version}"\n'
        f'application/version="{version}"\n'
        "codesign/codesign=1\n"
        "notarization/notarization=0\n\n"
        "[preset.3]\n\n"
        'name="Android"\n'
        'platform="Android"\n'
        "runnable=true\n"
        'export_filter="all_resources"\n'
        f'include_filter="{ANDROID_INCLUDE_FILTER}"\n'
        f'exclude_filter="{EXCLUDE_FILTER}"\n'
        'export_path=""\n\n'
        "[preset.3.options]\n\n"
        "gradle_build/use_gradle_build=false\n"
        "architectures/armeabi-v7a=false\n"
        "architectures/arm64-v8a=true\n"
        "architectures/x86=false\n"
        f"architectures/x86_64={x86_64_flag}\n"
        f"version/code={int(version_code)}\n"
        f'version/name="{version}"\n'
        f'package/unique_name="{app_id}"\n'
        f'package/name="{display_name}"\n'
        f"package/signed={signed_flag}\n"
    )


def render_sandbox_readme(
    *,
    platform: str,
    version: str,
    app_id: str,
    godot_version: str,
    git_head: str,
    addon_sha256: str,
    git_dirty: bool = False,
) -> str:
    platform_notes = {
        "linux": (
            "运行方式：解压后在 Linux x86_64 环境执行 `./sandbox.x86_64`（需保持同目录 `sandbox.pck`）。\n"
            "签名状态：未附加操作系统发行商二进制签名；提供 `.sha256` 用于传输完整性核对（非密码学数字签名）。\n"
            "实测范围：已在 Linux x86_64 物理硬件图形与 PulseAudio 环境下完成实测；实体游戏手柄待具备硬件后补签。"
        ),
        "windows": (
            "运行方式：解压后运行 `sandbox.exe`（需保持同目录 `sandbox.pck`）。\n"
            "签名状态：未经过 Windows Authenticode 商业代码签名，Windows SmartScreen 首次运行可能弹出未知发布者提示；"
            "请核对发行页 `.sha256` 后按需确认运行。\n"
            "实测范围：已在 Windows 11 26H2 虚拟机（ANGLE D3D11 软件渲染 + WASAPI 音频）完成功能验收；实体手柄待补签。"
        ),
        "macos": (
            "运行方式：解压后运行 `Starweave Sandbox.app`（通用二进制 arm64 + x86_64）。\n"
            "签名与未公证说明：本产物仅采用本地 Ad Hoc 签名（`codesign=1`、`notarization=0`），未经 Apple 开发者证书签名与公证。"
            "首次在 macOS 上打开时系统 Gatekeeper 可能拦截提示；请勿全面关闭系统安全保护，可在确认来源与 `.sha256` 后按系统单应用放行指引启动。\n"
            "已验证与未验证范围：当前仅在 Intel x86_64 macOS Sequoia 虚拟机（Apple Software Renderer + dummy 音频回退）完成功能预验；"
            "物理 Mac（Apple Silicon 与 CoreAudio 实体音频硬件）尚未完成实机签收。"
        ),
        "android": (
            "运行方式：在 ARM64（arm64-v8a）Android 设备安装正式已签名 APK（`debuggable=false`）。\n"
            "签名与密码学平台例外说明：由于 Android APK Signature Scheme v2/v3 及系统包管理器当前不支持后量子签名算法，"
            "正式发行 APK 须采用受平台约束的传统签名算法并由项目维护者在受控环境签名（仅限本正式 APK，不扩展至引擎自身）。\n"
            "离线许可阅读：应用主标题页内置「许可与声明」只读视图，无需联网即可完整阅读全部项目许可、素材声明、Godot 运行时第三方正文"
            "及 Android 官方导出模板额外随包运行时组件声明（含 libc++_shared.so LLVM 例外、AndroidX、Kotlin/Coroutines 等）；"
            "本可选归档亦提供等效明文文本副本（含 LICENSES/ANDROID_TEMPLATE_NOTICES.txt）便于不打开应用时直接查阅。"
        ),
    }
    if platform not in platform_notes:
        raise ValueError(f"未知沙盒发行平台：{platform!r}")

    dirty_note = (
        f"（含未提交工作区变更，完整对应源码以发行标签 {SOURCE_TAG} 为准）"
        if git_dirty
        else ""
    )
    return (
        f"Starweave · 星织 — {APP_DISPLAY_NAME}（v{version}）\n"
        f"============================================================\n\n"
        f"产品定位：基于 Starweave {version} 纯净 Godot 插件包构建的中性原创 2D RPG 示例沙盒"
        f"（与面向开发者的插件包 starweave-addon-{version}.zip 分离交付）。\n\n"
        f"一、平台运行、签名与验证边界\n"
        f"{platform_notes[platform]}\n\n"
        f"二、已知硬件待验边界\n"
        f"- 桌面端实体游戏手柄：已完成标准动作映射与单元测试，实体手柄实机签收待具备硬件后补签。\n"
        f"- macOS 实体机音频与 Apple Silicon：尚未在物理 Mac 上完成 CoreAudio 与 Apple Silicon 实机验证。\n\n"
        f"三、许可协议、第三方声明与对应源码获取（AGPL-3.0-only + v1.6.7-r4）\n"
        f"- 第一方源码（引擎底座与示例沙盒）：GNU AGPL-3.0-only（见 LICENSE）及附加条款 v1.6.7-r4"
        f"（中文权威正文 LICENSE-ADDITIONAL_TERMS-zh-CN.md；英文参考译文 LICENSE-ADDITIONAL_TERMS-en.md）。\n"
        f"- 沙盒像素与音频示例素材（Kenney CC0 1.0）：见 LICENSES/KENNEY_*_CC0.txt、ASSETS_LICENSES.md 与 THIRD_PARTY_NOTICES.md。\n"
        f"- Godot 运行时（MIT）及运行时第三方组件版权与完整许可正文：见 LICENSES/GODOT_RUNTIME_AND_THIRD_PARTY.txt"
        f"（由导出所用 Godot {godot_version} 官方二进制内置 Engine 许可 API 生成；亦可在应用标题页「许可与声明」离线查看）。\n"
        f"- 对应源码获取地址：{SOURCE_REPO_URL}（发行标签 {SOURCE_TAG}，当前构建记录基线 Commit：{git_head}{dirty_note}）。\n"
        f"- 无密钥复现构建说明：随源码仓库提供 samples/sandbox/RELEASE_BUILD.md 与 tools/export_sandbox_release.py，"
        f"使用官方 Godot {godot_version} 导出模板即可复现一致的无密钥导出工程。\n"
        f"- 本次构建核对信息：应用标识={app_id}；候选插件包 SHA-256={addon_sha256}。\n"
    )


def collect_pck_entries(pck_path: Path) -> list[str]:
    """解析 Godot 4 GDPC 二进制 PCK 文件索引（兼容 pack format v2 / v3）。"""
    with pck_path.open("rb") as fh:
        magic = fh.read(4)
        if magic != b"GDPC":
            raise ValueError(f"非有效的 Godot PCK 文件：{pck_path}")
        pack_ver, _maj, _min, _patch, flags = struct.unpack("<IIIII", fh.read(20))
        files_base = struct.unpack("<Q", fh.read(8))[0]
        if pack_ver >= 3:
            dir_base = struct.unpack("<Q", fh.read(8))[0]
            fh.seek(dir_base)
        else:
            fh.seek(64, os.SEEK_CUR)
            del files_base
        del flags
        file_count = struct.unpack("<I", fh.read(4))[0]
        entries: list[str] = []
        for _ in range(file_count):
            name_len = struct.unpack("<I", fh.read(4))[0]
            raw_name = fh.read(name_len).rstrip(b"\x00").decode("utf-8")
            fh.seek(8 + 8 + 16 + 4, os.SEEK_CUR)  # offset, size, md5, file_flags
            norm = raw_name.removeprefix("res://").lstrip("/")
            entries.append(norm)
    return sorted(entries)


def inspect_archive_isolation(entries: list[str], *, is_android: bool = False) -> list[str]:
    """核查导出包（PCK 或 APK assets/）零编辑器残留、必需许可声明完整且平台专属声明未越界泄露。"""
    errors: list[str] = []
    norm_set = {posixpath.normpath(e.replace("\\", "/")).lstrip("/") for e in entries}

    for item in sorted(norm_set):
        if item in FORBIDDEN_EXPORT_EXACT:
            errors.append(f"导出包残留禁止的编辑器入口文件：{item}")
        for pref in FORBIDDEN_EXPORT_PREFIXES:
            if item.startswith(pref):
                errors.append(f"导出包残留禁止目录内容：{item}")
                break

    for req in REQUIRED_PACKAGED_LEGAL_PATHS:
        if req not in norm_set:
            errors.append(f"导出包缺少必需的离线许可声明文件：{req}")

    if is_android:
        if ANDROID_TEMPLATE_LICENSE not in norm_set:
            errors.append(f"Android 导出包缺少必需的官方模板额外组件声明：{ANDROID_TEMPLATE_LICENSE}")
    elif ANDROID_TEMPLATE_LICENSE in norm_set:
        errors.append(f"桌面导出包不应包含仅限 Android 模板的声明文件：{ANDROID_TEMPLATE_LICENSE}")

    return errors


def _write_deterministic_zip_bytes(zf: zipfile.ZipFile, arcname: str, data: bytes, *, executable: bool = False) -> None:
    info = zipfile.ZipInfo(filename=arcname, date_time=DETERMINISTIC_ZIP_DATE)
    info.compress_type = zipfile.ZIP_DEFLATED
    info.create_system = 3  # Unix
    info.external_attr = EXECUTABLE_FILE_ATTR if executable else REGULAR_FILE_ATTR
    zf.writestr(info, data)


def collect_plain_legal_bundle(
    root: Path,
    godot_notices_text: str,
    readme_text: str,
    *,
    include_android_template_notices: bool = False,
) -> list[tuple[str, bytes]]:
    """收集面向终端用户直接可读的明文许可、素材授权、Godot 运行时声明及对应源码说明。"""
    items: list[tuple[str, bytes]] = []
    for name in ROOT_LEGAL_FILES:
        src = root / name
        if not src.is_file():
            raise FileNotFoundError(f"缺少仓库根级许可文件：{name}")
        items.append((name, src.read_bytes()))
    for rel in SANDBOX_ASSET_LICENSES:
        src = root / rel
        if not src.is_file():
            raise FileNotFoundError(f"缺少沙盒素材许可文件：{rel}")
        items.append((f"LICENSES/{src.name}", src.read_bytes()))
    if include_android_template_notices:
        and_src = root / ANDROID_TEMPLATE_LICENSE
        if not and_src.is_file():
            raise FileNotFoundError(f"缺少 Android 模板额外组件声明文件：{ANDROID_TEMPLATE_LICENSE}")
        items.append((f"LICENSES/{and_src.name}", and_src.read_bytes()))
    if not godot_notices_text.strip():
        raise ValueError("Godot 运行时与第三方许可正文不得为空。")
    items.append(("LICENSES/GODOT_RUNTIME_AND_THIRD_PARTY.txt", godot_notices_text.encode("utf-8")))
    items.append(("README-SANDBOX.txt", readme_text.encode("utf-8")))
    return items


def _validate_zip_member_path(name: str, *, allow_dirs: bool = True) -> str:
    """严格拦截 ZIP 条目绝对路径、路径穿越、反斜杠、驱动器前缀与 NUL 字节。"""
    if not name or "\x00" in name or "\\" in name:
        raise ValueError(f"非法归档条目路径：{name!r}")
    if name.startswith("/"):
        raise ValueError(f"归档条目禁止绝对路径：{name!r}")
    is_dir = name.endswith("/")
    if is_dir and not allow_dirs:
        raise ValueError(f"归档条目不应为目录：{name!r}")
    trimmed = name[:-1] if is_dir else name
    parts = trimmed.split("/")
    if not parts or any(p in ("", ".", "..") or ":" in p for p in parts):
        raise ValueError(f"归档条目包含非法路径段：{name!r}")
    return name


def _is_zip_symlink(info: zipfile.ZipInfo) -> bool:
    return ((info.external_attr >> 16) & 0o170000) == 0o120000


def _validate_zip_symlink_target(member_name: str, raw_target: bytes) -> None:
    try:
        target = raw_target.decode("utf-8")
    except UnicodeDecodeError as exc:
        raise ValueError(f"归档符号链接目标编码非法：{member_name!r}") from exc
    if not target or "\x00" in target or "\\" in target or target.startswith("/") or ":" in target:
        raise ValueError(f"归档符号链接目标越界或非法：{member_name!r} -> {target!r}")
    parent = posixpath.dirname(member_name.rstrip("/"))
    joined = posixpath.normpath(posixpath.join(parent, target))
    if joined == ".." or joined.startswith("../") or joined.startswith("/"):
        raise ValueError(f"归档符号链接越出归档根目录：{member_name!r} -> {target!r}")


def _safe_extract_zip(zip_path: Path, dst_dir: Path) -> None:
    """Fail-Closed 解压 ZIP：拒绝 Zip Slip、越界解析与 Unix 符号链接条目。"""
    dst_root = dst_dir.resolve()
    seen_lower: set[str] = set()
    with zipfile.ZipFile(zip_path, "r") as zf:
        for info in zf.infolist():
            _validate_zip_member_path(info.filename, allow_dirs=True)
            if _is_zip_symlink(info):
                raise ValueError(f"禁止从候选包解压符号链接条目：{info.filename!r}")
            low = info.filename.rstrip("/").lower()
            if not info.is_dir():
                if low in seen_lower:
                    raise ValueError(f"候选包存在跨平台大小写冲突条目：{info.filename!r}")
                seen_lower.add(low)
            target = (dst_root / info.filename).resolve()
            if target != dst_root and dst_root not in target.parents:
                raise ValueError(f"归档解压目标越界：{info.filename!r}")
            if info.is_dir():
                target.mkdir(parents=True, exist_ok=True)
            else:
                target.parent.mkdir(parents=True, exist_ok=True)
                with zf.open(info, "r") as src_f, target.open("wb") as dst_f:
                    shutil.copyfileobj(src_f, dst_f)


def _reject_symlinks_under(src_dir: Path) -> None:
    """禁止沙盒源码目录自身或任意子项包含符号链接（防止静默解引用并打包仓外文件）。"""
    if src_dir.is_symlink():
        raise ValueError(f"沙盒源码根目录不得为符号链接：{src_dir}")
    for dirpath, dirnames, filenames in os.walk(src_dir, followlinks=False):
        base = Path(dirpath)
        for name in (*dirnames, *filenames):
            cand = base / name
            if cand.is_symlink():
                raise ValueError(f"沙盒源码目录禁止包含符号链接：{cand.relative_to(src_dir).as_posix()}")


def build_desktop_bundle_zip(
    out_zip: Path,
    payload_files: list[tuple[str, Path, bool]],
    plain_legal_items: list[tuple[str, bytes]],
) -> Path:
    """组装 Linux / Windows 确定性发行 ZIP（同目录暂存原子替换，失败零残留且不覆写既有归档）。"""
    out_zip.parent.mkdir(parents=True, exist_ok=True)
    tmp_zip = out_zip.with_name(f".{out_zip.name}.tmp.{os.getpid()}")
    seen_lower: set[str] = set()
    try:
        with zipfile.ZipFile(tmp_zip, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
            for arcname, src_path, is_exec in payload_files:
                _validate_zip_member_path(arcname, allow_dirs=False)
                low = arcname.lower()
                if low in seen_lower:
                    raise ValueError(f"桌面归档条目冲突（忽略大小写）：{arcname}")
                seen_lower.add(low)
                _write_deterministic_zip_bytes(zf, arcname, src_path.read_bytes(), executable=is_exec)
            for arcname, data in plain_legal_items:
                _validate_zip_member_path(arcname, allow_dirs=False)
                low = arcname.lower()
                if low in seen_lower:
                    raise ValueError(f"桌面归档条目冲突（忽略大小写）：{arcname}")
                seen_lower.add(low)
                _write_deterministic_zip_bytes(zf, arcname, data, executable=False)
        os.chmod(tmp_zip, 0o644)
        os.replace(tmp_zip, out_zip)
    except BaseException:
        if tmp_zip.exists():
            tmp_zip.unlink(missing_ok=True)
        raise
    write_sha256_file(out_zip)
    return out_zip


def build_macos_bundle_zip(
    out_zip: Path,
    raw_godot_macos_zip: Path,
    plain_legal_items: list[tuple[str, bytes]],
) -> Path:
    """原样保留 Godot 导出的 macOS .app 条目与权限/内部符号链接，经路径/大小写校验后原子旁置明文许可。"""
    out_zip.parent.mkdir(parents=True, exist_ok=True)
    tmp_zip = out_zip.with_name(f".{out_zip.name}.tmp.{os.getpid()}")
    seen_lower: set[str] = set()
    try:
        with zipfile.ZipFile(raw_godot_macos_zip, "r") as zin, zipfile.ZipFile(
            tmp_zip, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6
        ) as zout:
            for info in zin.infolist():
                _validate_zip_member_path(info.filename, allow_dirs=True)
                raw = zin.read(info.filename)
                if _is_zip_symlink(info):
                    _validate_zip_symlink_target(info.filename, raw)
                norm_key = info.filename.rstrip("/").lower()
                if not info.is_dir():
                    if norm_key in seen_lower:
                        raise ValueError(f"macOS 输入归档条目冲突（忽略大小写）：{info.filename}")
                    seen_lower.add(norm_key)
                cloned = zipfile.ZipInfo(filename=info.filename, date_time=DETERMINISTIC_ZIP_DATE)
                cloned.compress_type = info.compress_type
                cloned.create_system = info.create_system
                cloned.external_attr = info.external_attr
                zout.writestr(cloned, raw)
            for arcname, data in plain_legal_items:
                _validate_zip_member_path(arcname, allow_dirs=False)
                norm_key = arcname.lower()
                if norm_key in seen_lower:
                    raise ValueError(f"macOS 归档条目冲突（忽略大小写）：{arcname}")
                seen_lower.add(norm_key)
                _write_deterministic_zip_bytes(zout, arcname, data, executable=False)
        os.chmod(tmp_zip, 0o644)
        os.replace(tmp_zip, out_zip)
    except BaseException:
        if tmp_zip.exists():
            tmp_zip.unlink(missing_ok=True)
        raise
    write_sha256_file(out_zip)
    return out_zip


def build_licenses_companion_zip(out_zip: Path, plain_legal_items: list[tuple[str, bytes]]) -> Path:
    """复用同一明文许可材料生成配套 LICENSES.zip（同目录暂存原子替换，失败零残留）。"""
    out_zip.parent.mkdir(parents=True, exist_ok=True)
    tmp_zip = out_zip.with_name(f".{out_zip.name}.tmp.{os.getpid()}")
    seen_lower: set[str] = set()
    try:
        with zipfile.ZipFile(tmp_zip, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
            for arcname, data in plain_legal_items:
                _validate_zip_member_path(arcname, allow_dirs=False)
                low = arcname.lower()
                if low in seen_lower:
                    raise ValueError(f"许可归档条目冲突（忽略大小写）：{arcname}")
                seen_lower.add(low)
                _write_deterministic_zip_bytes(zf, arcname, data, executable=False)
        os.chmod(tmp_zip, 0o644)
        os.replace(tmp_zip, out_zip)
    except BaseException:
        if tmp_zip.exists():
            tmp_zip.unlink(missing_ok=True)
        raise
    write_sha256_file(out_zip)
    return out_zip


def _resolve_godot_bin(explicit: str | None) -> str:
    if explicit is not None:
        cleaned = explicit.strip()
        if cleaned and Path(cleaned).is_file():
            return str(Path(cleaned))
        found = shutil.which(cleaned) if cleaned else None
        if found and Path(found).is_file():
            return str(found)
        raise RuntimeError(f"显式指定的 Godot 可执行文件不存在或不可执行：{explicit}")
    for cand in (os.environ.get("GODOT_BIN"), os.environ.get("GODOT4_BIN"), shutil.which("godot"), shutil.which("godot4")):
        if cand and Path(cand).is_file():
            return str(cand)
        if cand and shutil.which(cand):
            return str(shutil.which(cand))
    raise RuntimeError("未找到 Godot 4.8 可执行文件，请通过 --godot-bin 或 GODOT_BIN 指定。")


def _resolve_android_sdk(explicit: str | None) -> Path:
    if explicit is not None:
        cleaned = explicit.strip()
        if cleaned and Path(cleaned).is_dir():
            return Path(cleaned)
        raise RuntimeError(f"显式指定的 Android SDK 目录不存在：{explicit}")
    candidates = [
        os.environ.get("ANDROID_HOME"),
        os.environ.get("ANDROID_SDK_ROOT"),
        str(Path.home() / "Android" / "Sdk"),
    ]
    for c in candidates:
        if c and Path(c).is_dir():
            return Path(c)
    raise RuntimeError("未找到 Android SDK 目录，请通过 --android-sdk 或 ANDROID_HOME 指定。")


def _resolve_java_home() -> str:
    env_jh = os.environ.get("JAVA_HOME")
    if env_jh and Path(env_jh).is_dir():
        return str(Path(env_jh).resolve())
    java_bin = shutil.which("java")
    if java_bin:
        cand = Path(java_bin).resolve().parent.parent
        if cand.is_dir():
            return str(cand)
    return ""


def render_isolated_android_editor_settings(
    sdk_path: Path,
    java_home: str,
    *,
    debug_keystore: Path | None = None,
) -> str:
    lines = [
        '[gd_resource type="EditorSettings" format=3]',
        "",
        "[resource]",
        f"export/android/android_sdk_path = {json.dumps(sdk_path.as_posix())}",
    ]
    if java_home:
        lines.append(f"export/android/java_sdk_path = {json.dumps(Path(java_home).as_posix())}")
    if debug_keystore is not None:
        lines.append(f"export/android/debug_keystore = {json.dumps(debug_keystore.as_posix())}")
        lines.append('export/android/debug_keystore_user = "androiddebugkey"')
        lines.append('export/android/debug_keystore_pass = "android"')
    lines.append("")
    return "\n".join(lines)


def _build_tools_version_key(name: str) -> tuple[tuple[int, ...], int, str]:
    """按数值版本元组排序 Android build-tools（正式版优先于同号预发布，36.10.0 > 36.9.0）。"""
    m = re.match(r"^(\d+(?:\.\d+)*)(?:-(.+))?$", name)
    if not m:
        return ((0,), 0, name)
    nums = tuple(int(part) for part in m.group(1).split("."))
    prerelease = m.group(2)
    is_stable = 1 if prerelease is None else 0
    return (nums, is_stable, prerelease or "")


def _find_latest_build_tool(sdk: Path, tool_name: str) -> Path:
    bt_root = sdk / "build-tools"
    if not bt_root.is_dir():
        raise RuntimeError(f"Android SDK 缺少 build-tools 目录：{bt_root}")
    versions = sorted([p for p in bt_root.iterdir() if p.is_dir()], key=lambda p: _build_tools_version_key(p.name), reverse=True)
    for ver in versions:
        cand = ver / tool_name
        if cand.is_file():
            return cand
    raise RuntimeError(f"在 {bt_root} 中未找到 {tool_name}")


def _extract_godot_runtime_notices(godot_bin: str) -> tuple[str, str]:
    """调用实际导出所用 Godot 二进制提取版本字符串与完整运行时/第三方许可正文。"""
    with tempfile.TemporaryDirectory(prefix="sw_godot_notices_") as td:
        script_path = Path(td) / "dump_notices.gd"
        out_txt = Path(td) / "notices.txt"
        out_ver = Path(td) / "version.txt"
        script_path.write_text(
            "extends SceneTree\n"
            "func _init():\n"
            f"    var out_txt := {json.dumps(out_txt.as_posix())}\n"
            f"    var out_ver := {json.dumps(out_ver.as_posix())}\n"
            '    var ver := String(Engine.get_version_info().get("string", "Godot 4.8"))\n'
            "    var fv := FileAccess.open(out_ver, FileAccess.WRITE)\n"
            "    fv.store_string(ver)\n"
            "    fv.close()\n"
            "    var parts := PackedStringArray()\n"
            '    parts.append("Godot Engine Runtime & Third-Party License Notices")\n'
            '    parts.append("Generated directly from Godot binary: " + ver)\n'
            '    parts.append("Note: Component counts reflect the actual runtime binary used for export.")\n'
            '    parts.append("======================================================================")\n'
            '    parts.append("1. GODOT ENGINE LICENSE (MIT)")\n'
            '    parts.append("======================================================================")\n'
            "    parts.append(Engine.get_license_text().strip_edges())\n"
            "    var cinfo := Engine.get_copyright_info()\n"
            '    parts.append("======================================================================")\n'
            '    parts.append("2. THIRD-PARTY COMPONENT COPYRIGHTS (%d entries)" % cinfo.size())\n'
            '    parts.append("======================================================================")\n'
            "    for item in cinfo:\n"
            '        var block := PackedStringArray(["* " + String(item.get("name", ""))])\n'
            '        for part in item.get("parts", []):\n'
            '            var files: Array = part.get("files", [])\n'
            "            if not files.is_empty():\n"
            '                block.append("  Files: " + ", ".join(PackedStringArray(files)))\n'
            '            var lic := String(part.get("license", ""))\n'
            "            if not lic.is_empty():\n"
            '                block.append("  License: " + lic)\n'
            '            for cr in part.get("copyright", []):\n'
            '                block.append("  Copyright: " + String(cr))\n'
            '        parts.append("\\n".join(block))\n'
            "    var linfo := Engine.get_license_info()\n"
            "    var keys: Array[String] = []\n"
            "    for k in linfo.keys():\n"
            "        keys.append(String(k))\n"
            "    keys.sort()\n"
            '    parts.append("======================================================================")\n'
            '    parts.append("3. FULL TEXT OF THIRD-PARTY LICENSES (%d licenses)" % keys.size())\n'
            '    parts.append("======================================================================")\n'
            "    for k in keys:\n"
            '        parts.append("-------- " + k + " --------\\n" + String(linfo[k]).strip_edges())\n'
            "    var f := FileAccess.open(out_txt, FileAccess.WRITE)\n"
            '    f.store_string("\\n\\n".join(parts) + "\\n")\n'
            "    f.close()\n"
            "    quit(0)\n",
            encoding="utf-8",
        )
        subprocess.run(
            [godot_bin, "--headless", "--script", str(script_path)],
            check=True,
            stdout=subprocess.DEVNULL,
            timeout=120,
        )
        return out_ver.read_text(encoding="utf-8").strip(), out_txt.read_text(encoding="utf-8")


def _stage_clean_project(
    proj_dir: Path,
    addon_zip: Path,
    sandbox_src: Path,
    *,
    is_android: bool,
    orientation: int,
    app_id: str,
    display_name: str,
    android_signed: bool,
    android_arm64_only: bool,
) -> dict[str, str]:
    if proj_dir.exists():
        shutil.rmtree(proj_dir)
    proj_dir.mkdir(parents=True, exist_ok=True)
    _safe_extract_zip(addon_zip, proj_dir)
    _reject_symlinks_under(sandbox_src)
    shutil.copytree(sandbox_src, proj_dir / "samples" / "sandbox", symlinks=False)
    (proj_dir / "project.godot").write_text(
        render_project_godot(is_android=is_android, orientation=orientation, display_name=display_name),
        encoding="utf-8",
        newline="\n",
    )
    (proj_dir / "export_presets.cfg").write_text(
        render_export_presets(
            app_id=app_id,
            display_name=display_name,
            version=APP_VERSION,
            version_code=ANDROID_VERSION_CODE,
            android_signed=android_signed,
            android_arm64_only=android_arm64_only,
        ),
        encoding="utf-8",
        newline="\n",
    )
    hashes: dict[str, str] = {}
    for p in sorted(proj_dir.rglob("*")):
        if p.is_file():
            rel = p.relative_to(proj_dir).as_posix()
            if rel.startswith(".godot/"):
                continue
            hashes[rel] = sha256_file(p)
    return hashes


def _write_inputs_sha256(out_path: Path, hashes: dict[str, str]) -> str:
    lines = [f"{hashes[k]}  {k}" for k in sorted(hashes)]
    content = "\n".join(lines) + "\n"
    _atomic_write_text(out_path, content)
    return sha256_bytes(content.encode("utf-8"))


def _verify_exported_pck_offline_licenses(godot_bin: str, pck_path: Path) -> dict:
    """环境 3 验证：直接加载实际导出的 .pck 核验 SandboxLicenseTexts.inspect_offline_completeness() 零缺件。"""
    with tempfile.TemporaryDirectory(prefix="sw_pck_lic_probe_") as td:
        probe = Path(td) / "probe_pck.gd"
        probe.write_text(
            "extends SceneTree\n"
            "func _init():\n"
            '    var lic_script = load("res://samples/sandbox/ui/sandbox_license_texts.gd")\n'
            "    if lic_script == null:\n"
            '        push_error("Failed to load sandbox_license_texts.gd from exported PCK")\n'
            "        quit(2)\n"
            "        return\n"
            "    var rep: Dictionary = lic_script.inspect_offline_completeness()\n"
            '    print("EXPORTED_PCK_LICENSE_REPORT=" + JSON.stringify(rep))\n'
            '    quit(0 if bool(rep.get("ok", false)) else 3)\n',
            encoding="utf-8",
        )
        r = subprocess.run(
            [godot_bin, "--headless", "--main-pack", str(pck_path), "--script", str(probe)],
            text=True,
            capture_output=True,
            check=True,
            timeout=120,
        )
        for line in r.stdout.splitlines():
            if line.startswith("EXPORTED_PCK_LICENSE_REPORT="):
                return json.loads(line.split("=", 1)[1])
        raise RuntimeError(f"未能从导出 PCK 探针读取报告：\n{r.stdout}\n{r.stderr}")


def _extract_screen_orientation(xml_tree: str) -> int | None:
    m = re.search(r"screenOrientation\(0x0101001e\)=(?:\(type 0x10\))?(0x[0-9a-fA-F]+|\d+)", xml_tree)
    if not m:
        return None
    raw = m.group(1)
    return int(raw, 16) if raw.lower().startswith("0x") else int(raw, 10)


def _verify_apk_structure(
    apk_path: Path,
    aapt2: Path,
    *,
    expected_app_id: str,
    expected_debuggable: bool,
    expected_orientation: int,
    arm64_only: bool,
    expected_version_name: str = APP_VERSION,
    expected_version_code: int = ANDROID_VERSION_CODE,
) -> dict:
    with zipfile.ZipFile(apk_path, "r") as zf:
        names = zf.namelist()
        class_cache_entry = "assets/.godot/global_script_class_cache.cfg"
        if class_cache_entry in names:
            cache_text = zf.read(class_cache_entry).decode("utf-8", errors="replace")
            if "addons/starweave/editor/" in cache_text or "addons/starweave/plugin.gd" in cache_text:
                raise RuntimeError(f"APK {apk_path.name} 的 global_script_class_cache.cfg 残留编辑器脚本类")
    assets = [n[len("assets/") :] for n in names if n.startswith("assets/") and not n.endswith("/")]
    iso_errors = inspect_archive_isolation(assets, is_android=True)
    if iso_errors:
        raise RuntimeError(f"APK {apk_path.name} 隔离或包内许可核查失败：{iso_errors}")

    abis = sorted({n.split("/")[1] for n in names if n.startswith("lib/") and len(n.split("/")) >= 3})
    if "arm64-v8a" not in abis:
        raise RuntimeError(f"APK {apk_path.name} 缺少 arm64-v8a 原生库，实际 ABI={abis}")
    if arm64_only and abis != ["arm64-v8a"]:
        raise RuntimeError(f"正式发行 APK 必须仅包含 arm64-v8a，实际 ABI={abis}")

    badging = subprocess.run(
        [str(aapt2), "dump", "badging", str(apk_path)],
        text=True,
        capture_output=True,
        check=True,
        timeout=60,
    ).stdout
    is_debuggable = any(line.strip() == "application-debuggable" for line in badging.splitlines())
    if is_debuggable != expected_debuggable:
        raise RuntimeError(f"APK {apk_path.name} debuggable={is_debuggable}，预期 {expected_debuggable}")

    pkg_match = re.search(
        r"^package:\s+name='([^']+)'\s+versionCode='(\d+)'\s+versionName='([^']+)'",
        badging,
        re.MULTILINE,
    )
    if not pkg_match:
        raise RuntimeError(f"APK {apk_path.name} 无法解析 package badging 行")
    got_id, got_code, got_ver = pkg_match.group(1), int(pkg_match.group(2)), pkg_match.group(3)
    if got_id != expected_app_id:
        raise RuntimeError(f"APK {apk_path.name} 包名 {got_id!r} 不匹配预期 {expected_app_id!r}")
    if got_code != int(expected_version_code) or got_ver != expected_version_name:
        raise RuntimeError(
            f"APK {apk_path.name} 版本 ({got_ver!r}, code={got_code}) 不匹配预期 ({expected_version_name!r}, code={expected_version_code})"
        )

    xml_tree = subprocess.run(
        [str(aapt2), "dump", "xmltree", "--file", "AndroidManifest.xml", str(apk_path)],
        text=True,
        capture_output=True,
        check=True,
        timeout=60,
    ).stdout
    actual_orient = _extract_screen_orientation(xml_tree)
    allowed_orients = (13,) if expected_orientation == 6 else (6, 11)
    if actual_orient not in allowed_orients:
        raise RuntimeError(
            f"APK {apk_path.name} screenOrientation={actual_orient} 与预期 orientation={expected_orientation}（允许 {allowed_orients}）不一致"
        )

    return {
        "file": apk_path.name,
        "bytes": apk_path.stat().st_size,
        "sha256": sha256_file(apk_path),
        "app_id": expected_app_id,
        "abis": abis,
        "debuggable": is_debuggable,
        "screen_orientation": actual_orient,
        "assets_count": len(assets),
        "editor_leaks": 0,
    }


def _git_head_short(root: Path) -> str:
    try:
        r = subprocess.run(["git", "rev-parse", "HEAD"], cwd=root, text=True, capture_output=True, check=True, timeout=15)
        return r.stdout.strip()
    except Exception:
        return "unknown"


def _git_workspace_dirty(root: Path) -> bool:
    try:
        r = subprocess.run(["git", "status", "--porcelain"], cwd=root, text=True, capture_output=True, check=True, timeout=15)
        return bool(r.stdout.strip())
    except Exception:
        return True


def _commit_verified_apk(
    staged_apk: Path,
    final_apk: Path,
    aapt2: Path,
    *,
    expected_app_id: str,
    expected_debuggable: bool,
    expected_orientation: int,
    arm64_only: bool,
    zipalign: Path | None = None,
) -> dict:
    """先在暂存路径完成对齐与结构核验，全部通过后才原子落位至目标目录并写 .sha256。"""
    if zipalign is not None:
        subprocess.run([str(zipalign), "-c", "-p", "4", str(staged_apk)], check=True, timeout=60)
    apk_info = _verify_apk_structure(
        staged_apk,
        aapt2,
        expected_app_id=expected_app_id,
        expected_debuggable=expected_debuggable,
        expected_orientation=expected_orientation,
        arm64_only=arm64_only,
    )
    _atomic_replace_file(staged_apk, final_apk)
    stale_idsig = final_apk.with_name(final_apk.name + ".idsig")
    if stale_idsig.exists() or stale_idsig.is_symlink():
        stale_idsig.unlink(missing_ok=True)
    write_sha256_file(final_apk)
    apk_info["file"] = final_apk.name
    apk_info["bytes"] = final_apk.stat().st_size
    apk_info["sha256"] = sha256_file(final_apk)
    return apk_info


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="导出 Starweave 中性沙盒四端候选产物与明文随附许可材料（无密钥）。")
    parser.add_argument("--addon-zip", default=str(ROOT / "dist" / f"starweave-addon-{APP_VERSION}.zip"), help="已核验的候选插件包路径")
    parser.add_argument("--out-dir", default=str(ROOT / "dist" / "p3c"), help="输出目录（默认 dist/p3c）")
    parser.add_argument("--godot-bin", default=None, help="Godot 4.8 可执行文件路径")
    parser.add_argument("--android-sdk", default=None, help="Android SDK 目录（不传时读取 ANDROID_HOME / ANDROID_SDK_ROOT）")
    parser.add_argument("--debug-keystore", default=None, help="仅配合 --include-orient6 使用的本地调试密钥路径（绝不用于正式 Release）")
    parser.add_argument("--include-orient6", action="store_true", help="同时导出绝不外发的同源临时 orientation=6 本地调试旋转验证 APK")
    parser.add_argument("--skip-android", action="store_true", help="仅导出桌面三端（Linux/Windows/macOS）")
    args = parser.parse_args(argv)

    addon_zip = Path(args.addon_zip).resolve()
    addon_sha_file = addon_zip.with_name(addon_zip.name + ".sha256")
    out_dir = Path(args.out_dir).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)

    # 1. 核对候选插件包与当前源码逐字节一致
    subprocess.run(
        [sys.executable, str(ROOT / "tools" / "build_release_package.py"), "--verify-source", str(addon_zip), "--sha256", str(addon_sha_file)],
        check=True,
        timeout=120,
    )
    addon_sha256 = sha256_file(addon_zip)
    git_head = _git_head_short(ROOT)
    git_dirty = _git_workspace_dirty(ROOT)
    godot_bin = _resolve_godot_bin(args.godot_bin)
    godot_ver, godot_notices_text = _extract_godot_runtime_notices(godot_bin)
    print(f"[sandbox-export] Godot={godot_ver}, addon_sha256={addon_sha256}, git_dirty={git_dirty}", flush=True)

    manifest: dict = {
        "version": APP_VERSION,
        "app_display_name": APP_DISPLAY_NAME,
        "app_id": APP_ID,
        "version_code": ANDROID_VERSION_CODE,
        "godot_version": godot_ver,
        "git_head": git_head,
        "git_dirty": git_dirty,
        "addon_zip": addon_zip.name,
        "addon_sha256": addon_sha256,
        "artifacts": {},
    }

    with tempfile.TemporaryDirectory(prefix="sw_sandbox_export_") as td:
        work = Path(td)
        desk_proj = work / "desktop_proj"
        desk_hashes = _stage_clean_project(
            desk_proj,
            addon_zip,
            ROOT / "samples" / "sandbox",
            is_android=False,
            orientation=4,
            app_id=APP_ID,
            display_name=APP_DISPLAY_NAME,
            android_signed=False,
            android_arm64_only=True,
        )
        manifest["desktop_inputs_count"] = len(desk_hashes)
        manifest["desktop_inputs_sha256"] = _write_inputs_sha256(out_dir / "desktop-inputs.sha256", desk_hashes)
        subprocess.run([godot_bin, "--headless", "--import", "--path", str(desk_proj)], check=True, stdout=subprocess.DEVNULL, timeout=180)

        raw_linux = work / "raw_linux"
        raw_win = work / "raw_win"
        raw_mac = work / "raw_mac"
        for d in (raw_linux, raw_win, raw_mac):
            d.mkdir()

        subprocess.run([godot_bin, "--headless", "--path", str(desk_proj), "--export-release", "Linux", str(raw_linux / "sandbox.x86_64")], check=True, timeout=300)
        subprocess.run([godot_bin, "--headless", "--path", str(desk_proj), "--export-release", "Windows", str(raw_win / "sandbox.exe")], check=True, timeout=300)
        subprocess.run([godot_bin, "--headless", "--path", str(desk_proj), "--export-release", "macOS", str(raw_mac / "raw-macos.zip")], check=True, timeout=300)

        # 核验三端桌面 PCK 逐字节一致、零编辑器残留、8 份包内许可完整及离线许可 API 完整
        linux_pck = raw_linux / "sandbox.pck"
        win_pck = raw_win / "sandbox.pck"
        with zipfile.ZipFile(raw_mac / "raw-macos.zip", "r") as zmac:
            mac_pck_names = [n for n in zmac.namelist() if n.endswith(".pck")]
            if len(mac_pck_names) != 1:
                raise RuntimeError(f"macOS 导出包应恰好含 1 份 .pck，实际：{mac_pck_names}")
            mac_pck_bytes = zmac.read(mac_pck_names[0])

        pck_sha_linux = sha256_file(linux_pck)
        pck_sha_win = sha256_file(win_pck)
        pck_sha_mac = sha256_bytes(mac_pck_bytes)
        if not (pck_sha_linux == pck_sha_win == pck_sha_mac):
            raise RuntimeError(f"三端桌面 PCK 摘要不一致：linux={pck_sha_linux}, win={pck_sha_win}, mac={pck_sha_mac}")

        pck_entries = collect_pck_entries(linux_pck)
        pck_iso_err = inspect_archive_isolation(pck_entries)
        if pck_iso_err:
            raise RuntimeError(f"桌面 PCK 隔离或包内许可核查失败：{pck_iso_err}")

        exported_lic_report = _verify_exported_pck_offline_licenses(godot_bin, linux_pck)
        manifest["desktop_pck_sha256"] = pck_sha_linux
        manifest["desktop_pck_entries"] = len(pck_entries)
        manifest["exported_pck_offline_licenses"] = exported_lic_report
        print(f"[sandbox-export] 三端桌面 PCK 逐字节一致 ({len(pck_entries)} 项, sha256={pck_sha_linux[:12]}...), 离线许可探针 PASS", flush=True)

        # 组装三端桌面发行 ZIP（顶层附明文许可目录与对应源码说明）
        linux_legal = collect_plain_legal_bundle(
            ROOT,
            godot_notices_text,
            render_sandbox_readme(platform="linux", version=APP_VERSION, app_id=APP_ID, godot_version=godot_ver, git_head=git_head, addon_sha256=addon_sha256, git_dirty=git_dirty),
        )
        linux_zip = build_desktop_bundle_zip(
            out_dir / f"starweave-sandbox-{APP_VERSION}-linux-x86_64.zip",
            [("sandbox.x86_64", raw_linux / "sandbox.x86_64", True), ("sandbox.pck", linux_pck, False)],
            linux_legal,
        )
        win_legal = collect_plain_legal_bundle(
            ROOT,
            godot_notices_text,
            render_sandbox_readme(platform="windows", version=APP_VERSION, app_id=APP_ID, godot_version=godot_ver, git_head=git_head, addon_sha256=addon_sha256, git_dirty=git_dirty),
        )
        win_zip = build_desktop_bundle_zip(
            out_dir / f"starweave-sandbox-{APP_VERSION}-windows-x86_64.zip",
            [("sandbox.exe", raw_win / "sandbox.exe", False), ("sandbox.pck", win_pck, False)],
            win_legal,
        )
        mac_legal = collect_plain_legal_bundle(
            ROOT,
            godot_notices_text,
            render_sandbox_readme(platform="macos", version=APP_VERSION, app_id=APP_ID, godot_version=godot_ver, git_head=git_head, addon_sha256=addon_sha256, git_dirty=git_dirty),
        )
        mac_zip = build_macos_bundle_zip(
            out_dir / f"starweave-sandbox-{APP_VERSION}-macos-universal-adhoc.zip",
            raw_mac / "raw-macos.zip",
            mac_legal,
        )
        for key, zp, build_type in (
            ("linux", linux_zip, "release"),
            ("windows", win_zip, "release"),
            ("macos", mac_zip, "release_adhoc"),
        ):
            manifest["artifacts"][key] = {
                "file": zp.name,
                "bytes": zp.stat().st_size,
                "sha256": sha256_file(zp),
                "build_type": build_type,
            }

        # 导出 Android Release 未签名 APK + 配套 LICENSES.zip（以及可选临时 orientation=6 本地调试旋转包）
        if not args.skip_android:
            sdk = _resolve_android_sdk(args.android_sdk)
            zipalign = _find_latest_build_tool(sdk, "zipalign")
            aapt2 = _find_latest_build_tool(sdk, "aapt2")
            java_home = _resolve_java_home()

            iso_cfg_rel = work / "iso_cfg_release"
            (iso_cfg_rel / "godot").mkdir(parents=True, exist_ok=True)
            (iso_cfg_rel / "godot" / "editor_settings-4.8.tres").write_text(
                render_isolated_android_editor_settings(sdk, java_home, debug_keystore=None),
                encoding="utf-8",
                newline="\n",
            )
            env_android = os.environ.copy()
            env_android["ANDROID_HOME"] = str(sdk)
            env_android["ANDROID_SDK_ROOT"] = str(sdk)
            env_android["XDG_CONFIG_HOME"] = str(iso_cfg_rel)

            and_proj = work / "android_rel_proj"
            and_hashes = _stage_clean_project(
                and_proj,
                addon_zip,
                ROOT / "samples" / "sandbox",
                is_android=True,
                orientation=4,
                app_id=APP_ID,
                display_name=APP_DISPLAY_NAME,
                android_signed=False,
                android_arm64_only=True,
            )
            manifest["android_inputs_count"] = len(and_hashes)
            manifest["android_inputs_sha256"] = _write_inputs_sha256(out_dir / "android-release-inputs.sha256", and_hashes)
            subprocess.run([godot_bin, "--headless", "--import", "--path", str(and_proj)], env=env_android, check=True, stdout=subprocess.DEVNULL, timeout=180)

            unsigned_dir = out_dir / "android-release-unsigned"
            raw_apk = work / "raw-unsigned.apk"
            staged_aligned_apk = work / f"starweave-sandbox-{APP_VERSION}-android-arm64-unsigned.apk"
            aligned_apk = unsigned_dir / f"starweave-sandbox-{APP_VERSION}-android-arm64-unsigned.apk"
            subprocess.run(
                [godot_bin, "--headless", "--path", str(and_proj), "--export-release", "Android", str(raw_apk)],
                env=env_android,
                check=True,
                timeout=300,
            )
            subprocess.run([str(zipalign), "-f", "-p", "4", str(raw_apk), str(staged_aligned_apk)], check=True, timeout=60)
            apk_info = _commit_verified_apk(
                staged_aligned_apk,
                aligned_apk,
                aapt2,
                expected_app_id=APP_ID,
                expected_debuggable=False,
                expected_orientation=4,
                arm64_only=True,
                zipalign=zipalign,
            )
            apk_info["build_type"] = "release_unsigned_zipaligned"
            apk_info["relative_path"] = aligned_apk.relative_to(out_dir).as_posix()
            manifest["artifacts"]["android_release_unsigned"] = apk_info

            # 复用同一份明文许可材料并附 Android 官方模板额外组件声明生成 Android 旁置查阅包
            and_legal = collect_plain_legal_bundle(
                ROOT,
                godot_notices_text,
                render_sandbox_readme(platform="android", version=APP_VERSION, app_id=APP_ID, godot_version=godot_ver, git_head=git_head, addon_sha256=addon_sha256, git_dirty=git_dirty),
                include_android_template_notices=True,
            )
            lic_zip = build_licenses_companion_zip(out_dir / f"starweave-sandbox-{APP_VERSION}-LICENSES.zip", and_legal)
            manifest["artifacts"]["android_licenses_companion"] = {
                "file": lic_zip.name,
                "bytes": lic_zip.stat().st_size,
                "sha256": sha256_file(lic_zip),
                "build_type": "plain_legal_notices",
            }
            print(f"[sandbox-export] 未签名 Android Release APK 已对齐并核验通过：{aligned_apk.name}", flush=True)

            if args.include_orient6:
                dbg_ks = Path(args.debug_keystore).resolve() if args.debug_keystore else None
                if dbg_ks is not None and not dbg_ks.is_file():
                    raise RuntimeError(f"指定的本地调试密钥不存在：{dbg_ks}")
                iso_cfg_dbg = work / "iso_cfg_orient6"
                (iso_cfg_dbg / "godot").mkdir(parents=True, exist_ok=True)
                (iso_cfg_dbg / "godot" / "editor_settings-4.8.tres").write_text(
                    render_isolated_android_editor_settings(sdk, java_home, debug_keystore=dbg_ks),
                    encoding="utf-8",
                    newline="\n",
                )
                env_orient6 = env_android.copy()
                env_orient6["XDG_CONFIG_HOME"] = str(iso_cfg_dbg)

                o6_proj = work / "android_orient6_proj"
                o6_hashes = _stage_clean_project(
                    o6_proj,
                    addon_zip,
                    ROOT / "samples" / "sandbox",
                    is_android=True,
                    orientation=6,
                    app_id=ORIENT6_APP_ID,
                    display_name=f"{APP_DISPLAY_NAME} (Orient6 Test)",
                    android_signed=True,
                    android_arm64_only=True,
                )
                manifest["orient6_inputs_count"] = len(o6_hashes)
                manifest["orient6_inputs_sha256"] = _write_inputs_sha256(out_dir / "android-orient6-inputs.sha256", o6_hashes)
                subprocess.run([godot_bin, "--headless", "--import", "--path", str(o6_proj)], env=env_orient6, check=True, stdout=subprocess.DEVNULL, timeout=180)

                o6_dir = out_dir / "android-orient6-local"
                staged_o6_apk = work / f"starweave-sandbox-{APP_VERSION}-android-orient6-debug.apk"
                o6_apk = o6_dir / f"starweave-sandbox-{APP_VERSION}-android-orient6-debug.apk"
                subprocess.run(
                    [godot_bin, "--headless", "--path", str(o6_proj), "--export-debug", "Android", str(staged_o6_apk)],
                    env=env_orient6,
                    check=True,
                    timeout=300,
                )
                o6_info = _commit_verified_apk(
                    staged_o6_apk,
                    o6_apk,
                    aapt2,
                    expected_app_id=ORIENT6_APP_ID,
                    expected_debuggable=True,
                    expected_orientation=6,
                    arm64_only=True,
                )
                o6_info["build_type"] = "local_debug_orient6_not_for_release"
                o6_info["relative_path"] = o6_apk.relative_to(out_dir).as_posix()
                manifest["artifacts"]["android_orient6_local"] = o6_info
                print(f"[sandbox-export] 同源临时 orientation=6 本地旋转验证 APK 已核验通过：{o6_apk.name}", flush=True)

    # 汇总所有产物摘要文件与清单（不含任何本机绝对路径，原子写入）
    sha_lines: list[str] = []
    for meta in manifest["artifacts"].values():
        rel_name = meta.get("relative_path", meta["file"])
        sha_lines.append(f"{meta['sha256']}  {rel_name}")
    _atomic_write_text(out_dir / "artifacts.sha256", "\n".join(sha_lines) + "\n")
    _atomic_write_text(out_dir / "export-manifest.json", json.dumps(manifest, ensure_ascii=False, indent=2) + "\n")
    print(f"[sandbox-export][PASS] 全部候选产物与随附许可已写入：{out_dir}", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
