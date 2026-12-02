import Foundation

enum SteelSeriesAudioReplay {
    private typealias Driver = SteelSeriesAudioBattery
    private enum Failure: Error { case missingReply }

    static func run() throws {
        try novaHeadsets()
        usbInventory()
        gameBuds()
        baseStations()
        try classicHeadsets()
        print("PASS SteelSeries headset HID queries, percentage/stepped levels, offline/stale gates, and GameBuds effective level")
    }

    private static func usbInventory() {
        for (pid, name, connection) in [
            (0x12F2, "Nova 4", "2.4 GHz · USB"),
            (0x12F6, "Nova 4X", "2.4 GHz · USB"),
            (0x220C, "7+", "USB"),
        ] {
            let device = usbDevice(pid)
            let samples = Driver.samples(for: device)
            precondition(Driver.model(vendor: 0x1038, product: pid) == nil && samples?.count == 1)
            let sample = samples![0]
            precondition(sample.id == device.id && sample.name == "SteelSeries Arctis " + name &&
                         sample.category == .headset && sample.connection == connection)
            precondition(sample.reading == nil && !sample.charging && sample.detail == "protocol.noReading")
        }
        let otherVendor = VendorUSBDevice(vendor: 0x1532, product: 0x12F2, hostID: 1,
                                          productName: nil, id: "replay", connection: "USB")
        precondition(Driver.samples(for: otherVendor) == nil)
    }

    private static func novaHeadsets() throws {
        let seven = model(0x2202)
        let newerSeven = model(0x227E)
        let fiveX = model(0x2253)
        let sevenPlus = model(0x220E)
        precondition(seven.endpoint == .init(usagePage: 0xFFC0, usage: 1, interfaceNumber: 3))
        precondition(seven.query.reportID == 0 && seven.query.bytes == [0xB0])
        precondition(sevenPlus.query == seven.query && fiveX.query == seven.query)

        let three = frame([0xB0, 0x03, 0x03, 0x01])
        precondition(Driver.reply(three, model: seven) == .battery(.init(percent: 75, charging: true, precision: .quantized)))
        precondition(Driver.reply(three, model: newerSeven) == .battery(.init(percent: 3, charging: true)))
        precondition(Driver.reply(frame([0xB0, 0x03, 0, 0x03]), model: newerSeven) ==
                     .battery(.init(percent: 0, charging: false)))
        precondition(Driver.reply(frame([0xB0, 0x03, 101, 0x03]), model: newerSeven) == nil)
        precondition(Driver.reply(frame([0xB0, 0x03, 5, 0x03]), model: seven) == nil)
        precondition(Driver.reply(frame([0xB0, 0x02, 4, 0x03]), model: seven) == .offline)
        precondition(Driver.reply(frame([0xB0, 0x03, 92, 0]), model: newerSeven) == .offline)

        // Nova 5X capture from CachyOS/distribution #628. Byte index 2 is 3, not the battery.
        let novaFiveReply = frame([0xB0, 0x03, 0x03, 0x61, 0x03, 0x64, 0x64, 0])
        let staleNovaFiveReply = frame([0xB0, 0x02, 0x03, 0x61, 0x03])
        let invalidNovaFiveReply = frame([0xB0, 0x03, 0x03, 101, 0x03])
        let fiveReadback = try Driver.read(model: fiveX) { query, accepts in
            precondition(query == fiveX.query)
            return try first([frame([0xB7, 0x50]), [0xB0, 0x03, 0x03, 0x61],
                              invalidNovaFiveReply, novaFiveReply], matching: accepts)
        }
        precondition(fiveReadback == .battery(.init(percent: 97, charging: false)))
        let staleReadback = try Driver.read(model: fiveX) { _, accepts in
            try first([staleNovaFiveReply, novaFiveReply], matching: accepts)
        }
        precondition(staleReadback == .offline)
        precondition(Driver.reply(three, model: sevenPlus) ==
                     .battery(.init(percent: 75, charging: true, precision: .quantized)))
        precondition(Driver.reply(frame([0xB0, 0x01, 0x03, 0x01]), model: sevenPlus) == .offline)
        precondition(Driver.reply(frame([0xB0, 0x03, 0x08, 0x01]), model: sevenPlus) == nil)
        precondition(Driver.reply(frame([0xB0, 0x03, 0x03, 0x01], size: 65), model: seven) == nil)

        let device = usbDevice(0x2202)
        let approx = Driver.sample(device: device, model: seven, status: Driver.reply(three, model: seven))
        precondition(approx.category == .headset && approx.percentageLabel == "≈75%" &&
                     approx.charging && approx.id == device.id && approx.connection == "2.4 GHz · USB")
        let offline = Driver.sample(device: device, model: seven, status: .offline)
        precondition(offline.percent == nil && !offline.charging && offline.detail == "protocol.receiverUnlinked")
        let malformed = Driver.sample(device: device, model: seven, status: nil)
        precondition(malformed.percent == nil && malformed.detail == "protocol.noReading")
        precondition(Driver.model(vendor: 0x1532, product: 0x2202) == nil)
        precondition(Driver.model(vendor: 0x1038, product: 0x227C) == nil)
        precondition(Driver.samples(for: usbDevice(0x1280)) == nil)
    }

    private static func gameBuds() {
        for pid in [0x230A, 0x2317] {
            let buds = model(pid)
            precondition(Driver.reply(frame([0xB0, 0, 0, 0x03, 0x03, 79, 61]), model: buds) ==
                         .battery(.init(percent: 61, charging: nil)))
            precondition(Driver.reply(frame([0xB0, 0, 0, 0x02, 0x03, 0, 61]), model: buds) ==
                         .battery(.init(percent: 61, charging: nil)))
            precondition(Driver.reply(frame([0xB0, 0, 0, 0x03, 0x02, 0, 0]), model: buds) ==
                         .battery(.init(percent: 0, charging: nil)))
            precondition(Driver.reply(frame([0xB0, 0, 0, 0x02, 0x02, 79, 61]), model: buds) == .offline)
            precondition(Driver.reply(frame([0xB0, 0, 0, 0x03, 0x03, 101, 61]), model: buds) == nil)
            precondition(Driver.reply([0xB0, 0, 0, 0x02, 0x03, 53], model: buds) == nil)
        }
    }

    private static func baseStations() {
        let pro = model(0x12E0)
        let omni = model(0x2290)
        let elite = model(0x2244)
        precondition(pro.endpoint == .init(usagePage: 0xFFC0, usage: 1, interfaceNumber: 4))
        precondition(pro.query.reportID == 6 && pro.query.bytes == frame([0x06, 0xB0]))
        precondition(omni.query.reportID == 1 && omni.query.bytes == frame([0x01, 0xB0]))
        precondition(elite.query == omni.query)
        var reply = frame([0x06, 0xB0, 0, 0, 0, 0, 5, 8])
        reply[15] = 0x02
        precondition(Driver.reply(reply, model: pro) == .battery(.init(percent: 62, charging: true, precision: .quantized)))
        precondition(Driver.reply(reply, model: omni) == nil)
        reply[6] = 9
        precondition(Driver.reply(reply, model: pro) == nil)
        reply[6] = 8
        reply[15] = 0x01
        precondition(Driver.reply(reply, model: pro) == .offline)
        reply[0] = 0x01
        reply[6] = 84
        reply[14] = 0x08
        reply[15] = 0x08
        precondition(Driver.reply(reply, model: omni) == .battery(.init(percent: 84, charging: false)))
        reply[14] = 0x04
        precondition(Driver.reply(reply, model: omni) == .offline)
        reply[0] = 0x07
        precondition(Driver.reply(reply, model: omni) == nil)

        // Nova Elite live cable-charge prefix and standby link state in HaloBattery #138.
        let cableCharge = frame([0x01, 0xB0, 0, 0, 1, 0, 0x1E, 0x64, 8, 0, 2, 3, 5, 0, 8, 2, 3])
        precondition(Driver.reply(cableCharge, model: elite) == .battery(.init(percent: 30, charging: true)))
        var standby = cableCharge
        standby[14] = 4
        standby[15] = 1
        precondition(Driver.reply(standby, model: elite) == .offline)
        precondition(Driver.reply(Array(standby.prefix(15)), model: elite) == nil)
    }

    private static func classicHeadsets() throws {
        let one = model(0x12B6)
        let seven = model(0x12AD)
        let nine = model(0x12C2)
        precondition(one.endpoint == .init(usagePage: 0xFF43, usage: 0x0202, interfaceNumber: 3))
        precondition(seven.endpoint == .init(usagePage: 0xFF43, usage: 0x0202, interfaceNumber: 5))
        precondition(nine.endpoint == .init(usagePage: 0xFFC0, usage: 1, interfaceNumber: 0))
        precondition(one.query.bytes == [0x06, 0x12] && one.query.reportID == 6)
        precondition(nine.query.bytes == frame([0x20], size: 31) && nine.query.reportID == 0)
        precondition(Driver.reply(frame([0x06, 0x12, 0x03, 47], size: 8), model: one) ==
                     .battery(.init(percent: 47, charging: nil)))
        precondition(Driver.reply(frame([0x06, 0x12, 0x01, 47], size: 8), model: one) == .offline)
        precondition(Driver.reply([0x06, 0x12, 0x03, 47], model: one) == nil)
        precondition(Driver.reply([0x06, 0x18, 0], model: model(0x1260)) == .offline)
        let nineReply = frame([0xAA, 0x01, 0x01, 0x77, 0, 0, 0, 0, 0xEE], size: 32)
        precondition(Driver.reply(nineReply, model: nine) ==
                     .battery(.init(percent: 35, charging: false, precision: .quantized)))
        precondition(Driver.reply(frame([0x03, 0, 0, 0x77, 0]), model: nine) == .offline)
        precondition(Driver.reply(frame([0xAA, 0x01, 0, 0x9B, 0]), model: nine) == nil)

        var requests: [[UInt8]] = []
        let online = try Driver.read(model: seven) { query, accepts in
            requests.append(query.bytes)
            if query == .arctisSevenLink {
                return try first([[0x06, 0x18, 100], [0x06, 0x14, 0x03]], matching: accepts)
            }
            return try first([[0x06, 0x18, 101], [0x06, 0x14, 0x03], [0x06, 0x18, 0]], matching: accepts)
        }
        precondition(requests == [[0x06, 0x14], [0x06, 0x18]])
        precondition(online == .battery(.init(percent: 0, charging: nil)))
        requests.removeAll()
        let offline = try Driver.read(model: seven) { query, accepts in
            requests.append(query.bytes)
            return try first([[0x06, 0x18, 100], [0x06, 0x14, 0x01]], matching: accepts)
        }
        precondition(requests == [[0x06, 0x14]] && offline == .offline)

        let pro = model(0x1290)
        precondition(pro.endpoint == .init(usagePage: 0xFF00, usage: 1, interfaceNumber: 0))
        precondition(Driver.model(vendor: 0x1038, product: 0x1294) == nil)
        requests.removeAll()
        let proLevel = try Driver.read(model: pro) { query, accepts in
            requests.append(query.bytes)
            if query == .proWirelessLink {
                return try first([frame([0x03], size: 32), frame([0x04, 0x02], size: 32)], matching: accepts)
            }
            return try first([frame([0x04, 0x02], size: 32), frame([0x05], size: 32),
                              frame([0x03], size: 32)], matching: accepts)
        }
        precondition(requests == [frame([0x41, 0xAA], size: 31), frame([0x40, 0xAA], size: 31)])
        precondition(proLevel == .battery(.init(percent: 75, charging: nil, precision: .quantized)))
        let sample = Driver.sample(device: usbDevice(0x1290), model: pro, status: proLevel)
        precondition(sample.percentageLabel == "≈75%" && sample.detail == "protocol.chargeUnknown")

        // Earlier hardware in HaloBattery #56 uses 00 for link and 02 for the level.
        let fullPro = try Driver.read(model: pro) { query, accepts in
            let link = frame([0x04, 0], size: 32)
            if query == .proWirelessLink { return try first([link], matching: accepts) }
            return try first([link, frame([0x04, 0x02], size: 32)], matching: accepts)
        }
        precondition(fullPro == .battery(.init(percent: 100, charging: nil, precision: .quantized)))
        requests.removeAll()
        let proOff = try Driver.read(model: pro) { query, accepts in
            requests.append(query.bytes)
            return try first([frame([0x02, 0x02], size: 32)], matching: accepts)
        }
        precondition(requests == [frame([0x41, 0xAA], size: 31)] && proOff == .offline)
    }

    private static func model(_ pid: Int) -> Driver.Model { Driver.model(vendor: 0x1038, product: pid)! }

    private static func usbDevice(_ pid: Int) -> VendorUSBDevice {
        VendorUSBDevice(vendor: 0x1038, product: pid, hostID: 1, productName: nil, id: "replay", connection: "USB")
    }

    private static func frame(_ prefix: [UInt8], size: Int = 64) -> [UInt8] {
        prefix + Array(repeating: 0, count: size - prefix.count)
    }

    private static func first(_ replies: [[UInt8]], matching: ([UInt8]) -> Bool) throws -> [UInt8] {
        guard let reply = replies.first(where: matching) else { throw Failure.missingReply }
        return reply
    }
}
