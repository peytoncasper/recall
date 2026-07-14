# Changelog

All notable changes to Recall will be documented in this file.

## Unreleased

## 0.1.0 - 2026-07-13

### Added

- Native macOS menu bar search experience.
- Global interactive `recall` CLI.
- Combined Codex and Claude Code transcript indexing.
- SQLite FTS5 and BM25 local retrieval.
- Debounced FSEvents updates for both history stores.
- Bounded context-aware Codex or Claude Code search with read-only transcript tools.
- Sandboxed build mode with persistent read-only history folder bookmarks and on-device ranking.
- Automatic read-only access to the conventional Codex and Claude history paths in sandboxed builds.
- App-container storage and `NSWorkspace` resume launching for sandboxed builds.
- Script-free Ghostty resume through the system application launcher for sandboxed builds.
- Original-harness resume with working-directory recovery.
- Relative conversation dates and cancellable searches.
- Universal Developer ID and notarization packaging for GitHub Releases.

### Security

- User-only cache permissions.
- Canonical validation of model-selected sessions against the local index.
