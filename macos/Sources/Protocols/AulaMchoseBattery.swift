import Foundation
import IOKit.hid

// Wire facts, independently implemented. BatteryTray (MIT, copyright 2026 qu1ncky),
// ebf0b2092272e7ddca014a7ed501c0f5958e9672: src/providers/aula_mchose.rs.
// myfinder-device-battery 14cea9ee9d35e69730b63fbd81a650a83540a975: engine/upstream-protocols.md,
// issues #190 (VGN cable comparison), #476 (G75 Pro), and #1142 (41E4:2004 descriptor).
// meitar/aula-driver 985df39f8224d6f031aeafdacf1a6328f458600f uses SONiX 20 01
// on 05AC:024F / FF60 for the F108 Pro. The USB ID and page do not identify that
// physical dongle; this provider excludes 05AC:024F and the 0C45:800A wired device.
enum AulaMchoseBattery {
    static let reportID: UInt8 = 0x13
    static let reportSize = 20
    static let pollInterval: TimeInterval = 5 * 60

    enum Command: UInt8 {
        case identity = 0x05
        case battery = 0x4a

        var bytes: [UInt8] {
            let header = [reportID, rawValue, 1] + Array(repeating: 0, count: reportSize - 4)
            return header + [header.reduce(0, &+)]
        }

        func matches(_ report: [UInt8], checksummed: Bool) -> Bool {
            guard report.count == reportSize, report[0] == reportID, report[3] == 0 else { return false }
            let normal = report[1] == rawValue && report[2] == 1
            let marked = report[1] == (rawValue | 0x80) && report[2] <= 1
            guard (normal || (!checksummed && marked)), report[4..<19].contains(where: { $0 != 0 }) else {
                return false
            }
            return !checksummed || report[19] == report.dropLast().reduce(0, &+)
        }
    }

    enum Route: Equatable {
        case sharedFA09, sharedFB40, mchose2001, mchose2004
        case vgnV98ProV3, vgnV98ProSibling, vgnV87V2, vgnN75V2, vgnV108

        var endpoint: VendorHID.Endpoint {
            .init(usagePage: 0xff02, usage: 2, interfaceNumber: self == .mchose2004 ? 1 : nil,
                  inputSize: reportSize, outputSize: reportSize)
        }

        var modelRequired: Bool { self == .mchose2001 || self == .mchose2004 }

        var checksummed: Bool {
            switch self {
            case .sharedFA09, .sharedFB40, .mchose2001, .mchose2004: false
            case .vgnV98ProV3, .vgnV98ProSibling, .vgnV87V2, .vgnN75V2, .vgnV108: true
            }
        }

        var fixedName: String? {
            switch self {
            case .sharedFA09, .sharedFB40, .mchose2001, .mchose2004: nil
            case .vgnV98ProV3, .vgnV98ProSibling: "VGN V98 Pro V3"
            case .vgnV87V2: "VGN V87 V2"
            case .vgnN75V2: "VGN N75 V2"
            case .vgnV108: "VGN V108"
            }
        }

        func aulaName(_ product: String?) -> String? {
            switch (self, product) {
            case (.sharedFA09, "AULA F75"), (.sharedFA09, "AULA F87"), (.sharedFA09, "AULA F87 Pro"),
                 (.sharedFA09, "AULA F99"), (.sharedFA09, "AULA F99 Pro"), (.sharedFB40, "AULA F75 Max"):
                product
            default: nil
            }
        }

        func usesIdentity(_ product: String?) -> Bool {
            (self == .sharedFA09 || modelRequired)
                && (product == "2.4G Wireless Receiver" || product == "MCHOSE 2.4G Wireless")
        }
    }

    static func route(for device: VendorUSBDevice) -> Route? {
        let route: Route
        switch (device.vendor, device.product) {
        case (0x3554, 0xfa09): route = .sharedFA09
        case (0x3554, 0xfb40): route = .sharedFB40
        case (0x41e4, 0x2001): route = .mchose2001
        case (0x41e4, 0x2004): route = .mchose2004
        case (0x258a, 0x024f): route = .vgnV98ProV3
        case (0x258a, 0x027f): route = .vgnV98ProSibling
        case (0x258a, 0x027b): route = .vgnV87V2
        case (0x391d, 0x2a01): route = .vgnN75V2
        case (0x391d, 0x2a02): route = .vgnV108
        default: return nil
        }
        return !route.modelRequired || route.usesIdentity(device.productName) ? route : nil
    }

    private static let modelNames: [[UInt8]: String] = [
        [3, 0, 0, 0, 2, 0x1c]: "MCHOSE G87",
        [3, 0, 0, 0, 0, 0x77]: "MCHOSE K99",
        [3, 0, 0, 0, 1, 0xdf]: "MCHOSE K99 V2",
        [3, 0, 0, 0, 1, 0x32]: "MCHOSE G98",
        [3, 0, 0, 0, 0, 0xd6]: "MCHOSE X75",
        [10, 0, 0, 0, 0, 3]: "MCHOSE G98 Pro",
        [3, 0, 0, 0, 1, 0xc6]: "MCHOSE X75 V2",
        [3, 0, 0, 0, 1, 0x15]: "MCHOSE G75 Pro",
        [10, 0, 0, 0, 0, 0x18]: "MCHOSE G98 V2",
        [10, 0, 0, 0, 0, 0x2b]: "MCHOSE UT98",
        [10, 0, 0, 0, 0, 1]: "MCHOSE Z75",
        [10, 0, 0, 0, 0, 9]: "MCHOSE Z75S",
        [3, 0, 0, 0, 1, 0xc7]: "MCHOSE KX75",
        [3, 0, 0, 0, 1, 0x74]: "MCHOSE GX87",
        [3, 0, 0, 0, 1, 0xed]: "MCHOSE GX87 V2",
        [3, 0, 0, 0, 1, 0x35]: "MCHOSE K87",
        [3, 0, 0, 0, 3, 0x35]: "MCHOSE G75 V2",
        [10, 0, 0, 0, 0, 0x34]: "MCHOSE G87 V2"
    ]

    static func modelName(_ report: [UInt8]) -> String? {
        guard Command.identity.matches(report, checksummed: false) else { return nil }
        // M HUB reads from offset 5; the G75 Pro capture in #476 starts at 4.
        let names = Set([modelNames[Array(report[5..<11])], modelNames[Array(report[4..<10])]].compactMap { $0 })
        return names.count == 1 ? names.first : nil
    }

    enum ChargeRule { case unverified, byKeyboard, vgnExternalPower }

    struct Reading: Equatable {
        let percent: Int
        let charging: Bool
    }

    static func reading(_ report: [UInt8], for route: Route, chargeRule: ChargeRule) -> Reading? {
        guard Command.battery.matches(report, checksummed: route.checksummed), (1...100).contains(report[5]) else {
            return nil
        }
        let percent = Int(report[5])
        let flags = report[6]
        switch chargeRule {
        case .unverified: return .init(percent: percent, charging: false)
        case .byKeyboard:
            let charge = flags >> 4
            guard charge <= 1, flags & 0x0f <= 1 else { return nil }
            return .init(percent: percent, charging: charge == 1 && percent < 100)
        case .vgnExternalPower: return .init(percent: percent, charging: flags & 0x10 != 0)
        }
    }

    typealias Transfer = (VendorHID.Endpoint, Command, ([UInt8]) -> Bool) throws -> [UInt8]

    private static let poller = Poller()

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        poller.samples(for: device, clock: { ProcessInfo.processInfo.systemUptime }, endpointReady: { route in
            transportIsProven(for: device, route: route)
        }) { endpoint, command, matching in
            try VendorHID.withSession(device: device, endpoint: endpoint) { session in
                try session.send(command.bytes, type: .output, reportID: reportID)
                return try session.receive(timeout: 2.5, matching: matching)
            }
        }
    }

    // Check report numbers from IOKit elements before opening a report session. Max
    // lengths alone cannot distinguish a different command family on the same usage.
    private static func transportIsProven(for device: VendorUSBDevice, route: Route) -> Bool {
        let options = IOOptionBits(kIOHIDOptionsTypeNone)
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, options)
        let matching: [String: Any] = [
            kIOHIDVendorIDKey: device.vendor, kIOHIDProductIDKey: device.product, kIOHIDTransportKey: "USB"
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        let handles = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []).compactMap { handle in
            VendorHID.interfaceNumber(handle, on: device.hostID).map { (handle, $0) }
        }
        let endpoint = route.endpoint
        let candidates = handles.filter { handle, interface in
            IOHIDDeviceConformsTo(handle, 0xff02, 2)
                && endpoint.matches(usagePage: 0xff02, usage: 2, interfaceNumber: interface,
                                    inputSize: reportLength(handle, kIOHIDMaxInputReportSizeKey),
                                    outputSize: reportLength(handle, kIOHIDMaxOutputReportSizeKey), featureSize: nil)
        }
        guard candidates.count == 1, let (candidate, interface) = candidates.first else { return false }
        if route == .mchose2004 {
            guard handles.contains(where: { $0.1 == interface && IOHIDDeviceConformsTo($0.0, 0xff00, 1) }) else {
                return false
            }
        }
        let elements = IOHIDDeviceCopyMatchingElements(candidate, nil, options) as? [IOHIDElement] ?? []
        var inputIDs: Set<UInt32> = []
        var outputIDs: Set<UInt32> = []
        for element in elements {
            guard belongsToBYCollection(element) else { continue }
            let id = IOHIDElementGetReportID(element)
            switch IOHIDElementGetType(element) {
            case kIOHIDElementTypeInput_Misc, kIOHIDElementTypeInput_Button,
                 kIOHIDElementTypeInput_Axis, kIOHIDElementTypeInput_ScanCodes: inputIDs.insert(id)
            case kIOHIDElementTypeOutput: outputIDs.insert(id)
            default: break
            }
        }
        return inputIDs == [UInt32(reportID)] && outputIDs == [UInt32(reportID)]
    }

    private static func reportLength(_ handle: IOHIDDevice, _ key: String) -> Int? {
        (IOHIDDeviceGetProperty(handle, key as CFString) as? NSNumber)?.intValue
    }

    private static func belongsToBYCollection(_ element: IOHIDElement) -> Bool {
        var parent = IOHIDElementGetParent(element)
        while let collection = parent {
            if IOHIDElementGetUsagePage(collection) == 0xff02 && IOHIDElementGetUsage(collection) == 2 {
                return true
            }
            parent = IOHIDElementGetParent(collection)
        }
        return false
    }

    final class Poller: @unchecked Sendable {
        private struct Attachment: Hashable {
            let vendor: Int
            let product: Int
            let hostID: UInt64
            let fallbackID: String?
        }

        private struct State {
            var lastSeen: TimeInterval
            var nextPoll: TimeInterval = -.infinity
            var inFlight = false
            var identityAnswered = false
            var model: String?
            var sample: DeviceSample?
        }

        private let lock = NSLock()
        private var states: [Attachment: State] = [:]

        func samples(for device: VendorUSBDevice, clock: () -> TimeInterval, endpointReady: (Route) -> Bool,
                     transfer: Transfer) -> [DeviceSample]? {
            guard let route = AulaMchoseBattery.route(for: device) else { return nil }
            let now = clock()
            let key = Attachment(vendor: device.vendor, product: device.product, hostID: device.hostID,
                                 fallbackID: device.hostID == 0 ? device.id : nil)
            let (previous, shouldPoll) = lock.withLock {
                states = states.filter { $0.value.inFlight || now - $0.value.lastSeen < 60 * 60 }
                var state = states[key] ?? State(lastSeen: now)
                state.lastSeen = now
                let shouldPoll = !state.inFlight && now >= state.nextPoll
                if shouldPoll { state.inFlight = true }
                states[key] = state
                return (state, shouldPoll)
            }
            guard shouldPoll else { return previous.sample.map { [$0] } }

            var current = previous
            current.sample = endpointReady(route) ? probe(device, route: route, state: &current, transfer: transfer) : nil
            let completedAt = clock()
            lock.withLock {
                current.inFlight = false
                current.nextPoll = completedAt + pollInterval
                current.lastSeen = max(completedAt, states[key]?.lastSeen ?? now)
                states[key] = current
            }
            return current.sample.map { [$0] }
        }

        private func probe(_ device: VendorUSBDevice, route: Route, state: inout State, transfer: Transfer) -> DeviceSample? {
            if route.usesIdentity(device.productName) && !state.identityAnswered {
                if let reply = try? transfer(route.endpoint, .identity, { Command.identity.matches($0, checksummed: false) }),
                   Command.identity.matches(reply, checksummed: false) {
                    state.model = modelName(reply)
                    state.identityAnswered = true
                }
            }
            guard !route.modelRequired || state.model != nil else { return nil }

            let aula = route.aulaName(device.productName)
            let name = state.model ?? route.fixedName ?? aula ?? "2.4 GHz Wireless Keyboard"
            let chargeRule: ChargeRule
            if route == .vgnV98ProV3 { chargeRule = .vgnExternalPower }
            else if state.model != nil || aula != nil { chargeRule = .byKeyboard }
            else { chargeRule = .unverified }

            let measurement: Reading?
            let detail: String
            do {
                let report = try transfer(route.endpoint, .battery) { Command.battery.matches($0, checksummed: route.checksummed) }
                measurement = reading(report, for: route, chargeRule: chargeRule)
                if let measurement {
                    detail = measurement.charging ? (chargeRule == .vgnExternalPower ? "protocol.usbPower" : "protocol.charging")
                        : "protocol.reported"
                } else {
                    detail = "protocol.noReading"
                }
            } catch VendorHID.Failure.endpoint {
                return nil
            } catch {
                measurement = nil
                detail = error.localizedDescription
            }
            return DeviceSample(id: device.id, name: name, category: .keyboard, connection: "2.4 GHz · \(device.connection)",
                                percent: measurement?.percent, detail: detail, charging: measurement?.charging ?? false,
                                precision: measurement == nil ? nil : .reportedPercent)
        }
    }
}
