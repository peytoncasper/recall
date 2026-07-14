import Foundation

enum CLIInstaller {
    enum Status: Equatable {
        case unavailable
        case missing
        case current
        case updateAvailable

        var label: String {
            switch self {
            case .unavailable: "Not bundled"
            case .missing: "Not installed"
            case .current: "Installed"
            case .updateAvailable: "Update available"
            }
        }

        var actionLabel: String {
            switch self {
            case .unavailable: "Unavailable"
            case .missing: "Install"
            case .current: "Reinstall"
            case .updateAvailable: "Update"
            }
        }

        var isInstalled: Bool {
            self == .current || self == .updateAvailable
        }

        var canInstall: Bool { self != .unavailable }
    }

    static var source: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/recall")
    }

    static var destination: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/recall")
    }

    static var status: Status {
        guard FileManager.default.isExecutableFile(atPath: source.path) else { return .unavailable }
        guard FileManager.default.fileExists(atPath: destination.path) else { return .missing }
        return FileManager.default.contentsEqual(atPath: source.path, andPath: destination.path)
            ? .current
            : .updateAvailable
    }

    static func install() throws {
        guard FileManager.default.isExecutableFile(atPath: source.path) else {
            throw InstallerError.helperUnavailable
        }

        let directory = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent(".recall-\(UUID().uuidString)")
        try FileManager.default.copyItem(at: source, to: temporary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: temporary.path)

        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: destination)
            }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    private enum InstallerError: LocalizedError {
        case helperUnavailable

        var errorDescription: String? {
            "The Recall command line tool is missing from this app."
        }
    }
}
