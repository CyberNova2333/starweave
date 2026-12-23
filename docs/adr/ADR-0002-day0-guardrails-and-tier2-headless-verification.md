# ADR-0002：确立 Step 1 仓库治理细则、Tier 2 无头导入校验与渲染器/CI 供应链基线

- **日期**：`2026-12-22`
- **状态**：已拍板（Accepted）
- **决策者**：CyberNova（项目作者与维护者）
- **关联文档**：`docs/blueprint/NORTH_STAR.md`、`docs/architecture/ARCHITECTURE.md`、`docs/architecture/ROADMAP.md`、`docs/adr/ADR-0001-architecture-and-governance-baseline.md`

---

## 一、背景

在 Step 1（Day 0 仓库规范、离线本地 Hooks 与三层门禁骨架）正式落盘前的「先图后码」评审中，需对 4 项具体工程边界作出明确拍板，确保本地与 CI 门禁具备零漂移、低误报与最小供应链暴露面。

---

## 二、决策内容与取舍

### 1. `.github/repo-standard.json` 与 `meta.json` 的 `category` 枚举独立
- **决定**：`.github/repo-standard.json` 按仓库标准 v1 使用 `category: "framework"`，根目录 `meta.json` 按个人主页规范保留 `category: "media-engine"`；Tier 1（`GOV-001`）仅强校验两者共享事实字段（`repository` 与 `license`）。
- **取舍**：避免两套外部消费侧枚举相互绑死，同时守住仓库标识与许可证的一致性底线。

### 2. Tier 2 升级为 `godot --headless --import --path .` + 全量第一方 `.gd` 编译校验
- **决定**：经核实本机 `Godot 4.8.stable` 原生支持 `--headless --import --path .`（隐含 `--editor` 且等待完整资源与全局类导入结束后才退出），Tier 2 统一执行：
  1. `godot --headless --import --path .`（验证工程与资源无损导入）；
  2. 单进程无头加载并编译校验仓库内全部第一方 `.gd` 文件（排除第三方 `addons/` 与非脚本夹具），捕获未被任何场景引用的孤立脚本中的 `SCRIPT ERROR` / `Parse Error`。
- **取舍**：相比仅运行 `--headless --editor --quit --path .`，在冷缓存 CI 环境下更稳定且消除孤立 `.gd` 漏检盲区。

### 3. 反模式黑名单（`ANTI-001` ~ `ANTI-008`）零行内豁免
- **决定**：Step 1 起对 8 条反模式规则实行**全部硬阻断，不预留行内注释豁免口子**。若未来出现合理个案或静态扫描误报，统一通过收紧与精确化 `tools/checks/antipatterns.py` 规则解决，而非在业务源码中压制告警。
- **取舍**：彻底防止 AI 编程助手或赶工提交顺手滥用 ignore 注释造成破窗；代价是遇到合理例外时需同步维护静态检查器代码。

### 4. 引擎仓宿主 `project.godot` 渲染器与 CI 获取 Godot 4.8 方式
- **决定**：
  - 引擎仓根目录 `project.godot` 默认渲染器采用 **`gl_compatibility`**（OpenGL 3.3 / OpenGL ES 3.0 / WebGL 2.0），面向 Step 1–5 的 2D 像素沙盒、低配开发机/虚拟机与潜在 Web 导出实现最高兼容；下游独立游戏仓拥有各自 `project.godot`，可自由选用 `forward_plus` 或 `mobile`。
  - `.github/workflows/ci.yml` 仅使用固定 40 位完整 commit SHA 的 `actions/checkout` 与 `actions/setup-python`，**不引入第三方社区 Godot 安装 Action**；Godot `4.8.stable` Linux 二进制直接从 Godot 官方 GitHub Releases 下载，并执行固定 **SHA-256 与 SHA-512** 双哈希强校验。
- **取舍**：消除额外第三方 Action 供应链风险；未来升级 Godot 小版本时需在 `ci.yml` 中同步更新官方下载 URL 与对应哈希值。

---

## 三、后续影响

- `tools/checks/repo_governance.py`、`tools/checks/antipatterns.py`、`tools/check_all.py` 与 `.github/workflows/ci.yml` 严格遵循本 ADR 实现。
- 日常命令见[协作约定](../../AGENTS.md)。[ADR-0004](ADR-0004-native-modules-and-extension-boundaries.md) 保留三层门禁，Rust 样例验证和 VitePress 发布独立运行。
