#!/usr/bin/env bash
# Installs a Simulator build of i2s, gives it a few test songs, draws the phone screens headless
# inside the Simulator, then opens the app for real and takes a screenshot. Writes to <out>:
# the PNGs, the app's log and any crash report.
#   bash Tools/simulator_run.sh dist/ios-simulator/i2s.app out/simulator
set -uo pipefail

APP="$(cd "$1" && pwd)"
mkdir -p "$2"
OUT="$(cd "$2" && pwd)"
ID="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Info.plist")"
# No step may hang the run: each gets a time limit (macOS has no `timeout`).
limit() { local s="$1"; shift; perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$s" "$@"; }

# The newest iPhone the Simulator has.
DEV="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
d = json.load(sys.stdin)["devices"]
best = None
for runtime, devs in d.items():
    if "iOS" not in runtime: continue
    v = tuple(int(x) for x in runtime.split("iOS-")[-1].split("-") if x.isdigit())
    for dev in devs:
        if dev["name"].startswith("iPhone") and "Pro" in dev["name"]:
            key = (v, dev["name"])
            if best is None or key > best[0]: best = (key, dev["udid"])
print(best[1] if best else "")')"
[ -n "$DEV" ] || { echo "error: no iPhone simulator" >&2; xcrun simctl list devices available; exit 1; }
echo "Simulator: $DEV"
xcrun simctl boot "$DEV" 2>/dev/null || true
limit 300 xcrun simctl bootstatus "$DEV" -b >/dev/null || echo "warning: the Simulator did not report booted"
limit 180 xcrun simctl install "$DEV" "$APP"
APPDIR="$(xcrun simctl get_app_container "$DEV" "$ID" app)"
DATA="$(xcrun simctl get_app_container "$DEV" "$ID" data)"

# Three short songs in Documents, the app's music folder: 24-bit, 96 kHz stereo WAV.
python3 - "$DATA/Documents" <<'PY'
import math, os, struct, sys
folder = sys.argv[1]; os.makedirs(folder, exist_ok=True)
for n, hz in [("01 Glass", 220.0), ("02 Ink", 330.0), ("03 Ember", 440.0)]:
    rate, secs = 96000, 6
    frames = bytearray()
    for i in range(rate * secs):
        v = int(0.2 * math.sin(2 * math.pi * hz * i / rate) * 8388607)
        b = struct.pack("<i", v)[:3]
        frames += b + b
    data = bytes(frames)
    fmt = struct.pack("<HHIIHH", 1, 2, rate, rate * 6, 6, 24)
    with open(os.path.join(folder, n + ".wav"), "wb") as f:
        f.write(b"RIFF" + struct.pack("<I", 4 + 8 + len(fmt) + 8 + len(data)) + b"WAVE")
        f.write(b"fmt " + struct.pack("<I", len(fmt)) + fmt + b"data" + struct.pack("<I", len(data)) + data)
PY

# The phone screens, drawn headless by the iOS build (the same code as the live app).
limit 120 xcrun simctl spawn "$DEV" "$APPDIR/I2S" --list-screens > "$OUT/screens.txt" 2>&1 || echo "listing screens failed or timed out"
date -u +"%H:%M:%S drawing the phone screens"
# Three screens, the whole loop held to ten minutes, so the live launch below always runs.
# Every phone screen is drawn on Linux and on the Mac; here they prove the iOS build draws.
LOOP_END=$(( $(date +%s) + 600 ))
for s in phone-now-playing phone-library phone-lyrics; do
    grep -q "^ *$s\b" "$OUT/screens.txt" || { echo "no screen $s"; continue; }
    [ "$(date +%s)" -lt "$LOOP_END" ] || { echo "out of time before $s"; break; }
    echo "drawing $s"
    limit 200 xcrun simctl spawn "$DEV" "$APPDIR/I2S" --screen "$s" --size 393x852 --scale 3 --headless-render "$OUT/headless-$s.png" \
        > "$OUT/headless-$s.txt" 2>&1 || echo "headless $s failed: $(tail -3 "$OUT/headless-$s.txt")"
done

date -u +"%H:%M:%S opening the app"
# The live app: UIKit, the display link, Metal and the audio session.
START="$(date -u +%Y-%m-%dT%H:%M:%S)"
# POLYMER_TOUCH_DEMO: the app swipes and taps itself and logs what its frames cost;
# I2S_SHOWCASE: on the showcase library, so there are covers and long lists to draw.
export SIMCTL_CHILD_POLYMER_TOUCH_DEMO=1 SIMCTL_CHILD_I2S_SHOWCASE=1
limit 120 xcrun simctl launch "$DEV" "$ID" | tee "$OUT/launch.txt"
sleep 20
limit 60 xcrun simctl io "$DEV" screenshot "$OUT/live.png" || true
PID="$(awk -F': ' '{print $2}' "$OUT/launch.txt" | tr -d ' ')"
if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then echo "i2s is running (pid $PID)" | tee "$OUT/status.txt"
else echo "i2s is not running after launch" | tee "$OUT/status.txt"; fi
limit 120 xcrun simctl spawn "$DEV" log show --start "${START/T/ }" --predicate 'process == "I2S"' --style compact > "$OUT/log.txt" 2>&1 || true
grep -i "polymer" "$OUT/log.txt" | cut -c1-220 | tail -20 || true
cp ~/Library/Logs/DiagnosticReports/I2S* "$OUT/" 2>/dev/null || true
# What the run made, readable in the job's log (artifacts need a download).
ls -la "$OUT"
for png in "$OUT/live.png" "$OUT/headless-phone-now-playing.png"; do
    [ -f "$png" ] && limit 120 python3 "$(dirname "$0")/png_peek.py" "$png" 36
done
tail -20 "$OUT/log.txt" 2>/dev/null
grep -q "is running" "$OUT/status.txt"
