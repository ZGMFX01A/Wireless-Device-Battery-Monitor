import Foundation

// Four battery captures use the MIT-licensed Squire protocol.json at
// 04e622e57d1207e8836620360c12b06c5f6c15a9. See macos/THIRD-PARTY-NOTICES.
// Pair-list frames are synthetic from the publicly documented wire format.
// Azoth X and Harpe Ace Mini use the observed bytes recorded by RIGStats (see ROGBattery.swift).
enum ROGReplay {
    private enum ReplayError: Error { case noMatch }

    static func run() throws {
        testPairedReceiver()
        testKnownReceiverSlots()
        testAddedOmniModels()
        testWiredDevices()
        testMalformedAndUnavailable()
        testUnsupportedIdentity()
        print("PASS ROG Omni and wired battery replay")
    }

    private static func testPairedReceiver() {
        let keyboard = frame([2, 0x12, 1, 0, 0, 0, 0x4e, 2, 1, 0, 0x14, 0x4e, 0xf8, 0x0f])
        let mouse = frame([3, 0x12, 7, 0, 0, 0x4d, 2, 0x14, 0x1f, 0x10, 1, 0, 1])
        let provisional = frame([2, 0xff, 0xaa])
        var ids: [UInt8] = []
        let samples = ROGBattery.samples(for: device(0x1ace)) { request, matching in
            ids.append(request.reportID)
            switch request.reportID {
            case 1:
                precondition(request.endpoint == endpoint(0xff02, interface: 2))
                precondition(request.bytes == frame([1, 0xa0, 0, 0]))
                return try receive(matching, [frame([1, 0xa1]), pairList([(0x1c0e, 3), (0x1b06, 2)])])
            case 2:
                precondition(request.endpoint == endpoint(0xff00, interface: 2))
                precondition(request.bytes == frame([2, 0x12, 1]))
                precondition(!matching(frame([3, 0x12, 1, 0, 0, 0, 0x4e, 2, 1, 0, 0x14, 0x4e])))
                var coarseCopy = keyboard
                coarseCopy[6] = 8
                if case .battery(78, charging: false)? = try request.decode(coarseCopy) {} else {
                    preconditionFailure("Falchion must take its percentage from the later field")
                }
                return try receive(matching, [mouse, provisional, keyboard])
            case 3:
                precondition(request.endpoint == endpoint(0xff01, interface: 2))
                precondition(request.bytes == frame([3, 0x12, 7]))
                return try receive(matching, [keyboard, Array(mouse.dropFirst()), mouse])
            default:
                preconditionFailure("unexpected ROG report ID")
            }
        }
        precondition(ids == [1, 3, 2], "response order follows the pair list, actual reports follow the roles")
        let keyboardSample = samples?.first { $0.category == .keyboard }
        let mouseSample = samples?.first { $0.category == .mouse }
        precondition(keyboardSample?.reading == 78 && keyboardSample?.charging == false)
        precondition(mouseSample?.reading == 77 && mouseSample?.charging == true)
        precondition(keyboardSample?.id == "rog-fixture-rog-1b06" && mouseSample?.id == "rog-fixture-rog-1c0e")
    }

    private static func testKnownReceiverSlots() {
        let paired = pairList([(0x1c0e, 3), (0x1b06, 2)])
        let known = Set(["rog-fixture-rog-1c0e"])
        var commands: [UInt8] = []
        let rows = ROGBattery.samples(for: device(0x1ace), known: known) { request, matching in
            commands.append(request.reportID)
            if request.reportID == 1 { return try receive(matching, [paired]) }
            precondition(request.reportID == 3, "the newly paired keyboard must not receive a battery query")
            return try receive(matching, [frame([3, 0x12, 7, 0, 0, 0x4d, 2, 0x14, 0x1f, 0x10, 1])])
        }
        precondition(commands == [1, 3] && rows?.map(\.id) == Array(known) && rows?.first?.reading == 77)
    }

    private static func testAddedOmniModels() {
        let azoth = frame([2, 0x12, 1, 0, 0, 0, 64, 2, 1, 1, 20, 91])
        let azothX = frame([2, 0x12, 1, 0, 0, 0, 0x5c, 0, 1, 0, 0x14, 0x5c, 0x77, 0x10])
        let morph = frame([2, 0x12, 1, 0, 0, 0, 91, 3, 1, 0, 20])
        let kerisAce = frame([3, 0x12, 7, 0, 0, 79, 2, 20, 0x12, 0x0f, 2])
        let harpeMini = frame([3, 0x12, 7, 0, 0, 0x35, 2, 0x14, 0xde, 0x0e, 0, 0, 1])
        let harpeAimLab = frame([3, 0x12, 7, 0, 0, 60, 3, 20, 0xcb, 0x0e, 0])

        let cases: [(keyboard: UInt16, mouse: UInt16, keyboardID: String, keyboardName: String,
                     mouseID: String, mouseName: String, keyReply: [UInt8], mouseReply: [UInt8],
                     keyPercent: Int, mousePercent: Int, keyCharging: Bool, mouseCharging: Bool)] = [
            (0x1a85, 0x1b18, "1a85", "ROG Azoth", "1b18", "ROG Keris II Ace", azoth, kerisAce,
             64, 79, true, true),
            (0x1c25, 0x1b1a, "1c25", "ROG Azoth X", "1b18", "ROG Keris II Ace", azothX, kerisAce,
             92, 79, false, true),
            (0x1cea, 0x1b65, "1cea", "ROG Strix Morph 96 Wireless", "1b65", "ROG Harpe Ace Mini", morph, harpeMini,
             91, 53, false, false),
            (0x1a85, 0x1a94, "1a85", "ROG Azoth", "1a94", "ROG Harpe Ace Aim Lab Edition", azoth, harpeAimLab,
             64, 60, true, false)
        ]
        for fixture in cases {
            var ids: [UInt8] = []
            let samples = ROGBattery.samples(for: device(0x1ace)) { request, matching in
                ids.append(request.reportID)
                switch request.reportID {
                case 1:
                    precondition(request.endpoint == endpoint(0xff02, interface: 2))
                    precondition(request.bytes == frame([1, 0xa0, 0, 0]))
                    return try receive(matching, [pairList([(fixture.keyboard, 2), (fixture.mouse, 3)])])
                case 2:
                    precondition(request.endpoint == endpoint(0xff00, interface: 2))
                    precondition(request.bytes == frame([2, 0x12, 1]))
                    return try receive(matching, [fixture.mouseReply, fixture.keyReply])
                case 3:
                    precondition(request.endpoint == endpoint(0xff01, interface: 2))
                    precondition(request.bytes == frame([3, 0x12, 7]))
                    return try receive(matching, [fixture.keyReply, fixture.mouseReply])
                default: preconditionFailure("unexpected report for an allowlisted ROG model")
                }
            }
            precondition(ids == [1, 2, 3] && samples?.count == 2)
            let keyboard = samples?.first { $0.category == .keyboard }
            let mouse = samples?.first { $0.category == .mouse }
            precondition(keyboard?.name == fixture.keyboardName && keyboard?.id == "rog-fixture-rog-\(fixture.keyboardID)")
            precondition(mouse?.name == fixture.mouseName && mouse?.id == "rog-fixture-rog-\(fixture.mouseID)")
            precondition(keyboard?.reading == fixture.keyPercent && keyboard?.charging == fixture.keyCharging)
            precondition(mouse?.reading == fixture.mousePercent && mouse?.charging == fixture.mouseCharging)
            precondition(samples?.allSatisfy { $0.precision == .reportedPercent && $0.connection == "ROG Omni · USB" } == true)
        }
    }

    private static func testWiredDevices() {
        let keyboard = frame([0x12, 1, 0, 0, 0, 0x4e, 2, 1, 1, 0x14, 0x4e, 0x5b, 0x10])
        let mouse = frame([0x12, 7, 0, 0, 0x4c, 2, 0x14, 0x47, 0x10, 1, 0, 1])
        let azoth = frame([0x12, 1, 0, 0, 0, 64, 2, 1, 1, 20, 91])
        let azothX = frame([0x12, 1, 0, 0, 0, 92, 2, 1, 1, 20, 0])
        for (pid, command, reply, percent, name): (Int, UInt8, [UInt8], Int, String) in [
            (0x1b04, 1, keyboard, 78, "ROG Falchion RX Low Profile"), (0x1c0c, 7, mouse, 76, "ROG Keris II Origin"),
            (0x1a83, 1, azoth, 64, "ROG Azoth"), (0x1c24, 1, azothX, 92, "ROG Azoth X")
        ] {
            var sent = 0
            let result = ROGBattery.samples(for: device(pid)) { request, matching in
                sent += 1
                precondition(request.reportID == 0, "direct USB uses an unnumbered report")
                precondition(request.endpoint == (command == 1 ? endpoint(0xff00, interface: 1)
                                                                : endpoint(0xff01, interface: 0)))
                precondition(request.bytes == frame([0x12, command]), "no extra HIDAPI zero prefix")
                return try receive(matching, [[0] + reply, Array(reply.dropLast()), reply])
            }
            precondition(sent == 1 && result?.count == 1)
            precondition(result?.first?.reading == percent && result?.first?.charging == true)
            precondition(result?.first?.name == name && result?.first?.connection == "USB")
            precondition(result?.first?.id == "rog-fixture" && result?.first?.precision == .reportedPercent)
        }
    }

    private static func testMalformedAndUnavailable() {
        let invalidLists: [[(UInt16, UInt8)]] = [
            [(0x1b06, 2), (0x1b06, 2)], [(0x1a85, 2), (0x1c25, 2)], [(0x1b18, 3), (0x1b1a, 3)],
            [(0x1c25, 3)], [(0x1b18, 0)], [(0, 2)], [(0x1a85, 2), (0x1d4e, 2)],
            [(0x1b06, 2), (0x1c0e, 3), (0x1d4e, 3)]
        ]
        for pairs in invalidLists + [[], [(0x1d4e, 3)]] {
            let rows = ROGBattery.samples(for: device(0x1ace)) { request, matching in
                precondition(request.reportID == 1, "without a usable list only the receiver is queried")
                return try receive(matching, [pairList(pairs)])
            }
            precondition(rows?.count == 1 && rows?.first?.category == .receiver && rows?.first?.reading == nil)
            let detail = pairs.isEmpty || pairs.first?.0 == 0x1d4e ? "protocol.noReading" : "warning.omni_pairing_list"
            precondition(rows?.first?.detail == detail)
        }

        for reply in [frame([0xff, 0xaa]), frame([0x12, 7, 0, 0, 0]), frame([0x12, 7, 0, 0, 101]),
                      frame([0x12, 7, 0, 0, 50, 0, 0, 0, 0, 2])] {
            let rows = ROGBattery.samples(for: device(0x1c0c)) { _, matching in
                try receive(matching, [reply])
            }
            precondition(rows?.count == 1 && rows?.first?.reading == nil && rows?.first?.charging == false)
        }

        let rows = ROGBattery.samples(for: device(0x1ace)) { request, matching in
            if request.reportID == 1 { return try receive(matching, [pairList([(0x1b06, 2), (0x1d4e, 3)])]) }
            precondition(request.reportID == 2, "the unknown mouse slot must never be queried")
            throw ReplayError.noMatch
        }
        precondition(rows?.count == 1 && rows?.first?.category == .keyboard && rows?.first?.reading == nil)

        for (percent, charging, reading): (UInt8, UInt8, Int?) in [(101, 0, nil), (0, 0, nil), (0, 1, 0), (100, 0, 100)] {
            let result = ROGBattery.samples(for: device(0x1c24)) { _, matching in
                try receive(matching, [frame([0x12, 1, 0, 0, 0, percent, 1, 1, charging, 20, 88])])
            }
            precondition(result?.first?.reading == reading && result?.first?.charging == (charging == 1))
        }
    }

    private static func testUnsupportedIdentity() {
        let ignored = [device(0x1b04, vendor: 0x046d), device(0x1ace, vendor: 0x046d), device(0x1b06), device(0x1c0e),
                       device(0x1b08), device(0x1c0f), device(0x1d4c), device(0x1d4e), device(0x1acf),
                       device(0x1a85), device(0x1c25), device(0x1b16), device(0x1b18), device(0x1b1a),
                       device(0x1a94), device(0x1b65), device(0x1cea)]
        for device in ignored {
            let rows = ROGBattery.samples(for: device) { _, _ in
                preconditionFailure("must not access an unknown USB identity")
            }
            precondition(rows == nil)
        }
    }

    private static func pairList(_ devices: [(pid: UInt16, channel: UInt8)]) -> [UInt8] {
        let records: [UInt8] = devices.flatMap { [UInt8(truncatingIfNeeded: $0.pid), UInt8($0.pid >> 8), $0.channel, 5] }
        return frame([1, 0xa0, 0, UInt8(devices.count), 0] + records)
    }

    private static func frame(_ header: [UInt8]) -> [UInt8] {
        header + [UInt8](repeating: 0, count: 64 - header.count)
    }

    private static func endpoint(_ page: Int, interface: Int) -> VendorHID.Endpoint {
        VendorHID.Endpoint(usagePage: page, usage: 1, interfaceNumber: interface, inputSize: 64, outputSize: 64)
    }

    private static func receive(_ matching: ([UInt8]) -> Bool, _ reports: [[UInt8]]) throws -> [UInt8] {
        guard let accepted = reports.first(where: matching) else { throw ReplayError.noMatch }
        return accepted
    }

    private static func device(_ product: Int, vendor: Int = 0x0b05) -> VendorUSBDevice {
        VendorUSBDevice(vendor: vendor, product: product, hostID: 41, productName: nil,
                        id: "rog-fixture", connection: "USB")
    }
}
