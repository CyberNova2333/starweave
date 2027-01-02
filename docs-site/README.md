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

### 当前接入方式与自动发布边界（[ADR-0021](../docs/adr/ADR-0021-central-docs-snapshot-and-commit-body-standard.md)）

中央站地址为 `https://docs.cbnv.me/starweave/`。按维护者决定，接入机制与 Weftale、PageHaven、PPSSPW 保持一致，不再使用 `DOCS_SNAPSHOT_ENABLED` 变量门槛，也不等待首版 GitHub Release 公开：

1. **中央白名单登记**：已在中央仓 `CyberNova2333/cybernova-docs` 的 `manifests/projects.json` 登记公开来源 `CyberNova2333/starweave`（slug `starweave`，同时登记已公开网页体验 `https://starweave.cbnv.me/`）。中央登记提交为 `87a462a08aa20d9dbf607699dc602de9f9b8b3c7`（中央 `Check publication tooling` CI run `53112512660` 通过；该次 push 的中央聚合 run `53112512500` 因当时来源尚无初始快照按中央规则报 `missing initial published snapshot` 安全失败，`deploy` 跳过，既有 Pages 未受影响，待首个来源快照发布后恢复）。
2. **固定中央工作流 SHA**：本仓 `docs-pages.yml` 调用 `build-snapshot.yml@15a938ff53ff93c24fa3370d059dd94966388318`。该版本保留品牌换版记录，并将本次功能历史整理后的切换限定在已发布来源与完整等价主线之间，详见 ADR-0021。首次接入时，在品牌改写前的单独提交 `9ee2ef6b3162be2f0fe930264fa40d3d61dd9432` 更新固定 SHA 且保留旧变量门槛普通推送（该 push 的 run `53113773972` 中 `verify` 通过、`snapshot` 跳过，确认无误发）。
3. **真实远端只构建预检（已通过）**：在 `main` 手动触发并传 `skip_deploy: true`，run `53113850050` 已完成全部成功（`verify` 与快照 `build` 为 success，`publish` 与 `notify` 跳过，未上传快照、未创建 Release）。
4. **自动快照与专用 App 通知**：预检通过后，`snapshot` 条件改为 `needs.verify.result == 'success' && github.ref == 'refs/heads/main'`。符合 `push.paths` 的 `main` 推送或手动 `skip_deploy=false` 会自动构建并发布来源快照；手动 `skip_deploy=true` 仅预检。Secrets 仅传 `DOCS_DISPATCH_APP_CLIENT_ID` 与 `DOCS_DISPATCH_APP_PRIVATE_KEY`（专用 GitHub App，仅安装于中央仓、仅 `Actions: write`；两者均已在维护者本机终端写入本仓 Secrets，Agent 只用 `gh secret list` 只读确认名称存在），不再传 `DOCS_DISPATCH_TOKEN`。
5. **快照与正式 Release 区分**：发布步骤用本仓自己的 `GITHUB_TOKEN` 在本仓创建/更新预发布 Release `docs-snapshots`，上传内容寻址 ZIP 并维护机器指针；**它不是 `v0.1.0` 正式标签或正式 `0.1.0` GitHub Release**。正式 `v0.1.0` 打标与 Release 公开仍需维护者另行明确授权。
6. **通知恢复入口与验收**：正常情况下 `notify` 用 App 短期令牌触发中央 `deploy-pages.yml` 并等待线上回执；若通知未接通或超时，可按中央 README 官方恢复入口对中央 `deploy-pages.yml` 执行 `workflow_dispatch`（`source=starweave`、`source_commit=<40位SHA>`）恢复，或在修好 Secrets 后重跑失败的通知 Job（无需重建快照）。最终上线以线上 `https://docs.cbnv.me/starweave/` 与 `/en/` 可访问、双语切换与链接实测及线上回执为准（实际 run 与线上结果见交付记录）。

## 许可与隔离

- [原创指南正文](../docs/guide/index.md)（含 [英文版](../docs/guide/en/index.md)）另可按 [CC BY-SA 4.0](../LICENSES/CC-BY-SA-4.0.txt) 发布。代码示例、软件、主题、项目标识和第三方材料各自沿用原许可。
- 保留 `.gdignore`，避免 Godot 导入站点资源或在 `public/` 生成随站点分发的导入记录。
- 本目录内自托管的 `IBM Plex Sans`、`JetBrains Mono` 字体（SIL OFL 1.1）、`Anime.js 4.5.0` ESM（MIT）与原创 `public/favicon.svg` 均已登记于根目录 [`ASSETS_LICENSES.md`](../ASSETS_LICENSES.md) 与 [`THIRD_PARTY_NOTICES.md`](../THIRD_PARTY_NOTICES.md)。
