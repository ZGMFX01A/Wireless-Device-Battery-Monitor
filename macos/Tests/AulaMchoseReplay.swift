import Foundation

enum AulaMchoseReplay {
    private typealias Battery = AulaMchoseBattery

    // Payloads in myfinder-device-battery #476 and #190 are hardware captures.
    private static let g75Identity = frame([0x13, 0x05, 1, 0, 3, 0, 0, 0, 1, 0x15])
    private static let g75Full = frame([0x13, 0x4a, 1, 0, 2, 100, 1])
    private static let vgnUnplugged = frame([0x13, 0x4a, 1, 0, 2, 99, 0], trailer: 0xc3)
    private static let vgnPlugged = frame([0x13, 0x4a, 1, 0, 2, 99, 0x10], trailer: 0xd3)

    static func run() throws {
        testFrames()
        testPhysicalPolling()
        testReceiverIdentification()
        testVGN()
        testNoUnexpectedHID()
        print("PASS AULA/MCHOSE/VGN BY report 13 captures, identity gates and five-minute polling")
    }

    private static func testFrames() {
        precondition(Battery.Command.battery.bytes == frame([0x13, 0x4a, 1], trailer: 0x5e))
        precondition(Battery.Command.identity.bytes == frame([0x13, 5, 1], trailer: 0x19))
        precondition(Battery.modelName(g75Identity) == "MCHOSE G75 Pro")
        let k99 = frame([0x13, 5, 1, 0, 6, 3, 0, 0, 0, 1, 0xdf])
        precondition(Battery.modelName(k99) == "MCHOSE K99 V2")
        precondition(Battery.modelName(frame([0x13, 5, 1, 0, 6, 3, 0, 0, 0, 1, 0xfe])) == nil)

        let marked = frame([0x13, 0xca, 0, 0, 2, 80, 0x10])
        let markedReading = Battery.reading(marked, for: .sharedFA09, chargeRule: .byKeyboard)
        precondition(markedReading == .init(percent: 80, charging: true))
        precondition(Battery.reading(g75Full, for: .sharedFA09, chargeRule: .byKeyboard) == .init(percent: 100, charging: false))
        let fullOnAC = frame([0x13, 0x4a, 1, 0, 2, 100, 0x11])
        precondition(Battery.reading(fullOnAC, for: .sharedFA09, chargeRule: .byKeyboard) == .init(percent: 100, charging: false))

        let invalid = [Battery.Command.battery.bytes, Array(g75Full.dropLast()), g75Full + [0],
                       frame([0x13, 0x0a, 1, 0, 2, 50, 0x10]), frame([0x12, 0x4a, 1, 0, 2, 50, 0x10]),
                       frame([0x13, 0x4a, 1, 1, 2, 50, 0x10]), frame([0x13, 0x4a, 1, 0, 2, 0, 0]),
                       frame([0x13, 0x4a, 1, 0, 2, 101, 0]), frame([0x13, 0x4a, 1, 0, 2, 50, 0x20])]
        for report in invalid {
            precondition(Battery.reading(report, for: .sharedFA09, chargeRule: .byKeyboard) == nil)
        }
        precondition(Battery.reading(vgnUnplugged, for: .vgnV98ProV3, chargeRule: .vgnExternalPower)
                     == .init(percent: 99, charging: false))
        precondition(Battery.reading(vgnPlugged, for: .vgnV98ProV3, chargeRule: .vgnExternalPower)
                     == .init(percent: 99, charging: true))
        var corruptedVGN = vgnPlugged
        corruptedVGN[19] ^= 1
        precondition(Battery.reading(corruptedVGN, for: .vgnV98ProV3, chargeRule: .vgnExternalPower) == nil)
        precondition(Battery.reading(marked, for: .vgnV98ProV3, chargeRule: .vgnExternalPower) == nil)
    }

    private static func testPhysicalPolling() {
        let poller = Battery.Poller()
        let first = device(0x3554, 0xfa09, name: "2.4G Wireless Receiver", host: 11)
        let second = device(0x3554, 0xfa09, name: "2.4G Wireless Receiver", host: 12)
        var now: TimeInterval = 10
        var commands: [Battery.Command] = []
        let transfer: Battery.Transfer = { endpoint, command, matches in
            commands.append(command)
            precondition(endpoint == VendorHID.Endpoint(usagePage: 0xff02, usage: 2, inputSize: 20, outputSize: 20))
            precondition(!matches(command.bytes))
            let reply: [UInt8]
            switch command {
            case .identity: reply = g75Identity
            case .battery: reply = g75Full
            }
            precondition(matches(reply))
            return reply
        }
        let sample = poller.samples(for: first, clock: { now }, endpointReady: { $0 == .sharedFA09 }) { endpoint, command, matches in
            if command == .identity {
                precondition(poller.samples(for: first, clock: { now }, endpointReady: unexpectedOpen, transfer: unexpectedTransfer) == nil)
                now += 2
            }
            return try transfer(endpoint, command, matches)
        }?.first
        precondition(sample?.name == "MCHOSE G75 Pro" && sample?.reading == 100 && sample?.precision == .reportedPercent)
        precondition(sample?.id == "by-11" && sample?.category == .keyboard && sample?.connection == "2.4 GHz · USB")
        precondition(commands == [.identity, .battery])

        now = 311
        let cached = poller.samples(for: first, clock: { now }, endpointReady: unexpectedOpen, transfer: unexpectedTransfer)?.first
        precondition(cached == sample)
        let other = poller.samples(for: second, clock: { now }, endpointReady: { _ in true }, transfer: transfer)?.first
        precondition(other?.id == "by-12" && other?.reading == 100)
        precondition(commands == [.identity, .battery, .identity, .battery])

        now = 312
        let timeout = poller.samples(for: first, clock: { now }, endpointReady: { _ in true }) { _, command, _ in
            precondition(command == .battery, "a successful identity is cached per physical receiver")
            throw VendorHID.Failure.timeout
        }?.first
        precondition(timeout?.name == "MCHOSE G75 Pro" && timeout?.reading == nil && timeout?.detail == "protocol.timeout")
        now = 313
        precondition(poller.samples(for: first, clock: { now }, endpointReady: unexpectedOpen, transfer: unexpectedTransfer)?.first == timeout)
    }

    private static func testReceiverIdentification() {
        let poller = Battery.Poller()
        let unknown = frame([0x13, 5, 1, 0, 6, 0x7f, 0, 0, 0, 0, 1])
        let output = frame([0x13, 0x4a, 1, 0, 2, 57, 0x10])
        let generic = device(0x3554, 0xfa09, name: "2.4G Wireless Receiver", host: 21)
        let neutral = poller.samples(for: generic, clock: { 0 }, endpointReady: { _ in true }) { _, command, matches in
            let report = command == .identity ? unknown : output
            precondition(matches(report))
            return report
        }?.first
        precondition(neutral?.name == "2.4 GHz Wireless Keyboard" && neutral?.reading == 57 && neutral?.charging == false)

        let aulaModels = [(0xfa09, "AULA F75"), (0xfa09, "AULA F87 Pro"), (0xfb40, "AULA F75 Max")]
        for (index, (pid, name)) in aulaModels.enumerated() {
            let aula = device(0x3554, pid, name: name, host: UInt64(40 + index))
            let sample = poller.samples(for: aula, clock: { 0 }, endpointReady: { _ in true }) { _, command, matches in
                precondition(command == .battery && matches(output))
                return output
            }?.first
            precondition(sample?.name == name && sample?.reading == 57 && sample?.charging == true)
        }

        let required = device(0x41e4, 0x2001, name: "MCHOSE 2.4G Wireless", host: 32)
        let rejected = poller.samples(for: required, clock: { 0 }, endpointReady: { $0 == .mchose2001 }) { _, command, matches in
            precondition(command == .identity && matches(unknown), "unknown firmware must never receive 4A on this route")
            return unknown
        }
        precondition(rejected == nil)
        precondition(poller.samples(for: required, clock: { 300 }, endpointReady: { _ in true }, transfer: unexpectedTransfer) == nil)

        let markerRoute = device(0x41e4, 0x2004, name: "MCHOSE 2.4G Wireless", host: 33)
        precondition(poller.samples(for: markerRoute, clock: { 0 }, endpointReady: { _ in false }, transfer: unexpectedTransfer) == nil)
        let confirmed = poller.samples(for: markerRoute, clock: { 300 }, endpointReady: { $0 == .mchose2004 }) { endpoint, command, matches in
            precondition(endpoint.interfaceNumber == 1)
            let report = command == .identity ? g75Identity : output
            precondition(matches(report))
            return report
        }?.first
        precondition(confirmed?.name == "MCHOSE G75 Pro" && confirmed?.reading == 57 && confirmed?.charging == true)
    }

    private static func testVGN() {
        let poller = Battery.Poller()
        let models = [(0x258a, 0x024f, "VGN V98 Pro V3"), (0x258a, 0x027f, "VGN V98 Pro V3"),
                      (0x258a, 0x027b, "VGN V87 V2"), (0x391d, 0x2a01, "VGN N75 V2"), (0x391d, 0x2a02, "VGN V108")]
        for (vendor, product, name) in models {
            let vgn = device(vendor, product, name: nil)
            let sample = poller.samples(for: vgn, clock: { 0 }, endpointReady: { $0.checksummed }) { _, command, matches in
                precondition(command == .battery && matches(vgnPlugged))
                return vgnPlugged
            }?.first
            precondition(sample?.reading == 99 && sample?.name == name)
            precondition(sample?.charging == (product == 0x024f))
            precondition(sample?.detail == (product == 0x024f ? "protocol.usbPower" : "protocol.reported"))
        }
    }

    private static func testNoUnexpectedHID() {
        let poller = Battery.Poller()
        let unsupported = [device(0x05ac, 0x024f, name: "2.4G Wireless Receiver"),
                           device(0x05ac, 0x024f, name: "SONiX valkyrie-87"), device(0x05ac, 0x024f, name: "F108Pro Dongle"),
                           device(0x0c45, 0x800a), device(0x3554, 0x2001), device(0x41e4, 0xfa09), device(0x258a, 0x024e),
                           device(0x258a, 0x01bb), device(0x41e4, 0x2001, name: "MCHOSE G87")]
        for device in unsupported {
            precondition(poller.samples(for: device, clock: { 0 }, endpointReady: unexpectedOpen, transfer: unexpectedTransfer) == nil)
        }
        let endpoint = Battery.Route.sharedFB40.endpoint
        let mismatches = [(0xff02, 2, 17, 17), (0xff02, 2, 64, 64), (0xff02, 1, 20, 20),
                          (0xff04, 2, 20, 20), (0xff60, 0x61, 33, 33), (0xff02, 2, 20, 19)]
        for (page, usage, input, output) in mismatches {
            precondition(!endpoint.matches(usagePage: page, usage: usage, interfaceNumber: 1, inputSize: input,
                                           outputSize: output, featureSize: nil))
        }
    }

    private static func unexpectedOpen(_: Battery.Route) -> Bool {
        preconditionFailure("the receive path must not select hardware")
    }

    private static func unexpectedTransfer(_: VendorHID.Endpoint, _: Battery.Command, _: ([UInt8]) -> Bool) throws -> [UInt8] {
        preconditionFailure("the receive path must not send a report")
    }

    private static func frame(_ prefix: [UInt8], trailer: UInt8 = 0) -> [UInt8] {
        prefix + Array(repeating: 0, count: 19 - prefix.count) + [trailer]
    }

    private static func device(_ vendor: Int, _ product: Int, name: String? = nil, host: UInt64 = 1) -> VendorUSBDevice {
        .init(vendor: vendor, product: product, hostID: host, productName: name, id: "by-\(host)", connection: "USB")
    }
}
