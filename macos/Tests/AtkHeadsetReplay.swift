import Darwin
import Foundation

enum AtkHeadsetReplay {
    private typealias Driver = AtkHeadsetBattery

    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    static func run() throws {
        try identityGates()
        try serialFrames()
        try serialTransport()
        try hidDescriptor()
        try hidReplies()
    }

    private static func identityGates() throws {
        let serial = Driver.model(vendor: 0x373B, product: 0x1204)
        let hid = Driver.model(vendor: 0x373B, product: 0x1262)
        try expect(serial?.route == .ultraSerial && hid?.route == .ultimateHID,
                   "ATK USB reads lost their exact hardware gates")
        for product in [0x11CA, 0x11CB, 0x1203, 0x12D3, 0x12D4, 0x12D6] {
            let model = Driver.model(vendor: 0x373B, product: product)
            let row = Driver.samples(for: device(product))?.first
            try expect(model?.route == .identified && row?.reading == nil && row?.detail == "protocol.atkN9Unverified",
                       "Unverified ATK hardware was polled or lost its status")
        }
        for product in [0x1205, 0x1261, 0x12D5, 0x1258, 0x1278] {
            try expect(Driver.model(vendor: 0x373B, product: product) == nil, "Unrelated ATK USB identity was claimed")
        }
        try expect(Driver.model(vendor: 0x373C, product: 0x1204) == nil, "ATK VID guard failed")
        try expect(Driver.isCallout("/dev/cu.usbmodem1106") && !Driver.isCallout("/dev/tty.usbmodem1106")
                   && !Driver.isCallout("/dev/cu.usbmodem../disk3") && !Driver.isCallout("/dev/cu.usbserial")
                   && Driver.isCDCControl(number: 5, class: 2, subclass: 2)
                   && !Driver.isCDCControl(number: 3, class: 2, subclass: 2)
                   && !Driver.isCDCControl(number: 5, class: 3, subclass: 2),
                   "ATK serial path or CDC interface selection changed")
    }

    private static func serialFrames() throws {
        let query = Driver.SerialQuery.link
        let battery = Driver.SerialQuery.battery
        for (command, subcode) in [(query, UInt8(4)), (battery, UInt8(3))] {
            try expect(command.request == [2, 0, subcode] + Array(repeating: 0, count: 60),
                       "ATK serial query wire bytes or safe short-packet width changed")
        }
        let online = serialReply(4, value: 1)
        let battery50 = serialReply(3, value: 0x32)
        var frames = Driver.SerialResponse()
        let prefix = [UInt8(0xE1)] + serialReply(0x82, value: 1) + online.prefix(11)
        let partial = frames.append(prefix, to: .link)
        let linked = frames.append(Array(online.dropFirst(11)), to: .link)
        try expect(partial == nil && linked == 1, "ATK CDC parser lost alignment across fragmented event frames")

        frames = Driver.SerialResponse()
        var malformed = battery50
        malformed[3] = 1
        let incorrect = frames.append(query.request + malformed + online, to: .battery)
        let captured = frames.append(battery50, to: .battery)
        try expect(incorrect == nil && captured == 50, "ATK CDC accepted wrong, echoed or error frames")

        for (link, raw, expected, queries) in [
            (UInt8(1), UInt8(0x32), Driver.Reading.level(50, .unknown), [Driver.SerialQuery.link, .battery]),
            (1, 0x80 | 70, .level(70, .unknown), [.link, .battery]),
            (0, 100, .offline, [.link])
        ] {
            var sent: [Driver.SerialQuery] = []
            let reading = Driver.serialReading { command in
                sent.append(command)
                return command == .link ? link : raw
            }
            try expect(reading == expected && sent == queries,
                       "ATK CDC bypassed the link gate or assumed charging")
        }
        for invalid: UInt8 in [0, 0x80, 101, 0xFF] {
            let reading = Driver.serialReading { $0 == .link ? 1 : invalid }
            try expect(reading == nil, "ATK CDC accepted an unavailable or out-of-range level")
        }
    }

    private static func serialTransport() throws {
        var fds = [Int32](repeating: -1, count: 2)
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0 else {
            throw Failure(description: "Could not create ATK test stream")
        }
        defer { fds.forEach { _ = Darwin.close($0) } }
        let peerBytes = serialReply(3, value: 0x32)
        let sent = peerBytes.withUnsafeBytes { Darwin.write(fds[1], $0.baseAddress, $0.count) }
        try expect(sent == peerBytes.count, "Could not queue the ATK test reply")
        let value = try Driver.serialExchange(fd: fds[0], query: .battery, timeout: 0.25)
        var request = [UInt8](repeating: 0, count: 128)
        let length = request.withUnsafeMutableBytes { Darwin.read(fds[1], $0.baseAddress, $0.count) }
        try expect(value == 50 && length == 63 && Array(request.prefix(length)) == Driver.SerialQuery.battery.request,
                   "ATK serial I/O changed the packet or accepted an invalid reply")
        do {
            _ = try Driver.serialExchange(fd: fds[0], query: .link, timeout: 0.02)
            throw Failure(description: "A silent ATK stream returned a battery reading")
        } catch let error as LocalizedError {
            try expect(error.errorDescription == "protocol.timeout", "ATK serial timeout changed")
        }
    }

    private static func hidDescriptor() throws {
        let constantOutput: [UInt8] = [
            0x06, 0x90, 0xFF, 0x09, 0x01, 0xA1, 0x01, // FF90:0001 Application
            0x85, 0x55, 0x75, 0x08, 0x95, 0x3F, 0x81, 0x02, // Input 55: 63 payload bytes
            0x91, 0x01, 0xC0 // Constant Output 55 uses the same size
        ]
        try expect(Driver.hidDescriptorInputSize(constantOutput) == 64, "ATK constant output proof was lost")
        var smallerInput = constantOutput
        smallerInput[12] = 21
        smallerInput.insert(contentsOf: [0x95, 0x3F], at: 15)
        try expect(Driver.hidDescriptorInputSize(smallerInput) == 22, "ATK accepted size no longer follows descriptor")
        for (index, value) in [(1, UInt8(0x82)), (4, 2), (8, 0x56), (12, 20)] {
            var modified = constantOutput
            modified[index] = value
            try expect(Driver.hidDescriptorInputSize(modified) == nil, "ATK accepted wrong page, usage, ID or width")
        }
        try expect(Driver.hidDescriptorInputSize(Array(constantOutput.dropLast())) == nil
                   && Driver.hidDescriptorInputSize(constantOutput + constantOutput) == nil
                   && !Driver.hidEndpoint.matches(usagePage: 0xFF90, usage: 1, interfaceNumber: 2,
                                                   inputSize: 64, outputSize: 64, featureSize: nil),
                   "ATK accepted a malformed, duplicate or wrong-interface descriptor")
    }

    private static func hidReplies() throws {
        try expect(Driver.hidRequest == pad([0x55, 0x65, 1]), "ATK V2 request is not the single battery GET")
        // Ultimate capture published with the ferloom driver.
        let captured = pad([0x55, 0x65, 0x64, 0x02, 0x02, 0, 0, 0x04])
        try expect(Driver.hidReading(captured, size: 64) == .level(100, .discharging)
                   && Driver.hidReading(pad([0x55, 0x65, 42, 3]), size: 64) == .level(42, .charging)
                   && Driver.hidReading(pad([0x55, 0x65, 100, 4]), size: 64) == .level(100, .full),
                   "ATK V2 level or charge state did not match the report")
        try expect(Driver.hidReading(pad([0x55, 0x65, 90, 0x1A]), size: 64) == .offline
                   && Driver.hidReading(pad([0x55, 0x0A, 1]), size: 64) == .offline
                   && Driver.hidReading(pad([0x55, 0x0A, 0]), size: 64) == nil
                   && Driver.hidReading(pad([0x55, 0x65, 0, 0x04]), size: 64) == nil
                   && Driver.hidReading(pad([0x55, 0x65, 101, 2]), size: 64) == nil
                   && Driver.hidReading(Driver.hidRequest, size: 64) == nil
                   && Driver.hidReading(Array(captured.prefix(22)), size: 64) == nil,
                   "ATK V2 accepted stale, conflicting, malformed or unrelated reports")
    }

    private static func serialReply(_ subcommand: UInt8, value: UInt8) -> [UInt8] {
        pad([4, 0, subcommand, 0, value])
    }

    private static func pad(_ bytes: [UInt8]) -> [UInt8] {
        bytes + Array(repeating: 0, count: 64 - bytes.count)
    }

    private static func device(_ product: Int) -> VendorUSBDevice {
        VendorUSBDevice(vendor: 0x373B, product: product, hostID: 1204, productName: nil,
                        id: "atk-\(product)", connection: "USB")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw Failure(description: message) }
    }
}
