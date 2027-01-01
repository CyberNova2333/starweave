# Neutral Sandbox Tour (*Mistlamp Village & Echo Cavern*)

The built-in neutral reference sandbox lives under [`samples/sandbox/`](../../../samples/sandbox/). It is not part of the engine add-on `addons/starweave/`, but a complete playable RPG example showing how a small amount of game-specific glue combines `GameRuntime`, Step 5B typed authoring resources, optional default UI, dual exploration modes, dual combat modes, save/load and player content packs.

> Note: In-game story dialogue and HUD labels inside the sample sandbox are currently written in Simplified Chinese. All underlying APIs, IDs, CLI flags and controls work identically regardless of language.

## 1. How to Run

Install **Godot 4.8 Standard**, run one initial headless import in the repository root so Godot builds its global script class cache, then launch the sandbox using any of the commands below:

```bash
# Run once after a fresh checkout or clearing .godot/
godot --headless --path . --import

# Launch the sandbox main scene
godot --path . res://samples/sandbox/main.tscn

# Launch with a custom player content pack directory
godot --path . res://samples/sandbox/main.tscn -- --packs-dir=/path/to/my_packs

# Temporarily disable all player content packs for this run
godot --path . res://samples/sandbox/main.tscn -- --disable-packs
```

You can also open the repository root `project.godot` in Godot 4.8, open `samples/sandbox/main.tscn`, and press **F6** (or press **F5** directly).

## 2. Default Controls

The sandbox consumes L2 `InputActionService` logical actions and the optional replaceable `VirtualControlsOverlay`, sharing one consistent mapping across exploration, dialogue, menus and combat:

| Logical action | Default keyboard | Default gamepad | Virtual controls | Primary use |
| --- | --- | --- | --- | --- |
| Move (`move_*`) | `W A S D` / Arrow keys | D-pad / Left stick | Left multi-touch virtual stick | 8-way top-down movement, side-scrolling run & jump (`W`, `↑`, or stick up), menu cursor navigation, bullet-pattern soul dodging |
| Confirm (`confirm`) | `Z` / `Enter` / `Space` | `A` button | Right confirm button | Interact with NPCs/chests/save stones, advance dialogue and choices, confirm menu items, execute combat actions |
| Cancel (`cancel`) | `X` / `Shift` | `B` button | Right cancel button | Exit submenus, flee during minimal-duel combat (when allowed) |
| Menu (`menu`) | `Esc` / `C` | `Y` / `Start` | Right menu button or top HUD button | Open/close the pause & save/load menu |

> The top HUD also includes a toggle button for virtual controls so you can preview touch layout and safe-area avoidance directly in a desktop window.

## 3. Guided Playthrough Highlights

| Step | Location & gameplay | Engine capabilities demonstrated |
| --- | --- | --- |
| **1. Title & New/Load** | Title screen | Uses `SaveRepository.has_slot("slot_1")` to detect existing saves. Starting a new game in the same process calls `WorldState.reset()` and `QuestRunner.import_state({})` to reset world and quest progress while preserving `MetaProfile` and existing save files on disk. |
| **2. Top-Down Village** | Mistlamp Village (`base:village`, default top-down exploration) | Toggle the mist lamp, open a one-time supply chest for `base:herb`, trigger branching declarative dialogue (`base:guide_talk`) to accept quest `base:cavern_survey`, and save at the save stone (`ExplorationRunner.sync_active_location()` captures exact coordinates and room state before writing). |
| **3. Side-Scrolling Cavern** | Echo Cavern (`base:cavern`, side-scrolling mode `&"side"`) | Walk into a `MapPortal2D` for a fade transition that swaps to side-scrolling physics and cavern BGM while keeping items, flags and quest state intact. |
| **4. Dual Combat Modes** | Cavern encounter zone & deep warden | Regular encounters (`base:cavern_bat`) launch the default Undertale-style real-time bullet turn session (`BulletTurnBattleSession`) with `FIGHT` / `ACT` / `ITEM` / `MERCY` and soul dodging. The warden encounter (`base:cavern_warden`) switches to the named minimal-duel mode (`MinimalDuelBattleSession` / `&"duel"`), demonstrating per-encounter mode selection with shared settlement. |
| **5. Settlement, Return & Reload** | Return to village / relaunch | Victory or spare settles atomically once via `BattleSettlementPolicy` and automatically returns the player to their exact cavern coordinates and restores cavern BGM. Defeat hands control to the sandbox to reload or revive in the village with zero permanent writes. Save via the pause menu, quit the process completely, relaunch and load to restore room, position, HP, inventory and quest stage. |
| **6. Player Pack Extension Slot** | Village north gate (`village_north_gate`) | Opens portal anchor `village_north_gate`, `items/base:herb`, `&"duel"` combat, `sandbox_heal_party` custom action, and 4 presentation resource slots. Drop player packs into `user://packs` and relaunch to enter expansion rooms or override village/cavern/battle visuals and music (see [Player Content Packs Overview](player-packs.md)). |

## 4. Sandbox Source Map

To see how a real RPG wires Starweave together, read these files directly:

- [`samples/sandbox/main.gd`](../../../samples/sandbox/main.gd): Persistent main scene showing `GameRuntime.boot()`, Step 5B bundle compilation, signal wiring, safe reload order (`load_slot()` → `clear_active_map()` → `enter_from_saved_location()`), late stage-3 transition recovery, and read-only safe mode for player packs.
- [`samples/sandbox/data/sandbox_bundle.tres`](../../../samples/sandbox/data/sandbox_bundle.tres): Root `ContentBundleResource` combining chapter sub-bundles `village_bundle.tres` and `cavern_bundle.tres`.
- [`samples/sandbox/rooms/village.tscn`](../../../samples/sandbox/rooms/village.tscn) and [`samples/sandbox/rooms/cavern.tscn`](../../../samples/sandbox/rooms/cavern.tscn): Native top-down and side-scrolling rooms demonstrating `RoomSettings`, `InteractableMarker2D`, `MapPortal2D`, `EncounterZone2D`, and dynamic texture compatibility checks ([`village_room.gd`](../../../samples/sandbox/rooms/village_room.gd)).
- [`samples/sandbox/ui/sandbox_hud.gd`](../../../samples/sandbox/ui/sandbox_hud.gd): Game-specific HUD (HP, gold, quest objective, title and defeat screens) cooperating with the add-on's optional default UI (`DefaultDialogueBox`, `DefaultPauseSaveMenu`, `DefaultBattleOverlay`).

> Next: mount Starweave in your own blank project with [Quick Start & Default Runtime Setup](getting-started.md) or create resources in [First-Party Content Authoring](authoring.md).
