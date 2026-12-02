import Foundation

enum NamedDeviceReplay {
    static func run() throws {
        precondition(AjazzBattery.supports(vendor: 0xA8A4, product: 0x2255, name: "AJAZZ AJ139 V2 MC"))
        precondition(AjazzBattery.supports(vendor: 0xA8A5, product: 0x2255, name: "AJ139 V2 MC"))
        precondition(!AjazzBattery.supports(vendor: 0xA8A5, product: 0x2255, name: "MCHOSE G7"))
        precondition(!AjazzBattery.supports(vendor: 0xA8A5, product: 0x2255, name: "AJ139 V2 APEX"))
        precondition(!AjazzBattery.supports(vendor: 0xA8A5, product: 0x2255, name: nil))
        precondition(AjazzBattery.request.count == 64)
        precondition(AjazzBattery.request.prefix(5) == [0x55, 0x30, 0xA5, 0x2E, 0x2E])
        precondition(AjazzBattery.reply(AjazzBattery.request) == nil)

        var ajazz = [UInt8](repeating: 0, count: 64)
        ajazz[0] = 0xAA
        ajazz[1] = 0x30
        ajazz[8] = 84
        ajazz[9] = 1
        precondition(AjazzBattery.reply(ajazz) == .init(percent: 84, onUSBPower: true))
        ajazz[9] = 2
        precondition(AjazzBattery.reply(ajazz) == nil)
        ajazz[9] = 0
        ajazz[8] = 0
        precondition(AjazzBattery.reply(ajazz) == nil)

        precondition(WeikavBattery.supports(vendor: 0x0C45, product: 0xFEF9, name: "NUT75 2.4G"))
        precondition(!WeikavBattery.supports(vendor: 0x0C45, product: 0xFEF9, name: "2.4G Wireless Receiver"))
        precondition(!WeikavBattery.supports(vendor: 0x05AC, product: 0x024F, name: "NUT75 2.4G"))
        precondition(WeikavBattery.request.count == 64)
        precondition(WeikavBattery.request.prefix(7) == [0xAA, 0x10, 0x30, 0, 0, 0, 1])
        precondition(WeikavBattery.reply(WeikavBattery.request) == nil)
        var nut75 = [UInt8](repeating: 0, count: 64)
        nut75[0] = 0x55
        nut75[1] = 0x10
        nut75[25] = 100
        precondition(WeikavBattery.reply(nut75) == 100)
        precondition(WeikavBattery.reply([0] + nut75) == nil)
        nut75[25] = 101
        precondition(WeikavBattery.reply(nut75) == nil)
        nut75[25] = 0
        precondition(WeikavBattery.reply(nut75) == nil)
        print("PASS AJAZZ V2 MC and WEIKAV NUT75 exact identity and reply layouts")
    }
}
