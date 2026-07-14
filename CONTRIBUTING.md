# Contributing

## Development Setup

Recall requires macOS 13 or later and Xcode with Swift 5.10 or later.

Clone the repository or your fork, then run:

```sh
cd recall
swift test
make app
```

Run the app locally with:

```sh
open .build/Recall.app
```

Codex and Claude Code integration tests use the installations and authentication already configured on the development Mac. Do not add credentials, transcript exports, local cache databases, or real session identifiers to fixtures.

## Pull Requests

- Keep changes scoped and consistent with the existing Swift and SwiftUI patterns.
- Add focused tests for behavior changes.
- Run `make verify` before opening a pull request.
- Update `CHANGELOG.md` for user-visible changes.
- Document new filesystem access, subprocesses, network behavior, or stored data.

## Security and Privacy

Recall processes conversation histories that may contain private source code or credentials. Use synthetic fixtures only. Never paste a real transcript into an issue or pull request.

Report vulnerabilities according to [SECURITY.md](SECURITY.md).
