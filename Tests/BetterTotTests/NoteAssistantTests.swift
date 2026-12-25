import XCTest
@testable import BetterTot

final class NoteAssistantTests: XCTestCase {
    func testTotalsAreWorkedOutByTheApp() {
        for (written, shown) in [
            ("340 + 1250 + 600 = 2290", "340 + 1250 + 600 = 2190"),
            ("3 × 120 + 95 + (2 × 18) = 630 + 95 + 36 = 761", "3 × 120 + 95 + (2 × 18) = 491"),
            ("1,250.50 - 0.25", "1,250.50 - 0.25 = 1250.25"),
            ("10 / 4 = 2", "10 / 4 = 2.5"),
            ("3 nts @ 4200 = 12600", "3 nts @ 4200 = 12600"),
            ("The notes have no prices.", "The notes have no prices."),
            ("(3 + 4 = 7", "(3 + 4 = 7"),
            ("3 ++ 4 = 7", "3 ++ 4 = 7"),
            ("5 / 0 = 0", "5 / 0 = 0"),
            ("", ""),
        ] {
            XCTAssertEqual(Arithmetic.correctingTotal(in: written), shown)
        }
    }

    @available(macOS 26.0, *)
    func testRequestsThatNeedAChecklistOrASum() {
        #if canImport(FoundationModels)
            XCTAssertTrue(AppleNoteAssistant.wantsTaskList("What are my open to-dos?"))
            XCTAssertFalse(AppleNoteAssistant.wantsTaskList("Suggest three things to do there"))
            XCTAssertTrue(AppleNoteAssistant.wantsSum("What is the total budget?"))
            XCTAssertFalse(AppleNoteAssistant.wantsSum("Summarize this note"))
        #endif
    }

    /// Runs on Macs without Apple Intelligence, such as CI runners.
    func testAskingWithoutTheModelFailsWithAReason() async throws {
        guard let assistant = NoteAssistants.onDevice() else {
            throw XCTSkip("This system has no on-device model API.")
        }
        guard let reason = assistant.unavailableReason else {
            throw XCTSkip("The on-device model is available on this Mac.")
        }
        XCTAssertFalse(reason.isEmpty)

        let finished = expectation(description: "The answer stream ends")
        let asking = Task {
            defer { finished.fulfill() }
            for try await _ in assistant.answer(
                "What are my open to-dos?",
                notes: [AssistantNote(title: "Home", text: "- [ ] Buy milk")]
            ) {}
        }
        await fulfillment(of: [finished], timeout: 30)

        guard case .failure = await asking.result else {
            return XCTFail("The stream ended without an error")
        }
    }
}
