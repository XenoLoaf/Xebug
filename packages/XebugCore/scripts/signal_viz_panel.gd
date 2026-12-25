## Reusable Signal Visualizer panel: split filesystem/signal workspace.
##
## The panel owns no scan logic. Hosts build a [SignalVizModel] and call
## [method set_model]; the panel forwards it to the filesystem tree, the signal
## board, and the spatial graph. Search is a spotlight shared by signal and file
## queries, while category toggles are hard filters.
##
## @tutorial: planning/Xebug_SignalViz/REDESIGN_V1.1_DIVIDED_VIEW.md
class_name SignalVizPanel
extends VBoxContainer


## Emitted when the user asks for a fresh scan.
signal rescan_requested()
## Emitted when the user activates a file row. [param path] is a `res://` path.
signal file_activated(path: String)
## Emitted when the user activates a signal card. [param name] is the signal name.
signal signal_activated(name: String)

const COLOR_DECLARED: String = "#56B4E9"
const COLOR_CONNECTED: String = "#009E73"
const COLOR_EMITTED: String = "#E69F00"
const COLOR_BROKEN: String = "#F2693B"
const COLOR_ORPHANED: String = "#F0E442"
const COLOR_BUILTIN: String = "#CC79A7"

const DETAIL_MAX_LINES: int = 20
const CANVAS_MIN_HEIGHT: float = 240.0
const BOARD_MIN_HEIGHT: float = 240.0
const FILE_PANE_MIN_WIDTH: float = 260.0
const SPLIT_INITIAL_OFFSET: int = 300
const DETAIL_MIN_HEIGHT: float = 96.0
const VIEW_SIGNALS: String = "signals"
const VIEW_GRAPH: String = "graph"

var _model: SignalVizModel = null
var _filter: SignalVizFilter = SignalVizFilter.new()
var _canvas: SignalVizCanvas = null
var _board: SignalVizBoard = null
var _file_tree: SignalVizFileTree = null
var _view_tabs: TabContainer = null
var _split: HSplitContainer = null
var _search_field: LineEdit = null
var _summary_label: Label = null
var _detail_label: RichTextLabel = null
var _toggles: Dictionary = {}
var _syncing: bool = false
var _selection_kind: String = ""
var _selection_key: String = ""


func _init() -> void:
	add_theme_constant_override("separation", 6)
	_build_ui()


# -- Public API --


## Stores [param model] and pushes it atomically into every view.
func set_model(model: SignalVizModel) -> void:
	_model = model
	_selection_kind = ""
	_selection_key = ""
	if _file_tree != null:
		_file_tree.set_model(model)
		_file_tree.set_filter(_filter)
	if _board != null:
		_board.set_model(model)
		_board.set_filter(_filter)
	if _canvas != null:
		_canvas.set_snapshot(model)
		_canvas.set_filter(_filter)
	_update_summary()
	_show_default_detail()


## Stores [param filter], syncs the toolbar without re-emitting, and redraws.
func set_filter(filter: SignalVizFilter) -> void:
	if filter == null:
		_filter = SignalVizFilter.new()
	else:
		_filter = filter
	_sync_controls_from_filter()
	if _file_tree != null:
		_file_tree.set_filter(_filter)
	if _board != null:
		_board.set_filter(_filter)
	if _canvas != null:
		_canvas.set_filter(_filter)
	_update_summary()


## Rebuilds the summary and refreshes the detail pane from current state.
func refresh() -> void:
	_update_summary()
	if _selection_kind.is_empty() or _selection_key.is_empty():
		_show_default_detail()
	else:
		_update_detail(_selection_kind, _selection_key)


## Returns the embedded graph canvas.
func canvas() -> SignalVizCanvas:
	return _canvas


## Returns the grouped signal board.
func board() -> SignalVizBoard:
	return _board


## Returns the filesystem tree pane.
func file_tree() -> SignalVizFileTree:
	return _file_tree


## Returns the active filter.
func filter() -> SignalVizFilter:
	return _filter


## Switches the right pane between [code]signals[/code] and [code]graph[/code].
func set_view_mode(mode: String) -> void:
	if _view_tabs == null:
		return
	_view_tabs.current_tab = 1 if mode == VIEW_GRAPH else 0


## Selects and centers an element in the divided workspace.
func focus_on(kind: String, key: String) -> void:
	_selection_kind = kind
	_selection_key = key
	if kind == "hub":
		set_view_mode(VIEW_SIGNALS)
		if _board != null:
			_board.focus_signal(key)
		if _file_tree != null:
			_file_tree.set_related_paths(_files_touching_signal(key))
	elif kind == "row":
		if _file_tree != null:
			_file_tree.focus_path(key)
		if _board != null:
			_board.set_related_signals(_signals_touching_file(key))
	if _canvas != null:
		_canvas.select_element(kind, key)
	_update_detail(kind, key)


# -- UI construction --


func _build_ui() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL

	var toolbar: HBoxContainer = HBoxContainer.new()
	toolbar.name = "Toolbar"
	toolbar.add_theme_constant_override("separation", 6)
	add_child(toolbar)

	_search_field = LineEdit.new()
	_search_field.name = "SearchField"
	_search_field.placeholder_text = "Search signals or files…"
	_search_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_field.custom_minimum_size = Vector2(160.0, 0.0)
	_search_field.text_changed.connect(_on_search_changed)
	toolbar.add_child(_search_field)

	var fit_button: Button = Button.new()
	fit_button.name = "FitButton"
	fit_button.text = "Fit"
	fit_button.pressed.connect(_on_fit_pressed)
	toolbar.add_child(fit_button)

	var reset_button: Button = Button.new()
	reset_button.name = "ResetButton"
	reset_button.text = "Reset"
	reset_button.pressed.connect(_on_reset_pressed)
	toolbar.add_child(reset_button)

	var rescan_button: Button = Button.new()
	rescan_button.name = "RescanButton"
	rescan_button.text = "Rescan"
	rescan_button.pressed.connect(_on_rescan_pressed)
	toolbar.add_child(rescan_button)

	var toggles: HFlowContainer = HFlowContainer.new()
	toggles.name = "Toggles"
	toggles.add_theme_constant_override("h_separation", 6)
	toggles.add_theme_constant_override("v_separation", 2)
	add_child(toggles)

	_add_toggle(toggles, "Declared", "declared", "DeclaredToggle")
	_add_toggle(toggles, "Connect", "connected", "ConnectedToggle")
	_add_toggle(toggles, "Emit", "emitted", "EmittedToggle")
	_add_toggle(toggles, "Broken", "broken", "BrokenToggle")
	_add_toggle(toggles, "Orphans", "orphaned", "OrphansToggle")
	_add_toggle(toggles, "Builtins", "builtins", "BuiltinsToggle")

	var legend_row: HBoxContainer = HBoxContainer.new()
	legend_row.name = "LegendRow"
	legend_row.add_theme_constant_override("separation", 12)
	add_child(legend_row)

	var legend: RichTextLabel = RichTextLabel.new()
	legend.name = "LegendLabel"
	legend.bbcode_enabled = true
	legend.fit_content = true
	legend.scroll_active = false
	legend.autowrap_mode = TextServer.AUTOWRAP_OFF
	legend.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	legend.text = _legend_text()
	legend_row.add_child(legend)

	_summary_label = Label.new()
	_summary_label.name = "SummaryLabel"
	_summary_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_summary_label.text = "No signal graph"
	legend_row.add_child(_summary_label)

	_split = HSplitContainer.new()
	_split.name = "Split"
	_split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_split.split_offset = SPLIT_INITIAL_OFFSET
	add_child(_split)

	var file_pane: PanelContainer = PanelContainer.new()
	file_pane.name = "FilePane"
	file_pane.custom_minimum_size = Vector2(FILE_PANE_MIN_WIDTH, 0.0)
	_split.add_child(file_pane)

	var file_vbox: VBoxContainer = VBoxContainer.new()
	file_vbox.name = "FilePaneBody"
	file_vbox.add_theme_constant_override("separation", 4)
	file_pane.add_child(file_vbox)

	var file_header: Label = Label.new()
	file_header.name = "FilePaneHeader"
	file_header.text = "Filesystem"
	file_header.add_theme_color_override("font_color", Color("#9AA0AA"))
	file_header.add_theme_font_size_override("font_size", 12)
	file_vbox.add_child(file_header)

	_file_tree = SignalVizFileTree.new()
	_file_tree.name = "FileTree"
	_file_tree.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_file_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_file_tree.file_selected.connect(_on_file_tree_selected)
	_file_tree.folder_selected.connect(_on_file_tree_folder_selected)
	_file_tree.file_activated.connect(_on_file_tree_activated)
	file_vbox.add_child(_file_tree)

	var right_pane: VBoxContainer = VBoxContainer.new()
	right_pane.name = "RightPane"
	right_pane.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_pane.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_split.add_child(right_pane)

	_view_tabs = TabContainer.new()
	_view_tabs.name = "ViewTabs"
	_view_tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_view_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right_pane.add_child(_view_tabs)

	_board = SignalVizBoard.new()
	_board.name = "Board"
	_board.custom_minimum_size = Vector2(0.0, BOARD_MIN_HEIGHT)
	_board.signal_selected.connect(_on_board_signal_selected)
	_board.signal_activated.connect(_on_board_signal_activated)
	_view_tabs.add_child(_board)
	_view_tabs.set_tab_title(0, "Signals")

	_canvas = SignalVizCanvas.new()
	_canvas.name = "Canvas"
	_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_canvas.custom_minimum_size = Vector2(0.0, CANVAS_MIN_HEIGHT)
	_canvas.selection_changed.connect(_on_canvas_selection_changed)
	_canvas.file_activated.connect(_on_canvas_file_activated)
	_canvas.signal_activated.connect(_on_canvas_signal_activated)
	_canvas.rescan_requested.connect(_on_canvas_rescan_requested)
	_view_tabs.add_child(_canvas)
	_view_tabs.set_tab_title(1, "Graph")
	_view_tabs.current_tab = 0

	_detail_label = RichTextLabel.new()
	_detail_label.name = "DetailLabel"
	_detail_label.bbcode_enabled = true
	_detail_label.scroll_active = true
	_detail_label.custom_minimum_size = Vector2(0.0, DETAIL_MIN_HEIGHT)
	_detail_label.text = _default_detail()
	add_child(_detail_label)


func _add_toggle(
	parent: Container,
	text: String,
	key: String,
	node_name: String
) -> void:
	var button: CheckButton = CheckButton.new()
	button.name = node_name
	button.text = text
	button.button_pressed = _filter_value(key)
	button.toggled.connect(_on_toggle_changed.bind(key))
	parent.add_child(button)
	_toggles[key] = button


func _legend_text() -> String:
	var parts: PackedStringArray = PackedStringArray()
	parts.append("[color=%s]── declared[/color]" % COLOR_DECLARED)
	parts.append("[color=%s]- - connected[/color]" % COLOR_CONNECTED)
	parts.append("[color=%s]··· emitted[/color]" % COLOR_EMITTED)
	parts.append("[color=%s]── ! broken[/color]" % COLOR_BROKEN)
	parts.append("[color=%s]- - orphaned[/color]" % COLOR_ORPHANED)
	parts.append("[color=%s]··· builtin[/color]" % COLOR_BUILTIN)
	return "   ".join(parts)


# -- Filter synchronization --


func _sync_controls_from_filter() -> void:
	_syncing = true
	if _search_field != null:
		var query: String = _filter.signal_query
		if query.is_empty():
			query = _filter.file_query
		_search_field.text = query
	for key: String in _toggles:
		var button: CheckButton = _toggles[key] as CheckButton
		if button != null:
			button.button_pressed = _filter_value(key)
	_syncing = false


func _filter_value(key: String) -> bool:
	match key:
		"declared":
			return _filter.show_declared
		"connected":
			return _filter.show_connected
		"emitted":
			return _filter.show_emitted
		"broken":
			return _filter.show_broken
		"orphaned":
			return _filter.show_orphaned
		"builtins":
			return _filter.show_builtins
		_:
			return true


func _apply_filter_value(key: String, value: bool) -> void:
	match key:
		"declared":
			_filter.show_declared = value
		"connected":
			_filter.show_connected = value
		"emitted":
			_filter.show_emitted = value
		"broken":
			_filter.show_broken = value
		"orphaned":
			_filter.show_orphaned = value
		"builtins":
			_filter.show_builtins = value


func _on_search_changed(text: String) -> void:
	if _syncing:
		return
	_filter.signal_query = text
	_filter.file_query = text
	if _canvas != null:
		_canvas.set_filter(_filter)
	_update_summary()


func _on_toggle_changed(pressed: bool, key: String) -> void:
	if _syncing:
		return
	_apply_filter_value(key, pressed)
	if _canvas != null:
		_canvas.set_filter(_filter)
	_update_summary()


# -- Toolbar actions --


func _on_fit_pressed() -> void:
	if _canvas != null:
		_canvas.fit_to_content()


func _on_reset_pressed() -> void:
	if _canvas != null:
		_canvas.reset_view()


func _on_rescan_pressed() -> void:
	rescan_requested.emit()


func _on_canvas_rescan_requested() -> void:
	rescan_requested.emit()


# -- Pane relays and selection --


func _on_file_tree_selected(path: String) -> void:
	_selection_kind = "row"
	_selection_key = path
	if _board != null:
		_board.set_related_signals(_signals_touching_file(path))
	if _canvas != null:
		_canvas.select_element("row", path)
	_update_detail("row", path)


func _on_file_tree_folder_selected(path: String) -> void:
	_selection_kind = "row"
	_selection_key = path
	if _board != null:
		_board.clear_related()
	if _canvas != null:
		_canvas.select_element("", "")
	_update_detail("row", path)


func _on_file_tree_activated(path: String) -> void:
	file_activated.emit(path)


func _on_board_signal_selected(name: String) -> void:
	_selection_kind = "hub"
	_selection_key = name
	if _file_tree != null:
		_file_tree.set_related_paths(_files_touching_signal(name))
	if _canvas != null:
		_canvas.select_element("hub", name)
	_update_detail("hub", name)


func _on_board_signal_activated(id: String) -> void:
	var entry: Dictionary = _model.find_signal(id)
	signal_activated.emit(String(entry.get("name", id)))


func _on_canvas_selection_changed(kind: String, key: String) -> void:
	_selection_kind = kind
	_selection_key = key
	if kind == "hub":
		if _board != null:
			_board.focus_signal(key)
		if _file_tree != null:
			_file_tree.set_related_paths(_files_touching_signal(key))
	elif kind == "row":
		if _file_tree != null:
			_file_tree.focus_path(key)
		if _board != null:
			_board.set_related_signals(_signals_touching_file(key))
	else:
		if _board != null:
			_board.clear_related()
		if _file_tree != null:
			_file_tree.clear_related()
	_update_detail(kind, key)


func _on_canvas_file_activated(path: String) -> void:
	file_activated.emit(path)


func _on_canvas_signal_activated(id: String) -> void:
	var entry: Dictionary = _model.find_signal(id)
	signal_activated.emit(String(entry.get("name", id)))


func _signals_touching_file(path: String) -> PackedStringArray:
	var names: PackedStringArray = PackedStringArray()
	if _model == null:
		return names
	for signal_entry: Dictionary in _model.signals():
		if _signal_touches_file(signal_entry, path):
			names.append(String(signal_entry["id"]))
	return names


func _files_touching_signal(name: String) -> PackedStringArray:
	var paths: PackedStringArray = PackedStringArray()
	if _model == null:
		return paths
	var entry: Dictionary = _model.find_signal(name)
	if entry.is_empty():
		return paths
	var seen: Dictionary = {}
	for key: String in ["declarations", "connections", "emits", "broken"]:
		for item: Dictionary in entry.get(key, []):
			var path: String = String(item.get("file", ""))
			if path.is_empty() or seen.has(path):
				continue
			seen[path] = true
			paths.append(path)
	return paths


func _signal_touches_file(signal_entry: Dictionary, path: String) -> bool:
	for key: String in ["declarations", "connections", "emits", "broken"]:
		for item: Dictionary in signal_entry.get(key, []):
			if String(item.get("file", "")) == path:
				return true
	return false


func _update_detail(kind: String, key: String) -> void:
	if _detail_label == null:
		return
	if kind.is_empty() or key.is_empty():
		_show_default_detail()
		return
	if kind == "hub":
		_detail_label.text = _hub_detail(key)
	else:
		_detail_label.text = _row_detail(key)


func _show_default_detail() -> void:
	if _detail_label == null:
		return
	_detail_label.text = _default_detail()


# -- Summary and detail text --


func _update_summary() -> void:
	if _summary_label == null:
		return
	if _model == null:
		_summary_label.text = "No signal graph"
		return
	var summary: Dictionary = _model.summary()
	_summary_label.text = "%d files  %d signals  %d broken  %d orphaned" % [
		int(summary.get("files", 0)),
		int(summary.get("signals", 0)),
		int(summary.get("broken", 0)),
		int(summary.get("orphaned", 0))
	]


func _default_detail() -> String:
	if _model == null:
		return "[color=%s]No signal graph loaded. Run a rescan to build one.[/color]" % COLOR_BUILTIN
	var summary: Dictionary = _model.summary()
	var lines: PackedStringArray = PackedStringArray()
	lines.append("[b]Project signal overview[/b]")
	lines.append("Files: %d" % int(summary.get("files", 0)))
	lines.append("Signals: %d" % int(summary.get("signals", 0)))
	lines.append("Broken: %d" % int(summary.get("broken", 0)))
	lines.append("Orphaned: %d" % int(summary.get("orphaned", 0)))
	lines.append("")
	lines.append("Click a file or signal for details.")
	return "\n".join(lines)


func _hub_detail(name: String) -> String:
	if _model == null:
		return _default_detail()
	var entry: Dictionary = _model.find_signal(name)
	if entry.is_empty():
		return "[b]%s[/b]\n\nNo signal entry in the current model." % _escape(name)
	var declarations: Array = entry.get("declarations", [])
	var connections: Array = entry.get("connections", [])
	var emits: Array = entry.get("emits", [])
	var broken: Array = entry.get("broken", [])
	var lines: PackedStringArray = PackedStringArray()
	lines.append("[b]%s[/b]" % _escape(String(entry["name"])))
	lines.append("State: %s" % _escape(String(entry.get("state", "healthy"))))
	lines.append("Declarations: %d  Connections: %d  Emits: %d" % [
		declarations.size(),
		connections.size(),
		emits.size()
	])
	lines.append("")
	var shown: int = 0
	for declaration: Dictionary in declarations:
		if shown >= DETAIL_MAX_LINES:
			break
		lines.append(_location_text(declaration, "declared", ""))
		shown += 1
	for connection: Dictionary in connections:
		if shown >= DETAIL_MAX_LINES:
			break
		lines.append(_location_text(
			connection,
			"connected",
			String(connection.get("target_method", ""))
		))
		shown += 1
	for emit: Dictionary in emits:
		if shown >= DETAIL_MAX_LINES:
			break
		lines.append(_location_text(emit, "emitted", ""))
		shown += 1
	for broken_entry: Dictionary in broken:
		if shown >= DETAIL_MAX_LINES:
			break
		lines.append(_location_text(
			broken_entry,
			"broken",
			String(broken_entry.get("target_method", ""))
		))
		shown += 1
	return "\n".join(lines)


func _folder_detail(path: String) -> String:
	var prefix: String = path if path.ends_with("/") else path + "/"
	var file_count: int = 0
	var signal_count: int = 0
	var connection_count: int = 0
	for file: Dictionary in _model.files():
		var file_path: String = String(file.get("path", ""))
		if not file_path.begins_with(prefix):
			continue
		file_count += 1
		signal_count += int(file.get("signal_count", 0))
		connection_count += int(file.get("connection_count", 0))
	var lines: PackedStringArray = PackedStringArray()
	lines.append("[b]%s[/b]" % _escape(path))
	lines.append("Folder")
	lines.append("Files: %d  Signals: %d  Connections: %d" % [
		file_count, signal_count, connection_count
	])
	lines.append("")
	lines.append("Select a file in the filesystem pane to inspect its wiring.")
	return "\n".join(lines)


func _row_detail(path: String) -> String:
	if _model == null:
		return _default_detail()
	var file: Dictionary = _model.find_file(path)
	if file.is_empty():
		return _folder_detail(path)
	var declarations: Array = file.get("declared", [])
	var connections: Array = file.get("connections", [])
	var emits: Array = file.get("emits", [])
	var lines: PackedStringArray = PackedStringArray()
	lines.append("[b]%s[/b]" % _escape(path))
	lines.append("Type: %s" % _escape(String(file.get("type", "unknown"))))
	lines.append("Declared: %d  Connections: %d  Emits: %d" % [
		int(file.get("signal_count", declarations.size())),
		int(file.get("connection_count", connections.size())),
		int(file.get("emit_count", emits.size()))
	])
	lines.append("")
	lines.append("[b]Signals[/b]")
	var shown: int = 0
	for signal_entry: Dictionary in _model.signals():
		if shown >= DETAIL_MAX_LINES:
			break
		var signal_name: String = String(signal_entry.get("name", ""))
		shown = _append_row_signal_lines(lines, signal_entry, signal_name, path, shown)
	return "\n".join(lines)


func _append_row_signal_lines(
	lines: PackedStringArray,
	signal_entry: Dictionary,
	signal_name: String,
	path: String,
	shown: int
) -> int:
	var declarations: Array = signal_entry.get("declarations", [])
	for declaration: Dictionary in declarations:
		if shown >= DETAIL_MAX_LINES:
			return shown
		if String(declaration.get("file", "")) == path:
			lines.append(_row_signal_line(
				signal_name,
				"declared",
				declaration,
				path
			))
			shown += 1
	var connections: Array = signal_entry.get("connections", [])
	for connection: Dictionary in connections:
		if shown >= DETAIL_MAX_LINES:
			return shown
		if String(connection.get("file", "")) == path:
			lines.append(_row_signal_line(
				signal_name,
				"connected",
				connection,
				path
			))
			shown += 1
	var emits: Array = signal_entry.get("emits", [])
	for emit: Dictionary in emits:
		if shown >= DETAIL_MAX_LINES:
			return shown
		if String(emit.get("file", "")) == path:
			lines.append(_row_signal_line(
				signal_name,
				"emitted",
				emit,
				path
			))
			shown += 1
	var broken: Array = signal_entry.get("broken", [])
	for broken_entry: Dictionary in broken:
		if shown >= DETAIL_MAX_LINES:
			return shown
		if String(broken_entry.get("file", "")) == path:
			lines.append(_row_signal_line(
				signal_name,
				"broken",
				broken_entry,
				path
			))
			shown += 1
	return shown


func _row_signal_line(
	signal_name: String,
	label: String,
	entry: Dictionary,
	path: String
) -> String:
	var line: int = int(entry.get("line", 0))
	return "%s - %s @ %s:%d" % [_escape(signal_name), label, _escape(path), line]


func _location_text(entry: Dictionary, label: String, target: String) -> String:
	var path: String = String(entry.get("file", "res://"))
	var line: int = int(entry.get("line", 0))
	var text: String = "%s:%d  %s" % [_escape(path), line, label]
	if not target.is_empty():
		text = "%s -> %s" % [text, _escape(target)]
	return text


func _escape(text: String) -> String:
	return text.replace("[", "[lb]")
