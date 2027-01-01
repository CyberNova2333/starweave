# 玩家内容包总览

本专题面向三类角色，说明如何在基于 **Godot 4.8 Standard** 与 `addons/starweave/` 构建的 RPG 游戏中**安装使用**、**接入开放**与**制作导出**玩家纯数据内容包（`datapack` 玩法数据包与 `resourcepack` 纯表现资源包）。

## 按你的身份直接阅读

| 你的角色 | 要解决什么问题 | 对应指南 |
| --- | --- | --- |
| **普通玩家** | 找到 `user://packs` 安装目录、编写 `pack_order.json` 排序、使用纯第一方只读安全模式、在缺包或改序时恢复旧存档 | [给普通玩家：安装、排序、安全模式与存档恢复](packs/install-and-play.md) |
| **游戏作者** | 用 `PackCapabilityManifest` 声明开放能力、导出创作者能力快照、接入 `PackPathResolver` / `PackRoomRuntime` / `PlayerContentBridge` / `PackPresentationHelper` 与主线保护 | [给游戏作者：能力开放与标准接入](packs/game-integration.md) |
| **内容创作者（参考手册）** | 使用 Godot 4.8 原生工作台四页签、检查器动作参数助手、保存与禁用恢复保护、搭建受限房间、制作资源包、使用 CLI 导出与排障速查 | [给创作者：Godot 原生工作台、资源包与 CLI 指南](packs/workbench-guide.md) |
| **内容创作者（动手演练）** | 零手写 JSON 从空白工程制作「星林双房间扩展区 + 配套外观/音乐资源包」，导出并装入官方沙盒逐项验证 | [端到端演练：双房间扩展区与配套资源包](packs/walkthrough.md) |

## 两类玩家内容包的区别

| 类别 | 包含什么 | 能否携带脚本 / `.pck` | 增删或改序对旧存档的影响 |
| --- | --- | --- | --- |
| **玩法数据包（`datapack`）** | 受限纯 JSON 房间、Step 5B 强类型编译后的物品/对话/任务/遭遇数据、门锚点挂载与经作者开放的覆写 | 严禁（仅纯数据） | 变更需重启生效；移除或调序若无兼容/迁移规则，会完整保护原档并提示所需包组合与顺序 |
| **表现资源包（`resourcepack`）** | 贴图（PNG/WebP/JPG）、音频（OGG/WAV/MP3）、静态字体/翻译/JSON 资产及经作者开放的表现槽位覆写 | 严禁（仅静态表现字节） | 变更需重启生效；增删或更换**绝不阻断旧存档读取**，移除后安全回退游戏原生画面与音乐 |

<a id="pack-workbench"></a>

## Godot 4.8 原生内容包工作台

启用唯一插件 `addons/starweave/` 后，Godot 4.8 Standard 编辑器右侧栏即会自动挂载原生可折叠的 **「内容包工作台」** Dock（亦可经 `项目 → 工具 → 内容包工作台` 显隐），并在检查器内为当前包 `ActionCallResource` 自动提供同源参数辅助。

- 完整功能说明、保存与禁用插件恢复保护机制、受限房间结构、无头导出 CLI 及错误码速查见[给创作者：Godot 原生工作台、资源包与 CLI 指南](packs/workbench-guide.md)。
- 希望照着清单从零做出可运行的双房间扩展区与配套资源包，请直接打开[端到端演练：双房间扩展区与配套资源包](packs/walkthrough.md)。

## 当前已交付能力与首版边界

- **已正式交付**：受限玩家房间与 5B 强类型数据纯 JSON 校验/导出（`PackExporter` 与无头 CLI）、目录发现与排序解析（`PackPathResolver`）、运行期权威核验与存档恢复提示（`PackRoomRuntime`）、可选通用玩法桥接（`PlayerContentBridge`）、可选表现资源替换与回退（`PackPresentationHelper`）、官方沙盒完整接入示例（[`samples/sandbox/main.gd`](../../samples/sandbox/main.gd)），以及 Godot 4.8 原生编辑器工作台 Dock 四页签与轻量动作参数检查器助手。
- **首版有意不提供（留待远期）**：独立图形化模组管理器、运行中热装卸、在线商店/自动更新，以及携带可执行代码的玩家 `plugin` / `mod` 运行环境。
