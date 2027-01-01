# End-to-End Walkthrough: Two-Room Expansion & Resource Pack

This step-by-step checklist builds a two-room gameplay datapack (`grove`) mounted onto the official sandbox's Mistlamp Village north gate plus a matching visual/music resource pack (`grove_rp`). Everything is authored inside **Godot 4.8 Standard** and the native Workbench Dock—**zero hand-written JSON and zero edits to sandbox source code**.

> **Editor UI language note**: The built-in Workbench Dock currently displays Simplified Chinese labels in Godot 4.8. Exact in-editor labels are included in parentheses alongside English descriptions throughout each step.

## Step 0: Obtain or Export a Capability Snapshot

- **Player creators**: Obtain `capability_snapshot.json` directly from the game's author (or skip importing to edit in no-snapshot mode, confirm the second prompt before exporting, and let the game perform authoritative validation on launch).
- **Game developers / reproducing locally with this repository's sandbox**: The sandbox does not ship a static snapshot file; create a small temporary script (e.g. `export_sandbox_snapshot.gd`) in the repository project. After running `godot --headless --import` once, run `godot --headless --path . --script export_sandbox_snapshot.gd` from the repository root to export a snapshot from [`samples/sandbox/main.gd`](../../../../samples/sandbox/main.gd)'s live manifest and `ActionCatalog`, then use the file printed after `SNAPSHOT_SAVED=`:

```gdscript
extends SceneTree

func _init() -> void:
	var SandboxMain := load("res://samples/sandbox/main.gd")
	var m: PackCapabilityManifest = SandboxMain.call("_build_default_capability_manifest")
	var cat := ActionCatalog.new()
	cat.register_builtin_actions()
	var heal: Dictionary = SandboxMain.call("_build_heal_party_action_entry")
	cat.register_action(String(heal["name"]), heal["schema"], heal["handler"])
	var f := FileAccess.open("user://sandbox_capability_snapshot.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(m.export_creator_snapshot("0.1.0", cat), "\t"))
	f.close()
	print("SNAPSHOT_SAVED=", ProjectSettings.globalize_path("user://sandbox_capability_snapshot.json"))
	quit(0)
```

> Custom games work the same way (see [Game Integration Guide Section 2](game-integration.md#creator-snapshot)): publish `capability_snapshot.json` alongside your game so creators simply import it in the workbench.

## Step 1: Import the Snapshot & Create the Datapack Project + Bundle

1. Create a blank **Godot 4.8 Standard** project, copy `addons/starweave/` into `res://addons/starweave/`, enable **Starweave** under **Project → Project Settings → Plugins**, and open the right-side **Content Pack Workbench** (`内容包工作台`) Dock.
2. In the top bar under **Capability Snapshot** (`能力快照`), click **Import** (`导入`) and select `sandbox_capability_snapshot.json`. Verify the status banner reports a loaded snapshot with complete action schemas, and inspect **Content & Capabilities → Snapshot Lookup** (`内容与能力 → 能力快照速查`) to confirm portal anchor `village_north_gate`, custom action `sandbox_heal_party(amount:int*)`, combat mode `duel`, and the 4 opened presentation resource slots.
3. Under **Pack Project** (`包工程`), click **New** (`新建`):
   - Pack kind: **Datapack** (`数据包 (datapack)`);
   - Pack ID: `grove`; Display name: `Starlight Grove`; Save path: `res://packs/grove/pack.tres`.
4. Switch to **Content & Capabilities** (`内容与能力`) and click **+New & Mount** (`+新建并挂载`) to create and bind `res://packs/grove/content_bundle.tres` (undoable via `Ctrl+Z`).

## Step 2: Create & Configure the Four Step 5B Content Resources

In **Content & Capabilities** (`内容与能力`), select each category from the dropdown and click **+New Template** (`+新建模板`), then fill in the fields in Godot's native **Inspector**:

1. **Key Item `grove:sanctum_key`** (Category: `物品 (ItemResource)`, ID: `grove:sanctum_key`, Display Name: `Sanctum Key`, Path: `res://packs/grove/content/items/sanctum_key.tres`):
   - Change `category` from `"consumable"` to `"key"`;
   - Set `description` to `"An ancient key that unlocks the inner sanctum."`;
   - Keep `usable_in_battle = false`.
2. **Keeper Dialogue `grove:keeper_talk`** (Category: `对话 (DeclarativeDialogue)`, ID: `grove:keeper_talk`, Display Name: `Grove Keeper`, Path: `res://packs/grove/content/dialogues/keeper_talk.tres`):
   - Expand `nodes` → `nodes[0]` (pre-populated with `node_id = "start"`, `node_kind = LINE`, `next_node_id = "END"`):
     - Set `speaker = "Grove Keeper"`;
     - Set `text = "Welcome to the Outer Hall! Let me heal you. Take the Sanctum Key from the chest to enter the Inner Sanctum."`;
   - Expand `nodes[0]` → **`actions`**, add an embedded **`ActionCallResource`**:
     - Open it and set `kind = CUSTOM` (or click **Switch to CUSTOM** / `切换为自定义动作 (CUSTOM)` at the bottom of the Inspector);
     - In the Inspector's **Pack Action Call Helper** (`内容包动作调用辅助`), select **`sandbox_heal_party [可辅助]`**, enter **`8`** for `amount (int*)`, and click **Apply Action & Params** (`应用动作与参数`, single undoable step).
     - To limit healing to once, add a `BRANCH` node paired with a `SET_FLAG` action (e.g. `grove:healed_once`).
3. **Trial Quest `grove:grove_trial`** (Category: `任务 (QuestResource)`, ID: `grove:grove_trial`, Display Name: `Grove Trial`, Path: `res://packs/grove/content/quests/grove_trial.tres`):
   - Keep `initial_stage = "not_started"`;
   - Set `stages` to 4 entries: `["not_started", "seeking_key", "ready_trial", "cleared"]`;
   - Resize `rules` to 6 `QuestRuleResource` entries using the table below. Leave `actions` empty on all rules; only rule 0 needs a `condition`. Rules evaluate top-to-bottom per event, so keep rules 0 and 1 in order to distinguish talking with vs. without the key:

| Order | `rule_id` | `from_stage` | `event_id` | `condition` | `to_stage` | Purpose |
| --- | --- | --- | --- | --- | --- | --- |
| 0 | `talk_with_key` | `not_started` | `dialogue_ended:grove:keeper_talk` | `ConditionResource` (`Kind = ITEM_AT_LEAST`, `item_id = "grove:sanctum_key"`, `min_count = 1`) | `ready_trial` | Talking while already holding the key jumps straight to `ready_trial` |
| 1 | `talk_no_key` | `not_started` | `dialogue_ended:grove:keeper_talk` | `<empty>` | `seeking_key` | Talking without the key enters `seeking_key` |
| 2 | `key_from_start` | `not_started` | `grove:key_found` | `<empty>` | `ready_trial` | Opening the chest before talking still advances to `ready_trial` |
| 3 | `key_from_seeking` | `seeking_key` | `grove:key_found` | `<empty>` | `ready_trial` | Opening the chest after talking advances to `ready_trial` |
| 4 | `trial_victory` | `ready_trial` | `encounter_victory:grove:stone_sentinel` | `<empty>` | `cleared` | Defeating the sentinel completes the trial |
| 5 | `trial_spared` | `ready_trial` | `encounter_spared:grove:stone_sentinel` | `<empty>` | `cleared` | Sparing the sentinel also completes the trial |

4. **Sentinel Encounter `grove:stone_sentinel`** (Category: `遭遇 (EncounterResource)`, ID: `grove:stone_sentinel`, Display Name: `Stone Sentinel`, Path: `res://packs/grove/content/encounters/stone_sentinel.tres`):
   - Set `battle_mode_id = "duel"` (the opened minimal-duel mode; leave blank for default bullet-turn combat);
   - Expand `enemies[0]`: set `id = "stone_sentinel"`, `display_name = "Stone Sentinel"`, `max_hp = 12`, `initial_hp = -1`, `atk = 3`, `def = 0`, `exp_reward = 15`, `gold_reward = 10`, `can_spare = true`, `spare_threshold = 1`.

## Step 3: Build Both Rooms, Tile Mappings, BGM & Map Objects

Switch to **Rooms & Tiles** (`房间与瓦片`) and create both rooms:

1. **Outer Hall `grove:outer_hall` (`res://packs/grove/rooms/outer_hall.tscn`)**:
   - Click **+New Room** (`+新建房间`): Room ID `grove:outer_hall`, Display Name `Outer Hall`, Path `res://packs/grove/rooms/outer_hall.tscn`.
   - In the room form:
     - **Host Portal Anchor** (`宿主门锚点`): select **`village_north_gate`**, keep target entry `default`, label `North Gate`;
     - **Room BGM** (`房间 BGM`): select custom and enter **`grove_rp:bgm/outer`**;
     - Click **Apply Room Config** (`应用房间配置`), verify `outer_hall.tscn` is the active scene, then click **+Add Return-to-Host Portal** (`+添加返回原地图出口`) to create `ReturnToHostPortal` targeting `base:village` / `default` (position it away from `Entries/default`, e.g. `(96, 232)`).
   - **Paint tiles & map the atlas**:
     - Confirm `Entries/default` sits at `(96, 144)`. Click **+Visual Tile Layer** (`+视觉瓦片层`, creates `GroundLayer`) and **+Collision Tile Layer** (`+碰撞瓦片层`, creates `WallsLayer`). Using Godot's TileMap brush in **cell coordinates**, paint `GroundLayer` with tile `(0, 0)` across `x = 2..23`, `y = 2..15`, and paint `WallsLayer` with tile `(1, 0)` along the top and bottom rows (`y = 2` and `y = 15`), leaving a clear corridor between spawn, portals and interactables.
     - Under **Tile Layers & Atlas Mapping** (`瓦片图层与图集映射（tile_layer_atlases）`), click **Refresh Layers** (`刷新图层`), select `GroundLayer`, enter **`grove_rp:tiles/grove_atlas`**, and click **Set Room Layer Mapping** (`设置房间图层映射`, confirm effective source shows room mapping / `房间映射`).
   - **Place NPC, one-time key chest & key-locked gate**:
     - Click **+NPC Interactable** (`+NPC交互`) to add `NpcInteractable` (e.g. `(160, 144)`). Select it, switch to **Content & Capabilities → Quick-Bind Selected Object** (`内容与能力 → 选中地图对象快捷关联`), pick `grove:keeper_talk`, and click **Apply to NPC `dialogue_id`** (`应用到 NPC dialogue_id`).
     - Click **+Chest Preset** (`+宝箱预设`) to add `PickupChest` (e.g. `(224, 144)`). Select it, use Quick-Bind to pick `grove:sanctum_key`, and click **Apply to Chest `pickup_item_id`** (`应用到宝箱 pickup_item_id`). **Then in the native Inspector**, set `quest_event_id = "grove:key_found"` (never use reserved prefixes such as `dialogue_ended:`) and set `extra_payload` fields `pickup_flag = "grove:opened_sanctum_chest"`, `pickup_text = "You found the Sanctum Key!"`, and `already_taken_text = "The chest is empty."`.
     - Click **+Conditional Gate Preset** (`+条件门预设`) to add `ConditionalGate` (e.g. `(320, 144)`). Configure its lock condition now and bind its target map once the inner sanctum is created.
     - **Change the flag gate to a key gate**: Select `ConditionalGate` and expand **Metadata → condition** in the Inspector (the preset defaults to checking a flag). Delete keys `flag` and `value`, change `type` to `"item_at_least"`, and add two keys: `item` (String) = `"grove:sanctum_key"` and `count` (int) = `1`. Change sibling metadata `locked_text` to `"The stone gate is sealed. You need the Sanctum Key."` and save `outer_hall.tscn`.
2. **Inner Sanctum `grove:inner_sanctum` (`res://packs/grove/rooms/inner_sanctum.tscn`)**:
   - Click **+New Room** (`+新建房间`): Room ID `grove:inner_sanctum`, Display Name `Inner Sanctum`, Path `res://packs/grove/rooms/inner_sanctum.tscn` (keep `Entries/default` at `(96, 144)`).
   - Click **+Portal** (`+普通出口`, move to `(48, 144)`). Select it, open Quick-Bind, pick target map `grove:outer_hall` and discovered entry `default`, and click **Apply to Map Portal** (`应用到地图出口`).
   - Click **+Encounter Zone** (`+遭遇区域`, move to `(224, 144)`). Select it, use Quick-Bind to choose **`grove:stone_sentinel`** and optional mode override **`duel`**, and click **Apply to Encounter Zone** (`应用到遭遇区域`). Verify metadata `clear_flag = "grove:cleared_stone_sentinel"` in the Inspector.
   - Save `inner_sanctum.tscn`. Reopen `outer_hall.tscn`, select `ConditionalGate`, use Quick-Bind to set target map `grove:inner_sanctum` and entry `default`, click **Apply to Map Portal** (`应用到地图出口`), and save `outer_hall.tscn`.
   - Touching `EncounterZone` launches `duel` combat; winning or sparing atomically commits EXP (`+15`), gold (`+10`), and `clear_flag = true` (disarming the zone) while `PlayerContentBridge` dispatches `encounter_victory:grove:stone_sentinel` or `encounter_spared:grove:stone_sentinel` to advance the quest to `cleared`. Fleeing, defeat or cancellation leaves both `clear_flag` and quest stage unchanged.

## Step 4: Prepare Assets, Export the Datapack & Build the Resource Pack

1. **Export Datapack `01_grove_pack.zip`**:
   - Switch to **Validate & Export** (`检查与导出`), click **Full Validate** (`完整检查`), and confirm the save checklist (expect 0 errors).
   - Select format **ZIP Pack** (`ZIP 包`), enter `<export_dir>/01_grove_pack.zip`, and click **Export Pack** (`导出内容包`).
2. **Prepare resource pack media**:
   - **Tile atlas PNG** (e.g. `res://packs/grove_rp/assets/grove_atlas.png`): RGBA8 PNG (or WebP/JPG) sized as a multiple of `tile_size` (`16 px`) covering all painted tile coordinates (for this walkthrough, `32×16 px` with a distinct color in the left `16×16` cell; max `4096×4096 px`, `<= 4 MiB`).
   - **BGM audio** (e.g. `res://packs/grove_rp/assets/outer_bgm.wav` and `village_alt.wav`): two audibly distinct WAV tracks (OGG and MP3 are also supported by the default loader; each `<= 4 MiB`).
3. **Create & export Resource Pack `02_grove_rp.zip`**:
   - Click **New** (`新建`) in the top bar: kind **Resource Pack** (`资源包 (resourcepack)`), ID `grove_rp`, Display Name `Starlight Grove Visuals & Audio`, Path `res://packs/grove_rp/pack.tres`.
   - Switch to **Static Assets** (`静态资源`) and add three mappings:
     1. Resource ID `grove_rp:tiles/grove_atlas` → `grove_atlas.png` → **Add / Update Resource Mapping** (`添加 / 更新资源映射`);
     2. Resource ID `grove_rp:bgm/outer` → `outer_bgm.wav` → **Add / Update Resource Mapping** (`添加 / 更新资源映射`);
     3. Target slot **`base:bgm/village`** → `village_alt.wav` → keep auto-add to `declared_overrides` checked → **Add / Update Resource Mapping** (`添加 / 更新资源映射`).
   - Switch to **Validate & Export** (`检查与导出`) and export as `ZIP 包` to `<export_dir>/02_grove_rp.zip`.

## Step 5: Install in the Official Sandbox & Verify End-to-End

Copy `01_grove_pack.zip` and `02_grove_rp.zip` into the sandbox's `user://packs` folder (or launch with `-- --packs-dir=<dir>`), start the sandbox, and verify every item below:

| Check | Expected outcome |
| --- | --- |
| **1. First-party BGM override** | Entering Mistlamp Village (`base:village`) plays `village_alt.wav` while `AudioService` keeps track ID `village`. |
| **2. Real NPC healing after damage** | Take damage in the cavern/combat (e.g. HP `24 → 12`), return to the village, walk through north gate `village_north_gate` into `grove:outer_hall`, and talk to the keeper—`sandbox_heal_party(amount=8)` actually restores HP (`12 → 20`) and advances the quest to `seeking_key`. |
| **3. Custom player-room atlas, collision & BGM** | `grove:outer_hall` renders `grove_atlas.png` on the floor, blocks movement along `WallsLayer`, and plays `outer_bgm.wav`. |
| **4. Key-locked gate block & unlock** | Touching `ConditionalGate` before opening the chest displays `locked_text` and keeps you in `grove:outer_hall`. Opening the chest grants 1 `grove:sanctum_key` (quest → `ready_trial`); interacting with the chest again displays `already_taken_text` without granting a second key. Touching `ConditionalGate` now transitions smoothly into `grove:inner_sanctum`. |
| **5. `duel` settlement & quest completion** | Touching `EncounterZone` starts minimal-duel combat. Defeating or sparing the Stone Sentinel commits EXP `+15`, gold `+10`, sets `grove:cleared_stone_sentinel`, advances the quest to `cleared`, returns to `grove:inner_sanctum`, and never retriggers the zone. |
| **6. Cross-process save/load & resource pack fallback** | Save manually, exit completely, relaunch and load—verify room, position, party HP, gold/EXP, key and quest stage `cleared` match. Then remove `02_grove_rp.zip` (keeping `01_grove_pack.zip`), relaunch and load: save loads cleanly, village BGM returns to native audio, the outer hall floor falls back to solid tiles, and collisions plus gameplay progress stay intact. |

> For export or runtime error codes, see [Workbench Guide Section 6: Capacity Quotas & Diagnostic Error Reference](workbench-guide.md#quotas-and-diagnostics).
