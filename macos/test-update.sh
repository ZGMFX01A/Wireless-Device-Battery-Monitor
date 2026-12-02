#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=$(mktemp -d "${TMPDIR:-/tmp}/wdbm-updater.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
baseline="${1:-dist/无线设备电量监控.app}"
test -d "$baseline" || { echo 'Build the macOS app first or provide a local .app path.' >&2; exit 1; }

ditto "$baseline" "$scratch/Installed.app"
ditto "$baseline" "$scratch/Incoming.app"
plutil -replace CFBundleShortVersionString -string 99.0.0 "$scratch/Incoming.app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$scratch/Incoming.app"
ditto -c -k --keepParent "$scratch/Incoming.app" "$scratch/incoming.zip"

python3 - "$scratch" <<'PY'
import stat
import sys
import zipfile
from pathlib import Path

scratch = Path(sys.argv[1])
for specimen in ("traversal", "symlink"):
    with zipfile.ZipFile(scratch / f"{specimen}.zip", "w") as archive:
        archive.writestr("Incoming.app/Contents/Info.plist", "fixture")
        archive.writestr("Incoming.app/Contents/MacOS/WirelessDeviceBatteryMonitor", "fixture")
        if specimen == "traversal":
            archive.writestr("Incoming.app/../../../escaped", "fixture")
        else:
            link = zipfile.ZipInfo("Incoming.app/Contents/link")
            link.create_system = 3
            link.external_attr = (stat.S_IFLNK | 0o777) << 16
            archive.writestr(link, "../../../escaped")
PY

xcrun swiftc -swift-version 5 -warnings-as-errors macos/Sources/{Models,Localization,Updates,UpdateTransport,UpdateInstaller,ZIPContents}.swift \
    macos/Tests/UpdateInstallationTests.swift -o "$scratch/UpdateInstallationTests"
"$scratch/UpdateInstallationTests" "$scratch/Installed.app" "$scratch/incoming.zip" \
    "$scratch/traversal.zip" "$scratch/symlink.zip" "$baseline"
