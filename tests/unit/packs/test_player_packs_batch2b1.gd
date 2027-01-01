# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## Step 5D 批 2B-1 真实组合测试套件（ADR-0016 四项纠偏 + 补充验收 1/4/5/6/7 + 验收 A–G）。
## 全程复用真实 GameRuntime、PackLoader、PackExporter、PackRoomRuntime、DataRoomBuilder、
## PackPresentationHelper、PlayerContentBridge、ExplorationRunner、BattleRunner、
## GameplayFlowCoordinator、DialogueService、AudioService、QuestRunner 与 SaveRepository。

class ToggleableFailPolicy:
	extends BattleSettlementPolicy

	var fail_settlement: bool = false

	func _apply_to_staging(result: BattleResult, staging: WorldState, action_catalog: ActionCatalog) -> Error:
		if fail_settlement:
			return ERR_CANT_ACQUIRE_RESOURCE
		return super._apply_to_staging(result, staging, action_catalog)


class ErrorOnStartDialogueDriver:
	extends RefCounted

	func start_session(_id: String, _cue: String, _staging: WorldState, _cat: ActionCatalog, _stages: Dictionary) -> Dictionary:
		return {"ok": false, "error": ERR_CANT_CREATE, "ended": false, "dirty": false, "line": null}

	func cancel_session() -> void:
		pass


class CommitFailDialogueDriver:
	extends RefCounted

	func start_session(_id: String, _cue: String, staging: WorldState, _cat: ActionCatalog, _stages: Dictionary) -> Dictionary:
		# 写坏 staging 节点数或直接塞超限条目触发 commit_from_staging 失败
		var line := DialogueLineView.new()
		line.speaker = "测试"
		line.text = "第一句"
		return {"ok": true, "error": OK, "ended": false, "dirty": false, "line": line}

	func advance_session(_choice: int, staging: WorldState, _cat: ActionCatalog, _stages: Dictionary) -> Dictionary:
		if staging != null:
			var err := staging.set_flag("pack_g:commit_fail_probe", true)
			if err != OK:
				return {"ok": false, "error": err, "ended": false, "dirty": false, "line": null}
		return {"ok": true, "error": OK, "ended": true, "dirty": true, "line": null}

	func cancel_session() -> void:
		pass


var _stage: Node2D
var _temp_dirs: Array[String] = []


func before_each() -> void:
	_stage = Node2D.new()
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.add_child(_stage)
	_temp_dirs.clear()


func after_each() -> void:
	if _stage != null and is_instance_valid(_stage):
		if _stage.get_parent() != null:
			_stage.get_parent().remove_child(_stage)
		_stage.free()
	_stage = null
	for d in _temp_dirs:
		_remove_dir_recursive(d)
	_temp_dirs.clear()


func test_acceptance_a_and_b_pickup_default_persistence_and_redelivery_bypass_condition() -> void:
	var work_dir := _make_temp_dir("b2b1_ab")
	var base_compiled := _make_base_bundle().compile(null, false)
	assert_true(base_compiled.ok)

	# 构建真实玩家包：
	# - room_a 与 room_b 均含同名交互点 "shared_chest"（不写 pickup_flag，测试默认房间状态持久化与跨房隔离）
	# - room_a 另含 "key_chest"（condition: 未持有 pack_p:key 时才允许开箱 + quest_event_id: pack_p:got_key，测试验收 B）
	# - room_a 另含 "unmatched_chest"（quest_event_id 合法但当前无匹配任务规则，验证不误判失败）
	var room_a_scene := _make_pickup_room_a()
	var room_b_scene := _make_pickup_room_b()

	var proj := PackProjectResource.new()
	proj.pack_id = "pack_p"
	proj.kind = "datapack"
	proj.version = "1.0.0"
	var bundle := ContentBundleResource.new()
	bundle.items.append(_make_item("pack_p:coin", "古币", false, 0))
	bundle.items.append(_make_item("pack_p:key", "秘银钥匙", false, 0))

	# 任务 1：普通宝箱推进（room_a / room_b 的 shared_chest）
	var q_coin := QuestResource.new()
	q_coin.id = "pack_p:coin_quest"
	q_coin.initial_stage = "start"
	q_coin.stages = PackedStringArray(["start", "found_a"])
	var r_coin := QuestRuleResource.new()
	r_coin.rule_id = "got_a"
	r_coin.from_stage = "start"
	r_coin.event_id = "pack_p:opened_a"
	r_coin.to_stage = "found_a"
	q_coin.rules.append(r_coin)
	bundle.quests.append(q_coin)

	# 任务 2：key_chest 推进并调用作者开放的可恢复故障动作 sync_key_record
	var q_key := QuestResource.new()
	q_key.id = "pack_p:key_quest"
	q_key.initial_stage = "searching"
	q_key.stages = PackedStringArray(["searching", "has_key"])
	var r_key := QuestRuleResource.new()
	r_key.rule_id = "deliver_key"
	r_key.from_stage = "searching"
	r_key.event_id = "pack_p:got_key"
	r_key.to_stage = "has_key"
	var act_sync := ActionCallResource.new()
	act_sync.kind = ActionCallResource.Kind.CUSTOM
	act_sync.custom_action_name = "sync_key_record"
	act_sync.custom_params = {}
	r_key.actions.append(act_sync)
	q_key.rules.append(r_key)
	bundle.quests.append(q_key)

	# 任务 3：tight_chest 专用可故障任务（用于验证 WorldState 满预算时记录待补派状态失败的显式报错）
	var q_tight := QuestResource.new()
	q_tight.id = "pack_p:tight_quest"
	q_tight.initial_stage = "waiting"
	q_tight.stages = PackedStringArray(["waiting", "synced"])
	var r_tight := QuestRuleResource.new()
	r_tight.rule_id = "deliver_tight"
	r_tight.from_stage = "waiting"
	r_tight.event_id = "pack_p:got_tight"
	r_tight.to_stage = "synced"
	var act_tight := ActionCallResource.new()
	act_tight.kind = ActionCallResource.Kind.CUSTOM
	act_tight.custom_action_name = "sync_key_record"
	act_tight.custom_params = {}
	r_tight.actions.append(act_tight)
	q_tight.rules.append(r_tight)
	bundle.quests.append(q_tight)

	proj.content_bundle = bundle
	proj.room_entries.append({"id": "pack_p:room_a", "scene": room_a_scene, "display_name": "藏宝室甲"})
	proj.room_entries.append({"id": "pack_p:room_b", "scene": room_b_scene, "display_name": "藏宝室乙"})
	var zip_path := work_dir.path_join("pack_p.zip")
	var exp_res := PackExporter.export_pack_to_zip(proj, zip_path)
	assert_true(bool(exp_res["ok"]), "验收 A/B 测试包导出应通过：%s" % str(exp_res["diagnostics"]))

	var action_state := {"fail": true, "ok_calls": 0}
	var save_dir := work_dir.path_join("saves")
	var sync_handler := func(_w: WorldState, _p: Dictionary) -> Error:
		if bool(action_state["fail"]):
			return ERR_CANT_ACQUIRE_RESOURCE
		action_state["ok_calls"] = int(action_state["ok_calls"]) + 1
		return OK
	var rt := _boot_runtime_with_pack(
		base_compiled.get_base_definitions_copy(),
		PackedStringArray([zip_path]),
		save_dir,
		[{"name": "sync_key_record", "schema": {}, "handler": sync_handler}]
	)
	var manifest := PackCapabilityManifest.new()
	manifest.allowed_action_names = PackedStringArray([
		"set_flag", "clear_flag", "add_item", "remove_item", "set_room_value", "sync_key_record"
	])
	assert_error_code(rt.exploration.register_map("base:village", _make_first_party_room_scene()), OK)
	var pr := PackRoomRuntime.new()
	var setup := pr.setup_from_runtime(rt, manifest)
	assert_true(bool(setup["ok"]), "验收 A/B 装配应通过：%s" % str(setup["diagnostics"]))

	var bridge := PlayerContentBridge.new()
	assert_error_code(bridge.bind_runtime(rt, pr.get_decode_context()), OK)
	var events_log: Array[Dictionary] = []
	var autosave_cfg := {"slot": "", "saved_ok": false}
	bridge.pickup_granted.connect(func(iid: String, item_id: String, cnt: int) -> void:
		events_log.append({"type": "granted", "id": iid, "item": item_id, "count": cnt})
		var slot_name := String(autosave_cfg["slot"])
		if not slot_name.is_empty():
			var sync_err := rt.exploration.sync_active_location()
			var sv := rt.save_repository.save_slot(slot_name, rt.world_state, rt.quest_runner, rt.content_registry)
			autosave_cfg["saved_ok"] = (sync_err == OK and sv.ok)
	)
	bridge.pickup_failed.connect(func(iid: String, item_id: String, err: Error) -> void:
		events_log.append({"type": "failed", "id": iid, "item": item_id, "err": err})
	)
	bridge.quest_event_failed.connect(func(ev: String, err: Error) -> void:
		events_log.append({"type": "quest_fail", "ev": ev, "err": err})
	)
	bridge.message_requested.connect(func(txt: String, kind: StringName) -> void:
		events_log.append({"type": "msg", "text": txt, "kind": kind})
	)

	# --- 验收 A + 纠偏验收 1：未配置 pickup_flag 默认持久化 + 在 pickup_granted 回调中立即自动存档 ---
	assert_error_code(await rt.exploration.enter_map("pack_p:room_a", "default"), OK)
	assert_error_code(bridge.bind_room("pack_p:room_a", rt.exploration.get_active_room()), OK)

	autosave_cfg["slot"] = "auto_normal"
	autosave_cfg["saved_ok"] = false
	var chest_a := _find_interactable_payload(rt.exploration.get_active_room(), "shared_chest")
	assert_true(bridge.handle_interaction("shared_chest", chest_a))
	autosave_cfg["slot"] = ""
	assert_true(bool(autosave_cfg["saved_ok"]), "在 pickup_granted 回调中同步自动存档应成功")
	assert_eq(rt.world_state.get_item_count("pack_p:coin"), 1, "首次开启无 pickup_flag 宝箱应获得 1 枚古币")
	assert_eq(rt.quest_runner.get_stage("pack_p:coin_quest"), "found_a")
	assert_false(bridge.has_pending_pickup_event("pack_p:room_a", "shared_chest"), "正常成功路径不得留待补派记录")

	# 全新 GameRuntime 读取 pickup_granted 回调即时保存的自动存档：核验物品、拾取记录、任务阶段与再次交互一致
	var rt_auto_ok := _boot_runtime_with_pack(
		base_compiled.get_base_definitions_copy(),
		PackedStringArray([zip_path]),
		save_dir,
		[{"name": "sync_key_record", "schema": {}, "handler": sync_handler}]
	)
	assert_error_code(rt_auto_ok.exploration.register_map("base:village", _make_first_party_room_scene()), OK)
	var pr_auto_ok := PackRoomRuntime.new()
	assert_true(bool(pr_auto_ok.setup_from_runtime(rt_auto_ok, manifest)["ok"]))
	assert_true(rt_auto_ok.save_repository.load_slot("auto_normal", rt_auto_ok.world_state, rt_auto_ok.quest_runner, rt_auto_ok.content_registry).ok)
	assert_error_code(await rt_auto_ok.exploration.enter_from_saved_location(rt_auto_ok.world_state.get_location()), OK)
	var br_auto_ok := PlayerContentBridge.new()
	assert_error_code(br_auto_ok.bind_runtime(rt_auto_ok, pr_auto_ok.get_decode_context()), OK)
	assert_error_code(br_auto_ok.bind_room("pack_p:room_a", rt_auto_ok.exploration.get_active_room()), OK)
	var auto_ok_obs := {"granted": 0, "last_kind": &""}
	br_auto_ok.pickup_granted.connect(func(_i: String, _it: String, _c: int) -> void:
		auto_ok_obs["granted"] = int(auto_ok_obs["granted"]) + 1
	)
	br_auto_ok.message_requested.connect(func(_t: String, k: StringName) -> void:
		auto_ok_obs["last_kind"] = k
	)
	assert_eq(rt_auto_ok.world_state.get_item_count("pack_p:coin"), 1, "自动存档读回后古币数量必须为 1")
	assert_eq(rt_auto_ok.quest_runner.get_stage("pack_p:coin_quest"), "found_a", "pickup_granted 中自动存档必须已包含推进后的任务阶段 found_a")
	assert_false(br_auto_ok.has_pending_pickup_event("pack_p:room_a", "shared_chest"), "正常自动存档不得存在错误待补派记录")
	assert_true(br_auto_ok.handle_interaction("shared_chest", _find_interactable_payload(rt_auto_ok.exploration.get_active_room(), "shared_chest")))
	assert_eq(rt_auto_ok.world_state.get_item_count("pack_p:coin"), 1, "自动存档读回后再次交互不得重复发奖")
	assert_eq(rt_auto_ok.quest_runner.get_stage("pack_p:coin_quest"), "found_a", "再次交互不得丢失任务阶段")
	assert_eq(int(auto_ok_obs["granted"]), 0, "已领宝箱再次交互不得重发 pickup_granted")
	assert_eq(auto_ok_obs["last_kind"] as StringName, &"already_taken")
	br_auto_ok.unbind()
	rt_auto_ok.queue_free()

	# 再次交互不重发
	events_log.clear()
	assert_true(bridge.handle_interaction("shared_chest", chest_a))
	assert_eq(rt.world_state.get_item_count("pack_p:coin"), 1)
	assert_eq(events_log.size(), 1)
	assert_eq(events_log[0]["kind"], &"already_taken")

	# 无匹配任务规则的合法事件（ok=true, transitions=[]）绝不误判为执行失败
	events_log.clear()
	var unmatched_payload := _find_interactable_payload(rt.exploration.get_active_room(), "unmatched_chest")
	assert_true(bridge.handle_interaction("unmatched_chest", unmatched_payload))
	assert_eq(rt.world_state.get_item_count("pack_p:coin"), 2)
	assert_false(bridge.has_pending_pickup_event("pack_p:room_a", "unmatched_chest"), "无匹配任务规则不是失败，不得写待补派标记")
	assert_false(_has_log_type(events_log, "quest_fail"))

	# 切到 room_b：同 ID "shared_chest" 必须独立可开
	assert_error_code(await rt.exploration.enter_map("pack_p:room_b", "default"), OK)
	assert_error_code(bridge.bind_room("pack_p:room_b", rt.exploration.get_active_room()), OK)
	var chest_b := _find_interactable_payload(rt.exploration.get_active_room(), "shared_chest")
	assert_true(bridge.handle_interaction("shared_chest", chest_b))
	assert_eq(rt.world_state.get_item_count("pack_p:coin"), 3, "不同房间的同名交互点不得共享拾取状态")

	# 离房返回 room_a 不重奖
	assert_error_code(await rt.exploration.enter_map("pack_p:room_a", "default"), OK)
	assert_error_code(bridge.bind_room("pack_p:room_a", rt.exploration.get_active_room()), OK)
	assert_true(bridge.handle_interaction("shared_chest", _find_interactable_payload(rt.exploration.get_active_room(), "shared_chest")))
	assert_eq(rt.world_state.get_item_count("pack_p:coin"), 3, "离房返回后不得重复发奖")

	# --- 验收 B + 纠偏验收 2：任务执行失败的宝箱在 pickup_granted 中立即自动存档，跨新实例读档并排除故障后成功补派 ---
	var key_payload := _find_interactable_payload(rt.exploration.get_active_room(), "key_chest")
	events_log.clear()
	autosave_cfg["slot"] = "auto_fail"
	autosave_cfg["saved_ok"] = false
	assert_true(bridge.handle_interaction("key_chest", key_payload))
	autosave_cfg["slot"] = ""
	assert_true(bool(autosave_cfg["saved_ok"]), "任务失败拾取时在 pickup_granted 回调中自动存档应成功")
	assert_eq(rt.world_state.get_item_count("pack_p:key"), 1, "首次拾取物品必须原子提交")
	assert_eq(rt.quest_runner.get_stage("pack_p:key_quest"), "searching", "动作故障时任务尚未推进")
	assert_true(bridge.has_pending_pickup_event("pack_p:room_a", "key_chest"), "任务事件失败必须记录轻量待补派状态")
	assert_true(_has_log_type(events_log, "granted"))
	assert_true(_has_log_type(events_log, "quest_fail"))
	assert_eq(events_log[events_log.size() - 1]["kind"], &"error", "任务失败时不得以普通 pickup 成功口径掩盖故障")
	# 验证原首次拾取条件（未持有钥匙）此时已为 false
	assert_false(ConditionEvaluator.evaluate(key_payload["condition"] as Dictionary, rt.world_state, rt.quest_runner.get_stages_snapshot()))

	# 全新 GameRuntime 读取 pickup_granted 中即时保存的 auto_fail 存档 -> 排除故障 -> 再次交互补派成功
	action_state["fail"] = false
	var rt_auto_fail := _boot_runtime_with_pack(
		base_compiled.get_base_definitions_copy(),
		PackedStringArray([zip_path]),
		save_dir,
		[{"name": "sync_key_record", "schema": {}, "handler": sync_handler}]
	)
	assert_error_code(rt_auto_fail.exploration.register_map("base:village", _make_first_party_room_scene()), OK)
	var pr_auto_fail := PackRoomRuntime.new()
	assert_true(bool(pr_auto_fail.setup_from_runtime(rt_auto_fail, manifest)["ok"]))
	assert_true(rt_auto_fail.save_repository.load_slot("auto_fail", rt_auto_fail.world_state, rt_auto_fail.quest_runner, rt_auto_fail.content_registry).ok)
	assert_error_code(await rt_auto_fail.exploration.enter_from_saved_location(rt_auto_fail.world_state.get_location()), OK)
	var br_auto_fail := PlayerContentBridge.new()
	assert_error_code(br_auto_fail.bind_runtime(rt_auto_fail, pr_auto_fail.get_decode_context()), OK)
	assert_error_code(br_auto_fail.bind_room("pack_p:room_a", rt_auto_fail.exploration.get_active_room()), OK)
	var auto_fail_obs := {"granted": 0, "last_kind": &""}
	br_auto_fail.pickup_granted.connect(func(_i: String, _it: String, _c: int) -> void:
		auto_fail_obs["granted"] = int(auto_fail_obs["granted"]) + 1
	)
	br_auto_fail.message_requested.connect(func(_t: String, k: StringName) -> void:
		auto_fail_obs["last_kind"] = k
	)
	assert_eq(rt_auto_fail.world_state.get_item_count("pack_p:key"), 1, "auto_fail 读档后钥匙数量必须为 1")
	assert_eq(rt_auto_fail.quest_runner.get_stage("pack_p:key_quest"), "searching")
	assert_true(br_auto_fail.has_pending_pickup_event("pack_p:room_a", "key_chest"), "pickup_granted 中自动存档必须已包含待补派记录")
	var af_key_payload := _find_interactable_payload(rt_auto_fail.exploration.get_active_room(), "key_chest")
	assert_false(ConditionEvaluator.evaluate(af_key_payload["condition"] as Dictionary, rt_auto_fail.world_state, rt_auto_fail.quest_runner.get_stages_snapshot()))
	assert_true(br_auto_fail.handle_interaction("key_chest", af_key_payload))
	assert_eq(rt_auto_fail.world_state.get_item_count("pack_p:key"), 1, "补派绝不得重复发奖")
	assert_eq(rt_auto_fail.quest_runner.get_stage("pack_p:key_quest"), "has_key", "排除故障后补派必须推进任务")
	assert_false(br_auto_fail.has_pending_pickup_event("pack_p:room_a", "key_chest"), "补派成功后必须清除待补派记录")
	assert_eq(int(auto_fail_obs["granted"]), 0, "补派绝不得重发首次 pickup_granted")
	assert_eq(auto_fail_obs["last_kind"] as StringName, &"quest_redelivered")
	var calls_after_af := int(action_state["ok_calls"])
	assert_true(br_auto_fail.handle_interaction("key_chest", af_key_payload))
	assert_eq(int(action_state["ok_calls"]), calls_after_af, "补派完成后再次交互不得继续重复推进")
	assert_eq(rt_auto_fail.world_state.get_item_count("pack_p:key"), 1)
	br_auto_fail.unbind()
	rt_auto_fail.queue_free()
	action_state["fail"] = true
	action_state["ok_calls"] = 0

	# 故障尚未排除时再次交互：跳过首次条件尝试补派一次，再次失败仍保持钥匙数量为 1 且保留待补派状态
	events_log.clear()
	assert_true(bridge.handle_interaction("key_chest", key_payload))
	assert_eq(rt.world_state.get_item_count("pack_p:key"), 1)
	assert_true(bridge.has_pending_pickup_event("pack_p:room_a", "key_chest"))
	assert_false(_has_log_type(events_log, "granted"))
	assert_true(_has_log_type(events_log, "quest_fail"))

	# 存档 -> 全新 GameRuntime 读档恢复 -> 排除故障 -> 再次交互补派成功且物品保持 1
	assert_error_code(rt.exploration.sync_active_location(), OK)
	assert_true(rt.save_repository.save_slot("slot_ab", rt.world_state, rt.quest_runner, rt.content_registry).ok)
	bridge.unbind()
	rt.queue_free()

	action_state["fail"] = false
	var rt2 := _boot_runtime_with_pack(
		base_compiled.get_base_definitions_copy(),
		PackedStringArray([zip_path]),
		save_dir,
		[{"name": "sync_key_record", "schema": {}, "handler": sync_handler}]
	)
	assert_error_code(rt2.exploration.register_map("base:village", _make_first_party_room_scene()), OK)
	var pr2 := PackRoomRuntime.new()
	assert_true(bool(pr2.setup_from_runtime(rt2, manifest)["ok"]))
	var load_res := rt2.save_repository.load_slot("slot_ab", rt2.world_state, rt2.quest_runner, rt2.content_registry)
	assert_true(load_res.ok)
	assert_error_code(await rt2.exploration.enter_from_saved_location(rt2.world_state.get_location()), OK)
	var bridge2 := PlayerContentBridge.new()
	assert_error_code(bridge2.bind_runtime(rt2, pr2.get_decode_context()), OK)
	assert_error_code(bridge2.bind_room("pack_p:room_a", rt2.exploration.get_active_room()), OK)

	var log2: Array[Dictionary] = []
	bridge2.pickup_granted.connect(func(iid: String, item_id: String, cnt: int) -> void:
		log2.append({"type": "granted", "id": iid, "item": item_id, "count": cnt})
	)
	bridge2.message_requested.connect(func(txt: String, kind: StringName) -> void:
		log2.append({"type": "msg", "text": txt, "kind": kind})
	)
	# 读档后 shared_chest 不得重奖
	assert_true(bridge2.handle_interaction("shared_chest", _find_interactable_payload(rt2.exploration.get_active_room(), "shared_chest")))
	assert_eq(rt2.world_state.get_item_count("pack_p:coin"), 3, "存读档后无 pickup_flag 宝箱不得重奖")

	# 读档后原条件仍不满足，但因存在待补派状态允许仅补派一次任务事件
	assert_true(bridge2.has_pending_pickup_event("pack_p:room_a", "key_chest"))
	log2.clear()
	assert_true(bridge2.handle_interaction("key_chest", _find_interactable_payload(rt2.exploration.get_active_room(), "key_chest")))
	assert_eq(rt2.world_state.get_item_count("pack_p:key"), 1, "补派绝不能重复发放钥匙")
	assert_eq(rt2.quest_runner.get_stage("pack_p:key_quest"), "has_key", "排除故障后补派必须推进任务")
	assert_eq(int(action_state["ok_calls"]), 1)
	assert_false(bridge2.has_pending_pickup_event("pack_p:room_a", "key_chest"), "补派成功后必须清除待补派状态")
	assert_false(_has_log_type(log2, "granted"))
	assert_eq(log2[0]["kind"], &"quest_redelivered")

	# 补派成功后再次交互不再重复派发，恢复普通条件/已取表现
	log2.clear()
	assert_true(bridge2.handle_interaction("key_chest", _find_interactable_payload(rt2.exploration.get_active_room(), "key_chest")))
	assert_eq(int(action_state["ok_calls"]), 1, "补派清除后不得再次重复派发")
	assert_eq(rt2.world_state.get_item_count("pack_p:key"), 1)

	# --- 补充验证：拾取本身失败（背包上限溢出）零副作用不派发；待补派记录写入失败时明确报错 ---
	assert_error_code(rt2.world_state.add_item("pack_p:coin", WorldState.MAX_ITEM_STACK - rt2.world_state.get_item_count("pack_p:coin")), OK)
	var overflow_log: Array[Dictionary] = []
	bridge2.pickup_failed.connect(func(iid: String, _item: String, err: Error) -> void:
		overflow_log.append({"type": "failed", "id": iid, "err": err})
	)
	var overflow_payload := {
		"pickup_item_id": "pack_p:coin",
		"pickup_count": 1,
		"pickup_flag": "pack_p:overflow_flag",
		"quest_event_id": "pack_p:opened_a",
	}
	assert_true(bridge2.handle_interaction("overflow_box", overflow_payload))
	assert_false(bool(rt2.world_state.get_flag("pack_p:overflow_flag", false)), "拾取失败不得写入 pickup_flag")
	assert_eq(overflow_log.size(), 1)
	assert_eq(overflow_log[0]["err"], ERR_PARAMETER_RANGE_ERROR)

	# 填满 WorldState 节点预算使待补派标记写入失败（ERR_OUT_OF_MEMORY）：验证明确报记录失败错误而非静默宣称可恢复
	action_state["fail"] = true
	var fill_idx := 0
	while rt2.world_state.get_total_json_nodes() < WorldState.MAX_TOTAL_JSON_NODES - 2:
		var ferr := rt2.world_state.set_flag("pack_p:pad_%d" % fill_idx, 1)
		if ferr != OK:
			break
		fill_idx += 1
	# 预留恰好 2 个节点给拾取提交（1 个新 flag + 1 个新 item，待补派写入将超限返回 ERR_OUT_OF_MEMORY）
	var mark_fail_msgs: Array[Dictionary] = []
	bridge2.message_requested.connect(func(txt: String, kind: StringName) -> void:
		mark_fail_msgs.append({"text": txt, "kind": kind})
	)
	assert_true(bridge2.handle_interaction("tight_chest", {
		"pickup_item_id": "pack_p:tight_item",
		"pickup_count": 1,
		"pickup_flag": "pack_p:tight_flag",
		"quest_event_id": "pack_p:got_tight",
	}))
	assert_eq(rt2.world_state.get_item_count("pack_p:tight_item"), 1)
	assert_false(bridge2.has_pending_pickup_event("pack_p:room_a", "tight_chest"), "写入待补派失败时不应假称已记录")
	assert_true(mark_fail_msgs.size() >= 1 and String(mark_fail_msgs[mark_fail_msgs.size() - 1]["text"]).contains("记录待补派状态失败"))

	bridge2.unbind()
	rt2.queue_free()


func test_acceptance_c_d_e_zones_same_encounter_diff_clear_flags_failures_and_disabled() -> void:
	var work_dir := _make_temp_dir("b2b1_cde")
	var base_compiled := _make_base_bundle().compile(null, false)
	assert_true(base_compiled.ok)

	# 构建含 4 个遭遇区的玩家房间：
	# - WestZone / EastZone：引用完全相同的 pack_z:slime，但 clear_flag 分别为 west_cleared / east_cleared，WestZone 覆写 duel 模式
	# - GatedOnceZone：ONCE_PER_INSTANCE + condition(pack_z:armed) + clear_flag(gated_cleared)
	# - DisabledZone：创作者禁用 enabled=false + condition(pack_z:armed)
	var room_scene := _make_four_zones_room()
	var proj := PackProjectResource.new()
	proj.pack_id = "pack_z"
	proj.kind = "datapack"
	proj.version = "1.0.0"
	var bundle := ContentBundleResource.new()
	bundle.encounters.append(_make_simple_encounter("pack_z:slime", "", "", "", 15, 9))
	# 监听标准战斗事件的任务（区分 victory / spared / resolved）
	var q_bat := QuestResource.new()
	q_bat.id = "pack_z:hunt"
	q_bat.initial_stage = "idle"
	q_bat.stages = PackedStringArray(["idle", "won", "spared_done"])
	var r_win := QuestRuleResource.new()
	r_win.rule_id = "on_win"
	r_win.from_stage = "idle"
	r_win.event_id = "encounter_victory:pack_z:slime"
	r_win.to_stage = "won"
	var r_spare := QuestRuleResource.new()
	r_spare.rule_id = "on_spare"
	r_spare.from_stage = "won"
	r_spare.event_id = "encounter_spared:pack_z:slime"
	r_spare.to_stage = "spared_done"
	q_bat.rules.append(r_win)
	q_bat.rules.append(r_spare)
	bundle.quests.append(q_bat)

	var q_res := QuestResource.new()
	q_res.id = "pack_z:resolved_counter"
	q_res.initial_stage = "zero"
	q_res.stages = PackedStringArray(["zero", "once", "twice"])
	var r_r1 := QuestRuleResource.new()
	r_r1.rule_id = "res1"
	r_r1.from_stage = "zero"
	r_r1.event_id = "encounter_resolved:pack_z:slime"
	r_r1.to_stage = "once"
	var r_r2 := QuestRuleResource.new()
	r_r2.rule_id = "res2"
	r_r2.from_stage = "once"
	r_r2.event_id = "encounter_resolved:pack_z:slime"
	r_r2.condition = _make_cond_flag("pack_z:east_cleared")
	r_r2.to_stage = "twice"
	q_res.rules.append(r_r1)
	q_res.rules.append(r_r2)
	bundle.quests.append(q_res)

	proj.content_bundle = bundle
	proj.room_entries.append({"id": "pack_z:field", "scene": room_scene, "display_name": "双区试炼场"})
	var zip_path := work_dir.path_join("pack_z.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(proj, zip_path)["ok"]))

	# 验证保留键 __pack_runtime_clear_flag 禁止由玩家 JSON 伪造
	var spoof_root := RoomSettings.new()
	var sp_ent := Node2D.new()
	sp_ent.name = "Entries"
	var sp_m := Marker2D.new()
	sp_m.name = "default"
	sp_ent.add_child(sp_m)
	spoof_root.add_child(sp_ent)
	var spoof_z := EncounterZone2D.new()
	spoof_z.name = "Spoof"
	spoof_z.encounter_id = "pack_z:slime"
	spoof_z.metadata = {"__pack_runtime_clear_flag": "base:boss_cleared"}
	var spoof_col := CollisionShape2D.new()
	var spoof_rect := RectangleShape2D.new()
	spoof_rect.size = Vector2(20, 20)
	spoof_col.shape = spoof_rect
	spoof_z.add_child(spoof_col)
	spoof_root.add_child(spoof_z)
	_set_owner_recursive(spoof_root, spoof_root)
	var spoof_ps := PackedScene.new()
	spoof_ps.pack(spoof_root)
	spoof_root.free()
	var spoof_ext := PackExporter.extract_room_from_scene(spoof_ps, {"id": "pack_z:spoof", "owner_pack_id": "pack_z"})
	assert_false(bool(spoof_ext["ok"]), "玩家 JSON 伪造 __pack_runtime_clear_flag 必须被导出器拦截")

	var toggle_policy := ToggleableFailPolicy.new("currency:gold")
	var bat_set := ImplementationSet.new(BulletTurnBattleSession.new())
	assert_error_code(bat_set.add(&"duel", MinimalDuelBattleSession.new()), OK)
	var pol_set := ImplementationSet.new(toggle_policy)

	var rt := GameRuntime.new()
	_stage.add_child(rt)
	var cfg := RuntimeBootConfig.new()
	cfg.base_definitions = base_compiled.get_base_definitions_copy()
	cfg.pack_paths = PackedStringArray([zip_path])
	cfg.save_dir = work_dir.path_join("saves")
	cfg.battle_mode_set = bat_set
	cfg.settlement_policy_set = pol_set
	assert_error_code(rt.boot(cfg), OK)
	assert_error_code(rt.exploration.register_map("base:village", _make_first_party_room_scene()), OK)

	var manifest := PackCapabilityManifest.new()
	manifest.allowed_battle_modes = PackedStringArray(["", "duel"])
	var pr := PackRoomRuntime.new()
	assert_true(bool(pr.setup_from_runtime(rt, manifest, cfg)["ok"]))

	# 添加队伍主角与 2 份药草（验证战斗物品消耗 + 胜利奖励一致性）
	var hero := CharacterRecord.new()
	hero.id = "base:hero"
	hero.display_name = "旅人"
	hero.max_hp = 20
	hero.hp = 14
	hero.stats["atk"] = 10
	assert_error_code(rt.world_state.upsert_character(hero), OK)
	assert_error_code(rt.world_state.set_party_order(PackedStringArray(["base:hero"])), OK)
	assert_error_code(rt.world_state.add_item("base:herb", 2), OK)

	var bridge := PlayerContentBridge.new()
	assert_error_code(bridge.bind_runtime(rt, pr.get_decode_context()), OK)
	var bat_obs := {"start_count": 0, "last_mode": &"", "settlement_failed_hits": 0}
	rt.battle.battle_started.connect(func(_eid: String, mid: StringName) -> void:
		bat_obs["start_count"] = int(bat_obs["start_count"]) + 1
		bat_obs["last_mode"] = mid
	)
	rt.exploration.encounter_requested.connect(func(trig: EncounterTrigger) -> void:
		bridge.start_encounter_from_trigger(trig)
	)

	assert_error_code(await rt.exploration.enter_map("pack_z:field", "default"), OK)
	var room := rt.exploration.get_active_room()
	# 同时调用 AuthoringRuntimeHelper.bind_room_triggers 与 bridge.bind_room 验证绝不重复触发
	assert_error_code(bridge.bind_room("pack_z:field", room), OK)
	assert_error_code(AuthoringRuntimeHelper.bind_room_triggers(room, rt.exploration), OK)
	await _wait_physics_frames(2)

	var west_z := room.get_node("EncounterZones/WestZone") as EncounterZone2D
	var east_z := room.get_node("EncounterZones/EastZone") as EncounterZone2D
	var gated_z := room.get_node("EncounterZones/GatedOnceZone") as EncounterZone2D
	var dis_z := room.get_node("EncounterZones/DisabledZone") as EncounterZone2D
	var player := room.get_node("Player") as CharacterBody2D

	# --- 验收 E：原始禁用区域永不误启用；条件未满足不提前消耗 ONCE_PER_INSTANCE ---
	assert_false(dis_z.enabled, "创作者禁用区域必须保持禁用")
	assert_false(gated_z.enabled, "前置条件未满足时区域必须处于禁用门控态")
	player.position = gated_z.position
	await _wait_physics_frames(3)
	assert_eq(int(bat_obs["start_count"]), 0, "条件未满足时不得开战")
	assert_false(gated_z.is_disarmed(), "条件未满足时绝不得提前消耗 ONCE_PER_INSTANCE 触发机会")

	# 分别改变旗标、背包和任务阶段，验证 DisabledZone 始终保持禁用
	assert_error_code(rt.world_state.set_flag("pack_z:armed", true), OK)
	assert_error_code(rt.world_state.add_item("base:herb", 1), OK)
	assert_false(dis_z.enabled, "动态条件刷新绝不得意外启用创作者原本禁用的遭遇区域")
	assert_true(gated_z.enabled, "条件满足后受控区域应自动启用")

	# 走出再走入 GatedOnceZone -> 正常触发一次（验证之前未消耗）
	player.position = Vector2(20.0, 20.0)
	await _wait_physics_frames(2)
	player.position = gated_z.position
	await _wait_physics_frames(3)
	assert_eq(int(bat_obs["start_count"]), 1, "条件满足后 ONCE_PER_INSTANCE 区域应准确触发一次")
	assert_true(rt.battle.is_battle_active())
	# 取消本场战斗（验收 D：cancel 不清除旗标、不发任务事件）
	assert_error_code(rt.gameplay_flow.cancel_encounter(), OK)
	assert_false(bool(rt.world_state.get_flag("pack_z:gated_cleared", false)), "取消战斗不得写入 clear_flag")
	assert_eq(rt.quest_runner.get_stage("pack_z:hunt"), "idle")
	assert_eq(rt.quest_runner.get_stage("pack_z:resolved_counter"), "zero")

	# --- 验收 C：WestZone 触发 duel 战斗（唯一启动 1 次）、战中喝药消耗 + 胜利只清西区不清东区 ---
	player.position = Vector2(20.0, 20.0)
	await _wait_physics_frames(2)
	bat_obs["start_count"] = 0
	bat_obs["last_mode"] = &""
	player.position = west_z.position
	await _wait_physics_frames(3)
	assert_eq(int(bat_obs["start_count"]), 1, "WestZone 触发不得重复启动两场战斗")
	assert_eq(bat_obs["last_mode"] as StringName, &"duel", "WestZone 触发器 duel 覆盖必须保留")
	assert_true(rt.battle.get_active_session() is MinimalDuelBattleSession)
	var duel_sess := rt.battle.get_active_session() as MinimalDuelBattleSession
	# 在战斗中消耗 1 份药草（验证补充验收 5：战斗消耗 + 战利品统一结算），随后 1 击制胜（10 ATK 击杀 10 HP 史莱姆）
	var herbs_before := rt.world_state.get_item_count("base:herb")
	assert_error_code(duel_sess.submit_duel_action(&"item", 0, "base:herb"), OK)
	assert_error_code(duel_sess.submit_duel_action(&"strike"), OK)
	rt.battle.poll_completion()
	assert_false(rt.battle.is_battle_active())

	assert_true(bool(rt.world_state.get_flag("pack_z:west_cleared", false)), "战胜西区后西区 clear_flag 必须原子置位")
	assert_false(bool(rt.world_state.get_flag("pack_z:east_cleared", false)), "清除西区绝不能误清同 encounter_id 的东区")
	assert_false(west_z.enabled, "西区清除后应立即禁用")
	assert_true(east_z.enabled, "东区未清除应继续可用")
	assert_eq(rt.world_state.get_item_count("base:herb"), herbs_before - 1, "战中消耗物品应正确扣除")
	assert_eq(rt.world_state.get_item_count("currency:gold"), 9, "战利品金币应由统一结算发放一次")
	assert_eq(rt.quest_runner.get_stage("pack_z:hunt"), "won", "胜利应派发 encounter_victory")
	assert_eq(rt.quest_runner.get_stage("pack_z:resolved_counter"), "once", "胜利应派发一次 encounter_resolved")

	# 切房再返 + 存读档后西区保持清除、东区保持可用
	assert_error_code(await rt.exploration.enter_map("base:village", "default"), OK)
	assert_error_code(await rt.exploration.enter_map("pack_z:field", "default"), OK)
	room = rt.exploration.get_active_room()
	assert_error_code(bridge.bind_room("pack_z:field", room), OK)
	west_z = room.get_node("EncounterZones/WestZone") as EncounterZone2D
	east_z = room.get_node("EncounterZones/EastZone") as EncounterZone2D
	player = room.get_node("Player") as CharacterBody2D
	assert_false(west_z.enabled)
	assert_true(east_z.enabled)
	assert_error_code(rt.exploration.sync_active_location(), OK)
	assert_true(rt.save_repository.save_slot("slot_cde", rt.world_state, rt.quest_runner, rt.content_registry).ok)
	assert_true(rt.save_repository.load_slot("slot_cde", rt.world_state, rt.quest_runner, rt.content_registry).ok)
	assert_true(bool(rt.world_state.get_flag("pack_z:west_cleared", false)))
	assert_false(bool(rt.world_state.get_flag("pack_z:east_cleared", false)))

	# --- 验收 D：逃跑、战败、启动失败、统一结算失败均不清除东区、不派事件且不污染后续遭遇 ---
	# D1. 逃跑（FLED）
	bat_obs["start_count"] = 0
	bat_obs["last_mode"] = &"unset"
	player.position = east_z.position
	await _wait_physics_frames(3)
	assert_eq(int(bat_obs["start_count"]), 1)
	assert_eq(bat_obs["last_mode"] as StringName, &"", "东区未覆盖模式应走默认弹幕战")
	assert_true(rt.battle.get_active_session() is BulletTurnBattleSession)
	var bt_sess := rt.battle.get_active_session() as BulletTurnBattleSession
	assert_error_code(bt_sess.submit_player_action(BulletTurnBattleSession.Command.MERCY, 0, "flee"), OK)
	rt.battle.poll_completion()
	assert_false(rt.battle.is_battle_active())
	assert_false(bool(rt.world_state.get_flag("pack_z:east_cleared", false)), "逃跑不得写入 clear_flag")
	assert_eq(rt.quest_runner.get_stage("pack_z:hunt"), "won")
	assert_eq(rt.quest_runner.get_stage("pack_z:resolved_counter"), "once")

	# D2. 结算失败（battle_settlement_failed）
	player.position = Vector2(20.0, 20.0)
	await _wait_physics_frames(2)
	toggle_policy.fail_settlement = true
	var gold_before_fail := rt.world_state.get_item_count("currency:gold")
	rt.battle.battle_settlement_failed.connect(func(_r: BattleResult, _e: Error) -> void:
		bat_obs["settlement_failed_hits"] = int(bat_obs["settlement_failed_hits"]) + 1
	)
	player.position = east_z.position
	await _wait_physics_frames(3)
	var bt_fail := rt.battle.get_active_session() as BulletTurnBattleSession
	# 使用 FIGHT 制胜并触发统一结算失败
	assert_error_code(bt_fail.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK)
	rt.battle.poll_completion()
	toggle_policy.fail_settlement = false
	assert_false(rt.battle.is_battle_active())
	assert_eq(int(bat_obs["settlement_failed_hits"]), 1)
	assert_false(bool(rt.world_state.get_flag("pack_z:east_cleared", false)), "统一结算失败绝不得写入 clear_flag")
	assert_eq(rt.world_state.get_item_count("currency:gold"), gold_before_fail, "结算失败不得发放金币")
	assert_eq(rt.quest_runner.get_stage("pack_z:hunt"), "won", "结算失败不得派发 encounter_spared")
	assert_eq(rt.quest_runner.get_stage("pack_z:resolved_counter"), "once", "结算失败不得派发 encounter_resolved")

	# D3. 遭遇启动失败（尝试启动不存在的 mode 或在无效触发器上启动）且不将前序清除旗标泄漏至普通无 clear_flag 遭遇
	var bad_trig := EncounterTrigger.create("pack_z:slime", &"nonexistent_mode", {
		PlayerContentBridge.RUNTIME_CLEAR_FLAG_KEY: "pack_z:east_cleared"
	})
	assert_ne(bridge.start_encounter_from_trigger(bad_trig), OK, "不存在战斗模式启动必须失败")
	assert_false(bool(rt.world_state.get_flag("pack_z:east_cleared", false)))

	# 随后发起一场不带 clear_flag 的普通遭遇并胜利 -> 绝不继承上次失败的 pack_z:east_cleared
	var plain_trig := EncounterTrigger.create("pack_z:slime", &"duel", {})
	assert_error_code(bridge.start_encounter_from_trigger(plain_trig), OK)
	var plain_duel := rt.battle.get_active_session() as MinimalDuelBattleSession
	assert_error_code(plain_duel.submit_duel_action(&"strike"), OK)
	rt.battle.poll_completion()
	assert_false(rt.battle.is_battle_active())
	assert_false(bool(rt.world_state.get_flag("pack_z:east_cleared", false)), "普通遭遇绝不得继承先前失败遭遇的 clear_flag")

	# D4. 战败（DEFEATED）：让东区触发后用真实致命弹幕命中导致战败 -> 不清旗标、不派事件
	var weak_hero := rt.world_state.get_character("base:hero")
	weak_hero.hp = 1
	assert_error_code(rt.world_state.upsert_character(weak_hero), OK)
	player.position = Vector2(20.0, 20.0)
	await _wait_physics_frames(2)
	player.position = east_z.position
	await _wait_physics_frames(3)
	var bt_def := rt.battle.get_active_session() as BulletTurnBattleSession
	assert_error_code(bt_def.submit_player_action(BulletTurnBattleSession.Command.ACT, 0), OK)
	if bt_def.get_phase() == BulletTurnBattleSession.Phase.ENEMY_DIALOGUE:
		assert_error_code(bt_def.advance_dialogue(), OK)
	assert_eq(bt_def.get_phase(), BulletTurnBattleSession.Phase.BULLET_PHASE)
	assert_error_code(bt_def.spawn_custom_bullet(bt_def.get_soul_position(), Vector2.ZERO, 99), OK)
	rt.battle.step_physics(0.016)
	assert_false(rt.battle.is_battle_active())
	assert_false(bool(rt.world_state.get_flag("pack_z:east_cleared", false)), "战败不得写入 clear_flag")
	assert_eq(rt.quest_runner.get_stage("pack_z:hunt"), "won")
	# 战败后房间保持挂起，手动恢复房间与生命以继续测试饶恕
	assert_error_code(rt.exploration.resume_suspended_map(), OK)
	weak_hero.hp = 20
	assert_error_code(rt.world_state.upsert_character(weak_hero), OK)

	# D5. 饶恕（SPARED）东区：先 ACT 令史莱姆可饶恕，再通过对话/弹幕回合回到菜单后执行 MERCY 饶恕 -> 正常清除东区并派发 encounter_spared + encounter_resolved
	player.position = Vector2(20.0, 20.0)
	await _wait_physics_frames(2)
	player.position = east_z.position
	await _wait_physics_frames(3)
	var bt_spare := rt.battle.get_active_session() as BulletTurnBattleSession
	assert_error_code(bt_spare.submit_player_action(BulletTurnBattleSession.Command.ACT, 0), OK)
	bt_spare.advance_dialogue()
	for _step in range(80):
		if bt_spare.get_phase() == BulletTurnBattleSession.Phase.PLAYER_MENU:
			break
		rt.battle.step_physics(0.1)
	assert_eq(bt_spare.get_phase(), BulletTurnBattleSession.Phase.PLAYER_MENU)
	assert_error_code(bt_spare.submit_player_action(BulletTurnBattleSession.Command.MERCY, 0), OK)
	rt.battle.poll_completion()
	assert_true(bool(rt.world_state.get_flag("pack_z:east_cleared", false)), "饶恕结算成功后东区应永久清除")
	assert_false(east_z.enabled)
	assert_eq(rt.quest_runner.get_stage("pack_z:hunt"), "spared_done")
	assert_eq(rt.quest_runner.get_stage("pack_z:resolved_counter"), "twice")

	bridge.unbind()
	rt.queue_free()

	# --- 纠偏验收 6：具名默认战斗实现（duel 设为默认）+ 玩家遭遇与区域均留空玩法 ID + 真实战斗结算 ---
	var named_bat_set := ImplementationSet.new(BulletTurnBattleSession.new())
	assert_error_code(named_bat_set.add(&"duel", MinimalDuelBattleSession.new()), OK)
	var rt_named := GameRuntime.new()
	_stage.add_child(rt_named)
	var cfg_named := RuntimeBootConfig.new()
	cfg_named.base_definitions = base_compiled.get_base_definitions_copy()
	cfg_named.pack_paths = PackedStringArray([zip_path])
	cfg_named.save_dir = work_dir.path_join("saves_named_default")
	cfg_named.battle_mode_set = named_bat_set
	cfg_named.default_battle_mode_id = &"duel"
	assert_error_code(rt_named.boot(cfg_named), OK)
	assert_error_code(rt_named.exploration.register_map("base:village", _make_first_party_room_scene()), OK)

	# 6a. 未经授权的具名默认实现仍按既有 2A 规则拒绝装配（CONFLICTING_DEFAULT_CAPABILITY）
	var unauth_manifest := PackCapabilityManifest.new()
	var unauth_pr := PackRoomRuntime.new()
	var unauth_setup := unauth_pr.setup_from_runtime(rt_named, unauth_manifest, cfg_named)
	assert_false(bool(unauth_setup["ok"]), "具名默认战斗实现 duel 未获开放授权时必须拒绝装配")
	var saw_conflict_diag := false
	for d in (unauth_setup["diagnostics"] as Array):
		if String((d as Dictionary).get("code", "")) == "CONFLICTING_DEFAULT_CAPABILITY":
			saw_conflict_diag = true
			break
	assert_true(saw_conflict_diag, "未授权具名默认战斗实现应报 CONFLICTING_DEFAULT_CAPABILITY")

	# 6b. 明确授权具名默认 duel 后，玩家留空玩法 ID 实际以 duel 开战并完成真实消耗与结算
	var auth_manifest := PackCapabilityManifest.new()
	auth_manifest.allowed_battle_modes = PackedStringArray(["", "duel"])
	var auth_pr := PackRoomRuntime.new()
	assert_true(bool(auth_pr.setup_from_runtime(rt_named, auth_manifest, cfg_named)["ok"]))

	var named_hero := CharacterRecord.new()
	named_hero.id = "base:hero"
	named_hero.display_name = "旅人"
	named_hero.max_hp = 20
	named_hero.hp = 14
	named_hero.stats["atk"] = 10
	assert_error_code(rt_named.world_state.upsert_character(named_hero), OK)
	assert_error_code(rt_named.world_state.set_party_order(PackedStringArray(["base:hero"])), OK)
	assert_error_code(rt_named.world_state.add_item("base:herb", 2), OK)

	var named_bridge := PlayerContentBridge.new()
	assert_error_code(named_bridge.bind_runtime(rt_named, auth_pr.get_decode_context()), OK)
	var named_obs := {"start_count": 0, "last_mode": &""}
	rt_named.battle.battle_started.connect(func(_eid: String, mid: StringName) -> void:
		named_obs["start_count"] = int(named_obs["start_count"]) + 1
		named_obs["last_mode"] = mid
	)
	rt_named.exploration.encounter_requested.connect(func(trig: EncounterTrigger) -> void:
		named_bridge.start_encounter_from_trigger(trig)
	)

	assert_error_code(await rt_named.exploration.enter_map("pack_z:field", "default"), OK)
	var named_room := rt_named.exploration.get_active_room()
	assert_error_code(named_bridge.bind_room("pack_z:field", named_room), OK)
	await _wait_physics_frames(2)

	# EastZone 的区域 battle_mode_id 与 pack_z:slime 的遭遇 battle_mode_id 均为空 ""
	var named_east := named_room.get_node("EncounterZones/EastZone") as EncounterZone2D
	var named_player := named_room.get_node("Player") as CharacterBody2D
	assert_eq(named_east.battle_mode_id, &"")
	named_player.position = named_east.position
	await _wait_physics_frames(3)
	assert_eq(int(named_obs["start_count"]), 1, "具名默认战斗实现下同一次区域触发仅允许启动 1 场战斗")
	assert_eq(named_obs["last_mode"] as StringName, &"duel", "玩家留空玩法 ID 时实际使用的应是已授权的具名默认 duel 实现")
	assert_true(rt_named.battle.get_active_session() is MinimalDuelBattleSession)

	var named_duel := rt_named.battle.get_active_session() as MinimalDuelBattleSession
	assert_error_code(named_duel.submit_duel_action(&"item", 0, "base:herb"), OK)
	assert_error_code(named_duel.submit_duel_action(&"strike"), OK)
	rt_named.battle.poll_completion()
	assert_false(rt_named.battle.is_battle_active())
	assert_eq(int(named_obs["start_count"]), 1)
	assert_eq(rt_named.world_state.get_character("base:hero").hp, 16, "喝药回满 20 后承伤 4，结算后角色 HP 应为 16")
	assert_eq(rt_named.world_state.get_character("base:hero").xp, 15, "胜利应发放 15 经验且不重复")
	assert_eq(rt_named.world_state.get_item_count("currency:gold"), 9, "胜利应发放 9 金币且不重复")
	assert_eq(rt_named.world_state.get_item_count("base:herb"), 1, "战中消耗 1 份药草后应余 1 份")
	assert_true(bool(rt_named.world_state.get_flag("pack_z:east_cleared", false)), "胜利后对应东区 clear_flag 应置为 true")
	assert_false(bool(rt_named.world_state.get_flag("pack_z:west_cleared", false)), "西区 clear_flag 不得被误置")
	assert_false(named_east.enabled)

	named_bridge.unbind()
	rt_named.queue_free()


func test_acceptance_6_independent_conditional_portals_real_physics_and_save_load() -> void:
	var work_dir := _make_temp_dir("b2b1_doors")
	var base_compiled := _make_base_bundle().compile(null, false)
	assert_true(base_compiled.ok)

	# 复用同目标双条件门（WestGate 需物品、EastGate 需任务阶段）+ 普通门 NormalExit
	var room_scene := _make_dual_conditional_portal_room()
	var proj := PackProjectResource.new()
	proj.pack_id = "pack_d"
	proj.kind = "datapack"
	proj.version = "1.0.0"
	var bundle := ContentBundleResource.new()
	bundle.items.append(_make_item("pack_d:silver_key", "银钥匙", false, 0))
	var gq := QuestResource.new()
	gq.id = "pack_d:gate_q"
	gq.initial_stage = "closed"
	gq.stages = PackedStringArray(["closed", "opened"])
	var gr := QuestRuleResource.new()
	gr.rule_id = "open_east"
	gr.from_stage = "closed"
	gr.event_id = "pack_d:guard_ok"
	gr.to_stage = "opened"
	gq.rules.append(gr)
	bundle.quests.append(gq)
	proj.content_bundle = bundle
	proj.room_entries.append({"id": "pack_d:hall", "scene": room_scene, "display_name": "双门厅"})
	var zip_path := work_dir.path_join("pack_d.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(proj, zip_path)["ok"]))

	var rt := _boot_runtime_with_pack(base_compiled.get_base_definitions_copy(), PackedStringArray([zip_path]), work_dir.path_join("saves"))
	assert_error_code(rt.exploration.register_map("base:village", _make_first_party_room_scene()), OK)
	var manifest := PackCapabilityManifest.new()
	var pr := PackRoomRuntime.new()
	assert_true(bool(pr.setup_from_runtime(rt, manifest)["ok"]))

	var bridge := PlayerContentBridge.new()
	assert_error_code(bridge.bind_runtime(rt, pr.get_decode_context()), OK)
	var locked_events: Array[Dictionary] = []
	var exit_requests: Array[MapExitRequest] = []
	bridge.portal_locked.connect(func(pname: String, ltxt: String) -> void:
		locked_events.append({"name": pname, "text": ltxt})
	)
	rt.exploration.map_exit_requested.connect(func(req: MapExitRequest) -> void:
		exit_requests.append(req.clone())
	)

	assert_error_code(await rt.exploration.enter_map("pack_d:hall", "default"), OK)
	var room := rt.exploration.get_active_room()
	assert_error_code(bridge.bind_room("pack_d:hall", room), OK)
	await _wait_physics_frames(2)

	var player := room.get_node("Player") as CharacterBody2D
	var west := room.get_node("Portals/WestGate") as Area2D
	var east := room.get_node("Portals/EastGate") as Area2D
	var normal := room.get_node("Portals/NormalExit") as MapPortal2D

	# 1. 无钥匙踏入 WestGate -> 发一次 portal_locked，绝不发 MapExitRequest
	player.position = west.position
	await _wait_physics_frames(4)
	assert_eq(locked_events.size(), 1, "一次触碰仅应提示一次门锁")
	assert_eq(locked_events[0]["name"], "WestGate")
	assert_eq(locked_events[0]["text"], "西门紧锁，需要银钥匙。")
	assert_eq(exit_requests.size(), 0)

	# 挂起再恢复房间期间不得误解锁门防重锁
	assert_true(bool(rt.exploration.suspend_active_map()["ok"]))
	await _wait_physics_frames(2)
	assert_error_code(rt.exploration.resume_suspended_map(), OK)
	await _wait_physics_frames(2)
	assert_eq(locked_events.size(), 1, "挂起恢复期间不得重复触发 portal_locked")

	# 2. 走出 WestGate、获得银钥匙、再次踏入 -> 发出标准 MapExitRequest；此时 EastGate 仍独立锁定
	player.position = Vector2(100.0, 64.0)
	await _wait_physics_frames(3)
	assert_error_code(rt.world_state.add_item("pack_d:silver_key", 1), OK)
	player.position = west.position
	await _wait_physics_frames(3)
	assert_eq(exit_requests.size(), 1, "持有银钥匙后 WestGate 应提交一次标准切场请求")
	assert_eq(exit_requests[0].target_map_id, "base:village")
	assert_eq(exit_requests[0].entry_id, "default")

	# EastGate 仍锁定
	player.position = east.position
	await _wait_physics_frames(3)
	assert_eq(locked_events.size(), 2)
	assert_eq(locked_events[1]["name"], "EastGate")
	assert_eq(exit_requests.size(), 1)

	# 3. 推进任务至 opened -> 存读档恢复 -> 重进房间验证 EastGate 独立解锁，普通门仍正常工作
	assert_true(bool(rt.quest_runner.dispatch_event("pack_d:guard_ok")["ok"]))
	assert_error_code(rt.exploration.sync_active_location(), OK)
	assert_true(rt.save_repository.save_slot("slot_doors", rt.world_state, rt.quest_runner, rt.content_registry).ok)
	assert_true(rt.save_repository.load_slot("slot_doors", rt.world_state, rt.quest_runner, rt.content_registry).ok)
	assert_error_code(rt.exploration.clear_active_map(), OK)
	assert_error_code(await rt.exploration.enter_map("pack_d:hall", "default"), OK)
	room = rt.exploration.get_active_room()
	assert_error_code(bridge.bind_room("pack_d:hall", room), OK)
	await _wait_physics_frames(2)
	player = room.get_node("Player") as CharacterBody2D
	east = room.get_node("Portals/EastGate") as Area2D
	normal = room.get_node("Portals/NormalExit") as MapPortal2D

	exit_requests.clear()
	player.position = east.position
	await _wait_physics_frames(3)
	assert_eq(exit_requests.size(), 1, "任务满足并存读档后 EastGate 应独立解锁并发出标准切场请求")

	# 验证真实切换至 base:village
	assert_error_code(await rt.exploration.enter_map(exit_requests[0].target_map_id, exit_requests[0].entry_id), OK)
	assert_eq(rt.exploration.get_active_map_id(), "base:village")

	# 重返测试普通无条件门仍正常
	assert_error_code(await rt.exploration.enter_map("pack_d:hall", "default"), OK)
	room = rt.exploration.get_active_room()
	assert_error_code(bridge.bind_room("pack_d:hall", room), OK)
	await _wait_physics_frames(2)
	player = room.get_node("Player") as CharacterBody2D
	normal = room.get_node("Portals/NormalExit") as MapPortal2D
	exit_requests.clear()
	player.position = normal.position
	await _wait_physics_frames(3)
	assert_eq(exit_requests.size(), 1, "普通无条件 MapPortal2D 必须保持正常工作")

	bridge.unbind()
	rt.queue_free()


func test_acceptance_f_presentation_ogg_wav_mp3_room_bgm_encounter_bgm_textures_and_fallback() -> void:
	var work_dir := _make_temp_dir("b2b1_pres")
	var base_compiled := _make_base_bundle().compile(null, false)
	assert_true(base_compiled.ok)

	# 准备真实音频文件：OGG（来自沙盒 CC0 资产）、合成 PCM WAV、合成 MPEG1 Layer III MP3、以及不同尺寸 PNG 与损坏文件
	var ogg_src := work_dir.path_join("src_room.ogg")
	var wav_src := work_dir.path_join("src_village.wav")
	var mp3_src := work_dir.path_join("src_boss.mp3")
	var png_ok_src := work_dir.path_join("src_atlas_64.png")
	var png_small_src := work_dir.path_join("src_small_8.png")
	var png_anim_ok_src := work_dir.path_join("src_anim_96x64.png")
	var bad_ogg_src := work_dir.path_join("bad.ogg")
	_write_bytes(ogg_src, FileAccess.get_file_as_bytes("res://samples/sandbox/assets/audio/bgm_village.ogg"))
	_write_bytes(wav_src, _make_minimal_wav())
	_write_bytes(mp3_src, _make_minimal_mp3())
	_write_bytes(png_ok_src, _make_solid_png(64, 64, Color(0.95, 0.25, 0.35, 1.0)))
	_write_bytes(png_small_src, _make_solid_png(8, 8, Color(0.2, 0.9, 0.3, 1.0)))
	_write_bytes(png_anim_ok_src, _make_solid_png(96, 64, Color(0.15, 0.75, 0.95, 1.0)))
	_write_bytes(bad_ogg_src, "NOT_AN_OGG_FILE_CORRUPTED".to_utf8_buffer())

	# 1. 导出玩家 datapack：含带 bgm_resource_id 的房间、无 bgm 房间、以及带 metadata.bgm_resource_id 的玩家遭遇
	var dp_proj := PackProjectResource.new()
	dp_proj.pack_id = "pack_m"
	dp_proj.kind = "datapack"
	dp_proj.version = "1.0.0"
	var dp_bundle := ContentBundleResource.new()
	var mp3_enc := _make_simple_encounter("pack_m:boss", "", "", "", 10, 5)
	mp3_enc.metadata = {"bgm_resource_id": "skin_m:boss_mp3"}
	dp_bundle.encounters.append(mp3_enc)
	var bad_bgm_enc := _make_simple_encounter("pack_m:bad_bgm_foe", "", "", "", 10, 5)
	bad_bgm_enc.metadata = {"bgm_resource_id": "skin_m:corrupt_ogg"}
	dp_bundle.encounters.append(bad_bgm_enc)
	dp_proj.content_bundle = dp_bundle
	dp_proj.room_entries.append({
		"id": "pack_m:music_hall",
		"scene": _make_simple_room_scene("base:village", "default"),
		"bgm_resource_id": "skin_m:hall_ogg",
	})
	dp_proj.room_entries.append({
		"id": "pack_m:quiet_room",
		"scene": _make_simple_room_scene("base:village", "default"),
		"bgm_resource_id": "skin_m:corrupt_ogg",
	})
	var dp_zip := work_dir.path_join("pack_m.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(dp_proj, dp_zip)["ok"]))

	# 2. 导出玩家 resourcepack：覆写第一方开放槽位（base:bgm/village, base:textures/fp_sheet）+ 提供玩家自有资源（OGG/MP3/损坏文件）
	var rp_proj := PackProjectResource.new()
	rp_proj.pack_id = "skin_m"
	rp_proj.kind = "resourcepack"
	rp_proj.version = "1.0.0"
	rp_proj.declared_overrides = PackedStringArray([
		"base:bgm/village",
		"base:textures/fp_sheet",
		"base:textures/too_small",
		"base:textures/anim_ok",
	])
	rp_proj.resource_files = {
		"base:bgm/village": wav_src,
		"base:textures/fp_sheet": png_ok_src,
		"base:textures/too_small": png_small_src,
		"base:textures/anim_ok": png_anim_ok_src,
		"skin_m:hall_ogg": ogg_src,
		"skin_m:boss_mp3": mp3_src,
		"skin_m:corrupt_ogg": bad_ogg_src,
	}
	var rp_zip := work_dir.path_join("skin_m.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(rp_proj, rp_zip)["ok"]))

	var open_res_targets := PackedStringArray([
		"base:bgm/village",
		"base:textures/fp_sheet",
		"base:textures/too_small",
		"base:textures/anim_ok",
	])

	# 3. 核验纠偏三：仅开放 open_resource_targets 但未在 base_resources 登记槽位 -> PackLoader 必须报 FOREIGN_NAMESPACE_ADD
	var unreg_load := PackLoader.new().load_packs("0.1.0", base_compiled.get_base_definitions_copy(), {}, PackedStringArray([rp_zip]), PackedStringArray(), open_res_targets)
	assert_false(unreg_load.ok, "未登记 base_resources 时覆写第一方资源必须被既有 PackMerger 拦截")
	assert_eq(String(unreg_load.diagnostics[0].get("code", "")), "FOREIGN_NAMESPACE_ADD")

	# 4. 完整登记 base_resources + open_resource_targets -> 正常加载并跑通全链路表现替换
	var native_village_bgm := AudioStreamOggVorbis.load_from_buffer(FileAccess.get_file_as_bytes("res://samples/sandbox/assets/audio/bgm_village.ogg"))
	var native_tex := ImageTexture.create_from_image(Image.create(64, 64, false, Image.FORMAT_RGBA8))
	var native_region_tex := ImageTexture.create_from_image(Image.create(64, 64, false, Image.FORMAT_RGBA8))
	var fp_village_a := _make_first_party_presentation_room(&"village", native_village_bgm, native_tex, native_region_tex)
	var fp_village_b := _make_first_party_presentation_room(&"village", native_village_bgm, native_tex, native_region_tex)

	var save_dir := work_dir.path_join("saves")
	var rt := GameRuntime.new()
	_stage.add_child(rt)
	var cfg := RuntimeBootConfig.new()
	cfg.base_definitions = base_compiled.get_base_definitions_copy()
	cfg.base_resources = PackPresentationHelper.build_base_resource_slots(open_res_targets)
	cfg.open_resource_targets = open_res_targets
	cfg.pack_paths = PackedStringArray([dp_zip, rp_zip])
	cfg.save_dir = save_dir
	assert_error_code(rt.boot(cfg), OK)
	assert_error_code(rt.exploration.register_map("base:village", fp_village_a), OK)
	assert_error_code(rt.exploration.register_map("base:village_east", fp_village_b), OK)

	var hero := CharacterRecord.new()
	hero.id = "base:hero"
	hero.display_name = "旅人"
	hero.max_hp = 20
	hero.hp = 20
	assert_error_code(rt.world_state.upsert_character(hero), OK)
	assert_error_code(rt.world_state.set_party_order(PackedStringArray(["base:hero"])), OK)

	var manifest := PackCapabilityManifest.new()
	manifest.open_resource_targets = open_res_targets
	var pr := PackRoomRuntime.new()
	assert_true(bool(pr.setup_from_runtime(rt, manifest, cfg)["ok"]))
	var shared_ctx := pr.get_decode_context()

	var pres := PackPresentationHelper.new()
	# 重复挂载验证幂等（不产生重复信号或二次替换）
	assert_error_code(pres.attach_room_bgm_overrides(rt.rooms_container, rt.content_registry, {&"village": "base:bgm/village"}, shared_ctx), OK)
	assert_error_code(pres.attach_room_bgm_overrides(rt.rooms_container, rt.content_registry, {&"village": "base:bgm/village"}, shared_ctx), OK)

	var bgm_changes: Array[StringName] = []
	rt.audio.bgm_changed.connect(func(tid: StringName, _pos: float) -> void: bgm_changes.append(tid))

	# 4a. 进入第一方村庄：在 _sync_audio_for_room 之前即切换为 WAV 覆盖流，bgm_changed 仅发出一次
	assert_error_code(await rt.exploration.enter_map("base:village", "default"), OK)
	assert_eq(bgm_changes.size(), 1, "第一方房 BGM 替换必须在入树前完成，仅产生 1 次 bgm_changed")
	assert_eq(rt.audio.get_current_bgm_id(), &"village")
	var v_room := rt.exploration.get_active_room() as RoomSettings
	assert_true(v_room.get_room_bgm() is AudioStreamWAV, "第一方房 BGM 应替换为 resourcepack 提供的 WAV 流")

	# 4b. 进入同曲目 ID 的第二间第一方房：保持同曲目无缝续播（不触发重播）
	rt.audio.advance_bgm_clock(0.004)
	assert_error_code(await rt.exploration.enter_map("base:village_east", "default"), OK)
	assert_eq(bgm_changes.size(), 1, "同曲目跨房续播不得产生错误重播")

	# 4c. 贴图替换 + 尺寸不足安全回退 + 幂等性 + 碰撞与瓦片物理层完好
	var v_east := rt.exploration.get_active_room()
	var wall_shape := (v_east.get_node("Wall/CollisionShape2D") as CollisionShape2D).shape
	var applied_1 := PackPresentationHelper.apply_room_texture_overrides(v_east, rt.content_registry, [
		{"resource_id": "base:textures/fp_sheet", "match_texture": native_tex},
		{"resource_id": "base:textures/too_small", "node_path": "RegionSprite"},
	], shared_ctx)
	assert_eq(applied_1, 2, "Sprite2D 与 TileMapLayer 应替换为 64x64 贴图；8x8 贴图不足以覆盖 32x32 region_rect 应安全回退")
	assert_ne((v_east.get_node("Banner") as Sprite2D).texture, native_tex)
	assert_eq((v_east.get_node("RegionSprite") as Sprite2D).texture, native_region_tex, "尺寸不足贴图必须安全保留原生贴图")
	assert_eq((v_east.get_node("Wall/CollisionShape2D") as CollisionShape2D).shape, wall_shape, "贴图替换不得改变碰撞体")
	var tlayer := v_east.get_node("FloorTiles") as TileMapLayer
	var tdata := (tlayer.tile_set.get_source(0) as TileSetAtlasSource).get_tile_data(Vector2i(0, 0), 0)
	assert_eq(tdata.get_collision_polygons_count(0), 1, "TileMapLayer 视觉贴图替换不得破坏瓦片物理碰撞多边形")
	# 再次应用完全幂等（返回 0）
	var applied_2 := PackPresentationHelper.apply_room_texture_overrides(v_east, rt.content_registry, [
		{"resource_id": "base:textures/fp_sheet", "match_texture": native_tex},
	], shared_ctx)
	assert_eq(applied_2, 0, "重复应用相同贴图应保持幂等")

	# 4c-2. 纠偏验收 3 & 4：动画瓦片（128x64 原图集、16x16 单帧、连续 6 帧）遇 64x64 尺寸不足拒绝并保原生，遇 96x64 合法兼容正常替换
	var anim_native_tex := ImageTexture.create_from_image(Image.create(128, 64, false, Image.FORMAT_RGBA8))
	var anim_other_tex := ImageTexture.create_from_image(Image.create(32, 32, false, Image.FORMAT_RGBA8))
	var anim_layer := TileMapLayer.new()
	anim_layer.name = "AnimatedWaterTiles"
	var shared_anim_ts := TileSet.new()
	shared_anim_ts.tile_size = Vector2i(16, 16)
	shared_anim_ts.add_physics_layer(0)
	var anim_src0 := TileSetAtlasSource.new()
	anim_src0.texture = anim_native_tex
	anim_src0.texture_region_size = Vector2i(16, 16)
	shared_anim_ts.add_source(anim_src0, 0)
	anim_src0.create_tile(Vector2i(0, 0))
	anim_src0.set_tile_animation_columns(Vector2i(0, 0), 6)
	anim_src0.set_tile_animation_frames_count(Vector2i(0, 0), 6)
	anim_src0.set_tile_animation_speed(Vector2i(0, 0), 2.5)
	anim_src0.set_tile_animation_frame_duration(Vector2i(0, 0), 5, 0.35)
	var anim_td := anim_src0.get_tile_data(Vector2i(0, 0), 0)
	anim_td.add_collision_polygon(0)
	anim_td.set_collision_polygon_points(0, 0, PackedVector2Array([Vector2(-8, -8), Vector2(8, -8), Vector2(8, 8), Vector2(-8, 8)]))
	var anim_src1 := TileSetAtlasSource.new()
	anim_src1.texture = anim_other_tex
	anim_src1.texture_region_size = Vector2i(16, 16)
	shared_anim_ts.add_source(anim_src1, 1)
	anim_src1.create_tile(Vector2i(0, 0))
	anim_layer.tile_set = shared_anim_ts
	anim_layer.set_cell(Vector2i(0, 0), 0, Vector2i(0, 0))
	anim_layer.set_cell(Vector2i(1, 0), 1, Vector2i(0, 0))
	v_east.add_child(anim_layer)

	# 验收 3：64x64 无法容纳 6 帧动画（尾帧终点 X=96），必须安全拒绝并完整保留原生表现、动画定义与碰撞
	assert_false(anim_src0.has_tiles_outside_texture())
	var anim_reject_cnt := PackPresentationHelper.apply_room_texture_overrides(v_east, rt.content_registry, [
		{"resource_id": "base:textures/fp_sheet", "match_texture": anim_native_tex},
	], shared_ctx)
	assert_eq(anim_reject_cnt, 0, "64x64 图集无法容纳 6 帧 16x16 动画瓦片，必须安全拒绝替换")
	assert_eq(anim_layer.tile_set, shared_anim_ts, "拒绝不兼容替换后应原样保留原 TileSet")
	assert_eq((anim_layer.tile_set.get_source(0) as TileSetAtlasSource).texture, anim_native_tex)
	assert_eq((anim_layer.tile_set.get_source(0) as TileSetAtlasSource).get_tile_animation_frames_count(Vector2i(0, 0)), 6)
	assert_eq((anim_layer.tile_set.get_source(0) as TileSetAtlasSource).get_tile_texture_region(Vector2i(0, 0), 5), Rect2i(80, 0, 16, 16))
	assert_eq((anim_layer.tile_set.get_source(0) as TileSetAtlasSource).get_tile_data(Vector2i(0, 0), 0).get_collision_polygons_count(0), 1)
	assert_eq((anim_layer.tile_set.get_source(1) as TileSetAtlasSource).texture, anim_other_tex)

	# 验收 4：96x64 足以容纳全部 6 帧（且不必与原 128x64 等大），应正常替换且保留动画帧、碰撞、未命中源与共享原资源隔离
	var anim_ok_cnt := PackPresentationHelper.apply_room_texture_overrides(v_east, rt.content_registry, [
		{"resource_id": "base:textures/anim_ok", "match_texture": anim_native_tex},
	], shared_ctx)
	assert_eq(anim_ok_cnt, 1, "96x64 兼容动画图集必须正常生效")
	assert_ne(anim_layer.tile_set, shared_anim_ts, "替换时必须克隆 TileSet 避免污染共享原资源")
	assert_eq(anim_src0.texture, anim_native_tex, "共享原始 TileSetAtlasSource 贴图不得被原地改写")
	var replaced_src0 := anim_layer.tile_set.get_source(0) as TileSetAtlasSource
	assert_ne(replaced_src0.texture, anim_native_tex)
	assert_eq(replaced_src0.texture.get_size(), Vector2(96, 64))
	assert_false(replaced_src0.has_tiles_outside_texture())
	assert_eq(replaced_src0.get_tile_animation_frames_count(Vector2i(0, 0)), 6, "替换后动画帧数必须完整保留")
	assert_eq(replaced_src0.get_tile_animation_columns(Vector2i(0, 0)), 6)
	assert_true(is_equal_approx(replaced_src0.get_tile_animation_speed(Vector2i(0, 0)), 2.5))
	assert_true(is_equal_approx(replaced_src0.get_tile_animation_frame_duration(Vector2i(0, 0), 5), 0.35))
	assert_eq(replaced_src0.get_tile_texture_region(Vector2i(0, 0), 5), Rect2i(80, 0, 16, 16))
	assert_eq(replaced_src0.get_tile_data(Vector2i(0, 0), 0).get_collision_polygons_count(0), 1, "替换动画图集不得破坏物理碰撞多边形")
	assert_eq((anim_layer.tile_set.get_source(1) as TileSetAtlasSource).texture, anim_other_tex, "未命中的第二个图集来源必须保持不变")
	# 再次应用同一规则完全幂等，且未命中的第二来源仍保持原贴图
	var anim_ok_repeat := PackPresentationHelper.apply_room_texture_overrides(v_east, rt.content_registry, [
		{"resource_id": "base:textures/anim_ok", "match_texture": anim_native_tex},
	], shared_ctx)
	assert_eq(anim_ok_repeat, 0, "动画图集重复应用相同规则应保持幂等")
	assert_eq((anim_layer.tile_set.get_source(1) as TileSetAtlasSource).texture, anim_other_tex)

	# 4d. 玩家新增遭遇 metadata.bgm_resource_id（MP3，bgm_id 留空自动补齐）+ 战后恢复探索 WAV 音乐
	var bridge := PlayerContentBridge.new()
	assert_error_code(bridge.bind_runtime(rt, shared_ctx), OK)
	var boss_req := bridge.build_battle_request(EncounterTrigger.create("pack_m:boss"))
	assert_true(boss_req != null)
	assert_eq(boss_req.bgm_id, &"skin_m:boss_mp3", "仅填 metadata.bgm_resource_id 未填 bgm_id 时应自动补齐曲目标识")
	assert_true(boss_req.bgm_stream is AudioStreamMP3, "玩家遭遇 MP3 应成功解码")
	assert_error_code(rt.gameplay_flow.start_encounter(boss_req), OK)
	assert_eq(rt.audio.get_current_bgm_id(), &"skin_m:boss_mp3")
	assert_error_code(rt.gameplay_flow.cancel_encounter(), OK)
	assert_eq(rt.audio.get_current_bgm_id(), &"village", "战斗结束后必须恢复原有探索音乐")

	# 4e. 遭遇音乐损坏不阻断开战
	var bad_req := bridge.build_battle_request(EncounterTrigger.create("pack_m:bad_bgm_foe"))
	assert_true(bad_req != null)
	assert_true(bad_req.bgm_stream == null, "损坏音频应安全回退为 null")
	assert_error_code(rt.gameplay_flow.start_encounter(bad_req), OK, "表现音频损坏绝不得阻断战斗")
	assert_error_code(rt.gameplay_flow.cancel_encounter(), OK)

	# 4f. 玩家房间 bgm_resource_id（OGG）正常播放；损坏/缺失 BGM 房沿用既有音频不强制静音
	assert_error_code(await rt.exploration.enter_map("pack_m:music_hall", "default"), OK)
	assert_eq(rt.audio.get_current_bgm_id(), &"skin_m:hall_ogg", "玩家房间 OGG BGM 应正常播放")
	assert_error_code(await rt.exploration.enter_map("pack_m:quiet_room", "default"), OK)
	assert_eq(rt.audio.get_current_bgm_id(), &"skin_m:hall_ogg", "玩家房 BGM 不可用时应沿用既有音频语义，不强制停止正在播放的音乐")

	# 验证共享解码预算上下文确已计入纹理与音频字节，且零预算上下文严格 Fail-Closed
	assert_true(int(shared_ctx["used_bytes"]) > 0 and int(shared_ctx["audio_used_bytes"]) > 0)
	var zero_ctx := PackPresentationHelper.create_decode_context(0, 0)
	assert_true(PackPresentationHelper.load_texture_from_registry(rt.content_registry, "base:textures/fp_sheet", zero_ctx) == null)
	assert_true(PackPresentationHelper.load_audio_from_registry(rt.content_registry, "skin_m:hall_ogg", true, zero_ctx) == null)

	# 保存存档后移除 resourcepack 重启：第一方恢复原生音乐与贴图，且原存档正常读取
	assert_error_code(rt.exploration.sync_active_location(), OK)
	assert_true(rt.save_repository.save_slot("slot_pres", rt.world_state, rt.quest_runner, rt.content_registry).ok)
	pres.detach_room_bgm_overrides()
	bridge.unbind()
	rt.queue_free()

	var rt_no_rp := GameRuntime.new()
	_stage.add_child(rt_no_rp)
	var cfg_no_rp := RuntimeBootConfig.new()
	cfg_no_rp.base_definitions = base_compiled.get_base_definitions_copy()
	cfg_no_rp.base_resources = PackPresentationHelper.build_base_resource_slots(open_res_targets)
	cfg_no_rp.open_resource_targets = open_res_targets
	cfg_no_rp.pack_paths = PackedStringArray([dp_zip]) # 移除 skin_m resourcepack
	cfg_no_rp.save_dir = save_dir
	assert_error_code(rt_no_rp.boot(cfg_no_rp), OK)
	assert_error_code(rt_no_rp.exploration.register_map("base:village", fp_village_a), OK)
	var pr_no_rp := PackRoomRuntime.new()
	assert_true(bool(pr_no_rp.setup_from_runtime(rt_no_rp, manifest, cfg_no_rp)["ok"]))
	var pres2 := PackPresentationHelper.new()
	assert_error_code(pres2.attach_room_bgm_overrides(rt_no_rp.rooms_container, rt_no_rp.content_registry, {&"village": "base:bgm/village"}, pr_no_rp.get_decode_context()), OK)
	assert_error_code(await rt_no_rp.exploration.enter_map("base:village", "default"), OK)
	assert_eq((rt_no_rp.exploration.get_active_room() as RoomSettings).get_room_bgm(), native_village_bgm, "移除 resourcepack 后应恢复第一方原生音频")
	assert_true(rt_no_rp.save_repository.load_slot("slot_pres", rt_no_rp.world_state, rt_no_rp.quest_runner, rt_no_rp.content_registry).ok, "移除纯表现资源包不得阻断旧存档读取")

	# 5. 校验 L4 存档恢复提示格式化与纠偏验收 5（expected_datapacks 只读契约与磁盘原档保护）
	var save_disk_path := save_dir.path_join("slots/slot_pres.json")
	var save_bytes_before := FileAccess.get_file_as_bytes(save_disk_path)
	assert_false(save_bytes_before.is_empty())
	var rt_empty := GameRuntime.new()
	_stage.add_child(rt_empty)
	var cfg_empty := RuntimeBootConfig.new()
	cfg_empty.base_definitions = base_compiled.get_base_definitions_copy()
	cfg_empty.save_dir = save_dir
	assert_error_code(rt_empty.boot(cfg_empty), OK)
	var miss_load := rt_empty.save_repository.load_slot("slot_pres", rt_empty.world_state, rt_empty.quest_runner, rt_empty.content_registry)
	assert_false(miss_load.ok)
	assert_eq(miss_load.code, SaveOperationResult.CODE_PACK_MISMATCH)
	assert_true(miss_load.expected_datapacks.is_read_only(), "expected_datapacks 外层数组必须只读")
	assert_eq(miss_load.expected_datapacks.size(), 1)
	assert_true(miss_load.expected_datapacks[0].is_read_only(), "expected_datapacks 内层字典必须只读")
	var exp_keys := miss_load.expected_datapacks[0].keys()
	exp_keys.sort()
	assert_eq(exp_keys, ["id", "version"], "expected_datapacks 仅包含 id 与 version")
	var hint_1 := PackRoomRuntime.format_save_recovery_message("slot_pres", miss_load, rt_empty.content_registry)
	assert_true(hint_1.contains("pack_m@1.0.0"), "恢复提示应明确列出缺失包名与存档版本：%s" % hint_1)
	assert_true(hint_1.contains("原档已完整保留未覆盖"), "恢复提示应明确说明原档受保护：%s" % hint_1)
	# 模拟消费者尝试整体赋值与修改副本，随后再次生成恢复提示必须完全一致且磁盘原档字节不变
	miss_load.set("expected_datapacks", [{"id": "pack_m", "version": "9.9.9"}])
	var dup_exp := miss_load.expected_datapacks.duplicate(true)
	(dup_exp[0] as Dictionary)["version"] = "9.9.9"
	var hint_2 := PackRoomRuntime.format_save_recovery_message("slot_pres", miss_load, rt_empty.content_registry)
	assert_eq(hint_2, hint_1, "重复生成恢复提示必须稳定一致且不受消费者修改影响")
	assert_false(hint_2.contains("9.9.9"))
	assert_eq(FileAccess.get_file_as_bytes(save_disk_path), save_bytes_before, "缺包读档与恢复提示生成不得修改磁盘原档字节")

	pres2.detach_room_bgm_overrides()
	rt_no_rp.queue_free()
	rt_empty.queue_free()


func test_acceptance_g_first_party_and_player_coexistence_and_dialogue_standard_events() -> void:
	var work_dir := _make_temp_dir("b2b1_g")
	# 第一方内容：包含第一方对话（普通结束/选项结束/零行直达结束）、第一方专属任务（监听 fp_custom_event）与第一方遭遇
	var base_b := _make_base_bundle()
	var zero_dlg := DeclarativeDialogueResource.new()
	zero_dlg.id = "base:zero_dlg"
	var zbranch := DialogueNodeResource.new()
	zbranch.node_id = "start"
	zbranch.node_kind = DialogueNodeResource.NodeKind.BRANCH
	zbranch.branch_condition = _make_cond_flag("base:always_false")
	zbranch.then_node_id = "END"
	zbranch.else_node_id = "END"
	zero_dlg.nodes.append(zbranch)
	base_b.dialogues.append(zero_dlg)

	var choice_dlg := DeclarativeDialogueResource.new()
	choice_dlg.id = "base:choice_dlg"
	var cn := DialogueNodeResource.new()
	cn.node_id = "start"
	cn.speaker = "向导"
	cn.text = "要继续吗？"
	var opt := DialogueChoiceResource.new()
	opt.text = "确定"
	opt.next_node_id = "END"
	cn.choices.append(opt)
	choice_dlg.nodes.append(cn)
	base_b.dialogues.append(choice_dlg)

	var fp_quest := QuestResource.new()
	fp_quest.id = "base:fp_quest"
	fp_quest.initial_stage = "start"
	fp_quest.stages = PackedStringArray(["start", "done"])
	var fp_r := QuestRuleResource.new()
	fp_r.rule_id = "fp_rule"
	fp_r.from_stage = "start"
	fp_r.event_id = "fp_custom_event"
	fp_r.to_stage = "done"
	fp_quest.rules.append(fp_r)
	base_b.quests.append(fp_quest)
	base_b.encounters.append(_make_simple_encounter("base:fp_foe", "", "", "", 10, 5))

	var base_compiled := base_b.compile(null, false)
	assert_true(base_compiled.ok)

	# 玩家包：监听第一方标准事件（base:elder / base:zero_dlg / base:choice_dlg / base:fp_foe）+ 自身房间普通交互
	var proj := PackProjectResource.new()
	proj.pack_id = "pack_g"
	proj.kind = "datapack"
	proj.version = "1.0.0"
	var pb := ContentBundleResource.new()
	var pq := QuestResource.new()
	pq.id = "pack_g:chain"
	pq.initial_stage = "s0"
	pq.stages = PackedStringArray(["s0", "s1", "s2", "s3", "s4"])
	var evs := [
		"dialogue_ended:base:elder",
		"dialogue_ended:base:zero_dlg",
		"dialogue_ended:base:choice_dlg",
		"encounter_victory:base:fp_foe",
	]
	for i in range(evs.size()):
		var qr := QuestRuleResource.new()
		qr.rule_id = "r%d" % i
		qr.from_stage = "s%d" % i
		qr.event_id = evs[i]
		qr.to_stage = "s%d" % (i + 1)
		pq.rules.append(qr)
	pb.quests.append(pq)
	proj.content_bundle = pb
	proj.room_entries.append({
		"id": "pack_g:hall",
		"scene": _make_room_with_inspectable("base:village", "default", "village_lantern", "玩家房间路标"),
	})
	var zip_path := work_dir.path_join("pack_g.zip")
	assert_true(bool(PackExporter.export_pack_to_zip(proj, zip_path)["ok"]))

	# 校验普通交互点试图冒充标准事件仍被批 2A 拒收
	var fake_std_scene := _make_room_with_inspectable("base:village", "default", "pack_g:sign", "伪造", "dialogue_ended:base:elder")
	assert_false(bool(PackExporter.extract_room_from_scene(fake_std_scene, {"id": "pack_g:bad", "owner_pack_id": "pack_g"})["ok"]))

	var dlg_set := ImplementationSet.new(DeclarativeDialogueDriver.new())
	assert_error_code(dlg_set.add(&"err_drv", ErrorOnStartDialogueDriver.new()), OK)
	assert_error_code(dlg_set.add(&"commit_fail_drv", CommitFailDialogueDriver.new()), OK)

	var rt := GameRuntime.new()
	_stage.add_child(rt)
	var cfg := RuntimeBootConfig.new()
	cfg.base_definitions = base_compiled.get_base_definitions_copy()
	cfg.pack_paths = PackedStringArray([zip_path])
	cfg.save_dir = work_dir.path_join("saves")
	cfg.dialogue_driver_set = dlg_set
	assert_error_code(rt.boot(cfg), OK)
	assert_error_code(rt.exploration.register_map("base:village", _make_first_party_room_scene()), OK)

	var hero := CharacterRecord.new()
	hero.id = "base:hero"
	hero.display_name = "旅人"
	hero.max_hp = 20
	hero.hp = 20
	hero.stats["atk"] = 10
	assert_error_code(rt.world_state.upsert_character(hero), OK)
	assert_error_code(rt.world_state.set_party_order(PackedStringArray(["base:hero"])), OK)

	var manifest := PackCapabilityManifest.new()
	var pr := PackRoomRuntime.new()
	assert_true(bool(pr.setup_from_runtime(rt, manifest, cfg)["ok"]))

	var bridge := PlayerContentBridge.new()
	# 连续绑定两次验证绝不重复注册信号导致事件双发
	assert_error_code(bridge.bind_runtime(rt, pr.get_decode_context()), OK)
	assert_error_code(bridge.bind_runtime(rt, pr.get_decode_context()), OK)

	var stage_changes: Array[String] = []
	rt.quest_runner.quest_stage_changed.connect(func(qid: String, _f: String, t: String) -> void:
		stage_changes.append("%s->%s" % [qid, t])
	)

	# 1. 取消、离树、驱动启动失败与提交失败均不触发 dialogue_completed / 任务推进
	assert_error_code(rt.dialogue.start_dialogue("base:elder", "start"), OK)
	rt.dialogue.cancel_dialogue()
	assert_eq(rt.quest_runner.get_stage("pack_g:chain"), "s0", "取消对话不得推进任务")

	# 驱动失败不推进
	assert_error_code(rt.dialogue.select_driver(&"err_drv"), OK)
	assert_ne(rt.dialogue.start_dialogue("base:elder", "start"), OK)
	assert_eq(rt.quest_runner.get_stage("pack_g:chain"), "s0", "驱动启动失败不得推进任务")

	# 提交失败不推进：先把 WorldState 填满至上限，再令 commit_fail_drv 尝试提交新旗标
	var pad_n := 0
	var pad_backup := rt.world_state.export_dict()
	while rt.world_state.get_total_json_nodes() < WorldState.MAX_TOTAL_JSON_NODES:
		if rt.world_state.set_flag("pack_g:fill_%d" % pad_n, 1) != OK:
			break
		pad_n += 1
	assert_error_code(rt.dialogue.select_driver(&"commit_fail_drv"), OK)
	assert_error_code(rt.dialogue.start_dialogue("base:elder", "start"), OK)
	assert_ne(rt.dialogue.advance(-1), OK, "WorldState 满预算时对话提交应失败")
	assert_eq(rt.quest_runner.get_stage("pack_g:chain"), "s0", "对话提交失败绝不得触发 dialogue_completed")
	rt.dialogue.cancel_dialogue()
	assert_error_code(rt.world_state.import_dict(pad_backup), OK)

	# 离树中止不推进
	assert_error_code(rt.dialogue.select_driver(&""), OK)
	assert_error_code(rt.dialogue.start_dialogue("base:elder", "start"), OK)
	var dlg_parent := rt.dialogue.get_parent()
	dlg_parent.remove_child(rt.dialogue)
	dlg_parent.add_child(rt.dialogue)
	assert_eq(rt.quest_runner.get_stage("pack_g:chain"), "s0", "离树中止对话不得推进任务")

	# 2. 正常完成、零行直达完成、选项完成各推进一次，且不误推第一方 base:fp_quest
	assert_error_code(rt.dialogue.start_dialogue("base:elder", "start"), OK)
	assert_error_code(rt.dialogue.advance(-1), OK)
	assert_eq(rt.quest_runner.get_stage("pack_g:chain"), "s1")

	assert_error_code(rt.dialogue.start_dialogue("base:zero_dlg", "start"), OK)
	assert_eq(rt.quest_runner.get_stage("pack_g:chain"), "s2", "零行直达结束应触发一次 dialogue_completed")

	assert_error_code(rt.dialogue.start_dialogue("base:choice_dlg", "start"), OK)
	assert_error_code(rt.dialogue.advance(0), OK)
	assert_eq(rt.quest_runner.get_stage("pack_g:chain"), "s3", "选项结束应触发一次 dialogue_completed")

	# 3. 战胜第一方遭遇推进玩家任务，同时第一方专属任务保持 start 不被意外推进
	assert_error_code(await rt.exploration.enter_map("base:village", "default"), OK)
	var fp_req := bridge.build_battle_request(EncounterTrigger.create("base:fp_foe"))
	assert_error_code(rt.gameplay_flow.start_encounter(fp_req), OK)
	var fp_bt := rt.battle.get_active_session() as BulletTurnBattleSession
	assert_error_code(fp_bt.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK)
	rt.battle.poll_completion()
	assert_eq(rt.quest_runner.get_stage("pack_g:chain"), "s4")
	assert_eq(rt.quest_runner.get_stage("base:fp_quest"), "start", "标准事件不得意外推进第一方专属任务")
	assert_eq(stage_changes.size(), 4, "四次完成应恰好触发四次阶段变化，无重复派发")

	# 4. 第一方房间与玩家房间同名交互 ID 归属隔离（模拟游戏按 get_entry_owner 分流）
	var fp_obs := {"lantern_hits": 0}
	var bridge_msgs: Array[String] = []
	bridge.message_requested.connect(func(txt: String, _k: StringName) -> void: bridge_msgs.append(txt))
	var route_interaction := func(iid: String, payload: Dictionary) -> void:
		var owner := rt.content_registry.get_entry_owner("rooms", rt.exploration.get_active_map_id())
		if owner.is_empty() or owner == "base":
			if iid == "village_lantern":
				fp_obs["lantern_hits"] = int(fp_obs["lantern_hits"]) + 1
				return
		bridge.handle_interaction(iid, payload)

	route_interaction.call("village_lantern", {"display_name": "雾灯"})
	assert_eq(int(fp_obs["lantern_hits"]), 1)
	assert_eq(bridge_msgs.size(), 0)

	assert_error_code(await rt.exploration.enter_map("pack_g:hall", "default"), OK)
	assert_error_code(bridge.bind_room("pack_g:hall", rt.exploration.get_active_room()), OK)
	route_interaction.call("village_lantern", _find_interactable_payload(rt.exploration.get_active_room(), "village_lantern"))
	assert_eq(int(fp_obs["lantern_hits"]), 1, "玩家房同名 village_lantern 绝不得误触第一方雾灯逻辑")
	assert_eq(bridge_msgs.size(), 1)
	assert_true(bridge_msgs[0].contains("玩家房间路标"))

	# unbind 后彻底解绑信号
	bridge.unbind()
	assert_false(bridge.is_configured())
	rt.queue_free()


# ---------------------------------------------------------------------------
# 测试夹具辅助
# ---------------------------------------------------------------------------

func _boot_runtime_with_pack(
	base_defs: Dictionary,
	pack_paths: PackedStringArray,
	save_dir: String,
	custom_actions: Array[Dictionary] = []
) -> GameRuntime:
	var rt := GameRuntime.new()
	_stage.add_child(rt)
	var cfg := RuntimeBootConfig.new()
	cfg.base_definitions = base_defs
	cfg.pack_paths = pack_paths
	cfg.save_dir = save_dir
	cfg.custom_actions = custom_actions
	assert_error_code(rt.boot(cfg), OK)
	return rt


func _wait_physics_frames(count: int) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	for _i in range(count):
		await tree.physics_frame


static func _find_interactable_payload(room: Node, target_id: String) -> Dictionary:
	var stack: Array[Node] = [room]
	while not stack.is_empty():
		var cur: Node = stack.pop_back() as Node
		if cur is InteractableMarker2D:
			var im := cur as InteractableMarker2D
			if im.interactable_id == target_id:
				return im.get_interactable_payload()
		for ch in cur.get_children():
			if ch is Node:
				stack.append(ch)
	return {}


static func _has_log_type(logs: Array[Dictionary], t: String) -> bool:
	for item in logs:
		if String(item.get("type", "")) == t:
			return true
	return false


static func _make_pickup_room_a() -> PackedScene:
	var root := RoomSettings.new()
	var entries := Node2D.new()
	entries.name = "Entries"
	var sp := Marker2D.new()
	sp.name = "default"
	sp.position = Vector2(40, 40)
	entries.add_child(sp)
	root.add_child(entries)

	var c1 := InteractableMarker2D.new()
	c1.name = "ChestA"
	c1.position = Vector2(80, 40)
	c1.interactable_id = "shared_chest"
	c1.display_name = "木箱"
	c1.quest_event_id = "pack_p:opened_a"
	c1.extra_payload = {
		"pickup_item_id": "pack_p:coin",
		"pickup_count": 1,
		"pickup_text": "拿到了古币 A。",
		"already_taken_text": "木箱空了。",
	}
	root.add_child(c1)

	var c2 := InteractableMarker2D.new()
	c2.name = "KeyChest"
	c2.position = Vector2(120, 40)
	c2.interactable_id = "key_chest"
	c2.display_name = "秘银箱"
	c2.quest_event_id = "pack_p:got_key"
	c2.extra_payload = {
		"condition": {"not": {"type": "item_at_least", "item": "pack_p:key", "count": 1}},
		"locked_text": "你已经有钥匙了。",
		"pickup_item_id": "pack_p:key",
		"pickup_count": 1,
		"pickup_text": "取得了秘银钥匙！",
		"already_taken_text": "秘银箱已空。",
	}
	root.add_child(c2)

	var c3 := InteractableMarker2D.new()
	c3.name = "UnmatchedChest"
	c3.position = Vector2(160, 40)
	c3.interactable_id = "unmatched_chest"
	c3.quest_event_id = "pack_p:no_rule_yet"
	c3.extra_payload = {
		"pickup_item_id": "pack_p:coin",
		"pickup_count": 1,
	}
	root.add_child(c3)

	_set_owner_recursive(root, root)
	var ps := PackedScene.new()
	ps.pack(root)
	root.free()
	return ps


static func _make_pickup_room_b() -> PackedScene:
	var root := RoomSettings.new()
	var entries := Node2D.new()
	entries.name = "Entries"
	var sp := Marker2D.new()
	sp.name = "default"
	sp.position = Vector2(40, 40)
	entries.add_child(sp)
	root.add_child(entries)

	var c1 := InteractableMarker2D.new()
	c1.name = "ChestB"
	c1.position = Vector2(80, 40)
	c1.interactable_id = "shared_chest"
	c1.display_name = "另一个木箱"
	c1.extra_payload = {
		"pickup_item_id": "pack_p:coin",
		"pickup_count": 1,
	}
	root.add_child(c1)

	_set_owner_recursive(root, root)
	var ps := PackedScene.new()
	ps.pack(root)
	root.free()
	return ps


static func _make_four_zones_room() -> PackedScene:
	var root := RoomSettings.new()
	var entries := Node2D.new()
	entries.name = "Entries"
	var sp := Marker2D.new()
	sp.name = "default"
	sp.position = Vector2(20, 20)
	entries.add_child(sp)
	root.add_child(entries)

	var zones := [
		["WestZone", Vector2(80, 80), "pack_z:slime", &"duel", EncounterZone2D.TriggerPolicy.REARM_ON_EXIT, true, "pack_z:west_cleared", {}],
		["EastZone", Vector2(220, 80), "pack_z:slime", &"", EncounterZone2D.TriggerPolicy.REARM_ON_EXIT, true, "pack_z:east_cleared", {}],
		["GatedOnceZone", Vector2(80, 200), "pack_z:slime", &"duel", EncounterZone2D.TriggerPolicy.ONCE_PER_INSTANCE, true, "pack_z:gated_cleared", {"type": "flag_exists", "flag": "pack_z:armed"}],
		["DisabledZone", Vector2(220, 200), "pack_z:slime", &"duel", EncounterZone2D.TriggerPolicy.REARM_ON_EXIT, false, "", {"type": "flag_exists", "flag": "pack_z:armed"}],
	]
	for z in zones:
		var ez := EncounterZone2D.new()
		ez.name = String(z[0])
		ez.position = z[1] as Vector2
		ez.encounter_id = String(z[2])
		ez.battle_mode_id = z[3] as StringName
		ez.trigger_policy = z[4] as EncounterZone2D.TriggerPolicy
		ez.enabled = bool(z[5])
		if not String(z[6]).is_empty():
			ez.set_meta("clear_flag", String(z[6]))
		if not (z[7] as Dictionary).is_empty():
			ez.set_meta("condition", z[7])
		var col := CollisionShape2D.new()
		var rect := RectangleShape2D.new()
		rect.size = Vector2(36, 36)
		col.shape = rect
		ez.add_child(col)
		root.add_child(ez)

	_set_owner_recursive(root, root)
	var ps := PackedScene.new()
	ps.pack(root)
	root.free()
	return ps


static func _make_dual_conditional_portal_room() -> PackedScene:
	var root := RoomSettings.new()
	var entries := Node2D.new()
	entries.name = "Entries"
	var sp := Marker2D.new()
	sp.name = "default"
	sp.position = Vector2(100, 64)
	entries.add_child(sp)
	root.add_child(entries)

	var west := _make_portal_node("WestGate", Vector2(24, 64), Vector2(24, 32), "base:village", "default", true)
	west.set_meta("condition", {"type": "item_at_least", "item": "pack_d:silver_key", "count": 1})
	west.set_meta("locked_text", "西门紧锁，需要银钥匙。")
	root.add_child(west)

	var east := _make_portal_node("EastGate", Vector2(180, 64), Vector2(24, 32), "base:village", "default", true)
	east.set_meta("condition", {"type": "quest_stage_is", "quest": "pack_d:gate_q", "stage": "opened"})
	east.set_meta("locked_text", "东门需完成守卫委托。")
	root.add_child(east)

	var normal := _make_portal_node("NormalExit", Vector2(100, 148), Vector2(32, 24), "base:village", "default", true)
	root.add_child(normal)

	_set_owner_recursive(root, root)
	var ps := PackedScene.new()
	ps.pack(root)
	root.free()
	return ps


static func _make_first_party_presentation_room(
	bgm_id: StringName,
	bgm_stream: AudioStream,
	tex: Texture2D,
	region_tex: Texture2D = null
) -> PackedScene:
	var root := RoomSettings.new()
	root.name = "FpPresRoom"
	root.bgm_id = bgm_id
	root.bgm_stream = bgm_stream

	var entries := Node2D.new()
	entries.name = "Entries"
	var sp := Marker2D.new()
	sp.name = "default"
	sp.position = Vector2(32, 32)
	entries.add_child(sp)
	root.add_child(entries)

	var player := CharacterBody2D.new()
	player.name = "Player"
	var pcol := CollisionShape2D.new()
	var prect := RectangleShape2D.new()
	prect.size = Vector2(12, 12)
	pcol.shape = prect
	player.add_child(pcol)
	root.add_child(player)

	var wall := StaticBody2D.new()
	wall.name = "Wall"
	wall.position = Vector2(120, 120)
	var wcol := CollisionShape2D.new()
	wcol.name = "CollisionShape2D"
	var wrect := RectangleShape2D.new()
	wrect.size = Vector2(32, 16)
	wcol.shape = wrect
	wall.add_child(wcol)
	root.add_child(wall)

	var banner := Sprite2D.new()
	banner.name = "Banner"
	banner.texture = tex
	root.add_child(banner)

	var reg_sp := Sprite2D.new()
	reg_sp.name = "RegionSprite"
	reg_sp.texture = region_tex if region_tex != null else tex
	reg_sp.region_enabled = true
	reg_sp.region_rect = Rect2(0, 0, 32, 32)
	root.add_child(reg_sp)

	var tlayer := TileMapLayer.new()
	tlayer.name = "FloorTiles"
	var ts := TileSet.new()
	ts.tile_size = Vector2i(16, 16)
	ts.add_physics_layer(0)
	var atlas := TileSetAtlasSource.new()
	atlas.texture = tex
	atlas.texture_region_size = Vector2i(16, 16)
	ts.add_source(atlas, 0)
	atlas.create_tile(Vector2i(0, 0))
	var td := atlas.get_tile_data(Vector2i(0, 0), 0)
	td.add_collision_polygon(0)
	td.set_collision_polygon_points(0, 0, PackedVector2Array([Vector2(-8, -8), Vector2(8, -8), Vector2(8, 8), Vector2(-8, 8)]))
	tlayer.tile_set = ts
	tlayer.set_cell(Vector2i(0, 0), 0, Vector2i(0, 0))
	root.add_child(tlayer)

	_set_owner_recursive(root, root)
	var ps := PackedScene.new()
	ps.pack(root)
	root.free()
	return ps


static func _make_room_with_inspectable(
	return_map: String,
	return_entry: String,
	inter_id: String,
	disp: String,
	qev: String = ""
) -> PackedScene:
	var root := RoomSettings.new()
	var entries := Node2D.new()
	entries.name = "Entries"
	var sp := Marker2D.new()
	sp.name = "default"
	sp.position = Vector2(32, 32)
	entries.add_child(sp)
	root.add_child(entries)
	root.add_child(_make_portal_node("Return", Vector2(120, 32), Vector2(24, 24), return_map, return_entry, true))
	var im := InteractableMarker2D.new()
	im.name = "Marker"
	im.position = Vector2(64, 32)
	im.interactable_id = inter_id
	im.display_name = disp
	im.quest_event_id = qev
	root.add_child(im)
	_set_owner_recursive(root, root)
	var ps := PackedScene.new()
	ps.pack(root)
	root.free()
	return ps


static func _make_base_bundle() -> ContentBundleResource:
	var b := ContentBundleResource.new()
	b.items.append(_make_item("base:herb", "药草", true, 10))
	var ch := CharacterResource.new()
	ch.id = "base:hero"
	ch.display_name = "旅人"
	b.characters.append(ch)
	var dlg := DeclarativeDialogueResource.new()
	dlg.id = "base:elder"
	var dn := DialogueNodeResource.new()
	dn.node_id = "start"
	dn.speaker = "长老"
	dn.text = "欢迎。"
	dn.next_node_id = "END"
	dlg.nodes.append(dn)
	b.dialogues.append(dlg)
	var village := MapEntryResource.new()
	village.map_id = "base:village"
	village.display_name = "雾灯村"
	village.scene = _make_first_party_room_scene()
	b.maps.append(village)
	return b


static func _make_item(id: String, name_text: String, usable: bool, heal: int) -> ItemResource:
	var item := ItemResource.new()
	item.id = id
	item.display_name = name_text
	item.usable_in_battle = usable
	item.heal_hp = heal
	return item


static func _make_simple_encounter(
	id: String,
	battle_mode: String,
	damage_formula: String,
	settlement_policy: String,
	exp_val: int = 10,
	gold_val: int = 5
) -> EncounterResource:
	var enc := EncounterResource.new()
	enc.id = id
	enc.battle_mode_id = StringName(battle_mode)
	enc.damage_formula_id = StringName(damage_formula)
	enc.settlement_policy_id = StringName(settlement_policy)
	var enemy := EnemyResource.new()
	enemy.id = "foe_1"
	enemy.display_name = "史莱姆"
	enemy.max_hp = 10
	enemy.exp_reward = exp_val
	enemy.gold_reward = gold_val
	enc.enemies.append(enemy)
	return enc


static func _make_cond_flag(flag_id: String) -> ConditionResource:
	var c := ConditionResource.new()
	c.kind = ConditionResource.Kind.FLAG_EXISTS
	c.flag_id = flag_id
	return c


static func _make_portal_node(
	pname: String,
	pos: Vector2,
	sz: Vector2,
	target_map: String,
	target_entry: String,
	enabled: bool
) -> MapPortal2D:
	var p := MapPortal2D.new()
	p.name = pname
	p.position = pos
	p.target_map_id = target_map
	p.target_entry_id = target_entry
	p.enabled = enabled
	var col := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = sz
	col.shape = rect
	p.add_child(col)
	return p


static func _make_first_party_room_scene() -> PackedScene:
	var root := Node2D.new()
	var entries := Node2D.new()
	entries.name = "Entries"
	var sp := Marker2D.new()
	sp.name = "default"
	sp.position = Vector2(32, 32)
	entries.add_child(sp)
	root.add_child(entries)
	var player := CharacterBody2D.new()
	player.name = "Player"
	var col := CollisionShape2D.new()
	var r := RectangleShape2D.new()
	r.size = Vector2(12, 12)
	col.shape = r
	player.add_child(col)
	root.add_child(player)
	_set_owner_recursive(root, root)
	var ps := PackedScene.new()
	ps.pack(root)
	root.free()
	return ps


static func _make_simple_room_scene(return_map: String, return_entry: String) -> PackedScene:
	var root := RoomSettings.new()
	var entries := Node2D.new()
	entries.name = "Entries"
	var sp := Marker2D.new()
	sp.name = "default"
	sp.position = Vector2(32, 32)
	entries.add_child(sp)
	root.add_child(entries)
	root.add_child(_make_portal_node("Return", Vector2(120, 32), Vector2(24, 24), return_map, return_entry, true))
	_set_owner_recursive(root, root)
	var ps := PackedScene.new()
	ps.pack(root)
	root.free()
	return ps


static func _make_solid_png(w: int, h: int, col: Color) -> PackedByteArray:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(col)
	return img.save_png_to_buffer()


static func _make_minimal_wav() -> PackedByteArray:
	var b := PackedByteArray()
	var data_len := 320
	b.append_array("RIFF".to_ascii_buffer())
	b.resize(44 + data_len)
	b.encode_u32(4, 36 + data_len)
	var fmt := "WAVEfmt ".to_ascii_buffer()
	for i in range(fmt.size()):
		b[8 + i] = fmt[i]
	b.encode_u32(16, 16)
	b.encode_u16(20, 1)
	b.encode_u16(22, 1)
	b.encode_u32(24, 8000)
	b.encode_u32(28, 16000)
	b.encode_u16(32, 2)
	b.encode_u16(34, 16)
	var dtag := "data".to_ascii_buffer()
	for i in range(4):
		b[36 + i] = dtag[i]
	b.encode_u32(40, data_len)
	return b


static func _make_minimal_mp3() -> PackedByteArray:
	var out := PackedByteArray()
	for _f in range(2):
		var frame := PackedByteArray()
		frame.resize(417)
		frame[0] = 0xFF
		frame[1] = 0xFB
		frame[2] = 0x90
		frame[3] = 0xC0
		out.append_array(frame)
	return out


static func _write_bytes(path: String, bytes: PackedByteArray) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	assert(f != null)
	f.store_buffer(bytes)
	f.close()


static func _set_owner_recursive(node: Node, owner_node: Node) -> void:
	for child in node.get_children():
		if child is Node:
			(child as Node).owner = owner_node
			_set_owner_recursive(child as Node, owner_node)


func _make_temp_dir(prefix: String) -> String:
	var base := ProjectSettings.globalize_path("user://tmp_pack_tests_b2b1")
	var dir_path := base.path_join("%s_%d" % [prefix, Time.get_ticks_usec()])
	DirAccess.make_dir_recursive_absolute(dir_path)
	_temp_dirs.append(dir_path)
	return dir_path


static func _remove_dir_recursive(abs_dir: String) -> void:
	if not DirAccess.dir_exists_absolute(abs_dir):
		return
	var d := DirAccess.open(abs_dir)
	if d == null:
		return
	d.include_navigational = false
	d.include_hidden = true
	if d.list_dir_begin() != OK:
		return
	var names: Array[String] = []
	while true:
		var item := d.get_next()
		if item.is_empty():
			break
		names.append(item)
	d.list_dir_end()
	for n in names:
		var full := abs_dir.path_join(n)
		if DirAccess.dir_exists_absolute(full):
			_remove_dir_recursive(full)
		else:
			DirAccess.remove_absolute(full)
	DirAccess.remove_absolute(abs_dir)
