# TestFlight Readiness Plan

## Current Status

**Sandbox prototype implemented; temporary-entitlement review, interactive resume validation, and App Store packaging remain.**

Recall's direct-distribution build still cannot be uploaded to TestFlight as-is. A separate `DISTRIBUTION=app-store` build now:

- Enables App Sandbox with fixed read-only access to `~/.codex/sessions/` and `~/.claude/projects/` through a home-relative temporary exception.
- Uses user-selected file access and app-scoped bookmarks only for custom history locations.
- Uses SQLite FTS5/BM25 ranking entirely on-device without executing Codex or Claude during search.
- Stores preferences and the search cache in the app container.
- Omits the bundled CLI helper and CLI installation settings.
- Resumes threads through Terminal, iTerm2, or Ghostty 1.3+ automation after one-time macOS consent, avoiding generated executable scripts and sandboxed harness processes.

Apple permits fixed read-only home-relative access and Terminal automation through temporary exceptions, and persistent access to user-selected folders through security-scoped bookmarks. The prototype uses these narrowly. The remaining feasibility question is whether App Review accepts the two temporary exceptions.

Relevant Apple documentation:

- [TestFlight overview](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview)
- [App Sandbox](https://developer.apple.com/documentation/security/app-sandbox)
- [Accessing files from the macOS App Sandbox](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox)
- [Embedding a command-line tool in a sandboxed app](https://developer.apple.com/documentation/xcode/embedding-a-helper-tool-in-a-sandboxed-app)
- [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)
- [Distributing apps for beta testing and releases](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases/)

## Phase 0: Sandbox Feasibility Gate

Validate the implemented sandbox build before creating the production Xcode archive target.

1. Verify automatic default-folder indexing, custom folder selection, FSEvents, relaunch, override removal, and stale-bookmark recovery on a clean account.
2. Verify one-time Automation consent and subsequent prompt-free Codex and Claude resumes in Terminal, iTerm2, and Ghostty 1.3+.
3. Confirm the terminal resolves `codex` and `claude` from the standard configured locations.
4. Create a signed Xcode archive with Hardened Runtime and validate it in Organizer.
5. Send the exact resume architecture to Apple Developer Technical Support or App Review if reviewability remains ambiguous.

The App Store Connect sandbox usage information must explain both values in `com.apple.security.temporary-exception.files.home-relative-path.read-only`. A draft is maintained in [APP_SANDBOX_EXCEPTION.md](APP_SANDBOX_EXCEPTION.md).

### Go Criteria

Proceed with TestFlight only if a supported, reviewable design can:

- Search both conventional history stores without a navigation prompt and support explicit consent for custom locations.
- Produce acceptable search quality with on-device ranking and no external process execution.
- Resume a conversation in its original harness.
- Obtain App Review approval for the fixed-path temporary exception, or fall back to first-run folder consent.
- Avoid requiring the App Store app to install code into shared locations.

If those criteria cannot be met, stop the TestFlight track and use notarized Developer ID distribution.

## Phase 1: Product Architecture

The current TestFlight prototype uses the sandboxed local-only architecture. Alternatives remain available if its search quality is insufficient:

1. **Direct distribution:** Keep the current product behavior and distribute a notarized Developer ID build outside the App Store. This is the lowest-risk path.
2. **Sandboxed local-only variant:** Use BM25 results without model reranking and launch supported resume actions through public APIs. Validate that this still meets the product bar.
3. **Sandboxed hosted reranker:** Replace local harness execution with an app-owned service or direct provider API integration. This changes authentication, privacy, cost, and the no-extra-API-key promise.
4. **External companion:** Require a separately installed unsandboxed agent. Treat this as high App Review risk and obtain Apple guidance before implementation.

Record any change from the local-only architecture in an architecture decision record before continuing.

## Phase 2: Distribution Project

After a viable architecture is selected:

1. Create an Xcode project with a macOS app target and the existing package as a local dependency.
2. Reserve and verify the bundle identifier `com.recall.threadsearch` in the Apple Developer account.
3. Configure automatic signing for the correct team.
4. Add App Sandbox and Hardened Runtime entitlements appropriate to the approved architecture.
5. Add a complete macOS app icon asset catalog.
6. Move cache and preferences into the app container, with migration from direct builds if required.
7. Confirm the App Store bundle omits the CLI helper and installer UI.
8. Give any embedded helper a unique bundle identifier, `com.apple.security.app-sandbox`, and `com.apple.security.inherit` only.
9. Drive marketing version and build number from Xcode build settings.
10. Produce a Release archive and validate its signatures, entitlements, architecture, and embedded contents.

## Phase 3: Release QA

Test on a clean macOS account and at least one additional Mac:

- First launch and menu bar discoverability.
- Folder consent, bookmark persistence, and permission revocation.
- Codex-only, Claude-only, both installed, and neither installed.
- Authentication failures and account changes.
- Cold and warm index builds, FSEvents, deletion, and large histories.
- Search cancellation and process cleanup.
- Resume behavior for existing, moved, and deleted working directories.
- Launch at login and app updates.
- Accessibility, keyboard navigation, VoiceOver labels, light/dark mode, and compact layouts.
- Crash-free relaunch after forced termination during indexing and reranking.

Run the automated suite and archive validation in CI. Keep provider-backed smoke tests manual unless dedicated test accounts are available.

## Phase 4: App Store Connect

1. Confirm active Apple Developer Program membership and App Store Connect roles.
2. Create the macOS app record using the final bundle identifier and SKU.
3. Complete app privacy answers based on the selected architecture.
4. Confirm export-compliance answers; the current app declares no non-exempt encryption.
5. Prepare the app icon, screenshots, support URL, privacy-policy URL, category, copyright, and age rating.
6. Add TestFlight beta description, feedback email, test focus, and reviewer contact information.
7. Provide reviewer instructions for installing/authenticating Codex or Claude Code, plus a usable review path that does not depend on private company credentials.

## Phase 5: Upload and Test

1. Archive with a currently supported stable Xcode release.
2. Use Xcode Organizer's **TestFlight & App Store** flow to validate and upload.
3. Resolve processing, signing, entitlement, privacy, or export-compliance warnings.
4. Start with a small internal tester group.
5. Submit the first external build for TestFlight App Review.
6. Expand to an external group only after indexing, permission, resume, cancellation, and upgrade behavior pass on clean machines.
7. Track crashes, tester feedback, search latency, no-match rate, and resume failures by build.

## Direct Distribution Track

This can proceed while the TestFlight feasibility spike runs:

1. Create an Xcode archive signed with Developer ID Application.
2. Enable Hardened Runtime without App Sandbox if the product still requires unrestricted local integration.
3. Export, notarize with `notarytool`, staple, and verify with Gatekeeper.
4. Publish a versioned DMG or ZIP and checksums through GitHub Releases.
5. Distribute the CLI separately through a signed installer or Homebrew formula.
6. Add an update mechanism only after signing identity and release ownership are stable.

## Definition of Ready for External TestFlight

- The sandbox architecture passes the Phase 0 gate.
- The app is built and archived by Xcode with production identifiers and signing.
- Entitlements and embedded helpers pass validation.
- No feature depends on unsupported filesystem or subprocess behavior.
- Privacy policy, support URL, beta metadata, screenshots, and reviewer instructions are public.
- Automated tests and the clean-account QA matrix pass.
- The first internal build has no known data-loss, credential-exposure, or process-lifecycle defects.
