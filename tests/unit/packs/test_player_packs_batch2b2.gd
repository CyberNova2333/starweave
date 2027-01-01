# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## Step 5D 批 2B-2 端到端真实验收测试套件：
## 覆盖 PackPathResolver 边界与安全限制、ADR-0011 全部 10 项条件、真实跨进程实验 A–E，
## 以及维护者补充验收 1–6（只读安全模式原档保护、多包故障定位与四类分流、双缺包恢复路径、
## 第一方复用与主线隔离、小屏长恢复提示滚动交互、隔离用户数据默认 user://packs 安装闭环）。

const _MAIN_SCENE := preload("res://samples/sandbox/main.tscn")
const _PAUSE_MENU_SCENE := preload("res://addons/starweave/ui/public/default_pause_save_menu.tscn")
const _SANDBOX_HUD_SCENE := preload("res://samples/sandbox/ui/sandbox_hud.tscn")
const _WORKER_SCRIPT := "res://tests/unit/packs/batch2b2_process_worker.gd"
const _RESULT_PREFIX := "BATCH2B2_RESULT_JSON:"

var _temp_dirs: Array[String] = []
var _hosts: Array[Node] = []
var _seq: int = 0


func after_each() -> void:
	for h in _hosts:
		if is_instance_valid(h):
			if h.get_parent() != null:
				h.get_parent().remove_child(h)
			h.free()
	_hosts.clear()
	for d in _temp_dirs:
		_remove_dir_recursive(d)
	_temp_dirs.clear()


func test_pack_path_resolver_discovery_order_validation_and_limits() -> void:
	var tmp := _make_temp_dir("b2b2_resolver")
	var missing_dir := tmp.path_join("not_created_yet")

	# 1. 默认目录不存在 -> 正常空列表，绝不主动创建目录
	var r_empty := PackPathResolver.resolve_from_directory(missing_dir)
	assert_true(bool(r_empty["ok"]))
	assert_eq(String(r_empty["source"]), "empty")
	assert_eq((r_empty["pack_paths"] as PackedStringArray).size(), 0)
	assert_false(DirAccess.dir_exists_absolute(missing_dir), "目录不存在时不得隐式创建目录")

	# 2. 自动发现：顶层 .zip + 含 pack.json 的子目录，按字典序稳定排序，跳过隐藏项、普通文件、无 pack.json 目录与符号链接
	var packs_dir := tmp.path_join("packs")
	DirAccess.make_dir_recursive_absolute(packs_dir)
	_write_bytes(packs_dir.path_join("z_pack.zip"), PackedByteArray([80, 75, 5, 6]))
	_write_bytes(packs_dir.path_join("a_pack.zip"), PackedByteArray([80, 75, 5, 6]))
	_write_bytes(packs_dir.path_join(".hidden.zip"), PackedByteArray([80, 75, 5, 6]))
	_write_text(packs_dir.path_join("readme.txt"), "ignore")
	DirAccess.make_dir_recursive_absolute(packs_dir.path_join("m_dir"))
	_write_text(packs_dir.path_join("m_dir/pack.json"), "{}")
	DirAccess.make_dir_recursive_absolute(packs_dir.path_join("not_a_pack_dir"))
	_write_text(packs_dir.path_join("not_a_pack_dir/notes.txt"), "x")

	var link_target := tmp.path_join("outside.zip")
	_write_bytes(link_target, PackedByteArray([80, 75, 5, 6]))
	var symlink_created := false
	if OS.get_name() == "Linux" or OS.get_name() == "macOS":
		var ln_out: Array = []
		symlink_created = (OS.execute("ln", ["-s", link_target, packs_dir.path_join("b_link.zip")], ln_out) == 0)

	var r_scan := PackPathResolver.resolve_from_directory(packs_dir)
	assert_true(bool(r_scan["ok"]))
	assert_eq(String(r_scan["source"]), "dir_scan")
	var scanned: PackedStringArray = r_scan["pack_paths"]
	assert_eq(scanned.size(), 3, "自动发现应仅包含合法 .zip 与含 pack.json 的目录并跳过符号链接/隐藏项")
	assert_eq(scanned[0].get_file(), "a_pack.zip")
	assert_eq(scanned[1].get_file(), "m_dir")
	assert_eq(scanned[2].get_file(), "z_pack.zip")

	# 3. pack_order.json 自定义顺序与 schema_version=1
	var order_path := packs_dir.path_join("pack_order.json")
	_write_text(order_path, JSON.stringify({"schema_version": 1, "enabled": ["z_pack.zip", "m_dir"]}))
	var r_ord := PackPathResolver.resolve_from_directory(packs_dir)
	assert_true(bool(r_ord["ok"]))
	assert_eq(String(r_ord["source"]), "order_file")
	var ord_paths: PackedStringArray = r_ord["pack_paths"]
	assert_eq(ord_paths.size(), 2)
	assert_eq(ord_paths[0].get_file(), "z_pack.zip")
	assert_eq(ord_paths[1].get_file(), "m_dir")

	# 4. enabled: [] 明确停用全部内容包
	_write_text(order_path, "{\"enabled\": []}")
	var r_none := PackPathResolver.resolve_from_directory(packs_dir)
	assert_true(bool(r_none["ok"]))
	assert_eq(String(r_none["source"]), "order_file")
	assert_eq((r_none["pack_paths"] as PackedStringArray).size(), 0)

	# 5. 畸形 JSON / 未知字段 / 缺失条目 / .pck / 路径穿越 / 重复项 / 符号链接 / 超体积 / 超数量均 Fail-Closed（绝不静默回退自动发现）
	_write_text(order_path, "{broken json")
	var r_bad_json := PackPathResolver.resolve_from_directory(packs_dir)
	assert_false(bool(r_bad_json["ok"]))
	assert_eq(String((r_bad_json["diagnostics"][0] as Dictionary)["code"]), "INVALID_PACK_ORDER_JSON")

	_write_text(order_path, "{\"enabled\": [], \"extra\": 1}")
	var r_unk := PackPathResolver.resolve_from_directory(packs_dir)
	assert_false(bool(r_unk["ok"]))
	assert_eq(String((r_unk["diagnostics"][0] as Dictionary)["code"]), "UNKNOWN_PACK_ORDER_KEY")

	_write_text(order_path, "{\"schema_version\": 2, \"enabled\": []}")
	var r_sv := PackPathResolver.resolve_from_directory(packs_dir)
	assert_false(bool(r_sv["ok"]))
	assert_eq(String((r_sv["diagnostics"][0] as Dictionary)["code"]), "UNSUPPORTED_PACK_ORDER_SCHEMA")

	_write_text(order_path, "{\"enabled\": [\"removed_pack.zip\"]}")
	var r_miss := PackPathResolver.resolve_from_directory(packs_dir)
	assert_false(bool(r_miss["ok"]))
	assert_eq(String((r_miss["diagnostics"][0] as Dictionary)["code"]), "MISSING_ORDERED_PACK")
	assert_eq(String((r_miss["diagnostics"][0] as Dictionary)["source_label"]), "removed_pack.zip")

	_write_bytes(packs_dir.path_join("bad.pck"), PackedByteArray([71, 68, 80, 67]))
	_write_text(order_path, "{\"enabled\": [\"bad.pck\"]}")
	var r_pck := PackPathResolver.resolve_from_directory(packs_dir)
	assert_false(bool(r_pck["ok"]))
	assert_eq(String((r_pck["diagnostics"][0] as Dictionary)["code"]), "FORBIDDEN_PCK_ARCHIVE")

	_write_text(order_path, "{\"enabled\": [\"../outside.zip\"]}")
	var r_trav := PackPathResolver.resolve_from_directory(packs_dir)
	assert_false(bool(r_trav["ok"]))
	assert_eq(String((r_trav["diagnostics"][0] as Dictionary)["code"]), "INVALID_PACK_ORDER_ENTRY")

	_write_text(order_path, "{\"enabled\": [\"a_pack.zip\", \"a_pack.zip\"]}")
	var r_dup := PackPathResolver.resolve_from_directory(packs_dir)
	assert_false(bool(r_dup["ok"]))
	assert_eq(String((r_dup["diagnostics"][0] as Dictionary)["code"]), "DUPLICATE_PACK_ORDER_ENTRY")

	_write_text(order_path, "{\"enabled\": [\"not_a_pack_dir\"]}")
	var r_nodir := PackPathResolver.resolve_from_directory(packs_dir)
	assert_false(bool(r_nodir["ok"]))
	assert_eq(String((r_nodir["diagnostics"][0] as Dictionary)["code"]), "INVALID_PACK_ORDER_DIR")

	if symlink_created:
		_write_text(order_path, "{\"enabled\": [\"b_link.zip\"]}")
		var r_sym := PackPathResolver.resolve_from_directory(packs_dir)
		assert_false(bool(r_sym["ok"]))
		assert_eq(String((r_sym["diagnostics"][0] as Dictionary)["code"]), "FORBIDDEN_SYMLINK")

	var too_many: Array[String] = []
	for i in range(PackPathResolver.MAX_PACK_ENTRIES + 1):
		too_many.append("p_%03d.zip" % i)
	_write_text(order_path, JSON.stringify({"enabled": too_many}))
	var r_lim := PackPathResolver.resolve_from_directory(packs_dir)
	assert_false(bool(r_lim["ok"]))
	assert_eq(String((r_lim["diagnostics"][0] as Dictionary)["code"]), "PACK_ENTRY_LIMIT_EXCEEDED")

	var oversized := "{\"enabled\": []}" + " ".repeat(PackPathResolver.MAX_ORDER_FILE_BYTES)
	_write_text(order_path, oversized)
	var r_big := PackPathResolver.resolve_from_directory(packs_dir)
	assert_false(bool(r_big["ok"]))
	assert_eq(String((r_big["diagnostics"][0] as Dictionary)["code"]), "PACK_ORDER_FILE_TOO_LARGE")

	# 6. 删除 pack_order.json 恢复自动发现
	DirAccess.remove_absolute(order_path)
	var r_restored := PackPathResolver.resolve_from_directory(packs_dir)
	assert_true(bool(r_restored["ok"]))
	assert_eq(String(r_restored["source"]), "dir_scan")
	assert_eq((r_restored["pack_paths"] as PackedStringArray).size(), 3)

	# 7. resolve_launch_packs 配置优先级
	var p_dis := PackPathResolver.resolve_launch_packs(PackedStringArray([packs_dir.path_join("a_pack.zip")]), packs_dir, PackedStringArray(), true)
	assert_true(bool(p_dis["ok"]) and String(p_dis["source"]) == "disabled" and (p_dis["pack_paths"] as PackedStringArray).is_empty())

	var p_cli_dis := PackPathResolver.resolve_launch_packs(PackedStringArray([packs_dir.path_join("a_pack.zip")]), packs_dir, PackedStringArray(["--disable-packs"]), false)
	assert_true(bool(p_cli_dis["ok"]) and String(p_cli_dis["source"]) == "disabled")

	var p_exp := PackPathResolver.resolve_launch_packs(PackedStringArray([packs_dir.path_join("z_pack.zip")]), packs_dir, PackedStringArray(["--packs-dir=" + missing_dir]), false)
	assert_true(bool(p_exp["ok"]) and String(p_exp["source"]) == "explicit_paths" and (p_exp["pack_paths"] as PackedStringArray).size() == 1)

	var p_cli_dir := PackPathResolver.resolve_launch_packs(PackedStringArray(), missing_dir, PackedStringArray(["--packs-dir=" + packs_dir]), false)
	assert_true(bool(p_cli_dir["ok"]) and String(p_cli_dir["source"]) == "dir_scan" and (p_cli_dir["pack_paths"] as PackedStringArray).size() == 3)

	var p_bad_cli := PackPathResolver.resolve_launch_packs(PackedStringArray(), packs_dir, PackedStringArray(["--packs-dir="]), false)
	assert_false(bool(p_bad_cli["ok"]))
	assert_eq(String((p_bad_cli["diagnostics"][0] as Dictionary)["code"]), "INVALID_CLI_PACKS_DIR")


func test_experiment_a_full_player_expansion_loop_cross_process() -> void:
	var tmp := _make_temp_dir("b2b2_exp_a")
	var packs_dir := tmp.path_join("packs")
	var save_dir := tmp.path_join("saves")
	DirAccess.make_dir_recursive_absolute(packs_dir)
	DirAccess.make_dir_recursive_absolute(save_dir)

	var zip_path := packs_dir.path_join("pack_exp_a.zip")
	assert_true(_export_exp_a_pack(zip_path), "实验 A 完整玩家扩展包应成功导出")

	# 真实独立进程 1：进房 -> 条件门阻挡 -> 对话+自定义动作 -> 重复对话零重奖 -> 一次性宝箱 -> 条件门放行 -> 授权 duel 遭遇结算 -> 保存退出
	var p1 := _run_worker("exp_a_p1", {"packs-dir": packs_dir, "save-dir": save_dir})
	assert_true(bool(p1.get("ok", false)), "实验 A 进程 1 应全流程成功：%s" % JSON.stringify(p1))
	assert_true(bool(p1.get("entered_shrine", false)), "应经村庄北门进入玩家神殿大厅")
	assert_eq(String(p1.get("locked_map", "")), "pack_exp_a:shrine_hall", "未拿秘钥前触碰条件门应停留大厅")
	assert_true(String(p1.get("locked_toast", "")).contains("内殿大门紧锁"), "条件门锁应展示作者配置的门锁提示")
	assert_true(bool(p1.get("dlg_started", false)), "应成功开启玩家声明式对话")
	assert_eq(int(p1.get("hp_after_talk", -1)), 18, "对话中调用作者开放的 sandbox_heal_party(8) 应将 HP 从 10 恢复至 18")
	assert_eq(int(p1.get("hp_after_repeat_talk", -1)), 18, "重复与守殿人交谈不得重复触发 +8 治疗")
	assert_eq(String(p1.get("stage_after_talk", "")), "seeking_key", "对话正常完成后应经 dialogue_ended 事件推进任务至 seeking_key")
	assert_eq(int(p1.get("key_count_1", -1)), 1, "首次开箱应获得 1 枚秘钥")
	assert_eq(int(p1.get("key_count_2", -1)), 1, "重复交互同一宝箱不得重复发奖")
	assert_eq(String(p1.get("stage_after_pickup", "")), "ready_trial", "拾取宝箱事件应推进任务至 ready_trial")
	assert_true(String(p1.get("repeat_toast", "")).contains("空箱"), "重复交互应展示 already_taken_text")
	assert_true(bool(p1.get("entered_sanctum", false)), "拿到秘钥后条件门应放行切入内殿")
	assert_true(bool(p1.get("battle_started", false)), "遭遇区域应触发授权战斗")
	assert_eq(String(p1.get("active_battle_mode", "")), "duel", "应实际调用作者开放的 duel 战斗玩法")
	assert_eq(String(p1.get("map_after_battle", "")), "pack_exp_a:inner_sanctum", "战后应返回玩家内殿")
	assert_true(bool(p1.get("trial_cleared", false)), "遭遇清除旗标应随统一战斗结算原子提交")
	assert_eq(String(p1.get("stage_after_battle", "")), "completed", "战胜后应经 encounter_victory 事件推进任务至 completed")
	assert_eq(int(p1.get("hp_after_battle", -1)), 23, "任务完结动作 sandbox_heal_party(5) 应使 HP 达到 23")
	assert_eq(int(p1.get("xp_before_battle", -1)), 0, "实验 A 试炼战前经验基线应为 0")
	assert_eq(int(p1.get("gold_before_battle", -1)), 0, "实验 A 试炼战前金币基线应为 0")
	assert_eq(int(p1.get("xp_after_battle", -1)), 15, "战胜试炼傀儡应精确获得 15 点经验（防漏发或重复发放）")
	assert_eq(int(p1.get("gold_after_battle", -1)), 9, "战胜试炼傀儡应精确获得 9 枚金币（防漏发或重复发放）")

	# 真实独立进程 2：全新进程读档恢复并复验全部状态、防重领/清除态以及完成后自由往返
	var p2 := _run_worker("exp_a_p2", {"packs-dir": packs_dir, "save-dir": save_dir})
	assert_true(bool(p2.get("ok", false)), "实验 A 进程 2 跨进程读档应成功：%s" % JSON.stringify(p2))
	assert_eq(String(p2.get("map_id", "")), "pack_exp_a:inner_sanctum")
	assert_true(absf(float(p2.get("pos_x", 0.0)) - 140.0) <= 6.0 and absf(float(p2.get("pos_y", 0.0)) - 200.0) <= 6.0, "跨进程读档应准确恢复保存坐标")
	assert_true(bool(p2.get("zone_found", false)), "跨进程恢复后应找到重建的 EncounterZone2D 节点")
	assert_false(bool(p2.get("zone_enabled", true)), "跨进程恢复后已清除遭遇区域应保持禁用")
	assert_false(bool(p2.get("retriggered_battle", true)), "跨进程恢复后步入已清除遭遇区域不得重新开战")
	assert_eq(String(p2.get("stage", "")), "completed")
	assert_true(bool(p2.get("met_keeper", false)) and bool(p2.get("key_found", false)) and bool(p2.get("trial_cleared", false)))
	assert_eq(int(p2.get("hp", -1)), 23)
	assert_eq(int(p2.get("xp", -1)), 15, "跨进程读档、踩踏已清除区域并往返后经验应精确保持 15")
	assert_eq(int(p2.get("gold", -1)), 9, "跨进程读档、踩踏已清除区域并往返后金币应精确保持 9")
	assert_true(bool(p2.get("returned_hall", false)), "任务完成后应能经返回门回到大厅")
	assert_true(bool(p2.get("reentered_sanctum", false)), "任务完成后条件门仍应放行往返内殿，不产生死路")
	assert_eq(int(p2.get("key_after_recheck", -1)), 1, "跨进程重启回大厅再开箱仍防重领")
	assert_true(String(p2.get("chest_toast", "")).contains("空箱"))

	# 逆序自由探索跨进程闭环（复用同一 pack_exp_a.zip）：先开宝箱拿钥匙 -> 未交谈被条件门阻挡 -> 再与 NPC 交谈直达 ready_trial -> 中间阶段跨进程读档完成试炼与往返
	var save_dir_rev := tmp.path_join("saves_rev")
	DirAccess.make_dir_recursive_absolute(save_dir_rev)
	var rev1 := _run_worker("exp_a_reverse_p1", {"packs-dir": packs_dir, "save-dir": save_dir_rev})
	assert_true(bool(rev1.get("ok", false)), "实验 A 逆序进程 1 应成功：%s" % JSON.stringify(rev1))
	assert_true(bool(rev1.get("entered_shrine", false)))
	assert_eq(int(rev1.get("key_after_early_pickup", -1)), 1, "自由探索先开宝箱应正常取得 1 枚秘钥")
	assert_eq(String(rev1.get("stage_after_early_pickup", "")), "start", "未交谈前任务应停留在 start")
	assert_eq(String(rev1.get("gate_blocked_map", "")), "pack_exp_a:shrine_hall", "仅持钥匙但尚未接任务时条件门必须阻挡提前试炼")
	assert_true(String(rev1.get("gate_blocked_toast", "")).contains("内殿大门紧锁"))
	assert_true(bool(rev1.get("dlg_started", false)))
	assert_eq(String(rev1.get("stage_after_talk", "")), "ready_trial", "持钥匙后再与守殿人交谈应直接识别并推进至 ready_trial，避免卡死")
	assert_eq(int(rev1.get("hp_after_talk", -1)), 18, "首次与守殿人交谈应正常触发 +8 治疗")
	assert_eq(int(rev1.get("hp_after_repeat_talk", -1)), 18, "逆序流程重复与守殿人交谈不得重复治疗")
	assert_eq(int(rev1.get("key_after_repeat", -1)), 1, "逆序流程重复开箱不得重复发钥匙")
	assert_true(String(rev1.get("chest_repeat_toast", "")).contains("空箱"))

	var rev2 := _run_worker("exp_a_reverse_p2", {"packs-dir": packs_dir, "save-dir": save_dir_rev})
	assert_true(bool(rev2.get("ok", false)), "实验 A 逆序进程 2（ready_trial 中间阶段跨进程恢复）应成功：%s" % JSON.stringify(rev2))
	assert_eq(String(rev2.get("restored_map", "")), "pack_exp_a:shrine_hall")
	assert_eq(String(rev2.get("restored_stage", "")), "ready_trial", "跨进程重启后应完整恢复关键中间阶段 ready_trial")
	assert_eq(int(rev2.get("restored_key", -1)), 1)
	assert_eq(int(rev2.get("restored_hp", -1)), 18)
	assert_eq(int(rev2.get("restored_xp", -1)), 0, "逆序中间阶段读档战前经验基线应为 0")
	assert_eq(int(rev2.get("restored_gold", -1)), 0, "逆序中间阶段读档战前金币基线应为 0")
	assert_true(bool(rev2.get("entered_sanctum", false)), "中间阶段恢复后条件门应正常放行进内殿")
	assert_true(bool(rev2.get("battle_started", false)))
	assert_eq(String(rev2.get("final_stage", "")), "completed", "逆序跨进程恢复后战胜试炼傀儡应正常完结任务")
	assert_true(bool(rev2.get("trial_cleared", false)))
	assert_eq(int(rev2.get("final_hp", -1)), 23)
	assert_eq(int(rev2.get("final_xp", -1)), 15, "逆序跨进程恢复后战胜试炼傀儡应精确获得 15 点经验")
	assert_eq(int(rev2.get("final_gold", -1)), 9, "逆序跨进程恢复后战胜试炼傀儡应精确获得 9 枚金币")
	assert_true(bool(rev2.get("back_hall", false)) and bool(rev2.get("back_sanctum", false)), "逆序完结后大厅与内殿仍应可自由往返")
	assert_false(bool(rev2.get("retriggered", true)), "完结后再次步入试炼区不得重触发战斗")
	assert_eq(int(rev2.get("revisit_xp", -1)), 15, "完结后往返并重访已清除试炼区不得再次增加经验")
	assert_eq(int(rev2.get("revisit_gold", -1)), 9, "完结后往返并重访已清除试炼区不得再次增加金币")


func test_experiment_b_second_independent_pack_zero_hardcoding() -> void:
	var tmp := _make_temp_dir("b2b2_exp_b")
	var packs_dir := tmp.path_join("packs")
	var save_dir := tmp.path_join("saves")
	DirAccess.make_dir_recursive_absolute(packs_dir)
	DirAccess.make_dir_recursive_absolute(save_dir)

	assert_true(_export_exp_b_vault_pack(packs_dir.path_join("pack_vault.zip")), "实验 B 独立藏宝室包应成功导出")

	var p1 := _run_worker("exp_b_p1", {"packs-dir": packs_dir, "save-dir": save_dir})
	assert_true(bool(p1.get("ok", false)), "实验 B 进程 1 应成功：%s" % JSON.stringify(p1))
	assert_true(bool(p1.get("entered_vault", false)))
	assert_eq(int(p1.get("coin_1", -1)), 1)
	assert_eq(String(p1.get("quest_stage", "")), "done")
	assert_true(bool(p1.get("returned_village", false)))

	var p2 := _run_worker("exp_b_p2", {"packs-dir": packs_dir, "save-dir": save_dir})
	assert_true(bool(p2.get("ok", false)), "实验 B 进程 2 跨进程读档应成功：%s" % JSON.stringify(p2))
	assert_eq(String(p2.get("loaded_map", "")), "base:village")
	assert_eq(int(p2.get("coin_after_recheck", -1)), 1, "未配 pickup_flag 的默认房间持久化宝箱跨进程仍防重领")
	assert_eq(String(p2.get("quest_stage", "")), "done")
	assert_true(String(p2.get("repeat_toast", "")).contains("已经拿过"))


func test_experiment_c_override_order_in_combat_and_save_order_mismatch() -> void:
	var tmp := _make_temp_dir("b2b2_exp_c")
	var packs_dir := tmp.path_join("packs")
	var save_dir := tmp.path_join("saves")
	DirAccess.make_dir_recursive_absolute(packs_dir)
	DirAccess.make_dir_recursive_absolute(save_dir)

	assert_true(_export_herb_override_pack("pack_herb10", 10, packs_dir.path_join("pack_herb10.zip")))
	assert_true(_export_herb_override_pack("pack_herb20", 20, packs_dir.path_join("pack_herb20.zip")))

	# 顺位 [pack_herb10, pack_herb20] -> 后者覆盖前者，真实战斗内使用药草应治疗 +20（HP 2 -> 22）
	_write_text(packs_dir.path_join("pack_order.json"), JSON.stringify({"enabled": ["pack_herb10.zip", "pack_herb20.zip"]}))
	var p1 := _run_worker("exp_c_p1", {"packs-dir": packs_dir, "save-dir": save_dir})
	assert_true(bool(p1.get("ok", false)), "实验 C 进程 1 应成功：%s" % JSON.stringify(p1))
	assert_eq(int(p1.get("hp_before", -1)), 2)
	assert_eq(int(p1.get("hp_after_use", -1)), 22, "顺位 [10, 20] 下真实战斗使用 base:herb 应恢复至 22")
	assert_eq(int(p1.get("heal_delta", -1)), 20)
	assert_eq(int(p1.get("herbs_left", -1)), 0)

	var save_file := save_dir.path_join("slots/slot_1.json")
	var bytes_before := FileAccess.get_file_as_bytes(save_file)
	assert_true(bytes_before.size() > 0)

	# 调换顺位为 [pack_herb20, pack_herb10] -> 旧档必须报顺序不匹配且保护原档；新开战真实治疗应变为 +10（HP 2 -> 12）
	_write_text(packs_dir.path_join("pack_order.json"), JSON.stringify({"enabled": ["pack_herb20.zip", "pack_herb10.zip"]}))
	var p2 := _run_worker("exp_c_p2", {"packs-dir": packs_dir, "save-dir": save_dir})
	assert_true(bool(p2.get("ok", false)), "实验 C 进程 2 应成功：%s" % JSON.stringify(p2))
	assert_false(bool(p2.get("load_ok", true)))
	assert_eq(String(p2.get("load_code", "")), SaveOperationResult.CODE_PACK_ORDER_MISMATCH)
	var title_st := String(p2.get("title_status", ""))
	assert_true(title_st.contains("pack_herb10@1.0.0 -> pack_herb20@1.0.0"), "标题恢复提示应列出存档期望顺位：%s" % title_st)
	assert_true(title_st.contains("原档已完整保留"), "应明确告知原档未覆盖")
	assert_eq(FileAccess.get_file_as_bytes(save_file), bytes_before, "改序读档失败不得改动原档字节")
	assert_eq(int(p2.get("hp_before", -1)), 2)
	assert_eq(int(p2.get("hp_after_use", -1)), 12, "反序 [20, 10] 下真实战斗使用 base:herb 应恢复至 12")
	assert_eq(int(p2.get("heal_delta", -1)), 10)


func test_experiment_d_resourcepack_presentation_override_and_removal() -> void:
	var tmp := _make_temp_dir("b2b2_exp_d")
	var packs_dir := tmp.path_join("packs")
	var save_dir := tmp.path_join("saves")
	DirAccess.make_dir_recursive_absolute(packs_dir)
	DirAccess.make_dir_recursive_absolute(save_dir)

	var rp_zip := packs_dir.path_join("pack_visuals.zip")
	assert_true(_create_presentation_resourcepack(rp_zip), "实验 D 纯表现资源包应成功构建")

	# 进程 1：启用 resourcepack -> 核对第一方精灵/装饰/战斗图集与三首 BGM 全部替换为新资产，且雾灯切换、补给箱、切洞、开战恢复均保持正确
	var p1 := _run_worker("exp_d_p1", {"packs-dir": packs_dir, "save-dir": save_dir})
	assert_true(bool(p1.get("ok", false)), "实验 D 进程 1 应成功：%s" % JSON.stringify(p1))
	assert_true(bool(p1.get("village_bgm_is_wav", false)) and String(p1.get("village_bgm_id", "")) == "village")
	assert_eq(String(p1.get("player_px", "")), "51,204,102", "主角精灵应使用资源包替换贴图")
	assert_eq(String(p1.get("decor_px", "")), "51,204,102", "场景装饰精灵应使用资源包替换贴图")
	assert_eq(String(p1.get("soul_px", "")), "51,204,102", "战斗心魂图集应使用资源包替换贴图")
	assert_eq(String(p1.get("lantern_px_lit", "")), "51,204,102", "点亮雾灯后不得覆盖资源包替换贴图")
	assert_eq(String(p1.get("lantern_px_off", "")), "51,204,102", "熄灭雾灯后不得覆盖资源包替换贴图")
	assert_true(bool(p1.get("lantern_region_changed", false)), "雾灯亮灭 region_rect 应正常切换")
	assert_eq(String(p1.get("crate_px", "")), "51,204,102", "打开补给箱后贴图保持替换")
	assert_eq(int(p1.get("herbs_after_crate", -1)), 2, "补给箱玩法逻辑保持不变")
	assert_true(bool(p1.get("cavern_bgm_is_wav", false)) and String(p1.get("cavern_bgm_id", "")) == "cavern")
	assert_true(bool(p1.get("battle_bgm_is_wav", false)) and String(p1.get("battle_bgm_id", "")) == "battle")
	assert_true(bool(p1.get("restored_cavern_is_wav", false)) and String(p1.get("restored_cavern_bgm_id", "")) == "cavern")
	assert_eq(String(p1.get("reenter_lantern_px", "")), "51,204,102", "离房重进后雾灯贴图保持替换")

	# 进程 2：移除纯表现 resourcepack 后重启 -> 原存档必须正常读取（绝不阻断），所有贴图与 BGM 完整恢复原生资产
	DirAccess.remove_absolute(rp_zip)
	var p2 := _run_worker("exp_d_p2", {"packs-dir": packs_dir, "save-dir": save_dir})
	assert_true(bool(p2.get("ok", false)), "实验 D 进程 2 移除资源包后读档必须成功：%s" % JSON.stringify(p2))
	assert_eq(String(p2.get("map_id", "")), "base:village")
	assert_true(bool(p2.get("lantern_lit", false)), "房间自定义雾灯点亮状态应完整恢复")
	assert_eq(int(p2.get("herbs", -1)), 2)
	assert_true(String(p2.get("lantern_native_path", "")).ends_with("kenney_1bit_colored_transparent.png"))
	assert_true(String(p2.get("decor_native_path", "")).ends_with("kenney_1bit_colored_transparent.png"))
	assert_true(String(p2.get("soul_native_path", "")).ends_with("kenney_1bit_colored_transparent.png"))
	assert_true(bool(p2.get("bgm_is_ogg", false)) and String(p2.get("bgm_id", "")) == "village")

	# 部分尺寸图集动态状态验证（64×256 / 144×256 / 160×256）：
	# 核对动态对象在熄灭/点亮/再熄灭、关闭/打开/重复、离房重进、跨进程读档及移包后的贴图来源、尺寸与 region_rect 包含关系，同时保留兼容对象替换能力
	var partial_cases: Array[Dictionary] = [
		{"tag": "64x256", "size": Vector2i(64, 256), "lantern_replaced": false, "crate_replaced": false, "pedestal_replaced": true},
		{"tag": "144x256", "size": Vector2i(144, 256), "lantern_replaced": true, "crate_replaced": false, "pedestal_replaced": true},
		{"tag": "160x256", "size": Vector2i(160, 256), "lantern_replaced": true, "crate_replaced": true, "pedestal_replaced": true},
	]
	for pc in partial_cases:
		var tag := String(pc["tag"])
		var sz := pc["size"] as Vector2i
		var exp_l := bool(pc["lantern_replaced"])
		var exp_c := bool(pc["crate_replaced"])
		var exp_p := bool(pc["pedestal_replaced"])
		var p_dir := tmp.path_join("packs_" + tag)
		var s_dir := tmp.path_join("saves_" + tag)
		DirAccess.make_dir_recursive_absolute(p_dir)
		DirAccess.make_dir_recursive_absolute(s_dir)
		var part_zip := p_dir.path_join("pack_part_%s.zip" % tag)
		assert_true(_create_presentation_resourcepack(part_zip, sz, Color(0.2, 0.8, 0.4, 1.0), "pack_part_" + tag))

		var pp1 := _run_worker("exp_d_partial_p1", {"packs-dir": p_dir, "save-dir": s_dir})
		assert_true(bool(pp1.get("ok", false)), "部分图集 %s 进程 1 应成功：%s" % [tag, JSON.stringify(pp1)])
		assert_eq(int(pp1.get("herbs_1", -1)), 2, "部分图集 %s 不得影响补给箱药草发放" % tag)
		assert_eq(int(pp1.get("herbs_2", -1)), 2, "部分图集 %s 重复开箱不得重发药草" % tag)
		for l_key in ["init_lantern", "lit_lantern", "off2_lantern", "reenter_lantern"]:
			_assert_sprite_tex_state(pp1[l_key] as Dictionary, exp_l, sz, "%s.%s" % [tag, l_key])
		assert_eq(float((pp1["init_lantern"] as Dictionary)["region_x"]), 48.0)
		assert_eq(float((pp1["lit_lantern"] as Dictionary)["region_x"]), 64.0)
		assert_eq(float((pp1["off2_lantern"] as Dictionary)["region_x"]), 48.0)
		for c_key in ["init_crate", "open_crate", "repeat_crate", "reenter_crate"]:
			_assert_sprite_tex_state(pp1[c_key] as Dictionary, exp_c, sz, "%s.%s" % [tag, c_key])
		assert_eq(float((pp1["init_crate"] as Dictionary)["region_x"]), 128.0)
		assert_eq(float((pp1["open_crate"] as Dictionary)["region_x"]), 144.0)
		for p_key in ["init_pedestal", "reenter_pedestal"]:
			_assert_sprite_tex_state(pp1[p_key] as Dictionary, exp_p, sz, "%s.%s" % [tag, p_key])
		_assert_sprite_tex_state(pp1["init_player"] as Dictionary, false, sz, "%s.init_player" % tag)

		# 跨进程保留该部分图集读档恢复（已点亮雾灯 + 已打开补给箱）
		var pp2 := _run_worker("exp_d_partial_p2", {"packs-dir": p_dir, "save-dir": s_dir})
		assert_true(bool(pp2.get("ok", false)), "部分图集 %s 进程 2 读档应成功：%s" % [tag, JSON.stringify(pp2)])
		assert_true(bool(pp2.get("lantern_lit", false)) and bool(pp2.get("crate_opened", false)) and int(pp2.get("herbs", -1)) == 2)
		_assert_sprite_tex_state(pp2["lantern"] as Dictionary, exp_l, sz, "%s.loaded_lantern" % tag)
		_assert_sprite_tex_state(pp2["crate"] as Dictionary, exp_c, sz, "%s.loaded_crate" % tag)
		_assert_sprite_tex_state(pp2["pedestal"] as Dictionary, exp_p, sz, "%s.loaded_pedestal" % tag)

		# 移除部分尺寸图集资源包后重启读档 -> 全部恢复原生贴图且已点亮/已打开状态完整保留
		if tag == "144x256":
			DirAccess.remove_absolute(part_zip)
			var pp3 := _run_worker("exp_d_partial_p2", {"packs-dir": p_dir, "save-dir": s_dir})
			assert_true(bool(pp3.get("ok", false)), "移除 144x256 资源包后读档应成功：%s" % JSON.stringify(pp3))
			assert_true(bool(pp3.get("lantern_lit", false)) and bool(pp3.get("crate_opened", false)) and int(pp3.get("herbs", -1)) == 2)
			_assert_sprite_tex_state(pp3["lantern"] as Dictionary, false, sz, "144x256_removed.lantern")
			_assert_sprite_tex_state(pp3["crate"] as Dictionary, false, sz, "144x256_removed.crate")
			_assert_sprite_tex_state(pp3["pedestal"] as Dictionary, false, sz, "144x256_removed.pedestal")

	# 实验 D 第二部分：玩家自有表现资源包（独立 resourcepack，玩法包零依赖）+ 瓦片碰撞层 + 房间/战斗 BGM -> 仅移包跨进程恢复并完成任务与战斗
	var pa_packs := tmp.path_join("packs_player_art")
	var pa_saves := tmp.path_join("saves_player_art")
	DirAccess.make_dir_recursive_absolute(pa_packs)
	DirAccess.make_dir_recursive_absolute(pa_saves)
	var pa_dp_zip := pa_packs.path_join("01_pack_exp_a_art.zip")
	var pa_rp_zip := pa_packs.path_join("02_pack_art_rp.zip")
	assert_true(_export_exp_a_pack(pa_dp_zip, true), "带自有表现资源引用的玩家玩法包应成功导出")
	assert_true(_create_player_own_resourcepack(pa_rp_zip), "独立玩家表现资源包应成功构建")

	var pa1 := _run_worker("exp_d_player_art_p1", {"packs-dir": pa_packs, "save-dir": pa_saves})
	assert_true(bool(pa1.get("ok", false)), "玩家自有表现包进程 1 应成功：%s" % JSON.stringify(pa1))
	assert_true(bool(pa1.get("entered_shrine", false)) and bool(pa1.get("entered_sanctum", false)))
	var w1 := pa1["walls_info"] as Dictionary
	assert_true(bool(w1.get("found", false)), "玩家房间应重建带碰撞瓦片层 SolidWalls")
	assert_eq(int(w1.get("used_cells", 0)), 4)
	assert_eq(String(w1.get("px", "")), "102,51,204", "玩家房间 SolidWalls 应使用独立资源包自定义图集")
	assert_true(int(w1.get("phys_layers", 0)) >= 1 and bool(w1.get("has_poly", false)), "玩家房间 SolidWalls 必须保留物理碰撞层与碰撞多边形")
	assert_eq(String(pa1.get("room_bgm_id", "")), "pack_art_rp:bgm/shrine_room")
	assert_true(bool(pa1.get("room_bgm_is_wav", false)), "玩家房间应播放独立资源包 WAV 音乐")
	assert_true(bool(pa1.get("battle_started", false)))
	assert_eq(String(pa1.get("battle_bgm_id", "")), "pack_art_rp:bgm/shrine_battle")
	assert_true(bool(pa1.get("battle_bgm_is_wav", false)), "玩家遭遇应切至独立资源包战斗 WAV 音乐")
	assert_eq(String(pa1.get("restored_room_bgm_id", "")), "pack_art_rp:bgm/shrine_room")
	assert_true(bool(pa1.get("restored_room_bgm_is_wav", false)), "战后应正确恢复玩家房间音乐")
	assert_eq(String(pa1.get("stage_saved", "")), "ready_trial")

	# 仅移除独立玩家表现 resourcepack，保留玩法包 -> 全新进程读档恢复、图集回退碰撞完好、缺可选音乐不阻断并完成试炼任务
	DirAccess.remove_absolute(pa_rp_zip)
	var pa2 := _run_worker("exp_d_player_art_p2", {"packs-dir": pa_packs, "save-dir": pa_saves})
	assert_true(bool(pa2.get("ok", false)), "仅移除玩家表现包后全新进程读档必须成功：%s" % JSON.stringify(pa2))
	assert_eq(String(pa2.get("restored_map", "")), "pack_exp_a:shrine_hall")
	assert_true(absf(float(pa2.get("pos_x", 0.0)) - 140.0) <= 6.0 and absf(float(pa2.get("pos_y", 0.0)) - 160.0) <= 6.0)
	assert_eq(String(pa2.get("restored_stage", "")), "ready_trial")
	assert_eq(int(pa2.get("restored_key", -1)), 1)
	assert_eq(int(pa2.get("restored_xp", -1)), 0, "移除表现包读档战前经验基线应为 0")
	assert_eq(int(pa2.get("restored_gold", -1)), 0, "移除表现包读档战前金币基线应为 0")
	var w2 := pa2["walls_info"] as Dictionary
	assert_true(bool(w2.get("found", false)) and int(w2.get("used_cells", 0)) == 4)
	assert_ne(String(w2.get("px", "")), "102,51,204", "移除玩家表现包后瓦片图集应回退默认占位纹理")
	assert_ne(String(w2.get("px", "")), "null")
	assert_true(int(w2.get("phys_layers", 0)) >= 1 and bool(w2.get("has_poly", false)), "移除表现包回退图集后物理碰撞层与多边形必须保持完整")
	assert_true(bool(pa2.get("entered_sanctum", false)) and bool(pa2.get("battle_started", false)), "缺少可选音乐不得阻断探索与战斗")
	assert_eq(String(pa2.get("final_stage", "")), "completed", "移除表现包后应能正常完成试炼任务")
	assert_true(bool(pa2.get("trial_cleared", false)))
	assert_eq(int(pa2.get("final_hp", -1)), 23)
	assert_eq(int(pa2.get("final_xp", -1)), 15, "移除表现包后战胜试炼傀儡应精确获得 15 点经验")
	assert_eq(int(pa2.get("final_gold", -1)), 9, "移除表现包后战胜试炼傀儡应精确获得 9 枚金币")

	# 额外核验：损坏/过小尺寸资源包在进入房间时安全回退原生贴图与 BGM，绝不阻断正常游玩
	var bad_rp := packs_dir.path_join("pack_bad_visuals.zip")
	assert_true(_create_corrupt_presentation_resourcepack(bad_rp))
	var tree := Engine.get_main_loop() as SceneTree
	var bad_main := _MAIN_SCENE.instantiate() as Node2D
	bad_main.set("packs_dir_override", packs_dir)
	bad_main.set("save_dir_override", tmp.path_join("saves_bad_rp"))
	bad_main.set("skip_title_on_ready", true)
	bad_main.set("map_transition_fade_sec", 0.0)
	tree.root.add_child(bad_main)
	_hosts.append(bad_main)
	var bad_rt := bad_main.get("runtime") as GameRuntime
	assert_true(bad_rt != null and bad_rt.is_booted(), "损坏表现资源包不得阻断游戏启动")
	await _wait_for_map(tree, bad_rt.exploration, "base:village")
	var bad_v := bad_rt.exploration.get_active_room()
	assert_true(((bad_v.get_node("Player/Sprite") as Sprite2D).texture.resource_path).ends_with("kenney_1bit_colored_transparent.png"), "过小/损坏贴图应安全回退原生贴图")
	var bad_bgm := bad_rt.audio.get_node("BgmPlayer") as AudioStreamPlayer
	assert_true(bad_bgm != null and bad_bgm.stream is AudioStreamOggVorbis, "损坏音频应安全回退原生 OGG")


func test_experiment_e_and_supp1_supp2_supp3_missing_pack_boot_diag_and_readonly_safe_mode() -> void:
	var tmp := _make_temp_dir("b2b2_exp_e")
	var packs_dir := tmp.path_join("packs")
	var save_dir := tmp.path_join("saves")
	DirAccess.make_dir_recursive_absolute(packs_dir)
	DirAccess.make_dir_recursive_absolute(save_dir)

	var backup_zip := tmp.path_join("stash_pack_exp_a.zip")
	assert_true(_export_exp_a_pack(backup_zip))
	var active_zip := packs_dir.path_join("pack_exp_a.zip")
	_write_bytes(active_zip, FileAccess.get_file_as_bytes(backup_zip))
	var order_path := packs_dir.path_join("pack_order.json")
	var order_raw := JSON.stringify({"enabled": ["pack_exp_a.zip"]})
	_write_text(order_path, order_raw)

	# 进程 1：安装必要 datapack 进房拾取并连续保存两次（生成含实际进度的主档与 .bak 备份）
	var p1 := _run_worker("exp_e_p1", {"packs-dir": packs_dir, "save-dir": save_dir})
	assert_true(bool(p1.get("ok", false)), "实验 E 进程 1 应成功：%s" % JSON.stringify(p1))
	assert_eq(int(p1.get("relic_key", -1)), 1)

	var primary_path := save_dir.path_join("slots/slot_1.json")
	var bak_path := save_dir.path_join("slots/slot_1.json.bak")
	assert_true(FileAccess.file_exists(primary_path) and FileAccess.file_exists(bak_path), "应同时存在主档与单代 .bak 备份")
	var primary_bytes := FileAccess.get_file_as_bytes(primary_path)
	var bak_bytes := FileAccess.get_file_as_bytes(bak_path)
	assert_true(primary_bytes.size() > 0 and bak_bytes.size() > 0 and primary_bytes != bak_bytes)

	# 进程 2A（补充验收 3 场景 A + 补充验收 1 只读安全模式）：移除 ZIP 但 pack_order.json 仍引用它
	DirAccess.remove_absolute(active_zip)
	var p2a := _run_worker("exp_e_p2_scene_a_safe_mode", {"packs-dir": packs_dir, "save-dir": save_dir})
	assert_true(bool(p2a.get("ok", false)), "实验 E 进程 2A（场景 A + 安全模式）应通过：%s" % JSON.stringify(p2a))
	assert_eq(String(p2a.get("fail_kind", "")), "pack_config")
	assert_true(bool(p2a.get("boot_err_vis", false)) and bool(p2a.get("safe_btn_vis", false)))
	assert_true(String(p2a.get("err_text", "")).contains("pack_exp_a.zip") and String(p2a.get("err_text", "")).contains("MISSING_ORDERED_PACK"))
	assert_eq(FileAccess.get_file_as_string(order_path), order_raw, "安全模式绝不得擅自修改 pack_order.json")
	assert_false(bool(p2a.get("load_ok", true)))
	assert_eq(String(p2a.get("load_code", "")), SaveOperationResult.CODE_PACK_MISMATCH)
	assert_true(String(p2a.get("recovery_text", "")).contains("pack_exp_a@1.0.0"), "安全模式读档失败应展示完整恢复信息")
	assert_true(String(p2a.get("pause_status", "")).contains("只读安全模式"), "暂停菜单保存应被只读安全模式拦截并清晰提示")
	assert_true(String(p2a.get("pedestal_toast_1", "")).contains("只读安全模式"), "存档石碑第 1 次保存应被只读拦截")
	assert_true(String(p2a.get("pedestal_toast_2", "")).contains("只读安全模式"), "存档石碑第 2 次保存应被只读拦截")
	assert_eq(int(p2a.get("direct_save_err", OK)), ERR_UNAUTHORIZED)
	assert_eq(FileAccess.get_file_as_bytes(primary_path), primary_bytes, "只读安全模式下原主档字节必须 100% 保持原样")
	assert_eq(FileAccess.get_file_as_bytes(bak_path), bak_bytes, "只读安全模式下 .bak 备份字节必须 100% 保持原样")

	# 进程 2B（补充验收 3 场景 B）：合法更新配置停用缺包，正常进标题后读档触发 PACK_MISMATCH 与完整恢复提示
	_write_text(order_path, "{\"enabled\": []}")
	var p2b := _run_worker("exp_e_p2_scene_b_empty", {"packs-dir": packs_dir, "save-dir": save_dir})
	assert_true(bool(p2b.get("ok", false)), "实验 E 进程 2B（场景 B 合法空包集读档）应通过：%s" % JSON.stringify(p2b))
	assert_true(bool(p2b.get("title_vis", false)) and not bool(p2b.get("is_safe", true)))
	assert_false(bool(p2b.get("load_ok", true)))
	assert_eq(String(p2b.get("load_code", "")), SaveOperationResult.CODE_PACK_MISMATCH)
	var ts2b := String(p2b.get("title_status", ""))
	assert_true(ts2b.contains("pack_exp_a@1.0.0") and ts2b.contains("原档已完整保留"))
	assert_eq(FileAccess.get_file_as_bytes(primary_path), primary_bytes)
	assert_eq(FileAccess.get_file_as_bytes(bak_path), bak_bytes)

	# 进程 3：放回原包并恢复 pack_order.json -> 正常读档恢复全部进度，且正常写档能力完全恢复
	_write_bytes(active_zip, FileAccess.get_file_as_bytes(backup_zip))
	_write_text(order_path, order_raw)
	var p3 := _run_worker("exp_e_p3_restored", {"packs-dir": packs_dir, "save-dir": save_dir})
	assert_true(bool(p3.get("ok", false)), "实验 E 进程 3 恢复原包后读档与写档均应成功：%s" % JSON.stringify(p3))
	assert_eq(String(p3.get("map_id", "")), "pack_exp_a:shrine_hall")
	assert_eq(int(p3.get("relic_key", -1)), 1)
	assert_true(bool(p3.get("save_again_ok", false)))

	# 补充验收 2（多包故障定位与四类分流）+ 安全模式无磁盘存档时的行为
	var tree := Engine.get_main_loop() as SceneTree
	var diag_dir := tmp.path_join("multi_fault_packs")
	DirAccess.make_dir_recursive_absolute(diag_dir)
	assert_true(_export_herb_override_pack("pack_ok1", 11, diag_dir.path_join("a_ok1.zip")))
	assert_true(_export_herb_override_pack("pack_ok2", 12, diag_dir.path_join("b_ok2.zip")))
	# 缺 pack.json 的坏 ZIP（尚未解析 pack_id）
	var bad_zip := diag_dir.path_join("c_broken_no_manifest.zip")
	var zp := ZIPPacker.new()
	assert_error_code(zp.open(bad_zip), OK)
	zp.start_file("notes.txt")
	zp.write_file("not a pack".to_utf8_buffer())
	zp.close_file()
	zp.close()

	var empty_save_dir := tmp.path_join("saves_empty_safe")
	DirAccess.make_dir_recursive_absolute(empty_save_dir)
	var m_bad := _MAIN_SCENE.instantiate() as Node2D
	m_bad.set("packs_dir_override", diag_dir)
	m_bad.set("save_dir_override", empty_save_dir)
	m_bad.set("map_transition_fade_sec", 0.0)
	tree.root.add_child(m_bad)
	_hosts.append(m_bad)
	await tree.process_frame
	assert_false(bool(m_bad.call("is_boot_succeeded")))
	assert_eq(String(m_bad.call("get_last_boot_failure_kind")), "player_packs")
	var hud_bad := m_bad.get_node("SandboxHud")
	assert_true(bool(hud_bad.call("is_boot_error_visible")) and bool(hud_bad.call("is_safe_mode_button_visible")))
	var bad_txt := String(hud_bad.call("get_title_status_text"))
	assert_true(bad_txt.contains("c_broken_no_manifest.zip"), "启动故障界面应精确指出缺清单坏 ZIP 文件名：%s" % bad_txt)
	assert_true(bad_txt.contains("MISSING_MANIFEST"), "启动故障界面应显示错误码")
	assert_false(bad_txt.contains(tmp), "玩家故障界面不应无必要地泄露本机绝对临时路径：%s" % bad_txt)

	# 无原档时进入安全模式：读档报 CODE_NOT_FOUND，写档仍被只读拦截且不创建任何磁盘文件
	assert_true(bool(m_bad.call("enter_safe_mode")))
	await tree.process_frame
	assert_true(bool(m_bad.call("is_safe_mode")))
	var ng_safe := await m_bad.call("start_new_game") as Error
	assert_error_code(ng_safe, OK)
	var ro_empty := m_bad.call("save_game_to_slot", "slot_1") as SaveOperationResult
	assert_false(ro_empty.ok)
	assert_error_code(ro_empty.error, ERR_UNAUTHORIZED)
	assert_false(FileAccess.file_exists(empty_save_dir.path_join("slots/slot_1.json")), "无原档时安全模式写档也不得创建磁盘文件")

	# 依赖顺序颠倒定位（DEPENDENCY_OUT_OF_ORDER）
	var dep_dir := tmp.path_join("dep_order_packs")
	DirAccess.make_dir_recursive_absolute(dep_dir)
	assert_true(_export_herb_override_pack("pack_base_dep", 13, dep_dir.path_join("02_base_dep.zip")))
	var child_proj := PackProjectResource.new()
	child_proj.pack_id = "pack_child_dep"
	child_proj.kind = "datapack"
	child_proj.version = "1.0.0"
	child_proj.add_dependency("pack_base_dep", "1.0.0")
	assert_true(bool(PackExporter.export_pack_to_zip(child_proj, dep_dir.path_join("01_child_dep.zip"))["ok"]))
	var m_dep := _MAIN_SCENE.instantiate() as Node2D
	m_dep.set("packs_dir_override", dep_dir)
	m_dep.set("save_dir_override", tmp.path_join("saves_dep"))
	tree.root.add_child(m_dep)
	_hosts.append(m_dep)
	await tree.process_frame
	assert_eq(String(m_dep.call("get_last_boot_failure_kind")), "player_packs")
	var dep_txt := String(m_dep.get_node("SandboxHud").call("get_title_status_text"))
	assert_true(dep_txt.contains("MISSING_OR_OUT_OF_ORDER_DEPENDENCY") and dep_txt.contains("pack_child_dep") and dep_txt.contains("pack_base_dep") and dep_txt.contains("01_child_dep.zip") and dep_txt.contains("pack_order.json"), "依赖倒序故障界面应给出清晰重排建议：%s" % dep_txt)

	# 第一方自身启动失败（无效 save_dir_override）-> 必须归类为 first_party，不提供玩家包安全模式，绝不无限重启
	var m_fp := _MAIN_SCENE.instantiate() as Node2D
	m_fp.set("packs_dir_override", dep_dir)
	m_fp.set("save_dir_override", "   ")
	tree.root.add_child(m_fp)
	_hosts.append(m_fp)
	await tree.process_frame
	assert_false(bool(m_fp.call("is_boot_succeeded")))
	assert_eq(String(m_fp.call("get_last_boot_failure_kind")), "first_party", "第一方/配置失败不得错误归类为玩家包故障")
	var hud_fp := m_fp.get_node("SandboxHud")
	assert_true(bool(hud_fp.call("is_boot_error_visible")))
	assert_false(bool(hud_fp.call("is_safe_mode_button_visible")), "第一方启动失败不得展示误导性的玩家包安全模式按钮")
	assert_false(bool(m_fp.call("enter_safe_mode")), "第一方失败调用 enter_safe_mode 应明确拒绝且不重试循环")

	# 安全模式自身启动失败（先因玩家包配置失败进入故障界面，但随后第一方内容被破坏再点安全模式）-> 终止于 safe_mode_failed，不循环且隐藏安全模式按钮
	var broken_bundle := ContentBundleResource.new()
	var bad_item := ItemResource.new()
	bad_item.id = "invalid_no_namespace"
	broken_bundle.items = [bad_item]
	var sm_fail_dir := tmp.path_join("sm_fail_packs")
	DirAccess.make_dir_recursive_absolute(sm_fail_dir)
	_write_text(sm_fail_dir.path_join("pack_order.json"), "{\"enabled\": [\"missing.zip\"]}")
	var m_smf := _MAIN_SCENE.instantiate() as Node2D
	m_smf.set("packs_dir_override", sm_fail_dir)
	m_smf.set("save_dir_override", tmp.path_join("saves_smf"))
	tree.root.add_child(m_smf)
	_hosts.append(m_smf)
	await tree.process_frame
	assert_eq(String(m_smf.call("get_last_boot_failure_kind")), "pack_config")
	m_smf.set("content_bundle_override", broken_bundle)
	assert_false(bool(m_smf.call("enter_safe_mode")), "安全模式自身第一方编译失败应干净终止返回 false")
	assert_eq(String(m_smf.call("get_last_boot_failure_kind")), "safe_mode_failed")
	assert_false(bool(m_smf.get_node("SandboxHud").call("is_safe_mode_button_visible")), "安全模式失败后不得继续显示安全模式重试按钮")
	assert_false(bool(m_smf.call("enter_safe_mode")), "safe_mode_failed 再次触发不得形成无限重启循环")

	# R1 Blocking #2 回归：存在合法玩家包但作者 capability_manifest_override 配置了未登记动作/模式 -> 必须归类为 first_party 且禁止弹出安全模式按钮
	var ok_only_dir := tmp.path_join("valid_for_manifest_check")
	DirAccess.make_dir_recursive_absolute(ok_only_dir)
	assert_true(_export_herb_override_pack("pack_innocent", 14, ok_only_dir.path_join("innocent.zip")))
	var bad_manifest := PackCapabilityManifest.new()
	bad_manifest.allowed_exploration_modes = PackedStringArray(["", "unregistered_mode"])
	bad_manifest.allowed_action_names = PackedStringArray(["set_flag", "unregistered_action"])
	bad_manifest.open_override_targets = PackedStringArray(["items/base:herb"])
	var m_bad_man := _MAIN_SCENE.instantiate() as Node2D
	m_bad_man.set("packs_dir_override", ok_only_dir)
	m_bad_man.set("save_dir_override", tmp.path_join("saves_bad_man"))
	m_bad_man.set("capability_manifest_override", bad_manifest)
	tree.root.add_child(m_bad_man)
	_hosts.append(m_bad_man)
	await tree.process_frame
	assert_false(bool(m_bad_man.call("is_boot_succeeded")))
	assert_eq(String(m_bad_man.call("get_last_boot_failure_kind")), "first_party", "第一方能力清单未登记错误不得误判为 player_packs")
	assert_eq(String(m_bad_man.call("get_active_pack_source")), "", "启动失败时 _active_pack_source 不得残留旧值")
	assert_false(bool(m_bad_man.get_node("SandboxHud").call("is_safe_mode_button_visible")), "第一方清单配置异常不得展示玩家包安全模式按钮")
	assert_false(bool(m_bad_man.call("enter_safe_mode")))


func test_supp4_first_party_reuse_and_main_story_protection() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var tmp := _make_temp_dir("b2b2_supp4")

	# 扩展第一方内容束：追加一段普通可复用第一方对话 base:traveler_tip（不在受保护主线清单中）
	var tip_dlg := DeclarativeDialogueResource.new()
	tip_dlg.id = "base:traveler_tip"
	var tip_node := DialogueNodeResource.new()
	tip_node.node_id = "start"
	tip_node.speaker = "旅人告示"
	tip_node.text = "普通第一方提示对话可被玩家房间正常复用！"
	tip_dlg.nodes = [tip_node]
	var ext_bundle := ContentBundleResource.new()
	ext_bundle.included_bundles = [ResourceLoader.load("res://samples/sandbox/data/sandbox_bundle.tres")]
	ext_bundle.dialogues = [tip_dlg]

	# 构造包含五类交互/遭遇的玩家扩展房：
	# 1) 可复用普通第一方对话 base:traveler_tip
	# 2) 受保护第一方主线对话 base:guide_talk
	# 3) 可复用普通第一方遭遇 base:cavern_bat
	# 4) 受保护第一方主线首领 base:cavern_warden（交互点 + 遭遇区双载体）
	# 5) 同名第一方专属对象 supply_crate / save_pedestal
	var zip_path := tmp.path_join("pack_reuse.zip")
	assert_true(_export_supp4_reuse_pack(zip_path))

	var m := _MAIN_SCENE.instantiate() as Node2D
	m.set("content_bundle_override", ext_bundle)
	m.set("pack_paths_override", PackedStringArray([zip_path]))
	m.set("save_dir_override", tmp.path_join("saves"))
	m.set("skip_title_on_ready", true)
	m.set("map_transition_fade_sec", 0.0)
	tree.root.add_child(m)
	_hosts.append(m)
	var rt := m.get("runtime") as GameRuntime
	assert_true(rt != null and rt.is_booted())
	await _wait_for_map(tree, rt.exploration, "base:village")

	assert_error_code(await rt.exploration.enter_map("pack_reuse:arena", "default", {}, &"", 0.0), OK)
	await _step_physics(tree, 2)
	var player := rt.exploration.get_active_room().get_node("Player") as CharacterBody2D
	var hud := m.get_node("SandboxHud")

	# 1) 普通可复用第一方对话 base:traveler_tip -> 必须正常开启与完成
	player.global_position = Vector2(96.0, 120.0)
	await _step_physics(tree, 1)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 1)
	assert_true(rt.dialogue.is_active(), "普通可复用第一方对话 base:traveler_tip 应在玩家房间正常工作")
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 1)
	assert_false(rt.dialogue.is_active())

	# 2) 受保护第一方主线对话 base:guide_talk -> 必须拒绝并给出明确非静默反馈
	player.global_position = Vector2(156.0, 120.0)
	await _step_physics(tree, 1)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 1)
	assert_false(rt.dialogue.is_active(), "受保护第一方主线对话不得在玩家房间触发")
	assert_false(bool(rt.world_state.get_flag("cave_unlocked", false)))
	assert_true(String(hud.call("get_last_toast_text")).contains("base:guide_talk"))

	# 3) 受保护第一方主线首领 base:cavern_warden（交互点）-> 必须拒绝且给出明确反馈，不改主线旗标
	player.global_position = Vector2(216.0, 120.0)
	await _step_physics(tree, 1)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 2)
	assert_false(rt.battle.is_battle_active(), "受保护主线首领遭遇（交互点）不得在玩家房间启动")
	assert_false(bool(rt.world_state.get_flag("cleared:base:cavern_warden", false)))
	assert_true(String(hud.call("get_last_toast_text")).contains("base:cavern_warden"))

	# 4) 受保护第一方主线首领 base:cavern_warden（EncounterZone2D）-> 必须拒绝且给出明确反馈
	player.global_position = Vector2(276.0, 200.0)
	await _step_physics(tree, 4)
	assert_false(rt.battle.is_battle_active(), "受保护主线首领遭遇（遭遇区）不得在玩家房间启动")
	assert_true(String(hud.call("get_last_toast_text")).contains("base:cavern_warden"))

	# 5) 普通可复用第一方遭遇 base:cavern_bat -> 必须正常启动真实战斗并结算
	player.global_position = Vector2(276.0, 120.0)
	await _step_physics(tree, 1)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 2)
	assert_true(rt.battle.is_battle_active(), "普通可复用第一方遭遇 base:cavern_bat 应在玩家房间正常启动")
	assert_eq(rt.battle.get_active_encounter_id(), "base:cavern_bat")
	rt.battle.cancel_battle()
	await _step_physics(tree, 2)

	# 6) 同名 supply_crate / save_pedestal 在玩家房间不触发第一方业务
	player.global_position = Vector2(336.0, 120.0)
	await _step_physics(tree, 1)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 1)
	assert_eq(rt.world_state.get_item_count("base:herb"), 0)
	assert_false(rt.save_repository.has_slot("slot_1"))

	# 7) 回到第一方雾灯村与回声矿洞 -> 原有主线对话、补给箱与主线首领完全不受影响
	assert_error_code(await rt.exploration.enter_map("base:village", "default", {}, &"", 0.0), OK)
	await _step_physics(tree, 2)
	var vp := rt.exploration.get_active_room().get_node("Player") as CharacterBody2D
	vp.global_position = Vector2(320.0, 152.0)
	await _step_physics(tree, 1)
	_press_key(rt.input, KEY_Z)
	await _step_physics(tree, 1)
	assert_true(rt.dialogue.is_active(), "第一方雾灯村原向导主线对话应正常工作")
	rt.dialogue.cancel_dialogue()


func test_supp5_small_screen_long_recovery_scroll_and_controls() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var host := Node.new()
	tree.root.add_child(host)
	_hosts.append(host)

	var focus := FocusStackService.new()
	var input_svc := InputActionService.new()
	host.add_child(focus)
	host.add_child(input_svc)
	input_svc.bind_services(focus)

	var menu := _PAUSE_MENU_SCENE.instantiate() as DefaultPauseSaveMenu
	host.add_child(menu)
	menu.bind(input_svc, focus)

	var long_recovery := "无法读取存档（slot_1）：缺少必要数据包："
	for i in range(18):
		long_recovery += "pack_module_%02d@1.%d.0、" % [i, i]
	long_recovery += "\n存档要求加载顺序：pack_alpha@1.0.0 -> pack_beta@2.0.0 -> pack_gamma@1.3.0 -> pack_delta@1.0.0\n当前已加载顺序：无数据包。\n原档已完整保留未覆盖，请恢复全部所需数据包后重启游戏。[END_MARKER_LINE]"

	# 1. DefaultPauseSaveMenu：空 -> 短 -> 长 -> 空动态切换、键盘 PgDn/PgUp 与 ←/→ 滚动不改菜单选中项、↑/↓ 仍正常切按钮
	menu.open_menu(true, "")
	await tree.process_frame
	var menu_scroll := menu.get_node("Root/MenuPanel/Margin/VBox/StatusScroll") as ScrollContainer
	assert_false(menu_scroll.visible, "无状态提示时滚动区应隐藏")

	menu.set_status_message("已保存。")
	await tree.process_frame
	assert_true(menu_scroll.visible)

	menu.set_status_message(long_recovery)
	await tree.process_frame
	await tree.process_frame
	assert_true(menu_scroll.visible)
	assert_eq(menu.get_selected_index(), 0)
	var before_v := menu_scroll.scroll_vertical
	# 键盘向右动作在长文本溢出时应滚动说明，绝不误切菜单选项
	_press_key(input_svc, KEY_RIGHT)
	await tree.process_frame
	assert_eq(menu.get_selected_index(), 0, "溢出态按右键滚动时不得误改菜单选中按钮")
	assert_true(menu_scroll.scroll_vertical > before_v, "按右键应向下滚动长恢复说明")

	# 键盘 PageDown 连续滚动至底部，PageUp 滚回顶部
	var ev_pd := InputEventKey.new()
	ev_pd.keycode = KEY_PAGEDOWN
	ev_pd.physical_keycode = KEY_PAGEDOWN
	ev_pd.pressed = true
	for _k in range(12):
		menu._input(ev_pd)
	await tree.process_frame
	var bottom_v := menu_scroll.scroll_vertical
	assert_true(bottom_v > before_v, "PgDn 应能持续向下滚动至底部")
	assert_eq(menu.get_selected_index(), 0, "PgDn 滚动期间菜单选项应保持稳定")

	# ↑/↓ 导航不受滚动影响
	_press_key(input_svc, KEY_DOWN)
	assert_eq(menu.get_selected_index(), 1, "↓ 键仍正常切换暂停菜单按钮")
	_press_key(input_svc, KEY_UP)
	assert_eq(menu.get_selected_index(), 0)

	# 滚轮向下 / 向上与触屏拖动
	var ev_pu := InputEventKey.new()
	ev_pu.keycode = KEY_PAGEUP
	ev_pu.physical_keycode = KEY_PAGEUP
	ev_pu.pressed = true
	for _k in range(12):
		menu._input(ev_pu)
	assert_eq(menu_scroll.scroll_vertical, 0, "PgUp 应能滚回顶部")

	var wheel_down := InputEventMouseButton.new()
	wheel_down.button_index = MOUSE_BUTTON_WHEEL_DOWN
	wheel_down.pressed = true
	menu._on_status_scroll_gui_input(wheel_down)
	assert_true(menu_scroll.scroll_vertical > 0, "鼠标滚轮应可滚动恢复说明")

	# R1 Blocking #1 回归：多帧连续触屏拖动单调递增无抖动反转，且 StatusLabel 不再重复绑定 gui_input
	var menu_lbl := menu.get_node("Root/MenuPanel/Margin/VBox/StatusScroll/StatusLabel") as Label
	assert_false(menu_lbl.gui_input.is_connected(menu._on_status_scroll_gui_input), "子 StatusLabel 不得重复绑定 gui_input 以防坐标系反转抖动")
	menu_scroll.scroll_vertical = 0
	var t_down := InputEventScreenTouch.new()
	t_down.index = 0
	t_down.pressed = true
	t_down.position = Vector2(100.0, 140.0)
	menu._on_status_scroll_gui_input(t_down)
	var prev_sv := menu_scroll.scroll_vertical
	for step_y in [120.0, 100.0, 80.0, 60.0]:
		var td := InputEventScreenDrag.new()
		td.index = 0
		td.position = Vector2(100.0, step_y)
		menu._on_status_scroll_gui_input(td)
		assert_true(menu_scroll.scroll_vertical >= prev_sv, "多帧连续向上拖动应保持单调非递减（%d -> %d）" % [prev_sv, menu_scroll.scroll_vertical])
		prev_sv = menu_scroll.scroll_vertical
	assert_true(prev_sv >= 60, "4 帧连续向上拖动共 80px 应可靠滚动（实际 %d）" % prev_sv)
	var t_up := InputEventScreenTouch.new()
	t_up.index = 0
	t_up.pressed = false
	menu._on_status_scroll_gui_input(t_up)

	menu.set_status_message("")
	await tree.process_frame
	assert_false(menu_scroll.visible, "清空长提示后滚动区应重新收起")
	menu.close_menu()

	# 2. SandboxHud：标题 / 战败 / 启动故障长文案滚动、拖动中途切换复位及纯按键（无 runtime.input）安全模式交互
	var hud := _SANDBOX_HUD_SCENE.instantiate() as CanvasLayer
	host.add_child(hud)
	hud.call("bind", input_svc, focus)
	hud.call("show_title", long_recovery, true)
	await tree.process_frame
	await tree.process_frame
	var t_scroll := hud.get_node("Root/TitleOverlay/TitleMargin/TitleVBox/TitleStatusScroll") as ScrollContainer
	assert_true(t_scroll.visible)
	_press_key(input_svc, KEY_RIGHT)
	assert_true(t_scroll.scroll_vertical > 0, "标题界面长恢复提示应支持右键滚动")

	# 中途按下拖动未松手直接 hide_title -> show_defeat，确认拖动状态已重置且战败界面仍可正常触屏拖动
	var mid_touch := InputEventScreenTouch.new()
	mid_touch.index = 2
	mid_touch.pressed = true
	mid_touch.position = Vector2(100.0, 120.0)
	t_scroll.gui_input.emit(mid_touch)
	hud.call("hide_title")
	hud.call("show_defeat", long_recovery)
	await tree.process_frame
	await tree.process_frame
	var d_scroll := hud.get_node("Root/DefeatOverlay/DefeatMargin/DefeatVBox/DefeatStatusScroll") as ScrollContainer
	assert_true(d_scroll.visible)
	var dt0 := InputEventScreenTouch.new()
	dt0.index = 0
	dt0.pressed = true
	dt0.position = Vector2(100.0, 120.0)
	d_scroll.gui_input.emit(dt0)
	var dt1 := InputEventScreenDrag.new()
	dt1.index = 0
	dt1.position = Vector2(100.0, 70.0)
	d_scroll.gui_input.emit(dt1)
	assert_true(d_scroll.scroll_vertical > 0, "覆盖层中途切换后拖动状态必须已复位，新覆盖层应能继续触屏拖动")
	var dt2 := InputEventScreenTouch.new()
	dt2.index = 0
	dt2.pressed = false
	d_scroll.gui_input.emit(dt2)
	_press_key(input_svc, KEY_RIGHT)
	assert_true(d_scroll.scroll_vertical > 50, "战败界面长恢复提示应支持右键滚动")

	# R1 Blocking #3 回归：虚拟触控开启且处于 640×360 逻辑视口时，带长恢复提示的暂停菜单与标题/战败覆盖层均不与虚拟摇杆或动作键重叠
	var sb_vc := _MAIN_SCENE.instantiate() as Node2D
	sb_vc.set("disable_player_packs", true)
	sb_vc.set("save_dir_override", _make_temp_dir("b2b2_vc_corridor"))
	sb_vc.set("skip_title_on_ready", true)
	sb_vc.set("map_transition_fade_sec", 0.0)
	tree.root.add_child(sb_vc)
	_hosts.append(sb_vc)
	var vc_rt := sb_vc.get("runtime") as GameRuntime
	await _wait_for_map(tree, vc_rt.exploration, "base:village")
	vc_rt.virtual_controls.visible = true
	sb_vc.call("_sync_ui_safe_layout")
	await tree.process_frame
	var vc := vc_rt.virtual_controls
	var joy_rect := vc.get_joystick_global_rect()
	var x_rect := vc.get_action_button_global_rect(InputActionService.ACTION_CANCEL)
	var z_rect := vc.get_action_button_global_rect(InputActionService.ACTION_CONFIRM)
	var c_rect := vc.get_action_button_global_rect(InputActionService.ACTION_MENU)
	var sb_menu := sb_vc.get_node("PauseSaveMenu") as DefaultPauseSaveMenu
	sb_vc.call("_open_pause_menu_if_allowed", long_recovery)
	await tree.process_frame
	await tree.process_frame
	var mp_rect := (sb_menu.get_node("Root/MenuPanel") as Control).get_global_rect()
	assert_false(mp_rect.intersects(joy_rect), "开启虚拟触控时带长提示暂停菜单不得与摇杆重叠：%s vs %s" % [str(mp_rect), str(joy_rect)])
	assert_false(mp_rect.intersects(x_rect), "开启虚拟触控时带长提示暂停菜单不得与 X 键重叠：%s vs %s" % [str(mp_rect), str(x_rect)])
	assert_false(mp_rect.intersects(z_rect), "开启虚拟触控时带长提示暂停菜单不得与 Z 键重叠")
	assert_false(mp_rect.intersects(c_rect), "开启虚拟触控时带长提示暂停菜单不得与 C 键重叠")
	sb_menu.close_menu()

	# 解除 runtime.input 绑定后测试启动故障界面原生按键滚动与 Enter 触发安全模式
	hud.call("unbind")
	var obs := {"safe_hits": 0}
	hud.safe_mode_requested.connect(func() -> void: obs["safe_hits"] = int(obs["safe_hits"]) + 1)
	hud.call("show_boot_error", "多包加载失败", long_recovery, true)
	await tree.process_frame
	await tree.process_frame
	assert_true(bool(hud.call("is_boot_error_visible")) and bool(hud.call("is_safe_mode_button_visible")))
	var ev_dn := InputEventKey.new()
	ev_dn.keycode = KEY_DOWN
	ev_dn.physical_keycode = KEY_DOWN
	ev_dn.pressed = true
	hud._input(ev_dn)
	assert_true(t_scroll.scroll_vertical > 0, "无 runtime.input 时启动故障界面仍应支持原生方向键滚动")
	var ev_ent := InputEventKey.new()
	ev_ent.keycode = KEY_ENTER
	ev_ent.physical_keycode = KEY_ENTER
	ev_ent.pressed = true
	hud._input(ev_ent)
	assert_eq(int(obs["safe_hits"]), 1, "无 runtime.input 时按 Enter 应触发 safe_mode_requested")


func test_supp6_ordinary_player_real_default_user_packs_loop() -> void:
	if OS.get_name() != "Linux":
		# 非 Linux 环境通过明确断言说明仅在 Linux 隔离 XDG_DATA_HOME 跑默认目录闭环
		assert_true(true)
		return
	var tmp := _make_temp_dir("b2b2_supp6")
	var fake_home := tmp.path_join("home")
	var fake_xdg := tmp.path_join("xdg_data")
	var alt_save_dir := tmp.path_join("alt_saves")
	DirAccess.make_dir_recursive_absolute(fake_home)
	DirAccess.make_dir_recursive_absolute(fake_xdg)
	DirAccess.make_dir_recursive_absolute(alt_save_dir)

	# 1. 先探测该隔离用户数据环境下 Godot 解析出的真实默认 user://packs 绝对路径（零改源码、零 pack_paths_override）
	var env_vars := {"HOME": fake_home, "XDG_DATA_HOME": fake_xdg}
	var probe := _run_worker("supp6_default_install", {"mode": "probe"}, env_vars)
	assert_true(bool(probe.get("ok", false)), "隔离环境空 user://packs 启动应正常进入纯第一方：%s" % JSON.stringify(probe))
	assert_eq(String(probe.get("pack_source", "")), "empty")
	var user_packs_dir := String(probe.get("user_packs_abs", ""))
	assert_true(user_packs_dir.begins_with(fake_xdg), "隔离环境 user://packs 必须严格落在临时 XDG_DATA_HOME 下：%s" % user_packs_dir)
	if not user_packs_dir.begins_with(fake_xdg):
		return
	DirAccess.make_dir_recursive_absolute(user_packs_dir)

	# 2. 放入合法内容包至真实默认 user://packs -> 未修改沙盒源码自动发现并进入扩展房间 + 保存
	var vault_zip := user_packs_dir.path_join("pack_vault.zip")
	assert_true(_export_exp_b_vault_pack(vault_zip))
	var r_auto := _run_worker("supp6_default_install", {"mode": "save_and_enter", "enter-room": "pack_vault:vault_room"}, env_vars)
	assert_true(bool(r_auto.get("ok", false)), "放入默认 user://packs 后应自动发现并运行：%s" % JSON.stringify(r_auto))
	assert_eq(String(r_auto.get("pack_source", "")), "dir_scan")
	assert_true(bool(r_auto.get("entered_room", false)), "应经默认安装自动发现进入扩展房间 pack_vault:vault_room")
	assert_true(bool(r_auto.get("save_ok", false)))

	# 3. 验证修改 save_dir_override 绝不隐式关闭默认 user://packs 自动发现
	var r_alt_save := _run_worker("supp6_default_install", {"mode": "discover", "save-dir": alt_save_dir, "enter-room": "pack_vault:vault_room"}, env_vars)
	assert_true(bool(r_alt_save.get("ok", false)))
	assert_eq(String(r_alt_save.get("pack_source", "")), "dir_scan", "更改 save_dir_override 不得隐式停用默认 user://packs")
	assert_true(bool(r_alt_save.get("entered_room", false)))

	# 4. 放入两个覆写包并通过默认目录 pack_order.json 调整顺序，验证真实战斗内覆盖生效
	assert_true(_export_herb_override_pack("pack_herb10", 10, user_packs_dir.path_join("pack_herb10.zip")))
	assert_true(_export_herb_override_pack("pack_herb20", 20, user_packs_dir.path_join("pack_herb20.zip")))
	var order_file := user_packs_dir.path_join("pack_order.json")
	_write_text(order_file, JSON.stringify({"enabled": ["pack_herb20.zip", "pack_herb10.zip"]}))
	var r_ord := _run_worker("supp6_default_install", {"mode": "order_check"}, env_vars)
	assert_true(bool(r_ord.get("ok", false)))
	assert_eq(String(r_ord.get("pack_source", "")), "order_file")
	assert_eq(int(r_ord.get("heal_delta", -1)), 10, "默认目录 pack_order.json 顺序应决定真实战斗治疗量")

	# 5. enabled: [] 停用全部包；同时验证移除原包后读档被兼容保护拒收
	_write_text(order_file, "{\"enabled\": []}")
	var r_dis := _run_worker("supp6_default_install", {"mode": "try_load"}, env_vars)
	assert_true(bool(r_dis.get("ok", false)))
	assert_eq(String(r_dis.get("pack_source", "")), "order_file")
	assert_eq(int(r_dis.get("pack_count", -1)), 0)
	assert_false(bool(r_dis.get("load_ok", true)))
	assert_eq(String(r_dis.get("load_code", "")), SaveOperationResult.CODE_PACK_MISMATCH)
	assert_true(String(r_dis.get("title_status", "")).contains("pack_vault@1.0.0"))

	# 6. 删除 pack_order.json 恢复自动发现（同时先移除两份 herb 覆写包恢复与原存档一致的 pack_vault 组合，验证原存档成功恢复！）
	DirAccess.remove_absolute(order_file)
	DirAccess.remove_absolute(user_packs_dir.path_join("pack_herb10.zip"))
	DirAccess.remove_absolute(user_packs_dir.path_join("pack_herb20.zip"))
	var r_rec := _run_worker("supp6_default_install", {"mode": "try_load"}, env_vars)
	assert_true(bool(r_rec.get("ok", false)))
	assert_eq(String(r_rec.get("pack_source", "")), "dir_scan", "删除 pack_order.json 应恢复自动发现")
	assert_true(bool(r_rec.get("load_ok", false)), "恢复原兼容数据包组合后应成功读取原档")
	assert_eq(String(r_rec.get("active_map_id", "")), "pack_vault:vault_room")


# ------------------------------------------------------------------------------
# 独立 Godot 子进程调度辅助
# ------------------------------------------------------------------------------

func _run_worker(scenario: String, opts: Dictionary, env_overrides: Dictionary = {}) -> Dictionary:
	var project_root := ProjectSettings.globalize_path("res://")
	var godot_bin := OS.get_executable_path()
	var godot_args: Array[String] = [
		"--headless",
		"--path",
		project_root,
		"--script",
		_WORKER_SCRIPT,
		"--",
		"--worker-scenario=" + scenario,
	]
	for k in opts:
		godot_args.append("--worker-%s=%s" % [String(k), String(opts[k])])

	var output: Array = []
	var exit_code := -1
	if env_overrides.is_empty():
		exit_code = OS.execute(godot_bin, PackedStringArray(godot_args), output, true)
	else:
		var env_args: Array[String] = []
		for ek in env_overrides:
			env_args.append("%s=%s" % [String(ek), String(env_overrides[ek])])
		env_args.append(godot_bin)
		for ga in godot_args:
			env_args.append(ga)
		exit_code = OS.execute("env", PackedStringArray(env_args), output, true)

	var combined := "\n".join(output)
	for line in combined.split("\n"):
		var idx := line.find(_RESULT_PREFIX)
		if idx >= 0:
			var json_str := line.substr(idx + _RESULT_PREFIX.length()).strip_edges()
			var parsed: Variant = JSON.parse_string(json_str)
			if parsed is Dictionary:
				var d := parsed as Dictionary
				d["_exit_code"] = exit_code
				return d
	return {"ok": false, "error": "worker_no_json_output (exit=%d): %s" % [exit_code, combined.right(800)]}


# ------------------------------------------------------------------------------
# 玩家内容包夹具构造辅助（全部走真实 PackExporter / Step 5B 强类型 Resource）
# ------------------------------------------------------------------------------

func _export_exp_a_pack(zip_path: String, with_player_presentation: bool = false) -> bool:
	# 1. 神殿大厅房间：默认出生点、NPC 守殿人、一次性秘钥宝箱、条件门通往内殿、普通返回门
	var hall := RoomSettings.new()
	hall.name = "ShrineHall"
	hall.use_camera_bounds = true
	hall.camera_bounds = Rect2i(0, 0, 360, 240)
	if with_player_presentation:
		var walls := TileMapLayer.new()
		walls.name = "SolidWalls"
		var dummy_img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
		dummy_img.fill(Color(0.5, 0.5, 0.5, 1.0))
		walls.tile_set = _make_solid_tileset(ImageTexture.create_from_image(dummy_img), 16)
		for wx in range(2, 6):
			walls.set_cell(Vector2i(wx, 1), 0, Vector2i(0, 0))
		hall.add_child(walls)
	var h_entries := Node2D.new()
	h_entries.name = "Entries"
	var h_def := Marker2D.new()
	h_def.name = "default"
	h_def.position = Vector2(64.0, 120.0)
	h_entries.add_child(h_def)
	hall.add_child(h_entries)
	hall.add_child(_make_actor(Vector2(64.0, 120.0)))

	var keeper := InteractableMarker2D.new()
	keeper.name = "KeeperNpc"
	keeper.position = Vector2(100.0, 120.0)
	keeper.interactable_id = "keeper_npc"
	keeper.display_name = "守殿人"
	keeper.dialogue_id = "pack_exp_a:keeper_talk"
	hall.add_child(keeper)

	var chest := InteractableMarker2D.new()
	chest.name = "RelicChest"
	chest.position = Vector2(170.0, 120.0)
	chest.interactable_id = "relic_chest"
	chest.display_name = "秘钥宝箱"
	chest.quest_event_id = "pack_exp_a:picked_key"
	chest.extra_payload = {
		"pickup_item_id": "pack_exp_a:relic_key",
		"pickup_count": 1,
		"pickup_flag": "pack_exp_a:key_found",
		"pickup_text": "打开秘钥宝箱，获得了秘钥！",
		"already_taken_text": "这里只剩下一个空箱。",
	}
	hall.add_child(chest)

	var gate := MapPortal2D.new()
	gate.name = "InnerGate"
	gate.position = Vector2(300.0, 96.0)
	gate.target_map_id = "pack_exp_a:inner_sanctum"
	gate.target_entry_id = "default"
	gate.set_meta(&"condition", {
		"all": [
			{"type": "flag_equals", "flag": "pack_exp_a:key_found", "value": true},
			{
				"any": [
					{"type": "quest_stage_is", "quest": "pack_exp_a:shrine_quest", "stage": "ready_trial"},
					{"type": "quest_stage_is", "quest": "pack_exp_a:shrine_quest", "stage": "completed"},
				]
			},
		]
	})
	gate.set_meta(&"locked_text", "内殿大门紧锁，请先与守殿人交谈并取得秘钥。")
	gate.add_child(_make_rect_shape(Vector2(36.0, 36.0)))
	hall.add_child(gate)

	var back_portal := MapPortal2D.new()
	back_portal.name = "ReturnVillage"
	back_portal.position = Vector2(32.0, 200.0)
	back_portal.target_map_id = "base:village"
	back_portal.target_entry_id = "default"
	back_portal.add_child(_make_rect_shape(Vector2(32.0, 32.0)))
	hall.add_child(back_portal)

	# 2. 内殿房间：默认出生点、授权 duel 遭遇区域（带 clear_flag）、返回大厅门
	var sanctum := RoomSettings.new()
	sanctum.name = "InnerSanctum"
	sanctum.use_camera_bounds = true
	sanctum.camera_bounds = Rect2i(0, 0, 360, 260)
	var s_entries := Node2D.new()
	s_entries.name = "Entries"
	var s_def := Marker2D.new()
	s_def.name = "default"
	s_def.position = Vector2(64.0, 140.0)
	s_entries.add_child(s_def)
	sanctum.add_child(s_entries)
	sanctum.add_child(_make_actor(Vector2(64.0, 140.0)))

	var trial_zone := EncounterZone2D.new()
	trial_zone.name = "TrialZone"
	trial_zone.position = Vector2(220.0, 140.0)
	trial_zone.encounter_id = "pack_exp_a:trial_duel"
	trial_zone.battle_mode_id = &"duel"
	trial_zone.set_meta(&"clear_flag", "pack_exp_a:trial_cleared")
	trial_zone.add_child(_make_rect_shape(Vector2(44.0, 44.0)))
	sanctum.add_child(trial_zone)

	var to_hall := MapPortal2D.new()
	to_hall.name = "BackHall"
	to_hall.position = Vector2(32.0, 220.0)
	to_hall.target_map_id = "pack_exp_a:shrine_hall"
	to_hall.target_entry_id = "default"
	to_hall.add_child(_make_rect_shape(Vector2(32.0, 32.0)))
	sanctum.add_child(to_hall)

	# 3. 5B 强类型内容束：物品、对话（首次交谈治疗 +8，重复交谈走 BRANCH 分支零重复治疗）、任务（兼容先开箱后交谈自由探索序）、遭遇
	var key_item := ItemResource.new()
	key_item.id = "pack_exp_a:relic_key"
	key_item.display_name = "神殿秘钥"
	key_item.description = "开启内殿大门的古老钥匙。"

	var act_met := ActionCallResource.new()
	act_met.kind = ActionCallResource.Kind.SET_FLAG
	act_met.flag_id = "pack_exp_a:met_keeper"
	act_met.value_kind = ActionCallResource.ValueKind.BOOL
	act_met.bool_value = true

	var act_heal8 := ActionCallResource.new()
	act_heal8.kind = ActionCallResource.Kind.CUSTOM
	act_heal8.custom_action_name = "sandbox_heal_party"
	act_heal8.custom_params = {"amount": 8}

	var cond_met := ConditionResource.new()
	cond_met.kind = ConditionResource.Kind.FLAG_EQUALS
	cond_met.flag_id = "pack_exp_a:met_keeper"
	cond_met.value_kind = ConditionResource.ValueKind.BOOL
	cond_met.bool_value = true

	var n_branch := DialogueNodeResource.new()
	n_branch.node_id = "start"
	n_branch.node_kind = DialogueNodeResource.NodeKind.BRANCH
	n_branch.branch_condition = cond_met
	n_branch.then_node_id = "repeat_meet"
	n_branch.else_node_id = "first_meet"

	var n_first := DialogueNodeResource.new()
	n_first.node_id = "first_meet"
	n_first.speaker = "守殿人"
	n_first.text = "旅人，为你恢复些体力，请取宝箱里的秘钥再前往试炼。"
	n_first.actions = [act_met, act_heal8]

	var n_repeat := DialogueNodeResource.new()
	n_repeat.node_id = "repeat_meet"
	n_repeat.speaker = "守殿人"
	n_repeat.text = "内殿试炼就在前方，拿好秘钥便可通过大门。"

	var dlg := DeclarativeDialogueResource.new()
	dlg.id = "pack_exp_a:keeper_talk"
	dlg.nodes = [n_branch, n_first, n_repeat]

	var enemy := EnemyResource.new()
	enemy.id = "pack_exp_a:trial_dummy"
	enemy.display_name = "试炼傀儡"
	enemy.max_hp = 5
	enemy.atk = 1
	enemy.def = 0
	enemy.exp_reward = 15
	enemy.gold_reward = 9

	var enc := EncounterResource.new()
	enc.id = "pack_exp_a:trial_duel"
	enc.battle_mode_id = &"duel"
	enc.enemies = [enemy]
	if with_player_presentation:
		enc.metadata = {"bgm_resource_id": "pack_art_rp:bgm/shrine_battle"}

	var act_heal5 := ActionCallResource.new()
	act_heal5.kind = ActionCallResource.Kind.CUSTOM
	act_heal5.custom_action_name = "sandbox_heal_party"
	act_heal5.custom_params = {"amount": 5}

	var cond_has_key := ConditionResource.new()
	cond_has_key.kind = ConditionResource.Kind.ITEM_AT_LEAST
	cond_has_key.item_id = "pack_exp_a:relic_key"
	cond_has_key.min_count = 1

	# 方案 B 声明式规则顺序：若玩家先探索拾取了秘钥，与守殿人交谈时优先命中 talk_keeper_with_key 直达 ready_trial
	var r0 := QuestRuleResource.new()
	r0.rule_id = "talk_keeper_with_key"
	r0.from_stage = "start"
	r0.event_id = "dialogue_ended:pack_exp_a:keeper_talk"
	r0.condition = cond_has_key
	r0.to_stage = "ready_trial"

	var r1 := QuestRuleResource.new()
	r1.rule_id = "talk_keeper"
	r1.from_stage = "start"
	r1.event_id = "dialogue_ended:pack_exp_a:keeper_talk"
	r1.to_stage = "seeking_key"

	var r2 := QuestRuleResource.new()
	r2.rule_id = "got_key"
	r2.from_stage = "seeking_key"
	r2.event_id = "pack_exp_a:picked_key"
	r2.condition = cond_has_key
	r2.to_stage = "ready_trial"

	var r3 := QuestRuleResource.new()
	r3.rule_id = "win_trial"
	r3.from_stage = "ready_trial"
	r3.event_id = "encounter_victory:pack_exp_a:trial_duel"
	r3.to_stage = "completed"
	r3.actions = [act_heal5]

	var quest := QuestResource.new()
	quest.id = "pack_exp_a:shrine_quest"
	quest.initial_stage = "start"
	quest.stages = PackedStringArray(["start", "seeking_key", "ready_trial", "completed"])
	quest.rules = [r0, r1, r2, r3]

	var bundle := ContentBundleResource.new()
	bundle.items = [key_item]
	bundle.dialogues = [dlg]
	bundle.encounters = [enc]
	bundle.quests = [quest]

	var proj := PackProjectResource.new()
	proj.pack_id = "pack_exp_a"
	proj.kind = "datapack"
	proj.version = "1.0.0"
	proj.content_bundle = bundle
	var hall_entry: Dictionary = {
		"id": "pack_exp_a:shrine_hall",
		"scene": _pack_scene(hall),
		"display_name": "玩家神殿大厅",
		"portal_anchor_id": "village_north_gate",
		"portal_target_entry_id": "default",
	}
	var sanctum_entry: Dictionary = {
		"id": "pack_exp_a:inner_sanctum",
		"scene": _pack_scene(sanctum),
		"display_name": "玩家试炼内殿",
	}
	if with_player_presentation:
		hall_entry["tile_layer_atlases"] = {"SolidWalls": "pack_art_rp:tiles/shrine_atlas"}
		hall_entry["bgm_resource_id"] = "pack_art_rp:bgm/shrine_room"
		sanctum_entry["bgm_resource_id"] = "pack_art_rp:bgm/shrine_room"
	proj.room_entries.append(hall_entry)
	proj.room_entries.append(sanctum_entry)
	var res := PackExporter.export_pack_to_zip(proj, zip_path)
	return bool(res.get("ok", false))


func _export_exp_b_vault_pack(zip_path: String) -> bool:
	var room := RoomSettings.new()
	room.name = "VaultRoom"
	room.use_camera_bounds = true
	room.camera_bounds = Rect2i(0, 0, 340, 220)
	var entries := Node2D.new()
	entries.name = "Entries"
	var def := Marker2D.new()
	def.name = "default"
	def.position = Vector2(64.0, 120.0)
	entries.add_child(def)
	room.add_child(entries)
	room.add_child(_make_actor(Vector2(64.0, 120.0)))

	# 无显式 pickup_flag 的一次性拾取宝箱（验证默认房间状态键持久化）
	var chest := InteractableMarker2D.new()
	chest.name = "AmberChest"
	chest.position = Vector2(120.0, 120.0)
	chest.interactable_id = "amber_chest"
	chest.display_name = "琥珀箱"
	chest.extra_payload = {
		"pickup_item_id": "pack_vault:amber_coin",
		"pickup_count": 1,
		"pickup_text": "获得琥珀纪念币！",
		"already_taken_text": "琥珀箱已经拿过了。",
	}
	room.add_child(chest)

	var plaque := InteractableMarker2D.new()
	plaque.name = "VaultPlaque"
	plaque.position = Vector2(200.0, 120.0)
	plaque.interactable_id = "vault_plaque"
	plaque.display_name = "藏宝铭牌"
	plaque.quest_event_id = "pack_vault:read_plaque"
	plaque.extra_payload = {
		"inspect_text": "铭牌记录了远行者的秘密。",
	}
	room.add_child(plaque)

	var ret := MapPortal2D.new()
	ret.name = "BackVillage"
	ret.position = Vector2(280.0, 120.0)
	ret.target_map_id = "base:village"
	ret.target_entry_id = "default"
	ret.add_child(_make_rect_shape(Vector2(36.0, 36.0)))
	room.add_child(ret)

	var coin := ItemResource.new()
	coin.id = "pack_vault:amber_coin"
	coin.display_name = "琥珀纪念币"

	var rule := QuestRuleResource.new()
	rule.rule_id = "read_plaque"
	rule.from_stage = "start"
	rule.event_id = "pack_vault:read_plaque"
	rule.to_stage = "done"
	var quest := QuestResource.new()
	quest.id = "pack_vault:vault_quest"
	quest.initial_stage = "start"
	quest.stages = PackedStringArray(["start", "done"])
	quest.rules = [rule]

	var bundle := ContentBundleResource.new()
	bundle.items = [coin]
	bundle.quests = [quest]

	var proj := PackProjectResource.new()
	proj.pack_id = "pack_vault"
	proj.kind = "datapack"
	proj.version = "1.0.0"
	proj.content_bundle = bundle
	proj.room_entries.append({
		"id": "pack_vault:vault_room",
		"scene": _pack_scene(room),
		"display_name": "独立藏宝室",
		"portal_anchor_id": "village_north_gate",
		"portal_target_entry_id": "default",
	})
	var res := PackExporter.export_pack_to_zip(proj, zip_path)
	return bool(res.get("ok", false))


func _export_herb_override_pack(pack_id: String, heal_amount: int, zip_path: String) -> bool:
	var herb := ItemResource.new()
	herb.id = "base:herb"
	herb.display_name = "改良药草(%d)" % heal_amount
	herb.heal_hp = heal_amount
	herb.usable_in_battle = true

	var bundle := ContentBundleResource.new()
	bundle.items = [herb]

	var proj := PackProjectResource.new()
	proj.pack_id = pack_id
	proj.kind = "datapack"
	proj.version = "1.0.0"
	proj.declared_overrides = PackedStringArray(["items/base:herb"])
	proj.content_bundle = bundle
	var res := PackExporter.export_pack_to_zip(proj, zip_path)
	return bool(res.get("ok", false))


func _export_supp4_reuse_pack(zip_path: String) -> bool:
	var room := RoomSettings.new()
	room.name = "ReuseArena"
	room.use_camera_bounds = true
	room.camera_bounds = Rect2i(0, 0, 400, 260)
	var entries := Node2D.new()
	entries.name = "Entries"
	var def := Marker2D.new()
	def.name = "default"
	def.position = Vector2(48.0, 120.0)
	entries.add_child(def)
	room.add_child(entries)
	room.add_child(_make_actor(Vector2(48.0, 120.0)))

	var m_tip := InteractableMarker2D.new()
	m_tip.name = "ReuseTip"
	m_tip.position = Vector2(96.0, 120.0)
	m_tip.interactable_id = "reuse_tip"
	m_tip.display_name = "普通提示牌"
	m_tip.dialogue_id = "base:traveler_tip"
	room.add_child(m_tip)

	var m_guide := InteractableMarker2D.new()
	m_guide.name = "FakeGuide"
	m_guide.position = Vector2(156.0, 120.0)
	m_guide.interactable_id = "fake_guide"
	m_guide.display_name = "冒名向导"
	m_guide.dialogue_id = "base:guide_talk"
	room.add_child(m_guide)

	var m_warden := InteractableMarker2D.new()
	m_warden.name = "FakeWarden"
	m_warden.position = Vector2(216.0, 120.0)
	m_warden.interactable_id = "fake_warden"
	m_warden.display_name = "冒名石像"
	m_warden.extra_payload = {"encounter_id": "base:cavern_warden"}
	room.add_child(m_warden)

	var m_bat := InteractableMarker2D.new()
	m_bat.name = "ReuseBat"
	m_bat.position = Vector2(276.0, 120.0)
	m_bat.interactable_id = "reuse_bat"
	m_bat.display_name = "复用蝙蝠"
	m_bat.extra_payload = {"encounter_id": "base:cavern_bat"}
	room.add_child(m_bat)

	var z_warden := EncounterZone2D.new()
	z_warden.name = "FakeWardenZone"
	z_warden.position = Vector2(276.0, 200.0)
	z_warden.encounter_id = "base:cavern_warden"
	z_warden.add_child(_make_rect_shape(Vector2(40.0, 40.0)))
	room.add_child(z_warden)

	var m_crate := InteractableMarker2D.new()
	m_crate.name = "FakeCrate"
	m_crate.position = Vector2(336.0, 120.0)
	m_crate.interactable_id = "supply_crate"
	m_crate.display_name = "装饰木箱"
	room.add_child(m_crate)

	var proj := PackProjectResource.new()
	proj.pack_id = "pack_reuse"
	proj.kind = "datapack"
	proj.version = "1.0.0"
	proj.room_entries.append({
		"id": "pack_reuse:arena",
		"scene": _pack_scene(room),
		"display_name": "复用隔离演练室",
	})
	var res := PackExporter.export_pack_to_zip(proj, zip_path)
	return bool(res.get("ok", false))


func _assert_sprite_tex_state(info: Dictionary, expect_replaced: bool, pack_size: Vector2i, label: String) -> void:
	assert_true(bool(info.get("has_tex", false)), "%s 必须持有有效贴图" % label)
	assert_true(bool(info.get("fits", false)), "%s 当前 region_rect 必须严格位于贴图尺寸之内：%s" % [label, JSON.stringify(info)])
	if expect_replaced:
		assert_false(bool(info.get("native", true)), "%s 应保留兼容的玩家资源包贴图：%s" % [label, JSON.stringify(info)])
		assert_eq(int(info.get("w", 0)), pack_size.x, "%s 贴图宽度应为资源包宽度" % label)
		assert_eq(int(info.get("h", 0)), pack_size.y, "%s 贴图高度应为资源包高度" % label)
		assert_eq(String(info.get("px", "")), "51,204,102", "%s 像素应来自资源包" % label)
	else:
		assert_true(bool(info.get("native", false)), "%s 不兼容或已移包时应回退原生图集：%s" % [label, JSON.stringify(info)])
		assert_eq(int(info.get("w", 0)), 768, "%s 原生图集宽度应为 768" % label)
		assert_eq(int(info.get("h", 0)), 352, "%s 原生图集高度应为 352" % label)


func _create_presentation_resourcepack(
	zip_path: String,
	sheet_size: Vector2i = Vector2i(768, 352),
	color: Color = Color(0.2, 0.8, 0.4, 1.0),
	pack_id: String = "pack_visuals"
) -> bool:
	# 构建覆盖 4 项沙盒第一方表现资源槽位的合法 resourcepack（支持可调 PNG 尺寸以复测部分尺寸兼容回退）
	var img := Image.create(sheet_size.x, sheet_size.y, false, Image.FORMAT_RGBA8)
	img.fill(color)
	var png_bytes := img.save_png_to_buffer()
	var wav_v := _build_minimal_wav_bytes(8000, 400)
	var wav_c := _build_minimal_wav_bytes(8000, 500)
	var wav_b := _build_minimal_wav_bytes(8000, 600)

	var manifest := {
		"schema_version": 1,
		"id": pack_id,
		"kind": "resourcepack",
		"version": "1.0.0",
		"engine_compat": {"min": "0.1.0"},
		"overrides": [
			"base:textures/sandbox_spritesheet",
			"base:bgm/village",
			"base:bgm/cavern",
			"base:bgm/battle",
		],
	}
	var resources_idx := {
		"base:textures/sandbox_spritesheet": "assets/sheet.png",
		"base:bgm/village": "assets/village.wav",
		"base:bgm/cavern": "assets/cavern.wav",
		"base:bgm/battle": "assets/battle.wav",
	}

	var zp := ZIPPacker.new()
	if zp.open(zip_path) != OK:
		return false
	_zip_add(zp, "pack.json", JSON.stringify(manifest).to_utf8_buffer())
	_zip_add(zp, "resources.json", JSON.stringify(resources_idx).to_utf8_buffer())
	_zip_add(zp, "assets/sheet.png", png_bytes)
	_zip_add(zp, "assets/village.wav", wav_v)
	_zip_add(zp, "assets/cavern.wav", wav_c)
	_zip_add(zp, "assets/battle.wav", wav_b)
	zp.close()
	return true


func _create_player_own_resourcepack(zip_path: String) -> bool:
	# 独立玩家纯表现资源包（零 overrides，仅向玩家扩展房间与遭遇提供自有瓦片图集、房间音乐与战斗音乐）
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.4, 0.2, 0.8, 1.0))
	var manifest := {
		"schema_version": 1,
		"id": "pack_art_rp",
		"kind": "resourcepack",
		"version": "1.0.0",
		"engine_compat": {"min": "0.1.0"},
	}
	var resources_idx := {
		"pack_art_rp:tiles/shrine_atlas": "assets/shrine_atlas.png",
		"pack_art_rp:bgm/shrine_room": "assets/shrine_room.wav",
		"pack_art_rp:bgm/shrine_battle": "assets/shrine_battle.wav",
	}
	var zp := ZIPPacker.new()
	if zp.open(zip_path) != OK:
		return false
	_zip_add(zp, "pack.json", JSON.stringify(manifest).to_utf8_buffer())
	_zip_add(zp, "resources.json", JSON.stringify(resources_idx).to_utf8_buffer())
	_zip_add(zp, "assets/shrine_atlas.png", img.save_png_to_buffer())
	_zip_add(zp, "assets/shrine_room.wav", _build_minimal_wav_bytes(8000, 440))
	_zip_add(zp, "assets/shrine_battle.wav", _build_minimal_wav_bytes(8000, 560))
	zp.close()
	return true


static func _make_solid_tileset(tex: Texture2D, tile_size: int) -> TileSet:
	var ts := TileSet.new()
	ts.tile_size = Vector2i(tile_size, tile_size)
	ts.add_physics_layer(0)
	var atlas := TileSetAtlasSource.new()
	atlas.texture = tex
	atlas.texture_region_size = Vector2i(tile_size, tile_size)
	ts.add_source(atlas, 0)
	atlas.create_tile(Vector2i(0, 0))
	var half := tile_size * 0.5
	var poly := PackedVector2Array([Vector2(-half, -half), Vector2(half, -half), Vector2(half, half), Vector2(-half, half)])
	var td := atlas.get_tile_data(Vector2i(0, 0), 0)
	td.add_collision_polygon(0)
	td.set_collision_polygon_points(0, 0, poly)
	return ts


func _create_corrupt_presentation_resourcepack(zip_path: String) -> bool:
	# 尺寸过小的合法 PNG（16×16 无法覆盖 400..640 的 region_rect）+ 损坏 WAV 头
	var tiny_img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	tiny_img.fill(Color(1.0, 0.0, 0.0, 1.0))
	var manifest := {
		"schema_version": 1,
		"id": "pack_bad_visuals",
		"kind": "resourcepack",
		"version": "1.0.0",
		"engine_compat": {"min": "0.1.0"},
		"overrides": [
			"base:textures/sandbox_spritesheet",
			"base:bgm/village",
		],
	}
	var resources_idx := {
		"base:textures/sandbox_spritesheet": "assets/tiny.png",
		"base:bgm/village": "assets/bad.wav",
	}
	var zp := ZIPPacker.new()
	if zp.open(zip_path) != OK:
		return false
	_zip_add(zp, "pack.json", JSON.stringify(manifest).to_utf8_buffer())
	_zip_add(zp, "resources.json", JSON.stringify(resources_idx).to_utf8_buffer())
	_zip_add(zp, "assets/tiny.png", tiny_img.save_png_to_buffer())
	_zip_add(zp, "assets/bad.wav", "NOT_A_WAV_FILE".to_utf8_buffer())
	zp.close()
	return true


static func _zip_add(zp: ZIPPacker, rel_path: String, bytes: PackedByteArray) -> void:
	zp.start_file(rel_path)
	zp.write_file(bytes)
	zp.close_file()


static func _build_minimal_wav_bytes(sample_rate: int, num_samples: int) -> PackedByteArray:
	var data_size := num_samples * 2
	var buf := PackedByteArray()
	buf.resize(44 + data_size)
	# "RIFF"
	buf[0] = 0x52; buf[1] = 0x49; buf[2] = 0x46; buf[3] = 0x46
	buf.encode_u32(4, 36 + data_size)
	# "WAVEfmt "
	buf[8] = 0x57; buf[9] = 0x41; buf[10] = 0x56; buf[11] = 0x45
	buf[12] = 0x66; buf[13] = 0x6D; buf[14] = 0x74; buf[15] = 0x20
	buf.encode_u32(16, 16)
	buf.encode_u16(20, 1)
	buf.encode_u16(22, 1)
	buf.encode_u32(24, sample_rate)
	buf.encode_u32(28, sample_rate * 2)
	buf.encode_u16(32, 2)
	buf.encode_u16(34, 16)
	# "data"
	buf[36] = 0x64; buf[37] = 0x61; buf[38] = 0x74; buf[39] = 0x61
	buf.encode_u32(40, data_size)
	for i in range(num_samples):
		var v := int(round(sin(float(i) * 0.2) * 8000.0))
		buf.encode_s16(44 + i * 2, v)
	return buf


static func _make_actor(pos: Vector2) -> CharacterBody2D:
	var p := CharacterBody2D.new()
	p.name = "Player"
	p.position = pos
	p.add_child(_make_rect_shape(Vector2(14.0, 14.0)))
	return p


static func _make_rect_shape(sz: Vector2) -> CollisionShape2D:
	var cs := CollisionShape2D.new()
	cs.name = "CollisionShape2D"
	var rect := RectangleShape2D.new()
	rect.size = sz
	cs.shape = rect
	return cs


static func _pack_scene(root_node: Node) -> PackedScene:
	_set_owner_recursive(root_node, root_node)
	var ps := PackedScene.new()
	ps.pack(root_node)
	root_node.free()
	return ps


static func _set_owner_recursive(node: Node, owner_node: Node) -> void:
	for child in node.get_children():
		child.owner = owner_node
		_set_owner_recursive(child, owner_node)


func _make_temp_dir(prefix: String) -> String:
	_seq += 1
	var p := OS.get_temp_dir().path_join("%s_%d_%d" % [prefix, OS.get_process_id(), _seq])
	DirAccess.make_dir_recursive_absolute(p)
	_temp_dirs.append(p)
	return p


static func _write_text(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(text)
		f.close()


static func _write_bytes(path: String, bytes: PackedByteArray) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_buffer(bytes)
		f.close()


static func _remove_dir_recursive(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	var d := DirAccess.open(path)
	if d == null:
		return
	d.include_hidden = true
	d.include_navigational = false
	d.list_dir_begin()
	while true:
		var n := d.get_next()
		if n.is_empty():
			break
		var full := path.path_join(n)
		if d.is_link(n) or not DirAccess.dir_exists_absolute(full):
			DirAccess.remove_absolute(full)
		else:
			_remove_dir_recursive(full)
	d.list_dir_end()
	DirAccess.remove_absolute(path)


static func _step_physics(tree: SceneTree, frames: int = 2) -> void:
	for _i in range(frames):
		await tree.physics_frame


static func _wait_for_map(tree: SceneTree, exp: ExplorationRunner, map_id: String, max_frames: int = 40) -> void:
	for _i in range(max_frames):
		if exp != null and exp.get_active_map_id() == map_id and not exp.is_entering_map():
			return
		await tree.process_frame


static func _press_key(input_svc: InputActionService, key: Key) -> void:
	var ev_d := InputEventKey.new()
	ev_d.physical_keycode = key
	ev_d.keycode = key
	ev_d.pressed = true
	input_svc.feed_input_event(ev_d)
	var ev_u := InputEventKey.new()
	ev_u.physical_keycode = key
	ev_u.keycode = key
	ev_u.pressed = false
	input_svc.feed_input_event(ev_u)
