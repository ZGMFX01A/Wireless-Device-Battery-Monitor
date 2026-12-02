import Foundation
import GameController

/// Reads connected controllers from Game Controller without registering input handlers.
/// See https://developer.apple.com/documentation/gamecontroller/gccontroller/battery.
@MainActor
final class ControllerSystemBattery {
    nonisolated private static let idPrefix = "gc-session-"
    private var identities = SessionIdentities()
    private(set) var connectedCount = 0

    struct Reading: Equatable {
        let percent: Int?
        let detail: String
        let charging: Bool
    }

    /// Every overlapping or unclassified native row must take precedence. A caller can mark a
    /// row independent when its discovery route establishes that it cannot be a GCController.
    /// Names, product categories, connection counts and ordering are insufficient evidence.
    nonisolated static func canPublish(existingNativeRows: [DeviceSample], provenIndependentIDs: Set<String>) -> Bool {
        var seen = Set<String>()
        return existingNativeRows.allSatisfy { provenIndependentIDs.contains($0.id) && seen.insert($0.id).inserted }
    }

    nonisolated static func isSessionIdentity(_ id: String) -> Bool { id.hasPrefix(idPrefix) }

    /// The row identifiers survive refreshes during one connection. They are unsuitable for
    /// saving history, remembering devices or linking another connection.
    func independentSamples(existingNativeRows: [DeviceSample],
                            provenIndependentIDs: Set<String> = [], known: Set<String>? = nil) -> [DeviceSample] {
        if known?.isEmpty == true { return [] }
        let controllers = GCController.controllers().filter { !$0.isSnapshot }
        let ids = identities.ids(for: controllers)
        connectedCount = Set(ids).count
        guard Self.canPublish(existingNativeRows: existingNativeRows, provenIndependentIDs: provenIndependentIDs)
        else { return [] }

        var seen = Set<String>()
        return zip(controllers, ids).compactMap { controller, id in
            guard (known?.contains(id) ?? true), seen.insert(id).inserted else { return nil }
            let reading = controller.battery.map {
                Self.reading(level: $0.batteryLevel, state: $0.batteryState)
            }
            return DeviceSample(id: id, name: Self.displayName(controller), category: .gamepad,
                                connection: "mac.controller.system", percent: reading?.percent,
                                detail: reading?.detail ?? "macOS 未发布该设备电量",
                                charging: reading?.charging ?? false,
                                precision: reading?.percent == nil ? nil : .reportedPercent)
        }
    }

    func addDiagnostics(_ diagnostics: inout DiscoveryDiagnostics, rows: [DeviceSample]) {
        diagnostics.systemControllerCount = connectedCount
        diagnostics.shownSystemControllers = rows.count
        diagnostics.entries.append(contentsOf: rows.map {
            .init(transport: "GameController", route: "system-controller", category: $0.category,
                  hasBattery: $0.reading != nil, outcome: .init(sample: $0))
        })
    }

    private static func displayName(_ controller: GCController) -> String {
        let vendorName = controller.vendorName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let vendorName, !vendorName.isEmpty { return vendorName }
        let category = controller.productCategory.trimmingCharacters(in: .whitespacesAndNewlines)
        return category.isEmpty ? "Game Controller" : category
    }

    nonisolated static func reading(level: Float, state: GCDeviceBattery.State) -> Reading {
        let validLevel = level.isFinite && (0...1).contains(level)
        let percent = validLevel ? Int((level * 100).rounded()) : nil
        switch state {
        case .discharging:
            return Reading(percent: percent, detail: percent == nil ? "protocol.noReading" : "macOS 报告电量",
                           charging: false)
        case .charging:
            return Reading(percent: percent, detail: "protocol.charging", charging: true)
        case .full:
            // A full state with an inconsistent level may be a transient property update.
            return Reading(percent: level == 1 ? 100 : nil,
                           detail: level == 1 ? "protocol.charged" : "protocol.noReading", charging: false)
        default:
            // Apple uses 0.0 as the default level. An unknown state cannot authenticate a zero.
            let reported = level > 0 ? percent : nil
            return Reading(percent: reported, detail: reported == nil ? "protocol.noReading" : "protocol.chargeUnknown",
                           charging: false)
        }
    }

    struct SessionIdentities {
        private struct Entry {
            weak var object: AnyObject?
            let id: String
        }

        private var entries: [ObjectIdentifier: Entry] = [:]

        mutating func ids(for objects: [AnyObject]) -> [String] {
            let connected = Set(objects.map(ObjectIdentifier.init))
            entries = entries.filter { connected.contains($0.key) && $0.value.object != nil }
            return objects.map { object in
                let key = ObjectIdentifier(object)
                if let previous = entries[key], previous.object === object { return previous.id }
                let id = ControllerSystemBattery.idPrefix + UUID().uuidString.lowercased()
                entries[key] = Entry(object: object, id: id)
                return id
            }
        }
    }
}
