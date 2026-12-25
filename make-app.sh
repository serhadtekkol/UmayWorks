#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT_DIR"

# Universal (Apple Silicon + Intel) so a downloaded build runs on any Mac without recompiling.
ARCH_FLAGS=(--arch arm64 --arch x86_64)

echo "Building UmayWorks (release, universal)..."
swift build -c release "${ARCH_FLAGS[@]}"

BIN_DIR="$(swift build -c release "${ARCH_FLAGS[@]}" --show-bin-path)"
BIN_PATH="$BIN_DIR/SerTerm"

if [[ ! -x "$BIN_PATH" ]]; then
    echo "Error: release binary not found at $BIN_PATH" >&2
    exit 1
fi

APP_DIR="$ROOT_DIR/build/UmayWorks.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/SerTerm"
chmod +x "$MACOS_DIR/SerTerm"
# Regenerate with: swift Scripts/make-icon.swift /tmp/AppIcon.iconset && iconutil -c icns /tmp/AppIcon.iconset -o Assets/AppIcon.icns
cp "$(dirname "$0")/Assets/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"

# Single source of truth: the app compares this with VERSION on GitHub to offer updates.
VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>tr</string>
    <key>CFBundleDisplayName</key>
    <string>UmayWorks</string>
    <key>CFBundleExecutable</key>
    <string>SerTerm</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.serhad.serterm</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>UmayWorks</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>NSBonjourServices</key>
    <array>
        <string>_ssh._tcp</string>
    </array>
    <key>NSLocalNetworkUsageDescription</key>
    <string>UmayWorks, Uzak Mac'ler bölümünde aynı ağdaki Uzaktan Giriş'i açık Mac'leri bulmak için yerel ağı tarar.</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>com.serhad.serterm</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>umayworks</string>
            </array>
        </dict>
    </array>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
EOF

printf 'APPL????' > "$CONTENTS_DIR/PkgInfo"

if command -v codesign >/dev/null 2>&1; then
    codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true
fi

echo "Assembled $APP_DIR"
