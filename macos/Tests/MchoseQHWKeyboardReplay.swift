import Foundation

enum MchoseQHWKeyboardReplay {
    static func run() {
        typealias QHW = MchoseQHWKeyboardBattery
        func matches(_ vendor: Int, _ product: Int, _ name: String?) -> Bool {
            QHW.matches(.init(vendor: vendor, product: product, hostID: 1, productName: name,
                              id: "test", connection: "USB"))
        }
        precondition(matches(0x3837, 0x1015, "MCHOSE G87 V3 2.4G"))
        precondition(!matches(0x3837, 0x1015, "MCHOSE K87 V3 2.4G"))
        precondition(!matches(0x3837, 0x1015, "MCHOSE G98 V3 2.4G"))
        precondition(!matches(0x3837, 0x1014, "MCHOSE G87 V3 2.4G"))
        precondition(!matches(0x3837, 0x1015, nil))
        let endpoint = QHW.endpoint
        precondition(endpoint.matches(usagePage: 0xFF80, usage: 1, interfaceNumber: 2, inputSize: 64, outputSize: 64, featureSize: 0))
        precondition(!endpoint.matches(usagePage: 0xFF81, usage: 1, interfaceNumber: 2, inputSize: 64, outputSize: 64, featureSize: 0))
        precondition(!endpoint.matches(usagePage: 0xFF80, usage: 1, interfaceNumber: 1, inputSize: 64, outputSize: 64, featureSize: 0))

        precondition(QHW.request(sequence: 0) == padded([0x4D, 1, 3, 0, 4, 9, 0, 0, 0x0E]))
        precondition(QHW.request(sequence: 0xFF) == padded([0x4D, 1, 3, 0, 4, 9, 0, 0xFF, 0xF1]))
        // Synthetic replies using the layout documented by the MCHOSE CZ SDK.
        func reply(_ state: UInt8, _ percent: UInt8) -> [UInt8] {
            padded([0x4D, 1, 3, 2, 4, 9, 0, 0x21, state, percent])
        }
        precondition(QHW.decode(reply(0, 0), sequence: 0x21) == .init(percent: 0, chargeState: .onBattery))
        precondition(QHW.decode(reply(1, 57), sequence: 0x21) == .init(percent: 57, chargeState: .charging))
        precondition(QHW.decode(reply(2, 100), sequence: 0x21) == .init(percent: 100, chargeState: .full))
        precondition(QHW.decode(reply(3, 57), sequence: 0x21) == nil)
        precondition(QHW.decode(reply(1, 101), sequence: 0x21) == nil)
        precondition(QHW.decode(reply(1, 57), sequence: 0x22) == nil)
        precondition(QHW.decode(QHW.request(sequence: 0x21), sequence: 0x21) == nil)
        precondition(QHW.decode(Array(reply(1, 57).dropLast()), sequence: 0x21) == nil)
        var otherCommand = reply(1, 57)
        otherCommand[4] = 0
        precondition(QHW.decode(otherCommand, sequence: 0x21) == nil)
        print("PASS MCHOSE G87 V3 exact receiver, QHW battery GET and synthetic replies")
    }

    private static func padded(_ prefix: [UInt8]) -> [UInt8] {
        prefix + Array(repeating: 0, count: 64 - prefix.count)
    }
}
