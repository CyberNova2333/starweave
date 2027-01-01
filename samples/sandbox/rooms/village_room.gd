# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends RoomSettings
## 雾灯村房间脚本：演示在继承 RoomSettings 的基础上，结合 save_room_state / restore_room_state 持久化房间局部状态（雾灯点亮状态），
## 并针对雾灯与补给箱已知的多状态显示区域执行轻量贴图兼容性核验与原生回退。

const _ROOM_STATE_ID := "base:village"
const _TILESET_TEX := preload("../assets/sprites/kenney_1bit_colored_transparent.png")

## 雾灯（熄灭 Rect2(48,240,16,16) / 点亮 Rect2(64,240,16,16)）全部已知状态所需最小图集右下角边界。
const _LANTERN_REQUIRED_END := Vector2(80.0, 256.0)
## 补给箱（关闭 Rect2(128,96,16,16) / 打开 Rect2(144,96,16,16)）全部已知状态所需最小图集右下角边界。
const _CRATE_REQUIRED_END := Vector2(160.0, 112.0)

var lantern_lit: bool = false


func _ready() -> void:
	_refresh_lantern_visual()


func toggle_lantern() -> bool:
	lantern_lit = not lantern_lit
	_refresh_lantern_visual()
	return lantern_lit


func save_room_state(world: WorldState) -> void:
	if world != null:
		world.set_room_value(_ROOM_STATE_ID, "lantern_lit", lantern_lit)


func restore_room_state(world: WorldState) -> void:
	lantern_lit = bool(world.get_room_value(_ROOM_STATE_ID, "lantern_lit", false)) if world != null else false
	_refresh_lantern_visual()


func sync_world_props(world: WorldState) -> void:
	if world == null:
		return
	var crate_sprite := get_node_or_null("SupplyCrate/Sprite") as Sprite2D
	if crate_sprite != null:
		var opened := bool(world.get_flag("crate_opened", false))
		crate_sprite.region_enabled = true
		crate_sprite.region_rect = Rect2(144.0 if opened else 128.0, 96.0, 16.0, 16.0)
		_ensure_compatible_texture(crate_sprite, _CRATE_REQUIRED_END)
	var lock_sprite := get_node_or_null("CavernPortal/LockIcon") as Sprite2D
	if lock_sprite != null:
		lock_sprite.visible = not bool(world.get_flag("cave_unlocked", false))
	# 进房应用资源包替换后由主场景调用 sync_world_props()，同步复核雾灯跨状态贴图边界
	_refresh_lantern_visual()


func _refresh_lantern_visual() -> void:
	var lantern_sprite := get_node_or_null("VillageLantern/Sprite") as Sprite2D
	if lantern_sprite != null:
		# Kenney 1-Bit Pack: (3, 15) 熄灭雾灯 -> (4, 15) 点亮雾灯；保留兼容资源包贴图，尺寸不足覆盖两态时回退原生图集
		lantern_sprite.region_enabled = true
		lantern_sprite.region_rect = Rect2(64.0 if lantern_lit else 48.0, 240.0, 16.0, 16.0)
		_ensure_compatible_texture(lantern_sprite, _LANTERN_REQUIRED_END)
	var lantern_label := get_node_or_null("VillageLantern/Tag") as Label
	if lantern_label != null:
		lantern_label.text = "雾灯[亮]" if lantern_lit else "雾灯[灭]"


static func _ensure_compatible_texture(sprite: Sprite2D, required_end: Vector2) -> void:
	if sprite.texture == null:
		sprite.texture = _TILESET_TEX
		return
	var sz := sprite.texture.get_size()
	if sz.x < required_end.x or sz.y < required_end.y:
		sprite.texture = _TILESET_TEX
