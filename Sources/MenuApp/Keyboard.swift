@preconcurrency import ApplicationServices
import AppKit
import Carbon.HIToolbox
import RemoteCore

extension Shortcut {
    var keycaps: [String] {
        if standalone != nil {
            return [
                [
                    54: localized("右 ⌘"), 55: localized("左 ⌘"), 56: localized("左 ⇧"),
                    58: localized("左 ⌥"), 59: localized("左 ⌃"),
                    60: localized("右 ⇧"), 61: localized("右 ⌥"), 62: localized("右 ⌃"),
                    63: "fn",
                ][key] ?? "fn"
            ]
        }
        var caps: [String] = []
        if flags.contains(.maskControl) { caps.append("⌃") }
        if flags.contains(.maskAlternate) { caps.append("⌥") }
        if flags.contains(.maskShift) { caps.append("⇧") }
        if flags.contains(.maskCommand) { caps.append("⌘") }
        let symbols: [UInt16: String] = [
            36: "↩", 48: "⇥", 49: localized("空格"), 51: "⌫", 53: "Esc", 64: "F17", 71: "Clear", 76: "⌤",
            79: "F18", 80: "F19",
            90: "F20",
            96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11", 105: "F13", 106: "F16",
            107: "F14", 109: "F10", 111: "F12", 113: "F15", 114: "Help", 115: "↖", 116: "⇞", 117: "⌦",
            118: "F4", 119: "↘", 120: "F2", 121: "⇟", 122: "F1", 123: "←", 124: "→", 125: "↓", 126: "↑",
        ]
        return caps + [symbols[key] ?? translatedKey()]
    }

    /// VoiceOver should pronounce a shortcut even when its punctuation
    /// setting skips the modifier glyphs or the Return arrow.
    var spoken: String {
        let names: [Character: String] = [
            "⌃": "Control", "⌥": "Option", "⇧": "Shift", "⌘": "Command", "↩": "Return", "⌤": "Enter",
            "⇥": "Tab", "⌫": "Delete", "⌦": localized("向前删除"), "↖": "Home", "↘": "End",
            "⇞": localized("上一页"), "⇟": localized("下一页"),
            "←": localized("向左"), "→": localized("向右"), "↓": localized("向下"),
            "↑": localized("向上"),
        ]
        return keycaps.map { cap in
            cap.map { names[$0] ?? String($0) }.joined()
        }.joined(separator: localized("，", comment: "Separator between spoken shortcut keys"))
    }

    private func translatedKey() -> String {
        let fallback = localized("键 \(String(key))")
        guard let input = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
            let raw = TISGetInputSourceProperty(input, kTISPropertyUnicodeKeyLayoutData)
        else { return fallback }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return fallback }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var state: UInt32 = 0
        var length = 0
        var result = [UniChar](repeating: 0, count: 8)
        let status = UCKeyTranslate(
            layout, key, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
            OptionBits(kUCKeyTranslateNoDeadKeysMask), &state, result.count, &length, &result)
        guard status == noErr, length > 0 else { return fallback }
        return String(utf16CodeUnits: result, count: length).uppercased()
    }
}

/// This only holds object identities for one gesture. No value, selected text,
/// screen contents or clipboard is requested from any application.
struct Focus {
    let pid: pid_t
    let window: CGWindowID

    // Counts and elapsed time only. No key codes or mouse coordinates.
    let inputStamp: [UInt32]
    private static let interactions: [CGEventType] = [
        .leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .keyUp, .flagsChanged, .scrollWheel,
    ]
    static func physicalActivity() -> [UInt32] {
        interactions.map { CGEventSource.counterForEventType(.hidSystemState, eventType: $0) }
    }

    static func activity() -> [UInt32] {
        interactions.map {
            CGEventSource.counterForEventType(.combinedSessionState, eventType: $0)
        }
    }

    // A button report may have been waiting behind a user interaction on
    // the main queue. Reject it even if both focus snapshots would match.
    static func quiet(since arrival: Int, now: Int, age: (CGEventType) -> TimeInterval) -> Bool {
        guard arrival >= 0, arrival <= now + 1, now - arrival < 170 else { return false }
        let elapsed = Double(max(0, now - arrival) + 1) / 1000
        return interactions.allSatisfy { age($0) > elapsed }
    }

    // Check permission at delivery as well as at the initial press.
    enum Access: Equatable {
        case denied, waitingForPost, t3Only, allowed

        var granted: Bool { self == .allowed || self == .t3Only }

        func route(to bundleID: String?) -> Route? {
            if granted && bundleID == Focus.t3ID { return .t3 }
            return self == .allowed ? .global : nil
        }
    }

    enum Route { case t3, global }
    static let t3ID = "com.t3tools.t3code"

    static var supportsScopedAccess: Bool {
        #if compiler(>=6.4.4)
        if #available(macOS 27.3, *) { return true }
        #endif
        return false
    }

    // The target-specific AX query is advisory. macOS enforces the actual post.
    static func t3Access(prompt: Bool = false) -> Bool {
        #if compiler(>=6.4.4)
        if #available(macOS 27.3, *) {
            var options: [String: Any] = [kAXTrustedCheckOptionTargetBundleIdentifier as String: t3ID]
            if prompt { options[kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String] = true }
            return AXIsProcessTrustedWithOptions(options as CFDictionary)
        }
        #endif
        return false
    }

    static var access: Access {
        if AXIsProcessTrusted() && CGPreflightPostEventAccess() { return .allowed }
        if t3Access() { return .t3Only }
        return AXIsProcessTrusted() ? .waitingForPost : .denied
    }

    static var authorized: Bool { access == .allowed }

    static var canSendToFrontmost: Bool {
        access.route(to: NSWorkspace.shared.frontmostApplication?.bundleIdentifier) != nil
    }

    // Like a physical keyboard, leave field selection to the foreground app.
    // Only compare process and normal window IDs, ignoring floating overlays.
    static func foregroundWindow(pid: pid_t, windows: [[String: Any]]) -> CGWindowID? {
        let front = windows.first {
            $0[kCGWindowOwnerPID as String] as? pid_t == pid &&
            $0[kCGWindowLayer as String] as? Int == 0
        }
        return front?[kCGWindowNumber as String] as? CGWindowID
    }

    static func current(since arrival: Int? = nil,
                        blocked: (DeliveryStatus) -> Void) -> Focus? {
        let started = uptimeMS()
        guard !IsSecureEventInputEnabled() else { blocked(.secure); return nil }
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != getpid(), !app.isTerminated else { blocked(.window); return nil }
        guard access.route(to: app.bundleIdentifier) != nil else { blocked(.denied); return nil }
        guard CGEventSource.flagsState(.combinedSessionState)
            .intersection(Shortcut.mask.union(.maskSecondaryFn)).isEmpty else { blocked(.activity); return nil }
        let stamp = activity()
        if let arrival {
            guard started - arrival < 170 else { blocked(.expired); return nil }
            guard quiet(since: arrival, now: started, age: {
                CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)
            }) else { blocked(.activity); return nil }
        }
        let pid = app.processIdentifier
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        let window = foregroundWindow(pid: pid, windows: list as? [[String: Any]] ?? [])
        guard stamp == activity() else { blocked(.activity); return nil }
        guard uptimeMS() - started < 100 else { blocked(.expired); return nil }
        guard let window, window != kCGNullWindowID,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { blocked(.window); return nil }
        return Focus(pid: pid, window: window, inputStamp: stamp)
    }

    /// Construct the entire chord before posting anything, including releases.
    static func events(for shortcut: Shortcut) -> [CGEvent] {
        guard let source = CGEventSource(stateID: .privateState) else { return [] }
        var sequence: [CGEvent] = []
        for step in shortcut.strokes {
            guard
                let event = CGEvent(
                    keyboardEventSource: source, virtualKey: step.key,
                    keyDown: step.pressed)
            else { return [] }
            if step.modifier { event.type = .flagsChanged }
            event.flags = step.flags
            sequence.append(event)
        }
        return sequence
    }

    // Only for the explicit diagnostic. Separate down and up in time so
    // clients sampling key state can observe the press. Always release the
    // chord, even if the test task is cancelled or the app quits.
    private static var testReleases: [CGEvent] = []
    static func releaseTestKeys() {
        let releases = testReleases
        testReleases = []
        for event in releases {
            event.timestamp = mach_absolute_time()
            event.post(tap: .cghidEventTap)
        }
    }

    /// Only the settings window can initiate this test. Never target an editor.
    static func postTest(_ shortcut: Shortcut, in window: NSWindow?) -> Bool {
        guard DictationCheck.canAutomate(shortcut), authorized else { return false }
        let sequence = events(for: shortcut)
        guard testReleases.isEmpty, let keyUp = sequence.firstIndex(where: { $0.type == .keyUp }),
              NSApp.isActive, window?.isKeyWindow == true,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid(),
              !IsSecureEventInputEnabled(),
              CGEventSource.flagsState(.combinedSessionState).intersection(Shortcut.mask.union(.maskSecondaryFn)).isEmpty
        else { return false }
        testReleases = Array(sequence[keyUp...])
        for event in sequence[..<keyUp] { event.post(tap: .cghidEventTap) }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(45))
            releaseTestKeys()
        }
        return true
    }

    func blockedReason(at end: Focus) -> DeliveryStatus? {
        guard pid == end.pid, window == end.window else { return .window }
        return inputStamp == end.inputStamp ? nil : .activity
    }

    func send(_ shortcut: Shortcut) -> DeliveryStatus {
        let started = uptimeMS()
        var failure = DeliveryStatus.window
        guard let end = Self.current(blocked: { failure = $0 }) else { return failure }
        if let reason = blockedReason(at: end) { return reason }
        let sequence = Self.events(for: shortcut)
        guard !sequence.isEmpty, let app = NSRunningApplication(processIdentifier: pid),
              let route = Self.access.route(to: app.bundleIdentifier) else { return .denied }
        guard !IsSecureEventInputEnabled() else { return .secure }
        guard Self.activity() == inputStamp else { return .activity }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return .window }
        guard uptimeMS() - started < 100 else { return .expired }
        switch route {
        case .t3:
            // Never retry through the system event stream on a scoped grant.
            for event in sequence { event.postToPid(pid) }
        case .global:
            for event in sequence { event.post(tap: .cghidEventTap) }
        }
        return .posted
    }
}
