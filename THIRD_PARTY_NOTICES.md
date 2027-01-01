# 第三方软件与独立资产许可声明索引（THIRD_PARTY_NOTICES）

本文件作为 Starweave · 星织 仓库的第三方许可快速索引，与根目录 [ASSETS_LICENSES.md](./ASSETS_LICENSES.md) 第三分区（第三方代码组件）及第四分区（独立美术、字体与项目标识资产）保持双向同步，并由 Tier 1 静态检查（`LIC-001` / `LIC-004`）自动对账。

> **法律与边界提示**：本文件仅作索引与声明汇总，不替代原上游有效许可证要求随包保留的完整文本、版权声明或 `NOTICE` 文件；任何引入本仓库的第三方原始代码组件均遵循其原上游许可证，**不适用**本项目新增的 AGPLv3 附加条款（见 [ASSETS_LICENSES.md](./ASSETS_LICENSES.md) 第三分区状态标签 `[附加条款：不适用（遵循原上游许可证）]`）。

---

## 一、第三方代码组件与 `addons/` 插件

| 组件名称 | 仓库路径 | 上游许可证 | 原始许可文本位置 | 附加条款适用状态 |
| :--- | :--- | :--- | :--- | :--- |
| Anime.js 4.5.0（仅文档站动效） | `docs-site/.vitepress/theme/vendor/animejs/anime.esm.min.js` | MIT License | `docs-site/.vitepress/theme/vendor/animejs/LICENSE.md` | `[附加条款：不适用（遵循原上游许可证）]` |

> 说明：核心插件包 `addons/starweave/` 保持零第三方代码与零第三方插件内嵌；上述 `Anime.js` 仅用于独立构建的 `docs-site/` 产品文档站，绝不进入插件包或游戏运行期。

---

## 二、独立美术、字体、音频与项目标识资产

| 资产名称 | 仓库路径 | 许可证 | 原始许可文本位置 | 关联台账分区 |
| :--- | :--- | :--- | :--- | :--- |
| Kenney 1-Bit Pack 1.1 像素图集 | `samples/sandbox/assets/sprites/kenney_1bit_colored_transparent.png` | CC0 1.0 Universal | `samples/sandbox/assets/LICENSES/KENNEY_1BIT_PACK_CC0.txt` | `ASSETS_LICENSES.md` 第四分区（`A-01`） |
| Kenney Music Jingles（8-Bit） | `samples/sandbox/assets/audio/bgm_village.ogg`、`samples/sandbox/assets/audio/bgm_cavern.ogg`、`samples/sandbox/assets/audio/bgm_battle.ogg` | CC0 1.0 Universal | `samples/sandbox/assets/LICENSES/KENNEY_MUSIC_JINGLES_CC0.txt` | `ASSETS_LICENSES.md` 第四分区（`A-02`） |
| Kenney Digital Audio（8-Bit SFX） | `samples/sandbox/assets/audio/sfx_confirm.ogg`、`samples/sandbox/assets/audio/sfx_interact.ogg`、`samples/sandbox/assets/audio/sfx_hit.ogg` | CC0 1.0 Universal | `samples/sandbox/assets/LICENSES/KENNEY_DIGITAL_AUDIO_CC0.txt` | `ASSETS_LICENSES.md` 第四分区（`A-03`） |
| IBM Plex Sans（文档站与预览站自托管字体） | `docs-site/.vitepress/theme/fonts/ibm-plex-sans-latin-400.woff2`、`500`、`600`、`700` | SIL OFL 1.1 | `docs-site/.vitepress/theme/fonts/LICENSE-ibm-plex-sans.txt` | `ASSETS_LICENSES.md` 第四分区（`A-04`） |
| JetBrains Mono（文档站与预览站自托管字体） | `docs-site/.vitepress/theme/fonts/jetbrains-mono-latin-500-normal.woff2` | SIL OFL 1.1 | `docs-site/.vitepress/theme/fonts/LICENSE-jetbrains-mono.txt` | `ASSETS_LICENSES.md` 第四分区（`A-05`） |
| Starweave 原极简沙盒图标 | `samples/sandbox/assets/icon.svg` | AGPL-3.0-only（原创标识） | `LICENSE`（适用附加条款第五、八条） | `ASSETS_LICENSES.md` 第四分区（`A-06`） |
| Starweave「双方织星」品牌标识（折叠织带） | `brand/logo.svg`、`brand/logo.png`、`docs-site/public/favicon.svg`、`docs-site/public/brand/logo.png`、`docs-site/public/brand/icon-32.png`、`docs-site/public/brand/icon-180.png` | AGPL-3.0-only（原创标识） | `LICENSE`（适用附加条款第五、八条）及 `brand/README.md` | `ASSETS_LICENSES.md` 第四分区（`A-07`） |
| Noto Sans CJK SC 网页预览子集（Starweave Preview Sans） | `web_preview/fonts/cjk_regular.otf` | SIL Open Font License 1.1 | `web_preview/fonts/OFL.txt` | `ASSETS_LICENSES.md` 第四分区（`A-08`） |

---

## 三、开发与验证运行时环境说明（未随仓库打包分发）

- **Godot Engine 4.8 Standard**（MIT License）：作为引擎宿主与无头验证运行时由开发者或 CI 独立安装，源码未内嵌于本仓库；由官方导出模板构建的原生沙盒二进制产物包含 Godot 运行时及其第三方组件，相应版权与完整许可正文随导出产物应用内「许可与声明」只读视图及随附 `LICENSES/GODOT_RUNTIME_AND_THIRD_PARTY.txt` 提供。网页试玩另行使用官方单线程 Web Release 模板（构建期下载并核验官方哈希，不内嵌于仓库），其 WebAssembly 运行时在页面内通过同一 Engine API 离线展示对应第三方正文，静态站 `/licenses/` 另提供项目许可、素材声明、OFL 与 Godot MIT 原文。
- **Python 3.10+ 标准库**（PSF License）：作为本地治理与检查脚本解释器由宿主环境提供，未内嵌任何第三方 Python 包。
- **Node.js / pnpm / VitePress / Vue**（MIT License）：仅作为 `docs-site/` 独立产品文档站的构建期开发依赖按 `docs-site/pnpm-lock.yaml` 安装使用，绝不进入 `addons/starweave/` 插件包、引擎开发环境或三层门禁。
- **Rust / Cargo / `godot`（`gdext` `=0.5.6`，MPL-2.0）**：仅作为独立混编验证样例 `samples/rust_extensions/` 的构建期工具链与依赖按 `samples/rust_extensions/Cargo.lock` 解析使用，源码与编译产物均不进入 `addons/starweave/` 插件包、普通游戏开发环境或日常三层门禁。
