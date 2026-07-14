import AppKit
import RecallCore
import SwiftUI

enum RecallPopoverMetrics {
    static let width: CGFloat = 420
    static let standardHeight: CGFloat = 197
    static let maximumHeight: CGFloat = 300
}

struct RecallPopoverView: View {
    @ObservedObject var model: SearchViewModel
    let onSearchSubmitted: () -> Void
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            Divider()
            content
        }
        .frame(width: RecallPopoverMetrics.width)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { searchFocused = true }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Find a previous thread", text: $model.query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onSubmit {
                    if model.search() { onSearchSubmitted() }
                }
            if model.isSearching {
                Button(action: model.cancel) {
                    Image(systemName: "stop.fill")
                }
                .buttonStyle(.borderless)
                .help("Cancel search")
            } else if !model.query.isEmpty {
                Button {
                    model.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Clear search")
            }
            settingsButton
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
    }

    @ViewBuilder
    private var settingsButton: some View {
        if #available(macOS 14.0, *) {
            SettingsLink {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("Recall settings")
        } else {
            Button {
                NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("Recall settings")
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .idle:
            if model.hasHistoryAccess {
                emptyState(icon: "text.magnifyingglass", text: "Search Codex and Claude Code histories")
            } else {
                historyAccessState
            }
        case .searching:
            activityView
        case .results:
            resultsView
        case .noMatch:
            emptyState(icon: "questionmark.folder", text: "No strong match found")
        case .failed(let message):
            emptyState(icon: "exclamationmark.triangle", text: message)
        }
    }

    private var historyAccessState: some View {
        VStack(spacing: 10) {
            Image(systemName: "folder.badge.questionmark")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("Choose a history folder to begin")
                .font(.callout)
                .foregroundStyle(.secondary)
            if #available(macOS 14.0, *) {
                SettingsLink {
                    Label("Choose Folders", systemImage: "folder")
                }
            } else {
                Button {
                    NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Label("Choose Folders", systemImage: "folder")
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 150)
        .padding(16)
    }

    private var activityView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Searching")
                    .font(.headline)
                Spacer()
                Text(model.elapsedText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ForEach(model.activities.suffix(3)) { activity in
                Text(activity.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .padding(16)
    }

    private var resultsView: some View {
        VStack(spacing: 0) {
            ForEach(Array(model.candidates.enumerated()), id: \.element.id) { index, candidate in
                if index > 0 { Divider().padding(.leading, 48) }
                Button {
                    model.resume(candidate)
                } label: {
                    CandidateRow(candidate: candidate)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func emptyState(icon: String, text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(.secondary)
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 150)
        .padding(16)
    }
}

private struct CandidateRow: View {
    let candidate: RecallCandidate

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: candidate.provider == .codex ? "chevron.left.forwardslash.chevron.right" : "sparkles")
                .frame(width: 22, height: 22)
                .foregroundStyle(candidate.provider == .codex ? Color.blue : Color.orange)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(candidate.title)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    HStack(spacing: 4) {
                        Text(candidate.provider.displayName)
                        if let relativeDate = ConversationDateFormatter.relativeDescription(for: candidate.lastUsed) {
                            Image(systemName: "clock")
                                .font(.caption2)
                            Text(relativeDate)
                                .help(ConversationDateFormatter.absoluteDescription(for: candidate.lastUsed) ?? relativeDate)
                        }
                    }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                Text(candidate.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if let cwd = candidate.cwd, !cwd.isEmpty {
                    Text((cwd as NSString).abbreviatingWithTildeInPath)
                        .font(.caption.monospaced())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            Image(systemName: "arrow.up.right.square")
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 22)
        }
        .padding(14)
        .frame(minHeight: 76)
        .contentShape(Rectangle())
    }
}
