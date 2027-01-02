# Starweave · 星织开发路线

2027-01-01 · 按层推进，每次只做一个经确认的小步。状态使用 `待讨论`、`待确认`、`进行中`、`已验收`、`已调整`。同时最多一项进行中。

## 当前唯一小步 · 品牌标识与网页预览流水线（首次公网验证已完成，折叠织带版待签收）

Step 0 至 Step 5 与首版发布前 **批 P1、批 P2、批 P3a、批 P3b、批 P3c（批 P3 整体及 P1–P3 全部仓库内工程工作）均已正式验收通过**（锁定决定见 [ADR-0019](../adr/ADR-0019-prerelease-rust-interop-and-delivery-boundaries.md) §6）。维护者于 2027-01-01 确认 [ADR-0020](../adr/ADR-0020-brand-identity-and-web-preview-boundaries.md)，随后追加确认 [ADR-0021](../adr/ADR-0021-central-docs-snapshot-and-commit-body-standard.md)（中央站参考兄弟项目机制接入、提交正文规范与历史正文重写）。本轮已交付「双方织星」透明母版（B 方案「折叠织带」）及 README、文档站与网页试玩的同源图标。`https://starweave.cbnv.me/` 网页试玩（共享文档站主题外壳、玩家精简首页、独立 `sources/` 源码许可子页、`game/` 单线程 Web 沙盒）；按兄弟项目机制接入 `https://docs.cbnv.me/starweave/` 中央文档站自动快照与专用 App 通知回执；51 条不合规历史正文按授权重写（树不变、双端 `--force-with-lease` 同步）并改用分段正文。上文的推送和公网验证记录对应当时的部署。折叠织带版改写了品牌提交及后续快照，线上版本以对应部署回执为准。本小步停在 **`待确认`**，交由维护者签收后再恢复阶段 C 正式外部发布步骤。

### 验收条件与不变边界

- **品牌落位**：`brand/` 保存透明 SVG/PNG 母版、色彩与生成来源说明及 `.gdignore`；中英 README 顶部、文档站导航 Logo、首页 Hero、favicon 与 touch 图标使用同源派生；`A-06` 保留为原沙盒图标，新标识与字体分别按许可登记。
- **原生零漂移与标签基线**：`addons/`、`plugin.cfg`、原生 `project.godot`、`samples/sandbox/` 和 `tools/export_sandbox_release.py` 不改；冻结候选 ZIP 与冻结发行摘要不变，三套原生构建输入对照保持桌面 `258/260`、Android Release 与 `orient6` 各 `259/260`。因根级 `ASSETS_LICENSES.md` 与 `THIRD_PARTY_NOTICES.md` 会被打包注入，台账合规更新后 main 对旧 ZIP 的 `--verify-source` 仅这 2 个注入项不同（`212/214` 相同，`addons/` 207 个源码文件零差异）；`v0.1.0` 标签若沿用冻结 ZIP 必须选在已验证 `214/214` 的台账未变提交（功能历史整理后 `b53d79ac46b55125106fa846d404ceab5358e47e` 已实测通过，其 tree 与旧 `c9996113d2` 完全相同），标签本身仍待另行授权。
- **真实 Web 可玩**：单线程、无 GDExtension 的 Web 导出在 `game/` 输出；隔离工程开启 ETC2/ASTC 并使用已登记的 OFL CJK 子集解决 Web 中文方框。桌面键盘完成开始、移动、存档、跨重载持久化、读档（回存位置与备份证据）和许可视图翻页检查；触控上下文以真实 `touchscreen.tap` 完成落地页进入、开始游戏与虚拟 `C` 键打开菜单，两者均为零页面与 console error。
- **安全与权限**：网页预览工作流只手动触发，默认不部署；`GOV-005` 只放行指定 `deploy` Job 的 `contents: read`、`pages: write`、`id-token: write`，工具测试覆盖反例。预览 Pages 自定义域名、证书、HTTPS 与首次公网部署已完成；中央文档站按 [ADR-0021](../adr/ADR-0021-central-docs-snapshot-and-commit-body-standard.md) 采用与兄弟项目一致的来源快照自动发布机制（替代 `DOCS_SNAPSHOT_ENABLED` 变量门槛与首版 Release 后再接入的顺序）。
- **交付口径**：完成全部本地与线上验证并经独立只读复审后，路线图状态置为 `待确认` 等待维护者签收，不由实现方自行标为 `已验收`。`v0.1.0` 标签、GitHub Release 正式公开、正式签名 CI 与 `0.2.0` 施工仍需另行授权；中央文档站按 ADR-0021 接入。

## 阶段 C 外部发布状态（发布准备已验收，实际执行待授权）

阶段 C 发布准备已完成定向纠偏、真实 Git 提交归档演练和全量复验。仓库整理后的功能提交已经真实执行 `git commit` 并推送到 GitHub 与 CNB（含按维护者授权重写的 51 条非规范正文历史，经 `--force-with-lease` 同步双端，提交树不变）；尚未执行的是 `v0.1.0` 附注标签、正式 GitHub Release 创建与产物上传、GitHub Secrets/Actions 正式签名流水线启用，以上均须维护者对实际执行范围另行明确授权。中央文档站接入已由维护者按“参考其他项目的做法”另行授权，执行顺序见 [ADR-0021](../adr/ADR-0021-central-docs-snapshot-and-commit-body-standard.md)。

> 状态区分：**首版原生发行候选与发布准备已验收**，但**阶段 C 正式外部发布尚未执行**——六份最终拟公开发行原件保持冻结不重建不重签（历史构建输入对照如实记录为桌面 `258/260`、Android Release 与临时 `orient6` 各 `259/260`，差异仅涉及构建后更新且不进入 Godot 导出产物的 `RELEASE_BUILD.md` 及桌面排除的 `ANDROID_TEMPLATE_NOTICES.txt`）；Linux 实体手柄与 macOS 实体音频/Apple Silicon 硬件继续维持公开已知硬件待验边界（不阻断 `0.1.0`）；中央文档站（`https://docs.cbnv.me/starweave/`）已按 ADR-0021 上线（机器预发布快照 `docs-snapshots` 不属于正式 `v0.1.0` Release；来源自动发布 run `53114721611` 的 `verify`/`build`/`publish`/`notify` 全部 success，中央聚合 run `53114837983` 的 `assemble`/`deploy` 均 success，来源 `notify` 读取线上 `https://docs.cbnv.me/snapshots.json` 确认回执，本机访问中英文地址返回 HTTP 200）；随包双语说明指向 `v0.1.0` 标签的 GitHub 远程指南链接与实际锚点须在公开发布前逐条核验；`0.2.0` 版本切换与引擎新功能代码施工尚未启动。

### 阶段 C 发布准备定向复核（已验收 · 未执行外部发布）

- **Git 对象字节一致性**：仅对 Kenney CC0 许可原件增加精确 `.gitattributes -text` 例外，第三方原件未修改。六组隔离提交均通过真实 pre-commit 暂存快照和 commit-msg 检查；确认最终索引树与 `HEAD^{tree}` 一致后，以 `git archive HEAD` 导出实际提交快照，全部 `453/453` 个 Git 文件与预期工作区逐字节一致。许可原件在快照中为 `605 B`，`SHA-256 = ecb50277ad7df30022cbea18a22fe485b025f89f2a35dceb29213fdc3306c9a0`，并与实际包含它的五份冻结发行原件一致。
- **提交分组与中间快照**：六组实际文件数为 `22 / 87 / 53 / 55 / 63 / 12`；混编样例及验证脚本已前移至第 5 组，第 5 组自身真实提交归档即通过双语链接 `213/213`，不再依赖第 6 组补目标。全部 8 份源 `*.import` 保留，`dist/`、`.godot/` 与 `.import/` 缓存均未入仓。
- **历史输入与全量验证**：从真实 Git 快照重建构建输入，桌面与历史清单逐字节匹配 `258/260`，Android Release 和 `orient6` 各 `259/260`，差异仍仅为已确认的 `RELEASE_BUILD.md` 与桌面排除的 `ANDROID_TEMPLATE_NOTICES.txt`。Tier 1 零问题，Tier 2 `135/135`，Tier 3 `27` 套件、`189/189` 用例、`8503` 断言，Python 工具 `62/62`，双语链接 `213/213`，插件 ZIP 源码一致性 `214/214`，六份冻结原件摘要 `6/6` 全部通过。
- **执行时机与统计口径**：中央站接入改按 ADR-0021 执行——先在中央清单登记并把来源固定 SHA 指到含登记的中央提交（单独推送且保留旧门槛防误发），再跑 `skip_deploy=true` 真实远端预检，预检通过且启用自动条件后由 `main` 推送触发正式发布并核验线上回执；来源 `docs-snapshots` 预发布机器快照与正式 `v0.1.0` Release 严格区分。`258/260`、`259/260` 仅表示历史构建输入匹配数，`214/214` 仅表示插件 ZIP 与发布源码一致性，实际归档内容仍以既有归档检查和导出证据为准。

### 批 P3c 交付与复验（已验收 · 批 P3 整体与首版发布前 P1–P3 仓库内收口）

2026-12-31 · 按 [ADR-0019](../adr/ADR-0019-prerelease-rust-interop-and-delivery-boundaries.md) §6 在保持 `addons/starweave/`（L0–L4）零代码改动前提下完成批 P3c 全部三个内部阶段及最终定向纠偏（含唯一阻塞项 ThreeTenBP BSD 三条款、同源 Kotlin `2.1.21` / `kotlinx.coroutines 1.6.4` `license/NOTICE.txt` 补齐与六项记录改善），经全量三层门禁、物理 ARM64 真机定向实测及 R1→R2 独立只读复审通过（`VERDICT: PASS (0 Blocking)`），依维护者授权正式收口：**批 P3c、批 P3 整体及首版发布前 P1–P3 仓库内工程工作均正式验收通过**。

| 范围 | 实际验证与边界记录 |
| --- | --- |
| 发行身份定稿、沙盒离线许可视图、窄屏布局与 Android 标点回退修复 | 固定正式沙盒身份为 `Starweave Sandbox` / `io.github.cybernova2333.starweave.sandbox`、`0.1.0` / `versionCode = 1`，复用矢量图标 [`samples/sandbox/assets/icon.svg`](../../samples/sandbox/assets/icon.svg)；保留 P2 基线（`249c60e8...`），纯净核心插件包 `dist/starweave-addon-0.1.0.zip`（`551,448 B`，`SHA-256 = 5a6293c00955011837667957fdf584e62a86406251dbc3c75a273aef56cfb6d5`，`--verify-source` 214/214 通过，相对 P2 `207/207` 插件源码零字节变更）直接沿用。[`sandbox_hud.gd`](../../samples/sandbox/ui/sandbox_hud.gd) 为水平安全边距变化、虚拟触控布局更新及视口尺寸变化接入一次性合并延迟同步 `_schedule_overlays_layout()` 与窄走廊紧凑页码（`第 X / Y 页`），消除 `640×360` 窄安全走廊自动换行越界与 7:5 横屏页码微裁；[`main.gd`](../../samples/sandbox/main.gd) 按维护者第 13033 步追加要求在 Android 端经 Godot 原生 `OS.get_system_font_path_for_text()` 挂接系统自带 CJK 简体回退字体（零打包字体资产），彻底消除紧邻 ASCII 的全角括号/句号（`U+FF08`/`U+FF09`/`U+3002`）回退框；[沙盒回归测试](../../tests/unit/sandbox/test_sandbox_playable_loop.gd) 经直接边距接口与真实虚拟触控切换处理函数 `main._on_virtual_controls_toggled(true/false)` 验证窄走廊布局收敛（含干净 Noto/DejaVu 字体隔离环境实跑），并覆盖 ThreeTenBP BSD 三条款、Boost 1.0 与 `kotlinx.coroutines` `1.6.4` NOTICE 回归断言（`190` 项断言） |
| Android 官方模板额外组件核验、无密钥导出与按受影响范围重建 | 核查 Godot `4.8.stable` 官方 `android_release.apk` / `android_source.zip` / ELF / `classes.dex`（3,896 个定义类），将维护者归属摘要（第 1–4 节）与上游逐字许可/NOTICE 正文（第 5–8 节）在仅限 Android 沙盒发行范围的 [`ANDROID_TEMPLATE_NOTICES.txt`](../../samples/sandbox/assets/LICENSES/ANDROID_TEMPLATE_NOTICES.txt)（`18,731 B`）中严格区分：① `lib/arm64-v8a/libc++_shared.so`（Android NDK `29.0.14206865` / Clang `21.0.0`，`Apache-2.0 WITH LLVM-exception`，逐字 LLVM 例外经 LLVM 21 上游 `llvmorg-21.1.0/libcxx/LICENSE.TXT` 核验）；② AndroidX Jetpack（准确区分 `21` 份 `META-INF/androidx.*.version` = `15` 份确认版本 [`3` 直接 + `12` 传递] + `6` 份 Gradle 占位符，另加 `2` 项按 `classes.dex` 定义类识别的 `androidx.collection` 与 `androidx.concurrent:concurrent-futures`，共 `23` 项坐标，并注明同组纯 Java 兄弟 JAR）；③ JetBrains 三组件分列核实：`kotlin-stdlib 2.1.21`（不复用编译器 NOTICE；按 `JetBrains/kotlin` `v2.1.21/license/README.md` 有界同源核对补齐实包 `kotlin.time.Instant` ThreeTenBP 派生代码逐字 BSD 三条款、`kotlin.math` Boost 派生代码逐字 BSL-1.0 及 GWT/Guava 派生说明）、`kotlinx-coroutines-android/core 1.6.4`（Maven JAR 未内嵌 NOTICE，第 8 节逐字附载上游 `1.6.4` 仓库 `license/NOTICE.txt`）、`org.jetbrains:annotations`（按 DEX 识别，上游无独立 NOTICE）；④ `com.google.guava:listenablefuture` 与 `org.jspecify:jspecify`（均明示不适用 Starweave 附加条款）。桌面三端已实测原件 Linux（`e4a205c4...`，退出日志存在 `4 ObjectDB / 2 resources` 提示，与已验收 P3b `PulseAudio` 音频退出诊断一致，不扩大至 L2 音频改动）、Windows（`5d01bb8e...`）、macOS Universal Ad Hoc（`4c008949...`，同轮三端 PCK `252` 项 `6f998ebf...`）及 `desktop-inputs.sha256` 因本轮受影响的导出打包源文件仅 `ANDROID_TEMPLATE_NOTICES.txt`（已被 `DESKTOP_EXCLUDE_FILTER` 排除；同目录同步更新的 `RELEASE_BUILD.md` 不进入 Godot 导出产物）而**原件保留未重建**；在临时目录定向重建并仅替换受影响的 Android 未签名对齐 APK（`14fbd45c...`，`27,250,678 B`）、可选 `LICENSES.zip`（`a008485c...`，`103,623 B`，11 条目，与新签名 APK 内 `ANDROID_TEMPLATE_NOTICES.txt` 逐字节一致）、本地 `orientation=6` 调试旋转包（`52b0750d...`，绝不对外发布）与 Android 输入清单（`c7b07a90...` / `5be7ee03...`，各 260 项）。历史候选完整归档于 `dist/p3c/history-pre-convergence/`（`9993c68c...`）与 `dist/p3c/history-pre-threetenbp/`（`5bfb915c...`、`2c7bb4a5...`） |
| 真实多轮构建重签轨迹与 ARM64 物理真机定向实测 | 正式发布密钥归维护者控制与保管，全过程在维护者明确授权下于受控本地环境复用同一把既有 ECDSA P-256 密钥完成（从未重新生成密钥，证书 SHA-256 始终 `60824ff5...`、公钥 `ccc81387...`，Android 传统签名例外仅限本正式 APK）：初版候选 `9993c68c...` → 布局纠偏与第 13033 步标点修复 `5bfb915c...` → 本轮 Android 许可补全最终正式签名 APK `dist/p3c/signed/starweave-sandbox-0.1.0-android-arm64.apk`（`27,257,256 B`，`SHA-256 = e36f21876dd863918673af938d8e982966e90a66aa66a031099c67fb36309a47`，`apksigner` **v2 + v3** 通过，与未签名中间体 `368/368` 逐字节一致，零 `.idsig` 残留，签后未再修改）。在物理 OnePlus `OPD2514`（Android 16 / API 36，`arm64-v8a`，`Adreno (TM) 840`，物理 `DisplayCutout = 0`）使用 `adb install -r` 更新安装该最终 APK（保留既有 `slot_1`、未清全局 `logcat`），实屏核验冷启动（`PID 10327` / `11207`）、零全角标点回退框、7:5 窄走廊 2 列标签与紧凑页码（`1/11`、`1/33`，动态核对未写死）、第 5–10 页离线展示 `ANDROID_TEMPLATE_NOTICES.txt`（单帧截屏定格至 ThreeTenBP 版权/序言与第 8 节 `kotlinx.coroutines 1.6.4` NOTICE 标题，同页完整正文已由三处逐字节比对与 190 项分页回归核验）、拖动滚动、虚拟 `X` 返标题第 3 项零穿透及既有 `slot_1`（`HP 16/24 | 金币 51 | 药草 1`）完整恢复，对应 PID 日志（333 / 343 行）零 Godot 报错。既有首轮三进程完整玩法路线（`9993c68c...`）、上轮同源 `orient6` 旋转/模拟刘海实测（`164882ae...`）及维护者第 13033 步总体评价与物理双指多点触控、实机扬声器听音与后台音频恢复、全面屏边缘手势体验确认在底层与玩法零改动下继续有效（不扩写物理双指子场景） |
| 最终发布归档、全量门禁与阶段 C 隔离 | 同步更新 `dist/p3c/RELEASE_READINESS_0.1.0.md`、`dist/p3c/release-readiness-manifest.json`、`dist/p3c/export-manifest.json`、`dist/p3c/final-release-artifacts.sha256`（6/6 通过）、`dist/p3c/artifacts.sha256`（6/6 通过）与 [`samples/sandbox/RELEASE_BUILD.md`](../../samples/sandbox/RELEASE_BUILD.md)，明示预提交基线 `git_head = 2e8df015...`、`git_dirty = true` 及 `samples/sandbox/assets/` 下 **8 份必需 `*.png.import`/`*.ogg.import`/`*.svg.import` 当前处于工作区未跟踪状态**（阶段 C 干净提交时须纳入版本控制，同时继续排除 `.godot/` 与 `.import/` 缓存目录）；全量三层门禁（Tier 1 0 问题、Tier 2 135/135、Tier 3 27 套件 / 189 用例 / 8,503 断言）、Python 工具测试（62/62）、`--verify-source`（214/214）与双语文档链接（213/213）均通过，并经 R1→R2 独立只读复审通过（`VERDICT: PASS (0 Blocking)`）；未执行 `git commit`、`git push`、`git tag`、GitHub Release 上传、GitHub Secrets/Actions 正式签名接入或中央文档站公开发布 |

### 批 P3b 交付与复验（已验收）

2026-12-31 · 经外部独立复审（阻塞问题 0 项，2 项非阻塞文字纠正已同步）交叉核对验证脚本、原始日志、截图、实盘存档（8 份主路线 + 4 份补验存档）、3 套 `253/253` 工程输入清单、P2 候选包（`214` 项）及 7 项交付/验证产物摘要，维护者正式宣布 **批 P3b 验收通过**（L0–L4 引擎源码与 `samples/sandbox/` 全程零改动，所有测试虚拟机与模拟器已正常关机，早期遗留的旧版无头探针进程 `verify_vc_replace.gd` 已核实身份后定向清理完毕；最新全量三层门禁 Tier 1 0 问题、Tier 2 134/134、Tier 3 27 套件 / 188 用例 / 8,313 断言、Python 工具测试 51/51、双语文档链接 213/213 全部通过）。

| 范围 | 实际验证与边界记录 |
| --- | --- |
| 基线复用、实际构建类型与同源临时 `orientation=6` 构建 | 全程复用 P3a 原始产物且与当前工作区源码逐字节一致（`214` 项候选包 + `38` 份沙盒零漂移），五份实际构建类型明确为：① **Linux**：**Release**（`sandbox.x86_64` 摘要 `b82e14a8...` 与 Godot 4.8 官方 `linux_release.x86_64` 模板一致）+ `sandbox.pck`；② **Windows 11**：**Release**（`sandbox.exe` 摘要 `582330ed...` 与 Godot 4.8 官方 `windows_release_x86_64.exe` 模板一致）+ `sandbox.pck`；③ **macOS**：**Release**（`Starweave.app` / `sandbox.zip`，Ad Hoc 签名，不公证、不对外发布）；④ **Android `orientation=4`**：**本地 Debug 验证构建**（`dist/p3a-v8kmj3xe/android/sandbox.apk`，`android:debuggable=true`，`arm64-v8a + x86_64` 官方 debug 模板，`RSA-2048` v2+v3 本地调试签名例外，不对外发布）；⑤ **Android `orientation=6`**：**同源临时 Debug 旋转验证构建**（`dist/p3b/android-orient6/sandbox-orient6.apk`，`56,651,996 B`，`SHA-256 = 70df35ba8673ddc58382c126b1f8cc6a68496338591435699fa21d40227d4e4e`，包名 `org.example.sandbox.p3b.orient6`，`android:debuggable=true`，`screenOrientation=13`，沿用同一已批准的 `RSA-2048` v2+v3 本地调试签名例外，不新建密钥、不对外发布）：`252/253` 输入与 P3a Android 工程逐字节一致，仅 `project.godot` 将 `window/handheld/orientation` 由 `4` 改为 `6`，核验 `250` 份 `assets/`、`0` 项编辑器目录/入口/类残留及 `8` 份包内许可完整 |
| 四端完整标准路线与跨进程存读档（系统级自动化输入） | 通过系统级自动化键盘或触摸事件操作真实导出游戏，未直接注入游戏状态、未伪造战果、未跳过正常玩法流程。在 **Linux 宿主机**（X11 `xdotool` 键盘，硬件 `OpenGL 3.3.0 NVIDIA RTX 5070 Ti` + `PulseAudio 16.1.0`）、**Windows 11 VM 功能预验**（libvirt 硬件键盘扫描码，`ANGLE Basic Render Driver D3D11` GLES 3.0 软渲 + `WASAPI` 2ch 48kHz）、**macOS Sequoia VM 功能预验**（`15.8.4` / `x86_64`，libvirt 硬件扫描码，`OpenGL 4.1 Apple Software Renderer` 软渲 + 无音频硬件回退 `dummy`）与 **Android 14 模拟器功能预验**（`API 34` / `primaryCpuAbi=x86_64`，ADB 触摸事件操作虚拟摇杆与 `Z`/`X`/`C`，`OpenGL ES 3.0 SwiftShader 4.0.0.1` 软渲 + `libOpenSLES`）四端均跑通双进程标准路线：冷启动 → 新游戏 → 雾灯村碰撞与补给箱（`+2` 药草）→ 向导对话接委托（`+1` 药草、`cave_unlocked`、`investigating`）→ 横版回声矿洞 → 蝙蝠实时弹幕战 `ACT` 安抚 + 弹幕躲避 + `MERCY → SPARE`（`+8` 金币）→ 移出遭遇区并经暂停菜单存档 `slot_1` → 退出进程 → 冷重启读档 → 横版跳跃 → 石像守卫立即逃跑（按 [ADR-0008](../adr/ADR-0008-step4-exploration-and-combat-boundaries.md) / `BattleSettlementPolicy`，`FLED` 正常提交战后 HP 与已消耗道具且不发放胜利奖励；本次立即逃跑未额外受伤、未使用道具，故无可见永久数值变化且无胜利奖励）→ 走出重入 → 防御 + 3 次攻击取胜（`+15` 金币、`+18` 经验、`cleared:base:cavern_warden`、`warden_cleared`）→ 返回村庄（Linux 跳越 `BatZone`；Windows/macOS/Android 触发重激活的 `BatZone` 并经 `MERCY → FLEE` 立即逃跑，同样未额外受伤/消耗道具且无胜利奖励后返村）→ 向导汇报完成任务（`+20` 金币、`completed`）→ 终态存盘。四端真实落盘 `slot_1.json` 逐项核对一致：检查点 `base:cavern`、`x ≈ 406.6–407.2`（遭遇区外）、金币 `8`、药草 `3`、HP `21/24`、经验 `0`、`investigating`；终态 `base:village`、金币 `43`、经验 `18`、药草 `3`、HP `11/24`、`cleared:base:cavern_warden=true`、`completed`（Linux/Windows/macOS 退出码均为 `0`；八份实盘存档已由外部复审经沙盒 `load_game_from_slot` 独立加载且坐标偏差均为 `0`） |
| 生命周期、焦点门控与战败/取消边界 | 验证暂停与恢复、菜单独占焦点（菜单中方向步进不移动角色）、战斗中按菜单键拦截禁存。**桌面失焦与恢复（按各平台实际验证范围分别记录）**：① **Linux 真实持键失焦与恢复（`dist/p3b/linux-focus/`）**：以独立可激活 X11 伴随窗口 `P3bFocusCompanion` 与游戏窗口 `Starweave` 对照，所有切窗使用 `xdotool windowactivate --sync`（`check=True`）并经 `getactivewindow` / `WM_NAME` 核实；在雾灯村按住 `Right` `0.45s` 后切换活动窗口至 `P3bFocusCompanion`、在失焦态继续保持并松开 `Right`、再切回 `Starweave` 恢复焦点，随后零输入静置 `1.5s` 角色完全静止（图带 RGB 差异 `0` 字节，存盘 `x=213.0, y=210.0`），接着新按 `Right` `0.60s` 正常移动并停步 `1.0s` 静止（图带 RGB 差异 `0` 字节，存盘 `x=298.5`，`delta_x=+85.50px`，退出码 `0`）；② **Windows 11 VM**：使用 Start 菜单与 Esc 做普通失焦恢复（未同时持键），清晰留存“窗口已失焦，输入已安全清空。”提示（`dist/p3b/windows/09-focus-regained.png`）并继续后续操作；③ **macOS Sequoia VM**：使用 Spotlight（`Cmd+Space`）与 Esc 做普通失焦恢复（未同时持键），原画面 `dist/p3b/macos/09-focus-regained.png` 中央存在未获授权的 macOS System Events TCC 弹窗遮挡提示正文（未扩大系统自动化权限），顶部菜单栏与游戏窗口恢复响应并完成后续退出与重启流程。**Android 14 模拟器后台与恢复**：既有路线验证战斗结算前/后两次 `KEYCODE_HOME` + `am start` 保持同一 PID `5747` 存活、自动弹出暂停菜单与零重复结算及冷杀重启读档（`PID 5747 → 6122`）；本轮在原始 `orientation=4` APK 补验（`dist/p3b/android-supplements/`）：按住虚拟摇杆向右期间切后台（`KEYCODE_HOME`）、在后台结束本次触控、回前台确认同一 PID `4069` 存活并自动弹出暂停菜单，**触按虚拟 `Z` 键确认已选中的「继续游戏」，实际恢复正常探索**后不触摸静置 `1.8s` 保持完全静止（图带 RGB 差异 `0` 字节，存盘 `x=200.53, y=210.33`），再新拨虚拟摇杆向右 `650ms` 正常移动并释放后静置 `1.0s` 零漂移（图带 RGB 差异 `0` 字节，存盘 `x=272.72`，`delta_x=+72.19px`，无残留方向、重复确认或焦点异常）。**结算边界（仓外洁净 P2 工程公开接口探针）**：验证 `CANCELLED` 不提交未完成战果与默认 `DEFEATED` 不自动覆写主世界状态 |
| 输入适配、虚拟触控替换与验证范围边界 | 严格区分四类证据：① 真实导出游戏的系统级自动化键盘/触摸输入；② 仓外洁净 P2 候选包工程公开接口探针（以 `RuntimeBootConfig.enable_virtual_controls = false` 挂接自定义虚拟触控控件，通过 `InputActionService.set_virtual_move_vector()` / `set_action_pressed()` 验证其驱动代表性对话、暂停菜单与战斗动作的能力，`VC_REPLACE_AND_DEFEAT_PASS`）；③ 虚拟机与模拟器功能预验；④ 物理设备待签收项。**硬件待验缺口（维护者确认留档）**：本机当前无实体手柄硬件（`/dev/input/js*` 为空、0 个 `ID_INPUT_JOYSTICK`），未以模拟输入冒充，Linux 及其他平台实体手柄实测留待具备硬件后补签；macOS 实体音频硬件与 Android 物理真机（`arm64-v8a`、物理多点触控、真机异形屏/手势导航与设备级生命周期）继续留待后续签收 |
| 横竖屏、非标准比例、DPI 变化与安全区域 | **桌面窗口动态缩放**：Linux 实测 `sandbox.x86_64` 在开启虚拟触控下动态切换 `844×390`、`720×480` 与 `420×760` 竖屏窗口，房间/暂停/对话均正常可操作且与虚拟控件零重叠（保留极窄 `420px` 竖屏下长中文对话选项文字右缘轻微裁切的非阻塞体验观察项，不影响理解与选择；`1080×1920` 逻辑宽度 `640px` 竖屏无裁切）。**Android 原生显示密度（DPI）变化实测（`dist/p3b/android-supplements/`）**：复用同一 P3a `orientation=4` APK（`440fda0b...`），记录原始配置 `Physical size: 1080x1920`、`Physical density: 420`（`density=2.625`，全屏横屏 `1920×1080`，Godot `canvas_items` + `expand` 逻辑视口 `640×360`），经原生 `wm density 560` 调整至 `560 DPI`（`420 DPI → 560 DPI → 420 DPI`，`density=2.625 → 3.5 → 2.625`，`dumpsys window displays` 核实 `base=1080x1920 560dpi`、`app=1080x1836`），重启运行（PID `4507`）逐项核查标题页、HUD、暂停菜单、向导对话框、回声蝙蝠战斗及 `ACT` 子菜单与虚拟摇杆/`Z`/`X`/`C`，实操触摸移动、开/关暂停、对话接任务、进矿洞开战及切换战斗菜单，确认显示位置与触控命中区一致，无影响操作的文本裁切、控件重叠或遮挡（既有 `slot_1` 后全角 `）` 缺字框保持观察项）；如实记录系统 DPI 变化后 Android 窗口应用区高度参数更新，而全屏固定物理分辨率下 Godot `canvas_items` + `expand` 按逻辑视口等比缩放故游戏界面比例保持稳定一致；测毕执行 `wm density reset` 并核实恢复 `Physical density: 420`（无 Override）。**Android 同源临时 `orientation=6` + `126px` 高刘海叠加层实测**：验证 `ROTATION_0` 竖屏（顶部 `126px` 刘海下 HUD 与 `C` 键自动下移，房间/暂停/对话清晰无裁切无重叠）→ 持续按住虚拟摇杆期间实时旋转至 `ROTATION_90` 横屏（左侧 `126px` 刘海，HUD 与摇杆右移避让、无卡键）→ 进入矿洞开战后战斗中实时旋回 `ROTATION_0` 竖屏并用竖屏虚拟触控打完蝙蝠弹幕战结算 `+8` 金币 → 旋至 `ROTATION_270` 反向横屏（右侧 `126px` 刘海，`C`/`X`/`Z` 自动左移避让），四次旋转全程同一 PID `4086` 存活无崩溃无脚本报错（真机异形屏与系统手势导航留待批 P3c） |
| 平台观察项对照与批 P3c 衔接 | ① **音频退出诊断对照**：macOS `--verbose` 标题页未播 BGM 退出零残留（`0` ObjectDB / `0` resources）；进入游戏播放 BGM 后退出（macOS Dummy 驱动与 Linux 实机 `PulseAudio 16.1.0` `--verbose` 均出现）仅报告退出瞬间仍在循环播放的那一首单曲及其播放对象——进程 1（矿洞检查点退出）仅报告 `bgm_cavern.ogg`（先前播过的 `bgm_village.ogg`、`bgm_battle.ogg` 与音效均已释放），进程 2（村庄终态退出）仅报告 `bgm_village.ogg`（先前播过的 `bgm_cavern.ogg`、`bgm_battle.ogg` 与音效均已释放）；Windows 11 `WASAPI` `--verbose` 两个进程退出均零残留。不向 L2 音频服务堆加绕行等待，继续保留 macOS 实体音频硬件验证缺口。② **Android 模拟器中文缺字全界面排查**：`DefaultDialogueBox`、`DefaultBattleOverlay`（弹幕与对决）及纯中文 HUD/提示均无缺字；缺字仅出现在标题页与 `DefaultPauseSaveMenu` 中紧随或配对 ASCII `slot_1` 的全角 `）`（`U+FF09`）与 `。`（`U+3002`），不引入字体框架或大体积字体资产，批 P3c 对照真机复核后再按需拍板。③ **SwiftShader 环境观察项**：`SceneShaderGLES3` uniform 上限启动报错未阻断已测 2D 全流程，仍作为模拟器环境观察项记录。④ **批 P3c 明确待办**：Android 物理真机签收（含 `arm64-v8a`、物理多点触控、真机异形屏/字体对照）、正式发行产物中的 Godot 运行时许可与适用第三方声明及终端用户可读随附材料核对，以及最终发布交付归档 |

### 批 P3a 交付与复验（已验收）

2026-12-30 · 经外部独立复审（含两套 253/253 输入清单核对、六项产物摘要复核、PCK/APK 隔离与 8 份许可核查、Linux 真实导出产物独立复跑、四端 12 张预验截图核查、无 Rust/Node 全量三层门禁及 Dummy 音频对照实验），维护者正式宣布 **批 P3a 验收通过**（L0–L4 引擎源码与 `samples/sandbox/` 零改动，所有测试虚拟机与模拟器在预验后正常关机）。

| 范围 | 实际验证与边界记录 |
| --- | --- |
| P2 基线溯源与仓外洁净工程 | 重新核验 `dist/starweave-addon-0.1.0.zip` 与当前工作区源码逐字节一致（`214` 条目，`SHA-256 = 249c60e8dd4d54c813adc883fe3ff85b0adad9c4fc39772d46f6f29eba317cdb`）。仓外洁净 Godot 4.8 工程直接解压该候选包并复制 `samples/sandbox/`（`38` 份文件），核对桌面输入清单全部 `253` 项（`214` 候选包 + `38` 沙盒 + `1` 份 `project.godot`）与候选包/仓库源码逐字节一致（零差异，`inputs_sha256 = b0e5ced28443c54ac7ee3fd536281f1e931962c166940d20194331e784ef1793`）；Android 导出工程清单同为 `253` 项，仅在 `project.godot` 追加标准导出所需 `config/icon` 与 `textures/vram_compression/import_etc2_astc=true`，并使用隔离 Android SDK（Build Tools `36.1.0`）导出，未修改宿主 SDK 或 Godot 全局编辑器设置 |
| 四端原生导出、编辑器隔离与许可核查 | 使用 Godot `4.8.stable` 官方导出模板及原生 `exclude_filter` / `include_filter` 生成四端产物并核对二进制 `GDPC` PCK 与 APK 索引：① Linux `x86_64`（`75,827,976 B`）+ `sandbox.pck`（`1,256,320 B`）；② Windows `x86_64`（`104,544,768 B`）+ `sandbox.pck`（`1,256,320 B`）；③ macOS 通用包 `arm64 + x86_64`（`59,608,605 B`，`Starweave.app`，Ad Hoc 签名 `codesign --verify --deep --strict` 通过，内含 `Starweave.pck` `1,256,320 B`），三端桌面 PCK 逐字节一致（`SHA-256 = dfa16cb5b97b6b8ad304385332497845b37b4b9da67d3937badfab17ae7fb124`，`247` 条目）；④ Android 本地调试预验 APK（`56,651,996 B`，`SHA-256 = 440fda0bd8efe479ced8f20b71aced75c7bd5afa9a2400cae24b708a7c33d5f5`，`android:debuggable=true`，`arm64-v8a + x86_64` 官方 debug 模板，`250` 份 `assets/` 条目，与桌面共有 247 项中仅 `project.binary` 字节不同，`apksigner` v2+v3 校验通过）。四端均实测 **0** 份 `addons/starweave/editor/*`、`plugin.gd`、`plugin.cfg`、编辑器全局类缓存、`docs-site` 或 `rust_extensions` 残留；92 份运行脚本、必要图集、6 份 OGG 音频及全部 8 份引擎/沙盒许可声明均已核验存在于四端包内（最终发行产物所需的 Godot 运行时许可、适用第三方声明及终端用户可读随附材料核对明确列入批 P3c） |
| Linux（宿主物理硬件）图形预验 | `Godot 4.8.stable` + `OpenGL 3.3.0 NVIDIA 620.73.04`（`NVIDIA GeForce RTX 5070 Ti Laptop GPU` 硬件渲染）+ `PulseAudio`（2ch，11ms 延迟）；实测标题页渲染、按键进入雾灯村与角色移动并正常退出，无运行报错（并经独立复审复跑确认） |
| Windows 11（本机 VM）图形预验 | `Windows 11 Pro 26H2`（VirtIO GPU DOD 仅显示设备），Godot 自动切换 `ANGLE (Microsoft Basic Render Driver Direct3D11)` OpenGL ES 3.0 交互式软件渲染 + `WASAPI`（2ch，48000 Hz）；实测标题页、进入雾灯村、角色移动并正常退出（`Exit 0`），仅作功能预验、不作硬件性能结论 |
| macOS（本机 Sequoia VM）图形预验与音频退出诊断纠偏 | `macOS Sequoia 15.8.4 (24H326)` Intel `x86_64`（`vmvga` 3 MB，无 3D 驱动），`OpenGL 4.1 Apple Software Renderer` 交互式软件渲染；客体 VM 未挂载音频设备，CoreAudio 初始化失败后安全回退 Godot `dummy` 音频驱动；通过 `mlkem768x25519-sha256` 后量子 SSH 密钥交换部署并核验签名，真实 `Z` / `Right` 完成标题页 → 雾灯村 → 移动与 `Cmd+Q` 退出（`EXIT_CODE=0`），视觉核验截图清晰。**音频退出诊断对照结论**：独立复审在 Linux 真实导出游戏与零插件纯 Godot 4.8 最小工程（单个原生 `AudioStreamPlayer` 循环播放同一 `bgm_village.ogg`）上，均在 Dummy 音频驱动下连续复现相同的 `4 ObjectDB instances` / `2 resources still in use`（指向 `bgm_village.ogg` / `OggPacketSequence` 及播放引用），而标题页未播 BGM 或改用 ALSA 空输出时均未复现；据此不将该现象限定为 macOS 独有，亦不直接归因为 Starweave 音频服务存在持续性资源泄漏或断定 Godot 内部根因，批 P3b 继续以 macOS `--verbose` 做必要对照并客观保留真实音频硬件验证缺口 |
| Android（Android 14 x86_64 模拟器）预验与验证边界 | `Android 14 / API 34`（`abilist = x86_64,arm64-v8a`，本次实际运行 `primaryCpuAbi = x86_64`，`1080×1920`，按 `orientation=4` 自动横屏 `1920×1080`），`OpenGL ES 3.0 SwiftShader 4.0.0.1` 交互式软件渲染，`libOpenSLES`（2ch）初始化（模拟器以 `-no-audio` 运行）；ADB 注入触控点击默认虚拟 `Z` 键进入雾灯村并拖动左下虚拟摇杆向右移动角色，画面与 HUD 可辨认、未发生崩溃或脚本报错。**明确边界**：① 当前 APK 属 `debuggable=true` 本地功能预验构建（非正式 Release 产物，后续若更换模板/签名/配置须重记摘要并复验）；② 仅运行了 `x86_64` ABI，不代表 `arm64-v8a` 原生执行链已完成；③ ADB 触控注入仅证明输入链路可工作，不替代物理多点触控签收；④ SwiftShader 启动期存在 `SceneShaderGLES3` uniform 上限相关报错（未阻断当前 2D 场景，列为环境观察项而非完全无报错）；⑤ 标题按钮末字出现 `）`（`U+FF09`）缺字框（房间 HUD `雾灯村（俯视）` 正常），将于批 P3b 检查其他常用 UI/按钮并在批 P3c 对照真机 |
| 已批准的临时密码学与平台签名例外 | 经维护者批准：① Android 本地预验 APK 复用本地调试签名密钥（传统 `RSA-2048`，APK Signature Scheme v2 + v3，不新建长期发布密钥、不对外发布）；② macOS 本地预验采用无证书 Ad Hoc 签名（不公证、不对外发布）；③ 本机 macOS 实验室 SSH 通道采用后量子 `mlkem768x25519-sha256` 密钥交换，身份认证沿用实验室既有 Ed25519 密钥。引擎自身仍严格遵守后量子密码学规范 |
| 留待批 P3b / P3c 的未验证项 | 四端完整游戏闭环、跨进程存读档、后台恢复、同源临时自动旋转构建（`orientation=6`）、实体手柄输入与虚拟触控替换验证归属批 P3b；Android 物理真机签收（含 `arm64-v8a` 与物理多点触控）、macOS 实体音频硬件缺口记录、Godot 运行时与第三方随附许可材料及最终交付归档归属批 P3c |

### 批 P2 交付与复验（已验收）

2026-12-30 · 批 P2 按维护者批准设计、四项定向纠偏与六项补充验收要求完成全部交付，并经外部独立复审（含真实 Godot 4.8 图形安装器、已有工程与同名 `ItemResource` 冲突对照、沙盒原生 `save_game_to_slot` / `load_game_from_slot` 默认 `user://` 双进程存读档 `14/14` + `9/9`、无 Rust/Node 三层门禁与双语文档检查）后**正式验收通过**（L0–L4 运行期代码零改动，仅将 `addons/starweave/plugin.cfg` 对齐至 `0.1.0`）。

验收后仅调整[交付验证工具](../../tools/verify_release_package.py)及其[诊断测试](../../tests/tools/test_release_package.py)。沙盒探针停止音频，释放场景并等待离树，再观察两次混音周期，最多等待 500 毫秒。图形安装器在 15 秒内未完成安装后扫描即报告失败。同名类反例核对两次进程退出状态、实际冲突和探针结果，仅放行已知冲突及关联的内容束解析诊断。混入其他错误或退出资源占用仍会阻断。实际复跑未见非预期的 Godot 错误或退出泄漏诊断，Xvfb 有输入法和垂直同步提示。候选包与源码逐文件一致，沿用已验收的 ZIP。本次工具修正经独立只读复审通过，阻塞项为 0。

| 范围 | 实际验证 |
| --- | --- |
| 候选包构建、归档自检与源码一致性（[`tools/build_release_package.py`](../../tools/build_release_package.py)） | 以 `plugin.cfg`（`0.1.0`）与 `GameRuntime.engine_version` 对齐校验为唯一版本来源；动态扫描允许的 `addons/starweave/` 实际文件并双暂存原子生成字节确定性 ZIP 与 `.sha256`（权限 `0644`）；仅在打包时原样注入 5 份许可声明与 2 份双语发行说明（[`tools/release_notes/`](../../tools/release_notes/addon_readme_zh.md)），源码内零冗余副本。已验收候选包 `dist/starweave-addon-0.1.0.zip`：`550,298 B`、`207` 插件文件 + `7` 注入材料 = `214` 条目、`SHA-256 = 249c60e8dd4d54c813adc883fe3ff85b0adad9c4fc39772d46f6f29eba317cdb`（仅作完整性核对，非数字签名）；实际源码快照：`git_head = 2e8df015b11a4589e454635086d7ca02247b2fe2`、`git_dirty = true`、`tracked_modified_relevant = 20`、`untracked_addon_files = 102`（动态统计，不写死为长期门禁）。`--verify`、`--verify-source` 与 `sha256sum -c` 全部通过；[`tests/tools/test_release_package.py`](../../tests/tools/test_release_package.py) 覆盖确定性、缺/增/换名/内容漂移、版本错配、预发行拦截、缺入口/缺 UID/孤立 UID、符号链接与目录安全、跨平台大小写碰撞、文件目录冲突、失败构建不覆写既有包、脏缓存/原生库、嵌套/写根、断链、Fail-Closed `.sha256` 与退出诊断判定 |
| 精准 `dist/` 治理隔离（[`.gitignore`](../../.gitignore)、[`security_hygiene.py`](../../tools/checks/security_hygiene.py)、[`common.py`](../../tools/checks/common.py)） | 仅对仓库根级 `/dist/` 实施 `.gitignore` 与 `SEC-004` 拦截（pre-commit 快照模式仍严查误暂存 `dist/` 产物），在 [`test_tier1_guards.py`](../../tests/tools/test_tier1_guards.py) 补齐正反例证实不误伤 `tests/fixtures/dist/` 等合法子目录 |
| 同一候选 ZIP 端到端交付与真 GUI 验证（[`tools/verify_release_package.py`](../../tools/verify_release_package.py)） | 在隔离仓外目录与清除 Rust/Node.js 的纯净 `PATH`（Godot `4.8.stable.official.6b1d9928d`）中围绕同一已验收候选 ZIP 完成以下验证（③ 含预期的同名类冲突）：① 空白工程直接解压冷导入，零插件启用原样运行 ZIP 内中文 `README.md` 与英文 `README.en.md` 最小启动脚本；② 手工复制 `addons/starweave/`，零插件启用通过 `20/20` 首房出生/移动/北墙碰撞（`y=60.00`）、虚拟控件与三项默认 UI（`DefaultDialogueBox` / `DefaultPauseSaveMenu` / `DefaultBattleOverlay`）校验，并原样跑通本地中/英 [`getting-started.md`](../guide/getting-started.md#first-room) `#first-room` 完整脚本；③ 已有工程对照：含 `MyExistingItem` 与第三方插件的兼容工程在零覆写 `README`/`LICENSE`/`project.godot` 下与 `GameRuntime` 正常共跑，含同名 `ItemResource` 的冲突工程复现真实 `Parse Error: Class "ItemResource" hides a global script class.`（`local_ok=true addon_ok=false bundle_ok=false`）；④ 旧版 `addons/starweave/` 升级对照：确认盲目合并会残留 `obsolete_v0.gd`/`user_custom_patch.txt`，按「备份 → 删除旧目录 → 干净替换」则零残留、保留备份并冷导入通过；⑤ 独立移植中性沙盒两进程闭环（进程 1 `13/13` 探索/补给/对话/任务/矿洞/蝙蝠弹幕战 ACT→SPARE 结算 8 金币/同步位置存盘，进程 2 `7/7` 跨进程读档恢复）；⑥ `xvfb-run` OpenGL3 真实图形编辑器验证 `EditorAssetInstaller` 安装全部 `214` 文件（`Ignore Asset Root` 默认未勾选、`No files conflict`、解压不改 `project.godot`）、冷导入、主动启用插件正常更新 `[editor_plugins]`、挂载 `PackWorkbenchDock`、`ActionCallResource` 检查器负例忽略游离资源 + 正例挂载包内动作、禁用卸载、重启用幂等，以及可见 OpenGL3 窗口运行移植沙盒渲染正常（`640×360`，`22` 种采样色） |
| 指南同步、工具链隔离与全量验证 | 同步更新中英双语 [快速开始](../guide/getting-started.md) / [Quick Start](../guide/en/getting-started.md) §1（三种 ZIP 安装方式、SHA-256 边界、已有工程 `class_name` 冲突识别处理与旧版插件备份替换流程）及 [ADR-0019](../adr/ADR-0019-prerelease-rust-interop-and-delivery-boundaries.md)；在无 Rust、无 Node.js 环境下通过全量三层门禁（Tier 1 0 问题、Tier 2 134/134、Python 51/51、Godot 27 套件 188/188 用例 8,313 断言），独立运行 Node.js 双语链接校验（`check-links.mjs --require-bilingual` `213/213`）与双路径构建 |

### 批 P1 交付与复验（已验收）

2026-12-30 · 按维护者附条件验收授权完成类型化字典输入签名预检定向修复（使用 Godot 4.8 官方常量 `PROPERTY_HINT_DICTIONARY_TYPE` 拦截 `Dictionary[String, Variant]` / `Dictionary[String, int]` 等受键值约束输入，同时保留普通 `Dictionary` 输入 + 类型化字典返回、`Variant`、额外可选参、变长参及真实 Rust GDExtension）、两项非阻塞改善（严谨修正 Godot 4.8 + `gdext 0.5.6` 首次无头自动发现 `SIGABRT`/134 的归因措辞并明确三路径分界；提取独立验证脚本共享纯 GDScript 辅助片段 `_SHARED_VERIFY_HELPERS` 并收紧显式 `--godot-bin` 校验）以及 [ADR-0019](../adr/ADR-0019-prerelease-rust-interop-and-delivery-boundaries.md) §5 P3 补充验收边界，经全量混编验证、无 Rust 三层门禁、双语链接检查与聚焦独立只读复审通过（`VERDICT: PASS (0 Blocking)`），**批 P1 正式验收收口**。

| 范围 | 实际验证 |
| --- | --- |
| L3 签名预检与战斗回归 | 在 [`damage_formula_policy.gd`](../../addons/starweave/engine/modules/combat/public/damage_formula_policy.gd) 新增 `DamageFormulaPolicy.is_valid_formula(candidate: RefCounted) -> bool`，对标 `SaveStorageContract.is_valid_backend()`，拦截运行时无法接收普通 `Dictionary` 的类型化字典首参（`PROPERTY_HINT_DICTIONARY_TYPE`），保留普通 `Dictionary`、额外可选参、可选首参、`Variant`、变长参、类型化字典返回与真实 GDExtension 实现，仅在 [`BattleRunner.bind_damage_formula_set()`](../../addons/starweave/engine/modules/combat/public/battle_runner.gd)、`BattleRunner.start_battle()` 与 [`BattleSession.start()`](../../addons/starweave/engine/modules/combat/public/battle_session.gd) 执行单次预检（零热路径扫描并保留运行期返回字典校验）；[`test_combat_module.gd`](../../tests/unit/modules/test_combat_module.gd) 覆盖七项针对性回归（含 `GameRuntime.boot()` 默认类型化字典候选回滚、具名拒绝零副作用、普通输入 + `Dictionary[String, Variant]` 返回 8→3 HP 实战与 `BattleSession.start()` 直接入口） |
| 独立 Rust 双扩展点样例（[`samples/rust_extensions/`](../../samples/rust_extensions/README.md)） | 置于 `addons/starweave/` 之外且带 `.gdignore`（`godot =0.5.6` `api-custom` + `lazy-function-tables`，对齐 Godot `4.8.stable`）：`RustDamageFormula` 覆盖 L3 伤害公式契约与调用证据/差异加成；`RustFileSaveStorage` 严格仅实现 L0 `SaveStorageContract` 五项存储接口、有界 16 MiB 单句柄读取、原子写与文件/子目录/根目录符号链接防护，信封/版本/备份/迁移/防损全部交由既有 L1 `SaveRepository` 承担 |
| 独立混编验证与移除回退（[`tools/verify_rust_extension.py`](../../tools/verify_rust_extension.py)） | 独立于 `tools/check_all.py` 在仓外临时隔离工程运行三阶段独立 Godot 4.8 进程：① 阶段 1（`223/223` 断言）覆盖 22 组 GDScript vs Rust 伤害契约一致性、五接口存储契约与符号链接/只读目录原子失败保护、单一 `GameRuntime` + `EngineHost` 下 `BulletTurnBattleSession`（含暴击）与 `MinimalDuelBattleSession` 逐场在 `&"rust_formula"` 与 `&""` 间往返切换及统一结算、双向写档与 `.bak` 生成；② 阶段 2（`39/39` 断言）跨进程验证 Rust 写→GDScript 读、GDScript 写→Rust 读、跨周目与主档截断损坏保护及双后端备份恢复；③ 阶段 3（`21/21` 断言）物理移除 `.gdextension`/动态库/`.godot/` 后全冷导入，验证纯 GDScript 默认战斗与兼容读档及既有错误契约（`ERR_DOES_NOT_EXIST`、`CODE_INVALID_BACKEND`、`ERR_INVALID_PARAMETER` + `MISSING_FORMULA_SET`） |
| 工具链隔离、文档与全量门禁 | `.gitignore`、`SEC-004` 与 `common.py` 针对性隔离 `samples/rust_extensions/target/` 与 `*.so`/`*.dll`/`*.dylib`（补齐正反例单测）；同步 [ADR-0019](../adr/ADR-0019-prerelease-rust-interop-and-delivery-boundaries.md)、[ASSETS_LICENSES.md](../../ASSETS_LICENSES.md)、[THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md) 与双语 [extension-reference.md](../guide/extension-reference.md)（`check-links.mjs --require-bilingual` `213/213`）；在剔除 `cargo`/`rustc` 的隔离 `PATH` 下通过全量三层门禁（Tier 1 0 问题、Tier 2 134/134、Tier 3 Python 44/44 + Godot 27 套件 188/188 用例 8,313 断言、`--verbose` 零报错零泄漏），并经独立只读复审通过（`VERDICT: PASS (0 Blocking)`） |

### Step 5E 批 5E-2 交付与复验（已验收 · Step 5E 与 Step 5 整体收口）

2026-12-30 · 经外部独立复审与实际运行验证，维护者正式确认 **Step 5E 批 5E-2、Step 5E 整体及 Step 5 整体全部验收通过**。收尾阶段顺手落实两项非阻塞改善（清理 ADR-0018 过期阶段措辞、为中英文页面分别生成静态本地化 Open Graph 元数据），不触碰 L0–L4 运行期代码与三层门禁隔离边界。

| 范围 | 结果 |
| --- | --- |
| 15 篇英文正文与语义锚点 | `docs/guide/en/` 与中文 15 篇 1:1 路径及功能/操作覆盖对等（含首个可探索房间教程、修正安装说明、真实中文工作台界面标签附注）；在跨语言引用的核心章节增设稳定语义锚点（`#first-room`、`#pack-workbench`、`#runtime-boot-extensions`、`#default-ui`、`#action-quest-engine`、`#dual-plugin-setup`、`#creator-snapshot`、`#quotas-and-diagnostics`）。`check-links.mjs --require-bilingual` 检查 207 条链接与路由（30 篇 Markdown，中文 15、英文 15）全部通过。 |
| 英文空白 Godot 4.8 实测 | 仅复制 `addons/starweave/`（不启用编辑器插件、零 `samples/`），按 `docs/guide/en/getting-started.md` 建好 `first_room.tscn` 与原样脚本，实测角色出生 `(240, 144)`、原生按键右移 `(298.33, 144)` 与北墙碰撞阻挡 `(298.33, 60.00)`；同时在空白工程实跑英文默认 UI 接线、控制台接电校验、无第三方插件手工/双插件回退脚本、第一方创作编译与 4 场双探索双战斗脚本（`gold 12`）。 |
| 双语主题、收敛导流、搜索与 OG | 启用 `locales.en` 与英文侧栏/导航/页脚/本地搜索，并按语言分区在构建期生成静态本地化 `og:title` / `og:description` / `og:locale`（零重复、零客户端脚本依赖）；移除 `index.ts` 重复语言初始化，统一收敛至 `Layout.vue` 单一入口与 `i18n.ts`（仅在中性根入口按偏好或浏览器语言导流，绝不劫持深层直达 URL，覆盖 VitePress 全部三处切换入口含 `768–1279px` `.VPNavBarExtra .translations`，切语种同页保留 `?query` 与 `#hash`）。Chromium 在 `/` 与 `/starweave/` 双部署路径、桌面 `1366×800`、中等 `1024×800` 与移动 `360×800` / `390×844` 视口完成 120 次全页加载、18 处语义锚点、三种浏览器语言（`zh-CN`/`en-US`/`ja-JP`）、刷新保持、深层带参切换、中英本地搜索、阅读模式撤销、昼夜切换与深色侧栏不透明校验（移动端为浏览器视口模拟）。 |
| 发布前置门禁与失败反例 | `.github/workflows/docs-pages.yml` 新增同提交只读前置 Job `verify`（`contents: read`、固定 SHA 运行 `node docs-site/tools/check-links.mjs --require-bilingual`），`snapshot` 通过 `needs: verify` 与 `needs.verify.result == 'success'` 强阻塞放行；`config.mts` `buildEnd()` 同步复核双语对称性。仓外隔离副本反例证实：删 1 篇普通英文页（保留 `en/index.md`）、删 1 篇中文页（孤立英文页）、破坏链接或 `#pack-workbench` 均可靠阻断，恢复后重新通过；`test_tier1_guards.py` 增补 `verify` 写权限拦截单测（44/44 通过）。 |
| 中央站预检与零 Node 隔离 | 仓外隔离副本按固定版本 `c61d02ab92cd9b6ffe77bea0fd44290384a840f9` 的 `prepare.py` / `pnpm install --frozen-lockfile --ignore-scripts` / `docs:build --base /starweave/` / `pack.py` / `publish_snapshot.py --verify-only` 跑通并返回 `Snapshot verified`；核验快照 ZIP 内 15 中文 + 15 英文 HTML、`/starweave/` 子路径与外链改写、搜索分块、字体、图标与全部许可材料。在剥离前端依赖且屏蔽 `node`/`pnpm` 的干净副本通过全量三层门禁（134 份脚本、27 套件、187 用例、8,195 项断言），并经聚焦独立只读复审 R1→R2 收口通过（`VERDICT: PASS (0 Blocking)`）。真实中央仓来源登记、更新固定 SHA、凭据配置与公开发布尚未执行，留待维护者另行授权。 |

### 批 5E-1 交付与复验（已验收）

2026-12-30 · 依维护者附条件验收授权，已完成问题二（空白工程第一间可探索房间最短教程）、问题三（插件目录复制安装与运行免启编辑器插件边界）及问题四（清理过期施工边界）定向纠偏，经真实空白 Godot 4.8 工程与图形编辑器复验、全量三层门禁及 R1→R2 独立只读复审通过（`VERDICT: PASS (0 Blocking)`），正式验收收口。

| 范围 | 结果 |
| --- | --- |
| 使用指南 | 15 篇中文正文以 `docs/guide/` 为唯一来源。补齐[第一间可探索房间](../guide/getting-started.md#first-room)最短起步教程并统一插件复制安装与运行免启编辑器插件边界；玩家包总览保留 `#pack-workbench`，按使用者、游戏作者、创作者和演练分流；修正首次导入、横版跳跃、伤害公式类型及存储错误码。Godot 4.8 解析 8 段完整示例（含空白工程零插件启用实测第一间房间出生 `(240, 144)`、移动与北墙碰撞 `(296, 60)` 及真实图形编辑器插件禁/启双态复验），创作示例配入内容束；另实际启动沙盒、运行默认菜单接线和能力快照导出，核验速查表中 66 个项目类型、内置 Resource 与默认伤害公式。 |
| 站点与共享主题 | 根路径与 `/starweave/` 均构建成功。源文件检查 103 项，两套产物站内链接及锚点全过。Chromium 在 360/390 与 1366 像素宽度验证全部 15 页与纠偏受影响页（`#first-room`、菜单、昼夜与阅读模式、撤销、搜索、旧锚点与英文浏览器留在中文站）。移动端为浏览器视口验证。 |
| 治理与许可 | `GOV-005` 仅给指定工作流内一个固定版本的中央快照调用放行 `contents: write`。`SEC-004` 拦截依赖与缓存，`.gdignore` 隔离 Godot 导入。原创指南正文的 CC BY-SA 4.0 另行授权及字体、动画库、图标分别登记在[许可清单](../../ASSETS_LICENSES.md)。 |
| 中央站预检 | 在仓外副本临时登记来源，按固定版本的导出范围准备文档子集并用其脚本构建快照，核验站内路径、两份字体许可、Anime.js 和正文许可。完整发布校验按预期停在缺少英文首页（将于批 5E-2 闭合）。正式清单尚未登记，未发布，自动发布默认关闭。 |
| 门禁与复审 | 纠偏后完整三层门禁与不含前端依赖的干净副本验证均通过：134 份脚本、27 套件、187 用例、8,195 项断言通过，另有 44 项 Python 测试通过。独立只读复审经 R1→R2 收口通过（`VERDICT: PASS (0 Blocking)`）。 |

本批仅涉及产品文档、站点和仓库治理。L0–L4、沙盒运行逻辑及三层门禁的工具链保持不变，无需调整北极星蓝图。

### Step 5D 批 3B 交付与复验（已验收 · Step 5D 整体收口）

2026-12-29 · 按 [ADR-0017](../adr/ADR-0017-step5d-batch3-editor-workbench-and-3a-boundaries.md) 在 L4 原生工作台完成三个内部阶段及最后一轮「稍后处理」恢复保护定向纠偏，经全量门禁、真实图形编辑器实测与 R3 独立复审通过，依维护者附条件授权正式验收收口（**批 3B、批 3 整体及 Step 5D 整体均已验收**）。3B 沿用 L0–L3、`GameRuntime`、Step 5B 组件、默认 UI 和内容包运行期契约，无需调整北极星蓝图。

| 范围 | 实际验证 |
| --- | --- |
| [工作台](../../addons/starweave/editor/pack_workbench_panel.gd)与四个页签 | 房间与瓦片、内容与能力、静态资源、检查与导出分工。核对图层元数据优先级（含显式空值）、失效键迁移、碰撞提示、BGM 和资源覆写。覆盖四类模板、子内容束发现、已有资源复用和四类地图对象快捷关联。 |
| [修改保护](../../addons/starweave/editor/pack_workbench_state.gd)与[恢复](../../addons/starweave/editor/pack_workbench_recovery.gd) | Godot 4.8 图形编辑器实际禁用、释放缓存、重启用。两包共享的内容束默认保持磁盘 2 项，确认恢复后 3 项；根目录工程、只读保存/恢复失败重试、已换下内容束及保留历史禁用后放弃副本均通过。最终轮补齐「稍后处理」单文件冲突确认（恢复此前修改并继续 / 放弃此前修改并继续 / 取消本次操作）：不阻塞同工程无关文件或其他包工程，决策前零磁盘文件与撤销副作用，恢复/放弃后增量合并动作参数/房间表单/瓦片图集并同步刷新已挂载与内联检查器助手（含插件禁启自动清理僵尸助手与重挂载）；未拦截路径非破坏性保留原副本并另存附加副本（`additional_backups`），并修正 Godot 4.8 Linux POSIX 权限标签使权限保留与只读回归在 Linux 实际执行。 |
| 原生撤销、[动作表单](../../addons/starweave/editor/workbench_action_params.gd)与误报消除 | 图形编辑器发送 Ctrl+Z / Ctrl+Y 键盘事件，核对挂载、登记、挂入已有资源、移除后的原索引、对象、文件和列表；撤销/重做内容束引用时正确吸收同动作伴随信号并在禁用前过滤与磁盘一致缓存项，消除未改动物品的误报警告，同时继续准确提示真正经检查器修改且未保存的外部资源（绝不自动落盘）。动作参数助手完整支持安全 JSON 整数范围、高精度浮点保真、四类标量未改动保护、可选键省略 vs falsy 分界及单步 Undo/Redo。 |
| 实验 F（5 房间、33,913 格、25 份外部内容） | 同机单轮耗时（ms）：直接调用 50 次瓦片回调 1.050、30 次物品回调 0.242；物品 20 次编辑经原生撤销 0.537 / 真实 Inspector 0.647；直接登记任务改名 20 次从 65.032 降至 0.618（全图收集 38 → 0）。接受的明确工程权衡：单次内嵌动作约 10.89 ms（6 次全图收集）与文件级写回语义，不引入全局反向依赖索引、多版本备份系统或持续文件监控；动作助手冲突检查在无恢复副本时短路零额外图收集。 |
| 实验 B 与 G（[玩家内容包指南](../guide/player-packs.md#pack-workbench)） | 此前实验 B 编辑器 43/43、三进程 32/9/9；按指南空白工程重做导出两份 ZIP 编辑器 28/28，原版沙盒三进程 34/15/15（含先开箱再对话逆序 34/34），覆盖受伤回血（24 → 12 → 20）、钥匙门、重复拾取保护、真实图集与碰撞、音乐替换、对决结算（经验 +15、金币 +10）、跨进程读档与移除表现包回退。 |

最终验收基线（2026-12-29）：Tier 1 静态护栏 0 问题；Tier 2 全部 134 份第一方 GDScript 编译通过；Tier 3 共 27 个套件、187/187 个用例、8195 项断言通过（其中 [批 3B 专项测试](../../tests/unit/editor/test_pack_workbench_batch3b.gd) 15/15 用例、701 项断言）；Python 工具测试 43/43 通过；`godot --headless --verbose` 0 错误、0 警告、0 泄漏；真实 Godot 4.8 图形编辑器（`xvfb-run` OpenGL3）补验「稍后处理」恢复/放弃/取消/只读失败/跨禁启检查器同步与撤销无误报全部通过（主套件 66/66、R1 28/28、R2 25/25，均直接核对磁盘 `.tres` 与副本文件）；聚焦独立只读对抗复审经 R1→R2→R3 收口通过（`VERDICT: PASS (0 Blocking)`）。

### Step 5D 批 3A 交付与复验（已验收）

2026-12-29 · 按 [ADR-0017](../adr/ADR-0017-step5d-batch3-editor-workbench-and-3a-boundaries.md) 交付 [Godot 原生内容包工作台](../guide/player-packs.md#pack-workbench)。本批修改限于 L4 编辑器与导出工具及其测试，沿用游戏启动时的授权校验。无需调整北极星蓝图。

| 范围 | 通过的场景 |
| --- | --- |
| [插件入口](../../addons/starweave/plugin.gd)与[工作台](../../addons/starweave/editor/pack_workbench_panel.gd) | 空白 Godot 4.8 Standard 工程启用原生 Dock，登记房间、应用表单、按门锚点插入返回出口、原生撤销重做、诊断定位。选错房间拒绝插入。未登记场景跳过自动轻扫，手动检查明确显示零错误和零提示。禁用后清理菜单、信号、子进程及临时报告，重新启用无重复注册 |
| [包工程保存与恢复](../../addons/starweave/editor/pack_workbench_state.gd) | 核对切换工程的保存、放弃、取消与失败重试，关联场景外部资源及内嵌资源的保存清单。真实 X11 图形编辑器更改 Hall、登记/移除房间及挂载 `content_bundle` 后禁用，释放全部工程引用后仍读回最新修改。无修改不写盘，无关工程、场景与共享外部资源保持原样。原子保存经全字段回读核验（拦截含尾部 `content_bundle` 的截断）；只读权限与空间受限时原件不变，单文件恢复副本支持暂缓后检查、重开恢复、恢复写回失败后经原生保存或检查器保存重试清理，并保留工程 UID |
| [导出器](../../addons/starweave/packs/public/pack_exporter.gd)与[子进程](../../addons/starweave/editor/pack_export_runner.gd) | 独立 CLI 完整检查、`PackExportRunner`、目录和 ZIP 导出均接受数组及对象形式的静态 JSON（及合法空静态资产），`PackLoader` 加载后 `get_resource_bytes()` 逐字节一致。包结构 JSON 校验、非包目录与符号链接保护、写入中止和清理通过；逐字节核对后跳过同进程冗余重读。受限盘（`RLIMIT_FSIZE` 0B/20B/80B）与正常盘对照中，目录与 ZIP 均报告写入失败并逐字节保留旧产物，恢复容量后均可重新导出并加载 |
| 官方沙盒 | 将工作台导出的 ZIP 安装到隔离的 `user://packs`，游戏自动发现并加载，验证 `base:village (150, 210) → wander:hall (96, 144) → base:village (150, 210)` 双向通行与返回出口一致性 |

验收基线为静态检查零问题，127 份第一方脚本编译通过，Godot 26 个套件、172 个用例、7494 项断言全部通过，其中 [工作台](../../tests/unit/editor/test_pack_workbench_batch3a.gd) 与 [导出器](../../tests/unit/packs/test_pack_exporter_batch3a.gd) 专项共 13 个用例、498 项断言。Python 工具测试 43/43 通过。无头详细日志无错误、警告或泄漏报告。聚焦独立只读复审 R2 通过（`VERDICT: PASS (0 Blocking)`）。

### Step 5D 批 2B-2 及第二批整体交付与复验（已验收）

| 范围 | 实际验证 |
| --- | --- |
| L1 `PackLoader` 最小来源诊断增量 | [`pack_loader.gd`](../../addons/starweave/engine/core/content/public/pack_loader.gd)、[`pack_source.gd`](../../addons/starweave/engine/core/content/internal/pack_source.gd) 与 [`pack_merger.gd`](../../addons/starweave/engine/core/content/internal/pack_merger.gd) 附带不泄露宿主绝对路径的 `source_label` / `source_index`（含尾斜杠目录还原），区分依赖缺失、依赖顺序颠倒、玩法包误依赖后置资源包（直接报 `INVALID_DEPENDENCY_KIND`）及重复包冲突来源，100% 向后兼容 `code`/`pack_id`/`message` 并经 `GameRuntime.get_boot_diagnostics()` 透传（[`test_content_packs.gd`](../../tests/unit/core/test_content_packs.gd) 新增 66 项断言） |
| L4 目录发现与小屏可读性增强 | 交付无状态公开辅助 [`PackPathResolver`](../../addons/starweave/packs/public/pack_path_resolver.gd)（默认 `user://packs` 字典序自动发现 + 严格 Fail-Closed `pack_order.json` 含 `enabled: []`、删文件恢复扫描、128 项 / 256 KiB 统一配额、与存档目录零耦合）；为 [`DefaultPauseSaveMenu`](../../addons/starweave/ui/public/default_pause_save_menu.gd) 与 [`SandboxHud`](../../samples/sandbox/ui/sandbox_hud.gd) 增加原生 `ScrollContainer`、滚轮/单调触屏拖动/键盘（`PgUp`/`PgDn` 与溢出态 `←`/`→`）阅读及水平安全走廊 `set_horizontal_insets()`（虚拟触控开启零重叠，整块面板在 `640×360`、`720×480`、`844×390`、`960×540` 下严格位于视口内；无 `runtime.input` 启动故障界面可用原生按键滚动与确认安全模式） |
| 官方沙盒完整接入、只读安全模式与主线隔离 | [`samples/sandbox/main.gd`](../../samples/sandbox/main.gd) 切换至 `setup_from_runtime(runtime, active_manifest, cfg)`，开放 `items/base:herb`、`duel`、`sandbox_heal_party` 与 4 项表现资源槽位，完整接入 `PackPathResolver`、`PlayerContentBridge`、`PackPresentationHelper`（共享解码上下文与战斗图集覆写）及 `format_save_recovery_message()`；[`village_room.gd`](../../samples/sandbox/rooms/village_room.gd) 对雾灯（两态 `80×256`）与补给箱（两态 `160×112`）执行轻量动态贴图尺寸兼容核验（兼容部分尺寸保留替换，越界自动回退原生）；落地四类启动失败精准分流（含 17 项第一方能力清单错误码）与完整拆除重建、纯第一方**只读安全模式**统一写档拦截（原主档与 `.bak` 字节 100% 保护），以及按 `ContentRegistry.get_entry_owner()` 区分普通第一方复用（`base:cavern_bat` 等）与受保护主线（`base:guide_talk` / `base:cavern_warden` 非静默反馈） |
| 真实多进程实验 A–E、六项补充验收、非无头图形实测与指南 | [`test_player_packs_batch2b2.gd`](../../tests/unit/packs/test_player_packs_batch2b2.gd) 与 [`batch2b2_process_worker.gd`](../../tests/unit/packs/batch2b2_process_worker.gd) 共 9 用例覆盖 ADR-0011 全部 10 项条件、真实多进程实验 A–E（含实验 A 正序与先开箱后交谈逆序自由探索、`ready_trial` 中间阶段跨进程恢复及固定战斗经验/金币精确断言、实验 D `64×256`/`144×256`/`160×256`/`768×352` 动态贴图兼容矩阵与玩家自有瓦片/碰撞/房与战斗 BGM 独立表现包跨进程移除恢复）及补充验收 1–6（含隔离 `XDG_DATA_HOME` 默认 `user://packs` 安装闭环）；另通过 `xvfb-run` 非无头 OpenGL3 窗口动态贴图渲染实测（`81/81`）、小屏长恢复提示交互实测（`126/126`）与 `/tmp` 独立 Linux 桌面发布二进制 `sandbox_desktop.x86_64` 实测；补全三类受众 [玩家内容包指南](../guide/player-packs.md)（含默认对话框前置说明、完整交互委派链路、装配返回值判错与动态图集尺寸说明）与 [指南总索引](../guide/index.md) |

2026-12-28 批 2B-2 与第二批整体正式验收基线（已通过外部独立复验、指南片段隔离实跑、真实物理碰撞与动态贴图图形窗口补充实测，并由维护者正式宣布验收通过）：Tier 1 静态护栏 0 问题，Tier 2 全部 120 份第一方 GDScript 编译通过，Tier 3 共 24 个套件、159 个用例全部通过（另已落实验收附带的两项非阻塞改进），Python 工具测试 43/43 通过，`godot --headless --verbose` 全量运行无错误、无警告、无资源/孤儿节点泄漏，独立只读复审 `VERDICT: PASS (0 Blocking)`。Step 5D 第二批（2A / 2B-1 / 2B-2）至此正式收口。

### Step 5D 批 2B-1 交付与复验（已验收）

| 范围 | 实际验证 |
| --- | --- |
| L1 只读增量与保留键防护 | 落地 [`SaveOperationResult.expected_datapacks`](../../addons/starweave/engine/core/save/public/save_operation_result.gd) 无公开 setter 只读属性（外层数组与内层仅含 `{"id", "version"}` 字典均以原生 `make_read_only()` 冻结，不暴露哈希或原始载荷）、[`pack_compatibility.gd`](../../addons/starweave/engine/core/save/internal/pack_compatibility.gd) 与 [`SaveRepository._build_pack_mismatch_result()`](../../addons/starweave/engine/core/save/public/save_repository.gd)（[存档测试](../../tests/unit/core/test_save_repository.gd) 4 用例 / 214 项断言）；在 [`room_schema.gd`](../../addons/starweave/packs/internal/room_schema.gd) 与 [`pack_exporter.gd`](../../addons/starweave/packs/public/pack_exporter.gd) 封堵玩家 JSON 伪造保留键 `__pack_runtime_clear_flag` |
| L4 表现辅助、房 BGM 重建与恢复提示 | 交付 [`PackPresentationHelper`](../../addons/starweave/packs/public/pack_presentation_helper.gd)（PNG/WebP/JPG 贴图与 OGG/WAV/MP3 音频解码、共享局部解码缓存与 128 MiB / 64 MiB 累计预算、`build_base_resource_slots()`、`attach_room_bgm_overrides()` 在 `_sync_audio_for_room()` 之前切流保留 `bgm_id`、`apply_room_texture_overrides()` 复用 Godot 原生 `TileSetAtlasSource.get_tiles_to_be_removed_on_change()` 覆盖静态与动画瓦片全部帧并保留碰撞/共享原资源隔离、`apply_battle_request_bgm()` 四级优先级）；[`DataRoomBuilder`](../../addons/starweave/packs/public/data_room_builder.gd) 收敛单向依赖并补齐玩家房 `bgm_resource_id` 重建；[`PackRoomRuntime`](../../addons/starweave/packs/public/pack_room_runtime.gd) 新增 `get_decode_context()` 与只读 `format_save_recovery_message()`（不增 `setup_player_rooms()` 参数） |
| L4 通用玩法桥接组件 | 交付可选零 UI 依赖的 [`PlayerContentBridge`](../../addons/starweave/packs/public/player_content_bridge.gd)（`bind_runtime()` 与 `configure()` 收敛单一接线并支持对称 `unbind()`）：一次性拾取支持显式 `pickup_flag` 与默认房间键 `(map_id, "__pack_picked:<id>")` 原子提交，完成可选任务派发及失败待补派记录写入后再依次发出 `pickup_granted` / `quest_event_failed` / `message_requested`（支持在 `pickup_granted` 中同步自动存档且保留条件失效后的无重奖单次补派）；逐扇独立 Fail-Closed 条件门（`Area2D`）与实时条件求值；遭遇区域动态门控（尊重创作者禁用态与 `ONCE_PER_INSTANCE`）并通过运行期保留键随单次 `EncounterTrigger` 精确注入 `clear_flag` 至统一战斗结算；监听 `DialogueService.dialogue_completed` 与 `BattleRunner.battle_finished`（仅 `VICTORY` / `SPARED`）派发标准任务事件 |
| 批 2B-1 组合测试与六项补充验收 | [`test_player_packs_batch2b1.gd`](../../tests/unit/packs/test_player_packs_batch2b1.gd) 共 5 用例 / 396 项断言，覆盖补充验收 1/4/5/6/7、验收 A–G 以及定向纠偏六项补充验收（普通/故障任务宝箱在 `pickup_granted` 回调中即时自动存档并跨新 `GameRuntime` 读档验证、128×64 六帧动画瓦片遇 64×64 拒绝与遇 96×64 兼容替换、`expected_datapacks` 只读契约与磁盘保护、具名默认战斗实现 `duel` + 玩家空玩法 ID 真实消耗与结算及未授权拒收） |

2026-12-27 批 2B-1 正式验收基线（已通过外部独立架构复审与真实 Godot 4.8 运行复验并获维护者正式验收）：Tier 1 静态护栏 0 问题，Tier 2 全部 117 份第一方 GDScript 编译通过，Tier 3 共 23 个套件、149 个用例、6298 项断言全部通过，Python 工具测试 43/43 通过，`godot --headless --verbose` 全量运行无错误、无警告、无资源/孤儿节点泄漏，独立只读对抗复审 `VERDICT: PASS (0 Blocking)`；L0 / L2 / L3 / `GameRuntime` / Step 5B 组件 / `samples/sandbox/main.gd` 在批 2B-1 全程零改动。批 2B-1 至此正式收口。

### Step 5D 批 2A 交付与复验（已验收）

| 范围 | 实际验证 |
| --- | --- |
| L1 / L2 / L3 底层最小增量 | 落地 L1 [`ActionCatalog.get_action_schema()`](../../addons/starweave/engine/core/narrative/public/action_catalog.gd)（深拷贝只读，配合 `has_action()` 精确区分无参动作与未注册动作，[任务单测](../../tests/unit/core/test_quest_runner.gd)新增 17 项断言）、L2 [`DialogueService.dialogue_completed`](../../addons/starweave/engine/services/dialogue/public/dialogue_service.gd)（仅正常到达终结且暂存提交成功后紧随 `dialogue_ended` 发出一次，取消/离树/失败绝不发出，[对话单测](../../tests/unit/services/test_camera_and_dialogue_services.gd)新增 35 项断言）以及经维护者批准的 L3 四个纯只读默认实现 ID getter（[`ExplorationRunner.get_default_mode_id()`](../../addons/starweave/engine/modules/exploration/public/exploration_runner.gd)、[`BattleRunner.get_default_battle_mode_id()` / `get_default_damage_formula_id()` / `get_default_settlement_policy_id()`](../../addons/starweave/engine/modules/combat/public/battle_runner.gd)，均仅返回原始 `StringName`，不暴露内部 `ImplementationSet`） |
| 能力声明、快照兼容与去重后的单一共享规则 | 扩展 [`PackCapabilityManifest`](../../addons/starweave/packs/public/pack_capability_manifest.gd)（写范围、共享事件、单场遭遇经验/金币上限、`defaults_from_boot_config()`、全扩展点及具名默认冲突诊断 `CONFLICTING_DEFAULT_CAPABILITY`、`export_creator_snapshot()`/`from_creator_snapshot()` 完整往返与 `action_schemas_complete` 区分完整 `ActionCatalog` 快照 vs 旧版部分字典/缺键历史快照 vs 无 Schema 快照）；单一私有规则模块 [`pack_content_rules.gd`](../../addons/starweave/packs/internal/pack_content_rules.gd)（零验证器框架，含防 `int64` 溢出饱和累加）直接复用 L1 `ActionCatalog` 消除重复参数类型转换逻辑，并收敛统一 `validate_encounter_capabilities()` 核验最终三项战斗扩展点；扩展 [`room_schema.gd`](../../addons/starweave/packs/internal/room_schema.gd)（`encounter_zones`、条件门、交互扩展字段与遮蔽/保留/互斥主行为校验） |
| 5B 内容导出、场景重建与全类别运行期权威核验 | [`PackProjectResource`](../../addons/starweave/packs/public/pack_project_resource.gd) 挂载可选 `content_bundle`；[`PackExporter`](../../addons/starweave/packs/public/pack_exporter.gd) 复用 5B 编译器纯 JSON 导出 `items`/`characters`/`dialogues`/`quests`/`encounters`、拦截 `content_bundle.maps`、提取 `EncounterZone2D` 与 `MapPortal2D` 条件元数据；[`DataRoomBuilder`](../../addons/starweave/packs/public/data_room_builder.gd) 重建 `EncounterZone2D` 并将条件门重建为 Fail-Closed 原生 `Area2D`（同目标双门独立，无条件门继续为 `MapPortal2D`）；[`PackRoomRuntime`](../../addons/starweave/packs/public/pack_room_runtime.gd) 新增推荐一行入口 `setup_from_runtime(runtime, manifest, boot_config = null)`，直接以 Runner 实际默认实现为唯一真值源（检测 `MISMATCHED_RUNTIME_DEFAULT` / `MISSING_RUNTIME_DEFAULTS`，保持批 1 纯房间四参向后兼容且自动核验真实默认探索模式），对玩家遭遇定义、`EncounterZone2D` 与交互点引用的全部遭遇（含第一方、依赖包与覆写后遭遇）统一核验最终三项战斗扩展点（不限制第一方自身开战与可信奖励动作）并补齐全类别权威引用校验与覆写复验 |
| 批 2A 专项测试与最小文档 | [test_player_packs_batch2a.gd](../../tests/unit/packs/test_player_packs_batch2a.gd) 共 10 用例 / 473 项断言（覆盖补充验收 1–6 的 2A 全部要求、R1 复审 4 项回归，以及外部复验三项定向纠偏的真实 `GameRuntime` + `enter_map`、第一方遭遇三扩展点双载体矩阵、双向触发器覆盖、第一方自由开战及四类快照往返对照）；同步最小批 2A [玩家内容包使用说明](../guide/player-packs.md)（严格仅说明已交付能力，不提前宣称批 2B 可用） |

2026-12-27 批 2A 正式验收基线（已通过外部独立复验并获维护者正式验收）：Tier 1 静态护栏 0 问题，Tier 2 全部 114 份第一方 GDScript 编译通过，Tier 3 共 22 个套件、144 个用例、5885 项断言全部通过，Python 工具测试 43/43 通过，`godot --headless --verbose` 无错误、无警告、无泄漏，独立只读对抗复审 0 阻塞通过；L0 / `GameRuntime` / Step 5B 场景组件全程零改动。批 2A 至此正式收口。

### Step 5D 第一批交付与复验（已验收）

依据 [ADR-0015](../adr/ADR-0015-step5d-player-packs-and-batch1-room-pipeline.md)，Step 5D 第一批已完成最小玩家房间创作与游玩闭环、全部定向纠偏与[玩家房间使用说明](../guide/player-packs.md)并正式验收收口（严格止步于第一批，无 `addons/starweave/editor/` 或批 2/批 3 业务代码）。另已单独修正 Step 4A 既有探索用例 `test_float32_overflow_actor_free_detached_container_and_rollback_safety_guards` 的淡出/淡入帧时序敏感问题（L3 生产代码零改动）。

| 范围 | 实际验证 |
| --- | --- |
| L1 预批增量与 `ARCH-001` `L4_PACKS` | 落地 `ContentRegistry.get_resource_bytes()`（仅保留胜出 `resourcepack` 字节、SHA-256 去重防别名放大、立即释放 `_PackSource`，[内容包测试](../../tests/unit/core/test_content_packs.gd)新增 23 项断言）；[`arch_contracts.py`](../../tools/checks/arch_contracts.py) 新增 `L4_PACKS` 分层边界并补齐正反例单测（[test_tier1_guards.py](../../tests/tools/test_tier1_guards.py)，Python 43/43 通过） |
| L4 最小玩家房间管线（`addons/starweave/packs/`） | 交付 [PackCapabilityManifest](../../addons/starweave/packs/public/pack_capability_manifest.gd)、[PackProjectResource](../../addons/starweave/packs/public/pack_project_resource.gd)（含 `add_dependency()` 与空可选版本自动省略）、[room_schema.gd](../../addons/starweave/packs/internal/room_schema.gd)（v1 纯 JSON 扁平三元组 + 6 层 / 65,536 格 / `[-512,512]` / `4096px` 上限 + `target_placement` 校验）、[PackExporter](../../addons/starweave/packs/public/pack_exporter.gd) 与 [export_cli.gd](../../addons/starweave/packs/internal/export_cli.gd)（目录 + ZIP、非包目录与符号链接保护、路径碰撞单射、原生碰撞禁用与 `target_placement` 一致性、同包入口与包清单上下界提前校验）、[DataRoomBuilder](../../addons/starweave/packs/public/data_room_builder.gd)（预检图片头尺寸、去重缓存、128 MiB 累计 RGBA8 预算与零/负预算 Fail-Closed、安全回退不改碰撞体）与 [PackRoomRuntime](../../addons/starweave/packs/public/pack_room_runtime.gd)（权威清单核验、跨命名空间房间与资源覆写拦截、出口目标与门锚点宿主实际场景可用性校验、跨房间及覆写后目标出生点复验、按 `get_datapacks()` 加载序确定性裁决独占门锚点） |
| 真实地图实测、沙盒归属隔离、指南实跑与真编辑器协作 | 128×128 五层俯视（22,136 格，JSON `180.5 KiB` / ZIP `54.1 KiB`，重建 `7.61 ms`）与 256×32 四层横版（11,009 格，JSON `90.2 KiB` / ZIP `26.2 KiB`，重建 `3.01 ms`）导出加载实玩全过；[main.gd](../../samples/sandbox/main.gd) 仅开放通用 `"village_north_gate"` 锚点、按 `ContentRegistry.get_entry_owner("rooms", map_id)` 严格隔离第一方专属交互（含授权覆写 `base:village`）；[第一批回归套件](../../tests/unit/packs/test_player_room_packs_batch1.gd)共 11 用例 / 321 项断言（含第一方村庄→玩家大厅→第一方花园物理穿门）；[最小玩家房间使用说明](../guide/player-packs.md)第 6 节接线在独立工程以真实方向输入物理穿门往返实跑通过；`xvfb-run` 真实 Godot 4.8 OpenGL3 图形编辑器子进程协作探针通过 |

2026-12-27 验收基线：Tier 1 静态护栏 0 问题，Tier 2 全部 112 份第一方 GDScript 编译通过，Tier 3 共 21 个套件、132 个用例、5360 项断言全部通过，Python 工具测试 43/43 通过，`godot --headless --verbose` 无错误、无警告、无泄漏，最终聚焦独立只读复审 0 阻塞 / 0 非阻塞通过；L0 / L2 / L3 / `GameRuntime` 全程零改动。首版有意保留的限制（不支持玩家自定义脚本、Shader/Material、完整 `TileSet` 序列化、非正交网格、动画/翻转瓦片、斜面/复杂多边形或单向碰撞、瓦片导航网格、碰撞/瓦片非 `(1,1)` 缩放及图层偏移）均已在导出期明确诊断并写入[使用说明](../guide/player-packs.md)。

### 默认 UI 迁入与便利接口交付与复验（已验收）

| 范围 | 实际验证 |
| --- | --- |
| L4 官方可选默认 UI（`addons/starweave/ui/public/`） | 正式迁入 [DefaultDialogueBox](../../addons/starweave/ui/public/default_dialogue_box.gd)、[DefaultPauseSaveMenu](../../addons/starweave/ui/public/default_pause_save_menu.gd)、[DefaultBattleOverlay](../../addons/starweave/ui/public/default_battle_overlay.gd)（含 `TextureRect.EXPAND_IGNORE_SIZE` 大尺寸自定义敌人贴图布局修复与统一画布坐标触屏防误触）与共享轻量辅助 [MenuAxisRepeater](../../addons/starweave/ui/public/menu_axis_repeater.gd)；移除原 `samples/sandbox/components/`；`ARCH-001` 新增 `L4_UI` 分类并补齐正反例测试（[test_tier1_guards.py](../../tests/tools/test_tier1_guards.py)） |
| 三项便利接口与同进程重开档 | 落地 `SaveRepository.has_slot()`、`WorldState.reset()` 与 `BulletTurnBattleSession.select_command()`，继续暂缓 `MinimalDuelBattleSession.trigger_action_by_index()`；[samples/sandbox/main.gd](../../samples/sandbox/main.gd) 在 `start_new_game()` 配合 `world_state.reset()` + `quest_runner.import_state({})` 复原世界与任务进度并保留 `MetaProfile` 与磁盘存档 |
| 仓外空白工程插件独立交付（10 项全过） | 在仅安装 `addons/starweave/`（0 份媒体文件、无 `samples/`）的空白 Godot 4.8 工程中完成 10 项独立交付实测（含 960×540 窗口 / 640×360 逻辑视口 + 虚拟触控下 128×128 与 256×256 敌人贴图不挤出弹幕区与主指令栏），无头 58/58 + 真实 OpenGL3 窗口 28/28 断言全过；仓库全量门禁 20 套件 120 用例 5013 项断言、104/104 脚本、Python 42/42 与独立复审（0 阻塞）全部通过，正式验收收口 |

### Step 5C 交付与复验（已验收 · 批 1 与批 2 整体收口）

Step 5C 在 L4 `samples/sandbox/` 交付中性原创 2D RPG 示例沙盒（「雾灯村与回声矿洞」），复用 `GameRuntime` 与 Step 5B 第一方创作套件，并按 [ADR-0013](../adr/ADR-0013-step5c-l3-minimal-increments.md) 落地 L3 最小增量；沙盒采用维护者确认的**横屏优先策略（方案 A，`orientation=4`、`stretch/aspect="expand"`）**。

| 范围 | 实际验证 |
| --- | --- |
| 批 1 · L3 最小增量、沙盒闭环与指引收口 | 落地 [ADR-0013](../adr/ADR-0013-step5c-l3-minimal-increments.md) 战斗只读查询、对决内置光标与 `ExplorationRunner.sync_active_location()`（含[战斗测试](../../tests/unit/modules/test_combat_module.gd)与[探索测试](../../tests/unit/modules/test_exploration_module.gd)）；先登记 `ASSETS_LICENSES.md` 第四分区与 `THIRD_PARTY_NOTICES.md` 再引入 7 份 `< 50 KiB` Kenney CC0 像素/音频资产；[main.gd](../../samples/sandbox/main.gd) 逐项检查 `exp_modes.add()` / `bat_modes.add()` 返回值；同步修正 [gameplay-flow.md](../guide/gameplay-flow.md)、[getting-started.md](../guide/getting-started.md) 与 [authoring.md](../guide/authoring.md) 中候选登记、手动存档前 `sync_active_location()`、战败读档顺序与切房失败说明 |
| 要求 1 · 样例候选组件零素材独立复用 | 清空当时 `samples/sandbox/components/battle_overlay.tscn` 对沙盒 Kenney 图集的直接依赖（贴图仅由 [main.tscn](../../samples/sandbox/main.tscn) 注入，空贴图走原生几何/纯文本回退）；验收时四个候选组件位于 `samples/sandbox/components/`，已在原沙盒、独立宿主与仓外干净 Godot 4.8 工程实测通过（0 缺资源、0 报错；后续已按 [ADR-0014](../adr/ADR-0014-default-ui-promotion-and-convenience-apis.md) 正式迁入 `addons/starweave/ui/public/`） |
| 要求 2 与问题 1 · 正式地图名与全链路分阶段恢复 | [main.gd](../../samples/sandbox/main.gd) 通过 `ContentRegistry` `"rooms"` 条目解析 `MapEntryResource.display_name` 并支持 `content_bundle_override`；按 [ADR-0009](../adr/ADR-0009-step4a-exploration-runner-convergence.md) 区分切房阶段 1–2（保留原房间实例）与阶段 3 后期失败（经局部辅助 `_has_usable_active_room()` / `_recover_to_safe_room()` 优先恢复原有效位置、次选回雾灯村、双失败切标题并关闭暂停菜单，不覆写原存档）；覆盖 `0.0s`/`0.15s` 切房失败、战后恢复失败、读档双失败及缺档/损坏/未来版本/数据包不匹配原档保护 |
| 要求 3 与问题 2/3/动态缩放 · 多敌/多物原生滚动、触控避让与缩放跟随 | [project.godot](../../project.godot) 启用 `orientation=4`、`stretch/aspect="expand"`；默认战斗界面以原生 `ScrollContainer` 包裹敌人、子菜单与指令栏，统一通过容器 `resized` 与滚动条 `Range.changed` 延迟同步当前选中项可见性（零每帧轮询、不干扰鼠标滚轮与触控拖动浏览）；在 `960×540`、`844×390`、`720×480` 真实非无头 OpenGL3 窗口与 X11 双进程键盘实玩中验证 1/3/4 敌、0/1/10/12 物品、弹幕与最小决斗运行中连续动态缩放（`720×480→844×390→960×540` 与 `844×390→960×540→720×480`）及触控避让与 `MERCY` 命中（模拟触控与桌面窗口实测，移动端真机仍留待首版跨平台验收） |
| 八项创作者实操、性能实测与自动化复验 | 仓外独立工程补齐全部 8 项创作者实操（含实验 2 改对话条件重启生效、实验 3 改任务条件重启生效、实验 4 实际 `Theme`/战斗视觉与重启后 `AudioStreamPlayer` BGM 切换、实验 8 空白工程仅依公开指南搭完可玩闭环与跨进程存读档）；`build_battle_request()` 单次遇敌实测 1/10/100/500/1000 物品中位数 `0.050/0.089/0.563/2.551/5.086 ms`；[沙盒闭环测试](../../tests/unit/sandbox/test_sandbox_playable_loop.gd)共 9 用例 / 427 断言 |

2026-12-26 完成最终动态缩放纠偏并通过全量三层门禁与独立只读复审（0 阻塞），依维护者授权正式验收收口 Step 5C（批 1 与批 2 整体）：Tier 1 静态护栏 0 问题，Tier 2 编译全部 104 份第一方 GDScript（失败 0 份），Tier 3 共 20 个套件、115 个用例、4873 项断言全部通过，Python 工具测试 41/41 通过，`godot --headless --verbose` 无错误、无警告、无泄漏；真实非无头 OpenGL3 窗口动态缩放与双进程 X11 键盘实玩全部通过；批 2 与最终纠偏全程保持 L0–L3、`GameRuntime` 与 Step 5B 套件零改动。

### Step 5B 交付与复验（已验收）

| 范围 | 实际验证 |
| --- | --- |
| 批 1 · 强类型第一方 `Resource` 与单向编译（[批 1 测试](../../tests/unit/authoring/test_authoring_batch1.gd)） | 在 L4 `addons/starweave/authoring/public/` 交付 17 项强类型创作资源、单向编译器 `ContentBundleResource`、无状态运行期衔接辅助 `AuthoringRuntimeHelper` 与 `RoomSettings`（房间相机边界/BGM/主角路径钩子）；`MapEntryResource` 承担地图身份与默认探索模式唯一权威配置；`DeclarativeDialogueResource` 与真实第三方 `godot-dialogue-manager v4.3.0` 和平共存；`ARCH-001` 精准放行 `authoring/public/` 并阻断 `L4_RUNTIME -> L4_AUTHORING` 及 `authoring/internal/` 越界访问 |
| 批 2 · 可选 2D 场景触发组件与内部收敛（[批 2 测试](../../tests/unit/authoring/test_authoring_batch2.gd)） | 交付 `InteractableMarker2D`、`MapPortal2D`、`EncounterZone2D`（互斥枚举 `TriggerPolicy { REARM_ON_EXIT, ONCE_PER_INSTANCE }`）与可选一行辅助 `AuthoringRuntimeHelper.bind_room_triggers(room, exploration)`，直接复用既有 `ExplorationRunner.emit_encounter()` 与 `request_map_exit()`；共用绑定、主角核对、实时几何重叠复核与进出锁收敛至私有组合脚本 `addons/starweave/authoring/internal/room_trigger_binding.gd`（零新增公开接口或抽象框架） |
| 真实物理、出生重叠与双模式接入 | 通过 `EncounterZone2D` 十项真实物理行为验收，修复零秒进房出生位置滞后重叠导致的误触发、一次性遭遇提前消耗与双向门往返问题；验证绑定模式自动核对受控主角、独立手工接线依托 Godot 原生 `collision_layer` / `collision_mask` 筛选主角与 NPC |
| 编辑器交互与[创作指南](../guide/authoring.md) | 外部独立复验已在真实 Godot 4.8 图形编辑器中验证组件创建、枚举切换、嵌套条件/对话编辑、子内容包拖拽与重载保留；原样提取指南第 4 节完整脚本在仓外空白 Godot 4.8 工程仅凭真实键盘输入跑通普通对话、分支选项、结束恢复移动与解锁切图，并补充条件选项设计提示 |

2026-12-25 全量三层门禁与外部独立复验全部通过并由维护者正式验收：Tier 1 静态护栏 0 问题，Tier 2 编译全部 96 份第一方 GDScript，Tier 3 共 19 个套件、104 个用例、4329 项断言全部通过（其中 Step 5B 批 1 共 5 个用例/205 项断言，批 2 共 5 个用例/194 项断言），Python 工具测试 41/41 通过，Godot `--verbose` 无错误、无警告、无资源/孤儿节点泄漏；全程保持 L0–L3 与 `addons/starweave/runtime/` 零改动，无需调整北极星蓝图。

### Step 5A 交付与复验（已验收）

| 范围 | 实际验证 |
| --- | --- |
| L4 [启动配置](../../addons/starweave/runtime/runtime_boot_config.gd)与[默认装配入口](../../addons/starweave/runtime/game_runtime.gd) | 覆盖纯代码挂载与预制 [game_runtime.tscn](../../addons/starweave/runtime/game_runtime.tscn) 两种接入路径；单次 `EngineHost.start()` 整批锁定全部 7 处扩展点并立即截断后续换绑；默认 `DeclarativeDialogueDriver` 自动绑定已加载 `ContentRegistry`；保留作者预设的 `Camera2D.zoom` 并停用闲置预制相机 |
| L4 失败回滚、生命周期与多实例边界（[入口测试](../../tests/unit/runtime/test_game_runtime.gd)） | 阶段 1 预检与阶段 2 锁定失败零副作用且可重试（拦截纯空白 `save_dir`/`engine_version`、容器碰撞、相机子树嵌套、已释放外部节点等）；阶段 3 锁后绑定与回调离树重挂/释放安全静态回滚零残留；验证双实例运行状态/服务实例隔离、真实 `LocalFileSaveStorage` 独立稳定目录槽位与跨周目重启恢复隔离及同目录共享持久化边界；临时离树重挂恢复输入与虚拟触控链路；永久销毁依托逆序析构与 `_CameraUnbindGuard` 先清房间边界再对称解绑外部相机与第三方驱动 |
| L4 全链路与流程先序协同 | 单一 `GameRuntime` 跑通探索切图、声明式对话、任务推进、俯视/横版与弹幕/对决战斗、统一结算、槽位与跨周目存读档；`GameplayFlowCoordinator` 先于 `runtime_booted` 完成配置，确保游戏监听 `battle_finished` 时即观测到已恢复房间状态 |
| 架构门禁与[快速开始指南](../guide/getting-started.md) | [arch_contracts.py](../../tools/checks/arch_contracts.py) 精准识别 `L4_RUNTIME` 三项公开入口供 `samples/` 合法接入，同时继续拦截 `runtime/` 私有路径、`L4_EDITOR` 内部实现、第三方边界与 L0–L3 反向依赖（补齐 15 类正反例单测与仓外 `samples/sandbox/main.gd` 实测）；并在仓外空白 Godot 4.8 Standard 工程中实跑验证默认入口快速开始脚本 |

2026-12-25 全量三层门禁、独立架构复验与定向纠偏全部通过并由维护者正式验收：Tier 1 静态护栏 0 问题，Tier 2 无头导入并编译全部 73 份第一方 GDScript，Tier 3 共 17 个套件、94 个用例、3930 项断言全部通过（其中 Step 5A 共 8 个用例、256 项断言），Python 工具测试 39/39 通过，`godot --headless --verbose` 无错误、无警告、无资源/孤儿节点泄漏；另在仓外隔离副本实测 `samples/sandbox/main.gd` 通过 `check_all.py --fast`（0 问题），并在仓外空白 Godot 4.8 Standard 工程实跑通过快速开始默认入口示例与跨进程本地存档恢复。全程保持 L0–L3 零改动，无需调整蓝图。

### Step 4C 交付与复验（已验收）

| 范围 | 实际验证 |
| --- | --- |
| L3 [可选流程协调器](../../addons/starweave/engine/modules/gameplay_flow/public/gameplay_flow_coordinator.gd) | 在同一主场景中交叉运行俯视、横版与默认弹幕、最小对决。四次均返回原房间实例及坐标，恢复相机、焦点与音乐，保留剧情已切换的曲目 |
| L3 [遭遇联调测试](../../tests/unit/modules/test_gameplay_flow.gd) | 胜利、饶恕、逃跑自动返回，战败由游戏接管。取消、开战失败和结算失败尝试恢复。换房、同一房间再次挂起、复活后立即接战时，旧场次不会接管新场次。恢复失败单独报告，已提交的战果不重复发放 |
| L3 复用 L2 生命周期与输入 | 无头模拟探索和战斗切后台再恢复，检验移动输入清零、挂起房间停移、弹幕冻结和恢复后单次结算。移动端实机验收仍按首版计划执行 |
| [玩法指南](../guide/gameplay-flow.md) | 在空白 Godot 4.8 Standard 工程中直接运行指南脚本，四次返回坐标均为 `(96, 48)`，金币依次为 3、6、9、12。另用带碰撞形状的 `Area2D` 验证延迟开战，原地返回只触发一次 |

2026-12-25 全量三层门禁通过。静态检查零问题，Godot 4.8 无头导入并编译 70 份脚本，16 个套件、86 个用例、3674 项断言全部通过，其中本步新增 11 个用例、466 项断言。另通过 38 项 Python 测试，详细日志无错误、警告或泄漏报告。仓外连续运行 100 场胜利与取消，每次收尾后监听数量均恢复到初始值。独立只读复审确认本轮无遗留阻塞项。

本步沿用 L0–L2 和两个既有玩法模块的公开接口。游戏在物理碰撞回调中触发遭遇时，用 Godot 原生延迟信号即可安全挂起房间。无需新增调度器或调整蓝图。

### Step 4B 定向纠偏复验（已验收）

| 范围 | 通过的场景 |
| --- | --- |
| L3 提交前中断 | 轮询、物理步进和输入信号共用结算入口。场地或容器在结果产生后、剧情动作执行期间失效，均取消结算并清理焦点和音乐。仅协调器临时离树可恢复，提交后不重复发奖 |
| L3 菜单输入 | 默认触控层经统一输入服务操作主菜单、目标与物品，验证长按、斜向抖动、跨回合回中、键盘与手柄去重、失焦、后台及原生暂停 |
| L2 音频与 L3 战斗 | 经维护者批准新增[两个音乐快照接口](../adr/ADR-0010-step4b-bgm-snapshot-ownership.md)。连续 20 场外部切歌后快照栈均归零，保留外层剧情和后压入的快照 |
| L3 战败策略 | 默认战败和取消均为零次永久提交。自定义处罚可逐项修改或批量导入暂存状态，有变化时只提交一次 |

2026-12-24 复验通过。静态检查零问题，Godot 4.8 无头导入并编译 68 份脚本，15 个套件、75 个用例、3208 项断言全部通过。另通过 38 项 Python 测试，`--verbose` 无错误、警告或泄漏报告。独立只读复审在本轮范围内未发现遗留阻塞项。触控验证使用模拟屏幕事件，移动端实机验收仍按首版计划执行。

### Step 2 修订复验基线（已验收）

维护者已确认[装配与选择方案](ARCHITECTURE.md#启动和选择)并验收 Step 2 修订。旧原型已在仓库外备份，原型的完整插件生命周期、代理、热卸载及其专属测试不再是首版要求。取舍见 [ADR-0004](../adr/ADR-0004-native-modules-and-extension-boundaries.md)。

| 旧测试关注点 | 现在要守住的行为 | 复验入口 |
| --- | --- | --- |
| 宿主启停和登记失败 | 整批检查成功后才开放选择。失败可重试，重复启动不改变结果，信号发出时已经锁定。入口之间互不干扰 | [入口测试](../../tests/unit/kernel/test_engine_host.gd) |
| 登记表和实现选择 | 默认策略可单独工作。名称只在本组内有效，空白和重复登记不改原值，点名不存在的实现时选择失败 | [候选清单测试](../../tests/unit/kernel/test_implementation_set.gd) |
| 服务调用、事件与状态隔离 | 在真实场景树中用替身切房和切换战斗。直接调用进度接口，用信号通知观察者。切换失败保留当前房间和进度 | [装配示例](../../tests/unit/kernel/test_native_wiring.gd) |
| 分层和跨语言边界 | 跨模块只引用公开接口，领域独立于场景，服务可用原生节点，第三方只由适配器接入，跨语言约束仅检查正式契约 | [架构检查](../../tools/checks/arch_contracts.py)与[正反例](../../tests/tools/test_tier1_guards.py) |

在仓库根目录运行 `python3 tools/check_all.py` 复验三层门禁。另已在空 Godot 4.8 工程中单独启用插件并启动入口。这里的地图和战斗只验证选择与状态归属，完整玩法留到 Step 4。

## 阶段与交付顺序

| 阶段 | 状态 | 交付与验收重点 |
| --- | --- | --- |
| Step 0 · 立项 | 已验收 | 仓库、许可、蓝图与决策记录。架构后续调整见 ADR-0004 |
| Step 1 · 工程基础 | 已验收 | 本地钩子、三层门禁、CI、双语入口及正反例测试 |
| Step 2 · 原方案 | 已调整 | 原型取舍见 [ADR-0004](../adr/ADR-0004-native-modules-and-extension-boundaries.md) |
| Step 2 · 修订 | 已验收 | 常驻入口、启动时登记、按需选择和配套测试已完成并通过验收 |
| Step 3A · L1 领域与内容 | 已验收 | `SaveStorageContract`、内容索引与目录/ZIP 玩家包合并、世界状态与跨周目模型、条件与任务状态机、JSON 存档迁移与原档保护 |
| Step 3B · L2 原生服务 | 已验收 | 完成仓外 Godot 4.8 插件实测（[ADR-0006](../adr/ADR-0006-plugin-compat-and-step3b-services.md)）与最终收口（[ADR-0007](../adr/ADR-0007-step3b-boundary-convergence.md)）：L1 声明式对话与原生只读快照、装配截止与一次性候选清单、统一领域提交分界线、7 项 L2 原生服务与自适应虚拟触控及最小场景无头测试已通过验收 |
| Step 3C · 适配与用户文档 | 已验收 | 按 4.8 实测结果落地零内嵌第三方源码的可选适配器（含 `PhantomCameraHost` 控制权交接、信号所有权精准边界与双轨真插件矩阵复验）及 `docs/guide/` 首批用户指南 Markdown，已通过验收 |
| Step 4A · L3 探索玩法 | 已验收 | 按 [ADR-0008](../adr/ADR-0008-step4-exploration-and-combat-boundaries.md) 与 [ADR-0009](../adr/ADR-0009-step4a-exploration-runner-convergence.md) 落地 `ExplorationRunner`（单操作所有权、五阶段失败语义与共享相机归属清理）、默认 2D 俯视探索与最小 2D 横版探索，已通过验收 |
| Step 4B · L3 战斗与结算 | 已验收 | 验证逐遭遇选择、单次结算、触控菜单与战斗音乐交接，见[战斗测试](../../tests/unit/modules/test_combat_module.gd)和[音频测试](../../tests/unit/services/test_audio_and_transition_services.gd) |
| Step 4C · 玩法联调与指南 | 已验收 | 探索与战斗联调、[可运行的玩法指南](../guide/gameplay-flow.md)与独立复审已全部通过维护者验收，Step 4 整体收口 |
| Step 5A · 官方默认装配入口 | 已验收 | 按 [ADR-0011](../adr/ADR-0011-step5-integration-authoring-and-packs.md) 在 L4 `addons/starweave/runtime/` 交付 `GameRuntime`、`game_runtime.tscn` 与 `RuntimeBootConfig`（L0–L3 零改动），同步 `ARCH-001` L4 入口规则、真实本地存档隔离测试与快速开始指南，已正式验收 |
| Step 5B · 第一方创作套件 | 已验收 | 在 L4 `addons/starweave/authoring/public/` 交付强类型自定义 `Resource` / `ContentBundleResource` 单向编译、4 个可选轻量场景组件、`bind_room_triggers()` 辅助与[创作指南](../guide/authoring.md)（L0–L3 与 `runtime/` 零改动），批 1 与批 2 已整体正式验收 |
| Step 5C · 中性可玩沙盒 | 已验收 | 批 1 与批 2 整体正式验收通过（[ADR-0013](../adr/ADR-0013-step5c-l3-minimal-increments.md) L3 最小增量、中性可玩沙盒、样例内独立候选组件零素材复用、阶段 3 切房后期失败恢复、多敌/多物/动态窗口缩放选中项可见性、8 项创作者实操、全量门禁 4873 断言与独立复审 0 阻塞）；移动端真机留待首版跨平台验收 |
| Step 5C+ · 默认 UI 迁入与便利接口 | 已验收 | 按 [ADR-0014](../adr/ADR-0014-default-ui-promotion-and-convenience-apis.md) 正式迁入 4 项可选默认 UI（含大尺寸敌人贴图自适应修复与统一画布坐标触屏防误触）、落地 3 项最小便利接口与同进程重开档任务复原，全量门禁 5013 断言、空白插件工程 10 项交付与独立复审（0 阻塞）全部通过并正式验收 |
| Step 5D · 玩家包与工作台 Dock | 已验收 | [批 1](../adr/ADR-0015-step5d-player-packs-and-batch1-room-pipeline.md)、[批 2](../adr/ADR-0016-step5d-batch2-content-bridge-and-minimal-increments.md) 及 [批 3A/3B](../adr/ADR-0017-step5d-batch3-editor-workbench-and-3a-boundaries.md) 均已正式验收，Step 5D 整体收口（134 份脚本、187 用例 / 8195 断言、Python 43/43、真实图形编辑器实测及 R3 复审 0 阻塞） |
| Step 5E · 指南与 VitePress 站点 | 已验收 | 按 [ADR-0018](../adr/ADR-0018-step5e-bilingual-docs-site-and-central-snapshot.md) 完成批 5E-1（共享主题 `docs-site/` 底座与 15 篇中文产品指南）与批 5E-2（15 篇 1:1 英文正文、双语导流/搜索、本地化 OG 元数据、发布前双语门禁与中央站隔离预检），Step 5E 与 Step 5 整体正式验收收口（中央站后续按 ADR-0021 上线，见品牌与网页预览行） |
| 首版发布前 · 批 P1 混编验证 | 已验收 | 按 [ADR-0019](../adr/ADR-0019-prerelease-rust-interop-and-delivery-boundaries.md) 完成 L3 `DamageFormulaPolicy` + L0 `SaveStorageContract` 双 Rust (`gdext`) 扩展点、类型化字典输入签名预检加固、双向存档互操作、逐场切换与移除扩展纯脚本回退，已正式验收 |
| 首版发布前 · 批 P2 候选插件包 | 已验收 | 已完成 `0.1.0` 确定性候选插件发布包 `starweave-addon-0.1.0.zip`（`SHA-256 = 249c60e8...`）、源码一致性校验、双语发行说明、三种安装方式与干净/已有工程及真实图形编辑器交付验证，已正式验收 |
| 首版发布前 · 批 P3 跨平台与收口 | 已验收 | 批 P3 按 `P3a → P3b → P3c` 分三批推进并**整体正式验收通过**：**批 P3a 已验收**（P2 基线溯源、四端原生导出、编辑器隔离与 8 份许可核查及四端图形预验）；**批 P3b 已验收**（Linux/Windows 11 VM/macOS Sequoia VM/Android 14 模拟器完整标准路线、跨进程存读档、持键/持摇杆失焦与后台恢复补验、原生 `420 → 560 → 420 DPI` 补验、虚拟触控替换与同源临时 `orientation=6` 旋转/刘海安全区均已通过）；**批 P3c 已验收**（完成发行身份定稿、沙盒离线许可视图与 Android 官方模板额外组件声明含逐字 LLVM 例外/ThreeTenBP BSD-3-Clause/Boost 1.0/`kotlinx.coroutines 1.6.4` NOTICE、无密钥四端沙盒导出、三端桌面冒烟、正式 Release APK ECDSA P-256 v2+v3 签名、ARM64 物理真机 Android 16 全链路及维护者人工签收与发布准备归档，Linux 实体手柄与 macOS 实体音频/Apple Silicon 留作公开硬件待验边界，详见 [ADR-0019](../adr/ADR-0019-prerelease-rust-interop-and-delivery-boundaries.md) §6） |
| 品牌与网页预览 · 标识、Web 试玩站与中央文档接入 | 待确认（实现与验证已完成，待维护者签收） | 按 [ADR-0020](../adr/ADR-0020-brand-identity-and-web-preview-boundaries.md) 与 [ADR-0021](../adr/ADR-0021-central-docs-snapshot-and-commit-body-standard.md) 交付「双方织星」折叠织带母版与同源派生、`game/` 单线程 Web 沙盒、OFL 中文子集、共享主题外壳与玩家精简首页/独立源码许可子页、手动 `web_preview.yml` 构建/验收/部署/公网复核流水线；预览首次公网验证 run `53108045905` 全绿；中央文档站已上线（来源自动快照 run `53114721611`、中央聚合与线上回执 run `53114837983` 全绿）；不改冻结原生交付，置 `待确认` 交由维护者签收 |
| 阶段 C · 首版 `0.1.0` 外部发布 | 准备已验收；正式外部执行待授权 | 仓库内工程与发布准备已全部验收，此前正文重写已推送双端，本次功能历史整理与中央快照协调另待签收及切换授权；中央文档站已按兄弟项目快照机制上线（`docs-snapshots` 预发布快照非正式 Release）；尚未执行正式 `v0.1.0` 打标、正式 GitHub Release 公开与产物上传、远端 `v0.1.0` 指南锚点核验或 CI 正式签名接入，等待维护者明确授权。若沿用冻结候选 ZIP，`v0.1.0` 标签候选基线为已实测 `--verify-source` `214/214` 且三套原生输入 `258/259/259` 的台账未变提交 `b53d79ac46b55125106fa846d404ceab5358e47e` |
| 远期 | 待讨论 | 代码插件与 Mod、复杂任务编排、3D 世界。首版只记接入位置，不创建实现或空壳 |

仓库治理沿用 Step 1 的三层门禁。[返工提醒](../../tools/REWORK_GUARD.md)供各阶段的开发 Agent 使用，已用同一组计数规则验证六种客户端的事件样例和通用命令行。它不改变玩法验收条件。

## 首版跨平台验收

Linux、Windows 11、macOS 与 Android APK 使用同一份沙盒内容，各自运行实际导出产物。记录系统、设备、渲染路径、屏幕和输入方式。可交互的软件渲染可用于功能验收，不能据此推断硬件性能。虚拟机、模拟器与物理设备分别记录，Android 必须完成真机签收。

- [x] 用桌面输入和移动端默认虚拟控件分别完成移动、交互、菜单选择与战斗。手机能同时移动和按动作键，菜单操作不触发场景动作。交付沙盒保持横屏优先，另用同源临时自动旋转构建验证默认组件在真机横竖屏、缩放及刘海和系统手势安全区下可读可操作，分别记录构建摘要与结果。（批 P3c 与批 P3 整体已正式验收；Linux 实体手柄与 macOS 实体音频/Apple Silicon 维持公开硬件待验边界）
- [x] 切换地图后存档、重启、读档，核对房间、队伍和任务进度。（桌面三端与物理 ARM64 Android 三进程冷杀重启均已验证；批 P3c 与批 P3 整体已正式验收）
- [x] 移动或战斗时切到后台再返回。按游戏规则恢复，角色不会自行移动，战斗结果只结算一次。（桌面三端、Android 模拟器及物理 ARM64 Android 均已验证；批 P3c 与批 P3 整体已正式验收）

## 等到对应阶段再决定

- **Step 3（已由 [ADR-0005](../adr/ADR-0005-step3-domain-save-and-pack-decisions.md) 与 [ADR-0006](../adr/ADR-0006-plugin-compat-and-step3b-services.md) 拍板）** 已完成 Godot 4.8 候选插件兼容性实测（`godot-dialogue-manager`、`phantom-camera`），确立 JSON 存档信封/迁移/防损与目录+ZIP 玩家包判据，以及零内嵌第三方源码的 Step 3C 轻量可选适配方向。
- **Step 4** 依照 [ADR-0008](../adr/ADR-0008-step4-exploration-and-combat-boundaries.md) 分为 4A、4B、4C。探索与战斗独立，伤害公式和结算策略在 L3 选择。4B 音乐快照归属见 [ADR-0010](../adr/ADR-0010-step4b-bgm-snapshot-ownership.md)。
- **Step 5（已由 [ADR-0011](../adr/ADR-0011-step5-integration-authoring-and-packs.md) 拍板）** 拆分为 5A～5E 五步；沙盒开源像素图集、音频与字体严格置于 `samples/sandbox/assets/` 且单文件 `< 2 MiB`，在 Step 5C 引入前逐项登记台账并保留原始完整许可文本。

## 使用者文档

Step 3 起随公开接口积累 Markdown，Step 4 补可运行示例，Step 5E 在 `docs-site/` 用 VitePress 直接复用 `docs/guide/` 唯一正文源发布中英双语产品文档站，涵盖快速开始与首个可探索房间、游戏开发、内容创作、玩家内容包与公开 API 速查。教程应让新用户不读内核设计就能制作第一个房间。工程决定继续在 `docs/` 维护，文档站按需链接。

Node.js、pnpm 与前端依赖仅用于独立文档站 `docs-site/`。站点单独构建和部署，前端依赖与构建产物不进入插件包、普通游戏开发环境或三层门禁。文档站相关错误通过独立验证流程报告，不影响引擎运行。
