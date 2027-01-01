#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
"""独立 Rust / GDExtension 双扩展点混编验证入口（ADR-0019）。

本脚本独立于日常三层门禁（tools/check_all.py）运行：
1. 编译隔离样例 samples/rust_extensions/（RustDamageFormula + RustFileSaveStorage）；
2. 在仓外临时 Godot 4.8 工程中完成契约一致性、真实调用证据、双战斗模式逐场切换与统一结算、
   同目录双向存档互操作、跨进程重启与备份防损验证；
3. 在隔离工程中物理移除 .gdextension、动态库与 .godot/ 缓存后冷导入并验证纯 GDScript 默认回退、
   已写入存档可读性及显式点名缺失扩展的现行错误契约；
4. 可选附带 --check-no-rust-gate 在屏蔽 cargo/rustc 的环境下复跑全量三层门禁。
"""

from __future__ import annotations

import argparse
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOOLS_DIR = Path(__file__).resolve().parent
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

from checks.common import find_godot_executable  # noqa: E402

CRATE_DIR = ROOT / "samples" / "rust_extensions"
ADDON_SRC = ROOT / "addons" / "starweave"
LIB_BASENAME = "native_extension_samples"


def _run(
    cmd: list[str],
    *,
    cwd: Path | None = None,
    env: dict[str, str] | None = None,
    timeout: int = 300,
) -> subprocess.CompletedProcess[str]:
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
    raise RuntimeError("未找到 Godot 4.8 可执行文件；请设置 GODOT_BIN / GODOT4_BIN 或将 godot 加入 PATH。")


def _platform_library_spec() -> tuple[str, str, str]:
    """返回 (目标动态库文件名, gdextension 平台配置键前缀, 架构后缀)。"""
    sys_name = platform.system().lower()
    machine = platform.machine().lower()
    arch = "arm64" if machine in ("aarch64", "arm64") else "x86_64"
    if sys_name == "linux":
        return f"lib{LIB_BASENAME}.so", "linux", arch
    if sys_name == "darwin":
        return f"lib{LIB_BASENAME}.dylib", "macos", ""
    if sys_name == "windows":
        return f"{LIB_BASENAME}.dll", "windows", arch
    raise RuntimeError(f"当前脚本暂不支持的宿主操作系统：{sys_name}")


def _build_gdextension_manifest(lib_filename: str, os_key: str, arch: str) -> str:
    if os_key == "macos":
        entries = f'macos.debug = "res://{lib_filename}"\nmacos.release = "res://{lib_filename}"\n'
    else:
        entries = (
            f'{os_key}.debug.{arch} = "res://{lib_filename}"\n'
            f'{os_key}.release.{arch} = "res://{lib_filename}"\n'
        )
    return (
        "[configuration]\n"
        'entry_symbol = "gdext_rust_init"\n'
        "compatibility_minimum = 4.8\n"
        "reloadable = false\n\n"
        "[libraries]\n"
        f"{entries}"
    )


# 三阶段共享纯 GDScript 测试辅助片段（严禁包含任何 Rust 类名或扩展依赖，确保阶段 3 隔离彻底）。
_SHARED_VERIFY_HELPERS = r'''extends SceneTree

var _assertions: int = 0
var _failures: Array[String] = []


func _check(cond: bool, msg: String) -> void:
	_assertions += 1
	if not cond:
		_failures.append(msg)
		printerr("[rust-verify][FAIL] ", msg)


func _check_eq(actual: Variant, expected: Variant, msg: String) -> void:
	_check(actual == expected, "%s (actual=%s, expected=%s)" % [msg, str(actual), str(expected)])


func _make_enemy(id: String, max_hp: int, atk: int, exp_reward: int, gold_reward: int) -> Dictionary:
	return {
		"id": id,
		"display_name": id,
		"max_hp": max_hp,
		"hp": max_hp,
		"atk": atk,
		"def": 0,
		"exp_reward": exp_reward,
		"gold_reward": gold_reward,
		"can_spare": false,
		"spare_threshold": 1,
		"pattern_id": "rain",
		"acts": [{"id": "greet", "label": "招呼", "spare_delta": 1, "response": "回应。"}],
		"dialogue_lines": ["..."],
	}


func _make_base_defs() -> Dictionary:
	return {
		"items": {
			"base:herb": {"id": "base:herb", "display_name": "草药", "max_stack": 99},
		},
		"quests": {
			"base:interop": {
				"id": "base:interop",
				"initial_stage": "start",
				"stages": ["start", "cleared"],
				"rules": [
					{
						"id": "complete_trial",
						"from_stage": "start",
						"event": "trial_done",
						"to_stage": "cleared",
						"actions": [{"action": "set_flag", "params": {"flag": "quest_cleared_flag", "value": true}}],
					}
				],
			}
		},
	}


func _make_minimal_boot_config() -> RuntimeBootConfig:
	var cfg := RuntimeBootConfig.new()
	cfg.base_definitions = _make_base_defs()
	cfg.enable_virtual_controls = false
	cfg.enable_audio = false
	cfg.enable_transition = false
	cfg.enable_camera = false
	cfg.enable_dialogue = false
	cfg.enable_gameplay_flow = false
	return cfg


func _initialize() -> void:
	call_deferred("_run")
'''

PHASE1_GDSCRIPT = _SHARED_VERIFY_HELPERS + r'''

func _run() -> void:
	var save_dir := OS.get_environment("NATIVE_VERIFY_SAVE_DIR")
	var scratch_dir := OS.get_environment("NATIVE_VERIFY_SCRATCH_DIR")
	_check(not save_dir.is_empty() and not scratch_dir.is_empty(), "必须提供验证存档与临时目录环境变量")

	# === A. 类注册、无 GDScript 继承与契约签名反射 ===
	_check(ClassDB.class_exists(&"RustDamageFormula"), "ClassDB 必须注册 RustDamageFormula")
	_check(ClassDB.class_exists(&"RustFileSaveStorage"), "ClassDB 必须注册 RustFileSaveStorage")
	var rs_formula: RefCounted = ClassDB.instantiate(&"RustDamageFormula")
	var rs_storage: RefCounted = ClassDB.instantiate(&"RustFileSaveStorage")
	_check(rs_formula != null and rs_storage != null, "两个 Rust RefCounted 类必须可正常实例化")
	_check(not (rs_formula is DamageFormulaPolicy), "RustDamageFormula 不得依赖继承 GDScript DamageFormulaPolicy")
	_check(not (rs_storage is SaveStorageContract), "RustFileSaveStorage 不得依赖继承 GDScript SaveStorageContract")
	_check(DamageFormulaPolicy.is_valid_formula(rs_formula), "DamageFormulaPolicy.is_valid_formula 必须接受真实 RustDamageFormula")
	_check(SaveStorageContract.is_valid_backend(rs_storage), "SaveStorageContract.is_valid_backend 必须接受真实 RustFileSaveStorage")

	# === B. 伤害公式契约一致性（GDScript 默认 vs Rust bonus=0）===
	var gd_formula := DamageFormulaPolicy.new()
	var parity_cases: Array[Dictionary] = [
		{"atk": 10, "def": 0, "multiplier": 1.0, "min_damage": 1, "guarding": false},
		{"atk": 10, "def": 4, "multiplier": 1.0, "min_damage": 1, "guarding": false},
		{"atk": 10, "def": 4, "multiplier": 1.0, "min_damage": 1, "guarding": true},
		{"atk": 11, "def": 2, "multiplier": 1.5, "min_damage": 1, "guarding": false},
		{"atk": 11, "def": 2, "multiplier": 1.49, "min_damage": 1, "guarding": false},
		{"atk": 10, "def": 0, "multiplier": 0.0, "min_damage": 3, "guarding": false},
		{"atk": 0, "def": 10, "multiplier": 1.0, "min_damage": 2, "guarding": false},
		{"atk": 0, "def": 0, "multiplier": 2.0, "min_damage": 0, "guarding": false},
		{"atk": 1e20, "def": 0.0, "multiplier": 1.0},
		{"atk": 1e308, "def": 0.0, "multiplier": 10.0},
		{"atk": 0.0, "def": 1e308, "multiplier": 10.0, "min_damage": 3},
		{"atk": -1, "def": 0, "multiplier": 1.0},
		{"atk": 10, "def": -2, "multiplier": 1.0},
		{"atk": 10, "def": 0, "multiplier": -0.5},
		{"atk": 10, "def": 0, "multiplier": 10.5},
		{"atk": 10, "def": 0, "multiplier": NAN},
		{"atk": INF, "def": 0, "multiplier": 1.0},
		{"atk": "bad", "def": 0, "multiplier": 1.0},
		{"atk": 10, "def": 0, "multiplier": 1.0, "min_damage": 1.5},
		{"atk": 10, "def": 0, "multiplier": 1.0, "min_damage": -1},
		{"atk": 10, "def": 0, "multiplier": 1.0, "min_damage": true},
		{},
	]
	for idx in range(parity_cases.size()):
		var ctx: Dictionary = parity_cases[idx]
		var g_res: Dictionary = gd_formula.compute_damage(ctx)
		var r_res: Dictionary = rs_formula.call("compute_damage", ctx)
		_check_eq(r_res.get("ok"), g_res.get("ok"), "契约一致性 ok 案例 #%d" % idx)
		_check_eq(r_res.get("damage"), g_res.get("damage"), "契约一致性 damage 案例 #%d" % idx)
		_check_eq(r_res.get("is_critical"), g_res.get("is_critical"), "契约一致性 is_critical 案例 #%d" % idx)
	_check_eq(int(rs_formula.call("get_call_count")), parity_cases.size(), "RustDamageFormula 计数应准确累计")

	# === C. 存储后端五接口契约一致性（根目录校验、键安全、符号链接、原子写入、0/1 参 list_keys）===
	var rs_probe_store: RefCounted = ClassDB.instantiate(&"RustFileSaveStorage")
	for bad_dir in ["", "/", "C:/", "relative/saves", "res://saves", "://bad"]:
		_check_eq(int(rs_probe_store.call("configure_root_dir", bad_dir)), ERR_INVALID_PARAMETER, "非法根目录应被拒绝：%s" % bad_dir)
		_check(not bool(rs_probe_store.call("is_configured")), "非法配置后 is_configured 必须为 false")
	_check_eq(int(rs_probe_store.call("configure_root_dir", "user://rust_user_probe")), OK, "应接受 Godot user:// 路径")
	_check(bool(rs_probe_store.call("is_configured")), "user:// 配置后 is_configured 应为 true")
	_check_eq(int(rs_probe_store.call("configure_root_dir", scratch_dir)), OK, "应接受绝对临时目录")
	for bad_key in ["", "../escape.json", "slots\\a.json", ".hidden.json", "slots/trailing.", "slots/NUL.json", "COM1/data.json", "a".repeat(129)]:
		_check_eq(int(rs_probe_store.call("write_bytes_atomic", bad_key, PackedByteArray([1]))), ERR_INVALID_PARAMETER, "写非法键应拒绝：%s" % bad_key)
		_check_eq(int((rs_probe_store.call("read_bytes", bad_key) as Dictionary)["error"]), ERR_INVALID_PARAMETER, "读非法键应拒绝：%s" % bad_key)
		_check(not bool(rs_probe_store.call("exists", bad_key)), "非法键 exists 必须为 false：%s" % bad_key)
		_check_eq(int(rs_probe_store.call("remove", bad_key)), ERR_INVALID_PARAMETER, "删非法键应拒绝：%s" % bad_key)

	var missing_read: Dictionary = rs_probe_store.call("read_bytes", "slots/missing.json")
	_check_eq(int(missing_read["error"]), ERR_FILE_NOT_FOUND, "读取缺失键应返回 ERR_FILE_NOT_FOUND")
	_check_eq((missing_read["bytes"] as PackedByteArray).size(), 0, "读取缺失键应返回空字节数组")
	_check_eq(int(rs_probe_store.call("remove", "slots/missing.json")), ERR_DOES_NOT_EXIST, "删除缺失键应返回 ERR_DOES_NOT_EXIST")

	var payload_a := "hello-rust-storage".to_utf8_buffer()
	var payload_b := "second-entry".to_utf8_buffer()
	_check_eq(int(rs_probe_store.call("write_bytes_atomic", "probe/b.json", payload_b)), OK, "写入 probe/b.json 应成功")
	_check_eq(int(rs_probe_store.call("write_bytes_atomic", "probe/a.json", payload_a)), OK, "写入 probe/a.json 应成功")
	_check_eq(int(rs_probe_store.call("write_bytes_atomic", "other/c.json", payload_b)), OK, "写入 other/c.json 应成功")
	_check(bool(rs_probe_store.call("exists", "probe/a.json")), "已写入键 exists 应为 true")
	var read_a: Dictionary = rs_probe_store.call("read_bytes", "probe/a.json")
	_check_eq(int(read_a["error"]), OK, "读取已写入键应成功")
	_check_eq(read_a["bytes"] as PackedByteArray, payload_a, "读取字节应与写入完全一致")
	var all_keys: PackedStringArray = rs_probe_store.call("list_keys")
	_check_eq(all_keys, PackedStringArray(["other/c.json", "probe/a.json", "probe/b.json", "ro_atomic/keep.json"]), "0 参 list_keys() 应按字典序返回全部键")
	var pref_keys: PackedStringArray = rs_probe_store.call("list_keys", "probe/")
	_check_eq(pref_keys, PackedStringArray(["probe/a.json", "probe/b.json"]), "1 参 list_keys(prefix) 应正确过滤并排序")
	_check_eq(int(rs_probe_store.call("remove", "probe/a.json")), OK, "删除已存在键应成功")
	_check(not bool(rs_probe_store.call("exists", "probe/a.json")), "删除后 exists 应为 false")

	# 符号链接防护检查（由外部脚本按环境显式标记 NATIVE_VERIFY_SYMLINK_READY=1 时强验文件、子目录与根目录符号链接）
	if OS.get_environment("NATIVE_VERIFY_SYMLINK_READY") == "1":
		_check(not bool(rs_probe_store.call("exists", "sym_escape.json")), "文件符号链接 exists 必须返回 false")
		_check_eq(int((rs_probe_store.call("read_bytes", "sym_escape.json") as Dictionary)["error"]), ERR_UNAUTHORIZED, "读取文件符号链接必须返回 ERR_UNAUTHORIZED")
		_check_eq(int(rs_probe_store.call("write_bytes_atomic", "sym_escape.json", payload_a)), ERR_UNAUTHORIZED, "写入文件符号链接必须返回 ERR_UNAUTHORIZED")
		_check_eq(int(rs_probe_store.call("remove", "sym_escape.json")), ERR_UNAUTHORIZED, "删除文件符号链接必须返回 ERR_UNAUTHORIZED")
		_check(not bool(rs_probe_store.call("exists", "sym_dir/escape.json")), "子目录符号链接 exists 必须返回 false")
		_check_eq(int((rs_probe_store.call("read_bytes", "sym_dir/escape.json") as Dictionary)["error"]), ERR_UNAUTHORIZED, "读取子目录符号链接必须返回 ERR_UNAUTHORIZED")
		_check_eq(int(rs_probe_store.call("write_bytes_atomic", "sym_dir/escape.json", payload_a)), ERR_UNAUTHORIZED, "写入子目录符号链接必须返回 ERR_UNAUTHORIZED")
		var sym_root_dir := OS.get_environment("NATIVE_VERIFY_SYM_ROOT_DIR")
		_check(not sym_root_dir.is_empty(), "启用符号链接校验时必须提供符号链接根目录路径")
		var rs_sym_root: RefCounted = ClassDB.instantiate(&"RustFileSaveStorage")
		_check_eq(int(rs_sym_root.call("configure_root_dir", sym_root_dir)), OK, "符号链接根目录路径语法合法")
		_check_eq((rs_sym_root.call("list_keys") as PackedStringArray).size(), 0, "根目录为符号链接时 list_keys 必须返回空数组")
		_check(not bool(rs_sym_root.call("exists", "probe/b.json")), "根目录为符号链接时 exists 必须返回 false")
		_check_eq(int((rs_sym_root.call("read_bytes", "probe/b.json") as Dictionary)["error"]), ERR_UNAUTHORIZED, "根目录为符号链接时 read_bytes 必须返回 ERR_UNAUTHORIZED")

	# 只读目录写入失败保护（仅当外部脚本已成功锁权并设置 NATIVE_VERIFY_RO_LOCKED=1 时校验）
	if OS.get_environment("NATIVE_VERIFY_RO_LOCKED") == "1":
		var ro_err: int = int(rs_probe_store.call("write_bytes_atomic", "ro_atomic/keep.json", "overwrite-should-fail".to_utf8_buffer()))
		_check(ro_err != OK, "只读目录中原子写入必须返回非 OK 错误码")
		var ro_read: Dictionary = rs_probe_store.call("read_bytes", "ro_atomic/keep.json")
		_check_eq(int(ro_read["error"]), OK, "原子写入失败后仍必须可读回原文件")
		_check_eq((ro_read["bytes"] as PackedByteArray).get_string_from_utf8(), "original-atomic-bytes", "原子写入失败后原文件字节必须完整保留")

	# === D. 真实 GameRuntime + 单一 EngineHost + 双战斗模式逐场切换与统一结算 ===
	rs_formula.call("reset_call_count")
	rs_formula.call("set_bonus_damage", 4)
	_check_eq(int(rs_storage.call("configure_root_dir", save_dir)), OK, "配置共享存档目录应成功")
	rs_storage.call("reset_op_counts")

	var stage := Node2D.new()
	root.add_child(stage)
	var runtime := GameRuntime.new()
	stage.add_child(runtime)

	var cfg := _make_minimal_boot_config()

	var bat_modes := ImplementationSet.new(BulletTurnBattleSession.new())
	_check_eq(bat_modes.add(&"duel", MinimalDuelBattleSession.new()), OK, "登记最小对决战斗模式应成功")
	cfg.battle_mode_set = bat_modes

	var dmg_set := ImplementationSet.new(DamageFormulaPolicy.new())
	_check_eq(dmg_set.add(&"rust_formula", rs_formula), OK, "登记 RustDamageFormula 应成功")
	cfg.damage_formula_set = dmg_set

	var save_set := ImplementationSet.new(LocalFileSaveStorage.new(save_dir))
	_check_eq(save_set.add(&"rust_storage", rs_storage), OK, "登记 RustFileSaveStorage 应成功")
	cfg.save_storage_set = save_set

	var boot_err := runtime.boot(cfg)
	_check_eq(boot_err, OK, "GameRuntime.boot 装配双 Rust 扩展点应成功：%s" % str(runtime.get_boot_diagnostics()))
	if boot_err != OK:
		stage.free()
		quit(1)
		return

	var hero := CharacterRecord.create("hero", "旅人", 20, 20)
	hero.stats["atk"] = 10
	hero.stats["def"] = 2
	_check_eq(runtime.world_state.upsert_character(hero), OK, "创建主角记录应成功")
	_check_eq(runtime.world_state.set_party_order(PackedStringArray(["hero"])), OK, "设置队伍应成功")
	_check_eq(runtime.world_state.add_item("currency:gold", 10), OK, "初始化金币应成功")

	# 战 1：BulletTurnBattleSession + &"rust_formula"（timing_multiplier=2.0 -> GDScript 20, Rust 20+4=24 一击必杀且暴击）
	var req1 := BattleRequest.create("enc:bullet_rust", [_make_enemy("slime_r1", 24, 4, 15, 7)], &"", &"rust_formula")
	req1.reward_actions = [{"action": "set_flag", "params": {"flag": "battle1_rust", "value": true}}]
	_check_eq(runtime.battle.start_battle(req1), OK, "战 1（弹幕 + Rust 公式）开战应成功")
	var sess1 := runtime.battle.get_active_session() as BulletTurnBattleSession
	_check(sess1 != null, "战 1 会话应为 BulletTurnBattleSession")
	_check_eq(sess1.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0, "", 2.0), OK, "战 1 攻击提交应成功")
	_check(runtime.battle.poll_completion(), "战 1 应以 24 伤害一击击败 24 HP 敌人并完成统一结算")
	_check(not runtime.battle.is_battle_active(), "战 1 结算后应结束活动战斗")
	_check_eq(int(rs_formula.call("get_call_count")), 1, "战 1 必须产生 1 次真实 Rust 公式调用")
	_check_eq(int(rs_formula.call("get_last_damage")), 24, "战 1 Rust 输出伤害应为 24（含 +4 差异加成）")
	_check(bool(rs_formula.call("get_last_is_critical")), "战 1 在 multiplier=2.0 下应触发暴击标记")
	_check_eq(String((rs_formula.call("get_last_context") as Dictionary).get("kind", "")), "player_attack", "战 1 上下文 kind 应为 player_attack")
	_check_eq(runtime.world_state.get_character("hero").xp, 15, "战 1 统一结算应累加 15 EXP")
	_check_eq(runtime.world_state.get_item_count("currency:gold"), 17, "战 1 统一结算应发放 7 金币")
	_check_eq(runtime.world_state.get_flag("battle1_rust", false), true, "战 1 统一结算应写入剧情旗标")

	# 战 2：同一会话切回默认 GDScript（&""）运行 MinimalDuelBattleSession（敌人 12 HP，GDScript=10 未必杀，Rust 计数不增长）
	var req2 := BattleRequest.create("enc:duel_gd", [_make_enemy("slime_g2", 12, 4, 6, 5)], &"duel", &"")
	_check_eq(runtime.battle.start_battle(req2), OK, "战 2（对决 + 默认 GDScript 公式）开战应成功")
	var sess2 := runtime.battle.get_active_session() as MinimalDuelBattleSession
	_check(sess2 != null, "战 2 会话应为 MinimalDuelBattleSession")
	_check_eq(sess2.submit_duel_action(&"strike"), OK, "战 2 首击应成功")
	_check(not runtime.battle.poll_completion(), "战 2 默认 GDScript 伤害 10 不足以一击击败 12 HP 敌人")
	_check_eq(int(sess2.get_enemies_snapshot()[0]["hp"]), 2, "战 2 敌人剩余 HP 应为 2")
	_check_eq(sess2.submit_duel_action(&"strike"), OK, "战 2 次击应成功")
	_check(runtime.battle.poll_completion(), "战 2 次击后应胜利结算")
	_check_eq(int(rs_formula.call("get_call_count")), 1, "战 2 选择默认公式时绝不得调用 Rust 候选")
	_check_eq(runtime.world_state.get_character("hero").xp, 21, "战 2 结算后累计 EXP 应为 21")
	_check_eq(runtime.world_state.get_item_count("currency:gold"), 22, "战 2 结算后累计金币应为 22")
	_check_eq(runtime.world_state.get_character("hero").hp, 17, "战 2 承受一次反击（4 - 1 = 3）后主角 HP 应为 17")

	# 战 3：同一会话再次切回 &"rust_formula" 运行 MinimalDuelBattleSession（敌人 14 HP，Rust 10+4=14 一击必杀）
	var req3 := BattleRequest.create("enc:duel_rust", [_make_enemy("slime_r3", 14, 4, 9, 8)], &"duel", &"rust_formula")
	req3.reward_actions = [{"action": "set_flag", "params": {"flag": "battle3_rust_duel", "value": true}}]
	_check_eq(runtime.battle.start_battle(req3), OK, "战 3（对决 + Rust 公式）开战应成功")
	var sess3 := runtime.battle.get_active_session() as MinimalDuelBattleSession
	_check_eq(sess3.submit_duel_action(&"strike"), OK, "战 3 首击应成功")
	_check(runtime.battle.poll_completion(), "战 3 Rust 公式 14 伤害应一击击败 14 HP 敌人并结算")
	_check_eq(int(rs_formula.call("get_call_count")), 2, "战 3 再次选择 Rust 公式后调用次数应增至 2")
	_check_eq(int(rs_formula.call("get_last_damage")), 14, "战 3 Rust 输出伤害应为 14")
	_check_eq(runtime.world_state.get_character("hero").xp, 30, "战 3 结算后累计 EXP 应为 30")
	_check_eq(runtime.world_state.get_item_count("currency:gold"), 30, "战 3 结算后累计金币应为 30")
	_check_eq(runtime.world_state.get_character("hero").hp, 17, "战 3 一击必杀后主角 HP 保持 17")
	_check_eq(runtime.world_state.get_flag("battle3_rust_duel", false), true, "战 3 奖励旗标应已提交")

	# 缺失 ID 错误契约保护（战斗与存档均保留原状态）
	var bad_req := BattleRequest.create("enc:missing_f", [_make_enemy("slime_m", 10, 2, 1, 1)], &"", &"missing_formula")
	_check_eq(runtime.battle.start_battle(bad_req), ERR_DOES_NOT_EXIST, "点名不存在的伤害公式必须返回 ERR_DOES_NOT_EXIST")
	_check(not runtime.battle.is_battle_active(), "拒绝缺失公式后不得进入战斗")
	_check_eq(int(rs_formula.call("get_call_count")), 2, "点名缺失公式不得误调用 Rust 候选")
	var bad_save_res := runtime.save_repository.load_slot("slot_rust", runtime.world_state, runtime.quest_runner, runtime.content_registry, null, &"missing_backend")
	_check(not bad_save_res.ok, "点名不存在的存储后端必须失败")
	_check_eq(bad_save_res.error, ERR_UNAVAILABLE, "点名缺失存储后端应返回 ERR_UNAVAILABLE")
	_check_eq(bad_save_res.code, SaveOperationResult.CODE_INVALID_BACKEND, "点名缺失存储后端应返回 CODE_INVALID_BACKEND")

	# 缺少 damage_formula_set 却指定非空 default_damage_formula_id 必须返回 ERR_INVALID_PARAMETER + MISSING_FORMULA_SET
	var bad_rt := GameRuntime.new()
	stage.add_child(bad_rt)
	var bad_cfg := RuntimeBootConfig.new()
	bad_cfg.default_damage_formula_id = &"rust_formula"
	_check_eq(bad_rt.boot(bad_cfg), ERR_INVALID_PARAMETER, "未提供 damage_formula_set 却点名默认公式必须返回 ERR_INVALID_PARAMETER")
	var has_missing_set_diag := false
	for d in bad_rt.get_boot_diagnostics():
		if d is Dictionary and String((d as Dictionary).get("code", "")) == "MISSING_FORMULA_SET":
			has_missing_set_diag = true
			break
	_check(has_missing_set_diag, "未提供 damage_formula_set 时必须产出 MISSING_FORMULA_SET 诊断")
	bad_rt.free()

	# === E. 双向存档互操作写入（同一目录：Rust 写 slot_rust + meta + 备份；GDScript 写 slot_gd；写入损坏测试槽）===
	var q_res := runtime.quest_runner.dispatch_event("trial_done")
	_check(bool(q_res.get("ok", false)), "派发任务事件 trial_done 应成功")
	_check_eq(runtime.quest_runner.get_stage("base:interop"), "cleared", "任务应推进至 cleared")
	var loc := LocationRecord.create("map:meadow", "north", {"x": 88.0, "y": 64.0})
	_check_eq(runtime.world_state.set_location(loc), OK, "设置存档位置应成功")
	_check_eq(runtime.world_state.set_flag("slot_rev", 1), OK, "写入初始修订号 1")
	_check_eq(runtime.meta_profile.set_flag("meta_rust_seen", true), OK, "设置跨周目旗标")
	_check_eq(runtime.meta_profile.unlock_ending("ending_alpha"), OK, "解锁跨周目结局")

	# Rust 写入 slot_rust v1 -> 更新为 v2（触发 SaveRepository 自动落盘 .bak 保留 v1）
	var r_save1 := runtime.save_repository.save_slot("slot_rust", runtime.world_state, runtime.quest_runner, runtime.content_registry, &"rust_storage")
	_check(r_save1.ok, "Rust 后端首次写入 slot_rust 应成功")
	_check_eq(runtime.world_state.set_flag("slot_rev", 2), OK, "更新修订号为 2")
	var r_save2 := runtime.save_repository.save_slot("slot_rust", runtime.world_state, runtime.quest_runner, runtime.content_registry, &"rust_storage")
	_check(r_save2.ok, "Rust 后端二次写入 slot_rust（生成 .bak）应成功")
	var r_meta := runtime.save_repository.save_meta_profile(runtime.meta_profile, &"rust_storage")
	_check(r_meta.ok, "Rust 后端写入 meta_profile 应成功")

	# Rust 写入 slot_corrupt v1 -> v2，随后外部人为破坏主档，验证跨进程防损与备份恢复
	_check_eq(runtime.world_state.set_flag("slot_rev", 1), OK, "写入损坏用例 rev 1")
	_check(runtime.save_repository.save_slot("slot_corrupt", runtime.world_state, runtime.quest_runner, runtime.content_registry, &"rust_storage").ok, "写入 slot_corrupt v1 应成功")
	_check_eq(runtime.world_state.set_flag("slot_rev", 2), OK, "写入损坏用例 rev 2")
	_check(runtime.save_repository.save_slot("slot_corrupt", runtime.world_state, runtime.quest_runner, runtime.content_registry, &"rust_storage").ok, "写入 slot_corrupt v2 应成功")
	var corrupt_file := FileAccess.open(save_dir.path_join("slots/slot_corrupt.json"), FileAccess.WRITE)
	_check(corrupt_file != null, "应能打开 slot_corrupt.json 模拟磁盘截断损坏")
	corrupt_file.store_string("{broken")
	corrupt_file.close()

	# GDScript 默认后端向同一目录写入 slot_gd（供下一进程由 Rust 后端跨进程读取）
	_check_eq(runtime.world_state.set_flag("written_by", "gdscript"), OK, "设置 GDScript 写入标记")
	var gd_save := runtime.save_repository.save_slot("slot_gd", runtime.world_state, runtime.quest_runner, runtime.content_registry, &"")
	_check(gd_save.ok, "GDScript 后端写入 slot_gd 应成功")

	var op_counts: Dictionary = rs_storage.call("get_op_counts")
	_check(int(op_counts.get("write", 0)) >= 7, "Rust 存储写计数应真实反映槽位/备份/跨周目写入：%s" % str(op_counts))
	_check(int(op_counts.get("exists", 0)) >= 4, "Rust 存储 exists 计数应真实增长：%s" % str(op_counts))

	# 确认磁盘无残留 ~tmp~ 临时文件
	var slots_dir := DirAccess.open(save_dir.path_join("slots"))
	_check(slots_dir != null, "slots 目录应已创建")
	if slots_dir != null:
		slots_dir.list_dir_begin()
		while true:
			var fname := slots_dir.get_next()
			if fname.is_empty():
				break
			_check(not fname.contains("~tmp~"), "原子写入完成后不得残留 ~tmp~ 临时文件：%s" % fname)
		slots_dir.list_dir_end()

	stage.free()
	print("[rust-verify][phase1] assertions=%d failures=%d" % [_assertions, _failures.size()])
	quit(0 if _failures.is_empty() else 1)
'''

PHASE2_GDSCRIPT = _SHARED_VERIFY_HELPERS + r'''

func _run() -> void:
	var save_dir := OS.get_environment("NATIVE_VERIFY_SAVE_DIR")
	var rs_storage: RefCounted = ClassDB.instantiate(&"RustFileSaveStorage")
	_check(rs_storage != null, "新进程应能实例化 RustFileSaveStorage")
	_check_eq(int(rs_storage.call("configure_root_dir", save_dir)), OK, "新进程配置共享存档目录应成功")

	var stage := Node2D.new()
	root.add_child(stage)
	var runtime := GameRuntime.new()
	stage.add_child(runtime)

	var cfg := _make_minimal_boot_config()
	var save_set := ImplementationSet.new(LocalFileSaveStorage.new(save_dir))
	_check_eq(save_set.add(&"rust_storage", rs_storage), OK, "新进程登记 RustFileSaveStorage 应成功")
	cfg.save_storage_set = save_set
	var boot_err := runtime.boot(cfg)
	_check_eq(boot_err, OK, "新进程 GameRuntime.boot 应成功：%s" % str(runtime.get_boot_diagnostics()))
	if boot_err != OK:
		stage.free()
		quit(1)
		return

	# 1. 跨进程：GDScript 读取进程 1 由 Rust 写入的 slot_rust 与 meta_profile
	_check(runtime.save_repository.has_slot("slot_rust", &""), "GDScript has_slot 应发现 Rust 写入的 slot_rust")
	var gd_load := runtime.save_repository.load_slot("slot_rust", runtime.world_state, runtime.quest_runner, runtime.content_registry, null, &"")
	_check(gd_load.ok, "GDScript 跨进程读取 Rust 写入的 slot_rust 应成功：%s" % gd_load.message)
	_check_eq(runtime.world_state.get_character("hero").xp, 30, "GDScript 读回 EXP 应为 30")
	_check_eq(runtime.world_state.get_character("hero").hp, 17, "GDScript 读回 HP 应为 17")
	_check_eq(runtime.world_state.get_item_count("currency:gold"), 30, "GDScript 读回金币应为 30")
	_check_eq(int(runtime.world_state.get_flag("slot_rev", 0)), 2, "GDScript 读回最新 slot_rev 应为 2")
	_check_eq(runtime.world_state.get_flag("battle3_rust_duel", false), true, "GDScript 读回战 3 旗标应为 true")
	_check_eq(runtime.world_state.get_flag("quest_cleared_flag", false), true, "GDScript 读回任务旗标应为 true")
	_check_eq(runtime.quest_runner.get_stage("base:interop"), "cleared", "GDScript 读回任务阶段应为 cleared")
	var loc := runtime.world_state.get_location()
	_check_eq(loc.map_id, "map:meadow", "GDScript 读回地图 ID 应一致")
	_check_eq(loc.entry_id, "north", "GDScript 读回入口 ID 应一致")
	_check_eq(float(loc.placement.get("x", 0.0)), 88.0, "GDScript 读回坐标 x 应一致")
	_check_eq(float(loc.placement.get("y", 0.0)), 64.0, "GDScript 读回坐标 y 应一致")

	var gd_meta := runtime.save_repository.load_meta_profile(runtime.meta_profile, null, &"")
	_check(gd_meta.ok, "GDScript 跨进程读取 Rust 写入的 meta_profile 应成功")
	_check_eq(runtime.meta_profile.get_flag("meta_rust_seen", false), true, "GDScript 读回跨周目旗标应一致")
	_check(runtime.meta_profile.has_ending("ending_alpha"), "GDScript 读回跨周目结局应一致")

	# 2. 跨进程：Rust 读取进程 1 由 GDScript 写入的 slot_gd
	runtime.world_state.reset()
	_check_eq(runtime.quest_runner.import_state({}), OK, "重置任务状态应成功")
	_check(runtime.save_repository.has_slot("slot_gd", &"rust_storage"), "Rust has_slot 应发现 GDScript 写入的 slot_gd")
	_check(not runtime.save_repository.has_slot("no_such_slot", &"rust_storage"), "Rust has_slot 对不存在槽位应返回 false")
	var rs_load := runtime.save_repository.load_slot("slot_gd", runtime.world_state, runtime.quest_runner, runtime.content_registry, null, &"rust_storage")
	_check(rs_load.ok, "Rust 跨进程读取 GDScript 写入的 slot_gd 应成功：%s" % rs_load.message)
	_check_eq(String(runtime.world_state.get_flag("written_by", "")), "gdscript", "Rust 读回 written_by 标记应为 gdscript")
	_check_eq(runtime.world_state.get_item_count("currency:gold"), 30, "Rust 读回金币应为 30")
	_check_eq(runtime.quest_runner.get_stage("base:interop"), "cleared", "Rust 读回任务阶段应为 cleared")
	_check(int((rs_storage.call("get_op_counts") as Dictionary).get("read", 0)) >= 1, "Rust 存储 read 计数应真实增长")

	# 3. 主档损坏保护与 .bak 备份恢复（Rust 与 GDScript 双后端分别验证）
	var backup_signals: Array[bool] = []
	runtime.save_repository.slot_loaded.connect(func(_sid: String, from_bak: bool) -> void: backup_signals.append(from_bak))
	var corrupt_res := runtime.save_repository.load_slot("slot_corrupt", runtime.world_state, runtime.quest_runner, runtime.content_registry, null, &"rust_storage")
	_check(not corrupt_res.ok, "读取已截断主档必须失败")
	_check_eq(corrupt_res.code, SaveOperationResult.CODE_CORRUPTED_PRIMARY, "截断主档错误码应为 CORRUPTED_PRIMARY")
	_check(corrupt_res.backup_available, "应探测到有效 .bak 备份")
	_check_eq(FileAccess.get_file_as_string(save_dir.path_join("slots/slot_corrupt.json")), "{broken", "防损策略必须完整保留原始损坏主档")

	runtime.world_state.reset()
	_check_eq(runtime.quest_runner.import_state({}), OK, "备份恢复前重置任务应成功")
	var rs_bak := runtime.save_repository.load_slot_from_backup("slot_corrupt", runtime.world_state, runtime.quest_runner, runtime.content_registry, null, &"rust_storage")
	_check(rs_bak.ok, "Rust 后端应能通过 SaveRepository 从 .bak 恢复 rev 1")
	_check_eq(int(runtime.world_state.get_flag("slot_rev", 0)), 1, "Rust 备份恢复的 slot_rev 应为 1")

	runtime.world_state.reset()
	_check_eq(runtime.quest_runner.import_state({}), OK, "GDScript 备份恢复前重置任务应成功")
	var gd_bak := runtime.save_repository.load_slot_from_backup("slot_corrupt", runtime.world_state, runtime.quest_runner, runtime.content_registry, null, &"")
	_check(gd_bak.ok, "GDScript 后端同样应能从同一 .bak 恢复 rev 1")
	_check_eq(int(runtime.world_state.get_flag("slot_rev", 0)), 1, "GDScript 备份恢复的 slot_rev 应为 1")
	_check_eq(backup_signals, [true, true], "两次备份恢复均须通过 slot_loaded(from_backup=true) 发出信号")

	stage.free()
	print("[rust-verify][phase2] assertions=%d failures=%d" % [_assertions, _failures.size()])
	quit(0 if _failures.is_empty() else 1)
'''

PHASE3_FALLBACK_GDSCRIPT = _SHARED_VERIFY_HELPERS + r'''

func _run() -> void:
	var save_dir := OS.get_environment("NATIVE_VERIFY_SAVE_DIR")

	# 1. 确认原生扩展已彻底物理移除
	_check(not ClassDB.class_exists(&"RustDamageFormula"), "移除扩展后 RustDamageFormula 不得存在于 ClassDB")
	_check(not ClassDB.class_exists(&"RustFileSaveStorage"), "移除扩展后 RustFileSaveStorage 不得存在于 ClassDB")

	# 2. 纯默认 GDScript 装配（零 Rust 引用）正常启动，并可读取此前由 Rust 写入的兼容存档
	var stage := Node2D.new()
	root.add_child(stage)
	var runtime := GameRuntime.new()
	stage.add_child(runtime)

	var cfg := _make_minimal_boot_config()
	cfg.save_dir = save_dir
	var bat_modes := ImplementationSet.new(BulletTurnBattleSession.new())
	_check_eq(bat_modes.add(&"duel", MinimalDuelBattleSession.new()), OK, "纯默认路径登记最小对决模式应成功")
	cfg.battle_mode_set = bat_modes

	var boot_err := runtime.boot(cfg)
	_check_eq(boot_err, OK, "移除扩展后纯 GDScript GameRuntime.boot 必须成功：%s" % str(runtime.get_boot_diagnostics()))
	if boot_err != OK:
		stage.free()
		quit(1)
		return

	# 读取此前由 Rust 写入的 slot_rust 与 meta_profile
	var load_res := runtime.save_repository.load_slot("slot_rust", runtime.world_state, runtime.quest_runner, runtime.content_registry)
	_check(load_res.ok, "移除扩展后默认 GDScript 后端仍必须可读回 Rust 此前写入的 slot_rust")
	_check_eq(runtime.world_state.get_character("hero").xp, 30, "回退后读回 EXP 应为 30")
	_check_eq(runtime.world_state.get_item_count("currency:gold"), 30, "回退后读回金币应为 30")
	_check_eq(runtime.quest_runner.get_stage("base:interop"), "cleared", "回退后读回任务阶段应为 cleared")
	var meta_res := runtime.save_repository.load_meta_profile(runtime.meta_profile)
	_check(meta_res.ok and runtime.meta_profile.has_ending("ending_alpha"), "回退后默认后端仍应可读回 Rust 写入的跨周目档案")

	# 默认 GDScript 弹幕战斗与对决战斗均正常结算
	var req := BattleRequest.create("enc:fallback_bullet", [_make_enemy("slime_fb", 10, 2, 5, 4)])
	_check_eq(runtime.battle.start_battle(req), OK, "移除扩展后默认弹幕战斗应正常开战")
	var sess := runtime.battle.get_active_session() as BulletTurnBattleSession
	_check_eq(sess.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK, "默认战斗攻击应成功")
	_check(runtime.battle.poll_completion(), "默认战斗应正常胜利并结算")
	_check_eq(runtime.world_state.get_character("hero").xp, 35, "默认战斗结算后 EXP 应增至 35")
	_check_eq(runtime.world_state.get_item_count("currency:gold"), 34, "默认战斗结算后金币应增至 34")

	# 3. 显式点名已移除的原生 ID 必须按现行契约明确失败，绝不静默回退
	var missing_formula_req := BattleRequest.create("enc:missing_after_rm", [_make_enemy("slime_x", 10, 2, 1, 1)], &"", &"rust_formula")
	_check_eq(runtime.battle.start_battle(missing_formula_req), ERR_DOES_NOT_EXIST, "移除扩展后点名 rust_formula 必须返回 ERR_DOES_NOT_EXIST")
	_check(not runtime.battle.is_battle_active(), "点名缺失公式失败后不得进入战斗")

	var missing_store_res := runtime.save_repository.load_slot("slot_rust", runtime.world_state, runtime.quest_runner, runtime.content_registry, null, &"rust_storage")
	_check(not missing_store_res.ok, "移除扩展后点名 rust_storage 必须失败")
	_check_eq(missing_store_res.error, ERR_UNAVAILABLE, "移除扩展后点名 rust_storage 应返回 ERR_UNAVAILABLE")
	_check_eq(missing_store_res.code, SaveOperationResult.CODE_INVALID_BACKEND, "移除扩展后点名 rust_storage 应返回 CODE_INVALID_BACKEND")

	# 启动配置未提供 damage_formula_set 却点名 rust_formula 保持 ERR_INVALID_PARAMETER + MISSING_FORMULA_SET
	var bad_rt := GameRuntime.new()
	stage.add_child(bad_rt)
	var bad_cfg := RuntimeBootConfig.new()
	bad_cfg.default_damage_formula_id = &"rust_formula"
	_check_eq(bad_rt.boot(bad_cfg), ERR_INVALID_PARAMETER, "无公式清单却点名默认 rust_formula 必须返回 ERR_INVALID_PARAMETER")
	var has_diag := false
	for d in bad_rt.get_boot_diagnostics():
		if d is Dictionary and String((d as Dictionary).get("code", "")) == "MISSING_FORMULA_SET":
			has_diag = true
			break
	_check(has_diag, "无公式清单却点名默认 rust_formula 必须附带 MISSING_FORMULA_SET 诊断")
	bad_rt.free()

	stage.free()
	print("[rust-verify][phase3-fallback] assertions=%d failures=%d" % [_assertions, _failures.size()])
	quit(0 if _failures.is_empty() else 1)
'''


_RUST_TOOL_NAMES = frozenset({"cargo", "rustc", "rustup", "cargo.exe", "rustc.exe", "rustup.exe"})


def _scrub_rust_from_path(orig_path: str, tmp_bin_dir: Path) -> str:
    """构造不包含 cargo / rustc 的受控 PATH，用于验证三层门禁完全不依赖 Rust 工具链。

    若宿主通过系统目录（如 /usr/bin）安装 Rust，则在 tmp_bin_dir 内为同目录其余工具建符号链接，
    避免连带剔除 git 等基础命令。
    """
    tmp_bin_dir.mkdir(parents=True, exist_ok=True)
    kept: list[str] = []
    mirrored = False
    for raw_dir in orig_path.split(os.pathsep):
        if not raw_dir:
            continue
        d = Path(raw_dir)
        if not d.is_dir():
            continue
        has_rust = any((d / tool).exists() for tool in _RUST_TOOL_NAMES)
        if not has_rust:
            kept.append(raw_dir)
            continue
        if os.name == "posix":
            for child in d.iterdir():
                if child.name.lower() in _RUST_TOOL_NAMES:
                    continue
                link_path = tmp_bin_dir / child.name
                if not link_path.exists() and not link_path.is_symlink():
                    try:
                        os.symlink(child, link_path)
                        mirrored = True
                    except OSError:
                        pass
    if mirrored:
        kept.append(str(tmp_bin_dir))
    return os.pathsep.join(kept)


def _require_phase_summary(label: str, phase_tag: str, stdout: str) -> str:
    """Fail-Closed 核验阶段输出必须包含断言数 > 0 且 failures=0 的真实摘要行。"""
    pattern = re.compile(rf"\[rust-verify\]\[{re.escape(phase_tag)}\] assertions=([1-9]\d*) failures=0\b")
    for line in stdout.splitlines():
        if pattern.search(line):
            return line.strip()
    raise RuntimeError(f"{label} 未输出有效的非零断言通过摘要（[{phase_tag}]）：\n{stdout[-1500:]}")


def _check_godot_output_clean(label: str, proc: subprocess.CompletedProcess[str]) -> None:
    combined = f"{proc.stdout}\n{proc.stderr}"
    if proc.returncode != 0:
        raise RuntimeError(
            f"{label} 失败（退出码 {proc.returncode}）：\nSTDOUT:\n{proc.stdout[-2000:]}\nSTDERR:\n{proc.stderr[-2000:]}"
        )
    for marker in ("SCRIPT ERROR:", "Parse Error:", "handle_crash:", "[rust-verify][FAIL]"):
        if marker in combined:
            raise RuntimeError(f"{label} 输出包含异常标记 {marker}：\n{combined[-2000:]}")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="独立 Rust / GDExtension 双扩展点混编验证脚本（ADR-0019）")
    parser.add_argument("--godot-bin", default=None, help="显式指定 Godot 4.8 可执行文件路径")
    parser.add_argument(
        "--target-dir",
        type=Path,
        default=None,
        help="可选 Cargo 构建输出目录（默认使用临时目录并自动清理）",
    )
    parser.add_argument(
        "--check-no-rust-gate",
        action="store_true",
        help="额外在移除 cargo/rustc 的 PATH 下运行全量三层门禁 tools/check_all.py",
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

        rustc_bin = shutil.which("rustc")
        cargo_bin = shutil.which("cargo")
        if not rustc_bin or not cargo_bin:
            raise RuntimeError("未找到 rustc / cargo；普通 Godot 开发无须运行本脚本。")
        rustc_ver = _run([rustc_bin, "--version"], timeout=30).stdout.strip()
        cargo_ver = _run([cargo_bin, "--version"], timeout=30).stdout.strip()

        report["environment"] = {
            "godot_version": godot_ver,
            "rustc_version": rustc_ver,
            "cargo_version": cargo_ver,
            "platform": f"{platform.system()} {platform.machine()}",
            "gdext_crate": "godot =0.5.6 (api-custom, lazy-function-tables)",
        }

        lib_filename, os_key, arch = _platform_library_spec()

        with tempfile.TemporaryDirectory(prefix="rust_interop_verify_") as tmp_root_str:
            tmp_root = Path(tmp_root_str)
            target_dir = args.target_dir.resolve() if args.target_dir is not None else (tmp_root / "cargo_target")

            # 1. 编译 Rust 样例动态库（将 GODOT_BIN 衔接为 gdext 所需的 GODOT4_BIN）
            build_env = os.environ.copy()
            build_env["GODOT4_BIN"] = godot_bin
            build_env["CARGO_TARGET_DIR"] = str(target_dir)
            cargo_cmd = [cargo_bin, "build", "--manifest-path", str(CRATE_DIR / "Cargo.toml")]
            if (CRATE_DIR / "Cargo.lock").is_file():
                cargo_cmd.append("--locked")
            build_proc = _run(cargo_cmd, env=build_env, timeout=300)
            if build_proc.returncode != 0:
                raise RuntimeError(
                    f"Rust 样例编译失败（退出码 {build_proc.returncode}）：\n{build_proc.stderr[-3000:]}"
                )
            built_lib = target_dir / "debug" / lib_filename
            if not built_lib.is_file():
                raise RuntimeError(f"未找到编译产出的动态库：{built_lib}")
            report["steps"]["build"] = {"ok": True, "library": lib_filename}  # type: ignore[index]

            # 2. 组装仓外干净隔离 Godot 4.8 工程（仅含 addons/starweave/ + 临时原生扩展）
            proj_dir = tmp_root / "isolated_proj"
            save_dir = tmp_root / "shared_saves"
            scratch_dir = tmp_root / "scratch_storage"
            save_dir.mkdir(parents=True, exist_ok=True)
            scratch_dir.mkdir(parents=True, exist_ok=True)
            shutil.copytree(ADDON_SRC, proj_dir / "addons" / "starweave")
            (proj_dir / "project.godot").write_text(
                'config_version=5\n\n[application]\nconfig/name="rust_interop_verify"\n',
                encoding="utf-8",
            )
            gdext_file = proj_dir / f"{LIB_BASENAME}.gdextension"
            gdext_file.write_text(_build_gdextension_manifest(lib_filename, os_key, arch), encoding="utf-8")
            shutil.copy2(built_lib, proj_dir / lib_filename)

            # 当前 Godot 4.8 与 gdext 0.5.6 样例组合下，首次无头自动发现原生扩展已复现异常退出（SIGABRT/134，具体根因尚未确定）；
            # 带扩展阶段预登记 extension_list.cfg 完成稳定导入，阶段 3 移除扩展后仍会删除整个 .godot/ 执行全冷导入验证。
            (proj_dir / ".godot").mkdir(parents=True, exist_ok=True)
            (proj_dir / ".godot" / "extension_list.cfg").write_text(
                f"res://{LIB_BASENAME}.gdextension\n",
                encoding="utf-8",
            )

            # 在 scratch_dir 预置文件、子目录与根目录符号链接夹具（POSIX 下失败直接报错，杜绝静默跳过）
            outside_target = tmp_root / "outside_secret.txt"
            outside_target.write_text("outside", encoding="utf-8")
            outside_dir = tmp_root / "outside_dir"
            outside_dir.mkdir(parents=True, exist_ok=True)
            (outside_dir / "escape.json").write_text("outside-dir", encoding="utf-8")
            sym_root_link = tmp_root / "sym_root_link"
            symlink_ready = False
            try:
                os.symlink(outside_target, scratch_dir / "sym_escape.json")
                os.symlink(outside_dir, scratch_dir / "sym_dir")
                os.symlink(scratch_dir, sym_root_link)
                symlink_ready = True
            except OSError as sym_exc:
                if os.name == "posix":
                    raise RuntimeError(f"POSIX 环境下创建符号链接验证夹具失败：{sym_exc}") from sym_exc

            # 预置只读目录夹具文件；仅在紧邻 phase1 执行的 try/finally 内锁权，避免 imp1 异常残留不可删目录
            ro_dir = scratch_dir / "ro_atomic"
            ro_dir.mkdir(parents=True, exist_ok=True)
            ro_file = ro_dir / "keep.json"
            ro_file.write_text("original-atomic-bytes", encoding="utf-8")
            can_lock_ro = os.name == "posix" and hasattr(os, "geteuid") and os.geteuid() != 0

            (proj_dir / "verify_phase1_interop.gd").write_text(PHASE1_GDSCRIPT, encoding="utf-8")
            (proj_dir / "verify_phase2_cross_process.gd").write_text(PHASE2_GDSCRIPT, encoding="utf-8")

            imp1 = _run([godot_bin, "--headless", "--import", "--path", str(proj_dir)], timeout=180)
            _check_godot_output_clean("带扩展无头导入", imp1)

            run_env = os.environ.copy()
            run_env["NATIVE_VERIFY_SAVE_DIR"] = str(save_dir)
            run_env["NATIVE_VERIFY_SCRATCH_DIR"] = str(scratch_dir)
            run_env["NATIVE_VERIFY_SYMLINK_READY"] = "1" if symlink_ready else "0"
            run_env["NATIVE_VERIFY_SYM_ROOT_DIR"] = str(sym_root_link) if symlink_ready else ""
            run_env["NATIVE_VERIFY_RO_LOCKED"] = "1" if can_lock_ro else "0"

            ro_locked = False
            try:
                if can_lock_ro:
                    os.chmod(ro_dir, 0o555)
                    ro_locked = True
                p1 = _run(
                    [godot_bin, "--headless", "--path", str(proj_dir), "--script", "res://verify_phase1_interop.gd"],
                    env=run_env,
                    timeout=180,
                )
            finally:
                if ro_locked:
                    os.chmod(ro_dir, 0o755)
            _check_godot_output_clean("阶段 1（契约一致性 + 双战斗逐场切换 + 双向写档）", p1)
            p1_summary = _require_phase_summary("阶段 1", "phase1", p1.stdout)
            report["steps"]["phase1_interop"] = {  # type: ignore[index]
                "ok": True,
                "summary": p1_summary,
                "symlink_checked": symlink_ready,
                "readonly_atomic_checked": can_lock_ro,
            }

            p2 = _run(
                [godot_bin, "--headless", "--path", str(proj_dir), "--script", "res://verify_phase2_cross_process.gd"],
                env=run_env,
                timeout=180,
            )
            _check_godot_output_clean("阶段 2（跨进程双向读档 + 备份防损）", p2)
            p2_summary = _require_phase_summary("阶段 2", "phase2", p2.stdout)
            report["steps"]["phase2_cross_process"] = {  # type: ignore[index]
                "ok": True,
                "summary": p2_summary,
            }

            # 3. 物理移除原生扩展、.gdextension、样例脚本及 .godot/ 导入缓存，冷导入验证纯 GDScript 回退
            gdext_file.unlink()
            (proj_dir / lib_filename).unlink()
            (proj_dir / "verify_phase1_interop.gd").unlink()
            (proj_dir / "verify_phase2_cross_process.gd").unlink()
            shutil.rmtree(proj_dir / ".godot", ignore_errors=True)
            (proj_dir / "verify_phase3_removed_fallback.gd").write_text(
                PHASE3_FALLBACK_GDSCRIPT,
                encoding="utf-8",
            )

            imp2 = _run([godot_bin, "--headless", "--import", "--path", str(proj_dir)], timeout=180)
            _check_godot_output_clean("移除扩展后全冷无头导入", imp2)

            p3 = _run(
                [godot_bin, "--headless", "--path", str(proj_dir), "--script", "res://verify_phase3_removed_fallback.gd"],
                env=run_env,
                timeout=180,
            )
            _check_godot_output_clean("阶段 3（移除原生扩展后纯 GDScript 回退与契约保护）", p3)
            p3_summary = _require_phase_summary("阶段 3", "phase3-fallback", p3.stdout)
            report["steps"]["phase3_removed_fallback"] = {  # type: ignore[index]
                "ok": True,
                "summary": p3_summary,
            }

            # 4. 可选：在移除 cargo/rustc 的 PATH 下运行全量三层门禁
            if args.check_no_rust_gate:
                scrubbed_env = os.environ.copy()
                scrubbed_env["PATH"] = _scrub_rust_from_path(scrubbed_env.get("PATH", ""), tmp_root / "no_rust_bin")
                scrubbed_env["GODOT_BIN"] = godot_bin
                if shutil.which("cargo", path=scrubbed_env["PATH"]) or shutil.which("rustc", path=scrubbed_env["PATH"]):
                    raise RuntimeError("未能从隔离 PATH 中完全移除 cargo/rustc。")
                gate_proc = _run([sys.executable, str(ROOT / "tools" / "check_all.py")], cwd=ROOT, env=scrubbed_env, timeout=360)
                if gate_proc.returncode != 0:
                    raise RuntimeError(
                        f"无 Rust 环境三层门禁失败（退出码 {gate_proc.returncode}）：\n{gate_proc.stdout[-2000:]}\n{gate_proc.stderr[-1000:]}"
                    )
                report["steps"]["no_rust_three_tier_gate"] = {"ok": True}  # type: ignore[index]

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
            env_info = report.get("environment", {})
            print("=== 独立 Rust / GDExtension 混编验证 [PASS] ===")
            print(f"    环境: {env_info}")
            for name, detail in (report.get("steps") or {}).items():  # type: ignore[union-attr]
                print(f"    [PASS] {name}: {detail}")
            print(f"[rust-verify] 全部通过（总耗时 {report['elapsed_sec']}s）")
        else:
            print(f"=== 独立 Rust / GDExtension 混编验证 [FAIL] ({report['elapsed_sec']}s) ===")
            print(report.get("error", "未知错误"))

    return 0 if report["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
