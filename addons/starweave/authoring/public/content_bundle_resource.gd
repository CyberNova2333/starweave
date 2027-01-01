# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name ContentBundleResource
extends Resource
## L4 第一方内容束聚合资源。
## 将游戏团队在 Godot 编辑器中维护的强类型自定义资源单向编译为既有 L1 ContentRegistry / RuntimeBootConfig 字典，
## 支持按章节拆分 included_bundles 子包，失败时精确报告定位信息且绝不产出半成品字典。

const MAX_BUNDLE_DEPTH := 16

@export var items: Array[ItemResource] = []
@export var characters: Array[CharacterResource] = []
@export var encounters: Array[EncounterResource] = []
@export var quests: Array[QuestResource] = []
@export var dialogues: Array[DeclarativeDialogueResource] = []
## 可选第一方地图清单（同时写入 base_definitions["rooms"] 与 compile_result.room_scenes）。
@export var maps: Array[MapEntryResource] = []
## 按模块或章节拆分引用的子内容束（自动拦截循环引用，菱形共享子包仅编译一次）。
## 使用 Array[Resource] + PROPERTY_HINT_TYPE_STRING 避免 Godot 4.8 自引用类型数组导致 GDScript 退出泄漏，同时保留 Inspector 下拉筛选。
@export_custom(PROPERTY_HINT_TYPE_STRING, "24/17:ContentBundleResource") var included_bundles: Array[Resource] = []


## 单向编译内容束及其子包为 L1 兼容定义字典与运行期映射表。
## - action_catalog: 可选；传入时当场校验全部对话/任务/遭遇动作的白名单与参数 Schema。
## - strict_references: 默认 false，缺失的跨类别字符串引用（item/quest/character）写入 warnings；
##   设为 true 时升级为编译错误并阻止产出。
func compile(action_catalog: ActionCatalog = null, strict_references: bool = false) -> AuthoringCompileResult:
	var definitions: Dictionary = {}
	for cat in ContentRegistry.CATEGORIES:
		definitions[String(cat)] = {}
	var bgm_streams: Dictionary = {}
	var room_scenes: Dictionary = {}
	var diagnostics: Array[Dictionary] = []
	var warnings: Array[Dictionary] = []
	var refs: Dictionary = {}
	var visiting: Dictionary = {}
	var visited: Dictionary = {}

	_compile_bundle_recursive(
		definitions,
		bgm_streams,
		room_scenes,
		diagnostics,
		refs,
		action_catalog,
		visiting,
		visited,
		0,
		""
	)

	# 跨类别字符串引用校验：默认记入 warnings，strict_references=true 时升级为硬错误
	for cat in ["items", "quests", "characters"]:
		var ref_list: Array = refs.get(cat, [])
		var defined_map: Dictionary = definitions.get(cat, {})
		for r in ref_list:
			var rd := r as Dictionary
			var target_id := String(rd.get("target_id", ""))
			if defined_map.has(target_id):
				continue
			var diag := {
				"resource_path": String(rd.get("resource_path", "")),
				"entry_id": String(rd.get("entry_id", "")),
				"field": String(rd.get("field", "")),
				"code": "UNRESOLVED_REFERENCE",
				"message": "引用了当前内容束中未定义的 %s 条目：%s" % [cat, target_id],
			}
			if strict_references:
				diagnostics.append(diag)
			else:
				warnings.append(diag)

	if not diagnostics.is_empty():
		return AuthoringCompileResult.failure(ERR_INVALID_DATA, diagnostics, warnings)

	return AuthoringCompileResult.success(definitions, {}, bgm_streams, room_scenes, warnings)


func _compile_bundle_recursive(
	definitions: Dictionary,
	bgm_streams: Dictionary,
	room_scenes: Dictionary,
	diagnostics: Array[Dictionary],
	refs: Dictionary,
	action_catalog: ActionCatalog,
	visiting: Dictionary,
	visited: Dictionary,
	depth: int,
	bundle_prefix: String
) -> void:
	var res_path := resource_path
	var prefix := (bundle_prefix + ".") if not bundle_prefix.is_empty() else ""

	if visiting.has(self):
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": res_path,
			"field": bundle_prefix if not bundle_prefix.is_empty() else "included_bundles",
			"code": "CYCLIC_BUNDLE_INCLUDE",
			"message": "内容束 included_bundles 存在循环引用，禁止编译。",
		})
		return

	if visited.has(self):
		return

	if depth > MAX_BUNDLE_DEPTH:
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": res_path,
			"field": bundle_prefix if not bundle_prefix.is_empty() else "included_bundles",
			"code": "BUNDLE_DEPTH_EXCEEDED",
			"message": "内容束嵌套深度超过上限（%d）。" % MAX_BUNDLE_DEPTH,
		})
		return

	visiting[self] = true

	# 先编译本包内声明的资源条目
	var items_map := definitions["items"] as Dictionary
	for idx in range(items.size()):
		var item_res := items[idx]
		var field := "%sitems[%d]" % [prefix, idx]
		if item_res == null:
			_add_null_diag(diagnostics, res_path, field, "NULL_ITEM_ENTRY", "items[%d] 为空。" % idx)
			continue
		var res := item_res.compile_to_dict(diagnostics, field)
		if bool(res["ok"]):
			var val := res["value"] as Dictionary
			var eid := String(val["id"])
			if items_map.has(eid):
				_add_dup_diag(diagnostics, item_res.resource_path if not item_res.resource_path.is_empty() else res_path, eid, field + ".id", "items")
			else:
				items_map[eid] = val

	var chars_map := definitions["characters"] as Dictionary
	for idx in range(characters.size()):
		var char_res := characters[idx]
		var field := "%scharacters[%d]" % [prefix, idx]
		if char_res == null:
			_add_null_diag(diagnostics, res_path, field, "NULL_CHARACTER_ENTRY", "characters[%d] 为空。" % idx)
			continue
		var res := char_res.compile_to_dict(diagnostics, field, refs)
		if bool(res["ok"]):
			var val := res["value"] as Dictionary
			var eid := String(val["id"])
			if chars_map.has(eid):
				_add_dup_diag(diagnostics, char_res.resource_path if not char_res.resource_path.is_empty() else res_path, eid, field + ".id", "characters")
			else:
				chars_map[eid] = val

	var encounters_map := definitions["encounters"] as Dictionary
	for idx in range(encounters.size()):
		var enc_res := encounters[idx]
		var field := "%sencounters[%d]" % [prefix, idx]
		if enc_res == null:
			_add_null_diag(diagnostics, res_path, field, "NULL_ENCOUNTER_ENTRY", "encounters[%d] 为空。" % idx)
			continue
		var res := enc_res.compile_entry(diagnostics, field, action_catalog, refs)
		if bool(res.get("ok", false)):
			var def := res["definition"] as Dictionary
			var eid := String(def["id"])
			var entry_path := enc_res.resource_path if not enc_res.resource_path.is_empty() else res_path
			if encounters_map.has(eid):
				_add_dup_diag(diagnostics, entry_path, eid, field + ".id", "encounters")
			else:
				encounters_map[eid] = def
				var bgm_bind := res["bgm_binding"] as Dictionary
				if not bgm_bind.is_empty():
					var bid: StringName = bgm_bind["bgm_id"] as StringName
					var stream: AudioStream = bgm_bind["stream"] as AudioStream
					if bgm_streams.has(bid) and bgm_streams[bid] != stream:
						diagnostics.append({
							"resource_path": entry_path,
							"entry_id": eid,
							"field": field + ".bgm_stream",
							"code": "CONFLICTING_BGM_STREAM",
							"message": "相同的 bgm_id（%s）绑定了不同的 AudioStream 实例。" % String(bid),
						})
					else:
						bgm_streams[bid] = stream

	var quests_map := definitions["quests"] as Dictionary
	for idx in range(quests.size()):
		var quest_res := quests[idx]
		var field := "%squests[%d]" % [prefix, idx]
		if quest_res == null:
			_add_null_diag(diagnostics, res_path, field, "NULL_QUEST_ENTRY", "quests[%d] 为空。" % idx)
			continue
		var res := quest_res.compile_to_dict(diagnostics, field, action_catalog, refs)
		if bool(res["ok"]):
			var val := res["value"] as Dictionary
			var eid := String(val["id"])
			if quests_map.has(eid):
				_add_dup_diag(diagnostics, quest_res.resource_path if not quest_res.resource_path.is_empty() else res_path, eid, field + ".id", "quests")
			else:
				quests_map[eid] = val

	var dialogues_map := definitions["dialogues"] as Dictionary
	for idx in range(dialogues.size()):
		var dlg_res := dialogues[idx]
		var field := "%sdialogues[%d]" % [prefix, idx]
		if dlg_res == null:
			_add_null_diag(diagnostics, res_path, field, "NULL_DIALOGUE_ENTRY", "dialogues[%d] 为空。" % idx)
			continue
		var res := dlg_res.compile_to_dict(diagnostics, field, action_catalog, refs)
		if bool(res["ok"]):
			var val := res["value"] as Dictionary
			var eid := String(val["id"])
			if dialogues_map.has(eid):
				_add_dup_diag(diagnostics, dlg_res.resource_path if not dlg_res.resource_path.is_empty() else res_path, eid, field + ".id", "dialogues")
			else:
				dialogues_map[eid] = val

	var rooms_map := definitions["rooms"] as Dictionary
	for idx in range(maps.size()):
		var map_res := maps[idx]
		var field := "%smaps[%d]" % [prefix, idx]
		if map_res == null:
			_add_null_diag(diagnostics, res_path, field, "NULL_MAP_ENTRY", "maps[%d] 为空。" % idx)
			continue
		var res := map_res.compile_entry(diagnostics, field)
		if bool(res.get("ok", false)):
			var def := res["definition"] as Dictionary
			var eid := String(def["id"])
			var entry_path := map_res.resource_path if not map_res.resource_path.is_empty() else res_path
			if rooms_map.has(eid):
				_add_dup_diag(diagnostics, entry_path, eid, field + ".map_id", "rooms")
			else:
				rooms_map[eid] = def
				room_scenes[eid] = res["scene_binding"]

	# 再递归编译 included_bundles 子包
	for idx in range(included_bundles.size()):
		var raw_sub := included_bundles[idx]
		var sub_field := "%sincluded_bundles[%d]" % [prefix, idx]
		if raw_sub == null:
			_add_null_diag(diagnostics, res_path, sub_field, "NULL_INCLUDED_BUNDLE", "included_bundles[%d] 为空。" % idx)
			continue
		if not (raw_sub is ContentBundleResource):
			diagnostics.append({
				"resource_path": res_path,
				"entry_id": res_path,
				"field": sub_field,
				"code": "INVALID_INCLUDED_BUNDLE_TYPE",
				"message": "included_bundles[%d] 必须为 ContentBundleResource。" % idx,
			})
			continue
		var sub := raw_sub as ContentBundleResource
		sub._compile_bundle_recursive(
			definitions,
			bgm_streams,
			room_scenes,
			diagnostics,
			refs,
			action_catalog,
			visiting,
			visited,
			depth + 1,
			sub_field
		)

	visiting.erase(self)
	visited[self] = true


static func _add_null_diag(
	diagnostics: Array[Dictionary],
	res_path: String,
	field: String,
	code: String,
	message: String
) -> void:
	diagnostics.append({
		"resource_path": res_path,
		"entry_id": "",
		"field": field,
		"code": code,
		"message": message,
	})


static func _add_dup_diag(
	diagnostics: Array[Dictionary],
	res_path: String,
	entry_id: String,
	field: String,
	category: String
) -> void:
	diagnostics.append({
		"resource_path": res_path,
		"entry_id": entry_id,
		"field": field,
		"code": "DUPLICATE_ENTRY_ID",
		"message": "类别 %s 中存在重复条目 ID：%s" % [category, entry_id],
	})
