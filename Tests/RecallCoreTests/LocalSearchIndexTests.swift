import Foundation
import XCTest
@testable import RecallCore

final class LocalSearchIndexTests: XCTestCase {
    func testRanksMatchingCodexThreadAndSkipsRecallSearchSessions() throws {
        let fixture = try SearchFixture()
        let targetURL = try fixture.writeCodex(
            sessionId: "target-codex",
            message: "We should migrate Stripe meter events to Metronome and preserve both billing paths."
        )
        try fixture.writeCodex(
            sessionId: "recall-search",
            message: "You are the search engine for Recall. Find stripe metronome migration."
        )
        try fixture.index.refresh()

        let results = try fixture.index.retrieve(query: "stripe metronome migration")

        XCTAssertEqual(results.first?.candidate.sessionId, "target-codex")
        XCTAssertEqual(results.first?.sourcePath, targetURL.path)
        XCTAssertFalse(results.contains { $0.candidate.sessionId == "recall-search" })
    }

    func testUsesLegacyCodexSessionMetadataId() throws {
        let fixture = try SearchFixture()
        try fixture.writeLegacyCodex(
            sessionId: "legacy-session-id",
            message: "Legacy metronome migration discussion"
        )
        try fixture.index.refresh()

        let result = try XCTUnwrap(fixture.index.retrieve(query: "metronome migration").first)

        XCTAssertEqual(result.candidate.sessionId, "legacy-session-id")
        XCTAssertEqual(result.candidate.lastUsed, "2025-01-01T00:00:01Z")
    }

    func testPreservesTranscriptTextInSearchExcerpts() throws {
        let fixture = try SearchFixture()
        let credential = ["rk", "live", String(repeating: "A", count: 64)]
            .joined(separator: "_")
        try fixture.writeCodex(
            sessionId: "secret-thread",
            message: "Stripe migration credential \(credential) should never leave local parsing."
        )
        try fixture.index.refresh()

        let result = try XCTUnwrap(fixture.index.retrieve(query: "stripe migration").first)

        XCTAssertTrue(result.candidate.summary.contains(credential))
        XCTAssertTrue(result.candidate.matchedExcerpt?.contains(credential) == true)
    }

    func testIndexesClaudeTextBlocksAndResumableMetadata() throws {
        let fixture = try SearchFixture()
        try fixture.writeClaude(
            sessionId: "target-claude",
            cwd: "/tmp/payments",
            title: "Stripe API migration",
            message: "Move the existing payment endpoints to the new Stripe API."
        )
        try fixture.index.refresh()

        let result = try XCTUnwrap(fixture.index.retrieve(query: "stripe api migration").first)

        XCTAssertEqual(result.candidate.provider, .claude)
        XCTAssertEqual(result.candidate.sessionId, "target-claude")
        XCTAssertEqual(result.candidate.cwd, "/tmp/payments")
        XCTAssertEqual(result.candidate.title, "Stripe API migration")
    }

    func testSearchUsesCachedSnapshotUntilBackgroundRefreshProcessesChanges() throws {
        let fixture = try SearchFixture()
        let url = try fixture.writeCodex(sessionId: "changing", message: "Initial apple discussion")
        try fixture.index.refresh()
        XCTAssertEqual(try fixture.index.retrieve(query: "apple").count, 1)

        try fixture.appendCodexMessage("Follow-up banana discussion", to: url)

        XCTAssertTrue(try fixture.index.retrieve(query: "banana").isEmpty)
        XCTAssertEqual(try fixture.index.refreshChangedFiles(at: [url.path]), 1)
        XCTAssertEqual(try fixture.index.retrieve(query: "banana").first?.candidate.sessionId, "changing")
    }

    func testTargetedRefreshUpdatesCodexAndClaudeTranscripts() throws {
        let fixture = try SearchFixture()
        let codexURL = try fixture.writeCodex(sessionId: "codex-changing", message: "Initial codex topic")
        let claudeURL = try fixture.writeClaude(
            sessionId: "claude-changing",
            cwd: "/tmp/claude",
            title: "Initial Claude topic",
            message: "Initial claude topic"
        )
        XCTAssertEqual(try fixture.index.refresh(), 2)

        try fixture.appendCodexMessage("Codex targeted refresh needle", to: codexURL)
        try fixture.appendClaudeMessage("Claude targeted refresh needle", to: claudeURL)

        XCTAssertEqual(
            try fixture.index.refreshChangedFiles(at: [codexURL.path, claudeURL.path]),
            2
        )
        XCTAssertEqual(
            try fixture.index.searchCached(query: "codex targeted needle").first?.candidate.sessionId,
            "codex-changing"
        )
        XCTAssertEqual(
            try fixture.index.searchCached(query: "claude targeted needle").first?.candidate.sessionId,
            "claude-changing"
        )
    }

    func testTargetedRefreshRemovesDeletedTranscriptAndIgnoresOtherFiles() throws {
        let fixture = try SearchFixture()
        let url = try fixture.writeCodex(sessionId: "deleted", message: "Disposable transcript needle")
        XCTAssertEqual(try fixture.index.refresh(), 1)

        try FileManager.default.removeItem(at: url)
        XCTAssertEqual(try fixture.index.refreshChangedFiles(at: [url.path]), 1)
        XCTAssertTrue(try fixture.index.searchCached(query: "disposable needle").isEmpty)
        XCTAssertEqual(try fixture.index.refreshChangedFiles(at: [fixture.root.appendingPathComponent("other.jsonl").path]), 0)
    }

    func testHistoryWatcherIndexesNewCodexAndClaudeTranscripts() throws {
        let fixture = try SearchFixture()
        _ = try fixture.writeCodex(sessionId: "seed-codex", message: "Seed codex transcript")
        _ = try fixture.writeClaude(
            sessionId: "seed-claude",
            cwd: "/tmp/claude",
            title: "Seed Claude transcript",
            message: "Seed claude transcript"
        )
        try fixture.index.refresh()

        let watcher = TranscriptHistoryWatcher(
            index: fixture.index,
            latency: 0.05,
            debounceInterval: 0.05
        )
        XCTAssertTrue(watcher.start())
        defer { watcher.stop() }

        _ = try fixture.writeCodex(sessionId: "watched-codex", message: "Quartz codex watcher needle")
        _ = try fixture.writeClaude(
            sessionId: "watched-claude",
            cwd: "/tmp/watched-claude",
            title: "Watched Claude transcript",
            message: "Topaz claude watcher needle"
        )

        let deadline = Date().addingTimeInterval(4)
        var codexSession: String?
        var claudeSession: String?
        repeat {
            codexSession = try fixture.index.searchCached(query: "quartz watcher").first?.candidate.sessionId
            claudeSession = try fixture.index.searchCached(query: "topaz watcher").first?.candidate.sessionId
            if codexSession != nil, claudeSession != nil { break }
            Thread.sleep(forTimeInterval: 0.05)
        } while Date() < deadline

        XCTAssertEqual(codexSession, "watched-codex")
        XCTAssertEqual(claudeSession, "watched-claude")
    }

    func testOnDeviceSearchDoesNotRequireAnExternalHarness() async throws {
        let fixture = try SearchFixture()
        try fixture.writeCodex(
            sessionId: "closest",
            message: "Build a sandboxed macOS toolbar with security scoped bookmarks."
        )
        try fixture.writeClaude(
            sessionId: "other",
            cwd: "/tmp/other",
            title: "Unrelated billing task",
            message: "Reconcile subscription invoices and tax records."
        )
        try fixture.index.refresh()
        let service = HarnessSearchService(
            localIndex: fixture.index,
            usesExternalReranking: false
        )

        let results = try await service.search(
            query: "sandbox security bookmarks",
            configuration: RecallConfiguration(maximumCandidates: 1),
            onActivity: { _ in }
        )

        XCTAssertEqual(results.map(\.sessionId), ["closest"])
    }

    func testCanonicalizesModelSelectionsAndRejectsInventedSessions() throws {
        let fixture = try SearchFixture()
        try fixture.writeCodex(
            sessionId: "real-session",
            message: "A contextual discussion about launch latency and warm processes."
        )
        try fixture.index.refresh()

        let selections = [
            RecallCandidate(
                provider: .codex,
                sessionId: "real-session",
                title: "Model supplied title",
                summary: "Matches the warm-process intent.",
                cwd: "/invented/path",
                matchedExcerpt: "launch latency and warm processes"
            ),
            RecallCandidate(
                provider: .codex,
                sessionId: "invented-session",
                title: "Invented",
                summary: "Should not survive validation."
            ),
        ]

        let results = try fixture.index.canonicalCandidates(for: selections)

        XCTAssertEqual(results.map(\.sessionId), ["real-session"])
        XCTAssertEqual(
            results.first?.title,
            "A contextual discussion about launch latency and warm processes."
        )
        XCTAssertEqual(results.first?.cwd, "/tmp/project")
        XCTAssertEqual(results.first?.summary, "Matches the warm-process intent.")
    }

    func testReconfiguringHistoryDirectoriesRemovesUnauthorizedResults() throws {
        let fixture = try SearchFixture()
        try fixture.writeCodex(sessionId: "removed", message: "Temporary quartz discussion")
        try fixture.index.refresh()
        XCTAssertEqual(try fixture.index.retrieve(query: "quartz").count, 1)

        fixture.index.configureHistoryDirectories([:])
        try fixture.index.refresh()

        XCTAssertTrue(try fixture.index.searchCached(query: "quartz").isEmpty)
    }
}

private final class SearchFixture {
    let root: URL
    let index: LocalSearchIndex

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RecallSearchTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        index = LocalSearchIndex(
            homeDirectory: root,
            databaseURL: root.appendingPathComponent("cache/search.sqlite3")
        )
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    @discardableResult
    func writeCodex(sessionId: String, message: String) throws -> URL {
        let directory = root.appendingPathComponent(".codex/sessions/2026/01/01")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("rollout-\(sessionId).jsonl")
        let records: [[String: Any]] = [
            [
                "timestamp": "2026-01-01T00:00:00Z",
                "type": "session_meta",
                "payload": ["session_id": sessionId, "cwd": "/tmp/project"],
            ],
            [
                "timestamp": "2026-01-01T00:00:01Z",
                "type": "event_msg",
                "payload": ["type": "user_message", "message": message],
            ],
        ]
        try writeJSONLines(records, to: url)
        return url
    }

    func appendCodexMessage(_ message: String, to url: URL) throws {
        let record: [String: Any] = [
            "timestamp": "2026-01-01T00:00:02Z",
            "type": "event_msg",
            "payload": ["type": "user_message", "message": message],
        ]
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        let data = try JSONSerialization.data(withJSONObject: record)
        try handle.write(contentsOf: data + Data([0x0A]))
    }

    func writeLegacyCodex(sessionId: String, message: String) throws {
        let directory = root.appendingPathComponent(".codex/sessions/2025/01/01")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("rollout-legacy-\(sessionId).jsonl")
        let records: [[String: Any]] = [
            [
                "timestamp": "2025-01-01T00:00:00Z",
                "type": "session_meta",
                "payload": ["id": sessionId, "cwd": "/tmp/legacy"],
            ],
            [
                "timestamp": "2025-01-01T00:00:01Z",
                "type": "event_msg",
                "payload": ["type": "user_message", "message": message],
            ],
        ]
        try writeJSONLines(records, to: url)
    }

    @discardableResult
    func writeClaude(sessionId: String, cwd: String, title: String, message: String) throws -> URL {
        let directory = root.appendingPathComponent(".claude/projects/example")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(sessionId).jsonl")
        let records: [[String: Any]] = [
            ["type": "ai-title", "aiTitle": title, "sessionId": sessionId],
            [
                "type": "user",
                "sessionId": sessionId,
                "cwd": cwd,
                "timestamp": "2026-01-01T00:00:00Z",
                "message": [
                    "role": "user",
                    "content": [["type": "text", "text": message]],
                ],
            ],
        ]
        try writeJSONLines(records, to: url)
        return url
    }

    func appendClaudeMessage(_ text: String, to url: URL) throws {
        let record: [String: Any] = [
            "type": "user",
            "sessionId": url.deletingPathExtension().lastPathComponent,
            "cwd": "/tmp/claude",
            "timestamp": "2026-01-01T00:00:01Z",
            "message": ["role": "user", "content": text],
        ]
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        let data = try JSONSerialization.data(withJSONObject: record)
        try handle.write(contentsOf: data + Data([0x0A]))
    }

    private func writeJSONLines(_ records: [[String: Any]], to url: URL) throws {
        let data = try records.reduce(into: Data()) { output, record in
            output.append(try JSONSerialization.data(withJSONObject: record))
            output.append(0x0A)
        }
        try data.write(to: url)
    }
}
