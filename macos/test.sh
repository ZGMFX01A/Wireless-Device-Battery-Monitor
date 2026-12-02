#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
stage=$(mktemp -d "${TMPDIR:-/tmp}/wdbm-test.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT

python3 macos/shared-resources.py src/ui/strings.rs "$stage/UpstreamStrings.json"
xcrun swiftc -swift-version 5 -warnings-as-errors macos/Sources/{BASReadSession,BluetoothBattery,BluetoothProfileReport,DeviceReadOperation,Models,Updates,UpdateTransport,Localization,PanelPlacement,LaunchMode,PreferencesStore}.swift \
    macos/Tests/{BehaviorTests,LaunchModeTests,BASTests}.swift -o "$stage/behavior-tests"
"$stage/behavior-tests"
xcrun swiftc -swift-version 5 -warnings-as-errors macos/Sources/{Models,BluetoothProfileReport,ControllerSystemBattery,DeviceDiscovery}.swift \
    macos/Sources/Protocols/*.swift macos/Tests/ProtocolTests.swift macos/Tests/*Replay.swift -o "$stage/protocol-tests"
"$stage/protocol-tests" "$@"
