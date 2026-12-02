import Darwin
import Foundation
import IOKit.hid
import IOKit.serial

// 1204: ibroxiim/atk-n9-mac d95a2d3 (63-byte writes on macOS), corroborated by
// the MI_05 Windows capture documented in myfinder-device-battery 14cea9e.
// 1262: ATK Hub's known Bolutek GET and Ultimate capture documented in
// myfinder-device-battery and ferloom/Wireless-Device-Battery-Monitor 0709897.
enum AtkHeadsetBattery {
    static let vendor = 0x373B

    enum Route {
        case ultraSerial, ultimateHID, identified
    }

    struct Model {
        let name: String
        let receiver: Bool
        let route: Route
    }

    enum Charge: Equatable {
        case unknown, discharging, charging, full
    }

    enum Reading: Equatable {
        case offline
        case level(Int, Charge)
    }

    enum SerialQuery: UInt8 {
        case link = 4
        case battery = 3

        var request: [UInt8] {
            // A full USB bulk packet triggers a zero-length packet on macOS.
            // The receiver accepts 63 bytes when the omitted padding is zero.
            [2, 0, rawValue] + Array(repeating: 0, count: 60)
        }

        func value(in frame: ArraySlice<UInt8>) -> UInt8? {
            guard frame.count == 64, frame.starts(with: [4, 0, rawValue, 0]),
                  frame.dropFirst(5).allSatisfy({ $0 == 0 }) else { return nil }
            return frame[frame.startIndex + 4]
        }
    }

    struct SerialResponse {
        private var pending: [UInt8] = []

        mutating func append(_ data: [UInt8], to query: SerialQuery) -> UInt8? {
            pending.append(contentsOf: data)
            var start = 0
            while start + 64 <= pending.count {
                if let value = query.value(in: pending[start ..< start + 64]) {
                    pending.removeFirst(start + 64)
                    return value
                }
                start += 1
            }
            pending.removeFirst(start)
            return nil
        }
    }

    static let hidEndpoint = VendorHID.Endpoint(usagePage: 0xFF90, usage: 1, interfaceNumber: 3, outputSize: 64)
    static let hidRequest: [UInt8] = [0x55, 0x65, 1] + Array(repeating: 0, count: 61)

    static func model(vendor: Int, product: Int) -> Model? {
        guard vendor == Self.vendor else { return nil }
        switch product {
        case 0x11CA: return .init(name: "ATK N9 Pro", receiver: false, route: .identified)
        case 0x11CB: return .init(name: "ATK N9 Pro", receiver: true, route: .identified)
        case 0x1203: return .init(name: "ATK N9 Ultra", receiver: false, route: .identified)
        case 0x1204: return .init(name: "ATK N9 Ultra", receiver: true, route: .ultraSerial)
        case 0x1262: return .init(name: "ATK N9 V2 Ultimate", receiver: true, route: .ultimateHID)
        case 0x12D3: return .init(name: "ATK N9 V2 Pro", receiver: false, route: .identified)
        case 0x12D4: return .init(name: "ATK N9 V2 Pro", receiver: true, route: .identified)
        case 0x12D6: return .init(name: "ATK N9 V2 Ultra", receiver: true, route: .identified)
        default: return nil
        }
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard let model = model(vendor: device.vendor, product: device.product) else { return nil }
        do {
            let reading: Reading?
            switch model.route {
            case .ultraSerial: reading = try readSerial(device)
            case .ultimateHID: reading = try readHID(device)
            case .identified:
                return [row(for: device, model: model, reading: nil, failure: "protocol.atkN9Unverified")]
            }
            return [row(for: device, model: model, reading: reading)]
        } catch {
            return [row(for: device, model: model, reading: nil, failure: error.localizedDescription)]
        }
    }

    static func row(for device: VendorUSBDevice, model: Model, reading: Reading?,
                    failure: String = "protocol.noReading") -> DeviceSample {
        let level: Int?
        let charge: Charge
        let detail: String
        switch reading {
        case .level(let percent, let state):
            level = percent
            charge = state
            switch state {
            case .unknown: detail = "protocol.chargeUnknown"
            case .discharging: detail = "protocol.reported"
            case .charging: detail = "protocol.charging"
            case .full: detail = "protocol.charged"
            }
        case .offline:
            level = nil
            charge = .unknown
            detail = "protocol.receiverUnlinked"
        case nil:
            level = nil
            charge = .unknown
            detail = failure
        }
        return DeviceSample(id: device.id, name: model.name, category: .headset,
                            connection: model.receiver ? "2.4 GHz · " + device.connection : device.connection,
                            percent: level, detail: detail, charging: charge == .charging,
                            precision: level == nil ? nil : .reportedPercent)
    }

    static func serialReading(exchange: (SerialQuery) throws -> UInt8?) rethrows -> Reading? {
        switch try exchange(.link) {
        case 0: return .offline
        case 1: break
        default: return nil
        }
        guard let raw = try exchange(.battery), (1...100).contains(raw & 0x7F) else { return nil }
        // The bit is documented, but its under-charge transition was not
        // corroborated on the initial Ultra; expose the level independently.
        return .level(Int(raw & 0x7F), .unknown)
    }

    static func hidReading(_ frame: [UInt8], size: Int) -> Reading? {
        guard (22...64).contains(size), frame.count == size, frame[0] == 0x55 else { return nil }
        if frame[1] == 0x0A, frame[2] == 1 { return .offline }
        guard frame[1] == 0x65 else { return nil }
        if frame[3] == 0x1A { return .offline }
        guard frame[2] <= 100 else { return nil }
        switch frame[3] {
        case 2: return .level(Int(frame[2]), .discharging)
        case 3: return .level(Int(frame[2]), .charging)
        case 4 where frame[2] == 100: return .level(100, .full)
        default: return nil
        }
    }

    private static func readHID(_ device: VendorUSBDevice) throws -> Reading? {
        var inputSize: Int?
        return try VendorHID.withSession(device: device, endpoint: hidEndpoint, matchingReports: { handle in
            guard let raw = IOHIDDeviceGetProperty(handle, kIOHIDReportDescriptorKey as CFString) as? Data,
                  let size = hidDescriptorInputSize(Array(raw)),
                  (IOHIDDeviceGetProperty(handle, kIOHIDMaxInputReportSizeKey as CFString) as? NSNumber)?.intValue
                    == size else { return false }
            inputSize = size
            return true
        }) { session in
            guard let inputSize else { throw VendorHID.Failure.endpoint }
            try session.send(hidRequest, type: .output, reportID: 0x55)
            let reply = try session.receive(timeout: 0.8) { hidReading($0, size: inputSize) != nil }
            return hidReading(reply, size: inputSize)
        }
    }

    // Bolutek marks output fields Constant on some 1262 firmware. Those bits
    // still count on the wire even if the OS omits them from HID element APIs.
    static func hidDescriptorInputSize(_ bytes: [UInt8]) -> Int? {
        struct Globals {
            var page: UInt32 = 0
            var reportID: UInt32 = 0
            var size: UInt32 = 0
            var count: UInt32 = 0
        }

        guard (1...4096).contains(bytes.count) else { return nil }
        var globals = Globals()
        var stack: [Globals] = []
        var usage: UInt32?
        var depth = 0
        var matching = false
        var collections = 0
        var inputBits = 0
        var outputBits = 0
        var offset = 0
        while offset < bytes.count {
            let prefix = bytes[offset]
            let width = prefix & 3 == 3 ? 4 : Int(prefix & 3)
            offset += 1
            guard prefix != 0xFE, offset + width <= bytes.count else { return nil }
            let item = bytes[offset ..< offset + width].enumerated().reduce(UInt32(0)) {
                $0 | (UInt32($1.element) << ($1.offset * 8))
            }
            offset += width
            switch prefix & 0xFC {
            case 0x04: globals.page = item
            case 0x74: globals.size = item
            case 0x84: globals.reportID = item
            case 0x94: globals.count = item
            case 0xA4: stack.append(globals)
            case 0xB4:
                guard let restored = stack.popLast() else { return nil }
                globals = restored
            case 0x08: usage = width == 4 ? item : globals.page << 16 | item
            case 0xA0:
                if depth == 0 {
                    matching = item == 1 && usage == 0xFF90_0001
                    if matching { collections += 1 }
                }
                depth += 1
            case 0xC0:
                guard depth > 0 else { return nil }
                depth -= 1
                if depth == 0 { matching = false }
            case 0x80, 0x90:
                if matching {
                    guard globals.reportID == 0x55, (1...504).contains(globals.size),
                          (1...504).contains(globals.count) else { return nil }
                    let bits = Int(globals.size * globals.count)
                    if prefix & 0xFC == 0x80 { inputBits += bits } else { outputBits += bits }
                    guard inputBits <= 504, outputBits <= 504 else { return nil }
                } else if globals.reportID == 0x55 {
                    // A report spanning different collections is ambiguous here.
                    return nil
                }
            default: break
            }
            if prefix & 0x0C == 0 { usage = nil } // Main items consume local usage.
        }
        guard depth == 0, stack.isEmpty, collections == 1, outputBits == 504, inputBits % 8 == 0,
              (168...504).contains(inputBits) else { return nil }
        return inputBits / 8 + 1
    }

    private enum SerialFailure: LocalizedError {
        case endpoint, busy, access, timeout, io

        init(errno code: Int32) {
            switch code {
            case EBUSY, EWOULDBLOCK: self = .busy
            case EACCES, EPERM: self = .access
            case ENOENT, ENXIO, ENODEV: self = .endpoint
            default: self = .io
            }
        }

        var errorDescription: String? {
            switch self {
            case .endpoint: "protocol.serialEndpoint"
            case .busy: "protocol.serialBusy"
            case .access: "protocol.access"
            case .timeout: "protocol.timeout"
            case .io: "protocol.io"
            }
        }
    }

    private static func readSerial(_ device: VendorUSBDevice) throws -> Reading? {
        let path = try serialPath(for: device)
        let fd = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw SerialFailure(errno: errno) }
        defer { _ = Darwin.close(fd) }

        var opened = stat()
        var registered = stat()
        guard fstat(fd, &opened) == 0, try serialPath(for: device) == path,
              lstat(path, &registered) == 0, opened.st_mode & S_IFMT == S_IFCHR,
              opened.st_dev == registered.st_dev, opened.st_ino == registered.st_ino,
              opened.st_rdev == registered.st_rdev else { throw SerialFailure.endpoint }
        guard ioctl(fd, UInt(TIOCEXCL), 0) == 0 else { throw SerialFailure(errno: errno) }
        defer { _ = ioctl(fd, UInt(TIOCNXCL), 0) }

        var original = termios()
        guard tcgetattr(fd, &original) == 0 else { throw SerialFailure(errno: errno) }
        var raw = original
        cfmakeraw(&raw)
        raw.c_iflag &= ~tcflag_t(IXON | IXOFF | IXANY)
        raw.c_cflag &= ~tcflag_t(CSIZE | PARENB | CSTOPB | CRTS_IFLOW | CCTS_OFLOW |
                                CDTR_IFLOW | CDSR_OFLOW | CCAR_OFLOW | HUPCL)
        raw.c_cflag |= tcflag_t(CS8 | CLOCAL | CREAD)
        guard cfsetspeed(&raw, speed_t(B9600)) == 0,
              tcsetattr(fd, TCSANOW, &raw) == 0 else { throw SerialFailure(errno: errno) }
        defer { _ = tcsetattr(fd, TCSANOW, &original) }

        return try serialReading { query in
            guard tcflush(fd, TCIFLUSH) == 0 else { throw SerialFailure(errno: errno) }
            return try serialExchange(fd: fd, query: query, timeout: 0.65)
        }
    }

    static func serialExchange(fd: Int32, query: SerialQuery, timeout: TimeInterval) throws -> UInt8 {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        let request = query.request
        try request.withUnsafeBytes { bytes in
            while true {
                try wait(fd, for: Int16(POLLOUT), until: deadline)
                let written = Darwin.write(fd, bytes.baseAddress, bytes.count)
                if written == bytes.count { return }
                // A partial write may already be a CDC short packet. Never resend it.
                if written >= 0 || (errno != EINTR && errno != EAGAIN) { throw SerialFailure.io }
            }
        }
        var response = SerialResponse()
        var bytes = [UInt8](repeating: 0, count: 256)
        while true {
            try wait(fd, for: Int16(POLLIN), until: deadline)
            let count = bytes.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if count > 0 {
                if let value = response.append(Array(bytes.prefix(count)), to: query) { return value }
            } else if count == 0 || (errno != EINTR && errno != EAGAIN) {
                throw SerialFailure.io
            }
        }
    }

    private static func wait(_ fd: Int32, for events: Int16, until deadline: TimeInterval) throws {
        var descriptor = pollfd(fd: fd, events: events, revents: 0)
        while true {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { throw SerialFailure.timeout }
            let result = poll(&descriptor, 1, Int32((remaining * 1000).rounded(.up)))
            if result == 0 { throw SerialFailure.timeout }
            if result < 0 {
                if errno == EINTR { continue }
                throw SerialFailure.io
            }
            if descriptor.revents & Int16(POLLERR | POLLHUP | POLLNVAL) != 0 { throw SerialFailure.io }
            if descriptor.revents & events != 0 { return }
        }
    }

    private static func serialPath(for device: VendorUSBDevice) throws -> String {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOSerialBSDServiceValue),
                                           &iterator) == KERN_SUCCESS else { throw SerialFailure.endpoint }
        defer { IOObjectRelease(iterator) }
        var paths: Set<String> = []
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }
            guard let path = property(service, kIOCalloutDeviceKey) as? String,
                  isCallout(path), belongsToUltra(service, device: device) else { continue }
            paths.insert(path)
        }
        guard paths.count == 1, let path = paths.first else { throw SerialFailure.endpoint }
        return path
    }

    static func isCallout(_ path: String) -> Bool {
        let prefix = "/dev/cu.usbmodem"
        guard path.hasPrefix(prefix) else { return false }
        let suffix = path.utf8.dropFirst(prefix.utf8.count)
        return (1...128).contains(suffix.count) && suffix.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                || $0 == 45 || $0 == 46 || $0 == 95
        }
    }

    static func isCDCControl(number: Int, class type: Int, subclass: Int) -> Bool {
        number == 5 && type == 2 && subclass == 2
    }

    private static func isCDCControl(_ node: io_registry_entry_t) -> Bool {
        guard IOObjectConformsTo(node, "IOUSBHostInterface") != 0,
              let number = property(node, "bInterfaceNumber") as? Int,
              let type = property(node, "bInterfaceClass") as? Int,
              let subclass = property(node, "bInterfaceSubClass") as? Int else { return false }
        return isCDCControl(number: number, class: type, subclass: subclass)
    }

    private static func belongsToUltra(_ service: io_service_t, device: VendorUSBDevice) -> Bool {
        var node = service
        var retained: io_registry_entry_t = 0
        defer { if retained != 0 { IOObjectRelease(retained) } }
        var sawControl = false
        var sawData = false
        while true {
            if IOObjectConformsTo(node, "IOUSBHostDevice") != 0 {
                var hostID: UInt64 = 0
                guard IORegistryEntryGetRegistryEntryID(node, &hostID) == KERN_SUCCESS,
                      hostID == device.hostID, property(node, "idVendor") as? Int == vendor,
                      property(node, "idProduct") as? Int == 0x1204 else { return false }
                return sawControl || (sawData && hasCDCControl(in: node))
            }
            if IOObjectConformsTo(node, "IOUSBHostInterface") != 0 {
                guard !sawControl, !sawData else { return false }
                sawControl = isCDCControl(node)
                sawData = property(node, "bInterfaceNumber") as? Int == 6
                    && property(node, "bInterfaceClass") as? Int == 10
                    && property(node, "bInterfaceSubClass") as? Int == 0
                guard sawControl || sawData else { return false }
            }

            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(node, kIOServicePlane, &parent) == KERN_SUCCESS else { return false }
            if retained != 0 { IOObjectRelease(retained) }
            retained = parent
            node = parent
        }
    }

    private static func hasCDCControl(in host: io_registry_entry_t) -> Bool {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(host, kIOServicePlane, &iterator) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(iterator) }
        while true {
            let child = IOIteratorNext(iterator)
            guard child != 0 else { return false }
            defer { IOObjectRelease(child) }
            if isCDCControl(child) { return true }
        }
    }

    private static func property(_ node: io_registry_entry_t, _ key: String) -> CFTypeRef? {
        IORegistryEntryCreateCFProperty(node, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}
