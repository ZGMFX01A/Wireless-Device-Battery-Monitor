import Foundation

enum DiscoveryReadingReplay {
    static func run() {
        knownRefreshWithoutDiscovery()
        let left = BluetoothProfileReport.Accessory(addressID: "aaaa", name: "Same Name",
                                                     category: .headset, percent: 20, casePercent: 80)
        let right = BluetoothProfileReport.Accessory(addressID: "bbbb", name: "Same Name",
                                                      category: .headset, percent: 75, casePercent: nil)
        let bluetooth = DeviceDiscovery.systemBluetoothRows([left, right], representedByHID: [left.addressID])
        precondition(bluetooth.map(\.id) == ["bt-system-aaaa-case", "bt-system-bbbb"])
        precondition(bluetooth.map(\.reading) == [80, 75])

        let receiver = VendorUSBDevice(vendor: 0x046D, product: 0x0ACB, hostID: 5,
                                       productName: "G435", id: "official-host", connection: "USB 046D:0ACB")
        let unavailable = LogitechAudioBattery.row(for: receiver, result: .unavailable("protocol.g435Bridge"))
        precondition(unavailable.connectionFamily == .receiver)
        func fallback(_ samples: [DeviceSample], id: String? = nil, level: Int? = 75) -> DeviceSample? {
            DeviceDiscovery.systemUSBReading(from: samples, hostID: id ?? receiver.id, percent: level,
                                             charging: true, detail: "system")
        }
        let system = fallback([unavailable])
        precondition(system?.reading == 75 && system?.charging == true && system?.precision == .reportedPercent)
        precondition(system?.name == unavailable.name && system?.connectionFamily == .receiver)
        var voltage = unavailable
        voltage.batteryMillivolts = 3800
        let systemWithVoltage = fallback([voltage])
        precondition(systemWithVoltage?.batteryMillivolts == 3800 && systemWithVoltage?.batteryLabel == "75%")
        precondition(fallback([unavailable], level: 0)?.reading == 0)
        precondition(fallback([unavailable], level: 101) == nil)
        precondition(fallback([unavailable], id: "different-physical-device") == nil)
        precondition(fallback([unavailable, unavailable]) == nil)
        precondition(fallback([LogitechAudioBattery.row(for: receiver, result: .voltage(3800))]) == nil)
        precondition(fallback([LogitechAudioBattery.row(for: receiver, result: .unavailable("protocol.receiverUnlinked"))]) == nil)
        precondition(fallback([DeviceSample(id: receiver.id, name: "charging", category: .headset, connection: "USB",
                                           percent: nil, detail: "protocol.charging", charging: true)]) == nil)
        precondition(fallback([DeviceSample(id: receiver.id, name: "external power", category: .headset, connection: "USB",
                                           percent: nil, detail: "protocol.usbPower", charging: false)]) == nil)
        let key = USBIdentity.serialKey(hardwareID: "05AC:024F", serial: "real-serial-108", name: "Keyboard")!
        let otherProduct = USBIdentity.serialKey(hardwareID: "05AC:0250", serial: "real-serial-108", name: "Keyboard")!
        let duplicate = USBIdentity.duplicates([key, key, otherProduct])
        precondition(duplicate == [key])
        let first = USBIdentity.id(hardwareID: key.hardwareID, key: key, ambiguous: duplicate, port: "03110000", registryID: 1)
        let second = USBIdentity.id(hardwareID: key.hardwareID, key: key, ambiguous: duplicate, port: "03130000", registryID: 2)
        precondition(first != second && first.hasSuffix("03110000") && second.hasSuffix("03130000"))
        let data = try! JSONEncoder().encode(duplicate)
        let restored = USBIdentity.decodeCollisions(data)
        precondition(restored == duplicate && !String(decoding: data, as: UTF8.self).contains("real-serial-108"))
        precondition(USBIdentity.id(hardwareID: key.hardwareID, key: key, ambiguous: restored,
                                   port: "03130000", registryID: 45) == second)
        precondition(USBIdentity.decodeCollisions(Data("invalid".utf8)).isEmpty)
        let unique = USBIdentity.id(hardwareID: key.hardwareID, key: key, ambiguous: [], port: "03110000", registryID: 1)
        precondition(unique.contains("-serial-") && !unique.contains("real-serial-108"))
        for placeholder in ["FFFF-FF", "000000", "Serial Number", "Wireless Receiver"] {
            precondition(USBIdentity.serialKey(hardwareID: key.hardwareID, serial: placeholder, name: "Wireless Receiver") == nil)
        }
        let firstBluetooth = BluetoothHIDIdentity.resolve(physical: nil, serial: "shared-serial", registryID: 1)
        let secondBluetooth = BluetoothHIDIdentity.resolve(physical: "00:00:00:00:00:00", serial: "shared-serial", registryID: 2)
        precondition(firstBluetooth.id != secondBluetooth.id && firstBluetooth.addressID == nil && secondBluetooth.addressID == nil)
        let addressed = BluetoothHIDIdentity.resolve(physical: "opaque-physical-key", serial: "AA:BB:CC:DD:EE:01", registryID: 3)
        precondition(addressed.addressID == BluetoothProfileReport.addressID("AA:BB:CC:DD:EE:01"))
        let conflicting = BluetoothHIDIdentity.resolve(physical: "AA:BB:CC:DD:EE:01", serial: "AA:BB:CC:DD:EE:02", registryID: 4)
        precondition(conflicting.addressID == nil)
        let assignment = DeviceDiscovery.bluetoothProfileAssignments([
            "some-hid": ["aaaa"], "other-hid": ["aaaa"], "independent": ["bbbb"],
            "internally-conflicting": ["cccc", "dddd"], "another-claim": ["cccc"]
        ])
        precondition(assignment.addressByGroup == ["independent": "bbbb"])
        precondition(assignment.disputedAddresses == ["aaaa", "cccc", "dddd"])
        let unresolved = DeviceDiscovery.systemBluetoothRows([left, right], representedByHID: [],
                                                              disputedAddresses: assignment.disputedAddresses)
        precondition(unresolved.map(\.id) == ["bt-system-bbbb"] && unresolved.first?.reading == 75)
        var diagnostics = DiscoveryDiagnostics(options: DiscoveryOptions())
        diagnostics.disputedBluetoothProfiles = assignment.disputedAddresses.count
        let diagnostic = diagnostics.text(revision: "test")
        precondition(diagnostic.contains("bluetooth-address-conflicts=3") && !diagnostic.contains("aaaa"))
        precondition(DiscoveryDiagnostics.Outcome(sample: unavailable) == .unavailable)
        print("PASS discovery preserves distinct Bluetooth devices and physical USB system readings")
    }

    private static func knownRefreshWithoutDiscovery() {
        let options = DiscoveryOptions(mode: .compatible, includeUnknown: true, activeProbe: true)
        let empty = DeviceDiscovery.inspect(options: options, rememberIdentityConflicts: false, known: .init()) {
            preconditionFailure("An empty refresh attempted compatibility detection")
        }
        precondition(empty.devices.isEmpty && empty.diagnostics.entries.isEmpty && !empty.scanFailed)
        var missing = DeviceDiscovery.Targets()
        missing.usb[UInt64.max] = .init(interfaces: [UInt64.max - 1], route: "aula-hfd-status32", rows: ["lost-usb"])
        let detached = DeviceDiscovery.inspect(options: options, rememberIdentityConflicts: false, known: missing) {
            preconditionFailure("A detached endpoint must not trigger discovery")
        }
        precondition(detached.devices.isEmpty && detached.targets.rowIDs == ["lost-usb"] && !detached.scanFailed)
        print("PASS scoped USB refresh skips all new endpoints for empty or detached inventory")
    }
}
