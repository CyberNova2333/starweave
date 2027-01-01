# 从房间进入战斗，再回到原地

把下面的脚本挂到一个空场景，运行一次就能看到四场遭遇的结果。玩家先在俯视村庄、再在横版洞穴各打两场。每张地图都用一次默认弹幕战斗和一次最小对决。每场获胜得到 3 枚金币，回到出发时的房间和坐标。

## 在空工程里试跑

1. 按[快速开始](getting-started.md)将 `addons/starweave/` 复制到 Godot 4.8 Standard 工程的 `res://addons/starweave/` 并等待导入完成（仅运行本示例无须启用编辑器插件）。
2. 新建一个根节点为 `Node2D` 的场景，保存为 `main.tscn`。给根节点挂上 `main.gd`，用下方完整脚本替换模板。
3. 按 F6 运行当前场景。脚本会自动出招，结果显示在窗口和编辑器的「输出」面板。敌人只需一击就能击败，因此这一轮不会进入躲避阶段。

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
		report.text += "运行中止，%s" % error_string(err)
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

	var hero := CharacterRecord.create("hero", "旅人", 20, 20)
	hero.stats["atk"] = 10
	var err := world.upsert_character(hero)
	if err != OK:
		return err
	err = world.set_party_order(PackedStringArray(["hero"]))
	if err != OK:
		return err

	# 每组的第一个实现是默认项。其余实现按名字选用。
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
		push_error("回到房间失败，%s" % error_string(code))
	)
	battle.battle_settlement_failed.connect(func(_result: BattleResult, code: Error) -> void:
		push_error("结算失败，%s" % error_string(code))
	)

	# 两张地图复用一个空白场景。每次进入地图会得到新的房间实例。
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
			var rule := "对决" if mode == &"duel" else "弹幕"
			var line := "%s · %s · 返回 %s · 金币 %d" % [map_id, rule, player.position, gold]
			report.text += line + "\n"
			print(line)
	return OK
```

预期最后一行是 `cave · 对决 · 返回 (96.0, 48.0) · 金币 12`。前面三行的金币依次为 3、6、9。命令行也能复验，在工程目录执行以下两条命令即可。

```bash
godot --headless --import --path .
godot --headless --path . --quit-after 10 res://main.tscn
```

## 换成自己制作的房间和遭遇

- **房间**。把打包空白场景的部分换成编辑器制作的 `PackedScene`，分别传给 `register_map`。根节点下放名为 `Player` 的 `CharacterBody2D`，为角色和地面添加碰撞形状。要指定出生点，可以在 `Entries` 下放置名为 `gate` 的 `Marker2D`，再调用 `await maps.enter_map("village", "gate")`。
- **遭遇**。用进入第一张地图的调用替换自动巡游。剧情中可以调用 `maps.emit_encounter(...)`，碰撞区按下文延迟触发。返回 `OK` 表示已发出通知。游戏在 `_on_encounter` 中根据遭遇 ID 选择敌人、奖励和曲目，并检查 `flow.start_encounter` 的返回值。留空队伍与背包时，[战斗节点](../../addons/starweave/engine/modules/combat/public/battle_runner.gd)会从共享的世界状态取得快照。
- **玩家操作**。删去示例中的自动出招和轮询，使用[统一输入与虚拟控件](services-and-adapters.md)驱动战斗；如需开箱即用的原生战斗表现，可按需挂载 `res://addons/starweave/ui/public/default_battle_overlay.tscn`（`DefaultBattleOverlay`）。鼠标或触控界面需要在主菜单阶段直接选中 `FIGHT`/`ACT`/`ITEM`/`MERCY` 并可选展开子菜单时，可调用 `BulletTurnBattleSession.select_command(command, open_submenu)`（仅切换菜单状态，不消耗回合或触发结算）；若界面直接调用会话提交动作，可以用 `poll_completion()` 立即处理已产生的结果，它返回的布尔值表示是否处理了结束流程，结算成败看下表中的信号。
- **音乐和相机**。把同一个 `AudioService` 传给两个运行节点的 `configure`，在请求中同时填写 `bgm_id` 和 `bgm_stream`。战斗会自行释放音乐快照，剧情已切歌时保留新曲目。把绑定了 `Camera2D` 的 `CameraService` 交给探索节点，返回时它会重新跟随角色。

### 用碰撞区触发一次遭遇

在房间根节点下放一个名为 `EncounterZone` 的 `Area2D`，添加碰撞形状，让它的碰撞遮罩能检测到角色。在主场景的 `_setup()` 中、进入首张地图前，连接 `maps.map_entered.connect(_arm_zone)`，再把下面的方法加到同一个脚本。

挂起房间会停用碰撞体。Godot 处理物理碰撞时禁止同步停用碰撞体，所以这里用 `CONNECT_DEFERRED` 等物理回调结束，再核对当前房间和角色。示例每个房间实例只触发一次，开战失败也保留这个限制，避免原地反复触发。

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
			push_error("触发遭遇失败，%s" % error_string(err))
	, CONNECT_DEFERRED)
```

## 战后该由谁接手

把[流程协调器](../../addons/starweave/engine/modules/gameplay_flow/public/gameplay_flow_coordinator.gd)、[探索节点](../../addons/starweave/engine/modules/exploration/public/exploration_runner.gd)和战斗节点放在常驻主场景中，房间与战斗场地使用各自独立的容器。先调用一次 `flow.configure(maps, battle)`，再连接游戏自己的战斗结果监听器。这样游戏收到结果时，协调器已完成本次返回或交接。

| 发生的事 | 游戏需要做什么 |
| --- | --- |
| 挂起或开战失败 | 检查 `start_encounter` 返回的原始错误。挂起失败不会开战，开战失败会尝试恢复原房间。重复启动返回 `ERR_BUSY`，请求不会排队 |
| `battle_finished(result)` 给出胜利、饶恕或逃跑 | 协调器自动尝试返回。直接读取结算后的队伍和背包，避免再次发奖 |
| `battle_finished(result)` 给出 `BattleResult.Outcome.DEFEATED` | 房间保持挂起。游戏决定复活后调用 `maps.resume_suspended_map()`，或先调用 `maps.clear_active_map()` 再转场回安全点；若选择读档，应先调用 `save_repository.load_slot()`，确认成功后再调用 `maps.clear_active_map()` 退役旧房并 `maps.enter_from_saved_location()`（防止读档失败提前丢弃挂起房间或旧房保存钩子污染刚读取的状态）。平时在探索空闲态手动存档前，请先调用 `maps.sync_active_location()` 采集玩家当前真实位置与房间状态写入 `WorldState`，再调用 `save_repository.save_slot()`。各步骤均须检查返回值 |
| 战斗取消或 `battle_settlement_failed(result, error)` | 协调器尝试恢复原房间，本场变化未提交。主动中断调用 `flow.cancel_encounter()`，它只取消本次接管的战斗 |
| `flow.map_resume_failed(error)` | 另行处理返回失败，检查当前房间并决定重试恢复或进入安全点。已提交的战果仍然有效。协调器不会替游戏重载房间或恢复后来挂起的房间 |

协调期间让同一场遭遇通过同一个协调器启动和取消。游戏仍可单独使用两个运行节点。切后台时由生命周期服务清掉按键，游戏决定是否暂停场景树。回到前台时继续原会话，无须重新发起遭遇。

如果发奖回调主动把战斗节点移出场景树，已提交的奖励仍然有效，但战斗节点会跳过结束通知。此时由游戏接管仍然挂起的房间。需要自动返回时，请把切场操作放到战斗结束通知之后。
