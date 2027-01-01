# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name MapPortal2D
extends Area2D
## L4 可选第一方 2D 地图出口组件。
## 基于 Godot 原生 Area2D 与 L3 MapExitRequest 提交切图意图；门锁、条件检查、实际切场与失败处理始终由游戏主场景决定。
## - 调用 bind_exploration() / AuthoringRuntimeHelper.bind_room_triggers() 时，自动核对当前活动房间与受控主角。
## - 不绑定而直接手工连接 exit_triggered 信号时，组件匹配所有通过原生碰撞层/遮罩过滤的 CharacterBody2D；
##   若同房内存在 CharacterBody2D 类型的 NPC，请使用 Godot 原生 collision_layer / collision_mask 限定只检测主角层。

const _TriggerBinding := preload("../internal/room_trigger_binding.gd")

signal exit_triggered(request: MapExitRequest)

@export var target_map_id: String = ""
@export var target_entry_id: String = "default"
@export var mode_override: StringName = &""
@export_range(0.0, 10.0, 0.05) var fade_duration_sec: float = 0.0
@export var target_placement: Dictionary = {}
@export var enabled: bool = true

var _binding: RefCounted = _TriggerBinding.new()


func _ready() -> void:
	if not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered, CONNECT_DEFERRED)
	if not body_exited.is_connected(_on_body_exited):
		body_exited.connect(_on_body_exited)


## 可选：将本出口绑定至当前活动房间对应的 ExplorationRunner（幂等，重复调用不会重复派发事件）。
## 不调用时组件仍可通过 exit_triggered 信号手工接线使用（角色筛选由 Godot 原生碰撞层/遮罩承担）。
func bind_exploration(exploration: ExplorationRunner, room: Node) -> Error:
	return _binding.bind(self, exploration, room)


## 按当前 Inspector 配置构造并校验 MapExitRequest；配置非法时返回 null。
func build_exit_request() -> MapExitRequest:
	var req := MapExitRequest.create(
		target_map_id,
		target_entry_id,
		target_placement,
		mode_override,
		fade_duration_sec
	)
	return req if req.is_valid() else null


func _on_body_entered(body: Variant) -> void:
	if not _binding.can_trigger_entry(self, body, enabled, exit_triggered.has_connections()):
		return
	var req := build_exit_request()
	if req == null:
		return

	_binding.lock_for_body(body as Node)
	exit_triggered.emit(req.clone())
	if not is_instance_valid(self):
		return

	var exp: ExplorationRunner = _binding.resolve_forward_runner(self, body, enabled)
	if exp != null:
		exp.request_map_exit(req)


func _on_body_exited(body: Variant) -> void:
	_binding.try_unlock_on_exit(self, body, true)
