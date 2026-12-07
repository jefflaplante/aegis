# Builds Aegis on this Mac, without waiting for a CI runner.
#
#   make            show the targets
#   make build      build the Mac app (with the tailnet when its framework is built)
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
DERIVED := build
APP := $(DERIVED)/Build/Products/Release/Aegis.app
INSTALL_DIR ?= /Applications

# The newest release tag, so About Aegis shows what this build is based on.
VERSION ?= $(shell git tag --list 'v*' --sort=-v:refname 2>/dev/null | head -n 1 | sed 's/^v//')
ifeq ($(strip $(VERSION)),)
VERSION := 0.0.0
endif
BUILD_NUMBER ?= $(shell git rev-list --count HEAD 2>/dev/null || echo 1)

# TAILNET=1 (default) links the embedded tailnet: Apple silicon, macOS 15.
# TAILNET=0 builds without it: universal, macOS 14.
TAILNET ?= 1

ifeq ($(TAILNET),1)
ARCH_ARGS := ARCHS=arm64 MACOSX_DEPLOYMENT_TARGET=15.0
BUILD_DEPS := $(FRAMEWORK_STAMP)
else
ARCH_ARGS := ARCHS="arm64 x86_64"
BUILD_DEPS := no-framework
endif

.DEFAULT_GOAL := help
.PHONY: help deps tailnet no-framework project build run install unquarantine test update clean clean-all

help: ## Show this list
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  make %-10s %s\n", $$1, $$2}'
	@echo
	@echo "  TAILNET=0 make build    build without the embedded tailnet (universal, macOS 14)"
	@echo "  VERSION=1.2.3 make build    set the version shown in About Aegis (now: $(VERSION))"

deps: ## Install XcodeGen and Go with Homebrew
	brew install xcodegen go

tailnet: $(FRAMEWORK_STAMP) ## Build the tailnet framework (about 5 minutes, once)

$(FRAMEWORK_STAMP): scripts/build-tailscalekit.sh
	PLATFORMS="macos" ./scripts/build-tailscalekit.sh
	@touch $@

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
	xcodegen generate

build: $(BUILD_DEPS) project ## Build the Mac app in Release
	set -o pipefail; xcodebuild build -project Aegis.xcodeproj -scheme AegisMac -configuration Release \
		-derivedDataPath $(DERIVED) $(ARCH_ARGS) ONLY_ACTIVE_ARCH=NO \
		MARKETING_VERSION="$(VERSION)" CURRENT_PROJECT_VERSION="$(BUILD_NUMBER)" \
		-quiet
	@xattr -dr com.apple.quarantine "$(APP)" 2>/dev/null || true
	@codesign --verify --deep --strict "$(APP)"
	@echo "Built $(APP) ($(VERSION), build $(BUILD_NUMBER))"

run: build ## Build, then open the app
	open "$(APP)"

install: build ## Build, then copy the app to /Applications (INSTALL_DIR=...)
	@if pgrep -x Aegis >/dev/null; then echo "error: quit Aegis first"; exit 1; fi
	ditto "$(APP)" "$(INSTALL_DIR)/Aegis.app"
	@xattr -dr com.apple.quarantine "$(INSTALL_DIR)/Aegis.app" 2>/dev/null || true
	@echo "Installed $(INSTALL_DIR)/Aegis.app"

# For a release downloaded from GitHub, which macOS blocks until the
# download flag is cleared: make unquarantine DOWNLOADED=~/Downloads/Aegis.app
DOWNLOADED ?= $(HOME)/Downloads/Aegis.app
unquarantine: ## Clear the download flag on a downloaded Aegis.app (DOWNLOADED=...)
	@test -d "$(DOWNLOADED)" || { echo "error: no app at $(DOWNLOADED)"; exit 1; }
	xattr -dr com.apple.quarantine "$(DOWNLOADED)"
	@echo "Cleared the download flag on $(DOWNLOADED)"

test: ## Run the package tests
	swift test --package-path Packages/AegisKit

update: ## Pull main, then build and open
	git pull --ff-only
	$(MAKE) run

clean: ## Remove build output (keeps the tailnet framework)
	rm -rf $(DERIVED) Aegis.xcodeproj Packages/AegisKit/.build

clean-all: clean ## Also remove the tailnet framework
	rm -rf Packages/AegisKit/Vendor
