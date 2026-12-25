# SPDX-License-Identifier: AGPL-3.0-only
# 附加条款见仓库根目录 LICENSE-ADDITIONAL_TERMS-zh-CN.md。
"""把客户端生命周期事件转换为写入、验证和派审通知。不执行事件中的命令。"""

from __future__ import annotations

import json
import re
from dataclasses import dataclass, field
from pathlib import Path


@dataclass
class Event:
    client: str
    conversation: str
    turn: str
    kind: str
    paths: list[str] = field(default_factory=list)
    call_id: str = ""


def antigravity_boundary(state: dict, transcript: str) -> bool:
    """仅看新增 JSONL 记录头。相同文字的两次用户输入仍有不同的步骤编号。"""
    path = Path(transcript)
    # 客户端可传入完整日志路径。用户输入的步骤编号只需从同目录的精简日志读取。
    if path.name == "transcript_full.jsonl":
        path = path.with_name("transcript.jsonl")
    if path.name != "transcript.jsonl" or not path.is_file() or path.is_symlink():
        return False
    limit = 256 * 1024
    with path.open("rb") as stream:
        size = stream.seek(0, 2)
        offset = state.get("offset", 0)
        if not 0 <= size - offset <= limit:
            state.clear()
            offset = max(0, size - limit)
        stream.seek(offset)
        chunk = stream.read(limit)
    consumed = chunk.rfind(b"\n") + 1
    for line in chunk[:consumed].splitlines():
        header = line[:256].split(b'"content"', 1)[0]
        if not re.search(rb'"type"\s*:\s*"USER_(INPUT|MESSAGE)"', header):
            continue
        if b'"source"' in header and not re.search(rb'"source"\s*:\s*"USER_EXPLICIT"', header):
            continue
        step = re.search(rb'"step_index"\s*:\s*(\d+)', header)
        if step and int(step[1]) != state.get("step"):
            state.clear()
            state["step"] = int(step[1])
    state["offset"] = offset + consumed
    return "step" in state


def _argument(value: str) -> str:
    # 部分客户端在调用记录里将字符串参数单独编码成 JSON。
    return json.loads(value) if value.startswith('"') and value.endswith('"') else value


def parse(client: str, data: dict) -> Event | None:
    name = data.get("hookEventName") or data.get("hook_event_name")
    conversation = (data.get("conversationId") or data.get("conversation_id")
                    or data.get("session_id") or data.get("sessionId"))
    if not conversation:
        return None
    turn = data.get("turn_id") or data.get("prompt_id") or data.get("generation_id") or ""
    event = Event(client, conversation, turn, "")
    if client == "antigravity" and name == "PreInvocation":
        event.kind = "deliver"
        return event
    if client in {"codex", "cursor"} and not turn:
        return None
    if name in {"UserPromptSubmit", "BeforeAgent"} or (client == "copilot" and "prompt" in data):
        event.kind = "start"
        return event
    if name not in {"PostToolUse", "AfterTool", "postToolUse"} and not (client == "copilot" and "toolResult" in data):
        return None
    response = data.get("tool_response") or data.get("toolResult") or {}
    if data.get("error") or (isinstance(response, dict) and (
        response.get("error") or response.get("isError") or response.get("resultType") == "failure"
    )):
        return None
    call = data.get("toolCall", {})
    tool = call.get("name") or data.get("tool_name") or data.get("toolName")
    args = call.get("args") or data.get("tool_input") or data.get("toolArgs") or {}
    event.call_id = call.get("id") or data.get("tool_use_id") or ""
    command = args.get("command") or _argument(args.get("CommandLine", ""))
    if tool == "apply_patch":
        event.paths = re.findall(r"^\*\*\* (?:Add File|Update File|Delete File|Move to): ([^\r\n]+)",
                                 command or args.get("input", ""), re.MULTILINE)
    elif tool in {"edit_file", "write_file", "Edit", "Write", "MultiEdit", "edit", "create", "replace"}:
        path = args.get("Path") or args.get("file_path") or args.get("path") or args.get("filePath")
        if path:
            event.paths = [_argument(path)]
    elif tool in {"Bash", "Shell", "bash", "powershell", "run_command", "run_shell_command"}:
        if re.search(r"(?:^|&&|\|\||[;\n])\s*(?:python3?|py)\s+(?:-B\s+)?"
                     r"(?:-m\s+unittest|(?:\.[/\\])?tools[/\\]check_all\.py)(?=\s|$)", command):
            event.kind = "check"
    elif tool in {"invoke_subagent", "Agent", "Task", "task"}:
        role = " ".join(str(args.get(k, "")) for k in ("TypeName", "Role", "subagent_type", "description"))
        if re.search(r"\b(?:audit(?:or)?|review(?:er)?)\b|复审|审查", role, re.IGNORECASE):
            event.kind = "dispatch"
    if event.paths:
        event.kind = "write"
    return event if event.kind else None


def feedback(client: str, warning: str) -> dict:
    if not warning:
        return {}
    if client == "antigravity":
        return {"injectSteps": [{"systemMessage": {"systemMessage": warning}}]}
    if client == "cursor":
        return {"additional_context": warning}
    if client == "copilot":
        return {"additionalContext": warning}
    name = "AfterTool" if client == "gemini" else "PostToolUse"
    return {"hookSpecificOutput": {"hookEventName": name, "additionalContext": warning}}
