extends Control

const FIXTURES: String = "res://harness/signal_viz_demo/fixtures/"
const SIGNAL_NAME: StringName = &"changed"

var _cache: SignalScanCache = SignalScanCache.new()


func _ready() -> void:
	_cache.set_scope(FIXTURES)
	var model: SignalVizModel = _cache.get_snapshot()["model"]
	var panel: SignalVizPanel = SignalVizPanel.new()
	add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.set_model(model)
	if "--check" in OS.get_cmdline_user_args():
		get_tree().quit(_check(model, panel))
		return

	panel.rescan_requested.connect(func() -> void:
		panel.set_model(_cache.get_snapshot(true)["model"])
	)


func _check(model: SignalVizModel, panel: SignalVizPanel) -> int:
	var connected: Node = $Connected
	var orphaned: Node = $Orphaned
	if not connected.has_signal(SIGNAL_NAME) or not orphaned.has_signal(SIGNAL_NAME) \
			or connected.get_signal_connection_list(SIGNAL_NAME).size() != 1 \
			or not orphaned.get_signal_connection_list(SIGNAL_NAME).is_empty():
		printerr("Invalid fixture: expected one connected and one orphaned 'changed' signal.")
		return 2

	var entries_by_file: Dictionary = {}
	var entries: int = 0
	for entry: Dictionary in model.signals():
		if entry["name"] != String(SIGNAL_NAME):
			continue
		entries += 1
		for declaration: Dictionary in entry["declarations"]:
			entries_by_file[declaration["file"]] = entry

	var connected_entry: Dictionary = entries_by_file.get(FIXTURES + "connected.gd", {})
	var orphaned_entry: Dictionary = entries_by_file.get(FIXTURES + "orphaned.gd", {})
	var connected_state: String = connected_entry.get("state", "missing")
	var orphaned_state: String = orphaned_entry.get("state", "missing")
	print("changed: %d entries; connected.gd=%s; orphaned.gd=%s" % [
		entries, connected_state, orphaned_state
	])
	if entries != 2 or connected_state != SignalVizModel.STATE_HEALTHY \
			or orphaned_state != SignalVizModel.STATE_ORPHANED:
		printerr("Expected two entries: connected.gd healthy and orphaned.gd orphaned.")
		return 1

	var connections: Array = model.edges().filter(
		func(edge: Dictionary) -> bool: return edge["kind"] == SignalVizModel.EDGE_CONNECTED
	)
	if connections.size() != 1 or connections[0]["signal_id"] != connected_entry["id"]:
		printerr("Expected the connection edge to belong to connected.gd.")
		return 1

	if panel.board().card_count() != 2 or panel.board().section_count() != 2:
		printerr("Expected separate cards in the healthy and orphaned sections.")
		return 1
	for entry: Dictionary in [connected_entry, orphaned_entry]:
		var id: String = entry["id"]
		panel.focus_on("hub", id)
		if panel.board().selected_signal() != id or panel.canvas().selected_key() != id:
			printerr("Expected the board and graph to select %s." % id)
			return 1
	print("SIGNAL_VIZ_DEMO_OK")
	return 0
