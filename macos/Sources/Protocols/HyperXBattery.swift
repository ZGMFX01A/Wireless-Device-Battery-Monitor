import Foundation
import IOKit.hid

// Protocol facts and hardware observations: HaloBattery (MIT), providers/hyperx_cloud3.py
// and providers/hyperx_alpha_wireless.py at 0a0fb7a2c324c8e8e3e044da44acb9f942bd4317.
// Alpha 2 charge byte and connection query: HeadsetControl, hyperx_cloud_alpha_2_wireless.hpp.
// Cloud III S 06BE/02CC: physical collection and NGENUITY capture in HeadsetControl #486,
// and the read-only replies in LennardKittner/HyperHeadset #36 and BatteryTray (MIT).
// Stinger 3 03C6: same 01C0 collection and direct battery GET verified in BatteryHub #313.
enum HyperXBattery {
    enum Model: Equatable {
        case cloudIII, cloudIIIS, stinger3, cloudIICore, alpha, alpha2

        var usesReport0C: Bool { self == .cloudIIIS || self == .stinger3 }

        var name: String {
            switch self {
            case .cloudIII: "HyperX Cloud III Wireless"
            case .cloudIIIS: "HyperX Cloud III S Wireless"
            case .stinger3: "HyperX Cloud Stinger 3 Wireless (PlayStation)"
            case .cloudIICore: "HyperX Cloud II Core Wireless"
            case .alpha: "HyperX Cloud Alpha Wireless"
            case .alpha2: "HyperX Cloud Alpha 2 Wireless"
            }
        }

        var endpoint: VendorHID.Endpoint {
            switch self {
            case .cloudIII, .cloudIICore:
                .init(usagePage: 0xFF13, usage: 0x0001)
            case .cloudIIIS, .stinger3:
                .init(usagePage: 0x01C0, usage: 0x0001, interfaceNumber: 3, inputSize: 64, outputSize: 64,
                      allowsNonVendorPage: true)
            case .alpha:
                .init(usagePage: 0xFF43, usage: 0x0202, interfaceNumber: 3)
            case .alpha2:
                .init(usagePage: 0xFF13, usage: 0xFF00, interfaceNumber: 2)
            }
        }
    }

    enum Charge: UInt8, Equatable {
        case battery = 0, charging = 1, charged = 2

        var detail: String {
            switch self {
            case .battery: "protocol.reported"
            case .charging: "protocol.charging"
            case .charged: "protocol.charged"
            }
        }
    }

    struct Reading: Equatable {
        let percent: Int
        let charge: Charge?
    }

    struct Query {
        let header: [UInt8]
        let size: Int

        var request: [UInt8] { header + Array(repeating: 0, count: size - header.count) }
        var reportID: UInt8 { header[0] }

        static let cloudLevel = Query(header: [0x66, 0x89], size: 62)
        static let cloudCharge = Query(header: [0x66, 0x8A], size: 62)
        static let cloudIIISLink = cloudIIISRead(0x02)
        static let cloudIIISLevel = cloudIIISRead(0x06)
        static let cloudIIISCharge = cloudIIISRead(0x48)
        static let alphaConnection = Query(header: [0x21, 0xBB, 0x03], size: 31)
        static let alphaLevel = Query(header: [0x21, 0xBB, 0x0B], size: 31)
        static let alphaCharge = Query(header: [0x21, 0xBB, 0x0C], size: 31)
        static let alpha2Connection = Query(header: [0x52, 0x01], size: 64)
        static let alpha2Level = Query(header: [0x50, 0x02], size: 64)

        private static func cloudIIISRead(_ selector: UInt8) -> Query {
            // Byte 3 selects GET. Settings writes use a different value there.
            Query(header: [0x0C, 0x02, 0x03, 0x01, 0x00, selector], size: 64)
        }
    }

    static func model(vendor: Int, product: Int) -> Model? {
        guard vendor == 0x03F0 else { return nil }
        switch product {
        case 0x05B7, 0x0C9D, 0x0FCC: return .cloudIII
        case 0x06BE, 0x02CC: return .cloudIIIS
        case 0x03C6: return .stinger3
        case 0x0995, 0x0795: return .cloudIICore
        case 0x098D: return .alpha
        case 0x08BE: return .alpha2
        default: return nil
        }
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard let model = model(vendor: device.vendor, product: device.product) else { return nil }
        let reportGate: ((IOHIDDevice) -> Bool)? = model.usesReport0C ? {
            VendorHID.provesByteIOReports($0, usagePage: 0x01C0, usage: 1, reportID: 0x0C, payloadBytes: 63)
        } : nil
        do {
            let reading = try VendorHID.withSession(device: device, endpoint: model.endpoint,
                                                    matchingReports: reportGate) { session in
                try read(model: model) { query, accepts in
                    try session.send(query.request, type: .output, reportID: query.reportID)
                    return try session.receive(timeout: 0.75, matching: accepts)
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
        let receiver = model.usesReport0C || [0x05B7, 0x0FCC, 0x0995, 0x098D, 0x08BE].contains(device.product)
        let connection = receiver ? "2.4 GHz · \(device.connection)" : device.connection
        return DeviceSample(id: device.id, name: model.name, category: .headset, connection: connection,
                            percent: reading?.percent, detail: detail, charging: reading?.charge == .charging,
                            precision: reading == nil ? nil : .reportedPercent)
    }

    static func read(model: Model, exchange: (Query, ([UInt8]) -> Bool) throws -> [UInt8]) throws -> Reading? {
        switch model {
        case .cloudIII, .cloudIICore:
            let reply = try exchange(.cloudLevel) { cloudLevel($0) != nil }
            guard let percent = cloudLevel(reply) else { return nil }
            let charge = try? exchange(.cloudCharge) { cloudCharge($0) != nil }
            return Reading(percent: percent, charge: charge.flatMap(cloudCharge))
        case .cloudIIIS, .stinger3:
            if model == .cloudIIIS {
                let link = try exchange(.cloudIIISLink) { cloudIIISValue($0, for: .cloudIIISLink) != nil }
                guard cloudIIISValue(link, for: .cloudIIISLink) == 0x02 else { return nil }
            }
            let reply = try exchange(.cloudIIISLevel, matchingCloudIIISLevel)
            guard matchingCloudIIISLevel(reply), reply[6] <= 100 else { return nil }
            // The Stinger 3 owner confirmed the direct percentage query.
            if model == .stinger3 { return Reading(percent: Int(reply[6]), charge: nil) }
            let charge = try? exchange(.cloudIIISCharge) { cloudIIISCharge($0) != nil }
            return Reading(percent: Int(reply[6]), charge: charge.flatMap(cloudIIISCharge))
        case .alpha:
            let connection = try exchange(.alphaConnection) { alphaValue($0, for: .alphaConnection).map { $0 <= 1 } == true }
            guard alphaValue(connection, for: .alphaConnection) == 0 else { return nil }
            let reply = try exchange(.alphaLevel) { alphaLevel($0) != nil }
            guard let percent = alphaLevel(reply) else { return nil }
            let charge = try? exchange(.alphaCharge) { alphaCharge($0) != nil }
            return Reading(percent: percent, charge: charge.flatMap(alphaCharge))
        case .alpha2:
            let connection = try exchange(.alpha2Connection) { alpha2Connected($0) != nil }
            guard alpha2Connected(connection) == true else { return nil }
            let reply = try exchange(.alpha2Level) { alpha2Level($0) != nil }
            return alpha2Level(reply)
        }
    }

    private static func cloudIIISValue(_ frame: [UInt8], for query: Query) -> UInt8? {
        guard frame.count == query.size, frame.starts(with: query.header) else { return nil }
        return frame[6]
    }

    private static func matchingCloudIIISLevel(_ frame: [UInt8]) -> Bool {
        guard let value = cloudIIISValue(frame, for: .cloudIIISLevel) else { return false }
        // A zero reply without any payload is byte-for-byte identical to our GET.
        return value == 0xFF || (value <= 100 && frame != Query.cloudIIISLevel.request)
    }

    private static func cloudIIISCharge(_ frame: [UInt8]) -> Charge? {
        cloudIIISValue(frame, for: .cloudIIISCharge).flatMap(Charge.init(rawValue:))
    }

    private static func cloudLevel(_ frame: [UInt8]) -> Int? {
        guard frame.count == 62, frame[0] == 0x66, frame[1] == 0x89 || frame[1] == 0x0D,
              frame[2] != 0 || frame[3] != 0, frame[4] <= 100 else { return nil }
        return Int(frame[4])
    }

    private static func cloudCharge(_ frame: [UInt8]) -> Charge? {
        guard frame.count == 62, frame[0] == 0x66, frame[1] == 0x8A || frame[1] == 0x0C else { return nil }
        return Charge(rawValue: frame[2])
    }

    private static func alphaValue(_ frame: [UInt8], for query: Query) -> UInt8? {
        guard (4...64).contains(frame.count), frame.starts(with: query.header) else { return nil }
        return frame[3]
    }

    private static func alphaLevel(_ frame: [UInt8]) -> Int? {
        guard let value = alphaValue(frame, for: .alphaLevel), value <= 100 else { return nil }
        return Int(value)
    }

    private static func alphaCharge(_ frame: [UInt8]) -> Charge? {
        guard let value = alphaValue(frame, for: .alphaCharge), value <= 1 else { return nil }
        return Charge(rawValue: value)
    }

    private static func alpha2Connected(_ frame: [UInt8]) -> Bool? {
        guard frame.count == 64, frame.starts(with: [0x53, 0x01]), frame[2] <= 1 else { return nil }
        return frame[2] == 1
    }

    private static func alpha2Level(_ frame: [UInt8]) -> Reading? {
        guard frame.count == 64, frame.starts(with: [0x51, 0x02]), frame[2] <= 100 else { return nil }
        // Byte 6 is voltage. The separate charge-state byte was confirmed on hardware.
        let charge: Charge? = frame[3] <= 1 ? Charge(rawValue: frame[3]) : nil
        return Reading(percent: Int(frame[2]), charge: charge)
    }
}
