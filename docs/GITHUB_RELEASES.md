# GitHub Releases

Recall's direct build can be distributed outside the Mac App Store through GitHub Releases. Public artifacts must be signed with Developer ID, use the hardened runtime, be notarized by Apple, and include the stapled notarization ticket.

## One-Time Setup

1. Join the Apple Developer Program and create a **Developer ID Application** certificate.
2. Install the certificate and private key in the login keychain.
3. Create an app-specific password for the Apple Account used for notarization.
4. Store the notarization credentials in the keychain:

   ```sh
   xcrun notarytool store-credentials recall-notary \
     --apple-id "APPLE_ACCOUNT_EMAIL" \
     --team-id "APPLE_TEAM_ID" \
     --password "APP_SPECIFIC_PASSWORD"
   ```

The password and signing certificate must never be committed or added to a release artifact.

## Build And Notarize

Run the complete verification suite, then create a universal release:

```sh
make verify
make verify-app-store
SIGNING_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
  make release VERSION=0.1.0
```

The release target builds Apple Silicon and Intel binaries, signs the app and bundled CLI helper with the hardened runtime, submits the ZIP to Apple's notary service, staples the ticket, verifies it with Gatekeeper, and writes:

```text
dist/Recall-0.1.0-macOS.zip
dist/Recall-0.1.0-macOS.zip.sha256
```

## Publish

Commit and tag the exact source used for the build, then publish both files:

```sh
git tag -a v0.1.0 -m "Recall 0.1.0"
git push origin main v0.1.0
gh release create v0.1.0 \
  dist/Recall-0.1.0-macOS.zip \
  dist/Recall-0.1.0-macOS.zip.sha256 \
  --title "Recall 0.1.0" \
  --generate-notes \
  --verify-tag
```

Before publishing, download the ZIP through a browser on a separate Mac or clean user account. Confirm Gatekeeper accepts it, Recall starts as a menu bar app, both history stores index, model search works, and Codex and Claude threads resume in their original working directories.

GitHub Actions intentionally does not hold Apple signing credentials yet. Releases are built locally until certificate ownership and repository administration are stable.
