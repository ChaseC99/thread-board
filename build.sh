#!/bin/bash
set -eu
cd "$(dirname "$0")"
umask 077

configuration="${1:-debug}"
swift build -c "$configuration"
bin="$(swift build -c "$configuration" --show-bin-path)"

app="build/Thread Board.app"
out="$app/Contents"
mkdir -p "$out/MacOS" "$out/Resources"
cp Resources/Info.plist "$out/"
cp Resources/Desk.icns Resources/Icons/OperatorTemplate.svg "$out/Resources/"
cp .build/checkouts/zstd/LICENSE "$out/Resources/Zstandard-LICENSE.txt"
cp "$bin/ThreadBoard" "$bin/Observe" "$out/MacOS/"

codesign --force --sign - "$out/MacOS/Observe"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
