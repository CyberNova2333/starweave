# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name RuntimeBootConfig
extends RefCounted
## 官方默认装配入口 GameRuntime 的一次性启动配置对象。
## 未显式覆盖的可选项自动沿用 GameRuntime 节点自身的 Inspector 导出默认值。

## 引擎语义化版本号（空字符串表示沿用 GameRuntime.engine_version）。
var engine_version: String = ""

## 第一方基础内容定义字典（传入 PackLoader.load_packs 的 base_definitions）。
var base_definitions: Dictionary = {}

## 第一方基础资源定义字典（传入 PackLoader.load_packs 的 base_resources）。
var base_resources: Dictionary = {}

## 玩家内容包路径列表（支持目录与 .zip 只读归档，按玩家排序合并）。
var pack_paths: PackedStringArray = PackedStringArray()

## 游戏作者明确开放给玩家 datapack 覆写的目标集合（Array / PackedStringArray / Dictionary）。
var open_override_targets: Variant = []

## 游戏作者明确开放给玩家 resourcepack 覆写的目标集合（Array / PackedStringArray / Dictionary）。
var open_resource_targets: Variant = []

## 是否自动注册 ActionCatalog 内置安全领域动作（set_flag / clear_flag / add_item / remove_item 等）。
var register_builtin_actions: bool = true

## 额外注册的白名单自定义动作列表；每项为 {"name": String, "schema": Dictionary, "handler": Callable}。
var custom_actions: Array[Dictionary] = []

## 启动装配后是否立即封装 ActionCatalog 防止运行期动态改写白名单。
var seal_action_catalog: bool = true

## 存档根目录（空字符串表示沿用 GameRuntime.save_dir；仅当 save_storage_set 为空时用于默认本地文件后端）。
var save_dir: String = ""

## 槽位存档 Schema 版本（null 表示沿用 GameRuntime.slot_schema_version；非空时须为 >= 1 的整数）。
var slot_schema_version: Variant = null

## 跨周目档案 Schema 版本（null 表示沿用 GameRuntime.meta_schema_version；非空时须为 >= 1 的整数）。
var meta_schema_version: Variant = null

## 可选自定义存储后端候选清单（未锁定 ImplementationSet；默认项须满足 SaveStorageContract）。
var save_storage_set: ImplementationSet = null

## 可选自定义相机驱动候选清单与初始驱动 ID（仅在启用相机服务时生效）。
var camera_driver_set: ImplementationSet = null
var initial_camera_driver_id: StringName = &""

## 可选自定义对话驱动候选清单与初始驱动 ID（仅在启用对话服务时生效）。
## 若默认项或初始选定项为 DeclarativeDialogueDriver，GameRuntime 启动时会自动绑定已加载的 ContentRegistry。
var dialogue_driver_set: ImplementationSet = null
var initial_dialogue_driver_id: StringName = &""

## 可选自定义探索玩法模式候选清单与默认模式 ID。
var exploration_mode_set: ImplementationSet = null
var default_exploration_mode_id: StringName = &""

## 可选自定义战斗玩法、伤害公式与结算策略候选清单及默认 ID。
var battle_mode_set: ImplementationSet = null
var default_battle_mode_id: StringName = &""
var damage_formula_set: ImplementationSet = null
var default_damage_formula_id: StringName = &""
var settlement_policy_set: ImplementationSet = null
var default_settlement_policy_id: StringName = &""

## 可选功能开关覆写（null 表示沿用 GameRuntime 节点 @export 值；非空时须为 bool）。
var enable_virtual_controls: Variant = null
var enable_audio: Variant = null
var enable_transition: Variant = null
var enable_camera: Variant = null
var enable_dialogue: Variant = null
var enable_gameplay_flow: Variant = null

## 可选外部场景容器与相机覆盖（优先级高于 GameRuntime 的 @export NodePath 与内置默认子节点）。
var rooms_container: Node = null
var battles_container: Node = null
var main_camera: Camera2D = null


## 便捷追加一条自定义白名单动作定义，支持链式配置。
func add_custom_action(action_name: String, param_schema: Dictionary, handler: Callable) -> RuntimeBootConfig:
	custom_actions.append({
		"name": action_name,
		"schema": param_schema,
		"handler": handler,
	})
	return self
