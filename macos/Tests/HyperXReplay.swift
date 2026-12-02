import Foundation

enum HyperXReplay {
    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    static func run() throws {
        try cloudReplay()
        try cloudIIISReplay()
        try alphaReplay()
        try alpha2Replay()
        try blackShark2020Replay()
        try blackSharkV3XReplay()
        try krakenV4Replay()
        try expect(HyperXBattery.model(vendor: 0x03F0, product: 0x0ABE) == nil, "Alpha 2 audio-only interface was accepted")
        try expect(HyperXBattery.model(vendor: 0x0951, product: 0x05B7) == nil, "HyperX VID was ignored")
        try expect(RazerAudioBattery.model(vendor: 0x1532, product: 0x0555) == nil, "BlackShark V2 Pro 2023 requires switching modes")
        try expect(RazerAudioBattery.model(vendor: 0x1532, product: 0x057A) == nil, "BlackShark V3 fast polling is excluded")
        try expect(RazerAudioBattery.model(vendor: 0x1532, product: 0x1014) == nil, "PlayStation receiver requires switching modes")
        try expect(RazerAudioBattery.model(vendor: 0x03F0, product: 0x0528) == nil, "Razer VID was ignored")
        try expect(!HyperXBattery.Model.alpha2.endpoint.matches(usagePage: 0xFF13, usage: 0xFF00,
                    interfaceNumber: 0, inputSize: 64, outputSize: 64, featureSize: nil),
                   "Alpha 2 accepted the wrong interface on the station control MCU")
        try expect(!RazerAudioBattery.Model.blackSharkV3X.endpoint.matches(usagePage: 0xFF90, usage: 1,
                    interfaceNumber: 0, inputSize: 64, outputSize: 64, featureSize: 64),
                   "BlackShark V3 X accepted the other vendor collection")
    }

    private static func cloudIIISReplay() throws {
        for pid in [0x06BE, 0x02CC] {
            try expect(HyperXBattery.model(vendor: 0x03F0, product: pid) == .cloudIIIS,
                       "Cloud III S receiver was missing from the allowlist")
            try expect(HyperXBattery.model(vendor: 0x0951, product: pid) == nil,
                       "Cloud III S accepted a different vendor")
        }
        let page = 0x01C0
        let endpoint = HyperXBattery.Model.cloudIIIS.endpoint
        try expect(endpoint.matches(usagePage: page, usage: 1, interfaceNumber: 3,
                                    inputSize: 64, outputSize: 64, featureSize: nil, verifiesReports: true),
                   "Cloud III S rejected its documented collection")
        try expect(!endpoint.matches(usagePage: page, usage: 1, interfaceNumber: 3,
                                     inputSize: 64, outputSize: 64, featureSize: nil),
                   "Cloud III S accepted a collection without report proof")
        try expect(!endpoint.matches(usagePage: page, usage: 1, interfaceNumber: 0,
                                     inputSize: 64, outputSize: 64, featureSize: nil, verifiesReports: true)
                   && !endpoint.matches(usagePage: page, usage: 1, interfaceNumber: 3,
                                        inputSize: 64, outputSize: 32, featureSize: nil, verifiesReports: true)
                   && !endpoint.matches(usagePage: 0xFFC0, usage: 0x0202, interfaceNumber: 3,
                                        inputSize: 64, outputSize: 64, featureSize: nil, verifiesReports: true),
                   "Cloud III S accepted another interface or collection")
        let stinger = HyperXBattery.model(vendor: 0x03F0, product: 0x03C6)
        try expect(stinger == .stinger3 && stinger?.name == "HyperX Cloud Stinger 3 Wireless (PlayStation)"
                   && stinger?.endpoint == endpoint && HyperXBattery.model(vendor: 0x03F0, product: 0x0DC5) == nil,
                   "Stinger 3 misidentified its PlayStation and Xbox receivers")

        let header: [UInt8] = [0x0C, 0x02, 0x03, 0x01, 0]
        let link = padded(header + [0x02, 0x02], to: 64)
        let offline = padded(header + [0x02, 1], to: 64)
        // A captured 02CC response, matched to NGENUITY's 87% in HeadsetControl #486.
        let level = padded(header + [0x06, 0x57, 0x0F, 0xB0], to: 64)
        var requests: [UInt8] = []
        let reading = try HyperXBattery.read(model: .cloudIIIS) { query, accepts in
            let selector = query.request[5]
            requests.append(selector)
            try expect(query.request == padded(header + [selector], to: 64), "Cloud III S sent a non-GET report")
            let reply: [UInt8]
            switch selector {
            case 0x02:
                reply = link
            case 0x06:
                try expect(!accepts(query.request) && !accepts(Array(level.prefix(7))) && !accepts(link)
                           && !accepts(padded(header + [0x06, 101], to: 64))
                           && !accepts(padded([0x0D, 2, 3, 0, 1, 87], to: 64)),
                           "Cloud III S accepted echo, truncated, unrelated or malformed data")
                reply = level
            default:
                reply = padded(header + [0x48, 2], to: 64)
            }
            try expect(accepts(reply), "Cloud III S rejected a matching reply")
            return reply
        }
        try expect(requests == [0x02, 0x06, 0x48] && reading == .init(percent: 87, charge: .charged),
                   "Cloud III S lost the captured percentage or reported charging after full")

        requests.removeAll()
        let off = try HyperXBattery.read(model: .cloudIIIS) { query, _ in
            requests.append(query.request[5])
            return offline
        }
        try expect(off == nil && requests == [0x02], "Cloud III S queried the unplugged headset")

        let noLevel = try HyperXBattery.read(model: .cloudIIIS) { query, accepts in
            if query.request[5] == 0x02 { return link }
            try expect(query.request[5] == 0x06, "Cloud III S queried charging without a battery reading")
            let sentinel = padded(header + [0x06, 0xFF], to: 64)
            try expect(accepts(sentinel), "Cloud III S did not recognize the unavailable response")
            return sentinel
        }
        try expect(noLevel == nil, "Cloud III S showed its unavailable sentinel as battery")

        let empty = try HyperXBattery.read(model: .cloudIIIS) { query, accepts in
            switch query.request[5] {
            case 0x02: return link
            case 0x06:
                let zero = padded(header + [0x06, 0, 0x0C, 0x80], to: 64)
                try expect(accepts(zero), "Cloud III S lost a valid 0% response")
                return zero
            default: throw Failure(description: "charge timeout")
            }
        }
        try expect(empty == .init(percent: 0, charge: nil), "Cloud III S discarded battery when charge was unavailable")

        requests.removeAll()
        let stingerReading = try HyperXBattery.read(model: .stinger3) { query, accepts in
            requests.append(query.request[5])
            let compatible = padded(header + [0x06, 52, 0x0F, 0x83], to: 64)
            try expect(accepts(compatible), "Stinger 3 rejected the confirmed battery report format")
            return compatible
        }
        try expect(requests == [0x06] && stingerReading == .init(percent: 52, charge: nil),
                   "Stinger 3 used requests beyond its validated direct battery read")
    }

    private static func cloudReplay() throws {
        var sent: [[UInt8]] = []
        let result = try HyperXBattery.read(model: .cloudIICore) { query, accepts in
            sent.append(query.request)
            if query.reportID == 0x66, query.request[1] == 0x89 {
                try expect(!accepts(query.request), "Cloud II Core accepted its own battery request")
                try expect(!accepts(padded([0x66, 0x89, 0x0E, 0xD7, 101], to: 62)), "Cloud II Core accepted 101%")
                let reported = padded([0x66, 0x89, 0x0E, 0xD7, 0x30], to: 62)
                try expect(accepts(reported), "Cloud II Core did not accept the documented 48% report")
                return reported
            }
            try expect(!accepts(padded([0x66, 0x8A, 3], to: 62)), "Cloud II Core accepted an unknown charging state")
            return padded([0x66, 0x0C, 2], to: 62)
        }
        try expect(sent == [padded([0x66, 0x89], to: 62), padded([0x66, 0x8A], to: 62)], "Cloud II Core sent an unexpected command")
        try expect(result == .init(percent: 48, charge: .charged), "Cloud II Core confused full and active charging")

        let zero = try HyperXBattery.read(model: .cloudIII) { query, accepts in
            if query.request[1] == 0x8A { throw Failure(description: "missing charge reply") }
            let frame = padded([0x66, 0x0D, 1, 0, 0], to: 62)
            try expect(accepts(frame), "Cloud III rejected a valid 0% reply")
            return frame
        }
        try expect(zero == .init(percent: 0, charge: nil), "Cloud III lost a valid level after a charging timeout")
    }

    private static func alphaReplay() throws {
        var selectors: [UInt8] = []
        let reading = try HyperXBattery.read(model: .alpha) { query, accepts in
            let selector = query.request[2]
            selectors.append(selector)
            try expect(query.request == padded([0x21, 0xBB, selector], to: 31), "Alpha sent an unexpected request")
            try expect(!accepts([0x25, 0xBB, selector, 0]), "Alpha accepted an unsolicited notification")
            let value: UInt8 = selector == 0x03 ? 0 : selector == 0x0B ? 76 : 1
            let frame: [UInt8] = [0x21, 0xBB, selector, value]
            try expect(accepts(frame), "Alpha rejected a matching report")
            return frame
        }
        try expect(selectors == [0x03, 0x0B, 0x0C], "Alpha omitted the connection check")
        try expect(reading == .init(percent: 76, charge: .charging), "Alpha reported the wrong status")
        selectors.removeAll()
        let off = try HyperXBattery.read(model: .alpha) { query, _ in
            selectors.append(query.request[2])
            return [0x21, 0xBB, 0x03, 1]
        }
        try expect(off == nil && selectors == [0x03], "Alpha queried an offline headset")
    }

    private static func alpha2Replay() throws {
        var sent: [UInt8] = []
        let reading = try HyperXBattery.read(model: .alpha2) { query, accepts in
            sent.append(query.reportID)
            if query.reportID == 0x52 {
                try expect(query.request == padded([0x52, 0x01], to: 64), "Alpha 2 sent the wrong connection request")
                return padded([0x53, 0x01, 1], to: 64)
            }
            try expect(query.request == padded([0x50, 0x02], to: 64), "Alpha 2 sent the wrong battery request")
            try expect(!accepts(padded([0x61, 0x02, 67, 1], to: 64)), "Alpha 2 accepted the audio-settings report")
            try expect(!accepts(padded([0x51, 0x02, 101, 1], to: 64)), "Alpha 2 accepted an out-of-range value")
            return padded([0x51, 0x02, 67, 0, 0x1A, 0, 0x80, 0x0E], to: 64)
        }
        try expect(sent == [0x52, 0x50] && reading == .init(percent: 67, charge: .battery),
                   "Alpha 2 mistook the voltage byte for charging")
    }

    private static func blackShark2020Replay() throws {
        let prefix: [UInt8] = [0xFF, 0x0F, 0x05, 0xFE, 0x12, 0x04, 0x1F, 0x08, 0x05]
        let levels: [(UInt8, UInt8, Int?, HyperXBattery.Charge)] = [
            (1, 80, 80, .battery), (9, 80, nil, .charging), (6, 100, 100, .charged)
        ]
        for (state, report, percent, charge) in levels {
            let sample = try RazerAudioBattery.read(model: .blackShark2020, transaction: 0) { query, accepts in
                try expect(query.request == padded([0xFF, 0x0A, 0, 0xFD, 4, 0x12, 0xF1, 2, 5], to: 64),
                           "BlackShark V2 Pro request differs from the documented GET")
                let reply = padded(prefix + [3, 5, state, 0x0E, 0xC0, report], to: 64)
                var stale = reply
                stale[1] = 0x01
                stale[2] = 0
                try expect(!accepts(stale) && !accepts(query.request), "BlackShark V2 Pro accepted stale data or echo")
                try expect(accepts(reply), "BlackShark V2 Pro rejected the current feature report")
                return reply
            }
            try expect(sample == .init(percent: percent, charge: charge, precision: .quantized),
                       "BlackShark V2 Pro didn't preserve the battery gauge semantics")
        }
    }

    private static func blackSharkV3XReplay() throws {
        var requests = 0
        let sample = try RazerAudioBattery.read(model: .blackSharkV3X, transaction: 0x41) { query, accepts in
            requests += 1
            let level = query.request[8] == 0x80
            try expect(query.reportID == 0x07 && query.request[2] == (level ? 0x41 : 0x42)
                       && query.request[62] == (level ? 0x85 : 0x81), "BlackShark V3 X built the wrong battery report")
            var reply = query.request
            reply[1] = 0x02
            reply[10] = level ? 73 : 1
            reply[62] = reply[3...60].reduce(0, ^)
            var other = reply
            other[2] ^= 1
            try expect(!accepts(other), "BlackShark V3 X reused a previous transaction")
            other = reply
            other[62] ^= 1
            try expect(!accepts(other) && !accepts(query.request), "BlackShark V3 X accepted a corrupt report or echo")
            try expect(accepts(reply), "BlackShark V3 X did not accept a valid reply")
            return reply
        }
        try expect(requests == 2 && sample == .init(percent: 73, charge: .charging, precision: .reportedPercent),
                   "BlackShark V3 X misreported the sample")
    }

    private static func krakenV4Replay() throws {
        let sample = try RazerAudioBattery.read(model: .krakenV4, transaction: 0) { query, accepts in
            if query.request[10] == 0x2A { return nil }
            try expect(query.request[62] == 0xC7 && query.request[9] == 0x80,
                       "Kraken V4 sent a non-matching read command")
            var reply = padded([2, 2, 0x60, 0, 0, 0, 5, 0, 0x80, 0x80, 0x21, 1, 1, 44], to: 64)
            reply[62] = 0x6A
            try expect(accepts(reply), "Kraken V4 rejected the captured 44% reply")
            reply[11] = 2
            reply[62] = reply[1..<62].reduce(0, ^)
            try expect(!accepts(reply), "Kraken V4 accepted an unsolicited event")
            reply[11] = 1
            reply[62] = 0x6A
            return reply
        }
        try expect(sample == .init(percent: 44, charge: nil, precision: .reportedPercent),
                   "Kraken V4 lost or mislabelled the battery level on a charging timeout")
    }

    private static func padded(_ head: [UInt8], to length: Int) -> [UInt8] {
        head + Array(repeating: 0, count: length - head.count)
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw Failure(description: message) }
    }
}
