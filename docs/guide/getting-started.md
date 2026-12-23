# 快速开始与启动装配

Starweave · 星织以标准 Godot 插件包 `addons/starweave/` 交付。游戏自己掌握主场景、启动、暂停与切场时机；所有默认模块均使用纯 GDScript 实现，日常创作与试玩只需 **Godot 4.8 Standard**，无需安装任何第三方插件、Rust 或 .NET。

## 1. 在你的 Godot 工程中启用插件

1. 将本仓库的 `addons/starweave/` 复制或通过 `git submodule` / `git subtree` 挂载到你的 Godot 4.8 工程的 `res://addons/starweave/`。
2. 打开 Godot 编辑器，进入 **项目 → 项目设置 → 插件**，启用 **Starweave**。
3. 工程导入完成后，全部公开类（`EngineHost`、`ImplementationSet`、`WorldState`、`CameraService`、`DialogueService` 等）均可直接通过 `class_name` 使用。

## 2. 无扩展默认路径（完整可运行示例）

下面的完整主场景脚本**不依赖任何第三方插件**，可直接挂载到你的常驻主场景根节点运行，完成默认相机跟随与一段原生声明式对话：

```gdscript
extends Node2D

var world := WorldState.new()
var catalog := ActionCatalog.new()
var quests: QuestRunner = null
var registry: ContentRegistry = null

@onready var focus := FocusStackService.new()
@onready var lifecycle := AppLifecycleService.new()
@onready var input_svc := InputActionService.new()
@onready var touch_overlay := VirtualControlsOverlay.new()
@onready var camera_svc := CameraService.new()
@onready var dialogue_svc := DialogueService.new()
@onready var main_camera := Camera2D.new()
@onready var player := Node2D.new()

func _ready() -> void:
	# 1. 注册内置领域动作白名单并载入第一方原生内容（这里用最小内存定义演示）
	var act_err := catalog.register_builtin_actions()
	if act_err != OK:
		push_error("注册内置动作失败: %s" % error_string(act_err))
		return

	var base_defs := {
		"dialogues": {
			"base:welcome": {
				"id": "base:welcome",
				"nodes": {
					"start": {
						"speaker": "向导",
						"text": "欢迎来到默认原生世界。",
						"next": "END",
					},
				},
			},
		},
	}
	var pack_res := PackLoader.new().load_packs("0.1.0", base_defs)
	if not pack_res.ok:
		push_error("载入基础内容失败（%s）: %s" % [error_string(pack_res.error), str(pack_res.diagnostics)])
		return
	registry = pack_res.registry
	quests = QuestRunner.new(world, catalog)
	var quest_err := quests.load_from_registry(registry)
	if quest_err != OK:
		push_error("载入任务定义失败: %s" % error_string(quest_err))
		return

	# 2. 挂载原生 L2 服务与场景节点
	add_child(focus)
	add_child(lifecycle)
	add_child(input_svc)
	add_child(touch_overlay)
	add_child(camera_svc)
	add_child(dialogue_svc)
	add_child(main_camera)
	add_child(player)

	input_svc.bind_services(focus, lifecycle)
	touch_overlay.bind_input_service(input_svc)

	# 3. 使用内置默认相机驱动（DefaultCameraDriver）绑定 Camera2D 并跟随主角
	player.position = Vector2(110.0, 85.0)
	var cam_err := camera_svc.bind_camera(main_camera)
	if cam_err != OK:
		push_error("绑定默认相机失败: %s" % error_string(cam_err))
		return
	camera_svc.set_follow_target(player, true)

	# 4. 配置并使用内置默认声明式对话驱动（DeclarativeDialogueDriver）
	var cfg_err := dialogue_svc.configure(registry, world, catalog, quests, focus)
	if cfg_err != OK:
		push_error("配置对话服务失败: %s" % error_string(cfg_err))
		return
	dialogue_svc.line_presented.connect(func(line: DialogueLineView) -> void:
		print("[%s] %s" % [line.speaker, line.text])
	)
	var dlg_err := dialogue_svc.start_dialogue("base:welcome", "start")
	if dlg_err != OK:
		push_error("启动默认对话失败: %s" % error_string(dlg_err))
```

> 注：L4 官方「一挂即用」默认装配场景/节点规划在 Step 5 集成阶段提供，以省去下游工程重复书写基础服务接线代码。

## 3. 使用 `EngineHost` 与 `ImplementationSet` 装配可选实现

当游戏需要为一个或多个扩展点（相机驱动、对话驱动、存档存储后端等）提供可替换实现时，必须遵守 **单一 `EngineHost` 一次性整批锁定** 规则：

1. 为每个扩展点独立构造一份 `ImplementationSet.new(default_impl)`，默认项必须是真实可用的内置 GDScript 实现。
2. 仅在确认某项可选第三方插件可用（或你的第一方自定义实现就绪）时，才按需注册并选择它；**切勿在无插件工程中无条件选中依赖外部节点的第三方驱动**。
3. 将全部候选清单一次性传入**同一个**常驻 `EngineHost.start([set_a, set_b, ...])`，检查返回值为 `OK` 后，再分别绑定到对应服务。

下面展示单扩展点按可选策略装配相机驱动的**局部片段**——用于**替代第 2 节第 3 步**（须在首次 `camera_svc.bind_camera(...)` 锁定装配前调用 `bind_driver_set()`，并假定 `main_camera` 已优先复用主场景既有 `Camera2D` 或新建完成；同时接入多个插件的完整可运行启动脚本见[原生服务与可选第三方适配器](services-and-adapters.md#3-单一-enginehost-双插件组合装配完整示例)）：

```gdscript
var host := EngineHost.new()
add_child(host)

var cam_choices := ImplementationSet.new(DefaultCameraDriver.new())
var initial_cam_id: StringName = &""

# 仅在可选插件已启用时登记；同时存在已绑定的 PhantomCameraHost 与 PhantomCamera2D 时才作为初始驱动，
# 否则先以内置 DefaultCameraDriver 起步，确保镜头开箱即可跟随
if PhantomCameraDriver.is_plugin_available(get_tree()):
	var pcam_drv := PhantomCameraDriver.new()
	var add_err := cam_choices.add(&"phantom", pcam_drv)
	if add_err != OK:
		push_error("登记 PhantomCameraDriver 失败: %s" % error_string(add_err))
		return
	var existing_host := main_camera.get_node_or_null("PhantomCameraHost")
	var host_bound := false
	if existing_host != null:
		var host_err := pcam_drv.bind_phantom_host(existing_host)
		if host_err != OK:
			push_error("登记 PhantomCameraHost 失败: %s" % error_string(host_err))
			return
		host_bound = true
	var room_pcam := get_node_or_null("PhantomCamera2D") as Node2D
	if host_bound and room_pcam != null:
		var pcam_err := pcam_drv.bind_phantom_camera(room_pcam)
		if pcam_err != OK:
			push_error("绑定 PhantomCamera2D 失败: %s" % error_string(pcam_err))
			return
		initial_cam_id = &"phantom"

var start_err := host.start([cam_choices])
if start_err != OK:
	push_error("引擎入口启动失败: %s" % error_string(start_err))
	return

player.position = Vector2(110.0, 85.0)
var bind_err := camera_svc.bind_driver_set(cam_choices, initial_cam_id)
if bind_err != OK:
	push_error("绑定相机候选清单失败: %s" % error_string(bind_err))
	return
var cam_err := camera_svc.bind_camera(main_camera)
if cam_err != OK:
	push_error("绑定 Camera2D 失败: %s" % error_string(cam_err))
	return
camera_svc.set_follow_target(player, true)
```

### 装配边界与核心规则

- **一次性整批锁定**：每个 `EngineHost` 只允许成功调用一次 `start([...])`；若同一个工程同时接入相机和对话两个扩展点，必须把两份清单合并进同一次 `host.start([cam_choices, dlg_choices])`，不要重复调用 `host.start()` 或为每个扩展点新建无谓的入口。
- **装配截止时机**：服务在首次成功调用 `bind_driver_set(...)`、或以内置默认驱动正式投入运行使用（如 `CameraService.bind_camera()`、`DialogueService.start_dialogue()`）后，候选范围即永久固定。此后再次尝试 `bind_driver_set(...)` 返回 `ERR_ALREADY_IN_USE` 且保持原状态不变。
- **显式选择与可选回退区分**：
  - 按「可选增强策略」在启动时先检测能力再决定 `initial_id`（不存在时用 `&""` 走内置默认）；
  - 若业务代码明确点名某个不存在的 ID（例如 `select_driver(&"missing")` 或 `bind_driver_set(choices, &"missing")`），返回 `ERR_DOES_NOT_EXIST` 并保留原状态，绝不静默改用其他实现。
- **增删候选集合需重启游戏**：首版不支持运行中动态装卸插件代码或更换整份候选清单。

下一步建议阅读：[领域状态、剧本、玩家包与存档](domain-and-saves.md)。
