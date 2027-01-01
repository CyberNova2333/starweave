# 领域状态、剧本、玩家包与存档

L1 领域层（`addons/starweave/engine/core/`）完全独立于 Godot 场景树与空间维度，可在无头环境或纯单元测试中直接运行。

## 1. 世界状态与跨周目档案

- **`WorldState`**：保存单个存档槽位的队伍成员（`CharacterRecord`）、背包物品、剧情旗标、房间持久化键值、当前位置（`LocationRecord`）与游戏自定义扩展段（`custom_sections`）。
  - 所有对外修改动作会发出对应 Godot 信号（`inventory_changed`、`flag_changed`、`room_state_changed`、`party_changed`、`location_changed`、`custom_section_changed`）。
  - 支持 `clone_state()` 克隆独立暂存副本、`commit_from_staging(staging)` 一次性原子提交，以及 `reset()` 将当前实例就地恢复至初始空状态（保持对象引用有效，不触碰 `MetaProfile`、活动地图或磁盘存档）。
  - **同一进程重新开始新游戏**：在调用 `world_state.reset()` 后，同时调用既有 `quest_runner.import_state({})` 并检查返回值以恢复全部已登记任务的初始阶段与访问记录（不要重复调用 `load_from_registry()`），即可在不触碰 `MetaProfile` 与磁盘存档的前提下完成同进程开新档。
- **`MetaProfile`**：保存与单槽进度分离的跨周目数据（如通关次数、全局解锁旗标、跨周目扩展段），与单槽 `WorldState` 分文件存储。

<a id="action-quest-engine"></a>

## 2. 动作白名单、条件求值与任务状态机

- **`ActionCatalog`**：维护受控领域动作白名单。调用 `register_builtin_actions()` 注册内置动作（`set_flag`、`clear_flag`、`add_item`、`remove_item`、`set_room_value`），也可用 `register_action(action_name, param_schema, handler)` 公布带参数 Schema 校验的游戏自定义动作。所有玩家数据包任务与声明式对话只能调用已公布的白名单动作。
- **`ConditionEvaluator`**：对结构化条件字典进行纯只读求值，支持 `all`、`any`、`not` 逻辑组合及 `flag_exists`、`flag_equals`、`item_at_least`、`quest_stage_is`、`room_value_equals` 等原子谓词。
- **`QuestRunner`**：事件驱动的有限状态机。调用 `load_from_registry(registry)` 载入任务定义后，经 `dispatch_event(event_id)` 在隔离 `staging` 副本上完成规则匹配、动作执行与阶段推进，任一步失败整步丢弃、零脏信号泄露。
  - 需在其他模块读取当前任务阶段时，调用 `quests.get_stages_snapshot()` 获取 Godot 原生只读快照字典（`is_read_only() == true`），无需导出完整存档。

## 3. 声明式 JSON 对话（`DeclarativeDialogueDriver`）

在不安装第三方对话插件时，`DialogueService` 默认内置 L1 `DeclarativeDialogueDriver`，直接从 `ContentRegistry` 的 `"dialogues"` 集合读取声明式对话数据：

```json
{
  "id": "base:guard",
  "nodes": {
    "start": {
      "speaker": "守卫",
      "text": "出示通行证。",
      "tags": ["npc", "gate"],
      "choices": [
        {
          "text": "出示通行证",
          "next": "granted",
          "condition": {
            "all": [
              { "type": "item_at_least", "item": "base:pass", "count": 1 },
              { "type": "quest_stage_is", "quest": "base:gate_quest", "stage": "permitted" }
            ]
          },
          "actions": [
            { "action": "remove_item", "params": { "item": "base:pass", "count": 1 } },
            { "action": "set_flag", "params": { "flag": "gate_open", "value": true } }
          ]
        },
        {
          "text": "隐藏暗号",
          "next": "END",
          "condition": { "type": "flag_exists", "flag": "secret_code" },
          "hide_if_disabled": true
        },
        { "text": "离开", "next": "END" }
      ]
    },
    "granted": {
      "speaker": "守卫",
      "text": "放行！",
      "next": "END"
    }
  }
}
```

- **界面视图隔离**：驱动返回纯数据 `DialogueLineView`（含 `line_id`、`speaker`、`text`、`tags`、`choices`、`next_id`、`metadata`），选项中仅包含展示所需的 `index`、`text`、`enabled`、`next_id`，绝不向 UI 暴露私有 `actions` 载荷。
- **自动分支与防死循环**：支持 `"type": "branch"` 无台词条件跳转节点，内部设置最大连续跳转上限防止环路死锁；字段类型或条件结构非法时严格 Fail-Closed 拒绝。

## 4. 玩家内容包加载与覆写规则（`PackLoader`）

`PackLoader` 同时支持开发期目录直读与分发期标准 `.zip` 只读归档（严禁 `.pck` 外部可执行代码装载）：

- 每个包根目录须含 `pack.json`，声明必填字段 `schema_version`（当前为 `1`）、`id`、`kind`（`datapack` 或 `resourcepack`）、`version`、`engine_compat`（`{"min": "...", "max": "..."}`），以及可选的 `dependencies` 与 `overrides`。
- 包默认只能在自身命名空间（`<pack_id>:`）下新增条目；仅游戏作者在基础内容中明确开放的目标允许被覆写，同一目标按玩家排序由后者覆盖前者。
- 严格拒绝路径穿越、超限解压膨胀、脚本扩展名以及任何代码写边字段（`hooks`、`intercepts`、`isolateProvides`、`invokes`）。
- 如需在 Godot 中制作并导出玩家纯数据房间包、配置开放门锚点及运行期接入，见[制作与接入玩家纯数据房间包](player-packs.md)。

## 5. 存档、迁移与原档保护（`SaveRepository`）

`SaveRepository` 基于 UTF-8 JSON 信封与规范化载荷 SHA-256 防损校验读写槽位存档与跨周目档案：

- **无副作用槽位存在性查询**：调用 `SaveRepository.has_slot(slot_id, backend_id)` 可在不加载存档、不修改 `WorldState` 或 `QuestRunner` 的前提下检测槽位是否存在（适合标题画面决定是否高亮「读取存档」按钮）；请注意 `has_slot()` 仅表示底层槽位存在，不等价于存档未损坏或当前数据包组合可直接读档，实际读取仍须检查 `load_slot()` 返回的 `SaveOperationResult`。
- **备份与原子替换**：默认本地存储 `LocalFileSaveStorage` 写入前保留 `.bak` 单代备份并经 `.tmp` 原子替换主档。
- **版本迁移（`SaveMigrator`）**：通过独立的 `SaveMigrator` 公开类调用 `register_step(from_version, to_version, handler)` 登记单步迁移函数（并可用 `register_section_migrator` / `register_pack_rule` 登记自定义段迁移与数据包兼容规则），随后将 `migrator` 传入 `SaveRepository.load_slot(..., migrator)` 或 `load_meta_profile(..., migrator)`；读档遇到旧版本自动按链迁移，遇到高于当前引擎的未来版本明确拒绝。
- **原档保护与数据包兼容**：当主档损坏、截断或生效 `datapack` 组合不兼容且无对应迁移规则时，读档返回结构化失败信息与备份可用标记，绝不自动覆盖原存档；仅增删 `resourcepack` 表现包不会阻止读档。
- **可替换存储后端**：存储读写经由 L0 跨语言契约 `SaveStorageContract` 接入，可通过 `ImplementationSet` 替换为内存测试后端或未来的原生/云端存储实现。

下一步建议阅读：[原生服务与可选第三方适配器](services-and-adapters.md)。
