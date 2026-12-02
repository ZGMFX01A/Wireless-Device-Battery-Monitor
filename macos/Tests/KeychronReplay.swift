import Foundation

enum KeychronReplay {
    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    static func run() throws {
        try ultraReplay()
        try receiverGates()
        try napeReplay()
        try linkKMMouseReplay()
        try fourKReplay()
        try oneKFeatureReplay()
        try oneKEventReplay()
        try endpointGates()
    }

    private static func ultraReplay() throws {
        // HaloBattery #373: the M6 8K reports 99% both with and without the charging bit.
        let captured: [UInt8] = [
            0xB4, 0x06, 0, 0x44, 0x44, 0x04, 0x90, 0x01, 0x20, 0x03, 0x40, 0x06, 0x80, 0x0C, 0x88, 0x13,
            0x15, 0x05, 0x04, 0x0A, 0xE3, 0, 0, 0, 0, 0, 0, 0xB7, 0, 0, 0, 0x04,
            0x14, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04, 0, 0, 0, 0, 0x01, 0x02, 0x03,
            0x04, 0x05, 0x06, 0x05, 0, 0, 0x06, 0, 0, 0, 0, 0, 0, 0, 0, 0
        ]
        var commands: [KeychronBattery.Command] = []
        let result = KeychronBattery.poll(route: .ultraLink) { command, accepts in
            commands.append(command)
            switch command {
            case .ultraSlots:
                try expect(command.type == .output && command.reportID == 0xB5
                           && command.report == pad([0xB5, 0x03], size: 21), "Ultra-Link slot GET changed")
                let slots = ultraSlots([[0x34, 0x34, 0x49, 0xD0, 1]])
                try expect(accepts(slots) && !accepts(Array(slots.prefix(8))), "Bad Ultra-Link slot frame length accepted")
                return slots
            case .ultraPowerFeature:
                try expect(command.type == .feature && command.reportID == 0xB3
                           && command.report == pad([0xB3, 0x06], size: 64), "Ultra-Link native feature GET changed")
                throw KeychronBattery.TransportFailure.featureSendRefused
            case .ultraPowerOutput:
                try expect(command.type == .output && command.reportID == 0xB3
                           && command.report == pad([0xB3, 0x06], size: 64), "Ultra-Link fallback changed the query bytes")
                try expect(accepts(captured) && !accepts(command.report) && !accepts(Array(captured.dropLast())),
                           "Ultra-Link accepted a wrong or truncated report")
                return captured
            default:
                throw Failure(description: "Unexpected Ultra-Link command")
            }
        }
        try expect(commands == [.ultraSlots, .ultraPowerFeature, .ultraPowerOutput]
                   && result == .init(model: .m6, reading: .init(percent: 99, charge: .charging)),
                   "Digit and charging state diverged from the M6 capture")

        commands.removeAll()
        let m5 = KeychronBattery.poll(route: .ultraLink) { command, accepts in
            commands.append(command)
            if command == .ultraSlots {
                // The B6 response to B5/03 in vgn-battery's M5 hardware record.
                return ultraSlots([[0x34, 0x34, 0x48, 0xD0, 1]])
            }
            var raw = captured
            raw[20] = 100
            try expect(accepts(raw), "Ultra-Link did not accept the M5 status shape")
            return raw
        }
        try expect(commands == [.ultraSlots, .ultraPowerFeature]
                   && m5 == .init(model: .m5, reading: .init(percent: 100, charge: .discharging)),
                   "The shared receiver's M5 name was inferred from the previous mouse")
        let first = KeychronBattery.row(device: device(product: 0xD028, id: "receiver-one"), route: .ultraLink, result: result)
        let second = KeychronBattery.row(device: device(product: 0xD028, id: "receiver-two"), route: .ultraLink, result: m5)
        try expect(first.id != second.id && first.name == "Keychron M6 8K" && second.name == "Keychron M5",
                   "Two receivers with the same USB product ID were merged or misnamed")

        for value: UInt8 in [0, 0x80, 0x7F] {
            commands.removeAll()
            let noLevel = KeychronBattery.poll(route: .m6USB) { command, _ in
                commands.append(command)
                var raw = captured
                raw[20] = value
                return raw
            }
            try expect(commands == [.ultraPowerOutput] && noLevel.model == .m6 && noLevel.reading == nil,
                       "A wired mouse read an invalid percentage or performed a receiver query")
        }

        commands.removeAll()
        let silence = KeychronBattery.poll(route: .m5USB) { command, _ in
            commands.append(command)
            throw VendorHID.Failure.timeout
        }
        try expect(commands == [.ultraPowerFeature] && silence.reading == nil && silence.detail == "protocol.timeout",
                   "Feature read timeout caused a second request or implied a value")
    }

    private static func receiverGates() throws {
        let packets: [[[UInt8]]] = [
            [],
            [[0x34, 0x34, 0x49, 0xD0, 0]],
            [[0x34, 0x34, 0x00, 0x09, 1]],
            [[0x34, 0x34, 0x49, 0xD0, 1], [0x34, 0x34, 0x48, 0xD0, 1]],
            [[0x12, 0x34, 0x49, 0xD0, 1]],
        ]
        for (index, slots) in packets.enumerated() {
            var commands: [KeychronBattery.Command] = []
            let result = KeychronBattery.poll(route: .ultraLink) { command, accepts in
                commands.append(command)
                let reply = ultraSlots(slots)
                try expect(accepts(reply), "Ultra-Link failed to classify a well-formed paired list")
                return reply
            }
            let detail = index < 2 ? "protocol.receiverUnlinked" : "protocol.noReading"
            try expect(commands == [.ultraSlots] && result == .init(model: nil, detail: detail),
                       "Ultra-Link forwarded a command for a missing, unknown, or ambiguous mouse")
        }
    }

    private static func napeReplay() throws {
        var commands: [KeychronBattery.Command] = []
        let received = KeychronBattery.poll(route: .linkKM) { command, accepts in
            commands.append(command)
            try expect(command.type == .output && command.reportID == 0 && command.report.count == 32,
                       "Link-KM sent a numbered or wrong-length raw report")
            try expect(!accepts(command.report), "Link-KM accepted its own request echo")
            if command == .napeSlots {
                try expect(command.report == pad([0xB2], size: 32), "Link-KM slot query changed")
                return napeSlots([[0x34, 0x34, 0x40, 0x04, 1]])
            }
            try expect(command.report == pad([0xA7, 0x31], size: 32), "Nape power query changed")
            try expect(!accepts(pad([0xA7, 0x30, 87, 1], size: 32)), "An unsolicited Nape notice was accepted")
            try expect(!accepts(pad([0xA7, 0x31, 101, 1], size: 32)), "Nape accepted 101%")
            return pad([0xA7, 0x31, 87, 1], size: 32)
        }
        try expect(commands == [.napeSlots, .napePower] && received == .init(model: .nape, reading: .init(percent: 87, charge: .charging)),
                   "Link-KM did not recognize the Nape's big-endian paired identity and battery flags")

        for slots: [[UInt8]] in [[[0x34, 0x34, 0x04, 0x40, 1]],
                                 [[0x34, 0x34, 0x40, 0x04, 1], [0x34, 0x34, 0xD0, 0x64, 1]],
                                 [[0x34, 0x34, 0x40, 0x04, 0]]] {
            commands.removeAll()
            let result = KeychronBattery.poll(route: .linkKM) { command, _ in
                commands.append(command)
                return napeSlots(slots)
            }
            try expect(commands == [.napeSlots] && result.model == nil && result.reading == nil,
                       "Link-KM forwarded a command without unique confirmed Nape identity")
        }

        commands.removeAll()
        let wired = KeychronBattery.poll(route: .napeUSB) { command, accepts in
            commands.append(command)
            let zero = pad([0xA7, 0x31, 0, 1], size: 32)
            try expect(accepts(zero), "Nape rejected a distinguishable zero-percent reply")
            return zero
        }
        try expect(commands == [.napePower] && wired == .init(model: .nape, reading: .init(percent: 0, charge: .charging)),
                   "Direct Nape performed a receiver query or rejected a valid 0%")
    }

    private static func endpointGates() throws {
        for product in [0xD037, 0xD05A, 0xD09D, 0x1260, 0x0A50, 0x0A80, 0x0EA0] {
            try expect(KeychronBattery.route(vendor: 0x3434, product: product) == nil,
                       "Unsupported receiver or patched keyboard was activated")
        }
        try expect(KeychronBattery.route(vendor: 0x3344, product: 0xD028) == nil, "Keychron VID was ignored")
        try expect(KeychronBattery.route(vendor: 0x362D, product: 0xD030) == nil, "Lemokey shared PID was accepted")
        for (pid, route): (Int, KeychronBattery.Route) in [
            (0xD029, .linkKMMouse), (0xD030, .linkOneKA), (0xD031, .linkOneKC), (0xD038, .linkFourK)
        ] {
            try expect(KeychronBattery.route(vendor: 0x3434, product: pid) == route, "Exact receiver PID did not select its route")
        }
        try expect(KeychronBattery.route(for: device(product: 0xD031, id: "type-c", name: "Keychron Link")) == .linkOneKC
                   && KeychronBattery.route(for: device(product: 0xD031, id: "gamepad", name: "Keychron Gamepad")) == nil
                   && KeychronBattery.route(for: device(product: 0xD031, id: "unnamed")) == nil,
                   "D031 would send a slot query without the confirmed receiver identity")
        let fourK = KeychronBattery.Route.linkFourK.endpoint
        try expect(fourK.matches(usagePage: 0xFF0A, usage: 1, interfaceNumber: 4,
                                inputSize: 64, outputSize: 64, featureSize: nil)
                   && !fourK.matches(usagePage: 0xFFC1, usage: 1, interfaceNumber: 4,
                                     inputSize: 64, outputSize: 64, featureSize: nil)
                   && !fourK.matches(usagePage: 0xFF0A, usage: 1, interfaceNumber: 4,
                                     inputSize: 64, outputSize: 65, featureSize: nil), "D038 matched the wrong collection or size")
        let oneKA = KeychronBattery.Route.linkOneKA.endpoint
        try expect(oneKA.usagePage == 0x008C && oneKA.usage == 1 && oneKA.interfaceNumber == 1,
                   "D030 bridge interface changed")
        let oneKC = KeychronBattery.Route.linkOneKC.endpoint
        try expect(oneKC.matches(usagePage: 0xFF60, usage: 0x61, interfaceNumber: 3, inputSize: 32, outputSize: 32, featureSize: nil)
                   && !oneKC.matches(usagePage: 0xFF60, usage: 0x61, interfaceNumber: 1,
                                      inputSize: 32, outputSize: 32, featureSize: nil), "D031 slot query accepted the wrong interface")
        let ultra = KeychronBattery.Route.ultraLink.endpoint
        try expect(ultra.matches(usagePage: 0xFFC1, usage: 1, interfaceNumber: 4,
                                inputSize: 64, outputSize: 64, featureSize: nil)
                   && !ultra.matches(usagePage: 0xFFC1, usage: 1, interfaceNumber: 3,
                                     inputSize: 64, outputSize: 64, featureSize: nil)
                   && !ultra.matches(usagePage: 0xFF60, usage: 0x0061, interfaceNumber: 4,
                                     inputSize: 64, outputSize: 64, featureSize: nil), "Ultra-Link collection gate failed")
        let link = KeychronBattery.Route.linkKM.endpoint
        try expect(link.matches(usagePage: 0xFF60, usage: 0x0061, interfaceNumber: 1,
                               inputSize: 32, outputSize: 32, featureSize: nil)
                   && !link.matches(usagePage: 0xFF60, usage: 0x0061, interfaceNumber: 1,
                                    inputSize: 32, outputSize: 33, featureSize: nil), "Link-KM collection gate failed")
        let linkMouse = KeychronBattery.Route.linkKMMouse.endpoint
        try expect(linkMouse.matches(usagePage: 0xFFC1, usage: 1, interfaceNumber: 1,
                                    inputSize: 64, outputSize: 64, featureSize: nil)
                   && !linkMouse.matches(usagePage: 0x0001, usage: 0x0006, interfaceNumber: 4,
                                        inputSize: 64, outputSize: 64, featureSize: nil),
                   "Link-KM M6 could send the status GET to the keyboard collection")
    }

    private static func linkKMMouseReplay() throws {
        var commands: [KeychronBattery.Command] = []
        let foundMouse = KeychronBattery.poll(route: .linkKM) { command, _ in
            commands.append(command)
            return napeSlots([[0x34, 0x34, 0xD0, 0x64, 1]])
        }
        try expect(commands == [.napeSlots] && foundMouse.model == nil && foundMouse.checkLinkKMMouse,
                   "Link-KM tried the Nape command with an M6 linked")
        commands.removeAll()
        let mouse = KeychronBattery.poll(route: .linkKMMouse) { command, accepts in
            commands.append(command)
            if command == .linkKMMouseSlots {
                try expect(command.report == pad([0xB5, 0x03], size: 64) && command.type == .output,
                           "Link-KM M6 did not use the numbered receiver slot GET")
                return ultraSlots([[0x34, 0x34, 0x64, 0xD0, 1]])
            }
            var battery = pad([0xB4, 0x06], size: 64)
            battery[20] = 100
            try expect(accepts(battery), "Link-KM M6 rejected the confirmed 100% response shape")
            return battery
        }
        try expect(commands == [.linkKMMouseSlots, .ultraPowerOutput]
                   && mouse == .init(model: .m6LinkKM, reading: .init(percent: 100, charge: .discharging)),
                   "Link-KM M6 identity was not verified before the battery read")
        commands.removeAll()
        let wrongMouse = KeychronBattery.poll(route: .linkKMMouse) { command, _ in
            commands.append(command)
            return ultraSlots([[0x34, 0x34, 0x48, 0xD0, 1]])
        }
        try expect(commands == [.linkKMMouseSlots] && wrongMouse == .init(model: nil),
                   "Link-KM M6 sent a battery request for an unknown mouse PID on this receiver")
    }

    private static func fourKReplay() throws {
        // Launcher-derived synthetic receiver frames. The status byte in the model reply is authoritative.
        let probe = pad([1, 0, 0x81, 1, 0, 0, 2, 7], size: 64)
        let model = pad([0x40, 0, 0x81, 0, 0x21, 6, 1], size: 64)
        let battery = pad([0x41, 0, 0x81, 1, 0, 1, 73], size: 64)
        var commands: [KeychronBattery.Command] = []
        let result = KeychronBattery.poll(route: .linkFourK) { command, accepts in
            commands.append(command)
            let request = command.report
            try expect(request.count == 64 && request.reduce(0, &+) == 0xA1 && command.reportID == 0 && command.type == .output,
                       "4K request checksum or unnumbered report framing changed")
            let (header, reply): ([UInt8], [UInt8])
            switch command {
            case .fourKProbe: (header, reply) = ([1, 0, 0x81, 1], probe)
            case .fourKModel: (header, reply) = ([0x40, 0, 0x81, 0], model)
            case .fourKPower: (header, reply) = ([0x41, 0, 0x81, 1], battery)
            default: throw Failure(description: "Unexpected 4K command")
            }
            try expect(request.starts(with: header) && accepts(reply) && !accepts(request) && !accepts(Array(reply.dropLast())),
                       "4K response gate accepted echo or truncation")
            return reply
        }
        try expect(commands == [.fourKProbe, .fourKModel, .fourKPower]
                   && result == .init(model: .mouse4K(0x0621), reading: .init(percent: 73, charge: .charging)), "4K level differed")
        let row = KeychronBattery.row(device: device(product: 0xD038, id: "four-k"), route: .linkFourK, result: result)
        try expect(row.name == "Keychron M4 4K" && row.id == "four-k" && row.precision == .reportedPercent, "4K identity or precision differed")

        for tag: [UInt8] in [[0x34, 0x34], [0x2D, 0x36]] {
            commands.removeAll()
            var nordic8K = probe
            nordic8K.replaceSubrange(6...7, with: tag)
            let result = KeychronBattery.poll(route: .linkFourK) { command, _ in commands.append(command); return nordic8K }
            try expect(commands == [.fourKProbe] && result.model == nil, "8K Nordic probe response triggered a 4K query")
        }
        for bytes: [UInt8] in [[0x21, 6, 0], [0x21, 6, 2], [0xFF, 0xFF, 1]] {
            commands.removeAll()
            let candidate = pad([0x40, 0, 0x81, 0] + bytes, size: 64)
            let result = KeychronBattery.poll(route: .linkFourK) { command, _ in
                commands.append(command)
                return command == .fourKProbe ? probe : candidate
            }
            try expect(commands == [.fourKProbe, .fourKModel] && result.model == nil && result.reading == nil,
                       "Offline or unidentified 4K mouse received the battery query")
        }

        for (state, level): (UInt8, UInt8) in [(0, 0), (1, 101), (4, 73)] {
            let result = KeychronBattery.poll(route: .linkFourK) { command, _ in
                if command == .fourKProbe { return probe }
                if command == .fourKModel { return model }
                return pad([0x41, 0, 0x81, 1, 0, state, level], size: 64)
            }
            try expect(result.model == .mouse4K(0x0621) && result.reading == nil, "Invalid 4K level or charge state was published")
        }
    }

    private static func oneKFeatureReplay() throws {
        let identity = pad([0x51, 0x03, 1, 0x34, 0x34, 0x33, 0xD0, 1], size: 1001)
        // Public D030/M3 status prefix, with no link bit in this firmware.
        let reading = pad([0x51, 0x06, 1, 0, 0x34, 0x34, 0x33, 0xD0, 0, 0, 1, 87, 0], size: 1001)
        var commands: [KeychronBattery.Command] = []
        let result = KeychronBattery.poll(route: .linkOneKA) { command, accepts in
            commands.append(command)
            let slotQuery = command == .oneKSlots
            let reply = slotQuery ? identity : reading
            try expect(command.type == .feature && command.reportID == 0x51
                       && command.report == pad([0x51, slotQuery ? 3 : 6], size: 21)
                       && accepts(reply) && !accepts(command.report), "D030 Feature pairing/status exchange changed")
            if !slotQuery {
                var cachedOtherMouse = reading
                cachedOtherMouse[6] = 0x3F
                var cableMode = reading
                cableMode[10] = 0
                try expect(!accepts(cachedOtherMouse) && !accepts(cableMode) && !accepts(Array(reading.prefix(13))),
                           "D030 accepted status of a different, wired or truncated mouse")
            }
            return reply
        }
        try expect(commands == [.oneKSlots, .oneKPower]
                   && result == .init(model: .mouse1K(0xD033), reading: .init(percent: 87, charge: .discharging)), "D030 level differed")

        for slots: [[UInt8]] in [[[0x34, 0x34, 0x33, 0xD0, 0]],
                                 [[0x34, 0x34, 0x33, 0xD0, 1], [0x34, 0x34, 0x50, 0x0A, 1]],
                                 [[0x34, 0x34, 0x50, 0x0A, 1]], [[0x2D, 0x36, 0x33, 0xD0, 1]]] {
            commands.removeAll()
            let result = KeychronBattery.poll(route: .linkOneKA) { command, _ in
                commands.append(command)
                return pad([0x51, 0x03, UInt8(slots.count)] + slots.flatMap { $0 }, size: 21)
            }
            try expect(commands == [.oneKSlots] && result.model == nil && result.reading == nil,
                       "D030 sent 51/06 without a unique supported online mouse")
        }
    }

    private static func oneKEventReplay() throws {
        let identity = napeSlots([[0x34, 0x34, 0x3F, 0xD0, 1]])
        let captured = pad([0x54, 0xE2, 1, 1, 0, 0x4C, 2, 2], size: 21)
        var commands: [KeychronBattery.Command] = []
        let result = KeychronBattery.poll(route: .linkOneKC) { command, accepts in
            commands.append(command)
            if command == .oneKRawSlots {
                try expect(command.report == pad([0xB2], size: 32) && command.reportID == 0 && accepts(identity), "D031 B2 receiver-local query changed")
                return identity
            }
            try expect(command == .oneKEvent && command.report.isEmpty && accepts(captured)
                       && !accepts(pad([0x54, 0xE2, 1, 1, 0, 76, 0, 0], size: 21))
                       && !accepts(pad([0x54, 0xE2, 1, 0, 0, 76, 2, 2], size: 21)), "D031 event was not strictly passive and framed")
            return captured
        }
        try expect(commands == [.oneKRawSlots, .oneKEvent, .oneKRawSlots]
                   && result == .init(model: .mouse1K(0xD03F), reading: .init(percent: 76, charge: nil)), "D031 event was mislabeled")

        var slotReads = 0
        let replaced = KeychronBattery.poll(route: .linkOneKC) { command, _ in
            if command == .oneKEvent { return captured }
            slotReads += 1
            return slotReads == 1 ? identity : napeSlots([[0x34, 0x34, 0x33, 0xD0, 1]])
        }
        try expect(slotReads == 2 && replaced.model == nil && replaced.reading == nil, "D031 relabeled a different mouse's battery event")
    }

    private static func device(product: Int, id: String, name: String? = nil) -> VendorUSBDevice {
        VendorUSBDevice(vendor: 0x3434, product: product, hostID: 1, productName: name,
                        id: id, connection: "USB fixture")
    }

    private static func ultraSlots(_ slots: [[UInt8]]) -> [UInt8] {
        pad([0xB6, 0x03, UInt8(slots.count)] + slots.flatMap { $0 }, size: 64)
    }

    private static func napeSlots(_ slots: [[UInt8]]) -> [UInt8] {
        pad([0xB2, UInt8(slots.count)] + slots.flatMap { $0 }, size: 32)
    }

    private static func pad(_ bytes: [UInt8], size: Int) -> [UInt8] {
        bytes + Array(repeating: 0, count: size - bytes.count)
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ detail: String) throws {
        guard condition() else { throw Failure(description: detail) }
    }
}
