import Foundation

enum CorsairAudioReplay {
    private typealias Driver = CorsairAudioBattery

    static func run() throws {
        try legacy()
        try hs80RGB()
        try virtuoso()
        try modern()
        print("PASS Corsair VOID / HS70 status, HS80 RGB routed link, and Virtuoso / MAX Bragi read-only queries")
    }

    private static func legacy() throws {
        let void = model(0x0A55)
        let hs70 = model(0x0A4F)
        precondition(void.endpoint == .init(usagePage: 0xFFC5, usage: 1, interfaceNumber: 3))
        precondition(hs70.endpoint == void.endpoint && hs70.name == "Corsair HS70 PRO Wireless")
        precondition(Driver.Query.legacyStatus.bytes == [0xC9, 0x64] && Driver.Query.legacyStatus.reportID == 0xC9)
        precondition(Driver.model(vendor: 0x1B1C, product: 0x0A17) == nil) // wired-only USB
        precondition(Driver.model(vendor: 0x046D, product: 0x0A55) == nil)
        let data: [UInt8] = [0x64, 0x00, 0xCD, 0xB1, 1]
        let read = try Driver.read(model: void) { command, accepts in
            precondition(command == .legacyStatus)
            return try first([[0x66, 0, 0xCD, 0xB1, 1], [0x64, 0, 0xFF, 0xB1, 1], data], accepts: accepts)
        }
        precondition(read == .battery(77, .battery))
        precondition(Driver.legacyReply([0x64, 0, 100, 0xB1, 4]) == .battery(100, .full))
        precondition(Driver.legacyReply([0x64, 0, 87, 0xB1, 5]) == .battery(87, .charging))
        precondition(Driver.legacyReply([0x64, 0, 0, 0xB1, 3]) == .battery(0, .battery))
        precondition(Driver.legacyReply([0x64, 0, 91, 0x34, 0]) == .offline)
        precondition(Driver.legacyReply([0x64, 0, 91, 0x31, 1]) == .offline)
        precondition(Driver.legacyReply([0x64, 0, 91, 0xB1, 6]) == nil)
        precondition(Driver.legacyReply([0x64, 0, 90, 0xB1]) == nil)
    }

    private static func hs80RGB() throws {
        let radio = model(0x0A6B)
        let cable = model(0x0A69)
        let chargeOnly = model(0x0A6A)
        precondition(radio.endpoint == .init(usagePage: 0xFF42, usage: 1, interfaceNumber: 3, inputSize: 64, outputSize: 64))
        precondition(cable.endpoint == radio.endpoint && chargeOnly.endpoint == nil)
        let bitmask = Driver.Query.get(target: 0x08, property: .activeSlots)
        let radioStatus = try Driver.read(model: radio) { query, accepts in
            switch query {
            case bitmask: return try first([reply(0, 0b110)], accepts: accepts)
            case .get(target: 0x09, property: .vendor): return try first([reply(1, 0x1B1C)], accepts: accepts)
            case .get(target: 0x09, property: .product):
                // A different Corsair peripheral occupies slot 1.
                return try first([reply(1, 0x1B5E)], accepts: accepts)
            case .get(target: 0x0A, property: .vendor): return try first([reply(2, 0x1B1C)], accepts: accepts)
            case .get(target: 0x0A, property: .product): return try first([reply(2, 0x0A71)], accepts: accepts)
            case .get(target: 0x0A, property: .battery):
                precondition(query.reportID == 2 && query.bytes == padded([2, 0x0A, 2, 0x0F]))
                return try first([reply(1, 345), reply(2, 873, status: 0x05), reply(2, 873)], accepts: accepts)
            case .get(target: 0x0A, property: .charge): return try first([reply(2, 1)], accepts: accepts)
            default: preconditionFailure("unknown RF write: \(query)")
            }
        }
        precondition(radioStatus == .battery(87, .charging))
        let offline = try Driver.read(model: radio) { query, accepts in
            precondition(query == bitmask)
            return try first([reply(0, 0)], accepts: accepts)
        }
        precondition(offline == .offline)
        var counts = 0
        let cableLevel = try Driver.read(model: cable) { query, accepts in
            counts += 1
            precondition(query == .get(target: 0x08, property: .battery))
            return try first([reply(0, 0)], accepts: accepts)
        }
        precondition(cableLevel == .battery(0, .unknown) && counts == 2)
        let only = Driver.samples(for: device(0x0A6A))?.first
        precondition(only?.percent == nil && only?.charging == true && only?.connection == "USB")
    }

    private static func virtuoso() throws {
        let se = model(0x0A40)
        var sent: [Driver.Query] = []
        let status = try Driver.read(model: se) { query, accepts in
            sent.append(query)
            switch query {
            case .get(target: 0x08, property: .firmware):
                return try first([reply(0, 0x82_09_05)], accepts: accepts)
            case .get(target: 0x08, property: .product):
                return try first([reply(0, 0x0A40)], accepts: accepts)
            case .get(target: 0x09, property: .product):
                return try first([reply(1, 970), reply(1, 0x0A3F)], accepts: accepts)
            case .get(target: 0x09, property: .battery):
                // 97% captured on a real 0A40 receiver in HaloBattery #204.
                return try first([reply(1, 0x0A3F), reply(1, 970)], accepts: accepts)
            case .get(target: 0x09, property: .charge):
                return try first([reply(1, 970), reply(1, 2)], accepts: accepts)
            default: preconditionFailure("unexpected Virtuoso write")
            }
        }
        precondition(status == .battery(97, .battery))
        precondition(sent == [.get(target: 8, property: .firmware), .get(target: 8, property: .product),
                              .get(target: 9, property: .product), .get(target: 9, property: .battery),
                              .get(target: 9, property: .battery), .get(target: 9, property: .charge)])

        // The wired SE speaks to 09 and the wired XT to 08.
        for (pid, target): (Int, UInt8) in [(0x0A3D, 9), (0x0A62, 8)] {
            let cable = model(pid)
            var levels = 0
            let result = try Driver.read(model: cable) { query, accepts in
                precondition(query == .get(target: target, property: .battery))
                levels += 1
                return try first([reply(target - 8, levels == 1 ? 901 : 903)], accepts: accepts)
            }
            precondition(result == .unavailable && levels == 2)
        }
    }

    private static func modern() throws {
        let void = model(0x2A08)
        precondition(void.endpoint == .init(usagePage: 0xFF42, usage: 1, interfaceNumber: 4, inputSize: 64, outputSize: 64))
        for pid in [0x2A08, 0x2A02, 0x0A97] {
            let headset = model(pid)
            precondition(headset.endpoint == void.endpoint)
            let sample = try Driver.read(model: headset) { query, accepts in
                switch query {
                case .get(target: 8, property: .firmware): return try first([reply(0, 0x01_02_03)], accepts: accepts)
                case .get(target: 8, property: .product): return try first([reply(0, pid)], accepts: accepts)
                case .get(target: 9, property: .product):
                    return try first([reply(1, 0x1B5E), reply(1, pid - 1)], accepts: accepts)
                case .get(target: 9, property: .battery):
                    // VOID Wireless v2 captured reply: 2a 03 = 810 tenths.
                    return try first([padded([3, 1, 2, 0, 0x2A, 0x03]), reply(0, 810),
                                      reply(1, 0), reply(1, 1001), reply(1, 810)], accepts: accepts)
                default: preconditionFailure("unexpected MAX-family write")
                }
            }
            precondition(sample == .battery(81, .unknown))
        }
        precondition(Driver.bragiValue(reply(0, 101), target: 9) == nil)
        precondition(Driver.bragiValue([1, 1, 2, 0, 0x2A, 0x03], target: 9) == nil)
        precondition(Driver.bragiValue(reply(1, 810, status: 5), target: 9) == nil)
    }

    private static func model(_ pid: Int) -> Driver.Model { Driver.model(vendor: 0x1B1C, product: pid)! }
    private static func device(_ pid: Int) -> VendorUSBDevice {
        .init(vendor: 0x1B1C, product: pid, hostID: 1, productName: nil, id: "corsair-replay", connection: "USB")
    }

    private static func reply(_ channel: UInt8, _ value: Int, status: UInt8 = 0) -> [UInt8] {
        let bytes = (0...3).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
        return padded([1, channel, 2, status] + bytes)
    }

    private static func padded(_ prefix: [UInt8]) -> [UInt8] {
        prefix + Array(repeating: 0, count: 64 - prefix.count)
    }

    private static func first(_ reports: [[UInt8]], accepts: ([UInt8]) -> Bool) throws -> [UInt8] {
        guard let result = reports.first(where: accepts) else { throw VendorHID.Failure.timeout }
        return result
    }
}
