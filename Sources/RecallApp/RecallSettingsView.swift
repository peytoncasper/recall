import AppKit
import RecallCore
import ServiceManagement
import SwiftUI

struct RecallSettingsView: View {
    @State private var configuration = ConfigurationStore.load()
    @State private var alertMessage: String?
    @ObservedObject private var historyAccess = HistoryAccessController.shared

    var body: some View {
        TabView {
            GeneralSettingsPane(
                configuration: $configuration,
                alertMessage: $alertMessage
            )
            .tabItem {
                Label("General", systemImage: "gearshape")
            }

            if RecallRuntime.isSandboxedDistribution {
                HistorySettingsPane(
                    historyAccess: historyAccess,
                    alertMessage: $alertMessage
                )
                .tabItem {
                    Label("History", systemImage: "folder")
                }
            } else {
                ToolsSettingsPane(
                    configuration: $configuration,
                    alertMessage: $alertMessage
                )
                .tabItem {
                    Label("Tools", systemImage: "wrench.and.screwdriver")
                }
            }
        }
        .frame(width: 560, height: 420)
        .onChange(of: configuration) { updated in
            do {
                try ConfigurationStore.save(updated)
            } catch {
                alertMessage = error.localizedDescription
            }
        }
        .alert("Recall Settings", isPresented: alertBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "Unknown error")
        }
    }

    private var alertBinding: Binding<Bool> {
        Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )
    }
}

private struct GeneralSettingsPane: View {
    @Binding var configuration: RecallConfiguration
    @Binding var alertMessage: String?
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section("Search") {
                if RecallRuntime.isSandboxedDistribution {
                    LabeledContent("Ranking", value: "On-device")
                } else {
                    Picker("Mode", selection: $configuration.searchMode) {
                        ForEach(SearchMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("Preferred harness", selection: $configuration.preferredHarness) {
                        ForEach(HarnessProvider.allCases) { provider in
                            Text(provider.displayName).tag(provider)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("Codex search model", selection: $configuration.codexSearchModel) {
                        ForEach(CodexSearchModel.allCases) { model in
                            Text(model.displayName).tag(model)
                        }
                    }
                    .disabled(configuration.preferredHarness != .codex)
                }

                Picker("Maximum results", selection: $configuration.maximumCandidates) {
                    Text("One").tag(1)
                    Text("Two").tag(2)
                }
                .pickerStyle(.segmented)
            }

            Section("Resume") {
                if RecallRuntime.isSandboxedDistribution {
                    Picker("Open threads in", selection: $configuration.terminal) {
                        ForEach(TerminalLauncher.sandboxTerminalOptions) { terminal in
                            Text(sandboxTerminalName(terminal)).tag(terminal)
                        }
                    }
                } else {
                    Picker("Open threads in", selection: $configuration.terminal) {
                        ForEach(TerminalPreference.allCases) { terminal in
                            Text(terminal.displayName).tag(terminal)
                        }
                    }
                }
            }

            Section("System") {
                Toggle("Open Recall at login", isOn: launchAtLoginBinding)
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 4)
        .onAppear {
            if RecallRuntime.isSandboxedDistribution,
               !TerminalLauncher.sandboxTerminalOptions.contains(configuration.terminal) {
                configuration.terminal = .automatic
            }
        }
    }

    private func sandboxTerminalName(_ terminal: TerminalPreference) -> String {
        terminal == .automatic ? "Automatic (Terminal)" : terminal.displayName
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { launchAtLogin },
            set: { enabled in
                do {
                    if enabled {
                        try SMAppService.mainApp.register()
                    } else {
                        try SMAppService.mainApp.unregister()
                    }
                    launchAtLogin = enabled
                } catch {
                    launchAtLogin = SMAppService.mainApp.status == .enabled
                    alertMessage = error.localizedDescription
                }
            }
        )
    }
}

private struct HistorySettingsPane: View {
    @ObservedObject var historyAccess: HistoryAccessController
    @Binding var alertMessage: String?

    var body: some View {
        Form {
            Section("Conversation History") {
                ForEach(HarnessProvider.allCases) { provider in
                    historyRow(for: provider)
                }
            }

            Section("Storage") {
                LabeledContent("Search cache") {
                    Text(LocalSearchIndex.defaultDatabaseURL.path)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 4)
        .onChange(of: historyAccess.errors) { errors in
            alertMessage = errors.values.first
        }
    }

    private func historyRow(for provider: HarnessProvider) -> some View {
        let effectiveDirectory = historyAccess.effectiveDataDirectory(for: provider)
        let usesDefault = historyAccess.usesDefaultDirectory(for: provider)
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(provider.displayName)
                    .font(.body.weight(.medium))
                Spacer()
                StatusIndicator(
                    available: effectiveDirectory != nil,
                    text: usesDefault ? "Default" : (effectiveDirectory == nil ? "Not selected" : "Custom")
                )
            }
            HStack(spacing: 8) {
                Text(effectiveDirectory?.path ?? "No folder selected")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button {
                    historyAccess.chooseDirectory(for: provider)
                } label: {
                    Image(systemName: "folder")
                }
                .help("Choose \(provider.displayName) data folder")
                Button {
                    historyAccess.removeAccess(for: provider)
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .disabled(usesDefault || effectiveDirectory == nil)
                .help("Use default folder")
            }
        }
        .padding(.vertical, 3)
    }
}

private struct ToolsSettingsPane: View {
    @Binding var configuration: RecallConfiguration
    @Binding var alertMessage: String?
    @State private var cliStatus = CLIInstaller.status

    var body: some View {
        Form {
            Section("Harnesses") {
                HarnessPathRow(
                    provider: .codex,
                    configuredPath: pathBinding(for: .codex),
                    effectivePath: ExecutableLocator.path(for: .codex, configuration: configuration)
                )
                HarnessPathRow(
                    provider: .claude,
                    configuredPath: pathBinding(for: .claude),
                    effectivePath: ExecutableLocator.path(for: .claude, configuration: configuration)
                )
            }

            Section("Command Line Tool") {
                HStack(spacing: 10) {
                    StatusIndicator(
                        available: cliStatus.isInstalled,
                        text: cliStatus.label
                    )
                    Spacer()
                    Button(cliStatus.actionLabel) {
                        do {
                            try CLIInstaller.install()
                            cliStatus = CLIInstaller.status
                        } catch {
                            alertMessage = error.localizedDescription
                        }
                    }
                    .disabled(!cliStatus.canInstall)
                }
                LabeledContent("Location") {
                    Text(CLIInstaller.destination.path)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            Section("Configuration") {
                LabeledContent("File") {
                    HStack(spacing: 8) {
                        Text(ConfigurationStore.url.path)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .textSelection(.enabled)
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([ConfigurationStore.url])
                        } label: {
                            Image(systemName: "folder")
                        }
                        .buttonStyle(.borderless)
                        .help("Show configuration file")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 4)
        .onAppear { cliStatus = CLIInstaller.status }
    }

    private func pathBinding(for provider: HarnessProvider) -> Binding<String?> {
        Binding(
            get: {
                provider == .codex ? configuration.codexPath : configuration.claudePath
            },
            set: { value in
                if provider == .codex {
                    configuration.codexPath = value
                } else {
                    configuration.claudePath = value
                }
            }
        )
    }
}

private struct HarnessPathRow: View {
    let provider: HarnessProvider
    @Binding var configuredPath: String?
    let effectivePath: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(provider.displayName)
                    .font(.body.weight(.medium))
                Spacer()
                StatusIndicator(
                    available: effectivePath != nil,
                    text: effectivePath == nil ? "Not found" : "Available"
                )
            }

            HStack(spacing: 8) {
                TextField(
                    effectivePath ?? "Executable path",
                    text: Binding(
                        get: { configuredPath ?? "" },
                        set: { configuredPath = $0.isEmpty ? nil : $0 }
                    )
                )
                .font(.system(.caption, design: .monospaced))

                Button(action: chooseExecutable) {
                    Image(systemName: "folder")
                }
                .help("Choose executable")

                Button {
                    configuredPath = nil
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .disabled(configuredPath == nil)
                .help("Use detected path")
            }
        }
        .padding(.vertical, 3)
    }

    private func chooseExecutable() {
        let panel = NSOpenPanel()
        panel.title = "Choose \(provider.displayName) Executable"
        panel.prompt = "Choose"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        if let effectivePath {
            panel.directoryURL = URL(fileURLWithPath: effectivePath).deletingLastPathComponent()
        }
        if panel.runModal() == .OK {
            configuredPath = panel.url?.path
        }
    }
}

private struct StatusIndicator: View {
    let available: Bool
    let text: String

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(available ? Color.green : Color.secondary)
                .frame(width: 7, height: 7)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
