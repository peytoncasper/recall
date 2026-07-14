import Darwin
import Foundation

public enum HarnessProvider: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case codex
    case claude

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .codex: "Codex"
        case .claude: "Claude Code"
        }
    }
}

public enum RecallRuntime {
    public static var isSandboxedDistribution: Bool {
        Bundle.main.object(forInfoDictionaryKey: "RecallSandboxedDistribution") as? Bool ?? false
    }

    public static var hasDefaultHistoryAccess: Bool {
        Bundle.main.object(forInfoDictionaryKey: "RecallDefaultHistoryAccess") as? Bool ?? false
    }

    public static var userHomeDirectory: URL {
        if isSandboxedDistribution,
           let record = getpwuid(getuid()),
           let home = record.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: home), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }
}

public enum TerminalPreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case terminal
    case iTerm
    case ghostty
    case warp
    case kitty

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .automatic: "Default terminal"
        case .terminal: "Terminal"
        case .iTerm: "iTerm2"
        case .ghostty: "Ghostty"
        case .warp: "Warp"
        case .kitty: "Kitty"
        }
    }
}

public enum SearchMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case fast
    case deep

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .fast: "Fast"
        case .deep: "Deep"
        }
    }
}

public enum CodexSearchModel: String, Codable, CaseIterable, Identifiable, Sendable {
    case configuredDefault = "default"
    case spark = "gpt-5.3-codex-spark"
    case mini = "gpt-5.4-mini"
    case gpt54 = "gpt-5.4"
    case gpt55 = "gpt-5.5"
    case luna = "gpt-5.6-luna"
    case terra = "gpt-5.6-terra"
    case sol = "gpt-5.6-sol"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .configuredDefault: "Configured default"
        case .spark: "GPT-5.3 Codex Spark"
        case .mini: "GPT-5.4 Mini"
        case .gpt54: "GPT-5.4"
        case .gpt55: "GPT-5.5"
        case .luna: "GPT-5.6 Luna"
        case .terra: "GPT-5.6 Terra"
        case .sol: "GPT-5.6 Sol"
        }
    }

    public var modelArgument: String? {
        self == .configuredDefault ? nil : rawValue
    }
}

public struct RecallCandidate: Codable, Hashable, Identifiable, Sendable {
    public let provider: HarnessProvider
    public let sessionId: String
    public let title: String
    public let summary: String
    public let cwd: String?
    public let lastUsed: String?
    public let matchedExcerpt: String?

    public var id: String { "\(provider.rawValue):\(sessionId)" }

    public init(
        provider: HarnessProvider,
        sessionId: String,
        title: String,
        summary: String,
        cwd: String? = nil,
        lastUsed: String? = nil,
        matchedExcerpt: String? = nil
    ) {
        self.provider = provider
        self.sessionId = sessionId
        self.title = title
        self.summary = summary
        self.cwd = cwd
        self.lastUsed = lastUsed
        self.matchedExcerpt = matchedExcerpt
    }

    public func replacingWorkingDirectory(_ cwd: String?) -> RecallCandidate {
        RecallCandidate(
            provider: provider,
            sessionId: sessionId,
            title: title,
            summary: summary,
            cwd: cwd,
            lastUsed: lastUsed,
            matchedExcerpt: matchedExcerpt
        )
    }
}

public struct SearchResultEnvelope: Codable, Sendable {
    public let candidates: [RecallCandidate]
}

public struct SearchActivity: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case starting
        case waiting
        case searching
        case inspecting
        case ranking
        case candidate
        case message
    }

    public let id = UUID()
    public let kind: Kind
    public let message: String

    public init(kind: Kind, message: String) {
        self.kind = kind
        self.message = message
    }
}

public enum RecallError: LocalizedError, Sendable {
    case noHarnessAvailable
    case localSearchFailed(String)
    case launchFailed(String)
    case harnessFailed(provider: HarnessProvider, status: Int32, detail: String)
    case invalidResponse
    case cancelled
    case resumeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noHarnessAvailable:
            "Neither Codex nor Claude Code was found in a standard location."
        case .localSearchFailed(let detail):
            "Local thread search failed: \(detail)"
        case .launchFailed(let detail):
            "Could not launch the search harness: \(detail)"
        case .harnessFailed(let provider, let status, let detail):
            "\(provider.displayName) exited with status \(status). \(detail)"
        case .invalidResponse:
            "The search completed without a valid Recall result."
        case .cancelled:
            "Search cancelled."
        case .resumeFailed(let detail):
            "Could not resume the thread: \(detail)"
        }
    }
}
