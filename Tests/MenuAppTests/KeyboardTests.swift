import CoreGraphics
import Testing
import RemoteCore
@testable import MenuApp

// These are real Core Graphics events. None are posted to the user's session.
@MainActor @Test func generatedEventsIncludeEveryRelease() {
    let defaults = Bindings()
    let custom = [
        Shortcut(61), Shortcut(63), Shortcut(36, [.maskCommand, .maskShift]),
        Shortcut(9, Shortcut.mask), Shortcut(122),
    ]
    for key in TapAction.allCases.map({ defaults[$0] }) + custom {
        let events = Focus.events(for: key)
        #expect(events.count == key.strokes.count)
        #expect(events.last?.flags == [])
        for (event, step) in zip(events, key.strokes) {
            let expected: CGEventType = step.modifier ? .flagsChanged : (step.pressed ? .keyDown : .keyUp)
            #expect(event.type == expected)
            #expect(event.getIntegerValueField(.keyboardEventKeycode) == Int64(step.key))
            #expect(event.flags == step.flags)
            #expect(event.getIntegerValueField(.keyboardEventAutorepeat) == 0)
        }
    }
    #expect(Focus.events(for: Shortcut(0)).isEmpty)
    #expect(Focus.events(for: Shortcut(57)).isEmpty)
}

@MainActor @Test func shortcutDescriptionsDoNotDependOnPunctuation() {
    #expect(Shortcut.standard(.dictate).spoken == "Control，Option，D")
    #expect(Shortcut.standard(.send).spoken == "Return")
    #expect(Shortcut.standard(.undo).spoken == "Command，Z")
    #expect(Shortcut(61).spoken == "右 Option")
    #expect(Shortcut(49, Shortcut.mask).spoken == "Control，Option，Shift，Command，空格")
}

@MainActor @Test func inputBetweenHardwareArrivalAndFocusSnapshotCancels() {
    for kind: CGEventType in [
        .leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .keyUp, .flagsChanged, .scrollWheel,
    ] {
        #expect(!Focus.quiet(since: 100, now: 185) { $0 == kind ? 0.030 : 5 })
    }
    #expect(!Focus.quiet(since: 100, now: 185) { _ in 0.086 })
    #expect(Focus.quiet(since: 100, now: 185) { _ in 0.120 })
    #expect(!Focus.quiet(since: 100, now: 270) { _ in 5 })
    #expect(!Focus.quiet(since: 200, now: 185) { _ in 5 })
    #expect(!Focus.quiet(since: 100, now: 185) { _ in .nan })
}

@MainActor @Test func allShortcutsUseTheSameWindowWithoutAnEditorSnapshot() {
    let start = Focus(pid: 23, window: 42, inputStamp: [1, 0, 0])
    let stable = Focus(pid: 23, window: 42, inputStamp: [1, 0, 0])
    #expect(start.blockedReason(at: stable) == nil)
    #expect(start.blockedReason(at: Focus(pid: 24, window: 42, inputStamp: [1, 0, 0])) == .window)
    #expect(start.blockedReason(at: Focus(pid: 23, window: 43, inputStamp: [1, 0, 0])) == .window)
    #expect(start.blockedReason(at: Focus(pid: 23, window: 42, inputStamp: [2, 0, 0])) == .activity)
    for action in TapAction.allCases {
        let shortcut = Shortcut.standard(action)
        let events = Focus.events(for: shortcut)
        #expect(events.filter { $0.type == .keyDown }.count == 1)
        #expect(events.filter { $0.type == .keyUp }.count == 1)
        #expect(events.first { $0.type == .keyDown }?.getIntegerValueField(.keyboardEventKeycode) == Int64(shortcut.key))
    }
}

@MainActor @Test func floatingDictationBarDoesNotChangeForegroundWindowIdentity() {
    func entry(_ pid: pid_t, _ layer: Int, _ id: CGWindowID) -> [String: Any] {
        [kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer, kCGWindowNumber as String: id]
    }
    let windows = [entry(23, 3, 7), entry(24, 0, 3), entry(23, 0, 42), entry(23, 0, 43)]
    #expect(Focus.foregroundWindow(pid: 23, windows: windows) == 42)
    #expect(Focus.foregroundWindow(pid: 26, windows: windows) == nil)
}

@MainActor @Test func t3PermissionNeverEnablesSystemWideEvents() {
    let t3 = "com.t3tools.t3code"
    for access in [Focus.Access.denied, .waitingForPost] {
        #expect(access.route(to: t3) == nil)
    }
    #expect(Focus.Access.t3Only.route(to: t3) == .t3)
    #expect(Focus.Access.allowed.route(to: t3) == .t3)
    for target in [nil, "com.openai.codex", "com.t3tools.t3code.helper"] {
        #expect(Focus.Access.t3Only.route(to: target) == nil)
    }
    #expect(Focus.Access.allowed.route(to: "com.openai.codex") == .global)
}
