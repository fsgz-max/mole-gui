#!/bin/bash
# Opens every screen and tab of the built app, saves a picture of each and fails when a screen's layout
# wants far more height than the window (the bug where a header grew to thousands of points).
# Read-only: previews and lists only, nothing is cleaned or closed. Usage: scripts/ui_check.sh [OUT_DIR]
set -uo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-build/ui-check}"
APP="build/Mole GUI.app/Contents/MacOS/MoleGUI"
[ -x "$APP" ] || { echo "Build first: scripts/build.sh" >&2; exit 1; }
rm -rf "$OUT"; mkdir -p "$OUT"
shot() { # name, delay, args…
    local name=$1 delay=$2; shift 2
    "$APP" "$@" --snapshot "$OUT/$name.png" --snapshot-delay "$delay" --quit >/dev/null 2>&1
    [ -f "$OUT/$name.png" ] && echo "ok   $name" || echo "MISS $name"
}
for s in overview clean optimize analyze uninstall status security whitelist settings; do shot "screen-$s" 4 --screen "$s"; done
for t in projects installers slim history; do shot "clean-$t" 10 --screen clean --clean-tab "$t"; done
for t in general menubar clock notifications cleanup; do shot "settings-$t" 4 --settings-tab "$t"; done
for st in fresh mole failed; do shot "setup-$st" 3 --setup-demo "$st"; done   # the fresh-Mac setup, drawn only
fail=0
for f in "$OUT"/*.overflow.txt; do [ -e "$f" ] || continue; echo "FAIL $(basename "$f" .png.overflow.txt): $(cat "$f")"; fail=1; done
[ $fail = 0 ] && echo "All screens fit their window." || exit 1
