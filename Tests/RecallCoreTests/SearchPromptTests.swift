import XCTest
@testable import RecallCore

final class SearchPromptTests: XCTestCase {
    func testSearchPromptProvidesLeadsAndBoundsFilesystemTools() {
        let candidate = RecallCandidate(
            provider: .codex,
            sessionId: "session-123",
            title: "Meter migration",
            summary: "Migrated billing meters"
        )

        let prompt = SearchPrompt.make(
            query: "stripe metronome migration",
            localResults: [LocalSearchResult(
                candidate: candidate,
                rank: 1,
                bm25Score: -4.2,
                sourcePath: "/Users/test/.codex/sessions/thread.jsonl"
            )],
            historyDirectories: [
                URL(fileURLWithPath: "/Users/test/.codex/sessions"),
                URL(fileURLWithPath: "/Users/test/.claude/projects"),
            ],
            maximumCandidates: 2
        )

        XCTAssertTrue(prompt.contains("session-123"))
        XCTAssertTrue(prompt.contains("/Users/test/.codex/sessions/thread.jsonl"))
        XCTAssertTrue(prompt.contains("hints, not a closed candidate list"))
        XCTAssertTrue(prompt.contains("at most three search/inspection rounds"))
        XCTAssertTrue(prompt.contains("Never\nmodify files"))
        XCTAssertTrue(prompt.contains("/Users/test/.claude/projects"))
    }
}
