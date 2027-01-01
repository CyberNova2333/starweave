# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name EnemyActResource
extends Resource
## L4 战斗敌人 ACT 互动子项资源（编译至 BattleRequest 敌人的 acts 数组条目）。

@export var id: String = "check"
@export var label: String = "查看"
@export_range(0, 999999999, 1) var spare_delta: int = 1
@export_multiline var response: String = ""


func compile_to_dict(diagnostics: Array[Dictionary], res_path: String, entry_id: String, field_path: String) -> Dictionary:
	var clean_id := id.strip_edges()
	if clean_id.is_empty() or clean_id != id:
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": entry_id,
			"field": field_path + ".id",
			"code": "INVALID_ACT_ID",
			"message": "ACT 项 id 不能为空且不得含前后空白。",
		})
		return {"ok": false, "value": {}}
	if spare_delta < 0 or not LocationRecord.is_safe_json_int(spare_delta):
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": entry_id,
			"field": field_path + ".spare_delta",
			"code": "INVALID_SPARE_DELTA",
			"message": "spare_delta 必须为非负安全整数。",
		})
		return {"ok": false, "value": {}}
	return {
		"ok": true,
		"value": {
			"id": clean_id,
			"label": label if not label.is_empty() else clean_id,
			"spare_delta": spare_delta,
			"response": response,
		},
	}
