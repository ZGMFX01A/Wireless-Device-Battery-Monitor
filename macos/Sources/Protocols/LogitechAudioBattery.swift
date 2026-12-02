import Foundation
import IOKit.hid

// The Holtek receiver's USB report framing was observed by portyporty
// (g435-battery-percentage, 2784e1b) and DsGrilo (G435-Battery-app, 3bcb6a9).
// DsGrilo's read path confirms that the headset OTA query needs no mode change
// when the receiver already reports remote mode. Keep only those GET operations.
enum LogitechAudioBattery {
    enum Route: Equatable {
        case holtek, realtek, centurion(CenturionModel)

        var endpoint: VendorHID.Endpoint? {
            switch self {
            case .holtek: .init(usagePage: 0xFF00, usage: 0x0001, inputSize: 64, outputSize: 64)
            case .realtek: nil
            case .centurion(let model): model.endpoint
            }
        }
    }

    enum Query: Equatable {
        case link, mode, battery

        var timeout: TimeInterval {
            switch self {
            case .link, .mode: 0.4
            case .battery: 0.65
            }
        }

        func report(sequence: UInt8) -> [UInt8] {
            let message: [UInt8]
            switch self {
            case .link: message = [0x0E, sequence, 1, 0xE6]
            case .mode: message = [0x0E, sequence, 1, 0xE0]
            case .battery: message = [0x06, sequence, 1, 0, 0x31]
            }

            let body: [UInt8] = [0x50, 0x41] + message
            var report: [UInt8] = [0x80, UInt8(body.count), 0, 0] + body
            report += Array(repeating: 0, count: 64 - report.count)
            let checksum = report.reduce(UInt16(0)) { crc, byte in
                (0..<8).reduce(crc ^ (UInt16(byte) << 8)) { value, _ in
                    let next = value &<< 1
                    return value & 0x8000 == 0 ? next : next ^ 0x1021
                }
            }
            report[2] = UInt8(truncatingIfNeeded: checksum)
            report[3] = UInt8(checksum >> 8)
            return report
        }

        func read(_ report: [UInt8], sequence: UInt8) -> Int? {
            guard report.count == 64 else { return nil }
            let end = Int(report[0]) + 1
            guard end <= report.count else { return nil }
            var offset = 1
            var result: Int?
            while offset < end {
                let data = offset + 10
                guard data <= end, report[offset] == 0x50, report[offset + 1] == 0x49 else { return nil }
                let length = Int(report[offset + 8]) | Int(report[offset + 9]) << 8
                guard data + length <= end else { return nil }
                let value = decode(report, data: data, length: length, sequence: sequence)
                if let value {
                    if let result, result != value { return nil }
                    result = value
                }
                offset = data + length
            }
            return result
        }

        private func decode(_ report: [UInt8], data: Int, length: Int, sequence: UInt8) -> Int? {
            switch self {
            case .link:
                guard length >= 2, report[data] == 0xE6 else { return nil }
                return Int(report[data + 1])
            case .mode:
                guard length >= 2, report[data] == 0xE0 else { return nil }
                return Int(report[data + 1])
            case .battery:
                guard length >= 5, report[data] == 0x06, report[data + 1] == sequence | 0x80,
                      report[data + 2] == 0 else { return nil }
                let millivolts = Int(report[data + 3]) | Int(report[data + 4]) << 8
                return (2500...4500).contains(millivolts) ? millivolts : nil
            }
        }
    }

    enum Result: Equatable {
        case voltage(Int)
        case unavailable(String)
    }

    // Wire format cross-checked against BatteryTray (MIT) and these original owner captures:
    // https://github.com/PyFlat/Device-Battery-Info/blob/main/AGENTS.md (PRO X 2)
    // https://github.com/Sapd/HeadsetControl/pull/592 (G522)
    // https://github.com/Sapd/HeadsetControl/pull/618 (PRO X 3)
    // https://github.com/Sapd/HeadsetControl/pull/641 (A20 X)
    // https://github.com/symNistaken/TaskbarVitals/blob/main/src/drivers/logitech_g735.cpp (G735)
    struct CenturionModel: Equatable {
        let name: String
        let framing: CenturionFraming
        let interfaceNumber: Int?
        let receiver: Bool

        var endpoint: VendorHID.Endpoint {
            .init(usagePage: framing == .f2 ? 0xFF03 : 0xFFA0, usage: 1, interfaceNumber: interfaceNumber,
                  inputSize: framing.size, outputSize: framing.size)
        }
    }

    enum CenturionFraming: Equatable {
        case report51, addressed50, f2

        var reportID: UInt8 {
            switch self {
            case .report51: 0x51
            case .addressed50: 0x50
            case .f2: 0xF2
            }
        }

        var size: Int { self == .f2 ? 271 : 64 }

        private var prefix: [UInt8] { self == .addressed50 ? [reportID, 0x23] : [reportID] }

        func report(for message: [UInt8]) -> [UInt8] {
            let header: [UInt8]
            switch self {
            case .f2:
                header = [reportID, 1, 5, 0x1E, 0xFA, 0x82, 0x40, 0xCE, 0, 0, 0, 0x20, 0, 0, 0, 0]
            case .report51, .addressed50:
                header = prefix + [UInt8(message.count + 1), 0]
            }
            return header + message + Array(repeating: 0, count: size - header.count - message.count)
        }

        func message(in report: [UInt8]) -> ArraySlice<UInt8>? {
            guard report.count == size else { return nil }
            switch self {
            case .f2:
                // A capture shows this incoming envelope. Offset 11 varies with the payload length.
                guard report.starts(with: [reportID, 0, 0, 0x0C, 0x1E, 0x82, 0x40, 0, 0, reportID, 0]),
                      report[12..<16].allSatisfy({ $0 == 0 }) else { return nil }
                return report[16...]
            case .report51, .addressed50:
                guard report.starts(with: prefix), report[prefix.count + 1] == 0 else { return nil }
                let length = Int(report[prefix.count])
                let end = prefix.count + 1 + length
                guard length >= 3, end <= report.count else { return nil }
                return report[(prefix.count + 2)..<end]
            }
        }
    }

    enum CenturionGET: Equatable {
        case bridgeIndex
        case batteryIndex(bridge: UInt8?)
        case status(index: UInt8, bridge: UInt8?)

        var index: UInt8 {
            if case .status(let index, _) = self { return index }
            return 0
        }

        var bridge: UInt8? {
            switch self {
            case .bridgeIndex: nil
            case .batteryIndex(let bridge), .status(_, let bridge): bridge
            }
        }

        var payload: [UInt8] {
            switch self {
            case .bridgeIndex: [0, 3]
            case .batteryIndex: [1, 4]
            case .status: []
            }
        }
    }

    enum CenturionReply: Equatable {
        case data([UInt8]), refused, unlinked
    }

    struct CenturionExchange {
        let query: CenturionGET
        let framing: CenturionFraming
        let softwareID: UInt8

        var report: [UInt8] {
            let message = [query.index, softwareID] + query.payload
            guard let bridge = query.bridge else { return framing.report(for: message) }
            return framing.report(for: [bridge, 0x10 | softwareID, 0, UInt8(message.count + 1), 0] + message)
        }

        func reply(_ report: [UInt8]) -> CenturionReply? {
            guard let message = framing.message(in: report) else { return nil }
            if let bridge = query.bridge { return bridgedReply(message, bridge: bridge) }
            if message.count >= 4, message.starts(with: [0xFF, query.index, softwareID]) { return .refused }
            return data(message, header: [query.index, softwareID])
        }

        private func bridgedReply(_ message: ArraySlice<UInt8>, bridge: UInt8) -> CenturionReply? {
            if message.count >= 4, message.starts(with: [0xFF, bridge, 0x10 | softwareID]) { return .refused }
            if message.starts(with: [bridge, 0, 0, 0]) { return .unlinked }
            // A bridge ACK has our software ID but carries no headset data. Only the status event can answer.
            guard message.count >= 7, message.starts(with: [bridge, 0x10, 0]) else { return nil }
            let body = message.dropFirst(4)
            let declared = Int(message[message.startIndex + 3])
            guard declared == body.count else { return nil }
            if body.count >= 5, body.starts(with: [0, 0xFF, query.index, softwareID]) { return .refused }
            return data(body, header: [0, query.index, softwareID])
        }

        private func data(_ message: ArraySlice<UInt8>, header: [UInt8]) -> CenturionReply? {
            let parameters = message.dropFirst(header.count)
            guard message.starts(with: header), parameters.count >= 3 else { return nil }
            return .data(Array(parameters.prefix(3)))
        }
    }

    enum CenturionResult: Equatable {
        case level(Int, state: UInt8)
        case unavailable(String)
    }

    static func route(vendor: Int, product: Int) -> Route? {
        guard vendor == 0x046D else { return nil }
        switch product {
        case 0x0ADF: return .holtek
        case 0x0ACB: return .realtek
        case 0x0AF7:
            return .centurion(.init(name: "Logitech G PRO X 2 LIGHTSPEED", framing: .report51, interfaceNumber: 3, receiver: true))
        case 0x0B18:
            return .centurion(.init(name: "Logitech G522 LIGHTSPEED", framing: .addressed50, interfaceNumber: 3, receiver: true))
        case 0x0B45:
            return .centurion(.init(name: "Logitech G PRO X 3 LIGHTSPEED", framing: .addressed50, interfaceNumber: 3, receiver: true))
        case 0x0B35:
            return .centurion(.init(name: "Logitech ASTRO A20 X", framing: .addressed50, interfaceNumber: 5, receiver: true))
        case 0x0B2E:
            return .centurion(.init(name: "Logitech ASTRO A20 X", framing: .addressed50, interfaceNumber: 3, receiver: false))
        case 0x0AD8:
            return .centurion(.init(name: "Logitech G735", framing: .f2, interfaceNumber: nil, receiver: true))
        default: return nil
        }
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard let route = route(vendor: device.vendor, product: device.product) else { return nil }
        if case .centurion(let model) = route { return [readCenturion(device, model: model)] }
        guard let endpoint = route.endpoint else {
            return [row(for: device, result: .unavailable("protocol.g435Bridge"))]
        }
        do {
            let result = try VendorHID.withSession(device: device, endpoint: endpoint) { session in
                poll(firstSequence: UInt8.random(in: 1...125)) { query, sequence in
                    try session.send(query.report(sequence: sequence), type: .output, reportID: 0)
                    return try session.receive(timeout: query.timeout) { query.read($0, sequence: sequence) != nil }
                }
            }
            return [row(for: device, result: result)]
        } catch {
            return [row(for: device, result: .unavailable(detail(for: error)))]
        }
    }

    private static func readCenturion(_ device: VendorUSBDevice, model: CenturionModel) -> DeviceSample {
        let result: CenturionResult
        do {
            result = try VendorHID.withSession(device: device, endpoint: model.endpoint, matchingReports: { handle in
                VendorHID.provesByteIOReports(handle, usagePage: UInt32(model.endpoint.usagePage), usage: 1,
                                              reportID: model.framing.reportID,
                                              payloadBytes: UInt32(model.framing.size - 1))
            }) { session in
                let deadline = ProcessInfo.processInfo.systemUptime + 1.2
                let tag: UInt8 = model.framing == .f2 ? 0x0B : UInt8.random(in: 7...9)
                return pollCenturion(model, softwareID: tag) { exchange in
                    guard ProcessInfo.processInfo.systemUptime < deadline else { throw VendorHID.Failure.timeout }
                    try session.send(exchange.report, type: .output, reportID: model.framing.reportID)
                    let remaining = deadline - ProcessInfo.processInfo.systemUptime
                    guard remaining > 0 else { throw VendorHID.Failure.timeout }
                    return try session.receive(timeout: min(0.55, remaining)) { exchange.reply($0) != nil }
                }
            }
        } catch {
            result = .unavailable(detail(for: error))
        }
        return centurionRow(for: device, model: model, result: result)
    }

    static func pollCenturion(_ model: CenturionModel, softwareID: UInt8,
                              exchange: (CenturionExchange) throws -> [UInt8]) -> CenturionResult {
        guard (1...15).contains(softwareID) else { return .unavailable("protocol.noReading") }
        do {
            func request(_ query: CenturionGET) throws -> [UInt8] {
                let request = CenturionExchange(query: query, framing: model.framing, softwareID: softwareID)
                switch request.reply(try exchange(request)) {
                case .data(let bytes): return bytes
                case .unlinked: throw CenturionFailure.unlinked
                default: throw CenturionFailure.invalid
                }
            }

            func featureIndex(_ query: CenturionGET) throws -> UInt8 {
                let index = try request(query)[0]
                guard (1...254).contains(index) else { throw CenturionFailure.invalid }
                return index
            }

            let bridge: UInt8? = model.receiver && model.framing != .f2 ? try featureIndex(.bridgeIndex) : nil
            let battery = try featureIndex(.batteryIndex(bridge: bridge))
            let reading = try request(.status(index: battery, bridge: bridge))
            guard reading[0] <= 100 else { throw CenturionFailure.invalid }
            return .level(Int(reading[0]), state: reading[2])
        } catch CenturionFailure.unlinked {
            return .unavailable("protocol.receiverUnlinked")
        } catch {
            return .unavailable(detail(for: error))
        }
    }

    private enum CenturionFailure: Error { case invalid, unlinked }

    static func centurionRow(for device: VendorUSBDevice, model: CenturionModel, result: CenturionResult) -> DeviceSample {
        let connection = (model.receiver ? "2.4 GHz · " : "") + device.connection
        switch result {
        case .unavailable(let reason):
            return .init(id: device.id, name: model.name, category: .headset, connection: connection,
                         percent: nil, detail: reason, charging: false)
        case .level(let percent, let state):
            let detail: String = switch state {
            case 0: "protocol.reported"
            case 1, 2: "protocol.charging"
            case 3: "protocol.charged"
            default: "protocol.chargeUnknown"
            }
            return .init(id: device.id, name: model.name, category: .headset, connection: connection,
                         percent: percent, detail: detail, charging: state == 1 || state == 2,
                         precision: .reportedPercent)
        }
    }

    static func poll(firstSequence: UInt8, exchange: (Query, UInt8) throws -> [UInt8]) -> Result {
        guard (1...125).contains(firstSequence) else { return .unavailable("protocol.noReading") }
        do {
            func request(_ query: Query, _ sequence: UInt8) throws -> Int? {
                query.read(try exchange(query, sequence), sequence: sequence)
            }
            guard let link = try request(.link, firstSequence) else { return .unavailable("protocol.noReading") }
            guard link & 0x08 != 0 else { return .unavailable("protocol.receiverUnlinked") }
            guard let mode = try request(.mode, firstSequence + 1) else { return .unavailable("protocol.noReading") }
            guard mode == 1 else {
                return .unavailable(mode == 0 ? "protocol.g435LocalRoute" : "protocol.noReading")
            }
            guard let battery = try request(.battery, firstSequence + 2) else {
                return .unavailable("protocol.noReading")
            }
            return .voltage(battery)
        } catch {
            return .unavailable(detail(for: error))
        }
    }

    static func row(for device: VendorUSBDevice, result: Result) -> DeviceSample {
        let percent: Int?
        let detail: String
        switch result {
        case .voltage(let millivolts):
            percent = estimatedPercent(millivolts)
            detail = "protocol.estimatedVoltage"
        case .unavailable(let reason):
            percent = nil
            detail = reason
        }
        return DeviceSample(id: device.id, name: "Logitech G435", category: .headset,
                            connection: "2.4 GHz · " + device.connection, percent: percent, detail: detail, charging: false,
                            precision: percent == nil ? nil : .estimated)
    }

    private static func detail(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? "protocol.noReading"
    }

    // Interpolate the public G435 voltage estimate. USB charging can raise the
    // voltage. The receiver supplies no percentage or charging flag.
    private static func estimatedPercent(_ millivolts: Int) -> Int {
        let voltages = [3400, 3500, 3550, 3600, 3650, 3700, 3750, 3800, 3850, 3900, 3950, 4000, 4050, 4100, 4150, 4200]
        let percentages = [0, 5, 10, 15, 25, 35, 45, 55, 62, 70, 75, 80, 85, 90, 95, 100]
        if millivolts <= voltages[0] { return 0 }
        guard let upper = voltages.firstIndex(where: { millivolts <= $0 }) else { return 100 }
        let lower = upper - 1
        let span = voltages[upper] - voltages[lower]
        let increase = (millivolts - voltages[lower]) * (percentages[upper] - percentages[lower])
        return percentages[lower] + (increase + span / 2) / span
    }
}

// The voltage curve is from portyporty/g435-battery-percentage (MIT).
// https://github.com/portyporty/g435-battery-percentage/blob/2784e1b3269654cdaea6dcc8caef4cfff9152083/LICENSE
//
// Copyright (c) 2026 Oğuz Kayra Bozkurt
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.
