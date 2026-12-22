# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""规则组 E（ANTI-001 ~ ANTI-008）：8 条 Godot/UT 反模式静态黑名单（依 ADR-0002 零行内豁免）。"""

from __future__ import annotations

import re
from pathlib import Path

from .common import Finding, iter_lines_numbered, strip_gdscript_comments_and_strings

_FUNC_HEADER_RE = re.compile(r"^\s*(?:static\s+)?func\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(")
_SETTER_BIND_RE = re.compile(r"\bset\s*=\s*([A-Za-z_][A-Za-z0-9_]*)")
_INLINE_SETTER_RE = re.compile(r"^\s*set\s*\([^)]*\)\s*:")
_AWAIT_RE = re.compile(r"\bawait\b")
_CREATE_TIMER_RE = re.compile(r"\bcreate_timer\s*\(\s*([0-9]*\.?[0-9]+)\b")
_GET_NODES_IN_GROUP_RE = re.compile(r"\bget_nodes_in_group\s*\(")
_GET_FPS_RE = re.compile(r"\bEngine\.get_frames_per_second\s*\(")
_MOVE_AND_SLIDE_RE = re.compile(r"\bmove_and_slide\s*\(")
_HURTBOX_NAME_MATCH_RE = re.compile(
    r"(?i)(?:(?:\.|\b)name(?:\.to_lower\(\))?\s*(?:==|!=)\s*[\"'][^\"']*hurt_?box[^\"']*[\"']"
    r"|[\"'][^\"']*hurt_?box[^\"']*[\"']\s+in\s+[^\n]*(?:\.|\b)name\b"
    r"|(?:\.|\b)name(?:\.to_lower\(\))?\.(?:contains|begins_with|ends_with)\(\s*[\"'][^\"']*hurt_?box[^\"']*[\"']\s*\))"
)
_POINT_LIGHT_2D_RE = re.compile(r"\bPointLight2D\b")
_ARENA_CLIP_CONTEXT_RE = re.compile(r"(?i)\b(?:arena|battle|clip|mask|light_mode_mask|blend_mode)\b")
_COLLISION_SHAPE_VAR_RE = re.compile(r"\bvar\s+([A-Za-z_][A-Za-z0-9_]*)\s*:\s*CollisionShape2D\b")
_SCALE_ASSIGN_RE = re.compile(r"(?<![A-Za-z0-9_])([A-Za-z_$][A-Za-z0-9_$/]*)\.scale(?:\.[xy])?\s*(?:[+\-*/]?=)")


def _indent_level(line: str) -> int:
    # 将 Tab 折算为 4 空格，保证缩进层级比较稳定
    expanded = line.expandtabs(4)
    return len(expanded) - len(expanded.lstrip(" "))


def _is_antipattern_target(rel: str) -> bool:
    return (rel.startswith("addons/starweave/") or rel.startswith("samples/")) and (
        rel.endswith(".gd") or rel.endswith(".tscn")
    )


def _check_gd_antipatterns(rel_path: str, raw_text: str) -> list[Finding]:
    findings: list[Finding] = []
    no_comments = strip_gdscript_comments_and_strings(raw_text, keep_strings=True)
    stripped = strip_gdscript_comments_and_strings(raw_text, keep_strings=False)

    stripped_lines = stripped.splitlines()
    no_comment_lines = no_comments.splitlines()

    # 收集通过 `set = _set_foo` 绑定的具名 setter，以及显式声明为 CollisionShape2D 的变量名
    named_setters: set[str] = set()
    collision_shape_vars: set[str] = set()
    for line in stripped_lines:
        for m in _SETTER_BIND_RE.finditer(line):
            named_setters.add(m.group(1))
        for m in _COLLISION_SHAPE_VAR_RE.finditer(line):
            collision_shape_vars.add(m.group(1))

    current_func: str | None = None
    current_func_indent: int = -1
    in_inline_setter = False
    inline_setter_indent = -1

    is_battle_file = "battle" in rel_path.lower() or "arena" in rel_path.lower()
    has_arena_context = is_battle_file or bool(_ARENA_CLIP_CONTEXT_RE.search(stripped))

    for idx, line in enumerate(stripped_lines):
        lineno = idx + 1
        code = line.strip()
        raw_no_comment = no_comment_lines[idx] if idx < len(no_comment_lines) else ""

        if code:
            indent = _indent_level(line)
            if in_inline_setter and indent <= inline_setter_indent:
                in_inline_setter = False
                inline_setter_indent = -1
            if current_func is not None and indent <= current_func_indent:
                current_func = None
                current_func_indent = -1

            m_func = _FUNC_HEADER_RE.match(line)
            if m_func:
                current_func = m_func.group(1)
                current_func_indent = indent
                in_inline_setter = False
                inline_setter_indent = -1
            elif _INLINE_SETTER_RE.match(line):
                in_inline_setter = True
                inline_setter_indent = indent

        # ANTI-001: setter 内部使用 await
        if _AWAIT_RE.search(line) and (in_inline_setter or (current_func is not None and current_func in named_setters)):
            findings.append(
                Finding(
                    "ANTI-001",
                    "error",
                    rel_path,
                    lineno,
                    "禁止在属性 setter 内部使用 await。",
                    hint="请保持 setter 同步无副作用，将异步逻辑拆入显式方法或状态机步骤。",
                )
            )

        # ANTI-002: 极短魔数 create_timer 防输入穿透
        for m_timer in _CREATE_TIMER_RE.finditer(line):
            try:
                sec = float(m_timer.group(1))
            except ValueError:
                continue
            if 0.0 <= sec <= 0.05:
                findings.append(
                    Finding(
                        "ANTI-002",
                        "error",
                        rel_path,
                        lineno,
                        f"禁止使用极短魔数延迟 create_timer({m_timer.group(1)}) 防输入穿透。",
                        hint="请使用 service.ui_input 的 UIStack 焦点栈配合 _unhandled_input 与 set_input_as_handled()。",
                    )
                )

        # ANTI-003: get_nodes_in_group 全局组查找
        if _GET_NODES_IN_GROUP_RE.search(line):
            findings.append(
                Finding(
                    "ANTI-003",
                    "error",
                    rel_path,
                    lineno,
                    "禁止使用 get_nodes_in_group() 进行全局组查找。",
                    hint="请通过 EngineHost 或 BattleContext 显式依赖注入所需对象。",
                )
            )

        # ANTI-004: Engine.get_frames_per_second() 参与计算
        if _GET_FPS_RE.search(line):
            findings.append(
                Finding(
                    "ANTI-004",
                    "error",
                    rel_path,
                    lineno,
                    "禁止使用 Engine.get_frames_per_second() 参与逻辑或物理计算。",
                    hint="请严格基于 _physics_process(delta) 固定步长计算运动。",
                )
            )

        # ANTI-005: _process() 内调用 move_and_slide()
        if current_func == "_process" and _MOVE_AND_SLIDE_RE.search(line):
            findings.append(
                Finding(
                    "ANTI-005",
                    "error",
                    rel_path,
                    lineno,
                    "禁止在 _process() 中调用 move_and_slide()。",
                    hint="请移入 _physics_process(delta) 以保证确定性物理移动与碰撞。",
                )
            )

        # ANTI-006: 用节点名字符串匹配判断 hurtbox
        if _HURTBOX_NAME_MATCH_RE.search(raw_no_comment):
            findings.append(
                Finding(
                    "ANTI-006",
                    "error",
                    rel_path,
                    lineno,
                    "禁止通过节点名称字符串匹配判断 hurtbox。",
                    hint="请使用强类型 BattleHurtBox 类（如 `area is BattleHurtBox`）进行判定。",
                )
            )

        # ANTI-007: 使用 PointLight2D 作为战斗框裁切遮罩
        if _POINT_LIGHT_2D_RE.search(line) and has_arena_context:
            findings.append(
                Finding(
                    "ANTI-007",
                    "error",
                    rel_path,
                    lineno,
                    "禁止使用 PointLight2D 作为战斗框裁切遮罩。",
                    hint="请使用 ClipChildren 或自定义 Shader 实现战斗框裁切。",
                )
            )

        # ANTI-008: 帧回调中缩放 CollisionShape2D
        if current_func in ("_process", "_physics_process"):
            for m_sc in _SCALE_ASSIGN_RE.finditer(line):
                target = m_sc.group(1)
                low = target.lower()
                if (
                    target in collision_shape_vars
                    or "collisionshape" in low
                    or "collision_shape" in low
                    or "hitbox_shape" in low
                ):
                    findings.append(
                        Finding(
                            "ANTI-008",
                            "error",
                            rel_path,
                            lineno,
                            f"禁止在 {current_func}() 中每帧缩放碰撞体 `{target}.scale`。",
                            hint="请直接改写 Shape2D 几何尺寸或重建战斗框边墙碰撞体。",
                        )
                    )

    return findings


def _check_tscn_antipatterns(rel_path: str, raw_text: str) -> list[Finding]:
    findings: list[Finding] = []
    is_battle_scene = "battle" in rel_path.lower() or "arena" in rel_path.lower()
    if not is_battle_scene:
        return findings

    for lineno, line in iter_lines_numbered(raw_text):
        if 'type="PointLight2D"' in line:
            findings.append(
                Finding(
                    "ANTI-007",
                    "error",
                    rel_path,
                    lineno,
                    "战斗/战斗框场景中禁止使用 PointLight2D 作为裁切遮罩。",
                    hint="请使用 ClipChildren 或 Shader 裁切方案。",
                )
            )
    return findings


def run_antipattern_checks(root: Path, rel_files: list[str]) -> list[Finding]:
    """执行全仓 ANTI-001 ~ ANTI-008 检查。"""
    findings: list[Finding] = []
    for rel in rel_files:
        if not _is_antipattern_target(rel):
            continue
        raw = (root / rel).read_text(encoding="utf-8", errors="replace")
        if rel.endswith(".gd"):
            findings.extend(_check_gd_antipatterns(rel, raw))
        elif rel.endswith(".tscn"):
            findings.extend(_check_tscn_antipatterns(rel, raw))
    return findings
