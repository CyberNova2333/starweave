# ADR-0009 · Step 4A 探索协调器单操作所有权、五阶段失败语义与复审边界

2026-12-24 · 已采纳 · 维护者 CyberNova

## 背景

Step 4A 连续多轮独立复审后，`ExplorationRunner` 为兼容「原房间变更尚未结束时，在回调内将同一协调器离树并立即重挂以同步抢占并让新操作成功接管」这一未经批准的能力，演化出多代操作令牌与接管仲裁逻辑（且直挂路径与 L2 `SceneTransitionService` 路径行为不一致）。同时，自定义 `ExplorationMode.activate()` 在房间实例化并入树后失败的恢复语义，以及 `WorldState.set_location()` 提交后的离树分界线，亦需在架构层正式拍板。

## 决定与代价

1. **单操作所有权与 `_exit_tree()` 不解锁约束（取消运行中离树重挂同步抢占）。**
   - 同一个 `ExplorationRunner` 任意时刻只允许一项未完成的房间状态变更操作（切房、挂起、恢复、清房及配置前死房清理），由明确的操作所有者持有并释放操作锁。
   - `_exit_tree()` 仅递增树世代计数、断开服务信号并令活动模式停移，**严禁清空操作锁**。操作进行中无论是否离树重挂，直挂路径与 L2 `SceneTransitionService` 路径下一切同步重入变更请求均统一返回 `ERR_BUSY`（协调器离树、已排删或依赖失效时返回 `ERR_UNAVAILABLE` / `ERR_UNCONFIGURED`），不得静默排队、自动抢占或隐式覆盖。
   - 正常玩法连续切房（例如在 `map_entered` 发出后发起下一次切房）在操作锁释放后照常支持；含淡入淡出的异步操作以实际完成或取消收尾释放锁为准，并在正常重挂后恢复可用。
   - **代价**：明确不支持「在未结束的房间变更回调内通过离树重挂强制同步抢占」；**收益**：彻底消除多代接管仲裁复杂度与双路径行为分歧。

2. **切房五阶段失败语义与 `ExplorationMode.validate_room(room)` 静态预检（保持 L0–L2 零改动）。**
   - 在 `ExplorationMode` 增加 3 行默认虚方法 `validate_room(_room: Node) -> Error`（默认返回 `OK`），由 `ExplorationRunner` 在新房间实例化完成、**旧房间保存状态与退场之前**调用（直挂与 L2 `on_before_activate` 两条路径一致）。
   - **不可逆分界点前（阶段 1 可提前检查失败 + 阶段 2 新房已实例化未入树、`validate_room()` 失败或前置中断）**：销毁候选新房，**100% 保留旧房间实例、原模式、`WorldState`、相机与音频**，且不提前锁死默认装配截止时机。
   - **不可逆分界点后（阶段 3 旧房已摘除销毁、新房入树后 `activate()` 返回失败或中途中断）**：保持 L2 `SceneTransitionService` 零改动与「单活动房间」不变量，不强行复活或隐式重载旧房；安全退役新房、清空活动引用与相机绑定、释放锁、若存在旧房则补发 `map_exited(old_map_id)`、**保持 `WorldState` 仍记录旧房位置**并返回原错误码（如 `ERR_CANT_CREATE`），交由游戏决定重进旧位置或安全点。
   - **外部销毁与中断（阶段 5）**：外部释放/排删房间、容器或协调器时，通过 `remove_child` + `queue_free()` 安全清理残留状态，绝不产生同帧双房、野指针报错或遗留忙锁。

3. **阶段 4 `WorldState.set_location()` 为最终提交分界线（与 ADR-0007 一致）。**
   - `WorldState.set_location(effective_loc)` 之前失败或中断，不修改权威位置并返回对应错误码。
   - `WorldState.set_location(effective_loc)` 提交成功后，领域位置与新房替换已生效，不再因观察者回调令协调器离树而反悔销毁新房或返回 `ERR_UNAVAILABLE`；协调器离树时仅停移、跳过 `map_entered` 并返回 `OK`，保留新房受管。若回调显式销毁新房节点，则清理残留活动引用与相机绑定、跳过 `map_entered`、解锁并返回 `OK`。

4. **独立复审的 5 问阻塞判据与测试纠偏原则。**
   - 后续每条复审意见在进入修复前必须回答五问：① 由哪条生效 ADR/契约承诺支持？② 通过何种合理游戏流程触发？③ 破坏了哪条已确认不变量？④ 若属不支持调用，明确拒绝或安全取消是否已足够？⑤ 是否属于同一根因的重复表现？
   - 回归测试区分正常契约、安全拒绝/清理与未批准能力三类；未批准的同步抢占测试统一改为验证 `ERR_BUSY` 拒绝、安全取消与收尾后可恢复行为，直挂与 L2 切场双路径均须覆盖。

## 对既有决定的影响

| 记录 | 关系说明 |
| --- | --- |
| [ADR-0004](ADR-0004-native-modules-and-extension-boundaries.md) | 严格遵守原生模块协作、有限扩展点与按影响范围复审原则，不引入通用事务框架、命令队列或事件总线 |
| [ADR-0007](ADR-0007-step3b-boundary-convergence.md) | 将一次性装配截止与领域提交分界线原则贯彻至 `ExplorationRunner` 房间切换提交语义 |
| [ADR-0008](ADR-0008-step4-exploration-and-combat-boundaries.md) | 保持 Step 4 三段推进、探索与战斗解耦及 L0–L2 零改动；本条细化 Step 4A `ExplorationRunner` 并发所有权与五阶段失败契约 |
