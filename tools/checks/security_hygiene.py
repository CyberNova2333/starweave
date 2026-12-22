# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""规则组 A（SEC-001 ~ SEC-006）：安全凭证、本机路径、隐私卫生、Godot 脏文件与大文件拦截。"""

from __future__ import annotations

import re
from pathlib import Path

from .common import (
    MAX_FILE_SIZE_BYTES,
    Finding,
    is_probably_binary,
    iter_lines_numbered,
    load_allowlist,
    sha256_bytes,
)

# 通过拼接构造敏感模式，避免静态规则文件自身误触发扫描
_PEM_HEADER_RE = re.compile(r"-----" + r"BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY" + r"-----")
_GH_TOKEN_RE = re.compile(
    r"\b(?:"
    + r"ghp_[A-Za-z0-9]{20,}"
    + r"|github_pat_[A-Za-z0-9_]{20,}"
    + r"|gho_[A-Za-z0-9]{20,}"
    + r"|ghs_[A-Za-z0-9]{20,}"
    + r"|ghu_[A-Za-z0-9]{20,}"
    + r")\b"
)
_AWS_KEY_RE = re.compile(r"\bAKIA[0-9A-Z]{16}\b")
_GENERIC_SECRET_RE = re.compile(
    r"(?i)\b(?:api[_-]?key|secret[_-]?key|access[_-]?token|private[_-]?key|client[_-]?secret|auth[_-]?token)\b"
    r"\s*[:=]\s*[\"']([A-Za-z0-9/+_=-]{16,})[\"']"
)
_PLACEHOLDER_VALUE_RE = re.compile(
    r"(?i)(?:example|dummy|sample|placeholder|changeme|your[_-]|xxxx|0000|123456|test[_-]?token|fake)"
)

_HOST_PATH_PATTERNS = (
    re.compile(r"(?<![A-Za-z0-9_])/" + r"home/([A-Za-z0-9._-]+)/"),
    re.compile(r"(?<![A-Za-z0-9_])/" + r"Users/([A-Za-z0-9._-]+)/"),
    re.compile(r"(?<![A-Za-z0-9_])[A-Za-z]:\\" + r"Users\\([A-Za-z0-9._-]+)\\"),
)
_GENERIC_USERNAMES = frozenset({"user", "username", "yourname", "example", "name"})

_EMAIL_RE = re.compile(r"\b([A-Za-z0-9._%+-]+)@([A-Za-z0-9.-]+\.[A-Za-z]{2,})\b")
_ALLOWED_EMAIL_DOMAINS = frozenset(
    {
        "users.noreply.github.com",
        "example.com",
        "example.org",
        "example.net",
    }
)
_ALLOWED_EXACT_EMAILS = frozenset(
    {
        "noreply@google.com",
        "noreply@anthropic.com",
        "noreply@openai.com",
        "noreply@github.com",
        "noreply@z.ai",
    }
)
_CN_PHONE_RE = re.compile(r"(?<![0-9A-Za-z_.-])1[3-9]\d{9}(?![0-9A-Za-z_.-])")
_PRIVATE_ENDPOINT_RE = re.compile(
    r"\b(?:https?|ssh|tcp|udp|ws|wss)://(?:10\.\d{1,3}|192\.168|172\.(?:1[6-9]|2\d|3[0-1]))\.\d{1,3}\.\d{1,3}(?::\d+)?"
)

_SKIP_EMAIL_FILES = frozenset(
    {
        "LICENSE",
        "LICENSE-ADDITIONAL_TERMS-zh-CN.md",
        "LICENSE-ADDITIONAL_TERMS-en.md",
        "IMPLEMENTATION-GUIDE.zh-en.md",
    }
)

_FORBIDDEN_DIR_PREFIXES = (".godot/", ".import/", ".mono/")
_FORBIDDEN_EXACT_NAMES = frozenset(
    {
        "export_credentials.cfg",
        ".env",
        ".DS_Store",
        "Thumbs.db",
    }
)
_FORBIDDEN_EXTENSIONS = (".tmp", ".pem", ".key", ".p12")


def check_forbidden_path(rel_path: str) -> Finding | None:
    """检查路径是否属于 Godot 脏文件或高风险敏感文件（SEC-004）。"""
    norm = rel_path.replace("\\", "/")
    name = Path(norm).name

    for prefix in _FORBIDDEN_DIR_PREFIXES:
        if norm.startswith(prefix) or f"/{prefix}" in norm:
            return Finding(
                rule_id="SEC-004",
                severity="error",
                path=norm,
                line=0,
                message=f"禁止提交 Godot 运行/导入缓存目录文件：{norm}",
                hint="请从暂存区或仓库移除缓存目录，并确保 .gitignore 生效。",
            )

    if name in _FORBIDDEN_EXACT_NAMES or name.startswith(".env."):
        return Finding(
            rule_id="SEC-004",
            severity="error",
            path=norm,
            line=0,
            message=f"禁止提交敏感配置或系统脏文件：{norm}",
            hint="请移除该文件；凭据类文件不得入库。",
        )

    if name.startswith("id_ed25519") or name.startswith("id_rsa"):
        return Finding(
            rule_id="SEC-004",
            severity="error",
            path=norm,
            line=0,
            message=f"禁止提交 SSH 密钥文件：{norm}",
        )

    lower_name = name.lower()
    if any(lower_name.endswith(ext) for ext in _FORBIDDEN_EXTENSIONS) or ".tscn." in lower_name and lower_name.endswith(".tmp"):
        return Finding(
            rule_id="SEC-004",
            severity="error",
            path=norm,
            line=0,
            message=f"禁止提交临时或私钥扩展名文件：{norm}",
            hint="请清理 *.tmp / *.tscn*.tmp / *.tres*.tmp / *.pem / *.key 等文件。",
        )

    return None


def scan_text_hygiene(text: str, rel_path: str, is_allowlisted: bool = False) -> list[Finding]:
    """扫描文本内容中的密钥/私钥、本机绝对路径与个人隐私泄露（SEC-001 ~ SEC-003）。"""
    if is_allowlisted:
        return []

    findings: list[Finding] = []
    norm = rel_path.replace("\\", "/")
    is_third_party_addon = norm.startswith("addons/") and not norm.startswith("addons/starweave/")
    skip_email = norm in _SKIP_EMAIL_FILES or is_third_party_addon

    for lineno, line in iter_lines_numbered(text):
        # SEC-001: 私钥、Token 与高风险硬编码密钥
        if _PEM_HEADER_RE.search(line):
            findings.append(
                Finding(
                    rule_id="SEC-001",
                    severity="error",
                    path=norm,
                    line=lineno,
                    message="检测到疑似 PEM 私钥块头。",
                    hint="立即移除私钥材料；若为公开测试夹具请勿使用真实私钥头。",
                )
            )
        if _GH_TOKEN_RE.search(line):
            findings.append(
                Finding(
                    rule_id="SEC-001",
                    severity="error",
                    path=norm,
                    line=lineno,
                    message="检测到疑似 GitHub 访问令牌。",
                    hint="立即移除令牌并评估吊销。",
                )
            )
        if _AWS_KEY_RE.search(line):
            findings.append(
                Finding(
                    rule_id="SEC-001",
                    severity="error",
                    path=norm,
                    line=lineno,
                    message="检测到疑似云平台 Access Key ID。",
                )
            )
        for match in _GENERIC_SECRET_RE.finditer(line):
            secret_val = match.group(1)
            if not _PLACEHOLDER_VALUE_RE.search(secret_val):
                findings.append(
                    Finding(
                        rule_id="SEC-001",
                        severity="error",
                        path=norm,
                        line=lineno,
                        message="检测到疑似硬编码密钥或访问令牌赋值。",
                        hint="请改为环境变量注入，严禁硬编码真实密钥。",
                    )
                )

        # SEC-002: 本机绝对路径
        for pattern in _HOST_PATH_PATTERNS:
            m = pattern.search(line)
            if m and m.group(1).lower() not in _GENERIC_USERNAMES:
                findings.append(
                    Finding(
                        rule_id="SEC-002",
                        severity="error",
                        path=norm,
                        line=lineno,
                        message=f"检测到本机用户目录绝对路径片段：{m.group(0)}",
                        hint="请改为仓库相对路径、res:// 路径或泛型占位说明。",
                    )
                )

        # SEC-003: 个人隐私与私有内网地址
        if not skip_email:
            for em in _EMAIL_RE.finditer(line):
                full_addr = em.group(0).lower()
                domain = em.group(2).lower()
                if domain not in _ALLOWED_EMAIL_DOMAINS and full_addr not in _ALLOWED_EXACT_EMAILS:
                    findings.append(
                        Finding(
                            rule_id="SEC-003",
                            severity="error",
                            path=norm,
                            line=lineno,
                            message=f"检测到疑似个人/外部真实邮箱地址（域名 {domain}）。",
                            hint="公开仓库请使用 GitHub noreply 邮箱、官方 noreply 协作邮箱或 example.com 示例占位。",
                        )
                    )

        if _CN_PHONE_RE.search(line):
            findings.append(
                Finding(
                    rule_id="SEC-003",
                    severity="error",
                    path=norm,
                    line=lineno,
                    message="检测到疑似 11 位个人手机号。",
                    hint="严禁向公开仓库提交个人联系方式。",
                )
            )

        if _PRIVATE_ENDPOINT_RE.search(line):
            findings.append(
                Finding(
                    rule_id="SEC-003",
                    severity="error",
                    path=norm,
                    line=lineno,
                    message="检测到未脱敏私有内网服务地址。",
                    hint="请使用占位主机名或本地配置注入。",
                )
            )

    return findings


def check_blob_security(
    rel_path: str,
    raw: bytes,
    allowlist: dict[str, dict[str, object]],
) -> list[Finding]:
    """针对单个文件内容（工作区文件、暂存区 blob 或历史提交 blob）执行 SEC-001 ~ SEC-005。"""
    findings: list[Finding] = []
    forbidden = check_forbidden_path(rel_path)
    if forbidden is not None:
        findings.append(forbidden)

    entry = allowlist.get(rel_path)
    is_allowlisted = bool(entry is not None and entry.get("sha256") == sha256_bytes(raw))

    if len(raw) > MAX_FILE_SIZE_BYTES and not is_allowlisted:
        size_mib = len(raw) / (1024 * 1024)
        findings.append(
            Finding(
                rule_id="SEC-005",
                severity="error",
                path=rel_path,
                line=0,
                message=f"文件体积超出上限（{size_mib:.2f} MiB > 2.00 MiB）且未在白名单登记。",
                hint="请压缩资产；确需入库的公开测试夹具须登记于 .repo-security-allowlist.json。",
            )
        )

    if not is_probably_binary(Path(rel_path), raw):
        text = raw.decode("utf-8", errors="replace")
        findings.extend(scan_text_hygiene(text, rel_path, is_allowlisted=is_allowlisted))

    return findings


def run_security_hygiene_checks(root: Path, rel_files: list[str]) -> list[Finding]:
    """执行全仓 SEC-001 ~ SEC-006 检查。"""
    allowlist, findings = load_allowlist(root)
    for rel in rel_files:
        full = root / rel
        try:
            raw = full.read_bytes()
        except OSError as exc:
            findings.append(
                Finding(
                    rule_id="SEC-004",
                    severity="error",
                    path=rel,
                    line=0,
                    message=f"无法读取文件进行安全检查：{exc}",
                )
            )
            continue
        findings.extend(check_blob_security(rel, raw, allowlist))
    return findings
