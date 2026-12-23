# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends HeadlessTestCase
## 最小装配示例。用两种场景和两种战斗替身验证选择，不实现游戏规则。

class Progress:
	extends RefCounted

	signal recorded(label: StringName)

	var _entries: Array[StringName] = []

	func record(label: StringName) -> void:
		_entries.append(label)
		recorded.emit(label)

	func snapshot() -> Array[StringName]:
		return _entries.duplicate()


class GameFlow:
	extends RefCounted

	var room: Node
	var _progress: Progress
	var _maps: ImplementationSet
	var _battles: ImplementationSet

	func _init(progress: Progress, maps: ImplementationSet, battles: ImplementationSet) -> void:
		_progress = progress
		_maps = maps
		_battles = battles

	func enter(parent: Node, id: StringName = &"") -> Error:
		var scene := _maps.select(id) as PackedScene
		if scene == null:
			return ERR_DOES_NOT_EXIST
		if room != null:
			room.free()
		room = scene.instantiate()
		parent.add_child(room)
		_progress.record(room.name)
		return OK

	func encounter(id: StringName = &"") -> Error:
		var battle := _battles.select(id) as PackedScene
		if battle == null:
			return ERR_DOES_NOT_EXIST
		var instance := battle.instantiate()
		_progress.record(instance.name)
		instance.free()
		return OK


var _game: Node
var _host: EngineHost
var _progress: Progress
var _flow: GameFlow


func before_each() -> void:
	_game = Node.new()
	_host = EngineHost.new()
	_game.add_child(_host)
	(Engine.get_main_loop() as SceneTree).root.add_child(_game)

	var maps := ImplementationSet.new(_scene(&"Village"))
	var battles := ImplementationSet.new(_scene(&"Duel"))
	assert_error_code(maps.add(&"alternate", _scene(&"Cave")), OK)
	assert_error_code(battles.add(&"alternate", _scene(&"Debate")), OK)
	assert_error_code(_host.start([maps, battles]), OK)
	_progress = Progress.new()
	_flow = GameFlow.new(_progress, maps, battles)


func after_each() -> void:
	_game.free()


func test_room_replacement_keeps_the_host_and_progress() -> void:
	assert_true(_host.is_inside_tree())
	var notices: Array[StringName] = []
	_progress.recorded.connect(func(label: StringName) -> void: notices.append(label))

	assert_error_code(_flow.enter(_game), OK)
	var first_room := _flow.room
	first_room.set_meta(&"temporary", true)
	assert_error_code(_flow.enter(_game, &"alternate"), OK)
	assert_false(is_instance_valid(first_room))
	assert_eq(_flow.room.name, &"Cave")
	assert_error_code(_flow.enter(_game), OK)
	assert_eq(_flow.room.name, &"Village")
	assert_false(_flow.room.has_meta(&"temporary"))
	assert_true(_host.is_inside_tree())
	assert_eq(_game.get_child_count(), 2, "主场景只保留入口和当前房间")
	assert_eq(notices, [&"Village", &"Cave", &"Village"])
	notices.clear()
	_progress.snapshot().clear()
	assert_eq(_progress.snapshot(), [&"Village", &"Cave", &"Village"])


func test_encounters_choose_independently_and_keep_the_room() -> void:
	assert_error_code(_flow.enter(_game, &"alternate"), OK)
	var previous := _flow.room
	assert_error_code(_flow.encounter(), OK)
	assert_error_code(_flow.encounter(&"alternate"), OK)
	assert_error_code(_flow.encounter(), OK)
	assert_eq(_flow.room, previous)
	assert_eq(_progress.snapshot(), [&"Cave", &"Duel", &"Debate", &"Duel"])


func test_unknown_choice_keeps_current_room_and_sends_no_notification() -> void:
	assert_error_code(_flow.enter(_game), OK)
	var previous := _flow.room
	var notices: Array[StringName] = []
	_progress.recorded.connect(func(label: StringName) -> void: notices.append(label))
	assert_error_code(_flow.enter(_game, &"missing"), ERR_DOES_NOT_EXIST)
	assert_error_code(_flow.encounter(&"missing"), ERR_DOES_NOT_EXIST)
	assert_eq(_flow.room, previous)
	assert_true(previous.is_inside_tree())
	assert_true(notices.is_empty())
	assert_eq(_progress.snapshot(), [&"Village"])


func _scene(label: StringName) -> PackedScene:
	var root := Node.new()
	root.name = label
	var scene := PackedScene.new()
	assert_error_code(scene.pack(root), OK)
	root.free()
	return scene
