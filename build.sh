#!/bin/bash
set -eu
cd "$(dirname "$0")"
umask 077
out="build/Agent Desk.app/Contents"
mkdir -p "$out/MacOS" "$out/Resources"
cat > "$out/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Agent Desk</string>
<key>CFBundleDisplayName</key><string>Agent Desk</string>
<key>CFBundleIdentifier</key><string>local.agentdesk.mac</string>
<key>CFBundleExecutable</key><string>AgentDesk</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleIconFile</key><string>Desk.icns</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
swiftc Observer.swift -o "$out/MacOS/Observe"
swiftc Feed.swift Store.swift Views.swift Hooks.swift main.swift -o "$out/MacOS/AgentDesk"
if test -f Desk.icns; then cp Desk.icns "$out/Resources/"; fi
codesign --force --sign - "$out/MacOS/Observe"
codesign --force --sign - "build/Agent Desk.app"
codesign --verify --deep --strict "build/Agent Desk.app"
