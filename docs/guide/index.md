# Starweave · 星织使用者指南

本指南面向使用 **Godot 4.8 Standard** 与 `addons/starweave/` 插件包开发 RPG 游戏或编写游戏内容的创作者与开发者。可以从空工程开始，逐步接入领域数据、原生服务与玩法，也可以直接运行下方的探索与战斗示例。

## 阅读路径

| 你的角色或目标 | 推荐文档 |
| --- | --- |
| 刚拿到插件包，想了解如何在 Godot 工程启用并接线 | [快速开始与启动装配](getting-started.md) |
| 编写剧情旗标、任务状态机、声明式对话、玩家内容包与存读档 | [领域状态、剧本、玩家包与存档](domain-and-saves.md) |
| 接入焦点栈、统一输入与虚拟触控、音频、切场、相机、对话及可选第三方插件 | [原生服务与可选第三方适配器](services-and-adapters.md) |
| 在村庄和洞穴中分别尝试两种战斗，处理返回、战败和异常 | [从房间进入战斗，再回到原地](gameplay-flow.md) |

## 本指南覆盖的接口

- **L0 启动装配与扩展选择**：`EngineHost`、`ImplementationSet`、`SaveStorageContract`。
- **L1 领域与内容模型**（零场景树依赖，可独立无头测试）：`ContentRegistry`、`PackLoader`、`WorldState`、`MetaProfile`、`LocationRecord`、`CharacterRecord`、`ActionCatalog`、`ConditionEvaluator`、`QuestDefinition`、`QuestRunner`、`DialogueLineView`、`DeclarativeDialogueDriver`、`SaveMigrator`、`SaveRepository`、`LocalFileSaveStorage`。
- **L2 Godot 原生服务**：`FocusStackService`、`AppLifecycleService`、`InputActionService`、`VirtualControlsOverlay`、`AudioService`、`SceneTransitionService`、`CameraService`、`DefaultCameraDriver`、`DialogueService`。
- **L3 探索与战斗**涵盖 `ExplorationRunner`、`EncounterTrigger`、`BattleRequest`、`BattleRunner`、`BattleResult` 与可选的 `GameplayFlowCoordinator`。
- **L3 轻量可选第三方适配器**（零内嵌第三方源码）：`PhantomCameraDriver`、`DialogueManagerDriver`。

> 工程决策、五层依赖规则与完整阶段路线见[架构规范](../architecture/ARCHITECTURE.md)与[开发路线图](../architecture/ROADMAP.md)。
