# 常见问题与首版边界

本页整理接入 Starweave · 星织、制作第一方或玩家内容包时最常遇到的问题、常见误区及首版明确不支持的范围。

## 1. 环境与安装

### 需要安装 Rust、.NET 或 Node.js 才能用引擎做游戏吗？

**不需要。** 普通游戏开发、第一方内容创作、官方沙盒试玩与玩家内容包制作仅需 **Godot 4.8 Standard**（纯 GDScript 默认实现）。

- `Python 3.10+` 仅用于本引擎仓库自身的静态护栏与本地 Git 钩子；
- `Node.js` 与 `pnpm` 仅用于构建 `docs-site/` 产品文档站，绝不进入插件包 `addons/starweave/`；
- `Rust / GDExtension` 仅在首版发布前用于独立验证跨语言公开契约。

### 复制 `addons/starweave/` 到新工程后，需要启用编辑器插件或手动添加 Autoload 吗？

**运行游戏不需要。** Starweave 刻意不使用全局 Autoload 或服务定位器单例，也不要求把内置模块或第一方业务逐个注册为插件：

- **运行引擎、使用默认入口与第一方原生场景/资源**：将仓库内的 `addons/starweave/` 复制到目标工程的 `res://addons/starweave/` 并等待 Godot 完成导入即可，无须启用编辑器插件，直接在常驻主场景挂载 `addons/starweave/runtime/game_runtime.tscn` 并调用 `boot(config)`（或手工装配所需节点）。
- **使用编辑器「内容包工作台」Dock 与动作参数检查器助手**：仅在需要可视化制作、检查或导出玩家内容包时，才需前往 **项目 → 项目设置 → 插件** 勾选启用 **Starweave**。

## 2. 运行期行为与常见坑位

### 为什么启动后不能中途再换一份新的 `ImplementationSet`？

按架构约定，候选实现集合在启动期一次性检查并锁定。运行期可以在**已锁定清单内**按 ID 自由切换（如每张地图换探索模式、每场遭遇换战斗玩法、运行中切换相机或对话驱动），但若要增删候选实现必须重启游戏，以此消除运行期热重装导致的跨清单状态错位与回滚复杂度。

### 为什么手动存档前要调用 `ExplorationRunner.sync_active_location()`？

探索模式不会每帧向 `WorldState` 写入坐标与房间状态。房间切换与进入战斗挂起时，`ExplorationRunner` 会自动采集位置与房间状态；但在房间内静止站立后直接点暂停菜单保存时，需先调用 `runtime.exploration.sync_active_location()`，再调用 `save_repository.save_slot(...)`，才能确保读档回到当前真实站位并保留房间自定义状态。

### 为什么读档成功后要先 `clear_active_map()` 再 `enter_from_saved_location()`？

`ExplorationRunner` 在正常切房时会触发旧房间的 `save_room_state()` 钩子。若在 `save_repository.load_slot()` 刚把新状态载入 `WorldState` 后直接切房而不先退役旧房间，旧房间的保存钩子可能把旧状态反向写回刚读取的新 `WorldState`。因此读档统一顺序为：**`load_slot()` → 成功后 `clear_active_map()` → `enter_from_saved_location()`**。

### 任务监听对话完成时，应该用 `dialogue_ended` 还是 `dialogue_completed`？

请务必区分二者语义：

- `DialogueService.dialogue_ended(dialogue_id)`：对话无论正常结束、玩家主动取消还是离树中止都会发出（主要用于关闭对话框 UI）；
- `DialogueService.dialogue_completed(dialogue_id)`：仅在对话正常走到终结且暂存状态提交成功后发出一次，用于驱动剧情/任务完成事件（`PlayerContentBridge` 也是仅在收到 `dialogue_completed` 后派发 `dialogue_ended:<id>` 标准任务事件）。

### 同一进程点击「新游戏」重开时，为什么任务进度还留在上次？

`WorldState.reset()` 仅重置世界状态（队伍、背包、旗标、房间状态、位置），不反向持有 `QuestRunner`。同进程重开新档时，须在调用 `world_state.reset()` 后同步调用 `quest_runner.import_state({})` 并检查返回码，即可复原全部任务至初始阶段，同时保留跨周目 `MetaProfile` 与既有磁盘存档。

## 3. 玩家内容包与原生工作台

### 为什么修改或删掉玩家内容包后必须重启游戏？

首版在启动期一次性校验全部 `datapack` 与 `resourcepack` 的依赖顺序、授权边界与合并覆盖结果并锁定运行期 `ContentRegistry`，不支持运行中热装卸。增删内容包或修改 `pack_order.json` 后重启即可生效。

### 为什么主动禁用插件时，工作台默认不自动覆写外部 `.tres` 文件？

同一个 `.tres`（例如共享内容束或物品资源）可能被多个包工程甚至第一方场景引用。为避免禁用插件时静默覆盖共享文件，工作台默认将直接改过的外部资源写入当前包专属的隔离恢复副本（`user://pack_workbench_recovery/`），下次打开该包时由创作者明确决定「恢复并保存」「稍后处理」或「放弃恢复副本」。若确认该包资源独占，也可勾选顶栏按包记忆的「允许禁用插件时自动保存关联外部资源」。

### 为什么在玩家房间放了第一方同名的交互物或主线首领，表现和第一方房间不同？

这是有意设计的归属隔离。游戏主场景通过 `ContentRegistry.get_entry_owner("rooms", map_id)` 判断房间归属：普通可复用的第一方条目（如通用怪物遭遇、普通药草）允许玩家内容正常引用，但绑定了特定主线剧情副作用的条目（如沙盒的 `base:guide_talk`、`base:cavern_warden`）可由游戏主场景保护并明确提示，避免玩家房间误触第一方专属剧情逻辑。

## 4. 首版明确边界一览

以下能力按产品路线规划明确留待后续阶段，**首版不提供**，避免引入不必要的复杂抽象：

| 类别 | 首版明确不做（留待后续） | 首版当前替代方案 |
| --- | --- | --- |
| **玩家代码扩展** | 玩家提交的 `.gd` 脚本、`.pck` 代码挂载、有写边 `mod` 或零写边代码 `plugin` 运行时 | 玩家使用受限纯 JSON 数据包与静态表现资源包，在作者开放的动作与玩法范围内创作 |
| **热装卸与后台多图** | 运行中热装卸内置模块/玩家包、多张地图同时后台模拟 | 启动期一次性锁定，增删内容包重启生效；任一时刻至多一张活动地图 |
| **复杂任务调度器** | 可并行、可挂起/恢复的复杂脚本任务协程或通用事件总线 | 既有 L1 事件 + 条件 + 有限动作状态机；每次事件触发同步结束 |
| **3D 世界与独立编辑器** | 3D 探索/战斗实现、脱离 Godot 的独立关卡编辑器 | L1 领域数据已与空间维度解耦，为未来 3D 留口；创作直接依托 Godot 4.8 原生编辑器与轻量工作台 Dock |
| **在线分发生态** | 游戏内模组商店、自动更新、在线账号与联机同步 | 本地 `user://packs` 目录直读目录包与 `.zip` 归档，配合可选 `pack_order.json` 排序 |

> 想了解完整架构决策背景与后续里程碑，请查阅[架构规范](../architecture/ARCHITECTURE.md)与[开发路线图](../architecture/ROADMAP.md)。
