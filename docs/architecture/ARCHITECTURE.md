# Starweave · 星织架构

2027-01-02 · [ADR-0004](../adr/ADR-0004-native-modules-and-extension-boundaries.md) 确认的目标设计，Step 3B 边界收敛见 [ADR-0007](../adr/ADR-0007-step3b-boundary-convergence.md)，默认可复用 RPG 能力、Step 5C L3 最小增量、L4 默认 UI 迁入、Step 5D 玩家内容包与原生编辑器工作台、双语文档站、首版发布前混编与交付边界、品牌标识与网页预览及中央快照接入见 [ADR-0012](../adr/ADR-0012-default-reusable-rpg-capabilities.md)、[ADR-0013](../adr/ADR-0013-step5c-l3-minimal-increments.md)、[ADR-0014](../adr/ADR-0014-default-ui-promotion-and-convenience-apis.md)、[ADR-0015](../adr/ADR-0015-step5d-player-packs-and-batch1-room-pipeline.md)、[ADR-0016](../adr/ADR-0016-step5d-batch2-content-bridge-and-minimal-increments.md)、[ADR-0017](../adr/ADR-0017-step5d-batch3-editor-workbench-and-3a-boundaries.md)、[ADR-0018](../adr/ADR-0018-step5e-bilingual-docs-site-and-central-snapshot.md)、[ADR-0019](../adr/ADR-0019-prerelease-rust-interop-and-delivery-boundaries.md)、[ADR-0020](../adr/ADR-0020-brand-identity-and-web-preview-boundaries.md) 与 [ADR-0021](../adr/ADR-0021-central-docs-snapshot-and-commit-body-standard.md)。首版 `v0.1.0` 已正式公开发布，各层实现与验收记录见[路线图](ROADMAP.md)。

## 一、从一张地图走到下一张

游戏掌握启动、暂停和切场时机。主场景常驻，下面挂一个引擎入口。入口在启动时把每个模块需要的接口交给它，之后模块就能直接调用。切换房间时只换房间子场景，剧情进度、背包和音乐仍然存在。

```mermaid
flowchart TD
    Game["游戏主场景（常驻）"] --> Entry["引擎入口"]
    Game --> Rooms["世界容器"]
    Game --> Battles["战斗容器"]
    Game --> UI["游戏界面"]
    Entry --> State["角色、物品、剧情、任务与存档"]
    Entry --> Services["音频、切场、相机与输入"]
    Entry --> Choices["本次可用的玩法与策略"]
    Rooms --> Room["当前房间"]
    Battles --> Battle["当前遭遇"]
```

例如，玩家从俯视村庄进入横版洞穴，再进入一场战斗。游戏启动时已经登记了两种探索方式和可用的战斗玩法。进洞时按地图选探索方式，遇敌时按遭遇选战斗玩法。切换的是当前场景和使用的实现，已登记的代码随游戏保留。

- **换地图与读档恢复**时记录离开房间后仍需保留的变化。任一时刻最多一张活动地图，同一协调器任意时刻只允许一项未完成的房间变更操作（并发或运行中重入统一返回忙错误，不自动抢占）；手动存档前可通过 `ExplorationRunner.sync_active_location()` 显式采集当前真实位置与房间状态写入 `WorldState`（详见 [ADR-0013](../adr/ADR-0013-step5c-l3-minimal-increments.md)）；读档恢复时须在 `load_slot()` 成功后先 `clear_active_map()` 退役旧房间再 `enter_from_saved_location()`，防止旧房间的保存钩子污染刚读取的存档状态。返回时按地图 ID 和入口或位置恢复，坐标的含义由对应探索实现解释。具体五阶段失败与提交分界见 [ADR-0009](../adr/ADR-0009-step4a-exploration-runner-convergence.md)。
- **进战斗**时挂起当前房间，保存返回位置。战斗接收本场需要的数据，只改本场状态。启用战斗音乐托管时，由 L3 `BattleRunner` 向 L2 `AudioService` 申请快照，结束时按令牌释放。剧情已经切歌时保留当前曲目，详见 [ADR-0010](../adr/ADR-0010-step4b-bgm-snapshot-ownership.md)。
- **离开战斗**时每场最多结算一次。战斗产生结果后、提交前，受管场地或容器失效会取消本场变化。只将 `BattleRunner` 临时移出场景树会冻结战斗，重新挂载后可继续。默认战败由游戏决定后续处理，永久状态的提交次数为零。游戏通过覆写 [`BattleSettlementPolicy._apply_to_staging()`](../../addons/starweave/engine/modules/combat/public/battle_settlement_policy.gd) 在暂存副本上执行自定义处罚。`BattleRunner` 在写回前复检场地，直接调用 `settle()` 则不涉及场景检查。
- **领域提交分界线**适用于对话动作与战斗结算。提交至权威 `WorldState` 前失败或中断，丢弃暂存变化。提交成功后，领域变化只生效一次，后续场景切换、节点离树或观察者回调不能改变已提交事实。此时表现层只负责清理，详见 [ADR-0007](../adr/ADR-0007-step3b-boundary-convergence.md)。

游戏在常驻主场景中为[可选的流程协调器](../../addons/starweave/engine/modules/gameplay_flow/public/gameplay_flow_coordinator.gd)调用一次 `configure(exploration, battle)` 连接两个节点。游戏知道每场遭遇的敌人、奖励与曲目，负责把 `EncounterTrigger` 组装成 `BattleRequest`。可选的协调器只记录本次战斗与挂起的房间，探索和战斗仍可单独使用。

```mermaid
sequenceDiagram
    participant G as 游戏主场景
    participant E as ExplorationRunner
    participant F as GameplayFlowCoordinator
    participant B as BattleRunner
    participant D as WorldState
    E-->>G: encounter_requested(trigger)
    G->>F: start_encounter(request)
    F->>E: suspend_active_map()
    alt 挂起失败
        F-->>G: 返回错误，不开战
    else 挂起成功
        F->>B: start_battle(request)
        opt 战斗产生结果并且策略要求写回
            B->>D: 提交暂存变化，至多一次
        end
        alt 胜利、饶恕或逃跑
            B-->>F: battle_finished(result)
            F->>E: resume_suspended_map()
        else 战败
            B-->>F: battle_finished(result)
            B-->>G: 同一信号通知游戏
            Note over G,E: 房间保持挂起，游戏决定复活、读档或转场
        else 启动失败、取消或结算失败
            B-->>F: 启动错误或终止信号
            F->>E: 尝试恢复原房间
        end
    end
```

`configure`、`start_encounter` 和 `cancel_encounter` 均返回 `Error`。重复启动返回 `ERR_BUSY`，取消只作用于本次战斗。`ExplorationRunner` 负责位置与相机，`BattleRunner` 负责战斗选择、焦点、音乐与单次结算。若原房间失效或恢复失败，协调器通过 `map_resume_failed(error)` 单独通知游戏，保留原始错误和已提交的战果，不触碰替换后的房间。

## 二、五层各自负责什么

```mermaid
flowchart TD
    L4["L4 游戏与创作"] --> L3["L3 玩法与适配"]
    L4 --> L2["L2 Godot 原生服务"]
    L3 --> L2
    L3 --> L1["L1 RPG 领域"]
    L2 --> L1
    L1 --> L0["L0 基础与扩展契约"]
    L2 --> L0
    L3 --> L0
    L4 --> L0
```

层号说明依赖方向。上层可以使用下层公开的能力，下层不查找具体游戏对象。入口负责把实例连接起来，底层只声明自己需要的接口，具体的场景、实现和配置由游戏在装配时提供。

| 层次 | 职责 | 边界 |
| --- | --- | --- |
| L4 游戏与创作 | 游戏主场景、官方默认装配入口（一挂即用）、第一方内容、编辑器辅助、玩家包导出和中性样例 | 游戏决定启用哪些玩法、允许玩家改什么以及如何结算。默认入口在 L4 组合 L0/L1/L2，不让 L0 反向依赖上层，不建全局服务表或强制 Autoload |
| L3 玩法与适配 | 地图探索、战斗实现、可选的遭遇协调器及第三方适配器 | 2D/3D 特有的移动、碰撞、镜头和表现留在对应实现。引擎内只有适配器直接引用第三方插件 |
| L2 Godot 原生服务 | 音频、切场、相机、输入、焦点、生命周期与对话会话协调 | 按需使用 `Node`、`Control` 等原生类型。用最小场景验证焦点、切场、音频与虚拟触控 |
| L1 RPG 领域 | 剧情和任务状态、声明式对话解释与行视图、角色与物品、内容索引、存档迁移 | 不依赖场景树、空间维度或具体控件。只凭数据就能独立测试任务推进、对话分支与状态提交 |
| L0 基础与扩展契约 | 引擎入口的装配锁定能力、公开契约、可用策略和玩法的登记与选择 | 不依赖特定地图、战斗或具体上层服务，不替每个内置模块管理装卸 |

**调用与通知分开。** 需要一个结果，就调用启动时拿到的接口。只想知道事情已经发生，就连接 Godot 的 `Signal`。例如结算流程调用背包接口扣除道具，界面监听数量变化刷新显示。模块内可用自然的 GDScript 类型，跨模块不直接导入对方内部实现，不靠全局单例相互查找。

**默认功能、可复用组件与游戏专属逻辑的分界。** 依据[北极星蓝图第六条长期约束](../blueprint/NORTH_STAR.md#六条长期约束)与 [ADR-0012](../adr/ADR-0012-default-reusable-rpg-capabilities.md)，新增能力时区分三层并同时权衡引擎长期维护成本与下游游戏重复造轮子成本：

| 层次 | 涵盖内容示例 | 处理原则 |
| --- | --- | --- |
| Godot 通用底层机制 | `SceneTree`、`Node`、`Signal`、`Resource`、`PackedScene`、`Control`、`Container`、`Theme`、碰撞与生命周期 | 直接复用，不重复造底层框架 |
| 具有普遍复用价值的默认 RPG 能力 | 官方可选默认对话框（`DefaultDialogueBox`）、轻量单槽暂停/存读档菜单（`DefaultPauseSaveMenu`）、默认弹幕与对决战斗界面（`DefaultBattleOverlay`）、摇杆菜单步进辅助（`MenuAxisRepeater`）与默认虚拟触控 | 面向已确认使用需求，优先以轻量 Godot 原生场景/脚本在 `addons/starweave/ui/public/` 提供零外部素材、开箱可用、可修改、可整体替换的默认实现（见 [ADR-0014](../adr/ADR-0014-default-ui-promotion-and-convenience-apis.md)）；由游戏自行决定是否挂载，不并入 `GameRuntime`，不让 L0–L3、`runtime/` 或 `authoring/` 反向依赖 |
| 具体游戏专属内容与规则 | 特定地图、角色、剧情对白、门锁条件、任务奖励、专属美术演出与战败流向 | 留在具体游戏工程与沙盒中，不反向耦合进引擎公共层 |

**哪些文件可以引用。** 在插件的 `engine/` 下，[EngineHost](../../addons/starweave/engine/kernel/engine_host.gd) 是游戏挂载的入口，`contracts/` 放正式跨语言契约。L1 到 L3 的领域、服务、玩法和适配器分别放在 `core/`、`services/`、`modules/` 和 `adapters/`。每个分区的第一级子目录代表一个模块。模块内部可以直接协作，引用同层或下层的其他模块只走对方的 `<模块>/public/`。领域层不能引用场景入口。在 L4 插件层，`addons/starweave/runtime/`、`addons/starweave/authoring/public/`、`addons/starweave/ui/public/` 与 `addons/starweave/packs/public/` 分别提供官方默认装配入口、第一方创作套件、可选默认 UI 组件与玩家内容包运行/导出公开接口，均仅供上层游戏工程或编辑器按需接入；可选编辑器工作台位于 `addons/starweave/editor/`（由唯一入口 `addons/starweave/plugin.gd` 挂接原生 `EditorDock`，仅消费下层公开接口且不暴露给运行期或导出发行版），严禁下层模块反向依赖或跨层访问各自私有实现。

**数据和表现分开。** 角色、物品、任务和地图使用稳定 ID。队伍按成员列表建模，单人游戏也沿用同一模型。槽位进度与跨周目记录分开保存。写入采用原子替换和备份，读档遇到旧格式先迁移，遇到损坏保留原件。剧情条件和任务进度由 L1 解释，画面、输入和声音交给场景与服务处理。

首版的 2D 探索包含移动、地图切换、交互与遭遇。默认战斗支持多敌人，按玩家行动、敌人对白、弹幕回合和回合清理推进。界面服务通过焦点栈决定谁接收输入。音频服务负责跨房间续播和战后恢复。

### 电脑和手机共用一套玩法

- **输入。** L2 把键盘、手柄和触控映射为移动、确认、取消等动作。L3 使用动作和方向，不在地图或战斗规则里判断设备型号。菜单取得焦点时，确认操作只交给菜单。
- **触控与画面。** 引擎提供可完成默认探索、菜单和战斗的虚拟控件，支持多点触控。游戏可更换布局、皮肤或整套控件。将物理屏幕安全区域映射至逻辑视口并响应视口尺寸变化，保留关键提示与可操作区域。
- **失焦与恢复。** L2 转交失焦、切后台和恢复通知，清掉残留的按下状态。游戏决定何时暂停和继续，恢复时不能重复提交战果。能从后台继续与进程被系统关闭后重新读档分开验证。

## 三、游戏作者怎样扩展内置能力

`addons/starweave/` 是 Godot 插件的交付目录。游戏团队可以直接使用自己的场景、`Resource`、脚本和素材。内置模块无需逐个提交插件清单。团队随游戏发布的代码和玩家后来安装的内容有不同的接入方式。

### 启动和选择

1. 游戏在主线程上为每个可替换点建立一份[候选清单](../../addons/starweave/engine/contracts/implementation_set.gd)。用 `ImplementationSet.new(default_impl)` 提供默认实现，用 `add(id, impl)` 增加具名候选。检查每次登记的返回值，失败就停止装配。普通模块不用登记。
2. 游戏在常驻的 [EngineHost 节点](../../addons/starweave/engine/kernel/engine_host.gd)上调用 `host.start([rules, maps, battles])`。入口先检查整批，全部通过才锁定清单并发出一次 `started` 信号。失败时不发布任何新清单，游戏可改正后重试。成功后由游戏把所需引用直接交给各个模块。
3. `maps.select()` 取默认实现，`maps.select(&"side_view")` 只取指定实现。启动前或指定名称不存在时返回 `null`，调用方停止本次切换，保留当前状态。每个需要扩展点的服务实例仅在装配阶段允许绑定一次已锁定的 `ImplementationSet`；无扩展纯默认路径同样属于完整装配结果，服务首次正式投入运行使用后候选范围即永久固定，运行中只能在当前已锁定清单内按 ID 选择，禁止重新引入或更换整份候选清单（见 [ADR-0007](../adr/ADR-0007-step3b-boundary-convergence.md)）。
4. **默认服务一挂即用。** L0 `EngineHost` 保持轻量且不反向依赖具体服务；L4 集成阶段（Step 5）提供官方默认装配入口节点/场景，普通游戏团队将其挂入常驻主场景即可直接获得开箱可用的默认 L1/L2 服务，无需逐个手写重复接线代码，同时仍可按需替换已开放的扩展点。参见[场景装配测试](../../tests/unit/kernel/test_native_wiring.gd)。

### 各类扩展的职责

| 想做的事 | 引擎需要提供什么 |
| --- | --- |
| 添加物品、角色、房间或剧情 | 可编辑的数据定义、场景与稳定 ID |
| 保存自定义进度 | 扩展数据及其迁移接口。存档模块统一负责写入、备份和恢复 |
| 得知升级或读档完成 | 通知信号，旁观者无需接管原流程 |
| 改伤害公式或存储后端 | 只公开该项策略的输入、结果和失败约定，保留可用的默认实现 |
| 给特定地图或遭遇换玩法 | 登记可选实现，按地图或遭遇选择，遵守统一的进入与返回约定 |

只有 `contracts/` 下正式对外的跨语言签名受 Godot `ClassDB + Variant` 约束。签名用原生值、`RefCounted` 或 `Resource` 表达约定的数据，跨语言实现无需继承 GDScript 类型。普通模块间的公开接口仍可用具体脚本类型。每个可选原生或第三方增强都要有完整的 GDScript 默认实现。首版以真实 Rust（`gdext`）扩展和脚本实现运行同一组契约用例，并在移除扩展后复验默认行为。

## 四、玩家怎样制作和安装内容

```mermaid
flowchart LR
    Edit["Godot 中制作房间和任务"] --> Export["导出限定组件与数据"]
    Export --> Packs["数据包与资源包"]
    Packs --> Check["启动时检查格式、依赖和授权范围"]
    Check --> Merge["按玩家顺序合并"]
    Merge --> Active["本次运行的内容集合"]
```

1. **制作与导出。** 创作者在 Godot 里摆放允许的房间组件、编辑任务。游戏作者可以公布自定义动作或玩法的名字和参数。玩家只能选已公布的能力和可填数据，不能提交脚本、指定任意方法或直接装入外部可执行场景。
2. **启动与覆盖。** 包在自己的命名空间添加内容。只有作者明确开放的目标可以覆盖，同一目标按玩家排序由后者覆盖前者。安装、移除或调整顺序在下次启动生效。
3. **运行任务。** 事件触发条件判断和有限的动作，结果写回任务状态。例如接任务、收集三件物品、再与守卫对话开门。可以回到旧状态，每次触发都要结束。未来的暂停、并行、取消、跳转与恢复从任务执行和进度保存的交界处接入，首版不建通用调度器。
4. **读档。** 保留识别玩法内容及其覆盖顺序所需的信息。仅改变表现不阻止读档。玩法组合改变后，须明确兼容或有适用的迁移规则才能继续。否则保留原档，提示恢复所需组合，不自动覆盖进度。

### 编辑器保存与导出

[内容包工作台](../guide/player-packs.md#pack-workbench)属于 L4。原生场景、包工程和外部资源分别保存。内容束关联和动作编辑使用 Godot 原生撤销历史，按实际目标追踪修改。主动禁用时，工作台尝试保存当前包工程，直接修改的外部资源默认只备份。只有当前包获得显式授权才尝试自动写回这些外部文件。保存前回读核验临时文件，失败时尝试写隔离恢复副本；选择「稍后处理」保留的副本在工作台再次修改同一文件前会先确认去留（不影响无关文件或工程），未提前拦截的同文件备份亦保留原副本并另存附加副本。隐藏工作台和切换场景不会触发此流程。详见 [ADR-0017](../adr/ADR-0017-step5d-batch3-editor-workbench-and-3a-boundaries.md)。

插件在当前场景读取属性做轻扫。完整检查和导出从确认保存后的磁盘文件启动独立无头进程，共用 `PackExporter`。写入时核对实际字节，提交前检查路径、预期文件与包结构，`assets/` 中的静态内容由游戏解释。创作者快照只辅助离线检查，运行期仍由游戏核验最终授权与引用。

### 四类外部扩展

| 类别 | 判断方法与接入位置 | 首版 |
| --- | --- | --- |
| 数据包 `datapack` | 改变游戏能理解的内容或流程，如物品、房间、任务与遭遇。由内容索引和领域规则读取 | 支持 |
| 资源包 `resourcepack` | 移除后游戏逻辑仍完整，只影响图片、声音、翻译等表现。按资源 ID 解析 | 支持 |
| 零写边插件 `plugin` | 例如向公开的实现位增加候选，由宿主选择。接入位置是策略或玩法登记处 | 只记录设计 |
| 有写边的 `mod` | 要改写已有机制，接入位置是明确开放的机制、服务边界或隔离命名空间 | 只记录设计 |

“写边”描述代码向外改变行为的能力。沿用三项判据，挂接机制（`hooks`）、拦截或替换已有服务行为（`intercepts`）、在隔离命名空间提供能力（`isolateProvides`）。代码单元任一项非空即为 `mod`，三项均空为 `plugin`。仅申请受控调用（`invokes`）不改变分类。授权决定能否执行，不能改变类别。

数据包和资源包均不得携带代码、声明写边或申请受控服务调用。任务中选择一个作者已公布的动作，只是给游戏现有规则提供数据。首版不实现玩家代码的加载、执行、授权或热卸载。分类本身不提供进程隔离。

## 五、产品指南与构建边界

[产品指南](../guide/index.md)直接来自 `docs/guide/`。独立的 [VitePress 站点](../../docs-site/README.md)读取该目录，在构建时把指向仓库其他目录的链接转到源文件。共享主题、字体和前端依赖留在 `docs-site/`，Godot 通过 `.gdignore` 跳过整个目录。引擎、沙盒与三层门禁不要求 Node.js 或 pnpm。中央站只接收独立构建的静态快照，发布与治理边界见 [ADR-0018](../adr/ADR-0018-step5e-bilingual-docs-site-and-central-snapshot.md)；中央来源快照的触发与自动通知机制按维护者后续决定采用与兄弟项目一致的做法（同提交只读 `verify` 通过后在 `main` 直接发布来源快照并通知中央聚合），其替代范围与凭据边界见 [ADR-0021](../adr/ADR-0021-central-docs-snapshot-and-commit-body-standard.md)。提交正文分段规范同样记录于 ADR-0021。

## 六、品牌母版与网页预览交付

项目品牌母版放在根目录 `brand/`（带 `.gdignore`），README 和 `docs-site/public/` 只使用它的展示副本与派生图标。品牌展示不改 `addons/starweave/`、沙盒源码、原生 `project.godot` 图标配置或冻结发行原件，也不向 `meta.json` 添加主页 schema 与前端均不读取的 Logo 字段。注意 `build_release_package.py` 会把根级 `ASSETS_LICENSES.md` 与 `THIRD_PARTY_NOTICES.md` 注入插件 ZIP：合规更新台账后，后续 main 与旧冻结 ZIP 的 `--verify-source` 会在该 2 个注入项上不同，而 `addons/` 的 207 个插件源码文件不变；首版 `v0.1.0` 已按该口径将签名附注标签固定在台账未变的已验证基线提交（`b53d79ac46b55125106fa846d404ceab5358e47e`），保持核心插件 ZIP 与公开发行源码 `214/214` 一致（见 ADR-0020 与路线图）。

网页预览是 `samples/sandbox/` 的一种独立 Web 导出，不是文档站路由页面，也不是新的引擎层模块。构建脚本只在系统临时目录按当前源码生成临时插件包并复制沙盒源码，在隔离工程内注入 Web 专用的 ETC2/ASTC 配置、单线程预设、品牌加载图与 CJK 字体子集；导出的可玩文件放入预览站 `game/`。外层展示外壳直接复用 `docs-site` 共享主题样式变量、自托管拉丁字体与昼夜开关：玩家首页 `index.html` 只呈现玩法简介、试玩/文档入口与操作指引，不含提交哈希或构建状态；来源提交、源码归档、状态标签与哈希清单入口放在独立 `sources/` 子页，明文许可放在 `licenses/`。Web 预览不启用 PWA/service worker，不依赖 COOP/COEP 响应头，也不包含 GDExtension、编辑器目录或 Android 专属模板声明。

```mermaid
flowchart LR
    Brand["brand/ 品牌母版"] --> Docs["README 与文档站派生展示"]
    Brand --> Build["临时 Web 隔离工程"]
    Src["当前源码临时插件包 + 沙盒复制"] --> Build
    Font["OFL 字体子集与全文"] --> Build
    Build --> Out["试玩首页与 sources/ 子页 + game/ + licenses/ + 哈希清单"]
    Out --> Local["本地 Chromium 桌面与触控验收"]
    Local --> Pages["手动双开关控制 Pages 部署"]
    Pages --> Public["公网哈希与浏览器复核"]
```

`tools/build_web_preview.py` 与 `tools/verify_web_preview.py` 独立于 `tools/check_all.py`。前者失败时不替换既有有效预览目录；后者发现缺字、隔离残留、哈希不符、页面/控制台错误或试玩流程失败时阻止部署。Pages 写权限只在一个固定文件、固定 Job 的手动双开关条件下开放，详见 [ADR-0020](../adr/ADR-0020-brand-identity-and-web-preview-boundaries.md)。
