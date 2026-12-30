@preconcurrency import ApplicationServices
import AppKit
import RemoteCore

// Require a real idle -> recording -> idle transition, not a count of button presses.
struct T3Submission {
    enum Phase { case idle, recording, processing, unavailable }
    enum Decision { case wait, send, cancel }
    private var candidate: String?
    private var since = 0

    static func canStart(_ phase: Phase, text: String) -> Bool {
        phase == .idle && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    mutating func check(_ phase: Phase, text: String, elapsed: Int) -> Decision {
        guard elapsed < 30_000, phase != .unavailable else { return .cancel }
        guard phase == .idle else {
            if candidate != nil || (phase == .recording && elapsed > 1500) { return .cancel }
            return .wait
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return candidate == nil && elapsed < 2000 ? .wait : .cancel }
        if candidate != text {
            candidate = text
            since = elapsed
            return .wait
        }
        return elapsed - since >= 350 ? .send : .wait
    }
}

// Read only the focused T3 editor and nearby voice control. No text is logged
// or written to disk. Unknown layouts keep the transcript as a draft.
private struct T3Composer {
    let editor: AXUIElement
    let label: String
    let window: CGWindowID
    let pid: pid_t
    let phase: T3Submission.Phase
    let text: String

    func matches(_ other: Self) -> Bool {
        pid == other.pid && window == other.window && label == other.label && CFEqual(editor, other.editor)
    }

    private static func attribute(_ item: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, key as CFString, &value) == .success else { return nil }
        return value
    }

    private static func element(_ item: AXUIElement, _ key: String) -> AXUIElement? {
        guard let value = attribute(item, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func voicePhase(_ editor: AXUIElement) -> T3Submission.Phase {
        var child = editor
        var budget = 48
        for _ in 0..<5 {
            guard let parent = element(child, kAXParentAttribute),
                  let siblings = attribute(parent, kAXChildrenAttribute) as? [AXUIElement],
                  siblings.count <= 24 else { break }
            var queue = siblings.filter { !CFEqual($0, child) }
            while !queue.isEmpty && budget > 0 {
                let item = queue.removeFirst()
                budget -= 1
                let role = attribute(item, kAXRoleAttribute) as? String
                if role == kAXButtonRole {
                    let title = attribute(item, kAXTitleAttribute) as? String ?? ""
                    let label = title.isEmpty ? attribute(item, kAXDescriptionAttribute) as? String : title
                    switch label {
                    case "Start voice input", "音声入力を開始": return .idle
                    case "Stop voice input", "音声入力を停止": return .recording
                    case "Transcribing…", "文字起こししています…", "Cleaning up…", "クリーンアップ中…": return .processing
                    case "Dismiss voice input error", "Retry transcription": return .unavailable
                    default: break
                    }
                } else if role == kAXGroupRole,
                          let nested = attribute(item, kAXChildrenAttribute) as? [AXUIElement], nested.count <= 16 {
                    queue.append(contentsOf: nested)
                }
            }
            child = parent
        }
        return .unavailable
    }

    static func read(_ focus: Focus) -> Self? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == focus.pid,
              app.bundleIdentifier == Focus.t3ID, Focus.access.route(to: app.bundleIdentifier) == .t3 else { return nil }
        let ax = AXUIElementCreateApplication(focus.pid)
        AXUIElementSetMessagingTimeout(ax, 0.10)
        guard let editor = element(ax, kAXFocusedUIElementAttribute),
              attribute(editor, kAXRoleAttribute) as? String == kAXTextAreaRole,
              let label = [kAXDescriptionAttribute, kAXTitleAttribute].compactMap({ attribute(editor, $0) as? String }).first(where: { !$0.isEmpty }),
              let text = attribute(editor, kAXValueAttribute) as? String else { return nil }
        return Self(editor: editor, label: label, window: focus.window, pid: focus.pid,
                    phase: voicePhase(editor), text: text)
    }
}

final class T3AutoSend {
    private var start: (composer: T3Composer, activity: [UInt32])?
    private var pending: Task<Void, Never>?

    func cancel() {
        pending?.cancel()
        pending = nil
        start = nil
    }

    func toggle(_ focus: Focus, shortcut: Shortcut, enabled: @escaping () -> Bool) -> DeliveryStatus {
        let previous = start
        let activity = Focus.physicalActivity()
        cancel()
        let before = T3Composer.read(focus)
        let result = focus.send(shortcut)
        guard result == .posted, let before else { return result }
        if T3Submission.canStart(before.phase, text: before.text) {
            start = (before, activity)
        } else if before.phase == .recording, let previous, previous.activity == activity,
                  previous.composer.matches(before) {
            let first = previous.composer
            let stop = uptimeMS()
            pending = Task {
                var state = T3Submission()
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(130)) } catch { return }
                    guard enabled(), Focus.physicalActivity() == activity,
                          let now = Focus.current(blocked: { _ in }), now.pid == first.pid,
                          now.window == first.window, let snapshot = T3Composer.read(now),
                          first.matches(snapshot) else { return }
                    switch state.check(snapshot.phase, text: snapshot.text, elapsed: uptimeMS() - stop) {
                    case .wait: continue
                    case .cancel: return
                    case .send:
                        _ = now.send(.standard(.send))
                        return
                    }
                }
            }
        }
        return result
    }
}
