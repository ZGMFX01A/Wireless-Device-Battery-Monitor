import Foundation

enum HyperXAdditionalReplay {
    private typealias Battery = HyperXAdditionalBattery

    static func run() throws {
        try cloudFlight()
        try cloudII()
        try cloudStinger()
        try pulsefire()
        try coveredHyperXVariants()
        print("PASS HyperX Flight/Flight S/PS, Cloud II, Stinger Core and Pulsefire Haste 2/Core/Mini/Dart query and stale-frame replay")
    }

    private static func cloudII() throws {
        let hp = model(device(0x03F0, 0x0696))
        let kingston = model(device(0x0951, 0x1718))
        precondition(hp.endpoints == [.init(usagePage: 0xFF90, usage: 0x0303, interfaceNumber: 3, inputSize: 20, outputSize: 52)])
        precondition(kingston.endpoints == [.init(usagePage: 0xFF13, usage: 1, interfaceNumber: 3, outputSize: 62)])
        precondition(Battery.model(vendor: 0x0951, product: 0x0696) == nil)
        let hpLevel = frame([0x06, 0xFF, 0xBB, 2, 0, 0x0F, 0x4E, 66], size: 20)
        let hpCharge = frame([0x06, 0xFF, 0xBB, 3, 1], size: 20)
        var requests: [Battery.Query] = []
        let hpStatus = try Battery.readOutput(model: hp) { query, accepts in
            requests.append(query)
            return try first([hpCharge, hpLevel], accepts: accepts)
        }
        precondition(requests == [.cloudIIHP, .cloudIIHPCharge])
        precondition(requests[0].bytes == frame([0x06, 0xFF, 0xBB, 2], size: 52))
        precondition(requests[1].bytes == frame([0x06, 0xFF, 0xBB, 3], size: 52))
        precondition(hpStatus == .battery(percent: 66, charge: .charging))

        requests.removeAll()
        let kingstonLevel = frame([0x0B, 0, 0xBB, 2, 0, 0, 0, 57], size: 64)
        let kingstonCharge = frame([0x0B, 0, 0xBB, 3, 0], size: 62)
        let kingstonStatus = try Battery.readOutput(model: kingston) { query, accepts in
            requests.append(query)
            return try first([hpCharge, kingstonCharge, kingstonLevel], accepts: accepts)
        }
        precondition(requests == [.flightS, .cloudIIKingstonCharge])
        precondition(requests[1].bytes[15] == 3 && requests[1].bytes.count == 62)
        precondition(kingstonStatus == .battery(percent: 57, charge: .onBattery))
    }

    private static func cloudFlight() throws {
        let flight = device(0x0951, 0x1723)
        let old = model(flight)
        let s = model(device(0x0951, 0x16EA))
        precondition(old.endpoints == [
            .init(usagePage: 0xFF53, usage: 0x0303, inputSize: 20, outputSize: 20),
            .init(usagePage: 0xFF90, usage: 0x0303, inputSize: 20, outputSize: 20)
        ])
        precondition(s.endpoints == [.init(usagePage: 0xFF13, usage: 1, interfaceNumber: 5, outputSize: 62)])
        precondition(old.query?.reportID == 0x21 && old.query?.bytes == frame([0x21, 0xFF, 0x05], size: 20))
        precondition(s.query?.reportID == 0x06 &&
                     s.query?.bytes == frame([6, 0, 2, 0, 0x9A, 0, 0, 0x68, 0x4A, 0x8E, 0x0A, 0, 0, 0, 0xBB, 2], size: 62))
        precondition(Battery.model(vendor: 0x03F0, product: 0x1723) == nil)
        precondition(Battery.model(vendor: 0x0951, product: 0x16EB) == nil)

        // A captured 0951:1723 cell voltage from MyFinder's Cloud Flight compatibility entry.
        let at3958 = frame([0x21, 0xFF, 0x05, 0x0F, 0x76], size: 20)
        let oldStatus = try Battery.readOutput(model: old) { query, accepts in
            precondition(query == .flight)
            return try first([frame([0x21, 0xFF, 0x06, 0x0F, 0x76], size: 20),
                              frame([0x21, 0xFF, 0x05], size: 20), at3958], accepts: accepts)
        }
        precondition(oldStatus == .battery(percent: 95, charge: .onBattery, estimated: true))
        let estimated = Battery.sample(flight, model: old, status: oldStatus)
        precondition(estimated.percentageLabel == "≈95%" && estimated.precision == .estimated && estimated.detail == "protocol.estimatedVoltage")
        let charging = Battery.outputReply(frame([0x21, 0xFF, 0x05, 0x10, 0x0C], size: 15), format: .flight)
        precondition(charging == .chargingWithoutLevel && Battery.sample(flight, model: old, status: charging).reading == nil)
        precondition(Battery.outputReply([0x64, 0x03], format: .flight) == .offline)
        precondition(Battery.outputReply(Array(at3958.prefix(14)), format: .flight) == nil)

        let macFlightS = frame([0x0B, 0, 0xBB, 2, 0, 0x0F, 0x76, 77], size: 12)
        let windowsFlightS = frame([0x06, 0, 0xBB, 2, 0, 0x0F, 0x76, 77], size: 62)
        let bootGlitch = frame([0x0B, 0, 0xBB, 2, 0, 0x0F, 0x76, 0], size: 12)
        let validEmpty = frame([0x0B, 0, 0xBB, 2, 0, 0x0D, 0x10, 0], size: 12)
        let off = frame([0x0B, 0, 0xBB, 1, 3], size: 12)
        precondition(Battery.outputReply(macFlightS, format: .flightS) == .battery(percent: 77, charge: .unknown))
        precondition(Battery.outputReply(windowsFlightS, format: .flightS) == .battery(percent: 77, charge: .unknown))
        precondition(Battery.outputReply(bootGlitch, format: .flightS) == nil)
        precondition(Battery.outputReply(validEmpty, format: .flightS) == .battery(percent: 0, charge: .unknown))
        precondition(Battery.outputReply(Array(macFlightS.prefix(11)), format: .flightS) == nil)
        let poweredOff = try Battery.readOutput(model: s) { _, accepts in
            try first([bootGlitch, off, macFlightS], accepts: accepts)
        }
        precondition(poweredOff == .offline)
    }

    private static func cloudStinger() throws {
        let hp = model(device(0x03F0, 0x0A93))
        let dts = model(device(0x03F0, 0x0A8E))
        let kingston = model(device(0x0951, 0x170B))
        precondition(hp.name.contains("PlayStation") && dts.name.contains("DTS") && kingston.name.contains("7.1"))
        precondition(hp.endpoints == [.init(usagePage: 0xFF00, usage: 1, interfaceNumber: 3)])
        precondition(Battery.model(vendor: 0x0951, product: 0x0A93) == nil)
        let size = 65
        let link = frame([0xFF, 0x07, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1], size: size)
        let unlinked = frame([0xFF, 0x07, 0], size: size)
        let stale = frame([0xFF, 0x01, 0, 0, 0, 0, 0, 0, 0, 3, 0, 0xD0, 0x0D], size: size)
        let measured = frame([0xFF, 0x12, 0x05, 0, 0, 0, 0, 0, 0, 3, 0, 0xD7, 0x0E], size: size)
        let full = frame([0xFF, 0x12, 0x05, 0, 0, 0, 0, 0, 0, 6], size: size)
        var received = [stale, link, stale, measured]
        var requests: [Battery.Query] = []
        let result = try Battery.readStinger(model: hp, featureSize: size, send: { requests.append($0) }, receive: { received.removeFirst() })
        precondition(result == .battery(percent: 52, charge: .onBattery, estimated: true))
        precondition(requests.count == 2 && requests.allSatisfy { $0.bytes.count == size && $0.reportID == 0xFF })
        precondition(requests[0].bytes == frame([0xFF, 7, 0, 0xFD, 4, 0, 0, 2, 0x82, 3, 5, 0x29, 0x0F, 0, 0, 3, 0x68, 0x10], size: size))
        precondition(requests[1].bytes == frame([0xFF, 7, 0, 0xFD, 4, 0x0C, 0xF1, 2, 1, 4, 0xF0, 0x0C], size: size))

        requests.removeAll()
        received = [unlinked]
        let oldLink = try Battery.readStinger(model: kingston, featureSize: size, send: { requests.append($0) }, receive: { received.removeFirst() })
        precondition(oldLink == .offline && requests.count == 1)

        let rawDevice = device(0x0951, 0x1713)
        let rawModel = model(rawDevice)
        precondition(rawModel.endpoints == [.init(usagePage: 0xFF00, usage: 1, interfaceNumber: 3, featureSize: 64)])
        let rawSize = 64
        // A constructed frame with the 3702 mV observation documented for 1713 by BatteryTray.
        let exactVoltage = frame([0xFF, 0x12, 0x05, 0xFE, 0x0C, 4, 0x1F, 0x0B, 1, 3, 5, 0x76, 0x0E])
        received = [Array(link.prefix(rawSize)), Array(stale.prefix(rawSize)), exactVoltage]
        requests.removeAll()
        let raw = try Battery.readStinger(model: rawModel, featureSize: rawSize, send: { requests.append($0) }, receive: { received.removeFirst() })
        let rawSample = Battery.sample(rawDevice, model: rawModel, status: raw)
        precondition(requests.count == 2 && rawSample.batteryLabel == "3702 mV" && rawSample.percent == nil)
        var offWithVoltage = Array(link.prefix(rawSize))
        offWithVoltage[11] = 3
        requests.removeAll()
        let rawOff = try Battery.readStinger(model: rawModel, featureSize: rawSize, send: { requests.append($0) }, receive: { offWithVoltage })
        precondition(rawOff == .offline && requests.count == 1)
        let unverified = Battery.samples(for: device(0x03F0, 0x0B93))
        precondition(unverified?.first?.name == "HyperX Cloud Stinger Core Wireless (PlayStation)"
                     && unverified?.first?.hasBatteryReading == false)

        received = [link, full]
        let topped = try Battery.readStinger(model: dts, featureSize: size, send: { _ in }, receive: { received.removeFirst() })
        precondition(topped == .battery(percent: 100, charge: .full))
        do {
            _ = try Battery.readStinger(model: hp, featureSize: 31, send: { _ in preconditionFailure("invalid endpoint wrote a report") },
                                        receive: { preconditionFailure("invalid endpoint read a report") })
            preconditionFailure("invalid feature length accepted")
        } catch VendorHID.Failure.endpoint {}

        requests.removeAll()
        var reads = 0
        do {
            _ = try Battery.readStinger(model: dts, featureSize: size, send: { requests.append($0) }, receive: {
                reads += 1
                return reads == 1 ? link : stale
            })
            preconditionFailure("stale features returned a level")
        } catch VendorHID.Failure.timeout {}
        precondition(requests.count == 2 && reads == 11)
    }

    private static func pulsefire() throws {
        let haste = model(device(0x03F0, 0x028E))
        let wiredDevice = device(0x03F0, 0x048E)
        let wired = model(wiredDevice)
        let dart = model(device(0x0951, 0x16E1))
        let newHaste = model(device(0x03F0, 0x0F98))
        precondition(haste.endpoints == [.init(usagePage: 0xFF00, usage: 1, interfaceNumber: 2, inputSize: 64, outputSize: 64)])
        precondition(haste.query?.reportID == 0 && haste.query?.bytes == frame([0x51]) && dart.query == haste.query)
        precondition(Battery.model(vendor: 0x0951, product: 0x028E) == nil)
        precondition(Battery.model(vendor: 0x03F0, product: 0x0F98, productName: "HyperX Pulsefire Haste 2 Mini")?.name
                     == "HyperX Pulsefire Haste 2 Mini")
        precondition(newHaste.name == "HyperX Pulsefire Haste 2")

        let fullCable = Battery.outputReply(frame([0x51, 0, 0, 3, 100, 2]), format: .haste)
        let wiredSample = Battery.sample(wiredDevice, model: wired, status: fullCable)
        precondition(wiredSample.percent == 100 && wiredSample.detail == "protocol.charged" && wiredSample.connection == "USB")
        precondition(Battery.outputReply(frame([0x51, 0, 0, 3, 0, 0]), format: .haste) == nil)
        precondition(Battery.outputReply(frame([0x51, 0, 0, 3, 0xFF, 0]), format: .haste) == nil)
        precondition(Battery.outputReply(frame([0x51, 0, 0, 3, 69, 0]), format: .dart) == .battery(percent: 69, charge: .onBattery))
        precondition(Battery.outputReply(frame([0x51, 0, 2, 0xEC, 5, 0]), format: .dart) == .unavailable)
        precondition(Battery.outputReply(frame([0, 0x51, 0, 0, 3, 69, 0], size: 65), format: .dart) == nil)

        var commands: [Battery.Query] = []
        let level = try Battery.readOutput(model: newHaste) { query, accepts in
            commands.append(query)
            if query == .rfLink {
                return try first([frame([0x53, 0x01, 2]), frame([0x51, 0x02, 89]), frame([0x53, 0x01, 1])], accepts: accepts)
            }
            // The 54% payload is from the real Haste 2 NGENUITY startup capture.
            return try first([frame([0x51, 0x02, 101]), frame([0x51, 0x02, 0x36, 0, 0x1A, 0, 0, 0x0F, 1, 0])], accepts: accepts)
        }
        precondition(commands == [.rfLink, .rfBattery] && level == .battery(percent: 54, charge: .onBattery))
        precondition(commands[0].reportID == 0x52 && commands[0].bytes == frame([0x52, 0x01]))
        precondition(commands[1].reportID == 0x50 && commands[1].bytes == frame([0x50, 0x02]))
        precondition(Battery.outputReply(frame([0x51, 0x02, 0, 0xFF]), format: .universal) == .battery(percent: 0, charge: .unknown))
        commands.removeAll()
        let asleep = try Battery.readOutput(model: newHaste) { query, accepts in
            commands.append(query)
            return try first([frame([0x53, 0x01, 0]), frame([0x53, 0x01, 1])], accepts: accepts)
        }
        precondition(commands == [.rfLink] && asleep == .offline)
    }

    private static func coveredHyperXVariants() throws {
        let playStation = device(0x0951, 0x1749)
        let flightPS = model(playStation)
        precondition(flightPS.endpoints == [.init(usagePage: 0xFF90, usage: 0x0303, interfaceNumber: 3,
                                                   inputSize: 20, outputSize: 20)])
        let flight = try Battery.readOutput(model: flightPS) { query, accepts in
            precondition(query == .flight && query.bytes == frame([0x21, 0xFF, 0x05], size: 20))
            // The raw level bytes for 4098 mV are from franco314's 1749 hardware.
            let voltage: [UInt8] = [0x21, 0xFF, 0x05, 0x10, 0x02]
            return try first([[0x64, 0x03], frame(voltage, size: 15), frame(voltage, size: 20)], accepts: accepts)
        }
        let raw = Battery.sample(playStation, model: flightPS, status: flight)
        precondition(raw.batteryLabel == "4098 mV" && raw.percentageLabel == nil && raw.precision == nil && !raw.charging)
        precondition(Battery.outputReply(frame([0x21, 0xFF, 0x05, 0x10, 0x14], size: 20),
                                        format: .flightPlayStation) == .voltage(millivolts: 4116))

        let dartCable = device(0x0951, 0x16E2)
        let dart = model(dartCable)
        precondition(dart.endpoints == [.init(usagePage: 0xFF13, usage: 1, interfaceNumber: 1, inputSize: 64, outputSize: 64)])
        let heartbeat = try Battery.readOutput(model: dart) { query, accepts in
            precondition(query.reportID == 0 && query.bytes == frame([0x51]))
            let malformed = frame([0x51, 0, 0, 3, 101, 1, 0x0F, 0x66, 0x10])
            let valid = frame([0x51, 0, 0, 3, 98, 1, 0x0F, 0x66, 0x10, 0, 0x40])
            return try first([malformed, valid], accepts: accepts)
        }
        let reading = Battery.sample(dartCable, model: dart, status: heartbeat)
        precondition(reading.connection == "USB" && reading.percent == 98 && reading.charging)
        let uninitialized = frame([0x51, 0, 0, 3, 0, 0, 0x0F, 0, 0, 0, 0x40])
        precondition(Battery.outputReply(uninitialized, format: .dartWired) == .unavailable)
        precondition(Battery.outputReply(frame([0x51, 0, 0, 2, 0xEC, 5]), format: .dartWired) == .unavailable)

        for pid in [0x068E, 0x0C8C] {
            let known = device(0x03F0, pid)
            precondition(model(known).endpoints.isEmpty)
            let inactive = Battery.samples(for: known)
            precondition(inactive?.count == 1 && inactive?[0].reading == nil && inactive?[0].detail == "protocol.noReading")
        }

        precondition(Battery.matchesUniversalReports(input: [0x51, 0x53, 0xFB], output: [0x50, 0x52, 0x40]))
        precondition(!Battery.matchesUniversalReports(input: [0x51], output: [0x50, 0x52]))
        precondition(!Battery.matchesUniversalReports(input: [0x51, 0x53], output: [0x50]))
        for (pid, expected) in [(0x0AB5, "HyperX Pulsefire Haste 2 Core Wireless"),
                                (0x0DA0, "HyperX Pulsefire Haste 2 Mini")] {
            let mouse = model(device(0x03F0, pid))
            precondition(mouse.name == expected)
            precondition(mouse.endpoints == [.init(usagePage: 0xFF00, usage: 1, inputSize: 64, outputSize: 64)])
            var commands: [Battery.Query] = []
            let battery = try Battery.readOutput(model: mouse) { query, accepts in
                commands.append(query)
                if query == .rfLink { throw VendorHID.Failure.timeout }
                return try first([frame([0x53, 1, 0]), frame([0x51, 2, 70, 0])], accepts: accepts)
            }
            precondition(commands == [.rfLink, .rfBattery] && battery == .battery(percent: 70, charge: .onBattery))
        }
        var receiver = Battery.HasteLinkObservation()
        var otherReceiver = Battery.HasteLinkObservation()
        let forty = Battery.Status.battery(percent: 40, charge: .onBattery)
        let seventy = Battery.Status.battery(percent: 70, charge: .onBattery)
        precondition(receiver.apply(seventy, now: 10) == seventy)
        precondition(receiver.apply(.offline, now: 11) == .offline)
        precondition(receiver.apply(nil, now: 12) == nil)
        precondition(receiver.apply(forty, now: 13) == .unavailable)
        precondition(otherReceiver.apply(seventy, now: 13) == seventy)
        precondition(receiver.apply(forty, now: 18.99) == .unavailable)
        precondition(receiver.apply(seventy, now: 19) == seventy)
    }

    private static func frame(_ prefix: [UInt8], size: Int = 64) -> [UInt8] {
        prefix + Array(repeating: 0, count: size - prefix.count)
    }

    private static func first(_ frames: [[UInt8]], accepts: ([UInt8]) -> Bool) throws -> [UInt8] {
        guard let response = frames.first(where: accepts) else { throw VendorHID.Failure.timeout }
        return response
    }

    private static func device(_ vid: Int, _ pid: Int) -> VendorUSBDevice {
        .init(vendor: vid, product: pid, hostID: 1, productName: nil, id: "hyperx-replay", connection: "USB")
    }

    private static func model(_ device: VendorUSBDevice) -> Battery.Model {
        Battery.model(vendor: device.vendor, product: device.product, productName: device.productName)!
    }
}
