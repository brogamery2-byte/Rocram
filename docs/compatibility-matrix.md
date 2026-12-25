# Compatibility matrix

Status words used: **Technically possible** (an implementation path exists and
its parts are proven), **Experimentally possible** (parts are proven, the
combination is not), **Not currently supported** (a hard blocker exists),
**Requires further investigation** (not enough evidence).

## Target software

| Software | Package | Status on Rocram | Blockers and notes |
|---|---|---|---|
| Roblox Player, Windows x64 | `WindowsPlayer` | **Not currently supported** | Anti-cheat and Roblox's restriction on third-party emulator access. WineHQ: "Garbage". Installing and inspecting the package is supported; launching is reported as blocked, not attempted. |
| Roblox Player, macOS ARM64 | `MacPlayer` (arm64) | **Not currently supported** | Mach-O app that needs macOS frameworks. iOS has no AppKit. |
| Roblox Studio, Windows x64 | `WindowsStudio64` | **Requires further investigation** | Not tried on the Madeira stack. Studio asks for 3 GB RAM minimum, 8 GB recommended; an iPhone 13 Pro Max has 6 GB total and a lower jetsam limit. Qt UI, D3D11 renderer, 1600×900+ recommended resolution. |
| Roblox Studio, macOS ARM64 | `MacStudio` (arm64) | **Not currently supported** | Same macOS framework blocker as Mac Player. |
| Roblox Player for iOS | App Store app | **Works today** (outside Rocram) | Official supported path. Rocram links to it from the Library screen. |
| Other Windows x64 apps | user-provided `.exe` | **Experimentally possible** | Only with the engine linked in (Milestone 4). Same limits as Madeira. |

## Platform features

| Feature | Status | Notes |
|---|---|---|
| CPU translation x86-64 → ARM64 with JIT | **Technically possible** | Proven by Madeira on stock iOS 26 with FEX-Emu. |
| CPU translation without JIT (interpreter) | **Technically possible, too slow for Roblox** | Not a fallback Rocram offers for Roblox. |
| Windows API layer (Wine ARM64EC) | **Technically possible** | Proven in Madeira. Upstream Wine does not support iOS. |
| Direct3D 9/10/11 → Metal | **Technically possible** | DXMT, as used by Madeira. |
| Direct3D 12 → Metal | **Experimentally possible** | Madeira's own runtime. Not verified for Roblox (it uses D3D11). |
| Audio (XAudio2 / WASAPI → AudioToolbox) | **Technically possible** | Part of the Wine port. Not yet in Rocram. |
| Controller input (XInput → GameController) | **Technically possible** | Part of the engine; controller detection in Rocram uses GameController. |
| Keyboard and mouse | **Technically possible** | Virtual keyboard/mouse are real iOS views; external keyboard and mouse detected via GCKeyboard/GCMouse. Passing events to the engine needs the engine bridge (not in this build). |
| Filesystem virtualization | **Technically possible** | A `drive_c` directory inside the app container, as Madeira does. |
| JIT activation with StikDebug | **Technically possible** | iOS 17.4+ supported by StikDebug; iOS 26 with `universal.js` script for TXM/SPTM. Sideload only. |
| JIT activation with built-in StikJIT | **Technically possible** | Implemented with the RocramJITHelper extension, StikJIT.xcframework 2.0.1, a pairing file, and the iOS 26 TXM region protocol. Needs device verification. |
| JIT on the App Store | **Not currently supported** | Apple does not grant the JIT entitlement for this. |
| Memory+ (trim caches, react to pressure) | **Technically possible** | Implemented in this repository; see [memory-plus.md](memory-plus.md). |
| Memory+ adds RAM / bypasses jetsam | **Not currently supported** | Impossible for a third-party app. |
| Increased memory limit entitlement | **Requires further investigation** | `com.apple.developer.kernel.increased-memory-limit` needs provisioning support. Madeira requests it when refreshing its profile. Rocram checks at runtime and reports the real available memory. |
| FPS counter and frame pacing | **Technically possible** | Session FPS needs engine frame callbacks; not available until the engine is linked. Display refresh is measured with CADisplayLink. |
| CPU and memory monitors | **Technically possible** | Implemented with Mach APIs and `os_proc_available_memory`. |
| Thermal monitoring | **Technically possible** | `ProcessInfo.thermalState` with change notifications. |

## Device: iPhone 13 Pro Max (A15, 6 GB)

| Item | Value | Source |
|---|---|---|
| CPU | A15 Bionic, 2 performance + 4 efficiency cores, ARM64e | Apple |
| GPU | Apple GPU family 8 | Apple Metal feature tables |
| Max 2D texture | 16,384 × 16,384 | Apple Metal feature set tables |
| RAM | 6 GB (not stated on Apple's spec page; teardown reports) | Third-party |
| Per-process limit | Not published; observed roughly 2–3 GB on 6 GB devices | Community reports, not a guarantee |
| Minimum iOS for the shell | 17.4 (StikJIT framework requirement); 17.0 for the app itself | StikJIT docs |
| Minimum iOS for the engine | 26 (Madeira's stated requirement) | Madeira README |
