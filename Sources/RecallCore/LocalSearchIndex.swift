import Foundation
import SQLite3

public struct LocalSearchResult: Sendable {
    public let candidate: RecallCandidate
    public let rank: Int
    public let bm25Score: Double
    public let sourcePath: String
}

public final class LocalSearchIndex: @unchecked Sendable {
    public static let shared = LocalSearchIndex()

    public static var defaultDatabaseURL: URL {
        if RecallRuntime.isSandboxedDistribution,
           let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            return caches.appendingPathComponent("Recall/search.sqlite3")
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/Recall/search.sqlite3")
    }

    private let homeDirectory: URL
    private let databaseURL: URL
    private let configurationLock = NSLock()
    private let refreshLock = NSLock()
    private let schemaLock = NSLock()
    private let refreshStateLock = NSLock()
    private let refreshQueue = DispatchQueue(label: "com.recall.index-refresh", qos: .utility)
    private var refreshScheduled = false
    private var configuredTranscriptRoots: [(url: URL, provider: HarnessProvider)]

    public var historyDirectories: [URL] {
        configurationLock.lock()
        defer { configurationLock.unlock() }
        return configuredTranscriptRoots.map(\.url)
    }

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        databaseURL: URL = LocalSearchIndex.defaultDatabaseURL,
        historyDirectories: [HarnessProvider: URL]? = nil
    ) {
        self.homeDirectory = homeDirectory
        self.databaseURL = databaseURL
        configuredTranscriptRoots = Self.transcriptRoots(
            homeDirectory: homeDirectory,
            historyDirectories: historyDirectories
        )
    }

    public func configureHistoryDirectories(_ historyDirectories: [HarnessProvider: URL]) {
        configurationLock.lock()
        configuredTranscriptRoots = Self.transcriptRoots(
            homeDirectory: homeDirectory,
            historyDirectories: historyDirectories
        )
        configurationLock.unlock()
    }

    public func refreshInBackground() {
        refreshStateLock.lock()
        guard !refreshScheduled else {
            refreshStateLock.unlock()
            return
        }
        refreshScheduled = true
        refreshStateLock.unlock()

        refreshQueue.async { [self] in
            _ = try? refresh()
            refreshStateLock.lock()
            refreshScheduled = false
            refreshStateLock.unlock()
        }
    }

    @discardableResult
    public func refresh() throws -> Int {
        refreshLock.lock()
        defer { refreshLock.unlock() }

        let database = try preparedDatabase()
        return try refreshAll(database: database, isCancelled: { false })
    }

    @discardableResult
    public func refreshChangedFiles(at paths: [String]) throws -> Int {
        refreshLock.lock()
        defer { refreshLock.unlock() }

        let relevantPaths = Set(paths.compactMap(normalizedTranscriptPath))
        guard !relevantPaths.isEmpty else { return 0 }

        let database = try preparedDatabase()
        let existing = try database.sourceStates()
        let codexMetadata = CodexMetadataCatalog(dataDirectory: codexMetadataDirectory)
        var changed = 0

        try database.transaction {
            for path in relevantPaths.sorted() {
                if let source = transcriptSource(at: path) {
                    if existing[path] == source.fingerprint { continue }
                    let transcript = try TranscriptParser.parse(
                        source: source,
                        codexMetadata: codexMetadata
                    )
                    try database.replace(source: source, transcript: transcript)
                    changed += 1
                } else if existing[path] != nil {
                    try database.remove(sourcePath: path)
                    changed += 1
                }
            }
        }
        return changed
    }

    func searchCached(query: String, limit: Int = 12) throws -> [LocalSearchResult] {
        let database = try preparedDatabase()
        return try database.search(query: query, limit: limit)
    }

    func canonicalCandidates(for selections: [RecallCandidate]) throws -> [RecallCandidate] {
        let database = try preparedDatabase()
        return try database.canonicalCandidates(for: selections)
    }

    public func retrieve(
        query: String,
        limit: Int = 12,
        onActivity: @escaping @Sendable (SearchActivity) -> Void = { _ in },
        isCancelled: @escaping @Sendable () -> Bool = { false }
    ) throws -> [LocalSearchResult] {
        if isCancelled() { throw RecallError.cancelled }
        onActivity(SearchActivity(kind: .ranking, message: "Ranking local matches"))
        return try searchCached(query: query, limit: limit)
    }

    private func preparedDatabase() throws -> SearchDatabase {
        schemaLock.lock()
        defer { schemaLock.unlock() }
        let database = try SearchDatabase(url: databaseURL)
        try database.prepareSchema()
        return database
    }

    private func refreshAll(
        database: SearchDatabase,
        isCancelled: @escaping @Sendable () -> Bool
    ) throws -> Int {
        let sources = transcriptSources()
        let existing = try database.sourceStates()
        let codexMetadata = CodexMetadataCatalog(dataDirectory: codexMetadataDirectory)
        var changed = 0

        try database.transaction {
            for source in sources {
                if isCancelled() { throw RecallError.cancelled }
                if existing[source.path] == source.fingerprint { continue }

                let transcript = try TranscriptParser.parse(
                    source: source,
                    codexMetadata: codexMetadata
                )
                try database.replace(source: source, transcript: transcript)
                changed += 1
            }

            let currentPaths = Set(sources.map(\.path))
            for stalePath in existing.keys where !currentPaths.contains(stalePath) {
                try database.remove(sourcePath: stalePath)
                changed += 1
            }
        }
        return changed
    }

    private func transcriptSources() -> [TranscriptSource] {
        var sources: [TranscriptSource] = []

        for (root, provider) in transcriptRoots {
            guard let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: TranscriptSource.resourceKeys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }

            for case let url as URL in enumerator where url.pathExtension == "jsonl" {
                if let source = TranscriptSource(url: url, provider: provider) {
                    sources.append(source)
                }
            }
        }
        return sources.sorted { $0.path < $1.path }
    }

    private var transcriptRoots: [(url: URL, provider: HarnessProvider)] {
        configurationLock.lock()
        defer { configurationLock.unlock() }
        return configuredTranscriptRoots
    }

    private func transcriptRoot(for provider: HarnessProvider) -> URL? {
        configuredTranscriptRoots.first { $0.provider == provider }?.url
    }

    private var codexMetadataDirectory: URL? {
        guard !RecallRuntime.hasDefaultHistoryAccess else { return nil }
        return transcriptRoot(for: .codex)?.deletingLastPathComponent()
    }

    private static func transcriptRoots(
        homeDirectory: URL,
        historyDirectories: [HarnessProvider: URL]?
    ) -> [(url: URL, provider: HarnessProvider)] {
        if let historyDirectories {
            return HarnessProvider.allCases.compactMap { provider in
                historyDirectories[provider].map { ($0.standardizedFileURL, provider) }
            }
        }
        return [
            (homeDirectory.appendingPathComponent(".codex/sessions"), .codex),
            (homeDirectory.appendingPathComponent(".claude/projects"), .claude),
        ]
    }

    private func normalizedTranscriptPath(_ path: String) -> String? {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        guard url.pathExtension == "jsonl", provider(for: url) != nil else { return nil }
        return url.path
    }

    private func transcriptSource(at path: String) -> TranscriptSource? {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        guard let provider = provider(for: url) else { return nil }
        return TranscriptSource(url: url, provider: provider)
    }

    private func provider(for url: URL) -> HarnessProvider? {
        let path = url.standardizedFileURL.path
        return transcriptRoots.first { root, _ in
            path.hasPrefix(root.standardizedFileURL.path + "/")
        }?.provider
    }
}

private struct TranscriptSource {
    static let resourceKeys: [URLResourceKey] = [
        .isRegularFileKey,
        .contentModificationDateKey,
        .fileSizeKey,
    ]

    let url: URL
    let provider: HarnessProvider
    let modificationTime: TimeInterval
    let size: Int64

    init?(url: URL, provider: HarnessProvider) {
        guard let values = try? url.resourceValues(forKeys: Set(Self.resourceKeys)),
              values.isRegularFile == true
        else { return nil }
        self.url = url.standardizedFileURL
        self.provider = provider
        modificationTime = values.contentModificationDate?.timeIntervalSince1970 ?? 0
        size = Int64(values.fileSize ?? 0)
    }

    var path: String { url.path }
    var fingerprint: SourceFingerprint { SourceFingerprint(modificationTime: modificationTime, size: size) }
    var sessionIdentifier: String { url.deletingPathExtension().lastPathComponent }
}

private struct SourceFingerprint: Equatable {
    let modificationTime: TimeInterval
    let size: Int64
}

private struct IndexedTranscript {
    let provider: HarnessProvider
    let sessionId: String
    let title: String
    let cwd: String?
    let lastUsed: String?
    let messages: [String]
}

private struct CodexThreadMetadata {
    let title: String
    let cwd: String?
    let lastUsed: String?
}

private struct CodexMetadataCatalog {
    private var values: [String: CodexThreadMetadata] = [:]

    init(dataDirectory: URL?) {
        guard let dataDirectory else { return }
        let path = dataDirectory.appendingPathComponent("state_5.sqlite").path
        var handle: OpaquePointer?
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let handle
        else { return }
        defer { sqlite3_close(handle) }

        var statement: OpaquePointer?
        let sql = "SELECT id, title, cwd, updated_at FROM threads WHERE has_user_event = 1"
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK,
              let statement
        else { return }
        defer { sqlite3_finalize(statement) }

        let formatter = ISO8601DateFormatter()
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let id = sqliteText(statement, column: 0) else { continue }
            let title = sqliteText(statement, column: 1) ?? ""
            let cwd = sqliteText(statement, column: 2)
            let seconds = sqlite3_column_int64(statement, 3)
            let lastUsed = seconds > 0
                ? formatter.string(from: Date(timeIntervalSince1970: TimeInterval(seconds)))
                : nil
            values[id] = CodexThreadMetadata(title: title, cwd: cwd, lastUsed: lastUsed)
        }
    }

    subscript(sessionId: String) -> CodexThreadMetadata? { values[sessionId] }
}

private enum TranscriptParser {
    private static let recallPromptMarker = "You are the search engine for Recall"
    private static let maximumMessageCharacters = 32_000

    static func parse(
        source: TranscriptSource,
        codexMetadata: CodexMetadataCatalog
    ) throws -> IndexedTranscript? {
        switch source.provider {
        case .codex:
            try parseCodex(source: source, metadataCatalog: codexMetadata)
        case .claude:
            try parseClaude(source: source)
        }
    }

    private static func parseCodex(
        source: TranscriptSource,
        metadataCatalog: CodexMetadataCatalog
    ) throws -> IndexedTranscript? {
        var sessionId = source.sessionIdentifier
        var cwd: String?
        var lastUsed: String?
        var messages: [String] = []

        try JSONLReader(url: source.url).forEachLine { object in
            let type = object["type"] as? String
            let payload = object["payload"] as? [String: Any]
            lastUsed = object["timestamp"] as? String ?? lastUsed
            if type == "session_meta" {
                sessionId = payload?["session_id"] as? String
                    ?? payload?["id"] as? String
                    ?? sessionId
                cwd = cwd ?? payload?["cwd"] as? String
            } else if type == "event_msg",
                      payload?["type"] as? String == "user_message",
                      let message = payload?["message"] as? String {
                append(message, to: &messages)
            }
        }

        guard !messages.isEmpty,
              !messages.contains(where: { $0.contains(recallPromptMarker) })
        else { return nil }
        let metadata = metadataCatalog[sessionId]
        return IndexedTranscript(
            provider: .codex,
            sessionId: sessionId,
            title: usefulTitle(metadata?.title, fallback: messages[0]),
            cwd: metadata?.cwd ?? cwd,
            lastUsed: metadata?.lastUsed ?? lastUsed,
            messages: messages
        )
    }

    private static func parseClaude(source: TranscriptSource) throws -> IndexedTranscript? {
        var sessionId = source.sessionIdentifier
        var cwd: String?
        var title: String?
        var lastUsed: String?
        var messages: [String] = []

        try JSONLReader(url: source.url).forEachLine { object in
            sessionId = object["sessionId"] as? String ?? sessionId
            cwd = cwd ?? object["cwd"] as? String
            lastUsed = object["timestamp"] as? String ?? lastUsed

            if object["type"] as? String == "ai-title" {
                title = object["aiTitle"] as? String ?? title
            }
            guard object["type"] as? String == "user",
                  object["isMeta"] as? Bool != true,
                  let message = object["message"] as? [String: Any],
                  message["role"] as? String == "user"
            else { return }

            if let content = message["content"] as? String {
                append(content, to: &messages)
            } else if let blocks = message["content"] as? [[String: Any]] {
                for block in blocks where block["type"] as? String == "text" {
                    if let text = block["text"] as? String { append(text, to: &messages) }
                }
            }
        }

        guard !messages.isEmpty,
              !messages.contains(where: { $0.contains(recallPromptMarker) })
        else { return nil }
        return IndexedTranscript(
            provider: .claude,
            sessionId: sessionId,
            title: usefulTitle(title, fallback: messages[0]),
            cwd: cwd,
            lastUsed: lastUsed,
            messages: messages
        )
    }

    private static func append(_ raw: String, to messages: inout [String]) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        messages.append(String(text.prefix(maximumMessageCharacters)))
    }

    private static func usefulTitle(_ title: String?, fallback: String) -> String {
        let cleaned = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !cleaned.isEmpty { return String(cleaned.prefix(160)) }
        let firstLine = fallback.split(whereSeparator: \.isNewline).first.map(String.init) ?? fallback
        return String(firstLine.prefix(120))
    }
}

private final class JSONLReader {
    private let url: URL

    init(url: URL) { self.url = url }

    func forEachLine(_ body: ([String: Any]) -> Void) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var buffer = Data()

        while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 0x0A) {
                decode(buffer[..<newline], body: body)
                buffer.removeSubrange(...newline)
            }
        }
        if !buffer.isEmpty { decode(buffer[...], body: body) }
    }

    private func decode(_ data: Data.SubSequence, body: ([String: Any]) -> Void) {
        guard let object = try? JSONSerialization.jsonObject(with: Data(data)) as? [String: Any]
        else { return }
        body(object)
    }
}

private final class SearchDatabase {
    private var handle: OpaquePointer?

    init(url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: 0o700)],
            ofItemAtPath: url.deletingLastPathComponent().path
        )
        guard sqlite3_open_v2(
            url.path,
            &handle,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
            nil
        ) == SQLITE_OK else {
            throw DatabaseError(message: "Could not open local search cache")
        }
        secureCacheFiles(at: url)
    }

    deinit { sqlite3_close(handle) }

    func prepareSchema() throws {
        try execute("PRAGMA journal_mode=WAL")
        try execute("PRAGMA busy_timeout=5000")
        try execute("PRAGMA synchronous=NORMAL")
        try execute("PRAGMA temp_store=MEMORY")
        let schemaVersion = 5
        if try integerValue(for: "PRAGMA user_version") != schemaVersion {
            try execute("DROP TABLE IF EXISTS source_state")
            try execute("DROP TABLE IF EXISTS search_messages")
            try execute("PRAGMA user_version = \(schemaVersion)")
        }
        try execute("""
            CREATE TABLE IF NOT EXISTS source_state (
                path TEXT PRIMARY KEY,
                provider TEXT NOT NULL,
                modification_time REAL NOT NULL,
                size INTEGER NOT NULL
            )
            """)
        secureCacheFiles(at: URL(fileURLWithPath: sqlite3_db_filename(handle, "main").map(String.init(cString:)) ?? ""))
        try execute("""
            CREATE VIRTUAL TABLE IF NOT EXISTS search_messages USING fts5(
                session_key UNINDEXED,
                provider UNINDEXED,
                session_id UNINDEXED,
                title,
                body,
                cwd,
                last_used UNINDEXED,
                source_path UNINDEXED,
                tokenize = 'unicode61 remove_diacritics 2',
                prefix = '2 3'
            )
            """)
    }

    func sourceStates() throws -> [String: SourceFingerprint] {
        let statement = try prepare("SELECT path, modification_time, size FROM source_state")
        defer { sqlite3_finalize(statement) }
        var result: [String: SourceFingerprint] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let path = sqliteText(statement, column: 0) else { continue }
            result[path] = SourceFingerprint(
                modificationTime: sqlite3_column_double(statement, 1),
                size: sqlite3_column_int64(statement, 2)
            )
        }
        return result
    }

    func replace(source: TranscriptSource, transcript: IndexedTranscript?) throws {
        try remove(sourcePath: source.path)
        if let transcript {
            let sql = """
                INSERT INTO search_messages
                (session_key, provider, session_id, title, body, cwd, last_used, source_path)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """
            let statement = try prepare(sql)
            defer { sqlite3_finalize(statement) }
            let key = "\(transcript.provider.rawValue):\(transcript.sessionId)"

            for message in transcript.messages {
                sqlite3_reset(statement)
                sqlite3_clear_bindings(statement)
                bind(key, to: statement, at: 1)
                bind(transcript.provider.rawValue, to: statement, at: 2)
                bind(transcript.sessionId, to: statement, at: 3)
                bind(transcript.title, to: statement, at: 4)
                bind(message, to: statement, at: 5)
                bind(transcript.cwd, to: statement, at: 6)
                bind(transcript.lastUsed, to: statement, at: 7)
                bind(source.path, to: statement, at: 8)
                try stepDone(statement)
            }
        }

        let state = try prepare("""
            INSERT INTO source_state (path, provider, modification_time, size)
            VALUES (?, ?, ?, ?)
            """)
        defer { sqlite3_finalize(state) }
        bind(source.path, to: state, at: 1)
        bind(source.provider.rawValue, to: state, at: 2)
        sqlite3_bind_double(state, 3, source.modificationTime)
        sqlite3_bind_int64(state, 4, source.size)
        try stepDone(state)
    }

    func remove(sourcePath: String) throws {
        let messages = try prepare("DELETE FROM search_messages WHERE source_path = ?")
        bind(sourcePath, to: messages, at: 1)
        try stepDone(messages)
        sqlite3_finalize(messages)

        let state = try prepare("DELETE FROM source_state WHERE path = ?")
        bind(sourcePath, to: state, at: 1)
        try stepDone(state)
        sqlite3_finalize(state)
    }

    func search(query: String, limit: Int) throws -> [LocalSearchResult] {
        let matchQuery = Self.matchQuery(for: query)
        guard !matchQuery.isEmpty else { return [] }
        let sql = """
            SELECT session_key, provider, session_id, title, cwd, last_used,
                   snippet(search_messages, 4, '', '', ' ... ', 32),
                   source_path,
                   bm25(search_messages, 0.0, 0.0, 0.0, 8.0, 3.0, 1.5, 0.0, 0.0)
            FROM search_messages
            WHERE search_messages MATCH ?
            ORDER BY 9
            LIMIT ?
            """
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        bind(matchQuery, to: statement, at: 1)
        sqlite3_bind_int(statement, 2, Int32(max(limit * 12, 60)))

        var seen: Set<String> = []
        var results: [LocalSearchResult] = []
        while sqlite3_step(statement) == SQLITE_ROW, results.count < limit {
            guard let key = sqliteText(statement, column: 0), seen.insert(key).inserted,
                  let providerText = sqliteText(statement, column: 1),
                  let provider = HarnessProvider(rawValue: providerText),
                  let sessionId = sqliteText(statement, column: 2),
                  let title = sqliteText(statement, column: 3)
            else { continue }
            let excerpt = Self.cleanExcerpt(sqliteText(statement, column: 6) ?? "")
            let candidate = RecallCandidate(
                provider: provider,
                sessionId: sessionId,
                title: title,
                summary: excerpt,
                cwd: sqliteText(statement, column: 4),
                lastUsed: sqliteText(statement, column: 5),
                matchedExcerpt: excerpt
            )
            results.append(LocalSearchResult(
                candidate: candidate,
                rank: results.count + 1,
                bm25Score: sqlite3_column_double(statement, 8),
                sourcePath: sqliteText(statement, column: 7) ?? ""
            ))
        }
        return results
    }

    func canonicalCandidates(for selections: [RecallCandidate]) throws -> [RecallCandidate] {
        let statement = try prepare("""
            SELECT title, cwd, last_used, body
            FROM search_messages
            WHERE session_key = ?
            LIMIT 1
            """)
        defer { sqlite3_finalize(statement) }

        var seen: Set<String> = []
        var results: [RecallCandidate] = []
        for selection in selections where seen.insert(selection.id).inserted {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
            bind(selection.id, to: statement, at: 1)
            guard sqlite3_step(statement) == SQLITE_ROW,
                  let title = sqliteText(statement, column: 0)
            else { continue }

            let indexedExcerpt = Self.cleanExcerpt(sqliteText(statement, column: 3) ?? "")
            let summary = selection.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            let matchedExcerpt = selection.matchedExcerpt?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            results.append(RecallCandidate(
                provider: selection.provider,
                sessionId: selection.sessionId,
                title: title,
                summary: summary.isEmpty ? indexedExcerpt : summary,
                cwd: sqliteText(statement, column: 1),
                lastUsed: sqliteText(statement, column: 2),
                matchedExcerpt: matchedExcerpt?.isEmpty == false ? matchedExcerpt : indexedExcerpt
            ))
        }
        return results
    }

    func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else {
            throw currentError()
        }
    }

    private func integerValue(for sql: String) throws -> Int {
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw currentError() }
        return Int(sqlite3_column_int64(statement, 0))
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK,
              let statement
        else { throw currentError() }
        return statement
    }

    private func stepDone(_ statement: OpaquePointer) throws {
        guard sqlite3_step(statement) == SQLITE_DONE else { throw currentError() }
    }

    private func currentError() -> DatabaseError {
        DatabaseError(message: handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "SQLite error")
    }

    private func secureCacheFiles(at url: URL) {
        for path in [url.path, url.path + "-wal", url.path + "-shm"]
        where FileManager.default.fileExists(atPath: path) {
            try? FileManager.default.setAttributes(
                [.posixPermissions: NSNumber(value: 0o600)],
                ofItemAtPath: path
            )
        }
    }

    private static func matchQuery(for query: String) -> String {
        let stopWords: Set<String> = [
            "a", "an", "and", "about", "convo", "conversation", "find", "for", "had", "i",
            "in", "it", "of", "old", "on", "that", "the", "thread", "to", "was", "with",
        ]
        let tokens = query.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 && !stopWords.contains($0) }
        let fallback = query.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        let selected = tokens.isEmpty ? fallback : tokens
        return Array(Set(selected)).sorted().map { token in
            let escaped = token.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\"*"
        }.joined(separator: " OR ")
    }

    private static func cleanExcerpt(_ excerpt: String) -> String {
        let compact = excerpt.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(compact.prefix(600))
    }
}

private struct DatabaseError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private func bind(_ value: String?, to statement: OpaquePointer, at index: Int32) {
    guard let value else {
        sqlite3_bind_null(statement, index)
        return
    }
    sqlite3_bind_text(statement, index, value, -1, sqliteTransient)
}

private func sqliteText(_ statement: OpaquePointer, column: Int32) -> String? {
    guard let text = sqlite3_column_text(statement, column) else { return nil }
    return String(cString: text)
}
