enum EightBitDoKeyboardBattery {
    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard device.vendor == 0x2DC8 else { return nil }

        let name: String
        let category: DeviceCategory
        let detail: String
        switch device.product {
        case 0x202E:
            // Upstream issue #45 verifies this Xbox keyboard receiver's Windows
            // reading, but does not publish the battery request and reply layout.
            name = "8BitDo Retro 87 Xbox Receiver"
            category = .receiver
            detail = "protocol.eightBitDoNoVerifiedBattery"
        case 0x5200:
            name = "8BitDo Retro Mechanical Keyboard"
            category = .keyboard
            detail = "protocol.eightBitDoNoVerifiedBattery"
        case 0x5201:
            name = "8BitDo Retro Keyboard Receiver"
            category = .receiver
            detail = "protocol.eightBitDoNoVerifiedBattery"
        case 0x5205:
            name = "8BitDo Retro R8 Mouse"
            category = .mouse
            detail = "protocol.eightBitDoR8NoBattery"
        case 0x5206:
            name = "8BitDo Retro R8 Mouse Adapter"
            category = .receiver
            detail = "protocol.eightBitDoR8NoBattery"
        default:
            // The v3.3.0 application-side slot test does not establish an
            // accessory's identity or show that a physical slot is occupied.
            return nil
        }
        let connection = category == .receiver ? "2.4 GHz · " + device.connection : device.connection
        return [DeviceSample(id: device.id, name: name, category: category, connection: connection,
                             percent: nil, detail: detail, charging: false)]
    }
}
