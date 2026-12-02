/*
Protocol facts and hardware captures: phifogg/squire-gear (MIT)
04e622e57d1207e8836620360c12b06c5f6c15a9: devices.json, protocol.json, test_squire.py.
https://github.com/phifogg/squire-gear/blob/04e622e57d1207e8836620360c12b06c5f6c15a9/LICENSE

Full license in macos/THIRD-PARTY-NOTICES.
*/

// Omni pair-list facts cross-checked against SteveWang92/peripheral-battery-tray
// (MIT, Copyright (c) 2026 Steve Wang), 4959f3ea983c4865407f1f1133ece87c98c8efd4,
// crates/rog-battery/src/lib.rs, and seerge/g-helper f4b1435:app/Peripherals/PeripheralsProvider.cs.
// Expansion sources (wire facts; independent Swift implementation):
// HaloBattery hardware reports #231 (Azoth, Keris II Ace), #269 (Azoth X), #340 (Morph 96).
// https://github.com/HeyOkay/HaloBattery/issues/231
// https://github.com/HeyOkay/HaloBattery/issues/269
// https://github.com/HeyOkay/HaloBattery/issues/340
// RIGStats (MIT), d5cee0ba5525e29bfd03c3849fae98ac344309ea:
// docs/control-architecture.md, sensor-sidecar/Control/Lighting/OmniMouse.cs, and
// sensor-sidecar.Tests/fixtures/peripherals/dvalfrid-b650m-omni.log (Harpe and Azoth X).
// OpenAzoth (MIT), d3e8482fdd2f9916790f75e98b564e75672517c2: docs/PROTOCOL.md (Azoth cable framing).
// G-Helper f4b1435fecdee4b6bf4e9c0efa1d25944a8237b6:
// app/Peripherals/Keyboard/Models/Azoth.cs (Azoth X cable and both dedicated receiver PIDs).

import Foundation

enum ROGBattery {
    private static let vendor = 0x0b05
    private static let omniPID = 0x1ace
    private static let reportSize = 64

    enum Model: UInt16 {
        case azoth = 0x1a85
        case harpeAceAimLab = 0x1a94
        case falchion = 0x1b06
        case kerisAce = 0x1b18
        case harpeAceMini = 0x1b65
        case keris = 0x1c0e
        case azothX = 0x1c25
        case morph96 = 0x1cea

        init?(pairedPID: UInt16) {
            self.init(rawValue: pairedPID == 0x1b1a ? Self.kerisAce.rawValue : pairedPID)
        }

        init?(wiredPID: Int) {
            switch wiredPID {
            case 0x1a83: self = .azoth
            case 0x1b04: self = .falchion
            case 0x1c0c: self = .keris
            case 0x1c24: self = .azothX
            default: return nil
            }
        }

        var name: String {
            switch self {
            case .azoth: "ROG Azoth"
            case .azothX: "ROG Azoth X"
            case .falchion: "ROG Falchion RX Low Profile"
            case .morph96: "ROG Strix Morph 96 Wireless"
            case .keris: "ROG Keris II Origin"
            case .kerisAce: "ROG Keris II Ace"
            case .harpeAceAimLab: "ROG Harpe Ace Aim Lab Edition"
            case .harpeAceMini: "ROG Harpe Ace Mini"
            }
        }

        var isKeyboard: Bool {
            switch self {
            case .azoth, .azothX, .falchion, .morph96: true
            case .keris, .kerisAce, .harpeAceAimLab, .harpeAceMini: false
            }
        }

        var category: DeviceCategory { isKeyboard ? .keyboard : .mouse }
        var usagePage: Int { isKeyboard ? 0xff00 : 0xff01 }
        var wiredInterface: Int { isKeyboard ? 1 : 0 }
        var omniReportID: UInt8 { isKeyboard ? 2 : 3 }
        var command: UInt8 { isKeyboard ? 0x01 : 0x07 }

        var percentOffset: Int {
            // Falchion's earlier power field is a gauge; the exact percent is at offset 10.
            if self == .falchion { return 10 }
            return isKeyboard ? 5 : 4
        }

        var chargingOffset: Int { isKeyboard ? 8 : 9 }

        func isCharging(_ value: UInt8) -> Bool? {
            if !isKeyboard && self != .keris { return value != 0 }
            return value <= 1 ? value == 1 : nil
        }
    }

    enum Request {
        case pairedList
        case battery(Model, viaOmni: Bool)

        var endpoint: VendorHID.Endpoint {
            let usagePage: Int
            let interfaceNumber: Int
            switch self {
            case .pairedList:
                usagePage = 0xff02
                interfaceNumber = 2
            case let .battery(model, viaOmni):
                usagePage = model.usagePage
                interfaceNumber = viaOmni ? 2 : model.wiredInterface
            }
            return VendorHID.Endpoint(usagePage: usagePage, usage: 1, interfaceNumber: interfaceNumber,
                                      inputSize: reportSize, outputSize: reportSize)
        }

        var reportID: UInt8 {
            switch self {
            case .pairedList: return 1
            case let .battery(model, viaOmni): return viaOmni ? model.omniReportID : 0
            }
        }

        var bytes: [UInt8] {
            let prefix: [UInt8]
            switch self {
            case .pairedList:
                prefix = [1, 0xa0, 0, 0]
            case let .battery(model, viaOmni):
                let command: [UInt8] = [0x12, model.command]
                prefix = viaOmni ? [reportID] + command : command
            }
            return prefix + [UInt8](repeating: 0, count: reportSize - prefix.count)
        }

        func decode(_ report: [UInt8]) throws -> Reply? {
            let offset = reportID == 0 ? 0 : 1
            guard !report.isEmpty, offset == 0 || report[0] == reportID else { return nil }
            let payload = report.dropFirst(offset)
            if payload.starts(with: [0xff, 0xaa]) { throw Failure.unavailable }
            switch self {
            case .pairedList:
                guard payload.starts(with: [0xa0, 0]) else { return nil }
                guard report.count == reportSize else { throw Failure.invalidPairList }
                return .paired(try ROGBattery.pairedModels(report))
            case let .battery(model, _):
                guard payload.starts(with: [0x12, model.command]) else { return nil }
                guard report.count == reportSize else { throw Failure.invalidBattery }
                let percent = report[offset + model.percentOffset]
                guard percent <= 100, let charging = model.isCharging(report[offset + model.chargingOffset]) else {
                    throw Failure.invalidBattery
                }
                guard percent > 0 || charging else { throw Failure.unavailable }
                return .battery(Int(percent), charging: charging)
            }
        }
    }

    enum Reply {
        case paired([Model])
        case battery(Int, charging: Bool)
    }

    private enum Failure: LocalizedError {
        case invalidPairList
        case invalidBattery
        case unavailable
        case noMatchingReply

        var errorDescription: String? {
            switch self {
            case .invalidPairList: return "warning.omni_pairing_list"
            case .invalidBattery: return "protocol.invalidReport"
            case .unavailable: return "protocol.noReading"
            case .noMatchingReply: return "protocol.timeout"
            }
        }
    }

    typealias ReadReport = (Request, ([UInt8]) -> Bool) throws -> [UInt8]

    static func samples(for device: VendorUSBDevice, known: Set<String>? = nil) -> [DeviceSample]? {
        samples(for: device, known: known) { request, matching in
            try VendorHID.withSession(device: device, endpoint: request.endpoint) { session in
                try session.send(request.bytes, type: .output, reportID: request.reportID)
                return try session.receive(timeout: 0.4, matching: matching)
            }
        }
    }

    static func samples(for device: VendorUSBDevice, known: Set<String>? = nil, readReport: ReadReport) -> [DeviceSample]? {
        guard device.vendor == vendor else { return nil }
        if let model = Model(wiredPID: device.product) {
            guard known?.contains(device.id) ?? true else { return [] }
            return [battery(model, device: device, viaOmni: false, readReport: readReport)]
        }
        guard device.product == omniPID else { return nil }

        do {
            guard case let .paired(models) = try exchange(.pairedList, readReport: readReport) else {
                throw Failure.invalidPairList
            }
            guard !models.isEmpty else {
                return [receiver(device, detail: "protocol.noReading")]
            }
            return models.filter { known?.contains(rowID($0, device: device, viaOmni: true)) ?? true }
                .map { battery($0, device: device, viaOmni: true, readReport: readReport) }
        } catch {
            return [receiver(device, detail: error.localizedDescription)]
        }
    }

    private static func pairedModels(_ report: [UInt8]) throws -> [Model] {
        // Count at byte 3; four bytes per record from byte 5, with the radio PID
        // and the report ID. One keyboard and one mouse at most (ASUS FAQ 1050878).
        let count = Int(report[3])
        guard count <= 2 else { throw Failure.invalidPairList }
        var models: [Model] = []
        var ids: Set<UInt16> = []
        var channels: Set<UInt8> = []
        for index in 0..<count {
            let offset = 5 + index * 4
            let id = UInt16(report[offset]) | (UInt16(report[offset + 1]) << 8)
            let channel = report[offset + 2]
            guard id != 0, channel == 2 || channel == 3,
                  ids.insert(id).inserted, channels.insert(channel).inserted else {
                throw Failure.invalidPairList
            }
            if let model = Model(pairedPID: id) {
                guard model.omniReportID == channel else { throw Failure.invalidPairList }
                models.append(model)
            }
        }
        return models
    }

    private static func exchange(_ request: Request, readReport: ReadReport) throws -> Reply {
        var lastRejection: (any Error)?
        let report: [UInt8]
        do {
            report = try readReport(request) { incoming in
                do {
                    return try request.decode(incoming) != nil
                } catch {
                    // A provisional ff aa may be followed by a valid response.
                    lastRejection = error
                    return false
                }
            }
        } catch {
            throw lastRejection ?? error
        }
        guard let reply = try request.decode(report) else { throw Failure.noMatchingReply }
        return reply
    }

    private static func battery(_ model: Model, device: VendorUSBDevice, viaOmni: Bool,
                                readReport: ReadReport) -> DeviceSample {
        let id = rowID(model, device: device, viaOmni: viaOmni)
        let connection = viaOmni ? "ROG Omni · \(device.connection)" : device.connection
        let failureDetail: String
        do {
            guard case let .battery(percent, charging) = try exchange(.battery(model, viaOmni: viaOmni),
                                                                      readReport: readReport) else {
                throw Failure.invalidBattery
            }
            return DeviceSample(id: id, name: model.name, category: model.category, connection: connection,
                                percent: percent, detail: charging ? "protocol.charging" : "protocol.reported",
                                charging: charging,
                                precision: .reportedPercent)
        } catch {
            failureDetail = error.localizedDescription
        }
        return DeviceSample(id: id, name: model.name, category: model.category, connection: connection,
                            percent: nil, detail: failureDetail, charging: false)
    }

    private static func rowID(_ model: Model, device: VendorUSBDevice, viaOmni: Bool) -> String {
        viaOmni ? "\(device.id)-rog-\(String(model.rawValue, radix: 16))" : device.id
    }

    private static func receiver(_ device: VendorUSBDevice, detail: String) -> DeviceSample {
        DeviceSample(id: device.id, name: "ROG Omni Receiver", category: .receiver,
                     connection: device.connection, percent: nil, detail: detail, charging: false)
    }
}
