#!/usr/bin/env bash
# UmayWorks installer: downloads the prebuilt, signed app from the latest GitHub release
# and puts it in /Applications. Nothing is compiled or signed on your Mac.
#   curl -fsSL https://raw.githubusercontent.com/serhadtekkol/UmayWorks/main/install.sh | bash
set -euo pipefail

URL="https://github.com/serhadtekkol/UmayWorks/releases/latest/download/UmayWorks.zip"
DEST="${UMAYWORKS_DIR:-/Applications}"
APP="$DEST/UmayWorks.app"

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "UmayWorks yalnızca macOS'ta çalışır." >&2
    exit 1
fi
major="$(sw_vers -productVersion | cut -d. -f1)"
if (( major < 14 )); then
    echo "UmayWorks macOS 14 (Sonoma) veya üstünü gerektirir." >&2
    exit 1
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "UmayWorks indiriliyor..."
curl -fL --progress-bar "$URL" -o "$TMP/UmayWorks.zip"
ditto -x -k "$TMP/UmayWorks.zip" "$TMP"
[[ -d "$TMP/UmayWorks.app" ]] || { echo "İndirilen arşivde UmayWorks.app yok." >&2; exit 1; }

SUDO=""
[[ -w "$DEST" ]] || SUDO="sudo"
pkill -f "$APP/Contents/MacOS/SerTerm" 2>/dev/null || true
$SUDO rm -rf "$APP"
$SUDO ditto "$TMP/UmayWorks.app" "$APP"

echo "Kuruldu: $APP"
open "$APP"
