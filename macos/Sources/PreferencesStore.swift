import Foundation

struct PreferencesStore {
    private static let key = "preferences"

    private let defaults: UserDefaults
    private let domain: String?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        domain = nil
    }

    init(fixture id: UUID) {
        // The CLI accepts a UUID, never a caller-chosen domain or path.
        domain = "local.wdbm.qa." + id.uuidString.lowercased()
        defaults = .standard
    }

    func read() throws -> Preferences? {
        let data: Data?
        if let domain {
            data = defaults.persistentDomain(forName: domain)?[Self.key] as? Data
        } else {
            data = defaults.data(forKey: Self.key)
        }
        return try data.map { try JSONDecoder().decode(Preferences.self, from: $0) }
    }

    func write(_ preferences: Preferences) throws {
        let data = try JSONEncoder().encode(preferences)
        if let domain {
            defaults.setPersistentDomain([Self.key: data], forName: domain)
        } else {
            defaults.set(data, forKey: Self.key)
        }
    }

    func cleanFixture() {
        if let domain { defaults.removePersistentDomain(forName: domain) }
    }
}

enum PreferencesFixture {
    enum Failure: Error { case unreadable, mismatch }

    static func run(_ action: PreferenceFixtureAction, id: UUID) throws -> Data? {
        let store = PreferencesStore(fixture: id)
        switch action {
        case .clean:
            store.cleanFixture()
            return nil
        case .write:
            try store.write(sample())
            return nil
        case .read:
            guard let restored = try store.read() else { throw Failure.unreadable }
            let report = Report(restored)
            guard report == Report(sample()) else { throw Failure.mismatch }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            return try encoder.encode(report)
        }
    }

    private static func sample() -> Preferences {
        var preferences = Preferences()
        preferences.theme = .dark
        preferences.language = .ru
        preferences.glass = 73
        preferences.priority = .keyboard
        preferences.style = .circle
        preferences.layout = .inline
        preferences.backdrop = true
        preferences.interval = 15
        preferences.low = 30
        preferences.autoUpdates = true
        preferences.updateMirrorsOverride = []
        preferences.recognitionMode = .compatible
        preferences.includeUnknownDevices = true
        preferences.activeProbeEnabled = true
        preferences.settingsWindowSize = SettingsWindowSize(width: 630, height: 750)
        preferences.showReleaseNotes = false
        preferences.seenReleaseVersion = "3.4.0"
        preferences.recordStarPrompt(at: 1_796_000_000)

        let receiver = DeviceSample(id: "fixture-keyboard", name: "Fixture Keyboard", category: .keyboard,
                                    connection: "2.4 GHz", percent: 76, detail: "protocol.reported", charging: false,
                                    probeRoute: .aulaHFDStatus32)
        preferences.bindKeyboard(receiver)
        preferences.rememberObservation(receiver)
        preferences.decorations[receiver.id] = Decoration(name: "Fixture Alias", category: .keyboard, color: 0x169976)
        preferences.togglePin(receiver.id)
        return preferences
    }

    private struct Report: Codable, Equatable {
        let theme: Theme
        let language: Language
        let glass: Double
        let priority: Priority
        let style: TrayStyle
        let layout: TrayLayout
        let backdrop: Bool
        let interval: Int
        let low: Int
        let autoUpdates: Bool
        let updateMirrors: [String]?
        let recognition: RecognitionMode
        let passiveUnknown: Bool
        let activeProbe: Bool
        let settingsSize: SettingsWindowSize
        let showReleaseNotes: Bool
        let seenReleaseVersion: String?
        let lastStarPromptAt: UInt64
        let keyboardBinding: DeviceSample?
        let alias: String?
        let color: UInt32?
        let pinned: Bool?

        init(_ preferences: Preferences) {
            theme = preferences.theme
            language = preferences.language
            glass = preferences.glass
            priority = preferences.priority
            style = preferences.style
            layout = preferences.layout
            backdrop = preferences.backdrop
            interval = preferences.interval
            low = preferences.low
            autoUpdates = preferences.autoUpdates
            updateMirrors = preferences.updateMirrorsOverride
            recognition = preferences.recognitionMode
            passiveUnknown = preferences.discoveryOptions.discoversUnknown
            activeProbe = preferences.discoveryOptions.canProbe
            settingsSize = preferences.settingsWindowSize
            showReleaseNotes = preferences.showReleaseNotes
            seenReleaseVersion = preferences.seenReleaseVersion
            lastStarPromptAt = preferences.lastStarPromptAt
            keyboardBinding = preferences.keyboardBinding
            alias = keyboardBinding.map { preferences.name($0) }
            color = keyboardBinding.flatMap { preferences.decorations[$0.id]?.color }
            pinned = keyboardBinding.map { preferences.isPinned($0.id) }
        }
    }
}
