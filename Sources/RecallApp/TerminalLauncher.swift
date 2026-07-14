import AppKit
import RecallCore

enum TerminalLauncher {
    static var sandboxTerminalOptions: [TerminalPreference] {
        var options: [TerminalPreference] = [.automatic, .terminal]
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.googlecode.iterm2") != nil {
            options.append(.iTerm)
        }
        if let ghostty = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: "com.mitchellh.ghostty"
        ), supportsGhosttyAppleScript(at: ghostty) {
            options.append(.ghostty)
        }
        return options
    }

    static func resume(_ candidate: RecallCandidate, configuration: RecallConfiguration) throws {
        let harness: String
        if RecallRuntime.isSandboxedDistribution {
            harness = candidate.provider == .codex ? "codex" : "claude"
        } else {
            guard let executable = ExecutableLocator.path(
                for: candidate.provider,
                configuration: configuration
            ) else {
                throw RecallError.resumeFailed("\(candidate.provider.displayName) is not installed.")
            }
            harness = executable
        }

        let resolvedDirectory = RecallRuntime.isSandboxedDistribution
            ? candidate.cwd
            : SessionDirectoryResolver.resolve(candidate) ?? candidate.cwd
        let cwd = resolvedDirectory.map { NSString(string: $0).expandingTildeInPath }
            ?? RecallRuntime.userHomeDirectory.path
        let arguments = candidate.provider == .codex
            ? [harness, "resume", "--cd", cwd, candidate.sessionId]
            : [harness, "--resume", candidate.sessionId]
        let executableSearchPath = [
            "\(RecallRuntime.userHomeDirectory.path)/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
        ].joined(separator: ":")

        if RecallRuntime.isSandboxedDistribution {
            let command = arguments.map(shellQuote).joined(separator: " ")
            let shellCommand = [
                "export PATH=\(shellQuote(executableSearchPath))",
                "cd -- \(shellQuote(cwd))",
                "exec \(command)",
            ].joined(separator: "; ")
            switch configuration.terminal {
            case .automatic, .terminal:
                try launchTerminal(command: shellCommand)
            case .iTerm:
                try launchITerm(command: shellCommand)
            case .ghostty:
                try launchGhosttyWithAppleScript(command: shellCommand, cwd: cwd)
            case .warp, .kitty:
                throw RecallError.resumeFailed(
                    "\(configuration.terminal.displayName) does not expose a sandbox-compatible command launcher."
                )
            }
            return
        }

        if configuration.terminal == .ghostty,
           let ghostty = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.mitchellh.ghostty") {
            try launchGhostty(applicationURL: ghostty, cwd: cwd, arguments: arguments)
            return
        }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RecallResumeCommands", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let script = directory.appendingPathComponent("resume-\(UUID().uuidString).command")
        let command = arguments.map(shellQuote).joined(separator: " ")
        let pathSetup = RecallRuntime.isSandboxedDistribution
            ? "export PATH=\(shellQuote(executableSearchPath))\n"
            : ""
        let contents = "#!/bin/zsh\n\(pathSetup)cd -- \(shellQuote(cwd))\nexec \(command)\n"
        try contents.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)

        let applicationURL = terminalURL(for: configuration.terminal, script: script)
        if Bundle(url: applicationURL)?.bundleIdentifier == "com.mitchellh.ghostty" {
            try? FileManager.default.removeItem(at: script)
            try launchGhostty(applicationURL: applicationURL, cwd: cwd, arguments: arguments)
            return
        }
        let openConfiguration = NSWorkspace.OpenConfiguration()
        openConfiguration.activates = true
        NSWorkspace.shared.open(
            [script],
            withApplicationAt: applicationURL,
            configuration: openConfiguration
        ) { _, error in
            if error == nil {
                scheduleCleanup(of: script)
            }
        }
    }

    private static func terminalURL(for preference: TerminalPreference, script: URL) -> URL {
        if preference == .automatic,
           let handler = NSWorkspace.shared.urlForApplication(toOpen: script) {
            return handler
        }

        let bundleIdentifier: String
        switch preference {
        case .automatic, .terminal: bundleIdentifier = "com.apple.Terminal"
        case .iTerm: bundleIdentifier = "com.googlecode.iterm2"
        case .ghostty: bundleIdentifier = "com.mitchellh.ghostty"
        case .warp: bundleIdentifier = "dev.warp.Warp-Stable"
        case .kitty: bundleIdentifier = "net.kovidgoyal.kitty"
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
            ?? URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func launchTerminal(command: String) throws {
        let source = """
        set terminalWasRunning to running of application "Terminal"
        tell application "Terminal"
            if terminalWasRunning then
                do script \(appleScriptString(command))
            else
                activate
                repeat 40 times
                    if exists window 1 then exit repeat
                    delay 0.05
                end repeat
                if exists window 1 then
                    do script \(appleScriptString(command)) in window 1
                else
                    do script \(appleScriptString(command))
                end if
            end if
            activate
        end tell
        """
        try executeAppleScript(source, terminalName: "Terminal")
    }

    private static func launchITerm(command: String) throws {
        guard NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: "com.googlecode.iterm2"
        ) != nil else {
            throw RecallError.resumeFailed("iTerm2 is not installed.")
        }
        let wrappedCommand = "/bin/zsh -lc \(shellQuote(command))"
        let source = """
        tell application "iTerm2"
            create window with default profile command \(appleScriptString(wrappedCommand))
            activate
        end tell
        """
        try executeAppleScript(source, terminalName: "iTerm2")
    }

    private static func launchGhosttyWithAppleScript(command: String, cwd: String) throws {
        guard let applicationURL = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: "com.mitchellh.ghostty"
        ) else {
            throw RecallError.resumeFailed("Ghostty is not installed.")
        }
        guard supportsGhosttyAppleScript(at: applicationURL) else {
            throw RecallError.resumeFailed("Ghostty 1.3 or newer is required.")
        }

        let wrappedCommand = "/bin/zsh -lc \(shellQuote(command))"
        let source = """
        tell application "Ghostty"
            set cfg to new surface configuration
            set initial working directory of cfg to \(appleScriptString(cwd))
            set command of cfg to \(appleScriptString(wrappedCommand))
            set newWindow to new window with configuration cfg
            activate window newWindow
        end tell
        """
        try executeAppleScript(source, terminalName: "Ghostty")
    }

    private static func supportsGhosttyAppleScript(at applicationURL: URL) -> Bool {
        let version = Bundle(url: applicationURL)?.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "0"
        return version.compare("1.3.0", options: .numeric) != .orderedAscending
    }

    private static func executeAppleScript(_ source: String, terminalName: String) throws {
        var error: NSDictionary?
        guard NSAppleScript(source: source)?.executeAndReturnError(&error) != nil else {
            let detail = error?[NSAppleScript.errorMessage] as? String
            throw RecallError.resumeFailed(
                detail ?? "\(terminalName) automation was denied. Allow Recall in System Settings > Privacy & Security > Automation."
            )
        }
    }

    private static func appleScriptString(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }

    private static func launchGhostty(applicationURL: URL, cwd: String, arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = [
            "-na", applicationURL.path,
            "--args",
            "--working-directory=\(cwd)",
            "--title=Recall",
            "-e",
        ] + arguments
        process.standardOutput = FileHandle.nullDevice
        let standardError = Pipe()
        process.standardError = standardError
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            throw RecallError.resumeFailed(error.localizedDescription)
        }
        guard process.terminationStatus == 0 else {
            let data = standardError.fileHandleForReading.readDataToEndOfFile()
            let detail = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw RecallError.resumeFailed(
                detail?.isEmpty == false ? detail! : "Ghostty could not be launched."
            )
        }
    }

    private static func scheduleCleanup(of script: URL) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 300) {
            try? FileManager.default.removeItem(at: script)
        }
    }
}
