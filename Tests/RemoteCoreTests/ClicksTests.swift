import Testing
@testable import RemoteCore

private func tap(_ clicks: inout Clicks, _ start: Int, duration: Int = 45) {
    clicks.update(pressed: true, at: start)
    clicks.update(pressed: true, at: start + 5)
    clicks.update(pressed: false, at: start + duration)
    clicks.update(pressed: false, at: start + duration + 1)
}

@Test func bothConsumerUsagesRepresentOneShutter() {
    var key = Shutter()
    #expect(key.edge(page: 7, usage: 233, pressed: true) == nil)
    #expect(key.edge(page: 12, usage: 0xe2, pressed: true) == nil)
    #expect(key.edge(page: 12, usage: 233, pressed: true) == true)
    #expect(key.edge(page: 12, usage: 234, pressed: true) == nil)
    #expect(key.edge(page: 12, usage: 233, pressed: false) == nil)
    #expect(key.edge(page: 12, usage: 234, pressed: false) == false)
    #expect(key.edge(page: 12, usage: 233, pressed: false) == nil)
}

@Test func priority() {
    #expect(Preference.automatic.select(bluetooth: true, usb: true) == .bluetooth)
    #expect(Preference.automatic.select(bluetooth: false, usb: true) == .usb)
    #expect(Preference.bluetooth.select(bluetooth: false, usb: true) == nil)
    #expect(Preference.usb.select(bluetooth: true, usb: true) == .usb)
    #expect(Preference.automatic.select(bluetooth: false, usb: false) == nil)
}

@Test func miniDiscoveryNames() {
    for name in ["DJI Mic Mini 2-ABC123", "DJIMicMini2-abcdef", "DJI Mic Mini2 (123456)", "DJI Mic Mini 2",
                 "DJI Mic Mini", "DJIMicMini-123ABC", " DJI Mic Mini - 82C069 ", "DJI Mic Mini (123xyz)"] {
        #expect(MiniName.matches(name))
    }
    for name in ["DJI Mic Mini 20", "DJI Mic Mini 2S - 012345", "DJIMicMini-2S", "DJI Mic Mini (2)",
                 "DJI Mic Mini - 2 - 123ABC", "DJI Mic Mini-", "DJI Mic Mini_12345", "DJI Mic Mini-1234 5"] {
        #expect(!MiniName.matches(name))
    }
}

@Test func longerPacesPreserveTheSelectedPreset() {
    #expect(Pace.restored(0) == .normal)
    #expect(Pace.restored(320) == .fast)
    #expect(Pace.restored(400) == .normal)
    #expect(Pace.restored(600) == .relaxed)
    for pace in Pace.allCases {
        #expect(Pace.restored(pace.rawValue) == pace)
        #expect(pace.slot >= 400)
    }
}

@Test func wakeNeverCommitsEvenIfTheConfirmationIsLost() {
    for pace in Pace.allCases {
        var clicks = Clicks(pace: pace)
        tap(&clicks, 100)
        #expect(clicks.selection == nil)
        #expect(clicks.resolve(at: 100 + pace.duration) == nil)
        #expect(clicks.start == nil && clicks.deadline == nil)
    }
}

@Test func everyMillisecondIncludingGuardBands() {
    for elapsed in 100...2450 {
        var clicks = Clicks()
        tap(&clicks, 0)
        tap(&clicks, elapsed)
        let expected: TapAction? = switch elapsed {
        case 550..<1050: .dictate
        case 1200..<1700: .send
        case 1850..<2350: .undo
        default: nil
        }
        #expect(clicks.selection == expected)
        #expect(clicks.resolve(at: elapsed + 154) == nil)
        #expect(clicks.resolve(at: elapsed + 155) == expected)
        #expect(clicks.resolve(at: elapsed + 156) == nil)
    }
}

@Test func heldEarlyExtraAndStalePressesCannotSend() {
    for duration in [700, 701, 1000] {
        var c = Clicks()
        tap(&c, 0)
        tap(&c, 2000, duration: duration)
        #expect(c.resolve(at: 2110 + duration) == nil)
        #expect(c.deadline == nil)
    }
    for extra in [50, 70, 110, 155] {
        var c = Clicks()
        tap(&c, 0)
        tap(&c, 2000)
        c.update(pressed: true, at: 2000 + extra)
        #expect(c.resolve(at: 2155) == nil && c.deadline == nil)
    }
    for stale in [0, 1900, 2040, 2306] {
        var c = Clicks()
        tap(&c, 0)
        tap(&c, 2000)
        if stale < 2045 { c.update(pressed: true, at: stale) }
        #expect(c.resolve(at: max(2155, stale)) == nil)
        #expect(c.deadline == nil)
    }
}

@Test func sampledChoiceNearCenterSurvivesEveryReportPhase() {
    for pace in Pace.allCases {
        for action in BeatOrder.standard.actions {
            let gap = pace.window(action).lowerBound + pace.slot / 2
            for phase in 0..<Clicks.reportMS {
                let second = 1 + (gap + phase) / Clicks.reportMS
                var r = RadioClicks(pace: pace)
                var actions = [TapAction]()
                for i in 0...(second + 6) {
                    if let a = r.consume(.button(pressed: i == 1 || i == second, milliseconds: (i + 1) * 110)) {
                        actions.append(a)
                        #expect(i == second + 2)
                    }
                }
                #expect(actions == [action])
            }
        }
    }
}

@Test func interruptionAndDuplicateHighCannotConfirmSend() {
    for fault in 1...22 {
        var r = RadioClicks()
        for i in 0...26 {
            let event: Radio.Signal = i == fault ? .discontinuity(milliseconds: 110 * (i + 1)) :
                .button(pressed: i == 1 || i == 20, milliseconds: 110 * (i + 1))
            #expect(r.consume(event) == nil)
        }
    }
    for repeated in [2, 21] {
        var r = RadioClicks()
        for i in 0...26 {
            #expect(r.consume(.button(pressed: [1,20,repeated].contains(i), milliseconds: 110 * (i + 1))) == nil)
        }
    }
}
