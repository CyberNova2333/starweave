# Optional Default UI & Cross-Platform Input

Following the principle that common RPG features should have ready-to-use defaults without locking every game into one rigid flow, `addons/starweave/ui/public/` ships four **zero-asset, fully optional, customizable and replaceable** native UI components and input helpers, alongside L2 unified input and a replaceable multi-touch overlay.

- **Not bundled into `GameRuntime`**: Your main scene decides whether to mount them, which `CanvasLayer` order they use, and which Godot `Theme` they wear.
- **Zero external media dependencies**: Empty texture slots automatically fall back to native geometry and text, so projects containing only `addons/starweave/` run immediately.

## 1. Four Optional Default UI Components (`addons/starweave/ui/public/`)

| Component | Scene / Script | Core responsibility | Binding API |
| --- | --- | --- | --- |
| **Default Dialogue Box** (`DefaultDialogueBox`) | `addons/starweave/ui/public/default_dialogue_box.tscn` | Displays speaker and text, advances lines and branch choices via keyboard/gamepad/stick/click, skips disabled conditional choices, uses `&"dialogue"` focus | `bind(dialogue, input, focus)` / `unbind()` |
| **Default Pause & Save Menu** (`DefaultPauseSaveMenu`) | `addons/starweave/ui/public/default_pause_save_menu.tscn` | Lightweight single-slot pause menu (Resume, Save, Load, optional Virtual Controls toggle) with a native `ScrollContainer` for long status or save-recovery notices; pushes `&"menu"` focus and delegates actions via signals | `bind(input, focus)` / `unbind()` / `open_menu(vc_enabled, status_msg)` / `close_menu()` |
| **Default Battle Overlay** (`DefaultBattleOverlay`) | `addons/starweave/ui/public/default_battle_overlay.tscn` | Renders bullet-turn combat (soul, bullet box, scrollable enemy/item lists, direct 4-command buttons) and minimal-duel menus, scales arbitrary enemy texture sizes cleanly, preserves selection visibility across dynamic window resizes, and distinguishes touch drags from taps | `bind(battle, content_registry)` / `unbind()` |
| **Menu Axis Repeater** (`MenuAxisRepeater`) | `addons/starweave/ui/public/menu_axis_repeater.gd` | Lightweight `RefCounted` helper (one instance per menu) providing analog-stick hysteresis and diagonal debouncing—reusable in your own custom menus | `consume_move_vector(vec, input)` / `reset()` |

### Typical Mounting & Wiring Example

In your persistent main scene, call `setup_default_ui(runtime)` once after `runtime.boot(config)` returns `OK`. The snippet below echoes save/load requests into the menu status area for quick wiring verification; in a real game, connect those signals to your save and load routines (see `_on_pause_save_requested` and `_on_pause_load_requested` in [`samples/sandbox/main.gd`](../../../samples/sandbox/main.gd)).

```gdscript
extends Node2D

const DIALOGUE_BOX_SCENE := preload("res://addons/starweave/ui/public/default_dialogue_box.tscn")
const PAUSE_MENU_SCENE := preload("res://addons/starweave/ui/public/default_pause_save_menu.tscn")
const BATTLE_OVERLAY_SCENE := preload("res://addons/starweave/ui/public/default_battle_overlay.tscn")

var dialogue_box: DefaultDialogueBox
var pause_menu: DefaultPauseSaveMenu
var battle_overlay: DefaultBattleOverlay

func setup_default_ui(runtime: GameRuntime) -> void:
	dialogue_box = DIALOGUE_BOX_SCENE.instantiate()
	pause_menu = PAUSE_MENU_SCENE.instantiate()
	battle_overlay = BATTLE_OVERLAY_SCENE.instantiate()
	add_child(dialogue_box)
	add_child(pause_menu)
	add_child(battle_overlay)

	dialogue_box.bind(runtime.dialogue, runtime.input, runtime.focus)
	pause_menu.bind(runtime.input, runtime.focus)
	battle_overlay.bind(runtime.battle, runtime.content_registry)

	# Demo wiring: display save/load requests without writing to disk yet
	pause_menu.resume_requested.connect(pause_menu.close_menu)
	pause_menu.save_requested.connect(func(slot: String) -> void:
		pause_menu.set_status_message("Save requested: " + slot)
	)
	pause_menu.load_requested.connect(func(slot: String) -> void:
		pause_menu.set_status_message("Load requested: " + slot)
	)
	pause_menu.show_virtual_controls_toggle = false
	pause_menu.open_menu(false)
```

### Key Exported Properties & Customization

- **`DefaultDialogueBox`**:
  - `allow_cancel_action: bool` (defaults to `false`; set `true` to let Cancel abort active dialogue);
  - `continue_button_text`, `continue_hint_text`, `choice_hint_text` to localize or restyle prompt labels directly;
  - `set_horizontal_insets(left_px, right_px)` reserves left/right safe corridors when on-screen virtual controls are visible.
- **`DefaultPauseSaveMenu`**:
  - `slot_id`, `title_text`, `show_virtual_controls_toggle`, and button label exports;
  - Long messages passed to `set_status_message(msg)` (such as missing-datapack save recovery details) render inside a native `ScrollContainer` supporting mouse wheel, touch drag, and keyboard `PgUp`/`PgDn` (plus `←`/`→` when overflowing) without pushing action buttons off-screen;
  - Also supports `set_horizontal_insets(left_px, right_px)` to clear virtual controls.
- **`DefaultBattleOverlay`**:
  - Texture exports: `soul_texture`, `bullet_texture`, `default_enemy_texture`, and per-enemy `enemy_textures: Dictionary`. Large custom textures (e.g. `128×128`, `256×256`) scale inside their container without pushing the bullet arena or command bar out of the viewport;
  - Color exports: `arena_border_color`, `arena_fill_color`;
  - Enemy lists, item submenus and command rows wrap native `ScrollContainer`s and distinguish touch drag gestures from taps so scrolling never misfires an attack or item use;
  - Clicking or tapping a primary command in bullet-turn combat calls `BulletTurnBattleSession.select_command(command, open_submenu)` internally so mouse/touch shares the same turn and focus rules as keyboard and gamepad.

## 2. Cross-Platform Unified Input & Focus Isolation (L2)

Gameplay modules and default UI never inspect device models; they rely on three cooperating L2 services:

1. **`FocusStackService`** maintains an ordered focus stack. Exploration uses the bottom default context `FocusStackService.DEFAULT_CONTEXT` (`&"gameplay"`), while dialogue, combat and pause menus push `&"dialogue"`, `&"battle"`, and `&"menu"` respectively. Only the top context receives matching actions; closing a menu restores the previous layer.
2. **`InputActionService`** merges keyboard, gamepad and virtual controls into seven logical actions (`move_up`, `move_down`, `move_left`, `move_right`, `confirm`, `cancel`, `menu`) and exposes `get_move_vector()`. Games can rebind keys at runtime. Switching focus contexts or losing app focus immediately resets pressed states and movement vectors so characters never keep running after returning to the app.
3. **`AppLifecycleService`** deduplicates window focus loss, backgrounding and resume notifications, triggers input resets automatically, and leaves pause/resume policy to the game.

## 3. Replaceable Multi-Touch Virtual Controls (`VirtualControlsOverlay`)

Enable `RuntimeBootConfig.enable_virtual_controls = true` (or mount `VirtualControlsOverlay` directly and call `bind_input_service(input)`) for ready-to-use mobile controls:

- **True multi-touch concurrency**: The left virtual stick and right action buttons track independent `touch_index` values so players can dodge bullets while pressing confirm/cancel simultaneously.
- **Automatic safe-area mapping**: `VirtualControlsOverlay.map_display_safe_area_to_viewport(...)` maps OS cutouts, rounded corners and gesture bars into logical viewport coordinates (supporting both `canvas_items` and `viewport` stretch modes) and listens to `Viewport.size_changed` to reflow on resize or rotation.
- **Fully replaceable**: Reskin via Godot `Theme`, inherit to adjust layout, or disable it completely and feed your own `CanvasLayer` into `InputActionService.set_virtual_move_vector()` and `set_action_pressed(..., InputActionService.SOURCE_VIRTUAL)`.

> Next: explore all seven L2 services and third-party adapters in [Native Services & Optional Third-Party Adapters](services-and-adapters.md), or consult the [Extension Points & Public API Reference](extension-reference.md).
