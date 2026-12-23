# Starweave · 星织使用者指南

本指南面向使用 **Godot 4.8 Standard** 与 `addons/starweave/` 插件包开发 RPG 游戏或编写游戏内容的创作者与开发者。所有章节均基于当前已验收的真实公开能力编写；后续步骤（Step 4 玩法模块、Step 5 默认装配入口与 VitePress 站点）随阶段交付持续补充。

## 阅读路径

| 你的角色或目标 | 推荐文档 |
| --- | --- |
| 刚拿到插件包，想了解如何在 Godot 工程启用并接线 | [快速开始与启动装配](getting-started.md) |
| 编写剧情旗标、任务状态机、声明式对话、玩家内容包与存读档 | [领域状态、剧本、玩家包与存档](domain-and-saves.md) |
| 接入焦点栈、统一输入与虚拟触控、音频、切场、相机、对话及可选第三方插件 | [原生服务与可选第三方适配器](services-and-adapters.md) |

## 当前已交付的能力范围

- **L0 启动装配与扩展选择**：`EngineHost`、`ImplementationSet`、`SaveStorageContract`。
- **L1 领域与内容模型**（零场景树依赖，可独立无头测试）：`ContentRegistry`、`PackLoader`、`WorldState`、`MetaProfile`、`LocationRecord`、`CharacterRecord`、`ActionCatalog`、`ConditionEvaluator`、`QuestDefinition`、`QuestRunner`、`DialogueLineView`、`DeclarativeDialogueDriver`、`SaveMigrator`、`SaveRepository`、`LocalFileSaveStorage`。
- **L2 Godot 原生服务**：`FocusStackService`、`AppLifecycleService`、`InputActionService`、`VirtualControlsOverlay`、`AudioService`、`SceneTransitionService`、`CameraService`、`DefaultCameraDriver`、`DialogueService`。
- **L3 轻量可选第三方适配器**（零内嵌第三方源码）：`PhantomCameraDriver`、`DialogueManagerDriver`。

> 工程决策、五层依赖规则与完整阶段路线见[架构规范](../architecture/ARCHITECTURE.md)与[开发路线图](../architecture/ROADMAP.md)。
