#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

output="${1:-dist/无线设备电量监控.app}"
[[ "$output" = /* ]] || output="$PWD/$output"
[[ "$output" = *.app ]] || { echo 'Output must end in .app' >&2; exit 1; }
revision=$(git rev-parse HEAD)
if [[ -n "$(git status --porcelain)" ]]; then revision="$revision-dirty"; fi
mkdir -p "$(dirname "$output")"
stage=$(mktemp -d "$(dirname "$output")/.wdbm-build.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/$(basename "$output")"
resources="$app/Contents/Resources"
executable="$app/Contents/MacOS/WirelessDeviceBatteryMonitor"
mkdir -p "$resources" "$(dirname "$executable")"
cp macos/Info.plist "$app/Contents/Info.plist"
/usr/bin/plutil -replace WDBMSourceRevision -string "$revision" "$app/Contents/Info.plist"
if [[ -n "${WDBM_UPDATE_PUBLIC_KEY:-}" ]]; then
    [[ "$WDBM_UPDATE_PUBLIC_KEY" =~ ^[0-9A-Fa-f]{64}$ ]] || { echo 'Invalid Ed25519 public key' >&2; exit 1; }
    /usr/bin/plutil -insert WDBMUpdatePublicKey -string "$WDBM_UPDATE_PUBLIC_KEY" "$app/Contents/Info.plist"
fi
if [[ -n "${WDBM_UPDATE_SIGNING_TEAM:-}" ]]; then
    [[ "$WDBM_UPDATE_SIGNING_TEAM" =~ ^[A-Z0-9]{10}$ ]] || { echo 'Invalid macOS signing team ID' >&2; exit 1; }
    /usr/bin/plutil -insert WDBMUpdateSigningTeam -string "$WDBM_UPDATE_SIGNING_TEAM" "$app/Contents/Info.plist"
fi
cp LICENSE macos/THIRD-PARTY-NOTICES "$resources/"
cp assets/*.svg "$resources/"
/usr/bin/sips -s format icns assets/logo.png --out "$resources/AppIcon.icns" >/dev/null
python3 macos/shared-resources.py src/ui/strings.rs "$resources/UpstreamStrings.json"

source_files=()
while IFS= read -r path; do source_files+=("$path"); done < <(find macos/Sources -name '*.swift' -type f | sort)
sdk=$(xcrun --sdk macosx --show-sdk-path)
for arch in arm64 x86_64; do
    xcrun --sdk macosx swiftc -swift-version 5 -O -sdk "$sdk" -target "$arch-apple-macosx13.0" \
        "${source_files[@]}" -o "$stage/$arch"
done
xcrun lipo -create "$stage/arm64" "$stage/x86_64" -output "$executable"
/usr/bin/codesign --force --timestamp=none --sign "${WDBM_CODESIGN_IDENTITY:--}" "$app"
/usr/bin/codesign --verify --strict --deep "$app"
if [[ -e "$output" || -L "$output" ]]; then
    if [[ -L "$output" || "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$output/Contents/Info.plist" 2>/dev/null)" != 'local.wdbm.macos' ]]; then
        echo 'Output path is already in use by another file' >&2
        exit 1
    fi
    mv "$output" "$stage/previous.app"
fi
if ! mv "$app" "$output"; then
    if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$output"; fi
    exit 1
fi
printf '%s\n%s\n' "$output" "$revision"
