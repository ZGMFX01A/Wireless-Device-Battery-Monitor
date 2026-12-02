import Foundation
import IOKit.hid

// HECATE status GETs were recorded on both connections by
// SHISGAY114514/pulse-wireless-battery (538cf29, edifier_proto.py and tests).
// JBL HIDV3 framing and the model list come from QuantumENGINE 2.9.4 as
// documented in maoleng/Wireless-Device-Battery-Monitor (22e3e85, src/drivers/jbl.cpp).
// 666mille/MyJBxHeadsetControl (312b57b, jbl-path.ts and jbl-device.ts)
// independently verifies the 950 receiver's interface and its link-status GET.
enum HecateJBLBattery {
    enum Format: Equatable {
        case hecateReceiver, hecateCable, jbl
    }

    enum Report: Hashable {
        case input(UInt32), output(UInt32), feature(UInt32)
    }

    struct Model {
        let name: String
        let format: Format
        let receiver: Bool
        var interface: Int? = nil
        var checksJBLLink = false

        var endpoint: VendorHID.Endpoint {
            switch format {
            case .hecateReceiver, .hecateCable:
                .init(usagePage: 0xFF02, usage: 2, interfaceNumber: 3, inputSize: 64, outputSize: 64)
            case .jbl:
                .init(usagePage: 0xFF12, usage: nil, interfaceNumber: interface, inputSize: 64, featureSize: 64)
            }
        }

        var reports: Set<Report> {
            switch format {
            case .hecateReceiver: [.input(0xD0), .output(0xD0)]
            case .hecateCable: [.input(0xE0), .output(0xE0)]
            case .jbl: [.input(0x86), .feature(0x88)]
            }
        }
    }

    enum Query: Equatable {
        case hecateReceiver, hecateCable, jblLink, jblBattery

        var reportID: UInt8 {
            switch self {
            case .hecateReceiver: 0xD0
            case .hecateCable: 0xE0
            case .jblLink, .jblBattery: 0x88
            }
        }

        var type: VendorHID.ReportType {
            switch self {
            case .hecateReceiver, .hecateCable: .output
            case .jblLink, .jblBattery: .feature
            }
        }

        var bytes: [UInt8] {
            let prefix: [UInt8]
            switch self {
            case .hecateReceiver, .hecateCable:
                prefix = [reportID, 0x35, 0xBB, 1, 0]
            case .jblLink, .jblBattery:
                prefix = [reportID, 0, 0xDD, 1, 0, 1, 0, 2, 0, jblFeature, 0]
            }
            return prefix + Array(repeating: 0, count: 64 - prefix.count)
        }

        var jblFeature: UInt8 { self == .jblLink ? 0x35 : 0x0D }
    }

    enum Status: Equatable {
        case offline
        case level(percent: Int, charging: Bool)
    }

    static func model(vendor: Int, product: Int) -> Model? {
        if vendor == 0x35BB {
            switch product {
            case 0xA00B: return .init(name: "HECATE G5 Max", format: .hecateReceiver, receiver: true)
            case 0xA211: return .init(name: "HECATE G5 Max", format: .hecateCable, receiver: false)
            default: return nil
            }
        }
        guard vendor == 0x0ECB else { return nil }
        switch product {
        case 0x218D: return .init(name: "JBL Quantum 520 Wireless", format: .jbl, receiver: true)
        case 0x218E: return .init(name: "JBL Quantum 520 Wireless", format: .jbl, receiver: false)
        case 0x2125: return .init(name: "JBL Quantum 650 Wireless", format: .jbl, receiver: true)
        case 0x2126: return .init(name: "JBL Quantum 650 Wireless", format: .jbl, receiver: false)
        case 0x2127:
            return .init(name: "JBL Quantum 950 Wireless", format: .jbl, receiver: true,
                         interface: 5, checksJBLLink: true)
        case 0x2128: return .init(name: "JBL Quantum 950 Wireless", format: .jbl, receiver: false)
        default: return nil
        }
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard let model = model(vendor: device.vendor, product: device.product) else { return nil }
        do {
            let status = try VendorHID.withSession(device: device, endpoint: model.endpoint, matchingReports: { handle in
                model.reports.isSubset(of: descriptorReports(handle))
            }) { session in
                try read(model: model) { query, matches in
                    try session.send(query.bytes, type: query.type, reportID: query.reportID)
                    return try session.receive(timeout: 0.8, matching: matches)
                }
            }
            return [row(for: device, model: model, status: status)]
        } catch {
            return [row(for: device, model: model, status: nil, failure: error.localizedDescription)]
        }
    }

    private static func descriptorReports(_ handle: IOHIDDevice) -> Set<Report> {
        let elements = IOHIDDeviceCopyMatchingElements(handle, nil, IOOptionBits(kIOHIDOptionsTypeNone))
            as? [IOHIDElement] ?? []
        return Set(elements.compactMap { element in
            let id = IOHIDElementGetReportID(element)
            switch IOHIDElementGetType(element) {
            case kIOHIDElementTypeInput_Misc, kIOHIDElementTypeInput_Button,
                 kIOHIDElementTypeInput_Axis, kIOHIDElementTypeInput_ScanCodes:
                return .input(id)
            case kIOHIDElementTypeOutput: return .output(id)
            case kIOHIDElementTypeFeature: return .feature(id)
            default: return nil
            }
        })
    }

    static func read(model: Model, exchange: (Query, ([UInt8]) -> Bool) throws -> [UInt8]) throws -> Status? {
        switch model.format {
        case .hecateReceiver, .hecateCable:
            let query: Query = model.receiver ? .hecateReceiver : .hecateCable
            let report = try exchange(query) { hecateReply($0, query: query) != nil }
            return hecateReply(report, query: query)
        case .jbl:
            if model.checksJBLLink {
                // The Quantum 950 base can answer after the headset disconnects.
                let link = try exchange(.jblLink) { jblLinked($0) != nil }
                guard let linked = jblLinked(link) else { return nil }
                guard linked else { return .offline }
            }
            let report = try exchange(.jblBattery) { jblBattery($0) != nil }
            return jblBattery(report)
        }
    }

    private static func hecateReply(_ bytes: [UInt8], query: Query) -> Status? {
        let length: UInt8 = query == .hecateReceiver ? 10 : 7
        guard bytes.count == 64, bytes.starts(with: [query.reportID, 0x35, 0xBB, length, 0]),
              bytes[5] <= 1, bytes[7] <= 1 else { return nil }
        guard bytes[5] == 1 else { return .offline }
        guard bytes[6] <= 100 else { return nil }
        return .level(percent: Int(bytes[6]), charging: bytes[7] == 1)
    }

    private static func jblValue(_ bytes: [UInt8], query: Query) -> UInt8? {
        guard bytes.count == 64, bytes.starts(with: [0x86, 0, 0xDD, 1, 0, 1, 0]),
              bytes[10] & 0x80 == 0, bytes[11] == query.jblFeature, bytes[12] == 0 else { return nil }
        let size = Int(bytes[13]) | Int(bytes[14]) << 8
        guard (1...(bytes.count - 15)).contains(size) else { return nil }
        return bytes[15]
    }

    private static func jblLinked(_ bytes: [UInt8]) -> Bool? {
        switch jblValue(bytes, query: .jblLink) {
        case 0x00: return false
        case 0x80: return true
        default: return nil
        }
    }

    private static func jblBattery(_ bytes: [UInt8]) -> Status? {
        guard let value = jblValue(bytes, query: .jblBattery), value & 0x7F <= 100 else { return nil }
        return .level(percent: Int(value & 0x7F), charging: value & 0x80 != 0)
    }

    static func row(for device: VendorUSBDevice, model: Model, status: Status?,
                    failure: String = "protocol.noReading") -> DeviceSample {
        let level: Int?
        let charging: Bool
        let detail: String
        switch status {
        case .level(let percent, let isCharging):
            level = percent
            charging = isCharging
            detail = isCharging ? "protocol.charging" : "protocol.reported"
        case .offline:
            level = nil
            charging = false
            detail = "protocol.receiverUnlinked"
        case nil:
            level = nil
            charging = false
            detail = failure
        }
        return DeviceSample(id: device.id, name: model.name, category: .headset,
                            connection: model.receiver ? "2.4 GHz · " + device.connection : device.connection,
                            percent: level, detail: detail, charging: charging,
                            precision: level == nil ? nil : .reportedPercent)
    }
}
