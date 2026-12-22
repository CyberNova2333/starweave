# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends StarweaveTestCase
## Step 1 最小冒烟测试：验证无头测试运行器与 StarweaveTestCase 正/负向断言行为。


func test_positive_assertions_pass() -> void:
	assert_true(true, "布尔真值断言应通过")
	assert_false(false, "布尔假值断言应通过")
	assert_eq(1 + 1, 2, "整数相等断言应通过")
	assert_ne(&"starweave", &"other", "StringName 不等断言应通过")
	assert_has({"engine": "starweave"}, "engine", "字典键存在断言应通过")
	assert_error_code(OK, OK, "OK 错误码断言应通过")


func test_negative_assertion_records_failure() -> void:
	var probe := StarweaveTestCase.new()
	probe.assert_eq(1, 2, "故意触发不相等")
	probe.assert_error_code(ERR_INVALID_DATA, OK, "故意触发错误码不匹配")
	assert_true(probe.has_failures(), "隔离探针应准确记录断言失败")
	assert_eq(probe.get_failures().size(), 2, "隔离探针应恰好捕获 2 条失败记录")
