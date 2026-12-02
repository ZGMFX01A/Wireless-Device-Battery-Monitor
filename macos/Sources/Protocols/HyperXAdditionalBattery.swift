import Foundation
import IOKit.hid

// Independently implemented from published protocol and hardware observations.
// Cloud Flight: Sapd/HeadsetControl, kondinskis/hyperx-cloud-flight and
// wushuai0802/myfinder-device-battery's 0951:1723 capture.
// Flight S: TERABAYTYCH/hyperx-cloud-flight-s-macos and BatteryHub issue #348.
// Stinger Core: davidsantanaalves/HyperBatteryMonitor and PRs #6 / #16.
// Cloud II: HeadsetControl, LennardKittner/HyperHeadset and the 1718 dump in HaloBattery #192.
// Mice: OpenMouse-Project/mouse-protocol, PMarinov1994/ngenuity-linux-cli,
// santeri3700/hyperx_pulsefire_dart_reverse_engineering, and BatteryHub hardware reports.
// Kingston Dart USB descriptor and stock heartbeat: Kota0674/pulsedart, re/vendor_protocol.md.
// Kingston Flight PlayStation: franco314/hyperx-battery, PLAN.md. HP 0C8C: BatteryHub #565.
enum HyperXAdditionalBattery {
    enum Format: Equatable {
        case flight, flightPlayStation, flightS, cloudIIKingston, cloudIIHP, stingerKingston, stingerHP, stingerRaw
        case haste, dart, dartWired, universal, unknownProtocol
    }

    struct Model {
        let name: String
        let format: Format
        let category: DeviceCategory
        var wireless = true
        var universalInterface: Int? = 2

        var endpoints: [VendorHID.Endpoint] {
            switch format {
            case .flight:
                return [0xFF53, 0xFF90].map { .init(usagePage: $0, usage: 0x0303, inputSize: 20, outputSize: 20) }
            case .flightPlayStation:
                return [.init(usagePage: 0xFF90, usage: 0x0303, interfaceNumber: 3, inputSize: 20, outputSize: 20)]
            case .flightS:
                return [.init(usagePage: 0xFF13, usage: 1, interfaceNumber: 5, outputSize: 62)]
            case .cloudIIKingston:
                return [.init(usagePage: 0xFF13, usage: 1, interfaceNumber: 3, outputSize: 62)]
            case .cloudIIHP:
                return [.init(usagePage: 0xFF90, usage: 0x0303, interfaceNumber: 3, inputSize: 20, outputSize: 52)]
            case .stingerKingston, .stingerHP:
                return [.init(usagePage: 0xFF00, usage: 1, interfaceNumber: 3)]
            case .stingerRaw:
                return [.init(usagePage: 0xFF00, usage: 1, interfaceNumber: 3, featureSize: 64)]
            case .haste, .dart:
                return [.init(usagePage: 0xFF00, usage: 1, interfaceNumber: 2, inputSize: 64, outputSize: 64)]
            case .dartWired:
                return [.init(usagePage: 0xFF13, usage: 1, interfaceNumber: 1, inputSize: 64, outputSize: 64)]
            case .universal:
                return [.init(usagePage: 0xFF00, usage: 1, interfaceNumber: universalInterface,
                              inputSize: 64, outputSize: 64)]
            case .unknownProtocol:
                return []
            }
        }

        var query: Query? {
            switch format {
            case .flight, .flightPlayStation: .flight
            case .flightS, .cloudIIKingston: .flightS
            case .cloudIIHP: .cloudIIHP
            case .haste, .dart, .dartWired: .heartbeat
            case .universal: .rfBattery
            case .stingerKingston, .stingerHP, .stingerRaw, .unknownProtocol: nil
            }
        }
    }

    struct Query: Equatable {
        let reportID: UInt8
        let prefix: [UInt8]
        let size: Int

        var bytes: [UInt8] { prefix + Array(repeating: 0, count: size - prefix.count) }

        static let flight = Query(reportID: 0x21, prefix: [0x21, 0xFF, 0x05], size: 20)
        static let flightS = Query(reportID: 0x06, prefix: [
            0x06, 0, 0x02, 0, 0x9A, 0, 0, 0x68, 0x4A, 0x8E, 0x0A, 0, 0, 0, 0xBB, 0x02
        ], size: 62)
        static let cloudIIHP = Query(reportID: 0x06, prefix: [0x06, 0xFF, 0xBB, 0x02], size: 52)
        static let cloudIIHPCharge = Query(reportID: 0x06, prefix: [0x06, 0xFF, 0xBB, 0x03], size: 52)
        static let cloudIIKingstonCharge = Query(reportID: 0x06, prefix: Array(flightS.prefix.dropLast()) + [3], size: 62)
        static let heartbeat = Query(reportID: 0, prefix: [0x51], size: 64)
        static let rfLink = Query(reportID: 0x52, prefix: [0x52, 0x01], size: 64)
        static let rfBattery = Query(reportID: 0x50, prefix: [0x50, 0x02], size: 64)
    }

    enum Charge { case onBattery, charging, full, unknown }

    enum Status: Equatable {
        case battery(percent: Int, charge: Charge, estimated: Bool = false)
        case voltage(millivolts: Int, charge: Charge = .unknown)
        case chargingWithoutLevel
        case offline
        case unavailable
    }

    static func model(vendor: Int, product: Int, productName: String? = nil) -> Model? {
        switch (vendor, product) {
        case (0x0951, 0x16C4), (0x0951, 0x1723):
            Model(name: "HyperX Cloud Flight Wireless", format: .flight, category: .headset)
        case (0x0951, 0x1749):
            Model(name: "HyperX Cloud Flight for PlayStation", format: .flightPlayStation, category: .headset)
        case (0x03F0, 0x0C8C):
            Model(name: "HyperX Cloud Flight for PlayStation", format: .unknownProtocol, category: .headset)
        case (0x0951, 0x16EA):
            Model(name: "HyperX Cloud Flight S", format: .flightS, category: .headset)
        case (0x0951, 0x1718):
            Model(name: "HyperX Cloud II Wireless (Kingston)", format: .cloudIIKingston, category: .headset)
        case (0x03F0, 0x0696), (0x03F0, 0x018B):
            Model(name: "HyperX Cloud II Wireless", format: .cloudIIHP, category: .headset)
        case (0x0951, 0x170B):
            Model(name: "HyperX Cloud Stinger Core Wireless + 7.1", format: .stingerKingston, category: .headset)
        case (0x0951, 0x1713):
            // BatteryTray records this exact receiver and the 3702 mV owner sample.
            Model(name: "HyperX Cloud Stinger Core Wireless", format: .stingerRaw, category: .headset)
        case (0x03F0, 0x0A93):
            Model(name: "HyperX Cloud Stinger Core Wireless (PlayStation)", format: .stingerHP, category: .headset)
        case (0x03F0, 0x0B93):
            Model(name: "HyperX Cloud Stinger Core Wireless (PlayStation)", format: .unknownProtocol, category: .headset)
        case (0x03F0, 0x0A8E):
            Model(name: "HyperX Cloud Stinger Core Wireless DTS", format: .stingerHP, category: .headset)
        case (0x03F0, 0x028E), (0x03F0, 0x048E):
            Model(name: "HyperX Pulsefire Haste Wireless", format: .haste, category: .mouse, wireless: product == 0x028E)
        case (0x0951, 0x16E1):
            Model(name: "HyperX Pulsefire Dart", format: .dart, category: .mouse)
        case (0x0951, 0x16E2):
            Model(name: "HyperX Pulsefire Dart", format: .dartWired, category: .mouse, wireless: false)
        case (0x03F0, 0x068E):
            Model(name: "HyperX Pulsefire Dart", format: .unknownProtocol, category: .mouse)
        case (0x03F0, 0x0D97), (0x03F0, 0x0F98):
            // Treat USB strings as display metadata only on IDs used by a family.
            Model(name: hasteTwoName(productName), format: .universal, category: .mouse)
        case (0x03F0, 0x0AB5), (0x03F0, 0x0DA0):
            // The read was verified on both mice in BatteryHub. Require the
            // recorded vendor collection and full NGENUITY report signature.
            Model(name: product == 0x0AB5 ? "HyperX Pulsefire Haste 2 Core Wireless" : "HyperX Pulsefire Haste 2 Mini",
                  format: .universal, category: .mouse, universalInterface: nil)
        default:
            nil
        }
    }

    private static func hasteTwoName(_ productName: String?) -> String {
        let names = ["HyperX Pulsefire Haste 2 Wireless", "HyperX Pulsefire Haste 2 Mini Wireless", "HyperX Pulsefire Haste 2 Mini"]
        let observed = productName?.trimmingCharacters(in: .whitespacesAndNewlines)
        return names.first { observed?.caseInsensitiveCompare($0) == .orderedSame } ?? "HyperX Pulsefire Haste 2"
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard let model = model(vendor: device.vendor, product: device.product, productName: device.productName) else { return nil }
        if model.format == .unknownProtocol { return [sample(device, model: model, status: .unavailable)] }
        let checkReports: ((IOHIDDevice) -> Bool)? = switch model.format {
        case .universal: declaresUniversalReports
        case .stingerRaw: HyperXCloudCoreBattery.provesStatusReport
        default: nil
        }
        do {
            let status = try VendorHID.withSession(device: device, endpoints: model.endpoints, matchingReports: checkReports) { session in
                if model.query == nil {
                    guard let featureSize = session.featureReportSize else { throw VendorHID.Failure.endpoint }
                    return try readStinger(model: model, featureSize: featureSize, send: {
                        try session.send($0.bytes, type: .feature, reportID: $0.reportID)
                    }, receive: {
                        Thread.sleep(forTimeInterval: 0.02)
                        return try session.getFeature(reportID: 0xFF, size: featureSize)
                    })
                }
                return try readOutput(model: model) { query, accepts in
                    try session.send(query.bytes, type: .output, reportID: query.reportID)
                    if model.format == .universal { Thread.sleep(forTimeInterval: 0.010) }
                    if model.format == .cloudIIHP || model.format == .cloudIIKingston { Thread.sleep(forTimeInterval: 0.10) }
                    let timeout = model.format == .flight || model.format == .flightPlayStation ? 2.0 : 0.75
                    return try session.receive(timeout: timeout, matching: accepts)
                }
            }
            let reading = model.format == .universal ? HasteLinkState.shared.apply(status, hostID: device.hostID) : status
            return [sample(device, model: model, status: reading)]
        } catch {
            return [sample(device, model: model, status: nil, failure: error.localizedDescription)]
        }
    }

    private static func declaresUniversalReports(_ handle: IOHIDDevice) -> Bool {
        let elements = IOHIDDeviceCopyMatchingElements(handle, nil, 0) as? [IOHIDElement] ?? []
        var input = Set<UInt32>()
        var output = Set<UInt32>()
        for element in elements where IOHIDElementGetReportSize(element) == 8 && IOHIDElementGetReportCount(element) == 63 {
            let id = IOHIDElementGetReportID(element)
            switch IOHIDElementGetType(element) {
            case kIOHIDElementTypeInput_Misc: input.insert(id)
            case kIOHIDElementTypeOutput: output.insert(id)
            default: break
            }
        }
        return matchesUniversalReports(input: input, output: output)
    }

    static func matchesUniversalReports(input: Set<UInt32>, output: Set<UInt32>) -> Bool {
        input.isSuperset(of: [0x51, 0x53]) && output.isSuperset(of: [0x50, 0x52])
    }

    struct HasteLinkObservation {
        private var wasOffline = false
        private var stableAt: TimeInterval = 0

        mutating func apply(_ status: Status?, now: TimeInterval) -> Status? {
            if status == .offline {
                wasOffline = true
                return status
            }
            guard case .battery = status else { return status }
            if wasOffline {
                // A Core Wireless has been measured reporting a transient 40%
                // for up to five seconds after RF link-up.
                stableAt = now + 6
                wasOffline = false
            }
            return now >= stableAt ? status : .unavailable
        }
    }

    private final class HasteLinkState: @unchecked Sendable {
        static let shared = HasteLinkState()
        private let lock = NSLock()
        private var receivers: [UInt64: (observation: HasteLinkObservation, lastSeen: TimeInterval)] = [:]

        func apply(_ status: Status?, hostID: UInt64) -> Status? {
            let now = ProcessInfo.processInfo.systemUptime
            return lock.withLock {
                receivers = receivers.filter { now - $0.value.lastSeen <= 600 }
                var observation = receivers[hostID]?.observation ?? HasteLinkObservation()
                let value = observation.apply(status, now: now)
                receivers[hostID] = (observation, now)
                return value
            }
        }
    }

    static func sample(_ device: VendorUSBDevice, model: Model, status: Status?,
                       failure: String = "protocol.noReading") -> DeviceSample {
        let percent: Int?
        let charging: Bool
        let precision: BatteryPrecision?
        let millivolts: Int?
        let detail: String
        switch status {
        case .battery(let value, let charge, let estimated):
            percent = value
            precision = estimated ? .estimated : .reportedPercent
            millivolts = nil
            charging = charge == .charging
            switch charge {
            case .charging: detail = "protocol.charging"
            case .full: detail = "protocol.charged"
            case .unknown: detail = "protocol.chargeUnknown"
            case .onBattery: detail = estimated ? "protocol.estimatedVoltage" : "protocol.reported"
            }
        case .voltage(let value, let charge):
            percent = nil
            charging = charge == .charging
            precision = nil
            millivolts = value
            detail = charge == .unknown ? "protocol.batteryVoltageChargeUnknown" : "protocol.batteryVoltage"
        case .chargingWithoutLevel:
            (percent, charging, precision, millivolts, detail) = (nil, true, nil, nil, "protocol.charging")
        case .offline:
            (percent, charging, precision, millivolts, detail) = (nil, false, nil, nil, "protocol.receiverUnlinked")
        case .unavailable:
            (percent, charging, precision, millivolts, detail) = (nil, false, nil, nil, "protocol.noReading")
        case nil:
            (percent, charging, precision, millivolts, detail) = (nil, false, nil, nil, failure)
        }
        let connection = model.wireless ? "2.4 GHz · " + device.connection : device.connection
        return DeviceSample(id: device.id, name: model.name, category: model.category, connection: connection,
                            percent: percent, detail: detail, charging: charging, precision: precision,
                            batteryMillivolts: millivolts)
    }

    static func readOutput(model: Model, exchange: (Query, ([UInt8]) -> Bool) throws -> [UInt8]) throws -> Status? {
        guard let query = model.query else { return nil }
        if model.format == .universal {
            do {
                let response = try exchange(.rfLink) { rfLink($0) != nil }
                guard let linked = rfLink(response) else { return nil }
                if !linked { return .offline }
            } catch VendorHID.Failure.timeout {
                // A missed link response after reconnect doesn't rule out a
                // fresh battery response from the same vendor collection.
            }
        }
        let response = try exchange(query) { outputReply($0, format: model.format) != nil }
        let status = outputReply(response, format: model.format)
        if case .battery(let percent, _, _) = status, model.format == .cloudIIHP || model.format == .cloudIIKingston {
            let chargeQuery = model.format == .cloudIIHP ? Query.cloudIIHPCharge : Query.cloudIIKingstonCharge
            let reading = try? exchange(chargeQuery) { cloudIIFrame($0, format: model.format, command: 3) && $0[4] <= 2 }
            return .battery(percent: percent, charge: reading.map { charge($0[4]) } ?? .unknown)
        }
        return status
    }

    private static func rfLink(_ frame: [UInt8]) -> Bool? {
        guard frame.count == 64, frame.starts(with: [0x53, 0x01]), frame[2] <= 1 else { return nil }
        return frame[2] == 1
    }

    static func outputReply(_ frame: [UInt8], format: Format) -> Status? {
        switch format {
        case .flight, .flightPlayStation:
            if format == .flight && frame == [0x64, 0x03] { return .offline }
            guard frame.count == 20 || (format == .flight && frame.count == 15),
                  frame.starts(with: Query.flight.prefix) else { return nil }
            let voltage = Int(frame[3]) * 256 + Int(frame[4])
            guard (2500...5000).contains(voltage) else { return nil }
            // The PlayStation capture confirms the voltage, without a measured percentage curve.
            if format == .flightPlayStation { return .voltage(millivolts: voltage) }
            if voltage >= 0x100C { return .chargingWithoutLevel }
            return .battery(percent: flightEstimate(voltage), charge: .onBattery, estimated: true)
        case .flightS:
            guard (frame.count == 12 && frame[0] == 0x0B) || (frame.count == 62 && frame[0] == 0x06) else { return nil }
            if frame[3] == 0x01, frame[4] == 0x03 { return .offline }
            let voltage = Int(frame[5]) * 256 + Int(frame[6])
            guard frame[3] == 0x02, (2500...5000).contains(voltage), frame[7] <= 100,
                  frame[7] > 0 || voltage < 3500 else { return nil }
            return .battery(percent: Int(frame[7]), charge: .unknown)
        case .cloudIIKingston, .cloudIIHP:
            guard cloudIIFrame(frame, format: format, command: 2), frame[7] <= 100 else { return nil }
            let voltage = Int(frame[5]) * 256 + Int(frame[6])
            // A powered-down receiver may leave its battery portion empty.
            guard voltage != 0 || frame[7] != 0 else { return nil }
            return .battery(percent: Int(frame[7]), charge: .unknown)
        case .haste:
            guard frame.count == 64, frame[0] == 0x51, (1...100).contains(frame[4]) else { return nil }
            return .battery(percent: Int(frame[4]), charge: charge(frame[5]))
        case .dart, .dartWired:
            guard frame.count == 64, frame[0] == 0x51 else { return nil }
            if frame.starts(with: [0x51, 0, 2, 0xEC]) || frame.starts(with: [0x51, 0, 0, 2, 0xEC]) {
                return .unavailable
            }
            guard frame.starts(with: [0x51, 0, 0, 3]), frame[4] <= 100 else { return nil }
            // An uninitialized wired gauge can answer with zero in both the
            // level and gauge-value fields even though it has a battery.
            if format == .dartWired && frame[4] == 0 && frame[7] == 0 && frame[8] == 0 { return .unavailable }
            let state: Charge = frame[5] == 1 ? .charging : (frame[5] == 0 ? .onBattery : .unknown)
            return .battery(percent: Int(frame[4]), charge: state)
        case .universal:
            guard frame.count == 64, frame.starts(with: [0x51, 0x02]), frame[2] <= 100 else { return nil }
            return .battery(percent: Int(frame[2]), charge: charge(frame[3]))
        case .stingerKingston, .stingerHP, .stingerRaw, .unknownProtocol:
            return nil
        }
    }

    private static func cloudIIFrame(_ frame: [UInt8], format: Format, command: UInt8) -> Bool {
        if format == .cloudIIKingston {
            return [12, 62, 64].contains(frame.count) && frame.starts(with: [0x0B, 0, 0xBB, command])
        }
        return frame.count == 20 && frame.starts(with: [0x06, 0xFF, 0xBB, command])
    }

    private static func charge(_ byte: UInt8) -> Charge {
        switch byte {
        case 0: .onBattery
        case 1: .charging
        case 2: .full
        default: .unknown
        }
    }

    private static func flightEstimate(_ millivolts: Int) -> Int {
        let voltage = Double(millivolts)
        if millivolts <= 3648 { return Int((voltage * 0.00125).rounded()) }
        if millivolts >= 3975 { return 100 }
        // Published discharge curve evaluated in Horner form.
        let estimate = ((((2.547505e-8 * voltage - 3.900299e-4) * voltage + 2.238321)
                        * voltage - 5706.256) * voltage + 5_452_299)
        return min(100, max(0, Int(estimate.rounded())))
    }

    private static let stingerLink: [UInt8] = [
        0xFF, 0x07, 0, 0xFD, 0x04, 0, 0, 0x02, 0x82, 0x03, 0x05, 0x29, 0x0F, 0, 0, 0x03, 0x68, 0x10, 0, 0
    ]
    private static let stingerLevel: [UInt8] = [0xFF, 0x07, 0, 0xFD, 0x04, 0x0C, 0xF1, 0x02, 0x01, 0x04, 0xF0, 0x0C]

    static func readStinger(model: Model, featureSize: Int, send: (Query) throws -> Void,
                            receive: () throws -> [UInt8]) throws -> Status? {
        guard [.stingerHP, .stingerKingston, .stingerRaw].contains(model.format),
              (32...128).contains(featureSize), model.format != .stingerRaw || featureSize == 64
        else { throw VendorHID.Failure.endpoint }
        let attempts = model.format == .stingerKingston ? 1 : 10
        func exchange<T>(_ prefix: [UInt8], decode: ([UInt8]) -> T?) throws -> T {
            try send(Query(reportID: 0xFF, prefix: prefix, size: featureSize))
            for _ in 0..<attempts {
                let response = try receive()
                if response.count == featureSize, response[0] == 0xFF, let value = decode(response) { return value }
            }
            throw VendorHID.Failure.timeout
        }
        let online = try exchange(stingerLink) { frame -> Bool? in
            guard !frame.dropFirst().allSatisfy({ $0 == 0 }), !frame.starts(with: stingerLink),
                  !frame.starts(with: [0xFF, 0x01, 0]), !frame.starts(with: [0xFF, 0x12, 0x05]),
                  frame[11] <= 1 || (model.format == .stingerRaw && frame[11] == 3) else { return nil }
            return frame[11] == 1
        }
        guard online else { return .offline }
        return try exchange(stingerLevel) { frame -> Status? in
            guard !frame.starts(with: stingerLevel), !frame.starts(with: [0xFF, 0x01, 0]),
                  model.format == .stingerKingston || frame.starts(with: [0xFF, 0x12, 0x05]) else { return nil }
            if model.format == .stingerRaw {
                guard frame[9] == 3 || frame[9] == 5 else { return nil }
                let voltage = Int(frame[11]) | (Int(frame[12]) << 8)
                guard (3000...4400).contains(voltage) else { return nil }
                return .voltage(millivolts: voltage, charge: frame[9] == 5 ? .charging : .onBattery)
            }
            if frame[9] == 6 { return .battery(percent: 100, charge: .full) }
            guard frame[9] == 3 || frame[9] == 5 else { return nil }
            let millivolts = Int(frame[11]) + 256 * Int(frame[12])
            guard (2500...5000).contains(millivolts) else { return nil }
            let charging = frame[9] == 5
            let percent = stingerEstimate(Double(millivolts), charging: charging)
            return .battery(percent: percent, charge: charging ? .charging : .onBattery, estimated: true)
        }
    }

    // Published discharge and charge measurements at 10% intervals, in mV.
    private static let stingerDischarge = [3517.4, 3650.8, 3699.8, 3738.1, 3763.3, 3784.7, 3838.1, 3905.2, 3954.2, 4042.3, 4120.5]
    private static let stingerCharge = [3400.0, 3830.9, 3870.7, 3916.2, 3929.9, 3945.6, 3967.4, 4000.0, 4049.7, 4090.0, 4130.0]

    private static func stingerEstimate(_ millivolts: Double, charging: Bool) -> Int {
        let points = charging ? stingerCharge : stingerDischarge
        guard let upper = points.firstIndex(where: { millivolts <= $0 }) else { return 100 }
        guard upper > 0 else { return 0 }
        let lower = upper - 1
        let fraction = (millivolts - points[lower]) / (points[upper] - points[lower])
        return lower * 10 + Int(fraction * 10)
    }
}
