## Comment- and string-aware GDScript source scanning for signals, connections, emits, and functions.
##
## Provides the GDScript equivalent of the proposed MCP tools:
## - [method strip_comments]: produces comment/string-free source for accurate regex matching
## - [method find_signal_declarations]: all [code]signal foo[/code] declarations
## - [method find_connections]: all [code].connect()[/code] calls
## - [method find_emits]: all [code].emit()[/code] and [code]emit_signal()[/code] calls
## - [method find_function_declarations]: all [code]func name()[/code] definitions
## - [method find_tscn_connections]: all [code][connection][/code] blocks in .tscn files
##
## All scanning operates on a character-state view of the source so inline comments,
## ordinary strings, triple-quoted strings, and escaped quotes cannot produce false
## positives. Newlines are always preserved so line numbers stay accurate.
class_name SignalSourceTools
extends RefCounted


const SOURCE_GDSCRIPT: String = "gdscript"
const SOURCE_TSCN: String = "tscn"

const _STATE_CODE: int = 0
const _STATE_LINE_COMMENT: int = 1
const _STATE_STRING_SINGLE: int = 2
const _STATE_STRING_DOUBLE: int = 3
const _STATE_TRIPLE_SINGLE: int = 4
const _STATE_TRIPLE_DOUBLE: int = 5

const _TARGET_PATTERN: String = (
	"(?:self\\.(?<self_target>\\w+)(?:\\.bind\\s*\\([^)]*\\))?" +
	"|Callable\\s*\\(\\s*(?:self\\s*,\\s*)?[\"'](?<callable_target>\\w+)[\"']\\s*\\)(?:\\.bind\\s*\\([^)]*\\))?" +
	"|(?<qual_receiver>\\w+)\\.(?<qual_target>\\w+)(?:\\.bind\\s*\\([^)]*\\))?" +
	"|(?<plain_target>\\w+)(?:\\.bind\\s*\\([^)]*\\))?)"
)

const _TARGET_PATTERN_WITH_STRING: String = (
	"(?:self\\.(?<self_target>\\w+)(?:\\.bind\\s*\\([^)]*\\))?" +
	"|Callable\\s*\\(\\s*(?:self\\s*,\\s*)?[\"'](?<callable_target>\\w+)[\"']\\s*\\)(?:\\.bind\\s*\\([^)]*\\))?" +
	"|(?<qual_receiver>\\w+)\\.(?<qual_target>\\w+)(?:\\.bind\\s*\\([^)]*\\))?" +
	"|[\"'](?<string_target>\\w+)[\"']" +
	"|(?<plain_target>\\w+)(?:\\.bind\\s*\\([^)]*\\))?)"
)


func _init() -> void:
	_decl_re = RegEx.create_from_string("signal\\s+(?<name>\\w+)(?:\\s*\\((?<params>[^)]*)\\))?")
	_dot_emit_re = RegEx.create_from_string("(?<signal_name>\\w+)\\.emit\\s*\\(")
	_emit_signal_re = RegEx.create_from_string(
		"emit_signal\\s*\\(\\s*(?:\"(?<signal_name>[^\"]+)\"|'(?<signal_str>[^']+)')"
	)
	_dot_connect_re = RegEx.create_from_string(
		"(?<signal_name>\\w+)\\.connect\\s*\\(\\s*" + _TARGET_PATTERN
	)
	_string_connect_re = RegEx.create_from_string(
		"connect\\s*\\(\\s*[\"'](?<signal_str>[^\"']+)[\"']\\s*,\\s*" + _TARGET_PATTERN_WITH_STRING
	)
	_func_decl_re = RegEx.create_from_string("func\\s+(?<name>\\w+)\\s*\\(")
	_tscn_attr_re = RegEx.create_from_string(
		"(?<key>\\w+)\\s*=\\s*(?:\"(?<dq>[^\"]*)\"|'(?<sq>[^']*)'|(?<bare>\\[[^\\]]*\\]|[^\\s\\]]+))"
	)


var _decl_re: RegEx
var _dot_emit_re: RegEx
var _emit_signal_re: RegEx
var _dot_connect_re: RegEx
var _string_connect_re: RegEx
var _func_decl_re: RegEx
var _tscn_attr_re: RegEx


# ── Public API (mirrors proposed MCP tools) ────────────────────────


## Strips comments and string literals from GDScript source.
## Handles [code]#[/code] comments, [code]"..."[/code], [code]'...'[/code],
## [code]"""..."""[/code], [code]'''...'''[/code], and backslash escapes.
## Non-newline characters are replaced with spaces, preserving line numbering.
## [return] {source: String, blanked_lines: int, total_lines: int}
func strip_comments(source: String) -> Dictionary:
	var masked: Dictionary = _mask_source(source, true, false)
	return {
		"source": String(masked.get("source", "")),
		"blanked_lines": int(masked.get("blanked_lines", 0)),
		"total_lines": int(masked.get("total_lines", 0))
	}


## Reads a file and returns comment/string-stripped source.
func strip_comments_from_file(path: String) -> Dictionary:
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"source": "", "blanked_lines": 0, "total_lines": 0, "error": "Cannot open: %s" % path}
	var source: String = f.get_as_text()
	f.close()
	return strip_comments(source)


## Finds all signal declarations in GDScript source.
## Comments and strings are ignored even when the caller passes raw source.
## [return] Array of {name, params, line}
func find_signal_declarations(stripped_source: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var prepared: Dictionary = _prepare_code(stripped_source)
	var scan_source: String = String(prepared.get("source", ""))
	var spans: Array = prepared.get("spans", [])
	var starts: PackedInt32Array = prepared.get("starts", PackedInt32Array())
	var matches: Array[RegExMatch] = _decl_re.search_all(scan_source)
	for match: RegExMatch in matches:
		if _in_spans(spans, match.get_start()):
			continue
		var name: String = match.get_string("name")
		if name.is_empty():
			continue
		var params: String = match.get_string("params") if "params" in match.names else ""
		result.append({
			"name": name,
			"params": params,
			"line": _line_from_index(starts, match.get_start())
		})
	return result


## Finds all .emit() and emit_signal() calls in GDScript source.
## Comments and strings are ignored even when the caller passes raw source.
## [return] Array of {signal_name, line, is_emit_signal: bool}
func find_emits(stripped_source: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var prepared: Dictionary = _prepare_code(stripped_source)
	var scan_source: String = String(prepared.get("source", ""))
	var spans: Array = prepared.get("spans", [])
	var starts: PackedInt32Array = prepared.get("starts", PackedInt32Array())

	var matches: Array[RegExMatch] = _dot_emit_re.search_all(scan_source)
	for match: RegExMatch in matches:
		if _in_spans(spans, match.get_start()):
			continue
		var signal_name: String = match.get_string("signal_name")
		if signal_name.is_empty():
			continue
		var entry: Dictionary = {
			"signal_name": signal_name,
			"line": _line_from_index(starts, match.get_start()),
			"is_emit_signal": false
		}
		if _has_external_source(scan_source, match.get_start()):
			entry["external_source"] = true
		result.append(entry)

	matches = _emit_signal_re.search_all(scan_source)
	for match: RegExMatch in matches:
		if _in_spans(spans, match.get_start()):
			continue
		var signal_name: String = match.get_string("signal_name")
		if signal_name.is_empty():
			signal_name = match.get_string("signal_str")
		if signal_name.is_empty():
			continue
		var entry: Dictionary = {
			"signal_name": signal_name,
			"line": _line_from_index(starts, match.get_start()),
			"is_emit_signal": true
		}
		if _has_external_source(scan_source, match.get_start()):
			entry["external_source"] = true
		result.append(entry)

	return result


## Finds all .connect() calls in GDScript source.
## Supports unqualified, [code]self[/code]-qualified, [code].bind()[/code],
## [code]Callable(...)[/code], and both quoted forms of [code]connect("sig", ...)[/code].
## [return] Array of {signal_name, target_method, line} plus additive
## [code]receiver[/code] and [code]is_callable[/code] keys when applicable.
func find_connections(stripped_source: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var prepared: Dictionary = _prepare_code(stripped_source)
	var scan_source: String = String(prepared.get("source", ""))
	var spans: Array = prepared.get("spans", [])
	var starts: PackedInt32Array = prepared.get("starts", PackedInt32Array())

	var matches: Array[RegExMatch] = _dot_connect_re.search_all(scan_source)
	for match: RegExMatch in matches:
		if _in_spans(spans, match.get_start()):
			continue
		var signal_name: String = match.get_string("signal_name")
		if signal_name.is_empty():
			continue
		_append_connection(result, signal_name, match, starts, scan_source)

	matches = _string_connect_re.search_all(scan_source)
	for match: RegExMatch in matches:
		if _in_spans(spans, match.get_start()):
			continue
		var signal_name: String = match.get_string("signal_str")
		if signal_name.is_empty():
			continue
		_append_connection(result, signal_name, match, starts, scan_source)

	return result


## Finds all function declarations in GDScript source.
## [return] Array of {name, line}
func find_function_declarations(stripped_source: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var prepared: Dictionary = _prepare_code(stripped_source)
	var scan_source: String = String(prepared.get("source", ""))
	var spans: Array = prepared.get("spans", [])
	var starts: PackedInt32Array = prepared.get("starts", PackedInt32Array())
	var matches: Array[RegExMatch] = _func_decl_re.search_all(scan_source)
	for match: RegExMatch in matches:
		if _in_spans(spans, match.get_start()):
			continue
		var name: String = match.get_string("name")
		if name.is_empty():
			continue
		result.append({
			"name": name,
			"line": _line_from_index(starts, match.get_start())
		})
	return result


## Finds all [connection] blocks in .tscn source.
## Parses each attribute pair generically, so attribute order does not matter.
## [return] Array of {signal_name, target_method, from_node, to_node, line, source}
## plus additive [code]flags[/code] and [code]binds[/code] keys when present.
func find_tscn_connections(source: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var starts: PackedInt32Array = _build_line_starts(source)
	var blocks: Array[Vector2i] = _find_tscn_blocks(source)
	for block: Vector2i in blocks:
		var block_text: String = source.substr(block.x, block.y - block.x)
		var attrs: Dictionary = _parse_tscn_attributes(block_text)
		var signal_name: String = String(attrs.get("signal", ""))
		if signal_name.is_empty():
			continue
		var entry: Dictionary = {
			"signal_name": signal_name,
			"target_method": String(attrs.get("method", "?")),
			"from_node": String(attrs.get("from", "?")),
			"to_node": String(attrs.get("to", "?")),
			"line": _line_from_index(starts, block.x),
			"source": SOURCE_TSCN
		}
		if attrs.has("flags"):
			var flags_raw: String = String(attrs.get("flags", ""))
			entry["flags"] = int(flags_raw) if flags_raw.is_valid_int() else flags_raw
		if attrs.has("binds"):
			entry["binds"] = String(attrs.get("binds", ""))
		result.append(entry)
	return result


# ── File-level operations ──────────────────────────────────────────


## Scans a single file for all signal-related code.
## Auto-detects file type (.gd or .tscn) and applies appropriate scanning.
func scan_file(path: String) -> Dictionary:
	var result: Dictionary = {
		"path": path,
		"type": "",
		"declared": [],
		"connections": [],
		"emits": [],
		"functions": [],
		"errors": [],
		"line_count": 0,
		"comment_lines_blanked": 0
	}

	var file_type: String = _detect_file_type(path)
	if file_type.is_empty():
		result["errors"].append({"line": 0, "message": "Unsupported file type: %s" % path})
		return result
	result["type"] = file_type

	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		result["errors"].append({"line": 0, "message": "Cannot open file: %s" % path})
		return result

	var source: String = f.get_as_text()
	f.close()

	if source.is_empty():
		return result

	var lines: PackedStringArray = source.split("\n")
	result["line_count"] = lines.size()

	if file_type == SOURCE_GDSCRIPT:
		var comment_mask: Dictionary = _mask_source(source, false, false)
		result["comment_lines_blanked"] = int(comment_mask.get("blanked_lines", 0))
		result["declared"] = _decorate(find_signal_declarations(source), path)
		result["emits"] = _decorate(find_emits(source), path)
		result["connections"] = _decorate(find_connections(source), path)
		result["functions"] = _decorate(find_function_declarations(source), path)
	elif file_type == SOURCE_TSCN:
		var tscn_conns: Array[Dictionary] = find_tscn_connections(source)
		for conn: Dictionary in tscn_conns:
			conn["file"] = path
			conn["source"] = SOURCE_TSCN
		result["connections"] = tscn_conns

	return result


## Scans the entire project recursively.
func scan_project() -> Dictionary:
	return _scan_directory("res://", true)


## Scans a specific directory.
func scan_directory(dir_path: String, recursive: bool = true) -> Dictionary:
	return _scan_directory(dir_path, recursive)


# ── Internal ───────────────────────────────────────────────────────


func _scan_directory(dir_path: String, recursive: bool, result: Dictionary = {}) -> Dictionary:
	if result.is_empty():
		result = {
			"dir_path": dir_path,
			"file_count": 0,
			"scan_count": 0,
			"files": [],
			"errors": []
		}

	var dir: DirAccess = DirAccess.open(dir_path)
	if dir == null:
		result["errors"].append("Cannot open directory: %s" % dir_path)
		return result

	dir.list_dir_begin()
	var entry: String = dir.get_next()
	while not entry.is_empty():
		if entry.begins_with("."):
			entry = dir.get_next()
			continue

		var full_path: String = "%s%s%s" % [dir_path, "/" if not dir_path.ends_with("/") else "", entry]

		if dir.current_is_dir():
			if recursive:
				_scan_directory(full_path, true, result)
		else:
			result["file_count"] += 1
			var file_type: String = _detect_file_type(entry)
			if not file_type.is_empty():
				var scan: Dictionary = scan_file(full_path)
				result["files"].append(scan)
				result["scan_count"] += 1

		entry = dir.get_next()
	dir.list_dir_end()

	return result


func _detect_file_type(path: String) -> String:
	var lower: String = path.to_lower()
	if lower.ends_with(".gd"):
		return SOURCE_GDSCRIPT
	if lower.ends_with(".tscn"):
		return SOURCE_TSCN
	return ""


## Returns the 1-based line number for a byte position using a binary search.
func _line_at(source: String, byte_position: int) -> int:
	return _line_from_index(_build_line_starts(source), byte_position)


func _build_line_starts(source: String) -> PackedInt32Array:
	var starts: PackedInt32Array = PackedInt32Array()
	starts.append(0)
	for i: int in range(source.length()):
		if source[i] == "\n":
			starts.append(i + 1)
	return starts


func _line_from_index(starts: PackedInt32Array, position: int) -> int:
	var low: int = 0
	var high: int = starts.size() - 1
	while low <= high:
		var mid: int = (low + high) / 2
		if starts[mid] <= position:
			low = mid + 1
		else:
			high = mid - 1
	return high + 1


func _prepare_code(source: String) -> Dictionary:
	var masked: Dictionary = _mask_source(source, false, true)
	return {
		"source": String(masked.get("source", "")),
		"spans": masked.get("string_spans", []),
		"starts": _build_line_starts(source)
	}


## Finds an explicit source qualifier before a signal or legacy call.
## An unqualified reference and a direct self qualifier are local.
func _has_external_source(source: String, start: int) -> bool:
	var index: int = start - 1
	while index >= 0 and source[index] in [" ", "\t"]:
		index -= 1
	if index < 0 or source[index] != ".":
		return false

	index -= 1
	while index >= 0 and source[index] in [" ", "\t"]:
		index -= 1
	var end: int = index + 1
	while index >= 0 and _is_identifier_char(source[index]):
		index -= 1
	if source.substr(index + 1, end - index - 1) != "self":
		return true
	while index >= 0 and source[index] in [" ", "\t"]:
		index -= 1
	return index >= 0 and source[index] == "."


func _append_connection(
	result: Array[Dictionary], signal_name: String, match: RegExMatch,
	starts: PackedInt32Array, source: String
) -> void:
	var target: String = ""
	var receiver: String = ""
	var is_callable: bool = false

	target = match.get_string("self_target")
	if not target.is_empty():
		receiver = "self"
	else:
		target = match.get_string("callable_target")
		if not target.is_empty():
			is_callable = true
		else:
			target = match.get_string("qual_target")
			if not target.is_empty():
				receiver = match.get_string("qual_receiver")
			else:
				target = match.get_string("string_target")
				if target.is_empty():
					target = match.get_string("plain_target")

	var entry: Dictionary = {
		"signal_name": signal_name,
		"target_method": target if not target.is_empty() else "?",
		"line": _line_from_index(starts, match.get_start())
	}
	if _has_external_source(source, match.get_start()):
		entry["external_source"] = true
	if not receiver.is_empty():
		entry["receiver"] = receiver
	if is_callable:
		entry["is_callable"] = true
	result.append(entry)


func _find_tscn_blocks(source: String) -> Array[Vector2i]:
	var blocks: Array[Vector2i] = []
	var total: int = source.length()
	var search_from: int = 0
	while search_from < total:
		var start: int = source.find("[connection", search_from)
		if start == -1:
			break
		var after: int = start + "[connection".length()
		if after < total and _is_identifier_char(source[after]):
			search_from = after
			continue

		var depth: int = 0
		var quote: String = ""
		var i: int = start
		while i < total:
			var c: String = source[i]
			if not quote.is_empty():
				if c == "\\":
					i += 2
					continue
				if c == quote:
					quote = ""
				i += 1
				continue
			if c == "\"" or c == "'":
				quote = c
				i += 1
				continue
			if c == "[":
				depth += 1
			elif c == "]":
				depth -= 1
				if depth == 0:
					i += 1
					break
			i += 1
		blocks.append(Vector2i(start, i))
		search_from = i
	return blocks


func _is_identifier_char(character: String) -> bool:
	if character.is_empty():
		return false
	if character == "_":
		return true
	var code: int = character.unicode_at(0)
	return (code >= 48 and code <= 57) or (code >= 65 and code <= 90) or (code >= 97 and code <= 122)


func _parse_tscn_attributes(block: String) -> Dictionary:
	var attrs: Dictionary = {}
	var matches: Array[RegExMatch] = _tscn_attr_re.search_all(block)
	for match: RegExMatch in matches:
		var key: String = match.get_string("key")
		if key.is_empty():
			continue
		var value: String = match.get_string("dq")
		if value.is_empty():
			value = match.get_string("sq")
		if value.is_empty():
			value = match.get_string("bare")
		attrs[key] = value
	return attrs


func _in_spans(spans: Array, position: int) -> bool:
	for span: Vector2i in spans:
		if position >= span.x and position < span.y:
			return true
	return false


func _has_triple(source: String, position: int, quote: String) -> bool:
	if position + 2 >= source.length():
		return false
	return source[position] == quote and source[position + 1] == quote and source[position + 2] == quote


func _masked_char(character: String, mask_strings: bool) -> String:
	return " " if mask_strings else character


func _mask_source(source: String, mask_strings: bool, collect_spans: bool) -> Dictionary:
	var out: PackedStringArray = PackedStringArray()
	var changed_lines: Dictionary = {}
	var spans: Array[Vector2i] = []
	var state: int = _STATE_CODE
	var string_start: int = -1
	var line: int = 1
	var total: int = source.length()
	var i: int = 0

	while i < total:
		var c: String = source[i]

		if c == "\n":
			out.append("\n")
			line += 1
			i += 1
			continue

		if state == _STATE_LINE_COMMENT:
			out.append(" ")
			changed_lines[line] = true
			i += 1
			continue

		if state == _STATE_CODE:
			if c == "#":
				state = _STATE_LINE_COMMENT
				out.append(" ")
				changed_lines[line] = true
				i += 1
				continue
			if c == "\"":
				if collect_spans:
					string_start = i
				if _has_triple(source, i, "\""):
					state = _STATE_TRIPLE_DOUBLE
					for k: int in range(3):
						out.append(_masked_char(source[i + k], mask_strings))
					i += 3
					continue
				state = _STATE_STRING_DOUBLE
				out.append(_masked_char(c, mask_strings))
				i += 1
				continue
			if c == "'":
				if collect_spans:
					string_start = i
				if _has_triple(source, i, "'"):
					state = _STATE_TRIPLE_SINGLE
					for k: int in range(3):
						out.append(_masked_char(source[i + k], mask_strings))
					i += 3
					continue
				state = _STATE_STRING_SINGLE
				out.append(_masked_char(c, mask_strings))
				i += 1
				continue
			out.append(c)
			i += 1
			continue

		if mask_strings:
			changed_lines[line] = true

		if state == _STATE_STRING_DOUBLE or state == _STATE_STRING_SINGLE:
			var quote: String = "\"" if state == _STATE_STRING_DOUBLE else "'"
			if c == "\\" and i + 1 < total:
				out.append(_masked_char(c, mask_strings))
				var next_char: String = source[i + 1]
				if next_char == "\n":
					out.append("\n")
					line += 1
				else:
					out.append(_masked_char(next_char, mask_strings))
				i += 2
				continue
			if c == quote:
				out.append(_masked_char(c, mask_strings))
				state = _STATE_CODE
				if collect_spans and string_start >= 0:
					spans.append(Vector2i(string_start, i + 1))
					string_start = -1
				i += 1
				continue
			out.append(_masked_char(c, mask_strings))
			i += 1
			continue

		var delimiter: String = "\"" if state == _STATE_TRIPLE_DOUBLE else "'"
		if _has_triple(source, i, delimiter):
			for k: int in range(3):
				out.append(_masked_char(source[i + k], mask_strings))
			state = _STATE_CODE
			if collect_spans and string_start >= 0:
				spans.append(Vector2i(string_start, i + 3))
				string_start = -1
			i += 3
			continue
		if c == "\\" and i + 1 < total:
			out.append(_masked_char(c, mask_strings))
			var next_triple_char: String = source[i + 1]
			if next_triple_char == "\n":
				out.append("\n")
				line += 1
			else:
				out.append(_masked_char(next_triple_char, mask_strings))
			i += 2
			continue
		out.append(_masked_char(c, mask_strings))
		i += 1

	if collect_spans and string_start >= 0:
		spans.append(Vector2i(string_start, total))

	return {
		"source": "".join(out),
		"blanked_lines": changed_lines.size(),
		"total_lines": line,
		"string_spans": spans
	}


func _decorate(items: Array[Dictionary], file_path: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for item: Dictionary in items:
		item["file"] = file_path
		result.append(item)
	return result
