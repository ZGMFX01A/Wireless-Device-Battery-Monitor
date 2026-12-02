import Foundation

enum CompXReplay {
    static func run() throws {
        let report = CompXBattery.request(.power)
        precondition(report.count == 17 && report[0..<2] == [8, 4] && report[16] == 0x49)
        precondition(CompXBattery.request(.link)[16] == 0x4A)
        precondition(CompXBattery.model(vendor: 0x391D, product: 0x1005)?.wired == true)
        precondition(CompXBattery.model(vendor: 0x391D, product: 0x1A05)?.wired == false)
        precondition(CompXBattery.model(vendor: 0x391D, product: 0x1A03) == nil)
        for (receiver, cable) in [(0xF57C, 0xF57D), (0xF508, 0xF507), (0xFB44, 0xFB43)] {
            precondition(CompXBattery.model(vendor: 0x3554, product: receiver)?.wired == false)
            precondition(CompXBattery.model(vendor: 0x3554, product: cable)?.wired == true)
            precondition(CompXBattery.model(vendor: 0x05AC, product: receiver) == nil)
        }
        precondition(CompXBattery.model(vendor: 0x3554, product: 0xF509)?.wired == false)
        precondition(CompXBattery.model(vendor: 0x3554, product: 0xF5D5)?.name == "CompX 2.4 GHz Mouse")

        // Scyrox F5F7 captured by HaloBattery: 90% at 4076 mV.
        let captured = frame([8, 4, 0, 0, 0, 0, 90, 0, 0x0F, 0xEC])
        var commands: [CompXBattery.Command] = []
        let reading = try CompXBattery.read(wired: false) { command, accepts in
            commands.append(command)
            precondition(!accepts(CompXBattery.request(command)))
            if command == .link {
                let active = frame([8, 3, 0, 0, 0, 1, 1])
                precondition(accepts(active))
                return active
            }
            precondition(!accepts(frame([8, 4, 0, 0, 0, 0, 101, 0, 0x0F, 0xEC])))
            precondition(!accepts(frame([8, 4, 0, 0, 0, 0, 99, 2, 0x0F, 0xEC])))
            precondition(!accepts(Array(captured.dropLast())))
            var wrongChecksum = captured
            wrongChecksum[8] ^= 1
            precondition(!accepts(wrongChecksum) && accepts(captured))
            return captured
        }
        precondition(commands == [.link, .power] && reading == .init(percent: 90, onUSBPower: false))
        let noDevice = try CompXBattery.read(wired: false) { command, accepts in
            precondition(command == .link, "Do not ask a disconnected receiver for a cached level")
            let inactive = frame([8, 3, 0, 0, 0, 1, 0])
            precondition(accepts(inactive))
            return inactive
        }
        precondition(noDevice == nil)
        let empty = try CompXBattery.read(wired: true) { command, accepts in
            precondition(command == .power)
            let response = frame([8, 4, 0, 0, 0, 0, 0, 1, 0x0C, 0x2A])
            precondition(accepts(response))
            return response
        }
        precondition(empty == .init(percent: 0, onUSBPower: true))
        print("PASS CompX report 08 link, battery, checksum, echo and offline handling")
    }

    private static func frame(_ fields: [UInt8]) -> [UInt8] {
        let payload = fields + [UInt8](repeating: 0, count: 16 - fields.count)
        return payload + [0x55 &- payload.reduce(0, &+)]
    }
}
