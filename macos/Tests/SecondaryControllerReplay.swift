import Foundation

enum SecondaryControllerReplay {
    static func run() throws {
        testEndpoints()
        try testUltimateReceiver()
        testGameSir()
        print("PASS 8BitDo receiver identity gate and GameSir G7 Pro 8K battery status fixtures")
    }

    private static func testEndpoints() {
        typealias Model = SecondaryControllerBattery.Model
        precondition(SecondaryControllerBattery.model(vendor: 0x2DC8, product: 0x310B) == .eightBitDoXInput)
        precondition(SecondaryControllerBattery.model(vendor: 0x3537, product: 0x10C5) == .g7Pro8KWired)
        precondition(SecondaryControllerBattery.model(vendor: 0x3537, product: 0x10C6) == .g7Pro8KReceiver)
        precondition(SecondaryControllerBattery.model(vendor: 0x3537, product: 0x10C7) == nil)
        precondition(SecondaryControllerBattery.model(vendor: 0x045E, product: 0x310B) == nil)
        precondition(Model.eightBitDoXInput.endpoint.matches(usagePage: 0xFF7A, usage: 1, interfaceNumber: 1,
                                                            inputSize: 64, outputSize: 64, featureSize: 0))
        precondition(!Model.eightBitDoXInput.endpoint.matches(usagePage: 0x0001, usage: 5, interfaceNumber: 0,
                                                             inputSize: 64, outputSize: 64, featureSize: 0))
        precondition(Model.g7Pro8KReceiver.endpoint.matches(usagePage: 0xFFF0, usage: 0x0040, interfaceNumber: 1,
                                                            inputSize: 64, outputSize: 64, featureSize: 0))
        precondition(!Model.g7Pro8KReceiver.endpoint.matches(usagePage: 0xFFF0, usage: 0x0040, interfaceNumber: 1,
                                                             inputSize: 64, outputSize: 32, featureSize: 0))
    }

    private static func testUltimateReceiver() throws {
        typealias Battery = SecondaryControllerBattery
        let identityRequest: [UInt8] = [0x81, 0x04, 0x00, 0x01] + Array(repeating: 0, count: 60)
        let levelRequest: [UInt8] = [0x81, 0x04, 0x21, 0x01, 0, 0, 0x06] + Array(repeating: 0, count: 57)
        var identity: [UInt8] = [0x02, 0x04, 0x04, 0x00, 0x00, 0x01] + Array(repeating: 0, count: 58)
        identity[22] = 0x13
        identity[23] = 0x60
        var level: [UInt8] = [0x02, 0x04, 0x04, 0x00, 0x21, 0x01] + Array(repeating: 0, count: 58)
        level[18] = 55
        var requests: [[UInt8]] = []
        let reading = try Battery.readUltimate { request, matching in
            requests.append(request)
            let reply = request == identityRequest ? identity : level
            precondition(matching(reply))
            return reply
        }
        precondition(reading == .init(endpoint: .receiver, percent: 55))
        precondition(requests == [identityRequest, levelRequest])
        precondition(Battery.ultimateLevel(identity) == nil)
        precondition(Battery.ultimateIdentity(level) == nil)
        precondition(Battery.ultimateLevel(Array(level.dropLast())) == nil)

        // An unlinked receiver lacks a battery reply. A cable or unknown device never gets queried.
        let offline = try Battery.readUltimate { request, _ in
            if request == identityRequest { return identity }
            throw VendorHID.Failure.timeout
        }
        precondition(offline == .init(endpoint: .receiver, percent: nil))
        for kind: (UInt8, Battery.UltimateEndpoint?) in [(0x12, .cable), (0x15, nil)] {
            identity[22] = kind.0
            let other = try Battery.readUltimate { request, matching in
                precondition(request == identityRequest && matching(identity))
                return identity
            }
            precondition(other == .init(endpoint: kind.1, percent: nil))
        }
        for invalid: UInt8 in [0, 101, 0xFF] {
            level[18] = invalid
            precondition(Battery.ultimateLevel(level) == nil)
        }
    }

    private static func testGameSir() {
        typealias Battery = SecondaryControllerBattery
        let request: [UInt8] = [0x0F, 0x0B] + Array(repeating: 0, count: 62)
        precondition(Battery.g7ReadCurrentProfile() == request)
        var reply: [UInt8] = [0x12] + Array(repeating: 0, count: 63)
        precondition(Battery.g7Level(reply) == nil)
        reply.replaceSubrange(1...4, with: [0x80, 0x80, 0x80, 0x80])
        reply[36] = 96
        precondition(Battery.g7Level(reply) == .init(percent: 96, charging: false))
        reply[35] = 1
        precondition(Battery.g7Level(reply) == .init(percent: 96, charging: true))
        reply[35] = 2
        precondition(Battery.g7Level(reply) == .init(percent: 96, charging: nil))
        precondition(Battery.g7Level(Array(reply.dropLast())) == nil)
        reply[36] = 101
        precondition(Battery.g7Level(reply) == nil)
        reply[36] = 96
        reply[0] = 0x10
        precondition(Battery.g7Level(reply) == nil)
    }
}
