enum ArdorReplay {
    static func run() {
        let half: [UInt8] = [0x03, 0x00, 0x40, 0x33, 0x07]
        let threeQuarter: [UInt8] = [0x03, 0x00, 0x40, 0x73, 0x08]
        precondition(ArdorBattery.decode(half) == 50 && ArdorBattery.decode(threeQuarter) == 75)
        precondition(ArdorBattery.decode([3, 0, 0x40, 0x13, 0]) == 25)
        precondition(ArdorBattery.decode([3, 0, 0x40, 0xF3, 0]) == 100)
        precondition(ArdorBattery.decode([3, 0x24, 0x41, 0x01, 100]) == nil)
        precondition(ArdorBattery.decode([3, 0, 0x40, 0x51, 25]) == nil)
        precondition(ArdorBattery.decode([3, 0, 0x40, 0x53, 25]) == nil)
        precondition(ArdorBattery.decode(Array(half.dropLast())) == nil)
        var confirmation = ArdorBattery.Confirmation()
        precondition(!confirmation.accept(threeQuarter))
        precondition(!confirmation.accept(half))
        precondition(confirmation.accept([3, 0, 0x40, 0x33, 0x09]))
        print("PASS ARDOR Fury V2 passive two-report confirmation and quantized tiers")
    }
}
