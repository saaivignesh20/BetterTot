import XCTest
@testable import BetterTot

final class NoteAssistantTests: XCTestCase {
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
