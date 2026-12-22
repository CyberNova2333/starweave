<h1 align="center">Starweave</h1>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-AGPLv3-blue.svg" alt="License: AGPLv3" /></a>
  <a href="docs/architecture/ARCHITECTURE.md"><img src="https://img.shields.io/badge/Godot-4.8%20Standard-478cbf.svg" alt="Godot 4.8 Standard" /></a>
</p>

<p align="center">
  <a href="README.md">简体中文</a> | <strong>English</strong>
</p>

<p align="center">
  <a href="docs/architecture/ARCHITECTURE.md">Architecture Spec (ZH)</a> · <a href="docs/architecture/ROADMAP.md">Roadmap (ZH)</a> · <a href="#quick-start">Quick Start</a>
</p>

Starweave is a five-layer pluginized general RPG engine foundation for **Godot 4.8 Standard**, distributed as a standard Godot plugin package (`addons/starweave/`, introduced starting in Step 2). Undertale / UTY-style 2D real-time pixel exploration and real-time bullet-hell hybrid combat serve as its **first target host rather than its sole purpose**: its dimension-agnostic domain and engine services, lowest-common-denominator cross-language ABI, and mandatory GDScript fallbacks keep the foundation ready for general 2D and 3D RPG evolution.

## Core Capabilities & Runtime Flow

- **Strict Five-Layer Unidirectional Plugin Architecture**: Separates Layer 0 microkernel and contracts (`EngineHost`, `PluginRegistry`, and `Service` / `ImplSlot` / `PipelineSlot` / `EventBus`), Layers 1–2 dimension-agnostic domain and engine services, Layer 3 gameplay modules plus the sole third-party isolation layer (`engine/adapters/`), and Layer 4 consumers, enforced automatically by Tier 1 static guards.
- **Cross-Language Lowest-Common-Denominator ABI & Graceful Fallback**: Enforces Godot's native `ClassDB + Variant` ABI across plugin boundaries on **Godot 4.8 Standard**, reserving **Rust (`gdext`)** as the preferred native acceleration language while remaining compatible with C++ and Godot .NET downstream scripts. Every native or third-party adapter slot ships with a complete GDScript `fallback` so the project runs with zero native toolchains.
- **Native Editor Workbench**: Avoids building a custom external IDE by turning the native Godot 4.8 editor — combined with custom `Resource` (`.tres`) assets, standard prefabs, declarative `.dialogue` scripts, and minimal `@tool` helpers — into an approachable workbench for designers, writers, and artists.
- **Zero-Node.js Three-Tier Verification Gates**: Offline local Git hooks and GitHub Actions CI share a single **Python 3.10+ stdlib + Godot 4.8 headless CLI** verification engine covering 28 Tier 1 static rules (security hygiene, repository standards, license ledger, five-layer dependencies & ABI, and 8 zero-exemption anti-patterns), Tier 2 headless import and full first-party script compilation checks, and Tier 3 headless automated tests.

## Capabilities & Explicit Non-Goals

| Area | What Starweave Delivers (Current & Planned Baseline) | Explicit Non-Goals & Hard Bounds |
| :--- | :--- | :--- |
| Milestone Coverage | **Steps 0–1 accepted & landed**: five-layer architecture blueprint, ADR-0001/0002, AGPLv3 additional terms & four-section ledger, Repo Standard v1.0.0 manifest, offline Git hooks, three-tier gate engine (`tools/check_all.py`), and zero-dependency headless test runner; **Steps 2–5 next**: microkernel & contracts → dimension-agnostic core/services & adapters → `world_2d` / `battle_ut` → neutral sandbox | **Zero 3D placeholder code** today (dimension-agnostic L1–L2 leaves the door open for future `modules/world_3d`, without premature stub nodes) |
| Plugin & Cross-Language Boundaries | Layer 0 manages plugin lifecycles via a single `EngineHost`, deterministic DAG topological sort, and reverse rollback on boot failure; `engine/adapters/` is the sole layer permitted to reference third-party `addons/` | **No** uncontracted global Autoload webs, **no** cross-module internal imports within the same layer, and **no** `Node2D` / `Node3D` / `Control` references in Layers 0–2 |
| Authoring & Host Baseline | Runs out of the box on Godot 4.8 Standard so designers, writers, and artists need neither Godot .NET nor a Rust / C++ compiler to author, playtest, or run headless tests | **No custom standalone desktop IDE** and **no Node.js / pnpm / `node_modules`** introduced for repository verification |
| Repository Content & Compliance | Hosts engine code, governance tooling, and (in Step 5) a minimal neutral sandbox with placeholder geometry/dialogue, governed by `AGPL-3.0-only` + Additional Terms v1.6.7-r4 and `ASSETS_LICENSES.md` | **Never** bundles third-party copyrighted story scripts, music, characters, or artwork from any specific fan or commercial game |

```mermaid
flowchart LR
  A["Local Dev & Hooks (pre-commit / commit-msg / pre-push)"] --> B["Tier 1 Static Guards (Security / Governance / Licenses / Layer & ABI / Anti-Patterns)"]
  B --> C["Tier 2 Godot 4.8 Headless Import & Full Script Parse"]
  C --> D["Tier 3 Python Guard Unit Tests & GDScript Headless Suites"]
  D --> E["Standard Godot Plugin addons/starweave/ (from Step 2)"]
  E --> F["Neutral Sandbox samples/ & Downstream Game Repos"]
```

## Quick Start

Prerequisites: **Python 3.10+** (standard library only) and **Godot 4.8 Standard** (headless CLI and editor).

```bash
python3 tools/setup_repo.py
python3 tools/check_all.py
```

Running `setup_repo.py` after cloning wires local offline Git hooks (`tools/repo_maintenance_hooks`), sets `.gitmessage.txt` as `commit.template`, and verifies your local toolchain. Common verification commands are indexed below:

| Workflow / Target | Command | Notes & Reference |
| :--- | :--- | :--- |
| One-shot local setup | `python3 tools/setup_repo.py` | Configures `core.hooksPath`, `commit.template`, and audits Python / Godot 4.8 / Git SSH signing |
| Fast Tier 1 static guardrails | `python3 tools/check_all.py --fast` | Runs all 5 static rule groups (28 rules, ~`0.05s`); see [Architecture Spec](docs/architecture/ARCHITECTURE.md) |
| Full three-tier verification | `python3 tools/check_all.py` | Runs Tier 1 static guards + Tier 2 Godot 4.8 headless import/parse + Tier 3 test suites |
| Static guardrail unit tests | `python3 -m unittest discover -s tests/tools -p "test_*.py" -v` | Exercises positive and negative guardrail/hook cases in isolated temporary directories |
| Godot headless test runner | `godot --headless --path . --script res://tests/headless/run_tests.gd` | Supports `-- --filter=<keyword>` to run matching test suites or cases |

## Pre-Adoption FAQ

### Do designers, writers, or artists need Rust or Godot .NET installed?

No. Starweave targets **Godot 4.8 Standard** by default and enforces a strict fallback rule: every future native acceleration slot (such as Rust `gdext`) or third-party adapter slot must provide a complete GDScript `fallback`, allowing zero-toolchain editing and playtesting.

### Is Starweave only meant for Undertale-style fan games?

No. Undertale / UTY-style 2D pixel exploration and bullet-hell hybrid combat are Starweave's **first target host** to battle-test the architecture under real gameplay complexity. Layers 0–2 remain strictly dimension-agnostic with array-based party state and neutral save models, enabling future parallel `modules/world_3d` and alternative combat plugins.

### Why is Starweave packaged as `addons/starweave/`?

Delivering the engine as a standard Godot plugin package guarantees 100% identical `res://addons/starweave/...` paths across the engine repository and every downstream game repository, enabling clean upgrades via `git submodule`, `git subtree`, or release archives alongside native Godot plugin toggling.

### Does this repository bundle game story content, art/audio assets, or third-party plugins?

As of Step 1, zero third-party `addons/` plugins or external media assets are bundled; Step 5 adds only a neutral minimal placeholder sandbox for end-to-end verification. Any future third-party plugin or independent asset must be recorded in [ASSETS_LICENSES.md](ASSETS_LICENSES.md) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and reconciled by Tier 1 checks.

## Reading Paths

Living architecture documents and ADRs live under `docs/` (authored in Simplified Chinese):

| Goal | Primary Entry | Supporting Records |
| :--- | :--- | :--- |
| Understand project vision, engineering principles & non-goals | [North Star Blueprint (NORTH_STAR.md)](docs/blueprint/NORTH_STAR.md) | [Collaboration Guide (AGENTS.md)](AGENTS.md) |
| Review five-layer dependency matrix, primitives, ABI & FSM | [Architecture & Contracts (ARCHITECTURE.md)](docs/architecture/ARCHITECTURE.md) | [ADR-0001 Baseline Decisions](docs/adr/ADR-0001-architecture-and-governance-baseline.md) |
| Check active milestone, acceptance criteria & upcoming steps | [Step-by-Step Roadmap (ROADMAP.md)](docs/architecture/ROADMAP.md) | [ADR-0002 Day 0 Guardrails](docs/adr/ADR-0002-day0-guardrails-and-tier2-headless-verification.md) |
| Inspect repo metadata, CI pipeline & fixture allowlist policy | [Repo Standard (repo-standard.json)](.github/repo-standard.json) · [Metadata (meta.json)](meta.json) | [CI Workflow (ci.yml)](.github/workflows/ci.yml) · [Fixtures Policy](tests/fixtures/README.md) |
| Audit human attribution, AI tooling boundaries & asset licenses | [License & Assets Ledger (ASSETS_LICENSES.md)](ASSETS_LICENSES.md) | [Third-Party Notices (THIRD_PARTY_NOTICES.md)](THIRD_PARTY_NOTICES.md) |

## License & Acknowledgements

- First-party engine source code, governance tooling, and original documentation are licensed under **[GNU Affero General Public License v3.0 (AGPL-3.0-only)](LICENSE)**.
- Third-party software and independent asset summaries are tracked in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) (no third-party code or independent media assets are bundled yet).
- Development and headless runtime ecosystem acknowledgements: [Godot Engine](https://godotengine.org/) (MIT License) and the [Python](https://www.python.org/) standard library (PSF License).
- Independent open-source general RPG engine foundation with no affiliation to any commercial game or title.
- **Additional Terms & Assets**: Pursuant to Section 7 of GNU AGPLv3, Covered Material is governed by [`LICENSE-ADDITIONAL_TERMS-zh-CN.md`](LICENSE-ADDITIONAL_TERMS-zh-CN.md) (English reference translation: [`LICENSE-ADDITIONAL_TERMS-en.md`](LICENSE-ADDITIONAL_TERMS-en.md); the Simplified Chinese Full Text prevails), setting forth provenance, modification marking, anti-impersonation, conditional permissive-extension exemptions, and project identifier boundaries; engineering guidance is provided in [`IMPLEMENTATION-GUIDE.zh-en.md`](IMPLEMENTATION-GUIDE.zh-en.md), and the unified four-section manifest of human authors, AI assistants, upstream/third-party code, and independent artwork, fonts, and project identifiers is maintained in [`ASSETS_LICENSES.md`](ASSETS_LICENSES.md). Authorization for additional requirements and for Sections 9.5–9.6 additional permissions is verified separately per copyright holder; third-party or upstream materials remain governed by their existing valid licenses.
