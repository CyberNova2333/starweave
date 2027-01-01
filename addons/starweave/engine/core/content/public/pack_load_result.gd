# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name PackLoadResult
extends RefCounted
## 玩家包整批加载与合并的结果对象。任一校验失败时 ok 为 false 且 registry 为 null。

var ok: bool = false
var error: Error = ERR_CANT_OPEN
var registry: ContentRegistry = null
var diagnostics: Array[Dictionary] = []


static func success(built_registry: ContentRegistry) -> PackLoadResult:
	var res := PackLoadResult.new()
	res.ok = true
	res.error = OK
	res.registry = built_registry
	return res


static func failure(err_code: Error, items: Array[Dictionary]) -> PackLoadResult:
	var res := PackLoadResult.new()
	res.ok = false
	res.error = err_code
	for item in items:
		res.diagnostics.append(item.duplicate(true))
	return res


func has_code(code: String) -> bool:
	for item in diagnostics:
		if String(item.get("code", "")) == code:
			return true
	return false


func get_diagnostics_snapshot() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for item in diagnostics:
		out.append(item.duplicate(true))
	return out
