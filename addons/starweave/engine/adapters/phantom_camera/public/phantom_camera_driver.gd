# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name PhantomCameraDriver
extends RefCounted
## L3 轻量可选 PhantomCamera2D 适配驱动（零内嵌第三方源码）。
## 已在 Godot 4.8 Standard 实测对接 phantom-camera v0.12.1.1（83f3b1a，MIT）。
## 负责协调 Camera2D 下 PhantomCameraHost 的原生控制权交接（挂起时 set_host_layers(0) + PROCESS_MODE_DISABLED
## 并恢复 Camera2D.top_level 与 offset；接管时恢复原 host_layers 与 process_mode），避免切回 DefaultCameraDriver 后
## 第三方宿主继续覆写默认相机，同时不删除或破坏游戏作者在场景中配置的节点参数。

const DEFAULT_LIMIT := DefaultCameraDriver.DEFAULT_LIMIT
const INT32_MIN := -2147483648
const INT32_MAX := 2147483647
const FOLLOW_MODE_NONE := 0
const FOLLOW_MODE_SIMPLE := 2
# 严格限定于已实测版本 phantom-camera v0.12.1.1（83f3b1a）2D 宿主在 _assign_new_active_pcam 中
# 建立、但在失活路径遗漏断开的两条内部方法回调；适配器绝不触碰游戏作者在宿主子类或其他节点上的自定义连接。
const _UPSTREAM_HOST_INTERNAL_SIGNALS: Dictionary = {
	&"physics_target_changed": &"_check_pcam_physics",
	&"noise_emitted": &"_noise_emitted_2d",
}

var _camera: WeakRef = null
var _phantom_host: WeakRef = null
var _pcam: WeakRef = null
var _target: WeakRef = null

# 记录当前由本驱动挂起的宿主原配置（host_instance_id -> {"layers": int, "process_mode": int}），
# 避免切房换相机或解绑重挂时丢失原 host_layers/process_mode。
var _suspended_hosts: Dictionary = {}
var _host_bind_gen: int = 0
var _pcam_bind_gen: int = 0
var _has_saved_camera_top_level: bool = false
var _saved_camera_top_level: bool = false

var _has_bounds: bool = false
var _bounds: Rect2i = Rect2i()
var _follow_smoothing: float = 0.0
var _zoom: Vector2 = Vector2.ONE

var _shake_intensity: float = 0.0
var _shake_remaining: float = 0.0
var _shake_duration: float = 0.0
var _shake_phase: float = 0.0


## 检测宿主场景树中是否已启用 PhantomCameraManager Autoload。
static func is_plugin_available(tree: SceneTree = null) -> bool:
	var active_tree: SceneTree = tree if (tree != null and is_instance_valid(tree)) else (Engine.get_main_loop() as SceneTree)
	if active_tree == null or active_tree.root == null:
		return false
	return active_tree.root.get_node_or_null("PhantomCameraManager") != null


## 显式登记当前受控的 PhantomCameraHost 节点（可选；不调用时 on_camera_bound 会自动发现 Camera2D 下的首个宿主子节点）。
## 当驱动尚未持有相机控制权（如游戏先以 DefaultCameraDriver 起步）时，登记后会立即保存原配置并将该宿主挂起待机，
## 防止其抢先覆写默认相机；切入本驱动并绑定相机时自动按原配置恢复。
func bind_phantom_host(host: Node) -> Error:
	if not _is_compatible_host(host):
		return ERR_INVALID_PARAMETER
	_prune_dead_suspended_hosts()
	_host_bind_gen += 1
	var gen := _host_bind_gen
	var prev := _resolve_phantom_host()
	if prev != null and prev != host:
		_phantom_host = null
		_suspend_host(prev)
		if _host_bind_gen != gen or not is_instance_valid(host):
			return ERR_UNAVAILABLE
	var cam := _resolve_camera()
	var belongs_to_active_cam := cam != null and (not (host.get_parent() is Camera2D) or host.get_parent() == cam)
	if belongs_to_active_cam:
		_phantom_host = weakref(host)
		_sync_and_resume_host_for_camera(cam, host, gen)
		if _host_bind_gen != gen or not is_instance_valid(host):
			return ERR_UNAVAILABLE
	else:
		_phantom_host = null
		_suspend_host(host)
		if _host_bind_gen != gen or not is_instance_valid(host):
			return ERR_UNAVAILABLE
		_phantom_host = weakref(host)
	return OK


func unbind_phantom_host() -> void:
	_prune_dead_suspended_hosts()
	_host_bind_gen += 1
	var prev := _resolve_phantom_host()
	_phantom_host = null
	if prev != null:
		_suspend_host(prev)


func get_phantom_host() -> Node:
	return _resolve_phantom_host()


## 绑定当前受控的 PhantomCamera2D 节点（采用鸭子类型校验核心方法，不要求编译期引入第三方类名）。
## 仅在本驱动当前持有相机控制权时立即同步缩放、阻尼、边界与目标；待机时仅记录引用，待接管相机时统一同步。
func bind_phantom_camera(pcam: Node2D) -> Error:
	if not _is_compatible_pcam(pcam):
		return ERR_INVALID_PARAMETER
	_pcam_bind_gen += 1
	var gen := _pcam_bind_gen
	var prev := _resolve_pcam()
	if prev != null and prev != pcam:
		_pcam = null
		_reset_pcam_noise(prev)
		if _pcam_bind_gen != gen or not is_instance_valid(pcam):
			return ERR_UNAVAILABLE
	_pcam = weakref(pcam)
	var cam := _resolve_camera()
	if cam != null:
		# 切由 PhantomCamera 承载噪声抖动后立即清空此前回退写入的 Camera2D.offset，防止残留或叠加错位
		if pcam.has_method("emit_noise"):
			cam.offset = Vector2.ZERO
		_sync_state_to_pcam(pcam)
	return OK


func unbind_phantom_camera() -> void:
	_pcam_bind_gen += 1
	var prev := _resolve_pcam()
	_pcam = null
	if prev != null:
		_reset_pcam_noise(prev)
	stop_shake()


func get_phantom_camera() -> Node2D:
	return _resolve_pcam()


func on_camera_bound(camera: Camera2D) -> void:
	if camera == null or not is_instance_valid(camera):
		_camera = null
		return
	var prev_cam := _resolve_camera()
	if prev_cam != null and prev_cam != camera:
		prev_cam.offset = Vector2.ZERO
		if _has_saved_camera_top_level:
			prev_cam.top_level = _saved_camera_top_level
		_has_saved_camera_top_level = false
	if prev_cam != camera or not _has_saved_camera_top_level:
		_saved_camera_top_level = camera.top_level
		_has_saved_camera_top_level = true
	_camera = weakref(camera)

	var host := _adopt_host_for_camera(camera)
	if not is_instance_valid(camera) or _resolve_camera() != camera or _resolve_phantom_host() != host:
		return
	_sync_and_resume_host_for_camera(camera, host, _host_bind_gen)


func on_camera_unbound() -> void:
	stop_shake()
	var host := _resolve_phantom_host()
	if host != null:
		_suspend_host(host)
	var cam := _resolve_camera()
	if cam != null:
		cam.offset = Vector2.ZERO
		if _has_saved_camera_top_level:
			cam.top_level = _saved_camera_top_level
	_has_saved_camera_top_level = false
	_camera = null


func on_target_changed(target: Node2D, snap_immediately: bool) -> void:
	var valid_target: Node2D = target if (target != null and is_instance_valid(target)) else null
	_target = weakref(valid_target) if valid_target != null else null
	if _resolve_camera() == null:
		return
	var pcam := _resolve_pcam()
	if pcam != null:
		_apply_target_to_pcam(pcam, valid_target)
	if snap_immediately and valid_target != null and valid_target.global_position.is_finite():
		snap_to(valid_target.global_position)


func on_follow_smoothing_changed(speed: float) -> void:
	if is_nan(speed) or is_inf(speed) or speed < 0.0:
		return
	_follow_smoothing = speed
	if _resolve_camera() == null:
		return
	var pcam := _resolve_pcam()
	if pcam != null:
		_apply_smoothing_to_pcam(pcam)


func on_zoom_changed(next_zoom: Vector2) -> void:
	if not next_zoom.is_finite() or next_zoom.x <= 0.0 or next_zoom.y <= 0.0:
		return
	_zoom = next_zoom
	if _resolve_camera() == null:
		return
	var pcam := _resolve_pcam()
	if pcam != null:
		pcam.call("set_zoom", _zoom)


func on_bounds_changed(bounds: Rect2i) -> void:
	if bounds.size.x <= 0 or bounds.size.y <= 0:
		return
	var right := bounds.position.x + bounds.size.x
	var bottom := bounds.position.y + bounds.size.y
	if (
		bounds.position.x < INT32_MIN
		or bounds.position.y < INT32_MIN
		or right > INT32_MAX
		or bottom > INT32_MAX
		or right <= bounds.position.x
		or bottom <= bounds.position.y
	):
		return
	_has_bounds = true
	_bounds = bounds
	if _resolve_camera() == null:
		return
	var pcam := _resolve_pcam()
	if pcam != null:
		_apply_bounds_to_pcam(pcam)


func on_bounds_cleared() -> void:
	_has_bounds = false
	_bounds = Rect2i()
	if _resolve_camera() == null:
		return
	var pcam := _resolve_pcam()
	if pcam != null:
		_apply_bounds_to_pcam(pcam)


func snap_to(world_position: Vector2) -> void:
	if not world_position.is_finite():
		return
	var cam := _resolve_camera()
	if cam == null:
		return
	var clamped := _clamp_position_to_bounds(world_position)
	var pcam := _resolve_pcam()
	if pcam != null:
		pcam.global_position = clamped
		# 仅在节点位于场景树且开启跟随（或无 is_following 区分的替身）时调用 teleport_position，避免未入树空管理器报错
		if pcam.has_method("teleport_position") and pcam.is_inside_tree():
			if not pcam.has_method("is_following") or bool(pcam.call("is_following")):
				pcam.call("teleport_position")
		return
	cam.global_position = clamped


func trigger_shake(intensity: float, duration_sec: float) -> void:
	if is_nan(intensity) or is_inf(intensity) or intensity < 0.0:
		return
	if is_nan(duration_sec) or is_inf(duration_sec) or duration_sec <= 0.0:
		return
	var current_amp := 0.0
	if _shake_remaining > 0.0 and _shake_duration > 0.0:
		current_amp = _shake_intensity * (_shake_remaining / _shake_duration)
	_shake_intensity = maxf(current_amp, intensity)
	_shake_remaining = maxf(_shake_remaining, duration_sec)
	_shake_duration = _shake_remaining
	if _resolve_camera() != null:
		_disconnect_stale_host_signals(_resolve_pcam())


func stop_shake() -> void:
	_shake_intensity = 0.0
	_shake_remaining = 0.0
	_shake_duration = 0.0
	_shake_phase = 0.0
	_reset_pcam_noise(_resolve_pcam())
	var cam := _resolve_camera()
	if cam != null:
		cam.offset = Vector2.ZERO


func step(delta: float) -> void:
	if delta < 0.0 or is_nan(delta) or is_inf(delta):
		return
	if _shake_remaining <= 0.0:
		return
	var cam := _resolve_camera()
	if cam == null:
		stop_shake()
		return
	_shake_remaining = maxf(0.0, _shake_remaining - delta)
	if _shake_remaining <= 0.0:
		stop_shake()
		return
	_shake_phase += delta * 47.0
	var decay := _shake_remaining / maxf(0.0001, _shake_duration)
	var amp := _shake_intensity * decay
	var offset := Vector2(sin(_shake_phase) * amp, cos(_shake_phase * 1.37) * amp)
	var pcam := _resolve_pcam()
	if pcam != null and pcam.has_method("emit_noise"):
		# 抖动帧内避免遍历信号连接表：仅对当前受管宿主执行 O(1) 活跃态检查与精确内部回调断链
		var host := _resolve_phantom_host()
		if host != null and host.call("get_active_pcam") != pcam:
			_disconnect_upstream_internal_host_signals(pcam, host)
		pcam.call("emit_noise", Transform2D(0.0, offset))
		return
	cam.offset = offset


static func _is_compatible_host(host: Node) -> bool:
	if host == null or not is_instance_valid(host):
		return false
	return (
		host.has_method("get_active_pcam")
		and host.has_method("get_host_layers")
		and host.has_method("set_host_layers")
	)


static func _find_host_child(cam: Camera2D) -> Node:
	if cam == null or not is_instance_valid(cam):
		return null
	for child in cam.get_children():
		if _is_compatible_host(child):
			return child
	return null


static func _is_compatible_pcam(pcam: Node2D) -> bool:
	if pcam == null or not is_instance_valid(pcam):
		return false
	return (
		pcam.has_method("set_zoom")
		and pcam.has_method("set_follow_target")
		and pcam.has_method("set_limit_left")
		and pcam.has_method("set_limit_top")
		and pcam.has_method("set_limit_right")
		and pcam.has_method("set_limit_bottom")
	)


func _adopt_host_for_camera(cam: Camera2D) -> Node:
	_prune_dead_suspended_hosts()
	var child_host := _find_host_child(cam)
	var bound_host := _resolve_phantom_host()
	if bound_host != null:
		if child_host != null and child_host != bound_host:
			_host_bind_gen += 1
			var gen := _host_bind_gen
			_phantom_host = null
			_suspend_host(bound_host)
			if _host_bind_gen != gen or not is_instance_valid(cam) or not is_instance_valid(child_host):
				return null
			_phantom_host = weakref(child_host)
			return child_host
		if bound_host.get_parent() is Camera2D and bound_host.get_parent() != cam:
			_host_bind_gen += 1
			_phantom_host = null
			_suspend_host(bound_host)
			return null
		return bound_host
	if child_host != null:
		_host_bind_gen += 1
		_phantom_host = weakref(child_host)
		return child_host
	return null


func _suspend_host(host: Node) -> void:
	if host == null or not is_instance_valid(host):
		return
	var prev_active: Variant = host.call("get_active_pcam")
	var hid := host.get_instance_id()
	if not _suspended_hosts.has(hid):
		_suspended_hosts[hid] = {
			"layers": int(host.call("get_host_layers")),
			"process_mode": int(host.process_mode),
		}
	# 先禁 process_mode 再清 host_layers，避免 set_host_layers(0) 同步失活回调释放 host 后写属性崩溃
	host.process_mode = Node.PROCESS_MODE_DISABLED
	host.call("set_host_layers", 0)
	if is_instance_valid(host):
		if prev_active is Node2D and is_instance_valid(prev_active):
			_disconnect_upstream_internal_host_signals(prev_active as Node2D, host)
		var bound_pcam := _resolve_pcam()
		if bound_pcam != null and bound_pcam != prev_active:
			_disconnect_upstream_internal_host_signals(bound_pcam, host)


func _resume_host(host: Node) -> void:
	if host == null or not is_instance_valid(host):
		return
	var hid := host.get_instance_id()
	if not _suspended_hosts.has(hid):
		return
	var saved: Dictionary = _suspended_hosts[hid]
	_suspended_hosts.erase(hid)
	host.process_mode = int(saved["process_mode"]) as Node.ProcessMode
	host.call("set_host_layers", int(saved["layers"]))


func _sync_and_resume_host_for_camera(camera: Camera2D, host: Node, expected_host_gen: int = -1) -> void:
	# 1. 先完整同步 zoom / damping / limits 与最新 follow_target（写目标前自动断开发生失活的陈旧宿主监听），
	#    使宿主唤醒瞬间即可读到最新配置，且当 pcam 暂未激活（隐藏/层不匹配）时目标也已落位，恢复可见后立即生效。
	var pcam := _resolve_pcam()
	if pcam != null:
		if pcam.has_method("emit_noise"):
			camera.offset = Vector2.ZERO
		_sync_state_to_pcam(pcam)
	else:
		camera.zoom = _zoom

	# 2. 复检 camera 与 host 仍然有效且未被回调替换后再唤醒宿主
	if not is_instance_valid(camera) or _resolve_camera() != camera:
		return
	if expected_host_gen >= 0 and _host_bind_gen != expected_host_gen:
		return
	if host != null and is_instance_valid(host) and _resolve_phantom_host() == host:
		_resume_host(host)


static func _disconnect_upstream_internal_host_signals(pcam: Node2D, host: Node) -> void:
	# 精确断开单个失活宿主在 pcam 上残留的上游内部 Callable（O(1)，不遍历连接表，绝不误删宿主子类上的自定义信号连接）。
	if pcam == null or not is_instance_valid(pcam) or host == null or not is_instance_valid(host):
		return
	if not _is_compatible_host(host) or host.call("get_active_pcam") == pcam:
		return
	for sig_name in _UPSTREAM_HOST_INTERNAL_SIGNALS.keys():
		if not pcam.has_signal(sig_name):
			continue
		var method_name: StringName = _UPSTREAM_HOST_INTERNAL_SIGNALS[sig_name]
		if not host.has_method(method_name):
			continue
		var internal_cb := Callable(host, method_name)
		if pcam.is_connected(sig_name, internal_cb):
			pcam.disconnect(sig_name, internal_cb)


static func _disconnect_stale_host_signals(pcam: Node2D) -> void:
	# 在非热路径状态转换（目标变更、抖动起止、噪声复位）清理 pcam 上所有已失活兼容宿主的特定上游内部回调，
	# 仅匹配非自定义且方法名严格等于 _UPSTREAM_HOST_INTERNAL_SIGNALS 的 Callable，保留活跃宿主与全部游戏作者连接。
	if pcam == null or not is_instance_valid(pcam):
		return
	for sig_name in _UPSTREAM_HOST_INTERNAL_SIGNALS.keys():
		if not pcam.has_signal(sig_name):
			continue
		var expected_method: StringName = _UPSTREAM_HOST_INTERNAL_SIGNALS[sig_name]
		for conn in pcam.get_signal_connection_list(sig_name):
			var cb: Callable = conn.get("callable", Callable())
			if not cb.is_valid() or cb.is_custom() or cb.get_method() != expected_method:
				continue
			var listener: Object = cb.get_object()
			if listener is Node and is_instance_valid(listener) and _is_compatible_host(listener as Node):
				if listener.call("get_active_pcam") != pcam:
					pcam.disconnect(sig_name, cb)


func _prune_dead_suspended_hosts() -> void:
	if _suspended_hosts.is_empty():
		return
	var dead_ids: Array = []
	for hid in _suspended_hosts.keys():
		if not is_instance_id_valid(int(hid)):
			dead_ids.append(hid)
	for hid in dead_ids:
		_suspended_hosts.erase(hid)


func _resolve_phantom_host() -> Node:
	if _phantom_host == null:
		return null
	var obj: Variant = _phantom_host.get_ref()
	return (obj as Node) if (obj is Node and is_instance_valid(obj)) else null


func _resolve_pcam() -> Node2D:
	if _pcam == null:
		return null
	var obj: Variant = _pcam.get_ref()
	return (obj as Node2D) if (obj is Node2D and is_instance_valid(obj)) else null


func _resolve_camera() -> Camera2D:
	if _camera == null:
		return null
	var obj: Variant = _camera.get_ref()
	return (obj as Camera2D) if (obj is Camera2D and is_instance_valid(obj)) else null


func _resolve_target() -> Node2D:
	if _target == null:
		return null
	var obj: Variant = _target.get_ref()
	return (obj as Node2D) if (obj is Node2D and is_instance_valid(obj)) else null


func _sync_state_to_pcam(pcam: Node2D) -> void:
	pcam.call("set_zoom", _zoom)
	_apply_smoothing_to_pcam(pcam)
	_apply_bounds_to_pcam(pcam)
	_apply_target_to_pcam(pcam, _resolve_target())


func _apply_target_to_pcam(pcam: Node2D, target: Node2D) -> void:
	if pcam == null or not is_instance_valid(pcam):
		return
	_disconnect_stale_host_signals(pcam)
	if target != null and pcam.has_method("get_follow_mode"):
		if int(pcam.call("get_follow_mode")) == FOLLOW_MODE_NONE:
			pcam.set("follow_mode", FOLLOW_MODE_SIMPLE)
	pcam.call("set_follow_target", target)


func _apply_smoothing_to_pcam(pcam: Node2D) -> void:
	if not pcam.has_method("set_follow_damping"):
		return
	if _follow_smoothing <= 0.0:
		pcam.call("set_follow_damping", false)
		return
	pcam.call("set_follow_damping", true)
	if pcam.has_method("set_follow_damping_value"):
		var damp := clampf(1.0 / _follow_smoothing, 0.001, 10.0)
		pcam.call("set_follow_damping_value", Vector2(damp, damp))


func _apply_bounds_to_pcam(pcam: Node2D) -> void:
	if _has_bounds:
		pcam.call("set_limit_left", _bounds.position.x)
		pcam.call("set_limit_top", _bounds.position.y)
		pcam.call("set_limit_right", _bounds.position.x + _bounds.size.x)
		pcam.call("set_limit_bottom", _bounds.position.y + _bounds.size.y)
	else:
		pcam.call("set_limit_left", -DEFAULT_LIMIT)
		pcam.call("set_limit_top", -DEFAULT_LIMIT)
		pcam.call("set_limit_right", DEFAULT_LIMIT)
		pcam.call("set_limit_bottom", DEFAULT_LIMIT)


func _reset_pcam_noise(pcam: Node2D) -> void:
	if pcam != null and is_instance_valid(pcam) and pcam.has_method("emit_noise"):
		_disconnect_stale_host_signals(pcam)
		pcam.call("emit_noise", Transform2D.IDENTITY)


func _clamp_position_to_bounds(pos: Vector2) -> Vector2:
	if not _has_bounds:
		return pos
	return Vector2(
		clampf(pos.x, float(_bounds.position.x), float(_bounds.position.x + _bounds.size.x)),
		clampf(pos.y, float(_bounds.position.y), float(_bounds.position.y + _bounds.size.y))
	)
