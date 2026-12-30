import CoreBluetooth
import Foundation
import IOBluetooth
import RemoteCore

/// Delegate lifetime is tied to one RFCOMM open attempt, never reused on retry.
private nonisolated final class ChannelSink: NSObject, IOBluetoothRFCOMMChannelDelegate {
    let stream: StreamWorker
    let ended: @MainActor @Sendable () -> Void

    init(stream: StreamWorker, ended: @escaping @MainActor @Sendable () -> Void) {
        self.stream = stream
        self.ended = ended
    }

    func rfcommChannelOpenComplete(_ channel: IOBluetoothRFCOMMChannel!, status: IOReturn) {
        if status != kIOReturnSuccess { DispatchQueue.main.async(execute: ended) }
    }

    func rfcommChannelClosed(_ channel: IOBluetoothRFCOMMChannel!) {
        DispatchQueue.main.async(execute: ended)
    }

    func rfcommChannelData(_ channel: IOBluetoothRFCOMMChannel!, data pointer: UnsafeMutableRawPointer!, length: Int)
    {
        guard let pointer, length > 0, length <= StreamWorker.maxPacket else {
            stream.receive(Data(), at: uptimeMS())
            return
        }
        stream.receive(Data(bytes: pointer, count: length), at: uptimeMS())
    }
}

/// Reports can pause for several seconds during an SCO audio transition,
/// even after Core Audio reports that a short sound is over. Expire gestures
/// promptly, but give an open serial channel time to resume by itself.
struct ReportRecovery {
    private var waitingSince: Int?
    private var busy = false
    var deadline: Int? { busy ? nil : waitingSince.map { $0 + 5000 } }
    var waiting: Bool { waitingSince != nil }

    mutating func audio(_ active: Bool, now: Int) {
        if busy && !active && waiting { waitingSince = now }
        busy = active
    }

    mutating func gap(at now: Int) {
        if !waiting { waitingSince = now }
    }

    mutating func received() { waitingSince = nil }
}

final class Bluetooth: NSObject, CBCentralManagerDelegate {
    enum State: Equatable {
        case off, needsAccess, notPaired, waiting, connecting, recovering, busy, unsupported, retrying, live, ambiguous, poweredOff
    }

    struct Transmitter: Identifiable, Equatable {
        let id: String
        let name: String
        let connected: Bool
    }

    var changed: () -> Void = {}
    var received: (StreamWorker.Event) -> Void = { _ in }
    private(set) var devices: [Transmitter] = []
    private(set) var state: State = .off {
        didSet { if state != oldValue { changed() } }
    }
    private(set) var name = "DJI Mic Mini 2"
    private var permission: CBCentralManager?
    private var connections: IOBluetoothUserNotification?
    private var sink: ChannelSink?
    private var channel: IOBluetoothRFCOMMChannel?
    private var address: String?
    var liveTransmitter: String? { state == .live ? address : nil }
    private var automatic: String?
    private var generation = 0
    private var failures = 0
    private var retryAt = 0
    private var opened = 0
    private var lastReport = 0
    private var recovery = ReportRecovery()

    static var allowed: Bool { CBManager.authorization == .allowedAlways }

    func requestAccess() {
        permission = CBCentralManager(
            delegate: self, queue: .main,
            options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.permission != nil else { return }
            self.changed()
        }
    }

    var watchingConnections: Bool { connections != nil }

    @objc nonisolated private func connected(_ token: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard let name = device.name, MiniName.matches(name) else { return }
        // Give the paired-device cache time to reflect a new baseband link.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, self.connections != nil else { return }
            self.changed()
        }
    }

    var heartbeat: Int? { state == .live ? lastReport + 860 : nil }
    var checkAt: Int? {
        switch state {
        case .connecting: opened + 3_510
        case .recovering: recovery.deadline
        case .retrying: retryAt
        default: nil
        }
    }

    func configureAudio(_ feed: PCMFeed?) {
        sink?.stream.configure(feed)
    }

    func stop(_ reason: State = .off) {
        if reason == .off || reason == .needsAccess {
            connections?.unregister()
            connections = nil
            devices.removeAll()
            name = "DJI Mic Mini 2"
            if reason == .off || CBManager.authorization != .notDetermined { permission = nil }
            retryAt = 0
            failures = 0
        }
        generation &+= 1
        if let channel {
            _ = channel.setDelegate(nil)
            _ = channel.close()
        }
        sink?.stream.configure(nil)
        sink = nil
        channel = nil
        address = nil
        lastReport = 0
        recovery = ReportRecovery()
        state = reason
    }

    func retry() {
        automatic = nil
        retryAt = 0
        failures = 0
        stop()
    }

    private func deferRetry() {
        failures += 1
        let backoff = [600, 1_200, 2_500, 5_000, 10_000]
        retryAt = uptimeMS() + backoff[min(failures - 1, backoff.count - 1)]
        stop(.retrying)
    }

    func checkHealth() {
        let now = uptimeMS()
        guard state == .live, now - lastReport > 850 else { return }
        waitForReports(at: now)
    }

    private func waitForReports(at now: Int) {
        recovery.gap(at: now)
        lastReport = 0
        state = .recovering
    }

    // Do not silently hand control to a second transmitter when the pinned
    // one disconnects. A manual connection choice clears this session pin.
    nonisolated static func choose(connected: [String], preferred: String, pinned: String?) -> String? {
        if !preferred.isEmpty { return connected.contains(preferred) ? preferred : nil }
        if let pinned { return connected.contains(pinned) ? pinned : nil }
        return connected.count == 1 ? connected.first : nil
    }

    func refresh(preferred: String, hfpBusy: Bool, playback: Bool) {
        guard Self.allowed else {
            devices.removeAll()
            stop(.needsAccess)
            return
        }
        if permission == nil { requestAccess() }
        if let power = permission?.state, power == .poweredOff || power == .resetting {
            if state != .poweredOff { stop(.poweredOff) }
            return
        }
        if connections == nil {
            connections = IOBluetoothDevice.register(
                forConnectNotifications: self, selector: #selector(connected(_:device:)))
        }
        let now = uptimeMS()
        recovery.audio(hfpBusy || playback, now: now)
        if channel != nil {
            checkHealth()
            if state == .recovering {
                if let deadline = recovery.deadline, now >= deadline { deferRetry() }
                return
            }
            if state == .connecting && now - opened > 3500 {
                if hfpBusy || playback { waitForReports(at: now) }
                else { deferRetry() }
                return
            }
        }
        // A real channel close can race a profile change. Don't reopen
        // over active headset audio. The IO listener wakes us on release.
        if hfpBusy || (playback && channel == nil) {
            if channel == nil { state = .busy }
            return
        }
        let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        devices = paired.compactMap {
            guard let name = $0.name, MiniName.matches(name), let id = $0.addressString else { return nil }
            return Transmitter(id: id, name: name, connected: $0.isConnected())
        }.sorted { $0.name < $1.name }
        let eligible = devices.filter(\.connected)
        // A fresh report from the pinned connection outranks a transient
        // paired-device cache miss during a Bluetooth profile change.
        if channel != nil, let address, address == (preferred.isEmpty ? automatic : preferred),
           state == .live, now - lastReport <= 850 { return }
        let selector = Self.choose(connected: eligible.map(\.id), preferred: preferred, pinned: automatic)
        if selector == nil && !eligible.isEmpty && preferred.isEmpty {
            stop(.ambiguous)
            return
        }
        guard let target = eligible.first(where: { $0.id == selector }) else {
            failures = 0
            retryAt = 0
            stop(devices.isEmpty ? .notPaired : .waiting)
            return
        }
        guard now >= retryAt else { state = .retrying; return }
        if address == target.id, channel != nil { return }
        if preferred.isEmpty { automatic = target.id }
        guard let device = paired.first(where: { $0.addressString == target.id }) else { return }
        stop(.connecting)
        recovery.audio(playback, now: now)
        name = target.name
        address = target.id
        // Standard Serial Port service only, including on Mini 2.
        // Do not probe alternative RFCOMM endpoints (especially 10 or 11).
        guard let uuid = IOBluetoothSDPUUID(uuid16: UInt16(kBluetoothSDPUUID16ServiceClassSerialPort.rawValue))
        else { stop(.unsupported); return }
        let records = device.services as? [IOBluetoothSDPServiceRecord] ?? []
        let ports = records.filter { $0.hasService(from: [uuid]) }.map { service -> UInt8? in
            var channel: BluetoothRFCOMMChannelID = 0
            return service.getRFCOMMChannelID(&channel) == kIOReturnSuccess ? channel : nil
        }
        let port: BluetoothRFCOMMChannelID
        switch Radio.SerialService.select(ports, canRefresh: records.isEmpty || failures == 0) {
        case .refresh:
            // The paired-device cache may initially contain only HFP.
            // Retry a partial cache once and back off on empty results.
            _ = device.performSDPQuery(nil)
            deferRetry()
            return
        case .unsupported:
            stop(.unsupported)
            return
        case .open(let channelID):
            port = channelID
        }
        let token = generation
        let worker = StreamWorker { [weak self] event in
            guard let self, self.generation == token else { return }
            switch event {
            case .signal(.button, let time):
                self.failures = 0
                if uptimeMS() - time < 170 {
                    self.recovery.received()
                    self.lastReport = time
                    self.state = .live
                }
            case .stalled:
                self.waitForReports(at: uptimeMS())
            default: break
            }
            self.received(event)
        }
        let delegate = ChannelSink(stream: worker) { [weak self] in
            guard let self, token == self.generation else { return }
            self.deferRetry()
        }
        sink = delegate
        opened = now
        var pending: IOBluetoothRFCOMMChannel?
        let result = device.openRFCOMMChannelAsync(&pending, withChannelID: port, delegate: delegate)
        guard result == kIOReturnSuccess, let pending else { deferRetry(); return }
        channel = pending
    }
}
