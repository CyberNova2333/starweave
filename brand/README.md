# Starweave · 星织品牌标识

「双方织星」采用 **B 方案「折叠织带」**。蓝色方框与青色菱框交替穿过彼此，围住中央的实心四角星。交叉处用两种较深的色块表示下层织带，外缘和星核都不加描边。

[透明 SVG 母版](logo.svg) 是唯一的设计源文件。图案全部由闭合路径组成，不含文字、外部资源、渐变或滤镜。

## 色彩

| 部位 | 主色 | 折面 |
| --- | --- | --- |
| 方框 | `#285DEA` | `#1D43BD` |
| 菱框 | `#20BCF0` | `#1185D1` |
| 四角星 | `#20BCF0` | 无 |

## 派生文件

| 文件 | 生成方式与用途 |
| --- | --- |
| `brand/logo.png` | Godot 4.8 直接渲染为 512×512 透明 RGBA 图，供中英文 README 和网页试玩使用 |
| `docs-site/public/favicon.svg` | 母版的逐字节副本，供直接访问 |
| `docs-site/public/brand/logo.png` | 512×512 PNG 的逐字节副本，供导航栏和双语首页使用 |
| `docs-site/public/brand/icon-32.png` | 从 SVG 渲染为 32×32，供浏览器标签页使用 |
| `docs-site/public/brand/icon-180.png` | 从 SVG 渲染为 180×180，供 Apple Touch 图标使用 |

在仓库根目录操作。将下面的脚本保存为仓库外的 `render_brand.gd`，用 Godot 4.8 执行 `godot --headless --script <脚本路径>`。脚本会重新生成上表中的五份文件。

```gdscript
extends SceneTree

func _init() -> void:
	var svg := FileAccess.get_file_as_string("brand/logo.svg")
	for size in [512, 180, 32]:
		var image := Image.new()
		var dest := "brand/logo.png" if size == 512 else "docs-site/public/brand/icon-%d.png" % size
		if image.load_svg_from_string(svg, size / 512.0) != OK or image.save_png(dest) != OK:
			quit(1)
			return
	var files := DirAccess.open(".")
	if files.copy("brand/logo.svg", "docs-site/public/favicon.svg") != OK:
		quit(2)
		return
	if files.copy("brand/logo.png", "docs-site/public/brand/logo.png") != OK:
		quit(3)
		return
	quit(0)
```

运行 `python3 -m unittest discover -s tests/tools -p test_brand_assets.py` 核对母版和派生文件。网页试玩在构建时从 `brand/` 复制资源，网页游戏的应用图标和启动图也使用同一份 PNG。

## 使用边界与许可

`brand/.gdignore` 让 Godot 跳过这个目录。原生沙盒继续使用 `samples/sandbox/assets/icon.svg`（`A-06`），冻结的原生发行包保持不变。

品牌标识与派生图标（`A-07`）按 `AGPL-3.0-only` 和[附加条款](../LICENSE-ADDITIONAL_TERMS-zh-CN.md)第五、八条提供。权属与设计辅助记录见[资产台账](../ASSETS_LICENSES.md)第四、第二分区。项目不声称已注册商标，下游可依法替换或更名。
