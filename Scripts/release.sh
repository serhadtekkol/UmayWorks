#!/usr/bin/env bash
# Builds the distributable artifacts into dist/: UmayWorks.zip (used by install.sh) and UmayWorks.dmg.
# Version comes from VERSION. Order matters, because running apps poll VERSION on GitHub:
#   1. bump VERSION   2. Scripts/release.sh   3. gh release create vX.Y.Z dist/UmayWorks.zip dist/UmayWorks.dmg
#   4. only then commit + push VERSION
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

./make-app.sh
APP="build/UmayWorks.app"
codesign --verify --deep --strict "$APP"

rm -rf dist && mkdir -p dist
# ditto keeps the bundle's code signature intact (plain zip can break it).
ditto -c -k --keepParent "$APP" dist/UmayWorks.zip

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname UmayWorks -srcfolder "$STAGE" -ov -format UDZO dist/UmayWorks.dmg >/dev/null

shasum -a 256 dist/UmayWorks.zip dist/UmayWorks.dmg
