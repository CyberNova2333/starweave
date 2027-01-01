#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""基于真实候选发布包 ZIP 的干净工程与图形编辑器交付验证脚本（ADR-0019 · P2）。

职责边界：
- 独立于 tools/check_all.py 运行，不向日常三层门禁引入 xvfb 或图形编辑器依赖；
- 所有场景均围绕同一份已核验 SHA-256 的真实候选 ZIP 执行，并在无 Rust、无 Node.js 的隔离 PATH 与
  独立仓外工程/缓存/存档目录中运行；
- 覆盖：直接解压与中英发行说明独立启动、手工复制与首房/默认 UI/虚拟控件、已有工程真实运行与全局
  class_name 冲突对照、旧版插件目录替换流程、独立移植沙盒跨进程闭环，以及可选 --gui-editor 真实
  Godot 4.8 图形安装器、插件启停工作台与可见 OpenGL3 窗口验证。
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOOLS_DIR = Path(__file__).resolve().parent
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

import build_release_package as pkg  # noqa: E402
from checks.common import find_godot_executable  # noqa: E402

_SCRUB_TOOLS = frozenset(
    {
        "cargo",
        "rustc",
        "rustup",
        "cargo.exe",
        "rustc.exe",
        "rustup.exe",
        "node",
        "pnpm",
        "npm",
        "npx",
        "node.exe",
        "pnpm.exe",
        "npm.exe",
        "npx.exe",
    }
)
_GDSCRIPT_FENCE_RE = re.compile(r"```gdscript\s*\n(.*?)```", re.DOTALL)


def _run(
    cmd: list[str],
    *,
    cwd: Path | None = None,
    env: dict[str, str] | None = None,
    timeout: int = 120,
) -> subprocess.CompletedProcess[str]:
    try:
        return subprocess.run(
            cmd,
            cwd=str(cwd) if cwd is not None else None,
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout,
            check=False,
        )
    except subprocess.TimeoutExpired as exc:
        out = exc.stdout.decode("utf-8", errors="replace") if isinstance(exc.stdout, bytes) else (exc.stdout or "")
        err = exc.stderr.decode("utf-8", errors="replace") if isinstance(exc.stderr, bytes) else (exc.stderr or "")
        raise RuntimeError(
            f"子进程超时（{timeout}s）：{cmd}\nSTDOUT:\n{out[-1500:]}\nSTDERR:\n{err[-1500:]}"
        ) from exc


def _resolve_godot_bin(explicit: str | None) -> str:
    if explicit:
        if Path(explicit).is_file():
            return str(Path(explicit).resolve())
        found = shutil.which(explicit)
        if found:
            return str(Path(found).resolve())
        raise RuntimeError(f"显式指定的 --godot-bin 不存在或不可执行：{explicit}")
    for candidate in (os.environ.get("GODOT_BIN"), os.environ.get("GODOT4_BIN"), find_godot_executable()):
        if candidate and Path(candidate).is_file():
            return str(Path(candidate).resolve())
        if candidate:
            found = shutil.which(candidate)
            if found:
                return str(Path(found).resolve())
    raise RuntimeError("未找到 Godot 4.8 可执行文件；请设置 GODOT_BIN 或将 godot 加入 PATH。")


def _build_clean_env(tmp_root: Path, godot_bin: str) -> dict[str, str]:
    """构造无 Rust、无 Node.js 且隔离 XDG 用户数据目录的纯净交付运行环境。"""
    env = os.environ.copy()
    tmp_bin = tmp_root / "clean_bin"
    tmp_bin.mkdir(parents=True, exist_ok=True)
    kept: list[str] = []
    mirrored = False
    for raw_dir in env.get("PATH", "").split(os.pathsep):
        if not raw_dir:
            continue
        d = Path(raw_dir)
        if not d.is_dir():
            continue
        has_blocked = any((d / tool).exists() for tool in _SCRUB_TOOLS)
        if not has_blocked:
            kept.append(raw_dir)
            continue
        if os.name == "posix":
            for child in d.iterdir():
                if child.name.lower() in _SCRUB_TOOLS:
                    continue
                link_path = tmp_bin / child.name
                if not link_path.exists() and not link_path.is_symlink():
                    try:
                        os.symlink(child, link_path)
                        mirrored = True
                    except OSError:
                        pass
    if mirrored:
        kept.append(str(tmp_bin))
    clean_path = os.pathsep.join(kept)
    for blocked in ("cargo", "rustc", "node", "pnpm"):
        if shutil.which(blocked, path=clean_path):
            raise RuntimeError(f"未能从隔离 PATH 中清除开发工具：{blocked}")

    env["PATH"] = clean_path
    env["GODOT_BIN"] = godot_bin
    xdg_data = tmp_root / "xdg_data"
    xdg_config = tmp_root / "xdg_config"
    xdg_cache = tmp_root / "xdg_cache"
    for d in (xdg_data, xdg_config, xdg_cache):
        d.mkdir(parents=True, exist_ok=True)
    env["XDG_DATA_HOME"] = str(xdg_data)
    env["XDG_CONFIG_HOME"] = str(xdg_config)
    env["XDG_CACHE_HOME"] = str(xdg_cache)
    return env


_FATAL_LINE_PREFIXES = (
    "ERROR:",
    "USER ERROR:",
    "SCRIPT ERROR:",
    "Parse Error:",
    "Resource still in use:",
)
_FATAL_SUBSTRINGS = (
    "SCRIPT ERROR:",
    "Parse Error:",
    "ERROR: Failed loading resource",
    "Cannot load source code",
    "Failed to load script",
    "handle_crash:",
    "[pkg-verify][FAIL]",
)
_EXIT_LEAK_SUBSTRINGS = (
    "resources still in use at exit",
    "ObjectDB instances were leaked",
    "RID allocations of type",
)

# 仅由实际播放 OGG 音频的沙盒探针共用：遵循原生 queue_free -> tree_exited 生命周期，
# 并等待 Godot AudioServer 至少推进两次混音周期（上限 500ms）以释放已停止播放的 OGG 引用。
_SANDBOX_AUDIO_TEARDOWN_GDSCRIPT = r'''func _stop_audio(node: Node) -> void:
	if node is AudioStreamPlayer:
		(node as AudioStreamPlayer).stop()
		(node as AudioStreamPlayer).stream = null
	for c in node.get_children():
		if c is Node:
			_stop_audio(c as Node)


func _teardown_sandbox(main: Node, rt: GameRuntime) -> void:
	if rt != null and is_instance_valid(rt) and rt.audio != null and is_instance_valid(rt.audio):
		rt.audio.stop_bgm()
	_stop_audio(main)
	if is_instance_valid(main):
		main.queue_free()
		if main.is_inside_tree():
			await main.tree_exited
	var mix_cycles := 0
	var prev_since := AudioServer.get_time_since_last_mix()
	var t0 := Time.get_ticks_msec()
	var frames := 0
	while Time.get_ticks_msec() - t0 < 500:
		await process_frame
		frames += 1
		var cur_since := AudioServer.get_time_since_last_mix()
		if cur_since < prev_since:
			mix_cycles += 1
		prev_since = cur_since
		if mix_cycles >= 2 and frames >= 3:
			break
'''


_ITEM_CONFLICT = 'SCRIPT ERROR: Parse Error: Class "ItemResource" hides a global script class.'
_ITEM_SCRIPTS = ("res://scripts/local_item_resource.gd", "res://addons/starweave/authoring/public/item_resource.gd")
_BUNDLE_SCRIPT = "res://addons/starweave/authoring/public/content_bundle_resource.gd"


def _expected_item_diagnostic(line: str, following: str) -> bool:
    """场景 3b 仅放行同名类及内容束调用该类时的已知级联错误。"""
    if line == _ITEM_CONFLICT:
        return any(f"GDScript::reload ({path}:" in following for path in _ITEM_SCRIPTS)
    if line == 'SCRIPT ERROR: Parse Error: Cannot infer the type of "res" variable because the value doesn\'t have a set type.':
        return f"GDScript::reload ({_BUNDLE_SCRIPT}:" in following
    return any(
        line == f'ERROR: Failed to load script "{path}" with error "Parse error".'
        for path in (*_ITEM_SCRIPTS, _BUNDLE_SCRIPT)
    )


def _assert_godot_clean(
    label: str,
    proc: subprocess.CompletedProcess[str],
    required_marker: str | None = None,
    *,
    expect_item_conflict: bool = False,
) -> None:
    combined = f"{proc.stdout}\n{proc.stderr}"
    if proc.returncode != 0:
        raise RuntimeError(
            f"{label} 失败（退出码 {proc.returncode}）：\nSTDOUT:\n{proc.stdout[-2000:]}\nSTDERR:\n{proc.stderr[-2000:]}"
        )
    bad_lines: list[str] = []
    lines = combined.splitlines()
    for index, raw_line in enumerate(lines):
        line = raw_line.strip()
        if not line:
            continue
        if expect_item_conflict and _expected_item_diagnostic(line, lines[index + 1] if index + 1 < len(lines) else ""):
            continue
        if line.startswith(_FATAL_LINE_PREFIXES) or any(tok in line for tok in _FATAL_SUBSTRINGS):
            bad_lines.append(line)
        elif any(tok in line for tok in _EXIT_LEAK_SUBSTRINGS):
            bad_lines.append(line)
    if bad_lines:
        preview = "\n  ".join(bad_lines[:10])
        raise RuntimeError(f"{label} 输出包含真实 Godot 错误或退出资源占用诊断：\n  {preview}")
    if required_marker and required_marker not in combined:
        raise RuntimeError(f"{label} 缺少预期通过标记 {required_marker!r}：\n{combined[-1500:]}")


def _write_project_godot(proj_dir: Path, name: str, *, extra: str = "") -> None:
    proj_dir.mkdir(parents=True, exist_ok=True)
    content = f'config_version=5\n\n[application]\nconfig/name="{name}"\n'
    if extra:
        content += "\n" + extra.strip() + "\n"
    (proj_dir / "project.godot").write_text(content, encoding="utf-8", newline="\n")


def _extract_first_gdscript_block(md_path: Path) -> str:
    text = md_path.read_text(encoding="utf-8")
    m = _GDSCRIPT_FENCE_RE.search(text)
    if not m:
        raise RuntimeError(f"{md_path} 缺少可执行的 gdscript 启动示例块。")
    return m.group(1)


def _extract_section_gdscript_block(md_path: Path, anchor_marker: str) -> str:
    text = md_path.read_text(encoding="utf-8")
    idx = text.find(anchor_marker)
    if idx < 0:
        raise RuntimeError(f"{md_path} 缺少锚点标记：{anchor_marker}")
    m = _GDSCRIPT_FENCE_RE.search(text[idx:])
    if not m:
        raise RuntimeError(f"{md_path} 在 {anchor_marker} 后缺少可执行的 gdscript 代码块。")
    return m.group(1)


def _step_1_blank_direct_extract_and_readmes(
    tmp_root: Path,
    zip_path: Path,
    godot_bin: str,
    clean_env: dict[str, str],
) -> dict[str, object]:
    """场景 1：空白工程直接解压真实 ZIP，按中/英随包发行说明原样代码独立冷导入与启动（零插件启用）。"""
    proj = tmp_root / "s1_blank_direct"
    _write_project_godot(proj, "BlankDirectExtract")
    with zipfile.ZipFile(zip_path, "r") as zf:
        zf.extractall(proj)

    imp = _run([godot_bin, "--headless", "--import", "--path", str(proj)], env=clean_env, timeout=180)
    _assert_godot_clean("场景 1 空白工程冷导入", imp)

    # 原样提取 ZIP 内中文 README.md 与英文 README.en.md 的最小启动片段并实跑
    for tag, readme_rel in (("zh", "addons/starweave/README.md"), ("en", "addons/starweave/README.en.md")):
        snippet = _extract_first_gdscript_block(proj / readme_rel)
        (proj / f"readme_main_{tag}.gd").write_text(snippet, encoding="utf-8", newline="\n")
        driver = f'''extends SceneTree
const MAIN_SCRIPT := preload("res://readme_main_{tag}.gd")
func _initialize() -> void:
\tcall_deferred("_run")
func _run() -> void:
\tvar main := Node2D.new()
\tmain.set_script(MAIN_SCRIPT)
\troot.add_child(main)
\tawait process_frame
\tvar rt: GameRuntime = main.get("runtime") as GameRuntime
\tif rt == null or not rt.is_booted():
\t\tprinterr("[pkg-verify][FAIL] {tag} README 启动示例未能装配 GameRuntime")
\t\tquit(1)
\t\treturn
\tif rt.world_state == null or rt.exploration == null or rt.battle == null or rt.save_repository == null:
\t\tprinterr("[pkg-verify][FAIL] {tag} README 启动示例缺少默认子系统")
\t\tquit(1)
\t\treturn
\tmain.free()
\tprint("[pkg-verify][PASS] readme_{tag}_boot_ok")
\tquit(0)
'''
        (proj / f"run_readme_{tag}.gd").write_text(driver, encoding="utf-8", newline="\n")
        proc = _run(
            [godot_bin, "--headless", "--path", str(proj), "--script", f"res://run_readme_{tag}.gd"],
            env=clean_env,
            timeout=120,
        )
        _assert_godot_clean(f"场景 1 发行说明({tag})最小启动", proc, f"[pkg-verify][PASS] readme_{tag}_boot_ok")

    return {"ok": True, "zh_readme_boot": True, "en_readme_boot": True}


FIRST_ROOM_AND_UI_SCRIPT = r'''extends SceneTree

var _assertions: int = 0
var _failures: Array[String] = []


func _check(cond: bool, msg: String) -> void:
	_assertions += 1
	if not cond:
		_failures.append(msg)
		printerr("[pkg-verify][FAIL] ", msg)


func _build_first_room_scene() -> PackedScene:
	var room := Node2D.new()
	room.name = "FirstRoom"

	var floor_rect := ColorRect.new()
	floor_rect.name = "Floor"
	floor_rect.z_index = -10
	floor_rect.position = Vector2(0, 0)
	floor_rect.size = Vector2(480, 288)
	floor_rect.color = Color(0.18, 0.22, 0.28)
	room.add_child(floor_rect)
	floor_rect.owner = room

	var wall := StaticBody2D.new()
	wall.name = "NorthWall"
	wall.position = Vector2(240, 24)
	room.add_child(wall)
	wall.owner = room
	var wall_col := CollisionShape2D.new()
	wall_col.name = "CollisionShape2D"
	var wall_shape := RectangleShape2D.new()
	wall_shape.size = Vector2(480, 48)
	wall_col.shape = wall_shape
	wall.add_child(wall_col)
	wall_col.owner = room

	var entries := Node2D.new()
	entries.name = "Entries"
	room.add_child(entries)
	entries.owner = room
	var def_entry := Marker2D.new()
	def_entry.name = "default"
	def_entry.position = Vector2(240, 144)
	entries.add_child(def_entry)
	def_entry.owner = room

	var player := CharacterBody2D.new()
	player.name = "Player"
	room.add_child(player)
	player.owner = room
	var p_col := CollisionShape2D.new()
	p_col.name = "CollisionShape2D"
	var p_shape := RectangleShape2D.new()
	p_shape.size = Vector2(24, 24)
	p_col.shape = p_shape
	player.add_child(p_col)
	p_col.owner = room

	var packed := PackedScene.new()
	var perr := packed.pack(room)
	room.free()
	_check(perr == OK, "打包 FirstRoom 场景应成功")
	return packed


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var runtime_scene := load("res://addons/starweave/runtime/game_runtime.tscn") as PackedScene
	var dlg_box_scene := load("res://addons/starweave/ui/public/default_dialogue_box.tscn") as PackedScene
	var pause_scene := load("res://addons/starweave/ui/public/default_pause_save_menu.tscn") as PackedScene
	var battle_ui_scene := load("res://addons/starweave/ui/public/default_battle_overlay.tscn") as PackedScene
	_check(runtime_scene != null and dlg_box_scene != null and pause_scene != null and battle_ui_scene != null, "公开场景均可从安装后的插件包加载")

	var main := Node2D.new()
	root.add_child(main)
	var rt := runtime_scene.instantiate() as GameRuntime
	main.add_child(rt)

	var cfg := RuntimeBootConfig.new()
	cfg.enable_virtual_controls = true
	cfg.base_definitions = {
		"dialogues": {
			"base:hello": {
				"id": "base:hello",
				"nodes": {
					"start": {"speaker": "向导", "text": "欢迎来到第一间房间。", "next": "END"}
				},
			}
		}
	}
	_check(rt.boot(cfg) == OK, "启用默认虚拟控件的 GameRuntime.boot 应成功")
	_check(rt.virtual_controls != null, "默认虚拟控件节点应已装配")

	# 挂载可选默认 UI 组件并绑定
	var dlg_box := dlg_box_scene.instantiate() as DefaultDialogueBox
	var pause_menu := pause_scene.instantiate() as DefaultPauseSaveMenu
	var battle_ui := battle_ui_scene.instantiate() as DefaultBattleOverlay
	main.add_child(dlg_box)
	main.add_child(pause_menu)
	main.add_child(battle_ui)
	dlg_box.bind(rt.dialogue, rt.input, rt.focus)
	pause_menu.bind(rt.input, rt.focus)
	battle_ui.bind(rt.battle, rt.content_registry)

	# 1. 注册并进入第一间可探索房间，验证出生坐标、右移与北墙物理碰撞
	var first_room := _build_first_room_scene()
	_check(rt.exploration.register_map("first_room", first_room) == OK, "注册第一间房间应成功")
	_check(await rt.exploration.enter_map("first_room", "default") == OK, "进入第一间房间应成功")
	var active_room := rt.exploration.get_active_room()
	var player := active_room.get_node("Player") as CharacterBody2D
	_check(player.global_position.is_equal_approx(Vector2(240, 144)), "主角应出生于 Entries/default (240, 144)")

	# 推动虚拟摇杆右移（同步覆盖虚拟控件输入链路）
	rt.input.set_virtual_move_vector(Vector2(1.0, 0.0))
	for _i in range(25):
		await physics_frame
	rt.input.set_virtual_move_vector(Vector2.ZERO)
	_check(player.global_position.x > 260.0, "主角应向右移动（x=%.2f）" % player.global_position.x)

	# 持续上移直至撞到 NorthWall（壁底 y=48，主角半高 12 -> 理论阻挡 y=60）
	rt.input.set_virtual_move_vector(Vector2(0.0, -1.0))
	for _i in range(120):
		await physics_frame
	rt.input.set_virtual_move_vector(Vector2.ZERO)
	_check(player.global_position.y >= 59.5 and player.global_position.y <= 62.0, "主角应被北墙阻挡在 y≈60（实际 y=%.2f）" % player.global_position.y)

	# 2. 验证默认对话框、暂停菜单与默认战斗界面基础交互
	_check(rt.dialogue.start_dialogue("base:hello", "start") == OK, "开启默认对话应成功")
	await process_frame
	_check(dlg_box.visible, "默认对话框应自动显示")
	rt.input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
	rt.input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
	await process_frame
	_check(not rt.dialogue.is_active(), "确认后对话应正常结束")

	pause_menu.open_menu(true, "菜单状态校验")
	_check(pause_menu.is_open(), "默认暂停菜单应处于开启状态")
	pause_menu.close_menu()
	_check(not pause_menu.is_open(), "关闭默认暂停菜单应成功")

	# 触发一场最小战斗验证 DefaultBattleOverlay 正常显示与逃跑收尾
	var hero := CharacterRecord.create("hero", "Hero", 20, 20)
	hero.stats["atk"] = 5
	_check(rt.world_state.upsert_character(hero) == OK, "写入主角数据应成功")
	_check(rt.world_state.set_party_order(PackedStringArray(["hero"])) == OK, "设置队伍应成功")
	var req := BattleRequest.create("smoke_slime", [{"id": "slime", "display_name": "史莱姆", "max_hp": 10, "hp": 10, "atk": 2, "def": 0}])
	req.allow_flee = true
	_check(rt.gameplay_flow.start_encounter(req) == OK, "最小默认战斗启动应成功")
	await process_frame
	_check(battle_ui.visible, "默认战斗界面应在开战后自动显示")
	_check(rt.gameplay_flow.cancel_encounter() == OK, "取消测试战斗应成功")
	await process_frame
	_check(not battle_ui.visible, "战斗结束后默认战斗界面应自动隐藏")

	dlg_box.unbind()
	pause_menu.unbind()
	battle_ui.unbind()
	main.free()
	print("[pkg-verify][first_room_ui] assertions=%d failures=%d" % [_assertions, _failures.size()])
	quit(0 if _failures.is_empty() else 1)
'''


def _step_2_blank_manual_copy_first_room_ui(
    tmp_root: Path,
    zip_path: Path,
    godot_bin: str,
    clean_env: dict[str, str],
) -> dict[str, object]:
    """场景 2：手工复制 addons/starweave/ 安装，验证零插件启用下的首房碰撞、默认 UI 与虚拟控件。"""
    staging = tmp_root / "s2_staging"
    with zipfile.ZipFile(zip_path, "r") as zf:
        zf.extractall(staging)
    proj = tmp_root / "s2_blank_copy"
    _write_project_godot(proj, "BlankManualCopy")
    shutil.copytree(staging / "addons" / "starweave", proj / "addons" / "starweave")

    imp = _run([godot_bin, "--headless", "--import", "--path", str(proj)], env=clean_env, timeout=180)
    _assert_godot_clean("场景 2 手工复制空白工程冷导入", imp)

    (proj / "verify_first_room_ui.gd").write_text(FIRST_ROOM_AND_UI_SCRIPT, encoding="utf-8", newline="\n")
    proc = _run(
        [godot_bin, "--headless", "--path", str(proj), "--script", "res://verify_first_room_ui.gd"],
        env=clean_env,
        timeout=180,
    )
    _assert_godot_clean("场景 2 首房碰撞与默认 UI/虚拟控件", proc, "failures=0")
    summary = next((ln.strip() for ln in proc.stdout.splitlines() if "[pkg-verify][first_room_ui]" in ln), "")
    if not summary:
        raise RuntimeError("场景 2 缺少摘要行。")

    # 额外实跑本地中/英文快速开始指南 #first-room 段落的原样 main.gd 代码（验证指南与候选 ZIP 一致）
    (proj / "rooms").mkdir(parents=True, exist_ok=True)
    save_room_script = r'''extends SceneTree
func _initialize() -> void:
	call_deferred("_run")
func _run() -> void:
	var room := Node2D.new()
	room.name = "FirstRoom"
	var floor_rect := ColorRect.new()
	floor_rect.name = "Floor"
	floor_rect.z_index = -10
	floor_rect.size = Vector2(480, 288)
	floor_rect.color = Color(0.18, 0.22, 0.28)
	room.add_child(floor_rect)
	floor_rect.owner = room
	var wall := StaticBody2D.new()
	wall.name = "NorthWall"
	wall.position = Vector2(240, 24)
	room.add_child(wall)
	wall.owner = room
	var wc := CollisionShape2D.new()
	wc.name = "CollisionShape2D"
	var ws := RectangleShape2D.new()
	ws.size = Vector2(480, 48)
	wc.shape = ws
	wall.add_child(wc)
	wc.owner = room
	var entries := Node2D.new()
	entries.name = "Entries"
	room.add_child(entries)
	entries.owner = room
	var def_m := Marker2D.new()
	def_m.name = "default"
	def_m.position = Vector2(240, 144)
	entries.add_child(def_m)
	def_m.owner = room
	var player := CharacterBody2D.new()
	player.name = "Player"
	room.add_child(player)
	player.owner = room
	var pc := CollisionShape2D.new()
	pc.name = "CollisionShape2D"
	var ps := RectangleShape2D.new()
	ps.size = Vector2(24, 24)
	pc.shape = ps
	player.add_child(pc)
	pc.owner = room
	var packed := PackedScene.new()
	if packed.pack(room) != OK or ResourceSaver.save(packed, "res://rooms/first_room.tscn") != OK:
		printerr("[pkg-verify][FAIL] 保存 first_room.tscn 失败")
		room.free()
		quit(1)
		return
	room.free()
	print("[pkg-verify][PASS] first_room_saved")
	quit(0)
'''
    (proj / "make_first_room.gd").write_text(save_room_script, encoding="utf-8", newline="\n")
    mk_proc = _run(
        [godot_bin, "--headless", "--path", str(proj), "--script", "res://make_first_room.gd"],
        env=clean_env,
        timeout=120,
    )
    _assert_godot_clean("场景 2 生成指南首房场景", mk_proc, "[pkg-verify][PASS] first_room_saved")

    for tag, guide_rel in (
        ("zh", "docs/guide/getting-started.md"),
        ("en", "docs/guide/en/getting-started.md"),
    ):
        guide_code = _extract_section_gdscript_block(ROOT / guide_rel, '<a id="first-room"></a>')
        (proj / f"guide_first_room_{tag}.gd").write_text(guide_code, encoding="utf-8", newline="\n")
        driver = f'''extends SceneTree
const MAIN_SCRIPT := preload("res://guide_first_room_{tag}.gd")
func _initialize() -> void:
\tcall_deferred("_run")
func _run() -> void:
\tvar main := Node2D.new()
\tmain.set_script(MAIN_SCRIPT)
\troot.add_child(main)
\tfor _i in range(5):
\t\tawait physics_frame
\tvar rt: GameRuntime = main.get("runtime") as GameRuntime
\tif rt == null or not rt.is_booted() or rt.exploration.get_active_map_id() != "first_room":
\t\tprinterr("[pkg-verify][FAIL] 指南({tag})首房脚本未能进入 first_room")
\t\tquit(1)
\t\treturn
\tvar p := rt.exploration.get_active_room().get_node("Player") as CharacterBody2D
\tif not p.global_position.is_equal_approx(Vector2(240, 144)):
\t\tprinterr("[pkg-verify][FAIL] 指南({tag})首房出生点异常：", p.global_position)
\t\tquit(1)
\t\treturn
\trt.input.set_action_pressed(InputActionService.ACTION_MOVE_RIGHT, true)
\tfor _i in range(25):
\t\tawait physics_frame
\trt.input.set_action_pressed(InputActionService.ACTION_MOVE_RIGHT, false)
\tif p.global_position.x <= 260.0:
\t\tprinterr("[pkg-verify][FAIL] 指南({tag})首房右移失败：", p.global_position)
\t\tquit(1)
\t\treturn
\trt.input.set_action_pressed(InputActionService.ACTION_MOVE_UP, true)
\tfor _i in range(120):
\t\tawait physics_frame
\trt.input.set_action_pressed(InputActionService.ACTION_MOVE_UP, false)
\tif p.global_position.y < 59.5 or p.global_position.y > 62.0:
\t\tprinterr("[pkg-verify][FAIL] 指南({tag})首房北墙碰撞异常：", p.global_position)
\t\tquit(1)
\t\treturn
\tmain.free()
\tprint("[pkg-verify][PASS] guide_first_room_{tag}_ok")
\tquit(0)
'''
        (proj / f"run_guide_first_room_{tag}.gd").write_text(driver, encoding="utf-8", newline="\n")
        g_proc = _run(
            [godot_bin, "--headless", "--path", str(proj), "--script", f"res://run_guide_first_room_{tag}.gd"],
            env=clean_env,
            timeout=120,
        )
        _assert_godot_clean(
            f"场景 2 本地({tag})指南首房原样脚本实跑",
            g_proc,
            f"[pkg-verify][PASS] guide_first_room_{tag}_ok",
        )

    return {"ok": True, "summary": summary, "guide_first_room_zh": True, "guide_first_room_en": True}


def _step_3_existing_project_compat_and_conflict(
    tmp_root: Path,
    zip_path: Path,
    godot_bin: str,
    clean_env: dict[str, str],
) -> dict[str, object]:
    """场景 3：已有工程实际运行兼容性（3a 无冲突正常共存 + 3b 同名全局类真实冲突复现）。"""
    # --- 3a: 已有脚本、场景、全局类与其他插件的兼容工程 ---
    proj_ok = tmp_root / "s3a_existing_ok"
    _write_project_godot(proj_ok, "ExistingProjectOK")
    user_files = {
        "README.md": "# Existing User Game\nPreserved verbatim.\n",
        "README.en.md": "# Existing User Game EN\nPreserved verbatim.\n",
        "LICENSE": "User Proprietary or Custom License\n",
        "addons/other_plugin/plugin.cfg": '[plugin]\nname="OtherPlugin"\ndescription="d"\nauthor="u"\nversion="1.0.0"\nscript="other_helper.gd"\n',
        "addons/other_plugin/other_helper.gd": 'class_name ExistingOtherHelper\nextends RefCounted\nfunc ping() -> String:\n\treturn "other_ok"\n',
        "scripts/my_existing_item.gd": 'class_name MyExistingItem\nextends Resource\n@export var label: String = "relic"\nfunc describe() -> String:\n\treturn "item:" + label\n',
        "scenes/existing_main.gd": (
            'extends Node2D\n'
            'var item_text: String = ""\n'
            'var helper_text: String = ""\n'
            'func _ready() -> void:\n'
            '\tvar it := MyExistingItem.new()\n'
            '\titem_text = it.describe()\n'
            '\tvar h := ExistingOtherHelper.new()\n'
            '\thelper_text = h.ping()\n'
        ),
    }
    for rel, content in user_files.items():
        target = proj_ok / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content, encoding="utf-8", newline="\n")
    orig_bytes = {rel: (proj_ok / rel).read_bytes() for rel in user_files}
    orig_proj_godot = (proj_ok / "project.godot").read_bytes()

    with zipfile.ZipFile(zip_path, "r") as zf:
        zf.extractall(proj_ok)

    # 校验所有已有用户文件及 project.godot 在解压期零修改
    for rel, expected in orig_bytes.items():
        if (proj_ok / rel).read_bytes() != expected:
            raise RuntimeError(f"场景 3a 解压候选包意外覆盖已有文件：{rel}")
    if (proj_ok / "project.godot").read_bytes() != orig_proj_godot:
        raise RuntimeError("场景 3a 解压候选包意外修改了已有 project.godot")

    imp_ok = _run([godot_bin, "--headless", "--import", "--path", str(proj_ok)], env=clean_env, timeout=180)
    _assert_godot_clean("场景 3a 已有兼容工程导入", imp_ok)

    (proj_ok / "verify_existing_runtime.gd").write_text(
        r'''extends SceneTree
const EXISTING_MAIN := preload("res://scenes/existing_main.gd")
const RUNTIME_SCENE := preload("res://addons/starweave/runtime/game_runtime.tscn")
func _initialize() -> void:
	call_deferred("_run")
func _run() -> void:
	var host := Node2D.new()
	host.set_script(EXISTING_MAIN)
	root.add_child(host)
	await process_frame
	if String(host.get("item_text")) != "item:relic" or String(host.get("helper_text")) != "other_ok":
		printerr("[pkg-verify][FAIL] 已有工程自有脚本或第三方插件运行异常")
		quit(1)
		return
	var rt := RUNTIME_SCENE.instantiate() as GameRuntime
	host.add_child(rt)
	var cfg := RuntimeBootConfig.new()
	cfg.enable_virtual_controls = false
	if rt.boot(cfg) != OK or not rt.is_booted():
		printerr("[pkg-verify][FAIL] 已有工程中启动 GameRuntime 失败")
		quit(1)
		return
	host.free()
	print("[pkg-verify][PASS] existing_compat_runtime_ok")
	quit(0)
''',
        encoding="utf-8",
        newline="\n",
    )
    run_ok = _run(
        [godot_bin, "--headless", "--path", str(proj_ok), "--script", "res://verify_existing_runtime.gd"],
        env=clean_env,
        timeout=120,
    )
    _assert_godot_clean("场景 3a 已有工程与插件共同运行", run_ok, "[pkg-verify][PASS] existing_compat_runtime_ok")

    # --- 3b: 已有同名全局 class_name（ItemResource）工程冲突复现 ---
    proj_conflict = tmp_root / "s3b_existing_conflict"
    _write_project_godot(proj_conflict, "ExistingClassConflict")
    local_cls_path = proj_conflict / "scripts" / "local_item_resource.gd"
    local_cls_path.parent.mkdir(parents=True, exist_ok=True)
    local_cls_content = 'class_name ItemResource\nextends Resource\nfunc local_marker() -> String:\n\treturn "local_only"\n'
    local_cls_path.write_text(local_cls_content, encoding="utf-8", newline="\n")

    with zipfile.ZipFile(zip_path, "r") as zf:
        zf.extractall(proj_conflict)
    if local_cls_path.read_text(encoding="utf-8") != local_cls_content:
        raise RuntimeError("场景 3b 解压意外改写了本地脚本")

    imp_conflict = _run([godot_bin, "--headless", "--import", "--path", str(proj_conflict)], env=clean_env, timeout=180)
    _assert_godot_clean("场景 3b 同名类工程导入", imp_conflict, expect_item_conflict=True)
    (proj_conflict / "probe_conflict.gd").write_text(
        r'''extends SceneTree
func _initialize() -> void:
	call_deferred("_run")
func _run() -> void:
	var local_script := load("res://scripts/local_item_resource.gd") as GDScript
	var addon_script := load("res://addons/starweave/authoring/public/item_resource.gd") as GDScript
	var bundle_script := load("res://addons/starweave/authoring/public/content_bundle_resource.gd") as GDScript
	var local_ok := local_script != null and local_script.can_instantiate()
	var addon_ok := addon_script != null and addon_script.can_instantiate()
	var bundle_ok := bundle_script != null and bundle_script.can_instantiate()
	print("[pkg-verify][conflict_probe] local_ok=", local_ok, " addon_ok=", addon_ok, " bundle_ok=", bundle_ok)
	quit(0)
''',
        encoding="utf-8",
        newline="\n",
    )
    run_conflict = _run(
        [godot_bin, "--headless", "--path", str(proj_conflict), "--script", "res://probe_conflict.gd"],
        env=clean_env,
        timeout=120,
    )
    _assert_godot_clean("场景 3b 同名类冲突探针", run_conflict, _ITEM_CONFLICT, expect_item_conflict=True)
    conflict_line = next(
        (ln.strip() for ln in run_conflict.stdout.splitlines() if ln.strip().startswith("[pkg-verify][conflict_probe] ")),
        "",
    )
    if "local_ok=false" not in conflict_line and "addon_ok=false" not in conflict_line:
        raise RuntimeError(f"场景 3b 未观察到预期的全局类名冲突现象：{conflict_line}")

    return {
        "ok": True,
        "compatible_existing_project_ran": True,
        "existing_files_preserved": True,
        "classname_conflict_reproduced": True,
        "conflict_probe": conflict_line,
    }


def _step_4_old_plugin_directory_upgrade_behavior(
    tmp_root: Path,
    zip_path: Path,
    godot_bin: str,
    clean_env: dict[str, str],
) -> dict[str, object]:
    """场景 4：对照验证已有旧版 addons/starweave/ 目录的盲目合并残留风险与备份+清旧+完整替换流程。"""
    def _seed_old_project(proj: Path) -> None:
        _write_project_godot(proj, "OldPluginUpgrade")
        old_dir = proj / "addons" / "starweave"
        (old_dir / "engine").mkdir(parents=True, exist_ok=True)
        (old_dir / "plugin.cfg").write_text('[plugin]\nname="Starweave"\nversion="0.0.9"\nscript="plugin.gd"\n', encoding="utf-8")
        (old_dir / "engine" / "obsolete_v0.gd").write_text("class_name ObsoleteLegacyStub\nextends RefCounted\n", encoding="utf-8")
        (old_dir / "engine" / "obsolete_v0.gd.uid").write_text("uid://obsolete0\n", encoding="utf-8")
        (old_dir / "user_custom_patch.txt").write_text("custom edit by user\n", encoding="utf-8")

    # 4a. 盲目合并解压会残留旧脚本与用户自改文件（证实为何指南反对盲目覆盖）
    proj_merge = tmp_root / "s4a_blind_merge"
    _seed_old_project(proj_merge)
    with zipfile.ZipFile(zip_path, "r") as zf:
        zf.extractall(proj_merge)
    stale_left_behind = (
        (proj_merge / "addons/starweave/engine/obsolete_v0.gd").is_file()
        and (proj_merge / "addons/starweave/user_custom_patch.txt").is_file()
    )
    if not stale_left_behind:
        raise RuntimeError("场景 4a 未复现盲目合并解压的旧文件残留现象")

    # 4b. 按指南执行：备份旧目录 -> 彻底移除旧目录 -> 解压新包 -> 验证无残留且可导入启动 + 备份可恢复
    proj_clean = tmp_root / "s4b_clean_replace"
    _seed_old_project(proj_clean)
    backup_dir = tmp_root / "s4b_backup_addon"
    shutil.copytree(proj_clean / "addons" / "starweave", backup_dir)
    shutil.rmtree(proj_clean / "addons" / "starweave")
    with zipfile.ZipFile(zip_path, "r") as zf:
        zf.extractall(proj_clean)

    if (proj_clean / "addons/starweave/engine/obsolete_v0.gd").exists():
        raise RuntimeError("场景 4b 完整替换后仍残留旧脚本")
    if (proj_clean / "addons/starweave/user_custom_patch.txt").exists():
        raise RuntimeError("场景 4b 完整替换后仍残留旧自定义文件")
    if not (backup_dir / "user_custom_patch.txt").is_file():
        raise RuntimeError("场景 4b 备份目录缺少旧版用户修改文件")

    imp = _run([godot_bin, "--headless", "--import", "--path", str(proj_clean)], env=clean_env, timeout=180)
    _assert_godot_clean("场景 4b 完整替换升级后冷导入", imp)

    return {
        "ok": True,
        "blind_merge_stale_files_confirmed": True,
        "clean_replace_zero_stale_and_backup_intact": True,
    }


SANDBOX_PHASE1_SCRIPT = (
    r'''extends SceneTree

const MAIN_SCENE := preload("res://samples/sandbox/main.tscn")

var _assertions: int = 0
var _failures: Array[String] = []


func _check(cond: bool, msg: String) -> void:
	_assertions += 1
	if not cond:
		_failures.append(msg)
		printerr("[pkg-verify][FAIL] ", msg)


func _step_physics(n: int) -> void:
	for _i in range(n):
		await physics_frame


func _press_key(input_srv: InputActionService, keycode: Key) -> void:
	var ev := InputEventKey.new()
	ev.physical_keycode = keycode
	ev.keycode = keycode
	ev.pressed = true
	input_srv.feed_input_event(ev)
	var up := InputEventKey.new()
	up.physical_keycode = keycode
	up.keycode = keycode
	up.pressed = false
	input_srv.feed_input_event(up)


'''
    + _SANDBOX_AUDIO_TEARDOWN_GDSCRIPT
    + r'''

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var save_dir := OS.get_environment("PKG_SANDBOX_SAVE_DIR")
	var main := MAIN_SCENE.instantiate()
	main.set("save_dir_override", save_dir)
	main.set("disable_player_packs", true)
	root.add_child(main)
	await _step_physics(3)

	var rt: GameRuntime = main.get("runtime") as GameRuntime
	_check(rt != null and rt.is_booted(), "移植沙盒 GameRuntime 启动应成功")

	# 开始新游戏 -> 雾灯村
	_press_key(rt.input, KEY_Z)
	await _step_physics(5)
	_check(rt.exploration.get_active_map_id() == "base:village", "初始地图应为 base:village")

	# 拾取补给箱 + 与向导对话解锁洞穴
	var v_room := rt.exploration.get_active_room()
	var v_player := v_room.get_node("Player") as CharacterBody2D
	v_player.position = v_room.get_node("SupplyCrate").position + Vector2(0, -14)
	await _step_physics(2)
	_press_key(rt.input, KEY_Z)
	await _step_physics(2)
	_check(rt.world_state.get_item_count("base:herb") == 2, "拾取补给箱后应得 2 药草")

	v_player.position = v_room.get_node("VillageGuide").position + Vector2(0, 14)
	var up_ev := InputEventKey.new()
	up_ev.physical_keycode = KEY_UP
	up_ev.keycode = KEY_UP
	up_ev.pressed = true
	rt.input.feed_input_event(up_ev)
	await _step_physics(2)
	var up_rel := InputEventKey.new()
	up_rel.physical_keycode = KEY_UP
	up_rel.keycode = KEY_UP
	up_rel.pressed = false
	rt.input.feed_input_event(up_rel)
	_press_key(rt.input, KEY_Z)
	await _step_physics(2)
	_check(rt.dialogue.is_active(), "向导对话应已开启")
	_press_key(rt.input, KEY_Z)
	await _step_physics(2)
	_press_key(rt.input, KEY_Z)
	await _step_physics(2)
	_check(not rt.dialogue.is_active(), "对话应正常结束")
	_check(rt.quest_runner.get_stage("base:cavern_survey") == "investigating", "任务应推进至 investigating")

	# 进入横版矿洞
	v_player.position = v_room.get_node("CavernPortal").position
	for _i in range(40):
		await _step_physics(1)
		if rt.exploration.get_active_map_id() == "base:cavern":
			break
	_check(rt.exploration.get_active_map_id() == "base:cavern", "应成功切入横版回声矿洞")

	# 触发蝙蝠弹幕战 -> 键盘 ACT 安抚 -> 弹幕阶段 -> MERCY 饶恕并统一结算
	var c_room := rt.exploration.get_active_room()
	var c_player := c_room.get_node("Player") as CharacterBody2D
	c_player.position = c_room.get_node("BatZone").position
	await _step_physics(5)
	_check(rt.battle.is_battle_active(), "进入 BatZone 应触发弹幕战斗")
	var bat_sess := rt.battle.get_active_session() as BulletTurnBattleSession
	_check(bat_sess != null, "蝙蝠战应使用默认弹幕模式")
	_press_key(rt.input, KEY_RIGHT) # ACT
	_press_key(rt.input, KEY_Z)     # 子菜单
	_press_key(rt.input, KEY_Z)     # 安抚
	_press_key(rt.input, KEY_Z)     # 跳过敌人对白进入弹幕阶段
	for _k in range(45):
		rt.battle.step_physics(0.05)
	_press_key(rt.input, KEY_RIGHT)
	_press_key(rt.input, KEY_RIGHT) # MERCY
	_press_key(rt.input, KEY_Z)
	_press_key(rt.input, KEY_Z)     # SPARE
	await _step_physics(4)
	_check(not rt.battle.is_battle_active(), "蝙蝠战应顺利结束并统一结算")
	_check(rt.world_state.get_item_count("currency:gold") == 8, "饶恕蝙蝠后应结算 8 金币")

	# 存档以供下一独立进程读档复核
	_check(rt.exploration.sync_active_location() == OK, "存档前位置同步应成功")
	var save_res := rt.save_repository.save_slot("slot_1", rt.world_state, rt.quest_runner, rt.content_registry)
	_check(save_res.ok, "移植沙盒写入 slot_1 应成功")

	await _teardown_sandbox(main, rt)
	print("[pkg-verify][sandbox_p1] assertions=%d failures=%d" % [_assertions, _failures.size()])
	quit(0 if _failures.is_empty() else 1)
'''
)

SANDBOX_PHASE2_SCRIPT = (
    r'''extends SceneTree

const MAIN_SCENE := preload("res://samples/sandbox/main.tscn")

var _assertions: int = 0
var _failures: Array[String] = []


func _check(cond: bool, msg: String) -> void:
	_assertions += 1
	if not cond:
		_failures.append(msg)
		printerr("[pkg-verify][FAIL] ", msg)


'''
    + _SANDBOX_AUDIO_TEARDOWN_GDSCRIPT
    + r'''

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var save_dir := OS.get_environment("PKG_SANDBOX_SAVE_DIR")
	var main := MAIN_SCENE.instantiate()
	main.set("save_dir_override", save_dir)
	main.set("disable_player_packs", true)
	root.add_child(main)
	for _i in range(3):
		await physics_frame

	var rt: GameRuntime = main.get("runtime") as GameRuntime
	_check(rt != null and rt.is_booted(), "新进程移植沙盒启动应成功")
	_check(rt.save_repository.has_slot("slot_1"), "新进程应检测到上一进程写入的 slot_1")
	var load_res := rt.save_repository.load_slot("slot_1", rt.world_state, rt.quest_runner, rt.content_registry)
	_check(load_res.ok, "新进程读档 slot_1 应成功")
	_check(rt.world_state.get_location().map_id == "base:cavern", "跨进程读档应恢复地图 base:cavern")
	_check(rt.quest_runner.get_stage("base:cavern_survey") == "investigating", "跨进程读档应恢复任务阶段 investigating")
	_check(rt.world_state.get_item_count("base:herb") == 3, "跨进程读档应恢复 3 份药草")
	_check(rt.world_state.get_item_count("currency:gold") > 0, "跨进程读档应恢复战后金币")

	await _teardown_sandbox(main, rt)
	print("[pkg-verify][sandbox_p2] assertions=%d failures=%d" % [_assertions, _failures.size()])
	quit(0 if _failures.is_empty() else 1)
'''
)


def _step_5_transplanted_sandbox(
    tmp_root: Path,
    zip_path: Path,
    godot_bin: str,
    clean_env: dict[str, str],
) -> tuple[dict[str, object], Path]:
    """场景 5：将中性沙盒独立移植至仅安装真实候选 ZIP 的仓外工程，跑通探索/对话/战斗与跨进程存读档。"""
    proj = tmp_root / "s5_transplanted_sandbox"
    _write_project_godot(
        proj,
        "TransplantedSandbox",
        extra=(
            "[display]\n"
            "window/size/viewport_width=640\n"
            "window/size/viewport_height=360\n"
            'window/stretch/mode="canvas_items"\n'
            'window/stretch/aspect="expand"\n'
            "[rendering]\n"
            'renderer/rendering_method="gl_compatibility"\n'
        ),
    )
    with zipfile.ZipFile(zip_path, "r") as zf:
        zf.extractall(proj)
    shutil.copytree(ROOT / "samples" / "sandbox", proj / "samples" / "sandbox")

    imp = _run([godot_bin, "--headless", "--import", "--path", str(proj)], env=clean_env, timeout=180)
    _assert_godot_clean("场景 5 移植沙盒冷导入", imp)

    save_dir = tmp_root / "s5_sandbox_saves"
    save_dir.mkdir(parents=True, exist_ok=True)
    sb_env = clean_env.copy()
    sb_env["PKG_SANDBOX_SAVE_DIR"] = str(save_dir)

    (proj / "run_sb_p1.gd").write_text(SANDBOX_PHASE1_SCRIPT, encoding="utf-8", newline="\n")
    (proj / "run_sb_p2.gd").write_text(SANDBOX_PHASE2_SCRIPT, encoding="utf-8", newline="\n")

    p1 = _run([godot_bin, "--headless", "--path", str(proj), "--script", "res://run_sb_p1.gd"], env=sb_env, timeout=180)
    _assert_godot_clean("场景 5 移植沙盒进程 1（探索+对话+战斗+存盘）", p1, "failures=0")
    p2 = _run([godot_bin, "--headless", "--path", str(proj), "--script", "res://run_sb_p2.gd"], env=sb_env, timeout=180)
    _assert_godot_clean("场景 5 移植沙盒进程 2（跨进程读档恢复）", p2, "failures=0")

    s1 = next((ln.strip() for ln in p1.stdout.splitlines() if "[pkg-verify][sandbox_p1]" in ln), "")
    s2 = next((ln.strip() for ln in p2.stdout.splitlines() if "[pkg-verify][sandbox_p2]" in ln), "")
    if not s1 or not s2:
        raise RuntimeError("场景 5 缺少阶段摘要行。")
    return {"ok": True, "phase1": s1, "phase2": s2}, proj


def _step_6_gui_editor_and_visible_window(
    tmp_root: Path,
    zip_path: Path,
    sandbox_proj: Path,
    godot_bin: str,
    clean_env: dict[str, str],
) -> dict[str, object]:
    """场景 6：真实图形编辑器（xvfb-run OpenGL3）验证原生 ZIP 安装器、插件启停工作台与可见沙盒窗口。"""
    xvfb_bin = shutil.which("xvfb-run")
    if not xvfb_bin:
        raise RuntimeError("启用 --gui-editor 时未找到 xvfb-run。")

    # 6a. 在真实 Godot 4.8 图形编辑器中用内置 EditorAssetInstaller 安装真实候选 ZIP
    proj_gui = tmp_root / "s6_gui_install"
    _write_project_godot(
        proj_gui,
        "GuiInstallerTest",
        extra='[editor_plugins]\nenabled=PackedStringArray("res://addons/_probe/plugin.cfg")\n',
    )
    (proj_gui / "README.md").write_text("# Existing GUI Project README\n", encoding="utf-8", newline="\n")
    (proj_gui / "LICENSE").write_text("Existing GUI Project License\n", encoding="utf-8", newline="\n")
    (proj_gui / "addons" / "other_plugin").mkdir(parents=True, exist_ok=True)
    (proj_gui / "addons" / "other_plugin" / "plugin.cfg").write_text('[plugin]\nname="Other"\n', encoding="utf-8")

    probe_dir = proj_gui / "addons" / "_probe"
    probe_dir.mkdir(parents=True, exist_ok=True)
    (probe_dir / "plugin.cfg").write_text(
        '[plugin]\nname="Probe"\ndescription="p"\nauthor="t"\nversion="0.1"\nscript="plugin.gd"\n',
        encoding="utf-8",
    )
    zip_json_literal = json.dumps(str(zip_path.resolve()).replace("\\", "/"))
    (probe_dir / "plugin.gd").write_text(
        f'''@tool
extends EditorPlugin

func _find_class(n: Node, cls: String) -> Node:
\tif n.get_class() == cls:
\t\treturn n
\tfor c in n.get_children(true):
\t\tvar r := _find_class(c, cls)
\t\tif r != null:
\t\t\treturn r
\treturn null

func _find_checkbox(n: Node) -> CheckBox:
\tif n is CheckBox:
\t\treturn n as CheckBox
\tfor c in n.get_children(true):
\t\tvar r := _find_checkbox(c)
\t\tif r != null:
\t\t\treturn r
\treturn null

func _collect_labels(n: Node, out: Array[String]) -> void:
\tif n is Label and not (n as Label).text.is_empty():
\t\tout.append((n as Label).text)
\tfor c in n.get_children(true):
\t\t_collect_labels(c, out)

func _enter_tree() -> void:
\tcall_deferred("_run_install")

func _run_install() -> void:
\twhile EditorInterface.get_resource_filesystem().is_scanning():
\t\tawait get_tree().process_frame
\tawait get_tree().create_timer(2.0).timeout
\tvar lib := _find_class(get_tree().root, "EditorAssetLibrary")
\tif lib == null:
\t\tprinterr("[pkg-verify][FAIL] 未找到 EditorAssetLibrary")
\t\tget_tree().quit(1)
\t\treturn
\tvar fd := _find_class(lib, "EditorFileDialog")
\tif fd == null:
\t\tprinterr("[pkg-verify][FAIL] 未找到 EditorFileDialog")
\t\tget_tree().quit(1)
\t\treturn
\tfd.emit_signal("file_selected", {zip_json_literal})
\tawait get_tree().process_frame
\tawait get_tree().process_frame
\tvar inst := _find_class(lib, "EditorAssetInstaller")
\tif inst == null:
\t\tprinterr("[pkg-verify][FAIL] 打开真实候选 ZIP 后未出现 EditorAssetInstaller")
\t\tget_tree().quit(1)
\t\treturn
\tvar cb := _find_checkbox(inst)
\tvar labels: Array[String] = []
\t_collect_labels(inst, labels)
\tvar joined := " | ".join(labels)
\tif cb == null or cb.button_pressed:
\t\tprinterr("[pkg-verify][FAIL] Ignore Asset Root 默认应为未勾选")
\t\tget_tree().quit(1)
\t\treturn
\tif not joined.contains("No files conflict with your project"):
\t\tprinterr("[pkg-verify][FAIL] 安装预览存在意外冲突：", joined)
\t\tget_tree().quit(1)
\t\treturn
\t# 触发原生安装确认并等待安装落地
\tif inst is ConfirmationDialog:
\t\tvar ok_btn := (inst as ConfirmationDialog).get_ok_button()
\t\tif ok_btn != null:
\t\t\tok_btn.emit_signal("pressed")
\tfor _i in range(20):
\t\tawait get_tree().process_frame
\t\tif FileAccess.file_exists("res://addons/starweave/plugin.cfg"):
\t\t\tbreak
\tif not FileAccess.file_exists("res://addons/starweave/plugin.cfg"):
\t\tprinterr("[pkg-verify][FAIL] EditorAssetInstaller 安装后未在 res://addons/starweave/ 落位")
\t\tget_tree().quit(1)
\t\treturn
\t# 等待编辑器安装后触发的文件系统后台扫描自然结束，避免直接 quit 截断上游扫描线程
\tvar scan_wait_t0 := Time.get_ticks_msec()
\tawait get_tree().process_frame
\twhile EditorInterface.get_resource_filesystem().is_scanning() and Time.get_ticks_msec() - scan_wait_t0 < 15000:
\t\tawait get_tree().process_frame
\tawait get_tree().process_frame
\tif EditorInterface.get_resource_filesystem().is_scanning():
\t\tprinterr("[pkg-verify][FAIL] 安装后编辑器文件系统扫描未在 15 秒内结束")
\t\tget_tree().quit(1)
\t\treturn
\tprint("[pkg-verify][PASS] gui_asset_installer_ok")
\tget_tree().quit(0)
''',
        encoding="utf-8",
        newline="\n",
    )
    gui_inst = _run(
        [xvfb_bin, "-a", godot_bin, "--editor", "--path", str(proj_gui), "--rendering-driver", "opengl3"],
        env=clean_env,
        timeout=90,
    )
    _assert_godot_clean("场景 6a 真实图形安装器安装候选 ZIP", gui_inst, "[pkg-verify][PASS] gui_asset_installer_ok")

    # 校验图形安装落位完整性且未覆写已有文件、无额外嵌套
    if (proj_gui / "README.md").read_text(encoding="utf-8") != "# Existing GUI Project README\n":
        raise RuntimeError("场景 6a 图形安装器覆盖了已有 README.md")
    if (proj_gui / "LICENSE").read_text(encoding="utf-8") != "Existing GUI Project License\n":
        raise RuntimeError("场景 6a 图形安装器覆盖了已有 LICENSE")
    if (proj_gui / "addons" / "other_plugin" / "plugin.cfg").read_text(encoding="utf-8") != '[plugin]\nname="Other"\n':
        raise RuntimeError("场景 6a 图形安装器覆盖了已有其他插件 plugin.cfg")
    if not (proj_gui / "addons" / "starweave" / "README.md").is_file() or not (proj_gui / "addons" / "starweave" / "LICENSE").is_file():
        raise RuntimeError("场景 6a 图形安装器缺少随包发行说明或 LICENSE")
    if (proj_gui / "addons" / "starweave" / "addons").exists():
        raise RuntimeError("场景 6a 图形安装器产生了双层嵌套目录")
    with zipfile.ZipFile(zip_path, "r") as zf:
        expected_files = [i.filename for i in zf.infolist() if not i.is_dir()]
    missing_installed = [rel for rel in expected_files if not (proj_gui / rel).is_file()]
    if missing_installed:
        raise RuntimeError(f"场景 6a 图形安装器漏装文件（{len(missing_installed)} 个）：{missing_installed[:5]}")

    # 6a 完成后、启用编辑器插件前，确认 project.godot 未被解压安装修改（仅含探针插件），并完成一次冷导入注册全局类
    proj_godot_before_enable = (proj_gui / "project.godot").read_text(encoding="utf-8")
    if "res://addons/starweave/plugin.cfg" in proj_godot_before_enable:
        raise RuntimeError("场景 6a 仅安装 ZIP 不应自动修改 project.godot 启用插件")
    imp_gui = _run([godot_bin, "--headless", "--import", "--path", str(proj_gui)], env=clean_env, timeout=180)
    _assert_godot_clean("场景 6a 图形安装后项目冷导入", imp_gui)

    # 预先在无头进程内生成一份标准 PackProjectResource（含 ActionCallResource），避免 @tool PlaceHolderScriptInstance 差异
    (proj_gui / "seed_verify_pack.gd").write_text(
        r'''extends SceneTree
func _initialize() -> void:
	call_deferred("_run")
func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://verify_pack"))
	var pack_proj := PackProjectResource.new()
	pack_proj.pack_id = "demo_pack"
	pack_proj.version = "0.1.0"
	var bundle := ContentBundleResource.new()
	var q := QuestResource.new()
	q.id = "demo_pack:q1"
	q.initial_stage = "start"
	q.stages = PackedStringArray(["start", "done"])
	var rule := QuestRuleResource.new()
	rule.rule_id = "r1"
	rule.from_stage = "start"
	rule.event_id = "demo_pack:ev1"
	rule.to_stage = "done"
	var pack_act := ActionCallResource.new()
	pack_act.kind = ActionCallResource.Kind.SET_FLAG
	pack_act.flag_id = "demo_pack:done"
	rule.actions.append(pack_act)
	q.rules.append(rule)
	bundle.quests.append(q)
	pack_proj.content_bundle = bundle
	if ResourceSaver.save(pack_proj, "res://verify_pack/pack.tres") != OK:
		printerr("[pkg-verify][FAIL] 生成临时包工程失败")
		quit(1)
		return
	print("[pkg-verify][PASS] seed_verify_pack_ok")
	quit(0)
''',
        encoding="utf-8",
        newline="\n",
    )
    seed_proc = _run(
        [godot_bin, "--headless", "--path", str(proj_gui), "--script", "res://seed_verify_pack.gd"],
        env=clean_env,
        timeout=60,
    )
    _assert_godot_clean("场景 6b 生成临时包工程", seed_proc, "[pkg-verify][PASS] seed_verify_pack_ok")

    # 6b. 同一工程中通过真实图形编辑器启用 -> 校验 project.godot 正常更新、工作台 Dock、
    #     ActionCallResource 检查器辅助（负例忽略游离资源 + 正例挂载包内资源）-> 禁用清理 -> 重启用幂等
    (probe_dir / "plugin.gd").write_text(
        r'''@tool
extends EditorPlugin

func _find_by_name(n: Node, target_name: String) -> Node:
	if String(n.name) == target_name:
		return n
	for c in n.get_children(true):
		var r := _find_by_name(c, target_name)
		if r != null:
			return r
	return null

func _has_action_param_helper(n: Node) -> bool:
	var scr: Variant = n.get_script()
	if scr is Script and String((scr as Script).resource_path).ends_with("workbench_action_params.gd"):
		return true
	for c in n.get_children(true):
		if _has_action_param_helper(c):
			return true
	return false

func _enter_tree() -> void:
	call_deferred("_run_toggle")

func _run_toggle() -> void:
	while EditorInterface.get_resource_filesystem().is_scanning():
		await get_tree().process_frame
	await get_tree().create_timer(2.0).timeout
	# 1. 启用 Starweave 插件（触发正常 project.godot [editor_plugins] 更新并持久化）
	EditorInterface.set_plugin_enabled("starweave", true)
	await get_tree().process_frame
	await get_tree().process_frame
	if not EditorInterface.is_plugin_enabled("starweave"):
		printerr("[pkg-verify][FAIL] 启用 starweave 编辑器插件失败")
		get_tree().quit(1)
		return
	var enabled_plugins: PackedStringArray = PackedStringArray(ProjectSettings.get_setting("editor_plugins/enabled", PackedStringArray()))
	if not enabled_plugins.has("res://addons/starweave/plugin.cfg"):
		printerr("[pkg-verify][FAIL] ProjectSettings editor_plugins/enabled 缺少 starweave plugin.cfg")
		get_tree().quit(1)
		return
	ProjectSettings.save()
	var proj_cfg_after_enable := FileAccess.get_file_as_string("res://project.godot")
	if not proj_cfg_after_enable.contains("res://addons/starweave/plugin.cfg"):
		printerr("[pkg-verify][FAIL] 保存项目设置后 project.godot 应记录 starweave plugin.cfg")
		get_tree().quit(1)
		return
	var dock1 := _find_by_name(get_tree().root, "PackWorkbenchDock")
	if dock1 == null or dock1.get_child_count() == 0:
		printerr("[pkg-verify][FAIL] 启用插件后未挂载 PackWorkbenchDock")
		get_tree().quit(1)
		return
	var panel := dock1.get_child(0)
	var insp := EditorInterface.get_inspector()
	if insp == null:
		printerr("[pkg-verify][FAIL] 未取得 EditorInspector")
		get_tree().quit(1)
		return

	# 2. 负例：游离 ActionCallResource 不属于当前打开包，检查器助手不应误挂载
	var detached_act := ActionCallResource.new()
	EditorInterface.inspect_object(detached_act)
	await get_tree().process_frame
	await get_tree().process_frame
	if _has_action_param_helper(insp):
		printerr("[pkg-verify][FAIL] 游离 ActionCallResource 不应触发内容包动作检查器助手")
		get_tree().quit(1)
		return

	# 3. 正例：打开已保存的包工程并选中包内 ActionCallResource，验证检查器助手实际挂载
	var open_res: Dictionary = panel.call("open_project_file", "res://verify_pack/pack.tres")
	if not bool(open_res.get("ok", false)):
		printerr("[pkg-verify][FAIL] 工作台打开临时包工程失败：", open_res)
		get_tree().quit(1)
		return
	var loaded_proj: Resource = panel.get("state").get("project_resource") as Resource
	var loaded_bundle: Resource = loaded_proj.get("content_bundle") as Resource
	var loaded_act: Resource = loaded_bundle.get("quests")[0].get("rules")[0].get("actions")[0] as Resource
	EditorInterface.inspect_object(loaded_act)
	await get_tree().process_frame
	await get_tree().process_frame
	if not _has_action_param_helper(insp):
		printerr("[pkg-verify][FAIL] 选中当前内容包内 ActionCallResource 后检查器未挂载动作参数助手")
		get_tree().quit(1)
		return

	# 4. 禁用插件并验证工作台 Dock 与检查器助手干净卸载
	EditorInterface.set_plugin_enabled("starweave", false)
	await get_tree().process_frame
	await get_tree().process_frame
	if EditorInterface.is_plugin_enabled("starweave"):
		printerr("[pkg-verify][FAIL] 禁用 starweave 编辑器插件失败")
		get_tree().quit(1)
		return
	var dock_after_disable := _find_by_name(get_tree().root, "PackWorkbenchDock")
	if dock_after_disable != null:
		printerr("[pkg-verify][FAIL] 禁用插件后残留 PackWorkbenchDock")
		get_tree().quit(1)
		return
	if _has_action_param_helper(insp):
		printerr("[pkg-verify][FAIL] 禁用插件后检查器残留动作参数助手")
		get_tree().quit(1)
		return

	# 5. 重新启用插件验证幂等性，再禁用清理
	EditorInterface.set_plugin_enabled("starweave", true)
	await get_tree().process_frame
	await get_tree().process_frame
	var dock2 := _find_by_name(get_tree().root, "PackWorkbenchDock")
	if dock2 == null:
		printerr("[pkg-verify][FAIL] 重新启用插件后未重新挂载 PackWorkbenchDock")
		get_tree().quit(1)
		return
	EditorInterface.set_plugin_enabled("starweave", false)
	await get_tree().process_frame
	print("[pkg-verify][PASS] gui_plugin_lifecycle_ok")
	get_tree().quit(0)
''',
        encoding="utf-8",
        newline="\n",
    )
    gui_toggle = _run(
        [xvfb_bin, "-a", godot_bin, "--editor", "--path", str(proj_gui), "--rendering-driver", "opengl3"],
        env=clean_env,
        timeout=90,
    )
    _assert_godot_clean("场景 6b 图形编辑器插件启用/工作台/动作检查器/禁用/重启用", gui_toggle, "[pkg-verify][PASS] gui_plugin_lifecycle_ok")

    # 6c. 真实可见 OpenGL3 窗口运行移植沙盒若干帧，确认渲染正常、非空像素、无缺失资源
    win_save_dir = tmp_root / "s6c_window_saves"
    win_save_dir.mkdir(parents=True, exist_ok=True)
    win_env = clean_env.copy()
    win_env["PKG_SANDBOX_SAVE_DIR"] = str(win_save_dir)
    (sandbox_proj / "verify_visible_window.gd").write_text(
        r'''extends SceneTree
const MAIN_SCENE := preload("res://samples/sandbox/main.tscn")
'''
        + _SANDBOX_AUDIO_TEARDOWN_GDSCRIPT
        + r'''
func _initialize() -> void:
	call_deferred("_run")
func _run() -> void:
	var main := MAIN_SCENE.instantiate()
	main.set("save_dir_override", OS.get_environment("PKG_SANDBOX_SAVE_DIR"))
	main.set("disable_player_packs", true)
	root.add_child(main)
	for _i in range(10):
		await process_frame
	var rt: GameRuntime = main.get("runtime") as GameRuntime
	if rt == null or not rt.is_booted():
		printerr("[pkg-verify][FAIL] 可见图形窗口下沙盒未能启动")
		await _teardown_sandbox(main, rt)
		quit(1)
		return
	var ev := InputEventKey.new()
	ev.physical_keycode = KEY_Z
	ev.keycode = KEY_Z
	ev.pressed = true
	rt.input.feed_input_event(ev)
	var up := InputEventKey.new()
	up.physical_keycode = KEY_Z
	up.keycode = KEY_Z
	up.pressed = false
	rt.input.feed_input_event(up)
	for _i in range(12):
		await process_frame
	if rt.exploration.get_active_map_id() != "base:village":
		printerr("[pkg-verify][FAIL] 可见图形窗口下未能进入雾灯村")
		await _teardown_sandbox(main, rt)
		quit(1)
		return
	await RenderingServer.frame_post_draw
	var tex := root.get_texture()
	var img := tex.get_image() if tex != null else null
	if img == null or img.get_width() <= 0 or img.get_height() <= 0:
		printerr("[pkg-verify][FAIL] 可见图形窗口未能取得有效渲染帧")
		await _teardown_sandbox(main, rt)
		quit(1)
		return
	var distinct_colors := {}
	var step_x := maxi(1, img.get_width() / 16)
	var step_y := maxi(1, img.get_height() / 16)
	for y in range(0, img.get_height(), step_y):
		for x in range(0, img.get_width(), step_x):
			distinct_colors[img.get_pixel(x, y).to_html()] = true
	if distinct_colors.size() < 2:
		printerr("[pkg-verify][FAIL] 可见图形窗口渲染帧为单一纯色，疑似未正常渲染")
		await _teardown_sandbox(main, rt)
		quit(1)
		return
	print("[pkg-verify][PASS] gui_visible_window_ok size=%dx%d colors=%d" % [img.get_width(), img.get_height(), distinct_colors.size()])
	await _teardown_sandbox(main, rt)
	quit(0)
''',
        encoding="utf-8",
        newline="\n",
    )
    gui_win = _run(
        [
            xvfb_bin,
            "-a",
            godot_bin,
            "--path",
            str(sandbox_proj),
            "--rendering-driver",
            "opengl3",
            "--script",
            "res://verify_visible_window.gd",
        ],
        env=win_env,
        timeout=90,
    )
    _assert_godot_clean("场景 6c 可见 OpenGL3 窗口运行移植沙盒", gui_win, "[pkg-verify][PASS] gui_visible_window_ok")
    win_line = next((ln.strip() for ln in gui_win.stdout.splitlines() if "gui_visible_window_ok" in ln), "")
    return {
        "ok": True,
        "installed_file_count": len(expected_files),
        "asset_installer": True,
        "project_godot_untouched_on_extract_updated_on_enable": True,
        "action_inspector_negative_and_positive_verified": True,
        "plugin_enable_disable_reenable": True,
        "visible_window": win_line,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="基于真实候选发布包 ZIP 的干净与已有工程交付验证脚本（P2）")
    parser.add_argument("--zip", type=Path, default=None, dest="zip_path", help="已生成的候选发布包 ZIP 路径（省略则先构建至 dist/）")
    parser.add_argument("--sha256", type=Path, default=None, dest="sha256_path", help="伴随 .sha256 校验文件路径")
    parser.add_argument("--godot-bin", default=None, help="显式指定 Godot 4.8 可执行文件路径")
    parser.add_argument("--skip-source-check", action="store_true", help="仅做独立归档校验，跳过源码一致性比对")
    parser.add_argument("--gui-editor", action="store_true", help="启用 xvfb-run OpenGL3 真实图形编辑器与可见窗口验证")
    parser.add_argument(
        "--check-no-rust-no-node-gate",
        action="store_true",
        help="额外在同时清除 Rust 与 Node.js 的隔离 PATH 下执行全量三层门禁 tools/check_all.py",
    )
    parser.add_argument("--json", action="store_true", dest="as_json", help="输出 JSON 格式结果")
    args = parser.parse_args(argv)

    t0 = time.monotonic()
    report: dict[str, object] = {"ok": False, "steps": {}}

    try:
        godot_bin = _resolve_godot_bin(args.godot_bin)
        ver_proc = _run([godot_bin, "--version"], timeout=30)
        godot_ver = (ver_proc.stdout or ver_proc.stderr).strip()
        if ver_proc.returncode != 0 or not godot_ver.startswith("4.8."):
            raise RuntimeError(f"Godot 版本不符合 4.8 基线：{godot_ver}")

        if args.zip_path is None:
            built = pkg.build_release_package(ROOT, ROOT / "dist")
            zip_path = Path(str(built["zip_path"]))
            sha_path = Path(str(built["sha256_path"]))
        else:
            zip_path = args.zip_path.resolve()
            # Fail-Closed：无论是否显式传 --sha256，均强制要求伴随 SHA-256 校验文件存在并通过核验
            sha_path = args.sha256_path.resolve() if args.sha256_path is not None else Path(f"{zip_path}.sha256")

        if args.skip_source_check:
            arch_meta = pkg.verify_archive_standalone(zip_path, sha256_path=sha_path)
        else:
            arch_meta = pkg.verify_archive_against_source(zip_path, ROOT, sha256_path=sha_path)

        report["candidate_package"] = {
            "zip_path": str(zip_path),
            "version": arch_meta["version"],
            "zip_sha256": arch_meta["zip_sha256"],
            "total_entry_count": arch_meta["total_entry_count"],
            "addon_file_count": arch_meta["addon_file_count"],
            "godot_version": godot_ver,
        }

        with tempfile.TemporaryDirectory(prefix="release_pkg_verify_") as tmp_str:
            tmp_root = Path(tmp_str)
            clean_env = _build_clean_env(tmp_root, godot_bin)

            report["steps"]["s1_blank_direct_and_readmes"] = _step_1_blank_direct_extract_and_readmes(  # type: ignore[index]
                tmp_root, zip_path, godot_bin, clean_env
            )
            report["steps"]["s2_blank_copy_first_room_ui"] = _step_2_blank_manual_copy_first_room_ui(  # type: ignore[index]
                tmp_root, zip_path, godot_bin, clean_env
            )
            report["steps"]["s3_existing_compat_and_conflict"] = _step_3_existing_project_compat_and_conflict(  # type: ignore[index]
                tmp_root, zip_path, godot_bin, clean_env
            )
            report["steps"]["s4_old_plugin_upgrade"] = _step_4_old_plugin_directory_upgrade_behavior(  # type: ignore[index]
                tmp_root, zip_path, godot_bin, clean_env
            )
            s5_res, sb_proj = _step_5_transplanted_sandbox(tmp_root, zip_path, godot_bin, clean_env)
            report["steps"]["s5_transplanted_sandbox"] = s5_res  # type: ignore[index]

            if args.gui_editor:
                report["steps"]["s6_gui_editor_and_window"] = _step_6_gui_editor_and_visible_window(  # type: ignore[index]
                    tmp_root, zip_path, sb_proj, godot_bin, clean_env
                )

            if args.check_no_rust_no_node_gate:
                gate_proc = _run([sys.executable, str(ROOT / "tools" / "check_all.py")], cwd=ROOT, env=clean_env, timeout=360)
                if gate_proc.returncode != 0:
                    raise RuntimeError(
                        f"无 Rust/无 Node 环境全量三层门禁失败（退出码 {gate_proc.returncode}）：\n"
                        f"{gate_proc.stdout[-2000:]}\n{gate_proc.stderr[-1000:]}"
                    )
                report["steps"]["no_rust_no_node_three_tier_gate"] = {"ok": True}  # type: ignore[index]

        report["ok"] = True
        report["elapsed_sec"] = round(time.monotonic() - t0, 3)

    except Exception as exc:  # noqa: BLE001
        report["ok"] = False
        report["error"] = str(exc)
        report["elapsed_sec"] = round(time.monotonic() - t0, 3)

    if args.as_json:
        print(json.dumps(report, ensure_ascii=False, indent=2))
    else:
        if report["ok"]:
            print("=== 候选插件发布包干净交付验证 [PASS] ===")
            print(f"    候选包: {report.get('candidate_package')}")
            for k, v in (report.get("steps") or {}).items():  # type: ignore[union-attr]
                print(f"    [PASS] {k}: {v}")
            print(f"[pkg-verify] 全部通过（总耗时 {report['elapsed_sec']}s）")
        else:
            print(f"=== 候选插件发布包干净交付验证 [FAIL] ({report['elapsed_sec']}s) ===")
            print(report.get("error", "未知错误"))

    return 0 if report["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
