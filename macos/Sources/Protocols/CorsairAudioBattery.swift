import Foundation

// Wire facts were independently implemented from:
// HeadsetControl (beab03c6) and Linux's hid-corsair-void driver for legacy Void.
// ST1CKEL/HS80_Control PR #2 and docs/PROTOCOL.md for the original HS80 RGB.
// HeadsetControl #570 and HaloBattery #204 for Virtuoso SE / XT.
// HeadsetControl corsair_void_v2w.hpp, HaloBattery #28 and
// ToastKiste21/corsair-hs80-max-re docs/bragi_protocol.md for interface 4.
// OpenLinkHub 84cdcb03's voidV2dongle and virtuosomaxdongle for radio product IDs.
enum CorsairAudioBattery {
    enum Route: Equatable {
        case legacy, hs80Radio, hs80Cable, hs80ChargeOnly
        case virtuoso(target: UInt8), virtuosoMultipoint
        case modernReceiver
    }

    struct Model {
        let name: String
        let pid: Int
        let route: Route
        var wireless = true

        var endpoint: VendorHID.Endpoint? {
            switch route {
            case .legacy:
                .init(usagePage: 0xFFC5, usage: 1, interfaceNumber: 3)
            case .hs80ChargeOnly:
                nil
            case .modernReceiver:
                .init(usagePage: 0xFF42, usage: 1, interfaceNumber: 4, inputSize: 64, outputSize: 64)
            default:
                .init(usagePage: 0xFF42, usage: 1, interfaceNumber: 3, inputSize: 64, outputSize: 64)
            }
        }
    }

    enum Property: UInt8 {
        case battery = 0x0F
        case charge = 0x10
        case vendor = 0x11
        case product = 0x12
        case firmware = 0x13
        case activeSlots = 0x36
    }

    enum Query: Equatable {
        case legacyStatus
        case get(target: UInt8, property: Property)

        var reportID: UInt8 {
            switch self {
            case .legacyStatus: 0xC9
            case .get: 0x02
            }
        }

        var bytes: [UInt8] {
            switch self {
            case .legacyStatus:
                [0xC9, 0x64]
            case .get(let target, let property):
                [0x02, target, 0x02, property.rawValue] + Array(repeating: 0, count: 60)
            }
        }
    }

    enum Charge: Equatable { case battery, charging, full, unknown }
    enum Status: Equatable {
        case battery(Int, Charge)
        case chargingWithoutLevel
        case offline
        case unavailable
    }

    static func model(vendor: Int, product: Int) -> Model? {
        guard vendor == 0x1B1C else { return nil }
        let label: String
        let route: Route
        var wireless = true
        switch product {
        case 0x0A2B, 0x1B23, 0x1B27: (label, route) = ("VOID Wireless", .legacy)
        case 0x0A14, 0x0A16, 0x0A1A: (label, route) = ("VOID PRO RGB Wireless", .legacy)
        case 0x0A51, 0x0A55, 0x0A75: (label, route) = ("VOID RGB Elite Wireless", .legacy)
        case 0x0A38: (label, route) = ("HS70 Wireless", .legacy)
        case 0x0A4F: (label, route) = ("HS70 PRO Wireless", .legacy)
        case 0x0A6B: (label, route) = ("HS80 RGB Wireless", .hs80Radio)
        case 0x0A69:
            (label, route) = ("HS80 RGB Wireless", .hs80Cable)
            wireless = false
        case 0x0A6A:
            (label, route) = ("HS80 RGB Wireless", .hs80ChargeOnly)
            wireless = false
        case 0x0A40: (label, route) = ("Virtuoso RGB Wireless SE", .virtuosoMultipoint)
        case 0x0A3E, 0x0A3D:
            // Even the SE with its cable attached answers through target 09.
            (label, route) = ("Virtuoso RGB Wireless SE", .virtuoso(target: 0x09))
            wireless = product == 0x0A3E
        case 0x0A64, 0x0A62:
            (label, route) = ("Virtuoso RGB Wireless XT", .virtuoso(target: product == 0x0A62 ? 0x08 : 0x09))
            wireless = product == 0x0A64
        case 0x2A08: (label, route) = ("VOID Wireless v2", .modernReceiver)
        case 0x2A02: (label, route) = ("Virtuoso MAX Wireless", .modernReceiver)
        case 0x0A97: (label, route) = ("HS80 MAX Wireless", .modernReceiver)
        default: return nil
        }
        return Model(name: "Corsair " + label, pid: product, route: route, wireless: wireless)
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard let model = model(vendor: device.vendor, product: device.product) else { return nil }
        guard let endpoint = model.endpoint else {
            return [sample(device: device, model: model, status: .chargingWithoutLevel)]
        }
        do {
            let status = try VendorHID.withSession(device: device, endpoint: endpoint) { session in
                try read(model: model) { query, accepts in
                    try session.send(query.bytes, type: .output, reportID: query.reportID)
                    return try session.receive(timeout: 0.5, matching: accepts)
                }
            }
            return [sample(device: device, model: model, status: status)]
        } catch {
            return [sample(device: device, model: model, status: nil, failure: error.localizedDescription)]
        }
    }

    static func sample(device: VendorUSBDevice, model: Model, status: Status?,
                       failure: String = "protocol.noReading") -> DeviceSample {
        let percent: Int?
        let charging: Bool
        let detail: String
        switch status {
        case .battery(let level, let charge):
            percent = level
            charging = charge == .charging
            switch charge {
            case .battery: detail = "protocol.reported"
            case .charging: detail = "protocol.charging"
            case .full: detail = "protocol.charged"
            case .unknown: detail = "protocol.chargeUnknown"
            }
        case .chargingWithoutLevel: (percent, charging, detail) = (nil, true, "protocol.charging")
        case .offline: (percent, charging, detail) = (nil, false, "protocol.receiverUnlinked")
        case .unavailable: (percent, charging, detail) = (nil, false, "protocol.noReading")
        case nil: (percent, charging, detail) = (nil, false, failure)
        }
        let connection = model.wireless ? "2.4 GHz · " + device.connection : device.connection
        return DeviceSample(id: device.id, name: model.name, category: .headset, connection: connection,
                            percent: percent, detail: detail, charging: charging,
                            precision: percent == nil ? nil : .reportedPercent)
    }

    static func legacyReply(_ frame: [UInt8]) -> Status? {
        guard frame.count == 5, frame[0] == 0x64 else { return nil }
        if frame[4] == 0 || [0x31, 0x33, 0x34].contains(frame[3]) { return .offline }
        guard frame[3] == 0xB1, frame[2] & 0x7F <= 100 else { return nil }
        let charge: Charge
        switch frame[4] {
        case 1...3: charge = .battery
        case 4: charge = .full
        case 5: charge = .charging
        default: return nil
        }
        return .battery(Int(frame[2] & 0x7F), charge)
    }

    static func bragiValue(_ frame: [UInt8], target: UInt8) -> UInt32? {
        guard (0x08...0x0F).contains(target), frame.count == 64,
              frame.starts(with: [0x01, target - 0x08, 0x02, 0x00]) else { return nil }
        return UInt32(frame[4]) | UInt32(frame[5]) << 8 | UInt32(frame[6]) << 16 | UInt32(frame[7]) << 24
    }

    static func read(model: Model, exchange: (Query, ([UInt8]) -> Bool) throws -> [UInt8]) throws -> Status? {
        if model.route == .legacy {
            let frame = try exchange(.legacyStatus) { legacyReply($0) != nil }
            return legacyReply(frame)
        }
        if model.route == .hs80ChargeOnly { return .chargingWithoutLevel }

        func get(_ target: UInt8, _ property: Property, accepting: @escaping (UInt32) -> Bool) throws -> UInt32? {
            let response = try exchange(.get(target: target, property: property)) { frame in
                bragiValue(frame, target: target).map(accepting) == true
            }
            return bragiValue(response, target: target)
        }

        let target: UInt8
        let queryCharge: Bool
        switch model.route {
        case .hs80Radio:
            // A Slipstream receiver can also carry a mouse. Check live slots
            // and type before addressing their battery property.
            guard let slots = try get(0x08, .activeSlots, accepting: { $0 <= 0xFF }) else { return nil }
            var matchingTargets: [UInt8] = []
            for slot in 1...7 where slots & (1 << slot) != 0 {
                let candidate = 0x08 + UInt8(slot)
                if (try? get(candidate, .vendor, accepting: { $0 == 0x1B1C })) != nil,
                   (try? get(candidate, .product, accepting: { [0x0A69, 0x0A71].contains($0) })) != nil {
                    matchingTargets.append(candidate)
                }
            }
            guard matchingTargets.count == 1, let linked = matchingTargets.first else {
                return slots & 0xFE == 0 ? .offline : .unavailable
            }
            target = linked
            queryCharge = true
        case .hs80Cable:
            target = 0x08
            queryCharge = false
        case .virtuoso(let endpoint):
            target = endpoint
            queryCharge = true
        case .virtuosoMultipoint, .modernReceiver:
            target = 0x09
            queryCharge = model.route == .virtuosoMultipoint
            _ = try get(0x08, .firmware, accepting: { $0 > 0 })
            _ = try get(0x08, .product, accepting: { $0 == UInt32(model.pid) })
            let linked = try get(target, .product) { product in
                switch model.pid {
                case 0x0A40: product == 0x0A3F
                case 0x0A97: product == 0x0A96
                case 0x2A08: [0x2A07, 0x2A09, 0x2A10].contains(product)
                case 0x2A02: [0x2A00, 0x2A01].contains(product)
                default: false
                }
            }
            guard linked != nil else { return .unavailable }
        case .legacy, .hs80ChargeOnly:
            return nil
        }

        let allowedLevel: (UInt32) -> Bool = { value in
            value <= 1000 && (value > 0 || !model.wireless || model.route == .hs80Radio)
        }
        guard let firstLevel = try get(target, .battery, accepting: allowedLevel),
              try get(target, .battery, accepting: allowedLevel) == firstLevel else { return .unavailable }
        // The reply identifies the GET and its route but carries no property echo.
        // Require repeat agreement before displaying a battery value.
        let state: Charge
        if queryCharge {
            switch try? get(target, .charge, accepting: { (1...3).contains($0) }) {
            case 1: state = .charging
            case 2: state = .battery
            case 3: state = firstLevel == 1000 ? .full : .unknown
            default: state = .unknown
            }
        } else {
            state = .unknown
        }
        return .battery(Int(firstLevel / 10), state)
    }
}
