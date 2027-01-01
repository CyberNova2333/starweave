# Starweave · 星织 独立产品文档站

本目录用于独立构建和预览 Starweave · 星织 的中英双语 VitePress 产品文档站，通过 `srcDir: '../docs/guide'` 直接复用仓库唯一正文源 [`../docs/guide/`](../docs/guide/index.md)（中文）与 [`../docs/guide/en/`](../docs/guide/en/index.md)（English），不复制 Markdown 正文，也不使用符号链接。

> Node.js、pnpm 与 `node_modules/` 仅限本目录文档站使用，绝不进入 Godot 插件包 `addons/starweave/`、引擎日常开发或仓库三层门禁。

## 本地开发与校验命令

在仓库根目录执行（需 Node.js 22+ 与 pnpm 12.6+）：

```bash
# 安装锁定依赖
pnpm --dir docs-site install --frozen-lockfile

# 本地热重载预览
pnpm --dir docs-site run docs:dev

# 完整双语页面 1:1 对称性、站内路由、锚点与跨文档相对链接校验
pnpm --dir docs-site run docs:check-links -- --require-bilingual

# 构建静态站点（根路径与中央站子路径均支持；构建末尾同步核验双语页面 1:1 对称）
pnpm --dir docs-site run docs:build
pnpm --dir docs-site run docs:build --base /starweave/

# 预览对应构建结果（不带 --base 预览根路径；带 --base /starweave/ 预览子路径）
pnpm --dir docs-site run docs:preview
pnpm --dir docs-site run docs:preview --base /starweave/
```

预览时，正文修改会热更新。VitePress 1.6.4 的开发服务器可能提示 `/@localSearchIndex`，修改标题或正文后如需核对新搜索结果，请重启 `docs:dev`。生产构建会重新生成索引。重新构建后也要重启 `docs:preview`，避免它继续使用旧的静态文件列表。

## 发布前置门禁与中央站上线条件

目标地址为 `https://docs.cbnv.me/starweave/`。

### 双语完整性发布门禁

[文档工作流](../.github/workflows/docs-pages.yml)由两个按序执行的 Job 组成，共享同一 `github.sha` 提交：

1. **只读前置校验 `verify`**：在完整仓库检出中运行 `node docs-site/tools/check-links.mjs --require-bilingual`（仅需 `permissions: { contents: read }`，无须安装前端依赖），校验中英文 15+15 页面 1:1 对称、无孤立页、无符号链接、全部站内路由与兼容锚点（含 `#pack-workbench`、`#first-room` 等）以及指向 `addons/`、`samples/`、`docs/architecture/`、`LICENSES/` 等仓库文件的跨文档相对链接。
2. **中央快照构建与发布 `snapshot`**：通过 `needs: verify` 与 `needs.verify.result == 'success'` 强依赖前置检查；同时 `docs-site/.vitepress/config.mts` 的 `buildEnd()` 也会在静态构建阶段独立复核中英文页面 1:1 完整对称，即使在导出文档子集内单独运行 `docs:build` 亦会 Fail-Closed 拦截缺页。

### 正式上线前的外部条件（需维护者确认与授权）

当前仅完成了本仓双语构建、失败反例与仓外隔离副本中央站快照预检，**尚未在真实中央仓库登记，也未公开上线**。中央站上线是首版 GitHub Release 公开后的独立事项，不阻塞首版发布或后续 `0.2.0` 架构设计讨论。首次实际推送 `main` 前只完成第 1 步只读确认，第 2–7 步均在首版 Release 公开后按顺序独立执行：

1. **首次实际推送 `main` 之前**，以只读方式确认 `DOCS_SNAPSHOT_ENABLED` 的状态，确保首次推送不会因该变量已开启而意外触发正式快照发布。若届时无法确认变量状态，暂停任何可能触发意外发布的推送并报告，不擅自修改外部配置。
2. 在中央仓 `CyberNova2333/cybernova-docs` 的 `manifests/projects.json` 中正式登记来源 `CyberNova2333/starweave`（slug `starweave`）。
3. 将本仓 [`.github/workflows/docs-pages.yml`](../.github/workflows/docs-pages.yml) 中 `build-snapshot.yml@<40位SHA>` 更新为已审查且包含上述来源登记的提交 SHA。
4. 按授权在本仓配置中央站通知凭据（GitHub App `DOCS_DISPATCH_APP_CLIENT_ID` / `DOCS_DISPATCH_APP_PRIVATE_KEY` 或 `DOCS_DISPATCH_TOKEN`）。
5. 在 `main` 分支手动运行工作流并勾选 `skip_deploy: true`，完成正式登记后的真实远端只构建预检；仓外模拟或隔离验证不能代替此步骤。
6. 远端预检通过并取得正式上线授权后，将仓库变量 `DOCS_SNAPSHOT_ENABLED` 设为 `true`。**仅设置变量不会自动产生一次工作流运行**，因此还须显式触发一次 `skip_deploy: false` 的正式快照发布，并等待部署完成。
7. 核验实际公开页面、双语切换、搜索、链接与锚点。

## 许可与隔离

- [原创指南正文](../docs/guide/index.md)（含 [英文版](../docs/guide/en/index.md)）另可按 [CC BY-SA 4.0](../LICENSES/CC-BY-SA-4.0.txt) 发布。代码示例、软件、主题、项目标识和第三方材料各自沿用原许可。
- 保留 `.gdignore`，避免 Godot 导入站点资源或在 `public/` 生成随站点分发的导入记录。
- 本目录内自托管的 `IBM Plex Sans`、`JetBrains Mono` 字体（SIL OFL 1.1）、`Anime.js 4.5.0` ESM（MIT）与原创 `public/favicon.svg` 均已登记于根目录 [`ASSETS_LICENSES.md`](../ASSETS_LICENSES.md) 与 [`THIRD_PARTY_NOTICES.md`](../THIRD_PARTY_NOTICES.md)。
