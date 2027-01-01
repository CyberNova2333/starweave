# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""规则组 D（ARCH-001 ~ ARCH-004）：分层依赖、场景类型、跨语言 ABI 与资源路径检查。"""

from __future__ import annotations

import bisect
import posixpath
import re
from pathlib import Path

from .common import (
    Finding,
    RepoScanContext,
    is_third_party_addon_file,
    iter_gdscript_string_literals,
    iter_lines_numbered,
    split_lf_lines,
    split_top_level_semicolons_aligned,
    strip_gdscript_lex,
)

_CLASS_NAME_RE = re.compile(r"^\s*class_name\s+([A-Za-z_][A-Za-z0-9_]*)\b")
_EXTENDS_RE = re.compile(r"^(?:class_name\s+[A-Za-z_][A-Za-z0-9_]*\s+)?extends\s+([A-Za-z_][A-Za-z0-9_.]*|\"[^\"]+\"|'[^']+')")
_INNER_CLASS_RE = re.compile(r"^\s*class\s+([A-Za-z_][A-Za-z0-9_]*)\b")
_RES_PATH_RE = re.compile(r"[\"'](res://[^\"'\s]+)[\"']")
_WS_CONT = r"(?:\s|\\\r?\n)"
# G9-04: const 声明全面支持反斜杠续行与泛型静态类型注解（零空白重叠防回溯）
_CONST_DECL_RE = re.compile(
    rf"\bconst{_WS_CONT}+([A-Za-z_][A-Za-z0-9_]*){_WS_CONT}*"
    rf"(?::{_WS_CONT}*[A-Za-z_][A-Za-z0-9_.\[\],]*(?:{_WS_CONT}+[A-Za-z0-9_.\[\],]+)*{_WS_CONT}*)?:?="
)
_LOAD_CALL_RE = re.compile(rf"\b(?:preload|load|load_threaded_request|load_threaded_get){_WS_CONT}*\(")
_EXTENDS_KW_RE = re.compile(r"\bextends\b")
_IDENT_RE = re.compile(r"\b[A-Za-z_][A-Za-z0-9_]*\b")
_KNOWN_FILE_EXTS = (".gd", ".tscn", ".tres", ".res", ".gdshader", ".cfg", ".json", ".md", ".txt", ".uid", ".png", ".ogg", ".wav")


def _skip_gd_ws_and_cont(text: str, pos: int) -> int:
    n = len(text)
    while pos < n:
        ch = text[pos]
        if ch in (" ", "\t", "\n", "\r"):
            pos += 1
        elif ch == "\\" and pos + 1 < n and text[pos + 1] == "\n":
            pos += 2
        else:
            break
    return pos


def _find_stmt_end_offset(stripped: str, start_pos: int, lit_by_start: dict[int, tuple[int, int, str, str]]) -> int:
    """从等长 `stripped` 的 `start_pos` 出发定位当前逻辑语句结尾（兼容多行括号、反斜杠续行与跨行字符串）。"""
    n = len(stripped)
    depth = 0
    pos = start_pos
    while pos < n:
        lit = lit_by_start.get(pos)
        if lit is not None:
            pos = lit[1]
            continue
        ch = stripped[pos]
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth = max(0, depth - 1)
        elif ch == "\\" and pos + 1 < n and stripped[pos + 1] == "\n":
            pos += 2
            continue
        elif depth == 0 and ch in ("\n", ";"):
            return pos
        pos += 1
    return n


def _iter_extends_relative_refs(
    no_comments: str,
    stripped: str,
    literals: list[tuple[int, int, str, str]],
) -> list[tuple[int, str]]:
    """基于词法器提取 `extends` 后跟随的相对脚本路径字面量（完整支持 `\\<newline>` 与 `\\u`/`\\U` 解码）。"""
    lit_by_start = {lit[0]: lit for lit in literals}
    hits: list[tuple[int, str]] = []
    for m in _EXTENDS_KW_RE.finditer(no_comments):
        if stripped[m.start()] == " ":
            continue
        pos = _skip_gd_ws_and_cont(no_comments, m.end())
        lit = lit_by_start.get(pos)
        if lit is not None:
            val = lit[3]
            if val and not val.startswith("res://"):
                hits.append((no_comments.count("\n", 0, m.start()) + 1, val))
    return hits


def _iter_load_call_relative_refs(
    no_comments: str,
    stripped: str,
    literals: list[tuple[int, int, str, str]],
) -> list[tuple[int, str]]:
    """基于词法器 + 平衡括号提取 preload/load/load_threaded_* 首参中的相对路径字面量与 const 路径常量（支持多声明并集、多字面量常量表达式、反斜杠续行与别名链）。"""
    lit_by_start = {lit[0]: lit for lit in literals}
    lit_starts = [lit[0] for lit in literals]
    const_paths: dict[str, set[str]] = {}
    const_aliases: dict[str, set[str]] = {}

    for m_const in _CONST_DECL_RE.finditer(no_comments):
        if stripped[m_const.start()] == " ":
            continue
        cname = m_const.group(1)
        rhs_start = m_const.end()
        rhs_end = _find_stmt_end_offset(stripped, rhs_start, lit_by_start)

        # G9-04: 收集右侧表达式全部字符串字面量并按并集累积（杜绝局部同名 const 遮蔽与条件表达式首项遮蔽）
        c_vals = const_paths.setdefault(cname, set())
        idx_lit = bisect.bisect_left(lit_starts, rhs_start)
        while idx_lit < len(literals):
            l_start, l_end, _, l_val = literals[idx_lit]
            if l_start >= rhs_end:
                break
            if l_end <= rhs_end and l_val:
                c_vals.add(l_val)
            idx_lit += 1

        # 无条件同步收集右侧标识符进入别名集合（支持混合三元表达式 `const _P := (_A if cond else "x")`）
        rhs_idents = [idn for idn in _IDENT_RE.findall(stripped[rhs_start:rhs_end]) if idn != cname]
        if rhs_idents:
            const_aliases.setdefault(cname, set()).update(rhs_idents)

    # 有界不动点迭代展开 const 别名并集（免疫环路与同名遮蔽）
    max_iters = min(len(const_aliases), 64)
    for _ in range(max_iters):
        progressed = False
        for cname, idents in const_aliases.items():
            target_set = const_paths.setdefault(cname, set())
            for idn in idents:
                src_vals = const_paths.get(idn)
                if src_vals:
                    before = len(target_set)
                    target_set.update(src_vals)
                    if len(target_set) > before:
                        progressed = True
        if not progressed:
            break

    hits: list[tuple[int, str]] = []
    n = len(stripped)
    for m_call in _LOAD_CALL_RE.finditer(no_comments):
        if stripped[m_call.start()] == " ":
            continue
        open_idx = m_call.end() - 1
        depth = 0
        arg_end = -1
        for pos in range(open_idx, n):
            ch = stripped[pos]
            if ch in "([{":
                depth += 1
            elif ch in ")]}":
                depth -= 1
                if depth == 0:
                    arg_end = pos
                    break
            elif ch == "," and depth == 1:
                arg_end = pos
                break
        if arg_end == -1:
            continue

        lineno = no_comments.count("\n", 0, m_call.start()) + 1
        arg_st = stripped[open_idx + 1 : arg_end]
        seen_vals: set[str] = set()

        idx_lit = bisect.bisect_left(lit_starts, open_idx + 1)
        while idx_lit < len(literals):
            lit_start, lit_end, _, val = literals[idx_lit]
            if lit_start >= arg_end:
                break
            if lit_end <= arg_end and val and not val.startswith("res://") and val not in seen_vals:
                seen_vals.add(val)
                hits.append((lineno, val))
            idx_lit += 1

        if const_paths:
            for ident in _IDENT_RE.findall(arg_st):
                cvals = const_paths.get(ident)
                if not cvals:
                    continue
                for cval in sorted(cvals):
                    if cval and not cval.startswith("res://") and cval not in seen_vals:
                        seen_vals.add(cval)
                        hits.append((lineno, cval))

    return hits

# 入口是 L0 中唯一由主场景持有的节点。其他 L0 代码和 L1 不持有场景对象。
_HOST_PATH = "addons/starweave/engine/kernel/engine_host.gd"
# Step 5A（ADR-0011）正式批准的 L4 官方默认运行时公开入口；仅这三项对同层 L4_SAMPLES / L4_EDITOR 开放。
_L4_RUNTIME_PUBLIC_PATHS = frozenset(
    {
        "addons/starweave/runtime/game_runtime.gd",
        "addons/starweave/runtime/runtime_boot_config.gd",
        "addons/starweave/runtime/game_runtime.tscn",
    }
)
# P2 / P3c（ADR-0019）随插件发布包注入 addons/starweave/ 根目录的只读法务许可与声明纯文本；
# 仅向 L4_SAMPLES 精准放行只读访问（严禁放行 plugin.gd、editor/ 或目录前缀探测）。
_L4_ADDON_LEGAL_PATHS = frozenset(
    {
        "addons/starweave/LICENSE",
        "addons/starweave/LICENSE-ADDITIONAL_TERMS-zh-CN.md",
        "addons/starweave/LICENSE-ADDITIONAL_TERMS-en.md",
        "addons/starweave/ASSETS_LICENSES.md",
        "addons/starweave/THIRD_PARTY_NOTICES.md",
    }
)
_SCENE_TYPES = frozenset({
    "Node",
    "SceneTree",
    "PackedScene",
    "Viewport",
    "World2D",
    "World3D",
    "AudioStreamPlayer",
    "AudioStreamPlayer2D",
    "AudioStreamPlayer3D",
    "AnimationPlayer",
    "Timer",
    "Node2D",
    "Node3D",
    "Control",
    "CanvasItem",
    "CanvasLayer",
    "Camera2D",
    "Camera3D",
    "CharacterBody2D",
    "CharacterBody3D",
    "RigidBody2D",
    "RigidBody3D",
    "StaticBody2D",
    "StaticBody3D",
    "Area2D",
    "Area3D",
    "CollisionShape2D",
    "CollisionShape3D",
    "CollisionPolygon2D",
    "CollisionPolygon3D",
    "TileMap",
    "TileMapLayer",
    "Sprite2D",
    "Sprite3D",
    "AnimatedSprite2D",
    "AnimatedSprite3D",
    "PointLight2D",
    "DirectionalLight2D",
    "DirectionalLight3D",
    "SubViewport",
    "Window",
    "Panel",
    "Label",
    "Button",
    "RichTextLabel",
    "TextureRect",
    "ColorRect",
    "VBoxContainer",
    "HBoxContainer",
    "MarginContainer",
})

_ABI_ALLOWED_PRIMITIVES = frozenset(
    {
        "void",
        "Variant",
        "bool",
        "int",
        "float",
        "String",
        "StringName",
        "NodePath",
        "Error",
        "Array",
        "Dictionary",
        "PackedByteArray",
        "PackedInt32Array",
        "PackedInt64Array",
        "PackedFloat32Array",
        "PackedFloat64Array",
        "PackedStringArray",
        "PackedVector2Array",
        "PackedVector3Array",
        "PackedColorArray",
        "Vector2",
        "Vector2i",
        "Vector3",
        "Vector3i",
        "Rect2",
        "Rect2i",
        "Color",
        "Signal",
        "RefCounted",
        "Resource",
    }
)

def _strip_leading_annotations(stmt: str) -> str:
    """基于平衡括号剥离语句头部任意数量的 @annotation(...) 修饰符（支持嵌套括号表达式）。"""
    s = stmt.lstrip()
    while s.startswith("@"):
        m = re.match(r"^@[A-Za-z_][A-Za-z0-9_]*", s)
        if not m:
            break
        pos = m.end()
        while pos < len(s) and s[pos].isspace():
            pos += 1
        if pos < len(s) and s[pos] == "(":
            extracted = _extract_balanced_parens(s, pos)
            if extracted is None:
                break
            _, close_idx = extracted
            pos = close_idx + 1
        s = s[pos:].lstrip()
    return s


def _extract_layer_submod(parts: list[str]) -> str:
    if len(parts) > 5:
        return parts[4]
    if len(parts) == 5 and not parts[4].lower().endswith(_KNOWN_FILE_EXTS):
        return parts[4]
    return "_root"


_MODULE_LAYERS = {
    "core": "L1_CORE",
    "services": "L2_SERVICES",
    "modules": "L3_MODULES",
    "adapters": "L3_ADAPTERS",
}
_LAYER_ORDER = {
    "L0_CONTRACTS": 0,
    "L0_KERNEL": 0,
    "L1_CORE": 1,
    "L2_SERVICES": 2,
    "L3_MODULES": 3,
    "L3_ADAPTERS": 3,
    "L4_RUNTIME": 4,
    "L4_AUTHORING": 4,
    "L4_UI": 4,
    "L4_PACKS": 4,
    "L4_EDITOR": 4,
    "L4_SAMPLES": 4,
}


def classify_layer(rel_path: str) -> tuple[str, str]:
    norm = posixpath.normpath(rel_path.replace("\\", "/"))
    parts = norm.split("/")
    if norm.startswith("addons/starweave/engine/"):
        area = parts[3]
        if area == "kernel":
            return ("L0_KERNEL", area)
        if area == "contracts":
            return ("L0_CONTRACTS", area)
        if area in _MODULE_LAYERS:
            return (_MODULE_LAYERS[area], _extract_layer_submod(parts))
    if norm == "addons/starweave/runtime" or norm.startswith("addons/starweave/runtime/"):
        return ("L4_RUNTIME", "runtime")
    if norm == "addons/starweave/authoring" or norm.startswith("addons/starweave/authoring/"):
        return ("L4_AUTHORING", "authoring")
    if norm == "addons/starweave/ui" or norm.startswith("addons/starweave/ui/"):
        return ("L4_UI", "ui")
    if norm == "addons/starweave/packs" or norm.startswith("addons/starweave/packs/"):
        return ("L4_PACKS", "packs")
    if norm == "addons/starweave" or norm.startswith("addons/starweave/"):
        return ("L4_EDITOR", "editor")
    if is_third_party_addon_file(norm):
        return ("THIRD_PARTY", parts[1])
    if norm.startswith("addons/"):
        if len(parts) == 2 and not parts[1].lower().endswith(_KNOWN_FILE_EXTS):
            return ("THIRD_PARTY", parts[1])
        return ("L4_EDITOR", "addons_root_illegal")
    if norm == "samples" or norm.startswith("samples/"):
        return ("L4_SAMPLES", "samples")
    return ("OTHER", "")


def _is_dependency_allowed(src: tuple[str, str], dst: tuple[str, str], dst_path: str) -> tuple[bool, str]:
    """同模块可直连。跨模块同时检查依赖方向和目标是否公开，路径和全局类名共用此规则。"""
    s_layer, _ = src
    d_layer, _ = dst
    if d_layer == "OTHER" or src == dst:
        return True, ""
    if d_layer == "THIRD_PARTY":
        if s_layer == "L3_ADAPTERS":
            return True, ""
        return False, f"只有 engine/adapters/ 可以直接引用第三方插件（{dst_path}）。"
    if s_layer == "L0_CONTRACTS" or _LAYER_ORDER[d_layer] > _LAYER_ORDER[s_layer]:
        return False, f"{s_layer} 不能依赖 {d_layer}（{dst_path}）。"
    if d_layer == "L0_CONTRACTS":
        return True, ""
    if dst_path == _HOST_PATH:
        if s_layer == "L1_CORE":
            return False, "领域模块不能依赖场景入口，请在启动时传入所需接口。"
        return True, ""

    if d_layer == "L4_RUNTIME":
        if dst_path in _L4_RUNTIME_PUBLIC_PATHS:
            return True, ""
        return False, f"不能直接引用运行时内部实现（{dst_path}），请仅使用已批准的 L4 运行时公开入口。"
    if d_layer == "L4_AUTHORING":
        # ADR-0011：严禁将 L4 创作编译耦合进 L4_RUNTIME 默认运行时入口。
        if s_layer == "L4_RUNTIME":
            return False, f"L4_RUNTIME 不能依赖 L4_AUTHORING（{dst_path}），严禁将创作编译耦合进默认运行时入口。"
        # 仅放行 addons/starweave/authoring/public/ 下的具体文件，阻断 internal/、根目录私有脚本与目录前缀探测。
        parts = dst_path.split("/")
        if len(parts) > 4 and parts[3] == "public" and parts[-1] != "__dir__":
            return True, ""
        return False, f"不能直接引用创作套件内部实现（{dst_path}），请仅使用 authoring/public/ 公开接口。"
    if d_layer == "L4_UI":
        # ADR-0014：默认 UI 组件完全可选，严禁 L4_RUNTIME / L4_AUTHORING / L4_PACKS 反向依赖 L4_UI。
        if s_layer in ("L4_RUNTIME", "L4_AUTHORING", "L4_PACKS"):
            return False, f"{s_layer} 不能依赖 L4_UI（{dst_path}），默认界面组件须由游戏按需挂载。"
        # 仅放行 addons/starweave/ui/public/ 下的具体文件，阻断 internal/、根目录私有脚本与目录前缀探测。
        parts = dst_path.split("/")
        if len(parts) > 4 and parts[3] == "public" and parts[-1] != "__dir__":
            return True, ""
        return False, f"不能直接引用默认界面内部实现（{dst_path}），请仅使用 ui/public/ 公开组件。"
    if d_layer == "L4_PACKS":
        # ADR-0015：严禁底层与 L4_RUNTIME / L4_AUTHORING / L4_UI 反向依赖玩家包运行/导出层。
        if s_layer in ("L4_RUNTIME", "L4_AUTHORING", "L4_UI"):
            return False, f"{s_layer} 不能依赖 L4_PACKS（{dst_path}），玩家内容包能力须由上层游戏或编辑器按需接入。"
        # 仅放行 addons/starweave/packs/public/ 下的具体文件，阻断 internal/、根目录私有脚本与目录前缀探测。
        parts = dst_path.split("/")
        if len(parts) > 4 and parts[3] == "public" and parts[-1] != "__dir__":
            return True, ""
        return False, f"不能直接引用玩家内容包内部实现（{dst_path}），请仅使用 packs/public/ 公开接口。"

    if d_layer == "L4_EDITOR":
        if s_layer == "L4_SAMPLES" and dst_path in _L4_ADDON_LEGAL_PATHS:
            return True, ""
        return False, f"不能直接引用其他模块的内部实现（{dst_path}），请使用其公开接口。"

    # 只认 engine/<分区>/<模块>/public/，文件名或内部目录中的同名子目录不授予访问权。
    parts = dst_path.split("/")
    if d_layer in _MODULE_LAYERS.values() and len(parts) > 5 and parts[5] == "public":
        return True, ""
    return False, f"不能直接引用其他模块的内部实现（{dst_path}），请使用其公开接口。"


def _normalize_res_or_relative_path(src_rel: str, raw_ref: str) -> tuple[str | None, str]:
    """归一化 `res://...` 或相对脚本路径；返回 (归一化仓库相对路径或None, 错误原因)。"""
    if "\x00" in raw_ref:
        return None, f"脚本资源路径禁止包含 NUL 字节：{raw_ref!r}"
    if raw_ref.startswith("res://"):
        body = raw_ref[len("res://") :]
        if body.startswith("/"):
            return None, f"res:// 路径禁止包含多余前导斜杠：{raw_ref}"
        parts = body.split("/")
        if ".." in parts or "." in parts:
            return None, f"res:// 路径禁止包含相对跳段（. / ..）：{raw_ref}"
        return posixpath.normpath(body), ""
    if raw_ref.startswith(("uid://", "user://", "http://", "https://")):
        return None, ""
    rel_script_exts = (".gd", ".tscn", ".tres", ".res", ".gdshader")
    if raw_ref in rel_script_exts or not raw_ref.endswith(rel_script_exts):
        return None, ""
    src_dir = posixpath.dirname(src_rel)
    joined = posixpath.normpath(posixpath.join(src_dir, raw_ref))
    if joined.startswith("..") or joined.startswith("/"):
        return None, f"相对脚本引用越出仓库根目录：{raw_ref}"
    return joined, ""


def _is_abi_type_allowed(type_expr: str) -> bool:
    """跨语言签名只写原生类型。清单中的对象无须继承某个 GDScript 类。"""
    expr = type_expr.strip()
    if expr in _ABI_ALLOWED_PRIMITIVES:
        return True
    if expr.startswith("Array[") and expr.endswith("]"):
        return _is_abi_type_allowed(expr[6:-1])
    if expr.startswith("Dictionary[") and expr.endswith("]"):
        args = _split_top_level_commas(expr[11:-1])
        return len(args) == 2 and all(_is_abi_type_allowed(arg) for arg in args)
    return False


def _split_top_level_commas(text: str) -> list[str]:
    parts: list[str] = []
    depth = 0
    buf: list[str] = []
    for ch in text:
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth = max(0, depth - 1)
        elif ch == "," and depth == 0:
            item = "".join(buf).strip()
            if item:
                parts.append(item)
            buf = []
            continue
        buf.append(ch)
    tail = "".join(buf).strip()
    if tail:
        parts.append(tail)
    return parts


def _extract_balanced_parens(text: str, open_idx: int) -> tuple[str, int] | None:
    depth = 0
    for idx in range(open_idx, len(text)):
        ch = text[idx]
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
            if depth == 0:
                return text[open_idx + 1 : idx], idx
    return None


def _iter_top_level_logical_statements(
    stripped_text: str,
    in_string_after_line: list[bool] | None = None,
) -> list[tuple[int, str]]:
    """合并顶层带括号折行、反斜杠续行与跨行字符串的逻辑声明并按顶层 `;` 拆分，保留首行号。"""
    lines = split_lf_lines(stripped_text)
    stmts: list[tuple[int, str]] = []
    i = 0
    n = len(lines)
    while i < n:
        raw = lines[i]
        in_str = bool(in_string_after_line is not None and i < len(in_string_after_line) and in_string_after_line[i])
        if not raw.strip() and not in_str:
            i += 1
            continue
        indent = len(raw) - len(raw.lstrip(" \t"))
        if indent > 0:
            # 跳过缩进块内跨行字符串的续行，避免跨行字符串尾行顶格闭合被误判为顶层
            while in_str and i + 1 < n:
                i += 1
                in_str = bool(in_string_after_line is not None and i < len(in_string_after_line) and in_string_after_line[i])
            i += 1
            continue

        start_line = i + 1
        cur = raw.strip()
        cont = cur.endswith("\\")
        if cont:
            cur = cur[:-1].rstrip()
        buf = cur
        depth = (
            buf.count("(")
            + buf.count("[")
            + buf.count("{")
            - buf.count(")")
            - buf.count("]")
            - buf.count("}")
        )
        while (depth > 0 or cont or in_str) and i + 1 < n:
            i += 1
            nxt = lines[i].strip()
            in_str = bool(in_string_after_line is not None and i < len(in_string_after_line) and in_string_after_line[i])
            cont = nxt.endswith("\\")
            if cont:
                nxt = nxt[:-1].rstrip()
            if nxt:
                buf += " " + nxt
                depth += (
                    nxt.count("(")
                    + nxt.count("[")
                    + nxt.count("{")
                    - nxt.count(")")
                    - nxt.count("]")
                    - nxt.count("}")
                )
        for part, _ in split_top_level_semicolons_aligned(buf):
            stmts.append((start_line, part))
        i += 1
    return stmts


def _check_contract_abi(
    rel_path: str,
    stripped_text: str,
    contract_classes: set[str],
    in_string_after_line: list[bool] | None = None,
) -> list[Finding]:
    """校验 L0 contracts/ 下文件的 ClassDB + Variant ABI 契约（ARCH-003，支持多行/反斜杠/跨行字符串/嵌套注解/括号默认参数）。"""
    findings: list[Finding] = []
    has_extends = False

    for lineno, raw_stmt in _iter_top_level_logical_statements(stripped_text, in_string_after_line):
        code = _strip_leading_annotations(raw_stmt).strip()
        if not code:
            continue

        m_ext = _EXTENDS_RE.match(code)
        if m_ext:
            has_extends = True
            base = m_ext.group(1).strip().strip("\"'")
            if base not in ("RefCounted", "Resource") and base not in contract_classes:
                findings.append(
                    Finding(
                        "ARCH-003",
                        "error",
                        rel_path,
                        lineno,
                        f"契约类基类 `{base}` 违反最小公分母 ABI（仅允许 RefCounted、Resource 或同层契约类）。",
                        hint="contracts/ 严禁继承 Node 或具体引擎场景节点。",
                    )
                )
            continue

        m_inner = _INNER_CLASS_RE.match(code)
        if m_inner:
            findings.append(
                Finding(
                    "ARCH-003",
                    "error",
                    rel_path,
                    lineno,
                    f"contracts/ 禁止声明 GDScript 内部类 `class {m_inner.group(1)}`。",
                    hint="请将 DTO 拆为独立 .gd 文件并声明 class_name 继承 RefCounted 或 Resource。",
                )
            )
            continue

        # func / static func（支持多行参数与带括号默认值）
        m_func_head = re.match(r"^(?:static\s+)?func\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(", code)
        if m_func_head:
            fn_name = m_func_head.group(1)
            if fn_name.startswith("_"):
                continue
            open_idx = code.find("(", m_func_head.start())
            extracted = _extract_balanced_parens(code, open_idx)
            if extracted is None:
                continue
            raw_params, close_idx = extracted
            after_paren = code[close_idx + 1 :].strip()
            # G9-06: 兼容 Godot 4.8 原生 `@abstract func ... -> Type`（无尾冒号）并消除空白字符类重叠
            m_ret = re.match(
                r"^->\s*([A-Za-z_][A-Za-z0-9_.\[\],]*(?:\s+[A-Za-z0-9_.\[\],]+)*)\s*(?::|$)",
                after_paren,
            )
            if not m_ret:
                findings.append(
                    Finding(
                        "ARCH-003",
                        "error",
                        rel_path,
                        lineno,
                        f"公开契约方法 `{fn_name}` 必须显式声明返回类型（如 `-> void` 或 `-> Error`）。",
                    )
                )
            else:
                raw_ret = m_ret.group(1).strip()
                if not _is_abi_type_allowed(raw_ret):
                    findings.append(
                        Finding(
                            "ARCH-003",
                            "error",
                            rel_path,
                            lineno,
                            f"公开契约方法 `{fn_name}` 返回类型 `{raw_ret}` 超出 ClassDB + Variant ABI 允许集合。",
                        )
                    )

            for param in _split_top_level_commas(raw_params):
                head = param.split("=", 1)[0].strip()
                if ":" not in head:
                    findings.append(
                        Finding(
                            "ARCH-003",
                            "error",
                            rel_path,
                            lineno,
                            f"公开契约方法 `{fn_name}` 参数 `{head}` 缺少显式静态类型注解。",
                        )
                    )
                    continue
                pname, ptype = [s.strip() for s in head.split(":", 1)]
                if not _is_abi_type_allowed(ptype):
                    findings.append(
                        Finding(
                            "ARCH-003",
                            "error",
                            rel_path,
                            lineno,
                            f"公开契约方法 `{fn_name}` 参数 `{pname}: {ptype}` 超出 ClassDB + Variant 跨语言 ABI 允许集合。",
                            hint="请用原生值、RefCounted 或 Resource 声明参数，脚本内部可保留具体类型。",
                        )
                    )
            continue

        # signal（支持多行）
        m_sig_head = re.match(r"^signal\s+([A-Za-z_][A-Za-z0-9_]*)\s*(\()?", code)
        if m_sig_head:
            sig_name = m_sig_head.group(1)
            if m_sig_head.group(2):
                open_idx = code.find("(", m_sig_head.start())
                extracted = _extract_balanced_parens(code, open_idx)
                if extracted is not None:
                    raw_params, _ = extracted
                    for param in _split_top_level_commas(raw_params):
                        if ":" not in param:
                            findings.append(
                                Finding(
                                    "ARCH-003",
                                    "error",
                                    rel_path,
                                    lineno,
                                    f"公开契约信号 `{sig_name}` 参数 `{param}` 缺少显式静态类型注解。",
                                )
                            )
                            continue
                        pname, ptype = [s.strip() for s in param.split(":", 1)]
                        if not _is_abi_type_allowed(ptype):
                            findings.append(
                                Finding(
                                    "ARCH-003",
                                    "error",
                                    rel_path,
                                    lineno,
                                    f"公开契约信号 `{sig_name}` 参数 `{pname}: {ptype}` 超出 ABI 允许集合。",
                                )
                            )
            continue

        # var / static var / @export var（G8-04 & G9-06: 纳入点分类型 `.`、锚定右边界且消除空白重叠）
        m_var = re.match(
            r"^(?:static\s+)?var\s+([A-Za-z_][A-Za-z0-9_]*)"
            r"(?:\s*:(?!=)\s*([A-Za-z_][A-Za-z0-9_.\[\],]*(?:\s+[A-Za-z0-9_.\[\],]+)*))?(?=$|\s*(?::=|=|:))",
            code,
        )
        if m_var:
            vname, vtype = m_var.group(1), m_var.group(2)
            if vname.startswith("_"):
                continue
            if not vtype or not vtype.strip():
                findings.append(Finding("ARCH-003", "error", rel_path, lineno, f"公开契约属性 `{vname}` 必须声明显式静态类型。"))
            elif not _is_abi_type_allowed(vtype):
                findings.append(
                    Finding(
                        "ARCH-003",
                        "error",
                        rel_path,
                        lineno,
                        f"公开契约属性 `{vname}: {vtype.strip()}` 超出 ClassDB + Variant ABI 允许集合。",
                    )
                )

    if not has_extends:
        findings.append(
            Finding("ARCH-003", "error", rel_path, 1, "contracts/ 契约脚本必须显式声明 `extends RefCounted` 或 `extends Resource`。")
        )

    return findings


def run_arch_contract_checks(
    root: Path,
    rel_files: list[str],
    ctx: RepoScanContext | None = None,
) -> list[Finding]:
    """执行全仓 ARCH-001 ~ ARCH-004 检查（单次分词 O(F*L) 索引查询 + 共享词法缓存）。"""
    findings: list[Finding] = []
    gd_files = [rel for rel in rel_files if rel.endswith(".gd") and not rel.startswith("tests/fixtures/")]

    class_index: dict[str, tuple[str, str, str]] = {}
    contract_classes: set[str] = set()
    gd_no_comments: dict[str, str] = {}
    gd_stripped: dict[str, str] = {}
    gd_in_str_mask: dict[str, list[bool]] = {}
    gd_literals: dict[str, list[tuple[int, int, str, str]]] = {}

    for rel in gd_files:
        if ctx is not None:
            no_comments, stripped, in_str_mask = ctx.get_gd_lexed_full(rel)
        else:
            raw_text = (root / rel).read_text(encoding="utf-8", errors="replace")
            no_comments, stripped, in_str_mask = strip_gdscript_lex(raw_text)
        gd_no_comments[rel] = no_comments
        gd_stripped[rel] = stripped
        gd_in_str_mask[rel] = in_str_mask
        gd_literals[rel] = iter_gdscript_string_literals(no_comments)

        layer, mod = classify_layer(rel)
        for _, raw_stmt in _iter_top_level_logical_statements(stripped, in_str_mask):
            code = _strip_leading_annotations(raw_stmt)
            m_cn = _CLASS_NAME_RE.match(code)
            if m_cn:
                cname = m_cn.group(1)
                if layer != "OTHER":
                    class_index[cname] = (layer, mod, rel)
                if layer == "L0_CONTRACTS":
                    contract_classes.add(cname)

    # 第二遍：逐文件校验 ARCH-001 / ARCH-002 / ARCH-003
    for rel in gd_files:
        src_layer, src_mod = classify_layer(rel)
        if src_layer in ("OTHER", "THIRD_PARTY"):
            continue

        no_comments = gd_no_comments[rel]
        stripped = gd_stripped[rel]

        # ARCH-001a: 全文扫描已解码的 res://（含目录前缀与 \u/\U/\<nl> 转义）及支持 const 别名/表达式包装/多行的相对路径 preload/load/extends 依赖
        lits = gd_literals[rel]
        ref_hits: list[tuple[int, str]] = []
        for lit_start, _, _, decoded_str in lits:
            if decoded_str.startswith("res://") and not any(ch.isspace() for ch in decoded_str):
                ref_hits.append((no_comments.count("\n", 0, lit_start) + 1, decoded_str))
        ref_hits.extend(_iter_load_call_relative_refs(no_comments, stripped, lits))
        ref_hits.extend(_iter_extends_relative_refs(no_comments, stripped, lits))

        for lineno, ref in ref_hits:
            norm_input = (ref + "__dir__") if (ref.startswith("res://") and ref.endswith("/")) else ref
            if norm_input.endswith("/"):
                continue
            dst_rel, norm_err = _normalize_res_or_relative_path(rel, norm_input)
            if norm_err:
                findings.append(
                    Finding(
                        "ARCH-001",
                        "error",
                        rel,
                        lineno,
                        norm_err,
                        hint="请使用不含前导斜杠或 ./ / .. 的规范 res:// 绝对路径。",
                    )
                )
                continue
            if dst_rel is None or dst_rel == rel:
                continue
            dst_layer, dst_mod = classify_layer(dst_rel)
            ok, reason = _is_dependency_allowed((src_layer, src_mod), (dst_layer, dst_mod), dst_rel)
            if not ok:
                findings.append(
                    Finding(
                        "ARCH-001",
                        "error",
                        rel,
                        lineno,
                        reason,
                        hint="请核对 ARCHITECTURE.md 的分层与适配边界。",
                    )
                )

        # ARCH-001b: O(L) 单次标识符分词 + O(1) 哈希查询全局 class_name 跨层引用（兼容 @tool/注解与单行 class_name A extends B）
        for lineno, line in iter_lines_numbered(stripped):
            scan_line = line
            unannotated = _strip_leading_annotations(line)
            m_cn = _CLASS_NAME_RE.match(unannotated)
            if m_cn:
                scan_line = unannotated[m_cn.end() :]
            seen_on_line: set[str] = set()
            for ident in _IDENT_RE.findall(scan_line):
                if ident in seen_on_line or ident not in class_index:
                    continue
                seen_on_line.add(ident)
                d_layer, d_mod, d_path = class_index[ident]
                if d_path == rel:
                    continue
                ok, reason = _is_dependency_allowed((src_layer, src_mod), (d_layer, d_mod), d_path)
                if not ok:
                    findings.append(
                        Finding(
                            "ARCH-001",
                            "error",
                            rel,
                            lineno,
                            f"通过全局类名 `{ident}` 越界引用：{reason}",
                            hint="请通过公开接口协作，避免依赖其他模块的内部类型。",
                        )
                    )

        # ARCH-002: 领域与场景分开。L2 原生服务可以直接使用具体节点。
        if src_layer in ("L0_KERNEL", "L0_CONTRACTS", "L1_CORE"):
            for lineno, line in iter_lines_numbered(stripped):
                for ident in _IDENT_RE.findall(line):
                    if ident not in _SCENE_TYPES or (rel == _HOST_PATH and ident == "Node"):
                        continue
                    findings.append(
                        Finding(
                            "ARCH-002",
                            "error",
                            rel,
                            lineno,
                            f"{src_layer} 不应依赖场景类型 `{ident}`。",
                            hint="请将场景操作交给 L2 原生服务或 L3 玩法，领域层只接收数据。",
                        )
                    )
                    break

        # ARCH-003: contracts/ 最小公分母 ABI 守卫
        if src_layer == "L0_CONTRACTS":
            findings.extend(_check_contract_abi(rel, stripped, contract_classes, gd_in_str_mask[rel]))

    # ARCH-004: 悬空 res:// 与支持多行的相对脚本路径存在性扫描（含防越界 resolve 校验）
    res_scan_exts = (".gd", ".tscn", ".tres")
    resolved_root = root.resolve()
    for rel in rel_files:
        if rel.startswith("tests/fixtures/"):
            continue
        if is_third_party_addon_file(rel):
            continue
        if rel != "project.godot" and not rel.endswith(res_scan_exts):
            continue

        if rel in gd_no_comments:
            scan_text = gd_no_comments[rel]
            stripped_for_gd = gd_stripped[rel]
        else:
            raw_text = ctx.read_text(rel) if ctx is not None else (root / rel).read_text(encoding="utf-8", errors="replace")
            scan_text = "\n".join("" if line.lstrip().startswith(";") else line for line in raw_text.splitlines())
            stripped_for_gd = ""

        res_uris_to_check: list[tuple[int, str]] = []
        if rel.endswith(".gd") and stripped_for_gd:
            for lit_start, _, _, decoded_str in gd_literals[rel]:
                if decoded_str.startswith("res://") and not any(ch.isspace() for ch in decoded_str):
                    res_uris_to_check.append((scan_text.count("\n", 0, lit_start) + 1, decoded_str))
        else:
            for lineno, line in iter_lines_numbered(scan_text):
                for m in _RES_PATH_RE.finditer(line):
                    res_uris_to_check.append((lineno, m.group(1)))

        for lineno, res_uri in res_uris_to_check:
            if res_uri.endswith("/"):
                continue
            target_rel = res_uri[len("res://") :]
            if not target_rel or "%" in target_rel or "{" in target_rel or "*" in target_rel:
                continue
            if "\x00" in target_rel:
                findings.append(
                    Finding("ARCH-004", "error", rel, lineno, f"非规范资源路径（含 NUL 字节）：{res_uri!r}")
                )
                continue
            if target_rel.startswith("/"):
                findings.append(
                    Finding("ARCH-004", "error", rel, lineno, f"非规范资源路径（res:// 含多余前导斜杠）：{res_uri}")
                )
                continue
            parts = target_rel.split("/")
            if ".." in parts or "." in parts:
                findings.append(
                    Finding("ARCH-004", "error", rel, lineno, f"非规范资源路径（含相对跳段）：{res_uri}")
                )
                continue
            try:
                resolved_target = (root / target_rel).resolve()
                resolved_target.relative_to(resolved_root)
            except (OSError, ValueError):
                findings.append(
                    Finding("ARCH-004", "error", rel, lineno, f"资源路径非法或解析后脱离仓库根目录：{res_uri}")
                )
                continue
            try:
                exists = resolved_target.exists()
            except OSError:
                exists = False
            if not exists and target_rel in _L4_ADDON_LEGAL_PATHS:
                try:
                    root_legal = (root / Path(target_rel).name).resolve()
                    root_legal.relative_to(resolved_root)
                    exists = root_legal.is_file()
                except (OSError, ValueError):
                    exists = False
            if not exists:
                findings.append(
                    Finding(
                        "ARCH-004",
                        "error",
                        rel,
                        lineno,
                        f"悬空资源路径：{res_uri}（对应文件或目录不存在）。",
                        hint="请核对拼写或补齐目标资源文件。",
                    )
                )

        if rel.endswith(".gd") and stripped_for_gd:
            lits = gd_literals[rel]
            rel_checks: list[tuple[int, str]] = _iter_load_call_relative_refs(scan_text, stripped_for_gd, lits)
            rel_checks.extend(_iter_extends_relative_refs(scan_text, stripped_for_gd, lits))
            for lineno, val in rel_checks:
                norm_rel, err = _normalize_res_or_relative_path(rel, val)
                if err:
                    findings.append(Finding("ARCH-004", "error", rel, lineno, err))
                    continue
                if norm_rel is not None:
                    try:
                        exists = (root / norm_rel).exists()
                    except (OSError, ValueError):
                        exists = False
                    if not exists:
                        findings.append(
                            Finding("ARCH-004", "error", rel, lineno, f"悬空相对脚本路径：{val}（解析为 {norm_rel} 不存在）。")
                        )

    return findings
