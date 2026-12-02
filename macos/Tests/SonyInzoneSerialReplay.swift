import Darwin
import Foundation

enum SonyInzoneSerialReplay {
    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    // H9 firmware 1.2.80 sample captured over /dev/cu.usbmodem in inzone-h9-mac, docs/protocol.md.
    private static let command: [UInt8] = [1, 0, 0xFC, 8, 0x96, 0xC3, 0x41, 4, 1, 1, 0, 0xA0]
    private static let captured: [UInt8] = [4, 0xFF, 0x0B, 0, 0x96, 0xC3, 0x14, 4, 0x10, 1, 0, 0, 0x32, 0xB4]

    static func run() throws {
        try expect(SonyInzoneSerial.request(transaction: 1) == command, "Serial request differs from the captured 50% transaction")
        let high = SonyInzoneSerial.request(transaction: 0xBEEF)
        try expect(Array(high[9...10]) == [0xEF, 0xBE] && high.last == high[4..<11].reduce(0, &+),
                   "Serial request uses the wrong transaction byte order or checksum")

        try replayStream()
        try replayBoundedIO()
        try expect(SonyInzoneSerial.isCallout("/dev/cu.usbmodem101") && SonyInzoneSerial.isCallout("/dev/cu.usbmodemH9_B7"),
                   "A native USB callout path was rejected")
        for path in ["/dev/tty.usbmodem101", "/dev/cu.Bluetooth-Modem", "/dev/cu.usbmodem",
                     "/dev/cu.usbmodem/../tty", "/dev/cu.usbmodem\0other"] {
            try expect(!SonyInzoneSerial.isCallout(path), "Unapproved callout path was accepted")
        }
        for (vendor, product) in [(0x054C, 0x0E4C), (0x054C, 0x0EC2), (0x1532, 0x0E53)] {
            let device = VendorUSBDevice(vendor: vendor, product: product, hostID: 1, productName: nil,
                                         id: "fixture", connection: "USB fixture")
            try expect(SonyInzoneSerial.samples(for: device) == nil, "Non-candidate USB identity reached serial discovery")
        }
    }

    private static func replayStream() throws {
        var stream = SonyInzoneSerial.ResponseStream()
        let unmatched = packet(transaction: 2, status: 0, level: 90)
        let unsolicited = packet(transaction: 1, status: 0, level: 80, eventType: 0x20)
        let dongle = packet(transaction: 1, status: 0, level: 60, address: 0x12)
        var corrupt = captured
        corrupt[13] ^= 1
        let noise: [UInt8] = [0x04, 0xFF, 0xFF, 0x00, 0x96]
        let nonReplies = noise + command + unmatched + unsolicited + dongle + corrupt
            + packet(transaction: 1, status: 0, level: 101)
        try expect(stream.append(nonReplies + Array(captured.prefix(6)), transaction: 1) == nil,
                   "Bad, unrelated or partial replies yielded a level")
        try expect(stream.append(Array(captured.dropFirst(6)), transaction: 1) == .init(percent: 50, charging: false),
                   "The captured H9 reply was lost across split reads")
        try expect(stream.append(packet(transaction: 1, status: 1, level: 0), transaction: 1)
                   == .init(percent: 0, charging: true), "A reported 0% while charging was lost")
        try expect(stream.append(packet(transaction: 1, status: 9, level: 100), transaction: 1)
                   == .init(percent: 100, charging: nil), "An unknown charge state erased a valid battery level")
        try expect(stream.append(packet(transaction: 1, status: 1, level: 0xFF), transaction: 1)
                   == .init(percent: nil, charging: nil), "The unavailable marker became a percentage or charging reading")
    }

    private static func replayBoundedIO() throws {
        // A local socket pair exercises the actual POSIX read/write and deadline paths without a USB device.
        var descriptors: [Int32] = [-1, -1]
        let status = descriptors.withUnsafeMutableBufferPointer { socketpair(AF_UNIX, SOCK_STREAM, 0, $0.baseAddress) }
        try expect(status == 0, "Could not create the replay channel")
        let client = descriptors[0]
        let peer = descriptors[1]
        defer { _ = Darwin.close(client); _ = Darwin.close(peer) }
        try expect(fcntl(client, F_SETFL, O_NONBLOCK) == 0 && fcntl(peer, F_SETFL, O_NONBLOCK) == 0,
                   "Could not configure the replay channel")

        let sent = captured.withUnsafeBytes { Darwin.write(peer, $0.baseAddress, $0.count) }
        try expect(sent == captured.count, "Could not queue the complete captured frame")
        let sample = try SonyInzoneSerial.exchange(fd: client, transaction: 1, timeout: 0.2)
        try expect(sample == .init(percent: 50, charging: false), "Serial I/O replay did not return the captured 50%")
        var output = [UInt8](repeating: 0, count: 32)
        let received = output.withUnsafeMutableBytes { Darwin.read(peer, $0.baseAddress, $0.count) }
        try expect(received == command.count && Array(output.prefix(received)) == command,
                   "Serial I/O emitted more than the expected single battery GET")

        let start = ProcessInfo.processInfo.systemUptime
        do {
            _ = try SonyInzoneSerial.exchange(fd: client, transaction: 2, timeout: 0.02)
            throw Failure(description: "A silent serial channel produced a level")
        } catch let failure as Failure {
            throw failure
        } catch {
            try expect(error.localizedDescription == "protocol.timeout"
                       && ProcessInfo.processInfo.systemUptime - start < 1,
                       "Serial polling did not stop at its deadline")
        }
    }

    private static func packet(transaction: UInt16, status: UInt8, level: UInt8,
                               address: UInt8 = 0x14, eventType: UInt8 = 0x10) -> [UInt8] {
        var bytes = captured
        bytes[6] = address
        bytes[8] = eventType
        bytes[9] = UInt8(truncatingIfNeeded: transaction)
        bytes[10] = UInt8(transaction >> 8)
        bytes[11] = status
        bytes[12] = level
        bytes[13] = bytes[3..<13].reduce(0, &+)
        return bytes
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw Failure(description: message) }
    }
}
