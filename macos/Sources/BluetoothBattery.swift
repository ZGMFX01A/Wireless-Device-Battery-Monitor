import CoreBluetooth
import Foundation

/// Reads BAS for system-connected, explicitly selected peripherals. CoreBluetooth runs on the main queue.
final class BluetoothBattery: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private typealias Session = BASReadSession<ObjectIdentifier>
    private let service = CBUUID(string: "180F")
    private let level = CBUUID(string: "2A19")
    private let status = CBUUID(string: "2BED")
    private let presentation = CBUUID(string: "2904")

    private struct Scheduled {
        let token: UUID
        let work: DispatchWorkItem
    }

    private final class Connection {
        let peripheral: CBPeripheral
        var session = Session()
        var services: [ObjectIdentifier: CBService] = [:]
        var characteristics: [ObjectIdentifier: CBCharacteristic] = [:]
        var descriptors: [ObjectIdentifier: CBDescriptor] = [:]
        var visible: [Session.Battery] = []
        var timeout: Scheduled?
        var started = false
        var leaseExpiry: TimeInterval?

        init(_ peripheral: CBPeripheral) { self.peripheral = peripheral }
    }

    private var central: CBCentralManager?
    private var connected: [UUID: CBPeripheral] = [:]
    private var sessions: [UUID: Connection] = [:]
    private var closing: [UUID: CBPeripheral] = [:]
    private var expiry: Scheduled?
    private var tracked = Set<String>()
    private struct KnownRead {
        var waiting: Set<UUID>
        var tally = DeviceReadTally()
        let completion: (DeviceReadTally) -> Void
    }
    private var knownRead: KnownRead?
    private let clock = ContinuousClock()
    private lazy var epoch = clock.now
    var didUpdate: (() -> Void)?

    var authorized: Bool { CBManager.authorization == .allowedAlways }

    var candidates: [DeviceSample] {
        guard authorized, central?.state == .poweredOn else { return [] }
        return connected.values.map { peripheral in
            BASRows.parent(id: BASRows.parentID(peripheral.identifier), name: peripheral.name ?? "Bluetooth LE")
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var devices: [DeviceSample] {
        guard authorized, central?.state == .poweredOn else { return [] }
        let now = elapsed()
        return connected.values.flatMap { peripheral -> [DeviceSample] in
            let id = BASRows.parentID(peripheral.identifier)
            guard tracked.contains(id) else { return [] }
            let name = peripheral.name ?? "Bluetooth LE"
            guard let session = sessions[peripheral.identifier], peripheral.state == .connected,
                  session.leaseExpiry.map({ $0 > now }) == true else {
                return [BASRows.parent(id: id, name: name)]
            }
            return BASRows.devices(id: id, name: name, connection: session.session.identity,
                                   batteries: session.visible, now: now)
        }
    }

    func refresh(remembered: Set<String>, allowPrompt: Bool = false, enumerate: Bool = false) {
        tracked = remembered.filter { !BASRows.isComponent($0) }
        if central == nil, allowPrompt || (authorized && (enumerate || !tracked.isEmpty)) {
            central = CBCentralManager(delegate: self, queue: .main,
                                       options: [CBCentralManagerOptionShowPowerAlertKey: false])
        }
        guard let central, central.state == .poweredOn, authorized else {
            if !sessions.isEmpty || !connected.isEmpty { reset() }
            return
        }
        let peers = central.retrieveConnectedPeripherals(withServices: [service])
        connected = Dictionary(peers.map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, session) in sessions where connected[id] !== session.peripheral || !tracked.contains(BASRows.parentID(id)) {
            retire(session)
        }
        for peripheral in connected.values where tracked.contains(BASRows.parentID(peripheral.identifier)) {
            guard closing[peripheral.identifier] == nil else { continue }
            if let session = sessions[peripheral.identifier] {
                beginPoll(session)
            } else if peripheral.state != .disconnecting {
                let session = Connection(peripheral)
                sessions[peripheral.identifier] = session
                if peripheral.state == .connected {
                    activate(session)
                } else {
                    setDeadline(session)
                    central.connect(peripheral, options: nil)
                }
            }
        }
        publish()
    }

    func refreshKnown(_ remembered: Set<String>, completion: @escaping (DeviceReadTally) -> Void) {
        let identifiers = Set(remembered.compactMap { UUID(uuidString: String($0.dropFirst(4))) })
        guard !identifiers.isEmpty else { completion(.init()); return }
        guard knownRead == nil, authorized, central?.state == .poweredOn else {
            completion(.init(failed: identifiers.count))
            return
        }
        knownRead = KnownRead(waiting: identifiers, completion: completion)
        for id in identifiers {
            guard let peripheral = connected[id], let session = active(peripheral) else {
                finishKnown(id, .init(failed: 1))
                continue
            }
            let now = elapsed()
            switch session.session.startKnown(now: now) {
            case .work(let steps): execute(steps, in: session)
            case .pending: break // Share the completion of a bounded in-flight read.
            case .unavailable: finishKnown(id, .init(failed: 1))
            case .limited:
                let current = session.session.knownReadResult(now: now, allowCached: true)
                finishKnown(id, .init(failed: current.failed, limited: current.read))
            }
        }
    }

    private func finishKnown(_ id: UUID, _ tally: DeviceReadTally) {
        guard var request = knownRead, request.waiting.remove(id) != nil else { return }
        request.tally.add(tally)
        if request.waiting.isEmpty {
            knownRead = nil
            request.completion(request.tally)
        } else {
            knownRead = request
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn && authorized {
            refresh(remembered: tracked)
        } else {
            reset()
        }
    }

    private func reset() {
        for session in sessions.values {
            session.timeout?.work.cancel()
            session.peripheral.delegate = nil
        }
        sessions.removeAll()
        connected.removeAll()
        closing.removeAll()
        if let waiting = knownRead?.waiting {
            for id in waiting { finishKnown(id, .init(failed: 1)) }
        }
        publish()
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard let session = session(for: peripheral), peripheral.state == .connected else { return }
        activate(session)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        disconnected(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        disconnected(peripheral)
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard let session = active(peripheral),
              invalidatedServices.contains(where: { $0.uuid == service }) else { return }
        retire(session)
        publish()
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let session = active(peripheral) else { return }
        var keys: [ObjectIdentifier]?
        if error == nil, session.session.pending.contains(.services) {
            keys = (peripheral.services ?? []).filter { $0.uuid == service }.map { instance in
                let key = ObjectIdentifier(instance)
                session.services[key] = instance
                return key
            }
        }
        execute(session.session.services(keys), in: session)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let session = active(peripheral) else { return }
        let key = ObjectIdentifier(service)
        guard session.services[key] === service else { return }
        var levelKey: ObjectIdentifier?
        var statusKey: ObjectIdentifier?
        if error == nil, session.session.pending.contains(.characteristics(key)) {
            levelKey = characteristicKey(level, of: service, in: session)
            statusKey = characteristicKey(status, of: service, in: session)
        }
        let steps = session.session.characteristics(of: key, level: levelKey, status: statusKey, succeeded: error == nil)
        execute(steps, in: session)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverDescriptorsFor characteristic: CBCharacteristic, error: Error?) {
        guard let session = active(peripheral) else { return }
        let key = ObjectIdentifier(characteristic)
        guard session.characteristics[key] === characteristic, characteristic.uuid == level else { return }
        var descriptor: ObjectIdentifier?
        var absent = false
        if error == nil, session.session.pending.contains(.descriptors(key)) {
            let matches = characteristic.descriptors?.filter { $0.uuid == presentation } ?? []
            absent = matches.isEmpty
            if matches.count == 1, let item = matches.first, item.characteristic === characteristic {
                let key = ObjectIdentifier(item)
                session.descriptors[key] = item
                descriptor = key
            }
        }
        execute(session.session.descriptors(of: key, presentation: descriptor, absent: absent), in: session)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor descriptor: CBDescriptor, error: Error?) {
        guard let session = active(peripheral) else { return }
        let key = ObjectIdentifier(descriptor)
        guard session.descriptors[key] === descriptor, descriptor.uuid == presentation else { return }
        execute(session.session.presentation(key, data: error == nil ? descriptor.value as? Data : nil), in: session)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let session = active(peripheral), !characteristic.isNotifying else { return }
        let key = ObjectIdentifier(characteristic)
        guard session.characteristics[key] === characteristic else { return }
        let data = error == nil ? characteristic.value : nil
        if characteristic.uuid == level {
            session.session.level(key, data: data, now: elapsed(), date: Date())
        } else if characteristic.uuid == status {
            session.session.status(key, data: data, now: elapsed())
        }
        finishIfIdle(session)
    }

    private func characteristicKey(_ uuid: CBUUID, of service: CBService, in session: Connection) -> ObjectIdentifier? {
        let matches = service.characteristics?.filter { $0.uuid == uuid } ?? []
        guard matches.count == 1, let characteristic = matches.first, characteristic.service === service,
              characteristic.properties.contains(.read), !characteristic.isNotifying else { return nil }
        let key = ObjectIdentifier(characteristic)
        session.characteristics[key] = characteristic
        return key
    }

    private func session(for peripheral: CBPeripheral) -> Connection? {
        guard authorized, central?.state == .poweredOn, tracked.contains(BASRows.parentID(peripheral.identifier)),
              connected[peripheral.identifier] === peripheral,
              let result = sessions[peripheral.identifier], result.peripheral === peripheral else { return nil }
        return result
    }

    private func active(_ peripheral: CBPeripheral) -> Connection? {
        let now = elapsed()
        guard peripheral.state == .connected, let session = session(for: peripheral), session.started,
              session.leaseExpiry.map({ $0 > now }) == true else { return nil }
        return session
    }

    private func activate(_ session: Connection) {
        guard !session.started else { return }
        session.timeout?.work.cancel()
        session.timeout = nil
        session.started = true
        // Release this app's GATT connection periodically so a later poll must
        // rediscover a peer still connected to the system.
        session.leaseExpiry = elapsed() + 300
        session.peripheral.delegate = self
        beginPoll(session)
    }

    private func beginPoll(_ session: Connection) {
        guard active(session.peripheral) === session else { return }
        let steps = session.session.start(now: elapsed())
        guard !steps.isEmpty else { return }
        execute(steps, in: session)
    }

    private func execute(_ steps: [Session.Step], in session: Connection) {
        if !steps.isEmpty, session.timeout == nil { setDeadline(session) }
        for step in steps {
            switch step {
            case .services: session.peripheral.discoverServices([service])
            case .characteristics(let id):
                if let target = session.services[id] {
                    session.peripheral.discoverCharacteristics([level, status], for: target)
                }
            case .descriptors(let id):
                if let target = session.characteristics[id] { session.peripheral.discoverDescriptors(for: target) }
            case .presentation(let id):
                if let target = session.descriptors[id] { session.peripheral.readValue(for: target) }
            case .level(let id), .status(let id):
                if let target = session.characteristics[id] { session.peripheral.readValue(for: target) }
            }
        }
        finishIfIdle(session)
    }

    private func setDeadline(_ session: Connection) {
        let token = UUID()
        let work = DispatchWorkItem { [weak self, weak session] in
            guard let self, let session, self.sessions[session.peripheral.identifier] === session,
                  session.timeout?.token == token else { return }
            if session.started {
                session.session.timeout()
                self.finishIfIdle(session)
            } else {
                self.retire(session)
                self.publish()
            }
        }
        session.timeout = Scheduled(token: token, work: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }

    private func finishIfIdle(_ session: Connection) {
        guard session.session.pending.isEmpty else { return }
        session.timeout?.work.cancel()
        session.timeout = nil
        session.visible = session.session.snapshot
        finishKnown(session.peripheral.identifier, session.session.knownReadResult(now: elapsed()))
        publish()
    }

    private func retire(_ session: Connection) {
        let peripheral = session.peripheral
        session.timeout?.work.cancel()
        peripheral.delegate = nil
        sessions.removeValue(forKey: peripheral.identifier)
        finishKnown(peripheral.identifier, .init(failed: 1))
        if peripheral.state != .disconnected {
            closing[peripheral.identifier] = peripheral
            central?.cancelPeripheralConnection(peripheral)
        }
    }

    private func disconnected(_ peripheral: CBPeripheral) {
        guard peripheral.state == .disconnected else { return }
        let id = peripheral.identifier
        if closing[id] === peripheral {
            closing.removeValue(forKey: id)
        } else if let session = sessions[id], session.peripheral === peripheral {
            retire(session)
        } else {
            return
        }
        if connected[id] === peripheral { connected.removeValue(forKey: id) }
        publish()
    }

    private func publish() {
        expiry?.work.cancel()
        let now = elapsed()
        for session in sessions.values where session.leaseExpiry.map({ $0 <= now }) == true { retire(session) }
        let readings = sessions.values.flatMap(\.visible)
            .flatMap { [$0.reading?.expiry, $0.presence?.expiry].compactMap { $0 } }
        let nextExpiry = (readings + sessions.values.compactMap(\.leaseExpiry)).filter { $0 > now }.min()
        if let nextExpiry {
            let token = UUID()
            let work = DispatchWorkItem { [weak self] in
                guard self?.expiry?.token == token else { return }
                self?.publish()
            }
            expiry = Scheduled(token: token, work: work)
            DispatchQueue.main.asyncAfter(deadline: .now() + (nextExpiry - now), execute: work)
        } else {
            expiry = nil
        }
        didUpdate?()
    }

    private func elapsed() -> TimeInterval {
        let duration = epoch.duration(to: clock.now).components
        return Double(duration.seconds) + Double(duration.attoseconds) / 1e18
    }
}
