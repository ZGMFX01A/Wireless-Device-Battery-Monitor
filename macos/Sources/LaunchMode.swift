import Foundation

/// macOS entry points corresponding to src/main.rs, with native update transaction arguments.
enum LaunchMode: Equatable {
    case normal, version, preview, demoTray, exerciseTray, snapshot, updateFailed
    case smokeTest(RecognitionMode)
    case diagnostics(DiscoveryOptions)
    case updateHealthCheck(version: String)
    case updateApply(ticketPath: String, oldPID: Int32)
    case updateLaunch(receiptPath: String)
    case preferenceFixture(action: PreferenceFixtureAction, id: UUID)

    enum Failure: LocalizedError, Equatable {
        case invalidArguments
        case windowsWorker(String)

        var errorDescription: String? {
            switch self {
            case .invalidArguments: "命令行参数无效。"
            case .windowsWorker(let command): "\(command) 是 Windows 专用的内部进程入口。"
            }
        }
    }

    static func parse(_ arguments: [String]) throws -> LaunchMode {
        switch arguments {
        case []: return .normal
        case ["--version"]: return .version
        case ["--preview"]: return .preview
        case ["--smoke-test"]: return .smokeTest(.normal)
        case ["--smoke-test", "compat"]: return .smokeTest(.compatible)
        case ["--demo-tray"]: return .demoTray
        case ["--exercise-tray"]: return .exerciseTray
        case ["--snapshot"]: return .snapshot
        case ["--update-failed"]: return .updateFailed
        default: break
        }

        switch arguments.first {
        case "--diagnostics" where arguments.dropFirst().allSatisfy({
            $0 == "--compatible" || $0 == "--include-unknown"
        }):
            return .diagnostics(DiscoveryOptions(mode: arguments.contains("--compatible") ? .compatible : .normal,
                                                includeUnknown: arguments.contains("--include-unknown")))
        case "--update-health-check" where arguments.count == 2 && !arguments[1].isEmpty:
            return .updateHealthCheck(version: arguments[1])
        case "--update-apply" where arguments.count == 3:
            guard isAbsolutePath(arguments[1]), let pid = Int32(arguments[2]), pid > 1 else {
                throw Failure.invalidArguments
            }
            return .updateApply(ticketPath: arguments[1], oldPID: pid)
        case "--update-launch" where arguments.count == 2 && isAbsolutePath(arguments[1]):
            return .updateLaunch(receiptPath: arguments[1])
        case "--preferences-fixture" where arguments.count == 3:
            guard let action = PreferenceFixtureAction(rawValue: arguments[1]),
                  let id = UUID(uuidString: arguments[2]),
                  id.uuidString.caseInsensitiveCompare(arguments[2]) == .orderedSame else {
                throw Failure.invalidArguments
            }
            return .preferenceFixture(action: action, id: id)
        case let worker? where arguments.count == 1
            && ["--gpui-update-worker", "--gpui-health-start", "--gui-child"].contains(worker):
            // The Windows executable and JSON IPC are replaced by UpdateInstaller and native in-process windows.
            throw Failure.windowsWorker(worker)
        default: throw Failure.invalidArguments
        }
    }

    private static func isAbsolutePath(_ path: String) -> Bool {
        path.first == "/" && path.count > 1 && !path.utf8.contains(0)
    }
}

enum PreferenceFixtureAction: String {
    case write, read, clean
}

enum TrayExerciseCommand: Equatable {
    case settings, flyout, quit

    /// The caller ends the session on EOF, or when this parser returns `.quit`.
    static func parse(_ line: String) -> TrayExerciseCommand? {
        switch line.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "settings": .settings
        case "flyout": .flyout
        case "quit": .quit
        default: nil
        }
    }
}

/// Uses the two demonstration readings from Windows State::demo without touching AppKit or services.
enum LaunchDemo {
    static let label = "演示数据"
    static let devices: [DeviceSample] = [
        .init(id: "demo-mouse", name: "演示鼠标", category: .mouse, connection: label,
              percent: 72, detail: label, charging: false, precision: .reportedPercent),
        .init(id: "demo-keyboard", name: "演示键盘", category: .keyboard, connection: label,
              percent: 35, detail: label, charging: true, precision: .reportedPercent)
    ]

    static func preferences(mode: RecognitionMode = .normal) -> Preferences {
        var preferences = Preferences()
        preferences.recognitionMode = mode
        preferences.autoUpdates = false
        return preferences
    }

    /// The Windows compatible test starts suspended workers. On macOS the equivalent check
    /// exercises the real recognition policy and tray pipeline with fixtures, without a device scan.
    static func runSmokeTest(mode: RecognitionMode) -> Bool {
        var preferences = self.preferences(mode: mode)
        let shown = preferences.displayed(preferences.grouped(devices))
        guard shown.map(\.reading) == [72, 35], shown.map(\.charging) == [false, true],
              shown.allSatisfy({ $0.connection == label }), preferences.discoveryOptions.mode == mode else {
            return false
        }

        func unknownCategory() -> DeviceCategory? {
            USBDiscoveryPolicy.compatibleCategory(name: "Unidentified keyboard fixture", category: .keyboard,
                                                  hasExternalHID: true, options: preferences.discoveryOptions)
        }

        guard unknownCategory() == nil else { return false }
        preferences.includeUnknownDevices = true
        return unknownCategory() == (mode == .compatible ? .keyboard : nil)
    }
}
