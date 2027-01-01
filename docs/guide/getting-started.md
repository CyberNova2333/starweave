# 快速开始与默认入口装配

Starweave · 星织以标准 Godot 插件包 `addons/starweave/` 交付。游戏始终掌握常驻主场景、启动、暂停、界面与切场时机；所有默认模块均使用纯 GDScript 实现，日常创作与试玩只需 **Godot 4.8 Standard**，无需安装任何第三方插件、Rust 或 .NET。

## 1. 在空白或已有 Godot 4.8 工程中安装插件包

Starweave · 星织交付为标准 Godot 插件目录 `addons/starweave/`。候选发布包 `starweave-addon-0.1.0.zip` 的归档根目录直接为 `addons/starweave/`（无外层多余嵌套），提供三种等效安装方式（不建议把整个源码仓库根目录作为 Git Submodule 直接挂入 `addons/`，以免产生 `starweave/addons/starweave/` 双层嵌套导致 Godot 找不到脚本与场景）：

1. **方式一：Godot 4.8 编辑器内置安装器（推荐）**
   - 如随包附带 `starweave-addon-0.1.0.zip.sha256`，可先执行 `sha256sum -c starweave-addon-0.1.0.zip.sha256` 核对下载完整性（SHA-256 仅核对文件完整，不构成发布者密码学数字签名）。
   - 在 Godot 4.8 编辑器中打开工程 → 顶部 **Asset Store / AssetLib** → **Import...** → 选择 `starweave-addon-0.1.0.zip` → 保持默认的 **Ignore Asset Root 未勾选** → 确认安装预览路径全部位于 `res://addons/starweave/` 且无冲突提示 → 确认安装。
2. **方式二：直接解压发布包 ZIP 到工程根目录**
   - 在工程根目录执行 `unzip starweave-addon-0.1.0.zip -d <你的工程目录>/`（或用系统解压工具直接解压到包含 `project.godot` 的工程根目录）。
3. **方式三：手工复制 `addons/starweave/` 目录**
   - 将发布包解压后的 `addons/starweave/`（或从源码仓库取出的 `addons/starweave/`）整体复制到工程根目录下的 **`res://addons/starweave/`**。

安装后核对目录结构，确保关键文件直接位于以下路径（没有多套一层 `starweave/addons/starweave/`）：

```text
你的 Godot 工程/
├── project.godot
└── addons/
    └── starweave/
        ├── plugin.cfg
        ├── plugin.gd
        ├── runtime/
        │   └── game_runtime.tscn
        ├── authoring/public/
        ├── ui/public/
        ├── packs/public/
        └── engine/
```

打开 Godot 编辑器（或先在工程根目录执行一次 `godot --headless --path . --import`），等待导入与全局类扫描完成即可直接通过 `class_name` 使用公开类（`GameRuntime`、`RuntimeBootConfig`、`WorldState`、`ExplorationRunner`、`BattleRunner`、`SaveRepository` 等）。

**已有工程兼容性、全局类名冲突与旧版目录升级：**

- **空白工程与已有工程边界**：空白工程支持开箱安装；已有游戏工程在目标目录 `res://addons/starweave/` 不存在且无同名全局 `class_name` 冲突时支持正常安装。解压或导入发布包仅写入 `addons/starweave/`，**不会覆盖**工程根目录既有的 `README.md`、`LICENSE`、`project.godot` 或其他 `addons/<插件>/` 目录（只有主动启用编辑器插件时，Godot 才会按正常机制更新 `project.godot` 中的 `[editor_plugins]` 节）。
- **升级或替换已有 `addons/starweave/` 目录**：如果工程中已存在旧版或用户自行修改过的 `addons/starweave/`，**不要直接合并解压覆盖**（盲目合并会残留新版本已删除的旧 `.gd`、`.uid` 或自定义文件）。请按「**先备份工程与旧 `addons/starweave/` → 完整删除旧 `addons/starweave/` → 再干净解压或复制新版本 → 重新导入验证**」顺序替换；如遇异常可立即从备份恢复。
- **Godot 全局类名（`class_name`）冲突**：插件注册了一批通用命名的公开全局类（如 `GameRuntime`、`WorldState`、`ItemResource`、`CharacterResource` 等）。若已有工程也声明了同名 `class_name`，在 Godot 4.8 中 `godot --headless --import` 可能仍以 `0` 退出，但在编辑器打开或脚本加载时会因扫描顺序不同出现其中一方被遮蔽，并在控制台报 `Parse Error: Class "<类名>" hides a global script class.` 或触发关联资源脚本解析失败。请查看输出日志定位冲突脚本，将业务侧同名脚本重命名（或去掉全局 `class_name` 改为显式 `preload(...)`），然后重新导入工程。

**运行引擎与启用编辑器插件的分界：**

- **日常做游戏、运行 `GameRuntime`、使用第一方原生场景和资源**：完成上述安装和导入即可直接使用，**不需要**在项目设置中启用编辑器插件，也**不需要**手动添加全局 Autoload 或把每个模块注册为插件。
- **需要使用编辑器内「内容包工作台」Dock 或动作参数检查器助手**（主要用于制作和导出玩家内容包）：再前往 **项目 → 项目设置 → 插件** 勾选启用 **Starweave**（Godot 会正常更新 `project.godot` 的 `[editor_plugins]`；随时取消勾选即可完整卸载）。

<a id="first-room"></a>

## 2. 制作第一间可探索房间（推荐起步）

如果你刚在空白 Godot 4.8 工程中放好 `addons/starweave/`，无需先学习五层架构、内容束编译、扩展清单或战斗结算，只要三步就能做出一间可见、可移动、带墙体碰撞的 2D 俯视房间。

### 2.1 创建房间场景 `res://rooms/first_room.tscn`

新建一个 2D 场景，根节点为普通 `Node2D`，重命名为 `FirstRoom`，按下方节点树摆放并保存为 `res://rooms/first_room.tscn`：

```text
FirstRoom (Node2D)
├── Floor (ColorRect)
├── NorthWall (StaticBody2D)
│   ├── CollisionShape2D (RectangleShape2D)
│   └── Visual (ColorRect)
├── Entries (Node2D)
│   └── default (Marker2D)
└── Player (CharacterBody2D)
    ├── CollisionShape2D (RectangleShape2D)
    └── Body (ColorRect)
```

各节点关键属性（全部使用 Godot 原生节点，零外部美术素材）：

| 节点路径 | 检查器关键属性设置 | 作用 |
| --- | --- | --- |
| `Floor` | `z_index = -10`；在 **Layout → Transform** 中设 `Position = (0, 0)`、`Size = (480, 288)`；`Color = Color(0.18, 0.22, 0.28)` | 深色可见地板区域 |
| `NorthWall` | `Position = (240, 24)` | 房间北侧墙体（静态碰撞体） |
| `NorthWall/CollisionShape2D` | `Shape` 新建 `RectangleShape2D`，`Size = (480, 48)` | 阻挡主角穿墙的真实碰撞箱 |
| `NorthWall/Visual` | 在 **Layout → Transform** 中设 `Position = (-240, -24)`、`Size = (480, 48)`；`Color = Color(0.38, 0.46, 0.58)` | 与碰撞箱等大的墙体可见矩形 |
| `Entries/default` | `Position = (240, 144)` | 进入房间时主角默认出生位置 |
| `Player` | 保持节点名为 `Player`（位置任意，进房时自动对齐 `Entries/default`） | 默认探索模式自动识别的受控主角 |
| `Player/CollisionShape2D` | `Shape` 新建 `RectangleShape2D`，`Size = (24, 24)` | 主角碰撞箱 |
| `Player/Body` | 在 **Layout → Transform** 中设 `Position = (-12, -12)`、`Size = (24, 24)`；`Color = Color(0.95, 0.78, 0.28)` | 主角可见方块（以中心对齐） |

### 2.2 创建常驻主场景 `res://main.tscn` 与最小启动脚本

新建场景 `res://main.tscn`（根节点 `Node2D`，命名为 `Main`），为根节点附加脚本 `res://main.gd`，填入以下完整代码（若你已在编辑器中把 `res://addons/starweave/runtime/game_runtime.tscn` 作为子节点实例化在 `Main` 下，将创建逻辑改为 `runtime = $GameRuntime` 即可）：

```gdscript
extends Node2D

const RUNTIME_SCENE := preload("res://addons/starweave/runtime/game_runtime.tscn")
const FIRST_ROOM_SCENE := preload("res://rooms/first_room.tscn")

var runtime: GameRuntime = null


func _ready() -> void:
	# 1. 挂载官方默认入口（自带 Rooms、Battles 与 MainCamera 子节点）
	runtime = RUNTIME_SCENE.instantiate() as GameRuntime
	add_child(runtime)

	# 2. 启动默认能力（桌面键盘试玩如暂不需要屏幕虚拟触控，可先关闭）
	var cfg := RuntimeBootConfig.new()
	cfg.enable_virtual_controls = false
	var boot_err := runtime.boot(cfg)
	if boot_err != OK:
		push_error("默认入口启动失败（%s）: %s" % [error_string(boot_err), str(runtime.get_boot_diagnostics())])
		return

	# 3. 注册并进入你的第一间房间
	var reg_err := runtime.exploration.register_map("first_room", FIRST_ROOM_SCENE)
	if reg_err != OK:
		push_error("注册地图失败: %s" % error_string(reg_err))
		return

	var enter_err := await runtime.exploration.enter_map("first_room", "default")
	if enter_err != OK:
		push_error("进入房间失败: %s" % error_string(enter_err))
```

### 2.3 运行、预期画面与排障清单

按 **F6** 运行 `res://main.tscn`（或将其设为主场景按 **F5**）：

- **预期现象**：镜头自动对准画面中央的黄色方块主角，下方为深色地板，上方为灰蓝色北墙；按 **方向键** 或 **W A S D** 可以八方向平滑移动，向上撞到北墙时会被平稳挡住（若想同时预览屏幕虚拟摇杆与动作键，去掉 `cfg.enable_virtual_controls = false` 即可）。
- **看不到主角或地板**：检查 `Floor` 的 `z_index` 是否为负值（避免盖住主角）、`Player/Body` 与 `Floor` 在 **Layout → Transform** 中的 `Size`（宽、高）是否均大于 `0`，以及主场景里没有额外的 `Camera2D` 保持启用（`enabled = true`）或调用了 `make_current()` 抢占镜头。
- **主角显示正常但按键不动**：确认主角节点类型是 `CharacterBody2D` 且节点名正是 `Player`（否则默认俯视探索模式找不到主角），并确认没有其他界面主动压入 `&"menu"` 或 `&"dialogue"` 焦点。
- **主角能穿过墙体**：确认 `NorthWall` 是 `StaticBody2D` 且 `NorthWall/CollisionShape2D` 与 `Player/CollisionShape2D` 都已赋予非空 `RectangleShape2D` 且未勾选 `Disabled`。
- **提示找不到 `GameRuntime` 类**：确认插件路径正好是 `res://addons/starweave/runtime/game_runtime.gd`，且已让 Godot 完成一次工程导入。

### 2.4 下一步扩展这间房间

跑通第一间房间后，可以按你的需求继续阅读：

- 想给房间加上 NPC 对话、地图传送门、遭遇区域和 Inspector 内容资源：见[第一方原生内容创作](authoring.md)；
- 想体验俯视村庄、横版矿洞与两种战斗并处理返回和战败：见[从房间进入战斗，再回到原地](gameplay-flow.md)；
- 想直接挂载零素材默认对话框、暂停存读档菜单与战斗界面：见[可选默认 UI 与跨平台输入](default-ui-and-input.md)；
- 想让玩家在你的游戏里自制扩展房间与内容包：见[玩家内容包总览](player-packs.md)。

## 3. 最小接电校验与启动方式选择

### 3.1 最小接电校验（控制台验证对话与世界状态）

如果只是想在不搭建房间的情况下快速确认默认入口、声明式对话、相机跟随与世界状态已经接通，可以把以下脚本挂到任意 `Node2D` 主场景运行，观察「输出」面板打印的对白与旗标结果：

```gdscript
extends Node2D

const RUNTIME_SCENE := preload("res://addons/starweave/runtime/game_runtime.tscn")

var runtime: GameRuntime = null
var player := Node2D.new()


func _ready() -> void:
	# 1. 挂载官方默认入口（若已在编辑器里通过「实例化子场景」挂好，改用 get_node("GameRuntime") 即可）
	runtime = RUNTIME_SCENE.instantiate() as GameRuntime
	add_child(runtime)

	# 2. 准备一次性启动配置（若完全使用节点检查器默认值，也可直接调用 runtime.boot()）
	var cfg := RuntimeBootConfig.new()
	cfg.save_dir = "user://my_game_saves"
	cfg.base_definitions = {
		"dialogues": {
			"base:welcome": {
				"id": "base:welcome",
				"nodes": {
					"start": {
						"speaker": "向导",
						"text": "欢迎来到默认原生世界。",
						"actions": [
							{"action": "set_flag", "params": {"flag": "met_guide", "value": true}},
						],
						"next": "END",
					},
				},
			},
		},
	}

	# 3. 在父主场景 _ready() 显式启动一次，并检查错误码与诊断明细
	var boot_err := runtime.boot(cfg)
	if boot_err != OK:
		push_error("默认入口启动失败（%s）: %s" % [error_string(boot_err), str(runtime.get_boot_diagnostics())])
		return

	# 4. 直接访问已装配的公开模块与 Signal（游戏仍掌握主场景与所有玩法时机）
	player.position = Vector2(110.0, 85.0)
	add_child(player)
	runtime.camera.set_follow_target(player, true)

	runtime.dialogue.line_presented.connect(func(line: DialogueLineView) -> void:
		print("[%s] %s" % [line.speaker, line.text])
	)
	var dlg_err := runtime.dialogue.start_dialogue("base:welcome", "start")
	if dlg_err != OK:
		push_error("开启对话失败: %s" % error_string(dlg_err))
		return

	print("已写入旗标 met_guide = ", runtime.world_state.get_flag("met_guide", false))
```

### 3.2 显式 `boot(config)` 与自动启动 `auto_boot_on_ready` 的选择

`GameRuntime` 提供两种启动方式，**请二选一，不要混用**：

- **显式调用 `boot(config)`（推荐默认）**：`GameRuntime.auto_boot_on_ready` 默认为 `false`。因为 Godot 中**子节点的 `_ready()` 总是早于父主场景的 `_ready()` 执行**，保持默认关闭可以确保父主场景先准备好 `RuntimeBootConfig`（内容定义、玩家包路径、自定义 `ImplementationSet`、外部容器或存档目录），再统一调用一次 `runtime.boot(cfg)`。
- **自动启动 `auto_boot_on_ready = true`**：仅适合完全使用检查器默认导出项（无须在父节点代码里传 `RuntimeBootConfig`）的极简原型。你可以连接 `runtime.runtime_booted` 信号，或在父主场景 `_ready()` 中检查 `runtime.is_booted()` 与 `runtime.get_last_boot_error()`。
- **切勿混用**：若已勾选 `auto_boot_on_ready = true`，父主场景 `_ready()` 执行时入口已经完成启动，此时再次调用 `runtime.boot(...)` 会返回 `ERR_ALREADY_IN_USE`。

## 4. 使用 `RuntimeBootConfig` 定制内容、扩展与场景绑定

<a id="runtime-boot-extensions"></a>

### 4.1 定制扩展清单、动作与可选开关

`RuntimeBootConfig` 中未设置的字段会自动沿用 `GameRuntime` 检查器上的导出默认值：

```gdscript
var exp_modes := ImplementationSet.new(TopDownExplorationMode.new())
if exp_modes.add(&"side_view", SideScrollExplorationMode.new()) != OK:
	push_error("登记探索模式失败")
	return

var battle_modes := ImplementationSet.new(BulletTurnBattleSession.new())
if battle_modes.add(&"minimal_duel", MinimalDuelBattleSession.new()) != OK:
	push_error("登记战斗模式失败")
	return

var cfg := RuntimeBootConfig.new()
cfg.engine_version = "0.1.0"
cfg.save_dir = "user://my_game_saves"
cfg.exploration_mode_set = exp_modes
cfg.battle_mode_set = battle_modes
cfg.enable_virtual_controls = true # 也可按需设为 false 关闭不需要的可选服务
cfg.add_custom_action(
	"grant_badge",
	{"badge": {"type": "string", "required": true}},
	func(world: WorldState, params: Dictionary) -> Error:
		return world.set_flag("badge:" + String(params["badge"]), true)
)

var err := runtime.boot(cfg)
```

> 若你在 `cfg.dialogue_driver_set` 中将 `DeclarativeDialogueDriver.new()` 作为默认项或初始驱动，`GameRuntime.boot()` 会在加载内容后自动为它绑定 `ContentRegistry`，无须提前手工运行 `PackLoader`。

### 4.2 指定外部房间容器、战斗容器、相机与存档目录

如果主场景已经自行摆放了房间容器、战斗容器或主相机，有两种方式绑定给 `GameRuntime`（优先级：**`RuntimeBootConfig` 节点引用 > 检查器 `@export NodePath` > 预制内置子节点**）：

1. 在编辑器检查器的 **Scene Bindings** 分组填写 `rooms_container_path`、`battles_container_path`、`main_camera_path`；
2. 或在代码中设置 `cfg.rooms_container`、`cfg.battles_container`、`cfg.main_camera` 与 `cfg.save_dir`。

注意事项：
- 使用外部 `Camera2D`（或关闭 `enable_camera`）时，`GameRuntime` 会在启动成功后自动停用未使用的预制 `MainCamera`，避免双相机冲突，并保留外部相机的预设 `zoom`。
- `rooms_container` 与 `battles_container` 必须指向不同节点，且均不得指向 `GameRuntime` 自身、不得与 `main_camera` 重合或位于 `main_camera` 子树下。

### 4.3 直接访问已装配模块

启动成功后，`GameRuntime` 通过强类型只读属性直接暴露全部已启用模块，游戏按常规方式调用接口或监听原生 `Signal`：

| 层次 | 公开只读属性 | 典型用途 |
| --- | --- | --- |
| L0 | `runtime.engine_host` | 查验扩展清单锁定状态 |
| L1 | `runtime.world_state`、`runtime.meta_profile`、`runtime.content_registry`、`runtime.action_catalog`、`runtime.quest_runner`、`runtime.save_repository` | 读写剧情旗标、队伍与背包、派发任务事件、保存/读取槽位与跨周目档案 |
| L2 | `runtime.focus`、`runtime.lifecycle`、`runtime.input`、`runtime.virtual_controls`、`runtime.audio`、`runtime.transition`、`runtime.camera`、`runtime.dialogue` | 管理菜单焦点、响应后台暂停、控制 BGM 与相机、开启与推进对话 |
| L3 | `runtime.exploration`、`runtime.battle`、`runtime.gameplay_flow` | 注册并进入地图、发起遭遇与结算、衔接挂起与自动恢复（`gameplay_flow` 早于 `runtime_booted` 完成配置） |
| 场景绑定 | `runtime.rooms_container`、`runtime.battles_container`、`runtime.main_camera` | 查验当前绑定的容器与主相机（外部节点被销毁后安全返回 `null`） |

> 完整探索与双战斗联调玩法示例见[从房间进入战斗，再回到原地](gameplay-flow.md)。

<a id="default-ui"></a>

### 4.4 按需挂载官方默认 UI 组件（可选）

如果希望开箱获得对话框、暂停存读档菜单或默认战斗表现，可从 `res://addons/starweave/ui/public/` 按需实例化下列普通 Godot `CanvasLayer` 场景并调用 `bind(...)`；游戏可自由只选其中部分、通过 Godot `Theme` / 检查器导出属性 / 场景继承修改表现，或完全不挂载并改用自研界面（这些组件不强制并入 `GameRuntime`）：

- `default_dialogue_box.tscn`（`DefaultDialogueBox`）：`dialogue_box.bind(runtime.dialogue, runtime.input, runtime.focus)`；支持条件禁用项跳过、键盘/手柄/虚拟摇杆/触控与 `allow_cancel_action` / 文案导出项定制。
- `default_pause_save_menu.tscn`（`DefaultPauseSaveMenu`）：`pause_menu.bind(runtime.input, runtime.focus)`；轻量单槽菜单，发出 `resume_requested`、`save_requested(slot_id)`、`load_requested(slot_id)`、`virtual_controls_toggled(enabled)`，具体存档与暂停恢复仍由游戏主场景裁决。
- `default_battle_overlay.tscn`（`DefaultBattleOverlay`）：`battle_overlay.bind(runtime.battle, runtime.content_registry)`；同时支持默认弹幕战斗与最小对决，空贴图时自动走原生几何与纯文本回退，并支持多敌/多物滚动、动态窗口缩放与触控安全区避让（`set_horizontal_insets(left, right)`）。
- `MenuAxisRepeater`（`menu_axis_repeater.gd`）：轻量摇杆菜单滞回步进辅助，可在游戏自研标题页或自定义菜单中直接复用，无需复制步进逻辑。

## 5. 启动失败诊断与重试规则

`runtime.boot(cfg)` 返回非 `OK` 错误码时，可通过 `runtime.get_last_boot_error()` 与 `runtime.get_boot_diagnostics()` 查看结构化诊断（每项含 `stage`、`code`、`message` 或 `PackLoader` 原始诊断）：

```gdscript
var err := runtime.boot(cfg)
if err != OK:
	for diag in runtime.get_boot_diagnostics():
		push_error("[%s/%s] %s" % [diag.get("stage", ""), diag.get("code", ""), diag.get("message", "")])
```

请留意不同失败阶段在重试时的区别：

- **阶段 1（预检失败）与阶段 2（`EngineHost.start()` 失败）**：例如 `save_dir` 非法或纯空白、`engine_version` 不合法、容器碰撞、玩家包校验失败、自定义动作重名，或传入了重复/已锁定的 `ImplementationSet`。阶段 1 预检失败时不会创建新的子节点；阶段 2 的 `EngineHost.start()` 失败时，会清理本次启动过程中创建的临时节点。两个阶段失败返回后均不会遗留本次创建的子节点，也不会锁定任何新的候选清单。修正配置后，可以在同一个 `GameRuntime` 实例上重新调用 `boot()`。
- **阶段 3（`EngineHost.start()` 锁定清单后的绑定失败）**：例如 `default_battle_mode_id` / `initial_camera_driver_id` 在清单中不存在、自定义模式类型不符，或 `save_storage_set` 默认后端不满足 `SaveStorageContract`。此时 `GameRuntime` 会安全回滚清理本次新建的全部节点，保持 `is_booted() == false` 且不发射 `runtime_booted`；但**该次传入并已被 `EngineHost` 锁定的 `ImplementationSet` 对象已经处于永久只读状态，不能原样复用**（原样再传会在 `EngineHost.start()` 返回 `ERR_ALREADY_IN_USE`）。重试时必须重新构造未锁定的 `ImplementationSet` 与修正后的配置。

## 6. 多实例运行状态与默认持久化目录边界

`GameRuntime` 不是 Autoload，也不持有全局单例表。关于同一进程中多个 `GameRuntime` 实例的隔离边界，规则如下：

- **运行状态与服务实例各自独立**：每个 `GameRuntime` 拥有独立的 `WorldState`、`MetaProfile`、`QuestRunner`、`FocusStackService`、`AppLifecycleService`、`InputActionService`、`ExplorationRunner`、`BattleRunner` 等实例，内存状态互不干扰。
- **默认本地存档目录统一为 `user://saves`**：普通单实例游戏开箱即用即可获得稳定、可预测的存档目录。如果同一进程内两个实例都使用默认 `save_dir`，它们会读写同一套磁盘存档文件。
- **需要持久化数据相互隔离时**：由游戏为各实例显式指定独立且稳定的 `cfg.save_dir`（如 `user://saves_profile_a` 与 `user://saves_profile_b`），或在测试与自定义存储场景下分别传入独立的 `cfg.save_storage_set`。

---

## 7. 进阶路径：手工装配底层服务与逐个接线

如果游戏需要完全自定义节点树结构、仅启用极少数 L1/L2 能力，或自行控制每个模块的装配顺序，也可以不使用 `GameRuntime`，直接手工装配底层模块。

### 7.1 无扩展纯手工装配最小示例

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

	player.position = Vector2(110.0, 85.0)
	var cam_err := camera_svc.bind_camera(main_camera)
	if cam_err != OK:
		push_error("绑定默认相机失败: %s" % error_string(cam_err))
		return
	camera_svc.set_follow_target(player, true)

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

### 7.2 手工使用 `EngineHost` 与 `ImplementationSet` 装配可选实现

当手工接线并接入可选第三方驱动或自定义策略时，须遵守 **单一 `EngineHost` 一次性整批锁定** 规则：将全部候选清单合并进同一次 `host.start([set_a, set_b, ...])`，检查返回 `OK` 后再分别绑定至服务。下面展示单扩展点按可选策略替换 7.1 节相机绑定的局部片段（双插件组合装配完整示例见[原生服务与可选第三方适配器](services-and-adapters.md#dual-plugin-setup)）：

```gdscript
var host := EngineHost.new()
add_child(host)

var cam_choices := ImplementationSet.new(DefaultCameraDriver.new())
var initial_cam_id: StringName = &""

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

### 通用装配规则速览

- **一次性整批锁定**：每个 `EngineHost` 只允许成功调用一次 `start([...])`；增删候选集合需重启游戏。
- **装配截止时机**：服务在首次成功 `bind_*_set(...)` 或首次正式投入运行使用后候选范围即永久固定，后续换绑清单返回 `ERR_ALREADY_IN_USE`。
- **显式选择不静默降级**：显式点名不存在的 ID 返回 `ERR_DOES_NOT_EXIST` 并保留原状态。

下一步建议阅读：[领域状态、剧本、玩家包与存档](domain-and-saves.md)。
