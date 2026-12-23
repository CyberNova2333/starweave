# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## 入口只负责整批启动和持有清单。每个用例独立创建节点。

var _host: EngineHost


func before_each() -> void:
	_host = EngineHost.new()


func after_each() -> void:
	if is_instance_valid(_host):
		_host.free()


func test_start_without_extensions_is_still_one_shot() -> void:
	assert_false(_host.is_started())
	assert_error_code(_host.start(), OK)
	assert_true(_host.is_started())
	assert_error_code(_host.start(), ERR_ALREADY_IN_USE)


func test_failed_batch_stays_private_and_can_be_retried() -> void:
	var first := ImplementationSet.new(RefCounted.new())
	var invalid := ImplementationSet.new(null)
	var notifications: Array[bool] = []
	_host.started.connect(func() -> void: notifications.append(_host.is_started()))

	assert_error_code(_host.start([first, null]), ERR_INVALID_PARAMETER)
	assert_error_code(_host.start([first, invalid]), ERR_INVALID_PARAMETER)
	assert_error_code(_host.start([first, first]), ERR_ALREADY_EXISTS)
	assert_false(_host.is_started())
	assert_eq(first.select(), null)
	assert_true(notifications.is_empty())

	var alternate := RefCounted.new()
	assert_error_code(first.add(&"alternate", alternate), OK)
	assert_error_code(_host.start([first]), OK)
	assert_eq(first.select(&"alternate"), alternate)
	assert_eq(notifications, [true])


func test_started_observers_see_the_whole_batch_and_cannot_restart() -> void:
	var maps := ImplementationSet.new(Resource.new())
	var battles := ImplementationSet.new(RefCounted.new())
	var extra := ImplementationSet.new(RefCounted.new())
	var calls: Array[bool] = []
	_host.started.connect(func() -> void:
		calls.append(_host.is_started())
		assert_ne(maps.select(), null)
		assert_ne(battles.select(), null)
		assert_error_code(maps.add(&"late", Resource.new()), ERR_LOCKED)
		assert_error_code(_host.start([extra]), ERR_ALREADY_IN_USE)
	, CONNECT_ONE_SHOT)

	assert_error_code(_host.start([maps, battles]), OK)
	assert_eq(calls, [true])
	assert_eq(extra.select(), null)
	assert_error_code(extra.add(&"still_free", RefCounted.new()), OK)


func test_two_hosts_cannot_adopt_the_same_set() -> void:
	var first := RefCounted.new()
	var second := RefCounted.new()
	var left := ImplementationSet.new(first)
	var right := ImplementationSet.new(second)
	var other := EngineHost.new()

	assert_error_code(_host.start([left]), OK)
	assert_error_code(other.start([right, left]), ERR_ALREADY_IN_USE)
	assert_false(other.is_started())
	assert_eq(right.select(), null)
	assert_error_code(other.start([right]), OK)
	assert_eq(left.select(), first)
	assert_eq(right.select(), second)
	other.free()
	assert_eq(left.select(), first)


func test_host_owns_a_snapshot_and_releases_it_with_the_node() -> void:
	var sets: Array[ImplementationSet] = [ImplementationSet.new(Resource.new())]
	var group: WeakRef = weakref(sets[0])
	assert_error_code(_host.start(sets), OK)
	sets.clear()
	assert_ne(group.get_ref(), null, "调用方清空数组不能丢掉运行中的候选")
	_host.free()
	assert_eq(group.get_ref(), null, "没有其他持有者时应随入口释放")
