# 可选默认 UI 与跨平台输入

依据项目「常用功能要有现成用法、但不强制绑死流程」的原则，引擎在 L4 插件包 `addons/starweave/ui/public/` 提供了四个**零外部素材、完全可选、可修改、可整体替换**的原生 UI 组件与输入辅助，同时在 L2 提供统一输入服务与默认可替换的多点虚拟触控层。

- **不并入 `GameRuntime`**：是否挂载、挂在哪一层 `CanvasLayer`、套用哪套 Godot `Theme` 完全由游戏主场景决定。
- **不耦合美术资产**：空贴图时自动以原生矢量/纯文本回退绘制，仅安装 `addons/starweave/` 即可在空白工程直接运行。

## 1. 四项可选默认 UI 组件（`addons/starweave/ui/public/`）

| 组件 | 预制场景 / 脚本 | 核心职责 | 绑定接口 |
| --- | --- | --- | --- |
| **默认对话框** (`DefaultDialogueBox`) | `addons/starweave/ui/public/default_dialogue_box.tscn` | 显示说话人与正文、键盘/手柄/摇杆/点击推进及分支选项选择，自动跳过条件不满足的禁用项，固定消费 `&"dialogue"` 焦点 | `bind(dialogue, input, focus)` / `unbind()` |
| **默认暂停与存读档菜单** (`DefaultPauseSaveMenu`) | `addons/starweave/ui/public/default_pause_save_menu.tscn` | 轻量单槽暂停菜单（继续、保存、读档、可选虚拟触控开关）与原生 `ScrollContainer` 长状态/存档恢复提示区，固定压入 `&"menu"` 焦点，动作通过语义信号委派游戏主场景 | `bind(input, focus)` / `unbind()` / `open_menu(vc_enabled, status_msg)` / `close_menu()` |
| **默认战斗表现层** (`DefaultBattleOverlay`) | `addons/starweave/ui/public/default_battle_overlay.tscn` | 渲染默认弹幕回合（心魂、弹幕框、多敌横滚、多物纵滚、四主指令直选）与最小对决战斗菜单，支持大尺寸自定义敌人贴图自适应缩放、动态窗口缩放选中项校正与拖动防误触 | `bind(battle, content_registry)` / `unbind()` |
| **摇杆菜单步进辅助** (`MenuAxisRepeater`) | `addons/starweave/ui/public/menu_axis_repeater.gd` | 记录上一次方向的 `RefCounted` 辅助，每个菜单各用一个实例，处理手柄/虚拟摇杆在菜单中的滞回步进与斜向去抖，游戏自定义菜单可直接复用 | `consume_move_vector(vec, input)` / `reset()` |

### 典型挂载与接线示例

在常驻主场景中，等 `runtime.boot(config)` 返回 `OK` 后调用一次 `setup_default_ui(runtime)`。下面的示例把存读档请求显示在菜单里，方便先检查接线。接入游戏时，将两个提示回调换成实际的保存和恢复流程，参考[沙盒主场景](../../samples/sandbox/main.gd)的 `_on_pause_save_requested` 和 `_on_pause_load_requested`。

```gdscript
extends Node2D

const DIALOGUE_BOX_SCENE := preload("res://addons/starweave/ui/public/default_dialogue_box.tscn")
const PAUSE_MENU_SCENE := preload("res://addons/starweave/ui/public/default_pause_save_menu.tscn")
const BATTLE_OVERLAY_SCENE := preload("res://addons/starweave/ui/public/default_battle_overlay.tscn")

var dialogue_box: DefaultDialogueBox
var pause_menu: DefaultPauseSaveMenu
var battle_overlay: DefaultBattleOverlay

func setup_default_ui(runtime: GameRuntime) -> void:
	dialogue_box = DIALOGUE_BOX_SCENE.instantiate()
	pause_menu = PAUSE_MENU_SCENE.instantiate()
	battle_overlay = BATTLE_OVERLAY_SCENE.instantiate()
	add_child(dialogue_box)
	add_child(pause_menu)
	add_child(battle_overlay)

	dialogue_box.bind(runtime.dialogue, runtime.input, runtime.focus)
	pause_menu.bind(runtime.input, runtime.focus)
	battle_overlay.bind(runtime.battle, runtime.content_registry)

	# 先演示暂停菜单的请求信号，暂不写入磁盘或切换触控层
	pause_menu.resume_requested.connect(pause_menu.close_menu)
	pause_menu.save_requested.connect(func(slot: String) -> void:
		pause_menu.set_status_message("收到保存请求：" + slot)
	)
	pause_menu.load_requested.connect(func(slot: String) -> void:
		pause_menu.set_status_message("收到读取请求：" + slot)
	)
	pause_menu.show_virtual_controls_toggle = false
	pause_menu.open_menu(false)
```

### 常用导出属性与定制能力

- **`DefaultDialogueBox`**：
  - `allow_cancel_action: bool`（默认 `false`，设为 `true` 时允许按取消键提前中止当前对话）；
  - `continue_button_text`、`continue_hint_text`、`choice_hint_text`：直接替换提示文案；
  - `set_horizontal_insets(left_px, right_px)`：在开启默认虚拟触控时预留左右安全走廊，避免遮挡左右触控区。
- **`DefaultPauseSaveMenu`**：
  - `slot_id`、`title_text`、`show_virtual_controls_toggle` 及各按钮文案导出属性；
  - `set_status_message(msg)` 写入的长文本（如数据包缺失恢复提示）包裹在原生 `ScrollContainer` 中，支持鼠标滚轮、触屏拖动以及键盘 `PgUp`/`PgDn`（溢出态亦支持 `←`/`→`）完整阅读而不把底部操作按钮挤出视口；
  - 同样提供 `set_horizontal_insets(left_px, right_px)` 避让虚拟触控。
- **`DefaultBattleOverlay`**：
  - 导出贴图位：`soul_texture`、`bullet_texture`、`default_enemy_texture` 与按敌人 ID 映射的 `enemy_textures: Dictionary`；任意尺寸自定义敌人贴图（如 `128×128`、`256×256`）均会按容器比例缩放展示，不会把弹幕区或底部主指令栏挤出屏幕；
  - 导出颜色位：`arena_border_color`、`arena_fill_color`；
  - 多敌列表、多物品列表与主指令栏采用原生 `ScrollContainer` 并区分触控拖动与点击，避免滑动浏览列表时误触发攻击或使用道具；
  - 鼠标或触控直接点选弹幕战斗主指令时，内部调用 `BulletTurnBattleSession.select_command(command, open_submenu)` 复用键盘和手柄的回合与焦点处理。

## 2. 跨平台统一输入与焦点隔离（L2）

玩法模块与默认 UI 绝不判断设备型号，统一通过三个协作服务驱动：

1. **`FocusStackService`** 维护输入焦点栈。探索使用默认栈底 `FocusStackService.DEFAULT_CONTEXT`（`&"gameplay"`）。对话、战斗和暂停菜单分别使用 `&"dialogue"`、`&"battle"` 和 `&"menu"`。只有栈顶上下文接收对应输入，关闭暂停菜单后恢复上一层焦点。
2. **`InputActionService`**：将键盘、手柄和虚拟触控统一汇聚为 `move_up` / `move_down` / `move_left` / `move_right`、`confirm`、`cancel`、`menu` 七个逻辑动作，可通过 `get_move_vector()` 读取方向向量。游戏可调用自定义按键映射接口覆盖默认键位；当焦点上下文切换或应用失焦/切后台时，服务立即清空残留按下态与方向向量，防止切回游戏后角色自行奔跑。
3. **`AppLifecycleService`**：统一转交窗口失焦、切后台与恢复前台通知并触发输入清零，由游戏自行决定暂停与恢复时机。

## 3. 默认可替换多点虚拟触控（`VirtualControlsOverlay`）

启用 `RuntimeBootConfig.enable_virtual_controls = true`（或独立挂载 `VirtualControlsOverlay` 并调用 `bind_input_service(input)`）即可获得默认移动端触控层：

- **真正多点并发**：左侧虚拟摇杆与右侧动作键按独立 `touch_index` 追踪，支持边摇杆移动/躲避弹幕边按确认/取消键；
- **安全区域自动映射**：通过 `VirtualControlsOverlay.map_display_safe_area_to_viewport(...)` 将操作系统刘海、圆角与系统手势区映射至逻辑视口坐标系，并监听 `Viewport.size_changed` 在窗口缩放或旋转时自动重排；
- **完全可替换**：游戏可通过 Godot `Theme` 换皮、继承调整布局，或直接关闭默认触控层改用自定义 `CanvasLayer` 并向 `InputActionService.set_virtual_move_vector()` / `set_action_pressed(..., InputActionService.SOURCE_VIRTUAL)` 上报动作。

> 下一步：查看七项 L2 服务全貌与第三方插件接入见[原生服务与可选第三方适配器](services-and-adapters.md)，或查阅完整接口清单见[扩展点与公开 API 速查](extension-reference.md)。
