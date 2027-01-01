# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends RefCounted
## 玩家内容包批 2A 共享校验规则（供 PackExporter 与 PackRoomRuntime 共用单一真值源，ADR-0016）。
## 覆盖：默认与具名玩法/策略授权解析、白名单动作与参数校验、统一状态写入隔离、任务事件归属、遭遇经济上限与条件引用收集。

const _RoomSchema := preload("./room_schema.gd")


static func is_reserved_standard_event(event_id: String) -> bool:
	for prefix in _RoomSchema.RESERVED_STANDARD_EVENT_PREFIXES:
		if event_id.begins_with(prefix):
			return true
	return false


static func parse_standard_event(event_id: String) -> Dictionary:
	if event_id.begins_with("dialogue_ended:"):
		return {"is_standard": true, "kind": "dialogue", "target_id": event_id.substr("dialogue_ended:".length())}
	for prefix in ["encounter_victory:", "encounter_spared:", "encounter_resolved:"]:
		if event_id.begins_with(prefix):
			return {"is_standard": true, "kind": "encounter", "target_id": event_id.substr(prefix.length())}
	return {"is_standard": false, "kind": "", "target_id": ""}


static func has_owner_prefix(key: String, owner: String) -> bool:
	if owner.is_empty() or key.is_empty():
		return false
	var prefix := owner + ":"
	return key.begins_with(prefix) and key.length() > prefix.length()


## 统一解析并核验玩家内容请求的玩法/策略 ID（落实 ADR-0016 纠偏一）：
## - requested_id == "" 解析为游戏当前配置的默认实现 runtime_defaults[slot_key]；
## - 若游戏配置了具名默认实现，仍须显式开放于 manifest 对应清单内；
## - 非空显式 ID 绝不静默回落至默认实现。
static func validate_capability_selection(
	requested_id: String,
	slot_key: String,
	manifest: PackCapabilityManifest,
	choices: ImplementationSet,
	runtime_defaults: Dictionary,
	owner: String,
	entry_id: String,
	field: String,
	diags: Array[Dictionary],
	is_offline: bool = false
) -> bool:
	var slot_label := _slot_label(slot_key)
	var unauth_code := _slot_unauth_code(slot_key)
	var unreg_code := _slot_unreg_code(slot_key)

	if requested_id.strip_edges() != requested_id:
		diags.append(_make_diag("error", "INVALID_CAPABILITY_ID", "%s ID 包含前后空白：%s" % [slot_label, requested_id], owner, entry_id, field))
		return false

	var configured_default := String(runtime_defaults.get(slot_key, ""))
	var resolved_id := configured_default if requested_id.is_empty() else requested_id

	if manifest != null:
		if requested_id.is_empty():
			if not manifest.is_capability_allowed(slot_key, &""):
				diags.append(_make_diag(
					"error",
					unauth_code,
					"%s（包 %s）请求使用默认 %s，但游戏开放清单未允许默认项（\"\"）。" % [entry_id, owner, slot_label],
					owner,
					entry_id,
					field
				))
				return false
			if not configured_default.is_empty() and not manifest.is_capability_allowed(slot_key, StringName(configured_default)):
				diags.append(_make_diag(
					"error",
					"CONFLICTING_DEFAULT_CAPABILITY",
					"%s（包 %s）请求默认 %s，实际将解析到游戏配置的具名默认实现 '%s'，但该具名实现未在开放清单中显式开放。" % [entry_id, owner, slot_label, configured_default],
					owner,
					entry_id,
					field
				))
				return false
		else:
			if not manifest.is_capability_allowed(slot_key, StringName(requested_id)):
				diags.append(_make_diag(
					"error",
					unauth_code,
					"%s（包 %s）请求了未向玩家开放的 %s '%s'（不会回落至默认实现）。" % [entry_id, owner, slot_label, requested_id],
					owner,
					entry_id,
					field
				))
				return false

	if not is_offline:
		if choices != null:
			if choices.select(StringName(resolved_id)) == null:
				diags.append(_make_diag(
					"error",
					unreg_code,
					"%s（包 %s）请求的 %s '%s'（解析结果 '%s'）未在运行期注册。" % [
						entry_id,
						owner,
						slot_label,
						requested_id if not requested_id.is_empty() else "<default>",
						resolved_id if not resolved_id.is_empty() else "<default>",
					],
					owner,
					entry_id,
					field
				))
				return false
		elif not resolved_id.is_empty():
			diags.append(_make_diag(
				"error",
				unreg_code,
				"%s（包 %s）请求的具名 %s '%s' 未装配对应候选清单。" % [entry_id, owner, slot_label, resolved_id],
				owner,
				entry_id,
				field
			))
			return false

	return true


## 统一解析并核验遭遇最终生效的三类战斗扩展点（battle_mode / damage_formula / settlement_policy，ADR-0016 问题二）。
## 严格遵循既有 BattleRequest / EncounterZone2D / BattleRunner 选择顺序：
## - battle_mode_id = trigger_battle_mode_override（若非空）否则 encounter["battle_mode_id"]；
## - damage_formula_id = encounter["damage_formula_id"]；
## - settlement_policy_id = encounter["settlement_policy_id"]；
## 仅检查最终实际采用的组合，供遭遇定义、遭遇区域与交互点三处共用。
static func validate_encounter_capabilities(
	enc_dict: Dictionary,
	trigger_battle_mode_override: String,
	manifest: PackCapabilityManifest,
	battle_mode_set: ImplementationSet,
	damage_formula_set: ImplementationSet,
	settlement_policy_set: ImplementationSet,
	runtime_defaults: Dictionary,
	owner: String,
	entry_id: String,
	field_prefix: String,
	diags: Array[Dictionary],
	is_offline: bool = false
) -> bool:
	var ok := true
	var bm_raw: Variant = enc_dict.get("battle_mode_id", "")
	var df_raw: Variant = enc_dict.get("damage_formula_id", "")
	var sp_raw: Variant = enc_dict.get("settlement_policy_id", "")
	var eff_bm := trigger_battle_mode_override
	if eff_bm.is_empty():
		if not (bm_raw is String or bm_raw is StringName):
			diags.append(_make_diag("error", "INVALID_CAPABILITY_ID", "战斗玩法 battle_mode_id 必须为字符串。", owner, entry_id, field_prefix + ".battle_mode_id"))
			ok = false
		else:
			eff_bm = String(bm_raw)
	if ok or not eff_bm.is_empty():
		if not validate_capability_selection(eff_bm, "battle_mode", manifest, battle_mode_set, runtime_defaults, owner, entry_id, field_prefix + ".battle_mode_id", diags, is_offline):
			ok = false
	if not (df_raw is String or df_raw is StringName):
		diags.append(_make_diag("error", "INVALID_CAPABILITY_ID", "伤害公式 damage_formula_id 必须为字符串。", owner, entry_id, field_prefix + ".damage_formula_id"))
		ok = false
	elif not validate_capability_selection(String(df_raw), "damage_formula", manifest, damage_formula_set, runtime_defaults, owner, entry_id, field_prefix + ".damage_formula_id", diags, is_offline):
		ok = false
	if not (sp_raw is String or sp_raw is StringName):
		diags.append(_make_diag("error", "INVALID_CAPABILITY_ID", "结算策略 settlement_policy_id 必须为字符串。", owner, entry_id, field_prefix + ".settlement_policy_id"))
		ok = false
	elif not validate_capability_selection(String(sp_raw), "settlement_policy", manifest, settlement_policy_set, runtime_defaults, owner, entry_id, field_prefix + ".settlement_policy_id", diags, is_offline):
		ok = false
	return ok


## 校验单条声明式动作（对话节点/选项动作、任务规则动作、遭遇 reward_actions 共用）：
## 1) 白名单开放检查；2) ActionCatalog（运行期）或快照 Schema（离线导出期）参数校验；3) 统一写入命名空间隔离检查。
static func validate_action_call(
	act_raw: Variant,
	owner: String,
	manifest: PackCapabilityManifest,
	catalog: ActionCatalog,
	diags: Array[Dictionary],
	entry_id: String,
	field: String,
	is_offline: bool = false
) -> bool:
	if not (act_raw is Dictionary):
		diags.append(_make_diag("error", "INVALID_ACTION_CALL", "动作条目必须为字典对象。", owner, entry_id, field))
		return false
	var act := act_raw as Dictionary
	var act_name_raw: Variant = act.get("action", "")
	var params_raw: Variant = act.get("params", {})
	if not (act_name_raw is String) or String(act_name_raw).strip_edges().is_empty() or String(act_name_raw).strip_edges() != String(act_name_raw):
		diags.append(_make_diag("error", "INVALID_ACTION_CALL", "动作名称必须为非空且无前后空白的字符串。", owner, entry_id, field + ".action"))
		return false
	if not (params_raw is Dictionary):
		diags.append(_make_diag("error", "INVALID_ACTION_CALL", "动作 params 必须为字典对象。", owner, entry_id, field + ".params"))
		return false

	var act_name := String(act_name_raw)
	var params := params_raw as Dictionary

	if manifest != null and not manifest.is_action_allowed(act_name):
		diags.append(_make_diag(
			"error",
			"UNAUTHORIZED_ACTION",
			"动作 '%s' 未在游戏作者开放的 allowed_action_names 清单内。" % act_name,
			owner,
			entry_id,
			field + ".action"
		))
		return false

	var normalized_params: Dictionary = params
	if catalog != null:
		var check := catalog.validate_call(act_name, params)
		if not bool(check.get("ok", false)):
			var err_code: Error = check.get("error", ERR_INVALID_DATA) as Error
			diags.append(_make_diag(
				"error",
				"INVALID_ACTION_PARAMS" if err_code != ERR_DOES_NOT_EXIST else "UNREGISTERED_ACTION",
				"动作 '%s' 未通过 ActionCatalog 校验（%s）。" % [act_name, error_string(err_code)],
				owner,
				entry_id,
				field
			))
			return false
		normalized_params = check["params"] as Dictionary
	elif not is_offline:
		diags.append(_make_diag(
			"error",
			"MISSING_ACTION_CATALOG",
			"运行期核验玩家动作 '%s' 必须向 PackRoomRuntime 传入游戏实际注册的 ActionCatalog。" % act_name,
			owner,
			entry_id,
			field
		))
		return false
	elif manifest != null:
		if manifest.has_snapshot_action_schema(act_name):
			var snap_schema := manifest.get_snapshot_action_schema(act_name)
			var snap_chk := _validate_params_via_catalog_schema(act_name, snap_schema, params)
			if not bool(snap_chk.get("ok", false)):
				var snap_err: Error = snap_chk.get("error", ERR_INVALID_PARAMETER) as Error
				diags.append(_make_diag(
					"error",
					"INVALID_ACTION_PARAMS",
					"动作 '%s' 参数不符合能力快照 Schema（%s）。" % [act_name, error_string(snap_err)],
					owner,
					entry_id,
					field + ".params"
				))
				return false
			normalized_params = snap_chk["params"] as Dictionary
		elif manifest.is_snapshot_action_schemas_complete():
			diags.append(_make_diag(
				"error",
				"UNREGISTERED_ACTION",
				"动作 '%s' 未在完整能力快照的已注册动作目录中找到，请核对游戏 ActionCatalog 注册状态。" % act_name,
				owner,
				entry_id,
				field + ".action"
			))
			return false
		else:
			# 旧版部分字典快照或无 Schema 快照：内置动作复用 L1 ActionCatalog 真值源校验，其余自定义动作保留提示交由运行期核验
			var builtin_cat := _make_builtin_action_catalog()
			if builtin_cat.has_action(act_name):
				var b_chk := builtin_cat.validate_call(act_name, params)
				if not bool(b_chk.get("ok", false)):
					diags.append(_make_diag(
						"error",
						"INVALID_ACTION_PARAMS",
						"内置动作 '%s' 参数不符合 L1 ActionCatalog 契约（%s）。" % [act_name, error_string(b_chk.get("error", ERR_INVALID_PARAMETER) as Error)],
						owner,
						entry_id,
						field + ".params"
					))
					return false
				normalized_params = b_chk["params"] as Dictionary
			else:
				diags.append(_make_diag(
					"warning",
					"UNVERIFIED_OFFLINE_ACTION_SCHEMA",
					"动作 '%s' 在当前部分离线能力快照中未提供参数 Schema，将在游戏启动期由实际 ActionCatalog 完成权威校验。" % act_name,
					owner,
					entry_id,
					field + ".params"
				))
	else:
		# 无快照离线导出：仍复用 L1 ActionCatalog 校验 5 个内置动作参数，避免低级拼写或类型错误漏出
		var builtin_cat := _make_builtin_action_catalog()
		if builtin_cat.has_action(act_name):
			var b_chk := builtin_cat.validate_call(act_name, params)
			if not bool(b_chk.get("ok", false)):
				diags.append(_make_diag(
					"error",
					"INVALID_ACTION_PARAMS",
					"内置动作 '%s' 参数不符合 L1 ActionCatalog 契约（%s）。" % [act_name, error_string(b_chk.get("error", ERR_INVALID_PARAMETER) as Error)],
					owner,
					entry_id,
					field + ".params"
				))
				return false
			normalized_params = b_chk["params"] as Dictionary

	match act_name:
		"set_flag", "clear_flag":
			var flag_val := String(normalized_params.get("flag", ""))
			return validate_flag_write(flag_val, owner, manifest, diags, entry_id, field + ".params.flag", is_offline)
		"set_room_value":
			var key_val := String(normalized_params.get("key", ""))
			return validate_room_key_write(key_val, owner, manifest, diags, entry_id, field + ".params.key", is_offline)
		"add_item", "remove_item":
			var item_val := String(normalized_params.get("item", ""))
			var cnt_res := _RoomSchema.as_exact_int(normalized_params.get("count", 0))
			if not bool(cnt_res["ok"]) or int(cnt_res["value"]) < 1 or int(cnt_res["value"]) > WorldState.MAX_ITEM_STACK:
				diags.append(_make_diag(
					"error",
					"INVALID_ACTION_PARAMS",
					"物品动作 '%s' 的 count 必须位于 [1, %d]。" % [act_name, WorldState.MAX_ITEM_STACK],
					owner,
					entry_id,
					field + ".params.count"
				))
				return false
			return validate_item_write(item_val, owner, manifest, diags, entry_id, field + ".params.item", is_offline)

	return true


static func validate_flag_write(
	flag_id: String,
	owner: String,
	manifest: PackCapabilityManifest,
	diags: Array[Dictionary],
	entry_id: String,
	field: String,
	is_offline: bool = false
) -> bool:
	if flag_id.is_empty() or flag_id.strip_edges() != flag_id or flag_id.length() > 128:
		diags.append(_make_diag("error", "INVALID_FLAG_ID", "旗标键不能为空、含空白或超过 128 字符。", owner, entry_id, field))
		return false
	if has_owner_prefix(flag_id, owner):
		return true
	if manifest != null:
		if manifest.is_writable_flag_open(flag_id):
			return true
		diags.append(_make_diag(
			"error",
			"UNAUTHORIZED_FLAG_WRITE",
			"玩家包 %s 试图写入外部旗标 '%s'；仅允许写入 '%s:*' 或游戏作者在 open_writable_flags 中显式开放的旗标。" % [owner, flag_id, owner],
			owner,
			entry_id,
			field
		))
		return false
	if is_offline:
		diags.append(_make_diag(
			"warning",
			"UNVERIFIED_SHARED_WRITE_TARGET",
			"旗标 '%s' 不属于本包命名空间 '%s:'，离线导出未提供能力快照，将在游戏启动期核验 open_writable_flags。" % [flag_id, owner],
			owner,
			entry_id,
			field
		))
		return true
	return false


static func validate_room_key_write(
	room_key: String,
	owner: String,
	manifest: PackCapabilityManifest,
	diags: Array[Dictionary],
	entry_id: String,
	field: String,
	is_offline: bool = false
) -> bool:
	if room_key.is_empty() or room_key.strip_edges() != room_key or room_key.length() > 128:
		diags.append(_make_diag("error", "INVALID_ROOM_KEY", "房间状态键不能为空、含空白或超过 128 字符。", owner, entry_id, field))
		return false
	if has_owner_prefix(room_key, owner):
		return true
	if manifest != null:
		if manifest.is_writable_room_key_open(room_key):
			return true
		diags.append(_make_diag(
			"error",
			"UNAUTHORIZED_ROOM_KEY_WRITE",
			"玩家包 %s 试图写入外部房间状态键 '%s'；仅允许写入 '%s:*' 或游戏作者在 open_writable_room_keys 中显式开放的键。" % [owner, room_key, owner],
			owner,
			entry_id,
			field
		))
		return false
	if is_offline:
		diags.append(_make_diag(
			"warning",
			"UNVERIFIED_SHARED_WRITE_TARGET",
			"房间状态键 '%s' 不属于本包命名空间 '%s:'，离线导出未提供能力快照，将在游戏启动期核验 open_writable_room_keys。" % [room_key, owner],
			owner,
			entry_id,
			field
		))
		return true
	return false


static func validate_item_write(
	item_id: String,
	owner: String,
	manifest: PackCapabilityManifest,
	diags: Array[Dictionary],
	entry_id: String,
	field: String,
	is_offline: bool = false
) -> bool:
	if not _RoomSchema.is_valid_scoped_id(item_id):
		diags.append(_make_diag("error", "INVALID_ITEM_ID", "物品 ID 格式非法：%s" % item_id, owner, entry_id, field))
		return false
	if has_owner_prefix(item_id, owner):
		return true
	if manifest != null:
		if manifest.is_writable_item_open(item_id):
			return true
		diags.append(_make_diag(
			"error",
			"UNAUTHORIZED_ITEM_WRITE",
			"玩家包 %s 试图增减外部物品 '%s'；仅允许操作 '%s:*' 或游戏作者在 open_writable_items 中显式开放的共享物品。" % [owner, item_id, owner],
			owner,
			entry_id,
			field
		))
		return false
	if is_offline:
		diags.append(_make_diag(
			"warning",
			"UNVERIFIED_SHARED_WRITE_TARGET",
			"物品 '%s' 不属于本包命名空间 '%s:'，离线导出未提供能力快照，将在游戏启动期核验 open_writable_items。" % [item_id, owner],
			owner,
			entry_id,
			field
		))
		return true
	return false


## 校验玩家交互点主动派发的自定义任务事件（落实 ADR-0016 纠偏二：禁止伪造保留标准事件，须属本包命名空间或作者开放事件）。
static func validate_produced_quest_event(
	event_id: String,
	owner: String,
	manifest: PackCapabilityManifest,
	diags: Array[Dictionary],
	entry_id: String,
	field: String,
	is_offline: bool = false
) -> bool:
	if event_id.is_empty():
		return true
	if event_id.strip_edges() != event_id:
		diags.append(_make_diag("error", "INVALID_QUEST_EVENT", "quest_event_id 不得包含前后空白。", owner, entry_id, field))
		return false
	if is_reserved_standard_event(event_id):
		diags.append(_make_diag(
			"error",
			"RESERVED_QUEST_EVENT",
			"交互点禁止直接派发保留标准玩法结果事件 '%s'（dialogue_ended: / encounter_* 仅由真实对话完成或战斗结算自动产生）。" % event_id,
			owner,
			entry_id,
			field
		))
		return false
	if _RoomSchema.is_valid_scoped_id(event_id) and event_id.get_slice(":", 0) == owner:
		return true
	if manifest != null:
		if manifest.is_quest_event_open(event_id):
			return true
		diags.append(_make_diag(
			"error",
			"UNAUTHORIZED_QUEST_EVENT",
			"玩家包 %s 的交互点事件 '%s' 不属于本包命名空间 '%s:<local>'，且未在 open_quest_events 中开放。" % [owner, event_id, owner],
			owner,
			entry_id,
			field
		))
		return false
	if is_offline:
		diags.append(_make_diag(
			"warning",
			"UNVERIFIED_EXTERNAL_QUEST_EVENT",
			"交互点事件 '%s' 不属于本包命名空间 '%s:'，离线导出未提供能力快照，将在启动期核验 open_quest_events。" % [event_id, owner],
			owner,
			entry_id,
			field
		))
		return true
	return false


## 校验玩家任务规则监听的事件（区分监听与主动产生：允许合法标准事件、本包事件、作者开放共享事件与已声明依赖包事件）。
static func validate_listened_quest_event(
	event_id: String,
	owner: String,
	dep_ids: Dictionary,
	manifest: PackCapabilityManifest,
	registry: ContentRegistry,
	diags: Array[Dictionary],
	entry_id: String,
	field: String,
	is_offline: bool = false
) -> bool:
	if event_id.is_empty() or event_id.strip_edges() != event_id:
		diags.append(_make_diag("error", "INVALID_QUEST_EVENT", "任务规则事件名不能为空或含前后空白。", owner, entry_id, field))
		return false

	var std := parse_standard_event(event_id)
	if bool(std["is_standard"]):
		var target_id := String(std["target_id"])
		var kind := String(std["kind"])
		if not _RoomSchema.is_valid_scoped_id(target_id):
			diags.append(_make_diag(
				"error",
				"INVALID_STANDARD_QUEST_EVENT",
				"标准任务事件 '%s' 的目标 ID 必须为合法 namespace:local_id。" % event_id,
				owner,
				entry_id,
				field
			))
			return false
		if not is_offline and registry != null:
			var cat := "dialogues" if kind == "dialogue" else "encounters"
			if not registry.has_entry(cat, target_id):
				diags.append(_make_diag(
					"error",
					"UNRESOLVED_QUEST_EVENT_TARGET",
					"玩家任务 %s 监听的标准事件 '%s' 指向不存在的 %s 条目 '%s'。" % [entry_id, event_id, cat, target_id],
					owner,
					entry_id,
					field
				))
				return false
		return true

	if _RoomSchema.is_valid_scoped_id(event_id):
		var ns := event_id.get_slice(":", 0)
		if ns == owner or dep_ids.has(ns):
			return true

	if manifest != null:
		if manifest.is_quest_event_open(event_id):
			return true
		diags.append(_make_diag(
			"error",
			"UNAUTHORIZED_QUEST_EVENT",
			"玩家任务 %s（包 %s）监听的事件 '%s' 不属于标准玩法结果事件、本包命名空间 '%s:*'、已声明依赖包或 open_quest_events。" % [entry_id, owner, event_id, owner],
			owner,
			entry_id,
			field
		))
		return false

	if is_offline:
		diags.append(_make_diag(
			"warning",
			"UNVERIFIED_EXTERNAL_QUEST_EVENT",
			"任务事件 '%s' 非本包或已声明依赖命名空间，离线导出未提供能力快照，将在启动期核验 open_quest_events。" % event_id,
			owner,
			entry_id,
			field
		))
		return true
	return false


## 校验玩家遭遇的敌人总经验/总金币奖励上限（由游戏作者通过 PackCapabilityManifest 控制共享经济，不另建货币权限系统）。
static func validate_encounter_rewards(
	enc_dict: Dictionary,
	owner: String,
	manifest: PackCapabilityManifest,
	diags: Array[Dictionary],
	entry_id: String,
	field: String
) -> bool:
	if manifest == null:
		return true
	var enemies_raw: Variant = enc_dict.get("enemies", [])
	if not (enemies_raw is Array):
		return false
	var total_exp := 0
	var total_gold := 0
	var exp_overflowed := false
	var gold_overflowed := false
	var max_safe := LocationRecord.MAX_SAFE_JSON_INT
	for e_raw in (enemies_raw as Array):
		if not (e_raw is Dictionary):
			continue
		var ed := e_raw as Dictionary
		var er := _RoomSchema.as_exact_int(ed.get("exp_reward", 0))
		var gr := _RoomSchema.as_exact_int(ed.get("gold_reward", 0))
		if bool(er["ok"]):
			var ev := maxi(0, int(er["value"]))
			if ev > max_safe - total_exp:
				total_exp = max_safe
				exp_overflowed = true
			else:
				total_exp += ev
		if bool(gr["ok"]):
			var gv := maxi(0, int(gr["value"]))
			if gv > max_safe - total_gold:
				total_gold = max_safe
				gold_overflowed = true
			else:
				total_gold += gv
	var ok := true
	if manifest.max_player_encounter_exp >= 0 and (exp_overflowed or total_exp > manifest.max_player_encounter_exp):
		diags.append(_make_diag(
			"error",
			"ENCOUNTER_REWARD_LIMIT_EXCEEDED",
			"玩家遭遇 %s（包 %s）敌人经验总和%s超出游戏作者设定上限 %d。" % [entry_id, owner, ("超过安全上限" if exp_overflowed else " %d " % total_exp), manifest.max_player_encounter_exp],
			owner,
			entry_id,
			field + ".enemies"
		))
		ok = false
	if manifest.max_player_encounter_gold >= 0 and (gold_overflowed or total_gold > manifest.max_player_encounter_gold):
		diags.append(_make_diag(
			"error",
			"ENCOUNTER_REWARD_LIMIT_EXCEEDED",
			"玩家遭遇 %s（包 %s）敌人金币总和%s超出游戏作者设定上限 %d。" % [entry_id, owner, ("超过安全上限" if gold_overflowed else " %d " % total_gold), manifest.max_player_encounter_gold],
			owner,
			entry_id,
			field + ".enemies"
		))
		ok = false
	return ok


## 直接复用 L1 ActionCatalog 公开注册与 validate_call 校验离线快照参数，避免重复维护参数类型转换逻辑。
static func _validate_params_via_catalog_schema(act_name: String, schema: Dictionary, raw_params: Dictionary) -> Dictionary:
	var probe := ActionCatalog.new()
	var reg_err := probe.register_action(act_name, schema, func(_w: WorldState, _p: Dictionary) -> Error: return OK)
	if reg_err != OK:
		return {"ok": false, "error": reg_err, "params": {}}
	return probe.validate_call(act_name, raw_params)


static func _make_builtin_action_catalog() -> ActionCatalog:
	var cat := ActionCatalog.new()
	cat.register_builtin_actions()
	return cat


## 递归提取 ConditionEvaluator 字典中的跨类别引用（用于启动期最终合并引用校验）。
static func collect_condition_refs(cond: Dictionary, out_refs: Dictionary, depth: int = 0) -> void:
	if cond.is_empty() or depth > ConditionEvaluator.MAX_DEPTH:
		return
	if cond.has("all") and cond["all"] is Array:
		for sub in (cond["all"] as Array):
			if sub is Dictionary:
				collect_condition_refs(sub as Dictionary, out_refs, depth + 1)
		return
	if cond.has("any") and cond["any"] is Array:
		for sub in (cond["any"] as Array):
			if sub is Dictionary:
				collect_condition_refs(sub as Dictionary, out_refs, depth + 1)
		return
	if cond.has("not") and cond["not"] is Dictionary:
		collect_condition_refs(cond["not"] as Dictionary, out_refs, depth + 1)
		return
	var kind := String(cond.get("type", ""))
	match kind:
		"item_at_least":
			var iid := String(cond.get("item", ""))
			if not iid.is_empty():
				_append_unique_ref(out_refs, "items", iid)
		"quest_stage_is":
			var qid := String(cond.get("quest", ""))
			var st := String(cond.get("stage", ""))
			if not qid.is_empty():
				if not out_refs.has("quests"):
					out_refs["quests"] = []
				(out_refs["quests"] as Array).append({"quest": qid, "stage": st})
		"party_has":
			var cid := String(cond.get("character", ""))
			if not cid.is_empty():
				_append_unique_ref(out_refs, "characters", cid)
		"room_value_equals":
			var rid := String(cond.get("room", ""))
			if not rid.is_empty():
				_append_unique_ref(out_refs, "rooms", rid)


static func _append_unique_ref(out_refs: Dictionary, key: String, val: String) -> void:
	if not out_refs.has(key):
		out_refs[key] = []
	var arr := out_refs[key] as Array
	if not arr.has(val):
		arr.append(val)


static func _slot_label(slot_key: String) -> String:
	match slot_key:
		"exploration_mode":
			return "探索模式"
		"battle_mode":
			return "战斗玩法"
		"damage_formula":
			return "伤害公式"
		"settlement_policy":
			return "结算策略"
		_:
			return slot_key


static func _slot_unauth_code(slot_key: String) -> String:
	match slot_key:
		"exploration_mode":
			return "UNAUTHORIZED_EXPLORATION_MODE"
		"battle_mode":
			return "UNAUTHORIZED_BATTLE_MODE"
		"damage_formula":
			return "UNAUTHORIZED_DAMAGE_FORMULA"
		"settlement_policy":
			return "UNAUTHORIZED_SETTLEMENT_POLICY"
		_:
			return "UNAUTHORIZED_CAPABILITY"


static func _slot_unreg_code(slot_key: String) -> String:
	match slot_key:
		"exploration_mode":
			return "UNREGISTERED_EXPLORATION_MODE"
		"battle_mode":
			return "UNREGISTERED_BATTLE_MODE"
		"damage_formula":
			return "UNREGISTERED_DAMAGE_FORMULA"
		"settlement_policy":
			return "UNREGISTERED_SETTLEMENT_POLICY"
		_:
			return "UNREGISTERED_CAPABILITY"


static func _make_diag(
	severity: String,
	code: String,
	message: String,
	pack_id: String,
	entry_id: String,
	field: String
) -> Dictionary:
	return {
		"severity": severity,
		"code": code,
		"message": message,
		"pack_id": pack_id,
		"entry_id": entry_id,
		"node_path": "",
		"field": field,
	}
