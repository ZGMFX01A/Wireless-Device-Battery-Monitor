import Foundation
import IOKit.hid

// Owner's capture, charging test and shutdown trace:
// https://github.com/LennardKittner/HyperHeadset/issues/59
enum HyperXCloudCoreBattery {
    enum Status: Equatable {
        case voltage(millivolts: Int, charging: Bool)
        case idle
    }

    static let reportID: UInt8 = 0xFF
    static let reportSize = 64
    static let endpoint = VendorHID.Endpoint(usagePage: 0xFF00, usage: 1, interfaceNumber: 3,
                                             featureSize: reportSize)
    static let request: [UInt8] = [reportID, 0x07, 0, 0xFD, 0x04, 0x0C, 0xF1, 0x02, 0x01, 0x04, 0xF0, 0x0C]
        + Array(repeating: 0, count: 52)

    static func matches(_ device: VendorUSBDevice) -> Bool {
        device.vendor == 0x0951 && device.product == 0x173F
            && device.productName?.lowercased() == "hyperx cloud core wireless hid"
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        // The owner identified the direct USB-C headset separately from the receiver.
        if device.vendor == 0x0951, device.product == 0x1740 {
            return [DeviceSample(id: device.id, name: "HyperX Cloud Core Wireless", category: .headset,
                                 connection: device.connection, percent: nil,
                                 detail: "protocol.hyperxCloudCoreWiredUnverified", charging: false)]
        }
        guard matches(device) else { return nil }
        do {
            let status = try VendorHID.withSession(device: device, endpoint: endpoint,
                                                   matchingReports: provesStatusReport) { session in
                try read(clock: { ProcessInfo.processInfo.systemUptime }, wait: Thread.sleep(forTimeInterval:), send: {
                    try session.send($0, type: .feature, reportID: reportID)
                }, receive: {
                    try session.getFeature(reportID: reportID, size: reportSize)
                })
            }
            return [sample(device, status: status)]
        } catch {
            return [sample(device, status: nil, failure: error.localizedDescription)]
        }
    }

    static func provesStatusReport(_ handle: IOHIDDevice) -> Bool {
        let elements = IOHIDDeviceCopyMatchingElements(handle, nil, 0) as? [IOHIDElement] ?? []
        var reports = Set<IOHIDElementCookie>()
        for element in elements where IOHIDElementGetType(element) == kIOHIDElementTypeFeature
            && IOHIDElementGetReportID(element) == UInt32(reportID) {
            var parent = IOHIDElementGetParent(element)
            while let collection = parent {
                if IOHIDElementGetUsagePage(collection) == 0xFF00 && IOHIDElementGetUsage(collection) == 1 { break }
                parent = IOHIDElementGetParent(collection)
            }
            guard parent != nil else { continue }
            guard IOHIDElementGetReportSize(element) == 8, IOHIDElementGetReportCount(element) == 63 else { return false }
            reports.insert(IOHIDElementGetCookie(element))
        }
        return reports.count == 1
    }

    static func read(clock: () -> TimeInterval, wait: (TimeInterval) -> Void, send: ([UInt8]) throws -> Void,
                     receive: () throws -> [UInt8]) throws -> Status {
        try send(request)
        let deadline = clock() + 0.15
        var sawIdle = false
        // The receiver can expose idle or an echo before a short-lived live response.
        for attempt in 0..<14 {
            let remaining = deadline - clock()
            guard remaining > 0 else { break }
            wait(min(remaining, attempt == 0 ? 0.02 : 0.01))
            guard clock() < deadline else { break }
            do {
                switch try decode(receive()) {
                case let .voltage(millivolts, charging): return .voltage(millivolts: millivolts, charging: charging)
                case .idle: sawIdle = true
                case nil: break
                }
            } catch VendorHID.Failure.timeout, VendorHID.Failure.invalidReport {
                continue
            }
        }
        if sawIdle { return .idle }
        throw VendorHID.Failure.timeout
    }

    static func decode(_ report: [UInt8]) -> Status? {
        guard report.count == reportSize else { return nil }
        if report.starts(with: [reportID, 0x01, 0]) { return .idle }
        guard report.starts(with: [reportID, 0x12, 0x05, 0xFE, 0x0C, 0x04, 0x1F, 0x0B, 0x01]),
              report[9] == 0x03 || report[9] == 0x05 else { return nil }
        let millivolts = Int(report[11]) | (Int(report[12]) << 8)
        guard (2500...5000).contains(millivolts) else { return nil }
        return .voltage(millivolts: millivolts, charging: report[9] == 0x05)
    }

    static func sample(_ device: VendorUSBDevice, status: Status?, failure: String = "protocol.noReading") -> DeviceSample {
        let millivolts: Int?
        let charging: Bool
        let detail: String
        switch status {
        case .voltage(let value, let onCharge): (millivolts, charging, detail) = (value, onCharge, "protocol.batteryVoltage")
        case .idle: (millivolts, charging, detail) = (nil, false, "protocol.receiverUnlinked")
        case nil: (millivolts, charging, detail) = (nil, false, failure)
        }
        return DeviceSample(id: device.id, name: "HyperX Cloud Core Wireless", category: .headset,
                            connection: "2.4 GHz · " + device.connection, percent: nil, detail: detail,
                            charging: charging, batteryMillivolts: millivolts)
    }
}
