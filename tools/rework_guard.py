#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
# 附加条款见仓库根目录 LICENSE-ADDITIONAL_TERMS-zh-CN.md。
"""仓库内的返工提醒。原生钩子和通用命令行共用相同的计数和提醒规则。"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import secrets
import sqlite3
import sys
import time
from contextlib import closing, contextmanager
from pathlib import Path

from agent_events import antigravity_boundary, feedback, parse

ROOT = Path(__file__).resolve().parents[1]
MESSAGES = (
    "",
    "请核对实际使用场景和现行约定。Godot 已有的机制够用吗？测试要求的行为有需求依据吗？",
    "继续修改前，先简述实际需求、违反的约定和更简单的做法。若涉及新增能力或未定取舍，请维护者决定。",
    "完成必要收尾，暂停这部分修改和派审。保留现场，报告已完成的工作、未满足的验收条件和取舍，"
    "等维护者回复。不得把暂停当作验收通过。",
)


def source_files(paths: list[str], cwd: Path) -> set[str]:
    """只接受本工作区的第一方源码，且同一批次的路径别名只计一次。"""
    result = set()
    for raw in paths:
        path = (cwd / raw).resolve()
        if not path.is_relative_to(ROOT) or path.suffix not in {".gd", ".gdshader", ".py"}:
            continue
        name = path.relative_to(ROOT).as_posix()
        if name.startswith(("addons/starweave/", "tools/")):
            result.add(name)
    return result


def level(stats: dict) -> int:
    writes, checks, reviews = stats["writes"], stats["checks"], stats["reviews"]
    if checks >= 7 or reviews >= 4:
        return 3
    if writes >= 10 or checks >= 5 or reviews >= 3:
        return 2
    return int(writes >= 6 or checks >= 3 or reviews >= 2)


def record(state: dict, kind: str, files: set[str]) -> str:
    """一次派审可以对应多次编辑和验证，同一文件每轮复审只计一次修正。"""
    tracked = state.setdefault("files", {})
    review = state.get("review", 0)
    if kind in {"dispatch", "review"}:
        review += 1
        state["review"] = review
    if kind == "dispatch":
        return ""

    if kind == "check":
        files = {name for name, stats in tracked.items() if stats["dirty"]}
    for name in files:
        stats = tracked.setdefault(name, dict(writes=0, checks=0, reviews=0, last=0, dirty=False))
        if kind == "write":
            stats["writes"] += 1
            stats["dirty"] = True
            stats["edited"] = review
            continue
        stats["dirty"] = False
        stats["checks"] += 1
        if kind == "review" or (kind == "check" and stats.get("edited") == review > stats["last"]):
            stats["reviews"] = stats["reviews"] + 1 if stats["last"] == review - 1 else 1
            stats["last"] = review

    highest = max((level(tracked[name]) for name in files), default=0)
    if highest <= state.get("warned", 0):
        return ""
    state["warned"] = highest
    details = []
    for name in sorted(files):
        stats = tracked[name]
        if level(stats) == highest:
            label = re.sub(r"[^\w./-]", "_", name)[-120:]
            writes = f"写入 {stats['writes']} 次，" if stats["writes"] else ""
            details.append(f"{label}（{writes}验证 {stats['checks']} 轮，连续复审修正 {stats['reviews']} 轮）")
    return (f"【返工提醒 · {'一二三'[highest - 1]}级】" + "、".join(details[:3]) + "。"
            + MESSAGES[highest] + "请勿为这条提醒另派审查。")


def digest(*parts: str) -> str:
    return hashlib.sha256(json.dumps(parts, ensure_ascii=True).encode()).hexdigest()


@contextmanager
def session(client: str, conversation: str, turn: str = ""):
    """不同钩子进程串行更新单个会话。只持有短事务，不在事务内执行外部工具。"""
    base = os.environ.get("XDG_CACHE_HOME") or os.environ.get("LOCALAPPDATA") or Path.home() / ".cache"
    folder = (Path(base) / "agent-rework").resolve()
    if folder.is_relative_to(ROOT):
        raise OSError("返工计数必须保存在仓库外")
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    key = digest(str(ROOT), client, conversation, turn)
    with closing(sqlite3.connect(folder / "counts.sqlite3", timeout=1.5)) as db, db:
        # 计数是可丢弃的本机缓存。并行钩子仍由事务串行化，避免每条事件都等待磁盘同步。
        db.execute("PRAGMA synchronous = OFF")
        db.execute("BEGIN IMMEDIATE")
        db.execute("CREATE TABLE IF NOT EXISTS counts (id TEXT PRIMARY KEY, updated INTEGER, data TEXT)")
        now = int(time.time())
        db.execute("DELETE FROM counts WHERE updated < ?", (now - 14 * 86400,))
        row = db.execute("SELECT data FROM counts WHERE id = ?", (key,)).fetchone()
        state = json.loads(row[0]) if row else {}
        yield state
        encoded = json.dumps(state)
        if not row or encoded != row[0]:
            db.execute("INSERT OR REPLACE INTO counts VALUES (?, ?, ?)", (key, now, encoded))


def handle(client: str, payload: dict) -> dict:
    event = parse(client, payload)
    if not event:
        return {}
    cwd = Path(payload.get("cwd") or ROOT)
    files = source_files(event.paths, cwd)
    if event.kind == "write" and not files:
        return {}
    with session(client, event.conversation, event.turn) as state:
        if client == "antigravity":
            if not antigravity_boundary(state, payload.get("transcriptPath", "")):
                return {}
            if event.kind == "deliver":
                return feedback(client, state.pop("pending", ""))
        elif event.kind == "start":
            state.clear()
            state["started"] = True
            return {}
        elif not event.turn and not state.get("started"):
            return {}

        if event.call_id:
            seen = state.setdefault("seen", [])
            marker = digest(event.call_id)
            if marker in seen:
                return {}
            seen.append(marker)
            del seen[:-64]
        warning = record(state, event.kind, files)
        if client == "antigravity" and warning:
            state["pending"] = warning
            return {}
        return feedback(client, warning)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    commands.add_parser("start", help="为新的用户消息生成独立编号")
    for action in ("review", "verify"):
        command = commands.add_parser(action, help="登记一轮复审修正" if action == "review" else "登记一轮修改和验证")
        command.add_argument("number", help="本次用户消息对应的编号")
        command.add_argument("paths", nargs="+", help="本轮改过的第一方源码路径")
    commands.add_parser("hook", help="接收客户端的 JSON 事件").add_argument("client")
    args = parser.parse_args()
    if args.action == "start":
        print(secrets.token_hex(8))
    elif args.action == "hook":
        # 钩子始终只返回提示。格式变化、缓存故障等不能改变工具原来的执行结果。
        try:
            payload = json.loads(sys.stdin.buffer.read(4 * 1024 * 1024 + 1))
            output = handle(args.client, payload)
        except Exception:
            output = {}
        print(json.dumps(output))
    else:
        files = source_files(args.paths, Path.cwd())
        if not files:
            parser.error("未指定本仓库内的第一方源码，请检查路径。")
        try:
            with session("manual", args.number) as state:
                warning = record(state, args.action, files)
            print(warning or "本轮已记录，无新增提醒。")
        except (OSError, ValueError, sqlite3.Error):
            print("返工计数不可用，请按协作约定自行核对。", file=sys.stderr)


if __name__ == "__main__":
    main()
