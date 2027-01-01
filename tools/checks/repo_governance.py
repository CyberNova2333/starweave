# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""规则组 B（GOV-001 ~ GOV-006）：仓库标准 v1.0.0、双语 README（防目录穿越）与抗绕过 GitHub Actions 校验。"""

from __future__ import annotations

import json
import re
from pathlib import Path

from .common import (
    EXPECTED_LICENSE,
    EXPECTED_REPOSITORY,
    EXPECTED_REPOSITORY_URL,
    EXPECTED_SLUG,
    Finding,
    RepoScanContext,
    split_lf_lines,
)

_PINNED_SHA_USES_RE = re.compile(r"^([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+)*)@([0-9a-f]{40})$")
_DOCS_SNAPSHOT_WORKFLOW_PATH = ".github/workflows/docs-pages.yml"
_WEB_PREVIEW_WORKFLOW_PATH = ".github/workflows/web_preview.yml"
_DOCS_SNAPSHOT_CALL_RE = re.compile(
    r"^CyberNova2333/cybernova-docs/\.github/workflows/build-snapshot\.yml@[0-9a-f]{40}$"
)
_DOCKER_SHA256_RE = re.compile(r"^docker://[^\s@]+@sha256:[0-9a-f]{64}$")
_TOPIC_RE = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
_WORKFLOW_PATH_RE = re.compile(r"^\.github/workflows/[A-Za-z0-9._-]+\.ya?ml$")
_REPO_STANDARD_REQUIRED_KEYS = frozenset(
    {
        "schemaVersion",
        "repository",
        "visibility",
        "category",
        "description",
        "topics",
        "homepage",
        "license",
        "readme",
        "docsSite",
        "workflows",
    }
)
_ALLOWED_CATEGORIES = frozenset(
    {"app", "framework", "spec", "plugin", "library", "docs", "infra", "template", "profile"}
)
_AI_NAME_KEYWORDS = (
    "antigravity",
    "gemini",
    "claude",
    "chatgpt",
    "openai",
    "copilot",
    "dependabot",
    "renovate",
    "bot",
    "agent",
    "llm",
)
_FORBIDDEN_JOB_NAME_CHARS = ("、", ",", "，", ";", "；", "/", "|", "&", "·")
_CONNECTOR_RE = re.compile(r"[和及与并]")
_CJK_RE = re.compile(r"[\u4e00-\u9fff]")
_BLOCK_SCALAR_RE = re.compile(r"^[|>](?:\d+[+-]?|[+-]?\d*)$")


_YAML_SIMPLE_ESCAPES = {
    "\\": "\\",
    '"': '"',
    "/": "/",
    "0": "\0",
    "a": "\a",
    "b": "\b",
    "t": "\t",
    "\t": "\t",
    "n": "\n",
    "v": "\v",
    "f": "\f",
    "r": "\r",
    "e": "\x1b",
    " ": " ",
    "_": "\u00a0",
    "N": "\u0085",
    "L": "\u2028",
    "P": "\u2029",
}
_YAML_NODE_REF_START_RE = re.compile(r"^(?:&|\*)[^\s,\[\]{}]+")
_FORBIDDEN_WORKFLOW_LINEBREAKS = ("\x0b", "\x0c", "\x1c", "\x1d", "\x1e", "\x85", "\u2028", "\u2029", "\ufeff")
_MAX_FLOW_PARSE_DEPTH = 32


def _starts_with_yaml_tag(text: str) -> bool:
    """严格 O(L) 检测字符串起始处是否为 YAML 标签（`!` / `!tag` / `!!str` / `!<uri>`），零正则回溯。"""
    n = len(text)
    if n == 0 or text[0] != "!":
        return False
    if n == 1:
        return True
    if text[1] == "<":
        gt = text.find(">", 2)
        if gt <= 2:
            return False
        end = gt + 1
        return end == n or text[end].isspace() or text[end] in (",", "]", "}")
    j = 1
    while j < n and not text[j].isspace() and text[j] not in ",[]{}":
        j += 1
    return j == n or text[j].isspace() or text[j] in (",", "]", "}")


def _scan_quoted_scalar_end(text: str, start: int) -> int:
    """从 `text[start]`（`"` 或 `'`）扫描同引号闭合位置；闭合则返回闭合引号索引，未闭合返回 -1。"""
    q = text[start]
    n = len(text)
    i = start + 1
    while i < n:
        ch = text[i]
        if q == '"' and ch == "\\":
            if i + 1 < n:
                i += 2
                continue
            return -1
        if q == "'" and ch == "'" and i + 1 < n and text[i + 1] == "'":
            i += 2
            continue
        if ch == q:
            return i
        i += 1
    return -1


def _is_yaml_seq_item(stripped: str) -> bool:
    """YAML 1.2 序列指示符 `-` 允许后接空格、Tab 或行尾。"""
    return stripped == "-" or (len(stripped) >= 2 and stripped[0] == "-" and stripped[1] in (" ", "\t"))


def _strip_leading_yaml_seq_dashes(stripped: str, line_indent: int) -> tuple[str, int, int, bool]:
    """循环剥离任意多层嵌套块序列前缀 `- - ...`，返回 `(剥离后内容, 内容列缩进, 最末 `-` 所在列, 含序列前缀)`。"""
    cur = stripped
    col = line_indent
    last_dash_col = line_indent
    had_dash = False
    while _is_yaml_seq_item(cur):
        had_dash = True
        last_dash_col = col
        after = cur[1:]
        trimmed = after.lstrip(" \t")
        col += 1 + (len(after) - len(trimmed))
        cur = trimmed
    return cur, col, last_dash_col, had_dash


def _is_explicit_yaml_key_or_colon(stripped: str) -> bool:
    """识别 YAML 1.2 显式映射键 `? ...` 或独立值冒号 `: ...`。"""
    return stripped in ("?", ":") or stripped.startswith(("? ", "?\t", ": ", ":\t"))


def _scan_yaml_flow_fragment(
    text: str,
    depth: int = 0,
    in_quote: str | None = None,
    at_node_start: bool = True,
    just_closed_json: bool = False,
    started_flow: bool = False,
) -> dict[str, object]:
    """严格 O(L) 单趟 YAML 1.2 流式词法状态机（G10-01 & G10-04）：
    显式维护 `(depth, in_quote, at_node_start, just_closed_json)`，
    仅在真正节点起点允许开启引号、锚点(&)、别名(*)、标签(!)、显式键(?/:)与合并键(<<:)，
    彻底杜绝普通标量 `a "` / `test-*.py` / `release-!beta` 触发假引号或误报。
    """
    out: list[str] = []
    n = len(text)
    i = 0
    scan_gt = 0
    scan_tok_end = 0
    ends_with_escaped_nl = False
    saw_tab = False
    saw_explicit_key = False
    saw_forbidden_token = False
    saw_trailing_after_close = False
    saw_negative_depth = False
    has_started = started_flow or depth > 0

    while i < n:
        ch = text[i]
        if in_quote is not None:
            if in_quote == '"' and ch == "\\":
                if i + 1 < n:
                    out.append(ch)
                    out.append(text[i + 1])
                    i += 2
                    continue
                ends_with_escaped_nl = True
                i += 1
                continue
            out.append(ch)
            if in_quote == "'" and ch == "'" and i + 1 < n and text[i + 1] == "'":
                out.append("'")
                i += 2
                continue
            if ch == in_quote:
                in_quote = None
                at_node_start = False
                just_closed_json = True
            i += 1
            continue

        if ch == "#" and (i == 0 or text[i - 1].isspace()):
            break

        if ch in (" ", "\t", "\r", "\n"):
            if ch == "\t":
                saw_tab = True
            out.append(ch)
            i += 1
            continue

        if has_started and depth == 0:
            saw_trailing_after_close = True

        if ch in "{[":
            depth += 1
            has_started = True
            at_node_start = True
            just_closed_json = False
            out.append(ch)
            i += 1
            continue
        if ch in "}]":
            depth -= 1
            if depth < 0:
                saw_negative_depth = True
            at_node_start = False
            just_closed_json = True
            out.append(ch)
            i += 1
            continue
        if ch == ",":
            at_node_start = True
            just_closed_json = False
            out.append(ch)
            i += 1
            continue

        if ch == ":":
            nxt_is_sep = i + 1 == n or text[i + 1] in (" ", "\t", ",", "]", "}")
            if at_node_start and nxt_is_sep:
                saw_explicit_key = True
                at_node_start = True
                just_closed_json = False
                out.append(ch)
                i += 1
                continue
            if just_closed_json or nxt_is_sep:
                at_node_start = True
                just_closed_json = False
                out.append(ch)
                i += 1
                continue
            at_node_start = False
            just_closed_json = False
            out.append(ch)
            i += 1
            continue

        if at_node_start:
            if ch in ('"', "'"):
                if i + 4 <= n and text[i : i + 4] in ('"<<"', "'<<'"):
                    j = i + 4
                    while j < n and text[j] in (" ", "\t"):
                        j += 1
                    if j < n and text[j] == ":":
                        saw_forbidden_token = True
                in_quote = ch
                at_node_start = False
                just_closed_json = False
                out.append(ch)
                i += 1
                continue

            if ch == "?" and (i + 1 == n or text[i + 1] in (" ", "\t", ",", "]", "}")):
                saw_explicit_key = True
                at_node_start = True
                just_closed_json = False
                out.append(ch)
                i += 1
                continue

            if ch in ("&", "*") and i + 1 < n and not text[i + 1].isspace() and text[i + 1] not in ",[]{}":
                saw_forbidden_token = True
                j = i + 1
                while j < n and not text[j].isspace() and text[j] not in ",[]{}":
                    j += 1
                out.append(text[i:j])
                at_node_start = ch == "&"
                just_closed_json = False
                i = j
                continue

            if ch == "!":
                if i + 1 < n and text[i + 1] == "<":
                    if scan_gt < i + 2:
                        scan_gt = i + 2
                    while scan_gt < n and text[scan_gt] != ">":
                        scan_gt += 1
                    if scan_gt < n and scan_gt > i + 2:
                        end = scan_gt + 1
                        if end == n or text[end].isspace() or text[end] in (",", "]", "}"):
                            saw_forbidden_token = True
                            out.append(text[i:end])
                            at_node_start = True
                            just_closed_json = False
                            i = end
                            continue
                else:
                    if scan_tok_end < i + 1:
                        scan_tok_end = i + 1
                        while (
                            scan_tok_end < n
                            and not text[scan_tok_end].isspace()
                            and text[scan_tok_end] not in ",[]{}"
                        ):
                            scan_tok_end += 1
                    if scan_tok_end == n or text[scan_tok_end].isspace() or text[scan_tok_end] in (",", "]", "}"):
                        saw_forbidden_token = True
                        out.append(text[i:scan_tok_end])
                        at_node_start = True
                        just_closed_json = False
                        i = scan_tok_end
                        continue

            if text[i : i + 2] == "<<":
                j = i + 2
                while j < n and text[j] in (" ", "\t"):
                    j += 1
                if j < n and text[j] == ":" and (j + 1 == n or text[j + 1] in (" ", "\t", ",", "]", "}")):
                    saw_forbidden_token = True

        at_node_start = False
        just_closed_json = False
        out.append(ch)
        i += 1

    return {
        "text": "".join(out).strip(),
        "depth": depth,
        "in_quote": in_quote,
        "at_node_start": at_node_start,
        "just_closed_json": just_closed_json,
        "started_flow": has_started,
        "ends_with_escaped_nl": ends_with_escaped_nl,
        "saw_tab": saw_tab,
        "saw_explicit_key": saw_explicit_key,
        "saw_forbidden_token": saw_forbidden_token,
        "saw_trailing_after_close": saw_trailing_after_close,
        "saw_negative_depth": saw_negative_depth,
    }


def _strip_yaml_inline_comment(value: str) -> str:
    """仅移除 YAML 行尾 `#` 注释，绝不剥离值本身的外层引号（严格遵循 YAML 1.2 节点起点语义）。"""
    s = value.lstrip(" \t")
    if not s:
        return ""
    if s[0] in ("{", "["):
        return str(_scan_yaml_flow_fragment(s)["text"])
    if s[0] in ('"', "'"):
        end_i = _scan_quoted_scalar_end(s, 0)
        if end_i == -1:
            return s.rstrip()
        tail = s[end_i + 1 :]
        for j, ch in enumerate(tail):
            if ch == "#" and (j == 0 or tail[j - 1].isspace()):
                return (s[: end_i + 1] + tail[:j]).strip()
        return s.strip()
    for i, ch in enumerate(s):
        if ch == "#" and (i == 0 or s[i - 1].isspace()):
            return s[:i].strip()
    return s.strip()


def _detect_unclosed_block_quote(stripped: str) -> str | None:
    """检测非流式块级 YAML 行（含任意多层嵌套 `- -` 序列项）是否开启跨行单/双引号标量。"""
    body, _, _, _ = _strip_leading_yaml_seq_dashes(stripped, 0)
    if not body or body.startswith("#"):
        return None
    if body[0] in ('"', "'"):
        end_i = _scan_quoted_scalar_end(body, 0)
        if end_i == -1:
            return body[0]
        rest = body[end_i + 1 :].lstrip(" \t")
        if rest.startswith(":"):
            val_part = rest[1:].lstrip(" \t")
            if val_part and val_part[0] in ('"', "'"):
                return val_part[0] if _scan_quoted_scalar_end(val_part, 0) == -1 else None
        return None
    kv = _split_yaml_key_value(body)
    if kv is not None:
        val_part = kv[1].lstrip(" \t")
        if val_part and val_part[0] in ('"', "'"):
            return val_part[0] if _scan_quoted_scalar_end(val_part, 0) == -1 else None
    return None


def _advance_block_quote_line(raw_line: str, quote_ch: str) -> tuple[str | None, str, bool]:
    """推进块级跨行引号标量的后续行；若在本行闭合，返回 `(None, 闭合后残余非注释文本, 闭合后是否含Tab)`。"""
    n = len(raw_line)
    i = 0
    while i < n:
        ch = raw_line[i]
        if quote_ch == '"' and ch == "\\":
            if i + 1 < n:
                i += 2
                continue
            return quote_ch, "", False
        if quote_ch == "'" and ch == "'" and i + 1 < n and raw_line[i + 1] == "'":
            i += 2
            continue
        if ch == quote_ch:
            tail = raw_line[i + 1 :]
            rem: list[str] = []
            saw_tab = False
            for j, tch in enumerate(tail):
                if tch == "#" and j > 0 and tail[j - 1] in (" ", "\t"):
                    break
                if tch == "\t":
                    saw_tab = True
                rem.append(tch)
            return None, "".join(rem).strip(), saw_tab
        i += 1
    return quote_ch, "", False


def _has_tab_before_comment(text: str) -> bool:
    for i, ch in enumerate(text):
        if ch == "#" and (i == 0 or text[i - 1].isspace()):
            return False
        if ch == "\t":
            return True
    return False


def _has_tab_in_yaml_value(val_fragment: str) -> bool:
    """在键值冒号后的值片段中检测非引号、非注释 Tab（区分流式集合、引号标量与普通标量）。"""
    i = 0
    n = len(val_fragment)
    while i < n and val_fragment[i] in (" ", "\t"):
        if val_fragment[i] == "\t":
            return True
        i += 1
    rest = val_fragment[i:]
    if not rest or rest.startswith("#"):
        return False
    if rest[0] in ("{", "["):
        return bool(_scan_yaml_flow_fragment(rest)["saw_tab"])
    if rest[0] in ('"', "'"):
        end_i = _scan_quoted_scalar_end(rest, 0)
        if end_i == -1:
            return False
        return _has_tab_before_comment(rest[end_i + 1 :])
    return _has_tab_before_comment(rest)


def _has_unquoted_structural_tab(raw_line: str) -> bool:
    """检测非块标量工作流结构行中引号外、注释前的 Tab（严格按 YAML 1.2 节点起点语义，免疫普通标量撇号/引号）。"""
    i = 0
    n = len(raw_line)
    while i < n and raw_line[i] in (" ", "\t"):
        if raw_line[i] == "\t":
            return True
        i += 1
    cur = raw_line[i:]
    while _is_yaml_seq_item(cur):
        after = cur[1:]
        j = 0
        while j < len(after) and after[j] in (" ", "\t"):
            if after[j] == "\t":
                return True
            j += 1
        cur = after[j:]
    if not cur or cur.startswith("#"):
        return False
    if cur[0] in ("{", "["):
        return bool(_scan_yaml_flow_fragment(cur)["saw_tab"])
    if cur[0] in ('"', "'"):
        end_i = _scan_quoted_scalar_end(cur, 0)
        if end_i == -1:
            return False
        after_q = cur[end_i + 1 :]
        j = 0
        while j < len(after_q) and after_q[j] in (" ", "\t"):
            if after_q[j] == "\t":
                return True
            j += 1
        if j < len(after_q) and after_q[j] == ":":
            return _has_tab_in_yaml_value(after_q[j + 1 :])
        return _has_tab_before_comment(after_q[j:])
    kv_pos = _find_plain_yaml_colon(cur)
    if kv_pos != -1:
        if "\t" in cur[:kv_pos]:
            return True
        return _has_tab_in_yaml_value(cur[kv_pos + 1 :])
    return _has_tab_before_comment(cur)


def _decode_yaml_double_quoted(inner: str) -> str:
    """按 YAML 1.2 规范解码双引号字符串转义（\\xNN / \\uNNNN / \\UNNNNNNNN / \\/ 等），杜绝转义混淆绕过。"""
    out: list[str] = []
    i = 0
    n = len(inner)
    while i < n:
        ch = inner[i]
        if ch == "\\" and i + 1 < n:
            nxt = inner[i + 1]
            if nxt in _YAML_SIMPLE_ESCAPES:
                out.append(_YAML_SIMPLE_ESCAPES[nxt])
                i += 2
                continue
            if nxt == "x" and i + 4 <= n:
                hex_part = inner[i + 2 : i + 4]
                if all(c in "0123456789abcdefABCDEF" for c in hex_part):
                    out.append(chr(int(hex_part, 16)))
                    i += 4
                    continue
            if nxt == "u" and i + 6 <= n:
                hex_part = inner[i + 2 : i + 6]
                if all(c in "0123456789abcdefABCDEF" for c in hex_part):
                    code = int(hex_part, 16)
                    if not (0xD800 <= code <= 0xDFFF):
                        out.append(chr(code))
                    i += 6
                    continue
            if nxt == "U" and i + 10 <= n:
                hex_part = inner[i + 2 : i + 10]
                if all(c in "0123456789abcdefABCDEF" for c in hex_part):
                    code = int(hex_part, 16)
                    if 0 <= code <= 0x10FFFF and not (0xD800 <= code <= 0xDFFF):
                        out.append(chr(code))
                    i += 10
                    continue
            out.append(nxt)
            i += 2
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def _unquote_yaml_scalar(value: str) -> str:
    """移除单行标量或键名可能存在的成对单/双外层引号，并解码 YAML 双引号转义与单引号 `''`。"""
    s = value.strip()
    if len(s) >= 2 and s[0] == '"' and s[-1] == '"':
        return _decode_yaml_double_quoted(s[1:-1]).strip()
    if len(s) >= 2 and s[0] == "'" and s[-1] == "'":
        return s[1:-1].replace("''", "'").strip()
    return s


def _find_plain_yaml_colon(text: str) -> int:
    """在非引号、非流式前缀的普通键文本中查找首个合法键值冒号索引；未找到返回 -1。"""
    n = len(text)
    for i, ch in enumerate(text):
        if ch == "#" and (i == 0 or text[i - 1].isspace()):
            return -1
        if ch == ":" and (i + 1 == n or text[i + 1].isspace()):
            return i
    return -1


def _split_yaml_key_value(text: str) -> tuple[str, str] | None:
    """严格遵循 YAML 1.2 节点起点语义拆分键值对，支持引号键与 JSON 风格无空格冒号，绝不被普通标量撇号/引号误导。"""
    s = text.lstrip(" \t")
    if not s or s[0] in ("{", "[", "#"):
        return None
    if s[0] in ('"', "'"):
        end_i = _scan_quoted_scalar_end(s, 0)
        if end_i == -1:
            return None
        j = end_i + 1
        while j < len(s) and s[j] in (" ", "\t"):
            j += 1
        if j < len(s) and s[j] == ":":
            return _unquote_yaml_scalar(s[: end_i + 1]), s[j + 1 :]
        return None
    colon_i = _find_plain_yaml_colon(s)
    if colon_i == -1:
        return None
    return s[:colon_i].strip(), s[colon_i + 1 :]


def _has_forbidden_yaml_ref(stripped_line: str) -> bool:
    """检测非块标量结构行（含任意嵌套 `- -` 与流式块）中的 YAML 1.2 锚点(&)、别名(*)、标签(!)、合并键(<<:)与显式键(?/:)。"""
    body, _, _, _ = _strip_leading_yaml_seq_dashes(stripped_line, 0)
    if not body or body.startswith("#"):
        return False
    if body[0] in ("{", "["):
        res = _scan_yaml_flow_fragment(body)
        return bool(
            res["saw_forbidden_token"]
            or res["saw_explicit_key"]
            or res["saw_trailing_after_close"]
            or res["saw_negative_depth"]
        )
    if _YAML_NODE_REF_START_RE.match(body) or _starts_with_yaml_tag(body):
        return True
    kv = _split_yaml_key_value(body)
    if kv is not None:
        key, rest = kv
        if key == "<<":
            return True
        val = _strip_yaml_inline_comment(rest)
        if not val:
            return False
        if _YAML_NODE_REF_START_RE.match(val) or _starts_with_yaml_tag(val):
            return True
        if val[0] in ("{", "["):
            res = _scan_yaml_flow_fragment(val)
            return bool(
                res["saw_forbidden_token"]
                or res["saw_explicit_key"]
                or res["saw_trailing_after_close"]
                or res["saw_negative_depth"]
            )
    return False


def _strip_yaml_comment(value: str) -> str:
    return _unquote_yaml_scalar(_strip_yaml_inline_comment(value))


def _split_flow_top_level_items(inner: str) -> list[str]:
    """使用严格 YAML 1.2 流式节点起点状态机按顶层 `,` 切分流式映射/数组条目。"""
    parts: list[str] = []
    depth = 0
    in_quote: str | None = None
    at_node_start = True
    just_closed_json = False
    buf: list[str] = []
    i = 0
    n = len(inner)
    while i < n:
        ch = inner[i]
        if in_quote is not None:
            buf.append(ch)
            if in_quote == '"' and ch == "\\" and i + 1 < n:
                buf.append(inner[i + 1])
                i += 2
                continue
            if in_quote == "'" and ch == "'" and i + 1 < n and inner[i + 1] == "'":
                buf.append("'")
                i += 2
                continue
            if ch == in_quote:
                in_quote = None
                at_node_start = False
                just_closed_json = True
            i += 1
            continue
        if ch in (" ", "\t", "\r", "\n"):
            buf.append(ch)
            i += 1
            continue
        if ch in "{[":
            depth += 1
            at_node_start = True
            just_closed_json = False
            buf.append(ch)
            i += 1
            continue
        if ch in "}]":
            depth = max(0, depth - 1)
            at_node_start = False
            just_closed_json = True
            buf.append(ch)
            i += 1
            continue
        if ch == "," and depth == 0:
            item = "".join(buf).strip()
            if item:
                parts.append(item)
            buf = []
            at_node_start = True
            just_closed_json = False
            i += 1
            continue
        if ch == ",":
            at_node_start = True
            just_closed_json = False
            buf.append(ch)
            i += 1
            continue
        if ch == ":":
            nxt_is_sep = i + 1 == n or inner[i + 1] in (" ", "\t", ",", "]", "}")
            if just_closed_json or nxt_is_sep:
                at_node_start = True
                just_closed_json = False
            else:
                at_node_start = False
                just_closed_json = False
            buf.append(ch)
            i += 1
            continue
        if at_node_start and ch in ('"', "'"):
            in_quote = ch
            at_node_start = False
            just_closed_json = False
            buf.append(ch)
            i += 1
            continue
        at_node_start = False
        just_closed_json = False
        buf.append(ch)
        i += 1
    tail = "".join(buf).strip()
    if tail:
        parts.append(tail)
    return parts


def _validate_flow_sequence_checked(text: str, _depth: int = 0) -> list[str]:
    """递归校验 YAML 流式数组 `[ ... ]`（含嵌套流式映射与数组），拦截隐藏合并键、标签、锚点与显式键。"""
    if _depth > _MAX_FLOW_PARSE_DEPTH:
        return ["流式 YAML 集合嵌套层级过深（Fail-Closed）。"]
    clean = _strip_yaml_inline_comment(text)
    res = _scan_yaml_flow_fragment(clean)
    errors: list[str] = []
    if res["saw_forbidden_token"] or res["saw_explicit_key"] or res["saw_trailing_after_close"] or res["saw_negative_depth"]:
        errors.append("流式数组禁止使用 YAML 标签、锚点、别名、显式键、合并键或非法尾部标记。")
    inner = clean[1:] if clean.startswith("[") else clean
    if inner.endswith("]"):
        inner = inner[:-1]
    for item in _split_flow_top_level_items(inner):
        if item.startswith("{"):
            _, sub_errs = _parse_flow_mapping_checked(item, _depth + 1)
            errors.extend(sub_errs)
        elif item.startswith("["):
            errors.extend(_validate_flow_sequence_checked(item, _depth + 1))
    return errors


def _parse_flow_mapping_checked(text: str, _depth: int = 0) -> tuple[dict[str, str], list[str]]:
    """解析单行或多行拼接后的 YAML 流式映射 `{ k: v, ... }`，同时返回禁止语法错误（显式 `?` 键 / `<<` 合并键 / 空键）。"""
    if _depth > _MAX_FLOW_PARSE_DEPTH:
        return {}, ["流式 YAML 映射嵌套层级过深（Fail-Closed）。"]
    inner = _strip_yaml_inline_comment(text)
    if inner.startswith("{"):
        inner = inner[1:]
    if inner.endswith("}"):
        inner = inner[:-1]
    result: dict[str, str] = {}
    errors: list[str] = []
    parts = _split_flow_top_level_items(inner)

    for part in parts:
        if _is_explicit_yaml_key_or_colon(part):
            errors.append("流式映射禁止使用 YAML 显式键（? / :）语法。")
            continue
        if _starts_with_yaml_tag(part) or _YAML_NODE_REF_START_RE.match(part):
            errors.append(f"流式映射键禁止使用 YAML 标签或锚点/别名：{part!r}")
            continue
        kv = _split_yaml_key_value(part)
        if kv is None:
            errors.append(f"流式映射存在无法安全解析的条目：{part!r}")
            continue
        k, v = kv
        if not k or k == "<<":
            errors.append(f"流式映射禁止空键或合并键：{k!r}")
            continue
        v_clean = _strip_yaml_inline_comment(v)
        if _starts_with_yaml_tag(v_clean) or _YAML_NODE_REF_START_RE.match(v_clean):
            errors.append(f"流式映射值禁止使用 YAML 标签或锚点/别名：{k!r}")
            continue
        if v_clean.startswith("{"):
            _, sub_errs = _parse_flow_mapping_checked(v_clean, _depth + 1)
            errors.extend(sub_errs)
            result[k] = v_clean
        elif v_clean.startswith("["):
            sub_errs = _validate_flow_sequence_checked(v_clean, _depth + 1)
            if sub_errs:
                errors.append(f"流式数组值禁止使用 YAML 标签、锚点、别名、显式键或合并键：{k!r}")
            result[k] = v_clean
        else:
            result[k] = _unquote_yaml_scalar(v_clean)
    return result, errors


def _parse_flow_mapping(text: str) -> dict[str, str]:
    mapping, _ = _parse_flow_mapping_checked(text)
    return mapping


def _collect_flow_block(
    lines: list[str],
    start_idx: int,
    initial_raw_text: str,
    rel_path: str = "",
    findings: list[Finding] | None = None,
) -> tuple[str, int]:
    """基于单一 YAML 1.2 流式状态机收集跨行 `{ ... }` / `[ ... ]` 块并执行同步逐行审计与 EOF Fail-Closed 校验。"""
    st = _scan_yaml_flow_fragment(initial_raw_text, depth=0, in_quote=None, at_node_start=True, just_closed_json=False)
    buf = str(st["text"])
    depth = int(st["depth"])  # type: ignore[arg-type]
    in_quote: str | None = st["in_quote"]  # type: ignore[assignment]
    at_node_start = bool(st["at_node_start"])
    just_closed_json = bool(st["just_closed_json"])
    started_flow = bool(st["started_flow"])
    pending_esc_join = bool(st["ends_with_escaped_nl"])

    if findings is not None:
        if pending_esc_join:
            findings.append(
                Finding(
                    "GOV-004",
                    "error",
                    rel_path,
                    start_idx + 1,
                    "流式 YAML 块禁止在双引号内使用行尾反斜杠续行（防 YAML 1.2 键名拼接绕过）。",
                )
            )
        if st["saw_trailing_after_close"] or st["saw_negative_depth"]:
            findings.append(
                Finding(
                    "GOV-004",
                    "error",
                    rel_path,
                    start_idx + 1,
                    "流式 YAML 块闭合后禁止附带额外标记或多余闭合括号（Fail-Closed）。",
                )
            )

    idx = start_idx
    while (depth > 0 or in_quote is not None) and idx + 1 < len(lines):
        idx += 1
        raw_next = lines[idx]
        next_lineno = idx + 1
        st = _scan_yaml_flow_fragment(
            raw_next,
            depth=depth,
            in_quote=in_quote,
            at_node_start=at_node_start,
            just_closed_json=just_closed_json,
            started_flow=started_flow,
        )
        depth = int(st["depth"])  # type: ignore[arg-type]
        in_quote = st["in_quote"]  # type: ignore[assignment]
        at_node_start = bool(st["at_node_start"])
        just_closed_json = bool(st["just_closed_json"])
        started_flow = bool(st["started_flow"])
        next_esc_join = bool(st["ends_with_escaped_nl"])

        if findings is not None:
            if st["saw_tab"]:
                findings.append(Finding("GOV-004", "error", rel_path, next_lineno, "流式 YAML 块禁止使用 Tab 分隔符。"))
            if st["saw_explicit_key"]:
                findings.append(Finding("GOV-004", "error", rel_path, next_lineno, "流式 YAML 块禁止使用显式键 `?` / `:` 语法。"))
            if st["saw_forbidden_token"]:
                findings.append(
                    Finding(
                        "GOV-004",
                        "error",
                        rel_path,
                        next_lineno,
                        "流式 YAML 块禁止使用 YAML 标签（!）、锚点（&）、别名（*）或合并键（<<:）。",
                    )
                )
            if next_esc_join:
                findings.append(
                    Finding(
                        "GOV-004",
                        "error",
                        rel_path,
                        next_lineno,
                        "流式 YAML 块禁止在双引号内使用行尾反斜杠续行（防 YAML 1.2 键名拼接绕过）。",
                    )
                )
            if st["saw_trailing_after_close"] or st["saw_negative_depth"]:
                findings.append(
                    Finding(
                        "GOV-004",
                        "error",
                        rel_path,
                        next_lineno,
                        "流式 YAML 块闭合后禁止附带额外标记或多余闭合括号（Fail-Closed）。",
                    )
                )

        seg = str(st["text"])
        if seg:
            buf += seg if pending_esc_join else (" " + seg)
        pending_esc_join = next_esc_join

    if (depth != 0 or in_quote is not None) and findings is not None:
        findings.append(
            Finding(
                "GOV-004",
                "error",
                rel_path,
                start_idx + 1,
                "流式 YAML 块或跨行引号在文件末尾未闭合（Fail-Closed）。",
            )
        )
    return buf, idx


def _check_repo_standard_and_meta(root: Path) -> list[Finding]:
    findings: list[Finding] = []
    std_rel = ".github/repo-standard.json"
    meta_rel = "meta.json"
    std_path = root / std_rel
    meta_path = root / meta_rel

    std_data: dict[str, object] | None = None
    meta_data: dict[str, object] | None = None

    if not std_path.is_file():
        findings.append(Finding("GOV-001", "error", std_rel, 0, "缺少仓库标准元数据文件 .github/repo-standard.json。"))
    else:
        try:
            loaded = json.loads(std_path.read_text(encoding="utf-8"))
            if not isinstance(loaded, dict):
                raise ValueError("根节点必须为 JSON 对象")
            std_data = loaded
        except (OSError, ValueError) as exc:
            findings.append(Finding("GOV-001", "error", std_rel, 0, f".github/repo-standard.json 解析失败：{exc}"))

    if std_data is not None:
        extra_keys = sorted(set(std_data.keys()) - _REPO_STANDARD_REQUIRED_KEYS)
        missing_keys = sorted(_REPO_STANDARD_REQUIRED_KEYS - set(std_data.keys()))
        if extra_keys:
            findings.append(
                Finding("GOV-001", "error", std_rel, 0, f"包含标准 v1.0.0 未允许的额外字段：{', '.join(extra_keys)}")
            )
        if missing_keys:
            findings.append(
                Finding("GOV-001", "error", std_rel, 0, f"缺少标准 v1.0.0 必选字段：{', '.join(missing_keys)}")
            )

        if std_data.get("schemaVersion") != "1.0.0":
            findings.append(Finding("GOV-001", "error", std_rel, 0, "schemaVersion 必须为字符串 '1.0.0'。"))
        if std_data.get("repository") != EXPECTED_REPOSITORY:
            findings.append(
                Finding(
                    "GOV-001",
                    "error",
                    std_rel,
                    0,
                    f"repository 必须为 {EXPECTED_REPOSITORY!r}，当前为 {std_data.get('repository')!r}。",
                )
            )
        visibility = std_data.get("visibility")
        if visibility not in ("public", "private"):
            findings.append(Finding("GOV-001", "error", std_rel, 0, f"visibility 无效：{visibility!r}"))

        category = std_data.get("category")
        if category not in _ALLOWED_CATEGORIES:
            findings.append(Finding("GOV-001", "error", std_rel, 0, f"category 不在仓库标准允许枚举内：{category!r}"))

        desc = std_data.get("description")
        if (
            not isinstance(desc, str)
            or "\n" in desc
            or "\r" in desc
            or not (8 <= len(desc) <= 160)
            or not _CJK_RE.search(desc)
        ):
            findings.append(Finding("GOV-001", "error", std_rel, 0, "description 必须为 8–160 字符的单行中文描述。"))

        topics = std_data.get("topics")
        if (
            not isinstance(topics, list)
            or not (4 <= len(topics) <= 10)
            or len(set(str(t) for t in topics)) != len(topics)
            or any(not isinstance(t, str) or not (2 <= len(t) <= 50) or not _TOPIC_RE.match(t) for t in topics)
        ):
            findings.append(
                Finding("GOV-001", "error", std_rel, 0, "topics 必须为 4–10 个去重的英文小写 kebab-case 标签。")
            )

        homepage = std_data.get("homepage")
        if homepage is not None and (not isinstance(homepage, str) or not homepage.startswith("https://")):
            findings.append(Finding("GOV-001", "error", std_rel, 0, "homepage 必须为 null 或 https:// 开头的地址。"))

        if std_data.get("license") != EXPECTED_LICENSE:
            findings.append(
                Finding(
                    "GOV-001",
                    "error",
                    std_rel,
                    0,
                    f"license 必须为 {EXPECTED_LICENSE!r}，当前为 {std_data.get('license')!r}。",
                )
            )

        readme = std_data.get("readme")
        if not isinstance(readme, dict) or set(readme.keys()) != {"primary", "languages"}:
            findings.append(Finding("GOV-001", "error", std_rel, 0, "readme 必须仅包含 primary 与 languages 字段。"))
        else:
            primary = readme.get("primary")
            langs = readme.get("languages")
            if primary != "zh-CN" or not isinstance(langs, list) or "zh-CN" not in langs:
                findings.append(
                    Finding("GOV-001", "error", std_rel, 0, "违反 INV-REPO-004：readme.primary 须为 zh-CN 且 languages 含 zh-CN。")
                )
            if visibility == "public" and (not isinstance(langs, list) or "en" not in langs):
                findings.append(
                    Finding("GOV-001", "error", std_rel, 0, "违反 INV-REPO-005：公开仓库 readme.languages 必须包含 en。")
                )

        docs_site = std_data.get("docsSite")
        if docs_site is not None:
            if (
                not isinstance(docs_site, dict)
                or set(docs_site.keys()) != {"path", "url"}
                or docs_site.get("path") != "docs-site"
                or not isinstance(docs_site.get("url"), str)
                or not str(docs_site.get("url")).startswith("https://")
            ):
                findings.append(
                    Finding("GOV-001", "error", std_rel, 0, "docsSite 须为 null 或 {path: 'docs-site', url: 'https://...'}。")
                )
            if homepage is None:
                findings.append(
                    Finding("GOV-001", "error", std_rel, 0, "违反 INV-REPO-001：存在 docsSite 时 homepage 不得为 null。")
                )

        workflows = std_data.get("workflows")
        if not isinstance(workflows, dict) or not set(workflows.keys()).issubset({"ci", "docsPages", "webPreview"}) or "ci" not in workflows:
            findings.append(Finding("GOV-001", "error", std_rel, 0, "workflows 必须声明 ci（且仅允许 ci、docsPages 与 webPreview）。"))
        else:
            ci_rel = workflows.get("ci")
            if not isinstance(ci_rel, str) or not _WORKFLOW_PATH_RE.match(ci_rel) or not (root / ci_rel).is_file():
                findings.append(Finding("GOV-001", "error", std_rel, 0, f"workflows.ci 路径无效或文件不存在：{ci_rel!r}"))
            docs_pages = workflows.get("docsPages")
            if docs_site is not None and docs_pages is None:
                findings.append(
                    Finding("GOV-001", "error", std_rel, 0, "违反 INV-REPO-002：存在 docsSite 时 workflows.docsPages 不得为 null。")
                )
            if docs_pages is not None and (
                not isinstance(docs_pages, str) or not _WORKFLOW_PATH_RE.match(docs_pages) or not (root / docs_pages).is_file()
            ):
                findings.append(
                    Finding("GOV-001", "error", std_rel, 0, f"workflows.docsPages 路径无效或文件不存在：{docs_pages!r}")
                )
            web_preview = workflows.get("webPreview")
            if web_preview is not None and (
                not isinstance(web_preview, str) or not _WORKFLOW_PATH_RE.match(web_preview) or not (root / web_preview).is_file()
            ):
                findings.append(
                    Finding("GOV-001", "error", std_rel, 0, f"workflows.webPreview 路径无效或文件不存在：{web_preview!r}")
                )

    # GOV-002: meta.json 校验
    if not meta_path.is_file():
        findings.append(Finding("GOV-002", "error", meta_rel, 0, "缺少根目录 meta.json。"))
    else:
        try:
            loaded = json.loads(meta_path.read_text(encoding="utf-8"))
            if not isinstance(loaded, dict):
                raise ValueError("根节点必须为 JSON 对象")
            meta_data = loaded
        except (OSError, ValueError) as exc:
            findings.append(Finding("GOV-002", "error", meta_rel, 0, f"meta.json 解析失败：{exc}"))

    if meta_data is not None:
        if type(meta_data.get("schemaVersion")) is not int or meta_data.get("schemaVersion") != 1:
            findings.append(Finding("GOV-002", "error", meta_rel, 0, "meta.json 的 schemaVersion 必须为整数 1。"))
        if meta_data.get("slug") != EXPECTED_SLUG:
            findings.append(Finding("GOV-002", "error", meta_rel, 0, f"meta.json 的 slug 必须为 {EXPECTED_SLUG!r}。"))
        if meta_data.get("license") != EXPECTED_LICENSE:
            findings.append(Finding("GOV-002", "error", meta_rel, 0, f"meta.json 的 license 必须为 {EXPECTED_LICENSE!r}。"))
        if meta_data.get("repository") != EXPECTED_REPOSITORY_URL:
            findings.append(
                Finding("GOV-002", "error", meta_rel, 0, f"meta.json 的 repository 必须为 {EXPECTED_REPOSITORY_URL!r}。")
            )

        for field in ("title", "summary", "highlights"):
            obj = meta_data.get(field)
            if not isinstance(obj, dict) or not obj.get("zh") or not obj.get("en"):
                findings.append(Finding("GOV-002", "error", meta_rel, 0, f"meta.json.{field} 必须同时包含非空 zh 与 en 字段。"))

        consent = meta_data.get("additionalTermsConsent")
        if not isinstance(consent, dict) or not consent:
            findings.append(Finding("GOV-002", "error", meta_rel, 0, "meta.json.additionalTermsConsent 必须为非空对象。"))
        else:
            for subject, agreed in consent.items():
                if not isinstance(agreed, bool):
                    findings.append(
                        Finding("GOV-002", "error", meta_rel, 0, f"additionalTermsConsent.{subject} 必须为布尔值。")
                    )
                lower_sub = str(subject).lower()
                if any(kw in lower_sub for kw in _AI_NAME_KEYWORDS):
                    findings.append(
                        Finding(
                            "GOV-002",
                            "error",
                            meta_rel,
                            0,
                            f"additionalTermsConsent 严禁登记 AI 工具或机器人主体：{subject}",
                            hint="依据附加条款第 1.4/1.8 款，AI 工具仅登记于 ASSETS_LICENSES.md 第二分区，绝不标注同意状态。",
                        )
                    )

    if std_data is not None and meta_data is not None:
        expected_url = f"https://github.com/{std_data.get('repository')}"
        if meta_data.get("repository") != expected_url:
            findings.append(
                Finding(
                    "GOV-001",
                    "error",
                    std_rel,
                    0,
                    f"repository 与 meta.json 不一致：{expected_url} != {meta_data.get('repository')}",
                )
            )
        if meta_data.get("license") != std_data.get("license"):
            findings.append(
                Finding(
                    "GOV-001",
                    "error",
                    std_rel,
                    0,
                    f"license 与 meta.json 不一致：{std_data.get('license')} != {meta_data.get('license')}",
                )
            )

    return findings


def _extract_readme_links(text: str) -> list[str]:
    targets: list[str] = []
    # G10-05: 禁止内部重入 `[`/`(` 与换行，杜绝未闭合 `[` / `](` 引发的 O(L^2) ReDoS
    for match in re.finditer(r"!?\[[^\][\n]*\]\(([^()\n]+)\)", text):
        targets.append(match.group(1).strip())
    for match in re.finditer(r'\b(?:src|href)="([^"]+)"', text):
        targets.append(match.group(1).strip())
    return targets


def _check_bilingual_readme(root: Path) -> list[Finding]:
    findings: list[Finding] = []
    zh_path = root / "README.md"
    en_path = root / "README.en.md"

    if not zh_path.is_file():
        findings.append(Finding("GOV-003", "error", "README.md", 0, "缺少中文主文档 README.md。"))
    if not en_path.is_file():
        findings.append(Finding("GOV-003", "error", "README.en.md", 0, "缺少英文说明文档 README.en.md。"))
    if not zh_path.is_file() or not en_path.is_file():
        return findings

    try:
        zh_text = zh_path.read_text(encoding="utf-8").removeprefix("\ufeff")
    except (OSError, UnicodeDecodeError) as exc:
        findings.append(Finding("GOV-003", "error", "README.md", 0, f"README.md 无法按 UTF-8 读取：{exc}"))
        return findings
    try:
        en_text = en_path.read_text(encoding="utf-8").removeprefix("\ufeff")
    except (OSError, UnicodeDecodeError) as exc:
        findings.append(Finding("GOV-003", "error", "README.en.md", 0, f"README.en.md 无法按 UTF-8 读取：{exc}"))
        return findings
    resolved_root = root.resolve()

    if not re.search(r"\]\((?:\./)?README\.en\.md\)|href=\"(?:\./)?README\.en\.md\"", zh_text):
        findings.append(Finding("GOV-003", "error", "README.md", 0, "README.md 缺少指向 README.en.md 的语言切换链接。"))
    if not re.search(r"\]\((?:\./)?README\.md\)|href=\"(?:\./)?README\.md\"", en_text):
        findings.append(Finding("GOV-003", "error", "README.en.md", 0, "README.en.md 缺少指向 README.md 的语言切换链接。"))

    for rel, text in (("README.md", zh_text), ("README.en.md", en_text)):
        if not re.search(r"^(?:#\s+\S+|<h1\b[^>]*>\s*\S+)", text, re.IGNORECASE | re.MULTILINE):
            findings.append(Finding("GOV-003", "error", rel, 1, f"{rel} 缺少有效一级标题（# 或 <h1>）。"))
        if "godot-ut-engine" in text.lower():
            findings.append(
                Finding(
                    "GOV-003",
                    "error",
                    rel,
                    0,
                    f"{rel} 仍残留历史占位名称 godot-ut-engine。",
                    hint="请统一使用 Starweave（Starweave · 星织）项目口径。",
                )
            )
        if "Starweave" not in text:
            findings.append(Finding("GOV-003", "error", rel, 0, f"{rel} 未包含正式项目名称 Starweave。"))
        if "ASSETS_LICENSES.md" not in text:
            findings.append(Finding("GOV-003", "error", rel, 0, f"{rel} 缺少指向 ASSETS_LICENSES.md 的合规索引链接。"))

        for raw_target in _extract_readme_links(text):
            target = raw_target.strip()
            if target.startswith("<") and target.endswith(">"):
                target = target[1:-1].strip()
            parts = target.split()
            if not target or not parts:
                findings.append(
                    Finding(
                        "GOV-003",
                        "error",
                        rel,
                        0,
                        f"{rel} 存在空白链接目标：{raw_target!r}",
                        hint="请补全有效文件相对路径或移除空链接。",
                    )
                )
                continue
            target = parts[0].split("#", 1)[0].split("?", 1)[0]
            if not target or target.startswith("#"):
                continue
            if re.match(r"^(?:https?:|mailto:|tel:|data:)", target, re.IGNORECASE):
                continue
            if "\x00" in target:
                findings.append(Finding("GOV-003", "error", rel, 0, f"{rel} 包含非法 NUL 字节链接：{raw_target!r}"))
                continue
            raw_candidate = (root / target.lstrip("/")) if target.startswith("/") else (root / target)
            try:
                resolved_candidate = raw_candidate.resolve()
                resolved_candidate.relative_to(resolved_root)
            except (OSError, ValueError):
                findings.append(
                    Finding(
                        "GOV-003",
                        "error",
                        rel,
                        0,
                        f"{rel} 存在非法或越界目录穿越链接：{raw_target}",
                        hint="README 相对链接严禁脱离当前仓库根目录。",
                    )
                )
                continue
            try:
                is_file = resolved_candidate.is_file()
            except OSError:
                is_file = False
            if not is_file:
                findings.append(
                    Finding(
                        "GOV-003",
                        "error",
                        rel,
                        0,
                        f"{rel} 存在断链或非文件链接：{raw_target}",
                        hint="所有相对链接必须指向仓库内真实存在的文件，不得指向目录或缺失路径。",
                    )
                )

    return findings


def _validate_job_name(rel_path: str, lineno: int, job_id: str, job_name: str) -> list[Finding]:
    findings: list[Finding] = []
    if not job_name:
        findings.append(
            Finding(
                "GOV-006",
                "error",
                rel_path,
                lineno,
                f"Job `{job_id}` 必须显式声明非空 name。",
                hint="请使用简洁中文动宾/主谓短语（如“执行仓库静态门禁检查”）。",
            )
        )
        return findings

    if "${{" in job_name or "}}" in job_name:
        findings.append(Finding("GOV-006", "error", rel_path, lineno, f"Job `{job_id}` 的 name 禁止包含表达式：{job_name}"))

    bad_chars = [ch for ch in _FORBIDDEN_JOB_NAME_CHARS if ch in job_name]
    if bad_chars:
        findings.append(
            Finding(
                "GOV-006",
                "error",
                rel_path,
                lineno,
                f"Job `{job_id}` 的 name 包含禁用标点 {''.join(bad_chars)!r}：{job_name}",
                hint="请改用主谓/动宾短语，至多用单个「和/及/与/并」连接两个短语。",
            )
        )

    connectors = _CONNECTOR_RE.findall(job_name)
    if len(connectors) > 1:
        findings.append(
            Finding(
                "GOV-006",
                "error",
                rel_path,
                lineno,
                f"Job `{job_id}` 的 name 使用了过多连接词（{len(connectors)} 个）：{job_name}",
                hint="至多允许两个短语以单个「和/及/与/并」连接。",
            )
        )

    if not _CJK_RE.search(job_name):
        findings.append(
            Finding("GOV-006", "error", rel_path, lineno, f"Job `{job_id}` 的 name 应使用简体中文短语：{job_name}")
        )

    return findings


def _validate_uses_pinning(rel_path: str, lineno: int, uses_val: str) -> list[Finding]:
    findings: list[Finding] = []
    if not uses_val or uses_val.startswith("./"):
        return findings
    if uses_val.lower().startswith("docker://"):
        if not _DOCKER_SHA256_RE.match(uses_val):
            findings.append(
                Finding(
                    "GOV-004",
                    "error",
                    rel_path,
                    lineno,
                    f"docker:// 镜像引用必须固定 @sha256 摘要：{uses_val}",
                )
            )
        return findings
    m = _PINNED_SHA_USES_RE.match(uses_val)
    if not m or any(seg in ("", ".", "..") for seg in m.group(1).split("/")):
        findings.append(
            Finding(
                "GOV-004",
                "error",
                rel_path,
                lineno,
                f"外部 Action/工作流必须使用规范仓库路径并固定到 40 位完整 commit SHA：{uses_val}",
                hint="格式示例：actions/checkout@<40位SHA> # v7.0.1（禁止含 `.` / `..` / 空路径段）。",
            )
        )
    return findings


def _check_permissions_map(
    rel_path: str,
    lineno: int,
    scope_label: str,
    perms: dict[str, str],
    raw_scalar: str | None,
    allowed_write_keys: frozenset[str] = frozenset(),
) -> list[Finding]:
    findings: list[Finding] = []
    if raw_scalar is not None and raw_scalar:
        low = raw_scalar.lower()
        if "write" in low or low not in ("read-all",):
            findings.append(
                Finding(
                    "GOV-005",
                    "error",
                    rel_path,
                    lineno,
                    f"{scope_label} permissions 存在未授权权限提升：{raw_scalar!r}",
                )
            )
    for k, v in perms.items():
        clean_v = v.strip().rstrip(",").lower()
        if clean_v == "write" and k in allowed_write_keys:
            continue
        if clean_v not in ("read", "none"):
            findings.append(
                Finding(
                    "GOV-005",
                    "error",
                    rel_path,
                    lineno,
                    f"{scope_label} permissions.{k} 仅允许显式单行 read 或 none（当前：{v!r}）。",
                    hint="禁止使用 write、折行标量、块标量或空值提升权限。",
                )
            )
    return findings


_WEB_PREVIEW_REQUIRED_IF_OPERANDS = frozenset(
    {
        "github.event_name == 'workflow_dispatch'",
        "github.ref == 'refs/heads/main'",
        "inputs.deploy",
        "vars.WEB_PREVIEW_ENABLED == 'true'",
        "needs.build.result == 'success'",
        "needs.verify.result == 'success'",
    }
)


def _is_strict_web_preview_deploy_condition(raw_condition: object) -> bool:
    if not isinstance(raw_condition, str):
        return False
    text = raw_condition.strip()
    if text.startswith("${{") and text.endswith("}}"):
        text = text[3:-2].strip()
    elif "${{" in text or "}}" in text:
        return False
    if not text or "||" in text:
        return False
    parts = [part.strip() for part in text.split("&&")]
    return (
        len(parts) == len(_WEB_PREVIEW_REQUIRED_IF_OPERANDS)
        and len(set(parts)) == len(parts)
        and set(parts) == _WEB_PREVIEW_REQUIRED_IF_OPERANDS
    )


def _check_single_workflow(rel_path: str, text: str) -> list[Finding]:
    """抗绕过缩进栈 + 块标量跳过 + 全域流式块审计器，严格校验 GOV-004 ~ GOV-006（剥离前导 BOM 并禁止非常规行分隔符与 YAML 标签/指令/锚点）。"""
    findings: list[Finding] = []
    # G7-03: 仅剥离单个合法前导 UTF-8 BOM；文件中部残留的 \ufeff 与其他非 LF/CR 行分隔控制符一律报 GOV-004
    lines = split_lf_lines(text.removeprefix("\ufeff"))

    # G6-03: 禁止工作流文件包含非 LF/CR 行分隔控制符，彻底消除 YAML 1.1 (YamlDotNet) 与 YAML 1.2 解析差分
    for lineno, raw_line in enumerate(lines, start=1):
        for bad_ch in _FORBIDDEN_WORKFLOW_LINEBREAKS:
            if bad_ch in raw_line:
                findings.append(
                    Finding(
                        "GOV-004",
                        "error",
                        rel_path,
                        lineno,
                        f"工作流文件禁止包含非 LF/CR 行分隔或 BOM 控制符 U+{ord(bad_ch):04X}（防 YAML 1.1/1.2 解析差分致盲）。",
                        hint="请仅使用标准 LF/CRLF 换行符。",
                    )
                )
                break

    top_permissions_line = 0
    top_permissions_map: dict[str, str] = {}
    top_permissions_scalar: str | None = None
    has_top_concurrency = False

    in_top_section: str | None = None
    block_scalar_indent: int | None = None
    block_in_quote: str | None = None
    block_quote_start_line = 0
    pending_empty_key_indent: int | None = None
    plain_scalar_indent: int | None = None

    jobs: dict[str, dict[str, object]] = {}
    current_job: str | None = None
    job_indent: int | None = None
    job_field_indent: int | None = None
    last_job_scalar_key: str | None = None
    in_job_permissions = False
    job_perm_indent: int | None = None

    in_steps = False
    steps_key_indent: int | None = None
    step_dash_indent: int | None = None
    step_field_indent: int | None = None
    last_step_scalar_key: str | None = None
    current_step: dict[str, object] | None = None
    in_step_with = False
    with_key_indent: int | None = None
    with_field_indent: int | None = None
    in_step_nested_other = False
    nested_other_indent: int | None = None

    def flush_step() -> None:
        nonlocal current_step, in_step_with, with_key_indent, with_field_indent, in_step_nested_other, nested_other_indent, step_field_indent, last_step_scalar_key
        if current_job is not None and current_step is not None:
            jobs[current_job]["steps"].append(current_step)  # type: ignore[index]
        current_step = None
        in_step_with = False
        with_key_indent = None
        with_field_indent = None
        in_step_nested_other = False
        nested_other_indent = None
        step_field_indent = None
        last_step_scalar_key = None

    def audit_flow_collection(flow_text: str, raw_start: str, line_no: int) -> None:
        if raw_start.startswith("{"):
            _, ferrs = _parse_flow_mapping_checked(flow_text)
        else:
            ferrs = _validate_flow_sequence_checked(flow_text)
        for emsg in ferrs:
            findings.append(Finding("GOV-004", "error", rel_path, line_no, emsg))

    def handle_generic_block_line(line_stripped: str, line_indent: int, cur_idx: int, line_no: int) -> int:
        nonlocal block_scalar_indent, pending_empty_key_indent, plain_scalar_indent
        seq_body, body_col, last_dash_col, had_dash = _strip_leading_yaml_seq_dashes(line_stripped, line_indent)
        if had_dash:
            clean_seq = _strip_yaml_inline_comment(seq_body)
            if not clean_seq:
                pending_empty_key_indent = last_dash_col
                return cur_idx
            if _BLOCK_SCALAR_RE.match(clean_seq):
                block_scalar_indent = last_dash_col
                return cur_idx
            if clean_seq.startswith(("{", "[")):
                flow_text, new_idx = _collect_flow_block(lines, cur_idx, clean_seq, rel_path, findings)
                audit_flow_collection(flow_text, clean_seq, line_no)
                return new_idx
            kv_seq = _split_yaml_key_value(seq_body)
            if kv_seq is not None:
                seq_raw = _strip_yaml_inline_comment(kv_seq[1])
                if _BLOCK_SCALAR_RE.match(seq_raw):
                    block_scalar_indent = body_col
                elif seq_raw.startswith(("{", "[")):
                    flow_text, new_idx = _collect_flow_block(lines, cur_idx, seq_raw, rel_path, findings)
                    audit_flow_collection(flow_text, seq_raw, line_no)
                    return new_idx
                elif not seq_raw:
                    pending_empty_key_indent = body_col
                elif not seq_raw.startswith(('"', "'")):
                    plain_scalar_indent = body_col
            elif not clean_seq.startswith(('"', "'")):
                plain_scalar_indent = last_dash_col
            return cur_idx

        if line_stripped.startswith(("{", "[")):
            flow_text, new_idx = _collect_flow_block(lines, cur_idx, line_stripped, rel_path, findings)
            audit_flow_collection(flow_text, line_stripped, line_no)
            return new_idx
        kv_other = _split_yaml_key_value(line_stripped)
        if kv_other is not None:
            other_raw = _strip_yaml_inline_comment(kv_other[1])
            if _BLOCK_SCALAR_RE.match(other_raw):
                block_scalar_indent = line_indent
            elif other_raw.startswith(("{", "[")):
                flow_text, new_idx = _collect_flow_block(lines, cur_idx, other_raw, rel_path, findings)
                audit_flow_collection(flow_text, other_raw, line_no)
                return new_idx
            elif not other_raw:
                pending_empty_key_indent = line_indent
            elif not other_raw.startswith(('"', "'")):
                plain_scalar_indent = line_indent
        return cur_idx

    idx = 0
    while idx < len(lines):
        raw_line = lines[idx]
        lineno = idx + 1

        # G9-01: 块级多行引号标量状态追踪（须位于空行/#注释跳过与流式入口之前，杜绝续行 [ 或 " 致盲）
        if block_in_quote is not None:
            next_q, rem_after, saw_tab_after = _advance_block_quote_line(raw_line, block_in_quote)
            block_in_quote = next_q
            if next_q is None and (rem_after or saw_tab_after):
                findings.append(
                    Finding(
                        "GOV-004",
                        "error",
                        rel_path,
                        lineno,
                        f"块级多行引号标量闭合行禁止附带额外结构标记或 Tab：{rem_after or '\\t'!r}",
                    )
                )
            idx += 1
            continue

        stripped = raw_line.strip()
        if not stripped:
            idx += 1
            continue
        if stripped.startswith("#"):
            # YAML 1.2 中注释行终止多行普通标量，但不影响块标量或空值键后的换行块标量
            plain_scalar_indent = None
            idx += 1
            continue

        indent = len(raw_line) - len(raw_line.lstrip(" "))

        # 跳过 YAML 块标量正文（如 run: |、- | 与 run:\n  | 多行脚本），防止脚本内容劫持状态机
        if block_scalar_indent is not None:
            if indent > block_scalar_indent:
                idx += 1
                continue
            block_scalar_indent = None

        # 跳过非关键字段的多行普通标量续行（如 env/note: start\n  [ "），防止续行误触流式块
        if plain_scalar_indent is not None:
            if indent > plain_scalar_indent:
                idx += 1
                continue
            plain_scalar_indent = None

        prev_empty_key_indent = pending_empty_key_indent
        pending_empty_key_indent = None

        # G10-02: 支持安全非关键空值键后的 YAML 1.2 换行块标量指示符（`key:\n  |`）；非法独立 `|` Fail-Closed
        standalone_clean = _strip_yaml_inline_comment(stripped)
        if _BLOCK_SCALAR_RE.match(standalone_clean):
            if prev_empty_key_indent is not None and indent > prev_empty_key_indent:
                block_scalar_indent = prev_empty_key_indent
            elif in_top_section == "permissions" or in_job_permissions:
                findings.append(
                    Finding(
                        "GOV-005",
                        "error",
                        rel_path,
                        lineno,
                        f"permissions 禁止使用换行块标量指示符：{stripped!r}",
                    )
                )
            else:
                findings.append(
                    Finding(
                        "GOV-004",
                        "error",
                        rel_path,
                        lineno,
                        f"工作流禁止在非安全空值键下使用独立换行块标量指示符：{stripped!r}",
                    )
                )
            idx += 1
            continue

        # 检测当前块级行是否开启跨行引号标量（支持任意多层 `- -` 序列前缀，且免疫普通标量撇号）
        unclosed_block_q = _detect_unclosed_block_quote(stripped)
        if unclosed_block_q is not None:
            block_in_quote = unclosed_block_q
            block_quote_start_line = lineno

        # 非块标量结构行禁止 YAML 指令（%TAG/%YAML）、Tab 分隔符、显式键 `?`/`:` 与 YAML 标签(!)/锚点(&)/别名(*)/合并键(<<:)
        if indent == 0 and stripped.startswith("%"):
            findings.append(
                Finding(
                    "GOV-004",
                    "error",
                    rel_path,
                    lineno,
                    f"GitHub Actions 工作流禁止使用 YAML 指令：{stripped!r}",
                    hint="请移除 %YAML / %TAG 等指令以避免标签句柄与解析器差异。",
                )
            )
        if _has_unquoted_structural_tab(raw_line):
            findings.append(
                Finding(
                    "GOV-004",
                    "error",
                    rel_path,
                    lineno,
                    "GitHub Actions 工作流非块标量结构行禁止使用 Tab（\\t）空白或分隔符。",
                    hint="请统一使用空格缩进与空格分隔，避免 YAML 1.2 Tab 混淆。",
                )
            )
        dashless_body, _, _, _ = _strip_leading_yaml_seq_dashes(stripped, indent)
        if _is_explicit_yaml_key_or_colon(stripped) or _is_explicit_yaml_key_or_colon(dashless_body):
            findings.append(
                Finding(
                    "GOV-004",
                    "error",
                    rel_path,
                    lineno,
                    "GitHub Actions 工作流禁止使用 YAML 1.2 显式映射键（? / 独立 :）语法。",
                    hint="请使用标准 `key: value` 映射格式以便静态安全审计。",
                )
            )
        if _has_forbidden_yaml_ref(stripped):
            findings.append(
                Finding(
                    "GOV-004",
                    "error",
                    rel_path,
                    lineno,
                    "GitHub Actions 工作流禁止使用 YAML 锚点（&）、别名（*）或合并键（<<:）。",
                    hint="请显式展开每个 Job/Step 与权限声明以便静态安全审计。",
                )
            )

        # 顶层键（indent == 0）
        if indent == 0:
            flush_step()
            current_job = None
            job_field_indent = None
            last_job_scalar_key = None
            in_job_permissions = False
            job_perm_indent = None
            in_steps = False
            steps_key_indent = None
            step_dash_indent = None
            in_top_section = None

            kv = _split_yaml_key_value(stripped)
            if kv is not None:
                key, rest = kv
                raw_val = _strip_yaml_inline_comment(rest)
                val = _unquote_yaml_scalar(raw_val)
                if key == "permissions":
                    in_top_section = "permissions"
                    top_permissions_line = lineno
                    if _BLOCK_SCALAR_RE.match(raw_val):
                        top_permissions_scalar = raw_val
                        block_scalar_indent = indent
                    elif raw_val.startswith("{"):
                        flow_text, idx = _collect_flow_block(lines, idx, raw_val, rel_path, findings)
                        fmap, ferrs = _parse_flow_mapping_checked(flow_text)
                        for emsg in ferrs:
                            findings.append(Finding("GOV-005", "error", rel_path, lineno, emsg))
                        top_permissions_map.update(fmap)
                    elif val:
                        top_permissions_scalar = val
                elif _BLOCK_SCALAR_RE.match(raw_val):
                    block_scalar_indent = indent
                elif key == "concurrency":
                    in_top_section = "concurrency"
                    has_top_concurrency = True
                    if raw_val.startswith(("{", "[")):
                        flow_text, idx = _collect_flow_block(lines, idx, raw_val, rel_path, findings)
                        audit_flow_collection(flow_text, raw_val, lineno)
                    elif not raw_val:
                        pending_empty_key_indent = 0
                    elif not raw_val.startswith(('"', "'")):
                        plain_scalar_indent = 0
                elif key == "jobs":
                    in_top_section = "jobs"
                    if raw_val.startswith(("{", "[")):
                        findings.append(
                            Finding(
                                "GOV-004",
                                "error",
                                rel_path,
                                lineno,
                                "工作流顶层 jobs 禁止使用流式集合 `{...}`/`[...]`，请使用标准块级 YAML 以支持安全审计。",
                            )
                        )
                        _, idx = _collect_flow_block(lines, idx, raw_val, rel_path, findings)
                elif raw_val.startswith(("{", "[")):
                    flow_text, idx = _collect_flow_block(lines, idx, raw_val, rel_path, findings)
                    audit_flow_collection(flow_text, raw_val, lineno)
                elif not raw_val:
                    pending_empty_key_indent = 0
                elif not raw_val.startswith(('"', "'")):
                    plain_scalar_indent = 0
            idx += 1
            continue

        if in_top_section == "permissions":
            if stripped.startswith("{"):
                flow_text, idx = _collect_flow_block(lines, idx, stripped, rel_path, findings)
                fmap, ferrs = _parse_flow_mapping_checked(flow_text)
                for emsg in ferrs:
                    findings.append(Finding("GOV-005", "error", rel_path, lineno, emsg))
                top_permissions_map.update(fmap)
            else:
                kv = _split_yaml_key_value(stripped)
                if kv is not None:
                    pkey, prest = kv
                    praw = _strip_yaml_inline_comment(prest)
                    top_permissions_map[pkey] = _unquote_yaml_scalar(praw).rstrip(",")
                    if _BLOCK_SCALAR_RE.match(praw):
                        block_scalar_indent = indent
                else:
                    top_permissions_scalar = _unquote_yaml_scalar(_strip_yaml_inline_comment(stripped))
                    findings.append(
                        Finding(
                            "GOV-005",
                            "error",
                            rel_path,
                            lineno,
                            f"工作流顶层 permissions 禁止使用折行标量或非键值声明：{stripped!r}",
                        )
                    )
            idx += 1
            continue

        if in_top_section != "jobs":
            idx = handle_generic_block_line(stripped, indent, idx, lineno)
            idx += 1
            continue

        # jobs 内部解析（拦截换行后的流式映射/数组绕过）
        if current_job is None and stripped.startswith(("{", "[")):
            findings.append(
                Finding(
                    "GOV-004",
                    "error",
                    rel_path,
                    lineno,
                    "工作流 jobs 区块禁止使用换行流式集合 `{...}`/`[...]`。",
                )
            )
            _, idx = _collect_flow_block(lines, idx, stripped, rel_path, findings)
            idx += 1
            continue

        if job_indent is None:
            job_indent = indent

        if indent == job_indent and not _is_yaml_seq_item(stripped):
            kv = _split_yaml_key_value(stripped)
            if kv is not None:
                flush_step()
                in_steps = False
                steps_key_indent = None
                step_dash_indent = None
                in_job_permissions = False
                job_perm_indent = None
                job_field_indent = None
                last_job_scalar_key = None

                job_id = kv[0]
                job_raw_val = _strip_yaml_inline_comment(kv[1])
                current_job = job_id
                jobs[job_id] = {
                    "line": lineno,
                    "name": None,
                    "name_line": lineno,
                    "timeout_minutes": None,
                    "timeout_line": lineno,
                    "uses": None,
                    "uses_count": 0,
                    "has_runs_on": False,
                    "has_steps": False,
                    "steps": [],
                    "permissions_line": 0,
                    "permissions_map": {},
                    "permissions_scalar": None,
                    "permissions_explicit_empty": False,
                    "if_condition": None,
                }
                if job_raw_val.startswith(("{", "[")):
                    findings.append(
                        Finding(
                            "GOV-004",
                            "error",
                            rel_path,
                            lineno,
                            f"Job `{job_id}` 禁止使用流式集合 `{{...}}`/`[...]`，请使用标准块级 YAML 以支持安全审计。",
                        )
                    )
                    _, idx = _collect_flow_block(lines, idx, job_raw_val, rel_path, findings)
                idx += 1
                continue

        if current_job is None:
            idx += 1
            continue

        job_rec = jobs[current_job]

        if in_job_permissions and job_perm_indent is not None and indent <= job_perm_indent:
            in_job_permissions = False
            job_perm_indent = None

        if in_job_permissions:
            if stripped.startswith("{"):
                flow_text, idx = _collect_flow_block(lines, idx, stripped, rel_path, findings)
                fmap, ferrs = _parse_flow_mapping_checked(flow_text)
                for emsg in ferrs:
                    findings.append(Finding("GOV-005", "error", rel_path, lineno, emsg))
                if not fmap and not ferrs:
                    job_rec["permissions_explicit_empty"] = True
                (job_rec["permissions_map"]).update(fmap)  # type: ignore[union-attr]
            else:
                kv = _split_yaml_key_value(stripped)
                if kv is not None:
                    pkey, prest = kv
                    praw = _strip_yaml_inline_comment(prest)
                    (job_rec["permissions_map"])[pkey] = _unquote_yaml_scalar(praw).rstrip(",")  # type: ignore[index]
                    if _BLOCK_SCALAR_RE.match(praw):
                        block_scalar_indent = indent
                else:
                    job_rec["permissions_scalar"] = _unquote_yaml_scalar(_strip_yaml_inline_comment(stripped))
                    findings.append(
                        Finding(
                            "GOV-005",
                            "error",
                            rel_path,
                            lineno,
                            f"Job `{current_job}` permissions 禁止使用折行标量或非键值声明：{stripped!r}",
                        )
                    )
            idx += 1
            continue

        # 判断是否退出 steps 区域（兼容 YAML 1.2 `-` 后空格与 Tab）
        if in_steps and steps_key_indent is not None:
            is_dash_line = _is_yaml_seq_item(stripped)
            if indent < steps_key_indent or (indent == steps_key_indent and not is_dash_line):
                flush_step()
                in_steps = False
                steps_key_indent = None
                step_dash_indent = None

        if not in_steps:
            if stripped.startswith(("{", "[")):
                findings.append(
                    Finding(
                        "GOV-004",
                        "error",
                        rel_path,
                        lineno,
                        f"Job `{current_job}` 内部禁止使用换行流式集合 `{{...}}`/`[...]`。",
                    )
                )
                _, idx = _collect_flow_block(lines, idx, stripped, rel_path, findings)
                idx += 1
                continue
            if job_field_indent is None and indent > job_indent:
                job_field_indent = indent
            kv = _split_yaml_key_value(stripped) if not _is_yaml_seq_item(stripped) else None
            if job_field_indent is not None and indent == job_field_indent and kv is not None:
                last_job_scalar_key = None
                jkey, jrest = kv
                jraw = _strip_yaml_inline_comment(jrest)
                jval = _unquote_yaml_scalar(jraw)
                if jkey == "uses":
                    if not jval or _BLOCK_SCALAR_RE.match(jraw):
                        findings.append(
                            Finding(
                                "GOV-004",
                                "error",
                                rel_path,
                                lineno,
                                f"Job `{current_job}` 的 uses 必须为单行显式标量（禁止折行或块标量绕过 SHA 校验）。",
                            )
                        )
                        if _BLOCK_SCALAR_RE.match(jraw):
                            block_scalar_indent = indent
                    else:
                        job_rec["uses"] = (jval, lineno)
                        job_rec["uses_count"] = int(job_rec["uses_count"]) + 1  # type: ignore[arg-type]
                        last_job_scalar_key = "uses"
                elif jkey == "runs-on":
                    job_rec["has_runs_on"] = True
                elif jkey == "permissions":
                    job_rec["permissions_line"] = lineno
                    if _BLOCK_SCALAR_RE.match(jraw):
                        job_rec["permissions_scalar"] = jraw
                        block_scalar_indent = indent
                    elif jraw.startswith("{"):
                        flow_text, idx = _collect_flow_block(lines, idx, jraw, rel_path, findings)
                        fmap, ferrs = _parse_flow_mapping_checked(flow_text)
                        for emsg in ferrs:
                            findings.append(Finding("GOV-005", "error", rel_path, lineno, emsg))
                        if not fmap and not ferrs:
                            job_rec["permissions_explicit_empty"] = True
                        (job_rec["permissions_map"]).update(fmap)  # type: ignore[union-attr]
                    elif jval:
                        job_rec["permissions_scalar"] = jval
                    else:
                        in_job_permissions = True
                        job_perm_indent = indent
                elif _BLOCK_SCALAR_RE.match(jraw):
                    block_scalar_indent = indent
                elif jkey == "name":
                    job_rec["name"] = jval
                    job_rec["name_line"] = lineno
                    last_job_scalar_key = "name"
                    if unclosed_block_q is not None:
                        findings.append(
                            Finding(
                                "GOV-006",
                                "error",
                                rel_path,
                                lineno,
                                f"Job `{current_job}` 的 name 禁止使用多行引号标量。",
                            )
                        )
                elif jkey == "timeout-minutes":
                    job_rec["timeout_minutes"] = jval
                    job_rec["timeout_line"] = lineno
                    last_job_scalar_key = "timeout-minutes"
                    if unclosed_block_q is not None:
                        findings.append(
                            Finding(
                                "GOV-006",
                                "error",
                                rel_path,
                                lineno,
                                f"Job `{current_job}` 的 timeout-minutes 禁止使用多行引号标量。",
                            )
                        )
                elif jkey == "if":
                    job_rec["if_condition"] = jval if jval and not _BLOCK_SCALAR_RE.match(jraw) else None
                    last_job_scalar_key = None
                elif jkey == "steps":
                    job_rec["has_steps"] = True
                    if jraw.startswith("["):
                        findings.append(
                            Finding(
                                "GOV-004",
                                "error",
                                rel_path,
                                lineno,
                                f"Job `{current_job}` 的 steps 禁止使用流式数组 `[...]`，请使用标准块级 `- ` 列表以支持安全审计。",
                            )
                        )
                        _, idx = _collect_flow_block(lines, idx, jraw, rel_path, findings)
                    else:
                        in_steps = True
                        steps_key_indent = indent
                        step_dash_indent = None
                elif jraw.startswith(("{", "[")):
                    # G7-06: 对 env / strategy / defaults 等非核心键流式块同步进行跨行引号有状态审计
                    flow_text, idx = _collect_flow_block(lines, idx, jraw, rel_path, findings)
                    audit_flow_collection(flow_text, jraw, lineno)
                elif not jraw:
                    pending_empty_key_indent = indent
                elif not jraw.startswith(('"', "'")):
                    plain_scalar_indent = indent
            elif job_field_indent is not None and indent > job_field_indent and last_job_scalar_key is not None:
                # G7-06: 拦截 Job name / timeout-minutes / uses 多行折行标量注入
                if last_job_scalar_key == "name":
                    prev_name = str(job_rec["name"] or "")
                    job_rec["name"] = (prev_name + " " + stripped).strip()
                    findings.append(
                        Finding(
                            "GOV-006",
                            "error",
                            rel_path,
                            lineno,
                            f"Job `{current_job}` 的 name 禁止使用多行折行标量：{stripped!r}",
                        )
                    )
                elif last_job_scalar_key == "timeout-minutes":
                    findings.append(
                        Finding(
                            "GOV-006",
                            "error",
                            rel_path,
                            lineno,
                            f"Job `{current_job}` 的 timeout-minutes 禁止使用多行折行标量。",
                        )
                    )
                elif last_job_scalar_key == "uses":
                    findings.append(
                        Finding(
                            "GOV-004",
                            "error",
                            rel_path,
                            lineno,
                            f"Job `{current_job}` 的 uses 禁止使用多行折行标量。",
                        )
                    )
            else:
                idx = handle_generic_block_line(stripped, indent, idx, lineno)
            idx += 1
            continue

        # steps 内部解析（拦截换行流式数组 `[...]` 与孤立 `-` 下行 `{...}` 流式步骤）
        if current_step is None and stripped.startswith(("[", "{")):
            findings.append(
                Finding(
                    "GOV-004",
                    "error",
                    rel_path,
                    lineno,
                    f"Job `{current_job}` 的 steps 禁止使用换行流式数组/映射。",
                )
            )
            _, idx = _collect_flow_block(lines, idx, stripped, rel_path, findings)
            idx += 1
            continue
        is_dash = _is_yaml_seq_item(stripped)
        if is_dash and (step_dash_indent is None or indent == step_dash_indent):
            flush_step()
            step_dash_indent = indent
            current_step = {
                "line": lineno,
                "uses": None,
                "uses_line": lineno,
                "persist_credentials": None,
            }
            raw_after_dash = stripped[1:]
            after_dash = raw_after_dash.lstrip(" \t")
            first_key_col = indent + 1 + (len(raw_after_dash) - len(after_dash))

            if not after_dash or after_dash.startswith("#"):
                # 裸 `-` 或 `- # comment`：不锁定 step_field_indent，等待下一行真实步骤字段定义缩进
                pass
            elif after_dash.startswith("{"):
                flow_text, idx = _collect_flow_block(lines, idx, after_dash, rel_path, findings)
                fmap, ferrs = _parse_flow_mapping_checked(flow_text)
                for emsg in ferrs:
                    findings.append(Finding("GOV-004", "error", rel_path, lineno, emsg))
                if "uses" in fmap:
                    if not fmap["uses"]:
                        findings.append(
                            Finding("GOV-004", "error", rel_path, lineno, "步骤 uses 禁止为空标量。")
                        )
                    else:
                        current_step["uses"] = fmap["uses"]
                        current_step["uses_line"] = lineno
                if "with" in fmap and fmap["with"].startswith("{"):
                    wmap, werrs = _parse_flow_mapping_checked(fmap["with"])
                    for emsg in werrs:
                        findings.append(Finding("GOV-004", "error", rel_path, lineno, emsg))
                    if "persist-credentials" in wmap:
                        current_step["persist_credentials"] = wmap["persist-credentials"].lower()
            else:
                kv = _split_yaml_key_value(after_dash)
                if kv is None:
                    findings.append(
                        Finding(
                            "GOV-004",
                            "error",
                            rel_path,
                            lineno,
                            f"steps 列表项格式无法静态安全解析（Fail-Closed）：{stripped!r}",
                        )
                    )
                else:
                    step_field_indent = first_key_col
                    skey, srest = kv
                    sraw = _strip_yaml_inline_comment(srest)
                    sval = _unquote_yaml_scalar(sraw)
                    if skey == "uses":
                        if not sval or _BLOCK_SCALAR_RE.match(sraw):
                            findings.append(
                                Finding(
                                    "GOV-004",
                                    "error",
                                    rel_path,
                                    lineno,
                                    "步骤 uses 必须为单行显式标量（禁止折行或块标量绕过 SHA 校验）。",
                                )
                            )
                            if _BLOCK_SCALAR_RE.match(sraw):
                                block_scalar_indent = first_key_col
                        else:
                            current_step["uses"] = sval
                            current_step["uses_line"] = lineno
                            last_step_scalar_key = "uses"
                    elif _BLOCK_SCALAR_RE.match(sraw):
                        block_scalar_indent = first_key_col
                    elif skey == "with":
                        if sraw.startswith("{"):
                            flow_text, idx = _collect_flow_block(lines, idx, sraw, rel_path, findings)
                            wmap, werrs = _parse_flow_mapping_checked(flow_text)
                            for emsg in werrs:
                                findings.append(Finding("GOV-004", "error", rel_path, lineno, emsg))
                            if "persist-credentials" in wmap:
                                current_step["persist_credentials"] = wmap["persist-credentials"].lower()
                        else:
                            in_step_with = True
                            with_key_indent = first_key_col
                            with_field_indent = None
                    elif sraw.startswith(("{", "[")):
                        flow_text, idx = _collect_flow_block(lines, idx, sraw, rel_path, findings)
                        audit_flow_collection(flow_text, sraw, lineno)
                    elif not sraw:
                        in_step_nested_other = True
                        nested_other_indent = first_key_col
                        pending_empty_key_indent = first_key_col
                    elif not sraw.startswith(('"', "'")):
                        plain_scalar_indent = first_key_col
            idx += 1
            continue

        if current_step is None:
            idx += 1
            continue

        if in_step_with and with_key_indent is not None and indent <= with_key_indent:
            in_step_with = False
            with_key_indent = None
            with_field_indent = None
        if in_step_nested_other and nested_other_indent is not None and indent <= nested_other_indent:
            in_step_nested_other = False
            nested_other_indent = None

        if in_step_with:
            if stripped.startswith(("{", "[")):
                # G8-02: 完整支持换行流式 `with:\n  { persist-credentials: false }` 并执行有状态审计
                flow_text, idx = _collect_flow_block(lines, idx, stripped, rel_path, findings)
                if stripped.startswith("{"):
                    wmap, werrs = _parse_flow_mapping_checked(flow_text)
                    for emsg in werrs:
                        findings.append(Finding("GOV-004", "error", rel_path, lineno, emsg))
                    if "persist-credentials" in wmap:
                        current_step["persist_credentials"] = wmap["persist-credentials"].lower()
                else:
                    audit_flow_collection(flow_text, stripped, lineno)
                idx += 1
                continue
            if _is_yaml_seq_item(stripped):
                idx = handle_generic_block_line(stripped, indent, idx, lineno)
                idx += 1
                continue
            if with_field_indent is None and with_key_indent is not None and indent > with_key_indent:
                with_field_indent = indent
            kv = _split_yaml_key_value(stripped)
            if kv is not None:
                wkey, wrest = kv
                wraw = _strip_yaml_inline_comment(wrest)
                wval = _unquote_yaml_scalar(wraw)
                if _BLOCK_SCALAR_RE.match(wraw):
                    block_scalar_indent = indent
                elif wraw.startswith(("{", "[")):
                    flow_text, idx = _collect_flow_block(lines, idx, wraw, rel_path, findings)
                    audit_flow_collection(flow_text, wraw, lineno)
                elif with_field_indent is not None and indent == with_field_indent and wkey == "persist-credentials":
                    current_step["persist_credentials"] = wval.lower()
                elif not wraw:
                    pending_empty_key_indent = indent
                elif not wraw.startswith(('"', "'")):
                    plain_scalar_indent = indent
            idx += 1
            continue

        if in_step_nested_other:
            idx = handle_generic_block_line(stripped, indent, idx, lineno)
            idx += 1
            continue

        if step_field_indent is None and step_dash_indent is not None and indent > step_dash_indent:
            if stripped.startswith("{"):
                flow_text, idx = _collect_flow_block(lines, idx, stripped, rel_path, findings)
                fmap, ferrs = _parse_flow_mapping_checked(flow_text)
                for emsg in ferrs:
                    findings.append(Finding("GOV-004", "error", rel_path, lineno, emsg))
                if "uses" in fmap:
                    if not fmap["uses"]:
                        findings.append(Finding("GOV-004", "error", rel_path, lineno, "步骤 uses 禁止为空标量。"))
                    else:
                        current_step["uses"] = fmap["uses"]
                        current_step["uses_line"] = lineno
                if "with" in fmap and fmap["with"].startswith("{"):
                    wmap, werrs = _parse_flow_mapping_checked(fmap["with"])
                    for emsg in werrs:
                        findings.append(Finding("GOV-004", "error", rel_path, lineno, emsg))
                    if "persist-credentials" in wmap:
                        current_step["persist_credentials"] = wmap["persist-credentials"].lower()
                idx += 1
                continue
            step_field_indent = indent

        if step_field_indent is not None and indent == step_field_indent:
            last_step_scalar_key = None
            kv = _split_yaml_key_value(stripped)
            if kv is not None:
                skey, srest = kv
                sraw = _strip_yaml_inline_comment(srest)
                sval = _unquote_yaml_scalar(sraw)
                if skey == "uses":
                    if not sval or _BLOCK_SCALAR_RE.match(sraw):
                        findings.append(
                            Finding(
                                "GOV-004",
                                "error",
                                rel_path,
                                lineno,
                                "步骤 uses 必须为单行显式标量（禁止折行或块标量绕过 SHA 校验）。",
                            )
                        )
                        if _BLOCK_SCALAR_RE.match(sraw):
                            block_scalar_indent = indent
                    else:
                        current_step["uses"] = sval
                        current_step["uses_line"] = lineno
                        last_step_scalar_key = "uses"
                elif _BLOCK_SCALAR_RE.match(sraw):
                    block_scalar_indent = indent
                elif skey == "with":
                    if sraw.startswith("{"):
                        flow_text, idx = _collect_flow_block(lines, idx, sraw, rel_path, findings)
                        wmap, werrs = _parse_flow_mapping_checked(flow_text)
                        for emsg in werrs:
                            findings.append(Finding("GOV-004", "error", rel_path, lineno, emsg))
                        if "persist-credentials" in wmap:
                            current_step["persist_credentials"] = wmap["persist-credentials"].lower()
                    else:
                        in_step_with = True
                        with_key_indent = indent
                        with_field_indent = None
                elif sraw.startswith(("{", "[")):
                    flow_text, idx = _collect_flow_block(lines, idx, sraw, rel_path, findings)
                    audit_flow_collection(flow_text, sraw, lineno)
                elif not sraw:
                    in_step_nested_other = True
                    nested_other_indent = indent
                    pending_empty_key_indent = indent
                elif not sraw.startswith(('"', "'")):
                    plain_scalar_indent = indent
        elif step_field_indent is not None and indent > step_field_indent and last_step_scalar_key == "uses":
            findings.append(
                Finding("GOV-004", "error", rel_path, lineno, "步骤 uses 禁止使用多行折行标量。")
            )

        idx += 1

    flush_step()

    if block_in_quote is not None:
        findings.append(
            Finding(
                "GOV-004",
                "error",
                rel_path,
                block_quote_start_line,
                "工作流块级多行引号标量在文件末尾未闭合（Fail-Closed）。",
            )
        )

    # GOV-005: 顶层 permissions 与 concurrency
    if top_permissions_line == 0:
        findings.append(
            Finding("GOV-005", "error", rel_path, 0, "工作流顶层缺少显式 permissions 声明（需设为 contents: read）。")
        )
    else:
        if top_permissions_map.get("contents", "").lower() != "read":
            findings.append(
                Finding(
                    "GOV-005",
                    "error",
                    rel_path,
                    top_permissions_line,
                    f"工作流顶层 permissions.contents 必须为 read（当前：{top_permissions_map.get('contents')!r}）。",
                )
            )
        findings.extend(
            _check_permissions_map(rel_path, top_permissions_line, "工作流顶层", top_permissions_map, top_permissions_scalar)
        )

    if not has_top_concurrency:
        findings.append(Finding("GOV-005", "error", rel_path, 0, "工作流顶层必须显式声明 concurrency 并发收敛策略。"))

    if not jobs:
        findings.append(
            Finding("GOV-004", "error", rel_path, 0, "工作流必须声明至少一个合法的块级 Job（禁止空 jobs 或流式绕过）。")
        )

    # 逐 Job 校验 GOV-004 / GOV-005 / GOV-006
    snapshot_write_granted = False
    web_preview_pages_write_granted = False
    for job_id, rec in jobs.items():
        job_name = rec["name"]
        findings.extend(
            _validate_job_name(
                rel_path,
                int(rec["name_line"]),  # type: ignore[arg-type]
                job_id,
                str(job_name) if job_name is not None else "",
            )
        )

        # Job 级 permissions 默认禁止写权限；仅按 ADR-0018 / ADR-0020 放行特定文件与特定 Job 的最小组合。
        job_uses = rec["uses"]
        allowed_job_write_keys: frozenset[str] = frozenset()
        if (
            rel_path == _DOCS_SNAPSHOT_WORKFLOW_PATH
            and not snapshot_write_granted
            and isinstance(rec["permissions_map"], dict)
            and rec["permissions_map"].get("contents", "").lower() == "write"
            and not rec["has_steps"]
            and not rec["has_runs_on"]
            and int(rec["uses_count"]) == 1  # type: ignore[arg-type]
            and isinstance(job_uses, tuple)
            and bool(_DOCS_SNAPSHOT_CALL_RE.match(str(job_uses[0])))
        ):
            snapshot_write_granted = True
            allowed_job_write_keys = frozenset({"contents"})

        condition = rec.get("if_condition")
        jperm_map_for_grant = rec["permissions_map"]
        if (
            rel_path == _WEB_PREVIEW_WORKFLOW_PATH
            and job_id == "deploy"
            and not web_preview_pages_write_granted
            and isinstance(jperm_map_for_grant, dict)
            and set(jperm_map_for_grant.keys()) == {"contents", "pages", "id-token"}
            and str(jperm_map_for_grant.get("contents", "")).lower() == "read"
            and str(jperm_map_for_grant.get("pages", "")).lower() == "write"
            and str(jperm_map_for_grant.get("id-token", "")).lower() == "write"
            and bool(rec["has_steps"])
            and int(rec["uses_count"]) == 0  # type: ignore[arg-type]
            and _is_strict_web_preview_deploy_condition(condition)
        ):
            web_preview_pages_write_granted = True
            allowed_job_write_keys = frozenset({"pages", "id-token"})

        jperm_line = int(rec["permissions_line"])  # type: ignore[arg-type]
        if jperm_line > 0:
            jperm_map = rec["permissions_map"]
            jperm_scalar = rec["permissions_scalar"]
            if (
                not jperm_map
                and jperm_scalar is None
                and not bool(rec.get("permissions_explicit_empty", False))
            ):
                findings.append(
                    Finding(
                        "GOV-005",
                        "error",
                        rel_path,
                        jperm_line,
                        f"Job `{job_id}` 的 permissions 不得留空（撤销全部权限请显式使用 `permissions: {{}}`）。",
                    )
                )
            findings.extend(
                _check_permissions_map(
                    rel_path,
                    jperm_line,
                    f"Job `{job_id}`",
                    jperm_map,  # type: ignore[arg-type]
                    jperm_scalar,  # type: ignore[arg-type]
                    allowed_write_keys=allowed_job_write_keys,
                )
            )

        if isinstance(job_uses, tuple):
            findings.extend(_validate_uses_pinning(rel_path, int(job_uses[1]), str(job_uses[0])))

        if rec["has_steps"]:
            timeout_raw = rec["timeout_minutes"]
            timeout_line = int(rec["timeout_line"])  # type: ignore[arg-type]
            if timeout_raw is None:
                findings.append(
                    Finding(
                        "GOV-006",
                        "error",
                        rel_path,
                        int(rec["line"]),  # type: ignore[arg-type]
                        f"步骤型 Job `{job_id}` 必须显式配置 timeout-minutes（>= 15，推荐 20）。",
                    )
                )
            else:
                try:
                    timeout_val = int(str(timeout_raw))
                except ValueError:
                    timeout_val = -1
                if timeout_val < 15:
                    findings.append(
                        Finding(
                            "GOV-006",
                            "error",
                            rel_path,
                            timeout_line,
                            f"步骤型 Job `{job_id}` 的 timeout-minutes 必须为 >= 15 的整数（当前：{timeout_raw!r}）。",
                        )
                    )

        for step in rec["steps"]:  # type: ignore[index]
            uses = step.get("uses")
            uses_line = int(step.get("uses_line", 0))
            if not isinstance(uses, str) or not uses:
                continue
            findings.extend(_validate_uses_pinning(rel_path, uses_line, uses))
            uses_repo_path = uses.split("@", 1)[0].lower()
            if uses_repo_path == "actions/checkout" or uses_repo_path.startswith("actions/checkout/"):
                if step.get("persist_credentials") != "false":
                    findings.append(
                        Finding(
                            "GOV-005",
                            "error",
                            rel_path,
                            uses_line,
                            "actions/checkout 必须显式配置 with.persist-credentials: false。",
                        )
                    )

    return findings


def _check_workflows(root: Path, rel_files: list[str], ctx: RepoScanContext | None = None) -> list[Finding]:
    findings: list[Finding] = []
    workflow_files = [
        rel
        for rel in rel_files
        if rel.startswith(".github/workflows/") and (rel.endswith(".yml") or rel.endswith(".yaml"))
    ]
    if not workflow_files:
        findings.append(
            Finding(
                "GOV-004",
                "error",
                ".github/workflows",
                0,
                "未发现任何 GitHub Actions 工作流文件（需包含 .github/workflows/ci.yml）。",
            )
        )
        return findings

    for rel in workflow_files:
        # G8-09: 直接从原始字节解码，保证全链路仅由 _check_single_workflow 执行单次前导 BOM 剥离，杜绝双 BOM 绕过
        raw_bytes = ctx.read_bytes(rel) if ctx is not None else (root / rel).read_bytes()
        text = raw_bytes.decode("utf-8", errors="replace")
        findings.extend(_check_single_workflow(rel, text))
    return findings


def run_repo_governance_checks(
    root: Path,
    rel_files: list[str],
    ctx: RepoScanContext | None = None,
) -> list[Finding]:
    """执行全仓 GOV-001 ~ GOV-006 检查。"""
    findings: list[Finding] = []
    findings.extend(_check_repo_standard_and_meta(root))
    findings.extend(_check_bilingual_readme(root))
    findings.extend(_check_workflows(root, rel_files, ctx=ctx))
    return findings
