import Foundation

// Aerox receiver and cable protocol facts: alloyctl, rivalcfg and HaloBattery.
enum SteelSeriesBattery {
    static let endpoint = VendorHID.Endpoint(usagePage: 0xFFC0, usage: 1, interfaceNumber: 3,
                                             inputSize: 64, outputSize: 64)
    private static let rivalProName = "SteelSeries Sensei Pro / Rival Pro"

    enum Layout { case aerox, aeroxGen2, rival, rivalProStation }

    struct Model {
        let name: String
        let wired: Bool
        var layout = Layout.aerox
        var interfaceNumber = 3

        var command: UInt8 {
            switch layout {
            case .rival: 0xAA
            case .rivalProStation: 0x92
            case .aerox, .aeroxGen2: wired ? 0x92 : 0xD2
            }
        }
        var endpoint: VendorHID.Endpoint {
            switch layout {
            case .rival:
                // Rivalcfg confirms the primary vendor page and interface. Usage IDs differ by model.
                .init(usagePage: 0xFFC0, usage: nil, interfaceNumber: interfaceNumber, inputSize: 64, outputSize: 64)
            case .rivalProStation:
                // GG Web selects FFC0:0001 MAIN. Rivalcfg #294 confirms MI2 on the 1880 base station.
                .init(usagePage: 0xFFC0, usage: 1, interfaceNumber: interfaceNumber, inputSize: 64, outputSize: 64)
            case .aerox, .aeroxGen2:
                SteelSeriesBattery.endpoint
            }
        }
    }

    struct Reading: Equatable {
        let percent: Int
        let charging: Bool
        let precision: BatteryPrecision
        var full = false
    }

    enum RivalProStatus: Equatable {
        case unlinked
        case unknown
        case battery(Reading)
    }

    static func model(vendor: Int, product: Int) -> Model? {
        guard vendor == 0x1038 else { return nil }
        switch product {
        case 0x1838, 0x1878: return .init(name: "SteelSeries Aerox 3 Wireless", wired: false)
        case 0x183A, 0x187A: return .init(name: "SteelSeries Aerox 3 Wireless", wired: true)
        case 0x1890, 0x1892:
            return .init(name: "SteelSeries Aerox 3 Wireless Gen 2", wired: product == 0x1892, layout: .aeroxGen2)
        case 0x1830: return .init(name: "SteelSeries Rival 3 Wireless", wired: false, layout: .rival)
        case 0x1872: return .init(name: "SteelSeries Rival 3 Wireless Gen 2", wired: false, layout: .rival)
        case 0x1726, 0x172B:
            return .init(name: "SteelSeries Rival 650 Wireless", wired: product == 0x172B,
                         layout: .rival, interfaceNumber: 0)
        case 0x1852, 0x185C, 0x1860: return .init(name: "SteelSeries Aerox 5 Wireless", wired: false)
        case 0x1854, 0x185E, 0x1862: return .init(name: "SteelSeries Aerox 5 Wireless", wired: true)
        case 0x1858, 0x1874: return .init(name: "SteelSeries Aerox 9 Wireless", wired: false)
        case 0x185A, 0x1876: return .init(name: "SteelSeries Aerox 9 Wireless", wired: true)
        case 0x1840, 0x1842: return .init(name: "SteelSeries Prime Wireless", wired: product == 0x1842)
        case 0x1848, 0x184A: return .init(name: "SteelSeries Prime Mini Wireless", wired: product == 0x184A)
        case 0x1880:
            return .init(name: rivalProName, wired: false,
                         layout: .rivalProStation, interfaceNumber: 2)
        default: return nil
        }
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        if device.vendor == 0x1038, device.product == 0x1882 {
            return [rivalProSample(device: device, name: rivalProName, reading: nil, detail: "protocol.noReading")]
        }
        guard let model = model(vendor: device.vendor, product: device.product) else { return nil }
        if model.layout == .rivalProStation { return [rivalProSample(device: device, model: model)] }
        let reading: Reading?
        let detail: String
        do {
            reading = try VendorHID.withSession(device: device, endpoint: model.endpoint) { session in
                func readReport() throws -> Reading? {
                    try session.send(request(model), type: .output, reportID: 0)
                    let response = try session.receive(timeout: 0.5) { reply($0, model: model) != nil }
                    return reply(response, model: model)
                }
                let first = try readReport()
                if model.layout == .rival { return try readReport() == first ? first : nil }
                return first
            }
            if reading?.full == true {
                detail = "protocol.charged"
            } else if reading?.precision == .quantized {
                detail = "protocol.quantized"
            } else {
                detail = reading == nil ? "protocol.noReading" : "protocol.reported"
            }
        } catch {
            reading = nil
            detail = error.localizedDescription
        }
        return [DeviceSample(id: device.id, name: model.name, category: .mouse,
                             connection: model.wired ? device.connection : "2.4 GHz · " + device.connection,
                             percent: reading?.percent, detail: detail, charging: reading?.charging ?? false,
                             precision: reading?.precision)]
    }

    private static func rivalProSample(device: VendorUSBDevice, model: Model) -> DeviceSample {
        var reading: Reading?
        let detail: String
        do {
            let status = try VendorHID.withSession(device: device, endpoint: model.endpoint) { session in
                try readRivalPro(model: model) { request, accepts in
                    try session.send(request, type: .output, reportID: 0)
                    return try session.receive(timeout: 0.5, matching: accepts)
                }
            }
            switch status {
            case .unlinked: detail = "protocol.receiverUnlinked"
            case .unknown: detail = "protocol.noReading"
            case .battery(let level):
                reading = level
                detail = "protocol.reported"
            }
        } catch {
            detail = error.localizedDescription
        }
        return rivalProSample(device: device, name: model.name, reading: reading, detail: detail)
    }

    private static func rivalProSample(device: VendorUSBDevice, name: String, reading: Reading?, detail: String) -> DeviceSample {
        DeviceSample(id: device.id, name: name, category: .mouse,
                            connection: "UWB / 2.4 GHz · " + device.connection,
                            percent: reading?.percent, detail: detail, charging: false, precision: reading?.precision)
    }

    // GG Web uses unnumbered 64-byte output reports: BC asks for the mouse link, 92 for battery status.
    // https://gg.steelseries.com/dashboard/assets/index-DM8MWDSX.js
    // https://github.com/flozz/rivalcfg/pull/294
    static func readRivalPro(model: Model, exchange: ([UInt8], ([UInt8]) -> Bool) throws -> [UInt8]) throws -> RivalProStatus {
        let linkRequest = [UInt8(0xBC)] + Array(repeating: UInt8(0), count: 63)
        func isLinkReport(_ frame: [UInt8]) -> Bool {
            frame.count == 64 && frame.starts(with: [0xBC, 0]) && frame[2] <= 1
        }
        let link = try exchange(linkRequest, isLinkReport)
        guard isLinkReport(link) else { return .unknown }
        guard link[2] == 1 else { return .unlinked }

        let level = try exchange(request(model)) { frame in
            isRivalProLevel(frame) && (frame[2] <= 100 || frame[2] == 0xFF)
        }
        guard let reading = reply(level, model: model) else { return .unknown }
        return .battery(reading)
    }

    static func request(_ model: Model) -> [UInt8] {
        let prefix = model.layout == .rival ? [model.command, 1] : [model.command]
        return prefix + Array(repeating: 0, count: 64 - prefix.count)
    }

    static func reply(_ frame: [UInt8], model: Model) -> Reading? {
        if model.layout == .rival { return rivalReply(frame) }
        if model.layout == .rivalProStation {
            // Bytes 3–4 describe the spare battery in the station.
            guard isRivalProLevel(frame), frame[2] <= 100 else { return nil }
            return Reading(percent: Int(frame[2]), charging: false, precision: .reportedPercent)
        }
        guard frame.count == 64, frame[0] == model.command else { return nil }
        if model.layout == .aeroxGen2 {
            // Unlike Gen 1, Gen 2 has separate link/power and percent fields.
            guard frame[1] <= 2, frame[2] <= 100 else { return nil }
            return Reading(percent: Int(frame[2]), charging: frame[1] == 1,
                           precision: .reportedPercent, full: frame[1] == 2)
        }
        let value = Int(frame[1] & 0x7F)
        guard (1...100).contains(value) else { return nil }
        let stepped = value <= 21
        return Reading(percent: stepped ? (value - 1) * 5 : value, charging: frame[1] & 0x80 != 0,
                       precision: stepped ? .quantized : .reportedPercent)
    }

    private static func isRivalProLevel(_ frame: [UInt8]) -> Bool {
        frame.count == 64 && frame.starts(with: [0x92, 0])
    }

    private static func rivalReply(_ frame: [UInt8]) -> Reading? {
        guard frame.count == 64 || (3...4).contains(frame.count) else { return nil }
        // Two public host drivers report different echo formats. In the bare
        // three-byte version, padding and a nonzero level are necessary.
        let base = frame[0] == 0xAA ? 1 : 0
        guard frame.count >= base + 3, frame[base] <= 100, frame[base + 2] <= 1,
              base != 0 || (frame[0] > 0 && frame.dropFirst(3).allSatisfy { $0 == 0 }) else { return nil }
        return Reading(percent: Int(frame[base]), charging: frame[base + 2] == 1, precision: .reportedPercent)
    }
}
