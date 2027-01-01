# 端到端演练：用工作台制作双房间扩展区与配套资源包

本演练给出可按步骤独立复现的完整创作清单，目标是制作一个挂载到官方沙盒雾灯村北门的双房间玩法包（`grove`）与一套配套外观/音乐资源包（`grove_rp`），全程在 **Godot 4.8 Standard** 原生编辑器与工作台中完成，**无需手写 JSON，也无需修改官方沙盒任何源码**。

## 第 0 步：获取或生成能力快照

- **普通玩家创作者**：直接向目标游戏作者获取随游戏发布的 `capability_snapshot.json`（若暂时没有，也可跳过导入并在「无快照模式」下编辑，导出前在二次确认框点「仍要导出」，最终由游戏启动时权威核验）。
- **游戏开发者 / 本地使用本仓官方沙盒复现时**：官方沙盒本身不强制附带静态快照文件；在包含本仓代码的 Godot 工程中新建临时脚本（例如 `export_sandbox_snapshot.gd`）。首次打开仓库先运行 `godot --headless --import`，然后在仓库根目录运行 `godot --headless --path . --script export_sandbox_snapshot.gd`，即可直接基于 [`samples/sandbox/main.gd`](../../../samples/sandbox/main.gd) 的真实开放清单与 `ActionCatalog` 生成快照。将输出中 `SNAPSHOT_SAVED=` 后的文件交给创作者。

```gdscript
extends SceneTree

func _init() -> void:
	var SandboxMain := load("res://samples/sandbox/main.gd")
	var m: PackCapabilityManifest = SandboxMain.call("_build_default_capability_manifest")
	var cat := ActionCatalog.new()
	cat.register_builtin_actions()
	var heal: Dictionary = SandboxMain.call("_build_heal_party_action_entry")
	cat.register_action(String(heal["name"]), heal["schema"], heal["handler"])
	var f := FileAccess.open("user://sandbox_capability_snapshot.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(m.export_creator_snapshot("0.1.0", cat), "\t"))
	f.close()
	print("SNAPSHOT_SAVED=", ProjectSettings.globalize_path("user://sandbox_capability_snapshot.json"))
	quit(0)
```

> 自定义游戏工程同理（详见[游戏作者接入指南第 2 节](game-integration.md#creator-snapshot)）：由游戏开发者在发布时把导出的 `capability_snapshot.json` 一并提供给创作者，普通创作者只需在工作台导入即可。

## 第 1 步：导入快照并新建玩法数据包工程与内容束

1. 新建空白 Godot 4.8 Standard 工程，将插件目录 `addons/starweave/` 原样复制进去，在「项目设置 → 插件」中启用 `Starweave` 插件，打开右侧 **「内容包工作台」** Dock。
2. 在顶栏 **能力快照** 处点 **「导入」**，选中 `sandbox_capability_snapshot.json`。确认状态横幅显示「已载入能力快照」和「动作参数定义完整」，并可在 **「内容与能力 → 能力快照速查」** 中看到开放门锚点 `village_north_gate`、自定义动作 `sandbox_heal_party(amount:int*)`、开放战斗玩法 `duel` 与 4 项开放表现资源槽位。
3. 在顶栏 **包工程** 处点 **「新建」**：
   - 包类别选 **`数据包 (datapack)`**；
   - 包 ID 填 `grove`，显示名称填 `星林扩展区`，保存路径填 `res://packs/grove/pack.tres`，确认创建。
4. 切至 **「内容与能力」** 页签，点击内容束栏的 **「+新建并挂载」** 生成并绑定 `res://packs/grove/content_bundle.tres`（支持 `Ctrl+Z` 撤销挂载）。

## 第 2 步：创建并配置四类 5B 内容资源

在 **「内容与能力」** 页签中，依次切换类别下拉框并点击 **「+新建模板」**，创建下列 4 份资源并在右侧 Godot 原生 **Inspector** 中补齐关键字段：

1. **钥匙物品 `grove:sanctum_key`**（类别选 `物品 (ItemResource)`，ID 填 `grove:sanctum_key`，显示名称填 `圣殿钥匙`，路径 `res://packs/grove/content/items/sanctum_key.tres`）：
   - `category` 改为 `"key"`（默认 `"consumable"`）；
   - `description` 填 `"开启星林内殿石门的古老钥匙。"`；
   - `usable_in_battle` 保持 `false`。
2. **守林人对话 `grove:keeper_talk`**（类别选 `对话 (DeclarativeDialogue)`，ID 填 `grove:keeper_talk`，显示名称填 `守林人`，路径 `res://packs/grove/content/dialogues/keeper_talk.tres`）：
   - 展开 `nodes` → `nodes[0]`（模板已建好 `node_id = "start"`、`node_kind = LINE`、`next_node_id = "END"`）：
     - `speaker` 填 `"守林人"`；
     - `text` 填 `"欢迎来到星林外厅！我先为你恢复体力，拿到宝箱里的圣殿钥匙后即可进入内殿接受试炼。"`；
   - 展开 `nodes[0]` → **`actions`**，点 **「添加元素」** 并新建一个内嵌 **`ActionCallResource`**：
     - 点开该 `ActionCallResource`，将 `kind` 设为 `CUSTOM`（或直接点检查器底部的 **「切换为自定义动作 (CUSTOM)」** 按钮）；
     - 在原生检查器底部的 **「内容包动作调用辅助」**（或 Dock 同源助手）中：自定义动作下拉选 **`sandbox_heal_party [可辅助]`**，`amount (int*)` 输入框填 **`8`**，点击 **「应用动作与参数」**（一步写入并支持 `Ctrl+Z` 撤销）。
     - 若希望限制为仅治疗一次，可额外添加一个 `BRANCH` 节点并配合 `SET_FLAG`（如 `grove:healed_once`）分流。
3. **试炼任务 `grove:grove_trial`**（类别选 `任务 (QuestResource)`，ID 填 `grove:grove_trial`，显示名称填 `星林试炼`，路径 `res://packs/grove/content/quests/grove_trial.tres`）：
   - `initial_stage` 保持 `"not_started"`；
   - `stages` 改为 4 个阶段：`["not_started", "seeking_key", "ready_trial", "cleared"]`；
   - 将 `rules` 数组设为 6 项，逐项新建或编辑独立的 `QuestRuleResource`。按下表填写，所有规则的 `actions` 留空，只有第 0 项需要新建条件。同一事件先匹配表中靠前的规则。保留第 0、1 项顺序，才能区分首次对话时是否已经有钥匙。

| 顺序 | `rule_id` | `from_stage` | `event_id` | `condition` | `to_stage` | 用途说明 |
| --- | --- | --- | --- | --- | --- | --- |
| 0 | `talk_with_key` | `not_started` | `dialogue_ended:grove:keeper_talk` | `ConditionResource`（`Kind = ITEM_AT_LEAST`，`item_id = "grove:sanctum_key"`，`min_count = 1`） | `ready_trial` | 持有钥匙时首次对话直接准备试炼 |
| 1 | `talk_no_key` | `not_started` | `dialogue_ended:grove:keeper_talk` | `<空>` | `seeking_key` | 未持钥匙时首次对话进入寻钥阶段 |
| 2 | `key_from_start` | `not_started` | `grove:key_found` | `<空>` | `ready_trial` | 未对话先开箱获钥，直接进入准备试炼 |
| 3 | `key_from_seeking` | `seeking_key` | `grove:key_found` | `<空>` | `ready_trial` | 已接任务后开箱获钥，推进至准备试炼 |
| 4 | `trial_victory` | `ready_trial` | `encounter_victory:grove:stone_sentinel` | `<空>` | `cleared` | 击败石像守卫完成试炼 |
| 5 | `trial_spared` | `ready_trial` | `encounter_spared:grove:stone_sentinel` | `<空>` | `cleared` | 饶恕石像守卫同样完成试炼 |

4. **守卫遭遇 `grove:stone_sentinel`**（类别选 `遭遇 (EncounterResource)`，ID 填 `grove:stone_sentinel`，显示名称填 `石像守卫`，路径 `res://packs/grove/content/encounters/stone_sentinel.tres`）：
   - `battle_mode_id` 改为 **`duel`**（快照开放的最小对决玩法；若留空则沿用沙盒默认弹幕战斗）；
   - 展开 `enemies[0]`（模板已建好首个敌人）：设 `id = "stone_sentinel"`、`display_name = "石像守卫"`、`max_hp = 12`、`initial_hp = -1`、`atk = 3`、`def = 0`、`exp_reward = 15`、`gold_reward = 10`、`can_spare = true`、`spare_threshold = 1`。

## 第 3 步：搭建双房间、瓦片映射、BGM 与地图对象配置

切至 **「房间与瓦片」** 页签，分别创建并配置两张房间：

1. **外厅 `grove:outer_hall`（`res://packs/grove/rooms/outer_hall.tscn`）**：
   - 点 **「+新建房间」**，房间 ID 填 `grove:outer_hall`，显示名称填 `星林外厅`，场景路径填 `res://packs/grove/rooms/outer_hall.tscn`。
   - 房间表单中：
     - **宿主门锚点** 选 **`village_north_gate`**，锚点目标入口保持 `default`，锚点标签填 `星林北门`；
     - **房间 BGM** 下拉选自定义并填 **`grove_rp:bgm/outer`**；
     - 点击 **「应用房间配置」**，确认当前已打开 `outer_hall.tscn` 后点击 **「+添加返回原地图出口」**（自动生成指向 `base:village` / `default` 的 `ReturnToHostPortal`，建议将其拖至出生点附近且勿与出生点重叠，例如 `(96, 232)`）。
   - **绘制瓦片与设置图集映射**：
     - 确认出生点 `Entries/default` 在像素位置 `(96, 144)`。依次点 **「+视觉瓦片层」**（生成 `GroundLayer`）与 **「+碰撞瓦片层」**（生成 `WallsLayer`）。用 Godot 原生笔刷按**格坐标**绘制。地面用图块 `(0, 0)` 填满 x 为 2 至 23、y 为 2 至 15 的矩形。墙层用图块 `(1, 0)` 只画上下两排（y 为 2 和 15）。这样出生点、出口和交互点之间留有通道。
     - 在 **「瓦片图层与图集映射（tile_layer_atlases）」** 点 **「刷新图层」**，选中 `GroundLayer`，在房间映射图集填入 **`grove_rp:tiles/grove_atlas`** 并点击 **「设置房间图层映射」**（确认图层详情显示生效来源为 `房间映射`）。
   - **放置并配置 NPC、一次性钥匙宝箱与钥匙条件门**：
     - 点 **「+NPC交互」** 生成 `NpcInteractable`（如移至 `(160, 144)`）；选中该节点后切至 **「内容与能力 → 选中地图对象快捷关联」**，NPC 对话 ID 选 `grove:keeper_talk`，点 **「应用到 NPC dialogue_id」**。
     - 点 **「+宝箱预设」** 生成 `PickupChest`（如移至 `(224, 144)`）；选中该节点后在 **「内容与能力 → 选中地图对象快捷关联」**，宝箱物品 ID 选 `grove:sanctum_key`，点 **「应用到宝箱 pickup_item_id」**（自动保留预设的 `pickup_count = 1`、`pickup_flag` 与拾取文案）；**随后在原生 Inspector 中将该节点的 `quest_event_id` 设为 `"grove:key_found"`**（切勿填写 `dialogue_ended:` 等保留前缀），在 `extra_payload` 中设置 `pickup_flag = "grove:opened_sanctum_chest"`、`pickup_text = "打开宝箱获得了圣殿钥匙！"`、`already_taken_text = "宝箱已经空了。"`。
     - 点 **「+条件门预设」** 生成 `ConditionalGate`（如移至 `(320, 144)`）。先设置开门条件，等内殿建好再选目标房间。
     - **把旗标门改成钥匙门**：选中 `ConditionalGate`，展开 Inspector 的 **Metadata → condition**。预设只判断 `grove:gate_unlocked`，关联宝箱不会替你改条件。在字典中删除 `flag` 和 `value`，把 `type` 的字符串值改为 `item_at_least`。再添加两个字符串键，`item` 的值选 String 并填 `grove:sanctum_key`，`count` 的值选 int 并填 `1`。将同级元数据 `locked_text` 改成「石门紧锁，需要圣殿钥匙才能进入内殿。」保存外厅场景。
2. **内殿 `grove:inner_sanctum`（`res://packs/grove/rooms/inner_sanctum.tscn`）**：
   - 点 **「+新建房间」**，房间 ID 填 `grove:inner_sanctum`，显示名称填 `星林内殿`，路径 `res://packs/grove/rooms/inner_sanctum.tscn`（`Entries/default` 保持默认 `(96, 144)`）。
   - 点 **「+普通出口」**（移至 `(48, 144)`），选中后在 **「内容与能力 → 选中地图对象快捷关联」** 将目标地图设为 `grove:outer_hall`、目标出生点选实测发现的 `default`，点 **「应用到地图出口」**。
   - 点 **「+遭遇区域」** 生成 `EncounterZone`（如移至 `(224, 144)`），选中后在 **「内容与能力 → 选中地图对象快捷关联」** 选遭遇 ID **`grove:stone_sentinel`**、战斗玩法覆写选 **`duel`**（或留空沿用遭遇自身配置），点 **「应用到遭遇区域」**；在 Inspector 的 **Metadata** 核对或设置 `clear_flag = "grove:cleared_stone_sentinel"`。
   - 保存内殿场景。回到「房间与瓦片」，打开外厅，选中 `ConditionalGate`。在「内容与能力 → 选中地图对象快捷关联」把目标地图设为 `grove:inner_sanctum`，目标出生点选 `default`，点击「应用到地图出口」，再次保存外厅。
   - 触碰 `EncounterZone` 进入 `duel` 战斗后，若玩家击败或饶恕敌人，`BattleSettlementPolicy` 会原子提交经验（`+15`）、金币（`+10`）并自动将 `clear_flag` 置为 `true`（禁用该遭遇区域防止重复触发），同时 `PlayerContentBridge` 派发 `encounter_victory:grove:stone_sentinel` 或 `encounter_spared:grove:stone_sentinel` 推动任务进入 `cleared`；若逃跑、战败或取消则绝不置位也不推进任务。

## 第 4 步：准备配套素材、导出数据包并制作配套资源包

1. **导出玩法数据包 `01_grove_pack.zip`**：
   - 切至 **「检查与导出」**，先点 **「完整检查」** 并在弹窗确认保存全部关联场景与 `.tres`（应为 0 错误）；
   - 格式选 **`ZIP 包`**，输出路径填 `<导出目录>/01_grove_pack.zip`，点击 **「导出内容包」** 生成玩法包。
2. **准备资源包素材（规格要求）**：
   - **瓦片图集 PNG**（如 `res://packs/grove_rp/assets/grove_atlas.png`）：RGBA8 PNG（或 WebP/JPG），尺寸须为 `tile_size`（`16 px`）的倍数且覆盖在 `GroundLayer` 中实际绘制的图块坐标（本例用 `32×16 px`，左侧 16×16 格填上容易辨认的颜色，单图不超过 `4096×4096 px`、`<= 4 MiB`）；
   - **BGM 音频**（如 `res://packs/grove_rp/assets/outer_bgm.wav` 与 `village_alt.wav`）：准备两段容易听出区别的 WAV 音频，默认加载器也支持 OGG 和 MP3（单文件 `<= 4 MiB`）。
3. **新建并导出配套资源包 `02_grove_rp.zip`**：
   - 顶栏点 **「新建」**，包类别选 **`资源包 (resourcepack)`**，包 ID 填 `grove_rp`，显示名称填 `星林外观与音乐包`，保存路径 `res://packs/grove_rp/pack.tres`。
   - 切至 **「静态资源」** 页签，依次添加三条映射：
     1. 资源 ID `grove_rp:tiles/grove_atlas` → 选 `grove_atlas.png` → 点 **「添加 / 更新资源映射」**；
     2. 资源 ID `grove_rp:bgm/outer` → 选 `outer_bgm.wav` → 点 **「添加 / 更新资源映射」**；
     3. 目标槽位选 **`base:bgm/village`** → 选 `village_alt.wav` → 确认勾选 **「覆盖外部开放槽位时，自动将其加入 `declared_overrides`」** → 点 **「添加 / 更新资源映射」**。
   - 切至 **「检查与导出」**，选择 `ZIP 包` 导出为 `<导出目录>/02_grove_rp.zip`。

## 第 5 步：安装进官方沙盒并逐项验证

将 `01_grove_pack.zip` 与 `02_grove_rp.zip` 复制到官方沙盒的 `user://packs`（或启动时传入 `-- --packs-dir=<目录>`），启动官方沙盒并按以下清单逐项核验：

| 验证项 | 预期表现 |
| --- | --- |
| **1. 第一方 BGM 覆写** | 进入雾灯村（`base:village`）后，背景音乐实际切换为 `village_alt.wav`（`AudioService` 保持曲目 ID `village`）。 |
| **2. 受伤后 NPC 真实回血** | 在矿洞或战斗中受击掉血（例如 HP `24 → 12`）后返回雾灯村，从北门 `village_north_gate` 进入 `grove:outer_hall`，与守林人交谈后调用 `sandbox_heal_party(amount=8)`，HP 实际回升（`12 → 20`），任务推进至 `seeking_key`。 |
| **3. 玩家房自定义图集/碰撞/BGM** | `grove:outer_hall` 地面显示 `grove_atlas.png`、墙体阻挡角色穿行、BGM 切换为 `outer_bgm.wav`。 |
| **4. 钥匙条件门阻拦与放行** | 未开箱前触碰 `ConditionalGate` 被拦截并弹出 `locked_text`，仍留在 `grove:outer_hall`；打开宝箱获得 1 把 `grove:sanctum_key`（任务推进至 `ready_trial`），**再次交互宝箱**弹出 `already_taken_text` 且钥匙数量仍为 1；随后触碰 `ConditionalGate` 顺利进入 `grove:inner_sanctum`。 |
| **5. `duel` 战斗结算与任务完成** | 触碰 `EncounterZone` 启动对决战斗并击败或饶恕石像守卫：结算经验 `+15`、金币 `+10`、置位 `grove:cleared_stone_sentinel`、任务推进至 `cleared`，自动返回内殿且再次经过该区域不再重开战斗。 |
| **6. 跨进程存读档与资源包回退** | 返回雾灯村或当前房间手动存档、退出并重启沙盒读档，核对位置、队伍 HP、金币/经验、钥匙与任务 `cleared` 完整保留；随后移走 `02_grove_rp.zip` 仅保留 `01_grove_pack.zip` 重启并读档，存档正常加载无阻断，村庄音乐恢复原生曲目、外厅地面回退为纯色瓦片且碰撞与玩法进度完好无损。 |

> 排查导出或加载报错请查阅[工作台指南第 6 节：容量配额与常见诊断速查](workbench-guide.md#quotas-and-diagnostics)。
