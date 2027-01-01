# SPDX-License-Identifier: AGPL-3.0-only
# 本文件为 Starweave · 星织 第一方源码，适用 GNU AGPL-3.0-only 及根目录
# LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
extends RefCounted
## UTF-8 JSON 存档信封编解码器与规范化 SHA-256 防损校验器。
## 明确区分完整性防损（integrity_only）与密码学防篡改，杜绝静默降级、未知字段绕过与非安全整数漂移。

const ENVELOPE_VERSION := 1
const CHECKSUM_ALG := "sha256"
const CHECKSUM_SCOPE := "integrity_only"
const KIND_SLOT := "slot"
const KIND_META := "meta_profile"
const MAX_JSON_DEPTH := 32
const MAX_JSON_NODES := 65536
const MAX_ENVELOPE_BYTES := 16 * 1024 * 1024
const MAX_SAFE_JSON_INT := 9007199254740991
const MIN_SAFE_JSON_INT := -9007199254740991

const _EXPECTED_ENVELOPE_KEYS := {
	"envelope_version": true,
	"kind": true,
	"schema_version": true,
	"checksum_alg": true,
	"checksum_scope": true,
	"checksum": true,
	"datapacks": true,
	"payload": true,
}

const _EXPECTED_PACK_RECORD_KEYS := {
	"id": true,
	"version": true,
	"content_sha256": true,
}


static func encode_envelope(
	kind: String,
	schema_version: int,
	datapacks: Array[Dictionary],
	payload: Dictionary
) -> Dictionary:
	if (kind != KIND_SLOT and kind != KIND_META) or schema_version < 1 or schema_version > MAX_SAFE_JSON_INT:
		return {"ok": false, "error": ERR_INVALID_PARAMETER, "bytes": PackedByteArray()}

	var clean_packs := _validate_datapacks_array(datapacks)
	if not bool(clean_packs.get("ok", false)):
		return {"ok": false, "error": ERR_INVALID_DATA, "bytes": PackedByteArray()}

	var body_obj := {
		"envelope_version": ENVELOPE_VERSION,
		"kind": kind,
		"schema_version": schema_version,
		"datapacks": clean_packs["value"],
		"payload": payload,
	}
	var canonical := serialize_canonical_json(body_obj)
	if not bool(canonical.get("ok", false)):
		return {"ok": false, "error": ERR_INVALID_DATA, "bytes": PackedByteArray()}

	var checksum := compute_sha256_text(String(canonical["text"]))
	var full_envelope := {
		"envelope_version": ENVELOPE_VERSION,
		"kind": kind,
		"schema_version": schema_version,
		"checksum_alg": CHECKSUM_ALG,
		"checksum_scope": CHECKSUM_SCOPE,
		"checksum": checksum,
		"datapacks": clean_packs["value"],
		"payload": payload,
	}
	var full_serial := serialize_canonical_json(full_envelope)
	if not bool(full_serial.get("ok", false)):
		return {"ok": false, "error": ERR_INVALID_DATA, "bytes": PackedByteArray()}

	var bytes := (String(full_serial["text"]) + "\n").to_utf8_buffer()
	if bytes.size() > MAX_ENVELOPE_BYTES:
		return {"ok": false, "error": ERR_OUT_OF_MEMORY, "bytes": PackedByteArray()}
	return {"ok": true, "error": OK, "bytes": bytes, "checksum": checksum}


static func decode_and_verify(raw_bytes: PackedByteArray, expected_kind: String) -> Dictionary:
	if raw_bytes.is_empty() or raw_bytes.size() > MAX_ENVELOPE_BYTES:
		return {"ok": false, "error": ERR_FILE_CORRUPT, "envelope": {}}
	# 严格 UTF-8 校验：禁止 NUL 字节与任意非法 UTF-8 序列
	if raw_bytes.has(0):
		return {"ok": false, "error": ERR_FILE_CORRUPT, "envelope": {}}
	var text := raw_bytes.get_string_from_utf8()
	if text.is_empty() or text.to_utf8_buffer() != raw_bytes:
		return {"ok": false, "error": ERR_FILE_CORRUPT, "envelope": {}}

	var parser := JSON.new()
	if parser.parse(text) != OK:
		return {"ok": false, "error": ERR_FILE_CORRUPT, "envelope": {}}
	var parsed: Variant = parser.data
	if not (parsed is Dictionary):
		return {"ok": false, "error": ERR_FILE_CORRUPT, "envelope": {}}
	var env: Dictionary = parsed

	# 严格匹配顶层 8 个预期键，拒绝任何额外未签名字段或缺失字段
	if env.size() != _EXPECTED_ENVELOPE_KEYS.size():
		return {"ok": false, "error": ERR_FILE_CORRUPT, "envelope": {}}
	for k in env:
		if not (k is String) or not _EXPECTED_ENVELOPE_KEYS.has(String(k)):
			return {"ok": false, "error": ERR_FILE_CORRUPT, "envelope": {}}

	if _as_exact_int(env["envelope_version"], -1) != ENVELOPE_VERSION:
		return {"ok": false, "error": ERR_FILE_CORRUPT, "envelope": {}}
	if not (env["kind"] is String) or String(env["kind"]) != expected_kind:
		return {"ok": false, "error": ERR_FILE_CORRUPT, "envelope": {}}
	if not (env["checksum_alg"] is String) or String(env["checksum_alg"]) != CHECKSUM_ALG:
		return {"ok": false, "error": ERR_FILE_CORRUPT, "envelope": {}}
	if not (env["checksum_scope"] is String) or String(env["checksum_scope"]) != CHECKSUM_SCOPE:
		return {"ok": false, "error": ERR_FILE_CORRUPT, "envelope": {}}

	var schema_ver := _as_exact_int(env["schema_version"], -1)
	if schema_ver < 1:
		return {"ok": false, "error": ERR_FILE_CORRUPT, "envelope": {}}

	var recorded_checksum_raw: Variant = env["checksum"]
	if not (recorded_checksum_raw is String) or not _is_hex64(String(recorded_checksum_raw)):
		return {"ok": false, "error": ERR_FILE_CORRUPT, "envelope": {}}
	var recorded_checksum := String(recorded_checksum_raw)

	var packs_raw: Variant = env["datapacks"]
	if not (packs_raw is Array):
		return {"ok": false, "error": ERR_FILE_CORRUPT, "envelope": {}}
	var clean_packs := _validate_datapacks_array(packs_raw)
	if not bool(clean_packs.get("ok", false)):
		return {"ok": false, "error": ERR_FILE_CORRUPT, "envelope": {}}

	var payload_raw: Variant = env["payload"]
	if not (payload_raw is Dictionary):
		return {"ok": false, "error": ERR_FILE_CORRUPT, "envelope": {}}

	var norm_payload := _normalize_json_value(payload_raw, 0, [MAX_JSON_NODES])
	if not bool(norm_payload.get("ok", false)) or not (norm_payload["value"] is Dictionary):
		return {"ok": false, "error": ERR_FILE_CORRUPT, "envelope": {}}

	var body_obj := {
		"envelope_version": ENVELOPE_VERSION,
		"kind": expected_kind,
		"schema_version": schema_ver,
		"datapacks": clean_packs["value"],
		"payload": norm_payload["value"],
	}
	var canonical := serialize_canonical_json(body_obj)
	if not bool(canonical.get("ok", false)):
		return {"ok": false, "error": ERR_FILE_CORRUPT, "envelope": {}}

	var actual_checksum := compute_sha256_text(String(canonical["text"]))
	if actual_checksum != recorded_checksum:
		return {"ok": false, "error": ERR_FILE_CORRUPT, "envelope": {}}

	return {
		"ok": true,
		"error": OK,
		"envelope": {
			"envelope_version": ENVELOPE_VERSION,
			"kind": expected_kind,
			"schema_version": schema_ver,
			"checksum": actual_checksum,
			"datapacks": clean_packs["value"],
			"payload": norm_payload["value"],
		},
	}


static func compute_sha256_text(text: String) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	var buf := text.to_utf8_buffer()
	if not buf.is_empty():
		ctx.update(buf)
	return ctx.finish().hex_encode()


static func serialize_canonical_json(value: Variant) -> Dictionary:
	var budget: Array[int] = [MAX_JSON_NODES]
	var norm := _normalize_json_value(value, 0, budget)
	if not bool(norm.get("ok", false)):
		return {"ok": false, "text": ""}
	var out: PackedStringArray = PackedStringArray()
	_write_canonical(norm["value"], out)
	return {"ok": true, "text": "".join(out)}


static func _normalize_json_value(value: Variant, depth: int, budget: Array[int]) -> Dictionary:
	if depth > MAX_JSON_DEPTH:
		return {"ok": false, "value": null}
	budget[0] -= 1
	if budget[0] < 0:
		return {"ok": false, "value": null}
	match typeof(value):
		TYPE_NIL, TYPE_BOOL, TYPE_STRING:
			return {"ok": true, "value": value}
		TYPE_INT:
			var n: int = value
			if n < MIN_SAFE_JSON_INT or n > MAX_SAFE_JSON_INT:
				return {"ok": false, "value": null}
			return {"ok": true, "value": n}
		TYPE_FLOAT:
			return LocationRecord.canonicalize_json_float(float(value))
		TYPE_ARRAY:
			var arr_out: Array = []
			for item in (value as Array):
				var sub := _normalize_json_value(item, depth + 1, budget)
				if not bool(sub.get("ok", false)):
					return {"ok": false, "value": null}
				arr_out.append(sub["value"])
			return {"ok": true, "value": arr_out}
		TYPE_DICTIONARY:
			var dict_out: Dictionary = {}
			for k in (value as Dictionary):
				if not (k is String):
					return {"ok": false, "value": null}
				var sub := _normalize_json_value(value[k], depth + 1, budget)
				if not bool(sub.get("ok", false)):
					return {"ok": false, "value": null}
				dict_out[String(k)] = sub["value"]
			return {"ok": true, "value": dict_out}
		_:
			return {"ok": false, "value": null}


static func _write_canonical(value: Variant, out: PackedStringArray) -> void:
	match typeof(value):
		TYPE_NIL:
			out.append("null")
		TYPE_BOOL:
			out.append("true" if bool(value) else "false")
		TYPE_INT:
			out.append(str(int(value)))
		TYPE_FLOAT:
			out.append(JSON.stringify(float(value)))
		TYPE_STRING:
			out.append(JSON.stringify(String(value)))
		TYPE_ARRAY:
			var arr: Array = value
			out.append("[")
			for i in range(arr.size()):
				if i > 0:
					out.append(",")
				_write_canonical(arr[i], out)
			out.append("]")
		TYPE_DICTIONARY:
			var d: Dictionary = value
			var keys: Array[String] = []
			for k in d:
				keys.append(String(k))
			keys.sort()
			out.append("{")
			for i in range(keys.size()):
				if i > 0:
					out.append(",")
				var ks := keys[i]
				out.append(JSON.stringify(ks))
				out.append(":")
				_write_canonical(d[ks], out)
			out.append("}")


static func _validate_datapacks_array(items: Array) -> Dictionary:
	var out: Array[Dictionary] = []
	var seen_ids: Dictionary = {}
	for item in items:
		if not (item is Dictionary):
			return {"ok": false, "value": []}
		var d: Dictionary = item
		if d.size() != _EXPECTED_PACK_RECORD_KEYS.size():
			return {"ok": false, "value": []}
		for dk in d:
			if not (dk is String) or not _EXPECTED_PACK_RECORD_KEYS.has(String(dk)):
				return {"ok": false, "value": []}
		var pid_raw: Variant = d["id"]
		var ver_raw: Variant = d["version"]
		var sha_raw: Variant = d["content_sha256"]
		if not (pid_raw is String) or not _is_valid_namespace(String(pid_raw)):
			return {"ok": false, "value": []}
		var pid := String(pid_raw)
		if seen_ids.has(pid):
			return {"ok": false, "value": []}
		if not (ver_raw is String) or not _is_valid_semver(String(ver_raw)):
			return {"ok": false, "value": []}
		if not (sha_raw is String) or not _is_hex64(String(sha_raw)):
			return {"ok": false, "value": []}
		seen_ids[pid] = true
		out.append({
			"id": pid,
			"version": String(ver_raw),
			"content_sha256": String(sha_raw),
		})
	return {"ok": true, "value": out}


static func _is_valid_namespace(text: String) -> bool:
	if text.length() < 2 or text.length() > 48:
		return false
	var first := text.unicode_at(0)
	if first < 97 or first > 122:
		return false
	for idx in range(1, text.length()):
		var c := text.unicode_at(idx)
		var ok := (c >= 97 and c <= 122) or (c >= 48 and c <= 57) or c == 95 or c == 45
		if not ok:
			return false
	return true


static func _is_valid_semver(ver: String) -> bool:
	var parts := ver.split(".")
	if parts.size() != 3:
		return false
	for part in parts:
		if part.is_empty() or part.length() > 9 or (part.length() > 1 and part.begins_with("0")):
			return false
		for idx in range(part.length()):
			var c := part.unicode_at(idx)
			if c < 48 or c > 57:
				return false
	return true


static func _is_hex64(text: String) -> bool:
	if text.length() != 64:
		return false
	for idx in range(64):
		var c := text.unicode_at(idx)
		var ok := (c >= 48 and c <= 57) or (c >= 97 and c <= 102)
		if not ok:
			return false
	return true


static func _as_exact_int(value: Variant, fallback: int) -> int:
	if value is int:
		return value if (value >= MIN_SAFE_JSON_INT and value <= MAX_SAFE_JSON_INT) else fallback
	if value is float:
		var f: float = value
		if is_nan(f) or is_inf(f) or floor(f) != f or absf(f) > float(MAX_SAFE_JSON_INT):
			return fallback
		return int(f)
	return fallback
