import Foundation

enum StandardHIDBatteryReplay {
    static func run() {
        typealias Battery = StandardHIDBattery
        typealias Field = Battery.Field
        let direct = Field(usage: .relativeCharge, minimum: 0, maximum: 255, unit: 0, exponent: 0, bits: 8)
        let strength = Field(usage: .strength, minimum: 0, maximum: 4, unit: 0, exponent: 0, bits: 8)
        let signed = Field(usage: .strength, minimum: -100, maximum: 100, unit: 0, exponent: 0, bits: 8)
        let charging = Field(usage: .charging, minimum: 0, maximum: 1, unit: 0, exponent: 0, bits: 1)
        let present = Field(usage: .batteryPresent, minimum: 0, maximum: 1, unit: 0, exponent: 0, bits: 1)

        precondition(Battery.Usage(page: 0x06, usage: 0x20) == .strength)
        precondition(Battery.Usage(page: 0x85, usage: 0x64) == .relativeCharge)
        for (page, usage): (UInt32, UInt32) in [(0x84, 0x35), (0x85, 0x65), (0x85, 0x66), (0xFF60, 0x61), (0x07, 0x20)] {
            precondition(Battery.Usage(page: page, usage: usage) == nil)
        }
        precondition(direct.decode(0) == 0 && direct.decode(100) == 100)
        precondition(direct.decode(101) == nil && direct.decode(255) == nil && direct.decode(-1) == nil)
        precondition(strength.decode(3) == 75 && strength.precision == .quantized && strength.decode(5) == nil)
        precondition(signed.decode(0) == 50 && signed.precision == .reportedPercent)
        precondition(!Field(usage: .strength, minimum: 0, maximum: 255, unit: 0x21, exponent: 0, bits: 8).supported)
        precondition(!Field(usage: .strength, minimum: 0, maximum: 256, unit: 0, exponent: 0, bits: 8).supported)
        precondition(!Field(usage: .strength, minimum: 1, maximum: 1, unit: 0, exponent: 0, bits: 8).supported)
        precondition(!Field(usage: .relativeCharge, minimum: 0, maximum: 255, unit: 0, exponent: 0, bits: 8,
                            physicalMinimum: 0, physicalMaximum: 100).supported)

        let empty = Battery.Reading(percent: 0, precision: .reportedPercent, charging: nil)
        precondition(Battery.resolve([(direct, 0)]) == .reading(empty))
        precondition(Battery.resolve([(direct, 0), (present, 0)]) == .unavailable)
        precondition(Battery.resolve([(direct, 70), (present, 0), (present, 1)]) == .ambiguous)
        precondition(Battery.resolve([(direct, nil), (charging, 1)]) == .unavailable)
        precondition(Battery.resolve([(direct, 70), (strength, 3)]) == .ambiguous)
        let coherent = Battery.Reading(percent: 75, precision: .reportedPercent, charging: true)
        precondition(Battery.resolve([(strength, 3), (direct, 75), (charging, 1)]) == .reading(coherent))
        let coarse = Battery.Reading(percent: 75, precision: .quantized, charging: nil)
        precondition(Battery.resolve([(strength, 3), (charging, 0), (charging, 1)]) == .reading(coarse))
        precondition(Battery.read(registryIDs: []) == .notDeclared)

        let valid = Battery.Claim(usage: .strength, scope: 1, canRead: true)
        let wrongUnit = Battery.Claim(usage: .relativeCharge, scope: 2, canRead: false)
        precondition(Battery.chooseScope([[valid], [wrongUnit]]) == .ambiguous)
        precondition(Battery.chooseScope([[valid, wrongUnit]]) == .ambiguous)
        precondition(Battery.chooseScope([[wrongUnit]]) == .unavailable)
        precondition(Battery.chooseScope([[valid, .init(usage: .strength, scope: 1, canRead: false)]]) == .ambiguous)
        precondition(Battery.chooseScope([[valid, .init(usage: .relativeCharge, scope: 1, canRead: false)]]) == .scope(1))
        precondition(Battery.chooseScope([[valid, .init(usage: .relativeCharge, scope: nil, canRead: false)]]) == .ambiguous)

        let system = DeviceDiscovery.hidBattery(properties: [64], charging: true) {
            preconditionFailure("published system attribute should bypass the element path")
        }
        precondition(system.percent == 64 && system.route == "system-battery" && system.charging)
        let conflict = DeviceDiscovery.hidBattery(properties: [12, 95], charging: false) {
            preconditionFailure("disputed system battery should not be masked")
        }
        precondition(conflict.ambiguous && conflict.percent == nil)
        let standard = DeviceDiscovery.hidBattery(properties: [], charging: false) { .reading(coarse) }
        precondition(standard.route == "standard-hid-battery" && standard.percent == 75 && standard.precision == .quantized)
        let denied = DeviceDiscovery.hidBattery(properties: [], charging: false) { .restricted }
        precondition(denied.percent == nil && denied.standard == .restricted)
        let disputedBluetooth = DeviceDiscovery.bluetoothHIDBattery(addressClaims: ["aaaa", "bbbb"]) {
            preconditionFailure("a Bluetooth group with multiple address claims must not read battery values")
        }
        precondition(disputedBluetooth.percent == nil && disputedBluetooth.ambiguous
                     && disputedBluetooth.route == "bluetooth-hid-identity-conflict")
        precondition(DeviceDiscovery.bluetoothHIDBattery(addressClaims: ["aaaa"]) { standard }.percent == 75)
        print("PASS standard HID battery units, precision, charge scope and system fallback")
    }
}
