# Rocram

Rocram is an iOS compatibility environment for Windows desktop software, built to
run **Roblox Player** and **Roblox Studio** on iPhone through an ARM64-native
translation stack (Wine + FEX-Emu + DXMT, one process), with its own shell for
installations, JIT, memory, performance, input, and diagnostics.

This repository is a fresh start. The original repository contained only this
README and the license.

## Read this first: what is realistic

| Goal | Status | Why |
|---|---|---|
| Roblox Player (official iOS app) | **Works today**, not part of Rocram | Roblox ships a native iOS app. It is the supported way to play Roblox on iPhone. |
| Roblox Player (Windows build under Rocram) | **Not currently supported** | Roblox Player protects itself with anti-cheat and Roblox restricts access from third-party emulators. WineHQ rates the Player "Garbage". No emulator can promise this will work. |
| Roblox Studio (Windows x64 under Rocram) | **Requires further investigation** | Studio is a Qt/C++ desktop app with a Direct3D renderer. The translation stack is proven for games on iOS, but Studio has never been verified on it. It also wants 3 GB RAM minimum and 8 GB recommended; an iPhone 13 Pro Max has 6 GB and a lower per-process limit. |
| Roblox Studio (macOS ARM64 build) | **Not currently supported** | It is a Mach-O app that needs macOS frameworks (AppKit and others). iOS does not provide them. |
| JIT activation (Built-in StikJIT / StikDebug) | **Technically possible, sideload only** | iOS allows executable JIT memory only for a debugger-attached process with `get-task-allow`. Rocram uses a bundled helper extension with StikJIT.framework, so StikDebug is not required. Not possible on the App Store. |
| Memory+ | **Technically possible as memory reduction** | It trims caches and reacts to memory pressure. It cannot add RAM or bypass iOS memory limits. |
| 30–40 FPS | **Not verified** | No benchmark has been run on an iPhone 13 Pro Max. See [performance feasibility](docs/performance-feasibility.md). |

Everything in the app reports the real state. If JIT is not active, the app
says so and does not launch anything. If the engine is not present, launch
returns an error and a log entry. No screen shows simulated FPS or memory data.

## Repository layout

```
docs/                       Research deliverables and architecture decisions
RocramCore/                 Platform-independent Swift package (API client, PE/ZIP
                            readers, settings, logs, compatibility rules, math)
RocramCore/Tests/           XCTest suite for RocramCore (runs on Linux and macOS)
Rocram/                     iOS app: SwiftUI views, managers, platform monitors
Rocram/Managers/Engine/     Emulation engine coordinator (external engine boundary)
RocramJITHelper/            Built-in StikJIT helper extension (appex)
Shared/                     Messages shared by the app and the helper extension
scripts/fetch-stikjit.sh    Downloads the pinned StikJIT.xcframework (not committed)
project.yml                 XcodeGen project definition (app and helper targets)
.github/workflows/build.yml CI: RocramCore tests and an unsigned iOS build
```

## Building

The iOS app needs macOS with Xcode 26 or later (the pinned StikJIT release is
built with the Swift 6.4 compiler). See [docs/building.md](docs/building.md).

```sh
./scripts/fetch-stikjit.sh    # downloads StikJIT 2.0.1 into vendor/
xcodegen generate
open Rocram.xcodeproj
```

The GitHub Actions workflow in `.github/workflows/build.yml` runs the RocramCore
tests and builds the app and helper for iPhone without code signing on every
push and pull request.

RocramCore is plain Swift and can be tested anywhere:

```sh
cd RocramCore && swift test
```

## Documentation

- [Architecture overview](docs/architecture.md)
- [Technology selection](docs/technology-selection.md)
- [Compatibility matrix](docs/compatibility-matrix.md)
- [Performance feasibility](docs/performance-feasibility.md)
- [Memory+ strategy](docs/memory-plus.md)
- [iOS limitations](docs/ios-limitations.md)
- [Research notes](docs/research-notes.md)
- [Roadmap](docs/roadmap.md)
- [Building and signing](docs/building.md)

## License

The code in this repository is MIT (see [LICENSE](LICENSE)). The emulation
engine is **not** in this repository. If an engine built from GPL-3.0 components
(for example Madeira's forks) is combined with Rocram for distribution, the
combined work must follow GPL-3.0-or-later. This is explained in
[technology selection](docs/technology-selection.md#licensing).
