# Player Content Packs Overview

This topic covers all three roles involved in **installing**, **integrating**, and **authoring/exporting** pure-data player content packs (`datapack` gameplay packs and `resourcepack` presentation packs) for RPGs built on **Godot 4.8 Standard** and `addons/starweave/`.

## Pick the Guide for Your Role

| Role | What you want to accomplish | Guide |
| --- | --- | --- |
| **Player** | Locate the `user://packs` folder, configure `pack_order.json`, use first-party read-only safe mode, and recover saves after missing or reordered datapacks | [For Players: Install, Load Order, Safe Mode & Save Recovery](packs/install-and-play.md) |
| **Game Author** | Declare opened capabilities with `PackCapabilityManifest`, export creator snapshots, integrate `PackPathResolver` / `PackRoomRuntime` / `PlayerContentBridge` / `PackPresentationHelper`, and guard main-story triggers | [For Game Authors: Capability Opening & Standard Integration](packs/game-integration.md) |
| **Content Creator (Reference)** | Use the four-tab Godot 4.8 native workbench, Inspector action parameter helper, save/disable recovery protection, restricted room authoring, resource packs, headless CLI and diagnostics reference | [For Creators: Native Godot Workbench, Resource Packs & CLI](packs/workbench-guide.md) |
| **Content Creator (Hands-On)** | Build a two-room expansion ("Starlight Grove") plus a matching visual/music resource pack from a blank project with zero hand-written JSON and test it in the official sandbox | [End-to-End Walkthrough: Two-Room Expansion & Resource Pack](packs/walkthrough.md) |

## Datapacks vs. Resource Packs

| Kind | What it contains | Scripts / `.pck` allowed? | Effect of adding, removing or reordering on existing saves |
| --- | --- | --- | --- |
| **Gameplay Datapack (`datapack`)** | Restricted pure-JSON rooms, Step 5B compiled items/dialogues/quests/encounters, portal anchor mounts, and author-opened data overrides | Strictly forbidden (pure data only) | Changes take effect on next launch. Removing or reordering without a compatibility/migration rule preserves the save intact and lists required packs and order |
| **Presentation Resource Pack (`resourcepack`)** | Textures (PNG/WebP/JPG), audio (OGG/WAV/MP3), static fonts/translations/JSON assets, and author-opened presentation slot overrides | Strictly forbidden (static asset bytes only) | Changes take effect on next launch. Adding, swapping or removing **never blocks save loading**; removing falls back cleanly to native visuals and audio |

<a id="pack-workbench"></a>

## Godot 4.8 Native Content Pack Workbench

When you enable the single `addons/starweave/` plugin in Godot 4.8 Standard, a collapsible native **Content Pack Workbench** (`内容包工作台`) Dock attaches automatically to the right editor panel (also toggleable via **Project → Tools → Content Pack Workbench** / `项目 → 工具 → 内容包工作台`), together with a lightweight Inspector action-parameter helper for the active pack's `ActionCallResource` entries.

> Note: The built-in workbench Dock and sandbox UI currently display Simplified Chinese labels in Godot; the English creator guides include the exact Chinese tab and button labels alongside English descriptions so you can locate every control directly.

- Full workbench reference, save/disable recovery protection, restricted room layout, headless export CLI and diagnostic error codes: [For Creators: Native Godot Workbench, Resource Packs & CLI](packs/workbench-guide.md).
- Step-by-step build from a blank project to a playable two-room expansion plus resource pack: [End-to-End Walkthrough: Two-Room Expansion & Resource Pack](packs/walkthrough.md).

## Delivered Capabilities & v1 Scope

- **Delivered in v1**: Pure-JSON validation and export for restricted rooms and Step 5B typed content (`PackExporter` + headless CLI), folder discovery and ordering (`PackPathResolver`), authoritative runtime validation and save recovery formatting (`PackRoomRuntime`), optional gameplay bridge (`PlayerContentBridge`), optional presentation overrides and fallback (`PackPresentationHelper`), full sandbox integration ([`samples/sandbox/main.gd`](../../../samples/sandbox/main.gd)), and the four-tab Godot 4.8 native Workbench Dock + Inspector action helper.
- **Explicitly deferred beyond v1**: Standalone external mod manager UI, runtime hot-loading/unloading, online store/auto-updater, and executable player code `plugin` / `mod` runtimes.
