#!/bin/bash
# Redraws the README pictures in docs/screenshots (light and dark) from the real views, with
# sample settings. Nothing is shown on screen and the saved settings and keys are not touched.
# Usage: scripts/screenshots.sh [output folder]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/docs/screenshots}"

APP="$("$ROOT/scripts/build.sh" Debug | tail -1)"
[ -d "$APP" ] || { echo "error: build did not produce $APP" >&2; exit 1; }

# The `-key value` arguments override the saved settings for this run only.
"$APP/Contents/MacOS/RecordMeet" --readme-screenshots "$OUT" \
    -recordingsFolder "" -source teams -keepTracks NO -skipMeetingPrompt NO \
    -skipTranscription NO -transcriptionEngine apple -transcriptionLanguage en \
    -openaiHasKey NO -googleHasKey NO -openaiModel "" -googleModel "" 2>/dev/null
ls "$OUT"
