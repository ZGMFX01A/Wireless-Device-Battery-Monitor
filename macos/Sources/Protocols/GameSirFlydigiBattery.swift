import Foundation

// Protocol facts are from the published hardware traces and upstream-compatible drivers:
// https://github.com/uiltonlopes/flydigi-space-station-mac/issues/1
// https://github.com/RafaelDiasCampos/ApexSenseBridge-Linux/wiki/Controller-Protocol
// https://github.com/mkaliaha/openflydigi/blob/main/docs/findings-steam.md
// https://github.com/libsdl-org/SDL/blob/main/src/joystick/hidapi/SDL_hidapi_flydigi.c
// https://github.com/WWWyyy452/GamesirBatteryTray/blob/main/GamesirBatteryTray/GameSirDevice.cs
// https://github.com/AJAY0406/Gamesir-Nova-2-Lite-Battery-Detection/blob/main/src/NovaBattery/NovaBatteryReader.cs
// https://github.com/vdemonchy/cyclone2-linux/blob/main/docs/protocol.md
// https://github.com/broroeror/gamesir-linux-tools/blob/main/docs/RESEARCH.md
// https://github.com/maoleng/Wireless-Device-Battery-Monitor/blob/main/src/drivers/gamesir.cpp
enum GameSirFlydigiBattery {
    enum Model: String {
        case vader5Pro = "Flydigi Vader 5 Pro"
        case apex5 = "Flydigi Apex 5"
        case novaReceiver = "GameSir Nova"
        case nova2Lite = "GameSir Nova 2 Lite"
        case cyclone2 = "GameSir Cyclone 2"

        var endpoint: VendorHID.Endpoint {
            switch self {
            case .vader5Pro, .apex5:
                return .init(usagePage: 0xFFA0, usage: 1, interfaceNumber: 2, inputSize: 32, outputSize: 32)
            case .novaReceiver, .nova2Lite:
                return .init(usagePage: 0xFF7A, usage: nil, interfaceNumber: 2, inputSize: 64, outputSize: 64)
            case .cyclone2:
                return .init(usagePage: 0xFFF0, usage: 0x0040, interfaceNumber: 1, inputSize: 64, outputSize: 64)
            }
        }

        var requestID: UInt8 { self == .apex5 ? 0x03 : 0 }

        var precision: BatteryPrecision {
            self == .vader5Pro || self == .apex5 ? .quantized : .reportedPercent
        }

        var acceptsFlydigiType: Set<UInt8> {
            switch self {
            case .vader5Pro: [130]
            case .apex5: [128, 129, 133, 134, 135, 136]
            default: []
            }
        }
    }

    enum ChargeState: Equatable {
        case battery, charging, full, usbPower, unknown
    }

    struct Reading: Equatable {
        let percent: Int?
        let state: ChargeState
    }

    static func model(vendor: Int, product: Int) -> Model? {
        switch (vendor, product) {
        case (0x37D7, 0x2401): return .vader5Pro
        case (0x37D7, 0x2501): return .apex5
        case (0x3537, 0x1098): return .novaReceiver
        case (0x3537, 0x100F): return .nova2Lite
        case (0x3537, 0x100B), (0x3537, 0x1053): return .cyclone2
        default: return nil
        }
    }

    static func request(for model: Model) -> [UInt8]? {
        switch model {
        case .vader5Pro, .apex5:
            // GetInfo; the request needs neither architecture negotiation nor controller takeover.
            let id: [UInt8] = model == .apex5 ? [model.requestID] : []
            let prefix = id + [0x5A, 0xA5, 0x01, 0x02, 0x03]
            return prefix + Array(repeating: 0, count: 32 - prefix.count)
        case .novaReceiver, .nova2Lite:
            return [0x01, 0x01] + Array(repeating: 0, count: 62)
        case .cyclone2:
            // A vendor command would start the controller's high-rate state stream.
            return nil
        }
    }

    static func decode(_ report: [UInt8], model: Model) -> Reading? {
        switch model {
        case .vader5Pro, .apex5:
            return flydigiReply(report, model: model)
        case .novaReceiver, .nova2Lite:
            guard report.count == 64, report.first == 0x01,
                  report[1...11].contains(where: { $0 != 0 }) else { return nil }
            if report[18] == 0xFF { return Reading(percent: nil, state: .charging) }
            return report[18] <= 100 ? Reading(percent: Int(report[18]), state: .battery) : nil
        case .cyclone2:
            guard report.count == 64, report.first == 0x12, report[36] <= 100,
                  report[1...4].contains(where: { $0 != 0 }) else { return nil }
            let state: ChargeState
            switch report[35] {
            case 0: state = .battery
            case 1, 2: state = .usbPower
            default: state = .unknown
            }
            return Reading(percent: Int(report[36]), state: state)
        }
    }

    private static func flydigiReply(_ report: [UInt8], model: Model) -> Reading? {
        guard report.count == 32 else { return nil }
        let offset = model == .apex5 ? 1 : 0
        if model == .apex5 && report[0] != 0x04 { return nil }
        guard report[offset..<(offset + 5)] == [0x5A, 0xA5, 0x01, 0x01, 0x00],
              model.acceptsFlydigiType.contains(report[offset + 5]) else { return nil }
        // The trailing additive checksum is verified by the Vader wire capture.
        if model == .vader5Pro && report[2..<31].reduce(0, &+) != report[31] { return nil }
        let status = report[offset + 11]
        let level = Int(status & 0x0F)
        guard level <= 5 else { return nil }
        switch status >> 4 {
        case 0: return Reading(percent: level * 20, state: .battery)
        case 1: return Reading(percent: level * 20, state: .charging)
        case 2: return Reading(percent: 100, state: .full)
        default: return nil
        }
    }

    static func usbSample(for device: VendorUSBDevice) -> DeviceSample? {
        guard let model = model(vendor: device.vendor, product: device.product) else { return nil }
        var reading: Reading?
        let detail: String
        do {
            reading = try VendorHID.withSession(device: device, endpoint: model.endpoint) { session in
                let query = request(for: model)
                if let query { try session.send(query, type: .output, reportID: model.requestID) }
                let report = try session.receive(timeout: query == nil ? 0.2 : 0.6) {
                    decode($0, model: model) != nil
                }
                return decode(report, model: model)
            }
            switch reading?.state {
            case .charging: detail = "protocol.charging"
            case .full: detail = "protocol.charged"
            case .usbPower: detail = "protocol.usbPower"
            case .unknown: detail = "protocol.chargeUnknown"
            case .battery: detail = model.precision == .quantized ? "protocol.quantized" : "protocol.reported"
            case nil: detail = "protocol.noReading"
            }
        } catch {
            detail = error.localizedDescription
        }
        let connection = model == .novaReceiver ? "2.4 GHz · " + device.connection : device.connection
        return DeviceSample(id: device.id, name: model.rawValue, category: .gamepad, connection: connection,
                            percent: reading?.percent, detail: detail, charging: reading?.state == .charging,
                            precision: reading?.percent == nil ? nil : model.precision)
    }
}
