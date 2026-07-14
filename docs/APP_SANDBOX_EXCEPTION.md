# App Sandbox Exception Justification

## Entitlement

`com.apple.security.temporary-exception.files.home-relative-path.read-only`

## Values

- `/.codex/sessions/`: Read-only access to the conventional Codex conversation history directory.
- `/.claude/projects/`: Read-only access to the conventional Claude Code conversation history directory.

## App Store Connect Usage Information

Recall is a developer utility that searches conversation histories created by command-line coding assistants. Codex stores this history under `~/.codex/sessions/`, and Claude Code stores it under `~/.claude/projects/`. Recall requires read-only access to these fixed locations to build its private, on-device search index without asking every user to locate hidden implementation directories.

The entitlement cannot write, modify, or delete either history and does not expose the tools' broader configuration directories. Recall watches these two history directories for changes. Search data remains on-device in the app container. Users who keep histories in nonstandard locations explicitly select those folders through `NSOpenPanel`, and Recall stores app-scoped security bookmarks for those overrides.

To assess the entitlement, install Codex or Claude Code, create a conversation, launch Recall, and search for terms from that conversation. Remove the entitlement and repeat; the sandboxed app can no longer enumerate the default history directories.

Before App Store submission, file a Feedback Assistant report describing the absence of an API for discovering and consenting to these fixed command-line-tool history locations without making users navigate hidden folders. Add its Feedback ID here and to the App Store Connect usage information.

**Feedback ID:** Pending

## Terminal Automation Entitlement

`com.apple.security.temporary-exception.apple-events` contains only `com.apple.Terminal`, `com.googlecode.iterm2`, and `com.mitchellh.ghostty`. Recall sends the selected terminal one shell-quoted command when the user explicitly chooses a search result. The command changes to the conversation's original working directory and resumes its Codex or Claude Code session. Recall cannot inspect terminal contents or automate other applications.

To assess this entitlement, select a Recall search result, approve the one-time macOS Automation request, and confirm that Terminal resumes the selected session. Remove the entitlement and repeat; App Sandbox rejects the Apple Event. Include this entitlement and its Feedback Assistant ID in App Store Connect sandbox usage information.

**Feedback ID:** Pending
