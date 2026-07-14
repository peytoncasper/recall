import AppKit
import RecallCore

extension Notification.Name {
    static let recallHistoryAccessDidChange = Notification.Name("RecallHistoryAccessDidChange")
}

@MainActor
final class HistoryAccessController: ObservableObject {
    static let shared = HistoryAccessController()

    @Published private(set) var dataDirectories: [HarnessProvider: URL] = [:]
    @Published private(set) var errors: [HarnessProvider: String] = [:]

    private let defaults: UserDefaults
    private var scopedURLs: [HarnessProvider: URL] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        restoreAll()
    }

    deinit {
        scopedURLs.values.forEach { $0.stopAccessingSecurityScopedResource() }
    }

    var historyDirectories: [HarnessProvider: URL] {
        Dictionary(uniqueKeysWithValues: HarnessProvider.allCases.compactMap { provider in
            effectiveDataDirectory(for: provider).map { url in
                (provider, url.appendingPathComponent(Self.historySubdirectory(for: provider)))
            }
        })
    }

    var hasAnyHistoryAccess: Bool { !historyDirectories.isEmpty }

    func effectiveDataDirectory(for provider: HarnessProvider) -> URL? {
        if let override = dataDirectories[provider] { return override }
        guard RecallRuntime.hasDefaultHistoryAccess else { return nil }
        return RecallRuntime.userHomeDirectory
            .appendingPathComponent(Self.dataDirectoryName(for: provider))
    }

    func usesDefaultDirectory(for provider: HarnessProvider) -> Bool {
        dataDirectories[provider] == nil && RecallRuntime.hasDefaultHistoryAccess
    }

    func chooseDirectory(for provider: HarnessProvider) {
        let panel = NSOpenPanel()
        panel.title = "Choose \(Self.dataDirectoryName(for: provider))"
        panel.message = "Select your \(provider.displayName) data folder."
        panel.prompt = "Choose"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = effectiveDataDirectory(for: provider)
            ?? RecallRuntime.userHomeDirectory

        guard panel.runModal() == .OK, let selectedURL = panel.url else { return }
        do {
            let dataDirectory = try Self.normalizedDataDirectory(
                selectedURL,
                provider: provider
            )
            try authorize(dataDirectory, for: provider)
        } catch {
            errors[provider] = error.localizedDescription
        }
    }

    func removeAccess(for provider: HarnessProvider) {
        scopedURLs.removeValue(forKey: provider)?.stopAccessingSecurityScopedResource()
        dataDirectories.removeValue(forKey: provider)
        errors.removeValue(forKey: provider)
        defaults.removeObject(forKey: Self.bookmarkKey(for: provider))
        notifyChange()
    }

    private func restoreAll() {
        for provider in HarnessProvider.allCases {
            guard let bookmark = defaults.data(forKey: Self.bookmarkKey(for: provider)) else {
                continue
            }
            do {
                var isStale = false
                let url = try URL(
                    resolvingBookmarkData: bookmark,
                    options: [.withSecurityScope, .withoutUI],
                    relativeTo: nil,
                    bookmarkDataIsStale: &isStale
                ).standardizedFileURL
                _ = url.startAccessingSecurityScopedResource()
                scopedURLs[provider] = url
                dataDirectories[provider] = url
                if isStale {
                    try saveBookmark(for: url, provider: provider)
                }
            } catch {
                errors[provider] = error.localizedDescription
            }
        }
    }

    private func authorize(_ url: URL, for provider: HarnessProvider) throws {
        let bookmark = try url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        scopedURLs.removeValue(forKey: provider)?.stopAccessingSecurityScopedResource()
        _ = url.startAccessingSecurityScopedResource()
        defaults.set(bookmark, forKey: Self.bookmarkKey(for: provider))
        scopedURLs[provider] = url
        dataDirectories[provider] = url
        errors.removeValue(forKey: provider)
        notifyChange()
    }

    private func saveBookmark(for url: URL, provider: HarnessProvider) throws {
        let bookmark = try url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        defaults.set(bookmark, forKey: Self.bookmarkKey(for: provider))
    }

    private func notifyChange() {
        NotificationCenter.default.post(name: .recallHistoryAccessDidChange, object: self)
    }

    private static func normalizedDataDirectory(
        _ selectedURL: URL,
        provider: HarnessProvider
    ) throws -> URL {
        let selectedURL = selectedURL.standardizedFileURL
        let dataName = dataDirectoryName(for: provider)
        let historyName = historySubdirectory(for: provider)
        let dataDirectory = selectedURL.lastPathComponent == historyName
            ? selectedURL.deletingLastPathComponent()
            : selectedURL
        let historyDirectory = dataDirectory.appendingPathComponent(historyName)

        var isDirectory: ObjCBool = false
        guard dataDirectory.lastPathComponent == dataName,
              FileManager.default.fileExists(
                  atPath: historyDirectory.path,
                  isDirectory: &isDirectory
              ),
              isDirectory.boolValue
        else {
            throw HistoryAccessError.invalidDirectory(
                expected: "\(dataName)/\(historyName)"
            )
        }
        return dataDirectory
    }

    private static func bookmarkKey(for provider: HarnessProvider) -> String {
        "historyBookmark.\(provider.rawValue)"
    }

    static func dataDirectoryName(for provider: HarnessProvider) -> String {
        provider == .codex ? ".codex" : ".claude"
    }

    static func historySubdirectory(for provider: HarnessProvider) -> String {
        provider == .codex ? "sessions" : "projects"
    }

    private enum HistoryAccessError: LocalizedError {
        case invalidDirectory(expected: String)

        var errorDescription: String? {
            switch self {
            case .invalidDirectory(let expected):
                "Choose the folder containing \(expected)."
            }
        }
    }
}
