<h1 align="center">Starweave · 星织</h1>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-AGPLv3-blue.svg" alt="License: AGPLv3" /></a>
  <a href="docs/architecture/ARCHITECTURE.md"><img src="https://img.shields.io/badge/Godot-4.8%20Standard-478cbf.svg" alt="Godot 4.8 Standard" /></a>
</p>

<p align="center">
  <strong>简体中文</strong> | <a href="README.en.md">English</a>
</p>

<p align="center">
  <a href="docs/architecture/ARCHITECTURE.md">五层架构规范</a> · <a href="docs/architecture/ROADMAP.md">开发路线图</a> · <a href="#快速开始">快速开始</a>
</p>

Starweave · 星织 是一个面向 **Godot 4.8 Standard** 的五层插件化通用 RPG 引擎底座，以标准 Godot 插件包形态（`addons/starweave/`，自 Step 2 起落盘）交付。引擎以 Undertale / UTY 风格的 2D 实时像素探索与实时弹幕回合混合战斗作为**第一适配宿主而非唯一目标**，通过零维度领域与服务内核、跨语言最小公分母 ABI 与内置 GDScript `fallback` 机制，支撑中远期向通用 2D/3D RPG 平滑演进。

## 核心能力与运行流

- **严格五层单向依赖插件架构**：将 Layer 0 微内核与跨语言契约（`EngineHost`、`PluginRegistry` 与 `Service` / `ImplSlot` / `PipelineSlot` / `EventBus`）、Layer 1–2 零维度领域与引擎服务、Layer 3 2D/3D 玩法模块与第三方隔离适配层（`engine/adapters/`）及 Layer 4 消费侧彻底解耦，并由 Tier 1 静态检查强制守卫。
- **跨语言最小公分母 ABI 与优雅降级**：跨插件边界严守 Godot 原生 `ClassDB + Variant` ABI，默认宿主为 **Godot 4.8 Standard**，未来原生扩展优先预留 **Rust（`gdext`）** 同时兼容 C++ 与 Godot .NET 下游；任何原生扩展或第三方适配器槽位均内置完整 GDScript `fallback`，零编译链即可开箱运行。
- **原生编辑器创作工作台**：不自造独立外部 IDE，直接基于 Godot 4.8 原生编辑器、自定义 `Resource`（`.tres`）、标准预制体、声明式剧本（`.dialogue`）与极简 `@tool` 辅助，让策划、文案与美术皆可低门槛协作。
- **零 Node.js 三层统一质量门禁**：本地离线 Git Hooks 与 GitHub Actions CI 共用纯 **Python 3.10+ 标准库 + Godot 4.8 无头 CLI** 门禁引擎，覆盖 28 条 Tier 1 静态护栏（安全卫生、仓库标准、许可台账、五层依赖与 ABI、8 条零豁免反模式）、Tier 2 无头导入与全量第一方脚本解析及 Tier 3 无头自动化测试。

## 能力定位与明确不能做什么

| 维度 | 能做到什么程度（当前已落盘与规划基线） | 明确不能做什么（非目标与硬限制） |
| :--- | :--- | :--- |
| 阶段覆盖与路线 | **Step 0–1 已验收落盘**：五层架构蓝图、ADR-0001/0002、AGPLv3 附加条款与四分区台账、仓库标准 v1.0.0、离线 Git Hooks、三层门禁（`tools/check_all.py`）与零依赖无头测试运行器；**Step 2–5 推进中**：微内核与契约 → 零维度核心/服务与适配层 → `world_2d` / `battle_ut` → 中性验证沙盒 | 现阶段**零 3D 占位代码**（只靠零维度核心为未来 `modules/world_3d` 留门，绝不提前写空壳节点） |
| 扩展与跨语言边界 | Layer 0 通过唯一 `EngineHost`、DAG 拓扑排序与失败逆序回滚管理插件生命周期；`engine/adapters/` 为全引擎唯一允许引用第三方 `addons/` 的隔离层 | **禁止**无契约全局 Autoload 网状互调、**禁止**同层跨模块直导内部实现、**禁止** L0–L2 触碰 `Node2D` / `Node3D` / `Control` |
| 创作体验与宿主 | 面向 Godot 4.8 Standard，非程序队友无需切换 Godot .NET 或安装 Rust / C++ 编译链即可打开编辑器创作、试玩与跑核单测 | **不自造外部桌面 IDE**，**不为了仓库校验引入 Node.js / pnpm / `node_modules`** |
| 仓库内容与许可 | 仓库仅托管引擎代码、治理工件与 Step 5 中性最小测试沙盒（占位几何与中性对话/遭遇战），受 `AGPL-3.0-only` + 附加条款 v1.6.7-r4 与 `ASSETS_LICENSES.md` 管控 | 仓库**绝不混入**任何外部版权或具体同人游戏专有剧情、音乐、角色与美术素材 |

```mermaid
flowchart LR
  A["本地开发与提交 (pre-commit / commit-msg / pre-push)"] --> B["Tier 1 静态护栏 (安全 / 标准 / 许可 / 五层依赖与 ABI / 反模式)"]
  B --> C["Tier 2 Godot 4.8 无头导入与全量脚本解析"]
  C --> D["Tier 3 Python 护栏单测与 GDScript 无头契约测试"]
  D --> E["标准 Godot 插件包 addons/starweave/ (Step 2 起)"]
  E --> F["中性沙盒 samples/ 与下游独立游戏仓"]
```

## 快速开始

环境基线：**Python 3.10+**（仅使用标准库）与 **Godot 4.8 Standard**（无头 CLI 与编辑器）。

```bash
python3 tools/setup_repo.py
python3 tools/check_all.py
```

首次克隆执行 `setup_repo.py` 将自动接入本地离线 Git Hooks（`tools/repo_maintenance_hooks`）、配置提交模板 `.gitmessage.txt` 并完成环境自检。常用验证命令见下表：

| 运行或校验场景 | 执行命令 | 说明与参考入口 |
| :--- | :--- | :--- |
| 首次克隆一键接电 | `python3 tools/setup_repo.py` | 配置 `core.hooksPath`、`commit.template` 并核查 Python / Godot 4.8 / Git SSH 签名 |
| 秒级 Tier 1 静态护栏 | `python3 tools/check_all.py --fast` | 运行五大规则组 28 条静态检查（约 `0.05s`），详见[架构规范第五节](docs/architecture/ARCHITECTURE.md) |
| 全量三层质量门禁 | `python3 tools/check_all.py` | 依次执行 Tier 1 静态检查 + Tier 2 Godot 4.8 无头导入与脚本解析 + Tier 3 全部单测 |
| 护栏正反例单元测试 | `python3 -m unittest discover -s tests/tools -p "test_*.py" -v` | 在隔离临时目录验证全部静态护栏与本地钩子阻断能力 |
| 单独运行 Godot 无头测试 | `godot --headless --path . --script res://tests/headless/run_tests.gd` | 支持追加 `-- --filter=<关键词>` 按套件或用例名筛选 |

## 选型前常见问题

### 非程序协作者（策划 / 文案 / 美术）需要安装 Rust 或切换 Godot .NET 吗？

不需要。Starweave 默认宿主固定为 **Godot 4.8 Standard**，且遵循优雅降级铁律：任何未来预留的原生加速（如 Rust `gdext`）或第三方插件适配器槽位都必须内置完整 GDScript `fallback`，零编译链即可正常打开编辑器与试玩。

### Starweave 只适合做 Undertale 风格同人游戏吗？

不是。Undertale / UTY 风格的 2D 实时像素探索与弹幕回合混合战斗是 Starweave 的**第一适配宿主**，用于以真实高复杂度场景锤炼底座；Layer 0–2 保持严格零维度与中立存档/队伍建模，后续可通过平行挂载 `modules/world_3d` 与其他战斗模块演进为通用 2D/3D RPG 引擎。

### 为什么下游游戏统一通过 `addons/starweave/` 挂载接入？

以标准 Godot 插件包形态交付可保证引擎仓内部与下游游戏仓的 `res://addons/starweave/...` 路径 100% 一致，支持 `git submodule` / `git subtree` 或发布包干净升级，同时原生兼容 Godot 编辑器插件启用开关与极简 `@tool` 辅助。

### 仓库里是否附带具体游戏剧情、音画素材或第三方插件源码？

截至 Step 1 仓库未内嵌任何第三方 `addons/` 插件或外部音画素材；Step 5 仅提供极简中性占位沙盒用于闭环验证。未来评估并接入任何第三方插件或独立资产前，均须在 [ASSETS_LICENSES.md](ASSETS_LICENSES.md) 与 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 完整登记并通过 Tier 1 对账。

## 文档导读路径

持久化活文档与架构决策集中在 `docs/` 目录，按目标查阅：

| 你的目标 | 推荐文档入口 | 补充记录与约定 |
| :--- | :--- | :--- |
| 了解引擎总定位、不可妥协原则与非目标边界 | [北极星蓝图（NORTH_STAR.md）](docs/blueprint/NORTH_STAR.md) | [开发协作总约定（AGENTS.md）](AGENTS.md) |
| 理解五层单向依赖矩阵、扩展原语、ABI 与状态机 | [五层架构与契约规范（ARCHITECTURE.md）](docs/architecture/ARCHITECTURE.md) | [ADR-0001 基线决策](docs/adr/ADR-0001-architecture-and-governance-baseline.md) |
| 查看当前推进阶段、验收清单与后续里程碑 | [小步演进路线图（ROADMAP.md）](docs/architecture/ROADMAP.md) | [ADR-0002 Day 0 门禁决策](docs/adr/ADR-0002-day0-guardrails-and-tier2-headless-verification.md) |
| 核对仓库元数据、CI 流水线与安全白名单规则 | [仓库标准声明（repo-standard.json）](.github/repo-standard.json) · [仓库元数据（meta.json）](meta.json) | [CI 工作流（ci.yml）](.github/workflows/ci.yml) · [测试夹具规范](tests/fixtures/README.md) |
| 查阅人员署名、AI 工具边界、第三方与资产许可台账 | [许可综合台账（ASSETS_LICENSES.md）](ASSETS_LICENSES.md) | [第三方声明索引（THIRD_PARTY_NOTICES.md）](THIRD_PARTY_NOTICES.md) |

## 许可协议与第三方致谢

- 本仓库第一方引擎源码、治理工具与原创文档按 **[GNU Affero General Public License v3.0（AGPL-3.0-only）](LICENSE)** 分发。
- 第三方软件组件与独立资产快速索引见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)（截至当前阶段未内嵌第三方代码或独立资产）。
- 开发与无头验证运行时生态致谢：[Godot Engine](https://godotengine.org/)（MIT License）与 [Python](https://www.python.org/) 标准库（PSF License）。
- 本项目为独立开源通用 RPG 引擎底座，与任何商业游戏作品无从属关系。
- **附加条款与资产规则**：本项目依据 GNU AGPLv3 第 7 条适用 [`LICENSE-ADDITIONAL_TERMS-zh-CN.md`](LICENSE-ADDITIONAL_TERMS-zh-CN.md)（英文参考译文：[`LICENSE-ADDITIONAL_TERMS-en.md`](LICENSE-ADDITIONAL_TERMS-en.md)，以简体中文完整版正文为准），对来源陈述、修改标识、禁止冒充、扩展模块有条件附加许可及项目标识边界作出补充说明；工程落地参考见 [`IMPLEMENTATION-GUIDE.zh-en.md`](IMPLEMENTATION-GUIDE.zh-en.md)，人员署名、AI 辅助工具、上游/第三方代码及独立美术字体与标识资产综合清单见 [`ASSETS_LICENSES.md`](ASSETS_LICENSES.md)。附加要求与第 9.5–9.6 款附加许可豁免均分别核实相应版权持有人有效授权，未取得该等授权的第三方或上游材料仍受其原有有效许可约束。
