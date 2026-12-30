import Foundation
import Testing
import RemoteCore

@Test func defaultChords() {
    let bindings = Bindings()
    #expect(bindings[.dictate].strokes.map(\.key) == [59, 58, 2, 2, 58, 59])
    #expect(bindings[.send].strokes.map(\.key) == [36, 36])
    #expect(bindings[.undo].strokes.map(\.key) == [55, 6, 6, 55])
    for g in TapAction.allCases {
        let s = bindings[g].strokes
        #expect(s.last?.flags == [])
        #expect(s.filter(\.pressed).map(\.key) == s.filter { !$0.pressed }.reversed().map(\.key))
    }
}

@Test func customChordsRoundTrip() throws {
    var bindings = Bindings()
    #expect(bindings.assign(Shortcut(36), to: .dictate) == false)
    #expect(bindings.assign(Shortcut(0), to: .dictate) == false)
    #expect(bindings.assign(Shortcut(61), to: .dictate) == true)
    #expect(bindings.assign(Shortcut(36, .maskCommand), to: .send) == true)
    #expect(bindings.assign(Shortcut(6, [.maskShift, .maskCommand]), to: .undo) == true)
    #expect(bindings[.dictate].strokes.count == 2)
    #expect(bindings[.dictate].strokes.first?.flags == .maskAlternate)
    let data = try JSONEncoder().encode(bindings.stored)
    let loaded = try JSONDecoder().decode([TapAction: Shortcut].self, from: data)
    #expect(Bindings(loaded) == bindings)
    #expect(Bindings([.send: Shortcut(0)])[.send] == Shortcut.standard(.send))
}

@Test func t3UsesItsLocalDictationShortcutOnlyForDefaultBindings() {
    var bindings = Bindings()
    let app = "com.t3tools.t3code"
    let chord = Shortcut(2, [.maskCommand, .maskShift])
    #expect(bindings.shortcut(for: .dictate, bundleID: app) == chord)
    for id in [nil, "com.openai.codex", "com.t3tools.t3code.helper"] {
        #expect(bindings.shortcut(for: .dictate, bundleID: id) == .standard(.dictate))
    }
    for action in [TapAction.send, .undo] {
        #expect(bindings.shortcut(for: action, bundleID: app) == .standard(action))
    }
    #expect(bindings.assign(chord, to: .undo) == true)
    #expect(bindings.shortcut(for: .dictate, bundleID: app) == .standard(.dictate))
    let custom = Shortcut(96)
    bindings = Bindings([.dictate: custom])
    #expect(bindings.shortcut(for: .dictate, bundleID: app) == custom)
}
