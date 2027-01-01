# Starweave · 星织品牌标识

本目录保存项目的正式品牌母版。`logo.svg` 是可编辑矢量源文件，`logo.png` 是由同一 SVG 渲染的 `512×512` 透明 RGBA 位图；两者均不含文字，也不引用任何外部图片、字体或第三方图形。

## 图形含义与色彩

正式方案「双方织星」由一蓝一青两枚框带交织而成：正向方框与斜向菱框按交替的上下穿插关系叠合，表达角色/剧情/存档领域逻辑与地图/战斗表现各自独立、又能按规则交汇的引擎结构；中央四角星核呼应 Starweave 的“星”与游戏世界的定位点。

| 用途 | 色值 |
| --- | --- |
| 蓝色织带 | `#2563EB` |
| 青色织带与星核 | `#38BDF8` |
| 深色外轮廓与星核描边 | `#10233F` |

轮廓深色描边与错开的穿插线段共同保证透明标识在浅色、深色背景以及小尺寸图标下都有清楚边缘。母版使用纯路径与多边形，没有依赖特定光栅化器的滤镜或遮罩。

## 派生文件与同源关系

- `brand/logo.png`：由 `brand/logo.svg` 以缩放系数 `1.0` 渲染，尺寸 `512×512`。
- `docs-site/public/favicon.svg`：`brand/logo.svg` 的逐字节同源副本，保留直接访问兼容。
- `docs-site/public/brand/logo.png`：与 `brand/logo.png` 逐字节一致，供导航 Logo 与首页 Hero 使用。
- `docs-site/public/brand/icon-32.png`：由母版以缩放系数 `0.0625` 渲染，尺寸 `32×32`，供 favicon 使用。
- `docs-site/public/brand/icon-180.png`：由母版以缩放系数 `180/512`（即 `0.3515625`）渲染，尺寸 `180×180`，供 Apple Touch 图标使用。

在仓库根目录可用 Godot 4.8 复现上述 PNG。将下面脚本保存到临时目录（例如 `/tmp/render_brand.gd`），执行 `godot --headless --script /tmp/render_brand.gd`：

```gdscript
extends SceneTree

func _init() -> void:
	var svg_text := FileAccess.get_file_as_string("brand/logo.svg")
	var targets := [
		["brand/logo.png", 1.0],
		["docs-site/public/brand/icon-32.png", 0.0625],
		["docs-site/public/brand/icon-180.png", 0.3515625],
	]
	for item in targets:
		var img := Image.new()
		if img.load_svg_from_string(svg_text, float(item[1])) != OK:
			quit(2)
			return
		if img.save_png(String(item[0])) != OK:
			quit(3)
			return
	quit(0)
```

派生一致性、PNG 尺寸和母版不引用外部资源由 `tests/tools/test_brand_assets.py` 自动核验。

## 使用边界与许可

- `brand/` 带有 `.gdignore`，根目录 Godot 工程不会导入本目录或生成 `.import` 缓存。
- 本品牌母版及文档站派生文件按 `AGPL-3.0-only` 和仓库附加条款第五、八条提供；来源与权属记录见根目录 `ASSETS_LICENSES.md` 第四分区（`A-07`）。它不是第三方资产，下游可依法替换或更名。
- 示例沙盒正式发行继续使用原有应用图标 `samples/sandbox/assets/icon.svg`（`A-06`）。本目录不改变 `0.1.0` 已冻结的沙盒图标、原生导出配置或发行原件。
- 标识是本项目原创矢量图形，不声称注册商标；设计辅助记录见 `ASSETS_LICENSES.md` 第二分区。
