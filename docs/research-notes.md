# Research notes

Milestone 1 deliverable. Notes on the projects studied, what Rocram reuses,
what it implements itself, and licenses. Sources are the projects' own files
unless noted.

## Madeira — willfaust/Madeira

- **What it is:** iOS app that runs unmodified x86-64 Windows games on
  non-jailbroken iPhones; an active research project, not a product.
- **Architecture:** FEX-Emu translates x86/x86-64 to ARM64; Wine 11.4 built for
  ARM64EC gives Windows APIs (Wine runs native, x64 game code is translated);
  DXMT draws D3D 9/10/11 with Metal; Madeira's own `madeira-d3d12` runtime
  handles D3D12 using Metal Shader Converter. iOS apps cannot start other
  programs, so Wine, FEX, and graphics run in one process and Wine's server is
  a thread.
- **JIT:** requires a debugger-attached JIT. Methods: StikDebug app
  (`stikdebug://enable-jit` with bundle ID, PID, and a bundled
  `madeira-jit.js` script), or a built-in StikJIT helper in a separate app
  extension (`PlugIns/MadeiraJITHelper.appex`, using `StikJIT.framework`),
  which is required because a process cannot synchronously debug itself.
  Waits up to 90 s for `CS_DEBUGGED` and a live debugger connection.
  In-app pairing on iOS 27 was added through a bundled Rust/C pairing library
  over Bonjour.
- **Requirements:** iOS 26+, sideloading, Apple ID (free accounts expire in 7
  days), JIT. Uses LocalDevVPN for loopback access to lockdownd.
- **Reusable for Rocram:** the engine concept (FEX fork + Wine fork + DXMT fork
  + D3D12 runtime), the single-process Wine-server-as-thread design, the JIT
  helper extension pattern (StikJIT.framework), and the StikDebug URL format.
- **Do not assume:** Roblox works on it. Madeira lists two playable games and
  warns of per-title quirks. Roblox Player's anti-cheat is a separate blocker.
- **License:** GPL-3.0-or-later with a Madeira Converter Exception (for Apple's
  Metal Shader Converter). Wine fork LGPL-2.1+; FEX and DXMT forks keep upstream
  MIT for upstream code and GPL-3.0+ with exception for Madeira's changes;
  rpmalloc fork same pattern.

## StikDebug and StikJIT — StikDebug/StikDebug, StikDebug/StikJIT

- **StikDebug** is the on-device JIT enabler app. It attaches a debugger to a
  chosen app through the device's Remote Service Discovery tunnel, mounts the
  Developer Disk Image (DDI) when needed, and runs a JIT script. It requires a
  pairing file (computer-made on iOS 17.4–26; on-device pairing on iOS 27+),
  Developer Mode, LocalDevVPN, and an app signed with `get-task-allow`.
  Compatibility table: iOS 17.4–18.x fully supported; iOS 26 supported with
  limited app availability; 17.0–17.3 unsupported. License AGPL-3.0.
- **StikJIT.framework** (MPL-2.0) is the embeddable XCFramework for iOS 17.4+.
  API: `StikJIT.isTXMPresent`, `prepareDevice(pairingFile:paths:progress:)`,
  `enableJIT(targetPID:pairingFile:ddiPaths:script:forceScript:…)`,
  `resetCachedDDI(at:)`. It must be linked only in a helper extension, not in
  the host app. Pairing files must be treated as credentials and never logged.
- **StikDebug URL:** `stikdebug://enable-jit?bundle-id=<id>&pid=<pid>`, plus
  `script-name=universal.js` (or `legacy.js`, or base64 `script-data`) when TXM
  is present. Opening the URL is not proof of JIT; the target must verify.
- **iOS 26 TXM protocol:** executable regions are prepared with a `brk #0xf00d`
  call (`x16=1` → prepare region; `x16=0` → detach after regions are ready).
  The process must wait for `CS_DEBUGGED` before calling. The script is fixed in
  the app (not a user setting).
- **Reusable for Rocram:** the framework and URL scheme, the "prove readiness"
  rule, and the helper-extension structure. Rocram does not use StikDebug's
  AGPL code; it only opens the URL scheme.

## FEX-Emu — FEX-Emu/FEX

- Userspace x86/x86-64 → ARM64 emulator with a JIT (JIT cache of translated
  blocks). MIT upstream. Rocram uses Madeira's fork, because upstream does not
  carry the iOS changes. FEX does not accept AI-generated upstream changes;
  Rocram does not send any.

## Wine — wine-mirror/wine

- Compatibility implementation of Windows APIs; not a CPU emulator. Upstream
  supports Linux, FreeBSD, Solaris, NetBSD, macOS. Needs kernel thread support
  and Unix process/memory facilities. LGPL-2.1+. ARM64EC build lets native
  ARM64 code (Wine) and translated x64 code (app) coexist in one process.

## Box64 — ptitSeb/box64

- x86-64 user-space emulator for Linux programs on ARM64, with DynaRec (JIT)
  and native library wrapping. MIT. Docs: `BOX64_DYNAREC_NATIVEFLAGS` uses
  native flags; WowBox64/Box64EC builds exist for Wine scenarios. On iOS, the
  only project found (WiSHbox / GameHubIOS) runs a static Linux ELF in
  interpreter mode; dynarec on iOS is listed as later work. Not chosen for v1.

## DXVK and DXMT

- **DXVK** (Zlib): D3D 8/9/10/11 over Vulkan. A maintainer answered that DXVK
  is not capable of running on iOS with MoltenVK (issue #4886); no first-party
  mobile driver support. Not chosen.
- **DXMT** (MIT upstream; Madeira fork GPL): D3D 9/10/11 on Metal. Chosen.

## MoltenVK — KhronosGroup/MoltenVK

- Vulkan subset on Metal, supports iOS, Apache-2.0. Not a D3D translator. Not
  used because the D3D path goes through DXMT.

## QEMU / UTM and iSH

- **UTM / UTM SE:** full-system virtualization/emulation on iOS; UTM SE uses
  QEMU with threaded TCG (no JIT) and is slow; not a GPU-accelerated Windows
  path. **iSH:** 32-bit x86 Linux user-space shell. Neither is the right
  foundation for Roblox.

## Apple Metal

- Native low-level GPU API on iOS; on A15 (Apple GPU family 8) GPU memory is
  shared with the system. Limits: 16,384 × 16,384 2D textures, buffer length
  from `MTLDevice.maxBufferLength`, memory advice from
  `recommendedMaxWorkingSetSize`. Query at runtime; do not hardcode.

## Roblox distribution and policy

- **Version API:** `https://clientsettings.roblox.com/v2/client-version/<type>`
  with types `WindowsPlayer`, `MacPlayer`, `WindowsStudio64`, `MacStudio`.
  Returns `version`, `clientVersionUpload` (for example
  `version-c1f9d027352b4852`), `bootstrapperVersion`. ARM64 type names tested
  returned HTTP 400.
- **Deployment history:** `https://setup.rbxcdn.com/DeployHistory.txt` (Windows)
  and `https://setup.rbxcdn.com/mac/DeployHistory.txt`. Plain-text log; best
  available source for browsing older versions, but not an archive guarantee.
- **Packages:** `https://setup.rbxcdn.com/<deployment>-rbxPkgManifest.txt` lists
  package names (for example `RobloxApp.zip`, `RobloxStudio.zip`,
  `RobloxPlayerLauncher.exe`); files are fetched by deployment ID plus package
  name. Apple Silicon packages live under `/mac/arm64/`.
- **Requirements:** Player: 64-bit Windows 10/11, DirectX 10+ feature level,
  1 GB RAM recommended, 300 MB storage. Studio: Windows 10/macOS 10.14 minimum,
  3 GB RAM minimum, 8 GB recommended, 1600×900+ display. Player is on the App
  Store for iOS.
- **Policy:** Roblox announced restrictions on third-party emulator access
  (2025); allows access for experiences the user may edit. Anti-cheat guidance
  says emulators are not allowed for accounts without place-edit access. Terms
  of Use §9.2 restricts unauthorised access and circumvention.
