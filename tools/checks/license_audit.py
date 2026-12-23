# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""规则组 C（LIC-001 ~ LIC-004）：AGPLv3 附加条款完整性、第一方许可头与严格表格化资产台账对账。"""

from __future__ import annotations

import re
from pathlib import Path

from .common import (
    EXPECTED_LICENSE,
    EXPECTED_TERMS_VERSION,
    Finding,
    RepoScanContext,
    is_third_party_addon_file,
    split_lf_lines,
)

_REQUIRED_LICENSE_FILES = (
    ("LICENSE", "GNU AFFERO GENERAL PUBLIC LICENSE"),
    ("LICENSE-ADDITIONAL_TERMS-zh-CN.md", EXPECTED_TERMS_VERSION),
    ("LICENSE-ADDITIONAL_TERMS-en.md", EXPECTED_TERMS_VERSION),
    ("IMPLEMENTATION-GUIDE.zh-en.md", EXPECTED_TERMS_VERSION),
    ("ASSETS_LICENSES.md", EXPECTED_TERMS_VERSION),
    ("THIRD_PARTY_NOTICES.md", "ASSETS_LICENSES.md"),
)

_FIRST_PARTY_SOURCE_EXTS = frozenset({".py", ".gd"})
_INDEPENDENT_ASSET_EXTS = frozenset(
    {
        ".ttf",
        ".otf",
        ".woff",
        ".woff2",
        ".png",
        ".jpg",
        ".jpeg",
        ".webp",
        ".svg",
        ".ogg",
        ".wav",
        ".mp3",
    }
)
_CONSENT_LABELS_FORBIDDEN_IN_AI = (
    "[附加条款：已明确同意]",
    "[Additional terms: Express agreement recorded]",
    "[附加条款：未发表意见]",
    "[Additional terms: No recorded position]",
)
_UPSTREAM_NA_LABEL = "[附加条款：不适用（遵循原上游许可证）]"
_LICENSE_DOC_RE = re.compile(r"^(?:license|copying|notice|unlicense|mit|apache)", re.IGNORECASE)
_LICENSE_DOC_EXTS = frozenset({"", ".txt", ".md", ".rst", ".license"})
_TABLE_SEP_CELL_RE = re.compile(r"^:?-{2,}:?$")
_COMP_ID_RE = re.compile(r"`([A-Za-z0-9_-]+)`")


def _is_first_party_source(rel: str) -> bool:
    if rel.startswith("tests/fixtures/"):
        return False
    if rel.startswith("tools/repo_maintenance_hooks/"):
        return True
    suffix = Path(rel).suffix.lower()
    if suffix not in _FIRST_PARTY_SOURCE_EXTS:
        return False
    if rel.startswith("addons/"):
        return not is_third_party_addon_file(rel)
    return rel.startswith(("tools/", "tests/", "samples/"))


_LEDGER_SECTION_RE = re.compile(r"^##\s+([一二三四])、", re.MULTILINE)
_CN_SECTION_MAP = {"一": 1, "二": 2, "三": 3, "四": 4}


def _split_ledger_sections(text: str) -> tuple[dict[int, str], list[int]]:
    """严格按行首二级标题 `^## [一二三四]、` 切分四分区，剥离前导 BOM 并报告重复分区。"""
    norm = text.removeprefix("\ufeff").replace("\r\n", "\n").replace("\r", "\n")
    matches = list(_LEDGER_SECTION_RE.finditer(norm))
    sections: dict[int, str] = {}
    duplicates: list[int] = []
    for idx, m in enumerate(matches):
        sec_num = _CN_SECTION_MAP[m.group(1)]
        start = m.start()
        end = matches[idx + 1].start() if idx + 1 < len(matches) else len(norm)
        if sec_num in sections:
            duplicates.append(sec_num)
            sections[sec_num] += "\n" + norm[start:end]
        else:
            sections[sec_num] = norm[start:end]
    return sections, duplicates


def _extract_table_data_rows(markdown_section: str) -> list[list[str]]:
    """仅提取 Markdown 表格真实数据行（严格跳过表头、分隔行、说明文字与占位空行）。"""
    rows: list[list[str]] = []
    lines = split_lf_lines(markdown_section)
    i = 0
    while i < len(lines):
        line = lines[i].strip()
        if line.startswith("|") and i + 1 < len(lines):
            next_line = lines[i + 1].strip()
            if next_line.startswith("|"):
                sep_cells = [c.strip() for c in next_line.strip("|").split("|")]
                if sep_cells and all(_TABLE_SEP_CELL_RE.match(c) for c in sep_cells):
                    # 确认 i 为表头、i+1 为分隔行，读取后续数据行
                    i += 2
                    while i < len(lines) and lines[i].strip().startswith("|"):
                        row_text = lines[i].strip()
                        cells = [c.strip() for c in row_text.strip("|").split("|")]
                        joined = " ".join(cells)
                        if "当前暂无" not in joined and not all(c in ("", "—", "-") for c in cells):
                            rows.append(cells)
                        i += 1
                    continue
        i += 1
    return rows


def _row_matches_addon(cells: list[str], addon_name: str, addon_rel: str) -> bool:
    """仅匹配规范仓库相对路径 `addons/<addon_name>`（允许可选尾部 `/`），严禁裸词跨列搭便车。"""
    del addon_name
    rel_re = re.compile(rf"(?<![A-Za-z0-9_./-]){re.escape(addon_rel)}/?(?![A-Za-z0-9_./-])")
    return any(bool(rel_re.search(cell)) for cell in cells)


def _check_license_files(root: Path) -> list[Finding]:
    findings: list[Finding] = []
    for rel, required_marker in _REQUIRED_LICENSE_FILES:
        path = root / rel
        if not path.is_file():
            findings.append(Finding("LIC-001", "error", rel, 0, f"缺少必需许可或台账文件：{rel}"))
            continue
        content = path.read_text(encoding="utf-8", errors="replace")
        if required_marker not in content:
            findings.append(Finding("LIC-001", "error", rel, 0, f"{rel} 缺少预期版本或核心标识：{required_marker!r}"))
    return findings


def _check_first_party_headers(root: Path, rel_files: list[str], ctx: RepoScanContext | None = None) -> list[Finding]:
    findings: list[Finding] = []
    for rel in rel_files:
        if not _is_first_party_source(rel):
            continue
        text = ctx.read_text(rel) if ctx is not None else (root / rel).read_text(encoding="utf-8", errors="replace")
        head = "\n".join(text.splitlines()[:20])
        has_spdx = f"SPDX-License-Identifier: {EXPECTED_LICENSE}" in head
        has_terms = "LICENSE-ADDITIONAL_TERMS-zh-CN.md" in head
        if not has_spdx or not has_terms:
            findings.append(
                Finding(
                    "LIC-002",
                    "error",
                    rel,
                    1,
                    "第一方源码前 20 行缺少 AGPL-3.0-only SPDX 标识或附加条款文件引用。",
                    hint="请在文件头部声明 `SPDX-License-Identifier: AGPL-3.0-only` 并指向根目录 `LICENSE-ADDITIONAL_TERMS-zh-CN.md`。",
                )
            )
    return findings


def _check_ledger_and_third_party(root: Path, rel_files: list[str]) -> list[Finding]:
    findings: list[Finding] = []
    ledger_path = root / "ASSETS_LICENSES.md"
    notices_path = root / "THIRD_PARTY_NOTICES.md"
    if not ledger_path.is_file():
        return findings

    ledger_text = ledger_path.read_text(encoding="utf-8", errors="replace")
    notices_text = notices_path.read_text(encoding="utf-8", errors="replace") if notices_path.is_file() else ""
    sections, duplicate_secs = _split_ledger_sections(ledger_text)

    # LIC-003: 四分区完整性（无缺失、无重复）与 AI 工具边界（覆盖第二分区全部内容行，不限首字符 `|`）
    for dup_num in sorted(set(duplicate_secs)):
        findings.append(
            Finding("LIC-003", "error", "ASSETS_LICENSES.md", 0, f"ASSETS_LICENSES.md 存在重复的第 {dup_num} 分区标题。")
        )
    for sec_num in (1, 2, 3, 4):
        if sec_num not in sections:
            findings.append(Finding("LIC-003", "error", "ASSETS_LICENSES.md", 0, f"ASSETS_LICENSES.md 缺少第 {sec_num} 分区标题。"))

    sec2 = sections.get(2, "")
    if sec2:
        for offset, line in enumerate(split_lf_lines(sec2), start=1):
            for label in _CONSENT_LABELS_FORBIDDEN_IN_AI:
                if label in line:
                    findings.append(
                        Finding(
                            "LIC-003",
                            "error",
                            "ASSETS_LICENSES.md",
                            0,
                            f"第二分区（AI 工具）第 {offset} 行违规出现附加条款同意状态标签：{label}",
                            hint="依据附加条款第 1.4/1.8 款，严禁对 AI 工具或技术账户赋予附加条款同意状态。",
                        )
                    )

    # LIC-004: 仅基于真实表格数据行执行第三方 addons/ 双向对账（不被说明段落与占位行欺骗）
    sec3_rows = _extract_table_data_rows(sections.get(3, ""))
    notices_rows = _extract_table_data_rows(notices_text)

    addons_dir = root / "addons"
    if addons_dir.is_dir():
        for child in sorted(addons_dir.iterdir(), key=lambda p: p.name):
            if not child.is_dir():
                findings.append(
                    Finding(
                        "LIC-004",
                        "error",
                        f"addons/{child.name}",
                        0,
                        f"禁止在 addons/ 根目录放置散落文件：addons/{child.name}。",
                        hint="addons/ 下仅允许 addons/starweave/ 及已登记的第三方插件子目录（addons/<plugin>/）。",
                    )
                )
        third_party_addons = sorted(
            p.name
            for p in addons_dir.iterdir()
            if p.is_dir() and p.name != "starweave"
        )
        for addon_name in third_party_addons:
            addon_rel = f"addons/{addon_name}"
            matched_rows = [row for row in sec3_rows if _row_matches_addon(row, addon_name, addon_rel)]
            if not matched_rows:
                findings.append(
                    Finding(
                        "LIC-004",
                        "error",
                        addon_rel,
                        0,
                        f"第三方插件目录 {addon_rel} 未在 ASSETS_LICENSES.md 第三分区表格数据行中登记。",
                        hint="须在第三分区 3.1/3.2 真实表格行登记并标注不适用附加条款，说明段落不计入登记。",
                    )
                )
            else:
                # 校验该组件对应的 3.2 表格行（同组件编号或同行）携带标准不适用标签
                comp_ids: set[str] = set()
                for row in matched_rows:
                    if row:
                        for cid in _COMP_ID_RE.findall(row[0]):
                            comp_ids.add(cid)
                has_na_label = any(_UPSTREAM_NA_LABEL in " ".join(r) for r in matched_rows)
                if not has_na_label and comp_ids:
                    for row in sec3_rows:
                        if (
                            row
                            and bool(comp_ids & set(_COMP_ID_RE.findall(row[0])))
                            and _UPSTREAM_NA_LABEL in " ".join(row)
                        ):
                            has_na_label = True
                            break
                if not has_na_label:
                    findings.append(
                        Finding(
                            "LIC-004",
                            "error",
                            "ASSETS_LICENSES.md",
                            0,
                            f"第三方插件 {addon_rel} 对应的第三分区表格行缺少标准标签 {_UPSTREAM_NA_LABEL}。",
                        )
                    )

            if not any(_row_matches_addon(row, addon_name, addon_rel) for row in notices_rows):
                findings.append(
                    Finding(
                        "LIC-004",
                        "error",
                        "THIRD_PARTY_NOTICES.md",
                        0,
                        f"第三方插件目录 {addon_rel} 未在 THIRD_PARTY_NOTICES.md 表格数据行中登记。",
                    )
                )

            addon_root = addons_dir / addon_name
            has_upstream_license = any(
                child.is_file()
                and child.suffix.lower() in _LICENSE_DOC_EXTS
                and _LICENSE_DOC_RE.match(child.name)
                and child.stat().st_size > 0
                for child in addon_root.rglob("*")
            )
            if not has_upstream_license:
                findings.append(
                    Finding(
                        "LIC-004",
                        "error",
                        addon_rel,
                        0,
                        f"第三方插件目录 {addon_rel} 缺少随包保留的原始完整许可证文件（如 LICENSE / COPYING）。",
                    )
                )

    # LIC-004: 独立资产与第四分区真实表格数据行精确对账（移除宽松 parent 匹配漏洞）
    sec4_rows = _extract_table_data_rows(sections.get(4, ""))
    sec4_cells = [" ".join(row) for row in sec4_rows]
    for rel in rel_files:
        if rel.startswith("tests/fixtures/"):
            continue
        if is_third_party_addon_file(rel):
            continue
        suffix = Path(rel).suffix.lower()
        if suffix not in _INDEPENDENT_ASSET_EXTS:
            continue
        parent = Path(rel).parent.as_posix()
        explicit_dir_glob = f"`{parent}/*`" if parent != "." else ""
        rel_re = re.compile(rf"(?<![A-Za-z0-9_./-]){re.escape(rel)}(?![A-Za-z0-9_./-])")
        matched = any(
            bool(rel_re.search(row_text))
            or (explicit_dir_glob and explicit_dir_glob in row_text)
            for row_text in sec4_cells
        )
        if not matched:
            findings.append(
                Finding(
                    "LIC-004",
                    "error",
                    rel,
                    0,
                    f"独立美术/字体/音频资产 {rel} 未在 ASSETS_LICENSES.md 第四分区表格数据行精确登记。",
                    hint="请在第四分区表格行精确登记该文件路径（或显式目录通配条目）。",
                )
            )

    return findings


def run_license_audit_checks(
    root: Path,
    rel_files: list[str],
    ctx: RepoScanContext | None = None,
) -> list[Finding]:
    """执行全仓 LIC-001 ~ LIC-004 检查。"""
    findings: list[Finding] = []
    findings.extend(_check_license_files(root))
    findings.extend(_check_first_party_headers(root, rel_files, ctx=ctx))
    findings.extend(_check_ledger_and_third_party(root, rel_files))
    return findings
