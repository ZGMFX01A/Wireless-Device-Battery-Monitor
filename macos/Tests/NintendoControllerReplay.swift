import Foundation

enum NintendoControllerReplay {
    static func run() {
        let vendor = 0x057E
        let pro = 0x2009
        precondition(NintendoControllerBattery.model(vendor: vendor, product: pro, transport: .usb) == .switchPro)
        precondition(NintendoControllerBattery.model(vendor: vendor, product: pro, transport: .bluetooth) == .switchPro)
        precondition(NintendoControllerBattery.model(vendor: vendor, product: 0x2006, transport: .bluetooth) == .joyConL)
        precondition(NintendoControllerBattery.model(vendor: vendor, product: 0x2007, transport: .bluetooth) == .joyConR)
        precondition(NintendoControllerBattery.model(vendor: vendor, product: 0x2006, transport: .usb) == nil)
        precondition(NintendoControllerBattery.model(vendor: vendor, product: 0x2007, transport: .usb) == nil)
        precondition(NintendoControllerBattery.model(vendor: vendor, product: 0x200E, transport: .usb) == nil)
        precondition(NintendoControllerBattery.model(vendor: 0x2DC8, product: pro, transport: .bluetooth) == nil)
        testReports(transport: .usb, size: 64)
        testReports(transport: .bluetooth, size: 49)
        print("PASS Nintendo Switch Pro and Joy-Con passive full HID reports and battery bins")
    }

    private static func testReports(transport: PassiveGamepadHID.Transport, size: Int) {
        var report = [UInt8](repeating: 0xAB, count: size)
        report[0] = 0x30
        // Synthetic standard reports model the captured HID layouts without pressing buttons.
        let cases: [(UInt8, Int?, Bool)] = [
            (0x00, 0, false), (0x20, 25, false), (0x40, 50, false), (0x60, 75, false),
            (0x80, 100, false), (0x11, 0, true), (0x31, 25, true), (0x50, 50, true),
            (0x71, 75, true), (0x81, 100, false), (0x6E, 75, false), (0xA0, nil, false),
            (0xD0, nil, false), (0xFF, nil, false)
        ]
        for (status, percent, charging) in cases {
            report[2] = status
            let expected = NintendoControllerBattery.Reading(percent: percent, charging: charging)
            precondition(NintendoControllerBattery.decode(report, transport: transport) == expected)
        }
        precondition(NintendoControllerBattery.decode(Array(report.dropLast()), transport: transport) == nil)
        precondition(NintendoControllerBattery.decode(report + [0], transport: transport) == nil)
        precondition(NintendoControllerBattery.decode(report, transport: transport == .usb ? .bluetooth : .usb) == nil)
        for inactiveID: UInt8 in [0x21, 0x31, 0x3F, 0x81] {
            report[0] = inactiveID
            precondition(NintendoControllerBattery.decode(report, transport: transport) == nil)
        }
        precondition(NintendoControllerBattery.decode([0x3F] + Array(repeating: 0, count: 11),
                                                         transport: transport) == nil)
    }
}
