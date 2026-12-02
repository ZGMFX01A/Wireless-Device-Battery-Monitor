import Foundation

// Battery bits and model IDs are documented by the Linux driver and hardware captures.
// https://github.com/torvalds/linux/blob/3f7938b1aec7f06d5b23adca83e4542fcf027001/drivers/hid/hid-nintendo.c
// https://github.com/dekuNukem/Nintendo_Switch_Reverse_Engineering/blob/master/bluetooth_hid_notes.md
// https://gist.github.com/tmk/6523cff860874e3dcff186da0a0832e0
// https://chromium.googlesource.com/chromium/src/+/refs/tags/126.0.6478.163/device/gamepad/nintendo_controller.cc
enum NintendoControllerBattery {
    enum Model: String {
        case switchPro = "Nintendo Switch Pro Controller"
        case joyConL = "Nintendo Joy-Con (L)"
        case joyConR = "Nintendo Joy-Con (R)"
    }

    struct Reading: Equatable {
        let percent: Int?
        let charging: Bool
    }

    static func model(vendor: Int, product: Int, transport: PassiveGamepadHID.Transport) -> Model? {
        guard vendor == 0x057E else { return nil }
        switch (transport, product) {
        case (_, 0x2009): return .switchPro
        case (.bluetooth, 0x2006): return .joyConL
        case (.bluetooth, 0x2007): return .joyConR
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
        transport == .usb ? 64 : 49
    }

    static func decode(_ report: [UInt8], transport: PassiveGamepadHID.Transport) -> Reading? {
        guard report.count == reportLength(transport), report.first == 0x30 else { return nil }
        let status = report[2]
        let level = Int(status >> 5)
        guard level <= 4 else { return Reading(percent: nil, charging: false) }
        // The five states run from empty to full. The percentage represents the bin.
        return Reading(percent: level * 25, charging: status & 0x10 != 0)
    }

    private static func sample(vendor: Int, product: Int, location: PassiveGamepadHID.Location,
                               id: String, connection: String) -> DeviceSample? {
        let transport = location.transport
        guard let model = model(vendor: vendor, product: product, transport: transport) else { return nil }
        let length = reportLength(transport)
        // The USB Pro descriptor declares a Joystick. Bluetooth collections can be gamepads.
        let usages: [UInt32] = transport == .usb ? [0x04] : [0x04, 0x05]
        var reading: Reading?
        let detail: String
        do {
            reading = try PassiveGamepadHID.read(vendor: vendor, product: product, location: location,
                                                reportLength: length, usages: usages) {
                decode($0, transport: transport)
            }
            detail = reading?.percent == nil ? "protocol.noReading" : "protocol.quantized"
        } catch {
            detail = PassiveGamepadHID.detail(for: error)
        }
        return DeviceSample(id: id, name: model.rawValue, category: .gamepad, connection: connection,
                            percent: reading?.percent, detail: detail, charging: reading?.charging ?? false,
                            precision: reading?.percent == nil ? nil : .quantized)
    }
}
