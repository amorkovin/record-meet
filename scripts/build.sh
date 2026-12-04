#!/bin/bash
# Builds RecordMeet.app into build/DerivedData and prints its path as the last line.
# Usage: scripts/build.sh [Debug|Release]   (default: Debug)
set -euo pipefail
CONFIGURATION="${1:-Debug}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
DERIVED_DATA="$ROOT/build/DerivedData"

# A stable self-signed identity keeps the TCC permissions (microphone, system audio) across
# rebuilds; ad-hoc signatures change on every build and macOS asks again.
SIGNING_IDENTITY_NAME="${SIGNING_IDENTITY_NAME:-Rekey Local Signing}"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "\"$SIGNING_IDENTITY_NAME\""; then
    SIGNING_IDENTITY="$SIGNING_IDENTITY_NAME"
else
    SIGNING_IDENTITY="-"
    echo "note: \"$SIGNING_IDENTITY_NAME\" not found, signing ad-hoc (permissions reset on every build)" >&2
fi

command -v xcodegen >/dev/null || { echo "error: xcodegen is not installed (brew install xcodegen)" >&2; exit 1; }
xcodegen generate --quiet

xcodebuild build \
    -project RecordMeet.xcodeproj \
    -scheme RecordMeet \
    -configuration "$CONFIGURATION" \
    -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$DERIVED_DATA" \
    -quiet \
    CODE_SIGN_IDENTITY="$SIGNING_IDENTITY"

APP="$DERIVED_DATA/Build/Products/$CONFIGURATION/RecordMeet.app"
codesign --verify --deep --strict "$APP"
echo "Signed with: $(codesign -dvv "$APP" 2>&1 | grep -E '^(Authority|Signature)=' | head -1)"
echo "$APP"
