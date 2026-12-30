#!/usr/bin/env bash
# Builds Polymer Studio and runs its self-tests side by side. Usage: bash Tools/check.sh [test ...]
set -uo pipefail
cd "$(dirname "$0")/.."
swift build -c release 2>&1 | grep -E "error|warning: .*PolymerStudio" | head -30
[ "${PIPESTATUS[0]}" = 0 ] || exit 1
OUT="$(mktemp -d)"; BAD=0; ALL=$#; [ $# -gt 0 ] || set -- instruments knobs pitch mix held files studio keys hands
for t in "$@"; do ( .build/release/PolymerStudio --self-test "$t" ${STUDIO_DATA:+--data "$STUDIO_DATA"} > "$OUT/$t" 2>&1; echo $? > "$OUT/$t.code" ) & done; wait
for t in "$@"; do cat "$OUT/$t"; [ "$(cat "$OUT/$t.code")" = 0 ] || BAD=1; done
# Timings mean nothing on a busy machine, so these run alone, last.
if [ "$ALL" = 0 ]; then for t in deadline frames; do .build/release/PolymerStudio --self-test "$t" || BAD=1; done; fi
exit $BAD
