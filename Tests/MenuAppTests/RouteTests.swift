import AVFoundation
import MicAudio
import RemoteCore
import Testing
@testable import MenuApp

private let receiver = Receiver(uid: "usb-fixture", name: "Wireless Mic Rx")
private let ready = AudioRoutes.Snapshot(
    virtualID: 17, virtualWritable: true, virtualRunning: true, receiver: receiver, component: .ready)

@Test func onlyAnExplicitReaderCanStartAudio() {
    for enabled in [true, false] {
        for running in [true, false] {
            for writable in [true, false] {
                for bt in [true, false] {
                    for attached in [true, false] {
                        for permitted in [true, false] {
                            for preference in Preference.allCases {
                                var snapshot = ready
                                snapshot.virtualRunning = running
                                snapshot.virtualWritable = writable
                                let route = snapshot.route(
                                    preference: preference, bluetoothLive: bt,
                                    usbAttached: attached, microphoneAllowed: permitted, enabled: enabled)
                                let demanded = enabled && running && writable
                                if !demanded { #expect(route == nil) }
                                if let route {
                                    #expect(route.device == 17)
                                    switch route.source {
                                    case .bluetooth:
                                        #expect(bt && preference != .usb)
                                    case .usb(let device):
                                        #expect(device == receiver)
                                        #expect(attached && permitted && preference != .bluetooth)
                                        #expect(!bt || preference == .usb)
                                    }
                                }
                                if demanded {
                                    let possible =
                                        (bt && preference != .usb)
                                        || (attached && permitted && preference != .bluetooth)
                                    #expect((route != nil) == possible)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Test func fallbackStaysOnTheSameVirtualDevice() {
    var route = ready
    let bt = AudioRoute(device: 17, source: .bluetooth)
    let usb = AudioRoute(device: 17, source: .usb(receiver))
    func current(_ online: Bool) -> AudioRoute? {
        route.route(
            preference: .automatic, bluetoothLive: online, usbAttached: true,
            microphoneAllowed: true, enabled: true)
    }
    #expect(current(true) == bt)
    route.hfpRunning = true
    #expect(current(true) == usb)
    route.hfpRunning = false
    #expect(current(false) == usb)
    route.receiver = nil
    #expect(current(false) == nil)
    route.receiver = receiver
    #expect(current(false) == usb)
    #expect(current(true) == bt)
    route.virtualRunning = false
    #expect(current(true) == nil)
    route.virtualRunning = true
    route.virtualID = nil
    #expect(current(true) == nil)
}

@Test func onlyReceiverNamesMatch() {
    #expect(Receiver.matches("Wireless Mic Rx"))
    #expect(Receiver.matches("DJI Mic Mini"))
    #expect(Receiver.matches("DJI Mic Mini 2-ABC123"))
    #expect(!Receiver.matches("DJI Mic Mini 2S-ABC123"))
    #expect(!Receiver.matches("MacBook Air Microphone"))
    #expect(!Receiver.matches("Virtual Wireless Mic Rx"))
    #expect(VM_DEVICE_NAME == "dji-vibe-mic")
    #expect(VM_DEVICE_UID == "local.dji-vibe-mic.input.v2")
    #expect(!Receiver.matches(VM_DEVICE_NAME))
    #expect(!Receiver.matches("DJI Mic Mini 2 - 123"))
}

@Test func unknownOrStaleDriversFailClosedEvenIfCoreAudioHasTheUID() {
    let checks: [(InputComponent.Disk, Bool, String?, Bool, InputComponent)] = [
        (.missing, true, VM_DRIVER_VERSION, true, .missing),
        (.damaged, true, VM_DRIVER_VERSION, true, .damaged),
        (.mismatch, true, VM_DRIVER_VERSION, true, .mismatch),
        (.installed, false, nil, false, .unloaded),
        (.installed, true, "2.0.0", true, .stale),
        (.installed, true, nil, true, .stale),
        (.installed, true, VM_DRIVER_VERSION, false, .unavailable),
        (.installed, true, VM_DRIVER_VERSION, true, .ready),
    ]
    for (disk, loaded, version, writable, expected) in checks {
        var snapshot = ready
        snapshot.component = InputComponent.resolve(disk: disk, loaded: loaded, version: version, writable: writable)
        #expect(snapshot.component == expected)
        for bluetooth in [true,false] {
            let route = snapshot.route(preference: .automatic, bluetoothLive: bluetooth, usbAttached: true,
                                      microphoneAllowed: true, enabled: true)
            #expect((route != nil) == (expected == .ready))
        }
    }
}

@MainActor @Test func multipleUSBReceiversCannotStartAudio() {
    for inventory in [USB.Inventory.missing, .multiple, .single(location: nil), .single(location: 0x14200000)] {
        let route = ready.route(
            preference: .usb, bluetoothLive: false, usbAttached: inventory.attached,
            microphoneAllowed: true, enabled: true)
        switch inventory {
        case .missing, .multiple:
            #expect(route == nil)
        case .single:
            // HID needs the port identity. A uniquely resolved audio UID
            // remains usable independently of access to button reports.
            #expect(route?.source == .usb(receiver))
        }
    }
}

@Test func audioReloadRequiresPendingDriverAndConfirmedIdleDevices() {
    for component in [InputComponent.ready, .damaged, .missing, .mismatch, .unavailable] {
        #expect(!component.canReload)
    }
    #expect(InputComponent.stale.canReload && InputComponent.unloaded.canReload)
    #expect(AudioReload.idle([false, false]))
    #expect(!AudioReload.idle([]))
    #expect(!AudioReload.idle([false, nil]))
    #expect(!AudioReload.idle([true, false]))
}

@MainActor @Test func outputOnlyHeadsetCannotSuspendBluetoothInput() {
    #expect(!AudioRoutes.mayCapture(inputStreams: 0))
    #expect(AudioRoutes.mayCapture(inputStreams: 1))
    #expect(AudioRoutes.mayCapture(inputStreams: nil))
}

@MainActor @Test func briefOutputCanPauseReportsLongerThanTheSoundItself() {
    var monitor = ReportRecovery()
    monitor.audio(true, now: 0)
    monitor.audio(false, now: 500)
    monitor.gap(at: 850)
    #expect(monitor.waiting && monitor.deadline == 5850)
    monitor.gap(at: 1700)
    #expect(monitor.deadline == 5850)
    // The measured SCO session lasted about 2.9 s. A resumed serial
    // stream clears the recovery deadline instead of opening another one.
    monitor.received()
    #expect(!monitor.waiting && monitor.deadline == nil)
    var route = ready
    route.headsetPlayback = true
    #expect(route.bluetoothAvailable)
    #expect(route.route(preference: .bluetooth, bluetoothLive: true, usbAttached: false,
                        microphoneAllowed: false, enabled: true)?.source == .bluetooth)
    route.virtualRunning = false
    #expect(route.route(preference: .bluetooth, bluetoothLive: true, usbAttached: false,
                        microphoneAllowed: false, enabled: true) == nil)
}

@MainActor @Test func longHeadsetUseDefersSerialRecoveryUntilIdle() {
    var monitor = ReportRecovery()
    monitor.audio(true, now: 0)
    monitor.gap(at: 850)
    #expect(monitor.deadline == nil)
    monitor.audio(true, now: 10000)
    #expect(monitor.deadline == nil)
    monitor.audio(false, now: 60000)
    #expect(monitor.deadline == 65000)
    monitor.audio(false, now: 63000)
    #expect(monitor.deadline == 65000)
}

@Test func playbackRiskTracksOnlyTheTwoMatchedOutputRoutes() {
    typealias Risk = AudioRoutes.PlaybackRisk
    #expect(Risk.detect(headsets: [], output: 1, effects: 1) == .none)
    #expect(Risk.detect(headsets: [1], output: nil, effects: 2) == .none)
    #expect(Risk.detect(headsets: [1], output: 1, effects: 2) == .output)
    #expect(Risk.detect(headsets: [1], output: 2, effects: 1) == .effects)
    #expect(Risk.detect(headsets: [1, 2], output: 1, effects: 2) == .both)
    var route = ready
    route.playbackRisk = .both
    #expect(route.route(preference: .bluetooth, bluetoothLive: true, usbAttached: false,
                        microphoneAllowed: false, enabled: true)?.source == .bluetooth)
}

@MainActor @Test func repeatedSoundsRestartTheQuietPeriodOnlyAfterTheLastSound() {
    var monitor = ReportRecovery()
    monitor.gap(at: 850)
    monitor.audio(true, now: 5500)
    #expect(monitor.deadline == nil)
    monitor.audio(false, now: 6050)
    #expect(monitor.deadline == 11050)
    monitor.received()
    monitor.audio(true, now: 7000)
    monitor.audio(false, now: 7550)
    #expect(!monitor.waiting && monitor.deadline == nil)
}

#if DEBUG
@MainActor @Test func routeWarningFollowsReconnectionAndStaysQuietOnUSBAndPause() throws {
    let domain = "route." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let hub = Hub(defaults: defaults)
    hub.paused = false
    hub.previewDevice()
    #expect(hub.playbackWarning == nil)
    var warnings = Set<String>()
    for risk in [AudioRoutes.PlaybackRisk.output, .effects, .both] {
        hub.previewDevice(playbackRisk: risk)
        warnings.insert(try #require(hub.playbackWarning))
        hub.previewDevice()
        #expect(hub.playbackWarning == nil)
    }
    #expect(warnings.count == 3)
    hub.previewDevice(playbackRisk: .both)
    hub.setControlLink(.usb, transmitter: nil)
    #expect(hub.playbackWarning == nil)
    hub.setControlLink(.bluetooth, transmitter: "unit")
    #expect(hub.playbackWarning != nil)
    hub.paused = true
    #expect(hub.playbackWarning == nil)
}
#endif
