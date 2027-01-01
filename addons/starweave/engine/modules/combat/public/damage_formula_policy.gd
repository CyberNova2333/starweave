# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name DamageFormulaPolicy
extends RefCounted
## L3 可替换战斗伤害公式策略（ClassDB + Variant 友好签名，符合 ADR-0008）。
## 输入与返回均使用纯 Dictionary / 基础数值，既允许 GDScript 覆写，也便于首版发布前 Rust / GDExtension 对齐实现。

const MAX_DAMAGE_VALUE := 999999999


## 计算单次攻击或弹幕受击伤害。
## context 支持字段：
## - kind: "player_attack" | "enemy_bullet" | "enemy_strike"
## - atk: int / float（攻击方攻击力，>= 0）
## - def: int / float（受击方防御力，>= 0）
## - multiplier: float（时机/招式倍率，默认 1.0，范围 0.0..10.0）
## - min_damage: int（命中下限伤害，默认 1，>= 0）
## - guarding: bool（防御姿态减伤，默认 false）
func compute_damage(context: Dictionary) -> Dictionary:
	if context == null:
		return {"ok": false, "damage": 0, "is_critical": false}
	var atk := _read_non_neg_float(context.get("atk", 0.0), -1.0)
	var def_val := _read_non_neg_float(context.get("def", 0.0), -1.0)
	var mult := _read_non_neg_float(context.get("multiplier", 1.0), -1.0)
	var min_dmg := _read_non_neg_int(context.get("min_damage", 1), -1)
	if atk < 0.0 or def_val < 0.0 or mult < 0.0 or mult > 10.0 or min_dmg < 0:
		return {"ok": false, "damage": 0, "is_critical": false}
	var guarding := bool(context.get("guarding", false))
	var effective_mult := mult * (0.5 if guarding else 1.0)
	var raw := (atk - def_val * 0.5) * effective_mult
	if is_nan(raw):
		return {"ok": false, "damage": 0, "is_critical": false}
	var clamped_min := mini(min_dmg, MAX_DAMAGE_VALUE)
	var dmg: int = clamped_min
	if is_inf(raw):
		dmg = MAX_DAMAGE_VALUE if raw > 0.0 else clamped_min
	elif raw >= float(MAX_DAMAGE_VALUE):
		dmg = MAX_DAMAGE_VALUE
	elif raw > float(clamped_min):
		dmg = mini(int(round(raw)), MAX_DAMAGE_VALUE)
	if mult == 0.0:
		dmg = 0
	var is_crit := (mult >= 1.5 and dmg > 0)
	return {
		"ok": true,
		"damage": maxi(0, dmg),
		"is_critical": is_crit,
	}


static func _read_non_neg_float(raw: Variant, fallback: float) -> float:
	if raw is int or raw is float:
		var f := float(raw)
		if not is_nan(f) and not is_inf(f) and f >= 0.0:
			return f
	return fallback


static func _read_non_neg_int(raw: Variant, fallback: int) -> int:
	if raw is int:
		var i := int(raw)
		return i if (i >= 0 and LocationRecord.is_safe_json_int(i)) else fallback
	if raw is float:
		var f := float(raw)
		if not is_nan(f) and not is_inf(f) and floor(f) == f and f >= 0.0 and f <= float(LocationRecord.MAX_SAFE_JSON_INT):
			return int(f)
	return fallback


## 检查任意 RefCounted 候选对象（含跨语言 GDExtension 实现与鸭子类型脚本）是否可按
## `compute_damage(context: Dictionary) -> Dictionary` 契约进行单参调用。
## 允许普通 Dictionary、额外可选参数、可选首参、Variant 参数、变长参数与类型化字典返回值；
## 拒绝运行时无法接收普通 Dictionary 的类型化字典输入（如 Dictionary[String, Variant]）；不要求继承本 GDScript 类。
static func is_valid_formula(candidate: RefCounted) -> bool:
	if candidate == null or not is_instance_valid(candidate):
		return false
	if candidate is DamageFormulaPolicy:
		return true

	# Godot get_method_list() 按派生类到基类顺序返回，首次出现即为最派生覆写。
	var meta: Dictionary = {}
	for entry in candidate.get_method_list():
		if entry is Dictionary and String((entry as Dictionary).get("name", "")) == "compute_damage":
			meta = entry as Dictionary
			break
	if meta.is_empty():
		return false

	var flags := int(meta.get("flags", 0))
	if (flags & METHOD_FLAG_STATIC) != 0:
		return false

	var args_raw: Variant = meta.get("args", [])
	var defaults_raw: Variant = meta.get("default_args", [])
	var args_list: Array = (args_raw as Array) if args_raw is Array else []
	var total_args: int = args_list.size()
	var default_count: int = (defaults_raw as Array).size() if defaults_raw is Array else 0
	var min_args: int = maxi(0, total_args - default_count)
	var is_vararg := (flags & METHOD_FLAG_VARARG) != 0

	if min_args > 1:
		return false
	if not is_vararg and total_args < 1:
		return false

	if not args_list.is_empty() and args_list[0] is Dictionary:
		var arg_dict := args_list[0] as Dictionary
		var arg_type := int(arg_dict.get("type", TYPE_NIL))
		if arg_type != TYPE_NIL and arg_type != TYPE_DICTIONARY:
			return false
		# 战斗模块实际传入普通 Dictionary；Godot 4.8 中受键值约束的类型化字典参数带有
		# PROPERTY_HINT_DICTIONARY_TYPE，运行时无法接收普通 Dictionary，须在绑定/开战前拒绝。
		if arg_type == TYPE_DICTIONARY and int(arg_dict.get("hint", PROPERTY_HINT_NONE)) == PROPERTY_HINT_DICTIONARY_TYPE:
			return false

	var ret_raw: Variant = meta.get("return", null)
	if ret_raw is Dictionary:
		var ret_dict := ret_raw as Dictionary
		var ret_type := int(ret_dict.get("type", TYPE_NIL))
		var ret_usage := int(ret_dict.get("usage", 0))
		if ret_type != TYPE_NIL and ret_type != TYPE_DICTIONARY:
			return false
		if ret_type == TYPE_NIL and ret_usage == 0:
			return false

	return true
