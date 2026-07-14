import Darwin
import Foundation

public final class HarnessSearchService: @unchecked Sendable {
    private let lock = NSLock()
    private let localIndex: LocalSearchIndex
    private let usesExternalReranking: Bool
    private var runningProcess: Process?
    private var cancellationRequested = false

    public init(
        localIndex: LocalSearchIndex = .shared,
        usesExternalReranking: Bool = !RecallRuntime.isSandboxedDistribution
    ) {
        self.localIndex = localIndex
        self.usesExternalReranking = usesExternalReranking
    }

    public func search(
        query: String,
        configuration: RecallConfiguration = ConfigurationStore.load(),
        onActivity: @escaping @Sendable (SearchActivity) -> Void
    ) async throws -> [RecallCandidate] {
        resetCancellation()
        onActivity(SearchActivity(kind: .starting, message: "Preparing local search"))
        localIndex.refreshInBackground()

        return try await withTaskCancellationHandler {
            let localResults = try await Task.detached(priority: .userInitiated) {
                try self.localIndex.retrieve(
                    query: query,
                    limit: configuration.searchMode == .fast ? 12 : 20,
                    onActivity: onActivity,
                    isCancelled: { self.wasCancellationRequested() }
                )
            }.value
            let candidates = localResults.map(\.candidate)
            if !usesExternalReranking {
                guard !candidates.isEmpty else { return [] }
                onActivity(SearchActivity(
                    kind: .candidate,
                    message: "Found \(candidates.count) local \(candidates.count == 1 ? "candidate" : "candidates")"
                ))
                onActivity(SearchActivity(kind: .ranking, message: "Choosing the closest local matches"))
                return resolvedCandidates(
                    Array(candidates.prefix(configuration.maximumCandidates))
                )
            }

            if candidates.isEmpty {
                onActivity(SearchActivity(kind: .searching, message: "No strong lexical lead; expanding the search"))
            } else {
                onActivity(SearchActivity(
                    kind: .candidate,
                    message: "Found \(candidates.count) local \(candidates.count == 1 ? "lead" : "leads")"
                ))
            }

            guard let provider = ExecutableLocator.availableProvider(
                preferred: configuration.preferredHarness,
                configuration: configuration
            ), let executable = ExecutableLocator.path(
                for: provider,
                configuration: configuration
            ) else {
                throw RecallError.noHarnessAvailable
            }
            return try await run(
                executable: executable,
                provider: provider,
                query: query,
                localResults: localResults,
                configuration: configuration,
                onActivity: onActivity
            )
        } onCancel: {
            self.cancel()
        }
    }

    public func cancel() {
        lock.lock()
        cancellationRequested = true
        let process = runningProcess
        lock.unlock()
        guard let process, process.isRunning else { return }
        ProcessTree.terminate(root: process.processIdentifier)
    }

    private func run(
        executable: String,
        provider: HarnessProvider,
        query: String,
        localResults: [LocalSearchResult],
        configuration: RecallConfiguration,
        onActivity: @escaping @Sendable (SearchActivity) -> Void
    ) async throws -> [RecallCandidate] {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments(
            provider: provider,
            prompt: SearchPrompt.make(
                query: query,
                localResults: localResults,
                historyDirectories: localIndex.historyDirectories,
                maximumCandidates: configuration.maximumCandidates
            ),
            configuration: configuration
        )
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.standardOutput = stdout
        process.standardError = stderr
        process.standardInput = FileHandle.nullDevice

        let outputLines = NDJSONLineStream(handle: stdout.fileHandleForReading)
        let errorOutput = ByteCollector(handle: stderr.fileHandleForReading)
        process.terminationHandler = { [outputLines] _ in
            outputLines.drainAndFinish()
        }

        setRunningProcess(process)
        defer {
            clearRunningProcess(process)
        }

        do {
            onActivity(SearchActivity(kind: .starting, message: "Launching \(provider.displayName)"))
            try process.run()
        } catch {
            throw RecallError.launchFailed(error.localizedDescription)
        }

        onActivity(SearchActivity(kind: .waiting, message: "Asking \(provider.displayName) to choose"))
        let parser = HarnessOutputParser(provider: provider)

        do {
            for await line in outputLines.lines {
                try Task.checkCancellation()
                let parsed = parser.consume(line: line)
                parsed.activities.forEach(onActivity)
                if parsed.isTerminal { break }
            }
        } catch is CancellationError {
            cancel()
            throw RecallError.cancelled
        }

        process.waitUntilExit()
        let errors = errorOutput.text
        if wasCancellationRequested() { throw RecallError.cancelled }
        try Task.checkCancellation()

        guard process.terminationStatus == 0 else {
            let stderrDetail = errors.trimmingCharacters(in: .whitespacesAndNewlines)
            throw RecallError.harnessFailed(
                provider: provider,
                status: process.terminationStatus,
                detail: stderrDetail.isEmpty ? (parser.diagnostic ?? "No diagnostic was provided.") : stderrDetail
            )
        }
        guard let result = parser.result(maximumCandidates: configuration.maximumCandidates) else {
            throw RecallError.invalidResponse
        }
        let canonical = try localIndex.canonicalCandidates(for: result)
        return resolvedCandidates(Array(canonical.prefix(configuration.maximumCandidates)))
    }

    func arguments(
        provider: HarnessProvider,
        prompt: String,
        configuration: RecallConfiguration
    ) -> [String] {
        switch provider {
        case .codex:
            var arguments = [
                "exec", "--json", "--color", "never", "--ephemeral",
                "--sandbox", "read-only",
                "--skip-git-repo-check",
                "--cd", FileManager.default.homeDirectoryForCurrentUser.path,
            ]
            if configuration.searchMode == .fast {
                arguments += ["--config", "model_reasoning_effort=\"low\""]
            }
            if let model = configuration.codexSearchModel.modelArgument {
                arguments += ["--model", model]
            }
            arguments.append(prompt)
            return arguments
        case .claude:
            return [
                "-p", prompt,
                "--output-format", "stream-json",
                "--verbose",
                "--include-partial-messages",
                "--no-session-persistence",
                "--effort", "low",
                "--tools", "Read,Grep,Glob",
                "--allowedTools", "Read,Grep,Glob",
            ]
        }
    }

    func validatedSelections(
        _ selections: [RecallCandidate],
        from candidates: [RecallCandidate]
    ) -> [RecallCandidate] {
        let allowed = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, $0) })
        var seen: Set<String> = []
        return selections.compactMap { selection in
            guard seen.insert(selection.id).inserted else { return nil }
            return allowed[selection.id]
        }
    }

    private func resolvedCandidates(_ candidates: [RecallCandidate]) -> [RecallCandidate] {
        if RecallRuntime.isSandboxedDistribution { return candidates }
        return candidates.map { candidate in
            candidate.replacingWorkingDirectory(
                SessionDirectoryResolver.resolve(candidate) ?? candidate.cwd
            )
        }
    }

    private func setRunningProcess(_ process: Process) {
        lock.lock()
        runningProcess = process
        lock.unlock()
    }

    private func clearRunningProcess(_ process: Process) {
        lock.lock()
        if runningProcess === process { runningProcess = nil }
        lock.unlock()
    }

    private func resetCancellation() {
        lock.lock()
        cancellationRequested = false
        lock.unlock()
    }

    private func wasCancellationRequested() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancellationRequested
    }
}

final class NDJSONLineStream: @unchecked Sendable {
    let lines: AsyncStream<String>
    private let state: State
    private let handle: FileHandle

    init(handle: FileHandle) {
        self.handle = handle
        var continuation: AsyncStream<String>.Continuation!
        lines = AsyncStream { continuation = $0 }
        state = State(continuation: continuation)
        handle.readabilityHandler = { [state] readable in
            let data = readable.availableData
            if data.isEmpty {
                readable.readabilityHandler = nil
                state.finish()
            } else {
                state.append(data)
            }
        }
        continuation.onTermination = { @Sendable _ in
            handle.readabilityHandler = nil
        }
    }

    func drainAndFinish() {
        handle.readabilityHandler = nil
        let remainder = handle.readDataToEndOfFile()
        if !remainder.isEmpty { state.append(remainder) }
        state.finish()
    }

    private final class State: @unchecked Sendable {
        private let lock = NSLock()
        private let continuation: AsyncStream<String>.Continuation
        private var buffer = Data()
        private var finished = false

        init(continuation: AsyncStream<String>.Continuation) {
            self.continuation = continuation
        }

        func append(_ data: Data) {
            lock.lock()
            guard !finished else {
                lock.unlock()
                return
            }
            buffer.append(data)
            var completedLines: [String] = []
            while let newline = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[..<newline]
                if let line = String(data: lineData, encoding: .utf8) {
                    completedLines.append(line.trimmingCharacters(in: .newlines))
                }
                buffer.removeSubrange(...newline)
            }
            lock.unlock()
            completedLines.forEach { continuation.yield($0) }
        }

        func finish() {
            lock.lock()
            guard !finished else {
                lock.unlock()
                return
            }
            finished = true
            let remainder = buffer
            buffer.removeAll(keepingCapacity: false)
            lock.unlock()
            if !remainder.isEmpty, let line = String(data: remainder, encoding: .utf8) {
                continuation.yield(line)
            }
            continuation.finish()
        }
    }
}

private final class ByteCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    init(handle: FileHandle) {
        handle.readabilityHandler = { [weak self] readable in
            let chunk = readable.availableData
            if chunk.isEmpty {
                readable.readabilityHandler = nil
            } else {
                self?.append(chunk)
            }
        }
    }

    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }
}

private enum ProcessTree {
    static func terminate(root: pid_t) {
        let descendants = descendants(of: root)
        for pid in descendants.reversed() { Darwin.kill(pid, SIGTERM) }
        Darwin.kill(root, SIGTERM)

        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.8) {
            for pid in descendants.reversed() where Darwin.kill(pid, 0) == 0 {
                Darwin.kill(pid, SIGKILL)
            }
            if Darwin.kill(root, 0) == 0 { Darwin.kill(root, SIGKILL) }
        }
    }

    private static func descendants(of parent: pid_t) -> [pid_t] {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = ["-P", String(parent)]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(data: data, encoding: .utf8) ?? ""
        let children = output.split(whereSeparator: \.isNewline).compactMap { pid_t($0) }
        return children.flatMap { [$0] + descendants(of: $0) }
    }
}
