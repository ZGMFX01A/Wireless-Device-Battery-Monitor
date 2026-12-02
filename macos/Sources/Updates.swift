import CryptoKit
import Foundation

enum UpdateStatus: Equatable {
    case idle, checking, windows, noKey, invalid, current, available(String), failed, preparing
    case downloadFailed, ready(String), automaticPaused, installFailed, cancelled

    func text(language: Language) -> String {
        let key: String
        switch self {
        case .idle: key = "idle"
        case .checking: key = "checking"
        case .windows: key = "windows"
        case .noKey: key = "no_key"
        case .invalid: key = "invalid"
        case .current: key = "current"
        case .failed: key = "failed"
        case .preparing: key = "preparing"
        case .installFailed: key = "install_failed"
        case .automaticPaused: key = "automatic_paused"
        case .downloadFailed: return Labels.text("update.download_failed", language)
        case .cancelled: return Labels.text("update.cancelled", language)
        case let .available(version):
            return Labels.text("mac.update.available", language).replacingOccurrences(of: "{version}", with: version)
        case let .ready(version):
            return Labels.text("mac.update.ready", language).replacingOccurrences(of: "{version}", with: version)
        }
        return Labels.text("mac.update.\(key)", language)
    }
}

struct AutomaticUpdateRetry {
    static let period: TimeInterval = 6 * 60 * 60
    private var failures = 0

    mutating func next(failed: Bool) -> TimeInterval {
        guard failed else {
            failures = 0
            return Self.period
        }
        let delay = min(300 << failures, 3600)
        failures = min(failures + 1, 4)
        return TimeInterval(delay)
    }
}

struct UpdatePackage: Codable, Sendable {
    let version: String
    let size: UInt64
    let sha256: String
    let target: String
    var notes: String?
    var notesEn: String?

    enum CodingKeys: String, CodingKey { case version, size, sha256, target, notes, notesEn = "notes_en" }

    var releaseNotes: ReleaseNotes? {
        let chinese = String((notes ?? "").prefix(16_000))
        let english = String((notesEn ?? "").prefix(16_000))
        return chinese.isEmpty && english.isEmpty ? nil
            : ReleaseNotes(version: version, chinese: chinese, english: english)
    }
}

struct ReleaseNotes: Codable, Sendable {
    let version: String
    let chinese: String
    let english: String

    func text(language: Language) -> String {
        let chinesePreferred = language == .zh || (language == .auto && Locale.preferredLanguages.first?.hasPrefix("zh") == true)
        let primary = chinesePreferred ? chinese : english
        let fallback = chinesePreferred ? english : chinese
        return primary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallback : primary
    }
}

enum Updates {
    static let releases = URL(string: "https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor/releases")!
    private static let latest = URL(string: "https://api.github.com/repos/ZGMFX01A/Wireless-Device-Battery-Monitor/releases/latest")!

    private struct Release: Decodable {
        struct Asset: Decodable { let name: String }
        let body: String?
        let assets: [Asset]
    }

    private struct Envelope: Decodable { let manifest: String; let signature: String }
    typealias Offer = (status: UpdateStatus, package: UpdatePackage?, currentNotes: ReleaseNotes?)

    static func lookup(mirrors: [String] = UpdateTransport.defaultMirrors) async -> Offer {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
        let key = Bundle.main.object(forInfoDictionaryKey: "WDBMUpdatePublicKey") as? String
        var diagnostic = UpdateStatus.failed
        for route in UpdateTransport.routes(for: latest, mirrors: mirrors) {
            if Task.isCancelled { return (.cancelled, nil, nil) }
            guard let data = try? await UpdateTransport.metadata(from: route) else { continue }
            let offer = signedOffer(data, version: version, key: key)
            if route == latest {
                diagnostic = offer.status
                if offer.status != .invalid && offer.status != .failed { return offer }
            } else {
                // A third-party route only supplies authenticated release data.
                switch offer.status {
                case .available, .current: return offer
                default: break
                }
            }
        }
        if Task.isCancelled { return (.cancelled, nil, nil) }
        if diagnostic == .invalid { return (.invalid, nil, nil) }
        return (await checkPublicWindowsRelease(), nil, nil)
    }

    static func packageURL(_ package: UpdatePackage) -> URL {
        releases.appendingPathComponent("download").appendingPathComponent("v\(package.version)")
            .appendingPathComponent("WirelessDeviceBatteryMonitor-macOS-v\(package.version).zip")
    }

    // The GitHub API rate-limits anonymous clients. Its public asset listing can establish a
    // Windows-only release, but it never authorizes a macOS payload or substitutes for a signature.
    private static func checkPublicWindowsRelease() async -> UpdateStatus {
        var link = URLRequest(url: releases.appendingPathComponent("latest"), timeoutInterval: 10)
        link.httpMethod = "HEAD"
        guard let (_, response) = try? await URLSession.shared.data(for: link),
              let url = response.url, url.scheme == "https", url.host == releases.host,
              url.path == releases.path + "/tag/" + url.lastPathComponent,
              url.lastPathComponent.hasPrefix("v") else { return .failed }
        let version = String(url.lastPathComponent.dropFirst())
        guard stableVersion(version) != nil else { return .failed }
        let assets = releases.appendingPathComponent("expanded_assets").appendingPathComponent(url.lastPathComponent)
        let request = URLRequest(url: assets, timeoutInterval: 10)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, response.url == assets,
              data.count <= 1_048_576, let listing = String(data: data, encoding: .utf8) else { return .failed }
        return publicListing(listing, version: version)
    }

    static func publicListing(_ listing: String, version: String) -> UpdateStatus {
        guard listing.contains("/download/v\(version)/WirelessDeviceBatteryMonitor-v\(version).exe"),
              !listing.localizedCaseInsensitiveContains(".dmg"),
              !listing.localizedCaseInsensitiveContains(".pkg"),
              !listing.localizedCaseInsensitiveContains("WirelessDeviceBatteryMonitor-macOS") else { return .failed }
        return .windows
    }

    // Upstream release.yml builds EXE only. Recognize a future Mac package only after verifying its
    // signed envelope using an explicitly configured trusted key. Read-only, no binary installation.
    static func evaluate(_ data: Data, version: String, key: String?) -> UpdateStatus {
        signedOffer(data, version: version, key: key).status
    }

    static func signedOffer(_ data: Data, version: String, key: String?) -> Offer {
        guard data.count <= 1_048_576, let release = try? JSONDecoder().decode(Release.self, from: data) else {
            return (.failed, nil, nil)
        }
        let macAssets = release.assets.filter { $0.name.hasPrefix("WirelessDeviceBatteryMonitor-macOS-v") && $0.name.hasSuffix(".zip") }
        guard !macAssets.isEmpty else { return (.windows, nil, nil) }
        guard let key, let keyData = hex(key), keyData.count == 32,
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData) else { return (.noKey, nil, nil) }
        let body = release.body?.replacingOccurrences(of: "\r\n", with: "\n") ?? ""
        guard let start = body.range(of: "<!-- gpui-update-manifest\n"),
              let end = body[start.upperBound...].range(of: "\n-->"),
              let envelopeData = body[start.upperBound..<end.lowerBound].data(using: .utf8), envelopeData.count <= 65_536,
              let envelope = try? JSONDecoder().decode(Envelope.self, from: envelopeData),
              let signature = hex(envelope.signature), signature.count == 64,
              let manifestData = envelope.manifest.data(using: .utf8),
              publicKey.isValidSignature(signature, for: manifestData),
              let manifest = try? JSONDecoder().decode(UpdatePackage.self, from: manifestData),
              manifest.target == "universal-apple-darwin",
              (1...100_663_296).contains(manifest.size), hex(manifest.sha256)?.count == 32,
              let next = stableVersion(manifest.version), let current = stableVersion(version),
              macAssets.contains(where: { $0.name == "WirelessDeviceBatteryMonitor-macOS-v\(manifest.version).zip" }) else {
            return (.invalid, nil, nil)
        }
        if current.lexicographicallyPrecedes(next) { return (.available(manifest.version), manifest, nil) }
        return (.current, nil, current == next ? manifest.releaseNotes : nil)
    }

    private static func stableVersion(_ version: String) -> [UInt64]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        let values = parts.compactMap { UInt64($0) }
        guard values.count == 3, values.map(String.init).joined(separator: ".") == version else { return nil }
        return values
    }

    private static func hex(_ value: String) -> Data? {
        let input = Array(value.utf8)
        guard input.count.isMultiple(of: 2) else { return nil }
        var result = Data()
        for i in stride(from: 0, to: input.count, by: 2) {
            guard let high = nibble(input[i]), let low = nibble(input[i + 1]) else { return nil }
            result.append(high * 16 + low)
        }
        return result
    }

    private static func nibble(_ value: UInt8) -> UInt8? {
        switch value {
        case 48...57: value - 48
        case 65...70: value - 55
        case 97...102: value - 87
        default: nil
        }
    }
}
