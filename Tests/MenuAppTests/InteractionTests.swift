import Foundation
import Testing
import RemoteCore
@testable import MenuApp

@Test func supportedTransmitterNamesOnly() {
    #expect(MiniName.matches("DJI Mic Mini - 82C069"))
    #expect(MiniName.matches("DJIMicMini-123ABC"))
    #expect(MiniName.matches("DJI Mic Mini"))
    #expect(MiniName.matches("DJI Mic Mini 2 - 123456"))
    #expect(!MiniName.matches("DJI Mic Mini 2S - 123456"))
    #expect(!MiniName.matches("other DJI Mic Mini"))
}

@MainActor @Test func offlinePracticeRemainsIsolated() async throws {
    let control = Interaction()
    var fired: [TapAction] = []
    control.onResult = { action, focus in
        #expect(focus == nil)
        fired.append(action)
    }
    control.canSend = { true }  // Synthetic clicks never take a real snapshot.
    for index in 1...2 {
        control.previewTap()
        control.receive(.button(pressed: false, milliseconds: index * 110), arrived: uptimeMS())
        try await Task.sleep(for: .milliseconds(index == 1 ? 1400 : 250))
    }
    #expect(fired == [.send])
}

@MainActor @Test func usbCancelDuringSendConfirmation() async throws {
    let control = Interaction()
    var fired = false
    control.onResult = { _, _ in fired = true }
    control.usb(true, at: uptimeMS())
    control.usb(false, at: uptimeMS())
    try await Task.sleep(for: .milliseconds(1450))
    control.usb(true, at: uptimeMS())
    control.usb(false, at: uptimeMS())
    #expect(control.isPending)
    control.cancel()
    try await Task.sleep(for: .milliseconds(1050))
    #expect(!fired)
}

@MainActor @Test func switchingTransportsDropsPendingSequence() async throws {
    let control = Interaction()
    var fired: [TapAction] = []
    control.onResult = { action, _ in fired.append(action) }
    control.receive(.button(pressed: false, milliseconds: 110), arrived: uptimeMS())
    control.receive(.button(pressed: true, milliseconds: 220), arrived: uptimeMS())
    control.receive(.button(pressed: false, milliseconds: 330), arrived: uptimeMS())
    control.reset(.normal)
    for _ in 0..<2 {
        control.usb(true, at: uptimeMS())
        control.usb(false, at: uptimeMS())
        try await Task.sleep(for: .milliseconds(630))
    }
    try await Task.sleep(for: .milliseconds(1050))
    #expect(fired.isEmpty)
}

@MainActor @Test func timeoutsNeverPlayBackActions() {
    let control = Interaction()
    var fired: [TapAction] = []
    control.onResult = { action, _ in fired.append(action) }
    for (index, bit) in "01000000000000000000100000".enumerated() {
        let signal = Radio.Signal.button(pressed: bit == "1", milliseconds: 110 * (index + 1))
        control.receive(signal, arrived: uptimeMS() - (index == 5 ? 300 : 0))
    }
    #expect(fired.isEmpty)
}

@MainActor @Test func reconnectionAtTheTailOfATriple() {
    let control = Interaction()
    var fired: [TapAction] = []
    control.onResult = { gesture, _ in fired.append(gesture) }
    control.reset(.normal, changedDevice: true)
    for (index, bit) in "01000000000000000000100000".enumerated() {
        let signal = Radio.Signal.button(pressed: bit == "1", milliseconds: 110 * (index + 1))
        control.receive(signal, arrived: uptimeMS())
    }
    #expect(fired.isEmpty)
}

@MainActor @Test func staleFirstPressCannotBecomeDouble() {
    let control = Interaction()
    var fired: [TapAction] = []
    control.onResult = { gesture, _ in fired.append(gesture) }
    for (index, bit) in "100001000000000000000000100000".enumerated() {
        // The radio clock may have been running for minutes before the app
        // became active. Don't compare it directly to the host's uptime.
        let signal = Radio.Signal.button(pressed: bit == "1", milliseconds: 400_000 + 110 * index)
        control.receive(signal, arrived: uptimeMS() - (index == 0 ? 600 : 0))
    }
    #expect(fired.isEmpty)
}

@MainActor @Test func bluetoothRequiresWritableVirtualInputAndFreeRadio() {
    var route = AudioRoutes.Snapshot()
    route.virtualID = 37
    #expect(!route.bluetoothAvailable)
    route.virtualWritable = true
    #expect(!route.bluetoothAvailable)
    route.component = .ready
    #expect(route.bluetoothAvailable)
    route.hfpRunning = true
    #expect(!route.bluetoothAvailable)
    route.hfpRunning = false
    route.virtualID = nil
    #expect(!route.bluetoothAvailable)
}

@MainActor @Test func settingsPersistIndependently() throws {
    let domain = "test.dji-vibe-mic." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let first = Hub(defaults: defaults)
    first.pace = .fast
    first.preference = .usb
    first.save(Shortcut(13, [.maskControl, .maskShift]), for: .send)
    let second = Hub(defaults: defaults)
    #expect(second.pace == .fast)
    #expect(second.preference == .usb)
    #expect(second.bindings[.send].key == 13)
    #expect(second.bindings[.undo] == Shortcut.standard(.undo))
    #expect(second.bindings[.dictate] == Shortcut.standard(.dictate))
    second.resetBindings()
    #expect(Hub(defaults: defaults).bindings[.send] == Shortcut.standard(.send))
}

@MainActor @Test func reopeningSettingsRestoresPaneWithoutArmingTheTestButton() throws {
    let domain = "test.dji-vibe-mic." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    defaults.set(true, forKey: "paused")
    let hub = Hub(defaults: defaults)
    #expect(hub.paused)
    #expect(hub.status == "已暂停")
    #expect(hub.hint == nil)
    #expect(!hub.showUSB && !hub.showTransmitterPicker)
    hub.preference = .usb
    #expect(hub.showUSB)
    hub.section = .shortcuts
    hub.editing = .send
    hub.section = .practice
    #expect(hub.editing == nil && hub.practicing)
    let reopened = Hub(defaults: defaults)
    #expect(reopened.section == .practice)
    #expect(!reopened.practicing)
    #expect(reopened.paused && !reopened.ready)
    #expect(reopened.stream == nil)
}

@MainActor @Test func validButBackloggedBluetoothCannotSend() {
    let control = Interaction()
    var results = [TapAction]()
    control.onResult = { action, _ in results.append(action) }
    // Every report is logically valid, but a two-second sequence arrived
    // in one scheduler turn. Do not replay the past as a fresh double.
    let stamp = uptimeMS()
    for (index, bit) in "01000000000000000000100000".enumerated() {
        control.receive(.button(pressed:bit == "1",milliseconds:110*(index+1)),arrived:stamp)
    }
    #expect(results.isEmpty)
    #expect(!control.isPending)
}

@MainActor @Test func ambiguousTransmittersDoNotTakeControl() {
    #expect(Bluetooth.choose(connected:["a","b"],preferred:"",pinned:nil) == nil)
    #expect(Bluetooth.choose(connected:["a"],preferred:"",pinned:nil) == "a")
    #expect(Bluetooth.choose(connected:["b"],preferred:"",pinned:"a") == nil)
    #expect(Bluetooth.choose(connected:["b","a"],preferred:"",pinned:"a") == "a")
    #expect(Bluetooth.choose(connected:["b","a"],preferred:"b",pinned:"a") == "b")
    #expect(Bluetooth.choose(connected:["a"],preferred:"b",pinned:nil) == nil)
}

@MainActor @Test func instanceLockHasOneOwnerAndSurvivesRelaunch() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:folder) }
    var first:Instance? = Instance(directory:folder)
    let second = Instance(directory:folder)
    #expect(first?.acquire() == true)
    #expect(!second.acquire())
    first = nil
    #expect(second.acquire())
}

@MainActor @Test func diagnosticsContainNoPersonalOrHardwareIdentifiers() {
    let domain = "test.safe."+UUID().uuidString
    let prefs = UserDefaults(suiteName:domain)!
    defer { prefs.removePersistentDomain(forName:domain) }
    prefs.set("PRIVATE_IDENTIFIER",forKey:"transmitter")
    let hub = Hub(defaults:prefs)
    let report = hub.diagnosticSummary
    #expect(report.contains("Retries 0"))
    #expect(!report.contains("PRIVATE_IDENTIFIER"))
    #expect(!report.contains("/Users/"))
    #expect(!report.contains("http"))
    #expect(report.split(separator:"\n").count == 6)
}

@MainActor @Test func cancelThenResetCannotTurnTailOfTripleIntoSend() async throws {
    let control = Interaction()
    var actions: [TapAction] = []
    control.onResult = { action, _ in actions.append(action) }
    for index in 0..<3 {
        control.usb(true, at: uptimeMS())
        control.usb(false, at: uptimeMS())
        if index == 0 {
            control.cancel()
            control.reset(.normal)
        }
        try await Task.sleep(for: .milliseconds(200))
    }
    try await Task.sleep(for: .milliseconds(920))
    #expect(actions.isEmpty)
    #expect(!control.isPending)
}

@MainActor @Test func usbResetPreservesRejectionAfterBounce() {
    let control = Interaction(now: { 10_100 })
    var candidates = 0
    control.canSend = { candidates += 1; return false }
    control.usb(true, at: 10_000)
    control.usb(false, at: 10_020)
    control.usb(true, at: 10_030) // too soon to be a second tap
    #expect(!control.isPending)
    control.reset(.fast)
    control.usb(false, at: 10_050)
    control.usb(true, at: 10_230)
    #expect(!control.isPending)
    #expect(candidates == 1)
    control.cancel()
}
