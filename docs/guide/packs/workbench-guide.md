# 给创作者：Godot 原生工作台、资源包与 CLI 指南

本指南介绍如何在 **Godot 4.8 Standard** 编辑器内使用内置原生工作台 Dock 制作、检查、恢复并安全导出玩家内容包（`datapack` 与 `resourcepack`），以及如何在无头命令行中运行完整校验与导出。若希望按清单从零完成双房间扩展区与配套资源包，请直接配合[端到端演练](walkthrough.md)阅读。

<a id="pack-workbench"></a>

## 1. 使用 Godot 4.8 原生编辑器工作台 Dock

将 `addons/starweave/` 复制或安装到任意空白 **Godot 4.8 Standard** 工程后，在 `项目 → 项目设置 → 插件` 中启用插件，编辑器右侧栏即会挂靠原生可折叠的 **「内容包工作台」** Dock，也可随时通过 `项目 → 工具 → 内容包工作台` 显隐面板（关闭或隐藏 Dock 不会丢失当前工程状态，工作区偏好会随编辑器布局自动记忆）。

工作台提供四个原生页签：**「房间与瓦片」**、**「内容与能力」**、**「静态资源」** 与 **「检查与导出」**，并自动挂载仅作用于当前包 `ActionCallResource` 的轻量原生 Inspector 参数辅助插件（不影响任何无关第一方资源）。

### 1.1 新建或打开包工程与能力快照

- 顶栏「新建」支持直接选择包类别 **`数据包 (datapack)`** 或 **`资源包 (resourcepack)`** 并生成 `PackProjectResource`（`.tres`）；「选择」打开已有工程，「检查器」直接检视工程资源。切换工程时若有未保存修改，可选择「保存并继续」「放弃修改并继续」或「取消切换」（绝不触碰其他无关工程或场景，保存失败将留在当前工程）。
- 顶栏下方提供按当前包工程单独记忆的显式授权复选框 **「允许禁用插件时自动保存关联外部资源（默认关闭，改存恢复副本）」**（详情见第 2 节）。
- 可选点击「导入」载入游戏作者发布的 `capability_snapshot.json`。工作台明确区分五种快照状态：
  1. **未导入**：允许正常编辑与检查，正式导出前弹窗二次确认仍可继续导出；
  2. **完整快照**：开放能力、门锚点与动作参数 Schema 均完整可用；
  3. **旧版部分快照**（`action_schemas_complete=false`）：对已附带 Schema 的单个动作依然正常启用参数表单辅助，缺 Schema 动作保留原生字典填写；
  4. **引擎版本差异提醒**：提醒快照与当前引擎版本存在差异（不把引擎版本等同于游戏内容版本）；
  5. **文件缺失 / JSON 损坏 / 结构不受支持**：显式报错并阻断导出，绝不静默降级为无快照模式；修正路径后点「重载」，或主动点「清除」回到无快照模式。

### 1.2 「房间与瓦片」页签：房间表单、BGM、门锚点与 `TileMapLayer` 映射

- 支持「+新建房间」（自动生成含 `RoomSettings`、`Entries/default` 与标准分组容器的 `.tscn`）或「+登记当前场景」纳管手工搭建的原生房间。
- 表单可直接编辑房间 ID、显示名称、场景路径、探索模式、**宿主门锚点**（明确区分挂载宿主入口的 `portal_anchor_id` / `portal_target_entry_id` 与出口 `MapPortal2D.target_map_id`）及可选 **房间 BGM**（`bgm_resource_id`，默认支持 `OGG` / `WAV` / `MP3`）。选中快照中已开放门锚点、点击「应用房间配置」并打开对应目标房间后，点 **「+添加返回原地图出口」** 即可按锚点的 `host_map_id` 与 `return_entry_id` 生成返回 `MapPortal2D`（若活动场景与列表所选房间不一致，按钮自动禁用并提示切换）。
- **瓦片图层与图集映射（`tile_layer_atlases`）**：
  - 活动场景与所选房间一致时实时列出全部 `TileMapLayer`；活动场景不一致时从磁盘只读展示（防止跨房错位）。
  - **真实反映导出优先级**：明确标示每个图层的生效来源——若节点自身设置了元数据 `atlas_resource_id`（包括显式设为空串 `""`），它**始终优先于房间映射**；工作台绝不静默覆盖或删除节点元数据，仅在活动房间匹配时显示 **「清除节点元数据」** 按钮（走原生 `Ctrl+Z` 撤销）让创作者主动切回房间映射。
  - **诚实碰撞提示**：不凭 `collision_enabled` 对最终实心碰撞作绝对保证，明确区分无物理层、缺少 `TileSet`、多物理层与「取决于实际绘制瓦片，以完整检查为准」。
  - **改名/失效键迁移与手工保留**：图层改名或删除后，未匹配到的原映射会列在下方未匹配列表，可一键「迁移到当前所选图层」或「删除该失效映射」；同时保留手工输入图层名与无图集纯色回退。
- 下方保留 9 项常用白名单节点预设按钮（出生点、NPC、宝箱、普通出口、条件门、遭遇区域、矩形碰撞、视觉瓦片层、碰撞瓦片层），全部走原生 `EditorUndoRedoManager` 并自动设 `owner`。

### 1.3 「内容与能力」页签：5B 资源、快捷关联、动作助手与快照速查

- **内容束与四类起步模板（支持原生 `Ctrl+Z` / `Ctrl+Y`）**：在顶部点击「+新建并挂载」或「挂入已有」绑定或替换 `ContentBundleResource`；随后可按物品、对话、任务、遭遇四类一键「+新建模板」（新建即合法可编译，未手填 ID 时自动补 `<pack_id>:` 前缀）或「+挂入已有」（原样保留已有 ID，不破坏覆写 ID，包外共享文件会标注 `⚠共享风险`）。支持只读发现 `included_bundles` 子内容束条目（绝不扁平化）；点击 **「移除引用(保留文件)」** 仅从主内容束摘除，**绝不删除磁盘 `.tres` 文件**。以上挂载、登记与摘除操作全部接入 Godot 原生 `EditorUndoRedoManager`：`Ctrl+Z` 恢复引用与条目顺序而不删除已创建的磁盘 `.tres` 文件，`Ctrl+Y` 恢复引用而不重复创建文件或生成重复条目。
- **当前选中地图对象快捷关联**（全部走原生 `Ctrl+Z` 撤销，保留手填选项供跨包/第一方 ID 使用）：
  - 选中 `InteractableMarker2D`：一键关联本包或子包对话至 `dialogue_id`，或关联本包/开放物品至 `extra_payload["pickup_item_id"]`（保留既有 `pickup_flag` 与文案）；
  - 选中 `EncounterZone2D`：一键关联本包遭遇至 `encounter_id` 并可选开放 `battle_mode_id`；
  - 选中 `MapPortal2D`：一键选择本包房间或快照锚点宿主地图至 `target_map_id`，对本包房间自动实测发现其 `Entries/*` 出生点填入 `target_entry_id`（对外部地图不猜测未证实入口名，保留 `default` 与手填）。
- **ActionCallResource 参数辅助（原生 Inspector + Dock 同源）**：
  - 在 Godot 原生检查器展开当前包内任务、对话或遭遇中任意 `ActionCallResource` 时，原生属性底部自动附加 **「内容包动作调用辅助」**（完全保留上方原生字段，**绝不对无关第一方工程的 `ActionCallResource` 生效**）。
  - 完整快照与旧版部分快照均按**单个动作是否具备 Schema** 判定可用性；明确区分已开放且有 Schema、有效无参动作、允许但缺 Schema、未开放、无快照与错误快照。
  - 支持 `bool` / `int` / `float` / `string` 控件，其中 `int` 完整无损支持契约允许的全部安全 JSON 整数范围（`[-9007199254740991, 9007199254740991]`），未修改的既有合法参数原样保留绝不夹紧或舍入；可选参数带显式 **「启用」** 复选框严格区分「省略未填」与「显式填写 `false` / `0` / `""`」；若同一动作还含 `dict` / `array` / `any_json` 复杂参数，应用标量时完整保留复杂参数值；切换动作名时主动提示不属于新 Schema 的旧参数键并提供勾选清理开关；全部应用经单次复合 `EditorUndoRedoManager` 提交，支持一步 `Ctrl+Z` / `Ctrl+Y`。
  - 对内置 `ActionCallResource.Kind`（如 `SET_FLAG`、`ADD_ITEM`、`REMOVE_ITEM`）绝不隐式改写为 `CUSTOM`，并为 `ADD_ITEM` / `REMOVE_ITEM` 提供本包与开放可写物品的 `item_id` 快捷选择。
- **能力快照全类别速查**：可按「全部开放能力 / 玩法与策略 / 开放动作与参数 / 开放写入与共享事件 / 门锚点与覆写槽位」筛选查看目标游戏开放子集并一键复制 ID。

### 1.4 「静态资源」与「检查与导出」页签

- **静态资源映射**：选中 `resourcepack` 工程后，可从「目标槽位」下拉选择自有资源（`<pack_id>:<local>`）或快照中游戏开放覆写的第一方槽位（如 `base:bgm/village`、`base:textures/sandbox_spritesheet`），浏览选择源文件后点击「添加 / 更新资源映射」。保留 `PackExporter.ALLOWED_RESOURCE_EXTS` 全部扩展名的原始字节并实时提示默认加载器格式范围；覆写外部开放槽位时默认勾选自动加入 `declared_overrides`，移除映射时默认保留 `declared_overrides` 防误删。
- **即时轻扫、保存确认与安全导出**：
  - 已登记房间自动轻扫并跳过逐格瓦片遍历；高频瓦片绘制与节点拖拽仅防抖后台监听刷新，**脏标记、内容修订号与结果过期横幅即时同步更新**，且点击完整检查/导出/保存/切工程/禁用插件前始终以实时完整资源图核验。
  - 未登记场景默认跳过自动轻扫；点击「立即轻扫」可手动检查，零错误零提示时明确显示「手动轻扫通过」且不破坏历史完整检查结果。
  - 点击「完整检查」或「导出内容包」前先核对显式保存清单（含本包场景、工程、内容束、5B 资源及房间引用的独立碰撞体/`TileSet`，内嵌资源归并至宿主文件保存；绝不触碰无关工程/场景）。取消或任一保存失败立即中止。
  - 完整检查（`--validate-only`）与正式导出均在单次非阻塞独立无头 Godot 子进程中执行，与 `PackExporter` 100% 同源；写入同父目录独占临时路径并经完整性核验后安全替换目标目录或 `.zip`，磁盘空间不足、写入出错或点击「中止导出」均完整保留原有有效内容包。单击诊断条目自动打开对应场景并选中节点，或在检查器定位外部 `.tres` 与字段。

## 2. 保存修改与插件禁用恢复保护边界

新建模板会立刻创建文件。挂载或替换内容束、登记和移除引用、应用动作参数会先改内存。将焦点移出输入框后，可用 Godot 原生撤销和重做（默认 `Ctrl+Z` / `Ctrl+Y`）恢复引用、顺序和参数。撤销登记会留下已建的文件，重做会复用它。

要把修改写入磁盘，点「完整检查」，核对并确认保存清单。隐藏工作台、切换或关闭场景不会额外触发这套保存流程。**主动禁用插件**时，工作台按文件处理未保存的修改：

| 文件 | 禁用插件时怎样处理 |
| --- | --- |
| 当前包工程（如 `pack.tres`） | 有实际变化时尝试保存。先回读核验临时文件，再替换原件。保存失败时尝试写恢复副本。 |
| 工作台直接改过的外部资源，如内容束、内嵌动作所在的任务或对话文件 | 默认只写当前包专属的恢复副本，根目录和子目录的规则相同。即使已换下旧内容束，也会保护尚未保存的登记关系。勾选「允许禁用插件时自动保存关联外部资源」后，先尝试保存原件，失败再尝试备份。 |
| 其他仅在检查器中改过的资源、未保存的场景 | 请用 Godot 单独保存。工作台不会在禁用时替你写入或备份这些文件。 |

授权按包工程记在编辑器布局里。**保存和恢复会写整个文件**，同一文件里的检查器修改也会一并写入。若两个包共享该文件，写回后两边都会看到变化。希望先核对内容时请保持默认关闭。

恢复副本保存在 `user://pack_workbench_recovery/`。重新启用插件并打开原包后，核对文件清单，选「恢复并保存」原位还原并逐项写回。写回失败的项保留副本，可修复权限后重试。「稍后处理」保留副本并继续沿用磁盘版本，「放弃恢复副本」删除副本。选择「稍后处理」后，若在工作台或动作参数助手中再次修改同一份已有待处理副本的文件，工作台会在执行写入前提示选择「恢复此前修改并继续」「放弃此前修改并继续」或「取消本次操作」，不会静默覆盖此前保留的修改，也不影响其他文件或其他包工程的正常编辑与导出；若出现未能提前拦截的同文件备份，原副本也会原样保留并将新快照另存为隔离附加文件。禁用时，工作台会把仍与副本相同的缓存内容还原到磁盘版本，避免下一次保存带回未确认的修改。若原件和恢复目录都无法写入，输出区会报告失败，未保存的修改可能丢失。此流程不处理强制结束进程或突然断电。

## 3. 在 Godot 中搭建受限玩家房间

在 Godot 4.8 编辑器新建 2D 场景，根节点用 `RoomSettings` 或 `Node2D`（位置 `(0, 0)`、旋转 `0`、缩放 `(1, 1)`）。可使用 `TileMapLayer`、`StaticBody2D + RectangleShape2D`、`ColorRect`、`Sprite2D`、`Marker2D`、`MapPortal2D`、`EncounterZone2D` 与 `InteractableMarker2D`：

```text
MyPlayerRoom (RoomSettings 或 Node2D)
├── TileLayers (Node2D)
│   ├── ground (TileMapLayer, collision_enabled = false 或 TileSet 无物理层)
│   └── walls  (TileMapLayer, TileSet 物理层 0 为整格矩形碰撞)
├── Solids (Node2D)
│   └── Pillar (StaticBody2D -> CollisionShape2D[RectangleShape2D])
├── Decor (Node2D)
│   └── Banner (Sprite2D, 可选 metadata: resource_id = "my_rp:banner")
├── Entries (Node2D)
│   └── default (Marker2D)
├── Portals (Node2D)
│   ├── ReturnPortal (MapPortal2D -> CollisionShape2D[RectangleShape2D])
│   └── SecretGate   (MapPortal2D + metadata: condition, locked_text)
├── Encounters (Node2D)
│   └── TrialZone    (EncounterZone2D + metadata: clear_flag, condition)
└── Interactables (Node2D)
    ├── KeeperNpc    (InteractableMarker2D: dialogue_id)
    └── RelicChest   (InteractableMarker2D: extra_payload.pickup_item_id ...)
```

- **视觉与碰撞分离**：纯视觉瓦片层不要放碰撞多边形（或设 `collision_enabled = false`）；实心墙体放独立层。禁用 `CollisionShape2D.disabled = true`、`TileMapLayer.collision_enabled = false` 或 `MapPortal2D.enabled = false` 均会在导出重建后如实保留。
- **条件门与遭遇区**：
  - 给 `MapPortal2D` 添加节点元数据 `condition`（`ConditionResource` 或 `ConditionEvaluator` 纯 JSON 字典）和 `locked_text`，重建时会生成独立的 Fail-Closed 原生 `Area2D`，由 `PlayerContentBridge` 实时求值最新世界与任务状态；
  - 给 `EncounterZone2D` 添加可选元数据 `clear_flag`（胜出/饶恕统一结算后原子置位并自动禁用区域）和 `condition`（条件未满不提前消耗 `ONCE_PER_INSTANCE`）。
- **交互点行为与一次性拾取**：
  - `PlayerContentBridge` 按「待补派任务事件 → 前置 `condition` → 一次性拾取 → 对话 → 遭遇 → 普通查看」顺序处理；
  - 同一交互点不得同时配置 `pickup_item_id`、`dialogue_id`、`encounter_id` 任两项（报 `CONFLICTING_INTERACTABLE_BEHAVIORS`）；
  - 一次性拾取通过 `extra_payload` 配置 `pickup_item_id`、`pickup_count`、`pickup_text`、`already_taken_text` 与可选 `pickup_flag`（省略 `pickup_flag` 时自动以当前房间状态键持久防重领），可选配合 `InteractableMarker2D.quest_event_id` 推进任务；
  - `quest_event_id` 必须属于 `<pack_id>:<local>` 或作者开放的 `open_quest_events`，严禁填写四类保留标准前缀（`dialogue_ended:`、`encounter_victory:`、`encounter_spared:`、`encounter_resolved:`）。

## 4. 复用 Step 5B 强类型资源与制作纯表现资源包

### 4.1 `PackProjectResource` 字段结构

- **`Manifest`**：填写 `pack_id`（小写字母开头 2–48 位，避开 `base` / `core` / `engine` / `builtin` / `system`）、`kind`（`datapack` 或 `resourcepack`）、`version`、`engine_compat_min`（无上限时 `engine_compat_max` 留空）、可选 `dependencies` 与 `declared_overrides`。
- **`Rooms (Datapack)`**：在 `room_entries` 登记房间 `id`（`<pack_id>:<local>`）、`scene_path`、`display_name`、`exploration_mode_id`（留空 `""` 表示沿用游戏默认探索模式）、可选 `portal_anchor_id` / `portal_target_entry_id`、`tile_layer_atlases` 与可选 `bgm_resource_id`。
- **`Content (Datapack)`**：挂载可选 `ContentBundleResource`，直接在 Inspector 中编辑 `ItemResource`、`DeclarativeDialogueResource`、`QuestResource`、`EncounterResource` 与授权角色覆写（房间统一放 `room_entries`，不要放进 `content_bundle.maps`）：
  - 在对话/任务/遭遇动作中使用 `ActionCallResource`（`CUSTOM` 分支填写游戏作者在能力快照中公开的动作名与允许参数，例如沙盒的 `sandbox_heal_party` + `{"amount": 8}`）；
  - 在任务 `QuestRuleResource.event_id` 中可监听标准玩法结果事件（`dialogue_ended:<dlg_id>`、`encounter_victory:<enc_id>`、`encounter_spared:<enc_id>`、`encounter_resolved:<enc_id>`）、本包事件、作者共享事件与已声明依赖包事件；
  - 遭遇 `EncounterResource` 的 `battle_mode_id` 留空 `""` 沿用默认玩法，或填写作者开放的具名玩法（如沙盒的 `duel`）；如需自定义战斗音乐，可在遭遇 `metadata["bgm_resource_id"]` 指向已登记的音频资源 ID。

### 4.2 纯表现资源包（`resourcepack`）

游戏可以自定义 `assets/` 中静态 JSON 的内容格式。例如翻译表既可以是 `[{"key":"menu","text":"菜单"}]`，也可以是 `{"menu":"菜单"}`。目录和 ZIP 都保留原始字节。包清单 `pack.json`、资源索引 `resources.json` 和 `data/` 下的引擎定义仍须符合各自结构。空文本可用允许的 `.csv`，`.txt` 不在资源白名单内。

- 贴图支持 **PNG / WebP / JPG**（单图 `<= 4096×4096 px`，单文件 `<= 4 MiB`，单包 `<= 32 MiB`，会话累计解码 RGBA8 上限 `128 MiB`）；音频支持 **OGG / WAV / MP3**（会话累计音频缓冲上限 `64 MiB`）。
- 可用 `PackProjectResource`（`kind = "resourcepack"`）调用 `add_resource_file(resource_id, res_path)` 导出，或手工按标准结构打包为 `.zip`（根目录 `pack.json` + `resources.json` + `assets/...`）：
  - 若覆写游戏作者开放的第一方表现资源槽位（如沙盒的 `base:textures/sandbox_spritesheet`、`base:bgm/village`、`base:bgm/cavern`、`base:bgm/battle`），须同时在 `pack.json.overrides` 声明目标 ID 并在 `resources.json` 映射至 `assets/...`；
  - 替换图集不强制与原图尺寸完全相同，但须覆盖目标节点实际使用的显示区域（静态 `Sprite2D` 须覆盖其 `region_rect.end`，动态切帧对象须覆盖全部已知状态区域，如沙盒雾灯两态共需 `≥ 80×256`、补给箱两态共需 `≥ 160×112`；`TileSetAtlasSource` 由 Godot 原生检查静态与动画全部帧）。单个对象尺寸不足时仅该对象安全回退原生贴图，不影响同一资源包内其他兼容对象、碰撞或正常游玩。

## 5. 无头导出 CLI 与 GDScript API

```bash
# 仅执行完整只读校验（不要求 --output，不生成或修改任何内容包文件）
godot --headless --path . --script res://addons/starweave/packs/internal/export_cli.gd -- \
  --project=res://my_pack.tres \
  --validate-only \
  --snapshot=/path/to/capability_snapshot.json \
  --report=/path/to/validate_report.json

# 导出为目录包（推荐附带游戏作者发布的 --snapshot 提前离线核验）
godot --headless --path . --script res://addons/starweave/packs/internal/export_cli.gd -- \
  --project=res://my_pack.tres \
  --output=/path/to/out_pack_dir \
  --snapshot=/path/to/capability_snapshot.json \
  --report=/path/to/export_report.json

# 导出为 .zip 归档（玩家可直接放入 user://packs）
godot --headless --path . --script res://addons/starweave/packs/internal/export_cli.gd -- \
  --project=res://my_pack.tres \
  --output=/path/to/my_pack.zip \
  --zip \
  --snapshot=/path/to/capability_snapshot.json
```

亦可在 GDScript 中直接调用 `PackExporter.validate_project(project, snapshot)`、`PackExporter.export_pack_to_directory(project, out_dir, snapshot)` 或 `PackExporter.export_pack_to_zip(project, out_zip, snapshot)`（目录与 ZIP 导出均采用同父目录独占临时路径 + 备份回滚替换，并在写入前拦截非内容包目录与符号链接）。退出码 `0` 表示成功，`2` 表示校验失败，诊断 JSON 包含精确 `code`、`room_id` / `scene_path` / `resource_path`、`node_path` 与 `field`。

<a id="quotas-and-diagnostics"></a>

## 6. 容量配额与常见诊断速查

- **当前房间默认配额**（基于 Godot 4.8 正式实测）：`tile_size ∈ [8, 64]`（默认 `16`），最多 `6` 个瓦片层，单房间跨层非空瓦片 `<= 65,536`，坐标 `[-512, 512]`；矩形碰撞 `<= 512`，装饰 `<= 512`，出生点 `<= 64`，出口 `<= 64`，遭遇区域 `<= 64`，交互点 `<= 128`。
- **首版受限场景边界**：不支持玩家脚本、Shader/Material、完整 `TileSet` 序列化、非正交网格、动画/翻转/旋转瓦片、斜面/多边形瓦片碰撞、`one_way_collision`、瓦片导航网格、非 `(1, 1)` 碰撞/瓦片缩放与图层偏移。

| 错误码 | 常见原因与修正方式 |
| --- | --- |
| `MISSING_MANIFEST` / `INVALID_ZIP_ARCHIVE` | `.zip` 根目录缺少 `pack.json`（常见原因：多打包了一层外层文件夹）或归档损坏；请从包根目录直接压缩。 |
| `MISSING_ORDERED_PACK` / `INVALID_PACK_ORDER_*` | `pack_order.json` 语法错误或引用了已删除的文件；修正 `enabled` 列表，或删除 `pack_order.json` 恢复自动发现。 |
| `MISSING_OR_OUT_OF_ORDER_DEPENDENCY` | 缺少前置依赖包，或前置包排在了当前包后面；安装缺失依赖并在 `pack_order.json` 中将其移到当前包之前。 |
| `DUPLICATE_PACK_ID` | 两个文件/目录声明了相同的 `pack_id`；只保留一份，或在 `pack_order.json` 中仅启用一份。 |
| `OVERRIDE_NOT_ALLOWED` / `RESOURCE_OVERRIDE_NOT_ALLOWED` / `UNDECLARED_OVERRIDE` | 覆写了游戏未开放的目标，或漏写了 `pack.json.overrides` 声明。 |
| `UNSUPPORTED_TILE_LAYER_OFFSET` / `UNSUPPORTED_TRANSFORM` / `MIXED_TILE_LAYER_COLLISION` | 将瓦片层偏移归零、缩放保持 `(1, 1)`、旋转为 `0`，并将视觉层与碰撞层拆分。 |
| `INVALID_PORTAL_TARGET_MAP` / `INVALID_PORTAL_TARGET_ENTRY` | 出口目标地图未注册实际场景，或目标房间 `Entries/` 中不存在该 `Marker2D` 名称。 |
| `CLOSED_PORTAL_ANCHOR` / `UNAUTHORIZED_*` / `CONFLICTING_DEFAULT_CAPABILITY` | 使用了游戏未开放的门锚点、玩法、动作或写入目标；核对游戏作者发布的能力快照。 |
| `RESERVED_QUEST_EVENT` / `CONFLICTING_INTERACTABLE_BEHAVIORS` | 普通交互点不得伪造标准结果事件前缀，且不得在同一节点同时填拾取、对话与遭遇中多项。 |
| `ENCOUNTER_REWARD_LIMIT_EXCEEDED` | 单场玩家遭遇总经验或金币超出游戏作者设定的 `max_player_encounter_exp` / `max_player_encounter_gold`。 |

> 下一步：立即照着清单动手做一遍？见[端到端演练：双房间扩展区与配套资源包](walkthrough.md)。
