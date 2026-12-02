import Foundation

enum LogitechAudioReplay {
    private typealias ProtocolDriver = LogitechAudioBattery

    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    static func run() throws {
        try endpointGates()
        try commandReplay()
        try invalidReceipts()
        try rowPrecision()
        try centurionEndpoints()
        try centurionReplays()
        try centurionRejections()
    }

    private static func endpointGates() throws {
        guard let endpoint = ProtocolDriver.Route.holtek.endpoint else {
            throw Failure(description: "No G435 Holtek endpoint")
        }
        try expect(ProtocolDriver.route(vendor: 0x046D, product: 0x0ADF) == .holtek
                   && ProtocolDriver.route(vendor: 0x046D, product: 0x0ACB) == .realtek
                   && ProtocolDriver.route(vendor: 0x4C4A, product: 0x4155) == nil
                   && ProtocolDriver.route(vendor: 0x4C4A, product: 0x0ADF) == nil,
                   "G435 route lost its exact USB identity")
        try expect(endpoint.matches(usagePage: 0xFF00, usage: 1, interfaceNumber: 3,
                                    inputSize: 64, outputSize: 64, featureSize: nil)
                   && !endpoint.matches(usagePage: 0xFF00, usage: 2, interfaceNumber: 3,
                                        inputSize: 64, outputSize: 64, featureSize: nil)
                   && !endpoint.matches(usagePage: 0x000C, usage: 1, interfaceNumber: 3,
                                        inputSize: 64, outputSize: 64, featureSize: nil)
                   && !endpoint.matches(usagePage: 0xFF00, usage: 1, interfaceNumber: 3,
                                        inputSize: 65, outputSize: 65, featureSize: nil),
                   "G435 endpoint accepted a different collection or the Windows HID ID placeholder")
        let realtek = ProtocolDriver.samples(for: device(product: 0x0ACB, id: "realtek"))
        try expect(ProtocolDriver.Route.realtek.endpoint == nil
                   && realtek?.count == 1 && realtek?.first?.id == "realtek"
                   && realtek?.first?.percent == nil && realtek?.first?.detail == "protocol.g435Bridge",
                   "G435 Realtek must identify without opening a battery endpoint")
    }

    private static func commandReplay() throws {
        // Framing from the public Holtek protocol. CRCs independently checked with binascii.crc_hqx.
        let expected: [[UInt8]] = [
            [0x80, 0x06, 0xE8, 0x0C, 0x50, 0x41, 0x0E, 0x14, 1, 0xE6],
            [0x80, 0x06, 0xB3, 0x4D, 0x50, 0x41, 0x0E, 0x15, 1, 0xE0],
            [0x80, 0x07, 0x47, 0xE3, 0x50, 0x41, 0x06, 0x16, 1, 0, 0x31]
        ]
        var commands: [ProtocolDriver.Query] = []
        let voltage = ProtocolDriver.poll(firstSequence: 20) { query, sequence in
            let report = query.report(sequence: sequence)
            let index = commands.count
            commands.append(query)
            try expect(index < expected.count && report == pad(expected[index]), "Unexpected G435 output frame")
            switch query {
            case .link: return input([[0x20, 0xE9, 0], [0xE6, 0x08]])
            case .mode: return input([[0xE0, 1]])
            case .battery: return input([[0x06, 0x96, 0, 0xAC, 0x0F, 0, 0]])
            }
        }
        try expect(commands == [.link, .mode, .battery] && voltage == .voltage(4012),
                   "G435 did not read the identified link in its existing remote mode")
        for (link, mode, reason, requests) in [
            (0, 1, "protocol.receiverUnlinked", [ProtocolDriver.Query.link]),
            (8, 0, "protocol.g435LocalRoute", [.link, .mode]),
            (8, 0xFF, "protocol.noReading", [.link, .mode])
        ] {
            commands.removeAll()
            let unavailable = ProtocolDriver.poll(firstSequence: 20) { query, _ in
                commands.append(query)
                return query == .link ? input([[0xE6, UInt8(link)]]) : input([[0xE0, UInt8(mode)]])
            }
            try expect(commands == requests && unavailable == .unavailable(reason),
                       "G435 queried an unlinked, local or unknown receiver mode")
        }
        let timeout = ProtocolDriver.poll(firstSequence: 20) { _, _ in throw VendorHID.Failure.timeout }
        try expect(timeout == .unavailable("protocol.timeout"), "G435 timeout did not leave an explicit no-reading state")
    }

    private static func invalidReceipts() throws {
        let query = ProtocolDriver.Query.battery
        let good: [UInt8] = [0x06, 0x96, 0, 0xAC, 0x0F, 0, 0]
        let valid = input([good])
        try expect(query.read(valid, sequence: 22) == 4012, "G435 voltage byte order changed")
        var missingPI = valid
        missingPI[1] = 0
        var clippedLength = valid
        clippedLength[0] -= 1
        var oversizedEvent = valid
        oversizedEvent[0] = 64
        var oversizedPayload = valid
        oversizedPayload[10] = 1

        let rejected = [
            Array(valid.dropLast()), [0] + valid, missingPI, clippedLength, oversizedEvent, oversizedPayload,
            input([[0x06, 0x95, 0, 0xAC, 0x0F]]), input([[0x06, 0x16, 0, 0xAC, 0x0F]]),
            input([[0x06, 0x96, 1, 0xAC, 0x0F]]), input([[0x06, 0x96, 0, 0xAC]]),
            input([[0x06, 0x96, 0, 102, 0]]), input([[0x06, 0x96, 0, 0xFF, 0xFF]]),
            input([good, [0x06, 0x96, 0, 0xA0, 0x0F]])
        ]
        for report in rejected {
            try expect(query.read(report, sequence: 22) == nil,
                       "G435 accepted malformed, stale, conflicting or implausible telemetry")
        }
    }

    private static func rowPrecision() throws {
        let first = ProtocolDriver.row(for: device(product: 0x0ADF, id: "receiver-one"), result: .voltage(4012))
        let second = ProtocolDriver.row(for: device(product: 0x0ADF, id: "receiver-two"),
                                        result: .unavailable("protocol.noReading"))
        try expect(first.id != second.id && first.percent == 81 && first.percentageLabel == "≈81%"
                   && first.precision == .estimated && first.detail == "protocol.estimatedVoltage"
                   && !first.charging && second.percent == nil,
                   "G435 estimate or physical identity was lost")
    }

    private static func centurionEndpoints() throws {
        let endpoints: [(product: Int, interface: Int, framing: ProtocolDriver.CenturionFraming, receiver: Bool)] = [
            (0x0AF7, 3, .report51, true), (0x0B18, 3, .addressed50, true),
            (0x0B45, 3, .addressed50, true), (0x0B35, 5, .addressed50, true),
            (0x0B2E, 3, .addressed50, false)
        ]
        for (product, interface, framing, isReceiver) in endpoints {
            let model = try centurionModel(product)
            let endpoint = model.endpoint
            try expect(model.framing == framing && model.receiver == isReceiver, "Wrong Centurion model framing")
            try expect(endpoint.matches(usagePage: 0xFFA0, usage: 1, interfaceNumber: interface,
                                        inputSize: 64, outputSize: 64, featureSize: nil), "Proven FFA0 endpoint missing")
            try expect(!endpoint.matches(usagePage: 0xFFA0, usage: 1, interfaceNumber: interface + 1,
                                         inputSize: 64, outputSize: 64, featureSize: nil), "Wrong FFA0 interface accepted")
            try expect(!endpoint.matches(usagePage: 0xFFA0, usage: 1, interfaceNumber: interface,
                                         inputSize: 63, outputSize: 64, featureSize: nil), "Wrong FFA0 report size accepted")
        }
        let g735 = try centurionModel(0x0AD8)
        try expect(g735.framing == .f2 && g735.endpoint.interfaceNumber == nil
                   && g735.endpoint.matches(usagePage: 0xFF03, usage: 1, interfaceNumber: 0,
                                            inputSize: 271, outputSize: 271, featureSize: nil), "G735 endpoint missing")
        try expect(!g735.endpoint.matches(usagePage: 0xFFA0, usage: 1, interfaceNumber: 0,
                                         inputSize: 271, outputSize: 271, featureSize: nil), "G735 matched FFA0")
        try expect(!g735.endpoint.matches(usagePage: 0xFF03, usage: 1, interfaceNumber: 0,
                                         inputSize: 270, outputSize: 271, featureSize: nil), "G735 length was truncated")
        for product in [0x0A66, 0x0AC4, 0x0AB5, 0x0B0B, 0x0B1C, 0x0B21] {
            try expect(ProtocolDriver.route(vendor: 0x046D, product: product) == nil,
                       "A different Logitech battery protocol received a Centurion route")
        }
        try expect(ProtocolDriver.route(vendor: 0x3837, product: 0x0AD8) == nil, "Report accepted a foreign vendor")
    }

    private static func centurionReplays() throws {
        // Independently wrap the public battery payloads. PRO X 2: the owner's 89% read.
        // G522/PRO X 3: HeadsetControl's captured traffic. A20 X: issue 641 wired / wireless captures.
        typealias Framing = ProtocolDriver.CenturionFraming
        let wireless: [(Int, Framing, UInt8, [UInt8])] = [
            (0x0AF7, .report51, 4, [0x59, 0x59, 0]), (0x0B18, .addressed50, 2, [0x2F, 0x32, 0]),
            (0x0B45, .addressed50, 5, [0x4E, 0x50, 0]), (0x0B35, .addressed50, 6, [0x4E, 0x50, 0])
        ]
        for (product, framing, featureIndex, battery) in wireless {
            let model = try centurionModel(product)
            let replies = [wire(framing, [0, 1, 3, 0, 1]),
                           wire(framing, [3, 0x10, 0, 6, 0, 0, 1, featureIndex, 0, 3]),
                           wire(framing, [3, 0x10, 0, 6, 0, featureIndex, 1] + battery)]
            let expected = [wire(framing, [0, 1, 0, 3]),
                            wire(framing, [3, 0x11, 0, 5, 0, 0, 1, 1, 4]),
                            wire(framing, [3, 0x11, 0, 3, 0, featureIndex, 1])]
            var queries: [ProtocolDriver.CenturionGET] = []
            let result = ProtocolDriver.pollCenturion(model, softwareID: 1) { request in
                let index = queries.count
                queries.append(request.query)
                try expect(index < expected.count && request.report == expected[index], "Centurion sent an unexpected report")
                return replies[index]
            }
            try expect(queries == [.bridgeIndex, .batteryIndex(bridge: 3), .status(index: featureIndex, bridge: 3)]
                       && result == .level(Int(battery[0]), state: battery[2]), "Captured Centurion battery read failed")
        }

        let cable = try centurionModel(0x0B2E)
        var written: [[UInt8]] = []
        let result = ProtocolDriver.pollCenturion(cable, softwareID: 1) { request in
            written.append(request.report)
            return wire(.addressed50, written.count == 1 ? [0, 1, 6, 0, 3] : [6, 1, 0x46, 0x46, 2])
        }
        try expect(written == [wire(.addressed50, [0, 1, 1, 4]), wire(.addressed50, [6, 1])]
                   && result == .level(70, state: 2), "Wired A20 X tried the receiver bridge or lost charging")
        let cableRow = ProtocolDriver.centurionRow(for: device(product: 0x0B2E, id: "cable"), model: cable, result: result)
        try expect(cableRow.percent == 70 && cableRow.precision == .reportedPercent && cableRow.charging
                   && cableRow.detail == "protocol.charging" && !cableRow.connection.hasPrefix("2.4 GHz"),
                   "A20 X wired model published the wrong connection or battery properties")

        // G735 owner capture, device reports 41% while G HUB displayed 40%.
        let g735 = try centurionModel(0x0AD8)
        written.removeAll()
        let f2 = ProtocolDriver.pollCenturion(g735, softwareID: 0x0B) { request in
            written.append(request.report)
            return wire(.f2, written.count == 1 ? [0, 0x0B, 2, 0, 3] : [2, 0x0B, 0x29, 0x28, 0])
        }
        let header: [UInt8] = [0xF2, 1, 5, 0x1E, 0xFA, 0x82, 0x40, 0xCE, 0, 0, 0, 0x20, 0, 0, 0, 0]
        try expect(written == [pad(header + [0, 0x0B, 1, 4], size: 271), pad(header + [2, 0x0B], size: 271)]
                   && f2 == .level(41, state: 0), "G735 F2 request or owner-captured reply failed")
    }

    private static func centurionRejections() throws {
        let model = try centurionModel(0x0B18)
        let request = ProtocolDriver.CenturionExchange(query: .status(index: 2, bridge: 3), framing: .addressed50,
                                                        softwareID: 1)
        let answer = wire(.addressed50, [3, 0x10, 0, 6, 0, 2, 1, 0x2F, 0x32, 0])
        let ack = wire(.addressed50, [3, 0x11])
        let disconnected = wire(.addressed50, [3, 0, 0, 0])
        var wrongAddress = answer
        wrongAddress[1] = 1
        var badCPLLength = answer
        badCPLLength[2] = 64
        var splitFrame = answer
        splitFrame[3] = 0x80
        var wrongBridgeLength = answer
        wrongBridgeLength[7] = 7
        var wrongSoftwareID = answer
        wrongSoftwareID[10] = 6
        var wrongBridge = answer
        wrongBridge[4] = 8
        for rejected in [ack, request.report, wrongAddress, badCPLLength, splitFrame, wrongBridgeLength,
                         wrongSoftwareID, wrongBridge, Array(answer.dropLast()), [0] + answer] {
            try expect(request.reply(rejected) == nil, "Centurion accepted an unrelated or malformed frame")
        }
        try expect(request.reply(disconnected) == .unlinked, "Centurion lost the explicit unlink event")
        let refusal = wire(.addressed50, [0xFF, 3, 0x11, 5])
        try expect(request.reply(refusal) == .refused, "Centurion lost the bridge error")

        var attempted: [ProtocolDriver.CenturionGET] = []
        let indexMissing = ProtocolDriver.pollCenturion(model, softwareID: 1) { request in
            attempted.append(request.query)
            return wire(.addressed50, [0, 1, 0, 0, 0])
        }
        try expect(indexMissing == .unavailable("protocol.noReading") && attempted == [.bridgeIndex],
                   "Centurion used an assumed bridge or battery index")
        let bodyByQuery: [ProtocolDriver.CenturionGET] = [.bridgeIndex, .batteryIndex(bridge: 3), .status(index: 2, bridge: 3)]
        for (errorReply, unavailable) in [(disconnected, "protocol.receiverUnlinked"), (refusal, "protocol.noReading"),
                                         (wire(.addressed50, [3, 0x10, 0, 6, 0, 2, 1, 101, 0, 1]), "protocol.noReading")] {
            attempted.removeAll()
            let invalid = ProtocolDriver.pollCenturion(model, softwareID: 1) { request in
                attempted.append(request.query)
                switch request.query {
                case .bridgeIndex: return wire(.addressed50, [0, 1, 3, 0, 1])
                case .batteryIndex: return wire(.addressed50, [3, 0x10, 0, 6, 0, 0, 1, 2, 0, 3])
                case .status: return errorReply
                }
            }
            try expect(invalid == .unavailable(unavailable) && attempted == bodyByQuery,
                       "Centurion wrong readings or an extra GET after failure")
        }
        let unknownPower = ProtocolDriver.centurionRow(for: device(product: 0x0B18, id: "g522"), model: model,
                                                       result: .level(70, state: 0xFE))
        try expect(unknownPower.percent == 70 && !unknownPower.charging && unknownPower.detail == "protocol.chargeUnknown",
                   "Centurion guessed a charging state")
        let f2 = ProtocolDriver.CenturionExchange(query: .status(index: 2, bridge: nil), framing: .f2, softwareID: 0x0B)
        let f2good = wire(.f2, [2, 0x0B, 41, 40, 0])
        var invalidF2 = f2good
        invalidF2[9] = 0x50
        try expect(f2.reply(f2good) == .data([41, 40, 0]) && f2.reply(invalidF2) == nil
                   && f2.reply(f2.report) == nil && f2.reply(wire(.f2, [2, 0x0D, 41, 40, 0])) == nil,
                   "G735 accepted another protocol's reply, an echo, or another program's data")
    }

    private static func centurionModel(_ product: Int) throws -> ProtocolDriver.CenturionModel {
        guard case .centurion(let model) = ProtocolDriver.route(vendor: 0x046D, product: product) else {
            throw Failure(description: "Missing Centurion route \(product)")
        }
        return model
    }

    private static func wire(_ framing: ProtocolDriver.CenturionFraming, _ message: [UInt8]) -> [UInt8] {
        let length = UInt8(message.count + 1)
        switch framing {
        case .report51: return pad([0x51, length, 0] + message)
        case .addressed50: return pad([0x50, 0x23, length, 0] + message)
        case .f2:
            let header: [UInt8] = [0xF2, 0, 0, 0x0C, 0x1E, 0x82, 0x40, 0, 0, 0xF2, 0, 8, 0, 0, 0, 0]
            return pad(header + message, size: 271)
        }
    }

    // Fixture assembled from the Holtek PI wire layout, with documented event payloads.
    private static func input(_ payloads: [[UInt8]]) -> [UInt8] {
        let frames = payloads.flatMap { payload -> [UInt8] in
            [0x50, 0x49, 0, 0x70, 0, 0, 0, 0, UInt8(payload.count), 0] + payload
        }
        return pad([UInt8(frames.count)] + frames)
    }

    private static func pad(_ bytes: [UInt8], size: Int = 64) -> [UInt8] {
        bytes + Array(repeating: 0, count: size - bytes.count)
    }

    private static func device(product: Int, id: String) -> VendorUSBDevice {
        VendorUSBDevice(vendor: 0x046D, product: product, hostID: 123,
                        productName: "G435 Wireless Gaming Headset", id: id, connection: "LIGHTSPEED")
    }

    private static func expect(_ result: @autoclosure () -> Bool, _ message: String) throws {
        guard result() else { throw Failure(description: message) }
    }
}
