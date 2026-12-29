#!/bin/zsh
set -eu
cd "$(dirname "$0")"
app="Peel Monster.app"
stage=$(mktemp -d .peel-build.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
contents="$stage/$app/Contents"
resources="$contents/Resources"
mkdir -p "$contents/MacOS" "$resources/Starter/Samples"
swiftc -target "$(uname -m)-apple-macosx14.0" -O Sources/*.swift -o "$contents/MacOS/PeelMonster"
cp Info.plist "$contents/"
cp AppIcon.icns "Export Stickers.jsx" "$resources/"
cp Starter/Sheet.json "$resources/Starter/"
# Only ship the public samples, even if other PNGs exist in the checkout.
for sample in "Cosmic Pickup" "Daisy Days" "Mix Tape" "Peel Pal" "Roller Disco" "Sunny Drip" "Turbo Coffee"; do
    cp "Starter/Samples/$sample.png" "$resources/Starter/Samples/"
done
codesign --force --sign - "$stage/$app"
codesign --verify --strict "$stage/$app"

if [[ -e "$app" || -L "$app" ]]; then
    if [[ -L "$app" || ! -f "$app/Contents/MacOS/PeelMonster" ]]; then
        echo "Move the existing $app aside before building." >&2
        exit 1
    fi
    # Swap on the same volume so a failed rebuild leaves the prior app intact.
    swift -e 'import Darwin
        if renamex_np(CommandLine.arguments[1], CommandLine.arguments[2], UInt32(RENAME_SWAP)) != 0 {
            perror("Could not replace the previous build")
            exit(1)
        }' "$stage/$app" "$app"
else
    mv "$stage/$app" "$app"
fi
echo "Built $app"
