import CoreFoundation
import CryptoKit
import Foundation

/// Reads only the connected Bluetooth inventory published by macOS System Information.
enum BluetoothProfileReport {
    struct Accessory {
        let addressID: String
        let name: String
        let category: DeviceCategory
        let percent: Int?
        let casePercent: Int?
    }

    static func accessories() -> [Accessory]? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["-json", "-detailLevel", "basic", "-timeout", "4", "SPBluetoothDataType"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let deadline = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5, execute: deadline)
        defer { deadline.cancel() }
        var data = Data()
        let reader = output.fileHandleForReading
        do {
            while let block = try reader.read(upToCount: 16_384), !block.isEmpty {
                if data.count + block.count > 1_048_576 {
                    if process.isRunning { process.terminate() }
                    return nil
                }
                data.append(block)
            }
        } catch {
            if process.isRunning { process.terminate() }
            return nil
        }
        process.waitUntilExit()
        return process.terminationStatus == 0 ? decodedReport(data) : nil
    }

    static func decode(_ data: Data) -> [Accessory] {
        decodedReport(data) ?? []
    }

    private static func decodedReport(_ data: Data) -> [Accessory]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let reports = root["SPBluetoothDataType"] as? [[String: Any]] else { return nil }
        var accessories: [Accessory] = []
        for report in reports {
            guard let connected = report["device_connected"] as? [[String: Any]] else { continue }
            for device in connected {
                for (name, entry) in device {
                    guard let fields = entry as? [String: Any],
                          let rawAddress = fields["device_address"] as? String,
                          let id = addressID(rawAddress) else { continue }
                    let parts = ["device_batteryLevelLeft", "device_batteryLevelRight"]
                        .compactMap { percent(fields[$0]) }
                    let battery = percent(fields["device_batteryLevelMain"])
                        ?? percent(fields["device_batteryLevel"]) ?? parts.min()
                    let kind = fields["device_minorType"] as? String ?? ""
                    accessories.append(.init(addressID: id, name: name, category: category(kind),
                                             percent: battery, casePercent: percent(fields["device_batteryLevelCase"])))
                }
            }
        }
        return Dictionary(grouping: accessories, by: \.addressID).values.compactMap { $0.count == 1 ? $0[0] : nil }
    }

    static func addressID(_ value: String) -> String? {
        let hex = value.lowercased().filter { $0 != ":" && $0 != "-" }
        guard hex.utf8.count == 12, hex.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              hex != "000000000000", hex != "ffffffffffff" else { return nil }
        return SHA256.hash(data: Data(hex.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private static func percent(_ field: Any?) -> Int? {
        let value: Int?
        if let field = field as? String {
            let trimmed = field.trimmingCharacters(in: .whitespacesAndNewlines)
            value = trimmed.hasSuffix("%") ? Int(trimmed.dropLast()) : Int(trimmed)
        } else if let field = field as? NSNumber, CFGetTypeID(field) == CFNumberGetTypeID() {
            value = Int(exactly: field.doubleValue)
        } else {
            value = nil
        }
        return value.flatMap { (0...100).contains($0) ? $0 : nil }
    }

    private static func category(_ kind: String) -> DeviceCategory {
        let value = kind.lowercased()
        if value.contains("audio") || value.contains("headphone") || value.contains("headset") || value.contains("handsfree") {
            return .headset
        }
        if value.contains("keyboard") { return .keyboard }
        if value.contains("mouse") || value.contains("trackpad") { return .mouse }
        if value.contains("gamepad") || value.contains("joystick") { return .gamepad }
        return .bluetooth
    }
}
