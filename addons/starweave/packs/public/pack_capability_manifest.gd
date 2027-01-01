# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name PackCapabilityManifest
extends Resource
## 游戏作者开放给玩家内容包的能力子集声明（ADR-0015 / ADR-0016）。
## - 游戏运行期实际注册的完整能力归 ActionCatalog / ImplementationSet / PackLoader 管理；
## - 本资源仅声明允许玩家内容使用的子集、写入边界、共享事件与开放门锚点，供运行期权威核验与导出只读创作者快照 JSON。

const _RoomSchema := preload("../internal/room_schema.gd")

@export_group("Exploration & Portals")
## 允许玩家房间使用的探索模式 ID（"" 表示使用游戏当前配置的默认探索模式；具名模式须已在游戏候选清单中登记）。
@export var allowed_exploration_modes: PackedStringArray = PackedStringArray([""])
## 开放给玩家新房间挂载的独占门锚点字典：
## anchor_id -> { "host_map_id": String, "position": Vector2, "size": Vector2, "return_entry_id": String, "label": String }。
@export var open_portal_anchors: Dictionary = {}

@export_group("PackLoader Override Targets")
## 透传给 PackLoader 的 datapack 允许覆写目标（精确格式 "category/namespace:id"）。
@export var open_override_targets: PackedStringArray = PackedStringArray()
## 透传给 PackLoader 的 resourcepack 允许覆写资源 ID（格式 "namespace:id"）。
@export var open_resource_targets: PackedStringArray = PackedStringArray()

@export_group("Batch 2 Open Subsets")
## 玩家内容可用的白名单动作、战斗玩法与策略子集声明（"" 表示使用游戏当前配置的默认实现）。
@export var allowed_action_names: PackedStringArray = PackedStringArray([
	"set_flag",
	"clear_flag",
	"add_item",
	"remove_item",
	"set_room_value",
])
@export var allowed_battle_modes: PackedStringArray = PackedStringArray([""])
@export var allowed_damage_formulas: PackedStringArray = PackedStringArray([""])
@export var allowed_settlement_policies: PackedStringArray = PackedStringArray([""])

@export_group("Batch 2 Write Scope & Shared Events")
## 允许玩家内容通过 set_flag / clear_flag / pickup_flag / clear_flag 写入的跨命名空间旗标键。
@export var open_writable_flags: PackedStringArray = PackedStringArray()
## 允许玩家内容通过 set_room_value 写入的跨命名空间房间状态键。
@export var open_writable_room_keys: PackedStringArray = PackedStringArray()
## 允许玩家内容通过 add_item / remove_item / pickup_item_id 操作的跨命名空间共享物品（如 "base:herb"、"currency:gold"）。
@export var open_writable_items: PackedStringArray = PackedStringArray()
## 允许玩家交互点主动派发、多包任务共同监听的共享自定义任务事件（禁止保留标准前缀）。
@export var open_quest_events: PackedStringArray = PackedStringArray()
## 玩家单场遭遇所有敌人 exp_reward 总和上限（0 表示禁止玩家遭遇发放经验，负数表示不设上限）。
@export var max_player_encounter_exp: int = 10000
## 玩家单场遭遇所有敌人 gold_reward 总和上限（0 表示禁止玩家遭遇发放金币，负数表示不设上限）。
@export var max_player_encounter_gold: int = 10000

## 仅由 from_creator_snapshot() 填充的只读快照辅助表（供离线导出预检，绝不作为运行期授权依据）。
var _snapshot_action_schemas: Dictionary = {}
var _snapshot_action_schemas_complete: bool = false
var _snapshot_runtime_defaults: Dictionary = {}


## 从 RuntimeBootConfig 提取四项默认玩法/策略 ID，供 validate_against_runtime() 与 PackRoomRuntime 解析 "" 默认值。
static func defaults_from_boot_config(cfg: RuntimeBootConfig) -> Dictionary:
	if cfg == null:
		return {}
	return {
		"exploration_mode": String(cfg.default_exploration_mode_id),
		"battle_mode": String(cfg.default_battle_mode_id),
		"damage_formula": String(cfg.default_damage_formula_id),
		"settlement_policy": String(cfg.default_settlement_policy_id),
	}


## 登记一个由游戏作者在第一方宿主房间开放的独占门锚点。
func add_portal_anchor(
	anchor_id: String,
	host_map_id: String,
	position: Vector2,
	size: Vector2 = Vector2(44.0, 28.0),
	return_entry_id: String = "default",
	label: String = ""
) -> Error:
	if not _RoomSchema.is_valid_simple_id(anchor_id):
		return ERR_INVALID_PARAMETER
	if not _RoomSchema.is_valid_scoped_id(host_map_id):
		return ERR_INVALID_PARAMETER
	if not _RoomSchema.is_valid_simple_id(return_entry_id):
		return ERR_INVALID_PARAMETER
	if (
		is_nan(position.x) or is_inf(position.x)
		or is_nan(position.y) or is_inf(position.y)
		or is_nan(size.x) or is_inf(size.x) or size.x <= 0.0
		or is_nan(size.y) or is_inf(size.y) or size.y <= 0.0
	):
		return ERR_INVALID_PARAMETER
	open_portal_anchors[anchor_id] = {
		"host_map_id": host_map_id,
		"position": position,
		"size": size,
		"return_entry_id": return_entry_id,
		"label": label,
	}
	return OK


func has_portal_anchor(anchor_id: String) -> bool:
	return open_portal_anchors.has(anchor_id)


func get_portal_anchor(anchor_id: String) -> Dictionary:
	if not open_portal_anchors.has(anchor_id):
		return {}
	var raw: Variant = open_portal_anchors[anchor_id]
	if not (raw is Dictionary):
		return {}
	return (raw as Dictionary).duplicate(true)


func is_exploration_mode_allowed(mode_id: StringName) -> bool:
	return _contains_string(allowed_exploration_modes, String(mode_id))


func is_battle_mode_allowed(mode_id: StringName) -> bool:
	return _contains_string(allowed_battle_modes, String(mode_id))


func is_damage_formula_allowed(formula_id: StringName) -> bool:
	return _contains_string(allowed_damage_formulas, String(formula_id))


func is_settlement_policy_allowed(policy_id: StringName) -> bool:
	return _contains_string(allowed_settlement_policies, String(policy_id))


func is_capability_allowed(slot_key: String, cap_id: StringName) -> bool:
	match slot_key:
		"exploration_mode":
			return is_exploration_mode_allowed(cap_id)
		"battle_mode":
			return is_battle_mode_allowed(cap_id)
		"damage_formula":
			return is_damage_formula_allowed(cap_id)
		"settlement_policy":
			return is_settlement_policy_allowed(cap_id)
		_:
			return false


func is_action_allowed(action_name: String) -> bool:
	return _contains_string(allowed_action_names, action_name)


func is_override_target_open(exact_target: String) -> bool:
	return _contains_string(open_override_targets, exact_target)


func is_resource_target_open(resource_id: String) -> bool:
	return _contains_string(open_resource_targets, resource_id)


func is_writable_flag_open(flag_id: String) -> bool:
	return _contains_string(open_writable_flags, flag_id)


func is_writable_room_key_open(room_key: String) -> bool:
	return _contains_string(open_writable_room_keys, room_key)


func is_writable_item_open(item_id: String) -> bool:
	return _contains_string(open_writable_items, item_id)


func is_quest_event_open(event_id: String) -> bool:
	return _contains_string(open_quest_events, event_id)


func has_any_snapshot_action_schemas() -> bool:
	return not _snapshot_action_schemas.is_empty()


## 返回当前快照的 allowed_action_schemas 是否来源于完整 ActionCatalog（false 表示旧版部分字典或未提供 Schema）。
func is_snapshot_action_schemas_complete() -> bool:
	return _snapshot_action_schemas_complete


func has_snapshot_action_schema(action_name: String) -> bool:
	return _snapshot_action_schemas.has(action_name)


func get_snapshot_action_schema(action_name: String) -> Dictionary:
	if not _snapshot_action_schemas.has(action_name):
		return {}
	return (_snapshot_action_schemas[action_name] as Dictionary).duplicate(true)


func get_snapshot_runtime_defaults() -> Dictionary:
	return _snapshot_runtime_defaults.duplicate(true)


## 校验作者开放声明中的每一项玩法/策略、自定义默认值、门锚点、开放写目标与动作均与运行期实际注册能力一致。
func validate_against_runtime(
	exploration_modes: ImplementationSet = null,
	action_catalog: ActionCatalog = null,
	battle_modes: ImplementationSet = null,
	damage_formulas: ImplementationSet = null,
	settlement_policies: ImplementationSet = null,
	runtime_defaults: Dictionary = {}
) -> Array[Dictionary]:
	var diags: Array[Dictionary] = []

	_validate_mode_slot(
		allowed_exploration_modes,
		exploration_modes,
		String(runtime_defaults.get("exploration_mode", "")),
		"allowed_exploration_modes",
		"探索模式",
		"UNREGISTERED_OPEN_MODE",
		diags
	)
	_validate_mode_slot(
		allowed_battle_modes,
		battle_modes,
		String(runtime_defaults.get("battle_mode", "")),
		"allowed_battle_modes",
		"战斗玩法",
		"UNREGISTERED_OPEN_BATTLE_MODE",
		diags
	)
	_validate_mode_slot(
		allowed_damage_formulas,
		damage_formulas,
		String(runtime_defaults.get("damage_formula", "")),
		"allowed_damage_formulas",
		"伤害公式",
		"UNREGISTERED_OPEN_DAMAGE_FORMULA",
		diags
	)
	_validate_mode_slot(
		allowed_settlement_policies,
		settlement_policies,
		String(runtime_defaults.get("settlement_policy", "")),
		"allowed_settlement_policies",
		"结算策略",
		"UNREGISTERED_OPEN_SETTLEMENT_POLICY",
		diags
	)

	for anchor_key in open_portal_anchors:
		var aid := String(anchor_key)
		var spec_raw: Variant = open_portal_anchors[anchor_key]
		if not _RoomSchema.is_valid_simple_id(aid) or not (spec_raw is Dictionary):
			diags.append(_RoomSchema.make_diag("error", "INVALID_MANIFEST_ANCHOR", "门锚点定义非法：%s" % aid, "", "open_portal_anchors"))
			continue
		var spec := spec_raw as Dictionary
		var hmap_raw: Variant = spec.get("host_map_id", "")
		var ret_raw: Variant = spec.get("return_entry_id", "default")
		var pos_raw: Variant = spec.get("position", null)
		var sz_raw: Variant = spec.get("size", null)
		if (
			not (hmap_raw is String) or not _RoomSchema.is_valid_scoped_id(String(hmap_raw))
			or not (ret_raw is String) or not _RoomSchema.is_valid_simple_id(String(ret_raw))
			or not (pos_raw is Vector2) or not (sz_raw is Vector2)
		):
			diags.append(_RoomSchema.make_diag("error", "INVALID_MANIFEST_ANCHOR", "门锚点 %s 的宿主地图、返回出生点、位置或尺寸类型非法。" % aid, "", "open_portal_anchors." + aid))
			continue
		var p: Vector2 = pos_raw as Vector2
		var s: Vector2 = sz_raw as Vector2
		if (
			not is_finite(p.x) or not is_finite(p.y)
			or not is_finite(s.x) or not is_finite(s.y)
			or s.x <= 0.0 or s.y <= 0.0
		):
			diags.append(_RoomSchema.make_diag("error", "INVALID_MANIFEST_ANCHOR", "门锚点 %s 的位置或尺寸必须为有限正值。" % aid, "", "open_portal_anchors." + aid))
			continue
		if spec.has("label") and not (spec["label"] is String):
			diags.append(_RoomSchema.make_diag("error", "INVALID_MANIFEST_ANCHOR", "门锚点 %s 的 label 必须为字符串。" % aid, "", "open_portal_anchors." + aid))

	for pair in [
		[open_writable_flags, "open_writable_flags"],
		[open_writable_room_keys, "open_writable_room_keys"],
		[open_writable_items, "open_writable_items"],
	]:
		var arr := pair[0] as PackedStringArray
		var fname := String(pair[1])
		for raw_s in arr:
			var s := String(raw_s)
			if s.is_empty() or s.strip_edges() != s or s.length() > 128:
				diags.append(_RoomSchema.make_diag("error", "INVALID_OPEN_WRITE_TARGET", "%s 包含非法目标：%s" % [fname, s], "", fname))
			elif fname == "open_writable_items" and not _RoomSchema.is_valid_scoped_id(s):
				diags.append(_RoomSchema.make_diag("error", "INVALID_OPEN_WRITE_TARGET", "open_writable_items 条目必须为合法 namespace:local_id：%s" % s, "", fname))

	for ev in open_quest_events:
		var evs := String(ev)
		if evs.is_empty() or evs.strip_edges() != evs or evs.length() > 128:
			diags.append(_RoomSchema.make_diag("error", "INVALID_OPEN_QUEST_EVENT", "open_quest_events 包含空值或非法空白事件名：%s" % evs, "", "open_quest_events"))
		elif _is_reserved_standard_event(evs):
			diags.append(_RoomSchema.make_diag("error", "INVALID_OPEN_QUEST_EVENT", "open_quest_events 禁止开放保留标准事件前缀：%s" % evs, "", "open_quest_events"))

	for act in allowed_action_names:
		var act_name := String(act)
		if act_name.is_empty() or act_name.strip_edges() != act_name:
			diags.append(_RoomSchema.make_diag("error", "INVALID_MANIFEST_ACTION", "开放动作名不能为空或含空白：%s" % act_name, "", "allowed_action_names"))
			continue
		if action_catalog != null and not action_catalog.has_action(act_name):
			diags.append(_RoomSchema.make_diag(
				"error",
				"UNREGISTERED_OPEN_ACTION",
				"开放清单声明了未在 ActionCatalog 中注册的动作：%s" % act_name,
				"",
				"allowed_action_names"
			))

	return diags


## 导出供外部创作者与无头导出器消费的只读能力快照 JSON 字典（运行期不作为授权依据）。
## action_source 支持直接传入 ActionCatalog（推荐，以单一真值源自动导出全部已开放内置/自定义/无参动作 Schema），
## 亦向后兼容旧版传入 Dictionary（动作名 -> Schema 字典）。
func export_creator_snapshot(
	engine_version: String = "0.1.0",
	action_source: Variant = null,
	runtime_defaults: Dictionary = {}
) -> Dictionary:
	var anchors_out: Dictionary = {}
	var anchor_keys: Array[String] = []
	for k in open_portal_anchors:
		anchor_keys.append(String(k))
	anchor_keys.sort()
	for aid in anchor_keys:
		var spec := open_portal_anchors[aid] as Dictionary
		var pos: Vector2 = spec.get("position", Vector2.ZERO)
		var sz: Vector2 = spec.get("size", Vector2(44.0, 28.0))
		anchors_out[aid] = {
			"host_map_id": String(spec.get("host_map_id", "")),
			"position": [pos.x, pos.y],
			"size": [sz.x, sz.y],
			"return_entry_id": String(spec.get("return_entry_id", "default")),
			"label": String(spec.get("label", "")),
		}

	var action_schemas_out: Dictionary = {}
	if action_source is ActionCatalog:
		var catalog := action_source as ActionCatalog
		for act_name_raw in allowed_action_names:
			var act_name := String(act_name_raw)
			# 配合 has_action() 精确区分“已注册无参数动作（{}）”与“未注册动作（省略）”
			if catalog.has_action(act_name):
				action_schemas_out[act_name] = catalog.get_action_schema(act_name)
	elif action_source is Dictionary:
		var custom_dict := action_source as Dictionary
		for act_name_raw in allowed_action_names:
			var act_name := String(act_name_raw)
			if custom_dict.has(act_name) and custom_dict[act_name] is Dictionary:
				action_schemas_out[act_name] = (custom_dict[act_name] as Dictionary).duplicate(true)

	var defaults_out := {
		"exploration_mode": String(runtime_defaults.get("exploration_mode", "")),
		"battle_mode": String(runtime_defaults.get("battle_mode", "")),
		"damage_formula": String(runtime_defaults.get("damage_formula", "")),
		"settlement_policy": String(runtime_defaults.get("settlement_policy", "")),
	}

	return {
		"schema_version": 1,
		"read_only_snapshot": true,
		"engine_version": engine_version,
		"allowed_exploration_modes": Array(allowed_exploration_modes),
		"open_portal_anchors": anchors_out,
		"open_override_targets": Array(open_override_targets),
		"open_resource_targets": Array(open_resource_targets),
		"allowed_action_names": Array(allowed_action_names),
		"allowed_action_schemas": action_schemas_out,
		"action_schemas_complete": (action_source is ActionCatalog),
		"allowed_battle_modes": Array(allowed_battle_modes),
		"allowed_damage_formulas": Array(allowed_damage_formulas),
		"allowed_settlement_policies": Array(allowed_settlement_policies),
		"open_writable_flags": Array(open_writable_flags),
		"open_writable_room_keys": Array(open_writable_room_keys),
		"open_writable_items": Array(open_writable_items),
		"open_quest_events": Array(open_quest_events),
		"max_player_encounter_exp": max_player_encounter_exp,
		"max_player_encounter_gold": max_player_encounter_gold,
		"runtime_defaults": defaults_out,
	}


## 从只读创作者快照 JSON 恢复一份预校验清单（仅供编辑器/无头导出器提前提示，运行期须始终使用游戏自身持有的清单）。
## 任意字段类型不合法或缺少 schema_version 时严格返回 null（Fail-Closed）。
static func from_creator_snapshot(snapshot: Dictionary) -> PackCapabilityManifest:
	if not (snapshot is Dictionary) or snapshot.is_empty():
		return null
	var sv := _RoomSchema.as_exact_int(snapshot.get("schema_version", null))
	if not bool(sv["ok"]) or int(sv["value"]) != 1:
		return null

	var m := PackCapabilityManifest.new()
	var exp_modes := _parse_string_array(snapshot.get("allowed_exploration_modes", null), true)
	if not bool(exp_modes["ok"]):
		return null
	m.allowed_exploration_modes = exp_modes["value"] as PackedStringArray

	var ov := _parse_string_array(snapshot.get("open_override_targets", []), false)
	if not bool(ov["ok"]):
		return null
	m.open_override_targets = ov["value"] as PackedStringArray

	var res_ov := _parse_string_array(snapshot.get("open_resource_targets", []), false)
	if not bool(res_ov["ok"]):
		return null
	m.open_resource_targets = res_ov["value"] as PackedStringArray

	if snapshot.has("allowed_action_names"):
		var acts := _parse_string_array(snapshot["allowed_action_names"], true)
		if not bool(acts["ok"]):
			return null
		m.allowed_action_names = acts["value"] as PackedStringArray
	if snapshot.has("allowed_battle_modes"):
		var bm := _parse_string_array(snapshot["allowed_battle_modes"], true)
		if not bool(bm["ok"]):
			return null
		m.allowed_battle_modes = bm["value"] as PackedStringArray
	if snapshot.has("allowed_damage_formulas"):
		var df := _parse_string_array(snapshot["allowed_damage_formulas"], true)
		if not bool(df["ok"]):
			return null
		m.allowed_damage_formulas = df["value"] as PackedStringArray
	if snapshot.has("allowed_settlement_policies"):
		var sp := _parse_string_array(snapshot["allowed_settlement_policies"], true)
		if not bool(sp["ok"]):
			return null
		m.allowed_settlement_policies = sp["value"] as PackedStringArray

	for pair in [
		["open_writable_flags", "open_writable_flags"],
		["open_writable_room_keys", "open_writable_room_keys"],
		["open_writable_items", "open_writable_items"],
		["open_quest_events", "open_quest_events"],
	]:
		var sk := String(pair[0])
		if snapshot.has(sk):
			var parsed_arr := _parse_string_array(snapshot[sk], true)
			if not bool(parsed_arr["ok"]):
				return null
			m.set(sk, parsed_arr["value"] as PackedStringArray)

	if snapshot.has("max_player_encounter_exp"):
		var exp_cap := _RoomSchema.as_exact_int(snapshot["max_player_encounter_exp"])
		if not bool(exp_cap["ok"]):
			return null
		m.max_player_encounter_exp = int(exp_cap["value"])
	if snapshot.has("max_player_encounter_gold"):
		var gold_cap := _RoomSchema.as_exact_int(snapshot["max_player_encounter_gold"])
		if not bool(gold_cap["ok"]):
			return null
		m.max_player_encounter_gold = int(gold_cap["value"])

	if snapshot.has("allowed_action_schemas"):
		var schemas_raw: Variant = snapshot["allowed_action_schemas"]
		if not (schemas_raw is Dictionary):
			return null
		var restored_schemas: Dictionary = {}
		for act_k in (schemas_raw as Dictionary):
			if not (act_k is String):
				return null
			var sc_raw: Variant = (schemas_raw as Dictionary)[act_k]
			if not (sc_raw is Dictionary):
				return null
			var clean_sc: Dictionary = {}
			for pk in (sc_raw as Dictionary):
				if not (pk is String) or String(pk).strip_edges().is_empty():
					return null
				var pspec_raw: Variant = (sc_raw as Dictionary)[pk]
				if not (pspec_raw is Dictionary):
					return null
				var pspec := pspec_raw as Dictionary
				var t_raw: Variant = pspec.get("type", "")
				var req_raw: Variant = pspec.get("required", true)
				if not (t_raw is String) or not ActionCatalog.ALLOWED_TYPES.has(String(t_raw)) or not (req_raw is bool):
					return null
				clean_sc[String(pk)] = {"type": String(t_raw), "required": bool(req_raw)}
			restored_schemas[String(act_k)] = clean_sc
		m._snapshot_action_schemas = restored_schemas

	if snapshot.has("action_schemas_complete"):
		if not (snapshot["action_schemas_complete"] is bool):
			return null
		m._snapshot_action_schemas_complete = bool(snapshot["action_schemas_complete"])
	else:
		m._snapshot_action_schemas_complete = false

	if snapshot.has("runtime_defaults"):
		var rd_raw: Variant = snapshot["runtime_defaults"]
		if not (rd_raw is Dictionary):
			return null
		var restored_defs: Dictionary = {}
		for dk in (rd_raw as Dictionary):
			if not (dk is String) or not _RoomSchema.RUNTIME_DEFAULT_KEYS.has(String(dk)):
				return null
			var dv: Variant = (rd_raw as Dictionary)[dk]
			if not (dv is String):
				return null
			restored_defs[String(dk)] = String(dv)
		m._snapshot_runtime_defaults = restored_defs

	var anchors_raw: Variant = snapshot.get("open_portal_anchors", {})
	if not (anchors_raw is Dictionary):
		return null
	for aid_key in (anchors_raw as Dictionary):
		if not (aid_key is String):
			return null
		var spec_raw: Variant = (anchors_raw as Dictionary)[aid_key]
		if not (spec_raw is Dictionary):
			return null
		var spec := spec_raw as Dictionary
		var host_raw: Variant = spec.get("host_map_id", "")
		var ret_raw: Variant = spec.get("return_entry_id", "default")
		var lbl_raw: Variant = spec.get("label", "")
		var pos_raw: Variant = spec.get("position", null)
		var sz_raw: Variant = spec.get("size", null)
		if (
			not (host_raw is String) or not (ret_raw is String) or not (lbl_raw is String)
			or not (pos_raw is Array) or (pos_raw as Array).size() != 2
			or not (sz_raw is Array) or (sz_raw as Array).size() != 2
		):
			return null
		var px := _RoomSchema.as_finite_float((pos_raw as Array)[0])
		var py := _RoomSchema.as_finite_float((pos_raw as Array)[1])
		var sx := _RoomSchema.as_finite_float((sz_raw as Array)[0])
		var sy := _RoomSchema.as_finite_float((sz_raw as Array)[1])
		if not bool(px["ok"]) or not bool(py["ok"]) or not bool(sx["ok"]) or not bool(sy["ok"]):
			return null
		if m.add_portal_anchor(
			String(aid_key),
			String(host_raw),
			Vector2(float(px["value"]), float(py["value"])),
			Vector2(float(sx["value"]), float(sy["value"])),
			String(ret_raw),
			String(lbl_raw)
		) != OK:
			return null
	return m


func _validate_mode_slot(
	allowed_list: PackedStringArray,
	choices: ImplementationSet,
	configured_default: String,
	field_name: String,
	label: String,
	unreg_code: String,
	diags: Array[Dictionary]
) -> void:
	for m in allowed_list:
		var ms := String(m)
		if ms.strip_edges() != ms:
			diags.append(_RoomSchema.make_diag("error", "INVALID_MANIFEST_MODE", "开放 %s 名称含非法空白：%s" % [label, ms], "", field_name))
			continue
		if choices != null:
			if choices.select(StringName(ms)) == null:
				diags.append(_RoomSchema.make_diag(
					"error",
					unreg_code,
					"开放清单声明了未在游戏运行时登记的 %s：%s" % [label, ms if not ms.is_empty() else "<default>"],
					"",
					field_name
				))
		elif not ms.is_empty():
			diags.append(_RoomSchema.make_diag(
				"error",
				unreg_code,
				"当前未装配具名 %s 候选清单，但开放清单声明了具名项：%s" % [label, ms],
				"",
				field_name
			))

	if configured_default.strip_edges() != configured_default:
		diags.append(_RoomSchema.make_diag("error", "INVALID_RUNTIME_DEFAULT", "游戏配置的默认 %s 包含非法空白：%s" % [label, configured_default], "", field_name))
		return
	if not configured_default.is_empty():
		if choices == null:
			diags.append(_RoomSchema.make_diag(
				"error",
				"UNREGISTERED_DEFAULT_CAPABILITY",
				"游戏为 %s 配置了具名默认实现 '%s'，但未传入对应候选清单（若使用 setup_from_runtime 请一并传入 boot_config）。" % [label, configured_default],
				"",
				field_name
			))
		elif choices.select(StringName(configured_default)) == null:
			diags.append(_RoomSchema.make_diag(
				"error",
				"UNREGISTERED_DEFAULT_CAPABILITY",
				"游戏为 %s 配置的具名默认实现 '%s' 未在对应候选清单中登记。" % [label, configured_default],
				"",
				field_name
			))
		if _contains_string(allowed_list, "") and not _contains_string(allowed_list, configured_default):
			diags.append(_RoomSchema.make_diag(
				"error",
				"CONFLICTING_DEFAULT_CAPABILITY",
				"游戏为 %s 配置了具名默认实现 '%s'，同时 %s 允许玩家使用默认（\"\"）却未显式开放 '%s'；请将其加入开放清单或移除 \"\"。" % [label, configured_default, field_name, configured_default],
				"",
				field_name
			))


static func _contains_string(arr: PackedStringArray, target: String) -> bool:
	for item in arr:
		if String(item) == target:
			return true
	return false


static func _is_reserved_standard_event(event_id: String) -> bool:
	for prefix in _RoomSchema.RESERVED_STANDARD_EVENT_PREFIXES:
		if event_id.begins_with(prefix):
			return true
	return false


static func _parse_string_array(raw: Variant, required: bool) -> Dictionary:
	if raw == null and not required:
		return {"ok": true, "value": PackedStringArray()}
	if not (raw is Array):
		return {"ok": false, "value": PackedStringArray()}
	var out: Array[String] = []
	for item in (raw as Array):
		if not (item is String):
			return {"ok": false, "value": PackedStringArray()}
		out.append(String(item))
	return {"ok": true, "value": PackedStringArray(out)}
