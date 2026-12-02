import Foundation

enum RazerAdditionalAudioReplay {
    private typealias Driver = RazerAdditionalAudioBattery

    static func run() throws {
        try hyperSpeed()
        try barracudaChroma()
        try passiveV3()
        try passiveBarracudaPro()
        print("PASS Razer HyperSpeed and Chroma GET reports, wired domain, and passive V3 and Barracuda Pro notifications")
    }

    private static func hyperSpeed() throws {
        let radio = model(0x0565)
        let cable = model(0x056E)
        let kraken = model(0x056B)
        precondition(radio.endpoint == .init(usagePage: 0xFF14, usage: 1, interfaceNumber: 3, inputSize: 64, outputSize: 64))
        precondition(cable.endpoint == radio.endpoint)
        precondition(kraken.endpoint == .init(usagePage: 0xFF14, usage: 1, inputSize: 64, outputSize: 64))
        precondition(Driver.model(vendor: 0x1B1C, product: 0x0565) == nil)
        precondition(Driver.model(vendor: 0x1532, product: 0x056C) == nil) // Already handled by RazerAudioBattery.
        for blocked in [0x0536, 0x054E, 0x0550, 0x0552, 0x0555, 0x0583, 0x1014, 0x101B, 0x0A4E, 0x0A55] {
            precondition(Driver.model(vendor: 0x1532, product: blocked) == nil)
        }

        var requests: [Driver.Query] = []
        let status = try Driver.read(model: radio, sequence: 31) { query, accepts in
            requests.append(query)
            let valid = reply(query, value: query.command == .battery ? 74 : 1)
            var stale = valid
            stale[2] = 0x62
            setChecksum(&stale, whole: false)
            var malformed = valid
            malformed[62] ^= 0x80
            return try first([stale, malformed, valid], accepts: accepts)
        }
        precondition(requests.count == 2 && requests[0].reportID == 2 && requests[0].bytes[2] == 0x7F)
        precondition(requests[0].bytes[9] == 0x80 && requests[0].bytes[10] == 0x21)
        precondition(requests[1].bytes[2] == 0x60 && requests[1].bytes[10] == 0x2A)
        precondition(status == .battery(74, charging: true))

        for wiredModel in [cable, kraken] {
            let wired = try Driver.read(model: wiredModel, sequence: 3) { query, accepts in
                precondition(query.bytes[0] == 2 && query.bytes[9] == 0)
                guard query.command == .battery else { throw VendorHID.Failure.timeout }
                var alternateDomain = reply(query, value: 72, fullChecksum: true)
                alternateDomain[9] = 0x80
                setChecksum(&alternateDomain, whole: true)
                return try first([alternateDomain], accepts: accepts)
            }
            precondition(wired == .battery(72, charging: nil))
            let sample = Driver.sample(device(0x056E), model: wiredModel, status: wired)
            precondition(sample.connection == "USB" && sample.detail == "protocol.chargeUnknown")
        }
    }

    private static func barracudaChroma() throws {
        let chroma = model(0x0574)
        precondition(chroma.endpoint.interfaceNumber == 3)
        var queries: [Driver.Query] = []
        let status = try Driver.read(model: chroma, sequence: 17) { query, accepts in
            queries.append(query)
            precondition(query.bytes[2] == 0x60 && query.bytes[9] == 0x80)
            let exact = reply(query, value: query.command == .battery ? 97 : 0)
            var event = exact
            event[1] = 0x0A
            event[11] = 2
            setChecksum(&event, whole: false)
            let extra = reply(query, value: 10, fullChecksum: true)
            return try first([event, extra, exact], accepts: accepts)
        }
        precondition(queries.map(\.command) == [.battery, .charging])
        precondition(queries[0].bytes[62] == 0xC7)
        precondition(status == .battery(97, charging: false))
    }

    private static func passiveV3() throws {
        for pid in [0x0576, 0x0577, 0x0579, 0x057A] {
            let v3 = model(pid)
            precondition(v3.endpoint == .init(usagePage: 0xFF14, usage: 1, interfaceNumber: 5, inputSize: 64))
            let active = try Driver.read(model: v3, sequence: 0) { _, _ in
                preconditionFailure("V3 routed an active query")
            }
            precondition(active == nil)
        }

        // Synapse's link-up push capture on 057A in HaloBattery #292.
        var realLink = padded([0x02, 0x02, 0x60, 0, 0, 0, 6, 0, 0, 0, 0x20, 2, 2, 1])
        realLink[62] = 0x47
        precondition(Driver.v3Push(realLink) == .link(true))
        let battery = push(property: 0x21, value: 97)
        let charging = push(property: 0x2A, value: 1)
        precondition(Driver.v3Push(battery) == .battery(97))
        precondition(Driver.v3Push(charging) == .charging(true))
        precondition(Driver.v3Push(push(property: 0x21, value: 0xFF)) == nil)
        precondition(Driver.v3Push(push(property: 0x2A, value: 2)) == nil)
        var immediateAck = battery
        immediateAck[11] = 1
        setChecksum(&immediateAck, whole: true)
        precondition(Driver.v3Push(immediateAck) == nil)
        var corrupt = battery
        corrupt[62] ^= 1
        precondition(Driver.v3Push(corrupt) == nil)

        var state = Driver.PassiveState()
        precondition(state.status(now: 10) == nil)
        state.observe(.link(true), now: 10)
        state.observe(.charging(true), now: 11)
        state.observe(.battery(97), now: 12)
        state.observe(.link(true), now: 12)
        precondition(state.status(now: 12) == .battery(97, charging: true))
        precondition(state.status(now: 311) == .battery(97, charging: nil))
        precondition(state.status(now: 312) == nil)
        state.observe(.link(false), now: 313)
        state.observe(.battery(96), now: 314)
        precondition(state.status(now: 314) == .offline)
        state.observe(.link(true), now: 315)
        precondition(state.status(now: 315) == nil)
        state.observe(.battery(95), now: 316)
        precondition(state.status(now: 316) == .battery(95, charging: nil))
    }

    private static func passiveBarracudaPro() throws {
        let barracuda = model(0x053A)
        precondition(barracuda.endpoint == .init(usagePage: 0xFF00, usage: 0, interfaceNumber: 3, inputSize: 64))
        let active = try Driver.read(model: barracuda, sequence: 0) { _, _ in
            preconditionFailure("Barracuda Pro routed an active query")
        }
        precondition(active == nil)

        // The capture in HaloBattery #10 reports 34% in a reply and a notification.
        let reply = padded([0x01, 0x80, 0x0E, 0x50, 0x49, 0x08, 0xE8, 0x81, 0x42,
                            0x0D, 0, 4, 0, 0x21, 1, 1, 0x22])
        precondition(Driver.barracudaProPush(reply) == nil)
        var push = reply
        push[14] = 2
        precondition(Driver.barracudaProPush(push) == .battery(34))
        precondition(Driver.barracudaProPush(Array(push.dropLast())) == nil)

        var malformed = push
        malformed[15] = 0
        precondition(Driver.barracudaProPush(malformed) == nil)
        malformed = push
        malformed[16] = 101
        precondition(Driver.barracudaProPush(malformed) == nil)
        malformed = push
        malformed[4] = 0x41
        precondition(Driver.barracudaProPush(malformed) == nil)
        malformed = push
        malformed[2] = 13
        precondition(Driver.barracudaProPush(malformed) == nil)
        var charging = push
        charging[13] = 0x2A
        charging[16] = 0
        precondition(Driver.barracudaProPush(charging) == .charging(false))
        charging[16] = 2
        precondition(Driver.barracudaProPush(charging) == nil)

        var state = Driver.PassiveState()
        state.observe(.battery(34), now: 10)
        precondition(state.status(now: 309) == .battery(34, charging: nil))
        precondition(state.status(now: 310) == nil)
    }

    private static func model(_ pid: Int) -> Driver.Model { Driver.model(vendor: 0x1532, product: pid)! }

    private static func device(_ pid: Int) -> VendorUSBDevice {
        .init(vendor: 0x1532, product: pid, hostID: 1, productName: nil, id: "razer-replay", connection: "USB")
    }

    private static func padded(_ prefix: [UInt8]) -> [UInt8] {
        prefix + Array(repeating: 0, count: 64 - prefix.count)
    }

    private static func setChecksum(_ frame: inout [UInt8], whole: Bool) {
        frame[62] = frame[(whole ? 0 : 1)..<62].reduce(0, ^)
    }

    private static func reply(_ query: Driver.Query, value: UInt8, fullChecksum: Bool = false) -> [UInt8] {
        var frame = padded([0x02, 0x02, query.bytes[2], 0, 0, 0, 5, 0, 0x80, query.domain, query.command.rawValue, 1, 1, value])
        setChecksum(&frame, whole: fullChecksum)
        return frame
    }

    private static func push(property: UInt8, value: UInt8) -> [UInt8] {
        var frame = padded([0x02, 0x02, 0x60, 0, 0, 0, 5, 0, 0x80, 0x80, property, 2, 1, value])
        setChecksum(&frame, whole: true)
        return frame
    }

    private static func first(_ reports: [[UInt8]], accepts: ([UInt8]) -> Bool) throws -> [UInt8] {
        guard let result = reports.first(where: accepts) else { throw VendorHID.Failure.timeout }
        return result
    }
}
