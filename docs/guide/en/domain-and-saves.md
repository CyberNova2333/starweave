# Domain State, Narrative, Packs & Saves

The L1 domain layer (`addons/starweave/engine/core/`) has zero dependency on Godot's scene tree or spatial dimensions (2D/3D) and can be tested completely headless.

## 1. World State & Cross-Run Meta Profile

- **`WorldState`**: Stores single-slot playthrough data—party members (`CharacterRecord`), inventory counts, story flags, persistent room key-values, current position (`LocationRecord`), and game-defined `custom_sections`.
  - Every mutating call emits its matching Godot signal (`inventory_changed`, `flag_changed`, `room_state_changed`, `party_changed`, `location_changed`, `custom_section_changed`).
  - Provides `clone_state()` for isolated staging copies, `commit_from_staging(staging)` for single atomic commits, and `reset()` to reset the existing instance in place (keeping object references valid without touching `MetaProfile`, active rooms or saves on disk).
  - **Starting a new game in the same process**: Right after `world_state.reset()`, call `quest_runner.import_state({})` (checking its `Error` return) to reset all registered quests to their initial stages without re-calling `load_from_registry()` and without modifying `MetaProfile` or existing disk saves.
- **`MetaProfile`**: Stores cross-run data separate from individual save slots (completion counters, global unlocks, custom meta sections) and persists to its own file.

<a id="action-quest-engine"></a>

## 2. Action Whitelist, Condition Evaluation & Quest State Machine

- **`ActionCatalog`**: Maintains the whitelisted domain action catalog. Call `register_builtin_actions()` for the five built-in actions (`set_flag`, `clear_flag`, `add_item`, `remove_item`, `set_room_value`), and use `register_action(action_name, param_schema, handler)` to expose schema-validated game actions. All player datapack quests and declarative dialogues can invoke only published whitelisted actions.
- **`ConditionEvaluator`**: Pure read-only evaluator for structured condition dictionaries supporting `all`, `any`, `not` combinators and atomic predicates including `flag_exists`, `flag_equals`, `item_at_least`, `quest_stage_is`, and `room_value_equals`.
- **`QuestRunner`**: Event-driven finite state machine. Load quest definitions via `load_from_registry(registry)` and trigger transitions via `dispatch_event(event_id)`. Rule evaluation, action execution and stage updates run on an isolated `staging` copy—any failure discards the entire step with zero dirty signals emitted.
  - To inspect current quest stages from other modules, call `quests.get_stages_snapshot()` to obtain a native Godot read-only dictionary (`is_read_only() == true`) without exporting full save state.

## 3. Declarative JSON Dialogue (`DeclarativeDialogueDriver`)

Without any third-party dialogue plugin installed, `DialogueService` uses the built-in L1 `DeclarativeDialogueDriver`, reading declarative dialogues directly from `ContentRegistry`'s `"dialogues"` collection:

```json
{
  "id": "base:guard",
  "nodes": {
    "start": {
      "speaker": "Guard",
      "text": "Show me your pass.",
      "tags": ["npc", "gate"],
      "choices": [
        {
          "text": "Show pass",
          "next": "granted",
          "condition": {
            "all": [
              { "type": "item_at_least", "item": "base:pass", "count": 1 },
              { "type": "quest_stage_is", "quest": "base:gate_quest", "stage": "permitted" }
            ]
          },
          "actions": [
            { "action": "remove_item", "params": { "item": "base:pass", "count": 1 } },
            { "action": "set_flag", "params": { "flag": "gate_open", "value": true } }
          ]
        },
        {
          "text": "Secret phrase",
          "next": "END",
          "condition": { "type": "flag_exists", "flag": "secret_code" },
          "hide_if_disabled": true
        },
        { "text": "Leave", "next": "END" }
      ]
    },
    "granted": {
      "speaker": "Guard",
      "text": "Go right ahead!",
      "next": "END"
    }
  }
}
```

- **UI view isolation**: The driver outputs pure-data `DialogueLineView` objects (`line_id`, `speaker`, `text`, `tags`, `choices`, `next_id`, `metadata`). Each choice exposes only display fields (`index`, `text`, `enabled`, `next_id`) and never leaks private `actions` payloads to UI code.
- **Automatic branching & loop protection**: Supports zero-line `"type": "branch"` conditional jump nodes with an internal hop cap to prevent infinite loops; malformed field types or conditions fail closed.

## 4. Player Content Pack Loading & Overrides (`PackLoader`)

`PackLoader` reads both unpacked folders (ideal during development) and read-only `.zip` archives (for distribution) while strictly forbidding `.pck` executable code mounting:

- Every pack root must contain `pack.json` with required fields `schema_version` (currently `1`), `id`, `kind` (`datapack` or `resourcepack`), `version`, `engine_compat` (`{"min": "...", "max": "..."}`), plus optional `dependencies` and `overrides`.
- By default a pack can add entries only under its own namespace (`<pack_id>:`). Only targets explicitly opened by the game author may be overridden, with later packs in player load order winning over earlier ones.
- Path traversal, zip-bomb expansion limits, script file extensions, and all code write-edge fields (`hooks`, `intercepts`, `isolateProvides`, `invokes`) are rejected outright.
- To author, export, authorize and mount pure-data player packs in Godot, see [Player Content Packs Overview](player-packs.md).

## 5. Saves, Migrations & Corruption Protection (`SaveRepository`)

`SaveRepository` persists slot saves and cross-run meta profiles as UTF-8 JSON envelopes protected by canonical-payload SHA-256 integrity checksums:

- **Side-effect-free slot probe**: Call `SaveRepository.has_slot(slot_id, backend_id)` to check whether a slot exists without loading or mutating `WorldState` or `QuestRunner` (ideal for enabling a "Continue" button on your title screen). Note that `has_slot()` only confirms the slot entry exists—it does not guarantee the file is uncorrupted or compatible with active datapacks; always inspect `SaveOperationResult` returned by `load_slot()`.
- **Backup & atomic replacement**: The built-in `LocalFileSaveStorage` retains a single `.bak` backup and atomically replaces the primary file through a `.tmp` staging file.
- **Version migrations (`SaveMigrator`)**: Register single-step migrators via `SaveMigrator.register_step(from_version, to_version, handler)` (plus `register_section_migrator` and `register_pack_rule` for custom sections and datapack compatibility rules), then pass the migrator to `SaveRepository.load_slot(..., migrator)` or `load_meta_profile(..., migrator)`. Older schemas migrate sequentially; saves from newer engine versions are cleanly rejected.
- **Original-save protection & datapack compatibility**: When a primary file is corrupted, truncated, or incompatible with the active `datapack` list/order (without a matching migration rule), `load_slot()` returns structured failure details (`expected_datapacks`, backup availability, error code) and **never overwrites the save file**. Adding, changing or removing `resourcepack` presentation packs never blocks loading.
- **Replaceable storage backend**: Storage I/O runs through the L0 cross-language contract `SaveStorageContract`, allowing swap-in via `ImplementationSet` for in-memory test backends or future native/cloud storage implementations.

Next recommended guide: [Native Services & Optional Third-Party Adapters](services-and-adapters.md).
