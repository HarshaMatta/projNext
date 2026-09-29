#!/bin/bash
set -euo pipefail

variant="${1:-baseline}"
case "$variant" in
  baseline|no-inspector|static-inspector|static-mode) ;;
  *) echo "Usage: $0 [baseline|no-inspector|static-inspector|static-mode] [Next.app]" >&2; exit 2 ;;
esac
repo="$(cd "$(dirname "$0")/.." && pwd)"
app="${2:-$repo/build/layout-diagnostics/Next.app}"
if [[ ! -x "$app/Contents/MacOS/Next" ]]; then
  echo "Diagnostic app missing. Build using Scripts/capture-layout-exception.lldb instructions." >&2
  exit 2
fi
session="$(rtk proxy mktemp -d "$repo/build/layout-diagnostics/session-$variant-XXXXXX")"
rtk proxy python3 - "$repo/Scripts/capture-layout-exception.lldb" "$session/capture.lldb" "$variant" <<'PY'
from pathlib import Path
import sys
source, destination, variant = sys.argv[1:]
Path(destination).write_text(Path(source).read_text().replace('--qa-layout-variant baseline', '--qa-layout-variant ' + variant))
PY
echo "Diagnostic variant: $variant. Transcript: $session/session.log"
echo "At an exception, LLDB stops after printing the exception, all stacks, and recent transitions."
rtk proxy /usr/bin/script -q "$session/session.log" xcrun lldb -s "$session/capture.lldb" -- "$app/Contents/MacOS/Next"
