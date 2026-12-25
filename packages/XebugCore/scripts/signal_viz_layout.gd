## Pure, deterministic world-space layout for the Signal Visualizer.
##
## Produces fixed tree rows and stable signal hubs from a
## [code]SignalVizModel[/code]. All coordinates are independent of the
## viewport: resizing only changes the canvas view transform, never a row,
## hub, anchor, or arrow position.
##
## Rows are delegated to [code]SignalVizTree[/code] when that global class is
## registered, and otherwise rebuilt by the equivalent private fallback.
##
## @tutorial: planning/Xebug_SignalViz/REDESIGN_V1.0.md
class_name SignalVizLayout
extends RefCounted


const TREE_MARGIN: Vector2 = Vector2(24.0, 24.0)
const ROW_HEIGHT: float = 22.0
const INDENT: float = 16.0
const ROW_FONT_SIZE: int = 14
const HUB_FONT_SIZE: int = 13
const ICON_WIDTH: float = 18.0
const NAME_GAP: float = 4.0
const ROW_PADDING: float = 14.0
const COUNT_GAP: float = 6.0

const GUTTER: float = 48.0
const HUB_HEIGHT: float = 32.0
const HUB_VERTICAL_GAP: float = 52.0
const HUB_COLUMNS: int = 3
const HUB_MIN_WIDTH: float = 150.0
const HUB_MAX_WIDTH: float = 360.0
const HUB_COLUMN_GAP: float = 48.0
const HUB_TEXT_PADDING: float = 24.0

const STATE_RANK_BROKEN: int = 0
const STATE_RANK_ORPHANED: int = 1
const STATE_RANK_HEALTHY: int = 2

const EDGE_KINDS: Array[String] = ["declared", "connected", "emitted", "broken"]


var _rows: Array[Dictionary] = []
var _hubs: Array[Dictionary] = []
var _arrows: Array[Dictionary] = []
var _row_rects: Array[Rect2] = []
var _row_index_by_path: Dictionary = {}
var _hub_index_by_signal: Dictionary = {}
var _tree_width: float = 0.0
var _version: int = 0


## Rebuilds rows, hubs, and arrows for one model snapshot.
## Geometry is recomputed from scratch; identical input yields identical
## world coordinates.
func rebuild(model: RefCounted, expanded: Dictionary) -> void:
	_version += 1

	_rows = _build_rows(model, expanded)
	_compute_row_rects()
	_build_hubs(model)
	_build_arrows(model)


## Returns the flattened visible tree rows in draw order.
func rows() -> Array[Dictionary]:
	return _rows


## Returns the signal hubs in stable sorted order.
func hubs() -> Array[Dictionary]:
	return _hubs


## Returns the deduplicated arrows with resolved row/hub indices.
func arrows() -> Array[Dictionary]:
	return _arrows


## Returns the content-width world rect for a row.
## The width comes from indent, icon, estimated text, and counts only, so it
## never depends on the viewport.
func row_rect(index: int) -> Rect2:
	if index < 0 or index >= _row_rects.size():
		return Rect2()
	return _row_rects[index]


## Returns the world rect for a hub.
func hub_rect(index: int) -> Rect2:
	if index < 0 or index >= _hubs.size():
		return Rect2()
	return _hubs[index].get("rect", Rect2()) as Rect2


## Returns the right edge of a row's content box, vertically centered.
func row_anchor(index: int) -> Vector2:
	var rect: Rect2 = row_rect(index)
	if rect.size == Vector2.ZERO:
		return Vector2.ZERO
	return Vector2(rect.position.x + rect.size.x, rect.position.y + rect.size.y * 0.5)


## Returns a hub anchor on the requested side ("left" or "right").
func hub_anchor(index: int, side: String) -> Vector2:
	var rect: Rect2 = hub_rect(index)
	if rect.size == Vector2.ZERO:
		return Vector2.ZERO
	var center_y: float = rect.position.y + rect.size.y * 0.5
	if side == "right":
		return Vector2(rect.position.x + rect.size.x, center_y)
	return Vector2(rect.position.x, center_y)


## Hit-tests a world position. Rows are checked first, then hubs, matching the
## draw order where rows render on top.
## [return] {kind: "row"|"hub"|"none", index: int, key: String}
func hit_test(world_pos: Vector2) -> Dictionary:
	for i: int in range(_row_rects.size()):
		if _row_rects[i].has_point(world_pos):
			return {
				"kind": "row",
				"index": i,
				"key": String(_rows[i].get("path", ""))
			}

	for i: int in range(_hubs.size()):
		var rect: Rect2 = _hubs[i].get("rect", Rect2()) as Rect2
		if rect.has_point(world_pos):
			return {
				"kind": "hub",
				"index": i,
				"key": String(_hubs[i].get("signal_id", ""))
			}

	return {"kind": "none", "index": -1, "key": ""}


## Returns the row index for a file/directory path, or -1.
func row_index_for_path(path: String) -> int:
	return int(_row_index_by_path.get(path, -1))


## Returns the hub index for a signal name, or -1.
func hub_index_for_signal(name: String) -> int:
	return int(_hub_index_by_signal.get(name, -1))


## Returns the widest row content right edge, or 0.0 when there are no rows.
func tree_width() -> float:
	return _tree_width


## Returns the union of all row and hub rects, or an empty [Rect2] when the
## layout holds nothing.
func bounds() -> Rect2:
	var result: Rect2 = Rect2()
	var has_any: bool = false

	for rect: Rect2 in _row_rects:
		if has_any:
			result = result.merge(rect)
		else:
			result = rect
			has_any = true

	for hub: Dictionary in _hubs:
		var hub_rect_value: Rect2 = hub.get("rect", Rect2()) as Rect2
		if has_any:
			result = result.merge(hub_rect_value)
		else:
			result = hub_rect_value
			has_any = true

	if not has_any:
		return Rect2()
	return result


## Returns a monotonically increasing rebuild counter for canvas geometry
## caching.
func version() -> int:
	return _version


# ── Rows ────────────────────────────────────────────────────────────


func _build_rows(model: RefCounted, expanded: Dictionary) -> Array[Dictionary]:
	var external: Array[Dictionary] = _try_external_rows(model, expanded)
	if not external.is_empty():
		return external

	var raw: Variant = _model_call(model, "files")
	if not (raw is Array):
		return []

	return _build_rows_internal(raw as Array, expanded)


func _try_external_rows(model: RefCounted, expanded: Dictionary) -> Array[Dictionary]:
	if model == null or not model.has_method("file_paths") or not model.has_method("find_file"):
		return []

	var tree_script: Script = _find_global_class_script("SignalVizTree")
	if tree_script == null or not tree_script.can_instantiate():
		return []

	var tree: Object = tree_script.new()
	if tree == null:
		return []
	if not tree.has_method("build") or not tree.has_method("flatten"):
		return []

	var root: Variant = tree.call("build", model)
	if not (root is Dictionary):
		return []

	var flat: Variant = tree.call("flatten", root as Dictionary, expanded)
	if not (flat is Array):
		return []

	var out: Array[Dictionary] = []
	for item: Variant in flat as Array:
		if item is Dictionary:
			out.append(item as Dictionary)
	return out


func _build_rows_internal(files: Array, expanded: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if files.is_empty():
		return out

	var root: Dictionary = _build_tree_root(files)
	_append_row(root, 0, true, expanded, out)
	return out


func _build_tree_root(files: Array) -> Dictionary:
	var root: Dictionary = _new_dir_node("res://", "res://")
	var seen_paths: Dictionary = {}

	for item: Variant in files:
		if not (item is Dictionary):
			continue
		var file: Dictionary = item as Dictionary
		var path: String = String(file.get("path", ""))
		if path.is_empty() or seen_paths.has(path):
			continue
		seen_paths[path] = true

		var rel: String = path
		if rel.begins_with("res://"):
			rel = rel.substr(7)
		var parts: PackedStringArray = rel.split("/", false)
		if parts.is_empty():
			continue

		var node: Dictionary = root
		for i: int in range(parts.size()):
			var part: String = String(parts[i])
			if i == parts.size() - 1:
				node["children"].append(_new_file_node(part, path, file))
			else:
				var dir_path: String = _join_dir_path(String(node.get("path", "res://")), part)
				var dir_node: Dictionary = _find_child_dir(node, dir_path)
				if dir_node.is_empty():
					dir_node = _new_dir_node(part, dir_path)
					node["children"].append(dir_node)
				node = dir_node

	_sort_tree(root)
	return root


func _append_row(
	node: Dictionary,
	depth: int,
	is_last: bool,
	expanded: Dictionary,
	out: Array[Dictionary]
) -> void:
	var is_dir: bool = bool(node.get("is_dir", false))
	var path: String = String(node.get("path", ""))
	var is_expanded: bool = false
	if is_dir:
		is_expanded = depth == 0 or bool(expanded.get(path, true))

	out.append({
		"name": String(node.get("name", "")),
		"path": path,
		"depth": depth,
		"is_dir": is_dir,
		"is_file": bool(node.get("is_file", false)),
		"file_type": String(node.get("file_type", "")),
		"expanded": is_expanded,
		"signal_count": int(node.get("signal_count", 0)),
		"connection_count": int(node.get("connection_count", 0)),
		"last": is_last
	})

	if not is_dir or not is_expanded:
		return

	var children: Array = node.get("children", [])
	for i: int in range(children.size()):
		_append_row(children[i] as Dictionary, depth + 1, i == children.size() - 1, expanded, out)


func _new_dir_node(name: String, path: String) -> Dictionary:
	return {
		"name": name,
		"path": path,
		"is_dir": true,
		"is_file": false,
		"file_type": "",
		"children": [],
		"signal_count": 0,
		"connection_count": 0
	}


func _new_file_node(name: String, path: String, file: Dictionary) -> Dictionary:
	return {
		"name": name,
		"path": path,
		"is_dir": false,
		"is_file": true,
		"file_type": String(file.get("type", "")),
		"children": [],
		"signal_count": int(file.get("signal_count", 0)),
		"connection_count": int(file.get("connection_count", 0))
	}


func _find_child_dir(node: Dictionary, dir_path: String) -> Dictionary:
	var children: Array = node.get("children", [])
	for child: Variant in children:
		if not (child is Dictionary):
			continue
		var child_dict: Dictionary = child as Dictionary
		if bool(child_dict.get("is_dir", false)) and String(child_dict.get("path", "")) == dir_path:
			return child_dict
	return {}


func _sort_tree(node: Dictionary) -> void:
	var children: Array = node.get("children", [])
	children.sort_custom(_sort_children)
	for child: Variant in children:
		if child is Dictionary and bool((child as Dictionary).get("is_dir", false)):
			_sort_tree(child as Dictionary)


func _sort_children(a: Dictionary, b: Dictionary) -> bool:
	var a_dir: bool = bool(a.get("is_dir", false))
	var b_dir: bool = bool(b.get("is_dir", false))
	if a_dir != b_dir:
		return a_dir
	return String(a.get("name", "")) < String(b.get("name", ""))


func _join_dir_path(parent: String, part: String) -> String:
	if parent == "res://":
		return "res://" + part
	return parent + "/" + part


func _compute_row_rects() -> void:
	_row_rects.clear()
	_row_index_by_path.clear()
	_tree_width = 0.0

	for i: int in range(_rows.size()):
		var row: Dictionary = _rows[i]
		var depth: int = int(row.get("depth", 0))
		var x: float = TREE_MARGIN.x + float(depth) * INDENT
		var y: float = TREE_MARGIN.y + float(i) * ROW_HEIGHT

		var content_w: float = ICON_WIDTH + NAME_GAP
		content_w += _estimate_text_width(String(row.get("name", "")), ROW_FONT_SIZE)
		content_w += _counts_suffix_width(row)
		content_w += ROW_PADDING

		var rect: Rect2 = Rect2(Vector2(x, y), Vector2(content_w, ROW_HEIGHT))
		_row_rects.append(rect)
		_row_index_by_path[String(row.get("path", ""))] = i
		_tree_width = maxf(_tree_width, rect.position.x + rect.size.x)


func _counts_suffix_width(row: Dictionary) -> float:
	if not bool(row.get("is_file", false)):
		return 0.0

	var width: float = 0.0
	var signal_count: int = int(row.get("signal_count", 0))
	var connection_count: int = int(row.get("connection_count", 0))
	if signal_count > 0:
		width += _estimate_text_width(" %d sig" % signal_count, HUB_FONT_SIZE)
	if connection_count > 0:
		width += _estimate_text_width(" %d conn" % connection_count, HUB_FONT_SIZE)
	if width > 0.0:
		width += COUNT_GAP
	return width


# ── Hubs ────────────────────────────────────────────────────────────


func _build_hubs(model: RefCounted) -> void:
	_hubs.clear()
	_hub_index_by_signal.clear()

	var raw: Variant = _model_call(model, "signals")
	if not (raw is Array):
		return

	var by_id: Dictionary = {}
	for item: Variant in raw as Array:
		if not (item is Dictionary):
			continue
		var entry: Dictionary = item as Dictionary
		var name: String = String(entry.get("name", ""))
		if name.is_empty():
			name = String(entry.get("signal_name", ""))
		if name.is_empty():
			continue

		var id: String = String(entry.get("id", name))
		var label: String = name
		if id != name:
			var declarations: Array = entry.get("declarations", [])
			if not declarations.is_empty():
				label = "%s (%s)" % [name, String(declarations[0]["file"]).get_file()]
		var state: String = String(entry.get("state", "healthy"))
		var rank: int = _state_rank(state)
		if by_id.has(id):
			var existing: Dictionary = by_id[id]
			if rank < int(existing.get("rank", STATE_RANK_HEALTHY)):
				existing["rank"] = rank
				existing["state"] = state
		else:
			by_id[id] = {
				"name": name,
				"id": id,
				"label": label,
				"state": state,
				"rank": rank,
				"builtin": bool(entry.get("builtin", false))
			}

	var items: Array = []
	for key: Variant in by_id:
		items.append(by_id[key])
	items.sort_custom(_sort_hubs)

	var max_width: float = 0.0
	for item: Variant in items:
		max_width = maxf(max_width, _hub_width(String((item as Dictionary).get("label", ""))))
	var column_pitch: float = max_width + HUB_COLUMN_GAP
	var column_start: float = _tree_width + GUTTER

	for i: int in range(items.size()):
		var entry: Dictionary = items[i] as Dictionary
		var name: String = String(entry.get("name", ""))
		var id: String = String(entry["id"])
		var label: String = String(entry["label"])
		var column: int = i % HUB_COLUMNS
		var index_row: int = int(floor(float(i) / float(HUB_COLUMNS)))
		var x: float = column_start + float(column) * column_pitch
		var y: float = TREE_MARGIN.y + float(index_row) * (HUB_HEIGHT + HUB_VERTICAL_GAP)
		var rect: Rect2 = Rect2(Vector2(x, y), Vector2(_hub_width(label), HUB_HEIGHT))

		_hubs.append({
			"signal_id": id,
			"signal_name": name,
			"label": label,
			"state": String(entry.get("state", "healthy")),
			"builtin": bool(entry.get("builtin", false)),
			"column": column,
			"row": index_row,
			"rect": rect
		})
		_hub_index_by_signal[id] = i


func _sort_hubs(a: Dictionary, b: Dictionary) -> bool:
	var rank_a: int = int(a.get("rank", STATE_RANK_HEALTHY))
	var rank_b: int = int(b.get("rank", STATE_RANK_HEALTHY))
	if rank_a != rank_b:
		return rank_a < rank_b
	return String(a["id"]) < String(b["id"])


func _state_rank(state: String) -> int:
	if state == "broken":
		return STATE_RANK_BROKEN
	if state == "orphaned":
		return STATE_RANK_ORPHANED
	return STATE_RANK_HEALTHY


func _hub_width(name: String) -> float:
	var width: float = _estimate_text_width(name, HUB_FONT_SIZE) + HUB_TEXT_PADDING
	return clampf(width, HUB_MIN_WIDTH, HUB_MAX_WIDTH)


# ── Arrows ──────────────────────────────────────────────────────────


func _build_arrows(model: RefCounted) -> void:
	_arrows.clear()

	var raw: Variant = _model_call(model, "edges")
	if not (raw is Array):
		return

	var seen: Dictionary = {}
	for item: Variant in raw as Array:
		if not (item is Dictionary):
			continue
		var edge: Dictionary = item as Dictionary
		var kind: String = String(edge.get("kind", ""))
		if not EDGE_KINDS.has(kind):
			continue

		var signal_name: String = String(edge.get("signal_name", ""))
		var file_path: String = String(edge.get("file", ""))
		var signal_id: String = String(edge.get("signal_id", signal_name))
		var hub_index: int = hub_index_for_signal(signal_id)
		var row_index: int = row_index_for_path(file_path)
		if hub_index < 0 or row_index < 0:
			continue

		var from_kind: String = "row"
		var from_index: int = row_index
		var to_kind: String = "hub"
		var to_index: int = hub_index
		if kind == "connected":
			from_kind = "hub"
			from_index = hub_index
			to_kind = "row"
			to_index = row_index

		var key: String = "%s|%s|%s|%d|%s|%d" % [
			kind, signal_id, from_kind, from_index, to_kind, to_index
		]
		if seen.has(key):
			continue
		seen[key] = true

		_arrows.append({
			"kind": kind,
			"signal_id": signal_id,
			"signal_name": signal_name,
			"from_kind": from_kind,
			"from_index": from_index,
			"to_kind": to_kind,
			"to_index": to_index,
			"color_role": kind,
			"style": _arrow_style(kind)
		})


func _arrow_style(kind: String) -> String:
	if kind == "connected":
		return "dashed"
	if kind == "emitted":
		return "dotted"
	return "solid"


# ── Helpers ─────────────────────────────────────────────────────────


func _estimate_text_width(text: String, font_size: int) -> float:
	return float(text.length()) * float(font_size) * 0.62


func _model_call(model: RefCounted, method: String) -> Variant:
	if model == null:
		return null
	if not model.has_method(method):
		return null
	return model.call(method)


func _find_global_class_script(target_class: String) -> Script:
	var classes: Array = ProjectSettings.get_global_class_list()
	for entry: Variant in classes:
		if not (entry is Dictionary):
			continue
		var info: Dictionary = entry as Dictionary
		if String(info.get("class", "")) != target_class:
			continue
		var path: String = String(info.get("path", ""))
		if path.is_empty():
			return null
		return load(path) as Script
	return null
