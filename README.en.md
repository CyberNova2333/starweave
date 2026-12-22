# Starweave

> [简体中文](./README.md) | [English](./README.en.md)

**Starweave** is a five-layer pluginized general RPG engine foundation for **Godot 4.8 Standard**, delivered as a standard Godot plugin package (`addons/starweave/`, introduced starting in Step 2).

- **First Host Target**: High-quality 2D real-time pixel exploration and real-time bullet-hell hybrid turn-based combat inspired by Undertale / UTY fan games.
- **Architectural Boundary**: Undertale-style gameplay is Starweave's **first target host, not its sole purpose** — its dimension-agnostic core, contracts, and save models avoid genre/dimension lock-in and evolve cleanly toward general 2D and 3D RPGs.
- **Native Editor Workbench**: Instead of building a separate custom IDE, Starweave turns the native Godot 4.8 editor — combined with custom `Resource` (`.tres`) assets, standard prefabs, declarative dialogue scripts (`.dialogue`), and minimal `@tool` helpers — into an approachable workbench for designers, writers, and artists.

---

## Architecture Overview

See [ARCHITECTURE.md](./docs/architecture/ARCHITECTURE.md) and [NORTH_STAR.md](./docs/blueprint/NORTH_STAR.md) for the authoritative living specifications.

- **Layer 0 (Microkernel & Cross-Language Contracts)**: Single root entry `EngineHost`, `PluginRegistry` (DAG topological sort with reverse rollback on boot failure), four extension primitives (`Service`, `ImplSlot`, `PipelineSlot`, `EventBus`), and `contracts/*` adhering strictly to Godot's `ClassDB + Variant` lowest-common-denominator ABI.
- **Layer 1 (Dimension-Agnostic RPG Domain)**: `core.story`, `core.save`, `core.data`, `core.rpg`, and `core.narrative`, strictly prohibited from referencing `Node2D`, `Node3D`, or `Control`.
- **Layer 2 (Dimension-Agnostic Engine Services)**: `service.ui_input`, `service.audio`, `service.scene`, and `service.camera`.
- **Layer 3 (Gameplay Modules & Third-Party Isolation)**: `modules/world_2d`, `modules/battle_ut`, and `engine/adapters/` (the sole layer allowed to import third-party `addons/`). Every native acceleration slot (Rust `gdext` reserved) or third-party adapter slot ships with a full GDScript `fallback`.
- **Layer 4 (Consumers)**: Neutral minimal sandbox `samples/` (Step 5) and downstream standalone game repositories mounting `addons/starweave/`.

---

## Development Setup & Three-Tier Verification

Repository governance, static guardrails, and test orchestration rely exclusively on **Python 3.10+ standard library + Godot 4.8 headless CLI** (zero Node.js / `node_modules` dependencies).

```bash
# 1. One-shot local setup (configure Git hooks, commit template, and environment checks)
python3 tools/setup_repo.py

# 2. Fast Tier 1 static guardrails (security hygiene, repo standards, license ledger, layer/ABI & anti-patterns)
python3 tools/check_all.py --fast

# 3. Full three-tier verification (Tier 1 static + Tier 2 Godot 4.8 headless import/parse + Tier 3 headless tests)
python3 tools/check_all.py
```

---

## Development Status

Active milestone progress is tracked in [ROADMAP.md](./docs/architecture/ROADMAP.md) and architecture decision records live in [docs/adr/](./docs/adr/):

- **Step 0** (Accepted): Environment verification, five-layer architecture blueprint, cross-language ABI contract specification, AGPLv3 additional terms, and living documentation baseline.
- **Step 1** (In Progress): Day 0 repository governance, offline local Git hooks, three-tier verification engine, minimal host project, and zero-dependency headless test runner.
- **Step 2–5** (Planned): Layer 0 microkernel & contracts → Layers 1–2 core, services & adapters → Layer 3 `world_2d` / `battle_ut` → Layer 4 neutral sandbox & non-programmer collaboration guides.

---

## Licensing & Compliance

- First-party source code and documentation in this repository are licensed under **[GNU AGPL-3.0-only](./LICENSE)** together with Additional Terms **v1.6.7-r4**:
  - Authoritative Chinese text: [LICENSE-ADDITIONAL_TERMS-zh-CN.md](./LICENSE-ADDITIONAL_TERMS-zh-CN.md)
  - English reference translation: [LICENSE-ADDITIONAL_TERMS-en.md](./LICENSE-ADDITIONAL_TERMS-en.md)
  - Non-normative implementation guide: [IMPLEMENTATION-GUIDE.zh-en.md](./IMPLEMENTATION-GUIDE.zh-en.md)
- Full attribution, AI tooling boundaries, third-party code components, and independent asset records are maintained in [ASSETS_LICENSES.md](./ASSETS_LICENSES.md) and [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md).
