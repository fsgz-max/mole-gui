#!/bin/bash
# Saves a picture of every screen (uses the app's own window snapshot, no screen-recording permission).
# Usage: scripts/snapshots.sh OUTDIR
set -u
OUT="${1:?output dir}"
mkdir -p "$OUT"
BIN="$(dirname "$0")/../build/Mole GUI.app/Contents/MacOS/MoleGUI"
shot() { "$BIN" "$@" --quit; }
# Read-only screens can run side by side.
shot --screen status --snapshot "$OUT/5_status.png" --snapshot-delay 12 &
shot --screen analyze --analyze all --snapshot "$OUT/3_analyze.png" --snapshot-wait analyze &
shot --screen uninstall --uninstall-preview "Android File Transfer" --snapshot "$OUT/4_uninstall.png" --snapshot-wait uninstall --snapshot-delay 3 &
wait
shot --screen analyze --analyze "$HOME/Downloads" --snapshot "$OUT/3b_analyze_downloads.png" --snapshot-wait analyze
# Cleanup previews one at a time: each writes Mole's ~/.config/mole/clean-list.txt.
shot --screen clean --scan --snapshot "$OUT/2a_clean_scanning.png" --snapshot-delay 16
sleep 2
shot --screen clean --scan --snapshot "$OUT/2b_clean_preview.png" --snapshot-wait clean --uncheck 2
shot --screen clean --scan --snapshot "$OUT/2c_clean_confirm.png" --snapshot-wait clean --confirm --snapshot-delay 3
shot --screen overview --snapshot "$OUT/1_overview.png" --snapshot-delay 10
ls -la "$OUT"
