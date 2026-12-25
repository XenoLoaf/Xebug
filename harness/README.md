# Xebug Dev Harness

The repo-level harness is a native/stock-Godot project for the materialized
`addons/xebug/` path.

```bash
tools/materialize_addons.sh
godot --headless --path . --quit-after 2
# or
tools/run_harness.sh
```

`addons/` and `dist/` are generated and gitignored.

## Signal Visualizer demo

After materializing the addon, import the project and open the demo scene.

```bash
godot --headless --editor --path . --quit
godot --path . res://harness/signal_viz_demo/demo.tscn
```

The demo uses the same Signal Visualizer panel as the editor dock and runtime
overlay, scoped to two scripts. Both declare `changed`. Only `connected.gd`
connects it. Select either card to see its declaration path and whether it has
a connection.

Run the opt-in regression check from the repository root.

```bash
godot --headless --path . res://harness/signal_viz_demo/demo.tscn -- --check
```

The check first verifies the live fixture. It expects one healthy entry for
`connected.gd` and one orphaned entry for `orphaned.gd`. It also verifies that
the board presents two cards and that each card has a separately selectable
graph hub. A passing check exits 0. A visualizer regression exits 1, and an
invalid live fixture exits 2.

The CI matrix runs this check against the assembled Xebug addon in a fresh
project. CI attaches its import and test logs to the workflow run.
