import AppKit
import SwiftUI

@main
struct Application {
    @MainActor
    static func main() throws {
        let mode: LaunchMode
        do { mode = try LaunchMode.parse(Array(CommandLine.arguments.dropFirst())) }
        catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(EXIT_FAILURE)
        }
        switch mode {
        case .version:
            print(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown")
            return
        case .smokeTest(let recognition):
            let passed = LaunchDemo.runSmokeTest(mode: recognition)
            if passed { print("PASS offline \(recognition.rawValue) demo smoke") }
            exit(passed ? EXIT_SUCCESS : EXIT_FAILURE)
        case let .preferenceFixture(action, id):
            do {
                if let report = try PreferencesFixture.run(action, id: id) {
                    print(String(decoding: report, as: UTF8.self))
                }
            } catch {
                FileHandle.standardError.write(Data("Isolated preference fixture failed.\n".utf8))
                exit(EXIT_FAILURE)
            }
            return
        case let .updateHealthCheck(version):
            exit(UpdateInstaller.version(of: Bundle.main.bundleURL) == version ? EXIT_SUCCESS : EXIT_FAILURE)
        case let .updateApply(path, pid):
            exit(UpdateInstaller.runHelper(ticket: URL(fileURLWithPath: path), oldPID: pid) ? EXIT_SUCCESS : EXIT_FAILURE)
        case .diagnostics(let options):
            let result = DeviceDiscovery.inspect(options: options, rememberIdentityConflicts: false)
            let controllers = ControllerSystemBattery()
            let rows = controllers.independentSamples(existingNativeRows: result.devices,
                                                      provenIndependentIDs: result.controllerIndependentIDs)
            var diagnostics = result.diagnostics
            controllers.addDiagnostics(&diagnostics, rows: rows)
            print(diagnostics.text(revision: sourceRevision))
            return
        case .snapshot:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let result = DeviceDiscovery.inspect(options: DiscoveryOptions(), rememberIdentityConflicts: false)
            let controllers = ControllerSystemBattery().independentSamples(existingNativeRows: result.devices,
                                                                           provenIndependentIDs: result.controllerIndependentIDs)
            let snapshot = Snapshot(revision: sourceRevision, devices: result.devices + controllers)
            print(String(decoding: try encoder.encode(snapshot), as: UTF8.self))
            return
        default: break
        }

        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let delegate = MenuBar(mode: mode)
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }

    private static var sourceRevision: String {
        Bundle.main.object(forInfoDictionaryKey: "WDBMSourceRevision") as? String ?? "unknown"
    }

    private struct Snapshot: Encodable {
        let revision: String
        let devices: [DeviceSample]
    }
}
