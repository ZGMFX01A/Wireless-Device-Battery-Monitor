import Foundation

enum AulaHFDKeyboardReplay {
    static func run() throws {
        try testFrames()
        try testV2CFrames()
        testIdentityAndPolling()
        testRevokedRead()
        print("PASS AULA HFD 32-/64-byte status pages, exact interfaces, captured percentages, consent and polling limits")
    }

    private static func testRevokedRead() {
        typealias HFD = AulaHFDKeyboardBattery
        let permission = ProbePermission()
        let poller = HFD.Poller()
        let device = VendorUSBDevice(vendor: 0x0C45, product: 0xFEFE, hostID: 4,
                                     productName: "MINI 60 HE PRO Dongle", id: "mini-60", connection: "USB")
        var now: TimeInterval = 10
        permission.setAllowed(true)
        let revoked = poller.samples(for: device, mayQuery: permission.makeCheck(), clock: { now }) { _ in
            permission.setAllowed(false)
            permission.setAllowed(true)
            return 76
        }
        precondition(revoked == nil)
        precondition(poller.samples(for: device, mayQuery: permission.makeCheck(), clock: { now }) { _ in
            preconditionFailure("cooldown after revoked query")
        } == nil)
        now += HFD.pollInterval
        precondition(poller.samples(for: device, mayQuery: permission.makeCheck(), clock: { now }) { _ in 48 }?.first?.percent == 48)
        permission.setAllowed(false)
        permission.setAllowed(true)
        precondition(poller.samples(for: device, mayQuery: permission.makeCheck(), clock: { now }) { _ in
            preconditionFailure("new consent must honor cooldown")
        } == nil)
    }

    private static func testFrames() throws {
        typealias HFD = AulaHFDKeyboardBattery
        // Public F87ProV2D listen capture, MyFinder upstream-protocols.md (48%).
        let captured: [UInt8] = [
            0x55, 0x10, 0x18, 0, 0, 0, 0, 0, 0, 0, 0, 0x12, 0xA6, 0x38, 0x11, 0x27,
            0x66, 1, 0, 0, 0x66, 1, 0, 0, 2, 0x30, 0, 0, 0, 0, 0, 0
        ]
        func decode(_ report: [UInt8]) -> Int? { HFD.decode(report, model: .f87) }
        precondition(decode(captured) == 48)
        var anotherPage = captured
        anotherPage[3] = 0x18
        precondition(decode(anotherPage) == nil)
        var anotherPageHighByte = captured
        anotherPageHighByte[4] = 1
        precondition(decode(anotherPageHighByte) == nil)
        var sleeping = HFD.Model.f87.request
        sleeping[0] = 0x55
        precondition(decode(sleeping) == nil)
        var outOfRange = captured
        outOfRange[25] = 101
        precondition(decode(outOfRange) == nil)
        precondition(decode(Array(captured.dropLast())) == nil)
        precondition(decode([0] + captured) == nil)
        precondition(decode(HFD.Model.f87.request) == nil)

        var writes = 0
        let expected = [UInt8]([0xAA, 0x10, 0x18, 0]) + Array(repeating: 0, count: 28)
        let result = try HFD.query(model: .f87, mayQuery: { true }, send: { frame in
            precondition(frame == expected)
            writes += 1
        }, receive: { accepts in
            precondition(accepts(captured) && accepts(sleeping))
            precondition(!accepts(anotherPage) && !accepts(outOfRange) && !accepts(expected))
            return captured
        })
        precondition(result == 48 && writes == 1)
        let denied = try HFD.query(model: .f87, mayQuery: { false }, send: { _ in preconditionFailure("disabled write") },
                                   receive: { _ in preconditionFailure("disabled receive") })
        precondition(denied == nil)
        do {
            _ = try HFD.query(model: .f87, mayQuery: { true }, send: { _ in writes += 1 }, receive: { _ in
                throw VendorHID.Failure.timeout
            })
            preconditionFailure("missing read timeout")
        } catch VendorHID.Failure.timeout {
            precondition(writes == 2)
        }
    }

    private static func testV2CFrames() throws {
        typealias HFD = AulaHFDKeyboardBattery
        // Captured prefixes from myfinder-device-battery #1325. The unpublished tails are zero-filled.
        let widePrefix: [UInt8] = [
            0x55, 0x10, 0x38, 0, 0, 0, 1, 0, 0, 0, 0, 0x12, 0xA6, 0x38, 0x12, 0x27,
            0x66, 1, 0, 0, 0x66, 1, 0x0C, 0x11, 0x0A, 0x10
        ]
        let compactPrefix: [UInt8] = [
            0x55, 0x10, 0x18, 0, 0, 0, 0, 0, 0, 0, 0, 0x12, 0xA6, 0x38, 0x12, 0x27,
            0x66, 1, 0, 0, 0x66, 1, 0, 0, 2, 0x64
        ]
        let wide = widePrefix + Array(repeating: 0, count: 64 - widePrefix.count)
        let compact = compactPrefix + Array(repeating: 0, count: 32 - compactPrefix.count)
        for (model, report, otherReport, expected, requestPrefix): (HFD.Model, [UInt8], [UInt8], Int, [UInt8]) in [
            (.f87cWide, wide, compact, 16, [0xAA, 0x10, 0x38, 0, 0, 0, 1]),
            (.f87cCompact, compact, wide, 100, [0xAA, 0x10, 0x18, 0])
        ] {
            var differentBoard = report
            differentBoard[14] = 0x11
            var badAddress = report
            badAddress[4] = 1
            var sleeping = report
            sleeping[25] = 0
            var invalid = report
            invalid[25] = 101
            var requests = 0
            let result = try HFD.query(model: model, mayQuery: { true }, send: { command in
                precondition(command == requestPrefix + Array(repeating: 0, count: report.count - requestPrefix.count))
                requests += 1
            }, receive: { accepts in
                precondition(accepts(report) && accepts(sleeping) && !accepts(model.request))
                for candidate in [differentBoard, otherReport, badAddress, invalid, Array(report.dropLast()), [0] + report] {
                    precondition(!accepts(candidate))
                }
                return report
            })
            precondition(result == expected && requests == 1 && HFD.decode(sleeping, model: model) == nil)
        }
    }

    private static func testIdentityAndPolling() {
        typealias HFD = AulaHFDKeyboardBattery
        func device(_ host: UInt64, _ productName: String?, vendor: Int = 0x0C45, product: Int = 0xFEFE) -> VendorUSBDevice {
            .init(vendor: vendor, product: product, hostID: host, productName: productName,
                  id: "receiver-\(host)", connection: "USB")
        }
        let f87 = device(1, "AULA F87ProV2D Dongle")
        let mini = device(2, "MINI 60 HE Pro Dongle")
        let wide = device(1, "AULA F87ProV2C", vendor: 0x38A6, product: 0x2712)
        let compact = device(1, "AULA F87ProV2C Dongle", product: 0xFEFC)
        precondition(HFD.Model(device: f87) == .f87 && HFD.Model(device: mini) == .mini60)
        precondition(HFD.Model(device: wide) == .f87cWide && HFD.Model(device: compact) == .f87cCompact)
        for candidate in [device(1, nil), device(1, "2.4G Dongle"), device(1, "2.4G Wireless Receiver"),
                          device(1, "SONiX valkyrie-87", vendor: 0x05AC, product: 0x024F),
                          device(1, mini.productName, vendor: 0x05AC, product: 0x024F),
                          device(1, mini.productName, product: 0x800A), device(1, wide.productName, product: 0xFEFC),
                          device(1, compact.productName, vendor: 0x38A6, product: 0x2712)] {
            precondition(HFD.Model(device: candidate) == nil)
        }
        let endpoint = HFD.Model.f87.endpoint
        precondition(endpoint.matches(usagePage: 0xFF60, usage: 0x0061, interfaceNumber: 3,
                                      inputSize: 32, outputSize: 32, featureSize: 0))
        precondition(!endpoint.matches(usagePage: 0xFF60, usage: 0x0061, interfaceNumber: 3,
                                       inputSize: 33, outputSize: 33, featureSize: 0))
        precondition(!endpoint.matches(usagePage: 0xFF60, usage: 0x0061, interfaceNumber: 4,
                                       inputSize: 32, outputSize: 32, featureSize: 0))
        precondition(HFD.Model.f87cWide.endpoint.matches(usagePage: 0xFF68, usage: 0x0061, interfaceNumber: 2,
                                                       inputSize: 64, outputSize: 64, featureSize: nil))
        precondition(!HFD.Model.f87cWide.endpoint.matches(usagePage: 0xFF68, usage: 0x0061, interfaceNumber: 2,
                                                        inputSize: 64, outputSize: 4096, featureSize: nil))
        precondition(HFD.Model.f87cCompact.endpoint.matches(usagePage: 0xFF80, usage: 0x0001, interfaceNumber: 2,
                                                          inputSize: 32, outputSize: 32, featureSize: nil))
        precondition(!HFD.Model.f87cCompact.endpoint.matches(usagePage: 0xFF80, usage: 0x0001, interfaceNumber: 3,
                                                           inputSize: 32, outputSize: 32, featureSize: nil))

        let poller = HFD.Poller()
        var now: TimeInterval = 5
        var queries = 0
        func poll(_ candidate: VendorUSBDevice = f87, enabled: Bool = true, level: Int? = 48) -> [DeviceSample]? {
            poller.samples(for: candidate, mayQuery: { enabled }, clock: { now }) { _ in
                queries += 1
                return level
            }
        }
        precondition(poll(enabled: false) == nil && queries == 0)
        let first = poll()
        precondition(first?.first?.percent == 48 && first?.first?.compatibleOnly == true)
        precondition(first?.first?.detail == "protocol.chargeUnknown" && queries == 1)
        now += HFD.pollInterval - 1
        precondition(poll(level: 77) == first && queries == 1)
        precondition(poll(enabled: false) == nil && queries == 1)
        precondition(poll(mini, level: 76)?.first?.percent == 76 && queries == 2)
        now += 1
        precondition(poll(level: nil) == nil && queries == 3)
        precondition(poll(level: 48) == nil && queries == 3)
        precondition(poll(device(3, f87.productName))?.first?.percent == 48 && queries == 4)
        now += HFD.pollInterval
        precondition(poll(level: 44)?.first?.percent == 44 && queries == 5)
        precondition(poll(wide, level: 16)?.first?.probeRoute == .aulaHFDStatus64)
        precondition(poll(compact, level: 100)?.first?.probeRoute == .aulaHFDStatus32)
        precondition(queries == 7)
    }
}
