#!/usr/bin/env bash
# Run the TextKit headless test suite in a throwaway project.
#
# This is the M0 CI hook: it copies the package into a scratch project and runs
# the standalone `tests/test_runner.tscn`. It does not need the Xebug assembler.
# Set XEBUG_TEST_LOG_DIR to keep the logs outside the scratch project.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/textkit-m0.XXXXXX")"
LOGS="${XEBUG_TEST_LOG_DIR:-$WORK/logs}"

mkdir -p "$WORK/addons" "$LOGS"
cp -r "$ROOT/packages/TextKit" "$WORK/addons/text_kit"

cat > "$WORK/project.godot" <<'EOF'
config_version=5

[application]
config/name="TextKit M0"
run/main_scene="res://addons/text_kit/tests/test_runner.tscn"

[rendering]
renderer/rendering_method="gl_compatibility"
renderer/rendering_method.mobile="gl_compatibility"
EOF

status=0
timeout 180 godot --headless --editor --path "$WORK" --quit > "$LOGS/import.log" 2>&1 || status=$?
if (( status != 0 )) || grep -qE 'SCRIPT ERROR|Parse Error|Compile Error' "$LOGS/import.log"; then
	echo "TextKit import failed (Godot exit status: $status, work dir: $WORK)"
	tail -n 30 "$LOGS/import.log"
	exit 1
fi

status=0
timeout 120 godot --headless --path "$WORK" --quit-after 60 > "$LOGS/test.log" 2>&1 || status=$?
if (( status != 0 )) || grep -qE 'SCRIPT ERROR|Parse Error|Compile Error|ERROR: Failed to load script' "$LOGS/test.log"; then
	echo "TextKit runtime errors (Godot exit status: $status, work dir: $WORK)"
	tail -n 40 "$LOGS/test.log"
	exit 1
fi
if ! grep -qE 'Results: [0-9]+ passed, 0 failed, 0 errors' "$LOGS/test.log"; then
	echo "TextKit suite failed"
	tail -n 40 "$LOGS/test.log"
	exit 1
fi

echo "== textkit: $(grep -oE 'Results: [0-9]+ passed, 0 failed, 0 errors' "$LOGS/test.log" | tail -1) =="
