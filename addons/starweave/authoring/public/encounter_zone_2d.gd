# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name EncounterZone2D
extends Area2D
## L4 可选第一方 2D 遭遇区域组件。
## 基于 Godot 原生 Area2D 与 L3 EncounterTrigger 提交遭遇意图（通过既有 ExplorationRunner.emit_encounter()）；
## 战斗装配、统一结算、战败流向与永久清除旗标始终由游戏主场景与 WorldState 负责。
## - 调用 bind_exploration() / AuthoringRuntimeHelper.bind_room_triggers() 时，自动核对当前活动房间与受控主角。
## - 不绑定而直接手工连接 encounter_triggered 信号时，组件匹配所有通过原生碰撞层/遮罩过滤的 CharacterBody2D；
##   若同房内存在 CharacterBody2D 类型的 NPC，请使用 Godot 原生 collision_layer / collision_mask 限定只检测主角层。

const _TriggerBinding := preload("../internal/room_trigger_binding.gd")

enum TriggerPolicy {
	## 主角真正走出区域并再次进入后可重新触发（战斗挂起/恢复产生的物理信号不解锁）。
	REARM_ON_EXIT = 0,
	## 当前遭遇区域节点实例存续期间最多触发一次（与永久清除剧情状态严格区分）。
	ONCE_PER_INSTANCE = 1,
}

signal encounter_triggered(trigger: EncounterTrigger)

@export var encounter_id: String = ""
@export var battle_mode_id: StringName = &""
@export var trigger_policy: TriggerPolicy = TriggerPolicy.REARM_ON_EXIT
@export var metadata: Dictionary = {}
@export var enabled: bool = true

var _binding: RefCounted = _TriggerBinding.new()


func _ready() -> void:
	if not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered, CONNECT_DEFERRED)
	if not body_exited.is_connected(_on_body_exited):
		body_exited.connect(_on_body_exited)


## 可选：将本遭遇区域绑定至当前活动房间对应的 ExplorationRunner（幂等，重复调用不会重复派发事件）。
## 不调用时组件仍可通过 encounter_triggered 信号手工接线使用（角色筛选由 Godot 原生碰撞层/遮罩承担）。
func bind_exploration(exploration: ExplorationRunner, room: Node) -> Error:
	return _binding.bind(self, exploration, room)


## 按当前 Inspector 配置构造并校验 EncounterTrigger；配置非法时返回 null。
func build_encounter_trigger() -> EncounterTrigger:
	var trig := EncounterTrigger.create(encounter_id, battle_mode_id, metadata)
	return trig if trig.is_valid() else null


## 只读查询当前实例是否处于已触发待解锁（或已消耗）状态。
func is_disarmed() -> bool:
	return _binding.is_locked()


func _on_body_entered(body: Variant) -> void:
	if not _binding.can_trigger_entry(self, body, enabled, encounter_triggered.has_connections()):
		return
	var trig := build_encounter_trigger()
	if trig == null:
		return

	_binding.lock_for_body(body as Node)
	encounter_triggered.emit(trig.clone())
	if not is_instance_valid(self):
		return

	var exp: ExplorationRunner = _binding.resolve_forward_runner(self, body, enabled)
	if exp != null:
		exp.emit_encounter(trig)


func _on_body_exited(body: Variant) -> void:
	_binding.try_unlock_on_exit(self, body, trigger_policy == TriggerPolicy.REARM_ON_EXIT)
