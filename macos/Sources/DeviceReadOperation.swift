import Foundation

enum DeviceReadOperation: Equatable, Sendable {
    case automatic, scan, keyboard, refresh

    var isManual: Bool { self != .automatic }
    var isDiscovery: Bool { self != .refresh }
}

struct DeviceReadQueue {
    private(set) var active: DeviceReadOperation?
    private var waiting: [DeviceReadOperation] = []

    mutating func enqueue(_ operation: DeviceReadOperation) {
        guard !waiting.contains(operation), !operation.isManual || active != operation else { return }
        if operation.isManual, let background = waiting.firstIndex(of: .automatic) {
            waiting.insert(operation, at: background)
        } else {
            waiting.append(operation)
        }
    }

    mutating func start() -> DeviceReadOperation? {
        guard active == nil, !waiting.isEmpty else { return nil }
        let next = waiting.removeFirst()
        active = next
        return next
    }

    mutating func finish(_ operation: DeviceReadOperation) {
        precondition(active == operation)
        active = nil
    }
}

struct DeviceReadTally: Equatable, Sendable {
    var read = 0
    var failed = 0
    var limited = 0

    mutating func add(_ other: Self) {
        read += other.read
        failed += other.failed
        limited += other.limited
    }

    mutating func record(_ devices: [DeviceSample], expected: Set<String>, startedAt: Date) {
        let observations = Dictionary(devices.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for id in expected {
            guard let sample = observations[id], sample.hasBatteryReading else {
                failed += 1
                continue
            }
            // Compatibility status-page reads can deliberately return a throttled cached sample.
            if sample.probeRoute != nil, let sampledAt = sample.sampledAt, sampledAt < startedAt {
                limited += 1
            } else {
                read += 1
            }
        }
    }

    var feedback: DeviceReadFeedback {
        if failed > 0 {
            return read > 0 ? .partial : .refreshFailed
        }
        if limited > 0 { return .limited }
        return read > 0 ? .refreshed : .noTargets
    }
}

enum DeviceReadFeedback: Equatable {
    case refreshing, scanning, refreshed, scanned, partial, refreshFailed, scanFailed, noTargets, limited, settingsChanged

    var isFailure: Bool {
        [.partial, .refreshFailed, .scanFailed, .settingsChanged].contains(self)
    }

    var isInProgress: Bool { self == .refreshing || self == .scanning }

    var label: String {
        switch self {
        case .refreshing: "toast.refresh_started"
        case .scanning: "toast.scan_started"
        case .refreshed: "toast.refresh_completed"
        case .scanned: "toast.scan_completed"
        case .partial: "mac.refresh.partial"
        case .refreshFailed: "toast.refresh_failed"
        case .scanFailed: "mac.scan.failed"
        case .noTargets: "mac.refresh.no_targets"
        case .limited: "mac.refresh.limited"
        case .settingsChanged: "mac.refresh.settings_changed"
        }
    }
}
