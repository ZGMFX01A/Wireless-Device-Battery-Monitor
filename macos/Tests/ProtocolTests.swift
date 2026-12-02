import Foundation

@main
enum ProtocolTests {
    static func main() async throws {
        testFrameMatching()
        try testLegacyBatteryAndName()
        try testUnifiedBattery()
        try testLevelOnlyFallback()
        try testUnknownAndMalformedReadings()
        print("PASS HID++ protocol fixtures")
        try LogitechMultiSlotReplay.run()
        try LogitechAudioReplay.run()
        DiscoveryReadingReplay.run()
        StandardHIDBatteryReplay.run()
        ControllerSystemReplay.run()
        print("PASS Logitech audio exact endpoints and read-only routing")
        try testRazerReplay()
        try testRazerInvalidFrames()
        try testRazerEndpointGate()
        print("PASS Razer feature reports and USB interface gate")

        try SonyInzoneReplay.run()
        try SonyInzoneSerialReplay.run()
        try AtkHeadsetReplay.run()
        print("PASS Sony INZONE H7/H9 CDC captured battery and bounded serial exchange")
        try ROGReplay.run()
        try HyperXReplay.run()
        try HyperXCloudCoreReplay.run()
        try HyperXAdditionalReplay.run()
        try RazerAdditionalAudioReplay.run()
        print("PASS HyperX and Razer audio reports and USB endpoint gates")
        try CompXReplay.run()
        try PulsarV3Replay.run()
        try LamzuScyroxReplay.run()
        try NamedDeviceReplay.run()
        try AjazzAdditionalReplay.run()
        try SteelSeriesReplay.run()
        PlayStationReplay.run()
        NintendoControllerReplay.run()
        EightBitDoControllerReplay.run()
        try EightBitDoKeyboardReplay.run()
        GameSirFlydigiReplay.run()
        try SecondaryControllerReplay.run()
        try AulaMchoseReplay.run()
        try AulaHFDKeyboardReplay.run()
        try MchoseV3Replay.run()
        MchoseQHWKeyboardReplay.run()
        MchoseHeadsetReplay.run()
        try RongyuanReplay.run()
        try CorsairAudioReplay.run()
        try HecateJBLReplay.run()
        try TurtleBeachReplay.run()
        ArdorReplay.run()
        try SteelSeriesAudioReplay.run()
        let knownInterface = VendorHID.Endpoint(usagePage: 0xFF7A, usage: nil, interfaceNumber: 2,
                                              inputSize: 64, outputSize: 64)
        precondition(knownInterface.matches(usagePage: 0xFF7A, usage: 1, interfaceNumber: 2,
                                            inputSize: 64, outputSize: 64, featureSize: nil))
        precondition(!knownInterface.matches(usagePage: 0xFF7A, usage: 1, interfaceNumber: 3,
                                             inputSize: 64, outputSize: 64, featureSize: nil))
        let reportChecked = VendorHID.Endpoint(usagePage: 0xFF12, usage: nil, inputSize: 64, featureSize: 64)
        precondition(!reportChecked.matches(usagePage: 0xFF12, usage: 1, interfaceNumber: 2,
                                            inputSize: 64, outputSize: nil, featureSize: 64))
        precondition(reportChecked.matches(usagePage: 0xFF12, usage: 1, interfaceNumber: 2,
                                           inputSize: 64, outputSize: nil, featureSize: 64, verifiesReports: true))
        try KeychronReplay.run()
        try NuPhyAtkReplay.run()
        print("PASS Keychron wired and identity-gated receiver batteries")

        if CommandLine.arguments.contains("--live-g304") {
            do {
                try await Task.detached(priority: .utility) { try testConnectedG304() }.value
            } catch {
                FileHandle.standardError.write(Data("FAIL live G304: \(error.localizedDescription)\n".utf8))
                exit(EXIT_FAILURE)
            }
        }
    }

    private static func testFrameMatching() {
        let request = HIDPP.Request(command: .init(0, 0, [0x10, 0x00]), softwareID: 0x0a)
        let output = request.output
        expect(output.count == 20 && output.prefix(6) == [0x11, 1, 0, 0x0a, 0x10, 0],
               "root lookup encodes a 20-byte output report")
        expect(request.match([0x10, 2, 0, 0x0a, 5, 0, 0]) == nil, "ignore another slot")
        expect(request.match([0x10, 1, 0, 0x1a, 5, 0, 0]) == nil, "ignore another function")
        expect(request.match([0x10, 1, 0, 0, 5, 0, 0]) == nil, "ignore unsolicited events")
        expect(request.match([0x10, 1, 0, 0x0b, 5, 0, 0]) == nil, "ignore another software ID")
        expect(request.match([0x10, 1, 0, 0x0a, 5, 0]) == nil, "ignore malformed lengths")
        expect(request.match([0x10, 1, 0x8f, 0, 0x0b, 8, 0]) == nil, "ignore unrelated error")
        if case .failure(.rejected(0x8f, 0x08))? = request.match([0x10, 1, 0x8f, 0, 0x0a, 8, 0]) {
            // The matching receiver error must reach the caller.
        } else {
            preconditionFailure("did not match the short receiver error")
        }
        let longReply = [UInt8]([0x11, 1, 0, 0x0a, 5] + Array(repeating: 0, count: 15))
        expect((try? request.match(longReply)?.get().first) == 5, "match a long reply")
    }

    private static func testRazerReplay() throws {
        let levelRequest: [UInt8] = [0, 0x1f, 0, 0, 0, 2, 7, 0x80]
            + Array(repeating: 0, count: 80) + [0x85, 0]
        let chargingRequest: [UInt8] = [0, 0x1f, 0, 0, 0, 2, 7, 0x84]
            + Array(repeating: 0, count: 80) + [0x81, 0]
        let levelReply: [UInt8] = [2, 0x1f, 0, 0, 0, 2, 7, 0x80, 0, 0x5f]
            + Array(repeating: 0, count: 78) + [0xda, 0]
        let chargingReply: [UInt8] = [2, 0x1f, 0, 0, 0, 2, 7, 0x84, 0, 1]
            + Array(repeating: 0, count: 78) + [0x80, 0]
        var busyReply = levelReply
        busyReply[0] = 1
        var sent: [[UInt8]] = []
        let endpoint = RazerBattery.Endpoint(interfaceNumber: 0, interfaceClass: 3, hasMouseCollection: true)
        let sample = try RazerBattery.read(vendor: 0x1532, product: 0x00cd, endpoints: [endpoint]) { index, model in
            expect(index == 0, "select the physical HID MI_00 endpoint")
            return try RazerBattery.read(model: model, send: { sent.append($0) }, poll: { attempt in
                sent.count == 1 ? (attempt == 0 ? busyReply : levelReply) : chargingReply
            })
        }
        expect(RazerBattery.reportID == 0 && sent == [levelRequest, chargingRequest],
               "send exactly the two unnumbered 90-byte feature requests")
        expect(sample?.percent == 37 && sample?.charging == true, "replay validates the level and charging replies")

        let aaModel = try required(RazerBattery.model(vendor: 0x1532, product: 0x0083), "expected AA device")
        for (raw, percent): (UInt8, Int) in [(0, 0), (255, 100)] {
            var requests: [[UInt8]] = []
            let result = try RazerBattery.read(model: aaModel, send: { requests.append($0) }, poll: { _ in
                razerReply(query: .level, transaction: 0xff, value: raw)
            })
            expect(requests.count == 1 && requests[0][1] == 0xff && requests[0][7] == 0x80,
                   "the AA model sends the documented transaction and skips charging")
            expect(result.percent == percent && !result.charging, "preserve the 0...100 range")
        }
    }

    private static func testRazerInvalidFrames() throws {
        let request = RazerBattery.Request(query: .level, transaction: 0x1f)
        let good = razerReply(query: .level, transaction: 0x1f, value: 95)
        expect(request.match(Array(good.dropLast())) == .invalid, "reject a truncated packet")
        expect(request.match([0] + good) == .invalid, "reject an extra report ID in the native payload")
        let invalidFields: [(Int, UInt8)] = [(0, 6), (1, 0xff), (2, 1), (3, 1), (4, 1), (5, 81),
                                            (6, 8), (7, 0x84), (89, 1)]
        for (index, value) in invalidFields {
            var invalid = good
            invalid[index] = value
            invalid[88] = invalid[2..<88].reduce(0, ^)
            expect(request.match(invalid) == .invalid, "reject invalid report field at offset \(index)")
        }
        var badCRC = good
        badCRC[88] ^= 1
        expect(request.match(badCRC) == .invalid, "reject invalid checksum")

        let model = try required(RazerBattery.model(vendor: 0x1532, product: 0x00cd), "expected receiver")
        var polls = 0
        do {
            _ = try RazerBattery.read(model: model, send: { _ in }, poll: { _ in polls += 1; return badCRC })
            preconditionFailure("accepted a malformed battery reading")
        } catch RazerBattery.Failure.invalidResponse {
            expect(polls == 12, "invalid responses have a bounded polling budget")
        }
        do {
            _ = try RazerBattery.read(model: model, send: { _ in }, poll: { _ in nil })
            preconditionFailure("reported an absent battery reading")
        } catch RazerBattery.Failure.timeout {}
        do {
            _ = try RazerBattery.read(model: model, send: { _ in }, poll: { _ in
                razerReply(query: .level, transaction: 0x1f, value: 0, status: 5)
            })
            preconditionFailure("accepted a rejected query")
        } catch RazerBattery.Failure.rejected(5) {
            // A matching device rejection supplies no reading.
        }
        var query: UInt8 = 0
        let sample = try RazerBattery.read(model: model, send: { query = $0[7] }, poll: { _ in
            query == 0x80 ? good : razerReply(query: .charging, transaction: 0x1f, value: 2)
        })
        expect(sample.percent == 37 && !sample.charging && sample.detail.contains("未知"),
               "an out-of-range charging value cannot erase the valid battery level")
    }

    private static func testRazerEndpointGate() throws {
        let mouse = RazerBattery.Endpoint(interfaceNumber: 0, interfaceClass: 3, hasMouseCollection: true)
        let alternate = RazerBattery.Endpoint(interfaceNumber: 1, interfaceClass: 3, hasMouseCollection: true)
        let keyboard = RazerBattery.Endpoint(interfaceNumber: 0, interfaceClass: 3, hasMouseCollection: false)
        let wrongClass = RazerBattery.Endpoint(interfaceNumber: 0, interfaceClass: 255, hasMouseCollection: true)
        let unnumbered = RazerBattery.Endpoint(interfaceNumber: nil, interfaceClass: 3, hasMouseCollection: true)
        let forbidIO: (Int, RazerBattery.Model) throws -> RazerBattery.Reading = { _, _ in
            preconditionFailure("unverified USB endpoint must never open or send")
        }
        let known = [0x007a, 0x0083, 0x0088, 0x0090, 0x00a5, 0x00a6, 0x00a7, 0x00a8, 0x00aa, 0x00b6,
                     0x00b7, 0x00b8, 0x00c0, 0x00c1, 0x00cd]
        for product in known {
            let sample = try RazerBattery.read(vendor: 0x1532, product: product, endpoints: [alternate, mouse]) { index, _ in
                expect(index == 1, "ignore other interfaces on the same USB device")
                return RazerBattery.Reading(percent: 1, charging: false, detail: "fixture")
            }
            expect(sample?.percent == 1, "accept each documented USB ID")
        }
        expect(RazerBattery.model(vendor: 0x1532, product: 0x00c0)?.isReceiver == false
               && RazerBattery.model(vendor: 0x1532, product: 0x00c1)?.isReceiver == true
               && RazerBattery.model(vendor: 0x1532, product: 0x00b8)?.reportsCharging == false,
               "distinguish the Viper V3 receivers, USB cable and AA battery")
        let wrongVendor = try RazerBattery.read(vendor: 0x05ac, product: 0x00cd, endpoints: [mouse], open: forbidIO)
        let unknownPID = try RazerBattery.read(vendor: 0x1532, product: 0xffff, endpoints: [mouse], open: forbidIO)
        let outOfScopePID = try RazerBattery.read(vendor: 0x1532, product: 0x00b3, endpoints: [mouse], open: forbidIO)
        expect(wrongVendor == nil && unknownPID == nil && outOfScopePID == nil, "require the exact vendor and allowlist")
        for pair in [[mouse, mouse], [mouse, unnumbered]] {
            do {
                _ = try RazerBattery.read(vendor: 0x1532, product: 0x00cd, endpoints: pair, open: forbidIO)
                preconditionFailure("accepted an ambiguous MI_00")
            } catch RazerBattery.Failure.ambiguousInterface {}
        }
        for endpoints in [[], [alternate], [keyboard], [wrongClass], [unnumbered]] {
            do {
                _ = try RazerBattery.read(vendor: 0x1532, product: 0x00cd, endpoints: endpoints, open: forbidIO)
                preconditionFailure("accepted an unconfirmed MI_00")
            } catch RazerBattery.Failure.noInterface {}
        }
    }

    private static func razerReply(query: RazerBattery.Query, transaction: UInt8, value: UInt8,
                                   status: UInt8 = 2) -> [UInt8] {
        var bytes = RazerBattery.Request(query: query, transaction: transaction).bytes
        bytes[0] = status
        bytes[9] = value
        bytes[88] ^= value
        return bytes
    }

    private static func testLegacyBatteryAndName() throws {
        let name = Array("Wireless Gaming Mouse".utf8)
        let scan = try HIDPP.read(echo: 42) { command in
            switch (command.feature, command.function, command.parameters) {
            case (0, 1, [0, 0, 42]): return [4, 2, 42]
            case (0, 0, [0x10, 0x04]): return [0, 0, 0]
            case (0, 0, [0x10, 0x00]): return [5, 0, 0]
            case (5, 0, []): return [90, 50, 0]
            case (5, 1, []): return [4, 0]
            case (0, 0, [0, 5]): return [3, 0, 0]
            case (3, 0, []): return [UInt8(name.count)]
            case (3, 1, [0]): return Array(name.prefix(16))
            case (3, 1, [16]): return Array(name.dropFirst(16)) + [0, 0]
            default: preconditionFailure("unexpected command: \(command)")
            }
        }
        let battery = try scan.battery.get()
        expect(battery.percent == 90 && !battery.charging, "use the value sent by 0x1000")
        expect(battery.precision == .quantized && battery.detail.contains("档位"), "describe the four-level reading")
        expect(scan.name == "Wireless Gaming Mouse", "join name fragments within reported length")
    }

    private static func testUnifiedBattery() throws {
        var legacyRequested = false
        let scan = try HIDPP.read(echo: 2) { command in
            switch (command.feature, command.function, command.parameters) {
            case (0, 1, [0, 0, 2]): return [2, 0, 2]
            case (0, 0, [0x10, 0x04]): return [8]
            case (8, 0, []): return [15, 2]
            case (8, 1, []): return [0, 1, 1, 1]
            case (0, 0, [0x10, 0]): legacyRequested = true; return [0]
            case (0, 0, [0, 5]): throw HIDPP.Failure.timeout
            default: preconditionFailure("unexpected command: \(command)")
            }
        }
        let battery = try scan.battery.get()
        expect(battery.percent == 0 && battery.charging, "supported and valid unified 0%")
        expect(!legacyRequested && scan.name == nil, "preserve unified battery despite unavailable name")
    }

    private static func testLevelOnlyFallback() throws {
        let scan = try HIDPP.read(echo: 5) { command in
            switch (command.feature, command.function, command.parameters) {
            case (0, 1, [0, 0, 5]): return [3, 0, 5]
            case (0, 0, [0x10, 4]): return [6]
            case (6, 0, []): return [15, 0]
            case (0, 0, [0x10, 0]): return [5]
            case (5, 0, []): return [40, 0, 2]
            case (5, 1, []): return [100, 2]
            case (0, 0, [0, 5]): return [0]
            default: preconditionFailure("unexpected command: \(command)")
            }
        }
        let battery = try scan.battery.get()
        expect(battery.percent == 40 && battery.charging, "fall back from a level-only 0x1004 feature")
        expect(!battery.detail.contains("档位"), "respect an explicit fine-grained capability")
    }

    private static func testUnknownAndMalformedReadings() throws {
        for invalid: [UInt8] in [[0, 0, 0], [101, 40, 0], [25, 50, 0], [25, 0, 255], [25, 0, 5]] {
            let scan = try HIDPP.read(echo: 9) { command in
                switch (command.feature, command.function, command.parameters) {
                case (0, 1, [0, 0, 9]): return [2, 0, 9]
                case (0, 0, [0x10, 0x04]): return [8]
                case (8, 0, []): return [15, 0]
                case (0, 0, [0x10, 0]): return [5]
                case (5, 0, []): return invalid
                case (0, 0, [0, 5]): return [0]
                default: preconditionFailure("unexpected command: \(command)")
                }
            }
            expect((try? scan.battery.get()) == nil, "reject unknown or invalid 0x1000 status \(invalid)")
        }
        do {
            _ = try HIDPP.read(echo: 11) { _ in [2, 0, 12] }
            preconditionFailure("accepted a stale version reply")
        } catch HIDPP.Failure.noProtocol {
            return
        }
    }

    private static func testConnectedG304() throws {
        expect(!Thread.isMainThread, "live scan must run in a worker")
        let start = ProcessInfo.processInfo.systemUptime
        let discovery = DeviceDiscovery.inspect(options: DiscoveryOptions(), rememberIdentityConflicts: false)
        let devices = discovery.devices
        let g304 = devices.filter { $0.name.localizedCaseInsensitiveContains("G304") && $0.connection == "LIGHTSPEED" }
        for device in devices {
            print("\(device.category.rawValue) | \(device.name) | \(device.connection) | \(device.reading.map(String.init) ?? "—") | \(device.detail)")
        }
        let sample = try required(g304.count == 1 ? g304.first : nil, "expected one G304 via LIGHTSPEED")
        _ = try required(sample.reading, "expected device-reported percent")
        _ = try required(sample.precision == .quantized && sample.percentageLabel?.hasPrefix("≈") == true
                         ? sample.precision : nil, "expected an explicitly quantized reading")
        expect(Set(devices.map(\.id)).count == devices.count, "device rows have unique IDs")
        let seconds = ProcessInfo.processInfo.systemUptime - start
        print(String(format: "PASS live G304 via full discovery (%.3fs)", seconds))
        let known = discovery.targets
        expect(known.rowIDs.contains(sample.id), "full discovery should record G304 as a refresh target")
        let refresh = DeviceDiscovery.inspect(options: DiscoveryOptions(), rememberIdentityConflicts: false, known: known)
        let refreshed = try required(refresh.devices.first(where: { $0.id == sample.id }), "expected G304 on known refresh")
        _ = try required(refreshed.reading, "expected a new G304 battery reading")
        expect(Set(refresh.devices.map(\.id)).isSubset(of: known.rowIDs), "known refresh published an undiscovered row")
        print("PASS live known-device refresh | \(refreshed.name) | \(refreshed.percentageLabel ?? "—")")
    }

    private static func required<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else { throw HIDPP.Failure.interface(message) }
        return value
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        precondition(condition(), message)
    }
}
