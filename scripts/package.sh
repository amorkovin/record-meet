#!/bin/bash
# Builds a Release RecordMeet.app and packs it for distribution:
#   build/dist/RecordMeet-<version>.zip   (ditto, keeps the signature and symlinks)
#   build/dist/RecordMeet-<version>.dmg   (the app + an /Applications symlink)
# <version> is MARKETING_VERSION from project.yml. Opens no windows.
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

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/RecordMeet.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "Record Meet" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"

echo "Version $VERSION"
ls -lh "$ZIP" "$DMG"
echo "$DIST"
