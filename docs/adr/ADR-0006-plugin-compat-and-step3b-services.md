# ADR-0006 · Godot 4.8 候选插件实测结论与 Step 3B L2 原生服务边界

2026-12-23 · 已采纳（部分修订） · 维护者 CyberNova

> **生效范围说明**：本条中 Godot 4.8 第三方插件实测结论与「不内嵌第三方源码、Step 3C 仅写轻量可选适配器」继续有效；`CameraService` / `DialogueService` 的一次性候选集合装配边界、以及将声明式对话领域解释与 `DialogueLineView` 归位至 L1 的职责划分已由 [ADR-0007](ADR-0007-step3b-boundary-convergence.md) 修订。

## 背景

依据 [ADR-0005](ADR-0005-step3-domain-save-and-pack-decisions.md)，Step 3B 编码前需在仓库外隔离 Godot 4.8.stable 工程中实测 `godot-dialogue-manager` 与 `phantom-camera` 的兼容性，以指导 L2 对话与相机服务抽象并确定 Step 3C 适配方式。

## 实测结论（Godot 4.8.stable）

1. **`godot-dialogue-manager`（`v4.3.0` / `48d7f71`，MIT License）**
   - 无头导入 0 条 fatal 错误；59/59 GDScript 脚本编译通过；`.dialogue` 导入、动态脚本解析、`DialogueResource`（v4 使用 `cues` / `get_cues()`）、选项分支与 `do` 状态回调在纯游戏运行期均零报错通过。
   - 依赖宿主启用插件并注册 `DialogueManager` Autoload；编辑器无头退出时存在 1 处上游图标资源泄漏提示。
2. **`phantom-camera`（`v0.12.1.1` / `83f3b1a`，MIT License）**
   - 无头导入完全干净（0 Error、0 Warning）；36/36 GDScript 脚本编译通过；`Camera2D + PhantomCameraHost + PhantomCamera2D` 跟随、优先级切换、即时切换（`PhantomCameraTween.duration = 0.0`）、矩形边界限制、`PhantomCameraNoise2D` 与 `PhantomCamera3D` 实例化全部零报错通过。
   - 依赖宿主启用插件并注册 `PhantomCameraManager` Autoload。

## 决定与代价

1. **引擎仓不内嵌第三方插件源码；Step 3C 在 `adapters/` 提供轻量可选适配胶水。**
   - 两款候选插件均为纯 GDScript MIT 项目且在 Godot 4.8 可用，但各带数十份脚本与独立 Autoload/编辑器界面。
   - **决定**：本仓库 `addons/starweave/` 不内嵌第三方插件源码。Step 3B 交付零第三方依赖、完整可用的纯 GDScript 默认 `DialogueService` 与 `CameraService`；Step 3C 仅在 `addons/starweave/engine/adapters/` 编写轻量可选适配驱动，在游戏宿主自行安装并启用对应第三方插件时按需切换接入。
   - **取舍**：避免与下游游戏工程自行升级第三方插件发生路径/Autoload/版本冲突，并保持引擎仓零第三方依赖与许可负担；代价是适配器本身在引擎仓单测中使用受控契约替身验证，真实第三方集成在仓外隔离工程复验。

2. **Step 3B 落地 7 项正交的 L2 Godot 原生服务（`addons/starweave/engine/services/`）。**
   - `focus`（`FocusStackService`）：有序上下文焦点栈，确保菜单获得焦点时输入不穿透至玩法或战斗层。
   - `lifecycle`（`AppLifecycleService`）：统一转交失焦、切后台、恢复通知，去重状态切换并在失焦瞬间清空按下状态。
   - `input`（`InputActionService` + `VirtualControlsOverlay`）：桌面键盘/手柄与默认可替换多点虚拟触控共用同一逻辑动作集合，支持安全区域排布与左手移动+右手动作键并发。
   - `audio`（`AudioService`）：原生 `AudioStreamPlayer` BGM 跨房间同曲续播、战斗压栈/战后按秒数恢复与 SFX 通道池。
   - `transition`（`SceneTransitionService`）：单次切场防重入锁、遮罩过渡与失败保留原活动场景。
   - `camera`（`CameraService` + `DefaultCameraDriver`）：原生 `Camera2D` 跟随、矩形边界限制、即时/平滑位移、屏幕抖动与一次性候选清单驱动选择位。
   - `dialogue`（`DialogueService`）：L2 对话会话、焦点栈协调、信号通知与统一暂存提交协调；纯数据行视图 `DialogueLineView` 与默认声明式 JSON 对话解释驱动 `DeclarativeDialogueDriver` 归位至 L1 `core/narrative/public/`（见 [ADR-0007](ADR-0007-step3b-boundary-convergence.md)）。
