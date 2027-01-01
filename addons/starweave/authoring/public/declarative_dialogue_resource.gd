# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name DeclarativeDialogueResource
extends Resource
## L4 第一方声明式对话定义资源（单向编译至 ContentRegistry "dialogues" 条目，供 L1 DeclarativeDialogueDriver 执行）。

## 稳定对话 ID（须满足 namespace:local_id，例如 "base:intro"）。
@export var id: String = ""
@export var nodes: Array[DialogueNodeResource] = []


## 单向编译为 L1 DeclarativeDialogueDriver 兼容字典，静态拦截空节点表、重复 node_id、断链与纯分支环路。
func compile_to_dict(
	diagnostics: Array[Dictionary],
	field_prefix: String = "",
	action_catalog: ActionCatalog = null,
	refs: Dictionary = {}
) -> Dictionary:
	var res_path := resource_path
	var prefix := (field_prefix + ".") if not field_prefix.is_empty() else ""
	var ok := true

	if not AuthoringCompileResult.is_valid_scoped_id(id):
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": id,
			"field": prefix + "id",
			"code": "INVALID_SCOPED_ID",
			"message": "对话 id 必须满足 namespace:local_id 格式：%s" % id,
		})
		ok = false

	if nodes.is_empty():
		diagnostics.append({
			"resource_path": res_path,
			"entry_id": id,
			"field": prefix + "nodes",
			"code": "EMPTY_DIALOGUE_NODES",
			"message": "对话至少需要包含 1 个节点。",
		})
		return {"ok": false, "value": {}}

	# 第一遍：收集所有合法 node_id 并拦截空节点、保留字与重复 ID
	var valid_node_ids: Dictionary = {}
	var node_field_by_id: Dictionary = {}
	for idx in range(nodes.size()):
		var node_res := nodes[idx]
		var node_field := "%snodes[%d]" % [prefix, idx]
		if node_res == null:
			diagnostics.append({
				"resource_path": res_path,
				"entry_id": id,
				"field": node_field,
				"code": "NULL_DIALOGUE_NODE",
				"message": "对话节点 nodes[%d] 为空。" % idx,
			})
			ok = false
			continue
		var nid := node_res.node_id
		if nid.is_empty() or nid.strip_edges() != nid or nid == "END":
			diagnostics.append({
				"resource_path": res_path,
				"entry_id": id,
				"field": node_field + ".node_id",
				"code": "INVALID_DIALOGUE_NODE_ID",
				"message": "对话节点 node_id 不能为空、不能含前后空白且不能使用保留名 END。",
			})
			ok = false
			continue
		if valid_node_ids.has(nid):
			diagnostics.append({
				"resource_path": res_path,
				"entry_id": id,
				"field": node_field + ".node_id",
				"code": "DUPLICATE_DIALOGUE_NODE_ID",
				"message": "对话中存在重复的 node_id：%s" % nid,
			})
			ok = false
			continue
		valid_node_ids[nid] = true
		node_field_by_id[nid] = node_field

	# 第二遍：编译全部非空节点并校验跳转目标、条件与白名单动作
	var compiled_nodes: Dictionary = {}
	var branch_edges: Dictionary = {}
	for idx in range(nodes.size()):
		var node_res := nodes[idx]
		if node_res == null:
			continue
		var node_field := "%snodes[%d]" % [prefix, idx]
		var compiled := node_res.compile_to_dict(
			diagnostics,
			res_path,
			id,
			node_field,
			valid_node_ids,
			action_catalog,
			refs
		)
		if not bool(compiled["ok"]):
			ok = false
			continue
		var nid := node_res.node_id
		if valid_node_ids.has(nid) and not compiled_nodes.has(nid):
			var node_dict := compiled["value"] as Dictionary
			compiled_nodes[nid] = node_dict
			if String(node_dict.get("type", "")) == "branch":
				var targets: Array[String] = []
				var then_t := String(node_dict.get("then", ""))
				var else_t := String(node_dict.get("else", ""))
				if not then_t.is_empty() and then_t != "END":
					targets.append(then_t)
				if not else_t.is_empty() and else_t != "END" and else_t != then_t:
					targets.append(else_t)
				branch_edges[nid] = targets

	# 第三遍：静态检测纯 branch 节点构成的无限跳转环（branch 不执行动作，入环必触发运行期 ERR_TIMEOUT）
	if not branch_edges.is_empty():
		var visit_state: Dictionary = {}
		for bid in branch_edges:
			if int(visit_state.get(bid, 0)) == 0:
				if _has_branch_cycle(String(bid), branch_edges, visit_state):
					diagnostics.append({
						"resource_path": res_path,
						"entry_id": id,
						"field": String(node_field_by_id.get(bid, prefix + "nodes")),
						"code": "CYCLIC_BRANCH_NODES",
						"message": "分支节点 %s 存在纯分支循环跳转，运行时必定超时。" % String(bid),
					})
					ok = false
					break

	if not ok:
		return {"ok": false, "value": {}}

	return {
		"ok": true,
		"value": {
			"id": id,
			"nodes": compiled_nodes,
		},
	}


static func _has_branch_cycle(node_id: String, branch_edges: Dictionary, visit_state: Dictionary) -> bool:
	visit_state[node_id] = 1
	var targets: Array = branch_edges.get(node_id, [])
	for target in targets:
		var tid := String(target)
		if not branch_edges.has(tid):
			continue
		var st := int(visit_state.get(tid, 0))
		if st == 1:
			return true
		if st == 0 and _has_branch_cycle(tid, branch_edges, visit_state):
			return true
	visit_state[node_id] = 2
	return false
