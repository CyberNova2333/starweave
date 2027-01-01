# Starweave Godot Add-On (v{{VERSION}})

[简体中文](README.md) | **English**

A modular RPG framework for **Godot 4.8 Standard** with pure-GDScript defaults. Everyday authoring and playtesting require **no** Rust, Node.js, .NET, or third-party plugins.

## 1. Requirements & Compatibility Boundaries

- **Engine**: Godot `4.8.x Standard`
- **Blank projects**: Supported out of the box.
- **Existing projects**: Supported when `res://addons/starweave/` does not already exist and there are no conflicting global `class_name` declarations. Extracting this archive writes only inside `addons/starweave/` and **never overwrites** your project's `README.md`, `LICENSE`, `project.godot`, or other `addons/<plugin>/` directories. (When you explicitly enable the editor plugin in Project Settings, Godot updates `[editor_plugins]` in `project.godot` as usual.)
- **Upgrading or replacing an existing `addons/starweave/` folder**: Do **not** blindly merge-overwrite an older version (this can leave stale `.gd` and `.uid` files behind). Back up your project and old `addons/starweave/` directory first, delete the old folder completely, then install the new archive; restore from backup if needed.
- **Godot global `class_name` conflicts**: This add-on registers generic public global classes (such as `GameRuntime`, `WorldState`, `ItemResource`, and `CharacterResource`). If your existing project already declares a global class with the same name, Godot will report a duplicate global class or fail to instantiate the conflicting script. Inspect editor/import output to identify the conflicting script, rename your local class or remove its duplicate `class_name`, and re-import.

## 2. Installation & Integrity Check

If you received the companion checksum file `starweave-addon-{{VERSION}}.zip.sha256`, verify download integrity first (SHA-256 verifies file integrity only and is **not** a cryptographic publisher signature):

```bash
sha256sum -c starweave-addon-{{VERSION}}.zip.sha256
```

Install into your Godot 4.8 project using any of the three methods below:

1. **Godot 4.8 Built-In Asset Installer (Recommended)**: Open your project → top **Asset Store / AssetLib** → **Import...** → select `starweave-addon-{{VERSION}}.zip` → keep the default **Ignore Asset Root unchecked** → verify all preview entries land under `res://addons/starweave/` with no conflicts → install.
2. **Direct extraction into the project root**: `unzip starweave-addon-{{VERSION}}.zip -d <your_project_dir>/` (the archive root starts directly at `addons/starweave/` with no extra wrapper folder).
3. **Manual copy**: Extract to a temporary directory and copy `addons/starweave/` to `res://addons/starweave/`.

## 3. Verify First Import & Minimal Boot Example

Open your project in Godot 4.8 (or run `godot --headless --path . --import`) and confirm zero script parse errors. All public `class_name` types are now available immediately.

**No editor plugin activation or global Autoload is required** to run default engine services. Attach the snippet below to any `Node2D` main scene to verify installation:

```gdscript
extends Node2D

const RUNTIME_SCENE := preload("res://addons/starweave/runtime/game_runtime.tscn")

var runtime: GameRuntime = null


func _ready() -> void:
	runtime = RUNTIME_SCENE.instantiate() as GameRuntime
	add_child(runtime)

	var cfg := RuntimeBootConfig.new()
	cfg.enable_virtual_controls = false
	var err := runtime.boot(cfg)
	assert(err == OK, "Boot failed: %s" % str(runtime.get_boot_diagnostics()))
```

## 4. When to Enable the Editor Plugin

- **Building and running games** (`GameRuntime`, default services, optional default UI, first-party authoring `Resource` classes): **No** editor plugin activation required.
- **Using the in-editor Content Pack Workbench Dock and `ActionCallResource` Inspector helper** (for creating and exporting player content packs): enable **Starweave** under **Project → Project Settings → Plugins**. Disabling the plugin cleanly removes the dock, menu item, and signal connections.

## 5. First Playable Room & Full Product Guides

Follow the full step-by-step guides in the repository (pinned to version `v{{VERSION}}`):

- [English Product Guide Index](https://github.com/CyberNova2333/starweave/blob/v{{VERSION}}/docs/guide/en/index.md)
- [Quick Start & First Playable Room](https://github.com/CyberNova2333/starweave/blob/v{{VERSION}}/docs/guide/en/getting-started.md#first-room)
- [First-Party Native Content Authoring](https://github.com/CyberNova2333/starweave/blob/v{{VERSION}}/docs/guide/en/authoring.md)
- [Optional Default UI & Cross-Platform Input](https://github.com/CyberNova2333/starweave/blob/v{{VERSION}}/docs/guide/en/default-ui-and-input.md)
- [Player Content Packs & Native Workbench](https://github.com/CyberNova2333/starweave/blob/v{{VERSION}}/docs/guide/en/player-packs.md#pack-workbench)
- [Source Repository](https://github.com/CyberNova2333/starweave) (central web docs at `https://docs.cbnv.me/starweave/` will be available once published)

## 6. Verified Scope & Known Hardware Pending Gaps

- Release `v{{VERSION}}` has been functionally verified across Linux (hardware rendering), Windows 11 VM, macOS Sequoia Intel VM (interactive software rendering), and Android, alongside accepted standalone dual-extension Rust / GDExtension interop and pure-GDScript fallback verification.
- **Known hardware pending gaps**:
  - **Physical gamepad**: `InputActionService` implements standard gamepad action mapping and passes automated unit tests, but physical gamepad sign-off has not yet been performed and remains pending hardware availability.
  - **Physical macOS audio & Apple Silicon**: macOS verification currently covers an Intel `x86_64` macOS Sequoia VM with software rendering and fallback `dummy` audio; physical Mac (Apple Silicon / CoreAudio hardware) verification remains pending.

## 7. License & Third-Party Notices

- First-party source code in this add-on is licensed under **GNU AGPL-3.0-only** ([LICENSE](LICENSE)) plus Additional Terms **v1.6.7-r4** (authoritative Simplified Chinese text: [LICENSE-ADDITIONAL_TERMS-zh-CN.md](LICENSE-ADDITIONAL_TERMS-zh-CN.md); English reference translation: [LICENSE-ADDITIONAL_TERMS-en.md](LICENSE-ADDITIONAL_TERMS-en.md)).
- This core add-on package (`addons/starweave/`) **embeds zero third-party code, third-party Godot plugins, or media/font assets**. Full repository attribution and notices are included in [ASSETS_LICENSES.md](ASSETS_LICENSES.md) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
