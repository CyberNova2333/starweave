<p align="center">
  <img src="brand/logo.png" alt="Starweave · 星织，蓝色方框与青色菱框交织，中央是一颗四角星" width="96" />
</p>

<h1 align="center">Starweave · 星织</h1>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-AGPLv3-blue.svg" alt="License: AGPLv3" /></a>
  <a href="docs/architecture/ARCHITECTURE.md"><img src="https://img.shields.io/badge/Godot-4.8%20Standard-478cbf.svg" alt="Godot 4.8 Standard" /></a>
</p>

<p align="center">
  <strong>简体中文</strong> | <a href="README.en.md">English</a>
</p>

<p align="center">
  <a href="docs/guide/index.md">使用者指南</a> · <a href="docs/architecture/ARCHITECTURE.md">五层架构规范</a> · <a href="docs/architecture/ROADMAP.md">开发路线图</a> · <a href="#快速开始">快速开始</a>
</p>

Starweave · 星织是面向 **Godot 4.8 Standard** 的模块化 RPG 引擎底座，以标准 Godot 插件包 `addons/starweave/` 交付。第一种目标玩法是 Undertale / UTY 风格的 2D 像素探索与弹幕回合战斗。角色、物品、剧情与存档独立于地图的表现方式，为以后接入其他 2D 或 3D 玩法留出空间。

**开发状态**　Step 0 至 Step 5（含官方默认装配入口、第一方创作套件、中性可玩沙盒、可选默认 UI、玩家内容包全链路与原生工作台，以及中英双语独立 VitePress 产品文档站）及首版发布前 **批 P1 至批 P3 全部仓库内工程工作**（含双扩展点 Rust / GDExtension 真实混编验证与纯脚本回退、首版 `0.1.0` 确定性候选插件发布包与图形编辑器交付、四端原生导出基线与完整玩法闭环，以及 [批 P3c · 物理真机签收、随附许可核对与发布准备收口](docs/architecture/ROADMAP.md)——完成正式发行身份、离线许可视图与 Android 模板额外运行时声明补全、三端桌面实测、正式 Android Release APK 签名及 ARM64 物理真机全链路与人工签收）均已**正式验收通过**。当前进入 **阶段 C · 首版 `0.1.0` 外部正式发布设计与执行讨论**（尚未执行外部公开发布：Linux 实体手柄与 macOS 实体音频/Apple Silicon 保留为公开已知待验边界，中央文档站已完成仓外隔离预检尚未公开上线，Git 整理提交与双端推送已完成；`v0.1.0` 打标、GitHub Release 上传、远端 `v0.1.0` 指南链接校验与 GitHub Secrets/Actions 正式签名接入均待维护者另行授权）。现在可以在 [Godot 原生工作台](docs/guide/player-packs.md#pack-workbench) 创建房间与 5B 内容资源、配置瓦片图集与资源包、通过原生检查器辅助填写开放动作参数、定位问题并安全导出目录包或 ZIP。

## 游戏团队怎样使用它

- **游戏自己掌握流程。** 让主场景常驻，挂上引擎入口即可使用默认服务。切换房间时保留剧情进度、背包和音乐。内置模块直接调用启动时拿到的接口，通过 Godot 信号通知其他模块。
- **按需替换玩法。** 游戏可以只换伤害公式，也可以让村庄和洞穴使用不同探索方式、让两场遭遇使用不同战斗规则。玩法在启动时登记，进入地图或遭遇时选择。
- **电脑和手机共用玩法。** 引擎提供可替换的默认虚拟控件。发布前要在桌面端和至少一种移动端实测探索、战斗、存读档和后台恢复。
- **用 Godot 制作内容。** 团队直接使用场景、资源和脚本。玩家可以在作者开放的范围内制作房间和任务，导出为数据包和资源包，下次启动时加载。玩家代码扩展留到后续版本。

普通创作和试玩使用 GDScript 默认实现，无须 Rust 或 .NET；首版发布前双扩展点 Rust / GDExtension 独立混编验证（[独立样例](samples/rust_extensions/README.md)）已完成验收。使用者指南位于 [`docs/guide/`](docs/guide/index.md)，由独立文档站工程 [`docs-site/`](docs-site/README.md) 通过 VitePress 构建发布。

## 快速开始

以下命令用于开发仓库。安装 **Python 3.10+** 和 **Godot 4.8 Standard**，在仓库根目录执行。首次设置会配置本地 Git 钩子和提交模板，并检查开发环境。

```bash
python3 tools/setup_repo.py
python3 tools/check_all.py
```

Godot 不在搜索路径中时，用 `GODOT_BIN` 指定可执行文件。设置 `REPO_SETUP_SKIP_HINTS=1` 可隐藏初次配置末尾的命令提示。

| 想验证什么 | 命令 |
| --- | --- |
| 快速检查仓库、许可与架构规则 | `python3 tools/check_all.py --fast` |
| 运行静态检查、无头导入与脚本编译、自动化测试 | `python3 tools/check_all.py` |
| 单独测试检查器和本地钩子 | `python3 -m unittest discover -s tests/tools -p "test_*.py" -v` |
| 单独运行 Godot 测试 | `godot --headless --path . --script res://tests/headless/run_tests.gd` |

## 阅读路径

| 你想了解什么 | 入口 |
| --- | --- |
| 使用者指南与独立产品文档站 | [使用者指南首页（中文）](docs/guide/index.md) · [User Guides (English)](docs/guide/en/index.md) · [快速开始](docs/guide/getting-started.md) · [沙盒试玩导览](docs/guide/sandbox-tour.md) · [文档站构建说明](docs-site/README.md) |
| 项目目标和长期约束 | [北极星蓝图](docs/blueprint/NORTH_STAR.md) · [协作约定](AGENTS.md) |
| 五层职责、场景切换、战斗结算和玩家包 | [架构](docs/architecture/ARCHITECTURE.md) · [设计调整的原因](docs/adr/ADR-0004-native-modules-and-extension-boundaries.md) |
| 当前小步与验收顺序 | [路线图](docs/architecture/ROADMAP.md) · [工程门禁决策](docs/adr/ADR-0002-day0-guardrails-and-tier2-headless-verification.md) |
| 仓库与验证配置 | [仓库标准](.github/repo-standard.json) · [项目元数据](meta.json) · [持续集成](.github/workflows/ci.yml) · [测试夹具](tests/fixtures/README.md) |

## 许可协议与第三方致谢

- 本仓库第一方引擎源码、治理工具与原创文档按 **[GNU Affero General Public License v3.0（AGPL-3.0-only）](LICENSE)** 分发。
- [产品指南](docs/guide/index.md)原创正文另可按 [CC BY-SA 4.0](LICENSES/CC-BY-SA-4.0.txt) 发布。代码示例、主题、标识和第三方材料各自沿用[原许可](ASSETS_LICENSES.md)。
- 第三方软件组件与独立资产快速索引见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)（核心插件包 `addons/starweave/` 零第三方依赖；示例沙盒 `samples/sandbox/assets/` 含已登记的 CC0 开源像素与音频资产）。
- 开发与无头验证运行时生态致谢：[Godot Engine](https://godotengine.org/)（MIT License）与 [Python](https://www.python.org/) 标准库（PSF License）。
- 本项目为独立开源通用 RPG 引擎底座，与任何商业游戏作品无从属关系。
- **附加条款与资产规则**：本项目依据 GNU AGPLv3 第 7 条适用 [`LICENSE-ADDITIONAL_TERMS-zh-CN.md`](LICENSE-ADDITIONAL_TERMS-zh-CN.md)（英文参考译文：[`LICENSE-ADDITIONAL_TERMS-en.md`](LICENSE-ADDITIONAL_TERMS-en.md)，以简体中文完整版正文为准），对来源陈述、修改标识、禁止冒充、扩展模块有条件附加许可及项目标识边界作出补充说明；工程落地参考见 [`IMPLEMENTATION-GUIDE.zh-en.md`](IMPLEMENTATION-GUIDE.zh-en.md)，人员署名、AI 辅助工具、上游/第三方代码及独立美术字体与标识资产综合清单见 [`ASSETS_LICENSES.md`](ASSETS_LICENSES.md)。附加要求与第 9.5–9.6 款附加许可豁免均分别核实相应版权持有人有效授权，未取得该等授权的第三方或上游材料仍受其原有有效许可约束。
