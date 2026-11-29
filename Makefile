# SWAP — common developer tasks. Run `make help` for the list.

PROJECT     := ios/Swap.xcodeproj
SCHEME      := Swap
SIMULATOR   ?= iPhone 17 Pro
DESTINATION := platform=iOS Simulator,name=$(SIMULATOR)
CORE        := ios/Packages/SwapCore
DERIVED     := .build/DerivedData

.PHONY: help open test test-core eval-ai build test-ui clean

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[32m%-10s\033[0m %s\n", $$1, $$2}'

open: ## Open the Xcode project
	open $(PROJECT)

test-core: ## Run the SwapCore engine tests (fast, no simulator)
	cd $(CORE) && swift test

eval-ai: ## Run the on-device intelligence fixtures on macOS (no model calls)
	./scripts/eval-ai.sh

build: ## Build the iOS app for the simulator
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -destination '$(DESTINATION)' -derivedDataPath $(DERIVED) build

test-ui: ## Run the end-to-end UI flows in the simulator
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -destination '$(DESTINATION)' -derivedDataPath $(DERIVED) test

test: test-core build ## Run engine tests + simulator app build locally

clean: ## Remove build output
	rm -rf .build $(CORE)/.build
