import Foundation

enum RongyuanReplay {
    static func run() throws {
        let device = VendorUSBDevice(vendor: 0x3151, product: 0x5026, hostID: 1,
                                     productName: "2.4G Wireless Keyboard", id: "receiver", connection: "USB")
        precondition(RongyuanBattery.supports(device))
        precondition(!RongyuanBattery.supports(.init(vendor: 0x3151, product: 0x5031, hostID: 1,
                                                   productName: device.productName, id: "other", connection: "USB")))
        precondition(!RongyuanBattery.supports(.init(vendor: 0x3151, product: 0x5026, hostID: 1,
                                                   productName: "2.4G Wireless Mouse", id: "other", connection: "USB")))
        precondition(RongyuanBattery.endpoint.matches(usagePage: 0xFFFF, usage: 2, interfaceNumber: 2,
                                                    inputSize: nil, outputSize: nil, featureSize: 64))
        precondition(!RongyuanBattery.endpoint.matches(usagePage: 0xFFFF, usage: 2, interfaceNumber: 1,
                                                     inputSize: nil, outputSize: nil, featureSize: 64))

        let awake: [UInt8] = [0, 0x3C, 0x64, 0, 1, 1, 1, 2, 1] + Array(repeating: 0, count: 55)
        var requests: [[UInt8]] = []
        let picked = try RongyuanBattery.read(send: { requests.append($0) }, receive: { awake })
        precondition(requests == [[0xF7] + Array(repeating: 0, count: 63)])
        precondition(picked == .init(keyboard: 60, mouse: nil))
        let rows = RongyuanBattery.rows(for: device, status: picked, unavailable: "protocol.noReading")
        precondition(rows.count == 1 && rows[0].id == "receiver-keyboard" && rows[0].category == .keyboard)
        precondition(rows[0].reading == 60 && rows[0].charging == false)

        var asleep = awake
        asleep[3] = 1
        let stale = RongyuanBattery.decode(asleep)
        precondition(stale == .init(keyboard: nil, mouse: nil))
        let noLink = RongyuanBattery.rows(for: device, status: stale, unavailable: "protocol.noReading")
        precondition(noLink.count == 1 && noLink[0].category == .receiver && noLink[0].reading == nil)
        precondition(RongyuanBattery.decode(awake) == picked)

        var twoSlots = awake
        twoSlots[4] = 0
        twoSlots[1] = 0
        precondition(RongyuanBattery.decode(twoSlots) == .init(keyboard: 0, mouse: 100))
        twoSlots[1] = 101
        precondition(RongyuanBattery.decode(twoSlots) == .init(keyboard: nil, mouse: 100))
        twoSlots[4] = 2
        precondition(RongyuanBattery.decode(twoSlots) == nil)
        precondition(RongyuanBattery.decode(Array(repeating: 0, count: 64)) == nil)
        precondition(RongyuanBattery.decode(Array(awake.dropLast())) == nil)
        precondition(RongyuanBattery.decode([0] + awake) == nil)
        print("PASS Rongyuan F7 captured awake/sleep and separate live slots")
    }
}
