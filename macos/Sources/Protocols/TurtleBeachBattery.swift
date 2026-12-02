import Foundation

enum TurtleBeachBattery {
    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard device.vendor == 0x10F5 else { return nil }

        let model: String
        let receiver: Bool
        let detail: String
        switch device.product {
        case 0x2251:
            model = "Stealth 700X Gen 3"
            receiver = true
            detail = "protocol.turtleBeachCoAPClient"
        case 0x2253:
            model = "Stealth 700 Gen 3"
            receiver = false
            detail = "protocol.turtleBeachCoAPClient"
        case 0x2250:
            model = "Stealth 700 Gen 3"
            receiver = true
            detail = "protocol.turtleBeachUnverified"
        case 0x2262:
            model = "Stealth 700 Gen 3 PC"
            receiver = true
            detail = "protocol.turtleBeachUnverified"
        case 0x2256:
            // Upstream f4f71c7 supplies this PID as a fixture. Also require
            // the matching product name from the physical USB device.
            guard let name = device.productName?.lowercased().filter({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
                  name.contains("stealth700pgen3") else { return nil }
            model = "Stealth 700P Gen 3"
            receiver = true
            detail = "protocol.turtleBeachUnverified"
        default:
            return nil
        }
        // The published exchange for 2251 and 2253 starts by enabling the
        // device's CoAP client. Recognition therefore uses USB identity alone.
        // https://github.com/HeyOkay/HaloBattery/pull/211
        return [DeviceSample(id: device.id, name: "Turtle Beach " + model, category: .headset,
                             connection: receiver ? "2.4 GHz · " + device.connection : device.connection,
                             percent: nil, detail: detail, charging: false)]
    }
}
