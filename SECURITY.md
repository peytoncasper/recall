# Security Policy

## Reporting a Vulnerability

Use GitHub private vulnerability reporting when it is enabled for this repository. If private reporting is unavailable, open a minimal issue asking the maintainers for a private contact channel. Do not include exploit details, credentials, transcript excerpts, filesystem paths, or session identifiers in a public issue.

Include the affected version, macOS version, reproduction conditions, impact, and any suggested mitigation in the private report.

## Security Model

Recall reads local Codex and Claude Code transcripts and stores a rebuildable search index. Direct builds invoke an installed coding harness with bounded read-only filesystem access to the configured history folders. Model selections are accepted only when their provider and session identifier match the local index. Sandboxed builds use read-only user-selected folder access and on-device ranking without launching a harness during search. Cache files use user-only filesystem permissions. Transcript text is indexed without credential redaction.

Users should treat the index and their source transcripts as sensitive data and should not rely on Recall as a secret-management boundary.

Recall does not bundle, proxy, or store provider credentials. Authentication is handled by the installed Codex and Claude Code tools.
