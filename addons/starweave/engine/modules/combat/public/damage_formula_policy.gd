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
