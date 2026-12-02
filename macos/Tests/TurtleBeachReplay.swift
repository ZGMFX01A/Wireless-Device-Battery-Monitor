import Foundation

enum TurtleBeachReplay {
    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    static func run() throws {
        let usbIdentities: [(Int, String?, String, Bool, String)] = [
            (0x2250, nil, "Stealth 700 Gen 3", true, "protocol.turtleBeachUnverified"),
            (0x2251, nil, "Stealth 700X Gen 3", true, "protocol.turtleBeachCoAPClient"),
            (0x2253, nil, "Stealth 700 Gen 3", false, "protocol.turtleBeachCoAPClient"),
            (0x2256, "Turtle Beach Stealth 700P Gen 3 TX", "Stealth 700P Gen 3", true, "protocol.turtleBeachUnverified"),
            (0x2262, nil, "Stealth 700 Gen 3 PC", true, "protocol.turtleBeachUnverified")
        ]
        for (product, reportedName, name, isReceiver, detail) in usbIdentities {
            let rows = TurtleBeachBattery.samples(for: device(product: product, name: reportedName))
            guard rows?.count == 1, let sample = rows?.first,
                  sample.name == "Turtle Beach " + name && sample.category == .headset
                    && sample.detail == detail && sample.percent == nil && sample.precision == nil && !sample.charging
                    && sample.connectionFamily == (isReceiver ? .receiver : .wired) else {
                throw Failure(description: "Turtle Beach USB identity, connection or no-reading state was lost")
            }
        }
        let sameProduct = [11, 12].compactMap { host in
            TurtleBeachBattery.samples(for: device(product: 0x2251, host: host))?.first
        }
        guard sameProduct.map(\.id) == ["usb-11", "usb-12"] else {
            throw Failure(description: "Two physical Turtle Beach transmitters were merged")
        }
        let unrelated = [
            device(vendor: 0x10F6, product: 0x2251), device(product: 0x2254),
            device(product: 0x2256), device(product: 0x2256, name: "Stealth 600P Gen 3"),
            device(product: 0x225E), device(product: 0x229B)
        ]
        guard unrelated.allSatisfy({ TurtleBeachBattery.samples(for: $0) == nil }) else {
            throw Failure(description: "Unknown or insufficiently identified Turtle Beach device was claimed")
        }
    }

    private static func device(vendor: Int = 0x10F5, product: Int, name: String? = nil,
                               host: Int = 10) -> VendorUSBDevice {
        VendorUSBDevice(vendor: vendor, product: product, hostID: UInt64(host), productName: name,
                        id: "usb-\(host)", connection: "USB")
    }
}
