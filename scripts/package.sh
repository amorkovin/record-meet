#!/bin/bash
# Builds a Release RecordMeet.app and packs it for distribution:
#   build/dist/RecordMeet-<version>.zip   (ditto, keeps the signature and symlinks)
#   build/dist/RecordMeet-<version>.dmg   (the app + an /Applications symlink in a laid-out window:
#                                          background with an arrow, fixed size, no toolbar; scripts/dmg/)
# <version> is MARKETING_VERSION from project.yml. Opens no windows: dmgbuild writes the window
# layout (.DS_Store) itself instead of scripting Finder. dmgbuild is installed on first use into
# build/tools/dmgbuild (a Python venv; needs network once); it is a packaging tool only, not part of the app.
# Usage: scripts/package.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="$(sed -nE 's/^[[:space:]]*MARKETING_VERSION:[[:space:]]*"?([^"[:space:]]+)"?.*/\1/p' project.yml | head -1)"
[ -n "$VERSION" ] || { echo "error: MARKETING_VERSION not found in project.yml" >&2; exit 1; }

# build.sh verifies the signature and prints the .app path as its last line.
APP="$("$ROOT/scripts/build.sh" Release | tail -1)"
[ -d "$APP" ] || { echo "error: build did not produce $APP" >&2; exit 1; }
codesign --verify --deep --strict "$APP"

DIST="$ROOT/build/dist"
ZIP="$DIST/RecordMeet-$VERSION.zip"
DMG="$DIST/RecordMeet-$VERSION.dmg"
rm -rf "$DIST"
mkdir -p "$DIST"

ditto -c -k --keepParent "$APP" "$ZIP"

DMGBUILD_VERSION="1.6.5"
VENV="$ROOT/build/tools/dmgbuild"
if ! "$VENV/bin/dmgbuild" --help >/dev/null 2>&1 \
    || [ "$("$VENV/bin/python3" -m pip show dmgbuild 2>/dev/null | sed -n 's/^Version: //p')" != "$DMGBUILD_VERSION" ]; then
    rm -rf "$VENV"
    /usr/bin/python3 -m venv "$VENV"
    "$VENV/bin/python3" -m pip install --quiet --disable-pip-version-check "dmgbuild==$DMGBUILD_VERSION"
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
swift "$ROOT/scripts/dmg/background.swift" "$WORK"
"$VENV/bin/dmgbuild" -s "$ROOT/scripts/dmg/settings.py" \
    -D app="$APP" -D background="$WORK/background.png" "Record Meet" "$DMG" >/dev/null

echo "Version $VERSION"
ls -lh "$ZIP" "$DMG"
echo "$DIST"
