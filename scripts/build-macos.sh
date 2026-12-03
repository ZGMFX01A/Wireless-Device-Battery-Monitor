#!/usr/bin/env bash
set -euo pipefail

# SPDX-FileCopyrightText: 2026 ZGMFX01A
# SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
# See LICENSE in the repository root for the full terms.

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
version="${APP_VERSION:-}"
arch=universal
profile=release
out_dir="$root/dist"
skip_dmg=false

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

while (( $# )); do
    case "$1" in
        --version|--arch|--profile|--out-dir)
            [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || fail "Missing value for $1"
            case "$1" in
                --version) version="$2" ;;
                --arch) arch="$2" ;;
                --profile) profile="$2" ;;
                --out-dir) out_dir="$2" ;;
            esac
            shift 2
            ;;
        --skip-dmg)
            skip_dmg=true
            shift
            ;;
        *) fail "Unknown argument: $1" ;;
    esac
done

if [[ -z "$version" ]]; then
    version="$(sed -n '/^\[package\]/,/^\[/s/^version = "\([^"]*\)"$/\1/p' "$root/Cargo.toml")"
fi
version="${version#v}"
[[ "$version" =~ ^(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})$ ]] ||
    fail "Expected an X.Y.Z version"
IFS=. read -r major minor patch <<< "$version"
(( major <= 65535 && minor <= 65535 && patch <= 65535 )) ||
    fail "Each version field must be at most 65535"

case "$arch" in
    universal) targets=(aarch64-apple-darwin x86_64-apple-darwin) ;;
    arm64) targets=(aarch64-apple-darwin) ;;
    x86_64) targets=(x86_64-apple-darwin) ;;
    *) fail "Expected --arch universal, x86_64, or arm64" ;;
esac
case "$profile" in
    release|debug) ;;
    *) fail "Expected --profile release or debug" ;;
esac

[[ -f "$root/../mouse-battery-core/Cargo.toml" ]] ||
    fail "Expected ../mouse-battery-core/Cargo.toml next to the application repository"
mkdir -p -- "$out_dir"
out_dir="$(cd -- "$out_dir" && pwd)"
cd -- "$root"

export APP_VERSION="$version"
export MACOSX_DEPLOYMENT_TARGET=13.0
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$root/target}"

binaries=()
for target in "${targets[@]}"; do
    args=(build --locked --bin mouse-battery-gpui --target "$target")
    if [[ "$profile" == release ]]; then
        args+=(--release)
    fi
    cargo "${args[@]}"
    binaries+=("$CARGO_TARGET_DIR/$target/$profile/mouse-battery-gpui")
done

# Stage on the output filesystem so publishing can use an atomic rename.
stage="$(mktemp -d "$out_dir/.build-macos.XXXXXX")"
trap 'rm -rf -- "$stage"' EXIT
name=WirelessDeviceBatteryMonitor
staged_app="$stage/$name.app"
executable="$staged_app/Contents/MacOS/$name"
resources="$staged_app/Contents/Resources"
mkdir -p -- "$staged_app/Contents/MacOS" "$resources"
if [[ "$arch" == universal ]]; then
    lipo -create "${binaries[@]}" -output "$executable"
    lipo "$executable" -verify_arch arm64 x86_64
else
    cp "${binaries[0]}" "$executable"
    lipo "$executable" -verify_arch "$arch"
fi
lipo -info "$executable"
chmod 755 "$executable"
plist="$staged_app/Contents/Info.plist"
cp macos/Info.plist "$plist"
/usr/bin/plutil -replace CFBundleShortVersionString -string "$version" "$plist"
/usr/bin/plutil -replace CFBundleVersion -string "$version" "$plist"
/usr/bin/sips -s format icns assets/logo.png --out "$resources/AppIcon.icns" >/dev/null
cp LICENSE "$resources/LICENSE"

identity="${WDBM_CODESIGN_IDENTITY:--}"
if [[ "$identity" == - ]]; then
    /usr/bin/codesign --force --deep --timestamp=none --sign - "$staged_app"
else
    /usr/bin/codesign --force --deep --options runtime --timestamp --sign "$identity" "$staged_app"
fi
/usr/bin/codesign --verify --strict --deep "$staged_app"

if [[ "$arch" == universal || "$arch" == "$(uname -m)" ]]; then
    embedded_version="$("$executable" --version)"
    [[ "$embedded_version" == "$version" ]] || fail "Embedded version does not match $version"
    "$executable" --smoke-test
    "$executable" --smoke-test compat
fi

if ! "$skip_dmg"; then
    dmg_stage="$stage/dmg"
    mkdir -- "$dmg_stage"
    /usr/bin/ditto "$staged_app" "$dmg_stage/$name.app"
    ln -s /Applications "$dmg_stage/Applications"
fi

# A directory rename can install a new bundle. Replacing an existing nonempty
# bundle atomically requires the macOS swap flag.
xcrun clang -x c - -o "$stage/publish-app" <<'C'
#include <errno.h>
#include <stdio.h>
int main(int argc, char **argv) {
    if (argc != 3) {
        return 2;
    }
    if (renamex_np(argv[1], argv[2], RENAME_EXCL) == 0 ||
        (errno == EEXIST && renamex_np(argv[1], argv[2], RENAME_SWAP) == 0)) {
        return 0;
    }
    perror("Publishing the application bundle");
    return 1;
}
C
"$stage/publish-app" "$staged_app" "$out_dir/$name.app"
printf 'Application: %s\n' "$out_dir/$name.app"

if ! "$skip_dmg"; then
    dmg_path="$out_dir/$name-macOS-v${version}.dmg"
    app_commit="$(git rev-parse HEAD)"
    /usr/bin/hdiutil create -volname "Wireless Device Battery Monitor" -srcfolder "$dmg_stage" -ov -format UDZO "$dmg_path" >/dev/null
    if [[ -n "${WDBM_NOTARY_PROFILE:-}" && "$identity" != - ]]; then
        xcrun notarytool submit "$dmg_path" --keychain-profile "$WDBM_NOTARY_PROFILE" --wait
        xcrun stapler staple "$dmg_path"
    fi
    checksum="$(shasum -a 256 < "$dmg_path")"
    sha256="${checksum%% *}"
    size="$(stat -f%z "$dmg_path")"
    cat > "$stage/build-info-macos.json" <<JSON
{
  "version": "$version",
  "arch": "$arch",
  "app_commit": "$app_commit",
  "artifact": "${dmg_path##*/}",
  "sha256": "$sha256",
  "size": $size
}
JSON
    mv -f -- "$stage/build-info-macos.json" "$out_dir/build-info-macos.json"
    printf 'Disk image: %s\n' "$dmg_path"
fi
