# SPDX-License-Identifier: AGPL-3.0-only
# 附加条款见仓库根目录 LICENSE-ADDITIONAL_TERMS-zh-CN.md。
"""用合成事件检验各客户端的提醒协议，无需安装客户端或读取真实会话。"""

from __future__ import annotations

import json
import os
import shlex
import subprocess
import sys
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
import rework_guard as guard  # noqa: E402

SOURCE = "tools/check_all.py"
OTHER = "tools/checks/common.py"


class TestReworkGuard(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.temp = Path(folder.name)
        env = patch.dict(os.environ, XDG_CACHE_HOME=folder.name)
        env.start()
        self.addCleanup(env.stop)

    def invoke(self, *args, stdin=""):
        return subprocess.run(
            [sys.executable, "-B", "tools/rework_guard.py", *args], input=stdin,
            encoding="utf-8", capture_output=True, check=True, cwd=ROOT, timeout=10,
        ).stdout.strip()

    def test_manual_reviews_and_new_message(self):
        key = self.invoke("start")
        for i, expected in enumerate(("无新增", "一级", "二级", "三级", "无新增")):
            text = self.invoke("review", key, SOURCE, OTHER, "./" + SOURCE)
            self.assertIn(expected, text)
            self.assertNotIn("写入 0 次", text)
            if i == 3:
                self.assertIn(SOURCE, text)
                self.assertIn(OTHER, text)
                self.assertIn("暂停", text)
        self.assertIn("无新增", self.invoke("review", self.invoke("start"), SOURCE))

    def test_only_consecutive_corrections_count(self):
        state = {}
        for file in (SOURCE, OTHER, SOURCE):
            self.assertFalse(guard.record(state, "review", {file}))
        self.assertEqual(state["files"][SOURCE]["reviews"], 1)

    def test_preview_task_is_not_a_review_and_check_is_not_a_write(self):
        base = dict(session_id="s", prompt_id="p", hook_event_name="PostToolUse")
        self.assertIsNone(guard.parse("claude", dict(base, tool_name="Agent", tool_input={"description": "preview UI"})))
        self.assertIsNone(guard.parse("claude", dict(base, tool_name="Bash",
                                                   tool_input={"command": "echo python3 tools/check_all.py"})))
        check = guard.parse("claude", dict(base, tool_name="Bash", tool_input={"command": "python3 -m unittest"}))
        self.assertEqual(check.kind, "check")
        self.assertFalse(check.paths)

    def test_checks_require_new_writes_and_do_not_multiply_reviews(self):
        state = {}
        guard.record(state, "dispatch", set())
        for n in range(1, 8):
            guard.record(state, "write", {SOURCE})
            message = guard.record(state, "check", set())
            self.assertEqual(bool(message), n in {3, 5, 7})
            self.assertFalse(guard.record(state, "check", set()))
        self.assertEqual(state["files"][SOURCE]["reviews"], 1)

    def test_writes_alone_never_pause(self):
        state = {}
        for n in range(1, 20):
            text = guard.record(state, "write", {SOURCE})
            self.assertEqual(bool(text), n in {6, 10})
        self.assertEqual(state["warned"], 2)

    def test_paths_and_one_patch_with_multiple_edits(self):
        files = guard.source_files([SOURCE, "./" + SOURCE, str(ROOT / SOURCE), str(self.temp / "tool.py"),
                                    "tests/tools/test_checks.py", "addons/other/code.gd", "docs/note.md",
                                    "addons/starweave/code.gd.uid", "addons/starweave/code.gd"], ROOT)
        self.assertEqual(files, {SOURCE, "addons/starweave/code.gd"})
        event = dict(session_id="a", turn_id="t", hook_event_name="PostToolUse", tool_name="apply_patch",
                     tool_input={"command": f"*** Update File: {SOURCE}\r\n*** Update File: ./{SOURCE}\r\n"})
        for i in range(1, 7):
            call = dict(event, tool_use_id=str(i))
            self.assertEqual(bool(guard.handle("codex", call)), i == 6)
            self.assertEqual(guard.handle("codex", call), {})
        for changes in (dict(turn_id="u"), dict(session_id="b"), dict(turn_id="")):
            self.assertEqual(guard.handle("codex", dict(event, **changes)), {})

    def test_antigravity_turn_compaction_error_and_delivery(self):
        config = json.loads((ROOT / ".agents/hooks.json").read_text(encoding="utf-8"))["rework-guard"]
        self.assertRegex("invoke_subagent", config["PostToolUse"][0]["matcher"])
        for entry in (config["PostToolUse"][0]["hooks"][0], config["PreInvocation"][0]):
            command = shlex.split(entry["command"])
            self.assertEqual((ROOT / ".agents" / command[-3]).resolve(), ROOT / "tools/rework_guard.py")
            self.assertEqual(command[-2:], ["hook", "antigravity"])
        path = self.temp / "transcript.jsonl"
        # 实际客户端传完整日志路径。完整日志不含可用记录，确保钩子只读精简日志。
        full = self.temp / "transcript_full.jsonl"
        full.write_text("{}", encoding="utf-8")
        common = dict(conversationId="test", transcriptPath=str(full), cwd=str(ROOT))

        def append(index, kind="USER_INPUT", source="USER_EXPLICIT"):
            with path.open("a", encoding="utf-8") as out:
                print(json.dumps(dict(step_index=index, source=source, type=kind, content="same text")), file=out)

        def send(name, **args):
            call = dict(name=name, args=args)
            return guard.handle("antigravity", dict(common, hookEventName="PostToolUse", toolCall=call))

        def receive():
            return guard.handle("antigravity", dict(common, hookEventName="PreInvocation"))

        append(1)
        for log in (path, full):
            state = {}
            self.assertTrue(guard.antigravity_boundary(state, str(log)))
            self.assertEqual(state["step"], 1)
        self.assertFalse(guard.antigravity_boundary({}, str(self.temp / "other.jsonl")))
        for i in range(4):
            send("invoke_subagent", TypeName="convergence-auditor")
            send("edit_file", Path=json.dumps(str(ROOT / SOURCE)))
            send("run_command", CommandLine="python3 tools/check_all.py && python3 -m unittest")
            output = receive()
            if i:
                warning = output["injectSteps"][0]["systemMessage"]["systemMessage"]
                self.assertIn("一二三"[i - 1] + "级", warning)
            else:
                self.assertFalse(output)
            self.assertFalse(receive())
            append(i + 2, "CHECKPOINT", "SYSTEM")
        append(10)
        for _ in range(6):
            send("write_file", Path=SOURCE)
        append(11)
        self.assertFalse(receive(), "上条用户消息的待发提醒不能带进新周期")
        for _ in range(5):
            send("edit_file", Path=SOURCE)
        guard.handle("antigravity", dict(common, error="failed", hookEventName="PostToolUse",
                                         toolCall=dict(name="edit_file", args=dict(Path=SOURCE))))
        self.assertFalse(receive())
        send("edit_file", Path=SOURCE)
        self.assertTrue(receive())

    def test_parallel_hooks_and_private_content(self):
        event = dict(session_id="session-private", prompt_id="prompt-private", hook_event_name="PostToolUse",
                     tool_name="Edit", tool_input=dict(file_path=SOURCE, new_string="content-private"))
        with ThreadPoolExecutor(max_workers=4) as pool:
            replies = list(pool.map(lambda i: guard.handle("claude", dict(event, tool_use_id=str(i))), range(8)))
        self.assertEqual(sum(bool(reply) for reply in replies), 1)
        with guard.session("claude", "session-private", "prompt-private") as state:
            self.assertEqual(state["files"][SOURCE]["writes"], 8)
        self.assertNotIn(b"-private", (self.temp / "agent-rework" / "counts.sqlite3").read_bytes())

    def test_project_configs_and_native_feedback(self):
        cases = [
            ("claude", ".claude/settings.json", "PostToolUse", "Edit", dict(file_path=SOURCE)),
            ("codex", ".codex/hooks.json", "PostToolUse", "apply_patch", dict(command="*** Add File: " + SOURCE)),
            ("gemini", ".gemini/settings.json", "AfterTool", "replace", dict(file_path=SOURCE)),
            ("cursor", ".cursor/hooks.json", "postToolUse", "Write", dict(path=SOURCE)),
            ("copilot", ".github/hooks/rework.json", "postToolUse", "edit", dict(path=SOURCE)),
        ]
        for client, config, event, tool, args in cases:
            with self.subTest(client=client):
                group = json.loads((ROOT / config).read_text(encoding="utf-8"))["hooks"][event][0]
                self.assertRegex(tool, group["matcher"])
                handler = group.get("hooks", [group])[0]
                command = shlex.split(handler.get("command") or handler["bash"])
                self.assertTrue(command[-3].endswith("tools/rework_guard.py"))
                self.assertEqual(command[-2:], ["hook", client])
                data = dict(session_id="s", hook_event_name=event, tool_name=tool, tool_input=args)
                if client == "codex":
                    data["turn_id"] = "turn"
                elif client == "cursor":
                    data = dict(conversation_id="c", generation_id="gen", hook_event_name=event,
                                tool_name=tool, tool_input=args)
                elif client == "copilot":
                    guard.handle(client, dict(sessionId="s", prompt="text"))
                    data = dict(sessionId="s", toolName=tool, toolArgs=args, toolResult=dict(resultType="success"))
                else:
                    start = "BeforeAgent" if client == "gemini" else "UserPromptSubmit"
                    guard.handle(client, dict(session_id="s", hook_event_name=start))
                for _ in range(5):
                    self.assertEqual(guard.handle(client, data), {})
                output = json.loads(self.invoke("hook", client, stdin=json.dumps(data)))
                if client == "cursor":
                    warning = output["additional_context"]
                elif client == "copilot":
                    warning = output["additionalContext"]
                else:
                    self.assertEqual(output["hookSpecificOutput"]["hookEventName"], event)
                    warning = output["hookSpecificOutput"]["additionalContext"]
                self.assertIn("一级", warning)
                self.assertFalse({"decision", "continue", "overwriteResult", "terminationBehavior"} & output.keys())

    def test_unavailable_hook_does_not_interfere(self):
        self.assertEqual(self.invoke("hook", "codex", stdin="bad json"), "{}")
        with patch.dict(os.environ, XDG_CACHE_HOME=str(ROOT)):
            msg = json.dumps(dict(session_id="s", hook_event_name="BeforeAgent"))
            self.assertEqual(self.invoke("hook", "gemini", stdin=msg), "{}")
        self.assertFalse((ROOT / "agent-rework").exists())
