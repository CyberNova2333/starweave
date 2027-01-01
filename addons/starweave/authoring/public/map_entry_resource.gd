# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name MapEntryResource
extends Resource
## L4 可选第一方地图清单条目资源（在 ContentBundleResource 中统一管理地图 ID 与 .tscn 映射）。

## 稳定地图 ID（须满足 namespace:local_id，例如 "base:village"）。
@export var map_id: String = ""
@export var display_name: String = ""
@export var scene: PackedScene = null
## 留空时沿用 ExplorationRunner 默认探索模式（俯视）；可填如 &"side_view" 指定该地图专属玩法。
@export var default_mode_id: StringName = &""


## 编译为两部分：纯 JSON 房间元信息（进入 base_definitions["rooms"]）与运行期场景绑定记录。
func compile_entry(diagnostics: Array[Dictionary], field_prefix: String = "") -> Dictionary:
	var res_path := resource_path
	var prefix := (field_prefix + ".") if not field_prefix.is_empty() else ""

	if not AuthoringCompileResult.is_valid_scoped_id(map_id):
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": map_id,
			"field": prefix + "map_id",
			"code": "INVALID_SCOPED_ID",
			"message": "地图 map_id 必须满足 namespace:local_id 格式：%s" % map_id,
		})
		return {"ok": false}
	if scene == null or not scene.can_instantiate():
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": map_id,
			"field": prefix + "scene",
			"code": "INVALID_MAP_SCENE",
			"message": "地图 %s 缺少可实例化的 PackedScene。" % map_id,
		})
		return {"ok": false}
	var mode_str := String(default_mode_id)
	if mode_str.strip_edges() != mode_str:
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": map_id,
			"field": prefix + "default_mode_id",
			"code": "INVALID_MODE_ID",
			"message": "default_mode_id 不得包含前后空白。",
		})
		return {"ok": false}

	return {
		"ok": true,
		"definition": {
			"id": map_id,
			"display_name": display_name if not display_name.is_empty() else map_id,
			"default_mode_id": mode_str,
			"scene_path": scene.resource_path,
		},
		"scene_binding": {
			"scene": scene,
			"mode_id": default_mode_id,
		},
	}
