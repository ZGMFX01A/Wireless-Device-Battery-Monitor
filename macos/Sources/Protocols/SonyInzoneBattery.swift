import Foundation

// Sony INZONE Buds captures and USB descriptor are documented in InzoneBudsBatteryTray
// and OpenInzone. Only battery GET is sent. See README.md for capture and license links.
enum SonyInzoneBattery {
    static let endpoint = VendorHID.Endpoint(usagePage: 0xFF04, usage: 1, interfaceNumber: 5,
                                             inputSize: 64, outputSize: 64)

    enum Headset {
        case h5, h9II
        var name: String { self == .h5 ? "Sony INZONE H5" : "Sony INZONE H9 II" }
        var endpoints: [VendorHID.Endpoint] {
            let pcControl = SonyInzoneBattery.endpoint
            // An H5 on Usage 1 returned battery over MI_05 in BatteryHub issue #328.
            guard self == .h5 else { return [pcControl] }
            return [pcControl, .init(usagePage: 0xFF04, usage: 2, inputSize: 64, outputSize: 64)]
        }
    }

    struct HeadsetReading: Equatable {
        let percent: Int?
        let charging: Bool?
    }

    struct Reading: Equatable {
        let left: Int?
        let right: Int?
        let caseLevel: Int?

        var earbuds: Int? { [left, right].compactMap { $0 }.min() }
    }

    static func supports(vendor: Int, product: Int) -> Bool { vendor == 0x054C && product == 0x0EC2 }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        if device.vendor == 0x054C {
            switch device.product {
            case 0x0EBF: return [headsetRow(for: device, model: .h5)]
            case 0x0FA8: return [headsetRow(for: device, model: .h9II)]
            default: break
            }
        }
        guard supports(vendor: device.vendor, product: device.product) else { return nil }
        do {
            let transaction = UInt16.random(in: 1...UInt16.max)
            let result = try VendorHID.withSession(device: device, endpoint: endpoint) { session in
                try session.send(request(transaction: transaction), type: .output, reportID: 2)
                let response = try session.receive(timeout: 0.9) { reply($0, transaction: transaction) != nil }
                return reply(response, transaction: transaction)
            }
            return rows(for: device, reading: result)
        } catch {
            return rows(for: device, reading: nil, failure: error.localizedDescription)
        }
    }

    static func rows(for device: VendorUSBDevice, reading: Reading?, failure: String = "protocol.noReading")
        -> [DeviceSample] {
        let connection = "2.4 GHz · " + device.connection
        let earbuds = DeviceSample(id: device.id, name: "Sony INZONE Buds", category: .headset,
                                   connection: connection, percent: reading?.earbuds,
                                   detail: reading?.earbuds == nil ? failure : "protocol.chargeUnknown",
                                   charging: false, precision: reading?.earbuds == nil ? nil : .reportedPercent)
        let chargingCase = DeviceSample(id: device.id + "-case", name: "protocol.inzoneCase", category: .other,
                                        connection: connection, percent: reading?.caseLevel,
                                        detail: reading?.caseLevel == nil ? failure : "protocol.relayedCase",
                                        charging: false, precision: reading?.caseLevel == nil ? nil : .reportedPercent)
        return [earbuds, chargingCase]
    }

    static func request(transaction: UInt16) -> [UInt8] {
        var frame: [UInt8] = [2, 12, 1, 0, 0xFC, 8, 0x96, 0xC3, 0x41, 4, 1,
                             UInt8(truncatingIfNeeded: transaction), UInt8(transaction >> 8)]
        frame.append(frame[6...].reduce(0, &+))
        return frame + Array(repeating: 0, count: 64 - frame.count)
    }

    static func reply(_ frame: [UInt8], transaction: UInt16) -> Reading? {
        guard let payload = batteryPayload(frame, transaction: transaction), payload.count == 6 else { return nil }
        return Reading(left: percent(payload[1]), right: percent(payload[3]), caseLevel: percent(payload[5]))
    }

    static func headsetReply(_ frame: [UInt8], transaction: UInt16) -> HeadsetReading? {
        guard let payload = batteryPayload(frame, transaction: transaction), payload.count == 2 else { return nil }
        return HeadsetReading(percent: percent(payload[1]), charging: payload[0] <= 1 ? payload[0] == 1 : nil)
    }

    private static func percent(_ value: UInt8) -> Int? { value <= 100 ? Int(value) : nil }

    private static func batteryPayload(_ frame: [UInt8], transaction: UInt16) -> [UInt8]? {
        guard frame.count == 64, [14, 18].contains(frame[1]), frame[2] == 4, frame[3] == 0xFF,
              frame[0] == 2, frame[4] == frame[1] - 3,
              frame[5...10] == [0, 0x96, 0xC3, 0x14, 4, 0x10],
              frame[11] == UInt8(truncatingIfNeeded: transaction), frame[12] == UInt8(transaction >> 8)
        else { return nil }
        let checksumIndex = Int(frame[1]) + 1
        guard frame[5..<checksumIndex].reduce(0, &+) == frame[checksumIndex] else { return nil }
        return Array(frame[13..<checksumIndex])
    }

    private static func headsetRow(for device: VendorUSBDevice, model: Headset) -> DeviceSample {
        let reading: HeadsetReading?
        let detail: String
        do {
            let transaction = UInt16.random(in: 1...UInt16.max)
            reading = try VendorHID.withSession(device: device, endpoints: model.endpoints) { session in
                try session.send(request(transaction: transaction), type: .output, reportID: 2)
                let response = try session.receive(timeout: 0.9) {
                    headsetReply($0, transaction: transaction) != nil
                }
                return headsetReply(response, transaction: transaction)
            }
            if reading?.percent == nil {
                detail = "protocol.noReading"
            } else {
                detail = reading?.charging.map { $0 ? "protocol.charging" : "protocol.reported" }
                    ?? "protocol.chargeUnknown"
            }
        } catch {
            reading = nil
            detail = error.localizedDescription
        }
        return DeviceSample(id: device.id, name: model.name, category: .headset,
                            connection: "2.4 GHz · " + device.connection, percent: reading?.percent,
                            detail: detail, charging: reading?.percent != nil && reading?.charging == true,
                            precision: reading?.percent == nil ? nil : .reportedPercent)
    }
}
