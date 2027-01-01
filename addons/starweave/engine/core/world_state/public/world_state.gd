# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name WorldState
extends RefCounted
## 单槽位权威领域状态容器（角色、队伍列表、背包、剧情旗标、房间持久变化、位置与自定义扩展段）。
## 读写统一维护全容器节点预算 MAX_TOTAL_JSON_NODES，确保可写入内存必可存盘、可存盘必可读回；
## 事务提交先算净差异快照再替换容器最后发射信号，彻底杜绝别名串扰与重复信号。

const MAX_ITEM_STACK := 999999999
const MAX_TOTAL_JSON_NODES := 24576

signal flag_changed(flag_id: String, value: Variant)
signal inventory_changed(item_id: String, new_count: int)
signal party_changed()
signal room_state_changed(room_id: String, key: String, value: Variant)
signal location_changed(map_id: String, entry_id: String)
signal custom_section_changed(section_id: String)

var _characters: Dictionary = {}
var _party_order: PackedStringArray = PackedStringArray()
var _inventory: Dictionary = {}
var _flags: Dictionary = {}
var _room_states: Dictionary = {}
var _location: LocationRecord = LocationRecord.new()
var _custom_sections: Dictionary = {}
var _total_nodes: int = 4 # 初始 location（map_id + entry_id + placement dict + location dict）


func get_total_json_nodes() -> int:
	return _total_nodes


func upsert_character(record: CharacterRecord) -> Error:
	if record == null or not record.is_valid():
		return ERR_INVALID_PARAMETER
	var cloned := record.clone()
	var old_cost := (_characters[cloned.id] as CharacterRecord).estimate_json_nodes() if _characters.has(cloned.id) else 0
	var new_cost := cloned.estimate_json_nodes()
	if _total_nodes + (new_cost - old_cost) > MAX_TOTAL_JSON_NODES:
		return ERR_OUT_OF_MEMORY
	_characters[cloned.id] = cloned
	_total_nodes += (new_cost - old_cost)
	party_changed.emit()
	return OK


func has_character(character_id: String) -> bool:
	return _characters.has(character_id)


func get_character(character_id: String) -> CharacterRecord:
	if not _characters.has(character_id):
		return null
	return (_characters[character_id] as CharacterRecord).clone()


func remove_character(character_id: String) -> Error:
	if not _characters.has(character_id):
		return ERR_DOES_NOT_EXIST
	var old_cost := (_characters[character_id] as CharacterRecord).estimate_json_nodes()
	_characters.erase(character_id)
	var old_party_len := _party_order.size()
	var remaining: Array[String] = []
	for pid in _party_order:
		if pid != character_id:
			remaining.append(pid)
	_party_order = PackedStringArray(remaining)
	_total_nodes = maxi(0, _total_nodes - old_cost - (old_party_len - _party_order.size()))
	party_changed.emit()
	return OK


func set_party_order(member_ids: PackedStringArray) -> Error:
	var seen: Dictionary = {}
	for pid in member_ids:
		if pid.is_empty() or not _characters.has(pid) or seen.has(pid):
			return ERR_INVALID_PARAMETER
		seen[pid] = true
	var delta := member_ids.size() - _party_order.size()
	if _total_nodes + delta > MAX_TOTAL_JSON_NODES:
		return ERR_OUT_OF_MEMORY
	_party_order = member_ids.duplicate()
	_total_nodes += delta
	party_changed.emit()
	return OK


func get_party_ids() -> PackedStringArray:
	return _party_order.duplicate()


func is_in_party(character_id: String) -> bool:
	for pid in _party_order:
		if pid == character_id:
			return true
	return false


func get_party_members() -> Array[CharacterRecord]:
	var members: Array[CharacterRecord] = []
	for pid in _party_order:
		if _characters.has(pid):
			members.append((_characters[pid] as CharacterRecord).clone())
	return members


func add_item(item_id: String, amount: int = 1) -> Error:
	if not _is_valid_key(item_id) or amount <= 0:
		return ERR_INVALID_PARAMETER
	var existed := _inventory.has(item_id)
	var current := int(_inventory.get(item_id, 0))
	if current > MAX_ITEM_STACK - amount:
		return ERR_PARAMETER_RANGE_ERROR
	if not existed and _total_nodes + 1 > MAX_TOTAL_JSON_NODES:
		return ERR_OUT_OF_MEMORY
	var next_count := current + amount
	_inventory[item_id] = next_count
	if not existed:
		_total_nodes += 1
	inventory_changed.emit(item_id, next_count)
	return OK


func remove_item(item_id: String, amount: int = 1) -> Error:
	if not _is_valid_key(item_id) or amount <= 0:
		return ERR_INVALID_PARAMETER
	var current := int(_inventory.get(item_id, 0))
	if current < amount:
		return ERR_DOES_NOT_EXIST
	var next_count := current - amount
	if next_count == 0:
		_inventory.erase(item_id)
		_total_nodes = maxi(0, _total_nodes - 1)
	else:
		_inventory[item_id] = next_count
	inventory_changed.emit(item_id, next_count)
	return OK


func get_item_count(item_id: String) -> int:
	return int(_inventory.get(item_id, 0))


func get_inventory_snapshot() -> Dictionary:
	return _inventory.duplicate(true)


func set_flag(flag_id: String, value: Variant) -> Error:
	if not _is_valid_key(flag_id):
		return ERR_INVALID_PARAMETER
	var san := LocationRecord.sanitize_json_value(value, 0)
	if not bool(san.get("ok", false)):
		return ERR_INVALID_DATA
	var clean_val: Variant = san["value"]
	var old_cost := LocationRecord.count_json_nodes(_flags[flag_id]) if _flags.has(flag_id) else 0
	var new_cost := LocationRecord.count_json_nodes(clean_val)
	if _total_nodes + (new_cost - old_cost) > MAX_TOTAL_JSON_NODES:
		return ERR_OUT_OF_MEMORY
	_flags[flag_id] = clean_val
	_total_nodes += (new_cost - old_cost)
	flag_changed.emit(flag_id, LocationRecord.deep_clone_json_value(_flags[flag_id]))
	return OK


func clear_flag(flag_id: String) -> bool:
	if not _flags.has(flag_id):
		return false
	var old_cost := LocationRecord.count_json_nodes(_flags[flag_id])
	_flags.erase(flag_id)
	_total_nodes = maxi(0, _total_nodes - old_cost)
	flag_changed.emit(flag_id, null)
	return true


func has_flag(flag_id: String) -> bool:
	return _flags.has(flag_id)


func get_flag(flag_id: String, default_value: Variant = null) -> Variant:
	if not _flags.has(flag_id):
		return default_value
	return LocationRecord.deep_clone_json_value(_flags[flag_id])


func get_flags_snapshot() -> Dictionary:
	return LocationRecord.deep_clone_json_value(_flags)


func set_room_value(room_id: String, key: String, value: Variant) -> Error:
	if not _is_valid_key(room_id) or not _is_valid_key(key):
		return ERR_INVALID_PARAMETER
	var san := LocationRecord.sanitize_json_value(value, 0)
	if not bool(san.get("ok", false)):
		return ERR_INVALID_DATA
	var clean_val: Variant = san["value"]
	var is_new_room := not _room_states.has(room_id)
	var old_cost := 0
	if not is_new_room:
		var existing_map: Dictionary = _room_states[room_id]
		if existing_map.has(key):
			old_cost = LocationRecord.count_json_nodes(existing_map[key])
	var new_cost := LocationRecord.count_json_nodes(clean_val) + (1 if is_new_room else 0)
	if _total_nodes + (new_cost - old_cost) > MAX_TOTAL_JSON_NODES:
		return ERR_OUT_OF_MEMORY
	if is_new_room:
		_room_states[room_id] = {}
	var room_map: Dictionary = _room_states[room_id]
	room_map[key] = clean_val
	_total_nodes += (new_cost - old_cost)
	room_state_changed.emit(room_id, key, LocationRecord.deep_clone_json_value(room_map[key]))
	return OK


func has_room_value(room_id: String, key: String) -> bool:
	if not _room_states.has(room_id):
		return false
	return (_room_states[room_id] as Dictionary).has(key)


func get_room_value(room_id: String, key: String, default_value: Variant = null) -> Variant:
	if not _room_states.has(room_id):
		return default_value
	var room_map: Dictionary = _room_states[room_id]
	if not room_map.has(key):
		return default_value
	return LocationRecord.deep_clone_json_value(room_map[key])


func get_room_snapshot(room_id: String) -> Dictionary:
	if not _room_states.has(room_id):
		return {}
	return LocationRecord.deep_clone_json_value(_room_states[room_id])


func set_location(record: LocationRecord) -> Error:
	if record == null:
		return ERR_INVALID_PARAMETER
	if record.map_id.strip_edges() != record.map_id or record.entry_id.strip_edges() != record.entry_id:
		return ERR_INVALID_PARAMETER
	var san := LocationRecord.sanitize_json_value(record.placement, 0)
	if not bool(san.get("ok", false)) or not (san["value"] is Dictionary):
		return ERR_INVALID_PARAMETER
	var clean_loc := LocationRecord.new()
	clean_loc.map_id = record.map_id
	clean_loc.entry_id = record.entry_id
	clean_loc.placement = san["value"]
	var old_cost := 3 + LocationRecord.count_json_nodes(_location.placement)
	var new_cost := 3 + LocationRecord.count_json_nodes(clean_loc.placement)
	if _total_nodes + (new_cost - old_cost) > MAX_TOTAL_JSON_NODES:
		return ERR_OUT_OF_MEMORY
	_location = clean_loc
	_total_nodes += (new_cost - old_cost)
	location_changed.emit(_location.map_id, _location.entry_id)
	return OK


func get_location() -> LocationRecord:
	return _location.clone()


func set_custom_section(section_id: String, data: Dictionary) -> Error:
	if not _is_valid_key(section_id):
		return ERR_INVALID_PARAMETER
	var san := LocationRecord.sanitize_json_value(data, 0)
	if not bool(san.get("ok", false)) or not (san["value"] is Dictionary):
		return ERR_INVALID_DATA
	var clean_sec: Dictionary = san["value"]
	var old_cost := LocationRecord.count_json_nodes(_custom_sections[section_id]) if _custom_sections.has(section_id) else 0
	var new_cost := LocationRecord.count_json_nodes(clean_sec)
	if _total_nodes + (new_cost - old_cost) > MAX_TOTAL_JSON_NODES:
		return ERR_OUT_OF_MEMORY
	_custom_sections[section_id] = clean_sec
	_total_nodes += (new_cost - old_cost)
	custom_section_changed.emit(section_id)
	return OK


func get_custom_section(section_id: String) -> Dictionary:
	if not _custom_sections.has(section_id):
		return {}
	return LocationRecord.deep_clone_json_value(_custom_sections[section_id])


func export_dict() -> Dictionary:
	var chars_dict: Dictionary = {}
	for cid in _characters:
		chars_dict[cid] = (_characters[cid] as CharacterRecord).to_dict()
	return {
		"characters": chars_dict,
		"party_order": Array(_party_order),
		"inventory": _inventory.duplicate(true),
		"flags": LocationRecord.deep_clone_json_value(_flags),
		"room_states": LocationRecord.deep_clone_json_value(_room_states),
		"location": _location.to_dict(),
		"custom_sections": LocationRecord.deep_clone_json_value(_custom_sections),
	}


## 创建当前状态的独立沙盒克隆（不复制信号连接，用于事务预演）。
func clone_state() -> WorldState:
	var copy := WorldState.new()
	for cid in _characters:
		copy._characters[cid] = (_characters[cid] as CharacterRecord).clone()
	copy._party_order = _party_order.duplicate()
	copy._inventory = _inventory.duplicate(true)
	copy._flags = LocationRecord.deep_clone_json_value(_flags)
	copy._room_states = LocationRecord.deep_clone_json_value(_room_states)
	copy._location = _location.clone()
	copy._custom_sections = LocationRecord.deep_clone_json_value(_custom_sections)
	copy._total_nodes = _total_nodes
	return copy


## 由已验证通过的另一 WorldState 无条件静默替换内部容器（用于 SaveRepository 读档提交，绝不失败）。
func replace_from_validated(validated: WorldState) -> void:
	if validated == null:
		return
	var next_chars: Dictionary = {}
	for cid in validated._characters:
		next_chars[cid] = (validated._characters[cid] as CharacterRecord).clone()
	_characters = next_chars
	_party_order = validated._party_order.duplicate()
	_inventory = validated._inventory.duplicate(true)
	_flags = LocationRecord.deep_clone_json_value(validated._flags)
	_room_states = LocationRecord.deep_clone_json_value(validated._room_states)
	_location = validated._location.clone()
	_custom_sections = LocationRecord.deep_clone_json_value(validated._custom_sections)
	_total_nodes = validated._total_nodes


## 将已验证通过的沙盒状态原子提交到本实例：
## 严格按「预计算不可变差异队列 -> 原子替换内部容器 -> 顺序发射预计算事件」三段式执行，杜绝回调篡改导致重复信号。
func commit_from_staging(staging: WorldState) -> Error:
	if staging == null:
		return ERR_INVALID_PARAMETER

	var next_chars: Dictionary = {}
	for cid in staging._characters:
		next_chars[cid] = (staging._characters[cid] as CharacterRecord).clone()
	var next_party: PackedStringArray = staging._party_order.duplicate()
	var next_inv: Dictionary = staging._inventory.duplicate(true)
	var next_flags: Dictionary = LocationRecord.deep_clone_json_value(staging._flags)
	var next_rooms: Dictionary = LocationRecord.deep_clone_json_value(staging._room_states)
	var next_loc: LocationRecord = staging._location.clone()
	var next_sections: Dictionary = LocationRecord.deep_clone_json_value(staging._custom_sections)

	# 阶段 1：在替换容器之前预先计算全部净差异并固化事件载荷快照
	var pending_flag_events: Array[Dictionary] = []
	for fk in _sorted_union_keys(_flags, next_flags):
		var had_prev := _flags.has(fk)
		var has_next := next_flags.has(fk)
		if not has_next and had_prev:
			pending_flag_events.append({"id": fk, "value": null})
		elif has_next and (not had_prev or not _strict_eq(_flags[fk], next_flags[fk])):
			pending_flag_events.append({"id": fk, "value": LocationRecord.deep_clone_json_value(next_flags[fk])})

	var pending_inv_events: Array[Dictionary] = []
	for ik in _sorted_union_keys(_inventory, next_inv):
		var old_c := int(_inventory.get(ik, 0))
		var new_c := int(next_inv.get(ik, 0))
		if old_c != new_c:
			pending_inv_events.append({"id": ik, "count": new_c})

	var pending_room_events: Array[Dictionary] = []
	for rid in _sorted_union_keys(_room_states, next_rooms):
		var old_r: Dictionary = _room_states.get(rid, {})
		var new_r: Dictionary = next_rooms.get(rid, {})
		for rk in _sorted_union_keys(old_r, new_r):
			var had_r := old_r.has(rk)
			var has_r := new_r.has(rk)
			if not has_r and had_r:
				pending_room_events.append({"room": rid, "key": rk, "value": null})
			elif has_r and (not had_r or not _strict_eq(old_r[rk], new_r[rk])):
				pending_room_events.append({"room": rid, "key": rk, "value": LocationRecord.deep_clone_json_value(new_r[rk])})

	var should_emit_party := (_party_order != next_party) or not _chars_equal(_characters, next_chars)
	var should_emit_loc := (
		_location.map_id != next_loc.map_id
		or _location.entry_id != next_loc.entry_id
		or not _strict_eq(_location.placement, next_loc.placement)
	)
	var loc_map := next_loc.map_id
	var loc_entry := next_loc.entry_id

	var pending_section_events: Array[String] = []
	for sk in _sorted_union_keys(_custom_sections, next_sections):
		var had_s := _custom_sections.has(sk)
		var has_s := next_sections.has(sk)
		if had_s != has_s or (has_s and not _strict_eq(_custom_sections[sk], next_sections[sk])):
			pending_section_events.append(sk)

	# 阶段 2：原子替换内部容器
	_characters = next_chars
	_party_order = next_party
	_inventory = next_inv
	_flags = next_flags
	_room_states = next_rooms
	_location = next_loc
	_custom_sections = next_sections
	_total_nodes = staging._total_nodes

	# 阶段 3：按已固化事件队列顺序发射信号（回调内修改当前状态不会污染队列）
	for ev in pending_flag_events:
		flag_changed.emit(String(ev["id"]), LocationRecord.deep_clone_json_value(ev["value"]))
	for ev in pending_inv_events:
		inventory_changed.emit(String(ev["id"]), int(ev["count"]))
	for ev in pending_room_events:
		room_state_changed.emit(String(ev["room"]), String(ev["key"]), LocationRecord.deep_clone_json_value(ev["value"]))
	if should_emit_party:
		party_changed.emit()
	if should_emit_loc:
		location_changed.emit(loc_map, loc_entry)
	for sk in pending_section_events:
		custom_section_changed.emit(sk)

	return OK


## 将当前世界状态实例恢复为干净初始态，保持对象引用有效并与 import_dict 共用实现。
## 仅重置本实例数据，不触碰任务执行器、跨周目档案、活动地图或磁盘存档。
func reset() -> void:
	import_dict({})


## 事务性恢复：全部字段均计入 MAX_TOTAL_JSON_NODES 总额预算，校验通过后才整体替换当前状态。
func import_dict(data: Dictionary) -> Error:
	var chars_raw: Variant = data.get("characters", {})
	var party_raw: Variant = data.get("party_order", [])
	var inv_raw: Variant = data.get("inventory", {})
	var flags_raw: Variant = data.get("flags", {})
	var rooms_raw: Variant = data.get("room_states", {})
	var loc_raw: Variant = data.get("location", {})
	var custom_raw: Variant = data.get("custom_sections", {})

	if not (chars_raw is Dictionary) or not (inv_raw is Dictionary) or not (flags_raw is Dictionary):
		return ERR_INVALID_DATA
	if not (rooms_raw is Dictionary) or not (loc_raw is Dictionary) or not (custom_raw is Dictionary):
		return ERR_INVALID_DATA
	if not (party_raw is Array or party_raw is PackedStringArray):
		return ERR_INVALID_DATA

	var used_nodes := 0

	var next_chars: Dictionary = {}
	for cid in chars_raw:
		if not (cid is String) or not (chars_raw[cid] is Dictionary):
			return ERR_INVALID_DATA
		var parsed_char := CharacterRecord.from_dict(chars_raw[cid])
		if not bool(parsed_char.get("ok", false)):
			return ERR_INVALID_DATA
		var rec: CharacterRecord = parsed_char["record"]
		if rec.id != String(cid):
			return ERR_INVALID_DATA
		used_nodes += rec.estimate_json_nodes()
		if used_nodes > MAX_TOTAL_JSON_NODES:
			return ERR_INVALID_DATA
		next_chars[rec.id] = rec

	var next_party: Array[String] = []
	var seen_party: Dictionary = {}
	for pid in party_raw:
		if not (pid is String):
			return ERR_INVALID_DATA
		var pids := String(pid)
		if not next_chars.has(pids) or seen_party.has(pids):
			return ERR_INVALID_DATA
		seen_party[pids] = true
		next_party.append(pids)
	used_nodes += next_party.size()
	if used_nodes > MAX_TOTAL_JSON_NODES:
		return ERR_INVALID_DATA

	var next_inv: Dictionary = {}
	for item_id in inv_raw:
		if not (item_id is String) or not _is_valid_key(String(item_id)):
			return ERR_INVALID_DATA
		var cnt := _as_safe_int(inv_raw[item_id], -1)
		if cnt <= 0 or cnt > MAX_ITEM_STACK:
			return ERR_INVALID_DATA
		next_inv[String(item_id)] = cnt
	used_nodes += next_inv.size()
	if used_nodes > MAX_TOTAL_JSON_NODES:
		return ERR_INVALID_DATA

	var parsed_loc := LocationRecord.from_dict(loc_raw)
	if not bool(parsed_loc.get("ok", false)):
		return ERR_INVALID_DATA
	var next_loc: LocationRecord = parsed_loc["record"]
	used_nodes += 3 + LocationRecord.count_json_nodes(next_loc.placement)
	if used_nodes > MAX_TOTAL_JSON_NODES:
		return ERR_INVALID_DATA

	var next_flags: Dictionary = {}
	for fk in flags_raw:
		if not (fk is String) or not _is_valid_key(String(fk)):
			return ERR_INVALID_DATA
		var rem := MAX_TOTAL_JSON_NODES - used_nodes
		if rem <= 0:
			return ERR_INVALID_DATA
		var item_budget: Array[int] = [mini(LocationRecord.MAX_SINGLE_VALUE_NODES, rem)]
		var before_budget := item_budget[0]
		var san_flag := LocationRecord.sanitize_json_value(flags_raw[fk], 0, item_budget)
		if not bool(san_flag.get("ok", false)):
			return ERR_INVALID_DATA
		used_nodes += (before_budget - item_budget[0])
		next_flags[String(fk)] = san_flag["value"]

	var next_rooms: Dictionary = {}
	for rid in rooms_raw:
		if not (rid is String) or not _is_valid_key(String(rid)) or not (rooms_raw[rid] is Dictionary):
			return ERR_INVALID_DATA
		used_nodes += 1
		if used_nodes > MAX_TOTAL_JSON_NODES:
			return ERR_INVALID_DATA
		var src_rmap: Dictionary = rooms_raw[rid]
		var dst_rmap: Dictionary = {}
		for rk in src_rmap:
			if not (rk is String) or not _is_valid_key(String(rk)):
				return ERR_INVALID_DATA
			var rem := MAX_TOTAL_JSON_NODES - used_nodes
			if rem <= 0:
				return ERR_INVALID_DATA
			var r_budget: Array[int] = [mini(LocationRecord.MAX_SINGLE_VALUE_NODES, rem)]
			var before_rb := r_budget[0]
			var san_rv := LocationRecord.sanitize_json_value(src_rmap[rk], 0, r_budget)
			if not bool(san_rv.get("ok", false)):
				return ERR_INVALID_DATA
			used_nodes += (before_rb - r_budget[0])
			dst_rmap[String(rk)] = san_rv["value"]
		next_rooms[String(rid)] = dst_rmap

	var next_custom: Dictionary = {}
	for sid in custom_raw:
		if not (sid is String) or not _is_valid_key(String(sid)) or not (custom_raw[sid] is Dictionary):
			return ERR_INVALID_DATA
		var rem := MAX_TOTAL_JSON_NODES - used_nodes
		if rem <= 0:
			return ERR_INVALID_DATA
		var s_budget: Array[int] = [mini(LocationRecord.MAX_SINGLE_VALUE_NODES, rem)]
		var before_sb := s_budget[0]
		var san_sec := LocationRecord.sanitize_json_value(custom_raw[sid], 0, s_budget)
		if not bool(san_sec.get("ok", false)) or not (san_sec["value"] is Dictionary):
			return ERR_INVALID_DATA
		used_nodes += (before_sb - s_budget[0])
		next_custom[String(sid)] = san_sec["value"]

	_characters = next_chars
	_party_order = PackedStringArray(next_party)
	_inventory = next_inv
	_flags = next_flags
	_room_states = next_rooms
	_location = next_loc
	_custom_sections = next_custom
	_total_nodes = used_nodes
	return OK


static func _sorted_union_keys(a: Dictionary, b: Dictionary) -> Array[String]:
	var seen: Dictionary = {}
	var out: Array[String] = []
	for k in a:
		var ks := String(k)
		if not seen.has(ks):
			seen[ks] = true
			out.append(ks)
	for k in b:
		var ks := String(k)
		if not seen.has(ks):
			seen[ks] = true
			out.append(ks)
	out.sort()
	return out


static func _chars_equal(a: Dictionary, b: Dictionary) -> bool:
	if a.size() != b.size():
		return false
	for cid in a:
		if not b.has(cid):
			return false
		var ca: CharacterRecord = a[cid]
		var cb: CharacterRecord = b[cid]
		if not _strict_eq(ca.to_dict(), cb.to_dict()):
			return false
	return true


static func _strict_eq(a: Variant, b: Variant) -> bool:
	if typeof(a) != typeof(b):
		return false
	if a is Array:
		var aa: Array = a
		var ab: Array = b
		if aa.size() != ab.size():
			return false
		for i in range(aa.size()):
			if not _strict_eq(aa[i], ab[i]):
				return false
		return true
	if a is Dictionary:
		var da: Dictionary = a
		var db: Dictionary = b
		if da.size() != db.size():
			return false
		for k in da:
			if not db.has(k) or not _strict_eq(da[k], db[k]):
				return false
		return true
	return a == b


static func _is_valid_key(key: String) -> bool:
	return not key.is_empty() and key.strip_edges() == key and key.length() <= 128


static func _as_safe_int(value: Variant, fallback: int) -> int:
	if value is int:
		return value if LocationRecord.is_safe_json_int(value) else fallback
	if value is float:
		var f: float = value
		if is_nan(f) or is_inf(f) or floor(f) != f or absf(f) > float(LocationRecord.MAX_SAFE_JSON_INT):
			return fallback
		return int(f)
	return fallback
