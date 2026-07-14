.PHONY: build test app app-store verify verify-app-store install-cli release

build:
	swift build

test:
	swift test

app:
	./scripts/build-app.sh

app-store:
	DISTRIBUTION=app-store ./scripts/build-app.sh

verify: test app
	plutil -lint Resources/Info.plist
	codesign --verify --deep --strict .build/Recall.app

verify-app-store: test app-store
	plutil -lint Resources/RecallAppStore.entitlements
	test "$$(plutil -extract RecallSandboxedDistribution raw .build/Recall.app/Contents/Info.plist)" = "true"
	test "$$(plutil -extract RecallDefaultHistoryAccess raw .build/Recall.app/Contents/Info.plist)" = "true"
	test -n "$$(plutil -extract NSAppleEventsUsageDescription raw .build/Recall.app/Contents/Info.plist)"
	test "$$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.automation.apple-events' Resources/RecallAppStore.entitlements)" = "true"
	test "$$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.temporary-exception.apple-events:0' Resources/RecallAppStore.entitlements)" = "com.apple.Terminal"
	test "$$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.temporary-exception.apple-events:1' Resources/RecallAppStore.entitlements)" = "com.googlecode.iterm2"
	test "$$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.temporary-exception.apple-events:2' Resources/RecallAppStore.entitlements)" = "com.mitchellh.ghostty"
	test "$$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.temporary-exception.files.home-relative-path.read-only:0' Resources/RecallAppStore.entitlements)" = "/.codex/sessions/"
	test "$$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.temporary-exception.files.home-relative-path.read-only:1' Resources/RecallAppStore.entitlements)" = "/.claude/projects/"
	test ! -e .build/Recall.app/Contents/Helpers/recall
	codesign --verify --deep --strict .build/Recall.app

install-cli:
	swift build -c release --product recall
	mkdir -p "$$HOME/.local/bin"
	cp .build/release/recall "$$HOME/.local/bin/recall"

release:
	test -n "$(VERSION)"
	./scripts/release-github.sh "$(VERSION)"
