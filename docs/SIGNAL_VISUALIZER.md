# Xebug: Signal Visualizer

User and maintenance guide for SignalViz v1.1 (2026-11-11).

Reference specs: `planning/Xebug_SignalViz/REDESIGN_V1.0.md` (pure model/layout/
filter/cache layer and graph) and
`planning/Xebug_SignalViz/REDESIGN_V1.1_DIVIDED_VIEW.md` (divided workspace).
Implementation lives in `packages/XebugCore/scripts/` and
`packages/XebugCore/modules/xebug_signal_viz.gd`.

---

## 1. What it answers

The Signal Visualizer is a **project-wide static signal workbench**. It presents
one snapshot in a divided workspace:

- a Godot-style **filesystem tree** on the left, with per-file signal and
  connection counts;
- a scrollable **signal board** of cards grouped by state
  (`BROKEN` → `ORPHANED` → `HEALTHY`);
- an optional **graph** tab carrying the v1.0 world-space canvas;
- per-file and per-signal detail with exact `res://path:line` locations.

Selection is shared across the tree, board, graph, and detail pane, so the views
never disagree. Use it to answer: *who declares this signal, who connects to it,
who emits it, and what is broken or orphaned?*

The same snapshot pipeline feeds both the editor dock and the runtime overlay, so
the two hosts cannot disagree either.

---

## 2. Static vs live

The workspace is built from **file parsing, not the running scene tree**. It is a
static analysis view:

- It reflects files on disk at the time of the last scan.
- It does not watch files. Edits are picked up only after **Rescan** (or
  `signal.viz.rescan`).
- It does not prove that a connection exists at runtime, only that the source
  text declares, connects, or emits the signal. Missing targets are reported as
  broken based on static resolution.

When multiple scripts declare the same signal name, each declaration gets its
own card and graph hub. Local connections and emissions count toward the
declaration in that script. If static scanning cannot resolve a cross-file
reference to one of the declarations, the visualizer shows the reference
without assigning it to a declaration. Use `signal.viz.focus` with a qualified
ID such as `changed@res://actors/player.gd` to focus a specific declaration.

For runtime signal state, use `signal.watch` / `signal.watching`, which observe
live emissions on a scene-tree node.

---

## 3. Opening it

### Editor dock

1. Enable the Xebug addon.
2. Open **Project → Tools → Xebug → Signal Visualizer**.
3. The **Signal Visualizer** dock appears in the bottom dock slot. Re-run the
   menu item to reopen it.

The dock builds a `SignalVizPanel` backed by a shared `SignalScanCache`.

### Runtime overlay

Run:

```
signal.viz
```

This toggles the full workspace panel on its own `CanvasLayer`. It is separate
from the compact watch panel opened by `signal.watch`.

Both hosts open on the **Signals** tab with the filesystem tree visible.

---

## 4. Workspace layout

```
toolbar (search / Fit / Reset / Rescan)
category toggles
legend + summary
┌──────────────────────┬──────────────────────────────────────┐
│ Filesystem           │ [Signals] [Graph]                    │
│ res://               │ BROKEN / ORPHANED / HEALTHY cards    │
│  └ scripts/...       │ or the v1.0 world-space canvas       │
└──────────────────────┴──────────────────────────────────────┘
detail pane (selected file/signal, res://path:line)
```

The split is an `HSplitContainer`: the left pane has a minimum width of 260 px,
starts around 300 px, and is user-draggable. The right side is a `TabContainer`
with **Signals** (default) and **Graph**.

### Filesystem pane: `SignalVizFileTree`

`SignalVizFileTree extends Tree`. It renders the project hierarchy:

- Three columns: **Name**, **Sig**, **Conn**. `Sig` and `Conn` are
  right-aligned with a 48 px minimum width.
- The `res://` root is visible; folders start expanded and use the `Tree` fold
  arrow.
- Folder rows are amber, `.gd` files blue, `.tscn` files green, and other files
  muted.
- Each row stores its `res://` path as metadata and shows the full path in a
  tooltip.
- Clicking a file selects it (`file_selected`); clicking a folder selects it
  (`folder_selected`). Double-clicking a file activates it (`file_activated`).
- Related rows receive a subtle background highlight while a signal is selected;
  unrelated rows keep their normal text colors.
- Rebuilding preserves the selected path when it still exists. An empty model
  shows only the root.

### Signal board: `SignalVizBoard`

`SignalVizBoard extends ScrollContainer`. It is a scrollable, responsive board of
signal cards grouped in this order:

1. `BROKEN` (vermilion)
2. `ORPHANED` (yellow)
3. `HEALTHY` (sky blue)

Each section header shows its title and count, and only appears when the section
has visible cards. Cards flow in an `HFlowContainer` with a 240 px minimum width.
A card contains:

- the signal name in the state color;
- a state marker (`!` for broken, a hollow ring for orphaned) and state label;
- `N decl · N conn · N emit`;
- up to 3 related filenames plus `+N`, and the target method for broken entries.

Cards are state-bordered `PanelContainer`s. Single-click selects a signal
(`signal_selected`); double-click activates it (`signal_activated`). Selected
cards get a thicker, high-contrast border and a slight background lift; hover
gets a lighter background.

### Signals vs Graph tabs

- **Signals** is the default and hosts the board.
- **Graph** hosts the v1.0 `SignalVizCanvas`: the world-space graph of file rows,
  signal hubs, and declaration/connection/emission/broken arrows, with pan, zoom,
  fit, and level of detail.

Programmatic access: `panel.file_tree()`, `panel.board()`, `panel.canvas()`, and
`panel.set_view_mode("signals" | "graph")`.

### Cross-pane highlighting

- Selecting a file highlights every card whose signal touches that file, shows
  file detail, and updates the graph selection without changing zoom or pan.
- Selecting a card highlights the file rows that touch that signal, shows signal
  detail, and updates the graph selection.
- Selecting in the graph updates the file tree and board to match.
- Related elements are highlighted rather than filtered; unrelated rows and
  cards remain visible but subdued.
- `signal.viz.focus` switches to the appropriate pane, selects and scrolls the
  element into view, and highlights its related elements.

---

## 5. Toolbar and filters

The panel is: toolbar → category toggles → one-line legend → split workspace →
detail pane.

| Control | Behavior |
|---|---|
| **Search** | Spotlight query over signal names and file paths. In the board, matching cards stay full opacity and non-matching cards dim (they are not removed). In the graph, matching geometry stays full opacity and the rest dims. |
| **Declared** | Show/hide declarations (board cards that only declare, and graph declaration arrows/hubs). |
| **Connect** | Show/hide connections. |
| **Emit** | Show/hide emissions. |
| **Broken** | Show/hide broken connections, broken cards, and broken hubs. |
| **Orphans** | Show/hide orphaned signals and cards. |
| **Builtins** | Show/hide engine-declared signals with no project declaration. Project-declared signals always remain. |
| **Fit** | Fit the whole graph to the viewport (Graph tab). |
| **Reset** | Reset graph zoom and pan to the default view. Use `signal.viz.reset` to also clear the filter. |
| **Rescan** | Invalidate the cache and rescan the project. |

Category toggles are hard filters: a disabled category hides its board cards and
empty sections, and removes its graph arrows and, when it is a signal's only
reason to appear, its hub. The search query is a spotlight and never removes
elements.

Default state: Signals tab, all categories on, builtins on, no query.

---

## 6. Keyboard and mouse controls

| Input | Where | Action |
|---|---|---|
| Left click on folder | Filesystem | Select the folder; detail pane updates. |
| Left click on file | Filesystem | Select the file; related cards highlight and detail updates. |
| Double click on file | Filesystem | Activate the file. In the editor dock this opens the script at its first signal line; at runtime it prints the path. |
| Left click on card | Board | Select the signal; related file rows highlight and detail updates. |
| Double click on card | Board | Activate the signal. Runtime: run `signal.verify` and print it. Editor dock: no action beyond selection. |
| Mouse wheel | Board | Scroll the card board. |
| Mouse wheel | Graph | Zoom anchored at the cursor. Clamped to `0.12..3.0`. |
| Middle or right drag | Graph | Pan. |
| Left click on file row | Graph | Select the file; related rows/hubs/edges highlight. |
| Left click on hub | Graph | Select the signal; related elements highlight, unrelated elements dim. |
| Left click on empty space | Graph | Clear selection. |
| `0` | Graph | Reset view. |
| `F` | Graph | Fit to content. |
| `+` / `-` | Graph | Zoom around the viewport center. |
| Arrow keys | Graph | Pan. |
| `Esc` | Graph | Clear selection. |
| `Enter` | Graph | Activate the current selection. |

There are no drag-to-reposition file or hub operations in the graph: its layout is
stable and world-space, independent of the viewport.

---

## 7. Selection and the detail pane

Selection is keyed by `res://path` for files and folders and by signal name for
signals.

- A selected file lists its declared, connected, and emitted signals with
  `res://path:line` entries.
- A selected folder summarizes the files beneath it.
- A selected signal lists its state (`healthy` / `orphaned` / `broken`),
  declaration count, connection count, emit count, and the concrete declaration,
  connection, emission, and broken locations.
- With nothing selected, the pane shows a project overview: files, signals,
  broken, and orphaned counts.

---

## 8. Commands

All commands keep the standard `{ok, command, message}` contract. `signal.*`
names are unchanged from previous versions.

### Graph commands

| Command | Behavior |
|---|---|
| `signal.viz` | Toggle the workspace panel; seeds from the scan cache. |
| `signal.viz.rescan` | Invalidate the cache, rescan, refresh, and open the workspace. |
| `signal.viz.filter <query\|*>` | Set the spotlight query on signal and file names. `*` clears it. |
| `signal.viz.focus <signal_name\|res://path>` | Select and reveal a signal card or file row. |
| `signal.viz.reset` | Clear the filter and reset graph zoom/pan. |
| `signal.viz.export [user://path.json]` | Write the current snapshot as JSON. Default `user://xebug_signal_viz.json`. |

### Static audit commands

| Command | Behavior |
|---|---|
| `signal.audit [dir_path]` | Scan project files; report healthy, orphaned, and broken connections. |
| `signal.orphans` | List signals declared in scripts but never connected or emitted. |
| `signal.verify <signal_name>` | Trace one signal across all files: declarations, connections, emissions. |

### Runtime commands (scene tree)

| Command | Behavior |
|---|---|
| `signal.list [node_path]` | List signals on a node (default scene root). |
| `signal.info <signal_name> [node_path]` | Detail for one signal on a node. |
| `signal.connections <signal_name> [node_path]` | Connections bound to a signal on a node. |
| `signal.incoming [node_path]` | Incoming connections to a node. |
| `signal.scan [node_path]` | Recursively scan a node tree for signals and connections. |
| `signal.watch <signal_name> [node_path]` | Watch live emissions; opens the compact watch panel only. |
| `signal.unwatch <signal_name\|*> [node_path]` | Stop watching. `*` unwatches every signal on every node. |
| `signal.watching` | List watched signals and emission counts. |

`signal.unwatch` really disconnects the stored `Callable`; re-watching does not
double-count.

---

## 9. Architecture and data flow

```
SignalSourceTools ──scan──► SignalScanCache ──► SignalVizModel ──► SignalVizLayout
        │                        │                    │                   │
        └─ .gd/.tscn parsing     └─ SignalHealthAudit └─ SignalVizTree     │
                                                                           ▼
                                                        SignalVizCanvas (graph tab)
                                                        SignalVizBoard (signals tab)
                                                        SignalVizFileTree (filesystem)
                                                                 ▲
                                                    SignalVizPanel (toolbar/detail/sync)
                                                                 ▲
                                           ┌─────────────────────┴──────────────┐
                               XebugSignalViz runtime overlay              Editor dock
```

`SignalVizPanel` builds the split workspace, feeds the model/filter to the file
tree, board, and canvas, and routes selection between them. Cross-pane graph
selection uses `SignalVizCanvas.select_element(kind, key)`, which selects and
redraws without changing zoom or pan.

### File ownership

| File | Class | Responsibility |
|---|---|---|
| `scripts/signal_source_tools.gd` | `SignalSourceTools` | Scanner; comment/string-aware; efficient line lookup; `.tscn` attribute parsing. |
| `scripts/signal_health_audit.gd` | `SignalHealthAudit` | Classify healthy/orphaned/broken; per-file resolution; builtin whitelist; no input mutation. |
| `scripts/signal_viz_model.gd` | `SignalVizModel` | Normalized files/signals/edges from one scan and one report. |
| `scripts/signal_viz_tree.gd` | `SignalVizTree` | Build the root tree, flatten rows, default expansion, anchors. |
| `scripts/signal_viz_layout.gd` | `SignalVizLayout` | World-space rows/hubs/arrows, stable positions, hit-test. |
| `scripts/signal_viz_filter.gd` | `SignalVizFilter` | Query and category/state filters; serialization. |
| `scripts/signal_scan_cache.gd` | `SignalScanCache` | One scan/report/model snapshot; explicit invalidation and scope. |
| `scripts/signal_watch_controller.gd` | `SignalWatchController` | Connect/disconnect exact `Callable`; emission log. |
| `scripts/signal_viz_file_tree.gd` | `SignalVizFileTree` | Godot-style three-column filesystem tree, path metadata, related-row highlighting. |
| `scripts/signal_viz_board.gd` | `SignalVizBoard` | Grouped signal cards, card selection/activation, spotlight dimming, related-card highlighting. |
| `scripts/signal_viz_canvas.gd` | `SignalVizCanvas` | Presentation and input only; consumes model/layout/filter. |
| `scripts/signal_viz_panel.gd` | `SignalVizPanel` | Split workspace host: toolbar, legend, tabs, detail pane, selection sync. |
| `modules/xebug_signal_viz.gd` | `XebugSignalViz` | Commands and runtime overlay host; delegates the rest. |
| `runtime/xebug_console_plugin.gd` | editor plugin | Creates the `SignalVizPanel` dock; delegates refresh. |

The pure classes extend `RefCounted` and avoid editor-only symbols. The file
tree, board, canvas, and panel are UI nodes.

### Data shapes

`SignalVizModel.from_scan(scan, report)` produces normalized:

- `file`: `path`, `type`, `declared[]`, `connections[]`, `emits[]`,
  `functions[]`, `signal_count`, `connection_count`, `emit_count`;
- `signal`: `name`, `declarations[]`, `connections[]`, `emits[]`, `broken[]`,
  `state`, `builtin`, `confidence`;
- `edge`: `kind` (`declared`/`connected`/`emitted`/`broken`), `signal_name`,
  `file`, `line`, `target_method`.

A `generation` counter increments each time a model is built, so consumers can
detect a fresh snapshot.

`SignalScanCache.get_snapshot()` scans **once** and derives the report and model
from that same scan. A directory-scoped snapshot is never returned for a
project-scoped request.

---

## 10. Performance strategy

- **One scan per snapshot.** Rescan invalidates first, then rebuilds scan,
  report, and model together.
- **Stable world layout.** Graph rows, hubs, and anchors are world-space;
  resizing the viewport changes only the view transform and never moves nodes.
- **Viewport culling.** Graph items outside the visible world rect are skipped.
- **Level of detail.** Graph zoom `< 0.35` draws structure only (no labels, no
  arrowheads); `0.35..0.65` hides edge labels; `>= 0.65` draws full detail.
- **Cached arrow geometry.** Sampled Bezier polylines are rebuilt only when the
  layout version changes (a new snapshot or expansion change).
- **Measurement caching.** Row and hub widths use `Font.get_string_size` results
  cached per rebuild.
- **Palette.** Okabe–Ito colors keep the six graph arrow/hub roles
  distinguishable; board cards use the state colors.

World-space curves are sampled into polylines and drawn with `draw_polyline`.
Godot 4.7 has no `CanvasItem.draw_cubic_bezier`; the sampled-polyline approach is
the implementation.

---

## 11. Limitations and non-goals

- Parsing is regex/state-machine based, not tree-sitter. Confidence is tracked
  (`high`/`low`) and comment/string handling is state-aware.
- No live file watching, no incremental rescan, no file-change polling. Use
  **Rescan**.
- No force-directed layout, edge bundling, fisheye, minimap, or animated
  transitions.
- No drag-to-reposition of files or hubs in the graph.
- The split position and selected view mode are not persisted.
- No multi-select, file drag/drop, rename, or delete in the filesystem tree.
- The runtime overlay is read-only; click-to-source is editor-only.
- No reference to `Xedats`, `AutoloadManager`, or any external package.

---

## 12. Testing

- Headless suites cover model, tree, layout, filter, scanner, audit, cache,
  watch controller, file tree, board, panel, canvas, and command contracts.
- Current result: **300 tests pass** (see the test-count note in `README.md`).
  The Xebug matrix also verifies the `xebug`, `textkit`, `xebug-no-textkit`, and
  `duplicate-textkit` rows.
- Run the full matrix:

  ```
  bash tools/test_matrix.sh
  ```

  Suites: `xebug`, `textkit`, `xebug-no-textkit`, `duplicate-textkit`.
- Single-file parse check:

  ```
  godot --headless --check-only --script <path>
  ```

---

## 13. Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| Empty workspace | Addon not installed, or scan not run | Run **Rescan** / `signal.viz.rescan`. |
| Empty filesystem tree | No scannable files in scope | Confirm the project contains `.gd`/`.tscn` files and rescan. |
| Stale view after editing | No file watching by design | Rescan. |
| Too many engine signals | Builtins on | Turn **Builtins** off. |
| Everything dim after searching | Spotlight query is active | Clear the search or `signal.viz.filter *`. |
| Cards hidden, not dimmed | A category filter is off | Re-enable the category toggle. |
| Broken flag looks wrong | Static resolution heuristics | Check the detail pane locations; per-file resolution and the builtin whitelist are deliberate. |
| `signal.viz` reports "panel not initialized" | Workspace panel was not built (console not active) | Initialize `XebugConsole.instance()`; reopen the editor dock. |
| `signal.watch` returns "not found" | Wrong node path or signal name | Verify the node path and that the signal exists on that node. |
| Watch counts do not increase | No emissions, or the wrong node instance | Confirm the emitting node; re-watch once. |
| Export fails | Unwritable path | Use a writable `user://` path. |

See `docs/ARCHITECTURE.md` for package structure, and
`planning/Xebug_SignalViz/REDESIGN_V1.1_DIVIDED_VIEW.md` for the divided-viewport
contract.
