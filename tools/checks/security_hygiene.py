# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""规则组 A（SEC-001 ~ SEC-006）：安全凭证、本机路径、隐私卫生、Godot 脏文件、符号链接与大文件拦截。"""

from __future__ import annotations

import re
from pathlib import Path

from .common import (
    MAX_FILE_SIZE_BYTES,
    Finding,
    RepoScanContext,
    decode_text_views_for_security_scan,
    is_third_party_addon_file,
    iter_lines_numbered,
    load_allowlist,
    sha256_bytes,
)

# 通过拼接构造敏感模式，避免静态规则文件自身误触发扫描
_PEM_HEADER_RE = re.compile(r"-----" + r"BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY(?: BLOCK)?" + r"-----")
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
_SECRET_KEY_NAMES = r"(?:api[_-]?key|secret[_-]?key|access[_-]?token|private[_-]?key|client[_-]?secret|auth[_-]?token)"
_PREF_SECRET_KEY = rf"(?:[A-Za-z0-9]+[_-])*{_SECRET_KEY_NAMES}"
# 使用负向环视替代 \b，防止连字符长行（如 `a-a-a-...`）上的 O(L^2) 多项式 ReDoS
_GENERIC_SECRET_RE = re.compile(
    rf'(?i)(?:"{_PREF_SECRET_KEY}"|\'{_PREF_SECRET_KEY}\'|(?<![A-Za-z0-9_-]){_PREF_SECRET_KEY}(?![A-Za-z0-9_-]))'
    r'(?:\s*:\s*[A-Za-z_][A-Za-z0-9_.\[\]]*\s*=\s*|\s*(?::=|[:=])\s*)'
    r'(?:[rbuf&]{1,2})?(?:"""([A-Za-z0-9/+_=-]{16,})"""|\'\'\'([A-Za-z0-9/+_=-]{16,})\'\'\'|"([A-Za-z0-9/+_=-]{16,})"|\'([A-Za-z0-9/+_=-]{16,})\')'
)
_PLACEHOLDER_VALUE_RE = re.compile(
    r"(?i)(?:example|dummy|sample|placeholder|changeme|your[_-]|xxxx|0000|123456|test[_-]?token|fake)"
)

# 字节级高危特征（用于二进制或伪装二进制扩展名文件的兜底扫描）
_BINARY_SECRET_PATTERNS = (
    (re.compile(b"-----" + b"BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY(?: BLOCK)?" + b"-----"), "疑似 PEM/PGP 私钥块头"),
    (re.compile(b"\\b(?:ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|gho_[A-Za-z0-9]{20,}|ghs_[A-Za-z0-9]{20,}|ghu_[A-Za-z0-9]{20,})\\b"), "疑似 GitHub 访问令牌"),
    (re.compile(b"\\bAKIA[0-9A-Z]{16}\\b"), "疑似云平台 Access Key ID"),
)

_HOST_PATH_PATTERNS = (
    re.compile(r"(?<![A-Za-z0-9_])/" + r"home/([A-Za-z0-9._-]+)/"),
    re.compile(r"(?<![A-Za-z0-9_])/" + r"Users/([A-Za-z0-9._-]+)/"),
    re.compile(r"(?<![A-Za-z0-9_])[A-Za-z]:(?:\\\\|\\|/)" + r"Users(?:\\\\|\\|/)([A-Za-z0-9._-]+)(?:\\\\|\\|/)"),
)
_GENERIC_USERNAMES = frozenset({"user", "username", "yourname", "example", "name"})

# 使用负向后顾替代 \b 避免无 @ 长行上的 O(L^2) Polynomial ReDoS
_EMAIL_RE = re.compile(r"(?<![A-Za-z0-9._%+-])([A-Za-z0-9._%+-]+)@([A-Za-z0-9.-]+\.[A-Za-z]{2,})(?![A-Za-z0-9._%+-])")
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

_FORBIDDEN_DIR_PREFIXES = (
    ".godot/",
    ".import/",
    ".mono/",
    "__pycache__/",
    ".venv/",
    ".pytest_cache/",
    "node_modules/",
    ".vitepress/dist/",
    ".vitepress/cache/",
    "samples/rust_extensions/target/",
)
# 仅拦截仓库根目录下的本地候选发布输出目录，避免误伤 tests/fixtures/ 等嵌套测试目录中的同名子目录
_FORBIDDEN_ROOT_DIR_PREFIXES = ("dist/",)
_FORBIDDEN_EXACT_NAMES_LOWER = frozenset(
    {
        "export_credentials.cfg",
        ".env",
        ".ds_store",
        "thumbs.db",
    }
)
_FORBIDDEN_KEY_PREFIXES_LOWER = ("id_ed25519", "id_rsa", "id_ecdsa", "id_dsa")
_FORBIDDEN_EXTENSIONS = (".tmp", ".pem", ".key", ".p12", ".pfx", ".ppk", ".keystore", ".pyc", ".pyo", ".so", ".dll", ".dylib")


def check_forbidden_path(rel_path: str) -> Finding | None:
    """检查路径是否属于 Godot 脏文件或高风险敏感文件（SEC-004，大小写不敏感）。"""
    norm = rel_path.replace("\\", "/")
    lower_norm = norm.lower()
    lower_name = Path(norm).name.lower()

    for prefix in _FORBIDDEN_DIR_PREFIXES:
        if lower_norm.startswith(prefix) or f"/{prefix}" in lower_norm:
            return Finding(
                rule_id="SEC-004",
                severity="error",
                path=norm,
                line=0,
                message=f"禁止提交运行缓存或导入目录文件：{norm}",
                hint="请从暂存区或仓库移除缓存目录，并确保 .gitignore 生效。",
            )

    for prefix in _FORBIDDEN_ROOT_DIR_PREFIXES:
        if lower_norm.startswith(prefix):
            return Finding(
                rule_id="SEC-004",
                severity="error",
                path=norm,
                line=0,
                message=f"禁止提交本地候选发布输出目录文件：{norm}",
                hint="请从暂存区或仓库移除根目录 dist/ 产物，并确保 .gitignore 生效。",
            )

    if lower_name in _FORBIDDEN_EXACT_NAMES_LOWER or lower_name.startswith(".env."):
        return Finding(
            rule_id="SEC-004",
            severity="error",
            path=norm,
            line=0,
            message=f"禁止提交敏感配置或系统脏文件：{norm}",
            hint="请移除该文件；凭据类文件不得入库。",
        )

    if any(lower_name.startswith(pref) for pref in _FORBIDDEN_KEY_PREFIXES_LOWER):
        return Finding(
            rule_id="SEC-004",
            severity="error",
            path=norm,
            line=0,
            message=f"禁止提交 SSH 私钥/密钥对文件：{norm}",
        )

    if any(lower_name.endswith(ext) for ext in _FORBIDDEN_EXTENSIONS):
        return Finding(
            rule_id="SEC-004",
            severity="error",
            path=norm,
            line=0,
            message=f"禁止提交临时、编译缓存、原生动态库或私钥扩展名文件：{norm}",
            hint="请清理 *.tmp / *.so / *.dll / *.dylib / *.pem / *.key / *.pfx 等文件。",
        )

    return None


def scan_binary_bytes_for_secrets(raw: bytes, rel_path: str, is_allowlisted: bool = False) -> list[Finding]:
    """对二进制或伪装二进制扩展名文件执行字节级高危密钥特征扫描（含去 NUL 视图防 UTF-16/UTF-32 逃逸）。"""
    if is_allowlisted or not raw:
        return []
    findings: list[Finding] = []
    norm = rel_path.replace("\\", "/")
    buffers: list[bytes] = [raw]
    if b"\x00" in raw:
        stripped_nul = raw.replace(b"\x00", b"")
        if stripped_nul:
            buffers.append(stripped_nul)
    seen_labels: set[str] = set()
    for pat, label in _BINARY_SECRET_PATTERNS:
        if label in seen_labels:
            continue
        if any(pat.search(buf) for buf in buffers):
            seen_labels.add(label)
            findings.append(
                Finding(
                    rule_id="SEC-001",
                    severity="error",
                    path=norm,
                    line=0,
                    message=f"在二进制/非文本文件中检测到{label}。",
                    hint="严禁通过更改后缀或宽字符/二进制封装绕过私钥/令牌检查。",
                )
            )
    return findings


def scan_text_hygiene(text: str, rel_path: str, is_allowlisted: bool = False) -> list[Finding]:
    """扫描文本内容中的密钥/私钥、本机绝对路径与个人隐私泄露（SEC-001 ~ SEC-003）。"""
    if is_allowlisted:
        return []

    findings: list[Finding] = []
    norm = rel_path.replace("\\", "/")
    is_third_party_addon = is_third_party_addon_file(norm)
    skip_email = norm in _SKIP_EMAIL_FILES or is_third_party_addon

    for lineno, line in iter_lines_numbered(text):
        # SEC-001: 私钥、Token 与高风险硬编码密钥
        if "PRIVATE KEY" in line and _PEM_HEADER_RE.search(line):
            findings.append(
                Finding(
                    rule_id="SEC-001",
                    severity="error",
                    path=norm,
                    line=lineno,
                    message="检测到疑似 PEM/PGP 私钥块头。",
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
        if "AKIA" in line and _AWS_KEY_RE.search(line):
            findings.append(
                Finding(
                    rule_id="SEC-001",
                    severity="error",
                    path=norm,
                    line=lineno,
                    message="检测到疑似云平台 Access Key ID。",
                )
            )
        low_line = line.lower()
        if "key" in low_line or "token" in low_line or "secret" in low_line:
            for match in _GENERIC_SECRET_RE.finditer(line):
                secret_val = match.group(1) or match.group(2) or match.group(3) or match.group(4) or ""
                if secret_val and not _PLACEHOLDER_VALUE_RE.search(secret_val):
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

        # SEC-002: 本机绝对路径（遍历整行全部匹配，防止前置泛型占位遮蔽后方真实路径）
        for pattern in _HOST_PATH_PATTERNS:
            for m in pattern.finditer(line):
                if m.group(1).lower() not in _GENERIC_USERNAMES:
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

        # SEC-003: 个人隐私与私有内网地址（先用 "@" in line 剪枝，杜绝无 @ 长行回溯）
        if not skip_email and "@" in line:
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

        if "://" in line and _PRIVATE_ENDPOINT_RE.search(line):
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
    """针对单个文件内容执行 SEC-001 ~ SEC-005（含 UTF-16 与伪装二进制兜底扫描）。"""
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

    text_views, run_binary = decode_text_views_for_security_scan(rel_path, raw)
    seen_keys: set[tuple[str, str, int, str]] = set()
    for view in text_views:
        for item in scan_text_hygiene(view, rel_path, is_allowlisted=is_allowlisted):
            key = (item.rule_id, item.path, item.line, item.message)
            if key not in seen_keys:
                seen_keys.add(key)
                findings.append(item)
    if run_binary:
        for item in scan_binary_bytes_for_secrets(raw, rel_path, is_allowlisted=is_allowlisted):
            key = (item.rule_id, item.path, item.line, item.message)
            if key not in seen_keys:
                seen_keys.add(key)
                findings.append(item)

    return findings


def run_security_hygiene_checks(
    root: Path,
    rel_files: list[str],
    ctx: RepoScanContext | None = None,
) -> list[Finding]:
    """执行全仓 SEC-001 ~ SEC-006 检查（含符号链接阻断）。"""
    allowlist, findings = load_allowlist(root)

    if ctx is not None:
        findings.extend(ctx.enum_findings)
        for sym in ctx.symlinks:
            findings.append(
                Finding(
                    rule_id="SEC-004",
                    severity="error",
                    path=sym,
                    line=0,
                    message=f"禁止向仓库提交符号链接：{sym}",
                    hint="符号链接可能指向仓库外部路径并绕过架构与安全扫描，请替换为常规文件。",
                )
            )

    for rel in rel_files:
        try:
            raw = ctx.read_bytes(rel) if ctx is not None else (root / rel).read_bytes()
        except OSError as exc:
            findings.append(
                Finding("SEC-004", "error", rel, 0, f"无法读取文件进行安全检查：{exc}")
            )
            continue
        findings.extend(check_blob_security(rel, raw, allowlist))
    return findings
