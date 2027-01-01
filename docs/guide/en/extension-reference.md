# Extension Points & Public API Reference

This reference summarizes Starweave's seven startup extension points, its formal cross-language contract (`SaveStorageContract`), and the L0–L4 public directories and dependency boundaries.

## 1. Seven Replaceable Extension Points (Locked Once at Startup)

Every extension point is registered in an L0 `ImplementationSet` and validated/locked once inside `EngineHost.start([...])` (or internally by `GameRuntime.boot(config)`). Candidate sets cannot be modified after startup; at runtime, callers select by ID within the locked set, and explicitly requesting an unknown ID returns an error while preserving current state.

| Extension point | `RuntimeBootConfig` field | Built-in default | Selection time | Common customization |
| --- | --- | --- | --- | --- |
| **Save storage backend** | `save_storage_set` | `LocalFileSaveStorage` | Per `save_slot` / `load_slot` backend ID | In-memory test storage, encrypted storage wrapper, or Rust / GDExtension backend |
| **Camera driver** | `camera_driver_set` + `initial_camera_driver_id` | `DefaultCameraDriver` (native `Camera2D`) | Init or runtime `CameraService.select_driver()` | Optional third-party `PhantomCameraDriver` or custom camera smoothing |
| **Dialogue driver** | `dialogue_driver_set` + `initial_dialogue_driver_id` | `DeclarativeDialogueDriver` (L1 declarative JSON) | Init or runtime `DialogueService.select_driver()` | Optional third-party `DialogueManagerDriver` or custom dialogue parser |
| **Exploration mode** | `exploration_mode_set` + `default_exploration_mode_id` | `TopDownExplorationMode` (plus `SideScrollExplorationMode`) | Per map in `ExplorationRunner.enter_map()` | Mix top-down, side-scrolling, or custom movement rules within one game |
| **Battle mode** | `battle_mode_set` + `default_battle_mode_id` | `BulletTurnBattleSession` (plus `MinimalDuelBattleSession`) | Per encounter via `BattleRequest.battle_mode_id` | Switch between real-time bullet turns, minimal duels, or custom combat systems |
| **Damage formula** | `damage_formula_set` + `default_damage_formula_id` | [`DamageFormulaPolicy`](../../../addons/starweave/engine/modules/combat/public/damage_formula_policy.gd) | Per encounter via `BattleRequest.damage_formula_id` | Override `compute_damage(context)` to customize damage curves or critical hits |
| **Settlement policy** | `settlement_policy_set` + `default_settlement_policy_id` | Default `BattleSettlementPolicy` | Per encounter via `BattleRequest.settlement_policy_id` | Override `_apply_to_staging()` for custom defeat penalties, multipliers or post-battle mutations |

## 2. Formal Cross-Language Contracts (`addons/starweave/engine/contracts/`)

Only public contracts under `contracts/` follow Godot's `ClassDB + Variant` lowest-common-denominator ABI rules. Ordinary GDScript-to-GDScript public module APIs use natural typed GDScript classes.

### `ImplementationSet`

- `ImplementationSet.new(default_impl: RefCounted)`: Creates an unlocked set with a non-null default implementation (key `&""` is reserved for the default).
- `add(id: StringName, implementation: RefCounted) -> Error`: Registers a named candidate before lock; blank, padded or duplicate IDs return an error without mutating existing entries.
- `select(id: StringName = &"") -> RefCounted`: Returns the selected candidate after startup lock; returns `null` before lock or when the ID does not exist.

### `SaveStorageContract`

GDScript implementations can inherit `SaveStorageContract` directly. Rust (`gdext`) or other GDExtension implementations only need to extend `RefCounted` and expose the matching method signatures below so `SaveStorageContract.is_valid_backend(candidate)` accepts them:

| Method signature | Return contract | Notes |
| --- | --- | --- |
| `read_bytes(key: String) -> Dictionary` | `{"error": Error, "bytes": PackedByteArray}` | Reads full bytes for `key`; the built-in file backend returns `ERR_FILE_NOT_FOUND` with an empty `PackedByteArray` when the file is missing |
| `write_bytes_atomic(key: String, data: PackedByteArray) -> Error` | `OK` or error code | Writes to a temporary path and atomically replaces the target without corrupting existing data on failure |
| `exists(key: String) -> bool` | `bool` | Side-effect-free existence probe for `key` |
| `remove(key: String) -> Error` | `OK` or error code | Deletes the entry for `key` |
| `list_keys(prefix: String = "") -> PackedStringArray` | Lexicographically sorted keys | Lists all keys matching `prefix` |

> Keys are validated uniformly by `SaveStorageContract.is_safe_key(key)`: length `1..128`, characters restricted to `[A-Za-z0-9._/-]`, forbidding path traversal (`..`), hidden dot-prefixed segments, trailing `.`, and Windows reserved device names (`CON`/`PRN`/`AUX`/`NUL`/`COM1..9`/`LPT1..9`).

### `DamageFormulaPolicy` Cross-Language Strategy & Standalone Rust Verification Sample

L3 [`DamageFormulaPolicy`](../../../addons/starweave/engine/modules/combat/public/damage_formula_policy.gd) keeps a `ClassDB + Variant`-friendly signature `compute_damage(context: Dictionary) -> Dictionary` (the first parameter must accept a plain `Dictionary` or `Variant`—typed dictionary inputs such as `Dictionary[String, Variant]` are rejected before combat, while extra optional parameters, optional first arguments, varargs, and typed dictionary return types are supported without requiring GDExtension classes to inherit GDScript). `BattleRunner` checks candidates once via `DamageFormulaPolicy.is_valid_formula(candidate)` at bind and battle-start selection time, while `BattleSession` still validates returned dictionaries at runtime.

The repository ships a standalone Rust (`gdext` `=0.5.6`) verification sample outside `addons/starweave/` and the daily three-tier gate under [`samples/rust_extensions/`](../../../samples/rust_extensions/README.md) (`RustDamageFormula` and `RustFileSaveStorage`) along with [`tools/verify_rust_extension.py`](../../../tools/verify_rust_extension.py). Ordinary game development does not require Rust, and default GDScript paths continue working cleanly when the native extension is removed.

## 3. Five-Layer Public Directories & Dependency Boundaries

Higher layers may depend only on public entry points of the same or lower layers; importing another module's `internal/` files or introducing upward dependencies is blocked by static checks:

| Layer | Public directory | Core public types |
| --- | --- | --- |
| **L0 Kernel & Contracts** | `engine/kernel/`, `engine/contracts/` | `EngineHost`, `ImplementationSet`, `SaveStorageContract` |
| **L1 RPG Domain** (zero scene-tree dependency) | `engine/core/<module>/public/` | `ContentRegistry`, `PackLoader`, `WorldState`, `MetaProfile`, `LocationRecord`, `CharacterRecord`, `ActionCatalog`, `ConditionEvaluator`, `QuestDefinition`, `QuestRunner`, `DialogueLineView`, `DeclarativeDialogueDriver`, `SaveMigrator`, `SaveRepository`, `SaveOperationResult`, `LocalFileSaveStorage` |
| **L2 Godot Native Services** | `engine/services/<module>/public/` | `FocusStackService`, `AppLifecycleService`, `InputActionService`, `VirtualControlsOverlay`, `AudioService`, `SceneTransitionService`, `CameraService`, `DefaultCameraDriver`, `DialogueService` |
| **L3 Gameplay & Adapters** | `engine/modules/<module>/public/`, `engine/adapters/<module>/public/` | `ExplorationMode`, `ExplorationRunner`, `TopDownExplorationMode`, `SideScrollExplorationMode`, `MapExitRequest`, `EncounterTrigger`, `BattleRequest`, `BattleResult`, `BattleSession`, `BattleRunner`, `DamageFormulaPolicy`, `BattleSettlementPolicy`, `BulletTurnBattleSession`, `MinimalDuelBattleSession`, `GameplayFlowCoordinator`, `PhantomCameraDriver`, `DialogueManagerDriver` |
| **L4 Runtime Entry (Optional)** | `addons/starweave/runtime/` | `GameRuntime`, `RuntimeBootConfig`, `game_runtime.tscn` (only these three are exposed to games) |
| **L4 First-Party Authoring (Optional)** | `addons/starweave/authoring/public/` | `ContentBundleResource`, `AuthoringCompileResult`, `AuthoringRuntimeHelper`, `RoomSettings`, `InteractableMarker2D`, `MapPortal2D`, `EncounterZone2D`, and all typed content `Resource` classes |
| **L4 Default UI (Optional)** | `addons/starweave/ui/public/` | `DefaultDialogueBox`, `DefaultPauseSaveMenu`, `DefaultBattleOverlay`, `MenuAxisRepeater` |
| **L4 Player Content Packs (Optional)** | `addons/starweave/packs/public/` | `PackCapabilityManifest`, `PackProjectResource`, `PackExporter`, `DataRoomBuilder`, `PackRoomRuntime`, `PlayerContentBridge`, `PackPresentationHelper`, `PackPathResolver` |

> Full dependency rules (in Simplified Chinese) are documented in [`docs/architecture/ARCHITECTURE.md`](../../architecture/ARCHITECTURE.md) and enforced by [`tools/checks/arch_contracts.py`](../../../tools/checks/arch_contracts.py).
