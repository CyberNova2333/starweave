# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name ActionCallResource
extends Resource
## L4 强类型白名单领域动作编辑资源（单类枚举分型，单向编译至 L1 ActionCatalog 动作字典）。

const MAX_WORLD_STATE_KEY_LENGTH := 128

enum Kind {
	SET_FLAG = 0,
	CLEAR_FLAG = 1,
	ADD_ITEM = 2,
	REMOVE_ITEM = 3,
	SET_ROOM_VALUE = 4,
	CUSTOM = 5,
}

enum ValueKind {
	BOOL = 0,
	INT = 1,
	FLOAT = 2,
	STRING = 3,
}

@export var kind: Kind = Kind.SET_FLAG

@export_group("Flag / Room")
@export var flag_id: String = ""
@export var room_id: String = ""
@export var room_key: String = ""
@export var value_kind: ValueKind = ValueKind.BOOL
@export var bool_value: bool = true
@export var int_value: int = 0
@export var float_value: float = 0.0
@export var string_value: String = ""

@export_group("Item")
@export var item_id: String = ""
@export_range(1, 999999999, 1) var amount: int = 1

@export_group("Custom Action")
@export var custom_action_name: String = ""
@export var custom_params: Dictionary = {}


## 单向编译为 {"action": String, "params": Dictionary}；若提供 ActionCatalog 则当场校验白名单与参数 Schema。
func compile_to_dict(
	diagnostics: Array[Dictionary],
	res_path: String,
	entry_id: String,
	field_path: String,
	action_catalog: ActionCatalog = null,
	refs: Dictionary = {}
) -> Dictionary:
	var action_name := ""
	var params: Dictionary = {}

	match kind:
		Kind.SET_FLAG:
			if not _is_valid_world_key(flag_id):
				return _fail(diagnostics, res_path, entry_id, field_path + ".flag_id", "INVALID_FLAG_ID", "set_flag 动作的 flag_id 必须为 1..%d 字符且不含前后空白。" % MAX_WORLD_STATE_KEY_LENGTH)
			var val_res := _extract_scalar_value(diagnostics, res_path, entry_id, field_path)
			if not bool(val_res["ok"]):
				return {"ok": false, "value": {}}
			action_name = "set_flag"
			params = {"flag": flag_id, "value": val_res["value"]}
		Kind.CLEAR_FLAG:
			if not _is_valid_world_key(flag_id):
				return _fail(diagnostics, res_path, entry_id, field_path + ".flag_id", "INVALID_FLAG_ID", "clear_flag 动作的 flag_id 必须为 1..%d 字符且不含前后空白。" % MAX_WORLD_STATE_KEY_LENGTH)
			action_name = "clear_flag"
			params = {"flag": flag_id}
		Kind.ADD_ITEM, Kind.REMOVE_ITEM:
			if not _is_valid_world_key(item_id):
				return _fail(diagnostics, res_path, entry_id, field_path + ".item_id", "INVALID_ITEM_ID", "物品动作的 item_id 必须为 1..%d 字符且不含前后空白。" % MAX_WORLD_STATE_KEY_LENGTH)
			if amount < 1 or amount > WorldState.MAX_ITEM_STACK or not LocationRecord.is_safe_json_int(amount):
				return _fail(diagnostics, res_path, entry_id, field_path + ".amount", "INVALID_ITEM_AMOUNT", "物品数量必须在 [1, %d] 范围内。" % WorldState.MAX_ITEM_STACK)
			action_name = "add_item" if kind == Kind.ADD_ITEM else "remove_item"
			params = {"item": item_id, "count": amount}
			_record_ref(refs, "items", item_id, res_path, entry_id, field_path + ".item_id")
		Kind.SET_ROOM_VALUE:
			if not _is_valid_world_key(room_id):
				return _fail(diagnostics, res_path, entry_id, field_path + ".room_id", "INVALID_ROOM_ID", "set_room_value 动作的 room_id 必须为 1..%d 字符且不含前后空白。" % MAX_WORLD_STATE_KEY_LENGTH)
			if not _is_valid_world_key(room_key):
				return _fail(diagnostics, res_path, entry_id, field_path + ".room_key", "INVALID_ROOM_KEY", "set_room_value 动作的 room_key 必须为 1..%d 字符且不含前后空白。" % MAX_WORLD_STATE_KEY_LENGTH)
			var val_res := _extract_scalar_value(diagnostics, res_path, entry_id, field_path)
			if not bool(val_res["ok"]):
				return {"ok": false, "value": {}}
			action_name = "set_room_value"
			params = {"room": room_id, "key": room_key, "value": val_res["value"]}
		Kind.CUSTOM:
			if custom_action_name.is_empty() or custom_action_name.strip_edges() != custom_action_name:
				return _fail(diagnostics, res_path, entry_id, field_path + ".custom_action_name", "INVALID_CUSTOM_ACTION_NAME", "自定义动作缺少合法的 custom_action_name。")
			var san := LocationRecord.sanitize_json_value(custom_params, 0)
			if not bool(san.get("ok", false)) or not (san["value"] is Dictionary):
				return _fail(diagnostics, res_path, entry_id, field_path + ".custom_params", "INVALID_CUSTOM_PARAMS", "custom_params 必须为纯 JSON 兼容字典。")
			action_name = custom_action_name
			params = san["value"] as Dictionary
		_:
			return _fail(diagnostics, res_path, entry_id, field_path + ".kind", "UNKNOWN_ACTION_KIND", "未知动作类型枚举：%d" % int(kind))

	if action_catalog != null:
		var check := action_catalog.validate_call(action_name, params)
		if not bool(check.get("ok", false)):
			var err_code: Error = check.get("error", ERR_INVALID_DATA) as Error
			return _fail(
				diagnostics,
				res_path,
				entry_id,
				field_path,
				"ACTION_CATALOG_REJECTED",
				"动作 %s 未通过 ActionCatalog 校验（%s）。" % [action_name, error_string(err_code)]
			)
		params = (check["params"] as Dictionary).duplicate(true)

	return {
		"ok": true,
		"value": {
			"action": action_name,
			"params": params,
		},
	}


func _extract_scalar_value(
	diagnostics: Array[Dictionary],
	res_path: String,
	entry_id: String,
	field_path: String
) -> Dictionary:
	match value_kind:
		ValueKind.BOOL:
			return {"ok": true, "value": bool_value}
		ValueKind.INT:
			if not LocationRecord.is_safe_json_int(int_value):
				return _fail(diagnostics, res_path, entry_id, field_path + ".int_value", "UNSAFE_JSON_INT", "整数值超出安全 JSON 整数范围。")
			return {"ok": true, "value": int_value}
		ValueKind.FLOAT:
			var canon := LocationRecord.canonicalize_json_float(float_value)
			if not bool(canon.get("ok", false)):
				return _fail(diagnostics, res_path, entry_id, field_path + ".float_value", "INVALID_FLOAT_VALUE", "浮点数值必须为有限数（禁止 NaN / Inf）。")
			return {"ok": true, "value": canon["value"]}
		ValueKind.STRING:
			return {"ok": true, "value": string_value}
	return _fail(diagnostics, res_path, entry_id, field_path + ".value_kind", "UNKNOWN_VALUE_KIND", "未知标量值类型枚举：%d" % int(value_kind))


static func _is_valid_world_key(key: String) -> bool:
	return not key.is_empty() and key.length() <= MAX_WORLD_STATE_KEY_LENGTH and key.strip_edges() == key


static func _fail(
	diagnostics: Array[Dictionary],
	res_path: String,
	entry_id: String,
	field_path: String,
	code: String,
	message: String
) -> Dictionary:
	diagnostics.append({
		"resource_path": res_path,
		"entry_id": entry_id,
		"field": field_path,
		"code": code,
		"message": message,
	})
	return {"ok": false, "value": {}}


static func _record_ref(
	refs: Dictionary,
	category: String,
	target_id: String,
	res_path: String,
	entry_id: String,
	field_path: String
) -> void:
	if not refs.has(category):
		refs[category] = []
	(refs[category] as Array).append({
		"target_id": target_id,
		"resource_path": res_path,
		"entry_id": entry_id,
		"field": field_path,
	})
