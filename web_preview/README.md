# Starweave 网页试玩预览

本目录保存网页试玩的共享主题展示片段（`site/landing.html`、`site/sources.html`）、显示偏好脚本（`site/preview.js`）、桥接样式（`bridge.css`）与 OFL 中文子集（`fonts/`）。构建与验收工具位于 `tools/build_web_preview.py` 和 `tools/verify_web_preview.py`，决策与边界见 [ADR-0020](../docs/adr/ADR-0020-brand-identity-and-web-preview-boundaries.md)。

网页试玩公开目标是：

- 试玩首页（面向玩家）：`https://starweave.cbnv.me/`
- 直接进入游戏：`https://starweave.cbnv.me/game/`
- 对应源码与许可页（独立子页）：`https://starweave.cbnv.me/sources/`
- 明文许可目录：`https://starweave.cbnv.me/licenses/`

展示外壳直接复用 `docs-site/.vitepress/theme/style.css` 的设计变量与 `@font-face`（IBM Plex Sans / JetBrains Mono）、`toggle.ts` 的昼夜开关模板以及品牌 Logo，与文档站及其他项目保持一致的蓝白网格浅色 / 深色主题。玩家首页只保留标题、简介、开始试玩 / 阅读文档入口、三步操作指引与页脚许可入口，**不展示提交哈希、构建状态或哈希清单直链**；完整来源提交、源码 ZIP、构建状态标签与 `preview-release.json` 入口放在独立的 `sources/` 页。外壳 CSP 为 `default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data:; font-src 'self'; object-src 'none'; base-uri 'none'; form-action 'none'`，不加载任何外部脚本、字体或统计服务。

它不同于 `docs-site/`（VitePress 产品文档）与中央文档站（`https://docs.cbnv.me/starweave/`），也不替代 GitHub Release 中的原生沙盒下载。

## 本地构建（不需要 Node、fontTools 或 Playwright）

前置条件：

- Python 3.10+ 标准库；
- Godot `4.8.stable` Standard；
- 官方导出模板目录（通常为 `~/.local/share/godot/export_templates/4.8.stable/`）中存在 `web_nothreads_release.zip`。官方只把 Web 模板放在全平台 `.tpz` 内，需先按官方发行哈希核验后提取该文件；`Godot_v4.8-stable_web_editor.zip` 是网页版编辑器，不能用于导出游戏。

构建命令：

```bash
python3 tools/build_web_preview.py --out-dir dist/web-preview
```

- 默认输出在根目录 `/dist/web-preview/`（已被 `.gitignore` 与 `SEC-004` 隔离），不写入或覆盖任何候选插件包和冻结原生发行文件。
- 构建器在系统临时目录调用 `build_release_package(..., allow_prerelease=True)` 生成临时插件包，再复制 `samples/sandbox/`；不会修改 `addons/`、`samples/`、`project.godot` 或 `/dist/` 其他文件。临时包包含当前最新的根级注入台账，仅供网页预览使用，不是也不替换 `0.1.0` 正式冻结候选包。
- 沙盒内置离线许可页的「项目与源码」分页沿用原有硬编码 `v0.1.0` 标签说明文案；由于阶段 C 标签尚未创建，实际网页构建来源以预览站 `sources/` 子页与 `licenses/README.txt` 记录的完整提交哈希和源码归档链接为准（玩家首页 `index.html` 不显示这些信息）。
- 本地未提交改动会被记录在 `preview-release.json` 的 `source_dirty: true` 与 `sources/` 子页状态标签中，不冒充干净提交构建。CI 传 `--require-clean-source` 强制工作区干净。
- 外壳文档按钮默认指向 `https://github.com/CyberNova2333/starweave/tree/main/docs/guide`（中央文档站 `https://docs.cbnv.me/starweave/` 上线并验证后切换为该地址），可用 `--docs-url <HTTPS URL>` 指定；拒绝非 HTTPS、带凭据、查询串或片段的地址。
- 构建期间会完成：ETC2/ASTC 配置、单线程无扩展 Web 预设、Godot `FontFile.has_char()` 全字符覆盖检查、PCK 编辑器/原生扩展隔离和离线许可检查、字体 OFL 哈希与来源核对、全文件 SHA-256 清单。
- 只有暂存产物全部检查通过后才会替换既有输出目录；没有本工具 `preview-release.json` 标记的非空目录、损坏标记目录和符号链接目录都会被拒绝覆盖。

## 浏览器验收（独立环境安装 Playwright）

验收脚本不把 Playwright 引入项目依赖。可在隔离虚拟环境或官方 Playwright 容器中安装固定版本客户端。若本机 Playwright 浏览器缓存修订号与客户端默认版本不同，可另传 `--browser-executable <本机 Chromium 可执行文件>`（CI 不传，使用容器内匹配的固定浏览器）：

```bash
python3 -m pip install playwright==1.57.0
python3 tools/verify_web_preview.py \
  --site-dir dist/web-preview \
  --expected-commit "$(git rev-parse HEAD)" \
  --engine chromium \
  --report /tmp/web-preview-report.json \
  --screenshots-dir /tmp/web-preview-screenshots
```

注意：若本地构建时工作区包含未提交修改，上面硬编码的 `HEAD` 与清单中的 `source_commit` 相同（清单同时记录 `source_dirty=true`）；本地模式核对提交号与文件哈希，但不强制 `source_dirty=false`。公网模式额外强制 `source_dirty=false`。

验收脚本会启动只监听 `127.0.0.1` 的本地 HTTP 服务，明确以 `application/wasm` 提供 `.wasm`，不发送 COOP/COEP 头，并检查：

- 试玩首页品牌 Logo 尺寸与相对链接、许可文件与 `sources/` 子页可访问、严格 CSP 下无内联脚本/样式、IBM Plex Sans 生效、玩家首页不含提交哈希与构建状态；昼夜开关点击切换、`localStorage` 重载保持与状态恢复；`sources/` 子页展示实际来源提交；
- 键盘进入游戏、移动、暂停菜单、保存，以及 IndexedDB 中 `slot_1` JSON 记录真实存在；
- 整页重载后存档字节哈希不变，随后通过标题菜单读档进入房间，再通过暂停菜单回存：核对新主档时间戳更新、第一次主档成为 `.bak` 备份，且回存位置与第一次保存位置一致（能拦住误点新开局或方向键失效）；
- 离线许可视图与标题、房间画面均有显著差异，并且 `ArrowRight` 翻页会改变正文；页面异常、console error、失败请求（导航取消除外）和 HTTP 4xx/5xx 均为零；
- `844×390` 触控上下文使用真实 `touchscreen.tap` 完成开始游戏和虚拟 `C` 键打开菜单；
- 截图保存到报告目录，便于人工复核中文、布局和画面变化。Chromium 无头模式使用 SwiftShader WebGL 验证功能，不据此给出性能结论。

## GitHub Actions 与双开关发布

工作流 `.github/workflows/web_preview.yml` **只响应 `workflow_dispatch`**，没有 `push` 或 `pull_request` 触发器。四个 Job 依次为：

1. `build`：下载并双哈希校验 Godot；按固定哈希缓存/提取单线程 Web 模板；从当前源码构建并自检静态站；上传 `web-preview-pages` 和 `web-preview-expectations` 两个 artifact。
2. `verify`：下载同一 `web-preview-pages` 产物，在固定镜像摘要的 Playwright 容器内执行上述本地浏览器验收，始终上传报告与截图。
3. `deploy`：只有在 `verify` 成功、手动 `deploy=true`、分支为 `main` 且仓库变量 `WEB_PREVIEW_ENABLED=true` 时执行；`GOV-005` 要求 `if` 严格为这六个固定条件与 `build`/`verify` 成功的纯 `&&` 合取，拒绝 `always()`/`cancelled()` 或 `||` 绕过。仅该 Job 获 `pages: write` 与 `id-token: write`。
4. `verify_public`：下载构建期 `preview-release.json` 作为期望清单，核对线上清单逐字节相同、线上每个文件的大小与 SHA-256 相同，再在 `https://starweave.cbnv.me/` 做公网浏览器复玩。只有这一步通过，工作流整体才算通过。

先跑只构建预检（不部署）：

```bash
gh workflow run web_preview.yml --repo CyberNova2333/starweave --ref main -f deploy=false
```

## 首次外部上线顺序（仅限已获维护者明确授权时执行）

以下步骤会修改外部配置或公开发布网页；普通推送 `main` 不会执行它们。

1. 以下为首次 Pages 上线时的历史步骤记录；当前中央文档站已按 [ADR-0021](../docs/adr/ADR-0021-central-docs-snapshot-and-commit-body-standard.md) 启用来源快照自动发布（不再使用 `DOCS_SNAPSHOT_ENABLED` 变量），网页预览自身的 `WEB_PREVIEW_ENABLED` 与手动 `deploy=true` 双开关保持不变。
2. 确认域名 DNS：CNAME `starweave.cbnv.me` 指向 `cybernova2333.github.io`（可用 `dig +short CNAME starweave.cbnv.me` 核对）。
3. 启用 GitHub Actions 驱动的 Pages 并登记自定义域名（初次强制 HTTPS 保持关闭，等证书签发）：

   ```bash
   gh api -X POST repos/CyberNova2333/starweave/pages -f build_type=workflow
   gh api -X PUT repos/CyberNova2333/starweave/pages -f cname=starweave.cbnv.me
   ```

   若仓库已存在 Pages 配置，第 3 步第一个 POST 返回已存在错误时，先只读 `GET .../pages` 核对 `build_type` 与 `cname`，用 PUT 更新差异，不盲目重建。
4. 只读轮询 `gh api repos/CyberNova2333/starweave/pages`，直到 `https_certificate.state` 为 `approved` 且证书域名包含 `starweave.cbnv.me`，再开启强制 HTTPS：

   ```bash
   gh api -X PUT repos/CyberNova2333/starweave/pages -F https_enforced=true
   ```

5. 设置预览变量并显式触发正式部署（设置变量本身不会触发运行）：

   ```bash
   gh variable set WEB_PREVIEW_ENABLED --repo CyberNova2333/starweave --body true
   gh workflow run web_preview.yml --repo CyberNova2333/starweave --ref main -f deploy=true
   ```

6. 等待工作流四个 Job 全部成功，并在本地独立运行 `verify_web_preview.py --base-url https://starweave.cbnv.me/` 对照下载的 `web-preview-expectations` 复核。公网验证通过后再把预览链接回填到 `meta.json`、README 和产品指南首页。

## 回滚与故障处理

- `build` 或本地 `verify` 失败时不会进入 `deploy`；截图和 JSON 报告作为失败证据保留。
- `deploy` 成功但 `verify_public` 失败时工作流保持失败状态，不会自动修改标签或删除仓库。不要宣称上线验收成功。
- 若要回退到上一份已验证版本，优先使用 GitHub Actions 的原运行重跑能力：找到上一次全绿且输入 `deploy=true` 的运行 ID，执行 `gh run rerun <RUN_ID>`。重跑沿用该运行的原始提交与原始输入，会重建该提交并重新经过 `verify → deploy → verify_public`，比手工复制文件更可追溯。需要关闭后续部署时可把 `WEB_PREVIEW_ENABLED` 改为非 `true`，但正在运行或重跑的工作流仍受 `if` 条件判断。

## 许可说明

- 展示片段、`bridge.css` 与 `preview.js` 为项目第一方源码，适用 AGPL-3.0-only 及附加条款；共享样式 `style.css` 与昼夜开关模板 `toggle.ts` 在构建时原样提取本地片段，不加载任何第三方脚本、远程字体或统计服务。
- 网页图标、首页标识和游戏启动图均来自[折叠织带母版](../brand/README.md)（`A-07`）。游戏内中文字体子集在 `web_preview/fonts/`（`A-08`，SIL OFL 1.1）。完整 `OFL.txt` 随 PCK 与 `/licenses/OFL.txt` 双份提供。
- 外壳自托管拉丁字体 IBM Plex Sans 与 JetBrains Mono（`A-04`、`A-05`，SIL OFL 1.1）从 `docs-site/.vitepress/theme/fonts/` 原样复制到 `/fonts/`（不进入 PCK），对应完整 OFL 文本复制到 `/licenses/` 并在 `/sources/` 与 `/licenses/` 链接。
- 网页 `/licenses/` 提供项目许可与台账、Kenney CC0、字体 OFL、Godot MIT 正文与源码提交链接；当前 Web 运行时内嵌第三方组件的完整版权与许可证正文由游戏内「许可与声明 → Godot与第三方」按实际运行时的 `Engine` API 离线提供。
