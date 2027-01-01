// SPDX-License-Identifier: AGPL-3.0-only
// 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
// LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。

//! 独立 Rust / GDExtension 混编验证样例（ADR-0019）。
//! 仅用于验证既有 L3 `DamageFormulaPolicy` 与 L0 `SaveStorageContract` 两个公开扩展点的跨语言互操作、
//! 逐场替换与移除回退，不属于正式引擎插件包或跨平台二进制发行物。

mod damage_formula;
mod file_save_storage;

use godot::prelude::*;

struct NativeExtensionSamples;

#[gdextension]
unsafe impl ExtensionLibrary for NativeExtensionSamples {}
