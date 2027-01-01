# ADR-0013 · Step 5C 两处 L3 最小公开增量（战斗表现只读查询、对决光标与探索存档位置同步）

2026-12-26 · 已采纳 · 维护者 CyberNova

> **生效范围**：本条仅对 [ADR-0011](ADR-0011-step5-integration-authoring-and-packs.md) 中「L3 零改动」的约束作出有限、明确的例外修订，批准在 Step 5C 第一批中向 L3 战斗模块与 L3 探索模块增补以下三项最小公开能力及其契约测试。L0、L1、L2、`GameRuntime`、Step 5B 第一方创作套件以及 L3 其余既有契约均保持不变。

## 背景

在 Step 5C（中性可玩 RPG 沙盒）设计与仓外 Godot 4.8 隔离实验验证中，基于 [ADR-0012](ADR-0012-default-reusable-rpg-capabilities.md) 确立的第六条长期约束，实测暴露出三处现有公开接口缺口：

1. **战斗表现层被迫耦合内部节点结构与私有过滤规则**：`BulletTurnBattleSession` 未公开活动子弹坐标与当前子菜单条目列表，`BattleSession` 未公开 `allow_flee` 与可用战斗物品列表，导致任何独立战斗界面若要正常绘制弹幕与子菜单，都必须读取 `"Bullets"` 私有子节点名、外部另存 `BattleRequest` 并复写内部物品过滤/排序与逃跑判断逻辑。
2. **对决模式纯键盘/触控导航与默认确认直达攻击存在输入冲突**：`BattleRunner` 在 `&"battle"` 焦点下直接将 `ACTION_CONFIRM` 转给 `MinimalDuelBattleSession.handle_action_pressed()` 并立即触发 `strike`；若纯键盘、手柄或虚拟触控玩家在界面菜单中选中 `guard` / `item` / `spare` 后按确认键，会造成同一次按键同时执行默认攻击与所选动作（单键消耗两回合），而由界面额外压入新焦点屏蔽 `BattleRunner` 又会使 `can_accept_battle_control()` 恒为 `false`。
3. **手动存档前重复拼装位置同步且易遗漏房间自定义状态**：`ExplorationRunner` 的 `_active_entry_id`、`_save_room_state_if_supported()` 与 `_capture_safe_location()` 均为私有；每个游戏在手动存档前都须手动检查状态、猜测入口名、调用 `mode.capture_location()` 并写回 `WorldState`，极易遗漏导致读档回到出生点。

## 决定与代价

1. **增量 A1 · 战斗表现纯只读查询（`BattleSession` / `BulletTurnBattleSession`）**
   - `BattleSession` 新增：`is_flee_allowed() -> bool`、`get_usable_item_ids() -> PackedStringArray`（与既有背包过滤和字典序排序共用同一内部逻辑）。
   - `BulletTurnBattleSession` 新增：`get_active_bullet_positions() -> PackedVector2Array`、`get_submenu_options() -> Array[Dictionary]`（每项返回只读副本字典，索引与 `get_submenu_index()` 严格对齐，公开字段契约见脚本注释）。
   - 严格纯只读、零副作用、不暴露内部可变引用、不引入渲染框架、对象池或通用快照总线。

2. **增量 A2 · 对决模式向后兼容内置指令光标与只读查询（`MinimalDuelBattleSession`）**
   - 在 `MinimalDuelBattleSession` 内置默认起始于 `0`（`&"strike"`）的指令光标，支持方向按键与模拟摇杆滞回步进（与 `BulletTurnBattleSession` 保持一致的防重步进语义）；`ACTION_CONFIRM` 执行当前光标指令，`ACTION_CANCEL` 在 `is_flee_allowed()` 时保持直接逃跑，**100% 兼容既有「开战后直接按确认即攻击」的回归契约**。
   - 同步提供两个纯只读查询：`get_selected_action_index() -> int` 与 `get_duel_actions() -> Array[Dictionary]`，供战斗表现层直接读取并渲染，使键盘、手柄、默认虚拟触控与鼠标/屏幕点击全部统一在 `&"battle"` 焦点与 `BattleRunner.can_accept_battle_control()` 门控之下。

3. **增量 B · 探索存档前位置同步（`ExplorationRunner.sync_active_location() -> Error`）**
   - 遵守 [ADR-0009](ADR-0009-step4a-exploration-runner-convergence.md) 单操作所有权：仅在已配置、在树、非繁忙、非挂起且存在有效活动房间时执行；繁忙或挂起返回 `ERR_BUSY`，无活动房间返回 `ERR_DOES_NOT_EXIST`，离树或析构返回 `ERR_UNAVAILABLE`，未配置返回 `ERR_UNCONFIGURED`。
   - 依次校验内置 2D 位置探索模式（`TopDownExplorationMode` / `SideScrollExplorationMode`）受控主角存活与有限坐标、调用 `ExplorationMode.capture_location()` 并核验当前操作与位置结果有效性（无效时提前返回 `ERR_INVALID_DATA` / `ERR_UNAVAILABLE`，避免不必要的房间保存副作用，且绝不静默以空 `placement` 冒充成功）；核验通过后再执行房间自定义保存钩子（如支持）并再次核验操作有效性，最后写入 `WorldState`；对其他自定义探索模式尊重其合法位置表达，不强制要求 `x`/`y` 字段。
   - 仅同步探索状态回 `WorldState`，不负责槽位写盘、存档菜单或业务存档权限判断，不引入逐帧同步或全局存档调度器。

## 对既有决定的影响

| 记录 | 修订说明 |
| --- | --- |
| [ADR-0008](ADR-0008-step4-exploration-and-combat-boundaries.md) / [ADR-0009](ADR-0009-step4a-exploration-runner-convergence.md) | 保持探索与战斗解耦、单操作所有权与统一结算分界；`sync_active_location()` 严格遵守既有单操作锁语义 |
| [ADR-0011](ADR-0011-step5-integration-authoring-and-packs.md) | 对 Step 5 期间「L3 零改动」增加上述三项有限增量豁免，其余层级约束不变 |
| [ADR-0012](ADR-0012-default-reusable-rpg-capabilities.md) | 落实「双边成本权衡」与「避免为保持形式零改动而堆叠下游绕行代码」原则 |
