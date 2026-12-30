import Testing
@testable import MenuApp

@MainActor @Test func autoSendStartsOnlyInEmptyIdleComposer() {
    #expect(T3Submission.canStart(.idle, text: " \n"))
    #expect(!T3Submission.canStart(.idle, text: "下書き"))
    #expect(!T3Submission.canStart(.recording, text: ""))
    #expect(!T3Submission.canStart(.processing, text: ""))
    #expect(!T3Submission.canStart(.unavailable, text: ""))
}

@MainActor @Test func autoSendWaitsForStableTranscript() {
    var state = T3Submission()
    #expect(state.check(.recording, text: "", elapsed: 130) == .wait)
    #expect(state.check(.processing, text: "途中", elapsed: 3000) == .wait)
    #expect(state.check(.idle, text: "途中", elapsed: 3200) == .wait)
    #expect(state.check(.idle, text: "完了", elapsed: 3500) == .wait)
    #expect(state.check(.idle, text: "完了", elapsed: 3849) == .wait)
    #expect(state.check(.idle, text: "完了", elapsed: 3850) == .send)
}

@MainActor @Test func autoSendDiscardsFailedOrInterruptedInput() {
    var state = T3Submission()
    #expect(state.check(.unavailable, text: "error", elapsed: 500) == .cancel)
    #expect(state.check(.recording, text: "", elapsed: 1501) == .cancel)
    #expect(state.check(.processing, text: "", elapsed: 30000) == .cancel)
    #expect(state.check(.idle, text: "\n", elapsed: 2000) == .cancel)
    #expect(state.check(.idle, text: "音声", elapsed: 500) == .wait)
    #expect(state.check(.recording, text: "音声", elapsed: 900) == .cancel)
}
