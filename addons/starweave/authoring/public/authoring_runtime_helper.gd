# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
class_name AuthoringRuntimeHelper
extends RefCounted
## L4 无状态创作运行期衔接辅助工具（纯静态函数，零全局状态，不修改 L0–L3 或 GameRuntime）。
## 坚持以 ContentRegistry 为单一真值源，使第一方内容与后续玩家内容包覆写自动走同一读取链路。


## 从 ContentRegistry "characters" 条目实例化全新 CharacterRecord（失败返回 null，与原资源彻底解耦）。
static func build_character_record(registry: ContentRegistry, character_id: String) -> CharacterRecord:
	if registry == null or character_id.is_empty() or not registry.has_entry("characters", character_id):
		return null
	var entry := registry.get_entry("characters", character_id)
	var parsed := CharacterRecord.from_dict(entry)
	if not bool(parsed.get("ok", false)):
		return null
	var rec := parsed["record"] as CharacterRecord
	if rec == null or rec.id != character_id:
		return null
	return rec
