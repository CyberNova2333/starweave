# ADR-0001：确立 Starweave · 星织 命名、插件形态、许可体系与跨语言演进基线

- **日期**：`2026-12-22`
- **状态**：部分有效。D1、D2 继续有效。D3、D4 的混编范围和时间已由 [ADR-0004](ADR-0004-native-modules-and-extension-boundaries.md) 修订。
- **决策者**：CyberNova（项目作者与维护者）
- **关联文档**：`docs/blueprint/NORTH_STAR.md`、`docs/architecture/ARCHITECTURE.md`、`docs/architecture/ROADMAP.md`

---

## 一、背景

项目在独立仓库维护，首个目标是支持 Undertale / UTY 风格的 2D 实时探索与弹幕回合战斗。长期希望复用角色、剧情和存档等领域逻辑，支持更多 2D 与 3D RPG。立项时先确定名称与许可、交付方式、混编验证和原生扩展方向。

---

## 二、决策内容与候选方案取舍

### D1：引擎命名、归属与开源许可体系

- **候选方案**：
  1. 名称带 `ut` 字样（如 `godot_ut_engine` / `ut_engine`）vs 中性名称（`Heartwood` / `SoulLoom` / `VerseCore` / `AnimaCore` / `Starweave`）；
  2. 宽松许可（MIT / Apache-2.0）vs `AGPL-3.0-only` + v1.6.7-r4 附加条款体系。
- **最终决定**：
  - 正式命名为 **`Starweave · 星织`**，仓库迁移并更名为个人名下公开仓 `CyberNova2333/starweave`，插件目录标识固定为 **`starweave`**；对外表述明确“Undertale 风格玩法为第一适配宿主而非唯一目标”。
  - 采用 **`AGPL-3.0-only`** 作为基础许可证，并部署 CyberNova 个人工程统一维护的 **AGPLv3 附加条款 v1.6.7-r4**（中文权威正文 `LICENSE-ADDITIONAL_TERMS-zh-CN.md`、英文参考译文 `LICENSE-ADDITIONAL_TERMS-en.md`、非规范性实施指南 `IMPLEMENTATION-GUIDE.zh-en.md`）与根目录四分区 **`ASSETS_LICENSES.md`** + `meta.json`（`additionalTermsConsent`）。
- **取舍与代价**：
  - **收益**：中性名称天然匹配中远期 2D/3D 通用 RPG 演进；附加条款第 9.4 款明确保护基于公开 Schema 的独立创作内容，第 9.5—9.6 款允许符合条件的独立开源插件采用指定宽松许可与引擎组合，同时防止闭源中转桥接规避 AGPLv3。
  - **代价**：仓库需从 Day 0 严格维护四分区 `ASSETS_LICENSES.md`、第一方源文件许可头与第三方 `addons/` 边界对账（由 Step 1 Tier 1 自动化护栏承担校验成本）。

### D2：下游游戏接入形态

- **候选方案**：
  1. 标准 Godot 插件包 `addons/starweave/`；
  2. 独立根子目录（`res://engine/`）或完整工程模板。
- **最终决定**：采用 **标准 Godot 插件包 `addons/starweave/`**。
- **取舍与代价**：
  - **收益**：引擎仓内部与下游游戏仓共享 100% 一致的 `res://addons/starweave/...` 路径，支持 `git submodule` / `git subtree` / 发布包干净挂载与升级，原生兼容 Godot 编辑器插件启用开关与 `@tool` 辅助。
  - **代价**：引擎仓内部文件路径比根目录方案多一层 `addons/starweave/` 前缀，但在跨仓复用与升级隔离上的收益远超路径长度成本。

### D3、D4：默认宿主与混编验证（2026-12-23 修订适用范围）

- 采用 Godot 4.8 Standard。策划、美术与普通游戏开发者可直接使用 GDScript 默认实现。
- 原生扩展首选 Rust（`gdext`）。首版发布前用一个真实扩展验证公开契约，具体进度见[路线图](../architecture/ROADMAP.md)。C++ 与 C# 是互操作目标，各语言的实际兼容性须分别验证。
- 对外跨语言接口使用 Godot `ClassDB + Variant`。脚本内部可以使用自然的语言类型。原生或第三方增强须配完整 GDScript 默认实现。
- 取舍是首版增加一项独立的原生构建验证，普通创作与三层门禁仍不依赖原生编译链。

## 三、后续影响

变更已确认的基线时，先请维护者确认，更新蓝图、架构与路线图，并用新 ADR 指明哪些决定被替代。
