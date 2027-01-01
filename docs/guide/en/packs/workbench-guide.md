# For Creators: Native Godot Workbench, Resource Packs & CLI

This reference explains how to create, validate, recover and safely export player content packs (`datapack` and `resourcepack`) using the native **Godot 4.8 Standard** Workbench Dock, as well as how to run full validation and export from the headless CLI. For a complete hands-on tutorial building a two-room expansion and matching resource pack, pair this guide with the [End-to-End Walkthrough](walkthrough.md).

> **Editor UI language note**: The built-in Content Pack Workbench Dock currently renders Simplified Chinese labels inside Godot 4.8. Throughout this guide, each control is shown with an English description followed by its exact in-editor label in parentheses (for example, **Validate & Export** (`检查与导出`)) so you can locate every tab and button accurately.

<a id="pack-workbench"></a>

## 1. Using the Native Godot 4.8 Workbench Dock

Copy `addons/starweave/` into any blank **Godot 4.8 Standard** project and enable **Starweave** under **Project → Project Settings → Plugins**. A collapsible native **Content Pack Workbench** (`内容包工作台`) Dock attaches automatically to the right editor panel and can also be toggled via **Project → Tools → Content Pack Workbench** (`项目 → 工具 → 内容包工作台`). Hiding or closing the dock preserves your active pack state, and dock preferences persist in the editor layout.

The workbench contains four native tabs—**Rooms & Tiles** (`房间与瓦片`), **Content & Capabilities** (`内容与能力`), **Static Assets** (`静态资源`), and **Validate & Export** (`检查与导出`)—and attaches a lightweight native Inspector helper exclusively for `ActionCallResource` instances belonging to the active pack (unrelated first-party resources are never affected).

### 1.1 Creating/Opening Pack Projects & Capability Snapshots

- In the top bar, click **New** (`新建`) to create a `PackProjectResource` (`.tres`) as either **Datapack** (`数据包 (datapack)`) or **Resource Pack** (`资源包 (resourcepack)`), **Select** (`选择`) to open an existing project, or **Inspector** (`检查器`) to inspect the project resource directly. Switching projects with unsaved changes prompts to save and continue, discard and continue, or cancel—never touching unrelated projects or scenes, and staying on the current project if saving fails.
- Below the top bar sits a per-pack persisted opt-in checkbox: **Allow auto-saving linked external resources when disabling plugin** (`允许禁用插件时自动保存关联外部资源（默认关闭，改存恢复副本）`); see Section 2 for exact protection rules.
- Optionally click **Import** (`导入`) to load a game author's `capability_snapshot.json`. The workbench explicitly distinguishes five snapshot states:
  1. **Not imported**: Editing and validation work normally; formal export asks for a second confirmation and still allows exporting.
  2. **Complete snapshot**: Open capabilities, portal anchors and full action parameter schemas are all active.
  3. **Legacy partial snapshot** (`action_schemas_complete = false`): Per-action forms work for every action that includes a schema, while actions lacking schemas keep raw dictionary editing.
  4. **Engine version mismatch notice**: Warns when the snapshot's engine version differs from the current engine (distinct from game content version).
  5. **Missing file / invalid JSON / unsupported schema**: Shows an explicit error and blocks export without silently downgrading to no-snapshot mode. Fix the file and click **Reload** (`重载`), or explicitly click **Clear** (`清除`) to return to no-snapshot mode.

### 1.2 "Rooms & Tiles" (`房间与瓦片`) Tab: Room Form, BGM, Portal Anchors & `TileMapLayer` Mapping

- Click **+New Room** (`+新建房间`) to scaffold a `.tscn` with `RoomSettings`, `Entries/default` and standard container groups, or **+Register Current Scene** (`+登记当前场景`) to enroll an existing scene.
- Edit room ID, display name, scene path, exploration mode, **host portal anchor** (distinguishing `portal_anchor_id` / `portal_target_entry_id` used to attach onto a host map entry from outgoing `MapPortal2D.target_map_id`), and optional **room BGM** (`bgm_resource_id`, default loader supports `OGG` / `WAV` / `MP3`). After picking an open anchor, clicking **Apply Room Config** (`应用房间配置`), and opening that room scene, click **+Add Return-to-Host Portal** (`+添加返回原地图出口`) to generate a return `MapPortal2D` using the anchor's `host_map_id` and `return_entry_id` (disabled with a hint if the active scene does not match the selected room).
- **Tile layers & atlas mapping (`tile_layer_atlases`)**:
  - Lists live `TileMapLayer` nodes when the active scene matches the selected room, or shows a read-only disk summary when viewing another scene (preventing cross-room edits).
  - **Honest export precedence**: Displays each layer's effective atlas source—node metadata `atlas_resource_id` (including an explicit empty string `""`) **always overrides room-level mapping**. The workbench never silently mutates node metadata; when editing the matching room, click **Clear Node Metadata** (`清除节点元数据`, undoable via `Ctrl+Z`) to switch back to room mapping.
  - **Honest collision hints**: Never guarantees solid collision from `collision_enabled` alone; clearly distinguishes missing physics layers, missing `TileSet`, multiple physics layers, and "depends on painted tiles—verify with Full Validate."
  - **Renamed/stale key migration**: Renamed or deleted layers appear in an unmatched list with one-click migration to the selected layer or deletion, while retaining manual layer-name entry and atlas-free solid-color fallback.
- Nine whitelisted node preset buttons (spawn point, NPC, chest, portal, conditional gate, encounter zone, box collider, visual tile layer, collision tile layer) insert nodes with proper `owner` through native `EditorUndoRedoManager`.

### 1.3 "Content & Capabilities" (`内容与能力`) Tab: Step 5B Resources, Quick Bind, Action Helper & Snapshot Lookup

- **Content bundle & 4 starter templates (native `Ctrl+Z` / `Ctrl+Y`)**: Click **+New & Mount** (`+新建并挂载`) or **Mount Existing** (`挂入已有`) to bind/replace `ContentBundleResource`. Pick Items, Dialogues, Quests or Encounters and click **+New Template** (`+新建模板`, compiles cleanly out of the box and auto-prefixes `<pack_id>:` when omitted) or **+Add Existing** (`+挂入已有`, preserving existing/override IDs and flagging files outside the pack folder with `⚠共享风险`). Read-only discovery shows entries from `included_bundles` without flattening them. Clicking **Remove Reference (Keep File)** (`移除引用(保留文件)`) unlinks from the bundle **without deleting the `.tres` file**. All mounting, enrolling and unlinking actions run through `EditorUndoRedoManager` so `Ctrl+Z` restores references/order without deleting created `.tres` files and `Ctrl+Y` re-links without duplicating files or entries.
- **Quick-bind for selected map objects** (undoable via `Ctrl+Z`, always keeping manual input for first-party or cross-pack IDs):
  - `InteractableMarker2D`: link a dialogue to `dialogue_id` or an item to `extra_payload["pickup_item_id"]` (preserving existing `pickup_flag` and text);
  - `EncounterZone2D`: link an encounter to `encounter_id` with optional opened `battle_mode_id`;
  - `MapPortal2D`: pick a pack room or snapshot host map for `target_map_id`, auto-discovering real `Entries/*` markers for pack rooms (never guessing unproven entry names on external maps).
- **`ActionCallResource` parameter helper (Inspector + Dock)**:
  - Expanding any `ActionCallResource` belonging to the active pack in the Godot Inspector appends **Pack Action Call Helper** (`内容包动作调用辅助`) beneath the native fields (never altering unrelated first-party resources).
  - Works per-action on both complete and partial snapshots, clearly distinguishing open-with-schema, valid zero-arg action, allowed-without-schema, closed, no-snapshot and invalid-snapshot states.
  - Supports `bool` / `int` / `float` / `string` inputs with full lossless safe JSON integer range (`[-9007199254740991, 9007199254740991]`) and untouched high-precision float preservation; optional parameters provide an explicit **Enable** (`启用`) checkbox distinguishing omitted keys from explicit `false` / `0` / `""`; scalar edits preserve sibling `dict` / `array` / `any_json` values; switching action names highlights stale parameter keys with an opt-in cleanup toggle; applying commits as a single `EditorUndoRedoManager` step (`Ctrl+Z` / `Ctrl+Y`).
  - Never silently rewrites built-in `ActionCallResource.Kind` values (`SET_FLAG`, `ADD_ITEM`, `REMOVE_ITEM`) into `CUSTOM`, and offers quick `item_id` selection for `ADD_ITEM` / `REMOVE_ITEM`.
- **Snapshot capability lookup**: Filter opened capabilities by category (All / Modes & Policies / Actions & Params / Writable Scope & Shared Events / Portal Anchors & Override Slots) and copy IDs in one click.

### 1.4 "Static Assets" (`静态资源`) & "Validate & Export" (`检查与导出`) Tabs

- **Static asset mappings**: For a `resourcepack` project, choose a target slot—either your own ID (`<pack_id>:<local>`) or an author-opened first-party override slot from the snapshot (e.g. `base:bgm/village`, `base:textures/sandbox_spritesheet`)—browse a source file, and click **Add / Update Resource Mapping** (`添加 / 更新资源映射`). Preserves raw bytes for all `PackExporter.ALLOWED_RESOURCE_EXTS` extensions while hinting default loader formats; overriding an external slot defaults to adding it to `declared_overrides` while removing a mapping keeps `declared_overrides` by default to prevent accidental removal.
- **Live light scan, explicit save checklist & safe export**:
  - Registered rooms auto-scan without per-tile traversal; rapid tile painting and node dragging debounce background refresh while **dirty flags, revision counters and stale-result banners update synchronously**, and full validation/export/save/switch/disable always inspects the live resource graph.
  - Unregistered scenes skip auto-scan; clicking **Scan Now** (`立即轻扫`) runs a manual light scan and reports an explicit zero-error pass without discarding prior full-validation results.
  - Before **Full Validate** (`完整检查`) or **Export Pack** (`导出内容包`), the workbench presents an explicit save checklist (pack scenes, project `.tres`, content bundle, Step 5B resources, and external shapes/`TileSet`s—embedded sub-resources merge into their host file; unrelated files are never touched). Cancelling or any save error aborts immediately.
  - Full validation (`--validate-only`) and formal export run in a single non-blocking headless Godot child process sharing 100% identical logic with `PackExporter`. Output writes to an exclusive temporary sibling path, verifies integrity, and swaps atomically with backup/rollback—disk-full errors, write errors or clicking **Abort Export** (`中止导出`) preserve any previous valid pack untouched. Clicking any diagnostic opens the target scene/node or selects the `.tres` resource and field in the Inspector.

## 2. Saving Edits & Plugin-Disable Recovery Boundaries

Creating a template writes the new file immediately. Mounting/replacing a bundle, enrolling/unlinking references and applying action parameters edit in memory first; once focus leaves text inputs, native `Ctrl+Z` / `Ctrl+Y` undoes or redoes references, order and parameters (undoing enrollment keeps the created file on disk; redoing reuses it).

To flush edits to disk, run **Full Validate** (`完整检查`) and confirm the save checklist. Hiding the dock or switching/closing scenes never triggers this disable-save flow. When you **actively disable the plugin**, the workbench protects unsaved edits per file:

| File | Behavior when disabling the plugin |
| --- | --- |
| Active pack project (e.g. `pack.tres`) | Attempts to save if modified, reading back a temp file before replacing the target; writes a recovery copy on failure. |
| External resources directly modified by the workbench (content bundle, quest/dialogue files holding edited actions) | Writes an isolated per-pack recovery copy by default (whether in root or subfolders, even if an older bundle was swapped out). If you checked the per-pack opt-in box (`允许禁用插件时自动保存关联外部资源`), it tries to save in place first and falls back to a recovery copy on error. |
| Other resources edited only in the Inspector & unsaved scenes | Save them normally in Godot; the workbench does not write or back up those files on disable. |

Authorization is stored per pack in the editor layout. **Saving and restoring writes the entire file**, including Inspector changes made to the same file—if two packs share that file, both see the saved file. Keep auto-save disabled whenever you prefer reviewing changes first.

Recovery copies live in `user://pack_workbench_recovery/`. After re-enabling the plugin and opening the pack, review the file list and pick **Restore & Save** (`恢复并保存`), **Defer** (`稍后处理`, keeps the copy and continues with disk), or **Discard Recovery Copy** (`放弃恢复副本`). After choosing **Defer**, editing the same file again through the workbench or action helper prompts you **before writing** to restore previous edits and continue, discard previous edits and continue, or cancel—never silently overwriting prior deferred edits and never blocking unrelated files or packs. Any backup that could not be intercepted beforehand preserves the original copy and writes an isolated additional backup file. On disable, cached copies matching a recovery snapshot revert in memory to disk so later saves do not re-introduce unconfirmed edits. (Force-killing Godot or sudden power loss is not covered by this mechanism.)

## 3. Building a Restricted Player Room in Godot

Create a 2D scene with a `RoomSettings` or `Node2D` root at position `(0, 0)`, rotation `0`, scale `(1, 1)`. Allowed node types are `TileMapLayer`, `StaticBody2D + RectangleShape2D`, `ColorRect`, `Sprite2D`, `Marker2D`, `MapPortal2D`, `EncounterZone2D`, and `InteractableMarker2D`:

```text
MyPlayerRoom (RoomSettings or Node2D)
├── TileLayers (Node2D)
│   ├── ground (TileMapLayer, collision_enabled = false or TileSet without physics layer)
│   └── walls  (TileMapLayer, TileSet physics layer 0 as full-tile box collision)
├── Solids (Node2D)
│   └── Pillar (StaticBody2D -> CollisionShape2D[RectangleShape2D])
├── Decor (Node2D)
│   └── Banner (Sprite2D, optional metadata: resource_id = "my_rp:banner")
├── Entries (Node2D)
│   └── default (Marker2D)
├── Portals (Node2D)
│   ├── ReturnPortal (MapPortal2D -> CollisionShape2D[RectangleShape2D])
│   └── SecretGate   (MapPortal2D + metadata: condition, locked_text)
├── Encounters (Node2D)
│   └── TrialZone    (EncounterZone2D + metadata: clear_flag, condition)
└── Interactables (Node2D)
    ├── KeeperNpc    (InteractableMarker2D: dialogue_id)
    └── RelicChest   (InteractableMarker2D: extra_payload.pickup_item_id ...)
```

- **Separate visual and collision layers**: Keep purely visual tile layers free of collision polygons (or set `collision_enabled = false`), and place solid walls on a separate layer. Disabling `CollisionShape2D.disabled = true`, `TileMapLayer.collision_enabled = false`, or `MapPortal2D.enabled = false` is preserved accurately after export and rebuild.
- **Conditional gates & encounter zones**:
  - Add node metadata `condition` (`ConditionResource` or a `ConditionEvaluator` pure-JSON dictionary) and `locked_text` to a `MapPortal2D`; `DataRoomBuilder` rebuilds it as a fail-closed native `Area2D` evaluated live by `PlayerContentBridge`.
  - Add optional metadata `clear_flag` (set atomically after `VICTORY`/`SPARED` settlement to disable the zone) and `condition` (unmet conditions never consume `ONCE_PER_INSTANCE`) to an `EncounterZone2D`.
- **Interactables & one-time pickups**:
  - `PlayerContentBridge` evaluates interactions in this order: pending quest-event retry → precondition `condition` → one-time pickup → dialogue → encounter → plain inspect text.
  - Setting two or more primary behaviors (`pickup_item_id`, `dialogue_id`, `encounter_id`) on one interactable is rejected (`CONFLICTING_INTERACTABLE_BEHAVIORS`).
  - Configure one-time pickups via `extra_payload` (`pickup_item_id`, `pickup_count`, `pickup_text`, `already_taken_text`, and optional `pickup_flag`; omitting `pickup_flag` persists a room-scoped state key automatically) plus optional `InteractableMarker2D.quest_event_id`.
  - `quest_event_id` must belong to `<pack_id>:<local>` or an author-opened `open_quest_events` entry and must never use the four reserved prefixes (`dialogue_ended:`, `encounter_victory:`, `encounter_spared:`, `encounter_resolved:`).

## 4. Reusing Step 5B Resources & Authoring Pure Resource Packs

### 4.1 `PackProjectResource` Fields

- **`Manifest`**: Set `pack_id` (2–48 chars starting with a lowercase letter; avoid reserved prefixes `base`, `core`, `engine`, `builtin`, `system`), `kind` (`datapack` or `resourcepack`), `version`, `engine_compat_min` (leave `engine_compat_max` empty if uncapped), plus optional `dependencies` and `declared_overrides`.
- **`Rooms (Datapack)`**: Register each room in `room_entries` with `id` (`<pack_id>:<local>`), `scene_path`, `display_name`, `exploration_mode_id` (`""` inherits the game's default mode), optional `portal_anchor_id` / `portal_target_entry_id`, `tile_layer_atlases`, and optional `bgm_resource_id`.
- **`Content (Datapack)`**: Mount an optional `ContentBundleResource` to author `ItemResource`, `DeclarativeDialogueResource`, `QuestResource`, `EncounterResource` and authorized character overrides directly in the Inspector (register rooms in `room_entries`, not `content_bundle.maps`):
  - Use `ActionCallResource` (`CUSTOM` kind) with opened action names and parameters from the snapshot (e.g. `sandbox_heal_party` with `{"amount": 8}`);
  - Listen to standard gameplay outcome events (`dialogue_ended:<dlg_id>`, `encounter_victory:<enc_id>`, `encounter_spared:<enc_id>`, `encounter_resolved:<enc_id>`), own-pack events, opened shared events, or declared dependency events in `QuestRuleResource.event_id`;
  - Leave `EncounterResource.battle_mode_id` empty (`""`) for default combat or pick an opened named mode (such as `duel`); optionally set `metadata["bgm_resource_id"]` to a registered audio resource ID for custom battle music.

### 4.2 Pure Presentation Resource Packs (`resourcepack`)

Games define the schema of any static JSON placed under `assets/`—for example, a translation table may be either a JSON array `[{"key":"menu","text":"Menu"}]` or a JSON object `{"menu":"Menu"}`. Both directory and ZIP exports preserve exact raw bytes. Engine metadata (`pack.json`, `resources.json`, and `data/`) must still obey their respective schemas. Empty text assets may use `.csv` (`.txt` is not in the static asset whitelist).

- Textures support **PNG / WebP / JPG** (max `4096×4096 px`, single file `<= 4 MiB`, whole pack `<= 32 MiB`, cumulative decoded RGBA8 session budget `128 MiB`); audio supports **OGG / WAV / MP3** (cumulative audio session budget `64 MiB`).
- Export via `PackProjectResource` (`kind = "resourcepack"`) and `add_resource_file(resource_id, res_path)`, or zip the standard layout (`pack.json`, `resources.json`, `assets/...`) directly:
  - When overriding an author-opened first-party slot (such as `base:textures/sandbox_spritesheet`, `base:bgm/village`, `base:bgm/cavern`, `base:bgm/battle`), declare the target ID in `pack.json.overrides` and map it in `resources.json`;
  - Replacement atlases need not match the original image dimensions identically, but must cover the regions actually displayed by each node (static `Sprite2D` must cover `region_rect.end`; dynamic multi-state sprites must cover all states, e.g. `>= 80×256` for the sandbox mist lamp and `>= 160×112` for the supply chest; `TileSetAtlasSource` validates all static and animated frames natively). If one object's region is out of bounds, only that object falls back to its native texture without disturbing compatible objects, collisions or gameplay.

## 5. Headless Export CLI & GDScript API

```bash
# Full read-only validation only (no --output needed; writes no pack artifacts)
godot --headless --path . --script res://addons/starweave/packs/internal/export_cli.gd -- \
  --project=res://my_pack.tres \
  --validate-only \
  --snapshot=/path/to/capability_snapshot.json \
  --report=/path/to/validate_report.json

# Export as a directory pack (pass the author's --snapshot for offline capability checks)
godot --headless --path . --script res://addons/starweave/packs/internal/export_cli.gd -- \
  --project=res://my_pack.tres \
  --output=/path/to/out_pack_dir \
  --snapshot=/path/to/capability_snapshot.json \
  --report=/path/to/export_report.json

# Export as a .zip archive ready for user://packs
godot --headless --path . --script res://addons/starweave/packs/internal/export_cli.gd -- \
  --project=res://my_pack.tres \
  --output=/path/to/my_pack.zip \
  --zip \
  --snapshot=/path/to/capability_snapshot.json
```

From GDScript, call `PackExporter.validate_project(project, snapshot)`, `PackExporter.export_pack_to_directory(project, out_dir, snapshot)`, or `PackExporter.export_pack_to_zip(project, out_zip, snapshot)` (all exports stage in an exclusive sibling path with backup/rollback and reject symlinks or non-pack target directories). Exit code `0` indicates success, `2` indicates validation failure, and the report JSON includes exact `code`, `room_id`/`scene_path`/`resource_path`, `node_path`, and `field`.

<a id="quotas-and-diagnostics"></a>

## 6. Capacity Quotas & Diagnostic Error Reference

- **Default room quotas** (benchmarked in Godot 4.8): `tile_size ∈ [8, 64]` (default `16`), max `6` tile layers, max `65,536` non-empty cells across all layers per room, cell coordinates in `[-512, 512]`; max `512` box solids, `512` decor objects, `64` entries, `64` portals, `64` encounter zones, `128` interactables.
- **v1 restricted scene boundaries**: No player scripts, shaders/materials, full `TileSet` serialization, non-orthogonal grids, animated/flipped/rotated tiles, sloped/polygon tile collisions, `one_way_collision`, tile navigation meshes, non-`(1, 1)` collider/tile scales, or tile-layer offsets.

| Error code | Common cause & fix |
| --- | --- |
| `MISSING_MANIFEST` / `INVALID_ZIP_ARCHIVE` | `.zip` lacks `pack.json` at its root (often zipped with an extra outer folder) or archive is corrupt—zip directly from the pack root. |
| `MISSING_ORDERED_PACK` / `INVALID_PACK_ORDER_*` | `pack_order.json` has invalid JSON or references a missing file—fix `enabled`, or delete `pack_order.json` to restore auto-discovery. |
| `MISSING_OR_OUT_OF_ORDER_DEPENDENCY` | A required dependency is missing or placed after the dependent pack—install it and place it earlier in `pack_order.json`. |
| `DUPLICATE_PACK_ID` | Two files/folders declare the same `pack_id`—keep one or enable only one in `pack_order.json`. |
| `OVERRIDE_NOT_ALLOWED` / `RESOURCE_OVERRIDE_NOT_ALLOWED` / `UNDECLARED_OVERRIDE` | Target was not opened by the game author, or was omitted from `pack.json.overrides`. |
| `UNSUPPORTED_TILE_LAYER_OFFSET` / `UNSUPPORTED_TRANSFORM` / `MIXED_TILE_LAYER_COLLISION` | Reset tile-layer offset to `(0, 0)`, scale to `(1, 1)`, rotation to `0`, and split visual and collision tile layers. |
| `INVALID_PORTAL_TARGET_MAP` / `INVALID_PORTAL_TARGET_ENTRY` | Target map has no registered scene, or target room `Entries/` has no `Marker2D` with that name. |
| `CLOSED_PORTAL_ANCHOR` / `UNAUTHORIZED_*` / `CONFLICTING_DEFAULT_CAPABILITY` | Uses a portal anchor, mode, action or write target not opened by the game—check the author's capability snapshot. |
| `RESERVED_QUEST_EVENT` / `CONFLICTING_INTERACTABLE_BEHAVIORS` | Plain interactables cannot emit reserved outcome prefixes and cannot mix multiple primary behaviors (`pickup_item_id`, `dialogue_id`, `encounter_id`). |
| `ENCOUNTER_REWARD_LIMIT_EXCEEDED` | Total EXP or gold in one player encounter exceeds the game's `max_player_encounter_exp` / `max_player_encounter_gold`. |

> Next: put everything together step by step in the [End-to-End Walkthrough](walkthrough.md).
