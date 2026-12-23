# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name DialogueManagerDriver
extends RefCounted
## L3 轻量可选 godot-dialogue-manager 适配驱动（零内嵌第三方源码）。
## 已在 Godot 4.8 Standard 实测对接 godot-dialogue-manager v4.3.0（48d7f71，MIT）。
## 严格遵循 ADR-0007 统一暂存提交契约：通过内部 _StagingStateBridge 仅允许 .dialogue 脚本
## 读取当前 staging WorldState / 只读 quest_stages 并经由 ActionCatalog 白名单执行同步动作；
## 任一步动作失败或出现异步挂起表达式时按 Fail-Closed 拒绝，由 DialogueService 丢弃 staging。

const MAX_CHOICES := 32
const MAX_TAGS := 32

class _StagingStateBridge:
	extends RefCounted

	var _staging: WorldState = null
	var _catalog: ActionCatalog = null
	var _quest_stages: Dictionary = {}
	var _sealed: bool = false
	var _bridge_dirty: bool = false
	var _bridge_last_error: Error = OK

	func _init(staging: WorldState, catalog: ActionCatalog, quest_stages: Dictionary) -> void:
		_staging = staging
		_catalog = catalog
		_quest_stages = quest_stages

	func _seal_bridge() -> void:
		_sealed = true
		_staging = null
		_catalog = null
		_quest_stages = {}

	func has_flag(flag_id: String) -> bool:
		return not _sealed and _staging != null and _staging.has_flag(flag_id)

	func get_flag(flag_id: String, default_value: Variant = null) -> Variant:
		if _sealed or _staging == null:
			return default_value
		return _staging.get_flag(flag_id, default_value)

	func get_item_count(item_id: String) -> int:
		if _sealed or _staging == null:
			return 0
		return _staging.get_item_count(item_id)

	func has_item(item_id: String, count: int = 1) -> bool:
		if _sealed or _staging == null or count < 0:
			return false
		return _staging.get_item_count(item_id) >= count

	func get_quest_stage(quest_id: String) -> String:
		if _sealed:
			return ""
		return String(_quest_stages.get(quest_id, ""))

	func is_quest_stage(quest_id: String, stage: String) -> bool:
		if _sealed:
			return false
		return String(_quest_stages.get(quest_id, "")) == stage

	func run_action(action_name: String, params: Dictionary = {}) -> bool:
		if _sealed:
			return false
		if _bridge_last_error != OK:
			return false
		if _catalog == null or _staging == null:
			_bridge_last_error = ERR_UNCONFIGURED
			return false
		var err := _catalog.execute(action_name, params, _staging)
		if err != OK:
			_bridge_last_error = err
			return false
		_bridge_dirty = true
		return true

	func set_flag(flag_id: String, value: Variant) -> bool:
		return run_action("set_flag", {"flag": flag_id, "value": value})

	func clear_flag(flag_id: String) -> bool:
		return run_action("clear_flag", {"flag": flag_id})

	func add_item(item_id: String, count: int = 1) -> bool:
		return run_action("add_item", {"item": item_id, "count": count})

	func remove_item(item_id: String, count: int = 1) -> bool:
		return run_action("remove_item", {"item": item_id, "count": count})


var _injected_manager: WeakRef = null
var _injected_ref_manager: RefCounted = null
var _resources: Dictionary = {} # dialogue_id: String -> Resource (DialogueResource)

var _active: bool = false
var _busy: bool = false
var _session_gen: int = 0
var _active_resource: Resource = null
var _current_line: DialogueLineView = null


## 检测宿主场景树中是否已启用 DialogueManager Autoload。
static func is_plugin_available(tree: SceneTree = null) -> bool:
	return _lookup_autoload_manager(tree) != null


## 显式注入 DialogueManager 实例（传入 null 恢复为自动查找场景树 DialogueManager Autoload）。
func set_dialogue_manager(manager: Object) -> Error:
	if _active or _busy:
		return ERR_BUSY
	if manager == null:
		_injected_manager = null
		_injected_ref_manager = null
		return OK
	if not is_instance_valid(manager) or not manager.has_method("get_next_dialogue_line"):
		return ERR_INVALID_PARAMETER
	if manager is RefCounted:
		_injected_ref_manager = manager as RefCounted
		_injected_manager = null
	else:
		_injected_manager = weakref(manager)
		_injected_ref_manager = null
	return OK


## 将引擎对话 ID 映射到第一方 .dialogue 导入得到的 DialogueResource。
func register_resource(dialogue_id: String, resource: Resource) -> Error:
	if _active or _busy:
		return ERR_BUSY
	var clean_id := dialogue_id.strip_edges()
	if clean_id.is_empty() or clean_id != dialogue_id or resource == null:
		return ERR_INVALID_PARAMETER
	if not _is_compatible_resource(resource):
		return ERR_INVALID_PARAMETER
	_resources[clean_id] = resource
	return OK


func unregister_resource(dialogue_id: String) -> void:
	if _active or _busy:
		return
	_resources.erase(dialogue_id)


func has_resource(dialogue_id: String) -> bool:
	return _resources.has(dialogue_id)


func is_session_active() -> bool:
	return _active


func get_current_line() -> DialogueLineView:
	return _current_line.clone() if _current_line != null else null


## 开启 Dialogue Manager 会话（遵循统一驱动协议，仅在隔离 staging 上执行同步白名单动作）。
func start_session(
	dialogue_id: String,
	cue: String,
	staging: WorldState,
	catalog: ActionCatalog = null,
	quest_stages: Dictionary = {}
) -> Dictionary:
	if _active or _busy:
		return _fail(ERR_BUSY)
	var clean_id := dialogue_id.strip_edges()
	var clean_cue := cue.strip_edges()
	if clean_id.is_empty() or clean_cue.is_empty():
		return _fail(ERR_INVALID_PARAMETER)

	var manager := _resolve_manager()
	if manager == null:
		return _fail(ERR_UNCONFIGURED)
	if not _resources.has(clean_id):
		return _fail(ERR_DOES_NOT_EXIST)

	var resource: Resource = _resources[clean_id]
	if not _resource_has_key(resource, clean_cue, false):
		return _fail(ERR_DOES_NOT_EXIST)

	_busy = true
	var gen := _session_gen
	var step_res := _fetch_line(manager, resource, clean_cue, staging, catalog, quest_stages)
	_busy = false
	if _session_gen != gen:
		return _fail(ERR_UNAVAILABLE)
	if not bool(step_res["ok"]):
		return step_res
	if bool(step_res["ended"]):
		return step_res

	var view := step_res["line"] as DialogueLineView
	_active = true
	_active_resource = resource
	_current_line = view
	return {
		"ok": true,
		"error": OK,
		"ended": false,
		"dirty": bool(step_res["dirty"]),
		"line": view.clone(),
	}


## 推进 Dialogue Manager 会话；失败保持当前会话与当前行不变，由调用方丢弃 staging。
func advance_session(
	choice_index: int,
	staging: WorldState,
	catalog: ActionCatalog = null,
	quest_stages: Dictionary = {}
) -> Dictionary:
	if _busy:
		return _fail(ERR_BUSY)
	if not _active or _current_line == null or _active_resource == null:
		return _fail(ERR_UNAVAILABLE)

	var manager := _resolve_manager()
	if manager == null:
		return _fail(ERR_UNCONFIGURED)

	var target_next := ""
	if _current_line.has_choices():
		if choice_index < 0 or choice_index >= _current_line.choices.size():
			return _fail(ERR_INVALID_PARAMETER)
		var chosen: Dictionary = _current_line.choices[choice_index]
		if not bool(chosen.get("enabled", true)):
			return _fail(ERR_UNAUTHORIZED)
		target_next = String(chosen.get("next_id", "")).strip_edges()
	else:
		if choice_index != -1:
			return _fail(ERR_INVALID_PARAMETER)
		target_next = _current_line.next_id.strip_edges()

	if _is_end_marker(target_next):
		cancel_session()
		return {"ok": true, "error": OK, "ended": true, "dirty": false, "line": null}

	if not _resource_has_key(_active_resource, target_next, true):
		return _fail(ERR_DOES_NOT_EXIST)

	_busy = true
	var gen := _session_gen
	var step_res := _fetch_line(manager, _active_resource, target_next, staging, catalog, quest_stages)
	_busy = false
	if _session_gen != gen or not _active:
		return _fail(ERR_UNAVAILABLE)
	if not bool(step_res["ok"]):
		return step_res
	if bool(step_res["ended"]):
		cancel_session()
		return step_res

	var next_view := step_res["line"] as DialogueLineView
	_current_line = next_view
	return {
		"ok": true,
		"error": OK,
		"ended": false,
		"dirty": bool(step_res["dirty"]),
		"line": next_view.clone(),
	}


func cancel_session() -> void:
	_session_gen += 1
	_active = false
	_active_resource = null
	_current_line = null


func _fetch_line(
	manager: Object,
	resource: Resource,
	key: String,
	staging: WorldState,
	catalog: ActionCatalog,
	quest_stages: Dictionary
) -> Dictionary:
	var bridge := _StagingStateBridge.new(staging, catalog, quest_stages)
	var raw_line: Variant = manager.call("get_next_dialogue_line", resource, key, [bridge])
	var bridge_dirty := bridge._bridge_dirty
	var bridge_err := bridge._bridge_last_error
	# 调用返回后立刻封存桥接对象，阻断任何滞后恢复的异步协程再访问 staging 或 catalog
	bridge._seal_bridge()

	if bridge_err != OK:
		return _fail(bridge_err)
	if raw_line == null:
		return {"ok": true, "error": OK, "ended": true, "dirty": bridge_dirty, "line": null}
	if not _is_compatible_dialogue_line(raw_line):
		# 包含异步 await 挂起返回 GDScriptFunctionState 或上游畸形对象：严格 Fail-Closed
		return _fail(ERR_UNAVAILABLE)

	var view := _convert_line_to_view(raw_line as Object)
	if view == null:
		return _fail(ERR_INVALID_DATA)
	return {"ok": true, "error": OK, "ended": false, "dirty": bridge_dirty, "line": view}


func _resolve_manager() -> Object:
	if _injected_ref_manager != null:
		return _injected_ref_manager
	if _injected_manager != null:
		var obj: Variant = _injected_manager.get_ref()
		if obj is Object and is_instance_valid(obj) and (obj as Object).has_method("get_next_dialogue_line"):
			return obj as Object
		return null
	return _lookup_autoload_manager(null)


static func _lookup_autoload_manager(tree: SceneTree) -> Object:
	var active_tree: SceneTree = tree if (tree != null and is_instance_valid(tree)) else (Engine.get_main_loop() as SceneTree)
	if active_tree == null or active_tree.root == null:
		return null
	var node := active_tree.root.get_node_or_null("DialogueManager")
	if node != null and is_instance_valid(node) and node.has_method("get_next_dialogue_line"):
		return node
	return null


static func _is_compatible_resource(resource: Resource) -> bool:
	var lines_raw: Variant = resource.get("lines")
	return lines_raw is Dictionary and not (lines_raw as Dictionary).is_empty()


static func _resource_has_key(resource: Resource, key: String, allow_stack_return: bool = false) -> bool:
	var clean_key := key.strip_edges()
	if clean_key.is_empty():
		return false
	# 兼容 Dialogue Manager v4 的片段调用栈（"head|return_id"）、"~ cue" 前缀及 "[uid]@key"（内存脚本 uid 可为空如 "@8"）
	var has_return_stack := false
	var head := clean_key
	var pipe_idx := clean_key.find("|")
	if pipe_idx >= 0:
		if not allow_stack_return:
			return false
		head = clean_key.substr(0, pipe_idx).strip_edges()
		var rest := clean_key.substr(pipe_idx + 1).strip_edges()
		if rest.is_empty():
			return false
		for seg in rest.split("|"):
			if seg.strip_edges().is_empty():
				return false
		has_return_stack = true
	if head.begins_with("~ "):
		head = head.substr(2).strip_edges()
	if head.is_empty():
		return false
	if _is_raw_end_token(head):
		return allow_stack_return and has_return_stack
	if "@" in head:
		# 跨资源 UID/路径引用（[uid]@key）仅在会话推进期间由上游跳转产生，入口 cue 必须位于当前已注册资源内
		if not allow_stack_return:
			return false
		var bits := head.split("@")
		if bits.size() != 2:
			return false
		var res_uid := bits[0].strip_edges()
		var sub_key := bits[1].strip_edges()
		if sub_key.is_empty():
			return false
		if _is_raw_end_token(sub_key):
			return has_return_stack
		if not res_uid.is_empty():
			# 跨文件或具名 UID 引用：先检查本地资源，若为其他资源则校验 UID/路径存在性
			var local_cues: Variant = resource.get("cues")
			if local_cues is Dictionary and (local_cues as Dictionary).has(sub_key):
				return true
			var local_lines: Variant = resource.get("lines")
			if local_lines is Dictionary and (local_lines as Dictionary).has(sub_key):
				return true
			var lookup_uri := res_uid if (res_uid.begins_with("uid://") or res_uid.begins_with("res://")) else ("uid://" + res_uid)
			return ResourceLoader.exists(lookup_uri)
		head = sub_key
	var cues_raw: Variant = resource.get("cues")
	if cues_raw is Dictionary and (cues_raw as Dictionary).has(head):
		return true
	var lines_raw: Variant = resource.get("lines")
	if lines_raw is Dictionary and (lines_raw as Dictionary).has(head):
		return true
	return false


static func _is_end_marker(key: String) -> bool:
	var clean := key.strip_edges()
	if clean.is_empty():
		return true
	if "|" in clean:
		return false
	var tail := clean
	if "@" in clean:
		var bits := clean.split("@")
		if bits.size() != 2:
			return false
		tail = bits[1].strip_edges()
	return _is_raw_end_token(tail)


static func _is_raw_end_token(token: String) -> bool:
	return token == "END" or token == "end" or token == "END!" or token == "end!" or token == "-1"


static func _is_compatible_dialogue_line(raw: Variant) -> bool:
	if not (raw is Object):
		return false
	var obj := raw as Object
	if not is_instance_valid(obj):
		return false
	if obj.get_class() == "GDScriptFunctionState":
		return false
	return ("text" in obj) and ("next_id" in obj) and ("responses" in obj)


static func _convert_line_to_view(line_obj: Object) -> DialogueLineView:
	var text_raw: Variant = line_obj.get("text")
	var next_raw: Variant = line_obj.get("next_id")
	var responses_raw: Variant = line_obj.get("responses")
	if not (text_raw is String) or not (responses_raw is Array):
		return null
	if next_raw != null and not (next_raw is String):
		return null

	var view := DialogueLineView.new()
	var id_raw: Variant = line_obj.get("id")
	view.line_id = String(id_raw) if (id_raw is String) else ""
	var char_raw: Variant = line_obj.get("character")
	view.speaker = String(char_raw) if (char_raw is String) else ""
	view.text = String(text_raw)
	view.next_id = String(next_raw) if (next_raw is String) else ""

	var tags_raw: Variant = line_obj.get("tags")
	if tags_raw is PackedStringArray or tags_raw is Array:
		var tags_out: PackedStringArray = PackedStringArray()
		for item in tags_raw:
			if tags_out.size() >= MAX_TAGS:
				break
			if item is String:
				tags_out.append(String(item))
		view.tags = tags_out

	var responses_arr := responses_raw as Array
	if responses_arr.size() > MAX_CHOICES:
		return null
	var visible_idx := 0
	for resp in responses_arr:
		if not (resp is Object) or not is_instance_valid(resp as Object):
			return null
		var robj := resp as Object
		var rtext_raw: Variant = robj.get("text")
		var rnext_raw: Variant = robj.get("next_id")
		if not (rtext_raw is String):
			return null
		if rnext_raw != null and not (rnext_raw is String):
			return null
		var allowed := true
		if "is_allowed" in robj:
			allowed = bool(robj.get("is_allowed"))
		var hide_if_disabled := false
		if "tags" in robj:
			var rtags: Variant = robj.get("tags")
			if (
				(rtags is PackedStringArray and (rtags as PackedStringArray).has("hide_if_disabled"))
				or (rtags is Array and (rtags as Array).has("hide_if_disabled"))
			):
				hide_if_disabled = true
		if hide_if_disabled and not allowed:
			continue
		view.choices.append({
			"index": visible_idx,
			"text": String(rtext_raw),
			"enabled": allowed,
			"next_id": String(rnext_raw) if (rnext_raw is String) else "",
		})
		visible_idx += 1

	return view


static func _fail(err: Error) -> Dictionary:
	return {"ok": false, "error": err, "ended": false, "dirty": false, "line": null}
