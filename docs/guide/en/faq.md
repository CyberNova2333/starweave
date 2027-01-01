# FAQ & v1 Boundaries

This page collects the most frequent questions, common runtime pitfalls, and explicit v1 non-goals when building games or player content packs with Starweave.

## 1. Environment & Installation

### Do I need Rust, .NET or Node.js to build a game with Starweave?

**No.** Everyday game development, first-party content authoring, running the sandbox and creating player content packs require only **Godot 4.8 Standard** (pure GDScript defaults).

- `Python 3.10+` is only used by this repository's static guardrails and local Git hooks;
- `Node.js` and `pnpm` are isolated to building the `docs-site/` documentation site and never enter `addons/starweave/`;
- `Rust / GDExtension` is used only for a separate pre-release cross-language contract verification.

### After copying `addons/starweave/` into a new project, do I need to enable the editor plugin or add an Autoload?

**Not to run your game.** Starweave intentionally avoids global Autoloads, service-locator singletons, and per-module plugin registration:

- **Using the runtime, `GameRuntime`, and first-party native scenes/resources**: copy `addons/starweave/` to `res://addons/starweave/` and wait for Godot to finish importing. You do not need to enable the editor plugin—just instance `addons/starweave/runtime/game_runtime.tscn` in your persistent main scene and call `boot(config)` (or wire the modules you need manually).
- **Using the in-editor Content Pack Workbench (`内容包工作台`) Dock and Inspector action parameter helper**: enable **Starweave** under **Project → Project Settings → Plugins** only when visually creating, validating or exporting player content packs.

## 2. Runtime Behavior & Common Pitfalls

### Why can't I swap in a brand-new `ImplementationSet` after startup?

By architecture contract, candidate implementation sets are validated and locked once at startup. At runtime you can freely switch **among candidates inside the locked set** by ID (per-map exploration mode, per-encounter battle mode, runtime camera/dialogue driver switches), but adding or removing candidates requires restarting the game. This eliminates hot-reload cross-set state corruption and complex rollback state machines.

### Why should I call `ExplorationRunner.sync_active_location()` before manual saving?

Exploration modes do not write coordinates or room state into `WorldState` every frame. `ExplorationRunner` captures location and room state automatically during map transitions and battle suspension; however, when a player stands still and opens the pause menu to save manually, call `runtime.exploration.sync_active_location()` before `save_repository.save_slot(...)` so loading restores the exact standing position and custom room state.

### Why must I call `clear_active_map()` before `enter_from_saved_location()` after loading a save?

During normal map transitions, `ExplorationRunner` invokes the outgoing room's `save_room_state()` hook. If you call `enter_from_saved_location()` directly after `save_repository.load_slot()` without retiring the old room first, the old room's save hook can overwrite the freshly loaded `WorldState`. Always follow this exact order: **`load_slot()` → on success `clear_active_map()` → `enter_from_saved_location()`**.

### Should quests listen to `dialogue_ended` or `dialogue_completed`?

Distinguish their semantics carefully:

- `DialogueService.dialogue_ended(dialogue_id)`: emits whenever a dialogue session stops—normal completion, player cancellation, or scene-tree exit (best for closing dialogue UI).
- `DialogueService.dialogue_completed(dialogue_id)`: emits **only** when the dialogue reaches a normal terminal end and staging commits cleanly—use this for story/quest completion triggers (`PlayerContentBridge` likewise dispatches `dialogue_ended:<id>` standard quest events only from `dialogue_completed`).

### Why does quest progress persist when starting a "New Game" in the same process?

`WorldState.reset()` resets only world state (party, inventory, flags, room state, location) and intentionally does not own `QuestRunner`. When starting a new run in the same process, call `quest_runner.import_state({})` (checking its `Error` return value) right after `world_state.reset()` to return all registered quests to their initial stages while keeping `MetaProfile` and existing save files intact.

## 3. Player Content Packs & Native Workbench

### Why do adding, removing or reordering player packs require restarting the game?

In v1, all `datapack` and `resourcepack` entries are validated for format, dependencies, authorization boundaries and override precedence once at launch, locking the active `ContentRegistry`. Hot-loading or unloading packs mid-session is not supported; relaunch the game after changing files or `pack_order.json`.

### Why doesn't disabling the editor plugin automatically overwrite external `.tres` files?

An external `.tres` file (such as a shared content bundle or item) may be referenced by multiple pack projects or even first-party scenes. To prevent silently clobbering shared files when disabling the plugin, the workbench writes unsaved external edits made through the workbench to an isolated per-pack recovery folder (`user://pack_workbench_recovery/`) by default. The next time you open that pack, you explicitly choose whether to restore and save, defer for later, or discard the recovery copy. If a pack exclusively owns its files, you can opt in via the per-pack checkbox in the top bar.

### Why do player-room interactables or story bosses with first-party names behave differently from first-party rooms?

Ownership isolation is intentional. The game checks `ContentRegistry.get_entry_owner("rooms", map_id)` to decide room ownership: ordinary reusable first-party entries (such as common monster encounters or healing herbs) can be referenced freely by player packs, whereas main-story entries with game-specific side effects (such as the sandbox's `base:guide_talk` or `base:cavern_warden`) can be guarded by the main scene with an explicit notice instead of silently running first-party story logic inside a player room.

## 4. Explicit v1 Boundaries

The following capabilities are deliberately deferred beyond v1 to keep the core architecture lean and maintainable:

| Area | Explicitly out of scope in v1 | v1 approach |
| --- | --- | --- |
| **Player code extensions** | Player-supplied `.gd` scripts, `.pck` code loading, write-edge `mod` or code `plugin` runtimes | Pure-JSON `datapack`s and static `resourcepack`s operating within author-opened actions and gameplay modes |
| **Hot-swapping & background maps** | Hot loading/unloading built-in modules or player packs; simulating multiple maps simultaneously in the background | One-shot startup lock (pack changes take effect on relaunch); at most one active room at a time |
| **Complex quest schedulers** | Concurrent/pausable coroutine quest scripts or a global event bus | Existing L1 event + condition + whitelisted action state machine; each event finishes synchronously |
| **3D worlds & standalone editor** | 3D exploration/combat implementations; an external level editor separate from Godot | L1 domain data is already dimension-agnostic for future 3D; authoring uses Godot 4.8 natively plus the lightweight Workbench Dock |
| **Online distribution** | In-game mod browser, auto-updater, online accounts or cloud sync | Local `user://packs` folder reading unpacked directories and `.zip` archives with optional `pack_order.json` ordering |

> For full architecture rationale and milestone tracking (in Simplified Chinese), see [Architecture Spec](../../architecture/ARCHITECTURE.md) and [Development Roadmap](../../architecture/ROADMAP.md).
