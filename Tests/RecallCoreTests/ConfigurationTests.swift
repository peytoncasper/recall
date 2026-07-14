import XCTest
@testable import RecallCore

final class ConfigurationTests: XCTestCase {
    func testMaximumCandidatesIsBounded() {
        XCTAssertEqual(RecallConfiguration(maximumCandidates: 0).maximumCandidates, 1)
        XCTAssertEqual(RecallConfiguration(maximumCandidates: 10).maximumCandidates, 2)
    }

    func testConfiguredExecutableTakesPrecedence() {
        let configuration = RecallConfiguration(codexPath: "/opt/homebrew/bin/codex")
        XCTAssertEqual(ExecutableLocator.path(for: .codex, configuration: configuration), "/opt/homebrew/bin/codex")
    }

    func testFallsBackToClaudeWhenPreferredCodexIsUnavailable() {
        let provider = ExecutableLocator.availableProvider(
            preferred: .codex,
            configuration: RecallConfiguration()
        ) { provider, _ in
            provider == .claude ? "/usr/local/bin/claude" : nil
        }

        XCTAssertEqual(provider, .claude)
    }

    func testLegacyConfigurationDefaultsToFastMode() throws {
        let data = Data(#"{"preferredHarness":"claude","terminal":"ghostty","maximumCandidates":2}"#.utf8)
        let configuration = try JSONDecoder().decode(RecallConfiguration.self, from: data)

        XCTAssertEqual(configuration.preferredHarness, .claude)
        XCTAssertEqual(configuration.terminal, .ghostty)
        XCTAssertEqual(configuration.searchMode, .fast)
        XCTAssertEqual(configuration.codexSearchModel, .configuredDefault)
    }

    func testFastModeOverridesCodexReasoningForSearchOnly() {
        let configuration = RecallConfiguration(searchMode: .fast)
        let arguments = HarnessSearchService().arguments(
            provider: .codex,
            prompt: "search",
            configuration: configuration
        )

        XCTAssertTrue(arguments.contains("model_reasoning_effort=\"low\""))
        XCTAssertTrue(arguments.contains("--ephemeral"))
    }

    func testDeepModePreservesCodexReasoningDefault() {
        let configuration = RecallConfiguration(searchMode: .deep)
        let arguments = HarnessSearchService().arguments(
            provider: .codex,
            prompt: "search",
            configuration: configuration
        )

        XCTAssertFalse(arguments.contains { $0.contains("model_reasoning_effort") })
    }

    func testConfiguredCodexSearchModelIsPassedOnlyToSearch() {
        let configuration = RecallConfiguration(codexSearchModel: .spark)
        let arguments = HarnessSearchService().arguments(
            provider: .codex,
            prompt: "search",
            configuration: configuration
        )

        XCTAssertEqual(arguments[arguments.firstIndex(of: "--model")! + 1], "gpt-5.3-codex-spark")
    }

    func testClaudeSearchAllowsOnlyReadAndSearchToolsWithoutPersistence() {
        let arguments = HarnessSearchService().arguments(
            provider: .claude,
            prompt: "rank",
            configuration: RecallConfiguration()
        )

        XCTAssertFalse(arguments.contains("--bare"))
        XCTAssertTrue(arguments.contains("--no-session-persistence"))
        XCTAssertEqual(arguments[arguments.firstIndex(of: "--tools")! + 1], "Read,Grep,Glob")
        XCTAssertEqual(arguments[arguments.firstIndex(of: "--allowedTools")! + 1], "Read,Grep,Glob")
    }
}
