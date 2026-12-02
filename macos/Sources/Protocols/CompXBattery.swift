import Foundation

// Report 08 wire facts: HaloBattery, BrimDeck, and BatteryHub hardware reports.
enum CompXBattery {
    struct Model {
        let name: String
        let wired: Bool
    }

    enum Command: UInt8 { case link = 3, power = 4 }

    struct Reading: Equatable {
        let percent: Int
        let onUSBPower: Bool
    }

    static let endpoint = VendorHID.Endpoint(usagePage: 0xFF02, usage: 2, interfaceNumber: 1,
                                             inputSize: 17, outputSize: 17)

    static func model(vendor: Int, product: Int) -> Model? {
        switch (vendor, product) {
        case (0x3554, 0xFB5A): .init(name: "Red Square Kiro 1K", wired: false)
        case (0x3554, 0xFB49): .init(name: "VGN DragonFly F2 Ultra+", wired: false)
        case (0x3554, 0xFB3E): .init(name: "VGN DragonFly F2 Pro Max", wired: false)
        case (0x391D, 0x1A05): .init(name: "VGN Dragonfly 3 Master+", wired: false)
        case (0x391D, 0x1005): .init(name: "VGN Dragonfly 3 Master+", wired: true)
        case (0x3554, 0xF5F7): .init(name: "Scyrox V6 / V8", wired: false)
        case (0x3554, 0xF5F6): .init(name: "Scyrox V6 / V8", wired: true)
        case (0x3554, 0xF50D): .init(name: "LAMZU Mouse", wired: false)
        case (0x3554, 0xF5DF), (0x3554, 0xF5DC): .init(name: "Cougar Revenger Pro", wired: false)
        case (0x3554, 0xF5DE): .init(name: "Cougar Revenger Pro", wired: true)
        case (0x3554, 0xF505): .init(name: "VGN Dragonfly 4K", wired: false)
        case (0x3554, 0xF5D5): .init(name: "CompX 2.4 GHz Mouse", wired: false)
        case (0x3554, 0xF55E): .init(name: "Redragon M991", wired: true)
        case (0x3554, 0xF57C): .init(name: "KYSONA M600", wired: false)
        case (0x3554, 0xF57D): .init(name: "KYSONA M600", wired: true)
        case (0x3554, 0xF508), (0x3554, 0xF509): .init(name: "Pulsar Wireless Mouse", wired: false)
        case (0x3554, 0xF507): .init(name: "Pulsar Wireless Mouse", wired: true)
        case (0x3554, 0xFB44): .init(name: "Attack Shark R11 Ultra", wired: false)
        case (0x3554, 0xFB43): .init(name: "Attack Shark R11 Ultra", wired: true)
        case (0x3554, 0xF50F): .init(name: "LAMZU Thorn / Atlantis Pro", wired: true)
        case (0x3554, 0xF510): .init(name: "LAMZU Thorn", wired: false)
        case (0x3554, 0xF575): .init(name: "GravaStar Mercury X", wired: false)
        case (0x3554, 0xF5CC): .init(name: "Force One Phantom PRO", wired: false)
        case (0x3554, 0xF5CA): .init(name: "Force One Phantom PRO", wired: true)
        case (0x373B, 0x101B): .init(name: "ATK 8K Mouse", wired: false)
        case (0x373B, 0x10C9): .init(name: "ATK A9 SE / VXE R1 Nearlink", wired: false)
        case (0x3770, 0x0300): .init(name: "Hitscan Hyperlight", wired: false)
        case (0x1B1C, 0x2B2A): .init(name: "Corsair Sabre v2 Pro Ultralight", wired: false)
        default: nil
        }
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard let model = model(vendor: device.vendor, product: device.product) else { return nil }
        var reading: Reading?
        let detail: String
        do {
            reading = try VendorHID.withSession(device: device, endpoint: endpoint) { session in
                try read(wired: model.wired) { command, matches in
                    try session.send(request(command), type: .output, reportID: 8)
                    return try session.receive(timeout: 0.3, matching: matches)
                }
            }
            detail = reading.map { $0.onUSBPower ? "protocol.usbPower" : "protocol.reported" }
                ?? "protocol.receiverUnlinked"
        } catch {
            detail = error.localizedDescription
        }
        let connection = model.wired ? device.connection : "2.4 GHz · " + device.connection
        return [DeviceSample(id: device.id, name: model.name, category: .mouse, connection: connection,
                             percent: reading?.percent, detail: detail, charging: reading?.onUSBPower ?? false,
                             precision: reading == nil ? nil : .reportedPercent)]
    }

    static func read(wired: Bool, exchange: (Command, ([UInt8]) -> Bool) throws -> [UInt8]) throws -> Reading? {
        if !wired {
            // A linked status is needed before using a receiver's possibly cached power reply.
            let status = try exchange(.link) { link($0) != nil }
            guard link(status) == true else { return nil }
        }
        let power = try exchange(.power) { level($0) != nil }
        return level(power)
    }

    static func request(_ command: Command) -> [UInt8] {
        let fields = [UInt8(8), command.rawValue] + Array(repeating: UInt8(0), count: 14)
        return fields + [0x55 &- fields.reduce(0, &+)]
    }

    private static func valid(_ report: [UInt8], command: Command) -> Bool {
        report.count == 17 && report[0] == 8 && report[1] == command.rawValue
            && report.reduce(0, &+) == 0x55 && report[2..<16].contains { $0 != 0 }
    }

    private static func link(_ report: [UInt8]) -> Bool? {
        guard valid(report, command: .link), report[6] <= 1 else { return nil }
        return report[6] == 1
    }

    private static func level(_ report: [UInt8]) -> Reading? {
        guard valid(report, command: .power), report[6] <= 100, report[7] <= 1 else { return nil }
        return Reading(percent: Int(report[6]), onUSBPower: report[7] == 1)
    }
}
