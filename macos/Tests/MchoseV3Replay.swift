import Foundation

enum MchoseV3Replay {
    static func run() throws {
        let expected = [UInt8]([0x4D, 1, 1, 0, 0, 9, 0, 0, 8]) + Array(repeating: 0, count: 55)
        // Upstream hardware sample #276, with idle transport padding restored.
        let frame: [UInt8] = [
            0x4D, 1, 1, 16, 0, 9, 0, 0, 0x37, 0x38, 0x26, 0x40, 4, 0, 0, 0, 0, 0x10, 2, 0,
            42, 0, 8, 0xE4, 0xA1
        ] + Array(repeating: 0, count: 39)
        let status = try MchoseV3Battery.read { bytes, accepts in
            precondition(bytes == expected && accepts(frame))
            return frame
        }
        precondition(status == .init(percent: 42, charging: false))
        precondition(MchoseV3Battery.decode(expected) == nil)
        precondition(MchoseV3Battery.decode(Array(frame.prefix(41))) == nil)
        precondition(MchoseV3Battery.decode(frame + [0]) == nil)
        var changed = frame
        changed[24] ^= 1
        precondition(MchoseV3Battery.decode(changed) == nil)
        func updated(_ value: UInt8, at index: Int) -> [UInt8] {
            var changed = frame
            changed[index] = value
            changed[24] = changed[2..<24].reduce(0, ^)
            return changed
        }
        precondition(MchoseV3Battery.decode(updated(1, at: 19)) == .init(percent: 42, charging: true))
        precondition(MchoseV3Battery.decode(updated(0, at: 18)) == nil)
        precondition(MchoseV3Battery.decode(updated(101, at: 20)) == nil)
        precondition(MchoseV3Battery.decode(updated(0, at: 20)) == .init(percent: 0, charging: false))
        precondition(MchoseV3Battery.decode(updated(6, at: 5)) == nil)

        func name(_ vendor: Int, _ product: Int, _ label: String?) -> String? {
            MchoseV3Battery.name(for: .init(vendor: vendor, product: product, hostID: 1,
                                           productName: label, id: "test", connection: "USB"))
        }
        precondition(name(0x3837, 0x1014, "MCHOSE A7 V3 Ultra+") == "MCHOSE A7 V3 Ultra+")
        precondition(name(0x3837, 0x1018, "MCHOSE A7 V3") == "MCHOSE A7 V3")
        precondition(name(0x3837, 0x1014, "MCHOSE K7 V2 Ultra+") == "MCHOSE K7 V2 Ultra+")
        precondition(name(0x3837, 0x1018, "MCHOSE A5 V3 Pro") == "MCHOSE A5 V3 Pro")
        precondition(name(0x3837, 0x1014, "MCHOSE A5 V3 Ultra") == "MCHOSE A5 V3 Ultra")
        precondition(name(0x3837, 0x1018, "MCHOSE K7 V2 Pro") == "MCHOSE K7 V2 Pro")
        precondition(name(0x3837, 0x4035, "MCHOSE A5 V3 Pro") == nil)
        precondition(name(0x3837, 0x1012, "MCHOSE K7 V2 Pro") == nil)
        precondition(name(0x3837, 0x1018, "MCHOSE A5 V3") == nil)
        precondition(name(0x3837, 0x1018, "MCHOSE K7 V2") == nil)
        precondition(name(0x3837, 0x1014, nil) == nil)
        precondition(name(0x3837, 0x600A, "MCHOSE A7 V3 Ultra+") == nil)
        precondition(!MchoseV3Battery.endpoint.matches(usagePage: 0xFF0B, usage: 0xC4, interfaceNumber: 2,
                                                       inputSize: 64, outputSize: 64, featureSize: nil))
        // Model-code fixtures derive from M HUB's table and the A7 capture layout.
        func pairedFrame(_ product: UInt16, link: UInt8 = 2) -> [UInt8] {
            var data = frame
            data[10] = UInt8(truncatingIfNeeded: product)
            data[11] = UInt8(product >> 8)
            data[18] = link
            data[24] = data[2..<24].reduce(0, ^)
            return data
        }
        let a5Pro = pairedFrame(0x4035)
        let a5Ultra = pairedFrame(0x4042)
        let k7Pro = pairedFrame(0x403B)
        let k7UltraPlus = pairedFrame(0x4028)
        precondition(MchoseV3Battery.decode(a5Pro, model: "MCHOSE A5 V3 Pro") == status)
        precondition(MchoseV3Battery.decode(a5Ultra, model: "MCHOSE A5 V3 Ultra") == status)
        precondition(MchoseV3Battery.decode(k7Pro, model: "MCHOSE K7 V2 Pro") == status)
        precondition(MchoseV3Battery.decode(k7UltraPlus, model: "MCHOSE K7 V2 Ultra+") == status)
        precondition(MchoseV3Battery.decode(k7Pro, model: "MCHOSE K7 V2 Pro+") == nil)
        precondition(MchoseV3Battery.decode(k7UltraPlus, model: "MCHOSE A5 V3 Ultra") == nil)
        precondition(MchoseV3Battery.decode(pairedFrame(0x403B, link: 1), model: "MCHOSE K7 V2 Pro") == nil)
        precondition(MchoseV3Battery.decode(pairedFrame(0x403B, link: 0), model: "MCHOSE K7 V2 Pro") == nil)
        var noChecksum = k7Pro
        noChecksum[2] = 0
        precondition(MchoseV3Battery.decode(noChecksum, model: "MCHOSE K7 V2 Pro") == nil)
        let scopedReading = try MchoseV3Battery.read(model: "MCHOSE K7 V2 Pro") { bytes, accepts in
            precondition(bytes == expected && !accepts(a5Pro) && accepts(k7Pro))
            return k7Pro
        }
        precondition(scopedReading == status)
        print("PASS MCHOSE A7 V3 capture and A5 V3/K7 V2 exact-name and paired-code fixtures")
    }
}
