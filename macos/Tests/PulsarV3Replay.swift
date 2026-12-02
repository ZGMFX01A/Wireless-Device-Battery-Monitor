import Foundation

enum PulsarV3Replay {
    private typealias Driver = PulsarV3Battery
    private static let idle = padded([])
    private static let batteryGet = padded([0, 0x08, 0x81, 1], checksum: 0x8A)
    private static let powerGet = padded([0, 0x08, 0x83, 1], checksum: 0x8C)
    private static let pairedMouseGet = padded([0, 0x01, 0x84, 4], checksum: 0x89)

    static func run() throws {
        endpoints()
        try capturedEightK()
        try oneKIdentityAndPower()
        try invalidOrStaleResponse()
        try wiredAndAbsent()
        print("PASS Pulsar X2 V3/eS Sonix GET, stale and busy receiver detection, wired and shared dongle modes")
    }

    private static func endpoints() {
        for pid in [0x3402, 0x3406, 0x5402, 0x5403] {
            precondition(Driver.model(vendor: 0x3710, product: pid) != nil)
        }
        for pid in [0x3401, 0x3409, 0x5404, 0x5406] {
            precondition(Driver.model(vendor: 0x3710, product: pid) == nil)
        }
        precondition(Driver.model(vendor: 0x3554, product: 0x5403) == nil)
        let endpoint = Driver.endpoint
        precondition(endpoint.matches(usagePage: 0xFFFF, usage: 1, interfaceNumber: 3,
                                      inputSize: nil, outputSize: nil, featureSize: 64))
        precondition(!endpoint.matches(usagePage: 0xFFFF, usage: 1, interfaceNumber: 2,
                                       inputSize: nil, outputSize: nil, featureSize: 64))
        precondition(!endpoint.matches(usagePage: 0xFFFF, usage: 1, interfaceNumber: 3,
                                       inputSize: nil, outputSize: nil, featureSize: 65))
        precondition(!endpoint.matches(usagePage: 0xFF00, usage: 1, interfaceNumber: 3,
                                       inputSize: nil, outputSize: nil, featureSize: 64))
    }

    private static func capturedEightK() throws {
        // HaloBattery #213 X2 V3 Mini: hidapi 00 is outside the payload.
        let capturedPrefix = padded([0x01, 0x08, 0x81, 0x01, 0x00, 0x00, 0x18])
        let pending = padded([0x02, 0x08, 0x81, 0x01])
        let unrelated = padded([0x01, 0x08, 0x83, 0x01, 0, 0, 90])
        let status = try replay(0x5403, replies: [capturedPrefix, capturedPrefix, unrelated, pending, capturedPrefix],
                                commands: [batteryGet])
        precondition(status == .battery(24, name: nil, usbPower: nil))
        let row = Driver.sample(device(0x5403), model: model(0x5403), status: status)
        precondition(row.name == "Pulsar Wireless Mouse" && row.category == .mouse && row.reading == 24)
        precondition(row.precision == .reportedPercent && row.connection == "2.4 GHz · USB")
    }

    private static func oneKIdentityAndPower() throws {
        let oldPending = padded([0x02, 0x01, 0x84, 0x04])
        let battery = padded([0x01, 0x08, 0x81, 0x01, 0, 0, 53])
        let power = padded([0x01, 0x08, 0x83, 0x01, 0, 0, 1])
        let identity = padded([0x01, 0x01, 0x84, 0x04, 0, 0, 0x10, 0x37, 0x02, 0x34])
        let status = try replay(0x5402, replies: [oldPending, idle, battery, battery, power, power, identity],
                                commands: [batteryGet, powerGet, pairedMouseGet])
        precondition(status == .battery(53, name: "Pulsar X2 V3", usbPower: true))
        let row = Driver.sample(device(0x5402), model: model(0x5402), status: status)
        precondition(row.detail == "protocol.usbPower" && !row.charging)

        let unknownMouse = padded([0x01, 0x01, 0x84, 0x04, 0, 0, 0x10, 0x37, 0x09, 0x34])
        let unknown = try replay(0x5402, replies: [idle, battery, battery, power, power, unknownMouse],
                                 commands: [batteryGet, powerGet, pairedMouseGet])
        precondition(unknown == .battery(53, name: nil, usbPower: true))
    }

    private static func invalidOrStaleResponse() throws {
        let pending = padded([0x02, 0x08, 0x81, 0x01])
        let busy = try replay(0x5402, replies: Array(repeating: pending, count: 7), commands: [])
        precondition(busy == nil)
        let stale = padded([0x01, 0x08, 0x81, 0x01, 0, 0, 59])
        let repeated = try replay(0x5403, replies: Array(repeating: stale, count: 17), commands: [batteryGet])
        precondition(repeated == nil)
        let disconnected = padded([0x05, 0x08, 0x81, 0x01])
        for pid in [0x5402, 0x5403] {
            let cached = try replay(pid, replies: Array(repeating: disconnected, count: 17), commands: [batteryGet])
            precondition(cached == nil, "a cached disconnect does not establish the current link state")
        }
        let freshDisconnect = try replay(0x5403, replies: [disconnected, pending]
            + Array(repeating: disconnected, count: 15), commands: [batteryGet])
        precondition(freshDisconnect == .unlinked)
        let truncated = Array(stale.prefix(7))
        let good = try replay(0x5403, replies: [idle, truncated, stale], commands: [batteryGet])
        precondition(good == .battery(59, name: nil, usbPower: nil))
        let outOfRange = padded([0x01, 0x08, 0x81, 0x01, 0, 0, 101])
        let invalid = try replay(0x5403, replies: [idle, outOfRange], commands: [batteryGet])
        precondition(invalid == nil)
    }

    private static func wiredAndAbsent() throws {
        let zero = padded([0x01, 0x08, 0x81, 0x01, 0, 0, 0])
        for pid in [0x3402, 0x3406] {
            let status = try replay(pid, replies: [idle, zero], commands: [batteryGet])
            precondition(status == .battery(0, name: nil, usbPower: nil))
            let row = Driver.sample(device(pid), model: model(pid), status: status)
            precondition(row.name == model(pid).name && row.connection == "USB" && row.reading == 0)
            precondition(!row.charging && row.detail == "protocol.chargeUnknown")
        }
        let asleep = padded([0x05, 0x08, 0x81, 0x01])
        let off = try replay(0x5402, replies: [idle, asleep], commands: [batteryGet])
        precondition(off == .unlinked)
        let empty = try replay(0x5403, replies: [idle, zero], commands: [batteryGet])
        precondition(empty == .unlinked)
        let unlinked = Driver.sample(device(0x5403), model: model(0x5403), status: empty)
        precondition(unlinked.detail == "protocol.receiverUnlinked" && unlinked.reading == nil && unlinked.category == .receiver)
    }

    private static func replay(_ pid: Int, replies: [[UInt8]], commands: [[UInt8]]) throws -> Driver.Status? {
        var replies = ArraySlice(replies)
        var commands = ArraySlice(commands)
        let result = try Driver.read(model: model(pid), send: { report in
            precondition(commands.popFirst() == report, "unexpected Pulsar feature report")
        }, receive: {
            guard let frame = replies.popFirst() else { throw VendorHID.Failure.timeout }
            return frame
        }, wait: {})
        precondition(replies.isEmpty && commands.isEmpty)
        return result
    }

    private static func model(_ pid: Int) -> Driver.Model {
        Driver.model(vendor: 0x3710, product: pid)!
    }

    private static func device(_ pid: Int) -> VendorUSBDevice {
        .init(vendor: 0x3710, product: pid, hostID: 1, productName: nil, id: "pulsar-fixture", connection: "USB")
    }

    private static func padded(_ prefix: [UInt8], checksum: UInt8 = 0) -> [UInt8] {
        prefix + Array(repeating: 0, count: 62 - prefix.count) + [checksum, 0]
    }
}
