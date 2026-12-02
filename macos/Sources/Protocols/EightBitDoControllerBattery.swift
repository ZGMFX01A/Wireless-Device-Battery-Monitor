import Foundation

// Protocol references are SDL's 8BitDo HID driver and independent hardware observations.
// https://github.com/libsdl-org/SDL/blob/release-3.4.0/src/joystick/hidapi/SDL_hidapi_8bitdo.c
// https://github.com/libsdl-org/SDL/blob/release-3.4.0/src/joystick/usb_ids.h
// https://github.com/libsdl-org/SDL/issues/14549
// https://github.com/HeyOkay/HaloBattery/pull/178
// https://github.com/HeyOkay/HaloBattery/pull/556
enum EightBitDoControllerBattery {
    enum Model: String {
        case sf30Pro = "8BitDo SF30 Pro"
        case sn30Pro = "8BitDo SN30 Pro"
        case pro2 = "8BitDo Pro 2"
        case pro3 = "8BitDo Pro 3"
        case ultimate2 = "8BitDo Ultimate 2 Wireless"

        var reportLength: Int { self == .ultimate2 ? 34 : 32 }

        func acceptsReportID(_ id: UInt8, transport: PassiveGamepadHID.Transport) -> Bool {
            switch self {
            case .pro3: return id == 0x04
            case .ultimate2: return id == 0x01
            case .pro2 where transport == .bluetooth:
                // Enhanced report 0x04 also exists on this model's Bluetooth firmware.
                return id == 0x01 || id == 0x04
            default: return id == (transport == .usb ? 0x04 : 0x01)
            }
        }
    }

    struct Reading: Equatable {
        let percent: Int
        let charging: Bool?
    }

    static func model(vendor: Int, product: Int) -> Model? {
        guard vendor == 0x2DC8 else { return nil }
        switch product {
        case 0x6000, 0x6100: return .sf30Pro
        case 0x6001, 0x6101: return .sn30Pro
        case 0x6003, 0x6006: return .pro2
        case 0x6009: return .pro3
        case 0x6012: return .ultimate2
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

    static func decode(_ report: [UInt8], model: Model, transport: PassiveGamepadHID.Transport) -> Reading? {
        guard report.count == model.reportLength, let reportID = report.first,
              model.acceptsReportID(reportID, transport: transport) else { return nil }
        let status = report[14]
        let level = Int(status & 0x7F)
        // Ordinary Bluetooth reports can be padded in this position. Zero is ambiguous.
        guard (1...100).contains(level) else { return nil }
        // Ultimate 2 hardware observation found this flag stayed clear while charging.
        let charging: Bool? = model == .ultimate2 ? nil : (status & 0x80 != 0 && level < 100)
        return Reading(percent: level, charging: charging)
    }

    private static func sample(vendor: Int, product: Int, location: PassiveGamepadHID.Location,
                               id: String, connection: String) -> DeviceSample? {
        guard let model = model(vendor: vendor, product: product) else { return nil }
        let transport = location.transport
        let rowConnection = model == .ultimate2 && transport == .usb ? "2.4 GHz · " + connection : connection
        var reading: Reading?
        let detail: String
        do {
            reading = try PassiveGamepadHID.read(vendor: vendor, product: product, location: location,
                                                reportLength: model.reportLength, usages: [0x04, 0x05]) {
                decode($0, model: model, transport: transport)
            }
            detail = reading?.charging == nil ? "protocol.chargeUnknown" : "protocol.reported"
        } catch {
            detail = PassiveGamepadHID.detail(for: error)
        }
        return DeviceSample(id: id, name: model.rawValue, category: .gamepad, connection: rowConnection,
                            percent: reading?.percent, detail: detail, charging: reading?.charging == true,
                            precision: reading == nil ? nil : .reportedPercent)
    }
}
