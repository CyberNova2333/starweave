# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name BattleSettlementPolicy
extends RefCounted
## 战斗统一结算策略基类与默认 UT/RPG 实现（遵循 ADR-0007 唯一提交分界线与 ADR-0008 默认结算语义）。
## 所有变更均先在 WorldState.clone_state() 隔离暂存副本上校验并执行，全部通过后再原子 commit_from_staging()。

var gold_item_id: String = "currency:gold"


func _init(currency_item_id: String = "currency:gold") -> void:
	var clean := currency_item_id.strip_edges()
	if not clean.is_empty() and clean == currency_item_id:
		gold_item_id = clean


## 在暂存副本上执行结算并一次性提交至权威 WorldState。
## 返回 {"ok": bool, "error": Error, "committed": bool, "outcome": BattleResult.Outcome}。
func settle(
	result: BattleResult,
	world_state: WorldState,
	action_catalog: ActionCatalog = null
) -> Dictionary:
	return _commit_prepared(_prepare_settlement(result, world_state, action_catalog), world_state)


# 同步计算本场变化。协调器可在游戏自定义动作返回后、实际写回前复检场地。
func _prepare_settlement(
	result: BattleResult,
	world_state: WorldState,
	action_catalog: ActionCatalog
) -> Dictionary:
	if result == null or not result.is_valid() or world_state == null:
		return {"error": ERR_INVALID_PARAMETER, "outcome": BattleResult.Outcome.CANCELLED}

	var prepared := {"error": OK, "outcome": result.outcome}
	if result.outcome == BattleResult.Outcome.CANCELLED:
		return prepared

	var staging := world_state.clone_state()
	prepared["error"] = _apply_to_staging(result, staging, action_catalog)
	if prepared["error"] != OK:
		return prepared
	# 战败默认不提交。只在战败时比较实际数据，兼容不发逐项信号的检查点导入。
	if result.outcome == BattleResult.Outcome.DEFEATED and staging.export_dict() == world_state.export_dict():
		return prepared
	prepared["staging"] = staging
	return prepared


static func _commit_prepared(prepared: Dictionary, world_state: WorldState) -> Dictionary:
	var err: Error = prepared["error"]
	var staging: WorldState = prepared.get("staging")
	if err == OK and staging != null:
		err = world_state.commit_from_staging(staging)
	return {"ok": err == OK, "error": err, "committed": err == OK and staging != null, "outcome": prepared["outcome"]}


## 子类可覆写以定制各结局的结算规则（例如逃跑是否扣道具、战败是否扣金币/设旗标/保留部分经验或自定义升级曲线）。
func _apply_to_staging(
	result: BattleResult,
	staging: WorldState,
	action_catalog: ActionCatalog
) -> Error:
	# 默认 DEFEATED 不自动覆写主世界状态，交由游戏主流程决定回读存档、战败界面或剧情复活
	if result.outcome == BattleResult.Outcome.DEFEATED:
		return OK
	var err := _apply_party_hp(result, staging)
	if err != OK:
		return err
	err = _apply_consumed_items(result, staging)
	if err != OK:
		return err

	if result.outcome == BattleResult.Outcome.VICTORY or result.outcome == BattleResult.Outcome.SPARED:
		err = _apply_rewards(result, staging)
		if err != OK:
			return err
		err = _apply_story_actions(result, staging, action_catalog)
		if err != OK:
			return err
	return OK


func _apply_party_hp(result: BattleResult, staging: WorldState) -> Error:
	for cid_raw in result.party_hp:
		var cid := String(cid_raw)
		var rec := staging.get_character(cid)
		if rec == null:
			continue
		var target_hp := clampi(int(result.party_hp[cid_raw]), 0, rec.max_hp)
		if rec.hp != target_hp:
			rec.hp = target_hp
			var err := staging.upsert_character(rec)
			if err != OK:
				return err
	return OK


func _apply_consumed_items(result: BattleResult, staging: WorldState) -> Error:
	for item_raw in result.consumed_items:
		var item_id := String(item_raw)
		var count := int(result.consumed_items[item_raw])
		var err := staging.remove_item(item_id, count)
		if err != OK:
			return err
	return OK


func _apply_rewards(result: BattleResult, staging: WorldState) -> Error:
	if result.xp_gained > 0:
		for pid in staging.get_party_ids():
			var rec := staging.get_character(pid)
			if rec == null:
				continue
			if rec.xp > LocationRecord.MAX_SAFE_JSON_INT - result.xp_gained:
				return ERR_PARAMETER_RANGE_ERROR
			rec.xp += result.xp_gained
			var err := staging.upsert_character(rec)
			if err != OK:
				return err
	if result.gold_gained > 0:
		if gold_item_id.is_empty() or gold_item_id.strip_edges() != gold_item_id:
			return ERR_INVALID_PARAMETER
		var gold_err := staging.add_item(gold_item_id, result.gold_gained)
		if gold_err != OK:
			return gold_err
	return OK


func _apply_story_actions(
	result: BattleResult,
	staging: WorldState,
	action_catalog: ActionCatalog
) -> Error:
	if result.story_actions.is_empty():
		return OK
	if action_catalog == null:
		return ERR_UNCONFIGURED
	for act in result.story_actions:
		var action_name := String(act.get("action", ""))
		var params: Dictionary = act.get("params", {}) as Dictionary
		var err := action_catalog.execute(action_name, params, staging)
		if err != OK:
			return err
	return OK
