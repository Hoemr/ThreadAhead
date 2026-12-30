SHELL := /bin/zsh
CARGO ?= $(HOME)/.cargo/bin/cargo
export CARGO_TARGET_DIR := $(abspath target)
APP ?= build/ThreadAhead.app
BIN := $(APP)/Contents/MacOS/ThreadAhead
SIGN ?= -
BUNDLE_ID ?= org.threadahead.desktop
.PHONY: build test demo dmg
build:
	$(CARGO) build --locked --release
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources" "$(APP)/Contents/Helpers"
	xcrun swiftc -parse-as-library -O -swift-version 5 -target arm64-apple-macos15.0 AgentProtocol.swift AgentCLI.swift -o "$(APP)/Contents/Helpers/threadahead"
	codesign --force --sign "$(SIGN)" --identifier "$(BUNDLE_ID).cli" "$(APP)/Contents/Helpers/threadahead"
	xcrun swift Icon.swift "$(CARGO_TARGET_DIR)/ThreadAhead.iconset"
	iconutil -c icns "$(CARGO_TARGET_DIR)/ThreadAhead.iconset" -o "$(APP)/Contents/Resources/ThreadAhead.icns"
	cp Info.plist "$(APP)/Contents/"
	cp -R en.lproj zh-Hans.lproj "$(APP)/Contents/Resources/"
	/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $(BUNDLE_ID)" "$(APP)/Contents/Info.plist"
	xcrun swiftc -parse-as-library -O -swift-version 5 -target arm64-apple-macos15.0 App.swift AgentProtocol.swift AgentService.swift AgentSettings.swift Localization.swift Welcome.swift Reminders.swift AI.swift CCSwitch.swift Inbox.swift Workspace.swift Tracking.swift Updates.swift Settings.swift TaskBrief.swift Correspondence.swift Reply.swift MailReply.swift Reviews.swift SmartGroups.swift Tests.swift "$(CARGO_TARGET_DIR)/release/libthreadahead.a" -lsqlite3 -o "$(BIN)"
	codesign --force --sign "$(SIGN)" --identifier "$(BUNDLE_ID)" "$(APP)"
	codesign --verify --strict "$(APP)"
demo: build
	open -n "$(APP)" --args --demo
test: build
	$(CARGO) test --locked --release
	"$(BIN)" --test

# Keep local build paths out of the downloadable app.
dmg: export MACOSX_DEPLOYMENT_TARGET := 15.0
dmg: export RUSTFLAGS += --remap-path-prefix=$(HOME)=~ --remap-path-prefix=$(CURDIR)=.
dmg: test
	zsh scripts/package-dmg.zsh "$(APP)"
