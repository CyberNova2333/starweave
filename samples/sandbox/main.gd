# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends Node2D
## 雾灯村与回声矿洞：Step 5C / 5D 中性原创 2D RPG 沙盒常驻主场景。
## 展示游戏工程如何用 GameRuntime + Step 5B 创作套件 + L4 默认 UI + 玩家内容包通用组件
## （PackPathResolver / PackRoomRuntime / PlayerContentBridge / PackPresentationHelper）
## 串起完整可玩流程，同时保留游戏自身对第一方主线剧情、门锁、战败流向、存读档与只读安全模式的控制权。

const _GAME_RUNTIME_SCENE := preload("res://addons/starweave/runtime/game_runtime.tscn")
const _SANDBOX_BUNDLE := preload("data/sandbox_bundle.tres")
const _SANDBOX_SPRITESHEET_TEX := preload("assets/sprites/kenney_1bit_colored_transparent.png")
const _SFX_CONFIRM := preload("assets/audio/sfx_confirm.ogg")
const _SFX_INTERACT := preload("assets/audio/sfx_interact.ogg")
const _SFX_HIT := preload("assets/audio/sfx_hit.ogg")

const _SLOT_ID := "slot_1"
const _MAP_VILLAGE := "base:village"
const _MAP_CAVERN := "base:cavern"
const _HERO_ID := "base:hero"
const _HERB_ID := "base:herb"
const _QUEST_ID := "base:cavern_survey"
const _WARDEN_ENCOUNTER := "base:cavern_warden"
const _WARDEN_CLEARED_FLAG := "cleared:base:cavern_warden"
const _HEAL_PARTY_ACTION := "sandbox_heal_party"

const _RES_SANDBOX_SPRITESHEET := "base:textures/sandbox_spritesheet"
const _RES_BGM_VILLAGE := "base:bgm/village"
const _RES_BGM_CAVERN := "base:bgm/cavern"
const _RES_BGM_BATTLE := "base:bgm/battle"

const _OPEN_RESOURCE_TARGETS: Array[String] = [
	_RES_SANDBOX_SPRITESHEET,
	_RES_BGM_VILLAGE,
	_RES_BGM_CAVERN,
	_RES_BGM_BATTLE,
]
const _ROOM_BGM_SLOTS := {
	&"village": _RES_BGM_VILLAGE,
	&"cavern": _RES_BGM_CAVERN,
}
const _ENCOUNTER_BGM_SLOTS := {
	&"battle": _RES_BGM_BATTLE,
}
## 沙盒自身明确受保护的第一方主线内容清单（仅在合并后实际归属仍为 base 时限制玩家房间直接触发）。
## 普通第一方内容（如 base:cavern_bat、base:herb 及未列入下表的第一方对话/遭遇）允许玩家内容正常复用。
const _PROTECTED_FIRST_PARTY_DIALOGUES := {
	"base:guide_talk": true,
}
const _PROTECTED_FIRST_PARTY_ENCOUNTERS := {
	"base:cavern_warden": true,
}
const _FIRST_PARTY_RUNTIME_STAGES := {
	"config": true,
	"bindings": true,
	"save": true,
	"actions": true,
	"host": true,
	"services": true,
	"modules": true,
}
const _MANIFEST_CONFIG_ERROR_CODES := {
	"INVALID_ARGUMENTS": true,
	"INVALID_MANIFEST_ANCHOR": true,
	"INVALID_OPEN_WRITE_TARGET": true,
	"INVALID_OPEN_QUEST_EVENT": true,
	"INVALID_MANIFEST_ACTION": true,
	"UNREGISTERED_OPEN_ACTION": true,
	"INVALID_MANIFEST_MODE": true,
	"UNREGISTERED_OPEN_MODE": true,
	"UNREGISTERED_OPEN_BATTLE_MODE": true,
	"UNREGISTERED_OPEN_DAMAGE_FORMULA": true,
	"UNREGISTERED_OPEN_SETTLEMENT_POLICY": true,
	"INVALID_RUNTIME_DEFAULT": true,
	"UNREGISTERED_DEFAULT_CAPABILITY": true,
	"CONFLICTING_DEFAULT_CAPABILITY": true,
	"MISMATCHED_RUNTIME_DEFAULT": true,
	"MISSING_RUNTIME_DEFAULTS": true,
	"REGISTER_MAP_FAILED": true,
}

## 允许测试或特定启动配置覆盖存档目录（与玩家内容包目录完全独立，绝不隐式关闭默认内容包发现）。
@export var save_dir_override: String = ""
@export var skip_title_on_ready: bool = false
@export var map_transition_fade_sec: float = 0.15
## 可选内容束覆写（默认使用沙盒根内容束，便于创作者通过 Inspector 或场景继承追加新地图/遭遇/对话）。
@export var content_bundle_override: ContentBundleResource = null
## 可选显式玩家内容包路径列表（非空时优先于目录自动发现，向后兼容既有接入）。
@export var pack_paths_override: PackedStringArray = PackedStringArray()
## 可选玩家内容包目录覆写（留空时默认使用 PackPathResolver.DEFAULT_USER_PACKS_DIR = user://packs）。
@export var packs_dir_override: String = ""
## 显式关闭全部玩家内容包（以纯第一方模式启动，优先于目录发现与 pack_paths_override）。
@export var disable_player_packs: bool = false
## 可选作者能力开放清单覆写（留空使用沙盒默认开放清单）。
@export var capability_manifest_override: PackCapabilityManifest = null

var runtime: GameRuntime = null
var compiled: AuthoringCompileResult = null
var pack_rooms: PackRoomRuntime = PackRoomRuntime.new()
var content_bridge: PlayerContentBridge = PlayerContentBridge.new()
var presentation: PackPresentationHelper = PackPresentationHelper.new()

var _busy_flow: bool = false
var _resume_fallback_happened: bool = false
var _last_battle_build_usec: int = 0
var _battle_build_count: int = 0
var _tracked_viewport: Viewport = null

var _ui_signals_connected: bool = false
var _boot_succeeded: bool = false
var _safe_mode_active: bool = false
var _last_boot_failure_kind: String = ""
var _last_boot_error_text: String = ""
var _active_pack_paths: PackedStringArray = PackedStringArray()
var _active_pack_source: String = ""
var _native_battle_textures: Dictionary = {}

@onready var _hud: CanvasLayer = $SandboxHud
@onready var _dialogue_box: DefaultDialogueBox = $DialogueBox
@onready var _battle_overlay: DefaultBattleOverlay = $BattleOverlay
@onready var _pause_menu: DefaultPauseSaveMenu = $PauseSaveMenu


func _ready() -> void:
	if OS.get_name() == "Android":
		_apply_android_cjk_fallback_theme()
	_capture_native_battle_textures()
	_connect_static_signals_once()
	_tracked_viewport = get_viewport()
	if _tracked_viewport != null and is_instance_valid(_tracked_viewport):
		if not _tracked_viewport.size_changed.is_connected(_sync_ui_safe_layout):
			_tracked_viewport.size_changed.connect(_sync_ui_safe_layout)

	if not _boot_sandbox(false):
		return

	_sync_ui_safe_layout()
	if skip_title_on_ready:
		await start_new_game()
	else:
		_hud.set_hud_visible(false)
		_hud.show_title("", runtime.save_repository.has_slot(_SLOT_ID))


func _exit_tree() -> void:
	if _tracked_viewport != null and is_instance_valid(_tracked_viewport):
		if _tracked_viewport.size_changed.is_connected(_sync_ui_safe_layout):
			_tracked_viewport.size_changed.disconnect(_sync_ui_safe_layout)
	_tracked_viewport = null
	content_bridge.unbind()
	presentation.detach_room_bgm_overrides()


func is_safe_mode() -> bool:
	return _safe_mode_active


func is_boot_succeeded() -> bool:
	return _boot_succeeded


func get_last_boot_failure_kind() -> String:
	return _last_boot_failure_kind


func get_last_boot_error_text() -> String:
	return _last_boot_error_text


func get_active_pack_paths() -> PackedStringArray:
	return _active_pack_paths


func get_active_pack_source() -> String:
	return _active_pack_source


## 由启动故障界面或测试在玩家内容包/配置故障时主动触发，进入纯第一方只读安全模式。
## 若上次失败属于第一方自身启动故障或安全模式本身已失败，则拒绝进入，杜绝误导或无限重启。
func enter_safe_mode() -> bool:
	if _boot_succeeded:
		return true
	if _last_boot_failure_kind != "pack_config" and _last_boot_failure_kind != "player_packs":
		return false
	if not _boot_sandbox(true):
		return false
	_sync_ui_safe_layout()
	_hud.set_hud_visible(false)
	var safe_banner := (
		"当前处于纯第一方只读安全模式（已跳过全部玩家内容包）。\n"
		+ "可开始纯第一方新游戏试玩，或尝试读取旧存档以查看所需内容包恢复说明。\n"
		+ "保护说明：安全模式下禁止一切磁盘存档写入，原主档与备份均完整受保护；修复内容包后请重启游戏恢复正常模式。"
	)
	_hud.show_title(safe_banner, runtime.save_repository.has_slot(_SLOT_ID))
	return true


func _boot_sandbox(safe_mode: bool) -> bool:
	_teardown_runtime_instance()
	_boot_succeeded = false
	_safe_mode_active = false
	_active_pack_paths = PackedStringArray()
	_active_pack_source = ""
	_restore_native_battle_textures()

	# 1. 编译第一方原生内容（先于玩家内容包解析，确保第一方故障准确归类，绝不甩锅给玩家包）
	var check_catalog := ActionCatalog.new()
	if check_catalog.register_builtin_actions() != OK:
		_enter_boot_error_state(
			"safe_mode_failed" if safe_mode else "first_party",
			"纯第一方安全模式启动失败" if safe_mode else "游戏自身启动失败",
			"初始化第一方内置动作目录失败，请检查引擎安装完整性后重启。",
			false
		)
		return false
	var heal_entry := _build_heal_party_action_entry()
	if check_catalog.register_action(
		String(heal_entry["name"]),
		heal_entry["schema"] as Dictionary,
		heal_entry["handler"] as Callable
	) != OK:
		_enter_boot_error_state(
			"safe_mode_failed" if safe_mode else "first_party",
			"纯第一方安全模式启动失败" if safe_mode else "游戏自身启动失败",
			"注册沙盒自定义动作 %s 失败。" % _HEAL_PARTY_ACTION,
			false
		)
		return false

	var active_bundle: ContentBundleResource = content_bundle_override if content_bundle_override != null else _SANDBOX_BUNDLE
	compiled = active_bundle.compile(check_catalog, false) if active_bundle != null else null
	if compiled == null or not compiled.ok:
		var compile_diags: Array[Dictionary] = []
		if compiled != null:
			for diag in compiled.diagnostics:
				compile_diags.append(diag as Dictionary)
		else:
			compile_diags.append({"code": "MISSING_BUNDLE", "message": "缺少有效的第一方内容束资源。"})
		_enter_boot_error_state(
			"safe_mode_failed" if safe_mode else "first_party",
			"纯第一方安全模式启动失败" if safe_mode else "游戏自身启动失败（第一方内容编译失败）",
			_format_boot_diagnostics("first_party", compile_diags, false),
			false
		)
		return false

	# 2. 解析玩家内容包来源（默认 user://packs + 可选 pack_order.json；与 save_dir_override 完全独立）
	var resolve_res := PackPathResolver.resolve_launch_packs(
		pack_paths_override,
		packs_dir_override,
		OS.get_cmdline_user_args(),
		disable_player_packs or safe_mode
	)
	if not bool(resolve_res.get("ok", false)):
		var cfg_diags: Array[Dictionary] = []
		for d in (resolve_res.get("diagnostics", []) as Array):
			if d is Dictionary:
				cfg_diags.append(d as Dictionary)
		_enter_boot_error_state(
			"pack_config",
			"玩家内容包目录或排序配置异常",
			_format_boot_diagnostics("pack_config", cfg_diags, true),
			true
		)
		return false

	var resolved_paths: PackedStringArray = resolve_res.get("pack_paths", PackedStringArray())
	var resolved_source := String(resolve_res.get("source", ""))

	# 3. 准备作者开放能力清单与 RuntimeBootConfig
	var active_manifest := capability_manifest_override if capability_manifest_override != null else _build_default_capability_manifest()
	var cfg := RuntimeBootConfig.new()
	var base_defs := compiled.get_base_definitions_copy()
	if base_defs.has("rooms") and base_defs["rooms"] is Dictionary:
		var base_rooms := base_defs["rooms"] as Dictionary
		if base_rooms.has(_MAP_VILLAGE) and base_rooms[_MAP_VILLAGE] is Dictionary and not (base_rooms[_MAP_VILLAGE] as Dictionary).has("entry_ids"):
			(base_rooms[_MAP_VILLAGE] as Dictionary)["entry_ids"] = ["default", "from_cavern"]
		if base_rooms.has(_MAP_CAVERN) and base_rooms[_MAP_CAVERN] is Dictionary and not (base_rooms[_MAP_CAVERN] as Dictionary).has("entry_ids"):
			(base_rooms[_MAP_CAVERN] as Dictionary)["entry_ids"] = ["default"]
	cfg.base_definitions = base_defs
	if not active_manifest.open_resource_targets.is_empty():
		cfg.base_resources = PackPresentationHelper.build_base_resource_slots(active_manifest.open_resource_targets)
	cfg.custom_actions = [_build_heal_party_action_entry()]
	if not save_dir_override.is_empty():
		cfg.save_dir = save_dir_override
	if not resolved_paths.is_empty():
		cfg.pack_paths = resolved_paths
		cfg.open_override_targets = active_manifest.open_override_targets
		cfg.open_resource_targets = active_manifest.open_resource_targets

	var exp_modes := ImplementationSet.new(TopDownExplorationMode.new(135.0, 40.0))
	var exp_add_err := exp_modes.add(&"side", SideScrollExplorationMode.new(145.0, 900.0, 380.0))
	if exp_add_err != OK:
		_enter_boot_error_state(
			"safe_mode_failed" if safe_mode else "first_party",
			"纯第一方安全模式启动失败" if safe_mode else "游戏自身启动失败",
			"登记探索玩法候选实现失败（错误码 %d）。" % exp_add_err,
			false
		)
		return false
	cfg.exploration_mode_set = exp_modes

	var bat_modes := ImplementationSet.new(BulletTurnBattleSession.new())
	var bat_add_err := bat_modes.add(&"duel", MinimalDuelBattleSession.new())
	if bat_add_err != OK:
		_enter_boot_error_state(
			"safe_mode_failed" if safe_mode else "first_party",
			"纯第一方安全模式启动失败" if safe_mode else "游戏自身启动失败",
			"登记战斗玩法候选实现失败（错误码 %d）。" % bat_add_err,
			false
		)
		return false
	cfg.battle_mode_set = bat_modes

	# 4. 实例化并一次性整批启动 GameRuntime
	runtime = _GAME_RUNTIME_SCENE.instantiate() as GameRuntime
	add_child(runtime)

	var boot_err := runtime.boot(cfg)
	if boot_err != OK:
		var boot_diags := runtime.get_boot_diagnostics()
		var cls := _classify_runtime_boot_failure(boot_diags, resolved_paths, safe_mode)
		_teardown_runtime_instance()
		_enter_boot_error_state(
			String(cls["kind"]),
			String(cls["heading"]),
			_format_boot_diagnostics(String(cls["kind"]), boot_diags, bool(cls["allow_safe_mode"])),
			bool(cls["allow_safe_mode"])
		)
		return false

	# 5. 注册第一方地图
	var map_reg_err := AuthoringRuntimeHelper.register_compiled_maps(runtime.exploration, compiled)
	if map_reg_err != OK:
		_teardown_runtime_instance()
		_enter_boot_error_state(
			"safe_mode_failed" if safe_mode else "first_party",
			"纯第一方安全模式启动失败" if safe_mode else "游戏自身启动失败（地图注册失败）",
			"注册第一方内置地图失败（错误码 %d），请检查第一方地图资源配置。" % map_reg_err,
			false
		)
		return false

	# 6. 使用推荐的 setup_from_runtime(runtime, active_manifest, cfg) 完成玩家内容全类别权威核验与房间注册
	if not resolved_paths.is_empty():
		var pack_res := pack_rooms.setup_from_runtime(runtime, active_manifest, cfg)
		if not bool(pack_res.get("ok", false)):
			var pr_diags: Array[Dictionary] = []
			for diag in (pack_res.get("diagnostics", []) as Array):
				if diag is Dictionary:
					pr_diags.append(diag as Dictionary)
			var is_manifest_err := _are_all_manifest_config_errors(pr_diags)
			var fail_kind := "first_party" if is_manifest_err else "player_packs"
			var allow_sm := not is_manifest_err
			var fail_heading := "游戏能力开放配置异常" if is_manifest_err else "玩家内容包运行期核验失败"
			_teardown_runtime_instance()
			_enter_boot_error_state(
				fail_kind,
				fail_heading,
				_format_boot_diagnostics(fail_kind, pr_diags, allow_sm),
				allow_sm
			)
			return false

	# 7. 在首次进入任何地图之前接入表现替换辅助（含共享解码上下文）与通用玩家内容桥接器
	var shared_decode_ctx := pack_rooms.get_decode_context()
	var bgm_attach_err := presentation.attach_room_bgm_overrides(
		runtime.rooms_container,
		runtime.content_registry,
		_ROOM_BGM_SLOTS,
		shared_decode_ctx
	)
	if bgm_attach_err != OK:
		_teardown_runtime_instance()
		_enter_boot_error_state(
			"safe_mode_failed" if safe_mode else "first_party",
			"纯第一方安全模式启动失败" if safe_mode else "游戏自身启动失败",
			"挂载房间音频表现钩子失败（错误码 %d）。" % bgm_attach_err,
			false
		)
		return false

	var bridge_err := content_bridge.bind_runtime(runtime, shared_decode_ctx, _ENCOUNTER_BGM_SLOTS)
	if bridge_err != OK:
		_teardown_runtime_instance()
		_enter_boot_error_state(
			"safe_mode_failed" if safe_mode else "first_party",
			"纯第一方安全模式启动失败" if safe_mode else "游戏自身启动失败",
			"绑定玩家内容通用桥接组件失败（错误码 %d）。" % bridge_err,
			false
		)
		return false

	_apply_battle_overlay_texture_override(shared_decode_ctx)

	# 触屏设备默认显示虚拟触控，桌面默认隐藏，并可通过暂停菜单或 HUD 随时切换
	if runtime.virtual_controls != null:
		runtime.virtual_controls.visible = DisplayServer.is_touchscreen_available()

	_bind_ui_components()
	_bind_runtime_signals()

	_safe_mode_active = safe_mode
	_boot_succeeded = true
	_last_boot_failure_kind = ""
	_last_boot_error_text = ""
	_active_pack_paths = resolved_paths
	_active_pack_source = resolved_source
	return true


func _teardown_runtime_instance() -> void:
	content_bridge.unbind()
	presentation.detach_room_bgm_overrides()
	if is_node_ready():
		if is_instance_valid(_dialogue_box):
			_dialogue_box.unbind()
		if is_instance_valid(_battle_overlay):
			_battle_overlay.unbind()
		if is_instance_valid(_pause_menu):
			_pause_menu.unbind()
		if is_instance_valid(_hud):
			_hud.unbind()
	pack_rooms = PackRoomRuntime.new()
	if runtime != null and is_instance_valid(runtime):
		var old_rt := runtime
		runtime = null
		if old_rt.get_parent() == self:
			remove_child(old_rt)
		old_rt.queue_free()
	else:
		runtime = null


func _enter_boot_error_state(kind: String, heading: String, detail: String, allow_safe_mode: bool) -> void:
	_boot_succeeded = false
	_safe_mode_active = false
	_last_boot_failure_kind = kind
	_last_boot_error_text = detail
	if is_node_ready() and is_instance_valid(_hud):
		_hud.show_boot_error(heading, detail, allow_safe_mode)
	else:
		push_error("[%s] %s" % [heading, detail])


func _connect_static_signals_once() -> void:
	if _ui_signals_connected:
		return
	_ui_signals_connected = true
	_pause_menu.resume_requested.connect(_on_pause_resume_requested)
	_pause_menu.save_requested.connect(_on_pause_save_requested)
	_pause_menu.load_requested.connect(_on_pause_load_requested)
	_pause_menu.virtual_controls_toggled.connect(_on_virtual_controls_toggled)

	_hud.new_game_requested.connect(func() -> void: start_new_game())
	_hud.title_load_requested.connect(func() -> void: load_game_from_slot(_SLOT_ID))
	_hud.safe_mode_requested.connect(_on_safe_mode_requested)
	_hud.menu_button_pressed.connect(_open_pause_menu_if_allowed)
	_hud.touch_toggle_button_pressed.connect(_toggle_virtual_controls)
	_hud.defeat_respawn_requested.connect(func() -> void: respawn_at_village())
	_hud.defeat_load_requested.connect(func() -> void: load_game_from_slot(_SLOT_ID))

	content_bridge.message_requested.connect(_on_bridge_message_requested)
	content_bridge.portal_locked.connect(_on_bridge_portal_locked)


func _on_safe_mode_requested() -> void:
	enter_safe_mode()


func _bind_ui_components() -> void:
	_dialogue_box.bind(runtime.dialogue, runtime.input, runtime.focus)
	_battle_overlay.bind(runtime.battle, runtime.content_registry)
	_pause_menu.bind(runtime.input, runtime.focus)
	_hud.bind(runtime.input, runtime.focus)


func _bind_runtime_signals() -> void:
	runtime.exploration.map_entered.connect(_on_map_entered)
	runtime.exploration.interaction_requested.connect(_on_interaction_requested)
	runtime.exploration.map_exit_requested.connect(_on_map_exit_requested)
	runtime.exploration.encounter_requested.connect(_on_encounter_requested)
	runtime.battle.battle_finished.connect(_on_battle_finished)
	runtime.battle.battle_settlement_failed.connect(_on_battle_settlement_failed)
	runtime.gameplay_flow.map_resume_failed.connect(_on_map_resume_failed)
	runtime.dialogue.dialogue_ended.connect(_on_dialogue_ended)
	runtime.input.action_pressed.connect(_on_global_action_pressed)
	runtime.lifecycle.app_paused.connect(_on_app_paused)
	runtime.lifecycle.focus_lost.connect(_on_focus_lost)
	runtime.lifecycle.focus_gained.connect(_on_focus_gained)
	runtime.world_state.flag_changed.connect(func(_k: String, _v: Variant) -> void: _refresh_all_views())
	runtime.world_state.inventory_changed.connect(func(_k: String, _c: int) -> void: _refresh_all_views())
	runtime.world_state.party_changed.connect(func() -> void: _refresh_all_views())
	runtime.quest_runner.quest_stage_changed.connect(func(_qid: String, _f: String, _t: String) -> void: _refresh_all_views())


func start_new_game() -> Error:
	if _busy_flow or runtime == null or not runtime.is_booted():
		return ERR_BUSY
	_busy_flow = true
	var clear_err := runtime.exploration.clear_active_map()
	if clear_err != OK:
		_busy_flow = false
		return clear_err

	# 重置世界状态与已登记任务进度（保持 MetaProfile 与磁盘既有存档不变，不重复调用 load_from_registry）
	runtime.world_state.reset()
	var quest_reset_err := runtime.quest_runner.import_state({})
	if quest_reset_err != OK:
		_busy_flow = false
		return quest_reset_err
	var hero := AuthoringRuntimeHelper.build_character_record(runtime.content_registry, _HERO_ID)
	if hero == null:
		_busy_flow = false
		return ERR_INVALID_DATA
	runtime.world_state.upsert_character(hero)
	runtime.world_state.set_party_order(PackedStringArray([hero.id]))

	var err := await runtime.exploration.enter_map(_MAP_VILLAGE, "default", {}, &"", 0.0)
	if not is_instance_valid(self):
		return ERR_UNAVAILABLE
	_busy_flow = false
	if not _is_flow_alive():
		return ERR_UNAVAILABLE
	if err != OK:
		_hud.set_title_status("进入雾灯村失败（错误码 %d），请重试。" % err)
		return err
	_hud.hide_title()
	_hud.hide_defeat()
	_hud.set_hud_visible(true)
	_play_sfx(&"confirm", _SFX_CONFIRM)
	if _safe_mode_active:
		_hud.show_toast("已进入纯第一方只读安全模式（试玩进度不会写入磁盘，原主档与备份均受保护）。", 4.5)
	else:
		_hud.show_toast("欢迎来到雾灯村！方向键移动，Z 交互，C 打开菜单。", 4.0)
	_refresh_all_views()
	return OK


## 统一安全存档流程（ADR-0013 / ADR-0016）：
## 1) 纯第一方只读安全模式下从统一写档入口禁止一切磁盘写入（覆盖暂停菜单、存档石碑与直接调用），完整保护原主档与备份；
## 2) 常规模式下仅探索空闲态允许 -> sync_active_location() -> save_slot()。
func save_game_to_slot(slot_id: String = _SLOT_ID) -> SaveOperationResult:
	if runtime == null or not runtime.is_booted():
		return SaveOperationResult.failure(ERR_UNCONFIGURED, SaveOperationResult.CODE_IO_ERROR, "运行时未就绪。")
	if _safe_mode_active:
		var ro_res := SaveOperationResult.failure(
			ERR_UNAUTHORIZED,
			SaveOperationResult.CODE_IO_ERROR,
			"当前处于纯第一方只读安全模式，试玩进度不会写入磁盘，原主档与备份均受保护。请修复内容包后重启游戏恢复正常存档。"
		)
		_play_sfx(&"hit", _SFX_HIT)
		_show_save_feedback(ro_res.message)
		return ro_res
	if not _can_manual_save():
		var busy_res := SaveOperationResult.failure(ERR_BUSY, SaveOperationResult.CODE_IO_ERROR, "当前处于对话、战斗或切图中，无法保存。")
		_show_save_feedback(busy_res.message)
		return busy_res

	var sync_err := runtime.exploration.sync_active_location()
	if sync_err != OK:
		var sync_res := SaveOperationResult.failure(sync_err, SaveOperationResult.CODE_IO_ERROR, "采集当前位置失败（错误码 %d），未执行保存。" % sync_err)
		_show_save_feedback(sync_res.message)
		return sync_res

	var res := runtime.save_repository.save_slot(slot_id, runtime.world_state, runtime.quest_runner, runtime.content_registry)
	if res.ok:
		_play_sfx(&"confirm", _SFX_CONFIRM)
		_show_save_feedback("进度已保存至 %s。" % slot_id)
	else:
		_show_save_feedback("保存失败：%s" % res.message)
	return res


## 统一安全读档流程：
## 保持当前菜单/标题/战败焦点 -> 校验当前允许读档 -> load_slot() -> 成功后先 clear_active_map() 退役旧房 -> enter_from_saved_location()。
func load_game_from_slot(slot_id: String = _SLOT_ID) -> SaveOperationResult:
	if runtime == null or not runtime.is_booted():
		return SaveOperationResult.failure(ERR_UNCONFIGURED, SaveOperationResult.CODE_IO_ERROR, "运行时未就绪。")
	if _busy_flow or runtime.exploration.is_entering_map() or runtime.battle.is_battle_active() or runtime.dialogue.is_active():
		var busy_res := SaveOperationResult.failure(ERR_BUSY, SaveOperationResult.CODE_IO_ERROR, "当前正在切图、战斗或对话中，暂不可读档。")
		_show_load_feedback(busy_res.message)
		return busy_res

	_busy_flow = true
	var res := runtime.save_repository.load_slot(slot_id, runtime.world_state, runtime.quest_runner, runtime.content_registry)
	if not res.ok:
		_busy_flow = false
		_show_load_feedback(PackRoomRuntime.format_save_recovery_message(slot_id, res, runtime.content_registry))
		return res

	var target_loc := runtime.world_state.get_location()
	# 先显式清理旧活动房间或挂起房间，杜绝旧房 save_room_state() 钩子污染刚刚读取的 WorldState
	var clear_err := runtime.exploration.clear_active_map()
	if clear_err != OK:
		_busy_flow = false
		_show_load_feedback("清理旧房间失败（错误码 %d），请重试读档或回村复活。" % clear_err)
		return SaveOperationResult.failure(clear_err, SaveOperationResult.CODE_IO_ERROR, "清理旧房间失败。")

	var enter_err := await runtime.exploration.enter_from_saved_location(target_loc, &"", map_transition_fade_sec)
	if not is_instance_valid(self):
		return SaveOperationResult.failure(ERR_UNAVAILABLE, SaveOperationResult.CODE_IO_ERROR, "主场景已销毁。")
	if not _is_flow_alive():
		_busy_flow = false
		return SaveOperationResult.failure(ERR_UNAVAILABLE, SaveOperationResult.CODE_IO_ERROR, "主场景已离开或运行组件失效。")
	if enter_err != OK:
		# 领域已成功读取但目标地图恢复失败：先兜底尝试安全点回村，双失败则确保存在可操作的恢复界面（绝不留空场景）
		var fallback_err := await _recover_to_safe_room(null, target_loc.map_id)
		if not is_instance_valid(self):
			return SaveOperationResult.failure(ERR_UNAVAILABLE, SaveOperationResult.CODE_IO_ERROR, "主场景已销毁。")
		_busy_flow = false
		if not _is_flow_alive():
			return SaveOperationResult.failure(ERR_UNAVAILABLE, SaveOperationResult.CODE_IO_ERROR, "主场景已离开或运行组件失效。")
		if fallback_err != OK:
			var fail_msg := "已读取进度但恢复房间失败（错误码 %d），请重试读档或重新开始。" % enter_err
			if _pause_menu.is_open():
				_pause_menu.close_menu()
				_hud.set_hud_visible(false)
				_hud.show_title(fail_msg, runtime.save_repository.has_slot(_SLOT_ID))
			elif _hud.is_title_visible() or _hud.is_defeat_visible():
				_show_load_feedback(fail_msg)
			else:
				_hud.set_hud_visible(false)
				_hud.show_title(fail_msg, runtime.save_repository.has_slot(_SLOT_ID))
			return SaveOperationResult.failure(enter_err, SaveOperationResult.CODE_IO_ERROR, "恢复存档房间失败。")
		_finish_load_ui("已读取存档，原房间恢复异常已安全返回雾灯村。")
		return res

	_busy_flow = false
	var done_msg := (
		"已从 %s 恢复进度（当前为只读安全模式，不会覆盖磁盘存档）。" % slot_id
		if _safe_mode_active
		else "已从 %s 恢复进度。" % slot_id
	)
	_finish_load_ui(done_msg)
	return res


## 战败后回村满血复活（保留既有剧情旗标与物品，遵循默认战败零次永久结算约定）。
func respawn_at_village() -> Error:
	if _busy_flow or runtime == null or not runtime.is_booted():
		return ERR_BUSY
	_busy_flow = true
	var clear_err := runtime.exploration.clear_active_map()
	if clear_err != OK:
		_busy_flow = false
		_hud.set_defeat_status("清理战败房间失败（错误码 %d），请重试。" % clear_err)
		return clear_err

	for member in runtime.world_state.get_party_members():
		if member != null:
			var healed := member.clone()
			healed.hp = healed.max_hp
			runtime.world_state.upsert_character(healed)

	var err := await runtime.exploration.enter_map(_MAP_VILLAGE, "default", {}, &"", map_transition_fade_sec)
	if not is_instance_valid(self):
		return ERR_UNAVAILABLE
	_busy_flow = false
	if not _is_flow_alive():
		return ERR_UNAVAILABLE
	if err != OK:
		_hud.set_defeat_status("返回雾灯村失败（错误码 %d），请重试。" % err)
		return err
	_hud.hide_defeat()
	_hud.set_hud_visible(true)
	_play_sfx(&"confirm", _SFX_CONFIRM)
	_hud.show_toast("已在雾灯村恢复体力，可以重新整备出发。")
	_refresh_all_views()
	return OK


func get_last_battle_build_usec() -> int:
	return _last_battle_build_usec


func get_battle_build_count() -> int:
	return _battle_build_count


func _is_flow_alive() -> bool:
	return (
		is_instance_valid(self)
		and not is_queued_for_deletion()
		and is_inside_tree()
		and runtime != null
		and is_instance_valid(runtime)
		and runtime.is_booted()
		and runtime.exploration != null
		and is_instance_valid(_hud)
		and is_instance_valid(_pause_menu)
	)


func _can_manual_save() -> bool:
	return (
		not _busy_flow
		and not runtime.exploration.is_entering_map()
		and not runtime.exploration.is_suspended()
		and runtime.exploration.get_active_room() != null
		and not runtime.battle.is_battle_active()
		and not runtime.dialogue.is_active()
	)


func _finish_load_ui(toast_msg: String) -> void:
	_pause_menu.close_menu()
	_hud.hide_title()
	_hud.hide_defeat()
	_hud.set_hud_visible(true)
	_play_sfx(&"confirm", _SFX_CONFIRM)
	_hud.show_toast(toast_msg)
	_refresh_all_views()


func _show_save_feedback(msg: String) -> void:
	if _pause_menu.is_open():
		_pause_menu.set_status_message(msg)
	else:
		_hud.show_toast(msg)


func _show_load_feedback(msg: String) -> void:
	if _pause_menu.is_open():
		_pause_menu.set_status_message(msg)
	elif _hud.is_title_visible():
		_hud.set_title_status(msg)
	elif _hud.is_defeat_visible():
		_hud.set_defeat_status(msg)
	else:
		_hud.show_toast(msg)


func _on_map_entered(map_id: String, _mode_id: StringName, room: Node) -> void:
	pack_rooms.mount_host_anchor_portals(map_id, room, runtime.exploration)
	if content_bridge.bind_room(map_id, room) != OK:
		AuthoringRuntimeHelper.bind_room_triggers(room, runtime.exploration)
	if _is_active_room_first_party():
		PackPresentationHelper.apply_room_texture_overrides(
			room,
			runtime.content_registry,
			[{
				"resource_id": _RES_SANDBOX_SPRITESHEET,
				"match_texture": _SANDBOX_SPRITESHEET_TEX,
			}],
			pack_rooms.get_decode_context()
		)
		_refresh_room_visuals(room)
	_refresh_all_views()


func _apply_android_cjk_fallback_theme() -> void:
	var fallback_font := build_system_cjk_fallback_font()
	if fallback_font == null:
		return
	var th := Theme.new()
	th.default_font = fallback_font
	for layer in [_hud, _dialogue_box, _battle_overlay, _pause_menu]:
		if layer == null or not is_instance_valid(layer):
			continue
		for child in layer.get_children():
			if child is Control and (child as Control).theme == null:
				(child as Control).theme = th


## 构建基于当前操作系统自带 CJK 字体的原生回退 FontVariation（不打包字体文件，零引擎层改动），
## 用于避免 Android 系统按拉丁字序回退时遗漏紧邻 ASCII 的全角括号/句号（U+FF08 / U+FF09 / U+3002）。
static func build_system_cjk_fallback_font() -> Font:
	var base := ThemeDB.fallback_font
	if base == null:
		return null
	var cjk_font: Font = null
	var seen: Dictionary = {}
	var probe_text := "中文（），。"
	for loc in ["zh-Hans", "zh_CN", "zh"]:
		var paths: PackedStringArray = OS.get_system_font_path_for_text("sans-serif", probe_text, loc, "Hani")
		for fp in paths:
			if fp.is_empty() or seen.has(fp) or fp.to_lower().contains("blank"):
				continue
			seen[fp] = true
			cjk_font = _load_cjk_font_face(fp)
			if cjk_font != null:
				break
		if cjk_font != null:
			break
	if cjk_font == null:
		for family in ["Noto Sans CJK SC", "Noto Sans CJK", "Noto Sans SC", "Droid Sans Fallback"]:
			var fp := OS.get_system_font_path(family)
			if fp.is_empty() or seen.has(fp) or fp.to_lower().contains("blank"):
				continue
			seen[fp] = true
			cjk_font = _load_cjk_font_face(fp)
			if cjk_font != null:
				break
	if cjk_font == null:
		var sf := SystemFont.new()
		sf.font_names = PackedStringArray(["Noto Sans CJK SC", "Noto Sans CJK", "Noto Sans SC", "Droid Sans Fallback"])
		if sf.has_char(0x4E2D) and sf.has_char(0xFF08) and sf.has_char(0xFF09) and sf.has_char(0x3002):
			cjk_font = sf
	if cjk_font == null:
		return null
	var merged := FontVariation.new()
	merged.base_font = base
	merged.fallbacks = [cjk_font]
	return merged


static func _load_cjk_font_face(path: String) -> Font:
	var ff := FontFile.new()
	if ff.load_dynamic_font(path) != OK:
		return null
	if not (ff.has_char(0x4E2D) and ff.has_char(0xFF08) and ff.has_char(0xFF09) and ff.has_char(0x3002)):
		return null
	var face_count := ff.get_face_count()
	if face_count > 1:
		for idx in range(face_count):
			var v := FontVariation.new()
			v.base_font = ff
			v.variation_face_index = idx
			var nm := v.get_font_name()
			if (nm.contains("SC") or nm.contains("Hans")) and not nm.contains("Mono"):
				return v
	return ff


func _is_active_room_first_party() -> bool:
	if runtime == null or not runtime.is_booted():
		return false
	var active_map_id := runtime.exploration.get_active_map_id()
	if active_map_id.is_empty():
		return false
	var owner := runtime.content_registry.get_entry_owner("rooms", active_map_id)
	return owner.is_empty() or owner == "base"


func _is_protected_first_party_dialogue(dialogue_id: String) -> bool:
	if runtime == null or not runtime.is_booted() or dialogue_id.is_empty():
		return false
	if not _PROTECTED_FIRST_PARTY_DIALOGUES.has(dialogue_id):
		return false
	return runtime.content_registry.get_entry_owner("dialogues", dialogue_id) == "base"


func _is_protected_first_party_encounter(encounter_id: String) -> bool:
	if runtime == null or not runtime.is_booted() or encounter_id.is_empty():
		return false
	if not _PROTECTED_FIRST_PARTY_ENCOUNTERS.has(encounter_id):
		return false
	return runtime.content_registry.get_entry_owner("encounters", encounter_id) == "base"


func _on_interaction_requested(interactable_id: String, payload: Dictionary) -> void:
	_play_sfx(&"interact", _SFX_INTERACT)
	if _is_active_room_first_party():
		match interactable_id:
			"village_lantern":
				var room := runtime.exploration.get_active_room()
				if room != null and room.has_method("toggle_lantern"):
					var lit := bool(room.call("toggle_lantern"))
					_hud.show_toast("雾灯已点亮！" if lit else "雾灯已熄灭。")
				return
			"supply_crate":
				if bool(runtime.world_state.get_flag("crate_opened", false)):
					_hud.show_toast("补给箱已经空了。")
				else:
					runtime.world_state.set_flag("crate_opened", true)
					runtime.world_state.add_item(_HERB_ID, 2)
					_hud.show_toast("翻开补给箱，获得了 2 份药草！")
					_refresh_room_visuals(runtime.exploration.get_active_room())
				return
			"save_pedestal":
				save_game_to_slot(_SLOT_ID)
				return

		var dlg_id := String(payload.get("dialogue_id", ""))
		if not dlg_id.is_empty():
			runtime.dialogue.start_dialogue(dlg_id, String(payload.get("dialogue_cue", "start")))
			return

		var disp := String(payload.get("display_name", "")).strip_edges()
		var label := disp if not disp.is_empty() else interactable_id
		if not label.is_empty():
			_hud.show_toast("查看了：%s" % label)
		return

	# 玩家房间通用交互：先拦截受保护的第一方主线剧情对话（给明确反馈，绝不静默吞掉），其余全部委派 PlayerContentBridge
	var p_dlg_id := String(payload.get("dialogue_id", "")).strip_edges() if payload.get("dialogue_id", "") is String else ""
	if not p_dlg_id.is_empty() and _is_protected_first_party_dialogue(p_dlg_id):
		var p_disp := String(payload.get("display_name", "")).strip_edges() if payload.get("display_name", "") is String else ""
		var p_label := p_disp if not p_disp.is_empty() else interactable_id
		_play_sfx(&"hit", _SFX_HIT)
		_hud.show_toast("%s：主线剧情对话（%s）仅限第一方地图触发，已忽略本次对话。" % [p_label, p_dlg_id])
		return

	content_bridge.handle_interaction(interactable_id, payload)


func _on_bridge_message_requested(text: String, kind: StringName) -> void:
	if not _is_flow_alive():
		return
	if kind == &"pickup" or kind == &"quest_redelivered":
		_play_sfx(&"confirm", _SFX_CONFIRM)
	elif kind == &"locked" or kind == &"error":
		_play_sfx(&"hit", _SFX_HIT)
	if not text.is_empty():
		_hud.show_toast(text)
	_refresh_all_views()


func _on_bridge_portal_locked(_portal_name: String, locked_text: String) -> void:
	if not _is_flow_alive():
		return
	if locked_text.is_empty():
		_play_sfx(&"hit", _SFX_HIT)
		_hud.show_toast("通道当前被锁定。")


static func _build_default_capability_manifest() -> PackCapabilityManifest:
	var m := PackCapabilityManifest.new()
	m.allowed_exploration_modes = PackedStringArray(["", "side"])
	m.allowed_battle_modes = PackedStringArray(["", "duel"])
	m.allowed_action_names = PackedStringArray([
		"set_flag",
		"clear_flag",
		"add_item",
		"remove_item",
		"set_room_value",
		_HEAL_PARTY_ACTION,
	])
	m.open_override_targets = PackedStringArray([
		"items/" + _HERB_ID,
	])
	m.open_resource_targets = PackedStringArray(_OPEN_RESOURCE_TARGETS)
	m.add_portal_anchor(
		"village_north_gate",
		_MAP_VILLAGE,
		Vector2(320.0, 88.0),
		Vector2(48.0, 24.0),
		"default",
		"北门扩展入口"
	)
	return m


static func _build_heal_party_action_entry() -> Dictionary:
	return {
		"name": _HEAL_PARTY_ACTION,
		"schema": {
			"amount": {"type": "int", "required": true},
		},
		"handler": func(world: WorldState, params: Dictionary) -> Error:
			if world == null:
				return ERR_INVALID_PARAMETER
			var amount := int(params.get("amount", 0))
			if amount < 1 or amount > 99:
				return ERR_INVALID_PARAMETER
			for member in world.get_party_members():
				if member == null:
					continue
				var healed := member.clone()
				healed.hp = mini(healed.max_hp, healed.hp + amount)
				var err := world.upsert_character(healed)
				if err != OK:
					return err
			return OK,
	}


func _on_dialogue_ended(dialogue_id: String) -> void:
	if dialogue_id == "base:guide_talk" and _is_active_room_first_party() and runtime.content_registry.get_entry_owner("dialogues", dialogue_id) == "base":
		# 按当前旗标推进第一方主线任务阶段（规则由 QuestResource 声明式判断）
		if bool(runtime.world_state.get_flag("cave_unlocked", false)):
			runtime.quest_runner.dispatch_event("accepted_survey")
		if bool(runtime.world_state.get_flag(_WARDEN_CLEARED_FLAG, false)):
			runtime.quest_runner.dispatch_event("reported_guide")
		_refresh_room_visuals(runtime.exploration.get_active_room())
		_refresh_all_views()


func _on_map_exit_requested(req: MapExitRequest) -> void:
	if _busy_flow or not _is_flow_alive():
		return
	if req.target_map_id == _MAP_CAVERN and not bool(runtime.world_state.get_flag("cave_unlocked", false)):
		_play_sfx(&"hit", _SFX_HIT)
		_hud.show_toast("矿洞铁门紧锁着，先向村里的向导打听情况吧。")
		return
	_busy_flow = true
	var prev_location := runtime.world_state.get_location()
	var fade := req.fade_duration_sec if req.fade_duration_sec > 0.0 else map_transition_fade_sec
	var err := await runtime.exploration.enter_map(
		req.target_map_id,
		req.entry_id,
		req.placement,
		req.mode_override,
		fade
	)
	if not is_instance_valid(self):
		return
	if not _is_flow_alive():
		_busy_flow = false
		return
	if err == OK:
		_busy_flow = false
		_play_sfx(&"confirm", _SFX_CONFIRM)
		return
	if err == ERR_BUSY:
		_busy_flow = false
		return

	_play_sfx(&"hit", _SFX_HIT)
	# 依据 ADR-0009 分阶段失败语义：仅当原活动房间仍在树且未挂起时报告保留当前房间；
	# 若旧房已不可逆退出（阶段 3 失败），则有限度自动恢复至原有效位置或雾灯村安全点，仍失败则切回标题恢复入口。
	if _has_usable_active_room():
		_busy_flow = false
		_hud.show_toast("切换地图失败（目标 %s，错误码 %d），已保留当前房间。" % [req.target_map_id, err])
		_refresh_all_views()
		return

	var rec_err := await _recover_to_safe_room(prev_location, req.target_map_id)
	if not is_instance_valid(self):
		return
	_busy_flow = false
	if not _is_flow_alive():
		return
	if rec_err == OK:
		_hud.show_toast("切换地图失败（目标 %s，错误码 %d），原房间已退出，已恢复至%s。" % [
			req.target_map_id, err, _resolve_active_map_label()
		])
		_refresh_all_views()
		return
	_hud.set_hud_visible(false)
	_hud.show_title("切换地图及自动恢复失败（目标 %s，错误码 %d），请读取存档或重新开始。" % [req.target_map_id, err], runtime.save_repository.has_slot(_SLOT_ID))


func _on_encounter_requested(trigger: EncounterTrigger) -> void:
	if _busy_flow or not _is_flow_alive() or trigger == null or not trigger.is_valid():
		return
	if not _is_active_room_first_party() and _is_protected_first_party_encounter(trigger.encounter_id):
		_play_sfx(&"hit", _SFX_HIT)
		_hud.show_toast("主线特殊遭遇（%s）仅限第一方地图触发，未启动战斗。" % trigger.encounter_id)
		return
	if _is_active_room_first_party() and trigger.encounter_id == _WARDEN_ENCOUNTER and bool(runtime.world_state.get_flag(_WARDEN_CLEARED_FLAG, false)):
		return
	var clear_flag_raw: Variant = trigger.metadata.get(PlayerContentBridge.RUNTIME_CLEAR_FLAG_KEY, "")
	if clear_flag_raw is String:
		var cf := String(clear_flag_raw).strip_edges()
		if not cf.is_empty() and bool(runtime.world_state.get_flag(cf, false)):
			return

	var t0 := Time.get_ticks_usec()
	var req := content_bridge.build_battle_request(trigger, compiled.bgm_streams)
	_last_battle_build_usec = Time.get_ticks_usec() - t0
	_battle_build_count += 1
	if req == null:
		_play_sfx(&"hit", _SFX_HIT)
		_hud.show_toast("无法构建遭遇（%s），请检查遭遇与内容资源配置。" % trigger.encounter_id)
		return
	_resume_fallback_happened = false
	var start_err := runtime.gameplay_flow.start_encounter(req)
	if start_err != OK:
		if start_err != ERR_BUSY:
			_play_sfx(&"hit", _SFX_HIT)
			_hud.show_toast("开启遭遇失败（%s，错误码 %d），已保留当前探索状态。" % [trigger.encounter_id, start_err])
		return
	_play_sfx(&"hit", _SFX_HIT)


func _on_battle_settlement_failed(_result: BattleResult, err: Error) -> void:
	if not _is_flow_alive():
		return
	_play_sfx(&"hit", _SFX_HIT)
	_hud.show_toast("战斗结算失败（错误码 %d），原进度已受保护未受损。" % err)
	_refresh_all_views()


func _on_map_resume_failed(err: Error) -> void:
	if not _is_flow_alive() or _busy_flow:
		return
	_play_sfx(&"hit", _SFX_HIT)
	if _has_usable_active_room():
		_hud.show_toast("战后恢复原房间异常（错误码 %d），当前房间仍可继续探索。" % err)
		_refresh_all_views()
		return
	_busy_flow = true
	var fb_err := await _recover_to_safe_room(null, "")
	if not is_instance_valid(self):
		return
	_busy_flow = false
	if not _is_flow_alive():
		return
	if fb_err == OK:
		_resume_fallback_happened = true
		_hud.show_toast("原房间恢复异常（错误码 %d），已安全返回雾灯村。" % err)
		_refresh_all_views()
		return
	_resume_fallback_happened = true
	_hud.set_hud_visible(false)
	_hud.show_title("战后恢复原房间失败（错误码 %d），请读取存档或重新开始。" % err, runtime.save_repository.has_slot(_SLOT_ID))


func _has_usable_active_room() -> bool:
	if not _is_flow_alive():
		return false
	if runtime.exploration.is_suspended():
		return false
	var active_room := runtime.exploration.get_active_room()
	return active_room != null and active_room.is_inside_tree()


## 局部有限恢复辅助（仅在调用方持有 _busy_flow 锁且确认已失去有效活动房间时调用）：
## 先清理残留挂起/空态，再优先尝试回到原有效位置（若可用且非失败目标），最后回退至雾灯村安全点；不改动玩家存档或已提交进度。
func _recover_to_safe_room(preferred_location: LocationRecord = null, avoid_map_id: String = "") -> Error:
	if not _is_flow_alive():
		return ERR_UNAVAILABLE
	var clear_err := runtime.exploration.clear_active_map()
	if clear_err != OK:
		return clear_err
	var tried_village := false
	if (
		preferred_location != null
		and preferred_location.is_valid()
		and not preferred_location.map_id.is_empty()
		and preferred_location.map_id != avoid_map_id
		and runtime.exploration.has_map(preferred_location.map_id)
	):
		tried_village = (preferred_location.map_id == _MAP_VILLAGE)
		var prev_err := await runtime.exploration.enter_from_saved_location(preferred_location, &"", 0.0)
		if not is_instance_valid(self) or not _is_flow_alive():
			return ERR_UNAVAILABLE
		if prev_err == OK:
			return OK
		# 阶段 3 二次失败后再次清理空态，避免残留阻止最终安全点兜底
		var clear2_err := runtime.exploration.clear_active_map()
		if clear2_err != OK:
			return clear2_err
	if tried_village or avoid_map_id == _MAP_VILLAGE or not runtime.exploration.has_map(_MAP_VILLAGE):
		return ERR_UNAVAILABLE
	var village_err := await runtime.exploration.enter_map(_MAP_VILLAGE, "default", {}, &"", 0.0)
	if not is_instance_valid(self) or not _is_flow_alive():
		return ERR_UNAVAILABLE
	return village_err


func _on_battle_finished(result: BattleResult) -> void:
	if result == null:
		return
	var had_fallback := _resume_fallback_happened
	_resume_fallback_happened = false
	if result.outcome == BattleResult.Outcome.DEFEATED:
		_play_sfx(&"hit", _SFX_HIT)
		_hud.show_defeat("你在遭遇中倒下了（未覆盖原进度），请选择恢复方式：")
		return

	if (
		result.encounter_id == _WARDEN_ENCOUNTER
		and _is_active_room_first_party()
		and runtime.content_registry.get_entry_owner("encounters", _WARDEN_ENCOUNTER) == "base"
		and (result.outcome == BattleResult.Outcome.VICTORY or result.outcome == BattleResult.Outcome.SPARED)
	):
		runtime.quest_runner.dispatch_event("warden_resolved")
		if not had_fallback:
			_hud.show_toast("石像守卫已平息！返回雾灯村向向导汇报吧。")
	elif not had_fallback:
		if result.outcome == BattleResult.Outcome.FLED:
			_hud.show_toast("成功撤退！走出区域再进入可随时重新挑战。")
		else:
			_hud.show_toast("战斗结算完成！获得 %d 经验、%d 金币。" % [result.xp_gained, result.gold_gained])
	_refresh_room_visuals(runtime.exploration.get_active_room())
	_refresh_all_views()


func _on_global_action_pressed(action: StringName, context: StringName) -> void:
	if action == InputActionService.ACTION_MENU and context == FocusStackService.DEFAULT_CONTEXT:
		_open_pause_menu_if_allowed()


func _on_app_paused() -> void:
	if runtime == null or not runtime.is_booted():
		return
	if runtime.focus.get_active_context() == FocusStackService.DEFAULT_CONTEXT and not _pause_menu.is_open():
		_open_pause_menu_if_allowed("应用已切至后台暂停，按继续恢复探索。")


func _on_focus_lost() -> void:
	if not _is_flow_alive():
		return
	if runtime.exploration.get_active_room() != null and not _hud.is_title_visible() and not _hud.is_defeat_visible():
		_hud.show_toast("窗口已失焦，输入已安全清空。", 1.5)


func _on_focus_gained() -> void:
	if not _is_flow_alive():
		return
	_sync_ui_safe_layout()
	_refresh_all_views()


func _open_pause_menu_if_allowed(status_msg: String = "") -> void:
	if runtime == null or not runtime.is_booted() or _busy_flow:
		return
	if _hud.is_title_visible() or _hud.is_defeat_visible() or _hud.is_boot_error_visible() or _pause_menu.is_open():
		return
	if (
		runtime.dialogue.is_active()
		or runtime.battle.is_battle_active()
		or runtime.exploration.is_entering_map()
		or runtime.exploration.is_suspended()
		or runtime.exploration.get_active_room() == null
	):
		return
	var vc_on := runtime.virtual_controls != null and runtime.virtual_controls.visible
	var effective_msg := status_msg
	if effective_msg.is_empty() and _safe_mode_active:
		effective_msg = "当前处于纯第一方只读安全模式：试玩进度不会写入磁盘，原主档与备份均受保护。"
	_pause_menu.open_menu(vc_on, effective_msg)


func _on_pause_resume_requested() -> void:
	if _busy_flow:
		return
	_pause_menu.close_menu()


func _on_pause_save_requested(slot_id: String) -> void:
	save_game_to_slot(slot_id)


func _on_pause_load_requested(slot_id: String) -> void:
	load_game_from_slot(slot_id)


func _on_virtual_controls_toggled(enabled: bool) -> void:
	if runtime != null and runtime.virtual_controls != null:
		runtime.virtual_controls.visible = enabled
	_sync_ui_safe_layout()
	_refresh_all_views()


func _toggle_virtual_controls() -> void:
	if runtime == null or runtime.virtual_controls == null:
		return
	var next_vis := not runtime.virtual_controls.visible
	runtime.virtual_controls.visible = next_vis
	if _pause_menu.is_open():
		_pause_menu.set_virtual_controls_state(next_vis)
	_sync_ui_safe_layout()
	_refresh_all_views()


func _sync_ui_safe_layout() -> void:
	if not _is_flow_alive():
		return
	var vc := runtime.virtual_controls
	var vc_vis := vc != null and is_instance_valid(vc) and vc.visible
	var vp := get_viewport()
	var vp_size := vp.get_visible_rect().size if vp != null else Vector2(640.0, 360.0)
	if vc_vis:
		vc.refresh_layout()
		var safe_rect := vc.get_safe_area_rect()
		var joy_rect := vc.get_joystick_global_rect()
		var cancel_rect := vc.get_action_button_global_rect(InputActionService.ACTION_CANCEL)
		var menu_rect := vc.get_action_button_global_rect(InputActionService.ACTION_MENU)
		var left_inset := joy_rect.end.x + 8.0
		var right_bound := minf(cancel_rect.position.x, menu_rect.position.x)
		var right_inset := maxf(0.0, vp_size.x - right_bound + 8.0)
		_hud.apply_virtual_controls_layout(true, safe_rect, menu_rect)
		_hud.set_overlay_horizontal_insets(left_inset, right_inset)
		if is_instance_valid(_pause_menu):
			_pause_menu.set_horizontal_insets(left_inset, right_inset)
		if is_instance_valid(_dialogue_box):
			_dialogue_box.set_horizontal_insets(left_inset, right_inset)
		if is_instance_valid(_battle_overlay):
			_battle_overlay.set_horizontal_insets(left_inset, right_inset)
	else:
		var full_safe := Rect2(Vector2.ZERO, vp_size)
		_hud.apply_virtual_controls_layout(false, full_safe, Rect2())
		_hud.set_overlay_horizontal_insets(0.0, 0.0)
		if is_instance_valid(_pause_menu):
			_pause_menu.set_horizontal_insets(0.0, 0.0)
		if is_instance_valid(_dialogue_box):
			_dialogue_box.set_horizontal_insets(0.0, 0.0)
		if is_instance_valid(_battle_overlay):
			_battle_overlay.set_horizontal_insets(0.0, 0.0)


func _refresh_room_visuals(room: Node) -> void:
	if room == null or not is_instance_valid(room):
		return
	if not _is_active_room_first_party():
		return
	if room.has_method("sync_world_props"):
		room.call("sync_world_props", runtime.world_state)
	var warden_cleared := bool(runtime.world_state.get_flag(_WARDEN_CLEARED_FLAG, false))
	var warden_sprite := room.get_node_or_null("WardenZone/Sprite") as Node2D
	if warden_sprite != null:
		warden_sprite.visible = not warden_cleared
	var warden_tag := room.get_node_or_null("WardenZone/Tag") as CanvasItem
	if warden_tag != null:
		warden_tag.visible = not warden_cleared


func _resolve_active_map_label() -> String:
	var map_id := runtime.exploration.get_active_map_id()
	if map_id.is_empty():
		return "未进房"
	var base_name := map_id
	if runtime.content_registry != null and runtime.content_registry.has_entry("rooms", map_id):
		var entry := runtime.content_registry.get_entry("rooms", map_id)
		var disp := String(entry.get("display_name", "")).strip_edges()
		if not disp.is_empty():
			base_name = disp
	var mode_id := runtime.exploration.get_active_mode_id()
	var mode_label := "俯视" if mode_id.is_empty() else ("横版" if mode_id == &"side" else String(mode_id))
	var label := "%s（%s）" % [base_name, mode_label]
	return "[安全模式·只读] %s" % label if _safe_mode_active else label


func _refresh_all_views() -> void:
	if runtime == null or not runtime.is_booted():
		return
	var map_label := _resolve_active_map_label()
	var hero := runtime.world_state.get_character(_HERO_ID)
	var hp := hero.hp if hero != null else 0
	var max_hp := hero.max_hp if hero != null else 24
	var gold := runtime.world_state.get_item_count("currency:gold")
	var herbs := runtime.world_state.get_item_count(_HERB_ID)
	var stage := runtime.quest_runner.get_stage(_QUEST_ID)
	var obj := "与雾灯村向导交谈"
	match stage:
		"investigating":
			obj = "进入东侧回声矿洞，平息石像守卫"
		"warden_cleared":
			obj = "返回雾灯村向向导汇报"
		"completed":
			obj = "委托已完成！可自由探索或存读档"
	var vc_vis := runtime.virtual_controls != null and runtime.virtual_controls.visible
	_hud.update_hud(map_label, hp, max_hp, gold, herbs, obj, vc_vis)


func _play_sfx(sfx_id: StringName, stream: AudioStream) -> void:
	if runtime != null and runtime.audio != null and stream != null:
		runtime.audio.play_sfx(sfx_id, stream)


func _capture_native_battle_textures() -> void:
	if not _native_battle_textures.is_empty() or not is_instance_valid(_battle_overlay):
		return
	_native_battle_textures = {
		"soul_texture": _battle_overlay.soul_texture,
		"bullet_texture": _battle_overlay.bullet_texture,
		"default_enemy_texture": _battle_overlay.default_enemy_texture,
		"enemy_textures": _battle_overlay.enemy_textures.duplicate(false),
	}


func _restore_native_battle_textures() -> void:
	if _native_battle_textures.is_empty() or not is_instance_valid(_battle_overlay):
		return
	_battle_overlay.soul_texture = _native_battle_textures.get("soul_texture", null)
	_battle_overlay.bullet_texture = _native_battle_textures.get("bullet_texture", null)
	_battle_overlay.default_enemy_texture = _native_battle_textures.get("default_enemy_texture", null)
	var orig_map: Variant = _native_battle_textures.get("enemy_textures", {})
	if orig_map is Dictionary:
		_battle_overlay.enemy_textures = (orig_map as Dictionary).duplicate(false)


func _apply_battle_overlay_texture_override(decode_ctx: Dictionary) -> void:
	if runtime == null or not runtime.is_booted() or not is_instance_valid(_battle_overlay):
		return
	var repl := PackPresentationHelper.load_texture_from_registry(
		runtime.content_registry,
		_RES_SANDBOX_SPRITESHEET,
		decode_ctx
	)
	if repl == null:
		return
	_battle_overlay.soul_texture = _clone_atlas_if_compatible(_battle_overlay.soul_texture, repl)
	_battle_overlay.bullet_texture = _clone_atlas_if_compatible(_battle_overlay.bullet_texture, repl)
	_battle_overlay.default_enemy_texture = _clone_atlas_if_compatible(_battle_overlay.default_enemy_texture, repl)
	var updated_map: Dictionary = {}
	for k in _battle_overlay.enemy_textures:
		var v: Variant = _battle_overlay.enemy_textures[k]
		if v is Texture2D:
			updated_map[k] = _clone_atlas_if_compatible(v as Texture2D, repl)
		else:
			updated_map[k] = v
	_battle_overlay.enemy_textures = updated_map


static func _clone_atlas_if_compatible(orig: Texture2D, repl: Texture2D) -> Texture2D:
	if orig == null or repl == null or not (orig is AtlasTexture):
		return orig
	var at := orig as AtlasTexture
	if at.atlas != _SANDBOX_SPRITESHEET_TEX:
		return orig
	var sz := repl.get_size()
	if sz.x < at.region.end.x or sz.y < at.region.end.y:
		return orig
	var copy := at.duplicate(false) as AtlasTexture
	if copy == null:
		return orig
	copy.atlas = repl
	return copy


static func _classify_runtime_boot_failure(
	diags: Array[Dictionary],
	requested_packs: PackedStringArray,
	safe_mode: bool
) -> Dictionary:
	if safe_mode:
		return {
			"kind": "safe_mode_failed",
			"heading": "纯第一方安全模式启动失败",
			"allow_safe_mode": false,
		}
	if requested_packs.is_empty():
		return {
			"kind": "first_party",
			"heading": "游戏自身启动失败",
			"allow_safe_mode": false,
		}

	var has_first_party_stage := false
	var has_pack_evidence := false
	var has_quest_stage := false
	for d in diags:
		var stage := String(d.get("stage", ""))
		var src := String(d.get("source_label", "")).strip_edges()
		var pid := String(d.get("pack_id", "")).strip_edges()
		if _FIRST_PARTY_RUNTIME_STAGES.has(stage):
			has_first_party_stage = true
		if stage == "quests":
			has_quest_stage = true
		if not src.is_empty() or (not pid.is_empty() and pid != "base"):
			has_pack_evidence = true
		elif stage == "content" and pid != "base":
			has_pack_evidence = true

	if has_pack_evidence or (has_quest_stage and not has_first_party_stage):
		return {
			"kind": "player_packs",
			"heading": "玩家内容包加载失败",
			"allow_safe_mode": true,
		}
	return {
		"kind": "first_party",
		"heading": "游戏自身启动失败",
		"allow_safe_mode": false,
	}


static func _are_all_manifest_config_errors(diags: Array[Dictionary]) -> bool:
	var error_count := 0
	for d in diags:
		if String(d.get("severity", "error")) == "warning":
			continue
		error_count += 1
		var code := String(d.get("code", ""))
		var pid := String(d.get("pack_id", "")).strip_edges()
		if not pid.is_empty() or not _MANIFEST_CONFIG_ERROR_CODES.has(code):
			return false
	return error_count > 0


static func _format_boot_diagnostics(kind: String, diags: Array[Dictionary], allow_safe_mode: bool) -> String:
	var lines: Array[String] = []
	if diags.is_empty():
		lines.append("• 未获取到详细诊断条目，请检查控制台日志。")
	else:
		for i in range(diags.size()):
			var d := diags[i]
			var code := String(d.get("code", "UNKNOWN"))
			var src := String(d.get("source_label", "")).strip_edges()
			var pid := String(d.get("pack_id", "")).strip_edges()
			var rid := String(d.get("room_id", "")).strip_edges()
			var msg := String(d.get("message", ""))
			var loc_parts: Array[String] = []
			if not src.is_empty():
				loc_parts.append("来源: %s" % src)
			if not pid.is_empty():
				loc_parts.append("包ID: %s" % pid)
			if not rid.is_empty():
				loc_parts.append("房间: %s" % rid)
			var loc_prefix := ("[%s] " % " / ".join(loc_parts)) if not loc_parts.is_empty() else ""
			lines.append("%d. %s[%s] %s" % [i + 1, loc_prefix, code, msg])
			var hint := _suggest_fix_for_code(code)
			if not hint.is_empty():
				lines.append("   处理建议：%s" % hint)

	if kind == "pack_config":
		lines.append("说明：请检查内容包目录与 pack_order.json，修正后重启游戏（或删除 pack_order.json 恢复自动发现）。")
	elif kind == "player_packs":
		lines.append("说明：上述问题来自已安装的玩家内容包，移出故障包或调整 pack_order.json 顺序后重启即可恢复。")
	elif kind == "safe_mode_failed":
		lines.append("说明：纯第一方安全模式仍无法启动，请检查游戏本体资源或日志后重启。")
	else:
		lines.append("说明：此故障属于游戏本体或运行配置问题，并非玩家内容包所致，请检查对应配置或内容资源。")

	if allow_safe_mode:
		lines.append("安全模式选项：你也可以先进入「纯第一方只读安全模式」试玩或查看存档恢复提示（不会覆盖任何原有磁盘存档，也不会修改内容包目录）。")
	return "\n".join(lines)


static func _suggest_fix_for_code(code: String) -> String:
	match code:
		"MISSING_MANIFEST":
			return "请确认该内容包根目录包含 pack.json（勿多嵌套一层目录），或先从内容包目录移出该文件。"
		"INVALID_MANIFEST_JSON", "UNKNOWN_MANIFEST_KEY", "INVALID_PACK_ID", "INVALID_PACK_KIND", "INVALID_PACK_VERSION", "INVALID_ENGINE_COMPAT", "INVALID_DEPENDENCIES", "INVALID_OVERRIDES":
			return "请检查该内容包的 pack.json 字段格式，或联系内容包作者更新后重启。"
		"ENGINE_VERSION_INCOMPATIBLE":
			return "该内容包要求的引擎版本与当前版本不兼容，请更新内容包或移除后重启。"
		"MISSING_OR_OUT_OF_ORDER_DEPENDENCY":
			return "请确认前置依赖包已安装，并在 pack_order.json 的 enabled 列表中将其排到当前包之前，然后重启游戏。"
		"DEPENDENCY_VERSION_MISMATCH":
			return "请安装满足版本范围要求的前置依赖包，或移除当前内容包后重启。"
		"INVALID_DEPENDENCY_KIND":
			return "玩法数据包（datapack）禁止依赖纯表现资源包（resourcepack），请联系作者修正依赖声明或移除该包。"
		"DUPLICATE_PACK_ID":
			return "请只保留其中一个重复的包文件/目录，或在 pack_order.json 中仅启用一份。"
		"MISSING_ORDERED_PACK":
			return "请将缺失的内容包放回目录，或从 pack_order.json 的 enabled 列表中删除该条目。"
		"INVALID_PACK_ORDER_JSON", "INVALID_PACK_ORDER_ENABLED", "UNKNOWN_PACK_ORDER_KEY", "UNSUPPORTED_PACK_ORDER_SCHEMA":
			return "请修复 pack_order.json 的 UTF-8 JSON 格式（形如 {\"enabled\": [\"pack.zip\"]}），或删除该文件恢复自动发现。"
		"OVERRIDE_NOT_ALLOWED", "RESOURCE_OVERRIDE_NOT_ALLOWED", "UNDECLARED_OVERRIDE":
			return "该包尝试覆盖未向玩家开放的游戏目标或缺少 pack.json.overrides 声明，请移除该内容包或联系作者修正。"
		_:
			return ""
