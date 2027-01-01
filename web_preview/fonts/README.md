# 网页预览中文字体子集说明

`cjk_regular.otf` 只用于 Starweave 沙盒的 Web 预览构建，不进入 `addons/starweave/`、原生 `project.godot`、`samples/sandbox/` 或冻结发行原件。根目录 `web_preview/.gdignore` 阻止仓库根 Godot 工程导入本目录。

## 固定事实与校验值

| 项目 | 值 |
| --- | --- |
| 原字体 | Noto Sans CJK SC Regular，版本 `2.004` |
| 上游仓库与标签 | `https://github.com/notofonts/noto-cjk`，标签 `Sans2.004` |
| 本次使用的本机源包 | Debian/Ubuntu 源包 `fonts-noto-cjk` `1:20230817+repack1-3` 中 `NotoSansCJK-Regular.ttc` 的 SC face（索引 `2`） |
| 源 TTC SHA-256 | `b76b0433203017ca80401b2ee0dd69350349871c4b19d504c34dbdd80541690a` |
| 原始版权字段 | `© 2014-2021 Adobe (http://www.adobe.com/).`（名称表原样保留；源包版权说明另列 Google 记录） |
| 原许可证 | SIL Open Font License 1.1；完整正文与来源记录见同目录 `OFL.txt` |
| 派生主字体族名 | `Starweave Preview Sans`（不用原族名作为修改版主名） |
| 子集文件大小 | `591,748 B`（小于仓库 `2 MiB` 上限） |
| 子集 SHA-256 | `8e44c41d1b492034e1626b240ba6088aba9e9203bfc9204a4613be9cad15e6b2` |
| 覆盖范围 | `1,406` 个可印刷 Unicode 码点，由 `tools/build_web_preview.py` 的 `collect_preview_codepoints()` 从引擎/沙盒文本、发行说明模板和根级许可正文收集，并补入常用标点与可印刷拉丁字符 |

## 子集生成参数与确定性

使用 `fontTools==4.68.0`（仅在维护者重新生成字体时需要，CI 构建和普通三层门禁都不依赖 fontTools）：

1. 以 `TTFont(source_ttc, fontNumber=2)` 打开 SC face。
2. 使用 `fontTools.subset.Options()` 并设置：`retain_gids=False`、`notdef_glyph=True`、`notdef_outline=True`、`name_IDs=['*']`、`name_languages=['*']`、`name_legacy=True`、`layout_features=['*']`、`desubroutinize=True`。
3. 用 `Subsetter(options=...).populate(unicodes=collect_preview_codepoints(repo_root))` 执行子集化。
4. 删除名称表中旧 `nameID ∈ {1,3,4,6,16}` 记录，在 Windows `(3,1,0x409)` 与 Mac `(1,0,0)` 平台写入派生族名、全名与 PostScript 名；名称 ID `0` 的原始版权记录和 ID `13/14` 的许可说明保留。
5. 设 `font.recalcTimestamp = False` 后保存。生成两次并断言两次字节完全一致（本次已实际断言通过）。
6. 将子集 SHA-256 与来源记录写入 `OFL.txt`。`build_web_preview.py` 每次构建都会核验该哈希出现在 `OFL.txt` 中，并用 Godot `FontFile.has_char()` 确认当前源码与随附许可正文的每个可印刷字符都有字形；缺字会终止构建。

## 为什么用修改版名称并附外部 OFL

原字体的 OFL 要求修改版不得擅自把保留字体名称用作主字体名称，并要求每份副本带有版权声明和许可证全文。子集属于字形的删减修改（Modified Version），因此改用独立主族名 `Starweave Preview Sans`，同时把完整 OFL 文本放入 PCK（`preview_fonts/OFL.txt`）和网页静态目录 `/licenses/OFL.txt`，让不打开游戏的访问者也能直接下载阅读。
