import Foundation
import IOKit.hid

// A7 V3 receiver protocol verified in the M HUB notes and MyFinder issues #276 and #535.
// M HUB's mouseDiffConfig lists the A5 V3 and K7 V2 model codes and both receiver IDs:
// https://www.mchose.com.cn/assets/main-BI5STz0u.js
// An independent K7 V2 Ultra+ Windows test returned 29% from the same device-info query:
// https://github.com/maoleng/Wireless-Device-Battery-Monitor/blob/22e3e8528f8415e656d4ef7830213a7c4ec0b594/src/drivers/mchose_modern.cpp#L1-L21
enum MchoseV3Battery {
    struct Reading: Equatable {
        let percent: Int
        let charging: Bool
    }

    static let endpoint = VendorHID.Endpoint(usagePage: 0xFF01, usage: 1, interfaceNumber: 2,
                                             inputSize: 64, outputSize: 64)
    static let reportID: UInt8 = 0x4D
    static let batteryRequest: [UInt8] = [reportID, 1, 1, 0, 0, 9, 0, 0, 8]
        + Array(repeating: 0, count: 55)
    private static let receiverNames: Set<String> = [
        "MCHOSE A7 V3", "MCHOSE A7 V3 Pro", "MCHOSE A7 V3 Ultra", "MCHOSE A7 V3 Ultra+"
    ]
    // Model codes are shared across some product names. The USB label is also required.
    private static let pairedModelCodes: [String: UInt16] = [
        "MCHOSE A5 V3 Pro": 0x4035, "MCHOSE A5 V3 Ultra": 0x4042,
        "MCHOSE A5 V3 Ultra+": 0x4026, "MCHOSE A5 V3 Ultra+(3955)": 0x4034,
        "MCHOSE K7 V2 Pro": 0x403B, "MCHOSE K7 V2 Pro+": 0x4027,
        "MCHOSE K7 V2 Ultra": 0x403C, "MCHOSE K7 V2 Ultra+": 0x4028
    ]

    static func name(for device: VendorUSBDevice) -> String? {
        guard device.vendor == 0x3837, device.product == 0x1014 || device.product == 0x1018,
              let name = device.productName, receiverNames.contains(name) || pairedModelCodes[name] != nil else { return nil }
        return name
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard let name = name(for: device) else { return nil }
        let reading: Reading?
        let detail: String
        do {
            reading = try VendorHID.withSession(device: device, endpoint: endpoint, matchingReports: { handle in
                provesReport(handle, usagePage: 0xFF01, usage: 1, reportID: reportID)
            }) { session in
                try read(model: name) { request, accepts in
                    try session.send(request, type: .output, reportID: reportID)
                    return try session.receive(timeout: 0.6, matching: accepts)
                }
            }
            detail = reading?.charging == true ? "protocol.charging"
                : reading == nil ? "protocol.noReading" : "protocol.reported"
        } catch {
            reading = nil
            detail = error.localizedDescription
        }
        return [DeviceSample(id: device.id, name: name, category: .mouse, connection: "2.4 GHz · " + device.connection,
                             percent: reading?.percent, detail: detail, charging: reading?.charging == true,
                             precision: reading == nil ? nil : .reportedPercent)]
    }

    static func read(model: String? = nil, exchange: ([UInt8], ([UInt8]) -> Bool) throws -> [UInt8]) throws -> Reading? {
        decode(try exchange(batteryRequest) { decode($0, model: model) != nil }, model: model)
    }

    static func decode(_ data: [UInt8], model: String? = nil) -> Reading? {
        guard data.count == 64, data.starts(with: [reportID, 1]), data[2] <= 1,
              data[4...7].elementsEqual([0, 9, 0, 0]) else { return nil }
        let end = 8 + Int(data[3])
        guard end >= 22, end <= (data[2] == 1 ? 63 : 64) else { return nil }
        if data[2] == 1 && data[2..<end].reduce(0, ^) != data[end] { return nil }
        guard data[8] == 0x37, data[9] == 0x38, data[18] != 0,
              data[19] <= 1, data[20] <= 100 else { return nil }
        if let model, let modelCode = pairedModelCodes[model] {
            let reportedCode = UInt16(data[10]) | (UInt16(data[11]) << 8)
            guard data[2] == 1, data[18] == 2, reportedCode == modelCode else { return nil }
        }
        return Reading(percent: Int(data[20]), charging: data[19] == 1)
    }

    static func provesReport(_ handle: IOHIDDevice, usagePage: UInt32, usage: UInt32, reportID: UInt8) -> Bool {
        let elements = IOHIDDeviceCopyMatchingElements(handle, nil, 0) as? [IOHIDElement] ?? []
        var inputs = Set<IOHIDElementCookie>()
        var outputs = Set<IOHIDElementCookie>()
        for element in elements where IOHIDElementGetReportID(element) == UInt32(reportID) {
            var parent = IOHIDElementGetParent(element)
            while let collection = parent {
                if IOHIDElementGetUsagePage(collection) == usagePage && IOHIDElementGetUsage(collection) == usage { break }
                parent = IOHIDElementGetParent(collection)
            }
            guard parent != nil else { continue }
            let size = IOHIDElementGetReportSize(element)
            let count = IOHIDElementGetReportCount(element)
            guard size == 8 && count == 63 else { continue }
            switch IOHIDElementGetType(element) {
            case kIOHIDElementTypeInput_Misc: inputs.insert(IOHIDElementGetCookie(element))
            case kIOHIDElementTypeOutput: outputs.insert(IOHIDElementGetCookie(element))
            default: continue
            }
        }
        return inputs.count == 1 && outputs.count == 1
    }
}
