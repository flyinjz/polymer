#!/usr/bin/env bash
# Gets Satoshi from Fontshare for the app: Resources/Fonts/Families/Satoshi-Variable*.ttf and its license.
# The Fontshare license lets an app ship the font but not a public repository, so these files are git-ignored
# and every machine that builds i2s runs this once. Without them i2s draws Geist wherever a theme asks for Satoshi.
set -euo pipefail

FONTS="$(cd "$(dirname "$0")/.." && pwd)/Resources/Fonts"
if [ -f "$FONTS/Families/Satoshi-Variable.ttf" ] && [ -f "$FONTS/Families/Satoshi-VariableItalic.ttf" ] && [ -f "$FONTS/Licenses/Satoshi.txt" ]; then
    echo "Satoshi is already here."
    exit 0
fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
curl -fsSL --retry 2 -o "$TMP/satoshi.zip" "https://api.fontshare.com/v2/fonts/download/satoshi"
unzip -q "$TMP/satoshi.zip" -d "$TMP/satoshi"
roman="$(find "$TMP/satoshi" -name 'Satoshi-Variable.ttf' -not -path '*__MACOSX*' | head -1)"
italic="$(find "$TMP/satoshi" -name 'Satoshi-VariableItalic.ttf' -not -path '*__MACOSX*' | head -1)"
license="$(find "$TMP/satoshi" -iname '*FFL*.txt' -not -path '*__MACOSX*' | head -1)"
if [ -z "$roman" ] || [ -z "$italic" ] || [ -z "$license" ]; then
    echo "error: the download is not laid out as expected. It holds:" >&2
    (cd "$TMP/satoshi" && find . -type f) >&2
    exit 1
fi
cp "$roman" "$FONTS/Families/Satoshi-Variable.ttf"
cp "$italic" "$FONTS/Families/Satoshi-VariableItalic.ttf"
cp "$license" "$FONTS/Licenses/Satoshi.txt"
echo "Satoshi is in $FONTS/Families."
