# 中性沙盒试玩导览（「雾灯村与回声矿洞」）

仓库内置的官方中性示例沙盒位于 [`samples/sandbox/`](../../samples/sandbox/)，它不是引擎插件包 `addons/starweave/` 的一部分，而是一份可直接运行的完整 RPG 接入范例：用极少量业务代码串联官方默认入口 `GameRuntime`、Step 5B 第一方强类型资源、可选默认 UI、双探索模式、双战斗玩法、存读档及玩家内容包接入。

## 1. 运行方式

安装 **Godot 4.8 Standard** 后，在仓库根目录先完成首次导入，等 Godot 建立全局脚本类缓存。之后任选一种启动方式。

```bash
# 首次检出或清除 .godot/ 缓存后执行一次
godot --headless --path . --import

# 启动沙盒主场景
godot --path . res://samples/sandbox/main.tscn

# 指定自定义玩家内容包目录启动
godot --path . res://samples/sandbox/main.tscn -- --packs-dir=/path/to/my_packs

# 临时停用全部玩家内容包启动
godot --path . res://samples/sandbox/main.tscn -- --disable-packs
```

也可以在 Godot 4.8 编辑器中打开仓库根 `project.godot`，打开 `samples/sandbox/main.tscn` 并按 `F6`（或直接 `F5` 运行主场景）。

## 2. 默认操作键位对照

沙盒统一消费 L2 `InputActionService` 逻辑动作与默认可替换 `VirtualControlsOverlay` 虚拟触控，探索、对话、菜单与战斗共用同一套动作映射：

| 逻辑动作 | 键盘默认按键 | 手柄默认按键 | 虚拟触控 | 主要用途 |
| --- | --- | --- | --- | --- |
| 移动（`move_*`） | `W A S D` / `↑ ↓ ← →` | 十字键 / 左摇杆 | 左侧多点虚拟摇杆 | 俯视移动（支持斜向）、横版左右跑动与向上跳跃（W、↑ 或摇杆上推）、菜单光标切换、弹幕心魂躲避 |
| 确认（`confirm`） | `Z` / `Enter` / `Space` | `A` 键 | 右侧确认键 | 交互 NPC/宝箱/石碑、推进对话与选项、菜单确认、战斗出招 |
| 取消（`cancel`） | `X` / `Shift` | `B` 键 | 右侧取消键 | 返回上级子菜单、战斗对决逃跑（允许时） |
| 菜单（`menu`） | `Esc` / `C` | `Y` / `Start` | 右侧菜单键或顶栏按钮 | 打开/关闭暂停与存读档菜单 |

> 顶部 HUD 也提供虚拟触控开关按钮，方便在桌面窗口中直接切换预览触控布局与界面安全区避让效果。

## 3. 一段完整的试玩路线

| 步骤 | 所在地点与玩法 | 可以体验到的引擎能力 |
| --- | --- | --- |
| **1. 标题与开档** | 标题画面 | 由 `SaveRepository.has_slot("slot_1")` 检测是否存在既有存档；支持「新游戏」（同进程重开会通过 `WorldState.reset()` 与 `QuestRunner.import_state({})` 清空世界与任务进度，同时保留跨周目 `MetaProfile` 与磁盘旧档）与「读取存档」。 |
| **2. 俯视村庄探索** | 雾灯村（`base:village`，默认俯视探索） | 切换雾灯、开启一次性补给箱获得 `base:herb`、与守望者触发声明式分支对话（`base:guide_talk`）接取任务 `base:cavern_survey`，并在存档石碑处体验即时存档（存档前调用 `ExplorationRunner.sync_active_location()` 采集真实坐标与房间状态）。 |
| **3. 切入横版矿洞** | 回声矿洞（`base:cavern`，横版探索 `&"side"`） | 通过 `MapPortal2D` 触发淡入淡出切图，自动切换为横版物理移动与矿洞 BGM；保留村庄中获得的物品、旗标与任务状态。 |
| **4. 双战斗玩法体验** | 矿洞遭遇区与深处守卫 | 普通遭遇（`base:cavern_bat`）启动默认 UT 风格实时弹幕回合战斗（`BulletTurnBattleSession`），涵盖 `FIGHT` / `ACT` / `ITEM` / `MERCY` 与心魂躲避；守卫遭遇（`base:cavern_warden`）切换为具名最小对决战斗（`MinimalDuelBattleSession` / `&"duel"`），验证同场游戏逐遭遇切换战斗规则并共享同一结算策略。 |
| **5. 结算、返回与读档** | 返回雾灯村 / 重启游戏 | 胜利或饶恕由 `BattleSettlementPolicy` 单次原子结算并自动返回原房间坐标、恢复矿洞 BGM；战败由沙盒接管决定读档或回村复活（零永久写回）；通过暂停菜单保存后完全退出进程再重开读档，精确还原房间、坐标、血量、背包与任务阶段。 |
| **6. 玩家内容包扩展位** | 雾灯村北门 `village_north_gate` | 沙盒默认开放 `village_north_gate` 门锚点、`items/base:herb`、`duel` 玩法、`sandbox_heal_party` 动作及 4 项表现资源槽位；放入玩家包重启后即可从北门进入扩展房间，或替换村庄/洞穴/战斗音乐与贴图（详见[玩家内容包总览](player-packs.md)）。 |

## 4. 沙盒工程结构参考

如果想对照学习如何把引擎接入真实 RPG 工程，可直接阅读以下文件：

- [`samples/sandbox/main.gd`](../../samples/sandbox/main.gd)：常驻主场景入口，展示 `GameRuntime.boot()`、5B 内容束编译注入、信号接线、读档恢复顺序（`load_slot()` → `clear_active_map()` → `enter_from_saved_location()`）、切房三阶段失败兜底与玩家包只读安全模式。
- [`samples/sandbox/data/sandbox_bundle.tres`](../../samples/sandbox/data/sandbox_bundle.tres)：按章节拆分并组合 `village_bundle.tres` 与 `cavern_bundle.tres` 的强类型第一方 `ContentBundleResource` 示例。
- [`samples/sandbox/rooms/village.tscn`](../../samples/sandbox/rooms/village.tscn) 与 [`samples/sandbox/rooms/cavern.tscn`](../../samples/sandbox/rooms/cavern.tscn)：俯视与横版两类原生房间场景，展示 `RoomSettings`、`InteractableMarker2D`、`MapPortal2D`、`EncounterZone2D` 与动态贴图兼容检查（[`village_room.gd`](../../samples/sandbox/rooms/village_room.gd)）。
- [`samples/sandbox/ui/sandbox_hud.gd`](../../samples/sandbox/ui/sandbox_hud.gd)：游戏专属 HUD（血量/金币/任务目标/标题/战败页），与插件内置的可选默认 UI（`DefaultDialogueBox`、`DefaultPauseSaveMenu`、`DefaultBattleOverlay`）分工协作。

> 下一步：动手在空工程挂载引擎，请继续阅读[快速开始与默认入口装配](getting-started.md)或[第一方原生内容创作](authoring.md)。
