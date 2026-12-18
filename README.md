# MacBreeze

A lightweight, native macOS system cleaner and menu bar monitor written in **Swift 6** (AppKit + SwiftUI), structured around proven open-source macOS utility architectures (**Tencent/lemon-cleaner**, **exelban/stats**, and **alienator88/Pearcleaner**).

## Key Design Goals

- **Ultra-low idle memory**: 3-process isolation (`MenuBarAgent` ~12–25 MB idle, `MainApp` 0 MB when closed, `PrivilegedHelper` 0 MB idle with 30s auto-exit).
- **Modular open-source layout**: Clean `Apps/` + `Core/` + `Modules/` SwiftPM targets with per-module unit tests.
- **Community-editable rules**: Modular JSON cleanup rules under `Modules/JunkCleanKit/Resources/rules/` (`system.json`, `apps.json`, `browsers.json`) + local user overrides.
- **Zero subprocess polling**: Direct Mach (`host_processor_info`, `host_statistics64`), BSD (`getifaddrs`, `proc_pidinfo`), POSIX (`fts_open`), and IOKit (`AppleSMC`) APIs.

## Repository Structure

```text
├── Apps/
│   ├── MainApp/              # Process B: On-demand GUI app (App / ViewModels / Views)
│   ├── MenuBarAgent/         # Process A: Low-memory menu bar monitor (App / Controllers / Views)
│   └── PrivilegedHelper/     # Process C: On-demand root XPC daemon (30s idle exit)
├── Core/
│   ├── CoreKit/              # FastDirectoryWalker (fts_open), PathSafetyGuard, ByteFormatter
│   └── XPCKit/               # PrivilegedHelperProtocol & async XPC client
├── Modules/
│   ├── MonitorKit/           # Pluggable metric readers (CPU, Memory, Network, Disk, SMC, Processes)
│   └── JunkCleanKit/         # Rule-driven streaming scanner, safe cleaner & modular JSON rules
├── Tests/                    # Per-module XCTest suites (CoreKitTests, MonitorKitTests, JunkCleanKitTests)
├── docs/ARCHITECTURE.md      # Detailed architecture & memory design
├── scripts/build_app.sh      # Release .app bundle packaging script
└── Makefile                  # Common dev commands
```

## Quick Start

```bash
# Build all targets
make build

# Run per-module unit tests
make test

# Run the menu bar monitor agent
make run-agent

# Run the main cleaner window
make run-app

# Package dist/MacBreeze.app
make bundle
```

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for adding new JSON cleanup rules or Phase 2/3 feature modules, and [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for architectural details.
