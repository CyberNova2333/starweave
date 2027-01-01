# For Players: Install, Load Order, Safe Mode & Save Recovery

Players **do not need the Godot editor or any source changes**—simply place downloaded or exported content packs (`.zip` archives or unpacked folders containing `pack.json`) into the game's packs directory and launch the game.

## 1. Where Do Content Packs Go?

The default pack directory maps to Godot's `user://packs`. On desktop operating systems, that resolves to the paths below (`<GameName>` is `application/config/name` in `project.godot`, e.g. `Starweave` for this repository's sandbox):

| Operating system | Default content pack directory |
| --- | --- |
| **Linux** | `$XDG_DATA_HOME/godot/app_userdata/<GameName>/packs/` (or `~/.local/share/godot/app_userdata/<GameName>/packs/` when `$XDG_DATA_HOME` is unset) |
| **Windows** | `%APPDATA%\Godot\app_userdata\<GameName>\packs\` |
| **macOS** | `~/Library/Application Support/Godot/app_userdata/<GameName>/packs/` |

- If `packs/` does not exist on first launch, the game starts normally with first-party content only. Create the folder manually, drop `.zip` files or pack folders inside, and restart the game.
- You can also override the directory or bypass all player packs for a single launch using command-line user flags:
  - `-- --packs-dir=/path/to/my_packs`: load packs from a custom directory;
  - `-- --disable-packs`: skip all player content packs for this run.

## 2. Auto-Discovery & `pack_order.json` Ordering Rules

| Scenario | Behavior |
| --- | --- |
| **No `pack_order.json` in directory** | Automatically discovers top-level `.zip` files and subdirectories containing a root `pack.json` (skipping hidden items, plain files and symlinks), sorted deterministically by **lexicographical filename/folder name**. **Later packs override earlier packs.** |
| **`pack_order.json` present** | Loads strictly in the exact order listed in `enabled` (later entries override earlier entries). |
| **`"enabled": []`** | Explicitly **disables all player packs** and launches first-party content only without moving files out of the folder. |
| **Deleting `pack_order.json`** | Restores automatic lexicographical folder discovery on the next launch. |
| **Malformed `pack_order.json` or missing entry** | Fails immediately on boot and names the offending file/entry—**never silently falls back to auto-discovery**, preventing unexpected pack combinations. |

Standard `pack_order.json` format (UTF-8 JSON, max `256 KiB`, max `128` entries; allows `enabled` and optional `schema_version: 1`):

```json
{
  "schema_version": 1,
  "enabled": [
    "base_dep.zip",
    "my_dungeon_pack.zip",
    "pixel_recolor_rp.zip"
  ]
}
```

## 3. Why Do Pack Changes Require a Restart?

In v1, the game validates every pack's structure, dependencies, authorization boundaries and override winners once at startup and locks the active `ContentRegistry`. Runtime hot-loading is not supported; **exit and relaunch the game** after adding, removing or reordering packs.

## 4. Diagnosing Boot Failures & Using Read-Only Safe Mode

- **Exact fault attribution**: If one of several packs is broken (including a `.zip` missing `pack.json` with no parsed pack ID), missing a dependency, ordered before its dependency, duplicating a pack ID, or attempting an unauthorized override, the boot error screen displays the offending **file/folder name**, **pack ID** (when available), **error code**, reason, and suggested fix. Scroll long messages with Arrow keys, `PgUp`/`PgDn`, mouse wheel, or touch drag.
- **Game error vs. player pack error**: If a failure originates from first-party game assets or configuration, the game reports a first-party boot error directly instead of blaming player packs or offering a misleading player-pack safe mode button.
- **First-party read-only safe mode**: Available only when pack directory/order configuration or player packs fail to load. Choosing the safe mode action (in the official sandbox: `进入纯第一方只读安全模式`, or pressing `Enter`/`Z`):
  - Skips all player packs and boots to the first-party title screen so you can play first-party content or inspect save-recovery hints;
  - **Strict read-only protection**: Pause-menu saving, save stones and every save write path are blocked from writing to disk—**your original save files and `.bak` backups remain byte-for-byte untouched**, and neither `packs/` nor `pack_order.json` is modified;
  - Fix or remove the broken pack, then **exit and relaunch normally** to restore regular gameplay and saving.

## 5. Recovering Existing Saves After Missing or Reordered Packs

- **Case A (config still references a removed pack)**: You deleted a `.zip` that is still listed in `pack_order.json`'s `enabled` array. Boot fails immediately with `MISSING_ORDERED_PACK`. Restore the file or remove the entry from `pack_order.json` and relaunch (your save remains untouched).
- **Case B (valid pack set, but incompatible with the save)**: You cleanly removed a gameplay `datapack` or swapped the load order of two `datapack`s. The game boots to the title screen, but loading the old save fails with `PACK_MISMATCH` or `PACK_ORDER_MISMATCH`, **preserving the save intact** while listing the **missing pack IDs/versions** and the **expected load order** inside the scrollable status panel. Reinstall the matching versions in the expected order and relaunch to continue.
- **Presentation resource packs (`resourcepack`)**: Adding, swapping or removing visual/audio-only `resourcepack`s **never blocks save loading**; removing a resource pack cleanly restores the game's native graphics and music.

> Next: ready to build your own pack? See [For Creators: Native Godot Workbench, Resource Packs & CLI](workbench-guide.md) or jump into the [End-to-End Walkthrough](walkthrough.md).
