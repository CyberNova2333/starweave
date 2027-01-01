// SPDX-License-Identifier: AGPL-3.0-only
// 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
// LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。

//! L3 `DamageFormulaPolicy` 跨语言样例实现（ADR-0019）。
//! 继承原生 `RefCounted` 并暴露 `compute_damage(context: Dictionary) -> Dictionary`；
//! `bonus_damage == 0` 时与默认 GDScript `DamageFormulaPolicy` 保持一致契约与边界语义，
//! 非零 `bonus_damage` 与内部调用计数仅用于混编验证中的玩法替换与调用证据核对。

use godot::prelude::*;

const MAX_DAMAGE_VALUE: i64 = 999_999_999;
const MAX_SAFE_JSON_INT: i64 = 9_007_199_254_740_991;

#[derive(GodotClass)]
#[class(init, base = RefCounted)]
pub struct RustDamageFormula {
    base: Base<RefCounted>,
    #[init(val = 0)]
    bonus_damage: i64,
    #[init(val = 0)]
    call_count: i64,
    #[init(val = VarDictionary::new())]
    last_context: VarDictionary,
    #[init(val = 0)]
    last_damage: i64,
    #[init(val = false)]
    last_is_critical: bool,
}

#[godot_api]
impl RustDamageFormula {
    /// 按 `DamageFormulaPolicy` 契约计算单次攻击或弹幕伤害。
    #[func]
    fn compute_damage(&mut self, context: VarDictionary) -> VarDictionary {
        self.call_count = self.call_count.saturating_add(1);
        self.last_context = context.duplicate_shallow();

        let atk = match read_non_neg_float(context.get("atk"), 0.0) {
            Some(v) => v,
            None => return self.record_error(),
        };
        let def_val = match read_non_neg_float(context.get("def"), 0.0) {
            Some(v) => v,
            None => return self.record_error(),
        };
        let mult = match read_non_neg_float(context.get("multiplier"), 1.0) {
            Some(v) if v <= 10.0 => v,
            _ => return self.record_error(),
        };
        let min_dmg = match read_non_neg_int(context.get("min_damage"), 1) {
            Some(v) => v,
            None => return self.record_error(),
        };

        let guarding = context
            .get("guarding")
            .map(|v| v.booleanize())
            .unwrap_or(false);
        let effective_mult = mult * if guarding { 0.5 } else { 1.0 };
        let raw = (atk - def_val * 0.5) * effective_mult;
        if raw.is_nan() {
            return self.record_error();
        }

        let clamped_min = min_dmg.min(MAX_DAMAGE_VALUE);
        let mut dmg = clamped_min;
        if raw.is_infinite() {
            dmg = if raw.is_sign_positive() {
                MAX_DAMAGE_VALUE
            } else {
                clamped_min
            };
        } else if raw >= MAX_DAMAGE_VALUE as f64 {
            dmg = MAX_DAMAGE_VALUE;
        } else if raw > clamped_min as f64 {
            dmg = (raw.round() as i64).min(MAX_DAMAGE_VALUE);
        }

        if mult == 0.0 {
            dmg = 0;
        } else if self.bonus_damage != 0 {
            dmg = dmg.saturating_add(self.bonus_damage).clamp(0, MAX_DAMAGE_VALUE);
        }

        dmg = dmg.max(0);
        let is_crit = mult >= 1.5 && dmg > 0;
        self.last_damage = dmg;
        self.last_is_critical = is_crit;

        let mut out = VarDictionary::new();
        out.set("ok", true);
        out.set("damage", dmg);
        out.set("is_critical", is_crit);
        out
    }

    /// 样例验证用：设置可选固定伤害偏移（`0` 表示与默认 GDScript 公式完全一致）。
    #[func]
    fn set_bonus_damage(&mut self, bonus: i64) {
        self.bonus_damage = bonus.clamp(-MAX_DAMAGE_VALUE, MAX_DAMAGE_VALUE);
    }

    #[func]
    fn get_bonus_damage(&self) -> i64 {
        self.bonus_damage
    }

    #[func]
    fn get_call_count(&self) -> i64 {
        self.call_count
    }

    #[func]
    fn reset_call_count(&mut self) {
        self.call_count = 0;
        self.last_context = VarDictionary::new();
        self.last_damage = 0;
        self.last_is_critical = false;
    }

    #[func]
    fn get_last_context(&self) -> VarDictionary {
        self.last_context.duplicate_shallow()
    }

    #[func]
    fn get_last_damage(&self) -> i64 {
        self.last_damage
    }

    #[func]
    fn get_last_is_critical(&self) -> bool {
        self.last_is_critical
    }

    fn record_error(&mut self) -> VarDictionary {
        self.last_damage = 0;
        self.last_is_critical = false;
        let mut out = VarDictionary::new();
        out.set("ok", false);
        out.set("damage", 0);
        out.set("is_critical", false);
        out
    }
}

fn read_non_neg_float(raw: Option<Variant>, default_value: f64) -> Option<f64> {
    let Some(v) = raw else {
        return Some(default_value);
    };
    let f = match v.get_type() {
        VariantType::INT => v.try_to::<i64>().ok()? as f64,
        VariantType::FLOAT => v.try_to::<f64>().ok()?,
        _ => return None,
    };
    if f.is_finite() && f >= 0.0 {
        Some(f)
    } else {
        None
    }
}

fn read_non_neg_int(raw: Option<Variant>, default_value: i64) -> Option<i64> {
    let Some(v) = raw else {
        return Some(default_value);
    };
    match v.get_type() {
        VariantType::INT => {
            let i = v.try_to::<i64>().ok()?;
            if (0..=MAX_SAFE_JSON_INT).contains(&i) {
                Some(i)
            } else {
                None
            }
        }
        VariantType::FLOAT => {
            let f = v.try_to::<f64>().ok()?;
            if f.is_finite()
                && f.floor() == f
                && f >= 0.0
                && f <= MAX_SAFE_JSON_INT as f64
            {
                Some(f as i64)
            } else {
                None
            }
        }
        _ => None,
    }
}
