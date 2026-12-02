import Foundation
import IOKit.hid

// Exact receiver identity and MI02 HID collection recorded by the hardware owner:
// https://github.com/ferloom/Wireless-Device-Battery-Monitor/issues/888
// MCHOSE CZ SDK QHW 0x0904 battery GET, as documented in upstream PR #893:
// https://www.mchose.com.cn/cizhou/CZ_SHARED_DATA/
// https://github.com/ferloom/Wireless-Device-Battery-Monitor/pull/893
enum MchoseQHWKeyboardBattery {
    enum ChargeState: UInt8 {
        case onBattery, charging, full

        var detail: String {
            switch self {
            case .onBattery: "protocol.reported"
            case .charging: "protocol.charging"
            case .full: "protocol.charged"
            }
        }
    }

    struct Reading: Equatable {
        let percent: Int
        let chargeState: ChargeState
    }

    static let endpoint = VendorHID.Endpoint(usagePage: 0xFF80, usage: 1, interfaceNumber: 2,
                                             inputSize: 64, outputSize: 64)
    private static let reportID: UInt8 = 0x4D

    static func matches(_ device: VendorUSBDevice) -> Bool {
        device.vendor == 0x3837 && device.product == 0x1015 && device.productName == "MCHOSE G87 V3 2.4G"
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard matches(device) else { return nil }
        let reading: Reading?
        let detail: String
        do {
            let sequence = UInt8.random(in: 0...255)
            reading = try VendorHID.withSession(device: device, endpoint: endpoint, matchingReports: { handle in
                let featureSize = IOHIDDeviceGetProperty(handle, kIOHIDMaxFeatureReportSizeKey as CFString) as? Int ?? 0
                return featureSize == 0 && MchoseV3Battery.provesReport(handle, usagePage: 0xFF80, usage: 1, reportID: reportID)
            }) { session in
                try session.send(request(sequence: sequence), type: .output, reportID: reportID)
                let reply = try session.receive(timeout: 1) { decode($0, sequence: sequence) != nil }
                return decode(reply, sequence: sequence)
            }
            detail = reading?.chargeState.detail ?? "protocol.noReading"
        } catch {
            reading = nil
            detail = error.localizedDescription
        }
        return [DeviceSample(id: device.id, name: "MCHOSE G87 V3", category: .keyboard,
                             connection: "2.4 GHz · " + device.connection, percent: reading?.percent, detail: detail,
                             charging: reading?.chargeState == .charging, precision: reading == nil ? nil : .reportedPercent)]
    }

    static func request(sequence: UInt8) -> [UInt8] {
        let header = header(dataLength: 0, sequence: sequence)
        let checksum = header.dropFirst(2).reduce(0, ^)
        return header + [checksum] + Array(repeating: 0, count: 55)
    }

    static func decode(_ report: [UInt8], sequence: UInt8) -> Reading? {
        guard report.count == 64, report.starts(with: header(dataLength: 2, sequence: sequence)),
              let chargeState = ChargeState(rawValue: report[8]), report[9] <= 100 else { return nil }
        return Reading(percent: Int(report[9]), chargeState: chargeState)
    }

    private static func header(dataLength: UInt8, sequence: UInt8) -> [UInt8] {
        [reportID, 1, 3, dataLength, 4, 9, 0, sequence]
    }
}
