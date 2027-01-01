# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends SceneTree
## Step 5D 批 2B-2 真实跨进程验收工作脚本：
## 在独立 Godot 进程中直接实例化未修改的 samples/sandbox/main.tscn，执行实验 A–E 与补充验收 1/3/6 的各阶段进程行为，
## 并以规范 JSON 输出实测观测结果，杜绝同进程重建 GameRuntime 冒充跨进程重启。

const _MAIN_SCENE := preload("res://samples/sandbox/main.tscn")
const _RESULT_PREFIX := "BATCH2B2_RESULT_JSON:"


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var opts := _parse_opts()
	var scenario := String(opts.get("scenario", ""))
	var out: Dictionary = {"ok": false, "scenario": scenario, "error": ""}
	match scenario:
		"exp_a_p1":
			out = await _run_exp_a_p1(opts)
		"exp_a_p2":
			out = await _run_exp_a_p2(opts)
		"exp_a_reverse_p1":
			out = await _run_exp_a_reverse_p1(opts)
		"exp_a_reverse_p2":
			out = await _run_exp_a_reverse_p2(opts)
		"exp_b_p1":
			out = await _run_exp_b_p1(opts)
		"exp_b_p2":
			out = await _run_exp_b_p2(opts)
		"exp_c_p1":
			out = await _run_exp_c_p1(opts)
		"exp_c_p2":
			out = await _run_exp_c_p2(opts)
		"exp_d_p1":
			out = await _run_exp_d_p1(opts)
		"exp_d_p2":
			out = await _run_exp_d_p2(opts)
		"exp_d_partial_p1":
			out = await _run_exp_d_partial_p1(opts)
		"exp_d_partial_p2":
			out = await _run_exp_d_partial_p2(opts)
		"exp_d_player_art_p1":
			out = await _run_exp_d_player_art_p1(opts)
		"exp_d_player_art_p2":
			out = await _run_exp_d_player_art_p2(opts)
		"exp_e_p1":
			out = await _run_exp_e_p1(opts)
		"exp_e_p2_scene_a_safe_mode":
			out = await _run_exp_e_p2_scene_a(opts)
		"exp_e_p2_scene_b_empty":
			out = await _run_exp_e_p2_scene_b(opts)
		"exp_e_p3_restored":
			out = await _run_exp_e_p3_restored(opts)
		"supp6_default_install":
			out = await _run_supp6_default_install(opts)
		_:
			out["error"] = "未知工作场景：%s" % scenario

	print(_RESULT_PREFIX + JSON.stringify(out))
	quit(0 if bool(out.get("ok", false)) else 1)


func _parse_opts() -> Dictionary:
	var out: Dictionary = {}
	for raw in OS.get_cmdline_user_args():
		var arg := String(raw)
		if arg.begins_with("--worker-"):
			var eq := arg.find("=")
			if eq > 9:
				var k := arg.substr(9, eq - 9)
				var v := arg.substr(eq + 1)
				out[k] = v
	return out


func _spawn_main(opts: Dictionary, skip_title: bool) -> Node2D:
	var m := _MAIN_SCENE.instantiate() as Node2D
	var save_dir := String(opts.get("save-dir", ""))
	if not save_dir.is_empty():
		m.set("save_dir_override", save_dir)
	var packs_dir := String(opts.get("packs-dir", ""))
	if not packs_dir.is_empty():
		m.set("packs_dir_override", packs_dir)
	if String(opts.get("disable-packs", "")) == "1":
		m.set("disable_player_packs", true)
	m.set("skip_title_on_ready", skip_title)
	m.set("map_transition_fade_sec", 0.0)
	root.add_child(m)
	return m


func _cleanup_main(m: Node) -> void:
	if m != null and is_instance_valid(m):
		if m.get_parent() != null:
			m.get_parent().remove_child(m)
		m.free()
	await process_frame


func _step_physics(frames: int = 2) -> void:
	for _i in range(frames):
		await physics_frame


func _wait_for_map(exp: ExplorationRunner, map_id: String, max_frames: int = 40) -> bool:
	for _i in range(max_frames):
		if exp != null and exp.get_active_map_id() == map_id and not exp.is_entering_map():
			return true
		await process_frame
	return exp != null and exp.get_active_map_id() == map_id


func _press_key(input_svc: InputActionService, key: Key) -> void:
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


func _move_actor_to(exp: ExplorationRunner, pos: Vector2) -> bool:
	var room := exp.get_active_room()
	if room == null:
		return false
	var actor := room.get_node_or_null("Player") as Node2D
	if actor == null:
		return false
	actor.global_position = pos
	return true


func _talk_to_interactable(rt: GameRuntime, pos: Vector2) -> bool:
	_move_actor_to(rt.exploration, pos)
	await _step_physics(2)
	_press_key(rt.input, KEY_Z)
	await _step_physics(1)
	var started := rt.dialogue.is_active()
	var guard_loops := 0
	while rt.dialogue.is_active() and guard_loops < 10:
		_press_key(rt.input, KEY_Z)
		await _step_physics(1)
		guard_loops += 1
	return started


func _finish_battle_by_confirm(rt: GameRuntime) -> void:
	var guard_loops := 0
	while rt.battle.is_battle_active() and guard_loops < 20:
		_press_key(rt.input, KEY_Z)
		await _step_physics(2)
		guard_loops += 1
	await _step_physics(2)


func _inspect_sprite_tex(sp: Sprite2D) -> Dictionary:
	if sp == null or sp.texture == null:
		return {"has_tex": false, "native": false, "w": 0, "h": 0, "px": "null", "fits": false, "region_x": -1.0}
	var sz := sp.texture.get_size()
	var fits := (not sp.region_enabled) or (sz.x >= sp.region_rect.end.x and sz.y >= sp.region_rect.end.y)
	return {
		"has_tex": true,
		"native": sp.texture.resource_path.ends_with("kenney_1bit_colored_transparent.png"),
		"w": int(round(sz.x)),
		"h": int(round(sz.y)),
		"px": _sample_tex_pixel(sp.texture),
		"fits": fits,
		"region_x": sp.region_rect.position.x,
	}


func _inspect_tile_layer(room: Node, layer_name: String) -> Dictionary:
	var layer := room.find_child(layer_name, true, false) as TileMapLayer if room != null else null
	if layer == null or layer.tile_set == null or layer.tile_set.get_source_count() == 0:
		return {"found": false, "px": "null", "phys_layers": 0, "has_poly": false, "used_cells": 0}
	var src := layer.tile_set.get_source(layer.tile_set.get_source_id(0)) as TileSetAtlasSource
	var px := _sample_tex_pixel(src.texture) if src != null else "null"
	var phys_layers := layer.tile_set.get_physics_layers_count()
	var has_poly := false
	if src != null and phys_layers > 0 and src.get_tiles_count() > 0:
		var coords := src.get_tile_id(0)
		var td := src.get_tile_data(coords, 0)
		has_poly = td != null and td.get_collision_polygons_count(0) > 0
	return {
		"found": true,
		"px": px,
		"phys_layers": phys_layers,
		"has_poly": has_poly,
		"used_cells": layer.get_used_cells().size(),
	}


func _run_exp_a_p1(opts: Dictionary) -> Dictionary:
	var m := _spawn_main(opts, true)
	var rt := m.get("runtime") as GameRuntime
	if rt == null or not rt.is_booted():
		var err_txt := String(m.call("get_last_boot_error_text"))
		await _cleanup_main(m)
		return {"ok": false, "error": "boot_failed: " + err_txt}

	await _wait_for_map(rt.exploration, "base:village")
	await _step_physics(2)

	# 降低主角血量至 10（max_hp=24），确保后续 sandbox_heal_party(8) 与 (5) 均无上限截断
	var hero := rt.world_state.get_character("base:hero").clone()
	hero.hp = 10
	rt.world_state.upsert_character(hero)

	# 从村庄北门锚点自然步入玩家神殿大厅
	_move_actor_to(rt.exploration, Vector2(320.0, 88.0))
	var entered_shrine := await _wait_for_map(rt.exploration, "pack_exp_a:shrine_hall", 40)
	await _step_physics(2)

	# 先触碰条件门（尚未交谈且未拿秘钥 -> 应被阻挡并提示）
	_move_actor_to(rt.exploration, Vector2(300.0, 96.0))
	await _step_physics(4)
	var locked_map := rt.exploration.get_active_map_id()
	var hud := m.get_node("SandboxHud")
	var locked_toast := String(hud.call("get_last_toast_text"))

	# 与守殿人 NPC 对话（推进任务至 seeking_key 并执行作者自定义动作 sandbox_heal_party(8) -> HP 18）
	var dlg_started := await _talk_to_interactable(rt, Vector2(100.0, 120.0))
	var hp_after_talk := rt.world_state.get_character("base:hero").hp
	var stage_after_talk := rt.quest_runner.get_stage("pack_exp_a:shrine_quest")
	# 再次与守殿人对话：不得重复获得 +8 治疗
	await _talk_to_interactable(rt, Vector2(100.0, 120.0))
	var hp_after_repeat_talk := rt.world_state.get_character("base:hero").hp

	# 拾取一次性宝箱（获得秘钥 + 置旗标 + 推进任务至 ready_trial）；再次交互确认防重领
	_move_actor_to(rt.exploration, Vector2(170.0, 120.0))
	await _step_physics(2)
	_press_key(rt.input, KEY_Z)
	await _step_physics(2)
	var key_count_1 := rt.world_state.get_item_count("pack_exp_a:relic_key")
	var stage_after_pickup := rt.quest_runner.get_stage("pack_exp_a:shrine_quest")
	_press_key(rt.input, KEY_Z)
	await _step_physics(2)
	var key_count_2 := rt.world_state.get_item_count("pack_exp_a:relic_key")
	var repeat_toast := String(hud.call("get_last_toast_text"))

	# 再次触碰条件门（现已满足秘钥与 ready_trial 阶段 -> 切入内殿）
	_move_actor_to(rt.exploration, Vector2(300.0, 96.0))
	var entered_sanctum := await _wait_for_map(rt.exploration, "pack_exp_a:inner_sanctum", 40)
	await _step_physics(2)

	# 步入授权 duel 遭遇区域，完成真实战斗与统一结算（记录战前 XP/金币以便精确核验固定增量）
	var xp_before_battle := rt.world_state.get_character("base:hero").xp
	var gold_before_battle := rt.world_state.get_item_count("currency:gold")
	_move_actor_to(rt.exploration, Vector2(220.0, 140.0))
	await _step_physics(4)
	var battle_started := rt.battle.is_battle_active()
	var active_battle_mode := String(rt.battle.get_active_mode_id())
	await _finish_battle_by_confirm(rt)

	var map_after_battle := rt.exploration.get_active_map_id()
	var stage_after_battle := rt.quest_runner.get_stage("pack_exp_a:shrine_quest")
	var trial_cleared := bool(rt.world_state.get_flag("pack_exp_a:trial_cleared", false))
	var hp_after_battle := rt.world_state.get_character("base:hero").hp
	var gold_after_battle := rt.world_state.get_item_count("currency:gold")
	var xp_after_battle := rt.world_state.get_character("base:hero").xp

	# 移动至可验证的非默认坐标并保存
	_move_actor_to(rt.exploration, Vector2(140.0, 200.0))
	await _step_physics(2)
	var save_res := m.call("save_game_to_slot", "slot_1") as SaveOperationResult

	var res := {
		"ok": save_res != null and save_res.ok,
		"entered_shrine": entered_shrine,
		"locked_map": locked_map,
		"locked_toast": locked_toast,
		"dlg_started": dlg_started,
		"hp_after_talk": hp_after_talk,
		"hp_after_repeat_talk": hp_after_repeat_talk,
		"stage_after_talk": stage_after_talk,
		"key_count_1": key_count_1,
		"key_count_2": key_count_2,
		"stage_after_pickup": stage_after_pickup,
		"repeat_toast": repeat_toast,
		"entered_sanctum": entered_sanctum,
		"battle_started": battle_started,
		"active_battle_mode": active_battle_mode,
		"map_after_battle": map_after_battle,
		"stage_after_battle": stage_after_battle,
		"trial_cleared": trial_cleared,
		"hp_after_battle": hp_after_battle,
		"xp_before_battle": xp_before_battle,
		"gold_before_battle": gold_before_battle,
		"gold_after_battle": gold_after_battle,
		"xp_after_battle": xp_after_battle,
		"save_ok": save_res != null and save_res.ok,
	}
	await _cleanup_main(m)
	return res


func _run_exp_a_p2(opts: Dictionary) -> Dictionary:
	var m := _spawn_main(opts, false)
	var rt := m.get("runtime") as GameRuntime
	if rt == null or not rt.is_booted():
		var err_txt := String(m.call("get_last_boot_error_text"))
		await _cleanup_main(m)
		return {"ok": false, "error": "boot_failed: " + err_txt}

	var load_res := await m.call("load_game_from_slot", "slot_1") as SaveOperationResult
	await _step_physics(2)
	var map_id := rt.exploration.get_active_map_id()
	var actor := rt.exploration.get_active_room().get_node_or_null("Player") as Node2D if rt.exploration.get_active_room() != null else null
	var pos_x := actor.global_position.x if actor != null else -1.0
	var pos_y := actor.global_position.y if actor != null else -1.0
	var active_room := rt.exploration.get_active_room()
	var zone := active_room.find_child("TrialZone", true, false) as EncounterZone2D if active_room != null else null
	var zone_found := zone != null
	var zone_enabled := zone.enabled if zone != null else true
	# 进一步步入已清除的遭遇区域位置，确认真实不重触发战斗
	_move_actor_to(rt.exploration, Vector2(220.0, 140.0))
	await _step_physics(4)
	var retriggered_battle := rt.battle.is_battle_active()

	# 经返回门回大厅再交互宝箱（防重领），随后再次穿过条件门返回内殿（确认完成后仍可自由往返且不重复增加奖励）
	_move_actor_to(rt.exploration, Vector2(32.0, 220.0))
	var returned_hall := await _wait_for_map(rt.exploration, "pack_exp_a:shrine_hall", 40)
	await _step_physics(2)
	_move_actor_to(rt.exploration, Vector2(170.0, 120.0))
	await _step_physics(2)
	_press_key(rt.input, KEY_Z)
	await _step_physics(2)
	var key_after_recheck := rt.world_state.get_item_count("pack_exp_a:relic_key")
	var chest_toast := String(m.get_node("SandboxHud").call("get_last_toast_text"))
	_move_actor_to(rt.exploration, Vector2(300.0, 96.0))
	var reentered_sanctum := await _wait_for_map(rt.exploration, "pack_exp_a:inner_sanctum", 40)
	var hero := rt.world_state.get_character("base:hero")

	var res := {
		"ok": load_res != null and load_res.ok,
		"map_id": map_id,
		"pos_x": pos_x,
		"pos_y": pos_y,
		"zone_found": zone_found,
		"zone_enabled": zone_enabled,
		"retriggered_battle": retriggered_battle,
		"stage": rt.quest_runner.get_stage("pack_exp_a:shrine_quest"),
		"met_keeper": bool(rt.world_state.get_flag("pack_exp_a:met_keeper", false)),
		"key_found": bool(rt.world_state.get_flag("pack_exp_a:key_found", false)),
		"trial_cleared": bool(rt.world_state.get_flag("pack_exp_a:trial_cleared", false)),
		"hp": hero.hp if hero != null else -1,
		"xp": hero.xp if hero != null else -1,
		"gold": rt.world_state.get_item_count("currency:gold"),
		"returned_hall": returned_hall,
		"reentered_sanctum": reentered_sanctum,
		"key_after_recheck": key_after_recheck,
		"chest_toast": chest_toast,
	}
	await _cleanup_main(m)
	return res


func _run_exp_a_reverse_p1(opts: Dictionary) -> Dictionary:
	# 逆序自由探索流程（进程 1）：先开宝箱拿钥匙 -> 尝试提前闯内殿门被拒 -> 再与守殿人交谈直接进入 ready_trial -> 重复交谈/开箱零重奖 -> 在中间阶段保存退出
	var m := _spawn_main(opts, true)
	var rt := m.get("runtime") as GameRuntime
	if rt == null or not rt.is_booted():
		var err_txt := String(m.call("get_last_boot_error_text"))
		await _cleanup_main(m)
		return {"ok": false, "error": "boot_failed: " + err_txt}

	await _wait_for_map(rt.exploration, "base:village")
	await _step_physics(2)
	var hero := rt.world_state.get_character("base:hero").clone()
	hero.hp = 10
	rt.world_state.upsert_character(hero)

	_move_actor_to(rt.exploration, Vector2(320.0, 88.0))
	var entered_shrine := await _wait_for_map(rt.exploration, "pack_exp_a:shrine_hall", 40)
	await _step_physics(2)

	# 1) 未交谈先开宝箱（方案 B：允许自由探索提前拿钥匙，任务仍留在 start）
	_move_actor_to(rt.exploration, Vector2(170.0, 120.0))
	await _step_physics(2)
	_press_key(rt.input, KEY_Z)
	await _step_physics(2)
	var key_after_early_pickup := rt.world_state.get_item_count("pack_exp_a:relic_key")
	var stage_after_early_pickup := rt.quest_runner.get_stage("pack_exp_a:shrine_quest")

	# 2) 持有钥匙但尚未接任务，尝试穿过内殿条件门 -> 必须被阻挡，防止提前打完试炼导致卡死
	_move_actor_to(rt.exploration, Vector2(300.0, 96.0))
	await _step_physics(4)
	var gate_blocked_map := rt.exploration.get_active_map_id()
	var hud := m.get_node("SandboxHud")
	var gate_blocked_toast := String(hud.call("get_last_toast_text"))

	# 3) 再与守殿人交谈 -> 自动识别已持钥匙，直接推进至 ready_trial 且治疗 +8（10 -> 18）
	var dlg_started := await _talk_to_interactable(rt, Vector2(100.0, 120.0))
	var stage_after_talk := rt.quest_runner.get_stage("pack_exp_a:shrine_quest")
	var hp_after_talk := rt.world_state.get_character("base:hero").hp

	# 4) 重复与守殿人交谈及再开箱 -> 零重复治疗、零重复发钥匙
	await _talk_to_interactable(rt, Vector2(100.0, 120.0))
	var hp_after_repeat_talk := rt.world_state.get_character("base:hero").hp
	_move_actor_to(rt.exploration, Vector2(170.0, 120.0))
	await _step_physics(2)
	_press_key(rt.input, KEY_Z)
	await _step_physics(2)
	var key_after_repeat := rt.world_state.get_item_count("pack_exp_a:relic_key")
	var chest_repeat_toast := String(hud.call("get_last_toast_text"))

	# 5) 在关键中间阶段（ready_trial）保存退出，交由独立进程 2 跨进程恢复并完成后续试炼
	var save_res := m.call("save_game_to_slot", "slot_1") as SaveOperationResult
	var res := {
		"ok": save_res != null and save_res.ok,
		"entered_shrine": entered_shrine,
		"key_after_early_pickup": key_after_early_pickup,
		"stage_after_early_pickup": stage_after_early_pickup,
		"gate_blocked_map": gate_blocked_map,
		"gate_blocked_toast": gate_blocked_toast,
		"dlg_started": dlg_started,
		"stage_after_talk": stage_after_talk,
		"hp_after_talk": hp_after_talk,
		"hp_after_repeat_talk": hp_after_repeat_talk,
		"key_after_repeat": key_after_repeat,
		"chest_repeat_toast": chest_repeat_toast,
	}
	await _cleanup_main(m)
	return res


func _run_exp_a_reverse_p2(opts: Dictionary) -> Dictionary:
	# 逆序中间阶段跨进程恢复（进程 2）：读档回到 ready_trial -> 进内殿完成试炼 -> 完成后自由往返 -> 确认遭遇区不重开战
	var m := _spawn_main(opts, false)
	var rt := m.get("runtime") as GameRuntime
	if rt == null or not rt.is_booted():
		var err_txt := String(m.call("get_last_boot_error_text"))
		await _cleanup_main(m)
		return {"ok": false, "error": "boot_failed: " + err_txt}

	var load_res := await m.call("load_game_from_slot", "slot_1") as SaveOperationResult
	await _step_physics(2)
	var restored_map := rt.exploration.get_active_map_id()
	var restored_stage := rt.quest_runner.get_stage("pack_exp_a:shrine_quest")
	var restored_key := rt.world_state.get_item_count("pack_exp_a:relic_key")
	var restored_hp := rt.world_state.get_character("base:hero").hp
	var restored_xp := rt.world_state.get_character("base:hero").xp
	var restored_gold := rt.world_state.get_item_count("currency:gold")

	# 通过内殿条件门并完成试炼战斗
	_move_actor_to(rt.exploration, Vector2(300.0, 96.0))
	var entered_sanctum := await _wait_for_map(rt.exploration, "pack_exp_a:inner_sanctum", 40)
	await _step_physics(2)
	_move_actor_to(rt.exploration, Vector2(220.0, 140.0))
	await _step_physics(4)
	var battle_started := rt.battle.is_battle_active()
	await _finish_battle_by_confirm(rt)

	var final_stage := rt.quest_runner.get_stage("pack_exp_a:shrine_quest")
	var trial_cleared := bool(rt.world_state.get_flag("pack_exp_a:trial_cleared", false))
	var final_hp := rt.world_state.get_character("base:hero").hp
	var final_gold := rt.world_state.get_item_count("currency:gold")
	var final_xp := rt.world_state.get_character("base:hero").xp

	# 完成后经返回门回大厅再经条件门重返内殿，确认无死路且不重开战
	_move_actor_to(rt.exploration, Vector2(32.0, 220.0))
	var back_hall := await _wait_for_map(rt.exploration, "pack_exp_a:shrine_hall", 40)
	await _step_physics(2)
	_move_actor_to(rt.exploration, Vector2(300.0, 96.0))
	var back_sanctum := await _wait_for_map(rt.exploration, "pack_exp_a:inner_sanctum", 40)
	await _step_physics(2)
	_move_actor_to(rt.exploration, Vector2(220.0, 140.0))
	await _step_physics(4)
	var retriggered := rt.battle.is_battle_active()
	var revisit_xp := rt.world_state.get_character("base:hero").xp
	var revisit_gold := rt.world_state.get_item_count("currency:gold")

	var res := {
		"ok": load_res != null and load_res.ok,
		"restored_map": restored_map,
		"restored_stage": restored_stage,
		"restored_key": restored_key,
		"restored_hp": restored_hp,
		"restored_xp": restored_xp,
		"restored_gold": restored_gold,
		"entered_sanctum": entered_sanctum,
		"battle_started": battle_started,
		"final_stage": final_stage,
		"trial_cleared": trial_cleared,
		"final_hp": final_hp,
		"final_gold": final_gold,
		"final_xp": final_xp,
		"back_hall": back_hall,
		"back_sanctum": back_sanctum,
		"retriggered": retriggered,
		"revisit_xp": revisit_xp,
		"revisit_gold": revisit_gold,
	}
	await _cleanup_main(m)
	return res


func _run_exp_b_p1(opts: Dictionary) -> Dictionary:
	var m := _spawn_main(opts, true)
	var rt := m.get("runtime") as GameRuntime
	if rt == null or not rt.is_booted():
		var err_txt := String(m.call("get_last_boot_error_text"))
		await _cleanup_main(m)
		return {"ok": false, "error": "boot_failed: " + err_txt}

	await _wait_for_map(rt.exploration, "base:village")
	await _step_physics(2)
	_move_actor_to(rt.exploration, Vector2(320.0, 88.0))
	var entered_vault := await _wait_for_map(rt.exploration, "pack_vault:vault_room", 40)
	await _step_physics(2)

	# 拾取无显式 pickup_flag 的默认房间持久化宝箱
	_move_actor_to(rt.exploration, Vector2(120.0, 120.0))
	await _step_physics(2)
	_press_key(rt.input, KEY_Z)
	await _step_physics(2)
	var coin_1 := rt.world_state.get_item_count("pack_vault:amber_coin")

	# 查看石牌推进任务
	_move_actor_to(rt.exploration, Vector2(200.0, 120.0))
	await _step_physics(2)
	_press_key(rt.input, KEY_Z)
	await _step_physics(2)
	var quest_stage := rt.quest_runner.get_stage("pack_vault:vault_quest")

	# 穿门返回雾灯村并存档
	_move_actor_to(rt.exploration, Vector2(280.0, 120.0))
	var returned_village := await _wait_for_map(rt.exploration, "base:village", 40)
	await _step_physics(2)
	var save_res := m.call("save_game_to_slot", "slot_1") as SaveOperationResult

	var res := {
		"ok": save_res != null and save_res.ok,
		"entered_vault": entered_vault,
		"coin_1": coin_1,
		"quest_stage": quest_stage,
		"returned_village": returned_village,
	}
	await _cleanup_main(m)
	return res


func _run_exp_b_p2(opts: Dictionary) -> Dictionary:
	var m := _spawn_main(opts, false)
	var rt := m.get("runtime") as GameRuntime
	if rt == null or not rt.is_booted():
		var err_txt := String(m.call("get_last_boot_error_text"))
		await _cleanup_main(m)
		return {"ok": false, "error": "boot_failed: " + err_txt}

	var load_res := await m.call("load_game_from_slot", "slot_1") as SaveOperationResult
	await _step_physics(2)
	var loaded_map := rt.exploration.get_active_map_id()
	# 重新进入藏宝室再交互同一无 pickup_flag 宝箱，确认默认房间键跨进程持久防重领
	await rt.exploration.enter_map("pack_vault:vault_room", "default", {}, &"", 0.0)
	await _step_physics(2)
	_move_actor_to(rt.exploration, Vector2(120.0, 120.0))
	await _step_physics(2)
	_press_key(rt.input, KEY_Z)
	await _step_physics(2)
	var res := {
		"ok": load_res != null and load_res.ok,
		"loaded_map": loaded_map,
		"coin_after_recheck": rt.world_state.get_item_count("pack_vault:amber_coin"),
		"quest_stage": rt.quest_runner.get_stage("pack_vault:vault_quest"),
		"repeat_toast": String(m.get_node("SandboxHud").call("get_last_toast_text")),
	}
	await _cleanup_main(m)
	return res


func _measure_herb_heal_in_real_battle(m: Node2D) -> Dictionary:
	var rt := m.get("runtime") as GameRuntime
	var hero := rt.world_state.get_character("base:hero").clone()
	hero.hp = 2
	rt.world_state.upsert_character(hero)
	rt.world_state.add_item("base:herb", 1)

	# 经真实遭遇请求进入默认弹幕战斗（base:cavern_bat）
	var trig := EncounterTrigger.create("base:cavern_bat", &"", {})
	m.call("_on_encounter_requested", trig)
	await _step_physics(2)
	var sess := rt.battle.get_active_session() as BulletTurnBattleSession
	if sess == null:
		return {"ok": false, "error": "battle_session_null"}
	var p_before := sess.get_party_snapshot()
	var hp_before: int = p_before[0].hp if not p_before.is_empty() else -1
	# 选择 ITEM 子菜单并确认使用 base:herb；立即在进入 ENEMY_DIALOGUE 前/刚切换时读取玩家 HP（排除敌方反击干扰）
	var sel_err := sess.select_command(BulletTurnBattleSession.Command.ITEM, true)
	await _step_physics(1)
	_press_key(rt.input, KEY_Z)
	await _step_physics(1)
	var p_after := sess.get_party_snapshot()
	var hp_after_use: int = p_after[0].hp if not p_after.is_empty() else -1
	var herbs_left: int = int(sess.get_inventory_snapshot().get("base:herb", 0))
	# 取消本场战斗以快速收尾（不依赖敌方回合计时）
	rt.battle.cancel_battle()
	await _step_physics(2)
	return {
		"ok": sel_err == OK,
		"hp_before": hp_before,
		"hp_after_use": hp_after_use,
		"heal_delta": hp_after_use - hp_before,
		"herbs_left": herbs_left,
	}


func _run_exp_c_p1(opts: Dictionary) -> Dictionary:
	var m := _spawn_main(opts, true)
	var rt := m.get("runtime") as GameRuntime
	if rt == null or not rt.is_booted():
		var err_txt := String(m.call("get_last_boot_error_text"))
		await _cleanup_main(m)
		return {"ok": false, "error": "boot_failed: " + err_txt}

	await _wait_for_map(rt.exploration, "base:village")
	await _step_physics(2)
	var combat_res := await _measure_herb_heal_in_real_battle(m)
	var save_res := m.call("save_game_to_slot", "slot_1") as SaveOperationResult
	var res := {
		"ok": bool(combat_res.get("ok", false)) and save_res != null and save_res.ok,
		"hp_before": combat_res.get("hp_before", -1),
		"hp_after_use": combat_res.get("hp_after_use", -1),
		"heal_delta": combat_res.get("heal_delta", -1),
		"herbs_left": combat_res.get("herbs_left", -1),
		"save_ok": save_res != null and save_res.ok,
	}
	await _cleanup_main(m)
	return res


func _run_exp_c_p2(opts: Dictionary) -> Dictionary:
	var m := _spawn_main(opts, false)
	var rt := m.get("runtime") as GameRuntime
	if rt == null or not rt.is_booted():
		var err_txt := String(m.call("get_last_boot_error_text"))
		await _cleanup_main(m)
		return {"ok": false, "error": "boot_failed: " + err_txt}

	# 先尝试读取旧顺位存档 -> 必须报告 CODE_PACK_ORDER_MISMATCH 并展示期望顺序
	var load_res := await m.call("load_game_from_slot", "slot_1") as SaveOperationResult
	var title_status := String(m.get_node("SandboxHud").call("get_title_status_text"))

	# 开始新游戏并在真实战斗中使用 base:herb，观察反序后的实际治疗量（+10）
	var ng_err := await m.call("start_new_game") as Error
	await _step_physics(2)
	var combat_res := await _measure_herb_heal_in_real_battle(m)
	var res := {
		"ok": ng_err == OK and bool(combat_res.get("ok", false)) and load_res != null and not load_res.ok,
		"load_ok": load_res.ok if load_res != null else true,
		"load_code": load_res.code if load_res != null else "",
		"title_status": title_status,
		"hp_before": combat_res.get("hp_before", -1),
		"hp_after_use": combat_res.get("hp_after_use", -1),
		"heal_delta": combat_res.get("heal_delta", -1),
	}
	await _cleanup_main(m)
	return res


func _sample_tex_pixel(tex: Texture2D) -> String:
	if tex == null:
		return "null"
	var img := tex.get_image()
	if img == null or img.is_empty():
		return "empty"
	var c := img.get_pixel(0, 0)
	return "%d,%d,%d" % [int(round(c.r * 255.0)), int(round(c.g * 255.0)), int(round(c.b * 255.0))]


func _run_exp_d_p1(opts: Dictionary) -> Dictionary:
	var m := _spawn_main(opts, true)
	var rt := m.get("runtime") as GameRuntime
	if rt == null or not rt.is_booted():
		var err_txt := String(m.call("get_last_boot_error_text"))
		await _cleanup_main(m)
		return {"ok": false, "error": "boot_failed: " + err_txt}

	await _wait_for_map(rt.exploration, "base:village")
	await _step_physics(2)

	var v_room := rt.exploration.get_active_room()
	var player_sp := v_room.get_node("Player/Sprite") as Sprite2D
	var lantern_sp := v_room.get_node("VillageLantern/Sprite") as Sprite2D
	var crate_sp := v_room.get_node("SupplyCrate/Sprite") as Sprite2D
	var decor_sp := v_room.get_node("Decor/Path_2") as Sprite2D
	var bat_ov := m.get_node("BattleOverlay") as DefaultBattleOverlay
	var soul_at := bat_ov.soul_texture as AtlasTexture

	var bgm_player := rt.audio.get_node("BgmPlayer") as AudioStreamPlayer
	var village_bgm_is_wav := bgm_player != null and bgm_player.stream is AudioStreamWAV
	var village_bgm_id := String(rt.audio.get_current_bgm_id())
	var player_px := _sample_tex_pixel(player_sp.texture)
	var decor_px := _sample_tex_pixel(decor_sp.texture)
	var soul_px := _sample_tex_pixel(soul_at.atlas if soul_at != null else null)

	# 切换雾灯 2 次：贴图不得回退原生，region_rect 正常切换
	var r0 := lantern_sp.region_rect.position.x
	v_room.call("toggle_lantern")
	var lantern_px_lit := _sample_tex_pixel(lantern_sp.texture)
	var r1 := lantern_sp.region_rect.position.x
	v_room.call("toggle_lantern")
	var lantern_px_off := _sample_tex_pixel(lantern_sp.texture)
	var r2 := lantern_sp.region_rect.position.x

	# 开补给箱：贴图保持替换，仍正常发 2 份药草
	_move_actor_to(rt.exploration, Vector2(150.0, 246.0))
	await _step_physics(1)
	_press_key(rt.input, KEY_Z)
	await _step_physics(1)
	var crate_px := _sample_tex_pixel(crate_sp.texture)
	var herbs_after_crate := rt.world_state.get_item_count("base:herb")

	# 切入矿洞检查矿洞图集与 BGM 替换，再进战斗检查战斗 BGM 替换及战后恢复矿洞 BGM
	rt.world_state.set_flag("cave_unlocked", true)
	await rt.exploration.enter_map("base:cavern", "default", {}, &"", 0.0)
	await _step_physics(2)
	var cavern_bgm_is_wav := bgm_player != null and bgm_player.stream is AudioStreamWAV
	var cavern_bgm_id := String(rt.audio.get_current_bgm_id())

	m.call("_on_encounter_requested", EncounterTrigger.create("base:cavern_bat", &"", {}))
	await _step_physics(2)
	var battle_bgm_is_wav := bgm_player != null and bgm_player.stream is AudioStreamWAV
	var battle_bgm_id := String(rt.audio.get_current_bgm_id())
	rt.battle.cancel_battle()
	await _step_physics(2)
	var restored_cavern_bgm_id := String(rt.audio.get_current_bgm_id())
	var restored_cavern_is_wav := bgm_player != null and bgm_player.stream is AudioStreamWAV

	# 回雾灯村点亮雾灯并保存（用于进程 2 移除资源包后验证读档不被阻断且原生视觉恢复）
	await rt.exploration.enter_map("base:village", "default", {}, &"", 0.0)
	await _step_physics(2)
	rt.exploration.get_active_room().call("toggle_lantern")
	var reenter_lantern_px := _sample_tex_pixel((rt.exploration.get_active_room().get_node("VillageLantern/Sprite") as Sprite2D).texture)
	var save_res := m.call("save_game_to_slot", "slot_1") as SaveOperationResult

	var res := {
		"ok": save_res != null and save_res.ok,
		"village_bgm_is_wav": village_bgm_is_wav,
		"village_bgm_id": village_bgm_id,
		"player_px": player_px,
		"decor_px": decor_px,
		"soul_px": soul_px,
		"lantern_px_lit": lantern_px_lit,
		"lantern_px_off": lantern_px_off,
		"lantern_region_changed": r0 != r1 and r0 == r2,
		"crate_px": crate_px,
		"herbs_after_crate": herbs_after_crate,
		"cavern_bgm_is_wav": cavern_bgm_is_wav,
		"cavern_bgm_id": cavern_bgm_id,
		"battle_bgm_is_wav": battle_bgm_is_wav,
		"battle_bgm_id": battle_bgm_id,
		"restored_cavern_bgm_id": restored_cavern_bgm_id,
		"restored_cavern_is_wav": restored_cavern_is_wav,
		"reenter_lantern_px": reenter_lantern_px,
	}
	await _cleanup_main(m)
	return res


func _run_exp_d_p2(opts: Dictionary) -> Dictionary:
	var m := _spawn_main(opts, false)
	var rt := m.get("runtime") as GameRuntime
	if rt == null or not rt.is_booted():
		var err_txt := String(m.call("get_last_boot_error_text"))
		await _cleanup_main(m)
		return {"ok": false, "error": "boot_failed: " + err_txt}

	var load_res := await m.call("load_game_from_slot", "slot_1") as SaveOperationResult
	await _step_physics(2)
	var v_room := rt.exploration.get_active_room()
	var lantern_sp := v_room.get_node("VillageLantern/Sprite") as Sprite2D
	var decor_sp := v_room.get_node("Decor/Path_2") as Sprite2D
	var bat_ov := m.get_node("BattleOverlay") as DefaultBattleOverlay
	var soul_at := bat_ov.soul_texture as AtlasTexture
	var bgm_player := rt.audio.get_node("BgmPlayer") as AudioStreamPlayer
	var res := {
		"ok": load_res != null and load_res.ok,
		"map_id": rt.exploration.get_active_map_id(),
		"lantern_lit": bool(v_room.get("lantern_lit")),
		"herbs": rt.world_state.get_item_count("base:herb"),
		"lantern_native_path": lantern_sp.texture.resource_path if lantern_sp.texture != null else "",
		"decor_native_path": decor_sp.texture.resource_path if decor_sp.texture != null else "",
		"soul_native_path": soul_at.atlas.resource_path if (soul_at != null and soul_at.atlas != null) else "",
		"bgm_is_ogg": bgm_player != null and bgm_player.stream is AudioStreamOggVorbis,
		"bgm_id": String(rt.audio.get_current_bgm_id()),
	}
	await _cleanup_main(m)
	return res


func _run_exp_d_partial_p1(opts: Dictionary) -> Dictionary:
	# 部分尺寸图集动态状态验证（进程 1）：校验初始态、雾灯熄灭/点亮/再熄灭/再点亮、补给箱关闭/打开/重复交互、离房重进与保存
	var m := _spawn_main(opts, true)
	var rt := m.get("runtime") as GameRuntime
	if rt == null or not rt.is_booted():
		var err_txt := String(m.call("get_last_boot_error_text"))
		await _cleanup_main(m)
		return {"ok": false, "error": "boot_failed: " + err_txt}

	await _wait_for_map(rt.exploration, "base:village")
	await _step_physics(2)
	var v_room := rt.exploration.get_active_room()
	var lantern_sp := v_room.get_node("VillageLantern/Sprite") as Sprite2D
	var crate_sp := v_room.get_node("SupplyCrate/Sprite") as Sprite2D
	var pedestal_sp := v_room.get_node("SavePedestal/Sprite") as Sprite2D
	var player_sp := v_room.get_node("Player/Sprite") as Sprite2D

	var init_lantern := _inspect_sprite_tex(lantern_sp)
	var init_crate := _inspect_sprite_tex(crate_sp)
	var init_pedestal := _inspect_sprite_tex(pedestal_sp)
	var init_player := _inspect_sprite_tex(player_sp)

	# 雾灯：熄灭 -> 点亮 -> 再熄灭 -> 点亮保留（供离房重进与存档恢复验证）
	v_room.call("toggle_lantern")
	var lit_lantern := _inspect_sprite_tex(lantern_sp)
	v_room.call("toggle_lantern")
	var off2_lantern := _inspect_sprite_tex(lantern_sp)
	v_room.call("toggle_lantern")

	# 补给箱：关闭 -> 打开（领 2 药草）-> 重复交互
	_move_actor_to(rt.exploration, Vector2(150.0, 246.0))
	await _step_physics(1)
	_press_key(rt.input, KEY_Z)
	await _step_physics(1)
	var open_crate := _inspect_sprite_tex(crate_sp)
	var herbs_1 := rt.world_state.get_item_count("base:herb")
	_press_key(rt.input, KEY_Z)
	await _step_physics(1)
	var repeat_crate := _inspect_sprite_tex(crate_sp)
	var herbs_2 := rt.world_state.get_item_count("base:herb")

	# 离房切至矿洞再返回雾灯村，核对离房重进后动态对象贴图一致
	rt.world_state.set_flag("cave_unlocked", true)
	await rt.exploration.enter_map("base:cavern", "default", {}, &"", 0.0)
	await _step_physics(2)
	await rt.exploration.enter_map("base:village", "default", {}, &"", 0.0)
	await _step_physics(2)
	var v2 := rt.exploration.get_active_room()
	var reenter_lantern := _inspect_sprite_tex(v2.get_node("VillageLantern/Sprite") as Sprite2D)
	var reenter_crate := _inspect_sprite_tex(v2.get_node("SupplyCrate/Sprite") as Sprite2D)
	var reenter_pedestal := _inspect_sprite_tex(v2.get_node("SavePedestal/Sprite") as Sprite2D)

	var save_res := m.call("save_game_to_slot", "slot_1") as SaveOperationResult
	var res := {
		"ok": save_res != null and save_res.ok,
		"init_lantern": init_lantern,
		"lit_lantern": lit_lantern,
		"off2_lantern": off2_lantern,
		"init_crate": init_crate,
		"open_crate": open_crate,
		"repeat_crate": repeat_crate,
		"init_pedestal": init_pedestal,
		"init_player": init_player,
		"reenter_lantern": reenter_lantern,
		"reenter_crate": reenter_crate,
		"reenter_pedestal": reenter_pedestal,
		"herbs_1": herbs_1,
		"herbs_2": herbs_2,
	}
	await _cleanup_main(m)
	return res


func _run_exp_d_partial_p2(opts: Dictionary) -> Dictionary:
	# 部分尺寸图集（或移除资源包后）的跨进程读档恢复校验（已点亮雾灯 + 已打开补给箱）
	var m := _spawn_main(opts, false)
	var rt := m.get("runtime") as GameRuntime
	if rt == null or not rt.is_booted():
		var err_txt := String(m.call("get_last_boot_error_text"))
		await _cleanup_main(m)
		return {"ok": false, "error": "boot_failed: " + err_txt}

	var load_res := await m.call("load_game_from_slot", "slot_1") as SaveOperationResult
	await _step_physics(2)
	var v_room := rt.exploration.get_active_room()
	var res := {
		"ok": load_res != null and load_res.ok,
		"map_id": rt.exploration.get_active_map_id(),
		"lantern_lit": bool(v_room.get("lantern_lit")) if v_room != null else false,
		"crate_opened": bool(rt.world_state.get_flag("crate_opened", false)),
		"herbs": rt.world_state.get_item_count("base:herb"),
		"lantern": _inspect_sprite_tex(v_room.get_node("VillageLantern/Sprite") as Sprite2D) if v_room != null else {},
		"crate": _inspect_sprite_tex(v_room.get_node("SupplyCrate/Sprite") as Sprite2D) if v_room != null else {},
		"pedestal": _inspect_sprite_tex(v_room.get_node("SavePedestal/Sprite") as Sprite2D) if v_room != null else {},
	}
	await _cleanup_main(m)
	return res


func _run_exp_d_player_art_p1(opts: Dictionary) -> Dictionary:
	# 玩家自有表现资源包实测（进程 1）：校验自定义瓦片图集 + 碰撞层 + 房间 BGM + 战斗 BGM 交接恢复，并在玩家房保存进度
	var m := _spawn_main(opts, true)
	var rt := m.get("runtime") as GameRuntime
	if rt == null or not rt.is_booted():
		var err_txt := String(m.call("get_last_boot_error_text"))
		await _cleanup_main(m)
		return {"ok": false, "error": "boot_failed: " + err_txt}

	await _wait_for_map(rt.exploration, "base:village")
	await _step_physics(2)
	var hero := rt.world_state.get_character("base:hero").clone()
	hero.hp = 10
	rt.world_state.upsert_character(hero)

	_move_actor_to(rt.exploration, Vector2(320.0, 88.0))
	var entered_shrine := await _wait_for_map(rt.exploration, "pack_exp_a:shrine_hall", 40)
	await _step_physics(2)

	var bgm_player := rt.audio.get_node("BgmPlayer") as AudioStreamPlayer
	var room_bgm_id := String(rt.audio.get_current_bgm_id())
	var room_bgm_is_wav := bgm_player != null and bgm_player.stream is AudioStreamWAV
	var walls_info := _inspect_tile_layer(rt.exploration.get_active_room(), "SolidWalls")

	# 交谈 + 开箱推进至 ready_trial 并在玩家房内存档（供进程 2 移除表现包后继续完成试炼）
	await _talk_to_interactable(rt, Vector2(100.0, 120.0))
	_move_actor_to(rt.exploration, Vector2(170.0, 120.0))
	await _step_physics(2)
	_press_key(rt.input, KEY_Z)
	await _step_physics(2)
	_move_actor_to(rt.exploration, Vector2(140.0, 160.0))
	await _step_physics(2)
	var save_res := m.call("save_game_to_slot", "slot_1") as SaveOperationResult

	# 进一步进入内殿触发玩家遭遇验证玩家战斗 BGM 切换与战后恢复玩家房间音乐（取消本场预览战斗，不改已存盘态）
	_move_actor_to(rt.exploration, Vector2(300.0, 96.0))
	var entered_sanctum := await _wait_for_map(rt.exploration, "pack_exp_a:inner_sanctum", 40)
	await _step_physics(2)
	_move_actor_to(rt.exploration, Vector2(220.0, 140.0))
	await _step_physics(4)
	var battle_started := rt.battle.is_battle_active()
	var battle_bgm_id := String(rt.audio.get_current_bgm_id())
	var battle_bgm_is_wav := bgm_player != null and bgm_player.stream is AudioStreamWAV
	rt.battle.cancel_battle()
	await _step_physics(2)
	var restored_room_bgm_id := String(rt.audio.get_current_bgm_id())
	var restored_room_bgm_is_wav := bgm_player != null and bgm_player.stream is AudioStreamWAV

	var res := {
		"ok": save_res != null and save_res.ok,
		"entered_shrine": entered_shrine,
		"entered_sanctum": entered_sanctum,
		"walls_info": walls_info,
		"room_bgm_id": room_bgm_id,
		"room_bgm_is_wav": room_bgm_is_wav,
		"battle_started": battle_started,
		"battle_bgm_id": battle_bgm_id,
		"battle_bgm_is_wav": battle_bgm_is_wav,
		"restored_room_bgm_id": restored_room_bgm_id,
		"restored_room_bgm_is_wav": restored_room_bgm_is_wav,
		"stage_saved": rt.quest_runner.get_stage("pack_exp_a:shrine_quest"),
	}
	await _cleanup_main(m)
	return res


func _run_exp_d_player_art_p2(opts: Dictionary) -> Dictionary:
	# 仅移除独立玩家表现 resourcepack 后在全新进程重启：读档成功 -> 瓦片图集回退但碰撞完好 -> 无可选音乐仍可进内殿完成试炼与结算
	var m := _spawn_main(opts, false)
	var rt := m.get("runtime") as GameRuntime
	if rt == null or not rt.is_booted():
		var err_txt := String(m.call("get_last_boot_error_text"))
		await _cleanup_main(m)
		return {"ok": false, "error": "boot_failed: " + err_txt}

	var load_res := await m.call("load_game_from_slot", "slot_1") as SaveOperationResult
	await _step_physics(2)
	var restored_map := rt.exploration.get_active_map_id()
	var actor := rt.exploration.get_active_room().get_node_or_null("Player") as Node2D if rt.exploration.get_active_room() != null else null
	var pos_x := actor.global_position.x if actor != null else -1.0
	var pos_y := actor.global_position.y if actor != null else -1.0
	var walls_info := _inspect_tile_layer(rt.exploration.get_active_room(), "SolidWalls")
	var restored_stage := rt.quest_runner.get_stage("pack_exp_a:shrine_quest")
	var restored_key := rt.world_state.get_item_count("pack_exp_a:relic_key")
	var restored_xp := rt.world_state.get_character("base:hero").xp
	var restored_gold := rt.world_state.get_item_count("currency:gold")

	# 缺少可选表现资源包时继续穿门、开战、结算并完成任务
	_move_actor_to(rt.exploration, Vector2(300.0, 96.0))
	var entered_sanctum := await _wait_for_map(rt.exploration, "pack_exp_a:inner_sanctum", 40)
	await _step_physics(2)
	_move_actor_to(rt.exploration, Vector2(220.0, 140.0))
	await _step_physics(4)
	var battle_started := rt.battle.is_battle_active()
	await _finish_battle_by_confirm(rt)

	var hero := rt.world_state.get_character("base:hero")
	var res := {
		"ok": load_res != null and load_res.ok,
		"restored_map": restored_map,
		"pos_x": pos_x,
		"pos_y": pos_y,
		"walls_info": walls_info,
		"restored_stage": restored_stage,
		"restored_key": restored_key,
		"restored_xp": restored_xp,
		"restored_gold": restored_gold,
		"entered_sanctum": entered_sanctum,
		"battle_started": battle_started,
		"final_stage": rt.quest_runner.get_stage("pack_exp_a:shrine_quest"),
		"trial_cleared": bool(rt.world_state.get_flag("pack_exp_a:trial_cleared", false)),
		"final_hp": hero.hp if hero != null else -1,
		"final_xp": hero.xp if hero != null else -1,
		"final_gold": rt.world_state.get_item_count("currency:gold"),
	}
	await _cleanup_main(m)
	return res


func _run_exp_e_p1(opts: Dictionary) -> Dictionary:
	var m := _spawn_main(opts, true)
	var rt := m.get("runtime") as GameRuntime
	if rt == null or not rt.is_booted():
		var err_txt := String(m.call("get_last_boot_error_text"))
		await _cleanup_main(m)
		return {"ok": false, "error": "boot_failed: " + err_txt}

	await _wait_for_map(rt.exploration, "base:village")
	await _step_physics(2)
	_move_actor_to(rt.exploration, Vector2(320.0, 88.0))
	await _wait_for_map(rt.exploration, "pack_exp_a:shrine_hall", 40)
	await _step_physics(2)
	# 第一次存档（产生主档）
	var s1 := m.call("save_game_to_slot", "slot_1") as SaveOperationResult
	# 打开宝箱后再第二次存档（产生可验证的 .bak 备份 + 更新主档）
	_move_actor_to(rt.exploration, Vector2(170.0, 120.0))
	await _step_physics(2)
	_press_key(rt.input, KEY_Z)
	await _step_physics(2)
	var s2 := m.call("save_game_to_slot", "slot_1") as SaveOperationResult
	var res := {
		"ok": s1 != null and s1.ok and s2 != null and s2.ok,
		"relic_key": rt.world_state.get_item_count("pack_exp_a:relic_key"),
		"map_id": rt.exploration.get_active_map_id(),
	}
	await _cleanup_main(m)
	return res


func _run_exp_e_p2_scene_a(opts: Dictionary) -> Dictionary:
	var m := _spawn_main(opts, false)
	await process_frame
	var hud := m.get_node("SandboxHud")
	var fail_kind := String(m.call("get_last_boot_failure_kind"))
	var boot_err_vis := bool(hud.call("is_boot_error_visible"))
	var safe_btn_vis := bool(hud.call("is_safe_mode_button_visible"))
	var err_text := String(hud.call("get_title_status_text"))

	# 通过安全模式入口进入纯第一方只读安全模式
	var entered_safe := bool(m.call("enter_safe_mode"))
	await process_frame
	var is_safe := bool(m.call("is_safe_mode"))
	var safe_title_text := String(hud.call("get_title_status_text"))

	# 尝试读取依赖被跳过 datapack 的旧档 -> 必须被拒绝且展示恢复信息
	var load_res := await m.call("load_game_from_slot", "slot_1") as SaveOperationResult
	var recovery_text := String(hud.call("get_title_status_text"))

	# 开始纯第一方新游戏并分别通过暂停菜单与存档石碑（2 次）尝试写入 -> 全部必须被只读拦截
	var ng_err := await m.call("start_new_game") as Error
	await _step_physics(2)
	var rt := m.get("runtime") as GameRuntime
	var pause_menu := m.get_node("PauseSaveMenu") as DefaultPauseSaveMenu
	m.call("_open_pause_menu_if_allowed")
	await process_frame
	pause_menu.save_requested.emit("slot_1")
	await process_frame
	var pause_status := pause_menu.get_status_message()
	pause_menu.close_menu()
	await _step_physics(1)

	# 走到雾灯村存档石碑（Vector2(416, 260)）交互两次
	_move_actor_to(rt.exploration, Vector2(416.0, 244.0))
	await _step_physics(1)
	_press_key(rt.input, KEY_Z)
	await _step_physics(1)
	var pedestal_toast_1 := String(hud.call("get_last_toast_text"))
	_press_key(rt.input, KEY_Z)
	await _step_physics(1)
	var pedestal_toast_2 := String(hud.call("get_last_toast_text"))
	var direct_save := m.call("save_game_to_slot", "slot_1") as SaveOperationResult

	var res := {
		"ok": fail_kind == "pack_config" and entered_safe and is_safe and ng_err == OK and direct_save != null and not direct_save.ok,
		"fail_kind": fail_kind,
		"boot_err_vis": boot_err_vis,
		"safe_btn_vis": safe_btn_vis,
		"err_text": err_text,
		"entered_safe": entered_safe,
		"is_safe": is_safe,
		"safe_title_text": safe_title_text,
		"load_ok": load_res.ok if load_res != null else true,
		"load_code": load_res.code if load_res != null else "",
		"recovery_text": recovery_text,
		"pause_status": pause_status,
		"pedestal_toast_1": pedestal_toast_1,
		"pedestal_toast_2": pedestal_toast_2,
		"direct_save_err": direct_save.error if direct_save != null else OK,
	}
	await _cleanup_main(m)
	return res


func _run_exp_e_p2_scene_b(opts: Dictionary) -> Dictionary:
	var m := _spawn_main(opts, false)
	await process_frame
	var rt := m.get("runtime") as GameRuntime
	if rt == null or not rt.is_booted():
		var err_txt := String(m.call("get_last_boot_error_text"))
		await _cleanup_main(m)
		return {"ok": false, "error": "boot_failed: " + err_txt}

	var hud := m.get_node("SandboxHud")
	var title_vis := bool(hud.call("is_title_visible"))
	var load_res := await m.call("load_game_from_slot", "slot_1") as SaveOperationResult
	var title_status := String(hud.call("get_title_status_text"))
	var res := {
		"ok": title_vis and load_res != null and not load_res.ok,
		"title_vis": title_vis,
		"load_ok": load_res.ok if load_res != null else true,
		"load_code": load_res.code if load_res != null else "",
		"title_status": title_status,
		"is_safe": bool(m.call("is_safe_mode")),
	}
	await _cleanup_main(m)
	return res


func _run_exp_e_p3_restored(opts: Dictionary) -> Dictionary:
	var m := _spawn_main(opts, false)
	var rt := m.get("runtime") as GameRuntime
	if rt == null or not rt.is_booted():
		var err_txt := String(m.call("get_last_boot_error_text"))
		await _cleanup_main(m)
		return {"ok": false, "error": "boot_failed: " + err_txt}

	var load_res := await m.call("load_game_from_slot", "slot_1") as SaveOperationResult
	await _step_physics(2)
	var save_again := m.call("save_game_to_slot", "slot_1") as SaveOperationResult
	var res := {
		"ok": load_res != null and load_res.ok and save_again != null and save_again.ok,
		"map_id": rt.exploration.get_active_map_id(),
		"relic_key": rt.world_state.get_item_count("pack_exp_a:relic_key"),
		"save_again_ok": save_again != null and save_again.ok,
	}
	await _cleanup_main(m)
	return res


func _run_supp6_default_install(opts: Dictionary) -> Dictionary:
	# 绝不传 pack_paths_override 或 packs_dir_override：完全走普通玩家默认 user://packs 发现链路！
	var mode := String(opts.get("mode", "discover"))
	var skip_title := (mode == "discover" or mode == "order_check" or mode == "save_and_enter")
	var m := _MAIN_SCENE.instantiate() as Node2D
	var save_dir := String(opts.get("save-dir", ""))
	if not save_dir.is_empty():
		m.set("save_dir_override", save_dir)
	m.set("skip_title_on_ready", skip_title)
	m.set("map_transition_fade_sec", 0.0)
	root.add_child(m)
	await process_frame

	var user_packs_abs := PackPathResolver.get_display_packs_dir()
	var rt := m.get("runtime") as GameRuntime
	if rt == null or not rt.is_booted():
		var err_txt := String(m.call("get_last_boot_error_text"))
		var kind := String(m.call("get_last_boot_failure_kind"))
		await _cleanup_main(m)
		return {
			"ok": false,
			"boot_failed": true,
			"fail_kind": kind,
			"boot_error": err_txt,
			"user_packs_abs": user_packs_abs,
		}

	var dp_ids: Array[String] = []
	for desc in rt.content_registry.get_datapacks():
		dp_ids.append(desc.id)

	var out: Dictionary = {
		"ok": true,
		"user_packs_abs": user_packs_abs,
		"pack_source": String(m.call("get_active_pack_source")),
		"pack_count": (m.call("get_active_pack_paths") as PackedStringArray).size(),
		"datapack_ids": dp_ids,
	}

	if mode == "discover" or mode == "save_and_enter":
		await _wait_for_map(rt.exploration, "base:village")
		await _step_physics(2)
		var enter_target := String(opts.get("enter-room", ""))
		if not enter_target.is_empty():
			_move_actor_to(rt.exploration, Vector2(320.0, 88.0))
			out["entered_room"] = await _wait_for_map(rt.exploration, enter_target, 40)
			out["active_map_id"] = rt.exploration.get_active_map_id()
		if mode == "save_and_enter":
			var sr := m.call("save_game_to_slot", "slot_1") as SaveOperationResult
			out["save_ok"] = sr != null and sr.ok
	elif mode == "order_check":
		await _wait_for_map(rt.exploration, "base:village")
		await _step_physics(2)
		var combat_res := await _measure_herb_heal_in_real_battle(m)
		out["heal_delta"] = combat_res.get("heal_delta", -1)
	elif mode == "try_load":
		var lr := await m.call("load_game_from_slot", "slot_1") as SaveOperationResult
		out["load_ok"] = lr != null and lr.ok
		out["load_code"] = lr.code if lr != null else ""
		out["title_status"] = String(m.get_node("SandboxHud").call("get_title_status_text"))
		out["active_map_id"] = rt.exploration.get_active_map_id()

	await _cleanup_main(m)
	return out
