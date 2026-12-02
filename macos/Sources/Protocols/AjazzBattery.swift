import Foundation

// AJ139 V2 MC battery-only wire facts from the macOS project ajazz-aj139-macos (MIT).
enum AjazzBattery {
    static let endpoint = VendorHID.Endpoint(usagePage: 0xFF01, usage: 0x10, inputSize: 64, outputSize: 64)
    static let request: [UInt8] = [0x55, 0x30, 0xA5, 0x2E, 0x2E] + Array(repeating: 0, count: 59)

    static func supports(vendor: Int, product: Int, name: String?) -> Bool {
        guard product == 0x2255, vendor == 0xA8A4 || vendor == 0xA8A5,
              let name = name?.lowercased() else { return false }
        // The same chip IDs are also used by equipment from other brands.
        return name == "ajazz aj139 v2 mc" || name == "aj139 v2 mc"
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard supports(vendor: device.vendor, product: device.product, name: device.productName) else { return nil }
        let reading: Reading?
        let detail: String
        do {
            reading = try VendorHID.withSession(device: device, endpoint: endpoint) { session in
                try session.send(request, type: .output, reportID: 0)
                let frame = try session.receive(timeout: 0.6) { reply($0) != nil }
                return reply(frame)
            }
            detail = reading.map { $0.onUSBPower ? "protocol.usbPower" : "protocol.reported" }
                ?? "protocol.noReading"
        } catch {
            return [sample(device, reading: nil, detail: error.localizedDescription)]
        }
        return [sample(device, reading: reading, detail: detail)]
    }

    private static func sample(_ device: VendorUSBDevice, reading: Reading?, detail: String) -> DeviceSample {
        let connection = device.vendor == 0xA8A5 ? "2.4 GHz · " + device.connection : device.connection
        return DeviceSample(id: device.id, name: "AJAZZ AJ139 V2 MC", category: .mouse, connection: connection,
                            percent: reading?.percent, detail: detail, charging: reading?.onUSBPower ?? false,
                            precision: reading == nil ? nil : .reportedPercent)
    }

    struct Reading: Equatable {
        let percent: Int
        let onUSBPower: Bool
    }

    static func reply(_ frame: [UInt8]) -> Reading? {
        guard frame.count == 64, frame.starts(with: [0xAA, 0x30]),
              (1...100).contains(frame[8]), frame[9] <= 1 else { return nil }
        return Reading(percent: Int(frame[8]), onUSBPower: frame[9] == 1)
    }
}
