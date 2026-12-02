import Foundation

enum SteelSeriesReplay {
    private enum Failure: Error { case missingReply }

    static func run() throws {
        let receiver = SteelSeriesBattery.model(vendor: 0x1038, product: 0x1858)!
        let cable = SteelSeriesBattery.model(vendor: 0x1038, product: 0x185A)!
        precondition(SteelSeriesBattery.request(receiver) == frame([0xD2]))
        precondition(SteelSeriesBattery.request(cable) == frame([0x92]))
        precondition(SteelSeriesBattery.model(vendor: 0x1038, product: 0x1850) == nil)
        precondition(SteelSeriesBattery.model(vendor: 0x1532, product: 0x1858) == nil)

        // Aerox 9 sample in HaloBattery #79, 15% also shown by SteelSeries GG.
        let sample = frame([0xD2, 4, 0, 0x2E, 0x34])
        precondition(SteelSeriesBattery.reply(sample, model: receiver) ==
                     .init(percent: 15, charging: false, precision: .quantized))
        precondition(SteelSeriesBattery.reply(sample, model: cable) == nil)
        precondition(SteelSeriesBattery.reply(frame([0xD2, 0x81]), model: receiver) ==
                     .init(percent: 0, charging: true, precision: .quantized))
        precondition(SteelSeriesBattery.reply(frame([0x92, 0xD0]), model: cable) ==
                     .init(percent: 80, charging: true, precision: .reportedPercent))
        precondition(SteelSeriesBattery.reply(frame([0x40, 0xFF]), model: receiver) == nil)
        precondition(SteelSeriesBattery.reply(frame([0xD2, 101]), model: receiver) == nil)
        precondition(SteelSeriesBattery.reply(frame([0xD2, 0]), model: receiver) == nil)
        precondition(SteelSeriesBattery.reply([0xD2, 4], model: receiver) == nil)
        let gen2 = SteelSeriesBattery.model(vendor: 0x1038, product: 0x1890)!
        precondition(SteelSeriesBattery.reply(frame([0xD2, 0, 43, 0]), model: gen2) ==
                     .init(percent: 43, charging: false, precision: .reportedPercent))
        precondition(SteelSeriesBattery.reply(frame([0xD2, 2, 100, 0]), model: gen2)?.full == true)
        precondition(SteelSeriesBattery.reply(frame([0xD2, 1, 0xFF, 0]), model: gen2) == nil)
        precondition(SteelSeriesBattery.reply(frame([0x40, 0xFF, 0, 0]), model: gen2) == nil)
        let rival = SteelSeriesBattery.model(vendor: 0x1038, product: 0x1726)!
        precondition(rival.endpoint.interfaceNumber == 0 && SteelSeriesBattery.request(rival) == frame([0xAA, 1]))
        precondition(SteelSeriesBattery.reply([62, 0, 1], model: rival) ==
                     .init(percent: 62, charging: true, precision: .reportedPercent))
        precondition(SteelSeriesBattery.reply(frame([0xAA, 63, 0, 0]), model: rival)?.percent == 63)
        precondition(SteelSeriesBattery.reply(frame([0, 0, 0]), model: rival) == nil)
        precondition(SteelSeriesBattery.reply(frame([63, 0, 1, 9]), model: rival) == nil)
        try rivalProStation()
        print("PASS SteelSeries Aerox and Rival report echo, sleep, percentage and stepped levels")
    }

    private static func rivalProStation() throws {
        let station = SteelSeriesBattery.model(vendor: 0x1038, product: 0x1880)!
        let endpoint = station.endpoint
        precondition(endpoint == .init(usagePage: 0xFFC0, usage: 1, interfaceNumber: 2, inputSize: 64, outputSize: 64))
        precondition(endpoint.matches(usagePage: 0xFFC0, usage: 1, interfaceNumber: 2,
                                      inputSize: 64, outputSize: 64, featureSize: nil))
        precondition(!endpoint.matches(usagePage: 0xFFC1, usage: 1, interfaceNumber: 2,
                                       inputSize: 64, outputSize: 64, featureSize: nil))
        precondition(!endpoint.matches(usagePage: 0xFFC0, usage: 1, interfaceNumber: 3,
                                       inputSize: 64, outputSize: 64, featureSize: nil))
        precondition(!endpoint.matches(usagePage: 0xFFC0, usage: 1, interfaceNumber: 2,
                                       inputSize: 64, outputSize: nil, featureSize: nil))
        precondition(SteelSeriesBattery.model(vendor: 0x1038, product: 0x1882) == nil)
        precondition(SteelSeriesBattery.model(vendor: 0x1532, product: 0x1880) == nil)
        let receiver = VendorUSBDevice(vendor: 0x1038, product: 0x1882, hostID: 1,
                                       productName: nil, id: "replay", connection: "USB")
        let listing = SteelSeriesBattery.samples(for: receiver)?.first
        precondition(listing?.name == station.name && listing?.detail == "protocol.noReading" && listing?.reading == nil)

        let link = frame([0xBC, 0, 1])
        let disconnected = frame([0xBC, 0, 0])
        let chargingSpare = frame([0x92, 0, 61, 1, 83])
        let unavailable = frame([0x92, 0, 0xFF, 1, 83])
        let wrongStatus = frame([0x92, 1, 43, 1, 83])
        let invalidLevel = frame([0x92, 0, 101, 1, 83])
        var commands: [[UInt8]] = []
        let status = try SteelSeriesBattery.readRivalPro(model: station) { request, accepts in
            commands.append(request)
            let replies = request.first == 0xBC
                ? [chargingSpare, frame([0xBC, 0, 2]), link]
                : [link, Array(chargingSpare.prefix(5)), wrongStatus, invalidLevel, chargingSpare]
            guard let reply = replies.first(where: accepts) else { throw Failure.missingReply }
            return reply
        }
        precondition(commands == [frame([0xBC]), frame([0x92])])
        precondition(status == .battery(.init(percent: 61, charging: false, precision: .reportedPercent)))
        precondition(SteelSeriesBattery.reply(frame([0x92, 0, 0, 0, 0xFF]), model: station)?.percent == 0)

        commands.removeAll()
        let offline = try SteelSeriesBattery.readRivalPro(model: station) { request, accepts in
            commands.append(request)
            precondition(accepts(disconnected))
            return disconnected
        }
        precondition(commands == [frame([0xBC])] && offline == .unlinked)

        let unread = try SteelSeriesBattery.readRivalPro(model: station) { request, accepts in
            let reply = request.first == 0xBC ? link : unavailable
            precondition(accepts(reply))
            return reply
        }
        precondition(unread == .unknown)
    }

    private static func frame(_ prefix: [UInt8]) -> [UInt8] {
        prefix + Array(repeating: 0, count: 64 - prefix.count)
    }
}
