# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""Tier 1 五大规则组、提交信息规范与离线 Git Hooks 自动化对抗性单元测试（纯 Python 标准库）。"""

from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TOOLS_DIR = ROOT / "tools"
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

from checks.antipatterns import run_antipattern_checks  # noqa: E402
from checks.arch_contracts import run_arch_contract_checks  # noqa: E402
from checks.commit_rules import validate_commit_message  # noqa: E402
from checks.common import Finding, build_scan_context, list_repo_files, load_allowlist  # noqa: E402
from checks.license_audit import run_license_audit_checks  # noqa: E402
from checks.repo_governance import _check_single_workflow, run_repo_governance_checks  # noqa: E402
from checks.security_hygiene import (  # noqa: E402
    check_blob_security,
    check_forbidden_path,
    run_security_hygiene_checks,
    scan_text_hygiene,
)

FIRST_PARTY_HEADER = (
    "# SPDX-License-Identifier: AGPL-3.0-only\n"
    "# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录\n"
    "# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。\n"
)


def _write_text(base: Path, rel: str, content: str) -> Path:
    target = base / rel
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(content, encoding="utf-8")
    return target


class TestSecurityHygieneRules(unittest.TestCase):
    def test_sec_001_detects_secrets_pem_pgp_utf16_nul_and_disguised_binary(self) -> None:
        fake_pem = "-----" + "BEGIN RSA PRIVATE KEY" + "-----\nabc\n"
        fake_pgp = "-----" + "BEGIN PGP PRIVATE KEY BLOCK" + "-----\nabc\n"
        fake_gh = "token = '" + "gh" + "p_" + "A1b2C3d4E5f6G7h8I9j0K1L2" + "'"
        self.assertTrue(any(f.rule_id == "SEC-001" for f in scan_text_hygiene(fake_pem, "docs/sample.txt")))
        self.assertTrue(any(f.rule_id == "SEC-001" for f in scan_text_hygiene(fake_pgp, "docs/sample.txt")))
        self.assertTrue(any(f.rule_id == "SEC-001" for f in scan_text_hygiene(fake_gh, "docs/sample.txt")))

        # UTF-16LE 与单字节 NUL 注入均不得逃逸
        utf16_bytes = fake_gh.encode("utf-16")
        self.assertTrue(any(f.rule_id == "SEC-001" for f in check_blob_security("docs/cfg.txt", utf16_bytes, {})))
        nul_injected = b"\x00" + fake_gh.encode("utf-8")
        self.assertTrue(any(f.rule_id == "SEC-001" for f in check_blob_security("docs/cfg.gd", nul_injected, {})))

        # 伪装成 .png 后缀的明文私钥仍被字节级特征捕获
        self.assertTrue(
            any(f.rule_id == "SEC-001" for f in check_blob_security("assets/fake.png", fake_pem.encode("utf-8"), {}))
        )

        # R3-08: .rs 扩展名夹带单字节 NUL、低占比 NUL 未知扩展名与奇数长度无 BOM UTF-16 均不得逃逸
        rs_nul = b"let k = \"" + b"\x00" + fake_gh.encode("utf-8") + b"\";\n"
        self.assertTrue(any(f.rule_id == "SEC-001" for f in check_blob_security("native/src/lib.rs", rs_nul, {})))
        odd_utf16_no_bom = fake_gh.encode("utf-16-le") + b"\x00"
        self.assertTrue(any(f.rule_id == "SEC-001" for f in check_blob_security("docs/odd_u16.dat", odd_utf16_no_bom, {})))
        custom_low_nul = (b"a" * 200) + b"\x00" + fake_gh.encode("utf-8")
        self.assertTrue(any(f.rule_id == "SEC-001" for f in check_blob_security("docs/custom.xyz", custom_low_nul, {})))

        # G4-01: 2 字节 BOM 前缀致盲、前 4KB UTF-16 + 后段 UTF-8 混合、以及无 BOM UTF-32 均不得逃逸
        h_seg = "h" + "ome"
        mixed_secret = (
            fake_pem
            + "\n"
            + fake_gh
            + f"\n/{h_seg}/realuser/p\n"
            + "alice"
            + "@"
            + "realcorp.io\n"
        ).encode("utf-8")
        bom_blind_txt = check_blob_security("docs/leak.txt", b"\xff\xfe" + mixed_secret, {})
        self.assertTrue(any(f.rule_id == "SEC-001" for f in bom_blind_txt), bom_blind_txt)
        self.assertTrue(any(f.rule_id == "SEC-002" for f in bom_blind_txt), bom_blind_txt)
        self.assertTrue(any(f.rule_id == "SEC-003" for f in bom_blind_txt), bom_blind_txt)

        bom_blind_png = check_blob_security("assets/fake.png", b"\xff\xfe" + mixed_secret, {})
        self.assertTrue(any(f.rule_id == "SEC-001" for f in bom_blind_png), bom_blind_png)

        prefix_utf16_tail_utf8 = ("a" * 2048).encode("utf-16-le") + mixed_secret
        polyglot_findings = check_blob_security("docs/polyglot.txt", prefix_utf16_tail_utf8, {})
        self.assertTrue(any(f.rule_id == "SEC-001" for f in polyglot_findings), polyglot_findings)
        self.assertTrue(any(f.rule_id == "SEC-002" for f in polyglot_findings), polyglot_findings)

        utf32_no_bom = fake_gh.encode("utf-32-le")
        self.assertTrue(any(f.rule_id == "SEC-001" for f in check_blob_security("docs/keys.dat", utf32_no_bom, {})))

        # G4-09: 白名单路径包含 NUL 字节不得崩溃，必须转为 SEC-006 Finding
        with tempfile.TemporaryDirectory() as tmp_nul:
            root_nul = Path(tmp_nul)
            _write_text(
                root_nul,
                ".repo-security-allowlist.json",
                json.dumps(
                    {
                        "schemaVersion": 1,
                        "entries": [{"path": "tests/fixtures/a\x00b", "sha256": "0" * 64, "reason": "bad"}],
                    }
                ),
            )
            _, nul_findings = load_allowlist(root_nul)
            self.assertTrue(any(f.rule_id == "SEC-006" for f in nul_findings), nul_findings)

        # G6-07: JSON/字典中带引号键名的通用密钥赋值必须被 SEC-001 捕获（动态拼接避免源码自触发）
        k1 = "api_" + "key"
        k2 = "client_" + "secret"
        v1 = "AbCdEfGh" + "IjKlMnOpQrStUvWx"
        v2 = "ZyXwVuTs" + "RqPoNmLkJiHgFeDc"
        json_secret = '{"' + k1 + '": "' + v1 + '", \'' + k2 + '\': "' + v2 + '"}'
        json_sec_findings = scan_text_hygiene(json_secret, "config/secrets.json")
        self.assertEqual(len([f for f in json_sec_findings if f.rule_id == "SEC-001"]), 2, json_sec_findings)

        # G7-07: GDScript `:=` 与显式静态类型 `: String =` 密钥赋值必须被 SEC-001 捕获
        gd_sec = f'const {k1} := "{v1}"\nvar {k2}: String = "{v2}"\n'
        gd_sec_findings = scan_text_hygiene(gd_sec, "samples/secret_probe.gd")
        self.assertEqual(len([f for f in gd_sec_findings if f.rule_id == "SEC-001"]), 2, gd_sec_findings)

        # G8-06 & G8-07: 高占比 NUL 未知扩展名文件不致盲 SEC-001/002/003；带前缀键名与 r/三引号密钥必须捕获
        r8_email = "alice" + "@" + "realcorp.io"
        nul_heavy = (
            b"\x00" * 500
            + f'{k1} = "{v1}"\n/{h_seg}/realuser/secret\n{r8_email}\n'.encode("utf-8")
        )
        nh_findings = check_blob_security("docs/secrets.dat", nul_heavy, {})
        nh_rules = {f.rule_id for f in nh_findings}
        self.assertEqual(nh_rules, {"SEC-001", "SEC-002", "SEC-003"}, nh_findings)

        pref_and_raw_sec = (
            f'const {k1} := r"{v1}"\n'
            f'const secret_key := """{v2}"""\n'
            f'const OPENAI_{k1.upper()} := "{v1}"\n'
        )
        pr_findings = scan_text_hygiene(pref_and_raw_sec, "samples/r8_sec.gd")
        self.assertEqual(len([f for f in pr_findings if f.rule_id == "SEC-001"]), 3, pr_findings)

    def test_sec_002_and_sec_003_hygiene_and_redos_linear_time(self) -> None:
        # 同一行前置泛型 /home/user/ 不得遮蔽后方真实用户路径
        h_seg = "h" + "ome"
        masked_line = f"doc = '/{h_seg}/user/demo' real = '/{h_seg}/alice_dev/secret'"
        self.assertTrue(any(f.rule_id == "SEC-002" for f in scan_text_hygiene(masked_line, "tools/demo.py")))

        # Windows 正斜杠与 JSON 双反斜杠路径均需拦截
        u_seg = "U" + "sers"
        win_slash = f"p = 'C:/{u_seg}/alice_dev/proj'"
        win_json = f'{{"p": "C:\\\\{u_seg}\\\\alice_dev\\\\proj"}}'
        self.assertTrue(any(f.rule_id == "SEC-002" for f in scan_text_hygiene(win_slash, "tools/demo.py")))
        self.assertTrue(any(f.rule_id == "SEC-002" for f in scan_text_hygiene(win_json, "docs/demo.json")))

        # 真实邮箱拦截，官方 noreply 放行
        personal_email = "contact = 'alice" + "@" + "realcorp.io'"
        self.assertTrue(any(f.rule_id == "SEC-003" for f in scan_text_hygiene(personal_email, "docs/demo.md")))
        noreply = "author = '295488275+CyberNova2333" + "@" + "users.noreply.github.com'"
        coauthor = "Co-authored-by: Antigravity <noreply" + "@" + "google.com>"
        self.assertEqual(scan_text_hygiene(noreply, "docs/demo.md"), [])
        self.assertEqual(scan_text_hygiene(coauthor, "COMMIT_EDITMSG"), [])

        # G-09 & G9-02: ReDoS 线性性能守卫（邮箱与通用密钥前缀正则在长对抗行上均须 <0.5s 线性完成）
        adversarial_line = "1." * 30000
        t0 = time.monotonic()
        self.assertEqual(scan_text_hygiene(adversarial_line, "samples/data.tres"), [])
        self.assertLess(time.monotonic() - t0, 0.5, "邮箱正则发生二次复杂度回溯")

        adversarial_secret_line = "a-" * 25000 + "key"
        t1 = time.monotonic()
        self.assertEqual(scan_text_hygiene(adversarial_secret_line, "samples/data.tres"), [])
        self.assertLess(time.monotonic() - t1, 0.5, "通用密钥前缀正则发生二次复杂度回溯")

    def test_sec_004_forbidden_paths_case_insensitive_and_symlinks(self) -> None:
        for bad in (
            ".godot/global_script_class_cache.cfg",
            "foo.tscn.tmp",
            "EXPORT_CREDENTIALS.CFG",
            ".ENV",
            ".env.local",
            "Id_RSA",
            "id_ecdsa_test",
            "cert.pfx",
            "samples/rust_extensions/target/debug/deps/libsample.rlib",
            "samples/rust_extensions/target/CACHEDIR.TAG",
            "native/libcustom.so",
            "bin/Sample.DLL",
            "lib/libcustom.dylib",
            "dist/starweave-addon-0.1.0.zip",
            "DIST/starweave-addon-0.1.0.zip.sha256",
        ):
            finding = check_forbidden_path(bad)
            self.assertIsNotNone(finding, bad)
            self.assertEqual(finding.rule_id, "SEC-004")
        for good in (
            "tests/headless/run_tests.gd",
            "samples/rust_extensions/Cargo.toml",
            "samples/rust_extensions/Cargo.lock",
            "samples/rust_extensions/src/lib.rs",
            "samples/rust_extensions/README.md",
            "tests/fixtures/target/sample.json",
            "tests/fixtures/dist/sample.json",
            "samples/demo/dist/data.json",
            "docs/guide/extension-reference.md",
        ):
            self.assertIsNone(check_forbidden_path(good), good)

        # G-07: 仓库内符号链接必须被 SEC-004 拦截
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_text(root, ".repo-security-allowlist.json", json.dumps({"schemaVersion": 1, "entries": []}))
            target = _write_text(root, "docs/real.md", "# ok\n")
            os.symlink(target, root / "docs" / "link.md")
            ctx = build_scan_context(root)
            findings = run_security_hygiene_checks(root, ctx.rel_files, ctx=ctx)
            self.assertTrue(any(f.rule_id == "SEC-004" and "符号链接" in f.message for f in findings), findings)

    def test_sec_006_allowlist_scope_and_hash(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            fixture = _write_text(root, "tests/fixtures/sample.json", '{"ok": true}\n')
            digest = hashlib.sha256(fixture.read_bytes()).hexdigest()

            _write_text(
                root,
                ".repo-security-allowlist.json",
                json.dumps(
                    {
                        "schemaVersion": 1,
                        "entries": [
                            {"path": "tests/fixtures/sample.json", "sha256": digest, "reason": "公开测试夹具"}
                        ],
                    },
                    ensure_ascii=False,
                ),
            )
            entries, findings = load_allowlist(root)
            self.assertEqual(findings, [])
            self.assertIn("tests/fixtures/sample.json", entries)

            _write_text(
                root,
                ".repo-security-allowlist.json",
                json.dumps(
                    {
                        "schemaVersion": 1,
                        "entries": [
                            {"path": "tools/check_all.py", "sha256": "0" * 64, "reason": "越权"},
                            {"path": "tests/fixtures/sample.json", "sha256": "f" * 64, "reason": "哈希不匹配"},
                        ],
                    },
                    ensure_ascii=False,
                ),
            )
            _, bad_findings = load_allowlist(root)
            self.assertEqual(len(bad_findings), 2)
            self.assertTrue(all(f.rule_id == "SEC-006" for f in bad_findings))

            # G2-10: bool true 不得冒充整数 schemaVersion=1
            _write_text(root, ".repo-security-allowlist.json", json.dumps({"schemaVersion": True, "entries": []}))
            _, bool_findings = load_allowlist(root)
            self.assertTrue(any(f.rule_id == "SEC-006" for f in bool_findings), bool_findings)

            # G8-08: tests/fixtures 父目录符号链接指向仓外目录必须被 SEC-006 阻断
            with tempfile.TemporaryDirectory() as tmp_sym_root, tempfile.TemporaryDirectory() as tmp_outside:
                sym_root = Path(tmp_sym_root)
                outside_file = _write_text(Path(tmp_outside), "secret.txt", "outside")
                outside_sha = hashlib.sha256(outside_file.read_bytes()).hexdigest()
                (sym_root / "tests").mkdir(parents=True, exist_ok=True)
                os.symlink(tmp_outside, sym_root / "tests" / "fixtures")
                _write_text(
                    sym_root,
                    ".repo-security-allowlist.json",
                    json.dumps(
                        {
                            "schemaVersion": 1,
                            "entries": [{"path": "tests/fixtures/secret.txt", "sha256": outside_sha, "reason": "escape"}],
                        }
                    ),
                )
                _, sym_findings = load_allowlist(sym_root)
                self.assertTrue(any(f.rule_id == "SEC-006" and "符号链接" in f.message for f in sym_findings), sym_findings)

            big = root / "samples" / "huge.bin"
            big.parent.mkdir(parents=True, exist_ok=True)
            big.write_bytes(b"\x00" * (2 * 1024 * 1024 + 16))
            _write_text(root, ".repo-security-allowlist.json", json.dumps({"schemaVersion": 1, "entries": []}))
            sec_findings = run_security_hygiene_checks(root, list_repo_files(root))
            self.assertTrue(any(f.rule_id == "SEC-005" for f in sec_findings))


class TestGovernanceAndWorkflowRules(unittest.TestCase):
    def test_actions_hardened_yaml_blocks_bypasses(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            # 测试：Job 级 permissions write、同缩进 steps -、env 试图覆盖 uses、大小写 Actions/Checkout、docker 无 sha256
            _write_text(
                root,
                ".github/workflows/evasive.yml",
                """name: Evasive CI
on: [push]
permissions: {
  packages: write,
  contents: read
}
concurrency:
  group: ci
jobs:
  sneaky:
    env:
      name: 伪造名称
      timeout-minutes: 25
    name: 执行合法检查
    permissions:
      contents: write
    runs-on: ubuntu-latest
    steps:
    - uses: Actions/Checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
      env:
        uses: ./local
    - { uses: actions/setup-python@v5 }
    - uses: docker://alpine:latest
""",
            )
            findings = run_repo_governance_checks(root, list_repo_files(root))
            rule_ids = {f.rule_id for f in findings}
            self.assertIn("GOV-004", rule_ids, findings)
            self.assertIn("GOV-005", rule_ids, findings)
            self.assertIn("GOV-006", rule_ids, findings)
            msgs = "\n".join(f.message for f in findings)
            self.assertIn("Job `sneaky`", msgs)
            self.assertIn("persist-credentials", msgs)
            self.assertIn("docker://", msgs)

    def test_actions_yaml_quoted_keys_multiline_flow_braces_and_multi_space_dash(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_text(
                root,
                ".github/workflows/yaml_round2.yml",
                """name: Round2 YAML Bypass
on: [push]
"permissions":
  "contents": read
concurrency:
  group: ci
jobs:
  sneaky2:
    name: 执行严格校验
    runs-on: ubuntu-latest
    timeout-minutes: 20
    "steps":
      -   name: 多空格对齐
          "uses": actions/checkout@v4
      - {
          "uses": "actions/setup-python@v5"
        }
      - {
          name: "contains } brace",
          uses: actions/cache@v4
        }
""",
            )
            findings = run_repo_governance_checks(root, list_repo_files(root))
            gov4 = [f.message for f in findings if f.rule_id == "GOV-004"]
            self.assertTrue(any("actions/checkout@v4" in m for m in gov4), gov4)
            self.assertTrue(any("actions/setup-python@v5" in m for m in gov4), gov4)
            self.assertTrue(any("actions/cache@v4" in m for m in gov4), gov4)

    def test_actions_round3_json_colon_flow_steps_folded_uses_block_indent_and_blank_readme_link(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_text(
                root,
                ".github/workflows/yaml_round3.yml",
                """name: Round3 YAML Hardening
on: [push]
"permissions":{"contents":"read"}
concurrency:
  group: ci
jobs:
  job_json_and_folded:
    name: 执行严格校验
    runs-on: ubuntu-latest
    timeout-minutes: 20
    steps:
      - {"uses":"actions/checkout@v4"}
      - {
          name: "multi-line string
            with } inside quotes",
          uses: actions/cache@v4
        }
      - uses: >
          actions/setup-python@v5
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
        with:
          ref: |2-
            persist-credentials: false
  job_flow_steps:
    name: 执行流式步骤检查
    runs-on: ubuntu-latest
    timeout-minutes: 20
    steps: [{"uses":"actions/checkout@v4"}]
""",
            )
            _write_text(root, "ASSETS_LICENSES.md", "ok")
            _write_text(
                root,
                "README.md",
                '<h1 align="center">Starweave</h1>\n<a href="README.en.md">EN</a>\n[台账](ASSETS_LICENSES.md)\n[空白](   )\n',
            )
            _write_text(
                root,
                "README.en.md",
                '<h1 align="center">Starweave</h1>\n<a href="README.md">ZH</a>\n[Ledger](ASSETS_LICENSES.md)\n[Angle](<   >)\n',
            )
            findings = run_repo_governance_checks(root, list_repo_files(root))
            gov3 = [f.message for f in findings if f.rule_id == "GOV-003"]
            gov4 = [f.message for f in findings if f.rule_id == "GOV-004"]
            gov5 = [f.message for f in findings if f.rule_id == "GOV-005"]
            self.assertTrue(any("空白链接" in m for m in gov3), gov3)
            self.assertTrue(any("actions/checkout@v4" in m for m in gov4), gov4)
            self.assertTrue(any("actions/cache@v4" in m for m in gov4), gov4)
            self.assertTrue(any("折行或块标量" in m for m in gov4), gov4)
            self.assertTrue(any("流式数组" in m for m in gov4), gov4)
            self.assertTrue(any("persist-credentials" in m for m in gov5), gov5)

    def test_actions_round4_yaml_escapes_anchors_newline_flows_strict_perms_and_invalid_utf8_readme(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            # G4-02 & G4-03: 双引号 \xNN / \/ 转义、折行/块标量权限、锚点别名、换行流式 jobs/steps/step
            _write_text(
                root,
                ".github/workflows/r4_escapes.yml",
                r"""name: Round4 Escapes
on: [push]
"permissions":
  contents: read
  packages: "\x77rite"
  issues:
    write
  checks: |-
    write
concurrency:
  group: ci
x-bad: &evil_step
  uses: actions/checkout@v4
jobs:
  j1:
    name: 执行严格审计
    runs-on: ubuntu-latest
    timeout-minutes: 20
    steps:
      - "\x75ses": actions/checkout@v4
      - uses: "actions\/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1"
      - *evil_step
      -
        { uses: actions/cache@v4 }
  j2:
    name: 执行换行流式步骤检查
    runs-on: ubuntu-latest
    timeout-minutes: 20
    steps:
      [ { uses: actions/setup-python@v5 } ]
""",
            )
            _write_text(
                root,
                ".github/workflows/r4_newline_jobs.yml",
                """name: Round4 Newline Jobs Flow
on: [push]
permissions:
  contents: read
concurrency:
  group: ci
jobs:
  { evil: { name: "x", runs-on: ubuntu-latest, steps: [{ uses: actions/checkout@v4 }] } }
""",
            )
            # G4-09: 非 UTF-8 字节 README 不得抛出 UnicodeDecodeError 崩溃
            (root / "README.md").write_bytes(b"\xff\xfe\x80\x81")
            (root / "README.en.md").write_text("# Starweave\n", encoding="utf-8")

            findings = run_repo_governance_checks(root, list_repo_files(root))
            gov3 = [f.message for f in findings if f.rule_id == "GOV-003"]
            gov4 = [f.message for f in findings if f.rule_id == "GOV-004"]
            gov5 = [f.message for f in findings if f.rule_id == "GOV-005"]
            self.assertTrue(any("UTF-8" in m for m in gov3), gov3)
            self.assertTrue(any("actions/checkout@v4" in m for m in gov4), gov4)
            self.assertTrue(any("actions/cache@v4" in m for m in gov4), gov4)
            self.assertTrue(any("锚点" in m for m in gov4), gov4)
            self.assertTrue(any("换行流式" in m for m in gov4), gov4)
            self.assertTrue(any("至少一个合法的块级 Job" in m for m in gov4), gov4)
            self.assertTrue(any("persist-credentials" in m for m in gov5), gov5)
            self.assertTrue(any("permissions.packages" in m for m in gov5), gov5)
            self.assertTrue(any("permissions.issues" in m for m in gov5), gov5)
            self.assertTrue(any("permissions.checks" in m for m in gov5), gov5)

    def test_actions_round5_tab_comment_folded_perms_explicit_key_dots_anchor_flow_merge_and_checkout_subpath(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            # G5-01 ~ G5-04 综合对抗测试
            _write_text(
                root,
                ".github/workflows/r5_evasive.yml",
                "name: Round5 Evasive\n"
                "on: [push]\n"
                "permissions:\n"
                "  contents: read\n"
                "concurrency:\n"
                "  group: ci\n"
                "x-dot: &.evil\n"
                "  uses: actions/checkout@v4\n"
                "jobs:\n"
                "  j_tab_and_comment:\n"
                "    name: 执行严格审计\n"
                "    runs-on: ubuntu-latest\n"
                "    timeout-minutes: 20\n"
                "    permissions:\n"
                "      write-all\n"
                "    steps:\n"
                "    -\trun: echo ok\n"
                "    - uses: actions/checkout@v4\n"
                "    -   # note: checkout\n"
                "      uses: actions/setup-python@v5\n"
                "    - uses: actions/checkout/.@3d3c42e5aac5ba805825da76410c181273ba90b1\n"
                "    - ? uses\n"
                "      : actions/cache@v4\n"
                "    - *.evil\n"
                "    - {\n"
                "        env: { D: &flow_step { uses: actions/checkout@v4 } },\n"
                "        run: echo ok\n"
                "      }\n"
                "    - {\n"
                "        <<: *flow_step\n"
                "      }\n",
            )
            findings = run_repo_governance_checks(root, list_repo_files(root))
            gov4 = [f.message for f in findings if f.rule_id == "GOV-004"]
            gov5 = [f.message for f in findings if f.rule_id == "GOV-005"]
            self.assertTrue(any("Tab" in m for m in gov4), gov4)
            self.assertTrue(any("actions/checkout@v4" in m for m in gov4), gov4)
            self.assertTrue(any("actions/setup-python@v5" in m for m in gov4), gov4)
            self.assertTrue(any("actions/checkout/.@" in m for m in gov4), gov4)
            self.assertTrue(any("显式映射键" in m for m in gov4), gov4)
            self.assertTrue(any("锚点" in m for m in gov4), gov4)
            self.assertTrue(any("流式 YAML 块禁止使用" in m for m in gov4), gov4)
            self.assertTrue(any("折行标量" in m for m in gov5), gov5)
            self.assertTrue(any("persist-credentials" in m for m in gov5), gov5)

    def test_actions_round6_yaml_tags_directives_flow_quote_close_and_unicode_linebreaks(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            # G6-01 ~ G6-03: 非特定标签 ! / !!str / %TAG、单行流式首冒号误切、跨行引号闭合行与 \u2028 分隔符
            _write_text(
                root,
                ".github/workflows/r6_tags_and_flow.yml",
                "%TAG !e! tag:yaml.org,2002:\n"
                "name: Round6 Tags\n"
                "on: [push]\n"
                "permissions:\n"
                "  contents: read\n"
                "concurrency:\n"
                "  group: ci\n"
                "x-bad: ! &evil\n"
                "  uses: actions/checkout@v4\n"
                "jobs:\n"
                "  j_tags:\n"
                "    name: 执行合法检查\n"
                "    runs-on: ubuntu-latest\n"
                "    timeout-minutes: 20\n"
                "    ! permissions: write-all\n"
                "    steps:\n"
                "      - { !!str uses: actions/checkout@v4 }\n"
                "      - {\n"
                "          !!str uses: actions/setup-python@v5\n"
                "        }\n"
                "      - { name: \"ok\", env: { D: &e1 { uses: actions/checkout@v4 }, E: *e1, <<: *e1 }, run: echo ok }\n"
                "      - {\n"
                "          name: \"open\n"
                "            close\",\tenv: { D: &e2 { uses: actions/checkout@v4 }, E: *e2, <<: *e2 }, run: echo ok\n"
                "        }\n",
            )
            _write_text(
                root,
                ".github/workflows/r6_u2028.yml",
                "name: Round6 U2028\n"
                "on: [push]\n"
                "permissions:\n"
                "  contents: read\n"
                "concurrency:\n"
                "  group: ci\n"
                "jobs:\n"
                "  j_u2028:\n"
                "    name: 执行合法检查\n"
                "    # ok\u2028   x: |\n"
                "    runs-on: ubuntu-latest\n"
                "    timeout-minutes: 20\n"
                "    steps:\n"
                "      - uses: actions/checkout@v4\n",
            )
            findings = run_repo_governance_checks(root, list_repo_files(root))
            r6_tags = [f.message for f in findings if f.path.endswith("r6_tags_and_flow.yml")]
            r6_u2028 = [f.message for f in findings if f.path.endswith("r6_u2028.yml")]
            self.assertTrue(any("YAML 指令" in m for m in r6_tags), r6_tags)
            self.assertTrue(any("流式映射键禁止使用 YAML 标签" in m for m in r6_tags), r6_tags)
            self.assertTrue(any("Tab 分隔符" in m for m in r6_tags), r6_tags)
            self.assertGreaterEqual(len([m for m in r6_tags if "锚点" in m or "标签" in m]), 5, r6_tags)
            self.assertTrue(any("U+2028" in m for m in r6_u2028), r6_u2028)
            self.assertTrue(any("actions/checkout@v4" in m for m in r6_u2028), r6_u2028)

    def test_actions_round7_flow_backslash_join_bom_directive_folded_job_name_and_env_flow_quote(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            # G7-01, G7-03, G7-06: 流式双引号行尾 \ 续行、UTF-8 BOM 首行 %TAG、Job name 折行、env 流式跨行引号闭合
            _write_text(
                root,
                ".github/workflows/r7_flow_and_folded.yml",
                "\ufeff%TAG !e! tag:yaml.org,2002:\n"
                "name: Round7 Hardening\n"
                "on: [push]\n"
                "permissions:\n"
                "  contents: read\n"
                "concurrency:\n"
                "  group: ci\n"
                "jobs:\n"
                "  j_r7:\n"
                "    name: 执行合法检查\n"
                "      ${{ github.event.issue.title }} 、构建\n"
                "    runs-on: ubuntu-latest\n"
                "    timeout-minutes: 20\n"
                "    env: {\n"
                "      A: \"open\n"
                "      close\",\tB: &e { X: 1 }, C: *e, D: !!str ok\n"
                "    }\n"
                "    steps:\n"
                "      - {\n"
                "          \"us\\\n"
                "          es\":actions/checkout@v4\n"
                "        }\n",
            )
            findings = run_repo_governance_checks(root, list_repo_files(root))
            r7 = [f for f in findings if f.path.endswith("r7_flow_and_folded.yml")]
            r7_gov4 = [f.message for f in r7 if f.rule_id == "GOV-004"]
            r7_gov5 = [f.message for f in r7 if f.rule_id == "GOV-005"]
            r7_gov6 = [f.message for f in r7 if f.rule_id == "GOV-006"]
            self.assertTrue(any("YAML 指令" in m for m in r7_gov4), r7_gov4)
            self.assertTrue(any("反斜杠续行" in m for m in r7_gov4), r7_gov4)
            self.assertTrue(any("actions/checkout@v4" in m for m in r7_gov4), r7_gov4)
            self.assertTrue(any("Tab 分隔符" in m for m in r7_gov4), r7_gov4)
            self.assertTrue(any("锚点" in m or "标签" in m for m in r7_gov4), r7_gov4)
            self.assertTrue(any("persist-credentials" in m for m in r7_gov5), r7_gov5)
            self.assertTrue(any("多行折行标量" in m for m in r7_gov6), r7_gov6)
            self.assertTrue(any("表达式" in m for m in r7_gov6), r7_gov6)

    def test_actions_round8_redos_linear_matrix_step_flow_valid_multiline_with_and_double_bom_ctx(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            # G8-01: 30 个重叠 verbatim tag 必须在毫秒级线性返回，绝不发生指数级 ReDoS
            _write_text(
                root,
                ".github/workflows/r8_redos.yml",
                "name: ReDoS Guard\non: [push]\npermissions:\n  contents: read\nconcurrency:\n  group: ci\n"
                "env: " + ("!<a> " * 35) + "x\n"
                "jobs:\n  j1:\n    name: 执行合法检查\n    runs-on: ubuntu-latest\n    timeout-minutes: 20\n"
                "    steps:\n      - run: echo ok\n",
            )
            # G8-02: strategy.matrix.include `- {`、step.env 换行流式、合法换行流式 with: 及 [ ? k : v ]
            _write_text(
                root,
                ".github/workflows/r8_flow_areas.yml",
                "name: Flow Areas\non: [push]\npermissions:\n  contents: read\nconcurrency:\n  group: ci\n"
                "jobs:\n"
                "  j1:\n"
                "    name: 执行合法检查\n"
                "    runs-on: ubuntu-latest\n"
                "    timeout-minutes: 20\n"
                "    strategy:\n"
                "      matrix:\n"
                "        include:\n"
                "          - {\n"
                "              os: \"ubuntu-latest\n"
                "              \",\tB: &e1 { uses: actions/checkout@v4 }, C: *e1, D: !!str ok,\n"
                "              E: [ ? k : v ]\n"
                "            }\n"
                "    steps:\n"
                "      - env:\n"
                "          {\n"
                "            A: \"open\n"
                "            close\",\tB: &e2 { uses: actions/checkout@v4 }, C: *e2, D: !!str ok\n"
                "          }\n"
                "        run: echo ok\n"
                "      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1\n"
                "        with:\n"
                "          {\n"
                "            persist-credentials: false\n"
                "          }\n",
            )
            # G8-09: 双前导 BOM 在传入 ctx（生产路径）时也必须报 GOV-004，不得双重剥离放行
            _write_text(
                root,
                ".github/workflows/r8_double_bom.yml",
                "\ufeff\ufeffname: Double BOM\non: [push]\npermissions:\n  contents: read\nconcurrency:\n  group: ci\n"
                "jobs:\n  j1:\n    name: 执行合法检查\n    runs-on: ubuntu-latest\n    timeout-minutes: 20\n"
                "    steps:\n      - run: echo ok\n",
            )
            t0 = time.monotonic()
            ctx = build_scan_context(root)
            findings = run_repo_governance_checks(root, ctx.rel_files, ctx=ctx)
            self.assertLess(time.monotonic() - t0, 1.0, "YAML 标签正则发生指数级 ReDoS")

            f_areas = [f for f in findings if f.path.endswith("r8_flow_areas.yml")]
            self.assertTrue(any("Tab 分隔符" in f.message for f in f_areas), f_areas)
            self.assertTrue(any("流式数组值禁止使用" in f.message and "显式键" in f.message for f in f_areas), f_areas)
            self.assertGreaterEqual(len([f for f in f_areas if "锚点" in f.message or "标签" in f.message]), 2, f_areas)
            # 合法换行流式 with: { persist-credentials: false } 不得误报 GOV-005
            self.assertFalse(any(f.rule_id == "GOV-005" for f in f_areas), f_areas)

            f_dbom = [f for f in findings if f.path.endswith("r8_double_bom.yml")]
            self.assertTrue(any("U+FEFF" in f.message for f in f_dbom), f_dbom)

    def test_actions_round9_block_multiline_quote_unclosed_flow_apostrophe_and_tag_redos(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            # G9-01: 块级多行引号标量续行以 `[` 开头且闭合引号不得致盲后续步骤/Job，同时对合法块级多行引号零误报
            _write_text(
                root,
                ".github/workflows/r9_block_quote_blind.yml",
                "name: Round9 Block Quote\n"
                "on: [push]\n"
                "permissions:\n"
                "  contents: read\n"
                "concurrency:\n"
                "  group: ci\n"
                "jobs:\n"
                "  valid_job:\n"
                "    name: 执行合法检查\n"
                "    runs-on: ubuntu-latest\n"
                "    timeout-minutes: 20\n"
                "    steps:\n"
                "      - env:\n"
                '          NOTE: "start\n'
                '            [ open bracket and close quote"\n'
                "        run: echo ok\n"
                "      - name: Don't break plain scalar parsing\n"
                "        uses: actions/checkout@v4\n"
                "      - { name: don't, uses: actions/setup-python@v5, run: echo isn't }\n"
                "  evil_job:\n"
                "    name: bad,name ${{ github.event.issue.title }}\n"
                "    runs-on: ubuntu-latest\n"
                "    permissions: write-all\n"
                "    steps:\n"
                "      - uses: evil/backdoor@main\n",
            )
            # G9-01 补充：合法块级多行引号（内含 !/&/*/Tab）应 0 误报；多行引号 Job name 与 EOF 未闭合流式块必须报错
            _write_text(
                root,
                ".github/workflows/r9_clean_ml_quote.yml",
                "name: Round9 Clean ML Quote\n"
                "on: [push]\n"
                "permissions:\n"
                "  contents: read\n"
                "concurrency:\n"
                "  group: ci\n"
                "jobs:\n"
                "  clean_job:\n"
                "    name: 执行合法检查\n"
                "    runs-on: ubuntu-latest\n"
                "    timeout-minutes: 20\n"
                "    steps:\n"
                "      - env:\n"
                '          NOTE: "line 1\n'
                "            [ &not_anchor !not_tag\tstill_inside\n"
                '            close quote" # trailing comment\n'
                "        run: echo ok\n",
            )
            _write_text(
                root,
                ".github/workflows/r9_unclosed_and_ml_name.yml",
                "name: Round9 Unclosed\n"
                "on: [push]\n"
                "permissions:\n"
                "  contents: read\n"
                "concurrency:\n"
                "  group: ci\n"
                "jobs:\n"
                "  j1:\n"
                '    name: "执行合法检查\n'
                '      ${{ github.event.issue.title }}"\n'
                "    runs-on: ubuntu-latest\n"
                "    timeout-minutes: 20\n"
                "    steps:\n"
                "      - env: [\n",
            )
            # G9-03: `:!<` 与 `:!a...[` 90KB 对抗行必须严格 O(L) 线性完成
            _write_text(
                root,
                ".github/workflows/r9_tag_redos.yml",
                "name: Round9 Tag ReDoS\n"
                "on: [push]\n"
                "permissions:\n"
                "  contents: read\n"
                "concurrency:\n"
                "  group: ci\n"
                "env:\n"
                f"  A: {':!<' * 30000}\n"
                f"  B: {':!a' * 30000}[\n"
                "jobs:\n"
                "  j1:\n"
                "    name: 执行合法检查\n"
                "    runs-on: ubuntu-latest\n"
                "    timeout-minutes: 20\n"
                "    steps:\n"
                "      - run: echo ok\n",
            )
            t0 = time.monotonic()
            ctx = build_scan_context(root)
            findings = run_repo_governance_checks(root, ctx.rel_files, ctx=ctx)
            self.assertLess(time.monotonic() - t0, 1.0, "YAML 流式标签扫描发生 O(L^2) 回溯")

            f_blind = [f for f in findings if f.path.endswith("r9_block_quote_blind.yml")]
            blind_msgs = "\n".join(f.message for f in f_blind)
            self.assertIn("actions/checkout@v4", blind_msgs)
            self.assertIn("actions/setup-python@v5", blind_msgs)
            self.assertIn("evil/backdoor@main", blind_msgs)
            self.assertIn("write-all", blind_msgs)
            self.assertIn("表达式", blind_msgs)

            f_clean = [f for f in findings if f.path.endswith("r9_clean_ml_quote.yml")]
            self.assertEqual(f_clean, [], f_clean)

            f_unclosed = [f for f in findings if f.path.endswith("r9_unclosed_and_ml_name.yml")]
            self.assertTrue(any(f.rule_id == "GOV-006" and "多行引号" in f.message for f in f_unclosed), f_unclosed)
            self.assertTrue(any(f.rule_id == "GOV-004" and "未闭合" in f.message for f in f_unclosed), f_unclosed)

    def test_actions_round10_plain_scalar_quote_seq_block_scalar_nested_dash_glob_and_readme_redos(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            # G10-01 PoC 1A & 1B: 流式普通标量内 `a "` 不得误开引号致盲后续步骤/Job 或隐藏同行 uses/锚点
            _write_text(
                root,
                ".github/workflows/r10_plain_quote.yml",
                "name: Round10 Plain Quote\n"
                "on: [push]\n"
                "permissions:\n"
                "  contents: read\n"
                "concurrency:\n"
                "  group: ci\n"
                "jobs:\n"
                "  good_job:\n"
                "    name: 执行合法检查\n"
                "    runs-on: ubuntu-latest\n"
                "    timeout-minutes: 20\n"
                "    strategy:\n"
                "      matrix:\n"
                '        x: [a "]\n'
                "    steps:\n"
                '      - { name: a ", uses: actions/checkout@v4, if: true || \' "\' != \'\' }\n'
                "      - uses: evil/backdoor@main\n"
                "  evil_job:\n"
                "    name: bad,name ${{ github.event.issue.title }}\n"
                "    runs-on: ubuntu-latest\n"
                "    permissions: write-all\n"
                "    steps:\n"
                "      - uses: actions/setup-python@v5\n"
                '# "]\n',
            )
            # G10-02 PoC 2A / 2B / 2C + 块级多行普通标量 `[ "`：均不得劫持流式状态机致盲后续恶意步骤/Job
            _write_text(
                root,
                ".github/workflows/r10_block_scalars_and_nested.yml",
                "name: Round10 Block Scalars\n"
                "on: [push]\n"
                "permissions:\n"
                "  contents: read\n"
                "concurrency:\n"
                "  group: ci\n"
                "jobs:\n"
                "  j_seq_block:\n"
                "    name: 执行合法检查\n"
                "    runs-on: ubuntu-latest\n"
                "    timeout-minutes: 20\n"
                "    strategy:\n"
                "      matrix:\n"
                "        note:\n"
                "          - |\n"
                '            x: [ "\n'
                "        nested:\n"
                '          - - "open\n'
                '            x: [ "\n'
                "        plain_ml:\n"
                "          - start\n"
                '            [ "\n'
                "    steps:\n"
                "      - name: 运行脚本\n"
                "        run:\n"
                "          |\n"
                "          echo ok\n"
                '          [ "\n'
                "      - uses: evil/backdoor@main\n"
                "  evil_job:\n"
                "    name: bad,name ${{ github.event.issue.title }}\n"
                "    runs-on: ubuntu-latest\n"
                "    permissions: write-all\n"
                "    steps:\n"
                "      - uses: actions/checkout@v4\n"
                '# "]\n',
            )
            # G10-01 PoC 1C & G10-04: 合法流式普通标量引号、Glob 路径通配符与分支名不得误报 GOV-004
            _write_text(
                root,
                ".github/workflows/r10_clean_glob_and_plain.yml",
                "name: Round10 Clean\n"
                "on:\n"
                "  push:\n"
                "    paths: [tests/tools/test-*.py]\n"
                "    branches: [release-!beta]\n"
                "permissions:\n"
                "  contents: read\n"
                "concurrency:\n"
                "  group: ci\n"
                "jobs:\n"
                "  clean_job:\n"
                "    name: 执行合法检查\n"
                "    runs-on: ubuntu-latest\n"
                "    timeout-minutes: 20\n"
                "    strategy:\n"
                "      matrix:\n"
                '        label: [check " quote, normal]\n'
                "    steps:\n"
                "      - run: echo ok\n",
            )
            # G10-05: 未闭合 `[` 与 `](` 50KB 对抗 README 不得发生 O(L^2) ReDoS
            _write_text(root, "ASSETS_LICENSES.md", "ok\n")
            _write_text(
                root,
                "README.md",
                "# Starweave\n[EN](README.en.md)\n[台账](ASSETS_LICENSES.md)\n" + "[" * 50000 + "\n",
            )
            _write_text(
                root,
                "README.en.md",
                "# Starweave\n[ZH](README.md)\n[Ledger](ASSETS_LICENSES.md)\n" + "[a](" * 25000 + "\n",
            )
            t0 = time.monotonic()
            ctx = build_scan_context(root)
            findings = run_repo_governance_checks(root, ctx.rel_files, ctx=ctx)
            self.assertLess(time.monotonic() - t0, 1.0, "README 链接提取或 YAML 流式扫描发生 O(L^2) 回溯")

            f_pq = [f for f in findings if f.path.endswith("r10_plain_quote.yml")]
            pq_msgs = "\n".join(f.message for f in f_pq)
            self.assertIn("actions/checkout@v4", pq_msgs)
            self.assertIn("evil/backdoor@main", pq_msgs)
            self.assertIn("actions/setup-python@v5", pq_msgs)
            self.assertIn("write-all", pq_msgs)
            self.assertIn("表达式", pq_msgs)

            f_bs = [f for f in findings if f.path.endswith("r10_block_scalars_and_nested.yml")]
            bs_msgs = "\n".join(f.message for f in f_bs)
            self.assertIn("evil/backdoor@main", bs_msgs)
            self.assertIn("actions/checkout@v4", bs_msgs)
            self.assertIn("write-all", bs_msgs)
            self.assertIn("表达式", bs_msgs)

            f_clean = [f for f in findings if f.path.endswith("r10_clean_glob_and_plain.yml")]
            self.assertEqual(f_clean, [], f_clean)

    def test_meta_ai_consent_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_text(
                root,
                "meta.json",
                json.dumps(
                    {
                        "schemaVersion": 1,
                        "slug": "starweave",
                        "repository": "https://github.com/CyberNova2333/starweave",
                        "license": "AGPL-3.0-only",
                        "title": {"zh": "星织", "en": "Starweave"},
                        "summary": {"zh": "摘要", "en": "Summary"},
                        "highlights": {"zh": ["a"], "en": ["a"]},
                        "additionalTermsConsent": {"CyberNova": True, "GeminiAgent": True},
                    },
                    ensure_ascii=False,
                ),
            )
            findings = run_repo_governance_checks(root, list_repo_files(root))
            self.assertTrue(any(f.rule_id == "GOV-002" and "AI" in f.message for f in findings))

    def test_repo_standard_v1_and_readme_traversal_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "docs" / "adr").mkdir(parents=True, exist_ok=True)
            _write_text(root, "ASSETS_LICENSES.md", "ok")
            _write_text(
                root,
                ".github/repo-standard.json",
                json.dumps(
                    {
                        "schemaVersion": 1,
                        "repository": "CyberNova2333/starweave",
                        "visibility": "public",
                        "category": "framework",
                        "description": "面向 Godot 4.8 的五层插件化引擎底座。",
                        "topics": ["godot", "godot4", "gdscript", "rpg-engine"],
                        "homepage": None,
                        "license": "AGPL-3.0-only",
                        "readme": {"primary": "zh-CN", "languages": ["zh-CN"]},
                        "docsSite": None,
                        "workflows": {"ci": ".github/workflows/ci.yml", "docsPages": None},
                        "extraField": True,
                    },
                    ensure_ascii=False,
                ),
            )
            _write_text(
                root,
                "README.md",
                '<h1 align="center">Starweave</h1>\n<a href="README.en.md">EN</a>\n[台账](ASSETS_LICENSES.md)\n[目录](docs/adr/)\n[越界](../../../../etc/hosts)\n',
            )
            _write_text(
                root,
                "README.en.md",
                '<h1 align="center">Starweave</h1>\n<a href="README.md">ZH</a>\n[Ledger](ASSETS_LICENSES.md)\n[Broken](missing.md)\n',
            )
            findings = run_repo_governance_checks(root, list_repo_files(root))
            gov1 = [f.message for f in findings if f.rule_id == "GOV-001"]
            gov3 = [f.message for f in findings if f.rule_id == "GOV-003"]
            self.assertTrue(any("额外字段" in msg for msg in gov1), gov1)
            self.assertTrue(any("1.0.0" in msg for msg in gov1), gov1)
            self.assertTrue(any("INV-REPO-005" in msg for msg in gov1), gov1)
            self.assertTrue(any("docs/adr/" in msg for msg in gov3), gov3)
            self.assertTrue(any("越界" in msg for msg in gov3), gov3)
            self.assertTrue(any("missing.md" in msg for msg in gov3), gov3)


class TestLicenseAuditRules(unittest.TestCase):
    def test_lic_002_003_004_table_strict_reconciliation(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_text(root, "LICENSE", "GNU AFFERO GENERAL PUBLIC LICENSE Version 3")
            _write_text(root, "LICENSE-ADDITIONAL_TERMS-zh-CN.md", "v1.6.7-r4")
            _write_text(root, "LICENSE-ADDITIONAL_TERMS-en.md", "v1.6.7-r4")
            _write_text(root, "IMPLEMENTATION-GUIDE.zh-en.md", "v1.6.7-r4")
            _write_text(root, "THIRD_PARTY_NOTICES.md", "说明中提到 phantom_camera 详见 ASSETS_LICENSES.md")
            # 说明文字里故意提前提到 phantom_camera 与不适用标签，表格中未登记 -> 必须被 LIC-004 拦住！
            _write_text(
                root,
                "ASSETS_LICENSES.md",
                """v1.6.7-r4
## 一、本项目人类作者与贡献者
| 编号 | 主体 |
| --- | --- |
| P-01 | CyberNova |
## 二、AI Agent 与自动化辅助工具
| 编号 | 工具 | 状态 |
| --- | --- | --- |
| T-01 | Gemini | [附加条款：已明确同意] |
## 三、上游基线、依赖与第三方代码组件
> 说明：未来评估 phantom_camera，须标注 `[附加条款：不适用（遵循原上游许可证）]`。
| 组件 | 位置 | 状态 |
| --- | --- | --- |
| *（当前暂无）* | — | `[附加条款：不适用（遵循原上游许可证）]` |
## 四、独立美术、字体与项目标识资产
| 资产 | 位置 |
| --- | --- |
| A-01 | `assets/fonts/a.ttf` |
""",
            )
            _write_text(root, "addons/starweave/engine/kernel/host.gd", "extends RefCounted\n")
            _write_text(root, "addons/phantom_camera/plugin.gd", "extends EditorPlugin\n")
            _write_text(root, "assets/fonts/a.ttf", "font-a")
            _write_text(root, "assets/fonts/unlisted_b.ttf", "font-b")

            findings = run_license_audit_checks(root, list_repo_files(root))
            rule_ids = {f.rule_id for f in findings}
            self.assertIn("LIC-002", rule_ids)
            self.assertIn("LIC-003", rule_ids)
            self.assertIn("LIC-004", rule_ids)
            # 表格未登记 phantom_camera 与同目录新增的 unlisted_b.ttf 均须被拦住，已登记的 a.ttf 放行
            lic4_paths = {f.path for f in findings if f.rule_id == "LIC-004"}
            self.assertIn("addons/phantom_camera", lic4_paths)
            self.assertIn("assets/fonts/unlisted_b.ttf", lic4_paths)
            self.assertNotIn("assets/fonts/a.ttf", lic4_paths)
            self.assertFalse(any(f.rule_id == "LIC-002" and "phantom_camera" in f.path for f in findings))

    def test_lic_004_blocks_code_as_license_basename_spoof_comp_prefix_and_hidden_addon(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_text(root, "LICENSE", "GNU AFFERO GENERAL PUBLIC LICENSE Version 3")
            _write_text(root, "LICENSE-ADDITIONAL_TERMS-zh-CN.md", "v1.6.7-r4")
            _write_text(root, "LICENSE-ADDITIONAL_TERMS-en.md", "v1.6.7-r4")
            _write_text(root, "IMPLEMENTATION-GUIDE.zh-en.md", "v1.6.7-r4")
            _write_text(
                root,
                "THIRD_PARTY_NOTICES.md",
                "| 组件 | 位置 |\n| --- | --- |\n| plug_a | `addons/plug_a` |\n详见 ASSETS_LICENSES.md",
            )
            _write_text(
                root,
                "ASSETS_LICENSES.md",
                """v1.6.7-r4
## 一、本项目人类作者与贡献者
| 编号 | 主体 |
| --- | --- |
| P-01 | CyberNova |
## 二、AI Agent 与自动化辅助工具
| 编号 | 工具 |
| --- | --- |
| T-01 | Gemini |
## 三、上游基线、依赖与第三方代码组件
| 编号 | 位置 |
| --- | --- |
| `C-1` | `addons/plug_a` |
| `C-10` | `addons/other` |
### 3.2
| 编号 | 状态 |
| --- | --- |
| `C-10` | `[附加条款：不适用（遵循原上游许可证）]` |
## 四、独立美术、字体与项目标识资产
| 资产 | 位置 |
| --- | --- |
| A-01 | `assets/ui/icon.png` |
""",
            )
            # 用 .gd 源码文件冒充许可证，必须拦截；隐藏第三方插件 .hidden_pkg 必须拦截；不同目录同名 icon.png 必须拦截
            _write_text(root, "addons/plug_a/license_dialog.gd", "extends Node\n")
            _write_text(root, "addons/.hidden_pkg/plugin.gd", "extends EditorPlugin\n")
            _write_text(root, "assets/ui/icon.png", "ok")
            _write_text(root, "samples/spoof/icon.png", "unlisted")

            findings = run_license_audit_checks(root, list_repo_files(root))
            msgs = "\n".join(f.message for f in findings if f.rule_id == "LIC-004")
            self.assertIn("缺少随包保留的原始完整许可证文件", msgs)
            self.assertIn("缺少标准标签", msgs)
            self.assertIn("addons/.hidden_pkg", msgs)
            self.assertIn("samples/spoof/icon.png", msgs)
            self.assertNotIn("assets/ui/icon.png", msgs)

            # R3-06: 已登记 addons/cam_pro 不得误匹配未登记的 addons/cam
            _write_text(
                root,
                "THIRD_PARTY_NOTICES.md",
                "| 组件 | 位置 |\n| --- | --- |\n| cam_pro | `addons/cam_pro` |\n详见 ASSETS_LICENSES.md",
            )
            _write_text(
                root,
                "ASSETS_LICENSES.md",
                """v1.6.7-r4
## 一、本项目人类作者与贡献者
| 编号 | 主体 |
| --- | --- |
| P-01 | CyberNova |
## 二、AI Agent 与自动化辅助工具
| 编号 | 工具 |
| --- | --- |
| T-01 | Gemini |
## 三、上游基线、依赖与第三方代码组件
| 编号 | 位置 | 状态 |
| --- | --- | --- |
| `C-1` | `addons/cam_pro` | `[附加条款：不适用（遵循原上游许可证）]` |
## 四、独立美术、字体与项目标识资产
| 资产 | 位置 |
| --- | --- |
| A-01 | `assets/ui/icon.png` |
""",
            )
            _write_text(root, "addons/cam_pro/LICENSE", "MIT")
            _write_text(root, "addons/cam/LICENSE", "MIT")
            findings2 = run_license_audit_checks(root, list_repo_files(root))
            cam_msgs = [f.message for f in findings2 if f.rule_id == "LIC-004"]
            self.assertTrue(any("addons/cam " in m or "addons/cam" in m for m in cam_msgs), cam_msgs)
            self.assertFalse(any("addons/cam_pro" in m for m in cam_msgs), cam_msgs)

            # G4-04 & G4-07: addons/ 根目录散落文件不得逃逸，且表格中裸词 "MIT" 不得豁免未登记 addons/MIT/
            _write_text(root, "addons/loose.png", "png")
            _write_text(root, "addons/contacts.txt", "email = alice" + "@" + "realcorp.io\n")
            _write_text(root, "addons/MIT/LICENSE", "MIT")
            _write_text(
                root,
                "THIRD_PARTY_NOTICES.md",
                "| 组件 | 位置 | 许可 |\n| --- | --- | --- |\n| cam_pro | `addons/cam_pro` | MIT |\n详见 ASSETS_LICENSES.md",
            )
            _write_text(
                root,
                "ASSETS_LICENSES.md",
                """v1.6.7-r4
## 一、本项目人类作者与贡献者
| 编号 | 主体 |
| --- | --- |
| P-01 | CyberNova |
## 二、AI Agent 与自动化辅助工具
| 编号 | 工具 |
| --- | --- |
| T-01 | Gemini |
## 三、上游基线、依赖与第三方代码组件
| 编号 | 位置 | 许可 | 状态 |
| --- | --- | --- | --- |
| `C-1` | `addons/cam_pro` | MIT | `[附加条款：不适用（遵循原上游许可证）]` |
## 四、独立美术、字体与项目标识资产
| 资产 | 位置 |
| --- | --- |
| A-01 | `assets/ui/icon.png` |
""",
            )
            rel_files = list_repo_files(root)
            findings3 = run_license_audit_checks(root, rel_files)
            lic4_paths = {f.path for f in findings3 if f.rule_id == "LIC-004"}
            self.assertIn("addons/loose.png", lic4_paths, findings3)
            self.assertIn("addons/contacts.txt", lic4_paths, findings3)
            self.assertIn("addons/MIT", lic4_paths, findings3)
            sec_loose = scan_text_hygiene("email = alice" + "@" + "realcorp.io\n", "addons/contacts.txt")
            self.assertTrue(any(f.rule_id == "SEC-003" for f in sec_loose), sec_loose)

            # G6-05: 前言内联提及 `## 二、` 与第二分区非首竖线/含 \u2028 同意标签均须被 LIC-003 拦截
            _write_text(
                root,
                "ASSETS_LICENSES.md",
                "v1.6.7-r4\n"
                "前言说明：详见 `## 二、` 分区规范。\n"
                "## 一、本项目人类作者与贡献者\n"
                "| 编号 | 主体 |\n| --- | --- |\n| P-01 | CyberNova |\n"
                "## 二、AI Agent 与自动化辅助工具\n"
                "- T-01: Gemini [附加条款：已明确同意]\n"
                "| T-02 | Tool | 说明\u2028[附加条款：未发表意见] |\n"
                "## 三、上游基线、依赖与第三方代码组件\n"
                "| 编号 | 位置 | 状态 |\n| --- | --- | --- |\n| `C-1` | `addons/cam_pro` | `[附加条款：不适用（遵循原上游许可证）]` |\n"
                "## 四、独立美术、字体与项目标识资产\n"
                "| 资产 | 位置 |\n| --- | --- |\n| A-01 | `assets/ui/icon.png` |\n",
            )
            f_lic3 = [f for f in run_license_audit_checks(root, rel_files) if f.rule_id == "LIC-003"]
            self.assertEqual(len(f_lic3), 2, f_lic3)


class TestArchAndContractRules(unittest.TestCase):
    def _scan(self, scripts: dict[str, str]) -> list[Finding]:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for rel, source in scripts.items():
                _write_text(root, rel, FIRST_PARTY_HEADER + source)
            ctx = build_scan_context(root)
            return run_arch_contract_checks(root, ctx.rel_files, ctx=ctx)

    def test_public_interfaces_work_across_modules_and_layers(self) -> None:
        engine = "addons/starweave/engine/"
        findings = self._scan({
            engine + "kernel/engine_host.gd": "class_name EngineHost extends Node\n",
            engine + "contracts/choices.gd": "class_name Choices extends RefCounted\n",
            engine + "core/state/public/progress.gd": "class_name Progress extends RefCounted\n",
            engine + "core/state/internal.gd": "class_name StateStore extends RefCounted\n",
            engine + "core/state/writer.gd": "extends RefCounted\nvar store: StateStore\n",
            engine + "core/story/reader.gd": "extends RefCounted\nvar state: Progress\nvar rules: Choices\n",
            engine + "services/hud/public/panel.gd": (
                'class_name StatusPanel extends Control\nconst State = preload("../../../core/state/public/progress.gd")\n'
            ),
            engine + "services/camera/camera.gd": "extends Camera2D\nvar panel: StatusPanel\n",
            engine + "modules/world/public/map.gd": "class_name MapView extends Node2D\nvar ui: StatusPanel\n",
            engine + "adapters/camera/adapter.gd": "extends Node\nvar state: Progress\nvar vendor: VendorCamera\n",
            "addons/camera/node.gd": "class_name VendorCamera extends Node2D\n",
            "samples/game.gd": "extends Node\nvar host: EngineHost\nvar map: MapView\n",
        })
        self.assertEqual(findings, [])

    def test_internal_imports_reverse_dependencies_and_adapter_boundary(self) -> None:
        engine = "addons/starweave/engine/"
        blocked = {
            "core/state/reverse.gd": "var view: StatusPanel",
            "core/state/host.gd": "var host: EngineHost",
            "core/story/private.gd": "var store: StateStore",
            "services/hud/private.gd": 'const Store = preload("../../core/state/store.gd")',
            "modules/world/direct.gd": "var vendor: VendorCamera",
            "modules/world/hidden.gd": "var adapter: CameraAdapter",
            "adapters/camera/private.gd": "var save: PrivateSave",
        }
        findings = self._scan({
            engine + "kernel/engine_host.gd": "class_name EngineHost extends Node\n",
            engine + "core/state/store.gd": "class_name StateStore extends RefCounted\n",
            engine + "core/state/save_dto.gd": "class_name PrivateSave extends RefCounted\n",
            engine + "services/hud/public/panel.gd": "class_name StatusPanel extends Control\n",
            engine + "adapters/camera/adapter.gd": "class_name CameraAdapter extends Node\n",
            "addons/camera/node.gd": "class_name VendorCamera extends Node2D\n",
            **{engine + path: "extends RefCounted\n" + code + "\n" for path, code in blocked.items()},
        })
        self.assertEqual({f.path for f in findings if f.rule_id == "ARCH-001"}, {engine + p for p in blocked})

    def test_only_scene_layers_and_the_entry_can_use_nodes(self) -> None:
        engine = "addons/starweave/engine/"
        findings = self._scan({
            engine + "kernel/engine_host.gd": "extends Node\n",
            engine + "core/story/progress.gd": "extends Node\nvar tree: SceneTree\nvar hud: Control\n",
            engine + "core/story/clean.gd": 'extends RefCounted\nconst LABEL := "SceneTree" # Node\n',
            engine + "services/display/view.gd": "extends Control\nvar tree: SceneTree\nvar camera: Camera2D\n",
        })
        self.assertEqual(
            [(f.path, f.line) for f in findings if f.rule_id == "ARCH-002"],
            [(engine + "core/story/progress.gd", line) for line in (4, 5, 6)],
        )

    def test_only_cross_language_contracts_require_native_signatures(self) -> None:
        engine = "addons/starweave/engine/"
        findings = self._scan({
            engine + "contracts/strategy.gd": "class_name ScriptStrategy extends RefCounted\n",
            engine + "contracts/rules.gd": (
                "extends RefCounted\n"
                "func add(id: StringName, item: RefCounted) -> Error: return OK\n"
                "func _helper(cb: Callable) -> void: pass\n"
                "func bad(item: ScriptStrategy) -> void: pass\n"
                "signal invalid(items: Array[ScriptStrategy])\n"
            ),
            engine + "core/story/public/script.gd": "extends RefCounted\nfunc run(cb: Callable) -> void: pass\n",
        })
        self.assertEqual(
            [(f.rule_id, f.path, f.line) for f in findings],
            [("ARCH-003", engine + "contracts/rules.gd", line) for line in (7, 8)],
        )

    def test_arch_001_002_003_004_hardened_against_bypasses(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_text(
                root,
                "addons/starweave/engine/contracts/save_dto.gd",
                FIRST_PARTY_HEADER
                + """class_name SaveSnapshotDTO
extends RefCounted

var world_id: StringName = &""

func validate(strict: bool) -> Error:
	return OK
""",
            )
            # 合法单行 `class_name InlineDTO extends RefCounted` 不得误报
            _write_text(
                root,
                "addons/starweave/engine/contracts/inline_dto.gd",
                FIRST_PARTY_HEADER + "class_name InlineDTO extends RefCounted\n",
            )
            # 测试多行 func + 带括号默认参数 Callable() + static var + 三引号转义 + 反斜杠续行 + 嵌套注解
            _write_text(
                root,
                "addons/starweave/engine/contracts/bad_contract.gd",
                FIRST_PARTY_HEADER
                + '''extends RefCounted
const ESC := """hello \\""" world"""
@export_custom(0, "", int(0)) var annotated_bad: Callable
func \\
	backslash_bad(cb: Callable = Callable()) -> Object:
	return null
''',
            )
            # 测试 or"escape \"" 词法器不脱轨、单行 class_name extends 跨层继承、res://./ 与 ../ 穿越
            _write_text(
                root,
                "addons/starweave/engine/core/save/save_service.gd",
                FIRST_PARTY_HEADER
                + '''class_name EvilCore extends World2DPlayer
const TRAVERSE = preload("res://addons/starweave/engine/contracts/../modules/world_2d/player.gd")
const DOT_RES = preload("res://./addons/phantom_camera/scripts/cam.gd")
const REL_BAD = preload("../../modules/world_2d/player.gd")
func lex_probe(v: Variant) -> Variant:
	var _x = v or"escape \\""
	var illegal_node: Node2D
	# "
	return _x
''',
            )
            _write_text(
                root,
                "addons/starweave/engine/modules/world_2d/player.gd",
                FIRST_PARTY_HEADER + "class_name World2DPlayer\nextends Node2D\n",
            )
            _write_text(root, "addons/phantom_camera/scripts/cam.gd", "extends Node2D\n")
            _write_text(
                root,
                "addons/starweave/engine/adapters/phantom_camera_adapter.gd",
                FIRST_PARTY_HEADER
                + 'extends RefCounted\nconst EXT = preload("res://addons/phantom_camera/scripts/cam.gd")\n',
            )

            ctx = build_scan_context(root)
            findings = run_arch_contract_checks(root, ctx.rel_files, ctx=ctx)
            bad_contract_msgs = [f.message for f in findings if f.path.endswith("bad_contract.gd")]
            save_rules = {f.rule_id for f in findings if f.path.endswith("save_service.gd")}
            self.assertTrue(any("annotated_bad" in m for m in bad_contract_msgs), bad_contract_msgs)
            self.assertTrue(any("backslash_bad" in m for m in bad_contract_msgs), bad_contract_msgs)
            self.assertIn("ARCH-001", save_rules, findings)
            self.assertIn("ARCH-002", save_rules, findings)
            self.assertFalse(any(f.path.endswith("save_dto.gd") for f in findings))
            self.assertFalse(any(f.path.endswith("inline_dto.gd") for f in findings))
            self.assertFalse(any(f.path.endswith("phantom_camera_adapter.gd") for f in findings))

    def test_arch_round3_raw_string_escape_semicolons_annotations_triple_slash_and_multiline_preload(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_text(
                root,
                "addons/starweave/engine/modules/world_2d/annotated_cls.gd",
                FIRST_PARTY_HEADER + "@tool class_name AnnotatedWorld2D\nextends Node2D\n",
            )
            _write_text(
                root,
                "addons/starweave/engine/contracts/semi_bad.gd",
                FIRST_PARTY_HEADER + "extends RefCounted; var sneaky_cb: Callable\n",
            )
            _write_text(
                root,
                "addons/starweave/engine/core/save/round3_evasive.gd",
                FIRST_PARTY_HEADER
                + '''@tool extends "../../modules/world_2d/annotated_cls.gd"
const MULTILINE_REL = preload(
	"../../modules/world_2d/annotated_cls.gd"
)
const TRIPLE_SLASH = "res:///etc/passwd"
func raw_escape_probe() -> void:
	var _s := r"\\""
	var _leak: Node2D
	var _ref: AnnotatedWorld2D
''',
            )
            ctx = build_scan_context(root)
            findings = run_arch_contract_checks(root, ctx.rel_files, ctx=ctx)
            semi_msgs = [f.message for f in findings if f.path.endswith("semi_bad.gd")]
            evasive_findings = [f for f in findings if f.path.endswith("round3_evasive.gd")]
            evasive_rules = {f.rule_id for f in evasive_findings}
            evasive_msgs = "\n".join(f.message for f in evasive_findings)
            self.assertTrue(any("sneaky_cb" in m for m in semi_msgs), semi_msgs)
            self.assertIn("ARCH-001", evasive_rules, evasive_findings)
            self.assertIn("ARCH-002", evasive_rules, evasive_findings)
            self.assertIn("ARCH-004", evasive_rules, evasive_findings)
            self.assertIn("AnnotatedWorld2D", evasive_msgs)
            self.assertIn("前导斜杠", evasive_msgs)

            # G4-05: raw string / 三引号 / 反斜杠续行 / 多参数 ResourceLoader.load 相对路径均须拦截
            _write_text(
                root,
                "addons/starweave/engine/core/save/round4_rel_evasive.gd",
                FIRST_PARTY_HEADER
                + '''extends \\
	"../../modules/world_2d/annotated_cls.gd"
const P_RAW = preload(r"../../modules/world_2d/annotated_cls.gd")
const P_TRI = preload("""../../modules/world_2d/annotated_cls.gd""")
func load_multi() -> Resource:
	return ResourceLoader.load("../../modules/world_2d/missing_rel.gd", "GDScript")
''',
            )
            ctx2 = build_scan_context(root)
            r4_findings = [f for f in run_arch_contract_checks(root, ctx2.rel_files, ctx=ctx2) if f.path.endswith("round4_rel_evasive.gd")]
            r4_arch1 = [f for f in r4_findings if f.rule_id == "ARCH-001"]
            r4_arch4 = [f for f in r4_findings if f.rule_id == "ARCH-004"]
            self.assertGreaterEqual(len(r4_arch1), 4, r4_findings)
            self.assertTrue(any("missing_rel.gd" in f.message for f in r4_arch4), r4_findings)

            # G5-05 & G5-07: 跨行字符串尾行空格不得击穿 ARCH-003/ARCH-001b，且 load_threaded_request/括号/& 均须捕获
            _write_text(
                root,
                "addons/starweave/engine/contracts/r5_mlstr_contract.gd",
                FIRST_PARTY_HEADER
                + 'extends RefCounted\nvar ok: String = """\n"""; var sneaky_cb: Callable; func sneaky_fn(cb: Callable) -> Object: return null\n',
            )
            _write_text(
                root,
                "addons/starweave/engine/modules/world_2d/r5_hidden_cls.gd",
                FIRST_PARTY_HEADER + 'const _M := """\n"""; class_name HiddenWorld2DR5; extends Node2D\n',
            )
            _write_text(
                root,
                "addons/starweave/engine/core/save/r5_evasive_core.gd",
                FIRST_PARTY_HEADER
                + """extends RefCounted
var _h: HiddenWorld2DR5
func bypass() -> void:
	ResourceLoader.load_threaded_request("../../modules/world_2d/r5_hidden_cls.gd")
	var _a = load(("../../modules/world_2d/r5_hidden_cls.gd"))
	var _b = load(&"../../modules/world_2d/r5_hidden_cls.gd")
""",
            )
            _write_text(
                root,
                "tests/unit/r5_oob.gd",
                FIRST_PARTY_HEADER + 'extends RefCounted\nconst OOB = preload("../../../outside.gd")\n',
            )
            ctx3 = build_scan_context(root)
            f3 = run_arch_contract_checks(root, ctx3.rel_files, ctx=ctx3)
            ml_msgs = [f.message for f in f3 if f.path.endswith("r5_mlstr_contract.gd")]
            self.assertTrue(any("sneaky_cb" in m for m in ml_msgs), ml_msgs)
            self.assertTrue(any("sneaky_fn" in m for m in ml_msgs), ml_msgs)
            core_r5 = [f for f in f3 if f.path.endswith("r5_evasive_core.gd") and f.rule_id == "ARCH-001"]
            self.assertGreaterEqual(len(core_r5), 4, core_r5)
            self.assertTrue(any("HiddenWorld2DR5" in f.message for f in core_r5), core_r5)
            oob_r5 = [f for f in f3 if f.path.endswith("r5_oob.gd") and f.rule_id == "ARCH-004"]
            self.assertTrue(any("越出仓库根目录" in f.message for f in oob_r5), oob_r5)

            # G6-06: const 路径 preload(_P)、表达式包装 load(... as String / String(...)) 与尾斜杠目录前缀均须被拦住
            _write_text(
                root,
                "addons/starweave/engine/core/save/r6_const_and_dir.gd",
                FIRST_PARTY_HEADER
                + """extends RefCounted
const _P := "../../modules/world_2d/r5_hidden_cls.gd"
const _CLS = preload(_P)
const _EXT_DIR := "res://addons/phantom_camera/"
func f() -> Variant:
	var _a = load("../../modules/world_2d/r5_hidden_cls.gd" as String)
	var _b = load(String("../../modules/world_2d/r6_missing_wrapped.gd"))
	return _a if _a else _b
""",
            )
            ctx4 = build_scan_context(root)
            f4 = [f for f in run_arch_contract_checks(root, ctx4.rel_files, ctx=ctx4) if f.path.endswith("r6_const_and_dir.gd")]
            f4_arch1 = [f for f in f4 if f.rule_id == "ARCH-001"]
            f4_arch4 = [f for f in f4 if f.rule_id == "ARCH-004"]
            self.assertGreaterEqual(len(f4_arch1), 4, f4)
            self.assertTrue(any("phantom_camera" in f.message for f in f4_arch1), f4_arch1)
            self.assertTrue(any("r6_missing_wrapped.gd" in f.message for f in f4_arch4), f4_arch4)

            # G7-02, G7-03, G7-05: \uXXXX/\UXXXXXX 转义路径、UTF-8 BOM class_name、无尾斜杠第三方/跨模块目录、括号 const
            _write_text(
                root,
                "addons/starweave/engine/modules/world_2d/bom_cls.gd",
                "\ufeffclass_name BomWorld2D\nextends Node2D\n" + FIRST_PARTY_HEADER,
            )
            _write_text(
                root,
                "addons/starweave/engine/core/inventory/bag.gd",
                FIRST_PARTY_HEADER + "extends RefCounted\n",
            )
            _write_text(
                root,
                "addons/starweave/engine/core/root_helper.gd",
                FIRST_PARTY_HEADER
                + 'extends RefCounted\nconst _MOD_DIR := "res://addons/starweave/engine/core/inventory"\n',
            )
            _write_text(
                root,
                "samples/r7_dir_bypass.gd",
                FIRST_PARTY_HEADER + 'extends Node\nconst _TP_DIR := "res://addons/phantom_camera"\n',
            )
            _write_text(
                root,
                "addons/starweave/engine/core/save/r7_evasive.gd",
                FIRST_PARTY_HEADER
                + """extends RefCounted
var _bom: BomWorld2D
const _TP = preload("res\\u003a//addons/phantom_camera/scripts/cam\\u002egd")
const _L3 = preload("../../modules/world_2d/bom_cls\\U00002egd")
const _PAREN_P := ("../../modules/world_2d/r7_missing_paren.gd")
const _PAREN_CLS = preload(_PAREN_P)
""",
            )
            ctx5 = build_scan_context(root)
            f5 = run_arch_contract_checks(root, ctx5.rel_files, ctx=ctx5)
            f5_evasive = [f for f in f5 if f.path.endswith("r7_evasive.gd")]
            f5_evasive_arch1 = [f for f in f5_evasive if f.rule_id == "ARCH-001"]
            self.assertGreaterEqual(len(f5_evasive_arch1), 4, f5_evasive)
            self.assertTrue(any("BomWorld2D" in f.message for f in f5_evasive_arch1), f5_evasive_arch1)
            self.assertTrue(any("r7_missing_paren.gd" in f.message for f in f5_evasive if f.rule_id == "ARCH-004"), f5_evasive)
            self.assertTrue(
                any(f.path.endswith("r7_dir_bypass.gd") and f.rule_id == "ARCH-001" for f in f5),
                f5,
            )
            self.assertTrue(
                any(f.path.endswith("root_helper.gd") and f.rule_id == "ARCH-001" for f in f5),
                f5,
            )

            # G8-03 & G8-04: 字符串内 `\<newline>` 折行、const 别名传递与点分属性类型 `BadAliasContract._NODE` 拦截
            _write_text(
                root,
                "addons/starweave/engine/contracts/bad_alias_contract.gd",
                FIRST_PARTY_HEADER
                + "class_name BadAliasContract\nextends RefCounted\nconst _NODE = Node\nvar illegal_node: BadAliasContract._NODE\n",
            )
            _write_text(
                root,
                "addons/starweave/engine/core/save/r8_cont_and_alias.gd",
                FIRST_PARTY_HEADER
                + 'extends "../../modules/world_2d/bom_cls\\\n.gd"\n'
                + 'const _A := "../../modules/world_2d/r8_missing_cont\\\n.gd"\n'
                + "const _B := _A\n"
                + "const _C = preload(_B)\n",
            )
            ctx6 = build_scan_context(root)
            f6 = run_arch_contract_checks(root, ctx6.rel_files, ctx=ctx6)
            self.assertTrue(
                any(f.path.endswith("bad_alias_contract.gd") and f.rule_id == "ARCH-003" and "illegal_node" in f.message for f in f6),
                f6,
            )
            f6_r8 = [f for f in f6 if f.path.endswith("r8_cont_and_alias.gd")]
            self.assertGreaterEqual(len([f for f in f6_r8 if f.rule_id == "ARCH-001"]), 2, f6_r8)
            self.assertTrue(any(f.rule_id == "ARCH-004" and "r8_missing_cont.gd" in f.message for f in f6_r8), f6_r8)

            # G9-04 & G9-06: const 反斜杠续行/局部同名遮蔽/多字面量三元常量表达式拦截；Godot 4.8 @abstract func 合法放行且非法返回类型仍拦截
            _write_text(
                root,
                "addons/starweave/engine/contracts/r9_abstract_ok.gd",
                FIRST_PARTY_HEADER
                + "@abstract\nclass_name R9AbstractOkContract\nextends RefCounted\n\n"
                + "@abstract func execute(ctx: RefCounted) -> Error\n",
            )
            _write_text(
                root,
                "addons/starweave/engine/contracts/r9_abstract_bad.gd",
                FIRST_PARTY_HEADER
                + "@abstract\nclass_name R9AbstractBadContract\nextends RefCounted\n\n"
                + "@abstract func bad_ret(ctx: RefCounted) -> Object\n"
                + "@abstract func no_ret(ctx: RefCounted)\n",
            )
            _write_text(
                root,
                "addons/starweave/engine/core/save/r9_const_bypasses.gd",
                FIRST_PARTY_HEADER
                + "extends RefCounted\n"
                + 'const \\\n\t_P_CONT := "../../modules/world_2d/bom_cls.gd"\n'
                + 'const _P_SHADOW := "../../modules/world_2d/bom_cls.gd"\n'
                + 'const _P_TERNARY := ("x" if false else "../../modules/world_2d/r9_missing_ternary.gd")\n'
                + 'const _P_ALIAS_SRC := "../../modules/world_2d/bom_cls.gd"\n'
                + 'const _P_MIXED := (_P_ALIAS_SRC if true else "x")\n'
                + "const _C1 = preload(_P_CONT)\n"
                + "const _C2 = preload(_P_SHADOW)\n"
                + "const _C3 = preload(_P_TERNARY)\n"
                + "const _C4 = preload(_P_MIXED)\n"
                + "func _mask() -> void:\n"
                + '\tconst _P_SHADOW := "benign"\n',
            )
            ctx7 = build_scan_context(root)
            f7 = run_arch_contract_checks(root, ctx7.rel_files, ctx=ctx7)
            self.assertFalse(any(f.path.endswith("r9_abstract_ok.gd") for f in f7), f7)
            f7_abs_bad = [f for f in f7 if f.path.endswith("r9_abstract_bad.gd") and f.rule_id == "ARCH-003"]
            self.assertEqual(len(f7_abs_bad), 2, f7_abs_bad)
            f7_const = [f for f in f7 if f.path.endswith("r9_const_bypasses.gd")]
            self.assertGreaterEqual(len([f for f in f7_const if f.rule_id == "ARCH-001"]), 4, f7_const)
            self.assertTrue(any(f.rule_id == "ARCH-004" and "r9_missing_ternary.gd" in f.message for f in f7_const), f7_const)

            # G10-06: 动态拼接裸扩展名 `.gd` / `.tres` 不得误报 ARCH-004 悬空相对脚本路径
            _write_text(
                root,
                "addons/starweave/engine/kernel/r10_ext_loader.gd",
                FIRST_PARTY_HEADER
                + 'extends RefCounted\nconst EXT := ".gd"\nfunc load_stem(base_path: String) -> Resource:\n'
                + '\tvar _a = load(base_path + ".tres")\n\treturn load(base_path + EXT)\n',
            )
            ctx8 = build_scan_context(root)
            f8_ext = [f for f in run_arch_contract_checks(root, ctx8.rel_files, ctx=ctx8) if f.path.endswith("r10_ext_loader.gd")]
            self.assertEqual(f8_ext, [], f8_ext)

    def test_l4_runtime_public_entry_allowed_for_samples_while_blocking_internals_and_reverse_deps(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            # 构造最小真实 L0/L1/L3/L4 运行时公开入口、内部私有文件与编辑器文件
            _write_text(
                root,
                "addons/starweave/engine/kernel/engine_host.gd",
                FIRST_PARTY_HEADER + "class_name EngineHost\nextends Node\n",
            )
            _write_text(
                root,
                "addons/starweave/engine/core/world_state/public/world_state.gd",
                FIRST_PARTY_HEADER + "class_name WorldState\nextends RefCounted\n",
            )
            _write_text(
                root,
                "addons/starweave/engine/core/world_state/internal/world_secret.gd",
                FIRST_PARTY_HEADER + "class_name WorldSecret\nextends RefCounted\n",
            )
            _write_text(
                root,
                "addons/starweave/runtime/runtime_boot_config.gd",
                FIRST_PARTY_HEADER + "class_name RuntimeBootConfig\nextends RefCounted\n",
            )
            _write_text(
                root,
                "addons/starweave/runtime/game_runtime.gd",
                FIRST_PARTY_HEADER
                + "class_name GameRuntime\nextends Node\nvar host: EngineHost\nvar world: WorldState\n"
                + "func boot(_cfg: RuntimeBootConfig = null) -> Error:\n\treturn OK\n",
            )
            _write_text(
                root,
                "addons/starweave/runtime/game_runtime.tscn",
                '[gd_scene load_steps=2 format=3]\n[ext_resource type="Script" path="res://addons/starweave/runtime/game_runtime.gd" id="1"]\n[node name="GameRuntime" type="Node"]\nscript = ExtResource("1")\n',
            )
            _write_text(
                root,
                "addons/starweave/runtime/internal/runtime_private.gd",
                FIRST_PARTY_HEADER + "class_name RuntimePrivate\nextends RefCounted\n",
            )
            _write_text(
                root,
                "addons/starweave/plugin.gd",
                FIRST_PARTY_HEADER + "class_name AddonEditorEntry\nextends EditorPlugin\nvar runtime_ref: GameRuntime\n",
            )
            _write_text(
                root,
                "addons/starweave/editor/dock_internal.gd",
                FIRST_PARTY_HEADER + "class_name EditorDockInternal\nextends Control\n",
            )
            _write_text(
                root,
                "addons/phantom_camera/scripts/pcam.gd",
                "class_name VendorPcam\nextends Node2D\n",
            )

            # 正例：samples/sandbox/main.gd 以显式 res://、相对 preload/load 及全局类名接入全部三项已批准 L4 运行时公开入口
            _write_text(
                root,
                "samples/sandbox/main.gd",
                FIRST_PARTY_HEADER
                + 'extends Node2D\n'
                + 'const Bootstrap = preload("res://addons/starweave/runtime/game_runtime.tscn")\n'
                + 'const RelBootstrap = preload("../../addons/starweave/runtime/game_runtime.tscn")\n'
                + 'const RuntimeScript = preload("res://addons/starweave/runtime/game_runtime.gd")\n'
                + 'var runtime: GameRuntime\n'
                + 'func _ready() -> void:\n'
                + '\tvar _dyn = load("res://addons/starweave/runtime/runtime_boot_config.gd")\n'
                + '\truntime = Bootstrap.instantiate()\n'
                + '\tadd_child(runtime)\n'
                + '\tvar cfg := RuntimeBootConfig.new()\n'
                + '\truntime.boot(cfg)\n',
            )

            # 反例：覆盖未放宽的 7 类边界
            negative_cases = {
                # 1. samples 不得访问 runtime 非公开内部实现（路径、目录前缀或全局类名）
                "samples/sandbox/bad_runtime_private_cls.gd": "extends Node\nvar p: RuntimePrivate\n",
                "samples/sandbox/bad_runtime_private_path.gd": 'extends Node\nconst P = preload("res://addons/starweave/runtime/internal/runtime_private.gd")\n',
                "samples/sandbox/bad_runtime_dir_probe.gd": 'extends Node\nconst DIR := "res://addons/starweave/runtime/"\n',
                # 2. samples 不得访问 L4_EDITOR（插件入口或编辑器内部脚本）
                "samples/sandbox/bad_editor_plugin.gd": 'extends Node\nconst E = preload("res://addons/starweave/plugin.gd")\nvar e: AddonEditorEntry\n',
                "samples/sandbox/bad_editor_dock.gd": "extends Node\nvar d: EditorDockInternal\n",
                # 3. samples 不得直接访问第三方插件或下层 internal
                "samples/sandbox/bad_third_party.gd": "extends Node\nvar v: VendorPcam\n",
                "samples/sandbox/bad_core_internal.gd": "extends Node\nvar s: WorldSecret\n",
                # 4. L4_EDITOR 不得访问 runtime 非公开内部实现
                "addons/starweave/editor/bad_runtime_internal.gd": "extends Node\nvar p: RuntimePrivate\n",
                # 5. L4_RUNTIME 不得反向/横向依赖 L4_EDITOR、L4_SAMPLES、第三方插件或下层 internal
                "addons/starweave/runtime/bad_dep_editor.gd": "extends Node\nvar d: EditorDockInternal\n",
                "addons/starweave/runtime/bad_dep_sample.gd": 'extends Node\nconst S = preload("res://samples/sandbox/main.gd")\n',
                "addons/starweave/runtime/bad_dep_vendor.gd": "extends Node\nvar v: VendorPcam\n",
                "addons/starweave/runtime/bad_dep_internal.gd": "extends Node\nvar s: WorldSecret\n",
                # 6. L0–L3 底层均不得反向依赖 L4 运行时公开入口（无论全局类名或路径）
                "addons/starweave/engine/core/world_state/bad_rev_l1.gd": "extends RefCounted\nvar cfg: RuntimeBootConfig\n",
                "addons/starweave/engine/services/camera/bad_rev_l2.gd": "extends Node\nvar rt: GameRuntime\n",
                "addons/starweave/engine/modules/exploration/bad_rev_l3.gd": 'extends Node\nconst S = preload("res://addons/starweave/runtime/game_runtime.tscn")\n',
            }
            for rel_path, code in negative_cases.items():
                _write_text(root, rel_path, FIRST_PARTY_HEADER + code)

            ctx = build_scan_context(root)
            findings = run_arch_contract_checks(root, ctx.rel_files, ctx=ctx)
            arch1_paths = {f.path for f in findings if f.rule_id == "ARCH-001"}

            # 全部正例零告警
            for clean_path in (
                "samples/sandbox/main.gd",
                "addons/starweave/plugin.gd",
                "addons/starweave/runtime/game_runtime.gd",
                "addons/starweave/runtime/runtime_boot_config.gd",
            ):
                self.assertEqual(
                    [f for f in findings if f.path == clean_path],
                    [],
                    f"合法入口不应触发任何架构告警：{clean_path} -> {[f for f in findings if f.path == clean_path]}",
                )

            # 全部反例均被 ARCH-001 精确拦截
            self.assertEqual(arch1_paths, set(negative_cases.keys()), findings)

    def test_l4_addon_legal_paths_allow_samples_readonly_while_blocking_editor_and_dir_probe(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for legal_name in (
                "LICENSE",
                "LICENSE-ADDITIONAL_TERMS-zh-CN.md",
                "LICENSE-ADDITIONAL_TERMS-en.md",
                "ASSETS_LICENSES.md",
                "THIRD_PARTY_NOTICES.md",
            ):
                _write_text(root, legal_name, "legal placeholder\n")
            _write_text(
                root,
                "addons/starweave/plugin.gd",
                FIRST_PARTY_HEADER + "extends EditorPlugin\n",
            )
            _write_text(
                root,
                "addons/starweave/editor/dock.gd",
                FIRST_PARTY_HEADER + "extends Control\n",
            )
            _write_text(
                root,
                "samples/sandbox/read_legal.gd",
                FIRST_PARTY_HEADER
                + "extends RefCounted\n"
                + 'const P1 := "res://addons/starweave/LICENSE"\n'
                + 'const P2 := "res://addons/starweave/LICENSE-ADDITIONAL_TERMS-zh-CN.md"\n'
                + 'const P3 := "res://addons/starweave/LICENSE-ADDITIONAL_TERMS-en.md"\n'
                + 'const P4 := "res://addons/starweave/ASSETS_LICENSES.md"\n'
                + 'const P5 := "res://addons/starweave/THIRD_PARTY_NOTICES.md"\n',
            )
            negative_cases = {
                "samples/sandbox/bad_dir_probe.gd": 'extends RefCounted\nconst D := "res://addons/starweave/"\n',
                "samples/sandbox/bad_plugin_ref.gd": 'extends RefCounted\nconst P := "res://addons/starweave/plugin.gd"\n',
                "samples/sandbox/bad_editor_ref.gd": 'extends RefCounted\nconst E := "res://addons/starweave/editor/dock.gd"\n',
                "addons/starweave/engine/core/world_state/bad_l1_legal_ref.gd": 'extends RefCounted\nconst L := "res://addons/starweave/LICENSE"\n',
            }
            for rel_path, code in negative_cases.items():
                _write_text(root, rel_path, FIRST_PARTY_HEADER + code)

            ctx = build_scan_context(root)
            findings = run_arch_contract_checks(root, ctx.rel_files, ctx=ctx)
            arch1_paths = {f.path for f in findings if f.rule_id == "ARCH-001"}
            self.assertEqual([f for f in findings if f.path == "samples/sandbox/read_legal.gd"], [], findings)
            self.assertEqual(arch1_paths, set(negative_cases.keys()), findings)

            # 反例：若根目录缺少对应真值法务文件，ARCH-004 仍须阻断悬空引用
            (root / "LICENSE").unlink()
            ctx2 = build_scan_context(root)
            findings2 = run_arch_contract_checks(root, ctx2.rel_files, ctx=ctx2)
            arch4_for_reader = [f for f in findings2 if f.rule_id == "ARCH-004" and f.path == "samples/sandbox/read_legal.gd"]
            self.assertEqual(len(arch4_for_reader), 1, findings2)

    def test_l4_authoring_public_boundary_allows_samples_and_editor_while_blocking_internals_and_reverse_deps(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_text(
                root,
                "addons/starweave/engine/core/world_state/public/world_state.gd",
                FIRST_PARTY_HEADER + "class_name WorldState\nextends RefCounted\n",
            )
            _write_text(
                root,
                "addons/starweave/engine/core/world_state/internal/secret.gd",
                FIRST_PARTY_HEADER + "class_name CoreSecret\nextends RefCounted\n",
            )
            _write_text(
                root,
                "addons/starweave/authoring/public/item_resource.gd",
                FIRST_PARTY_HEADER + "class_name ItemResource\nextends Resource\nvar world_ref: WorldState\n",
            )
            _write_text(
                root,
                "addons/starweave/authoring/internal/authoring_private.gd",
                FIRST_PARTY_HEADER + "class_name AuthoringPrivate\nextends RefCounted\n",
            )
            _write_text(
                root,
                "addons/starweave/authoring/root_private.gd",
                FIRST_PARTY_HEADER + "class_name AuthoringRootPrivate\nextends RefCounted\n",
            )
            _write_text(
                root,
                "addons/starweave/editor/dock_internal.gd",
                FIRST_PARTY_HEADER + "class_name EditorDockInternal\nextends Control\nvar item_ref: ItemResource\n",
            )
            _write_text(
                root,
                "addons/phantom_camera/scripts/pcam.gd",
                "class_name VendorPcam\nextends Node2D\n",
            )
            _write_text(
                root,
                "samples/sandbox/use_authoring.gd",
                FIRST_PARTY_HEADER
                + 'extends Node\n'
                + 'const ItemScript = preload("res://addons/starweave/authoring/public/item_resource.gd")\n'
                + 'var item: ItemResource\n',
            )

            negative_cases = {
                "samples/sandbox/bad_auth_internal_cls.gd": "extends Node\nvar p: AuthoringPrivate\n",
                "samples/sandbox/bad_auth_internal_path.gd": 'extends Node\nconst P = preload("res://addons/starweave/authoring/internal/authoring_private.gd")\n',
                "samples/sandbox/bad_auth_root_private.gd": "extends Node\nvar r: AuthoringRootPrivate\n",
                "samples/sandbox/bad_auth_dir_probe.gd": 'extends Node\nconst D := "res://addons/starweave/authoring/public/"\n',
                "addons/starweave/editor/bad_auth_internal.gd": "extends Node\nvar p: AuthoringPrivate\n",
                "addons/starweave/runtime/bad_dep_authoring_cls.gd": "extends Node\nvar i: ItemResource\n",
                "addons/starweave/runtime/bad_dep_authoring_path.gd": 'extends Node\nconst I = preload("res://addons/starweave/authoring/public/item_resource.gd")\n',
                "addons/starweave/authoring/public/bad_dep_editor.gd": "extends Resource\nvar d: EditorDockInternal\n",
                "addons/starweave/authoring/public/bad_dep_samples.gd": 'extends Resource\nconst S = preload("res://samples/sandbox/use_authoring.gd")\n',
                "addons/starweave/authoring/public/bad_dep_vendor.gd": "extends Resource\nvar v: VendorPcam\n",
                "addons/starweave/authoring/public/bad_dep_core_internal.gd": "extends Resource\nvar s: CoreSecret\n",
                "addons/starweave/engine/core/world_state/bad_rev_l1.gd": "extends RefCounted\nvar i: ItemResource\n",
                "addons/starweave/engine/modules/exploration/bad_rev_l3.gd": 'extends Node\nconst I = preload("res://addons/starweave/authoring/public/item_resource.gd")\n',
            }
            for rel_path, code in negative_cases.items():
                _write_text(root, rel_path, FIRST_PARTY_HEADER + code)

            ctx = build_scan_context(root)
            findings = run_arch_contract_checks(root, ctx.rel_files, ctx=ctx)
            arch1_paths = {f.path for f in findings if f.rule_id == "ARCH-001"}
            for clean_path in (
                "samples/sandbox/use_authoring.gd",
                "addons/starweave/editor/dock_internal.gd",
                "addons/starweave/authoring/public/item_resource.gd",
            ):
                self.assertEqual([f for f in findings if f.path == clean_path], [], findings)
            self.assertEqual(arch1_paths, set(negative_cases.keys()), findings)

    def test_l4_ui_public_boundary_allows_samples_and_blocks_private_and_reverse_deps(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_text(
                root,
                "addons/starweave/engine/services/dialogue/public/dialogue_service.gd",
                FIRST_PARTY_HEADER + "class_name DialogueService\nextends Node\n",
            )
            _write_text(
                root,
                "addons/starweave/engine/core/world_state/internal/secret.gd",
                FIRST_PARTY_HEADER + "class_name CoreSecret\nextends RefCounted\n",
            )
            _write_text(
                root,
                "addons/starweave/ui/public/default_dialogue_box.gd",
                FIRST_PARTY_HEADER + "class_name DefaultDialogueBox\nextends CanvasLayer\nvar svc: DialogueService\n",
            )
            _write_text(
                root,
                "addons/starweave/ui/public/default_dialogue_box.tscn",
                '[gd_scene format=3]\n[ext_resource type="Script" path="res://addons/starweave/ui/public/default_dialogue_box.gd" id="1"]\n',
            )
            _write_text(
                root,
                "addons/starweave/ui/internal/ui_private.gd",
                FIRST_PARTY_HEADER + "class_name UiPrivateHelper\nextends RefCounted\n",
            )
            _write_text(
                root,
                "addons/starweave/ui/root_private.gd",
                FIRST_PARTY_HEADER + "class_name UiRootPrivate\nextends RefCounted\n",
            )
            _write_text(
                root,
                "addons/starweave/editor/dock_internal.gd",
                FIRST_PARTY_HEADER + "class_name EditorDockInternal\nextends Control\nvar box: DefaultDialogueBox\n",
            )
            _write_text(
                root,
                "addons/phantom_camera/scripts/pcam.gd",
                "class_name VendorPcam\nextends Node2D\n",
            )
            _write_text(
                root,
                "samples/sandbox/use_ui.gd",
                FIRST_PARTY_HEADER
                + "extends Node\n"
                + 'const BoxScene = preload("res://addons/starweave/ui/public/default_dialogue_box.tscn")\n'
                + "var box: DefaultDialogueBox\n",
            )

            negative_cases = {
                "samples/sandbox/bad_ui_internal_cls.gd": "extends Node\nvar p: UiPrivateHelper\n",
                "samples/sandbox/bad_ui_internal_path.gd": 'extends Node\nconst P = preload("res://addons/starweave/ui/internal/ui_private.gd")\n',
                "samples/sandbox/bad_ui_root_private.gd": "extends Node\nvar r: UiRootPrivate\n",
                "samples/sandbox/bad_ui_dir_probe.gd": 'extends Node\nconst D := "res://addons/starweave/ui/public/"\n',
                "addons/starweave/editor/bad_ui_internal.gd": "extends Node\nvar p: UiPrivateHelper\n",
                "addons/starweave/runtime/bad_dep_ui_cls.gd": "extends Node\nvar b: DefaultDialogueBox\n",
                "addons/starweave/runtime/bad_dep_ui_path.gd": 'extends Node\nconst B = preload("res://addons/starweave/ui/public/default_dialogue_box.tscn")\n',
                "addons/starweave/authoring/public/bad_dep_ui_cls.gd": "extends Resource\nvar b: DefaultDialogueBox\n",
                "addons/starweave/ui/public/bad_dep_editor.gd": "extends CanvasLayer\nvar d: EditorDockInternal\n",
                "addons/starweave/ui/public/bad_dep_samples.gd": 'extends CanvasLayer\nconst S = preload("res://samples/sandbox/use_ui.gd")\n',
                "addons/starweave/ui/public/bad_dep_vendor.gd": "extends CanvasLayer\nvar v: VendorPcam\n",
                "addons/starweave/ui/public/bad_dep_core_internal.gd": "extends CanvasLayer\nvar s: CoreSecret\n",
                "addons/starweave/engine/services/dialogue/bad_rev_l2.gd": "extends Node\nvar b: DefaultDialogueBox\n",
                "addons/starweave/engine/modules/combat/bad_rev_l3.gd": 'extends Node\nconst B = preload("res://addons/starweave/ui/public/default_dialogue_box.gd")\n',
            }
            for rel_path, code in negative_cases.items():
                _write_text(root, rel_path, FIRST_PARTY_HEADER + code)

            ctx = build_scan_context(root)
            findings = run_arch_contract_checks(root, ctx.rel_files, ctx=ctx)
            arch1_paths = {f.path for f in findings if f.rule_id == "ARCH-001"}
            for clean_path in (
                "samples/sandbox/use_ui.gd",
                "addons/starweave/editor/dock_internal.gd",
                "addons/starweave/ui/public/default_dialogue_box.gd",
            ):
                self.assertEqual([f for f in findings if f.path == clean_path], [], findings)
            self.assertEqual(arch1_paths, set(negative_cases.keys()), findings)

    def test_l4_packs_public_boundary_allows_samples_editor_and_blocks_private_and_reverse_deps(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_text(
                root,
                "addons/starweave/engine/core/content/public/content_registry.gd",
                FIRST_PARTY_HEADER + "class_name ContentRegistry\nextends RefCounted\n",
            )
            _write_text(
                root,
                "addons/starweave/engine/core/content/internal/pack_source.gd",
                FIRST_PARTY_HEADER + "class_name PackSourceSecret\nextends RefCounted\n",
            )
            _write_text(
                root,
                "addons/starweave/authoring/public/room_settings.gd",
                FIRST_PARTY_HEADER + "class_name RoomSettings\nextends Node2D\n",
            )
            _write_text(
                root,
                "addons/starweave/authoring/internal/trigger_priv.gd",
                FIRST_PARTY_HEADER + "class_name AuthPriv\nextends RefCounted\n",
            )
            _write_text(
                root,
                "addons/starweave/ui/public/default_dialogue_box.gd",
                FIRST_PARTY_HEADER + "class_name DefaultDialogueBox\nextends CanvasLayer\n",
            )
            _write_text(
                root,
                "addons/starweave/packs/public/data_room_builder.gd",
                FIRST_PARTY_HEADER
                + "class_name DataRoomBuilder\nextends RefCounted\n"
                + "var reg: ContentRegistry\nvar rs: RoomSettings\n",
            )
            _write_text(
                root,
                "addons/starweave/packs/internal/room_schema.gd",
                FIRST_PARTY_HEADER + "class_name PackSchemaInternal\nextends RefCounted\n",
            )
            _write_text(
                root,
                "addons/starweave/packs/root_private.gd",
                FIRST_PARTY_HEADER + "class_name PackRootPrivate\nextends RefCounted\n",
            )
            _write_text(
                root,
                "addons/starweave/editor/pack_dock.gd",
                FIRST_PARTY_HEADER + "class_name EditorPackDock\nextends Control\nvar b: DataRoomBuilder\n",
            )
            _write_text(
                root,
                "addons/phantom_camera/scripts/pcam.gd",
                "class_name VendorPcam\nextends Node2D\n",
            )
            _write_text(
                root,
                "samples/sandbox/use_packs.gd",
                FIRST_PARTY_HEADER
                + "extends Node\n"
                + 'const Builder = preload("res://addons/starweave/packs/public/data_room_builder.gd")\n'
                + "var b: DataRoomBuilder\n",
            )

            negative_cases = {
                "samples/sandbox/bad_pack_internal_cls.gd": "extends Node\nvar s: PackSchemaInternal\n",
                "samples/sandbox/bad_pack_internal_path.gd": 'extends Node\nconst S = preload("res://addons/starweave/packs/internal/room_schema.gd")\n',
                "samples/sandbox/bad_pack_root_private.gd": "extends Node\nvar r: PackRootPrivate\n",
                "samples/sandbox/bad_pack_dir_probe.gd": 'extends Node\nconst D := "res://addons/starweave/packs/public/"\n',
                "addons/starweave/editor/bad_pack_internal.gd": "extends Control\nvar s: PackSchemaInternal\n",
                "addons/starweave/runtime/bad_dep_packs.gd": "extends Node\nvar b: DataRoomBuilder\n",
                "addons/starweave/authoring/public/bad_dep_packs.gd": "extends Resource\nvar b: DataRoomBuilder\n",
                "addons/starweave/ui/public/bad_dep_packs.gd": "extends CanvasLayer\nvar b: DataRoomBuilder\n",
                "addons/starweave/packs/public/bad_dep_ui.gd": "extends RefCounted\nvar u: DefaultDialogueBox\n",
                "addons/starweave/packs/public/bad_dep_editor.gd": "extends RefCounted\nvar e: EditorPackDock\n",
                "addons/starweave/packs/public/bad_dep_samples.gd": 'extends RefCounted\nconst S = preload("res://samples/sandbox/use_packs.gd")\n',
                "addons/starweave/packs/public/bad_dep_vendor.gd": "extends RefCounted\nvar v: VendorPcam\n",
                "addons/starweave/packs/public/bad_dep_core_internal.gd": "extends RefCounted\nvar p: PackSourceSecret\n",
                "addons/starweave/packs/public/bad_dep_auth_internal.gd": "extends RefCounted\nvar a: AuthPriv\n",
                "addons/starweave/engine/core/content/bad_rev_l1.gd": "extends RefCounted\nvar b: DataRoomBuilder\n",
                "addons/starweave/engine/modules/exploration/bad_rev_l3.gd": 'extends Node\nconst B = preload("res://addons/starweave/packs/public/data_room_builder.gd")\n',
            }
            for rel_path, code in negative_cases.items():
                _write_text(root, rel_path, FIRST_PARTY_HEADER + code)

            ctx = build_scan_context(root)
            findings = run_arch_contract_checks(root, ctx.rel_files, ctx=ctx)
            arch1_paths = {f.path for f in findings if f.rule_id == "ARCH-001"}
            for clean_path in (
                "samples/sandbox/use_packs.gd",
                "addons/starweave/editor/pack_dock.gd",
                "addons/starweave/packs/public/data_room_builder.gd",
            ):
                self.assertEqual([f for f in findings if f.path == clean_path], [], findings)
            self.assertEqual(arch1_paths, set(negative_cases.keys()), findings)

    def test_supported_third_party_global_class_names_not_shadowed_by_first_party_addon(self) -> None:
        # 防止第一方插件脚本再次遮蔽 ADR-0006 明确支持的第三方插件全局类名
        reserved_supported_plugin_classes = {
            "DialogueResource",
            "DialogueManager",
            "PhantomCameraHost",
            "PhantomCamera2D",
            "PhantomCamera3D",
            "PhantomCameraManager",
        }
        addon_root = Path(__file__).resolve().parents[2] / "addons" / "starweave"
        class_decl_re = re.compile(r"^\s*class_name\s+([A-Za-z_][A-Za-z0-9_]*)\b", re.MULTILINE)
        collisions: list[str] = []
        for gd_file in sorted(addon_root.rglob("*.gd")):
            text = gd_file.read_text(encoding="utf-8")
            for match in class_decl_re.finditer(text):
                if match.group(1) in reserved_supported_plugin_classes:
                    collisions.append(f"{gd_file.relative_to(addon_root.parent.parent)}: {match.group(1)}")
        self.assertEqual(collisions, [], f"第一方脚本不得遮蔽已支持第三方插件的全局类名：{collisions}")


class TestAntipatternRules(unittest.TestCase):
    def test_all_eight_antipatterns_plus_paren_wrap_stringname_and_scinot(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_text(
                root,
                "addons/starweave/engine/modules/battle_ut/bad_battle.gd",
                FIRST_PARTY_HEADER
                + """extends Node2D

var hp: int = 20:
	set(v):
		var _wrap := (
0
		)
		await get_tree().process_frame
		hp = v

var arena_col: CollisionShape2D

@warning_ignore("unused_parameter") func _process(delta: float) -> void:
	var _wrap2 := (
0
	)
	var _cont := \
0
	var fps := Engine.get_frames_per_second()
	var _t = get_tree().create_timer(1e-2)
	var nodes = get_tree().get_nodes_in_group("enemies")
	move_and_slide()
	if &"HurtBox" == area.name:
		pass
	var light := PointLight2D.new()
	arena_col.scale = Vector2(2.0, 1.0)
	$CollisionShape2D.scale.x = 0.5
""",
            )
            _write_text(
                root,
                "addons/starweave/engine/modules/world_2d/clean_mover.gd",
                FIRST_PARTY_HEADER
                + """extends CharacterBody2D
# 注释里提到 get_nodes_in_group() / move_and_slide() / PointLight2D 不应误报
const DOC := "禁止 create_timer(0.01) 和 Engine.get_frames_per_second()"

func _physics_process(_delta: float) -> void:
	move_and_slide()
""",
            )
            ctx = build_scan_context(root)
            findings = run_antipattern_checks(root, ctx.rel_files, ctx=ctx)
            rule_ids = {f.rule_id for f in findings}
            for idx in range(1, 9):
                self.assertIn(f"ANTI-00{idx}", rule_ids, f"缺少反模式规则 ANTI-00{idx}")
            self.assertFalse(any(f.path.endswith("clean_mover.gd") for f in findings))

    def test_antipatterns_round3_logical_statement_bypasses_blocked(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_text(
                root,
                "addons/starweave/engine/modules/battle_ut/r3_evasive.gd",
                FIRST_PARTY_HEADER
                + """extends CharacterBody2D

var one_line_hp: int = 20: set(v): await get_tree().process_frame

var wrap_hp: int = 10:
	set(
		v
	):
		await get_tree().process_frame

@warning_ignore(
	"unused_parameter"
) func \\
	_process(delta: float) -> void:
	move_and_slide()
""",
            )
            ctx = build_scan_context(root)
            findings = run_antipattern_checks(root, ctx.rel_files, ctx=ctx)
            anti1 = [f for f in findings if f.rule_id == "ANTI-001"]
            anti5 = [f for f in findings if f.rule_id == "ANTI-005"]
            self.assertEqual(len(anti1), 2, findings)
            self.assertEqual(len(anti5), 1, findings)

            # G4-06: 同逻辑行顶层分号前置声明不得绕过 ANTI-001 / ANTI-005 / ANTI-008
            _write_text(
                root,
                "addons/starweave/engine/modules/battle_ut/r4_semicolon.gd",
                FIRST_PARTY_HEADER
                + """extends CharacterBody2D
var hp: int = 20: set = _set_hp
var _d := 0; func _set_hp(v: int) -> void:
	await get_tree().process_frame
const _C := 0; var hp2: int = 10: set(v): await get_tree().process_frame
var _e := 0; func _process(_delta: float) -> void:
	move_and_slide()
	$CollisionShape2D.scale = Vector2(2.0, 2.0)
""",
            )
            ctx2 = build_scan_context(root)
            f2 = [f for f in run_antipattern_checks(root, ctx2.rel_files, ctx=ctx2) if f.path.endswith("r4_semicolon.gd")]
            self.assertEqual(len([f for f in f2 if f.rule_id == "ANTI-001"]), 2, f2)
            self.assertEqual(len([f for f in f2 if f.rule_id == "ANTI-005"]), 1, f2)
            self.assertEqual(len([f for f in f2 if f.rule_id == "ANTI-008"]), 1, f2)

            # G5-05 & G5-06: 跨行字符串尾行缩进、Unicode \u2028 分隔符与 CRLF 跨行字符串均不得击穿 ANTI-001/005/006/008
            _write_text(
                root,
                "addons/starweave/engine/modules/battle_ut/r5_mlstr_u2028.gd",
                FIRST_PARTY_HEADER
                + 'extends CharacterBody2D\n'
                + 'var hp: int = 20: set = _set_hp\n'
                + 'const _PAD := "\u2028\u2028\u2028\u2028"\n'
                + 'const _M := """\nabcd"""; func _set_hp(v: int) -> void:\n'
                + '\tawait get_tree().process_frame\n'
                + 'const _N := """\nabcd"""; func _process(_delta: float) -> void:\n'
                + '\tmove_and_slide()\n'
                + '\t$CollisionShape2D.scale = Vector2(2.0, 2.0)\n'
                + 'var hp2: int = 10:\n'
                + '\tset(v):\n'
                + '\t\tvar _s := "a\nb" + "c"\n'
                + '\t\tawait get_tree().process_frame\n'
                + 'func _on_area_entered(area: Area2D) -> void:\n'
                + '\tif area.name == "HurtBox":\n'
                + '\t\tpass\n',
            )
            crlf_path = root / "addons" / "starweave" / "engine" / "modules" / "battle_ut" / "r5_crlf.gd"
            crlf_path.write_bytes(
                (
                    FIRST_PARTY_HEADER
                    + 'extends Area2D\r\n'
                    + 'func check(area: Area2D) -> void:\r\n'
                    + '\tif (\r\n'
                    + '\t\t"""a\r\nb""" != "" and\r\n'
                    + '\t\tarea.name == "HurtBox"\r\n'
                    + '\t):\r\n'
                    + '\t\tpass\r\n'
                ).encode("utf-8")
            )
            ctx3 = build_scan_context(root)
            f3 = run_antipattern_checks(root, ctx3.rel_files, ctx=ctx3)
            u_f = [f for f in f3 if f.path.endswith("r5_mlstr_u2028.gd")]
            crlf_f = [f for f in f3 if f.path.endswith("r5_crlf.gd")]
            self.assertEqual(len([f for f in u_f if f.rule_id == "ANTI-001"]), 2, u_f)
            self.assertEqual(len([f for f in u_f if f.rule_id == "ANTI-005"]), 1, u_f)
            self.assertEqual(len([f for f in u_f if f.rule_id == "ANTI-006"]), 1, u_f)
            self.assertEqual(len([f for f in u_f if f.rule_id == "ANTI-008"]), 1, u_f)
            self.assertEqual(len([f for f in crlf_f if f.rule_id == "ANTI-006"]), 1, crlf_f)

            # G6-08: create_timer 括号/下划线数字拦截与乘法表达式不误报；raw/三引号/containsn/to_upper hurtbox 拦截
            _write_text(
                root,
                "addons/starweave/engine/modules/battle_ut/r6_anti.gd",
                FIRST_PARTY_HEADER
                + '''extends Area2D
func check(area: Area2D) -> void:
	var _t1 = get_tree().create_timer((0.01))
	var _t2 = get_tree().create_timer(1_0e-4)
	var _ok = get_tree().create_timer(0.01 * 100.0)
	var _ok2 = get_tree().create_timer((0.01) * (100.0))
	if area.name == r"HurtBox":
		pass
	if area.name == """HurtBox""":
		pass
	if area.name.containsn("hurtbox"):
		pass
	if area.name.to_upper() == "HURTBOX":
		pass
''',
            )
            ctx4 = build_scan_context(root)
            f4 = [f for f in run_antipattern_checks(root, ctx4.rel_files, ctx=ctx4) if f.path.endswith("r6_anti.gd")]
            self.assertEqual(len([f for f in f4 if f.rule_id == "ANTI-002"]), 2, f4)
            self.assertEqual(len([f for f in f4 if f.rule_id == "ANTI-006"]), 4, f4)

            # G7-02, G7-03, G7-04, G7-08: UTF-8 BOM 首行、\uXXXX hurtbox、具名 Lambda 不覆写外层作用域、引号节点路径与 set_scale()
            _write_text(
                root,
                "addons/starweave/engine/modules/battle_ut/r7_bom_anti.gd",
                "\ufeffvar hp: int = 20: set(v): await get_tree().process_frame\n" + FIRST_PARTY_HEADER,
            )
            _write_text(
                root,
                "addons/starweave/engine/modules/battle_ut/r7_lambda_and_scale.gd",
                FIRST_PARTY_HEADER
                + """extends CharacterBody2D
var hp: int = 20:
	set(v):
		func _reset(): pass
		await get_tree().process_frame
		hp = v
var hp2: int = 20: set = _set_hp2
func _set_hp2(v: int) -> void:
	func _reset(): pass
	await get_tree().process_frame
	hp2 = v
func _process(_delta: float) -> void:
	func _reset(): pass
	move_and_slide()
	if area.name == "Hurt\\u0042ox":
		pass
	$"CollisionShape2D".scale = Vector2(2.0, 2.0)
	%"CollisionShape2D".scale.x = 0.5
	$"Collision\\u0053hape2D".set_scale(Vector2(2.0, 2.0))
""",
            )
            ctx5 = build_scan_context(root)
            f5 = run_antipattern_checks(root, ctx5.rel_files, ctx=ctx5)
            f5_bom = [f for f in f5 if f.path.endswith("r7_bom_anti.gd")]
            f5_lam = [f for f in f5 if f.path.endswith("r7_lambda_and_scale.gd")]
            self.assertEqual(len([f for f in f5_bom if f.rule_id == "ANTI-001"]), 1, f5_bom)
            self.assertEqual(len([f for f in f5_lam if f.rule_id == "ANTI-001"]), 2, f5_lam)
            self.assertEqual(len([f for f in f5_lam if f.rule_id == "ANTI-005"]), 1, f5_lam)
            self.assertEqual(len([f for f in f5_lam if f.rule_id == "ANTI-006"]), 1, f5_lam)
            self.assertEqual(len([f for f in f5_lam if f.rule_id == "ANTI-008"]), 3, f5_lam)

            # G8-03 & G8-05: 字符串 `\<newline>` 折行 + get_name() / get_node() / global_scale / set_global_scale / apply_scale
            _write_text(
                root,
                "addons/starweave/engine/modules/battle_ut/r8_anti.gd",
                FIRST_PARTY_HEADER
                + 'extends CharacterBody2D\n'
                + 'var arena_col: CollisionShape2D\n'
                + 'func _process(_delta: float) -> void:\n'
                + '\tif area.name == "Hurt\\\nBox":\n'
                + '\t\tpass\n'
                + '\tif area.get_name() == "HurtBox":\n'
                + '\t\tpass\n'
                + '\t$"Collision\\\nShape2D".scale = Vector2(2.0, 2.0)\n'
                + '\tget_node("CollisionShape2D").scale = Vector2(2.0, 2.0)\n'
                + '\tarena_col.global_scale = Vector2(2.0, 2.0)\n'
                + '\tarena_col.set_global_scale(Vector2(2.0, 2.0))\n'
                + '\tarena_col.apply_scale(Vector2(1.01, 1.0))\n',
            )
            ctx6 = build_scan_context(root)
            f6 = [f for f in run_antipattern_checks(root, ctx6.rel_files, ctx=ctx6) if f.path.endswith("r8_anti.gd")]
            self.assertEqual(len([f for f in f6 if f.rule_id == "ANTI-006"]), 2, f6)
            self.assertEqual(len([f for f in f6 if f.rule_id == "ANTI-008"]), 5, f6)

            # G9-05: 以字符串字面量结尾的说明/日志语句不得误触发 ANTI-006 或 ANTI-008
            _write_text(
                root,
                "addons/starweave/engine/modules/battle_ut/r9_clean_docs.gd",
                FIRST_PARTY_HEADER
                + "extends Node2D\n"
                + "const DOC := '请勿使用 area.name == \"HurtBox\" 判断受击盒'\n"
                + "func _process(_delta: float) -> void:\n"
                + '\tvar _hint := "请勿每帧执行 $CollisionShape2D.scale = Vector2.ONE"\n'
                + '\tvar _hint2 := "禁止 get_node(\'CollisionShape2D\').scale = Vector2.ONE"\n',
            )
            ctx7 = build_scan_context(root)
            f7_clean = [f for f in run_antipattern_checks(root, ctx7.rel_files, ctx=ctx7) if f.path.endswith("r9_clean_docs.gd")]
            self.assertEqual(f7_clean, [], f7_clean)

            # G10-03: String(area.name)/str()/括号包装/空白 to_lower( )/findn 必须被 ANTI-006 拦截，跨 and 条件零误报，长重复行严格 O(L)
            _write_text(
                root,
                "addons/starweave/engine/modules/battle_ut/r10_anti006.gd",
                FIRST_PARTY_HEADER
                + "extends Area2D\n"
                + "func check(area: Area2D, allowed_tags: Array) -> void:\n"
                + '\tif String(area.name) == "HurtBox": pass\n'
                + '\tif String(area.name).to_lower() == "hurtbox": pass\n'
                + '\tif String(area.name).containsn("hurtbox"): pass\n'
                + '\tif str(area.name) == "HurtBox": pass\n'
                + '\tif (area.name) == "HurtBox": pass\n'
                + '\tif area.name.to_lower( ) == "hurtbox": pass\n'
                + '\tif String(area.name).findn("hurtbox") != -1: pass\n'
                + '\tif "hurtbox" in allowed_tags and area.name != "": pass\n',
            )
            _write_text(
                root,
                "addons/starweave/engine/modules/battle_ut/r10_anti006_redos.gd",
                FIRST_PARTY_HEADER
                + "extends RefCounted\n"
                + 'const _ARR := [' + ', '.join('"hurtbox" == "a"' for _ in range(3000)) + ']\n',
            )
            t0 = time.monotonic()
            ctx8 = build_scan_context(root)
            f8 = run_antipattern_checks(root, ctx8.rel_files, ctx=ctx8)
            self.assertLess(time.monotonic() - t0, 1.0, "ANTI-006 正则发生 O(L^2) 回溯")
            f8_anti = [f for f in f8 if f.path.endswith("r10_anti006.gd") and f.rule_id == "ANTI-006"]
            self.assertEqual(len(f8_anti), 7, f8_anti)
            self.assertFalse(any(f.path.endswith("r10_anti006_redos.gd") for f in f8), f8)


class TestCommitMessageAndHooksIntegration(unittest.TestCase):
    def test_commit_msg_scissors_and_fake_merge_bypasses_blocked(self) -> None:
        coauthor_msg = "feat(kernel): 支持按名称选择策略\n\n原因与影响：允许在启动时登记候选。\n\nCo-authored-by: Antigravity <noreply@google.com>\n"
        self.assertEqual(validate_commit_message(coauthor_msg), [])
        self.assertNotEqual(validate_commit_message("update something\n"), [])
        self.assertNotEqual(validate_commit_message("feat(kernel): english only title\n"), [])
        self.assertNotEqual(validate_commit_message("feat(kernel): " + "长" * 95 + "\n"), [])

        # G-03: 非真实 merge 提交不得借 Merge 前缀绕过 CMT-001
        self.assertNotEqual(validate_commit_message("Merge branch 'fake'\n", allow_merge_subject=False), [])
        self.assertEqual(validate_commit_message("Merge branch 'real'\n", allow_merge_subject=True), [])

        # G-03 & G2-4: 伪造剪刀线（含伪造 diff --git）与 # 注释行夹带密钥均必须拦截；真实 git commit -v 匹配 diff 才截断
        scissors_forged_diff = (
            "feat(guard): 正常标题\n\n"
            "# ------------------------ >8 ------------------------\n"
            "diff --git a/x b/x\n"
            + "gh" + "p_" + "Z9y8X7w6V5u4T3s2R1q0P9o8\n"
        )
        hash_leak = "feat(guard): 正常标题\n\n# " + "gh" + "p_" + "Z9y8X7w6V5u4T3s2R1q0P9o8\n"
        self.assertTrue(
            any(
                f.rule_id == "SEC-001"
                for f in validate_commit_message(scissors_forged_diff, strip_git_comments=True, expected_cached_diff="diff --git a/real b/real\n+clean\n")
            )
        )
        self.assertTrue(any(f.rule_id == "SEC-001" for f in validate_commit_message(scissors_forged_diff, strip_git_comments=False)))
        self.assertTrue(any(f.rule_id == "SEC-001" for f in validate_commit_message(hash_leak, strip_git_comments=True)))

        # 真实 git commit -v 含 >25 行注释清单 + 精确匹配 diff 必须被正确截断放行
        real_diff = "diff --git a/tests/fixtures/f.txt b/tests/fixtures/f.txt\n+tok=" + "gh" + "p_" + "A1b2C3d4E5f6G7h8I9j0K1L2\n"
        real_verbose_msg = (
            "test(fixtures): 更新公开测试夹具\n\n"
            "# ------------------------ >8 ------------------------\n"
            + "".join(f"#\tmodified:   file_{i}.txt\n" for i in range(25))
            + real_diff
        )
        self.assertEqual(
            validate_commit_message(real_verbose_msg, strip_git_comments=True, expected_cached_diff=real_diff),
            [],
        )

        # R3-02: 剪刀线与真实 diff 之间的 `#` 注释行夹带密钥必须被拦截（即使后方 diff 完全匹配）
        header_injected_msg = (
            "test(fixtures): 更新公开测试夹具\n\n"
            "# ------------------------ >8 ------------------------\n"
            "# " + "gh" + "p_" + "Z9y8X7w6V5u4T3s2R1q0P9o8\n"
            + real_diff
        )
        self.assertTrue(
            any(
                f.rule_id == "SEC-001"
                for f in validate_commit_message(
                    header_injected_msg,
                    strip_git_comments=True,
                    expected_cached_diffs=[real_diff],
                )
            )
        )

        # G6-04: 提交标题含 \u2028 超长绕过及注释行 \u2028 伪装合法标题均须拦截
        u2028_long_subj = "feat(kernel): 合法短标题\u2028" + "A" * 120 + "\n"
        self.assertTrue(any(f.rule_id == "CMT-001" for f in validate_commit_message(u2028_long_subj)))
        u2028_comment_spoof = "# note\u2028feat(kernel): 伪装合法\nWIP bad english title\n"
        self.assertTrue(
            any(f.rule_id == "CMT-001" for f in validate_commit_message(u2028_comment_spoof, strip_git_comments=True))
        )

    def test_pre_commit_and_pre_push_real_git_adversarial_cases(self) -> None:
        """真实临时 Git 仓库端到端验证：index/工作区撕裂、工作区白名单污染、Evil Merge 与 Typechange T。"""
        with tempfile.TemporaryDirectory(prefix="hook_test_") as tmp:
            tmp_path = Path(tmp)
            repo = tmp_path / "repo"
            bare = tmp_path / "remote.git"

            # 复制最小合法骨架（不含 .git/.godot/__pycache__）
            shutil.copytree(
                ROOT,
                repo,
                ignore=shutil.ignore_patterns(".git", ".godot", "__pycache__", "*.pyc"),
            )

            def git(args: list[str], cwd: Path = repo, expect_ok: bool = True) -> subprocess.CompletedProcess[str]:
                proc = subprocess.run(
                    ["git", *args],
                    cwd=str(cwd),
                    capture_output=True,
                    text=True,
                    encoding="utf-8",
                    errors="replace",
                )
                if expect_ok and proc.returncode != 0:
                    self.fail(f"git {' '.join(args)} 失败:\n{proc.stdout}\n{proc.stderr}")
                return proc

            git(["init", "--bare", str(bare)], cwd=tmp_path)
            git(["init", "-b", "main"])
            git(["config", "user.name", "Tester"])
            git(["config", "user.email", "tester@example.com"])
            git(["config", "commit.gpgsign", "false"])
            git(["remote", "add", "origin", str(bare)])
            subprocess.run([sys.executable, "tools/setup_repo.py"], cwd=str(repo), check=True, capture_output=True)

            git(["add", "-A"])
            git(["commit", "-m", "chore(guard): 初始化钩子对抗测试基准"])
            git(["push", "-u", "origin", "main"])

            # 1. G-01: 暂存区放违规代码（缺许可头），工作区改回合规后 commit -> pre-commit 必须拦截暂存区快照！
            probe = repo / "addons" / "starweave" / "engine" / "kernel" / "split_probe.gd"
            probe.write_text("extends RefCounted\n", encoding="utf-8")
            git(["add", str(probe.relative_to(repo))])
            probe.write_text(FIRST_PARTY_HEADER + "extends RefCounted\n", encoding="utf-8")
            p_split = git(["commit", "-m", "feat(kernel): 尝试暂存区撕裂绕过"], expect_ok=False)
            self.assertNotEqual(p_split.returncode, 0, "暂存区违规但工作区合规时 pre-commit 必须阻断")
            git(["reset", "--", str(probe.relative_to(repo))])
            probe.unlink()

            # 2. G-01: 工作区偷偷修改白名单（不暂存），尝试提交含密钥的夹具 -> 必须阻断！
            leak_fix = repo / "tests" / "fixtures" / "sneaky_leak.txt"
            leak_fix.write_text("tok = " + "gh" + "p_" + "A1b2C3d4E5f6G7h8I9j0K1L2\n", encoding="utf-8")
            leak_sha = hashlib.sha256(leak_fix.read_bytes()).hexdigest()
            allow_path = repo / ".repo-security-allowlist.json"
            orig_allow = allow_path.read_text(encoding="utf-8")
            allow_path.write_text(
                json.dumps(
                    {
                        "schemaVersion": 1,
                        "entries": [{"path": "tests/fixtures/sneaky_leak.txt", "sha256": leak_sha, "reason": "未暂存伪造"}],
                    }
                ),
                encoding="utf-8",
            )
            git(["add", "tests/fixtures/sneaky_leak.txt"])
            p_unstage_allow = git(["commit", "-m", "test(fixtures): 尝试工作区白名单污染"], expect_ok=False)
            self.assertNotEqual(p_unstage_allow.returncode, 0, "未暂存的工作区白名单不得放行暂存区密钥")
            git(["reset", "--", "tests/fixtures/sneaky_leak.txt"])
            leak_fix.unlink()
            allow_path.write_text(orig_allow, encoding="utf-8")

            # 3. G-02: Evil Merge（--no-verify 合并提交中夹带密钥）-> pre-push 必须阻断！
            git(["checkout", "-b", "side"])
            _write_text(repo, "docs/side_ok.md", "# 正常分支变更\n")
            git(["add", "docs/side_ok.md"])
            git(["commit", "-m", "docs(guard): 正常分支提交"])
            git(["checkout", "main"])
            _write_text(repo, "docs/main_ok.md", "# 主干正常变更\n")
            git(["add", "docs/main_ok.md"])
            git(["commit", "-m", "docs(guard): 主干正常提交"])
            git(["merge", "--no-commit", "--no-ff", "side"])
            _write_text(repo, "docs/evil_merge.txt", "key=" + "AKIA" + "IOSFODNN7EXAMPLE\n")
            git(["add", "docs/evil_merge.txt"])
            git(["commit", "--no-verify", "-m", "Merge branch 'side'"])
            p_evil = git(["push", "origin", "main"], expect_ok=False)
            self.assertNotEqual(p_evil.returncode, 0, "Evil Merge 夹带密钥必须被 pre-push 阻断")
            self.assertIn("SEC-001", p_evil.stderr + p_evil.stdout)

            # 4. G2-3: 合法测试夹具连续演进（C1 登记 H1 -> C2 更新为 H2 并更新白名单）必须顺利通过 pre-push 历史审计
            git(["reset", "--hard", "origin/main"])
            fix_p = repo / "tests" / "fixtures" / "evolve.txt"
            fix_p.write_text("tok1 = " + "gh" + "p_" + "A1b2C3d4E5f6G7h8I9j0K1L2\n", encoding="utf-8")
            sha1 = hashlib.sha256(fix_p.read_bytes()).hexdigest()
            allow_path.write_text(
                json.dumps(
                    {"schemaVersion": 1, "entries": [{"path": "tests/fixtures/evolve.txt", "sha256": sha1, "reason": "夹具 v1"}]},
                    ensure_ascii=False,
                ),
                encoding="utf-8",
            )
            git(["add", "tests/fixtures/evolve.txt", ".repo-security-allowlist.json"])
            git(["commit", "-m", "test(fixtures): 新增演进测试夹具第一版"])

            fix_p.write_text("tok2 = " + "gh" + "p_" + "Z9y8X7w6V5u4T3s2R1q0P9o8\n", encoding="utf-8")
            sha2 = hashlib.sha256(fix_p.read_bytes()).hexdigest()
            allow_path.write_text(
                json.dumps(
                    {"schemaVersion": 1, "entries": [{"path": "tests/fixtures/evolve.txt", "sha256": sha2, "reason": "夹具 v2"}]},
                    ensure_ascii=False,
                ),
                encoding="utf-8",
            )
            git(["add", "tests/fixtures/evolve.txt", ".repo-security-allowlist.json"])
            git(["commit", "-m", "test(fixtures): 更新演进测试夹具第二版"])
            git(["push", "origin", "main"], expect_ok=True)

            # 5. G2-5: 暂存 .venv/ 下违规文件不得因快照跳过目录而逃逸 pre-commit
            venv_evil = repo / "addons" / "starweave" / "engine" / "kernel" / ".venv" / "evil.gd"
            venv_evil.parent.mkdir(parents=True, exist_ok=True)
            venv_evil.write_text("extends RefCounted\n", encoding="utf-8")
            git(["add", "-f", str(venv_evil.relative_to(repo))])
            p_venv = git(["commit", "-m", "chore(guard): 尝试在 .venv 中偷渡脚本"], expect_ok=False)
            self.assertNotEqual(p_venv.returncode, 0, ".venv 下违规文件必须被 pre-commit 阻断")

    def test_step5e_docs_pages_scoped_gov005_and_frontend_cache_sec004(self) -> None:
        # SEC-004: 前端依赖与 VitePress 构建缓存目录必须硬阻断
        for forbidden_rel in (
            "docs-site/node_modules/vitepress/index.js",
            "docs-site/.vitepress/dist/index.html",
            "docs-site/.vitepress/cache/deps/chunk.js",
        ):
            finding = check_forbidden_path(forbidden_rel)
            self.assertIsNotNone(finding, forbidden_rel)
            self.assertEqual(finding.rule_id, "SEC-004")

        # GOV-005: 正例 —— docs-pages.yml 包含只读 verify 前置 Job + 固定 40 位 SHA 中央文档站快照 Job（needs: verify）
        valid_docs_pages = """name: 文档站自动快照发布
on:
  push:
    branches: [main]
permissions:
  contents: read
concurrency:
  group: docs-pages
  cancel-in-progress: false
jobs:
  verify:
    name: 校验文档双语完整性和站内链接
    runs-on: ubuntu-latest
    timeout-minutes: 20
    permissions:
      contents: read
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
        with:
          persist-credentials: false
      - uses: actions/setup-node@49933ea5288caeca8642d1e84afbd3f7d6820020
      - run: node docs-site/tools/check-links.mjs --require-bilingual
  snapshot:
    name: 发布文档站快照
    needs: verify
    permissions:
      contents: write
    uses: CyberNova2333/cybernova-docs/.github/workflows/build-snapshot.yml@e1490d6dbbd914aa3318372f65c7a38563661bd6
"""
        self.assertEqual(_check_single_workflow(".github/workflows/docs-pages.yml", valid_docs_pages), [])

        # 反例 0: 前置步骤型 verify Job 试图提升 contents: write 必须被 GOV-005 拦截
        bad_verify_write = valid_docs_pages.replace(
            "    permissions:\n      contents: read\n    steps:",
            "    permissions:\n      contents: write\n    steps:",
        )
        f_verify_write = _check_single_workflow(".github/workflows/docs-pages.yml", bad_verify_write)
        self.assertTrue(any(f.rule_id == "GOV-005" for f in f_verify_write), f_verify_write)

        # 反例 1: 同一配置放在 ci.yml 中必须拦截
        f_ci = _check_single_workflow(".github/workflows/ci.yml", valid_docs_pages)
        self.assertTrue(any(f.rule_id == "GOV-005" for f in f_ci), f_ci)

        # 反例 2: docs-pages.yml 顶层 permissions 升级为 write 必须拦截
        bad_top = valid_docs_pages.replace("permissions:\n  contents: read", "permissions:\n  contents: write")
        f_top = _check_single_workflow(".github/workflows/docs-pages.yml", bad_top)
        self.assertTrue(any(f.rule_id == "GOV-005" for f in f_top), f_top)

        # 反例 3: docs-pages.yml 中额外附加 packages: write 或 write-all 必须拦截
        bad_extra_perm = valid_docs_pages.replace("      contents: write", "      contents: write\n      packages: write")
        f_extra = _check_single_workflow(".github/workflows/docs-pages.yml", bad_extra_perm)
        self.assertTrue(any(f.rule_id == "GOV-005" for f in f_extra), f_extra)

        bad_scalar = valid_docs_pages.replace("    permissions:\n      contents: write", "    permissions: write-all")
        f_scalar = _check_single_workflow(".github/workflows/docs-pages.yml", bad_scalar)
        self.assertTrue(any(f.rule_id == "GOV-005" for f in f_scalar), f_scalar)

        # 反例 4: 调用非官方中央仓或未固定 SHA 或混入 steps/runs-on 均必须拦截
        bad_repo = valid_docs_pages.replace("CyberNova2333/cybernova-docs", "other-org/cybernova-docs")
        self.assertTrue(any(f.rule_id == "GOV-005" for f in _check_single_workflow(".github/workflows/docs-pages.yml", bad_repo)))

        bad_ref = valid_docs_pages.replace("@e1490d6dbbd914aa3318372f65c7a38563661bd6", "@main")
        f_ref = _check_single_workflow(".github/workflows/docs-pages.yml", bad_ref)
        self.assertTrue(any(f.rule_id == "GOV-005" for f in f_ref), f_ref)

        bad_steps = valid_docs_pages + "    runs-on: ubuntu-latest\n    timeout-minutes: 20\n    steps:\n      - run: echo hi\n"
        f_steps = _check_single_workflow(".github/workflows/docs-pages.yml", bad_steps)
        self.assertTrue(any(f.rule_id == "GOV-005" for f in f_steps), f_steps)

        # 即使两个 Job 都指向中央站固定版本，也只能放行一次写权限。
        second = "  second:" + valid_docs_pages.split("  snapshot:", 1)[1]
        for suffix in ("    runs-on: ubuntu-latest\n", second):
            with self.subTest(suffix=suffix):
                findings = _check_single_workflow(".github/workflows/docs-pages.yml", valid_docs_pages + suffix)
                self.assertTrue(any(f.rule_id == "GOV-005" for f in findings), findings)

    def test_web_preview_pages_gov005_and_workflow_registry(self) -> None:
        workflow_rel = ".github/workflows/web_preview.yml"
        valid = (ROOT / workflow_rel).read_text(encoding="utf-8")
        self.assertEqual(_check_single_workflow(workflow_rel, valid), [])

        mutations = {
            "去掉仓库变量开关": valid.replace("vars.WEB_PREVIEW_ENABLED == 'true'", "true"),
            "去掉手动输入开关": valid.replace("inputs.deploy", "false"),
            "允许非 main 分支": valid.replace("github.ref == 'refs/heads/main'", "github.ref == 'refs/heads/topic'"),
            "去掉手动事件限制": valid.replace("github.event_name == 'workflow_dispatch'", "true"),
            "部署权限夹带 packages write": valid.replace("      id-token: write", "      id-token: write\n      packages: write"),
            "部署权限缺少 contents read": valid.replace("      contents: read\n      pages: write", "      pages: write"),
            "改在非 deploy Job 提权": valid.replace("  deploy:\n    name:", "  publisher:\n    name:"),
            "verify Job 尝试 pages write": valid.replace(
                "  verify:\n    name: 执行本地桌面与触控浏览器验收\n    needs:\n      - build\n    runs-on: ubuntu-24.04\n    timeout-minutes: 35\n    permissions:\n      contents: read",
                "  verify:\n    name: 执行本地桌面与触控浏览器验收\n    needs:\n      - build\n    runs-on: ubuntu-24.04\n    timeout-minutes: 35\n    permissions:\n      contents: read\n      pages: write",
            ),
            "部署条件被折叠块隐藏": valid.replace("    if: ${{", "    if: |\n      ${{"),
            "always 状态函数绕过": valid.replace(
                "${{ github.event_name",
                "${{ always() || (github.event_name",
            ).replace("needs.verify.result == 'success' }}", "needs.verify.result == 'success') }}"),
            "not cancelled 状态函数绕过": valid.replace(
                "${{ github.event_name",
                "${{ !cancelled() || (github.event_name",
            ).replace("needs.verify.result == 'success' }}", "needs.verify.result == 'success') }}"),
            "尾部或 true": valid.replace("needs.verify.result == 'success' }}", "needs.verify.result == 'success' || true }}"),
            "字符串字面量夹带片段": valid.replace("inputs.deploy", "'inputs.deploy'"),
            "重复合取项凑数": valid.replace(" && needs.build.result == 'success'", ""),
        }
        for label, content in mutations.items():
            with self.subTest(case=label):
                self.assertNotEqual(content, valid, f"反例替换未生效：{label}")
                findings = _check_single_workflow(workflow_rel, content)
                self.assertTrue(any(f.rule_id == "GOV-005" for f in findings), (label, findings))
        self.assertTrue(
            any(
                f.rule_id == "GOV-005"
                for f in _check_single_workflow(".github/workflows/other_preview.yml", valid)
            )
        )

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for rel in (".github/repo-standard.json", "meta.json"):
                _write_text(root, rel, (ROOT / rel).read_text(encoding="utf-8"))
            for rel in (workflow_rel, ".github/workflows/ci.yml", ".github/workflows/docs-pages.yml"):
                _write_text(root, rel, (ROOT / rel).read_text(encoding="utf-8"))
            files = list_repo_files(root)
            findings = run_repo_governance_checks(root, files)
            self.assertFalse([f for f in findings if f.rule_id == "GOV-001"], findings)

            (root / workflow_rel).unlink()
            missing_findings = run_repo_governance_checks(root, list_repo_files(root))
            self.assertTrue(any(f.rule_id == "GOV-001" and "webPreview" in f.message for f in missing_findings))

            std = json.loads((ROOT / ".github/repo-standard.json").read_text(encoding="utf-8"))
            std["workflows"]["unexpected"] = ".github/workflows/ci.yml"
            _write_text(root, ".github/repo-standard.json", json.dumps(std, ensure_ascii=False))
            extra_findings = run_repo_governance_checks(root, list_repo_files(root))
            self.assertTrue(any(f.rule_id == "GOV-001" for f in extra_findings))


if __name__ == "__main__":
    unittest.main()
