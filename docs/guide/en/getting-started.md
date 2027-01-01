# Quick Start & Default Runtime Setup

Starweave is distributed as a standard Godot add-on under `addons/starweave/`. Your game always owns the persistent main scene, startup timing, pausing, UI and scene transitions. Every default module is implemented in pure GDScript, so everyday authoring and playtesting require only **Godot 4.8 Standard**—no third-party plugins, Rust or .NET needed.

## 1. Install the Add-On in a Blank or Existing Godot 4.8 Project

Starweave ships as a standard Godot add-on folder under `addons/starweave/`. The candidate release archive `starweave-addon-0.1.0.zip` starts directly at `addons/starweave/` (no extra wrapper folder) and supports three equivalent installation methods (avoid mounting the entire source repository root as a Git submodule under `addons/`, as that creates a `starweave/addons/starweave/` double nesting and prevents Godot from locating scripts and scenes):

1. **Option 1: Godot 4.8 Built-In Asset Installer (Recommended)**
   - If you also downloaded `starweave-addon-0.1.0.zip.sha256`, verify file integrity first with `sha256sum -c starweave-addon-0.1.0.zip.sha256` (SHA-256 checks transfer integrity only and is **not** a cryptographic publisher signature).
   - Open your project in Godot 4.8 → top **Asset Store / AssetLib** → **Import...** → pick `starweave-addon-0.1.0.zip` → keep the default **Ignore Asset Root unchecked** → verify every preview path sits under `res://addons/starweave/` with no conflicts → confirm installation.
2. **Option 2: Extract the Release ZIP Directly into the Project Root**
   - Run `unzip starweave-addon-0.1.0.zip -d <your_project_dir>/` (or extract directly into the directory containing `project.godot`).
3. **Option 3: Copy `addons/starweave/` Manually**
   - Copy the `addons/starweave/` folder from the extracted archive (or from this repository) to **`res://addons/starweave/`** in your Godot 4.8 Standard project.

Verify the folder layout so key files sit directly at these paths (without an extra `starweave/addons/starweave/` wrapper):

```text
Your Godot Project/
├── project.godot
└── addons/
    └── starweave/
        ├── plugin.cfg
        ├── plugin.gd
        ├── runtime/
        │   └── game_runtime.tscn
        ├── authoring/public/
        ├── ui/public/
        ├── packs/public/
        └── engine/
```

Open the project in the Godot editor (or run `godot --headless --path . --import` once in your project root) and wait for import and global script class scanning to finish. All public `class_name` types (`GameRuntime`, `RuntimeBootConfig`, `WorldState`, `ExplorationRunner`, `BattleRunner`, `SaveRepository`, etc.) are then immediately available.

**Existing project compatibility, global `class_name` conflicts & upgrading an existing folder:**

- **Blank vs. existing projects**: Blank projects work out of the box. Existing game projects are supported when `res://addons/starweave/` does not already exist and no global `class_name` conflicts occur. Extracting or importing the release archive writes only inside `addons/starweave/` and **never overwrites** your project's `README.md`, `LICENSE`, `project.godot`, or other `addons/<plugin>/` directories (only actively enabling the editor plugin updates `[editor_plugins]` in `project.godot` as normal Godot behavior).
- **Upgrading or replacing an existing `addons/starweave/` folder**: If your project already contains an older or customized `addons/starweave/` folder, **do not blindly merge-overwrite it** (merging leaves stale `.gd`, `.uid`, or custom files behind). Instead, **back up your project and old `addons/starweave/` → delete the old `addons/starweave/` folder completely → extract or copy the new release cleanly → re-import and verify**; restore from backup if anything goes wrong.
- **Godot global `class_name` conflicts**: This add-on registers generic public global classes (such as `GameRuntime`, `WorldState`, `ItemResource`, and `CharacterResource`). If your existing project declares a global class with the same name, `godot --headless --import` may still exit with code `0`, yet depending on scan order one definition shadows the other and loading the shadowed script fails with `Parse Error: Class "<Name>" hides a global script class.` (or cascades into parse errors on dependent resources). Inspect the editor/console log to find the conflicting script, rename your project's local `class_name` (or remove its global `class_name` and use explicit `preload(...)`), and re-import the project.

**Running the engine vs. enabling the editor plugin:**

- **Building your game, running `GameRuntime`, and using first-party native scenes/resources**: completing installation and import is all you need. You do **not** need to enable the editor plugin in Project Settings, add global Autoloads, or register modules as individual plugins.
- **Using the in-editor Content Pack Workbench (`内容包工作台`) Dock or Inspector action parameter helper** (primarily for creating and exporting player content packs): enable **Starweave** under **Project → Project Settings → Plugins** (Godot updates `[editor_plugins]` in `project.godot` normally; uncheck it anytime to uninstall cleanly).

<a id="first-room"></a>

## 2. Build Your First Playable Room (Recommended First Step)

Right after placing `addons/starweave/` into a blank Godot 4.8 project, you do not need to learn the five-layer architecture, content bundle compilation, extension manifests or battle settlement. In three steps you can build a visible, movable 2D top-down room with solid wall collision.

### 2.1 Create the Room Scene `res://rooms/first_room.tscn`

Create a new 2D scene with a plain `Node2D` root renamed to `FirstRoom`, build the node tree below, and save it as `res://rooms/first_room.tscn`:

```text
FirstRoom (Node2D)
├── Floor (ColorRect)
├── NorthWall (StaticBody2D)
│   ├── CollisionShape2D (RectangleShape2D)
│   └── Visual (ColorRect)
├── Entries (Node2D)
│   └── default (Marker2D)
└── Player (CharacterBody2D)
    ├── CollisionShape2D (RectangleShape2D)
    └── Body (ColorRect)
```

Key Inspector properties for each node (all native Godot nodes, zero external art assets):

| Node path | Key Inspector properties | Purpose |
| --- | --- | --- |
| `Floor` | `z_index = -10`; under **Layout → Transform**, set `Position = (0, 0)` and `Size = (480, 288)`; `Color = Color(0.18, 0.22, 0.28)` | Dark visible floor area |
| `NorthWall` | `Position = (240, 24)` | Solid wall along the north edge (`StaticBody2D`) |
| `NorthWall/CollisionShape2D` | New `RectangleShape2D` with `Size = (480, 48)` | Collision shape that blocks the player |
| `NorthWall/Visual` | Under **Layout → Transform**, set `Position = (-240, -24)` and `Size = (480, 48)`; `Color = Color(0.38, 0.46, 0.58)` | Visible rectangle matching the wall collider |
| `Entries/default` | `Position = (240, 144)` | Default spawn marker when entering the room |
| `Player` | Keep the exact node name `Player` (initial position can be anything; entering the room snaps it to `Entries/default`) | Controlled actor automatically located by the default exploration mode |
| `Player/CollisionShape2D` | New `RectangleShape2D` with `Size = (24, 24)` | Player collision box |
| `Player/Body` | Under **Layout → Transform**, set `Position = (-12, -12)` and `Size = (24, 24)`; `Color = Color(0.95, 0.78, 0.28)` | Centered visible player square |

### 2.2 Create the Persistent Main Scene `res://main.tscn` & Minimal Boot Script

Create a new scene `res://main.tscn` with a `Node2D` root named `Main`, attach `res://main.gd`, and paste this complete script (if you already instanced `res://addons/starweave/runtime/game_runtime.tscn` as a child node in the editor, replace the instantiate lines with `runtime = $GameRuntime`):

```gdscript
extends Node2D

const RUNTIME_SCENE := preload("res://addons/starweave/runtime/game_runtime.tscn")
const FIRST_ROOM_SCENE := preload("res://rooms/first_room.tscn")

var runtime: GameRuntime = null


func _ready() -> void:
	# 1. Mount the official default entry (includes built-in Rooms, Battles and MainCamera children)
	runtime = RUNTIME_SCENE.instantiate() as GameRuntime
	add_child(runtime)

	# 2. Boot default capabilities (disable on-screen virtual controls for desktop keyboard testing if desired)
	var cfg := RuntimeBootConfig.new()
	cfg.enable_virtual_controls = false
	var boot_err := runtime.boot(cfg)
	if boot_err != OK:
		push_error("GameRuntime boot failed (%s): %s" % [error_string(boot_err), str(runtime.get_boot_diagnostics())])
		return

	# 3. Register and enter your first room
	var reg_err := runtime.exploration.register_map("first_room", FIRST_ROOM_SCENE)
	if reg_err != OK:
		push_error("Failed to register map: %s" % error_string(reg_err))
		return

	var enter_err := await runtime.exploration.enter_map("first_room", "default")
	if enter_err != OK:
		push_error("Failed to enter room: %s" % error_string(enter_err))
```

### 2.3 Run, Expected Result & Troubleshooting

Press **F6** to run `res://main.tscn` (or set it as your Main Scene and press **F5**):

- **What you should see**: The camera snaps onto the yellow player square centered on the dark floor, with the slate-blue north wall above it. Press **Arrow keys** or **W A S D** to move smoothly in eight directions; walking north stops cleanly against the wall. (Remove `cfg.enable_virtual_controls = false` if you also want to preview the default virtual joystick and action buttons.)
- **Cannot see the player or floor**: Check that `Floor.z_index` is negative (so it stays behind the player), that `Size` width and height under **Layout → Transform** are both greater than `0` on `Player/Body` and `Floor`, and that no other `Camera2D` in your main scene has `enabled = true` or called `make_current()`.
- **Player is visible but does not move**: Confirm the player node is a `CharacterBody2D` named exactly `Player` (otherwise `TopDownExplorationMode` cannot locate it) and that no overlay has pushed `&"menu"` or `&"dialogue"` focus onto `FocusStackService`.
- **Player walks through the wall**: Confirm `NorthWall` is a `StaticBody2D` and both `NorthWall/CollisionShape2D` and `Player/CollisionShape2D` have non-empty `RectangleShape2D` shapes with `Disabled` unchecked.
- **`GameRuntime` class not found**: Verify the add-on sits directly at `res://addons/starweave/runtime/game_runtime.gd` and let Godot finish importing the project once.

### 2.4 Where to Go Next from This Room

Once your first room is running, pick the next guide based on what you want to add:

- Add NPC dialogue, map portals, encounter zones and Inspector-authored resources: [First-Party Content Authoring](authoring.md).
- Connect top-down and side-scrolling rooms with two combat implementations, returns and defeat handling: [From Room to Battle and Back](gameplay-flow.md).
- Mount zero-asset default dialogue boxes, pause/save menus and battle overlays: [Optional Default UI & Cross-Platform Input](default-ui-and-input.md).
- Let players build and install custom expansion rooms and packs for your game: [Player Content Packs Overview](player-packs.md).

## 3. Minimal Console Smoke Test & Boot Modes

### 3.1 Console Smoke Test (Verify Dialogue & World State Without a Room)

If you only want a quick headless or console check confirming that `GameRuntime`, declarative dialogue, camera follow and `WorldState` are wired properly, attach this script to any `Node2D` scene and watch the **Output** panel:

```gdscript
extends Node2D

const RUNTIME_SCENE := preload("res://addons/starweave/runtime/game_runtime.tscn")

var runtime: GameRuntime = null
var player := Node2D.new()


func _ready() -> void:
	# 1. Mount the default entry (or use get_node("GameRuntime") if instanced in the editor)
	runtime = RUNTIME_SCENE.instantiate() as GameRuntime
	add_child(runtime)

	# 2. Prepare one-shot boot config (or call runtime.boot() directly to use Inspector defaults)
	var cfg := RuntimeBootConfig.new()
	cfg.save_dir = "user://my_game_saves"
	cfg.base_definitions = {
		"dialogues": {
			"base:welcome": {
				"id": "base:welcome",
				"nodes": {
					"start": {
						"speaker": "Guide",
						"text": "Welcome to the default native world.",
						"actions": [
							{"action": "set_flag", "params": {"flag": "met_guide", "value": true}},
						],
						"next": "END",
					},
				},
			},
		},
	}

	# 3. Boot explicitly once from the parent main scene _ready() and inspect errors/diagnostics
	var boot_err := runtime.boot(cfg)
	if boot_err != OK:
		push_error("GameRuntime boot failed (%s): %s" % [error_string(boot_err), str(runtime.get_boot_diagnostics())])
		return

	# 4. Use assembled public modules and Godot signals directly
	player.position = Vector2(110.0, 85.0)
	add_child(player)
	runtime.camera.set_follow_target(player, true)

	runtime.dialogue.line_presented.connect(func(line: DialogueLineView) -> void:
		print("[%s] %s" % [line.speaker, line.text])
	)
	var dlg_err := runtime.dialogue.start_dialogue("base:welcome", "start")
	if dlg_err != OK:
		push_error("Failed to start dialogue: %s" % error_string(dlg_err))
		return

	print("Flag met_guide = ", runtime.world_state.get_flag("met_guide", false))
```

### 3.2 Explicit `boot(config)` vs. `auto_boot_on_ready`

`GameRuntime` offers two startup modes—**choose one and do not mix them**:

- **Explicit `boot(config)` (recommended default)**: `GameRuntime.auto_boot_on_ready` defaults to `false`. Because Godot runs child `_ready()` callbacks **before** the parent scene's `_ready()`, keeping this `false` guarantees your main scene can build `RuntimeBootConfig` (content definitions, player pack paths, custom `ImplementationSet`s, external containers or save directory) and call `runtime.boot(cfg)` once.
- **`auto_boot_on_ready = true`**: Only for minimal prototypes that rely purely on Inspector exports with no `RuntimeBootConfig` passed from code. Connect `runtime.runtime_booted` or inspect `runtime.is_booted()` and `runtime.get_last_boot_error()` in the parent's `_ready()`.
- **Never combine both**: If `auto_boot_on_ready = true`, the runtime is already booted by the time the parent `_ready()` runs, so calling `runtime.boot(...)` again returns `ERR_ALREADY_IN_USE`.

## 4. Customizing Content, Extensions & Scene Bindings with `RuntimeBootConfig`

<a id="runtime-boot-extensions"></a>

### 4.1 Extension Sets, Custom Actions & Optional Feature Switches

Any field left unset on `RuntimeBootConfig` falls back to the Inspector export defaults on `GameRuntime`:

```gdscript
var exp_modes := ImplementationSet.new(TopDownExplorationMode.new())
if exp_modes.add(&"side_view", SideScrollExplorationMode.new()) != OK:
	push_error("Failed to register exploration mode")
	return

var battle_modes := ImplementationSet.new(BulletTurnBattleSession.new())
if battle_modes.add(&"minimal_duel", MinimalDuelBattleSession.new()) != OK:
	push_error("Failed to register battle mode")
	return

var cfg := RuntimeBootConfig.new()
cfg.engine_version = "0.1.0"
cfg.save_dir = "user://my_game_saves"
cfg.exploration_mode_set = exp_modes
cfg.battle_mode_set = battle_modes
cfg.enable_virtual_controls = true # Set false to disable optional services you do not need
cfg.add_custom_action(
	"grant_badge",
	{"badge": {"type": "string", "required": true}},
	func(world: WorldState, params: Dictionary) -> Error:
		return world.set_flag("badge:" + String(params["badge"]), true)
)

var err := runtime.boot(cfg)
```

> When `DeclarativeDialogueDriver.new()` is placed in `cfg.dialogue_driver_set` as the default or initial driver, `GameRuntime.boot()` automatically binds the loaded `ContentRegistry` to it—you do not need to run `PackLoader` manually beforehand.

### 4.2 External Room/Battle Containers, Camera & Save Directory

If your main scene already defines its own containers or main camera, you can bind them in two ways (precedence: **`RuntimeBootConfig` node reference > Inspector `@export NodePath` > prefabricated child node**):

1. Assign `rooms_container_path`, `battles_container_path`, and `main_camera_path` under the **Scene Bindings** Inspector group;
2. Or assign `cfg.rooms_container`, `cfg.battles_container`, `cfg.main_camera`, and `cfg.save_dir` in code.

Important details:
- When using an external `Camera2D` (or setting `enable_camera = false`), `GameRuntime` automatically disables its unused built-in `MainCamera` after booting to prevent dual-camera conflicts while preserving your external camera's configured `zoom`.
- `rooms_container` and `battles_container` must reference distinct nodes, must not point to `GameRuntime` itself, and must not match or sit inside `main_camera`'s subtree.

### 4.3 Accessing Assembled Modules Directly

After a successful boot, `GameRuntime` exposes every enabled module through typed read-only properties so your game calls public APIs and connects native Godot signals directly:

| Layer | Public read-only properties | Typical usage |
| --- | --- | --- |
| L0 | `runtime.engine_host` | Inspect extension lock state |
| L1 | `runtime.world_state`, `runtime.meta_profile`, `runtime.content_registry`, `runtime.action_catalog`, `runtime.quest_runner`, `runtime.save_repository` | Read/write story flags, party and inventory; dispatch quest events; save/load slots and cross-run profiles |
| L2 | `runtime.focus`, `runtime.lifecycle`, `runtime.input`, `runtime.virtual_controls`, `runtime.audio`, `runtime.transition`, `runtime.camera`, `runtime.dialogue` | Manage menu focus, react to app backgrounding, control BGM and camera, start and advance dialogue |
| L3 | `runtime.exploration`, `runtime.battle`, `runtime.gameplay_flow` | Register/enter maps, start encounters and settlement, coordinate room suspend/resume (`gameplay_flow` is configured before `runtime_booted` emits) |
| Scene bindings | `runtime.rooms_container`, `runtime.battles_container`, `runtime.main_camera` | Inspect active containers and camera (safely returns `null` if an external node is freed) |

> For a full end-to-end exploration and dual-combat loop, see [From Room to Battle and Back](gameplay-flow.md).

<a id="default-ui"></a>

### 4.4 Mounting Official Default UI Components (Optional)

If you want ready-to-use dialogue, pause/save or combat UI without building every control from scratch, instantiate the plain Godot `CanvasLayer` scenes under `res://addons/starweave/ui/public/` and call `bind(...)`. You can pick only the ones you want, restyle them via Godot `Theme`, exported properties or scene inheritance, or omit them completely (they are never forced into `GameRuntime`):

- `default_dialogue_box.tscn` (`DefaultDialogueBox`): `dialogue_box.bind(runtime.dialogue, runtime.input, runtime.focus)`; skips disabled conditional choices, supports keyboard/gamepad/virtual stick/touch, and exports `allow_cancel_action` and prompt text.
- `default_pause_save_menu.tscn` (`DefaultPauseSaveMenu`): `pause_menu.bind(runtime.input, runtime.focus)`; lightweight single-slot menu emitting `resume_requested`, `save_requested(slot_id)`, `load_requested(slot_id)`, and `virtual_controls_toggled(enabled)` while leaving save and pause decisions to your main scene.
- `default_battle_overlay.tscn` (`DefaultBattleOverlay`): `battle_overlay.bind(runtime.battle, runtime.content_registry)`; renders both bullet-turn and minimal-duel combat, falls back to native geometry/text when textures are empty, and supports multi-enemy/multi-item scrolling, dynamic window resizing and touch safe insets (`set_horizontal_insets(left, right)`).
- `MenuAxisRepeater` (`menu_axis_repeater.gd`): lightweight `RefCounted` analog-stick hysteresis helper you can reuse in your own title screens or custom menus.

## 5. Boot Failure Diagnostics & Retry Rules

When `runtime.boot(cfg)` returns a non-`OK` `Error`, inspect `runtime.get_last_boot_error()` and `runtime.get_boot_diagnostics()` (each dictionary contains `stage`, `code`, `message`, or original `PackLoader` diagnostics):

```gdscript
var err := runtime.boot(cfg)
if err != OK:
	for diag in runtime.get_boot_diagnostics():
		push_error("[%s/%s] %s" % [diag.get("stage", ""), diag.get("code", ""), diag.get("message", "")])
```

Note how retry behavior differs by failure stage:

- **Stage 1 (pre-check failure) & Stage 2 (`EngineHost.start()` failure)**: e.g. invalid or whitespace-only `save_dir`, invalid `engine_version`, container collisions, invalid player packs, duplicate custom action names, or duplicate/already-locked `ImplementationSet`s. Stage 1 creates no child nodes; Stage 2 cleans up temporary nodes created during the attempt. Neither locks any new candidate set, so you can fix the config and retry `boot()` on the same `GameRuntime`.
- **Stage 3 (post-lock binding failure after `EngineHost.start()` succeeds)**: e.g. `default_battle_mode_id` / `initial_camera_driver_id` missing from the set, mismatched mode type, or a `save_storage_set` default failing `SaveStorageContract`. `GameRuntime` rolls back all newly created nodes, keeps `is_booted() == false` and does not emit `runtime_booted`; however, **the `ImplementationSet` instances locked by `EngineHost` remain permanently read-only** (passing them again returns `ERR_ALREADY_IN_USE`). Construct fresh unlocked `ImplementationSet` instances before retrying.

## 6. Multi-Instance Isolation & Default Save Directory

`GameRuntime` is not an Autoload and holds no global singleton registry. When running multiple `GameRuntime` instances in one process:

- **Runtime state and service instances are independent**: each `GameRuntime` owns its own `WorldState`, `MetaProfile`, `QuestRunner`, `FocusStackService`, `AppLifecycleService`, `InputActionService`, `ExplorationRunner`, `BattleRunner`, etc.
- **Default local save directory is `user://saves`**: standard single-instance games get a stable, predictable save location out of the box. Two instances both using the default `save_dir` will read and write the same files on disk.
- **Explicit persistence isolation**: assign distinct stable `cfg.save_dir` paths (such as `user://saves_profile_a` and `user://saves_profile_b`) or pass separate `cfg.save_storage_set` backends per instance.

---

## 7. Advanced Path: Manual Wiring Without `GameRuntime`

If your game requires a completely custom scene tree layout, only uses a few L1/L2 modules, or manages initialization order manually, you can skip `GameRuntime` and assemble modules directly.

### 7.1 Minimal Manual Assembly (Defaults Only)

```gdscript
extends Node2D

var world := WorldState.new()
var catalog := ActionCatalog.new()
var quests: QuestRunner = null
var registry: ContentRegistry = null

@onready var focus := FocusStackService.new()
@onready var lifecycle := AppLifecycleService.new()
@onready var input_svc := InputActionService.new()
@onready var touch_overlay := VirtualControlsOverlay.new()
@onready var camera_svc := CameraService.new()
@onready var dialogue_svc := DialogueService.new()
@onready var main_camera := Camera2D.new()
@onready var player := Node2D.new()


func _ready() -> void:
	var act_err := catalog.register_builtin_actions()
	if act_err != OK:
		push_error("Failed to register built-in actions: %s" % error_string(act_err))
		return

	var base_defs := {
		"dialogues": {
			"base:welcome": {
				"id": "base:welcome",
				"nodes": {
					"start": {
						"speaker": "Guide",
						"text": "Welcome to the default native world.",
						"next": "END",
					},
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

	add_child(focus)
	add_child(lifecycle)
	add_child(input_svc)
	add_child(touch_overlay)
	add_child(camera_svc)
	add_child(dialogue_svc)
	add_child(main_camera)
	add_child(player)

	input_svc.bind_services(focus, lifecycle)
	touch_overlay.bind_input_service(input_svc)

	player.position = Vector2(110.0, 85.0)
	var cam_err := camera_svc.bind_camera(main_camera)
	if cam_err != OK:
		push_error("Failed to bind default camera: %s" % error_string(cam_err))
		return
	camera_svc.set_follow_target(player, true)

	var cfg_err := dialogue_svc.configure(registry, world, catalog, quests, focus)
	if cfg_err != OK:
		push_error("Failed to configure DialogueService: %s" % error_string(cfg_err))
		return
	dialogue_svc.line_presented.connect(func(line: DialogueLineView) -> void:
		print("[%s] %s" % [line.speaker, line.text])
	)
	var dlg_err := dialogue_svc.start_dialogue("base:welcome", "start")
	if dlg_err != OK:
		push_error("Failed to start default dialogue: %s" % error_string(dlg_err))
```

### 7.2 Manual Wiring with `EngineHost` & `ImplementationSet`

When manually wiring optional third-party drivers or custom policies, follow the **single `EngineHost` one-shot batch lock** rule: pass every `ImplementationSet` together into one `host.start([set_a, set_b, ...])` call, check for `OK`, and only then bind each service. The snippet below replaces the camera binding in Section 7.1 with an optional `PhantomCameraDriver` fallback (for a full dual-plugin startup script, see [Native Services & Optional Third-Party Adapters](services-and-adapters.md#dual-plugin-setup)):

```gdscript
var host := EngineHost.new()
add_child(host)

var cam_choices := ImplementationSet.new(DefaultCameraDriver.new())
var initial_cam_id: StringName = &""

if PhantomCameraDriver.is_plugin_available(get_tree()):
	var pcam_drv := PhantomCameraDriver.new()
	var add_err := cam_choices.add(&"phantom", pcam_drv)
	if add_err != OK:
		push_error("Failed to register PhantomCameraDriver: %s" % error_string(add_err))
		return
	var existing_host := main_camera.get_node_or_null("PhantomCameraHost")
	var host_bound := false
	if existing_host != null:
		var host_err := pcam_drv.bind_phantom_host(existing_host)
		if host_err != OK:
			push_error("Failed to register PhantomCameraHost: %s" % error_string(host_err))
			return
		host_bound = true
	var room_pcam := get_node_or_null("PhantomCamera2D") as Node2D
	if host_bound and room_pcam != null:
		var pcam_err := pcam_drv.bind_phantom_camera(room_pcam)
		if pcam_err != OK:
			push_error("Failed to bind PhantomCamera2D: %s" % error_string(pcam_err))
			return
		initial_cam_id = &"phantom"

var start_err := host.start([cam_choices])
if start_err != OK:
	push_error("EngineHost start failed: %s" % error_string(start_err))
	return

player.position = Vector2(110.0, 85.0)
var bind_err := camera_svc.bind_driver_set(cam_choices, initial_cam_id)
if bind_err != OK:
	push_error("Failed to bind camera driver set: %s" % error_string(bind_err))
	return
var cam_err := camera_svc.bind_camera(main_camera)
if cam_err != OK:
	push_error("Failed to bind Camera2D: %s" % error_string(cam_err))
	return
camera_svc.set_follow_target(player, true)
```

### Startup Assembly Rules at a Glance

- **One-shot batch lock**: Each `EngineHost` permits only one successful `start([...])`; adding or removing candidates requires restarting the game.
- **Assembly cutoff**: Once a service binds a candidate set or enters active runtime use, its candidate range is permanently fixed; later `bind_*_set(...)` calls return `ERR_ALREADY_IN_USE`.
- **No silent fallback on explicit IDs**: Requesting a non-existent candidate ID explicitly returns `ERR_DOES_NOT_EXIST` and preserves current state.

Next recommended guide: [Domain State, Narrative, Packs & Saves](domain-and-saves.md).
