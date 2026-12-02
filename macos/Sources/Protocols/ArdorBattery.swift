import Foundation
import IOKit.hid
import IOKit.hidsystem

// Fury V2 hardware frames and the exact telephony-page collection:
// https://github.com/fuyue521/Wireless-Device-Battery-Monitor-CN/blob/1f9a39375d6da917443301a2b26d75bae94b55c4/docs/ardor_fury_v2.md
enum ArdorBattery {
    struct Confirmation {
        private var candidate: Int?

        mutating func accept(_ report: [UInt8]) -> Bool {
            guard let level = ArdorBattery.decode(report) else { return false }
            defer { candidate = level }
            return candidate == level
        }
    }

    static func decode(_ report: [UInt8]) -> Int? {
        guard report.count == 5, report.starts(with: [3, 0, 0x40]), report[3] & 0x0F == 3 else { return nil }
        switch report[3] >> 4 {
        case 1: return 25
        case 3: return 50
        case 7: return 75
        case 15: return 100
        default: return nil
        }
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard device.vendor == 0x1D57, device.product == 0xFA60 else { return nil }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Any] = [
            kIOHIDVendorIDKey: device.vendor, kIOHIDProductIDKey: device.product, kIOHIDTransportKey: "USB"
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        let handles = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        let compatible = handles.filter { handle in
            VendorHID.interfaceNumber(handle, on: device.hostID) == 2
                && number(handle, kIOHIDPrimaryUsagePageKey) == 0x000A
                && number(handle, kIOHIDPrimaryUsageKey) == 0
                && number(handle, kIOHIDMaxInputReportSizeKey) == 5
                && number(handle, kIOHIDMaxOutputReportSizeKey) == 0
                && number(handle, kIOHIDMaxFeatureReportSizeKey) == 0
        }
        let label = "2.4 GHz · " + device.connection
        let unknown = DeviceSample(id: device.id, name: device.productName ?? "Xenta 2.4 GHz Receiver",
                                   category: .receiver, connection: label, percent: nil,
                                   detail: "protocol.ardorNoFrame", charging: false)
        guard compatible.count == 1, let endpoint = compatible.first,
              canListen(endpoint) else { return [unknown] }
        var confirmation = Confirmation()
        guard let frame = try? withExtendedLifetime(manager, {
            try VendorHID.receiveInput(on: endpoint, timeout: 6.25, matching: { confirmation.accept($0) })
        }), let percent = decode(frame) else { return [unknown] }
        return [DeviceSample(id: device.id, name: "ARDOR GAMING Fury V2", category: .mouse,
                             connection: label, percent: percent,
                             detail: "protocol.quantized", charging: false, precision: .quantized)]
    }

    private static func canListen(_ endpoint: IOHIDDevice) -> Bool {
        let service = IOHIDDeviceGetService(endpoint)
        guard service != 0 else { return false }
        let protection = IORegistryEntryCreateCFProperty(service, "RequiresTCCAuthorization" as CFString,
                                                          kCFAllocatorDefault, 0)?.takeRetainedValue()
        return protection as? Bool != true
            || IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    private static func number(_ handle: IOHIDDevice, _ key: String) -> Int? {
        (IOHIDDeviceGetProperty(handle, key as CFString) as? NSNumber)?.intValue
    }
}
