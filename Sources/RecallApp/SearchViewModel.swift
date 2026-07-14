import Combine
import Foundation
import RecallCore

@MainActor
final class SearchViewModel: ObservableObject {
    enum State: Equatable {
        case idle
        case searching
        case results
        case noMatch
        case failed(String)
    }

    @Published var query = ""
    @Published private(set) var state: State = .idle
    @Published private(set) var candidates: [RecallCandidate] = []
    @Published private(set) var activities: [SearchActivity] = []
    @Published private(set) var elapsedSeconds = 0
    @Published private(set) var hasHistoryAccess: Bool

    private let service: HarnessSearchService
    private let historyAccessController: HistoryAccessController
    private var historyAccessSubscription: AnyCancellable?
    private var task: Task<Void, Never>?
    private var timerTask: Task<Void, Never>?
    private var searchStartedAt: Date?

    init(
        service: HarnessSearchService = HarnessSearchService(),
        historyAccessController: HistoryAccessController
    ) {
        self.service = service
        self.historyAccessController = historyAccessController
        hasHistoryAccess = !RecallRuntime.isSandboxedDistribution
            || historyAccessController.hasAnyHistoryAccess
        historyAccessSubscription = NotificationCenter.default.publisher(
            for: .recallHistoryAccessDidChange
        ).sink { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.hasHistoryAccess = !RecallRuntime.isSandboxedDistribution
                    || self.historyAccessController.hasAnyHistoryAccess
            }
        }
    }

    var isSearching: Bool { state == .searching }

    var elapsedText: String {
        if elapsedSeconds < 60 { return "\(elapsedSeconds)s" }
        return "\(elapsedSeconds / 60)m \(elapsedSeconds % 60)s"
    }

    @discardableResult
    func search() -> Bool {
        let cleaned = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return false }
        guard hasHistoryAccess else {
            state = .failed("Choose a Codex or Claude Code history folder in Settings.")
            return false
        }
        cancel()
        candidates = []
        activities = []
        state = .searching
        startElapsedTimer()
        let configuration = ConfigurationStore.load()

        task = Task {
            do {
                let results = try await service.search(query: cleaned, configuration: configuration) { [weak self] activity in
                    Task { @MainActor in self?.record(activity) }
                }
                guard !Task.isCancelled else { return }
                stopElapsedTimer()
                candidates = results
                state = results.isEmpty ? .noMatch : .results
            } catch RecallError.cancelled {
                stopElapsedTimer()
                state = .idle
            } catch is CancellationError {
                stopElapsedTimer()
                state = .idle
            } catch {
                stopElapsedTimer()
                state = .failed(error.localizedDescription)
            }
        }
        return true
    }

    func cancel() {
        service.cancel()
        task?.cancel()
        task = nil
        stopElapsedTimer()
        if state == .searching { state = .idle }
    }

    func resume(_ candidate: RecallCandidate) {
        do {
            try TerminalLauncher.resume(candidate, configuration: ConfigurationStore.load())
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    private func record(_ activity: SearchActivity) {
        let isRecentDuplicate = activities.suffix(3).contains { $0.message == activity.message }
        guard state == .searching, !isRecentDuplicate else { return }
        activities.append(activity)
        if activities.count > 5 { activities.removeFirst(activities.count - 5) }
    }

    private func startElapsedTimer() {
        timerTask?.cancel()
        elapsedSeconds = 0
        searchStartedAt = Date()
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                } catch {
                    return
                }
                guard let self, let startedAt = self.searchStartedAt else { return }
                self.elapsedSeconds = max(0, Int(Date().timeIntervalSince(startedAt)))
            }
        }
    }

    private func stopElapsedTimer() {
        timerTask?.cancel()
        timerTask = nil
        searchStartedAt = nil
    }
}
