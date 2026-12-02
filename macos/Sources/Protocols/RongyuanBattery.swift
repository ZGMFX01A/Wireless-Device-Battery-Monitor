import Foundation

// Public request and physical receiver captures are documented in upstream issue #4.
enum RongyuanBattery {
    struct Status: Equatable {
        let keyboard: Int?
        let mouse: Int?
    }

    static let endpoint = VendorHID.Endpoint(usagePage: 0xFFFF, usage: 2, interfaceNumber: 2, featureSize: 64)
    static let request: [UInt8] = [0xF7] + Array(repeating: 0, count: 63)

    static func supports(_ device: VendorUSBDevice) -> Bool {
        device.vendor == 0x3151 && device.product == 0x5026
            && device.productName == "2.4G Wireless Keyboard"
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard supports(device) else { return nil }
        var detail = "protocol.noReading"
        let status: Status?
        do {
            status = try VendorHID.withSession(device: device, endpoint: endpoint) { session in
                try read(send: { try session.send($0, type: .feature, reportID: 0) },
                         receive: {
                    Thread.sleep(forTimeInterval: 0.02)
                    return try session.getFeature(reportID: 0, size: 64)
                })
            }
        } catch {
            status = nil
            detail = error.localizedDescription
        }
        return rows(for: device, status: status, unavailable: detail)
    }

    static func read(send: ([UInt8]) throws -> Void, receive: () throws -> [UInt8]) throws -> Status? {
        try send(request)
        return decode(try receive())
    }

    static func decode(_ payload: [UInt8]) -> Status? {
        guard payload.count == 64, payload[0] <= 1,
              (3...5).allSatisfy({ payload[$0] <= 1 }),
              payload[1...5].contains(where: { $0 != 0 }) else { return nil }

        // canRead describes pending passthrough data. F7 levels remain valid when it is zero.
        let keyboard = payload[3] == 0 && payload[1] <= 100 ? Int(payload[1]) : nil
        let mouse = payload[4] == 0 && payload[2] <= 100 ? Int(payload[2]) : nil
        return Status(keyboard: keyboard, mouse: mouse)
    }

    static func rows(for device: VendorUSBDevice, status: Status?, unavailable: String) -> [DeviceSample] {
        let connection = "2.4 GHz · " + device.connection
        var rows: [DeviceSample] = []
        if let level = status?.keyboard {
            rows.append(DeviceSample(id: device.id + "-keyboard", name: "Rongyuan 2.4G Keyboard", category: .keyboard,
                                     connection: connection, percent: level, detail: "protocol.chargeUnknown",
                                     charging: false, precision: .reportedPercent))
        }
        if let level = status?.mouse {
            rows.append(DeviceSample(id: device.id + "-mouse", name: "Rongyuan 2.4G Mouse", category: .mouse,
                                     connection: connection, percent: level, detail: "protocol.chargeUnknown",
                                     charging: false, precision: .reportedPercent))
        }
        if rows.isEmpty {
            rows.append(DeviceSample(id: device.id, name: "Rongyuan 2.4G Receiver", category: .receiver,
                                     connection: connection, percent: nil, detail: unavailable, charging: false))
        }
        return rows
    }
}
