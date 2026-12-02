import Foundation

enum GameSirFlydigiReplay {
    static func run() {
        testEndpoints()
        testFlydigi()
        testNova()
        testCyclone()
        print("PASS GameSir and Flydigi vendor endpoints, status reports, checksum and offline guards")
    }

    private static func testEndpoints() {
        typealias Model = GameSirFlydigiBattery.Model
        let identities: [(Int, Int, Model)] = [
            (0x37D7, 0x2401, .vader5Pro), (0x37D7, 0x2501, .apex5), (0x3537, 0x1098, .novaReceiver),
            (0x3537, 0x100F, .nova2Lite), (0x3537, 0x100B, .cyclone2), (0x3537, 0x1053, .cyclone2)
        ]
        for (vendor, product, model) in identities {
            precondition(GameSirFlydigiBattery.model(vendor: vendor, product: product) == model)
            precondition(GameSirFlydigiBattery.model(vendor: 0x054C, product: product) == nil)
        }
        precondition(GameSirFlydigiBattery.model(vendor: 0x3537, product: 0x0575) == nil)
        precondition(GameSirFlydigiBattery.model(vendor: 0x3537, product: 0x1040) == nil)
        precondition(GameSirFlydigiBattery.model(vendor: 0x37D7, product: 0x2502) == nil)
        precondition(Model.vader5Pro.endpoint.matches(usagePage: 0xFFA0, usage: 1, interfaceNumber: 2,
                                                    inputSize: 32, outputSize: 32, featureSize: 0))
        precondition(!Model.vader5Pro.endpoint.matches(usagePage: 0xFFEF, usage: 0, interfaceNumber: 3,
                                                     inputSize: 64, outputSize: 64, featureSize: 64))
        precondition(Model.nova2Lite.endpoint.matches(usagePage: 0xFF7A, usage: 1, interfaceNumber: 2,
                                                    inputSize: 64, outputSize: 64, featureSize: nil))
        precondition(!Model.nova2Lite.endpoint.matches(usagePage: 0xFF7A, usage: 1, interfaceNumber: 1,
                                                     inputSize: 64, outputSize: 64, featureSize: nil))
        precondition(!Model.nova2Lite.endpoint.matches(usagePage: 0xFF7A, usage: 1, interfaceNumber: 2,
                                                     inputSize: 32, outputSize: 64, featureSize: nil))
        precondition(Model.cyclone2.endpoint.matches(usagePage: 0xFFF0, usage: 0x0040, interfaceNumber: 1,
                                                    inputSize: 64, outputSize: 64, featureSize: nil))
    }

    private static func testFlydigi() {
        let info: [UInt8] = [0x5A, 0xA5, 0x01, 0x02, 0x03]
        precondition(GameSirFlydigiBattery.request(for: .vader5Pro) == info + Array(repeating: 0, count: 27))
        precondition(GameSirFlydigiBattery.request(for: .apex5) == [0x03] + info + Array(repeating: 0, count: 26))

        // Synthetic packets based on the separate unnumbered and numbered captures.
        var vader: [UInt8] = [0x5A, 0xA5, 0x01, 0x01, 0, 130, 1] + Array(repeating: 0, count: 25)
        vader[11] = 0x05
        vader[31] = 0x8A
        let fullDischarging = GameSirFlydigiBattery.Reading(percent: 100, state: .battery)
        precondition(GameSirFlydigiBattery.decode(vader, model: .vader5Pro) == fullDischarging)
        vader[31] ^= 0x01
        precondition(GameSirFlydigiBattery.decode(vader, model: .vader5Pro) == nil)
        precondition(GameSirFlydigiBattery.decode(vader, model: .apex5) == nil)

        var apex: [UInt8] = [0x04, 0x5A, 0xA5, 0x01, 0x01, 0, 135, 1] + Array(repeating: 0, count: 24)
        apex[12] = 0x13
        let charging = GameSirFlydigiBattery.Reading(percent: 60, state: .charging)
        precondition(GameSirFlydigiBattery.decode(apex, model: .apex5) == charging)
        apex[12] = 0x25
        precondition(GameSirFlydigiBattery.decode(apex, model: .apex5) == .init(percent: 100, state: .full))
        for status: UInt8 in [0x06, 0x16, 0x35, 0xFF] {
            apex[12] = status
            precondition(GameSirFlydigiBattery.decode(apex, model: .apex5) == nil)
        }
        apex[12] = 0x03
        precondition(GameSirFlydigiBattery.decode(Array(apex.dropLast()), model: .apex5) == nil)
        apex[6] = 130
        precondition(GameSirFlydigiBattery.decode(apex, model: .apex5) == nil)
        apex[6] = 135
        apex[3] = 0xEF
        precondition(GameSirFlydigiBattery.decode(apex, model: .apex5) == nil)
    }

    private static func testNova() {
        let request: [UInt8] = [1, 1] + Array(repeating: 0, count: 62)
        precondition(GameSirFlydigiBattery.request(for: .novaReceiver) == request)
        precondition(GameSirFlydigiBattery.request(for: .nova2Lite) == request)
        var reply = [UInt8](repeating: 0, count: 64)
        reply[0] = 1
        precondition(GameSirFlydigiBattery.decode(reply, model: .novaReceiver) == nil)
        reply[2] = 0xAB
        reply[18] = 86
        precondition(GameSirFlydigiBattery.decode(reply, model: .novaReceiver) == .init(percent: 86, state: .battery))
        reply[18] = 0
        precondition(GameSirFlydigiBattery.decode(reply, model: .novaReceiver) == .init(percent: 0, state: .battery))
        reply[18] = 0xFF
        precondition(GameSirFlydigiBattery.decode(reply, model: .nova2Lite) == .init(percent: nil, state: .charging))
        reply[18] = 101
        precondition(GameSirFlydigiBattery.decode(reply, model: .nova2Lite) == nil)
        reply[18] = 72
        precondition(GameSirFlydigiBattery.decode([0] + reply, model: .nova2Lite) == nil)
        precondition(GameSirFlydigiBattery.decode(Array(reply.dropLast()), model: .nova2Lite) == nil)
        reply[0] = 0xF4
        precondition(GameSirFlydigiBattery.decode(reply, model: .nova2Lite) == nil)
    }

    private static func testCyclone() {
        precondition(GameSirFlydigiBattery.request(for: .cyclone2) == nil)
        var reply = [UInt8](repeating: 0, count: 64)
        reply[0] = 0x12
        precondition(GameSirFlydigiBattery.decode(reply, model: .cyclone2) == nil)
        reply.replaceSubrange(1...4, with: [0x80, 0x80, 0x80, 0x80])
        reply[36] = 86
        precondition(GameSirFlydigiBattery.decode(reply, model: .cyclone2) == .init(percent: 86, state: .battery))
        reply[35] = 1
        precondition(GameSirFlydigiBattery.decode(reply, model: .cyclone2) == .init(percent: 86, state: .usbPower))
        reply[35] = 0xFF
        precondition(GameSirFlydigiBattery.decode(reply, model: .cyclone2) == .init(percent: 86, state: .unknown))
        reply[36] = 0xFF
        precondition(GameSirFlydigiBattery.decode(reply, model: .cyclone2) == nil)
        reply[36] = 86
        reply[0] = 0x10
        precondition(GameSirFlydigiBattery.decode(reply, model: .cyclone2) == nil)
    }
}
