# ADR-0017 · Step 5D 第三批原生编辑器工作台边界、四项设计纠偏与 3A/3B 拆分

2026-12-28（2026-12-29 批 3A、批 3B 及 Step 5D 整体正式验收） · 已采纳（批 3A 与批 3B 均已验收） · 维护者 CyberNova

> **生效范围**：本条补充 [ADR-0011](ADR-0011-step5-integration-authoring-and-packs.md)、[ADR-0015](ADR-0015-step5d-player-packs-and-batch1-room-pipeline.md) 与 [ADR-0016](ADR-0016-step5d-batch2-content-bridge-and-minimal-increments.md)，确立 Step 5D 第三批（Godot 4.8 原生编辑器工作台 Dock）的插件形态、四项设计纠偏、`3A → 3B` 两批验收边界，以及 `PackExporter` / `export_cli.gd` 的最小向后兼容增量。既有 L0–L3、`GameRuntime`、Step 5B 组件、`PackRoomRuntime`、`PlayerContentBridge`、`PackPresentationHelper` 与 `PackPathResolver` 均保持零改动。

## 背景

Step 5D 第一批与第二批（2A / 2B-1 / 2B-2）已全部通过外部独立复验并正式验收。第三批将前两批已验收的玩家内容包基础设施转化为普通创作者在 Godot 4.8 Standard 编辑器内直观易用的轻量工作台。经仓外真实 Godot 4.8 图形编辑器 API 实测与外部独立复审，设计落地前确立四项关键工程边界。

## 决定与代价

### 1. 插件交付形态、无 `@tool` 零侵入原则与极小导出器增量

- **单一插件 + 原生 `EditorDock`**：复用唯一标准插件包 [plugin.cfg](../../addons/starweave/plugin.cfg) 与 [plugin.gd](../../addons/starweave/plugin.gd)，启用后以可折叠原生 `EditorDock` 挂靠右侧栏，并在 `项目 → 工具` 提供显隐入口；不拆第二个插件，不使用工作台的运行时与纯 GDScript 开发者不受影响。
- **既有 5B/5D 运行期脚本零 `@tool` 改动**：Godot 4.8 编辑器实测表明，非 `@tool` 载入的 `.tscn` / `.tres` 在编辑器进程内为 `PlaceHolderScriptInstance`（可安全读写导出属性，不可调用实例方法）。工作台不向 20+ 份已验收 5B/5D 脚本批量注入 `@tool`，而是采用**“编辑器内仅读属性轻扫（不逐格扫描瓦片层）+ 独立无头子进程完整校验/导出”**，保证完整校验与正式导出 100% 同源零漂移。
- **`PackExporter` 与 `export_cli.gd` 极小向后兼容增量（零复制保护逻辑）**：
  1. `PackExporter.validate_project(project, capability_snapshot = null) -> Dictionary`：复用 `_build_pack_file_map()` 的只读校验入口，不写磁盘；
  2. `PackExporter.get_export_cli_script_path() -> String`：供 `L4_EDITOR` 遵守 `ARCH-001` 仅调用 `packs/public/` 获取无头导出 CLI 路径；
  3. 诊断定位键扩展：为房间与内容束诊断附带可选 `room_id`、`scene_path`、`resource_path`、`entry_id`，保持既有 `severity` / `code` / `message` / `node_path` / `field` 完全不变；
  4. `PackExporter.check_output_target_safety(output_path, as_zip)` 与 `commit_staged_output(staged_path, final_path, as_zip)`：统一目录与 ZIP 的目标保护（路径安全、符号链接、非内容包目录保护）及同父目录备份回滚替换逻辑，同时由 `export_pack_to_directory()`、`export_pack_to_zip()` 与编辑器工作台共同复用，消除双份保护代码；
  5. `export_cli.gd --validate-only`：无需提供 `--output`，不创建/修改内容包产物，按需写入 `--report` 诊断 JSON。
- **编辑层零全局类名污染**：`addons/starweave/editor/` 内部模块仅通过同层 `preload` 协作，不注册依赖编辑器专属类的全局 `class_name`，确保导出发行版游戏不触碰编辑器类；核心面板继承普通 `Control`、核心逻辑继承 `RefCounted`，支持 Tier 3 无头单元测试。

### 2. 四项设计纠偏

1. **纠偏一 · 外部与内嵌 `.tres` 资源的显式保存确认与结果过期感知**：
   - Godot 4.8 实测证实 `EditorInterface.save_all_scenes()` 不保存外部 `.tres`，且经 `EditorUndoRedoManager` 修改嵌套外部 `.tres`（如 `pack.tres -> bundle.tres -> item.tres`）不保证触发 `Resource.changed` 或 `EditorInspector.property_edited`。
   - 工作台主动记录自身发起的修改与 UndoRedo 关联资源，并在完整检查/正式导出前遍历当前 `PackProjectResource` 实际关联的场景（`.tscn`）、工程文件、内容束及外部子资源（区分独立外部 `.tres` 与含 `::` 的内嵌子资源，后者归并至所属父文件保存），向创作者展示明确的保存确认清单；绝不保存无关工程/场景，用户取消或任一保存失败立即中止。检查或导出启动后发生相关修改时，将结果标记为「已过期」避免误判。
2. **纠偏二 · 目录与 ZIP 统一的临时独占输出、安全替换与中止保护**：
   - 工作台导出先通过 `PackExporter.check_output_target_safety()` 预检最终目标，再由独立无头子进程写入同父目录独占临时路径（ZIP 仍以 `.zip` 结尾）。
   - 子进程正常退出且报告 `ok == true` 后进入 `COMMITTING` 态，调用 `PackExporter.commit_staged_output()` 执行带备份回滚的安全替换；失败或替换出错时恢复原产物并仅清理本次临时文件。
   - 用户点击「中止导出」时发送 `OS.kill(pid)` 并进入 `ABORTING` 态，**等待确认子进程已完全退出后再清理临时产物与报告**，杜绝清理与写入竞态，原有效目录包/ZIP 包完整保留。
3. **纠偏三 · 插件生命周期与场景生命周期分离**：
   - 切换场景（`scene_changed`）仅更新当前房间、选区与即时轻扫上下文；关闭场景（`scene_closed`）仅清理该场景局部引用，不销毁工作台、不无故中止基于磁盘文件运行的独立导出；隐藏 Dock 保留工程与状态；子进程运行期间限制切换包工程并按任务序号/工程归属核验回调，杜绝旧结果串入新工程；仅在插件禁用（`_exit_tree`）或退出 Godot 时彻底断开信号、终止子进程、清临时文件并销毁 Dock/菜单；重新启用时幂等防重复注册。
4. **纠偏四 · 锚点与地图出口语义分界、快照五态分界**：
   - 明确区分**宿主开放门锚点**（房间在 `PackProjectResource.room_entries` 通过 `portal_anchor_id` / `portal_target_entry_id` 接入原地图入口）与**地图出口**（房间内 `MapPortal2D` 通过 `target_map_id` / `target_entry_id` 指向目标地图）；锚点 ID 绝不混作目标地图 ID，「添加返回原地图出口」快捷预设根据锚点的 `host_map_id` 与 `return_entry_id` 自动生成返回门。
   - 能力快照明确区分五种状态：**未导入**（允许编辑与检查，正式导出前弹窗二次确认仍可导出）、**完整有效快照**、**旧版部分快照**（按 `action_schemas_complete` 原有契约提示，不将其误解为游戏全部内容清单）、**引擎版本差异提醒**（不把引擎版本等同于游戏内容版本）、**损坏/路径失效/格式不支持**（显式报错并阻断导出，绝不静默降级为无快照，允许用户主动清除后走无快照流程）。对离线无法穷举的合法第一方/跨包引用保留手工输入，交由运行时 `PackRoomRuntime` 终裁。

### 3. 3A → 3B 两批验收拆分（不再拆出 3C）

- **批 3A（已验收）**：完成 `PackExporter` / `export_cli.gd` 极小增量与输出保护、工作台核心逻辑与基础房间配置表单（房间 ID、场景路径、显示名、探索模式、门锚点、锚点入口及一键返回原地图出口）、常用节点预设与原生 UndoRedo、即时轻扫与点击诊断定位、保存确认与非阻塞导出/中止、原生 `EditorDock` 集成、3A 最小使用说明，以及空白工程启用（实验 A）、混合创作（实验 C）、错误定位（实验 D）、保存与导出保护（实验 E）和六项补充验收的 3A 部分（含真实编辑器制房 → 导 ZIP → 官方沙盒村庄与玩家房双向通行）。
- **批 3B（已验收 · Step 5D 整体收口）**：在保持 L0–L3、`GameRuntime`、Step 5B 组件与既有导出/运行期公开契约零改动前提下，连续完成：① 主面板自然拆分为独立原生控件与实测驱动的局部防抖优化（严守脏标记、过期提示与保存/导出前全图核验不变量）；② 房间 `TileMapLayer` 发现与 `tile_layer_atlases` / `bgm_resource_id` 辅助（如实反映图层 `atlas_resource_id` 元数据高于房间映射的导出优先级、区分显式空元数据/改名失效键、不凭 `collision_enabled` 绝对担保碰撞、不静默改写节点元数据）；③ `datapack` / `resourcepack` 工程创建、资源包静态素材映射与开放槽位/覆写联动（完整保留 `ALLOWED_RESOURCE_EXTS` 原始字节并按用途提示默认加载器格式范围）；④ 5B 内容束与四类资源一键新建/已有 `.tres` 挂入/多房共享复用与地图对象快捷关联（NPC↔对话、宝箱↔物品、遭遇区↔遭遇、出口↔房间/入口、物品动作↔物品），明确工作台直接发起修改在插件禁用时的保护范围而不擅自覆写无关工程或共享资源；⑤ 能力快照全类别速查与仅针对 `ActionCallResource` 的轻量原生 `EditorInspectorPlugin`（按单动作 Schema 支持完整与部分快照、区分无参/缺定义/未开放、可选参数显式启用、标量与复杂参数共存、切动作安全处理旧键、走原生 UndoRedo 且严禁将当前包限制误施加于无关第一方资源）；⑥ 实验 B（真实编辑器→官方沙盒完整扩展区端到端游玩、受伤后真实治疗、自定义素材实效与移除资源包回退）、实验 F（128×128 五层 + 256×32 四层多房连续编辑前后对比实测）与实验 G（三类受众统一产品指南），验收后整体收口 Step 5D。

### 4. 批 3B 主动禁用时的保存授权（2026-12-29 确认方案 B）

目录位置和房间引用数不能证明资源独占。按包工程分别记住是否允许自动保存工作台直接改过的外部文件，默认关闭。未授权或保存失败时写入该工程的隔离恢复副本，由创作者重新打开后决定是否写回。授权以文件为单位，不扩展到其他仅由检查器修改的资源。包工程文件沿用 3A 的保存与恢复流程。

新建文件和改变引用分开处理。挂载、登记、摘除和动作参数修改由原生撤销历史还原，撤销登记保留文件。工作台持有尚未保存的文件实例，保护能力不依赖检查器焦点、资源缓存或历史长度。无需维护全工程反向依赖表或另一套历史。选择「稍后处理」后，若在工作台或动作助手中再次修改同一份已有待处理副本的文件，先经原生对话框请创作者决定恢复并继续、放弃并继续或取消本次操作（仅增量叠加本次改动，不阻塞无关文件或其他工程）；未能提前拦截的同文件备份亦保留原副本并另存隔离附加副本，绝不静默覆盖。

## 对既有决定的影响

| 记录 | 关系说明 |
| --- | --- |
| [ADR-0011](ADR-0011-step5-integration-authoring-and-packs.md) / [ADR-0015](ADR-0015-step5d-player-packs-and-batch1-room-pipeline.md) | 落实 Step 5D 第三批原生视口协同工作台 Dock 与无头导出边界，零修改 L0–L3 与 `GameRuntime` |
| [ADR-0012](ADR-0012-default-reusable-rpg-capabilities.md) / [ADR-0016](ADR-0016-step5d-batch2-content-bridge-and-minimal-increments.md) | 遵循第六条长期约束兼顾默认创作便利性与低维护成本，保持快照仅作离线辅助与运行时权威核验不变 |
