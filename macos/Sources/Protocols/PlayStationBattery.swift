import Foundation
import IOKit.hid
import IOKit.hidsystem
import zlib

// Wire-format reference: Sony Interactive Entertainment's Linux HID driver and USB IDs.
// https://github.com/torvalds/linux/blob/3f7938b1aec7f06d5b23adca83e4542fcf027001/drivers/hid/hid-playstation.c
// https://github.com/torvalds/linux/blob/3f7938b1aec7f06d5b23adca83e4542fcf027001/drivers/hid/hid-ids.h
// USB gamepad collection and 64-byte numbered input report:
// https://github.com/nondebug/dualsense
// https://gist.github.com/DJm00n/a6bbcb810879daa9354dee4a02a6b34e
enum PlayStationBattery {
    enum Model: String {
        case dualShock4 = "Sony DualShock 4"
        case dualShock4Adapter = "Sony DualShock 4 USB Wireless Adapter"
        case dualSense = "Sony DualSense"
        case dualSenseEdge = "Sony DualSense Edge"
    }

    struct Reading: Equatable {
        let percent: Int?
        let charging: Bool
        var linked = true
    }

    static func model(vendor: Int, product: Int) -> Model? {
        guard vendor == 0x054C else { return nil }
        switch product {
        case 0x05C4, 0x09CC: return .dualShock4
        case 0x0BA0: return .dualShock4Adapter
        case 0x0CE6: return .dualSense
        case 0x0DF2: return .dualSenseEdge
        default: return nil
        }
    }

    static func usbSample(for device: VendorUSBDevice) -> DeviceSample? {
        sample(vendor: device.vendor, product: device.product, location: .usb(hostID: device.hostID),
               id: device.id, connection: device.connection)
    }

    static func bluetoothSample(vendor: Int, product: Int, registryIDs: [UInt64],
                                id: String, connection: String) -> DeviceSample? {
        sample(vendor: vendor, product: product, location: .bluetooth(registryIDs: Set(registryIDs)),
               id: id, connection: connection)
    }

    private static func reportLength(_ transport: PassiveGamepadHID.Transport) -> Int {
        transport == .usb ? 64 : 78
    }

    static func decode(_ report: [UInt8], model: Model, transport: PassiveGamepadHID.Transport) -> Reading? {
        guard model != .dualShock4Adapter || transport == .usb else { return nil }
        let isDualShock = model == .dualShock4 || model == .dualShock4Adapter
        let reportID: UInt8 = transport == .usb ? 0x01 : (isDualShock ? 0x11 : 0x31)
        guard report.count == reportLength(transport), report.first == reportID else { return nil }
        if transport == .bluetooth && !validBluetoothCRC(report) { return nil }

        // Offsets include the numbered report ID and any Bluetooth header.
        let usbStatusOffset = isDualShock ? 30 : 53
        let bluetoothHeaderLength = isDualShock ? 2 : 1
        if model == .dualShock4Adapter && report[usbStatusOffset + 1] & 0x04 != 0 {
            return Reading(percent: nil, charging: false, linked: false)
        }
        let status = report[usbStatusOffset + (transport == .bluetooth ? bluetoothHeaderLength : 0)]
        let level = Int(status & 0x0F)
        let percent = level < 10 ? level * 10 + 5 : 100
        let unavailable = Reading(percent: nil, charging: false)
        if isDualShock {
            let cable = status & 0x10 != 0
            if level <= 10 { return Reading(percent: percent, charging: cable) }
            return level == 11 && cable ? Reading(percent: 100, charging: false) : unavailable
        }

        let chargeState = status >> 4
        switch chargeState {
        case 0, 1:
            return level <= 10 ? Reading(percent: percent, charging: chargeState == 1) : unavailable
        case 2: return Reading(percent: 100, charging: false)
        default: return unavailable
        }
    }

    private static func validBluetoothCRC(_ report: [UInt8]) -> Bool {
        let payloadLength = report.count - 4
        // Bluetooth HID input transaction prefix participates in the wire CRC.
        let seed = crc32(0, [0xA1], 1)
        let actual = report.withUnsafeBufferPointer { crc32(seed, $0.baseAddress, UInt32(payloadLength)) }
        let expected = report.suffix(4).enumerated().reduce(0 as UInt) { value, byte in
            value | UInt(byte.element) << (8 * byte.offset)
        }
        return actual == expected
    }

    private static func sample(vendor: Int, product: Int, location: PassiveGamepadHID.Location,
                               id: String, connection: String) -> DeviceSample? {
        let transport = location.transport
        guard let model = model(vendor: vendor, product: product),
              model != .dualShock4Adapter || transport == .usb else { return nil }
        var reading: Reading?
        let detail: String
        do {
            reading = try PassiveGamepadHID.read(vendor: vendor, product: product, location: location,
                                                reportLength: reportLength(transport), usages: [0x05]) {
                decode($0, model: model, transport: transport)
            }
            if reading?.linked == false {
                detail = "protocol.receiverUnlinked"
            } else {
                detail = reading?.percent == nil ? "protocol.noReading" : "protocol.quantized"
            }
        } catch {
            detail = PassiveGamepadHID.detail(for: error)
        }
        let isAdapter = model == .dualShock4Adapter
        let linked = reading?.linked == true
        let name = isAdapter && linked ? Model.dualShock4.rawValue : model.rawValue
        let category: DeviceCategory = isAdapter && !linked ? .receiver : .gamepad
        return DeviceSample(id: id, name: name, category: category, connection: connection,
                            percent: reading?.percent, detail: detail, charging: reading?.charging ?? false,
                            precision: reading?.percent == nil ? nil : .quantized)
    }
}

enum PassiveGamepadHID {
    enum Transport {
        case usb, bluetooth

        func accepts(_ name: String, controllerCollection: Bool, inputSize: Int, reportLength: Int) -> Bool {
            let transport = name.lowercased()
            let matchesTransport = self == .usb ? transport == "usb" : transport.hasPrefix("bluetooth")
            return matchesTransport && controllerCollection && inputSize >= reportLength && inputSize <= 4096
        }
    }

    enum Location {
        case usb(hostID: UInt64)
        case bluetooth(registryIDs: Set<UInt64>)

        var transport: Transport {
            switch self {
            case .usb: .usb
            case .bluetooth: .bluetooth
            }
        }

        func contains(_ device: IOHIDDevice) -> Bool {
            switch self {
            case .usb(let hostID):
                return VendorHID.interfaceNumber(device, on: hostID) != nil
            case .bluetooth(let registryIDs):
                let service = IOHIDDeviceGetService(device)
                var serviceID: UInt64 = 0
                return service != 0 && IORegistryEntryGetRegistryEntryID(service, &serviceID) == KERN_SUCCESS
                    && registryIDs.contains(serviceID)
            }
        }
    }

    static func read<Reading>(vendor: Int, product: Int, location: Location, reportLength: Int,
                              usages: [UInt32], decode: ([UInt8]) -> Reading?) throws -> Reading {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Int] = [kIOHIDVendorIDKey: vendor, kIOHIDProductIDKey: product]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        let handles = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        let endpoints = handles.filter { handle in
            guard let name = IOHIDDeviceGetProperty(handle, kIOHIDTransportKey as CFString) as? String,
                  let size = IOHIDDeviceGetProperty(handle, kIOHIDMaxInputReportSizeKey as CFString) as? NSNumber
            else { return false }
            let collection = usages.contains { IOHIDDeviceConformsTo(handle, 0x01, $0) }
            return location.transport.accepts(name, controllerCollection: collection, inputSize: size.intValue,
                                              reportLength: reportLength) && location.contains(handle)
        }
        guard endpoints.count == 1, let endpoint = endpoints.first, canListen(on: endpoint) else {
            throw VendorHID.Failure.endpoint
        }
        let report = try withExtendedLifetime(manager) {
            // Listen to shared input already being emitted by the controller.
            try VendorHID.receiveInput(on: endpoint, timeout: 0.2) { decode($0) != nil }
        }
        guard let reading = decode(report) else { throw VendorHID.Failure.invalidReport }
        return reading
    }

    static func detail(for error: Error) -> String {
        if case VendorHID.Failure.timeout = error { return "protocol.gamepadNoFullReport" }
        return "protocol.gamepadInputUnavailable"
    }

    private static func canListen(on endpoint: IOHIDDevice) -> Bool {
        // IOKit can request Input Monitoring on opening a protected service.
        // https://github.com/apple-oss-distributions/IOHIDFamily/blob/main/IOHIDLib/IOHIDDeviceClass.m
        let service = IOHIDDeviceGetService(endpoint)
        guard service != 0 else { return false }
        let protection = IORegistryEntryCreateCFProperty(service, "RequiresTCCAuthorization" as CFString,
                                                         kCFAllocatorDefault, 0)?.takeRetainedValue()
        return protection as? Bool != true
            || IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }
}
