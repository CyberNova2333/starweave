# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name PackPresentationHelper
extends RefCounted
## L4 轻量可选表现资源解码、槽位替换与回退辅助（Step 5D 批 2B-1，ADR-0016）。
## - 单向依赖：仅读取 L1 ContentRegistry 与 Godot 原生 Texture2D / AudioStream / RoomSettings / BattleRequest，
##   供 DataRoomBuilder、PlayerContentBridge 与游戏主场景共用同一套局部解码缓存与累计内存预算（零全局单例）；
## - 纯表现边界：绝不修改碰撞体、TileSet 物理层、任务逻辑、战斗数值、WorldState 或存档兼容性；
## - 任何缺失、损坏、尺寸不匹配或超预算资源均安全返回 null 或保留原生表现，绝不阻断正常游玩。

const _RoomSchema := preload("../internal/room_schema.gd")

## 单次会话累计解码 RGBA8 贴图内存上限（128 MiB），阻断多引用与多图组合 OOM 放大。
const MAX_TOTAL_DECODED_TEXTURE_BYTES: int = 128 * 1024 * 1024
## 单次会话累计解码/缓冲音频内存上限（64 MiB）。
const MAX_TOTAL_DECODED_AUDIO_BYTES: int = 64 * 1024 * 1024

var _attached_container: WeakRef = null
var _attached_registry: ContentRegistry = null
var _attached_bgm_slots: Dictionary = {}
var _attached_decode_ctx: Dictionary = {}


## 创建跨多房间、第一方槽位与遭遇共享的局部解码缓存与累计内存预算上下文（单次启动会话共享同一字典）。
static func create_decode_context(
	max_texture_bytes: int = MAX_TOTAL_DECODED_TEXTURE_BYTES,
	max_audio_bytes: int = MAX_TOTAL_DECODED_AUDIO_BYTES
) -> Dictionary:
	return {
		"cache": {},
		"fallback_cache": {},
		"used_bytes": 0,
		"max_bytes": maxi(0, max_texture_bytes),
		"audio_cache": {},
		"audio_used_bytes": 0,
		"audio_max_bytes": maxi(0, max_audio_bytes),
	}


## 为第一方显式开放的可替换表现资源生成 RuntimeBootConfig.base_resources 登记表（无需重导第一方资源）。
static func build_base_resource_slots(
	resource_ids: PackedStringArray,
	kind_hint: String = "presentation"
) -> Dictionary:
	var out: Dictionary = {}
	for raw_id in resource_ids:
		var rid := String(raw_id)
		if _RoomSchema.is_valid_scoped_id(rid):
			out[rid] = {"kind": kind_hint}
	return out


## 从 ContentRegistry.get_resource_bytes() 解码静态贴图（PNG/WebP/JPG）。
## 解码前先预检像素宽高与累计 RGBA8 预算；未覆盖、缺失、损坏或超限均返回 null，由调用方安全回退。
static func load_texture_from_registry(
	registry: ContentRegistry,
	resource_id: String,
	decode_ctx: Dictionary = {}
) -> ImageTexture:
	if registry == null or resource_id.is_empty():
		return null
	var meta := registry.get_resource(resource_id)
	var ext := String(meta.get("extension", "")).to_lower()
	if ext != "png" and ext != "webp" and ext != "jpg" and ext != "jpeg":
		return null

	var use_cache := decode_ctx.has("cache") and decode_ctx["cache"] is Dictionary
	var cache: Dictionary = decode_ctx["cache"] as Dictionary if use_cache else {}
	var sha := String(meta.get("sha256", ""))
	var cache_key := "%s:%s" % [ext, sha if not sha.is_empty() else ("id:" + resource_id)]
	if use_cache and cache.has(cache_key):
		var cached: Variant = cache[cache_key]
		return cached as ImageTexture if cached is ImageTexture else null

	var bytes := registry.get_resource_bytes(resource_id)
	if bytes.is_empty():
		return null

	var header_sz := _inspect_image_header_dimensions(bytes, ext, _RoomSchema.MAX_ATLAS_PX)
	if header_sz.x <= 0 or header_sz.y <= 0:
		if use_cache:
			cache[cache_key] = null
		return null

	var max_bytes := int(decode_ctx.get("max_bytes", MAX_TOTAL_DECODED_TEXTURE_BYTES))
	var used_bytes := maxi(0, int(decode_ctx.get("used_bytes", 0))) if use_cache else 0
	var est_bytes := header_sz.x * header_sz.y * 4
	if max_bytes <= 0 or used_bytes >= max_bytes or est_bytes > max_bytes - used_bytes:
		if use_cache:
			cache[cache_key] = null
		return null

	var img := Image.new()
	var err: Error = ERR_FILE_UNRECOGNIZED
	if ext == "png":
		err = img.load_png_from_buffer(bytes)
	elif ext == "webp":
		err = img.load_webp_from_buffer(bytes)
	elif ext == "jpg" or ext == "jpeg":
		err = img.load_jpg_from_buffer(bytes)
	if err != OK or img.is_empty():
		if use_cache:
			cache[cache_key] = null
		return null
	var iw := img.get_width()
	var ih := img.get_height()
	if iw <= 0 or ih <= 0 or iw > _RoomSchema.MAX_ATLAS_PX or ih > _RoomSchema.MAX_ATLAS_PX:
		if use_cache:
			cache[cache_key] = null
		return null
	var actual_bytes := iw * ih * 4
	if max_bytes <= 0 or used_bytes >= max_bytes or actual_bytes > max_bytes - used_bytes:
		if use_cache:
			cache[cache_key] = null
		return null

	var tex := ImageTexture.create_from_image(img)
	if use_cache:
		decode_ctx["used_bytes"] = used_bytes + actual_bytes
		cache[cache_key] = tex
	return tex


## 从 ContentRegistry.get_resource_bytes() 解码受支持的静态音频流（OGG / WAV / MP3）。
## 先预检魔数头部与累计音频预算，再利用 Godot 原生缓冲区加载器解码；失败、缺失或超预算返回 null。
static func load_audio_from_registry(
	registry: ContentRegistry,
	resource_id: String,
	loop: bool = true,
	decode_ctx: Dictionary = {}
) -> AudioStream:
	if registry == null or resource_id.is_empty():
		return null
	var meta := registry.get_resource(resource_id)
	var ext := String(meta.get("extension", "")).to_lower()
	if ext != "ogg" and ext != "wav" and ext != "mp3":
		return null

	var use_cache := decode_ctx.has("audio_cache") and decode_ctx["audio_cache"] is Dictionary
	var cache: Dictionary = decode_ctx["audio_cache"] as Dictionary if use_cache else {}
	var sha := String(meta.get("sha256", ""))
	var cache_key := "%s:%s:%s" % [ext, sha if not sha.is_empty() else ("id:" + resource_id), "1" if loop else "0"]
	if use_cache and cache.has(cache_key):
		var cached: Variant = cache[cache_key]
		return cached as AudioStream if cached is AudioStream else null

	var bytes := registry.get_resource_bytes(resource_id)
	if bytes.is_empty():
		return null

	if not _is_valid_audio_header(bytes, ext):
		if use_cache:
			cache[cache_key] = null
		return null

	var max_bytes := int(decode_ctx.get("audio_max_bytes", MAX_TOTAL_DECODED_AUDIO_BYTES))
	var used_bytes := maxi(0, int(decode_ctx.get("audio_used_bytes", 0))) if use_cache else 0
	var pre_cost := bytes.size()
	if max_bytes <= 0 or used_bytes >= max_bytes or pre_cost > max_bytes - used_bytes:
		if use_cache:
			cache[cache_key] = null
		return null

	var stream: AudioStream = null
	var actual_cost := pre_cost
	if ext == "ogg":
		var ogg := AudioStreamOggVorbis.load_from_buffer(bytes)
		if ogg != null and ogg.get_length() > 0.0 and is_finite(ogg.get_length()):
			ogg.loop = loop
			stream = ogg
	elif ext == "wav":
		var wav := AudioStreamWAV.load_from_buffer(bytes)
		if wav != null and wav.get_length() > 0.0 and is_finite(wav.get_length()):
			actual_cost = maxi(pre_cost, wav.data.size())
			if loop:
				wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
				wav.loop_begin = 0
				wav.loop_end = _compute_wav_loop_end(wav)
			else:
				wav.loop_mode = AudioStreamWAV.LOOP_DISABLED
			stream = wav
	elif ext == "mp3":
		var mp3 := AudioStreamMP3.load_from_buffer(bytes)
		if mp3 != null and mp3.get_length() > 0.0 and is_finite(mp3.get_length()):
			mp3.loop = loop
			stream = mp3

	if stream == null:
		if use_cache:
			cache[cache_key] = null
		return null
	if max_bytes <= 0 or used_bytes >= max_bytes or actual_cost > max_bytes - used_bytes:
		if use_cache:
			cache[cache_key] = null
		return null

	if use_cache:
		decode_ctx["audio_used_bytes"] = used_bytes + actual_cost
		cache[cache_key] = stream
	return stream


## 挂载第一方房间 BGM 替换钩子到 rooms_container.child_entered_tree（严格在 ExplorationRunner._sync_audio_for_room() 之前生效）。
## - track_to_resource_id: { StringName/String(bgm_id) -> String(resource_id) }；
## - 保持原 RoomSettings.bgm_id 不变，自动兼容同曲目跨房续播与 ADR-0010 战斗 BGM 快照恢复；
## - 幂等：重复挂载先对称解绑旧连接，绝不叠加回调。
func attach_room_bgm_overrides(
	rooms_container: Node,
	registry: ContentRegistry,
	track_to_resource_id: Dictionary,
	decode_ctx: Dictionary = {}
) -> Error:
	if rooms_container == null or not is_instance_valid(rooms_container) or rooms_container.is_queued_for_deletion():
		return ERR_INVALID_PARAMETER
	if registry == null:
		return ERR_INVALID_PARAMETER

	detach_room_bgm_overrides()

	var clean_slots: Dictionary = {}
	for k in track_to_resource_id:
		var ks := String(k).strip_edges()
		var v_raw: Variant = track_to_resource_id[k]
		if ks.is_empty() or not (v_raw is String):
			continue
		var rid := String(v_raw).strip_edges()
		if _RoomSchema.is_valid_scoped_id(rid):
			clean_slots[ks] = rid

	_attached_container = weakref(rooms_container)
	_attached_registry = registry
	_attached_bgm_slots = clean_slots
	_attached_decode_ctx = decode_ctx if not decode_ctx.is_empty() else create_decode_context()

	if not rooms_container.child_entered_tree.is_connected(_on_room_child_entered_tree):
		rooms_container.child_entered_tree.connect(_on_room_child_entered_tree)
	return OK


## 对称解除 rooms_container.child_entered_tree 监听并清理局部引用。
func detach_room_bgm_overrides() -> void:
	if _attached_container != null:
		var raw_node: Variant = _attached_container.get_ref()
		if raw_node != null and is_instance_valid(raw_node) and raw_node is Node:
			var c := raw_node as Node
			if c.child_entered_tree.is_connected(_on_room_child_entered_tree):
				c.child_entered_tree.disconnect(_on_room_child_entered_tree)
	_attached_container = null
	_attached_registry = null
	_attached_bgm_slots.clear()
	_attached_decode_ctx = {}


func _on_room_child_entered_tree(child: Node) -> void:
	if child == null or not is_instance_valid(child) or _attached_registry == null or _attached_bgm_slots.is_empty():
		return
	if not (child is RoomSettings):
		return
	var rs := child as RoomSettings
	var tid := String(rs.bgm_id).strip_edges()
	if tid.is_empty() or not _attached_bgm_slots.has(tid):
		return
	var rid := String(_attached_bgm_slots[tid])
	var override_stream := load_audio_from_registry(_attached_registry, rid, true, _attached_decode_ctx)
	if override_stream != null:
		# 保留原 bgm_id 仅替换音频流，未覆盖或解码失败时原流丝毫不动
		rs.bgm_stream = override_stream


## 按游戏作者显式声明的槽位规则，对单个已实例化房间应用纯视觉贴图替换（幂等，绝不修改任何碰撞体或物理层）。
## slot_rules 每项支持：
## - "resource_id": String（必填，开放覆盖资源 ID）
## - 匹配器（至少填一项）：
##   - "node_path": String（相对房间的节点路径，作用于 Sprite2D / TextureRect / TileMapLayer）
##   - "match_texture": Texture2D 或 "match_texture_path": String（匹配房间子树内所有引用该第一方贴图的 Sprite2D / TextureRect / TileMapLayer）
## 返回本次实际替换的节点数量（重复应用相同贴图不重复计数）。
static func apply_room_texture_overrides(
	room: Node,
	registry: ContentRegistry,
	slot_rules: Array[Dictionary],
	decode_ctx: Dictionary = {}
) -> int:
	if room == null or not is_instance_valid(room) or registry == null or slot_rules.is_empty():
		return 0

	var ctx: Dictionary = decode_ctx if not decode_ctx.is_empty() else create_decode_context()
	var updated_count := 0

	# 预解码有效规则，跳过未覆盖或解码失败的槽位（保留原生贴图）
	var active_rules: Array[Dictionary] = []
	for rule in slot_rules:
		var rid := String(rule.get("resource_id", "")).strip_edges()
		if rid.is_empty():
			continue
		var tex := load_texture_from_registry(registry, rid, ctx)
		if tex == null:
			continue
		active_rules.append({
			"texture": tex,
			"node_path": String(rule.get("node_path", "")).strip_edges(),
			"match_texture": rule.get("match_texture", null),
			"match_texture_path": String(rule.get("match_texture_path", "")).strip_edges(),
		})
	if active_rules.is_empty():
		return 0

	for r in active_rules:
		var new_tex := r["texture"] as Texture2D
		var npath := String(r["node_path"])
		if not npath.is_empty():
			var target := room.get_node_or_null(npath)
			if target != null and is_instance_valid(target):
				if _apply_texture_to_visual_node(target, new_tex, null, ""):
					updated_count += 1
			continue

		var match_tex: Variant = r["match_texture"]
		var match_path := String(r["match_texture_path"])
		if match_tex == null and match_path.is_empty():
			continue

		var stack: Array[Node] = [room]
		while not stack.is_empty():
			var cur := stack.pop_back()
			if cur == null or not is_instance_valid(cur):
				continue
			if _apply_texture_to_visual_node(cur, new_tex, match_tex, match_path):
				updated_count += 1
			for child in cur.get_children():
				if child is Node and is_instance_valid(child):
					stack.append(child)

	return updated_count


## 按 ADR-0016 确定性优先级为 BattleRequest 解析并应用遭遇 BGM（缺失/损坏/超预算自动回退，绝不阻断开战）：
## 1) req.metadata["bgm_resource_id"]（玩家新增遭遇自定义音乐；若 bgm_id 为空自动补齐为 StringName(bgm_resource_id)）；
## 2) encounter_bgm_slots[req.bgm_id]（第一方开放曲目槽位替换，保留原 bgm_id 与战斗快照所有权）；
## 3) req.bgm_stream == null 且 req.bgm_id 本身直接命中 registry 资源 ID；
## 4) 保持原 req.bgm_stream 不变。
static func apply_battle_request_bgm(
	req: BattleRequest,
	registry: ContentRegistry,
	encounter_bgm_slots: Dictionary = {},
	decode_ctx: Dictionary = {}
) -> bool:
	if req == null or registry == null:
		return false
	var ctx: Dictionary = decode_ctx if not decode_ctx.is_empty() else create_decode_context()

	# 优先级 1：遭遇 metadata.bgm_resource_id（PackExporter 明确约定的玩家遭遇自定义音乐字段）
	var meta_rid_raw: Variant = req.metadata.get("bgm_resource_id", "")
	if meta_rid_raw is String:
		var meta_rid := String(meta_rid_raw).strip_edges()
		if not meta_rid.is_empty() and _RoomSchema.is_valid_scoped_id(meta_rid):
			var meta_stream := load_audio_from_registry(registry, meta_rid, true, ctx)
			if meta_stream != null:
				req.bgm_stream = meta_stream
				if req.bgm_id.is_empty():
					req.bgm_id = StringName(meta_rid)
				return true

	# 优先级 2：第一方开放曲目槽位替换（如 &"battle" -> "base:bgm/battle"）
	if not req.bgm_id.is_empty() and not encounter_bgm_slots.is_empty():
		var slot_rid := ""
		if encounter_bgm_slots.has(req.bgm_id):
			slot_rid = String(encounter_bgm_slots[req.bgm_id]).strip_edges()
		elif encounter_bgm_slots.has(String(req.bgm_id)):
			slot_rid = String(encounter_bgm_slots[String(req.bgm_id)]).strip_edges()
		if not slot_rid.is_empty() and _RoomSchema.is_valid_scoped_id(slot_rid):
			var slot_stream := load_audio_from_registry(registry, slot_rid, true, ctx)
			if slot_stream != null:
				req.bgm_stream = slot_stream
				return true

	# 优先级 3：遭遇无原生音频流且 bgm_id 直接指向已注册资源 ID
	if req.bgm_stream == null and not req.bgm_id.is_empty():
		var direct_rid := String(req.bgm_id)
		if registry.has_resource(direct_rid):
			var direct_stream := load_audio_from_registry(registry, direct_rid, true, ctx)
			if direct_stream != null:
				req.bgm_stream = direct_stream
				return true

	return false


static func _apply_texture_to_visual_node(
	node: Node,
	new_tex: Texture2D,
	match_tex: Variant,
	match_path: String
) -> bool:
	var new_sz := new_tex.get_size()
	if node is Sprite2D:
		var sp := node as Sprite2D
		if sp.texture == new_tex:
			return false
		if not _matches_texture_filter(sp.texture, match_tex, match_path):
			return false
		if sp.region_enabled:
			var req_end := sp.region_rect.end
			if new_sz.x < req_end.x or new_sz.y < req_end.y:
				return false
		sp.texture = new_tex
		return true

	if node is TextureRect:
		var tr := node as TextureRect
		if tr.texture == new_tex:
			return false
		if not _matches_texture_filter(tr.texture, match_tex, match_path):
			return false
		tr.texture = new_tex
		return true

	if node is TileMapLayer:
		var layer := node as TileMapLayer
		var ts := layer.tile_set
		if ts == null:
			return false
		var matched_ids: Array[int] = []
		for i in range(ts.get_source_count()):
			var sid := ts.get_source_id(i)
			var src := ts.get_source(sid)
			if not (src is TileSetAtlasSource):
				continue
			var atlas := src as TileSetAtlasSource
			if atlas.texture == new_tex:
				continue
			if not _matches_texture_filter(atlas.texture, match_tex, match_path):
				continue
			if not _atlas_compatible_with_texture(atlas, new_tex):
				continue
			matched_ids.append(sid)
		if matched_ids.is_empty():
			return false
		# 浅克隆 TileSet 与命中的 AtlasSource 避免原地污染共享 .tres，且保留全部既有物理碰撞层与多边形
		var ts_copy := ts.duplicate(false) as TileSet
		if ts_copy == null:
			return false
		for sid in matched_ids:
			var orig_atlas := ts_copy.get_source(sid) as TileSetAtlasSource
			if orig_atlas == null:
				continue
			var atlas_copy := orig_atlas.duplicate(true) as TileSetAtlasSource
			if atlas_copy == null:
				continue
			atlas_copy.texture = new_tex
			ts_copy.remove_source(sid)
			ts_copy.add_source(atlas_copy, sid)
		layer.tile_set = ts_copy
		return true

	return false


static func _matches_texture_filter(cur_tex: Texture2D, match_tex: Variant, match_path: String) -> bool:
	if match_tex == null and match_path.is_empty():
		return true
	if cur_tex == null:
		return false
	if match_tex is Texture2D and cur_tex == match_tex:
		return true
	if not match_path.is_empty() and cur_tex.resource_path == match_path:
		return true
	return false


## 复用 Godot 原生 TileSetAtlasSource.get_tiles_to_be_removed_on_change() 校验新图集兼容性，
## 完整覆盖静态单格、多格瓦片、边距/间距以及动画瓦片的全部帧布局，避免手写动画坐标规则。
static func _atlas_compatible_with_texture(atlas: TileSetAtlasSource, new_tex: Texture2D) -> bool:
	if atlas == null or new_tex == null:
		return false
	var new_sz := new_tex.get_size()
	if new_sz.x <= 0.0 or new_sz.y <= 0.0:
		return false
	return atlas.get_tiles_to_be_removed_on_change(
		new_tex,
		atlas.margins,
		atlas.separation,
		atlas.texture_region_size
	).is_empty()


## 解码前预检 PNG/WebP/JPG 头部宽高，阻断高压缩比像素炸弹触发超大 RGBA 内存分配。
static func _inspect_image_header_dimensions(bytes: PackedByteArray, ext: String, max_side: int) -> Vector2i:
	var n := bytes.size()
	if ext == "png":
		if n < 24:
			return Vector2i.ZERO
		if bytes[0] != 0x89 or bytes[1] != 0x50 or bytes[2] != 0x4E or bytes[3] != 0x47 or bytes[12] != 0x49 or bytes[13] != 0x48 or bytes[14] != 0x44 or bytes[15] != 0x52:
			return Vector2i.ZERO
		var w := (int(bytes[16]) << 24) | (int(bytes[17]) << 16) | (int(bytes[18]) << 8) | int(bytes[19])
		var h := (int(bytes[20]) << 24) | (int(bytes[21]) << 16) | (int(bytes[22]) << 8) | int(bytes[23])
		return Vector2i(w, h) if (w > 0 and h > 0 and w <= max_side and h <= max_side) else Vector2i.ZERO
	if ext == "webp":
		if n < 25:
			return Vector2i.ZERO
		if bytes[0] != 0x52 or bytes[1] != 0x49 or bytes[2] != 0x46 or bytes[3] != 0x46 or bytes[8] != 0x57 or bytes[9] != 0x45 or bytes[10] != 0x42 or bytes[11] != 0x50:
			return Vector2i.ZERO
		var tag := bytes.slice(12, 16).get_string_from_ascii()
		if tag == "VP8X":
			if n < 30:
				return Vector2i.ZERO
			var w := 1 + (int(bytes[24]) | (int(bytes[25]) << 8) | (int(bytes[26]) << 16))
			var h := 1 + (int(bytes[27]) | (int(bytes[28]) << 8) | (int(bytes[29]) << 16))
			return Vector2i(w, h) if (w > 0 and h > 0 and w <= max_side and h <= max_side) else Vector2i.ZERO
		if tag == "VP8 ":
			if n < 30:
				return Vector2i.ZERO
			var w := (int(bytes[26]) | (int(bytes[27]) << 8)) & 0x3FFF
			var h := (int(bytes[28]) | (int(bytes[29]) << 8)) & 0x3FFF
			return Vector2i(w, h) if (w > 0 and h > 0 and w <= max_side and h <= max_side) else Vector2i.ZERO
		if tag == "VP8L":
			if bytes[20] != 0x2F:
				return Vector2i.ZERO
			var b0 := int(bytes[21])
			var b1 := int(bytes[22])
			var b2 := int(bytes[23])
			var b3 := int(bytes[24])
			var w := 1 + (b0 | ((b1 & 0x3F) << 8))
			var h := 1 + (((b1 & 0xC0) >> 6) | (b2 << 2) | ((b3 & 0x0F) << 10))
			return Vector2i(w, h) if (w > 0 and h > 0 and w <= max_side and h <= max_side) else Vector2i.ZERO
		return Vector2i.ZERO
	if ext == "jpg" or ext == "jpeg":
		if n < 4 or bytes[0] != 0xFF or bytes[1] != 0xD8:
			return Vector2i.ZERO
		var pos := 2
		while pos + 2 < n:
			if bytes[pos] != 0xFF:
				return Vector2i.ZERO
			while pos < n and bytes[pos] == 0xFF:
				pos += 1
			if pos >= n:
				return Vector2i.ZERO
			var marker := int(bytes[pos])
			pos += 1
			if marker == 0xD9 or marker == 0xDA:
				break
			if marker == 0x01 or (marker >= 0xD0 and marker <= 0xD7):
				continue
			if pos + 2 > n:
				return Vector2i.ZERO
			var seg_len := (int(bytes[pos]) << 8) | int(bytes[pos + 1])
			if seg_len < 2 or pos + seg_len > n:
				return Vector2i.ZERO
			if (marker >= 0xC0 and marker <= 0xC3) or (marker >= 0xC5 and marker <= 0xC7) or (marker >= 0xC9 and marker <= 0xCB) or (marker >= 0xCD and marker <= 0xCF):
				if seg_len < 7:
					return Vector2i.ZERO
				var h := (int(bytes[pos + 3]) << 8) | int(bytes[pos + 4])
				var w := (int(bytes[pos + 5]) << 8) | int(bytes[pos + 6])
				return Vector2i(w, h) if (w > 0 and h > 0 and w <= max_side and h <= max_side) else Vector2i.ZERO
			pos += seg_len
		return Vector2i.ZERO
	return Vector2i.ZERO


## 解码前预检 OGG / WAV / MP3 魔数头部，避免明显损坏或伪造文件直接冲击原生解码器并产生杂乱报错。
static func _is_valid_audio_header(bytes: PackedByteArray, ext: String) -> bool:
	var n := bytes.size()
	if ext == "ogg":
		if n < 35:
			return false
		if bytes[0] != 0x4F or bytes[1] != 0x67 or bytes[2] != 0x67 or bytes[3] != 0x53:
			return false
		# 核验首包包含 Vorbis 识别签名 0x01 + "vorbis"
		var sig: PackedByteArray = PackedByteArray([0x01, 0x76, 0x6F, 0x72, 0x62, 0x69, 0x73])
		var limit := mini(n - sig.size(), 64)
		for i in range(26, limit + 1):
			var ok := true
			for j in range(sig.size()):
				if bytes[i + j] != sig[j]:
					ok = false
					break
			if ok:
				return true
		return false
	if ext == "wav":
		if n < 44:
			return false
		if (
			bytes[0] != 0x52 or bytes[1] != 0x49 or bytes[2] != 0x46 or bytes[3] != 0x46
			or bytes[8] != 0x57 or bytes[9] != 0x41 or bytes[10] != 0x56 or bytes[11] != 0x45
		):
			return false
		var riff_sz := bytes.decode_u32(4)
		return riff_sz >= 36
	if ext == "mp3":
		if n < 4:
			return false
		var offset := 0
		if bytes[0] == 0x49 and bytes[1] == 0x44 and bytes[2] == 0x33:
			if n < 10:
				return false
			if (bytes[6] & 0x80) != 0 or (bytes[7] & 0x80) != 0 or (bytes[8] & 0x80) != 0 or (bytes[9] & 0x80) != 0:
				return false
			var tag_sz := ((int(bytes[6]) & 0x7F) << 21) | ((int(bytes[7]) & 0x7F) << 14) | ((int(bytes[8]) & 0x7F) << 7) | (int(bytes[9]) & 0x7F)
			offset = 10 + tag_sz
			if offset + 4 > n:
				return false
		# 允许跳过少量前导零填充后定位有效 MPEG 帧同步头（0xFFE0，排除保留版本 01 与保留层 00）
		var scan_end := mini(n - 4, offset + 256)
		for pos in range(offset, scan_end + 1):
			if bytes[pos] == 0xFF and (bytes[pos + 1] & 0xE0) == 0xE0:
				var ver_bits := (bytes[pos + 1] >> 3) & 0x03
				var layer_bits := (bytes[pos + 1] >> 1) & 0x03
				var br_bits := (bytes[pos + 2] >> 4) & 0x0F
				var sr_bits := (bytes[pos + 2] >> 2) & 0x03
				if ver_bits != 1 and layer_bits != 0 and br_bits != 0x0F and sr_bits != 0x03:
					return true
		return false
	return false


static func _compute_wav_loop_end(wav: AudioStreamWAV) -> int:
	var channels := 2 if wav.stereo else 1
	var bytes_per_sample := 0
	if wav.format == AudioStreamWAV.FORMAT_8_BITS:
		bytes_per_sample = 1
	elif wav.format == AudioStreamWAV.FORMAT_16_BITS:
		bytes_per_sample = 2
	if bytes_per_sample > 0 and wav.data.size() > 0:
		return maxi(0, wav.data.size() / (bytes_per_sample * channels))
	return maxi(0, int(round(wav.get_length() * float(maxi(1, wav.mix_rate)))))
