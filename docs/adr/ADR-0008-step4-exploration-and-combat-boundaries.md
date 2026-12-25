# ADR-0008 · Step 4 探索与战斗玩法解耦、分步验收与默认结算边界

2026-12-24 · 已采纳 · 维护者 CyberNova

> 生效范围：第 3 项及末节的 L0–L2 零改动约束有一处例外。Step 4B 经确认允许为 L2 音乐快照增加两个令牌接口，见 [ADR-0010](ADR-0010-step4b-bgm-snapshot-ownership.md)。其余决定继续有效。

## 背景

Step 0 至 Step 3（含 L1 领域与内容模型、7 项 L2 Godot 原生服务、零内嵌 L3 第三方可选适配器及首批用户指南）已全部验收。进入 Step 4（L3 玩法建设）前，须依据[路线图](../architecture/ROADMAP.md)「等到对应阶段再决定」清单，明确探索与战斗的分步粒度、接口分工、伤害策略层次及默认结算规则。

## 决定与代价

1. **三段式小步推进（Step 4A → Step 4B → Step 4C）。**
   - **Step 4A（探索玩法）**：在 `addons/starweave/engine/modules/exploration/` 落地探索模式契约、单活动房间协调器 `ExplorationRunner`、默认 2D 俯视探索 `TopDownExplorationMode` 与最小 2D 横版探索 `SideScrollExplorationMode`，验证切房往返、返回位置 `LocationRecord`、房间挂起/恢复、焦点与后台停移。
   - **Step 4B（战斗与统一结算）**：在 `addons/starweave/engine/modules/combat/` 落地 `BattleRequest`、`BattleResult`、`BattleSettlementPolicy`、`BattleRunner`、默认 UT 风格实时弹幕回合战斗 `BulletTurnBattleSession` 与最小替代战斗 `MinimalDuelBattleSession`，验证多敌人回合循环、实时心魂弹幕躲避、四种结局统一结算与单次幂等提交。
   - **Step 4C（闭环联调与玩法指南）**：落地轻量可选的探索↔战斗协调器 `GameplayFlowCoordinator`（挂起房间 → 压栈 BGM → 逐遭遇选战斗 → 统一结算 → 恢复房间与 BGM / 后台恢复验证），并编写可运行的玩法用户指南 Markdown。
   - **代价**：增加两次小步验收切换；**收益**：每步体量、门禁与独立复审聚焦可控。

2. **探索与战斗正交解耦，候选清单登记玩法模式而非单张房间场景。**
   - `ImplementationSet` 登记的是可替换的**玩法模式实现**（如默认俯视探索 / 横版探索、默认实时弹幕战斗 / 最小回合对决）；具体房间仍是游戏团队在 Godot 编辑器直接制作的 `PackedScene`。
   - `ExplorationRunner` 与 `BattleRunner` 均遵守 [ADR-0007](ADR-0007-step3b-boundary-convergence.md) 一次性装配截止规则，彼此零依赖，仅通过纯数据值对象（`LocationRecord`、`MapExitRequest`、`EncounterTrigger`、`BattleRequest`、`BattleResult`）传递意图。游戏始终掌握主场景、暂停与战败转场决定权。

3. **Step 4 保持 L0–L2 零改动，伤害公式先作为 L3 可替换策略。**
   - 战斗伤害计算策略在 `modules/combat/public/` 内通过 `ImplementationSet` 开放替换，签名保持 `ClassDB + Variant` 友好，不提前修改 L0 `contracts/`。首版发布前 Rust / GDExtension 混编验证时可直接复用已验收的 `SaveStorageContract` 或按需升格。

4. **默认 `BattleSettlementPolicy` 采用经典 UT/RPG 语义并遵守 ADR-0007 唯一提交分界线。**
   - **`VICTORY` / `SPARED`**：在隔离 `staging: WorldState` 上写入战后队伍 HP、战斗消耗道具、经验/金币及剧情动作并一次性提交；
   - **`FLED`**：提交战后队伍 HP 与本场已消耗道具，不发放胜利奖励；
   - **`DEFEATED`**：默认不自动覆写主世界状态，交由游戏主流程决定回读存档、跳转战败界面或剧情复活；
   - **提交前中断（`cancel_battle` / 节点离树 / 校验失败）**：丢弃全部本场变化，权威 `WorldState` 零改动；`commit_from_staging() == OK` 之后加单次幂等锁，绝不回滚或因后台恢复/切场重复发放。

## 对既有决定的影响

- 严格遵守 [ADR-0004](ADR-0004-native-modules-and-extension-boundaries.md) 五层依赖方向与 [ADR-0007](ADR-0007-step3b-boundary-convergence.md) 装配截止与领域提交分界线；L0–L2 保持稳定不变。
- 所有 2D 探索移动、菜单选择与弹幕心魂躲避统一经 L2 `InputActionService`、`FocusStackService` 与 `AppLifecycleService` 驱动，禁止在玩法层判断桌面或移动设备型号。
