# ADR-0019 · 首版发布前三批交付边界、双扩展点 Rust 混编验证与签名预检约定

2026-12-30（2026-12-31 批 P3c、批 P3 整体与首版发布前 P1–P3 仓库内工程工作全部正式验收） · 已采纳（批 P1、批 P2、批 P3a、批 P3b、批 P3c 及 P1–P3 仓库内工程工作均已正式验收；阶段 C 外部正式发布待讨论与独立授权） · 维护者 CyberNova

> **生效范围**：本条确立首版 `0.1.0` 发布前阶段的三批顺序（`P1 → P2 → P3`）、双扩展点 Rust / GDExtension 验证边界、L3 `DamageFormulaPolicy.is_valid_formula()` 极小签名加固，以及面向 P2/P3 的候选发布包、四端跨平台环境预验与横竖屏职责分界。[ADR-0001](ADR-0001-architecture-and-governance-baseline.md) 至 [ADR-0018](ADR-0018-step5e-bilingual-docs-site-and-central-snapshot.md) 既有约束继续有效；本条不改变 L0/L1/L2/L4 既有公开契约，不把 L3 整体升格为正式跨语言 ABI，亦不要求 Rust 样例承担四平台生产级发行责任。

## 背景

Step 0 至 Step 5 的仓库内工程建设已全部正式验收。进入首版发布前验证阶段前，维护者确认了四项核心决策（`A1` 双 Rust 扩展点、`A2` Linux/Windows 11/macOS 三桌面端 + Android 模拟器预验与真机签收、`A3` 三批推进、`A4` 首版 `0.1.0` 插件包与沙盒分离交付），并通过外部独立复审同步明确了六项定向设计纠偏与六项补充验收要求。

## 决定与代价

### 1. 三批均衡推进与候选发布包一致性（P1 → P2 → P3）

- **批 P1（双扩展点 Rust / GDExtension 真实混编验证与最小签名加固）**：在 `addons/starweave/` 之外以独立样例工程 `samples/rust_extensions/`（`godot` / `gdext` `=0.5.6`，`api-custom` + `lazy-function-tables`，对齐本机 Godot `4.8.stable`）同时实现两个小型 `RefCounted` 样例类：`RustDamageFormula`（L3 伤害公式策略）与 `RustFileSaveStorage`（L0 文件存储后端），通过既有 `ImplementationSet` → `EngineHost` → `GameRuntime` → `BattleRunner` / `SaveRepository` 正式扩展路径验证，随后在隔离环境物理移除 `.gdextension` 与动态库复验纯 GDScript 默认回退。
- **批 P2（首版 `0.1.0` 候选插件发布包与干净工程交付）**：以 `addons/starweave/plugin.cfg`（`0.1.0`，与 `GameRuntime.engine_version` 对齐）为插件发行版本唯一权威来源，使用纯 Python 3.10+ 标准库 [`tools/build_release_package.py`](../../tools/build_release_package.py) 从实际允许的插件源码目录动态收集内容（禁止仅靠 Git 跟踪列表或写死文件总数门禁）、打包时原样注入 `LICENSE`、两份附加条款、`ASSETS_LICENSES.md`、`THIRD_PARTY_NOTICES.md` 与轻量中英双语发行说明（源码内不维护第二份副本），生成根目录直接为 `addons/starweave/` 的字节确定性归档 `dist/starweave-addon-0.1.0.zip` 与伴随 `.sha256`（仅用于完整性核对，不冒充密码学数字签名），并区分独立归档结构校验与逐文件源码一致性校验（附动态 `source_state` 记录）。交付承诺界定为：空白工程开箱安装；已有工程在 `res://addons/starweave/` 与全局 `class_name` 无冲突时正常安装（不覆写根目录 `README`/`LICENSE`/`project.godot` 与其他插件，仅主动启用编辑器插件时正常更新 `[editor_plugins]`）；已有旧版或自改 `addons/starweave/` 须按「备份 → 完整移除 → 干净替换」升级而非盲目合并。随包双语说明中的 `v0.1.0` 远程 GitHub 指南链接在 P2 阶段先核对包内相对链接与本地对应指南路径及锚点，**实际外部远程可访问性明确列为正式公开发布前的必要检查项**。普通开发/运行与三层门禁在无 Rust、无 Node.js 环境独立验证，双语产品文档检查继续由现有 Node.js 工具独立执行，真实图形编辑器与可见窗口验证由 [`tools/verify_release_package.py`](../../tools/verify_release_package.py) 独立运行而不进入 `tools/check_all.py`。根级发布输出目录 `/dist/` 仅在仓库根目录受 `.gitignore` 与 `SEC-004` 隔离，不误伤子目录内合法测试夹具。
- **批 P3（四端跨平台实测与发布准备收口）**：基于与候选发布包内容一致的插件导出同一份中性沙盒至 Linux、Windows 11、macOS 与 Android APK。Windows 11 与 macOS 虚拟机在正式玩法验收前先做最小图形能力预验，如实记录渲染路径与环境边界；明确区分引擎底层/默认 UI/虚拟触控对横竖屏与安全区的适配承诺与沙盒自身横屏优先视觉设计（不得未经确认将横竖屏适配收窄为横屏双向旋转）；若 P3 触发插件源码修复须重打候选包并复验受影响路径。最终明确区分仓内完成项、模拟器/VM 验证项、物理真机签收项及需维护者另行授权的提交/推送/发布/中央文档站上线操作。

### 2. 双扩展点职责边界与三维度混编验收（纠偏一、三）

- **Rust 存储后端严格止步于 `SaveStorageContract` 五个存储方法**：`RustFileSaveStorage` 仅实现 `read_bytes`、`write_bytes_atomic`、`exists`、`remove`、`list_keys(prefix = "")` 与真实文件原子写、安全键/符号链接防护及跨进程持久化；信封编解码、Schema 版本、`.bak` 备份、迁移、防损与内容包兼容判断全部由既有 L1 `SaveRepository` 统一承担，不在 Rust 中复制第二套存档系统。须验证 Rust↔GDScript 同目录双向读写与跨进程重启恢复，不引入专属于 Rust 的第二套存档格式。
- **伤害公式混编拆分为三维度验证**：
  1. **契约一致性**：相同输入下默认 GDScript `DamageFormulaPolicy` 与 `RustDamageFormula`（默认偏移 `0`）产出一致结果与错误语义；
  2. **实际调用证据**：仅在 Rust 样例内部保留轻量调用计数/最近输入记录，经真实 `GameRuntime` + `BattleRunner` + 双战斗模式证明确实调用了所选实现，不向正式引擎添加专用调试接口或统计分支；
  3. **玩法替换能力**：通过样例自身可选差异化参数（如固定加成）产生可区分的合法伤害，验证真实 HP 变化与统一结算，且逐场在 `&"rust_formula"` 与 `&""` 之间往返切换（不重建 `ImplementationSet` 或重启 `EngineHost`）；暴击标记在公式契约与支持 `timing_multiplier` 的弹幕战斗中验证，不强行给最小决斗增加暴击系统。
- **保护移除扩展后的既有错误契约**：正常默认装配后遭遇点名不存在的伤害公式返回 `ERR_DOES_NOT_EXIST`；存档操作点名不存在的后端返回 `CODE_INVALID_BACKEND`（`ERR_UNAVAILABLE`）；未提供 `damage_formula_set` 却指定非空 `default_damage_formula_id` 返回 `ERR_INVALID_PARAMETER` 并附 `MISSING_FORMULA_SET` 诊断。

### 3. `DamageFormulaPolicy.is_valid_formula()` 极小签名预检（纠偏二）

- 在 L3 [DamageFormulaPolicy](../../addons/starweave/engine/modules/combat/public/damage_formula_policy.gd) 新增静态方法 `is_valid_formula(candidate: RefCounted) -> bool`，对标 L0 `SaveStorageContract.is_valid_backend()`，以 Godot 4.8 实际可调用性为依据：
  - 接受 `DamageFormulaPolicy` 子类、真实 GDExtension `RefCounted` 实现及合法鸭子类型脚本；
  - 核验存在非静态 `compute_damage` 方法、支持 1 参调用（`min_args <= 1`，且 `total_args >= 1` 或具备 `METHOD_FLAG_VARARG`），**保留额外可选参数（如 `bonus: int = 0`）、可选首参及 `Variant` 参数**；
  - 若首参声明具体类型须为普通无约束 `TYPE_DICTIONARY` 或 `TYPE_NIL`（`Variant`）；通过官方常量 `PROPERTY_HINT_DICTIONARY_TYPE` 识别并提前拒绝运行时无法接收普通 `Dictionary` 的类型化字典输入（如 `Dictionary[String, Variant]`、`Dictionary[String, int]`），同时保留普通 `Dictionary` 输入 + 类型化字典返回值、无返回注解与 `Variant` 返回的合法用法；若声明显式不兼容的非空返回类型或 GDScript `-> void` 则提前拒绝；
  - 仅在 [BattleRunner.bind_damage_formula_set()](../../addons/starweave/engine/modules/combat/public/battle_runner.gd)（绑定默认候选）、`BattleRunner.start_battle()`（选择具名候选）与 [BattleSession.start()](../../addons/starweave/engine/modules/combat/public/battle_session.gd)（开战前）执行一次预检，**绝不在每次攻击或每颗弹幕命中时扫描方法列表**；运行期仍保留 `_compute_damage_safe()` 对真实返回字典的完整核验。
- 不为此建立通用反射框架、契约描述语言或跨语言 ABI 检查平台，也不将 L3 迁入 L0。

### 4. 工具链隔离与最小治理加固

- 明确区分**目标 A**（默认纯 GDScript 引擎与中性沙盒四端跨平台验证）与**目标 B**（在明确记录的真实构建运行环境中验证双 Rust 扩展点互操作与移除回退），不将目标 B 扩大为 Rust 四端二进制发行矩阵。
- `samples/rust_extensions/` 保留 `.gdignore`，不进入 `addons/starweave/` 与 `tools/check_all.py`；混编由独立入口 `tools/verify_rust_extension.py` 衔接 `GODOT_BIN` / `GODOT4_BIN` 单独运行。
- 在 `.gitignore` 与 `SEC-004`（[security_hygiene.py](../../tools/checks/security_hygiene.py)）针对性拦截 Rust 样例构建目录 `samples/rust_extensions/target/` 与原生动态库产物（`*.so`、`*.dll`、`*.dylib`），补齐正反例测试，不扩张为通用多语言资产治理系统。

### 5. 批 P3 导出隔离与交付材料完整性补充验收要求（权威记录）

除 §1 已确立的四端图形能力预验、横竖屏与安全区适配、Android 物理真机签收及候选发布包一致性外，批 P3 实施与验收须同步满足以下两项边界（本记录为权威来源，路线图等处直接引用，不重复扩写）：

1. **编辑器工具与游戏导出环境隔离**：引擎开发插件包允许包含必要的原生编辑器工作台、Dock、Inspector 辅助及其依赖；最终游戏运行与中性沙盒试玩导出产物不得依赖编辑器专属类、`EditorPlugin`、工作台 Dock 或开发环境才能启动。须核查真实导出产物中的资源范围与实际运行行为，优先依托 Godot 原生导出配置与既有目录边界隔离无运行期用途的编辑器内容，不破坏运行期必需的公开资源或辅助代码，不另建第二套导出器、运行时编辑器模拟层或专用打包系统。
2. **实际交付产物的许可及必要材料完整性**：按实际分发的代码、素材和第三方组件确定随包材料；核对沙盒像素图集、音频等第三方资产许可及说明，特别注意 Godot 对 `.txt` 等非资源文件的导出机制，验收须检查真实可交付产物及其随附文件（允许置于包内或合法、明确、随包提供的外部说明目录），不得仅凭源码仓库存在替代核验。纯净插件包不携带无关沙盒素材本体，文档站前端依赖与素材严禁进入引擎运行时，继续遵循 `ASSETS_LICENSES.md`、`THIRD_PARTY_NOTICES.md` 与现行许可规范。

### 6. 批 P3c 最终交付范围、正式应用身份、许可载体与签名例外锁定（2026-12-31）

经外部独立架构审查与维护者拍板，批 P3c 采用单一正式验收批次、三个内部阶段连续推进（阶段一：发行输入定稿、沙盒许可视图与候选构建 → 阶段二：维护者签名交接与 Android 物理真机签收 → 阶段三：发布准备归档与验收收口），并锁定以下具体边界：

1. **正式发行物与硬件缺口边界**：首版 `0.1.0` 对外公开分发核心插件包 `starweave-addon-0.1.0.zip` 与相互独立的四端中性沙盒试玩产物（Linux `x86_64` Release、Windows `x86_64` Release、macOS Universal Release Ad Hoc 及 Android `arm64-v8a` Release APK）。Windows 产物明示未经过商业 Authenticode 签名；macOS 产物明示采用未公证的 Ad Hoc 签名、首次运行系统提示及“仅完成 Intel Sequoia VM 预验、未实测实体 Mac / Apple Silicon / CoreAudio”；Linux 实体手柄与 macOS 实体音频硬件作为公开已知硬件待验边界，不阻断 `0.1.0` 亦不冒充已验证；Android 物理真机签收仍为必要条件。
2. **正式应用身份与签名边界**：正式沙盒应用标识固定为 `io.github.cybernova2333.starweave.sandbox`（Android `application_id` 与 macOS `bundle_identifier`）、显示名 `Starweave Sandbox`、版本 `0.1.0` / `versionCode = 1`，复用仓内既有原创矢量图标 `samples/sandbox/assets/icon.svg`（同源复制自 `docs-site/public/favicon.svg`）；同源临时 `orientation=6` 自动旋转验证包使用独立包名 `io.github.cybernova2333.starweave.sandbox.orient6`，仅用于本地真机验收、绝不对外分发，继续沿用已批准的本机 `RSA-2048` 调试签名例外。Android 正式发行主包（`orientation=4`）采用官方 `android_release.apk` 模板（`arm64-v8a`、`debuggable=false`），正式发布私钥归维护者控制与保管，通用无密钥构建脚本不持有任何正式签名私钥；首版实际本地受控签名（ECDSA P-256 / `SHA256withECDSA`，v2+v3）由维护者明确授权在受控本地环境代办（因 Android APK Signature Scheme v2/v3 不支持后量子算法，该传统签名作为明确说明的平台格式例外，仅限此正式 APK，不扩展至引擎自身）。维护者已批准在阶段 C 沿用既有 `Ed25519` SSH 身份签署 `v0.1.0` 附注标签（`git tag -s v0.1.0`），该兼容例外严格限定于已批准的 Git 提交/标签签名与 SSH 传输，绝不扩展至引擎自身密码学能力；并须以维护者独立确认的公钥或指纹建立本地 `git verify-tag` 验证依据，不以签名命令退出码为 `0` 等同于验签通过，亦不预先承诺远端平台必然显示 `Verified`。经最终真机复验签收的正式已签名 APK 原件直接作为后续对外分发依据，签后绝不改包或破坏签名。
3. **沙盒离线许可只读视图、平台增量声明与材料生成顺序**：仅在 `samples/sandbox/` 标题页增加极简原生「许可与声明」只读视图（复用既有 `TitleOverlay`、`ScrollContainer`、`&"title"` 焦点上下文及 Godot 原生 `Engine` 许可 API，不将发行游戏许可展示扩张为 L0–L4 引擎模块），确保单 APK 与桌面端均无需联网或拆包即可完整离线阅读项目许可、附加条款、素材声明及 Godot 运行时第三方正文；桌面发行归档顶层同时提供明文 `LICENSES/` 与对应源码获取说明。针对 Godot `4.8.stable` 官方 Android 导出模板额外分发的运行时组件（`libc++_shared.so` 含经 LLVM 21 上游核对的逐字 LLVM 例外全文、AndroidX Jetpack、Kotlin Standard Library `2.1.21` 含 `kotlin.time.Instant` ThreeTenBP 派生代码逐字 BSD 三条款与 `kotlin.math` Boost 1.0 逐字原文、`kotlinx.coroutines 1.6.4` 含上游 `license/NOTICE.txt` 逐字原文、JetBrains Annotations 及 `classes.dex` 传递类，因模板 `build.gradle` 排除了 `META-INF/LICENSE` 与 `META-INF/NOTICE` 且 `Engine` API 不含这些 Android 专属条目），仅在 Android 沙盒发行范围内随包提供 `samples/sandbox/assets/LICENSES/ANDROID_TEMPLATE_NOTICES.txt`（并在 Android 端「许可与声明 → Godot与第三方」离线可读，可选伴随 `LICENSES.zip` 同步附带），不污染纯净核心插件包或桌面归档。遵守“先定稿许可与发行说明 → 再重打候选插件包并与 P2 历史验收基线（`SHA-256 = 249c60e8dd4d54c813adc883fe3ff85b0adad9c4fc39772d46f6f29eba317cdb`）逐文件对比差异 → 再基于定稿候选内容导出四端沙盒”的顺序，严格区分「插件源码未变」「插件行为未变」「构建输入一致」「同轮三端 PCK 一致（跨轮 Godot 生成的 `game_runtime.scn` / `uid_cache.bin` 可有差异）」与「最终签收归档的确切 SHA-256」。仓库提供无密钥的公开沙盒导出脚手架与构建说明，确保 AGPLv3 对应源码与可复现构建信息可随版本取得，不依赖维护者本机临时目录。
4. **阶段 C 与首版后续演进治理边界**：① 首版 `0.1.0` 公开后进入 `0.2.0` 开发（须另行授权）时，`addons/starweave/plugin.cfg` 切换至 `0.2.0-dev`（承担开发发行标识与预发行打包拦截），而 `GameRuntime.engine_version` 切换至 `0.2.0`（因运行期 `PackMerger.parse_semver()` 仅接受三段纯数字 SemVer，严禁将其设为带预发行后缀的 `0.2.0-dev`）；② 未来 GitHub Actions 正式签名工作流默认保持 `permissions: { contents: read }` 最小只读权限、受保护 Environment、人工审批、非普通 `push`/`pull_request` 触发与 40 位固定 Action SHA，仅产出经核验的受控交付物（上传先保留人工执行，或后续单独评审最小权限例外），禁止提前赋予 `contents: write` 或弱化 `GOV-005`；③ 中央文档站正式上线与未来 CI 签名工程均与 `0.1.0` 首版公开及 `0.2.0` 设计讨论解耦。

## 对既有决定的影响

| 记录 | 关系说明 |
| --- | --- |
| [ADR-0001](ADR-0001-architecture-and-governance-baseline.md) / [ADR-0004](ADR-0004-native-modules-and-extension-boundaries.md) | 正式落实首版发布前独立 Rust (`gdext`) 真实混编验证与日常纯 GDScript 工具链隔离承诺 |
| [ADR-0008](ADR-0008-step4-exploration-and-combat-boundaries.md) | 保持 `DamageFormulaPolicy` 留在 L3 模块并保留跨语言友好签名，增补与 `SaveStorageContract.is_valid_backend()` 对齐的轻量签名预检 |
| [ADR-0018](ADR-0018-step5e-bilingual-docs-site-and-central-snapshot.md) | 保持已验收文档站实现与中央站外部发布边界不变，仅按需同步指南中的混编验证说明 |
