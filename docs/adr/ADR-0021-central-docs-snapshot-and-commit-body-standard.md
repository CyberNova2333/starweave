# ADR-0021 · 中央文档站按兄弟项目机制接入与提交正文规范

- **日期**：`2027-01-01`
- **状态**：已采纳（中央站接入方式与提交正文重写范围已由维护者明确确认；执行结果以正文记录与交付报告为准）
- **决策者**：CyberNova（项目作者与维护者）
- **关联文档**：`docs/adr/ADR-0018-step5e-bilingual-docs-site-and-central-snapshot.md`、`docs/adr/ADR-0019-prerelease-rust-interop-and-delivery-boundaries.md`、`docs/adr/ADR-0020-brand-identity-and-web-preview-boundaries.md`、`docs-site/README.md`、`AGENTS.md`、`docs/architecture/ROADMAP.md`

## 一、背景与维护者已确认方向

Step 5E 落地 `docs-site/` 与 `docs-pages.yml` 时，中央仓 `manifests/projects.json` 尚未登记 `starweave`，因此 ADR-0018 与当时 `docs-site/README.md` 采用了 `DOCS_SNAPSHOT_ENABLED` 变量门槛，并约定中央站上线等首版 GitHub Release 公开后再执行。阶段 C 发布准备也已按该门槛验收。

2027-01-01 维护者询问 Starweave 文档为何尚未接入中央文档站，并在选项中明确选择 **“参考其他项目的做法”**（即 Weftale、PageHaven、PPSSPW 当前运行的来源快照自动发布机制）；同时要求 **Commit Message 参考 Weftale 写清实际做了什么与原因/验证，不只写标题，并重写历史中的所有不合规提交**（此前已授权对提交历史整理与双端 force-push）。本 ADR 按“改方向先改文档”记录上述替代范围与执行顺序。

## 二、决定

### 1. 中央文档站采用兄弟项目现行来源快照机制（替代变量门槛与“首版 Release 后接入”顺序）

- 保留 ADR-0018 的 `docs/guide/` 单源、VitePress 隔离于 `docs-site/`、同提交只读 `verify` 前置门禁与 `GOV-005` 定向放行不变。
- `docs-pages.yml` 的 `snapshot` Job 条件改为 `needs.verify.result == 'success' && github.ref == 'refs/heads/main'`，不再检查 `vars.DOCS_SNAPSHOT_ENABLED`；`skip_publish` 保持 `${{ github.event_name == 'workflow_dispatch' && inputs.skip_deploy }}`。因此 `main` 上符合路径的推送或手动 `skip_deploy=false` 会自动发布来源快照，手动 `skip_deploy=true` 只做构建与校验。
- 当前固定调用 `build-snapshot.yml@15a938ff53ff93c24fa3370d059dd94966388318`。保留品牌换版的 `795a7fe` → `26e8c10` 记录。另为 `starweave` 登记从 `320c67288b1ca2d4510a8165eb5f84a3265b9ef2` 到完整等价主线 `a19dbca98377a5462bb112c2f41b6935c9b9bcb3` 的切换。每条记录仅接受对应目标或其后代，快照前进后继续校验普通祖先关系。后续升级须另行审查并更新 40 位 SHA。
- Secrets 只传专用 GitHub App 凭据 `DOCS_DISPATCH_APP_CLIENT_ID` 与 `DOCS_DISPATCH_APP_PRIVATE_KEY`（与其他项目一致），**不再传 `DOCS_DISPATCH_TOKEN`**，避免误回退到广权限个人令牌。专用 App 仅安装于 `CyberNova2333/cybernova-docs`、仅具 `Actions: write`、无 `Contents` 写权限。
- 私钥与 Client ID 由维护者本人在本机终端写入仓库 Secrets；Agent 不读取、不输出、不经 shell 传输本地 PEM 私钥内容。若来源 `notify` 运行时 Secrets 尚未配置，中央可复用工作流的 `publish` 仍用来源仓自己的 `GITHUB_TOKEN` 发布快照，而 `notify` 只给出未接通警告（不会伪造回执）。此时允许使用中央 `README.md` 明确规定的**手动触发恢复入口**（对中央 `deploy-pages.yml` 执行 `workflow_dispatch`，传 `source=starweave` 与 40 位来源提交 SHA）完成首次聚合上线，待维护者补齐 App Secrets 后恢复全自动通知与回执确认。
- 来源仓的 `docs-snapshots` 是**预发布机器快照 Release**，不是 `v0.1.0` 正式标签或正式 `0.1.0` GitHub Release；创建或更新它不代表首版正式发布已公开。正式 `v0.1.0` 打标、正式 Release 与产物上传、远端 `v0.1.0` 指南锚点核验、CI 正式签名接入仍需维护者另行明确授权；中央文档站上线同样不阻塞后续 `0.2.0` 架构讨论。
- 新公开来源引导期的既定现象：中央清单首次登记 `starweave` 而来源尚无已发布初始快照时，中央自动聚合按既有 `discovery.py` 规则以 `missing initial published snapshot for new public project: starweave` 安全失败，`deploy` 跳过、既有 Pages 不受影响（与历史项目登记先例一致）。来源首个快照发布后通过来源通知或手动 dispatch 重新触发中央聚合恢复成功，不修改检查器绕过该保护。

```mermaid
flowchart LR
    P["main 文档路径 push 或手动 dispatch<br/>（skip_deploy 控制是否发布）"] --> V["只读 verify<br/>双语 1:1 与站内链接"]
    V --> B["固定 SHA 调用中央 build-snapshot<br/>隔离构建 + pack + verify-only"]
    B --> Q{"skip_publish？"}
    Q -- "true（预检）" --> Stop["只校验不上传、不建 Release"]
    Q -- "false" --> Pub["用来源 GITHUB_TOKEN 发布/更新<br/>预发布 docs-snapshots（内容寻址 ZIP）"]
    Pub --> N{"App Secrets 是否已配？"}
    N -- "是" --> Auto["App 短期令牌触发中央 deploy-pages<br/>并等待线上回执"]
    N -- "否（过渡期）" --> Manual["官方允许的手动 workflow_dispatch<br/>恢复入口（如实报告通知未接通）"]
    Auto --> Live["中央校验 SHA-256 / main 祖先 / 单调前进<br/>静态组装并原子部署 Pages"]
    Manual --> Live
    Live --> Web["https://docs.cbnv.me/starweave/<br/>中英文页面与线上回执核验"]
```

### 2. 提交正文规范（对齐 Weftale）与本次历史正文重写边界

- 所有新提交采用 `type(scope): 中文描述` 标题（≤100 字符），并附简体中文正文，使用以下分段把“实际做了什么”写清楚：
  - `改了什么：`：具体模块、文件、类/函数或行为变化（不只写编号或文件名堆砌）；
  - `为什么：`：需求或架构依据（引用生效 ADR/约束或实际缺陷机制）；
  - `验证情况：`：真实运行过的命令与结果；若引用历史批次或拆分前源快照记录，必须显式标注来源与“非本条单独重跑”，不得把分支顶端测试结果冒充本中间快照结果；
  - `连带修复：` / `仍需人工确认：`：有则如实写，无则不硬凑。
- 尾注沿用真实协作记录；`Co-authored-by` 与 `Signed-off-by` 原样保留，不推测新增；禁止在正文或尾注写入本机绝对路径、私钥或令牌。正常执行 `pre-commit` 与 `commit-msg` 钩子和 SSH 签名，不使用 `--no-verify`。
- 本次经维护者明确授权重写的范围（客观判据）：原 `main` 上去除空行与 `Co-authored-by`/`Signed-off-by` 后正文为空的 **47** 个 title-only 提交，加上仅有 1–2 句无分段短正文的品牌/预览提交 `c9996113d2`、`5025f02c3d`、`ab810961af`、`e0603ffc8c` 共 **4** 个，合计 **51** 个 `reword`；其余已有实质正文的提交及新写的共享主题外壳提交保留原文（`pick`）。首 4 个提交 SHA 不变。
- 重放在隔离 detached worktree 中以真实 `git rebase -i` 执行，逐条验证：提交树 SHA、标题、作者身份与日期、Co-author 尾注全部不变，全部新提交 SSH 签名有效，全量三层门禁、Python 工具测试、`check_history.py` 与双语文档链接通过，并经独立只读复审。推送使用 `--force-with-lease` 到 GitHub 与 CNB 双端，本地保留 `backup/main-before-body-rewrite` 恢复分支。此后推送一律普通快进推送。

### 3. 标签基线在重写后的定位

此前正文重写只改 commit message，不改任何提交树。原 `c9996113d215b0c766c5e129e964c6afc8461bda`（台账注入未变）对应重写后的提交为 **`3b0a9336d2e5415f6a39784373e43f9a546de3f7`**，其 tree SHA 仍为 `fae659151e8a0f244ff777bd44c42b9e00a02aaf`。已在 `git archive` 导出的新提交快照上实测 `--verify-source` 对冻结候选 ZIP（SHA-256 `5a6293c00955011837667957fdf584e62a86406251dbc3c75a273aef56cfb6d5`）为 **214/214**，三套原生历史构建输入匹配为桌面 **258/260**、Android Release **259/260**、orient6 **259/260**。

后续功能历史整理保留前 15 笔提交，重排后与上述冻结候选同树的提交为 **`b53d79ac46b55125106fa846d404ceab5358e47e`**。若阶段 C 沿用冻结 ZIP，`v0.1.0` 标签只能指向该候选。等价主线与工作流协调提交均含更新后的许可台账。真实历史切换、打标和发布仍须分别授权。

## 三、已完成的执行事实与记录口径

- 中央仓登记提交：`87a462a08aa20d9dbf607699dc602de9f9b8b3c7`（`feat(manifest): 登记 Starweave 中央文档来源与沙盒网页体验`，SSH 签名 + DCO，普通快进推送至 `main`）；中央 `Check publication tooling` CI run `53112512660` 通过；本次 push 触发的中央 `Publish central documentation` run `53112512500` 按预期在发现阶段以 `missing initial published snapshot` 安全失败且未执行 `deploy`（既有线上站点未受影响）。
- 来源 `docs-pages.yml` 固定 SHA 更新至上述中央提交后（品牌改写前的 Step A 提交 `9ee2ef6b3162be2f0fe930264fa40d3d61dd9432`，普通推送双端，该 push 触发的 `53113773972` 中 `verify` 通过且 `snapshot` 正确跳过），`main` 手动 `skip_deploy=true` 真实远端预检 run `53113850050` **已完成并全部成功**（`verify` 与快照 `build` 均为 success，`publish` 与 `notify` 按预检语义 skipped，未创建 Release），预检通过后才推送启用自动发布的改动。
- 公网实际验收结果（来源快照 Release、中央聚合 run、线上中英文 URL 状态、App Secrets 是否已生效）以交付时的只读 API/浏览器实测为准如实报告，未完成的 Secrets 或自动通知不提前宣称已通。

## 四、对既有决定的影响

| 记录 | 关系说明 |
| --- | --- |
| [ADR-0018](ADR-0018-step5e-bilingual-docs-site-and-central-snapshot.md) | 替代 §决定 3 与 `docs-site/README.md` 中的 `DOCS_SNAPSHOT_ENABLED` 变量开关和“中央站等首版 Release 后再上线”顺序；保留单源、共享主题与许可隔离、只读 `verify` 前置、GOV-005 定向放行与中央 `build-snapshot.yml` 固定 40 位 SHA |
| [ADR-0019](ADR-0019-prerelease-rust-interop-and-delivery-boundaries.md) | 保留六份冻结原生发行原件、`0.1.0` 正式插件包与阶段 C 正式外部发布授权边界；明确来源 `docs-snapshots` 机器预发布快照不属于正式 `0.1.0` GitHub Release |
| [ADR-0020](ADR-0020-brand-identity-and-web-preview-boundaries.md) | 替代 §一.4、§五第 2 步与第 6 点中涉及中央站须等首版 Release 或 `DOCS_SNAPSHOT_ENABLED` 的约束；网页预览自身的 Pages 双开关、`GOV-005` 六条件合取与标签基线不变（基线 SHA 按本 ADR 第二节第 3 项 更新为重写后同树提交） |
| [ADR-0002](ADR-0002-day0-guardrails-and-tier2-headless-verification.md) | 保留三层门禁纯 Python + Godot 与离线钩子边界；历史正文重写经真实钩子与 `check_history.py` 审计，不弱化检查器 |
