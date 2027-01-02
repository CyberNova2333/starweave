# ADR-0020 · 品牌标识母版与网页预览流水线边界

- **日期**：`2027-01-01`
- **状态**：已采纳（方向与公开预览部署已获维护者明确授权；最终交付待维护者验收确认）
- **决策者**：CyberNova（项目作者与维护者）
- **关联文档**：`docs/architecture/ARCHITECTURE.md`、`docs/architecture/ROADMAP.md`、`docs/adr/ADR-0018-step5e-bilingual-docs-site-and-central-snapshot.md`、`docs/adr/ADR-0019-prerelease-rust-interop-and-delivery-boundaries.md`

## 一、背景与已确认选择

仓库已有原创矢量图标 `A-06`，仅同源用于文档站 `favicon.svg` 与沙盒应用图标，尚未形成独立品牌母版、README 顶部展示和完整派生说明。网页方面，`docs-site/` 是文档站，不是可在浏览器运行的游戏预览；个人主页 `meta.json` schema 没有项目 Logo 字段，当前个人主页前端也不读取 `demoUrl` 生成独立按钮，因此不能用自造字段冒充主页已接入。

维护者已确认：

1. 「双方织星」保留方框、菱框和四角星的构图，正式母版采用 **B 方案「折叠织带」**。蓝色方框与青色菱框交替穿插，下层织带用深一档的色块表示，中心为实心青色四角星。图形无描边，背景透明，不含文字和第三方图形。色值与派生方法见[母版说明](../../brand/README.md)。
2. 网页预览交付为品牌落地页加可玩沙盒，目标公开地址为 `https://starweave.cbnv.me/`，直接试玩入口为 `https://starweave.cbnv.me/game/`。维护者已配置 DNS，使其 CNAME 指向 `cybernova2333.github.io`。
3. 本轮允许完成实现、按功能提交、双端普通推送，以及启用 GitHub Pages、配置预览变量、执行首次公开部署和公网验收。最终交付结论仍按仓库约定交由维护者验收确认。
4. 阶段 C 的 `0.1.0` 标签、GitHub Release、CI 正式签名与 `0.2.0` 引擎代码施工仍不在本次授权内。中央文档站接入原约定为首版 Release 后独立事项，后由维护者改定为“参考其他项目的做法”立即接入，替代范围见 [ADR-0021](ADR-0021-central-docs-snapshot-and-commit-body-standard.md)。

## 二、品牌标识归属与派生边界

- `brand/` 是品牌唯一母版目录，放置可编辑 SVG 母版、由同一 SVG 渲染的 `512×512` RGBA PNG、生成/色彩/来源说明与 `.gdignore`。根目录 `.gdignore` 保证 Godot 不导入该目录、不生成 `.import` 记录，也不把它混入原生沙盒 PCK。
- `README.md` 与 `README.en.md` 顶部展示品牌 PNG；`docs-site/public/` 保存文档站实际使用的派生文件，导航 Logo、首页 Hero、favicon 与 Apple Touch 图标从同一母版派生。派生文件与母版的同源关系由自动化测试核验。
- 标识按 `AGPL-3.0-only` 与附加条款第五、八条提供，登记在 `ASSETS_LICENSES.md` 第四分区与 `THIRD_PARTY_NOTICES.md`；实际 AI 辅助工具登记在第二分区，不标注同意状态、不推定版权。
- **不改动已冻结原生交付**：`addons/`、`plugin.cfg`、`project.godot` 的 `config/icon`、`samples/sandbox/assets/icon.svg`、`tools/export_sandbox_release.py` 与六份冻结发行原件均保持不变。`plugin.cfg` 没有品牌图标字段，不为展示 Logo 向插件运行期或编辑器入口加代码。现有沙盒图标 `A-06` 保留为沙盒应用图标；新品牌标识单独登记。未来若要替换原生沙盒应用图标，另立小步评估，不混入本次交付。
- **根级台账注入与标签基线约束（实测确认）**：`build_release_package.py` 打包时会把根目录 `ASSETS_LICENSES.md` 和 `THIRD_PARTY_NOTICES.md` 注入插件 ZIP。为合规登记新品牌与字体而更新这两份根文件后，冻结 ZIP 文件本身及其 `.sha256` 不变，但**后续 main 工作树**对旧冻结 ZIP 运行 `--verify-source` 会在这 2 个注入条目上不同（其余 `212/214` 相同，`addons/` 内 `207` 个插件源码文件全部零差异）。因此后续阶段 C 的 `v0.1.0` 标签不能不加选择地落在已改注入台账的 `main` HEAD 上：若坚持沿用冻结候选 ZIP，标签必须落在注入台账未变的提交快照；功能历史整理后已实测 `b53d79ac46b55125106fa846d404ceab5358e47e`（品牌台账修改前、仅含 ADR-0020 与设计文档的提交；历史正文重写后与原 `c9996113d2` 同一 tree SHA）对该冻结 ZIP 通过 `214/214`，且其三套原生构建输入仍保持桌面 `258/260`、Android Release 与 `orient6` 各 `259/260`。若维护者未来希望标签包含后续台账/品牌文档并同时通过当前源码 `--verify-source`，则须另行授权重打候选包与受影响验收，不在本轮处理。

## 三、网页预览构建边界

网页预览是 L4 沙盒的一种独立导出与交付形式，不是新的 L0–L4 模块，也不改变 `GameRuntime` 职责上限。构建与验收拆为两个可独立运行的工具，均不进入 `tools/check_all.py`：

1. `tools/build_web_preview.py`（Python 3.10+ 标准库）：
   - 在系统临时目录复用 `build_release_package()` 从当前检出源码生成临时插件包（允许 `0.2.0-dev` 预发行标识），绝不覆盖 `/dist/` 中的冻结候选包；沙盒源码只做复制，不写回源目录。
   - 在一次性隔离工程中写入 Web 专用 `project.godot` 与 Web 预设：开启 `textures/vram_compression/import_etc2_astc=true`；设置 `variant/thread_support=false`、`variant/extensions_support=false`、关闭 PWA；将品牌 PNG 设为 `config/icon` 与 `application/boot_splash/image`；将预生成的 Noto Sans CJK SC 子集设为 `gui/theme/custom_font`。
   - 字体子集只服务网页预览，位于 `web_preview/fonts/`（带 `.gdignore` 父目录隔离）并显式暂存到隔离工程。字体按 SIL OFL 1.1 提供，采用不与原字体族混淆的派生名称，保留版权、来源版本、源文件与子集 SHA-256 及完整 OFL 正文。构建前用 Godot `FontFile.has_char()` 检查当前源码和随附许可正文的全部字符，缺字直接失败，不允许带着方框上线。
   - 导出文件名固定为 `index.html`（位于输出的 `game/` 内），单线程 Web 导出无需 COOP/COEP 响应头，兼容 GitHub Pages。产物不含编辑器目录/入口、原生扩展或 Android 专属模板声明，同时包含既有离线许可文件及字体 OFL。
   - 在临时目录组装完整静态站：复用 `docs-site` 共享主题（`style.css` 变量与 `@font-face`、`toggle.ts` 昼夜开关模板）与桥接样式/脚本的外壳，玩家首页 `index.html` 只放标题、简介、试玩/文档入口与三步入门，独立子页 `sources/index.html` 放完整来源提交、源码归档、`source_dirty` 状态标签与 `preview-release.json` 入口，另有 `game/` Web 导出、`brand/` 品牌资源、`fonts/` 外壳自托管字体及 `licenses/` 明文许可与完整 OFL。玩家首页不显示提交哈希、构建状态或清单直链；外壳 CSP 为 `default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data:; font-src 'self'; object-src 'none'; base-uri 'none'; form-action 'none'`，禁止内联样式属性、`<style>` 块和内联脚本。来源提交、`source_dirty`、插件/运行时版本、插件源码树摘要、字体与品牌摘要均写入清单，不写本机绝对路径。仅在完整暂存树自检通过后原子替换输出目录；非本工具生成的非空目录拒绝覆盖。
2. `tools/verify_web_preview.py`（浏览器验证环境才需要固定版本 Playwright）：
   - 本地模式先核对完整清单与逐文件哈希、PCK 隔离和必需文件，再启动仅监听 `127.0.0.1` 的静态服务器（正确提供 `application/wasm` MIME，不注入跨源隔离头），证明产物不依赖特殊响应头。
   - 公网模式读取构建期保存的期望清单，核对远端 `preview-release.json` 与期望清单一致，并逐项下载清单内文件核对字节数和 SHA-256，再核对实际来源提交。
   - 构建期由 Godot `FontFile.has_char()` 执行全字符覆盖检查；Chromium 桌面流程覆盖玩家首页 Logo 与链接、主页不含来源哈希/构建状态/清单直链、共享正文字体生效、昼夜开关切换与重载持久化、`sources/` 子页展示来源提交与清单链接、进入游戏（留存中文字形截图）、键盘开始新游戏、移动、暂停保存、IndexedDB 主档位置与 `.bak` 备份证明、整页重载后哈希保持、读档后回存位置一致性，以及离线许可视图与正文翻页；`844×390` 触控上下文用真实 `touchscreen.tap` 验证落地页进入、开始游戏与虚拟菜单键。全程收集页面异常、console error、失败请求与 HTTP 4xx/5xx，并保存截图证据。
   - 不启用 PWA/service worker，避免静态文件同名更新时出现旧缓存残留；不以软件渲染帧率推断硬件性能，也不把模拟触控写成物理手机签收。

## 四、CI、权限与失败边界

```mermaid
flowchart LR
    B["build\n临时插件包 + Web 导出\n生成落地页与预览清单"] --> V["verify\n下载同一 artifact\n本地桌面与触控浏览器验收"]
    V --> D["deploy\n仅手动 deploy=true 且\nWEB_PREVIEW_ENABLED=true\n放行 pages/id-token 写权限"]
    D --> P["verify_public\n下载期望清单\n核对公网全文件哈希与提交\n公网浏览器复验"]
    V -. "失败" .-> X["停止后续部署并上传报告"]
    D -. "失败" .-> X
    P -. "失败" .-> Y["工作流标红并保留证据\n不宣称上线成功\n可重部署上一已验证提交"]
```

- `.github/workflows/web_preview.yml` 只响应 `workflow_dispatch`，不响应 `push` 或 `pull_request`，所以推送代码不会自动更新公开预览站。默认 `deploy=false` 只构建和验收。`deploy=true` 还必须满足 `main` 分支和仓库变量 `WEB_PREVIEW_ENABLED == 'true'`。
- 工作流顶层固定 `permissions: { contents: read }` 与 `concurrency`，所有 `uses:` 固定完整 40 位 commit SHA，`actions/checkout` 均设 `persist-credentials: false`，每个 Job 有合规中文 `name` 和不少于 15 分钟的 `timeout-minutes`。
- `GOV-005` 仅对 `.github/workflows/web_preview.yml` 中唯一指定 `deploy` Job 放行最小 Pages 发布组合：`contents: read`、`pages: write`、`id-token: write`；其 `if` 条件必须是六个固定操作数严格以 `&&` 连接的合取（`workflow_dispatch`、`main`、`inputs.deploy`、`WEB_PREVIEW_ENABLED == 'true'`、`build` 与 `verify` 均成功），禁止 `always()`/`!cancelled()` 等状态函数、`||`、重复项和额外操作数。其他 Job、其他文件或其他写权限继续硬阻断。不引入 Secrets 或第三方部署服务。
- CI 下载官方 Godot `4.8.stable` Linux 二进制并核对 SHA-256 与 SHA-512；官方全平台 `.tpz` 模板包只在缓存未命中或缓存文件哈希不符时下载，核对固定 SHA-256 与 SHA-512 后仅提取 `templates/web_nothreads_release.zip`。每次使用模板前均复核单文件 SHA-256，再复制到隔离的标准模板目录。
- 预览验证容器固定镜像摘要与 Playwright 包版本，仅用于独立 `verify` / `verify_public` Job，不进入引擎、插件包或三层门禁。
- 本地 `verify` 不过则 `deploy` 不执行；部署后 `verify_public` 失败则工作流失败并保留截图与报告，不伪造“已上线”。回滚通过重新部署上一已验证提交的构建完成，不写自动清理其他 Pages 站点或回滚标签的脚本。

## 五、外部上线与元数据回填顺序

1. 代码在本地通过全量三层门禁、Python 工具测试、真实 Web 构建与 Chromium 本地验收、双语文档链接检查及受影响范围的独立只读复审。
2. 按功能拆为可读中文 Conventional Commits（正文分段规范见 ADR-0021）并推送到 GitHub 与 CNB；涉及中央自动快照机制变更前先只读核对当前 `docs-pages.yml` 触发条件（`DOCS_SNAPSHOT_ENABLED` 变量门槛已由 ADR-0021 替代），不跳过 hooks。
3. 通过 GitHub API 启用 `build_type: workflow` 的 Pages，登记自定义域名 `starweave.cbnv.me`；确认 DNS CNAME 已指向 `cybernova2333.github.io` 后等待 GitHub 证书状态为 `approved`，再开启 `https_enforced`。
4. 设置仓库变量 `WEB_PREVIEW_ENABLED=true`，手动运行 `web_preview.yml` 并传 `deploy=true`；等待 `build → verify → deploy → verify_public` 全链成功，并在本地独立复核 `https://starweave.cbnv.me/`、`/game/`、证书与构建清单。
5. 公网地址真实可访问后，才在双语 README、产品指南首页、`meta.json`、`.github/repo-standard.json` 回填预览链接，并修正早期“尚未真实 commit/push”的过时状态文字。随后重新提交、双端推送，并再执行一次正式工作流使线上版本对应最新提交。
6. 完成以上步骤后停在维护者验收节点。后续 `v0.1.0` 标签位置与 GitHub Release 公开仍需单独授权（中央文档站接入顺序已由 ADR-0021 改定）。若沿用冻结候选 ZIP，`v0.1.0` 标签应选择经隔离快照实测 `--verify-source` 为 `214/214` 的台账未变提交（功能历史整理后已验证 `b53d79ac46b55125106fa846d404ceab5358e47e`），不能直接把已更新两份注入台账的 `main` HEAD 当作无需重打包就能通过 214/214 的发布源。网页预览产物本身使用包含最新许可台账的临时包，仅作预览，不作为 `0.1.0` 正式插件发行包。

## 六、对既有决定的影响

| 记录 | 关系说明 |
| --- | --- |
| [ADR-0002](ADR-0002-day0-guardrails-and-tier2-headless-verification.md) | 保留 `gl_compatibility` 与三层门禁纯 Python + Godot 边界；Web 构建和浏览器验收独立运行 |
| [ADR-0018](ADR-0018-step5e-bilingual-docs-site-and-central-snapshot.md) | 保留 VitePress 文档站与中央快照边界；网页试玩是独立静态产物，不塞进文档站构建，也不改变 `docs-pages.yml` |
| [ADR-0019](ADR-0019-prerelease-rust-interop-and-delivery-boundaries.md) | 保留六份冻结发行原件、沙盒正式身份、`0.1.0` 插件包与阶段 C 外部发布授权边界；Web 预览使用自己的隔离工程配置 |
