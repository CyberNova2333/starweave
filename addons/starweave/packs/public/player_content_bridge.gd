# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name PlayerContentBridge
extends RefCounted
## L4 可选、轻量、零 UI 依赖的通用玩家内容玩法桥接组件（Step 5D 批 2B-1，ADR-0016）。
## 负责将已通过 PackRoomRuntime 核验的玩家房间与内容条目衔接至既有 L1–L3 模块：
## - 默认交互优先级（含待补派任务事件优先）：待补派补发 -> 前置条件 -> 一次性拾取 -> 对话 -> 遭遇 -> 普通查看；
## - 一次性拾取：单次 WorldState 暂存原子提交物品与拾取记录（显式 pickup_flag 或默认房间状态键），
##   任务事件派发失败时不回滚物品，仅记录轻量房间重派标记供再次交互无重奖补派；
## - 标准任务事件：监听 DialogueService.dialogue_completed 与 BattleRunner.battle_finished（仅 VICTORY / SPARED）；
## - 逐扇独立条件门（Fail-Closed 原生 Area2D）：实时求值最新世界与任务状态，通过标准 MapExitRequest 交回游戏切场；
## - 遭遇区域门控：动态同步 clear_flag / condition（尊重原始禁用态与 ONCE_PER_INSTANCE），
##   通过运行期保留键随单次 EncounterTrigger 传递 clear_flag 至 BattleRequest.reward_actions 原子结算，绝不双启动或串扰。
## 游戏主场景始终掌握主循环、切场、UI、暂停、战败、存读档与第一方专属业务决定权。

## 运行期内部保留键（已在 room_schema.gd / pack_exporter.gd 禁止玩家 JSON 声明），用于精确绑定单次遭遇区域清除旗标。
const RUNTIME_CLEAR_FLAG_KEY := "__pack_runtime_clear_flag"
const _DEFAULT_PICKUP_KEY_PREFIX := "__pack_picked:"
const _PENDING_EVENT_KEY_PREFIX := "__pack_pending_ev:"

## 面向游戏主场景的轻量语义信号（零 UI 耦合，由游戏决定如何展示提示或播音效）。
## - pickup_granted：仅在首次拾取原子提交及关联任务事件派发/待补派记录均落定后发出一次（补派不重发）；
##   游戏如需在拾取后立即自动存档，可直接在此回调中调用 SaveRepository.save_slot()，获得包含物品、拾取状态、任务阶段或待补派记录的一致快照。
## - pickup_failed：拾取提交前失败时发出（权威世界状态零改动，不派发任务事件）。
## - quest_event_failed：拾取、查看或标准玩法结果事件派发返回 ok == false 时发出（拾取场景下已提交物品不回滚，且已尝试记录待补派状态）。
## - message_requested：交互最终结果确定后的用户提示通知，kind 取值：&"inspect" / &"pickup" / &"already_taken" / &"quest_redelivered" / &"locked" / &"cleared" / &"error"。
## - portal_locked：条件门求值未通过时的门锁提示通知。
signal message_requested(text: String, kind: StringName)
signal portal_locked(portal_name: String, locked_text: String)
signal pickup_granted(interactable_id: String, item_id: String, count: int)
signal pickup_failed(interactable_id: String, item_id: String, error: Error)
signal quest_event_failed(event_id: String, error: Error)

var _world: WorldState = null
var _registry: ContentRegistry = null
var _quests: QuestRunner = null
var _action_catalog: ActionCatalog = null
var _exploration: WeakRef = null
var _battle: WeakRef = null
var _dialogue: WeakRef = null
var _gameplay_flow: WeakRef = null
var _decode_ctx: Dictionary = {}
var _encounter_bgm_slots: Dictionary = {}

var _active_room_map_id: String = ""
var _active_room: WeakRef = null
var _tracked_zones: Array[WeakRef] = []
var _tracked_conditional_portals: Dictionary = {}
var _next_portal_key: int = 1
var _configured: bool = false


## 便捷装配入口：直接从已启动的 GameRuntime 收敛至 configure() 同一实现（幂等，重复调用先对称解绑）。
func bind_runtime(
	runtime: GameRuntime,
	decode_ctx: Dictionary = {},
	encounter_bgm_slots: Dictionary = {}
) -> Error:
	if runtime == null or not is_instance_valid(runtime) or not runtime.is_booted():
		return ERR_INVALID_PARAMETER
	return configure(
		runtime.world_state,
		runtime.content_registry,
		runtime.quest_runner,
		runtime.exploration,
		runtime.battle,
		runtime.dialogue,
		runtime.gameplay_flow,
		runtime.action_catalog,
		decode_ctx,
		encounter_bgm_slots
	)


## 显式依赖装配入口（不依赖 GameRuntime，供自定义主场景或无头组合测试使用；幂等）。
func configure(
	world: WorldState,
	registry: ContentRegistry,
	quests: QuestRunner,
	exploration: ExplorationRunner,
	battle: BattleRunner = null,
	dialogue: DialogueService = null,
	gameplay_flow: GameplayFlowCoordinator = null,
	action_catalog: ActionCatalog = null,
	decode_ctx: Dictionary = {},
	encounter_bgm_slots: Dictionary = {}
) -> Error:
	if world == null or registry == null or exploration == null or not is_instance_valid(exploration) or exploration.is_queued_for_deletion():
		return ERR_INVALID_PARAMETER
	if battle != null and (not is_instance_valid(battle) or battle.is_queued_for_deletion()):
		return ERR_INVALID_PARAMETER
	if dialogue != null and (not is_instance_valid(dialogue) or dialogue.is_queued_for_deletion()):
		return ERR_INVALID_PARAMETER
	if gameplay_flow != null and (not is_instance_valid(gameplay_flow) or gameplay_flow.is_queued_for_deletion()):
		return ERR_INVALID_PARAMETER

	unbind()

	_world = world
	_registry = registry
	_quests = quests
	_action_catalog = action_catalog
	_exploration = weakref(exploration)
	_battle = weakref(battle) if battle != null else null
	_dialogue = weakref(dialogue) if dialogue != null else null
	_gameplay_flow = weakref(gameplay_flow) if gameplay_flow != null else null
	_decode_ctx = decode_ctx if not decode_ctx.is_empty() else PackPresentationHelper.create_decode_context()
	_encounter_bgm_slots = encounter_bgm_slots.duplicate(true)
	_configured = true

	_connect_runtime_signals()
	return OK


## 对称解绑所有房间触发器与运行时信号，清空瞬态引用（安全可重复调用）。
func unbind() -> void:
	unbind_room()
	_disconnect_runtime_signals()
	_world = null
	_registry = null
	_quests = null
	_action_catalog = null
	_exploration = null
	_battle = null
	_dialogue = null
	_gameplay_flow = null
	_decode_ctx = {}
	_encounter_bgm_slots.clear()
	_configured = false


func is_configured() -> bool:
	return _configured and _world != null and _registry != null and _get_live_exploration() != null


## 为进入的活动房间绑定玩家内容触发器：
## 1) 遭遇区域 EncounterZone2D：记录创作者原始禁用态、向实例注入运行期保留键、先同步 condition/clear_flag 再幂等绑定探索器；
## 2) 普通 MapPortal2D：幂等绑定探索器（保持普通门与第一方门行为零退化）；
## 3) 条件门 Area2D：按逐门独立元数据连接 body_entered / body_exited 与单次防重锁。
func bind_room(map_id: String, room: Node) -> Error:
	if not is_configured():
		return ERR_UNCONFIGURED
	if map_id.strip_edges().is_empty() or room == null or not is_instance_valid(room) or room.is_queued_for_deletion():
		return ERR_INVALID_PARAMETER

	unbind_room()

	var exp := _get_live_exploration()
	if exp == null:
		return ERR_UNAVAILABLE

	_active_room_map_id = map_id
	_active_room = weakref(room)

	var stack: Array[Node] = [room]
	while not stack.is_empty():
		var cur := stack.pop_back()
		if cur == null or not is_instance_valid(cur) or cur.is_queued_for_deletion():
			continue
		if cur is MapPortal2D:
			var p_err := (cur as MapPortal2D).bind_exploration(exp, room)
			if p_err != OK:
				unbind_room()
				return p_err
		elif cur is EncounterZone2D:
			var z_err := _bind_encounter_zone(cur as EncounterZone2D, exp, room)
			if z_err != OK:
				unbind_room()
				return z_err
		elif cur is Area2D and bool(cur.get_meta(&"pack_conditional_portal", false)):
			_bind_conditional_portal(cur as Area2D)

		for child in cur.get_children():
			if child is Node and is_instance_valid(child):
				stack.append(child)

	return OK


## 解除当前活动房间上挂载的条件门监听并清空瞬态追踪表。
func unbind_room() -> void:
	for pkey in _tracked_conditional_portals:
		var entry: Dictionary = _tracked_conditional_portals[pkey] as Dictionary
		var area_ref: Variant = entry.get("area", null)
		if area_ref is WeakRef:
			var raw_area: Variant = (area_ref as WeakRef).get_ref()
			if raw_area != null and is_instance_valid(raw_area) and raw_area is Area2D:
				var area := raw_area as Area2D
				var on_enter := _on_conditional_portal_body_entered.bind(int(pkey))
				var on_exit := _on_conditional_portal_body_exited.bind(int(pkey))
				if area.body_entered.is_connected(on_enter):
					area.body_entered.disconnect(on_enter)
				if area.body_exited.is_connected(on_exit):
					area.body_exited.disconnect(on_exit)
	_tracked_conditional_portals.clear()
	_tracked_zones.clear()
	_active_room = null
	_active_room_map_id = ""


## 按 ADR-0016 约定优先级处理一次通用玩家房间交互请求（由游戏在 _on_interaction_requested 中按需委派）：
## 0) 优先检测本交互点是否存在已确认拾取成功但待补派的任务事件（不受首次拾取条件阻断，绝不重发物品）；
## 1) 前置 condition 检查（不满足则发 locked 提示且零副作用）；
## 2) 一次性拾取（原子暂存提交物品 + 显式 pickup_flag 或默认房间状态键 -> 可选派发 quest_event_id）；
## 3) 对话（DialogueService.start_dialogue）；
## 4) 遭遇（检查 clear_flag -> 经唯一 ExplorationRunner.emit_encounter 转发）；
## 5) 普通查看（可选派发合法自定义 quest_event_id + 展示 inspect_text / display_name）。
func handle_interaction(interactable_id: String, payload: Dictionary) -> bool:
	if not is_configured() or interactable_id.strip_edges().is_empty():
		return false

	var exp := _get_live_exploration()
	var map_id := exp.get_active_map_id() if exp != null else ""
	if map_id.is_empty():
		map_id = _active_room_map_id

	var pickup_item := String(payload.get("pickup_item_id", "")).strip_edges() if payload.get("pickup_item_id", "") is String else ""
	var pickup_count := _read_positive_int(payload.get("pickup_count", 1), 1)
	var pickup_flag := String(payload.get("pickup_flag", "")).strip_edges() if payload.get("pickup_flag", "") is String else ""
	var pickup_text := String(payload.get("pickup_text", "")) if payload.get("pickup_text", "") is String else ""
	var already_taken_text := String(payload.get("already_taken_text", "")) if payload.get("already_taken_text", "") is String else ""
	var quest_event_id := String(payload.get("quest_event_id", "")).strip_edges() if payload.get("quest_event_id", "") is String else ""

	# 0. 优先识别本交互点是否存在「已确认拾取成功、但任务事件待补派」记录（不被首次拾取 condition 阻断）
	if not pickup_item.is_empty() and not quest_event_id.is_empty() and not map_id.is_empty():
		var pending_ev := _get_pending_pickup_event(map_id, interactable_id)
		if not pending_ev.is_empty() and pending_ev == quest_event_id and _is_pickup_already_taken(map_id, interactable_id, pickup_flag):
			return _retry_pending_pickup_event(map_id, interactable_id, pending_ev, already_taken_text)

	# 1. 前置条件检查（不满足则零副作用返回）
	var cond_raw: Variant = payload.get("condition", null)
	if cond_raw is Dictionary and not (cond_raw as Dictionary).is_empty():
		if not ConditionEvaluator.evaluate(cond_raw as Dictionary, _world, _get_quest_stages()):
			var locked_text := String(payload.get("locked_text", "")) if payload.get("locked_text", "") is String else ""
			message_requested.emit(locked_text if not locked_text.is_empty() else "目前还无法操作。", &"locked")
			return true

	# 2. 一次性拾取
	if not pickup_item.is_empty():
		return _handle_one_shot_pickup(
			map_id,
			interactable_id,
			pickup_item,
			pickup_count,
			pickup_flag,
			pickup_text,
			already_taken_text,
			quest_event_id
		)

	# 3. 声明式对话
	var dlg_id := String(payload.get("dialogue_id", "")).strip_edges() if payload.get("dialogue_id", "") is String else ""
	if not dlg_id.is_empty():
		var dlg := _get_live_dialogue()
		if dlg == null:
			message_requested.emit("对话服务不可用。", &"error")
			return true
		var cue := String(payload.get("dialogue_cue", "start")).strip_edges() if payload.get("dialogue_cue", "start") is String else "start"
		if cue.is_empty():
			cue = "start"
		var d_err := dlg.start_dialogue(dlg_id, cue)
		if d_err != OK and d_err != ERR_BUSY:
			message_requested.emit("无法开始对话（%s，错误码 %d）。" % [dlg_id, d_err], &"error")
		return true

	# 4. 交互触发遭遇（经唯一 ExplorationRunner.emit_encounter 路径转发，不在此处直接双启战斗）
	var enc_id := String(payload.get("encounter_id", "")).strip_edges() if payload.get("encounter_id", "") is String else ""
	if not enc_id.is_empty():
		var clear_flag := String(payload.get("clear_flag", "")).strip_edges() if payload.get("clear_flag", "") is String else ""
		if not clear_flag.is_empty() and bool(_world.get_flag(clear_flag, false)):
			var cleared_text := String(payload.get("cleared_text", "")) if payload.get("cleared_text", "") is String else ""
			message_requested.emit(cleared_text if not cleared_text.is_empty() else "此处遭遇已解决。", &"cleared")
			return true
		var bm_str := String(payload.get("battle_mode_id", "")).strip_edges() if payload.get("battle_mode_id", "") is String else ""
		var trig_meta: Dictionary = {}
		if not clear_flag.is_empty():
			trig_meta[RUNTIME_CLEAR_FLAG_KEY] = clear_flag
		var trig := EncounterTrigger.create(enc_id, StringName(bm_str), trig_meta)
		if not trig.is_valid() or exp == null:
			message_requested.emit("遭遇触发配置无效（%s）。" % enc_id, &"error")
			return true
		var emit_err := exp.emit_encounter(trig)
		if emit_err != OK and emit_err != ERR_BUSY:
			message_requested.emit("无法发起遭遇（%s，错误码 %d）。" % [enc_id, emit_err], &"error")
		return true

	# 5. 普通查看（含可选合法自定义任务事件）
	if not quest_event_id.is_empty():
		var q_res := _dispatch_quest_event(quest_event_id)
		if not bool(q_res["ok"]):
			var q_err: Error = q_res["error"] as Error
			quest_event_failed.emit(quest_event_id, q_err)
			message_requested.emit("任务事件派发失败（错误码 %d）。" % q_err, &"error")
			return true

	var inspect_text := String(payload.get("inspect_text", "")) if payload.get("inspect_text", "") is String else ""
	if not inspect_text.is_empty():
		message_requested.emit(inspect_text, &"inspect")
		return true
	var disp := String(payload.get("display_name", "")).strip_edges() if payload.get("display_name", "") is String else ""
	var label := disp if not disp.is_empty() else interactable_id
	message_requested.emit("查看了：%s" % label, &"inspect")
	return true


## 根据单次 EncounterTrigger 组装完整的 BattleRequest：
## - 复用 AuthoringRuntimeHelper.build_battle_request() 读取最终合并后的 ContentRegistry 遭遇与物品效果；
## - 应用触发器合法 battle_mode_id 覆盖；
## - 从本次 trigger.metadata 读取运行期保留键 RUNTIME_CLEAR_FLAG_KEY 并作为 set_flag 动作注入 reward_actions（由统一战斗结算原子提交）；
## - 经 PackPresentationHelper.apply_battle_request_bgm() 解析玩家遭遇 metadata.bgm_resource_id 与第一方开放曲目槽位。
func build_battle_request(
	trigger: EncounterTrigger,
	base_bgm_streams: Dictionary = {}
) -> BattleRequest:
	if not is_configured() or trigger == null or not trigger.is_valid():
		return null
	var req := AuthoringRuntimeHelper.build_battle_request(
		_registry,
		trigger.encounter_id,
		base_bgm_streams
	)
	if req == null:
		return null
	if not trigger.battle_mode_id.is_empty():
		req.battle_mode_id = trigger.battle_mode_id

	var clear_flag_raw: Variant = trigger.metadata.get(RUNTIME_CLEAR_FLAG_KEY, "")
	if clear_flag_raw is String:
		var clear_flag := String(clear_flag_raw).strip_edges()
		if not clear_flag.is_empty():
			if _action_catalog != null and not _action_catalog.has_action("set_flag"):
				return null
			_append_clear_flag_action_if_missing(req.reward_actions, clear_flag)

	PackPresentationHelper.apply_battle_request_bgm(req, _registry, _encounter_bgm_slots, _decode_ctx)
	if not req.is_valid():
		return null
	return req


## 经游戏委派按单次 EncounterTrigger 启动战斗（复用 GameplayFlowCoordinator 或 BattleRunner，绝不重写战斗流程）。
func start_encounter_from_trigger(
	trigger: EncounterTrigger,
	base_bgm_streams: Dictionary = {}
) -> Error:
	if not is_configured():
		return ERR_UNCONFIGURED
	if trigger == null or not trigger.is_valid():
		return ERR_INVALID_PARAMETER

	# 若本次触发携带的清除旗标已在 WorldState 中置位，直接拒绝重复开战
	var clear_flag_raw: Variant = trigger.metadata.get(RUNTIME_CLEAR_FLAG_KEY, "")
	if clear_flag_raw is String:
		var cf := String(clear_flag_raw).strip_edges()
		if not cf.is_empty() and bool(_world.get_flag(cf, false)):
			return ERR_ALREADY_EXISTS

	var req := build_battle_request(trigger, base_bgm_streams)
	if req == null:
		return ERR_INVALID_DATA

	var flow := _get_live_gameplay_flow()
	if flow != null:
		return flow.start_encounter(req)
	var bat := _get_live_battle()
	if bat != null:
		return bat.start_battle(req)
	return ERR_UNCONFIGURED


## 判断指定遭遇区域当前在世界/任务状态下是否允许触发（供调试与测试观察，不修改状态）。
func is_encounter_zone_active(zone: EncounterZone2D) -> bool:
	if zone == null or not is_instance_valid(zone) or _world == null:
		return false
	if not bool(zone.get_meta(&"pack_zone_base_enabled", zone.enabled)):
		return false
	var cf := String(zone.get_meta(&"pack_clear_flag", "")).strip_edges()
	if not cf.is_empty() and bool(_world.get_flag(cf, false)):
		return false
	var cond_raw: Variant = zone.get_meta(&"pack_condition") if zone.has_meta(&"pack_condition") else {}
	if cond_raw is Dictionary and not (cond_raw as Dictionary).is_empty():
		return ConditionEvaluator.evaluate(cond_raw as Dictionary, _world, _get_quest_stages())
	return true


## 判断指定房间的交互点是否存在待补派的任务事件。
func has_pending_pickup_event(map_id: String, interactable_id: String) -> bool:
	if _world == null or map_id.is_empty() or interactable_id.is_empty():
		return false
	return not _get_pending_pickup_event(map_id, interactable_id).is_empty()


## 主动刷新当前活动房间全部受管遭遇区域的 enabled 状态（WorldState/Quest 变更时亦自动触发）。
func refresh_active_room_zones() -> void:
	if not is_configured():
		return
	var live_room := _get_live_active_room()
	if live_room == null:
		return
	for zref in _tracked_zones:
		var raw_z: Variant = zref.get_ref()
		if raw_z != null and is_instance_valid(raw_z) and raw_z is EncounterZone2D:
			var zone := raw_z as EncounterZone2D
			if not zone.is_queued_for_deletion():
				zone.enabled = is_encounter_zone_active(zone)


func _bind_encounter_zone(zone: EncounterZone2D, exp: ExplorationRunner, room: Node) -> Error:
	var cf := String(zone.get_meta(&"pack_clear_flag", "")).strip_edges()
	var cond_raw: Variant = zone.get_meta(&"pack_condition") if zone.has_meta(&"pack_condition") else {}
	var has_cond := cond_raw is Dictionary and not (cond_raw as Dictionary).is_empty()
	if not cf.is_empty():
		var next_meta := zone.metadata.duplicate(true)
		next_meta[RUNTIME_CLEAR_FLAG_KEY] = cf
		zone.metadata = next_meta

	if not cf.is_empty() or has_cond:
		if not zone.has_meta(&"pack_zone_base_enabled"):
			var has_active_shape := _area_has_enabled_collision_shape(zone)
			var base_en := zone.enabled and zone.monitoring and zone.collision_mask != 0 and has_active_shape
			zone.set_meta(&"pack_zone_base_enabled", base_en)
		_tracked_zones.append(weakref(zone))
		# 必须先于 bind_exploration 同步 zone.enabled，避免条件未满时提前消耗 ONCE_PER_INSTANCE
		zone.enabled = is_encounter_zone_active(zone)
	return zone.bind_exploration(exp, room)


func _bind_conditional_portal(area: Area2D) -> void:
	if not bool(area.get_meta(&"pack_portal_enabled", true)):
		return
	var pkey := _next_portal_key
	_next_portal_key += 1
	_tracked_conditional_portals[pkey] = {
		"area": weakref(area),
		"locked": false,
		"tracked_body": null,
	}
	area.body_entered.connect(_on_conditional_portal_body_entered.bind(pkey), CONNECT_DEFERRED)
	area.body_exited.connect(_on_conditional_portal_body_exited.bind(pkey))


func _on_conditional_portal_body_entered(body: Variant, portal_key: int) -> void:
	if not is_configured() or not _tracked_conditional_portals.has(portal_key):
		return
	var entry: Dictionary = _tracked_conditional_portals[portal_key] as Dictionary
	if bool(entry.get("locked", false)):
		return
	var area := _get_entry_area(entry)
	if area == null or not area.is_inside_tree() or not area.can_process():
		return
	if not bool(area.get_meta(&"pack_portal_enabled", true)):
		return
	if not is_instance_valid(body) or not (body is Node):
		return
	var body_node := body as Node
	if body_node.is_queued_for_deletion() or not area.overlaps_body(body_node):
		return
	if not _shapes_currently_overlap(area, body_node):
		return
	var exp := _get_live_exploration()
	var room := _get_live_active_room()
	if exp == null or room == null or exp.is_suspended() or not exp.can_accept_gameplay_control():
		return
	if exp.get_active_room() != room:
		return
	var mode := exp.get_active_mode()
	if mode == null or body_node != mode.get_actor():
		return

	entry["locked"] = true
	entry["tracked_body"] = weakref(body_node)

	var cond_raw: Variant = area.get_meta(&"pack_portal_condition", {})
	var passed := true
	if cond_raw is Dictionary and not (cond_raw as Dictionary).is_empty():
		passed = ConditionEvaluator.evaluate(cond_raw as Dictionary, _world, _get_quest_stages())

	var pname := String(area.get_meta(&"pack_portal_name", String(area.name)))
	if not passed:
		var locked_text := String(area.get_meta(&"pack_portal_locked_text", ""))
		portal_locked.emit(pname, locked_text)
		if not locked_text.is_empty():
			message_requested.emit(locked_text, &"locked")
		return

	var target_map := String(area.get_meta(&"pack_portal_target_map_id", ""))
	var target_entry := String(area.get_meta(&"pack_portal_target_entry_id", "default"))
	var target_place_raw: Variant = area.get_meta(&"pack_portal_target_placement", {})
	var target_place: Dictionary = (target_place_raw as Dictionary).duplicate(true) if (target_place_raw is Dictionary) else {}
	var mode_ov := StringName(String(area.get_meta(&"pack_portal_mode_override", "")))
	var fade_sec := float(area.get_meta(&"pack_portal_fade_duration_sec", 0.0))

	var req := MapExitRequest.create(target_map, target_entry, target_place, mode_ov, fade_sec)
	if not req.is_valid():
		return
	exp.request_map_exit(req)


func _on_conditional_portal_body_exited(body: Variant, portal_key: int) -> void:
	if not _tracked_conditional_portals.has(portal_key):
		return
	var entry: Dictionary = _tracked_conditional_portals[portal_key] as Dictionary
	if not bool(entry.get("locked", false)):
		return
	var area := _get_entry_area(entry)
	if area == null or not area.is_inside_tree() or not area.can_process():
		return
	var exp := _get_live_exploration()
	var room := _get_live_active_room()
	# 战斗挂起、切房或非当前活动房间期间产生的 body_exited 绝不误解锁
	if exp == null or room == null or exp.is_suspended() or exp.get_active_room() != room:
		return
	if not is_instance_valid(body) or not (body is Node):
		return
	var body_node := body as Node
	var tracked_ref: Variant = entry.get("tracked_body", null)
	var tracked: Variant = (tracked_ref as WeakRef).get_ref() if (tracked_ref is WeakRef) else null
	if tracked == null or not is_instance_valid(tracked) or body_node != tracked:
		return
	if area.overlaps_body(body_node):
		return
	entry["locked"] = false
	entry["tracked_body"] = null


func _handle_one_shot_pickup(
	map_id: String,
	interactable_id: String,
	pickup_item: String,
	pickup_count: int,
	pickup_flag: String,
	pickup_text: String,
	already_taken_text: String,
	quest_event_id: String
) -> bool:
	if _is_pickup_already_taken(map_id, interactable_id, pickup_flag):
		message_requested.emit(already_taken_text if not already_taken_text.is_empty() else "这里已经空了。", &"already_taken")
		return true

	# 原子暂存提交：物品与拾取持久记录（显式 pickup_flag 或默认房间状态键）在同一 WorldState 事务中提交
	var staging := _world.clone_state()
	var mark_err: Error = OK
	if not pickup_flag.is_empty():
		mark_err = staging.set_flag(pickup_flag, true)
	else:
		if map_id.is_empty():
			mark_err = ERR_UNAVAILABLE
		else:
			mark_err = staging.set_room_value(map_id, _default_pickup_room_key(interactable_id), true)
	var item_err: Error = OK
	if mark_err == OK:
		item_err = staging.add_item(pickup_item, pickup_count)
	if mark_err != OK or item_err != OK:
		var stage_err := mark_err if mark_err != OK else item_err
		pickup_failed.emit(interactable_id, pickup_item, stage_err)
		message_requested.emit("无法拾取物品（错误码 %d）。" % stage_err, &"error")
		return true

	var commit_err := _world.commit_from_staging(staging)
	if commit_err != OK:
		pickup_failed.emit(interactable_id, pickup_item, commit_err)
		message_requested.emit("拾取提交失败（错误码 %d）。" % commit_err, &"error")
		return true

	# 单提交分界线已越过：在对外发出 pickup_granted 前，先完成关联任务事件派发与失败待补派记录写入，
	# 确保下游游戏在 pickup_granted 回调中立即自动存档时，拿到最终一致的物品、拾取状态、任务阶段或待补派记录。
	var final_text := pickup_text
	if final_text.is_empty():
		final_text = "获得了 %s × %d！" % [_resolve_item_display_name(pickup_item), pickup_count]

	var quest_failed := false
	var quest_err: Error = OK
	var pending_mark_err: Error = OK
	if not quest_event_id.is_empty():
		var q_res := _dispatch_quest_event(quest_event_id)
		if not bool(q_res["ok"]):
			quest_failed = true
			quest_err = q_res["error"] as Error
			pending_mark_err = ERR_UNAVAILABLE
			if not map_id.is_empty() and _world != null:
				pending_mark_err = _world.set_room_value(map_id, _pending_event_room_key(interactable_id), quest_event_id)

	# 最终权威状态已确定，依次对外发出语义结果通知（即使关联任务失败，物品确已发放，仍准确发出一次 pickup_granted）
	pickup_granted.emit(interactable_id, pickup_item, pickup_count)
	if quest_failed:
		quest_event_failed.emit(quest_event_id, quest_err)
		if pending_mark_err != OK:
			message_requested.emit(
				"已获得物品，但任务事件派发失败（错误码 %d）且记录待补派状态失败（错误码 %d）。" % [quest_err, pending_mark_err],
				&"error"
			)
		else:
			message_requested.emit(
				"已获得物品，但任务进度暂未推进（错误码 %d），排除原因后再次交互可补派任务事件。" % quest_err,
				&"error"
			)
		return true

	message_requested.emit(final_text, &"pickup")
	return true


func _retry_pending_pickup_event(
	map_id: String,
	interactable_id: String,
	pending_ev: String,
	already_taken_text: String
) -> bool:
	var q_res := _dispatch_quest_event(pending_ev)
	if not bool(q_res["ok"]):
		var q_err: Error = q_res["error"] as Error
		quest_event_failed.emit(pending_ev, q_err)
		message_requested.emit("任务事件补派仍未成功（错误码 %d），请排除原因后再次交互。" % q_err, &"error")
		return true

	# 补派成功（含正常无匹配规则的 ok=true）：失效化待补派记录，绝不重复发奖
	_world.set_room_value(map_id, _pending_event_room_key(interactable_id), "")
	var msg := already_taken_text if not already_taken_text.is_empty() else "已同步相关任务进度。"
	message_requested.emit(msg, &"quest_redelivered")
	return true


func _dispatch_quest_event(event_id: String) -> Dictionary:
	if _quests == null:
		return {"ok": false, "error": ERR_UNCONFIGURED, "transitions": [], "steps": 0}
	return _quests.dispatch_event(event_id)


func _on_dialogue_completed(dialogue_id: String) -> void:
	if not is_configured() or dialogue_id.strip_edges().is_empty() or _quests == null:
		return
	var ev := "dialogue_ended:" + dialogue_id
	var res := _dispatch_quest_event(ev)
	if not bool(res["ok"]):
		quest_event_failed.emit(ev, res["error"] as Error)


func _on_battle_finished(result: BattleResult) -> void:
	if not is_configured() or result == null or result.encounter_id.strip_edges().is_empty():
		return
	# 仅 VICTORY / SPARED 统一结算成功后派发标准战斗任务事件；FLED / DEFEATED 绝不派发
	if result.outcome != BattleResult.Outcome.VICTORY and result.outcome != BattleResult.Outcome.SPARED:
		return
	if _quests != null:
		var specific_ev := (
			("encounter_victory:" + result.encounter_id)
			if result.outcome == BattleResult.Outcome.VICTORY
			else ("encounter_spared:" + result.encounter_id)
		)
		var r1 := _dispatch_quest_event(specific_ev)
		if not bool(r1["ok"]):
			quest_event_failed.emit(specific_ev, r1["error"] as Error)
		var resolved_ev := "encounter_resolved:" + result.encounter_id
		var r2 := _dispatch_quest_event(resolved_ev)
		if not bool(r2["ok"]):
			quest_event_failed.emit(resolved_ev, r2["error"] as Error)
	refresh_active_room_zones()


func _on_world_flag_changed(_k: String, _v: Variant) -> void:
	refresh_active_room_zones()


func _on_world_inventory_changed(_k: String, _c: int) -> void:
	refresh_active_room_zones()


func _on_world_party_changed() -> void:
	refresh_active_room_zones()


func _on_world_room_state_changed(_r: String, _k: String, _v: Variant) -> void:
	refresh_active_room_zones()


func _on_quest_stage_changed(_qid: String, _f: String, _t: String) -> void:
	refresh_active_room_zones()


func _on_map_resumed(_map_id: String) -> void:
	refresh_active_room_zones()


func _connect_runtime_signals() -> void:
	if _world != null:
		if not _world.flag_changed.is_connected(_on_world_flag_changed):
			_world.flag_changed.connect(_on_world_flag_changed)
		if not _world.inventory_changed.is_connected(_on_world_inventory_changed):
			_world.inventory_changed.connect(_on_world_inventory_changed)
		if not _world.party_changed.is_connected(_on_world_party_changed):
			_world.party_changed.connect(_on_world_party_changed)
		if not _world.room_state_changed.is_connected(_on_world_room_state_changed):
			_world.room_state_changed.connect(_on_world_room_state_changed)
	if _quests != null:
		if not _quests.quest_stage_changed.is_connected(_on_quest_stage_changed):
			_quests.quest_stage_changed.connect(_on_quest_stage_changed)
	var exp := _get_live_exploration()
	if exp != null and not exp.map_resumed.is_connected(_on_map_resumed):
		exp.map_resumed.connect(_on_map_resumed)
	var dlg := _get_live_dialogue()
	if dlg != null and not dlg.dialogue_completed.is_connected(_on_dialogue_completed):
		dlg.dialogue_completed.connect(_on_dialogue_completed)
	var bat := _get_live_battle()
	if bat != null and not bat.battle_finished.is_connected(_on_battle_finished):
		bat.battle_finished.connect(_on_battle_finished)


func _disconnect_runtime_signals() -> void:
	if _world != null:
		if _world.flag_changed.is_connected(_on_world_flag_changed):
			_world.flag_changed.disconnect(_on_world_flag_changed)
		if _world.inventory_changed.is_connected(_on_world_inventory_changed):
			_world.inventory_changed.disconnect(_on_world_inventory_changed)
		if _world.party_changed.is_connected(_on_world_party_changed):
			_world.party_changed.disconnect(_on_world_party_changed)
		if _world.room_state_changed.is_connected(_on_world_room_state_changed):
			_world.room_state_changed.disconnect(_on_world_room_state_changed)
	if _quests != null:
		if _quests.quest_stage_changed.is_connected(_on_quest_stage_changed):
			_quests.quest_stage_changed.disconnect(_on_quest_stage_changed)
	var exp := _get_live_exploration()
	if exp != null and exp.map_resumed.is_connected(_on_map_resumed):
		exp.map_resumed.disconnect(_on_map_resumed)
	var dlg := _get_live_dialogue()
	if dlg != null and dlg.dialogue_completed.is_connected(_on_dialogue_completed):
		dlg.dialogue_completed.disconnect(_on_dialogue_completed)
	var bat := _get_live_battle()
	if bat != null and bat.battle_finished.is_connected(_on_battle_finished):
		bat.battle_finished.disconnect(_on_battle_finished)


func _is_pickup_already_taken(map_id: String, interactable_id: String, pickup_flag: String) -> bool:
	if not pickup_flag.is_empty():
		return bool(_world.get_flag(pickup_flag, false))
	if map_id.is_empty():
		return false
	return bool(_world.get_room_value(map_id, _default_pickup_room_key(interactable_id), false))


func _get_pending_pickup_event(map_id: String, interactable_id: String) -> String:
	if map_id.is_empty() or _world == null:
		return ""
	var raw: Variant = _world.get_room_value(map_id, _pending_event_room_key(interactable_id), "")
	return String(raw).strip_edges() if raw is String else ""


func _get_quest_stages() -> Dictionary:
	return _quests.get_stages_snapshot() if _quests != null else {}


func _resolve_item_display_name(item_id: String) -> String:
	if _registry != null and _registry.has_entry("items", item_id):
		var entry := _registry.get_entry("items", item_id)
		var disp := String(entry.get("display_name", "")).strip_edges()
		if not disp.is_empty():
			return disp
	return item_id


static func _live_node(ref: WeakRef) -> Node:
	if ref == null:
		return null
	var obj: Variant = ref.get_ref()
	if obj != null and is_instance_valid(obj) and obj is Node and not (obj as Node).is_queued_for_deletion():
		return obj as Node
	return null


func _get_live_exploration() -> ExplorationRunner:
	var n := _live_node(_exploration)
	return n as ExplorationRunner if n is ExplorationRunner else null


func _get_live_battle() -> BattleRunner:
	var n := _live_node(_battle)
	return n as BattleRunner if n is BattleRunner else null


func _get_live_dialogue() -> DialogueService:
	var n := _live_node(_dialogue)
	return n as DialogueService if n is DialogueService else null


func _get_live_gameplay_flow() -> GameplayFlowCoordinator:
	var n := _live_node(_gameplay_flow)
	return n as GameplayFlowCoordinator if n is GameplayFlowCoordinator else null


func _get_live_active_room() -> Node:
	return _live_node(_active_room)


static func _get_entry_area(entry: Dictionary) -> Area2D:
	var ref: Variant = entry.get("area", null)
	if not (ref is WeakRef):
		return null
	var n := _live_node(ref as WeakRef)
	return n as Area2D if n is Area2D else null


static func _default_pickup_room_key(interactable_id: String) -> String:
	var raw := _DEFAULT_PICKUP_KEY_PREFIX + interactable_id
	if raw.length() <= 128:
		return raw
	return _DEFAULT_PICKUP_KEY_PREFIX + interactable_id.sha256_text().substr(0, 32)


static func _pending_event_room_key(interactable_id: String) -> String:
	var raw := _PENDING_EVENT_KEY_PREFIX + interactable_id
	if raw.length() <= 128:
		return raw
	return _PENDING_EVENT_KEY_PREFIX + interactable_id.sha256_text().substr(0, 32)


static func _read_positive_int(raw: Variant, fallback: int) -> int:
	if raw is int:
		return clampi(int(raw), 1, WorldState.MAX_ITEM_STACK)
	if raw is float:
		var f: float = raw
		if not is_nan(f) and not is_inf(f) and floor(f) == f and f >= 1.0 and f <= float(WorldState.MAX_ITEM_STACK):
			return int(f)
	return fallback


static func _append_clear_flag_action_if_missing(actions: Array[Dictionary], clear_flag: String) -> void:
	for existing in actions:
		if String(existing.get("action", "")) == "set_flag":
			var p: Variant = existing.get("params", {})
			if p is Dictionary and String((p as Dictionary).get("flag", "")) == clear_flag and bool((p as Dictionary).get("value", false)):
				return
	actions.append({
		"action": "set_flag",
		"params": {"flag": clear_flag, "value": true},
	})


static func _area_has_enabled_collision_shape(area: Area2D) -> bool:
	for child in area.get_children():
		if child is CollisionShape2D:
			var cs := child as CollisionShape2D
			if not cs.disabled and cs.shape != null:
				return true
		elif child is CollisionPolygon2D:
			var cp := child as CollisionPolygon2D
			if not cp.disabled and cp.polygon.size() >= 3:
				return true
	return false


## 基于双方当前实时 global_transform 做精确几何重叠复核，拦截零秒进房时的滞后物理重叠。
static func _shapes_currently_overlap(area: Area2D, body: Node) -> bool:
	if not (body is CollisionObject2D):
		return true
	var col_body := body as CollisionObject2D
	var area_xform := area.global_transform
	var body_xform := col_body.global_transform
	if not area_xform.is_finite() or not body_xform.is_finite():
		return false
	for a_oid in area.get_shape_owners():
		if area.is_shape_owner_disabled(a_oid):
			continue
		var a_own_xform := area_xform * area.shape_owner_get_transform(a_oid)
		if not a_own_xform.is_finite():
			continue
		for ai in range(area.shape_owner_get_shape_count(a_oid)):
			var a_shape := area.shape_owner_get_shape(a_oid, ai)
			if a_shape == null:
				continue
			for b_oid in col_body.get_shape_owners():
				if col_body.is_shape_owner_disabled(b_oid):
					continue
				var b_own_xform := body_xform * col_body.shape_owner_get_transform(b_oid)
				if not b_own_xform.is_finite():
					continue
				for bi in range(col_body.shape_owner_get_shape_count(b_oid)):
					var b_shape := col_body.shape_owner_get_shape(b_oid, bi)
					if b_shape == null:
						continue
					if a_shape.collide(a_own_xform, b_shape, b_own_xform):
						return true
	return false
