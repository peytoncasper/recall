import Foundation

struct ParsedHarnessLine {
    var text: [String] = []
    var activities: [SearchActivity] = []
    var isTerminal = false
}

final class HarnessOutputParser {
    private let provider: HarnessProvider
    private(set) var collectedText = ""
    private(set) var diagnostic: String?

    init(provider: HarnessProvider) {
        self.provider = provider
    }

    func consume(line: String) -> ParsedHarnessLine {
        guard let data = line.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return ParsedHarnessLine()
        }

        let parsed = provider == .codex ? parseCodex(object) : parseClaude(object)
        for text in parsed.text {
            collectedText += "\n" + text
        }
        return parsed
    }

    func result(maximumCandidates: Int) -> [RecallCandidate]? {
        guard let payload = taggedPayload(in: collectedText) ?? fallbackPayload(in: collectedText),
              let data = payload.data(using: .utf8),
              let envelope = try? JSONDecoder().decode(SearchResultEnvelope.self, from: data)
        else {
            return nil
        }

        let valid = envelope.candidates.filter {
            !$0.sessionId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return Array(valid.prefix(min(maximumCandidates, 2)))
    }

    private func parseCodex(_ object: [String: Any]) -> ParsedHarnessLine {
        let type = object["type"] as? String
        if type == "error" {
            diagnostic = object["message"] as? String ?? "Codex reported an error."
        }
        guard let item = object["item"] as? [String: Any] else {
            if type == "thread.started" {
                return ParsedHarnessLine(activities: [SearchActivity(kind: .starting, message: "Connected to Codex")])
            }
            if type == "turn.completed" {
                return ParsedHarnessLine(
                    activities: [SearchActivity(kind: .ranking, message: "Ranking likely threads")],
                    isTerminal: true
                )
            }
            return ParsedHarnessLine()
        }

        let itemType = item["type"] as? String
        if itemType == "agent_message", let text = item["text"] as? String {
            return ParsedHarnessLine(text: [text], activities: textActivities(in: text))
        }
        if itemType == "command_execution", type == "item.started" {
            let command = item["command"] as? String ?? ""
            return ParsedHarnessLine(activities: [toolActivity(command)])
        }
        return ParsedHarnessLine()
    }

    private func parseClaude(_ object: [String: Any]) -> ParsedHarnessLine {
        let type = object["type"] as? String
        if type == "system", object["subtype"] as? String == "api_retry" {
            diagnostic = object["error"] as? String ?? "Claude Code API request failed."
        }
        if type == "system", object["subtype"] as? String == "init" {
            return ParsedHarnessLine(activities: [SearchActivity(kind: .starting, message: "Connected to Claude Code")])
        }
        if type == "result", let result = object["result"] as? String {
            if object["is_error"] as? Bool == true { diagnostic = result }
            return ParsedHarnessLine(
                text: [result],
                activities: textActivities(in: result),
                isTerminal: true
            )
        }
        guard type == "assistant",
              let message = object["message"] as? [String: Any],
              let content = message["content"] as? [[String: Any]]
        else {
            return ParsedHarnessLine()
        }

        var parsed = ParsedHarnessLine()
        for block in content {
            switch block["type"] as? String {
            case "text":
                if let text = block["text"] as? String {
                    parsed.text.append(text)
                    parsed.activities.append(contentsOf: textActivities(in: text))
                }
            case "tool_use":
                let name = block["name"] as? String ?? ""
                let input = block["input"] as? [String: Any]
                let command = input?["command"] as? String ?? name
                parsed.activities.append(toolActivity(command))
            default:
                break
            }
        }
        if object["error"] != nil, let message = parsed.text.last {
            diagnostic = message
        }
        return parsed
    }

    private func toolActivity(_ command: String) -> SearchActivity {
        let lower = command.lowercased()
        if lower.contains(".codex/state") || lower.contains(".codex/history") {
            return SearchActivity(kind: .searching, message: "Searching Codex metadata")
        }
        if lower.contains(".claude/projects") {
            return SearchActivity(kind: .searching, message: "Searching Claude histories")
        }
        if lower.contains(".codex/sessions") {
            return SearchActivity(kind: .searching, message: "Searching Codex transcripts")
        }
        if lower.contains("sqlite3") || lower.contains("rg ") || lower.contains("grep ") || lower.contains("find ") {
            return SearchActivity(kind: .searching, message: "Searching thread histories")
        }
        return SearchActivity(kind: .inspecting, message: "Inspecting candidate transcripts")
    }

    private func textActivities(in text: String) -> [SearchActivity] {
        let statuses = captures(tag: "recall-status", in: text).map {
            SearchActivity(kind: .message, message: $0.trimmingCharacters(in: .whitespacesAndNewlines))
        }.filter { !$0.message.isEmpty }

        let candidates = captures(tag: "recall-candidate", in: text).compactMap { payload -> SearchActivity? in
            guard let data = payload.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: String],
                  let title = object["title"],
                  !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                return nil
            }
            return SearchActivity(kind: .candidate, message: "Found likely match: \(title)")
        }
        return statuses + candidates
    }

    private func taggedPayload(in text: String) -> String? {
        captures(tag: "recall-results", in: text).last
    }

    private func fallbackPayload(in text: String) -> String? {
        guard let candidatesRange = text.range(of: "\"candidates\"") else { return nil }
        var start = candidatesRange.lowerBound
        while start > text.startIndex {
            start = text.index(before: start)
            if text[start] == "{" { break }
        }
        guard text[start] == "{" else { return nil }

        var depth = 0
        var inString = false
        var escaped = false
        for index in text.indices[start...] {
            let character = text[index]
            if inString {
                if escaped { escaped = false }
                else if character == "\\" { escaped = true }
                else if character == "\"" { inString = false }
            } else if character == "\"" {
                inString = true
            } else if character == "{" {
                depth += 1
            } else if character == "}" {
                depth -= 1
                if depth == 0 { return String(text[start...index]) }
            }
        }
        return nil
    }

    private func captures(tag: String, in text: String) -> [String] {
        let escaped = NSRegularExpression.escapedPattern(for: tag)
        guard let regex = try? NSRegularExpression(pattern: "<\(escaped)>([\\s\\S]*?)</\(escaped)>") else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard let capture = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[capture])
        }
    }
}
