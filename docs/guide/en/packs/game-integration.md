# For Game Authors: Capability Opening & Standard Integration

As the game author, you retain full ownership of the persistent main scene, boot sequence, transitions, pause flow, UI, defeat handling, save/load timing, and all first-party story logic. First-party maps, characters, dialogues, quests and assets stay native Godot `.tscn` / `.tres` files—never packaged through the player-pack pipeline.

## 1. Declaring Open Capabilities, Overrides, Resource Slots & Portal Anchors

```gdscript
static func build_capability_manifest() -> PackCapabilityManifest:
	var m := PackCapabilityManifest.new()
	# "" lets players leave mode/strategy blank to inherit the game's current default; named modes must be opened explicitly
	m.allowed_exploration_modes = PackedStringArray(["", "side"])
	m.allowed_battle_modes = PackedStringArray(["", "duel"])
	# The 5 built-in actions are open by default; custom game actions must be registered on RuntimeBootConfig and listed here
	m.allowed_action_names = PackedStringArray([
		"set_flag", "clear_flag", "add_item", "remove_item", "set_room_value",
		"sandbox_heal_party",
	])
	# Only explicitly listed targets may be overridden ("<category>/<id>" for data, "<ns>:<id>" for presentation resources)
	m.open_override_targets = PackedStringArray(["items/base:herb"])
	m.open_resource_targets = PackedStringArray([
		"base:textures/sandbox_spritesheet",
		"base:bgm/village",
		"base:bgm/cavern",
		"base:bgm/battle",
	])
	# Exclusive portal anchor: deterministically claimed by the last valid player pack in load order
	m.add_portal_anchor(
		"village_north_gate",
		"base:village",
		Vector2(320.0, 88.0),
		Vector2(48.0, 24.0),
		"default",
		"North Gate Expansion"
	)
	return m
```

<a id="creator-snapshot"></a>

## 2. Exporting & Publishing a Creator Capability Snapshot

Once your game (or a helper script) has a populated `ActionCatalog`, export a read-only JSON snapshot so pack creators can run offline editor/CLI pre-checks (at runtime, your game's live `PackCapabilityManifest` remains the sole authority):

```gdscript
var defaults := PackCapabilityManifest.defaults_from_boot_config(cfg)
var snapshot_dict := manifest.export_creator_snapshot("0.1.0", runtime.action_catalog, defaults)
# Save JSON.stringify(snapshot_dict, "\t") so creators can import it in the workbench or pass --snapshot
```

## 3. Standard Boot Wiring, Gameplay Bridge, Presentation & Recovery Prompts

The excerpt below highlights the core integration steps (omitting failed-instance teardown, safe-mode UI and stage-3 transition fallback; see the full production reference in [`samples/sandbox/main.gd`](../../../../samples/sandbox/main.gd)). Check every return value and route failures cleanly into pack-config, player-pack, or first-party categories:

```gdscript
var pack_rooms := PackRoomRuntime.new()
var content_bridge := PlayerContentBridge.new()
var presentation := PackPresentationHelper.new()

func _boot_game(compiled: AuthoringCompileResult, manifest: PackCapabilityManifest) -> bool:
	# 1. Resolve player pack folder & optional pack_order.json (completely independent of save_dir)
	var resolve_res := PackPathResolver.resolve_launch_packs(
		pack_paths_override,
		packs_dir_override,
		OS.get_cmdline_user_args(),
		disable_player_packs
	)
	if not bool(resolve_res["ok"]):
		show_boot_error("pack_config", resolve_res["diagnostics"], true)
		return false
	var pack_paths: PackedStringArray = resolve_res["pack_paths"]

	# 2. Build RuntimeBootConfig and boot GameRuntime
	var cfg := RuntimeBootConfig.new()
	cfg.base_definitions = compiled.get_base_definitions_copy()
	cfg.base_resources = PackPresentationHelper.build_base_resource_slots(manifest.open_resource_targets)
	cfg.custom_actions = [build_heal_party_action_entry()]
	cfg.exploration_mode_set = build_exploration_modes()
	cfg.battle_mode_set = build_battle_modes()
	if not pack_paths.is_empty():
		cfg.pack_paths = pack_paths
		cfg.open_override_targets = manifest.open_override_targets
		cfg.open_resource_targets = manifest.open_resource_targets

	if runtime.boot(cfg) != OK:
		show_boot_error_from_runtime(runtime.get_boot_diagnostics(), pack_paths)
		return false

	# 3. Register first-party maps first, then run authoritative player-pack validation & registration
	if AuthoringRuntimeHelper.register_compiled_maps(runtime.exploration, compiled) != OK:
		return false
	if not pack_paths.is_empty():
		var setup := pack_rooms.setup_from_runtime(runtime, manifest, cfg)
		if not bool(setup["ok"]):
			# Separate first-party manifest misconfiguration (no pack_id -> first_party, no safe-mode button) from player pack errors
			var diags: Array[Dictionary] = setup["diagnostics"]
			var is_manifest_cfg_err := are_all_manifest_config_errors(diags)
			show_boot_error("first_party" if is_manifest_cfg_err else "player_packs", diags, not is_manifest_cfg_err)
			return false

	# 4. Attach presentation overrides (sharing pack_rooms.get_decode_context()) and PlayerContentBridge before entering any map
	var shared_ctx := pack_rooms.get_decode_context()
	if presentation.attach_room_bgm_overrides(
		runtime.rooms_container,
		runtime.content_registry,
		{&"village": "base:bgm/village", &"cavern": "base:bgm/cavern"},
		shared_ctx
	) != OK:
		return false
	if content_bridge.bind_runtime(runtime, shared_ctx, {&"battle": "base:bgm/battle"}) != OK:
		return false

	# 5. Connect runtime signals: the game main scene still owns routing, transitions, encounters and UI
	_connect_gameplay_signals(compiled)
	return true
```

## 4. Required Signal & Interaction Delegation Chain

`PlayerContentBridge.bind_runtime()` and `bind_room()` automatically dispatch standard quest events (`dialogue_ended:*`, `encounter_victory:*`, `encounter_spared:*`, `encounter_resolved:*`) and bind conditional gates and encounter zones, but they do **not** hijack your main scene's interaction or transition handlers. Wire the complete chain (`interaction_requested` → ownership/main-story check → `content_bridge.handle_interaction()` → `content_bridge.message_requested` → game UI):

> **Dialogue UI prerequisite**: The snippet assumes your game has already mounted a dialogue UI (either the optional `DefaultDialogueBox` or a custom UI). `PlayerContentBridge` triggers player dialogues and dispatches quest events, while displaying lines and advancing choices remain the dialogue UI's job. See [Quick Start Section 4.4](../getting-started.md#default-ui) and [Optional Default UI](../default-ui-and-input.md).

```gdscript
func _connect_gameplay_signals(compiled: AuthoringCompileResult) -> void:
	# 1) On map entry, mount host portal anchors, bind player room triggers, and apply open texture overrides to first-party rooms
	runtime.exploration.map_entered.connect(func(map_id: String, _mode_id: StringName, room: Node) -> void:
		pack_rooms.mount_host_anchor_portals(map_id, room, runtime.exploration)
		if content_bridge.bind_room(map_id, room) != OK:
			AuthoringRuntimeHelper.bind_room_triggers(room, runtime.exploration)
		if is_active_room_first_party():
			PackPresentationHelper.apply_room_texture_overrides(
				room,
				runtime.content_registry,
				[{"resource_id": "base:textures/sandbox_spritesheet", "match_texture": NATIVE_SPRITESHEET}],
				pack_rooms.get_decode_context()
			)
			refresh_first_party_room_visuals(room)
	)

	# 2) Route interactions: first-party rooms run game logic; player rooms guard protected story entries and delegate the rest
	runtime.exploration.interaction_requested.connect(func(interactable_id: String, payload: Dictionary) -> void:
		if is_active_room_first_party():
			handle_first_party_interaction(interactable_id, payload)
			return
		var dlg_id := String(payload.get("dialogue_id", "")).strip_edges() if payload.get("dialogue_id", "") is String else ""
		if not dlg_id.is_empty() and is_protected_first_party_dialogue(dlg_id):
			show_toast("Main-story dialogue (%s) is restricted to first-party maps." % dlg_id)
			return
		# Delegate one-time pickups, dialogues, encounter forwards, condition hints and inspect text to PlayerContentBridge
		content_bridge.handle_interaction(interactable_id, payload)
	)

	# 3) Present PlayerContentBridge messages in game UI (conditional gates with locked_text already emit message_requested)
	content_bridge.message_requested.connect(func(text: String, _kind: StringName) -> void:
		if not text.is_empty():
			show_toast(text)
	)
	content_bridge.portal_locked.connect(func(_portal_name: String, locked_text: String) -> void:
		if locked_text.is_empty():
			show_toast("This passage is currently locked.")
	)

	# 4) Map exits remain owned by the main scene (ordinary portals, host anchors and passed conditional gates all arrive here)
	runtime.exploration.map_exit_requested.connect(func(req: MapExitRequest) -> void:
		handle_map_exit(req) # Validate any first-party locks and call runtime.exploration.enter_map(...)
	)

	# 5) Encounters: guard protected first-party bosses in player rooms; build BattleRequest via content_bridge for everything else
	runtime.exploration.encounter_requested.connect(func(trigger: EncounterTrigger) -> void:
		if not is_active_room_first_party() and is_protected_first_party_encounter(trigger.encounter_id):
			show_toast("Main-story encounter (%s) is restricted to first-party maps." % trigger.encounter_id)
			return
		var req := content_bridge.build_battle_request(trigger, compiled.bgm_streams)
		if req != null:
			runtime.gameplay_flow.start_encounter(req)
	)
```

## 5. Main-Story Isolation, Dynamic Texture Bounds & Read-Only Safe Mode

- **Determine room ownership from `ContentRegistry`**: Always check `runtime.content_registry.get_entry_owner("rooms", active_map_id)` (`""` or `"base"` means first-party; any other value is a player pack ID). Never guess from a map ID prefix because a game may allow overriding a first-party map ID.
- **Separate reusable first-party entries from protected main-story entries**: Avoid blanket bans on all `"base"` entries. Let players reuse ordinary items/encounters (such as `base:herb` or `base:cavern_bat`), while guarding story-critical triggers (such as `base:guide_talk` or `base:cavern_warden`) via a short protected list combined with `get_entry_owner(...) == "base"` and clear user feedback.
- **Dynamic sprite region bounds**: For first-party objects that swap `region_rect` at runtime (such as the sandbox mist lamp swapping between `48,240` and `64,240`, or the supply chest swapping between `128,96` and `144,96`), verify in the room script that the active texture covers all known state rectangles (see [`samples/sandbox/rooms/village_room.gd`](../../../../samples/sandbox/rooms/village_room.gd)). Keep compatible override textures, fall back safely to the native sheet when undersized, and never overwrite an applied override unconditionally on visual refresh.
- **Save recovery messages & read-only safe mode**:
  - When `save_repository.load_slot(...)` fails, call `PackRoomRuntime.format_save_recovery_message(slot_id, res, runtime.content_registry)` to display exact missing packs and required order.
  - When offering first-party read-only safe mode, block disk writes at the centralized save entry point (not merely by hiding one menu button), and completely disconnect and free any failed `GameRuntime` before instantiating a clean one.

> Next: see the creator tooling reference in [Native Workbench Guide](workbench-guide.md), or return to [Player Content Packs Overview](../player-packs.md).
