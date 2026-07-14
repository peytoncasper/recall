import Foundation
import XCTest
@testable import RecallCore

final class SessionDirectoryResolverTests: XCTestCase {
    func testExtractsEscapedToolWorkdir() {
        let input = #"tools.exec_command({cmd:\"swift test\",workdir:\"/Users/test/Documents/recall\"})"#
        XCTAssertEqual(
            SessionDirectoryResolver.workdirs(in: input),
            ["/Users/test/Documents/recall"]
        )
    }

    func testPrefersActiveProjectOverBroadSessionRoot() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let project = root.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: project.appendingPathComponent(".git"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let input = #"tools.exec_command({cmd:\"swift test\",workdir:\"\#(project.path)\"})"#
        let payload: [String: Any] = [
            "type": "custom_tool_call",
            "input": input,
        ]
        let line = try JSONSerialization.data(withJSONObject: ["payload": payload])
        let transcript = root.appendingPathComponent("rollout.jsonl")
        try (line + Data("\n".utf8)).write(to: transcript)

        let candidate = RecallCandidate(
            provider: .codex,
            sessionId: "session",
            title: "Recall",
            summary: "Recall work",
            cwd: FileManager.default.homeDirectoryForCurrentUser.path
        )
        XCTAssertEqual(
            SessionDirectoryResolver.resolve(candidate, transcript: transcript),
            project.path
        )
    }
}
