## Tests for SignalHealthAudit classification, per-file resolution, and input safety.
##
## Covers SV-09/SV-18: healthy/orphaned/broken classification, self and Callable
## targets, builtin whitelist, cross-file resolution confidence, no input mutation,
## and trace file:line output.
extends Node

const SignalHealthAuditScript: GDScript = preload("../scripts/signal_health_audit.gd")


func _audit() -> RefCounted:
	return SignalHealthAuditScript.new()


func _sample_scan() -> Dictionary:
	return {
		"scan_count": 2,
		"files": [
			{
				"path": "res://a.gd",
				"type": "gdscript",
				"declared": [
					{"name": "healthy_sig", "params": "", "line": 1},
					{"name": "orphan_sig", "params": "", "line": 2},
					{"name": "broken_sig", "params": "", "line": 3},
					{"name": "self_sig", "params": "", "line": 4},
					{"name": "self_missing_sig", "params": "", "line": 5},
					{"name": "callable_sig", "params": "", "line": 6},
					{"name": "builtin_sig", "params": "", "line": 7},
					{"name": "cross_sig", "params": "", "line": 8},
					{"name": "qualified_sig", "params": "", "line": 9}
				],
				"connections": [
					{"signal_name": "healthy_sig", "target_method": "_on_healthy", "line": 10},
					{"signal_name": "broken_sig", "target_method": "_missing", "line": 11},
					{"signal_name": "self_sig", "target_method": "_on_self", "line": 12, "receiver": "self"},
					{"signal_name": "self_missing_sig", "target_method": "_on_gone", "line": 13, "receiver": "self"},
					{"signal_name": "callable_sig", "target_method": "_on_call", "line": 14, "is_callable": true},
					{"signal_name": "builtin_sig", "target_method": "queue_free", "line": 15},
					{"signal_name": "cross_sig", "target_method": "_remote_helper", "line": 16},
					{"signal_name": "qualified_sig", "target_method": "_on_other", "line": 17, "receiver": "other"}
				],
				"emits": [
					{"signal_name": "healthy_sig", "line": 30, "is_emit_signal": true}
				],
				"functions": [
					{"name": "_on_healthy", "line": 20},
					{"name": "_on_self", "line": 21},
					{"name": "_on_call", "line": 22}
				]
			},
			{
				"path": "res://b.gd",
				"type": "gdscript",
				"declared": [],
				"connections": [],
				"emits": [],
				"functions": [
					{"name": "_remote_helper", "line": 5}
				]
			}
		]
	}


func _report_names(entries: Array) -> Array[String]:
	var names: Array[String] = []
	for entry: Dictionary in entries:
		names.append(String(entry.get("signal_name", "")))
	return names


func _find_broken(report: Dictionary, signal_name: String) -> Dictionary:
	for entry: Dictionary in report.get("broken", []):
		if String(entry.get("signal_name", "")) == signal_name and entry.has("confidence"):
			return entry
	return {}


func test_classifies_healthy_orphaned_broken() -> Dictionary:
	var report: Dictionary = _audit().audit(_sample_scan())
	var healthy: Array[String] = _report_names(report.get("healthy", []))
	var orphaned: Array[String] = _report_names(report.get("orphaned", []))
	var broken: Array[String] = _report_names(report.get("broken", []))
	if not healthy.has("healthy_sig"):
		return {"ok": false, "message": "healthy_sig not healthy: %s" % [healthy]}
	if orphaned != ["orphan_sig"]:
		return {"ok": false, "message": "orphaned mismatch: %s" % [orphaned]}
	if not broken.has("broken_sig"):
		return {"ok": false, "message": "broken_sig not broken: %s" % [broken]}
	var broken_entry: Dictionary = _find_broken(report, "broken_sig")
	if String(broken_entry.get("confidence", "")) != "low":
		return {"ok": false, "message": "broken_sig confidence wrong: %s" % [broken_entry]}
	return {"ok": true, "message": "healthy/orphaned/broken classified"}


func test_self_and_callable_targets_not_broken() -> Dictionary:
	var report: Dictionary = _audit().audit(_sample_scan())
	var broken: Array[String] = _report_names(report.get("broken", []))
	var healthy: Array[String] = _report_names(report.get("healthy", []))
	if broken.has("self_sig"):
		return {"ok": false, "message": "self target flagged broken"}
	if broken.has("callable_sig"):
		return {"ok": false, "message": "Callable target flagged broken"}
	if not healthy.has("self_sig") or not healthy.has("callable_sig"):
		return {"ok": false, "message": "resolved self/Callable targets not healthy"}
	var missing_entry: Dictionary = _find_broken(report, "self_missing_sig")
	if missing_entry.is_empty():
		return {"ok": false, "message": "missing self target was not flagged"}
	if String(missing_entry.get("confidence", "")) != "high":
		return {"ok": false, "message": "missing self target confidence wrong: %s" % [missing_entry]}
	return {"ok": true, "message": "self and Callable targets resolved per file"}


func test_builtin_target_not_broken() -> Dictionary:
	var report: Dictionary = _audit().audit(_sample_scan())
	var broken: Array[String] = _report_names(report.get("broken", []))
	if broken.has("builtin_sig"):
		return {"ok": false, "message": "builtin target flagged broken"}
	var healthy: Array[String] = _report_names(report.get("healthy", []))
	if not healthy.has("builtin_sig"):
		return {"ok": false, "message": "builtin target not healthy"}
	return {"ok": true, "message": "builtin whitelist respected"}


func test_cross_file_target_low_confidence() -> Dictionary:
	var report: Dictionary = _audit().audit(_sample_scan())
	var broken: Array[String] = _report_names(report.get("broken", []))
	if broken.has("cross_sig"):
		return {"ok": false, "message": "cross-file target flagged broken"}
	var healthy: Array[String] = _report_names(report.get("healthy", []))
	if not healthy.has("cross_sig"):
		return {"ok": false, "message": "cross-file target not considered healthy"}
	if broken.has("qualified_sig"):
		return {"ok": false, "message": "qualified non-self target flagged broken"}
	return {"ok": true, "message": "cross-file and qualified targets not broken"}


func test_audit_does_not_mutate_input() -> Dictionary:
	var scan: Dictionary = _sample_scan()
	var before: String = JSON.stringify(scan)
	_audit().audit(scan)
	var after: String = JSON.stringify(scan)
	if before != after:
		return {"ok": false, "message": "audit mutated the caller's scan"}
	var first_conn: Dictionary = scan["files"][0]["connections"][0]
	if first_conn.has("_file"):
		return {"ok": false, "message": "connection gained _file in caller's scan"}
	return {"ok": true, "message": "input scan left untouched"}


func test_trace_signal_file_line() -> Dictionary:
	var scan: Dictionary = _sample_scan()
	var trace: Dictionary = _audit().trace_signal("healthy_sig", scan)
	var declared: Array = trace.get("declared_in", [])
	var connected: Array = trace.get("connected_from", [])
	var emitted: Array = trace.get("emitted_from", [])
	if declared.size() != 1 or String(declared[0].get("file", "")) != "res://a.gd" or int(declared[0].get("line", 0)) != 1:
		return {"ok": false, "message": "declared_in wrong: %s" % [declared]}
	if connected.size() != 1 or int(connected[0].get("line", 0)) != 10:
		return {"ok": false, "message": "connected_from wrong: %s" % [connected]}
	if String(connected[0].get("target_method", "")) != "_on_healthy":
		return {"ok": false, "message": "target_method wrong: %s" % [connected[0]]}
	if emitted.size() != 1 or int(emitted[0].get("line", 0)) != 30:
		return {"ok": false, "message": "emitted_from wrong: %s" % [emitted]}
	return {"ok": true, "message": "trace reports file:line"}


func test_broken_entry_shape() -> Dictionary:
	var report: Dictionary = _audit().audit(_sample_scan())
	var entry: Dictionary = _find_broken(report, "broken_sig")
	if entry.is_empty():
		return {"ok": false, "message": "no broken entry for broken_sig"}
	for key: String in ["signal_name", "file", "line", "target_method", "reason", "confidence"]:
		if not entry.has(key):
			return {"ok": false, "message": "broken entry missing key: %s" % key}
	if String(entry.get("reason", "")).is_empty():
		return {"ok": false, "message": "broken entry has empty reason"}
	var marker_found: bool = false
	for marker: Dictionary in report.get("broken", []):
		if String(marker.get("signal_name", "")) == "broken_sig" and bool(marker.get("broken_connections", false)):
			marker_found = true
	if not marker_found:
		return {"ok": false, "message": "broken summary marker missing"}
	return {"ok": true, "message": "broken entries carry confidence and reason"}


func test_output_shape_and_determinism() -> Dictionary:
	var audit: RefCounted = _audit()
	var first: Dictionary = audit.audit(_sample_scan())
	var second: Dictionary = audit.audit(_sample_scan())
	for key: String in ["healthy", "orphaned", "broken", "warnings", "summary"]:
		if not first.has(key):
			return {"ok": false, "message": "report missing key: %s" % key}
	var summary: Dictionary = first.get("summary", {})
	for key: String in [
		"total_signals", "total_connections", "total_emits",
		"total_healthy", "total_orphaned", "total_broken", "files_scanned"
	]:
		if not summary.has(key):
			return {"ok": false, "message": "summary missing key: %s" % key}
	if JSON.stringify(first) != JSON.stringify(second):
		return {"ok": false, "message": "audit output is not deterministic"}
	return {"ok": true, "message": "report shape stable and deterministic"}


func test_shared_name_keeps_external_references_separate() -> Dictionary:
	var scanner: SignalSourceTools = SignalSourceTools.new()
	var scan: Dictionary = {"files": [
		{
			"path": "res://a.gd",
			"declared": [{"name": "changed"}],
			"functions": [{"name": "_on_changed"}],
			"connections": scanner.find_connections("self.changed.connect(_on_changed)")
		},
		{
			"path": "res://b.gd",
			"declared": [{"name": "changed"}],
			"connections": scanner.find_connections("other.changed.connect(_on_changed)"),
			"emits": scanner.find_emits("other.changed.emit()")
		}
	]}
	var report: Dictionary = _audit().audit(scan)
	if report["summary"]["total_healthy"] != 1 or report["summary"]["total_orphaned"] != 1:
		return {"ok": false, "message": "Shared-name declarations did not get separate states."}
	if report["healthy"][0]["declared_in"][0]["file"] != "res://a.gd":
		return {"ok": false, "message": "The self-qualified connection went to the wrong file."}
	var model: SignalVizModel = SignalVizModel.from_scan(scan, report)
	var unresolved: Dictionary = model.find_signal("changed")
	if (unresolved.get("connections", []) as Array).size() != 1 \
			or (unresolved.get("emits", []) as Array).size() != 1:
		return {"ok": false, "message": "External references were lost or assigned to a declaration."}
	return {"ok": true, "message": "Self and external references are distinguished."}
