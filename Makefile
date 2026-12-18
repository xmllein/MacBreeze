.PHONY: help build release test warnings dev run-agent run-app bundle dist cask clean

SHELL := /bin/bash
VERSION ?=

help:
	@echo "make build       Debug build of all targets"
	@echo "make test        Run all unit tests"
	@echo "make warnings    Build and list compiler warnings (same check as CI)"
	@echo "make dev         Build and run MenuBarAgent + MainApp from .build"
	@echo "make run-agent   Run the menu bar agent only"
	@echo "make run-app     Run the main window only"
	@echo "make bundle      Assemble and ad-hoc sign dist/MacBreeze.app"
	@echo "make dist        Release DMG/ZIP/SHA256SUMS (VERSION=v0.2.0, signing via env)"
	@echo "make cask        Regenerate Casks/macbreeze.rb from dist/SHA256SUMS.txt"
	@echo "make clean       Remove build products and dist/"

build:
	swift build

release:
	swift build -c release

test:
	swift test

warnings:
	set -o pipefail; swift build --build-tests 2>&1 | tee build.log
	./scripts/check-warnings.sh build.log

dev:
	./scripts/dev-app.sh

run-agent:
	swift run MenuBarAgent

run-app:
	swift run MainApp

bundle:
	./scripts/build_app.sh

dist:
	./scripts/release.sh $(VERSION)

cask:
	./scripts/update-homebrew-cask.sh $(VERSION)

clean:
	swift package clean
	rm -rf dist build.log
