#!/bin/bash
# Builds LangSwitcher and packages it as a proper .app bundle in /Applications.
# A stable bundle path matters: macOS ties the Accessibility permission to the
# bundle identity, so reinstalling to the same path keeps the grant.
set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="LangSwitcher"
BUNDLE_ID="com.jeeon.langswitcher"
DEST="/Applications/${APP_NAME}.app"

echo "==> Building (release)…"
swift build -c release
BIN_PATH="$(swift build -c release --show-bin-path)/${APP_NAME}"

echo "==> Building app icon…"
# Render a 1024px PNG, then fan it out to an .icns via iconutil.
swiftc make_icon.swift -o make_icon
./make_icon icon_1024.png
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
for s in 16 32 64 128 256 512; do
    sips -z $s $s        icon_1024.png --out "$ICONSET/icon_${s}x${s}.png"      >/dev/null
    sips -z $((s*2)) $((s*2)) icon_1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o AppIcon.icns

echo "==> Assembling ${DEST}…"
rm -rf "$DEST"
mkdir -p "${DEST}/Contents/MacOS"
mkdir -p "${DEST}/Contents/Resources"
cp "$BIN_PATH" "${DEST}/Contents/MacOS/${APP_NAME}"
cp AppIcon.icns "${DEST}/Contents/Resources/AppIcon.icns"

cat > "${DEST}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>            <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>     <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>      <string>${BUNDLE_ID}</string>
    <key>CFBundleExecutable</key>      <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>        <string>AppIcon</string>
    <key>CFBundlePackageType</key>     <string>APPL</string>
    <key>CFBundleVersion</key>         <string>1.0</string>
    <key>CFBundleShortVersionString</key> <string>1.0</string>
    <key>LSMinimumSystemVersion</key>  <string>13.0</string>
    <key>LSUIElement</key>             <true/>
</dict>
</plist>
PLIST

# Ad-hoc code signature. Required so the Accessibility grant sticks to a stable identity
# across rebuilds (an unsigned binary gets a fresh identity each build and loses the grant).
echo "==> Code signing (ad-hoc)…"
codesign --force --deep --sign - "$DEST"

# Put an alias on the Desktop so the app is visible/launchable there.
echo "==> Placing alias on Desktop…"
DESKTOP_ALIAS="$HOME/Desktop/${APP_NAME}"
rm -f "$DESKTOP_ALIAS" "${DESKTOP_ALIAS}.app" 2>/dev/null || true
osascript >/dev/null <<OSA
tell application "Finder"
    make alias file to (POSIX file "${DEST}") at (path to desktop folder)
    set name of result to "${APP_NAME}"
end tell
OSA

echo "==> Done."
echo "    Installed: $DEST"
echo
echo "Next steps:"
echo "  1. Launch it:           open \"$DEST\""
echo "  2. Grant Accessibility: System Settings ▸ Privacy & Security ▸ Accessibility"
echo "     (the app prompts on first launch; add LangSwitcher and toggle it ON)"
echo "  3. Relaunch after granting:  open \"$DEST\""
