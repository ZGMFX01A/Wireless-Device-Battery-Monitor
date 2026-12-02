import Foundation

enum ZIPContents {
    private static let eocd: UInt32 = 0x06054b50
    private static let central: UInt32 = 0x02014b50
    private static let local: UInt32 = 0x04034b50
    private static let limit: UInt64 = 512 * 1024 * 1024

    static func bundleName(in data: Data) throws -> String {
        guard data.count >= 22 else { throw UpdateInstaller.Failure.archive }
        return try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            func u16(_ offset: Int) -> Int {
                Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
            }
            func u32(_ offset: Int) -> UInt32 {
                UInt32(u16(offset)) | (UInt32(u16(offset + 2)) << 16)
            }

            let search = stride(from: bytes.count - 22, through: max(0, bytes.count - 65_557), by: -1)
            guard let end = search.first(where: { u32($0) == eocd && $0 + 22 + u16($0 + 20) == bytes.count }),
                  u16(end + 4) == 0, u16(end + 6) == 0 else { throw UpdateInstaller.Failure.archive }
            let count = u16(end + 10)
            let table = Int(u32(end + 16))
            let tableSize = Int(u32(end + 12))
            guard (1...4096).contains(count), u16(end + 8) == count, table + tableSize == end else {
                throw UpdateInstaller.Failure.archive
            }

            var cursor = table
            var expandedSize: UInt64 = 0
            var paths = Set<String>()
            var root: String?
            var hasInfo = false
            var hasExecutable = false
            for _ in 0..<count {
                guard cursor + 46 <= end, u32(cursor) == central else { throw UpdateInstaller.Failure.archive }
                let flags = u16(cursor + 8)
                let method = u16(cursor + 10)
                let compressed = Int(u32(cursor + 20))
                expandedSize += UInt64(u32(cursor + 24))
                let filenameLength = u16(cursor + 28)
                let filenameStart = cursor + 46
                let next = filenameStart + filenameLength + u16(cursor + 30) + u16(cursor + 32)
                let fileMode = u32(cursor + 38) >> 16
                let fileType = fileMode & 0xf000
                let localStart = Int(u32(cursor + 42))
                guard flags & 1 == 0, [0, 8].contains(method), expandedSize <= limit,
                      filenameLength > 0, next <= end, u16(cursor + 34) == 0,
                      [0, 0x4000, 0x8000].contains(fileType), fileMode & 0x0c00 == 0, localStart + 30 <= table,
                      u32(localStart) == local, u16(localStart + 6) == flags,
                      u16(localStart + 8) == method, u16(localStart + 26) == filenameLength else {
                    throw UpdateInstaller.Failure.archive
                }
                let nameBytes = bytes[filenameStart..<(filenameStart + filenameLength)]
                let localNameStart = localStart + 30
                let localDataStart = localNameStart + filenameLength + u16(localStart + 28)
                guard localDataStart + compressed <= table,
                      nameBytes.elementsEqual(bytes[localNameStart..<(localNameStart + filenameLength)]),
                      let name = String(bytes: nameBytes, encoding: .utf8),
                      name.rangeOfCharacter(from: .controlCharacters) == nil,
                      !name.contains("\\"), !name.contains(":") else { throw UpdateInstaller.Failure.archive }
                let normalized = name.hasSuffix("/") ? String(name.dropLast()) : name
                let components = normalized.split(separator: "/", omittingEmptySubsequences: false)
                guard let first = components.first, first.hasSuffix(".app"), first.count > 4,
                      components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                      paths.insert(normalized.precomposedStringWithCanonicalMapping.lowercased()).inserted,
                      root == nil || root == String(first) else { throw UpdateInstaller.Failure.archive }
                root = String(first)
                if normalized == "\(first)/Contents/Info.plist" { hasInfo = true }
                if normalized == "\(first)/Contents/MacOS/WirelessDeviceBatteryMonitor" { hasExecutable = true }
                cursor = next
            }
            guard cursor == end, let root, hasInfo, hasExecutable else { throw UpdateInstaller.Failure.archive }
            return root
        }
    }
}
