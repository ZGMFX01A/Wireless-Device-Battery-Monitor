import Foundation
import IOKit.hid

// Independently implemented from OpenRazer #2316 / PR #2974 (V2 HyperSpeed),
// OpenRazer #2704 (Barracuda X Chroma), OpenRGB MR #3042 and OpenRazer #2298
// (Kraken), OpenRazer PR #2794 and HaloBattery #292 / #519 (V3 / V3 Pro),
// and HaloBattery #10 / PR #44 (Barracuda Pro input notifications).
enum RazerAdditionalAudioBattery {
    enum Mode: Equatable {
        case mtk(domain: UInt8), chroma, passiveV3, passiveBarracudaPro

        var decodeNotification: (([UInt8]) -> Push?)? {
            switch self {
            case .mtk, .chroma: nil
            case .passiveV3: v3Push
            case .passiveBarracudaPro: barracudaProPush
            }
        }
    }

    struct Model {
        let name: String
        let mode: Mode
        let wireless: Bool
        let interface: Int?

        var endpoint: VendorHID.Endpoint {
            if mode == .passiveBarracudaPro {
                return .init(usagePage: 0xFF00, usage: 0, interfaceNumber: interface, inputSize: 64)
            }
            return .init(usagePage: 0xFF14, usage: 1, interfaceNumber: interface,
                         inputSize: 64, outputSize: mode.decodeNotification == nil ? 64 : nil)
        }
    }

    enum Command: UInt8, Equatable {
        case battery = 0x21
        case charging = 0x2A
    }

    struct Query: Equatable {
        let command: Command
        let sequence: UInt8
        let domain: UInt8
        let fixedTransaction: Bool

        let reportID: UInt8 = 0x02
        var bytes: [UInt8] {
            var frame = [UInt8](repeating: 0, count: 64)
            frame[0] = reportID
            frame[2] = fixedTransaction ? 0x60 : 0x60 | (sequence & 0x1F)
            frame[6] = 4
            frame[9] = domain
            frame[10] = command.rawValue
            frame[62] = frame[..<62].reduce(0, ^)
            return frame
        }
    }

    enum Status: Equatable {
        case battery(Int, charging: Bool?)
        case offline
    }

    enum Push: Equatable {
        case battery(Int)
        case charging(Bool)
        case link(Bool)
    }

    static func model(vendor: Int, product: Int) -> Model? {
        guard vendor == 0x1532 else { return nil }
        switch product {
        case 0x053A:
            return .init(name: "Razer Barracuda Pro", mode: .passiveBarracudaPro, wireless: true, interface: 3)
        case 0x0565, 0x056E:
            let wireless = product == 0x0565
            return .init(name: "Razer BlackShark V2 HyperSpeed", mode: .mtk(domain: wireless ? 0x80 : 0x00),
                         wireless: wireless, interface: 3)
        case 0x0574:
            return .init(name: "Razer Barracuda X Chroma", mode: .chroma, wireless: true, interface: 3)
        case 0x056B:
            // The cable has a different USB identity from the receiver in RazerAudioBattery.
            return .init(name: "Razer Kraken V4", mode: .mtk(domain: 0), wireless: false, interface: nil)
        case 0x0579, 0x057A:
            return .init(name: "Razer BlackShark V3", mode: .passiveV3, wireless: product == 0x057A, interface: 5)
        case 0x0576, 0x0577:
            return .init(name: "Razer BlackShark V3 Pro", mode: .passiveV3, wireless: product == 0x0577, interface: 5)
        default:
            return nil
        }
    }

    static func samples(for device: VendorUSBDevice) -> [DeviceSample]? {
        guard let model = model(vendor: device.vendor, product: device.product) else { return nil }
        if let decode = model.mode.decodeNotification {
            return [sample(device, model: model, status: PassiveInput.shared.snapshot(device, model: model, decode: decode))]
        }
        do {
            let status = try VendorHID.withSession(device: device, endpoint: model.endpoint) { session in
                try read(model: model, sequence: UInt8.random(in: 0...31)) { query, accepts in
                    if query.command == .charging { Thread.sleep(forTimeInterval: 0.02) }
                    try session.send(query.bytes, type: .output, reportID: query.reportID)
                    return try session.receive(timeout: 0.65, matching: accepts)
                }
            }
            return [sample(device, model: model, status: status)]
        } catch {
            return [sample(device, model: model, status: nil, failure: error.localizedDescription)]
        }
    }

    static func sample(_ device: VendorUSBDevice, model: Model, status: Status?,
                       failure: String = "protocol.noReading") -> DeviceSample {
        let percent: Int?
        let charging: Bool?
        let detail: String
        switch status {
        case .battery(let level, let state):
            percent = level
            charging = state
            switch state {
            case true: detail = "protocol.charging"
            case false: detail = "protocol.reported"
            case nil: detail = "protocol.chargeUnknown"
            }
        case .offline:
            (percent, charging, detail) = (nil, nil, "protocol.receiverUnlinked")
        case nil:
            (percent, charging, detail) = (nil, nil, failure)
        }
        let connection = model.wireless ? "2.4 GHz · " + device.connection : device.connection
        return DeviceSample(id: device.id, name: model.name, category: .headset, connection: connection,
                            percent: percent, detail: detail, charging: charging == true,
                            precision: percent == nil ? nil : .reportedPercent)
    }

    static func read(model: Model, sequence: UInt8,
                     exchange: (Query, ([UInt8]) -> Bool) throws -> [UInt8]) throws -> Status? {
        let domain: UInt8
        switch model.mode {
        case .mtk(let address): domain = address
        case .chroma: domain = 0x80
        case .passiveV3, .passiveBarracudaPro: return nil
        }
        let fixed = model.mode == .chroma
        let levelQuery = Query(command: .battery, sequence: sequence, domain: domain, fixedTransaction: fixed)
        let levelReply = try exchange(levelQuery) { reply($0, to: levelQuery).map { $0 <= 100 } == true }
        guard let percent = reply(levelReply, to: levelQuery), percent <= 100 else { return nil }
        let chargeQuery = Query(command: .charging, sequence: sequence &+ 1, domain: domain, fixedTransaction: fixed)
        let chargeReply = try? exchange(chargeQuery) { reply($0, to: chargeQuery).map { $0 <= 1 } == true }
        let charging = chargeReply.flatMap { reply($0, to: chargeQuery) }.map { $0 == 1 }
        return .battery(Int(percent), charging: charging)
    }

    static func reply(_ frame: [UInt8], to query: Query) -> UInt8? {
        let transaction: UInt8 = query.fixedTransaction ? 0x60 : 0x60 | (query.sequence & 0x1F)
        guard frame.count == 64, frame[0] == query.reportID, frame[1] == 0x02, frame[2] == transaction,
              frame[3...5].allSatisfy({ $0 == 0 }), frame[7] == 0, frame[8] == 0x80,
              frame[9] == query.domain || (!query.fixedTransaction && query.domain == 0 && frame[9] == 0x80),
              frame[10] == query.command.rawValue, frame[11] == 1, (1...48).contains(frame[12]),
              frame[6] == frame[12] + 4 else { return nil }
        let payloadXor = frame[1..<62].reduce(UInt8(0), ^)
        if query.fixedTransaction {
            guard frame[12] == 1, frame[62] == payloadXor else { return nil }
        } else {
            guard frame[62] == payloadXor || frame[62] == payloadXor ^ frame[0] else { return nil }
        }
        return frame[13]
    }

    static func v3Push(_ frame: [UInt8]) -> Push? {
        guard frame.count == 64, frame[0] == 0x02, frame[1] == 0x02 || frame[1] == 0x0A, frame[2] == 0x60,
              frame[11] == 2, (1...48).contains(frame[12]), frame[6] == frame[12] + 4,
              frame[8] == 0 || frame[8] == 0x80, frame[9] == 0 || frame[9] == 0x80 else { return nil }
        let payloadXor = frame[1..<62].reduce(UInt8(0), ^)
        guard frame[62] == payloadXor || frame[62] == payloadXor ^ frame[0] else { return nil }
        switch frame[10] {
        case 0x20 where frame[13] <= 1: return .link(frame[13] == 1)
        case 0x21 where frame[13] <= 100: return .battery(Int(frame[13]))
        case 0x2A where frame[13] <= 1: return .charging(frame[13] == 1)
        default: return nil
        }
    }

    static func barracudaProPush(_ frame: [UInt8]) -> Push? {
        // Open the input listener without PA remote-mode setup. Accept only
        // the documented PI notification, never a synchronous response.
        guard frame.count == 64, frame[0] == 1, frame[1] == 0x80, (14...61).contains(frame[2]),
              frame[3] == 0x50, frame[4] == 0x49, frame[5] == 8, frame[14] == 2,
              frame[15] == 1 else { return nil }
        switch frame[13] {
        case 0x21 where frame[16] <= 100: return .battery(Int(frame[16]))
        case 0x2A where frame[16] <= 1: return .charging(frame[16] == 1)
        default: return nil
        }
    }

    struct PassiveState {
        static let lifetime: TimeInterval = 300
        private var reached: Bool?
        private var battery: (percent: Int, at: TimeInterval)?
        private var charging: (state: Bool, at: TimeInterval)?

        mutating func observe(_ push: Push, now: TimeInterval) {
            switch push {
            case .link(let linked):
                if !linked || reached == false {
                    battery = nil
                    charging = nil
                }
                reached = linked
            case .battery(let percent):
                if reached != false { battery = (percent, now) }
            case .charging(let state):
                if reached != false { charging = (state, now) }
            }
        }

        func status(now: TimeInterval) -> Status? {
            if reached == false { return .offline }
            guard let battery, now - battery.at < Self.lifetime else { return nil }
            let state = charging.flatMap { now - $0.at < Self.lifetime ? $0.state : nil }
            return .battery(battery.percent, charging: state)
        }
    }

    // Persistent asynchronous input registration is needed to catch transitions
    // between refreshes. These collections are always opened nonexclusively.
    private final class PassiveInput: @unchecked Sendable {
        static let shared = PassiveInput()
        private let lock = NSLock()
        private let workers = DispatchQueue(label: "WB-001.RazerAudioInput", qos: .utility, attributes: .concurrent)
        private let activeInterest: TimeInterval = 310 // Longer than the maximum app refresh interval.
        private let retryWait: TimeInterval = 30

        private struct Entry {
            var lastSeen: TimeInterval
            var retryAt: TimeInterval = 0
            var listening = false
            var state = PassiveState()
        }

        private var devices: [UInt64: Entry] = [:]
        private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

        func snapshot(_ device: VendorUSBDevice, model: Model, decode: @escaping ([UInt8]) -> Push?) -> Status? {
            let time = now
            let (start, status) = lock.withLock {
                devices = devices.filter { $0.value.listening || time - $0.value.lastSeen <= activeInterest }
                var entry = devices[device.hostID] ?? Entry(lastSeen: time)
                entry.lastSeen = time
                let start = !entry.listening && entry.retryAt <= time
                if start { entry.listening = true }
                devices[device.hostID] = entry
                return (start, entry.state.status(now: time))
            }
            if start {
                workers.async { self.listen(device, endpoint: model.endpoint, decode: decode) }
            }
            return status
        }

        private func listen(_ device: VendorUSBDevice, endpoint: VendorHID.Endpoint, decode: ([UInt8]) -> Push?) {
            let host = device.hostID
            defer {
                lock.withLock {
                    devices[host]?.state = PassiveState()
                    devices[host]?.listening = false
                    devices[host]?.retryAt = now + retryWait
                }
            }
            do {
                try VendorHID.withSession(device: device, endpoint: endpoint, matchingReports: { handle in
                    guard endpoint.usage == 0 else { return true }
                    // IOHIDDeviceConformsTo treats a zero usage as a wildcard.
                    let primary = IOHIDDeviceGetProperty(handle, kIOHIDPrimaryUsageKey as CFString) as? NSNumber
                    return primary?.intValue == 0
                }) { session in
                    while lock.withLock({ devices[host].map { now - $0.lastSeen <= activeInterest } == true }) {
                        let before = now
                        do {
                            let report = try session.receive(timeout: 2) { decode($0) != nil }
                            guard let push = decode(report) else { continue }
                            lock.withLock { devices[host]?.state.observe(push, now: now) }
                        } catch VendorHID.Failure.timeout {
                            // A stopped or detached run loop can return immediately.
                            if now - before < 1 { return }
                        }
                    }
                }
            } catch {
                // Normal discovery leaves the headset visible with an unknown level.
            }
        }
    }
}
