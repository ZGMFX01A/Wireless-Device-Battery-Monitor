enum EightBitDoKeyboardReplay {
    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    static func run() throws {
        let supported: [(Int, String, DeviceCategory, String)] = [
            (0x202E, "Retro 87 Xbox Receiver", .receiver, "protocol.eightBitDoNoVerifiedBattery"),
            (0x5200, "Retro Mechanical Keyboard", .keyboard, "protocol.eightBitDoNoVerifiedBattery"),
            (0x5201, "Retro Keyboard Receiver", .receiver, "protocol.eightBitDoNoVerifiedBattery"),
            (0x5205, "Retro R8 Mouse", .mouse, "protocol.eightBitDoR8NoBattery"),
            (0x5206, "Retro R8 Mouse Adapter", .receiver, "protocol.eightBitDoR8NoBattery")
        ]
        for (product, name, category, detail) in supported {
            let rows = EightBitDoKeyboardBattery.samples(for: device(product))
            guard rows?.count == 1, let row = rows?.first,
                  row.name == "8BitDo " + name && row.category == category && row.detail == detail,
                  row.connectionFamily == (category == .receiver ? .receiver : .wired),
                  row.percent == nil && row.precision == nil && !row.charging else {
                throw Failure(description: "An 8BitDo adapter or peripheral lost its USB identity or no-reading status")
            }
        }
        let distinctAdapters = [4, 5].compactMap {
            EightBitDoKeyboardBattery.samples(for: device(0x202E, host: $0))?.first?.id
        }
        guard distinctAdapters == ["usb-4", "usb-5"] else {
            throw Failure(description: "Two 8BitDo adapters with the same PID were merged")
        }
        for unidentified in [device(0x203A), device(0x310B), device(0x5209), device(0x202E, vendor: 0x2DC7)] {
            guard EightBitDoKeyboardBattery.samples(for: unidentified) == nil else {
                throw Failure(description: "An unverified slot, gamepad or unrelated 8BitDo identity was claimed")
            }
        }
    }

    private static func device(_ product: Int, vendor: Int = 0x2DC8, host: UInt64 = 1) -> VendorUSBDevice {
        VendorUSBDevice(vendor: vendor, product: product, hostID: host, productName: nil,
                        id: "usb-\(host)", connection: "USB")
    }
}
