import Foundation

enum HyperXCloudCoreReplay {
    private typealias Driver = HyperXCloudCoreBattery

    // Windows owner's captures for 0951:173F, including the stale reading after power-off.
    private static let discharging = frame([0xFF, 0x12, 0x05, 0xFE, 0x0C, 0x04, 0x1F, 0x0B, 1,
                                            3, 5, 0x71, 0x0D, 0, 0, 3, 0x68, 0x10])
    private static let charging = frame([0xFF, 0x12, 0x05, 0xFE, 0x0C, 0x04, 0x1F, 0x0B, 1,
                                         5, 3, 0x5C, 0x10, 0xB8, 0, 3, 0x68, 0x10])
    private static let offline = frame([0xFF, 1, 0, 0xFE, 0x0C, 0x04, 0x1F, 0x0B, 1,
                                         3, 5, 0x34, 0x0D, 0, 0, 3, 0x68, 0x10])

    static func run() throws {
        let receiver = device(vendor: 0x0951, product: 0x173F, name: "HyperX Cloud Core Wireless HID")
        precondition(Driver.matches(receiver))
        let cable = device(vendor: 0x0951, product: 0x1740, name: nil)
        precondition(!Driver.matches(cable))
        precondition(!Driver.matches(device(vendor: 0x0951, product: 0x1740, name: receiver.productName)))
        let cableSamples = Driver.samples(for: cable)
        precondition(cableSamples?.count == 1)
        precondition(cableSamples?.first == DeviceSample(id: cable.id, name: "HyperX Cloud Core Wireless",
                                                        category: .headset, connection: "USB", percent: nil,
                                                        detail: "protocol.hyperxCloudCoreWiredUnverified", charging: false))
        precondition(Driver.samples(for: device(vendor: 0x03F0, product: 0x1740, name: nil)) == nil)
        precondition(!Driver.matches(device(vendor: 0x0951, product: 0x1713, name: receiver.productName)))
        precondition(!Driver.matches(device(vendor: 0x03F0, product: 0x173F, name: receiver.productName)))
        precondition(!Driver.matches(device(vendor: 0x0951, product: 0x173F, name: nil)))
        precondition(!Driver.matches(device(vendor: 0x0951, product: 0x173F, name: "HyperX Cloud Stinger Core Wireless")))
        let endpoint = Driver.endpoint
        precondition(endpoint.matches(usagePage: 0xFF00, usage: 1, interfaceNumber: 3,
                                       inputSize: 64, outputSize: nil, featureSize: 64))
        precondition(!endpoint.matches(usagePage: 0xFF00, usage: 1, interfaceNumber: 2,
                                        inputSize: 64, outputSize: nil, featureSize: 64))
        precondition(!endpoint.matches(usagePage: 0xFFC0, usage: 1, interfaceNumber: 3,
                                        inputSize: 64, outputSize: nil, featureSize: 64))
        precondition(!endpoint.matches(usagePage: 0xFF00, usage: 1, interfaceNumber: 3,
                                        inputSize: 64, outputSize: nil, featureSize: 63))

        precondition(Driver.decode(discharging) == .voltage(millivolts: 3441, charging: false))
        precondition(Driver.decode(charging) == .voltage(millivolts: 4188, charging: true))
        precondition(Driver.decode(offline) == .idle)
        precondition(Driver.decode(Driver.request) == nil)
        precondition(Driver.decode(Array(discharging.dropLast())) == nil)
        precondition(Driver.decode(discharging + [0]) == nil)
        for corruptIndex in [0, 1, 2, 5, 7, 8, 9, 12] {
            var corrupted = discharging
            corrupted[corruptIndex] = 0x7F
            precondition(Driver.decode(corrupted) == nil)
        }

        let sample = Driver.sample(receiver, status: Driver.decode(charging))
        precondition(sample.percent == nil && sample.precision == nil && sample.batteryMillivolts == 4188)
        precondition(sample.charging && sample.detail == "protocol.batteryVoltage")
        let disconnected = Driver.sample(receiver, status: Driver.decode(offline))
        precondition(disconnected.batteryMillivolts == nil && disconnected.isUnlinked)
        try testExchange()
        print("PASS HyperX Cloud Core Wireless raw-voltage and link capture replay")
    }

    private static func testExchange() throws {
        var now: TimeInterval = 0
        var writes = 0
        var reads = 0
        let request = frame([0xFF, 0x07, 0, 0xFD, 4, 0x0C, 0xF1, 2, 1, 4, 0xF0, 0x0C])
        let live = try Driver.read(clock: { now }, wait: { now += $0 }, send: { report in
            precondition(report == request)
            writes += 1
        }, receive: {
            reads += 1
            switch reads {
            case 1: return offline
            case 2: return request
            case 3: throw VendorHID.Failure.invalidReport
            default: return discharging
            }
        })
        precondition(live == .voltage(millivolts: 3441, charging: false) && writes == 1 && reads == 4)
        now = 0
        reads = 0
        let idle = try Driver.read(clock: { now }, wait: { now += $0 }, send: { _ in writes += 1 }, receive: {
            reads += 1
            return offline
        })
        precondition(idle == .idle && writes == 2 && (2...14).contains(reads) && now <= 0.15)
        now = 0
        do {
            _ = try Driver.read(clock: { now }, wait: { now += $0 }, send: { _ in writes += 1 }, receive: { request })
            preconditionFailure("request echo became a live response")
        } catch VendorHID.Failure.timeout {
            precondition(writes == 3)
        }
    }

    private static func device(vendor: Int, product: Int, name: String?) -> VendorUSBDevice {
        .init(vendor: vendor, product: product, hostID: 1, productName: name, id: "test", connection: "USB")
    }

    private static func frame(_ prefix: [UInt8]) -> [UInt8] {
        prefix + Array(repeating: 0, count: 64 - prefix.count)
    }
}
