# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name GameRuntime
extends Node
## L4 官方默认装配入口节点（非 Autoload、无全局单例）。
## 挂入游戏常驻主场景后，通过一次 boot(config) 整批锁定 L0 EngineHost 并装配默认 L1–L3 模块，
## 随后直接暴露强类型只读引用供游戏调用；游戏始终保留主场景、切图、暂停、UI 与战败转场控制权。

class _CameraUnbindGuard:
	extends Node
	# 挂于 Services 末位：依托 Godot 逆序析构，在 Modules（ExplorationRunner）归还边界之后、
	# CameraService 析构之前对称调用 unbind_camera()，确保外部相机与第三方驱动（如 PhantomCameraHost）干净交还控制权。
	var camera_service: CameraService = null

	func _notification(what: int) -> void:
		if what == NOTIFICATION_PREDELETE:
			if is_instance_valid(camera_service):
				camera_service.unbind_camera()
			camera_service = null


## 全部 L0–L3 装配与扩展清单锁定完成后发出一次；监听者可立即安全调用所有已启用能力。
signal runtime_booted()

@export_group("Startup")
## 默认关闭，避免 Godot 子节点 _ready() 早于父主场景执行导致来不及注入自定义配置；
## 纯默认零定制工程可勾选为 true 实现无代码启动。
@export var auto_boot_on_ready: bool = false
@export var engine_version: String = "0.1.0"
@export var save_dir: String = "user://saves"
@export_range(1, 9999, 1) var slot_schema_version: int = 1
@export_range(1, 9999, 1) var meta_schema_version: int = 1

@export_group("Optional Features")
@export var enable_virtual_controls: bool = true
@export var enable_audio: bool = true
@export var enable_transition: bool = true
@export var enable_camera: bool = true
@export var enable_dialogue: bool = true
@export var enable_gameplay_flow: bool = true

@export_group("Scene Bindings")
@export var rooms_container_path: NodePath = NodePath()
@export var battles_container_path: NodePath = NodePath()
@export var main_camera_path: NodePath = NodePath()

var _booted: bool = false
var _booting: bool = false
var _deleting: bool = false
var _tree_gen: int = 0
var _last_boot_error: Error = OK
var _boot_diagnostics: Array[Dictionary] = []

var _engine_host: EngineHost = null
var _world_state: WorldState = null
var _meta_profile: MetaProfile = null
var _action_catalog: ActionCatalog = null
var _content_registry: ContentRegistry = null
var _quest_runner: QuestRunner = null
var _save_repository: SaveRepository = null

var _services_root: Node = null
var _modules_root: Node = null

var _focus: FocusStackService = null
var _lifecycle: AppLifecycleService = null
var _input: InputActionService = null
var _virtual_controls: VirtualControlsOverlay = null
var _audio: AudioService = null
var _transition: SceneTransitionService = null
var _camera: CameraService = null
var _dialogue: DialogueService = null

var _exploration: ExplorationRunner = null
var _battle: BattleRunner = null
var _gameplay_flow: GameplayFlowCoordinator = null

var _rooms_container: Node = null
var _battles_container: Node = null
var _main_camera: Camera2D = null

var engine_host: EngineHost:
	get:
		return _engine_host if is_instance_valid(_engine_host) else null

var world_state: WorldState:
	get:
		return _world_state

var meta_profile: MetaProfile:
	get:
		return _meta_profile

var action_catalog: ActionCatalog:
	get:
		return _action_catalog

var content_registry: ContentRegistry:
	get:
		return _content_registry

var quest_runner: QuestRunner:
	get:
		return _quest_runner

var save_repository: SaveRepository:
	get:
		return _save_repository

var focus: FocusStackService:
	get:
		return _focus if is_instance_valid(_focus) else null

var lifecycle: AppLifecycleService:
	get:
		return _lifecycle if is_instance_valid(_lifecycle) else null

var input: InputActionService:
	get:
		return _input if is_instance_valid(_input) else null

var virtual_controls: VirtualControlsOverlay:
	get:
		return _virtual_controls if is_instance_valid(_virtual_controls) else null

var audio: AudioService:
	get:
		return _audio if is_instance_valid(_audio) else null

var transition: SceneTransitionService:
	get:
		return _transition if is_instance_valid(_transition) else null

var camera: CameraService:
	get:
		return _camera if is_instance_valid(_camera) else null

var dialogue: DialogueService:
	get:
		return _dialogue if is_instance_valid(_dialogue) else null

var exploration: ExplorationRunner:
	get:
		return _exploration if is_instance_valid(_exploration) else null

var battle: BattleRunner:
	get:
		return _battle if is_instance_valid(_battle) else null

var gameplay_flow: GameplayFlowCoordinator:
	get:
		return _gameplay_flow if is_instance_valid(_gameplay_flow) else null

var rooms_container: Node:
	get:
		return _rooms_container if is_instance_valid(_rooms_container) else null

var battles_container: Node:
	get:
		return _battles_container if is_instance_valid(_battles_container) else null

var main_camera: Camera2D:
	get:
		return _main_camera if is_instance_valid(_main_camera) else null


func _ready() -> void:
	if auto_boot_on_ready and not _booted and not _booting and not _deleting:
		boot()


func _exit_tree() -> void:
	_tree_gen += 1


func _enter_tree() -> void:
	# 临时离树重挂后恢复 L2 输入链路监听（InputActionService / VirtualControlsOverlay 在 _exit_tree 中主动解绑）。
	if not _booted or _deleting or is_queued_for_deletion() or not is_inside_tree():
		return
	if _is_live_node(_input) and _is_live_node(_focus):
		var life_ref: AppLifecycleService = _lifecycle if _is_live_node(_lifecycle) else null
		_input.bind_services(_focus, life_ref)
	# bind_services 可能同步发出 state_cleared；回调后须复检自身与子节点存活与在树态，防止离树残留悬挂连接。
	if not is_instance_valid(self) or _deleting or is_queued_for_deletion() or not is_inside_tree():
		return
	if _is_live_node(_virtual_controls) and _is_live_node(_input):
		_virtual_controls.bind_input_service(_input)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_deleting = true


func is_booted() -> bool:
	return _booted


func get_last_boot_error() -> Error:
	return _last_boot_error


func get_boot_diagnostics() -> Array[Dictionary]:
	return _boot_diagnostics.duplicate(true)


## 执行一次性整批启动与依赖接线。
## - 阶段 1 预检与阶段 2 EngineHost.start 失败均零副作用，可修正配置后重试；
## - 阶段 3 锁后绑定失败时回收本次新建节点且不标记 booted、不发射 runtime_booted；
## - 成功启动后重复调用统一返回 ERR_ALREADY_IN_USE。
func boot(config: RuntimeBootConfig = null) -> Error:
	if _booting:
		return ERR_BUSY
	if _deleting or is_queued_for_deletion() or not is_inside_tree():
		return ERR_UNAVAILABLE
	if _booted:
		return ERR_ALREADY_IN_USE

	_booting = true
	_boot_diagnostics.clear()
	var start_tree_gen := _tree_gen
	var cfg := config if config != null else RuntimeBootConfig.new()
	var err := _run_boot_sequence(cfg, start_tree_gen)
	if is_instance_valid(self):
		_last_boot_error = err
		_booting = false
		if err == OK and _booted:
			runtime_booted.emit()
	return err


func _run_boot_sequence(cfg: RuntimeBootConfig, start_tree_gen: int) -> Error:
	# === 阶段 1：可逆预检（不创建子节点、不锁定 EngineHost、不改动既有节点状态） ===
	var opt_vc := _resolve_bool_option(cfg.enable_virtual_controls, enable_virtual_controls, "enable_virtual_controls")
	if not bool(opt_vc["ok"]):
		return _fail_boot(ERR_INVALID_PARAMETER, "config", "INVALID_OPTION", String(opt_vc["message"]))
	var opt_audio := _resolve_bool_option(cfg.enable_audio, enable_audio, "enable_audio")
	if not bool(opt_audio["ok"]):
		return _fail_boot(ERR_INVALID_PARAMETER, "config", "INVALID_OPTION", String(opt_audio["message"]))
	var opt_trans := _resolve_bool_option(cfg.enable_transition, enable_transition, "enable_transition")
	if not bool(opt_trans["ok"]):
		return _fail_boot(ERR_INVALID_PARAMETER, "config", "INVALID_OPTION", String(opt_trans["message"]))
	var opt_cam := _resolve_bool_option(cfg.enable_camera, enable_camera, "enable_camera")
	if not bool(opt_cam["ok"]):
		return _fail_boot(ERR_INVALID_PARAMETER, "config", "INVALID_OPTION", String(opt_cam["message"]))
	var opt_dlg := _resolve_bool_option(cfg.enable_dialogue, enable_dialogue, "enable_dialogue")
	if not bool(opt_dlg["ok"]):
		return _fail_boot(ERR_INVALID_PARAMETER, "config", "INVALID_OPTION", String(opt_dlg["message"]))
	var opt_flow := _resolve_bool_option(cfg.enable_gameplay_flow, enable_gameplay_flow, "enable_gameplay_flow")
	if not bool(opt_flow["ok"]):
		return _fail_boot(ERR_INVALID_PARAMETER, "config", "INVALID_OPTION", String(opt_flow["message"]))

	var use_vc := bool(opt_vc["value"])
	var use_audio := bool(opt_audio["value"])
	var use_trans := bool(opt_trans["value"])
	var use_cam := bool(opt_cam["value"])
	var use_dlg := bool(opt_dlg["value"])
	var use_flow := bool(opt_flow["value"])

	var opt_slot_ver := _resolve_version_option(cfg.slot_schema_version, slot_schema_version, "slot_schema_version")
	if not bool(opt_slot_ver["ok"]):
		return _fail_boot(ERR_INVALID_PARAMETER, "config", "INVALID_SCHEMA_VERSION", String(opt_slot_ver["message"]))
	var opt_meta_ver := _resolve_version_option(cfg.meta_schema_version, meta_schema_version, "meta_schema_version")
	if not bool(opt_meta_ver["ok"]):
		return _fail_boot(ERR_INVALID_PARAMETER, "config", "INVALID_SCHEMA_VERSION", String(opt_meta_ver["message"]))
	var eff_slot_ver := int(opt_slot_ver["value"])
	var eff_meta_ver := int(opt_meta_ver["value"])

	var cfg_check_err := _validate_extension_options(cfg, use_cam, use_dlg)
	if cfg_check_err != OK:
		return cfg_check_err

	var rooms_res := _resolve_container_candidate(cfg.rooms_container, rooms_container_path, "Rooms", "rooms_container")
	if not bool(rooms_res["ok"]):
		return _fail_boot(rooms_res["error"] as Error, "bindings", "INVALID_ROOMS_CONTAINER", String(rooms_res["message"]))
	var battles_res := _resolve_container_candidate(cfg.battles_container, battles_container_path, "Battles", "battles_container")
	if not bool(battles_res["ok"]):
		return _fail_boot(battles_res["error"] as Error, "bindings", "INVALID_BATTLES_CONTAINER", String(battles_res["message"]))

	var resolved_rooms: Node = rooms_res["node"]
	var resolved_battles: Node = battles_res["node"]
	if resolved_rooms != null and resolved_battles != null and resolved_rooms == resolved_battles:
		return _fail_boot(ERR_INVALID_PARAMETER, "bindings", "CONTAINER_COLLISION", "rooms_container 与 battles_container 不能指向同一节点。")

	var cam_res := _resolve_camera_candidate(cfg.main_camera, main_camera_path, use_cam)
	if not bool(cam_res["ok"]):
		return _fail_boot(cam_res["error"] as Error, "bindings", "INVALID_MAIN_CAMERA", String(cam_res["message"]))
	var resolved_camera: Camera2D = cam_res["node"]
	if resolved_camera != null:
		if (resolved_rooms == null and resolved_camera.is_ancestor_of(self)) or (resolved_rooms != null and (resolved_rooms == resolved_camera or resolved_camera.is_ancestor_of(resolved_rooms))):
			return _fail_boot(ERR_INVALID_PARAMETER, "bindings", "CAMERA_CONTAINER_COLLISION", "rooms_container 不能与 main_camera 重合或位于其子树下。")
		if (resolved_battles == null and resolved_camera.is_ancestor_of(self)) or (resolved_battles != null and (resolved_battles == resolved_camera or resolved_camera.is_ancestor_of(resolved_battles))):
			return _fail_boot(ERR_INVALID_PARAMETER, "bindings", "CAMERA_CONTAINER_COLLISION", "battles_container 不能与 main_camera 重合或位于其子树下。")

	# 1.2 校验存档后端配置（仅原始空字符串沿用默认，拒绝纯空白或前后空白静默降级）
	var eff_save_dir := save_dir if cfg.save_dir.is_empty() else cfg.save_dir
	var storage_set: ImplementationSet = cfg.save_storage_set
	if storage_set == null:
		if eff_save_dir.is_empty() or eff_save_dir.strip_edges() != eff_save_dir:
			return _fail_boot(ERR_INVALID_PARAMETER, "save", "INVALID_SAVE_DIR", "无效的存档根目录：%s" % eff_save_dir)
		var local_storage := LocalFileSaveStorage.new(eff_save_dir)
		if not local_storage.is_configured():
			return _fail_boot(ERR_INVALID_PARAMETER, "save", "INVALID_SAVE_DIR", "无效的存档根目录：%s" % eff_save_dir)
		storage_set = ImplementationSet.new(local_storage)

	# 1.3 加载并校验内容与玩家内容包（仅原始空字符串沿用默认版本号）
	var eff_engine_ver := engine_version if cfg.engine_version.is_empty() else cfg.engine_version
	var pack_result := PackLoader.new().load_packs(
		eff_engine_ver,
		cfg.base_definitions,
		cfg.base_resources,
		cfg.pack_paths,
		cfg.open_override_targets,
		cfg.open_resource_targets
	)
	if pack_result == null or not pack_result.ok:
		var pack_err: Error = pack_result.error if pack_result != null else ERR_CANT_CREATE
		if pack_result != null and not pack_result.diagnostics.is_empty():
			for diag in pack_result.diagnostics:
				_boot_diagnostics.append(diag.duplicate(true))
		else:
			_append_diagnostic("content", "PACK_LOAD_FAILED", "内容与玩家包加载失败。")
		return pack_err
	var staged_registry: ContentRegistry = pack_result.registry

	# 1.4 构建 ActionCatalog、WorldState、MetaProfile 与 QuestRunner
	var staged_catalog := ActionCatalog.new()
	if cfg.register_builtin_actions:
		var builtin_err := staged_catalog.register_builtin_actions()
		if builtin_err != OK:
			return _fail_boot(builtin_err, "actions", "BUILTIN_ACTIONS_FAILED", "注册内置领域动作失败。")
	for idx in range(cfg.custom_actions.size()):
		var raw_entry: Variant = cfg.custom_actions[idx]
		if not (raw_entry is Dictionary):
			return _fail_boot(ERR_INVALID_PARAMETER, "actions", "INVALID_CUSTOM_ACTION", "custom_actions[%d] 必须为字典。" % idx)
		var entry: Dictionary = raw_entry
		var act_name: Variant = entry.get("name", null)
		var act_schema: Variant = entry.get("schema", null)
		var act_handler: Variant = entry.get("handler", null)
		if not (act_name is String) or not (act_schema is Dictionary) or not (act_handler is Callable):
			return _fail_boot(ERR_INVALID_PARAMETER, "actions", "INVALID_CUSTOM_ACTION", "custom_actions[%d] 缺少有效的 name/schema/handler 字段。" % idx)
		var reg_err := staged_catalog.register_action(String(act_name), act_schema as Dictionary, act_handler as Callable)
		if reg_err != OK:
			return _fail_boot(reg_err, "actions", "REGISTER_CUSTOM_ACTION_FAILED", "注册自定义动作失败：%s" % String(act_name))
	if cfg.seal_action_catalog:
		staged_catalog.seal()

	var staged_world := WorldState.new()
	var staged_meta := MetaProfile.new()
	var staged_quests := QuestRunner.new(staged_world, staged_catalog)
	var quest_err := staged_quests.load_from_registry(staged_registry)
	if quest_err != OK:
		return _fail_boot(quest_err, "quests", "LOAD_QUESTS_FAILED", "从 ContentRegistry 加载任务定义失败。")

	# === 阶段 2：构建默认扩展清单并经单一 EngineHost 整批原子锁定 ===
	var cam_set: ImplementationSet = null
	if use_cam:
		cam_set = cfg.camera_driver_set if cfg.camera_driver_set != null else ImplementationSet.new(DefaultCameraDriver.new())
	var dlg_set: ImplementationSet = null
	if use_dlg:
		dlg_set = cfg.dialogue_driver_set if cfg.dialogue_driver_set != null else ImplementationSet.new(DeclarativeDialogueDriver.new(staged_registry))
	var exp_set: ImplementationSet = cfg.exploration_mode_set if cfg.exploration_mode_set != null else ImplementationSet.new(TopDownExplorationMode.new())
	var bat_mode_set: ImplementationSet = cfg.battle_mode_set if cfg.battle_mode_set != null else ImplementationSet.new(BulletTurnBattleSession.new())
	var dmg_set: ImplementationSet = cfg.damage_formula_set if cfg.damage_formula_set != null else ImplementationSet.new(DamageFormulaPolicy.new())
	var settle_set: ImplementationSet = cfg.settlement_policy_set if cfg.settlement_policy_set != null else ImplementationSet.new(BattleSettlementPolicy.new())

	var all_sets: Array[ImplementationSet] = [storage_set]
	if cam_set != null:
		all_sets.append(cam_set)
	if dlg_set != null:
		all_sets.append(dlg_set)
	all_sets.append(exp_set)
	all_sets.append(bat_mode_set)
	all_sets.append(dmg_set)
	all_sets.append(settle_set)

	# 使用非类型化 Array，防止回调提前释放新建节点后在回滚遍历赋值时触发强类型 previously freed 报错中断清理。
	var created_nodes: Array = []
	var staged_host := EngineHost.new()
	staged_host.name = "EngineHost"
	add_child(staged_host)
	created_nodes.append(staged_host)

	var host_err := staged_host.start(all_sets)
	if host_err != OK:
		GameRuntime._rollback_boot(created_nodes)
		return GameRuntime._fail_boot_if_alive(self, host_err, "host", "ENGINE_HOST_START_FAILED", "EngineHost 整批锁定扩展清单失败。")
	if not GameRuntime._is_boot_intact(self, start_tree_gen, [staged_host, resolved_rooms, resolved_battles, resolved_camera]):
		GameRuntime._rollback_boot(created_nodes)
		return GameRuntime._fail_boot_if_alive(self, ERR_UNAVAILABLE, "host", "DETACHED_DURING_BOOT", "启动过程中节点离树、重挂或失效，已中止装配。")

	# === 阶段 3：锁后契约核验、场景子节点装配与全部依赖接线 ===
	var default_storage := storage_set.select(&"")
	if not SaveStorageContract.is_valid_backend(default_storage):
		GameRuntime._rollback_boot(created_nodes)
		return _fail_boot(ERR_INVALID_DATA, "save", "INVALID_STORAGE_BACKEND", "save_storage_set 默认实现不满足 SaveStorageContract。")
	var staged_save_repo := SaveRepository.new(storage_set, eff_slot_ver, eff_meta_ver)

	# 3.1 按需补齐内置默认容器与相机（保持默认容器在树前部，使逆序析构时 Modules 先于 Services 与容器清理）
	var builtin_cam: Variant = get_node_or_null("MainCamera")
	if resolved_rooms == null:
		resolved_rooms = Node2D.new()
		resolved_rooms.name = "Rooms"
		add_child(resolved_rooms)
		move_child(resolved_rooms, 0)
		created_nodes.append(resolved_rooms)
	if resolved_battles == null:
		resolved_battles = Node2D.new()
		resolved_battles.name = "Battles"
		add_child(resolved_battles)
		move_child(resolved_battles, mini(1, get_child_count() - 1))
		created_nodes.append(resolved_battles)
	if use_cam and resolved_camera == null:
		resolved_camera = Camera2D.new()
		resolved_camera.name = "MainCamera"
		add_child(resolved_camera)
		move_child(resolved_camera, mini(2, get_child_count() - 1))
		created_nodes.append(resolved_camera)

	# 3.2 创建 L2 服务节点群
	var services_root := Node.new()
	services_root.name = "Services"
	add_child(services_root)
	created_nodes.append(services_root)

	var staged_focus := FocusStackService.new()
	staged_focus.name = "FocusStackService"
	services_root.add_child(staged_focus)

	var staged_lifecycle := AppLifecycleService.new()
	staged_lifecycle.name = "AppLifecycleService"
	services_root.add_child(staged_lifecycle)

	var staged_input := InputActionService.new()
	staged_input.name = "InputActionService"
	services_root.add_child(staged_input)
	staged_input.bind_services(staged_focus, staged_lifecycle)

	var staged_vc: VirtualControlsOverlay = null
	if use_vc:
		staged_vc = VirtualControlsOverlay.new()
		staged_vc.name = "VirtualControlsOverlay"
		services_root.add_child(staged_vc)
		staged_vc.bind_input_service(staged_input)

	var staged_audio: AudioService = null
	if use_audio:
		staged_audio = AudioService.new()
		staged_audio.name = "AudioService"
		services_root.add_child(staged_audio)

	var staged_transition: SceneTransitionService = null
	if use_trans:
		staged_transition = SceneTransitionService.new()
		staged_transition.name = "SceneTransitionService"
		services_root.add_child(staged_transition)

	var staged_camera: CameraService = null
	if use_cam:
		staged_camera = CameraService.new()
		staged_camera.name = "CameraService"
		services_root.add_child(staged_camera)
		var cam_bind_err := staged_camera.bind_driver_set(cam_set, cfg.initial_camera_driver_id)
		if cam_bind_err != OK:
			GameRuntime._rollback_boot(created_nodes)
			return GameRuntime._fail_boot_if_alive(self, cam_bind_err, "camera", "CAMERA_DRIVER_BIND_FAILED", "绑定相机驱动候选清单失败。")

	var staged_dialogue: DialogueService = null
	if use_dlg:
		staged_dialogue = DialogueService.new()
		staged_dialogue.name = "DialogueService"
		services_root.add_child(staged_dialogue)
		var dlg_bind_err := staged_dialogue.bind_driver_set(dlg_set, cfg.initial_dialogue_driver_id)
		if dlg_bind_err != OK:
			GameRuntime._rollback_boot(created_nodes)
			return GameRuntime._fail_boot_if_alive(self, dlg_bind_err, "dialogue", "DIALOGUE_DRIVER_BIND_FAILED", "绑定对话驱动候选清单失败。")
		var dlg_cfg_err := staged_dialogue.configure(staged_registry, staged_world, staged_catalog, staged_quests, staged_focus)
		if dlg_cfg_err != OK:
			GameRuntime._rollback_boot(created_nodes)
			return GameRuntime._fail_boot_if_alive(self, dlg_cfg_err, "dialogue", "DIALOGUE_CONFIGURE_FAILED", "配置对话服务失败。")

	if use_cam:
		# 置于 Services 末位：永久销毁时先于 CameraService 析构、晚于 Modules（ExplorationRunner）析构，对称解绑外部相机。
		var cam_unbind_guard := _CameraUnbindGuard.new()
		cam_unbind_guard.name = "CameraUnbindGuard"
		cam_unbind_guard.camera_service = staged_camera
		services_root.add_child(cam_unbind_guard)

	# 3.3 创建 L3 玩法模块节点群（置于 Services 之后，保证销毁时 Modules 先于 Services 退场）
	var modules_root := Node.new()
	modules_root.name = "Modules"
	add_child(modules_root)
	created_nodes.append(modules_root)

	var staged_exp := ExplorationRunner.new()
	staged_exp.name = "ExplorationRunner"
	modules_root.add_child(staged_exp)
	var exp_bind_err := staged_exp.bind_mode_set(exp_set, cfg.default_exploration_mode_id)
	if exp_bind_err != OK:
		GameRuntime._rollback_boot(created_nodes)
		return GameRuntime._fail_boot_if_alive(self, exp_bind_err, "exploration", "EXPLORATION_MODE_BIND_FAILED", "绑定探索玩法候选清单失败。")
	var exp_cfg_err := staged_exp.configure(
		resolved_rooms,
		staged_world,
		staged_input,
		staged_focus,
		staged_lifecycle,
		staged_transition,
		staged_camera,
		staged_audio
	)
	if exp_cfg_err != OK:
		GameRuntime._rollback_boot(created_nodes)
		return GameRuntime._fail_boot_if_alive(self, exp_cfg_err, "exploration", "EXPLORATION_CONFIGURE_FAILED", "配置探索协调器失败。")

	var staged_battle := BattleRunner.new()
	staged_battle.name = "BattleRunner"
	modules_root.add_child(staged_battle)
	var bat_mode_err := staged_battle.bind_battle_mode_set(bat_mode_set, cfg.default_battle_mode_id)
	if bat_mode_err != OK:
		GameRuntime._rollback_boot(created_nodes)
		return GameRuntime._fail_boot_if_alive(self, bat_mode_err, "combat", "BATTLE_MODE_BIND_FAILED", "绑定战斗玩法候选清单失败。")
	var dmg_err := staged_battle.bind_damage_formula_set(dmg_set, cfg.default_damage_formula_id)
	if dmg_err != OK:
		GameRuntime._rollback_boot(created_nodes)
		return GameRuntime._fail_boot_if_alive(self, dmg_err, "combat", "DAMAGE_FORMULA_BIND_FAILED", "绑定伤害公式候选清单失败。")
	var settle_err := staged_battle.bind_settlement_policy_set(settle_set, cfg.default_settlement_policy_id)
	if settle_err != OK:
		GameRuntime._rollback_boot(created_nodes)
		return GameRuntime._fail_boot_if_alive(self, settle_err, "combat", "SETTLEMENT_POLICY_BIND_FAILED", "绑定战斗结算策略候选清单失败。")
	var bat_cfg_err := staged_battle.configure(
		resolved_battles,
		staged_world,
		staged_input,
		staged_focus,
		staged_lifecycle,
		staged_catalog,
		staged_audio
	)
	if bat_cfg_err != OK:
		GameRuntime._rollback_boot(created_nodes)
		return GameRuntime._fail_boot_if_alive(self, bat_cfg_err, "combat", "BATTLE_CONFIGURE_FAILED", "配置战斗协调器失败。")

	var staged_flow: GameplayFlowCoordinator = null
	if use_flow:
		staged_flow = GameplayFlowCoordinator.new()
		staged_flow.name = "GameplayFlowCoordinator"
		modules_root.add_child(staged_flow)
		var flow_cfg_err := staged_flow.configure(staged_exp, staged_battle)
		if flow_cfg_err != OK:
			GameRuntime._rollback_boot(created_nodes)
			return GameRuntime._fail_boot_if_alive(self, flow_cfg_err, "gameplay_flow", "GAMEPLAY_FLOW_CONFIGURE_FAILED", "配置遭遇流程协调器失败。")

	var required_live: Array = [
		staged_host,
		services_root,
		modules_root,
		staged_focus,
		staged_lifecycle,
		staged_input,
		staged_vc,
		staged_audio,
		staged_transition,
		staged_camera,
		staged_dialogue,
		staged_exp,
		staged_battle,
		staged_flow,
		resolved_rooms,
		resolved_battles,
		resolved_camera,
	]
	if not GameRuntime._is_boot_intact(self, start_tree_gen, required_live):
		GameRuntime._rollback_boot(created_nodes)
		return GameRuntime._fail_boot_if_alive(self, ERR_UNAVAILABLE, "boot", "DETACHED_DURING_BOOT", "装配子节点期间节点离树、重挂或失效，已中止装配。")

	# 3.4 全部清单与配置校验均通过后，再绑定外部相机与自动注入声明式对话驱动内容索引，避免失败回滚残留外部副作用
	if use_cam:
		if resolved_camera.zoom.is_finite() and resolved_camera.zoom.x > 0.0 and resolved_camera.zoom.y > 0.0:
			staged_camera.set_zoom(resolved_camera.zoom)
			if not GameRuntime._is_boot_intact(self, start_tree_gen, required_live):
				GameRuntime._rollback_boot(created_nodes, staged_camera)
				return GameRuntime._fail_boot_if_alive(self, ERR_UNAVAILABLE, "camera", "DETACHED_DURING_BOOT", "同步相机缩放期间节点离树、重挂或失效，已中止装配。")
		var bind_cam_err := staged_camera.bind_camera(resolved_camera)
		if bind_cam_err != OK:
			GameRuntime._rollback_boot(created_nodes, staged_camera)
			return GameRuntime._fail_boot_if_alive(self, bind_cam_err, "camera", "CAMERA_BIND_FAILED", "绑定主相机失败。")
		if not GameRuntime._is_boot_intact(self, start_tree_gen, required_live):
			GameRuntime._rollback_boot(created_nodes, staged_camera)
			return GameRuntime._fail_boot_if_alive(self, ERR_UNAVAILABLE, "camera", "DETACHED_DURING_BOOT", "绑定相机期间节点离树、重挂或失效，已中止装配。")

	if use_dlg:
		var dlg_default_drv := dlg_set.select(&"")
		if dlg_default_drv is DeclarativeDialogueDriver:
			(dlg_default_drv as DeclarativeDialogueDriver).set_registry(staged_registry)
		var dlg_initial_drv := dlg_set.select(cfg.initial_dialogue_driver_id)
		if dlg_initial_drv is DeclarativeDialogueDriver and dlg_initial_drv != dlg_default_drv:
			(dlg_initial_drv as DeclarativeDialogueDriver).set_registry(staged_registry)

	# 3.5 停用未被使用的预制 MainCamera，避免双 Camera2D 冲突
	if is_instance_valid(builtin_cam) and (builtin_cam is Camera2D) and (not use_cam or builtin_cam != resolved_camera):
		(builtin_cam as Camera2D).enabled = false

	# === 阶段 4：原子发布全部内部引用 ===
	_engine_host = staged_host
	_world_state = staged_world
	_meta_profile = staged_meta
	_action_catalog = staged_catalog
	_content_registry = staged_registry
	_quest_runner = staged_quests
	_save_repository = staged_save_repo

	_services_root = services_root
	_modules_root = modules_root

	_focus = staged_focus
	_lifecycle = staged_lifecycle
	_input = staged_input
	_virtual_controls = staged_vc
	_audio = staged_audio
	_transition = staged_transition
	_camera = staged_camera
	_dialogue = staged_dialogue

	_exploration = staged_exp
	_battle = staged_battle
	_gameplay_flow = staged_flow

	_rooms_container = resolved_rooms
	_battles_container = resolved_battles
	_main_camera = resolved_camera
	_booted = true
	return OK


func _validate_extension_options(cfg: RuntimeBootConfig, use_cam: bool, use_dlg: bool) -> Error:
	if not use_cam and (cfg.camera_driver_set != null or not cfg.initial_camera_driver_id.is_empty()):
		return _fail_boot(ERR_INVALID_PARAMETER, "config", "CAMERA_DISABLED_CONFLICT", "已关闭相机服务时不得配置 camera_driver_set 或 initial_camera_driver_id。")
	if not use_dlg and (cfg.dialogue_driver_set != null or not cfg.initial_dialogue_driver_id.is_empty()):
		return _fail_boot(ERR_INVALID_PARAMETER, "config", "DIALOGUE_DISABLED_CONFLICT", "已关闭对话服务时不得配置 dialogue_driver_set 或 initial_dialogue_driver_id。")
	if cfg.camera_driver_set == null and not cfg.initial_camera_driver_id.is_empty():
		return _fail_boot(ERR_INVALID_PARAMETER, "config", "MISSING_DRIVER_SET", "未提供 camera_driver_set 时不得指定非空 initial_camera_driver_id。")
	if cfg.dialogue_driver_set == null and not cfg.initial_dialogue_driver_id.is_empty():
		return _fail_boot(ERR_INVALID_PARAMETER, "config", "MISSING_DRIVER_SET", "未提供 dialogue_driver_set 时不得指定非空 initial_dialogue_driver_id。")
	if cfg.exploration_mode_set == null and not cfg.default_exploration_mode_id.is_empty():
		return _fail_boot(ERR_INVALID_PARAMETER, "config", "MISSING_MODE_SET", "未提供 exploration_mode_set 时不得指定非空 default_exploration_mode_id。")
	if cfg.battle_mode_set == null and not cfg.default_battle_mode_id.is_empty():
		return _fail_boot(ERR_INVALID_PARAMETER, "config", "MISSING_MODE_SET", "未提供 battle_mode_set 时不得指定非空 default_battle_mode_id。")
	if cfg.damage_formula_set == null and not cfg.default_damage_formula_id.is_empty():
		return _fail_boot(ERR_INVALID_PARAMETER, "config", "MISSING_FORMULA_SET", "未提供 damage_formula_set 时不得指定非空 default_damage_formula_id。")
	if cfg.settlement_policy_set == null and not cfg.default_settlement_policy_id.is_empty():
		return _fail_boot(ERR_INVALID_PARAMETER, "config", "MISSING_POLICY_SET", "未提供 settlement_policy_set 时不得指定非空 default_settlement_policy_id。")
	return OK


func _resolve_container_candidate(
	override_node: Variant,
	export_path: NodePath,
	builtin_name: String,
	label: String
) -> Dictionary:
	if typeof(override_node) == TYPE_OBJECT:
		if not is_instance_valid(override_node) or not (override_node is Node):
			return {"ok": false, "error": ERR_INVALID_PARAMETER, "message": "%s 必须为存活节点。" % label}
		var node := override_node as Node
		if node.is_queued_for_deletion() or not node.is_inside_tree() or node.get_tree() != get_tree():
			return {"ok": false, "error": ERR_UNAVAILABLE, "message": "%s 必须位于当前场景树中且未被排删。" % label}
		if node == self:
			return {"ok": false, "error": ERR_INVALID_PARAMETER, "message": "%s 不能指向 GameRuntime 自身。" % label}
		return {"ok": true, "node": node}

	if not export_path.is_empty():
		var found := get_node_or_null(export_path)
		if found == null or not is_instance_valid(found):
			return {"ok": false, "error": ERR_DOES_NOT_EXIST, "message": "%s 路径未找到目标节点：%s" % [label, String(export_path)]}
		if found.is_queued_for_deletion() or not found.is_inside_tree() or found.get_tree() != get_tree():
			return {"ok": false, "error": ERR_UNAVAILABLE, "message": "%s 路径目标节点不可用。" % label}
		if found == self:
			return {"ok": false, "error": ERR_INVALID_PARAMETER, "message": "%s 路径不能指向 GameRuntime 自身。" % label}
		return {"ok": true, "node": found}

	var builtin := get_node_or_null(builtin_name)
	if builtin != null:
		if not is_instance_valid(builtin) or builtin.is_queued_for_deletion():
			return {"ok": false, "error": ERR_UNAVAILABLE, "message": "内置默认子节点 %s 不可用。" % builtin_name}
		return {"ok": true, "node": builtin}
	return {"ok": true, "node": null}


func _resolve_camera_candidate(override_cam: Variant, export_path: NodePath, use_cam: bool) -> Dictionary:
	if not use_cam:
		if typeof(override_cam) == TYPE_OBJECT:
			return {"ok": false, "error": ERR_INVALID_PARAMETER, "message": "已关闭相机服务时不得覆盖 main_camera。"}
		return {"ok": true, "node": null}

	if typeof(override_cam) == TYPE_OBJECT:
		if not is_instance_valid(override_cam) or not (override_cam is Camera2D):
			return {"ok": false, "error": ERR_INVALID_PARAMETER, "message": "main_camera 必须为存活的 Camera2D 节点。"}
		var cam := override_cam as Camera2D
		if cam.is_queued_for_deletion() or not cam.is_inside_tree() or cam.get_tree() != get_tree():
			return {"ok": false, "error": ERR_UNAVAILABLE, "message": "main_camera 必须位于当前场景树中且未被排删。"}
		return {"ok": true, "node": cam}

	if not export_path.is_empty():
		var found := get_node_or_null(export_path)
		if found == null or not is_instance_valid(found):
			return {"ok": false, "error": ERR_DOES_NOT_EXIST, "message": "main_camera_path 未找到目标节点：%s" % String(export_path)}
		if not (found is Camera2D):
			return {"ok": false, "error": ERR_INVALID_DATA, "message": "main_camera_path 目标节点不是 Camera2D：%s" % String(export_path)}
		if found.is_queued_for_deletion() or not found.is_inside_tree() or found.get_tree() != get_tree():
			return {"ok": false, "error": ERR_UNAVAILABLE, "message": "main_camera_path 目标相机不可用。"}
		return {"ok": true, "node": found as Camera2D}

	var builtin := get_node_or_null("MainCamera")
	if builtin != null:
		if not is_instance_valid(builtin) or not (builtin is Camera2D) or builtin.is_queued_for_deletion():
			return {"ok": false, "error": ERR_INVALID_DATA, "message": "内置子节点 MainCamera 必须为存活的 Camera2D。"}
		return {"ok": true, "node": builtin as Camera2D}
	return {"ok": true, "node": null}


static func _resolve_bool_option(override_val: Variant, fallback: bool, field_name: String) -> Dictionary:
	if override_val == null:
		return {"ok": true, "value": fallback}
	if typeof(override_val) != TYPE_BOOL:
		return {"ok": false, "message": "%s 必须为布尔值或 null。" % field_name}
	return {"ok": true, "value": bool(override_val)}


static func _resolve_version_option(override_val: Variant, fallback: int, field_name: String) -> Dictionary:
	if override_val == null:
		if fallback < 1:
			return {"ok": false, "message": "%s 必须为 >= 1 的整数。" % field_name}
		return {"ok": true, "value": fallback}
	if typeof(override_val) != TYPE_INT or int(override_val) < 1:
		return {"ok": false, "message": "%s 必须为 >= 1 的整数或 null。" % field_name}
	return {"ok": true, "value": int(override_val)}


static func _is_live_node(node: Variant) -> bool:
	return is_instance_valid(node) and (node is Node) and not (node as Node).is_queued_for_deletion()


static func _is_boot_intact(rt: Variant, start_tree_gen: int, required_nodes: Array) -> bool:
	if not is_instance_valid(rt):
		return false
	var g := rt as GameRuntime
	if g == null or g._deleting or g.is_queued_for_deletion() or not g.is_inside_tree() or g._tree_gen != start_tree_gen:
		return false
	var tree := g.get_tree()
	for item in required_nodes:
		# 严禁使用 `item == null`：Godot 4 对已释放对象的 `== null` 亦返回 true，必须用 TYPE_NIL 区分真正缺省的可选项与已释放对象。
		if typeof(item) == TYPE_NIL:
			continue
		if not is_instance_valid(item) or not (item is Node):
			return false
		var node := item as Node
		if node.is_queued_for_deletion() or not node.is_inside_tree() or node.get_tree() != tree:
			return false
	return true


static func _rollback_boot(created_nodes: Array, camera_service: Variant = null) -> void:
	if is_instance_valid(camera_service) and (camera_service is CameraService):
		(camera_service as CameraService).unbind_camera()
	for i in range(created_nodes.size() - 1, -1, -1):
		var raw_node: Variant = created_nodes[i]
		if not is_instance_valid(raw_node) or not (raw_node is Node):
			continue
		var node := raw_node as Node
		var parent := node.get_parent()
		if parent != null and is_instance_valid(parent):
			parent.remove_child(node)
		if is_instance_valid(node):
			node.free()
	created_nodes.clear()


static func _fail_boot_if_alive(rt: Variant, err: Error, stage: String, code: String, message: String) -> Error:
	if is_instance_valid(rt) and (rt is GameRuntime):
		return (rt as GameRuntime)._fail_boot(err, stage, code, message)
	return err


func _fail_boot(err: Error, stage: String, code: String, message: String) -> Error:
	_append_diagnostic(stage, code, message)
	return err


func _append_diagnostic(stage: String, code: String, message: String) -> void:
	_boot_diagnostics.append({
		"stage": stage,
		"code": code,
		"message": message,
	})
