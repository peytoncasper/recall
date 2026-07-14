# Recall

[![CI](https://github.com/peytoncasper/recall/actions/workflows/ci.yml/badge.svg)](https://github.com/peytoncasper/recall/actions/workflows/ci.yml)

Recall is a native macOS menu bar app and command-line tool for finding and resuming previous Codex and Claude Code conversations using natural-language queries.

It incrementally indexes local transcript files with SQLite FTS5 and BM25. The direct build gives the configured coding harness a small set of local leads, then lets it perform a bounded read-only search of both history stores when needed. The sandboxed build keeps ranking entirely on-device. Neither build requires a separate API key.

Recall is an independent project and is not affiliated with, endorsed by, or sponsored by OpenAI or Anthropic.

## Features

- Searches Codex and Claude Code histories together.
- Resumes a result in its original harness and working directory.
- Maintains a low-power index with debounced FSEvents.
- Supports context-aware model search in direct builds and on-device ranking in sandboxed builds.
- Supports a menu bar interface and the global `recall` command.
- Shows relative conversation dates and compact search activity.

## Requirements

- macOS 13 or later.
- Xcode with the Swift 5.10 toolchain or later to build from source.
- Codex, Claude Code, or both installed and authenticated.
- A supported terminal for resume actions: the default terminal, Terminal, iTerm2, Ghostty, Warp, or Kitty.

## Install

Download the notarized macOS ZIP from [GitHub Releases](https://github.com/peytoncasper/recall/releases/latest), extract `Recall.app`, and move it to `/Applications`. Recall is a menu bar app, so it does not open a Dock window.

The direct download requires Codex, Claude Code, or both to be installed and authenticated. The app can install the matching global `recall` CLI from Settings.

## Build

```sh
swift test
make app
open .build/Recall.app
```

`make app` creates a locally ad hoc-signed bundle. It is not an App Store or notarized release artifact.

Build the sandboxed TestFlight prototype:

```sh
make app-store
open .build/Recall.app
```

The sandboxed build automatically reads the conventional `.codex/sessions` and `.claude/projects` locations through narrowly scoped read-only entitlements. Users can select custom locations in Settings; those overrides are retained as security-scoped bookmarks. The sandboxed build keeps its index and preferences in the app container and does not bundle or install the global CLI.

Install the CLI for the current user:

```sh
make install-cli
recall doctor
```

## Usage

Search directly or use the explicit subcommand:

```sh
recall "the thread about a Swift menu bar search tool"
recall search "Stripe metering migration"
```

Configuration is shared by the app and CLI at `~/.config/recall/config.json`:

```sh
recall config harness claude
recall config mode fast
recall config model gpt-5.3-codex-spark
recall config terminal automatic
```

The direct app can also install or update the CLI from its Tools settings pane.

## How It Works

Recall watches these transcript locations:

- `~/.codex/sessions`
- `~/.claude/projects`

The direct build stores its rebuildable index at `~/Library/Caches/Recall/search.sqlite3`. The sandboxed build stores it in its app container. FSEvents update changed transcripts in the background, and searches read the latest completed index snapshot without waiting for synchronization. Direct-build searches are ephemeral. Codex runs with its read-only sandbox, while Claude Code is limited to its Read, Grep, and Glob tools. Recall bounds the number of search rounds and transcript files inspected, then verifies every returned session against the local index.

## Privacy

Recall has no developer-operated backend or telemetry. In direct builds, the selected harness receives the query and local lead excerpts through the user's existing account, and it may read additional transcript content while searching the configured history folders. Sandboxed builds do not send search queries or excerpts to a model provider. Transcript text is indexed as written, so users should avoid placing secrets in chat histories.

See [PRIVACY.md](PRIVACY.md) and [SECURITY.md](SECURITY.md) before distributing the app to other users.

## Distribution

Recall has separate direct and sandboxed build modes. The sandbox prototype avoids external process execution during search, uses persistent folder consent, and resumes threads through Terminal, iTerm2, or Ghostty 1.3+ after one-time macOS Automation consent. The remaining App Store Connect work is documented in [docs/TESTFLIGHT.md](docs/TESTFLIGHT.md).

The direct build can be distributed as a Developer ID signed and notarized universal ZIP through GitHub Releases. The release procedure is documented in [docs/GITHUB_RELEASES.md](docs/GITHUB_RELEASES.md).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). By participating, you agree to follow the repository's contribution and security guidance.

Recall is available under the [MIT License](LICENSE).
