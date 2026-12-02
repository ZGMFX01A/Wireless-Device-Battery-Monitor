import Foundation

enum NuPhyAtkReplay {
    private typealias Battery = NuPhyAtkBattery

    static func run() throws {
        try testWH80()
        try testEvision()
        testTransportGates()
        testPolling()
        print("PASS NuPhy WH80 and Evision keyboard reports, USB identity gates and wireless polling")
    }

    private static func testWH80() throws {
        let wire = Battery.Request(route: .wh80USB, size: 64, tag: 1)
        let radio = Battery.Request(route: .wh80Receiver, size: 64, tag: 2)
        let output = frame([0x55, 0x05, 0, 0x21, 1, 0x20, 0, 0], size: 64)
        precondition(wire.bytes == output && radio.bytes == output && wire.route.reportID == 0)

        // Actual A011 reply from Wireless-Device-Battery-Monitor docs/nuphy.md.
        let captured = frame([0xaa, 0x05, 0, 0x05, 1, 0x20, 0, 0, 0xe4], size: 64)
        var wrongOffset = captured
        wrongOffset[5] = 0x21
        wrongOffset[3] &+= 1
        var badChecksum = captured
        badChecksum[3] ^= 1
        let result = try Battery.read(wire) { request, matches in
            precondition(request.bytes == output)
            return try accept(matches, [output, badChecksum, wrongOffset, Array(captured.dropLast()), captured])
        }
        precondition(result == .measurement(100, charging: true))
        precondition(wire.decode(nuphyReply(0xe5)) == nil)
        precondition(wire.decode(nuphyReply(0)) == .measurement(0, charging: false))
        precondition(wire.decode([0] + captured) == nil, "unnumbered IOKit payload has no Windows zero prefix")
        // Receiver codec follows NuPhyIO; these replies are synthetic for 8F01.
        precondition(radio.decode(nuphyReply(50)) == .measurement(50, charging: false))
        precondition(radio.decode(nuphyReply(0)) == .asleep)
    }

    private static func testEvision() throws {
        // Hardware prefixes from HaloBattery #308/#368; padding follows the exact selected endpoint length.
        let radio = Battery.Request(route: .v75xReceiver, size: 32, tag: 0x7b01)
        let charging = frame([4, 1, 0x7b, 0x1a, 0, 0, 0, 0, 60, 1], size: 32)
        let stale = frame([4, 1, 0x7c, 0x1a, 0, 0, 0, 0, 62, 0], size: 32)
        var invalid = charging
        invalid[5] = 1
        precondition(radio.bytes == frame([4, 1, 0x7b, 0x1a], size: 32) && radio.route.reportID == 4)
        let result = try Battery.read(radio) { request, matches in
            try accept(matches, [request.bytes, Array(charging.dropLast()), stale, invalid, charging])
        }
        precondition(result == .measurement(60, charging: true))
        let cable = Battery.Request(route: .v75xUSB, size: 32, tag: 0x0103)
        precondition(cable.decode(frame([4, 3, 1, 0x1a, 0, 0, 0, 0, 91, 1], size: 32)) == .measurement(91, charging: true))
        precondition(cable.decode(frame([4, 3, 1, 0x1a, 0, 0, 0, 0, 88, 2], size: 32)) == .measurement(88, charging: true))
        precondition(cable.decode(frame([4, 3, 1, 0x1a, 0, 0, 0, 0, 101, 0], size: 32)) == nil)
        precondition(cable.decode(frame([4, 3, 1, 0x1a, 0, 0, 0, 0, 90, 3], size: 32)) == nil)

        let vgn = Battery.Request(route: .n75ProReceiver, size: 32, tag: 1)
        let z87 = Battery.Request(route: .z87Receiver, size: 64, tag: 1)
        for (request, level) in [(vgn, UInt8(59)), (z87, UInt8(92))] {
            // N75 Pro level from #407, Z87 fixture modeled on the C++ upstream test.
            let display = frame([4, 1, 0, 0x1a, 0, 0, 0, 0, level, 0], size: request.size)
            let sleep = frame([4, 1, 0, 0xff], size: request.size)
            precondition(request.decode(display) == .measurement(Int(level), charging: false))
            let stopped = try Battery.read(request) { _, matches in try accept(matches, [sleep, display]) }
            precondition(stopped == .asleep)
        }
    }

    private static func testTransportGates() {
        let routes: [(Int, Int, String?, Battery.Route)] = [
            (0x19f5, 0xa011, "NuPhy WH80", .wh80USB), (0x19f5, 0x8f01, "NuPhy WH80 Dongle", .wh80Receiver),
            (0x320f, 0x5088, "ATK V75X 2.4G Dongle", .v75xReceiver), (0x320f, 0x5055, "ATK V75X", .v75xUSB),
            (0x320f, 0x5088, "VGN N75 PRO 2.4G Dongle", .n75ProReceiver), (0x373b, 0x1012, "ATK Z87 Dongle", .z87Receiver)
        ]
        for (vendor, product, name, route) in routes {
            precondition(Battery.route(for: device(vendor, product, name)) == route)
        }
        let wrong = [device(0x19f5, 0x324a, "NuPhy WH80"), device(0x19f5, 0x8f01, "Unknown Dongle"),
                     device(0x19f5, 0x8f01, nil), device(0x320f, 0x5055, "VGN N75 PRO"),
                     device(0x320f, 0x5088, "Wireless Gaming Keyboard"), device(0x320f, 0x5088, "VGN N75 PRO 2.4G Dongle V2"),
                     device(0x320f, 0x5055, "Rainy 75"), device(0x373b, 0x1012, nil), device(0x373b, 0x101b, "ATK Z87 Dongle"),
                     device(0x391d, 0x2a01, "VGN N75 V2"), device(0x3554, 0xfa09, "ATK V75X"), device(0x05ac, 0x024f, nil)]
        let poller = Battery.Poller()
        for candidate in wrong {
            precondition(poller.samples(for: candidate, clock: { 0 }, read: unexpectedRead) == nil)
        }

        let wired = Battery.Route.wh80USB
        precondition(wired.matchesWH80(interface: 1, page: 1, usage: 0, input: 64, output: 64))
        precondition(!wired.matchesWH80(interface: 2, page: 1, usage: 0, input: 64, output: 64))
        precondition(!wired.matchesWH80(interface: 1, page: 1, usage: 6, input: 64, output: 64))
        precondition(!wired.matchesWH80(interface: 1, page: 1, usage: 0, input: 65, output: 64))
        precondition(!Battery.Route.wh80Receiver.matchesWH80(interface: nil, page: 1, usage: 0, input: 64, output: 64))

        let endpoints = Battery.Route.n75ProReceiver.evisionEndpoints
        precondition(endpoints.map(\.inputSize) == [32, 64] && endpoints.map(\.outputSize) == [32, 64])
        precondition(endpoints.allSatisfy { $0.usagePage == 0xff1c && $0.usage == 0x92 && $0.interfaceNumber == 1 })
        precondition(!endpoints.contains { $0.matches(usagePage: 0xff1c, usage: 0x92, interfaceNumber: 1,
                                                     inputSize: 32, outputSize: 64, featureSize: nil) })
        precondition(Battery.Route.z87Receiver.evisionEndpoints.map(\.inputSize) == [64])
    }

    private static func testPolling() {
        let poller = Battery.Poller()
        let first = device(0x320f, 0x5088, "ATK V75X 2.4G Dongle", host: 12)
        let second = device(0x320f, 0x5088, "ATK V75X 2.4G Dongle", host: 13)
        var now: TimeInterval = 1
        var tag: UInt16?
        let initial = poller.samples(for: first, clock: { now }) { route, issued in
            precondition(route == .v75xReceiver && issued != 0)
            precondition(poller.samples(for: first, clock: { now }, read: unexpectedRead) == nil)
            tag = issued
            now += 2
            return .measurement(60, charging: true)
        }?.first
        precondition(initial?.name == "ATK V75X" && initial?.connection == "2.4 GHz · USB" && initial?.reading == 60)
        now = 602
        precondition(poller.samples(for: first, clock: { now }, read: unexpectedRead)?.first == initial)
        precondition(poller.samples(for: second, clock: { now }) { _, _ in .measurement(31, charging: false) }?.first?.id == "fixture-13")
        now = 603
        let refreshed = poller.samples(for: first, clock: { now }) { _, issued in
            precondition(tag != issued)
            return .asleep
        }?.first
        precondition(refreshed?.reading == nil && refreshed?.detail == "protocol.noReading")

        let wired = device(0x19f5, 0xa011, "NuPhy WH80")
        let sample = poller.samples(for: wired, clock: { now }) { _, _ in .measurement(90, charging: false) }?.first
        precondition(sample?.precision == .quantized && sample?.connection == "USB" && sample?.detail == "protocol.quantized")
        precondition(poller.samples(for: wired, clock: { now }) { _, _ in throw VendorHID.Failure.endpoint } == nil)
    }

    private static func nuphyReply(_ value: UInt8) -> [UInt8] {
        frame([0xaa, 0x05, 0, 0x21 &+ value, 1, 0x20, 0, 0, value], size: 64)
    }

    private static func frame(_ prefix: [UInt8], size: Int) -> [UInt8] {
        prefix + Array(repeating: 0, count: size - prefix.count)
    }

    private static func accept(_ matches: ([UInt8]) -> Bool, _ reports: [[UInt8]]) throws -> [UInt8] {
        guard let report = reports.first(where: matches) else { throw VendorHID.Failure.timeout }
        return report
    }

    private static func unexpectedRead(_: Battery.Route, _: UInt16) throws -> Battery.Reply {
        preconditionFailure("this USB identity or poll interval cannot send a query")
    }

    private static func device(_ vendor: Int, _ product: Int, _ name: String?, host: UInt64 = 1) -> VendorUSBDevice {
        .init(vendor: vendor, product: product, hostID: host, productName: name, id: "fixture-\(host)", connection: "USB")
    }
}
