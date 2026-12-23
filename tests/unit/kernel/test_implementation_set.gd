# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## 同一份选择契约可用于脚本策略和原生资源，不要求实现继承特定脚本。

class Scale:
	extends RefCounted

	var _factor: int

	func _init(factor: int) -> void:
		_factor = factor

	func apply(amount: int) -> int:
		return amount * _factor


var _host: EngineHost


func before_each() -> void:
	_host = EngineHost.new()


func after_each() -> void:
	_host.free()


func test_script_default_needs_no_optional_implementation() -> void:
	var rules := ImplementationSet.new(Scale.new(2))
	assert_eq(rules.select(), null)
	assert_error_code(_host.start([rules]), OK)
	assert_eq((rules.select() as Scale).apply(6), 12)
	assert_eq(rules.select(&"missing"), null, "点名失败时不代选默认实现")


func test_named_choice_does_not_replace_the_default() -> void:
	var rules := ImplementationSet.new(Scale.new(2))
	var alternate := Scale.new(3)
	assert_error_code(rules.add(&"alternate", alternate), OK)
	assert_error_code(rules.add(&"alternate", Scale.new(4)), ERR_ALREADY_EXISTS)
	assert_eq(rules.select(&"alternate"), null)
	assert_error_code(_host.start([rules]), OK)
	assert_eq(rules.select(&"alternate"), alternate)
	assert_eq((rules.select(&"alternate") as Scale).apply(6), 18)
	assert_eq((rules.select() as Scale).apply(6), 12)
	assert_eq(rules.select(&" alternate"), null)
	assert_error_code(rules.add(&"alternate", Scale.new(5)), ERR_LOCKED)
	assert_error_code(rules.add(&"later", Scale.new(5)), ERR_LOCKED)
	assert_eq(rules.select(&"later"), null)
	assert_eq(rules.select(&"alternate"), alternate)


func test_invalid_entries_leave_the_draft_unchanged() -> void:
	var base := Resource.new()
	var choices := ImplementationSet.new(base)
	for id in [&"", &" ", &" extra", &"extra\t"]:
		assert_error_code(choices.add(id, Resource.new()), ERR_INVALID_PARAMETER)
	assert_error_code(choices.add(&"extra", null), ERR_INVALID_PARAMETER)
	var extra := Resource.new()
	assert_error_code(choices.add(&"extra", extra), OK)
	assert_error_code(_host.start([choices]), OK)
	assert_eq(choices.select(), base)
	assert_eq(choices.select(&"extra"), extra)


func test_candidate_names_are_local_to_each_extension_point() -> void:
	var first := ImplementationSet.new(Resource.new())
	var second := ImplementationSet.new(Resource.new())
	var left := Resource.new()
	var right := Resource.new()
	assert_error_code(first.add(&"shared", left), OK)
	assert_error_code(second.add(&"shared", right), OK)
	assert_error_code(_host.start([second, first]), OK)
	assert_eq(first.select(&"shared"), left)
	assert_eq(second.select(&"shared"), right)
	assert_ne(first.select(), second.select())
