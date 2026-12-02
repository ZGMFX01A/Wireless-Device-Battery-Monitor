import Foundation

// Wire formats are documented by public reverse engineering and first-person hardware tests.
// https://github.com/MiguelSanzBr/8bitdo-ultimate2-linux/blob/main/src/ultimate2/protocol.py
// https://github.com/HeyOkay/HaloBattery/pull/556
// https://github.com/HeyOkay/HaloBattery/issues/461
// https://github.com/HeyOkay/HaloBattery/blob/main/docs/protocols.md#gamesir-g7-pro-8k
// https://github.com/broroeror/gamesir-linux-tools/blob/main/docs/RESEARCH.md
enum SecondaryControllerBattery {
    enum Model {
        case eightBitDoXInput, g7Pro8KWired, g7Pro8KReceiver

        var endpoint: VendorHID.Endpoint {
            switch self {
            case .eightBitDoXInput:
                return .init(usagePage: 0xFF7A, usage: 0x0001, inputSize: 64, outputSize: 64)
            case .g7Pro8KWired, .g7Pro8KReceiver:
                return .init(usagePage: 0xFFF0, usage: 0x0040, inputSize: 64, outputSize: 64)
            }
        }
    }

    enum UltimateEndpoint: Equatable {
        case receiver, cable
    }

    struct UltimateReading: Equatable {
        let endpoint: UltimateEndpoint?
        let percent: Int?
    }

    struct G7Reading: Equatable {
        let percent: Int
        let charging: Bool?
    }

    static func model(vendor: Int, product: Int) -> Model? {
        switch (vendor, product) {
        case (0x2DC8, 0x310B): return .eightBitDoXInput
        case (0x3537, 0x10C5): return .g7Pro8KWired
        case (0x3537, 0x10C6): return .g7Pro8KReceiver
        default: return nil
        }
    }

    private static func numberedReport(_ bytes: [UInt8]) -> [UInt8] {
        bytes + Array(repeating: 0, count: 64 - bytes.count)
    }

    static func ultimateIdentify() -> [UInt8] { numberedReport([0x81, 0x04, 0x00, 0x01]) }

    static func ultimateLevelRequest() -> [UInt8] { numberedReport([0x81, 0x04, 0x21, 0x01, 0x00, 0x00, 0x06]) }

    static func ultimateIdentity(_ report: [UInt8]) -> UltimateEndpoint? {
        guard report.count == 64, report.starts(with: [0x02, 0x04, 0x04, 0x00, 0x00, 0x01]) else { return nil }
        let model = UInt16(report[22]) | UInt16(report[23]) << 8
        switch model {
        case 0x6013: return .receiver
        case 0x6012: return .cable
        default: return nil
        }
    }

    static func ultimateLevel(_ report: [UInt8]) -> Int? {
        guard report.count == 64, report.starts(with: [0x02, 0x04, 0x04, 0x00, 0x21, 0x01]),
              (1...100).contains(report[18]) else { return nil }
        return Int(report[18])
    }

    static func readUltimate(_ exchange: ([UInt8], ([UInt8]) -> Bool) throws -> [UInt8]) throws -> UltimateReading {
        let info = try exchange(ultimateIdentify()) {
            $0.count == 64 && $0.starts(with: [0x02, 0x04, 0x04, 0x00, 0x00, 0x01])
        }
        let endpoint = ultimateIdentity(info)
        guard endpoint == .receiver else { return UltimateReading(endpoint: endpoint, percent: nil) }
        do {
            let battery = try exchange(ultimateLevelRequest()) { ultimateLevel($0) != nil }
            return UltimateReading(endpoint: endpoint, percent: ultimateLevel(battery))
        } catch VendorHID.Failure.timeout {
            return UltimateReading(endpoint: endpoint, percent: nil)
        }
    }

    static func g7ReadCurrentProfile() -> [UInt8] { numberedReport([0x0F, 0x0B]) }

    static func g7Level(_ report: [UInt8]) -> G7Reading? {
        guard report.count == 64, report.first == 0x12, report[36] <= 100,
              report[1...4].contains(where: { $0 != 0 }) else { return nil }
        let charging: Bool?
        switch report[35] {
        case 0: charging = false
        case 1: charging = true
        default: charging = nil
        }
        return G7Reading(percent: Int(report[36]), charging: charging)
    }

    static func usbSample(for device: VendorUSBDevice) -> DeviceSample? {
        guard let model = model(vendor: device.vendor, product: device.product) else { return nil }
        switch model {
        case .eightBitDoXInput: return ultimateSample(for: device, model: model)
        case .g7Pro8KWired, .g7Pro8KReceiver: return g7Sample(for: device, model: model)
        }
    }

    private static func ultimateSample(for device: VendorUSBDevice, model: Model) -> DeviceSample {
        var reading: UltimateReading?
        let detail: String
        do {
            reading = try VendorHID.withSession(device: device, endpoint: model.endpoint) { session in
                try readUltimate { request, matching in
                    try session.send(request, type: .output, reportID: 0x81)
                    return try session.receive(timeout: 0.3, matching: matching)
                }
            }
            detail = reading?.percent == nil ? "protocol.noReading" : "protocol.chargeUnknown"
        } catch {
            detail = error.localizedDescription
        }
        let connection = reading?.endpoint == .receiver ? "2.4 GHz · " + device.connection : device.connection
        let name = reading?.endpoint == nil ? "8BitDo USB Receiver" : "8BitDo Ultimate 2 Wireless"
        let category: DeviceCategory = reading?.endpoint == .cable || reading?.percent != nil ? .gamepad : .receiver
        return DeviceSample(id: device.id, name: name, category: category, connection: connection,
                            percent: reading?.percent, detail: detail, charging: false,
                            precision: reading?.percent == nil ? nil : .reportedPercent)
    }

    private static func g7Sample(for device: VendorUSBDevice, model: Model) -> DeviceSample {
        var reading: G7Reading?
        let detail: String
        do {
            reading = try VendorHID.withSession(device: device, endpoint: model.endpoint) { session in
                // GameSir Connect's read-current-profile query elicits the battery-bearing input.
                try session.send(g7ReadCurrentProfile(), type: .output, reportID: 0x0F)
                let report = try session.receive(timeout: 0.4) { g7Level($0) != nil }
                return g7Level(report)
            }
            detail = reading?.charging == nil ? "protocol.chargeUnknown" : "protocol.reported"
        } catch {
            detail = error.localizedDescription
        }
        let connection = model == .g7Pro8KReceiver ? "2.4 GHz · " + device.connection : device.connection
        return DeviceSample(id: device.id, name: "GameSir G7 Pro 8K (Aimlabs)", category: .gamepad,
                            connection: connection, percent: reading?.percent, detail: detail,
                            charging: reading?.charging == true, precision: reading == nil ? nil : .reportedPercent)
    }
}
