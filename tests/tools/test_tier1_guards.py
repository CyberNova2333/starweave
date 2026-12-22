# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""Tier 1 五大规则组、提交信息规范与离线 Git Hooks 自动化正反例单元测试（纯 Python 标准库）。"""

from __future__ import annotations

import hashlib
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TOOLS_DIR = ROOT / "tools"
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

from checks.antipatterns import run_antipattern_checks  # noqa: E402
from checks.arch_contracts import run_arch_contract_checks  # noqa: E402
from checks.commit_rules import validate_commit_message  # noqa: E402
from checks.common import list_repo_files, load_allowlist  # noqa: E402
from checks.license_audit import run_license_audit_checks  # noqa: E402
from checks.repo_governance import run_repo_governance_checks  # noqa: E402
from checks.security_hygiene import check_forbidden_path, run_security_hygiene_checks, scan_text_hygiene  # noqa: E402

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
    def test_sec_001_detects_secrets_and_pem(self) -> None:
        fake_pem = "-----" + "BEGIN RSA PRIVATE KEY" + "-----\nabc\n"
        fake_gh = "token = '" + "gh" + "p_" + "A1b2C3d4E5f6G7h8I9j0K1L2" + "'"
        f1 = scan_text_hygiene(fake_pem, "docs/sample.txt")
        f2 = scan_text_hygiene(fake_gh, "docs/sample.txt")
        self.assertTrue(any(f.rule_id == "SEC-001" for f in f1))
        self.assertTrue(any(f.rule_id == "SEC-001" for f in f2))

    def test_sec_002_and_sec_003_hygiene(self) -> None:
        host_path = "path = '" + "/" + "home" + "/alice_dev/secret'"
        f_host = scan_text_hygiene(host_path, "tools/demo.py")
        self.assertTrue(any(f.rule_id == "SEC-002" for f in f_host))

        personal_email = "contact = 'alice" + "@" + "realcorp.io'"
        f_email = scan_text_hygiene(personal_email, "docs/demo.md")
        self.assertTrue(any(f.rule_id == "SEC-003" for f in f_email))

        # 允许 GitHub noreply、官方 noreply 协作邮箱与 example.com
        noreply = "author = '295488275+CyberNova2333" + "@" + "users.noreply.github.com'"
        coauthor = "Co-authored-by: Antigravity <noreply" + "@" + "google.com>"
        self.assertEqual(scan_text_hygiene(noreply, "docs/demo.md"), [])
        self.assertEqual(scan_text_hygiene(coauthor, "COMMIT_EDITMSG"), [])

    def test_sec_004_forbidden_paths(self) -> None:
        for bad in (".godot/global_script_class_cache.cfg", "foo.tscn.tmp", "export_credentials.cfg", ".env.local"):
            finding = check_forbidden_path(bad)
            self.assertIsNotNone(finding, bad)
            self.assertEqual(finding.rule_id, "SEC-004")
        self.assertIsNone(check_forbidden_path("tests/headless/run_tests.gd"))

    def test_sec_006_allowlist_scope_and_hash(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            fixture = _write_text(root, "tests/fixtures/sample.json", '{"ok": true}\n')
            digest = hashlib.sha256(fixture.read_bytes()).hexdigest()

            # 合法白名单通过
            _write_text(
                root,
                ".repo-security-allowlist.json",
                json.dumps(
                    {
                        "schemaVersion": 1,
                        "entries": [
                            {
                                "path": "tests/fixtures/sample.json",
                                "sha256": digest,
                                "reason": "公开测试夹具",
                            }
                        ],
                    },
                    ensure_ascii=False,
                ),
            )
            entries, findings = load_allowlist(root)
            self.assertEqual(findings, [])
            self.assertIn("tests/fixtures/sample.json", entries)

            # 越界路径（非 tests/fixtures/）与错误哈希均阻断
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

            # SEC-005 大文件阻断
            big = root / "samples" / "huge.bin"
            big.parent.mkdir(parents=True, exist_ok=True)
            big.write_bytes(b"\x00" * (2 * 1024 * 1024 + 16))
            _write_text(
                root,
                ".repo-security-allowlist.json",
                json.dumps({"schemaVersion": 1, "entries": []}),
            )
            sec_findings = run_security_hygiene_checks(root, list_repo_files(root))
            self.assertTrue(any(f.rule_id == "SEC-005" for f in sec_findings))


class TestGovernanceAndWorkflowRules(unittest.TestCase):
    def test_actions_gov_004_005_006_block_violations(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_text(
                root,
                ".github/workflows/bad.yml",
                """name: Bad CI
on: [push]
jobs:
  lint:
    name: 静态检查、安全扫描 / 打包
    runs-on: ubuntu-latest
    timeout-minutes: 10
    steps:
      - uses: actions/checkout@v4
""",
            )
            findings = run_repo_governance_checks(root, list_repo_files(root))
            rule_ids = {f.rule_id for f in findings}
            self.assertIn("GOV-004", rule_ids)
            self.assertIn("GOV-005", rule_ids)
            self.assertIn("GOV-006", rule_ids)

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


class TestLicenseAuditRules(unittest.TestCase):
    def test_lic_002_003_004_violations(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_text(root, "LICENSE", "GNU AFFERO GENERAL PUBLIC LICENSE Version 3")
            _write_text(root, "LICENSE-ADDITIONAL_TERMS-zh-CN.md", "v1.6.7-r4")
            _write_text(root, "LICENSE-ADDITIONAL_TERMS-en.md", "v1.6.7-r4")
            _write_text(root, "IMPLEMENTATION-GUIDE.zh-en.md", "v1.6.7-r4")
            _write_text(root, "THIRD_PARTY_NOTICES.md", "详见 ASSETS_LICENSES.md")
            _write_text(
                root,
                "ASSETS_LICENSES.md",
                """v1.6.7-r4
## 一、本项目人类作者与贡献者
| P-01 | CyberNova |
## 二、AI Agent 与自动化辅助工具
| T-01 | Gemini | [附加条款：已明确同意] |
## 三、上游基线、依赖与第三方代码组件
| 无 |
## 四、独立美术、字体与项目标识资产
| 无 |
""",
            )
            # 缺少许可头的第一方脚本
            _write_text(root, "addons/starweave/engine/kernel/host.gd", "extends RefCounted\n")
            # 未登记且缺少上游许可文本的第三方插件
            _write_text(root, "addons/some_plugin/plugin.gd", "extends EditorPlugin\n")

            findings = run_license_audit_checks(root, list_repo_files(root))
            rule_ids = {f.rule_id for f in findings}
            self.assertIn("LIC-002", rule_ids)
            self.assertIn("LIC-003", rule_ids)
            self.assertIn("LIC-004", rule_ids)
            # 第三方插件文件不应触发 LIC-002（绝不要求修改第三方许可头）
            self.assertFalse(any(f.rule_id == "LIC-002" and "some_plugin" in f.path for f in findings))


class TestArchAndContractRules(unittest.TestCase):
    def test_arch_001_002_003_004_detection(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            # 合法 L0 契约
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
            # 违规 L0 契约：继承 Node + 内部类 + 非 ABI 类型 Callable
            _write_text(
                root,
                "addons/starweave/engine/contracts/bad_contract.gd",
                FIRST_PARTY_HEADER
                + """extends Node
class InnerLeak:
	pass

func bad_fn(cb: Callable) -> Object:
	return null
""",
            )
            # 违规 L1：零维度引用 Node2D + 逆向引用 L3 + 悬空 res://
            _write_text(
                root,
                "addons/starweave/engine/core/save/save_service.gd",
                FIRST_PARTY_HEADER
                + """extends RefCounted
const BAD_MOD = preload("res://addons/starweave/engine/modules/world_2d/player.gd")
const MISSING = preload("res://addons/starweave/engine/core/save/not_exist.gd")
var illegal_node: Node2D
""",
            )
            # 违规 L3 modules 直导第三方 addons/
            _write_text(
                root,
                "addons/starweave/engine/modules/world_2d/player.gd",
                FIRST_PARTY_HEADER
                + """extends Node2D
const EXT = preload("res://addons/phantom_camera/scripts/cam.gd")
""",
            )
            _write_text(root, "addons/phantom_camera/scripts/cam.gd", "extends Node2D\n")

            # 合规 L3 adapters 允许引用第三方 addons/
            _write_text(
                root,
                "addons/starweave/engine/adapters/phantom_camera_adapter.gd",
                FIRST_PARTY_HEADER
                + """extends RefCounted
const EXT = preload("res://addons/phantom_camera/scripts/cam.gd")
""",
            )

            findings = run_arch_contract_checks(root, list_repo_files(root))
            rule_ids = {f.rule_id for f in findings}
            self.assertIn("ARCH-001", rule_ids)
            self.assertIn("ARCH-002", rule_ids)
            self.assertIn("ARCH-003", rule_ids)
            self.assertIn("ARCH-004", rule_ids)
            # 合法契约与合法适配器均不应误报
            self.assertFalse(any(f.path.endswith("save_dto.gd") for f in findings))
            self.assertFalse(any(f.path.endswith("phantom_camera_adapter.gd") for f in findings))


class TestAntipatternRules(unittest.TestCase):
    def test_all_eight_antipatterns_blocked_without_exemption(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_text(
                root,
                "addons/starweave/engine/modules/battle_ut/bad_battle.gd",
                FIRST_PARTY_HEADER
                + """extends Node2D

var hp: int = 20:
	set(v):
		await get_tree().process_frame
		hp = v

var arena_col: CollisionShape2D

func _process(delta: float) -> void:
	var fps := Engine.get_frames_per_second()
	var _t = get_tree().create_timer(0.02)
	var nodes = get_tree().get_nodes_in_group("enemies")
	move_and_slide()
	if name == "HurtBox" or area.name.to_lower().contains("hurt_box"):
		pass
	var light := PointLight2D.new()
	arena_col.scale = Vector2(2.0, 1.0)
	$CollisionShape2D.scale.x = 0.5
""",
            )
            # 注释与字符串中的关键词不应误报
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
            findings = run_antipattern_checks(root, list_repo_files(root))
            rule_ids = {f.rule_id for f in findings}
            for idx in range(1, 9):
                self.assertIn(f"ANTI-00{idx}", rule_ids, f"缺少反模式规则 ANTI-00{idx}")
            self.assertFalse(any(f.path.endswith("clean_mover.gd") for f in findings))


class TestCommitMessageAndHooks(unittest.TestCase):
    def test_repo_standard_v1_rejects_extra_keys_and_bad_version(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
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
            findings = run_repo_governance_checks(root, list_repo_files(root))
            gov1 = [f.message for f in findings if f.rule_id == "GOV-001"]
            self.assertTrue(any("额外字段" in msg for msg in gov1), gov1)
            self.assertTrue(any("1.0.0" in msg for msg in gov1), gov1)
            self.assertTrue(any("INV-REPO-005" in msg for msg in gov1), gov1)

    def test_readme_broken_and_dir_link_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "docs" / "adr").mkdir(parents=True, exist_ok=True)
            _write_text(root, "ASSETS_LICENSES.md", "ok")
            _write_text(
                root,
                "README.md",
                '<h1 align="center">Starweave</h1>\n<a href="README.en.md">EN</a>\n[台账](ASSETS_LICENSES.md)\n[目录](docs/adr/)\n',
            )
            _write_text(
                root,
                "README.en.md",
                '<h1 align="center">Starweave</h1>\n<a href="README.md">ZH</a>\n[Ledger](ASSETS_LICENSES.md)\n[Broken](missing.md)\n',
            )
            findings = run_repo_governance_checks(root, list_repo_files(root))
            gov3 = [f.message for f in findings if f.rule_id == "GOV-003"]
            self.assertTrue(any("docs/adr/" in msg for msg in gov3), gov3)
            self.assertTrue(any("missing.md" in msg for msg in gov3), gov3)

    def test_commit_msg_rules(self) -> None:
        coauthor_msg = "feat(kernel): 实现插件拓扑排序\n\n原因与影响：建立微内核。\n\nCo-authored-by: Antigravity <noreply@google.com>\n"
        self.assertEqual(validate_commit_message(coauthor_msg), [])
        self.assertNotEqual(validate_commit_message("update something\n"), [])
        self.assertNotEqual(validate_commit_message("feat(kernel): english only title\n"), [])
        self.assertNotEqual(validate_commit_message("feat(kernel): " + "长" * 95 + "\n"), [])
        bad_body = "feat(guard): 测试\n\n" + "gh" + "p_" + "Z9y8X7w6V5u4T3s2R1q0P9o8"
        self.assertTrue(any(f.rule_id == "SEC-001" for f in validate_commit_message(bad_body)))

    def test_commit_msg_hook_binary_exit_codes(self) -> None:
        hook = ROOT / "tools" / "repo_maintenance_hooks" / "commit-msg"
        with tempfile.TemporaryDirectory() as tmp:
            ok_file = _write_text(Path(tmp), "ok.msg", "docs(guard): 验证提交钩子正常放行\n")
            bad_file = _write_text(Path(tmp), "bad.msg", "bad commit title without type\n")
            p_ok = subprocess.run([sys.executable, str(hook), str(ok_file)], capture_output=True, text=True)
            p_bad = subprocess.run([sys.executable, str(hook), str(bad_file)], capture_output=True, text=True)
            self.assertEqual(p_ok.returncode, 0, p_ok.stderr)
            self.assertNotEqual(p_bad.returncode, 0)


if __name__ == "__main__":
    unittest.main()
