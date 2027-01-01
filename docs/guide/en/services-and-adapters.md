# Native Services & Optional Third-Party Adapters

L2 services (`addons/starweave/engine/services/`) collaborate using native Godot `Node`, `CanvasLayer`, `AudioStreamPlayer`, `Camera2D` and `Signal` primitives. L3 optional adapters (`addons/starweave/engine/adapters/`) integrate selected community plugins cleanly without embedding any third-party source code.

## 1. Seven L2 Godot Native Services

| Service class | Core responsibility | Key usage & invariants |
| --- | --- | --- |
| `FocusStackService` | Ordered input focus stack | Default bottom context is `&"gameplay"`. Menus and dialogues call `push_context(&"menu", owner)` for a token; focus reclaims automatically on pop or when the owner node is freed |
| `AppLifecycleService` | Window focus loss, backgrounding & resume forwarding | Deduplicates OS notifications, emits `input_reset_requested` before background/focus-loss handling, and lets your game control pause/resume timing |
| `InputActionService` | Unified logical actions & movement vector | Shares `move_*`, `confirm`, `cancel`, `menu` across keyboard, gamepad and virtual touch; menu focus prevents input leaking to `&"gameplay"`; losing focus or rebinding keys clears stale held states |
| `VirtualControlsOverlay` | Replaceable default multi-touch overlay | Tracks independent touch indices for concurrent left-stick movement and right-hand action presses; maps physical screen safe areas to logical viewport coordinates (`map_display_safe_area_to_viewport()`, compatible with `canvas_items` and `viewport` stretch letterboxing) and adapts on `Viewport.size_changed` |
| `AudioService` | BGM & SFX channel pool | Continues identical BGM tracks seamlessly across room transitions. Nested audio overrides can push and restore via `push_bgm_snapshot()` / `pop_and_restore_bgm()` |
| `SceneTransitionService` | Re-entrancy-locked scene swap & fade mask | Single in-flight transition lock; target load/mount failures retain the current active room instead of leaving a black screen |
| `CameraService` + `DefaultCameraDriver` | Native `Camera2D` coordinator & default driver | Target following, smooth damping, `int32` bounds clamping, zoom, snap teleport and peak-preserving shake—zero third-party dependencies via `DefaultCameraDriver` |
| `DialogueService` | Dialogue sessions, focus & staging commit coordinator | Uses built-in L1 `DeclarativeDialogueDriver` by default; enforces one uniform pipeline: clone `staging` → execute driver step → commit atomically to authoritative `WorldState` |

### Sharing Audio Between Combat and Story Logic

When `BattleRunner` is configured with `AudioService` and a `BattleRequest` supplies `bgm_id` and `bgm_stream`, combat manages its own BGM snapshot automatically—your game should not push a duplicate snapshot for the same fight. If story logic switches to a different track before the battle ends, `BattleRunner` preserves the newly playing track.

When managing overlapping audio segments of your own, call `push_bgm_snapshot_token()` and keep the returned positive integer token (`0` means the stack is full and no snapshot was stored). On exit, call `release_bgm_snapshot(token)` on the same service—playback restores only if that token is still at the top of the stack. Pass `release_bgm_snapshot(token, false)` to remove your snapshot silently when another system has already taken over music.

### DialogueService Domain Commit Boundary

Both `DialogueService.start_dialogue()` and `DialogueService.advance()` treat `WorldState.commit_from_staging(staging) == OK` as the single unambiguous commit line:

- **Failure or interruption before commit**: `staging` is discarded, authoritative `WorldState` remains untouched, and a non-`OK` `Error` is returned.
- **After commit returns `OK`**: Domain changes have applied exactly once and are never rolled back. Even if a signal observer immediately changes scenes or removes `DialogueService` from the tree, the method still returns `OK` to report the committed state truthfully while releasing focus, cancelling the driver and suppressing stale `line_presented` signals. Check `is_active()` or listen to `dialogue_ended` to know whether the UI session continues.

---

## 2. Lightweight Optional Third-Party Adapters (Zero Embedded Source)

`addons/starweave/` embeds **no** third-party plugin source code, preventing path, Autoload or version conflicts when games upgrade community plugins independently. The two optional adapters below have been integration-tested against **Godot 4.8 Standard** with these exact upstream versions (newer upstream releases must be verified separately):

- **`PhantomCameraDriver`**: tested with `phantom-camera v0.12.1.1` (commit `83f3b1a`, MIT).
- **`DialogueManagerDriver`**: tested with `godot-dialogue-manager v4.3.0` (commit `48d7f71`, MIT).

### Accurate Boundaries for Optional Fallback & Plugin Removal

1. **Running without third-party plugins**: Starweave has no dependency on either plugin. Writing your boot script using the "detect first, load dynamically" pattern in Section 3 allows the exact same script to parse and run with zero plugins installed, automatically using `DefaultCameraDriver` and `DeclarativeDialogueDriver` (assuming you provide native declarative data for dialogue IDs that should work without the plugin).
2. **No silent fallback on explicit IDs**: Automatic fallback belongs strictly to your startup assembly logic. Calling `select_driver(&"missing")` or `bind_driver_set(choices, &"missing")` with an unregistered ID returns `ERR_DOES_NOT_EXIST` and leaves state unchanged.
3. **Cleaning up your project when removing a third-party plugin**: If you placed `PhantomCameraHost` / `PhantomCamera2D` nodes in scenes, enabled the plugin in `project.godot`, or referenced third-party types directly in scripts, removing that plugin still requires removing those plugin settings and plugin-specific scene nodes (or providing native replacements). The engine does not auto-convert third-party assets into native formats.

---

<a id="dual-plugin-setup"></a>

## 3. Complete Dual-Plugin Startup Assembly with a Single `EngineHost`

This authoritative startup script parses and runs cleanly with **neither plugin**, **either plugin alone**, or **both plugins enabled**—locking all candidate sets together in one `engine_host.start([...])` call and avoiding unconditional top-level `preload()` on third-party `.dialogue` resources:

```gdscript
extends Node2D

const OPTIONAL_GDM_GUARD_PATH := "res://dialogues/guard.dialogue"

var world := WorldState.new()
var catalog := ActionCatalog.new()
var quests: QuestRunner = null
var registry: ContentRegistry = null

@onready var engine_host := EngineHost.new()
@onready var focus := FocusStackService.new()
@onready var lifecycle := AppLifecycleService.new()
@onready var input_svc := InputActionService.new()
@onready var camera_svc := CameraService.new()
@onready var dialogue_svc := DialogueService.new()
@onready var player := Node2D.new()

var main_camera: Camera2D = null
var pcam_drv: PhantomCameraDriver = null
var gdm_drv: DialogueManagerDriver = null

func _ready() -> void:
	# 1. Initialize first-party native content and domain models (works even with zero third-party plugins)
	var act_err := catalog.register_builtin_actions()
	if act_err != OK:
		push_error("Failed to register built-in actions: %s" % error_string(act_err))
		return

	var base_defs := {
		"dialogues": {
			"base:guard": {
				"id": "base:guard",
				"nodes": {
					"start": {
						"speaker": "Guard",
						"text": "Pay 10 gold to pass.",
						"choices": [
							{
								"text": "Pay 10 gold",
								"next": "granted",
								"condition": {"type": "item_at_least", "item": "base:gold", "count": 10},
								"actions": [
									{"action": "remove_item", "params": {"item": "base:gold", "count": 10}},
									{"action": "set_flag", "params": {"flag": "gate_open", "value": true}},
								],
							},
							{"text": "Leave", "next": "END"},
						],
					},
					"granted": {"speaker": "Guard", "text": "You may pass!", "next": "END"},
				},
			},
		},
	}
	var pack_res := PackLoader.new().load_packs("0.1.0", base_defs)
	if not pack_res.ok:
		push_error("Failed to load base definitions (%s): %s" % [error_string(pack_res.error), str(pack_res.diagnostics)])
		return
	registry = pack_res.registry
	quests = QuestRunner.new(world, catalog)
	var quest_err := quests.load_from_registry(registry)
	if quest_err != OK:
		push_error("Failed to load quest definitions: %s" % error_string(quest_err))
		return

	# 2. Mount EngineHost and L2 native services
	add_child(engine_host)
	add_child(focus)
	add_child(lifecycle)
	add_child(input_svc)
	add_child(camera_svc)
	add_child(dialogue_svc)
	add_child(player)
	# Reuse an existing Camera2D in the main scene (e.g. one holding a PhantomCameraHost) or create one
	main_camera = get_node_or_null("Camera2D") as Camera2D
	if main_camera == null:
		main_camera = Camera2D.new()
		add_child(main_camera)
	input_svc.bind_services(focus, lifecycle)

	# 3. Build candidate sets (each defaulting to its built-in GDScript implementation)
	var cam_choices := ImplementationSet.new(DefaultCameraDriver.new())
	var initial_cam_id: StringName = &""
	if PhantomCameraDriver.is_plugin_available(get_tree()):
		pcam_drv = PhantomCameraDriver.new()
		var add_cam_err := cam_choices.add(&"phantom", pcam_drv)
		if add_cam_err != OK:
			push_error("Failed to register PhantomCameraDriver: %s" % error_string(add_cam_err))
			return
		# If main_camera already has a PhantomCameraHost child, bind it into standby first
		# so it cannot override DefaultCameraDriver if we start on the default driver
		var existing_host := main_camera.get_node_or_null("PhantomCameraHost")
		var host_bound := false
		if existing_host != null:
			var host_err := pcam_drv.bind_phantom_host(existing_host)
			if host_err != OK:
				push_error("Failed to register PhantomCameraHost: %s" % error_string(host_err))
				return
			host_bound = true
		# Only select &"phantom" initially when both host and room PhantomCamera2D exist
		var room_pcam := get_node_or_null("PhantomCamera2D") as Node2D
		if host_bound and room_pcam != null:
			var pcam_err := pcam_drv.bind_phantom_camera(room_pcam)
			if pcam_err != OK:
				push_error("Failed to bind PhantomCamera2D: %s" % error_string(pcam_err))
				return
			initial_cam_id = &"phantom"

	var dlg_choices := ImplementationSet.new(DeclarativeDialogueDriver.new(registry))
	var initial_dlg_id: StringName = &""
	if DialogueManagerDriver.is_plugin_available(get_tree()):
		# Load .dialogue resources dynamically only when the plugin is active—never unconditional preload()
		if ResourceLoader.exists(OPTIONAL_GDM_GUARD_PATH):
			var loaded_res := ResourceLoader.load(OPTIONAL_GDM_GUARD_PATH)
			if loaded_res == null:
				push_warning("Failed to load third-party dialogue; keeping default declarative dialogue: %s" % OPTIONAL_GDM_GUARD_PATH)
			else:
				gdm_drv = DialogueManagerDriver.new()
				var reg_err := gdm_drv.register_resource("base:guard", loaded_res)
				if reg_err == OK:
					var add_dlg_err := dlg_choices.add(&"dialogue_manager", gdm_drv)
					if add_dlg_err != OK:
						push_error("Failed to register DialogueManagerDriver: %s" % error_string(add_dlg_err))
						return
					initial_dlg_id = &"dialogue_manager"
				else:
					push_warning("Failed to register third-party dialogue resource; keeping default: %s" % error_string(reg_err))
					gdm_drv = null

	# 4. Lock all candidate sets together in one EngineHost.start() call
	var start_err := engine_host.start([cam_choices, dlg_choices])
	if start_err != OK:
		push_error("EngineHost batch start failed: %s" % error_string(start_err))
		return

	# 5. Bind each service once during startup and finish camera/dialogue wiring
	var bind_cam_set_err := camera_svc.bind_driver_set(cam_choices, initial_cam_id)
	if bind_cam_set_err != OK:
		push_error("Failed to bind camera driver set: %s" % error_string(bind_cam_set_err))
		return
	var bind_cam_err := camera_svc.bind_camera(main_camera)
	if bind_cam_err != OK:
		push_error("Failed to bind Camera2D: %s" % error_string(bind_cam_err))
		return
	camera_svc.set_follow_target(player, true)

	var cfg_dlg_err := dialogue_svc.configure(registry, world, catalog, quests, focus)
	if cfg_dlg_err != OK:
		push_error("Failed to configure DialogueService: %s" % error_string(cfg_dlg_err))
		return
	var bind_dlg_set_err := dialogue_svc.bind_driver_set(dlg_choices, initial_dlg_id)
	if bind_dlg_set_err != OK:
		push_error("Failed to bind dialogue driver set: %s" % error_string(bind_dlg_set_err))
		return
```

---

## 4. Adapter-Specific Usage & Behavior Notes

### A. `PhantomCameraDriver` Scene Setup & Control Handover

- **Scene nodes**: After installing and enabling `phantom-camera v0.12.1.1`, place a `PhantomCameraHost` under your persistent `Camera2D` and place `PhantomCamera2D` nodes inside your room scenes.
- **Binding a room's `PhantomCamera2D` on entry (snippet)**:

```gdscript
if pcam_drv != null:
	var pcam_err := pcam_drv.bind_phantom_camera(room_phantom_camera_2d)
	if pcam_err != OK:
		push_error("Failed to bind room PhantomCamera2D: %s" % error_string(pcam_err))
```

- **How camera control handover works**:
  - When taking over `Camera2D`, `PhantomCameraDriver` locates the first `PhantomCameraHost` child (or reuses the one registered via `bind_phantom_host()`), snapshots its original `host_layers`, `process_mode` and `Camera2D.top_level`, and syncs cached zoom, damping, limits and follow target onto the active `PhantomCamera2D` (preserving designer-configured non-`NONE` follow modes such as `FRAMED`).
  - When switching back to `DefaultCameraDriver` via `camera_svc.select_driver()`, `on_camera_unbound()` stops shake, resets noise, sets `process_mode = Node.PROCESS_MODE_DISABLED` and `set_host_layers(0)` on the host, and restores `Camera2D.top_level` and `offset` without deleting your nodes—ensuring the third-party host stops overriding the default camera. Re-bind with `camera_svc.bind_camera(main_camera)` so the default driver takes control.
  - If your game starts on `DefaultCameraDriver` while a `PhantomCameraHost` is already mounted under `Camera2D`, call `pcam_drv.bind_phantom_host(host)` during startup so it enters standby; later switching to `camera_svc.select_driver(&"phantom")` and re-calling `bind_camera(main_camera)` cleanly restores the original host configuration.

### B. `DialogueManagerDriver` `.dialogue` Script Bridge

First-party `.dialogue` scripts can call the adapter's isolated state bridge helpers (all queries are read-only; all mutations execute through the `ActionCatalog` whitelist against that step's isolated `staging` copy, obeying the ADR-0007 commit line). The example below matches Section 3's `base:guard` declarative dialogue and can be saved as `res://dialogues/guard.dialogue`:

```text
~ start
Guard: Pay 10 gold to pass. [#npc]
- Pay 10 gold [if has_item("base:gold", 10) /] => granted
- Secret phrase [#hide_if_disabled] [if has_flag("secret") /] => END
- Leave => END

~ granted
do remove_item("base:gold", 10)
do set_flag("gate_open", true)
Guard: You may pass!
=> END
```

- **Combining with quest stage checks**: If you have defined and advanced a `base:gate` quest in `QuestRunner`, combine item and quest predicates in one condition (see [Domain State, Narrative, Packs & Saves](domain-and-saves.md#action-quest-engine)):

```text
- Pay 10 gold [if has_item("base:gold", 10) and is_quest_stage("base:gate", "permitted") /] => granted
```

- **Available read-only bridge queries**: `has_flag(id)`, `get_flag(id, default)`, `get_item_count(id)`, `has_item(id, count := 1)`, `get_quest_stage(quest_id)`, `is_quest_stage(quest_id, stage)`.
- **Available whitelisted bridge mutations**: `run_action(action_name, params)`, `set_flag(id, value)`, `clear_flag(id)`, `add_item(id, count := 1)`, `remove_item(id, count := 1)`.
- **Synchronous fail-closed boundary**: The v1 synchronous `DialogueService` contract accepts only synchronous bridge actions. If a `.dialogue` script awaits an async expression (such as `do wait(1.0)`), the adapter seals that step's bridge object, returns `ERR_UNAVAILABLE`, and discards `staging` so partial or delayed writes never leak.
- **Content security split**: `.dialogue` scripts are strictly for trusted first-party content shipped with your game; player content packs continue using pure JSON via `PackLoader` + `DeclarativeDialogueDriver`.

Back to [User Guide Index](index.md).
