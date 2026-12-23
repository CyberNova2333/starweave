# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""规则组 E（ANTI-001 ~ ANTI-008）：8 条 Godot/UT 反模式静态黑名单（依 ADR-0002 零行内豁免）。"""

from __future__ import annotations

import re
from pathlib import Path

from .common import (
    Finding,
    RepoScanContext,
    decode_gdscript_string_inner,
    is_third_party_addon_file,
    iter_gdscript_string_literals,
    iter_lines_numbered,
    split_lf_lines,
    split_top_level_semicolons_aligned,
    strip_gdscript_lex,
)

_FUNC_HEADER_RE = re.compile(r"^\s*(?:static\s+)?func\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(")
_SETTER_BIND_RE = re.compile(r"\bset\s*=\s*([A-Za-z_][A-Za-z0-9_]*)")
_INLINE_SETTER_RE = re.compile(r"^\s*set\s*\([^)]*\)\s*:")
_VAR_INLINE_SETTER_RE = re.compile(
    r"^(?:static\s+)?var\s+[A-Za-z_][A-Za-z0-9_]*\b.*(?:[:;])\s*set\s*\([^)]*\)\s*:"
)
_AWAIT_RE = re.compile(r"\bawait\b")
_CREATE_TIMER_CALL_RE = re.compile(r"\bcreate_timer\s*\(")
_GD_NUM_LITERAL_RE = re.compile(r"^[+-]?(?:[0-9][0-9_]*(?:\.[0-9_]*)?|\.[0-9][0-9_]*)(?:[eE][+-]?[0-9][0-9_]*)?$")
_GET_NODES_IN_GROUP_RE = re.compile(r"\bget_nodes_in_group\s*\(")
_GET_FPS_RE = re.compile(r"\bEngine\.get_frames_per_second\s*\(")
_MOVE_AND_SLIDE_RE = re.compile(r"\bmove_and_slide\s*\(")
_HURTBOX_TOKEN_RE = re.compile(r"hurt_?box", re.IGNORECASE)
_HURTBOX_PLACEHOLDER = '"__SW_HURTBOX__"'
_HURTBOX_CLAUSE_SPLIT_RE = re.compile(r"\b(?:and|or)\b|&&|\|\||[,;]")
_NAME_ACCESS = r"(?:\.|\b)(?:name|get_name\s*\(\s*\))"
_NAME_NORM = r"(?:\.(?:to_lower|to_upper)\s*\(\s*\))?"
_NAME_END = rf"{_NAME_ACCESS}{_NAME_NORM}(?:\s*\)\s*{_NAME_NORM})*"
# 单操作数前缀禁止跨越 `"`（除 `""` 空占位）与运算符，数学保证在任意多占位符行上严格 O(L) 且不跨条件误报
_NAME_RHS_GAP = r'(?:""|[A-Za-z0-9_.$%()\[\]\s])*'
_HURTBOX_NAME_MATCH_RE = re.compile(
    rf"(?i)(?:{_NAME_END}\s*(?:==|!=)\s*{_HURTBOX_PLACEHOLDER}"
    rf"|{_HURTBOX_PLACEHOLDER}\s*(?:==|!=)\s*{_NAME_RHS_GAP}{_NAME_END}"
    rf"|{_HURTBOX_PLACEHOLDER}\s+in\s+{_NAME_RHS_GAP}{_NAME_END}"
    rf"|{_NAME_END}\.(?:containsn?|begins_with|ends_with|matchn?|findn?|nocasecmp_to)\(\s*{_HURTBOX_PLACEHOLDER}\s*\))"
)


def _matches_hurtbox_name_antipattern(raw_no_comment: str) -> bool:
    """将顶层字符串字面量替换为语义占位符并按逻辑子句线性匹配 ANTI-006（G9-05 & G10-03）。"""
    literals = iter_gdscript_string_literals(raw_no_comment)
    if not literals:
        return False
    out: list[str] = []
    last = 0
    has_hurtbox_lit = False
    for start, end, _, decoded in literals:
        out.append(raw_no_comment[last:start])
        if _HURTBOX_TOKEN_RE.search(decoded):
            out.append(_HURTBOX_PLACEHOLDER)
            has_hurtbox_lit = True
        else:
            out.append('""')
        last = end
    if not has_hurtbox_lit:
        return False
    out.append(raw_no_comment[last:])
    replaced = "".join(out)
    if "name" not in replaced.lower():
        return False
    for clause in _HURTBOX_CLAUSE_SPLIT_RE.split(replaced):
        if _HURTBOX_PLACEHOLDER in clause and "name" in clause.lower():
            if _HURTBOX_NAME_MATCH_RE.search(clause):
                return True
    return False


def _iter_create_timer_first_args(code: str) -> list[str]:
    """按平衡括号提取 `create_timer(...)` 的首个实参文本并剥离外层平衡冗余括号。"""
    args: list[str] = []
    n = len(code)
    for m in _CREATE_TIMER_CALL_RE.finditer(code):
        open_idx = m.end() - 1
        depth = 0
        arg_end = -1
        for pos in range(open_idx, n):
            ch = code[pos]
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
        expr = code[open_idx + 1 : arg_end].strip()
        while len(expr) >= 2 and expr[0] == "(" and expr[-1] == ")":
            # 仅当首尾括号成对匹配整个表达式时剥离，避免把 (0.01) * (100.0) 错剥
            inner_depth = 0
            wraps_all = True
            for i, c in enumerate(expr):
                if c == "(":
                    inner_depth += 1
                elif c == ")":
                    inner_depth -= 1
                    if inner_depth == 0 and i < len(expr) - 1:
                        wraps_all = False
                        break
            if wraps_all and inner_depth == 0:
                expr = expr[1:-1].strip()
            else:
                break
        if expr:
            args.append(expr)
    return args
_POINT_LIGHT_2D_RE = re.compile(r"\bPointLight2D\b")
_ARENA_CLIP_CONTEXT_RE = re.compile(r"(?i)\b(?:arena|battle|clip|mask|light_mode_mask|blend_mode)\b")
_COLLISION_SHAPE_VAR_RE = re.compile(r"\bvar\s+([A-Za-z_][A-Za-z0-9_]*)\s*:\s*CollisionShape2D\b")
_GD_QUOTED_NODE_LIT = (
    r'(?:[r&\^]?(?:"""[\s\S]*?"""'
    r"|\'\'\'[\s\S]*?\'\'\'"
    r'|"(?:\\[\s\S]|[^"\\])*"'
    r"|\'(?:\\[\s\S]|[^\'\\])*\'))"
)
_SCALE_TARGET_RE = re.compile(
    r"(?<![A-Za-z0-9_])"
    rf"((?:[$%]\s*(?:{_GD_QUOTED_NODE_LIT}|[A-Za-z_][A-Za-z0-9_/]*))|(?:get_node(?:_or_null)?\s*\(\s*{_GD_QUOTED_NODE_LIT}\s*\))|[A-Za-z_][A-Za-z0-9_]*)"
    r"(?:\.(?:global_)?scale(?:\.[xy])?\s*(?:[+\-*/]?=)|\.(?:set_(?:global_)?scale|apply_scale)\s*\()"
)


def _decode_quoted_gd_fragment(rest: str) -> str:
    s = rest.strip()
    is_raw = False
    if len(s) >= 2 and s[0] in ("r", "&", "^") and s[1] in ('"', "'"):
        is_raw = s[0] == "r"
        s = s[1:]
    if len(s) >= 6 and s[:3] in ('"""', "'''") and s.endswith(s[:3]):
        return decode_gdscript_string_inner(s[3:-3], is_raw=is_raw)
    if len(s) >= 2 and s[0] in ('"', "'") and s[-1] == s[0]:
        return decode_gdscript_string_inner(s[1:-1], is_raw=is_raw)
    return s


def _decode_node_target_label(raw_target: str) -> str:
    t = raw_target.strip()
    if len(t) >= 2 and t[0] in ("$", "%"):
        return _decode_quoted_gd_fragment(t[1:])
    if t.startswith("get_node"):
        open_p = t.find("(")
        close_p = t.rfind(")")
        if open_p != -1 and close_p > open_p:
            return _decode_quoted_gd_fragment(t[open_p + 1 : close_p])
    return t


def _strip_leading_annotations(code: str) -> str:
    s = code.lstrip()
    while s.startswith("@"):
        m = re.match(r"^@[A-Za-z_][A-Za-z0-9_]*", s)
        if not m:
            break
        pos = m.end()
        while pos < len(s) and s[pos].isspace():
            pos += 1
        if pos < len(s) and s[pos] == "(":
            depth = 0
            closed = False
            for idx in range(pos, len(s)):
                if s[idx] == "(":
                    depth += 1
                elif s[idx] == ")":
                    depth -= 1
                    if depth == 0:
                        pos = idx + 1
                        closed = True
                        break
            if not closed:
                break
        s = s[pos:].lstrip()
    return s


def _indent_level(line: str) -> int:
    expanded = line.expandtabs(4)
    return len(expanded) - len(expanded.lstrip(" "))


def _is_antipattern_target(rel: str) -> bool:
    if is_third_party_addon_file(rel):
        return False
    return (rel.startswith("addons/") or rel.startswith("samples/")) and (
        rel.endswith(".gd") or rel.endswith(".tscn")
    )


def _iter_gd_logical_statements(
    no_comments: str,
    stripped: str,
    in_string_after_line: list[bool] | None = None,
) -> list[tuple[int, int, int, str, str]]:
    """合并反斜杠续行、跨行字符串与未闭合 ()[]{} 括号表达式并按顶层 `;` 对齐拆句。

    返回 `(首行号, 首行缩进, 同行分号子句序号, stripped子句, no_comments子句)`。
    """
    stripped_lines = split_lf_lines(stripped)
    no_comment_lines = split_lf_lines(no_comments)
    stmts: list[tuple[int, int, int, str, str]] = []
    i = 0
    n = len(stripped_lines)
    while i < n:
        raw_s = stripped_lines[i]
        in_str = bool(in_string_after_line is not None and i < len(in_string_after_line) and in_string_after_line[i])
        if not raw_s.strip() and not in_str:
            i += 1
            continue
        start_lineno = i + 1
        first_indent = _indent_level(raw_s)
        raw_nc = no_comment_lines[i] if i < len(no_comment_lines) else raw_s

        cont = raw_s.rstrip().endswith("\\")
        if cont:
            bs_idx = raw_s.rfind("\\")
            seg_s = raw_s[:bs_idx]
            seg_nc = raw_nc[:bs_idx] if len(raw_nc) == len(raw_s) else raw_nc.rstrip()[:-1]
        else:
            seg_s = raw_s
            seg_nc = raw_nc

        buf_s = seg_s
        buf_nc = seg_nc
        depth = (
            seg_s.count("(")
            + seg_s.count("[")
            + seg_s.count("{")
            - seg_s.count(")")
            - seg_s.count("]")
            - seg_s.count("}")
        )
        while (depth > 0 or cont or in_str) and i + 1 < n:
            prev_in_str = in_str
            i += 1
            nxt_s = stripped_lines[i]
            nxt_nc = no_comment_lines[i] if i < len(no_comment_lines) else nxt_s
            in_str = bool(in_string_after_line is not None and i < len(in_string_after_line) and in_string_after_line[i])
            cont = nxt_s.rstrip().endswith("\\")
            if cont:
                bs_idx = nxt_s.rfind("\\")
                part_s = nxt_s[:bs_idx]
                part_nc = nxt_nc[:bs_idx] if len(nxt_nc) == len(nxt_s) else nxt_nc.rstrip()[:-1]
            else:
                part_s = nxt_s
                part_nc = nxt_nc
            # G8-03: 跨行字符串内部保留真实 `\n` 拼接（与 `buf_s`/`buf_nc` 严格等长），使 `\<newline>` 正确解码无缝拼接
            sep = "\n" if prev_in_str else " "
            buf_s += sep + part_s
            buf_nc += sep + part_nc
            depth += (
                part_s.count("(")
                + part_s.count("[")
                + part_s.count("{")
                - part_s.count(")")
                - part_s.count("]")
                - part_s.count("}")
            )

        for part_idx, (s_part, nc_part) in enumerate(split_top_level_semicolons_aligned(buf_s, buf_nc)):
            stmts.append((start_lineno, first_indent, part_idx, s_part, nc_part))
        i += 1
    return stmts


def _check_gd_antipatterns(
    rel_path: str,
    no_comments: str,
    stripped: str,
    in_string_after_line: list[bool] | None = None,
) -> list[Finding]:
    findings: list[Finding] = []
    logical_stmts = _iter_gd_logical_statements(no_comments, stripped, in_string_after_line)

    named_setters: set[str] = set()
    collision_shape_vars: set[str] = set()
    for _, _, _, stmt_s, _ in logical_stmts:
        for m in _SETTER_BIND_RE.finditer(stmt_s):
            named_setters.add(m.group(1))
        for m in _COLLISION_SHAPE_VAR_RE.finditer(stmt_s):
            collision_shape_vars.add(m.group(1))

    # 基于缩进维护嵌套作用域栈 `(indent, kind, name)`，免疫具名 Lambda (`func _reset(): pass`) 覆写清空外层作用域
    scope_stack: list[tuple[int, str, str | None]] = []

    is_battle_file = "battle" in rel_path.lower() or "arena" in rel_path.lower()
    has_arena_context = is_battle_file or bool(_ARENA_CLIP_CONTEXT_RE.search(stripped))

    for lineno, indent, part_idx, code, raw_no_comment in logical_stmts:
        # 仅在每个新逻辑行首子句（part_idx == 0）按缩进弹栈，保留单行 `func ...: a; b` 同行子句上下文
        if part_idx == 0:
            while scope_stack and scope_stack[-1][0] >= indent:
                scope_stack.pop()

        unannotated = _strip_leading_annotations(code)
        m_func = _FUNC_HEADER_RE.match(unannotated)
        if m_func:
            scope_stack.append((indent, "func", m_func.group(1)))
        elif _INLINE_SETTER_RE.match(unannotated) or _VAR_INLINE_SETTER_RE.match(unannotated):
            scope_stack.append((indent, "inline_setter", None))

        in_setter_scope = any(
            kind == "inline_setter" or (kind == "func" and name in named_setters)
            for _, kind, name in scope_stack
        )
        in_process_scope = any(kind == "func" and name == "_process" for _, kind, name in scope_stack)
        frame_cb_name: str | None = None
        for _, kind, name in reversed(scope_stack):
            if kind == "func" and name in ("_process", "_physics_process"):
                frame_cb_name = name
                break

        # ANTI-001: setter 内部使用 await
        if _AWAIT_RE.search(code) and in_setter_scope:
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

        # ANTI-002: 极短魔数 create_timer（支持下划线数字、科学计数法与冗余括号，免疫 0.01 * 100.0 误报）
        for raw_arg in _iter_create_timer_first_args(code):
            if not _GD_NUM_LITERAL_RE.match(raw_arg):
                continue
            try:
                sec = float(raw_arg.replace("_", ""))
            except ValueError:
                continue
            if 0.0 <= sec <= 0.05:
                findings.append(
                    Finding(
                        "ANTI-002",
                        "error",
                        rel_path,
                        lineno,
                        f"禁止使用极短魔数延迟 create_timer({raw_arg}) 防输入穿透。",
                        hint="请使用 service.ui_input 的 UIStack 焦点栈配合 _unhandled_input 与 set_input_as_handled()。",
                    )
                )

        # ANTI-003: get_nodes_in_group 全局组查找
        if _GET_NODES_IN_GROUP_RE.search(code):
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
        if _GET_FPS_RE.search(code):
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
        if in_process_scope and _MOVE_AND_SLIDE_RE.search(code):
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

        # ANTI-006: 用节点名字符串/StringName 匹配判断 hurtbox（按顶层字符串字面量词法替换，防转义绕过且防说明字符串误报）
        if _matches_hurtbox_name_antipattern(raw_no_comment):
            findings.append(
                Finding(
                    "ANTI-006",
                    "error",
                    rel_path,
                    lineno,
                    "禁止通过节点名称字符串/StringName 匹配判断 hurtbox。",
                    hint="请使用强类型 BattleHurtBox 类（如 `area is BattleHurtBox`）进行判定。",
                )
            )

        # ANTI-007: 使用 PointLight2D 作为战斗框裁切遮罩
        if _POINT_LIGHT_2D_RE.search(code) and has_arena_context:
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

        # ANTI-008: 帧回调中缩放 CollisionShape2D（支持 $"..." / %"..." 引号节点路径、\u 转义与 set_scale()）
        if frame_cb_name is not None:
            can_check_offset = len(raw_no_comment) == len(code)
            for m_sc in _SCALE_TARGET_RE.finditer(raw_no_comment):
                if can_check_offset and code[m_sc.start()] == " ":
                    continue
                raw_target = m_sc.group(1)
                decoded_target = _decode_node_target_label(raw_target)
                low = decoded_target.lower()
                if (
                    raw_target in collision_shape_vars
                    or decoded_target in collision_shape_vars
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
                            f"禁止在 {frame_cb_name}() 中每帧缩放碰撞体 `{raw_target}`。",
                            hint="请直接改写 Shape2D 几何尺寸或重建战斗框边墙碰撞体。",
                        )
                    )

    return findings


def _check_tscn_antipatterns(rel_path: str, raw_text: str) -> list[Finding]:
    findings: list[Finding] = []
    if "battle" not in rel_path.lower() and "arena" not in rel_path.lower():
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


def run_antipattern_checks(
    root: Path,
    rel_files: list[str],
    ctx: RepoScanContext | None = None,
) -> list[Finding]:
    """执行全仓 ANTI-001 ~ ANTI-008 检查（复用共享词法缓存）。"""
    findings: list[Finding] = []
    for rel in rel_files:
        if not _is_antipattern_target(rel):
            continue
        if rel.endswith(".gd"):
            if ctx is not None:
                no_comments, stripped, in_str_mask = ctx.get_gd_lexed_full(rel)
            else:
                no_comments, stripped, in_str_mask = strip_gdscript_lex((root / rel).read_text(encoding="utf-8", errors="replace"))
            findings.extend(_check_gd_antipatterns(rel, no_comments, stripped, in_str_mask))
        elif rel.endswith(".tscn"):
            raw = ctx.read_text(rel) if ctx is not None else (root / rel).read_text(encoding="utf-8", errors="replace")
            findings.extend(_check_tscn_antipatterns(rel, raw))
    return findings
