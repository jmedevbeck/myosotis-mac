#!/bin/bash
# The whole self-test, its independent parts side by side: about a third of the
# time of a plain `--selftest`, for the same checks.
#   tools/selftest.sh [part …]     all of them by default
set -uo pipefail
cd "$(dirname "$0")/.."
APP="dist/Myosotis.app/Contents/MacOS/Myosotis"
LOGS="$(mktemp -d)"
parts=("$@"); [ $# -eq 0 ] && parts=(1 2 3 4 5)
status=0
report() {
  echo "part $1 : $(grep '^bilan' "$LOGS/$1.log" || echo 'PAS DE BILAN (plantage ?)')"
  grep '✗\|  ! ' "$LOGS/$1.log"
}
pids=(); ran=()
for n in "${parts[@]}"; do
  [ "$n" = 5 ] && continue
  mkdir -p "$LOGS/tmp$n"
  # Its own temporary folder: PDFKit names its scratch files after the document.
  TMPDIR="$LOGS/tmp$n/" "$APP" --selftest "$LOGS/$n" --part "$n" > "$LOGS/$n.log" 2>&1 & pids+=($!); ran+=("$n")
done
for i in "${!pids[@]}"; do wait "${pids[$i]}" || status=1; report "${ran[$i]}"; done
# Reads the clipboard and switches language: alone, once the others are done.
if [[ " ${parts[*]} " == *" 5 "* ]]; then
  "$APP" --selftest "$LOGS/5" --part 5 > "$LOGS/5.log" 2>&1 || status=1; report 5
fi
echo "journaux : $LOGS"
exit $status
