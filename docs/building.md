# Building and signing

## Requirements

- macOS with Xcode 26 or later (the pinned StikJIT release is built with the
  Swift 6.4 compiler). CI uses a `macos-26` runner.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
- An iPhone on iOS 17.4 or later. The emulation engine needs iOS 26.
- Sideloading with your own Apple ID (SideStore, AltStore, Sideloadly, or
  Xcode with a development team).
- LocalDevVPN, and a pairing file for this iPhone. StikDebug is optional.
- A real device. `StikJIT.xcframework` contains only an `ios-arm64` device
  slice, so the helper target does not build for the Simulator.

## Build the app

```sh
./scripts/fetch-stikjit.sh   # downloads StikJIT 2.0.1 (pinned, checksum verified) into vendor/
xcodegen generate
open Rocram.xcodeproj
```

Set your team and bundle identifier in Xcode, then build to a device. Do not use
the Simulator for JIT tests: JIT activation and the engine do not work there.

Command line:

```sh
./scripts/fetch-stikjit.sh
xcodegen generate
xcodebuild -project Rocram.xcodeproj -scheme Rocram \
  -destination 'generic/platform=iOS' -allowProvisioningUpdates build
```

The CI workflow (`.github/workflows/build.yml`) does the same build without
signing (`CODE_SIGNING_ALLOWED=NO`) and also runs the RocramCore tests. It
cannot run JIT or the engine; it only proves that the project compiles.

## Build and test RocramCore only

```sh
cd RocramCore
swift test
```

This works on macOS and Linux. It covers the Roblox API client, manifest and
deployment-history parsing, ZIP extraction, PE parsing, compatibility rules,
settings, logs, and monitors' math.

## Entitlements and Info.plist

`project.yml` sets the Info.plist keys:

- `LSApplicationQueriesSchemes` = `stikdebug` (so the app can check whether
  StikDebug is installed).
- `UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace` (pairing-file
  import and access to the installs folder).
- `NSLocalNetworkUsageDescription` and `NSBonjourServices`
  `_remotepairing._tcp` (built-in StikJIT helper discovery).
- `UIBackgroundModes` is not set. The JIT wait loop runs in the foreground
  while StikDebug or the helper works.

`get-task-allow` is added by the sideloading signer (Xcode development signing
includes it). Without it, JIT cannot be enabled and the JIT screen says so.

The optional `com.apple.developer.kernel.increased-memory-limit` entitlement is
listed in `docs/ios-limitations.md` but is not added to the default entitlements
file, because signing fails when the provisioning profile does not grant it.
Add it only if your profile supports it. Memory+ works without it.

## Built-in StikJIT (default method, no StikDebug app needed)

Rocram starts its own helper extension (`RocramJITHelper.appex`, built from
`RocramJITHelper/RocramJITHelper.swift`) with a private `NSExtension` call. The
helper links `StikJIT.framework` and does the debugger attach; the app cannot
attach a debugger to itself without deadlocking. The helper bundle ID is read
from the embedded extension, so it still works when a sideloader renames it.

On the iPhone:

1. Make sure the installation keeps `get-task-allow`, and turn on Developer
   Mode.
2. Get this iPhone's pairing file from a computer (iloader, idevice_pair, or a
   similar tool) and import it in Settings → JIT. Rocram stores it at
   `Documents/StikJIT/pairingFile.plist`, or you can copy it there through the
   Files app. Rocram never logs the file.
3. Install and connect LocalDevVPN. Turn off cellular data while it connects.
4. In Rocram: Settings → JIT → method **Built-in StikJIT** → **Check setup**.
   This checks loopback reachability, downloads and mounts the Developer Disk
   Image when needed, and reads TXM/SPTM status through StikJIT.
5. Tap **Enable JIT**. Without TXM/SPTM, the helper attaches and detaches, and
   Rocram runs the plain `MAP_JIT` self-test. With TXM/SPTM, the helper keeps
   the `universal.js` script attached; Rocram prepares a test region through the
   `brk #0xf00d` protocol (`Rocram/Managers/JIT/JIT26Protocol.c`), runs
   `mov w0, #42; ret` in it, and detaches.
6. Rocram shows Active only when the generated code returned 42. Any failure
   shows the helper's real message.

Built-in StikJIT does not work inside LiveContainer, because LiveContainer
cannot host the helper extension. Select StikDebug there.

## JIT setup with StikDebug (alternative)

1. Install StikDebug and import this iPhone's pairing file in StikDebug.
2. Install and connect LocalDevVPN.
3. In Rocram: Settings → JIT → method StikDebug → **Enable JIT**.
4. Rocram opens `stikdebug://enable-jit?…` and waits for the JIT self-test (and
   the TXM region test where needed) to pass. If it does not pass, read the
   reason shown on screen.

## Linking the emulation engine (Milestone 4)

1. Build FEX, Wine (ARM64EC), DXMT, and the D3D12 runtime from pinned Madeira
   commits for iOS. See Madeira's `docs/BUILDING.md`.
2. Add the resulting libraries/frameworks to the app target.
3. Implement `EngineBoundary` (in `Rocram/Managers/Engine`) against the engine's
   C bridge.
4. Update `EngineComponents.expected` in `EngineCoordinator.swift` with the
   real component file names.

Until then, `EngineCoordinator` reports `engineNotLinked` and the Library
launch button shows the reason.
