import Foundation

enum MchoseHeadsetReplay {
    static func run() {
        testScope()
        testFrames()
        testMCFrames()
        print("PASS MCHOSE V9 Pro and Turbo+ captures, V9 Pro 2 MC fixtures and exact endpoints")
    }

    private static func testScope() {
        typealias Headset = MchoseHeadsetBattery
        precondition(Headset.model(vendor: 0x291D, product: 0x385D, name: "MCHOSE V9 PRO") == .v9Pro)
        precondition(Headset.model(vendor: 0x3837, product: 0x600A, name: "MCHOSE V9 Turbo+") == .v9TurboPlus)
        precondition(Headset.model(vendor: 0x3837, product: 0x6011, name: "MCHOSE V9 Pro 2") == .v9Pro2)
        let unsupported: [(Int, Int, String?)] = [
            (0x291D, 0x385D, nil), (0x291D, 0x385D, "MCHOSE V9"),
            (0x291D, 0x385D, "MCHOSE G9 PRO"), (0x291D, 0x385D, "MCHOSE S9 PRO"),
            (0x3837, 0x6008, "MCHOSE V9 Turbo+"), (0x3837, 0x600D, "MCHOSE V9 Turbo"),
            (0x3837, 0x6013, "MCHOSE R9"), (0x3837, 0x1018, "MCHOSE A7 V3"),
            (0x3837, 0x6011, "MCHOSE V9 Pro"), (0x3837, 0x6013, "MCHOSE V9 Pro 2"), (0x3837, 0x6011, nil),
            (0x05AC, 0x024F, "MCHOSE V9 PRO")
        ]
        for (vendor, product, name) in unsupported {
            let device = VendorUSBDevice(vendor: vendor, product: product, hostID: 0, productName: name,
                                         id: "test", connection: "USB")
            precondition(Headset.samples(for: device) == nil)
        }

        let endpoint = Headset.endpoint
        precondition(endpoint.matches(usagePage: 0xFF90, usage: 1, interfaceNumber: 0,
                                      inputSize: 64, outputSize: 64, featureSize: 0))
        for page in [0x000B, 0x000C, 0xFF22, 0xFF82] {
            precondition(!endpoint.matches(usagePage: page, usage: 1, interfaceNumber: 0,
                                           inputSize: 64, outputSize: 64, featureSize: 0))
        }
        precondition(!endpoint.matches(usagePage: 0xFF90, usage: 1, interfaceNumber: 1,
                                       inputSize: 64, outputSize: 64, featureSize: 0))
        precondition(!endpoint.matches(usagePage: 0xFF90, usage: 1, interfaceNumber: 0,
                                       inputSize: 64, outputSize: 63, featureSize: 0))
        let mcEndpoint = Headset.mcEndpoint
        precondition(mcEndpoint.matches(usagePage: 0xFF07, usage: 0x0222, interfaceNumber: 3,
                                        inputSize: 64, outputSize: 64, featureSize: nil))
        precondition(!mcEndpoint.matches(usagePage: 0xFF07, usage: 0x0222, interfaceNumber: 2,
                                         inputSize: 64, outputSize: 64, featureSize: nil))

        // The C-Media output may consist of Constant data. It still occupies all 63 payload bytes.
        let descriptor: [UInt8] = [0x06, 0x90, 0xFF, 0x09, 0x01, 0xA1, 1, 0x85, 0x55,
                                   0x75, 8, 0x95, 63, 0x81, 2, 0x91, 3, 0xC0]
        precondition(AtkHeadsetBattery.hidDescriptorInputSize(descriptor) == 64)
        var badDescriptor = descriptor
        badDescriptor[8] = 0x54
        precondition(AtkHeadsetBattery.hidDescriptorInputSize(badDescriptor) == nil)
        precondition(AtkHeadsetBattery.hidDescriptorInputSize(descriptor + descriptor) == nil)
    }

    private static func testMCFrames() {
        typealias Headset = MchoseHeadsetBattery
        // MC responses synthesized from the documented M HUB frame layout.
        func reply(_ link: UInt8, _ battery: UInt8, checksum: Bool = false) -> [UInt8] {
            var body: [UInt8] = [0x55, 0xAA, 1, checksum ? 1 : 0, 3, 0, 1, 0x0B, link, battery]
            body.append(checksum ? body[3...].reduce(0, ^) : 0)
            return padded(body)
        }
        func decode(_ frame: [UInt8]) -> Headset.Reading? { Headset.decode(frame, model: .v9Pro2) }
        precondition(Headset.mcRequest == padded([0x55, 0xAA, 1, 0, 1, 0, 1, 0x0B, 0]))
        precondition(decode(Headset.mcRequest) == nil)
        precondition(decode(Headset.request) == nil)
        precondition(decode(reply(1, 0)) == .mcLevel(0, charging: false))
        precondition(decode(reply(1, 100)) == .mcLevel(100, charging: false))
        precondition(decode(reply(1, 0x80 | 49, checksum: true)) == .mcLevel(49, charging: true))
        precondition(decode(reply(0, 0x80 | 49, checksum: true)) == .unlinked)
        precondition(decode(reply(1, 101)) == nil)
        precondition(decode(Array(reply(1, 49).dropLast())) == nil)
        var bad = reply(1, 49, checksum: true)
        bad[10] ^= 1
        precondition(decode(bad) == nil)
        bad = reply(1, 49)
        bad[6] = 4
        bad[7] = 0x22
        precondition(decode(bad) == nil)
        bad = reply(1, 49)
        bad[4] = 57
        precondition(decode(bad) == nil)
    }

    private static func testFrames() {
        typealias Headset = MchoseHeadsetBattery
        let proCapture = padded([0x55, 0x65, 0x64, 0x02])
        let turboCapture = padded([0x55, 0x65, 0x50, 0x02])
        precondition(Headset.request == padded([0x55, 0x65, 1]))
        precondition(Headset.decode(proCapture, model: .v9Pro) == .level(100))
        precondition(Headset.decode(turboCapture, model: .v9TurboPlus) == .level(80))
        precondition(Headset.decode(padded([0x55, 0x65, 90, 0]), model: .v9Pro) == .externalPower)
        precondition(Headset.decode(padded([0x55, 0x65, 90, 3]), model: .v9Pro) == .charging)
        precondition(Headset.decode(padded([0x55, 0x65, 90, 3]), model: .v9TurboPlus) == nil)
        precondition(Headset.decode(padded([0x55, 0x65, 0, 0x1A]), model: .v9Pro) == .unlinked)
        precondition(Headset.decode(padded([0x55, 0x65, 0, 2]), model: .v9Pro) == nil)
        precondition(Headset.decode(padded([0x55, 0x65, 101, 2]), model: .v9Pro) == nil)
        precondition(Headset.decode(padded([0x55, 0x65, 100, 0xFF]), model: .v9Pro) == nil)
        precondition(Headset.decode(padded([0x55, 0x11, 0x64, 0x02]), model: .v9Pro) == nil)
        precondition(Headset.decode(Headset.request, model: .v9Pro) == nil)
        precondition(Headset.decode(Array(proCapture.dropLast()), model: .v9Pro) == nil)
        precondition(Headset.decode([0] + proCapture, model: .v9Pro) == nil)
    }

    private static func padded(_ prefix: [UInt8]) -> [UInt8] {
        prefix + Array(repeating: 0, count: 64 - prefix.count)
    }
}
