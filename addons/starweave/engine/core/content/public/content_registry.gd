# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name ContentRegistry
extends RefCounted
## 启动期合并完成后的只读内容索引。
## 按类别与稳定 ID（namespace:local_id）提供深拷贝，对外返回 PackDescriptor 副本杜绝内部状态被篡改。

const CATEGORIES: PackedStringArray = [
	"items",
	"characters",
	"quests",
	"rooms",
	"encounters",
	"dialogues",
]

var _entries_by_category: Dictionary = {}
var _entry_owners: Dictionary = {}
var _resource_entries: Dictionary = {}
var _resource_owners: Dictionary = {}
var _resource_blobs: Dictionary = {}
var _resource_blob_keys: Dictionary = {}
var _datapacks: Array[PackDescriptor] = []
var _resourcepacks: Array[PackDescriptor] = []
var _datapack_fingerprint: String = ""
var _sealed: bool = false


func _init() -> void:
	for cat in CATEGORIES:
		_entries_by_category[cat] = {}
		_entry_owners[cat] = {}


func _seal_from_merger(
	entries: Dictionary,
	owners: Dictionary,
	resources: Dictionary,
	resource_owners: Dictionary,
	datapacks: Array[PackDescriptor],
	resourcepacks: Array[PackDescriptor],
	fingerprint: String,
	resource_blobs: Dictionary = {},
	resource_blob_keys: Dictionary = {}
) -> void:
	if _sealed:
		return
	for cat in CATEGORIES:
		var src_map: Dictionary = entries.get(cat, {})
		var dst_map: Dictionary = {}
		for key in src_map:
			dst_map[key] = _deep_clone(src_map[key])
		_entries_by_category[cat] = dst_map
		_entry_owners[cat] = (owners.get(cat, {}) as Dictionary).duplicate()
	for res_id in resources:
		_resource_entries[res_id] = _deep_clone(resources[res_id])
	_resource_owners = resource_owners.duplicate()
	_resource_blobs.clear()
	for blob_key in resource_blobs:
		var raw: Variant = resource_blobs[blob_key]
		if raw is PackedByteArray:
			_resource_blobs[String(blob_key)] = (raw as PackedByteArray).duplicate()
	_resource_blob_keys.clear()
	for rid in resource_blob_keys:
		var bk := String(resource_blob_keys[rid])
		if _resource_blobs.has(bk):
			_resource_blob_keys[String(rid)] = bk
	_datapacks.clear()
	for desc in datapacks:
		_datapacks.append(desc.clone())
	_resourcepacks.clear()
	for desc in resourcepacks:
		_resourcepacks.append(desc.clone())
	_datapack_fingerprint = fingerprint
	_sealed = true


func is_sealed() -> bool:
	return _sealed


func has_entry(category: String, entry_id: String) -> bool:
	if not _entries_by_category.has(category):
		return false
	var table: Dictionary = _entries_by_category[category]
	return table.has(entry_id)


func get_entry(category: String, entry_id: String) -> Dictionary:
	if not _entries_by_category.has(category):
		return {}
	var table: Dictionary = _entries_by_category[category]
	if not table.has(entry_id):
		return {}
	return _deep_clone(table[entry_id])


func get_entry_owner(category: String, entry_id: String) -> String:
	if not _entry_owners.has(category):
		return ""
	var owners: Dictionary = _entry_owners[category]
	return String(owners.get(entry_id, ""))


func list_entry_ids(category: String) -> PackedStringArray:
	if not _entries_by_category.has(category):
		return PackedStringArray()
	var table: Dictionary = _entries_by_category[category]
	var keys: Array[String] = []
	for key in table:
		keys.append(String(key))
	keys.sort()
	return PackedStringArray(keys)


func has_resource(resource_id: String) -> bool:
	return _resource_entries.has(resource_id)


func get_resource(resource_id: String) -> Dictionary:
	if not _resource_entries.has(resource_id):
		return {}
	return _deep_clone(_resource_entries[resource_id])


func get_resource_owner(resource_id: String) -> String:
	return String(_resource_owners.get(resource_id, ""))


## 只读查询最终生效的玩家 resourcepack 静态表现资源原始字节副本（ADR-0011 / ADR-0015）。
## 仅保留合并后最终胜出的去重字节池，不持有 PackSource 引用，不依赖场景树或具体媒体资源类型；缺失返回空 PackedByteArray。
func get_resource_bytes(resource_id: String) -> PackedByteArray:
	if not _resource_blob_keys.has(resource_id):
		return PackedByteArray()
	var blob_key := String(_resource_blob_keys[resource_id])
	if not _resource_blobs.has(blob_key):
		return PackedByteArray()
	return (_resource_blobs[blob_key] as PackedByteArray).duplicate()


func list_resource_ids() -> PackedStringArray:
	var keys: Array[String] = []
	for key in _resource_entries:
		keys.append(String(key))
	keys.sort()
	return PackedStringArray(keys)


func get_datapacks() -> Array[PackDescriptor]:
	var out: Array[PackDescriptor] = []
	for desc in _datapacks:
		out.append(desc.clone())
	return out


func get_resourcepacks() -> Array[PackDescriptor]:
	var out: Array[PackDescriptor] = []
	for desc in _resourcepacks:
		out.append(desc.clone())
	return out


func get_datapack_fingerprint() -> String:
	return _datapack_fingerprint


func get_datapack_save_manifest() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for desc in _datapacks:
		out.append(desc.to_save_record())
	return out


func find_datapack(pack_id: String) -> PackDescriptor:
	for desc in _datapacks:
		if desc.id == pack_id:
			return desc.clone()
	return null


static func _deep_clone(value: Variant) -> Variant:
	if value is Dictionary:
		var copy: Dictionary = {}
		for k in value:
			copy[k] = _deep_clone(value[k])
		return copy
	if value is Array:
		var arr: Array = []
		arr.resize(value.size())
		for i in range(value.size()):
			arr[i] = _deep_clone(value[i])
		return arr
	if value is PackedByteArray:
		return (value as PackedByteArray).duplicate()
	if value is PackedStringArray:
		return (value as PackedStringArray).duplicate()
	return value
