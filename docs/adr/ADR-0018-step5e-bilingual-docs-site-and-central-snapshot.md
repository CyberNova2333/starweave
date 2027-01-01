# ADR-0018 · Step 5E 双语产品文档站单源架构、共享主题边界、中央快照发布与两批验收

2026-12-29（2026-12-30 批 5E-1、批 5E-2 及 Step 5E 整体正式验收） · 已采纳（批 5E-1 与批 5E-2 均已验收） · 维护者 CyberNova

> **生效范围**：本条细化并落实 [ADR-0004](ADR-0004-native-modules-and-extension-boundaries.md) 与 [ADR-0011](ADR-0011-step5-integration-authoring-and-packs.md) 第 6 项关于独立 VitePress 产品文档站的约定，正式确立 `docs/guide/` 单源直连、共享视觉主题许可隔离、中央快照发布（`https://docs.cbnv.me/starweave/`）、`GOV-005` / `SEC-004` 最小治理调整与 `5E-1 → 5E-2` 两批验收边界。引擎插件包 `addons/starweave/`（L0–L4）、官方沙盒 `samples/sandbox/` 与三层门禁工具链（Python 3.10+ + Godot 4.8）保持零 Node.js / pnpm 依赖且逻辑零改动。

## 背景

Step 0 至 Step 5D 已全部正式验收。既有 7 份简体中文指南分散在 `docs/guide/`（共 1,713 行），尚无独立构建与发布的双语产品文档站，且 `docs/guide/player-packs.md` 同时承载玩家、游戏作者与内容创作者三类受众，篇幅较长。维护者确认复用既有兄弟仓库的 CyberNova 共享 VitePress 视觉主题、接入统一中央文档站 `https://docs.cbnv.me/starweave/`、首版交付全量中英双语产品指南，并拆分为 `5E-1 → 5E-2` 两个独立验收小步。

## 决定与代价

1. **单源零复制与越界链接构建期改写（零符号链接）。**
   - `docs-site/.vitepress/config.mts` 通过 `srcDir: '../docs/guide'` 直接以 `docs/guide/`（简体中文 `root`）与 `docs/guide/en/`（English `/en/`）为唯一正文源，严禁在 `docs-site/` 复制第二份正文或创建符号链接（遵守 `SEC-004`）。
   - `docs/guide/index.md`（及 `docs/guide/en/index.md`）直接作为站点首页（`layout: home`），在 GitHub / IDE 浏览与 VitePress 站点中均可自然阅读。
   - `docs/guide/player-packs.md` 按受众拆分为 `packs/install-and-play.md`、`packs/game-integration.md`、`packs/workbench-guide.md`、`packs/walkthrough.md` 四篇短页，原 `player-packs.md` 保留为总览与角色分流页，并显式保留 `#pack-workbench` 兼容锚点，避免破坏既有工程文档引用。
   - 对正文中指向 `docs/guide/` 之外（如 `docs/architecture/`、`docs/adr/`、`addons/`、`samples/`）的相对链接，本地保留原相对路径以兼容 IDE 与 GitHub 浏览；VitePress 构建期通过轻量 Markdown-it 钩子将其改写为 `https://github.com/CyberNova2333/starweave/blob/main/<rel>`，同时保持 `ignoreDeadLinks: false` 严查站内断链，并配套 `docs-site/tools/check-links.mjs` 独立核验路由与中英对称性。

2. **复用 CyberNova 共享视觉主题并严格隔离至 `docs-site/`。**
   - 对齐兄弟仓库的 `vitepress@1.6.4`、`vue@3.5.44`、`pnpm@12.6.0` 技术栈，移植共享主题（`Layout.vue` 质感/简约阅读模式切换与撤销提示、`style.css`、`toggle.ts` 昼夜开关、`motion.ts` + 自托管 `Anime.js 4.5.0` ESM、`i18n.ts` 双语自动导流）。
   - 清理旧项目专属前缀（统一改用通用 `docs-*` / `cbnv-*` 命名，遵守 `AGENTS.md` 通用命名红线），剔除本项目无需求的重型组件与冗余产物（不搬运 `ApiExplorer.vue`、`DiagramFrame.vue`、`anime.umd.min.js` 及单语 `repo-guide` 特判）；`i18n.ts` 在未启用 `en` 语言分区前自动静默，防止 5E-1 阶段英文浏览器跳转 404。
   - 在 `docs-site/public/favicon.svg` 附带一枚原创极简矢量图标（遵循 `href: '/favicon.svg'` 以便中央构建自动改写子路径）。
   - 维护者于 2026-12-29 授权原创指南正文另按 CC BY-SA 4.0 发布，代码示例、主题、标识及第三方资产各自沿用原许可。范围见[许可清单](../../ASSETS_LICENSES.md)。
   - **合规与台账边界**：`docs-site/.vitepress/theme/vendor/animejs/`（MIT，含原 `LICENSE.md`）登记至 `ASSETS_LICENSES.md` 第三分区（标注 `[附加条款：不适用（遵循原上游许可证）]`）；自托管字体 `IBM Plex Sans`、`JetBrains Mono`（SIL OFL 1.1，含两份完整 OFL 文本）与原创 `docs-site/public/favicon.svg` 登记至 `ASSETS_LICENSES.md` 第四分区并同步 `THIRD_PARTY_NOTICES.md`。`addons/starweave/` 继续保持零第三方代码、零第三方资产与零前端依赖。

3. **接入中央文档站 `https://docs.cbnv.me/starweave/` 与最小治理规则调整。**
   - `.github/workflows/docs-pages.yml` 对齐仓库标准模板，采用两段式串联：先由只读前置 Job `verify` 在同提交（`ref: ${{ github.sha }}`）完整仓库检出中运行 `node docs-site/tools/check-links.mjs --require-bilingual` 核验双语页面 1:1 对称、站内锚点与跨仓相对链接，通过后（`needs: verify`）再调用固定 40 位 commit SHA 的 `CyberNova2333/cybernova-docs/.github/workflows/build-snapshot.yml` 发布不可变快照；同时 `docs-site/.vitepress/config.mts` 的 `buildEnd()` 在构建期同步复核双语对称性。当前中央站固定版本未登记本项目，自动发布保持关闭，允许在主分支手动预检。完成登记、更新固定 SHA 和配置通知凭据后，按[站点说明](../../docs-site/README.md)预检并启用自动发布。
   - **对 `GOV-005`（`tools/checks/repo_governance.py`）的最小定向放行**：所有工作流顶层仍强制 `permissions: { contents: read }`；**仅当同时满足**「文件为 `.github/workflows/docs-pages.yml`」「无 `steps`（纯复用工作流调用 Job）」「`uses` 固定 40 位 SHA 指向 `CyberNova2333/cybernova-docs/.github/workflows/build-snapshot.yml`」「Job 权限仅含 `contents: write`（其余键仅允许 `read`/`none`）」四项条件时，允许该单个 Job 声明 `contents: write`；其余任意工作流、步骤型 Job 或其他写权限继续严格硬阻断，并补齐正反例单元测试。
   - **对 `SEC-004`（`tools/checks/security_hygiene.py`）与 `.gitignore` 的最小加固**：将 `node_modules/`、`.vitepress/dist/`、`.vitepress/cache/` 同时纳入 `.gitignore` 与 `SEC-004` 禁入目录前缀，阻止前端依赖与构建产物通过 `git add -f` 进入仓库，同时不影响三层门禁在纯 Python + Godot 环境下运行。

4. **两批独立验收（5E-1 → 5E-2）。**
   - **批 5E-1**：落地 ADR-0018、`docs-site/` 底座与共享主题、原创 `favicon.svg`、许可台账、`GOV-005`/`SEC-004`/`.gitignore`/`docs-pages.yml`/`.github/repo-standard.json`，拆分 `player-packs.md` 为 4 篇短页并补齐 `sandbox-tour.md`、`default-ui-and-input.md`、`extension-reference.md`、`faq.md` 与首页 `index.md`（共 15 篇中文正文）；通过本地根目录与 `--base /starweave/` 双构建、站内链接校验、真实桌面/移动无头浏览器渲染与交互实测、全量三层门禁与聚焦独立复审后停下验收。
   - **批 5E-2（已验收 · Step 5E 与 Step 5 整体收口）**：交付 `docs/guide/en/` 下全部 15 篇 1:1 英文正文，启用 `locales.en` 与双语自动导流/切换/英文全文搜索，并将双语完整性与站内链接检查接入文档发布前置调用链，通过双语对称性校验、真浏览器双语实测、中央站隔离快照预检、全量三层门禁与独立复审后正式收口 Step 5E 及整体 Step 5。

## 对既有决定的影响

| 记录 | 关系说明 |
| --- | --- |
| [ADR-0002](ADR-0002-day0-guardrails-and-tier2-headless-verification.md) | 保持三层门禁仅依赖 Python 3.10+ 与 Godot 4.8；对 `GOV-005` 仅增加中央文档站固定 SHA 复用调用的最小定向放行，对 `SEC-004` 增补前端缓存目录拦截 |
| [ADR-0004](ADR-0004-native-modules-and-extension-boundaries.md) / [ADR-0011](ADR-0011-step5-integration-authoring-and-packs.md) | 严格落实文档站单源复用与工具链物理隔离，保持插件包零第三方依赖与 L0–L4 运行期代码零改动 |
