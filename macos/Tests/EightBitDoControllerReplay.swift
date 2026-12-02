import Foundation

enum EightBitDoControllerReplay {
    static func run() {
        testAllowlist()
        testEnhancedReports()
        testUltimate2Report()
        print("PASS 8BitDo passive D-input frame lengths, report IDs, battery bounds and charging semantics")
    }

    private static func testAllowlist() {
        let products: [(Int, EightBitDoControllerBattery.Model)] = [
            (0x6000, .sf30Pro), (0x6100, .sf30Pro), (0x6001, .sn30Pro), (0x6101, .sn30Pro),
            (0x6003, .pro2), (0x6006, .pro2), (0x6009, .pro3), (0x6012, .ultimate2)
        ]
        for (product, model) in products {
            precondition(EightBitDoControllerBattery.model(vendor: 0x2DC8, product: product) == model)
            precondition(EightBitDoControllerBattery.model(vendor: 0x045E, product: product) == nil)
        }
        for excluded in [0x310B, 0x5206, 0x6013, 0x6002] {
            precondition(EightBitDoControllerBattery.model(vendor: 0x2DC8, product: excluded) == nil)
        }
    }

    private static func testEnhancedReports() {
        let layouts: [(EightBitDoControllerBattery.Model, PassiveGamepadHID.Transport, UInt8)] = [
            (.sf30Pro, .usb, 0x04), (.sf30Pro, .bluetooth, 0x01),
            (.sn30Pro, .usb, 0x04), (.sn30Pro, .bluetooth, 0x01),
            (.pro2, .usb, 0x04), (.pro2, .bluetooth, 0x01), (.pro2, .bluetooth, 0x04),
            (.pro3, .usb, 0x04), (.pro3, .bluetooth, 0x04)
        ]
        let states: [(UInt8, Int, Bool)] = [(20, 20, false), (0x80 | 37, 37, true), (0x80 | 100, 100, false)]
        for (model, transport, id) in layouts {
            var report = [UInt8](repeating: 0, count: 32)
            report[0] = id
            for (status, level, charging) in states {
                report[14] = status
                let reading = EightBitDoControllerBattery.Reading(percent: level, charging: charging)
                precondition(EightBitDoControllerBattery.decode(report, model: model, transport: transport) == reading)
            }
            precondition(EightBitDoControllerBattery.decode(Array(report.prefix(15)), model: model,
                                                           transport: transport) == nil)
            precondition(EightBitDoControllerBattery.decode(report + [0], model: model, transport: transport) == nil)
            for invalidStatus: UInt8 in [0, 0x80, 101, 0xFF] {
                report[14] = invalidStatus
                precondition(EightBitDoControllerBattery.decode(report, model: model, transport: transport) == nil)
            }
            report[14] = 48
            report[0] = 0x03
            precondition(EightBitDoControllerBattery.decode(report, model: model, transport: transport) == nil)
            if model == .pro3 {
                report[0] = 0x01
                precondition(EightBitDoControllerBattery.decode(report, model: model, transport: transport) == nil)
            }
        }
    }

    private static func testUltimate2Report() {
        for transport: PassiveGamepadHID.Transport in [.usb, .bluetooth] {
            var report = [UInt8](repeating: 0xEC, count: 34)
            report[0] = 0x01
            let expected = EightBitDoControllerBattery.Reading(percent: 94, charging: nil)
            for status: UInt8 in [94, 0x80 | 94] {
                report[14] = status
                precondition(EightBitDoControllerBattery.decode(report, model: .ultimate2, transport: transport) == expected)
            }
            for length in [12, 32, 33] {
                precondition(EightBitDoControllerBattery.decode(Array(report.prefix(length)), model: .ultimate2,
                                                               transport: transport) == nil)
            }
            report[0] = 0x04
            precondition(EightBitDoControllerBattery.decode(report, model: .ultimate2, transport: transport) == nil)
        }
    }
}
