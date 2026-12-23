# Starweave · 星织开发路线

2026-12-24 · 按层推进，每次只做一个经确认的小步。状态使用 `待讨论`、`待确认`、`进行中`、`已验收`、`已调整`。同时最多一项进行中。

## 当前唯一小步 · Step 4 L3 探索与战斗玩法（待讨论）

Step 0 至 Step 3（Step 3A、Step 3B、Step 3C）均已正式验收提交。当前进入 Step 4「先图后码」架构讨论阶段，待维护者确认探索与战斗接口细节及分步拆分方案后再动代码：

- **Step 3A（已验收）**：L0 `SaveStorageContract` 跨语言存储契约 + L1 领域与内容模型（`core/content`、`core/world_state`、`core/narrative`、`core/save`）及无头契约单测套件。
- **Step 3B（已验收）**：L1 叙事对话领域归位（`DialogueLineView`、`DeclarativeDialogueDriver`、`QuestRunner.get_stages_snapshot()` 原生只读快照）与 7 项 L2 原生服务（`focus`、`lifecycle`、`input` 含自适应默认虚拟触控、`audio`、`transition`、`camera`、`dialogue`）及最小场景无头测试（[ADR-0006](../adr/ADR-0006-plugin-compat-and-step3b-services.md)、[ADR-0007](../adr/ADR-0007-step3b-boundary-convergence.md)）。
- **Step 3C（已验收）**：按 [ADR-0006](../adr/ADR-0006-plugin-compat-and-step3b-services.md) 与 [ADR-0007](../adr/ADR-0007-step3b-boundary-convergence.md) 在 `adapters/` 落地零内嵌第三方源码的 `PhantomCameraDriver`（含 `PhantomCameraHost` 控制权交接与信号所有权精准边界）与 `DialogueManagerDriver` 轻量可选适配驱动，通过仓内契约单测、仓外 Godot 4.8 真插件双轨矩阵复验与独立复审，并落盘 `docs/guide/` 首批用户指南 Markdown。
- **Step 4（待讨论）**：按「先图后码」确认 L3 探索与战斗公开契约（地图返回信息、遭遇请求、统一结算结果、逐图/逐遭遇 `ImplementationSet` 选择与挂起/恢复协调），随后分段实现默认 2D 探索、UT 风格实时弹幕回合战斗、第二套不同移动方式 2D 验证地图、最小替代战斗实现与可运行玩法指南。

### Step 2 修订复验基线（已验收）

维护者已确认[装配与选择方案](ARCHITECTURE.md#启动和选择)并验收 Step 2 修订。旧原型已在仓库外备份，原型的完整插件生命周期、代理、热卸载及其专属测试不再是首版要求。取舍见 [ADR-0004](../adr/ADR-0004-native-modules-and-extension-boundaries.md)。

| 旧测试关注点 | 现在要守住的行为 | 复验入口 |
| --- | --- | --- |
| 宿主启停和登记失败 | 整批检查成功后才开放选择。失败可重试，重复启动不改变结果，信号发出时已经锁定。入口之间互不干扰 | [入口测试](../../tests/unit/kernel/test_engine_host.gd) |
| 登记表和实现选择 | 默认策略可单独工作。名称只在本组内有效，空白和重复登记不改原值，点名不存在的实现时选择失败 | [候选清单测试](../../tests/unit/kernel/test_implementation_set.gd) |
| 服务调用、事件与状态隔离 | 在真实场景树中用替身切房和切换战斗。直接调用进度接口，用信号通知观察者。切换失败保留当前房间和进度 | [装配示例](../../tests/unit/kernel/test_native_wiring.gd) |
| 分层和跨语言边界 | 跨模块只引用公开接口，领域独立于场景，服务可用原生节点，第三方只由适配器接入，跨语言约束仅检查正式契约 | [架构检查](../../tools/checks/arch_contracts.py)与[正反例](../../tests/tools/test_tier1_guards.py) |

在仓库根目录运行 `python3 tools/check_all.py` 复验三层门禁。另已在空 Godot 4.8 工程中单独启用插件并启动入口。这里的地图和战斗只验证选择与状态归属，完整玩法留到 Step 4。

## 阶段与交付顺序

| 阶段 | 状态 | 交付与验收重点 |
| --- | --- | --- |
| Step 0 · 立项 | 已验收 | 仓库、许可、蓝图与决策记录。架构后续调整见 ADR-0004 |
| Step 1 · 工程基础 | 已验收 | 本地钩子、三层门禁、CI、双语入口及正反例测试 |
| Step 2 · 原方案 | 已调整 | 原型取舍见 [ADR-0004](../adr/ADR-0004-native-modules-and-extension-boundaries.md) |
| Step 2 · 修订 | 已验收 | 常驻入口、启动时登记、按需选择和配套测试已完成并通过验收 |
| Step 3A · L1 领域与内容 | 已验收 | `SaveStorageContract`、内容索引与目录/ZIP 玩家包合并、世界状态与跨周目模型、条件与任务状态机、JSON 存档迁移与原档保护 |
| Step 3B · L2 原生服务 | 已验收 | 完成仓外 Godot 4.8 插件实测（[ADR-0006](../adr/ADR-0006-plugin-compat-and-step3b-services.md)）与最终收口（[ADR-0007](../adr/ADR-0007-step3b-boundary-convergence.md)）：L1 声明式对话与原生只读快照、装配截止与一次性候选清单、统一领域提交分界线、7 项 L2 原生服务与自适应虚拟触控及最小场景无头测试已通过验收 |
| Step 3C · 适配与用户文档 | 已验收 | 按 4.8 实测结果落地零内嵌第三方源码的可选适配器（含 `PhantomCameraHost` 控制权交接、信号所有权精准边界与双轨真插件矩阵复验）及 `docs/guide/` 首批用户指南 Markdown，已通过验收 |
| Step 4 · L3 玩法 | 待讨论 | 完整 2D 探索与弹幕回合战斗。另做一张不同移动方式的 2D 地图和一种最小战斗实现。实测切图往返、逐场选玩法、结算与中断。同步写玩法示例 |
| Step 5 · L4 集成与创作 | 待讨论 | 提供官方默认装配入口场景/节点（一挂即用组合 L0/L1/L2，无需下游手写重复接线），在中性沙盒串起对话、任务、地图、战斗和存读档。用 Godot 制作玩家房间，导出、重启加载、调整覆盖顺序并验证缺包时原档受保护。上线 VitePress 文档站 |
| 首版发布前 · 混编与交付 | 待讨论 | 用 Rust / GDExtension 实现一个真实公开策略，与 GDScript 跑相同契约测试。移除扩展复验默认路径。用发布包、默认入口与文档从空 Godot 工程复现一挂即用与沙盒，完成下方跨平台实测 |
| 远期 | 待讨论 | 代码插件与 Mod、复杂任务编排、3D 世界。首版只记接入位置，不创建实现或空壳 |

## 首版跨平台验收

选定桌面端和至少一种移动端，记录系统、设备、屏幕和输入方式。两端使用同一份沙盒内容，各自跑完下面的流程。具体系统和机型在验收前确定，支持范围按实测记录公布。

- [ ] 用桌面输入和移动端默认虚拟控件分别完成移动、交互、菜单选择与战斗。手机能同时移动和按动作键，界面在真实设备屏幕比例、缩放、横竖屏旋转及刘海/系统手势安全区域下保持可操作，菜单操作不触发场景动作。
- [ ] 切换地图后存档、重启、读档，核对房间、队伍和任务进度。
- [ ] 移动或战斗时切到后台再返回。按游戏规则恢复，角色不会自行移动，战斗结果只结算一次。

## 等到对应阶段再决定

- **Step 3（已由 [ADR-0005](../adr/ADR-0005-step3-domain-save-and-pack-decisions.md) 与 [ADR-0006](../adr/ADR-0006-plugin-compat-and-step3b-services.md) 拍板）** 已完成 Godot 4.8 候选插件兼容性实测（`godot-dialogue-manager`、`phantom-camera`），确立 JSON 存档信封/迁移/防损与目录+ZIP 玩家包判据，以及零内嵌第三方源码的 Step 3C 轻量可选适配方向。
- **Step 4** 确认探索和战斗接口细节。保留地图返回信息、战斗请求与结果的分工，具体字段随用例确定。
- **Step 5 前** 确认默认图标、字体等资产的来源和许可，先登记再引入。

## 使用者文档

Step 3 随公开接口积累 Markdown，Step 4 补可运行示例，Step 5 在 `docs-site/` 用 VitePress 发布快速开始、游戏开发、内容创作、扩展和 API 指南。教程应让新用户不读内核设计就能制作第一个房间。工程决定继续在 `docs/` 维护，文档站按需链接。

Node.js 和 pnpm 仅用于文档站。站点单独构建和部署，依赖不进入插件包、引擎开发环境或三层门禁。站点构建失败单独报告，不影响引擎运行。本阶段不创建站点目录或安装依赖。
