# First-Party RPG Content Authoring in Godot

This guide is for designers, writers and programmers building first-party game content with `addons/starweave/` in **Godot 4.8 Standard**. You will author items, characters, enemies, dialogues, quests, encounters and rooms directly in the native Godot Inspector and 2D viewport, then connect a complete playable loop with a short main-scene script.

> Every authoring component and custom `Resource` lives under `addons/starweave/authoring/public/` and is **completely optional**. Your game can always pass plain dictionaries, build ordinary `Node2D` rooms, call `register_map()` manually, or connect node signals by hand.

---

## 1. Clear Ownership Before Creating Resources

Keep these four boundaries in mind before creating files:

| Concern | Single source of truth | Notes |
| --- | --- | --- |
| Map ID, scene path & default exploration mode | `MapEntryResource` (or `register_map()` in code) | Determines whether entering a map uses top-down, side-scrolling, or another exploration mode |
| Per-room camera bounds, BGM & actor path | `RoomSettings` (optional on the room root) | Describes only that room scene's presentation/node hooks—never map ID or exploration mode |
| Item, character, enemy, dialogue, quest & encounter templates | Typed `.tres` resources → `ContentBundleResource` | Read-only authoring templates compiled one-way into `RuntimeBootConfig.base_definitions` at startup |
| Live party HP, inventory, story flags, locked doors & cleared encounters | Runtime `WorldState` & `QuestRunner` | Mutable playthrough state saved and restored by `SaveRepository` |

---

## 2. Authoring Typed Content Resources in the Inspector

Right-click in the Godot FileSystem dock and choose **New Resource...** to create and save `.tres` files. Top-level content IDs use `namespace:local_id` format (for example `base:apple`, `base:village`).

### 2.1 Items (`ItemResource`) & Characters (`CharacterResource`)

- **`ItemResource`**: Set `id` (e.g. `base:herb`), `display_name`, and `category`. For battle consumables, check `usable_in_battle = true` and set `heal_hp` (do not duplicate `heal_hp` inside `extra_battle_effects`).
- **`CharacterResource`**: Set `id` (e.g. `base:hero`), `max_hp`, `initial_hp` (`-1` starts at full HP), `atk`, and `def`. Put additional stats in `extra_stats` (without duplicating `atk` or `def`) and starting gear in `equipment` (e.g. `{"weapon": "base:stick"}`).

### 2.2 Enemy Templates (`EnemyResource`) & Encounters (`EncounterResource`)

- **`EnemyResource`**: Set `id`, `display_name`, `max_hp`, `atk`, `def`, `exp_reward`, `gold_reward`, `can_spare`, and `spare_threshold`, then add `EnemyActResource` entries to `acts` (interactions and spare progress) plus `dialogue_lines`.
- **`EncounterResource`**: Set `id` (e.g. `base:cave_bat`) and drag saved `EnemyResource` `.tres` files directly into `enemies` (one enemy template can be reused across many encounters without a separate enemy registry in the bundle).
- To play custom combat music, set both `bgm_id` and `bgm_stream`. To use an alternate combat implementation, set `battle_mode_id` to a mode registered in `RuntimeBootConfig.battle_mode_set` (such as `&"minimal_duel"`; see [Quick Start Section 4.1](getting-started.md#runtime-boot-extensions); leave empty for default bullet-turn combat).

### 2.3 Declarative Dialogue (`DeclarativeDialogueResource`)

> The class is intentionally named `DeclarativeDialogueResource` so it coexists cleanly with `DialogueResource` from the optional third-party `godot-dialogue-manager` plugin.

- Create a `DeclarativeDialogueResource`, set `id` (e.g. `base:guide_intro`), and add `DialogueNodeResource` items to `nodes`:
  - **`NodeKind.LINE`**: Set `node_id` (cannot be the reserved terminal name `"END"`), `speaker`, `text`, `next_node_id` (empty or `"END"` ends dialogue), entry `actions` (`ActionCallResource`), and `choices` (`DialogueChoiceResource`, with optional `condition`, `hide_if_disabled` and choice actions).
  - **`NodeKind.BRANCH`**: Set `branch_condition` (`ConditionResource`), `then_node_id`, and `else_node_id` to branch automatically based on flags, item counts or quest stages.

### 2.4 Quests (`QuestResource`)

- Create a `QuestResource`, set `id`, `stages` (e.g. `["idle", "investigating", "completed"]`), and `initial_stage` (must be in `stages`).
- Add `QuestRuleResource` entries to `rules`: set `rule_id`, `from_stage` (a specific stage or `"*"`), `event_id`, `to_stage`, and optional `condition` (`ConditionResource`) and `actions` (`ActionCallResource`).

### 2.5 Organizing Chapters with `ContentBundleResource`

- Create a root `ContentBundleResource` (e.g. `res://data/content_bundle.tres`) and drag items, characters, encounters, quests, dialogues and optional `MapEntryResource` entries into their arrays.
- As content grows, split chapters or regions into child `ContentBundleResource` assets and drag them into the root bundle's `included_bundles`. The compiler automatically deduplicates shared sub-bundles (diamond reuse) and rejects cycles.

---

## 3. Building Rooms & Trigger Components in the 2D Viewport

Open any 2D room scene (a plain `Node2D` works—no mandatory base class):

1. **Player & Spawn Markers**: Add a `CharacterBody2D` named `Player` (or specify a subtree node via `RoomSettings.actor_path`) with a **valid, enabled** `CollisionShape2D` (or `CollisionPolygon2D`). Create an `Entries` child node containing `Marker2D` spawn points such as `default`.
   - **Spawn placement advice**: The `Player` node's editor position does not need to match every entry marker (entering a room applies the entry transform and rechecks real-time geometry so stale coordinates do not misfire). However, **place actual `Entries/*` markers outside `MapPortal2D` and regular `EncounterZone2D` shapes**. If a spawn marker sits inside a trigger, Godot's native `Area2D` edge-trigger behavior applies (a 0-second transition fires on first physics overlap; a non-zero fade does not fire retroactively). For "trigger boss fight or cutscene immediately upon entry," trigger explicitly in your main scene's `map_entered` handler using a story flag.
2. **Optional `RoomSettings`**: To configure camera bounds or room BGM in the Inspector, attach `RoomSettings` to the room root, check `use_camera_bounds` and set `camera_bounds`, or set `bgm_id` and `bgm_stream`.
3. **Interactables (`InteractableMarker2D`)**: Place at NPCs, signs or chests, set `interactable_id`, and optionally fill `dialogue_id`, `dialogue_cue` and `quest_event_id`.
4. **Map Exits (`MapPortal2D`)**: Add a `MapPortal2D` with a **valid, enabled** child `CollisionShape2D` (or `CollisionPolygon2D`), then set `target_map_id`, `target_entry_id`, and optional `fade_duration_sec` / `mode_override`.
5. **Encounter Zones (`EncounterZone2D`)**: Add an `EncounterZone2D` with a **valid, enabled** child `CollisionShape2D` (or `CollisionPolygon2D`), set `encounter_id`, and select `trigger_policy`:
   - **`REARM_ON_EXIT`** (default): fires once on entry; suspending for combat and returning to the same spot will not retrigger until the player actually leaves the zone and re-enters.
   - **`ONCE_PER_INSTANCE`**: fires at most once for the lifetime of this room instance. For permanent clears across room visits or saves, check a `WorldState` flag in game logic.

### 3.1 Actor Filtering Responsibility (Helper Binding vs. Manual Signals)

| Wiring style | Who distinguishes the player from NPCs | Recommended for |
| --- | --- | --- |
| **`AuthoringRuntimeHelper.bind_room_triggers(room, exploration)`** | Components automatically verify the active room and the `ExplorationRunner`-controlled player; other `CharacterBody2D` NPCs are ignored | Standard rooms using `ExplorationRunner` |
| **Unbound—connecting `exit_triggered` / `encounter_triggered` manually** | Components check only that the body is a `CharacterBody2D`; **you restrict detection to the player layer via native Godot `collision_layer` / `collision_mask`** | Standalone room prototypes or custom controllers |

When wiring triggers manually in rooms that also contain `CharacterBody2D` NPCs, configure **CollisionObject2D → Collision** in the Inspector like this:

| Node | `collision_layer` | `collision_mask` | Purpose |
| --- | --- | --- | --- |
| Terrain / walls (`StaticBody2D` / `TileMapLayer`) | Layer 1 (`1`) | As needed | Static world colliders |
| Player (`CharacterBody2D`) | Layer 2 (`2`) | Layer 1 (`1`) | Dedicated player layer |
| Villager / patrol NPC (`CharacterBody2D`) | Layer 3 (`4`) | Layer 1 (`1`) | Excluded from player Layer 2 |
| `MapPortal2D` / `EncounterZone2D` (`Area2D`) | None (`0`) | **Layer 2 only (`2`)** | Native physics detects only the player |

---

## 4. Connecting Gameplay in Your Main Scene

### 4.1 Prerequisites & Engine vs. Game Responsibilities

Before running the complete script below, ensure your project contains:

- `res://data/content_bundle.tres` with character `base:hero`, quests, dialogue (for example `base:guide_intro`, whose `start` node sets flag `cave_unlocked`), encounter templates, and at least two maps (`base:village` top-down and `base:cave` using `&"side"` side-scrolling, where the village places an `InteractableMarker2D` pointing to `base:guide_intro` / `talked_guide` and a `MapPortal2D` leading to `base:cave`).
- **Engine vs. game ownership**: `DialogueService`, `FocusStackService` and `InputActionService` manage dialogue sessions, focus switching (pushing `&"dialogue"` automatically blocks exploration movement and triggers) and atomic domain commits. **Rendering the dialogue UI, tracking choice selection and calling `runtime.dialogue.advance()` belong to your game** (the example below prints to the console; swap it for `DefaultDialogueBox` or your own `Control` UI).
- **Conditional choices tip**: Ensure at least one choice stays enabled in every reachable story state (such as an unconditional "Leave" choice leading to `"END"`), or allow cancelling explicitly via `runtime.dialogue.cancel_dialogue()`.
- **Why pressing Confirm to talk does not skip the first line**: On the frame you interact, `InputActionService` captures context `&"gameplay"` before emitting `action_pressed`. `ExplorationRunner` starts the dialogue and pushes `&"dialogue"` focus, while the dialogue input handler responds only when `context == &"dialogue"`. The first line therefore stays on screen until the player presses Confirm again.

### 4.2 Complete Runnable Main-Scene Script

```gdscript
extends Node2D

const GAME_RUNTIME_SCENE := preload("res://addons/starweave/runtime/game_runtime.tscn")
const CONTENT_BUNDLE := preload("res://data/content_bundle.tres")

var runtime: GameRuntime
var compiled: AuthoringCompileResult
var _current_line: DialogueLineView = null
var _selected_choice_slot: int = 0


func _ready() -> void:
	# 1. Compile the content bundle one-way before boot (pass ActionCatalog to validate whitelisted actions)
	var check_catalog := ActionCatalog.new()
	check_catalog.register_builtin_actions()
	compiled = CONTENT_BUNDLE.compile(check_catalog, false)
	if not compiled.ok:
		for diag in compiled.diagnostics:
			push_error("[%s] %s (%s.%s): %s" % [
				diag["code"], diag["resource_path"], diag["entry_id"], diag["field"], diag["message"]
			])
		return
	for warn in compiled.warnings:
		push_warning("[%s] %s: %s" % [warn["code"], warn["entry_id"], warn["message"]])

	# 2. Boot GameRuntime and register compiled maps
	runtime = GAME_RUNTIME_SCENE.instantiate()
	add_child(runtime)
	var cfg := RuntimeBootConfig.new()
	cfg.base_definitions = compiled.get_base_definitions_copy()
	var modes := ImplementationSet.new(TopDownExplorationMode.new())
	if modes.add(&"side", SideScrollExplorationMode.new()) != OK:
		return
	cfg.exploration_mode_set = modes
	if runtime.boot(cfg) != OK:
		return
	if AuthoringRuntimeHelper.register_compiled_maps(runtime.exploration, compiled) != OK:
		return

	# 3. Create the initial hero in the party
	var hero := AuthoringRuntimeHelper.build_character_record(runtime.content_registry, "base:hero")
	if hero != null:
		runtime.world_state.upsert_character(hero)
		runtime.world_state.set_party_order(PackedStringArray([hero.id]))

	# 4. Connect exploration, dialogue presentation and unified logical input
	runtime.exploration.map_entered.connect(_on_map_entered)
	runtime.exploration.interaction_requested.connect(_on_interaction_requested)
	runtime.exploration.map_exit_requested.connect(_on_map_exit_requested)
	runtime.exploration.encounter_requested.connect(_on_encounter_requested)
	runtime.dialogue.line_presented.connect(_on_dialogue_line_presented)
	runtime.dialogue.dialogue_ended.connect(_on_dialogue_ended)
	runtime.input.action_pressed.connect(_on_input_action_pressed)

	runtime.exploration.enter_map("base:village", "default")


func _on_map_entered(_map_id: String, _mode_id: StringName, room: Node) -> void:
	# Bind MapPortal2D / EncounterZone2D triggers in one call (or connect signals manually instead)
	AuthoringRuntimeHelper.bind_room_triggers(room, runtime.exploration)


func _on_interaction_requested(_interactable_id: String, payload: Dictionary) -> void:
	var dlg_id := String(payload.get("dialogue_id", ""))
	if not dlg_id.is_empty():
		runtime.dialogue.start_dialogue(dlg_id, String(payload.get("dialogue_cue", "start")))
	var ev := String(payload.get("quest_event_id", ""))
	if not ev.is_empty():
		runtime.quest_runner.dispatch_event(ev)


func _on_dialogue_line_presented(line: DialogueLineView) -> void:
	# Minimal presentation stub: update current line and first enabled choice (swap for your UI)
	_current_line = line
	_selected_choice_slot = _find_first_enabled_choice_slot(line)
	print("[%s] %s" % [line.speaker, line.text])
	for i in range(line.choices.size()):
		var ch := line.choices[i]
		if bool(ch.get("enabled", true)):
			print("  %s %s" % [">" if i == _selected_choice_slot else " ", String(ch.get("text", ""))])


func _on_dialogue_ended(_dialogue_id: String) -> void:
	_current_line = null
	_selected_choice_slot = 0


func _on_input_action_pressed(action: StringName, context: StringName) -> void:
	# Respond only under &"dialogue" focus so opening dialogue never skips the first line
	if context != &"dialogue" or not runtime.dialogue.is_active():
		return
	var line := _current_line if _current_line != null else runtime.dialogue.get_current_line()
	if line == null:
		return
	if line.has_choices():
		if action == InputActionService.ACTION_MOVE_UP:
			_selected_choice_slot = _step_enabled_choice_slot(line, _selected_choice_slot, -1)
		elif action == InputActionService.ACTION_MOVE_DOWN:
			_selected_choice_slot = _step_enabled_choice_slot(line, _selected_choice_slot, 1)
		elif action == InputActionService.ACTION_CONFIRM and _selected_choice_slot >= 0 and _selected_choice_slot < line.choices.size():
			var choice_index := int(line.choices[_selected_choice_slot].get("index", _selected_choice_slot))
			runtime.dialogue.advance(choice_index)
	elif action == InputActionService.ACTION_CONFIRM:
		runtime.dialogue.advance(-1)


func _on_map_exit_requested(req: MapExitRequest) -> void:
	# Door locks and access checks belong to game logic; on failure check get_active_room() and fall back if needed
	if req.target_map_id == "base:cave" and not bool(runtime.world_state.get_flag("cave_unlocked", false)):
		return
	runtime.exploration.enter_map(req.target_map_id, req.entry_id, req.placement, req.mode_override, req.fade_duration_sec)


func _on_encounter_requested(trigger: EncounterTrigger) -> void:
	# Permanent clears and trigger gates belong to game logic using WorldState
	if bool(runtime.world_state.get_flag("cleared:" + trigger.encounter_id, false)):
		return
	var req := AuthoringRuntimeHelper.build_battle_request(
		runtime.content_registry,
		trigger.encounter_id,
		compiled.bgm_streams
	)
	if req != null:
		if not trigger.battle_mode_id.is_empty():
			req.battle_mode_id = trigger.battle_mode_id
		runtime.gameplay_flow.start_encounter(req)


static func _find_first_enabled_choice_slot(line: DialogueLineView) -> int:
	if line == null:
		return -1
	for i in range(line.choices.size()):
		if bool(line.choices[i].get("enabled", true)):
			return i
	return -1


static func _step_enabled_choice_slot(line: DialogueLineView, current_slot: int, delta: int) -> int:
	if line == null or line.choices.is_empty():
		return -1
	var count := line.choices.size()
	var base := current_slot if (current_slot >= 0 and current_slot < count) else 0
	for step in range(1, count + 1):
		var idx := posmod(base + delta * step, count)
		if bool(line.choices[idx].get("enabled", true)):
			return idx
	return current_slot
```

---

## 5. Diagnosing Common Authoring Errors

`ContentBundleResource.compile()` fails closed (no partial output on error). Each diagnostic dictionary includes `resource_path`, `entry_id`, `field`, `code`, and `message`:

| Error code | Meaning & where to check |
| --- | --- |
| `INVALID_SCOPED_ID` | Content ID does not match `namespace:local_id` (must start with a lowercase letter, no uppercase or spaces) |
| `DUPLICATE_ENTRY_ID` | Duplicate ID within the same category (including included sub-bundles) |
| `BROKEN_DIALOGUE_TARGET` / `CYCLIC_BRANCH_NODES` | Dialogue jump targets a missing `node_id`, or pure branch nodes form a cycle |
| `UNKNOWN_INITIAL_STAGE` / `UNKNOWN_QUEST_STAGE` | Quest `initial_stage` or a rule stage is not listed in `stages` |
| `DUPLICATE_ENCOUNTER_ENEMY_ID` | The same encounter references two enemies with the same `id` (each enemy in an encounter needs a unique `id`) |
| `BGM_STREAM_WITHOUT_ID` / `CONFLICTING_BGM_STREAM` | `bgm_stream` is set without `bgm_id`, or the same `bgm_id` maps to two different streams |
| `UNRESOLVED_REFERENCE` | Dialogue, quest or equipment references an item, quest or character missing from this bundle (warning by default; becomes an error when `strict_references = true`) |

---

## 6. Skipping Optional Helpers & First-Party vs. Player Packs

- **Every helper is optional**:
  - Without `ContentBundleResource`: pass plain dictionaries directly to `RuntimeBootConfig.base_definitions`.
  - Without `RoomSettings`: implement `get_room_camera_bounds()`, `get_room_bgm_id()`, `get_room_bgm()`, or `get_exploration_actor()` directly on your `Node2D` room script as needed.
  - Without `AuthoringRuntimeHelper.bind_room_triggers()`: connect `MapPortal2D.exit_triggered` and `EncounterZone2D.encounter_triggered` manually using the collision layers in Section 3.1, or call `exploration.request_map_exit()` / `exploration.emit_encounter()` directly from your own scripts.
- **First-party authoring vs. player content packs**:
  - First-party content authored by the game team uses native Godot `.tscn`, `.tres` and trusted scripts directly—it **never** needs to be exported or loaded as a player pack.
  - Player-created content packs (`datapack` / `resourcepack`) use restricted declarative JSON and static assets merged into the same `ContentRegistry` on next launch. Because `AuthoringRuntimeHelper.build_battle_request()` and `build_character_record()` read exclusively from `ContentRegistry`, authorized player overrides apply automatically.

Back to [User Guide Index](index.md).
