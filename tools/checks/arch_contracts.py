# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""规则组 D（ARCH-001 ~ ARCH-004）：五层单向依赖、零维度核心、contracts ABI 与悬空 res:// 检查。"""

from __future__ import annotations

import re
from pathlib import Path

from .common import Finding, iter_lines_numbered, strip_gdscript_comments_and_strings

_CLASS_NAME_RE = re.compile(r"^\s*class_name\s+([A-Za-z_][A-Za-z0-9_]*)\b")
_EXTENDS_RE = re.compile(r"^\s*extends\s+([A-Za-z_][A-Za-z0-9_.]*|\"[^\"]+\"|'[^']+')")
_INNER_CLASS_RE = re.compile(r"^\s*class\s+([A-Za-z_][A-Za-z0-9_]*)\b")
_FUNC_DEF_RE = re.compile(r"^(?:static\s+)?func\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(([^)]*)\)\s*(?:->\s*([A-Za-z_][A-Za-z0-9_\[\],\s]*))?\s*:")
_SIGNAL_DEF_RE = re.compile(r"^signal\s+([A-Za-z_][A-Za-z0-9_]*)(?:\s*\(([^)]*)\))?")
_VAR_DEF_RE = re.compile(r"^(?:@export(?:_[a-z_]+)?(?:\([^)]*\))?\s+)?var\s+([A-Za-z_][A-Za-z0-9_]*)\s*(?::\s*([A-Za-z_][A-Za-z0-9_\[\],\s]*))?(?:\s*(?::=|=|:))?")
_RES_PATH_RE = re.compile(r"[\"'](res://[^\"'\s]+)[\"']")

_ZERO_DIM_FORBIDDEN_TYPES = (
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
)
_ZERO_DIM_RE = re.compile(r"\b(" + "|".join(_ZERO_DIM_FORBIDDEN_TYPES) + r")\b")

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


def classify_layer(rel_path: str) -> tuple[str, str]:
    """将仓库路径归类为 (层级, 模块名)。"""
    norm = rel_path.replace("\\", "/")
    if norm.startswith("addons/starweave/engine/kernel/"):
        return ("L0_KERNEL", "kernel")
    if norm.startswith("addons/starweave/engine/contracts/"):
        return ("L0_CONTRACTS", "contracts")
    if norm.startswith("addons/starweave/engine/core/"):
        parts = norm.split("/")
        mod = parts[4] if len(parts) > 5 else "_root"
        return ("L1_CORE", mod)
    if norm.startswith("addons/starweave/engine/services/"):
        parts = norm.split("/")
        mod = parts[4] if len(parts) > 5 else "_root"
        return ("L2_SERVICES", mod)
    if norm.startswith("addons/starweave/engine/modules/"):
        parts = norm.split("/")
        mod = parts[4] if len(parts) > 5 else "_root"
        return ("L3_MODULES", mod)
    if norm.startswith("addons/starweave/engine/adapters/"):
        return ("L3_ADAPTERS", "adapters")
    if norm.startswith("addons/starweave/"):
        return ("L3_PLUGIN_ENTRY", "starweave_entry")
    if norm.startswith("addons/"):
        parts = norm.split("/")
        addon_name = parts[1] if len(parts) > 1 else "unknown"
        return ("THIRD_PARTY", addon_name)
    if norm.startswith("samples/"):
        return ("L4_SAMPLES", "samples")
    return ("OTHER", "")


def _is_dependency_allowed(src: tuple[str, str], dst: tuple[str, str], dst_path: str) -> tuple[bool, str]:
    """校验五层单向依赖矩阵（详见 ARCHITECTURE.md 第一节）。"""
    s_layer, s_mod = src
    d_layer, d_mod = dst

    if d_layer == "OTHER":
        return (True, "")

    if s_layer == "L0_CONTRACTS":
        if d_layer == "L0_CONTRACTS":
            return (True, "")
        return (False, f"L0 契约层禁止依赖 {d_layer}（{dst_path}），契约层必须自包含。")

    if s_layer == "L0_KERNEL":
        if d_layer in ("L0_KERNEL", "L0_CONTRACTS"):
            return (True, "")
        return (False, f"L0 微内核禁止逆向依赖 {d_layer}（{dst_path}）。")

    if s_layer == "L1_CORE":
        if d_layer in ("L0_KERNEL", "L0_CONTRACTS"):
            return (True, "")
        if d_layer == "L1_CORE" and d_mod == s_mod:
            return (True, "")
        if d_layer == "L1_CORE":
            return (False, f"L1 同层跨模块禁止直导内部实现（{s_mod} -> {d_mod}），须经 L0 契约/事件交互。")
        return (False, f"L1 零维度领域层禁止依赖 {d_layer}（{dst_path}）。")

    if s_layer == "L2_SERVICES":
        if d_layer in ("L0_KERNEL", "L0_CONTRACTS"):
            return (True, "")
        if d_layer == "L2_SERVICES" and d_mod == s_mod:
            return (True, "")
        if d_layer == "L2_SERVICES":
            return (False, f"L2 同层服务禁止直导内部实现（{s_mod} -> {d_mod}），须经 L0 契约/事件交互。")
        if d_layer == "L1_CORE":
            return (False, f"L2 服务层应经 L0 契约访问 L1，禁止直导 L1 内部实现（{dst_path}）。")
        return (False, f"L2 零维度服务层禁止依赖 {d_layer}（{dst_path}）。")

    if s_layer == "L3_MODULES":
        if d_layer in ("L0_KERNEL", "L0_CONTRACTS"):
            return (True, "")
        if d_layer == "L3_MODULES" and d_mod == s_mod:
            return (True, "")
        if d_layer == "L3_MODULES":
            return (False, f"L3 同层玩法模块禁止直导内部实现（{s_mod} -> {d_mod}），须经 L0 契约/事件交互。")
        if d_layer == "L3_ADAPTERS":
            return (False, f"L3 玩法模块禁止直导适配层内部实现（{dst_path}），须经 ImplSlot 槽位解析。")
        if d_layer == "THIRD_PARTY":
            return (False, f"L3 玩法模块严禁直接引用第三方 addons/（{dst_path}），唯一允许引用区为 engine/adapters/。")
        return (False, f"L3 玩法模块应经 L0 契约交互，禁止直导 {d_layer} 内部脚本（{dst_path}）。")

    if s_layer == "L3_ADAPTERS":
        if d_layer in ("L0_KERNEL", "L0_CONTRACTS", "L3_ADAPTERS", "THIRD_PARTY"):
            return (True, "")
        if d_layer in ("L1_CORE", "L2_SERVICES") and ("dto" in dst_path.lower() or "def" in dst_path.lower()):
            return (True, "")
        return (False, f"L3 第三方适配层禁止依赖 {d_layer}（{dst_path}）。")

    if s_layer == "L4_SAMPLES":
        if d_layer == "THIRD_PARTY":
            return (False, f"L4 沙盒层禁止直接耦合第三方插件内部脚本（{dst_path}），应经由适配器槽位装配。")
        return (True, "")

    return (True, "")


def _is_abi_type_allowed(type_expr: str, contract_classes: set[str]) -> bool:
    """递归校验 GDScript 类型注解是否满足 ClassDB + Variant 最小公分母 ABI。"""
    expr = type_expr.strip()
    if not expr:
        return False
    if expr in _ABI_ALLOWED_PRIMITIVES or expr in contract_classes:
        return True
    m_arr = re.match(r"^Array\[(.+)\]$", expr)
    if m_arr:
        return _is_abi_type_allowed(m_arr.group(1), contract_classes)
    m_dict = re.match(r"^Dictionary\[([^,]+),(.+)\]$", expr)
    if m_dict:
        return _is_abi_type_allowed(m_dict.group(1), contract_classes) and _is_abi_type_allowed(
            m_dict.group(2), contract_classes
        )
    return False


def _split_params(param_str: str) -> list[str]:
    """按顶层逗号拆分参数列表（兼容泛型类型中的逗号）。"""
    parts: list[str] = []
    depth = 0
    buf: list[str] = []
    for ch in param_str:
        if ch in "([":
            depth += 1
        elif ch in ")]":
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


def _check_contract_abi(rel_path: str, stripped_text: str, contract_classes: set[str]) -> list[Finding]:
    """校验 L0 contracts/ 下文件的 ClassDB + Variant ABI 契约（ARCH-003）。"""
    findings: list[Finding] = []
    has_extends = False

    for lineno, line in iter_lines_numbered(stripped_text):
        if not line.strip():
            continue
        indent = len(line) - len(line.lstrip(" \t"))
        if indent > 0:
            continue
        code = line.strip()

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
                    hint="请将 DTO 拆为独立 .gd 文件并声明 class_name 继承 RefCounted 或 Resource，以保证跨语言绑定可见。",
                )
            )
            continue

        m_func = _FUNC_DEF_RE.match(code)
        if m_func:
            fn_name, raw_params, raw_ret = m_func.group(1), m_func.group(2), m_func.group(3)
            if fn_name.startswith("_"):
                continue
            if not raw_ret or not raw_ret.strip():
                findings.append(
                    Finding(
                        "ARCH-003",
                        "error",
                        rel_path,
                        lineno,
                        f"公开契约方法 `{fn_name}` 必须显式声明返回类型（如 `-> void` 或 `-> Error`）。",
                    )
                )
            elif not _is_abi_type_allowed(raw_ret, contract_classes):
                findings.append(
                    Finding(
                        "ARCH-003",
                        "error",
                        rel_path,
                        lineno,
                        f"公开契约方法 `{fn_name}` 返回类型 `{raw_ret.strip()}` 超出 ClassDB + Variant ABI 允许集合。",
                    )
                )

            for param in _split_params(raw_params):
                # 剔除默认值部分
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
                if not _is_abi_type_allowed(ptype, contract_classes):
                    findings.append(
                        Finding(
                            "ARCH-003",
                            "error",
                            rel_path,
                            lineno,
                            f"公开契约方法 `{fn_name}` 参数 `{pname}: {ptype}` 超出 ClassDB + Variant ABI 允许集合。",
                        )
                    )
            continue

        m_sig = _SIGNAL_DEF_RE.match(code)
        if m_sig:
            sig_name, raw_params = m_sig.group(1), m_sig.group(2) or ""
            for param in _split_params(raw_params):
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
                if not _is_abi_type_allowed(ptype, contract_classes):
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

        m_var = _VAR_DEF_RE.match(code)
        if m_var:
            vname, vtype = m_var.group(1), m_var.group(2)
            if vname.startswith("_"):
                continue
            if not vtype or not vtype.strip():
                findings.append(
                    Finding(
                        "ARCH-003",
                        "error",
                        rel_path,
                        lineno,
                        f"公开契约属性 `{vname}` 必须声明显式静态类型。",
                    )
                )
            elif not _is_abi_type_allowed(vtype, contract_classes):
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
            Finding(
                "ARCH-003",
                "error",
                rel_path,
                1,
                "contracts/ 契约脚本必须显式声明 `extends RefCounted` 或 `extends Resource`。",
            )
        )

    return findings


def run_arch_contract_checks(root: Path, rel_files: list[str]) -> list[Finding]:
    """执行全仓 ARCH-001 ~ ARCH-004 检查。"""
    findings: list[Finding] = []
    gd_files = [rel for rel in rel_files if rel.endswith(".gd") and not rel.startswith("tests/fixtures/")]

    # 第一遍：收集全局 class_name 与层归属索引
    class_index: dict[str, tuple[str, str, str]] = {}
    contract_classes: set[str] = set()
    gd_contents: dict[str, str] = {}
    gd_no_comments: dict[str, str] = {}
    gd_stripped: dict[str, str] = {}

    for rel in gd_files:
        text = (root / rel).read_text(encoding="utf-8", errors="replace")
        gd_contents[rel] = text
        no_comments = strip_gdscript_comments_and_strings(text, keep_strings=True)
        stripped = strip_gdscript_comments_and_strings(text, keep_strings=False)
        gd_no_comments[rel] = no_comments
        gd_stripped[rel] = stripped

        layer, mod = classify_layer(rel)
        for _, line in iter_lines_numbered(stripped):
            m_cn = _CLASS_NAME_RE.match(line)
            if m_cn:
                cname = m_cn.group(1)
                class_index[cname] = (layer, mod, rel)
                if layer == "L0_CONTRACTS":
                    contract_classes.add(cname)

    # 预编译类引用正则（仅针对位于五层与第三方 addons/ 的注册类）
    indexed_class_res: list[tuple[str, re.Pattern[str], tuple[str, str, str]]] = [
        (cname, re.compile(rf"\b{re.escape(cname)}\b"), info)
        for cname, info in class_index.items()
        if info[0] != "OTHER"
    ]

    # 第二遍：逐文件校验 ARCH-001 / ARCH-002 / ARCH-003
    for rel in gd_files:
        src_layer, src_mod = classify_layer(rel)
        if src_layer in ("OTHER", "THIRD_PARTY"):
            continue

        no_comments = gd_no_comments[rel]
        stripped = gd_stripped[rel]

        # ARCH-001a: res:// 显式脚本/资源依赖检查
        for lineno, line in iter_lines_numbered(no_comments):
            for m in _RES_PATH_RE.finditer(line):
                res_uri = m.group(1)
                dst_rel = res_uri[len("res://") :]
                if dst_rel == rel:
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
                            hint="请遵循 ARCHITECTURE.md 五层单向依赖矩阵与第三方隔离规则。",
                        )
                    )

        # ARCH-001b: class_name 隐式跨层引用检查
        for lineno, line in iter_lines_numbered(stripped):
            if _CLASS_NAME_RE.match(line):
                continue
            for cname, cre, (d_layer, d_mod, d_path) in indexed_class_res:
                if d_path == rel:
                    continue
                if cre.search(line):
                    ok, reason = _is_dependency_allowed((src_layer, src_mod), (d_layer, d_mod), d_path)
                    if not ok:
                        findings.append(
                            Finding(
                                "ARCH-001",
                                "error",
                                rel,
                                lineno,
                                f"通过全局类名 `{cname}` 越界引用：{reason}",
                                hint="请改经 L0 契约接口（engine/contracts/）或扩展原语解耦。",
                            )
                        )

        # ARCH-002: 零维度核心铁律（L0 / L1 / L2 严禁触碰 2D/3D/UI 节点）
        if src_layer in ("L0_KERNEL", "L0_CONTRACTS", "L1_CORE", "L2_SERVICES"):
            for lineno, line in iter_lines_numbered(stripped):
                m_dim = _ZERO_DIM_RE.search(line)
                if m_dim:
                    findings.append(
                        Finding(
                            "ARCH-002",
                            "error",
                            rel,
                            lineno,
                            f"零维度层（{src_layer}）严禁引用空间或具体 UI 节点类型 `{m_dim.group(1)}`。",
                            hint="请将 2D/3D/UI 逻辑下沉至 Layer 3 模块或通过 L0 ImplSlot/契约抽象隔离。",
                        )
                    )

        # ARCH-003: contracts/ 最小公分母 ABI 检查
        if src_layer == "L0_CONTRACTS":
            findings.extend(_check_contract_abi(rel, stripped, contract_classes))

    # ARCH-004: 悬空 res:// 路径扫描
    res_scan_exts = (".gd", ".tscn", ".tres")
    for rel in rel_files:
        if rel.startswith("tests/fixtures/"):
            continue
        if rel.startswith("addons/") and not rel.startswith("addons/starweave/"):
            continue
        if rel != "project.godot" and not rel.endswith(res_scan_exts):
            continue

        if rel in gd_no_comments:
            scan_text = gd_no_comments[rel]
        else:
            raw_text = (root / rel).read_text(encoding="utf-8", errors="replace")
            # .tscn / .tres / project.godot 跳过 ';' 注释行
            scan_text = "\n".join(
                "" if line.lstrip().startswith(";") else line for line in raw_text.splitlines()
            )

        for lineno, line in iter_lines_numbered(scan_text):
            for m in _RES_PATH_RE.finditer(line):
                res_uri = m.group(1)
                if res_uri.endswith("/"):
                    # 带尾斜杠的 res:// 字面量为目录前缀匹配，跳过文件存在性检查
                    continue
                target_rel = res_uri[len("res://") :]
                if not target_rel or "%" in target_rel or "{" in target_rel or "*" in target_rel:
                    continue
                target_path = root / target_rel
                if not target_path.exists():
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

    return findings
