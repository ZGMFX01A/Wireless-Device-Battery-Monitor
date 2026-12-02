import Foundation

// NUT75 2.4G request and reply layout are independently implemented from the
// MyFinder protocol record. The USB report has no report ID byte on macOS.
enum WeikavBattery {
    static let endpoint = VendorHID.Endpoint(usagePage: 0xFF60, usage: 0x61, inputSize: 64, outputSize: 64)
    static let request: [UInt8] = [0xAA, 0x10, 0x30, 0, 0, 0, 1] + Array(repeating: 0, count: 57)

    static func supports(vendor: Int, product: Int, name: String?) -> Bool {
        vendor == 0x0C45 && product == 0xFEF9 && name == "NUT75 2.4G"
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard supports(vendor: device.vendor, product: device.product, name: device.productName) else { return nil }
        let percent: Int?
        let detail: String
        do {
            percent = try VendorHID.withSession(device: device, endpoint: endpoint) { session in
                try session.send(request, type: .output, reportID: 0)
                let frame = try session.receive(timeout: 0.5) { reply($0) != nil }
                return reply(frame)
            }
            detail = percent == nil ? "protocol.noReading" : "protocol.chargeUnknown"
        } catch {
            percent = nil
            detail = error.localizedDescription
        }
        return [DeviceSample(id: device.id, name: "WEIKAV NUT75", category: .keyboard,
                             connection: "2.4 GHz · " + device.connection, percent: percent, detail: detail,
                             charging: false, precision: percent == nil ? nil : .reportedPercent)]
    }

    static func reply(_ frame: [UInt8]) -> Int? {
        guard frame.count == 64, frame.starts(with: [0x55, 0x10]), (1...100).contains(frame[25])
        else { return nil }
        return Int(frame[25])
    }
}
