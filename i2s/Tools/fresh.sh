#!/usr/bin/env bash
# Runs i2s as someone who just installed it: no settings, no library, no history, an empty Music folder. Everything it
# keeps goes to a throwaway profile, so your own i2s is never read or changed, and whatever shows only once shows again.
#
#   bash Tools/fresh.sh                  a new profile, deleted when i2s closes
#   bash Tools/fresh.sh --keep           a new profile that stays
#   bash Tools/fresh.sh --again          the profile that stayed: the second launch, when one-time screens must be gone
#   bash Tools/fresh.sh --music <dir>    a new profile that finds music in <dir> (use a copy: tag edits are written to it)
#
# CONFIG=debug builds faster. Anything else is passed on to i2s. What the system remembers for itself (notification
# permission, the Dock) is not part of the profile.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROFILE="$ROOT/.build/fresh-profile"
mode=new
args=()
while [ $# -gt 0 ]; do
    case "$1" in
        --keep) mode=keep ;;
        --again) mode=again ;;
        --data) echo "error: fresh.sh chooses the data folder itself; run i2s directly to use --data." >&2; exit 2 ;;
        -h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        --music)
            [ $# -gt 1 ] && [ -d "$2" ] || { echo "error: --music needs a folder that exists." >&2; exit 2; }
            args+=("--music" "$(cd "$2" && pwd)"); shift ;;
        *) args+=("$1") ;;
    esac
    shift
done

if [ "$mode" = again ]; then
    [ -d "$PROFILE" ] || { echo "error: no profile was kept. Run fresh.sh --keep first." >&2; exit 2; }
else
    rm -rf "$PROFILE"
    mkdir -p "$PROFILE/Music"
fi
[ "$mode" = new ] && trap 'rm -rf "$PROFILE"' EXIT

data="$PROFILE"
command -v cygpath >/dev/null 2>&1 && data="$(cygpath -m "$PROFILE")"
cd "$ROOT"
swift run -c "${CONFIG:-release}" I2S --data "$data" ${args[@]+"${args[@]}"}
