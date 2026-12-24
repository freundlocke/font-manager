#!/bin/zsh
# Baut dist/Font-Manager.app. Signatur: SIGN_IDENTITY, sonst nur lokal gültig ("ad hoc").
set -euo pipefail
cd "${0:A:h}/.."
VERSION="${VERSION:-0.1.0}"
swift build -c release --product FontManagerApp
swift build -c release --product fontctl
swift build -c release --product fontmanager-mcp
BIN="$(swift build -c release --show-bin-path)"
APP="dist/Font-Manager.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Erst löschen: Überschreiben würde eine noch laufende Instanz beschädigen
rm -f "$APP/Contents/MacOS/Font-Manager" "$APP/Contents/MacOS/fontctl" "$APP/Contents/MacOS/fontmanager-mcp"
cp "$BIN/FontManagerApp" "$APP/Contents/MacOS/Font-Manager"
cp "$BIN/fontctl" "$APP/Contents/MacOS/fontctl"
cp "$BIN/fontmanager-mcp" "$APP/Contents/MacOS/fontmanager-mcp"
# Debug-Angaben enthalten Build-Pfade des Rechners; für die Weitergabe entfernen
strip -S "$APP/Contents/MacOS/Font-Manager" "$APP/Contents/MacOS/fontctl" "$APP/Contents/MacOS/fontmanager-mcp"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.freundlocke.fontmanager</string>
<key>CFBundleName</key><string>Font-Manager</string>
<key>CFBundleExecutable</key><string>Font-Manager</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppleEventsUsageDescription</key><string>Font-Manager liest, welche Schriften in deinen offenen Dokumenten in InDesign und Illustrator fehlen, und aktiviert sie aus deiner Bibliothek. Dokumente werden nicht verändert.</string>
</dict></plist>
P
codesign --force --sign "${SIGN_IDENTITY:--}" "$APP/Contents/MacOS/fontctl"
codesign --force --sign "${SIGN_IDENTITY:--}" "$APP/Contents/MacOS/fontmanager-mcp"
codesign --force --sign "${SIGN_IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"
echo "✓ $APP ($VERSION), mindestens macOS $(vtool -show-build "$APP/Contents/MacOS/Font-Manager" | awk '/minos/{print $2; exit}')"
