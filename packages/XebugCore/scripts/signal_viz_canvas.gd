## Zoomable, pannable renderer for the project signal graph.
##
## Presentation only: rows, hubs, and arrows come from [SignalVizLayout], which
## is built from one [SignalVizModel] snapshot. The canvas never scans files and
## never owns watch state.
##
## Rendering uses a screen-space background plus a world-space draw transform.
## Rows are drawn over hubs, arrows are drawn under both, and hit-testing follows
## the same order. Geometry is culled against the visible world rect and cached
## until the layout version changes.
##
## @tutorial: planning/Xebug_SignalViz/REDESIGN_V1.0.md
class_name SignalVizCanvas
extends Control


## Emitted when the selected row or hub changes. [param kind] is "row" or "hub".
signal selection_changed(kind: String, key: String)
## Emitted when the hovered row or hub changes. [param kind] is "row" or "hub".
signal hover_changed(kind: String, key: String)
## Emitted on double-click of a file row. [param path] is a `res://` path.
signal file_activated(path: String)
## Emitted on double-click of a signal hub. [param name] is the signal name.
signal signal_activated(name: String)
## Emitted when the user asks for a fresh scan.
signal rescan_requested()

const ZOOM_MIN: float = 0.12
const ZOOM_MAX: float = 3.0
const ZOOM_STEP: float = 1.12
const FIT_PADDING: float = 48.0
const CULL_PADDING: float = 64.0
const LOD_STRUCTURE_MAX: float = 0.35
const LOD_LABELS_MAX: float = 0.65

const BG_COLOR: Color = Color("#111318")
const PANEL_COLOR: Color = Color("#1A1D24")
const TEXT_COLOR: Color = Color("#E6E6E6")
const MUTED_COLOR: Color = Color("#9AA0AA")
const GRID_COLOR: Color = Color(0.20, 0.22, 0.27, 0.55)
const HOVER_COLOR: Color = Color(0.22, 0.25, 0.33, 0.85)
const SELECT_COLOR: Color = Color("#56B4E9")
const DIMMED_ALPHA: float = 0.16

const COLOR_DECLARED: Color = Color("#56B4E9")
const COLOR_CONNECTED: Color = Color("#009E73")
const COLOR_EMITTED: Color = Color("#E69F00")
const COLOR_BROKEN: Color = Color("#F2693B")
const COLOR_ORPHANED: Color = Color("#F0E442")
const COLOR_BUILTIN: Color = Color("#CC79A7")

const STYLE_SOLID: String = "solid"
const STYLE_DASHED: String = "dashed"
const STYLE_DOTTED: String = "dotted"

const ROW_ICON_WIDTH: float = 16.0
const ROW_ICON_HEIGHT: float = 14.0
const ARROW_SEGMENTS: int = 22
const ARROW_SEGMENTS_LOW: int = 10
const DASH_LENGTH: float = 6.0
const DASH_GAP: float = 4.0
const DOT_LENGTH: float = 1.2
const DOT_GAP: float = 4.0

var _model: SignalVizModel = null
var _layout: SignalVizLayout = SignalVizLayout.new()
var _filter: SignalVizFilter = SignalVizFilter.new()
var _expanded: Dictionary = {}

var _zoom: float = 1.0
var _view_offset: Vector2 = Vector2.ZERO
var _is_panning: bool = false
var _pan_start_mouse: Vector2 = Vector2.ZERO
var _pan_start_offset: Vector2 = Vector2.ZERO

var _hover_kind: String = ""
var _hover_key: String = ""
var _selected_kind: String = ""
var _selected_key: String = ""
var _last_click_msec: int = 0

var _flat_rows: Array[Dictionary] = []
var _hubs: Array[Dictionary] = []
var _arrows: Array[Dictionary] = []
var _file_anchors: Dictionary = {}

var _arrow_points: Array[PackedVector2Array] = []
var _arrow_styles: Array[String] = []
var _arrow_roles: Array[String] = []
var _arrow_kinds: Array[String] = []
var _arrow_signals: Array[String] = []
var _arrow_rows: Array[PackedInt32Array] = []
var _geometry_version: int = -1

var _font: Font = null
var _font_size: int = 14
var _small_font_size: int = 12
var _text_width_cache: Dictionary = {}
var _fit_pending: bool = false
var _has_fitted: bool = false
var _legacy_tree: Dictionary = {}


func _init() -> void:
	mouse_filter = MOUSE_FILTER_STOP
	focus_mode = FOCUS_ALL
	clip_contents = true
	size_flags_horizontal = SIZE_EXPAND_FILL
	size_flags_vertical = SIZE_EXPAND_FILL


func _ready() -> void:
	_font = get_theme_default_font()
	if _font == null:
		_font = ThemeDB.fallback_font
	_font_size = get_theme_default_font_size()
	if _font_size <= 0:
		_font_size = 14
	_small_font_size = maxi(10, _font_size - 2)
	resized.connect(_on_resized)


func _on_resized() -> void:
	if _fit_pending and size.x > 1.0 and size.y > 1.0:
		fit_to_content()
	queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_MOUSE_EXIT or what == NOTIFICATION_FOCUS_EXIT:
		_is_panning = false
		queue_redraw()


# ── Public API ─────────────────────────────────────────────────────


## Atomically replaces the model and rebuilds rows, hubs, arrows, and the
## selection. Call order relative to [method set_filter] does not matter.
func set_snapshot(model: SignalVizModel) -> void:
	_model = model
	if _model == null:
		_expanded = {}
		_layout.rebuild(null, {})
		_flat_rows = []
		_hubs = []
		_arrows = []
		_file_anchors = {}
		_clear_selection()
		_invalidate_geometry()
		queue_redraw()
		return

	var root: Dictionary = SignalVizTree.build(_model)
	_expanded = SignalVizTree.default_expansion(root)
	_rebuild_layout()
	if _selected_kind == "row" and _layout.row_index_for_path(_selected_key) < 0:
		_clear_selection()
	elif _selected_kind == "hub" and _layout.hub_index_for_signal(_selected_key) < 0:
		_clear_selection()

	if not _has_fitted and _flat_rows.size() > 0:
		_has_fitted = true
		_fit_pending = true
		call_deferred("_deferred_fit")


## Replaces the filter and redraws. Filtering never changes world geometry.
func set_filter(filter: SignalVizFilter) -> void:
	if filter == null:
		_filter = SignalVizFilter.new()
	else:
		_filter = filter
	queue_redraw()


## Returns the active filter.
func filter() -> SignalVizFilter:
	return _filter


## Resets zoom and pan to the default 1:1 view at the origin.
func reset_view() -> void:
	_zoom = 1.0
	_view_offset = Vector2.ZERO
	_has_fitted = true
	_fit_pending = false
	queue_redraw()


## Fits the whole graph into the current control rect.
func fit_to_content() -> void:
	var bounds: Rect2 = _layout.bounds()
	if bounds.size.x <= 0.0 or bounds.size.y <= 0.0:
		reset_view()
		return
	var available: Vector2 = size - Vector2(FIT_PADDING, FIT_PADDING) * 2.0
	if available.x <= 1.0 or available.y <= 1.0:
		_fit_pending = true
		return
	var target_zoom: float = minf(available.x / bounds.size.x, available.y / bounds.size.y)
	_zoom = clampf(target_zoom, ZOOM_MIN, 1.6)
	_view_offset = size * 0.5 - bounds.get_center() * _zoom
	_has_fitted = true
	_fit_pending = false
	queue_redraw()


## Centers and selects a signal hub or a file row.
func focus_on(kind: String, key: String) -> void:
	var rect: Rect2 = Rect2()
	if kind == "hub":
		var hub_index: int = _layout.hub_index_for_signal(key)
		if hub_index >= 0:
			rect = _layout.hub_rect(hub_index)
	elif kind == "row":
		var row_index: int = _layout.row_index_for_path(key)
		if row_index >= 0:
			rect = _layout.row_rect(row_index)
	if rect.size == Vector2.ZERO:
		return
	_zoom = clampf(maxf(_zoom, 0.8), ZOOM_MIN, ZOOM_MAX)
	_view_offset = size * 0.5 - rect.get_center() * _zoom
	_has_fitted = true
	_fit_pending = false
	_select(kind, key, false)
	queue_redraw()


## Selects an element without changing zoom or pan and without emitting
## [signal selection_changed]. Used for cross-pane synchronization.
func select_element(kind: String, key: String) -> void:
	if kind == "row" and _layout.row_index_for_path(key) >= 0:
		_selected_kind = "row"
		_selected_key = key
	elif kind == "hub" and _layout.hub_index_for_signal(key) >= 0:
		_selected_kind = "hub"
		_selected_key = key
	else:
		_selected_kind = ""
		_selected_key = ""
	queue_redraw()


## Returns the current zoom factor.
func zoom() -> float:
	return _zoom


## Returns the current world-to-screen offset.
func view_offset() -> Vector2:
	return _view_offset


## Returns the selected element kind ("row", "hub", or "").
func selected_kind() -> String:
	return _selected_kind


## Returns the selected element key (path or signal ID).
func selected_key() -> String:
	return _selected_key


## Converts a control-local screen position to world space.
func screen_to_world(screen_pos: Vector2) -> Vector2:
	return (screen_pos - _view_offset) / _zoom


## Converts a world position to control-local screen space.
func world_to_screen(world_pos: Vector2) -> Vector2:
	return world_pos * _zoom + _view_offset


## Legacy seam: stores a tree for compatibility, then rebuilds visible rows.
func set_tree_data(data: Dictionary) -> void:
	_legacy_tree = data
	if _model == null:
		_flat_rows = SignalVizTree.flatten(data, SignalVizTree.default_expansion(data))
		_file_anchors = SignalVizTree.anchors(_flat_rows)
		queue_redraw()


## Legacy seam: builds a model from one scan and audit report.
func set_signal_data(audit: Dictionary, scan_data: Dictionary) -> void:
	var model: SignalVizModel = SignalVizModel.from_scan(scan_data, audit)
	set_snapshot(model)


# ── Layout synchronization ─────────────────────────────────────────


func _rebuild_layout() -> void:
	_layout.rebuild(_model, _expanded)
	_flat_rows = _layout.rows()
	_hubs = _layout.hubs()
	_arrows = _layout.arrows()
	_file_anchors = SignalVizTree.anchors(_flat_rows)
	_invalidate_geometry()
	queue_redraw()


func _deferred_fit() -> void:
	if _fit_pending:
		return
	if size.x > 1.0 and size.y > 1.0:
		fit_to_content()


func _invalidate_geometry() -> void:
	_geometry_version = -1
	_arrow_points.clear()
	_arrow_styles.clear()
	_arrow_roles.clear()
	_arrow_kinds.clear()
	_arrow_signals.clear()
	_arrow_rows.clear()
	_text_width_cache.clear()


# ── Input ──────────────────────────────────────────────────────────


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		_on_mouse_button(event as InputEventMouseButton)
	elif event is InputEventMouseMotion:
		_on_mouse_motion(event as InputEventMouseMotion)
	elif event is InputEventKey:
		_on_key(event as InputEventKey)


func _on_mouse_button(event: InputEventMouseButton) -> void:
	if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
		_zoom_at(event.position, _zoom * ZOOM_STEP)
		accept_event()
		return
	if event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
		_zoom_at(event.position, _zoom / ZOOM_STEP)
		accept_event()
		return

	if event.button_index == MOUSE_BUTTON_MIDDLE or event.button_index == MOUSE_BUTTON_RIGHT:
		if event.pressed:
			_is_panning = true
			_pan_start_mouse = event.position
			_pan_start_offset = _view_offset
			mouse_default_cursor_shape = CURSOR_DRAG
			accept_event()
		else:
			_is_panning = false
			mouse_default_cursor_shape = CURSOR_ARROW
			accept_event()
		return

	if event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		grab_focus()
		if event.double_click:
			_activate_at(event.position)
		else:
			_select_at(event.position)
		accept_event()


func _on_mouse_motion(event: InputEventMouseMotion) -> void:
	if _is_panning:
		_view_offset = _pan_start_offset + (event.position - _pan_start_mouse)
		queue_redraw()
		accept_event()
		return

	var hit: Dictionary = _layout.hit_test(screen_to_world(event.position))
	var kind: String = String(hit.get("kind", ""))
	if kind == "none":
		kind = ""
	var key: String = String(hit.get("key", ""))
	if kind != _hover_kind or key != _hover_key:
		_hover_kind = kind
		_hover_key = key
		if kind == "row" or kind == "hub":
			mouse_default_cursor_shape = CURSOR_POINTING_HAND
		else:
			mouse_default_cursor_shape = CURSOR_ARROW
		hover_changed.emit(kind, key)
		queue_redraw()


func _on_key(event: InputEventKey) -> void:
	if not event.pressed or event.echo:
		return
	match event.keycode:
		KEY_0:
			reset_view()
			accept_event()
		KEY_F:
			fit_to_content()
			accept_event()
		KEY_EQUAL, KEY_PLUS, KEY_KP_ADD:
			_zoom_at(size * 0.5, _zoom * ZOOM_STEP)
			accept_event()
		KEY_MINUS, KEY_KP_SUBTRACT:
			_zoom_at(size * 0.5, _zoom / ZOOM_STEP)
			accept_event()
		KEY_ESCAPE:
			_clear_selection()
			queue_redraw()
			accept_event()
		KEY_ENTER, KEY_KP_ENTER:
			_activate_selection()
			accept_event()
		KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN:
			var step: float = 48.0
			if event.keycode == KEY_LEFT:
				_view_offset.x += step
			elif event.keycode == KEY_RIGHT:
				_view_offset.x -= step
			elif event.keycode == KEY_UP:
				_view_offset.y += step
			else:
				_view_offset.y -= step
			queue_redraw()
			accept_event()


func _select_at(screen_pos: Vector2) -> void:
	var hit: Dictionary = _layout.hit_test(screen_to_world(screen_pos))
	var kind: String = String(hit.get("kind", ""))
	var index: int = int(hit.get("index", -1))
	if kind == "row" and index >= 0:
		var row: Dictionary = _flat_rows[index]
		if bool(row.get("is_dir", false)):
			_toggle_expand(String(row.get("path", "")))
			return
		_select("row", String(row.get("path", "")), true)
		return
	if kind == "hub" and index >= 0:
		_select("hub", String(hit.get("key", "")), true)
		return
	_clear_selection()
	queue_redraw()


func _activate_at(screen_pos: Vector2) -> void:
	var hit: Dictionary = _layout.hit_test(screen_to_world(screen_pos))
	var kind: String = String(hit.get("kind", ""))
	if kind == "row":
		var index: int = int(hit.get("index", -1))
		if index >= 0 and bool(_flat_rows[index].get("is_file", false)):
			file_activated.emit(String(_flat_rows[index].get("path", "")))
	elif kind == "hub":
		signal_activated.emit(String(hit.get("key", "")))


func _activate_selection() -> void:
	if _selected_kind == "row":
		file_activated.emit(_selected_key)
	elif _selected_kind == "hub":
		signal_activated.emit(_selected_key)


func _toggle_expand(path: String) -> void:
	if path.is_empty():
		return
	if _expanded.has(path):
		_expanded.erase(path)
	else:
		_expanded[path] = true
	_rebuild_layout()


func _select(kind: String, key: String, notify: bool) -> void:
	if kind == _selected_kind and key == _selected_key:
		return
	_selected_kind = kind
	_selected_key = key
	if notify:
		selection_changed.emit(kind, key)
	queue_redraw()


func _clear_selection() -> void:
	if _selected_kind.is_empty() and _selected_key.is_empty():
		return
	_selected_kind = ""
	_selected_key = ""
	selection_changed.emit("", "")


func _zoom_at(screen_point: Vector2, target_zoom: float) -> void:
	var world_before: Vector2 = screen_to_world(screen_point)
	_zoom = clampf(target_zoom, ZOOM_MIN, ZOOM_MAX)
	_view_offset = screen_point - world_before * _zoom
	queue_redraw()


func _screen_to_world(screen_pos: Vector2) -> Vector2:
	return screen_to_world(screen_pos)


func _world_to_screen(world_pos: Vector2) -> Vector2:
	return world_to_screen(world_pos)


# ── Drawing ────────────────────────────────────────────────────────


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BG_COLOR)
	if _model == null or _flat_rows.is_empty():
		_draw_empty_state()
		_draw_hud()
		return

	draw_set_transform(_view_offset, 0.0, Vector2(_zoom, _zoom))
	var view: Rect2 = _world_view_rect()
	_ensure_arrow_geometry()
	_draw_arrows(view)
	_draw_hubs(view)
	_draw_rows(view)
	_draw_tree_guides(view)
	_draw_selection_outline()
	draw_set_transform(Vector2.ZERO)
	_draw_hud()


func _draw_empty_state() -> void:
	draw_string(
		_font,
		Vector2(0.0, size.y * 0.5 - 24.0),
		"No signal graph yet.",
		HORIZONTAL_ALIGNMENT_CENTER,
		size.x,
		_font_size + 4,
		TEXT_COLOR
	)
	draw_string(
		_font,
		Vector2(0.0, size.y * 0.5 + 6.0),
		"Run signal.viz.rescan or open Signal Visualizer from the editor.",
		HORIZONTAL_ALIGNMENT_CENTER,
		size.x,
		_small_font_size,
		MUTED_COLOR
	)


func _draw_hud() -> void:
	var zoom_text: String = "%d%%" % int(round(_zoom * 100.0))
	draw_string(
		_font,
		Vector2(10.0, size.y - 12.0),
		zoom_text,
		HORIZONTAL_ALIGNMENT_LEFT,
		-1,
		_small_font_size,
		MUTED_COLOR
	)
	if _filter.has_query():
		var hidden_text: String = "Search: %s" % _active_query()
		draw_string(
			_font,
			Vector2(60.0, size.y - 12.0),
			hidden_text,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			_small_font_size,
			COLOR_DECLARED
		)


func _draw_rows(view: Rect2) -> void:
	for index: int in range(_flat_rows.size()):
		var row: Dictionary = _flat_rows[index]
		var rect: Rect2 = _layout.row_rect(index)
		if not view.intersects(rect):
			continue
		if not _filter.allows_file(String(row.get("path", "")), row):
			continue
		_draw_row(index, row, rect)


func _draw_row(index: int, row: Dictionary, rect: Rect2) -> void:
	var path: String = String(row.get("path", ""))
	var is_dir: bool = bool(row.get("is_dir", false))
	var is_file: bool = bool(row.get("is_file", false))
	var file_type: String = String(row.get("file_type", ""))
	var is_hovered: bool = _hover_kind == "row" and _hover_key == path
	var is_selected: bool = _selected_kind == "row" and _selected_key == path
	var dimmed: bool = _is_row_dimmed(path)
	var alpha: float = 1.0
	if dimmed:
		alpha = DIMMED_ALPHA

	if is_hovered or is_selected:
		var fill: Color = HOVER_COLOR
		fill.a *= alpha
		draw_rect(Rect2(rect.position - Vector2(4.0, 1.0), rect.size + Vector2(8.0, 2.0)), fill)

	var icon_color: Color = _row_icon_color(is_dir, file_type)
	icon_color.a *= alpha
	var icon_origin: Vector2 = rect.position + Vector2(2.0, (rect.size.y - ROW_ICON_HEIGHT) * 0.5)
	if is_dir:
		_draw_folder_icon(icon_origin, icon_color, bool(row.get("expanded", false)))
	else:
		_draw_file_icon(icon_origin, icon_color, file_type)

	var baseline: float = rect.position.y + (rect.size.y + _font.get_ascent(_font_size) - _font.get_descent(_font_size)) * 0.5
	var name_color: Color = _row_name_color(is_dir, file_type)
	name_color.a *= alpha
	var text_x: float = rect.position.x + ROW_ICON_WIDTH + 4.0
	if _zoom >= LOD_LABELS_MAX:
		var available_width: float = rect.size.x - ROW_ICON_WIDTH - 10.0
		draw_string(
			_font,
			Vector2(text_x, baseline),
			String(row.get("name", "")),
			HORIZONTAL_ALIGNMENT_LEFT,
			available_width,
			_font_size,
			name_color
		)

	if is_file and _zoom >= LOD_LABELS_MAX:
		var info: String = _row_info(row)
		if not info.is_empty():
			var info_width: float = _text_width(info, _small_font_size)
			var info_x: float = rect.position.x + rect.size.x - info_width
			if info_x > text_x + 24.0:
				var info_color: Color = MUTED_COLOR
				info_color.a *= alpha
				draw_string(
					_font,
					Vector2(info_x, baseline),
					info,
					HORIZONTAL_ALIGNMENT_LEFT,
					-1,
					_small_font_size,
					info_color
				)


func _draw_tree_guides(view: Rect2) -> void:
	if _zoom < LOD_STRUCTURE_MAX:
		return
	for index: int in range(_flat_rows.size()):
		var row: Dictionary = _flat_rows[index]
		var depth: int = int(row.get("depth", 0))
		if depth <= 0:
			continue
		var rect: Rect2 = _layout.row_rect(index)
		if not view.intersects(rect):
			continue
		var indent_x: float = rect.position.x - SignalVizLayout.INDENT * 0.5
		var center_y: float = rect.position.y + rect.size.y * 0.5
		var color: Color = GRID_COLOR
		draw_line(
			Vector2(indent_x, rect.position.y),
			Vector2(indent_x, rect.position.y + rect.size.y),
			color,
			1.0
		)
		draw_line(
			Vector2(indent_x, center_y),
			Vector2(indent_x + SignalVizLayout.INDENT * 0.45, center_y),
			color,
			1.0
		)


func _draw_hubs(view: Rect2) -> void:
	for index: int in range(_hubs.size()):
		var hub: Dictionary = _hubs[index]
		var rect: Rect2 = _layout.hub_rect(index)
		if not view.intersects(rect):
			continue
		var signal_id: String = String(hub["signal_id"])
		var entry: Dictionary = _signal_entry(signal_id)
		if not _filter.allows_signal(signal_id, entry):
			continue
		_draw_hub(index, hub, rect, entry)


func _draw_hub(index: int, hub: Dictionary, rect: Rect2, entry: Dictionary) -> void:
	var signal_id: String = String(hub["signal_id"])
	var is_hovered: bool = _hover_kind == "hub" and _hover_key == signal_id
	var is_selected: bool = _selected_kind == "hub" and _selected_key == signal_id
	var dimmed: bool = _is_hub_dimmed(signal_id)
	var alpha: float = DIMMED_ALPHA if dimmed else 1.0
	var state: String = String(entry.get("state", "healthy"))
	var builtin: bool = bool(entry.get("builtin", false))

	var fill: Color = PANEL_COLOR
	if is_hovered or is_selected:
		fill = Color(0.16, 0.20, 0.29, 0.98)
	fill.a = maxf(fill.a * alpha, 0.25)
	draw_rect(rect, fill)

	var border: Color = _state_color(state, builtin)
	border.a *= alpha
	if state == "orphaned":
		_draw_dashed_rect(rect, border, 1.4)
	else:
		draw_rect(rect, border, false, 2.0 if is_selected else 1.4)

	if state == "broken":
		draw_string(
			_font,
			Vector2(rect.position.x + rect.size.x - 14.0, rect.position.y + rect.size.y - 8.0),
			"!",
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			_small_font_size,
			COLOR_BROKEN
		)

	if _zoom >= LOD_LABELS_MAX:
		var label: String = _ellipsize(String(hub["label"]), rect.size.x - 12.0, _small_font_size)
		var baseline: float = rect.position.y + (rect.size.y + _font.get_ascent(_small_font_size) - _font.get_descent(_small_font_size)) * 0.5
		var text_color: Color = TEXT_COLOR
		text_color.a *= alpha
		draw_string(
			_font,
			Vector2(rect.position.x + 6.0, baseline),
			label,
			HORIZONTAL_ALIGNMENT_LEFT,
			rect.size.x - 12.0,
			_small_font_size,
			text_color
		)

	if is_selected:
		draw_rect(Rect2(rect.position - Vector2(3.0, 3.0), rect.size + Vector2(6.0, 6.0)), SELECT_COLOR, false, 2.0)


func _draw_selection_outline() -> void:
	if _selected_kind == "row":
		var index: int = _layout.row_index_for_path(_selected_key)
		if index >= 0:
			var rect: Rect2 = _layout.row_rect(index)
			draw_rect(Rect2(rect.position - Vector2(5.0, 1.0), rect.size + Vector2(10.0, 2.0)), SELECT_COLOR, false, 1.6)


func _draw_arrows(view: Rect2) -> void:
	for index: int in range(_arrow_points.size()):
		if index >= _arrow_rows.size():
			continue
		var points: PackedVector2Array = _arrow_points[index]
		if points.size() < 2:
			continue
		var bounds: Rect2 = _points_bounds(points)
		if not view.intersects(bounds):
			continue
		var arrow: Dictionary = _arrows[index]
		if not _edge_visible(arrow):
			continue
		var dimmed: bool = _is_edge_dimmed(arrow)
		var color: Color = _role_color(_arrow_roles[index])
		color.a = DIMMED_ALPHA if dimmed else 1.0
		var width: float = _role_width(_arrow_roles[index])
		_stroke_cached(index, color, width)


func _stroke_cached(index: int, color: Color, width: float) -> void:
	var points: PackedVector2Array = _arrow_points[index]
	var style: String = _arrow_styles[index]
	if style == STYLE_SOLID:
		draw_polyline(points, color, width, true)
		if _zoom >= LOD_STRUCTURE_MAX:
			_draw_arrowhead(points[points.size() - 1], (points[points.size() - 1] - points[points.size() - 3]).normalized(), color)
	else:
		draw_multiline(points, color, width, true)


func _draw_arrowhead(tip: Vector2, direction: Vector2, color: Color) -> void:
	if direction.length_squared() < 0.0001:
		return
	var arrow_size: float = 7.0
	var perp: Vector2 = Vector2(-direction.y, direction.x)
	var base: Vector2 = tip - direction * arrow_size
	var a: Vector2 = base + perp * arrow_size * 0.45
	var b: Vector2 = base - perp * arrow_size * 0.45
	draw_colored_polygon(PackedVector2Array([tip, a, b]), color)


# ── Geometry cache ─────────────────────────────────────────────────


func _ensure_arrow_geometry() -> void:
	if _geometry_version == _layout.version():
		return
	_geometry_version = _layout.version()
	_arrow_points.clear()
	_arrow_styles.clear()
	_arrow_roles.clear()
	_arrow_kinds.clear()
	_arrow_signals.clear()
	_arrow_rows.clear()

	for arrow: Dictionary in _arrows:
		var from_pos: Vector2 = _arrow_anchor(arrow, "from")
		var to_pos: Vector2 = _arrow_anchor(arrow, "to")
		if from_pos == to_pos:
			continue
		var style: String = String(arrow.get("style", STYLE_SOLID))
		var points: PackedVector2Array = _build_curve_points(from_pos, to_pos, style)
		_arrow_points.append(points)
		_arrow_styles.append(style)
		_arrow_roles.append(String(arrow.get("color_role", arrow.get("kind", "declared"))))
		_arrow_kinds.append(String(arrow.get("kind", "")))
		_arrow_signals.append(String(arrow["signal_id"]))
		var rows: PackedInt32Array = PackedInt32Array()
		if String(arrow.get("from_kind", "")) == "row":
			rows.append(int(arrow.get("from_index", -1)))
		if String(arrow.get("to_kind", "")) == "row":
			rows.append(int(arrow.get("to_index", -1)))
		_arrow_rows.append(rows)


func _arrow_anchor(arrow: Dictionary, side: String) -> Vector2:
	var kind: String = String(arrow.get("%s_kind" % side, ""))
	var index: int = int(arrow.get("%s_index" % side, -1))
	if kind == "row":
		return _layout.row_anchor(index)
	if kind == "hub":
		return _layout.hub_anchor(index, "left")
	return Vector2.ZERO


func _build_curve_points(from_pos: Vector2, to_pos: Vector2, style: String) -> PackedVector2Array:
	var horizontal: float = absf(to_pos.x - from_pos.x)
	var control: float = maxf(24.0, horizontal * 0.45)
	var cp1: Vector2 = Vector2(from_pos.x + control, from_pos.y)
	var cp2: Vector2 = Vector2(to_pos.x - control, to_pos.y)
	if style == STYLE_SOLID:
		return _sample_bezier(from_pos, cp1, cp2, to_pos, ARROW_SEGMENTS)
	return _sample_dashes(from_pos, cp1, cp2, to_pos, style)


func _sample_bezier(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, segments: int) -> PackedVector2Array:
	var points: PackedVector2Array = PackedVector2Array()
	points.resize(segments + 1)
	for index: int in range(segments + 1):
		var t: float = float(index) / float(segments)
		points[index] = _bezier_point(p0, p1, p2, p3, t)
	return points


func _sample_dashes(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, style: String) -> PackedVector2Array:
	var base: PackedVector2Array = _sample_bezier(p0, p1, p2, p3, 64)
	var points: PackedVector2Array = PackedVector2Array()
	var dash_length: float = DASH_LENGTH if style == STYLE_DASHED else DOT_LENGTH
	var gap_length: float = DASH_GAP if style == STYLE_DASHED else DOT_GAP
	var drawing: bool = true
	var segment_remaining: float = dash_length
	for index: int in range(base.size() - 1):
		var start: Vector2 = base[index]
		var end: Vector2 = base[index + 1]
		var segment_length: float = start.distance_to(end)
		if segment_length <= 0.0001:
			continue
		var segment_start: float = 0.0
		while segment_start < segment_length:
			var available: float = segment_length - segment_start
			var piece: float = minf(available, segment_remaining)
			if drawing:
				var from_t: float = segment_start / segment_length
				var to_t: float = (segment_start + piece) / segment_length
				points.append(start.lerp(end, from_t))
				points.append(start.lerp(end, to_t))
			segment_start += piece
			segment_remaining -= piece
			if segment_remaining <= 0.0001:
				drawing = not drawing
				segment_remaining = dash_length if drawing else gap_length
	return points


func _bezier_point(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, t: float) -> Vector2:
	var u: float = 1.0 - t
	var tt: float = t * t
	var uu: float = u * u
	var uuu: float = uu * u
	var ttt: float = tt * t
	return uuu * p0 + 3.0 * uu * t * p1 + 3.0 * u * tt * p2 + ttt * p3


func _points_bounds(points: PackedVector2Array) -> Rect2:
	var min_point: Vector2 = points[0]
	var max_point: Vector2 = points[0]
	for point: Vector2 in points:
		min_point.x = minf(min_point.x, point.x)
		min_point.y = minf(min_point.y, point.y)
		max_point.x = maxf(max_point.x, point.x)
		max_point.y = maxf(max_point.y, point.y)
	return Rect2(min_point, max_point - min_point)


# ── Visibility and styling ─────────────────────────────────────────


func _edge_visible(arrow: Dictionary) -> bool:
	if not _filter.allows_edge(arrow):
		return false
	if String(arrow.get("from_kind", "")) == "row":
		var row_index: int = int(arrow.get("from_index", -1))
		if row_index < 0 or row_index >= _flat_rows.size():
			return false
		if not _filter.allows_file(String(_flat_rows[row_index].get("path", "")), _flat_rows[row_index]):
			return false
	if String(arrow.get("to_kind", "")) == "row":
		var row_index: int = int(arrow.get("to_index", -1))
		if row_index < 0 or row_index >= _flat_rows.size():
			return false
		if not _filter.allows_file(String(_flat_rows[row_index].get("path", "")), _flat_rows[row_index]):
			return false
	var signal_id: String = String(arrow["signal_id"])
	if not _filter.allows_signal(signal_id, _signal_entry(signal_id)):
		return false
	return true


func _is_row_dimmed(path: String) -> bool:
	if _filter.has_query():
		var row_index: int = _layout.row_index_for_path(path)
		var name: String = ""
		if row_index >= 0:
			name = String(_flat_rows[row_index].get("name", ""))
		if not _filter.matches_query(path) and not _filter.matches_query(name):
			return true
	if _selected_kind == "hub":
		return not _row_related_to_hub(path, _selected_key)
	if _selected_kind == "row" and path != _selected_key:
		return not _row_shares_signal_with_row(path, _selected_key)
	return false


func _is_hub_dimmed(signal_id: String) -> bool:
	if _filter.has_query() and not _filter.matches_query(signal_id):
		return true
	if _selected_kind == "hub" and signal_id != _selected_key:
		return true
	if _selected_kind == "row":
		return not _signal_touches_file(signal_id, _selected_key)
	return false


func _is_edge_dimmed(arrow: Dictionary) -> bool:
	if _filter.has_query():
		var signal_name: String = String(arrow.get("signal_name", ""))
		var file_path: String = String(arrow.get("file", _arrow_file(arrow)))
		if not _filter.matches_query(signal_name) and not _filter.matches_query(file_path):
			return true
	if _selected_kind == "hub":
		return String(arrow["signal_id"]) != _selected_key
	if _selected_kind == "row":
		var file_path: String = _arrow_file(arrow)
		return file_path != _selected_key
	return false


func _arrow_file(arrow: Dictionary) -> String:
	if String(arrow.get("from_kind", "")) == "row":
		var index: int = int(arrow.get("from_index", -1))
		if index >= 0 and index < _flat_rows.size():
			return String(_flat_rows[index].get("path", ""))
	if String(arrow.get("to_kind", "")) == "row":
		var index: int = int(arrow.get("to_index", -1))
		if index >= 0 and index < _flat_rows.size():
			return String(_flat_rows[index].get("path", ""))
	return ""


func _row_related_to_hub(path: String, signal_name: String) -> bool:
	return _signal_touches_file(signal_name, path)


func _signal_touches_file(signal_name: String, path: String) -> bool:
	var entry: Dictionary = _signal_entry(signal_name)
	for declaration: Dictionary in entry.get("declarations", []):
		if String(declaration.get("file", "")) == path:
			return true
	for connection: Dictionary in entry.get("connections", []):
		if String(connection.get("file", "")) == path:
			return true
	for emit: Dictionary in entry.get("emits", []):
		if String(emit.get("file", "")) == path:
			return true
	for broken: Dictionary in entry.get("broken", []):
		if String(broken.get("file", "")) == path:
			return true
	return false


func _row_shares_signal_with_row(first_path: String, second_path: String) -> bool:
	for signal_entry: Dictionary in _model.signals():
		var id: String = String(signal_entry["id"])
		if _signal_touches_file(id, first_path) and _signal_touches_file(id, second_path):
			return true
	return false


func _signal_entry(signal_name: String) -> Dictionary:
	if _model == null:
		return {}
	return _model.find_signal(signal_name)


func _role_color(role: String) -> Color:
	match role:
		"connected":
			return COLOR_CONNECTED
		"emitted":
			return COLOR_EMITTED
		"broken":
			return COLOR_BROKEN
		_:
			return COLOR_DECLARED


func _role_width(role: String) -> float:
	if role == "connected":
		return 1.6
	if role == "emitted":
		return 1.4
	return 2.0


func _state_color(state: String, builtin: bool) -> Color:
	if builtin:
		return COLOR_BUILTIN
	if state == "broken":
		return COLOR_BROKEN
	if state == "orphaned":
		return COLOR_ORPHANED
	return COLOR_DECLARED


func _row_icon_color(is_dir: bool, file_type: String) -> Color:
	if is_dir:
		return Color("#E6C15A")
	if file_type == "gdscript":
		return Color("#6FA8DC")
	if file_type == "tscn":
		return Color("#7CC28A")
	return MUTED_COLOR


func _row_name_color(is_dir: bool, file_type: String) -> Color:
	if is_dir:
		return Color("#E6C15A")
	if file_type == "gdscript":
		return Color("#9CC7F0")
	if file_type == "tscn":
		return Color("#9AD8A8")
	return MUTED_COLOR


func _row_info(row: Dictionary) -> String:
	var parts: PackedStringArray = PackedStringArray()
	var signal_count: int = int(row.get("signal_count", 0))
	var connection_count: int = int(row.get("connection_count", 0))
	if signal_count > 0:
		parts.append("%d sig" % signal_count)
	if connection_count > 0:
		parts.append("%d conn" % connection_count)
	return " · ".join(parts)


func _active_query() -> String:
	if not _filter.signal_query.strip_edges().is_empty():
		return _filter.signal_query.strip_edges()
	return _filter.file_query.strip_edges()


# ── Text and icon helpers ──────────────────────────────────────────


func _text_width(text: String, font_size: int) -> float:
	var key: String = "%d|%s" % [font_size, text]
	if _text_width_cache.has(key):
		return float(_text_width_cache[key])
	var width: float = _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	_text_width_cache[key] = width
	return width


func _ellipsize(text: String, max_width: float, font_size: int) -> String:
	if max_width <= 0.0:
		return ""
	if _text_width(text, font_size) <= max_width:
		return text
	var ellipsis: String = "…"
	var ellipsis_width: float = _text_width(ellipsis, font_size)
	var truncated: String = text
	while not truncated.is_empty():
		truncated = truncated.substr(0, truncated.length() - 1)
		if _text_width(truncated, font_size) + ellipsis_width <= max_width:
			return truncated + ellipsis
	return ellipsis


func _draw_folder_icon(origin: Vector2, color: Color, opened: bool) -> void:
	var width: float = ROW_ICON_WIDTH
	var height: float = ROW_ICON_HEIGHT
	var points: PackedVector2Array = PackedVector2Array([
		origin + Vector2(0.0, 3.0),
		origin + Vector2(width * 0.42, 3.0),
		origin + Vector2(width * 0.52, 6.0),
		origin + Vector2(width, 6.0),
		origin + Vector2(width, height),
		origin + Vector2(0.0, height)
	])
	var fill: Color = Color(color.r, color.g, color.b, 0.25)
	draw_colored_polygon(points, fill)
	var outline: PackedVector2Array = points.duplicate()
	outline.append(points[0])
	draw_polyline(outline, color, 1.0, true)
	if opened:
		draw_line(origin + Vector2(2.0, 8.0), origin + Vector2(width - 2.0, 8.0), color, 1.0, true)


func _draw_file_icon(origin: Vector2, color: Color, file_type: String) -> void:
	var width: float = ROW_ICON_WIDTH
	var height: float = ROW_ICON_HEIGHT
	var fold: float = 4.0
	var page: PackedVector2Array = PackedVector2Array([
		origin + Vector2(2.0, 0.0),
		origin + Vector2(width - fold, 0.0),
		origin + Vector2(width, fold),
		origin + Vector2(width, height),
		origin + Vector2(2.0, height),
		origin + Vector2(2.0, 0.0)
	])
	draw_polyline(page, color, 1.0, true)
	draw_line(origin + Vector2(width - fold, 0.0), origin + Vector2(width - fold, fold), color, 1.0, true)
	if file_type == "gdscript":
		draw_string(_font, origin + Vector2(4.0, height - 3.0), "<>", HORIZONTAL_ALIGNMENT_LEFT, -1, 7, color)
	elif file_type == "tscn":
		draw_rect(Rect2(origin + Vector2(4.0, 4.0), Vector2(width - 8.0, height - 7.0)), color, false, 1.0)


func _draw_dashed_rect(rect: Rect2, color: Color, width: float) -> void:
	draw_dashed_line(rect.position, Vector2(rect.end.x, rect.position.y), color, width, 4.0, true)
	draw_dashed_line(Vector2(rect.end.x, rect.position.y), rect.end, color, width, 4.0, true)
	draw_dashed_line(rect.end, Vector2(rect.position.x, rect.end.y), color, width, 4.0, true)
	draw_dashed_line(Vector2(rect.position.x, rect.end.y), rect.position, color, width, 4.0, true)


func _world_view_rect() -> Rect2:
	var top_left: Vector2 = screen_to_world(Vector2.ZERO)
	var bottom_right: Vector2 = screen_to_world(size)
	var rect: Rect2 = Rect2(top_left, bottom_right - top_left)
	return rect.grow(CULL_PADDING)