import Foundation

public enum SessionDirectoryResolver {
    public static func resolve(_ candidate: RecallCandidate) -> String? {
        let transcript: URL?
        switch candidate.provider {
        case .codex:
            transcript = codexTranscript(sessionId: candidate.sessionId)
        case .claude:
            transcript = claudeTranscript(sessionId: candidate.sessionId)
        }
        return resolve(candidate, transcript: transcript)
    }

    static func resolve(_ candidate: RecallCandidate, transcript: URL?) -> String? {
        var scores: [String: Int] = [:]
        add(candidate.cwd, weight: 2, to: &scores)

        switch (candidate.provider, transcript) {
        case (.codex, .some(let transcript)):
            collectCodexDirectories(from: transcript, into: &scores)
        case (.claude, .some(let transcript)):
            collectClaudeDirectories(from: transcript, into: &scores)
        default:
            break
        }

        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        return scores
            .filter { isUsableDirectory($0.key) }
            .max { left, right in
                let leftScore = rankedScore(path: left.key, occurrences: left.value, home: home)
                let rightScore = rankedScore(path: right.key, occurrences: right.value, home: home)
                if leftScore == rightScore {
                    return left.key.split(separator: "/").count < right.key.split(separator: "/").count
                }
                return leftScore < rightScore
            }?
            .key
    }

    private static func codexTranscript(sessionId: String) -> URL? {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions")
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        for case let url as URL in enumerator
        where url.pathExtension == "jsonl" && url.lastPathComponent.contains(sessionId) {
            return url
        }
        return nil
    }

    private static func claudeTranscript(sessionId: String) -> URL? {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
        guard let projects = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        for project in projects {
            let transcript = project.appendingPathComponent("\(sessionId).jsonl")
            if FileManager.default.fileExists(atPath: transcript.path) { return transcript }
        }
        return nil
    }

    private static func collectCodexDirectories(from transcript: URL, into scores: inout [String: Int]) {
        enumerateJSONLines(in: transcript) { object in
            guard let payload = object["payload"] as? [String: Any] else { return }
            add(payload["cwd"] as? String, weight: 3, to: &scores)
            guard let input = payload["input"] as? String else { return }
            for directory in workdirs(in: input) {
                add(directory, weight: 1, to: &scores)
            }
        }
    }

    private static func collectClaudeDirectories(from transcript: URL, into scores: inout [String: Int]) {
        enumerateJSONLines(in: transcript) { object in
            add(object["cwd"] as? String, weight: 1, to: &scores)
        }
    }

    private static func enumerateJSONLines(in url: URL, body: ([String: Any]) -> Void) {
        guard let contents = try? String(contentsOf: url, encoding: .utf8) else { return }
        for lineSlice in contents.split(whereSeparator: \.isNewline) {
            let line = String(lineSlice)
            guard let data = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }
            body(object)
        }
    }

    static func workdirs(in input: String) -> [String] {
        let pattern = #"workdir\s*:\s*\\?\"([^\"\\]+)\\?\""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(input.startIndex..., in: input)
        return regex.matches(in: input, range: range).compactMap { match in
            guard let capture = Range(match.range(at: 1), in: input) else { return nil }
            return String(input[capture])
        }
    }

    private static func add(_ path: String?, weight: Int, to scores: inout [String: Int]) {
        guard let path, !path.isEmpty else { return }
        let normalized = URL(fileURLWithPath: NSString(string: path).expandingTildeInPath)
            .standardizedFileURL.path
        scores[normalized, default: 0] += weight
    }

    private static func isUsableDirectory(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return false
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return !path.hasPrefix("\(home)/.codex") && !path.hasPrefix("\(home)/.claude")
    }

    private static func rankedScore(path: String, occurrences: Int, home: String) -> Int {
        var score = occurrences
        if hasProjectMarker(path) { score += 100 }
        if path == home { score -= 25 }
        return score
    }

    private static func hasProjectMarker(_ path: String) -> Bool {
        let markers = [".git", "Package.swift", "package.json", "Cargo.toml", "go.mod", "pyproject.toml"]
        return markers.contains { FileManager.default.fileExists(atPath: URL(fileURLWithPath: path).appendingPathComponent($0).path) }
    }
}
