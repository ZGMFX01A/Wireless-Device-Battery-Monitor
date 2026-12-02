import Foundation

enum DeviceCategory: String, Codable, CaseIterable, Sendable {
    case mouse, keyboard, headset, gamepad, bluetooth, receiver, other

    var icon: String {
        switch self {
        case .receiver: "receiver24g"
        case .other: "empty"
        default: rawValue
        }
    }

    var label: String {
        switch self {
        case .gamepad: "device.gamepad"
        case .receiver: "display.device.receiver24g"
        case .other: "display.device.unknown"
        default: "display.device.\(rawValue)"
        }
    }
}

struct BluetoothBatteryComponent: Codable, Equatable, Sendable {
    let parentID: String
    let description: UInt16?
    let ordinal: Int
}

struct DeviceSample: Codable, Equatable, Sendable {
    var id: String
    let name: String
    let category: DeviceCategory
    let connection: String
    let percent: Int?
    let detail: String
    let charging: Bool
    var precision: BatteryPrecision? = nil
    var compatibleOnly: Bool? = nil
    var historyPolicy: BatteryHistory.Policy? = nil
    var sampledAt: Date? = nil
    var previousBattery: BatteryHistory.Reading? = nil
    var probeRoute: CompatibilityProbeRoute? = nil
    var identityConfirmed: Bool? = nil
    var batteryMillivolts: Int? = nil
    var bluetoothBatteryComponent: BluetoothBatteryComponent? = nil

    var reading: Int? { percent.flatMap { (0...100).contains($0) ? $0 : nil } }
    var percentageLabel: String? { reading.map { "\(precision == .quantized || precision == .estimated ? "≈" : "")\($0)%" } }
    var voltageLabel: String? { batteryMillivolts.flatMap { $0 > 0 ? "\($0) mV" : nil } }
    var batteryLabel: String? { percentageLabel ?? voltageLabel }
    var hasBatteryReading: Bool { batteryLabel != nil }

    var batteryReadingRank: Int {
        if isUnlinked { return 3 }
        if reading != nil { return 0 }
        return voltageLabel == nil ? 2 : 1
    }
    var connectionFamily: ConnectionFamily? {
        if isBluetooth { return .bluetooth }
        let label = connection.uppercased()
        if label.contains("2.4 GHZ") || label.contains("LIGHTSPEED") || label.contains("OMNI")
            || label.contains("UNIFYING") || label.contains("BOLT") { return .receiver }
        if label.hasPrefix("USB") { return .wired }
        return nil
    }

    var isBluetooth: Bool {
        category == .bluetooth || connection.localizedCaseInsensitiveContains("bluetooth")
            || connection.contains("蓝牙") || connection == "mac.bluetooth.system"
    }

    var isUnlinked: Bool { detail == "protocol.receiverUnlinked" }

    func withoutReading() -> Self {
        DeviceSample(id: id, name: name, category: category, connection: connection,
                     percent: nil, detail: detail, charging: false,
                     compatibleOnly: compatibleOnly, historyPolicy: historyPolicy,
                     probeRoute: probeRoute, identityConfirmed: identityConfirmed,
                     bluetoothBatteryComponent: bluetoothBatteryComponent)
    }
}

struct DeviceCardBattery {
    let percent: Int?
    let label: String?
    let sampledAt: Date?
    let status: String
    let charging: Bool

    init(device: DeviceSample, online: Bool, options: DiscoveryOptions) {
        let previous = device.previousBattery
        percent = previous?.percent ?? (online ? device.reading : nil)
        label = previous?.label ?? (online ? device.batteryLabel : nil)
        sampledAt = previous?.time ?? (online && device.hasBatteryReading ? device.sampledAt : nil)
        charging = online && previous == nil && device.charging
        if !online {
            if (device.compatibleOnly == true && !options.discoversUnknown)
                || (device.probeRoute != nil && !options.canProbe) {
                status = "device.compatible_only"
            } else {
                status = previous != nil ? "device.offline_previous" : "device.offline"
            }
        } else if previous != nil {
            status = "device.previous"
        } else if device.detail == "protocol.charged" {
            status = "device.full"
        } else if charging {
            status = "device.charging"
        } else {
            status = device.hasBatteryReading ? "mac.connected" : "mac.no_reading"
        }
    }
}

enum ConnectionFamily: Int, Comparable, Sendable {
    case wired, receiver, bluetooth
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

enum BatteryPrecision: String, Codable, Sendable { case reportedPercent, quantized, estimated, unspecified }

struct BatteryHistory {
    enum Policy: String, Codable, Sendable { case retainDuringReadFailure, filterMouseJump, filterROGJump }

    struct Reading: Codable, Equatable, Sendable {
        let percent: Int
        let precision: BatteryPrecision?
        let time: Date

        var label: String { "\(precision == .quantized || precision == .estimated ? "≈" : "")\(percent)%" }
    }

    private var accepted: [String: DeviceSample] = [:]

    mutating func discardCompatibilityProbes() {
        accepted = accepted.filter { $0.value.probeRoute == nil }
    }

    mutating func reconcile(_ samples: [DeviceSample], at time: Date, manual: Bool) -> [DeviceSample] {
        let previous = accepted
        accepted.removeAll(keepingCapacity: true)
        return samples.map { input in
            var sample = input
            let old = previous[sample.id].flatMap { old in
                old.name == sample.name && old.category == sample.category
                    && old.connectionFamily == sample.connectionFamily
                    && old.historyPolicy == sample.historyPolicy ? old : nil
            }
            let reading = old.flatMap { old -> Reading? in
                guard let level = old.reading, let date = old.sampledAt else { return nil }
                return Reading(percent: level, precision: old.precision, time: date)
            }
            if let percent = sample.reading {
                if !manual, let reading, let limit = jumpLimit(sample),
                   (0...300).contains(time.timeIntervalSince(reading.time)),
                   abs(percent - reading.percent) > limit {
                    accepted[sample.id] = old
                    var held = sample.withoutReading()
                    held.previousBattery = reading
                    return held
                }
                sample.sampledAt = sample.sampledAt ?? time
                if sample.historyPolicy != nil { accepted[sample.id] = sample }
            } else if sample.voltageLabel != nil {
                sample.sampledAt = sample.sampledAt ?? time
            } else if sample.historyPolicy == .retainDuringReadFailure, let reading,
                      !sample.charging, !["protocol.usbPower", "protocol.charged", "protocol.charging"].contains(sample.detail) {
                accepted[sample.id] = old
                sample.previousBattery = reading
            }
            return sample
        }
    }

    private func jumpLimit(_ sample: DeviceSample) -> Int? {
        guard sample.category == .mouse, sample.historyPolicy == .filterMouseJump || sample.historyPolicy == .filterROGJump
        else { return nil }
        if sample.charging { return 60 }
        return sample.historyPolicy == .filterROGJump ? 50 : 40
    }
}

enum Priority: String, Codable, CaseIterable {
    case mouse = "mouse_first", keyboard = "keyboard_first", bluetooth = "bluetooth_first"
    case headset = "audio_first", lowest = "lowest_battery"

    func rank(_ device: DeviceSample) -> Int {
        switch self {
        case .lowest: return 0
        case .mouse: return device.category == .mouse ? 0 : device.category == .keyboard ? 1 : 2
        case .keyboard: return device.category == .keyboard ? 0 : device.category == .mouse ? 1 : 2
        case .bluetooth, .headset:
            if self == .bluetooth ? device.isBluetooth : device.category == .headset { return 0 }
            return device.category == .mouse ? 1 : device.category == .keyboard ? 2 : 3
        }
    }
}

enum TrayStyle: String, Codable, CaseIterable { case capsule, vertical, number, circle }
enum Theme: String, Codable, CaseIterable { case auto, light, dark }
enum Language: String, Codable, CaseIterable { case auto, zh, en, ru }
enum TrayLayout: String, Codable, CaseIterable { case inline, stacked }

enum RecognitionMode: String, Codable, CaseIterable, Sendable {
    case normal, compatible

    var label: String { "settings.engine_mode.\(rawValue)" }
}

struct DiscoveryOptions: Equatable, Sendable {
    var mode = RecognitionMode.normal
    var includeUnknown = false
    var activeProbe = false

    var discoversUnknown: Bool { mode == .compatible && includeUnknown }
    var canProbe: Bool { mode == .compatible && activeProbe }
}

enum CompatibilityProbeRoute: String, Codable, Sendable {
    case aulaHFDStatus32 = "aula-hfd-status32"
    case aulaHFDStatus64 = "aula-hfd-status64"
}

final class ProbePermission: @unchecked Sendable {
    private let lock = NSLock()
    private var generation = UUID()
    private var allowed = false

    func setAllowed(_ value: Bool) {
        lock.withLock {
            allowed = value
            generation = UUID()
        }
    }

    func makeCheck() -> @Sendable () -> Bool {
        let token = lock.withLock { generation }
        return { [weak self] in
            guard let self else { return false }
            return self.lock.withLock { self.allowed && self.generation == token }
        }
    }
}

struct RecognitionHint {
    private var unsuccessfulAttempt: TimeInterval?
    private var dismissed = false

    mutating func completed(found: Bool, at time: TimeInterval) -> Bool {
        guard !dismissed else { return false }
        if found {
            unsuccessfulAttempt = nil
            return false
        }
        if let previous = unsuccessfulAttempt, time >= previous && time - previous <= 60 {
            unsuccessfulAttempt = nil
            return true
        }
        unsuccessfulAttempt = time
        return false
    }

    mutating func dismiss() {
        unsuccessfulAttempt = nil
        dismissed = true
    }
}

enum USBDiscoveryPolicy {
    static func compatibleCategory(name: String, category: DeviceCategory, hasExternalHID: Bool,
                                   options: DiscoveryOptions) -> DeviceCategory? {
        guard options.mode == .compatible, hasExternalHID else { return nil }
        let text = name.lowercased()
        if text.contains("dongle") || text.contains("2.4g") || text.contains("2.4 ghz") {
            return .receiver
        }
        if options.discoversUnknown && [.mouse, .keyboard, .gamepad, .headset].contains(category) {
            return category
        }
        return nil
    }
}

struct DiscoveryDiagnostics: Sendable {
    enum Outcome: String, Sendable {
        case unavailable, unlinked, timedOut = "timed-out", accessDenied = "access-denied"
        case endpointUnverified = "endpoint-unverified", invalidReply = "invalid-reply", powerOnly = "power-only"
        case busy, voltageOnly = "voltage-only", ambiguousSource = "ambiguous-source"

        init?(sample: DeviceSample) {
            guard sample.reading == nil else { return nil }
            if sample.voltageLabel != nil { self = .voltageOnly; return }
            switch sample.detail {
            case "protocol.receiverUnlinked": self = .unlinked
            case "protocol.timeout": self = .timedOut
            case "protocol.access", "protocol.standardHIDBatteryRestricted": self = .accessDenied
            case "protocol.standardHIDBatteryAmbiguous": self = .ambiguousSource
            case "protocol.serialBusy": self = .busy
            case "protocol.endpoint", "protocol.serialEndpoint", "protocol.gamepadInputUnavailable": self = .endpointUnverified
            case "protocol.invalidReport": self = .invalidReply
            case "protocol.usbPower", "protocol.charging", "protocol.charged": self = .powerOnly
            default: self = .unavailable
            }
        }
    }

    struct Entry: Equatable, Sendable {
        let transport: String
        var hardwareID: String? = nil
        let route: String
        let category: DeviceCategory
        let hasBattery: Bool
        var outcome: Outcome? = nil
    }

    let options: DiscoveryOptions
    var entries: [Entry] = []
    var systemControllerCount: Int?
    var shownSystemControllers: Int?
    var disputedBluetoothProfiles: Int?
    var standardHIDBatteryCounts: [String: Int] = [:]

    func text(revision: String) -> String {
        let records = entries.map { entry in
            let fields = [entry.transport, entry.hardwareID ?? "-", entry.route, entry.category.rawValue,
                          entry.hasBattery ? "battery-reported" : "battery-unavailable"]
            return (fields + (entry.outcome.map { [$0.rawValue] } ?? [])).joined(separator: " ")
        }.sorted()
        var header = ["WB-001 macOS \(revision)", "recognition=\(options.mode.rawValue)",
                      "passive-unknown=\(options.discoversUnknown)", "active-probe=\(options.canProbe)",
                      "devices=\(records.count)"]
        let standardCounts = ["read", "unavailable", "ambiguous", "restricted"].map {
            "\($0)=\(standardHIDBatteryCounts[$0, default: 0])"
        }
        header.append("standard-hid-battery " + standardCounts.joined(separator: " "))
        if let count = systemControllerCount, let shown = shownSystemControllers {
            header.append("game-controller-enumerated=\(count) published=\(shown)")
        }
        if let count = disputedBluetoothProfiles { header.append("bluetooth-address-conflicts=\(count)") }
        return (header + records)
            .joined(separator: "\n")
    }
}

struct Decoration: Codable {
    var name = ""
    var category: DeviceCategory?
    var color: UInt32?
}

struct SettingsWindowSize: Codable, Equatable {
    let width: Int
    let height: Int

    static let minimum = SettingsWindowSize(width: 380, height: 540)
    static let standard = SettingsWindowSize(width: 540, height: 680)
    static let maximum = SettingsWindowSize(width: 3840, height: 2160)

    var normalized: Self {
        .init(width: min(max(width, Self.minimum.width), Self.maximum.width),
              height: min(max(height, Self.minimum.height), Self.maximum.height))
    }
}

struct Preferences: Codable {
    static let intervals = [5, 10, 15, 30, 60, 120, 300]
    static let thresholds = [0, 10, 20, 30]

    var priority = Priority.mouse
    var style = TrayStyle.capsule
    var theme = Theme.auto
    var language = Language.auto
    var glass = 25.0
    var low = 20
    var interval = 30
    var autoUpdates = false
    private var modePreference: RecognitionMode?
    private var includeUnknownPreference: Bool?
    private var activeProbePreference: Bool?
    private var settingsSizePreference: SettingsWindowSize?
    private var updateMirrorPreference: [String]?
    var layout = TrayLayout.stacked
    var backdrop = false
    var hidden = Set<String>()
    var decorations: [String: Decoration] = [:]
    var remembered: [String: DeviceSample] = [:]
    private var linkedEndpoints: [String: String]?
    private var keyboardBindingPreference: String?
    var releaseNotesPreference: Bool?
    var seenReleaseVersion: String?
    private var lastStarPromptPreference: UInt64?

    var updateMirrorsOverride: [String]? {
        get { updateMirrorPreference }
        set { updateMirrorPreference = newValue }
    }

    var settingsWindowSize: SettingsWindowSize {
        get { (settingsSizePreference ?? .standard).normalized }
        set { settingsSizePreference = newValue.normalized }
    }

    var recognitionMode: RecognitionMode {
        get { modePreference ?? .normal }
        set {
            if recognitionMode != newValue { activeProbePreference = false }
            modePreference = newValue
        }
    }

    var includeUnknownDevices: Bool {
        get { includeUnknownPreference ?? false }
        set { includeUnknownPreference = newValue }
    }

    var discoveryOptions: DiscoveryOptions {
        DiscoveryOptions(mode: recognitionMode, includeUnknown: includeUnknownDevices, activeProbe: activeProbeEnabled)
    }

    var activeProbeEnabled: Bool {
        get { recognitionMode == .compatible && (activeProbePreference ?? false) }
        set { activeProbePreference = recognitionMode == .compatible && newValue }
    }

    var showReleaseNotes: Bool {
        get { releaseNotesPreference ?? true }
        set { releaseNotesPreference = newValue }
    }

    var lastStarPromptAt: UInt64 { lastStarPromptPreference ?? 0 }

    func canShowStarPrompt(at now: UInt64) -> Bool {
        now > 0 && (lastStarPromptAt == 0 || (now >= lastStarPromptAt && now - lastStarPromptAt >= 15 * 86_400))
    }

    mutating func recordStarPrompt(at now: UInt64) {
        if now > lastStarPromptAt { lastStarPromptPreference = now }
    }

    func hasUnseenReleaseNotes(_ version: String?) -> Bool {
        guard let version else { return false }
        return showReleaseNotes && !version.isEmpty && seenReleaseVersion != version
    }

    var keyboardBinding: DeviceSample? { keyboardBindingPreference.flatMap { remembered[$0] } }

    mutating func bindKeyboard(_ device: DeviceSample) {
        let id = logicalID(device.id)
        guard device.category == .keyboard else { return }
        if remembered[id] == nil {
            var identity = device.withoutReading()
            identity.id = id
            remembered[id] = identity
        }
        keyboardBindingPreference = id
    }

    mutating func remember(_ device: DeviceSample) {
        if remembered[device.id] == nil { remembered[device.id] = device.withoutReading() }
    }

    mutating func rememberObservation(_ device: DeviceSample) {
        guard remembered[device.id] != nil, device.hasBatteryReading, device.category != .receiver,
              device.compatibleOnly != true else { return }
        var identity = device.withoutReading()
        identity.identityConfirmed = true
        remembered[device.id] = identity
    }

    func visibleSample(_ device: DeviceSample) -> DeviceSample? {
        if device.probeRoute != nil && !discoveryOptions.canProbe { return nil }
        guard let cached = remembered[device.id], cached.identityConfirmed == true || cached.probeRoute != nil,
              !device.hasBatteryReading else { return device }

        // A placeholder on the same endpoint cannot establish that the bound peripheral is online.
        let passive = device.compatibleOnly == true || device.category == .receiver
        if cached.probeRoute != nil && !discoveryOptions.canProbe && passive { return nil }
        if passive || device.isUnlinked {
            var rememberedDevice = DeviceSample(id: device.id, name: cached.name, category: cached.category,
                                                connection: cached.connection, percent: nil, detail: "protocol.receiverUnlinked",
                                                charging: false, probeRoute: cached.probeRoute,
                                                identityConfirmed: cached.identityConfirmed)
            if device.name == cached.name && device.category == cached.category {
                rememberedDevice.previousBattery = device.previousBattery
            }
            return rememberedDevice
        }
        return device
    }

    func logicalID(_ endpoint: String) -> String {
        linkedEndpoints?[endpoint] ?? endpoint
    }

    func linkedConnectionIDs(for endpoint: String) -> Set<String> {
        let primary = logicalID(endpoint)
        let related = linkedEndpoints?.filter { $0.value == primary }.keys
        return Set(related ?? [:].keys).union([primary])
    }

    func canLink(_ primary: DeviceSample, _ alternate: DeviceSample) -> Bool {
        guard logicalID(primary.id) != logicalID(alternate.id),
              [.mouse, .keyboard, .headset, .gamepad].contains(primary.category),
              primary.category == alternate.category,
              linkedConnectionIDs(for: alternate.id).count == 1,
              let primaryFamily = primary.connectionFamily, let alternateFamily = alternate.connectionFamily,
              primaryFamily != alternateFamily else { return false }
        return !linkedConnectionIDs(for: primary.id).contains { remembered[$0]?.connectionFamily == alternateFamily }
    }

    @discardableResult
    mutating func link(_ primary: DeviceSample, _ alternate: DeviceSample) -> Bool {
        guard canLink(primary, alternate) else { return false }
        let target = logicalID(primary.id)
        let source = alternate.id
        var links = linkedEndpoints ?? [:]
        links[source] = target
        linkedEndpoints = links
        if remembered[primary.id] == nil { remembered[primary.id] = primary.withoutReading() }
        if remembered[alternate.id] == nil { remembered[alternate.id] = alternate.withoutReading() }
        if hidden.remove(source) != nil { hidden.insert(target) }
        if keyboardBindingPreference == source { keyboardBindingPreference = target }
        if let fallback = decorations.removeValue(forKey: source) {
            var appearance = decorations[target] ?? Decoration()
            if appearance.name.isEmpty { appearance.name = fallback.name }
            if appearance.category == nil { appearance.category = fallback.category }
            if appearance.color == nil { appearance.color = fallback.color }
            decorations[target] = appearance
        }
        return true
    }

    @discardableResult
    mutating func unlink(_ endpoint: String, from primary: String) -> Bool {
        guard linkedEndpoints?[endpoint] == logicalID(primary) else { return false }
        linkedEndpoints?.removeValue(forKey: endpoint)
        if linkedEndpoints?.isEmpty == true { linkedEndpoints = nil }
        return true
    }

    mutating func forget(_ device: DeviceSample) {
        let endpoints = linkedConnectionIDs(for: device.id)
        for endpoint in endpoints {
            if keyboardBindingPreference == endpoint { keyboardBindingPreference = nil }
            remembered.removeValue(forKey: endpoint)
            linkedEndpoints?.removeValue(forKey: endpoint)
        }
        if linkedEndpoints?.isEmpty == true { linkedEndpoints = nil }
        hidden.remove(device.id)
        decorations.removeValue(forKey: device.id)
    }

    func canRemoveFromPanel(_ device: DeviceSample) -> Bool {
        device.bluetoothBatteryComponent == nil && (device.category == .keyboard || device.isBluetooth)
            && remembered[logicalID(device.id)] != nil
    }

    func grouped(_ samples: [DeviceSample]) -> [DeviceSample] {
        Dictionary(grouping: samples, by: { logicalID($0.id) }).compactMap { id, group in
            let winner = group.min { left, right in
                let leftRank = (left.batteryReadingRank, left.connectionFamily?.rawValue ?? 3, left.id)
                let rightRank = (right.batteryReadingRank, right.connectionFamily?.rawValue ?? 3, right.id)
                return leftRank < rightRank
            }
            guard var device = winner else { return nil }
            device.id = id
            return device
        }
        .sorted {
            let result = name($0).localizedStandardCompare(name($1))
            return result == .orderedSame ? $0.id < $1.id : result == .orderedAscending
        }
    }

    func name(_ device: DeviceSample) -> String {
        guard let alias = decorations[device.id]?.name, !alias.isEmpty else { return device.name }
        return alias
    }

    func category(_ device: DeviceSample) -> DeviceCategory {
        decorations[device.id]?.category ?? device.category
    }

    func isPinned(_ id: String) -> Bool { !hidden.contains(logicalID(id)) }

    mutating func togglePin(_ id: String) {
        let id = logicalID(id)
        if hidden.remove(id) == nil { hidden.insert(id) }
    }

    mutating func clearPins(for current: [DeviceSample]) {
        hidden.formUnion(current.map { logicalID($0.id) })
        hidden.formUnion(remembered.keys.map(logicalID))
    }

    mutating func restorePins() { hidden.removeAll() }

    func offlineRows(from physical: [DeviceSample], liveIDs: Set<String>) -> [DeviceSample] {
        let detached = remembered.values.map { $0.withoutReading() }
        let unlinked = physical.filter(\.isUnlinked)
        let attachedIDs = Set(physical.map { logicalID($0.id) })
        return grouped(unlinked + detached.filter { !attachedIDs.contains(logicalID($0.id)) })
            .filter { !liveIDs.contains($0.id) }
    }

    func displayed(_ devices: [DeviceSample]) -> [DeviceSample] {
        let present = devices.filter { isPinned($0.id) && !$0.isUnlinked && $0.previousBattery == nil }
        let known = present.filter(\.hasBatteryReading)
        let candidates = known.isEmpty ? present : known
        return candidates.sorted {
            let left = (priority.rank($0), $0.reading ?? 101, name($0), $0.id)
            let right = (priority.rank($1), $1.reading ?? 101, name($1), $1.id)
            return left < right
        }
    }
}

enum DeviceColor {
    static func parse(_ input: String) -> UInt32? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let hex = text.hasPrefix("#") ? String(text.dropFirst()) : text
        if hex.utf8.count == 6, hex.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) {
            return UInt32(hex, radix: 16)
        }
        let separators = CharacterSet(charactersIn: ",，;；").union(.whitespacesAndNewlines)
        let values = text.components(separatedBy: separators).filter { !$0.isEmpty }
        guard values.count == 3, let r = UInt8(values[0]), let g = UInt8(values[1]), let b = UInt8(values[2]) else { return nil }
        return UInt32(r) << 16 | UInt32(g) << 8 | UInt32(b)
    }
}

enum LowBatteryPolicy {
    static func mergeAlerts(_ levels: inout [String: Int], from endpoint: String, to device: String) {
        guard endpoint != device, let previous = levels.removeValue(forKey: endpoint) else { return }
        levels[device] = min(levels[device] ?? previous, previous)
    }

    // Port of src/host.rs::notify_level. Pass the raw supported percentage.
    static func next(previous: Int?, percent: Int, threshold: Int) -> (level: Int?, notify: Bool) {
        guard percent != 0, threshold != 0 else { return (previous, false) }
        let last = previous ?? 101
        if percent > threshold { return (last <= threshold ? percent : previous, false) }
        if last > threshold || (percent < last && (percent <= 5 || last - percent >= 5)) {
            return (percent, true)
        }
        return (previous, false)
    }
}
