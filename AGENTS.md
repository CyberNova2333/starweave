# Starweave · 星织协作约定

本仓库维护面向 Godot 4.8 Standard 的模块化 RPG 引擎底座。引擎通过 `addons/starweave/` 作为一个 Godot 插件包交付。内置模块直接使用原生机制，无需逐个注册为插件。

## 一、接手项目先读什么

新会话开始、切换目录接手开发或上下文压缩后，在提出方案或改文件前，按顺序完整读取以下资料。

1. `AGENTS.md`（本文件）规定协作和验证方式。
2. [北极星蓝图](docs/blueprint/NORTH_STAR.md)规定产品目标和五条长期约束。
3. [架构](docs/architecture/ARCHITECTURE.md)规定现行分层、运行方式与扩展边界。
4. [路线图](docs/architecture/ROADMAP.md)指定当前唯一小步和验收条件。
5. 从 [ADR-0001](docs/adr/ADR-0001-architecture-and-governance-baseline.md) 开始，按编号读完 `docs/adr/` 下的全部决策记录。先看每条的生效范围。被替代的内容只解释历史。

[ADR-0004](docs/adr/ADR-0004-native-modules-and-extension-boundaries.md) 已调整总体架构。旧原型的插件生命周期只用于理解历史。遇到分歧，指出具体矛盾及代价，用提问工具请维护者决定。

## 二、怎样推进一个小步

1. **先图后码。** 只做路线图当前小步。每个模块或新步骤动代码前，用 Mermaid 图和简短接口说明讲清谁调用谁、数据归谁、失败怎么办、为什么这样拆。等维护者确认后再写代码，不提前创建后续目录或业务代码。
2. **改方向先改文档。** 先说明取舍并取得确认，再同步蓝图、架构和路线图，补一条短 ADR，标明替代范围。最后才改实现。
3. **按影响范围复审并防止过度设计。** 有实质性代码变更时，交付前必须请独立只读子 Agent 审查变更及受影响的契约、调用方和组合行为，覆盖安全、性能、设计逻辑和边界。每次委派审查须明确传入当前生效 ADR、本轮目标、明确不支持的运行方式与阻塞判据；先判断某项能力是否应该存在再判断如何实现，测试服从已确认架构而不保护已取消的能力。每轮修复全部确认问题，复跑全量三层门禁，再独立复审，直到该范围没有新的有效问题。
4. **区分缺陷和新需求。** 已验收且未受影响的部分不反复重审。有证据表明依赖或行为受影响时纳入本轮。新增兼容需求、未来功能另行评审。范围收窄不减免全量门禁。拿不准时，先解释选项与代价，再用提问工具确认。
5. **完成后停下验收。** 更新路线图，说明每处变更对应哪一层、实际验证结果和需要反馈给蓝图的发现。等维护者验收并明确进入下一步。不要把总体设计获批当作实现获批。

### 反复修改时先核对需求

同一条用户消息下反复修改同一批源码时，先说清实际玩法或工程需求、违反的现行约定，以及 Godot 自带的机制为什么不够。测试也要有需求依据。不要为了复核这条提醒再派一轮审查。

- 收到一级提醒时核对目标，二级时先简述依据及更简单的做法。三级时完成必要收尾，暂停同范围修改和派审，报告已完成、仍未满足的验收条件和需要维护者决定的取舍。保留现场，等维护者回复。暂停期间不得宣布通过，恢复后仍须完成原有门禁和独立复审。
- [原生钩子和手动登记](tools/REWORK_GUARD.md)二选一。已启用钩子时不要再用命令登记，钩子识别不了派审时自行核对复审轮数。没有钩子时，首次需要登记再用 `python3 tools/rework_guard.py start` 取得编号。每轮复审修正后、再次派审前，运行 `python3 tools/rework_guard.py review <编号> <本轮改过的源码路径...>`。新用户消息换编号，不能运行命令时按同一规则自行计数。

## 三、工具链与文档分工

- 日常开发与三层门禁使用 Python 3.10+ 标准库和 Godot 4.8 无头 CLI。普通创作和试玩不要求原生编译链或 .NET。首版 Rust 样例单独验证。
- Step 3 起随公开功能编写用户指南，Step 5 用 VitePress 独立发布。Node.js、pnpm 和 `node_modules` 只用于站点，不进入引擎、插件包、仓库检查或三层门禁。
- 工程决定写在 `docs/`，使用方法写在产品文档。相同内容维护一份，其他地方用链接引用。定位和里程碑变化时同步双语 README 与项目元数据。

## 四、仓库治理、提交、许可与安全规范

### 1. 语言、命名与提交规范
- **语言**：工程文档、注释、报错信息与提交正文统一使用**简体中文**，双语入口另附英文版本；代码标识符（文件名、类名、函数、变量、契约 ID、`StringName` 键）保持**英文**。
- **通用命名红线**：项目中**禁止**在非必要之处使用项目名 `starweave` / `Starweave`（包括但不限于文件名、类名、函数名、方法名、变量名、常量与内部测试标识等）；除确属必要之处（如标准 Godot 插件根目录 `addons/starweave/`、仓库/元数据与文档正式名称、许可声明等）外，一律使用表达语义职责的**通用命名**。
- **Conventional Commits**：标题格式 `type(scope): 中文描述`（总长度 ≤ 100 字符，如 `docs(blueprint): 落盘 Step 0 持久化架构蓝图`、`feat(kernel): 支持按标识选择策略`）；本地配置 `commit.template = .gitmessage.txt`；**不强制**校验 `Co-Authored-By`。
- **远端红线**：未经维护者明确授权，**严禁执行 `git push` 或改写远端历史**。

### 2. 作者身份、SSH 签名与密码学合规说明
- **人类作者与提交者**：`CyberNova <295488275+CyberNova2333@users.noreply.github.com>`，启用 SSH 提交签名（`gpg.format = ssh`、`user.signingkey = ~/.ssh/id_ed25519_github`、`commit.gpgsign = true`）。
- **平台兼容例外说明**：由于 GitHub 平台当前不支持后量子（ML-DSA / SLH-DSA）SSH 提交签名密钥，此处仅针对 GitHub 提交签名与 SSH 传输沿用既有 Ed25519 密钥；**引擎自身未来若引入任何加密、签名或信任校验能力，必须严格采用后量子方案（如 ML-DSA 日常签名、SLH-DSA 托底签名、TLS 1.3 `X25519MLKEM768` 等）并杜绝静默降级**。

### 3. 许可声明与 `ASSETS_LICENSES.md` 合规（AGPLv3 + v1.6.7-r4）
- 根目录附加条款以 `LICENSE-ADDITIONAL_TERMS-zh-CN.md` 为准，`LICENSE-ADDITIONAL_TERMS-en.md` 为参考译文，`IMPLEMENTATION-GUIDE.zh-en.md` 为非规范性指南。
- **源码声明**：后续创建的所有第一方自研源码文件（`.gd` / `.py` 等）头部须简明声明适用 `AGPL-3.0-only` 并指向根目录 `LICENSE-ADDITIONAL_TERMS-zh-CN.md`；**严禁**修改第三方 `addons/` 文件的原始许可头。
- **AI 工具边界（第 1.4 / 1.8 款）**：AI Agent / 自动化工具仅记录于 `ASSETS_LICENSES.md` 第二分区，**绝不**对其标注附加条款同意状态，也不以工具提交推断版权或授权。
- **第三方与独立资产（第 3.2 / 7.1 款）**：引入任何第三方代码、插件（如 `addons/` 下的 MIT 插件）、字体、贴图、音频或项目标识前，须在 `ASSETS_LICENSES.md` 第三或第四分区如实登记，并随包保留原始完整许可文本；第三方原始代码须标注 `[附加条款：不适用（遵循原上游许可证）]`。
- **元信息联动**：`meta.json` 需与项目定位、里程碑和 `additionalTermsConsent` 事实保持一致；`.github/repo-standard.json` 与双语 `README.md` / `README.en.md` 同步维护。

### 4. 公开仓库信息卫生红线
- 严禁提交真实姓名、学校/单位、精确地理位置、个人私密邮箱、手机号、私有服务器 IP、私有仓库名称或内容、密钥/令牌、以及任何本机绝对路径（例如操作系统用户家目录绝对路径）。
- 严禁提交 Godot 脏文件与运行缓存：`.godot/`、`*.tmp`、`*.tscn*.tmp`、`*.tres*.tmp`、`export_credentials.cfg` 与未经豁免的大体积二进制产物。
- 安全扫描白名单 `.repo-security-allowlist.json` 仅允许针对 `tests/fixtures/` 等公开测试夹具按精确 `sha256` + `reason` 登记。

### 5. GitHub Actions 规范
- 外部 Action 的 `uses:` 必须固定到 **40 位完整 commit SHA**（可附版本注释）。
- 工作流顶层显式声明最小权限 `permissions: { contents: read }` 与 `concurrency`；`actions/checkout` 必须显式配置 `persist-credentials: false`。
- 每个 job 必须显式声明 `name`：须为主谓或动宾短语（或最多两个此类短语以「和/及/与/并」连接），禁止顿号、逗号、分号、斜杠、竖线、`&`、`·` 或表达式。
- 步骤型 job 的 `timeout-minutes` 不得小于 15 分钟（推荐基线 20 分钟），不得靠紧贴耗时的超时值赌运气。

### 6. 本地与 CI 统一三层门禁
- 一键接电：`python3 tools/setup_repo.py`
- 快速静态护栏：`python3 tools/check_all.py --fast`（Tier 1）
- 全量三层验证：`python3 tools/check_all.py`（Tier 1 静态护栏 + Tier 2 Godot 4.8 无头导入解析 + Tier 3 无头测试与契约一致性套件）
- 不得跳过本地 Git hooks（除非维护者明确要求且符合规范）。
