# ARCHITECTURE —— Starweave · 星织 五层插件化架构与跨语言契约规范（活文档）

> **文档状态**：活文档（Step 0 审定基线，最后更新：`2026-12-22`）  
> **适用版本**：Godot `4.8.stable` Standard / GDScript + GDExtension（预留 Rust `gdext`）  
> **变更铁律**：架构层级、依赖规则、契约 ABI 或状态机若需微调，必须先更新本文档并新增 ADR，经维护者确认后再改动实现代码。

---

## 一、五层插件化总架构与严格单向依赖矩阵

```mermaid
flowchart TB
    subgraph L4["Layer 4: 消费侧（不反向污染引擎内核）"]
        Samples["引擎仓中性沙盒 samples/"]
        Downstream["下游独立游戏仓（挂载 addons/starweave/，提供 .tres / .dialogue / 专有弹幕）"]
    end

    subgraph L3["Layer 3: 玩法模块与第三方隔离层（2D/3D 分叉点）"]
        World2D["modules/world_2d（注册 world:adapter）"]
        World3D["未来平行扩展 modules/world_3d（现阶段零占位代码）"]
        BattleUT["modules/battle_ut（注册 battle:runner 黑盒）"]
        Adapters["engine/adapters/（全引擎唯一允许引用第三方 addons/ 的薄适配层 + fallback）"]
        ThirdParty["第三方 MIT 插件 addons/（dialogue_manager / phantom_camera）"]
    end

    subgraph L2["Layer 2: 零维度引擎服务层 engine/services/"]
        S_UI["service.ui_input（UIStack 焦点栈）"]
        S_Audio["service.audio（BGM 状态机 / SFX 池 / Blip）"]
        S_Scene["service.scene（切场 / WorldReturnSnapshot）"]
        S_Cam["service.camera（相机门面 -> camera:rig）"]
    end

    subgraph L1["Layer 1: 零维度 RPG 领域内核 engine/core/（禁止 Node2D/Node3D/Control）"]
        C_Story["core.story（命名空间 Flags / 条件树）"]
        C_Save["core.save（ProfileSave / MetaSave / 迁移 / 原子写）"]
        C_Data["core.data（DataRegistry / Resource DTO）"]
        C_RPG["core.rpg（数组化 PartyState / 背包 / 公式管线）"]
        C_Narr["core.narrative（剧情编排 -> dialogue:provider）"]
    end

    subgraph L0["Layer 0: 微内核与跨语言契约层 engine/kernel + engine/contracts"]
        Host["EngineHost（唯一根入口 / 显式 DI）"]
        Registry["PluginRegistry（Manifest / DAG 拓扑排序 / 生命周期）"]
        Primitives["四类扩展原语: Service / ImplSlot / PipelineSlot / EventBus"]
        Contracts["contracts/*（ClassDB + Variant 最小公分母 ABI）"]
    end

    Samples --> L3
    Downstream --> L3
    Samples -.-> L0
    Downstream -.-> L0

    World2D --> L2
    BattleUT --> L2
    World2D -.-> L1
    BattleUT -.-> L1
    Adapters --> ThirdParty
    Adapters -.-> L0

    L2 --> L1
    L2 --> L0
    L1 --> L0
    L3 --> L0
```

### 严格单向依赖矩阵（由 Tier 1 静态检查强制拦截）

| 调用方 \ 被依赖方 | L0 (`kernel`/`contracts`) | L1 (`core`) | L2 (`services`) | L3 (`modules`) | L3 (`adapters`) | 第三方 `addons/` |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **L0 微内核与契约** | 允许 | **禁止** | **禁止** | **禁止** | **禁止** | **禁止** |
| **L1 零维度领域** | 允许 | 仅经 L0 契约/事件 | **禁止** | **禁止** | **禁止** | **禁止** |
| **L2 零维度服务** | 允许 | 经 L0 契约 | 仅经 L0 契约/事件 | **禁止** | **禁止** | **禁止** |
| **L3 玩法模块** | 允许 | 经 L0 契约 | 经 L0 契约 | 仅经 L0 契约/事件 | **禁止直导** | **禁止** |
| **L3 第三方适配层** | 允许 | 可选只读 DTO | 可选只读 DTO | **禁止** | 内部 | **唯一允许** |
| **L4 沙盒与下游游戏** | 允许 | 经 L0 契约 | 经 L0 契约 | 装配/扩展槽位 | 装配开关 | 不直接耦合内核 |

**额外硬约束**：
- **零维度铁律**：`engine/kernel/`、`engine/contracts/`、`engine/core/`、`engine/services/` 严禁出现 `Node2D`、`Node3D`、`Control`、`CanvasItem`、`Camera2D`、`Camera3D` 等空间/具体控件类型引用（唯一例外：`service.ui_input` 若需通过契约抽象接收输入事件，也只依赖 `InputEvent` 等维度无关引擎基础类型，绝不耦合具体 UI 皮肤节点）。
- **禁止跨模块直导内部实现**：同层插件间不得互相 `preload` 对方内部脚本，必须通过 L0 的 `Service`、`ImplSlot`、`PipelineSlot`、`EventBus` 与 `contracts/*` 交互。

---

## 二、Layer 0 微内核、四种扩展原语与跨语言 ABI 契约

```mermaid
sequenceDiagram
    autonumber
    participant App as 消费侧（samples / 下游游戏）
    participant Host as EngineHost（唯一根入口）
    participant Reg as PluginRegistry
    participant GDPlugin as GDScript 插件（含默认 fallback）
    participant NativePlugin as 原生扩展插件（Rust/C++ GDExtension）

    App->>Host: mount(plugin_list)
    Host->>Reg: resolve_and_validate(manifests)
    Note over Reg: 校验 api_major 兼容性与唯一 ID，执行 DAG 拓扑排序（环或缺失依赖立即 fail-fast）

    loop 按拓扑序注册
        Reg->>GDPlugin: register(registry)
        GDPlugin-->>Reg: 注册 Service / ImplSlot(priority=0, default) / PipelineSlot
        opt 已加载原生扩展
            Reg->>NativePlugin: register(registry)
            NativePlugin-->>Reg: 注册同槽位高优实现 ImplSlot(priority=100)
        end
    end

    loop 按拓扑序启动
        Reg->>GDPlugin: boot(host)
        GDPlugin-->>Reg: OK
        opt 已加载原生扩展
            Reg->>NativePlugin: boot(host)
            NativePlugin-->>Reg: OK 或非 OK 错误
        end
    end

    Note over Reg: 若任意插件 boot 失败，立刻对已启动插件执行逆序 shutdown 回滚

    rect rgb(240, 248, 255)
        Note over Host,NativePlugin: 运行期跨语言 ABI 交互（仅经 ClassDB + Variant + RefCounted DTO + StringName + Error）
        App->>Host: resolve_slot(&"battle_ut:bullet_solver")
        alt 高优原生插件在线
            Host-->>App: 返回契约句柄（指向 NativePlugin）
            App->>NativePlugin: step_bullets(StepRequestDTO)
            NativePlugin-->>App: StepResultDTO（纯值或 DTO，无语言私有类型）
        else 原生插件未安装或已卸载（触发 on_unload 回落 default）
            Host-->>App: 自动回落至默认契约句柄（指向 GDPlugin）
            App->>GDPlugin: step_bullets(StepRequestDTO)
            GDPlugin-->>App: 等价 StepResultDTO
        end
    end

    App->>Host: shutdown()
    loop 按逆拓扑序优雅关闭
        Reg->>NativePlugin: shutdown(host)
        Reg->>GDPlugin: shutdown(host)
    end
```

### 四种标准扩展原语

1. **`Service`**：按唯一 `StringName` ID 提供能力门面（如 `&"core:story"`、`&"core:save"`、`&"core:data"`、`&"core:rpg"`、`&"core:narrative"`、`&"service:ui_input"`、`&"service:audio"`、`&"service:scene"`、`&"service:camera"`）。支持高优先级原生或自定义实现等价替换。
2. **`ImplSlot`**：
   - `SINGLE` 模式：带优先级调度，卸载高优先级实现时依 `on_unload` 策略回落到 `default`（GDScript `fallback`）或置为 `vacant`（如 `dialogue:provider`、`camera:rig`、`world:adapter`、`battle:runner`、`battle_ut:bullet_solver`）；
   - `MULTI` 模式：按 `StringName` 键分派多项策略（如 `battle_ut:soul_mode` 的 `&"red"` / `&"blue"` / `&"yellow"` / `&"green"`、`battle_ut:attack_meter`）。
3. **`PipelineSlot`**：有序拦截/计算管线，按显式优先级顺序执行并支持短路或变换载荷（如 `rpg:compute_damage`、`battle:resolve_hit`、`save:migrate_payload`、`story:resolve_condition`）。
4. **`EventBus`**：强语义 `StringName` 只读事实广播（传递不可变意图或值/DTO 载荷，**禁止**向订阅方透出可变内部状态句柄）。

### `ClassDB + Variant` 最小公分母 ABI 规则（`engine/contracts/*`）

- **允许类型**：Godot `Variant` 基础值类型（`bool` / `int` / `float` / `String` / `StringName` / `Array` / `Dictionary` / `Packed*Array` 等）、`Error` 枚举、继承 `RefCounted` 或 `Resource` 的显式 DTO 与契约基类、`Signal`。
- **禁止类型**：任何语言私有数据结构（如裸 GDScript 匿名内部对象、不可经 ClassDB 编组的泛型句柄）、具体 2D/3D/UI 场景节点类型、裸可变内部集合引用。
- **跨语言兼容目标**：以 **Godot 4.8 Standard**（GDScript + GDExtension）为默认宿主，未来优先预留 **Rust（`gdext`）**，同时保持对 C++（`godot-cpp`）与 Godot 4.8 .NET（C#）下游脚本的零改造 ABI 兼容。

---

## 三、第三方插件隔离层（`adapters/`）与 `fallback` 降级机制

```mermaid
flowchart LR
    subgraph Consumers["零维度核心 / 服务 / 模块（绝不 import addons/ 第三方）"]
        Narr["core.narrative"]
        Cam["service.camera"]
        Battle["modules/battle_ut"]
    end

    subgraph Slots["Layer 0 契约槽位（ImplSlot SINGLE + 优先级调度）"]
        SlotDlg["ImplSlot: dialogue:provider"]
        SlotCam["ImplSlot: camera:rig"]
        SlotSolver["ImplSlot: battle_ut:bullet_solver"]
    end

    subgraph HighPrio["高优先级实现（priority = 100，可选装配）"]
        AdpDlg["adapters/dialogue_manager_adapter"]
        AdpCam["adapters/phantom_camera_adapter"]
        NativeSolver["native/ 可选 Rust 或 C++ GDExtension"]
    end

    subgraph ThirdParty["第三方源码目录 addons/（隔离区）"]
        ExtDlg["addons/dialogue_manager（MIT，仅剧本解析，UI 仍 100% 自绘）"]
        ExtCam["addons/phantom_camera（MIT，原生支持 2D 与 3D 运镜）"]
    end

    subgraph Fallback["内置 GDScript 默认实现（priority = 0，始终兜底）"]
        FbDlg["adapters/fallback/builtin_dialogue_provider"]
        FbCam["adapters/fallback/builtin_camera_rig"]
        FbSolver["modules/battle_ut/fallback_bullet_solver"]
    end

    Narr --> SlotDlg
    Cam --> SlotCam
    Battle --> SlotSolver

    SlotDlg -->|"首选"| AdpDlg
    SlotDlg -->|"无插件或卸载回落"| FbDlg
    AdpDlg --> ExtDlg

    SlotCam -->|"首选"| AdpCam
    SlotCam -->|"无插件或卸载回落"| FbCam
    AdpCam --> ExtCam

    SlotSolver -->|"首选"| NativeSolver
    SlotSolver -->|"无编译链或卸载回落"| FbSolver
```

**关键设计说明**：
- `engine/adapters/` 是全引擎**唯一允许**直接引用外部第三方 `addons/`（如 `addons/dialogue_manager`、`addons/phantom_camera`）的薄适配层。
- `godot-dialogue-manager` 仅用作 `.dialogue` 剧本解析与多语言导出层；对话框 UI 仍 100% 自绘以精确还原像素字体、逐字语音 Blip 与上下自动避让。
- 第三方插件入库前须经 Godot 4.8.stable 实测，并完整登记至根目录 `ASSETS_LICENSES.md` 第三分区（标注 `[附加条款：不适用（遵循原上游许可证）]`）。

---

## 四、全局玩法状态流转与 `battle_ut` 同步有限状态机

```mermaid
stateDiagram-v2
    [*] --> Booting
    state "引擎启动与插件拓扑装配 Booting" as Booting
    state "标题或读档 TitleOrLoad" as TitleOrLoad
    state "世界探索 WorldExplore（经 world:adapter）" as WorldExplore
    state "UI 模态叠加 UIModalOverlay（UIStack 焦点栈）" as UIModalOverlay
    state "房间切换 RoomTransition（同曲 BGM 续播）" as RoomTransition
    state "进战快照 BattleTransitionIn（采集 WorldReturnSnapshot + 挂起 BGM）" as BattleTransitionIn
    state "出战还原 BattleTransitionOut（还原位姿 + 续播 BGM + 写回结果）" as BattleTransitionOut
    state "战败结算 Defeat（心碎演出 + 写入 MetaSave 元记忆）" as Defeat

    Booting --> TitleOrLoad : 插件全部 boot 成功
    TitleOrLoad --> WorldExplore : 新开档或加载 ProfileSave

    WorldExplore --> UIModalOverlay : 打开菜单 / 对话 / 商店 / 存档点
    UIModalOverlay --> WorldExplore : 模态栈弹空

    WorldExplore --> RoomTransition : 触发 DoorTrigger2D
    RoomTransition --> WorldExplore : 目标房间就绪

    WorldExplore --> BattleTransitionIn : 触发遭遇并构造 EncounterRequest
    BattleTransitionIn --> BattleUT : 交付 battle:runner 黑盒

    state "战斗黑盒 BattleUT（同步 FSM + 显式 BattleContext）" as BattleUT {
        [*] --> Intro
        state "开场演出 Intro" as Intro
        state "玩家菜单 PlayerMenu（FIGHT / ACT / ITEM / MERCY）" as PlayerMenu
        state "玩家动作 PlayerAction（attack_meter / 伤害管线）" as PlayerAction
        state "敌人对白 EnemyDialog（SafeTextTyper）" as EnemyDialog
        state "弹幕回合 EnemyPattern（Arena 令牌 Tween + soul_mode + bullet_solver）" as EnemyPattern
        state "回合清理 TurnCleanup（回收弹幕池与临时状态）" as TurnCleanup
        state "离场汇总 Outro（组装 EncounterResult）" as Outro

        Intro --> PlayerMenu : 进场完成
        PlayerMenu --> PlayerAction : 提交指令与目标
        PlayerAction --> Outro : 全部敌人清空或饶恕或逃跑
        PlayerAction --> EnemyDialog : 战斗继续
        EnemyDialog --> EnemyPattern : 对白结束
        EnemyPattern --> TurnCleanup : 回合计时结束
        TurnCleanup --> PlayerMenu : 开始下一回合
        Outro --> [*]
    }

    BattleUT --> BattleTransitionOut : 返回 EncounterResult（胜利 / 饶恕 / 逃跑）
    BattleTransitionOut --> WorldExplore : 状态精确还原

    BattleUT --> Defeat : 玩家 HP 归零
    Defeat --> TitleOrLoad : 读档重来（保留 MetaSave 跨周目记忆）
```

### Layer 1–3 核心模块职责摘要

- **Layer 1（`engine/core/`）**：
  - `core.story`：命名空间 Flags（`story:*` / `area:*` / `route:*` / `meta:*`）+ 声明式条件树（`all` / `any` / `not` / 数值比较）。
  - `core.save`：`ProfileSave`（槽位存档，位置使用维度无关 `world_id: StringName` + `anchor: Dictionary`）与 `MetaSave`（跨周目元记忆与设置）分离、`schema_version` 迁移管线、原子写 + 备份交换 + 坏档隔离恢复。
  - `core.data`：分层 `DataRegistry` + 自定义 `Resource` DTO（`ItemDef` / `WeaponDef` / `ArmorDef` / `ActorDef` / `EnemyDef` / `ShopDef` / `EncounterDef` / `WorldDef`），逻辑数据与表现资源彻底解耦。
  - `core.rpg`：天生数组化 `PartyState`（`Array[ActorState]`，单人 UT 即长度为 1）、背包/储物箱与实例级装备绑定、可插拔公式管线。
  - `core.narrative`：对话与过场导演编排器（经 `dialogue:provider` 槽驱动）。
- **Layer 2（`engine/services/`）**：
  - `service.ui_input`：`UIStack` 模态焦点栈 + `_unhandled_input` + `set_input_as_handled()` 消费。
  - `service.audio`：独立 BGM 状态机（跨房同曲无缝续播、进战挂起并记住进度、淡入淡出、多轨切拍）+ `AudioStreamPolyphonic` SFX 池 + 语音 Blip。
  - `service.scene`：世界切换、转场钩子、战前 `WorldReturnSnapshot` 采集与战后精确还原。
  - `service.camera`：维度无关相机门面（委派 `camera:rig` 槽）。
- **Layer 3（`engine/modules/`）**：
  - `modules/world_2d`（`world:adapter`）：`TileMapLayer`、Y-Sort、`_physics_process(delta)` 确定性移动（斜向归一化）、组合式组件（`Interactable2D` / `TriggerZone2D` / `DoorTrigger2D` / `SavePoint2D` / `NPCActor2D` / `EncounterZone2D` / `PartyFollower2D`）。
  - `modules/battle_ut`（`battle:runner`）：黑盒 `EncounterRequest -> EncounterResult`、同步 FSM、显式 `BattleContext` 注入、策略化 `soul_mode` / `attack_meter` / `bullet_solver`、1..N 多敌人、`ClipChildren`/Shader `BattleArena`（无缩放扭曲碰撞、令牌防死锁 Tween）、强类型 `BattleHurtBox`、标准弹幕语义（白/蓝/橙/绿/KR 预留）与对象池、`SafeTextTyper` 与像素伤害数字。

---

## 五、Day 0 护栏、三层门禁与跨语言契约一致性流水线

```mermaid
flowchart TB
    Setup["一次性接电: python3 tools/setup_repo.py（配置 hooksPath + commit.template + 环境自检）"]

    subgraph LocalHooks["本地离线 Git Hooks（tools/repo_maintenance_hooks）"]
        PreCommit["pre-commit: 凭证/私钥扫描 + 拦截 .godot/ 与 *.tmp + 运行 check_all --fast"]
        CommitMsg["commit-msg: Conventional Commits 标题规范 + 提交正文凭证扫描"]
        PrePush["pre-push: 复核全部待推送提交历史 + 校验 .repo-security-allowlist.json（仅限夹具 sha256）"]
    end

    subgraph CheckEngine["统一门禁引擎: python3 tools/check_all.py（本地与 GitHub Actions 共用）"]
        Tier1["Tier 1 (--fast 秒级静态护栏): 元数据/双语 README + Actions 40 位 SHA 基线 + ASSETS_LICENSES 对账 + 五层依赖与 ABI 检查 + 反模式黑名单"]
        Tier2["Tier 2 (Godot 4.8 无头导入解析): godot --headless --import --path . + 全量第一方脚本解析（零容忍 SCRIPT ERROR / Parse Error）"]
        Tier3["Tier 3 (无头自动化与契约一致性): tests/headless/run_tests.gd + 黄金正反例夹具 tests/fixtures/"]
    end

    subgraph Conformance["Contract Conformance Suite（实现无关契约测试套）"]
        Suite["verify_save_service_contract / verify_story_service_contract / verify_bullet_solver_contract"]
        ImplGD["GDScript 默认 fallback 实现"]
        ImplNative["未来 Rust / C++ / C# 原生实现"]
    end

    CI["GitHub Actions (.github/workflows/ci.yml): 仅需 Python 3 标准库 + Godot 4.8，零 Node.js 依赖"]

    Setup --> LocalHooks
    PreCommit --> Tier1
    Tier1 --> Tier2
    Tier2 --> Tier3
    Tier3 --> Suite
    Suite --> ImplGD
    Suite -.-> ImplNative
    CI --> Tier1
```

### 反模式静态黑名单（Tier 1 拦截清单）

1. `setter` 内部使用 `await`；
2. 用 `create_timer(0.01)` / `create_timer(0.025)` 等魔数延迟防输入穿透（必须用 `UIStack` + `_unhandled_input` + `set_input_as_handled()`）；
3. `get_nodes_in_group(` 全局组查找（战斗与服务层必须显式注入 `BattleContext` / `EngineHost`）；
4. `Engine.get_frames_per_second()` 参与移动或物理计算；
5. `move_and_slide()` 放在 `_process()` 而非 `_physics_process()`；
6. 用节点名/字符串匹配判断 hurtbox（必须强类型 `BattleHurtBox`）；
7. 使用 `PointLight2D` 作为战斗框裁切遮罩（必须使用 `ClipChildren` 或 Shader）；
8. 每帧缩放 `CollisionShape2D`（必须改写形状几何尺寸或重建边墙碰撞体）。

---

## 六、标准目录映射（引擎仓与下游游戏仓路径 100% 一致）

> 以下目录按 `docs/architecture/ROADMAP.md` 逐步创建；**Step 0 仅创建持久化文档与许可元数据，不提前创建代码目录**。

```text
starweave/
├── AGENTS.md / CLAUDE.md / GEMINI.md      # Agent 入口与持久化恢复清单
├── LICENSE                                # GNU AGPLv3 原文
├── LICENSE-ADDITIONAL_TERMS-zh-CN.md      # 附加条款 v1.6.7-r4（权威中文正文）
├── LICENSE-ADDITIONAL_TERMS-en.md         # 附加条款 v1.6.7-r4（英文参考译文）
├── IMPLEMENTATION-GUIDE.zh-en.md          # 非规范性工程实施指南
├── ASSETS_LICENSES.md                     # 四分区人员/AI/第三方/独立资产台账
├── meta.json                              # 仓库结构化元数据与附加条款同意索引
├── README.md / README.en.md               # 中英双语说明（Step 1）
├── project.godot                          # 引擎开发/测试宿主工程（Step 1）
├── .github/
│   ├── repo-standard.json                 # 仓库标准元数据（Step 1）
│   └── workflows/ci.yml                   # 三层门禁 CI（Step 1）
├── docs/
│   ├── blueprint/NORTH_STAR.md            # 活文档：北极星蓝图
│   ├── architecture/ARCHITECTURE.md       # 活文档：五层架构与契约规范
│   ├── architecture/ROADMAP.md            # 活文档：小步路线与验收状态
│   └── adr/ADR-XXXX-*.md                  # 架构决策记录
├── tools/                                 # 纯 Python 3 标准库治理脚本与本地 hooks（Step 1）
│   ├── setup_repo.py
│   ├── check_all.py
│   └── repo_maintenance_hooks/
├── tests/                                 # 无头自动化测试与契约一致性套件（Step 1 起）
│   ├── headless/run_tests.gd
│   ├── conformance/
│   └── fixtures/
├── addons/
│   └── starweave/                         # 标准 Godot 插件包（Step 2 起创建；下游直接挂载此目录）
│       ├── plugin.cfg
│       ├── plugin.gd                      # 极简 @tool 编辑器辅助入口
│       └── engine/
│           ├── kernel/                    # Layer 0: EngineHost / PluginRegistry / 原语
│           ├── contracts/                 # Layer 0: ClassDB + Variant 跨语言契约与 DTO
│           ├── core/                      # Layer 1: story / save / data / rpg / narrative
│           ├── services/                  # Layer 2: ui_input / audio / scene / camera
│           ├── adapters/                  # Layer 3: 第三方隔离适配层 + fallback
│           └── modules/                   # Layer 3: world_2d / battle_ut（无 3D 占位）
└── samples/                               # Layer 4: 引擎仓最小中性测试沙盒（Step 5）
```

**下游游戏仓接入方式**：下游独立游戏仓库通过 `git submodule`、`git subtree` 或版本发布包将 `addons/starweave/` 挂载到游戏仓的 `addons/starweave/`，即可在 Godot 4.8 编辑器中直接启用插件，且 `res://addons/starweave/...` 路径在引擎仓与下游仓中**完全一致**，彻底消除路径漂移。
