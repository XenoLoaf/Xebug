## Grouped, scrollable signal board for the Signal Visualizer divided view.
##
## The board renders signals as cards split into [b]BROKEN[/b], [b]ORPHANED[/b],
## and [b]HEALTHY[/b] sections. Category filters hide cards, while search queries
## only dim them. Selection is single-card; activation is a double-click.
##
## @tutorial: planning/Xebug_SignalViz/REDESIGN_V1.1_DIVIDED_VIEW.md
class_name SignalVizBoard
extends ScrollContainer


## Emitted when a card is selected with its signal ID.
signal signal_selected(id: String)
## Emitted when a card is activated by a double-click with its signal ID.
signal signal_activated(id: String)

const STATE_BROKEN: String = "broken"
const STATE_ORPHANED: String = "orphaned"
const STATE_HEALTHY: String = "healthy"

const SECTION_ORDER: Array[String] = [STATE_BROKEN, STATE_ORPHANED, STATE_HEALTHY]

const COLOR_BROKEN: Color = Color("#F2693B")
const COLOR_ORPHANED: Color = Color("#F0E442")
const COLOR_HEALTHY: Color = Color("#56B4E9")
const COLOR_TEXT: Color = Color("#D7DEE8")
const COLOR_MUTED: Color = Color("#8A94A3")
const COLOR_CARD_BG: Color = Color("#1B2029")
const COLOR_CARD_BG_HOVER: Color = Color("#262E3A")
const COLOR_CARD_BG_SELECTED: Color = Color("#2C3644")
const COLOR_CARD_BG_RELATED: Color = Color("#222B36")
const COLOR_CARD_BORDER: Color = Color("#333C49")
const COLOR_RELATED_BORDER: Color = Color("#C9D6E6")
const COLOR_SELECTED_BORDER: Color = Color("#FFFFFF")

const CARD_MIN_WIDTH: float = 240.0
const MAX_RELATED_FILES: int = 3
const SPOTLIGHT_ALPHA: float = 0.22
const UNRELATED_ALPHA: float = 0.55

var _model: SignalVizModel = null
var _filter: SignalVizFilter = SignalVizFilter.new()
var _content: VBoxContainer = null
var _empty_label: Label = null
var _sections: Dictionary = {}
var _section_members: Dictionary = {}
var _entries: Dictionary = {}
var _cards: Dictionary = {}
var _related: Dictionary = {}
var _selected_name: String = ""
var _hovered_name: String = ""


func _init() -> void:
	_build_ui()
	_rebuild()


# -- Public API --


## Rebuilds the board from [param model]. Clears selection and related state.
func set_model(model: SignalVizModel) -> void:
	_model = model
	_selected_name = ""
	_hovered_name = ""
	_related.clear()
	_rebuild()


## Stores [param filter] and reapplies category visibility and search spotlight.
func set_filter(filter: SignalVizFilter) -> void:
	_filter = filter if filter != null else SignalVizFilter.new()
	_apply_filter()


## Selects [param name], scrolls its card into view, and updates its style.
## Does nothing when the signal has no visible card.
func focus_signal(name: String) -> void:
	if not _entries.has(name):
		return
	var data: Dictionary = _entries[name] as Dictionary
	var card: PanelContainer = data.get("card", null) as PanelContainer
	if card == null or not card.visible:
		return
	_select_internal(name, false)
	if is_inside_tree():
		ensure_control_visible(card)


## Highlights the cards in [param names] and dims the rest slightly.
func set_related_signals(names: PackedStringArray) -> void:
	_related.clear()
	for name: String in names:
		if _entries.has(name):
			_related[name] = true
	_refresh_all_cards()


## Removes related-signal highlighting and restores normal card alpha.
func clear_related() -> void:
	if _related.is_empty():
		return
	_related.clear()
	_refresh_all_cards()


## Returns the selected signal ID, or an empty string.
func selected_signal() -> String:
	return _selected_name


## Returns the number of cards currently visible under the category filter.
func card_count() -> int:
	var count: int = 0
	for name: String in _cards:
		var card: PanelContainer = _cards[name] as PanelContainer
		if card != null and card.visible:
			count += 1
	return count


## Returns the number of sections currently visible (those with visible cards).
func section_count() -> int:
	var count: int = 0
	for state: String in _sections:
		var section: Dictionary = _sections[state] as Dictionary
		var root: VBoxContainer = section.get("root", null) as VBoxContainer
		if root != null and root.visible:
			count += 1
	return count


## Returns the current spotlight alpha for [param name], or 0.0 when absent.
func card_alpha(name: String) -> float:
	if not _entries.has(name):
		return 0.0
	var data: Dictionary = _entries[name] as Dictionary
	var card: PanelContainer = data.get("card", null) as PanelContainer
	if card == null:
		return 0.0
	return card.modulate.a


# -- UI construction --


func _build_ui() -> void:
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL

	_content = VBoxContainer.new()
	_content.name = "Content"
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 10)
	add_child(_content)


func _rebuild() -> void:
	_clear_content()
	_sections.clear()
	_section_members.clear()
	_entries.clear()
	_cards.clear()

	for state: String in SECTION_ORDER:
		_create_section(state)

	if _model != null:
		for entry: Dictionary in _model.signals():
			var id: String = String(entry.get("id", ""))
			if id.is_empty():
				continue
			var state: String = String(entry.get("state", STATE_HEALTHY))
			if not _sections.has(state):
				state = STATE_HEALTHY
			var members: Array = _section_members[state] as Array
			members.append(id)
			_add_card(id, entry, state)

	_build_empty_label()
	_apply_filter()


func _create_section(state: String) -> void:
	var root: VBoxContainer = VBoxContainer.new()
	root.name = "Section_%s" % state
	root.set_meta("section_state", state)
	root.add_theme_constant_override("separation", 6)
	_content.add_child(root)

	var header: Label = Label.new()
	header.name = "Header"
	header.text = state.to_upper()
	header.add_theme_color_override("font_color", _state_color(state))
	header.add_theme_font_size_override("font_size", 13)
	root.add_child(header)

	var flow: HFlowContainer = HFlowContainer.new()
	flow.name = "Flow"
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	flow.add_theme_constant_override("h_separation", 8)
	flow.add_theme_constant_override("v_separation", 8)
	root.add_child(flow)

	_sections[state] = {"root": root, "header": header, "flow": flow}
	_section_members[state] = []


func _build_empty_label() -> void:
	_empty_label = Label.new()
	_empty_label.name = "EmptyState"
	_empty_label.text = "No signals match the current filter."
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_empty_label.custom_minimum_size = Vector2(0.0, 48.0)
	_empty_label.add_theme_color_override("font_color", COLOR_MUTED)
	_empty_label.visible = false
	_content.add_child(_empty_label)


func _clear_content() -> void:
	if _content == null:
		return
	for child: Node in _content.get_children():
		_content.remove_child(child)
		child.free()


func _add_card(id: String, entry: Dictionary, state: String) -> void:
	var name: String = String(entry["name"])
	var card: PanelContainer = PanelContainer.new()
	card.name = "Card_%s" % name.replace("/", "_").replace(":", "_")
	card.custom_minimum_size = Vector2(CARD_MIN_WIDTH, 0.0)
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	card.set_meta("signal_name", name)
	card.set_meta("signal_id", id)
	card.set_meta("state", state)
	card.set_meta("selected", false)
	card.set_meta("related", false)

	var body: VBoxContainer = VBoxContainer.new()
	body.name = "Body"
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_theme_constant_override("separation", 4)
	card.add_child(body)

	body.add_child(_build_name_label(name, state))
	body.add_child(_build_state_row(state))

	var stats: Label = _build_label(
		"%d decl · %d conn · %d emit" % [
			(entry.get("declarations", []) as Array).size(),
			(entry.get("connections", []) as Array).size(),
			(entry.get("emits", []) as Array).size()
		],
		COLOR_MUTED,
		11
	)
	stats.name = "Stats"
	body.add_child(stats)

	var related_text: String = _related_files_text(entry)
	if not related_text.is_empty():
		var related_label: Label = _build_label(related_text, COLOR_MUTED, 11)
		related_label.name = "RelatedFiles"
		body.add_child(related_label)

	var targets_text: String = _broken_targets_text(entry)
	if not targets_text.is_empty():
		var targets_label: Label = _build_label(targets_text, COLOR_BROKEN, 11)
		targets_label.name = "Targets"
		body.add_child(targets_label)

	card.gui_input.connect(_on_card_gui_input.bind(id))
	card.mouse_entered.connect(_on_card_mouse_entered.bind(id))
	card.mouse_exited.connect(_on_card_mouse_exited.bind(id))

	var section: Dictionary = _sections[state] as Dictionary
	var flow: HFlowContainer = section.get("flow", null) as HFlowContainer
	if flow != null:
		flow.add_child(card)

	_entries[id] = {"card": card, "entry": entry, "state": state}
	_cards[id] = card


func _build_name_label(name: String, state: String) -> RichTextLabel:
	var label: RichTextLabel = RichTextLabel.new()
	label.name = "Name"
	label.bbcode_enabled = true
	label.fit_content = true
	label.scroll_active = false
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("normal_font_size", 14)
	label.text = "[b][color=#%s]%s[/color][/b]" % [_state_color(state).to_html(false), name]
	return label


func _build_state_row(state: String) -> HBoxContainer:
	var row: HBoxContainer = HBoxContainer.new()
	row.name = "State"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 6)

	var marker: Label = _build_label(_state_marker(state), _state_color(state), 13)
	marker.name = "Marker"
	row.add_child(marker)

	var state_label: Label = _build_label(state.to_upper(), _state_color(state), 11)
	state_label.name = "StateLabel"
	row.add_child(state_label)
	return row


func _build_label(text: String, color: Color, font_size: int) -> Label:
	var label: Label = Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_color_override("font_color", color)
	label.add_theme_font_size_override("font_size", font_size)
	return label


# -- Content helpers --


func _related_files_text(entry: Dictionary) -> String:
	var seen: Dictionary = {}
	var files: PackedStringArray = PackedStringArray()
	for key: String in ["declarations", "connections", "emits", "broken"]:
		for item: Dictionary in entry.get(key, []):
			var path: String = String(item.get("file", ""))
			if path.is_empty() or seen.has(path):
				continue
			seen[path] = true
			files.append(path.get_file())

	if files.is_empty():
		return ""

	var shown: PackedStringArray = PackedStringArray()
	for index: int in range(mini(MAX_RELATED_FILES, files.size())):
		shown.append(files[index])
	var text: String = ", ".join(shown)
	if files.size() > MAX_RELATED_FILES:
		text += " +%d" % (files.size() - MAX_RELATED_FILES)
	return "files: " + text


func _broken_targets_text(entry: Dictionary) -> String:
	var targets: PackedStringArray = PackedStringArray()
	var seen: Dictionary = {}
	for broken: Dictionary in entry.get("broken", []):
		var method: String = String(broken.get("target_method", ""))
		if method.is_empty() or seen.has(method):
			continue
		seen[method] = true
		targets.append(method)
	if targets.is_empty():
		return ""
	return "target: " + ", ".join(targets)


func _state_color(state: String) -> Color:
	match state:
		STATE_BROKEN:
			return COLOR_BROKEN
		STATE_ORPHANED:
			return COLOR_ORPHANED
		_:
			return COLOR_HEALTHY


func _state_marker(state: String) -> String:
	match state:
		STATE_BROKEN:
			return "!"
		STATE_ORPHANED:
			return "○"
		_:
			return "●"


# -- Filtering and visual state --


func _apply_filter() -> void:
	var total_visible: int = 0
	for state: String in SECTION_ORDER:
		if not _sections.has(state):
			continue
		var members: Array = _section_members[state] as Array
		var visible_count: int = 0
		for name: String in members:
			var data: Dictionary = _entries[name] as Dictionary
			var entry: Dictionary = data.get("entry", {}) as Dictionary
			var card: PanelContainer = data.get("card", null) as PanelContainer
			if card == null:
				continue
			var allowed: bool = _filter == null or _filter.allows_signal(name, entry)
			card.visible = allowed
			if allowed:
				visible_count += 1
				total_visible += 1
			_apply_card_visual(name)

		var section: Dictionary = _sections[state] as Dictionary
		var root: VBoxContainer = section.get("root", null) as VBoxContainer
		var header: Label = section.get("header", null) as Label
		if root != null:
			root.visible = visible_count > 0
		if header != null:
			header.text = "%s (%d)" % [state.to_upper(), visible_count]

	if _empty_label != null:
		_empty_label.visible = total_visible == 0


func _refresh_all_cards() -> void:
	for name: String in _entries:
		_apply_card_visual(name)


func _apply_card_visual(name: String) -> void:
	if not _entries.has(name):
		return
	var data: Dictionary = _entries[name] as Dictionary
	var card: PanelContainer = data.get("card", null) as PanelContainer
	if card == null:
		return
	var state: String = String(data.get("state", STATE_HEALTHY))
	var entry: Dictionary = data.get("entry", {}) as Dictionary
	var selected: bool = name == _selected_name
	var hovered: bool = name == _hovered_name
	var related_active: bool = not _related.is_empty()
	var related: bool = _related.has(name)

	card.add_theme_stylebox_override(
		"panel",
		_build_card_style(state, selected, hovered, related)
	)
	card.set_meta("selected", selected)
	card.set_meta("related", related)
	card.modulate = Color(
		1.0, 1.0, 1.0, _card_alpha(entry, related, related_active)
	)


func _card_alpha(
	entry: Dictionary,
	related: bool,
	related_active: bool
) -> float:
	if _filter != null and not _entry_matches_query(entry):
		return SPOTLIGHT_ALPHA
	if related_active and not related:
		return UNRELATED_ALPHA
	return 1.0


func _entry_matches_query(entry: Dictionary) -> bool:
	if _filter == null or not _filter.has_query():
		return true
	if _filter.matches_query(String(entry["name"])):
		return true
	for key: String in ["declarations", "connections", "emits", "broken"]:
		for item: Dictionary in entry.get(key, []):
			if _filter.matches_query(String(item.get("file", ""))):
				return true
	return false


func _build_card_style(
	state: String,
	selected: bool,
	hovered: bool,
	related: bool
) -> StyleBoxFlat:
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = COLOR_CARD_BG
	if hovered and not selected:
		style.bg_color = COLOR_CARD_BG_HOVER
	if related and not selected:
		style.bg_color = COLOR_CARD_BG_RELATED
	if selected:
		style.bg_color = COLOR_CARD_BG_SELECTED

	style.set_corner_radius_all(4)
	style.set_border_width_all(1)
	style.border_color = _state_color(state)

	if related and not selected:
		style.set_border_width_all(2)
		style.border_color = COLOR_RELATED_BORDER
	if selected:
		style.set_border_width_all(3)
		style.border_color = COLOR_SELECTED_BORDER

	style.set_content_margin_all(10)
	return style


# -- Selection and input --


func _select_internal(name: String, emit_selection: bool) -> void:
	if not _entries.has(name):
		return
	var previous: String = _selected_name
	_selected_name = name
	if not previous.is_empty() and previous != name:
		_apply_card_visual(previous)
	_apply_card_visual(name)
	if emit_selection:
		signal_selected.emit(name)


func _on_card_gui_input(event: InputEvent, name: String) -> void:
	if not (event is InputEventMouseButton):
		return
	var mouse_event: InputEventMouseButton = event as InputEventMouseButton
	if mouse_event.button_index != MOUSE_BUTTON_LEFT or not mouse_event.pressed:
		return
	if mouse_event.double_click:
		_select_internal(name, false)
		signal_activated.emit(name)
	else:
		_select_internal(name, true)
	accept_event()


func _on_card_mouse_entered(name: String) -> void:
	_hovered_name = name
	_apply_card_visual(name)


func _on_card_mouse_exited(name: String) -> void:
	if _hovered_name == name:
		_hovered_name = ""
	_apply_card_visual(name)
