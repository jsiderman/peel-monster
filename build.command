#!/bin/zsh
set -eu
cd "$(dirname "$0")"
app="Peel Monster.app"
contents="$app/Contents"
resources="$contents/Resources"
mkdir -p "$contents/MacOS" "$resources/Starter/Samples"
swiftc -target "$(uname -m)-apple-macosx14.0" -O Sources/*.swift -o "$contents/MacOS/PeelMonster"
cp Info.plist "$contents/"
cp AppIcon.icns "Export Stickers.jsx" "$resources/"
cp Starter/Sheet.json "$resources/Starter/"
cp Starter/Samples/*.png "$resources/Starter/Samples/"
codesign --force --sign - "$app"
echo "Built $app"
