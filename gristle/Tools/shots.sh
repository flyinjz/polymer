#!/usr/bin/env bash
# Renders screens offscreen, side by side. Usage: bash Tools/shots.sh <folder> <scale> [screen ...]
cd "$(dirname "$0")/.." && OUT="$1" SCALE="$2"; shift 2; mkdir -p "$OUT"
[ $# -gt 0 ] || set -- body house dubstep jungle chimera dissect dissect-hits dissect-chords life-empty life
for s in "$@"; do .build/release/Gristle --screen "$s" --scale "$SCALE" --headless-render "$OUT/$s.png" & done; wait
