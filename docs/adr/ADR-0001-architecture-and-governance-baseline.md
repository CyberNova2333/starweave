# ADR-0001：确立 Starweave · 星织 命名、插件形态、许可体系与跨语言演进基线

- **日期**：`2026-12-22`
- **状态**：已拍板（Accepted）
- **决策者**：CyberNova（项目作者与维护者）
- **关联文档**：`docs/blueprint/NORTH_STAR.md`、`docs/architecture/ARCHITECTURE.md`、`docs/architecture/ROADMAP.md`

---

## 一、背景

项目需要从零构建一个独立维护的 Godot 4.8 插件化 RPG 引擎底座：近期主力支撑 Undertale / UTY 体量的 2D 实时像素探索与实时弹幕回合混合战斗原创同人游戏，中远期在不改写零维度核心的前提下平滑演进为通用 2D/3D RPG 引擎。立项前需先对 4 项根本性架构与治理边界（D1–D4）做一次性明确决策，避免后续返工。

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

### D3：首期多语言混编验证深度

- **候选方案**：
  1. 首期全 GDScript 实现 + Tier 1 ABI 静态护栏 + Tier 3 契约一致性测试套（Contract Conformance Suite）兜底；
  2. 在 Step 2/3 同步落地 1 个极简原生 GDExtension 示例插件实跑。
- **最终决定**：采用 **方案 1（首期全 GDScript + ABI 静态护栏 + 契约一致性测试套）**；真实原生加速插件留待 Step 5 沙盒闭环验收后再独立推进（Step 6+）。
- **取舍与代价**：
  - **收益**：Step 1–5 主线聚焦架构正确性与核心玩法闭环，CI 保持纯 Python 3 标准库 + Godot 4.8 极简轻量，不受原生三方绑定版本追更或跨平台编译产物拖慢节奏；从 Day 0 通过静态 ABI 检查与实现无关契约测试套锁死跨语言可替换性。
  - **代价**：首个真实 `.gdextension` 动态库加载与 `on_unload` 热卸载回落将在 Step 6+ 才进行首次实跑验证。

### D4：首选原生扩展语言预留

- **候选方案**：Rust（`gdext`）vs C++（`godot-cpp`）vs C#（Godot .NET）。
- **最终决定**：默认宿主固定为 **Godot 4.8 Standard**，未来原生扩展首选预留 **Rust（`gdext`）**；同时严格通过 `ClassDB + Variant` 最小公分母 ABI 保持对 C++ 与 Godot 4.8 .NET（C#）下游的兼容。
- **取舍与代价**：
  - **收益**：不强迫策划/美术切换 Godot .NET 或安装 .NET 运行时；Rust 无 GC 停顿，契合密集弹幕求解与热点计算，且具备现代依赖管理与安全优势；同时遵守“任何原生扩展槽位必配完整 GDScript `fallback`”铁律。
  - **代价**：未来接入 Rust `gdext` 时需核对 Godot 4.8 对应的 GDExtension API 绑定版本。

---

## 三、后续影响

- Step 1 起所有第一方代码、静态护栏与测试统一锚定 `addons/starweave/` 目录与 `AGPL-3.0-only` + v1.6.7-r4 规则；
- 任何需要变更上述 4 项基线的提议，必须提出新 ADR（`ADR-0002+`）并同步修订 `NORTH_STAR.md`、`ARCHITECTURE.md` 与 `ROADMAP.md`。
