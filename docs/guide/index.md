---
layout: home

hero:
  name: Starweave
  text: 星织 · 模块化 RPG 引擎底座
  tagline: 面向 Godot 4.8 Standard 的标准插件包。游戏自己掌握主场景、切场与节奏，内置模块直接使用 Godot 原生机制，首版完整覆盖 2D 像素探索、弹幕回合战斗、默认可复用 UI 与玩家纯数据内容包。
  image:
    src: /brand/logo.png
    alt: Starweave · 星织，蓝色方框与青色菱框交织，中央是一颗四角星
  actions:
    - theme: brand
      text: 五分钟快速开始
      link: /getting-started
    - theme: alt
      text: 在线试玩
      link: https://starweave.cbnv.me/
    - theme: alt
      text: 沙盒试玩导览
      link: /sandbox-tour
    - theme: alt
      text: 制作第一方内容
      link: /authoring
    - theme: alt
      text: 玩家内容包指南
      link: /player-packs

features:
  - title: 游戏掌控流程，一挂即用
    details: 常驻主场景挂入 addons/starweave/runtime/game_runtime.tscn 即可装配 L0–L3 默认能力；无强制 Autoload、无全局服务表，也可随时按需手工接线。
  - title: 按地图换探索，按遭遇换战斗
    details: 启动时一次性锁定七处扩展点，允许同款游戏在俯视村庄与横版洞穴、实时弹幕回合与最小对决之间无缝切换，共享同一份角色、背包、任务与存档。
  - title: Godot 原生创作与默认 UI
    details: 用强类型 Resource 与场景组件直接在 Inspector 和 2D 视口制作内容；可选挂载零外部素材的默认对话框、暂停存读档菜单、战斗界面与多点虚拟触控。
  - title: 玩家纯数据内容包与原生工作台
    details: 玩家在作者开放的能力边界内使用 Godot 原生工作台制作房间、任务、遭遇与表现资源包，导出纯 JSON 与白名单静态资源，支持只读安全模式与防损存档恢复。
---

> 不想先安装引擎？打开 [在线试玩（中性沙盒网页版）](https://starweave.cbnv.me/) 即可在浏览器直接体验；对应源码与许可可在试玩站的「源码与许可」子页查看。

## 五分钟跑通中性示例沙盒

只需安装 **Godot 4.8 Standard**（日常创作与试玩无需 Rust、.NET 或 Node.js），即可在本地直接打开工程运行内置中性沙盒「雾灯村与回声矿洞」：

```bash
# 首次检出或清除 .godot/ 缓存后，先导入项目
godot --headless --path . --import

# 启动沙盒（也可在编辑器导入后按 F5）
godot --path . res://samples/sandbox/main.tscn
```

如果你要把引擎底座接入自己的空白 Godot 4.8 工程，直接将 `addons/starweave/` 复制到目标工程的 `res://addons/starweave/` 并完成导入即可运行默认入口和制作第一间房间（仅使用编辑器「内容包工作台」时才需要在「项目设置 → 插件」中启用），详见[快速开始与第一间可探索房间](getting-started.md#first-room)与[中性沙盒试玩导览](sandbox-tour.md)。

## 按你的角色选择阅读路径

| 你的角色或目标 | 推荐文档 |
| --- | --- |
| 刚拿到插件包，想从空白工程做出第一间可移动房间或装配默认入口 | [快速开始与默认入口装配](getting-started.md) · [第一间可探索房间](getting-started.md#first-room) |
| 先试玩内置中性沙盒，了解俯视/横版探索、双战斗与键盘/触控键位 | [中性沙盒试玩导览](sandbox-tour.md) |
| 用 Godot Inspector 和 2D 视口制作物品、角色、对话、任务、遭遇与房间 | [第一方原生内容创作](authoring.md) |
| 在村庄和洞穴中串联两种探索与两种战斗，处理返回、战败和异常恢复 | [从房间进入战斗，再回到原地](gameplay-flow.md) |
| 挂载零素材可选默认对话框、暂停存读档菜单、战斗界面与跨平台虚拟触控 | [可选默认 UI 与跨平台输入](default-ui-and-input.md) |
| 编写剧情旗标、任务状态机、声明式对话、内容包合并与防损存读档 | [领域状态、剧本、玩家包与存档](domain-and-saves.md) |
| 接入焦点栈、输入、音频、切场、相机、对话及可选第三方插件适配器 | [原生服务与可选第三方适配器](services-and-adapters.md) |
| 查阅七处扩展点、跨语言 `SaveStorageContract` 与 L0–L4 全部公开接口 | [扩展点与公开 API 速查](extension-reference.md) |
| 安装、接入、制作或导出玩家纯数据内容包与表现资源包 | [玩家内容包总览](player-packs.md) · [安装与恢复](packs/install-and-play.md) · [游戏接入](packs/game-integration.md) · [原生工作台](packs/workbench-guide.md) · [端到端演练](packs/walkthrough.md) |
| 排查常见问题、了解设计取舍与首版明确边界 | [常见问题与首版边界](faq.md) |

## 本指南覆盖的公开接口

- **L4 官方默认装配入口**：`GameRuntime`、`RuntimeBootConfig`、预制场景 `addons/starweave/runtime/game_runtime.tscn`。
- **L4 官方默认 UI 组件（可选）**：`DefaultDialogueBox`、`DefaultPauseSaveMenu`、`DefaultBattleOverlay`、`MenuAxisRepeater`（位于 `addons/starweave/ui/public/`，零外部素材、独立挂载、可按需修改或整体替换，不强制并入 `GameRuntime`）。
- **L4 第一方内容创作套件（可选）**：`ItemResource`、`CharacterResource`、`EnemyResource`、`EnemyActResource`、`EncounterResource`、`DeclarativeDialogueResource`、`DialogueNodeResource`、`DialogueChoiceResource`、`QuestResource`、`QuestRuleResource`、`ConditionResource`、`ActionCallResource`、`MapEntryResource`、`ContentBundleResource`、`AuthoringCompileResult`、`AuthoringRuntimeHelper`、`RoomSettings`、`InteractableMarker2D`、`MapPortal2D`、`EncounterZone2D`。
- **L4 玩家内容包与原生工作台**：[在 Godot 中创建房间、恢复修改并安全导出](player-packs.md#pack-workbench)（详见[原生工作台指南](packs/workbench-guide.md)）。工作台和命令行共用 `PackExporter`，公开接口还包括 `PackCapabilityManifest`、`PackProjectResource`、`DataRoomBuilder`、`PackRoomRuntime`、`PlayerContentBridge`、`PackPresentationHelper` 与 `PackPathResolver`。
- **L0 启动装配与扩展选择**：`EngineHost`、`ImplementationSet`、`SaveStorageContract`。
- **L1 领域与内容模型**（零场景树依赖，可独立无头测试）：`ContentRegistry`、`PackLoader`、`WorldState`、`MetaProfile`、`LocationRecord`、`CharacterRecord`、`ActionCatalog`、`ConditionEvaluator`、`QuestDefinition`、`QuestRunner`、`DialogueLineView`、`DeclarativeDialogueDriver`、`SaveMigrator`、`SaveRepository`、`LocalFileSaveStorage`。
- **L2 Godot 原生服务**：`FocusStackService`、`AppLifecycleService`、`InputActionService`、`VirtualControlsOverlay`、`AudioService`、`SceneTransitionService`、`CameraService`、`DefaultCameraDriver`、`DialogueService`。
- **L3 探索、战斗与可选适配器**：`ExplorationRunner`、`TopDownExplorationMode`、`SideScrollExplorationMode`、`EncounterTrigger`、`BattleRequest`、`BattleRunner`、`BattleResult`、`BulletTurnBattleSession`、`MinimalDuelBattleSession`、`GameplayFlowCoordinator`，以及零内嵌源码的 `PhantomCameraDriver`、`DialogueManagerDriver`。

> 工程决策、五层依赖规则与完整阶段路线见[架构规范](../architecture/ARCHITECTURE.md)与[开发路线图](../architecture/ROADMAP.md)。

## 转载与署名

CyberNova 的原创指南正文另可按 [CC BY-SA 4.0](../../LICENSES/CC-BY-SA-4.0.txt) 发布。代码示例、主题、标识和第三方材料沿用各自许可。详见[署名与授权范围](../../ASSETS_LICENSES.md)。
