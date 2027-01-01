# Starweave · 星织 人员署名、AI 工具、代码与资产许可综合清单

**标准文件名：** `ASSETS_LICENSES.md`  
**配套模板版本：** v1.6.7-r4  
**项目名称：** `Starweave · 星织`  
**开发、维护或联合推出主体：** `CyberNova`  
**上游仓库地址：** `https://github.com/CyberNova2333/starweave`  
**所对应的仓库版本及发行物：** Starweave `0.1.0` 发布准备基线与后续品牌/网页预览补充（含 Step 0 至 Step 5、首版发布前批 P1 独立 Rust 混编验证样例、批 P2 候选插件包、批 P3a/P3b 四端导出验证、批 P3c 沙盒离线许可查看与随附材料、ADR-0001 至 ADR-0020 决策文档及 `brand/` 原创品牌母版；中央文档站与 `0.1.0` 外部正式 Release 发布待后续独立授权）。

**记录覆盖范围及尚未核实部分：** 根目录许可与元数据、协作和架构文档、仓库治理工具、CI、Godot 插件包（L0–L4）、测试、`samples/sandbox/assets/` 下的 CC0 示例媒体资产与原创沙盒图标、`samples/rust_extensions/` 独立 Rust 混编验证样例，以及 `docs-site/` 独立文档站主题自托管字体、动效脚本、品牌派生图标，以及 `brand/` 原创品牌母版与 `web_preview/fonts/` 的网页预览 CJK 字体子集。核心插件包 `addons/starweave/` 当前未内嵌任何第三方插件代码或第三方资产；`samples/sandbox/assets/` 与 `docs-site/` 中的第三方组件及独立资产均已在本清单第三、四分区和 `THIRD_PARTY_NOTICES.md` 逐项登记，并通过 `LIC-004` 对账；`samples/rust_extensions/` 的 `godot`（`gdext` `=0.5.6`，MPL-2.0）仅作为独立样例构建期依赖经 Cargo 解析，不随仓库内嵌源码或编译产物分发；导出沙盒二进制产物另包含 Godot 4.8 官方运行模板及其第三方组件，具体版权与完整许可正文随导出产物应用内「许可与声明」只读视图及随附 `LICENSES/GODOT_RUNTIME_AND_THIRD_PARTY.txt` 提供。

**清单最后更新日期：** `2027-01-01`

**配套附加条款：** [中文完整文本](./LICENSE-ADDITIONAL_TERMS-zh-CN.md)；[英文参考译文](./LICENSE-ADDITIONAL_TERMS-en.md)；[工程实施指南](./IMPLEMENTATION-GUIDE.zh-en.md)

> **填写状态：本清单记录仓库材料、Git 历史与原始许可文本所能核实的事实。** 四个分区的排列与配套附加条款 v1.6.7-r4 第 3.2、7.1 款一致；本清单如实记录已核实范围与当前未引入范围，不扩大或缩减任何上游有效许可证授予的权利，也不以列名方式向第三方材料追加限制。

**法律效力与载体说明**

1. 本清单记录事实及授权依据，不由登记、标签、Git 字段或 `meta.json` 自行产生版权、转让、代表权限或同意；真实声明的效力与覆盖范围依附加条款第 1.2、1.7—1.9 款判断。
2. 下游可依第 3.7 款改用其他合规载体，无须沿用本文件格式或工作流。与实际采用材料有关、依法或依有效许可应保留的版权、许可、免责、`NOTICE` 和合理署名，仍须按该依据保留；原许可要求完整文本或特定位置、方式的，链接和摘要不能代替。纯工具记录、一般致谢和审计字段的边界见第 3.5—3.6 款。
3. 历史或上游的 `AUTHORS`、`NOTICE`、`COPYING`、`LICENSE`、`LICENSE.TXT`、`THIRD_PARTY.md`、`THIRD_PARTY_NOTICES.md`、`UPSTREAM.md` 及 `LICENSES/` 等可继续保留并在此索引；不因采用本清单删除应保留内容，也不机械重复抄写。部分采用、未知名单及原许可边界依第三条、第七条处理。

工程实践参考见 `IMPLEMENTATION-GUIDE.zh-en.md`（非规范性指南，不增设许可条件）。

**状态标签说明**

| 中文标签 | 英文等效标签 | 记录对象及效力边界 |
| --- | --- | --- |
| `[附加条款：已明确同意]` | `[Additional terms: Express agreement recorded]` | 记录可核实的实际权利人或其有效授权代表就特定材料、条款及版本作出的明确同意。须分别核实附加要求和第 9.5—9.6 款附加许可的覆盖范围；同意其中一项不自动证明同意另一项。 |
| `[附加条款：未发表意见]` | `[Additional terms: No recorded position]` | 本项目现有记录尚无该主体对相关材料适用相应条款的可核实明确意见。不表示拒绝、曾被单独征询、放弃权利或在其他场合从未表达意见；原有效许可、既有附加条款或例外仍依实际内容适用。 |
| `[附加条款：不适用（遵循原上游许可证）]` | `[Additional terms: Not applicable (original upstream license governs)]` | 用于第三分区的原上游及第三方材料，说明列名不使其纳入本项目新增附加要求，也不代表其权利人授予本项目第 9.5 款豁免。适用的原许可及组合义务仍须履行。 |

状态按主体、材料和版本分别记录，同一主体可以对应不同状态。AI 工具及技术账户本身不使用上述同意状态；经这些账户提交的材料，另行关联真实主体及授权记录。

## 一、本项目人类作者与贡献者 (Project Human Authors & Contributors)

依据当前可核实的 Git 历史、仓库权利记录与 `meta.json`，分别记录本项目维护者、原作者与贡献者的真实角色。`Author`、`Committer`、`Co-authored-by` 与版权持有人并不当然相同。

### 1.1 主体、角色与贡献记录

| 记录编号 | 姓名、笔名或组织名称及真实角色 | Git 或平台账户关联 | 实际贡献及材料范围 | 提交、PR 或其他事实依据 | 附加条款意见状态及授权记录编号 |
| --- | --- | --- | --- | --- | --- |
| `P-01` | CyberNova（项目作者、维护者、版权持有人、许可人；Git 角色：Author, Committer） | `https://github.com/CyberNova2333` / `295488275+CyberNova2333@users.noreply.github.com` | 本仓库全部原创架构设计、文档、后续引擎源码与治理脚本（自初始提交 `d098007` 起至当前版本） | 本仓库 Git 提交历史及根目录 `meta.json` | `[附加条款：已明确同意]`（见 `AUTH-01`） |

### 1.2 授权事实与范围索引

下表严格分别记录“附加要求的覆盖范围”与“第 9.5—9.6 款附加许可的覆盖范围”；同意其中一项不自动推定同意另一项，且任何声明均仅及于声明人享有合法权限的材料范围。

| 授权记录编号及关联主体 | 实际声明主体与代表权限依据 | 材料、提交及版本范围 | 附加要求的覆盖范围 | 第 9.5—9.6 款附加许可的覆盖范围 | 声明、有效许可或证明依据 |
| --- | --- | --- | --- | --- | --- |
| `AUTH-01`；`P-01` | CyberNova（本人，对其原创受版权保护材料享有完整版权与许可权限） | 本仓库由 CyberNova 原创并标明适用 AGPLv3 与本附加条款的全部文档、脚本与后续引擎源码（自 `d098007` 及后续由本人提交并标明适用的版本） | 已明确同意适用 `LICENSE-ADDITIONAL_TERMS-zh-CN.md` **v1.6.7-r4** 全部附加要求（AGPLv3 第 7(b)/(c)/(d) 条） | 已明确授权适用 `LICENSE-ADDITIONAL_TERMS-zh-CN.md` **v1.6.7-r4** 第 9.5—9.6 款有条件的附加许可豁免（仅限于本人享有权利的原创部分，不代第三人授予） | 仓库根目录 `meta.json`（`additionalTermsConsent.CyberNova = true`）及仓库公开发布记录 |

**原创产品指南的单独授权（2026-12-29）**　经维护者 CyberNova 明确授权，`docs/guide/` 中由其享有授权权利的原创指南正文另可按 [CC BY-SA 4.0（署名—相同方式共享 4.0 国际）](LICENSES/CC-BY-SA-4.0.txt) 发布。署名请保留 CyberNova、作品名「Starweave · 星织产品指南」、[原文来源](https://github.com/CyberNova2333/starweave/tree/main/docs/guide)与许可，并标明修改。代码示例、引擎和主题源码、项目标识、字体及其他第三方材料各自沿用原许可。本项不改变上表的授权范围。

### 1.3 应保留的项目材料声明

| 对应材料或主体编号 | 应保留的具体版权、许可或合理署名内容及依据 | 实际承载文件或界面 | 适用范围与允许的调整方式 |
| --- | --- | --- | --- |
| `P-01` | GNU AGPLv3 完整原文、附加条款 v1.6.7-r4、合理署名与项目来源声明（依据 AGPLv3 第 4–7 条及附加条款第三条） | `LICENSE`、`LICENSE-ADDITIONAL_TERMS-zh-CN.md`、`LICENSE-ADDITIONAL_TERMS-en.md`、`ASSETS_LICENSES.md` 及后续第一方源文件许可头 | 适用于本项目第一方 AGPLv3 适用材料；下游可依附加条款第 3.7 款改用等效合规载体 |

## 二、AI Agent 与自动化辅助工具 (AI Agents & Automated Assistants)

本分区记录工程中实际使用的 AI、自动化工具和相关技术账户。依据附加条款第 1.4、1.8 款，本分区不将工具、模型或机器人账户视为独立的版权许可授权主体，也不对工具本身赋予附加条款同意状态。

| 工具记录编号及工具类别或名称 | 技术账户、机器人或环境标识 | 经核实的使用、控制或提交上下文 | 辅助范围及相关提交或材料 | 实际主体或组件记录关联 | 核实情况与必要说明 |
| --- | --- | --- | --- | --- | --- |
| `T-01`；Antigravity / Gemini（AI 编程辅助工具） | 未使用独立提交账户（由人类维护者审阅并签发提交） | 在人类维护者（`P-01` CyberNova）指令、审阅与拍板下参与工程辅助 | Step 0 架构蓝图文档起草、仓库迁移与模板占位替换；Step 1 Day 0 仓库规范、三层门禁检查脚本、本地 Hooks 与最小无头测试骨架起草与实测；Step 2 原型与护栏加固；Step 3A ADR-0005、L0 `SaveStorageContract`、L1 领域模块（内容包、世界状态、任务执行器、JSON 存档迁移）及 10 轮对抗复审修复 | `P-01`（工具本身非版权许可授权主体） | 工具本身不标注附加条款同意状态；权属与许可依附加条款第 1.4、1.8 款按实际人类权利人及有效许可判断 |
| `T-02` · OpenAI Codex（AI 编程辅助工具） | 未使用独立提交账户 | 由维护者 `P-01` 指导和确认设计取舍 | 架构复盘、ADR-0004、活文档与双语说明，Step 2 入口与候选清单重整、架构检查、通用命名与回归测试，以及「双方织星」B 方案「折叠织带」的矢量重绘、派生与验证 | `P-01` | 本地实现、验证与独立只读复审，验收由维护者决定 |
| `T-03` · Kimi（AI 编程辅助工具） | 未使用独立提交账户（由维护者审阅、授权并提交） | 由维护者 `P-01` 指定任务、确认视觉候选与外部部署范围 | 「双方织星」原始几何构图与派生脚本说明，以及本轮网页预览构建与浏览器验收工具协作 | `P-01` | 工具本身非版权许可授权主体，不标注附加条款同意状态；权属与许可依实际人类权利人与有效许可判断 |

## 三、上游基线、依赖与第三方代码组件（含原始作者与贡献者） (Upstream Baselines, Dependencies & Third-Party Code Components)

本分区登记实际引入、分叉、拣选、快照化、内嵌、打包或作为依赖使用的软件材料，并记录其来源与原有声明。

> **当前状态：** 核心插件包 `addons/starweave/` 未引入任何第三方代码组件或第三方 Godot `addons/` 插件；仅在独立构建的文档站目录 `docs-site/` 中静态内嵌了 MIT 许可的 `Anime.js 4.5.0` ESM 动效脚本（严格不进入插件包或引擎运行期）。另：`samples/rust_extensions/` 独立混编验证样例在构建期经 `Cargo.lock` 依赖 MPL-2.0 许可的 `godot`（`gdext` `=0.5.6`）及其上游传递依赖，本仓库未内嵌其源码或编译产物，详见 `THIRD_PARTY_NOTICES.md` 第三节。

### 3.1 代码组件与原始作者主清单

| 组件编号及名称 | 类型与实际引入方式 | 仓库位置、发行物位置或调用关系 | 上游来源及所采用版本、提交或归档标识 | 原始作者、版权持有人及相关贡献署名出处 | 实际核实范围与备注 |
| --- | --- | --- | --- | --- | --- |
| `C-01` · Anime.js 4.5.0 | 第三方内嵌脚本（原样静态复制，仅用于 `docs-site/` 文档站动效） | `docs-site/.vitepress/theme/vendor/animejs/anime.esm.min.js`（由 `docs-site/.vitepress/theme/Layout.vue` 按需动态加载；绝不进入 `addons/starweave/`） | `https://github.com/juliangarnier/anime`（v4.5.0） | Julian Garnier（`Copyright (c) 2025 Julian Garnier`，见同目录 `LICENSE.md`） | 已核实仓内随附完整 MIT 许可原文与未修改 ESM 脚本文件；仅限文档站使用 |

### 3.2 原始许可、本地修改与组合边界

| 组件编号 | 原始部分的有效许可证及完整文本位置 | 本地新增或修改部分及其有效授权 | 构建、链接或交互方式与适用边界 | 原始材料的附加条款状态 |
| --- | --- | --- | --- | --- |
| `C-01` | MIT License（`docs-site/.vitepress/theme/vendor/animejs/LICENSE.md`） | 无本地源码修改（原样静态内嵌） | 仅随 `docs-site/` 静态文档站打包分发，不链接或进入 Godot 引擎插件包；与 `AGPL-3.0-only` 兼容 | `[附加条款：不适用（遵循原上游许可证）]` |

### 3.3 需保留的许可、NOTICE 与版权声明索引

| 组件编号 | 声明类别及原始出处 | 实际随附或提供位置 | 原许可要求保留的内容和适用范围 | 载体安排说明 |
| --- | --- | --- | --- | --- |
| `C-01` | MIT 版权声明与完整许可正文 | `docs-site/.vitepress/theme/vendor/animejs/LICENSE.md` | 随源码及静态文档站分发保留原版权声明与 MIT 许可全文 | 同目录完整保留 `LICENSE.md` 并在 `THIRD_PARTY_NOTICES.md` 建立索引 |

## 四、独立美术、字体与项目标识资产 (Independent Artwork, Fonts & Project Identifier Assets)

登记能够独立识别并依法另行许可的美术图形、Logo、图标、字体、音频及其他相应资产。具体依附加条款第 7.6—7.8 款及第八条判断。

> **当前状态：** 在 `samples/sandbox/assets/` 引入了 7 份体积均 `< 50 KiB` 的 Kenney CC0 1.0 开源像素与复古音频示例资产；沙盒保留原极简矢量应用图标 `A-06`；正式品牌母版 `brand/` 与文档站品牌派生图标为 `A-07`；网页预览使用开源 Noto Sans CJK SC 的受限字符子集 `A-08`（SIL OFL 1.1）；核心插件包 `addons/starweave/` 零第三方资产。

### 4.1 资产、来源与许可清单

| 资产编号、名称及类别 | 实际文件、来源与所采用版本 | 作者、版权持有人及可核实依据 | 实际有效许可证或具体授权及完整文本位置 | 是否为项目标识、随包方式及替换情况 | 适用范围、修改与尚待核实事项 |
| --- | --- | --- | --- | --- | --- |
| `A-01` · Kenney 1-Bit Pack 像素图集（美术） | `samples/sandbox/assets/sprites/kenney_1bit_colored_transparent.png`（原名 `colored_transparent_packed.png`，来源 Kenney `1-Bit Pack 1.1` / `kenney.nl`，镜像 `ETdoFresh/kenney.nl`） | Kenney（`www.kenney.nl`），见随包 `License.txt` | Creative Commons Zero（CC0 1.0 Universal），原许可文本见 `samples/sandbox/assets/LICENSES/KENNEY_1BIT_PACK_CC0.txt` | 非项目标识；仅随 `samples/sandbox/` 示例沙盒提供，不进入插件包，可随时替换 | 仅用于沙盒示例像素场景与界面展示；原文件内容未修改；遵循原 CC0 许可，不附加额外限制 |
| `A-02` · Kenney Music Jingles 8-Bit 音乐（音频） | `samples/sandbox/assets/audio/bgm_village.ogg`（原 `jingles_NES00.ogg`）、`samples/sandbox/assets/audio/bgm_cavern.ogg`（原 `jingles_NES05.ogg`）、`samples/sandbox/assets/audio/bgm_battle.ogg`（原 `jingles_NES13.ogg`）；来源 Kenney `Music Jingles` / `kenney.nl` | Kenney Vleugels（`www.kenney.nl`），见随包 `License.txt` | Creative Commons Zero（CC0 1.0 Universal），原许可文本见 `samples/sandbox/assets/LICENSES/KENNEY_MUSIC_JINGLES_CC0.txt` | 非项目标识；仅随 `samples/sandbox/` 提供，不进入插件包，可随时替换 | 仅用于沙盒村庄/洞穴/战斗音频演示；仅重命名便于语义引用，音频字节未修改；遵循原 CC0 许可 |
| `A-03` · Kenney Digital Audio 8-Bit 音效（音频） | `samples/sandbox/assets/audio/sfx_confirm.ogg`（原 `pepSound3.ogg`）、`samples/sandbox/assets/audio/sfx_interact.ogg`（原 `highUp.ogg`）、`samples/sandbox/assets/audio/sfx_hit.ogg`（原 `lowDown.ogg`）；来源 Kenney `Digital Audio` / `kenney.nl` | Kenney Vleugels（`www.kenney.nl`），见随包 `License.txt` | Creative Commons Zero（CC0 1.0 Universal），原许可文本见 `samples/sandbox/assets/LICENSES/KENNEY_DIGITAL_AUDIO_CC0.txt` | 非项目标识；仅随 `samples/sandbox/` 提供，不进入插件包，可随时替换 | 仅用于沙盒确认/交互/受击短音效演示；仅重命名，音频字节未修改；遵循原 CC0 许可 |
| `A-04` · IBM Plex Sans（文档站与预览站自托管字体） | `docs-site/.vitepress/theme/fonts/ibm-plex-sans-latin-400.woff2`、`docs-site/.vitepress/theme/fonts/ibm-plex-sans-latin-500.woff2`、`docs-site/.vitepress/theme/fonts/ibm-plex-sans-latin-600.woff2`、`docs-site/.vitepress/theme/fonts/ibm-plex-sans-latin-700.woff2`；来源 IBM Plex Sans | IBM Corp.（见同目录 `LICENSE-ibm-plex-sans.txt`） | SIL Open Font License 1.1（`docs-site/.vitepress/theme/fonts/LICENSE-ibm-plex-sans.txt`） | 非项目标识；随 `docs-site/` 与网页预览展示页面静态分发，不进入插件包或原生沙盒，可自由替换 | 用于文档站与网页预览展示页面正文排版；未修改字形；遵循原 SIL OFL 1.1 许可 |
| `A-05` · JetBrains Mono（文档站与预览站自托管字体） | `docs-site/.vitepress/theme/fonts/jetbrains-mono-latin-500-normal.woff2`；来源 JetBrains Mono | The JetBrains Mono Project Authors（见同目录 `LICENSE-jetbrains-mono.txt`） | SIL Open Font License 1.1（`docs-site/.vitepress/theme/fonts/LICENSE-jetbrains-mono.txt`） | 非项目标识；随 `docs-site/` 与网页预览展示页面静态分发，不进入插件包或原生沙盒，可自由替换 | 用于文档站与网页预览展示页面代码与哈希排版；未修改字形；遵循原 SIL OFL 1.1 许可 |
| `A-06` · Starweave 原极简沙盒矢量图标（应用图标） | `samples/sandbox/assets/icon.svg`；本项目原创矢量图形 | CyberNova | GNU AGPL-3.0-only（`LICENSE`，适用附加条款第五、八条） | 示例沙盒默认应用图标；不进入插件包，可独立替换或更名 | 仅用于示例沙盒应用图标及冻结原生构建输入，不随本次品牌调整改动 |
| `A-07` · Starweave「双方织星」品牌标识（Logo 母版与派生图标） | `brand/logo.svg`、`brand/logo.png`、`docs-site/public/favicon.svg`、`docs-site/public/brand/logo.png`、`docs-site/public/brand/icon-32.png`、`docs-site/public/brand/icon-180.png`；按 `brand/README.md` 同源生成 | CyberNova（辅助记录见第二分区 `T-02`、`T-03`） | GNU AGPL-3.0-only（`LICENSE`，适用附加条款第五、八条） | 正式项目品牌标识；用于 README、文档站与网页预览，不进入核心插件包或冻结原生沙盒，可依法替换或更名 | 透明矢量母版与 PNG 派生均为第一方原创几何图形，无外部图形引用；各路径派生关系由 `tests/tools/test_brand_assets.py` 核验 |
| `A-08` · Noto Sans CJK SC 网页预览字体子集（字体衍生） | `web_preview/fonts/cjk_regular.otf`；完整来源、OFL 与哈希记录见 `web_preview/fonts/OFL.txt` 和 `web_preview/fonts/README.md` | 原字体版权持有人及贡献者（字体元数据载明 `© 2014-2021 Adobe`，源包另列 Google 版权声明） | SIL Open Font License 1.1（`web_preview/fonts/OFL.txt`） | 非项目标识；仅注入网页预览隔离工程并在网页许可目录提供 OFL，不进入核心插件包或冻结原生沙盒 | 由原字体内提取源码与随附许可所需字符的修改版本（Modified Version）；主字体族名称改为 `Starweave Preview Sans`，不使用原族名称作为派生主名，完整许可随附 |

### 4.2 字体与其他资产的专门条件记录

| 资产编号 | 实际保留的版权、许可及署名资料 | 保留字体名称或其他专门条件 | 本地修改及其许可要求 | 实际提供或展示方式 |
| --- | --- | --- | --- | --- |
| `A-01`～`A-03` | 随 `samples/sandbox/assets/LICENSES/` 保留上游 3 份完整原始 `License.txt` 文本并在 `THIRD_PARTY_NOTICES.md` 建立索引 | 无强制署名或保留名称条件（CC0 1.0）；本仓库仍自愿注明原作者 Kenney | 无实质性修改（仅复制并按用途命名） | 仅在 `samples/sandbox/` 沙盒中使用，与 `addons/starweave/` 物理隔离 |
| `A-04` | `Copyright 2019 IBM Corp. All rights reserved. IBMPlexSans-Italic[wdth,wght].ttf: Copyright 2019 IBM Corp. All rights reserved.`；全文见 `docs-site/.vitepress/theme/fonts/LICENSE-ibm-plex-sans.txt` | 未声明保留字体名称（无 RFN）；不得单独售卖字体文件本身，衍生字体须续用 SIL OFL 1.1 | 无本地字形修改（原样自托管 WOFF2） | 文档站字体目录与网页预览 `licenses/` 完整保留 `LICENSE-ibm-plex-sans.txt`，仅用于展示页面 |
| `A-05` | `Copyright 2020 The JetBrains Mono Project Authors (https://github.com/JetBrains/JetBrainsMono) JetBrainsMono-Italic[wght].ttf: Copyright 2020 The JetBrains Mono Project Authors (https://github.com/JetBrains/JetBrainsMono)`；全文见 `docs-site/.vitepress/theme/fonts/LICENSE-jetbrains-mono.txt` | 未声明保留字体名称（无 RFN）；不得单独售卖字体文件本身，衍生字体须续用 SIL OFL 1.1 | 无本地字形修改（原样自托管 WOFF2） | 文档站字体目录与网页预览 `licenses/` 完整保留 `LICENSE-jetbrains-mono.txt`，仅用于展示页面 |
| `A-06` | 原创 SVG 图形，遵循项目基础许可 `AGPL-3.0-only` 与附加条款第五、八条 | 非注册商标，下游可自由替换或更名 | 本项目原创文件 | 置于 `samples/sandbox/assets/icon.svg`，仅作为示例沙盒应用图标 |
| `A-07` | 原创 SVG 母版与同源 PNG 派生，遵循 `AGPL-3.0-only` 与附加条款第五、八条 | 非注册商标，下游可依法替换或更名 | 维护者选定 B 方案「折叠织带」 | 母版置于 `brand/`，文档站派生置于 `docs-site/public/` 与 `docs-site/public/brand/`，网页预览构建时复制母版 |
| `A-08` | 随字体在名称表保留原始版权声明与 OFL 说明，并在外部 `web_preview/fonts/OFL.txt` 提供完整 SIL OFL 1.1 正文、来源包版本及文件哈希 | 派生主字体族名改为 `Starweave Preview Sans`；不单独售卖字体文件本身；衍生字体继续按 SIL OFL 1.1 分发 | 使用 fontTools 4.68.0 做字符子集提取与主名称替换，不添加外来字形 | 源字体文件置于 `web_preview/fonts/cjk_regular.otf`（仅网页预览使用）；完整许可置于同目录 `OFL.txt` 并在网页 `/licenses/` 明文提供 |

### 4.3 项目标识与既有许可边界

本项目名称为 `Starweave · 星织`（插件目录标识 `starweave`）。正式品牌母版为 `brand/logo.svg`（`A-07`），原沙盒应用图标为 `A-06`。按真实权利记录项目名称、简称及 Logo 与默认图标，不因列名而声称已注册商标或具有法律未赋予的排他权；默认标识随附展示、更名与替换规则依附加条款第八条及第 7.8、9.3 款执行。

---

本文件的记录表和说明不构成对尚未核实事实的证明，也不要求下游采用相同格式。具体权利和义务依实际有效许可、相关授权及配套附加条款的适用范围确定。
