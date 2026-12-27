# Builds Aegis on this Mac, without waiting for a CI runner.
#
#   make            build the Mac app, with the embedded tailnet
#   make help       show the targets
#   make ios-install  build the iPhone app, with the embedded tailnet, and install it on every connected iPhone and iPad
#   make run        build, then open the app
#   make update     pull main, then build and open
#
# Needs Xcode 16.1+, XcodeGen and, for the tailnet framework, Go 1.27+
# (`make deps` installs the last two with Homebrew).

SHELL := /bin/bash

# xcodebuild needs the full Xcode. When the active developer directory is
# the Command Line Tools, use Xcode for these builds without changing the
# system setting. XCODE_APP=/path/to/Xcode.app picks another copy.
XCODE_APP ?= /Applications/Xcode.app
ifeq ($(shell xcodebuild -version >/dev/null 2>&1 && echo ok),)
ifneq ($(wildcard $(XCODE_APP)/Contents/Developer),)
export DEVELOPER_DIR := $(XCODE_APP)/Contents/Developer
endif
endif

FRAMEWORK := Packages/AegisKit/Vendor/TailscaleKit.xcframework
# Rebuilt when the script (which pins the libtailscale commit) changes.
FRAMEWORK_STAMP := Packages/AegisKit/Vendor/.tailscalekit.stamp
# Present when the framework also holds the iPhone slices.
FRAMEWORK_IOS_STAMP := Packages/AegisKit/Vendor/.tailscalekit-ios.stamp
FRAMEWORK_SOURCES := scripts/build-tailscalekit.sh
# Aegis Health's Go library: the plugins (fuel, reps, vitals), one module.
# Never in the same app or test process as the tailnet.
PLUGINS := Packages/AegisHealth/Vendor/AegisPluginsGo.xcframework
PLUGINS_STAMP := Packages/AegisHealth/Vendor/.plugins.stamp
GO_MODULE := Packages/AegisHealth/Go
PLUGINS_SOURCES := scripts/build-plugins.sh $(GO_MODULE)/go.mod $(GO_MODULE)/go.sum $(wildcard $(GO_MODULE)/*.go)
# The reference foods Aegis Health ships (fuel's read-only copy of USDA
# FoodData Central): built once by `make foods-db`, never committed.
FOODS_DB := Packages/AegisHealth/Vendor/foods.db
DERIVED := build
APP := $(DERIVED)/Build/Products/Release/Aegis.app
# Where `make install` puts the Mac app: /Applications when this account
# may write there, else the Applications folder in your home (a Mac that
# is managed, or an account that is not an administrator).
INSTALL_DIR ?= $(shell [ -w /Applications ] && echo /Applications || echo "$(HOME)/Applications")

# The newest release tag, so About Aegis shows what this build is based on.
VERSION ?= $(shell git tag --list 'v*' --sort=-v:refname 2>/dev/null | head -n 1 | sed 's/^v//')
ifeq ($(strip $(VERSION)),)
VERSION := 0.0.0
endif
BUILD_NUMBER ?= $(shell git rev-list --count HEAD 2>/dev/null || echo 1)

# Who signs the Mac app. A stable identity makes every build the same app
# to macOS, so it stops asking for the microphone after each rebuild. In
# order (scripts/signing.sh): a Developer ID Application certificate (paid
# Apple Developer membership; trusted by other Macs, can be notarized), an
# Apple Development certificate (Xcode > Settings > Accounts), the local
# one `make signing-identity` creates, else none ("sign to run locally", a
# new identity per build). `make signing-status` shows which one applies.
# SIGN_IDENTITY="Name" picks one; SIGN_IDENTITY=- forces the last.
SIGN_NAME ?= Aegis Local Signing
SIGN_IDENTITY ?= $(shell ./scripts/signing.sh identity "$(SIGN_NAME)" 2>/dev/null)
ifeq ($(strip $(SIGN_IDENTITY)),-)
SIGN_IDENTITY :=
endif

# Where `make dist` puts the notarized zip, and the name the notary
# credentials are saved under in your keychain (`make notary-login`).
DIST := dist
comma := ,
NOTARY_PROFILE ?= aegis-notary

# TAILNET=1 (default) links the embedded tailnet into the Mac app (Apple
# silicon, macOS 15.6) and the iPhone app (iOS 18.1), building the framework
# first when it is missing.
# TAILNET=0 builds the Mac app without it (universal, macOS 14) and does
# not build iPhone slices for the phone app.
# With TAILNET=1 a build fails when the finished app has no tailnet in it
# (scripts/check-tailnet.sh).
TAILNET ?= 1

ifeq ($(TAILNET),1)
ARCH_ARGS := ARCHS=arm64 MACOSX_DEPLOYMENT_TARGET=15.6 -destination 'platform=macOS,arch=arm64'
BUILD_DEPS := $(FRAMEWORK_STAMP)
IOS_BUILD_DEPS := $(FRAMEWORK_IOS_STAMP)
else
ARCH_ARGS := ARCHS="arm64 x86_64"
BUILD_DEPS := no-framework
IOS_BUILD_DEPS :=
endif

.DEFAULT_GOAL := build
.PHONY: ios-sim foods-db help deps signing-identity signing-status notary-login dist dmg release-upload release tailnet tailnet-ios plugins no-framework project ios-spec ios-project ios-build ios-unsigned ios-install ios-archive ios-ipa testflight build sign run install unquarantine test update clean clean-all

help: ## Show this list
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  make %-15s %s\n", $$1, $$2}'
	@echo
	@echo "  make                    the same as make build"
	@echo "  TAILNET=0 make build    build without the embedded tailnet (universal, macOS 14)"
	@echo "  VERSION=1.2.3 make build    set the version shown in About Aegis (now: $(VERSION))"

deps: ## Install XcodeGen and Go with Homebrew
	brew install xcodegen go

signing-identity: ## Create a local signing identity, once (only without an Apple certificate)
	./scripts/make-signing-identity.sh

signing-status: ## Show the signing certificates on this Mac and which ones are used
	@./scripts/signing.sh status "$(SIGN_NAME)" "$(NOTARY_PROFILE)"
	@if [ -n "$(PINNED_TEAM)" ]; then echo "The team is set by hand: $(PINNED_TEAM)."; fi

# Saves what Apple's notary service needs in your keychain, once. It asks
# for your Apple ID and an app-specific password (appleid.apple.com >
# Sign-In and Security > App-Specific Passwords), not your account password.
notary-login: ## Save notary credentials in your keychain, once (for make dist)
	@if [ -n "$(TEAM)" ]; then \
		xcrun notarytool store-credentials "$(NOTARY_PROFILE)" --team-id "$(TEAM)"; \
	else \
		xcrun notarytool store-credentials "$(NOTARY_PROFILE)"; \
	fi

tailnet: $(FRAMEWORK_STAMP) ## Build the tailnet framework for the Mac (about 5 minutes, once)

plugins: $(PLUGINS_STAMP) ## Build Aegis Health's Go library, the plugins (seconds once Go has its cache)

# Every slice at once, the Mac's for the tests: it takes seconds.
$(PLUGINS_STAMP): $(PLUGINS_SOURCES)
	./scripts/build-plugins.sh
	@touch $@

# One framework holds every slice, and building it replaces it. So once the
# iPhone slices have been built, a rebuild for the Mac keeps them.
$(FRAMEWORK_STAMP): $(FRAMEWORK_SOURCES)
	@if [ -f "$(FRAMEWORK_IOS_STAMP)" ] || ls -d $(FRAMEWORK)/ios-* >/dev/null 2>&1; then \
		$(MAKE) --no-print-directory tailnet-ios; \
	else \
		PLATFORMS="macos" ./scripts/build-tailscalekit.sh && touch $@; \
	fi

# A framework that already has the iPhone slices and is newer than what it
# is built from is used as it is (a checkout from before this stamp existed).
$(FRAMEWORK_IOS_STAMP): $(FRAMEWORK_SOURCES)
	@newer=1; for f in $(FRAMEWORK_SOURCES); do [ "$(FRAMEWORK_STAMP)" -nt "$$f" ] || newer=0; done; \
	if ls -d $(FRAMEWORK)/ios-* >/dev/null 2>&1 && [ "$$newer" = 1 ]; then \
		touch $@; \
	else \
		$(MAKE) --no-print-directory tailnet-ios; \
	fi

# The package links the framework whenever it is present, so a build
# without the tailnet has to move it out of the way first.
no-framework:
	@if [ -d "$(FRAMEWORK)" ]; then \
		echo "error: $(FRAMEWORK) is present, so the tailnet would be linked."; \
		echo "       Run 'make clean-all' first, or build with TAILNET=1."; \
		exit 1; \
	fi

project: ## Generate Aegis.xcodeproj from project.yml
	@command -v xcodegen >/dev/null || { echo "error: XcodeGen is missing (make deps)"; exit 1; }
	@xcodebuild -version >/dev/null 2>&1 || { echo "error: Xcode is required, not only the Command Line Tools (looked in $(XCODE_APP))"; exit 1; }
	@# Keep the phone settings (bundle prefix, team) when they exist, so a
	@# Mac build does not undo `make ios-project`.
	@if [ -f project.local.yml ]; then xcodegen generate --spec project.local.yml; else xcodegen generate; fi

# The iPhone app has to be signed for your own Apple account, under a
# bundle identifier nobody else has registered. This writes your team and
# prefix to project.local.yml (not tracked), generates the project from it
# and opens Xcode; the Mac app's identifier is left alone.
#   make ios-project IOS_BUNDLE_PREFIX=com.yourname.aegis [TEAM=ABCDE12345]
IOS_BUNDLE_PREFIX ?=
# Your team id, in order: TEAM=... on the command line (kept from then on
# in project.local.yml), a TEAM environment variable (not kept), the one
# kept in project.local.yml, else what scripts/signing.sh finds in the
# keychain (the Developer ID certificate's team, else an Apple Development
# certificate's).
ifeq ($(origin TEAM),command line)
PINNED_TEAM := $(TEAM)
else ifeq ($(origin TEAM),environment)
PINNED_TEAM :=
else
PINNED_TEAM := $(shell sed -n 's/^ *AEGIS_PINNED_TEAM: *//p' project.local.yml 2>/dev/null | head -n 1)
TEAM := $(PINNED_TEAM)
ifeq ($(strip $(TEAM)),)
TEAM := $(shell ./scripts/signing.sh team 2>/dev/null)
endif
endif
ios-project: ios-spec ## Set up and open the project for your iPhone (IOS_BUNDLE_PREFIX=com.you.aegis)
	@echo "Opening Xcode: scheme AegisIOS, destination your phone, then Run."
	open Aegis.xcodeproj

# Writes project.local.yml and generates the project from it.
ios-spec:
	@command -v xcodegen >/dev/null || { echo "error: XcodeGen is missing (make deps)"; exit 1; }
	@if [ -z "$(IOS_BUNDLE_PREFIX)" ] && [ ! -f project.local.yml ]; then \
		echo "error: say which bundle prefix is yours, for example:"; \
		echo "       make ios-project IOS_BUNDLE_PREFIX=com.yourname.aegis"; exit 1; fi
	@# Written again every time, so the team and the tailnet's iOS version
	@# follow what is on this Mac now. The prefix is kept from last time.
	@prefix="$(IOS_BUNDLE_PREFIX)"; \
	if [ -z "$$prefix" ]; then prefix="$$(sed -n 's/^ *AEGIS_IOS_BUNDLE_PREFIX: *//p' project.local.yml | head -n 1)"; fi; \
	if [ -z "$$prefix" ]; then echo "error: project.local.yml has no prefix; pass IOS_BUNDLE_PREFIX=..."; exit 1; fi; \
	{ echo "# Written by make ios-project. Not tracked."; \
	  echo "include:"; echo "  - project.yml"; \
	  echo "settings:"; echo "  base:"; \
	  echo "    AEGIS_IOS_BUNDLE_PREFIX: $$prefix"; \
	  if [ -n "$(PINNED_TEAM)" ]; then echo "    AEGIS_PINNED_TEAM: $(PINNED_TEAM)"; fi; \
	  if ls -d $(FRAMEWORK)/ios-* >/dev/null 2>&1; then echo "    IPHONEOS_DEPLOYMENT_TARGET: \"18.1\""; fi; \
	  if [ -n "$(TEAM)" ]; then \
	    echo "targets:"; \
	    for target in AegisIOS AegisWatch AegisWidgets AegisHealthIOS AegisHealthWatch AegisHealthWidgets; do \
	      echo "  $$target:"; echo "    settings:"; echo "      base:"; \
	      echo "        DEVELOPMENT_TEAM: $(TEAM)"; \
	    done; \
	  fi; \
	} > project.local.yml; \
	if [ -n "$(TEAM)" ]; then echo "Signing team: $(TEAM)"; \
	else echo "No team found yet: pick it once in Xcode (Signing & Capabilities), Run, then run this again to keep it."; fi
	xcodegen generate --spec project.local.yml

# Build and install on the phone from here, without Xcode's window. The
# first install still goes through Xcode once (make ios-project): that is
# where your Apple ID, the team and the phone's Developer Mode get set up.
IOS_DERIVED := build-ios
IOS_APP := $(IOS_DERIVED)/Build/Products/Release-iphoneos/Aegis.app
# Which devices to install on. Left empty: every iPhone and iPad this Mac
# can reach right now, cabled ones first. Otherwise identifiers or names as
# `xcrun devicectl list devices` shows them, separated by commas; a name is
# matched loosely (case, straight or curly apostrophes and a trailing
# "(1234)" do not matter, and part of a name is enough when only one device
# has it). Exported, so the recipe reads it from the environment and no
# quote in a name reaches the shell as syntax.
DEVICE ?=
export DEVICE

ios-build: $(IOS_BUILD_DEPS) ios-spec ## Build the iPhone app with the tailnet (signed for your team)
	@if ! grep -q DEVELOPMENT_TEAM project.local.yml; then \
		echo "error: no signing team yet. Run 'make ios-project' and Run once from Xcode,"; \
		echo "       or pass TEAM=<your team id>."; exit 1; fi
	set -o pipefail; xcodebuild build -project Aegis.xcodeproj -scheme AegisIOS -configuration Release \
		-destination 'generic/platform=iOS' -derivedDataPath $(IOS_DERIVED) -allowProvisioningUpdates \
		MARKETING_VERSION="$(VERSION)" CURRENT_PROJECT_VERSION="$(BUILD_NUMBER)" \
		-quiet
	@if [ "$(TAILNET)" = 1 ]; then ./scripts/check-tailnet.sh "$(IOS_APP)"; fi
	@echo "Built $(IOS_APP) ($(VERSION), build $(BUILD_NUMBER))"

# The iPhone app for the simulator, unsigned, with the same tailnet
# (the framework's ios-sim slice), for checks no device is needed for: `make ios-sim`, then `xcrun simctl install booted $(IOS_SIM_APP)`.
IOS_SIM_APP := $(IOS_DERIVED)/Build/Products/Release-iphonesimulator/Aegis.app

ios-sim: $(IOS_BUILD_DEPS) ios-spec ## Build the iPhone app for the simulator
	set -o pipefail; xcodebuild build -project Aegis.xcodeproj -scheme AegisIOS -configuration Release \
		-destination 'generic/platform=iOS Simulator' -derivedDataPath $(IOS_DERIVED) \
		CODE_SIGNING_ALLOWED=NO \
		MARKETING_VERSION="$(VERSION)" CURRENT_PROJECT_VERSION="$(BUILD_NUMBER)" \
		-quiet
	@if [ "$(TAILNET)" = 1 ]; then ./scripts/check-tailnet.sh "$(IOS_SIM_APP)"; fi
	@echo "Built $(IOS_SIM_APP) ($(VERSION), build $(BUILD_NUMBER))"

ios-unsigned: $(IOS_BUILD_DEPS) ios-spec ## Build the iPhone app for the iPhone, unsigned (a check: it cannot be installed)
	set -o pipefail; xcodebuild build -project Aegis.xcodeproj -scheme AegisIOS -configuration Release \
		-destination 'generic/platform=iOS' -derivedDataPath $(IOS_DERIVED) \
		CODE_SIGNING_ALLOWED=NO \
		MARKETING_VERSION="$(VERSION)" CURRENT_PROJECT_VERSION="$(BUILD_NUMBER)" \
		-quiet
	@if [ "$(TAILNET)" = 1 ]; then ./scripts/check-tailnet.sh "$(IOS_APP)"; fi
	@echo "Built $(IOS_APP) ($(VERSION), build $(BUILD_NUMBER))"

ios-install: ios-build ## Build, then install on every connected iPhone and iPad (DEVICE="name or id[,...]")
	@# Never install an app without the tailnet in it.
	@if [ "$(TAILNET)" = 1 ]; then ./scripts/check-tailnet.sh "$(IOS_APP)" >/dev/null; fi
	@list="$$(mktemp)"; targets="$$(mktemp)"; trap 'rm -f "$$list" "$$targets"' EXIT; \
	xcrun devicectl list devices --json-output "$$list" >/dev/null 2>&1 || true; \
	if ! /usr/bin/python3 scripts/pick-ios-device.py "$$list" "$$DEVICE" > "$$targets"; then \
		echo "       make ios-install DEVICE=\"a name or identifier from the list\""; exit 1; fi; \
	if [ ! -s "$$targets" ]; then \
		echo "error: no iPhone or iPad to install on (simulators do not count). Connect and unlock one; this Mac sees:"; \
		xcrun devicectl list devices || true; exit 1; fi; \
	failed=""; count=0; \
	while IFS="$$(printf '\t')" read -r id name; do \
		count=$$((count + 1)); \
		echo "Installing on $$name ($$id)"; \
		if ! xcrun devicectl device install app --device "$$id" "$(IOS_APP)" </dev/null; then \
			failed="$$failed\n  $$name ($$id)"; fi; \
	done < "$$targets"; \
	if [ -n "$$failed" ]; then \
		printf 'error: the install failed on:%b\n' "$$failed"; \
		echo "       A device that has never run a build from this Mac needs one Run from Xcode first"; \
		echo "       (make ios-project, pick the device, Run): that registers it for signing."; \
		exit 1; fi; \
	echo "Installed on $$count device(s). Open Aegis there."

# Aegis Health, the app that needs no server: the plugins are inside it, so
# it wants their library (make plugins) and the reference foods.
HEALTH_SIM_APP := $(IOS_DERIVED)/Build/Products/Release-iphonesimulator/Aegis Health.app
HEALTH_APP := $(IOS_DERIVED)/Build/Products/Release-iphoneos/Aegis Health.app
# health-app <destination> <built app> <settings>
define health-app
	set -o pipefail; xcodebuild build -project Aegis.xcodeproj -scheme AegisHealthIOS -configuration Release \
		-destination 'generic/platform=$(1)' -derivedDataPath $(IOS_DERIVED) $(3) \
		MARKETING_VERSION="$(VERSION)" CURRENT_PROJECT_VERSION="$(BUILD_NUMBER)" \
		-quiet
	@./scripts/check-tailnet.sh --health "$(2)"
	@test -f "$(2)/foods.db" || { echo "error: $(2) has no foods.db. Run make foods-db, then build again."; exit 1; }
	@echo "Built $(2) ($(VERSION), build $(BUILD_NUMBER))"
endef

.PHONY: health-sim health-unsigned health-build
# Signed to run locally, which needs no account, so that Apple Health and the
# App Group work in the simulator.
health-sim: $(PLUGINS_STAMP) ios-spec ## Build Aegis Health for the simulator
	$(call health-app,iOS Simulator,$(HEALTH_SIM_APP),CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=)

health-unsigned: $(PLUGINS_STAMP) ios-spec ## Build Aegis Health for the iPhone, unsigned (a check: it cannot be installed)
	$(call health-app,iOS,$(HEALTH_APP),CODE_SIGNING_ALLOWED=NO)

# The first signed build registers the app's identifiers and App Group in
# your Apple developer account (-allowProvisioningUpdates). A shell that
# cannot reach Xcode's sign-in (ssh) passes an App Store Connect API key, as
# for TestFlight: ASC_KEY_PATH, ASC_KEY_ID and ASC_ISSUER_ID.
HEALTH_AUTH = $(if $(ASC_KEY_PATH),-authenticationKeyPath "$(abspath $(ASC_KEY_PATH))" -authenticationKeyID "$(ASC_KEY_ID)" -authenticationKeyIssuerID "$(ASC_ISSUER_ID)")
health-build: $(PLUGINS_STAMP) ios-spec ## Build Aegis Health for the iPhone, signed for your team
	@if ! grep -q DEVELOPMENT_TEAM project.local.yml; then \
		echo "error: no signing team yet. Pass TEAM=<your team id>."; exit 1; fi
	@if [ -n "$(ASC_KEY_PATH)$(ASC_KEY_ID)$(ASC_ISSUER_ID)" ]; then \
		if [ -z "$(ASC_KEY_PATH)" ] || [ -z "$(ASC_KEY_ID)" ] || [ -z "$(ASC_ISSUER_ID)" ]; then \
			echo "error: ASC_KEY_PATH, ASC_KEY_ID and ASC_ISSUER_ID go together"; exit 1; fi; \
		[ -f "$(ASC_KEY_PATH)" ] || { echo "error: there is no key at $(ASC_KEY_PATH)"; exit 1; }; fi
	$(call health-app,iOS,$(HEALTH_APP),-allowProvisioningUpdates $(HEALTH_AUTH))

foods-db: ## Build the reference foods file Aegis Health ships, once (downloads about 18 MB from USDA; FOOD_ZIPS=dir uses zips already here)
	./scripts/build-foods-db.sh

# TestFlight and the App Store take the same signed archive of the iPhone
# app (the watch app and the widgets are inside it). Once per app, someone
# makes the app record in App Store Connect; docs/app-store.md has the steps.
# A build number can be used once per version: another upload from the same
# commit needs BUILD_NUMBER=... set higher by hand.
IOS_ARCHIVE := $(IOS_DERIVED)/testflight/Aegis-$(VERSION)-$(BUILD_NUMBER).xcarchive
IOS_ARCHIVED_APP := $(IOS_ARCHIVE)/Products/Applications/Aegis.app
IOS_EXPORT := $(IOS_DERIVED)/testflight/Aegis-$(VERSION)-$(BUILD_NUMBER)

ios-archive: $(IOS_BUILD_DEPS) ios-spec ## Archive the iPhone app for TestFlight (sends nothing)
	@if [ "$(TAILNET)" != 1 ]; then echo "error: a TestFlight build needs the tailnet (TAILNET=1)."; exit 1; fi
	@if ! grep -q DEVELOPMENT_TEAM project.local.yml; then \
		echo "error: no signing team yet. Pass TEAM=<your team id>."; exit 1; fi
	@if [ -n "$$(git status --porcelain)" ]; then \
		echo "error: there are uncommitted changes. A TestFlight build is made from a commit."; exit 1; fi
	set -o pipefail; xcodebuild archive -project Aegis.xcodeproj -scheme AegisIOS -configuration Release \
		-destination 'generic/platform=iOS' -derivedDataPath $(IOS_DERIVED) -archivePath "$(IOS_ARCHIVE)" \
		-allowProvisioningUpdates \
		MARKETING_VERSION="$(VERSION)" CURRENT_PROJECT_VERSION="$(BUILD_NUMBER)" \
		-quiet
	./scripts/check-tailnet.sh "$(IOS_ARCHIVED_APP)"
	@echo "Archived $(IOS_ARCHIVE)"

ios-ipa: ios-archive ## Sign the archive for the App Store and keep the .ipa here (sends nothing)
	./scripts/export-ios-archive.sh export "$(IOS_ARCHIVE)" "$(TEAM)" "$(IOS_EXPORT)"
	@echo "Wrote $(IOS_EXPORT)"

# Aegis Health, the same way: its own app record, no tailnet inside.
HEALTH_ARCHIVE := $(IOS_DERIVED)/testflight/AegisHealth-$(VERSION)-$(BUILD_NUMBER).xcarchive
HEALTH_ARCHIVED_APP := $(HEALTH_ARCHIVE)/Products/Applications/Aegis Health.app
HEALTH_EXPORT := $(IOS_DERIVED)/testflight/AegisHealth-$(VERSION)-$(BUILD_NUMBER)

.PHONY: health-archive health-ipa health-testflight
health-archive: $(PLUGINS_STAMP) ios-spec ## Archive Aegis Health for TestFlight (sends nothing)
	@if ! grep -q DEVELOPMENT_TEAM project.local.yml; then \
		echo "error: no signing team yet. Pass TEAM=<your team id>."; exit 1; fi
	@if [ -n "$$(git status --porcelain)" ]; then \
		echo "error: there are uncommitted changes. A TestFlight build is made from a commit."; exit 1; fi
	set -o pipefail; xcodebuild archive -project Aegis.xcodeproj -scheme AegisHealthIOS -configuration Release \
		-destination 'generic/platform=iOS' -derivedDataPath $(IOS_DERIVED) -archivePath "$(HEALTH_ARCHIVE)" \
		-allowProvisioningUpdates $(HEALTH_AUTH) \
		MARKETING_VERSION="$(VERSION)" CURRENT_PROJECT_VERSION="$(BUILD_NUMBER)" \
		-quiet
	./scripts/check-tailnet.sh --health "$(HEALTH_ARCHIVED_APP)"
	@test -f "$(HEALTH_ARCHIVED_APP)/foods.db" || { echo "error: the archive has no foods.db. Run make foods-db, then archive again."; exit 1; }
	@echo "Archived $(HEALTH_ARCHIVE)"

health-ipa: health-archive ## Sign the Aegis Health archive for the App Store and keep the .ipa here (sends nothing)
	PROFILE_LABEL="Aegis Health App Store" ./scripts/export-ios-archive.sh export "$(HEALTH_ARCHIVE)" "$(TEAM)" "$(HEALTH_EXPORT)"
	@echo "Wrote $(HEALTH_EXPORT)"

# TestFlight builds come from main only: checked before the archive, so a
# feature branch fails at once (make ios-ipa and make health-ipa work from
# any commit).
.PHONY: testflight-from-main
testflight-from-main:
	@git fetch --quiet origin main
	@if [ "$$(git rev-parse HEAD)" != "$$(git rev-parse origin/main)" ]; then \
		echo "error: this checkout is not at origin/main. TestFlight builds are made from main only."; exit 1; fi

testflight: testflight-from-main ios-archive ## Archive the iPhone app from main and send it to TestFlight
	./scripts/export-ios-archive.sh upload "$(IOS_ARCHIVE)" "$(TEAM)" "$(IOS_EXPORT)"
	@echo "Sent $(VERSION) build $(BUILD_NUMBER). App Store Connect processes it before testers see it."

health-testflight: testflight-from-main health-archive ## Archive Aegis Health from main and send it to TestFlight
	PROFILE_LABEL="Aegis Health App Store" ./scripts/export-ios-archive.sh upload "$(HEALTH_ARCHIVE)" "$(TEAM)" "$(HEALTH_EXPORT)"
	@echo "Sent Aegis Health $(VERSION) build $(BUILD_NUMBER). App Store Connect processes it before testers see it."

tailnet-ios: ## Build the tailnet framework for Mac and iPhone (the phone app then needs iOS 18.1)
	PLATFORMS="macos ios ios-sim" ./scripts/build-tailscalekit.sh
	@touch $(FRAMEWORK_STAMP) $(FRAMEWORK_IOS_STAMP)

build: $(BUILD_DEPS) project ## Build the Mac app in Release
	set -o pipefail; xcodebuild build -project Aegis.xcodeproj -scheme AegisMac -configuration Release \
		-derivedDataPath $(DERIVED) $(ARCH_ARGS) ONLY_ACTIVE_ARCH=NO \
		MARKETING_VERSION="$(VERSION)" CURRENT_PROJECT_VERSION="$(BUILD_NUMBER)" \
		-quiet
	@if [ "$(TAILNET)" = 1 ]; then ./scripts/check-tailnet.sh "$(APP)"; fi
	@xattr -dr com.apple.quarantine "$(APP)" 2>/dev/null || true
	@$(MAKE) --no-print-directory sign
	@codesign --verify --deep --strict "$(APP)" || echo "warning: codesign could not verify the app; it may still run (a local identity is not a trusted one)"
	@echo "Built $(APP) ($(VERSION), build $(BUILD_NUMBER))"

# Xcode signs the build to run locally. With a stable identity the app is
# signed again with it (scripts/sign-mac-app.sh): the code inside first,
# then the app with its entitlements and the hardened runtime.
sign:
	@if [ -z "$(SIGN_IDENTITY)" ]; then \
		echo "Signed to run locally. 'make signing-status' shows how to get a stable identity."; \
	else \
		./scripts/sign-mac-app.sh "$(APP)" "$(SIGN_IDENTITY)"; \
	fi

# A build for other Macs: signed with your Developer ID and a secure
# timestamp, accepted by Apple's notary service, with the ticket stapled
# to the app. It opens without a warning and without clearing the download
# flag. Needs a paid Apple Developer membership, a Developer ID Application
# certificate in the keychain, and `make notary-login` once.
dist: build ## Build, sign with Developer ID and notarize: dist/Aegis-<version>-macos.zip
	@case "$(SIGN_IDENTITY)" in \
		"Developer ID Application: "*) ;; \
		"") false ;; \
		*[!0-9A-Fa-f]*) false ;; \
		*) ;; \
	esac || { echo "error: make dist needs a Developer ID Application certificate."; \
		   echo "       This Mac would sign as: $(if $(strip $(SIGN_IDENTITY)),$(SIGN_IDENTITY),nothing (run locally))"; \
		   echo "       Create one in Xcode > Settings > Accounts > Manage Certificates > +,"; \
		   echo "       then check with 'make signing-status'."; exit 1; }
	./scripts/sign-mac-app.sh "$(APP)" "$(SIGN_IDENTITY)" --timestamp
	NOTARY_PROFILE="$(NOTARY_PROFILE)" ./scripts/notarize-mac-app.sh "$(APP)" "$(VERSION)" "$(DIST)"

# The same app in a disk image to hand to someone: drag to Applications,
# with a Read Me that explains demo mode. The image is signed, notarized
# and stapled too, so it opens without a warning.
dmg: dist ## dist, then a notarized disk image with a Read Me: dist/Aegis-<version>-macos.dmg
	NOTARY_PROFILE="$(NOTARY_PROFILE)" ./scripts/make-dmg.sh "$(APP)" "$(VERSION)" "$(SIGN_IDENTITY)" "$(DIST)"

# Attaches the notarized zip and disk image in dist/ to the GitHub release
# for this version (the release must exist: v$(VERSION)). Needs the GitHub
# CLI, signed in (`brew install gh`, `gh auth login`). Files already on the
# release under the same names are replaced.
release-upload: ## Attach dist/'s notarized zip and disk image to the GitHub release v<version>
	@command -v gh >/dev/null || { echo "error: the GitHub CLI is missing (brew install gh, then gh auth login)"; exit 1; }
	@for f in "$(DIST)/Aegis-$(VERSION)-macos.dmg" "$(DIST)/Aegis-$(VERSION)-macos.zip"; do \
		test -f "$$f" || { echo "error: $$f is missing. Run 'make dmg' first (it makes both)."; exit 1; }; \
	done
	@if [ "$$(git rev-parse HEAD 2>/dev/null)" != "$$(git rev-parse "v$(VERSION)^{commit}" 2>/dev/null)" ]; then \
		echo "warning: this checkout is not at the tag v$(VERSION); the files in $(DIST)/ may be from other code."; fi
	gh release upload "v$(VERSION)" --clobber \
		"$(DIST)/Aegis-$(VERSION)-macos.dmg" "$(DIST)/Aegis-$(VERSION)-macos.dmg.sha256" \
		"$(DIST)/Aegis-$(VERSION)-macos.zip" "$(DIST)/Aegis-$(VERSION)-macos.zip.sha256"
	@echo "Attached to v$(VERSION)."

# The whole release from this Mac, where the signing certificate is:
#   make release VERSION=1.2.3
# builds, notarizes and makes the disk image for that version, and only
# when that has worked tags the commit, pushes the tag and publishes the
# GitHub release with the notes in docs/releases/<version>.md and the four
# files. Needs the GitHub CLI, signed in. PRERELEASE=0 publishes it as a
# full release.
PRERELEASE ?= 1
RELEASE_NOTES = docs/releases/$(VERSION).md
release: ## Build, notarize, tag and publish a GitHub release (VERSION=1.2.3)
	@if [ "$(origin VERSION)" != "command line" ]; then \
		echo "error: say which version, for example: make release VERSION=1.2.3"; exit 1; fi
	@command -v gh >/dev/null || { echo "error: the GitHub CLI is missing (brew install gh, then gh auth login)"; exit 1; }
	@gh auth status >/dev/null 2>&1 || { echo "error: the GitHub CLI is not signed in (gh auth login)"; exit 1; }
	@test -f "$(RELEASE_NOTES)" || { echo "error: write the notes first: $(RELEASE_NOTES)"; exit 1; }
	@if [ -n "$$(git status --porcelain)" ]; then \
		echo "error: there are uncommitted changes. A release is built from a commit."; exit 1; fi
	@git fetch --quiet origin main
	@if [ "$$(git rev-parse HEAD)" != "$$(git rev-parse origin/main)" ]; then \
		echo "error: this checkout is not at origin/main (git pull, or push your commits first)."; exit 1; fi
	@if git rev-parse -q --verify "refs/tags/v$(VERSION)" >/dev/null \
		&& [ "$$(git rev-parse "v$(VERSION)^{commit}")" != "$$(git rev-parse HEAD)" ]; then \
		echo "error: the tag v$(VERSION) already exists on another commit."; exit 1; fi
	@if gh release view "v$(VERSION)" >/dev/null 2>&1; then \
		echo "error: the release v$(VERSION) already exists. 'make release-upload' replaces its files."; exit 1; fi
	$(MAKE) --no-print-directory dmg VERSION="$(VERSION)"
	@git rev-parse -q --verify "refs/tags/v$(VERSION)" >/dev/null || git tag "v$(VERSION)"
	git push origin "v$(VERSION)"
	gh release create "v$(VERSION)" --verify-tag $(if $(filter 1,$(PRERELEASE)),--prerelease,) \
		--title "Aegis $(VERSION) (macOS$(if $(filter 1,$(PRERELEASE)),$(comma) pre-release,))" \
		--notes-file "$(RELEASE_NOTES)" \
		"$(DIST)/Aegis-$(VERSION)-macos.dmg" "$(DIST)/Aegis-$(VERSION)-macos.dmg.sha256" \
		"$(DIST)/Aegis-$(VERSION)-macos.zip" "$(DIST)/Aegis-$(VERSION)-macos.zip.sha256"
	@echo "Released v$(VERSION)."

run: build ## Build, then open the app
	open "$(APP)"

install: build ## Build, then copy the Mac app to Applications (INSTALL_DIR=...)
	@if [ "$(TAILNET)" = 1 ]; then ./scripts/check-tailnet.sh "$(APP)" >/dev/null; fi
	@if [ "$(TAILNET)" = 1 ] && [ ! -f "$(APP)/Contents/Resources/foods.db" ]; then \
		echo "error: $(APP) has no foods.db. Run make foods-db, then make install again."; exit 1; fi
	@# Match only a running Mac app (Aegis.app/Contents/MacOS/Aegis). iOS and
	@# watchOS copies in a simulator run as Aegis.app/Aegis and do not block.
	@if pgrep -f 'Aegis\.app/Contents/MacOS/Aegis( |$$)' >/dev/null; then echo "error: quit Aegis first"; exit 1; fi
	@mkdir -p "$(INSTALL_DIR)"
	@# Never copy over an installed app: macOS (App Management, since 13)
	@# refuses writes inside a signed app bundle from a terminal that lacks
	@# that permission, and ditto then fails on every file with "Operation
	@# not permitted". Move the old bundle aside under a name that is not an
	@# app, install a fresh copy, then delete the old one.
	@old="$(INSTALL_DIR)/.Aegis-old-$$$$"; \
	if [ -e "$(INSTALL_DIR)/Aegis.app" ]; then \
		mv "$(INSTALL_DIR)/Aegis.app" "$$old" 2>/dev/null \
			|| rm -rf "$(INSTALL_DIR)/Aegis.app" 2>/dev/null \
			|| { echo "error: cannot replace $(INSTALL_DIR)/Aegis.app. Move it to the Trash in Finder, or allow your terminal under System Settings > Privacy & Security > App Management, then run make install again."; exit 1; }; \
	fi; \
	ditto "$(APP)" "$(INSTALL_DIR)/Aegis.app" || { \
		rm -rf "$(INSTALL_DIR)/Aegis.app" 2>/dev/null; \
		[ -e "$$old" ] && mv "$$old" "$(INSTALL_DIR)/Aegis.app" 2>/dev/null; \
		echo "error: copy failed; the previous app was put back"; exit 1; }; \
	if [ -e "$$old" ]; then \
		rm -rf "$$old" 2>/dev/null || mv "$$old" "$(HOME)/.Trash/Aegis-old-$$$$.app" 2>/dev/null \
			|| echo "warning: could not delete the previous app at $$old"; \
	fi
	@xattr -dr com.apple.quarantine "$(INSTALL_DIR)/Aegis.app" 2>/dev/null || true
	@echo "Installed $(INSTALL_DIR)/Aegis.app"

# For a release downloaded from GitHub, which macOS blocks until the
# download flag is cleared: make unquarantine DOWNLOADED=~/Downloads/Aegis.app
DOWNLOADED ?= $(HOME)/Downloads/Aegis.app
unquarantine: ## Clear the download flag on a downloaded Aegis.app (DOWNLOADED=...)
	@test -d "$(DOWNLOADED)" || { echo "error: no app at $(DOWNLOADED)"; exit 1; }
	xattr -dr com.apple.quarantine "$(DOWNLOADED)"
	@echo "Cleared the download flag on $(DOWNLOADED)"

# Each package is a test process of its own, so the two Go libraries (the
# tailnet in AegisKit, the plugins in AegisHealth) never share one.
PACKAGES := AegisShared AegisKit AegisHealth
.PHONY: test-go $(PACKAGES:%=test-%)
$(PACKAGES:%=test-%): test-%:
	swift test --package-path Packages/$*
test-AegisHealth: $(PLUGINS_STAMP)

test-go: ## Run the Go tests of Aegis Health's library
	cd $(GO_MODULE) && GOWORK=off GOPRIVATE='github.com/jefflaplante/*' go test ./...

test: ## Run the package tests
	@$(MAKE) --no-print-directory -j4 $(PACKAGES:%=test-%) test-go

update: ## Pull main, then build and open
	git pull --ff-only
	$(MAKE) run

clean: ## Remove build output (keeps the tailnet framework)
	rm -rf $(DERIVED) $(IOS_DERIVED) $(DIST) Aegis.xcodeproj $(PACKAGES:%=Packages/%/.build)

clean-all: clean ## Also remove the Go libraries and the reference foods
	rm -rf Packages/AegisKit/Vendor Packages/AegisHealth/Vendor
