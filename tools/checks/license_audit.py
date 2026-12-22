# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""规则组 C（LIC-001 ~ LIC-004）：AGPLv3 附加条款完整性、第一方许可头与资产台账对账。"""

from __future__ import annotations

import re
from pathlib import Path

from .common import EXPECTED_LICENSE, EXPECTED_TERMS_VERSION, Finding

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


def _is_first_party_source(rel: str) -> bool:
    if rel.startswith("tests/fixtures/"):
        return False
    if rel.startswith("tools/repo_maintenance_hooks/"):
        return True
    suffix = Path(rel).suffix.lower()
    if suffix not in _FIRST_PARTY_SOURCE_EXTS:
        return False
    if rel.startswith("addons/"):
        return rel.startswith("addons/starweave/")
    return rel.startswith(("tools/", "tests/", "samples/"))


def _split_ledger_sections(text: str) -> dict[int, str]:
    """提取 ASSETS_LICENSES.md 的四分区正文。"""
    markers = (
        (1, "## 一、"),
        (2, "## 二、"),
        (3, "## 三、"),
        (4, "## 四、"),
    )
    positions: list[tuple[int, int]] = []
    for num, marker in markers:
        pos = text.find(marker)
        if pos != -1:
            positions.append((num, pos))
    positions.sort(key=lambda item: item[1])
    sections: dict[int, str] = {}
    for idx, (num, start) in enumerate(positions):
        end = positions[idx + 1][1] if idx + 1 < len(positions) else len(text)
        sections[num] = text[start:end]
    return sections


def _check_license_files(root: Path) -> list[Finding]:
    findings: list[Finding] = []
    for rel, required_marker in _REQUIRED_LICENSE_FILES:
        path = root / rel
        if not path.is_file():
            findings.append(Finding("LIC-001", "error", rel, 0, f"缺少必需许可或台账文件：{rel}"))
            continue
        content = path.read_text(encoding="utf-8", errors="replace")
        if required_marker not in content:
            findings.append(
                Finding(
                    "LIC-001",
                    "error",
                    rel,
                    0,
                    f"{rel} 缺少预期版本或核心标识：{required_marker!r}",
                )
            )
    return findings


def _check_first_party_headers(root: Path, rel_files: list[str]) -> list[Finding]:
    findings: list[Finding] = []
    for rel in rel_files:
        if not _is_first_party_source(rel):
            continue
        text = (root / rel).read_text(encoding="utf-8", errors="replace")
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
    sections = _split_ledger_sections(ledger_text)

    # LIC-003: 四分区完整性与 AI 工具边界
    for sec_num in (1, 2, 3, 4):
        if sec_num not in sections:
            findings.append(
                Finding("LIC-003", "error", "ASSETS_LICENSES.md", 0, f"ASSETS_LICENSES.md 缺少第 {sec_num} 分区标题。")
            )

    sec2 = sections.get(2, "")
    if sec2:
        for offset, line in enumerate(sec2.splitlines(), start=1):
            if not line.lstrip().startswith("|"):
                continue
            for label in _CONSENT_LABELS_FORBIDDEN_IN_AI:
                if label in line:
                    findings.append(
                        Finding(
                            "LIC-003",
                            "error",
                            "ASSETS_LICENSES.md",
                            0,
                            f"第二分区（AI 工具）表格第 {offset} 行违规出现附加条款同意状态标签：{label}",
                            hint="依据附加条款第 1.4/1.8 款，严禁对 AI 工具或技术账户赋予附加条款同意状态。",
                        )
                    )

    # LIC-004: 第三方 addons/ 目录双向对账
    sec3 = sections.get(3, "")
    addons_dir = root / "addons"
    if addons_dir.is_dir():
        third_party_addons = sorted(
            p.name
            for p in addons_dir.iterdir()
            if p.is_dir() and p.name != "starweave" and not p.name.startswith(".")
        )
        for addon_name in third_party_addons:
            addon_rel = f"addons/{addon_name}"
            if addon_name not in sec3 and addon_rel not in sec3:
                findings.append(
                    Finding(
                        "LIC-004",
                        "error",
                        addon_rel,
                        0,
                        f"第三方插件目录 {addon_rel} 未在 ASSETS_LICENSES.md 第三分区登记。",
                        hint="引入任何第三方 addons/ 插件前，须完整登记于第三分区并标注不适用附加条款。",
                    )
                )
            if _UPSTREAM_NA_LABEL not in sec3:
                findings.append(
                    Finding(
                        "LIC-004",
                        "error",
                        "ASSETS_LICENSES.md",
                        0,
                        f"存在第三方插件 {addon_rel}，但第三分区缺少标准标签 {_UPSTREAM_NA_LABEL}。",
                    )
                )
            if addon_name not in notices_text and addon_rel not in notices_text:
                findings.append(
                    Finding(
                        "LIC-004",
                        "error",
                        "THIRD_PARTY_NOTICES.md",
                        0,
                        f"第三方插件目录 {addon_rel} 未同步登记于 THIRD_PARTY_NOTICES.md。",
                    )
                )
            addon_root = addons_dir / addon_name
            has_upstream_license = any(
                child.is_file() and _LICENSE_DOC_RE.match(child.name)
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

    # LIC-004: 独立资产与第四分区对账
    sec4 = sections.get(4, "")
    for rel in rel_files:
        if rel.startswith("tests/fixtures/"):
            continue
        if rel.startswith("addons/") and not rel.startswith("addons/starweave/"):
            continue
        suffix = Path(rel).suffix.lower()
        if suffix not in _INDEPENDENT_ASSET_EXTS:
            continue
        name = Path(rel).name
        parent = Path(rel).parent.as_posix()
        if rel not in sec4 and name not in sec4 and (parent == "." or parent not in sec4):
            findings.append(
                Finding(
                    "LIC-004",
                    "error",
                    rel,
                    0,
                    f"独立美术/字体/音频资产 {rel} 未在 ASSETS_LICENSES.md 第四分区登记。",
                    hint="新增独立资产须登记于 ASSETS_LICENSES.md 第四分区并核验与 AGPLv3 附加条款的相容性。",
                )
            )

    return findings


def run_license_audit_checks(root: Path, rel_files: list[str]) -> list[Finding]:
    """执行全仓 LIC-001 ~ LIC-004 检查。"""
    findings: list[Finding] = []
    findings.extend(_check_license_files(root))
    findings.extend(_check_first_party_headers(root, rel_files))
    findings.extend(_check_ledger_and_third_party(root, rel_files))
    return findings
