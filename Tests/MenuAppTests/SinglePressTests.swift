import Foundation
import RemoteCore
import Testing
@testable import MenuApp

@MainActor private final class ButtonRun {
    var time = 5000
    var tick = 0
    var intent: Interaction.DirectPress? = .toggle
    var results: [TapAction] = []
    var shown: Beat?
    var checks = 0
    lazy var input = Interaction(now: { [unowned self] in time })

    init() {
        input.directDictation = { [unowned self] in
            checks += 1
            return intent
        }
        input.onBeat = { [unowned self] in shown = $0 }
        input.selectorVisible = { [unowned self] in shown != nil }
        input.onResult = { [unowned self] action, focus in
            #expect(focus == nil)
            results.append(action)
        }
    }

    func report(_ down: Bool = false, delay: Int = 0) {
        input.receive(.button(pressed: down, milliseconds: tick * 110), arrived: time - delay)
        tick += 1
        time += 110
    }

    func idle(_ n: Int) { for _ in 0..<n { report() } }
}

@MainActor @Test func directPressRequiresReleaseAndIdleAndNeverOpensSelector() {
    let run = ButtonRun()
    run.idle(100)
    #expect(run.checks == 0)
    for count in 1...3 {
        run.report(true)
        #expect(run.shown == nil && run.input.isPending)
        run.report()
        #expect(run.results.count == count - 1)
        run.report()
        #expect(run.results == Array(repeating: .dictate, count: count))
        #expect(run.shown == nil && !run.input.isPending)
        run.idle(15)
    }
    #expect(run.checks == 6)
}

@MainActor @Test func directPressCannotSurviveAmbiguity() {
    for fault in ["held", "lost", "duplicate", "disconnected", "late", "extra", "mode", "client", "device", "busy", "cancel"] {
        let run = ButtonRun()
        run.intent = .start(client: 8, device: 50)
        run.idle(12)
        run.report(true)
        switch fault {
        case "held": run.report(true)
        case "lost": run.tick += 1
        case "duplicate": run.tick -= 1
        case "late": run.report(delay: 200)
        case "disconnected": run.input.reset(.normal, changedDevice: true)
        case "extra": run.report(); run.report(true)
        case "mode": run.intent = .toggle
        case "client": run.intent = .start(client: 9, device: 50)
        case "device": run.intent = .start(client: 8, device: 51)
        case "busy": run.intent = nil
        default: run.input.cancel()
        }
        run.idle(45)
        #expect(run.results.isEmpty && run.shown == nil && !run.input.isPending, "\(fault)")
    }
}

@MainActor @Test func quickStartIsDecidedOnceAndMenuRemainsUsableDuringDictation() {
    let run = ButtonRun()
    run.intent = .start(client: 9, device: 13)
    run.idle(10)
    run.report(true)
    run.idle(15)
    #expect(run.results == [.dictate])
    run.intent = nil
    run.report(true)
    run.idle(22)
    #expect(run.shown != nil)
    run.intent = .start(client: 9, device: 13)
    run.report(true)
    run.idle(4)
    #expect(run.results == [.dictate, .send])
    #expect(run.checks == 3)
}

@MainActor @Test func dictationOnlyOverridesQuickStartWithoutLosingSavedOrderOrTiming() throws {
    let domain = "test.dji-vibe-mic." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let run = ButtonRun()
    let hub = Hub(defaults: defaults, input: run.input)
    hub.prepareControls()
    hub.setControlLink(.bluetooth, transmitter: "test")
    #expect(!hub.quickStart && !hub.dictationOnly && hub.requiresCalibration)
    hub.order = .legacy
    hub.quickStart = true
    #expect(hub.requiresCalibration)
    hub.dictationOnly = true
    #expect(hub.visibleActions == [.dictate] && !hub.requiresCalibration)
    hub.section = .practice
    #expect(!hub.canCalibrate)
    run.idle(12)
    run.report(true)
    run.idle(12)
    #expect(hub.practiceListening && hub.result == .dictate)
    run.report(true)
    run.idle(12)
    #expect(!hub.practiceListening && hub.result == .dictate)
    #expect(hub.lastDelivery == .none)
    let restored = Hub(defaults: defaults)
    #expect(restored.quickStart && restored.dictationOnly)
    restored.setControlLink(.bluetooth, transmitter: "test")
    restored.dictationOnly = false
    #expect(restored.requiresCalibration && restored.visibleActions == BeatOrder.legacy.actions)
    let profile = CalibrationProfile(transmitter: "test", pace: .normal, defaults: defaults)
    profile.save(330, in: defaults)
    restored.setControlLink(nil, transmitter: nil)
    restored.setControlLink(.bluetooth, transmitter: "test")
    restored.dictationOnly = true
    restored.dictationOnly = false
    #expect(restored.calibratedDelay == 330 && !restored.requiresCalibration)
}

@MainActor @Test func directUSBInputRequiresUSBOnlyAndDictationOnly() throws {
    let domain = "test.dji-vibe-mic." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let hub = Hub(defaults: defaults)
    hub.preference = .usb
    hub.setControlLink(.usb, transmitter: nil)
    #expect(!hub.usesDirectUSBInput)
    hub.directUSBInput = true
    #expect(hub.usesDirectUSBInput && hub.visibleActions == [.dictate])
    #expect(!hub.hasAudioPath)
    let restored = Hub(defaults: defaults)
    #expect(restored.usesDirectUSBInput)
    restored.preference = .bluetooth
    #expect(!restored.usesDirectUSBInput)
    restored.preference = .usb
    restored.dictationOnly = false
    #expect(!restored.usesDirectUSBInput && !restored.directUSBInput)
}

@MainActor @Test func directUSBAndPreviewNeverIssueAnEditingAction() async throws {
    for preview in [false, true] {
        let input = Interaction()
        input.directDictation = { .toggle }
        input.selectorVisible = { false }
        input.onBeat = { #expect($0 == nil) }
        var fired: [TapAction] = []
        input.onResult = { action, focus in
            #expect(focus == nil)
            fired.append(action)
        }
        if preview { input.previewTap(bluetooth: true) }
        else {
            input.usb(true, at: uptimeMS())
            input.usb(false, at: uptimeMS())
        }
        #expect(input.isPending && fired.isEmpty)
        try await Task.sleep(for: .milliseconds(230))
        #expect(fired == [.dictate] && !input.isPending)
    }
}

@MainActor @Test func modeChangeWhileHeldDoesNotReinterpretOrReplayThePress() {
    let domain = "test.dji-vibe-mic." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let run = ButtonRun()
    let hub = Hub(defaults: defaults, input: run.input)
    hub.prepareControls()
    hub.section = .practice
    run.idle(12)
    run.report(true)
    #expect(run.input.isPending)
    hub.dictationOnly = true
    run.idle(18)
    #expect(!run.input.isPending && hub.result == nil)
    run.report(true)
    hub.dictationOnly = false
    run.idle(18)
    #expect(!run.input.isPending && hub.result == nil)
    hub.quickStart = true
    // A down level before the new mode has seen a release may be a held key.
    run.report(true)
    run.idle(18)
    #expect(!hub.practiceListening && hub.result == nil)
    run.report(true)
    run.idle(18)
    #expect(hub.practiceListening && hub.result == .dictate)
    var shown: Beat?
    hub.displayBeat = { shown = $0 }
    hub.selectorVisible = { shown != nil }
    run.report(true)
    run.idle(13)
    #expect(shown != nil && hub.result == nil)
    run.report(true)
    run.idle(12)
    #expect(!hub.practiceListening && hub.result == .dictate)
    #expect(hub.lastDelivery == .none)
}

@MainActor @Test func singlePressRequiresAllIdleEvidenceForQuickStart() {
    for bar in [nil, UInt32(41)] {
        for running in [false, true] {
            for input in [CodexInput.idle, .ambiguous, .other, .virtual] {
                let sample = DictationSample(bar: bar, input: input, running: running)
                #expect(!sample.busy == (bar == nil && !running && input == .idle))
            }
        }
    }
    #expect(DictationSample.idleClient(.init()) == nil)
}
