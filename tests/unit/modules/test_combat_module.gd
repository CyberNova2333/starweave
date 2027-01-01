# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## Step 4B L3 战斗与统一结算（BattleRunner / BulletTurnBattleSession / MinimalDuelBattleSession /
## DamageFormulaPolicy / BattleSettlementPolicy）无头场景与契约测试。

## 模拟跨语言/鸭子类型伤害策略：不继承 DamageFormulaPolicy，仅实现 compute_damage(Dictionary) -> Dictionary。
class DuckTypedDoubleDamageFormula:
	extends RefCounted

	var call_count: int = 0

	func compute_damage(context: Dictionary) -> Dictionary:
		call_count += 1
		var atk := int(context.get("atk", 0))
		var guarding := bool(context.get("guarding", false))
		var dmg := maxi(1, atk if guarding else atk * 2)
		return {"ok": true, "damage": dmg, "is_critical": not guarding}


## 带额外可选参数的合法鸭子类型伤害公式（ADR-0019 明确允许单参调用）。
class DuckTypedOptionalParamFormula:
	extends RefCounted

	var call_count: int = 0

	func compute_damage(context: Dictionary, bonus: int = 3) -> Dictionary:
		call_count += 1
		return {"ok": true, "damage": maxi(1, int(context.get("atk", 0)) + bonus), "is_critical": false}


## 带可选首参与无类型 Variant 签名/无返回注解的合法鸭子类型公式。
class DuckTypedVariantUntypedFormula:
	extends RefCounted

	func compute_damage(context = {}):
		var atk := int((context as Dictionary).get("atk", 1)) if context is Dictionary else 1
		return {"ok": true, "damage": maxi(1, atk), "is_critical": false}


## 显式声明 Variant 返回的合法鸭子类型公式。
class DuckTypedExplicitVariantReturnFormula:
	extends RefCounted

	func compute_damage(context: Dictionary) -> Variant:
		return {"ok": true, "damage": maxi(1, int(context.get("atk", 1)) + 2), "is_critical": false}


## 变长参数合法鸭子类型公式。
class DuckTypedVarargFormula:
	extends RefCounted

	var call_count: int = 0

	func compute_damage(...args: Array) -> Dictionary:
		call_count += 1
		var ctx: Dictionary = args[0] if (not args.is_empty() and args[0] is Dictionary) else {}
		return {"ok": true, "damage": maxi(1, int(ctx.get("atk", 2)) + 5), "is_critical": false}


## 明显不兼容候选：静态方法、0 参、双必填参、参数类型不符、返回类型不符与 void 返回。
class InvalidStaticFormula:
	extends RefCounted

	static func compute_damage(_context: Dictionary) -> Dictionary:
		return {"ok": true, "damage": 1, "is_critical": false}


class InvalidZeroArgFormula:
	extends RefCounted

	func compute_damage() -> Dictionary:
		return {"ok": true, "damage": 1, "is_critical": false}


class InvalidTwoRequiredArgsFormula:
	extends RefCounted

	func compute_damage(_context: Dictionary, _required_bonus: int) -> Dictionary:
		return {"ok": true, "damage": 1, "is_critical": false}


class InvalidArgTypeFormula:
	extends RefCounted

	func compute_damage(_atk: int) -> Dictionary:
		return {"ok": true, "damage": 1, "is_critical": false}


class InvalidReturnTypeFormula:
	extends RefCounted

	func compute_damage(_context: Dictionary) -> int:
		return 1


class InvalidVoidReturnFormula:
	extends RefCounted

	func compute_damage(_context: Dictionary) -> void:
		pass


## 普通 Dictionary 输入、返回类型化字典 Dictionary[String, Variant] 的合法鸭子类型公式。
class DuckTypedTypedDictReturnFormula:
	extends RefCounted

	var call_count: int = 0

	func compute_damage(_context: Dictionary) -> Dictionary[String, Variant]:
		call_count += 1
		var out: Dictionary[String, Variant] = {"ok": true, "damage": 5, "is_critical": false}
		return out


## 不兼容候选：输入要求类型化字典 Dictionary[String, Variant] 或 Dictionary[String, int]，
## Godot 4.8 运行时无法以普通 Dictionary 调用，必须在装配/开战前拦截。
class InvalidTypedDictStrVarFormula:
	extends RefCounted

	var call_count: int = 0

	func compute_damage(_context: Dictionary[String, Variant]) -> Dictionary:
		call_count += 1
		return {"ok": true, "damage": 5, "is_critical": false}


class InvalidTypedDictStrIntFormula:
	extends RefCounted

	var call_count: int = 0

	func compute_damage(_context: Dictionary[String, int]) -> Dictionary:
		call_count += 1
		return {"ok": true, "damage": 5, "is_critical": false}


## 签名合法但运行期返回畸形值的候选，验证仍保留运行期安全检查。
class RuntimeMalformedReturnFormula:
	extends RefCounted

	func compute_damage(_context: Dictionary):
		return "not_a_dictionary"


## 自定义结算策略：逃跑时不扣除本场消耗道具，其余沿用默认规则。
class KeepItemsOnFleePolicy:
	extends BattleSettlementPolicy

	func _apply_to_staging(result: BattleResult, staging: WorldState, action_catalog: ActionCatalog) -> Error:
		if result.outcome == BattleResult.Outcome.FLED:
			return _apply_party_hp(result, staging)
		return super._apply_to_staging(result, staging, action_catalog)


## 自定义战败结算策略：仅覆写 _apply_to_staging 即可在 DEFEATED 时记录战败旗标并扣 5 金币。
class CustomDefeatPenaltyPolicy:
	extends BattleSettlementPolicy

	func _apply_to_staging(result: BattleResult, staging: WorldState, action_catalog: ActionCatalog) -> Error:
		if result.outcome == BattleResult.Outcome.DEFEATED:
			var f_err := staging.set_flag("lost_once", true)
			if f_err != OK:
				return f_err
			if staging.get_item_count(gold_item_id) >= 5:
				return staging.remove_item(gold_item_id, 5)
			return OK
		return super._apply_to_staging(result, staging, action_catalog)


## 先调 super 再追加战败标记的自定义子类：验证即使先调了默认逻辑，写入 staging 仍会执行单次提交。
class SuperThenDefeatFlagPolicy:
	extends BattleSettlementPolicy

	func _apply_to_staging(result: BattleResult, staging: WorldState, action_catalog: ActionCatalog) -> Error:
		var err := super._apply_to_staging(result, staging, action_catalog)
		if err != OK:
			return err
		if result.outcome == BattleResult.Outcome.DEFEATED:
			return staging.set_flag("defeated_after_super", true)
		return OK


## 批量导入检查点不会发出逐项变更信号。自定义处罚仍应按最终暂存数据结算。
class CheckpointDefeatPolicy:
	extends BattleSettlementPolicy

	func _apply_to_staging(result: BattleResult, staging: WorldState, action_catalog: ActionCatalog) -> Error:
		if result.outcome != BattleResult.Outcome.DEFEATED:
			return super._apply_to_staging(result, staging, action_catalog)
		var data := staging.export_dict()
		data["inventory"][gold_item_id] -= 5
		return staging.import_dict(data)


## 用于统计永久提交次数的 WorldState 替身。
class CountingWorldState:
	extends WorldState

	var commit_count: int = 0

	func commit_from_staging(staging: WorldState) -> Error:
		commit_count += 1
		return super.commit_from_staging(staging)


## 异常自定义会话：正常结束后 build_result 返回 null，用于验证结算失败安全收口不崩溃。
class NullResultSession:
	extends BattleSession

	func force_finish() -> void:
		_finish_with_outcome(BattleResult.Outcome.VICTORY)

	func build_result() -> BattleResult:
		return null


## 异常自定义会话：build_result 返回含自引用环字典的非法 BattleResult，用于验证收口克隆不爆栈。
class CyclicResultSession:
	extends BattleSession

	var _cyclic_ref: Dictionary = {}

	func force_finish() -> void:
		_finish_with_outcome(BattleResult.Outcome.VICTORY)

	func build_result() -> BattleResult:
		var res := BattleResult.create("enc:cyclic_res", BattleResult.Outcome.VICTORY)
		_cyclic_ref.clear()
		_cyclic_ref["self"] = _cyclic_ref
		res.metadata = _cyclic_ref
		res.party_hp = {"hero": _cyclic_ref}
		res.consumed_items = {"item:candy": _cyclic_ref}
		res.story_actions.append({"action": "set_flag", "params": {}, "extra": _cyclic_ref})
		return res

	func cleanup_cycle() -> void:
		_cyclic_ref.clear()


var _stage: Node2D = null
var _battle_container: Node2D = null
var _host: EngineHost = null
var _world: WorldState = null
var _catalog: ActionCatalog = null
var _focus: FocusStackService = null
var _lifecycle: AppLifecycleService = null
var _input: InputActionService = null
var _audio: AudioService = null
var _runner: BattleRunner = null


func before_each() -> void:
	_stage = Node2D.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(_stage)
	_battle_container = Node2D.new()
	_host = EngineHost.new()
	_world = WorldState.new()
	_catalog = ActionCatalog.new()
	assert_error_code(_catalog.register_builtin_actions(), OK)
	_catalog.seal()

	_focus = FocusStackService.new()
	_lifecycle = AppLifecycleService.new()
	_input = InputActionService.new()
	_audio = AudioService.new()
	_runner = BattleRunner.new()

	for n in [_host, _battle_container, _focus, _lifecycle, _input, _audio, _runner]:
		_stage.add_child(n)
	_input.bind_services(_focus, _lifecycle)

	var hero := CharacterRecord.create("hero", "旅人", 20, 20)
	hero.stats["atk"] = 10
	hero.stats["def"] = 2
	assert_error_code(_world.upsert_character(hero), OK)
	assert_error_code(_world.set_party_order(PackedStringArray(["hero"])), OK)
	assert_error_code(_world.add_item("item:candy", 3), OK)
	assert_error_code(_world.add_item("currency:gold", 15), OK)


func after_each() -> void:
	if is_instance_valid(_stage):
		_stage.free()
	_stage = null
	_battle_container = null
	_host = null
	_world = null
	_catalog = null
	_focus = null
	_lifecycle = null
	_input = null
	_audio = null
	_runner = null


func _make_stream() -> AudioStreamGenerator:
	var s := AudioStreamGenerator.new()
	s.buffer_length = 0.5
	return s


func _make_slime_enemy(id: String, max_hp: int = 10, atk: int = 4, spare_threshold: int = 1) -> Dictionary:
	return {
		"id": id,
		"display_name": id,
		"max_hp": max_hp,
		"hp": max_hp,
		"atk": atk,
		"def": 0,
		"exp_reward": 12,
		"gold_reward": 8,
		"can_spare": false,
		"spare_threshold": spare_threshold,
		"pattern_id": "rain",
		"acts": [
			{"id": "compliment", "label": "夸奖", "spare_delta": 1, "response": "史莱姆开心地点了点头。"},
		],
		"dialogue_lines": ["咕噜噜！"],
	}


func _fill_world_state_to_headroom(world: WorldState, headroom: int) -> void:
	var target_nodes := WorldState.MAX_TOTAL_JSON_NODES - headroom
	var sec_idx := 0
	while world.get_total_json_nodes() < target_nodes:
		var remain := target_nodes - world.get_total_json_nodes()
		if remain >= 3:
			var arr_len := mini(remain - 2, 1000)
			var chunk: Array = []
			chunk.resize(arr_len)
			chunk.fill(0)
			assert_error_code(world.set_custom_section("pad_%d" % sec_idx, {"a": chunk}), OK)
			sec_idx += 1
		else:
			assert_error_code(world.set_flag("pad_flag_%d" % sec_idx, 1), OK)
			sec_idx += 1


func test_default_bullet_turn_multi_enemy_loop_input_dodge_invuln_and_victory_settlement() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	# 无外部 ImplementationSet 时内置默认弹幕战斗、默认伤害公式与默认结算策略可直接独立工作
	assert_error_code(
		_runner.configure(_battle_container, _world, _input, _focus, _lifecycle, _catalog, _audio),
		OK
	)

	# 战前探索 BGM 播放至 12.5 秒，验证战斗 BGM 自动压栈及战后恢复
	var field_stream := _make_stream()
	var battle_stream := _make_stream()
	assert_error_code(_audio.play_bgm(&"field_theme", field_stream), OK)
	_audio.advance_bgm_clock(12.5)
	var pre_battle_pos := _audio.get_bgm_position_sec()

	var req := BattleRequest.create("enc:twin_slimes", [
		_make_slime_enemy("slime_a", 10, 6),
		_make_slime_enemy("slime_b", 10, 6),
	])
	req.item_effects = {"item:candy": {"heal_hp": 10}}
	req.reward_actions = [{"action": "set_flag", "params": {"flag": "twin_slimes_cleared", "value": true}}]
	req.bgm_id = &"battle_theme"
	req.bgm_stream = battle_stream

	var started_log: Array[String] = []
	var finished_log: Array[BattleResult] = []
	_runner.battle_started.connect(func(eid: String, _mid: StringName) -> void: started_log.append(eid))
	_runner.battle_finished.connect(func(res: BattleResult) -> void: finished_log.append(res))

	assert_error_code(_runner.start_battle(req), OK)
	assert_eq(started_log, ["enc:twin_slimes"])
	assert_true(_runner.is_battle_active())
	assert_eq(_focus.get_active_context(), BattleRunner.BATTLE_FOCUS_CONTEXT, "开战后应压入 battle 焦点上下文")
	assert_eq(_audio.get_current_bgm_id(), &"battle_theme", "开战后应压栈探索 BGM 并切换战斗 BGM")
	assert_eq(_battle_container.get_child_count(), 1)

	# 装配截止时机（ADR-0007）：已使用默认路径开战后禁止再绑定候选清单，且重复开战返回 ERR_BUSY
	var late_mode_set := ImplementationSet.new(BulletTurnBattleSession.new())
	var late_dmg_set := ImplementationSet.new(DamageFormulaPolicy.new())
	var late_pol_set := ImplementationSet.new(BattleSettlementPolicy.new())
	assert_error_code(_host.start([late_mode_set, late_dmg_set, late_pol_set]), OK)
	assert_error_code(_runner.bind_battle_mode_set(late_mode_set), ERR_ALREADY_IN_USE)
	assert_error_code(_runner.bind_damage_formula_set(late_dmg_set), ERR_ALREADY_IN_USE)
	assert_error_code(_runner.bind_settlement_policy_set(late_pol_set), ERR_ALREADY_IN_USE)
	assert_error_code(_runner.start_battle(req), ERR_BUSY)

	var session := _runner.get_active_session() as BulletTurnBattleSession
	assert_true(session != null)
	assert_eq(session.get_phase(), BulletTurnBattleSession.Phase.PLAYER_MENU)

	# 1. 通过统一 InputActionService 确认菜单：选择默认 FIGHT -> 首个敌人 slime_a（atk=10 -> 10 伤害秒杀）
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
	assert_true(session.is_in_submenu())
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
	var enemies_snap := session.get_enemies_snapshot()
	assert_true(bool(enemies_snap[0]["defeated"]), "slime_a 应已被 FIGHT 击败")
	assert_false(bool(enemies_snap[1]["defeated"]), "slime_b 仍存活，战斗应进入敌人对白阶段")
	assert_eq(session.get_phase(), BulletTurnBattleSession.Phase.ENEMY_DIALOGUE)
	assert_eq(String(session.get_current_dialogue()["speaker_id"]), "slime_b")

	# 2. 按 confirm 推进对白进入实时弹幕阶段（BULLET_PHASE）
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
	assert_eq(session.get_phase(), BulletTurnBattleSession.Phase.BULLET_PHASE)
	assert_true(session.get_active_bullet_count() >= 1)

	# 3. 实时心魂躲避：推动虚拟摇杆向右下移动并验证严格限制在弹幕框内
	_input.set_virtual_move_vector(Vector2(1.0, 1.0))
	for _i in range(20):
		_runner.step_physics(0.05)
	_input.set_virtual_move_vector(Vector2.ZERO)
	var soul_pos := session.get_soul_position()
	var box := session.get_arena_rect()
	assert_true(soul_pos.x > 0.0 and soul_pos.y > 0.0, "虚拟摇杆应实时驱动心魂移动")
	assert_true(soul_pos.x <= box.end.x and soul_pos.y <= box.end.y, "心魂坐标必须限制在弹幕框内")

	# 4. 受击与无敌帧验证：同一位置注入两枚确定性弹幕，仅扣一次血（atk=6, def=2 -> 6 - 1 = 5 伤害）
	assert_error_code(session.spawn_custom_bullet(soul_pos, Vector2.ZERO, 6), OK)
	assert_error_code(session.spawn_custom_bullet(soul_pos, Vector2.ZERO, 6), OK)
	_runner.step_physics(0.016)
	var party_after_hit := session.get_party_snapshot()
	assert_eq(party_after_hit[0].hp, 15, "碰撞弹幕应按默认公式扣除 5 点 HP，且无敌帧阻止同帧二次扣血")
	assert_true(session.get_invulnerability_remaining() > 0.0)
	assert_eq(_world.get_character("hero").hp, 20, "战斗进行中绝不得提前修改权威 WorldState 角色 HP")

	# 5. 推进至弹幕阶段结束进入回合清理并返回 PLAYER_MENU
	for _i in range(25):
		_runner.step_physics(0.05)
	assert_eq(session.get_phase(), BulletTurnBattleSession.Phase.PLAYER_MENU)
	assert_eq(session.get_active_bullet_count(), 0, "回合清理阶段必须清空全部残留弹幕")
	assert_eq(session.get_turns_elapsed(), 1)

	# 6. 使用背包道具回血（ITEM -> item:candy）：只改本地副本，权威背包在战中保持 3 个不变
	assert_error_code(session.submit_player_action(BulletTurnBattleSession.Command.ITEM, 0, "item:candy"), OK)
	assert_eq(session.get_party_snapshot()[0].hp, 20, "使用糖果后本场 HP 应回复至上限 20")
	assert_eq(int(session.get_inventory_snapshot().get("item:candy", 0)), 2)
	assert_eq(_world.get_item_count("item:candy"), 3, "战斗中使用道具在结算前不得提前扣除权威背包")

	# 推进对白与第 2 轮弹幕回到菜单，随后击败 slime_b 赢得 VICTORY
	assert_error_code(session.advance_dialogue(), OK)
	for _i in range(40):
		_runner.step_physics(0.05)
	assert_eq(session.get_phase(), BulletTurnBattleSession.Phase.PLAYER_MENU)
	assert_error_code(session.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 1), OK)
	assert_true(_runner.poll_completion())
	assert_false(_runner.poll_completion(), "已完成结算后重复调用 poll_completion 必须幂等返回 false")

	# 7. 验证 VICTORY 统一结算结果、清理与恢复
	assert_false(_runner.is_battle_active())
	assert_eq(finished_log.size(), 1)
	assert_eq(finished_log[0].outcome, BattleResult.Outcome.VICTORY)
	assert_eq(finished_log[0].xp_gained, 24)
	assert_eq(finished_log[0].gold_gained, 16)
	assert_eq(_world.get_character("hero").hp, 20)
	assert_eq(_world.get_character("hero").xp, 24, "VICTORY 应将经验累加至队伍成员")
	assert_eq(_world.get_item_count("item:candy"), 2, "VICTORY 应扣除本场消耗的 1 个糖果")
	assert_eq(_world.get_item_count("currency:gold"), 31, "VICTORY 应发放 16 金币至 currency:gold（15 + 16）")
	assert_eq(_world.get_flag("twin_slimes_cleared", false), true, "VICTORY 应执行白名单剧情动作")
	assert_eq(_focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT, "战后必须归还焦点至默认上下文")
	assert_eq(_audio.get_current_bgm_id(), &"field_theme", "战后必须恢复压栈的探索 BGM")
	assert_true(absf(_audio.get_bgm_position_sec() - pre_battle_pos) < 0.05, "战后探索 BGM 应按压栈秒数恢复")
	await tree.process_frame
	assert_eq(_battle_container.get_child_count(), 0, "战后必须回收临时战斗 arena")


func test_spared_fled_defeated_and_cancelled_settlement_semantics_with_background_pause() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	assert_error_code(
		_runner.configure(_battle_container, _world, _input, _focus, _lifecycle, _catalog, _audio),
		OK
	)

	var finished_outcomes: Array[int] = []
	var cancelled_ids: Array[String] = []
	_runner.battle_finished.connect(func(res: BattleResult) -> void: finished_outcomes.append(int(res.outcome)))
	_runner.battle_cancelled.connect(func(eid: String) -> void: cancelled_ids.append(eid))

	# 1. SPARED + 后台暂停冻结弹幕 + 上层菜单焦点遮挡
	var spare_req := BattleRequest.create("enc:friendly", [_make_slime_enemy("slime_p", 12, 8, 1)])
	spare_req.item_effects = {"item:candy": {"heal_hp": 10}}
	spare_req.reward_actions = [{"action": "set_flag", "params": {"flag": "befriended_slime", "value": true}}]
	assert_error_code(_runner.start_battle(spare_req), OK)
	var s1 := _runner.get_active_session() as BulletTurnBattleSession
	assert_error_code(s1.submit_player_action(BulletTurnBattleSession.Command.ACT, 0, "compliment"), OK)
	assert_true(bool(s1.get_enemies_snapshot()[0]["can_spare"]))
	assert_error_code(s1.advance_dialogue(), OK)
	assert_eq(s1.get_phase(), BulletTurnBattleSession.Phase.BULLET_PHASE)

	# 注入一颗紧贴心魂的弹幕，切后台后再步进多帧，验证后台期间冻结计时与碰撞绝不扣血
	var soul_before_bg := s1.get_soul_position()
	assert_error_code(s1.spawn_custom_bullet(soul_before_bg, Vector2.ZERO, 10), OK)
	_lifecycle.handle_os_notification(MainLoop.NOTIFICATION_APPLICATION_PAUSED)
	_input.set_virtual_move_vector(Vector2.LEFT)
	for _i in range(10):
		_runner.step_physics(0.1)
	assert_eq(s1.get_party_snapshot()[0].hp, 20, "切后台期间弹幕不得继续判定扣血")
	assert_eq(s1.get_soul_position(), soul_before_bg, "切后台期间心魂不得漂移")
	assert_eq(s1.get_phase(), BulletTurnBattleSession.Phase.BULLET_PHASE, "切后台期间弹幕阶段计时应暂停")

	# 恢复前台但压入上层菜单焦点，同样屏蔽战斗输入与步进
	_lifecycle.handle_os_notification(MainLoop.NOTIFICATION_APPLICATION_RESUMED)
	_lifecycle.handle_os_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
	var menu_owner := Node.new()
	_stage.add_child(menu_owner)
	var menu_tok := _focus.push_context(&"menu", menu_owner)
	for _i in range(5):
		_runner.step_physics(0.1)
	assert_eq(s1.get_party_snapshot()[0].hp, 20, "上层菜单得焦时弹幕不得继续判定扣血")
	assert_error_code(_focus.pop_token(menu_tok), OK)
	menu_owner.free()

	# 恢复战斗焦点后步进完成弹幕并饶恕敌人 -> SPARED（发金币与剧情动作，不发击杀经验）
	for _i in range(40):
		_runner.step_physics(0.05)
	assert_eq(s1.get_phase(), BulletTurnBattleSession.Phase.PLAYER_MENU)
	assert_error_code(s1.submit_player_action(BulletTurnBattleSession.Command.MERCY, 0, "spare"), OK)
	assert_true(_runner.poll_completion())
	assert_eq(finished_outcomes[0], int(BattleResult.Outcome.SPARED))
	assert_eq(_world.get_character("hero").xp, 0, "饶恕结局不应发放击杀经验")
	assert_eq(_world.get_item_count("currency:gold"), 23, "饶恕结局应发放金币（15 + 8）")
	assert_eq(_world.get_flag("befriended_slime", false), true)

	# 2. FLED：allow_flee=false 被拒绝；allow_flee=true 逃跑提交 HP 与消耗道具但不发奖励
	var no_flee_req := BattleRequest.create("enc:boss", [_make_slime_enemy("boss", 20, 4)])
	no_flee_req.allow_flee = false
	assert_error_code(_runner.start_battle(no_flee_req), OK)
	assert_error_code((_runner.get_active_session() as BulletTurnBattleSession).submit_player_action(BulletTurnBattleSession.Command.MERCY, -1, "flee"), ERR_UNAUTHORIZED)
	assert_error_code(_runner.cancel_battle(), OK)
	assert_eq(cancelled_ids, ["enc:boss"])

	var flee_req := BattleRequest.create("enc:wild", [_make_slime_enemy("wild", 20, 6)])
	flee_req.item_effects = {"item:candy": {"heal_hp": 5}}
	flee_req.reward_actions = [{"action": "set_flag", "params": {"flag": "should_not_set_on_flee", "value": true}}]
	assert_error_code(_runner.start_battle(flee_req), OK)
	var s2 := _runner.get_active_session() as BulletTurnBattleSession
	assert_error_code(s2.submit_player_action(BulletTurnBattleSession.Command.ITEM, 0, "item:candy"), OK)
	assert_error_code(s2.advance_dialogue(), OK)
	for _i in range(40):
		_runner.step_physics(0.05)
	assert_error_code(s2.submit_player_action(BulletTurnBattleSession.Command.MERCY, -1, "flee"), OK)
	assert_true(_runner.poll_completion())
	assert_eq(finished_outcomes[1], int(BattleResult.Outcome.FLED))
	assert_eq(_world.get_item_count("item:candy"), 2, "默认逃跑规则应扣除本场已消耗的药水")
	assert_eq(_world.get_item_count("currency:gold"), 23, "逃跑不得发放金币奖励")
	assert_eq(_world.get_flag("should_not_set_on_flee", false), false, "逃跑不得执行胜利剧情动作")

	# 3. DEFEATED：场内喝药后再战败，默认不覆写主世界状态（药水与 HP 均不变）
	var hp_before_defeat := _world.get_character("hero").hp
	var candy_before_defeat := _world.get_item_count("item:candy")
	var defeat_req := BattleRequest.create("enc:lethal", [_make_slime_enemy("lethal", 30, 50)])
	defeat_req.item_effects = {"item:candy": {"heal_hp": 10}}
	assert_error_code(_runner.start_battle(defeat_req), OK)
	var s3 := _runner.get_active_session() as BulletTurnBattleSession
	assert_error_code(s3.submit_player_action(BulletTurnBattleSession.Command.ITEM, 0, "item:candy"), OK)
	assert_error_code(s3.advance_dialogue(), OK)
	assert_error_code(s3.spawn_custom_bullet(s3.get_soul_position(), Vector2.ZERO, 50), OK)
	_runner.step_physics(0.016)
	assert_false(_runner.is_battle_active(), "致命受击后 step_physics 应自动触发收口并结束战斗")
	assert_eq(finished_outcomes[2], int(BattleResult.Outcome.DEFEATED))
	assert_eq(_world.get_character("hero").hp, hp_before_defeat, "默认战败不得自动覆写主世界 HP")
	assert_eq(_world.get_item_count("item:candy"), candy_before_defeat, "默认战败不得扣除主世界背包药水")

	# 4. CANCELLED：场内喝药后中断取消，权威 WorldState 零改动
	assert_error_code(_runner.start_battle(defeat_req), OK)
	var s4 := _runner.get_active_session() as BulletTurnBattleSession
	assert_error_code(s4.submit_player_action(BulletTurnBattleSession.Command.ITEM, 0, "item:candy"), OK)
	assert_error_code(_runner.cancel_battle(), OK)
	assert_eq(_world.get_item_count("item:candy"), candy_before_defeat, "提交前取消战斗绝不得扣除药水")
	assert_eq(_world.get_character("hero").hp, hp_before_defeat)
	assert_eq(_focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT)
	await tree.process_frame
	assert_eq(_battle_container.get_child_count(), 0)


func test_per_encounter_mode_switch_minimal_duel_custom_damage_formula_and_custom_policy() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var bullet_mode := BulletTurnBattleSession.new()
	var duel_mode := MinimalDuelBattleSession.new()
	var mode_set := ImplementationSet.new(bullet_mode)
	assert_error_code(mode_set.add(&"duel", duel_mode), OK)

	var default_dmg := DamageFormulaPolicy.new()
	var double_dmg := DuckTypedDoubleDamageFormula.new()
	var dmg_set := ImplementationSet.new(default_dmg)
	assert_error_code(dmg_set.add(&"double_crit", double_dmg), OK)

	var default_pol := BattleSettlementPolicy.new()
	var keep_flee_pol := KeepItemsOnFleePolicy.new()
	var pol_set := ImplementationSet.new(default_pol)
	assert_error_code(pol_set.add(&"keep_flee_items", keep_flee_pol), OK)

	assert_error_code(_host.start([mode_set, dmg_set, pol_set]), OK)
	assert_error_code(
		_runner.configure(_battle_container, _world, _input, _focus, _lifecycle, _catalog, _audio),
		OK
	)
	assert_error_code(_runner.bind_battle_mode_set(mode_set), OK)
	assert_error_code(_runner.bind_damage_formula_set(dmg_set), OK)
	assert_error_code(_runner.bind_settlement_policy_set(pol_set), OK)

	# 点名不存在的战斗模式 / 伤害公式 / 结算策略必须失败并保留状态
	assert_error_code(_runner.start_battle(BattleRequest.create("enc:bad1", [_make_slime_enemy("e1")], &"missing")), ERR_DOES_NOT_EXIST)
	assert_error_code(_runner.start_battle(BattleRequest.create("enc:bad2", [_make_slime_enemy("e1")], &"", &"missing")), ERR_DOES_NOT_EXIST)
	assert_error_code(_runner.start_battle(BattleRequest.create("enc:bad3", [_make_slime_enemy("e1")], &"", &"", &"missing")), ERR_DOES_NOT_EXIST)
	assert_false(_runner.is_battle_active())

	# 遭遇 1：选用最小回合对决（&"duel"）+ 鸭子类型自定义双倍伤害公式（&"double_crit"）
	var duel_req := BattleRequest.create("enc:duel_knight", [_make_slime_enemy("knight", 20, 4, 1)], &"duel", &"double_crit")
	assert_error_code(_runner.start_battle(duel_req), OK)
	assert_eq(_runner.get_active_mode_id(), &"duel")
	var duel_sess := _runner.get_active_session() as MinimalDuelBattleSession
	assert_true(duel_sess != null)

	# 防御姿态（guard）：敌人反击按自定义公式减半（4 点）且解锁饶恕，随后用 strike 造成 20 点双倍伤害击破
	assert_error_code(duel_sess.submit_duel_action(&"guard", 0), OK)
	assert_eq(duel_sess.get_party_snapshot()[0].hp, 16, "防御姿态反击应应用自定义公式减伤")
	assert_true(bool(duel_sess.get_enemies_snapshot()[0]["can_spare"]))
	assert_error_code(duel_sess.submit_duel_action(&"strike", 0), OK)
	assert_true(_runner.poll_completion())
	assert_true(double_dmg.call_count >= 2, "应调用鸭子类型自定义伤害公式")
	assert_eq(_world.get_character("hero").hp, 16)
	assert_eq(_world.get_character("hero").xp, 12)
	assert_eq(_world.get_item_count("currency:gold"), 23)

	# 遭遇 2：同一协调器切回默认弹幕战斗 + 自定义逃跑保道具策略（&"keep_flee_items"）
	var req2 := BattleRequest.create("enc:keep_flee", [_make_slime_enemy("goblin", 15, 2)], &"", &"", &"keep_flee_items")
	req2.item_effects = {"item:candy": {"heal_hp": 4}}
	assert_error_code(_runner.start_battle(req2), OK)
	assert_true(_runner.get_active_session() is BulletTurnBattleSession)
	var b_sess := _runner.get_active_session() as BulletTurnBattleSession
	assert_error_code(b_sess.submit_player_action(BulletTurnBattleSession.Command.ITEM, 0, "item:candy"), OK)
	assert_error_code(b_sess.advance_dialogue(), OK)
	for _i in range(40):
		_runner.step_physics(0.05)
	assert_error_code(b_sess.submit_player_action(BulletTurnBattleSession.Command.MERCY, -1, "flee"), OK)
	assert_true(_runner.poll_completion())
	assert_eq(_world.get_character("hero").hp, 20, "自定义逃跑策略应保留回血后的 HP")
	assert_eq(_world.get_item_count("item:candy"), 3, "自定义逃跑策略应保留本场糖果不扣除")
	await tree.process_frame
	assert_eq(_battle_container.get_child_count(), 0)


func test_settlement_failure_rollback_single_settlement_reentrancy_temp_detach_and_predelete_cleanup() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	assert_error_code(
		_runner.configure(_battle_container, _world, _input, _focus, _lifecycle, _catalog, _audio),
		OK
	)

	var failed_events: Array[Error] = []
	var finished_events: Array[BattleResult] = []
	_runner.battle_settlement_failed.connect(func(_res: BattleResult, err: Error) -> void: failed_events.append(err))
	_runner.battle_finished.connect(func(res: BattleResult) -> void: finished_events.append(res))

	# 1. 结算失败原子回滚：包含未在 ActionCatalog 公布的动作 -> 权威 WorldState 零变动，发 battle_settlement_failed
	var bad_act_req := BattleRequest.create("enc:bad_action", [_make_slime_enemy("s_bad", 5, 2)])
	bad_act_req.reward_actions = [{"action": "nonexistent_action", "params": {}}]
	assert_error_code(_runner.start_battle(bad_act_req), OK)
	assert_error_code((_runner.get_active_session() as BulletTurnBattleSession).submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK)
	assert_true(_runner.poll_completion())
	assert_eq(failed_events.size(), 1)
	assert_error_code(failed_events[0], ERR_DOES_NOT_EXIST)
	assert_eq(finished_events.size(), 0)
	assert_eq(_world.get_character("hero").xp, 0, "结算失败时经验不得部分写入权威状态")
	assert_eq(_world.get_item_count("currency:gold"), 15, "结算失败时金币不得部分写入权威状态")
	assert_eq(_focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT)

	# 2. 节点预算超限（ERR_OUT_OF_MEMORY）时提交前原子回滚
	var oom_world := WorldState.new()
	var oom_hero := CharacterRecord.create("hero", "旅人", 20, 20)
	oom_hero.stats["atk"] = 10
	assert_error_code(oom_world.upsert_character(oom_hero), OK)
	assert_error_code(oom_world.set_party_order(PackedStringArray(["hero"])), OK)
	_fill_world_state_to_headroom(oom_world, 0)
	var oom_runner := BattleRunner.new()
	_stage.add_child(oom_runner)
	var oom_failed: Array[Error] = []
	oom_runner.battle_settlement_failed.connect(func(_r: BattleResult, err: Error) -> void: oom_failed.append(err))
	assert_error_code(oom_runner.configure(_battle_container, oom_world, _input, _focus, _lifecycle, _catalog, _audio), OK)
	var oom_req := BattleRequest.create("enc:oom", [_make_slime_enemy("s_oom", 5, 2)])
	assert_error_code(oom_runner.start_battle(oom_req), OK)
	assert_error_code((oom_runner.get_active_session() as BulletTurnBattleSession).submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK)
	assert_true(oom_runner.poll_completion())
	assert_eq(oom_failed, [ERR_OUT_OF_MEMORY], "WorldState 预算超限时结算必须原子回滚并报告 ERR_OUT_OF_MEMORY")
	assert_eq(oom_world.get_character("hero").xp, 0)
	assert_eq(oom_world.get_item_count("currency:gold"), 0)
	assert_eq(_focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT)
	oom_runner.free()

	# 3. 提交后单次幂等与回调重入保护（ADR-0007）：WorldState 通知回调中尝试重入结算/取消/离树，绝不二次结算或回滚
	var reentry_poll := [true]
	var reentry_cancel := [OK]
	var reentry_start := [OK]
	var ok_req := BattleRequest.create("enc:idempotent", [_make_slime_enemy("s_once", 5, 2)])
	var on_inv_reenter := func(item_id: String, _cnt: int) -> void:
		if item_id == "currency:gold":
			reentry_poll[0] = _runner.poll_completion()
			reentry_cancel[0] = _runner.cancel_battle()
			reentry_start[0] = _runner.start_battle(ok_req)
			_stage.remove_child(_runner)
	_world.inventory_changed.connect(on_inv_reenter, CONNECT_ONE_SHOT)
	assert_error_code(_runner.start_battle(ok_req), OK)
	assert_error_code((_runner.get_active_session() as BulletTurnBattleSession).submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK)
	assert_true(_runner.poll_completion())
	assert_false(reentry_poll[0], "提交回调期间重入 poll_completion 必须返回 false")
	assert_error_code(reentry_cancel[0] as Error, ERR_BUSY, "提交回调期间重入 cancel_battle 必须返回 ERR_BUSY")
	assert_error_code(reentry_start[0] as Error, ERR_BUSY, "提交回调期间重入 start_battle 必须返回 ERR_BUSY")
	assert_eq(_world.get_item_count("currency:gold"), 23, "已提交的金币奖励只生效一次且绝不回滚")
	assert_eq(_world.get_character("hero").xp, 12, "已提交的经验奖励只生效一次")
	assert_eq(_focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT, "即使提交回调令协调器离树，焦点仍必须归还")
	assert_eq(finished_events.size(), 0, "提交回调令协调器离树后应跳过 battle_finished 信号")
	_stage.add_child(_runner)
	assert_false(_runner.is_battle_active())

	# 4. 临时离树重挂保留进行中战斗，永久销毁（NOTIFICATION_PREDELETE）清理 arena/焦点并保留外部已切走的新 BGM
	var field_stream := _make_stream()
	var battle_stream := _make_stream()
	var title_stream := _make_stream()
	assert_error_code(_audio.play_bgm(&"field_theme", field_stream), OK)

	var detach_req := BattleRequest.create("enc:lifecycle", [_make_slime_enemy("s_life", 20, 4)])
	detach_req.item_effects = {"item:candy": {"heal_hp": 5}}
	detach_req.bgm_id = &"battle_theme"
	detach_req.bgm_stream = battle_stream
	assert_error_code(_runner.start_battle(detach_req), OK)
	assert_eq(_audio.get_current_bgm_id(), &"battle_theme")

	# 临时离树重挂：保留战斗会话与 arena，重挂后可继续操作
	_stage.remove_child(_runner)
	assert_false(_runner.can_accept_battle_control())
	assert_true(_runner.is_battle_active())
	assert_eq(_battle_container.get_child_count(), 1)
	_stage.add_child(_runner)
	assert_true(_runner.can_accept_battle_control())

	# 永久销毁未提交战斗：先在战中喝一瓶糖果，然后直接 queue_free() 并在同帧切标题 BGM
	var candy_before_free := _world.get_item_count("item:candy")
	assert_error_code((_runner.get_active_session() as BulletTurnBattleSession).submit_player_action(BulletTurnBattleSession.Command.ITEM, 0, "item:candy"), OK)
	var live_arena := _runner.get_active_session().get_arena_root()
	_runner.queue_free()
	assert_error_code(_audio.play_bgm(&"title_theme", title_stream), OK)
	await tree.process_frame
	await tree.process_frame
	assert_false(is_instance_valid(_runner))
	assert_false(is_instance_valid(live_arena), "协调器永久销毁后必须回收战斗 arena")
	assert_eq(_battle_container.get_child_count(), 0)
	assert_eq(_focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT, "协调器永久销毁后必须归还战斗焦点")
	assert_eq(_world.get_item_count("item:candy"), candy_before_free, "永久销毁未提交战斗绝不得扣除权威背包药水")
	assert_eq(_audio.get_current_bgm_id(), &"title_theme", "同帧移交新 BGM 后旧战斗协调器销毁不得覆写新 BGM")


func test_r1_hardening_item_filter_float_clamp_defeated_hook_sync_free_and_external_arena_guards() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	assert_error_code(_world.add_item("key:temple_door", 1), OK)

	# 1. P1-1：ITEM 菜单必须按 item_effects 过滤，金币与关键道具绝不被误消耗
	assert_error_code(
		_runner.configure(_battle_container, _world, _input, _focus, _lifecycle, _catalog, _audio),
		OK
	)
	var filter_req := BattleRequest.create("enc:item_filter", [_make_slime_enemy("slime_f", 20, 4)])
	filter_req.item_effects = {"item:candy": {"heal_hp": 10}}
	assert_error_code(_runner.start_battle(filter_req), OK)
	var b_sess := _runner.get_active_session() as BulletTurnBattleSession
	assert_error_code(
		b_sess.submit_player_action(BulletTurnBattleSession.Command.ITEM, 0, "currency:gold"),
		ERR_UNAVAILABLE,
		"未登记在 item_effects 的金币必须拒绝作为战斗消耗品使用"
	)
	assert_error_code(
		b_sess.submit_player_action(BulletTurnBattleSession.Command.ITEM, 0, "key:temple_door"),
		ERR_UNAVAILABLE,
		"未登记在 item_effects 的任务关键道具必须拒绝作为战斗消耗品使用"
	)
	# 通过 L2 统一输入向右两次选 ITEM -> confirm 打开子菜单 -> confirm 选中唯一可用消耗品 item:candy
	for _step in range(2):
		_input.set_action_pressed(InputActionService.ACTION_MOVE_RIGHT, true)
		_input.set_action_pressed(InputActionService.ACTION_MOVE_RIGHT, false)
	assert_eq(b_sess.get_selected_command(), BulletTurnBattleSession.Command.ITEM)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
	assert_true(b_sess.is_in_submenu())
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
	var inv_snap := b_sess.get_inventory_snapshot()
	assert_eq(int(inv_snap.get("currency:gold", 0)), 15, "ITEM 菜单确认不得误消耗金币")
	assert_eq(int(inv_snap.get("key:temple_door", 0)), 1, "ITEM 菜单确认不得误消耗关键道具")
	assert_eq(int(inv_snap.get("item:candy", 0)), 2, "ITEM 菜单应精确消耗登记在 item_effects 的糖果")
	assert_error_code(_runner.cancel_battle(), OK)

	# 2. P1-2：大有限浮点伤害公式与 CharacterRecord 高属性钳位不溢出绕回
	var formula := DamageFormulaPolicy.new()
	var big_res := formula.compute_damage({"atk": 1e20, "def": 0.0, "multiplier": 1.0})
	assert_true(bool(big_res["ok"]))
	assert_eq(int(big_res["damage"]), DamageFormulaPolicy.MAX_DAMAGE_VALUE, "大有限浮点伤害应安全钳位至上限而非溢出归零")
	var inf_pos := formula.compute_damage({"atk": 1e308, "def": 0.0, "multiplier": 10.0})
	assert_true(bool(inf_pos["ok"]))
	assert_eq(int(inf_pos["damage"]), DamageFormulaPolicy.MAX_DAMAGE_VALUE, "正无穷中间值应安全钳位至伤害上限")
	var inf_neg := formula.compute_damage({"atk": 0.0, "def": 1e308, "multiplier": 10.0, "min_damage": 3})
	assert_true(bool(inf_neg["ok"]))
	assert_eq(int(inf_neg["damage"]), 3, "负无穷中间值应安全落回最小伤害下限")

	var mega_hero := _world.get_character("hero")
	mega_hero.stats["atk"] = 1e20
	mega_hero.stats["def"] = 1e20
	var mega_req := BattleRequest.create("enc:mega_stats", [_make_slime_enemy("titan", 500, 10)])
	mega_req.party = [mega_hero]
	assert_error_code(_runner.start_battle(mega_req), OK)
	var mega_sess := _runner.get_active_session() as BulletTurnBattleSession
	assert_error_code(mega_sess.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK, "高浮点 atk 属性不得导致攻击失败")
	assert_true(mega_sess.is_finished())
	assert_error_code(_runner.cancel_battle(), OK)

	# 3. P2-4：BattleRequest.item_effects 嵌套自引用环与 NaN 校验拒绝且 clone 安全终止
	var bad_eff_req := BattleRequest.create("enc:bad_eff", [_make_slime_enemy("s1", 10, 2)])
	var cyclic_dict: Dictionary = {"heal_hp": 5}
	cyclic_dict["self"] = cyclic_dict
	bad_eff_req.item_effects = {"item:candy": cyclic_dict}
	assert_false(bad_eff_req.is_valid(), "含自引用环的 item_effects 必须被 is_valid 拒绝")
	var bad_clone := bad_eff_req.clone()
	assert_false(bad_clone.is_valid(), "含自引用环的 clone 必须安全终止并标记无效")
	cyclic_dict.clear()
	var nan_eff_req := BattleRequest.create("enc:nan_eff", [_make_slime_enemy("s1", 10, 2)])
	nan_eff_req.item_effects = {"item:candy": {"heal_hp": 5, "extra": NAN}}
	assert_false(nan_eff_req.is_valid(), "含 NAN 的 item_effects 必须被拒绝")
	assert_error_code(_runner.start_battle(nan_eff_req), ERR_INVALID_PARAMETER)

	# 4. P2-1：临时离树期间 poll_completion / step_physics 冻结不提前提交、不吞信号，重挂后正常收口
	var detach_fin: Array[BattleResult] = []
	var on_detach_fin := func(res: BattleResult) -> void: detach_fin.append(res)
	_runner.battle_finished.connect(on_detach_fin)
	var freeze_req := BattleRequest.create("enc:detach_freeze", [_make_slime_enemy("s_frz", 5, 2)])
	assert_error_code(_runner.start_battle(freeze_req), OK)
	var frz_sess := _runner.get_active_session() as BulletTurnBattleSession
	assert_error_code(frz_sess.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK)
	assert_true(frz_sess.is_finished())
	_stage.remove_child(_runner)
	assert_false(_runner.poll_completion(), "临时离树期间 poll_completion 不得提前提交结算")
	_runner.step_physics(0.05)
	assert_eq(_world.get_character("hero").xp, 0, "临时离树期间权威 WorldState 必须保持未提交")
	assert_eq(detach_fin.size(), 0)
	_stage.add_child(_runner)
	assert_true(_runner.poll_completion(), "重挂入树后应正常完成统一结算")
	assert_eq(_world.get_character("hero").xp, 12)
	assert_eq(detach_fin.size(), 1, "重挂入树结算后应正常发出 battle_finished 信号")
	_runner.battle_finished.disconnect(on_detach_fin)

	# 5. P1-4：外部释放/排删受管 arena 或 _battle_container 后安全取消、归还焦点与 BGM 并支持重配
	var field_stream := _make_stream()
	var battle_stream := _make_stream()
	assert_error_code(_audio.play_bgm(&"field_theme", field_stream), OK)
	var arena_req := BattleRequest.create("enc:arena_free", [_make_slime_enemy("s_af", 20, 4)])
	arena_req.bgm_id = &"battle_theme"
	arena_req.bgm_stream = battle_stream
	assert_error_code(_runner.start_battle(arena_req), OK)
	var live_arena := _runner.get_active_session().get_arena_root()
	assert_true(live_arena != null)
	live_arena.free()
	assert_false(_runner.can_accept_battle_control(), "受管 arena 被外部释放后必须立即拒绝控制")
	_runner.step_physics(0.05)
	assert_false(_runner.is_battle_active(), "受管 arena 外部失效后 step_physics 应安全取消未提交战斗")
	assert_eq(_focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT)
	assert_eq(_audio.get_current_bgm_id(), &"field_theme")

	# 外部销毁整个 _battle_container 后，configure(new_container) 可静默清理失效战斗并恢复使用
	var temp_container := Node2D.new()
	_stage.add_child(temp_container)
	assert_error_code(_runner.configure(temp_container, _world, _input, _focus, _lifecycle, _catalog, _audio), OK)
	assert_error_code(_runner.start_battle(arena_req), OK)
	temp_container.free()
	assert_false(_runner.can_accept_battle_control())
	assert_error_code(_runner.configure(_battle_container, _world, _input, _focus, _lifecycle, _catalog, _audio), OK, "容器外部销毁后应允许重新 configure 恢复")
	assert_false(_runner.is_battle_active())
	assert_eq(_focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT)
	assert_eq(_audio.get_current_bgm_id(), &"field_theme")

	# 6. P1-3 & P2-3：自定义 DEFEATED 结算子类覆写 _apply_to_staging 生效，且自定义会话 build_result()==null 安全报错不崩溃
	var ext_runner := BattleRunner.new()
	_stage.add_child(ext_runner)
	var ext_host := EngineHost.new()
	_stage.add_child(ext_host)
	var null_mode := NullResultSession.new()
	var mode_set := ImplementationSet.new(BulletTurnBattleSession.new())
	assert_error_code(mode_set.add(&"null_res", null_mode), OK)
	var pol_set := ImplementationSet.new(BattleSettlementPolicy.new())
	assert_error_code(pol_set.add(&"defeat_penalty", CustomDefeatPenaltyPolicy.new()), OK)
	assert_error_code(ext_host.start([mode_set, pol_set]), OK)
	assert_error_code(ext_runner.configure(_battle_container, _world, _input, _focus, _lifecycle, _catalog, _audio), OK)
	assert_error_code(ext_runner.bind_battle_mode_set(mode_set), OK)
	assert_error_code(ext_runner.bind_settlement_policy_set(pol_set), OK)

	var gold_before_defeat := _world.get_item_count("currency:gold")
	var defeat_pen_req := BattleRequest.create("enc:defeat_pen", [_make_slime_enemy("boss_d", 30, 50)], &"", &"", &"defeat_penalty")
	assert_error_code(ext_runner.start_battle(defeat_pen_req), OK)
	var dp_sess := ext_runner.get_active_session() as BulletTurnBattleSession
	assert_error_code(dp_sess.submit_player_action(BulletTurnBattleSession.Command.ACT, 0, "compliment"), OK)
	assert_error_code(dp_sess.advance_dialogue(), OK)
	assert_error_code(dp_sess.spawn_custom_bullet(dp_sess.get_soul_position(), Vector2.ZERO, 50), OK)
	ext_runner.step_physics(0.016)
	assert_false(ext_runner.is_battle_active())
	assert_eq(_world.get_flag("lost_once", false), true, "子类覆写 _apply_to_staging 的 DEFEATED 规则必须真正生效")
	assert_eq(_world.get_item_count("currency:gold"), gold_before_defeat - 5, "子类自定义战败扣金币必须生效")

	var null_fail_errs: Array[Error] = []
	ext_runner.battle_settlement_failed.connect(func(_r: BattleResult, err: Error) -> void: null_fail_errs.append(err))
	var null_req := BattleRequest.create("enc:null_res", [_make_slime_enemy("s_n", 10, 2)], &"null_res")
	assert_error_code(ext_runner.start_battle(null_req), OK)
	null_mode.force_finish()
	assert_true(ext_runner.poll_completion())
	assert_eq(null_fail_errs, [ERR_INVALID_PARAMETER], "build_result 返回 null 时必须安全发射 battle_settlement_failed 而不崩溃")
	assert_eq(_focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT)
	ext_runner.free()
	ext_host.free()

	# 7. P0-1：信号回调内排删（queue_free）BattleRunner 时无报错且仍完整归还焦点与托管 BGM，并跳过失效后信号
	assert_error_code(_audio.play_bgm(&"field_theme", field_stream), OK)
	var sync_free_runner := BattleRunner.new()
	_stage.add_child(sync_free_runner)
	assert_error_code(sync_free_runner.configure(_battle_container, _world, _input, _focus, _lifecycle, _catalog, _audio), OK)
	var sf_fin: Array[BattleResult] = []
	sync_free_runner.battle_finished.connect(func(res: BattleResult) -> void: sf_fin.append(res))
	var sf_req := BattleRequest.create("enc:sync_free_settle", [_make_slime_enemy("s_sf", 5, 2)])
	sf_req.bgm_id = &"battle_theme"
	sf_req.bgm_stream = battle_stream
	assert_error_code(sync_free_runner.start_battle(sf_req), OK)
	var on_gold_free := func(item_id: String, _cnt: int) -> void:
		if item_id == "currency:gold" and is_instance_valid(sync_free_runner):
			sync_free_runner.queue_free()
	_world.inventory_changed.connect(on_gold_free, CONNECT_ONE_SHOT)
	assert_error_code((sync_free_runner.get_active_session() as BulletTurnBattleSession).submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK)
	assert_true(sync_free_runner.poll_completion())
	assert_true(sync_free_runner.is_queued_for_deletion())
	assert_eq(sf_fin.size(), 0, "结算回调内排删协调器后应跳过 battle_finished 信号")
	assert_eq(_focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT, "结算回调内排删协调器后仍必须归还焦点")
	assert_eq(_audio.get_current_bgm_id(), &"field_theme", "结算回调内排删协调器后仍必须恢复探索 BGM")

	# start_battle 期间在 bgm_changed 回调内排删 BattleRunner
	var start_free_runner := BattleRunner.new()
	_stage.add_child(start_free_runner)
	assert_error_code(start_free_runner.configure(_battle_container, _world, _input, _focus, _lifecycle, _catalog, _audio), OK)
	var on_bgm_free := func(track_id: StringName, _pos: float) -> void:
		if track_id == &"battle_theme" and is_instance_valid(start_free_runner):
			start_free_runner.queue_free()
	_audio.bgm_changed.connect(on_bgm_free, CONNECT_ONE_SHOT)
	assert_error_code(start_free_runner.start_battle(sf_req), ERR_UNAVAILABLE)
	assert_true(start_free_runner.is_queued_for_deletion())
	assert_eq(_focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT, "开战回调内排删协调器后必须回滚焦点")
	assert_eq(_audio.get_current_bgm_id(), &"field_theme", "开战回调内排删协调器后必须回滚 BGM")

	# cancel_battle 期间在 bgm_changed 回调内排删 BattleRunner
	var cancel_free_runner := BattleRunner.new()
	_stage.add_child(cancel_free_runner)
	assert_error_code(cancel_free_runner.configure(_battle_container, _world, _input, _focus, _lifecycle, _catalog, _audio), OK)
	var cf_cancelled: Array[String] = []
	cancel_free_runner.battle_cancelled.connect(func(eid: String) -> void: cf_cancelled.append(eid))
	assert_error_code(cancel_free_runner.start_battle(sf_req), OK)
	var on_cancel_bgm_free := func(track_id: StringName, _pos: float) -> void:
		if track_id == &"field_theme" and is_instance_valid(cancel_free_runner):
			cancel_free_runner.queue_free()
	_audio.bgm_changed.connect(on_cancel_bgm_free, CONNECT_ONE_SHOT)
	assert_error_code(cancel_free_runner.cancel_battle(), OK)
	assert_true(cancel_free_runner.is_queued_for_deletion())
	assert_eq(cf_cancelled.size(), 0, "取消回调内排删协调器后应跳过 battle_cancelled 信号")
	assert_eq(_focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT, "取消回调内排删协调器后仍必须归还焦点")
	await tree.process_frame
	assert_false(is_instance_valid(sync_free_runner))
	assert_false(is_instance_valid(start_free_runner))
	assert_false(is_instance_valid(cancel_free_runner))

	# 8. P2-2：必填服务失效后 start_battle 必须返回 ERR_UNCONFIGURED，绝不开僵尸战
	var dead_focus := FocusStackService.new()
	_stage.add_child(dead_focus)
	var req_svc_runner := BattleRunner.new()
	_stage.add_child(req_svc_runner)
	assert_error_code(req_svc_runner.configure(_battle_container, _world, _input, dead_focus, _lifecycle, _catalog, _audio), OK)
	dead_focus.free()
	assert_error_code(
		req_svc_runner.start_battle(BattleRequest.create("enc:dead_focus", [_make_slime_enemy("s_df", 10, 2)])),
		ERR_UNCONFIGURED,
		"必填 FocusStackService 释放后必须返回 ERR_UNCONFIGURED"
	)
	assert_false(req_svc_runner.is_battle_active())
	req_svc_runner.free()

	# 9. R2 发现 1 & 发现 2：超 4096 项大容量合法背包保真、12 层合法 item_effects 保真、动作额外键拒绝、自环 BattleResult 安全收口不爆栈
	var big_world := WorldState.new()
	var big_hero := CharacterRecord.create("hero", "旅人", 20, 20)
	assert_error_code(big_world.upsert_character(big_hero), OK)
	assert_error_code(big_world.set_party_order(PackedStringArray(["hero"])), OK)
	assert_error_code(big_world.add_item("item:candy", 3), OK)
	var bulk_ok := true
	for idx in range(4200):
		if big_world.add_item("item:bulk_%d" % idx, 1) != OK:
			bulk_ok = false
			break
	assert_true(bulk_ok, "应成功向 WorldState 写入 4200 种合法背包物品")
	var big_runner := BattleRunner.new()
	_stage.add_child(big_runner)
	assert_error_code(big_runner.configure(_battle_container, big_world, _input, _focus, _lifecycle, _catalog, _audio), OK)
	var deep_meta: Dictionary = {"leaf": 1}
	for _depth in range(10):
		deep_meta = {"nested": deep_meta}
	var big_req := BattleRequest.create("enc:big_inv", [_make_slime_enemy("s_big", 10, 2)])
	big_req.item_effects = {"item:candy": {"heal_hp": 5, "meta": deep_meta}}
	assert_true(big_req.is_valid(), "达到 MAX_JSON_DEPTH=12 边界的合法嵌套 item_effects 应通过 is_valid")
	assert_true(big_req.clone().is_valid(), "clone 后达到 MAX_JSON_DEPTH=12 边界的 item_effects 应保持有效")
	assert_error_code(big_runner.start_battle(big_req), OK, "大容量合法 WorldState 背包与最大合法深度 item_effects 应正常开战")
	var big_inv := big_runner.get_active_session().get_inventory_snapshot()
	assert_eq(big_inv.size(), 4201, "超过 4096 项的合法背包入战不得被静默清空")
	assert_eq(int(big_inv.get("item:candy", 0)), 3)
	assert_error_code(big_runner.cancel_battle(), OK)
	big_runner.free()

	# 动作字典包含额外自引用环键或额外 NaN 键必须拒绝且 clone 不爆栈
	var bad_act_req := BattleRequest.create("enc:bad_act_extra", [_make_slime_enemy("s_ba", 10, 2)])
	var act_cycle: Dictionary = {"action": "set_flag", "params": {"flag": "x", "value": true}}
	act_cycle["self"] = act_cycle
	bad_act_req.reward_actions.append(act_cycle)
	assert_false(bad_act_req.is_valid(), "带额外自环键的动作字典必须被 is_valid 拒绝")
	assert_false(bad_act_req.clone().is_valid(), "带额外自环键的动作字典 clone 必须安全终止并标记无效")
	act_cycle.clear()

	# 自定义会话返回含自引用环的非法 BattleResult 时安全触发 battle_settlement_failed 而不栈溢出
	var cyc_runner := BattleRunner.new()
	_stage.add_child(cyc_runner)
	var cyc_host := EngineHost.new()
	_stage.add_child(cyc_host)
	var cyc_mode := CyclicResultSession.new()
	var cyc_set := ImplementationSet.new(BulletTurnBattleSession.new())
	assert_error_code(cyc_set.add(&"cyclic_res", cyc_mode), OK)
	assert_error_code(cyc_host.start([cyc_set]), OK)
	assert_error_code(cyc_runner.configure(_battle_container, _world, _input, _focus, _lifecycle, _catalog, _audio), OK)
	assert_error_code(cyc_runner.bind_battle_mode_set(cyc_set), OK)
	var cyc_fail_errs: Array[Error] = []
	var cyc_fail_valid: Array[bool] = []
	cyc_runner.battle_settlement_failed.connect(func(r: BattleResult, err: Error) -> void:
		cyc_fail_errs.append(err)
		cyc_fail_valid.append(r != null and r.is_valid())
	)
	assert_error_code(cyc_runner.start_battle(BattleRequest.create("enc:cyc", [_make_slime_enemy("s_c", 10, 2)], &"cyclic_res")), OK)
	cyc_mode.force_finish()
	assert_true(cyc_runner.poll_completion())
	assert_eq(cyc_fail_errs, [ERR_INVALID_PARAMETER], "含自引用环的非法 BattleResult 必须安全走 battle_settlement_failed 不爆栈")
	assert_eq(cyc_fail_valid, [false], "发出的非法结果副本应标记 is_valid() == false")
	assert_eq(_focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT)
	cyc_mode.cleanup_cycle()
	cyc_runner.free()
	cyc_host.free()

	await tree.process_frame
	assert_eq(_battle_container.get_child_count(), 0)


func _make_touch_ev(index: int, pressed: bool, pos: Vector2) -> InputEventScreenTouch:
	var ev := InputEventScreenTouch.new()
	ev.index = index
	ev.pressed = pressed
	ev.position = pos
	return ev


func _make_drag_ev(index: int, pos: Vector2) -> InputEventScreenDrag:
	var ev := InputEventScreenDrag.new()
	ev.index = index
	ev.position = pos
	return ev


func _make_key_ev(keycode: Key, pressed: bool) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = pressed
	return ev


func test_issue1_pre_commit_arena_or_container_invalidation_cancels_without_settling() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var field_stream := _make_stream()
	var battle_stream := _make_stream()
	assert_error_code(_audio.play_bgm(&"field_theme", field_stream), OK)
	assert_error_code(
		_runner.configure(_battle_container, _world, _input, _focus, _lifecycle, _catalog, _audio),
		OK
	)

	var finished_count := [0]
	var cancelled_ids: Array[String] = []
	_runner.battle_finished.connect(func(_r: BattleResult) -> void: finished_count[0] += 1)
	_runner.battle_cancelled.connect(func(eid: String) -> void: cancelled_ids.append(eid))

	# 路径 A：敌人已死亡产生胜利结果，提交前对 arena 调用 queue_free() -> poll_completion() 必须走中断取消且零改写主世界
	var req_a := BattleRequest.create("enc:inv_poll", [_make_slime_enemy("slime_a", 5, 2)])
	var injured := _world.get_character("hero")
	injured.hp = 10
	assert_error_code(_world.upsert_character(injured), OK)
	req_a.item_effects = {"item:candy": {"heal_hp": 5}}
	req_a.reward_actions = [{"action": "set_flag", "params": {"flag": "should_not_commit_a", "value": true}}]
	req_a.bgm_id = &"battle_theme"
	req_a.bgm_stream = battle_stream
	assert_error_code(_runner.start_battle(req_a), OK)
	var sess_a := _runner.get_active_session() as BulletTurnBattleSession
	assert_error_code(sess_a.submit_player_action(BulletTurnBattleSession.Command.ITEM, 0, "item:candy"), OK)
	assert_error_code(sess_a.advance_dialogue(), OK)
	_runner.step_physics(sess_a.bullet_phase_duration_sec)
	assert_eq(sess_a.get_party_snapshot()[0].hp, 15)
	assert_eq(sess_a.get_inventory_snapshot()["item:candy"], 2)
	assert_error_code(sess_a.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK)
	assert_true(sess_a.is_finished())
	sess_a.get_arena_root().queue_free()
	assert_false(_runner.poll_completion(), "提交前 arena 排删后 poll_completion 不得提交战果")
	assert_false(_runner.is_battle_active())
	assert_eq(finished_count[0], 0)
	assert_eq(cancelled_ids, ["enc:inv_poll"])
	assert_eq(_world.get_character("hero").hp, 10, "中断时不保留本场治疗")
	assert_eq(_world.get_item_count("item:candy"), 3, "中断时不扣除已用的临时道具")
	assert_eq(_world.get_character("hero").xp, 0, "提交前场地失效不得发放经验")
	assert_eq(_world.get_item_count("currency:gold"), 15, "提交前场地失效不得发放金币")
	assert_eq(_world.get_flag("should_not_commit_a", false), false)
	assert_eq(_focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT)
	assert_eq(_audio.get_current_bgm_id(), &"field_theme")
	assert_eq(_audio.get_bgm_stack_depth(), 0)
	await tree.process_frame

	# 路径 B：敌人已死亡，提交前对 arena 调用 queue_free() -> step_physics(0.016) 必须走中断取消
	var req_b := BattleRequest.create("enc:inv_step", [_make_slime_enemy("slime_b", 5, 2)])
	req_b.reward_actions = [{"action": "set_flag", "params": {"flag": "should_not_commit_b", "value": true}}]
	req_b.bgm_id = &"battle_theme"
	req_b.bgm_stream = battle_stream
	assert_error_code(_runner.start_battle(req_b), OK)
	var sess_b := _runner.get_active_session() as BulletTurnBattleSession
	assert_error_code(sess_b.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK)
	assert_true(sess_b.is_finished())
	sess_b.get_arena_root().queue_free()
	_runner.step_physics(0.016)
	assert_false(_runner.is_battle_active())
	assert_eq(finished_count[0], 0)
	assert_eq(cancelled_ids, ["enc:inv_poll", "enc:inv_step"])
	assert_eq(_world.get_character("hero").xp, 0)
	assert_eq(_world.get_item_count("currency:gold"), 15)
	assert_eq(_world.get_flag("should_not_commit_b", false), false)
	assert_eq(_focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT)
	assert_eq(_audio.get_current_bgm_id(), &"field_theme")
	assert_eq(_audio.get_bgm_stack_depth(), 0)
	await tree.process_frame

	# 路径 C：敌人已死亡，提交前将 _battle_container 移出场景树 -> 推进/poll 必须走中断取消，不发放奖励
	var req_c := BattleRequest.create("enc:inv_cont", [_make_slime_enemy("slime_c", 5, 2)])
	req_c.bgm_id = &"battle_theme"
	req_c.bgm_stream = battle_stream
	assert_error_code(_runner.start_battle(req_c), OK)
	var sess_c := _runner.get_active_session() as BulletTurnBattleSession
	assert_error_code(sess_c.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK)
	assert_true(sess_c.is_finished())
	_stage.remove_child(_battle_container)
	_runner.step_physics(0.016)
	assert_false(_runner.is_battle_active())
	assert_eq(finished_count[0], 0)
	assert_eq(cancelled_ids, ["enc:inv_poll", "enc:inv_step", "enc:inv_cont"])
	assert_eq(_world.get_character("hero").xp, 0)
	assert_eq(_world.get_item_count("currency:gold"), 15)
	assert_eq(_focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT)
	assert_eq(_audio.get_current_bgm_id(), &"field_theme")
	assert_eq(_audio.get_bgm_stack_depth(), 0)
	_stage.add_child(_battle_container)
	await tree.process_frame
	assert_eq(_battle_container.get_child_count(), 0)

	# 对照：仅将 BattleRunner 自身临时移出场景树（容器与场地仍在树内）须保持冻结，重挂后正常提交一次
	var req_ok := BattleRequest.create("enc:detach_still_commits", [_make_slime_enemy("slime_ok", 5, 2)])
	assert_error_code(_runner.start_battle(req_ok), OK)
	var sess_ok := _runner.get_active_session() as BulletTurnBattleSession
	assert_error_code(sess_ok.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK)
	_stage.remove_child(_runner)
	assert_false(_runner.poll_completion())
	assert_true(_runner.is_battle_active(), "仅协调器临时离树不应误取消战斗")
	_stage.add_child(_runner)
	assert_true(_runner.poll_completion())
	assert_false(_runner.poll_completion(), "已提交后重复 poll 必须幂等")
	assert_eq(finished_count[0], 1)
	assert_eq(_world.get_character("hero").xp, 12)
	assert_eq(_world.get_item_count("currency:gold"), 23)


func test_issue2_virtual_controls_overlay_navigates_menus_without_double_stepping_or_spam() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var overlay := VirtualControlsOverlay.new()
	_stage.add_child(overlay)
	overlay.bind_input_service(_input)
	overlay.apply_safe_area_layout(Vector2(1280.0, 720.0), Rect2(Vector2.ZERO, Vector2(1280.0, 720.0)))

	assert_error_code(_world.add_item("item:pie", 2), OK)
	assert_error_code(
		_runner.configure(_battle_container, _world, _input, _focus, _lifecycle, _catalog, _audio),
		OK
	)
	var req := BattleRequest.create("enc:touch_menu", [
		_make_slime_enemy("slime_1", 20, 4, 1),
		_make_slime_enemy("slime_2", 20, 4, 1),
	])
	req.item_effects = {
		"item:candy": {"heal_hp": 10},
		"item:pie": {"heal_hp": 20},
	}
	assert_error_code(_runner.start_battle(req), OK)
	var sess := _runner.get_active_session() as BulletTurnBattleSession

	var joy_rect := overlay.get_joystick_global_rect()
	var joy_center := joy_rect.get_center()
	var joy_radius := joy_rect.size.x * 0.5
	var confirm_center := overlay.get_action_button_global_rect(InputActionService.ACTION_CONFIRM).get_center()
	var cancel_center := overlay.get_action_button_global_rect(InputActionService.ACTION_CANCEL).get_center()

	# 1. 复现场景：主菜单将真实虚拟摇杆向右推动至 ~0.9 并保持 12 物理帧 -> 精确切到 ACT（既响应又不连跳）
	assert_eq(sess.get_selected_command(), BulletTurnBattleSession.Command.FIGHT)
	assert_true(overlay.feed_touch_event(_make_touch_ev(0, true, joy_center)))
	assert_true(overlay.feed_touch_event(_make_drag_ev(0, joy_center + Vector2(joy_radius * 0.9, 0.0))))
	for _i in range(12):
		_runner.step_physics(0.016)
	assert_eq(sess.get_selected_command(), BulletTurnBattleSession.Command.ACT, "虚拟摇杆向右推 0.9 保持 12 帧应停在 ACT")
	# 触控抬起回中后再向右推一次 -> 移至 ITEM；直接反推向左 -> 回到 ACT
	assert_true(overlay.feed_touch_event(_make_touch_ev(0, false, joy_center)))
	assert_true(overlay.feed_touch_event(_make_touch_ev(0, true, joy_center)))
	assert_true(overlay.feed_touch_event(_make_drag_ev(0, joy_center + Vector2(joy_radius * 0.9, 0.0))))
	for _i in range(4):
		_runner.step_physics(0.016)
	assert_eq(sess.get_selected_command(), BulletTurnBattleSession.Command.ITEM, "回中后再推右应切到 ITEM")
	assert_true(overlay.feed_touch_event(_make_drag_ev(0, joy_center + Vector2(-joy_radius * 0.9, 0.0))))
	for _i in range(4):
		_runner.step_physics(0.016)
	assert_eq(sess.get_selected_command(), BulletTurnBattleSession.Command.ACT, "直接反推向左应切回 ACT")
	assert_true(overlay.feed_touch_event(_make_touch_ev(0, false, joy_center)))

	# 2. 触屏确认键进入目标选择子菜单，虚拟摇杆向下推 ~0.9 保持 12 物理帧 -> 精确选中第 2 个敌人
	assert_true(overlay.feed_touch_event(_make_touch_ev(1, true, confirm_center)))
	assert_true(overlay.feed_touch_event(_make_touch_ev(1, false, confirm_center)))
	assert_true(sess.is_in_submenu())
	assert_eq(sess.get_submenu_index(), 0)
	assert_true(overlay.feed_touch_event(_make_touch_ev(0, true, joy_center)))
	assert_true(overlay.feed_touch_event(_make_drag_ev(0, joy_center + Vector2(0.0, joy_radius * 0.9))))
	for _i in range(12):
		_runner.step_physics(0.016)
	assert_eq(sess.get_submenu_index(), 1, "虚拟摇杆向下推 0.9 保持 12 帧应停在第 2 个敌人（索引 1）")
	assert_true(overlay.feed_touch_event(_make_touch_ev(0, false, joy_center)))

	# 3. 触屏取消键退出子菜单，切到 ITEM 子菜单用虚拟摇杆选择第 2 个道具（item:pie）
	assert_true(overlay.feed_touch_event(_make_touch_ev(1, true, cancel_center)))
	assert_true(overlay.feed_touch_event(_make_touch_ev(1, false, cancel_center)))
	assert_false(sess.is_in_submenu())

	# 4. 键盘方向键按下并持续按住 12 帧（同时产生 action_pressed 与非零 get_move_vector）-> 仅移动 1 格，绝不双跳
	assert_true(_input.feed_input_event(_make_key_ev(KEY_RIGHT, true)))
	for _i in range(12):
		_runner.step_physics(0.016)
	assert_eq(sess.get_selected_command(), BulletTurnBattleSession.Command.ITEM, "键盘按住右键不得因 action_pressed + 方向向量双路径重复跳格")
	assert_true(_input.feed_input_event(_make_key_ev(KEY_RIGHT, false)))

	# 进入 ITEM 子菜单测试摇杆上下导航
	assert_true(overlay.feed_touch_event(_make_touch_ev(1, true, confirm_center)))
	assert_true(overlay.feed_touch_event(_make_touch_ev(1, false, confirm_center)))
	assert_true(sess.is_in_submenu())
	assert_eq(sess.get_submenu_index(), 0)
	assert_true(overlay.feed_touch_event(_make_touch_ev(0, true, joy_center)))
	assert_true(overlay.feed_touch_event(_make_drag_ev(0, joy_center + Vector2(0.0, joy_radius * 0.9))))
	for _i in range(6):
		_runner.step_physics(0.016)
	assert_eq(sess.get_submenu_index(), 1, "ITEM 子菜单虚拟摇杆应可切换消耗品")
	assert_true(overlay.feed_touch_event(_make_touch_ev(0, false, joy_center)))

	# 5. 上层菜单占焦或切后台时，虚拟摇杆拖动不得导航战斗菜单
	var menu_owner := Node.new()
	_stage.add_child(menu_owner)
	var menu_tok := _focus.push_context(&"menu", menu_owner)
	assert_true(overlay.feed_touch_event(_make_touch_ev(0, true, joy_center)))
	assert_true(overlay.feed_touch_event(_make_drag_ev(0, joy_center + Vector2(0.0, -joy_radius * 0.9))))
	for _i in range(6):
		_runner.step_physics(0.016)
	assert_eq(sess.get_submenu_index(), 1, "上层菜单占用焦点时战斗菜单不得被摇杆导航")
	assert_true(overlay.feed_touch_event(_make_touch_ev(0, false, joy_center)))
	assert_error_code(_focus.pop_token(menu_tok), OK)
	menu_owner.free()

	_lifecycle.handle_os_notification(MainLoop.NOTIFICATION_APPLICATION_PAUSED)
	_input.set_virtual_move_vector(Vector2(0.0, -0.9))
	for _i in range(6):
		_runner.step_physics(0.016)
	assert_eq(sess.get_submenu_index(), 1, "后台暂停时战斗菜单不得被导航")
	_lifecycle.handle_os_notification(MainLoop.NOTIFICATION_APPLICATION_RESUMED)
	_lifecycle.handle_os_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)

	# 6. 触屏确认使用 item:pie -> 触屏确认跳过对白 -> 进入弹幕阶段，同一虚拟摇杆正常连续移动心魂
	assert_true(overlay.feed_touch_event(_make_touch_ev(1, true, confirm_center)))
	assert_true(overlay.feed_touch_event(_make_touch_ev(1, false, confirm_center)))
	assert_eq(sess.get_phase(), BulletTurnBattleSession.Phase.ENEMY_DIALOGUE)
	assert_eq(int(sess.get_inventory_snapshot().get("item:pie", 0)), 1, "应消耗虚拟摇杆选中的第 2 个消耗品 item:pie")
	# 跳过两个敌人的对白进入弹幕阶段
	for _d in range(2):
		assert_true(overlay.feed_touch_event(_make_touch_ev(1, true, confirm_center)))
		assert_true(overlay.feed_touch_event(_make_touch_ev(1, false, confirm_center)))
	assert_eq(sess.get_phase(), BulletTurnBattleSession.Phase.BULLET_PHASE)

	var soul_start := sess.get_soul_position()
	assert_true(overlay.feed_touch_event(_make_touch_ev(0, true, joy_center)))
	assert_true(overlay.feed_touch_event(_make_drag_ev(0, joy_center + Vector2(joy_radius * 0.9, 0.0))))
	for _i in range(10):
		_runner.step_physics(0.05)
	assert_true(sess.get_soul_position().x > soul_start.x + 20.0, "弹幕阶段同一虚拟摇杆必须继续平滑驱动心魂移动")

	# 仍按住摇杆向右直到弹幕结束回到 PLAYER_MENU -> 首帧不得因弹幕残留按住而误切主菜单
	var cmd_before_return := sess.get_selected_command()
	for _i in range(30):
		_runner.step_physics(0.05)
	assert_eq(sess.get_phase(), BulletTurnBattleSession.Phase.PLAYER_MENU)
	assert_eq(sess.get_selected_command(), cmd_before_return, "弹幕结束时仍按住摇杆不应在切回菜单首帧误移光标")
	assert_true(overlay.feed_touch_event(_make_touch_ev(0, false, joy_center)))

	# 7. 斜推时逐次检查光标，防止多次误触后恰好绕回原位。
	var cmd_before_diag := sess.get_selected_command()
	assert_true(overlay.feed_touch_event(_make_touch_ev(0, true, joy_center)))
	assert_true(overlay.feed_touch_event(_make_drag_ev(0, joy_center + Vector2(46.0, 45.0))))
	var expected_after_diag := ((int(cmd_before_diag) + 1) % 4) as BulletTurnBattleSession.Command
	assert_eq(sess.get_selected_command(), expected_after_diag)
	for _j in range(6):
		assert_true(overlay.feed_touch_event(_make_drag_ev(0, joy_center + Vector2(45.0, 46.0))))
		_runner.step_physics(0.016)
		assert_eq(sess.get_selected_command(), expected_after_diag)
		assert_true(overlay.feed_touch_event(_make_drag_ev(0, joy_center + Vector2(46.0, 45.0))))
		_runner.step_physics(0.016)
		assert_eq(sess.get_selected_command(), expected_after_diag, "45° 附近触控抖动不得导致主菜单连跳")
	assert_true(overlay.feed_touch_event(_make_touch_ev(0, false, joy_center)))

	# 从 MERCY 切到 ACT，固定按两次，避免方向输入回退时测试陷入死循环。
	assert_eq(sess.get_selected_command(), BulletTurnBattleSession.Command.MERCY)
	for _step in range(2):
		_input.set_action_pressed(InputActionService.ACTION_MOVE_RIGHT, true)
		_input.set_action_pressed(InputActionService.ACTION_MOVE_RIGHT, false)
	assert_eq(sess.get_selected_command(), BulletTurnBattleSession.Command.ACT)
	assert_true(overlay.feed_touch_event(_make_touch_ev(1, true, confirm_center)))
	assert_true(overlay.feed_touch_event(_make_touch_ev(1, false, confirm_center)))
	assert_true(sess.is_in_submenu())
	assert_eq(sess.get_submenu_index(), 0)
	assert_true(overlay.feed_touch_event(_make_touch_ev(0, true, joy_center)))
	assert_true(overlay.feed_touch_event(_make_drag_ev(0, joy_center + Vector2(45.0, 46.0))))
	assert_eq(sess.get_submenu_index(), 1)
	for _j2 in range(6):
		assert_true(overlay.feed_touch_event(_make_drag_ev(0, joy_center + Vector2(46.0, 45.0))))
		_runner.step_physics(0.016)
		assert_eq(sess.get_submenu_index(), 1)
		assert_true(overlay.feed_touch_event(_make_drag_ev(0, joy_center + Vector2(45.0, 46.0))))
		_runner.step_physics(0.016)
		assert_eq(sess.get_submenu_index(), 1, "45° 附近触控抖动不得导致子菜单连跳")
	assert_true(overlay.feed_touch_event(_make_touch_ev(0, false, joy_center)))
	assert_true(overlay.feed_touch_event(_make_touch_ev(1, true, cancel_center)))
	assert_true(overlay.feed_touch_event(_make_touch_ev(1, false, cancel_center)))
	assert_false(sess.is_in_submenu())

	# 8. 回合切换防旧锁存污染：在 PLAYER_MENU 保持手指 0 推满右（真实锁存 RIGHT）不松手，直接提交 ACT 进弹幕；
	# 弹幕尾帧滑至轻推 (0.30, 0.0) 返回菜单后，顺势滑回满推 (0.90, 0.0) 必须立即前进 1 格
	assert_true(overlay.feed_touch_event(_make_touch_ev(0, true, joy_center)))
	assert_true(overlay.feed_touch_event(_make_drag_ev(0, joy_center + Vector2(joy_radius * 0.90, 0.0))))
	_runner.step_physics(0.016)
	# 不抬起手指 0，直接带锁存 RIGHT 进入对白与弹幕阶段
	assert_error_code(sess.submit_player_action(BulletTurnBattleSession.Command.ACT, 0, "compliment"), OK)
	for _d2 in range(2):
		assert_error_code(sess.advance_dialogue(), OK)
	assert_eq(sess.get_phase(), BulletTurnBattleSession.Phase.BULLET_PHASE)
	# 弹幕期间手指 0 滑至轻推位 (0.30, 0.0) 并持续至弹幕结束回到 PLAYER_MENU
	assert_true(overlay.feed_touch_event(_make_drag_ev(0, joy_center + Vector2(joy_radius * 0.30, 0.0))))
	for _i in range(40):
		_runner.step_physics(0.05)
	assert_eq(sess.get_phase(), BulletTurnBattleSession.Phase.PLAYER_MENU)
	var cmd_after_gentle := sess.get_selected_command()
	assert_true(overlay.feed_touch_event(_make_drag_ev(0, joy_center + Vector2(joy_radius * 0.90, 0.0))))
	_runner.step_physics(0.016)
	var expected_next := ((int(cmd_after_gentle) + 1) % 4) as BulletTurnBattleSession.Command
	assert_eq(sess.get_selected_command(), expected_next, "弹幕尾帧轻推返回菜单后，顺势推满摇杆不得被上回合残留方向吞掉")
	assert_true(overlay.feed_touch_event(_make_touch_ev(0, false, joy_center)))

	assert_error_code(_runner.cancel_battle(), OK)
	overlay.free()
	await tree.process_frame


func test_battle_menu_respects_native_pause_and_gamepad() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var overlay := VirtualControlsOverlay.new()
	_input.process_mode = Node.PROCESS_MODE_ALWAYS
	overlay.process_mode = Node.PROCESS_MODE_ALWAYS
	_stage.add_child(overlay)
	overlay.bind_input_service(_input)
	overlay.apply_safe_area_layout(Vector2(1280, 720), Rect2(0, 0, 1280, 720))
	assert_error_code(_runner.configure(_battle_container, _world, _input, _focus, _lifecycle), OK)
	assert_error_code(_runner.start_battle(BattleRequest.create("enc:pause", [_make_slime_enemy("slime")])), OK)
	var session := _runner.get_active_session() as BulletTurnBattleSession
	var joy := overlay.get_joystick_global_rect()
	var dpad := InputEventJoypadButton.new()
	dpad.button_index = JOY_BUTTON_DPAD_RIGHT

	# 常驻控件能在暂停界面继续收取输入。战斗节点暂停时，信号和手动步进均不能改变选项。
	tree.paused = true
	assert_false(_runner.can_process())
	assert_false(_runner.can_accept_battle_control())
	assert_true(overlay.feed_touch_event(_make_touch_ev(0, true, joy.get_center())))
	assert_true(overlay.feed_touch_event(_make_drag_ev(0, joy.get_center() + Vector2.RIGHT * joy.size.x * 0.45)))
	_runner.step_physics(0.016)
	assert_eq(session.get_selected_command(), BulletTurnBattleSession.Command.FIGHT, "暂停期间虚拟摇杆不得切换选项")
	assert_true(overlay.feed_touch_event(_make_touch_ev(0, false, joy.get_center())))
	dpad.pressed = true
	assert_true(_input.feed_input_event(dpad))
	dpad.pressed = false
	assert_true(_input.feed_input_event(dpad))
	tree.paused = false
	assert_eq(session.get_selected_command(), BulletTurnBattleSession.Command.FIGHT, "暂停期间手柄方向键不得切换选项")

	dpad.pressed = true
	assert_true(_input.feed_input_event(dpad))
	_runner.step_physics(0.016)
	assert_eq(session.get_selected_command(), BulletTurnBattleSession.Command.ACT, "恢复后手柄方向键按一次只移动一格")
	dpad.pressed = false
	assert_true(_input.feed_input_event(dpad))
	assert_error_code(_runner.cancel_battle(), OK)


func test_issue3_bgm_snapshot_token_handoff_prevents_stack_leak_and_preserves_outer_cutscene() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var field_stream := _make_stream()
	var cutscene_stream := _make_stream()
	var battle_stream := _make_stream()
	var title_stream := _make_stream()
	var epilogue_stream := _make_stream()

	# 1. 复现一：连续 20 次「开战 -> 销毁 BattleRunner + 标题接管 BGM」，栈深始终归零，第 17~20 次正常切到战斗 BGM
	assert_error_code(_audio.play_bgm(&"field_theme", field_stream), OK)
	for round_idx in range(20):
		var r := BattleRunner.new()
		_stage.add_child(r)
		assert_error_code(r.configure(_battle_container, _world, _input, _focus, _lifecycle, _catalog, _audio), OK)
		var b_req := BattleRequest.create("enc:bgm_loop_%d" % round_idx, [_make_slime_enemy("s_%d" % round_idx, 10, 2)])
		b_req.bgm_id = &"battle_theme"
		b_req.bgm_stream = battle_stream
		assert_error_code(r.start_battle(b_req), OK)
		assert_eq(_audio.get_current_bgm_id(), &"battle_theme", "第 %d 次进战必须成功切换至战斗音乐" % (round_idx + 1))
		assert_eq(_audio.get_bgm_stack_depth(), 1)
		r.queue_free()
		assert_error_code(_audio.play_bgm(&"title_theme", title_stream, 0.0, 0.0, true), OK)
		await tree.process_frame
		await tree.process_frame
		assert_false(is_instance_valid(r))
		assert_eq(_audio.get_current_bgm_id(), &"title_theme", "外部接管标题音乐不得被销毁中的战斗覆写")
		assert_eq(_audio.get_bgm_stack_depth(), 0, "外部接管音乐后战斗自身快照必须被静默释放，栈深归零")

	# 2. 复现二：地图 -> 剧情压栈切剧情曲 -> 进战压栈切战斗曲 -> 战斗销毁且剧情接管新演出曲 -> 仅剩剧情外层 1 条快照 -> 剧情恢复地图曲
	assert_error_code(_audio.play_bgm(&"field_theme", field_stream), OK)
	assert_error_code(_audio.push_bgm_snapshot(), OK) # 剧情系统保存 field_theme
	assert_error_code(_audio.play_bgm(&"cutscene_theme", cutscene_stream), OK)
	assert_eq(_audio.get_bgm_stack_depth(), 1)

	var c_runner := BattleRunner.new()
	_stage.add_child(c_runner)
	assert_error_code(c_runner.configure(_battle_container, _world, _input, _focus, _lifecycle, _catalog, _audio), OK)
	var c_req := BattleRequest.create("enc:cutscene_battle", [_make_slime_enemy("boss_c", 10, 2)])
	c_req.bgm_id = &"battle_theme"
	c_req.bgm_stream = battle_stream
	assert_error_code(c_runner.start_battle(c_req), OK)
	assert_eq(_audio.get_bgm_stack_depth(), 2)

	var bgm_events: Array[StringName] = []
	var on_bgm_evt := func(tid: StringName, _p: float) -> void: bgm_events.append(tid)
	_audio.bgm_changed.connect(on_bgm_evt)
	c_runner.queue_free()
	assert_error_code(_audio.play_bgm(&"epilogue_theme", epilogue_stream), OK)
	await tree.process_frame
	await tree.process_frame
	_audio.bgm_changed.disconnect(on_bgm_evt)

	assert_eq(bgm_events, [&"epilogue_theme"], "战斗释放快照时绝不得先恢复旧曲再重播造成多余信号")
	assert_eq(_audio.get_current_bgm_id(), &"epilogue_theme")
	assert_eq(_audio.get_bgm_stack_depth(), 1, "销毁后必须仅保留剧情系统的外层快照")
	assert_error_code(_audio.pop_and_restore_bgm(), OK)
	assert_eq(_audio.get_current_bgm_id(), &"field_theme", "剧情系统恢复 BGM 必须回到最初的地图音乐而非剧情曲")
	assert_eq(_audio.get_bgm_stack_depth(), 0)

	# 3. 乱序保护：同帧 queue_free 战斗后，外部立刻又压栈新快照 S2 -> 帧末战斗销毁精准移除 S1，不误删外部 S2
	var ooo_runner := BattleRunner.new()
	_stage.add_child(ooo_runner)
	assert_error_code(ooo_runner.configure(_battle_container, _world, _input, _focus, _lifecycle, _catalog, _audio), OK)
	assert_error_code(ooo_runner.start_battle(c_req), OK)
	assert_eq(_audio.get_bgm_stack_depth(), 1)
	ooo_runner.queue_free()
	assert_error_code(_audio.push_bgm_snapshot(), OK) # 外部在帧末清理前又压入 S2
	assert_error_code(_audio.play_bgm(&"epilogue_theme", epilogue_stream), OK)
	assert_eq(_audio.get_bgm_stack_depth(), 2)
	await tree.process_frame
	await tree.process_frame
	assert_eq(_audio.get_bgm_stack_depth(), 1, "乱序清理必须只移除战斗自身令牌，保留外部新压入的 S2")
	assert_eq(_audio.get_current_bgm_id(), &"epilogue_theme")
	assert_error_code(_audio.pop_and_restore_bgm(), OK)
	assert_eq(_audio.get_bgm_stack_depth(), 0)


func test_defeat_commits_bulk_changes_without_staging_signals() -> void:
	var world := CountingWorldState.new()
	assert_error_code(world.add_item("currency:gold", 10), OK)
	var result := BattleResult.create("enc:checkpoint", BattleResult.Outcome.DEFEATED)
	var settled := CheckpointDefeatPolicy.new().settle(result, world)
	assert_true(settled["ok"])
	assert_true(settled["committed"], "批量导入的战败处罚必须写回")
	assert_eq(world.commit_count, 1)
	assert_eq(world.get_item_count("currency:gold"), 5)


func test_reward_action_removing_container_cancels_before_world_commit() -> void:
	var world := CountingWorldState.new()
	assert_error_code(world.import_dict(_world.export_dict()), OK)
	var actions := ActionCatalog.new()
	var container := _battle_container
	var start_scene := func(staging: WorldState, _params: Dictionary) -> Error:
		container.queue_free()
		return staging.set_flag("next_scene", true)
	assert_error_code(actions.register_action("next_scene", {}, start_scene), OK)
	actions.seal()
	assert_error_code(_runner.configure(container, world, _input, _focus, _lifecycle, actions, _audio), OK)
	assert_error_code(_audio.play_bgm(&"field", _make_stream()), OK)
	var req := BattleRequest.create("enc:cutscene", [_make_slime_enemy("slime", 5)])
	req.reward_actions = [{"action": "next_scene", "params": {}}]
	req.bgm_id = &"battle"
	req.bgm_stream = _make_stream()
	var events: Array[String] = []
	_runner.battle_cancelled.connect(func(_id: String) -> void: events.append("cancelled"))
	_runner.battle_finished.connect(func(_result: BattleResult) -> void: events.append("finished"))
	assert_error_code(_runner.start_battle(req), OK)
	var session := _runner.get_active_session() as BulletTurnBattleSession
	assert_error_code(session.submit_player_action(BulletTurnBattleSession.Command.FIGHT), OK)
	assert_false(_runner.poll_completion(), "剧情动作中场地失效时必须取消结算")
	assert_true(container.is_queued_for_deletion())
	assert_eq(events, ["cancelled"])
	assert_false(_runner.is_battle_active())
	assert_eq(world.commit_count, 0)
	assert_eq(world.export_dict(), _world.export_dict(), "中断后不得保留经验、金币或剧情变化")
	assert_eq(_focus.get_depth(), 0)
	assert_eq(_audio.get_bgm_stack_depth(), 0)
	assert_eq(_audio.get_current_bgm_id(), &"field")
	assert_eq(container.get_child_count(), 0)


func test_issue4_default_defeated_skips_world_commit_while_custom_defeat_commits_once() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var cw := CountingWorldState.new()
	var hero := CharacterRecord.create("hero", "旅人", 20, 20)
	hero.stats["atk"] = 10
	hero.stats["def"] = 0
	assert_error_code(cw.upsert_character(hero), OK)
	assert_error_code(cw.set_party_order(PackedStringArray(["hero"])), OK)
	assert_error_code(cw.add_item("item:candy", 3), OK)
	assert_error_code(cw.add_item("currency:gold", 20), OK)

	# 1. 直接调用默认策略处理 DEFEATED 与 CANCELLED：返回 ok=true, committed=false，永久提交次数为 0
	var default_pol := BattleSettlementPolicy.new()
	var defeat_res := BattleResult.create("enc:defeat_direct", BattleResult.Outcome.DEFEATED)
	defeat_res.party_hp = {"hero": 0}
	defeat_res.consumed_items = {"item:candy": 1}
	var res_def := default_pol.settle(defeat_res, cw, _catalog)
	assert_true(bool(res_def["ok"]))
	assert_false(bool(res_def["committed"]), "默认 DEFEATED 必须返回 committed=false")
	assert_eq(cw.commit_count, 0, "默认 DEFEATED 绝不得调用 commit_from_staging()")

	var cancel_res := BattleResult.create("enc:cancel_direct", BattleResult.Outcome.CANCELLED)
	var res_can := default_pol.settle(cancel_res, cw, _catalog)
	assert_true(bool(res_can["ok"]))
	assert_false(bool(res_can["committed"]))
	assert_eq(cw.commit_count, 0)

	# 未改写 DEFEATED 的子类（KeepItemsOnFleePolicy）同样跳过永久提交
	var flee_pol := KeepItemsOnFleePolicy.new()
	var res_flee_def := flee_pol.settle(defeat_res, cw, _catalog)
	assert_true(bool(res_flee_def["ok"]))
	assert_false(bool(res_flee_def["committed"]))
	assert_eq(cw.commit_count, 0)

	# 2. 真实致命战斗走默认策略：commit_from_staging() 调用次数严格为 0，主世界 HP 与背包原封不动
	var r_def := BattleRunner.new()
	_stage.add_child(r_def)
	assert_error_code(r_def.configure(_battle_container, cw, _input, _focus, _lifecycle, _catalog, _audio), OK)
	var lethal_req := BattleRequest.create("enc:real_defeat", [_make_slime_enemy("reaper", 30, 50)])
	lethal_req.item_effects = {"item:candy": {"heal_hp": 5}}
	assert_error_code(r_def.start_battle(lethal_req), OK)
	var s_def := r_def.get_active_session() as BulletTurnBattleSession
	assert_error_code(s_def.submit_player_action(BulletTurnBattleSession.Command.ITEM, 0, "item:candy"), OK)
	assert_error_code(s_def.advance_dialogue(), OK)
	assert_error_code(s_def.spawn_custom_bullet(s_def.get_soul_position(), Vector2.ZERO, 50), OK)
	r_def.step_physics(0.016)
	assert_false(r_def.is_battle_active())
	assert_eq(cw.commit_count, 0, "真实默认战败不得执行任何一次永久提交")
	assert_eq(cw.get_character("hero").hp, 20)
	assert_eq(cw.get_item_count("item:candy"), 3)
	r_def.free()

	# 3. 自定义战败策略（无论跳过 super 还是先调 super 再改 staging）均只提交一次并正确生效
	var pen_pol := CustomDefeatPenaltyPolicy.new()
	var res_pen := pen_pol.settle(defeat_res, cw, _catalog)
	assert_true(bool(res_pen["ok"]))
	assert_true(bool(res_pen["committed"]), "自定义战败处罚策略必须返回 committed=true")
	assert_eq(cw.commit_count, 1, "自定义战败策略必须精确执行 1 次永久提交")
	assert_eq(cw.get_flag("lost_once", false), true)
	assert_eq(cw.get_item_count("currency:gold"), 15)

	var super_pol := SuperThenDefeatFlagPolicy.new()
	var res_sup := super_pol.settle(defeat_res, cw, _catalog)
	assert_true(bool(res_sup["ok"]))
	assert_true(bool(res_sup["committed"]), "先调 super 再写入 staging 的战败子类必须执行提交")
	assert_eq(cw.commit_count, 2)
	assert_eq(cw.get_flag("defeated_after_super", false), true)

	# 4. 真实战斗接入自定义战败策略与正常胜利均各只提交一次
	var ext_host := EngineHost.new()
	_stage.add_child(ext_host)
	var pol_set := ImplementationSet.new(BattleSettlementPolicy.new())
	assert_error_code(pol_set.add(&"defeat_penalty", CustomDefeatPenaltyPolicy.new()), OK)
	assert_error_code(ext_host.start([pol_set]), OK)
	var r_custom := BattleRunner.new()
	_stage.add_child(r_custom)
	assert_error_code(r_custom.configure(_battle_container, cw, _input, _focus, _lifecycle, _catalog, _audio), OK)
	assert_error_code(r_custom.bind_settlement_policy_set(pol_set), OK)

	var custom_def_req := BattleRequest.create("enc:real_custom_defeat", [_make_slime_enemy("reaper2", 30, 50)], &"", &"", &"defeat_penalty")
	assert_error_code(r_custom.start_battle(custom_def_req), OK)
	var s_cd := r_custom.get_active_session() as BulletTurnBattleSession
	assert_error_code(s_cd.submit_player_action(BulletTurnBattleSession.Command.ACT, 0, "compliment"), OK)
	assert_error_code(s_cd.advance_dialogue(), OK)
	assert_error_code(s_cd.spawn_custom_bullet(s_cd.get_soul_position(), Vector2.ZERO, 50), OK)
	r_custom.step_physics(0.016)
	assert_eq(cw.commit_count, 3, "真实自定义战败战斗应精确执行 1 次永久提交")
	assert_eq(cw.get_item_count("currency:gold"), 10)

	var win_req := BattleRequest.create("enc:real_win", [_make_slime_enemy("win_s", 5, 2)])
	assert_error_code(r_custom.start_battle(win_req), OK)
	assert_error_code((r_custom.get_active_session() as BulletTurnBattleSession).submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK)
	assert_true(r_custom.poll_completion())
	assert_eq(cw.commit_count, 4, "正常胜利应精确执行 1 次永久提交")
	assert_eq(cw.get_character("hero").xp, 12)
	r_custom.free()
	ext_host.free()
	await tree.process_frame


func test_adr0013_presentation_readonly_queries_and_duel_cursor_navigation() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var bullet_mode := BulletTurnBattleSession.new()
	var duel_mode := MinimalDuelBattleSession.new()
	var mode_set := ImplementationSet.new(bullet_mode)
	assert_error_code(mode_set.add(&"duel", duel_mode), OK)
	assert_error_code(_host.start([mode_set]), OK)
	assert_error_code(
		_runner.configure(_battle_container, _world, _input, _focus, _lifecycle, _catalog, _audio),
		OK
	)
	assert_error_code(_runner.bind_battle_mode_set(mode_set), OK)

	# 1. BulletTurnBattleSession 只读查询：is_flee_allowed / get_usable_item_ids / get_submenu_options / get_active_bullet_positions
	var req := BattleRequest.create(
		"enc:query_test",
		[_make_slime_enemy("slime_a", 15, 2), _make_slime_enemy("slime_b", 12, 3)],
		&""
	)
	req.allow_flee = false
	req.item_effects = {
		"item:candy": {"heal_hp": 5},
		"item:alpha": {"heal_hp": 3},
		"item:zero_stock": {"heal_hp": 9},
	}
	assert_error_code(_world.add_item("item:alpha", 2), OK)
	assert_error_code(_world.add_item("item:key_nonbattle", 1), OK)
	assert_error_code(_runner.start_battle(req), OK)
	var b_sess := _runner.get_active_session() as BulletTurnBattleSession
	assert_false(b_sess.is_flee_allowed(), "allow_flee=false 时 is_flee_allowed() 须返回 false")
	var usable := b_sess.get_usable_item_ids()
	assert_eq(usable, PackedStringArray(["item:alpha", "item:candy"]), "可用物品须过滤 0 库存与无战斗效果物品并按字典序返回")

	# FIGHT 子菜单选项与存活敌人一致，且修改返回字典不影响内部状态
	var fight_opts := b_sess.get_submenu_options()
	assert_eq(fight_opts.size(), 2, "FIGHT 子菜单应列出 2 名存活敌人")
	assert_eq(String(fight_opts[0]["id"]), "slime_a")
	assert_eq(int(fight_opts[1]["target_index"]), 1)
	fight_opts[0]["hp"] = 9999
	assert_eq(int(b_sess.get_enemies_snapshot()[0]["hp"]), 15, "修改 get_submenu_options 返回值不得污染内部敌人状态")

	# 切到 ITEM 与 MERCY（allow_flee=false 时 MERCY 仅含 spare）
	_input.set_action_pressed(InputActionService.ACTION_MOVE_RIGHT, true)
	_input.set_action_pressed(InputActionService.ACTION_MOVE_RIGHT, false)
	_input.set_action_pressed(InputActionService.ACTION_MOVE_RIGHT, true)
	_input.set_action_pressed(InputActionService.ACTION_MOVE_RIGHT, false)
	assert_eq(b_sess.get_selected_command(), BulletTurnBattleSession.Command.ITEM)
	var item_opts := b_sess.get_submenu_options()
	assert_eq(item_opts.size(), 2)
	assert_eq(String(item_opts[0]["id"]), "item:alpha")
	assert_eq(int(item_opts[0]["count"]), 2)
	assert_eq(String(item_opts[1]["id"]), "item:candy")

	_input.set_action_pressed(InputActionService.ACTION_MOVE_RIGHT, true)
	_input.set_action_pressed(InputActionService.ACTION_MOVE_RIGHT, false)
	assert_eq(b_sess.get_selected_command(), BulletTurnBattleSession.Command.MERCY)
	var mercy_opts := b_sess.get_submenu_options()
	assert_eq(mercy_opts.size(), 1, "allow_flee=false 时 MERCY 仅提供 spare")
	assert_eq(String(mercy_opts[0]["id"]), "spare")

	# 切回 FIGHT 并进入弹幕阶段验证 get_active_bullet_positions() 与只读隔离
	assert_eq(b_sess.get_active_bullet_positions().size(), 0, "非弹幕阶段活动弹幕坐标数组应为空")
	assert_error_code(b_sess.submit_player_action(BulletTurnBattleSession.Command.ACT, 0, "compliment"), OK)
	assert_error_code(b_sess.advance_dialogue(), OK)
	assert_error_code(b_sess.advance_dialogue(), OK)
	assert_eq(b_sess.get_phase(), BulletTurnBattleSession.Phase.BULLET_PHASE)
	var before_cnt := b_sess.get_active_bullet_positions().size()
	assert_error_code(b_sess.spawn_custom_bullet(Vector2(12.0, -18.0), Vector2(0.0, 20.0), 2), OK)
	var pos_list := b_sess.get_active_bullet_positions()
	assert_eq(pos_list.size(), before_cnt + 1, "注入弹幕后坐标数量应同步增加")
	assert_true(pos_list[pos_list.size() - 1].is_equal_approx(Vector2(12.0, -18.0)), "应返回精确的局部弹幕坐标")
	assert_error_code(_runner.cancel_battle(), OK)
	assert_eq(b_sess.get_submenu_options().size(), 0, "停止战斗后子菜单选项应为空")
	assert_eq(b_sess.get_usable_item_ids().size(), 0, "停止战斗后 get_usable_item_ids 应返回空数组")

	# 2. MinimalDuelBattleSession 内置光标导航（数字键 + 虚拟摇杆滞回 + 去重 + 100% 兼容初始确认即攻击）
	var duel_req := BattleRequest.create("enc:duel_nav", [_make_slime_enemy("warden", 30, 4, 1)], &"duel")
	duel_req.allow_flee = true
	duel_req.item_effects = {"item:candy": {"heal_hp": 6}}
	assert_error_code(_runner.start_battle(duel_req), OK)
	var d_sess := _runner.get_active_session() as MinimalDuelBattleSession
	assert_true(d_sess.is_flee_allowed(), "allow_flee=true 时对决会话 is_flee_allowed() 须为 true")
	assert_eq(d_sess.get_selected_action_index(), 0, "初始光标必须默认指向 0（strike）以 100% 兼容既有契约")
	var d_acts := d_sess.get_duel_actions()
	assert_eq(d_acts.size(), 5, "存在 1 种可用物品且允许逃跑时应列出 strike/guard/item/spare/flee 共 5 项")
	assert_eq(d_acts[0]["action_id"], &"strike")
	assert_eq(d_acts[1]["action_id"], &"guard")
	assert_eq(d_acts[2]["action_id"], &"item")
	assert_eq(d_acts[3]["action_id"], &"spare")
	assert_eq(d_acts[4]["action_id"], &"flee")

	# 键盘右移一次（数字键同时更新 move_vector，必须只移动 1 格而非 2 格！）-> 选中 guard -> 确认执行 guard（仅消耗 1 回合）
	_input.set_action_pressed(InputActionService.ACTION_MOVE_RIGHT, true)
	_runner.step_physics(0.016)
	_input.set_action_pressed(InputActionService.ACTION_MOVE_RIGHT, false)
	assert_eq(d_sess.get_selected_action_index(), 1, "单次右键不得因数字键与方向向量双重触发跳过 guard")
	var hp_before_guard := d_sess.get_party_snapshot()[0].hp
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
	assert_eq(d_sess.get_last_action_log(), "guard", "选中 guard 按确认应只执行 guard 而非默认 strike")
	assert_eq(d_sess.get_turns_elapsed(), 1, "单次确认键最多消耗 1 个回合")
	assert_eq(int(d_sess.get_enemies_snapshot()[0]["hp"]), 30, "执行 guard 不得附带默认 strike 伤害")
	assert_true(bool(d_sess.get_enemies_snapshot()[0]["can_spare"]), "guard 应推进饶恕进度至可饶恕")
	assert_true(d_sess.get_party_snapshot()[0].hp < hp_before_guard, "敌人反击应正常扣血")

	# 虚拟摇杆向右推到 0.9 持续多帧仅步进 1 格至 item -> 回中 -> 按确认使用 item:candy 回血
	_input.set_virtual_move_vector(Vector2(0.9, 0.0))
	for _i in range(6):
		_runner.step_physics(0.016)
	assert_eq(d_sess.get_selected_action_index(), 2, "虚拟摇杆长推仅应步进 1 格至 item")
	_input.set_virtual_move_vector(Vector2.ZERO)
	_runner.step_physics(0.016)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
	assert_eq(d_sess.get_last_action_log(), "item:item:candy", "对决菜单选中 item 按确认应使用对应药草")
	assert_eq(d_sess.get_turns_elapsed(), 2, "使用物品仅消耗 1 回合")

	# 摇杆推右至 spare 并按确认饶恕结束对决并自动统一结算
	_input.set_virtual_move_vector(Vector2(0.9, 0.0))
	_runner.step_physics(0.016)
	_input.set_virtual_move_vector(Vector2.ZERO)
	assert_eq(d_sess.get_selected_action_index(), 3, "应选中 spare")
	assert_true(bool(d_sess.get_duel_actions()[3]["any_can_spare"]), "spare 项应反映当前可饶恕状态")
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
	assert_false(_runner.is_battle_active(), "确认饶恕后 BattleRunner 应自动完成单次统一结算并结束战斗")
	assert_eq(_world.get_item_count("item:candy"), 2, "结算后应同步扣除消耗的 1 个糖果")
	assert_eq(_world.get_item_count("currency:gold"), 23, "饶恕胜利应结算金币奖励")

	# 再次验证：开战后直接按 CANCEL 仍直接逃跑；当焦点被上层菜单占用时虚拟摇杆与确认均不生效
	var duel_req2 := BattleRequest.create("enc:duel_cancel", [_make_slime_enemy("warden2", 30, 4, 1)], &"duel")
	duel_req2.allow_flee = true
	assert_error_code(_runner.start_battle(duel_req2), OK)
	var menu_owner := Node.new()
	_stage.add_child(menu_owner)
	var menu_tok := _focus.push_context(&"menu", menu_owner)
	_input.set_virtual_move_vector(Vector2(0.9, 0.0))
	_runner.step_physics(0.016)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
	assert_eq(d_sess.get_selected_action_index(), 0, "上层菜单占用焦点时虚拟摇杆不得改变对决光标")
	assert_eq(d_sess.get_turns_elapsed(), 0, "上层菜单占用焦点时不得提交对决回合")
	assert_error_code(_focus.pop_token(menu_tok), OK)
	_input.set_action_pressed(InputActionService.ACTION_CANCEL, true)
	_input.set_action_pressed(InputActionService.ACTION_CANCEL, false)
	assert_false(_runner.is_battle_active(), "allow_flee=true 时按 CANCEL 应直接逃跑并结束战斗")

	# 3. 对决边界：allow_flee=false 按 CANCEL 不逃跑、用完最后一件道具光标安全收缩、halt_input 清除摇杆锁存
	var duel_req3 := BattleRequest.create("enc:duel_edge", [_make_slime_enemy("warden3", 30, 4, 1)], &"duel")
	duel_req3.allow_flee = false
	duel_req3.item_effects = {"item:one_shot": {"heal_hp": 4}}
	assert_error_code(_world.add_item("item:one_shot", 1), OK)
	assert_error_code(_runner.start_battle(duel_req3), OK)
	var d_edge := _runner.get_active_session() as MinimalDuelBattleSession
	assert_false(d_edge.is_flee_allowed())
	_input.set_action_pressed(InputActionService.ACTION_CANCEL, true)
	_input.set_action_pressed(InputActionService.ACTION_CANCEL, false)
	assert_true(_runner.is_battle_active(), "allow_flee=false 时按 CANCEL 不得逃跑")
	# 初始 4 项 [strike, guard, item, spare]：先移到末尾 spare(3)，再通过代码消耗最后 1 个物品，光标须安全收缩到新末尾(2)
	_input.set_action_pressed(InputActionService.ACTION_MOVE_LEFT, true)
	_input.set_action_pressed(InputActionService.ACTION_MOVE_LEFT, false)
	assert_eq(d_edge.get_selected_action_index(), 3, "左移回绕应停在末尾 spare(3)")
	assert_error_code(d_edge.submit_duel_action(&"item", 0, "item:one_shot"), OK)
	assert_eq(d_edge.get_duel_actions().size(), 3, "用完最后一件可用道具后动作列表应收敛为 3 项")
	assert_eq(d_edge.get_selected_action_index(), 2, "动作列表缩短后末尾光标必须安全收缩至 2")
	# 摇杆推右触发一次步进后调用 halt_input()，再次推右应能立即步进（证明锁存已清零）
	_input.set_virtual_move_vector(Vector2(0.9, 0.0))
	_runner.step_physics(0.016)
	assert_eq(d_edge.get_selected_action_index(), 0)
	d_edge.halt_input()
	_runner.step_physics(0.016)
	assert_eq(d_edge.get_selected_action_index(), 1, "halt_input 清空摇杆锁存后应可再次步进")
	_input.set_virtual_move_vector(Vector2.ZERO)
	assert_error_code(_runner.cancel_battle(), OK)
	assert_eq(d_edge.get_usable_item_ids().size(), 0)
	await tree.process_frame


func test_bullet_session_select_command_direct_selection_guards_and_input_parity() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	assert_error_code(
		_runner.configure(_battle_container, _world, _input, _focus, _lifecycle, _catalog, _audio),
		OK
	)

	var req := BattleRequest.create("enc:select_cmd", [{
		"id": "slime",
		"display_name": "史莱姆",
		"max_hp": 18,
		"atk": 3,
		"def": 0,
		"dialogue_lines": ["咕噜"],
		"bullet_duration_sec": 1.0,
	}])
	req.item_effects = {"item:candy": {"heal_hp": 5}}
	req.allow_flee = true

	var inactive_sess := BulletTurnBattleSession.new()
	assert_error_code(inactive_sess.select_command(BulletTurnBattleSession.Command.MERCY, true), ERR_UNAVAILABLE, "未启动会话应拒绝 select_command")

	assert_error_code(_runner.start_battle(req), OK)
	var sess := _runner.get_active_session() as BulletTurnBattleSession
	assert_true(sess != null)

	# 1. PLAYER_MENU 下直接切换指令与展开/折叠子菜单，零回合消耗、零结算副作用
	assert_error_code(sess.select_command(BulletTurnBattleSession.Command.MERCY, false), OK)
	assert_eq(sess.get_selected_command(), BulletTurnBattleSession.Command.MERCY)
	assert_false(sess.is_in_submenu(), "open_submenu=false 时仅移动主指令光标不展开子菜单")
	assert_eq(sess.get_turns_elapsed(), 0)
	assert_true(_runner.is_battle_active())

	assert_error_code(sess.select_command(BulletTurnBattleSession.Command.ITEM, true), OK)
	assert_eq(sess.get_selected_command(), BulletTurnBattleSession.Command.ITEM)
	assert_true(sess.is_in_submenu(), "open_submenu=true 应展开对应子菜单")
	assert_eq(sess.get_submenu_index(), 0)
	assert_eq(sess.get_submenu_options().size(), 1)
	assert_eq(sess.get_turns_elapsed(), 0, "仅展开子菜单绝不得消耗回合")
	assert_eq(_world.get_item_count("item:candy"), 3, "仅展开子菜单绝不得消耗道具")

	# 2. 非法枚举值返回 ERR_INVALID_PARAMETER 且保留当前菜单状态
	assert_error_code(sess.select_command(99 as BulletTurnBattleSession.Command, true), ERR_INVALID_PARAMETER)
	assert_eq(sess.get_selected_command(), BulletTurnBattleSession.Command.ITEM)
	assert_true(sess.is_in_submenu())

	# 3. 与既有键盘/统一动作完全兼容：按 CANCEL 退回主菜单、按 RIGHT 切到 MERCY、再 select_command(ACT, true) 重置子菜单光标
	_input.set_action_pressed(InputActionService.ACTION_CANCEL, true)
	_input.set_action_pressed(InputActionService.ACTION_CANCEL, false)
	assert_false(sess.is_in_submenu())
	_input.set_action_pressed(InputActionService.ACTION_MOVE_RIGHT, true)
	_input.set_action_pressed(InputActionService.ACTION_MOVE_RIGHT, false)
	assert_eq(sess.get_selected_command(), BulletTurnBattleSession.Command.MERCY)
	assert_error_code(sess.select_command(BulletTurnBattleSession.Command.ACT, true), OK)
	assert_eq(sess.get_selected_command(), BulletTurnBattleSession.Command.ACT)
	assert_true(sess.is_in_submenu())
	assert_eq(sess.get_submenu_index(), 0)

	# 4. 非 PLAYER_MENU 阶段（ENEMY_DIALOGUE 与 BULLET_PHASE）一律返回 ERR_BUSY
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, true)
	_input.set_action_pressed(InputActionService.ACTION_CONFIRM, false)
	assert_eq(sess.get_phase(), BulletTurnBattleSession.Phase.ENEMY_DIALOGUE)
	assert_error_code(sess.select_command(BulletTurnBattleSession.Command.FIGHT, true), ERR_BUSY, "敌人对白阶段必须拒绝 select_command")
	assert_error_code(sess.advance_dialogue(), OK)
	assert_eq(sess.get_phase(), BulletTurnBattleSession.Phase.BULLET_PHASE)
	assert_error_code(sess.select_command(BulletTurnBattleSession.Command.FIGHT, true), ERR_BUSY, "弹幕躲避阶段必须拒绝 select_command")

	# 5. 战斗结束后返回 ERR_UNAVAILABLE
	assert_error_code(_runner.cancel_battle(), OK)
	assert_error_code(sess.select_command(BulletTurnBattleSession.Command.FIGHT, false), ERR_UNAVAILABLE)
	await tree.process_frame


func test_damage_formula_signature_validation_preserves_flexible_duck_types_and_rejects_incompatible_candidates() -> void:
	var tree := Engine.get_main_loop() as SceneTree

	# 1. 合法候选：默认基类、普通鸭子类型、带额外可选参数、Variant/无返回注解、类型化字典返回、变长参数均须放行
	var opt_formula := DuckTypedOptionalParamFormula.new()
	var typed_ret_formula := DuckTypedTypedDictReturnFormula.new()
	var vararg_formula := DuckTypedVarargFormula.new()
	var bad_typed_sv := InvalidTypedDictStrVarFormula.new()
	var bad_typed_si := InvalidTypedDictStrIntFormula.new()
	assert_true(DamageFormulaPolicy.is_valid_formula(DamageFormulaPolicy.new()))
	assert_true(DamageFormulaPolicy.is_valid_formula(DuckTypedDoubleDamageFormula.new()))
	assert_true(DamageFormulaPolicy.is_valid_formula(opt_formula))
	assert_true(DamageFormulaPolicy.is_valid_formula(DuckTypedVariantUntypedFormula.new()))
	assert_true(DamageFormulaPolicy.is_valid_formula(DuckTypedExplicitVariantReturnFormula.new()))
	assert_true(DamageFormulaPolicy.is_valid_formula(typed_ret_formula), "普通 Dictionary 输入 + Dictionary[String, Variant] 返回必须放行")
	assert_true(DamageFormulaPolicy.is_valid_formula(vararg_formula))
	assert_true(DamageFormulaPolicy.is_valid_formula(RuntimeMalformedReturnFormula.new()), "签名合法的候选留待运行期核验返回值")

	# 2. 不兼容候选：null、无方法、static、0参、双必填参、参数类型不符、类型化字典输入、返回类型不符、-> void 均须提前拒绝
	assert_false(DamageFormulaPolicy.is_valid_formula(null))
	assert_false(DamageFormulaPolicy.is_valid_formula(RefCounted.new()))
	assert_false(DamageFormulaPolicy.is_valid_formula(InvalidStaticFormula.new()))
	assert_false(DamageFormulaPolicy.is_valid_formula(InvalidZeroArgFormula.new()))
	assert_false(DamageFormulaPolicy.is_valid_formula(InvalidTwoRequiredArgsFormula.new()))
	assert_false(DamageFormulaPolicy.is_valid_formula(InvalidArgTypeFormula.new()))
	assert_false(DamageFormulaPolicy.is_valid_formula(bad_typed_sv), "Dictionary[String, Variant] 输入无法接收普通 Dictionary，必须拒绝")
	assert_false(DamageFormulaPolicy.is_valid_formula(bad_typed_si), "Dictionary[String, int] 输入无法接收普通 Dictionary，必须拒绝")
	assert_false(DamageFormulaPolicy.is_valid_formula(InvalidReturnTypeFormula.new()))
	assert_false(DamageFormulaPolicy.is_valid_formula(InvalidVoidReturnFormula.new()))

	# 3a. 真实 GameRuntime.boot() 以不兼容类型化字典输入作为默认候选时必须在启动期失败并完整回滚，不发布半初始化实例
	for bad_default_impl in [InvalidTypedDictStrVarFormula.new(), InvalidTypedDictStrIntFormula.new()]:
		var bad_rt := GameRuntime.new()
		_stage.add_child(bad_rt)
		var bad_cfg := RuntimeBootConfig.new()
		bad_cfg.enable_virtual_controls = false
		bad_cfg.enable_audio = false
		bad_cfg.enable_transition = false
		bad_cfg.enable_camera = false
		bad_cfg.enable_dialogue = false
		bad_cfg.enable_gameplay_flow = false
		bad_cfg.damage_formula_set = ImplementationSet.new(bad_default_impl)
		assert_error_code(bad_rt.boot(bad_cfg), ERR_INVALID_DATA, "不兼容类型化字典默认公式必须使 GameRuntime.boot 失败")
		assert_false(bad_rt.is_booted(), "启动失败后不得发布已启动状态")
		assert_true(bad_rt.battle == null, "启动失败回滚后 battle 引用必须为空")
		assert_eq(bad_rt.get_child_count(), 0, "启动失败回滚后不得残留半初始化子节点")
		bad_rt.free()

	# 3b. BattleRunner 绑定阶段拒绝不兼容默认候选且不锁死候选集合，修正后可重新绑定成功
	var bad_default_set := ImplementationSet.new(InvalidTwoRequiredArgsFormula.new())
	var bad_typed_default_set := ImplementationSet.new(InvalidTypedDictStrVarFormula.new())
	var good_set := ImplementationSet.new(DamageFormulaPolicy.new())
	assert_error_code(good_set.add(&"opt_bonus", opt_formula), OK)
	assert_error_code(good_set.add(&"typed_ret_ok", typed_ret_formula), OK)
	assert_error_code(good_set.add(&"variant_ok", DuckTypedVariantUntypedFormula.new()), OK)
	assert_error_code(good_set.add(&"vararg_ok", vararg_formula), OK)
	assert_error_code(good_set.add(&"bad_static", InvalidStaticFormula.new()), OK)
	assert_error_code(good_set.add(&"bad_type", InvalidArgTypeFormula.new()), OK)
	assert_error_code(good_set.add(&"bad_typed_sv", bad_typed_sv), OK)
	assert_error_code(good_set.add(&"bad_typed_si", bad_typed_si), OK)
	assert_error_code(good_set.add(&"bad_void", InvalidVoidReturnFormula.new()), OK)
	assert_error_code(good_set.add(&"malformed_rt", RuntimeMalformedReturnFormula.new()), OK)
	assert_error_code(_host.start([bad_default_set, bad_typed_default_set, good_set]), OK)

	assert_error_code(_runner.bind_damage_formula_set(bad_default_set), ERR_INVALID_DATA, "默认候选签名不兼容时绑定必须失败")
	assert_error_code(_runner.bind_damage_formula_set(bad_typed_default_set), ERR_INVALID_DATA, "类型化字典输入作为默认候选时绑定必须失败")
	assert_error_code(_runner.bind_damage_formula_set(good_set), OK, "前一次绑定失败不得锁死集合，合法清单应可重试成功")
	assert_error_code(
		_runner.configure(_battle_container, _world, _input, _focus, _lifecycle, _catalog, _audio),
		OK
	)

	# 4. 选择阶段在产生焦点/BGM/场地/世界状态副作用前拒绝不兼容具名候选（含两类类型化字典输入）
	var field_stream := _make_stream()
	var battle_stream := _make_stream()
	assert_error_code(_audio.play_bgm(&"field_sig", field_stream), OK)

	var xp_before_reject := _world.get_character("hero").xp
	var gold_before_reject := _world.get_item_count("currency:gold")
	for bad_id in [&"bad_static", &"bad_type", &"bad_typed_sv", &"bad_typed_si", &"bad_void"]:
		var bad_req := BattleRequest.create("enc:bad_sig", [_make_slime_enemy("s_bad", 15, 3)], &"", bad_id)
		bad_req.bgm_id = &"battle_sig"
		bad_req.bgm_stream = battle_stream
		bad_req.reward_actions = [{"action": "set_flag", "params": {"flag": "must_not_commit", "value": true}}]
		assert_error_code(_runner.start_battle(bad_req), ERR_INVALID_DATA, "不兼容具名公式 %s 必须被开战拒绝" % String(bad_id))
		assert_false(_runner.is_battle_active())
		assert_eq(_focus.get_active_context(), FocusStackService.DEFAULT_CONTEXT, "拒绝不兼容公式后焦点栈必须无副作用")
		assert_eq(_audio.get_current_bgm_id(), &"field_sig", "拒绝不兼容公式后探索音乐必须原样保留")
		assert_eq(_battle_container.get_child_count(), 0, "拒绝不兼容公式后战斗容器不得挂载场地")
		assert_eq(_world.get_character("hero").xp, xp_before_reject, "拒绝不兼容公式后不得结算经验")
		assert_eq(_world.get_item_count("currency:gold"), gold_before_reject, "拒绝不兼容公式后不得发放金币")
		assert_eq(_world.get_flag("must_not_commit", false), false, "拒绝不兼容公式后不得提交奖励动作")
	assert_eq(bad_typed_sv.call_count, 0, "被拒的 Dictionary[String, Variant] 公式绝不得被调用")
	assert_eq(bad_typed_si.call_count, 0, "被拒的 Dictionary[String, int] 公式绝不得被调用")

	# 5a. 带额外可选参数的鸭子类型公式在拒绝之后仍可正常开战生效（atk=10 + bonus=3 = 13 -> 击败 13 HP 敌人）
	var ok_req := BattleRequest.create("enc:opt_param", [_make_slime_enemy("s_opt", 13, 3)], &"", &"opt_bonus")
	assert_error_code(_runner.start_battle(ok_req), OK)
	var opt_sess := _runner.get_active_session() as BulletTurnBattleSession
	assert_error_code(opt_sess.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK)
	assert_true(_runner.poll_completion())
	assert_false(_runner.is_battle_active())
	assert_eq(opt_formula.call_count, 1, "可选参数鸭子类型公式应实际参与伤害计算")
	assert_eq(_world.get_character("hero").xp, 12, "使用可选参数公式击败敌人后应正常结算")

	# 5b. 普通 Dictionary 输入 + Dictionary[String, Variant] 返回的合法实现实际参与攻击（8 HP -> 3 HP）并正常结算
	var typed_ret_req := BattleRequest.create("enc:typed_ret_ok", [_make_slime_enemy("s_tr", 8, 3)], &"", &"typed_ret_ok")
	assert_error_code(_runner.start_battle(typed_ret_req), OK)
	var tr_sess := _runner.get_active_session() as BulletTurnBattleSession
	assert_error_code(tr_sess.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK)
	assert_eq(typed_ret_formula.call_count, 1, "类型化字典返回公式首次攻击应实际调用 1 次")
	assert_eq(int(tr_sess.get_enemies_snapshot()[0]["hp"]), 3, "敌人 HP 应由 8 正常降至 3")
	assert_true(_runner.is_battle_active(), "首击后敌人仍有 3 HP，战斗应继续")
	assert_error_code(_runner.cancel_battle(), OK)

	# 5c. 变长参数鸭子类型公式在真实战斗中正常参与计算并结算（atk=10 + 5 = 15）
	var vararg_req := BattleRequest.create("enc:vararg_param", [_make_slime_enemy("s_va", 15, 3)], &"", &"vararg_ok")
	assert_error_code(_runner.start_battle(vararg_req), OK)
	var va_sess := _runner.get_active_session() as BulletTurnBattleSession
	assert_error_code(va_sess.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), OK)
	assert_true(_runner.poll_completion())
	assert_false(_runner.is_battle_active())
	assert_eq(vararg_formula.call_count, 1, "变长参数公式应实际参与伤害计算")
	assert_eq(_world.get_character("hero").xp, 24, "使用变长参数公式击败敌人后应正常结算")

	# 6. 运行期返回值校验仍生效：签名合法但返回字符串的公式不得静默造成伤害
	var rt_req := BattleRequest.create("enc:rt_bad", [_make_slime_enemy("s_rt", 15, 3)], &"", &"malformed_rt")
	assert_error_code(_runner.start_battle(rt_req), OK)
	var rt_sess := _runner.get_active_session() as BulletTurnBattleSession
	assert_error_code(rt_sess.submit_player_action(BulletTurnBattleSession.Command.FIGHT, 0), ERR_INVALID_DATA, "运行期畸形返回值必须被 _compute_damage_safe 拦截")
	assert_error_code(_runner.cancel_battle(), OK)

	# 7. 直接调用 BattleSession.start 同样在副作用前拦截不兼容 RefCounted 候选（含类型化字典输入），并接受合法类型化字典返回
	var direct_sess := BulletTurnBattleSession.new()
	var direct_req := BattleRequest.create("enc:direct_bad", [_make_slime_enemy("s_dir", 8, 2)])
	direct_req.party = _world.get_party_members()
	assert_error_code(direct_sess.start(_battle_container, direct_req, InvalidArgTypeFormula.new()), ERR_INVALID_PARAMETER)
	assert_false(direct_sess.is_active())
	assert_error_code(direct_sess.start(_battle_container, direct_req, InvalidTypedDictStrVarFormula.new()), ERR_INVALID_PARAMETER, "BattleSession.start 必须拒绝 Dictionary[String, Variant] 输入")
	assert_false(direct_sess.is_active())
	assert_error_code(direct_sess.start(_battle_container, direct_req, InvalidTypedDictStrIntFormula.new()), ERR_INVALID_PARAMETER, "BattleSession.start 必须拒绝 Dictionary[String, int] 输入")
	assert_false(direct_sess.is_active())
	assert_error_code(direct_sess.start(_battle_container, direct_req, typed_ret_formula), OK, "BattleSession.start 必须接受普通输入 + 类型化字典返回公式")
	assert_true(direct_sess.is_active())
	direct_sess.stop()
	await tree.process_frame
