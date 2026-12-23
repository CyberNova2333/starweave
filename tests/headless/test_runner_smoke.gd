# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## Step 1 最小冒烟测试：验证无头测试运行器与 HeadlessTestCase 正/负向严格断言行为。


func test_positive_assertions_pass() -> void:
	assert_true(true, "布尔真值断言应通过")
	assert_false(false, "布尔假值断言应通过")
	assert_eq(1 + 1, 2, "整数相等断言应通过")
	assert_ne(&"inventory", &"other", "StringName 不等断言应通过")
	assert_has({"module": "inventory"}, "module", "字典键存在断言应通过")
	assert_has([&"core.a", &"core.b"], &"core.a", "数组元素强类型存在断言应通过")
	assert_eq({"str_k": 1, &"sn_k": 2, [1, 2]: 3}, {"str_k": 1, &"sn_k": 2, [1, 2]: 3}, "混合类型键字典严格相等应通过")
	assert_ne({"k": 1}, {&"k": 1}, "同文本不同类型键字典严格判不等应通过")
	assert_error_code(OK, OK, "OK 错误码断言应通过")


func test_negative_and_strict_type_assertion_records_failure() -> void:
	var probe := HeadlessTestCase.new()
	probe.assert_eq(1, 2, "故意触发不相等")
	probe.assert_eq("inventory", &"inventory", "String 与 StringName 不得宽松判等")
	probe.assert_eq(1, 1.0, "int 与 float 不得宽松判等")
	probe.assert_eq({"k": 1}, {&"k": 1}, "字典键 String 与 StringName 不得宽松判等")
	probe.assert_has({"k": 1}, &"k", "字典 assert_has 严禁将 String 键与 StringName 宽松匹配")
	probe.assert_has([&"core.a"], "core.a", "数组 assert_has 严禁将 StringName 与 String 宽松匹配")
	probe.assert_has([1], 1.0, "数组 assert_has 严禁将 int 与 float 宽松匹配")
	var cyc_a: Dictionary = {}
	cyc_a["self"] = cyc_a
	var cyc_b: Dictionary = {}
	cyc_b["self"] = cyc_b
	probe.assert_eq(cyc_a, cyc_b, "循环引用容器必须触发深度上限而非栈溢出")
	probe.assert_error_code(ERR_INVALID_DATA, OK, "故意触发错误码不匹配")
	assert_true(probe.has_failures(), "隔离探针应准确记录断言失败")
	assert_eq(probe.get_failures().size(), 9, "隔离探针应恰好捕获 9 条失败记录")
