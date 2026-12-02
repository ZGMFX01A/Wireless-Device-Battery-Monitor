import Foundation

// Protocol facts: BatteryTray (MIT) razer_audio.rs at ebf0b2092272e7ddca014a7ed501c0f5958e9672.
// Hardware evidence and exact collections: HaloBattery (MIT) blackshark2020.py, blackshark_v3x.py,
// kraken_v4.py at 0a0fb7a2c324c8e8e3e044da44acb9f942bd4317, and OpenRazer issues #1280 and #2844.
enum RazerAudioBattery {
    enum Model: Equatable {
        case blackShark2020, blackSharkV3X, krakenV4

        var name: String {
            switch self {
            case .blackShark2020: "Razer BlackShark V2 Pro (2020)"
            case .blackSharkV3X: "Razer BlackShark V3 X HyperSpeed"
            case .krakenV4: "Razer Kraken V4"
            }
        }

        var endpoint: VendorHID.Endpoint {
            switch self {
            case .blackShark2020:
                .init(usagePage: 0xFF00, usage: 0x0001, featureSize: 64)
            case .blackSharkV3X:
                .init(usagePage: 0xFF82, usage: 0x0001, interfaceNumber: 0, featureSize: 64)
            case .krakenV4:
                .init(usagePage: 0xFF14, usage: 0x0001, inputSize: 64, outputSize: 64)
            }
        }
    }

    struct Reading: Equatable {
        let percent: Int?
        let charge: HyperXBattery.Charge?
        let precision: BatteryPrecision
    }

    struct Query {
        let request: [UInt8]
        let featureReadAttempts: Int
        let interval: TimeInterval

        var reportID: UInt8 { request[0] }

        static let blackShark2020 = Query(
            request: [0xFF, 0x0A, 0x00, 0xFD, 0x04, 0x12, 0xF1, 0x02, 0x05] + Array(repeating: 0, count: 55),
            featureReadAttempts: 5, interval: 0.1)

        static func blackSharkV3X(transaction: UInt8, command: FeaturePowerCommand) -> Query {
            var frame = [UInt8](repeating: 0, count: 64)
            frame[0] = 0x07
            frame[2] = transaction
            frame[6] = 2
            frame[7] = 0x07
            frame[8] = command.rawValue
            frame[62] = frame[3...60].reduce(0, ^)
            return Query(request: frame, featureReadAttempts: 4, interval: 0.05)
        }

        static func krakenV4(sequence: UInt8, command: KrakenPowerCommand) -> Query {
            var frame = [UInt8](repeating: 0, count: 64)
            frame[0] = 0x02
            frame[2] = 0x60 | (sequence & 0x1F)
            frame[6] = 4
            frame[9] = 0x80
            frame[10] = command.rawValue
            frame[62] = frame[..<62].reduce(0, ^)
            return Query(request: frame, featureReadAttempts: 0, interval: 0)
        }
    }

    enum FeaturePowerCommand: UInt8 {
        case level = 0x80, charge = 0x84
    }

    enum KrakenPowerCommand: UInt8 {
        case level = 0x21, charge = 0x2A
    }

    static func model(vendor: Int, product: Int) -> Model? {
        guard vendor == 0x1532 else { return nil }
        switch product {
        case 0x0528: return .blackShark2020
        case 0x057C, 0x057D: return .blackSharkV3X
        case 0x056C: return .krakenV4
        default: return nil
        }
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard let model = model(vendor: device.vendor, product: device.product) else { return nil }
        do {
            let reading = try VendorHID.withSession(device: device, endpoint: model.endpoint) { session in
                try read(model: model, transaction: UInt8.random(in: 1...254)) { query, accepts in
                    if query.featureReadAttempts == 0 {
                        if query.request[10] == KrakenPowerCommand.charge.rawValue {
                            Thread.sleep(forTimeInterval: 0.02)
                        }
                        try session.send(query.request, type: .output, reportID: query.reportID)
                        return try session.receive(timeout: 0.8, matching: accepts)
                    }
                    try session.send(query.request, type: .feature, reportID: query.reportID)
                    for _ in 0..<query.featureReadAttempts {
                        Thread.sleep(forTimeInterval: query.interval)
                        let reply = try session.getFeature(reportID: query.reportID, size: query.request.count)
                        if accepts(reply) { return reply }
                    }
                    return nil
                }
            }
            return [sample(device: device, model: model, reading: reading)]
        } catch {
            return [sample(device: device, model: model, reading: nil, failure: error.localizedDescription)]
        }
    }

    private static func sample(device: VendorUSBDevice, model: Model, reading: Reading?,
                               failure: String = "protocol.noReading") -> DeviceSample {
        let detail = reading.map { $0.charge?.detail ?? "protocol.chargeUnknown" } ?? failure
        let connection = device.product == 0x057C ? device.connection : "2.4 GHz · \(device.connection)"
        return DeviceSample(id: device.id, name: model.name, category: .headset, connection: connection,
                            percent: reading?.percent, detail: detail, charging: reading?.charge == .charging,
                            precision: reading?.percent == nil ? nil : reading?.precision)
    }

    static func read(model: Model, transaction: UInt8,
                     exchange: (Query, ([UInt8]) -> Bool) throws -> [UInt8]?) throws -> Reading? {
        switch model {
        case .blackShark2020:
            let reply = try exchange(.blackShark2020) { blackShark2020Reading($0) != nil }
            return reply.flatMap(blackShark2020Reading)
        case .blackSharkV3X:
            let level = Query.blackSharkV3X(transaction: transaction, command: .level)
            let charge = Query.blackSharkV3X(transaction: transaction &+ 1, command: .charge)
            return try readSeparate(level: level, charge: charge, exchange: exchange) { frame, query in
                blackSharkV3XValue(frame, query: query)
            }
        case .krakenV4:
            let level = Query.krakenV4(sequence: transaction, command: .level)
            let charge = Query.krakenV4(sequence: transaction &+ 1, command: .charge)
            return try readSeparate(level: level, charge: charge, exchange: exchange) { frame, query in
                krakenV4Value(frame, query: query)
            }
        }
    }

    private static func readSeparate(level: Query, charge: Query,
                                     exchange: (Query, ([UInt8]) -> Bool) throws -> [UInt8]?,
                                     decode: @escaping ([UInt8], Query) -> UInt8?) throws -> Reading? {
        let reply = try exchange(level) { decode($0, level).map { $0 <= 100 } == true }
        guard let reply, let percent = decode(reply, level), percent <= 100 else { return nil }
        let state = try? exchange(charge) { decode($0, charge).map { $0 <= 1 } == true }
        let status: HyperXBattery.Charge? = state.flatMap { frame in
            guard let value = decode(frame, charge), value <= 1 else { return nil }
            return HyperXBattery.Charge(rawValue: value)
        }
        return Reading(percent: Int(percent), charge: status, precision: .reportedPercent)
    }

    private static func blackShark2020Reading(_ frame: [UInt8]) -> Reading? {
        let header: [UInt8] = [0xFF, 0x0F, 0x05, 0xFE, 0x12, 0x04, 0x1F, 0x08, 0x05]
        guard frame.count == 64, frame.starts(with: header), frame[12] != 0 || frame[13] != 0 else { return nil }
        let charge: HyperXBattery.Charge?
        switch frame[11] {
        case 0x01, 0x02, 0x03: charge = .battery
        case 0x06: charge = .charged
        case 0x09: charge = .charging
        default: charge = nil
        }
        let percent = charge != .charging && frame[14] <= 100 ? Int(frame[14]) : nil
        return Reading(percent: percent, charge: charge, precision: .quantized)
    }

    private static func blackSharkV3XValue(_ frame: [UInt8], query: Query) -> UInt8? {
        guard frame.count == 64, frame[0] == 0x07, frame[1] == 0x02, frame[2] == query.request[2],
              frame[3...5].allSatisfy({ $0 == 0 }), (2...52).contains(frame[6]),
              frame[7] == 0x07, frame[8] == query.request[8], frame[62] == frame[3...60].reduce(0, ^) else { return nil }
        // Zero on the PC receiver can mean it has not heard from the headset. It has no independent awake flag.
        return query.request[8] == FeaturePowerCommand.level.rawValue && frame[10] == 0 ? nil : frame[10]
    }

    private static func krakenV4Value(_ frame: [UInt8], query: Query) -> UInt8? {
        guard frame.count == 64, frame[0] == 0x02, frame[1] == 0x02, frame[2] == query.request[2],
              frame[8] == 0x80, frame[9] == 0x80, frame[10] == query.request[10], frame[11] == 1,
              (1...48).contains(frame[12]), frame[6] == frame[12] + 4 else { return nil }
        let checksum = frame[1..<62].reduce(UInt8(0), ^)
        return frame[62] == checksum || frame[62] == checksum ^ frame[0] ? frame[13] : nil
    }
}
