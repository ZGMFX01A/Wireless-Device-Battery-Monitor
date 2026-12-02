import Foundation

enum HecateJBLReplay {
    private typealias Driver = HecateJBLBattery

    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    static func run() throws {
        try endpointGates()
        try hecateReplay()
        try jblReplay()
        try rowIdentity()
    }

    private static func endpointGates() throws {
        let hecateReceiver = try model(vendor: 0x35BB, product: 0xA00B)
        let hecateCable = try model(vendor: 0x35BB, product: 0xA211)
        let jblBase = try model(vendor: 0x0ECB, product: 0x2127)
        let jblCable = try model(vendor: 0x0ECB, product: 0x2128)
        try expect(hecateReceiver.reports == [.input(0xD0), .output(0xD0)]
                   && hecateCable.reports == [.input(0xE0), .output(0xE0)]
                   && jblBase.reports == [.input(0x86), .feature(0x88)]
                   && jblBase.reports == jblCable.reports,
                   "HID report IDs or directions stopped matching the known endpoint")
        try expect(hecateReceiver.endpoint.matches(usagePage: 0xFF02, usage: 2, interfaceNumber: 3,
                                                   inputSize: 64, outputSize: 64, featureSize: nil)
                   && !hecateReceiver.endpoint.matches(usagePage: 0xFF02, usage: 2, interfaceNumber: 4,
                                                       inputSize: 64, outputSize: 64, featureSize: nil)
                   && !hecateCable.endpoint.matches(usagePage: 0xFF02, usage: 1, interfaceNumber: 3,
                                                    inputSize: 64, outputSize: 64, featureSize: nil),
                   "HECATE accepted a sibling interface or usage")
        try expect(jblBase.endpoint.matches(usagePage: 0xFF12, usage: 1, interfaceNumber: 5,
                                            inputSize: 64, outputSize: nil, featureSize: 64, verifiesReports: true)
                   && !jblBase.endpoint.matches(usagePage: 0xFF12, usage: 1, interfaceNumber: 5,
                                                inputSize: 64, outputSize: nil, featureSize: 64)
                   && !jblBase.endpoint.matches(usagePage: 0xFF12, usage: 1, interfaceNumber: 4,
                                                inputSize: 64, outputSize: nil, featureSize: 64, verifiesReports: true)
                   && !jblCable.endpoint.matches(usagePage: 0xFF13, usage: 1, interfaceNumber: 5,
                                                 inputSize: 64, outputSize: nil, featureSize: 64, verifiesReports: true)
                   && !jblCable.endpoint.matches(usagePage: 0xFF12, usage: 1, interfaceNumber: 5,
                                                 inputSize: 64, outputSize: nil, featureSize: 63, verifiesReports: true),
                   "JBL accepted an unproved collection or wrong descriptor width")
        for product in [0x206B, 0x2088, 0x213B, 0x213E, 0x219A, 0x21A7] {
            try expect(Driver.model(vendor: 0x0ECB, product: product) == nil,
                       "JBL claimed a model outside this exact whitelist")
        }
        try expect(Driver.model(vendor: 0x0ECB, product: 0xA00B) == nil
                   && Driver.model(vendor: 0x35BB, product: 0x2127) == nil, "HID VID filtering changed")
    }

    private static func hecateReplay() throws {
        // Real packets published in PULSE test_devices.py, padded to the descriptor width.
        let wireless = pad([0xD0, 0x35, 0xBB, 0x0A, 0, 1, 0x23, 0, 1, 5, 7, 2, 3, 8])
        let cable = pad([0xE0, 0x35, 0xBB, 7, 0, 1, 0x20, 1, 1, 5, 7])
        let disconnected = pad([0xD0, 0x35, 0xBB, 0x0A, 0, 0, 0, 0, 0, 0, 0, 2, 3, 8])
        for (product, identifier, reply, value) in [
            (0xA00B, UInt8(0xD0), wireless, Driver.Status.level(percent: 35, charging: false)),
            (0xA211, UInt8(0xE0), cable, .level(percent: 32, charging: true)),
            (0xA00B, UInt8(0xD0), disconnected, .offline)
        ] {
            var sent: [Driver.Query] = []
            let reading = try Driver.read(model: model(vendor: 0x35BB, product: product)) { query, accepts in
                sent.append(query)
                try expect(query.type == .output && query.reportID == identifier
                           && query.bytes == pad([identifier, 0x35, 0xBB, 1, 0]),
                           "HECATE emitted something other than its single read-only status report")
                var malformed = reply
                malformed[7] = 2
                try expect(accepts(reply) && !accepts(query.bytes) && !accepts(malformed)
                           && !accepts(Array(reply.dropLast())) && !accepts(identifier == 0xD0 ? cable : wireless),
                           "HECATE accepted a request echo, wrong link, or invalid status")
                return reply
            }
            try expect(sent == [identifier == 0xD0 ? .hecateReceiver : .hecateCable] && reading == value,
                       "HECATE lost a captured state")
        }
        var stale = wireless
        stale[5] = 0
        let offline = try Driver.read(model: model(vendor: 0x35BB, product: 0xA00B)) { _, _ in stale }
        try expect(offline == .offline, "HECATE reported a level despite an offline flag")
        var zero = wireless
        zero[6] = 0
        let zeroReading = try Driver.read(model: model(vendor: 0x35BB, product: 0xA00B)) { _, _ in zero }
        try expect(zeroReading == .level(percent: 0, charging: false), "HECATE discarded true online zero")
    }

    private static func jblReplay() throws {
        let model950 = try model(vendor: 0x0ECB, product: 0x2127)
        var commands: [Driver.Query] = []
        let live = try Driver.read(model: model950) { query, accepts in
            commands.append(query)
            let identifier: UInt8 = query == .jblLink ? 0x35 : 0x0D
            let answer = jblReply(identifier, value: query == .jblLink ? 0x80 : 0xAA)
            try expect(query.type == .feature && query.reportID == 0x88
                       && query.bytes == pad([0x88, 0, 0xDD, 1, 0, 1, 0, 2, 0, identifier, 0]),
                       "JBL query changed from the read-only HIDV3 frame")
            try expect(accepts(answer) && !accepts(query.bytes)
                       && !accepts(jblReply(identifier, value: 0, error: 0x80))
                       && !accepts(jblReply(identifier, value: 0, size: 0))
                       && !accepts(jblReply(identifier, value: 0, size: 50))
                       && !accepts(jblReply(identifier, value: 0, category: 0x03))
                       && !accepts(jblReply(0x14, value: 0))
                       && !accepts(Array(answer.dropLast())),
                       "JBL accepted a malformed, unrelated or error reply")
            return answer
        }
        try expect(commands == [.jblLink, .jblBattery] && live == .level(percent: 42, charging: true),
                   "JBL 950 base did not gate and decode the percentage")
        commands.removeAll()
        let offline = try Driver.read(model: model950) { query, accepts in
            commands.append(query)
            let answer = jblReply(0x35, value: 0)
            try expect(accepts(answer) && !accepts(jblReply(0x35, value: 1)),
                       "JBL link flags changed")
            return answer
        }
        try expect(commands == [.jblLink] && offline == .offline,
                   "JBL 950 base requested a cached battery value without an active link")
        for product in [0x218D, 0x218E, 0x2125, 0x2126, 0x2128] {
            commands.removeAll()
            let deviceModel = try model(vendor: 0x0ECB, product: product)
            let reading = try Driver.read(model: deviceModel) { query, accepts in
                commands.append(query)
                try expect(!accepts(jblReply(0x0D, value: 101))
                           && !accepts(jblReply(0x0D, value: 0xFF)), "JBL accepted an invalid level")
                return jblReply(0x0D, value: 0)
            }
            try expect(commands == [.jblBattery] && reading == .level(percent: 0, charging: false),
                       "JBL issued an extra command or discarded a real 0%")
        }
    }

    private static func rowIdentity() throws {
        let hardware = try model(vendor: 0x0ECB, product: 0x2125)
        let first = VendorUSBDevice(vendor: 0x0ECB, product: 0x2125, hostID: 11, productName: nil,
                                    id: "jbl-receiver-one", connection: "USB")
        let second = VendorUSBDevice(vendor: 0x0ECB, product: 0x2125, hostID: 12, productName: nil,
                                     id: "jbl-receiver-two", connection: "USB")
        let answered = Driver.row(for: first, model: hardware, status: .level(percent: 100, charging: false))
        let silent = Driver.row(for: second, model: hardware, status: nil, failure: "protocol.timeout")
        try expect(answered.id != silent.id && answered.name == "JBL Quantum 650 Wireless"
                   && answered.connectionFamily == .receiver && answered.percentageLabel == "100%"
                   && !answered.charging && silent.percent == nil && silent.detail == "protocol.timeout",
                   "Confirmed JBL state or physical host identity was lost")
    }

    // Synthetic HIDV3 reply from the documented protocol fields.
    private static func jblReply(_ feature: UInt8, value: UInt8, error: UInt8 = 0,
                                 size: UInt8 = 1, category: UInt8 = 1) -> [UInt8] {
        pad([0x86, 0, 0xDD, category, 0, 1, 0, 7, 0, 0, error, feature, 0, size, 0, value])
    }

    private static func pad(_ bytes: [UInt8]) -> [UInt8] {
        bytes + Array(repeating: 0, count: 64 - bytes.count)
    }

    private static func model(vendor: Int, product: Int) throws -> Driver.Model {
        guard let found = Driver.model(vendor: vendor, product: product) else {
            throw Failure(description: "Expected HECATE or JBL hardware identity")
        }
        return found
    }

    private static func expect(_ result: @autoclosure () -> Bool, _ message: String) throws {
        guard result() else { throw Failure(description: message) }
    }
}
