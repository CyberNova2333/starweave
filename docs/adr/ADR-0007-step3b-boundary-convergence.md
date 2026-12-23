# ADR-0007 · Step 3B 候选集合绑定收敛、L1/L2 对话归位与交付责任补齐

2026-12-23 · 已采纳 · 维护者 CyberNova

## 背景

Step 3B 架构复核确认五层主线与 [ADR-0004](ADR-0004-native-modules-and-extension-boundaries.md) 方向成立，但发现两处结构性偏差和两项需要明确归属的交付承诺：

1. `CameraService` 与 `DialogueService` 允许运行中用新 `ImplementationSet` 覆盖旧清单，绕开了 ADR-0004「启动后固定候选集合」的约束，并诱发跨清单重入切驱复杂度及空 `RefCounted.new()` 占位对象。
2. L2 `DialogueService` 直接承担了声明式 JSON 对话解释、条件分支与世界状态暂存编排，且默认驱动与外部驱动对 `WorldState` 的修改权与失败回滚契约不一致。
3. 「默认服务一挂即用体验」尚未在文档中明确上层交付归属；`VirtualControlsOverlay` 尚未处理物理安全区到逻辑视口的坐标映射与视口尺寸变化监听。

## 决定与代价

1. **服务实例一次性绑定候选集合，明确装配截止时机，退出运行中更换整份候选清单。**
   - `CameraService` 与 `DialogueService` 将装配拆分为 `bind_driver_set(choices: ImplementationSet, initial_id := &"")` 与 `select_driver(driver_id := &"")`（仅在当前已锁定清单内合法切换，点名不存在返回 `ERR_DOES_NOT_EXIST` 且保留原驱动）。
   - **装配截止规则（局部单锁，零全局状态）**：无扩展的纯默认路径同样属于完整有效的装配结果。服务首次成功调用 `bind_driver_set()`、或首次正式投入运行使用（`CameraService` 首次绑定相机/设置非空跟随目标/定位/抖动/选择驱动；`DialogueService` 首次成功开启对话/选择驱动）后，候选范围即永久锁定，任何后续 `bind_driver_set()` 均返回 `ERR_ALREADY_IN_USE` 且保持原集合与业务状态不变；对话结束、解绑相机、切房或节点离树重挂均不重新开放候选清单装配。`DialogueService.configure()`、`CameraService` 静态参数预配与无绑定相机时的空闲 `_process()`/`step()` 不提前锁死，避免与 `EngineHost.start()` 或 Godot `_ready()` 顺序机械绑定。
   - 提供具有实际行为的内置默认驱动类 `DefaultCameraDriver`（L2）与 `DeclarativeDialogueDriver`（L1），无扩展时服务开箱即用，接入 `ImplementationSet` 时无需空 `RefCounted.new()` 占位，也不引入新的通用基类、依赖注入容器或代理层。
   - **代价**：若要增删候选实现必须重启游戏；**收益**：彻底杜绝运行期动态拼装候选集合，消除跨清单重装配与跨驱重入状态机维护负担。

2. **对话领域逻辑归位 L1，明确领域提交分界线与原生只读快照契约。**
   - 纯数据行视图 `DialogueLineView` 与默认声明式对话解释器 `DeclarativeDialogueDriver` 归位至 L1 `addons/starweave/engine/core/narrative/public/`，脱离 Godot 场景树即可独立测试；`QuestRunner` 公开轻量只读 `get_stages_snapshot() -> Dictionary`（使用 Godot 原生 `Dictionary.make_read_only()`，`is_read_only() == true`）取代导出完整存档状态。
   - L2 `DialogueService` 专注会话生命周期、焦点栈协调、Godot 信号与驱动调用；无论内置 `DeclarativeDialogueDriver` 还是 Step 3C 外部适配器，均只接收隔离暂存副本 `staging: WorldState`、白名单 `ActionCatalog` 与只读 `quest_stages`，成功后再统一提交回权威 `WorldState`。
   - **唯一领域提交分界线**：`WorldState.commit_from_staging(staging)` 返回 `OK` 是不可混淆的提交界线。提交前失败或中断（含 `commit_from_staging != OK`）丢弃暂存、权威状态不变并返回非 `OK` 错误码；提交返回 `OK` 之后，领域变化已生效且绝不回滚或重复发放，即使随后信号观察者触发场景退出、节点离树或销毁，接口仍返回 `OK` 如实反映领域提交已生效，同时清理焦点、取消驱动且不展示失效行（表现会话是否仍在继续通过 `is_active()` / `dialogue_ended` 获知）。该分界线同步作为 Step 4 战斗统一结算的设计参考。
   - 不为此抽离通用事务框架、脚本虚拟机、事件总线或不可变容器库。

3. **明确两项产品承诺的交付边界与验收阶段。**
   - **默认服务一挂即用**：L0 `EngineHost` 保持轻量且不反向依赖上层，不建全局服务表或强制 Autoload；在 **Step 5（L4 集成）** 提供官方默认装配入口场景/节点，实现下游放入即用，并在首版发布前用空 Godot 工程复验。
   - **虚拟触控 L2 职责与真机边界**：本阶段在 `VirtualControlsOverlay` 补齐物理屏幕安全区到逻辑视口坐标（含 Stretch / 宽高比与窗口偏移）的纯函数映射及 `Viewport.size_changed` 自适应布局；真机手势区、横竖屏切换与多机型手感留在[路线图](../architecture/ROADMAP.md#首版跨平台验收)实机验收。

## 对既有决定的影响

| 记录 | 修订说明 |
| --- | --- |
| [ADR-0004](ADR-0004-native-modules-and-extension-boundaries.md) | 严格落实，将「启动后不能增删候选」贯彻到 L2 服务接口层 |
| [ADR-0006](ADR-0006-plugin-compat-and-step3b-services.md) | 保留 Godot 4.8 插件实测结论与零内嵌第三方源码决定；`DialogueService` 与 `CameraService` 的候选集合装配方式、`DialogueLineView` 归属及声明式对话领域解释层次以本 ADR 为准 |
