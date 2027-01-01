# ADR-0014 · L4 默认可复用 UI 组件正式迁入与三项最小便利接口

2026-12-26 · 已采纳 · 维护者 CyberNova

> **生效范围**：本条落实 [ADR-0012](ADR-0012-default-reusable-rpg-capabilities.md) 确立的第六条长期约束，批准将 Step 5C 验证成熟的默认界面组件正式迁入 L4 插件包 `addons/starweave/ui/public/`，并同步批准三项经过实证的最小便利接口（L1 两项、L3 一项）。[ADR-0004](ADR-0004-native-modules-and-extension-boundaries.md) 至 [ADR-0013](ADR-0013-step5c-l3-minimal-increments.md) 其余既有约束继续有效；`GameRuntime` 长期职责上限、L0/L2 零改动及 `MinimalDuelBattleSession.trigger_action_by_index()` 暂缓决定均保持不变。

## 背景

Step 5C 通过完整可玩的 2D RPG 示例与仓外空白工程实测，验证了对话框、暂停/存读档菜单、战斗表现与摇杆菜单步进辅助在普通 RPG 项目中的普遍复用价值，同时暴露出三处重复绕行与一处同进程重开新档状态残留问题：

1. 下游游戏若只安装正式插件包 `addons/starweave/`，仍须手动复制 `samples/sandbox/components/` 下的界面脚本与场景，且 `sandbox_hud` 与默认菜单组件共享同一套摇杆滞回步进逻辑，刻意隔离复制会制造双份维护。
2. 缺乏无副作用槽位存在性查询（`load_slot()` 成功即改写领域状态）、缺乏语义清晰的 `WorldState` 重置入口（游戏被迫手写 `import_dict(WorldState.new().export_dict())`），且战斗界面点击主指令仍须循环模拟 4 次 `ACTION_MOVE_RIGHT`。
3. 同一进程再次开始新游戏时，若仅重置 `WorldState` 而重复调用 `QuestRunner.load_from_registry()` 会返回 `ERR_INVALID_DATA`，导致任务阶段残留在旧进度。

## 决定与代价

1. **L4 默认 UI 组件正式迁入 `addons/starweave/ui/public/`（完全可选，不并入 `GameRuntime`）。**
   - 迁入四项公开、零外部素材、零 `samples/` 依赖的原生组件与辅助：
     - `DefaultDialogueBox`（`default_dialogue_box.tscn/.gd`）：默认对话框（固定 `&"dialogue"` 焦点、条件禁用项跳过、键盘/手柄/虚拟摇杆/触控与安全区避让）。
     - `DefaultPauseSaveMenu`（`default_pause_save_menu.tscn/.gd`）：轻量单槽默认暂停与存读档菜单（`&"menu"` 焦点防泄漏与语义信号委派，不扩张为多槽管理平台）。
     - `DefaultBattleOverlay`（`default_battle_overlay.tscn/.gd`）：默认弹幕与最小决斗表现组件（多敌横滚、多物纵滚、动态窗口缩放选中项可见性校正、拖动防误触、空贴图原生几何回退）。
     - `MenuAxisRepeater`（`menu_axis_repeater.gd`）：轻量无状态框架感的普通 `RefCounted` 摇杆菜单步进辅助，供默认组件与游戏自定义菜单（含 `sandbox_hud`）直接共享，消除复制代码。
   - `sandbox_hud`、沙盒标题页、战败回村复活、具体任务目标与 Kenney 美术素材继续保留在 `samples/sandbox/`。
   - 同步更新 `tools/checks/arch_contracts.py`（`ARCH-001`）新增 `L4_UI` 分类：向 `L4_SAMPLES` / `L4_EDITOR` 精准放行 `addons/starweave/ui/public/`，严禁 L0–L3、`L4_RUNTIME` 与 `L4_AUTHORING` 反向依赖 `L4_UI`，严禁 `L4_UI` 依赖 `samples/`、`L4_EDITOR` 或第三方插件。
   - **代价**：为上述 4 项入口的公开签名（`bind`/`unbind`/导出属性/语义信号）承担长期向后兼容责任；**收益**：下游游戏只装 `addons/starweave/` 即可开箱使用、按需修改或整体替换常用 RPG 界面，且内部布局与绘制细节保持私有不僵化。

2. **批准三项最小便利接口，继续暂缓按索引提交对决动作。**
   - **`SaveRepository.has_slot(slot_id: String, backend_id: StringName = &"") -> bool`（L1）**：复用既有存储后端选择与 Fail-Closed `exists()` 探测，无副作用查询槽位文件/条目是否存在；不读取或修改 `WorldState`/`QuestRunner`，并明确区分「槽位存在」与「存档完整且当前可读」。
   - **`WorldState.reset() -> void`（L1）**：复用既有 `import_dict({})` 路径将当前实例恢复为初始空状态并保持对象引用有效；严禁反向持有 `QuestRunner`，不触碰任务进度、跨周目 `MetaProfile`、活动地图或磁盘存档。
   - **`BulletTurnBattleSession.select_command(command: Command, open_submenu: bool = false) -> Error`（L3）**：仅在活跃会话的 `PLAYER_MENU` 阶段允许直选合法主指令并可选展开子菜单（重置子菜单光标为 `0`），不消耗回合、不触发结算，消除 `DefaultBattleOverlay` 的 4 步右键循环绕行，保持既有键盘/手柄/虚拟触控行为完全兼容。
   - **`MinimalDuelBattleSession.trigger_action_by_index()`**：继续暂缓，沿用已明确的 `submit_duel_action()` 动作语义接口。

3. **明确同进程重开新档的职责分工。**
   - `WorldState.reset()` 仅重置世界状态；游戏新开档流程在调用 `world_state.reset()` 的同时调用既有 `quest_runner.import_state({})` 并检查返回码，恢复全部已登记任务的初始阶段与访问记录，不再重复调用 `load_from_registry()`，且保留跨周目 `MetaProfile` 与既有磁盘存档。

## 对既有决定的影响

| 记录 | 关系说明 |
| --- | --- |
| [ADR-0011](ADR-0011-step5-integration-authoring-and-packs.md) | 保持 `GameRuntime` 职责上限与 L0/L2 零改动；对 L1/L3 仅增补上述三项已批便利接口 |
| [ADR-0012](ADR-0012-default-reusable-rpg-capabilities.md) | 正式落实「先在沙盒验证复用性，验收后再按需升格入插件包」的默认 RPG 能力路径 |
| [ADR-0013](ADR-0013-step5c-l3-minimal-increments.md) | 保留全部已有战斗/探索增量，额外补充 `BulletTurnBattleSession.select_command()` |
