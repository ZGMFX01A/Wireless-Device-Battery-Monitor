import Foundation

enum LogitechMultiSlotReplay {
    private static let token: UInt8 = 0x0a
    private static let echo: UInt8 = 0xfe

    private enum ReplayFailure: Error { case missingFrame, unexpectedRequest([UInt8]) }

    private struct Exchange {
        let request: [UInt8]
        let replies: [[UInt8]]

        init(_ request: [UInt8], _ reply: [UInt8], before: [[UInt8]] = []) {
            self.request = request
            replies = before + [reply]
        }
    }

    static func run() throws {
        try unifyingMixedSlots()
        try boltPairedAndEmpty()
        try legacyLevelWithoutPercentage()
        try c53fRegression()
        try additionalLightspeed()
        try lightspeedDualSlot()
        try knownSlots()
        try lightspeedVoltage()
        try receiverFallback()
        print("PASS Logitech Unifying, Bolt and LIGHTSPEED HID++ slots and voltage replay")
    }

    private static func unifyingMixedSlots() throws {
        let script = [
            pairing(0x20, error: 8),
            pairing(0x21, bytes: [0x21, 0x14, 0x40, 0x11, 0x04, 0, 1],
                    before: [frame([0x11, 0xff, 0x83, 0xb5, 0x20, 0x21, 0x14, 0x40, 0x11, 4, 0, 1], size: 20)]),
            pairing(0x22, error: 8),
            pairing(0x23, bytes: [0x23, 8, 0x40, 0x82, 4, 0, 2]),
            pairing(0x24, error: 8),
            pairing(0x25, bytes: [0x25, 8, 0x40, 0x66, 4, 0, 8]),
            ping(slot: 2, major: 4),
            feature(2, 0, 0x0a, [0x10, 0x04], [7]),
            feature(2, 7, 0x0a, [], [15, 2]),
            feature(2, 7, 0x1a, [], [73, 4, 1, 1],
                    before: [frame([0x11, 4, 7, 0x1a, 99, 4, 1, 1], size: 20),
                             frame([0x11, 2, 7, 0x1b, 29, 4, 1, 1], size: 20)]),
            feature(2, 0, 0x0a, [0, 5], [3]),
            feature(2, 3, 0x0a, [], [3]),
            feature(2, 3, 0x1a, [0], [0x4b, 0x35, 0x32]),
            ping(slot: 4, error: 9),
            pairing(0x43, bytes: [8] + Array("MX Mouse".utf8)),
            ping(slot: 6, error: 1),
            Exchange([0x10, 6, 0x81, 0x0d, 0, 0, 0], [0x10, 6, 0x81, 0x0d, 28, 0, 0x30]),
            pairing(0x45, bytes: [9] + Array("Trackball".utf8))
        ]
        let rows = try run(0xc52b, script)
        precondition(rows.map(\.reading) == [73, nil, 28])
        precondition(rows.map(\.name) == ["K52", "MX Mouse", "Trackball"])
        precondition(rows.map(\.category) == [.keyboard, .mouse, .mouse])
        precondition(rows.map(\.id) == ["hidpp-046d-c52b-port-2-4011", "hidpp-046d-c52b-port-4-4082",
                                       "hidpp-046d-c52b-port-6-4066"])
        precondition(rows[0].charging && rows[0].precision == .reportedPercent)
        precondition(rows[1].detail.contains("无法访问") && rows[2].precision == .reportedPercent)
    }

    private static func boltPairedAndEmpty() throws {
        let onlyBolt = [
            pairing(0x51, error: 8), pairing(0x52, error: 8),
            pairing(0x53, bytes: [0x12, 0x42, 0xb0, 1, 2, 3, 4]),
            pairing(0x54, error: 8), pairing(0x55, error: 8),
            pairing(0x56, bytes: [0x11, 0x39, 0xb3, 1, 2, 3, 4]),
            ping(slot: 3, error: 9),
            pairing(0x63, extra: 1, bytes: [1, 7] + Array("MX Bolt".utf8)),
            ping(slot: 6, major: 4),
            feature(6, 0, 0x0a, [0x10, 4], [0]),
            feature(6, 0, 0x0a, [0x10, 0], [9]),
            feature(6, 9, 0x0a, [], [61, 50, 0]),
            feature(6, 9, 0x1a, [], [100, 2]),
            feature(6, 0, 0x0a, [0, 5], [0]),
            pairing(0x66, extra: 1, bytes: [1, 2] + Array("K6".utf8))
        ]
        let rows = try run(0xc548, onlyBolt)
        precondition(rows.count == 2 && rows[0].id == "hidpp-046d-c548-port-3-B042")
        precondition(rows[0].name == "MX Bolt" && rows[0].reading == nil && rows[0].connection == "Bolt")
        precondition(rows[1].id == "hidpp-046d-c548-port-6-B339" && rows[1].name == "K6")
        precondition(rows[1].reading == 61 && rows[1].category == .keyboard && rows[1].precision == .reportedPercent)
        let empty = try run(0xc548, (0x51...0x56).map { pairing($0, error: 8) })
        precondition(empty.count == 1 && empty[0].category == .receiver && empty[0].reading == nil)
    }

    private static func legacyLevelWithoutPercentage() throws {
        let script = [
            pairing(0x20, bytes: [0, 0, 0, 0, 0, 0, 0]),
            pairing(0x21, bytes: [0x21, 0x14, 0x40, 0x11, 0x04, 0, 1]),
            pairing(0x22, error: 8), pairing(0x23, error: 8), pairing(0x24, error: 8), pairing(0x25, error: 8),
            ping(slot: 2, error: 1),
            Exchange([0x10, 2, 0x81, 0x0d, 0, 0, 0], [0x10, 2, 0x8f, 0x81, 0x0d, 2, 0]),
            Exchange([0x10, 2, 0x81, 0x07, 0, 0, 0], [0x10, 2, 0x81, 0x07, 5, 0, 0]),
            pairing(0x41, bytes: [4] + Array("K520".utf8))
        ]
        let rows = try run(0xc532, script)
        precondition(rows.count == 1 && rows[0].category == .keyboard && rows[0].reading == nil)
        precondition(rows[0].detail.contains("只报告电量等级"))
    }

    private static func c53fRegression() throws {
        let script = [
            feature(1, 0, 0x1a, [0, 0, echo], [4, 2, echo]),
            feature(1, 0, 0x0a, [0x10, 4], [0]),
            feature(1, 0, 0x0a, [0x10, 0], [5]),
            feature(1, 5, 0x0a, [], [90, 50, 0]),
            feature(1, 5, 0x1a, [], [4, 0]),
            feature(1, 0, 0x0a, [0, 5], [3]),
            feature(1, 3, 0x0a, [], [4]),
            feature(1, 3, 0x1a, [0], Array("G304".utf8))
        ]
        let rows = try run(0xc53f, script)
        precondition(rows.count == 1 && rows[0].id == "hidpp-046d-c53f-port-1")
        precondition(rows[0].name == "G304" && rows[0].reading == 90 && rows[0].precision == .quantized)
        precondition(rows[0].connection == "LIGHTSPEED" && rows[0].percentageLabel == "≈90%")
    }

    private static func additionalLightspeed() throws {
        let receivers: [(Int, String, UInt8, DeviceCategory)] = [
            (0xc539, "G703", 3, .mouse), (0xc53a, "G502 LIGHTSPEED", 3, .mouse),
            (0xc53d, "G613", 0, .keyboard), (0xc541, "G915", 0, .keyboard),
            (0xc547, "G502 X LS", 3, .mouse)
        ]
        for (pid, name, kind, category) in receivers {
            precondition(LogitechUSB.activeProducts.contains(pid))
            let rows = try run(pid, lightspeedPercentage(1, name: name, kind: kind, percent: 74))
            precondition(rows.count == 1 && rows[0].category == category && rows[0].name == name)
            precondition(rows[0].reading == 74 && rows[0].precision == .reportedPercent)
            precondition(rows[0].id == String(format: "hidpp-046d-%04x-port-1", pid))
        }

        let rows = try run(0xc547, [lightspeedPing(1, error: 9)])
        precondition(rows.count == 1 && rows[0].category == .receiver && rows[0].reading == nil)
    }

    private static func lightspeedDualSlot() throws {
        let slotTwo = pairing(0x21, bytes: [0x21, 7, 8, 0x40, 0x9f, 0x11, 0, 2])
        let first = lightspeedPercentage(1, name: "G915 X LS", kind: 0, percent: 66)
        let second = lightspeedPercentage(2, name: "G502 X LS", kind: 3, percent: 87)
        let rows = try run(0xc545, first + [slotTwo] + second)
        precondition(rows.map(\.reading) == [66, 87] && rows.map(\.category) == [.keyboard, .mouse])
        precondition(rows.map(\.id) == ["hidpp-046d-c545-port-1", "hidpp-046d-c545-port-2"])

        let empty = try run(0xc545, first + [pairing(0x21, error: 8)])
        precondition(empty.count == 1 && empty[0].category == .keyboard)
        let offline = try run(0xc545, [lightspeedPing(1, error: 9), slotTwo, lightspeedPing(2, error: 9),
                                      pairing(0x41, bytes: [9] + Array("G502 X LS".utf8))])
        precondition(offline.count == 1 && offline[0].name == "G502 X LS" && offline[0].reading == nil)
    }

    private static func knownSlots() throws {
        let unifying = LogitechUSB.Known(rows: ["hidpp-046d-c52b-port-4-4082"])
        let selected = try run(0xc52b, [
            pairing(0x23, bytes: [0x23, 8, 0x40, 0x82, 4, 0, 2]),
            ping(slot: 4, error: 9),
            pairing(0x43, bytes: [8] + Array("MX Mouse".utf8))
        ], known: unifying)
        precondition(selected.count == 1 && selected[0].id == unifying.rows.first && selected[0].reading == nil)
        let replacement = try run(0xc52b, [
            pairing(0x23, bytes: [0x23, 8, 0x40, 0x83, 4, 0, 2])
        ], known: unifying)
        precondition(replacement.count == 1 && replacement[0].category == .receiver)

        let second = LogitechUSB.Known(rows: ["hidpp-046d-c545-port-2"], secondaryWirelessPID: 0x409F)
        let valid = pairing(0x21, bytes: [0x21, 7, 0x40, 0x9f, 0x11, 0, 2])
        let changed = pairing(0x21, bytes: [0x21, 7, 0x40, 0x9e, 0x11, 0, 2])
        let live = try run(0xc545, [valid] + lightspeedPercentage(2, name: "G502 X LS", kind: 3, percent: 87), known: second)
        let swapped = try run(0xc545, [changed], known: second)
        precondition(live.map(\.reading) == [87] && swapped.first?.category == .receiver)
        print("PASS known HID++ refresh scopes receiver slots and rejects changed pairing identities")
    }

    private static func lightspeedVoltage() throws {
        let noPercentage = [
            lightspeedPing(1), feature(1, 0, 0x0a, [0x10, 4], [0]), feature(1, 0, 0x0a, [0x10, 0], [0]),
            feature(1, 0, 0x0a, [0, 5], [3]), feature(1, 3, 0x0a, [], [4]),
            feature(1, 3, 0x1a, [0], Array("G915".utf8)), feature(1, 0, 0x0a, [0x10, 1], [5])
        ]
        let type = feature(1, 3, 0x2a, [], [0])
        let rows = try run(0xc541, noPercentage + [feature(1, 5, 0x0a, [], [0x10, 0x02, 0]), type])
        precondition(rows.count == 1 && rows[0].category == .keyboard)
        precondition(rows[0].percentageLabel == "≈92%" && rows[0].precision == .estimated && !rows[0].charging)
        let charging = try run(0xc541, noPercentage + [feature(1, 5, 0x0a, [], [0x0f, 0xe6, 0x90]), type])
        precondition(charging[0].charging && charging[0].precision == .estimated)
        let malformed = try run(0xc541, noPercentage + [feature(1, 5, 0x0a, [], [0, 0, 0]), type])
        precondition(malformed[0].reading == nil && malformed[0].precision == nil)
    }

    private static func receiverFallback() throws {
        let rows = try run(0xc53f, [
            Exchange(frame([0x11, 1, 0, 0x1a, 0, 0, echo], size: 20), [0x10, 1, 0x8f, 0, 0x1a, 9, 0])
        ], location: 0)
        precondition(rows.count == 1 && rows[0].category == .receiver && rows[0].reading == nil)
        for (vendor, product) in [(0x05ac, 0xc52b), (0x05ac, 0xc547), (0x046d, 0xc534), (0x046d, 0xc537),
                                  (0x046d, 0xc543), (0x046d, 0xc54d)] {
            precondition(LogitechUSB.samples(vendor: vendor, product: product, location: 42, address: "port",
                                              echo: echo) { _ in
                preconditionFailure("must not send to this USB identity")
            } == nil)
        }
    }

    private static func run(_ product: Int, _ script: [Exchange], location: Int = 42,
                            known: LogitechUSB.Known? = nil) throws -> [DeviceSample] {
        var sent: [[UInt8]] = []
        var replay = ArraySlice(script)
        var replayFailure: ReplayFailure?
        let rows = LogitechUSB.samples(vendor: 0x046d, product: product, location: location, hostID: 99, address: "port",
                                       echo: echo, known: known) { query in
            let output = query.output(softwareID: token)
            sent.append(output)
            guard let step = replay.popFirst(), output == step.request else {
                replayFailure = .unexpectedRequest(output)
                throw ReplayFailure.unexpectedRequest(output)
            }
            for unrelated in step.replies.dropLast() {
                precondition(query.match(unrelated, softwareID: token) == nil, "ignored response from another slot or request")
            }
            guard let bytes = step.replies.last, let received = query.match(bytes, softwareID: token) else {
                replayFailure = .missingFrame
                throw ReplayFailure.missingFrame
            }
            return try received.get()
        }
        if let replayFailure { throw replayFailure }
        guard replay.isEmpty, sent.count == script.count, let rows else { throw ReplayFailure.missingFrame }
        precondition(rows.allSatisfy { $0.location == location && $0.product == product && $0.hostID == 99 })
        return rows.map(\.device)
    }

    private static func ping(slot: UInt8, major: UInt8? = nil, error: UInt8? = nil) -> Exchange {
        let output: [UInt8] = [0x10, slot, 0, 0x1a, 0, 0, echo]
        let response: [UInt8] = error.map { [0x10, slot, 0x8f, 0, 0x1a, $0, 0] }
            ?? [0x10, slot, 0, 0x1a, major ?? 0, 0, echo]
        return Exchange(output, response)
    }

    private static func lightspeedPing(_ slot: UInt8, error: UInt8? = nil) -> Exchange {
        let output: [UInt8] = [0x10, slot, 0, 0x1a, 0, 0, echo]
        if let error { return Exchange(output, [0x10, slot, 0x8f, 0, 0x1a, error, 0]) }
        return Exchange(output, frame([0x11, slot, 0, 0x1a, 4, 2, echo], size: 20),
                        before: [frame([0x11, slot, 0, 0x1b, 4, 2, echo], size: 20)])
    }

    private static func lightspeedPercentage(_ slot: UInt8, name: String, kind: UInt8, percent: UInt8) -> [Exchange] {
        [lightspeedPing(slot), feature(slot, 0, 0x0a, [0x10, 4], [7]),
         feature(slot, 7, 0x0a, [], [15, 2]), feature(slot, 7, 0x1a, [], [percent, 4, 0, 0]),
         feature(slot, 0, 0x0a, [0, 5], [3]), feature(slot, 3, 0x0a, [], [UInt8(name.utf8.count)]),
         feature(slot, 3, 0x1a, [0], Array(name.utf8)), feature(slot, 3, 0x2a, [], [kind])]
    }

    private static func pairing(_ selector: UInt8, extra: UInt8 = 0, bytes: [UInt8] = [],
                                error: UInt8? = nil, before: [[UInt8]] = []) -> Exchange {
        let output: [UInt8] = [0x10, 0xff, 0x83, 0xb5, selector, extra, 0]
        let response: [UInt8] = error.map { [0x10, 0xff, 0x8f, 0x83, 0xb5, $0, 0] }
            ?? frame([0x11, 0xff, 0x83, 0xb5, selector] + bytes, size: 20)
        return Exchange(output, response, before: before)
    }

    private static func feature(_ slot: UInt8, _ index: UInt8, _ command: UInt8, _ args: [UInt8],
                                 _ payload: [UInt8], before: [[UInt8]] = []) -> Exchange {
        let prefix: [UInt8] = [0x11, slot, index, command]
        return Exchange(frame(prefix + args, size: 20), frame(prefix + payload, size: 20), before: before)
    }

    private static func frame(_ prefix: [UInt8], size: Int) -> [UInt8] {
        prefix + [UInt8](repeating: 0, count: size - prefix.count)
    }
}
