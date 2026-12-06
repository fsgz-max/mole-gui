#!/bin/bash
# Pictures of the screens added in the "do everything" round.
OUT="${1:?output dir}"; mkdir -p "$OUT"
B="/Applications/Mole GUI.app/Contents/MacOS/MoleGUI"
shot() { timeout 300 "$B" "$@" --quit >/dev/null 2>&1; }
shot --screen security --snapshot "$OUT/security.png" --snapshot-wait security --snapshot-delay 25
shot --screen whitelist --snapshot "$OUT/whitelist.png" --snapshot-delay 4
shot --screen analyze --analyze "$HOME" --map --snapshot "$OUT/diskmap.png" --snapshot-wait analyze --snapshot-delay 2
shot --screen analyze --analyze-tab big --snapshot "$OUT/bigfiles.png" --snapshot-wait big --snapshot-delay 2
shot --screen analyze --analyze-tab dupes --snapshot "$OUT/dupes.png" --snapshot-wait dupes --snapshot-delay 2
shot --screen uninstall --updates --snapshot "$OUT/updates.png" --snapshot-wait brew --snapshot-delay 2
shot --screen menubar --snapshot "$OUT/menubar.png" --snapshot-delay 6
shot --screen status --snapshot "$OUT/status.png" --snapshot-delay 12
shot --screen clean --snapshot "$OUT/clean_idle.png" --snapshot-delay 3
ls -la "$OUT"
