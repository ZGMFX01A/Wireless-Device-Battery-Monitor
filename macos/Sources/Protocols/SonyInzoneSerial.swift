import Darwin
import Foundation
import IOKit.serial

// Sony HID framing does not apply to the first-generation PC-mode dongle. The serial
// battery GET and response are documented by OpenInzone (GPL-3.0) and inzone-h9-mac (MIT).
// This implementation uses only the published protocol facts and macOS serial APIs.
enum SonyInzoneSerial {
    static let vendor = 0x054C
    static let product = 0x0E53

    struct Reading: Equatable {
        let percent: Int?
        let charging: Bool?
    }

    private enum Failure: LocalizedError {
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

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard device.vendor == vendor, device.product == product else { return nil }
        let reading: Reading?
        let detail: String
        do {
            let value = try read(device: device)
            reading = value
            if value.percent == nil {
                detail = "protocol.noReading"
            } else {
                detail = value.charging.map { $0 ? "protocol.charging" : "protocol.reported" }
                    ?? "protocol.chargeUnknown"
            }
        } catch {
            reading = nil
            detail = error.localizedDescription
        }
        // Sony documents four levels in INZONE Hub's UI, but does not specify the wire granularity.
        return [DeviceSample(id: device.id, name: "Sony INZONE H9 / H7", category: .headset,
                             connection: "2.4 GHz · " + device.connection, percent: reading?.percent,
                             detail: detail, charging: reading?.percent != nil && reading?.charging == true,
                             precision: reading?.percent == nil ? nil : .unspecified)]
    }

    static func request(transaction: UInt16) -> [UInt8] {
        var frame: [UInt8] = [1, 0, 0xFC, 8, 0x96, 0xC3, 0x41, 4, 1,
                              UInt8(truncatingIfNeeded: transaction), UInt8(transaction >> 8)]
        frame.append(frame[4...].reduce(0, &+))
        return frame
    }

    struct ResponseStream {
        private var pending: [UInt8] = []

        mutating func append(_ chunk: [UInt8], transaction: UInt16) -> Reading? {
            let header: [UInt8] = [4, 0xFF, 11, 0, 0x96, 0xC3, 0x14, 4, 0x10,
                                   UInt8(truncatingIfNeeded: transaction), UInt8(transaction >> 8)]
            pending.append(contentsOf: chunk)
            let size = header.count + 3
            var start = 0
            while start + size <= pending.count {
                let battery = pending[start + 12]
                if (battery <= 100 || battery == 0xFF), pending[start...].starts(with: header),
                   pending[start + 3 ..< start + 13].reduce(0, &+) == pending[start + 13] {
                    let status = pending[start + 11]
                    pending.removeFirst(start + size)
                    return Reading(percent: battery <= 100 ? Int(battery) : nil,
                                   charging: battery <= 100 && status <= 1 ? status == 1 : nil)
                }
                start += 1
            }
            pending.removeFirst(start)
            return nil
        }
    }

    private static func read(device: VendorUSBDevice) throws -> Reading {
        let path = try serialPath(for: device)
        let fd = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw Failure(errno: errno) }
        defer { _ = Darwin.close(fd) }

        var opened = stat()
        var registered = stat()
        guard fstat(fd, &opened) == 0, try serialPath(for: device) == path,
              lstat(path, &registered) == 0,
              opened.st_mode & S_IFMT == S_IFCHR,
              opened.st_dev == registered.st_dev, opened.st_ino == registered.st_ino,
              opened.st_rdev == registered.st_rdev else { throw Failure.endpoint }

        // A byte stream cannot be shared safely. Hold the tty flag only for this query.
        guard ioctl(fd, UInt(TIOCEXCL), 0) == 0 else { throw Failure(errno: errno) }
        defer { _ = ioctl(fd, UInt(TIOCNXCL), 0) }

        var original = termios()
        guard tcgetattr(fd, &original) == 0 else { throw Failure(errno: errno) }
        defer { _ = tcsetattr(fd, TCSANOW, &original) }
        try configureLine(fd, from: original)

        var previousSignals: Int32 = 0
        guard ioctl(fd, UInt(TIOCMGET), &previousSignals) == 0 else { throw Failure(errno: errno) }
        var raised = Int32(TIOCM_DTR | TIOCM_RTS) & ~previousSignals
        if raised != 0, ioctl(fd, UInt(TIOCMBIS), &raised) != 0 { throw Failure(errno: errno) }
        defer { if raised != 0 { _ = ioctl(fd, UInt(TIOCMBIC), &raised) } }

        return try exchange(fd: fd, transaction: UInt16.random(in: 1...UInt16.max), timeout: 0.9)
    }

    private static func configureLine(_ fd: Int32, from original: termios) throws {
        var attributes = original
        cfmakeraw(&attributes)
        attributes.c_iflag &= ~tcflag_t(IXON | IXOFF | IXANY)
        attributes.c_cflag &= ~tcflag_t(CSIZE | PARENB | CSTOPB | CRTS_IFLOW | CCTS_OFLOW |
                                       CDTR_IFLOW | CDSR_OFLOW | CCAR_OFLOW | HUPCL)
        attributes.c_cflag |= tcflag_t(CS8 | CLOCAL | CREAD)
        guard cfsetspeed(&attributes, speed_t(B38400)) == 0,
              tcsetattr(fd, TCSANOW, &attributes) == 0 else { throw Failure(errno: errno) }

        // IOKit/serial/ioss.h defines IOSSIOSPEED as _IOW('T', 2, speed_t).
        let setSpeed = UInt(IOC_IN) | (UInt(MemoryLayout<speed_t>.size) << 16) | (0x54 << 8) | 2
        var speed: speed_t = 460_800
        guard ioctl(fd, setSpeed, &speed) == 0 else { throw Failure(errno: errno) }
    }

    static func exchange(fd: Int32, transaction: UInt16, timeout: TimeInterval) throws -> Reading {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        let command = request(transaction: transaction)
        try command.withUnsafeBufferPointer { bytes in
            guard let address = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                try wait(fd: fd, events: Int16(POLLOUT), until: deadline)
                let count = Darwin.write(fd, address + offset, bytes.count - offset)
                if count > 0 { offset += count }
                else if count == 0 || !retryable(errno) { throw Failure.io }
            }
        }

        var buffer = [UInt8](repeating: 0, count: 256)
        var stream = ResponseStream()
        while true {
            try wait(fd: fd, events: Int16(POLLIN), until: deadline)
            let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if count > 0 {
                if let reading = stream.append(Array(buffer.prefix(count)), transaction: transaction) {
                    return reading
                }
            } else if count == 0 || !retryable(errno) {
                throw Failure.io
            }
        }
    }

    private static func wait(fd: Int32, events: Int16, until deadline: TimeInterval) throws {
        var descriptor = pollfd(fd: fd, events: events, revents: 0)
        while true {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { throw Failure.timeout }
            let status = poll(&descriptor, 1, Int32((remaining * 1000).rounded(.up)))
            if status == 0 { throw Failure.timeout }
            if status < 0 {
                if errno == EINTR { continue }
                throw Failure.io
            }
            if descriptor.revents & Int16(POLLNVAL | POLLERR | POLLHUP) != 0 { throw Failure.io }
            if descriptor.revents & events != 0 { return }
        }
    }

    private static func retryable(_ code: Int32) -> Bool { code == EINTR || code == EAGAIN }

    private static func serialPath(for device: VendorUSBDevice) throws -> String {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOSerialBSDServiceValue),
                                           &iterator) == KERN_SUCCESS else { throw Failure.endpoint }
        defer { IOObjectRelease(iterator) }

        var paths: [String] = []
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }
            guard let path = property(service, kIOCalloutDeviceKey) as? String, isCallout(path),
                  belongsToReceiver(service: service, device: device) else { continue }
            paths.append(path)
        }
        guard paths.count == 1, let path = paths.first else { throw Failure.endpoint }
        return path
    }

    static func isCallout(_ path: String) -> Bool {
        let prefix = "/dev/cu.usbmodem"
        guard path.hasPrefix(prefix) else { return false }
        let suffix = path.utf8.dropFirst(prefix.utf8.count)
        return (1...128).contains(suffix.count) && suffix.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0)
        }
    }

    private enum SerialInterface { case control, data }

    private static func role(of node: io_registry_entry_t) -> SerialInterface? {
        guard IOObjectConformsTo(node, "IOUSBHostInterface") != 0,
              let number = property(node, "bInterfaceNumber") as? Int,
              let type = property(node, "bInterfaceClass") as? Int,
              let subtype = property(node, "bInterfaceSubClass") as? Int else { return nil }
        switch (number, type, subtype) {
        case (6, 2, 2): return .control
        case (7, 10, 0): return .data
        default: return nil
        }
    }

    private static func belongsToReceiver(service: io_service_t, device: VendorUSBDevice) -> Bool {
        var node = service
        var retained: io_registry_entry_t = 0
        defer { if retained != 0 { IOObjectRelease(retained) } }
        var serialInterface: SerialInterface?

        while true {
            if IOObjectConformsTo(node, "IOUSBHostDevice") != 0 {
                var registryID: UInt64 = 0
                guard IORegistryEntryGetRegistryEntryID(node, &registryID) == KERN_SUCCESS,
                      registryID == device.hostID, property(node, "idVendor") as? Int == vendor,
                      property(node, "idProduct") as? Int == product else { return false }
                switch serialInterface {
                case .control: return true
                case .data: return hasACMControl(in: node)
                case nil: return false
                }
            }
            if IOObjectConformsTo(node, "IOUSBHostInterface") != 0 {
                guard serialInterface == nil, let interface = role(of: node) else { return false }
                serialInterface = interface
            }

            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(node, kIOServicePlane, &parent) == KERN_SUCCESS else { return false }
            if retained != 0 { IOObjectRelease(retained) }
            retained = parent
            node = parent
        }
    }

    private static func hasACMControl(in host: io_registry_entry_t) -> Bool {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(host, kIOServicePlane, &iterator) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(iterator) }
        while true {
            let child = IOIteratorNext(iterator)
            guard child != 0 else { return false }
            defer { IOObjectRelease(child) }
            if role(of: child) == .control { return true }
        }
    }

    private static func property(_ node: io_registry_entry_t, _ key: String) -> CFTypeRef? {
        IORegistryEntryCreateCFProperty(node, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}
