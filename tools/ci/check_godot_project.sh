#!/usr/bin/env bash
# Imports the Godot frontend headless and loads every GDScript in it, failing on any script error.
# Needs the GDExtension built for this platform into frontend/godot/project/bin (cmake --preset
# linux-godot; cmake --build --preset linux-godot) and no game files.
# Usage: tools/ci/check_godot_project.sh <godot binary>
set -euo pipefail
GODOT=${1:?usage: $0 <godot binary>}
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
(cd "$ROOT/frontend/godot/project" && tar --exclude=./.godot -cf - .) | tar -xf - -C "$STAGE"
cp "$ROOT/tools/ci/check_scripts.gd" "$STAGE/"
# Godot 4.7.2 aborts at the end of the first headless import of a project with a GDExtension.
"$GODOT" --headless --path "$STAGE" --import > "$STAGE/import1.log" 2>&1 || true
"$GODOT" --headless --path "$STAGE" --import > "$STAGE/import2.log" 2>&1
status=0
"$GODOT" --headless --path "$STAGE" -s res://check_scripts.gd > "$STAGE/check.log" 2>&1 || status=$?
cat "$STAGE/check.log"
if grep -hE "SCRIPT ERROR|Parse Error|Failed to load script" "$STAGE/import2.log" "$STAGE/check.log"; then
    echo "check_godot_project: script errors" >&2
    exit 1
fi
exit $status
