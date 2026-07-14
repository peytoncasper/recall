import Foundation

public struct RecallConfiguration: Codable, Equatable, Sendable {
    public var preferredHarness: HarnessProvider
    public var terminal: TerminalPreference
    public var codexPath: String?
    public var claudePath: String?
    public var maximumCandidates: Int
    public var searchMode: SearchMode
    public var codexSearchModel: CodexSearchModel

    public init(
        preferredHarness: HarnessProvider = .codex,
        terminal: TerminalPreference = .automatic,
        codexPath: String? = nil,
        claudePath: String? = nil,
        maximumCandidates: Int = 2,
        searchMode: SearchMode = .fast,
        codexSearchModel: CodexSearchModel = .configuredDefault
    ) {
        self.preferredHarness = preferredHarness
        self.terminal = terminal
        self.codexPath = codexPath
        self.claudePath = claudePath
        self.maximumCandidates = min(max(maximumCandidates, 1), 2)
        self.searchMode = searchMode
        self.codexSearchModel = codexSearchModel
    }

    private enum CodingKeys: String, CodingKey {
        case preferredHarness
        case terminal
        case codexPath
        case claudePath
        case maximumCandidates
        case searchMode
        case codexSearchModel
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        preferredHarness = try values.decodeIfPresent(HarnessProvider.self, forKey: .preferredHarness) ?? .codex
        terminal = try values.decodeIfPresent(TerminalPreference.self, forKey: .terminal) ?? .automatic
        codexPath = try values.decodeIfPresent(String.self, forKey: .codexPath)
        claudePath = try values.decodeIfPresent(String.self, forKey: .claudePath)
        let requestedMaximum = try values.decodeIfPresent(Int.self, forKey: .maximumCandidates) ?? 2
        maximumCandidates = min(max(requestedMaximum, 1), 2)
        searchMode = try values.decodeIfPresent(SearchMode.self, forKey: .searchMode) ?? .fast
        codexSearchModel = try values.decodeIfPresent(CodexSearchModel.self, forKey: .codexSearchModel) ?? .configuredDefault
    }
}

public enum ConfigurationStore {
    public static var url: URL {
        if RecallRuntime.isSandboxedDistribution,
           let applicationSupport = FileManager.default.urls(
               for: .applicationSupportDirectory,
               in: .userDomainMask
           ).first {
            return applicationSupport.appendingPathComponent("Recall/config.json")
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/recall/config.json")
    }

    public static func load() -> RecallConfiguration {
        guard let data = try? Data(contentsOf: url),
              let configuration = try? JSONDecoder().decode(RecallConfiguration.self, from: data)
        else {
            return RecallConfiguration()
        }
        return configuration
    }

    public static func save(_ configuration: RecallConfiguration) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder.pretty.encode(configuration)
        try data.write(to: url, options: [.atomic])
    }
}

extension JSONEncoder {
    fileprivate static var pretty: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}

public enum ExecutableLocator {
    public static func path(for provider: HarnessProvider, configuration: RecallConfiguration) -> String? {
        let configured = provider == .codex ? configuration.codexPath : configuration.claudePath
        if let configured, isExecutable(configured) { return expandHome(configured) }

        let name = provider == .codex ? "codex" : "claude"
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/\(name)",
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)",
        ]
        return candidates.first(where: isExecutable)
    }

    public static func availableProvider(preferred: HarnessProvider, configuration: RecallConfiguration) -> HarnessProvider? {
        availableProvider(
            preferred: preferred,
            configuration: configuration,
            pathResolver: path
        )
    }

    static func availableProvider(
        preferred: HarnessProvider,
        configuration: RecallConfiguration,
        pathResolver: (HarnessProvider, RecallConfiguration) -> String?
    ) -> HarnessProvider? {
        if pathResolver(preferred, configuration) != nil { return preferred }
        let fallback: HarnessProvider = preferred == .codex ? .claude : .codex
        return pathResolver(fallback, configuration) == nil ? nil : fallback
    }

    private static func isExecutable(_ path: String) -> Bool {
        FileManager.default.isExecutableFile(atPath: expandHome(path))
    }

    private static func expandHome(_ path: String) -> String {
        NSString(string: path).expandingTildeInPath
    }
}
