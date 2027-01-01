# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name ActionCatalog
extends RefCounted
## 游戏作者公布的任务动作白名单目录。
## 玩家数据包只能引用目录中已公布的动作名并提供满足参数 Schema 的纯数据，绝不能调用任意方法或脚本。

const ALLOWED_TYPES := {
	"string": true,
	"int": true,
	"float": true,
	"bool": true,
	"dict": true,
	"array": true,
	"any_json": true,
}

var _actions: Dictionary = {}
var _sealed: bool = false


func seal() -> void:
	_sealed = true


func is_sealed() -> bool:
	return _sealed


## 注册一个公开动作。
## param_schema 形如 { "flag": { "type": "string", "required": true }, "value": { "type": "any_json", "required": true } }。
## handler 签名须为 func(world: WorldState, params: Dictionary) -> Error。
func register_action(action_name: String, param_schema: Dictionary, handler: Callable) -> Error:
	if _sealed:
		return ERR_LOCKED
	var clean_name := action_name.strip_edges()
	if clean_name.is_empty() or clean_name != action_name or not handler.is_valid():
		return ERR_INVALID_PARAMETER
	if _actions.has(clean_name):
		return ERR_ALREADY_EXISTS

	var normalized_schema: Dictionary = {}
	for pname in param_schema:
		if not (pname is String) or String(pname).strip_edges().is_empty():
			return ERR_INVALID_PARAMETER
		var spec_raw: Variant = param_schema[pname]
		if not (spec_raw is Dictionary):
			return ERR_INVALID_PARAMETER
		var spec: Dictionary = spec_raw
		var type_str := String(spec.get("type", ""))
		if not ALLOWED_TYPES.has(type_str):
			return ERR_INVALID_PARAMETER
		normalized_schema[String(pname)] = {
			"type": type_str,
			"required": bool(spec.get("required", true)),
		}

	_actions[clean_name] = {
		"schema": normalized_schema,
		"handler": handler,
	}
	return OK


## 注册默认的一组安全领域动作（均直接操作 WorldState，不触及场景树）。
func register_builtin_actions() -> Error:
	var err := register_action(
		"set_flag",
		{"flag": {"type": "string", "required": true}, "value": {"type": "any_json", "required": true}},
		func(world: WorldState, params: Dictionary) -> Error:
			return world.set_flag(String(params["flag"]), params["value"])
	)
	if err != OK:
		return err

	err = register_action(
		"clear_flag",
		{"flag": {"type": "string", "required": true}},
		func(world: WorldState, params: Dictionary) -> Error:
			world.clear_flag(String(params["flag"]))
			return OK
	)
	if err != OK:
		return err

	err = register_action(
		"add_item",
		{"item": {"type": "string", "required": true}, "count": {"type": "int", "required": true}},
		func(world: WorldState, params: Dictionary) -> Error:
			return world.add_item(String(params["item"]), int(params["count"]))
	)
	if err != OK:
		return err

	err = register_action(
		"remove_item",
		{"item": {"type": "string", "required": true}, "count": {"type": "int", "required": true}},
		func(world: WorldState, params: Dictionary) -> Error:
			return world.remove_item(String(params["item"]), int(params["count"]))
	)
	if err != OK:
		return err

	err = register_action(
		"set_room_value",
		{
			"room": {"type": "string", "required": true},
			"key": {"type": "string", "required": true},
			"value": {"type": "any_json", "required": true},
		},
		func(world: WorldState, params: Dictionary) -> Error:
			return world.set_room_value(String(params["room"]), String(params["key"]), params["value"])
	)
	return err


func has_action(action_name: String) -> bool:
	return _actions.has(action_name)


func list_actions() -> PackedStringArray:
	var names: Array[String] = []
	for k in _actions:
		names.append(String(k))
	names.sort()
	return PackedStringArray(names)


## 纯只读返回指定已注册动作的参数 Schema 深拷贝（未注册返回空字典，配合 has_action() 区分无参数动作与未注册动作）。
func get_action_schema(action_name: String) -> Dictionary:
	if not _actions.has(action_name):
		return {}
	return ((_actions[action_name] as Dictionary)["schema"] as Dictionary).duplicate(true)


func validate_call(action_name: String, raw_params: Dictionary) -> Dictionary:
	if not _actions.has(action_name):
		return {"ok": false, "error": ERR_DOES_NOT_EXIST, "params": {}}
	var entry: Dictionary = _actions[action_name]
	var schema: Dictionary = entry["schema"]

	# 拒绝任何未在 Schema 中声明的未知参数键
	for k in raw_params:
		if not (k is String) or not schema.has(String(k)):
			return {"ok": false, "error": ERR_INVALID_PARAMETER, "params": {}}

	var normalized: Dictionary = {}
	for pname in schema:
		var spec: Dictionary = schema[pname]
		if not raw_params.has(pname):
			if bool(spec["required"]):
				return {"ok": false, "error": ERR_INVALID_PARAMETER, "params": {}}
			continue
		var coerced := _coerce_and_check_type(raw_params[pname], String(spec["type"]))
		if not bool(coerced.get("ok", false)):
			return {"ok": false, "error": ERR_INVALID_PARAMETER, "params": {}}
		normalized[pname] = coerced["value"]

	return {"ok": true, "error": OK, "params": normalized}


func execute(action_name: String, raw_params: Dictionary, world: WorldState) -> Error:
	if world == null:
		return ERR_INVALID_PARAMETER
	var checked := validate_call(action_name, raw_params)
	if not bool(checked.get("ok", false)):
		return checked["error"] as Error
	var entry: Dictionary = _actions[action_name]
	var handler: Callable = entry["handler"]
	var res: Variant = handler.call(world, checked["params"])
	if res is int:
		return res as Error
	return ERR_INVALID_DATA


static func _coerce_and_check_type(value: Variant, expected_type: String) -> Dictionary:
	var san := LocationRecord.sanitize_json_value(value, 0)
	if not bool(san.get("ok", false)):
		return {"ok": false, "value": null}
	var clean: Variant = san["value"]
	match expected_type:
		"any_json":
			return {"ok": true, "value": clean}
		"string":
			return {"ok": clean is String, "value": clean}
		"bool":
			return {"ok": clean is bool, "value": clean}
		"int":
			return {"ok": clean is int, "value": clean}
		"float":
			if clean is float:
				return {"ok": true, "value": clean}
			if clean is int:
				return {"ok": true, "value": float(clean)}
			return {"ok": false, "value": null}
		"dict":
			return {"ok": clean is Dictionary, "value": clean}
		"array":
			return {"ok": clean is Array, "value": clean}
		_:
			return {"ok": false, "value": null}
