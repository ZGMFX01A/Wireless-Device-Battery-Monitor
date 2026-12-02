import Foundation

enum PlayStationReplay {
    static func run() {
        testAllowlist()
        testUSB()
        testBluetooth()
        testUSBAdapter()
        print("PASS Sony PlayStation USB/Bluetooth HID fixtures, CRC, quantized levels and USB adapter link state")
    }

    private static func testAllowlist() {
        let expected: [(Int, PlayStationBattery.Model)] = [
            (0x05C4, .dualShock4), (0x09CC, .dualShock4), (0x0BA0, .dualShock4Adapter),
            (0x0CE6, .dualSense), (0x0DF2, .dualSenseEdge)
        ]
        for (product, model) in expected {
            precondition(PlayStationBattery.model(vendor: 0x054C, product: product) == model)
            precondition(PlayStationBattery.model(vendor: 0x0001, product: product) == nil)
        }
        for product in [0x0268, 0x0E5F] {
            precondition(PlayStationBattery.model(vendor: 0x054C, product: product) == nil)
        }
        let usb = PassiveGamepadHID.Transport.usb
        let bluetooth = PassiveGamepadHID.Transport.bluetooth
        precondition(usb.accepts("USB", controllerCollection: true, inputSize: 64, reportLength: 64))
        precondition(!usb.accepts("USB", controllerCollection: false, inputSize: 64, reportLength: 64))
        precondition(!usb.accepts("USB", controllerCollection: true, inputSize: 63, reportLength: 64))
        precondition(!bluetooth.accepts("USB", controllerCollection: true, inputSize: 78, reportLength: 78))
        precondition(!bluetooth.accepts("Bluetooth", controllerCollection: true, inputSize: 10, reportLength: 78))
        precondition(bluetooth.accepts("Bluetooth", controllerCollection: true, inputSize: 78, reportLength: 78))
        precondition(!bluetooth.accepts("Bluetooth", controllerCollection: true, inputSize: 4097, reportLength: 78))
    }

    private static func testUSB() {
        typealias Status = (byte: UInt8, percent: Int?, charging: Bool)
        let dualShock: [Status] = [
            (0x00, 5, false), (0x07, 75, false), (0x0A, 100, false), (0x0B, nil, false),
            (0x13, 35, true), (0x1A, 100, true), (0x1B, 100, false),
            (0x1D, nil, false), (0x1E, nil, false), (0x1F, nil, false)
        ]
        let dualSense: [Status] = [
            (0x00, 5, false), (0x09, 95, false), (0x0A, 100, false),
            (0x15, 55, true), (0x1A, 100, true), (0x2A, 100, false),
            (0x0B, nil, false), (0x1B, nil, false), (0xA1, nil, false),
            (0xB1, nil, false), (0xF1, nil, false), (0x31, nil, false)
        ]
        for model: PlayStationBattery.Model in [.dualShock4, .dualSense, .dualSenseEdge] {
            var report = [UInt8](repeating: 0xEE, count: 64)
            report[0] = 0x01
            let statusOffset = model == .dualShock4 ? 30 : 53
            for status in model == .dualShock4 ? dualShock : dualSense {
                report[statusOffset] = status.byte
                let expected = PlayStationBattery.Reading(percent: status.percent, charging: status.charging)
                precondition(PlayStationBattery.decode(report, model: model, transport: .usb) == expected)
            }
            precondition(PlayStationBattery.decode(Array(report.dropLast()), model: model, transport: .usb) == nil)
            precondition(PlayStationBattery.decode(report + [0], model: model, transport: .usb) == nil)
            precondition(PlayStationBattery.decode(report, model: model, transport: .bluetooth) == nil)
            report[0] = 0x11
            precondition(PlayStationBattery.decode(report, model: model, transport: .usb) == nil)
        }
    }

    private static func testBluetooth() {
        typealias Fixture = (model: PlayStationBattery.Model, id: UInt8, batteryOffset: Int, status: UInt8,
                             crc: [UInt8], level: Int, charging: Bool)
        // Synthetic wire frames. CRC bytes were generated independently using Python zlib on A1 + payload.
        let fixtures: [Fixture] = [
            (.dualSense, 0x31, 54, 0x13, [0xBF, 0x62, 0xB3, 0xA0], 35, true),
            (.dualSenseEdge, 0x31, 54, 0x2A, [0x65, 0x74, 0x35, 0xA2], 100, false),
            (.dualShock4, 0x11, 32, 0x09, [0x12, 0xA3, 0xAA, 0x5E], 95, false)
        ]
        for fixture in fixtures {
            var payload = (0..<74).map { UInt8(truncatingIfNeeded: $0 * 3 + 11) }
            payload[0] = fixture.id
            payload[fixture.batteryOffset] = fixture.status
            let report = payload + fixture.crc
            let expected = PlayStationBattery.Reading(percent: fixture.level, charging: fixture.charging)
            precondition(PlayStationBattery.decode(report, model: fixture.model, transport: .bluetooth) == expected)
            precondition(PlayStationBattery.decode(report, model: .dualShock4Adapter, transport: .bluetooth) == nil)
            precondition(PlayStationBattery.decode(report, model: fixture.model, transport: .usb) == nil)
            precondition(PlayStationBattery.decode(Array(report.dropLast()), model: fixture.model,
                                                   transport: .bluetooth) == nil)
            let otherModel: PlayStationBattery.Model = fixture.model == .dualShock4 ? .dualSense : .dualShock4
            precondition(PlayStationBattery.decode(report, model: otherModel, transport: .bluetooth) == nil)

            var corrupt = report
            corrupt[fixture.batteryOffset] ^= 1
            precondition(PlayStationBattery.decode(corrupt, model: fixture.model, transport: .bluetooth) == nil)
            corrupt = report
            corrupt[77] ^= 1
            precondition(PlayStationBattery.decode(corrupt, model: fixture.model, transport: .bluetooth) == nil)
            let basicReport: [UInt8] = [0x01, 0x7D, 0x7E, 0x83, 0x82, 0x08, 0, 0, 0, 0]
            precondition(PlayStationBattery.decode(basicReport, model: fixture.model, transport: .bluetooth) == nil)
        }
    }

    private static func testUSBAdapter() {
        var report = [UInt8](repeating: 0, count: 64)
        report[0] = 0x01
        report[31] = 0x04
        let unlinked = PlayStationBattery.Reading(percent: nil, charging: false, linked: false)
        precondition(PlayStationBattery.decode(report, model: .dualShock4Adapter, transport: .usb) == unlinked)

        report[30] = 0x1A
        precondition(PlayStationBattery.decode(report, model: .dualShock4Adapter, transport: .usb) == unlinked)
        let charged = PlayStationBattery.Reading(percent: 100, charging: true)
        precondition(PlayStationBattery.decode(report, model: .dualShock4, transport: .usb) == charged)
        report[31] = 0x01
        precondition(PlayStationBattery.decode(report, model: .dualShock4Adapter, transport: .usb) == charged)
    }
}
