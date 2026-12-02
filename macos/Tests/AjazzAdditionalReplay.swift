import Foundation

enum AjazzAdditionalReplay {
    static func run() throws {
        testScope()
        try testT520()
        testSharedReceiver()
        try testApexDock()
        print("PASS AJAZZ T520 Max, 3151:5031 and AJ159 APEX 8K dock battery report fixtures")
    }

    private static func testScope() {
        typealias Battery = AjazzAdditionalBattery
        precondition(Battery.route(vendor: 0xA8A4, product: 0x2266, name: "AJAZZ Mouse") == .t520Cable)
        precondition(Battery.route(vendor: 0xA8A5, product: 0x2266, name: "AJAZZ 2.4G") == .t520Receiver)
        precondition(Battery.route(vendor: 0x3151, product: 0x5031, name: "2.4G Wireless Mouse") == .sharedReceiver)
        precondition(Battery.route(vendor: 0x3151, product: 0x5007, name: nil) == .apex8K)

        let unsupported: [(Int, Int, String?)] = [
            (0x05AC, 0x024F, "2.4G Wireless Receiver"), (0x05AC, 0x024F, "valkyrie-87"),
            (0xA8A4, 0x2266, "AJAZZ 2.4G"), (0xA8A5, 0x2266, "AJAZZ Mouse"),
            (0xA8A5, 0x2255, "AJAZZ 2.4G"), (0xA8A5, 0x2266, nil),
            (0x3151, 0x5031, "Wireless Keyboard"), (0x3151, 0x5026, "2.4G Wireless Mouse"),
            (0x3151, 0x402C, "AJAZZ AJ159 APEX"), (0x3151, 0x402D, "AJAZZ AJ159 APEX"),
            (0x7768, 0x6426, "AJAZZ NearLink"), (0x7768, 0x6D26, "AJAZZ AJ159 NL"),
            (0x0C45, 0xFDFD, "2.4G Dongle"), (0x0C45, 0xFEFE, "AK820 Pro")
        ]
        for (vendor, product, name) in unsupported {
            let device = VendorUSBDevice(vendor: vendor, product: product, hostID: 0, productName: name,
                                         id: "test", connection: "USB")
            precondition(Battery.samples(for: device) == nil)
        }

        let t520 = Battery.Route.t520Receiver.endpoint
        precondition(t520.matches(usagePage: 0xFF01, usage: 0x10, interfaceNumber: 2,
                                  inputSize: 63, outputSize: 63, featureSize: nil))
        precondition(!t520.matches(usagePage: 0xFF01, usage: 0x10, interfaceNumber: 1,
                                   inputSize: 63, outputSize: 63, featureSize: nil))
        precondition(!t520.matches(usagePage: 0xFF01, usage: 0x10, interfaceNumber: 2,
                                   inputSize: 63, outputSize: 64, featureSize: nil))
        let shared = Battery.Route.sharedReceiver.endpoint
        precondition(shared.matches(usagePage: 0xFFFF, usage: 2, interfaceNumber: 2,
                                     inputSize: nil, outputSize: nil, featureSize: 33))
        precondition(!shared.matches(usagePage: 0xFFFF, usage: 1, interfaceNumber: 2,
                                      inputSize: nil, outputSize: nil, featureSize: 33))
        precondition(!shared.matches(usagePage: 0xFFFF, usage: 2, interfaceNumber: 2,
                                      inputSize: nil, outputSize: nil, featureSize: 65))
    }

    private static func testT520() throws {
        typealias Battery = AjazzAdditionalBattery
        let firmware = padded([0xAA, 0x52, 1, 0, 0x1A, 0, 0, 0, 0x19] + Array("20250830111206-T520-3395".utf8))
        // Owner-captured response payload prefixes at 39% wireless, 51% cable and ambiguous 100% while charging.
        let wireless = padded([0xAA, 0x30, 0xA5, 0x0B, 0x0A, 1, 1, 1, 0x27, 0])
        let wired = padded([0xAA, 0x30, 0xA5, 0x41, 0x0A, 1, 1, 1, 0x33, 1])
        let onCharger = padded([0xAA, 0x30, 0xA5, 0x0B, 0x0A, 1, 1, 1, 0x64, 1])
        let onCable = padded([0xAA, 0x30, 0xA5, 0x72, 0x0A, 1, 1, 1, 0x64, 1])
        var queries: [Battery.T520Query] = []
        var identified = false
        let level = try Battery.exchangeT520(onIdentified: { identified = true }) { query in
            queries.append(query)
            if query == .firmware {
                precondition(query.request == padded([0x55, 0x52, 1, 0, 0x1A]))
                precondition(!identified && query.receives(firmware) && !query.receives(wireless))
                return firmware
            }
            precondition(identified && query.request == padded([0x55, 0x30, 0xA5, 0x0B, 0x2E, 1, 1, 1]))
            precondition(query.receives(wireless) && !query.receives(firmware))
            return wireless
        }
        precondition(identified && queries == [.firmware, .battery])
        precondition(level == .init(percent: 39, charging: false))
        precondition(Battery.t520Level(wired) == .init(percent: 51, charging: true))
        precondition(Battery.t520Level(onCharger) == .init(percent: nil, charging: true))
        precondition(Battery.t520Level(onCable) == .init(percent: nil, charging: true))

        var wrongFirmware = firmware
        wrongFirmware[23] = UInt8(ascii: "A")
        let mismatch = try Battery.exchangeT520(onIdentified: { preconditionFailure("matched a different firmware") }) {
            precondition($0 == .firmware)
            return wrongFirmware
        }
        precondition(mismatch == nil)

        var invalid = wireless
        for (index, value): (Int, UInt8) in [(1, 0xFA), (2, 0xA4), (4, 0), (7, 0), (8, 0), (8, 101), (9, 2)] {
            invalid[index] = value
            precondition(Battery.t520Level(invalid) == nil)
            invalid[index] = wireless[index]
        }
        precondition(Battery.t520Level(Array(wireless.dropLast())) == nil)
        precondition(Battery.t520Level([0] + wireless) == nil)
    }

    private static func testSharedReceiver() {
        typealias Battery = AjazzAdditionalBattery
        precondition(Battery.sharedRequest == [0xF7] + Array(repeating: 0, count: 31))
        // #615 reporter diagnostics, with the unrelated trailing padding omitted by the trace.
        let capture: [UInt8] = [0x05, 0, 0, 0x5A, 1, 0, 1, 2, 1, 9, 0, 0]
        precondition(Battery.sharedLevel(capture) == 90)
        precondition(Battery.sharedLevel(capture + Array(repeating: 0, count: 21)) == 90)
        precondition(Battery.sharedLevel(capture + Array(repeating: 0, count: 22)) == nil)
        precondition(Battery.sharedLevel(Array(capture.prefix(4))) == nil)
        var invalid = capture
        for (index, value): (Int, UInt8) in [(0, 0xF7), (1, 0xAD), (2, 4), (3, 0), (3, 101)] {
            invalid[index] = value
            precondition(Battery.sharedLevel(invalid) == nil)
            invalid[index] = capture[index]
        }
    }

    private static func testApexDock() throws {
        typealias Battery = AjazzAdditionalBattery
        func matches(page: Int = 0xFFFF, usage: Int = 2, interface: Int = 2, size: Int) -> Bool {
            Battery.apexEndpoints.contains {
                $0.matches(usagePage: page, usage: usage, interfaceNumber: interface,
                           inputSize: nil, outputSize: nil, featureSize: size)
            }
        }
        precondition(matches(size: 64) && matches(size: 65))
        precondition(!matches(interface: 1, size: 64) && !matches(usage: 1, size: 64) && !matches(size: 33))
        // Published reconnect trace and live 100% reading of the 3151:5007 basetta.
        let stable: [UInt8] = [5, 0, 0, 0x64, 1, 1, 1, 2]
        let transient: [UInt8] = [5, 0xAD, 4, 1, 0, 0, 0, 0]
        let notReady: [UInt8] = [5, 0, 0, 0, 1, 1, 1, 2]
        var unconfirmed = stable
        unconfirmed.replaceSubrange(4..<8, with: [0, 0, 0, 0])
        var outOfRange = stable
        outOfRange[3] = 101
        func replay(_ report: [UInt8]) throws -> Int? {
            var requests = 0
            let result = try Battery.readApexStatus(send: { query in
                precondition(query == [0xF7] + Array(repeating: 0, count: 63))
                requests += 1
            }, receive: { id, size in
                precondition(requests == 1 && id == 5 && size == 65)
                return report
            })
            precondition(requests == 1)
            return result
        }
        let valid = try replay(stable)
        precondition(valid == 100)
        for candidate in [transient, notReady, unconfirmed, outOfRange, Array(stable.dropLast()), [0] + stable] {
            let result = try replay(candidate)
            precondition(result == nil)
        }
    }

    private static func padded(_ prefix: [UInt8]) -> [UInt8] {
        prefix + Array(repeating: 0, count: 63 - prefix.count)
    }
}
