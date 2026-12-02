import Foundation
import IOKit.hid

// Owner captures for report 55 and the exact C-Media collection:
// https://github.com/luze258/vigil-watt/blob/feat/device-battery-adapters/docs/hardware/mchose-v9-pro.md
// https://github.com/wushuai0802/myfinder-device-battery/issues/61
// V9 Pro cable states and ten-percent steps from the owner's further captures:
// https://github.com/PyFlat/Device-Battery-Info/blob/main/AGENTS.md
// V9 Pro 2 receiver endpoint and the M HUB MC battery GET:
// https://github.com/wushuai0802/myfinder-device-battery/blob/14cea9ee9d35e69730b63fbd81a650a83540a975/engine/providers/mchose_v9pro2.py#L12-L73
enum MchoseHeadsetBattery {
    enum Model {
        case v9Pro, v9TurboPlus, v9Pro2

        var name: String {
            switch self {
            case .v9Pro: "MCHOSE V9 Pro"
            case .v9TurboPlus: "MCHOSE V9 Turbo+"
            case .v9Pro2: "MCHOSE V9 Pro 2"
            }
        }
    }

    enum Reading: Equatable {
        case level(Int), mcLevel(Int, charging: Bool), externalPower, charging, unlinked
    }

    static let endpoint = VendorHID.Endpoint(usagePage: 0xFF90, usage: 1, interfaceNumber: 0,
                                             inputSize: 64, outputSize: 64)
    static let request: [UInt8] = [0x55, 0x65, 1] + Array(repeating: 0, count: 61)
    static let mcEndpoint = VendorHID.Endpoint(usagePage: 0xFF07, usage: 0x0222, interfaceNumber: 3,
                                               inputSize: 64, outputSize: 64)
    static let mcRequest: [UInt8] = [0x55, 0xAA, 1, 0, 1, 0, 1, 0x0B, 0] + Array(repeating: 0, count: 55)

    static func model(vendor: Int, product: Int, name: String?) -> Model? {
        // Several distinct C-Media headsets share 291D:385D, including V9, G9 Pro and S9 Pro.
        switch (vendor, product, name?.lowercased()) {
        case (0x291D, 0x385D, "mchose v9 pro"): .v9Pro
        case (0x3837, 0x600A, "mchose v9 turbo+"): .v9TurboPlus
        case (0x3837, 0x6011, "mchose v9 pro 2"): .v9Pro2
        default: nil
        }
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard let model = model(vendor: device.vendor, product: device.product, name: device.productName) else { return nil }
        do {
            let isMC = model == .v9Pro2
            let reading = try VendorHID.withSession(device: device, endpoint: isMC ? mcEndpoint : endpoint,
                                                    matchingReports: { handle in
                if isMC { return MchoseV3Battery.provesReport(handle, usagePage: 0xFF07, usage: 0x0222, reportID: 0x55) }
                guard let raw = IOHIDDeviceGetProperty(handle, kIOHIDReportDescriptorKey as CFString) as? Data
                else { return false }
                return AtkHeadsetBattery.hidDescriptorInputSize(Array(raw)) == 64
            }) { session in
                try session.send(isMC ? mcRequest : request, type: .output, reportID: 0x55)
                let report = try session.receive(timeout: 0.55) { decode($0, model: model) != nil }
                return decode(report, model: model)
            }
            return [sample(device, model: model, reading: reading)]
        } catch {
            return [sample(device, model: model, reading: nil, failure: error.localizedDescription)]
        }
    }

    static func decode(_ report: [UInt8], model: Model) -> Reading? {
        if model == .v9Pro2 { return decodeMC(report) }
        guard report.count == 64, report.starts(with: [0x55, 0x65]), report != request else { return nil }
        switch report[3] {
        case 0x02 where (1...100).contains(report[2]): return .level(Int(report[2]))
        case 0x00 where model == .v9Pro: return .externalPower
        case 0x03 where model == .v9Pro: return .charging
        case 0x1A: return .unlinked
        default: return nil
        }
    }

    private static func decodeMC(_ report: [UInt8]) -> Reading? {
        guard report.count == 64, report.starts(with: [0x55, 0xAA, 1]), report[3] <= 1,
              report[4] >= 3, report[5...7].elementsEqual([0, 1, 0x0B]) else { return nil }
        let checksumIndex = 7 + Int(report[4])
        guard checksumIndex < report.count else { return nil }
        let checksum: UInt8 = report[3] == 1 ? report[3..<checksumIndex].reduce(0, ^) : 0
        guard report[checksumIndex] == checksum else { return nil }
        guard report[8] != 0 else { return .unlinked }
        let level = Int(report[9] & 0x7F)
        guard level <= 100 else { return nil }
        return .mcLevel(level, charging: report[9] & 0x80 != 0)
    }

    private static func sample(_ device: VendorUSBDevice, model: Model, reading: Reading?,
                               failure: String = "protocol.noReading") -> DeviceSample {
        let percent: Int?
        let detail: String
        var charging = false
        switch reading {
        case .level(let value):
            percent = value
            detail = model == .v9Pro ? "protocol.quantized" : "protocol.reported"
        case .mcLevel(let value, let isCharging):
            percent = value
            detail = isCharging ? "protocol.charging" : "protocol.reported"
            charging = isCharging
        case .externalPower:
            percent = nil
            detail = "protocol.usbPower"
        case .charging:
            percent = nil
            detail = "protocol.charging"
            charging = true
        case .unlinked:
            percent = nil
            detail = "protocol.receiverUnlinked"
        case nil:
            percent = nil
            detail = failure
        }
        // The C-Media V9 Pro USB identity can also appear in USB soundcard mode.
        let connection: String
        if model != .v9Pro {
            connection = "2.4 GHz · " + device.connection
        } else if case .level = reading {
            connection = "2.4 GHz · " + device.connection
        } else {
            connection = "MCHOSE · " + device.connection
        }
        return DeviceSample(id: device.id, name: model.name, category: .headset, connection: connection,
                            percent: percent, detail: detail, charging: charging,
                            precision: percent == nil ? nil : (model == .v9Pro ? .quantized : .reportedPercent))
    }
}
