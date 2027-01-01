# Starweave · 星织 Godot 插件包（v{{VERSION}}）

**简体中文** | [English](README.en.md)

面向 **Godot 4.8 Standard** 的模块化 RPG 引擎底座（纯 GDScript 默认实现，日常创作与运行**无需**安装 Rust、Node.js、.NET 或第三方插件）。

## 1. 环境要求与兼容性边界

- **引擎版本**：Godot `4.8.x Standard`
- **空白工程**：支持开箱直接安装。
- **已有游戏工程**：当目标目录 `res://addons/starweave/` 不存在且工程中无同名全局 `class_name` 冲突时支持正常安装；解压操作仅写入 `addons/starweave/`，**不会覆盖**工程根目录的 `README.md`、`LICENSE`、`project.godot` 或其他 `addons/<插件>/` 目录。（主动在项目设置中启用编辑器插件时，Godot 会按正常机制更新 `project.godot` 中的 `[editor_plugins]` 项。）
- **升级或替换已有 `addons/starweave/` 目录**：请勿直接合并覆盖旧目录（可能残留旧版 `.gd` 与 `.uid` 文件）。建议先备份现有工程与 `addons/starweave/`，完整删除旧版 `addons/starweave/` 后再安装新包；如遇异常可直接从备份恢复。
- **Godot 全局类名（`class_name`）冲突处理**：本插件注册了一批通用命名的公开全局类（如 `GameRuntime`、`WorldState`、`ItemResource`、`CharacterResource` 等）。若已有工程恰好定义了同名全局类，Godot 导入或运行期会提示重复类名或脚本无法实例化。请检查编辑器输出日志定位冲突脚本，将业务侧同名脚本重命名或取消全局 `class_name` 后重新导入。

## 2. 安装方式与完整性核对

如随包获取了伴随校验文件 `starweave-addon-{{VERSION}}.zip.sha256`，可先核对文件完整性（SHA-256 仅用于校验文件传输完整，不代表发布者数字签名）：

```bash
sha256sum -c starweave-addon-{{VERSION}}.zip.sha256
```

任选以下三种方式之一安装到你的 Godot 4.8 工程：

1. **Godot 4.8 编辑器内置安装器（推荐）**：打开工程 → 顶部 **Asset Store / AssetLib** → **Import...** → 选择 `starweave-addon-{{VERSION}}.zip` → 保持默认的 **Ignore Asset Root 未勾选** → 确认安装预览路径全部位于 `res://addons/starweave/` 且无冲突 → 确认安装。
2. **直接解压到工程根目录**：`unzip starweave-addon-{{VERSION}}.zip -d <你的工程目录>/`（归档根目录直接为 `addons/starweave/`，无额外外层嵌套）。
3. **手工复制**：先将压缩包解压到临时目录，再将 `addons/starweave/` 复制到工程的 `res://addons/starweave/`。

## 3. 核验首次导入与最小启动示例

安装完成后，在 Godot 4.8 编辑器中打开工程（或执行 `godot --headless --path . --import`），确认控制台无脚本解析错误，即表示全部公开 `class_name` 已导入就绪。

**无需启用编辑器插件、无需注册全局 Autoload**，在任意 `Node2D` 主场景挂载脚本即可直接装配并启动默认引擎能力：

```gdscript
extends Node2D

const RUNTIME_SCENE := preload("res://addons/starweave/runtime/game_runtime.tscn")

var runtime: GameRuntime = null


func _ready() -> void:
	runtime = RUNTIME_SCENE.instantiate() as GameRuntime
	add_child(runtime)

	var cfg := RuntimeBootConfig.new()
	cfg.enable_virtual_controls = false
	var err := runtime.boot(cfg)
	assert(err == OK, "启动失败: %s" % str(runtime.get_boot_diagnostics()))
```

## 4. 何时需要启用编辑器插件

- **日常开发与运行游戏**（使用 `GameRuntime`、默认服务、默认 UI 与第一方内容 `Resource`）：**不需要**启用编辑器插件。
- **使用编辑器「内容包工作台」Dock 与 `ActionCallResource` 检查器参数助手**（面向玩家内容包创作与导出）：前往 **项目 → 项目设置 → 插件** 勾选启用 **Starweave**；取消勾选即可完整卸载工作台、菜单项与信号。

## 5. 第一间可探索房间与完整产品指南

完整图文步骤与进阶指南请查阅项目仓库（对应版本 `v{{VERSION}}`）：

- [中文产品指南首页](https://github.com/CyberNova2333/starweave/blob/v{{VERSION}}/docs/guide/index.md)
- [快速开始与第一间可探索房间](https://github.com/CyberNova2333/starweave/blob/v{{VERSION}}/docs/guide/getting-started.md#first-room)
- [第一方原生内容创作](https://github.com/CyberNova2333/starweave/blob/v{{VERSION}}/docs/guide/authoring.md)
- [可选默认 UI 与跨平台输入](https://github.com/CyberNova2333/starweave/blob/v{{VERSION}}/docs/guide/default-ui-and-input.md)
- [玩家内容包与原生工作台](https://github.com/CyberNova2333/starweave/blob/v{{VERSION}}/docs/guide/player-packs.md#pack-workbench)
- [项目源代码仓库](https://github.com/CyberNova2333/starweave)（中央在线文档站 `https://docs.cbnv.me/starweave/` 将在正式上线后同步提供）

## 6. 平台验证范围与已知硬件待验边界

- 本版本（`v{{VERSION}}`）已在 Linux（硬件渲染）、Windows 11 VM、macOS Sequoia Intel VM（交互式软件渲染）与 Android 移动端完成跨平台功能验证；独立双扩展点 Rust / GDExtension 混编与纯 GDScript 回退亦已通过验证。
- **已知硬件待验边界**：
  - **实体游戏手柄**：`InputActionService` 已实现标准手柄动作映射与单元测试，但当前尚未完成实体手柄硬件的实机签收，留待具备实体设备后补签。
  - **macOS 实体机音频与 Apple Silicon**：当前仅完成 Intel `x86_64` macOS Sequoia 虚拟机软件渲染预验（无音频硬件回退 `dummy` 驱动），尚未在物理 Mac（Apple Silicon / CoreAudio 实体音频）上完成实机验证。

## 7. 许可与第三方声明

- 本插件包第一方源码适用 **GNU AGPL-3.0-only**（[LICENSE](LICENSE)）及根目录附加条款 **v1.6.7-r4**（中文权威正文：[LICENSE-ADDITIONAL_TERMS-zh-CN.md](LICENSE-ADDITIONAL_TERMS-zh-CN.md)；英文参考译文：[LICENSE-ADDITIONAL_TERMS-en.md](LICENSE-ADDITIONAL_TERMS-en.md)）。
- 本纯净引擎插件包（`addons/starweave/`）**未内嵌任何第三方代码、第三方 Godot 插件或媒体/字体资产**。完整仓库署名与第三方索引见随包附带的 [ASSETS_LICENSES.md](ASSETS_LICENSES.md) 与 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
