import Foundation
import IOKit.hid

// Wire facts from the official Aurora catalog and driver, and the Maya X / TACHI captures:
// https://www.lamzu.net/Config/env-models.json
// https://www.lamzu.net/static/js/index-ByCqgqBi.js
// https://github.com/Sheroune/lamzu-battery-monitory/blob/master/src/device.rs
// https://github.com/HeyOkay/HaloBattery/issues/262
// Scyrox S-center's current device catalog, report transport, and card reader:
// https://gaming.scyrox.net/products.js?v=1.0.28
// https://gaming.scyrox.net/protocol.js?v=1.0.28
// https://gaming.scyrox.net/app.js?v=1.0.28
enum LamzuScyroxBattery {
    enum Family {
        case lamzu, scyrox

        var receiverName: String { self == .lamzu ? "LAMZU 2.4 GHz Receiver" : "Scyrox 2.4 GHz Receiver" }

        var endpoint: VendorHID.Endpoint {
            switch self {
            case .lamzu:
                return .init(usagePage: 0xFFFF, usage: 0, interfaceNumber: 2, featureSize: 64)
            case .scyrox:
                return .init(usagePage: 0xFF00, usage: nil, inputSize: 64, outputSize: 64)
            }
        }
    }

    struct Model {
        let family: Family
        let name: String
        let receiver: Bool
    }

    struct Identity: Equatable {
        let vendor: Int
        let product: Int
    }

    struct Level: Equatable {
        let percent: Int
        let powered: Bool
    }

    enum Status: Equatable {
        case level(name: String, level: Level)
        case unlinked
        case unknownIdentity
    }

    enum LamzuQuery {
        case identity, battery

        var request: [UInt8] {
            let fields: [UInt8]
            switch self {
            case .identity: fields = [0, 0, 1, 6, 0, 0x8B, 2]
            case .battery: fields = [0, 0, 2, 2, 0, 0x83]
            }
            return fields + Array(repeating: 0, count: 64 - fields.count)
        }
    }

    static func model(vendor: Int, product: Int) -> Model? {
        if let name = lamzuWiredName(vendor: vendor, product: product) {
            return .init(family: .lamzu, name: name, receiver: false)
        }
        switch (vendor, product) {
        case (0x373E, 0x001D), (0x373E, 0x001E), (0x373E, 0x0016),
             (0x37B0, 0x000B), (0x37B0, 0x000C), (0x37B0, 0x0013), (0x37B0, 0x0015),
             (0x37B0, 0x002A), (0x37B0, 0x002B), (0x37B0, 0x0036), (0x37B0, 0x003B),
             (0x37B0, 0x003F), (0x37B0, 0x0048):
            return .init(family: .lamzu, name: Family.lamzu.receiverName, receiver: true)
        default:
            break
        }
        guard vendor == 0x395A else { return nil }
        if let name = scyroxWiredName(product: product) {
            return .init(family: .scyrox, name: name, receiver: false)
        }
        guard [0x0004, 0x0006, 0x0008, 0x000A, 0x000C, 0x000E].contains(product) else { return nil }
        return .init(family: .scyrox, name: Family.scyrox.receiverName, receiver: true)
    }

    private static func lamzuWiredName(vendor: Int, product: Int) -> String? {
        switch (vendor, product) {
        case (0x373E, 0x001C), (0x37B0, 0x003A), (0x37B0, 0x0044): "LAMZU Maya X"
        case (0x37B0, 0x001F): "LAMZU Maya X V2"
        case (0x37B0, 0x0011), (0x37B0, 0x003C), (0x37B0, 0x0050): "LAMZU Maya"
        case (0x37B0, 0x0005): "LAMZU TACHI"
        case (0x37B0, 0x0028), (0x37B0, 0x003E): "LAMZU Atlantis Mini"
        default: nil
        }
    }

    private static func scyroxWiredName(product: Int) -> String? {
        switch product {
        case 0x0003: "Scyrox V12L"
        case 0x0005: "Scyrox V12M"
        case 0x0007: "Scyrox V12L Ultra"
        case 0x0009: "Scyrox V12M Ultra"
        case 0x000B: "Scyrox V6S"
        case 0x000D: "Scyrox V8S"
        default: nil
        }
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard let model = model(vendor: device.vendor, product: device.product) else { return nil }
        do {
            let status = try VendorHID.withSession(device: device, endpoint: model.family.endpoint, matchingReports: {
                declaresReports($0, family: model.family)
            }) { session in
                switch model.family {
                case .lamzu:
                    return try readLamzu(model: model) { query in
                        try session.send(query.request, type: .feature, reportID: 0)
                        Thread.sleep(forTimeInterval: 0.1)
                        return try session.getFeature(reportID: 0, size: 64)
                    }
                case .scyrox:
                    try session.send(scyroxRequest(), type: .output, reportID: 8)
                    let report = try session.receive(timeout: 0.55) {
                        scyroxReply($0, model: model, product: device.product) != nil
                    }
                    return scyroxReply(report, model: model, product: device.product)
                }
            }
            return [row(for: device, model: model, status: status)]
        } catch {
            return [row(for: device, model: model, status: nil, failure: error.localizedDescription)]
        }
    }

    private static func declaresReports(_ handle: IOHIDDevice, family: Family) -> Bool {
        let elements = IOHIDDeviceCopyMatchingElements(handle, nil, IOOptionBits(kIOHIDOptionsTypeNone))
            as? [IOHIDElement] ?? []
        var inputs = Set<UInt32>()
        var outputs = Set<UInt32>()
        var features = Set<UInt32>()
        for element in elements {
            let id = IOHIDElementGetReportID(element)
            switch IOHIDElementGetType(element) {
            case kIOHIDElementTypeInput_Misc, kIOHIDElementTypeInput_Button,
                 kIOHIDElementTypeInput_Axis, kIOHIDElementTypeInput_ScanCodes:
                inputs.insert(id)
            case kIOHIDElementTypeOutput: outputs.insert(id)
            case kIOHIDElementTypeFeature: features.insert(id)
            default: break
            }
        }
        return family == .lamzu ? features == [0] : inputs == [8] && outputs == [8]
    }

    static func readLamzu(model: Model, exchange: (LamzuQuery) throws -> [UInt8]) throws -> Status? {
        if !model.receiver {
            guard let level = try lamzuLevel(exchange(.battery)), level.percent > 0 else { return nil }
            return .level(name: model.name, level: level)
        }
        // Aurora's power reply has no model ID. The receiver's PID alone is insufficient.
        guard let before = try lamzuIdentity(exchange(.identity)),
              let name = lamzuWiredName(vendor: before.vendor, product: before.product) else {
            return .unknownIdentity
        }
        guard let level = try lamzuLevel(exchange(.battery)) else { return nil }
        guard level.percent > 0 else { return .unlinked }
        guard try lamzuIdentity(exchange(.identity)) == before else { return .unknownIdentity }
        return .level(name: name, level: level)
    }

    private static func lamzuMarker(in report: [UInt8]) -> Int? {
        guard report.count == 64 || report.count == 65 else { return nil }
        if report.count == 64 && report[0] == 0xA1 { return 0 }
        if report[0] == 0 && report[1] == 0xA1 { return 1 }
        return nil
    }

    static func lamzuIdentity(_ report: [UInt8]) -> Identity? {
        guard let start = lamzuMarker(in: report), report[start + 5] == 0x8B else { return nil }
        let vendor = Int(report[start + 8]) << 8 | Int(report[start + 9])
        let product = Int(report[start + 10]) << 8 | Int(report[start + 11])
        return Identity(vendor: vendor, product: product)
    }

    static func lamzuLevel(_ report: [UInt8]) -> Level? {
        guard let start = lamzuMarker(in: report), report[start + 3] == 2, report[start + 5] == 0x83,
              report[start + 6] <= 1, report[start + 7] <= 100 else { return nil }
        return Level(percent: Int(report[start + 7]), powered: report[start + 6] == 1)
    }

    static func scyroxRequest() -> [UInt8] {
        [0x08, 0x2E] + Array(repeating: 0, count: 61) + [0x36]
    }

    static func scyroxReply(_ report: [UInt8], model: Model, product: Int) -> Status? {
        guard report.count == 64, report.starts(with: [0x08, 0x2E]), report[62] == 0,
              report.prefix(63).reduce(0, &+) == report[63], report[4..<16].contains(where: { $0 != 0 }),
              report[4] <= 100, report[5] <= 1, report[6] <= 1 else { return nil }
        if model.receiver && report[6] == 0 { return .unlinked }
        let vendor = Int(report[12]) | Int(report[13]) << 8
        let activeProduct = Int(report[14]) | Int(report[15]) << 8
        guard vendor == 0x395A, model.receiver || activeProduct == product,
              let name = scyroxWiredName(product: activeProduct) else { return .unknownIdentity }
        return .level(name: name, level: .init(percent: Int(report[4]), powered: report[5] == 1))
    }

    static func row(for device: VendorUSBDevice, model: Model, status: Status?,
                    failure: String = "protocol.noReading") -> DeviceSample {
        let connection = model.receiver ? "2.4 GHz · " + device.connection : device.connection
        if case .level(let name, let level) = status {
            return DeviceSample(id: device.id, name: name, category: .mouse, connection: connection,
                                percent: level.percent, detail: level.powered ? "protocol.usbPower" : "protocol.reported",
                                charging: level.powered, precision: .reportedPercent)
        }
        return DeviceSample(id: device.id, name: model.name, category: model.receiver ? .receiver : .mouse,
                            connection: connection, percent: nil,
                            detail: status == .unlinked ? "protocol.receiverUnlinked" : failure, charging: false)
    }
}
