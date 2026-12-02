import CoreGraphics
import CryptoKit
import Foundation

@main
struct BehaviorTests {
    static func main() async throws {
        var prefs = Preferences()
        let mouse = sample("mouse", .mouse, 90)
        let keyboard = sample("keyboard", .keyboard, 25)
        let headset = sample("headset", .headset, 50, connection: "Bluetooth")
        let unread = sample("unread", .mouse, nil)
        let empty = sample("empty", .mouse, 0)
        let readings = [keyboard, headset, unread, mouse]

        precondition(prefs.low == 20 && prefs.interval == 30 && !prefs.autoUpdates)
        precondition(prefs.displayed(readings).map(\.id) == [mouse.id, keyboard.id, headset.id])
        prefs.priority = .bluetooth
        precondition(prefs.displayed(readings).first?.id == headset.id)
        prefs.priority = .headset
        precondition(prefs.displayed(readings).first?.id == headset.id)
        prefs.priority = .lowest
        precondition(prefs.displayed(readings).first?.id == keyboard.id)
        precondition(prefs.displayed([unread]).first?.reading == nil)
        precondition(prefs.displayed([empty]).first?.reading == 0)
        precondition(prefs.displayed([]).isEmpty)
        prefs.hidden.insert(keyboard.id)
        precondition(prefs.displayed(readings).first?.id == headset.id)
        let roundTrip = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
        precondition(roundTrip.priority == .lowest && roundTrip.hidden.contains(keyboard.id))
        precondition(roundTrip.showReleaseNotes)
        try discoveryPreferencesAndRedaction()
        try LaunchModeTests.run()
        BASTests.run()
        try promptedPreferences()
        try voltageReading()
        var hint = RecognitionHint()
        precondition(!hint.completed(found: false, at: 100))
        precondition(!hint.completed(found: false, at: 161))
        precondition(hint.completed(found: false, at: 180))
        hint.dismiss()
        precondition(!hint.completed(found: false, at: 190) && !hint.completed(found: false, at: 192))
        hint = RecognitionHint()
        precondition(!hint.completed(found: false, at: 1))
        precondition(!hint.completed(found: true, at: 2))
        precondition(!hint.completed(found: false, at: 3))
        try connectionBinding()
        try historyAndPins()
        deviceCards()
        deviceReadOperations()
        var retry = AutomaticUpdateRetry()
        precondition((0..<6).map { _ in retry.next(failed: true) } == [300, 600, 1200, 2400, 3600, 3600])
        precondition(retry.next(failed: false) == 21_600 && retry.next(failed: true) == 300)
        let normalizedSize = SettingsWindowSize(width: 10, height: 5000).normalized
        precondition(normalizedSize == SettingsWindowSize(width: 380, height: 2160))
        prefs.settingsWindowSize = SettingsWindowSize(width: 601, height: 753)
        let restoredSize = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
        precondition(restoredSize.settingsWindowSize == SettingsWindowSize(width: 601, height: 753))
        precondition(DeviceColor.parse("#169976") == 0x169976)
        precondition(DeviceColor.parse("22，153；118") == 0x169976)
        precondition(DeviceColor.parse("256, 0, 1") == nil)

        precondition(!LowBatteryPolicy.next(previous: nil, percent: 0, threshold: 20).notify)
        precondition(!LowBatteryPolicy.next(previous: nil, percent: 10, threshold: 0).notify)
        precondition(LowBatteryPolicy.next(previous: nil, percent: 20, threshold: 20).notify)
        precondition(!LowBatteryPolicy.next(previous: 20, percent: 20, threshold: 20).notify)
        precondition(!LowBatteryPolicy.next(previous: 20, percent: 18, threshold: 20).notify)
        precondition(LowBatteryPolicy.next(previous: 20, percent: 15, threshold: 20).notify)
        precondition(LowBatteryPolicy.next(previous: 20, percent: 50, threshold: 20).level == 50)
        precondition(BluetoothBatteryLevel.decode(Data([0])) == 0)
        precondition(BluetoothBatteryLevel.decode(Data([100])) == 100)
        precondition(BluetoothBatteryLevel.decode(Data([101])) == nil)
        precondition(BluetoothBatteryLevel.decode(Data([25, 75])) == nil)
        let report = Data(#"""
        {"SPBluetoothDataType":[{"device_connected":[
          {"Test headset":{"device_address":"AB:00:00:00:00:12","device_minorType":"Headphones",
           "device_batteryLevelLeft":"82%","device_batteryLevelRight":"0%","device_batteryLevelCase":"67%"}},
          {"Missing battery":{"device_address":"BE-00-00-00-00-13","device_batteryLevelMain":"110%"}},
          {"Invalid id":{"device_address":"000000000000","device_batteryLevelMain":"44%"}}
        ],"device_not_connected":[{"Previous keyboard":{"device_address":"C0:00:00:00:00:14",
          "device_batteryLevelMain":"98%"}}]}]}
        """#.utf8)
        let accessories = BluetoothProfileReport.decode(report)
        precondition(accessories.count == 2)
        let headsetProfile = accessories.first { $0.name == "Test headset" }
        precondition(headsetProfile?.percent == 0 && headsetProfile?.casePercent == 67
                     && headsetProfile?.category == .headset)
        precondition(headsetProfile?.addressID == BluetoothProfileReport.addressID("ab-00-00-00-00-12"))
        precondition(accessories.first { $0.name == "Missing battery" }?.percent == nil)
        precondition(BluetoothProfileReport.decode(Data("invalid".utf8)).isEmpty)

        let primary = CGRect(x: 0, y: 0, width: 2560, height: 1410)
        let tray = CGRect(x: 1520, y: 1413, width: 84, height: 24)
        let placed = PanelPlacement.frame(anchoredTo: tray, visibleFrame: primary)
        precondition(primary.contains(placed) && placed.maxY < tray.minY)
        precondition(placed.size == PanelPlacement.preferredSize)
        let secondary = CGRect(x: -1024, y: 1600, width: 1024, height: 468)
        let secondaryTray = CGRect(x: -1014, y: 2071, width: 60, height: 24)
        let clamped = PanelPlacement.frame(anchoredTo: secondaryTray, visibleFrame: secondary)
        precondition(secondary.contains(clamped) && clamped.maxY < secondaryTray.minY)
        precondition(clamped.height < PanelPlacement.preferredSize.height)

        let win = Data(#"{"assets":[{"name":"WirelessDeviceBatteryMonitor-v3.2.0.exe"}],"body":""}"#.utf8)
        precondition(Updates.evaluate(win, version: "3.0.0", key: nil) == .windows)
        let listing = "<a href='/download/v3.4.0/WirelessDeviceBatteryMonitor-v3.4.0.exe'>"
        precondition(Updates.publicListing(listing, version: "3.4.0") == .windows)
        precondition(Updates.publicListing(listing + "<a href='package.dmg'>", version: "3.4.0") == .failed)
        let originalURL = URL(string: "https://github.com/upstream/project/releases/latest")!
        precondition(UpdateTransport.routes(for: originalURL, mirrors: ["https://example.test/proxy"]).map(\.absoluteString) ==
            [originalURL.absoluteString, "https://example.test/proxy/" + originalURL.absoluteString])
        precondition(UpdateTransport.mirrorPrefixes([" ", "https://a.test", "https://a.test/"]) == ["https://a.test/"])
        for invalid in ["http://a.test", "https://user@a.test", "https://a.test?x=1", "https://a.test/#anchor"] {
            precondition(UpdateTransport.mirrorPrefixes([invalid]) == nil)
        }
        precondition(UpdateTransport.mirrorPrefixes(["https://a.test", "https://b.test", "https://c.test", "https://d.test"]) == nil)
        precondition(UpdateTransport.mirrorPrefixes([]) == [])
        try await updateTransport()
        let key = Curve25519.Signing.PrivateKey()
        let publicKey = encode(key.publicKey.rawRepresentation)
        let manifest = "{\"version\":\"3.2.0\",\"size\":14,\"sha256\":\"\(String(repeating: "01", count: 32))\",\"target\":\"universal-apple-darwin\",\"notes\":\"更新说明\",\"notes_en\":\"Release notes\"}"
        let signature = try encode(key.signature(for: Data(manifest.utf8)))
        let signed = try release(manifest, signature)
        precondition(Updates.evaluate(signed, version: "3.0.0", key: publicKey) == .available("3.2.0"))
        precondition(Updates.evaluate(signed, version: "3.2.0", key: publicKey) == .current)
        precondition(Updates.evaluate(signed, version: "3.0.0", key: nil) == .noKey)
        let installed = Updates.signedOffer(signed, version: "3.2.0", key: publicKey)
        precondition(installed.package == nil && installed.currentNotes?.version == "3.2.0")
        precondition(installed.currentNotes?.text(language: .zh) == "更新说明")
        precondition(installed.currentNotes?.text(language: .en) == "Release notes")
        precondition(Updates.signedOffer(signed, version: "3.0.0", key: publicKey).currentNotes == nil)
        precondition(Updates.signedOffer(signed, version: "3.3.0", key: publicKey).currentNotes == nil)
        precondition(Updates.signedOffer(signed, version: "3.2.0", key: nil).currentNotes == nil)
        let tampered = try release(manifest.replacingOccurrences(of: "14", with: "15"), signature)
        precondition(Updates.evaluate(tampered, version: "3.0.0", key: publicKey) == .invalid)
        precondition(Updates.signedOffer(tampered, version: "3.2.0", key: publicKey).currentNotes == nil)

        print("macOS behavior tests passed: selection, preferences, alert deduplication, signed release metadata")
    }

    private static func promptedPreferences() throws {
        var prefs = Preferences()
        precondition(prefs.canShowStarPrompt(at: 100))
        prefs.recordStarPrompt(at: 100)
        prefs.recordStarPrompt(at: 99)
        precondition(!prefs.canShowStarPrompt(at: 99))
        precondition(!prefs.canShowStarPrompt(at: 100 + 15 * 86_400 - 1))
        precondition(prefs.canShowStarPrompt(at: 100 + 15 * 86_400))
        precondition(prefs.hasUnseenReleaseNotes("3.4.0"))
        prefs.seenReleaseVersion = "3.4.0"
        precondition(!prefs.hasUnseenReleaseNotes("3.4.0") && prefs.hasUnseenReleaseNotes("3.4.1"))
        prefs.showReleaseNotes = false
        precondition(!prefs.hasUnseenReleaseNotes("3.4.1"))
        precondition(ReleaseNotes(version: "3.4.0", chinese: "正文", english: "  ").text(language: .en) == "正文")
        precondition(!prefs.discoveryOptions.canProbe)
        prefs.activeProbeEnabled = true
        precondition(!prefs.activeProbeEnabled)
        prefs.recognitionMode = .compatible
        prefs.includeUnknownDevices = true
        precondition(prefs.discoveryOptions.discoversUnknown && !prefs.discoveryOptions.canProbe)
        prefs.activeProbeEnabled = true
        precondition(prefs.discoveryOptions.canProbe)
        let permission = ProbePermission()
        let disabled = permission.makeCheck()
        permission.setAllowed(true)
        let enabled = permission.makeCheck()
        precondition(!disabled() && enabled())
        permission.setAllowed(false)
        precondition(!enabled())
        permission.setAllowed(true)
        precondition(!enabled() && permission.makeCheck()())

        let device = DeviceSample(id: "bound-endpoint", name: "Verified", category: .keyboard, connection: "2.4 GHz",
                                  percent: 48, detail: "protocol.reported", charging: false, probeRoute: .aulaHFDStatus32)
        prefs.bindKeyboard(device)
        prefs.rememberObservation(device)
        precondition(prefs.keyboardBinding?.name == "Verified" && prefs.keyboardBinding?.reading == nil)
        let restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
        precondition(restored.lastStarPromptAt == 100 && restored.activeProbeEnabled && restored.keyboardBinding?.probeRoute != nil)
        let passive = DeviceSample(id: device.id, name: "Generic", category: .receiver, connection: "USB",
                                   percent: nil, detail: "protocol.noReading", charging: false, compatibleOnly: true)
        precondition(prefs.visibleSample(passive)?.name == "Verified" && prefs.visibleSample(passive)?.isUnlinked == true)
        prefs.recognitionMode = .normal
        precondition(!prefs.activeProbeEnabled && prefs.visibleSample(passive) == nil && prefs.visibleSample(device) == nil)
        precondition(prefs.offlineRows(from: [], liveIDs: []).first?.probeRoute == .aulaHFDStatus32)
        prefs.recognitionMode = .compatible
        precondition(!prefs.discoveryOptions.canProbe)

        var history = BatteryHistory()
        var queried = device
        queried.historyPolicy = .retainDuringReadFailure
        var regular = queried
        regular.id = "standard-endpoint"
        regular.probeRoute = nil
        let now = Date(timeIntervalSinceReferenceDate: 300)
        _ = history.reconcile([queried, regular], at: now, manual: false)
        history.discardCompatibilityProbes()
        let missing = history.reconcile([queried.withoutReading(), regular.withoutReading()], at: now + 10, manual: false)
        precondition(missing[0].previousBattery == nil && missing[1].previousBattery?.percent == 48)

        var registered = device
        registered.probeRoute = nil
        prefs.rememberObservation(registered)
        precondition(prefs.keyboardBinding?.probeRoute == nil)
    }

    private static func voltageReading() throws {
        let voltage = DeviceSample(id: "cloud-core", name: "HyperX Cloud Core Wireless", category: .headset,
                                   connection: "2.4 GHz", percent: nil, detail: "protocol.batteryVoltage",
                                   charging: false, batteryMillivolts: 3441)
        let unknown = DeviceSample(id: "second", name: "Receiver", category: .headset, connection: "USB",
                                   percent: nil, detail: "protocol.noReading", charging: false)
        let percentage = DeviceSample(id: "third", name: "Headset", category: .headset, connection: "Bluetooth",
                                      percent: 70, detail: "protocol.reported", charging: false)
        precondition(voltage.batteryLabel == "3441 mV" && voltage.reading == nil && voltage.percentageLabel == nil)
        precondition(DiscoveryDiagnostics.Outcome(sample: voltage) == .voltageOnly)
        precondition(Preferences().displayed([unknown, voltage, percentage]) == [percentage, voltage])
        var preferences = Preferences()
        precondition(preferences.link(voltage, percentage))
        precondition(preferences.grouped([voltage, percentage]).first?.batteryLabel == "70%")
        precondition(preferences.grouped([voltage]).first?.batteryLabel == "3441 mV")
        precondition(preferences.remembered[voltage.id]?.batteryMillivolts == nil)
        let roundTrip = try JSONDecoder().decode(DeviceSample.self, from: JSONEncoder().encode(voltage))
        precondition(roundTrip == voltage)
        var history = BatteryHistory()
        let time = Date(timeIntervalSinceReferenceDate: 300)
        precondition(history.reconcile([voltage], at: time, manual: false).first?.sampledAt == time)
        precondition(history.reconcile([voltage.withoutReading()], at: time + 5, manual: false).first?.batteryLabel == nil)
    }

    private static func deviceReadOperations() {
        var scheduler = DeviceReadQueue()
        scheduler.enqueue(.automatic)
        precondition(scheduler.start() == .automatic)
        scheduler.enqueue(.automatic)
        scheduler.enqueue(.refresh)
        scheduler.enqueue(.refresh)
        scheduler.enqueue(.scan)
        precondition(scheduler.start() == nil)
        scheduler.finish(.automatic)
        precondition(scheduler.start() == .refresh)
        scheduler.enqueue(.refresh)
        precondition(scheduler.start() == nil)
        scheduler.finish(.refresh)
        precondition(scheduler.start() == .scan)
        scheduler.finish(.scan)
        precondition(scheduler.start() == .automatic)
        scheduler.finish(.automatic)
        precondition(scheduler.start() == nil)

        let time = Date(timeIntervalSinceReferenceDate: 500)
        let zero = sample("known-zero", .mouse, 0)
        let unknown = sample("not-in-scope", .mouse, 90)
        let missing = sample("offline", .keyboard, nil)
        var cached = sample("throttled", .keyboard, 71)
        cached.probeRoute = .aulaHFDStatus32
        cached.sampledAt = time - 30
        var tally = DeviceReadTally()
        precondition(tally.feedback == .noTargets)
        tally.record([unknown, cached], expected: [cached.id], startedAt: time)
        precondition(tally == .init(limited: 1) && tally.feedback == .limited)
        tally.record([zero, unknown, missing], expected: [zero.id, missing.id, "unplugged"], startedAt: time)
        precondition(tally == .init(read: 1, failed: 2, limited: 1) && tally.feedback == .partial)
        precondition(DeviceReadTally(read: 1).feedback == .refreshed)
        precondition(DeviceReadTally(failed: 1).feedback == .refreshFailed)
        print("PASS serialized refresh/scan, duplicate requests, empty/disconnected scope, partial failure and cached reads")
    }

    private static func deviceCards() {
        let time = Date(timeIntervalSinceReferenceDate: 300)
        var keyboard = sample("card-keyboard", .keyboard, 0)
        keyboard.sampledAt = time
        var prefs = Preferences()
        func card(_ device: DeviceSample, online: Bool = true) -> DeviceCardBattery {
            DeviceCardBattery(device: device, online: online, options: prefs.discoveryOptions)
        }
        let live = card(keyboard)
        precondition(live.percent == 0 && live.label == "0%" && live.status == "mac.connected" && live.sampledAt == time)
        var failed = keyboard.withoutReading()
        precondition(card(failed).label == nil && card(failed).sampledAt == nil && card(failed).status == "mac.no_reading")
        precondition(card(failed, online: false).status == "device.offline")
        failed.previousBattery = .init(percent: 83, precision: .quantized, time: time)
        let held = card(failed)
        let offline = card(failed, online: false)
        precondition(held.label == "≈83%" && held.status == "device.previous" && held.sampledAt == time)
        precondition(offline.label == "≈83%" && offline.status == "device.offline_previous" && offline.sampledAt == time)
        precondition(prefs.displayed([failed]).isEmpty && failed.reading == nil)
        var gated = failed.withoutReading()
        gated.probeRoute = .aulaHFDStatus64
        precondition(card(gated, online: false).status == "device.compatible_only")
        let full = DeviceSample(id: "full", name: "Full", category: .keyboard, connection: "USB", percent: 100,
                                detail: "protocol.charged", charging: false)
        precondition(card(full).label == "100%" && card(full).status == "device.full")
        precondition(card(sample("100", .mouse, 100)).status == "mac.connected")
        precondition(card(LaunchDemo.devices[1]).charging && card(LaunchDemo.devices[1]).status == "device.charging")

        precondition(!prefs.canRemoveFromPanel(keyboard))
        prefs.bindKeyboard(keyboard)
        precondition(prefs.canRemoveFromPanel(keyboard))
        prefs.forget(keyboard)
        precondition(!prefs.canRemoveFromPanel(keyboard) && prefs.keyboardBinding == nil)
        var bluetooth = sample("ble-fixture", .bluetooth, nil)
        prefs.remember(bluetooth)
        precondition(prefs.canRemoveFromPanel(bluetooth))
        bluetooth.bluetoothBatteryComponent = .init(parentID: "ble-fixture", description: 0x010D, ordinal: 1)
        precondition(!prefs.canRemoveFromPanel(bluetooth))
        print("PASS device card reports live, held, offline, power and removal states")
    }

    private static func historyAndPins() throws {
        func reading(_ id: String = "receiver-port", name: String = "Mouse", percent: Int?,
                     detail: String = "protocol.reported", charging: Bool = false,
                     policy: BatteryHistory.Policy = .retainDuringReadFailure) -> DeviceSample {
            DeviceSample(id: id, name: name, category: .mouse, connection: "2.4 GHz", percent: percent,
                         detail: detail, charging: charging, precision: .quantized, historyPolicy: policy)
        }
        let start = Date(timeIntervalSinceReferenceDate: 100)
        let fail = reading(percent: nil, detail: "protocol.receiverUnlinked")
        let live = reading(percent: 50)
        var history = BatteryHistory()
        precondition(history.reconcile([live], at: start, manual: false)[0].sampledAt == start)
        let held = history.reconcile([fail], at: start + 30, manual: false)[0]
        precondition(held.reading == nil && held.isUnlinked && held.previousBattery?.label == "≈50%")
        precondition(held.previousBattery?.time == start)
        let zero = history.reconcile([reading(percent: 0)], at: start + 45, manual: false)[0]
        precondition(zero.reading == 0 && zero.previousBattery == nil && zero.sampledAt == start + 45)
        let charging = reading(percent: nil, detail: "protocol.charging", charging: true)
        precondition(history.reconcile([charging], at: start + 50, manual: false)[0].previousBattery == nil)
        precondition(history.reconcile([fail], at: start + 60, manual: false)[0].previousBattery == nil)
        _ = history.reconcile([live], at: start + 65, manual: false)
        precondition(history.reconcile([reading(name: "Other child", percent: nil)], at: start + 70, manual: false)[0].previousBattery == nil)
        _ = history.reconcile([live], at: start + 75, manual: false)
        _ = history.reconcile([], at: start + 78, manual: false)
        precondition(history.reconcile([fail], at: start + 80, manual: false)[0].previousBattery == nil)

        let first = reading(percent: 89, policy: .filterMouseJump)
        let drop = reading(percent: 25, policy: .filterMouseJump)
        _ = history.reconcile([first], at: start, manual: false)
        let filtered = history.reconcile([drop], at: start + 4, manual: false)[0]
        precondition(filtered.reading == nil && filtered.previousBattery?.percent == 89)
        precondition(Preferences().displayed([filtered]).isEmpty)
        precondition(history.reconcile([drop], at: start + 5, manual: true)[0].reading == 25)
        precondition(history.reconcile([first], at: start + 310, manual: false)[0].reading == 89)
        let hidden = [
            reading("first", percent: 67),
            reading("offline", percent: 23)
        ]
        var prefs = Preferences()
        prefs.remembered["offline"] = hidden[1]
        prefs.clearPins(for: Array(hidden.prefix(1)))
        precondition(!prefs.isPinned("first") && !prefs.isPinned("offline") && prefs.isPinned("new"))
        let restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
        precondition(!restored.isPinned("offline") && restored.offlineRows(from: [], liveIDs: [])[0].reading == nil)
        let presentHistory = prefs.offlineRows(from: [held], liveIDs: [])
        precondition(presentHistory.first(where: { $0.id == held.id })?.previousBattery?.label == "≈50%")
        prefs.togglePin("first")
        precondition(prefs.isPinned("first") && !prefs.isPinned("offline"))
        prefs.restorePins()
        precondition(prefs.isPinned("offline"))

        let wired = DeviceSample(id: "wired", name: "Mouse", category: .mouse, connection: "USB",
                                 percent: 20, detail: "", charging: false)
        prefs.togglePin(live.id)
        prefs.decorations[live.id] = Decoration(name: "Alias", category: nil, color: nil)
        precondition(prefs.link(wired, live))
        precondition(!prefs.isPinned(wired.id) && !prefs.hidden.contains(live.id))
        precondition(prefs.decorations[live.id] == nil && prefs.name(wired) == "Alias")
        prefs.forget(wired)
        precondition(prefs.isPinned(wired.id) && prefs.decorations[wired.id] == nil)
        var alerts = [live.id: 15, wired.id: 50]
        LowBatteryPolicy.mergeAlerts(&alerts, from: live.id, to: wired.id)
        precondition(alerts == [wired.id: 15] && !LowBatteryPolicy.next(previous: alerts[wired.id], percent: 15, threshold: 20).notify)
    }

    private static func updateTransport() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [UpdateFixtureURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let url = URL(string: "https://fixture.invalid/asset")!
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("wb001-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: cache) }
        let zip = UpdateFixtureURLProtocol.payload
        let digest = encode(Data(SHA256.hash(data: zip)))
        let offer = UpdatePackage(version: "3.5.0", size: UInt64(zip.count), sha256: digest,
                                  target: "universal-apple-darwin")
        let metadata = try await UpdateTransport.metadata(from: url, using: session)
        precondition(metadata == zip)
        let downloaded = try await UpdateTransport.download(offer, from: url, using: session, cacheDirectory: cache) { _ in }
        defer { try? FileManager.default.removeItem(at: downloaded) }
        let stored = try Data(contentsOf: downloaded)
        precondition(stored == zip)
        let prefix = zip.prefix(UpdateFixtureURLProtocol.resumeOffset)
        let partial = cache.appendingPathComponent(digest + ".partial")
        try prefix.write(to: partial)
        let resumed = try await UpdateTransport.download(offer,
            from: URL(string: "https://fixture.invalid/resume")!, using: session, cacheDirectory: cache) { _ in }
        defer { try? FileManager.default.removeItem(at: resumed) }
        let complete = try Data(contentsOf: resumed)
        precondition(complete == zip && !FileManager.default.fileExists(atPath: partial.path))

        try prefix.write(to: partial)
        let normal = try await UpdateTransport.download(offer, from: url, using: session,
                                                         cacheDirectory: cache) { _ in }
        defer { try? FileManager.default.removeItem(at: normal) }
        let restarted = try Data(contentsOf: normal)
        precondition(restarted == zip)
        let invalid = UpdatePackage(version: offer.version, size: offer.size,
                                    sha256: String(repeating: "0", count: 64), target: offer.target)
        do {
            _ = try await UpdateTransport.download(invalid, from: url, using: session, cacheDirectory: cache) { _ in }
            preconditionFailure("an unauthenticated mirror body must not reach the update installer")
        } catch UpdateTransport.Failure.digest {}
        let smaller = UpdatePackage(version: offer.version, size: offer.size - 1, sha256: offer.sha256,
                                    target: offer.target)
        do {
            _ = try await UpdateTransport.download(smaller, from: url, using: session, cacheDirectory: cache) { _ in }
            preconditionFailure("an oversized body must not reach the update installer")
        } catch UpdateTransport.Failure.size {}
    }

    private static func connectionBinding() throws {
        var prefs = Preferences()
        let receiver = sample("receiver", .keyboard, 45, connection: "2.4 GHz · USB")
        let cable = sample("cable", .keyboard, 82)
        let bluetooth = sample("ble-1", .keyboard, 23, connection: "Bluetooth")
        let secondCable = sample("same-model-other-unit", .keyboard, 60)
        let other = sample("headset", .headset, 22, connection: "Bluetooth")
        prefs.decorations[receiver.id] = Decoration(name: "Desk", category: nil, color: nil)
        prefs.decorations[cable.id] = Decoration(name: "Cable", category: .keyboard, color: 0x169976)

        precondition(prefs.grouped([receiver, cable, secondCable]).count == 3)
        precondition(!prefs.link(cable, secondCable) && !prefs.link(cable, other))
        let linked = prefs.link(receiver, cable)
        precondition(linked && !prefs.link(receiver, secondCable))
        let linkedBLE = prefs.link(receiver, bluetooth)
        precondition(linkedBLE)
        let both = prefs.grouped([receiver, cable, bluetooth])
        precondition(both.count == 1 && both[0].id == receiver.id && both[0].reading == 82)
        precondition(prefs.name(both[0]) == "Desk" && prefs.decorations[receiver.id]?.color == 0x169976)
        let onlyBLE = prefs.grouped([bluetooth])
        precondition(onlyBLE[0].id == receiver.id && onlyBLE[0].reading == 23)
        let wiredUnknown = sample(cable.id, .keyboard, nil)
        precondition(prefs.grouped([receiver, wiredUnknown, bluetooth])[0].reading == 45)

        var restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
        precondition(restored.linkedConnectionIDs(for: receiver.id) == [receiver.id, cable.id, bluetooth.id])
        precondition(!restored.unlink(cable.id, from: secondCable.id))
        let unlinked = restored.unlink(cable.id, from: receiver.id)
        precondition(unlinked && restored.grouped([receiver, cable, bluetooth]).count == 2)
        restored.forget(receiver)
        precondition(restored.linkedConnectionIDs(for: receiver.id) == [receiver.id])
        precondition(restored.remembered.keys.sorted() == [cable.id])
    }

    private static func discoveryPreferencesAndRedaction() throws {
        var prefs = Preferences()
        let oldEncoded = try JSONEncoder().encode(prefs)
        let oldReloaded = try JSONDecoder().decode(Preferences.self, from: oldEncoded)
        precondition(oldReloaded.recognitionMode == .normal && !oldReloaded.includeUnknownDevices)
        prefs.includeUnknownDevices = true
        precondition(!prefs.discoveryOptions.discoversUnknown)
        prefs.recognitionMode = .compatible
        let restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
        precondition(restored.discoveryOptions == .init(mode: .compatible, includeUnknown: true))

        for (options, expected) in [(DiscoveryOptions(), nil),
                                    (DiscoveryOptions(mode: .compatible), nil),
                                    (restored.discoveryOptions, DeviceCategory.keyboard)] {
            precondition(USBDiscoveryPolicy.compatibleCategory(name: "Keyboard", category: .keyboard,
                            hasExternalHID: true, options: options) == expected)
        }
        precondition(USBDiscoveryPolicy.compatibleCategory(name: "2.4G Dongle", category: .other,
                        hasExternalHID: true, options: .init(mode: .compatible)) == .receiver)
        precondition(USBDiscoveryPolicy.compatibleCategory(name: "Keyboard", category: .keyboard,
                        hasExternalHID: false, options: restored.discoveryOptions) == nil)
        var report = DiscoveryDiagnostics(options: restored.discoveryOptions)
        report.entries = [.init(transport: "Bluetooth HID", route: "system-battery", category: .mouse,
                               hasBattery: false),
                          .init(transport: "USB", hardwareID: "046D:C53F", route: "hidpp", category: .mouse,
                                hasBattery: true)]
        let text = report.text(revision: "abcdef")
        precondition(text.contains("recognition=compatible") && text.contains("passive-unknown=true"))
        precondition(text.contains("USB 046D:C53F hidpp mouse battery-reported"))
        precondition(text.contains("Bluetooth HID - system-battery mouse battery-unavailable"))
    }

    private static func sample(_ id: String, _ category: DeviceCategory, _ percent: Int?,
                               connection: String = "USB") -> DeviceSample {
        DeviceSample(id: id, name: id, category: category, connection: connection, percent: percent, detail: "", charging: false)
    }

    private static func encode(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    private static func release(_ manifest: String, _ signature: String) throws -> Data {
        let envelope = try JSONSerialization.data(withJSONObject: ["manifest": manifest, "signature": signature])
        return try JSONSerialization.data(withJSONObject: [
            "assets": [["name": "WirelessDeviceBatteryMonitor-macOS-v3.2.0.zip"]],
            "body": "<!-- gpui-update-manifest\n" + String(decoding: envelope, as: UTF8.self) + "\n-->"
        ])
    }
}


private final class UpdateFixtureURLProtocol: URLProtocol, @unchecked Sendable {
    static let payload = Data((0..<70_000).map { UInt8(truncatingIfNeeded: $0) })
    static let resumeOffset = 61_000

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "fixture.invalid"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        var data = Self.payload
        var status = 200
        var headers: [String: String] = [:]
        if url.path == "/resume" {
            let offset = Self.resumeOffset
            guard request.value(forHTTPHeaderField: "Range") == "bytes=\(offset)-" else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            data = Data(data.dropFirst(offset))
            status = 206
            headers["Content-Range"] = "bytes \(offset)-\(Self.payload.count - 1)/\(Self.payload.count)"
        }
        headers["Content-Length"] = String(data.count)
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                             headerFields: headers) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
