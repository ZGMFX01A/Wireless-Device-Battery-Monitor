import Foundation
import IOKit.hid

// T520 Max identification, battery and charging captures from the upstream device owner:
// https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/issues/35
// https://github.com/qu1ncky/BatteryTray/pull/41
// HP Professor 1 status capture and the shared KYSONA receiver's safe feature query:
// https://github.com/HeyOkay/HaloBattery/issues/615
// https://github.com/HeyOkay/HaloBattery/pull/652/files
// AJ159 APEX 8K dock identity and feature-report captures:
// https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/issues/11
// https://github.com/Aiacos/ajazz-control-center/blob/develop/docs/protocols/mouse/aj_series_opcode_table.md#4--battery-model-0xf7-status-poll-then-get_feature-report-0x05
enum AjazzAdditionalBattery {
    enum Route {
        case t520Cable, t520Receiver, sharedReceiver, apex8K

        var endpoint: VendorHID.Endpoint {
            switch self {
            case .t520Cable, .t520Receiver:
                .init(usagePage: 0xFF01, usage: 0x10, interfaceNumber: 2, inputSize: 63, outputSize: 63)
            case .sharedReceiver:
                .init(usagePage: 0xFFFF, usage: 2, interfaceNumber: 2, featureSize: 33)
            case .apex8K:
                .init(usagePage: 0xFFFF, usage: 2, interfaceNumber: 2, featureSize: 64)
            }
        }
    }

    enum T520Query {
        case firmware, battery

        var request: [UInt8] {
            let prefix: [UInt8] = switch self {
            case .firmware: [0x55, 0x52, 1, 0, 0x1A]
            case .battery: [0x55, 0x30, 0xA5, 0x0B, 0x2E, 1, 1, 1]
            }
            return prefix + Array(repeating: 0, count: 63 - prefix.count)
        }

        func receives(_ frame: [UInt8]) -> Bool {
            switch self {
            case .firmware: AjazzAdditionalBattery.t520Firmware(frame) != nil
            case .battery: AjazzAdditionalBattery.t520Level(frame) != nil
            }
        }
    }

    struct Level: Equatable {
        let percent: Int?
        let charging: Bool
    }

    static let sharedRequest: [UInt8] = [0xF7] + Array(repeating: 0, count: 31)
    static let apexStatusRequest: [UInt8] = [0xF7] + Array(repeating: 0, count: 63)
    // Admit either reported maximum and require the numbered feature within the status collection.
    static let apexEndpoints = [Route.apex8K.endpoint, VendorHID.Endpoint(usagePage: 0xFFFF, usage: 2,
                                                                         interfaceNumber: 2, featureSize: 65)]
    private static let t520ExpectedFirmware = Array("20250830111206-T520-3395".utf8)

    static func route(vendor: Int, product: Int, name: String?) -> Route? {
        switch (vendor, product, name) {
        case (0xA8A4, 0x2266, "AJAZZ Mouse"): .t520Cable
        case (0xA8A5, 0x2266, "AJAZZ 2.4G"): .t520Receiver
        case (0x3151, 0x5031, "2.4G Wireless Mouse"): .sharedReceiver
        case (0x3151, 0x5007, _): .apex8K
        default: nil
        }
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard let route = route(vendor: device.vendor, product: device.product, name: device.productName) else { return nil }
        switch route {
        case .t520Cable, .t520Receiver: return [readT520(device: device, route: route)]
        case .sharedReceiver: return [readSharedReceiver(device: device, route: route)]
        case .apex8K: return [readApexDock(device)]
        }
    }

    private static func readT520(device: VendorUSBDevice, route: Route) -> DeviceSample {
        var identified = false
        let level: Level?
        var unavailable = "protocol.noReading"
        do {
            level = try VendorHID.withSession(device: device, endpoint: route.endpoint, matchingReports: {
                declaresReports($0, route: route)
            }) { session in
                try exchangeT520(onIdentified: { identified = true }) { query in
                    try session.send(query.request, type: .output, reportID: 0)
                    return try session.receive(timeout: 0.4, matching: query.receives)
                }
            }
        } catch {
            level = nil
            unavailable = error.localizedDescription
        }
        let receiver = route == .t520Receiver
        let detail = level.map { $0.charging ? "protocol.charging" : "protocol.reported" } ?? unavailable
        return DeviceSample(id: device.id, name: identified ? "AJAZZ T520 Max" : (device.productName ?? "AJAZZ"),
                            category: receiver && !identified ? .receiver : .mouse,
                            connection: (receiver ? "2.4 GHz · " : "") + device.connection,
                            percent: level?.percent, detail: detail, charging: level?.charging ?? false,
                            precision: level?.percent == nil ? nil : .reportedPercent)
    }

    private static func readSharedReceiver(device: VendorUSBDevice, route: Route) -> DeviceSample {
        let percent: Int?
        var unavailable = "protocol.noReading"
        do {
            percent = try VendorHID.withSession(device: device, endpoint: route.endpoint, matchingReports: {
                declaresReports($0, route: route)
            }) { session in
                try session.send(sharedRequest, type: .feature, reportID: 0)
                Thread.sleep(forTimeInterval: 0.05)
                return sharedLevel(try session.getFeature(reportID: 5, size: 33))
            }
        } catch {
            percent = nil
            unavailable = error.localizedDescription
        }
        return DeviceSample(id: device.id, name: "HP Professor 1 / KYSONA 2.4 GHz Receiver", category: .mouse,
                            connection: "2.4 GHz · " + device.connection, percent: percent,
                            detail: percent == nil ? unavailable : "protocol.chargeUnknown",
                            charging: false, precision: percent == nil ? nil : .reportedPercent)
    }

    private static func declaresReports(_ handle: IOHIDDevice, route: Route) -> Bool {
        let elements = IOHIDDeviceCopyMatchingElements(handle, nil, IOOptionBits(kIOHIDOptionsTypeNone))
            as? [IOHIDElement] ?? []
        var input = Set<UInt32>()
        var output = Set<UInt32>()
        var feature = Set<UInt32>()
        for element in elements {
            let id = IOHIDElementGetReportID(element)
            switch IOHIDElementGetType(element) {
            case kIOHIDElementTypeInput_Misc, kIOHIDElementTypeInput_Button,
                 kIOHIDElementTypeInput_Axis, kIOHIDElementTypeInput_ScanCodes: input.insert(id)
            case kIOHIDElementTypeOutput: output.insert(id)
            case kIOHIDElementTypeFeature: feature.insert(id)
            default: break
            }
        }
        switch route {
        case .t520Cable, .t520Receiver: return input == [0] && output == [0]
        case .sharedReceiver: return output.isEmpty && feature.contains(5)
        case .apex8K:
            return elements.contains { element in
                guard IOHIDElementGetType(element) == kIOHIDElementTypeFeature,
                      IOHIDElementGetReportID(element) == 5 else { return false }
                var parent = IOHIDElementGetParent(element)
                while let collection = parent {
                    if IOHIDElementGetCollectionType(collection) == kIOHIDElementCollectionTypeApplication {
                        return IOHIDElementGetUsagePage(collection) == 0xFFFF && IOHIDElementGetUsage(collection) == 2
                    }
                    parent = IOHIDElementGetParent(collection)
                }
                return false
            }
        }
    }

    private static func readApexDock(_ device: VendorUSBDevice) -> DeviceSample {
        let percent: Int?
        let detail: String
        do {
            percent = try VendorHID.withSession(device: device, endpoints: apexEndpoints, matchingReports: {
                declaresReports($0, route: .apex8K)
            }) { session in
                try readApexStatus(send: { try session.send($0, type: .feature, reportID: 0) }, receive: {
                    Thread.sleep(forTimeInterval: 0.03)
                    return try session.getFeature(reportID: $0, size: $1)
                })
            }
            detail = percent == nil ? "protocol.noReading" : "protocol.chargeUnknown"
        } catch {
            percent = nil
            detail = error.localizedDescription
        }
        return DeviceSample(id: device.id, name: "AJAZZ AJ159 APEX", category: .mouse,
                            connection: "2.4 GHz · " + device.connection, percent: percent, detail: detail,
                            charging: false, precision: percent == nil ? nil : .reportedPercent)
    }

    static func readApexStatus(send: ([UInt8]) throws -> Void, receive: (UInt8, Int) throws -> [UInt8]) throws -> Int? {
        try send(apexStatusRequest)
        let report = try receive(5, 65)
        guard (8...65).contains(report.count), report.starts(with: [5, 0, 0]),
              (1...100).contains(report[3]), report[4..<8].contains(where: { $0 != 0 }) else { return nil }
        return Int(report[3])
    }

    static func exchangeT520(onIdentified: () -> Void, exchange: (T520Query) throws -> [UInt8]) throws -> Level? {
        guard try t520Firmware(exchange(.firmware)) == t520ExpectedFirmware else { return nil }
        onIdentified()
        return try t520Level(exchange(.battery))
    }

    private static func t520Firmware(_ frame: [UInt8]) -> [UInt8]? {
        guard frame.count == 63, frame.starts(with: [0xAA, 0x52]) else { return nil }
        let end = 9 + Int(frame[8])
        guard (10...frame.count).contains(end) else { return nil }
        return Array(frame[9..<end].prefix(while: { $0 != 0 }))
    }

    static func t520Level(_ frame: [UInt8]) -> Level? {
        guard frame.count == 63, frame.starts(with: [0xAA, 0x30, 0xA5]),
              frame[4...7] == [0x0A, 1, 1, 1], frame[8] <= 100, frame[9] <= 1 else { return nil }
        let charging = frame[9] == 1
        guard frame[8] > 0 || charging else { return nil }
        return Level(percent: charging && frame[8] == 100 ? nil : Int(frame[8]), charging: charging)
    }

    static func sharedLevel(_ frame: [UInt8]) -> Int? {
        guard (8...33).contains(frame.count), frame.starts(with: [5, 0, 0]),
              (1...100).contains(frame[3]) else { return nil }
        return Int(frame[3])
    }
}
