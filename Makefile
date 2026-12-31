# Common tasks. Run `make help` for the list.
PACKAGE      := packages/SolonKit
PROJECT_DIR  := apps/macos
PROJECT      := $(PROJECT_DIR)/Solon.xcodeproj
DERIVED_DATA := build/DerivedData
SWIFT_DIRS   := $(PACKAGE) $(PROJECT_DIR)/Solon tools
# The command that runs Swift for lint. CI runs it in a Linux container.
LINT_SWIFT   ?= swift
# Extra xcodebuild settings, e.g. CODE_SIGNING_ALLOWED=NO in CI.
XCODEBUILD_FLAGS ?=

.PHONY: help project build run test format lint clean

help: ## Show this list
	@grep -E '^[a-z]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-8s %s\n", $$1, $$2}'

project: ## Generate the Xcode project from project.yml
	cd $(PROJECT_DIR) && xcodegen generate

build: project ## Build the app (Debug)
	xcodebuild -project $(PROJECT) -scheme Solon -configuration Debug \
		-destination 'platform=macOS,arch=arm64' -derivedDataPath $(DERIVED_DATA) $(XCODEBUILD_FLAGS) build

run: build ## Build and launch the app
	-pkill -x Solon
	open $(DERIVED_DATA)/Build/Products/Debug/Solon.app

test: ## Run the SolonKit tests
	swift test --package-path $(PACKAGE)

format: ## Format all Swift code in place
	swift format --in-place --recursive --parallel $(SWIFT_DIRS)

lint: ## Check formatting and style (what CI runs)
	$(LINT_SWIFT) format lint --strict --recursive --parallel $(SWIFT_DIRS)

clean: ## Remove build output
	rm -rf build $(PACKAGE)/.build
