<p align="center">
  <img src="brand/logo.png" alt="Starweave, a blue square and a cyan diamond woven around a four-pointed star" width="96" />
</p>

<h1 align="center">Starweave</h1>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-AGPLv3-blue.svg" alt="License: AGPLv3" /></a>
  <a href="docs/architecture/ARCHITECTURE.md"><img src="https://img.shields.io/badge/Godot-4.8%20Standard-478cbf.svg" alt="Godot 4.8 Standard" /></a>
</p>

<p align="center">
  <a href="README.md">简体中文</a> | <strong>English</strong>
</p>

<p align="center">
  <a href="docs/guide/en/index.md">User Guides</a> · <a href="docs/architecture/ARCHITECTURE.md">Architecture Spec (ZH)</a> · <a href="docs/architecture/ROADMAP.md">Roadmap (ZH)</a> · <a href="#quick-start">Quick Start</a>
</p>

Starweave is a modular RPG framework for **Godot 4.8 Standard**, distributed as a Godot add-on under `addons/starweave/`. Its first target is Undertale / UTY-style 2D pixel exploration and turn-based combat with real-time bullet patterns. Characters, items, story progress and saves stay independent of how a map is drawn, leaving room for other 2D and 3D games.

**Development status** — Steps 0 through 5 (default runtime entry, first-party authoring kit, neutral playable sandbox, optional default UI, player content pack pipeline with native Godot workbench, and bilingual standalone VitePress product documentation site) and all in-repo Pre-Release Batches **P1 through P3** (real dual-extension Rust / GDExtension interop & pure-GDScript fallback, deterministic `0.1.0` candidate add-on package & GUI editor delivery, four-platform native export baseline & full gameplay loop, and [Batch P3c: Physical Device Sign-Off, Bundled Licenses & Release Readiness](docs/architecture/ROADMAP.md) covering release identity, offline license viewer & Android template runtime notices, desktop smokes, formal Android Release APK signing, and physical ARM64 Android 16 verification & hands-on sign-off) have been **formally accepted inside the repository**. The project is now in **Stage C: `0.1.0` External Release Design & Execution Discussion** (no external public release has been executed yet: Linux physical gamepad and macOS physical audio / Apple Silicon remain documented hardware pending gaps; the central docs site passed isolated snapshot pre-flight and is not yet publicly live; reorganized commits and dual-remote pushes have completed; `v0.1.0` tagging, GitHub Release upload, live `v0.1.0` guide URL verification, and GitHub Secrets/Actions signing automation await separate maintainer authorization). Creators can use the [native Godot workbench](docs/guide/en/player-packs.md#pack-workbench) to build rooms and Step 5B resources, configure tile atlases and resource packs, assist open action parameters in the Inspector, locate issues and safely export folders or ZIP files.

## How games will use Starweave

- **The game controls its flow.** Keep the main scene alive and add the engine entry node for default services. Rooms can change while story progress, inventory and music persist. Built-in modules receive the interfaces they need at startup and use Godot signals for notifications.
- **Choose how each map and encounter plays.** Replace a damage formula, switch from a top-down village to a side-scrolling cave, or use a different combat system for a particular encounter. Games register available implementations at startup and select them as needed.
- **Use the same gameplay on desktop and mobile.** Games can replace the default on-screen controls. Release testing will cover exploration, combat, saving, loading and resuming on desktop and at least one mobile platform.
- **Create content in Godot.** Game teams use scenes, resources and scripts directly. Players can build rooms and quests within the limits set by the game author, export data and resource packs, and load them on the next launch. Player-installed code extensions are planned for a later release.

GDScript defaults let teams create and playtest without installing Rust or .NET; standalone dual-extension Rust / GDExtension interop verification ([sample](samples/rust_extensions/README.md)) has been accepted. User guides live in [`docs/guide/`](docs/guide/index.md) and are built independently with VitePress in [`docs-site/`](docs-site/README.md).

## Quick Start

These commands check the development repository. Install **Python 3.10+** and **Godot 4.8 Standard**, then run the following from the repository root. Initial setup configures local Git hooks and the commit template and checks your environment.

```bash
python3 tools/setup_repo.py
python3 tools/check_all.py
```

Set `GODOT_BIN` to the executable if Godot is outside your search path. Set `REPO_SETUP_SKIP_HINTS=1` to hide the command suggestions at the end of setup.

| Goal | Command |
| --- | --- |
| Check repository, license and architecture rules | `python3 tools/check_all.py --fast` |
| Run static checks, headless import, script compilation and automated tests | `python3 tools/check_all.py` |
| Test the guards and local hooks separately | `python3 -m unittest discover -s tests/tools -p "test_*.py" -v` |
| Run the Godot tests separately | `godot --headless --path . --script res://tests/headless/run_tests.gd` |

## Reading Paths

The engineering documents are in Simplified Chinese.

| Topic | Documents |
| --- | --- |
| User guides and standalone docs site | [User Guide Index (EN)](docs/guide/en/index.md) · [Getting Started (EN)](docs/guide/en/getting-started.md) · [Sandbox Tour (EN)](docs/guide/en/sandbox-tour.md) · [User Guides (ZH)](docs/guide/index.md) · [Docs Site Guide (ZH)](docs-site/README.md) |
| Goals and long-term principles | [North Star](docs/blueprint/NORTH_STAR.md) · [Collaboration guide](AGENTS.md) |
| Layer responsibilities, scene changes, combat results and player packs | [Architecture](docs/architecture/ARCHITECTURE.md) · [Design rationale](docs/adr/ADR-0004-native-modules-and-extension-boundaries.md) |
| Current scope and acceptance criteria | [Roadmap](docs/architecture/ROADMAP.md) · [Quality gates](docs/adr/ADR-0002-day0-guardrails-and-tier2-headless-verification.md) |
| Repository and verification settings | [Repository standard](.github/repo-standard.json) · [Metadata](meta.json) · [CI](.github/workflows/ci.yml) · [Fixtures](tests/fixtures/README.md) |

## License & Acknowledgements

- First-party engine source code, governance tooling, and original documentation are licensed under **[GNU Affero General Public License v3.0 (AGPL-3.0-only)](LICENSE)**.
- Original prose in the [product guides](docs/guide/en/index.md) (and [Simplified Chinese source](docs/guide/index.md)) is also available under [CC BY-SA 4.0](LICENSES/CC-BY-SA-4.0.txt). Code examples, the theme, marks and third-party materials retain their [respective licenses](ASSETS_LICENSES.md).
- Third-party software and independent asset summaries are tracked in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) (the core add-on `addons/starweave/` has zero third-party dependencies; `samples/sandbox/assets/` includes registered CC0 pixel and audio example assets).
- Development and headless runtime ecosystem acknowledgements: [Godot Engine](https://godotengine.org/) (MIT License) and the [Python](https://www.python.org/) standard library (PSF License).
- Starweave is an independent open-source project with no affiliation to any commercial game.
- **Additional Terms & Assets**: Pursuant to Section 7 of GNU AGPLv3, Covered Material is governed by [`LICENSE-ADDITIONAL_TERMS-zh-CN.md`](LICENSE-ADDITIONAL_TERMS-zh-CN.md) (English reference translation: [`LICENSE-ADDITIONAL_TERMS-en.md`](LICENSE-ADDITIONAL_TERMS-en.md); the Simplified Chinese Full Text prevails), setting forth provenance, modification marking, anti-impersonation, conditional permissive-extension exemptions, and project identifier boundaries; engineering guidance is provided in [`IMPLEMENTATION-GUIDE.zh-en.md`](IMPLEMENTATION-GUIDE.zh-en.md), and the unified four-section manifest of human authors, AI assistants, upstream/third-party code, and independent artwork, fonts, and project identifiers is maintained in [`ASSETS_LICENSES.md`](ASSETS_LICENSES.md). Authorization for additional requirements and for Sections 9.5–9.6 additional permissions is verified separately per copyright holder; third-party or upstream materials remain governed by their existing valid licenses.
