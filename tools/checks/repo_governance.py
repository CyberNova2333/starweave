# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""规则组 B（GOV-001 ~ GOV-006）：仓库标准元数据、双语 README 与 GitHub Actions 基线校验。"""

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
)

_PINNED_SHA_USES_RE = re.compile(r"^[^@\s]+@[0-9a-f]{40}$")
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


def _strip_yaml_comment(value: str) -> str:
    """移除 YAML 标量值行尾注释，保留引号内部字符。"""
    in_quote: str | None = None
    out: list[str] = []
    for i, ch in enumerate(value):
        if in_quote:
            out.append(ch)
            if ch == in_quote:
                in_quote = None
            continue
        if ch in ('"', "'"):
            in_quote = ch
            out.append(ch)
            continue
        if ch == "#" and (i == 0 or value[i - 1].isspace()):
            break
        out.append(ch)
    result = "".join(out).strip()
    if len(result) >= 2 and result[0] == result[-1] and result[0] in ('"', "'"):
        return result[1:-1].strip()
    return result


def _check_repo_standard_and_meta(root: Path) -> list[Finding]:
    findings: list[Finding] = []
    std_rel = ".github/repo-standard.json"
    meta_rel = "meta.json"
    std_path = root / std_rel
    meta_path = root / meta_rel

    std_data: dict[str, object] | None = None
    meta_data: dict[str, object] | None = None

    if not std_path.is_file():
        findings.append(
            Finding(
                rule_id="GOV-001",
                severity="error",
                path=std_rel,
                line=0,
                message="缺少仓库标准元数据文件 .github/repo-standard.json。",
            )
        )
    else:
        try:
            loaded = json.loads(std_path.read_text(encoding="utf-8"))
            if not isinstance(loaded, dict):
                raise ValueError("根节点必须为 JSON 对象")
            std_data = loaded
        except (OSError, ValueError) as exc:
            findings.append(
                Finding(
                    rule_id="GOV-001",
                    severity="error",
                    path=std_rel,
                    line=0,
                    message=f".github/repo-standard.json 解析失败：{exc}",
                )
            )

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
            findings.append(
                Finding("GOV-001", "error", std_rel, 0, "description 必须为 8–160 字符的单行中文描述。")
            )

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
        if not isinstance(workflows, dict) or not set(workflows.keys()).issubset({"ci", "docsPages"}) or "ci" not in workflows:
            findings.append(Finding("GOV-001", "error", std_rel, 0, "workflows 必须声明 ci（且仅允许 ci 与 docsPages）。"))
        else:
            ci_rel = workflows.get("ci")
            if not isinstance(ci_rel, str) or not _WORKFLOW_PATH_RE.match(ci_rel) or not (root / ci_rel).is_file():
                findings.append(
                    Finding("GOV-001", "error", std_rel, 0, f"workflows.ci 路径无效或文件不存在：{ci_rel!r}")
                )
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
        if meta_data.get("schemaVersion") != 1:
            findings.append(Finding("GOV-002", "error", meta_rel, 0, "meta.json 的 schemaVersion 必须为 1。"))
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

    # 跨文件共享事实强对账（保留双方独立 category 枚举，符合 ADR-0002）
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
    for match in re.finditer(r"!?\[[^\]]*\]\(([^)]+)\)", text):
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

    zh_text = zh_path.read_text(encoding="utf-8")
    en_text = en_path.read_text(encoding="utf-8")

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

        # 校验全部相对路径链接必须指向真实存在的文件（严禁断链或目录链接）
        for raw_target in _extract_readme_links(text):
            target = raw_target.strip()
            if target.startswith("<") and target.endswith(">"):
                target = target[1:-1].strip()
            target = target.split()[0].split("#", 1)[0].split("?", 1)[0]
            if not target or target.startswith("#"):
                continue
            if re.match(r"^(?:https?:|mailto:|tel:|data:)", target, re.IGNORECASE):
                continue
            candidate = (root / target.lstrip("/")) if target.startswith("/") else (root / target)
            if not candidate.is_file():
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
        findings.append(
            Finding("GOV-006", "error", rel_path, lineno, f"Job `{job_id}` 的 name 禁止包含表达式：{job_name}")
        )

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
            Finding(
                "GOV-006",
                "error",
                rel_path,
                lineno,
                f"Job `{job_id}` 的 name 应使用简体中文短语：{job_name}",
            )
        )

    return findings


def _check_single_workflow(rel_path: str, text: str) -> list[Finding]:
    """纯标准库缩进解析 GitHub Actions YAML，校验 GOV-004 ~ GOV-006。"""
    findings: list[Finding] = []
    lines = text.splitlines()

    top_permissions_line = 0
    top_permissions_contents: str | None = None
    top_permissions_has_write = False
    has_top_concurrency = False

    in_top_section: str | None = None
    jobs: dict[str, dict[str, object]] = {}
    current_job: str | None = None
    job_indent: int | None = None
    in_steps = False
    steps_indent: int | None = None
    current_step: dict[str, object] | None = None
    in_step_with = False
    with_indent: int | None = None

    def flush_step() -> None:
        nonlocal current_step, in_step_with, with_indent
        if current_job is not None and current_step is not None:
            jobs[current_job]["steps"].append(current_step)  # type: ignore[index]
        current_step = None
        in_step_with = False
        with_indent = None

    for lineno, raw_line in enumerate(lines, start=1):
        stripped = raw_line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        indent = len(raw_line) - len(raw_line.lstrip(" "))

        # 顶层键（indent == 0）
        if indent == 0:
            flush_step()
            current_job = None
            in_steps = False
            in_top_section = None
            if ":" in stripped:
                key, _, rest = stripped.partition(":")
                key = key.strip()
                val = _strip_yaml_comment(rest)
                if key == "permissions":
                    in_top_section = "permissions"
                    top_permissions_line = lineno
                    if val:
                        if "write" in val.lower():
                            top_permissions_has_write = True
                        m_inline = re.search(r"contents\s*:\s*([A-Za-z-]+)", val)
                        if m_inline:
                            top_permissions_contents = m_inline.group(1)
                elif key == "concurrency":
                    in_top_section = "concurrency"
                    has_top_concurrency = True
                elif key == "jobs":
                    in_top_section = "jobs"
            continue

        if in_top_section == "permissions":
            if ":" in stripped:
                pkey, _, prest = stripped.partition(":")
                pkey = pkey.strip()
                pval = _strip_yaml_comment(prest).lower()
                if pkey == "contents":
                    top_permissions_contents = pval
                if pval == "write":
                    top_permissions_has_write = True
            continue

        if in_top_section != "jobs":
            continue

        # jobs 内部解析
        if job_indent is None:
            job_indent = indent

        if indent == job_indent and ":" in stripped and not stripped.startswith("-"):
            flush_step()
            in_steps = False
            job_id = stripped.partition(":")[0].strip()
            current_job = job_id
            jobs[job_id] = {
                "line": lineno,
                "name": None,
                "name_line": lineno,
                "timeout_minutes": None,
                "timeout_line": lineno,
                "uses": None,
                "has_steps": False,
                "steps": [],
            }
            continue

        if current_job is None:
            continue

        job_rec = jobs[current_job]

        if in_steps and steps_indent is not None and indent < steps_indent:
            flush_step()
            in_steps = False

        if not in_steps:
            if ":" in stripped and not stripped.startswith("-"):
                jkey, _, jrest = stripped.partition(":")
                jkey = jkey.strip()
                jval = _strip_yaml_comment(jrest)
                if jkey == "name":
                    job_rec["name"] = jval
                    job_rec["name_line"] = lineno
                elif jkey == "timeout-minutes":
                    job_rec["timeout_minutes"] = jval
                    job_rec["timeout_line"] = lineno
                elif jkey == "uses":
                    job_rec["uses"] = (jval, lineno)
                elif jkey == "steps":
                    job_rec["has_steps"] = True
                    in_steps = True
                    steps_indent = indent + 1
            continue

        # steps 内部解析
        if stripped.startswith("- ") or stripped == "-":
            flush_step()
            steps_indent = indent
            current_step = {
                "line": lineno,
                "uses": None,
                "uses_line": lineno,
                "persist_credentials": None,
            }
            after_dash = stripped[1:].strip()
            if after_dash and ":" in after_dash:
                skey, _, srest = after_dash.partition(":")
                skey = skey.strip()
                sval = _strip_yaml_comment(srest)
                if skey == "uses":
                    current_step["uses"] = sval
                    current_step["uses_line"] = lineno
                elif skey == "with":
                    in_step_with = True
                    with_indent = indent + 2
            continue

        if current_step is None:
            continue

        if in_step_with and with_indent is not None and indent < with_indent:
            in_step_with = False
            with_indent = None

        if in_step_with:
            if ":" in stripped:
                wkey, _, wrest = stripped.partition(":")
                if wkey.strip() == "persist-credentials":
                    current_step["persist_credentials"] = _strip_yaml_comment(wrest).lower()
            continue

        if ":" in stripped:
            skey, _, srest = stripped.partition(":")
            skey = skey.strip()
            sval = _strip_yaml_comment(srest)
            if skey == "uses":
                current_step["uses"] = sval
                current_step["uses_line"] = lineno
            elif skey == "with":
                in_step_with = True
                with_indent = indent + 1

    flush_step()

    # GOV-005: 顶层 permissions 与 concurrency
    if top_permissions_line == 0:
        findings.append(
            Finding("GOV-005", "error", rel_path, 0, "工作流顶层缺少显式 permissions 声明（需设为 contents: read）。")
        )
    else:
        if top_permissions_contents != "read":
            findings.append(
                Finding(
                    "GOV-005",
                    "error",
                    rel_path,
                    top_permissions_line,
                    f"工作流顶层 permissions.contents 必须为 read（当前：{top_permissions_contents!r}）。",
                )
            )
        if top_permissions_has_write:
            findings.append(
                Finding(
                    "GOV-005",
                    "error",
                    rel_path,
                    top_permissions_line,
                    "工作流顶层 permissions 不得授予未批准的 write 权限。",
                )
            )

    if not has_top_concurrency:
        findings.append(Finding("GOV-005", "error", rel_path, 0, "工作流顶层必须显式声明 concurrency 并发收敛策略。"))

    # 逐 Job 校验 GOV-004 / GOV-005 / GOV-006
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

        job_uses = rec["uses"]
        if isinstance(job_uses, tuple):
            uses_val, uses_line = job_uses
            if not uses_val.startswith("./") and not uses_val.startswith("docker://"):
                if not _PINNED_SHA_USES_RE.match(uses_val):
                    findings.append(
                        Finding(
                            "GOV-004",
                            "error",
                            rel_path,
                            uses_line,
                            f"外部工作流 uses 必须固定到 40 位完整 commit SHA：{uses_val}",
                        )
                    )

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
            if not uses.startswith("./") and not uses.startswith("docker://"):
                if not _PINNED_SHA_USES_RE.match(uses):
                    findings.append(
                        Finding(
                            "GOV-004",
                            "error",
                            rel_path,
                            uses_line,
                            f"外部 Action 必须固定到 40 位完整 commit SHA：{uses}",
                            hint="格式示例：actions/checkout@<40位SHA> # v7.0.1",
                        )
                    )
            if uses.startswith("actions/checkout@"):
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


def _check_workflows(root: Path, rel_files: list[str]) -> list[Finding]:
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
        text = (root / rel).read_text(encoding="utf-8", errors="replace")
        findings.extend(_check_single_workflow(rel, text))
    return findings


def run_repo_governance_checks(root: Path, rel_files: list[str]) -> list[Finding]:
    """执行全仓 GOV-001 ~ GOV-006 检查。"""
    findings: list[Finding] = []
    findings.extend(_check_repo_standard_and_meta(root))
    findings.extend(_check_bilingual_readme(root))
    findings.extend(_check_workflows(root, rel_files))
    return findings
