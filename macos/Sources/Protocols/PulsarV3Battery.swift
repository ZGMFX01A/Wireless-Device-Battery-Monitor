import Foundation
import IOKit.hid

// Sonix feature protocol facts from HaloBattery #213, jonkristian/pulsar-x3-python,
// darthsoup/PulsarBattery Sonix64, and packerlschupfer/pulsar-mouse-linux.
enum PulsarV3Battery {
    struct Model: Equatable {
        let name: String
        let receiver: Bool
        let oneKilohertz: Bool
    }

    enum Command {
        case battery, usbPower, pairedMouse

        var echo: [UInt8] {
            switch self {
            case .battery: [0x08, 0x81, 0x01]
            case .usbPower: [0x08, 0x83, 0x01]
            case .pairedMouse: [0x01, 0x84, 0x04]
            }
        }

        var report: [UInt8] {
            // IOKit takes the 64 bytes on the wire. The hidapi report-ID
            // placeholder is absent from an unnumbered macOS report.
            var data = [UInt8](repeating: 0, count: 64)
            data.replaceSubrange(1...3, with: echo)
            let checksum = echo.reduce(UInt16(0)) { $0 + UInt16($1) }
            data[62] = UInt8(truncatingIfNeeded: checksum)
            data[63] = UInt8(checksum >> 8)
            return data
        }
    }

    enum Status: Equatable {
        case battery(Int, name: String?, usbPower: Bool?)
        case unlinked
    }

    private enum Reply {
        case answered([UInt8])
        case unlinked
        case unknown
    }

    static let endpoint = VendorHID.Endpoint(usagePage: 0xFFFF, usage: 1, interfaceNumber: 3, featureSize: 64)

    static func model(vendor: Int, product: Int) -> Model? {
        guard vendor == 0x3710 else { return nil }
        switch product {
        case 0x3402: return .init(name: "Pulsar X2 V3", receiver: false, oneKilohertz: false)
        case 0x3406: return .init(name: "Pulsar X2 V3 eS", receiver: false, oneKilohertz: false)
        case 0x5402: return .init(name: "Pulsar 1K Dongle", receiver: true, oneKilohertz: true)
        case 0x5403: return .init(name: "Pulsar 8K Dongle", receiver: true, oneKilohertz: false)
        default: return nil
        }
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard let model = model(vendor: device.vendor, product: device.product) else { return nil }
        do {
            let status = try VendorHID.withSession(device: device, endpoint: endpoint, matchingReports: declaresFeature) { session in
                try read(model: model, send: { try session.send($0, type: .feature, reportID: 0) },
                         receive: { try session.getFeature(reportID: 0, size: 64) },
                         wait: { Thread.sleep(forTimeInterval: 0.05) })
            }
            return [sample(device, model: model, status: status)]
        } catch {
            return [sample(device, model: model, status: nil, failure: error.localizedDescription)]
        }
    }

    private static func declaresFeature(_ handle: IOHIDDevice) -> Bool {
        let elements = IOHIDDeviceCopyMatchingElements(handle, nil, 0) as? [IOHIDElement] ?? []
        let reports = elements.filter { IOHIDElementGetType($0) == kIOHIDElementTypeFeature }
        return !reports.isEmpty && reports.allSatisfy { IOHIDElementGetReportID($0) == 0 }
    }

    static func read(model: Model, send: ([UInt8]) throws -> Void,
                     receive: () throws -> [UInt8], wait: () -> Void) throws -> Status? {
        func get(_ command: Command) throws -> Reply {
            try exchange(command, model: model, send: send, receive: receive, wait: wait)
        }

        switch try get(.battery) {
        case .unlinked: return .unlinked
        case .unknown: return nil
        case .answered(let battery):
            let level = battery[6]
            if model.receiver && (level == 0 || level == 0xFF) { return .unlinked }
            guard level <= 100 else { return nil }
            var name: String?
            var usbPower: Bool?
            if model.oneKilohertz {
                if case .answered(let power)? = try? get(.usbPower), power[6] <= 1 {
                    usbPower = power[6] == 1
                }
                if case .answered(let mouse)? = try? get(.pairedMouse), mouse[6...7].elementsEqual([0x10, 0x37]) {
                    let product = Int(mouse[8]) + 256 * Int(mouse[9])
                    name = switch product {
                    case 0x3402: "Pulsar X2 V3"
                    case 0x3406: "Pulsar X2 V3 eS"
                    default: nil
                    }
                }
            }
            return .battery(Int(level), name: name, usbPower: usbPower)
        }
    }

    private static func exchange(_ command: Command, model: Model, send: ([UInt8]) throws -> Void,
                                 receive: () throws -> [UInt8], wait: () -> Void) throws -> Reply {
        var baseline = try receive()
        for _ in 0..<6 where baseline.first == 0x02 {
            wait()
            baseline = try receive()
        }
        guard baseline.count == 64 else { throw VendorHID.Failure.invalidReport }
        guard baseline[0] != 0x02 else { return .unknown }
        try send(command.report)

        var ownPending = false
        var sawUnlinked = false
        for attempt in 0..<16 {
            if attempt > 0 { wait() }
            let data = try receive()
            guard data.count == 64, data[1...3].elementsEqual(command.echo) else { continue }
            switch data[0] {
            case 0x01:
                // The receiver's buffer can still contain its previous answer
                // to this same command. Pending for our request proves turnover.
                if !model.receiver || ownPending || data != baseline { return .answered(data) }
            case 0x02:
                ownPending = true
                sawUnlinked = false
            case 0x05:
                guard model.receiver, ownPending || data != baseline else { continue }
                if model.oneKilohertz { return .unlinked }
                sawUnlinked = true
            default:
                continue
            }
        }
        return model.receiver && sawUnlinked ? .unlinked : .unknown
    }

    static func sample(_ device: VendorUSBDevice, model: Model, status: Status?,
                       failure: String = "protocol.noReading") -> DeviceSample {
        let connection = model.receiver ? "2.4 GHz · " + device.connection : device.connection
        if case .battery(let level, let name, let usbPower) = status {
            // The documented flag means USB power. A cable or a powered
            // receiver sample does not prove that charge current is flowing.
            let detail = usbPower == true ? "protocol.usbPower" : "protocol.chargeUnknown"
            let displayName = name ?? (model.receiver ? "Pulsar Wireless Mouse" : model.name)
            return DeviceSample(id: device.id, name: displayName, category: .mouse, connection: connection,
                                percent: level, detail: detail, charging: false, precision: .reportedPercent)
        }
        let detail = status == .unlinked ? "protocol.receiverUnlinked" : failure
        return DeviceSample(id: device.id, name: model.name, category: model.receiver ? .receiver : .mouse,
                            connection: connection, percent: nil, detail: detail, charging: false)
    }
}
