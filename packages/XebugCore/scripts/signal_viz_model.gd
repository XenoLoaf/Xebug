## Normalized, UI-independent signal graph model built from a scan and an audit report.
##
## [SignalVizModel] is the single source of truth for the visualizer. It accepts
## the raw [SignalSourceTools] scan dictionary and the [SignalHealthAudit] report,
## then exposes normalized files, signals, and edges. Input dictionaries are
## never mutated.
class_name SignalVizModel
extends RefCounted


const STATE_HEALTHY: String = "healthy"
const STATE_ORPHANED: String = "orphaned"
const STATE_BROKEN: String = "broken"

const EDGE_DECLARED: String = "declared"
const EDGE_CONNECTED: String = "connected"
const EDGE_EMITTED: String = "emitted"
const EDGE_BROKEN: String = "broken"

const CONFIDENCE_HIGH: String = "high"
const CONFIDENCE_LOW: String = "low"

## Engine-native signal names used only as a fallback hint when no project
## declaration exists. Declaration presence always wins over this set.
const BUILTIN_HINTS: Dictionary = {
	"pressed": true,
	"toggled": true,
	"timeout": true,
	"finished": true,
	"body_entered": true,
	"body_exited": true,
	"area_entered": true,
	"area_exited": true,
	"tree_entered": true,
	"tree_exiting": true,
	"tree_exited": true,
	"ready": true,
	"renamed": true,
	"child_entered_tree": true,
	"child_exiting_tree": true,
	"child_order_changed": true,
	"visibility_changed": true,
	"mouse_entered": true,
	"mouse_exited": true,
	"gui_input": true,
	"text_changed": true,
	"text_submitted": true,
	"value_changed": true,
	"item_selected": true,
	"close_requested": true,
	"confirmed": true,
	"canceled": true
}


static var _generation_counter: int = 0

var _generation: int = 0
var _files: Array[Dictionary] = []
var _signals: Array[Dictionary] = []
var _edges: Array[Dictionary] = []
var _file_index: Dictionary = {}
var _signal_index: Dictionary = {}


## Builds a normalized model from one scan and one audit report.
## Increments the monotonic model generation counter.
static func from_scan(scan: Dictionary, report: Dictionary) -> SignalVizModel:
	_generation_counter += 1

	var model: SignalVizModel = SignalVizModel.new()
	model._generation = _generation_counter
	model._build(scan, report)
	return model


## Returns the normalized file entries, sorted by path.
func files() -> Array[Dictionary]:
	return _files


## Returns the normalized signal entries, sorted by signal name.
func signals() -> Array[Dictionary]:
	return _signals


## Returns the deduplicated graph edges in scan order.
func edges() -> Array[Dictionary]:
	return _edges


## Returns the file entry for [param path], or an empty dictionary.
func find_file(path: String) -> Dictionary:
	return _file_index.get(path, {}) as Dictionary


## Returns the entry for [param id], or an empty dictionary. Unambiguous
## signals use their name as the ID.
func find_signal(id: String) -> Dictionary:
	return _signal_index.get(id, {}) as Dictionary


## Returns all signal names in deterministic order.
func signal_names() -> PackedStringArray:
	var names: PackedStringArray = PackedStringArray()
	for signal_entry: Dictionary in _signals:
		names.append(String(signal_entry.get("name", "")))
	return names


## Returns all scanned file paths in deterministic order.
func file_paths() -> PackedStringArray:
	var paths: PackedStringArray = PackedStringArray()
	for file: Dictionary in _files:
		paths.append(String(file.get("path", "")))
	return paths


## Returns aggregate counts for the whole model.
func summary() -> Dictionary:
	var healthy: int = 0
	var orphaned: int = 0
	var broken: int = 0
	var builtins: int = 0
	var connections: int = 0
	var emits: int = 0
	var declarations: int = 0

	for signal_entry: Dictionary in _signals:
		match String(signal_entry.get("state", STATE_HEALTHY)):
			STATE_BROKEN:
				broken += 1
			STATE_ORPHANED:
				orphaned += 1
			_:
				healthy += 1
		if bool(signal_entry.get("builtin", false)):
			builtins += 1
		connections += (signal_entry.get("connections", []) as Array).size()
		emits += (signal_entry.get("emits", []) as Array).size()
		declarations += (signal_entry.get("declarations", []) as Array).size()

	return {
		"files": _files.size(),
		"signals": _signals.size(),
		"edges": _edges.size(),
		"declarations": declarations,
		"connections": connections,
		"emits": emits,
		"healthy": healthy,
		"orphaned": orphaned,
		"broken": broken,
		"builtins": builtins,
		"generation": _generation
	}


## Returns the monotonic generation assigned when this model was built.
func generation() -> int:
	return _generation


# ── Internal build ─────────────────────────────────────────────────


func _build(scan: Dictionary, report: Dictionary) -> void:
	var paths_by_name: Dictionary = SignalHealthAudit.declaration_paths(scan)
	var signal_map: Dictionary = {}
	var edge_keys: Dictionary = {}
	var broken_names: Dictionary = {}
	var marker_names: Dictionary = {}

	var raw_files: Array = scan.get("files", [])
	var sorted_files: Array[Dictionary] = []
	for item: Variant in raw_files:
		if item is Dictionary:
			sorted_files.append(item as Dictionary)
	sorted_files.sort_custom(_compare_by_path)

	for raw_file: Dictionary in sorted_files:
		var path: String = String(raw_file.get("path", ""))
		if path.is_empty():
			continue
		var file_entry: Dictionary = _normalize_file(raw_file, path)
		_files.append(file_entry)
		_file_index[path] = file_entry

		for decl: Dictionary in file_entry.get("declared", []):
			var decl_name: String = String(decl.get("signal_name", ""))
			var id: String = SignalHealthAudit.signal_id(decl_name, path, paths_by_name)
			var signal_entry: Dictionary = _ensure_signal(signal_map, id, decl_name)
			_append_unique(signal_entry["declarations"], {
				"file": path,
				"line": int(decl.get("line", 0)),
				"params": String(decl.get("params", ""))
			}, "file")
			_append_edge(edge_keys, EDGE_DECLARED, id, decl_name, path, int(decl.get("line", 0)), "")

		for conn: Dictionary in file_entry.get("connections", []):
			var conn_name: String = String(conn.get("signal_name", ""))
			var id: String = SignalHealthAudit.signal_id(conn_name, path, paths_by_name,
				bool(conn.get("external_source", false)))
			var signal_entry: Dictionary = _ensure_signal(signal_map, id, conn_name)
			var conn_file: String = String(conn.get("file", path))
			if conn_file.is_empty():
				conn_file = path
			signal_entry["connections"].append({
				"file": conn_file,
				"line": int(conn.get("line", 0)),
				"target_method": String(conn.get("target_method", ""))
			})
			_append_edge(
				edge_keys,
				EDGE_CONNECTED,
				id,
				conn_name,
				conn_file,
				int(conn.get("line", 0)),
				String(conn.get("target_method", ""))
			)

		for emit: Dictionary in file_entry.get("emits", []):
			var emit_name: String = String(emit.get("signal_name", ""))
			var id: String = SignalHealthAudit.signal_id(emit_name, path, paths_by_name,
				bool(emit.get("external_source", false)))
			var signal_entry: Dictionary = _ensure_signal(signal_map, id, emit_name)
			signal_entry["emits"].append({
				"file": path,
				"line": int(emit.get("line", 0)),
				"is_emit_signal": bool(emit.get("is_emit_signal", false))
			})
			_append_edge(edge_keys, EDGE_EMITTED, id, emit_name, path, int(emit.get("line", 0)), "")

	_normalize_report(report, signal_map, broken_names, marker_names)

	for id: String in marker_names:
		var signal_entry: Dictionary = signal_map[id]
		if (signal_entry["broken"] as Array).is_empty():
			var file_path: String = ""
			var line: int = 0
			var declarations: Array = signal_entry["declarations"]
			if not declarations.is_empty():
				file_path = String((declarations[0] as Dictionary).get("file", ""))
				line = int((declarations[0] as Dictionary).get("line", 0))
			signal_entry["broken"].append({
				"file": file_path,
				"line": line,
				"target_method": "",
				"reason": "Broken connections detected."
			})

	var sorted_signals: Array = signal_map.values()
	sorted_signals.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a["name"] == b["name"]:
			return a["id"] < b["id"]
		return a["name"] < b["name"]
	)

	for signal_entry: Dictionary in sorted_signals:
		var id: String = signal_entry["id"]
		_finalize_signal(signal_entry, broken_names.has(id))
		_signals.append(signal_entry)
		_signal_index[id] = signal_entry
		for broken: Dictionary in signal_entry.get("broken", []):
			_append_edge(
				edge_keys,
				EDGE_BROKEN,
				id,
				String(signal_entry["name"]),
				String(broken.get("file", "")),
				int(broken.get("line", 0)),
				String(broken.get("target_method", ""))
			)


func _normalize_file(raw_file: Dictionary, path: String) -> Dictionary:
	var file_entry: Dictionary = {
		"path": path,
		"type": String(raw_file.get("type", "")),
		"declared": [],
		"connections": [],
		"emits": [],
		"functions": [],
		"signal_count": 0,
		"connection_count": 0,
		"emit_count": 0
	}

	for decl: Dictionary in raw_file.get("declared", []):
		var decl_name: String = String(decl.get("name", decl.get("signal_name", "")))
		if decl_name.is_empty():
			continue
		file_entry["declared"].append({
			"name": decl_name,
			"signal_name": decl_name,
			"params": String(decl.get("params", "")),
			"line": int(decl.get("line", 0))
		})

	for conn: Dictionary in raw_file.get("connections", []):
		var conn_name: String = String(conn.get("signal_name", ""))
		if conn_name.is_empty():
			continue
		var conn_entry: Dictionary = {
			"signal_name": conn_name,
			"target_method": String(conn.get("target_method", "")),
			"line": int(conn.get("line", 0)),
			"file": String(conn.get("file", path))
		}
		if conn.has("source"):
			conn_entry["source"] = String(conn.get("source", ""))
		if conn.get("external_source", false):
			conn_entry["external_source"] = true
		file_entry["connections"].append(conn_entry)

	for emit: Dictionary in raw_file.get("emits", []):
		var emit_name: String = String(emit.get("signal_name", ""))
		if emit_name.is_empty():
			continue
		var emit_entry: Dictionary = {
			"signal_name": emit_name,
			"line": int(emit.get("line", 0)),
			"is_emit_signal": bool(emit.get("is_emit_signal", false))
		}
		if emit.get("external_source", false):
			emit_entry["external_source"] = true
		file_entry["emits"].append(emit_entry)

	for func_def: Dictionary in raw_file.get("functions", []):
		var func_name: String = String(func_def.get("name", ""))
		if func_name.is_empty():
			continue
		file_entry["functions"].append({
			"name": func_name,
			"line": int(func_def.get("line", 0))
		})

	file_entry["signal_count"] = (file_entry["declared"] as Array).size()
	file_entry["connection_count"] = (file_entry["connections"] as Array).size()
	file_entry["emit_count"] = (file_entry["emits"] as Array).size()
	return file_entry


func _normalize_report(
	report: Dictionary,
	signal_map: Dictionary,
	broken_names: Dictionary,
	marker_names: Dictionary
) -> void:
	for entry: Dictionary in report.get("healthy", []):
		_consume_report_entry(entry, signal_map, broken_names, marker_names)

	for entry: Dictionary in report.get("orphaned", []):
		_consume_report_entry(entry, signal_map, broken_names, marker_names)

	for entry: Dictionary in report.get("broken", []):
		var signal_name: String = String(entry.get("signal_name", ""))
		if signal_name.is_empty():
			continue
		var id: String = String(entry.get("signal_id", signal_name))
		var signal_entry: Dictionary = _ensure_signal(signal_map, id, signal_name)
		var is_marker: bool = bool(entry.get("broken_connections", false))
		if not is_marker and entry.has("file") and entry.has("line"):
			broken_names[id] = true
			signal_entry["broken"].append({
				"file": String(entry.get("file", "")),
				"line": int(entry.get("line", 0)),
				"target_method": String(entry.get("target_method", "")),
				"reason": String(entry.get("reason", "Broken connection."))
			})
			continue
		broken_names[id] = true
		marker_names[id] = true
		_add_declarations(signal_entry, entry)


func _consume_report_entry(
	entry: Dictionary,
	signal_map: Dictionary,
	broken_names: Dictionary,
	marker_names: Dictionary
) -> void:
	var signal_name: String = String(entry.get("signal_name", ""))
	if signal_name.is_empty():
		return
	var id: String = String(entry.get("signal_id", signal_name))
	var signal_entry: Dictionary = _ensure_signal(signal_map, id, signal_name)
	_add_declarations(signal_entry, entry)
	if bool(entry.get("broken_connections", false)):
		broken_names[id] = true
		marker_names[id] = true


func _add_declarations(signal_entry: Dictionary, entry: Dictionary) -> void:
	for decl: Dictionary in entry.get("declared_in", []):
		var file_path: String = String(decl.get("file", ""))
		if file_path.is_empty():
			continue
		var declaration: Dictionary = {
			"file": file_path,
			"line": int(decl.get("line", 0)),
			"params": String(decl.get("params", ""))
		}
		_append_unique(signal_entry["declarations"], declaration, "file")


func _ensure_signal(signal_map: Dictionary, id: String, signal_name: String) -> Dictionary:
	if signal_map.has(id):
		return signal_map[id]
	var signal_entry: Dictionary = {
		"id": id,
		"name": signal_name,
		"declarations": [],
		"connections": [],
		"emits": [],
		"broken": [],
		"state": STATE_HEALTHY,
		"builtin": false,
		"confidence": CONFIDENCE_LOW
	}
	signal_map[id] = signal_entry
	return signal_entry


func _finalize_signal(signal_entry: Dictionary, is_marked_broken: bool) -> void:
	var declarations: Array = signal_entry["declarations"]
	var connections: Array = signal_entry["connections"]
	var emits: Array = signal_entry["emits"]
	var broken: Array = signal_entry["broken"]

	if is_marked_broken or not broken.is_empty():
		signal_entry["state"] = STATE_BROKEN
	elif connections.is_empty() and emits.is_empty():
		signal_entry["state"] = STATE_ORPHANED
	else:
		signal_entry["state"] = STATE_HEALTHY

	var has_declaration: bool = not declarations.is_empty()
	var appears_in_graph: bool = not connections.is_empty() or not emits.is_empty()
	signal_entry["builtin"] = not has_declaration and BUILTIN_HINTS.has(signal_entry["name"]) and appears_in_graph
	signal_entry["confidence"] = CONFIDENCE_HIGH if has_declaration else CONFIDENCE_LOW


func _append_unique(target: Array, value: Dictionary, key_field: String) -> void:
	var key: String = "%s|%d|%s" % [
		String(value.get(key_field, "")),
		int(value.get("line", 0)),
		String(value.get("params", ""))
	]
	for existing: Dictionary in target:
		var existing_key: String = "%s|%d|%s" % [
			String(existing.get(key_field, "")),
			int(existing.get("line", 0)),
			String(existing.get("params", ""))
		]
		if existing_key == key:
			return
	target.append(value)


func _append_edge(
	edge_keys: Dictionary,
	kind: String,
	id: String,
	signal_name: String,
	file_path: String,
	line: int,
	target_method: String
) -> void:
	var key: String = "%s|%s|%s|%d|%s" % [kind, id, file_path, line, target_method]
	if edge_keys.has(key):
		return
	edge_keys[key] = true
	_edges.append({
		"kind": kind,
		"signal_id": id,
		"signal_name": signal_name,
		"file": file_path,
		"line": line,
		"target_method": target_method
	})


func _compare_by_path(a: Dictionary, b: Dictionary) -> bool:
	return String(a.get("path", "")) < String(b.get("path", ""))