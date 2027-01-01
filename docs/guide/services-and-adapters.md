# 原生服务与可选第三方适配器

L2 服务（`addons/starweave/engine/services/`）直接使用 Godot 原生 `Node` / `CanvasLayer` / `AudioStreamPlayer` / `Camera2D` / `Signal` 协作；L3 可选适配器（`addons/starweave/engine/adapters/`）在不内嵌第三方源码的前提下提供与社区插件的轻量对接。

## 1. 七项 L2 Godot 原生服务

| 服务类 | 核心职责 | 关键用法与不变量 |
| --- | --- | --- |
| `FocusStackService` | 有序上下文焦点栈 | 默认栈底为 `&"gameplay"`；菜单/对话通过 `push_context(&"menu", owner)` 获取令牌，退出或持有者节点释放时自动回收焦点 |
| `AppLifecycleService` | 失焦、切后台与恢复转发 | 去重重复 OS 通知，切后台/失焦时先发出 `input_reset_requested` 清空按键，恢复前台后由游戏决定何时继续 |
| `InputActionService` | 统一逻辑动作与方向输入 | 键盘、手柄与虚拟触控共用 `move_*`、`confirm`、`cancel`、`menu` 动作；菜单得焦时不会穿透到 `&"gameplay"`，失焦或改绑键位自动释放残留按下态 |
| `VirtualControlsOverlay` | 可替换默认多点虚拟触控层 | 独立追踪多指索引支持左手移动 + 右手动作并发；自动通过 `map_display_safe_area_to_viewport()` 将物理安全区映射至逻辑视口（兼容 `canvas_items` 与 `viewport` Stretch 黑边）并监听 `Viewport.size_changed` 自适应窄屏布局 |
| `AudioService` | BGM 与 SFX 通道池 | 切房时同曲续播。按先后顺序嵌套的片段可用 `push_bgm_snapshot()` 保存曲目和播放位置，再用 `pop_and_restore_bgm()` 恢复栈顶快照 |
| `SceneTransitionService` | 防重入切场与遮罩过渡 | 单次切场防并发锁；目标房间加载或挂载失败时保留当前活动房间不黑屏卡死 |
| `CameraService` + `DefaultCameraDriver` | 原生 `Camera2D` 协调与默认驱动 | 跟随目标、平滑插值、`int32` 边界校验、缩放、瞬移与峰值保留抖动；内置 `DefaultCameraDriver` 零第三方依赖可用 |
| `DialogueService` | 对话会话、焦点与暂存提交协调 | 内置 L1 `DeclarativeDialogueDriver`；统一采用「克隆 `staging` → 驱动执行 → 成功后一次性提交权威 `WorldState`」流程 |

### 战斗和剧情共用音乐服务

如果已为 `BattleRunner` 配置音频服务，并在请求中提供 `bgm_id` 和 `bgm_stream`，战斗会自行保存和释放快照。游戏无需再为同一场战斗压栈。剧情在战斗结束前切换到其他曲目时，战斗会保留正在播放的新曲。

需要自行管理可交错结束的片段时，用 `push_bgm_snapshot_token()` 保存快照并保留返回的正整数令牌。返回 `0` 表示栈已满，未保存快照。结束时在同一个服务上调用 `release_bgm_snapshot(token)`，只有该快照仍在栈顶才会恢复播放。其他系统已接管音乐时，传入 `release_bgm_snapshot(token, false)` 即可静默移除自己的快照。

### 对话服务的领域提交分界线

`DialogueService.start_dialogue()` 与 `DialogueService.advance()` 以 `WorldState.commit_from_staging(staging) == OK` 作为唯一不可混淆的分界线：

- **提交前失败或中断**：丢弃 `staging`，权威 `WorldState` 保持原样，返回非 `OK` 错误码。
- **提交返回 `OK` 之后**：领域变化已生效且只生效一次、绝不撤销；即便信号观察者随即触发切场或移出对话节点，接口仍返回 `OK` 如实反映领域已提交，同时归还焦点、取消驱动且不发射失效的 `line_presented`。调用方可通过 `is_active()` 或 `dialogue_ended` 获知表现会话是否仍在继续。

---

## 2. 轻量可选第三方适配器（零内嵌源码）

本插件包**不内嵌**任何第三方插件源码，以避免与下游工程自行升级插件产生版本、路径或 Autoload 冲突。以下两款适配器已在 **Godot 4.8 Standard** 下针对指定实测版本完成真实集成验证（更高上游版本须单独验证，不做无条件兼容承诺）：

- **`PhantomCameraDriver`**：已实测 `phantom-camera v0.12.1.1`（commit `83f3b1a`，MIT）。
- **`DialogueManagerDriver`**：已实测 `godot-dialogue-manager v4.3.0`（commit `48d7f71`，MIT）。

### 可选回退与移除第三方插件的准确边界

1. **无插件运行与回退**：引擎自身不依赖任何第三方插件；按第 3 节「先检测、再动态加载」的推荐写法编写启动脚本时，不安装第三方插件也能正常解析与运行，并自动回退至内置 `DefaultCameraDriver` 与 `DeclarativeDialogueDriver`（前提是你为需要回退的对话 ID 提供了原生声明式内容）。
2. **显式点名不静默降级**：自动回退仅适用于你在启动装配中显式写明的可选增强策略；直接调用 `select_driver(&"missing")` 或 `bind_driver_set(choices, &"missing")` 点名不存在的实现时，按契约返回 `ERR_DOES_NOT_EXIST` 并保留原状态。
3. **卸载第三方插件时的游戏工程清理**：若游戏作者在场景树中直接摆放了 `PhantomCameraHost` / `PhantomCamera2D` 节点，或在 `project.godot` 中启用了第三方插件、在脚本中直接引用第三方类型，移除插件时仍需清理对应插件启用配置与第三方专属场景节点，或为其提供原生场景替代方案；引擎不会把第三方专属资源自动转换为原生格式。

---

<a id="dual-plugin-setup"></a>

## 3. 单一 `EngineHost` 双插件组合装配完整示例

下面的脚本为**权威完整可运行启动示例**：无论你的工程未安装第三方插件、仅安装其中一款、还是同时安装并启用两款真实插件，均可直接解析运行——同一个 `EngineHost` 一次性锁定全部候选清单，不重复调用 `host.start()`，也不在顶层无条件 `preload()` 第三方 `.dialogue` 资源：

```gdscript
extends Node2D

const OPTIONAL_GDM_GUARD_PATH := "res://dialogues/guard.dialogue"

var world := WorldState.new()
var catalog := ActionCatalog.new()
var quests: QuestRunner = null
var registry: ContentRegistry = null

@onready var engine_host := EngineHost.new()
@onready var focus := FocusStackService.new()
@onready var lifecycle := AppLifecycleService.new()
@onready var input_svc := InputActionService.new()
@onready var camera_svc := CameraService.new()
@onready var dialogue_svc := DialogueService.new()
@onready var player := Node2D.new()

var main_camera: Camera2D = null
var pcam_drv: PhantomCameraDriver = null
var gdm_drv: DialogueManagerDriver = null

func _ready() -> void:
	# 1. 初始化第一方原生内容与领域服务（无第三方插件时也可独立运行的完整默认内容）
	var act_err := catalog.register_builtin_actions()
	if act_err != OK:
		push_error("注册内置动作失败: %s" % error_string(act_err))
		return

	var base_defs := {
		"dialogues": {
			"base:guard": {
				"id": "base:guard",
				"nodes": {
					"start": {
						"speaker": "守卫",
						"text": "出示 10 金币即可通行。",
						"choices": [
							{
								"text": "支付 10 金币",
								"next": "granted",
								"condition": {"type": "item_at_least", "item": "base:gold", "count": 10},
								"actions": [
									{"action": "remove_item", "params": {"item": "base:gold", "count": 10}},
									{"action": "set_flag", "params": {"flag": "gate_open", "value": true}},
								],
							},
							{"text": "离开", "next": "END"},
						],
					},
					"granted": {"speaker": "守卫", "text": "放行！", "next": "END"},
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

	# 2. 挂载常驻入口与 L2 原生服务
	add_child(engine_host)
	add_child(focus)
	add_child(lifecycle)
	add_child(input_svc)
	add_child(camera_svc)
	add_child(dialogue_svc)
	add_child(player)
	# 优先复用主场景中已摆放的 Camera2D（例如其下已挂载 PhantomCameraHost），不存在时自动创建
	main_camera = get_node_or_null("Camera2D") as Camera2D
	if main_camera == null:
		main_camera = Camera2D.new()
		add_child(main_camera)
	input_svc.bind_services(focus, lifecycle)

	# 3. 分别准备各扩展点候选清单（默认项均为内置 GDScript 实现）
	var cam_choices := ImplementationSet.new(DefaultCameraDriver.new())
	var initial_cam_id: StringName = &""
	if PhantomCameraDriver.is_plugin_available(get_tree()):
		pcam_drv = PhantomCameraDriver.new()
		var add_cam_err := cam_choices.add(&"phantom", pcam_drv)
		if add_cam_err != OK:
			push_error("登记 PhantomCameraDriver 失败: %s" % error_string(add_cam_err))
			return
		# 若主场景在 main_camera 下挂有 PhantomCameraHost，先调用 bind_phantom_host 使其待机，
		# 避免以默认驱动起步时被第三方宿主抢先覆写默认相机
		var existing_host := main_camera.get_node_or_null("PhantomCameraHost")
		var host_bound := false
		if existing_host != null:
			var host_err := pcam_drv.bind_phantom_host(existing_host)
			if host_err != OK:
				push_error("登记 PhantomCameraHost 失败: %s" % error_string(host_err))
				return
			host_bound = true
		# 仅当同时具备已绑定的宿主与当前场景 PhantomCamera2D 时立即作为初始驱动；否则先以默认驱动起步
		var room_pcam := get_node_or_null("PhantomCamera2D") as Node2D
		if host_bound and room_pcam != null:
			var pcam_err := pcam_drv.bind_phantom_camera(room_pcam)
			if pcam_err != OK:
				push_error("绑定 PhantomCamera2D 失败: %s" % error_string(pcam_err))
				return
			initial_cam_id = &"phantom"

	var dlg_choices := ImplementationSet.new(DeclarativeDialogueDriver.new(registry))
	var initial_dlg_id: StringName = &""
	if DialogueManagerDriver.is_plugin_available(get_tree()):
		# 仅在插件启用后动态加载 .dialogue 资源，严禁在基础启动脚本中无条件 preload()
		if ResourceLoader.exists(OPTIONAL_GDM_GUARD_PATH):
			var loaded_res := ResourceLoader.load(OPTIONAL_GDM_GUARD_PATH)
			if loaded_res == null:
				push_warning("加载第三方对话资源失败，继续使用默认声明式对话: %s" % OPTIONAL_GDM_GUARD_PATH)
			else:
				gdm_drv = DialogueManagerDriver.new()
				var reg_err := gdm_drv.register_resource("base:guard", loaded_res)
				if reg_err == OK:
					var add_dlg_err := dlg_choices.add(&"dialogue_manager", gdm_drv)
					if add_dlg_err != OK:
						push_error("登记 DialogueManagerDriver 失败: %s" % error_string(add_dlg_err))
						return
					initial_dlg_id = &"dialogue_manager"
				else:
					push_warning("注册第三方对话资源失败，继续使用默认声明式对话: %s" % error_string(reg_err))
					gdm_drv = null

	# 4. 在同一个 EngineHost 上一次性整批锁定全部候选清单
	var start_err := engine_host.start([cam_choices, dlg_choices])
	if start_err != OK:
		push_error("引擎入口整批启动失败: %s" % error_string(start_err))
		return

	# 5. 装配期一次性绑定各服务并完成相机/对话基础接线
	var bind_cam_set_err := camera_svc.bind_driver_set(cam_choices, initial_cam_id)
	if bind_cam_set_err != OK:
		push_error("绑定相机候选清单失败: %s" % error_string(bind_cam_set_err))
		return
	var bind_cam_err := camera_svc.bind_camera(main_camera)
	if bind_cam_err != OK:
		push_error("绑定 Camera2D 失败: %s" % error_string(bind_cam_err))
		return
	camera_svc.set_follow_target(player, true)

	var cfg_dlg_err := dialogue_svc.configure(registry, world, catalog, quests, focus)
	if cfg_dlg_err != OK:
		push_error("配置对话服务失败: %s" % error_string(cfg_dlg_err))
		return
	var bind_dlg_set_err := dialogue_svc.bind_driver_set(dlg_choices, initial_dlg_id)
	if bind_dlg_set_err != OK:
		push_error("绑定对话候选清单失败: %s" % error_string(bind_dlg_set_err))
		return
```

---

## 4. 两款适配器的专项用法与行为细节（局部片段）

### A. `PhantomCameraDriver` 房间节点挂载与控制权交接

- **场景节点准备**：安装并启用 `phantom-camera v0.12.1.1` 后，在常驻 `Camera2D` 下挂载 `PhantomCameraHost`，在房间场景放置 `PhantomCamera2D`。
- **切入房间时绑定当前房间的 `PhantomCamera2D`（局部片段）**：

```gdscript
if pcam_drv != null:
	var pcam_err := pcam_drv.bind_phantom_camera(room_phantom_camera_2d)
	if pcam_err != OK:
		push_error("绑定房间 PhantomCamera2D 失败: %s" % error_string(pcam_err))
```

- **实际控制权交接机制**：
  - 接管 `Camera2D` 时，`PhantomCameraDriver` 会自动发现 `Camera2D` 下的首个 `PhantomCameraHost` 子节点（或复用 `bind_phantom_host()` 显式登记的宿主），保存其原始 `host_layers`、`process_mode` 与 `Camera2D.top_level`，并将已缓存的缩放、阻尼、边界与目标同步至当前 `PhantomCamera2D`（保留策划在编辑器设置的 `FRAMED` 等非 `NONE` 跟随模式）。
  - 通过 `camera_svc.select_driver()` 切回内置 `DefaultCameraDriver` 时，`on_camera_unbound()` 会停止抖动、复位噪声、对宿主执行 `process_mode = Node.PROCESS_MODE_DISABLED` 与 `set_host_layers(0)` 并恢复 `Camera2D.top_level` 与 `offset`，确保原第三方宿主与跟随目标不再覆写默认相机，且不删除游戏作者持有的节点；随后重新调用 `camera_svc.bind_camera(main_camera)` 由默认驱动接管相机。
  - 若游戏以 `DefaultCameraDriver` 起步但 `Camera2D` 下已挂有 `PhantomCameraHost`，务必在启动装配阶段先调用 `pcam_drv.bind_phantom_host(host)` 使其进入挂起待机；后续调用 `camera_svc.select_driver(&"phantom")` 并重新 `bind_camera(main_camera)` 时会自动按原配置恢复宿主控制权。

### B. `DialogueManagerDriver` 的 `.dialogue` 剧本桥接写法（局部片段）

在第一方 `.dialogue` 剧本中可直接调用适配器提供的隔离状态桥接方法（全部查询只读、全部写入强制经由 `ActionCatalog` 白名单作用于当前步的隔离 `staging`，遵守 ADR-0007 统一提交分界线）。下面示例与第 3 节 `base:guard` 默认声明式对话保持一致的通行条件（只需持有 10 金币，可直接保存为 `res://dialogues/guard.dialogue` 搭配第 3 节脚本运行）：

```text
~ start
守卫: 出示 10 金币即可通行。 [#npc]
- 支付 10 金币 [if has_item("base:gold", 10) /] => granted
- 隐藏暗号 [#hide_if_disabled] [if has_flag("secret") /] => END
- 离开 => END

~ granted
do remove_item("base:gold", 10)
do set_flag("gate_open", true)
守卫: 放行！
=> END
```

- **进阶条件示例（组合任务阶段查询）**：若已在基础内容或玩家数据包中定义并由 `QuestRunner` 推进 `base:gate` 任务，可在同一选项条件中叠加任务阶段判断（需先完成前置任务定义，详见[领域状态、剧本、玩家包与存档](domain-and-saves.md#action-quest-engine)）：

```text
- 支付 10 金币 [if has_item("base:gold", 10) and is_quest_stage("base:gate", "permitted") /] => granted
```

- **可用桥接查询**：`has_flag(id)`、`get_flag(id, default)`、`get_item_count(id)`、`has_item(id, count := 1)`、`get_quest_stage(quest_id)`、`is_quest_stage(quest_id, stage)`。
- **可用桥接动作（均走 `ActionCatalog` 白名单）**：`run_action(action_name, params)`、`set_flag(id, value)`、`clear_flag(id)`、`add_item(id, count := 1)`、`remove_item(id, count := 1)`。
- **同步 Fail-Closed 边界**：首版同步 `DialogueService` 契约仅接受同步执行的桥接动作；若 `.dialogue` 中触发异步挂起表达式（例如 `do wait(1.0)`），适配器立即封存本次桥接对象并返回 `ERR_UNAVAILABLE`，整步丢弃 `staging`，杜绝半提交或滞后状态写入。
- **内容安全分工**：`.dialogue` 脚本仅面向随游戏工程发布的可信第一方内容；玩家自制数据包继续通过 `PackLoader` + `DeclarativeDialogueDriver` 使用纯 JSON 受限数据模型。

返回：[使用者指南总览](index.md)。
