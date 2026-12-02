import Foundation

// Report layouts and USB IDs were independently implemented from public protocol observations.
// Nova 7 and classic Arctis: torvalds/linux v7.3, drivers/hid/hid-steelseries-arctis.c.
// Other model routes: Sapd/HeadsetControl beab03c6, lib/devices/steelseries_arctis_*.hpp.
// Nova 5X field offsets: https://github.com/CachyOS/distribution/issues/628
// Pro Wireless framing: TimP4w/HaloDaemon-plugins, steelseries_arctis/docs/protocol.md.
// Elite and GameBuds X captures: HeyOkay/HaloBattery issues #138 and #146.
// Original Pro Wireless base: Sapd/HeadsetControl #634 and HeyOkay/HaloBattery #56 / PR #389.
enum SteelSeriesAudioBattery {
    enum Format {
        case novaSevenSteps, novaSevenPercent, novaFivePercent, sevenPlus, gameBuds
        case novaProSteps, novaStationPercent, arctisOne, arctisSeven, arctisSeven2019, arctisNine, proWireless
    }

    struct Model {
        let name: String
        let format: Format

        var endpoint: VendorHID.Endpoint {
            switch format {
            case .arctisOne:
                .init(usagePage: 0xFF43, usage: 0x0202, interfaceNumber: 3)
            case .arctisSeven, .arctisSeven2019:
                .init(usagePage: 0xFF43, usage: 0x0202, interfaceNumber: 5)
            case .arctisNine:
                .init(usagePage: 0xFFC0, usage: 1, interfaceNumber: 0)
            case .novaProSteps:
                .init(usagePage: 0xFFC0, usage: 1, interfaceNumber: 4)
            case .proWireless:
                .init(usagePage: 0xFF00, usage: 1, interfaceNumber: 0)
            default:
                .init(usagePage: 0xFFC0, usage: 1, interfaceNumber: 3)
            }
        }

        var query: Query {
            switch format {
            case .arctisOne: .init(command: 0x12, reportID: 0x06, size: 2)
            case .arctisSeven, .arctisSeven2019: .init(command: 0x18, reportID: 0x06, size: 2)
            case .arctisNine: .init(command: 0x20, reportID: 0, size: 31)
            case .proWireless: .init(command: 0x40, reportID: 0, size: 31, argument: 0xAA)
            case .novaProSteps: .init(command: 0xB0, reportID: 0x06, size: 64)
            case .novaStationPercent: .init(command: 0xB0, reportID: 0x01, size: 64)
            default: .init(command: 0xB0, reportID: 0, size: 1)
            }
        }
    }

    struct Query: Equatable {
        let command: UInt8
        let reportID: UInt8
        let size: Int
        var argument: UInt8? = nil

        var bytes: [UInt8] {
            // IOHID omits hidapi's placeholder byte for unnumbered reports.
            var header = reportID == 0 ? [command] : [reportID, command]
            if let argument { header.append(argument) }
            return header + Array(repeating: 0, count: size - header.count)
        }

        static let arctisSevenLink = Query(command: 0x14, reportID: 0x06, size: 2)
        static let proWirelessLink = Query(command: 0x41, reportID: 0, size: 31, argument: 0xAA)
    }

    struct Reading: Equatable {
        let percent: Int
        let charging: Bool?
        let precision: BatteryPrecision

        init(percent: Int, charging: Bool?, precision: BatteryPrecision = .reportedPercent) {
            self.percent = percent
            self.charging = charging
            self.precision = precision
        }
    }

    enum Status: Equatable {
        case offline
        case battery(Reading)
    }

    static func model(vendor: Int, product: Int) -> Model? {
        guard vendor == 0x1038 else { return nil }
        let productInfo: (String, Format)
        switch product {
        case 0x2202: productInfo = ("Nova 7", .novaSevenSteps)
        case 0x2206, 0x22A4: productInfo = ("Nova 7X", .novaSevenSteps)
        case 0x220A: productInfo = ("Nova 7P", .novaSevenSteps)
        case 0x223A: productInfo = ("Nova 7 Diablo IV", .novaSevenSteps)
        case 0x227A: productInfo = ("Nova 7 World of Warcraft", .novaSevenSteps)
        case 0x22A1: productInfo = ("Nova 7", .novaSevenPercent)
        case 0x22A5: productInfo = ("Nova 7X", .novaSevenPercent)
        case 0x22A7: productInfo = ("Nova 7P", .novaSevenPercent)
        case 0x22A9: productInfo = ("Nova 7 Diablo IV", .novaSevenPercent)
        case 0x227E: productInfo = ("Nova 7 Gen 2", .novaSevenPercent)
        case 0x2258, 0x229E, 0x22AD: productInfo = ("Nova 7X Gen 2", .novaSevenPercent)
        case 0x2298: productInfo = ("Nova 7P Gen 2", .novaSevenPercent)
        case 0x2232: productInfo = ("Nova 5", .novaFivePercent)
        case 0x2253: productInfo = ("Nova 5X", .novaFivePercent)
        case 0x2269: productInfo = ("Nova 3P Wireless", .novaFivePercent)
        case 0x226D: productInfo = ("Nova 3X Wireless", .novaFivePercent)
        case 0x220E: productInfo = ("7+", .sevenPlus)
        case 0x2212: productInfo = ("7P+", .sevenPlus)
        case 0x2216: productInfo = ("7X+", .sevenPlus)
        case 0x2236: productInfo = ("7+ Destiny", .sevenPlus)
        case 0x230A: productInfo = ("GameBuds", .gameBuds)
        case 0x2317: productInfo = ("GameBuds X", .gameBuds)
        case 0x12E0: productInfo = ("Nova Pro Wireless", .novaProSteps)
        case 0x12E5, 0x225D: productInfo = ("Nova Pro Wireless X", .novaProSteps)
        case 0x2290: productInfo = ("Nova Pro Omni", .novaStationPercent)
        case 0x2244: productInfo = ("Nova Elite", .novaStationPercent)
        case 0x12B3: productInfo = ("1 Wireless", .arctisOne)
        case 0x12B6: productInfo = ("1 Wireless Xbox", .arctisOne)
        case 0x12D7: productInfo = ("7X", .arctisOne)
        case 0x12D5: productInfo = ("7P", .arctisOne)
        case 0x1260: productInfo = ("7", .arctisSeven)
        case 0x12AD: productInfo = ("7 (2019)", .arctisSeven2019)
        case 0x12C2: productInfo = ("9", .arctisNine)
        case 0x1290: productInfo = ("Pro Wireless", .proWireless)
        default: return nil
        }
        return Model(name: "SteelSeries Arctis " + productInfo.0, format: productInfo.1)
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        if let sample = inventorySample(for: device) { return [sample] }
        guard let model = model(vendor: device.vendor, product: device.product) else { return nil }
        do {
            let status = try VendorHID.withSession(device: device, endpoint: model.endpoint) { session in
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

    private static func inventorySample(for device: VendorUSBDevice) -> DeviceSample? {
        guard device.vendor == 0x1038 else { return nil }
        let name: String
        let connection: String
        switch device.product {
        // Nova 4/4X USB receivers lack a confirmed HID interface and transaction capture.
        // https://github.com/loteran/Arctis-Sound-Manager/issues/149
        case 0x12F2:
            name = "Nova 4"
            connection = "2.4 GHz · " + device.connection
        case 0x12F6:
            name = "Nova 4X"
            connection = "2.4 GHz · " + device.connection
        // 220C is the headset over USB. The independent wireless receiver is 220E.
        // https://github.com/loteran/Arctis-Sound-Manager/issues/180
        case 0x220C:
            name = "7+"
            connection = device.connection
        default:
            return nil
        }
        return DeviceSample(id: device.id, name: "SteelSeries Arctis " + name, category: .headset,
                            connection: connection, percent: nil, detail: "protocol.noReading", charging: false)
    }

    static func sample(device: VendorUSBDevice, model: Model, status: Status?,
                       failure: String = "protocol.noReading") -> DeviceSample {
        let reading: Reading?
        let detail: String
        switch status {
        case .battery(let level):
            reading = level
            if level.charging == true {
                detail = "protocol.charging"
            } else if level.charging == nil {
                detail = "protocol.chargeUnknown"
            } else if level.precision == .quantized {
                detail = "protocol.quantized"
            } else {
                detail = "protocol.reported"
            }
        case .offline:
            reading = nil
            detail = "protocol.receiverUnlinked"
        case nil:
            reading = nil
            detail = failure
        }
        return DeviceSample(id: device.id, name: model.name, category: .headset,
                            connection: "2.4 GHz · " + device.connection, percent: reading?.percent,
                            detail: detail, charging: reading?.charging == true, precision: reading?.precision)
    }

    static func read(model: Model, exchange: (Query, ([UInt8]) -> Bool) throws -> [UInt8]) throws -> Status? {
        if model.format == .arctisSeven2019 {
            let link = try exchange(.arctisSevenLink) { arctisSevenLink($0) != nil }
            guard arctisSevenLink(link) == true else { return .offline }
        } else if model.format == .proWireless {
            let link = try exchange(.proWirelessLink) {
                proWirelessFrame($0) && ($0[0] == 0x02 || $0[0] == 0x04)
            }
            guard proWirelessFrame(link) else { return nil }
            guard link[0] == 0x04 else { return .offline }
            // Two captured revisions swap the second byte between link and level replies.
            let status = try exchange(model.query) {
                proWirelessFrame($0) && $0[1] != link[1] && $0[0] <= 4
            }
            return battery(status[0], top: 4, charging: nil)
        }
        let status = try exchange(model.query) { reply($0, model: model) != nil }
        return reply(status, model: model)
    }

    private static func arctisSevenLink(_ frame: [UInt8]) -> Bool? {
        guard (3...64).contains(frame.count), frame.starts(with: [0x06, 0x14]) else { return nil }
        return frame[2] == 0x03
    }

    private static func proWirelessFrame(_ frame: [UInt8]) -> Bool {
        (2...32).contains(frame.count) && (frame[1] == 0 || frame[1] == 0x02)
            && frame.dropFirst(2).allSatisfy { $0 == 0 }
    }

    static func reply(_ frame: [UInt8], model: Model) -> Status? {
        guard frame.count <= 64 else { return nil }
        switch model.format {
        case .novaSevenSteps, .novaSevenPercent:
            guard frame.count >= 4, frame[0] == 0xB0 else { return nil }
            guard frame[1] == 0x03, frame[3] != 0 else { return .offline }
            return battery(frame[2], top: model.format == .novaSevenSteps ? 4 : 100,
                           charging: novaCharging(frame[3]))
        case .novaFivePercent:
            guard frame.count >= 5, frame[0] == 0xB0 else { return nil }
            guard frame[1] == 0x03, frame[4] != 0 else { return .offline }
            // This format inserts a status byte before the battery field.
            return battery(frame[3], charging: novaCharging(frame[4]))
        case .sevenPlus:
            guard frame.count >= 4, frame[0] == 0xB0 else { return nil }
            if frame[1] == 0x01 { return .offline }
            guard frame[1] == 0x02 || frame[1] == 0x03 else { return nil }
            let charging = frame[3] == 0x01 ? true : (frame[3] == 0 ? false : nil)
            return battery(frame[2], top: 4, charging: charging)
        case .gameBuds:
            guard frame.count >= 7, frame[0] == 0xB0 else { return nil }
            let levels = [3, 4].filter { frame[$0] == 0x03 }.map { frame[$0 + 2] }
            if levels.isEmpty { return .offline }
            guard levels.allSatisfy({ $0 <= 100 }), let effective = levels.min() else { return nil }
            return battery(effective, charging: nil)
        case .novaProSteps, .novaStationPercent:
            return stationReply(frame, format: model.format, reportID: model.query.reportID)
        case .arctisOne:
            guard frame.count >= 8, frame.starts(with: [0x06, 0x12]) else { return nil }
            if frame[2] == 0x01 { return .offline }
            guard frame[2] == 0x02 || frame[2] == 0x03 else { return nil }
            return battery(frame[3], charging: nil)
        case .arctisSeven, .arctisSeven2019:
            guard frame.count >= 3, frame.starts(with: [0x06, 0x18]) else { return nil }
            if model.format == .arctisSeven, frame[2] == 0 { return .offline }
            return battery(frame[2], charging: nil)
        case .arctisNine:
            guard frame.count >= 5 else { return nil }
            if frame[0] == 0x55 || frame[0] == 0x03 { return .offline }
            guard frame.starts(with: [0xAA, 0x01]), (0x64...0x9A).contains(frame[3]) else { return nil }
            let charging = frame[4] == 0x01 ? true : (frame[4] == 0 ? false : nil)
            return battery(frame[3] - 0x64, top: 0x36, charging: charging)
        case .proWireless:
            return nil // Requires its preceding link reply to distinguish unnumbered frames.
        }
    }

    private static func stationReply(_ frame: [UInt8], format: Format, reportID: UInt8) -> Status? {
        guard frame.count >= 16, frame.starts(with: [reportID, 0xB0]) else { return nil }
        if format == .novaStationPercent {
            // The station also emits unsolicited frames on a different collection.
            // The direct reply carries both the link and charge state in this transaction.
            if frame[14] == 0x01 || frame[14] == 0x04 { return .offline }
            guard frame[14] == 0x02 || frame[14] == 0x08 else { return nil }
            switch frame[15] {
            case 0x01: return .offline
            case 0x02, 0x08: return battery(frame[6], charging: frame[15] == 0x02)
            default: return nil
            }
        }
        switch frame[15] {
        case 0x01: return .offline
        case 0x02, 0x08:
            return battery(frame[6], top: 8, charging: frame[15] == 0x02)
        default: return nil
        }
    }

    private static func novaCharging(_ value: UInt8) -> Bool? {
        switch value {
        case 0x01, 0x02: true
        case 0x03: false
        default: nil
        }
    }

    private static func battery(_ value: UInt8, top: UInt8 = 100, charging: Bool?) -> Status? {
        guard value <= top else { return nil }
        return .battery(.init(percent: Int(value) * 100 / Int(top), charging: charging,
                              precision: top == 100 ? .reportedPercent : .quantized))
    }
}
