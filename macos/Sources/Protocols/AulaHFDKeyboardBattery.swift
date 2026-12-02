import Foundation
import IOKit.hid

// Ordinary status-page GET from the AULA web driver (https://hec.aulacn.com/).
// MINI 60 HE PRO receiver and 76% capture: https://github.com/wushuai0802/myfinder-device-battery/pull/901
// F87ProV2D receiver and 48% capture: https://github.com/wushuai0802/myfinder-device-battery/blob/main/engine/upstream-protocols.md#aula-f87prov2-0c45fefe-24-ghz-receiver
// The two F87ProV2C receivers were captured separately: https://github.com/wushuai0802/myfinder-device-battery/pull/1325
enum AulaHFDKeyboardBattery {
    enum Model {
        case f87, mini60, f87cWide, f87cCompact

        init?(device: VendorUSBDevice) {
            switch (device.vendor, device.product, device.productName?.lowercased()) {
            case (0x0C45, 0xFEFE, "aula f87prov2d dongle"): self = .f87
            case (0x0C45, 0xFEFE, "mini 60 he pro dongle"): self = .mini60
            case (0x38A6, 0x2712, "aula f87prov2c"): self = .f87cWide
            case (0x0C45, 0xFEFC, "aula f87prov2c dongle"): self = .f87cCompact
            default: return nil
            }
        }

        var name: String {
            switch self {
            case .f87: "AULA F87 Pro V2"
            case .mini60: "AULA MINI 60 HE PRO"
            case .f87cWide, .f87cCompact: "AULA F87 Pro V2 C"
            }
        }

        var reportSize: Int { self == .f87cWide ? 64 : 32 }
        var route: CompatibilityProbeRoute { self == .f87cWide ? .aulaHFDStatus64 : .aulaHFDStatus32 }

        var endpoint: VendorHID.Endpoint {
            // IOKit excludes the unnumbered report ID slot present in Windows lengths.
            switch self {
            case .f87, .mini60:
                .init(usagePage: 0xFF60, usage: 0x0061, interfaceNumber: 3, inputSize: reportSize, outputSize: reportSize)
            case .f87cWide:
                .init(usagePage: 0xFF68, usage: 0x0061, interfaceNumber: 2, inputSize: reportSize, outputSize: reportSize)
            case .f87cCompact:
                .init(usagePage: 0xFF80, usage: 0x0001, interfaceNumber: 2, inputSize: reportSize, outputSize: reportSize)
            }
        }

        var statusPage: [UInt8] { self == .f87cWide ? [0x10, 0x38, 0, 0, 0, 1] : [0x10, 0x18, 0, 0] }

        var request: [UInt8] {
            let header = [0xAA] + statusPage
            return header + Array(repeating: 0, count: reportSize - header.count)
        }

        var requiresBoardIdentity: Bool { self == .f87cWide || self == .f87cCompact }
    }

    static let pollInterval: TimeInterval = 5 * 60
    private static let poller = Poller()

    static func samples(for device: VendorUSBDevice, mayQuery: @escaping @Sendable () -> Bool) -> [DeviceSample]? {
        poller.samples(for: device, mayQuery: mayQuery, clock: { ProcessInfo.processInfo.systemUptime }) { model in
            let endpoint = model.endpoint
            return try VendorHID.withSession(device: device, endpoint: endpoint, matchingReports: {
                provesReports($0, model: model)
            }) { session in
                try query(model: model, mayQuery: mayQuery, send: { try session.send($0, type: .output, reportID: 0) },
                          receive: { try session.receive(timeout: 1.2, matching: $0) })
            }
        }
    }

    static func query(model: Model, mayQuery: () -> Bool, send: ([UInt8]) throws -> Void,
                      receive: (([UInt8]) -> Bool) throws -> [UInt8]) throws -> Int? {
        guard mayQuery() else { return nil }
        try send(model.request)
        return try decode(receive { matchesStatusPage($0, model: model) }, model: model)
    }

    private static func matchesStatusPage(_ report: [UInt8], model: Model) -> Bool {
        guard report.count == model.reportSize, report.starts(with: [0x55] + model.statusPage),
              report[25] <= 100 else { return false }
        return !model.requiresBoardIdentity || report[12..<16].elementsEqual([0xA6, 0x38, 0x12, 0x27])
    }

    static func decode(_ report: [UInt8], model: Model) -> Int? {
        guard matchesStatusPage(report, model: model), report[25] != 0 else { return nil }
        return Int(report[25])
    }

    private static func provesReports(_ handle: IOHIDDevice, model: Model) -> Bool {
        guard let usage = model.endpoint.usage else { return false }
        let elements = IOHIDDeviceCopyMatchingElements(handle, nil, 0) as? [IOHIDElement] ?? []
        var inputs = Set<IOHIDElementCookie>()
        var outputs = Set<IOHIDElementCookie>()
        var collections = Set<IOHIDElementCookie>()
        for element in elements {
            guard let collection = statusCollection(containing: element, page: model.endpoint.usagePage,
                                                    usage: usage) else { continue }
            let isInput: Bool
            switch IOHIDElementGetType(element) {
            case kIOHIDElementTypeInput_Misc, kIOHIDElementTypeInput_Button,
                 kIOHIDElementTypeInput_Axis, kIOHIDElementTypeInput_ScanCodes: isInput = true
            case kIOHIDElementTypeOutput: isInput = false
            default: continue
            }
            guard IOHIDElementGetReportID(element) == 0, IOHIDElementGetReportSize(element) == 8,
                  IOHIDElementGetReportCount(element) == model.reportSize else { return false }
            collections.insert(IOHIDElementGetCookie(collection))
            if isInput { inputs.insert(IOHIDElementGetCookie(element)) }
            else { outputs.insert(IOHIDElementGetCookie(element)) }
        }
        return collections.count == 1 && inputs.count == 1 && outputs.count == 1
    }

    private static func statusCollection(containing element: IOHIDElement, page: Int, usage: Int) -> IOHIDElement? {
        var parent = IOHIDElementGetParent(element)
        while let collection = parent {
            if IOHIDElementGetUsagePage(collection) == page, IOHIDElementGetUsage(collection) == usage {
                return collection
            }
            parent = IOHIDElementGetParent(collection)
        }
        return nil
    }

    final class Poller: @unchecked Sendable {
        private struct Attachment: Hashable {
            let hostID: UInt64
            let model: Model
        }

        private struct Entry {
            var lastSeen: TimeInterval
            var nextPoll: TimeInterval = -.infinity
            var inFlight = false
            var cached: CachedReading?
        }

        private struct CachedReading {
            let sample: DeviceSample
            let stillAuthorized: @Sendable () -> Bool
        }

        private let lock = NSLock()
        private var entries: [Attachment: Entry] = [:]

        func samples(for device: VendorUSBDevice, mayQuery: @escaping @Sendable () -> Bool, clock: () -> TimeInterval,
                     read: (Model) throws -> Int?) -> [DeviceSample]? {
            guard let model = Model(device: device), device.hostID != 0, mayQuery() else { return nil }
            let key = Attachment(hostID: device.hostID, model: model)
            let now = clock()
            let (cached, shouldPoll) = lock.withLock {
                entries = entries.filter { $0.value.inFlight || now - $0.value.lastSeen < 3600 }
                var entry = entries[key] ?? Entry(lastSeen: now)
                entry.lastSeen = now
                let shouldPoll = !entry.inFlight && now >= entry.nextPoll
                if shouldPoll { entry.inFlight = true }
                entries[key] = entry
                return (entry.cached, shouldPoll)
            }
            guard shouldPoll else {
                guard let cached, cached.stillAuthorized(), mayQuery() else { return nil }
                return [cached.sample]
            }

            let sample = (try? read(model)).map { percent in
                DeviceSample(id: device.id, name: model.name, category: .keyboard,
                             connection: "2.4 GHz · " + device.connection, percent: percent,
                             detail: "protocol.chargeUnknown", charging: false, precision: .reportedPercent,
                             compatibleOnly: true, historyPolicy: .retainDuringReadFailure, sampledAt: Date(),
                             probeRoute: model.route, identityConfirmed: true)
            }
            let authorizedReading = mayQuery() ? sample.map { CachedReading(sample: $0, stillAuthorized: mayQuery) } : nil
            let completedAt = clock()
            lock.withLock {
                let lastSeen = max(completedAt, entries[key]?.lastSeen ?? now)
                entries[key] = Entry(lastSeen: lastSeen, nextPoll: completedAt + pollInterval, cached: authorizedReading)
            }
            guard mayQuery() else { return nil }
            return authorizedReading.map { [$0.sample] }
        }
    }
}
