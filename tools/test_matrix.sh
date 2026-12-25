#!/usr/bin/env bash
# Assemble artifacts and run the headless test matrix.
#
# Matrix:
#   textkit-m0        - TextKit model/tokenizer suite (no Xebug)
#   textkit           - assembled TextKit-only artifact + its runner
#   signal-viz-demo   - same-name signal regression in the assembled addon
#   xebug             - assembled Xebug artifact
#   xebug-no-textkit  - Xebug with TextKit removed
#   duplicate-textkit - negative: two TextKit copies must be rejected
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="$ROOT/dist"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/xebug-matrix.XXXXXX")"
LOGS="$WORK/logs"

bash "$ROOT/tools/test_textkit.sh"
bash "$ROOT/tools/assemble_addons.sh" all
bash "$ROOT/tools/check_addons.sh"

mkdir -p "$WORK" "$LOGS"

make_project() {
	local name="$1"
	local main_scene="$2"
	local proj="$WORK/$name"
	rm -rf "$proj"
	mkdir -p "$proj/addons"
	cp -r "$DIST/xebug/addons/." "$proj/addons/"

	cat > "$proj/project.godot" <<EOF
config_version=5

[application]
config/name="Xebug Matrix - $name"
run/main_scene="$main_scene"

[editor_plugins]
enabled=PackedStringArray("res://addons/xebug/plugin.cfg")

[input]
DEBUG_CONSOLE={
"deadzone": 0.5,
"events": [Object(InputEventKey, "keycode": 96, "physical_keycode": 0, "key_label": 0, "unicode": 96)]
}
EOF
	echo "$proj"
}

import_project() {
	local name="$1"
	local proj="$2"
	timeout 180 godot --headless --editor --path "$proj" --quit > "$LOGS/$name-import.log" 2>&1 || true
	if grep -qE 'SCRIPT ERROR|Parse Error|Compile Error' "$LOGS/$name-import.log"; then
		echo "== $name import failed =="
		grep -nE 'SCRIPT ERROR|Parse Error|Compile Error' "$LOGS/$name-import.log" | head -30
		exit 1
	fi
}

run_suite() {
	local name="$1"
	local proj="$2"
	import_project "$name" "$proj"
	timeout 180 godot --headless --path "$proj" --quit-after 30 > "$LOGS/$name-test.log" 2>&1 || true
	if grep -qE 'SCRIPT ERROR|Parse Error|Compile Error|ERROR: Failed to load script' "$LOGS/$name-test.log"; then
		echo "== $name runtime errors =="
		grep -nE 'SCRIPT ERROR|Parse Error|Compile Error|ERROR: Failed to load script' "$LOGS/$name-test.log" | head -40
		exit 1
	fi
	if ! grep -qE 'Results: [0-9]+ passed, 0 failed, 0 errors' "$LOGS/$name-test.log"; then
		echo "== $name suite failed =="
		grep -nE 'Results:|FAIL|SCRIPT ERROR|Parse Error' "$LOGS/$name-test.log" | head -40
		exit 1
	fi
	echo "== $name: $(grep -oE 'Results: [0-9]+ passed, 0 failed, 0 errors' "$LOGS/$name-test.log" | tail -1) =="
}

make_textkit_project() {
	local proj="$WORK/textkit"
	rm -rf "$proj"
	mkdir -p "$proj/addons"
	cp -r "$DIST/textkit/addons/text_kit" "$proj/addons/"
	cat > "$proj/project.godot" <<'EOF'
config_version=5

[application]
config/name="Xebug Matrix - textkit"
run/main_scene="res://addons/text_kit/tests/test_runner.tscn"
EOF
	echo "$proj"
}

make_no_textkit_project() {
	local proj="$WORK/xebug-no-textkit"
	rm -rf "$proj"
	mkdir -p "$proj/addons"
	cp -r "$DIST/xebug/addons/." "$proj/addons/"
	rm -rf "$proj/addons/xebug/text_kit"
	rm -rf "$proj/addons/xebug/bridges"
	cat > "$proj/project.godot" <<'EOF'
config_version=5

[application]
config/name="Xebug Matrix - xebug-no-textkit"
run/main_scene="res://addons/xebug/tests/test_runner.tscn"

[editor_plugins]
enabled=PackedStringArray("res://addons/xebug/plugin.cfg")

[input]
DEBUG_CONSOLE={
"deadzone": 0.5,
"events": [Object(InputEventKey, "keycode": 96, "physical_keycode": 0, "key_label": 0, "unicode": 96)]
}
EOF
	echo "$proj"
}

make_duplicate_textkit_project() {
	local proj="$WORK/duplicate-textkit"
	rm -rf "$proj"
	mkdir -p "$proj/addons"
	cp -r "$DIST/textkit/addons/text_kit" "$proj/addons/"
	cp -r "$DIST/xebug/addons/." "$proj/addons/"
	echo "$proj"
}

run_signal_viz_demo() {
	local name="signal-viz-demo"
	local scene="res://harness/signal_viz_demo/demo.tscn"
	local proj
	proj="$(make_project "$name" "$scene")"

	local log_dir="$DIST/test-logs"
	local import_log="$log_dir/$name-import.log"
	local test_log="$log_dir/$name-test.log"
	mkdir -p "$proj/harness" "$log_dir"
	cp -r "$ROOT/harness/signal_viz_demo" "$proj/harness/"

	if ! timeout 180 godot --headless --editor --path "$proj" --quit > "$import_log" 2>&1 \
		|| grep -qE 'SCRIPT ERROR|Parse Error|Compile Error' "$import_log"; then
		echo "== $name import failed =="
		tail -n 40 "$import_log"
		return 1
	fi

	if ! timeout 180 godot --headless --path "$proj" --quit-after 120 "$scene" -- --check > "$test_log" 2>&1 \
		|| grep -qE 'SCRIPT ERROR|Parse Error|Compile Error|ERROR: Failed to load script' "$test_log" \
		|| ! grep -qw 'SIGNAL_VIZ_DEMO_OK' "$test_log"; then
		echo "== $name check failed =="
		tail -n 40 "$test_log"
		return 1
	fi
	echo "== $name: passed =="
}

run_signal_viz_demo

PROJ_XEBUG="$(make_project xebug "res://addons/xebug/tests/test_runner.tscn")"
run_suite xebug "$PROJ_XEBUG"

PROJ_TEXTKIT="$(make_textkit_project)"
run_suite textkit "$PROJ_TEXTKIT"

PROJ_NO_TEXTKIT="$(make_no_textkit_project)"
run_suite xebug-no-textkit "$PROJ_NO_TEXTKIT"

PROJ_DUPLICATE="$(make_duplicate_textkit_project)"
if bash "$ROOT/tools/check_addons.sh" --installed-project "$PROJ_DUPLICATE" > "$LOGS/duplicate-textkit.log" 2>&1; then
	echo "== duplicate-textkit: expected rejection =="
	cat "$LOGS/duplicate-textkit.log"
	exit 1
fi
echo "== duplicate-textkit: correctly rejected =="

echo "test matrix passed"
