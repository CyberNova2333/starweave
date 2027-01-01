# From Room to Battle and Back

Attach the script below to an empty scene and run it once to see four consecutive encounters execute automatically. The player fights twice in a top-down village and twice in a side-scrolling cave—once using default bullet-turn combat and once using the minimal duel mode in each map. Each victory awards 3 gold and returns the player to the exact room and coordinates where the fight began.

## Try It in a Blank Project

1. Follow [Quick Start](getting-started.md) to copy `addons/starweave/` into `res://addons/starweave/` in a Godot 4.8 Standard project and wait for import to finish (you do not need to enable the editor plugin to run this example).
2. Create a new scene with a `Node2D` root, save it as `main.tscn`, attach `main.gd`, and replace the template with the complete script below.
3. Press **F6** to run the scene. The script submits actions automatically and prints results both on screen and in the **Output** panel. Each enemy dies in one hit, so this run does not enter the bullet-dodge phase.

```gdscript
extends Node2D

var world := WorldState.new()
var maps := ExplorationRunner.new()
var battle := BattleRunner.new()
var flow := GameplayFlowCoordinator.new()
var report := Label.new()
var start_error := OK

func _ready() -> void:
	add_child(report)
	var err := _setup()
	if err == OK:
		err = await _tour()
	if err != OK:
		report.text += "Aborted: %s" % error_string(err)
		push_error(report.text)

func _setup() -> Error:
	var host := EngineHost.new()
	var rooms := Node2D.new()
	var arenas := Node2D.new()
	var focus := FocusStackService.new()
	var life := AppLifecycleService.new()
	var controls := InputActionService.new()
	for node in [host, rooms, arenas, focus, life, controls, maps, battle, flow]:
		add_child(node)
	controls.bind_services(focus, life)

	var hero := CharacterRecord.create("hero", "Traveler", 20, 20)
	hero.stats["atk"] = 10
	var err := world.upsert_character(hero)
	if err != OK:
		return err
	err = world.set_party_order(PackedStringArray(["hero"]))
	if err != OK:
		return err

	# The first implementation in each set is the default; additional modes are selected by ID.
	var walks := ImplementationSet.new(TopDownExplorationMode.new())
	var fights := ImplementationSet.new(BulletTurnBattleSession.new())
	err = walks.add(&"side", SideScrollExplorationMode.new())
	if err != OK:
		return err
	err = fights.add(&"duel", MinimalDuelBattleSession.new())
	if err != OK:
		return err
	err = host.start([walks, fights])
	if err != OK:
		return err
	err = maps.configure(rooms, world, controls, focus, life)
	if err != OK:
		return err
	err = battle.configure(arenas, world, controls, focus, life)
	if err != OK:
		return err
	err = maps.bind_mode_set(walks)
	if err != OK:
		return err
	err = battle.bind_battle_mode_set(fights)
	if err != OK:
		return err
	err = flow.configure(maps, battle)
	if err != OK:
		return err
	maps.encounter_requested.connect(_on_encounter)
	flow.map_resume_failed.connect(func(code: Error) -> void:
		push_error("Failed to resume room: %s" % error_string(code))
	)
	battle.battle_settlement_failed.connect(func(_result: BattleResult, code: Error) -> void:
		push_error("Battle settlement failed: %s" % error_string(code))
	)

	# Both maps reuse one minimal packed scene; entering a map creates a fresh room instance.
	var room := Node2D.new()
	var actor := CharacterBody2D.new()
	actor.name = "Player"
	room.add_child(actor)
	actor.owner = room
	var scene := PackedScene.new()
	err = scene.pack(room)
	room.free()
	if err != OK:
		return err
	err = maps.register_map("village", scene)
	if err != OK:
		return err
	return maps.register_map("cave", scene, &"side")

func _on_encounter(trigger: EncounterTrigger) -> void:
	var enemy := {"id": "scout", "max_hp": 4, "gold_reward": 3}
	var request := BattleRequest.create(trigger.encounter_id, [enemy], trigger.battle_mode_id)
	start_error = flow.start_encounter(request)

func _tour() -> Error:
	for map_id: String in ["village", "cave"]:
		var err := await maps.enter_map(map_id)
		if err != OK:
			return err
		var room := maps.get_active_room()
		var player := room.get_node("Player") as CharacterBody2D
		player.position = Vector2(96, 48)
		for mode: StringName in [&"", &"duel"]:
			var before := world.get_item_count("currency:gold")
			err = maps.emit_encounter(EncounterTrigger.create("trail", mode))
			if err != OK:
				return err
			if start_error != OK:
				return start_error
			var session := battle.get_active_session()
			if session is MinimalDuelBattleSession:
				err = session.submit_duel_action(&"strike")
			elif session is BulletTurnBattleSession:
				err = session.submit_player_action(BulletTurnBattleSession.Command.FIGHT)
			else:
				return ERR_UNAVAILABLE
			if err != OK:
				return err
			if not battle.poll_completion() or maps.is_suspended() or maps.get_active_room() != room:
				return FAILED
			var gold := world.get_item_count("currency:gold")
			if player.position != Vector2(96, 48) or gold != before + 3:
				return ERR_INVALID_DATA
			var rule := "duel" if mode == &"duel" else "bullet"
			var line := "%s · %s · returned %s · gold %d" % [map_id, rule, player.position, gold]
			report.text += line + "\n"
			print(line)
	return OK
```

The final line reads `cave · duel · returned (96.0, 48.0) · gold 12`, with gold totals `3`, `6`, `9`, and `12` across the four fights. You can also verify it from the command line inside your project directory:

```bash
godot --headless --import --path .
godot --headless --path . --quit-after 10 res://main.tscn
```

## Replacing with Your Own Rooms & Encounters

- **Rooms**: Replace the in-memory `PackedScene` with scenes built in the Godot editor and pass them to `register_map()`. Place a `CharacterBody2D` named `Player` under the room root with collision shapes for the player and floor. To spawn at a named entry, place a `Marker2D` (e.g. `gate`) under an `Entries` node and call `await maps.enter_map("village", "gate")`.
- **Encounters**: Replace `_tour()` with entering your starting map. Story events can call `maps.emit_encounter(...)`, while trigger zones should fire deferred as shown below. Returning `OK` confirms the request was emitted. Inside `_on_encounter`, select enemies, rewards and BGM for the encounter ID and check `flow.start_encounter()`'s return code. When party and inventory are left empty on `BattleRequest`, [`BattleRunner`](../../../addons/starweave/engine/modules/combat/public/battle_runner.gd) snapshots them from the shared `WorldState`.
- **Player input**: Remove the automated action calls and polling to let [unified input and virtual controls](services-and-adapters.md) drive combat. For ready-to-use combat visuals, optionally mount `res://addons/starweave/ui/public/default_battle_overlay.tscn` (`DefaultBattleOverlay`). When a mouse or touch UI directly picks `FIGHT`/`ACT`/`ITEM`/`MERCY` in the main menu phase (optionally opening its submenu), call `BulletTurnBattleSession.select_command(command, open_submenu)`—this updates menu state without consuming a turn or triggering settlement. If a UI submits a session action directly, call `poll_completion()` to process an immediate outcome; its boolean return tells you whether completion ran, while settlement success/failure is reported via the signals below.
- **Audio & camera**: Pass the same `AudioService` into both runners' `configure()` calls and populate both `bgm_id` and `bgm_stream` on the request. `BattleRunner` releases its own BGM snapshot automatically and preserves any track switched mid-fight by story logic. Pass a `CameraService` bound to your `Camera2D` into `ExplorationRunner` so returning to the room restores camera follow.

### Triggering an Encounter Once from an `Area2D`

Place an `Area2D` named `EncounterZone` with a collision shape under your room root and configure its collision mask to detect the player. Connect `maps.map_entered.connect(_arm_zone)` in `_setup()` before entering the first map, then add this method:

Suspending a room disables collision shapes, and Godot forbids disabling physics colliders synchronously inside a physics callback. Connecting with `CONNECT_DEFERRED` waits for the physics callback to finish, then re-verifies the active room and player. This snippet triggers once per room instance and keeps the zone disarmed even if starting combat fails, preventing repeat triggers in place.

```gdscript
func _arm_zone(_id: String, _mode: StringName, room: Node) -> void:
	var zone := room.get_node_or_null("EncounterZone") as Area2D
	if zone == null:
		return
	zone.body_entered.connect(func(body: Variant) -> void:
		if not is_instance_valid(room) or not is_instance_valid(zone) or not is_instance_valid(body):
			return
		if maps.get_active_room() != room or maps.is_suspended() or not zone.monitoring:
			return
		if body != room.get_node_or_null("Player"):
			return
		zone.monitoring = false
		var err := maps.emit_encounter(EncounterTrigger.create("trail"))
		if err == OK:
			err = start_error
		if err != OK:
			push_error("Failed to start encounter: %s" % error_string(err))
	, CONNECT_DEFERRED)
```

## Who Handles Post-Battle Outcomes

Keep [`GameplayFlowCoordinator`](../../../addons/starweave/engine/modules/gameplay_flow/public/gameplay_flow_coordinator.gd), [`ExplorationRunner`](../../../addons/starweave/engine/modules/exploration/public/exploration_runner.gd), and `BattleRunner` in your persistent main scene with separate containers for rooms and battles. Call `flow.configure(maps, battle)` **before** connecting your game's own `battle_finished` listeners so the coordinator has already finished resuming or handing off the room by the time your listener runs.

| Situation | What your game should do |
| --- | --- |
| Suspend or battle start fails | Check the `Error` returned by `start_encounter()`. Suspend failure never opens combat; battle start failure attempts to resume the room. Re-entrant calls return `ERR_BUSY` without queuing |
| `battle_finished(result)` with `VICTORY`, `SPARED` or `FLED` | Coordinator automatically attempts to resume the suspended room. Read the settled party and inventory from `WorldState` without awarding rewards a second time |
| `battle_finished(result)` with `BattleResult.Outcome.DEFEATED` | The room stays suspended. Your game decides whether to revive and call `maps.resume_suspended_map()`, call `maps.clear_active_map()` then enter a safe room, or reload a save. When reloading, always call `save_repository.load_slot()` first; **only after it succeeds**, call `maps.clear_active_map()` and then `maps.enter_from_saved_location()` (preventing failed loads from discarding the suspended room or old room save hooks from overwriting loaded state). Before manual saving during idle exploration, call `maps.sync_active_location()` so `WorldState` holds the exact coordinates and room state prior to `save_repository.save_slot()`. Check return codes at every step |
| Battle cancelled or `battle_settlement_failed(result, error)` | Coordinator attempts to resume the original room with zero permanent writes committed. Call `flow.cancel_encounter()` to abort only the encounter currently managed by the coordinator |
| `flow.map_resume_failed(error)` | Handle resume failure explicitly—inspect the active room and retry resume or move to a safe spawn. Committed battle rewards remain valid; the coordinator will not reload rooms or resume a different suspended room on your behalf |

Start and cancel any given encounter through the same coordinator; both runners also remain usable independently. When the app goes to the background, `AppLifecycleService` clears pressed inputs while your game decides whether to pause the `SceneTree`; returning to the foreground resumes the active session without restarting the fight.

If a reward callback removes `BattleRunner` from the scene tree during settlement, committed rewards remain intact, but `BattleRunner` skips emitting `battle_finished`, leaving the suspended room to your game. If you want automatic room return, perform scene transitions **after** `battle_finished`.
