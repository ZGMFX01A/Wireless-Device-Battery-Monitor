import Foundation

enum LamzuScyroxReplay {
    static func run() throws {
        testScope()
        try testLamzu()
        testScyrox()
        print("PASS LAMZU Aurora receiver identity and Scyrox S-center status fixtures")
    }

    private static func testScope() {
        typealias Battery = LamzuScyroxBattery
        precondition(Battery.model(vendor: 0x373E, product: 0x001C)?.name == "LAMZU Maya X")
        precondition(Battery.model(vendor: 0x37B0, product: 0x0011)?.name == "LAMZU Maya")
        precondition(Battery.model(vendor: 0x37B0, product: 0x0028)?.name == "LAMZU Atlantis Mini")
        precondition(Battery.model(vendor: 0x37B0, product: 0x0005)?.name == "LAMZU TACHI")
        precondition(Battery.model(vendor: 0x37B0, product: 0x000C)?.receiver == true)
        precondition(Battery.model(vendor: 0x37B0, product: 0x0048)?.receiver == true)
        precondition(Battery.model(vendor: 0x395A, product: 0x000D)?.name == "Scyrox V8S")
        precondition(Battery.model(vendor: 0x395A, product: 0x000B)?.name == "Scyrox V6S")
        precondition(Battery.model(vendor: 0x395A, product: 0x000E)?.receiver == true)
        precondition(Battery.model(vendor: 0x395A, product: 0x0008)?.receiver == true)
        for (vendor, product) in [(0x3554, 0xF5F7), (0x3554, 0xF50D), (0x395A, 0x0002),
                                  (0x395A, 0x0010), (0x37B0, 0xFFFF), (0x373E, 0x0001)] {
            precondition(Battery.model(vendor: vendor, product: product) == nil)
        }
        let lamzu = Battery.Family.lamzu.endpoint
        precondition(lamzu.matches(usagePage: 0xFFFF, usage: 0, interfaceNumber: 2,
                                  inputSize: nil, outputSize: nil, featureSize: 64))
        precondition(!lamzu.matches(usagePage: 0xFFA0, usage: 1, interfaceNumber: 2,
                                   inputSize: nil, outputSize: nil, featureSize: 64))
        precondition(!lamzu.matches(usagePage: 0xFFFF, usage: 0, interfaceNumber: 1,
                                   inputSize: nil, outputSize: nil, featureSize: 64))
        let scyrox = Battery.Family.scyrox.endpoint
        precondition(!scyrox.matches(usagePage: 0xFF00, usage: 2, interfaceNumber: 2,
                                    inputSize: 64, outputSize: 64, featureSize: nil))
        precondition(scyrox.matches(usagePage: 0xFF00, usage: 2, interfaceNumber: 2,
                                   inputSize: 64, outputSize: 64, featureSize: nil, verifiesReports: true))
        precondition(!scyrox.matches(usagePage: 0xFF00, usage: 2, interfaceNumber: 2,
                                    inputSize: 17, outputSize: 17, featureSize: nil, verifiesReports: true))
    }

    private static func testLamzu() throws {
        typealias Battery = LamzuScyroxBattery
        let battery = Battery.LamzuQuery.battery.request
        let identity = Battery.LamzuQuery.identity.request
        precondition(battery == [0, 0, 2, 2, 0, 0x83] + Array(repeating: 0, count: 58))
        precondition(identity == [0, 0, 1, 6, 0, 0x8B, 2] + Array(repeating: 0, count: 57))
        let receiver = Battery.model(vendor: 0x37B0, product: 0x0048)!
        let cable = Battery.model(vendor: 0x373E, product: 0x001C)!

        var charge: [UInt8] = [0xA1, 0, 2, 2, 0, 0x83, 1, 72] + Array(repeating: 0, count: 56)
        let covered = Battery.Level(percent: 72, powered: true)
        precondition(Battery.lamzuLevel(charge) == covered)
        precondition(Battery.lamzuLevel([0] + charge) == covered)
        precondition(Battery.lamzuLevel(Array(charge.dropLast())) == nil)
        precondition(Battery.lamzuLevel(battery) == nil)
        var requests: [[UInt8]] = []
        let maya = lamzuIdentity(vendor: 0x37B0, product: 0x0050)
        let tachi = lamzuIdentity(vendor: 0x37B0, product: 0x0005)
        let accepted = try Battery.readLamzu(model: receiver) { query in
            requests.append(query.request)
            return query == .identity ? maya : charge
        }
        precondition(accepted == .level(name: "LAMZU Maya", level: covered))
        precondition(requests == [identity, battery, identity])
        precondition(Battery.lamzuIdentity([0] + tachi) == .init(vendor: 0x37B0, product: 0x0005))
        precondition(Battery.lamzuIdentity(charge) == nil)

        requests.removeAll()
        let changed = try Battery.readLamzu(model: receiver) { query in
            requests.append(query.request)
            if query == .battery { return charge }
            return requests.count == 1 ? tachi : maya
        }
        precondition(changed == .unknownIdentity)
        let unresolved = try Battery.readLamzu(model: receiver) { query in
            precondition(query == .identity)
            return lamzuIdentity(vendor: 0x37B0, product: 0x0048)
        }
        precondition(unresolved == .unknownIdentity)
        let wired = try Battery.readLamzu(model: cable) { query in
            precondition(query == .battery)
            return charge
        }
        precondition(wired == .level(name: "LAMZU Maya X", level: covered))
        charge[7] = 0
        let asleep = try Battery.readLamzu(model: receiver) { query in query == .identity ? maya : charge }
        precondition(asleep == .unlinked)
        charge[7] = 101
        precondition(Battery.lamzuLevel(charge) == nil)
    }

    private static func lamzuIdentity(vendor: UInt16, product: UInt16) -> [UInt8] {
        var reply: [UInt8] = [0xA1, 0, 1, 6, 0, 0x8B] + Array(repeating: 0, count: 58)
        reply.replaceSubrange(8...11, with: [UInt8(vendor >> 8), UInt8(truncatingIfNeeded: vendor),
                                             UInt8(product >> 8), UInt8(truncatingIfNeeded: product)])
        return reply
    }

    private static func testScyrox() {
        typealias Battery = LamzuScyroxBattery
        let receiver = Battery.model(vendor: 0x395A, product: 0x000E)!
        let cable = Battery.model(vendor: 0x395A, product: 0x000D)!
        let query = Battery.scyroxRequest()
        precondition(query == [0x08, 0x2E] + Array(repeating: 0, count: 61) + [0x36])
        precondition(Battery.scyroxReply(query, model: receiver, product: 0x000E) == nil)
        var reply = query
        reply[3] = 24
        reply.replaceSubrange(4...6, with: [73, 0, 1])
        reply.replaceSubrange(12...15, with: [0x5A, 0x39, 0x0B, 0x00])
        reply[63] = 0x36
        let otherMouse = Battery.Status.level(name: "Scyrox V6S", level: .init(percent: 73, powered: false))
        precondition(Battery.scyroxReply(reply, model: receiver, product: 0x000E) == otherMouse)
        precondition(Battery.scyroxReply(reply, model: cable, product: 0x000D) == .unknownIdentity)
        reply[6] = 0
        reply[63] &-= 1
        precondition(Battery.scyroxReply(reply, model: receiver, product: 0x000E) == .unlinked)
        reply[14] = 0x0D
        reply[5] = 1
        reply[63] &+= 3
        let wired = Battery.Status.level(name: "Scyrox V8S", level: .init(percent: 73, powered: true))
        precondition(Battery.scyroxReply(reply, model: cable, product: 0x000D) == wired)
        reply[6] = 1
        reply[14] = 0
        reply[63] = reply.prefix(63).reduce(0, &+)
        precondition(Battery.scyroxReply(reply, model: receiver, product: 0x000E) == .unknownIdentity)
        reply[62] = 1
        reply[63] &+= 1
        precondition(Battery.scyroxReply(reply, model: receiver, product: 0x000E) == nil)
        reply[62] = 0
        precondition(Battery.scyroxReply(reply, model: receiver, product: 0x000E) == nil)
    }
}
