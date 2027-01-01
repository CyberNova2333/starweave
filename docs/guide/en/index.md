---
layout: home

hero:
  name: Starweave
  text: Modular RPG Framework for Godot 4.8
  tagline: Distributed as a standard Godot 4.8 Standard add-on under addons/starweave/. Your game owns the main scene, transitions and pacing, while built-in modules use native Godot mechanisms—covering 2D pixel exploration, real-time bullet-pattern turn-based combat, optional default UI and pure-data player content packs.
  image:
    src: /brand/logo.png
    alt: Starweave, a blue square and a cyan diamond woven around a four-pointed star
  actions:
    - theme: brand
      text: 5-Minute Quick Start
      link: /en/getting-started
    - theme: alt
      text: Play Online
      link: https://starweave.cbnv.me/
    - theme: alt
      text: Sandbox Tour
      link: /en/sandbox-tour
    - theme: alt
      text: First-Party Authoring
      link: /en/authoring
    - theme: alt
      text: Player Content Packs
      link: /en/player-packs

features:
  - title: Game-Owned Flow, Drop-In Runtime
    details: Add addons/starweave/runtime/game_runtime.tscn to your persistent main scene to assemble L0–L3 defaults in one step—no forced Autoloads, no global service locators, and manual wiring remains available whenever you want it.
  - title: Swap Exploration per Map, Combat per Encounter
    details: Seven extension points lock once at startup so one game can switch between top-down villages and side-scrolling caverns, or real-time bullet combat and minimal duels, while sharing characters, inventory, quests and saves.
  - title: Native Godot Authoring & Default UI
    details: Author items, characters, dialogues, quests, encounters and rooms directly in the Inspector and 2D viewport with typed Resources and scene components. Optionally mount zero-asset default dialogue, pause/save, battle and multi-touch overlays.
  - title: Pure-Data Player Packs & Native Workbench
    details: Players build rooms, quests, encounters and presentation overrides inside the capabilities you open using the native Godot workbench, exporting pure JSON and whitelisted static assets with read-only safe mode and save recovery.
---

> Prefer not to install the engine first? Open [Play Online (neutral sandbox web build)](https://starweave.cbnv.me/) directly in your browser; corresponding source and licenses are linked from the preview site's source & licenses page.

## Run the Neutral Playable Sandbox in Minutes

You only need **Godot 4.8 Standard** (no Rust, .NET or Node.js required for everyday authoring or playtesting) to run the built-in neutral RPG sandbox (*Mistlamp Village & Echo Cavern*) locally:

```bash
# Run once after a fresh checkout or clearing .godot/
godot --headless --path . --import

# Launch the sandbox (or press F5 in the Godot editor after import)
godot --path . res://samples/sandbox/main.tscn
```

To add Starweave to your own blank Godot 4.8 project, copy `addons/starweave/` into `res://addons/starweave/` and let Godot finish importing—you can boot the default runtime and build your first playable room right away without enabling the editor plugin (enable the **Starweave** editor plugin only when you want the Content Pack Workbench Dock). See [Quick Start & First Playable Room](getting-started.md#first-room) and the [Sandbox Tour](sandbox-tour.md).

## Choose Your Reading Path

| Your role or goal | Recommended guide |
| --- | --- |
| Just installed the add-on and want to build your first movable room or boot the default runtime in a blank project | [Quick Start & Default Runtime Setup](getting-started.md) · [Build Your First Playable Room](getting-started.md#first-room) |
| Play the built-in neutral sandbox first to see top-down/side-scrolling exploration, dual combat modes and input controls | [Neutral Sandbox Tour](sandbox-tour.md) |
| Author items, characters, dialogues, quests, encounters and rooms in the Godot Inspector and 2D viewport | [First-Party Content Authoring](authoring.md) |
| Connect exploration and two combat implementations, handle returns, defeats and transition failures | [From Room to Battle and Back](gameplay-flow.md) |
| Mount zero-asset optional dialogue box, pause/save menu, battle overlay and cross-platform touch controls | [Optional Default UI & Cross-Platform Input](default-ui-and-input.md) |
| Work with world flags, quest state machines, declarative dialogue, pack merging and corruption-safe saves | [Domain State, Narrative, Packs & Saves](domain-and-saves.md) |
| Use focus stacks, input, audio, transitions, camera, dialogue and optional third-party plugin adapters | [Native Services & Optional Third-Party Adapters](services-and-adapters.md) |
| Look up all seven extension points, cross-language `SaveStorageContract` and public L0–L4 APIs | [Extension Points & Public API Reference](extension-reference.md) |
| Install, integrate, author or export pure-data player content packs and presentation resource packs | [Player Content Packs Overview](player-packs.md) · [Install & Recovery](packs/install-and-play.md) · [Game Integration](packs/game-integration.md) · [Native Workbench](packs/workbench-guide.md) · [End-to-End Walkthrough](packs/walkthrough.md) |
| Troubleshoot common pitfalls and check explicit v1 boundaries | [FAQ & v1 Boundaries](faq.md) |

## Public APIs Covered in These Guides

- **L4 Official Default Runtime Entry**: `GameRuntime`, `RuntimeBootConfig`, and prefabricated scene `addons/starweave/runtime/game_runtime.tscn`.
- **L4 Optional Default UI Components**: `DefaultDialogueBox`, `DefaultPauseSaveMenu`, `DefaultBattleOverlay`, and `MenuAxisRepeater` (under `addons/starweave/ui/public/`—zero external assets, mounted independently, customizable or fully replaceable, not bundled into `GameRuntime`).
- **L4 First-Party Content Authoring Kit (Optional)**: `ItemResource`, `CharacterResource`, `EnemyResource`, `EnemyActResource`, `EncounterResource`, `DeclarativeDialogueResource`, `DialogueNodeResource`, `DialogueChoiceResource`, `QuestResource`, `QuestRuleResource`, `ConditionResource`, `ActionCallResource`, `MapEntryResource`, `ContentBundleResource`, `AuthoringCompileResult`, `AuthoringRuntimeHelper`, `RoomSettings`, `InteractableMarker2D`, `MapPortal2D`, and `EncounterZone2D`.
- **L4 Player Content Packs & Native Workbench**: [Create rooms, recover edits and safely export in Godot](player-packs.md#pack-workbench) (see [Native Workbench Guide](packs/workbench-guide.md)). The workbench and CLI share `PackExporter`; public APIs also include `PackCapabilityManifest`, `PackProjectResource`, `DataRoomBuilder`, `PackRoomRuntime`, `PlayerContentBridge`, `PackPresentationHelper`, and `PackPathResolver`.
- **L0 Startup Assembly & Extension Selection**: `EngineHost`, `ImplementationSet`, and `SaveStorageContract`.
- **L1 Domain & Content Models** (zero scene-tree dependency, independently headless-testable): `ContentRegistry`, `PackLoader`, `WorldState`, `MetaProfile`, `LocationRecord`, `CharacterRecord`, `ActionCatalog`, `ConditionEvaluator`, `QuestDefinition`, `QuestRunner`, `DialogueLineView`, `DeclarativeDialogueDriver`, `SaveMigrator`, `SaveRepository`, and `LocalFileSaveStorage`.
- **L2 Godot Native Services**: `FocusStackService`, `AppLifecycleService`, `InputActionService`, `VirtualControlsOverlay`, `AudioService`, `SceneTransitionService`, `CameraService`, `DefaultCameraDriver`, and `DialogueService`.
- **L3 Exploration, Combat & Optional Adapters**: `ExplorationRunner`, `TopDownExplorationMode`, `SideScrollExplorationMode`, `EncounterTrigger`, `BattleRequest`, `BattleRunner`, `BattleResult`, `BulletTurnBattleSession`, `MinimalDuelBattleSession`, `GameplayFlowCoordinator`, plus zero-embedded-source `PhantomCameraDriver` and `DialogueManagerDriver`.

> Engineering decisions, five-layer dependency rules and the full milestone roadmap are maintained in Simplified Chinese in [Architecture Spec](../../architecture/ARCHITECTURE.md) and [Development Roadmap](../../architecture/ROADMAP.md).

## Sharing & Attribution

Original guide prose by CyberNova is additionally available under [CC BY-SA 4.0](../../../LICENSES/CC-BY-SA-4.0.txt). Code examples, theme files, project marks and third-party materials remain governed by their respective licenses. See [Attribution & License Scope](../../../ASSETS_LICENSES.md).
