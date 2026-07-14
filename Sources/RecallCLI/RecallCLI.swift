import Darwin
import Foundation
import RecallCore

@main
struct RecallCLI {
    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard !arguments.isEmpty else {
            printUsage()
            return
        }

        switch arguments[0] {
        case "doctor":
            doctor()
        case "config":
            configure(Array(arguments.dropFirst()))
        case "help", "--help", "-h":
            printUsage()
        default:
            let queryParts = arguments[0] == "search" ? Array(arguments.dropFirst()) : arguments
            guard !queryParts.isEmpty else {
                fputs("recall: a search query is required\n", stderr)
                exit(2)
            }
            await search(query: queryParts.joined(separator: " "))
        }
    }

    private static func search(query: String) async {
        let configuration = ConfigurationStore.load()
        let service = HarnessSearchService()
        let signalSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        signal(SIGINT, SIG_IGN)
        signalSource.setEventHandler { service.cancel() }
        signalSource.resume()

        do {
            let candidates = try await service.search(query: query, configuration: configuration) { activity in
                let line = "\u{001B}[2K\r  \(activity.message)"
                FileHandle.standardError.write(Data(line.utf8))
            }
            signalSource.cancel()
            FileHandle.standardError.write(Data("\u{001B}[2K\r".utf8))

            guard !candidates.isEmpty else {
                print("No strong match found.")
                return
            }

            printCandidates(candidates)
            guard let selected = selectCandidate(candidates) else { return }
            try resume(selected, configuration: configuration)
        } catch RecallError.cancelled {
            signalSource.cancel()
            FileHandle.standardError.write(Data("\nSearch cancelled.\n".utf8))
            exit(130)
        } catch {
            signalSource.cancel()
            FileHandle.standardError.write(Data("\nrecall: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    private static func printCandidates(_ candidates: [RecallCandidate]) {
        print("Best matches:\n")
        for (index, candidate) in candidates.enumerated() {
            print("  \(index + 1). \(candidate.title)  [\(candidate.provider.displayName)]")
            print("     \(candidate.summary)")
            if let cwd = candidate.cwd, !cwd.isEmpty { print("     \(cwd)") }
            if let lastUsed = candidate.lastUsed, !lastUsed.isEmpty {
                let displayDate = ConversationDateFormatter.relativeDescription(for: lastUsed) ?? lastUsed
                print("     Last used \(displayDate)")
            }
            if let excerpt = candidate.matchedExcerpt, !excerpt.isEmpty { print("     \"\(excerpt)\"") }
            print("")
        }
    }

    private static func selectCandidate(_ candidates: [RecallCandidate]) -> RecallCandidate? {
        if candidates.count == 1 {
            fputs("Resume this thread? [Y/n] ", stderr)
            let answer = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            return answer == "n" || answer == "no" ? nil : candidates[0]
        }

        fputs("Resume [1-\(candidates.count), q to quit]: ", stderr)
        guard let answer = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              answer != "q",
              let selection = Int(answer),
              candidates.indices.contains(selection - 1)
        else {
            return nil
        }
        return candidates[selection - 1]
    }

    private static func resume(_ candidate: RecallCandidate, configuration: RecallConfiguration) throws -> Never {
        guard let executable = ExecutableLocator.path(for: candidate.provider, configuration: configuration) else {
            throw RecallError.resumeFailed("\(candidate.provider.displayName) is not installed.")
        }
        let resolvedDirectory = SessionDirectoryResolver.resolve(candidate) ?? candidate.cwd
        if let cwd = resolvedDirectory, !cwd.isEmpty,
           FileManager.default.fileExists(atPath: NSString(string: cwd).expandingTildeInPath) {
            chdir(NSString(string: cwd).expandingTildeInPath)
        }

        let harnessArguments: [String]
        switch candidate.provider {
        case .codex:
            if let cwd = resolvedDirectory, !cwd.isEmpty {
                harnessArguments = [executable, "resume", "--cd", NSString(string: cwd).expandingTildeInPath, candidate.sessionId]
            } else {
                harnessArguments = [executable, "resume", candidate.sessionId]
            }
        case .claude:
            harnessArguments = [executable, "--resume", candidate.sessionId]
        }

        var cArguments: [UnsafeMutablePointer<CChar>?] = harnessArguments.map { strdup($0) }
        cArguments.append(nil)
        defer { cArguments.dropLast().forEach { free($0) } }
        execv(executable, &cArguments)
        throw RecallError.resumeFailed(String(cString: strerror(errno)))
    }

    private static func doctor() {
        let configuration = ConfigurationStore.load()
        for provider in HarnessProvider.allCases {
            if let path = ExecutableLocator.path(for: provider, configuration: configuration) {
                print("OK \(provider.displayName): \(path)")
            } else {
                print("-- \(provider.displayName): not found")
            }
        }
        print("Configuration: \(ConfigurationStore.url.path)")
    }

    private static func configure(_ arguments: [String]) {
        guard !arguments.isEmpty else {
            showConfiguration(ConfigurationStore.load())
            return
        }

        var configuration = ConfigurationStore.load()
        guard arguments.count == 2 else {
            fputs("recall: use 'config <harness|mode|model|terminal> <value>'\n", stderr)
            exit(2)
        }
        let value = arguments[1]
        switch arguments[0] {
        case "harness":
            guard let provider = HarnessProvider(rawValue: value) else {
                fputs("recall: harness must be codex or claude\n", stderr)
                exit(2)
            }
            configuration.preferredHarness = provider
        case "mode":
            guard let mode = SearchMode(rawValue: value) else {
                fputs("recall: mode must be fast or deep\n", stderr)
                exit(2)
            }
            configuration.searchMode = mode
        case "model":
            guard let model = CodexSearchModel(rawValue: value) else {
                fputs("recall: unknown Codex search model\n", stderr)
                exit(2)
            }
            configuration.codexSearchModel = model
        case "terminal":
            let normalized = value == "auto" ? "automatic" : value
            guard let terminal = TerminalPreference(rawValue: normalized) else {
                fputs("recall: unknown terminal preference\n", stderr)
                exit(2)
            }
            configuration.terminal = terminal
        default:
            fputs("recall: use 'config <harness|mode|model|terminal> <value>'\n", stderr)
            exit(2)
        }

        do {
            try ConfigurationStore.save(configuration)
            showConfiguration(configuration)
        } catch {
            fputs("recall: could not save configuration: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    private static func showConfiguration(_ configuration: RecallConfiguration) {
        print("Preferred harness: \(configuration.preferredHarness.displayName)")
        print("Search mode: \(configuration.searchMode.displayName)")
        print("Codex search model: \(configuration.codexSearchModel.displayName)")
        print("Terminal: \(configuration.terminal.displayName)")
        print("Maximum candidates: \(configuration.maximumCandidates)")
        print("File: \(ConfigurationStore.url.path)")
    }

    private static func printUsage() {
        print("""
        Recall finds and resumes previous Codex and Claude Code threads.

        Usage:
          recall <query>
          recall search <query>
          recall doctor
          recall config
          recall config harness <codex|claude>
          recall config mode <fast|deep>
          recall config model <default|gpt-5.3-codex-spark|gpt-5.4-mini|gpt-5.4|gpt-5.5|gpt-5.6-luna|gpt-5.6-terra|gpt-5.6-sol>
          recall config terminal <auto|terminal|iTerm|ghostty|warp|kitty>
        """)
    }
}
