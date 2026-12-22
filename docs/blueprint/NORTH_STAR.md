# NORTH_STAR —— Starweave · 星织 引擎总目标与演进北极星（活文档）

> **文档状态**：活文档（Step 0 定稿基线，最后更新：`2026-12-22`）  
> **维护规则**：任何定位、目标边界或核心原则调整，必须先经人类维护者确认，同步更新本文档并补记一条 ADR 后，再修改实现代码。

---

## 一、核心愿景与定位

**Starweave · 星织** 是一个独立仓库维护的 **Godot 4.8 五层插件化通用 RPG 引擎底座**（以标准 Godot 插件包 `addons/starweave/` 形态交付）。

1. **近期第一适配宿主（主力验证目标）**：
   - 高质量支撑 **Undertale / UTY 体量** 的 2D 实时像素探索 + 实时弹幕回合混合战斗原创同人游戏；
   - **明确表述**：Undertale 风格玩法是 Starweave 的**第一适配宿主而非唯一目标**——引擎命名、零维度内核、契约与存档模型不为 UT 写死假设。
2. **中远期演进目标**：
   - 在**不改写 Layer 0 微内核与 Layer 1–2 零维度领域/引擎服务**的前提下，平滑扩展为通用 2D RPG 乃至 3D RPG 引擎（通过平行挂载 `modules/world_3d` 与其他战斗模式插件实现）。
3. **非程序协作工作台目标**：
   - **不自造独立外部 IDE**；
   - 将 **Godot 4.8 原生编辑器 + 自定义 `Resource`（`.tres`）+ 标准预制体 + 声明式文本剧本（`.dialogue`）+ 极简 `@tool` 辅助** 打造成策划、文案与美术都能低门槛参与的原生创作工作台。

---

## 二、不可妥协的工程原则

1. **架构 100% 可理解与可掌控**：小步慢跑、先图后码、逐段评审验收，拒绝一次性倾倒黑盒代码。
2. **严格五层单向依赖与零维度核心**：Layer 1（RPG 领域内核）与 Layer 2（引擎服务）严禁触碰 `Node2D`、`Node3D`、`Control` 或具体第三方 `addons/`。
3. **跨语言 ABI 纪律与优雅降级铁律**：
   - 跨插件边界严守 Godot 原生 `ClassDB + Variant` 最小公分母 ABI；
   - 默认宿主为 **Godot 4.8 Standard**；
   - 任何预留原生加速（如未来 Rust `gdext`）或第三方插件增强的 `Service` / `ImplSlot`，**必须内置一份完整的 GDScript 默认 `fallback` 实现**，保证非程序队友无需安装任何原生编译链、甚至无第三方插件时都能打开编辑器正常创作、试玩与跑核单测。
4. **轻量纯正的工具链**：仓库治理、静态护栏与测试编排仅依赖 **Python 3.10+ 标准库 + Godot 4.8 无头 CLI**，拒绝引入无关前端构建栈。
5. **清晰的开源许可与扩展生态边界**：
   - 引擎第一方源码采用 **`AGPL-3.0-only`** + 根目录 **`LICENSE-ADDITIONAL_TERMS-zh-CN.md`（v1.6.7-r4）**；
   - 借助清晰的 `engine/contracts/*` 公开扩展接口与 `.tres` / `.dialogue` 数据 Schema，为下游独立创作内容（附加条款第 9.4 款）与遵循条件的宽松许可独立开源插件（附加条款第 9.5—9.6 款）提供明确、可核验的工程边界。

---

## 三、明确非目标（Non-Goals）

以下事项在当前阶段**明确不做**，防止范围蔓延：

- **不自造外部编辑器 / 独立桌面 IDE**：完全依托 Godot 4.8 原生编辑器与自定义 `Resource` / `@tool`。
- **现阶段零 3D 占位代码**：Layer 1–2 保持零维度设计以为 3D 留门，但在 Layer 3 绝不提前编写空壳 `world_3d` 节点或死代码。
- **引擎仓不包含任何外部版权或具体游戏专有内容**：本仓库只提供最小中性测试沙盒 `samples/`（占位几何/中性对话/中性遭遇战），绝不混入任何特定同人项目的剧情、音乐、角色或美术。
- **不为了仓库校验引入 Node.js / pnpm / `node_modules`**：统一使用 Python 3 标准库 + Godot 4.8 CLI。
- **不强迫非程序协作者切换 Godot .NET 或安装 Rust / C++ 编译链**：默认宿主永远保持 Godot 4.8 Standard + GDScript 完整开箱可用。
- **不做无契约的全局 Autoload 单例网状互调**：所有运行时协作必须经由唯一 `EngineHost` 与四种标准扩展原语。

---

## 四、待定决策表（Open Decisions）

> 已拍板的基础决策（D1–D4）沉淀在 `docs/adr/ADR-0001-architecture-and-governance-baseline.md`。下方仅追踪后续阶段尚待验证拍板的事项。

| 编号 | 议题 | 计划拍板时机 | 当前倾向与待验证点 | 状态 |
| :--- | :--- | :--- | :--- | :--- |
| **OD-01** | `godot-dialogue-manager` 与 `phantom-camera` 在 Godot 4.8.stable 的实际兼容性与锁定版本 | Step 3 启动前 | 实测最新稳定版在 Godot 4.8 无头解析与运行时零告警；若某插件尚未完全适配 4.8，则先以内置 `fallback` 推进 | 待验证 |
| **OD-02** | 存档格式（JSON vs 二进制 `var_to_bytes`）及是否引入后量子完整性校验 | Step 3（`core.save` 设计前） | 倾向可读 JSON/UTF-8 配合 `schema_version` 迁移管线，便于策划与 QA 排障；若增加防篡改签名须严格遵循后量子密码规范 | 待讨论 |
| **OD-03** | 首个原生 GDExtension（Rust `gdext`）加速示例插件的落地范围与 CI 策略 | Step 5 验收后（Step 6+） | 计划以 `battle_ut:bullet_solver` 作为首个原生加速与契约一致性实跑样本，CI 保持可选不阻塞 GDScript 主门禁 | 远期预留 |
| **OD-04** | 项目视觉 Logo、默认图标与沙盒像素字体的独立资产许可选型 | Step 5 前 | 须选择与 `AGPL-3.0-only` 及附加条款第 7.8 / 8 条完全相容的开放许可（如 OFL-1.1 字体、CC0/自绘标识），并在 `ASSETS_LICENSES.md` 第四分区完整登记 | 待讨论 |

---

## 五、历次方向调整记录

| 日期 | 变更摘要 | 触发原因 | 关联 ADR |
| :--- | :--- | :--- | :--- |
| `2026-12-22` | 完成 Step 0 立项对齐：正式定名 **Starweave · 星织**（`addons/starweave/`），明确“UT 为第一适配宿主而非唯一目标”，仓库归属个人系列 `CyberNova2333/starweave`，确立五层插件化架构、`AGPL-3.0-only` + v1.6.7-r4 附加条款与首期全 GDScript + 预留 Rust（`gdext`）策略 | 初始架构评审与 D1–D4 拍板 | [ADR-0001](../adr/ADR-0001-architecture-and-governance-baseline.md) |
| `2026-12-22` | 细化 Step 1 治理与门禁基线：确立 `repo-standard.json` 与 `meta.json` 分类枚举独立、Tier 2 升级为 `--headless --import` 加全量第一方 `.gd` 编译校验、`ANTI-*` 零行内豁免、开发宿主采用 `gl_compatibility` 渲染器及 CI 官方直下 Godot 4.8 + 固定哈希校验 | Step 1 先图后码设计评审与维护者拍板 | [ADR-0002](../adr/ADR-0002-day0-guardrails-and-tier2-headless-verification.md) |
