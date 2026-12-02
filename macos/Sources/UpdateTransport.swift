import CryptoKit
import Darwin
import Foundation

enum UpdateTransport {
    static let defaultMirrors = ["https://gh-proxy.org/"]
    static let metadataLimit = 1_048_576
    static let downloadLimit = 100_663_296

    static func mirrorPrefixes(_ source: [String]) -> [String]? {
        var prefixes: [String] = []
        for line in source {
            let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty { continue }
            guard var parts = URLComponents(string: value), parts.scheme?.lowercased() == "https",
                  let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
                  parts.query == nil, parts.fragment == nil else { return nil }
            parts.scheme = "https"
            if !parts.path.hasSuffix("/") { parts.path += "/" }
            guard let route = parts.url?.absoluteString else { return nil }
            if !prefixes.contains(route) { prefixes.append(route) }
            guard prefixes.count <= 3 else { return nil }
        }
        return prefixes
    }

    static func routes(for original: URL, mirrors: [String]) -> [URL] {
        guard original.scheme == "https" else { return [] }
        let prefixes = mirrorPrefixes(mirrors) ?? []
        return [original] + prefixes.compactMap { URL(string: $0 + original.absoluteString) }
    }

    private final class HTTPSDelegate: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(request.url?.scheme == "https" ? request : nil)
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 15 * 60
        return URLSession(configuration: config, delegate: HTTPSDelegate(), delegateQueue: nil)
    }()

    enum Failure: Error { case untrustedResponse, size, digest, cacheBusy }

    static func metadata(from url: URL, using transport: URLSession? = nil) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 6)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        let (bytes, response) = try await (transport ?? session).bytes(for: request)
        defer { bytes.task.cancel() }
        try validate(response, limit: metadataLimit)
        var data = Data()
        for try await byte in bytes {
            guard data.count < metadataLimit else { throw Failure.size }
            data.append(byte)
        }
        return data
    }

    static func download(_ package: UpdatePackage, from url: URL, using transport: URLSession? = nil,
                         cacheDirectory: URL? = nil,
                         progress: @Sendable (Double) async -> Void) async throws -> URL {
        guard (1...UInt64(downloadLimit)).contains(package.size) else { throw Failure.size }
        let expected = package.sha256.lowercased()
        guard expected.utf8.count == 64,
              expected.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { throw Failure.digest }

        let manager = FileManager.default
        let directory = try cacheDirectory ?? manager.url(for: .cachesDirectory, in: .userDomainMask,
                                                            appropriateFor: nil, create: true)
            .appendingPathComponent("local.wdbm.macos/Updates", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        let partial = directory.appendingPathComponent(expected + ".partial")
        let fd = Darwin.open(partial.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Failure.untrustedResponse }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Failure.cacheBusy }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == geteuid(), info.st_nlink == 1 else { throw Failure.untrustedResponse }

        var offset = try file.seekToEnd()
        if offset > package.size {
            try file.truncate(atOffset: 0)
            offset = 0
        }
        var digest = try hash(file, size: offset)
        if offset == package.size {
            if hex(digest.finalize()) == expected {
                return try await finish(partial, file: file, manager: manager, progress: progress)
            }
            try file.truncate(atOffset: 0)
            offset = 0
            digest = SHA256()
        }

        var request = URLRequest(url: url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        let (bytes, response) = try await (transport ?? session).bytes(for: request)
        defer { bytes.task.cancel() }
        let agreedOffset = try responseOffset(response, requested: offset, size: package.size)
        if agreedOffset == 0 && offset != 0 {
            try file.truncate(atOffset: 0)
            digest = SHA256()
        }
        offset = agreedOffset
        try file.seek(toOffset: offset)
        var count = offset
        var pending = Data()
        pending.reserveCapacity(65_536)
        var lastProgressStep = Int(count * 100 / package.size)
        if offset > 0 { await progress(Double(offset) / Double(package.size)) }
        for try await byte in bytes {
            guard count < package.size else { throw Failure.size }
            pending.append(byte)
            count += 1
            if pending.count == 65_536 {
                digest.update(data: pending)
                try file.write(contentsOf: pending)
                pending.removeAll(keepingCapacity: true)
                let step = Int(count * 100 / package.size)
                if step > lastProgressStep {
                    lastProgressStep = step
                    await progress(Double(count) / Double(package.size))
                }
            }
        }
        digest.update(data: pending)
        try file.write(contentsOf: pending)
        guard count == package.size else { throw Failure.size }
        guard hex(digest.finalize()) == expected else {
            try file.truncate(atOffset: 0)
            throw Failure.digest
        }
        return try await finish(partial, file: file, manager: manager, progress: progress)
    }

    private static func hash(_ file: FileHandle, size: UInt64) throws -> SHA256 {
        try file.seek(toOffset: 0)
        var remaining = size
        var digest = SHA256()
        while remaining > 0 {
            try Task.checkCancellation()
            guard let data = try file.read(upToCount: Int(min(remaining, 65_536))), !data.isEmpty
            else { throw Failure.size }
            remaining -= UInt64(data.count)
            digest.update(data: data)
        }
        return digest
    }

    private static func finish(_ partial: URL, file: FileHandle, manager: FileManager,
                               progress: @Sendable (Double) async -> Void) async throws -> URL {
        try file.synchronize()
        try Task.checkCancellation()
        let target = manager.temporaryDirectory.appendingPathComponent("wdbm-\(UUID().uuidString).zip")
        try manager.moveItem(at: partial, to: target)
        await progress(1)
        return target
    }

    private static func hex(_ bytes: SHA256Digest) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func responseOffset(_ response: URLResponse, requested: UInt64, size: UInt64) throws -> UInt64 {
        guard let http = response as? HTTPURLResponse, http.url?.scheme == "https"
        else { throw Failure.untrustedResponse }
        if http.statusCode == 200 {
            try validate(response, limit: Int(size))
            return 0
        }
        guard requested > 0, http.statusCode == 206,
              let raw = http.value(forHTTPHeaderField: "Content-Range"),
              raw.hasPrefix("bytes ") else { throw Failure.untrustedResponse }
        let total = raw.dropFirst(6).split(separator: "/", omittingEmptySubsequences: false)
        guard total.count == 2, UInt64(total[1]) == size else { throw Failure.untrustedResponse }
        let range = total[0].split(separator: "-", omittingEmptySubsequences: false)
        guard range.count == 2, UInt64(range[0]) == requested, let end = UInt64(range[1]),
              end >= requested, end < size else { throw Failure.untrustedResponse }
        if response.expectedContentLength >= 0, UInt64(response.expectedContentLength) != end - requested + 1 {
            throw Failure.size
        }
        return requested
    }

    private static func validate(_ response: URLResponse, limit: Int) throws {
        guard response.url?.scheme == "https", (response as? HTTPURLResponse)?.statusCode == 200
        else { throw Failure.untrustedResponse }
        if response.expectedContentLength > Int64(limit) { throw Failure.size }
    }
}
