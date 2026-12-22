# Starweave · 星织

> [简体中文](./README.md) | [English](./README.en.md)

**Starweave · 星织** 是一个面向 **Godot 4.8 Standard** 的五层插件化通用 RPG 引擎底座，以标准 Godot 插件包形态（`addons/starweave/`，自 Step 2 起落盘）交付。

- **第一适配宿主**：高质量支撑 Undertale / UTY 体量的 2D 实时像素探索与实时弹幕回合混合战斗原创同人游戏；
- **定位边界**：Undertale 风格玩法是 Starweave 的**第一适配宿主而非唯一目标**——零维度内核、契约与存档模型不为单一玩法写死假设，可平滑演进至通用 2D/3D RPG；
- **非程序协作工作台**：不自造独立外部 IDE，直接将 Godot 4.8 原生编辑器 + 自定义 `Resource`（`.tres`）+ 标准预制体 + 声明式文本剧本（`.dialogue`）+ 极简 `@tool` 辅助打造成策划、文案与美术皆可低门槛协作的原生工作台。

---

## 核心架构概览

详见 [架构规范（ARCHITECTURE.md）](./docs/architecture/ARCHITECTURE.md) 与 [北极星蓝图（NORTH_STAR.md）](./docs/blueprint/NORTH_STAR.md)。

- **Layer 0（微内核与跨语言契约）**：唯一根入口 `EngineHost`、`PluginRegistry`（DAG 拓扑排序与失败逆序回滚）、四类扩展原语（`Service` / `ImplSlot` / `PipelineSlot` / `EventBus`）及严守 `ClassDB + Variant` 最小公分母 ABI 的 `contracts/*`。
- **Layer 1（零维度 RPG 领域内核）**：`core.story`、`core.save`、`core.data`、`core.rpg`、`core.narrative`，严禁触碰 `Node2D` / `Node3D` / `Control`。
- **Layer 2（零维度引擎服务）**：`service.ui_input`、`service.audio`、`service.scene`、`service.camera`。
- **Layer 3（玩法模块与第三方隔离层）**：`modules/world_2d`、`modules/battle_ut` 与全引擎唯一允许引用第三方 `addons/` 的薄适配层 `engine/adapters/`；任何原生扩展（预留 Rust `gdext`）或第三方适配器槽位均内置完整 GDScript `fallback`。
- **Layer 4（消费侧）**：本仓库中性最小验证沙盒 `samples/`（Step 5）与挂载 `addons/starweave/` 的下游独立游戏仓。

---

## 开发环境与三层质量门禁

所有仓库治理、静态护栏与测试编排仅依赖 **Python 3.10+ 标准库 + Godot 4.8 无头 CLI**（零 Node.js / `node_modules` 依赖）。

```bash
# 1. 首次克隆后一键接电（配置本地 Git Hooks、提交模板与环境自检）
python3 tools/setup_repo.py

# 2. 快速运行 Tier 1 静态护栏（安全卫生、仓库标准、许可台账、五层依赖与 ABI、反模式黑名单）
python3 tools/check_all.py --fast

# 3. 运行全量三层门禁（Tier 1 静态护栏 + Tier 2 Godot 4.8 无头导入与脚本解析 + Tier 3 无头测试）
python3 tools/check_all.py
```

---

## 当前开发阶段

路线图与各小步验收状态实时维护于 [ROADMAP.md](./docs/architecture/ROADMAP.md)，关键架构决策记录于 [docs/adr/](./docs/adr/)：

- **Step 0**（已验收）：环境核实、五层架构蓝图、跨语言 ABI 契约设计、AGPLv3 附加条款与持久化活文档落盘；
- **Step 1**（当前阶段）：Day 0 仓库规范、本地离线 Git Hooks、三层门禁骨架、最小宿主工程与零依赖无头测试运行器；
- **Step 2–5**（规划中）：Layer 0 微内核与契约 → Layer 1–2 核心与服务及适配层 → Layer 3 `world_2d` / `battle_ut` → Layer 4 中性沙盒与非程序协作指南。

---

## 开源许可与资产合规

- 本仓库第一方原创源码与文档适用 **[GNU AGPL-3.0-only](./LICENSE)** 及根目录附加条款 **v1.6.7-r4**：
  - 权威中文正文：[LICENSE-ADDITIONAL_TERMS-zh-CN.md](./LICENSE-ADDITIONAL_TERMS-zh-CN.md)
  - 英文参考译文：[LICENSE-ADDITIONAL_TERMS-en.md](./LICENSE-ADDITIONAL_TERMS-en.md)
  - 非规范性实施指南：[IMPLEMENTATION-GUIDE.zh-en.md](./IMPLEMENTATION-GUIDE.zh-en.md)
- 人员署名、AI 工具边界、第三方代码组件与独立资产完整台账见 [ASSETS_LICENSES.md](./ASSETS_LICENSES.md) 与 [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md)。
