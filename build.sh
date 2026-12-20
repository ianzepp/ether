#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ "${1:-}" == "--regenerate" ]]; then ./generate.sh; fi
cfg="${CONFIG:-release}"
swift build -c "$cfg"
binary="$(swift build -c "$cfg" --show-bin-path)/Ether"
app="${APP_PATH:-$PWD/dist/Ether.app}"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp "$binary" "$app/Contents/MacOS/Ether"
cp Info.plist "$app/Contents/"
cp Bridge/reader.py Bridge/linein.py Ether.icns Resources/* "$app/Contents/Resources/"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "Built $app"
