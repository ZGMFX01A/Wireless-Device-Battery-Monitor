import AppKit
import GameController
import ServiceManagement
import SwiftUI
import UserNotifications

@MainActor
final class Monitor: ObservableObject {
    enum NotificationAccess { case unknown, canRequest, denied, allowed }
    enum OpeningPrompt: String, Identifiable {
        case whatsNew, support
        var id: String { rawValue }
    }

    @Published private(set) var devices: [DeviceSample] = []
    @Published private(set) var scanning = false
    @Published private(set) var deviceReadFeedback: DeviceReadFeedback?
    @Published private(set) var updateStatus = UpdateStatus.idle
    @Published private(set) var updatePackage: UpdatePackage?
    @Published private(set) var downloadProgress: Double?
    @Published private(set) var notificationAccess = NotificationAccess.unknown
    @Published private(set) var launchAtLogin = false
    @Published private(set) var loginMessage: String?
    @Published private(set) var bluetoothCandidates: [DeviceSample] = []
    @Published private(set) var releaseNotes: ReleaseNotes?
    @Published private(set) var discoveryDiagnostics: DiscoveryDiagnostics?
    @Published var showsRecognitionHint = false
    @Published var panelPrompt: OpeningPrompt?
    @Published var settingsPrompt: OpeningPrompt?
    @Published var preferences: Preferences {
        didSet {
            try? preferencesStore?.write(preferences)
            if isDemonstration {
                redraw?()
                return
            }
            if oldValue.interval != preferences.interval { startTimer() }
            if oldValue.autoUpdates != preferences.autoUpdates { scheduleUpdates() }
            if oldValue.recognitionMode != preferences.recognitionMode {
                recognitionHint = RecognitionHint()
                keyboardChoicePending = false
                showsRecognitionHint = false
            }
            if oldValue.discoveryOptions != preferences.discoveryOptions {
                discoveryGeneration = UUID()
                if oldValue.discoveryOptions.canProbe != preferences.discoveryOptions.canProbe {
                    probePermission.setAllowed(preferences.discoveryOptions.canProbe)
                    hidDevices.removeAll { $0.probeRoute != nil }
                    knownTargets.usb = knownTargets.usb.filter { CompatibilityProbeRoute(rawValue: $0.value.route) == nil }
                    batteryHistory.discardCompatibilityProbes()
                    discoveryDiagnostics = nil
                }
                publishDevices()
                refresh()
            }
            redraw?()
        }
    }

    var redraw: (() -> Void)?
    let isDemonstration: Bool
    private let defaults: UserDefaults?
    private let preferencesStore: PreferencesStore?
    private lazy var notificationCenter = UNUserNotificationCenter.current()
    private let bluetooth = BluetoothBattery()
    private let controllerSystem = ControllerSystemBattery()
    private let presence = DevicePresence()
    private let probePermission = ProbePermission()
    private let queue = DispatchQueue(label: "local.wdbm.devices", qos: .utility)
    private var timer: Timer?
    private var updateTimer: Timer?
    private var updateTask: Task<Void, Never>?
    private var updateIsAutomatic = false
    private var automaticRetry = AutomaticUpdateRetry()
    private var stagedUpdate: UpdateInstaller.Transaction?
    private var wakeObserver: NSObjectProtocol?
    private var controllerObservers: [NSObjectProtocol] = []
    private var alertLevels: [String: Int] = [:]
    private var pendingAlerts = Set<String>()
    private var sessionAlertLevels: [String: Int] = [:]
    private var hidDevices: [DeviceSample] = []
    private var systemControllers: [DeviceSample] = []
    private var independentControllerIDs = Set<String>()
    private var sessionHidden = Set<String>()
    private var batteryHistory = BatteryHistory()
    private var deviceReads = DeviceReadQueue()
    private var activeRead: ActiveRead?
    private var knownTargets = DeviceDiscovery.Targets()
    private var discoveryGeneration = UUID()
    private var feedbackExpiration: DispatchWorkItem?
    private var recognitionHint = RecognitionHint()
    private var keyboardChoiceOpen = false
    private var keyboardChoicePending = false
    private var presentedPanelVersion: String?
    private var presentedSettingsVersion: String?

    private struct ActiveRead {
        let id = UUID()
        let operation: DeviceReadOperation
        let generation: UUID
        let startedAt = Date()
        let baseline: Set<String>
        let targets: DeviceDiscovery.Targets?
        let controllers: Set<String>?
        let rememberedBLE: Set<String>
        var native: DeviceDiscovery.Result?
        var ble: DeviceReadTally?
    }

    init(demonstration: Bool = false) {
        isDemonstration = demonstration
        let defaults = demonstration ? nil : UserDefaults.standard
        let store = defaults.map { PreferencesStore(defaults: $0) }
        self.defaults = defaults
        preferencesStore = store
        preferences = demonstration ? LaunchDemo.preferences() : (try? store?.read()) ?? Preferences()
        if let defaults {
            alertLevels = defaults.dictionary(forKey: "last-alert-levels") as? [String: Int] ?? [:]
            let notes = defaults.data(forKey: "installed-release-notes").flatMap {
                try? JSONDecoder().decode(ReleaseNotes.self, from: $0)
            }
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            releaseNotes = notes?.version == version ? notes : nil
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
        probePermission.setAllowed(preferences.discoveryOptions.canProbe && !demonstration)
    }

    func t(_ key: String) -> String { Labels.text(key, preferences.language) }

    var offlineDevices: [DeviceSample] {
        preferences.offlineRows(from: visiblePhysicalDevices, liveIDs: Set(devices.map(\.id)))
    }

    var canClearPins: Bool { (devices + offlineDevices).contains { isPinned($0) } }
    var canRestorePins: Bool { !preferences.hidden.isEmpty || !sessionHidden.isEmpty }
    var menuDevices: [DeviceSample] { preferences.displayed(devices.filter { !sessionHidden.contains($0.id) }) }

    func hasTemporaryIdentity(_ device: DeviceSample) -> Bool {
        ControllerSystemBattery.isSessionIdentity(device.id) || BASRows.isTemporary(device.id)
    }

    func isPinned(_ device: DeviceSample) -> Bool {
        hasTemporaryIdentity(device) ? !sessionHidden.contains(device.id) : preferences.isPinned(device.id)
    }

    func togglePin(_ device: DeviceSample) {
        if hasTemporaryIdentity(device) {
            if sessionHidden.remove(device.id) == nil { sessionHidden.insert(device.id) }
            objectWillChange.send()
            redraw?()
        } else {
            preferences.togglePin(device.id)
        }
    }

    func clearPins() {
        let physical = physicalDevices
        sessionHidden.formUnion((physical + systemControllers).filter(hasTemporaryIdentity).map(\.id))
        preferences.clearPins(for: physical.filter { !hasTemporaryIdentity($0) })
    }

    func restorePins() {
        sessionHidden.removeAll()
        preferences.restorePins()
    }

    func start() {
        if isDemonstration {
            hidDevices = LaunchDemo.devices
            publishDevices()
            return
        }
        bluetooth.didUpdate = { [weak self] in self?.publishDevices() }
        startTimer()
        scheduleUpdates()
        presence.start { [weak self] in
            Task { @MainActor in self?.devicePresenceChanged() }
        }
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            controllerObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in Task { @MainActor in self?.devicePresenceChanged() }
            })
        }
        refresh()
        refreshSystemSettings()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshSystemSettings()
                self?.devicePresenceChanged()
            }
        }
    }

    private func startTimer() {
        timer?.invalidate()
        let seconds = Preferences.intervals.contains(preferences.interval) ? preferences.interval : 30
        timer = Timer.scheduledTimer(withTimeInterval: Double(seconds), repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer?.tolerance = 1
    }

    private func devicePresenceChanged() {
        refresh()
    }

    private func refresh() { requestRead(.automatic) }
    func refreshKnownDevices() { requestRead(.refresh) }
    func scanDevices() { requestRead(.scan) }

    func scanForKeyboards() {
        keyboardChoiceOpen = true
        keyboardChoicePending = false
        requestRead(.keyboard)
    }

    private func requestRead(_ operation: DeviceReadOperation) {
        if isDemonstration {
            publishDevices()
            if operation == .refresh { showFeedback(devices.isEmpty ? .noTargets : .refreshed) }
            if operation == .scan { showFeedback(.scanned) }
            return
        }
        deviceReads.enqueue(operation)
        startNextRead()
    }

    private func startNextRead() {
        guard let operation = deviceReads.start() else { return }
        let targets = operation.isDiscovery ? nil : knownTargets
        let controllerIDs = operation.isDiscovery ? nil : Set(devices.map(\.id).filter(ControllerSystemBattery.isSessionIdentity))
        let bleIDs = rememberedBLE
        if let targets, targets.rowIDs.isEmpty, controllerIDs?.isEmpty == true, bleIDs.isEmpty {
            showFeedback(.noTargets)
            deviceReads.finish(operation)
            startNextRead()
            return
        }
        let job = ActiveRead(operation: operation, generation: discoveryGeneration,
                             baseline: Set(devices.map(\.id)), targets: targets, controllers: controllerIDs,
                             rememberedBLE: bleIDs, ble: operation.isDiscovery ? DeviceReadTally() : nil)
        activeRead = job
        let options = preferences.discoveryOptions
        let mayProbe = probePermission.makeCheck()
        scanning = true
        if deviceReadFeedback.map(\.isInProgress) ?? true {
            if operation == .refresh { showFeedback(.refreshing) }
            if operation == .scan || operation == .keyboard { showFeedback(.scanning) }
        }
        redraw?()
        if operation.isDiscovery {
            bluetooth.refresh(remembered: bleIDs, enumerate: operation == .scan)
        } else {
            bluetooth.refreshKnown(bleIDs) { [weak self] tally in
                DispatchQueue.main.async {
                    guard let self, self.activeRead?.id == job.id else { return }
                    self.activeRead?.ble = tally
                    self.finishReadIfReady()
                }
            }
        }
        queue.async { [weak self] in
            let result = DeviceDiscovery.inspect(options: options, known: targets, mayProbe: mayProbe)
            DispatchQueue.main.async {
                guard let self, self.activeRead?.id == job.id else { return }
                self.activeRead?.native = result
                self.finishReadIfReady()
            }
        }
    }

    private func finishReadIfReady() {
        guard let job = activeRead, let result = job.native, let ble = job.ble else { return }
        activeRead = nil
        scanning = false
        defer {
            deviceReads.finish(job.operation)
            startNextRead()
            redraw?()
        }
        guard job.generation == discoveryGeneration else {
            if job.operation.isManual { showFeedback(.settingsChanged) }
            return
        }
        let knownIDs = job.targets?.rowIDs
        let retained = knownIDs.map { ids in hidDevices.filter { !ids.contains($0.id) } } ?? []
        hidDevices = batteryHistory.reconcile(retained + result.devices, at: Date(), manual: job.operation.isManual)
        if let knownIDs {
            independentControllerIDs.subtract(knownIDs)
            independentControllerIDs.formUnion(result.controllerIndependentIDs)
        } else {
            independentControllerIDs = result.controllerIndependentIDs
            knownTargets = result.targets
            discoveryDiagnostics = result.diagnostics
        }
        systemControllers = controllerSystem.independentSamples(existingNativeRows: visiblePhysicalDevices,
            provenIndependentIDs: independentControllerIDs, known: job.controllers)
        publishDevices()

        switch job.operation {
        case .automatic: break
        case .refresh:
            if !job.rememberedBLE.isEmpty, job.rememberedBLE != rememberedBLE {
                showFeedback(.settingsChanged)
                return
            }
            var tally = !job.rememberedBLE.isEmpty && !bluetooth.authorized
                ? DeviceReadTally(failed: job.rememberedBLE.count) : ble
            tally.record(result.devices, expected: knownIDs ?? [], startedAt: job.startedAt)
            tally.record(systemControllers, expected: job.controllers ?? [], startedAt: job.startedAt)
            showFeedback(tally.feedback)
        case .scan, .keyboard:
            showFeedback(result.scanFailed ? .scanFailed : .scanned)
            if !result.scanFailed { evaluateScanHint(for: job) }
        }
    }

    private func showFeedback(_ feedback: DeviceReadFeedback) {
        feedbackExpiration?.cancel()
        deviceReadFeedback = feedback
        if !feedback.isInProgress {
            let expiration = DispatchWorkItem { [weak self] in
                self?.deviceReadFeedback = nil
                self?.redraw?()
            }
            feedbackExpiration = expiration
            DispatchQueue.main.asyncAfter(deadline: .now() + 7, execute: expiration)
        }
        redraw?()
    }

    private func evaluateScanHint(for job: ActiveRead) {
        switch job.operation {
        case .scan:
            recordRecognitionAttempt(found: devices.contains { !job.baseline.contains($0.id) })
        case .keyboard where keyboardChoiceOpen:
            keyboardChoicePending = devices.contains {
                $0.category == .keyboard && $0.id != preferences.keyboardBinding?.id
            }
            if !keyboardChoicePending { recordRecognitionAttempt(found: false) }
        default: break
        }
    }

    func finishKeyboardChoice(added: Bool) {
        keyboardChoiceOpen = false
        let recordMiss = keyboardChoicePending
        keyboardChoicePending = false
        if added || recordMiss { recordRecognitionAttempt(found: added) }
    }

    private func recordRecognitionAttempt(found: Bool) {
        guard preferences.recognitionMode == .normal, !showsRecognitionHint else { return }
        showsRecognitionHint = recognitionHint.completed(found: found, at: ProcessInfo.processInfo.systemUptime)
    }

    func respondToRecognitionHint(accept: Bool) {
        showsRecognitionHint = false
        if accept { preferences.recognitionMode = .compatible }
        else { recognitionHint.dismiss() }
    }

    @discardableResult
    func copyDiscoveryDiagnostics() -> Bool {
        guard var diagnostics = discoveryDiagnostics, diagnostics.options == preferences.discoveryOptions
        else { return false }
        diagnostics.entries.append(contentsOf: bluetooth.devices.map {
            .init(transport: "Bluetooth LE", route: "standard-battery-service", category: $0.category,
                  hasBattery: $0.reading != nil, outcome: .init(sample: $0))
        })
        controllerSystem.addDiagnostics(&diagnostics, rows: systemControllers)
        let revision = Bundle.main.object(forInfoDictionaryKey: "WDBMSourceRevision") as? String ?? "unknown"
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(diagnostics.text(revision: revision), forType: .string)
    }

    var mayRequestBluetooth: Bool { !isDemonstration && !bluetooth.authorized }

    private var rememberedBLE: Set<String> {
        Set(preferences.remembered.keys.filter { $0.hasPrefix("ble-") && !BASRows.isComponent($0) })
    }

    func browseBluetooth(allowPrompt: Bool = false) {
        guard !isDemonstration else { return }
        bluetooth.refresh(remembered: rememberedBLE, allowPrompt: allowPrompt, enumerate: true)
    }

    func track(_ device: DeviceSample, asKeyboard: Bool = false) {
        guard !hasTemporaryIdentity(device), device.bluetoothBatteryComponent == nil else { return }
        var changed = preferences
        if asKeyboard { changed.bindKeyboard(device) }
        else { changed.remember(device) }
        changed.rememberObservation(device)
        preferences = changed
        if device.id.hasPrefix("ble-") { browseBluetooth() }
    }

    func forget(_ device: DeviceSample) {
        let hasBluetooth = preferences.linkedConnectionIDs(for: device.id).contains { $0.hasPrefix("ble-") }
        preferences.forget(device)
        if hasBluetooth { browseBluetooth() }
        publishDevices()
    }

    private var physicalDevices: [DeviceSample] { hidDevices + bluetooth.devices }
    private var visiblePhysicalDevices: [DeviceSample] { physicalDevices.compactMap(preferences.visibleSample) }

    func linkCandidates(for device: DeviceSample) -> [DeviceSample] {
        let anchor = connection(device.id) ?? device
        return physicalDevices.filter { $0.bluetoothBatteryComponent == nil && preferences.canLink(anchor, $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func linkedAlternates(for device: DeviceSample) -> [DeviceSample] {
        let primary = preferences.logicalID(device.id)
        return preferences.linkedConnectionIDs(for: primary).sorted()
            .filter { $0 != primary }.compactMap(connection)
    }

    private func connection(_ id: String) -> DeviceSample? {
        physicalDevices.first { $0.id == id } ?? preferences.remembered[id]
    }

    func linkConnection(_ alternate: DeviceSample, to primary: DeviceSample) {
        guard let live = linkCandidates(for: primary).first(where: { $0.id == alternate.id }) else { return }
        var changed = preferences
        let endpoint = connection(primary.id) ?? primary
        guard changed.link(endpoint, live) else { return }
        LowBatteryPolicy.mergeAlerts(&alertLevels, from: live.id, to: changed.logicalID(endpoint.id))
        defaults?.set(alertLevels, forKey: "last-alert-levels")
        preferences = changed
        browseBluetooth()
        publishDevices()
    }

    func unlinkConnection(_ alternate: DeviceSample, from primary: DeviceSample) {
        var changed = preferences
        guard changed.unlink(alternate.id, from: primary.id) else { return }
        preferences = changed
        publishDevices()
    }

    private func publishDevices() {
        if !isDemonstration { bluetoothCandidates = bluetooth.candidates }
        let native = visiblePhysicalDevices
        let independent = ControllerSystemBattery.canPublish(existingNativeRows: native,
            provenIndependentIDs: independentControllerIDs) ? systemControllers : []
        let current = Set((native + independent).filter(hasTemporaryIdentity).map(\.id))
        sessionHidden.formIntersection(current)
        sessionAlertLevels = sessionAlertLevels.filter { current.contains($0.key) }
        devices = preferences.grouped(native + independent).filter { !$0.isUnlinked }
        var refreshed = preferences
        for device in native {
            refreshed.rememberObservation(device)
        }
        if refreshed.remembered != preferences.remembered { preferences = refreshed }
        redraw?()
        checkAlerts()
    }

    func updateLoginItem(_ enabled: Bool) {
        guard !isDemonstration else { return }
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            readLoginItemStatus()
        } catch {
            readLoginItemStatus()
            loginMessage = "toast.autostart_status_failed"
        }
    }

    private func readLoginItemStatus() {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled || status == .requiresApproval
        loginMessage = status == .requiresApproval ? "mac.approval" : nil
    }

    func openLoginSettings() {
        if !isDemonstration { SMAppService.openSystemSettingsLoginItems() }
    }

    func openNotificationSettings() {
        guard !isDemonstration else { return }
        let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!
        if !NSWorkspace.shared.open(url),
           let application = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") {
            NSWorkspace.shared.open(application)
        }
    }

    func authorizeNotifications() {
        guard notificationAccess == .canRequest else { return }
        notificationCenter.requestAuthorization(options: [.alert, .sound]) { [weak self] _, _ in
            Task { @MainActor in self?.refreshSystemSettings() }
        }
    }

    func refreshSystemSettings() {
        guard !isDemonstration else { return }
        readLoginItemStatus()
        notificationCenter.getNotificationSettings { [weak self] settings in
            let access: NotificationAccess
            switch settings.authorizationStatus {
            case .authorized, .provisional: access = .allowed
            case .notDetermined: access = .canRequest
            default: access = .denied
            }
            Task { @MainActor in
                self?.notificationAccess = access
                if access == .allowed { self?.checkAlerts() }
            }
        }
    }

    private func checkAlerts() {
        guard notificationAccess == .allowed else { return }
        var changed = false
        for device in devices {
            guard let percent = device.reading, !device.charging else { continue }
            let temporary = hasTemporaryIdentity(device)
            let old = temporary ? sessionAlertLevels[device.id] : alertLevels[device.id]
            let result = LowBatteryPolicy.next(previous: old, percent: percent, threshold: preferences.low)
            guard result.notify else {
                if temporary {
                    sessionAlertLevels[device.id] = result.level
                } else if old != result.level {
                    alertLevels[device.id] = result.level
                    changed = true
                }
                continue
            }
            guard !pendingAlerts.contains(where: { preferences.logicalID($0) == device.id }) else { continue }
            pendingAlerts.insert(device.id)
            let content = UNMutableNotificationContent()
            content.title = t("settings.low_battery.title")
            content.body = "\(preferences.localizedName(device)) · \(device.percentageLabel ?? "\(percent)%")"
            content.sound = .default
            notificationCenter.add(UNNotificationRequest(identifier: device.id, content: content, trigger: nil)) { [weak self] error in
                Task { @MainActor in
                    guard let self else { return }
                    self.pendingAlerts.remove(device.id)
                    let id = self.preferences.logicalID(device.id)
                    guard error == nil, self.notificationAccess == .allowed, self.preferences.low >= percent,
                          self.devices.contains(where: { $0.id == id && !$0.charging && ($0.reading ?? 101) <= self.preferences.low })
                    else { return }
                    if temporary {
                        self.sessionAlertLevels[id] = result.level
                    } else {
                        if let level = result.level {
                            self.alertLevels[id] = min(self.alertLevels[id] ?? level, level)
                        }
                        self.defaults?.set(self.alertLevels, forKey: "last-alert-levels")
                    }
                }
            }
        }
        if changed { defaults?.set(alertLevels, forKey: "last-alert-levels") }
    }

    private func scheduleUpdates() {
        updateTimer?.invalidate()
        if preferences.autoUpdates {
            beginAutomaticCheck()
        } else if updateIsAutomatic {
            cancelUpdate()
        }
    }

    private func beginAutomaticCheck() {
        guard preferences.autoUpdates else { return }
        guard updateTask == nil, stagedUpdate == nil, updatePackage == nil || updateTeam == nil else {
            scheduleAutomaticCheck(failed: false)
            return
        }
        beginUpdateCheck(automatic: true)
    }

    private func scheduleAutomaticCheck(failed: Bool) {
        updateTimer?.invalidate()
        guard preferences.autoUpdates else { return }
        let interval = automaticRetry.next(failed: failed)
        updateTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.beginAutomaticCheck() }
        }
    }

    var updateMirrors: [String] { preferences.updateMirrorsOverride ?? UpdateTransport.defaultMirrors }

    func setUpdateMirrors(_ value: String) -> Bool {
        guard let prefixes = UpdateTransport.mirrorPrefixes(value.components(separatedBy: .newlines))
        else { return false }
        preferences.updateMirrorsOverride = prefixes
        return true
    }

    func checkUpdates() { beginUpdateCheck(automatic: false) }

    private func beginUpdateCheck(automatic: Bool) {
        guard !isDemonstration, updateTask == nil else { return }
        discardStagedUpdate()
        updateTimer?.invalidate()
        updatePackage = nil
        updateIsAutomatic = automatic
        let mirrors = updateMirrors
        updateStatus = .checking
        updateTask = Task {
            let result = await Updates.lookup(mirrors: mirrors)
            guard !Task.isCancelled else { return }
            updateTask = nil
            updateStatus = result.status
            if let notes = result.currentNotes, releaseNotes?.version != notes.version { recordReleaseNotes(notes) }
            if automatic, let package = result.package, updateTeam != nil {
                if defaults?.string(forKey: "last-update-attempt") == package.sha256.lowercased() {
                    updateStatus = .automaticPaused
                } else {
                    updatePackage = package
                    downloadUpdate()
                    return
                }
            } else {
                updatePackage = result.package
            }
            updateIsAutomatic = false
            scheduleAutomaticCheck(failed: automatic && [.failed, .invalid].contains(result.status))
        }
    }

    var canCancelUpdate: Bool { updateTask != nil || stagedUpdate != nil }

    func cancelUpdate() {
        updateTask?.cancel()
        updateTask = nil
        updateIsAutomatic = false
        discardStagedUpdate()
        updatePackage = nil
        downloadProgress = nil
        updateStatus = .cancelled
        scheduleAutomaticCheck(failed: false)
    }

    private func recordDownload(_ fraction: Double) {
        if !Task.isCancelled { downloadProgress = fraction }
    }

    private var updateTeam: String? { Bundle.main.object(forInfoDictionaryKey: "WDBMUpdateSigningTeam") as? String }
    var canDownloadUpdate: Bool { updatePackage != nil && updateTeam != nil && updateTask == nil && stagedUpdate == nil }
    var canInstallUpdate: Bool { stagedUpdate != nil && updateTask == nil }

    func reportInstallFailure() {
        if updateIsAutomatic { cancelUpdate() }
        updateStatus = .installFailed
        scheduleAutomaticCheck(failed: false)
    }

    func recordReleaseNotes(_ notes: ReleaseNotes) {
        guard !isDemonstration else { return }
        releaseNotes = notes
        if let data = try? JSONEncoder().encode(notes) { defaults?.set(data, forKey: "installed-release-notes") }
    }

    func prepareOpeningPrompt(settings: Bool) {
        guard !isDemonstration else { return }
        if preferences.hasUnseenReleaseNotes(releaseNotes?.version) {
            if settings { settingsPrompt = .whatsNew } else { panelPrompt = .whatsNew }
        } else if !settings {
            let now = UInt64(max(0, Date().timeIntervalSince1970))
            if preferences.canShowStarPrompt(at: now) {
                panelPrompt = .support
            }
        }
    }

    func showInstalledNotes() {
        if releaseNotes != nil { settingsPrompt = .whatsNew }
    }

    func openingPromptDidAppear(_ prompt: OpeningPrompt, settings: Bool) {
        switch prompt {
        case .support:
            preferences.recordStarPrompt(at: UInt64(max(0, Date().timeIntervalSince1970)))
        case .whatsNew:
            if settings { presentedSettingsVersion = releaseNotes?.version }
            else { presentedPanelVersion = releaseNotes?.version }
        }
    }

    func finishReleaseNotesPrompt(settings: Bool) {
        let version = settings ? presentedSettingsVersion : presentedPanelVersion
        if settings { presentedSettingsVersion = nil } else { presentedPanelVersion = nil }
        if let version { preferences.seenReleaseVersion = version }
    }

    func downloadUpdate() {
        guard canDownloadUpdate, let package = updatePackage, let team = updateTeam else { return }
        let bundle = Bundle.main.bundleURL
        let mirrors = updateMirrors
        updateStatus = .preparing
        downloadProgress = 0
        updateTask = Task {
            do {
                let archive = try await UpdateInstaller.download(package, mirrors: mirrors) { [weak self] fraction in
                    await self?.recordDownload(fraction)
                }
                defer { try? FileManager.default.removeItem(at: archive) }
                try Task.checkCancellation()
                let plan = try await Task.detached(priority: .utility) {
                    try UpdateInstaller.prepare(archive, package: package, installed: bundle, policy: .release(team: team))
                }.value
                if Task.isCancelled {
                    try? FileManager.default.removeItem(at: plan.directory)
                    return
                }
                updateTask = nil
                downloadProgress = nil
                stagedUpdate = plan
                updateStatus = .ready(package.version)
                if updateIsAutomatic && preferences.autoUpdates { installUpdate() }
            } catch {
                guard !Task.isCancelled else { return }
                let automatic = updateIsAutomatic
                updateTask = nil
                updateIsAutomatic = false
                downloadProgress = nil
                updateStatus = .downloadFailed
                if automatic {
                    updatePackage = nil
                    scheduleAutomaticCheck(failed: true)
                }
            }
        }
    }

    func installUpdate() {
        guard canInstallUpdate, let plan = stagedUpdate, let package = updatePackage,
              let executable = Bundle.main.executableURL else { return }
        do {
            try UpdateInstaller.startHelper(plan, executable: executable, pid: ProcessInfo.processInfo.processIdentifier)
            defaults?.set(package.sha256.lowercased(), forKey: "last-update-attempt")
            stagedUpdate = nil
            NSApp.terminate(nil)
        } catch {
            let automatic = updateIsAutomatic
            discardStagedUpdate()
            updateIsAutomatic = false
            updateStatus = .installFailed
            if automatic {
                updatePackage = nil
                scheduleAutomaticCheck(failed: true)
            }
        }
    }

    func discardStagedUpdate() {
        guard let plan = stagedUpdate else { return }
        stagedUpdate = nil
        try? FileManager.default.removeItem(at: plan.directory)
    }
}
