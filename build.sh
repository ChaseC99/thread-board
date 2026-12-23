#!/bin/bash
set -eu
cd "$(dirname "$0")"
umask 077
minimum_macos=14.0
target="$(uname -m)-apple-macosx$minimum_macos"
out="build/Thread Board.app/Contents"
mkdir -p "$out/MacOS" "$out/Resources"
cat > "$out/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Thread Board</string>
<key>CFBundleDisplayName</key><string>Thread Board</string>
<key>CFBundleIdentifier</key><string>local.agentdesk.mac</string>
<key>CFBundleExecutable</key><string>ThreadBoard</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleIconFile</key><string>Desk.icns</string>
<key>LSMinimumSystemVersion</key><string>$minimum_macos</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
swiftc -target "$target" Observer.swift -o "$out/MacOS/Observe"
swiftc -target "$target" Feed.swift Store.swift Activity.swift Dashboard.swift Views.swift Hooks.swift main.swift -o "$out/MacOS/ThreadBoard"
cp Desk.icns Icons/OperatorTemplate.svg "$out/Resources/"
codesign --force --sign - "$out/MacOS/Observe"
codesign --force --sign - "build/Thread Board.app"
codesign --verify --deep --strict "build/Thread Board.app"
