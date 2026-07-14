import XCTest
@testable import RecallCore

final class HarnessOutputParserTests: XCTestCase {
    func testParsesCodexResult() throws {
        let parser = HarnessOutputParser(provider: .codex)
        _ = parser.consume(line: #"{"type":"thread.started","thread_id":"search-id"}"#)
        _ = parser.consume(line: #"{"type":"item.completed","item":{"type":"agent_message","text":"<recall-results>{\"candidates\":[{\"provider\":\"claude\",\"sessionId\":\"abc\",\"title\":\"Menu app\",\"summary\":\"Built a menu app\",\"cwd\":\"/tmp/project\",\"lastUsed\":null,\"matchedExcerpt\":null}]}</recall-results>"}}"#)

        let results = try XCTUnwrap(parser.result(maximumCandidates: 2))
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].provider, .claude)
        XCTAssertEqual(results[0].sessionId, "abc")
    }

    func testCodexTurnCompletionIsTerminal() {
        let parser = HarnessOutputParser(provider: .codex)
        let parsed = parser.consume(line: #"{"type":"turn.completed","usage":{}}"#)
        XCTAssertTrue(parsed.isTerminal)
    }

    func testParsesClaudeStatusAndResult() throws {
        let parser = HarnessOutputParser(provider: .claude)
        let status = parser.consume(line: #"{"type":"assistant","message":{"content":[{"type":"text","text":"<recall-status>Searching Codex metadata</recall-status>"}]}}"#)
        _ = parser.consume(line: #"{"type":"result","result":"<recall-results>{\"candidates\":[]}</recall-results>"}"#)

        XCTAssertEqual(status.activities.map(\.message), ["Searching Codex metadata"])
        XCTAssertEqual(parser.result(maximumCandidates: 2)?.count, 0)
    }

    func testClaudeResultIsTerminal() {
        let parser = HarnessOutputParser(provider: .claude)
        let parsed = parser.consume(line: #"{"type":"result","result":"done"}"#)
        XCTAssertTrue(parsed.isTerminal)
    }

    func testRejectsMissingSessionIdentifier() throws {
        let parser = HarnessOutputParser(provider: .codex)
        _ = parser.consume(line: #"{"type":"item.completed","item":{"type":"agent_message","text":"<recall-results>{\"candidates\":[{\"provider\":\"codex\",\"sessionId\":\"\",\"title\":\"Bad\",\"summary\":\"Bad result\"}]}</recall-results>"}}"#)

        XCTAssertEqual(parser.result(maximumCandidates: 2), [])
    }

    func testCapturesClaudeStructuredError() {
        let parser = HarnessOutputParser(provider: .claude)
        _ = parser.consume(line: #"{"type":"result","is_error":true,"result":"Failed to authenticate"}"#)

        XCTAssertEqual(parser.diagnostic, "Failed to authenticate")
    }

    func testParsesEarlyCandidateActivity() {
        let parser = HarnessOutputParser(provider: .codex)
        let parsed = parser.consume(line: #"{"type":"item.completed","item":{"type":"agent_message","text":"<recall-candidate>{\"provider\":\"claude\",\"title\":\"Stripe migration\"}</recall-candidate>"}}"#)

        XCTAssertEqual(parsed.activities.map(\.message), ["Found likely match: Stripe migration"])
        XCTAssertEqual(parsed.activities.map(\.kind), [.candidate])
    }

    func testSelectionValidationRejectsInventedAndDuplicateIds() {
        let allowed = RecallCandidate(
            provider: .codex,
            sessionId: "allowed",
            title: "Allowed",
            summary: "Allowed summary"
        )
        let invented = RecallCandidate(
            provider: .claude,
            sessionId: "invented",
            title: "Invented",
            summary: "Invented summary"
        )

        let validated = HarnessSearchService().validatedSelections(
            [invented, allowed, allowed],
            from: [allowed]
        )

        XCTAssertEqual(validated, [allowed])
    }
}
