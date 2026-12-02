import Foundation

enum LaunchModeTests {
    static func run() throws {
        try testPublicModes()
        try testInternalModes()
        try testPreferenceFixture()
        testExerciseCommands()
        testIsolatedFixtures()
        print("PASS macOS launch modes, offline smoke tests and tray command parsing")
    }

    private static func testPreferenceFixture() throws {
        let id = UUID(uuidString: "C770ABEF-A454-46E1-B93E-54BBF98D126D")!
        try expect(["--preferences-fixture", "write", id.uuidString], mode: .preferenceFixture(action: .write, id: id))
        try expect(["--preferences-fixture", "read", id.uuidString.lowercased()],
                   mode: .preferenceFixture(action: .read, id: id))
        try expect(["--preferences-fixture", "clean", id.uuidString], mode: .preferenceFixture(action: .clean, id: id))
        for invalid in ["/tmp/fixture", "local.wdbm.macos", "{\(id.uuidString)}",
                        id.uuidString.replacingOccurrences(of: "-", with: ""), " \(id.uuidString)", ""] {
            try expect(["--preferences-fixture", "clean", invalid], failure: .invalidArguments)
        }
        try expect(["--preferences-fixture", "delete", id.uuidString], failure: .invalidArguments)
        try expect(["--preferences-fixture", "write", id.uuidString, "/tmp/fixture"], failure: .invalidArguments)
    }

    private static func testPublicModes() throws {
        let modes: [([String], LaunchMode)] = [
            ([], .normal), (["--version"], .version), (["--preview"], .preview),
            (["--smoke-test"], .smokeTest(.normal)), (["--smoke-test", "compat"], .smokeTest(.compatible)),
            (["--demo-tray"], .demoTray), (["--exercise-tray"], .exerciseTray), (["--snapshot"], .snapshot),
            (["--diagnostics"], .diagnostics(.init())),
            (["--diagnostics", "--compatible", "--include-unknown"],
             .diagnostics(.init(mode: .compatible, includeUnknown: true))),
            (["--diagnostics", "--include-unknown"], .diagnostics(.init(includeUnknown: true)))
        ]
        for (arguments, expected) in modes { try expect(arguments, mode: expected) }
        for arguments in [["--unknown"], ["--version", "--preview"], ["--preview", "compat"],
                          ["--smoke-test", "compatible"], ["--smoke-test", "compat", "--preview"],
                          ["--diagnostics", "--smoke-test"]] {
            try expect(arguments, failure: .invalidArguments)
        }
    }

    private static func testInternalModes() throws {
        let ticket = "/tmp/Demo Folder/.wdbm-update-fixture/transaction.json"
        let receipt = "/tmp/Demo Folder/.wdbm-update-fixture/launched"
        try expect(["--update-health-check", "99.0.0"], mode: .updateHealthCheck(version: "99.0.0"))
        try expect(["--update-apply", ticket, "42"], mode: .updateApply(ticketPath: ticket, oldPID: 42))
        try expect(["--update-launch", receipt], mode: .updateLaunch(receiptPath: receipt))
        try expect(["--update-failed"], mode: .updateFailed)
        for value in ["--gpui-update-worker", "--gpui-health-start", "--gui-child"] {
            try expect([value], failure: .windowsWorker(value))
            try expect([value, "extra"], failure: .invalidArguments)
        }
        for arguments in [["--update-health-check"], ["--update-health-check", ""], ["--update-launch"],
                          ["--update-launch", "relative/receipt"], ["--update-launch", "/"],
                          ["--update-failed", "--preview"], ["--update-apply", ticket, "0"],
                          ["--update-apply", ticket, "1"], ["--update-apply", ticket, "-1"],
                          ["--update-apply", ticket, "2147483648"], ["--update-apply", ticket, "abc"],
                          ["--update-apply", "relative/ticket", "42"], ["--update-apply", ticket]] {
            try expect(arguments, failure: .invalidArguments)
        }
    }

    private static func testExerciseCommands() {
        precondition(TrayExerciseCommand.parse("settings") == .settings)
        precondition(TrayExerciseCommand.parse("\tflyout\r\n") == .flyout)
        precondition(TrayExerciseCommand.parse("quit ") == .quit)
        for invalid in ["", "Settings", "refresh", "quit later", "settings\nflyout"] {
            precondition(TrayExerciseCommand.parse(invalid) == nil)
        }
    }

    private static func testIsolatedFixtures() {
        precondition(LaunchDemo.runSmokeTest(mode: .normal))
        precondition(LaunchDemo.runSmokeTest(mode: .compatible))
        precondition(LaunchDemo.devices.map(\.name) == ["演示鼠标", "演示键盘"])
        precondition(LaunchDemo.devices.map(\.category) == [.mouse, .keyboard])
        precondition(LaunchDemo.devices.allSatisfy { $0.detail == LaunchDemo.label })
        var preferences = LaunchDemo.preferences(mode: .compatible)
        preferences.priority = .keyboard
        preferences.clearPins(for: LaunchDemo.devices)
        let fresh = LaunchDemo.preferences()
        precondition(!fresh.autoUpdates && fresh.hidden.isEmpty && fresh.remembered.isEmpty)
        precondition(fresh.priority == .mouse && fresh.recognitionMode == .normal)
    }

    private static func expect(_ arguments: [String], mode: LaunchMode) throws {
        let actual = try LaunchMode.parse(arguments)
        precondition(actual == mode)
    }

    private static func expect(_ arguments: [String], failure: LaunchMode.Failure) throws {
        do {
            _ = try LaunchMode.parse(arguments)
            preconditionFailure("Unexpectedly accepted invalid launch arguments")
        } catch let actual as LaunchMode.Failure {
            precondition(actual == failure)
        }
    }
}
