import Foundation

enum SonyInzoneReplay {
    static func run() throws {
        let id = UInt16(1)
        let frame = SonyInzoneBattery.request(transaction: id)
        precondition(frame.count == 64 && Array(frame.prefix(14)) ==
                     [2, 12, 1, 0, 0xFC, 8, 0x96, 0xC3, 0x41, 4, 1, 1, 0, 0xA0])

        // Public capture from InzoneBudsBatteryTray, followed by HID padding.
        let both: [UInt8] = [2, 18, 4, 0xFF, 15, 0, 0x96, 0xC3, 0x14, 4, 0x10, 1, 0, 0,
                             100, 0, 100, 0xFF, 97, 0xAA] + Array(repeating: 0, count: 44)
        let leftDocked: [UInt8] = [2, 18, 4, 0xFF, 15, 0, 0x96, 0xC3, 0x14, 4, 0x10, 1, 0, 0,
                                   0xFF, 0, 100, 0xFF, 97, 0x45] + Array(repeating: 0, count: 44)
        precondition(SonyInzoneBattery.reply(both, transaction: id) == .init(left: 100, right: 100, caseLevel: 97))
        precondition(SonyInzoneBattery.reply(leftDocked, transaction: id) == .init(left: nil, right: 100, caseLevel: 97))
        precondition(SonyInzoneBattery.reply(both, transaction: 2) == nil)
        precondition(SonyInzoneBattery.reply(Array(both.dropLast()), transaction: id) == nil)

        var malformed = both
        malformed[14] = 99
        precondition(SonyInzoneBattery.reply(malformed, transaction: id) == nil)
        malformed[14] = 0
        malformed[16] = 101
        malformed[18] = 0xFF
        malformed[19] = malformed[5..<19].reduce(0, &+)
        let value = SonyInzoneBattery.reply(malformed, transaction: id)
        precondition(value == .init(left: 0, right: nil, caseLevel: nil) && value?.earbuds == 0)
        precondition(SonyInzoneBattery.Reading(left: 62, right: 51, caseLevel: nil).earbuds == 51)

        let receiver = VendorUSBDevice(vendor: 0x054C, product: 0x0EC2, hostID: 10,
                                       productName: nil, id: "sony", connection: "USB")
        let rows = SonyInzoneBattery.rows(for: receiver, reading: value)
        precondition(rows.map(\.id) == ["sony", "sony-case"] && rows.map(\.reading) == [0, nil])
        precondition(rows.allSatisfy { !$0.charging })
        let unknown = VendorUSBDevice(vendor: 0x054C, product: 0x0E53, hostID: 11,
                                      productName: nil, id: "sony-h9", connection: "USB")
        precondition(SonyInzoneBattery.samples(for: unknown) == nil)
        let endpoint = SonyInzoneBattery.endpoint
        precondition(endpoint.matches(usagePage: 0xFF04, usage: 1, interfaceNumber: 5, inputSize: 64,
                                      outputSize: 64, featureSize: nil))
        precondition(!endpoint.matches(usagePage: 0xFF13, usage: 1, interfaceNumber: 5, inputSize: 64,
                                       outputSize: 64, featureSize: nil))
        precondition(!endpoint.matches(usagePage: 0xFF04, usage: 1, interfaceNumber: 4, inputSize: 64,
                                       outputSize: 64, featureSize: nil))
        precondition(!endpoint.matches(usagePage: 0xFF04, usage: 1, interfaceNumber: 5, inputSize: 62,
                                       outputSize: 64, featureSize: nil))
        let h5 = SonyInzoneBattery.Headset.h5.endpoints
        precondition(h5.count == 2 && h5.contains(endpoint))
        precondition(h5.contains { $0.usagePage == 0xFF04 && $0.usage == 2 })
        precondition(SonyInzoneBattery.Headset.h9II.endpoints == [endpoint])
        let headset = headsetFrame(transaction: id, status: 1, level: 75)
        precondition(SonyInzoneBattery.headsetReply(headset, transaction: id) == .init(percent: 75, charging: true))
        precondition(SonyInzoneBattery.headsetReply(headsetFrame(transaction: id, status: 0, level: 0),
                                                 transaction: id) == .init(percent: 0, charging: false))
        precondition(SonyInzoneBattery.headsetReply(headsetFrame(transaction: id, status: 4, level: 0xFF),
                                                 transaction: id) == .init(percent: nil, charging: nil))
        precondition(SonyInzoneBattery.headsetReply(both, transaction: id) == nil)
        precondition(SonyInzoneBattery.reply(headset, transaction: id) == nil)
        print("PASS Sony INZONE Buds captures, H5 and H9 II payload layouts, and USB endpoint gate")
    }

    private static func headsetFrame(transaction: UInt16, status: UInt8, level: UInt8) -> [UInt8] {
        var frame: [UInt8] = [2, 14, 4, 0xFF, 11, 0, 0x96, 0xC3, 0x14, 4, 0x10,
                             UInt8(truncatingIfNeeded: transaction), UInt8(transaction >> 8), status, level]
        frame.append(frame[5...].reduce(0, &+))
        return frame + Array(repeating: 0, count: 64 - frame.count)
    }
}
