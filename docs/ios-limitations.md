# iOS limitations report

Facts are from Apple documentation, Apple Developer Forums, and project
documentation listed in [research-notes.md](research-notes.md).

## 1. Executable memory and JIT

- iOS enforces W^X. Writable and executable pages need code-signing support
  that ordinary apps do not get.
- `com.apple.security.cs.allow-jit` and `MAP_JIT` are documented for the macOS
  hardened runtime. Apple DTS says an ordinary iOS app cannot get a profile
  that authorises JIT unless it is building an alternative browser engine.
- **Debugger-attached JIT** is the workaround used by sideloaded apps. A
  debugger attaches to a process that has `get-task-allow`; the process gets
  `CS_DEBUGGED` and may then create JIT memory. Tools: StikDebug, StikJIT,
  SideStore's JIT support, AltJIT.
- **iOS 26 TXM/SPTM.** On TXM-capable hardware, debugger attachment alone is
  not enough. Every executable region must be prepared through a breakpoint
  call (`brk #0xf00d`) handled by the attached script. The engine's JIT
  allocator must implement that protocol. Preallocated regions are required;
  regions created after detach cannot be prepared. StikDebug's model threshold
  marks iPhone 14,2 and later as TXM-capable on iOS 26, which includes the
  iPhone 13 Pro Max.
- **TrollStore** JIT launch only applies up to iOS 17.0; it is not a path for
  current iOS versions.
- **App Store:** guideline 2.5.2 forbids executing downloaded code that changes
  app functionality (limited exceptions exist), and guideline 4.7 covers game
  emulators and mini apps but does not grant JIT or debugger entitlements.

## 2. Process model

- A sandboxed app cannot use `fork`, `exec`, or `posix_spawn` to run other
  programs.
- Consequence: Wine and its server, the CPU translator, and the graphics layer
  must run in one process. Wine's server becomes a thread.
- Consequence: a helper app extension is needed for built-in StikJIT because a
  process cannot attach a debugger to itself without deadlocking.

## 3. Code loading

- Unsigned dynamic libraries cannot be loaded. Every binary must be signed with
  the app (or be a system library). The engine must be linked at build time,
  not downloaded and loaded at run time.
- Downloading and executing native code (a Windows `.exe` is data to iOS until
  the engine translates it) is the reason this app cannot be on the App Store.

## 4. Memory

- Jetsam terminates apps under memory pressure, including for
  `per-process-limit`. Apple does not publish the limit for a given device.
  Observed values on 6 GB iPhones are roughly 2–3 GB, depending on OS and
  pressure.
- `os_proc_available_memory()` is the only public way to know how much the app
  can still allocate. It can change at any time.
- Memory warnings ask the app to free memory; they do not guarantee survival.
- The `increased-memory-limit` and `extended-virtual-addressing` entitlements
  exist, but they need provisioning support and do not add physical RAM.
- No app can increase physical RAM or disable jetsam.

## 5. Networking and local device access

- JIT activation through StikDebug/StikJIT reaches the device's `lockdownd`
  through LocalDevVPN loopback (`10.7.0.1:62078`) and a pairing file. On
  iOS 17.4–26 the pairing file must be imported from a computer. iOS 27 can
  pair on-device. Without Wi-Fi, cellular data must be off; the LocalDevVPN
  loopback does not work while cellular data is active.
- Downloading from `setup.rbxcdn.com` needs normal network access and no
  special entitlement.

## 6. Graphics

- Metal on A15 = Apple GPU family 8; max 2D texture 16,384 × 16,384;
  `maxBufferLength` at least 256 MiB (query the device).
- Metal resources share system memory with the CPU. GPU memory counts against
  the app's footprint.

## 7. Signing and lifetime

- Free Apple ID sideloading expires after 7 days. SideStore/AltStore refresh
  from the device with a pairing file; otherwise reinstall.
- Changing the bundle ID (as sideloaders do) affects embedded helper
  extensions; the helper must be found by the renamed identifier.

## 8. Policy

- Roblox Terms of Use §9.2 restricts access through anything other than the
  service as authorised, and forbids circumventing the service.
- Roblox restricts third-party emulator access and allows emulator access for
  experiences the user may edit. Roblox Player on unofficial emulators is not
  a supported configuration.
