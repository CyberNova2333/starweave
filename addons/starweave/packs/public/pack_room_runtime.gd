# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name PackRoomRuntime
extends RefCounted
## 玩家内容包运行期权威校验、房间重建注册与独占门锚点挂载辅助（Step 5D 批 1 + 批 2A）。
## - 以游戏自身持有的 PackCapabilityManifest 为唯一授权权威，不信任外部快照；
## - 仅对玩家提供的内容（owner != "base"）应用玩家包限制，第一方原生内容不受限制；
## - 批 2A 扩展至全类别（items / characters / dialogues / quests / encounters / rooms / resources）
##   的最终合并权威核验、自定义默认玩法解析与跨类别引用检查；
## - 独占门锚点冲突严格按 ContentRegistry.get_datapacks() 实际玩家加载序裁决（后加载包覆盖先加载包并输出冲突诊断）。

const _RoomSchema := preload("../internal/room_schema.gd")
const _ContentRules := preload("../internal/pack_content_rules.gd")

var _active_anchors_by_host: Dictionary = {}
var _active_anchors_by_id: Dictionary = {}
var _last_diagnostics: Array[Dictionary] = []
var _decode_ctx: Dictionary = PackPresentationHelper.create_decode_context()


## 推荐的一行接入入口：直接从已启动的 GameRuntime 读取权威 ContentRegistry、ExplorationRunner、BattleRunner 与 ActionCatalog，
## 并从 Runner 读取四项真实默认 ID（传入 boot_config 时一并读取自定义候选清单并交叉核验默认值一致性，杜绝双份配置漂移）。
func setup_from_runtime(
	runtime: GameRuntime,
	manifest: PackCapabilityManifest,
	boot_config: RuntimeBootConfig = null
) -> Dictionary:
	if runtime == null or not is_instance_valid(runtime) or not runtime.is_booted():
		var diags: Array[Dictionary] = [_RoomSchema.make_diag("error", "INVALID_ARGUMENTS", "setup_from_runtime 需要已启动的 GameRuntime 实例。")]
		_last_diagnostics = diags
		return {"ok": false, "registered_rooms": PackedStringArray(), "active_anchors": {}, "diagnostics": diags}
	var exp_set: ImplementationSet = boot_config.exploration_mode_set if boot_config != null else null
	var bat_set: ImplementationSet = boot_config.battle_mode_set if boot_config != null else null
	var dmg_set: ImplementationSet = boot_config.damage_formula_set if boot_config != null else null
	var pol_set: ImplementationSet = boot_config.settlement_policy_set if boot_config != null else null
	var cfg_defaults: Dictionary = PackCapabilityManifest.defaults_from_boot_config(boot_config) if boot_config != null else {}
	return setup_player_rooms(
		runtime.content_registry,
		runtime.exploration,
		manifest,
		exp_set,
		runtime.action_catalog,
		bat_set,
		dmg_set,
		pol_set,
		cfg_defaults,
		runtime.battle
	)


## 校验 ContentRegistry 中全部玩家内容（全类别）与玩家房间、裁决独占门锚点、重建原生 PackedScene 并原子注册至 ExplorationRunner。
## - 始终从已传入的 ExplorationRunner（及可选 BattleRunner）读取权威默认实现 ID，并与显式传入的 runtime_defaults 交叉校验；
## - 仅纯房间包（不涉战斗遭遇且未传战斗候选清单）继续兼容批 1 四参调用，且自动核验真实默认探索模式；
## - 含玩家遭遇或涉战配置时，须传入 BattleRunner（或使用 setup_from_runtime）或在 runtime_defaults 中显式提供三项战斗默认键，绝不静默假定内置默认。
## 返回 { "ok": bool, "registered_rooms": PackedStringArray, "active_anchors": Dictionary, "diagnostics": Array[Dictionary] }。
func setup_player_rooms(
	registry: ContentRegistry,
	exploration: ExplorationRunner,
	manifest: PackCapabilityManifest,
	exploration_mode_set: ImplementationSet = null,
	action_catalog: ActionCatalog = null,
	battle_mode_set: ImplementationSet = null,
	damage_formula_set: ImplementationSet = null,
	settlement_policy_set: ImplementationSet = null,
	runtime_defaults: Dictionary = {},
	battle: BattleRunner = null
) -> Dictionary:
	var diags: Array[Dictionary] = []
	if registry == null or exploration == null or not is_instance_valid(exploration) or manifest == null:
		diags.append(_RoomSchema.make_diag("error", "INVALID_ARGUMENTS", "setup_player_rooms 缺少有效的 ContentRegistry、ExplorationRunner 或 PackCapabilityManifest。"))
		_last_diagnostics = diags
		return {"ok": false, "registered_rooms": PackedStringArray(), "active_anchors": {}, "diagnostics": diags}
	if battle != null and not is_instance_valid(battle):
		diags.append(_RoomSchema.make_diag("error", "INVALID_ARGUMENTS", "传入的 BattleRunner 实例已失效。"))
		_last_diagnostics = diags
		return {"ok": false, "registered_rooms": PackedStringArray(), "active_anchors": {}, "diagnostics": diags}

	# 0. 解析并交叉核验权威默认实现 ID（ExplorationRunner / BattleRunner 为唯一真值源，杜绝旧四参调用或过期字典漂移）
	var needs_combat_defaults := _registry_has_player_combat_usage(registry)
	var effective_defaults := _resolve_authoritative_defaults(
		exploration,
		battle,
		battle_mode_set,
		damage_formula_set,
		settlement_policy_set,
		runtime_defaults,
		needs_combat_defaults,
		diags
	)
	if _has_errors(diags):
		_last_diagnostics = diags
		return {"ok": false, "registered_rooms": PackedStringArray(), "active_anchors": {}, "diagnostics": diags}

	# 1. 先核验作者开放清单本身与游戏运行期实际注册能力及真实默认值一致（Fail-Closed）
	for md in manifest.validate_against_runtime(
		exploration_mode_set,
		action_catalog,
		battle_mode_set,
		damage_formula_set,
		settlement_policy_set,
		effective_defaults
	):
		diags.append(md)
	if _has_errors(diags):
		_last_diagnostics = diags
		return {"ok": false, "registered_rooms": PackedStringArray(), "active_anchors": {}, "diagnostics": diags}

	# 1b. 核验 ContentRegistry 中所有跨命名空间覆写资源均在运行期权威 PackCapabilityManifest 中开放（先于任何贴图解码）
	for res_id in registry.list_resource_ids():
		var res_owner := registry.get_resource_owner(res_id)
		if res_owner.is_empty() or res_owner == "base":
			continue
		if res_id.get_slice(":", 0) != res_owner and not manifest.is_resource_target_open(res_id):
			diags.append(_make_room_diag(
				"error",
				"RESOURCE_OVERRIDE_NOT_ALLOWED",
				"资源包 %s 覆写了资源 %s，但该目标未在游戏权威 PackCapabilityManifest 中开放。" % [res_owner, res_id],
				res_owner,
				"",
				"open_resource_targets"
			))
	if _has_errors(diags):
		_last_diagnostics = diags
		return {"ok": false, "registered_rooms": PackedStringArray(), "active_anchors": {}, "diagnostics": diags}

	# 2. 按 ContentRegistry.get_datapacks() 建立玩家实际加载顺序表与声明依赖表
	var pack_order: Dictionary = {"base": -1}
	var deps_by_pack: Dictionary = {}
	var datapacks := registry.get_datapacks()
	for i in range(datapacks.size()):
		var desc := datapacks[i]
		pack_order[desc.id] = i
		var dep_map: Dictionary = {}
		for dep_raw in desc.dependencies:
			if dep_raw is Dictionary and (dep_raw as Dictionary).has("id"):
				dep_map[String((dep_raw as Dictionary)["id"])] = true
		deps_by_pack[desc.id] = dep_map

	var player_room_ids: Array[String] = []
	var batch_player_rooms: Dictionary = {}
	var known_entries_by_map: Dictionary = {}
	for rid in registry.list_entry_ids("rooms"):
		var r_owner := registry.get_entry_owner("rooms", rid)
		if r_owner != "base":
			player_room_ids.append(rid)
			batch_player_rooms[rid] = true
		var r_dict := registry.get_entry("rooms", rid)
		var entry_set := _extract_known_entry_ids(r_dict)
		if not entry_set.is_empty():
			known_entries_by_map[rid] = entry_set

	var currency_ids := _collect_known_currency_ids(settlement_policy_set, manifest, effective_defaults)
	var has_char_catalog := not registry.list_entry_ids("characters").is_empty()

	# 2b. 批 2A：全类别（items / characters / dialogues / quests / encounters）运行期权威校验与最终合并引用核验
	_validate_non_room_player_entries(
		registry,
		exploration,
		batch_player_rooms,
		deps_by_pack,
		currency_ids,
		has_char_catalog,
		manifest,
		action_catalog,
		battle_mode_set,
		damage_formula_set,
		settlement_policy_set,
		effective_defaults,
		diags
	)

	# 3. 逐个玩家房间完成 Schema 校验、授权范围校验、出口/遭遇区/交互点校验与门锚点候选收集
	var pending_scenes: Array[Dictionary] = []
	var anchor_candidates: Dictionary = {}
	var same_pack_anchor_seen: Dictionary = {}
	var shared_tex_ctx := PackPresentationHelper.create_decode_context()

	for room_id in player_room_ids:
		var owner := registry.get_entry_owner("rooms", room_id)
		var room_dict := registry.get_entry("rooms", room_id)

		if room_id.get_slice(":", 0) != owner and not manifest.is_override_target_open("rooms/" + room_id):
			diags.append(_make_room_diag(
				"error",
				"OVERRIDE_NOT_ALLOWED",
				"玩家包 %s 覆写了房间 %s，但该目标未在游戏权威 PackCapabilityManifest 中开放。" % [owner, room_id],
				owner,
				room_id,
				"id"
			))
			continue

		var schema_res := _RoomSchema.validate_room_dict(room_dict)
		if not bool(schema_res["ok"]):
			for sd in (schema_res["diagnostics"] as Array):
				var tagged := (sd as Dictionary).duplicate(true)
				tagged["pack_id"] = owner
				tagged["room_id"] = room_id
				diags.append(tagged)
			continue

		# 纠偏一：统一解析并核验房间探索模式（"" 解析至真实 effective_defaults["exploration_mode"]）
		var mode_str := String(room_dict.get("exploration_mode_id", ""))
		if not _ContentRules.validate_capability_selection(
			mode_str,
			"exploration_mode",
			manifest,
			exploration_mode_set,
			effective_defaults,
			owner,
			room_id,
			"exploration_mode_id",
			diags,
			false
		):
			continue
		var mode_sn := StringName(mode_str)

		# 校验房间内所有出口的目标地图、目标出生点、mode_override 与条件门引用
		var portals_ok := true
		for p_raw in (room_dict.get("portals", []) as Array):
			var pd := p_raw as Dictionary
			var pname := String(pd.get("name", ""))
			var tmap := String(pd.get("target_map_id", ""))
			var tentry := String(pd.get("target_entry_id", "default"))
			if not _is_target_map_available(tmap, exploration, batch_player_rooms):
				diags.append(_make_portal_diag(
					"error",
					"INVALID_PORTAL_TARGET_MAP",
					"玩家房间 %s（包 %s）的出口 '%s' 指向未注册实际场景的不可用目标地图 '%s'。" % [room_id, owner, pname, tmap],
					owner,
					room_id,
					pname,
					tmap,
					tentry,
					"portals.target_map_id"
				))
				portals_ok = false
			elif not tentry.is_empty() and known_entries_by_map.has(tmap) and not (known_entries_by_map[tmap] as Dictionary).has(tentry):
				diags.append(_make_portal_diag(
					"error",
					"INVALID_PORTAL_TARGET_ENTRY",
					"玩家房间 %s（包 %s）的出口 '%s' 指向目标地图 %s 中不存在的出生点 '%s'。" % [room_id, owner, pname, tmap, tentry],
					owner,
					room_id,
					pname,
					tmap,
					tentry,
					"portals.target_entry_id"
				))
				portals_ok = false
			var pmode := String(pd.get("mode_override", ""))
			if not pmode.is_empty():
				if not _ContentRules.validate_capability_selection(
					pmode,
					"exploration_mode",
					manifest,
					exploration_mode_set,
					effective_defaults,
					owner,
					room_id,
					"portals.mode_override",
					diags,
					false
				):
					portals_ok = false
			if pd.has("condition") and pd["condition"] is Dictionary:
				if not _validate_condition_references(
					pd["condition"] as Dictionary,
					registry,
					exploration,
					batch_player_rooms,
					currency_ids,
					has_char_catalog,
					owner,
					room_id,
					"portals.%s.condition" % pname,
					diags
				):
					portals_ok = false
		if not portals_ok:
			continue

		# 校验房间内遭遇区域 encounter_zones
		var zones_ok := true
		for z_raw in (room_dict.get("encounter_zones", []) as Array):
			var zd := z_raw as Dictionary
			var zname := String(zd.get("name", ""))
			var enc_id := String(zd.get("encounter_id", ""))
			if not registry.has_entry("encounters", enc_id):
				diags.append(_make_room_diag(
					"error",
					"UNRESOLVED_ENCOUNTER_REFERENCE",
					"玩家房间 %s（包 %s）的遭遇区域 '%s' 引用了不存在的遭遇 '%s'。" % [room_id, owner, zname, enc_id],
					owner,
					room_id,
					"encounter_zones.encounter_id"
				))
				zones_ok = false
			var zone_bm := String(zd.get("battle_mode_id", ""))
			if registry.has_entry("encounters", enc_id):
				# 问题二：统一核验被引用遭遇（含第一方、依赖包与覆写后遭遇）最终生效的三类战斗扩展点
				if not _ContentRules.validate_encounter_capabilities(
					registry.get_entry("encounters", enc_id),
					zone_bm,
					manifest,
					battle_mode_set,
					damage_formula_set,
					settlement_policy_set,
					effective_defaults,
					owner,
					room_id,
					"encounter_zones." + zname,
					diags,
					false
				):
					zones_ok = false
			elif not zone_bm.is_empty():
				if not _ContentRules.validate_capability_selection(
					zone_bm,
					"battle_mode",
					manifest,
					battle_mode_set,
					effective_defaults,
					owner,
					room_id,
					"encounter_zones.%s.battle_mode_id" % zname,
					diags,
					false
				):
					zones_ok = false
			var z_clear := String(zd.get("clear_flag", ""))
			if not z_clear.is_empty():
				if not _ContentRules.validate_flag_write(z_clear, owner, manifest, diags, room_id, "encounter_zones.%s.clear_flag" % zname, false):
					zones_ok = false
			if zd.has("condition") and zd["condition"] is Dictionary:
				if not _validate_condition_references(
					zd["condition"] as Dictionary,
					registry,
					exploration,
					batch_player_rooms,
					currency_ids,
					has_char_catalog,
					owner,
					room_id,
					"encounter_zones.%s.condition" % zname,
					diags
				):
					zones_ok = false
		if not zones_ok:
			continue

		# 校验房间内交互点（任务事件归属、对话引用、一次性拾取写范围与物品引用、遭遇与条件引用）
		var inter_ok := true
		for i_raw in (room_dict.get("interactables", []) as Array):
			var idict := i_raw as Dictionary
			var iid := String(idict.get("id", ""))
			var qev := String(idict.get("quest_event_id", ""))
			if not qev.is_empty():
				if not _ContentRules.validate_produced_quest_event(qev, owner, manifest, diags, room_id, "interactables.%s.quest_event_id" % iid, false):
					inter_ok = false
			var dlg_id := String(idict.get("dialogue_id", ""))
			if not dlg_id.is_empty():
				if not registry.has_entry("dialogues", dlg_id):
					diags.append(_make_room_diag(
						"error",
						"UNRESOLVED_DIALOGUE_REFERENCE",
						"玩家房间 %s（包 %s）的交互点 '%s' 引用了不存在的对话 '%s'。" % [room_id, owner, iid, dlg_id],
						owner,
						room_id,
						"interactables.%s.dialogue_id" % iid
					))
					inter_ok = false
				else:
					var cue := String(idict.get("dialogue_cue", "start")).strip_edges()
					if cue.is_empty():
						cue = "start"
					var dlg_entry := registry.get_entry("dialogues", dlg_id)
					var nodes_raw: Variant = dlg_entry.get("nodes", {})
					if not (nodes_raw is Dictionary) or not (nodes_raw as Dictionary).has(cue):
						diags.append(_make_room_diag(
							"error",
							"UNRESOLVED_DIALOGUE_CUE",
							"玩家房间 %s 的交互点 '%s' 引用了对话 '%s' 中不存在的入口节点 '%s'。" % [room_id, iid, dlg_id, cue],
							owner,
							room_id,
							"interactables.%s.dialogue_cue" % iid
						))
						inter_ok = false

			var ep_raw: Variant = idict.get("extra_payload", {})
			if ep_raw is Dictionary:
				var ep := ep_raw as Dictionary
				var pickup_item := String(ep.get("pickup_item_id", "")) if ep.get("pickup_item_id", "") is String else ""
				if not pickup_item.is_empty():
					if not _ContentRules.validate_item_write(pickup_item, owner, manifest, diags, room_id, "interactables.%s.extra_payload.pickup_item_id" % iid, false):
						inter_ok = false
					elif not _is_known_item_or_currency(pickup_item, registry, currency_ids):
						diags.append(_make_room_diag(
							"error",
							"UNRESOLVED_ITEM_REFERENCE",
							"玩家房间 %s 的交互点 '%s' 拾取引用了不存在的物品 '%s'。" % [room_id, iid, pickup_item],
							owner,
							room_id,
							"interactables.%s.extra_payload.pickup_item_id" % iid
						))
						inter_ok = false
				var pickup_flag := String(ep.get("pickup_flag", "")) if ep.get("pickup_flag", "") is String else ""
				if not pickup_flag.is_empty():
					if not _ContentRules.validate_flag_write(pickup_flag, owner, manifest, diags, room_id, "interactables.%s.extra_payload.pickup_flag" % iid, false):
						inter_ok = false
				var clear_flag := String(ep.get("clear_flag", "")) if ep.get("clear_flag", "") is String else ""
				if not clear_flag.is_empty():
					if not _ContentRules.validate_flag_write(clear_flag, owner, manifest, diags, room_id, "interactables.%s.extra_payload.clear_flag" % iid, false):
						inter_ok = false
				var enc_id := String(ep.get("encounter_id", "")) if ep.get("encounter_id", "") is String else ""
				var bm_str := String(ep.get("battle_mode_id", "")) if ep.get("battle_mode_id", "") is String else ""
				if not enc_id.is_empty():
					if not registry.has_entry("encounters", enc_id):
						diags.append(_make_room_diag(
							"error",
							"UNRESOLVED_ENCOUNTER_REFERENCE",
							"玩家房间 %s 的交互点 '%s' 引用了不存在的遭遇 '%s'。" % [room_id, iid, enc_id],
							owner,
							room_id,
							"interactables.%s.extra_payload.encounter_id" % iid
						))
						inter_ok = false
				if not enc_id.is_empty() and registry.has_entry("encounters", enc_id):
					# 问题二：交互点引用任意遭遇（含第一方、依赖包与覆写后遭遇）统一核验最终三类战斗扩展点
					if not _ContentRules.validate_encounter_capabilities(
						registry.get_entry("encounters", enc_id),
						bm_str,
						manifest,
						battle_mode_set,
						damage_formula_set,
						settlement_policy_set,
						effective_defaults,
						owner,
						room_id,
						"interactables.%s.extra_payload" % iid,
						diags,
						false
					):
						inter_ok = false
				elif not bm_str.is_empty():
					if not _ContentRules.validate_capability_selection(
						bm_str,
						"battle_mode",
						manifest,
						battle_mode_set,
						effective_defaults,
						owner,
						room_id,
						"interactables.%s.extra_payload.battle_mode_id" % iid,
						diags,
						false
					):
						inter_ok = false
				if ep.has("condition") and ep["condition"] is Dictionary:
					if not _validate_condition_references(
						ep["condition"] as Dictionary,
						registry,
						exploration,
						batch_player_rooms,
						currency_ids,
						has_char_catalog,
						owner,
						room_id,
						"interactables.%s.extra_payload.condition" % iid,
						diags
					):
						inter_ok = false
		if not inter_ok:
			continue

		# 校验可选门锚点声明
		if room_dict.has("portal_anchor") and room_dict["portal_anchor"] is Dictionary:
			var pa := room_dict["portal_anchor"] as Dictionary
			var aid := String(pa.get("anchor_id", ""))
			if not manifest.has_portal_anchor(aid):
				diags.append(_make_room_diag(
					"error",
					"CLOSED_PORTAL_ANCHOR",
					"玩家房间 %s（包 %s）声明了未向玩家开放的门锚点 '%s'。" % [room_id, owner, aid],
					owner,
					room_id,
					"portal_anchor.anchor_id"
				))
				continue
			var anchor_spec := manifest.get_portal_anchor(aid)
			var host_map_id := String(anchor_spec.get("host_map_id", ""))
			var ret_entry_id := String(anchor_spec.get("return_entry_id", "default"))
			if not _is_target_map_available(host_map_id, exploration, batch_player_rooms):
				diags.append(_make_room_diag(
					"error",
					"MISSING_ANCHOR_HOST_MAP",
					"门锚点 '%s' 指定的宿主地图 '%s' 未在 ExplorationRunner 注册实际场景。" % [aid, host_map_id],
					owner,
					room_id,
					"portal_anchor"
				))
				continue
			if known_entries_by_map.has(host_map_id) and not (known_entries_by_map[host_map_id] as Dictionary).has(ret_entry_id):
				diags.append(_make_portal_diag(
					"error",
					"INVALID_PORTAL_TARGET_ENTRY",
					"门锚点 '%s' 声明的宿主地图 %s 返回出生点 '%s' 不存在于最终生效房间中。" % [aid, host_map_id, ret_entry_id],
					owner,
					room_id,
					aid,
					host_map_id,
					ret_entry_id,
					"portal_anchor.return_entry_id"
				))
				continue
			var owner_anchor_key := owner + "|" + aid
			if same_pack_anchor_seen.has(owner_anchor_key):
				diags.append(_make_room_diag(
					"error",
					"DUPLICATE_ANCHOR_IN_PACK",
					"内容包 %s 内有多个房间（%s、%s）声明了同一独占门锚点 '%s'。" % [owner, String(same_pack_anchor_seen[owner_anchor_key]), room_id, aid],
					owner,
					room_id,
					"portal_anchor.anchor_id"
				))
				continue
			same_pack_anchor_seen[owner_anchor_key] = room_id

			var target_entry := String(pa.get("target_entry_id", "default"))
			if not anchor_candidates.has(aid):
				anchor_candidates[aid] = []
			(anchor_candidates[aid] as Array).append({
				"anchor_id": aid,
				"host_map_id": host_map_id,
				"position": anchor_spec["position"],
				"size": anchor_spec["size"],
				"return_entry_id": ret_entry_id,
				"order": int(pack_order.get(owner, 0)),
				"owner_pack": owner,
				"room_id": room_id,
				"target_entry_id": target_entry,
				"label": String(pa.get("label", room_dict.get("display_name", room_id))),
			})

		# 重建原生房间 PackedScene（跨房间共享贴图解码缓存与累计 RGBA8 内存预算）
		var build_res := DataRoomBuilder.build_room_scene(room_dict, registry, shared_tex_ctx)
		if not bool(build_res["ok"]):
			for bd in (build_res["diagnostics"] as Array):
				var tagged := (bd as Dictionary).duplicate(true)
				tagged["pack_id"] = owner
				tagged["room_id"] = room_id
				diags.append(tagged)
			continue

		pending_scenes.append({
			"room_id": room_id,
			"scene": build_res["scene"] as PackedScene,
			"mode_id": mode_sn,
		})

	# 若存在任何错误诊断，整批中止不改写既有 ExplorationRunner 地图表与锚点状态
	if _has_errors(diags):
		_last_diagnostics = diags
		return {"ok": false, "registered_rooms": PackedStringArray(), "active_anchors": {}, "diagnostics": diags}

	# 4. 独占门锚点确定性冲突裁决：按玩家实际加载顺序（order 升序）后者覆盖前者，并发出明确警告诊断
	var next_by_host: Dictionary = {}
	var next_by_id: Dictionary = {}
	var anchor_ids: Array[String] = []
	for aid_key in anchor_candidates:
		anchor_ids.append(String(aid_key))
	anchor_ids.sort()

	for aid in anchor_ids:
		var list: Array = anchor_candidates[aid]
		list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			var oa := int(a["order"])
			var ob := int(b["order"])
			if oa != ob:
				return oa < ob
			return String(a["room_id"]) < String(b["room_id"])
		)
		var winner: Dictionary = list[list.size() - 1]
		for i in range(list.size() - 1):
			var loser: Dictionary = list[i]
			diags.append({
				"severity": "warning",
				"code": "PORTAL_ANCHOR_CONFLICT",
				"anchor_id": aid,
				"winner_pack": String(winner["owner_pack"]),
				"winner_room": String(winner["room_id"]),
				"overridden_pack": String(loser["owner_pack"]),
				"overridden_room": String(loser["room_id"]),
				"message": "独占门锚点 '%s' 存在多包声明：按玩家加载顺序由后加载的 %s（%s）胜出，覆盖 %s（%s）。" % [
					aid,
					String(winner["owner_pack"]),
					String(winner["room_id"]),
					String(loser["owner_pack"]),
					String(loser["room_id"]),
				],
			})
		var host_id := String(winner["host_map_id"])
		if not next_by_host.has(host_id):
			next_by_host[host_id] = []
		(next_by_host[host_id] as Array).append(winner.duplicate(true))
		next_by_id[aid] = winner.duplicate(true)

	# 5. 全部通过后原子提交注册至 ExplorationRunner（支持已授权覆写既有地图 ID）
	var registered: Array[String] = []
	for item in pending_scenes:
		var reg_err := exploration.register_map(
			String(item["room_id"]),
			item["scene"] as PackedScene,
			item["mode_id"] as StringName
		)
		if reg_err != OK:
			diags.append(_RoomSchema.make_diag("error", "REGISTER_MAP_FAILED", "向 ExplorationRunner 注册玩家房间 %s 失败（错误码 %d）。" % [String(item["room_id"]), reg_err]))
			_last_diagnostics = diags
			return {"ok": false, "registered_rooms": PackedStringArray(), "active_anchors": {}, "diagnostics": diags}
		registered.append(String(item["room_id"]))

	_active_anchors_by_host = next_by_host
	_active_anchors_by_id = next_by_id
	_decode_ctx = shared_tex_ctx
	_last_diagnostics = diags

	return {
		"ok": true,
		"registered_rooms": PackedStringArray(registered),
		"active_anchors": get_active_anchors(),
		"diagnostics": diags,
	}


## 在进入第一方宿主房间时动态挂载本房间胜出的独占门锚点（不修改磁盘上的第一方 .tscn；幂等）。
## 返回本次新增挂载的门锚点入口数量。
func mount_host_anchor_portals(map_id: String, room: Node, exploration: ExplorationRunner) -> int:
	if room == null or not is_instance_valid(room) or exploration == null or not is_instance_valid(exploration):
		return 0
	if not _active_anchors_by_host.has(map_id):
		return 0

	var mounted := 0
	var anchors: Array = _active_anchors_by_host[map_id]
	for spec_raw in anchors:
		var spec := spec_raw as Dictionary
		var aid := String(spec["anchor_id"])
		var portal_name := "PackAnchorPortal_" + aid
		var existing := room.get_node_or_null(portal_name)
		if existing != null and is_instance_valid(existing):
			if existing is MapPortal2D:
				(existing as MapPortal2D).bind_exploration(exploration, room)
			continue

		var portal := MapPortal2D.new()
		portal.name = portal_name
		portal.position = spec["position"] as Vector2
		portal.target_map_id = String(spec["room_id"])
		portal.target_entry_id = String(spec["target_entry_id"])
		portal.enabled = true

		var sz := spec["size"] as Vector2
		var col := CollisionShape2D.new()
		col.name = "CollisionShape2D"
		var rect := RectangleShape2D.new()
		rect.size = sz
		col.shape = rect
		portal.add_child(col)

		var frame := ColorRect.new()
		frame.name = "AnchorVisual"
		frame.offset_left = -sz.x * 0.5
		frame.offset_top = -sz.y * 0.5
		frame.offset_right = sz.x * 0.5
		frame.offset_bottom = sz.y * 0.5
		frame.color = Color(0.24, 0.72, 0.88, 0.45)
		portal.add_child(frame)

		var lbl := Label.new()
		lbl.name = "AnchorLabel"
		lbl.text = String(spec.get("label", aid))
		lbl.offset_left = -64.0
		lbl.offset_top = -sz.y * 0.5 - 16.0
		lbl.offset_right = 64.0
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		lbl.add_theme_font_size_override(&"font_size", 10)
		portal.add_child(lbl)

		room.add_child(portal)
		portal.bind_exploration(exploration, room)
		mounted += 1
	return mounted


func get_active_anchors() -> Dictionary:
	var out: Dictionary = {}
	for k in _active_anchors_by_id:
		out[String(k)] = (_active_anchors_by_id[k] as Dictionary).duplicate(true)
	return out


func get_last_diagnostics() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for d in _last_diagnostics:
		out.append(d.duplicate(true))
	return out


## 返回本次装配会话共享的表现解码缓存与累计内存预算上下文（供 PackPresentationHelper 共用，零全局单例）。
func get_decode_context() -> Dictionary:
	return _decode_ctx


## 轻量只读存档恢复提示格式化辅助（供沙盒与任意下游游戏在 load_slot 失败后向玩家展示具体恢复步骤，不修改存档或状态）。
static func format_save_recovery_message(
	slot_id: String,
	res: SaveOperationResult,
	registry: ContentRegistry = null
) -> String:
	if res == null:
		return "读档失败（%s）：未知错误。" % slot_id
	match res.code:
		SaveOperationResult.CODE_NOT_FOUND:
			return "未找到可用存档（%s），请先保存进度或重新开始。" % slot_id
		SaveOperationResult.CODE_CORRUPTED_PRIMARY, SaveOperationResult.CODE_CORRUPTED_BACKUP:
			var bak_hint := "（检测到可用备份，可尝试从备份恢复）" if res.backup_available else ""
			return "存档（%s）已损坏或校验未通过，原档已保留未覆盖%s。" % [slot_id, bak_hint]
		SaveOperationResult.CODE_FUTURE_VERSION, SaveOperationResult.CODE_MISSING_MIGRATION, SaveOperationResult.CODE_MIGRATION_FAILED:
			return "存档（%s）版本不受当前引擎支持或迁移失败，原档已保留未覆盖。" % slot_id
		SaveOperationResult.CODE_PACK_MISMATCH, SaveOperationResult.CODE_PACK_ORDER_MISMATCH:
			var details: Array[String] = []
			var expected_ver_by_id: Dictionary = {}
			var expected_labels: Array[String] = []
			for exp_raw in res.expected_datapacks:
				if exp_raw is Dictionary:
					var eid := String((exp_raw as Dictionary).get("id", ""))
					var ever := String((exp_raw as Dictionary).get("version", ""))
					if not eid.is_empty():
						expected_ver_by_id[eid] = ever
						expected_labels.append("%s@%s" % [eid, ever] if not ever.is_empty() else eid)
			if not res.missing_packs.is_empty():
				var miss_labels: Array[String] = []
				for mid in res.missing_packs:
					var ms := String(mid)
					var mver := String(expected_ver_by_id.get(ms, ""))
					miss_labels.append("%s@%s" % [ms, mver] if not mver.is_empty() else ms)
				details.append("缺少必要数据包：%s" % "、".join(miss_labels))
			if not res.added_packs.is_empty():
				var add_labels: Array[String] = []
				for aid in res.added_packs:
					add_labels.append(String(aid))
				details.append("新增未兼容数据包：%s" % "、".join(add_labels))
			if not res.incompatible_packs.is_empty():
				var inc_labels: Array[String] = []
				for inc in res.incompatible_packs:
					var iid := String(inc.get("id", ""))
					var sver := String(inc.get("saved_version", ""))
					var cver := String(inc.get("current_version", ""))
					var reason := String(inc.get("reason", ""))
					if reason == "CONTENT_HASH_CHANGED":
						inc_labels.append("%s@%s（内容已变更）" % [iid, sver])
					elif not sver.is_empty() and not cver.is_empty():
						inc_labels.append("%s（存档需 %s，当前为 %s）" % [iid, sver, cver])
					else:
						inc_labels.append("%s（%s）" % [iid, reason])
				details.append("版本或内容不兼容：%s" % "、".join(inc_labels))
			if res.order_changed or not expected_labels.is_empty():
				if not expected_labels.is_empty():
					details.append("存档要求加载顺序：%s" % " -> ".join(expected_labels))
				elif res.order_changed:
					details.append("数据包加载顺序已改变")
			if registry != null:
				var cur_labels: Array[String] = []
				for desc in registry.get_datapacks():
					cur_labels.append("%s@%s" % [desc.id, desc.version])
				details.append("当前已加载顺序：%s" % (" -> ".join(cur_labels) if not cur_labels.is_empty() else "无数据包"))
			var bak_tail := "（存在可用备份）" if res.backup_available else ""
			var body := "；".join(details) if not details.is_empty() else "玩法数据包组合或顺序不匹配"
			return "无法读取存档（%s）：%s。原档已完整保留未覆盖%s，请恢复所需数据包及加载顺序后重启游戏。" % [slot_id, body, bak_tail]
		_:
			return "读档失败（%s）：%s" % [slot_id, res.message]


static func _validate_non_room_player_entries(
	registry: ContentRegistry,
	exploration: ExplorationRunner,
	batch_player_rooms: Dictionary,
	deps_by_pack: Dictionary,
	currency_ids: Dictionary,
	has_char_catalog: bool,
	manifest: PackCapabilityManifest,
	action_catalog: ActionCatalog,
	battle_mode_set: ImplementationSet,
	damage_formula_set: ImplementationSet,
	settlement_policy_set: ImplementationSet,
	runtime_defaults: Dictionary,
	diags: Array[Dictionary]
) -> void:
	for cat in ["items", "characters", "dialogues", "quests", "encounters"]:
		for eid in registry.list_entry_ids(cat):
			var owner := registry.get_entry_owner(cat, eid)
			if owner.is_empty() or owner == "base":
				continue
			if eid.get_slice(":", 0) != owner and not manifest.is_override_target_open("%s/%s" % [cat, eid]):
				diags.append(_make_entry_diag(
					"error",
					"OVERRIDE_NOT_ALLOWED",
					"玩家包 %s 覆写了 %s/%s，但该目标未在游戏权威 PackCapabilityManifest 中开放。" % [owner, cat, eid],
					owner,
					eid,
					cat
				))
				continue

			var entry := registry.get_entry(cat, eid)
			match cat:
				"items":
					_validate_player_item(eid, entry, owner, diags)
				"characters":
					_validate_player_character(eid, entry, owner, registry, currency_ids, diags)
				"dialogues":
					_validate_player_dialogue(
						eid,
						entry,
						owner,
						registry,
						exploration,
						batch_player_rooms,
						currency_ids,
						has_char_catalog,
						manifest,
						action_catalog,
						diags
					)
				"quests":
					_validate_player_quest(
						eid,
						entry,
						owner,
						deps_by_pack.get(owner, {}) as Dictionary,
						registry,
						exploration,
						batch_player_rooms,
						currency_ids,
						has_char_catalog,
						manifest,
						action_catalog,
						diags
					)
				"encounters":
					_validate_player_encounter(
						eid,
						entry,
						owner,
						registry,
						exploration,
						batch_player_rooms,
						currency_ids,
						manifest,
						action_catalog,
						battle_mode_set,
						damage_formula_set,
						settlement_policy_set,
						runtime_defaults,
						diags
					)


static func _validate_player_item(eid: String, entry: Dictionary, owner: String, diags: Array[Dictionary]) -> void:
	if String(entry.get("id", "")) != eid:
		diags.append(_make_entry_diag("error", "INVALID_ITEM_DEFINITION", "物品条目 id 与索引键不一致：%s" % eid, owner, eid, "items.id"))
		return
	var cat_raw: Variant = entry.get("category", "")
	if not (cat_raw is String) or String(cat_raw).strip_edges().is_empty():
		diags.append(_make_entry_diag("error", "INVALID_ITEM_DEFINITION", "物品 %s 缺少合法的 category。" % eid, owner, eid, "items.category"))
	if entry.has("usable_in_battle") and not (entry["usable_in_battle"] is bool):
		diags.append(_make_entry_diag("error", "INVALID_ITEM_DEFINITION", "物品 %s 的 usable_in_battle 必须为布尔值。" % eid, owner, eid, "items.usable_in_battle"))
	if entry.has("battle_effects"):
		var be_raw: Variant = entry["battle_effects"]
		if not (be_raw is Dictionary):
			diags.append(_make_entry_diag("error", "INVALID_ITEM_DEFINITION", "物品 %s 的 battle_effects 必须为字典。" % eid, owner, eid, "items.battle_effects"))
		elif (be_raw as Dictionary).has("heal_hp"):
			var hp := _RoomSchema.as_exact_int((be_raw as Dictionary)["heal_hp"])
			if not bool(hp["ok"]) or int(hp["value"]) < 0:
				diags.append(_make_entry_diag("error", "INVALID_ITEM_DEFINITION", "物品 %s 的 battle_effects.heal_hp 必须为非负整数。" % eid, owner, eid, "items.battle_effects.heal_hp"))


static func _validate_player_character(
	eid: String,
	entry: Dictionary,
	owner: String,
	registry: ContentRegistry,
	currency_ids: Dictionary,
	diags: Array[Dictionary]
) -> void:
	var parsed := CharacterRecord.from_dict(entry)
	if not bool(parsed.get("ok", false)) or (parsed["record"] as CharacterRecord).id != eid:
		diags.append(_make_entry_diag("error", "INVALID_CHARACTER_DEFINITION", "玩家角色条目 %s 未通过 L1 CharacterRecord.from_dict 校验。" % eid, owner, eid, "characters"))
		return
	var rec := parsed["record"] as CharacterRecord
	for slot in rec.equipment:
		var item_id := String(rec.equipment[slot])
		if not item_id.is_empty() and not _is_known_item_or_currency(item_id, registry, currency_ids):
			diags.append(_make_entry_diag("error", "UNRESOLVED_ITEM_REFERENCE", "玩家角色 %s 装备槽 %s 引用了不存在的物品 '%s'。" % [eid, String(slot), item_id], owner, eid, "characters.equipment." + String(slot)))


static func _validate_player_dialogue(
	eid: String,
	entry: Dictionary,
	owner: String,
	registry: ContentRegistry,
	exploration: ExplorationRunner,
	batch_player_rooms: Dictionary,
	currency_ids: Dictionary,
	has_char_catalog: bool,
	manifest: PackCapabilityManifest,
	action_catalog: ActionCatalog,
	diags: Array[Dictionary]
) -> void:
	var nodes_raw: Variant = entry.get("nodes", null)
	if not (nodes_raw is Dictionary) or (nodes_raw as Dictionary).is_empty():
		diags.append(_make_entry_diag("error", "INVALID_DIALOGUE_DEFINITION", "玩家对话 %s 缺少非空 nodes 对象。" % eid, owner, eid, "dialogues.nodes"))
		return
	var nodes := nodes_raw as Dictionary
	for nid_raw in nodes:
		if not (nid_raw is String) or String(nid_raw).is_empty() or not (nodes[nid_raw] is Dictionary):
			diags.append(_make_entry_diag("error", "INVALID_DIALOGUE_DEFINITION", "玩家对话 %s 含非法节点定义。" % eid, owner, eid, "dialogues.nodes"))
			continue
		var nid := String(nid_raw)
		var nd := nodes[nid_raw] as Dictionary
		var ntype := String(nd.get("type", "line"))
		if ntype != "line" and ntype != "branch":
			diags.append(_make_entry_diag("error", "INVALID_DIALOGUE_DEFINITION", "对话 %s 节点 %s 的 type 非法：%s" % [eid, nid, ntype], owner, eid, "nodes." + nid))
			continue
		if ntype == "branch":
			var cond_raw: Variant = nd.get("condition", null)
			if not (cond_raw is Dictionary) or ConditionEvaluator.validate(cond_raw as Dictionary) != OK:
				diags.append(_make_entry_diag("error", "INVALID_DIALOGUE_CONDITION", "对话 %s 分支节点 %s 的 condition 非法。" % [eid, nid], owner, eid, "nodes.%s.condition" % nid))
			else:
				_validate_condition_references(cond_raw as Dictionary, registry, exploration, batch_player_rooms, currency_ids, has_char_catalog, owner, eid, "nodes.%s.condition" % nid, diags)
			for tk in ["then", "else"]:
				var tval := String(nd.get(tk, ""))
				if not tval.is_empty() and tval != "END" and not nodes.has(tval):
					diags.append(_make_entry_diag("error", "BROKEN_DIALOGUE_TARGET", "对话 %s 分支节点 %s.%s 指向不存在节点 '%s'。" % [eid, nid, tk, tval], owner, eid, "nodes.%s.%s" % [nid, tk]))
			continue

		for str_field in ["speaker", "text", "next"]:
			if nd.has(str_field) and not (nd[str_field] is String):
				diags.append(_make_entry_diag("error", "INVALID_DIALOGUE_DEFINITION", "对话 %s 节点 %s.%s 必须为字符串。" % [eid, nid, str_field], owner, eid, "nodes.%s.%s" % [nid, str_field]))
		if nd.has("tags"):
			if not (nd["tags"] is Array):
				diags.append(_make_entry_diag("error", "INVALID_DIALOGUE_DEFINITION", "对话 %s 节点 %s.tags 必须为字符串数组。" % [eid, nid], owner, eid, "nodes.%s.tags" % nid))
			else:
				for t_item in (nd["tags"] as Array):
					if not (t_item is String):
						diags.append(_make_entry_diag("error", "INVALID_DIALOGUE_DEFINITION", "对话 %s 节点 %s.tags 元素必须为字符串。" % [eid, nid], owner, eid, "nodes.%s.tags" % nid))
						break
		var next_id := String(nd.get("next", "")) if nd.get("next", "") is String else ""
		if not next_id.is_empty() and next_id != "END" and not nodes.has(next_id):
			diags.append(_make_entry_diag("error", "BROKEN_DIALOGUE_TARGET", "对话 %s 节点 %s.next 指向不存在节点 '%s'。" % [eid, nid, next_id], owner, eid, "nodes.%s.next" % nid))
		var acts_raw: Variant = nd.get("actions", [])
		if not (acts_raw is Array):
			diags.append(_make_entry_diag("error", "INVALID_DIALOGUE_DEFINITION", "对话 %s 节点 %s.actions 必须为数组。" % [eid, nid], owner, eid, "nodes.%s.actions" % nid))
		else:
			_validate_action_list_with_refs(
				acts_raw as Array,
				owner,
				eid,
				"nodes.%s.actions" % nid,
				registry,
				exploration,
				batch_player_rooms,
				currency_ids,
				manifest,
				action_catalog,
				diags
			)
		var choices_raw: Variant = nd.get("choices", [])
		if not (choices_raw is Array):
			diags.append(_make_entry_diag("error", "INVALID_DIALOGUE_DEFINITION", "对话 %s 节点 %s.choices 必须为数组。" % [eid, nid], owner, eid, "nodes.%s.choices" % nid))
		else:
			var ch_arr := choices_raw as Array
			for ci in range(ch_arr.size()):
				var ch_item: Variant = ch_arr[ci]
				if not (ch_item is Dictionary):
					diags.append(_make_entry_diag("error", "INVALID_DIALOGUE_DEFINITION", "对话 %s 节点 %s 选项 %d 必须为字典。" % [eid, nid, ci], owner, eid, "nodes.%s.choices[%d]" % [nid, ci]))
					continue
				var ch := ch_item as Dictionary
				for ch_sf in ["text", "next"]:
					if ch.has(ch_sf) and not (ch[ch_sf] is String):
						diags.append(_make_entry_diag("error", "INVALID_DIALOGUE_DEFINITION", "对话 %s 选项 %s.choices[%d].%s 必须为字符串。" % [eid, nid, ci, ch_sf], owner, eid, "nodes.%s.choices[%d].%s" % [nid, ci, ch_sf]))
				if ch.has("hide_if_disabled") and not (ch["hide_if_disabled"] is bool):
					diags.append(_make_entry_diag("error", "INVALID_DIALOGUE_DEFINITION", "对话 %s 选项 %s.choices[%d].hide_if_disabled 必须为布尔值。" % [eid, nid, ci], owner, eid, "nodes.%s.choices[%d].hide_if_disabled" % [nid, ci]))
				var cnext := String(ch.get("next", "")) if ch.get("next", "") is String else ""
				if not cnext.is_empty() and cnext != "END" and not nodes.has(cnext):
					diags.append(_make_entry_diag("error", "BROKEN_DIALOGUE_TARGET", "对话 %s 选项 %s.choices[%d].next 指向不存在节点 '%s'。" % [eid, nid, ci, cnext], owner, eid, "nodes.%s.choices[%d].next" % [nid, ci]))
				if ch.has("condition"):
					var ccond: Variant = ch["condition"]
					if not (ccond is Dictionary) or ConditionEvaluator.validate(ccond as Dictionary) != OK:
						diags.append(_make_entry_diag("error", "INVALID_DIALOGUE_CONDITION", "对话 %s 选项 %s.choices[%d].condition 非法。" % [eid, nid, ci], owner, eid, "nodes.%s.choices[%d].condition" % [nid, ci]))
					else:
						_validate_condition_references(ccond as Dictionary, registry, exploration, batch_player_rooms, currency_ids, has_char_catalog, owner, eid, "nodes.%s.choices[%d].condition" % [nid, ci], diags)
				if ch.has("actions"):
					if not (ch["actions"] is Array):
						diags.append(_make_entry_diag("error", "INVALID_DIALOGUE_DEFINITION", "对话 %s 选项 %s.choices[%d].actions 必须为数组。" % [eid, nid, ci], owner, eid, "nodes.%s.choices[%d].actions" % [nid, ci]))
					else:
						_validate_action_list_with_refs(
							ch["actions"] as Array,
							owner,
							eid,
							"nodes.%s.choices[%d].actions" % [nid, ci],
							registry,
							exploration,
							batch_player_rooms,
							currency_ids,
							manifest,
							action_catalog,
							diags
						)


static func _validate_player_quest(
	eid: String,
	entry: Dictionary,
	owner: String,
	dep_ids: Dictionary,
	registry: ContentRegistry,
	exploration: ExplorationRunner,
	batch_player_rooms: Dictionary,
	currency_ids: Dictionary,
	has_char_catalog: bool,
	manifest: PackCapabilityManifest,
	action_catalog: ActionCatalog,
	diags: Array[Dictionary]
) -> void:
	# 复用 L1 QuestDefinition.from_dict 做结构校验（先传 null 避免掩盖细粒度动作诊断，后续逐条校验并检查 ActionCatalog）
	var parsed := QuestDefinition.from_dict(entry, null)
	if not bool(parsed.get("ok", false)) or (parsed["definition"] as QuestDefinition).id != eid:
		diags.append(_make_entry_diag("error", "INVALID_QUEST_DEFINITION", "玩家任务 %s 未通过 L1 QuestDefinition.from_dict 校验。" % eid, owner, eid, "quests"))
		return
	var qdef := parsed["definition"] as QuestDefinition
	for ri in range(qdef.rules.size()):
		var rule := qdef.rules[ri]
		_ContentRules.validate_listened_quest_event(
			String(rule["event"]),
			owner,
			dep_ids,
			manifest,
			registry,
			diags,
			eid,
			"rules[%d].event" % ri,
			false
		)
		var cond: Dictionary = rule["condition"] as Dictionary
		if not cond.is_empty():
			_validate_condition_references(cond, registry, exploration, batch_player_rooms, currency_ids, has_char_catalog, owner, eid, "rules[%d].condition" % ri, diags)
		_validate_action_list_with_refs(
			rule["actions"] as Array,
			owner,
			eid,
			"rules[%d].actions" % ri,
			registry,
			exploration,
			batch_player_rooms,
			currency_ids,
			manifest,
			action_catalog,
			diags
		)


static func _validate_player_encounter(
	eid: String,
	entry: Dictionary,
	owner: String,
	registry: ContentRegistry,
	exploration: ExplorationRunner,
	batch_player_rooms: Dictionary,
	currency_ids: Dictionary,
	manifest: PackCapabilityManifest,
	action_catalog: ActionCatalog,
	battle_mode_set: ImplementationSet,
	damage_formula_set: ImplementationSet,
	settlement_policy_set: ImplementationSet,
	runtime_defaults: Dictionary,
	diags: Array[Dictionary]
) -> void:
	if String(entry.get("id", "")) != eid:
		diags.append(_make_entry_diag("error", "INVALID_ENCOUNTER_DEFINITION", "玩家遭遇 id 与索引键不一致：%s" % eid, owner, eid, "encounters.id"))
		return
	var enemies_raw: Variant = entry.get("enemies", [])
	if not (enemies_raw is Array) or (enemies_raw as Array).is_empty():
		diags.append(_make_entry_diag("error", "INVALID_ENCOUNTER_DEFINITION", "玩家遭遇 %s 至少需要 1 个合法敌人。" % eid, owner, eid, "encounters.enemies"))
		return
	var norm_enemies: Array[Dictionary] = []
	var seen_eids: Dictionary = {}
	for e_raw in (enemies_raw as Array):
		if not (e_raw is Dictionary):
			diags.append(_make_entry_diag("error", "INVALID_ENCOUNTER_DEFINITION", "玩家遭遇 %s 包含非字典敌人条目。" % eid, owner, eid, "encounters.enemies"))
			return
		var norm := BattleRequest.normalize_enemy_def(e_raw as Dictionary)
		if not bool(norm.get("ok", false)):
			diags.append(_make_entry_diag("error", "INVALID_ENCOUNTER_DEFINITION", "玩家遭遇 %s 的敌人定义未通过 BattleRequest.normalize_enemy_def 校验。" % eid, owner, eid, "encounters.enemies"))
			return
		var ed := norm["enemy"] as Dictionary
		var enemy_id := String(ed["id"])
		if seen_eids.has(enemy_id):
			diags.append(_make_entry_diag("error", "DUPLICATE_ENCOUNTER_ENEMY_ID", "玩家遭遇 %s 包含重复敌人 id：%s" % [eid, enemy_id], owner, eid, "encounters.enemies"))
			return
		seen_eids[enemy_id] = true
		norm_enemies.append(ed)

	var bm_str := String(entry.get("battle_mode_id", ""))
	var df_str := String(entry.get("damage_formula_id", ""))
	var sp_str := String(entry.get("settlement_policy_id", ""))
	_ContentRules.validate_encounter_capabilities(
		entry,
		"",
		manifest,
		battle_mode_set,
		damage_formula_set,
		settlement_policy_set,
		runtime_defaults,
		owner,
		eid,
		"encounters",
		diags,
		false
	)
	_ContentRules.validate_encounter_rewards(entry, owner, manifest, diags, eid, "encounters." + eid)

	var rewards_raw: Variant = entry.get("reward_actions", [])
	if not (rewards_raw is Array):
		diags.append(_make_entry_diag("error", "INVALID_ENCOUNTER_DEFINITION", "玩家遭遇 %s 的 reward_actions 必须为数组。" % eid, owner, eid, "encounters.reward_actions"))
		return
	_validate_action_list_with_refs(
		rewards_raw as Array,
		owner,
		eid,
		"encounters.reward_actions",
		registry,
		exploration,
		batch_player_rooms,
		currency_ids,
		manifest,
		action_catalog,
		diags
	)

	if entry.has("allow_flee") and not (entry["allow_flee"] is bool):
		diags.append(_make_entry_diag("error", "INVALID_ENCOUNTER_DEFINITION", "玩家遭遇 %s 的 allow_flee 必须为布尔值。" % eid, owner, eid, "encounters.allow_flee"))
		return
	if entry.has("bgm_id") and not (entry["bgm_id"] is String):
		diags.append(_make_entry_diag("error", "INVALID_ENCOUNTER_DEFINITION", "玩家遭遇 %s 的 bgm_id 必须为字符串。" % eid, owner, eid, "encounters.bgm_id"))
		return
	if entry.has("metadata"):
		var san_em := LocationRecord.sanitize_json_value(entry["metadata"], 0)
		if not bool(san_em.get("ok", false)) or not (san_em["value"] is Dictionary):
			diags.append(_make_entry_diag("error", "INVALID_ENCOUNTER_DEFINITION", "玩家遭遇 %s 的 metadata 必须为合法纯 JSON 对象。" % eid, owner, eid, "encounters.metadata"))
			return

	var probe := BattleRequest.create(eid, norm_enemies, StringName(bm_str), StringName(df_str), StringName(sp_str))
	probe.allow_flee = bool(entry.get("allow_flee", true))
	probe.bgm_id = StringName(String(entry.get("bgm_id", "")))
	var vol := _RoomSchema.as_finite_float(entry.get("bgm_volume_db", 0.0))
	if not bool(vol["ok"]):
		diags.append(_make_entry_diag("error", "INVALID_ENCOUNTER_DEFINITION", "玩家遭遇 %s 的 bgm_volume_db 非法。" % eid, owner, eid, "encounters.bgm_volume_db"))
		return
	probe.bgm_volume_db = float(vol["value"])
	for ra in (rewards_raw as Array):
		if ra is Dictionary:
			probe.reward_actions.append((ra as Dictionary).duplicate(true))
	var meta_raw: Variant = entry.get("metadata", {})
	if meta_raw is Dictionary:
		probe.metadata = (meta_raw as Dictionary).duplicate(true)
	if not probe.is_valid():
		diags.append(_make_entry_diag("error", "INVALID_ENCOUNTER_DEFINITION", "玩家遭遇 %s 未通过 L3 BattleRequest.is_valid() 校验。" % eid, owner, eid, "encounters"))


static func _validate_action_list_with_refs(
	actions: Array,
	owner: String,
	entry_id: String,
	field_prefix: String,
	registry: ContentRegistry,
	exploration: ExplorationRunner,
	batch_player_rooms: Dictionary,
	currency_ids: Dictionary,
	manifest: PackCapabilityManifest,
	action_catalog: ActionCatalog,
	diags: Array[Dictionary]
) -> void:
	for i in range(actions.size()):
		var act_field := "%s[%d]" % [field_prefix, i]
		if not _ContentRules.validate_action_call(actions[i], owner, manifest, action_catalog, diags, entry_id, act_field, false):
			continue
		var act := actions[i] as Dictionary
		var act_name := String(act.get("action", ""))
		var params := act.get("params", {}) as Dictionary
		if act_name == "add_item" or act_name == "remove_item":
			var iid := String(params.get("item", ""))
			if not _is_known_item_or_currency(iid, registry, currency_ids):
				diags.append(_make_entry_diag(
					"error",
					"UNRESOLVED_ITEM_REFERENCE",
					"条目 %s 的动作 %s 引用了最终内容索引中不存在的物品 '%s'。" % [entry_id, act_name, iid],
					owner,
					entry_id,
					act_field + ".params.item"
				))
		elif act_name == "set_room_value":
			var rid := String(params.get("room", ""))
			if not _is_target_map_available(rid, exploration, batch_player_rooms) and not registry.has_entry("rooms", rid):
				diags.append(_make_entry_diag(
					"error",
					"UNRESOLVED_ROOM_REFERENCE",
					"条目 %s 的 set_room_value 动作引用了不存在的房间 '%s'。" % [entry_id, rid],
					owner,
					entry_id,
					act_field + ".params.room"
				))


static func _validate_condition_references(
	cond: Dictionary,
	registry: ContentRegistry,
	exploration: ExplorationRunner,
	batch_player_rooms: Dictionary,
	currency_ids: Dictionary,
	has_char_catalog: bool,
	owner: String,
	entry_id: String,
	field: String,
	diags: Array[Dictionary]
) -> bool:
	var refs: Dictionary = {}
	_ContentRules.collect_condition_refs(cond, refs)
	var ok := true
	for iid_raw in (refs.get("items", []) as Array):
		var iid := String(iid_raw)
		if not _is_known_item_or_currency(iid, registry, currency_ids):
			diags.append(_make_entry_diag(
				"error",
				"UNRESOLVED_ITEM_REFERENCE",
				"条目 %s 的条件引用了不存在的物品 '%s'。" % [entry_id, iid],
				owner,
				entry_id,
				field
			))
			ok = false
	for qref_raw in (refs.get("quests", []) as Array):
		var qref := qref_raw as Dictionary
		var qid := String(qref["quest"])
		var stage := String(qref["stage"])
		if not registry.has_entry("quests", qid):
			diags.append(_make_entry_diag(
				"error",
				"UNRESOLVED_QUEST_REFERENCE",
				"条目 %s 的条件引用了不存在的任务 '%s'。" % [entry_id, qid],
				owner,
				entry_id,
				field
			))
			ok = false
		else:
			var qdict := registry.get_entry("quests", qid)
			var stages_raw: Variant = qdict.get("stages", [])
			var has_stage := false
			if stages_raw is Array:
				has_stage = (stages_raw as Array).has(stage)
			elif stages_raw is PackedStringArray:
				has_stage = Array(stages_raw as PackedStringArray).has(stage)
			if not has_stage:
				diags.append(_make_entry_diag(
					"error",
					"UNRESOLVED_QUEST_STAGE",
					"条目 %s 的条件引用了任务 '%s' 中不存在的阶段 '%s'。" % [entry_id, qid, stage],
					owner,
					entry_id,
					field
				))
				ok = false
	if has_char_catalog:
		for cid_raw in (refs.get("characters", []) as Array):
			var cid := String(cid_raw)
			if not registry.has_entry("characters", cid):
				diags.append(_make_entry_diag(
					"error",
					"UNRESOLVED_CHARACTER_REFERENCE",
					"条目 %s 的条件引用了不存在的角色 '%s'。" % [entry_id, cid],
					owner,
					entry_id,
					field
				))
				ok = false
	for rid_raw in (refs.get("rooms", []) as Array):
		var rid := String(rid_raw)
		if not _is_target_map_available(rid, exploration, batch_player_rooms) and not registry.has_entry("rooms", rid):
			diags.append(_make_entry_diag(
				"error",
				"UNRESOLVED_ROOM_REFERENCE",
				"条目 %s 的条件引用了不存在的房间 '%s'。" % [entry_id, rid],
				owner,
				entry_id,
				field
			))
			ok = false
	return ok


static func _registry_has_player_combat_usage(registry: ContentRegistry) -> bool:
	for eid in registry.list_entry_ids("encounters"):
		var owner := registry.get_entry_owner("encounters", eid)
		if not owner.is_empty() and owner != "base":
			return true
	for rid in registry.list_entry_ids("rooms"):
		var owner := registry.get_entry_owner("rooms", rid)
		if owner.is_empty() or owner == "base":
			continue
		var rdict := registry.get_entry("rooms", rid)
		var zones_raw: Variant = rdict.get("encounter_zones", [])
		if zones_raw is Array and not (zones_raw as Array).is_empty():
			return true
		var inter_raw: Variant = rdict.get("interactables", [])
		if inter_raw is Array:
			for i_raw in (inter_raw as Array):
				if not (i_raw is Dictionary):
					continue
				var ep_raw: Variant = (i_raw as Dictionary).get("extra_payload", {})
				if ep_raw is Dictionary:
					var ep := ep_raw as Dictionary
					var e_id := String(ep.get("encounter_id", "")) if ep.get("encounter_id", "") is String else ""
					var bm := String(ep.get("battle_mode_id", "")) if ep.get("battle_mode_id", "") is String else ""
					if not e_id.is_empty() or not bm.is_empty():
						return true
	return false


static func _resolve_authoritative_defaults(
	exploration: ExplorationRunner,
	battle: BattleRunner,
	battle_mode_set: ImplementationSet,
	damage_formula_set: ImplementationSet,
	settlement_policy_set: ImplementationSet,
	runtime_defaults: Dictionary,
	needs_combat_defaults: bool,
	diags: Array[Dictionary]
) -> Dictionary:
	var provided: Dictionary = {}
	for k in runtime_defaults:
		if not (k is String) or not _RoomSchema.RUNTIME_DEFAULT_KEYS.has(String(k)):
			diags.append(_RoomSchema.make_diag("error", "INVALID_RUNTIME_DEFAULT", "runtime_defaults 包含未知键：%s" % str(k), "", "runtime_defaults"))
			continue
		var v: Variant = runtime_defaults[k]
		if not (v is String or v is StringName):
			diags.append(_RoomSchema.make_diag("error", "INVALID_RUNTIME_DEFAULT", "runtime_defaults.%s 必须为 String 或 StringName。" % String(k), "", "runtime_defaults." + String(k)))
			continue
		provided[String(k)] = String(v)

	var resolved: Dictionary = {
		"exploration_mode": "",
		"battle_mode": "",
		"damage_formula": "",
		"settlement_policy": "",
	}

	# 1. 探索模式默认值始终以已传入的 ExplorationRunner 为唯一真值源
	var actual_exp := String(exploration.get_default_mode_id())
	if provided.has("exploration_mode") and String(provided["exploration_mode"]) != actual_exp:
		diags.append(_RoomSchema.make_diag(
			"error",
			"MISMATCHED_RUNTIME_DEFAULT",
			"传入的 runtime_defaults.exploration_mode（'%s'）与 ExplorationRunner 实际绑定的默认探索模式（'%s'）不一致。" % [String(provided["exploration_mode"]), actual_exp],
			"",
			"runtime_defaults.exploration_mode"
		))
	resolved["exploration_mode"] = actual_exp

	# 2. 三项战斗扩展点默认值：传入 BattleRunner 时以 Runner 为唯一真值源；
	# 未传 BattleRunner 但涉战或传入战斗候选清单时，必须显式提供对应键，绝不静默假定为引擎内置默认 ""。
	var combat_slots := [
		["battle_mode", battle_mode_set != null, String(battle.get_default_battle_mode_id()) if battle != null else ""],
		["damage_formula", damage_formula_set != null, String(battle.get_default_damage_formula_id()) if battle != null else ""],
		["settlement_policy", settlement_policy_set != null, String(battle.get_default_settlement_policy_id()) if battle != null else ""],
	]
	for slot in combat_slots:
		var slot_key := String(slot[0])
		var has_custom_set := bool(slot[1])
		var actual_val := String(slot[2])
		if battle != null:
			if provided.has(slot_key) and String(provided[slot_key]) != actual_val:
				diags.append(_RoomSchema.make_diag(
					"error",
					"MISMATCHED_RUNTIME_DEFAULT",
					"传入的 runtime_defaults.%s（'%s'）与 BattleRunner 实际绑定的默认值（'%s'）不一致。" % [slot_key, String(provided[slot_key]), actual_val],
					"",
					"runtime_defaults." + slot_key
				))
			resolved[slot_key] = actual_val
		else:
			if provided.has(slot_key):
				resolved[slot_key] = String(provided[slot_key])
			elif needs_combat_defaults or has_custom_set:
				diags.append(_RoomSchema.make_diag(
					"error",
					"MISSING_RUNTIME_DEFAULTS",
					"核验涉战玩家内容或自定义战斗候选时未传入 BattleRunner，且 runtime_defaults 缺少显式 '%s'；请改用 setup_from_runtime(runtime, manifest, boot_config) 或传入 BattleRunner / 完整 runtime_defaults。" % slot_key,
					"",
					"runtime_defaults." + slot_key
				))
	return resolved


static func _collect_known_currency_ids(
	settlement_policy_set: ImplementationSet,
	manifest: PackCapabilityManifest,
	runtime_defaults: Dictionary
) -> Dictionary:
	var out: Dictionary = {"currency:gold": true}
	if settlement_policy_set == null:
		return out
	var probe_ids: Array[StringName] = [&""]
	var def_sp := String(runtime_defaults.get("settlement_policy", ""))
	if not def_sp.is_empty():
		probe_ids.append(StringName(def_sp))
	for raw_sp in manifest.allowed_settlement_policies:
		probe_ids.append(StringName(String(raw_sp)))
	for pid in probe_ids:
		var pol: Variant = settlement_policy_set.select(pid)
		if pol is BattleSettlementPolicy:
			var gid := (pol as BattleSettlementPolicy).gold_item_id.strip_edges()
			if not gid.is_empty():
				out[gid] = true
	return out


static func _is_known_item_or_currency(item_id: String, registry: ContentRegistry, currency_ids: Dictionary) -> bool:
	return registry.has_entry("items", item_id) or currency_ids.has(item_id)


static func _is_target_map_available(
	map_id: String,
	exploration: ExplorationRunner,
	batch_player_rooms: Dictionary
) -> bool:
	return exploration.has_map(map_id) or batch_player_rooms.has(map_id)


static func _extract_known_entry_ids(room_dict: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	var entries_raw: Variant = room_dict.get("entries", null)
	if entries_raw is Array:
		for item in (entries_raw as Array):
			if item is Dictionary and (item as Dictionary).has("id") and (item as Dictionary)["id"] is String:
				var eid := String((item as Dictionary)["id"])
				if not eid.is_empty():
					out[eid] = true
			elif item is String and not String(item).is_empty():
				out[String(item)] = true
	var entry_ids_raw: Variant = room_dict.get("entry_ids", null)
	if entry_ids_raw is Array:
		for item in (entry_ids_raw as Array):
			if item is String and not String(item).is_empty():
				out[String(item)] = true
	return out


static func _make_portal_diag(
	severity: String,
	code: String,
	message: String,
	pack_id: String,
	room_id: String,
	portal_name: String,
	target_map_id: String,
	target_entry_id: String,
	field: String = ""
) -> Dictionary:
	return {
		"severity": severity,
		"code": code,
		"message": message,
		"pack_id": pack_id,
		"room_id": room_id,
		"portal_name": portal_name,
		"target_map_id": target_map_id,
		"target_entry_id": target_entry_id,
		"field": field,
	}


static func _make_room_diag(
	severity: String,
	code: String,
	message: String,
	pack_id: String,
	room_id: String,
	field: String = ""
) -> Dictionary:
	return {
		"severity": severity,
		"code": code,
		"message": message,
		"pack_id": pack_id,
		"room_id": room_id,
		"field": field,
	}


static func _make_entry_diag(
	severity: String,
	code: String,
	message: String,
	pack_id: String,
	entry_id: String,
	field: String = ""
) -> Dictionary:
	return {
		"severity": severity,
		"code": code,
		"message": message,
		"pack_id": pack_id,
		"entry_id": entry_id,
		"field": field,
	}


static func _has_errors(diags: Array[Dictionary]) -> bool:
	for d in diags:
		if String(d.get("severity", "error")) == "error":
			return true
	return false
