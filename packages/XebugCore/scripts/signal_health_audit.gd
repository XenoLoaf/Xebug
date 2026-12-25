## Cross-reference engine for signal audit reports.
##
## Composes [SignalSourceTools] scan data to produce categorized reports:
## - [method audit]: full report: healthy, orphaned, broken, warnings
## - [method find_orphans]: signals declared but never used
## - [method trace_signal]: follow one signal across all files
##
## Designed as the GDScript equivalent of the proposed MCP tool
## [code]audit_gdscript_signal_health[/code].
class_name SignalHealthAudit
extends RefCounted


const CATEGORY_HEALTHY: String = "healthy"
const CATEGORY_ORPHANED: String = "orphaned"
const CATEGORY_BROKEN: String = "broken"

const BUILTIN_METHODS: Dictionary = {
	"_init": true,
	"_ready": true,
	"_process": true,
	"_physics_process": true,
	"_input": true,
	"_unhandled_input": true,
	"_unhandled_key_input": true,
	"_notification": true,
	"_enter_tree": true,
	"_exit_tree": true,
	"queue_free": true,
	"free": true,
	"set_deferred": true,
	"call_deferred": true,
	"emit_signal": true,
	"call": true,
	"callv": true,
	"bind": true,
	"unbind": true,
	"is_connected": true,
	"connect": true,
	"disconnect": true,
	"get": true,
	"set": true,
	"has_method": true,
	"duplicate": true,
	"print": true,
	"push_warning": true,
	"push_error": true
}


## Runs a full audit on scan data from [method SignalSourceTools.scan_project].
## The caller's scan dictionaries are never mutated.
## [return] {healthy, orphaned, broken, warnings, summary: {total_signals, ...}}
func audit(scan_data: Dictionary) -> Dictionary:
	var report: Dictionary = _init_report(scan_data)

	var paths_by_name: Dictionary = declaration_paths(scan_data)
	var all_signals: Dictionary = {}
	var connections_by_id: Dictionary = {}
	var emits_by_id: Dictionary = {}
	var functions_by_file: Dictionary = {}
	var all_function_names: Dictionary = {}
	var total_connections: int = 0
	var total_emits: int = 0

	for file_scan: Dictionary in scan_data.get("files", []):
		var path: String = String(file_scan.get("path", ""))

		var file_functions: Dictionary = {}
		for func_def: Dictionary in file_scan.get("functions", []):
			var fname: String = String(func_def.get("name", ""))
			if fname.is_empty():
				continue
			file_functions[fname] = true
			all_function_names[fname] = true
		functions_by_file[path] = file_functions

		for decl: Dictionary in file_scan.get("declared", []):
			var name: String = String(decl.get("name", ""))
			if name.is_empty():
				continue
			var id: String = signal_id(name, path, paths_by_name)
			if not all_signals.has(id):
				all_signals[id] = {"name": name, "declarations": []}
			all_signals[id]["declarations"].append({
				"file": path,
				"line": int(decl.get("line", 0)),
				"params": String(decl.get("params", ""))
			})

		for conn: Dictionary in file_scan.get("connections", []):
			var decorated_conn: Dictionary = conn.duplicate(true)
			decorated_conn["_file"] = path
			total_connections += 1
			var id: String = signal_id(String(conn.get("signal_name", "")), path, paths_by_name,
				bool(conn.get("external_source", false)))
			if not connections_by_id.has(id):
				connections_by_id[id] = []
			connections_by_id[id].append(decorated_conn)

		for emit: Dictionary in file_scan.get("emits", []):
			var decorated_emit: Dictionary = emit.duplicate(true)
			decorated_emit["_file"] = path
			total_emits += 1
			var id: String = signal_id(String(emit.get("signal_name", "")), path, paths_by_name,
				bool(emit.get("external_source", false)))
			if not emits_by_id.has(id):
				emits_by_id[id] = []
			emits_by_id[id].append(decorated_emit)

	report["summary"]["total_signals"] = all_signals.size()
	report["summary"]["total_connections"] = total_connections
	report["summary"]["total_emits"] = total_emits

	var ids: Array = all_signals.keys()
	ids.sort()

	for id: String in ids:
		var sig_data: Dictionary = all_signals[id]
		var sig_name: String = sig_data["name"]
		var in_connects: Array = connections_by_id.get(id, [])
		var in_emits: Array = emits_by_id.get(id, [])

		var broken_items: Array[Dictionary] = _find_broken_connections(
			in_connects, functions_by_file, all_function_names
		)
		var has_any_broken: bool = not broken_items.is_empty()

		for broken_item: Dictionary in broken_items:
			broken_item["signal_id"] = id
			report["broken"].append(broken_item)

		if has_any_broken:
			report["broken"].append({
				"signal_name": sig_name,
				"signal_id": id,
				"declared_in": sig_data["declarations"],
				"broken_connections": true
			})

		var is_orphaned: bool = in_connects.is_empty() and in_emits.is_empty()
		if is_orphaned:
			report["orphaned"].append({
				"signal_name": sig_name,
				"signal_id": id,
				"declared_in": sig_data["declarations"],
				"reason": "Declared but never connected or emitted."
			})
		elif not has_any_broken:
			report["healthy"].append({
				"signal_name": sig_name,
				"signal_id": id,
				"declared_in": sig_data["declarations"],
				"connection_count": in_connects.size(),
				"emit_count": in_emits.size()
			})

	report["broken"] = _deduplicate_broken(report["broken"])
	report["summary"]["total_healthy"] = report["healthy"].size()
	report["summary"]["total_orphaned"] = report["orphaned"].size()
	report["summary"]["total_broken"] = report["broken"].size()

	return report


## Indexes the declaring script paths for each scanned signal name.
static func declaration_paths(scan_data: Dictionary) -> Dictionary:
	var paths_by_name: Dictionary = {}
	for file: Dictionary in scan_data.get("files", []):
		var path: String = String(file.get("path", ""))
		for declaration: Dictionary in file.get("declared", []):
			var name: String = String(declaration.get("name", declaration.get("signal_name", "")))
			if not paths_by_name.has(name):
				paths_by_name[name] = {}
			paths_by_name[name][path] = true
	return paths_by_name


## Unique names retain their existing key. For shared names, a local reference
## resolves to its declaring script. Other references keep an unqualified key
## because the scanner cannot identify which declaration owns them.
static func signal_id(name: String, path: String, paths_by_name: Dictionary, external: bool = false) -> String:
	var paths: Dictionary = paths_by_name.get(name, {})
	if paths.size() > 1 and paths.has(path) and not external:
		return "%s@%s" % [name, path]
	return name


## Returns only orphaned signals from scan data.
func find_orphans(scan_data: Dictionary) -> Array:
	return audit(scan_data).get("orphaned", [])


## Traces one signal name across all scanned files.
## [return] {signal_name, declared_in, connected_from, emitted_from}
func trace_signal(signal_name: String, scan_data: Dictionary) -> Dictionary:
	var trace: Dictionary = {
		"signal_name": signal_name,
		"declared_in": [],
		"connected_from": [],
		"emitted_from": []
	}

	for file_scan: Dictionary in scan_data.get("files", []):
		var path: String = String(file_scan.get("path", ""))

		for decl: Dictionary in file_scan.get("declared", []):
			if String(decl.get("name", "")) == signal_name:
				trace["declared_in"].append({
					"file": path,
					"line": int(decl.get("line", 0)),
					"params": String(decl.get("params", ""))
				})

		for conn: Dictionary in file_scan.get("connections", []):
			if String(conn.get("signal_name", "")) == signal_name:
				trace["connected_from"].append({
					"file": path,
					"line": int(conn.get("line", 0)),
					"target_method": String(conn.get("target_method", "?")),
					"source": String(conn.get("source", ""))
				})

		for emit: Dictionary in file_scan.get("emits", []):
			if String(emit.get("signal_name", "")) == signal_name:
				trace["emitted_from"].append({
					"file": path,
					"line": int(emit.get("line", 0)),
					"is_emit_signal": bool(emit.get("is_emit_signal", false))
				})

	return trace


# ── Internal ───────────────────────────────────────────────────────


func _init_report(scan_data: Dictionary) -> Dictionary:
	return {
		"healthy": [],
		"orphaned": [],
		"broken": [],
		"warnings": [],
		"summary": {
			"total_signals": 0,
			"total_connections": 0,
			"total_emits": 0,
			"total_healthy": 0,
			"total_orphaned": 0,
			"total_broken": 0,
			"files_scanned": int(scan_data.get("scan_count", 0))
		}
	}


func _find_broken_connections(
	connections: Array,
	functions_by_file: Dictionary,
	all_function_names: Dictionary
) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for conn: Dictionary in connections:
		var classification: Dictionary = _classify_target(conn, functions_by_file, all_function_names)
		if not bool(classification.get("broken", false)):
			continue
		result.append({
			"signal_name": String(conn.get("signal_name", "")),
			"file": String(conn.get("_file", "")),
			"line": int(conn.get("line", 0)),
			"target_method": String(conn.get("target_method", "")),
			"reason": String(classification.get("reason", "")),
			"confidence": String(classification.get("confidence", "low"))
		})
	return result


func _classify_target(
	conn: Dictionary,
	functions_by_file: Dictionary,
	all_function_names: Dictionary
) -> Dictionary:
	var target: String = String(conn.get("target_method", "")).strip_edges()
	if _is_never_broken_target(target):
		return {"broken": false}

	var file_path: String = String(conn.get("_file", ""))
	var file_functions: Dictionary = functions_by_file.get(file_path, {})
	var receiver: String = String(conn.get("receiver", ""))
	var is_callable: bool = bool(conn.get("is_callable", false))

	if is_callable or receiver == "self":
		if file_functions.has(target):
			return {"broken": false}
		return {
			"broken": true,
			"confidence": "high",
			"reason": "Method '%s' is not defined in %s." % [target, file_path]
		}

	if not receiver.is_empty() or target.contains("."):
		return {"broken": false, "confidence": "low"}

	if file_functions.has(target):
		return {"broken": false}
	if all_function_names.has(target):
		return {"broken": false, "confidence": "low"}
	return {
		"broken": true,
		"confidence": "low",
		"reason": "Method '%s' not found in any scanned file." % target
	}


func _is_never_broken_target(target: String) -> bool:
	if target.is_empty() or target == "?" or target == "self" or target == "Callable":
		return true
	if target.contains("(") or target.contains(")") or target.contains(" ") or target.contains("\t"):
		return true
	return BUILTIN_METHODS.has(target)


func _deduplicate_broken(broken: Array) -> Array:
	var seen: Dictionary = {}
	var result: Array = []
	for entry: Dictionary in broken:
		if entry.has("reason") and entry.has("file") and entry.has("line"):
			var key: String = "%s::%s::%d" % [
				String(entry.get("signal_name", "")),
				String(entry.get("file", "")),
				int(entry.get("line", 0))
			]
			if not seen.has(key):
				seen[key] = true
				result.append(entry)
		else:
			result.append(entry)
	return result
