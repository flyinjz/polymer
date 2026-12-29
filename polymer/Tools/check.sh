#!/usr/bin/env bash
# Builds and runs the checks, printing only what matters: compiler errors,
# failed checks and the summary. Run from the repository root, on Windows
# (Git Bash) or the Mac.
#   bash Tools/check.sh [debug|release] [filter]
set -u
config="${1:-release}"
filter="${2:-}"

case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*) windows=1 ;;
    *) windows=0 ;;
esac
if [ "$config" = "debug" ]; then flag=""; else flag="-c release"; fi
if [ "$windows" = 1 ]; then
    if [ "$config" = "debug" ]; then dir="Debug"; else dir="Release"; fi
    bin=".build/out/Products/$dir-windows-x86_64/polymer.exe"
else
    if [ "$config" = "debug" ]; then bin=".build/debug/polymer"; else bin=".build/release/polymer"; fi
fi

log="$(swift build $flag 2>&1)"
if ! echo "$log" | grep -q "Build complete"; then
    echo "$log" | sed 's/\x1b\[[0-9;]*m//g' | grep -E "error" | grep -v "SwiftCompile\|Build failed" | cut -c1-300 | sort -u | head -40
    echo "build failed"
    exit 1
fi

# The example app must build from `import Polymer` alone (see Docs/APP_GUIDE.md).
log="$(swift build $flag --package-path Examples/MiniApp 2>&1)"
if ! echo "$log" | grep -q "Build complete"; then
    echo "$log" | sed 's/\x1b\[[0-9;]*m//g' | grep -E "error" | cut -c1-300 | sort -u | head -20
    echo "Examples/MiniApp build failed"
    exit 1
fi

# The handoff is read at the start of every session; keep it short.
lines=$(wc -l < Docs/HANDOFF.md)
if [ "$lines" -gt 150 ]; then
    echo "warning: Docs/HANDOFF.md is $lines lines (limit 150). Move finished notes to Docs/ARCHITECTURE.md and decisions to Docs/DECISIONS.md."
fi

# SwiftPM's own build system puts the tool elsewhere than Swift Build does; ask it where.
[ -x "$bin" ] || [ -x "$bin.exe" ] || bin="$(swift build $flag --show-bin-path)/polymer"
"$bin" check $filter 2>&1 | grep -v "^pass"
exit "${PIPESTATUS[0]}"
