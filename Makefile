.PHONY: build release test dev run-agent run-app bundle clean

build:
	swift build

release:
	swift build -c release

test:
	swift test

dev:
	./scripts/dev-app.sh

run-agent:
	swift run MenuBarAgent

run-app:
	swift run MainApp

bundle:
	./scripts/build_app.sh

clean:
	swift package clean
	rm -rf dist
