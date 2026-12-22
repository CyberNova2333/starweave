# AGENTS.md —— Starweave · 星织 协作与持久化开发总约定

本仓库是 **Starweave · 星织**（`https://github.com/CyberNova2333/starweave`）的主开发仓：一个面向 **Godot 4.8** 的五层插件化通用 RPG 引擎底座（以 Undertale / UTY 风格实时像素探索与弹幕回合混合战斗为**第一适配宿主**，零维度核心面向通用 2D/3D RPG 平滑演进）。

---

## 一、新会话与上下文压缩恢复铁律（最高优先级）

> **强制规则**：任何新会话开始、切换目录接手开发，或发生上下文压缩后，**在提出任何方案或修改任何文件前，必须先按顺序完整读取以下 5 份持久化活文档**：
>
> 1. `AGENTS.md`（本文件：协作铁律、红线、工具链与提交规范）
> 2. `docs/blueprint/NORTH_STAR.md`（总目标、定位边界、非目标、待定决策与方向调整史）
> 3. `docs/architecture/ARCHITECTURE.md`（五层插件化架构图、插件生命周期与跨语言 ABI 契约、状态机、门禁流水线与目录映射）
> 4. `docs/architecture/ROADMAP.md`（极小步骤路线图、当前唯一推进中的小步与验收清单）
> 5. `docs/adr/ADR-0001-architecture-and-governance-baseline.md`（及 `docs/adr/` 下全部后续 ADR）

读取完成后，只围绕 `docs/architecture/ROADMAP.md` 中**当前唯一推进中的小步**开展工作；绝不依赖聊天记忆猜测目标，绝不跨步提前倾倒代码。

---

## 二、小步评审门禁与动态演进铁律

1. **首要原则（100% 可掌控）**：不只是把代码跑通，而是要让人类维护者对每一层架构、每个插件契约、每项取舍做到 100% 理解与掌控。
2. **先图后码，一次只做 1 小步**：
   - 每个模块或新步骤动代码前，先用 Mermaid 图 + 简明接口契约讲清“怎么拆、为什么这么拆、有什么取舍”，等维护者确认后再写代码。
   - 严禁跨步提前创建后续步骤的目录或业务代码。
3. **动态调整先改文档再改代码**：
   - 若实测或讨论发现更优设计或边界需要调整，必须先向维护者明确说明方案与代价；经确认后，**先更新活文档（`NORTH_STAR.md` / `ARCHITECTURE.md` / `ROADMAP.md`）并补记一条短 ADR，再改代码**。
4. **每步收尾汇报**：
   - 每完成 1 小步，汇报**架构对齐说明**（改动文件与架构层对应、实跑验证结果、是否有反哺蓝图的发现），更新 `ROADMAP.md` 状态，然后**停下来等维护者验收并确认进入下一步**。

---

## 三、已拍板的核心基线速览（详见 ADR-0001）

| 维度 | 已拍板结论 |
| :--- | :--- |
| **项目与插件代号** | `Starweave · 星织`；仓库 `CyberNova2333/starweave`；标准 Godot 插件目录 `addons/starweave/` |
| **定位口径** | 通用 2D/3D RPG 插件化引擎底座；Undertale / UTY 风格玩法是**第一适配宿主而非唯一目标** |
| **宿主基线** | **Godot 4.8 Standard**（原生支持 GDScript + GDExtension）；通过 `ClassDB + Variant` 最小公分母 ABI 保持对 Godot 4.8 .NET（C#）下游的兼容 |
| **混编与降级** | 首期全 GDScript + Tier 1 ABI 静态护栏 + Tier 3 契约一致性测试套；未来首选原生扩展语言预留 **Rust（`gdext`）**；**任何原生或第三方扩展槽位必须内置完整 GDScript `fallback`** |
| **许可证体系** | **`AGPL-3.0-only`** + 根目录附加条款 **v1.6.7-r4**（中文权威正文 `LICENSE-ADDITIONAL_TERMS-zh-CN.md`、英文参考译文 `LICENSE-ADDITIONAL_TERMS-en.md`、非规范性实施指南 `IMPLEMENTATION-GUIDE.zh-en.md`）+ 四分区台账 `ASSETS_LICENSES.md` |
| **工具链收敛** | 所有仓库校验、护栏与测试编排仅使用 **Python 3.10+ 标准库 + Godot 4.8 无头 CLI**；**严禁**为了校验脚本引入 Node.js / pnpm / `node_modules` |

---

## 四、仓库治理、提交、许可与安全规范

### 1. 语言与提交规范
- **语言**：文档、注释、报错信息与提交正文统一使用**简体中文**；代码标识符（文件名、类名、函数、变量、契约 ID、`StringName` 键）保持**英文**。
- **Conventional Commits**：标题格式 `type(scope): 中文描述`（总长度 ≤ 100 字符，如 `docs(blueprint): 落盘 Step 0 持久化架构蓝图`、`feat(kernel): 实现 PluginRegistry 拓扑排序`）；本地配置 `commit.template = .gitmessage.txt`；**不强制**校验 `Co-Authored-By`。
- **远端红线**：未经维护者明确授权，**严禁执行 `git push` 或改写远端历史**。

### 2. 作者身份、SSH 签名与密码学合规说明
- **作者、提交者与 SSH 签名**：使用维护者确认的仓库本地 Git 配置，不在共享指导中硬编码个人姓名、邮箱或本机密钥路径。保留历史中真实的 `Co-authored-by` 记录；新增协作署名须反映实际协作并经维护者确认，Agent 不得推测或机械沿用。许可与权属记录以 `ASSETS_LICENSES.md` 和 `meta.json` 为准，不得由 Git 角色或工具记录推定。SSH 签名沿用 `gpg.format = ssh` 与 `commit.gpgsign = true`，具体密钥路径仅保存在本地配置。
- **平台兼容例外说明**：由于 GitHub 平台当前不支持后量子（ML-DSA / SLH-DSA）SSH 提交签名密钥，此处仅针对 GitHub 提交签名与 SSH 传输沿用既有 Ed25519 密钥；**引擎自身未来若引入任何加密、签名或信任校验能力，必须严格采用后量子方案（如 ML-DSA 日常签名、SLH-DSA 托底签名、TLS 1.3 `X25519MLKEM768` 等）并杜绝静默降级**。

### 3. 许可声明与 `ASSETS_LICENSES.md` 合规（AGPLv3 + v1.6.7-r4）
- **源码声明**：后续创建的所有第一方自研源码文件（`.gd` / `.py` 等）头部须简明声明适用 `AGPL-3.0-only` 并指向根目录 `LICENSE-ADDITIONAL_TERMS-zh-CN.md`；**严禁**修改第三方 `addons/` 文件的原始许可头。
- **AI 工具边界（第 1.4 / 1.8 款）**：AI Agent / 自动化工具仅记录于 `ASSETS_LICENSES.md` 第二分区，**绝不**对其标注附加条款同意状态，也不以工具提交推断版权或授权。
- **第三方与独立资产（第 3.2 / 7.1 款）**：引入任何第三方代码、插件（如 `addons/` 下的 MIT 插件）、字体、贴图、音频或项目标识前，须在 `ASSETS_LICENSES.md` 第三或第四分区如实登记，并随包保留原始完整许可文本；第三方原始代码须标注 `[附加条款：不适用（遵循原上游许可证）]`。
- **元信息联动**：`meta.json` 需与项目定位、里程碑和 `additionalTermsConsent` 事实保持一致；`.github/repo-standard.json`（Step 1 建立）与双语 `README.md` / `README.en.md` 同步维护。

### 4. 公开仓库信息卫生红线
- 严禁提交真实姓名、学校/单位、精确地理位置、个人私密邮箱、手机号、私有服务器 IP、私有仓库名称或内容、密钥/令牌、以及任何本机绝对路径（例如操作系统用户家目录绝对路径）。
- 严禁提交 Godot 脏文件与运行缓存：`.godot/`、`*.tmp`、`*.tscn*.tmp`、`*.tres*.tmp`、`export_credentials.cfg` 与未经豁免的大体积二进制产物。
- 安全扫描白名单 `.repo-security-allowlist.json`（Step 1 建立）仅允许针对 `tests/fixtures/` 等公开测试夹具按精确 `sha256` + `reason` 登记。

### 5. GitHub Actions 规范（Step 1 起由 Tier 1 静态检查强制执行）
- 外部 Action 的 `uses:` 必须固定到 **40 位完整 commit SHA**（可附版本注释）。
- 工作流顶层显式声明最小权限 `permissions: { contents: read }` 与 `concurrency`；`actions/checkout` 必须显式配置 `persist-credentials: false`。
- 每个 job 必须显式声明 `name`：须为主谓或动宾短语（或最多两个此类短语以「和/及/与/并」连接），禁止顿号、逗号、分号、斜杠、竖线、`&`、`·` 或表达式。
- 步骤型 job 的 `timeout-minutes` 不得小于 15 分钟（推荐基线 20 分钟），不得靠紧贴耗时的超时值赌运气。

### 6. 本地与 CI 统一三层门禁（Step 1 落地）
- 一键接电：`python3 tools/setup_repo.py`
- 快速静态护栏：`python3 tools/check_all.py --fast`（Tier 1）
- 全量三层验证：`python3 tools/check_all.py`（Tier 1 静态护栏 + Tier 2 Godot 4.8 无头导入解析 + Tier 3 无头测试与契约一致性套件）
- 不得跳过本地 Git hooks（除非维护者明确要求且符合规范）。

---

## 五、当前阶段交接指引

- **当前状态**：Step 0 已验收；Step 1（Day 0 仓库标准元数据、双语 README、最小 `project.godot`、本地离线 Git Hooks 接电、`tools/check_all.py` Tier 1~3 门禁引擎、零依赖 GDScript 无头测试框架、`.github/workflows/ci.yml` 与 6 项真实负向拦截实测）已落盘完成，处于 `待确认` 状态，等待维护者审阅验收。
- **下一唯一小步**：`Step 2`（Layer 0 微内核与跨语言契约层：`addons/starweave/plugin.cfg`、`EngineHost`、`PluginRegistry`、四类扩展原语、`contracts/*` 与内核/ABI 单测）——详见 `docs/architecture/ROADMAP.md`。
- **动手前动作**：新会话接手后，请先重读上述持久化活文档与全部 ADR（含 `ADR-0001`、`ADR-0002`），确认 Step 1 验收状态，在 Step 2 动代码前先向维护者呈现 Layer 0 的类/序列图与契约接口设计并获得确认。
