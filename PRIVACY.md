# Privacy

Recall is a local macOS utility. It does not include analytics, advertising, telemetry, or a developer-operated backend.

## Data Read

Recall reads conversation transcripts from:

- `~/.codex/sessions`
- `~/.claude/projects`

It may also read Codex's local thread metadata database to recover conversation titles, dates, and working directories.

## Data Stored

Recall stores:

- In direct builds, a rebuildable SQLite search index at `~/Library/Caches/Recall/search.sqlite3` and preferences at `~/.config/recall/config.json`.
- In sandboxed builds, the search index and preferences inside the app container, plus security-scoped folder bookmarks when custom history locations are selected.

The cache directory and database files are restricted to the current user. Transcript text is stored in the local index as written, including any credentials or other sensitive text present in a conversation.

## Data Sent to Model Providers

The direct build performs local retrieval first, then sends the search query and a small set of conversation metadata, excerpts, and transcript paths to the user's selected Codex or Claude Code installation. The harness may use bounded read-only filesystem tools to inspect additional conversations in the configured Codex and Claude history folders. Transcript content read by those tools can be sent to the selected model provider through the user's existing account and configuration.

The sandboxed build ranks results entirely on-device and does not send search queries, transcript text, or shortlist data to OpenAI, Anthropic, or a Recall-operated service.

Recall does not receive provider credentials and does not route model traffic through a Recall-operated service. Provider data handling is governed by the user's OpenAI or Anthropic account and applicable provider terms.

## Data Removal

The search index can be deleted at any time; Recall rebuilds it from the source transcripts. Removing Recall does not remove the original Codex or Claude Code histories.

## Changes

Privacy-impacting changes should be documented here and in the release notes before distribution.
