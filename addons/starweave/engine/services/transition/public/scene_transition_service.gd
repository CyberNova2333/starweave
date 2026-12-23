# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name SceneTransitionService
extends CanvasLayer
## 原子防重入场景切换与过渡遮罩服务。
## 严格保证：同时只允许一次切场；新场景实例化或前置校验失败时保留原活动场景、还原遮罩并释放锁。

class _FadeWaiter:
	extends RefCounted

	signal completed(completed_gen: int)

	var gen: int = 0
	var fired: bool = false

	func fire() -> void:
		if fired:
			return
		fired = true
		completed.emit(gen)


signal transition_started(target_label: StringName)
signal transition_finished(target_label: StringName, new_scene: Node)
signal transition_failed(target_label: StringName, error: Error)

var _fade_rect: ColorRect = null
var _transitioning: bool = false
var _deleting: bool = false
var _active_scene: Node = null
var _active_container: Node = null
var _active_tween: Tween = null
var _active_waiter: _FadeWaiter = null
var _pending_waiters: Array[_FadeWaiter] = []
var _transition_gen: int = 0


func _init() -> void:
	layer = 110
	_fade_rect = ColorRect.new()
	_fade_rect.name = "TransitionFadeRect"
	_fade_rect.color = Color(0.0, 0.0, 0.0, 0.0)
	_fade_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_fade_rect)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_deleting = true
		_transition_gen += 1
		if _active_tween != null and _active_tween.is_valid():
			_active_tween.kill()
		_active_tween = null
		_transitioning = false
		# 在节点析构前同步唤醒全部挂起及延迟等待中的协程，杜绝 queue_free()/free() 导致调用方永久挂死
		var cur_waiter := _active_waiter
		_active_waiter = null
		if cur_waiter != null:
			cur_waiter.fire()
		var deferred_list := _pending_waiters.duplicate()
		_pending_waiters.clear()
		for w in deferred_list:
			w.fire()


func _exit_tree() -> void:
	var waiter := _active_waiter
	_active_waiter = null
	_transition_gen += 1
	if _active_tween != null and _active_tween.is_valid():
		_active_tween.kill()
	_active_tween = null
	if not _deleting and _fade_rect != null and is_instance_valid(_fade_rect):
		_fade_rect.color.a = 0.0
		_fade_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_transitioning = false
	if waiter != null:
		if _deleting:
			waiter.fire()
		else:
			# 普通离树使用延迟唤醒避免在 Node::remove_child() 中途重入场景树；同时登记供后续同帧 free() 同步补发
			_pending_waiters.append(waiter)
			waiter.call_deferred(&"fire")


func is_transitioning() -> bool:
	return _transitioning


func get_active_scene() -> Node:
	if not is_instance_valid(_active_scene):
		_active_scene = null
	return _active_scene


func get_fade_alpha() -> float:
	return _fade_rect.color.a if (_fade_rect != null and is_instance_valid(_fade_rect)) else 0.0


## 登记已有初始活动场景（例如游戏启动时自行挂载的首个房间）。
func attach_initial_scene(container: Node, scene_node: Node) -> Error:
	if _deleting or is_queued_for_deletion():
		return ERR_UNAVAILABLE
	if _transitioning:
		return ERR_BUSY
	if not _is_node_alive(container) or not _is_node_alive(scene_node):
		return ERR_INVALID_PARAMETER
	if scene_node.get_parent() != container:
		return ERR_INVALID_PARAMETER
	_active_container = container
	_active_scene = scene_node
	return OK


## 切场到指定 PackedScene。
## 支持可选回调 on_before_activate(new_scene: Node) -> Error：若回调返回非 OK，立即释放新场景并保留原场景。
func transition_to_packed(
	container: Node,
	scene_res: PackedScene,
	target_label: StringName = &"",
	fade_duration_sec: float = 0.0,
	on_before_activate: Callable = Callable()
) -> Dictionary:
	if _deleting or is_queued_for_deletion():
		return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}
	if _transitioning:
		return {"ok": false, "error": ERR_BUSY, "scene": null}
	if not _is_node_alive(container) or not container.is_inside_tree():
		return {"ok": false, "error": ERR_INVALID_PARAMETER, "scene": null}
	if is_nan(fade_duration_sec) or is_inf(fade_duration_sec) or fade_duration_sec < 0.0:
		return {"ok": false, "error": ERR_INVALID_PARAMETER, "scene": null}
	var has_hook := not on_before_activate.is_null()
	if has_hook and not on_before_activate.is_valid():
		return {"ok": false, "error": ERR_INVALID_PARAMETER, "scene": null}
	if not _is_node_alive(_fade_rect):
		return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}
	if scene_res == null or not scene_res.can_instantiate():
		transition_failed.emit(target_label, ERR_CANT_CREATE)
		return {"ok": false, "error": ERR_CANT_CREATE, "scene": null}

	_transition_gen += 1
	var gen := _transition_gen
	_transitioning = true
	_fade_rect.mouse_filter = Control.MOUSE_FILTER_STOP
	transition_started.emit(target_label)

	if not is_instance_valid(self) or _deleting:
		return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}
	if not _is_generation_alive(gen):
		_finalize_interrupted(target_label, gen)
		return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}

	if fade_duration_sec > 0.0 and is_inside_tree():
		var faded_out := await _run_fade(1.0, fade_duration_sec, gen)
		if not is_instance_valid(self) or _deleting:
			return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}
		if not faded_out:
			_finalize_interrupted(target_label, gen)
			return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}
	else:
		_fade_rect.color.a = 1.0

	# 阶段 1：先校验容器存活且未排删，再在容器外实例化并校验新场景，失败绝不移除原活动场景
	if not _is_node_alive(container) or not container.is_inside_tree():
		await _abort_transition(target_label, ERR_UNAVAILABLE, fade_duration_sec, gen)
		return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}

	var candidate := scene_res.instantiate()
	if not is_instance_valid(self) or _deleting:
		_cleanup_uncommitted_candidate(candidate, container)
		return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}
	if not _is_generation_alive(gen):
		_cleanup_uncommitted_candidate(candidate, container)
		if is_instance_valid(self) and not _deleting:
			_finalize_interrupted(target_label, gen)
		return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}
	if candidate == null:
		await _abort_transition(target_label, ERR_CANT_CREATE, fade_duration_sec, gen)
		return {"ok": false, "error": ERR_CANT_CREATE, "scene": null}

	if has_hook:
		if not on_before_activate.is_valid():
			_cleanup_uncommitted_candidate(candidate, container)
			if not is_instance_valid(self) or _deleting:
				return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}
			await _abort_transition(target_label, ERR_UNAVAILABLE, fade_duration_sec, gen)
			return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}
		var hook_res: Variant = on_before_activate.call(candidate)
		if not is_instance_valid(self) or _deleting:
			_cleanup_uncommitted_candidate(candidate, container)
			return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}
		if not _is_generation_alive(gen):
			_cleanup_uncommitted_candidate(candidate, container)
			if is_instance_valid(self) and not _deleting:
				_finalize_interrupted(target_label, gen)
			return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}
		var hook_err: Error = (hook_res as Error) if hook_res is int else ERR_INVALID_DATA
		if hook_err != OK:
			_cleanup_uncommitted_candidate(candidate, container)
			if not is_instance_valid(self) or _deleting:
				return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}
			await _abort_transition(target_label, hook_err, fade_duration_sec, gen)
			return {"ok": false, "error": hook_err, "scene": null}

	if not _is_node_alive(candidate) or candidate.get_parent() != null:
		_cleanup_uncommitted_candidate(candidate, container)
		if not is_instance_valid(self) or _deleting:
			return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}
		await _abort_transition(target_label, ERR_INVALID_DATA, fade_duration_sec, gen)
		return {"ok": false, "error": ERR_INVALID_DATA, "scene": null}

	# 阶段 2：校验容器与候选场景均存活未排删后再替换旧场景并挂载新场景
	if not _is_node_alive(container) or not container.is_inside_tree():
		_cleanup_uncommitted_candidate(candidate, container)
		if not is_instance_valid(self) or _deleting:
			return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}
		await _abort_transition(target_label, ERR_UNAVAILABLE, fade_duration_sec, gen)
		return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}

	var old_scene := get_active_scene()
	var old_parent: Node = null
	if old_scene != null and old_scene != candidate:
		old_parent = old_scene.get_parent()
		if old_parent != null:
			old_parent.remove_child(old_scene)
		if not is_instance_valid(self) or _deleting:
			_restore_old_scene_if_possible(old_scene, old_parent)
			_cleanup_uncommitted_candidate(candidate, container)
			return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}
		# 若移除旧场景的 tree_exiting/_exit_tree 导致当前服务中断、容器失效或候选损坏：
		# 活动场景仍为 old_scene 时尽力插回；若已切换至其他活动场景，则回收已摘除的退休孤立旧场景
		if (
			not _is_generation_alive(gen)
			or not _is_node_alive(container)
			or not container.is_inside_tree()
			or not _is_node_alive(candidate)
			or candidate.get_parent() != null
		):
			if _active_scene == old_scene:
				_restore_old_scene_if_possible(old_scene, old_parent)
			elif _is_node_alive(old_scene) and old_scene.get_parent() == null:
				old_scene.free()
			_cleanup_uncommitted_candidate(candidate, container)
			if not is_instance_valid(self) or _deleting:
				return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}
			if _is_generation_alive(gen):
				await _abort_transition(target_label, ERR_UNAVAILABLE, fade_duration_sec, gen)
			else:
				_finalize_interrupted(target_label, gen)
			return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}

	# 先更新活动引用再入树，避免 candidate._ready() 触发新切场后被旧帧覆写 _active_scene
	_active_container = container
	_active_scene = candidate
	container.add_child(candidate)
	if old_scene != null and old_scene != candidate and is_instance_valid(old_scene):
		old_scene.free()

	if not is_instance_valid(self) or _deleting:
		return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}
	if not _is_generation_alive(gen):
		_finalize_interrupted(target_label, gen)
		return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}

	if fade_duration_sec > 0.0 and is_inside_tree():
		var faded_in := await _run_fade(0.0, fade_duration_sec, gen)
		if not is_instance_valid(self) or _deleting:
			return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}
		if not faded_in:
			_finalize_interrupted(target_label, gen)
			return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}
	else:
		_fade_rect.color.a = 0.0

	if not _is_node_alive(candidate) or not candidate.is_inside_tree():
		if _is_generation_current(gen):
			if _active_scene == candidate:
				_active_scene = null
			_reset_overlay_and_lock()
		transition_failed.emit(target_label, ERR_UNAVAILABLE)
		return {"ok": false, "error": ERR_UNAVAILABLE, "scene": null}

	if _is_generation_current(gen):
		_reset_overlay_and_lock()
	transition_finished.emit(target_label, candidate)
	return {"ok": true, "error": OK, "scene": candidate}


func _abort_transition(target_label: StringName, err: Error, fade_duration_sec: float, gen: int) -> void:
	if _is_generation_alive(gen) and fade_duration_sec > 0.0 and is_inside_tree():
		await _run_fade(0.0, fade_duration_sec, gen)
	if is_instance_valid(self) and not _deleting:
		if _is_generation_current(gen):
			_reset_overlay_and_lock()
		transition_failed.emit(target_label, err)


func _finalize_interrupted(target_label: StringName, gen: int) -> void:
	if is_instance_valid(self) and not _deleting:
		# 仅当仍属于当前世代时才释放锁与遮罩，严禁失效旧世代破坏后续已启动的新切场锁；析构态不发信号
		if _is_generation_current(gen):
			_reset_overlay_and_lock()
		transition_failed.emit(target_label, ERR_UNAVAILABLE)


func _reset_overlay_and_lock() -> void:
	if not _deleting and _fade_rect != null and is_instance_valid(_fade_rect):
		_fade_rect.color.a = 0.0
		_fade_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_transitioning = false


func _is_generation_current(gen: int) -> bool:
	return is_instance_valid(self) and not _deleting and _transition_gen == gen


func _is_generation_alive(gen: int) -> bool:
	return _is_generation_current(gen) and not is_queued_for_deletion() and _is_node_alive(_fade_rect)


static func _is_node_alive(node: Variant) -> bool:
	return is_instance_valid(node) and (node is Node) and not (node as Node).is_queued_for_deletion()


static func _cleanup_uncommitted_candidate(candidate: Variant, container: Variant) -> void:
	if not is_instance_valid(candidate) or not (candidate is Node):
		return
	var cand_node := candidate as Node
	var parent := cand_node.get_parent()
	if parent == null:
		cand_node.free()
	elif is_instance_valid(container) and (container is Node) and parent == container:
		(container as Node).remove_child(cand_node)
		if is_instance_valid(cand_node):
			cand_node.free()


static func _restore_old_scene_if_possible(old_scene: Variant, old_parent: Variant) -> void:
	if (
		is_instance_valid(old_scene)
		and (old_scene is Node)
		and not (old_scene as Node).is_queued_for_deletion()
		and (old_scene as Node).get_parent() == null
		and is_instance_valid(old_parent)
		and (old_parent is Node)
		and (old_parent as Node).is_inside_tree()
	):
		(old_parent as Node).add_child(old_scene as Node)


func _run_fade(target_alpha: float, duration_sec: float, gen: int) -> bool:
	if not _is_generation_alive(gen) or not is_inside_tree():
		return false
	if _active_tween != null and _active_tween.is_valid():
		_active_tween.kill()
	var waiter := _FadeWaiter.new()
	waiter.gen = gen
	_active_waiter = waiter
	var tw := create_tween()
	_active_tween = tw
	tw.tween_property(_fade_rect, "color:a", target_alpha, duration_sec)
	tw.finished.connect(func() -> void: waiter.fire(), CONNECT_ONE_SHOT)
	await waiter.completed
	if not is_instance_valid(self):
		return false
	_pending_waiters.erase(waiter)
	if _active_tween == tw:
		_active_tween = null
	if _active_waiter == waiter:
		_active_waiter = null
	return _is_generation_alive(gen) and is_inside_tree()
